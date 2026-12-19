/* V17 skin browser — shared library for concept-A..D.
   Uses COPIES of the real engine (theme.js, fx.js, x.css from build/ui, copied 12/17) and the 68 real skin files (skins.js).
   - SB.stage(skin, opts): the real bar + title bar markup (x.css classes) with that skin's --x-* vars set on the element,
     so many skins can sit on one page. CSS-only effect layer per tile (cheap). The live bar/title at the top use the real fx.js.
   - SB.live(): mounts the real bar + title at the top of the page (covers Ghostty under the title bar, like Cards).
   - SB.preview(id) on hover, SB.keep(id) on click, Esc = back to what you had. Filters, search, favorites (localStorage).
   Nothing here talks to Swift; in the app the hover/click would post {a:'skinPreview'} / {a:'skin'} like the sw1 menu does. */
'use strict';
(function(){
const T=window.SW1THEME, FX=window.SW1FX||null;
const KNOWN_FX=['off','flow','embers','scan','grain','aurora','pulse','synthgrid','starfield','snow','bokeh','plasma','hologram','glow'];
const esc=s=>String(s==null?'':s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));

/* ---------- the 68 skins, resolved once ---------- */
const SKINS=(window.SKINS||[]).map(raw=>{
  const t=T.resolve(raw), s=t.shader, ov=s.overlay;
  const crt=['scanlines','vignette','flicker','chroma','bloom','grain'].some(k=>(raw.shader&&raw.shader.overlay&&raw.shader.overlay[k])>0);
  const wanted=raw.shader&&raw.shader.mode||'off';
  const fx=s.mode!=='off'?s.mode:(s.rain.on?'rain':(crt?'crt':'off'));
  return {id:t.id,name:t.name,group:raw.group||'',mode:t.mode,blurb:raw.blurb||'',inspiredBy:raw.inspiredBy||'',raw,t,vars:T.vars(t),
    fx, fxWanted:wanted, fxSoon:wanted!=='off'&&!KNOWN_FX.includes(wanted), hasFx:fx!=='off'||(wanted!=='off'),
    contrast:t.contrast.min, isDefault:!!raw.default};
});
const BYID=new Map(SKINS.map(s=>[s.id,s]));
const FX_WORD={off:'none',rain:'rain',crt:'CRT',flow:'flow',embers:'embers',scan:'scan line',grain:'grain',aurora:'aurora',pulse:'pulse',synthgrid:'retro grid',
  starfield:'stars',snow:'snow',bokeh:'bokeh',plasma:'plasma',hologram:'hologram',glow:'glow'};
function fxWord(s){ if(s.fxSoon) return s.fxWanted+' (not on yet)'; return FX_WORD[s.fx]||s.fx; }

/* ---------- favorites ---------- */
const FKEY='sw1-v17-favs';
let FAVS; try{ FAVS=new Set(JSON.parse(localStorage.getItem(FKEY)||'null')||['dark-red','dictate','night-shift','synthwave-84']); }catch(e){ FAVS=new Set(['dark-red','dictate','night-shift']); }
function isFav(id){ return FAVS.has(id); }
function toggleFav(id){ FAVS.has(id)?FAVS.delete(id):FAVS.add(id); try{ localStorage.setItem(FKEY,JSON.stringify([...FAVS])); }catch(e){} emit('fav',id); return FAVS.has(id); }

/* ---------- events ---------- */
const L={}; function on(k,f){ (L[k]=L[k]||[]).push(f); } function emit(k,...a){ (L[k]||[]).forEach(f=>{ try{ f(...a); }catch(e){ console.error(e); } }); }

/* ---------- demo content (a made-up chat, so the preview reads like the real thing) ---------- */
const DEMO={icon:'🎨',name:'blog redesign',pill:['busy','working'],who:'💬 chat',kw:['blog','design'],mac:'',age:'2 min',heat:14,
  about:'Four full-screen gallery mockups for picking a skin. Hover a skin to try it on the real bar; click to keep it; Esc to go back.',ctx:46};
function barHTML(o){ o=o||{};
  const tabs=o.compact?'<span class="tabs"><button class="kb" tabindex="-1">▦ cards</button><button class="kb" tabindex="-1"><span class="nd"></span>now<span class="nc">3</span></button></span>'
    :'<button class="kb newc" tabindex="-1">＋ new chat</button><span class="tabs"><button class="kb" tabindex="-1">▦ cards</button><button class="kb" id="vnow" tabindex="-1"><span class="nd"></span>now<span class="nc">3</span></button><button class="kb" tabindex="-1">◫ split</button></span>';
  return (o.live?'<canvas class="fx"></canvas>':'')+'<div class="cfx"></div>'+
    '<button class="kb logo" tabindex="-1">sw<span class="one">1</span><span class="car">▾</span></button>'+
    '<button class="kb srch" tabindex="-1"><span class="sq">⌕</span><span class="st">search open windows'+(o.compact?'':'<span class="x"> · closed chats · tab to switch</span>')+'</span><span class="r"><span class="kbd">⌥</span><span class="kbd">space</span></span></button>'+
    '<span class="rt">'+(o.skinsBtn?'<button class="kb skb on" tabindex="-1" title="skins: browse all 68">◐ skins</button>':'')+tabs+
    '<button class="kb need" tabindex="-1" data-ny="'+(o.live?'':'')+'"><span class="dot"></span>1 needs you</button></span>'; }
function titleHTML(o){ o=o||{}; const d=Object.assign({},DEMO,o.demo||{}); const f=Math.round(d.ctx/10);
  const cells='<span class="cells" style="--fill:'+d.ctx+'%">'+Array.from({length:10},(_,i)=>'<i'+(i<f?' class="f"':'')+'></i>').join('')+'</span>';
  return (o.live?'<canvas class="fx"></canvas>':'')+'<div class="cfx"></div>'+
    '<span class="xic"><span class="icospot"><span class="ico">'+d.icon+'</span></span></span>'+
    '<div class="mid"><div class="l1"><span class="nm">'+esc(d.name)+'</span><span class="xp '+d.pill[0]+'"><span class="sp"></span><span>'+esc(d.pill[1])+'</span></span><span class="who agent">'+esc(d.who)+'</span></div>'+
    '<div class="l2"><span class="kw">'+d.kw.map(k=>'<span>'+esc(k)+'</span>').join('')+'</span><span class="mac">'+d.mac+'</span><span class="when"><span class="heat"><i style="left:'+d.heat+'%"></i></span><b>'+d.age+'</b></span></div>'+
    (o.compact?'':'<div class="about">'+esc(d.about)+'</div>')+'</div>'+
    '<div class="xact"><div class="ctx"><div class="ctxl"><span>context</span><b>'+d.ctx+'%</b></div>'+cells+'</div>'+(o.compact?'':'<span class="vr"></span><button class="kb fs" tabindex="-1">↻ Fresh start</button>')+'<button class="kb xx" tabindex="-1">✕</button></div>'; }

function setVars(el,s){ for(const [k,v] of Object.entries(s.vars)) el.style.setProperty(k,v);
  const sh=s.t.shader, c=sh.colors; el.style.setProperty('--c1',c[0]||s.t.colors.accent); el.style.setProperty('--c2',c[1]||c[0]||s.t.colors.accent); el.style.setProperty('--c3',c[2]||c[1]||c[0]||s.t.colors.accent);
  el.style.setProperty('--fxo',String(Math.max(.25,Math.min(1,sh.strength/100*1.6)))); el.style.setProperty('--fxs',(2+(100-sh.speed)/14).toFixed(1)+'s');
  el.style.setProperty('--rain',sh.rain.tint==='green'?'#3dff7a':sh.rain.tint==='custom'&&sh.rain.color?sh.rain.color:sh.rain.tint==='accent'?s.t.colors.accent:'#9fd8ff');
  const ov=sh.overlay; el.style.setProperty('--scl',String(ov.scanlines>1?ov.scanlines/100:ov.scanlines)); el.style.setProperty('--vig',String(ov.vignette>1?ov.vignette/100:ov.vignette));
  const g=s.raw.shader&&s.raw.shader.overlay&&s.raw.shader.overlay.grain||0; el.style.setProperty('--grn',String(g));
  el.dataset.fx=s.fx; el.dataset.mode=s.mode; el.dataset.float=s.t.shadow.float; el.dataset.area=sh.mode!=='off'?sh.area:(sh.rain.on?sh.rain.area:'bar+title');
  el.dataset.skin=s.id; el.classList.toggle('halo',!!sh.overlay.halo&&s.fx!=='off'); }

/* the real bar + title bar for one skin. opts: {w:860, compact:true, scale:.35, parts:'both'|'bar'|'title', demo:{}} */
function stage(s,opts){ opts=Object.assign({w:860,compact:true,scale:.35,parts:'both'},opts||{});
  if(typeof s==='string') s=BYID.get(s);
  const wrap=document.createElement('div'); wrap.className='sbsc';
  const st=document.createElement('div'); st.className='stg'; st.style.width=opts.w+'px'; setVars(st,s);
  const bh=s.t.shape.barH, th=s.t.shape.titleH, H=(opts.parts!=='title'?bh:0)+(opts.parts!=='bar'?th:0);
  st.innerHTML=(opts.parts!=='title'?'<div class="pb"><div class="xb">'+barHTML(opts)+'</div></div>':'')+(opts.parts!=='bar'?'<div class="pt"><div class="xt">'+titleHTML(opts)+'</div></div>':'');
  st.style.transform='scale('+opts.scale+')'; wrap.style.width=Math.round(opts.w*opts.scale)+'px'; wrap.style.height=Math.round(H*opts.scale)+'px';
  wrap.appendChild(st); wrap._skin=s; return wrap; }

/* ---------- the live bar + title at the top (real engine: theme.js apply + fx.js canvases) ---------- */
let LIVE=null, had=null, kept=null, showing=null, leaveT=0, opened=Date.now();
function live(host,opts){ opts=opts||{};
  host.classList.add('live','stg'); host.innerHTML='<div class="pb"><div class="xb" id="lbar">'+barHTML({live:true,skinsBtn:true})+'</div></div><div class="pt"><div class="xt" id="ltitle">'+titleHTML({live:true})+'</div><div class="xfade"></div></div>';
  LIVE={host,bar:host.querySelector('#lbar'),title:host.querySelector('#ltitle')};
  if(FX){ try{ FX.attach({canvas:LIVE.bar.querySelector('canvas.fx'),area:'bar',yOffset:0}); FX.attach({canvas:LIVE.title.querySelector('canvas.fx'),area:'title',yOffset:44}); }catch(e){ console.warn(e); } }
  const start=new URLSearchParams(location.search).get('skin')||'dark-red';
  had=kept=start; paint(start,false);
  document.addEventListener('keydown',key);
  return LIVE; }
function paint(id,isPreview){ const s=BYID.get(id); if(!s||!LIVE) return; showing=id;
  const t=T.apply(Object.assign({},s.raw,{preview:!!isPreview&&id!==kept}));
  setVars(LIVE.host,s);   /* scope vars on the live block too (so tiles + live never fight) */
  if(FX){ try{ FX.attach({canvas:LIVE.title.querySelector('canvas.fx'),area:'title',yOffset:t.shape.barH}); FX.setTheme(t); FX.setVisible(true);
    const nm=LIVE.title.querySelector('.nm'); if(isPreview&&FX.titleIn&&!matchMedia('(prefers-reduced-motion: reduce)').matches) FX.titleIn(nm,t.motion.titleIn.style,380);
    const nb=LIVE.bar.querySelector('.need'); if(FX.needsYou) FX.needsYou(nb,t.motion.needsYou.style,t.motion.needsYou.speed); }catch(e){ console.warn(e); } }
  document.body.dataset.showing=id; emit('show',s,!!isPreview&&id!==kept); }
function preview(id){ clearTimeout(leaveT); if(id!==showing) paint(id,true); }
function unpreview(){ clearTimeout(leaveT); leaveT=setTimeout(()=>{ if(showing!==kept) paint(kept,false); },140); }
function keep(id){ kept=id; paint(id,false); toast('✓ '+BYID.get(id).name+' kept · Esc = back to '+BYID.get(had).name); emit('keep',BYID.get(id)); }
function back(){ kept=had; paint(had,false); toast('↩ back to '+BYID.get(had).name+' (what you had)'); emit('keep',BYID.get(had)); }
function key(ev){ if(ev.key==='Escape'){ ev.preventDefault(); if(document.activeElement&&document.activeElement.matches('input')&&document.activeElement.value){ document.activeElement.value=''; document.activeElement.dispatchEvent(new Event('input')); return; } back(); } }
let toastT=0; function toast(msg){ let t=document.getElementById('sbtoast'); if(!t){ t=document.createElement('div'); t.id='sbtoast'; document.body.appendChild(t); }
  t.textContent=msg; t.classList.add('show'); clearTimeout(toastT); toastT=setTimeout(()=>t.classList.remove('show'),2600); }

/* ---------- filters + search ---------- */
const FILTERS=[['all','All'],['dark','Dark'],['light','Light'],['fx','Effects'],['fav','★ Favorites']];
function match(s,f,q){ if(f==='dark'&&s.mode!=='dark') return false; if(f==='light'&&s.mode!=='light') return false; if(f==='fx'&&!s.hasFx) return false; if(f==='fav'&&!isFav(s.id)) return false;
  if(q){ q=q.toLowerCase(); return (s.name+' '+s.group+' '+s.blurb+' '+s.inspiredBy+' '+fxWord(s)+' '+s.mode).toLowerCase().includes(q); } return true; }
function counts(q){ const o={}; for(const [k] of FILTERS) o[k]=SKINS.filter(s=>match(s,k,q)).length; return o; }
/* a filter bar: chips + search box. host gets .sbf; calls back with (filter,query) */
function filterBar(host,cb,opts){ opts=opts||{}; let f='all', q='';
  host.classList.add('sbf'); host.innerHTML='<div class="chips" role="tablist">'+FILTERS.map(([k,l])=>'<button class="chip'+(k==='all'?' on':'')+'" data-f="'+k+'">'+l+' <b></b></button>').join('')+'</div>'+
    '<label class="sbq"><span>⌕</span><input type="search" placeholder="'+(opts.ph||'search skins…')+'" spellcheck="false"><span class="gk">/</span></label>';
  const inp=host.querySelector('input');
  const up=()=>{ const c=counts(q); host.querySelectorAll('.chip').forEach(b=>{ b.classList.toggle('on',b.dataset.f===f); b.querySelector('b').textContent=c[b.dataset.f]; }); cb(f,q); };
  host.addEventListener('click',ev=>{ const b=ev.target.closest('.chip'); if(!b) return; f=b.dataset.f; up(); });
  inp.addEventListener('input',()=>{ q=inp.value.trim(); up(); });
  document.addEventListener('keydown',ev=>{ if(ev.key==='/'&&document.activeElement!==inp){ ev.preventDefault(); inp.focus(); } });
  on('fav',()=>up()); up(); return {get f(){ return f; },get q(){ return q; },refresh:up}; }

/* ---------- grid keyboard: arrows move, Enter keeps, F stars ---------- */
function arrowNav(container,sel){
  container.addEventListener('keydown',ev=>{ const cur=ev.target.closest(sel); if(!cur) return;
    if(ev.key==='Enter'){ ev.preventDefault(); keep(cur.dataset.id); return; }
    if(ev.key==='f'||ev.key==='F'){ ev.preventDefault(); toggleFav(cur.dataset.id); return; }
    const dirs={ArrowLeft:[-1,0],ArrowRight:[1,0],ArrowUp:[0,-1],ArrowDown:[0,1]}, d=dirs[ev.key]; if(!d) return; ev.preventDefault();
    const items=[...container.querySelectorAll(sel)].filter(e=>e.offsetParent), r=cur.getBoundingClientRect(), cx=r.left+r.width/2, cy=r.top+r.height/2;
    let best=null, bd=1e9;
    for(const e of items){ if(e===cur) continue; const q=e.getBoundingClientRect(), x=q.left+q.width/2, y=q.top+q.height/2, dx=x-cx, dy=y-cy;
      if(d[0]&&(Math.sign(dx)!==d[0]||Math.abs(dy)>r.height*.6)) continue; if(d[1]&&(Math.sign(dy)!==d[1]||Math.abs(dy)<4)) continue;
      const dist=d[0]?Math.abs(dx):Math.abs(dy)*3+Math.abs(dx); if(dist<bd){ bd=dist; best=e; } }
    if(!best&&d[0]){ const i=items.indexOf(cur); best=items[i+d[0]]; }
    if(best){ best.focus(); best.scrollIntoView({block:'nearest',inline:'nearest'}); } }); }
/* hover + focus = preview; leaving the gallery = back to kept */
function wire(container,sel){
  container.addEventListener('mouseover',ev=>{ const t=ev.target.closest(sel); if(t&&!ev.target.closest('.star')) preview(t.dataset.id); });
  container.addEventListener('mouseleave',unpreview);
  container.addEventListener('focusin',ev=>{ const t=ev.target.closest(sel); if(t) preview(t.dataset.id); });
  container.addEventListener('click',ev=>{ const st=ev.target.closest('.star'); if(st){ ev.stopPropagation(); const on=toggleFav(st.dataset.id); st.classList.toggle('on',on); st.textContent=on?'★':'☆'; return; }
    const t=ev.target.closest(sel); if(t) keep(t.dataset.id); });
  arrowNav(container,sel);
  /* only animate effects on tiles you can see */
  if('IntersectionObserver' in window){ const io=new IntersectionObserver(es=>es.forEach(e=>e.target.classList.toggle('vis',e.isIntersecting)),{root:null,rootMargin:'80px'});
    const obs=()=>container.querySelectorAll('.stg:not(.live)').forEach(e=>{ if(!e._io){ e._io=1; io.observe(e); } }); obs(); new MutationObserver(obs).observe(container,{childList:true,subtree:true}); } }
function star(id){ const on=isFav(id); return '<button class="star'+(on?' on':'')+'" data-id="'+id+'" tabindex="-1" title="favorite (F)">'+(on?'★':'☆')+'</button>'; }
function swatches(s,keys){ keys=keys||['bar','titleFill','accent','text','alert','meter']; const c=Object.assign({},s.t.colors,s.t.derived);
  return '<span class="sw">'+keys.map(k=>'<i style="background:'+c[k]+'" title="'+k+' '+c[k]+'"></i>').join('')+'</span>'; }
/* hue family for the paint-chip concept */
function family(s){ const h=T.norm(s.t.colors.titleFill), a=T.norm(s.t.colors.accent);
  const hsl=x=>{ let [r,g,b]=[1,3,5].map(i=>parseInt(x.substr(i,2),16)/255); const M=Math.max(r,g,b),m=Math.min(r,g,b),l=(M+m)/2; let hh=0,ss=0;
    if(M!==m){ const d=M-m; ss=l>.5?d/(2-M-m):d/(M+m); hh=M===r?((g-b)/d+(g<b?6:0)):M===g?(b-r)/d+2:(r-g)/d+4; hh*=60; } return [hh,ss,l]; };
  if(s.mode==='light') return ['light',hsl(a)[0]];
  let [hh,ss]=hsl(h); if(ss<.18){ const A=hsl(a); if(A[1]<.25) return ['mono',hsl(h)[2]]; hh=A[0]; }
  if(hh<35||hh>=335) return ['warm',hh<35?hh+360:hh]; if(hh<75) return ['warm',hh+360]; if(hh<170) return ['green',hh]; if(hh<255) return ['blue',hh]; return ['neon',hh]; }

window.SB={barHTML,titleHTML,setVars,DEMO,SKINS,BYID,stage,live,preview,unpreview,keep,back,toast,filterBar,match,counts,wire,star,swatches,fxWord,isFav,toggleFav,family,on,esc,
  get kept(){ return kept; }, get had(){ return had; }, get showing(){ return showing; }};
})();
