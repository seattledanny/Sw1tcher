/* V18 Skin Studio — shared core for take-1..3.
   Edits ONE skin recipe in the real schema (build/ui/themes/*.json: colors, shape, shading, shadow, shader, overlay, motion, type)
   and paints it live on the real bar + title (theme.js + fx.js copies) and 2 window cards. Every change shows at once.
   New fields the studio adds (need schema + engine support):
     type.nameFamily  display font for the chat name only        type.aboutSize / type.buttonSize  px
     terminal {style, strength}  matching Ghostty shader (optional step 7)
   API: window.ST  (see bottom). Takes only build the layout + controls; all state lives here. */
'use strict';
(function(){
const T=window.SW1THEME, FX=window.SW1FX||null, SB=window.SB;
const clone=o=>JSON.parse(JSON.stringify(o));
const esc=s=>String(s==null?'':s).replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const rnd=(a,b)=>a+Math.random()*(b-a), ri=(a,b)=>Math.round(rnd(a,b)), pick=a=>a[Math.floor(Math.random()*a.length)];

/* ---------- steps ---------- */
const STEPS=[
  {id:'start',  n:1,title:'Start from', hint:'Blank, one of the 68 skins, or type a vibe.'},
  {id:'colors', n:2,title:'Colors',     hint:'Pick 3. The other 8 fill in. We warn if text gets hard to read.'},
  {id:'fonts',  n:3,title:'Fonts',      hint:'A coding font for everything, a fun one for the chat name.'},
  {id:'size',   n:4,title:'Size',       hint:'How big: chat name, about line, buttons. Bar, title, corners.'},
  {id:'bg',     n:5,title:'Background', hint:'Solid, gradient, or a moving shader.'},
  {id:'fx',     n:6,title:'Effects',    hint:'Scanlines, glow, grain, how the name comes in, how "needs you" calls.'},
  {id:'ghostty',n:7,title:'Ghostty',    hint:'Optional: a matching shader for the terminal itself.'},
  {id:'save',   n:8,title:'Name + save',hint:'It shows up in your skins as your own.'}];

/* ---------- fonts (all OFL, engine/fonts/README.md) ---------- */
const FONTS={
  code:[['Geist Mono','Geist Mono'],['JetBrains Mono','JetBrains Mono'],['Fira Code','Fira Code'],['IBM Plex Mono','IBM Plex Mono'],['Space Mono','Space Mono'],['Menlo','Menlo (Mac)'],['Monaco','Monaco (Mac)']],
  display:[['','Same as code'],['Bungee','Bungee'],['Monoton','Monoton'],['Press Start 2P','Press Start 2P'],['VT323','VT323'],['Major Mono Display','Major Mono'],
    ['Silkscreen','Silkscreen'],['Righteous','Righteous'],['Orbitron','Orbitron'],['Rubik Glitch','Rubik Glitch'],['Shrikhand','Shrikhand']]};
/* some display fonts run wide or tall: scale the name so it still fits the title bar */
const NAME_SCALE={'Press Start 2P':.62,'Monoton':.86,'Bungee':.9,'Silkscreen':.86,'VT323':1.25,'Orbitron':.92,'Major Mono Display':.92,'Rubik Glitch':.95};

/* ---------- words for the pickers ---------- */
const SHADERS=[['off','none'],['aurora','aurora'],['starfield','stars'],['rain','rain'],['snow','snow'],['synthgrid','retro grid'],['embers','embers'],
  ['bokeh','bokeh'],['plasma','plasma'],['glow','glow'],['pulse','breathe'],['hologram','hologram'],['grain','grain'],['flow','flow'],['scan','scan line']];
const SHUFFLE_SHADERS=['aurora','starfield','rain','snow','synthgrid','embers','bokeh','plasma','glow','hologram'];  /* no scan/flow: nothing that runs along the bar */
const TITLE_IN=[['plain','plain'],['fade','fade'],['type','type'],['decode','decode'],['neon','neon'],['drop','drop'],['holo','holo']];
const NEEDS=[['blink','blink'],['pulse','pulse'],['glow','glow'],['ring','ring'],['shock','shock']];
const TERM=[['off','none'],['match','colors only'],['crt','CRT'],['rain','rain'],['glow','bloom'],['stars','stars'],['grain','film grain']];
const SLOTS=[['bar','background','base'],['accent','accent','base'],['text','text','base'],['titleFill','title bar'],['titleText','title text'],['alert','needs-you'],
  ['alertFill','needs-you fill'],['onAlert','on needs-you'],['ground','behind'],['meter','meter'],['status','status']];
const BASE3=['bar','accent','text'];

/* ---------- blank + vibes (canned "first drafts") ---------- */
const BLANK={$schema:'sw1tcher-theme/1',id:'my-skin',name:'My skin',group:'Mine',mode:'dark',colors:{bar:'#16161a',accent:'#8aa4ff',text:'#f1f0ec'},
  shape:{layout:'roomy',barH:44,titleH:148,nameSize:32,radius:{chip:6,search:10,tabs:10,button:10,icon:14,window:14}},
  shading:{barTop:0,barBottom:0,bevel:10,titleTop:0,titleBottom:0},shader:{mode:'off',strength:35,speed:40,rain:{on:false},overlay:{scanlines:0,vignette:0,bloom:0,halo:false,grain:0}},
  motion:{needsYou:{style:'pulse',speed:1.1},titleIn:{style:'fade',ms:450}},type:{family:'Geist Mono',nameFamily:'',aboutSize:15,buttonSize:14,nameWeight:700},terminal:{style:'off',strength:40}};
function V(name,c,o){ return Object.assign({name,colors:c},o); }
const VIBES=[
  {k:/rain|tokyo|neon|cyber|night city|blade/,r:V('Rainy neon',{bar:'#0a0c18',accent:'#ff3fa4',text:'#e8f1ff'},{shader:{mode:'glow',strength:30,speed:30,colors:['#ff3fa4','#3fd0ff'],rain:{on:true,area:'bar+title',amount:140,speed:60,tint:'custom',color:'#7fdcff'},overlay:{bloom:30,halo:true}},
    type:{family:'JetBrains Mono',nameFamily:'Orbitron'},motion:{titleIn:{style:'neon',ms:600},needsYou:{style:'glow',speed:1.2}},shading:{barTop:4,barBottom:30,titleTop:6,titleBottom:40},terminal:{style:'rain',strength:45}})},
  {k:/forest|moss|camp|wood|pine|cabin/,r:V('Forest cabin',{bar:'#0f1912',accent:'#8fcf6a',text:'#eef3e2'},{shader:{mode:'bokeh',strength:28,speed:20,colors:['#8fcf6a','#e8c36a']},type:{family:'IBM Plex Mono',nameFamily:'Righteous'},
    motion:{titleIn:{style:'fade',ms:600},needsYou:{style:'pulse',speed:.9}},shading:{barTop:4,barBottom:24,titleTop:6,titleBottom:30},terminal:{style:'grain',strength:30}})},
  {k:/sunset|beach|miami|summer|tropic/,r:V('Sunset drive',{bar:'#1e0f26',accent:'#ff8a3d',text:'#fff1e6'},{shader:{mode:'synthgrid',area:'title',strength:45,speed:45,colors:['#ff5fa2','#ff8a3d']},type:{family:'Space Mono',nameFamily:'Shrikhand'},
    motion:{titleIn:{style:'drop',ms:500},needsYou:{style:'ring',speed:1}},shading:{barTop:6,barBottom:36,titleTop:10,titleBottom:46},terminal:{style:'glow',strength:35}})},
  {k:/arcade|8.?bit|retro|game|pixel|nes/,r:V('Arcade',{bar:'#06060a',accent:'#00e5ff',text:'#f8f8f8'},{shader:{mode:'starfield',strength:50,speed:55,colors:['#00e5ff','#ff3fd8']},type:{family:'Space Mono',nameFamily:'Press Start 2P'},
    shape:{radius:{chip:0,search:0,tabs:0,button:0,icon:0,window:0}},motion:{titleIn:{style:'type',ms:500},needsYou:{style:'blink',speed:1.4}},overlay:{},terminal:{style:'crt',strength:50}},{scan:30})},
  {k:/paper|clean|minimal|light|calm|office/,r:V('Clean paper',{bar:'#f4efe6',accent:'#2f5d8a',text:'#1d1d1f'},{mode:'light',shader:{mode:'grain',strength:25},type:{family:'IBM Plex Mono',nameFamily:''},
    motion:{titleIn:{style:'fade',ms:400},needsYou:{style:'pulse',speed:.9}},terminal:{style:'match',strength:0}})},
  {k:/snow|ice|winter|frost|glacier|cold/,r:V('First snow',{bar:'#0d1622',accent:'#9fd8ff',text:'#eef6ff'},{shader:{mode:'snow',strength:55,speed:30,colors:['#ffffff','#9fd8ff']},type:{family:'JetBrains Mono',nameFamily:'Major Mono Display'},
    motion:{titleIn:{style:'fade',ms:700},needsYou:{style:'glow',speed:.9}},shading:{barTop:6,barBottom:20,titleTop:10,titleBottom:34},terminal:{style:'stars',strength:30}})},
  {k:/fire|lava|ember|hell|forge|heat/,r:V('Forge',{bar:'#170806',accent:'#ff5a1f',text:'#ffeedd'},{shader:{mode:'embers',area:'bar+title',strength:55,speed:45,colors:['#ff5a1f','#ffb347']},type:{family:'Geist Mono',nameFamily:'Bungee'},
    motion:{titleIn:{style:'drop',ms:450},needsYou:{style:'shock',speed:1.2}},shading:{barTop:4,barBottom:30,titleTop:8,titleBottom:40},terminal:{style:'glow',strength:40}})},
  {k:/space|galaxy|star|cosmic|nasa|moon/,r:V('Deep space',{bar:'#070818',accent:'#9b7bff',text:'#ece9ff'},{shader:{mode:'starfield',area:'bar+title',strength:60,speed:35,colors:['#ffffff','#9b7bff']},type:{family:'Fira Code',nameFamily:'Orbitron'},
    motion:{titleIn:{style:'holo',ms:600},needsYou:{style:'ring',speed:1}},terminal:{style:'stars',strength:45}})},
  {k:/vapor|90s|mall|y2k|dream/,r:V('Vapor mall',{bar:'#2a1140',accent:'#ff71ce',text:'#fdf6ff'},{shader:{mode:'synthgrid',area:'bar+title',strength:40,speed:35,colors:['#01cdfe','#ff71ce']},type:{family:'Space Mono',nameFamily:'VT323'},
    motion:{titleIn:{style:'holo',ms:600},needsYou:{style:'glow',speed:1}},shading:{barTop:8,barBottom:30,titleTop:14,titleBottom:46},terminal:{style:'crt',strength:35}})},
  {k:/crt|terminal|hacker|matrix|green|phosphor/,r:V('Phosphor',{bar:'#020a04',accent:'#33ff66',text:'#c8ffd0'},{shader:{mode:'off',rain:{on:true,area:'bar+title',amount:120,speed:55,tint:'green'}},type:{family:'Fira Code',nameFamily:'VT323'},
    motion:{titleIn:{style:'decode',ms:600},needsYou:{style:'blink',speed:1.3}},terminal:{style:'crt',strength:55}},{scan:35})}];
function hsl2hex(h,s,l){ s/=100; l/=100; const k=n=>(n+h/30)%12, a=s*Math.min(l,1-l), f=n=>l-a*Math.max(-1,Math.min(k(n)-3,Math.min(9-k(n),1)));
  return '#'+[f(0),f(8),f(4)].map(x=>Math.round(x*255).toString(16).padStart(2,'0')).join(''); }
function hexHue(h){ const [r,g,b]=[1,3,5].map(i=>parseInt(h.substr(i,2),16)/255), M=Math.max(r,g,b), m=Math.min(r,g,b); if(M===m) return 0; const d=M-m;
  let x=M===r?((g-b)/d+(g<b?6:0)):M===g?(b-r)/d+2:(r-g)/d+4; return x*60; }
function hash(s){ let h=2166136261; for(const c of s) h=Math.imul(h^c.charCodeAt(0),16777619); return h>>>0; }
function vibe(text){ text=String(text||'').trim(); const lo=text.toLowerCase();
  for(const v of VIBES) if(v.k.test(lo)){ const r=fromBlank(clone(v.r)); r.name=cap(text)||v.r.name; r.vibe=text; return r; }
  /* unknown words: a palette from the words themselves (same words = same draft) */
  const h=hash(lo), hue=h%360, light=(h>>9)%5===0;
  const r=fromBlank({name:cap(text)||'My vibe',colors:light?{bar:hsl2hex(hue,30,94),accent:hsl2hex((hue+150)%360,60,38),text:hsl2hex(hue,20,12)}:{bar:hsl2hex(hue,40,7),accent:hsl2hex((hue+150)%360,85,62),text:hsl2hex(hue,25,94)},
    shader:{mode:SHUFFLE_SHADERS[(h>>4)%SHUFFLE_SHADERS.length],strength:40,speed:40},type:{nameFamily:FONTS.display[1+(h>>7)%(FONTS.display.length-1)][0]},mode:light?'light':'dark'});
  r.vibe=text; return r; }
function cap(s){ s=String(s||'').trim().slice(0,28); return s?s[0].toUpperCase()+s.slice(1):''; }
function fromBlank(o){ const r=clone(BLANK); const scan=arguments[1];
  for(const k of Object.keys(o)){ if(o[k]&&typeof o[k]==='object'&&!Array.isArray(o[k])&&r[k]&&typeof r[k]==='object') r[k]=deepMerge(r[k],o[k]); else r[k]=o[k]; }
  if(o.mode) r.mode=o.mode; else r.mode=T.isDark(T.norm(r.colors.bar))?'dark':'light';
  return r; }
function deepMerge(a,b){ const out=clone(a); for(const [k,v] of Object.entries(b||{})){ if(v&&typeof v==='object'&&!Array.isArray(v)&&out[k]&&typeof out[k]==='object') out[k]=deepMerge(out[k],v); else out[k]=clone(v); } return out; }
/* arcade + phosphor ask for CRT lines */
VIBES[3].r.shader.overlay={scanlines:30,vignette:25,halo:true}; VIBES[9].r.shader.overlay={scanlines:35,vignette:30,bloom:20,halo:true};

/* ---------- state ---------- */
let R=clone(BLANK), TUNED=new Set(), HIST=[], FUT=[], histT=0, startedFrom='blank';
const L={}; function on(k,f){ (L[k]=L[k]||[]).push(f); } function emit(k,...a){ (L[k]||[]).forEach(f=>{ try{ f(...a); }catch(e){ console.error(e); } }); }
function getp(o,p){ return p.split('.').reduce((x,k)=>x==null?undefined:x[k],o); }
function setp(o,p,v){ const ks=p.split('.'); let x=o; for(let i=0;i<ks.length-1;i++){ if(x[ks[i]]==null||typeof x[ks[i]]!=='object') x[ks[i]]={}; x=x[ks[i]]; } x[ks[ks.length-1]]=v; }
function snap(){ clearTimeout(histT); histT=setTimeout(()=>{ HIST.push(JSON.stringify({R,T:[...TUNED]})); if(HIST.length>80) HIST.shift(); FUT=[]; emit('hist'); },350); }
function restore(s){ const o=JSON.parse(s); R=o.R; TUNED=new Set(o.T); paint(); emit('change','*'); }
function undo(){ if(HIST.length<2) return; FUT.push(HIST.pop()); restore(HIST[HIST.length-1]); emit('hist'); }
function redo(){ if(!FUT.length) return; const s=FUT.pop(); HIST.push(s); restore(s); emit('hist'); }

/* fill what the studio leaves open: the 8 non-base color slots (unless hand-tuned), alert from the accent's hue */
function effective(){ const r=clone(R); r.colors=r.colors||{};
  for(const k of Object.keys(r.colors)) if(!BASE3.includes(k)&&!TUNED.has(k)&&startedFrom==='studio') delete r.colors[k];
  if(!r.colors.alert){ const a=T.norm(r.colors.accent)||'#8aa4ff', h=hexHue(a), redish=h<25||h>335, dark=r.mode!=='light'; r.colors.alert=redish?(dark?'#ffb02e':'#a85a00'):(dark?'#ff5a47':'#c4241a'); }
  r.mode=T.isDark(T.norm(r.colors.bar)||'#000000')?'dark':'light';
  return r; }
function set(path,v,o){ o=o||{}; setp(R,path,v);
  if(path.startsWith('colors.')){ const k=path.slice(7); if(BASE3.includes(k)){ startedFrom='studio'; } else TUNED.add(k); }
  if(!o.quiet) snap(); paint(); emit('change',path); }
function get(path){ return getp(R,path); }
function load(raw,from){ R=fromBlank(clone(raw)); R.$schema='sw1tcher-theme/1'; R.group='Mine'; TUNED=new Set(); startedFrom=from||'skin';
  if(from==='skin'){ /* a full skin keeps all 11 of its colors until you change one of the base 3 */ startedFrom='skin'; }
  R.type=Object.assign({family:'Geist Mono',nameFamily:'',aboutSize:15,buttonSize:14,nameWeight:700},R.type||{}); R.terminal=Object.assign({style:'off',strength:40},R.terminal||{});
  snap(); paint(true); emit('change','*'); }
function start(kind,arg){
  if(kind==='blank'){ load(BLANK,'studio'); return 'Blank'; }
  if(kind==='skin'){ const s=SB.BYID.get(arg); if(!s) return; const raw=clone(s.raw); raw.id='my-'+s.id; raw.name=s.name+' (mine)'; load(raw,'skin'); return s.name; }
  if(kind==='vibe'){ const r=vibe(arg); load(r,'studio'); return r.name; } }
/* pick 3: the base colors; the other 8 re-derive */
function pick3(bar,accent,text){ R.colors=R.colors||{}; if(bar) R.colors.bar=bar; if(accent) R.colors.accent=accent; if(text) R.colors.text=text; startedFrom='studio'; snap(); paint(); emit('change','colors.*'); }
function untune(k){ TUNED.delete(k); if(R.colors) delete R.colors[k]; snap(); paint(); emit('change','colors.'+k); }

/* ---------- resolved view (what is painted) ---------- */
let CUR=null;
function resolved(){ return CUR; }
function slots(){ const t=CUR; if(!t) return []; return SLOTS.map(([k,label,base])=>({k,label,base:!!base,hex:t.colors[k],auto:!base&&!TUNED.has(k)&&startedFrom!=='skin'})); }
/* readability: what you picked vs what is painted (theme.js nudges every word to >= 7:1) */
function readability(){ const e=effective(), t=CUR; const picked=T.norm(e.colors.text), bar=T.norm(e.colors.bar); const ratio=T.cr(picked,bar);
  const level=ratio>=7?'good':ratio>=4.5?'ok':'hard';
  return {ratio:Math.round(ratio*10)/10,level,picked,painted:t&&t.colors.text,nudged:!!t&&t.colors.text!==picked,min:t&&t.contrast.min,fixed:t?t.contrast.fixed:[],
    word:level==='good'?'Easy to read':level==='ok'?'Readable, a bit soft':'Hard to read'}; }
function useFix(){ if(CUR) set('colors.text',CUR.colors.text); }

/* ---------- live painting ---------- */
let LIVE=null, CARDS=null, TERMS=[], rafP=0, lastName='', lastTI='';
function fxOf(t,raw){ const s=t.shader; const ov=raw.shader&&raw.shader.overlay||{}; const crt=['scanlines','vignette','bloom','grain'].some(k=>ov[k]>0);
  return s.mode!=='off'?s.mode:(s.rain.on?'rain':(crt?'crt':'off')); }
function paint(force){ if(rafP&&!force) return; if(force){ cancelAnimationFrame(rafP); rafP=0; doPaint(); return; } rafP=requestAnimationFrame(()=>{ rafP=0; doPaint(); }); }
function doPaint(){
  const raw=effective(); const t=T.apply(raw); if(!t) return; CUR=t;
  const root=document.documentElement.style, ty=R.type||{};
  const nf=ty.nameFamily||'', ns=NAME_SCALE[nf]||1;
  root.setProperty('--x-nameFont',nf?'"'+nf+'",'+getComputedStyle(document.documentElement).getPropertyValue('--x-font'):'var(--x-font)');
  root.setProperty('--st-nameScale',String(ns)); root.setProperty('--st-about',(ty.aboutSize||15)+'px'); root.setProperty('--st-btn',(ty.buttonSize||14)+'px');
  root.setProperty('--st-grain',String(((raw.shader||{}).overlay||{}).grain||0));
  document.body.dataset.stLayout=t.shape.layout==='compact'?'compact':'roomy';
  const s={id:t.id,t,raw,vars:T.vars(t),mode:t.mode,fx:fxOf(t,raw)};
  if(LIVE){ SB.setVars(LIVE.host,s); LIVE.host.style.setProperty('--st-grain',root.getPropertyValue('--st-grain'));
    if(FX){ try{ FX.attach({canvas:LIVE.title.querySelector('canvas.fx'),area:'title',yOffset:t.shape.barH}); FX.setTheme(t); FX.setVisible(true);
      const nb=LIVE.bar.querySelector('.need'); if(FX.needsYou) FX.needsYou(nb,t.motion.needsYou.style,t.motion.needsYou.speed);
      const key=nf+'|'+t.motion.titleIn.style; if(key!==lastTI){ lastTI=key; replayTitle(); } }catch(e){ console.warn(e); } }
    const nm=LIVE.title.querySelector('.nm'); if(nm&&R.name&&nm.dataset.fixed!=='1'){} }
  if(CARDS) CARDS.forEach(c=>{ c.dataset.ny=t.motion.needsYou.style; c.style.setProperty('--ny-s',(1.6/t.motion.needsYou.speed).toFixed(2)+'s'); });
  TERMS.forEach(paintTerm);
  emit('paint',t); }
function replayTitle(){ if(!LIVE||!FX||!FX.titleIn||!CUR) return; const nm=LIVE.title.querySelector('.nm'); try{ FX.titleIn(nm,CUR.motion.titleIn.style,CUR.motion.titleIn.ms||450); }catch(e){} }
function replayNeeds(){ if(!LIVE||!FX||!CUR) return; const nb=LIVE.bar.querySelector('.need'); try{ FX.needsYou(nb,null); FX.needsYou(nb,CUR.motion.needsYou.style,CUR.motion.needsYou.speed); }catch(e){} }

/* the real bar + title, fixed at the top (like the app: the studio covers Ghostty under the title bar) */
function mount(host,opts){ opts=opts||{};
  host.classList.add('live','stg'); host.innerHTML='<div class="pb"><div class="xb" id="lbar">'+SB.barHTML({live:true})+'</div></div><div class="pt"><div class="xt" id="ltitle">'+
    SB.titleHTML({live:true,demo:{icon:'🎨',name:'skin studio',about:'Build a skin from the ground up. Every change shows here at once: this bar, this title bar and the cards.',kw:['Sw1tcher','studio'],ctx:38,age:'now'}})+'</div><div class="xfade"></div></div>';
  LIVE={host,bar:host.querySelector('#lbar'),title:host.querySelector('#ltitle')};
  if(FX){ try{ FX.attach({canvas:LIVE.bar.querySelector('canvas.fx'),area:'bar',yOffset:0}); FX.attach({canvas:LIVE.title.querySelector('canvas.fx'),area:'title',yOffset:44}); }catch(e){ console.warn(e); } }
  const P=new URLSearchParams(location.search);
  if(P.get('vibe')) start('vibe',P.get('vibe')); else if(P.get('skin')) start('skin',P.get('skin')); else start('skin','dark-red');
  document.addEventListener('keydown',ev=>{ if((ev.metaKey||ev.ctrlKey)&&ev.key.toLowerCase()==='z'){ ev.preventDefault(); ev.shiftKey?redo():undo(); } });
  return LIVE; }

/* ---------- 2 window cards (Cards view look, painted from the same --x-* vars) ---------- */
const CARD_DATA=[
  {ic:'🤖',nm:'fix login bug',need:true,mac:'',age:'8 min',ctx:41,lines:['> traced it: refresh token never sent','> wrote a failing test in auth.test.ts','? Which fix: refresh on 401 (A) or…']},
  {ic:'🛠️',nm:'api server: release build',need:false,mac:'',age:'3 min',ctx:64,lines:['$ npm run build','Build complete! (12.9s)','> wiring the rate limiter…']}];
function cardHTML(d){ const f=Math.round(d.ctx/10);
  return '<div class="stc-h"><div class="t1"><span class="ic">'+d.ic+'</span><span class="nm">'+esc(d.nm)+'</span><button class="x" tabindex="-1">✕</button></div>'+
    '<div class="t2">'+(d.need?'<span class="pill need"><i></i>needs you</span>':'<span class="pill work">⠿ working</span>')+''+(d.mac?'<span class="chip">'+esc(d.mac)+'</span>':'')+'<span class="chip">'+d.age+'</span></div></div>'+
    '<div class="stc-c"><span>context</span><span class="cells">'+Array.from({length:10},(_,i)=>'<i'+(i<f?' class="f"':'')+'></i>').join('')+'</span><b>'+d.ctx+'%</b></div>'+
    '<div class="stc-b">'+d.lines.map(esc).join('<br>')+'</div>'; }
function cards(host,opts){ opts=opts||{}; host.classList.add('stcards'); host.innerHTML='';
  CARDS=(opts.only?CARD_DATA.slice(0,opts.only):CARD_DATA).map(d=>{ const el=document.createElement('div'); el.className='stc'+(d.need?' need':''); el.innerHTML=cardHTML(d); host.appendChild(el); return el; });
  paint(true); return CARDS; }

/* ---------- Ghostty terminal preview + config ---------- */
function term(host){ host.classList.add('stterm'); host.innerHTML='<div class="tb"><i></i><i></i><i></i><span>ghostty · ~/code/blog</span></div><div class="tbody"><div class="cfxT"></div>'+
  '<div class="ln"><b class="p">me@mac</b> <span class="d">~/code/blog</span> $ claude</div><div class="ln">● Reading DESIGN.md</div>'+
  '<div class="ln"><span class="a">✓</span> take-1.html written (Step 4 of 8)</div><div class="ln"><b class="p">me@mac</b> <span class="d">~/code/blog</span> $ <span class="cur"></span></div></div>';
  TERMS.push(host); paintTerm(host); return host; }
function paintTerm(h){ if(!CUR) return; const c=CUR.colors, te=R.terminal||{style:'off',strength:40};
  h.style.setProperty('--tm-bg',c.bar); h.style.setProperty('--tm-fg',c.text); h.style.setProperty('--tm-ac',c.accent); h.style.setProperty('--tm-al',c.alert);
  h.style.setProperty('--tm-k',String(Math.max(.15,(te.strength||0)/100))); h.style.setProperty('--tm-font',getComputedStyle(document.documentElement).getPropertyValue('--x-font'));
  h.dataset.style=te.style||'off'; }
function ghosttyConfig(){ const c=CUR?CUR.colors:{}; const te=R.terminal||{}; const id=slug(R.name||'my-skin');
  const lines=['# ~/.config/ghostty/config  ·  Sw1tcher skin: '+(R.name||'My skin'),'background = '+c.bar,'foreground = '+c.text,'cursor-color = '+c.accent,'palette = 1='+c.alert,'palette = 4='+c.accent,'font-family = '+((R.type||{}).family||'Geist Mono')];
  if(te.style&&te.style!=='off'&&te.style!=='match') lines.push('custom-shader = ~/.config/ghostty/shaders/sw1-'+id+'-'+te.style+'.glsl','custom-shader-animation = '+(['rain','stars','crt'].includes(te.style)?'true':'false'),'# strength '+te.strength+'%');
  return lines.join('\n'); }
const slug=s=>String(s||'').toLowerCase().replace(/[^a-z0-9]+/g,'-').replace(/^-|-$/g,'')||'my-skin';

/* ---------- shuffle per step ---------- */
function shuffleColors(){ const light=Math.random()<.2, h=ri(0,359), ah=(h+pick([150,180,200,30,-30,120]))%360+(h<0?360:0);
  const bar=light?hsl2hex(h,ri(15,40),ri(92,96)):hsl2hex(h,ri(25,60),ri(5,11)), acc=light?hsl2hex((ah+360)%360,ri(55,80),ri(32,42)):hsl2hex((ah+360)%360,ri(70,95),ri(55,66));
  const txt=light?hsl2hex(h,ri(10,30),ri(8,14)):hsl2hex(h,ri(15,40),ri(92,96)); TUNED=new Set(); pick3(bar,acc,txt); }
function shuffle(step){
  if(step==='start'){ const s=pick(SB.SKINS); return start('skin',s.id); }
  if(step==='colors') return shuffleColors();
  if(step==='fonts'){ R.type.family=pick(FONTS.code)[0]; R.type.nameFamily=pick(FONTS.display)[0]; }
  if(step==='size'){ const roomy=Math.random()<.65; R.shape.layout=roomy?'roomy':'compact'; R.shape.barH=roomy?ri(40,52):ri(34,40); R.shape.titleH=roomy?ri(132,170):ri(104,124);
    R.shape.nameSize=ri(24,38); R.type.aboutSize=ri(13,17); R.type.buttonSize=ri(13,15); const r=pick([0,4,8,12,16]); R.shape.radius={chip:Math.min(r,8),search:r,tabs:r,button:r,icon:Math.min(24,r+4),window:14}; }
  if(step==='bg'){ const k=pick(['solid','gradient','shader','shader','shader']); bgKind(k,true); if(k==='shader'){ const m=pick(SHUFFLE_SHADERS); setShader(m,true); R.shader.strength=ri(25,65); R.shader.speed=ri(20,60); R.shader.area=pick(['bar','bar+title','title']); } }
  if(step==='fx'){ R.shader.overlay=Object.assign({},R.shader.overlay||{},{scanlines:pick([0,0,20,35]),bloom:pick([0,15,30,45]),grain:pick([0,0,20,40]),vignette:pick([0,20]),halo:true});
    R.motion.titleIn={style:pick(TITLE_IN)[0],ms:ri(350,700)}; R.motion.needsYou={style:pick(NEEDS)[0],speed:+rnd(.8,1.5).toFixed(1)}; }
  if(step==='ghostty'){ R.terminal={style:pick(TERM.slice(1))[0],strength:ri(25,60)}; }
  if(step==='save'){ R.name=pick(['Night Market','Low Tide','Kiln','Arcade Ghost','Static Bloom','Mint Signal','Velvet Hour','Neon Pantry','Dust Jacket','Sodium Lamp']); }
  snap(); paint(); emit('change','*'); }
function shuffleAll(){ shuffleColors(); ['fonts','size','bg','fx','ghostty'].forEach(s=>shuffle(s)); }

/* ---------- background helpers ---------- */
function bgKind(k,quiet){ const sh=R.shading=R.shading||{}; R.shader=R.shader||{}; R.shader.rain=R.shader.rain||{};
  if(k==='solid'){ Object.assign(sh,{barTop:0,barBottom:0,titleTop:0,titleBottom:0}); R.shader.mode='off'; R.shader.rain.on=false; }
  if(k==='gradient'){ const d=R.gradDepth||50; Object.assign(sh,{barTop:Math.round(d*.16),barBottom:Math.round(d*.6),titleTop:Math.round(d*.2),titleBottom:Math.round(d*.8)}); R.shader.mode='off'; R.shader.rain.on=false; }
  if(k==='shader'&&(R.shader.mode==='off'||!R.shader.mode)&&!R.shader.rain.on) R.shader.mode='aurora';
  R.bgKind=k; if(!quiet){ snap(); paint(); emit('change','bg'); } }
function getBgKind(){ if(R.bgKind) return R.bgKind; const s=R.shader||{}; if((s.mode&&s.mode!=='off')||(s.rain&&s.rain.on)) return 'shader'; const sh=R.shading||{}; return (sh.barBottom||0)+(sh.titleBottom||0)>0?'gradient':'solid'; }
function setShader(m,quiet){ R.shader=R.shader||{}; R.shader.rain=R.shader.rain||{};
  if(m==='rain'){ R.shader.mode='off'; Object.assign(R.shader.rain,{on:true,area:'bar+title',amount:R.shader.rain.amount||120,speed:R.shader.rain.speed||55,tint:R.shader.rain.tint||'accent'}); }
  else { R.shader.rain.on=false; R.shader.mode=m; R.shader.colors=null; }
  R.bgKind=m==='off'?'solid':'shader'; if(!quiet){ snap(); paint(); emit('change','bg'); } }
function getShader(){ const s=R.shader||{}; return s.rain&&s.rain.on?'rain':(s.mode||'off'); }
function setDepth(d){ R.gradDepth=d; bgKind('gradient'); }
function setLayout(k){ R.shape.layout=k; if(k==='compact'){ R.shape.barH=36; R.shape.titleH=108; R.shape.nameSize=Math.min(R.shape.nameSize||32,26); }
  else { R.shape.barH=44; R.shape.titleH=148; } snap(); paint(); emit('change','shape.*'); }
function setCorners(r){ R.shape.radius={chip:Math.min(r,8),search:r,tabs:r,button:r,icon:Math.min(24,r+4),window:(R.shape.radius||{}).window||14}; R.cornerR=r; snap(); paint(); emit('change','shape.radius'); }
function getCorners(){ return R.cornerR!=null?R.cornerR:((R.shape.radius||{}).button??10); }

/* ---------- save ---------- */
const MKEY='sw1-v18-myskins';
function mine(){ try{ return JSON.parse(localStorage.getItem(MKEY)||'[]'); }catch(e){ return []; } }
function recipe(){ const e=effective(); const out=clone(e); out.id=slug(R.name); out.group='Mine'; delete out.bgKind; delete out.gradDepth; delete out.cornerR; delete out.vibe; out.colors=Object.assign({},CUR.colors); return out; }
function save(name){ if(name) R.name=String(name).slice(0,40); const r=recipe(); const list=mine().filter(x=>x.id!==r.id); list.unshift(r); try{ localStorage.setItem(MKEY,JSON.stringify(list.slice(0,30))); }catch(e){}
  const app=window.webkit&&window.webkit.messageHandlers&&window.webkit.messageHandlers.sw1;
  if(app){ try{ app.postMessage({a:'studioSave',skin:r}); }catch(e){} toast('✓ saved "'+r.name+'" · it is on now, and in the sw1 menu under My skins'); }
  else toast('✓ saved "'+r.name+'" · it is in your skins under Mine'); emit('saved',r); emit('change','name'); return r; }
function download(){ const r=recipe(); const a=document.createElement('a'); a.href=URL.createObjectURL(new Blob([JSON.stringify(r,null,2)],{type:'application/json'})); a.download=r.id+'.json'; a.click(); }

/* ---------- small generic controls (takes style them with their own CSS) ---------- */
const SYNC=[]; const runSync=()=>SYNC.forEach(f=>{ try{ f(); }catch(e){} }); on('change',runSync); on('paint',runSync);  /* after paint too: controls that read painted colors never lag */
function el(tag,cls,html){ const e=document.createElement(tag); if(cls) e.className=cls; if(html!=null) e.innerHTML=html; return e; }
const ui={
  slider(o){ const w=el('label','st-sl'); w.innerHTML='<span class="lb">'+esc(o.label)+'</span><input type="range" min="'+o.min+'" max="'+o.max+'" step="'+(o.step||1)+'"><b class="vv"></b>';
    const inp=w.querySelector('input'), vv=w.querySelector('.vv'), g=o.get||(()=>get(o.path)), s=o.set||(v=>set(o.path,v));
    const sy=()=>{ const v=g(); if(document.activeElement!==inp) inp.value=v; vv.textContent=(o.fmt?o.fmt(+inp.value):inp.value+(o.unit||'')); };
    inp.addEventListener('input',()=>{ s(+inp.value); vv.textContent=(o.fmt?o.fmt(+inp.value):inp.value+(o.unit||'')); }); SYNC.push(sy); sy(); return w; },
  choice(o){ const w=el('div','st-ch'+(o.cls?' '+o.cls:'')); if(o.label) w.appendChild(el('span','lb',esc(o.label))); const row=el('div','opts'); w.appendChild(row);
    const g=o.get||(()=>get(o.path)), s=o.set||(v=>set(o.path,v));
    o.options.forEach(([v,l,st])=>{ const b=el('button','opt',esc(l)); b.dataset.v=v; if(st) b.setAttribute('style',st); b.addEventListener('click',()=>{ s(v); sy(); if(o.after) o.after(v); }); row.appendChild(b); });
    const sy=()=>{ const cur=String(g()); row.querySelectorAll('.opt').forEach(b=>b.classList.toggle('on',b.dataset.v===cur)); }; SYNC.push(sy); sy(); return w; },
  color(o){ const w=el('label','st-co'); w.innerHTML='<input type="color"><span class="sw"></span><span class="lb">'+esc(o.label)+'</span><code></code>';
    const inp=w.querySelector('input'), sw=w.querySelector('.sw'), cd=w.querySelector('code'), g=o.get, s=o.set;
    const sy=()=>{ const v=g()||'#000000'; inp.value=v; sw.style.background=v; cd.textContent=v; }; inp.addEventListener('input',()=>{ s(inp.value); sw.style.background=inp.value; cd.textContent=inp.value; }); SYNC.push(sy); sy(); return w; },
  toggle(o){ const w=el('label','st-tg'); w.innerHTML='<input type="checkbox"><span class="kn"></span><span class="lb">'+esc(o.label)+'</span>'; const inp=w.querySelector('input'), g=o.get||(()=>!!get(o.path)), s=o.set||(v=>set(o.path,v));
    const sy=()=>{ inp.checked=!!g(); }; inp.addEventListener('change',()=>s(inp.checked)); SYNC.push(sy); sy(); return w; },
  sync(f){ SYNC.push(f); try{ f(); }catch(e){} } };

let toastT=0; function toast(msg){ let t=document.getElementById('sbtoast'); if(!t){ t=document.createElement('div'); t.id='sbtoast'; document.body.appendChild(t); }
  t.textContent=msg; t.classList.add('show'); clearTimeout(toastT); toastT=setTimeout(()=>t.classList.remove('show'),2600); }

window.ST={STEPS,FONTS,SHADERS,TITLE_IN,NEEDS,TERM,SLOTS,VIBES,BASE3,
  mount,cards,term,start,vibe,load,set,get,pick3,untune,slots,readability,useFix,resolved,shuffle,shuffleAll,shuffleColors,
  bgKind,getBgKind,setShader,getShader,setDepth,setLayout,setCorners,getCorners,ghosttyConfig,replayTitle,replayNeeds,
  save,mine,recipe,download,undo,redo,on,emit,ui,toast,esc,el,hsl2hex,
  get R(){ return R; }, get canUndo(){ return HIST.length>1; }, get canRedo(){ return FUT.length>0; }};
})();
