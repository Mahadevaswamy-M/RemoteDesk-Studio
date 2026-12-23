import React,{useEffect,useState} from 'react';

export default function DeviceFiles({id}){
  const [enabled,enable]=useState(false),[files,list]=useState([]),[message,note]=useState(''),[busy,lock]=useState(false);
  async function request(route,file){
    const headers={'X-RemoteDesk-Host':'pairing'};
    if(file){headers['Content-Type']='application/octet-stream';headers['X-File-Name']=encodeURIComponent(file.name);}
    const response=await fetch('/api/host/files/'+id+'/'+route,{method:'POST',headers,body:file});
    if(!response.ok)throw Error((await response.json().catch(()=>({}))).error||'Transfer failed.');
    return response;
  }
  async function run(fn){
    lock(true);note('');
    try{await fn();}catch(e){note(e.message);}finally{lock(false);}
  }
  useEffect(()=>{
    if(!enabled)return;
    let active=true,timer;
    async function poll(){
      try{const data=await (await request('list')).json();if(active)list(data);}catch(e){if(active)note(e.message);}
      if(active)timer=setTimeout(poll,2000);
    }
    poll();return()=>{active=false;clearTimeout(timer);};
  },[enabled,id]);
  return <div>{enabled?<><label>Send file to phone (5 MB)<input type="file" disabled={busy} onChange={e=>{
    const f=e.target.files[0];e.target.value='';if(f)run(async()=>{
      if(f.size>5242880)throw Error('Choose a file up to 5 MB.');
      await request('send',f);note('Ready to save on phone.');
    });}}/></label>{files.map(f=><div key={f.id}><strong>{f.name}</strong>
    <button disabled={busy} onClick={()=>run(async()=>{
      const url=URL.createObjectURL(await (await request('download/'+f.id)).blob());
      const a=document.createElement('a');a.href=url;a.download=f.name;a.click();setTimeout(()=>URL.revokeObjectURL(url),60000);
      note('Download started. After saving, dismiss to receive another file.');
    })}>Download</button><button disabled={busy} onClick={()=>run(async()=>{await request('dismiss/'+f.id);list([]);})}>Dismiss</button></div>)}</>:
    <button disabled={busy} onClick={()=>run(async()=>{await request('enable');enable(true);})}>Enable files</button>}
    <small role="status">{message}</small></div>;
}
