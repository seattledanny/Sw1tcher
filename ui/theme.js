/* sw1tcher 0.7.0 theme engine (bar + title bar pages, skin picker).
   Reads one theme object in the schema "sw1tcher-theme/1" (design/v16/themes/*.json), fills in anything missing
   (a skin file with only bar / accent / text / alert works), keeps every word >= 7:1, and writes CSS variables (--x-*).
   derive() is a straight port of build_themes.py derive() so a core-4 skin gets the same colors her builder would.
   Swift sends the theme with window.sw1.theme(T) (PLAN-0.7.0.md "Contract"); nothing is fetched. */
'use strict';
(function(){
const MIN=7.0;
/* defaults = the tuned Bar Lab (Dark Red, roomy) = build_themes.py BASE */
const BASE={
  colors:{bar:'#1b0f0d',accent:'#d2412c',titleFill:'#6e1d14',text:'#fbf1c7',titleText:'#fff6e6',alert:'#ff5a47',alertFill:'#a8140a',onAlert:'#ffffff',ground:'#282828',meter:'#fabd2f',status:'#fabd2f'},
  shape:{layout:'roomy',barH:44,titleH:148,iconSize:56,nameSize:32,radius:{chip:5,search:10,tabs:10,button:10,icon:14,window:14},
    searchSolid:26,buttonFill:100,buttonBorder:1,accentRule:0,titleRule:0,titleEdge:4,alertGlow:12,badgeMix:30},
  shading:{barTop:6,barBottom:30,bevel:10,titleTop:8,titleBottom:30},
  shadow:{float:'soft',cast:8,drop:14,blur:36,spread:0,alpha:80,tint:0,fade:22},
  shader:{mode:'off',area:'bar',strength:35,speed:40,scale:50,colors:null,blend:'screen',
    rain:{on:false,area:'bar+title',amount:100,speed:50,tint:'mixed',color:null},
    overlay:{scanlines:0,vignette:0,flicker:0,chroma:0,bloom:0,halo:true}},
  motion:{needsYou:{style:'blink',speed:1.1},wrapUp:{anim:'pulse',ms:650},freshStart:{anim:'shockwave',ms:700},titleIn:{style:'fade',ms:450},trail:'off',speed:1.0},
  type:{family:'Geist Mono',minSize:14,nameWeight:700}};
const LIGHT={shading:{barTop:0,barBottom:6,bevel:45,titleTop:0,titleBottom:6},shadow:{alpha:32,drop:10,blur:28,fade:14},shader:{blend:'multiply',overlay:{halo:false}}};

/* ---------- color math (same as build_themes.py) ---------- */
const HEX=/^#[0-9a-fA-F]{6}$/;
function norm(h){ if(typeof h!=='string') return null; h=h.trim(); if(/^#[0-9a-fA-F]{3}$/.test(h)) h='#'+h.slice(1).split('').map(c=>c+c).join(''); return HEX.test(h)?h.toLowerCase():null; }
const h2r=h=>[1,3,5].map(i=>parseInt(h.substr(i,2),16));
const r2h=r=>'#'+r.map(v=>Math.max(0,Math.min(255,Math.round(v))).toString(16).padStart(2,'0')).join('');
function mix(a,b,t){ const A=h2r(a),B=h2r(b); return r2h(A.map((v,i)=>v+(B[i]-v)*t)); }
function lum(h){ const ch=c=>{ c/=255; return c<=0.03928?c/12.92:Math.pow((c+0.055)/1.055,2.4); }; const [r,g,b]=h2r(h).map(ch); return 0.2126*r+0.7152*g+0.0722*b; }
function cr(a,b){ const la=lum(a),lb=lum(b); return (Math.max(la,lb)+0.05)/(Math.min(la,lb)+0.05); }
const isDark=c=>lum(c)<0.35;
function push(fg,bg,toward){ let t=0,out=fg; while(cr(out,bg)<MIN&&t<1){ t+=0.02; out=mix(fg,toward,t); } return out; }
const clone=o=>JSON.parse(JSON.stringify(o));
/* what 0.7.0 knows (SCHEMA.md). Rule 8: an unknown value falls back to the Dark Red default, never an error.
   Pack 2's new modes/styles (glass caustics iridescent meshgrad chrome dither halftone glitter · kinetic reveal · bounce · ripple sparkle)
   are NOT on yet: they fall back like any unknown value. */
const KNOWN={mode:['off','flow','embers','scan','grain','aurora','pulse','synthgrid','starfield','snow','bokeh','plasma','hologram','glow'],
  needsYou:['blink','pulse','glow','ring','shock'],wrapUp:['pulse','shockwave','explode','dissolve','fly','none'],
  freshStart:['warp','shockwave','decode','confetti','pulse','scan','none'],titleIn:['plain','fade','decode','neon','type','drop','holo'],trail:['off','ember','glow']};
const isObj=o=>!!o&&typeof o==='object'&&!Array.isArray(o);
const BAD_KEYS=new Set(['__proto__','constructor','prototype']);
/* merge b into a copy of a: only known keys of a, plain objects only into objects, same type for leaves (a bad skin file can't break the shape) */
function deep(a,b){ const out=clone(a); if(!isObj(b)) return out;
  for(const [k,v] of Object.entries(b)){ if(BAD_KEYS.has(k)||v===undefined) continue;
    if(isObj(out[k])){ if(isObj(v)) out[k]=deep(out[k],v); }
    else if(out[k]===null||typeof out[k]===typeof v||(Array.isArray(v)&&out[k]===null)) out[k]=clone(v); }
  return out; }
const num=(v,lo,hi,d)=>{ v=Number(v); return Number.isFinite(v)?Math.max(lo,Math.min(hi,v)):d; };

/* ---------- fill a (maybe partial) theme ---------- */
/* missing core colors: derived from the 4 core ones (bar, accent, text, alert) */
function fillColors(c,dark){
  const o={}; for(const k of Object.keys(BASE.colors)) o[k]=norm(c&&c[k]);
  o.bar=o.bar||BASE.colors.bar; o.text=o.text||(isDark(o.bar)?'#f2ead6':'#1d2021'); o.accent=o.accent||mix(o.bar,o.text,.6); o.alert=o.alert||(dark?'#ff5a47':'#c4241a');
  o.titleFill=o.titleFill||mix(o.bar,o.accent,.42);   /* Dark Red: #1b0f0d + #d2412c -> ~#6e1d14 (the deep oxblood) */
  o.titleText=o.titleText||(isDark(o.titleFill)?mix(o.text,'#ffffff',.3):mix(o.text,'#000000',.3));
  o.alertFill=o.alertFill||(dark?mix(o.alert,'#000000',.45):mix(o.alert,'#000000',.2));
  o.onAlert=o.onAlert||'#ffffff'; o.ground=o.ground||o.bar;
  o.meter=o.meter||(dark?'#fabd2f':'#b57614'); o.status=o.status||o.meter;
  return o; }

/* Ghostty match (contract): bar = background, text = foreground, accent = palette 1, alert = palette 9 (else 1) */
function applyGhostty(t,g){ if(!g||typeof g!=='object') return false;
  const bg=norm(g.bg), fg=norm(g.fg), p=Array.isArray(g.palette)?g.palette.map(norm):[]; if(!bg||!fg) return false;
  const c=t.colors, titleWasBar=c.titleFill===c.bar;
  c.bar=bg; c.ground=bg; c.text=fg; c.titleText=fg;
  if(p[1]) c.accent=p[1]; if(p[9]||p[1]) c.alert=p[9]||p[1];
  c.alertFill=mix(c.alert,'#000000',.45);
  c.titleFill=titleWasBar?bg:mix(bg,c.accent,.42);
  t.mode=isDark(bg)?'dark':'light'; return true; }

/* port of build_themes.py derive(): derived tokens + contrast fixes (text first, then title text, alert fill last) */
function derive(t){
  const c=t.colors, s=t.shape, sh=t.shading, dark=t.mode==='dark', ext=dark?'#ffffff':'#000000';
  const tdark=isDark(c.titleFill), textExt=tdark?'#ffffff':'#000000', fixed=[];
  const d=()=>({panel:mix(c.bar,c.text,.03),raised:mix(c.bar,c.text,.08),line:mix(c.bar,c.text,.20),line2:mix(c.bar,c.text,.42),
    text2:mix(c.text,c.bar,.12),searchFill:mix(c.bar,c.text,s.searchSolid/100),well:mix(c.bar,'#000000',dark?.32:.07),
    barTop:mix(c.bar,'#ffffff',sh.barTop/100),titleTop:mix(c.titleFill,'#ffffff',sh.titleTop/100),titleDim:mix(c.titleText,c.titleFill,.14),
    chip:tdark?mix(c.titleFill,'#000000',.26):mix(c.titleFill,c.titleText,.10),agentBadge:mix(c.titleFill,c.accent,s.badgeMix/100)});
  let D;
  for(let pass=0;pass<3;pass++){
    D=d();
    for(const k of ['bar','barTop','well','panel','raised','searchFill']){ const bg=k==='bar'?c.bar:D[k];
      if(cr(c.text,bg)<MIN){
        if(k==='searchFill'&&s.searchSolid>8){ while(s.searchSolid>8&&cr(c.text,mix(c.bar,c.text,s.searchSolid/100))<MIN) s.searchSolid-=1; fixed.push('searchSolid -> '+s.searchSolid); }
        else { const old=c.text; c.text=push(old,bg,ext); fixed.push('text '+old+'->'+c.text+' (on '+k+')'); } }
      D=d(); }
    while(cr(c.titleText,d().agentBadge)<MIN&&s.badgeMix>12) s.badgeMix-=2;
    const worst=()=>{ const X=d(), tt=c.titleText; return Math.min(cr(tt,c.titleFill),cr(X.titleDim,c.titleFill),cr(tt,X.titleTop),cr(tt,X.chip),cr(tt,X.agentBadge)); };
    let steps=0; const ott=c.titleText, otf=c.titleFill;
    while(worst()<MIN&&steps<200){ steps++;
      if(cr(c.titleText,textExt)>1.03) c.titleText=cr(c.titleText,textExt)>1.15?mix(c.titleText,textExt,.06):textExt;
      else c.titleFill=mix(c.titleFill,tdark?'#000000':'#ffffff',.03); }
    if(c.titleText!==ott) fixed.push('titleText '+ott+'->'+c.titleText); if(c.titleFill!==otf) fixed.push('titleFill '+otf+'->'+c.titleFill);
    let guard=0; const away=cr(c.onAlert,'#ffffff')>cr(c.onAlert,'#000000')?'#ffffff':'#000000'; while(cr(c.onAlert,c.alertFill)<MIN&&guard++<40){ const old=c.alertFill; c.alertFill=mix(old,away,.08); fixed.push('alertFill '+old+'->'+c.alertFill); }
  }
  D=d();
  /* status + meter colors sit on the panel (status pill border / meter cells): keep them visible (3:1 is enough for non-text) */
  let g=0; while(cr(c.meter,D.panel)<3&&g++<30) c.meter=mix(c.meter,ext,.08);
  g=0; while(cr(c.status,D.panel)<3&&g++<30) c.status=mix(c.status,ext,.08);
  const pairs={'text/bar':cr(c.text,c.bar),'text/barTop':cr(c.text,D.barTop),'text/search':cr(c.text,D.searchFill),'text/tabsWell':cr(c.text,D.well),
    'text/statusPill':cr(c.text,D.panel),'titleText/titleFill':cr(c.titleText,c.titleFill),'titleText/titleTop':cr(c.titleText,D.titleTop),
    'about(dim)/titleFill':cr(D.titleDim,c.titleFill),'titleText/chip':cr(c.titleText,D.chip),'titleText/agentBadge':cr(c.titleText,D.agentBadge),
    'onAlert/alertFill':cr(c.onAlert,c.alertFill)};
  const min=Math.min(...Object.values(pairs));
  return {D,contrast:{min:Math.round(min*100)/100,pairs,fixed:[...new Set(fixed)],pass:min>=MIN}}; }

/* the whole theme: defaults <- light defaults <- the file; colors filled; Ghostty colors on top; derived + checked */
function resolve(raw){
  raw=raw&&typeof raw==='object'?raw:{};
  const gbg=isObj(raw.ghostty)?norm(raw.ghostty.bg):null;
  const mode=gbg?(isDark(gbg)?'dark':'light'):raw.mode==='light'||raw.mode==='dark'?raw.mode:(isObj(raw.colors)&&norm(raw.colors.bar)&&!isDark(norm(raw.colors.bar))?'light':'dark');
  let t=deep(BASE,mode==='light'?LIGHT:{}); t=deep(t,{shape:raw.shape,shading:raw.shading,shadow:raw.shadow,shader:raw.shader,motion:raw.motion,type:raw.type});
  t.id=String(raw.id||'custom'); t.name=String(raw.name||t.id); t.group=String(raw.group||''); t.mode=mode;
  t.colors=fillColors(isObj(raw.colors)?raw.colors:{},mode==='dark');
  const gh=applyGhostty(t,raw.ghostty);
  /* clamp the numbers the CSS uses (a hand-made skin can't break the layout) */
  const s=t.shape; s.barH=num(s.barH,32,64,44); s.titleH=num(s.titleH,96,200,148); s.iconSize=num(s.iconSize,32,72,56); s.nameSize=num(s.nameSize,20,40,32);
  for(const k of ['chip','search','tabs','button','icon','window']) s.radius[k]=num(s.radius&&s.radius[k],0,24,BASE.shape.radius[k]);
  s.searchSolid=num(s.searchSolid,0,60,26); s.buttonFill=num(s.buttonFill,0,100,100); s.buttonBorder=num(s.buttonBorder,0,3,1);
  s.accentRule=num(s.accentRule,0,6,0); s.titleRule=num(s.titleRule,0,6,0); s.titleEdge=num(s.titleEdge,0,8,4); s.alertGlow=num(s.alertGlow,0,40,12); s.badgeMix=num(s.badgeMix,0,60,30);
  const sh=t.shading; for(const k of ['barTop','titleTop']) sh[k]=num(sh[k],0,40,0); for(const k of ['barBottom','titleBottom']) sh[k]=num(sh[k],0,70,0); sh.bevel=num(sh.bevel,0,60,10);
  const w=t.shadow; w.float=['soft','lifted','off'].includes(w.float)?w.float:'soft'; w.cast=num(w.cast,0,20,8); w.drop=num(w.drop,0,40,14); w.blur=num(w.blur,0,80,36);
  w.spread=num(w.spread,-10,20,0); w.alpha=num(w.alpha,0,100,80); w.tint=num(w.tint,0,100,0); w.fade=num(w.fade,0,80,22);
  /* derived colors are always worked out here (a file's own "derived" block is ignored): what is painted is what was checked.
     Same math as build_themes.py, so the bundled themes come out the same (±1 rounding step). */
  const r=derive(t); t.derived=r.D; t.contrast=r.contrast; t.preview=!!raw.preview; t.ghostty=gh;
  const f=t.shader; f.mode=KNOWN.mode.includes(f.mode)?f.mode:'off'; f.area=['bar','bar+title','title'].includes(f.area)?f.area:'bar'; f.blend=f.blend==='multiply'?'multiply':'screen';
  f.strength=num(f.strength,0,100,35); f.speed=num(f.speed,0,100,40); f.scale=num(f.scale,0,100,50);
  f.colors=(Array.isArray(f.colors)?f.colors:[]).map(norm).filter(Boolean).slice(0,3); if(!f.colors.length) f.colors=[t.colors.accent];
  const rn=isObj(f.rain)?f.rain:{}; f.rain={on:!!rn.on,area:rn.area==='bar'?'bar':'bar+title',amount:num(rn.amount,0,300,100),speed:num(rn.speed,0,100,50),tint:['green','mixed','accent','custom'].includes(rn.tint)?rn.tint:'mixed',color:norm(rn.color)};
  const ov=isObj(f.overlay)?f.overlay:{}; f.overlay={halo:!!ov.halo}; for(const k of ['scanlines','vignette','flicker','chroma','bloom']) f.overlay[k]=num(ov[k],0,100,0);
  const mo=t.motion;
  const pick=(k,v,d)=>KNOWN[k].includes(v)?v:d;
  mo.needsYou={style:pick('needsYou',mo.needsYou&&mo.needsYou.style,'blink'),speed:num(mo.needsYou&&mo.needsYou.speed,.2,4,1.1)};
  mo.wrapUp={anim:pick('wrapUp',mo.wrapUp&&mo.wrapUp.anim,'pulse'),ms:num(mo.wrapUp&&mo.wrapUp.ms,100,3000,650)};
  mo.freshStart={anim:pick('freshStart',mo.freshStart&&mo.freshStart.anim,'shockwave'),ms:num(mo.freshStart&&mo.freshStart.ms,100,3000,700)};
  mo.titleIn={style:pick('titleIn',mo.titleIn&&mo.titleIn.style,'fade'),ms:num(mo.titleIn&&mo.titleIn.ms,0,2000,450)};
  mo.trail=pick('trail',mo.trail,'off'); mo.speed=num(mo.speed,.25,4,1);
  return t; }

/* ---------- CSS variables ---------- */
function vars(t){
  const c=t.colors, D=t.derived, s=t.shape, sh=t.shading, w=t.shadow, v={};
  for(const [k,x] of Object.entries(c)) v['--x-'+k]=x;
  for(const [k,x] of Object.entries(D)) v['--x-'+k]=x;
  v['--x-onTitle']=c.titleText;
  v['--x-barH']=s.barH+'px'; v['--x-titleH']=s.titleH+'px'; v['--x-icon']=s.iconSize+'px'; v['--x-name']=s.nameSize+'px';
  for(const k of ['chip','search','tabs','button','icon','window']) v['--x-r-'+k]=s.radius[k]+'px';
  v['--x-btnFill']=s.buttonFill+'%'; v['--x-bbw']=s.buttonBorder+'px'; v['--x-rule']=s.accentRule+'px'; v['--x-tline']=s.titleRule+'px'; v['--x-edge']=s.titleEdge+'px'; v['--x-glow']=s.alertGlow+'px';
  v['--x-gTop']=sh.barTop+'%'; v['--x-gBot']=sh.barBottom+'%'; v['--x-bevel']=sh.bevel+'%'; v['--x-tTop']=sh.titleTop+'%'; v['--x-tBot']=sh.titleBottom+'%';
  v['--x-cast']=w.cast+'px'; v['--x-shY']=w.drop+'px'; v['--x-shB']=w.blur+'px'; v['--x-shS']=w.spread+'px'; v['--x-fadeH']=w.fade+'px'; v['--x-shAn']=(w.alpha/100).toFixed(2);
  const sc=h2r(mix('#000000',c.accent,w.tint/100*.6)); v['--x-shC']='rgba('+sc.join(',')+','+(w.alpha/100).toFixed(2)+')';
  v['--x-font']='"'+String(t.type.family||'Geist Mono').replace(/["\\]/g,'')+'","Geist Mono",ui-monospace,"SF Mono",Menlo,monospace';
  v['--x-nameW']=String(num(t.type.nameWeight,400,900,700));
  /* 0.7.6 Skin Studio: display font for the chat name (+ scale so wide fonts fit), about + button text sizes */
  { const nf=String(t.type.nameFamily||'').replace(/["\\]/g,''), NS={'Press Start 2P':.62,'Monoton':.86,'Bungee':.9,'Silkscreen':.86,'VT323':1.25,'Orbitron':.92,'Major Mono Display':.92,'Rubik Glitch':.95};
    v['--x-nameFont']=nf?'"'+nf+'",'+v['--x-font']:v['--x-font']; v['--x-nameScale']=String(NS[nf]||1);
    v['--x-about']=num(t.type.aboutSize,11,22,15)+'px'; v['--x-btn']=num(t.type.buttonSize,11,20,14)+'px'; }
  /* light chips on light title fills: a darker wash instead of the dark one */
  v['--x-wash']=isDark(c.titleFill)?'rgba(0,0,0,.24)':'rgba(0,0,0,.08)';
  v['--x-hair']=isDark(c.titleFill)?'rgba(255,246,230,.26)':'rgba(0,0,0,.22)';
  return v; }

let CUR=null; const LISTENERS=[];
function apply(raw){
  let t; try{ t=resolve(raw); }catch(e){ console.error(e); try{ window.webkit.messageHandlers.sw1.postMessage({a:'error',msg:'skin: '+String(e&&e.message||e).slice(0,200)}); }catch(_){} return CUR; }
  const root=document.documentElement.style, b=document.body;
  for(const [k,x] of Object.entries(vars(t))) root.setProperty(k,x);
  if(b){ b.dataset.skin=t.id; b.dataset.mode=t.mode; b.dataset.float=t.shadow.float; b.dataset.layout=t.shape.layout==='compact'?'compact':'roomy';
    b.classList.toggle('skinpreview',t.preview);
    b.classList.toggle('halo',!!t.shader.overlay.halo&&(t.shader.mode!=='off'||t.shader.rain.on)); }
  document.documentElement.style.colorScheme=t.mode;
  CUR=t; LISTENERS.forEach(f=>{ try{ f(t); }catch(e){ console.error(e); } });
  return t; }

window.SW1THEME={BASE,MIN,resolve,apply,derive,vars,mix,cr,lum,norm,isDark,get current(){ return CUR; },onChange(f){ LISTENERS.push(f); }};
})();
