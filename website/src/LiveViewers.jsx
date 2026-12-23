import DeviceFiles from './DeviceFiles';
import React,{useCallback,useEffect,useState} from 'react';

async function hostRequest(route,body,signal) {
  const response=await fetch('/api/host/'+route,{method:'POST',signal,
    headers:{'Content-Type':'application/json','X-RemoteDesk-Host':'pairing'},
    body:JSON.stringify(body)});
  if(!response.ok) throw Error((await response.json()).error || 'Host request failed.');
  return response.status===204 ? null : response.json();
}
export default function LiveViewers(){
  const [keys,setKeys]=useState({});
  const [rows,setRows]=useState(null),[error,setError]=useState(''),[pending,setPending]=useState('');
  useEffect(()=>{
    const controller=new AbortController();
    let timer;
    async function poll(){
      try{
        const result=await hostRequest('viewers',{},controller.signal);
        if(!controller.signal.aborted){setRows(result);setError('');}
      }catch(e){if(!controller.signal.aborted)setError(e.message);}
      if(!controller.signal.aborted)timer=setTimeout(poll,1500);
    }
    poll();return()=>{controller.abort();clearTimeout(timer);};
  },[]);
  const remove=useCallback(async row=>{
    if(!window.confirm('Disconnect '+row.name+' from this desktop?'))return;
    setPending(row.id);
    try{await hostRequest('remove',{id:row.id});setRows(previous=>previous.filter(r=>r.id!==row.id));}
    catch(e){setError(e.message);}
    finally{setPending('');}
  },[]);
  return <section className="history viewer-panel"><div className="section-head"><h2>Connected viewers</h2>
    <span>Host controls</span></div><div className="viewer-list">
    {error&&<p role="alert">{error}</p>}
    {rows===null?<p>Loading viewers…</p>:rows.length===0?<p>No active viewers. Pair a phone or browser to see it here.</p>:rows.map(r=>
      <article key={r.id}><div><strong>{r.name}</strong><small>{r.client==='android'?'Android':'Browser'} · {r.control?'Has control':'Viewing'}</small></div>
      {r.client==='android'&&<div><button onClick={async()=>{try{
        const data=await hostRequest('notice-key',{id:r.id,enable:!keys[r.id]});
        setKeys(prev=>({...prev,[r.id]:data.key}));
      }catch(e){setError(e.message);}}}>{keys[r.id]?'Stop forwarding':'Pair notification helper'}</button>
      {keys[r.id]&&<small>Enter in the Windows helper: <code>{keys[r.id]}</code></small>}</div>}
      {r.client==='android'&&<DeviceFiles id={r.id}/>}<button className="outline" disabled={!!pending} onClick={()=>remove(r)}>Disconnect</button></article>)}
    </div></section>;
}
