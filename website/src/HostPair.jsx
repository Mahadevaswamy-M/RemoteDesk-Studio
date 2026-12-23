import React, {useEffect, useRef, useState} from 'react';

const validHost = value => /^(?:\d{1,3}\.){3}\d{1,3}$/.test(value) &&
  !value.startsWith('127.') && value !== '0.0.0.0' &&
  value.split('.').every(part => Number(part) < 256 && String(Number(part)) === part);

export default function HostPair() {
  const [data, setData] = useState(null);
  const [host, setHost] = useState('');
  const [error, setError] = useState('');
  const [attempt, setAttempt] = useState(0);
  const canvas = useRef(null);
  const userSelectedAddress = useRef(false);
  useEffect(() => {
    const controller = new AbortController();
    let loading = false;
    async function load() {
      if (loading || document.hidden) return;
      loading = true;
      try {
        const response = await fetch('/api/host/pairing', {method:'POST', cache:'no-store', headers:{'X-RemoteDesk-Host':'pairing'}, signal:AbortSignal.any([controller.signal, AbortSignal.timeout(4500)])});
        if (!response.ok) throw Error('Open http://localhost:5000 on the host laptop.');
        const next = await response.json();
        if (controller.signal.aborted) return;
        if (!userSelectedAddress.current) setHost(next.addresses[0] || '');
        setData(next); setError('');
      } catch (e) { if (!controller.signal.aborted) {setData(null); setError(e.message);} }
      finally { loading = false; }
    }
    load();
    const timer = window.setInterval(load, 5000);
    window.addEventListener('focus', load);
    document.addEventListener('visibilitychange', load);
    return () => {controller.abort(); window.clearInterval(timer); window.removeEventListener('focus',load); document.removeEventListener('visibilitychange',load);};
  }, [attempt]);
  useEffect(() => {
    if (!data || !validHost(host) || !canvas.current) return;
    const qr = new window.PairingQR(-1,0);
    qr.addData('RD3:'+host+':'+data.pairToken); qr.make();
    const n = qr.getModuleCount(), scale = 10, el = canvas.current;
    el.width = el.height = (n+8)*scale;
    const ctx = el.getContext('2d');
    ctx.fillStyle = '#fff'; ctx.fillRect(0,0,el.width,el.height);
    ctx.fillStyle = '#121526';
    for (let y=0;y<n;y++) for(let x=0;x<n;x++) if(qr.isDark(y,x)) ctx.fillRect((x+4)*scale,(y+4)*scale,scale,scale);
  }, [data, host]);
  return <section className="phone-card">
    <div className="phone-head"><span className="status-ring" aria-hidden="true"/><span>Phone pairing</span></div>
    <h2>Scan to connect</h2>
    <p>Open RemoteDesk on your phone and tap <b>Scan laptop QR</b>.</p>
    <div className="qr-stage">{data && validHost(host) ? <canvas ref={canvas} aria-label="Phone pairing QR code"/> :
      <span role="status">{error || (data?'Enter your laptop Wi-Fi address below.':'Loading pairing code…')}</span>}</div>
    <button className="outline" onClick={()=>{setData(null);setError('');setAttempt(v=>v+1);}}>Refresh pairing code</button>
    {data && <label className="address-label">Laptop address
      <input list="adapters" value={host} spellCheck={false} onChange={e=>{userSelectedAddress.current=true;setHost(e.target.value.trim());}} placeholder="192.168.1.20"/>
      <datalist id="adapters">{data.addresses.map(ip=><option key={ip} value={ip}/>)}</datalist></label>}
  </section>;
}
