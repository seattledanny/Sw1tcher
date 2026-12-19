// node tools/audit.js  -> every page x theme x state x time sweep (day every 5 min, week every 90 min), plain + hover/selected.
// Checks: text contrast >= 7:1 against the real opaque background behind each text node, font-size >= 14 px, no console errors.
const {serve,launch,SIZE}=require('./common');
const SWEEP=[]; for(let m=0;m<=1440;m+=5) SWEEP.push(m); for(let m=1440;m<=12960;m+=90) SWEEP.push(m);
// V15 (0.5.0): thin bar states, title step + ⌥Q, search empty/typing/many/none/again, card chat hit, cards filters
const VARIANTS={bar:['','need=0','need=1','split=1','last=gradient','open=search','open=cards','toast=Hello','jumping=2'],
  jump:['','plain=login','digits=1','q=gradient','q=build','q=build&sel=5','q=kubectl','q=a','q=api','icons=1','icons=1&q=lo','tab=closed','tab=closed&q=gradient','tab=closed&cremote=offline&feat=remote','tab=closed&q=zzzz'],
  card:['','id=login','id=cli','id=shader','rename=1','confirm=1','id=login&chat=1','icons=1&id=login','pick=1','icons=1&id=playlist&pick=1','icons=1&id=docs&rename=1'],
  cards:['','plain=login','plain=blog&filter=needs','filter=needs','filter=working','filter=done','feat=remote&mac=local','feat=remote&mac=remote','icons=1',
    /* 0.6.0 */ 'states=0','wrap=login:wait:close:ask,game:wait:fresh:ask,blog:wrap:fresh,api:start:fresh','nudge=login:88,blog:70:2,notes:99&wrap=none','icons=1&nudge=budget:75,playlist:90:1,pricing:71&wrap=none'],
  menu:['','confirm=1','sel=2','id=pricing'],
  title:['id=blog','id=api','id=login','id=docs','id=cli','id=game','id=led','id=shader','id=none','id=api&step=2','id=shader&step=17&dir=-1','id=blog&arm=1','id=budget&step=3&arm=1','id=blog&long=1&step=2','id=playlist&icons=1','id=blog&edit=1','id=docs&edit=1&icons=1','id=budget&icons=1&step=3',
    /* 0.6.0 */ 'id=game','id=docs','id=notes','id=video','id=parts','id=budget','id=printer','id=login&wrap=login:wait:close:ask','id=blog&wrap=blog:wait:fresh:ask','id=playlist&nudge=playlist:91:3','id=pricing&nudge=pricing:70']};
