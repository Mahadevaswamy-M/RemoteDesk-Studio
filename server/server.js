const express=require('express'),http=require('node:http'),crypto=require('node:crypto'),fs=require('node:fs'),path=require('node:path'),os=require('node:os');
const mongoose=require('mongoose');const {WebSocketServer,WebSocket}=require('ws');const {validAction,PROFILES}=require('./validation');
const app=express(),server=http.createServer(app);const PORT=Number(process.env.PORT||5000);
app.disable('x-powered-by');app.use(express.json({limit:'8kb'}));
app.use((req,res,next)=>{res.set({'Cache-Control':'no-store','X-Content-Type-Options':'nosniff'});next();});
const agentKey=crypto.randomBytes(32).toString('hex'),pairToken=crypto.randomBytes(8).toString('hex').toUpperCase();
const identityFile=path.join(__dirname,'.device-id');
const deviceId=fs.existsSync(identityFile)?fs.readFileSync(identityFile,'utf8').trim():crypto.randomUUID();
fs.writeFileSync(identityFile,deviceId);fs.writeFileSync(path.join(__dirname,'.runtime.json'),JSON.stringify({agentKey,port:PORT,deviceId}),{mode:0o600});
const Session=mongoose.model('Session',new mongoose.Schema({_id:String,name:String,client:String,deviceId:String,device:String,startedAt:Date,endedAt:Date,reason:String},{versionKey:false}));
const Device=mongoose.model('Device',new mongoose.Schema({_id:String,name:String,mode:String,profile:String,lastSeen:Date},{versionKey:false}));
const sessions=new Map(),pendingEnds=new Map(),limits=new Map();
let agent=null,controller=null,mode='OFF',device=os.hostname(),profile='balanced',lastAgent=0,lastFrame=0,frames=0,fps=0;
let qualityMode='auto', goodSeconds=0, slowSeconds=0;
function setProfile(value){
 profile=value;send(agent,{type:'profile',profile,...PROFILES[profile]});goodSeconds=0;slowSeconds=0;
}
function adaptQuality(now){
 if(qualityMode!=='auto' || !online() || now-lastFrame>2000){goodSeconds=slowSeconds=0;return;}
 const samples=[...sessions.values()].filter(s=>s.ws?.readyState===WebSocket.OPEN && s.sentAt)
   .map(s=>Math.max(s.waiting?now-s.sentAt:0,s.ackMs||0));
 if(!samples.length){goodSeconds=slowSeconds=0;return;}
 const worst=Math.max(...samples);
 slowSeconds=worst>180?slowSeconds+1:0;
 goodSeconds=worst<65 && fps>=PROFILES[profile].fps*.75?goodSeconds+1:0;
 const levels=['economy','balanced','smooth'], index=levels.indexOf(profile);
 if(slowSeconds>=2 && index>0)setProfile(levels[index-1]);
 else if(goodSeconds>=8 && index<2)setProfile(levels[index+1]);
}
const dbReady=()=>mongoose.connection.readyState===1;
// The QR contains a pairing credential. Only the dashboard opened on this laptop may request it.
app.use('/api/host',(req,res,next)=>{
 const host=req.get('host');
 const local=['127.0.0.1','::1','::ffff:127.0.0.1'].includes(req.socket.remoteAddress);
 if(!local || !['localhost:'+PORT,'127.0.0.1:'+PORT].includes(host) ||
    req.get('origin')!=='http://'+host || req.get('X-RemoteDesk-Host')!=='pairing'){
   return res.status(403).json({error:'Open the host dashboard on this laptop.'});
 }
 next();
});
app.post('/api/host/viewers',(_,res)=>res.json([...sessions.values()].filter(s=>s.ws?.readyState===WebSocket.OPEN).map(({row})=>({id:row._id,name:row.name,client:row.client,control:row._id===controller,startedAt:row.startedAt}))));
app.post('/api/host/notice-key',(req,res)=>{
 const s=[...sessions.values()].find(s=>s.row._id===req.body?.id && s.row.client==='android');
 if(!s)return res.status(404).json({error:'Phone disconnected.'});
 s.noticeKey=req.body.enable===true?crypto.randomBytes(12).toString('hex'):null;
 res.json({key:s.noticeKey});
});
app.post('/api/local-notice',(req,res)=>{
 if(!['127.0.0.1','::1','::ffff:127.0.0.1'].includes(req.socket.remoteAddress))return res.sendStatus(403);
 const key=req.get('X-Notice-Key');
 const s=key&&[...sessions.values()].find(s=>s.noticeKey===key && s.ws?.readyState===WebSocket.OPEN);
 if(!s)return res.sendStatus(403);
 const {app:name,text}=req.body||{};
 if(typeof name!=='string'||typeof text!=='string'||!text.trim())return res.sendStatus(400);
 send(s.ws,{type:'notice',app:name.slice(0,80),text:text.slice(0,320)});res.sendStatus(204);
});
app.post('/api/host/remove',(req,res)=>{
 const entry=[...sessions].find(([,s])=>s.row._id===req.body?.id);
 if(!entry)return res.status(404).json({error:'Viewer already disconnected.'});
 end(entry[0],'Disconnected by host');send(agent,{type:'viewers',count:sessions.size});res.sendStatus(204);
});
app.post('/api/host/pairing',(req,res)=>{
 let addresses=[];
 try{addresses=Object.values(os.networkInterfaces()).flat().filter(a=>a && a.family==='IPv4' && !a.internal).map(a=>a.address);}catch{}
 res.json({addresses:[...new Set(addresses)],pairToken});
});
app.use((req,res,next)=>{res.set('Content-Security-Policy',"frame-ancestors 'none'");next();});
const online=()=>agent?.readyState===WebSocket.OPEN&&Date.now()-lastAgent<6000;
function send(ws,data){if(ws?.readyState===WebSocket.OPEN)ws.send(JSON.stringify(data));}
let battery=null, plugged=null, low=false;
function status(){return {battery,plugged,online:!!online(),mode:online()?mode:'OFF',device,deviceId,profile,qualityMode,targetFps:PROFILES[profile].fps,sourceFps:fps,database:dbReady()?'MongoDB connected':'MongoDB unavailable',activeSessions:sessions.size,controllerId:controller,controllerName:[...sessions.values()].find(s=>s.row._id===controller)?.row.name||null};}
function broadcast(){for(const s of sessions.values())send(s.ws,{type:'status',...status()});}
function release(){controller=null;send(agent,{type:'reset'});broadcast();}
async function persistEnd(row){try{if(!dbReady())throw Error('offline');await Session.updateOne({_id:row._id},{$set:{endedAt:row.endedAt,reason:row.reason}});pendingEnds.delete(row._id);}catch{pendingEnds.set(row._id,row);}}
function end(token,reason){const s=sessions.get(token);if(!s)return;sessions.delete(token);if(controller===s.row._id)release();s.row.endedAt=new Date();s.row.reason=reason;persistEnd(s.row);send(s.ws,{type:'ended',reason});s.ws?.close(1000,'Session ended');broadcast();}
function stopAgent(reason){battery=plugged=null;low=false;const previous=agent;agent=null;mode='OFF';lastFrame=0;controller=null;for(const token of [...sessions.keys()])end(token,reason);previous?.close(1000,reason);}
function auth(req,res,next){const token=(req.get('Authorization')||'').replace(/^Bearer /,'');const s=sessions.get(token);if(!s)return res.status(401).json({error:'Pair again.'});req.session=s;req.token=token;next();}
require('./files')(app,sessions,auth);
require('./tasks')(app,auth,s=>online() && mode==='CONTROL' && controller===s.row._id,(s,m)=>send(s.ws,m));
app.get('/health',(_,res)=>res.json({service:'RemoteDesk',version:3,edition:'studio',agentOnline:!!online(),database:dbReady()?'connected':'unavailable'}));
app.post('/api/pair',async(req,res)=>{
 const ip=req.ip,now=Date.now();
 let failures=limits.get(ip);
 if(failures && now-failures.at>=60000){limits.delete(ip);failures=null;}
 if(failures && failures.count>=10){
   const seconds=Math.max(1,Math.ceil((failures.at+60000-now)/1000));
   return res.set('Retry-After',String(seconds)).status(429).json({error:'Pairing paused. Try again in '+seconds+' seconds.'});
 }
 if(req.body?.token!==pairToken){
   if(!failures){failures={at:now,count:0};limits.set(ip,failures);}
   failures.count++;
   console.log('Pairing declined: incorrect token ('+failures.count+'/10).');
   return res.status(401).json({error:'Incorrect pairing token.'});
 }
 if(!online())return res.status(503).json({error:'Start the desktop agent first.'});
 if(!dbReady())return res.status(503).json({error:'Start MongoDB. Both app and website require the shared database.'});
 if(sessions.size>=5)return res.status(429).json({error:'Five viewers maximum. Disconnect an unused viewer.'});
 const row={_id:crypto.randomUUID(),name:String(req.body.name||'Viewer').slice(0,60),client:req.body.client==='android'?'android':'web',deviceId,device,startedAt:new Date(),endedAt:null,reason:null};
 try{await Session.create(row);}catch{return res.status(503).json({error:'Could not save session in MongoDB.'});}
 const token=crypto.randomBytes(32).toString('hex');sessions.set(token,{row,ws:null,lastSeen:now,waiting:false,actionWindow:now,actionCount:0});res.json({token,sessionId:row._id});broadcast();
});
app.get('/api/status',auth,(req,res)=>res.json({...status(),sessionId:req.session.row._id}));
app.get('/api/sessions',auth,async(_,res)=>{try{if(!dbReady())throw Error();res.json(await Session.find({deviceId}).sort({startedAt:-1}).limit(50).lean());}catch{res.status(503).json({error:'MongoDB unavailable. History cannot be read.'});}});
app.get('/api/devices',auth,async(_,res)=>{try{if(!dbReady())throw Error();res.json(await Device.find({_id:deviceId}).lean());}catch{res.status(503).json({error:'MongoDB unavailable.'});}});
app.post('/api/disconnect',auth,(req,res)=>{end(req.token,'viewer disconnected');res.sendStatus(204);});
const wss=new WebSocketServer({server,path:'/stream',maxPayload:2*1024*1024,perMessageDeflate:false});
wss.on('connection',(ws,req)=>{
 let role=null,token=null;const timeout=setTimeout(()=>ws.close(1008,'Authenticate'),5000);
 ws.on('message',(raw,binary)=>{
  if(!role){
   if(binary)return ws.close(1008,'Authenticate');let msg;try{msg=JSON.parse(raw.toString());}catch{return ws.close(1008,'Invalid JSON');}
   if(msg.type!=='auth')return ws.close(1008,'Authenticate');
   if(msg.role==='agent'){
    const ip=req.socket.remoteAddress;
    if(!['127.0.0.1','::1','::ffff:127.0.0.1'].includes(ip)||msg.key!==agentKey||!['VIEW','CONTROL'].includes(msg.mode))return ws.close(1008,'Denied');
    stopAgent('agent restarted');agent=ws;role='agent';mode=msg.mode;device=String(msg.device||os.hostname()).slice(0,80);lastAgent=Date.now();send(ws,{type:'ready',profile,...PROFILES[profile],viewers:sessions.size});
   }else{
    const s=sessions.get(msg.token);if(!s)return ws.close(1008,'Pair first');
    if(s.ws&&s.ws!==ws)s.ws.close(1000,'Replaced');token=msg.token;role='viewer';s.ws=ws;s.waiting=false;s.lastSeen=Date.now();send(ws,{type:'ready',sessionId:s.row._id,...status()});if(low)send(ws,{type:'notice',app:'RemoteDesk',text:'Laptop battery low: '+battery+'%'});send(agent,{type:'viewers',count:sessions.size});
   }
   clearTimeout(timeout);return;
  }
  if(role==='agent'){
   if(agent!==ws)return;
   lastAgent=Date.now();
   if(binary){
    if(raw.length<4||raw[0]!==0xff||raw[1]!==0xd8||raw.length>1500000)return ws.close(1008,'Invalid frame');
    lastFrame=Date.now();frames++;
    for(const s of sessions.values())if(s.ws?.readyState===WebSocket.OPEN&&!s.waiting&&s.ws.bufferedAmount<256000){s.waiting=true;s.sentAt=Date.now();s.ws.send(raw,{binary:true});}
    send(ws,{type:'frameAck'});return;
   }
   let m;try{m=JSON.parse(raw.toString());}catch{return;}
   if(m.type==='heartbeat'){
    battery=Number.isInteger(m.battery)&&m.battery>=0&&m.battery<=100?m.battery:null;
    plugged=typeof m.plugged==='boolean'?m.plugged:null;
    if(battery!==null && plugged!==null){
      const warning=!plugged && battery<=20;
      if(warning&&!low)for(const s of sessions.values())send(s.ws,{type:'notice',app:'RemoteDesk',text:'Laptop battery low: '+battery+'%'});
      low=warning;
    }
   }
   if(m.type==='result'){const s=[...sessions.values()].find(s=>s.row._id===m.sessionId);send(s?.ws,{type:'result',ok:!!m.ok,message:String(m.message||'').slice(0,120)});}
   return;
  }
  if(binary)return ws.close(1008,'Unexpected binary');
  const s=sessions.get(token);if(!s||s.ws!==ws)return ws.close();s.lastSeen=Date.now();
  let m;try{m=JSON.parse(raw.toString());}catch{return;}
  if(m.type==='ack'){if(s.waiting){const ms=Date.now()-s.sentAt;s.ackMs=s.ackMs==null?ms:s.ackMs*.75+ms*.25;}s.waiting=false;return;}
  if(m.type==='ping'){send(ws,{type:'pong'});return;}
  if(m.type==='claim'){
   if(!online()||mode!=='CONTROL')return send(ws,{type:'error',message:'Owner must approve CONTROL mode.'});
   if(controller&&controller!==s.row._id)return send(ws,{type:'error',message:'Another viewer has control. Ask them to release it.'});
   controller=s.row._id;broadcast();return;
  }
  if(m.type==='release'){if(controller===s.row._id)release();return;}
  if(m.type==='profile'){
   if(controller!==s.row._id||(m.value!=='auto'&&!Object.hasOwn(PROFILES,m.value)))return;
   qualityMode=m.value;setProfile(m.value==='auto'?'balanced':m.value);broadcast();return;
  }
  if(m.type!=='action')return;
  if(!online()||mode!=='CONTROL'||controller!==s.row._id)return send(ws,{type:'error',message:'Take control first.'});
  const action=validAction(m.action);if(!action)return send(ws,{type:'error',message:'Invalid or unsupported action.'});
  if(Date.now()-s.actionWindow>1000){s.actionWindow=Date.now();s.actionCount=0;}
  if(++s.actionCount>80)return;
  if(agent.bufferedAmount>64000)return send(ws,{type:'error',message:'Agent is busy. Retry shortly.'});
  send(agent,{type:'action',action,sessionId:s.row._id,expiresAt:Date.now()+1500});
 });
 ws.on('error',()=>{});
 ws.on('close',()=>{clearTimeout(timeout);if(role==='agent'&&agent===ws)stopAgent('agent stopped');else if(role==='viewer'){const s=sessions.get(token);if(s?.ws===ws)end(token,'connection closed');send(agent,{type:'viewers',count:sessions.size});}});
});
setInterval(()=>{
 fps=frames;frames=0;adaptQuality(Date.now());if(agent&&Date.now()-lastAgent>6000)stopAgent('agent heartbeat lost');
 for(const [token,s]of sessions){if(Date.now()-s.row.startedAt.getTime()>3600000||Date.now()-s.lastSeen>15000)end(token,'session expired');else if(s.waiting&&Date.now()-s.sentAt>5000){s.waiting=false;}}
 for(const [ip,l]of limits)if(Date.now()-l.at>60000)limits.delete(ip);
 broadcast();
},1000).unref();
let connecting=false;
async function connectDb(){if(connecting)return;connecting=true;try{if(!dbReady())await mongoose.connect(process.env.MONGO_URI||'mongodb://127.0.0.1:27017/remotedesk',{serverSelectionTimeoutMS:2000,bufferCommands:false});for(const row of pendingEnds.values())await persistEnd(row);await Device.updateOne({_id:deviceId},{$set:{name:device,mode:online()?mode:'OFF',profile,lastSeen:new Date()}},{upsert:true});}catch{console.log('MongoDB unavailable. Start the MongoDB service; new pairing requires it.');}finally{connecting=false;}}
connectDb();setInterval(connectDb,10000).unref();
app.use(express.static(path.join(__dirname,'../website/dist')));app.use((err,req,res,next)=>res.status(400).json({error:'Invalid request'}));
server.listen(PORT,'0.0.0.0',()=>{console.log('\nRemoteDesk Unified v3 — one server, one MongoDB database\nLaptop dashboard: http://localhost:'+PORT);try{for(const items of Object.values(os.networkInterfaces()))for(const a of items||[])if(a.family==='IPv4'&&!a.internal)console.log('Network address: http://'+a.address+':'+PORT);}catch{console.log('Use ipconfig to find the laptop IPv4 address.');}console.log('PAIRING TOKEN: '+pairToken+'\nTrusted LAN only. HTTP/WebSocket transport is not encrypted.\n');});
server.on('error',e=>{console.error(e.message);process.exit(1);});
process.on('SIGINT',async()=>{stopAgent('server stopped');await Promise.all([...pendingEnds.values()].map(persistEnd));await mongoose.disconnect();server.close(()=>process.exit(0));setTimeout(()=>process.exit(0),2000).unref();});
