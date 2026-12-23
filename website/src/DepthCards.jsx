import React,{useEffect,useState} from 'react';
import './depth.css';

const colors=['iris','jade','amber'];
function tilt(event){
  if(event.pointerType==='touch'||!window.matchMedia('(hover:hover) and (prefers-reduced-motion:no-preference)').matches)return;
  const card=event.currentTarget,box=card.getBoundingClientRect();
  const x=Math.max(0,Math.min(1,(event.clientX-box.left)/box.width));
  const y=Math.max(0,Math.min(1,(event.clientY-box.top)/box.height));
  card.style.setProperty('--rx',((.5-y)*7)+'deg');card.style.setProperty('--ry',((x-.5)*9)+'deg');
  card.style.setProperty('--light',(x*100)+'%');
}
function rest(e){for(const key of ['--rx','--ry','--light'])e.currentTarget.style.removeProperty(key);}

export function DepthCards({items}){
  return <dl className="depth-deck">{items.map(([label,value],i)=>
    <div key={label} className={'prism '+colors[i%3]} onPointerMove={tilt} onPointerLeave={rest}>
      <div className="prism-solid" aria-hidden="true"><i/><i/><i/></div>
      <dt>{label}</dt><dd>{value}</dd>
    </div>)}</dl>;
}
export function HostReadiness(){
  const [health,setHealth]=useState(null);
  useEffect(()=>{
    const controller=new AbortController();let timer;
    async function read(){
      try{const r=await fetch('/health',{cache:'no-store',signal:controller.signal});if(!r.ok)throw Error();
        const h=await r.json();if(!controller.signal.aborted)setHealth(h.service==='RemoteDesk'?h:false);
      }catch{if(!controller.signal.aborted)setHealth(false);}
      if(!controller.signal.aborted)timer=setTimeout(read,5000);
    }
    read();return()=>{controller.abort();clearTimeout(timer);};
  },[]);
  const unknown=health===null?'Checking…':'Unknown';
  return <DepthCards items={[
    ['Host server',health?'Online':health===false?'Unreachable':unknown],
    ['Screen sharing',health?(health.agentOnline?'Available':'Agent offline'):unknown],
    ['Session database',health?(health.database==='connected'?'Connected':'Unavailable'):unknown]]}/>;
}