// runs inside the page
function inPage(SWEEP){
  const cv=document.createElement('canvas').getContext('2d',{willReadFrequently:true}); const bad=new Set();
  function rgb(c){ cv.fillStyle='#010203'; cv.fillStyle=c; if(cv.fillStyle==='#010203'&&!/^#010203|rgb\(1, 2, 3\)/.test(c)) bad.add(c); cv.clearRect(0,0,1,1); cv.fillRect(0,0,1,1); const d=cv.getImageData(0,0,1,1).data; return [d[0],d[1],d[2],d[3]]; }
  const L=v=>{v/=255;return v<=.03928?v/12.92:Math.pow((v+.055)/1.055,2.4)}; const lum=a=>.2126*L(a[0])+.7152*L(a[1])+.0722*L(a[2]);
  const ratio=(a,b)=>{ const x=lum(a),y=lum(b); return (Math.max(x,y)+.05)/(Math.min(x,y)+.05); };
  function bgOf(el){ while(el&&el.nodeType===1){ const b=getComputedStyle(el).backgroundColor; if(b&&b!=='transparent'&&b!=='rgba(0, 0, 0, 0)'){ const v=rgb(b); if(v[3]>128) return v; } el=el.parentElement; } return null; }
  function scan(tag,out){ document.querySelectorAll('body *').forEach(el=>{ if(el.closest('script,style')) return;
      const own=[...el.childNodes].some(n=>n.nodeType===3&&n.textContent.trim()) || (el.tagName==='INPUT'&&(el.value||el.placeholder)); if(!own) return;
      const r=el.getBoundingClientRect(); if(!r.width||!r.height) return; if(el.closest('.hidden')) return; const cs=getComputedStyle(el); if(cs.visibility==='hidden') return;
      let o=1,p=el; while(p&&p.nodeType===1){ o*=+getComputedStyle(p).opacity; p=p.parentElement; } if(o<.5) return;
      const txt=(el.tagName==='INPUT'?(el.value||el.placeholder):el.textContent).trim().slice(0,30);
      const fz=parseFloat(cs.fontSize); if(fz<14) out.small.push(tag+' | '+txt+' '+fz+'px');
      const bg=bgOf(el); if(!bg){ out.nobg.push(tag+' | '+txt); return; }
      const col=el.tagName==='INPUT'&&!el.value?getComputedStyle(el,'::placeholder').color:cs.color; const k=ratio(rgb(col),bg);
      out.n++; if(k<out.min){ out.min=k; out.minAt=tag+' | '+txt+' | '+col+' on rgb('+bg.slice(0,3)+')'; } if(k<7) out.fails.push(k.toFixed(2)+' '+tag+' | '+txt); }); }
  const HOV='.row,.mi,.abtn,.hrow,.cd,.tb .b,.fl button,.more,.crow,.tabs .b,.kx,.fsb'; const out={min:99,minAt:'',fails:[],small:[],nobg:[],n:0,screens:0};
  const base=JSON.parse(JSON.stringify(DS));
  const run=(m)=>{ const s=JSON.parse(JSON.stringify(base)); if(m!=null) s.entries.forEach(e=>{ if(e.f!=null) e.f=m; }); s.now=Date.now(); window.sw1.update(s); };
  for(const m of [null,...SWEEP]){ run(m);
    for(const hv of [false,true]){ document.querySelectorAll(HOV).forEach(e=>e.classList.toggle('fh',hv)); scan('f='+m+(hv?' hover':''),out); out.screens++; } }
  document.querySelectorAll('.fh').forEach(e=>e.classList.remove('fh'));
  out.bad=[...bad]; out.fails=[...new Set(out.fails)].slice(0,20); out.small=[...new Set(out.small)].slice(0,20); out.nobg=[...new Set(out.nobg)].slice(0,10); return out; }
(async()=>{ const {server,base}=await serve(); const br=await launch(); const per={}, perPg={}; let total=0, fails=0, small=0; const errs=[];
  for(const t of ['gruvbox','tokyo','plain']) for(const pg of Object.keys(VARIANTS)) for(const v of VARIANTS[pg]){
    const [W,H]=SIZE[pg]; const p=await br.newPage({viewport:{width:W,height:pg==='cards'?H:900}});
    p.on('pageerror',e=>errs.push(pg+' '+v+': '+e.message)); p.on('console',m=>{ if(m.type()==='error') errs.push(pg+' '+v+': '+m.text()); });
    await p.goto(base+pg+'.html?demo=1&theme='+t+'&'+v); await p.waitForTimeout(150);
    const r=await p.evaluate(inPage,SWEEP); await p.close();
    total+=r.screens; fails+=r.fails.length; small+=r.small.length;
    const k=t; if(!per[k]||r.min<per[k].min) per[k]={min:+r.min.toFixed(2),at:pg+'?'+v+' '+r.minAt}; if(!perPg[pg]||r.min<perPg[pg]) perPg[pg]=+r.min.toFixed(2);
    if(r.fails.length||r.small.length||r.nobg.length||r.bad.length) console.log(t,pg,v,JSON.stringify({fails:r.fails,small:r.small,nobg:r.nobg,bad:r.bad}));
  }
  await br.close(); server.close();
  console.log('screens',total,'| text under 7:1:',fails,'| under 14px:',small,'| page errors:',errs.length); errs.slice(0,10).forEach(e=>console.log('  ',e));
  for(const t in per) console.log('lowest',t,per[t].min,'at',per[t].at); console.log('lowest per page',JSON.stringify(perPg)); })();
