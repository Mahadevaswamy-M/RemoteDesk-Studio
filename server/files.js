const express = require('express');
const { randomUUID } = require('node:crypto');
const limit = 5 * 1024 * 1024;

module.exports = function installFiles(app, sessions, auth) {
  function hostSession(req, res, next) {
    req.session = [...sessions.values()].find(s => s.row._id === req.params.id);
    if (!req.session) return res.status(404).json({error:'Device disconnected.'});
    next();
  }
  function enabled(req,res,next) {
    if (!req.session.files) return res.status(403).json({error:'Ask the laptop owner to enable files in Connected viewers.'});
    next();
  }
  const host = '/api/host/files/:id';
  app.post(host+'/enable',hostSession,(req,res)=>{
    req.session.files ??= {};
    res.sendStatus(204);
  });
  for (const isHost of [true,false]) {
    const prefix = isHost ? host : '/api/files';
    const access = isHost ? hostSession : auth;
    const incoming = isHost ? 'toHost' : 'toPhone';
    const outgoing = isHost ? 'toPhone' : 'toHost';
    app.post(prefix+'/list',access,enabled,(req,res)=>{
      const f=req.session.files[incoming];
      res.json(f ? [{id:f.id,name:f.name,size:f.data.length}] : []);
    });
    app.post(prefix+'/send',access,enabled,(req,res,next)=>{
      const box=req.session.files;
      if (box[outgoing] || box[outgoing+'Busy']) return res.status(409).json({error:'Recipient must save or dismiss the previous file first.'});
      box[outgoing+'Busy']=true;
      res.on('close',()=>{box[outgoing+'Busy']=false;});
      next();
    },express.raw({type:'application/octet-stream',limit}), (req,res)=>{
      let name;
      try {name=decodeURIComponent(req.get('X-File-Name')||'');} catch {}
      if (!name || name.length>160 || /[<>:"/\\|?*\x00-\x1f]/.test(name) || /[. ]$/.test(name) || /^(con|prn|aux|nul|com[1-9]|lpt[1-9])(\.|$)/i.test(name))
        return res.status(400).json({error:'Choose a standard filename.'});
      if (!Buffer.isBuffer(req.body) || !req.body.length) return res.status(400).json({error:'Empty file or unsupported upload.'});
      req.session.files[outgoing]={id:randomUUID(),name,data:req.body};
      res.sendStatus(201);
    });
    for (const method of ['download','dismiss']) {
      app.post(prefix+'/'+method+'/:file',access,enabled,(req,res)=>{
        const box=req.session.files, f=box[incoming];
        if (!f || f.id!==req.params.file) return res.status(404).json({error:'File unavailable.'});
        if (method==='dismiss') {delete box[incoming];return res.sendStatus(204);}
        res.attachment(f.name).type('application/octet-stream').send(f.data);
      });
    }
  }
};
