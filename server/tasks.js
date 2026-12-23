const fs=require('node:fs/promises');
const path=require('node:path');
const os=require('node:os');
const crypto=require('node:crypto');
const {execFile,spawn}=require('node:child_process');
const {promisify}=require('node:util');
const run=promisify(execFile);
const {parseSearch,findFiles,searchRoot}=require('./file-search');
const root=()=>path.join(os.homedir(),'RemoteDesk Tasks');
const fileNames={java:'Main.java',python:'program.py',draft:'Document.txt',swap:'Swap.java'};
const pyName='python-3.13.12-amd64.exe';
const pyHash='96159fcb523ae404b707186a75b4104ee23851e476a5e838e14584cf1e03f981';
const schema={type:'object',additionalProperties:false,properties:{
 kind:{type:'string',enum:['swap','java','python','draft','download','unsupported']},
 description:{type:'string'},content:{type:'string'},a:{type:'integer'},b:{type:'integer'}
},required:['kind','description','content','a','b']};
async function planTask(prompt){
 const response=await fetch('https://api.openai.com/v1/responses',{method:'POST',signal:AbortSignal.timeout(45000),
 headers:{Authorization:'Bearer '+process.env.OPENAI_API_KEY,'Content-Type':'application/json'},
 body:JSON.stringify({model:process.env.OPENAI_MODEL||'gpt-4.1-mini',store:false,max_output_tokens:3200,
 instructions:'Translate the user request to one supported task. swap: Java swap example, signed 32-bit a,b (defaults 5,9). java or python: generate complete standalone beginner code for local arithmetic, strings, collections or algorithms; Java class Main. draft: create plain text, e.g. letter, checklist or notes. download: only official Windows x64 Python 3.13.12 installer. Unsupported for unrelated requests, multiple unrelated tasks, external actions, system administration, networking, credentials, security tooling or arbitrary execution. Only swap is automatically compiled/tested. For java/python/draft put the actual file text in content, no Markdown fences. Other kinds use empty content. Never claim execution. Use 0 for irrelevant integers.',
 input:prompt,text:{format:{type:'json_schema',name:'desktop_task',strict:true,schema}}})});
 if(!response.ok)throw Error('OpenAI request failed ('+response.status+'). Check the server key, model access and API credit.');
 const data=await response.json();
 if(data.status!=='completed')throw Error('OpenAI returned an incomplete plan. Try a shorter task.');
 const text=data.output?.flatMap(x=>x.content||[]).find(x=>x.type==='output_text')?.text;
 const p=JSON.parse(text||'null');
 if(!p||p.kind==='unsupported'||!schema.properties.kind.enum.includes(p.kind))throw Error('Try a practice program, a text document, or downloading Python.');
 if(['java','python','draft'].includes(p.kind)&&(!p.content?.trim()||p.content.length>24000))throw Error('No usable file was returned.');
 if(p.kind==='swap'&&![p.a,p.b].every(x=>Number.isInteger(x)&&x>=-2147483648&&x<=2147483647))throw Error('Use two 32-bit integers.');
 return p;
}
async function appPath(name){
 const paths=name==='code'?[
 path.join(process.env.LOCALAPPDATA||'','Programs','Microsoft VS Code','Code.exe'),
 path.join(process.env.ProgramFiles||'','Microsoft VS Code','Code.exe')]:
 [process.env.ProgramFiles,process.env['ProgramFiles(x86)'],process.env.LOCALAPPDATA].filter(Boolean).map(d=>path.join(d,'Google','Chrome','Application','chrome.exe'));
 for(const f of paths){try{await fs.access(f);return f;}catch{}}
 return null;
}
async function openApp(exe,arg){
 await new Promise((resolve,reject)=>{const p=spawn(exe,[arg],{detached:true,stdio:'ignore'});p.once('error',reject);p.once('spawn',()=>{p.unref();resolve();});});
}
async function download(){
 const chrome=await appPath('chrome');if(!chrome)throw Error('Chrome was not found.');
 const dir=path.join(os.homedir(),'Downloads');
 const valid=async()=>{for(const f of await fs.readdir(dir)){
 if(!/^python-3\.13\.12-amd64(?: \(\d+\))?\.exe$/i.test(f))continue;
 const full=path.join(dir,f);const stat=await fs.stat(full);
 if(stat.size<=0||stat.size>35e6)continue;
 if(crypto.createHash('sha256').update(await fs.readFile(full)).digest('hex')===pyHash)return full;
 }return null;};
 const existing=await valid();if(existing)return 'Already downloaded and verified: '+existing;
 await openApp(chrome,'https://www.python.org/ftp/python/3.13.12/'+pyName);
 for(let i=0;i<90;i++){await new Promise(r=>setTimeout(r,2000));const f=await valid();if(f)return 'Downloaded and verified: '+f;}
 throw Error('Could not confirm the installer in Downloads within three minutes. Check Chrome downloads.');
}
async function perform(p){
 if(p.kind==='download')return download();
 await fs.mkdir(root(),{recursive:true});
 const directory=await fs.mkdtemp(path.join(root(),'Task-'));
 const file=path.join(directory,fileNames[p.kind]);
 const source=p.kind==='swap'?`public class Swap {
    public static void main(String[] args) {
        int first = ${p.a};
        int second = ${p.b};
        int temporary = first;
        first = second;
        second = temporary;
        System.out.println(first + " " + second);
    }
}
`:p.content;
 await fs.writeFile(file,source,{flag:'wx'});
 let result='Saved '+file;
 if(p.kind==='swap'){
 try{
 const opts={cwd:directory,timeout:20000,windowsHide:true};
 await run('javac',['-proc:none','Swap.java'],opts);
 const {stdout}=await run('java',['-cp','.','Swap'],opts);
 if(stdout.trim()!==p.b+' '+p.a)throw Error('Unexpected output');
 result+='\nTest passed. Output: '+stdout.trim();
 }catch(e){throw Error(result+'\nTest failed: '+(e.code==='ENOENT'?'Install a JDK and add its bin folder to PATH.':String(e.message).slice(0,180)));}
 }
 if(p.kind!=='draft'){const editor=await appPath('code');if(editor){try{await openApp(editor,file);result+='\nOpened in VS Code.';}catch{result+='\nCould not open VS Code.';}}else result+='\nVS Code was not found at its standard Windows location.';}
 return result;
}
module.exports=function tasks(app,auth,allowed,notify){
 let executing=false;
 app.use('/api/tasks',auth);
 app.get('/api/tasks/current',(req,res)=>res.json(req.session.task||{}));
 app.post('/api/tasks/plan',async(req,res)=>{
 const s=req.session,prompt=req.body?.prompt;
 if(!allowed(s))return res.status(403).json({error:'Take control on Desktop first.'});
 if(typeof prompt!=='string'||!prompt.trim()||prompt.length>1500)return res.status(400).json({error:'Enter a command under 1,500 characters.'});
 let search;
 try { search=parseSearch(prompt.trim()); } catch(e) { return res.status(400).json({error:e.message}); }
 if(search && !s.files)return res.status(403).json({error:'Enable files for this phone under Connected viewers on the laptop.'});
 if(!search && !process.env.OPENAI_API_KEY)return res.status(503).json({error:'Start the host with the OpenAI launcher.'});
 if(s.planning||s.task?.state==='Running'||Date.now()-(s.lastPlan||0)<2500)return res.status(409).json({error:'A task request is already in progress. Try again shortly.'});
 s.planning=true;s.lastPlan=Date.now();s.task=null;
 try{
 const p=search ? {kind:'search',query:search.query,folder:search.folder,content:'Search filenames in '+searchRoot(search.folder)} : await planTask(prompt);const t={id:crypto.randomUUID(),state:'Preview',...p};s.task=t;res.json(t);}
 catch(e){res.status(400).json({error:e.message});}finally{s.planning=false;}
 });
 app.post('/api/tasks/run',(req,res)=>{
 const s=req.session,t=s.task;
 if(!allowed(s))return res.status(403).json({error:'Take control first.'});
 if(!t||t.id!==req.body?.id||t.state!=='Preview'||executing)return res.status(409).json({error:'Task is busy or the preview has expired.'});
 executing=true;t.state='Running';res.json(t);
 const action=t.kind==='search' ? findFiles(parseSearch('find '+t.query),searchRoot(t.folder)) : perform(t);
 action.then(result=>{t.state='Completed';t.result=result;},e=>{t.state='Needs attention';t.result=e.message;})
 .finally(()=>{executing=false;if(t.kind!=='search')notify(s,{type:'notice',app:'RemoteDesk Tasks',text:t.state+' · '+t.result});});
 });
};
module.exports.perform=perform;
