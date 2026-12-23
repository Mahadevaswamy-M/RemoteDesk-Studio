const KEYS=new Set(['enter','backspace','tab','esc','up','down','left','right','delete','home','end','pageup','pagedown','space']);
function xy(a){return Number.isFinite(a.x)&&Number.isFinite(a.y)&&a.x>=0&&a.x<=1&&a.y>=0&&a.y<=1;}
function validAction(a){
 if(!a||typeof a!=='object')return null;
 if(a.type==='move'&&xy(a))return {type:'move',x:a.x,y:a.y};
 if(['click','down','up'].includes(a.type)&&xy(a)&&['left','right','double'].includes(a.button)&&(!(a.type==='down'||a.type==='up')||a.button==='left'))return {type:a.type,button:a.button,x:a.x,y:a.y};
 if(a.type==='trackMove' && [a.dx,a.dy].every(v=>Number.isFinite(v)&&Math.abs(v)<=1))
   return {type:'trackMove',dx:a.dx,dy:a.dy};
 if(a.type==='trackClick' && ['left','right'].includes(a.button))
   return {type:'trackClick',button:a.button};
 if(a.type==='release')return {type:'release'};
 if(a.type==='scroll'&&Number.isInteger(a.amount)&&a.amount!==0&&Math.abs(a.amount)<=5)return {type:'scroll',amount:a.amount};
 if(a.type==='key'&&KEYS.has(a.key))return {type:'key',key:a.key};
 if(a.type==='text'&&typeof a.text==='string'&&/^[\x20-\x7e]{1,200}$/.test(a.text))return {type:'text',text:a.text};
 return null;
}
const PROFILES={economy:{width:800,fps:8,quality:50},balanced:{width:1024,fps:12,quality:60},smooth:{width:1280,fps:20,quality:65}};
module.exports={validAction,PROFILES};
