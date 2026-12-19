/* sw1tcher Stage 1 panels: shared code.
   Tint + age math copied from the V10 mockup (directions/a10/index.html): GDAY/GWEEK, pDay/pWeek, gmix, heatC, galpha, heatA,
   isLt, tint(), heat(), act(), fmt/fmtS/ageHTML/ageBlk, initials, SPARK, match(). Contract: app/BRIDGE.md. */
'use strict';
const Q = new URLSearchParams(location.search);
const DEMO = Q.has('demo');

/* ================= time words + the two scales (mockup) ================= */
/* round the total first (mockup rounded the parts: 59.6 min gave "60 min", 119.6 gave "1 h 60") */
function fmt(m){ if(m==null) return '--'; if(m<1) return 'just now'; const r=Math.round(m); if(r<60) return r+' min ago';
  if(r<1440) return Math.floor(r/60)+' h ago';     /* no minutes past the hour (just now · X min · X h · Xd) */
  return Math.floor(r/1440)+'d ago'; }   /* rounded r, so 1439.6 min = 1d, never 0d */
const DAYCUT=[1,10,60,480,1440], WEEKCUT=[2880,4320,5760,8640,11520];
const GDAY=[[0,0,20],[10,1,16],[60,2,12],[1440,4,9]], GWEEK=[[1440,0,10],[2880,1,8],[4320,2,6],[10080,4,4.5],[11520,5,5]];
const pDay=m=>Math.sqrt(Math.max(0,m)/1440), pWeek=m=>(m-1440)/(7*1440);
function gmix(st,f,m){ if(m<=st[0][0]) return 'var(--s'+st[0][1]+')';
  for(let i=0;i<st.length-1;i++){ const [a,sa]=st[i],[b,sb]=st[i+1];
    if(m<=b){ const t=(f(m)-f(a))/(f(b)-f(a)); return 'color-mix(in oklab, var(--s'+sa+') '+((1-t)*100).toFixed(2)+'%, var(--s'+sb+'))'; } }
  return 'var(--s'+st[st.length-1][1]+')'; }
function heatC(m){ if(m==null) return ''; return m<1440?gmix(GDAY,pDay,m):gmix(GWEEK,pWeek,m); }
function galpha(st,f,m){ if(m<=st[0][0]) return st[0][2];
  for(let i=0;i<st.length-1;i++){ const a=st[i],b=st[i+1]; if(m<=b[0]){ const t=(f(m)-f(a[0]))/(f(b[0])-f(a[0])); return a[2]+(b[2]-a[2])*t; } }
  return st[st.length-1][2]; }
function heatA(m){ if(m==null) return 0; return m<1440?galpha(GDAY,pDay,m):galpha(GWEEK,pWeek,m); }
function paint(el,h){ if(h&&h.c) el.style.setProperty('--c',h.c); else el.style.removeProperty('--c'); }
/* v7/v8: light end = day 30 min..24 h and week 2.5 d..8 d -> light surface + dark ink */
function isLt(m){ return m!=null && ((m>=30&&m<1440)||(m>=3600&&m<11520)); }
/* v9: first paint and any dark<->light flip change instantly (no 1.2 s fade) */
function tint(el,h){ const wasLt=el.classList.contains('lt'), nowLt=!!(h&&h.c)&&isLt(h.m);
  if(!el._painted||wasLt!==nowLt){ el._painted=true; el.style.transition='none'; requestAnimationFrame(()=>requestAnimationFrame(()=>{ el.style.transition=''; })); }
  paint(el,h); el.classList.toggle('tinted',!!(h&&h.c)); el.classList.toggle('lt',nowLt); el.classList.toggle('wk',!!(h&&h.wk)); el.style.setProperty('--a',h&&h.c?heatA(h.m).toFixed(2):'0'); }
function heat(m){ if(m==null) return {cls:'unk',wk:false,c:'',m:null};
  if(m<1440){ const i=DAYCUT.findIndex(c=>m<c); return {cls:'d'+i,wk:false,c:heatC(m),m}; }
  const i=WEEKCUT.findIndex(c=>m<c); return i<0?{cls:'old wk',wk:true,c:heatC(m),m}:{cls:'w'+i+' wk',wk:true,c:heatC(m),m}; }
/* spark + activity word from a (it did something) + st */
function act(w){ if(w.a==null) return {h:heat(null),word:w.st==='busy'?'running':w.st==='ask'?'asking you':'no signal',busy:w.st==='busy',ask:w.st==='ask',m:null};
  if(w.st==='busy') return {h:{cls:'d0',wk:false,c:'var(--s0)'},word:'running',busy:true,m:0};
  if(w.st==='ask'){ const h=heat(w.a); return {h,word:'asking you',busy:false,ask:true,m:w.a}; }
  const h=heat(w.a); if(w.st==='done') return {h,word:w.a<1?'done just now':'done '+fmt(w.a),busy:false,m:w.a};
  return {h,word:'quiet '+fmt(w.a),busy:false,m:w.a}; }
function fmtS(m){ if(m!=null&&Math.round(m)>=60&&m<1440) return Math.floor(Math.round(m)/60)+' h ago'; return fmt(m); }
function ageHTML(m,short){ const h=heat(m), t=esc(short?fmtS(m):fmt(m));
  if(!h.wk) return '<span class="agetx">'+t+'</span>';
  const d=Math.floor(m/1440); return '<span class="wkchip">'+d+'d</span>'+(short?'':'<span class="agetx ago">ago</span>'); }
function ageBlk(m){ if(m==null) return '--'; if(m<1) return 'now'; const r=Math.round(m); if(r<60) return r+' min'; if(m<1440) return Math.floor(r/60)+' h'; return '<span class="wkchip">'+Math.floor(m/1440)+'d</span>'; }
function statusWords(w){ const a=act(w); if(w.st==='ask') return w.a==null?'asking you a question':'asking you a question, since '+fmt(w.a); return a.word; }
const initials=t=>{ const w=String(t||'').replace(/^[^a-z0-9]+/i,'').split(/[^a-z0-9]+/i).filter(Boolean); return ((w[0]||'?').slice(0,2)).toUpperCase(); };
const SPARK='<svg class="spark" viewBox="-10 -10 20 20" aria-hidden="true"><circle class="ring" r="9"/><path d="M0,-9 C1,-3 3,-1 9,0 C3,1 1,3 0,9 C-1,3 -3,1 -9,0 C-3,-1 -1,-3 0,-9Z"/></svg>';
const sparkCls=a=>'spark '+a.h.cls+(a.busy?' busy':'')+(a.ask?' ask':'');
function setSpark(sp,w){ const a=act(w); sp.setAttribute('class',sparkCls(a)); paint(sp,a.h); return a; }
function esc(s){ return String(s==null?'':s).replace(/[&<>"]/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;'}[c])); }
/* fuzzy match: substring first (score 0), else letters in order (score 1) */
function match(title,qq){ if(!qq) return {ok:true,hits:null,score:0}; const t=String(title==null?'':title).toLowerCase(), s=qq.toLowerCase(); const hits=new Set(); let j=0;
  const sub=t.indexOf(s); if(sub>=0){ for(let k=0;k<s.length;k++) hits.add(sub+k); return {ok:true,hits,score:0}; }
  for(let i=0;i<t.length&&j<s.length;i++){ if(t[i]===s[j]){hits.add(i);j++;} } return {ok:j===s.length,hits,score:1}; }
/* off-Space mark: here:false -> "D2", or the full-screen glyph for desktop 0 */
function offMark(e){ if(e.here!==false) return ''; if(e.desktop===0) return '<span class="dmk" title="on its own full-screen Space">&#10530;</span>';
  const d=Number(e.desktop); if(e.desktop!=null&&Number.isFinite(d)) return '<span class="dmk" title="on Desktop '+d+'">D'+d+'</span>'; return ''; }
/* ================= V11 (title bar + hover pop-up) helpers, BRIDGE.md "V11 additions" ================= */
/* status pill: busy = working, done = done · unread, ask = needs you; else done X ago (idle, from a) / quiet X ago (unknown, a else f) */
function statusPill(w){ if(!w) return {cls:'idle',text:'quiet',said:'quiet'};
  if(w.st==='busy') return {cls:'busy',text:'working',said:'working'};
  if(w.st==='done') return {cls:'unread',text:'done · unread',said:'done, unread'};
  if(w.st==='ask') return {cls:'ask',text:'needs you',said:'needs you'};
  if(w.st==='idle'){ const t=w.a==null?'done':w.a<1?'done just now':'done '+fmt(w.a); return {cls:'idle',text:t,said:t}; }
  const m=w.a!=null?w.a:w.f; const t=m==null?'quiet':m<1?'quiet just now':'quiet '+fmt(m); return {cls:'idle',text:t,said:t}; }
function heatWord(m){ if(m==null) return 'not seen yet'; if(m<10) return 'hot'; if(m<60) return 'warm'; if(m<1440) return 'cooling'; return 'cold'; }
/* marker spot on the 96 px mini gradient (day = left half, week = right half), percent */
function heatPos(m){ if(m==null) return null; if(m<1440) return 50*Math.sqrt(Math.max(0,m)/1440); return Math.min(100,50+50*(m-1440)/(7*1440)); }
function gradCSS(which){ const st=which==='day'?GDAY:GWEEK, f=which==='day'?pDay:pWeek, f0=f(st[0][0]), f1=f(st[st.length-1][0]);
  return 'linear-gradient(in oklab to right, '+st.map(([m,s])=>'var(--s'+s+') '+((f(m)-f0)/(f1-f0)*100).toFixed(2)+'%').join(', ')+')'; }
/* cut text from the LEFT ("…/work/sw1tcher") so the end stays, and keep it flush left (rtl ellipsis leaves a gap) */
function cutLeft(el,text){ text=String(text==null?'':text); el.textContent=text; if(el.scrollWidth<=el.clientWidth+1) return;
  let lo=1, hi=text.length; while(lo<hi){ const m=(lo+hi)>>1; el.textContent='…'+text.slice(m); if(el.scrollWidth<=el.clientWidth+1) hi=m; else lo=m+1; }
  el.textContent='…'+text.slice(lo); }
/* ================= optional extras (config.json) =================
   snapshot.features = {remote, remoteName, agents, board, aiAbout}. Missing = all off: the plain app.
   remote off = no machine tags anywhere. agents off = no agents tab / view / dock / who badge. board off = no ↗ links. */
function feats(s){ const f=(s||SNAP||{}).features||{}, n=typeof f.remoteName==='string'?f.remoteName.trim():'';
  return {remote:f.remote===true,remoteName:n||'other Mac',agents:f.agents===true,board:f.board===true,aiAbout:f.aiAbout===true}; }
/* machine ids: "local" = this Mac, "remote" = the configured second Mac */
const isRemote=m=>(m&&typeof m==='object'?m.machine:m)==='remote';
const macName=(m,s)=>isRemote(m)?feats(s).remoteName:'this Mac';
/* the small machine tag: '' when the remote extra is off */
const macTag=(m,s,cls)=>feats(s).remote?'<span class="'+(cls||'mtag')+'">'+esc(macName(m,s))+'</span>':'';
const machineWord=e=>feats().remote?macName(e):'';
/* V13 FINAL: title says 'tmux <session>'; a plain window says 'no tmux' (dashed tag). */
/* 0.5.3: the same idea as a small tag on Cards + list rows (only for plain windows the app has seen) */
const noTmuxTag=e=>e&&e.tmux===false?'<span class="mtag notm" title="plain tab, not in tmux: less is known about it">no tmux</span>':'';
const tmuxWord=e=>e&&e.tmux?(e.tsess?'tmux '+e.tsess:'tmux'):'no tmux';
const ICON={
 search:'<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2.2"><circle cx="10.5" cy="10.5" r="6.5"/><path d="M15.5 15.5 21 21"/></svg>',
 pin:'<svg class="pin" viewBox="0 0 24 24" fill="currentColor"><path d="M15 3l6 6-3 1-4 4 1 5-2 2-4-4-5 5-1-1 5-5-4-4 2-2 5 1 4-4z"/></svg>',
 jump:'<svg viewBox="0 0 24 24"><path d="M4 12h13M12 6l6 6-6 6"/></svg>',
 left:'<svg viewBox="0 0 24 24"><rect x="3" y="5" width="18" height="14" rx="2"/><rect x="3" y="5" width="9" height="14" rx="2" fill="currentColor" stroke="none" opacity=".55"/></svg>',
 right:'<svg viewBox="0 0 24 24"><rect x="3" y="5" width="18" height="14" rx="2"/><rect x="12" y="5" width="9" height="14" rx="2" fill="currentColor" stroke="none" opacity=".55"/></svg>',
 pinB:'<svg viewBox="0 0 24 24"><path d="M15 3l6 6-3 1-4 4 1 5-2 2-4-4-5 5M5 13l-2-2 2-2 5 1 4-4"/></svg>',
 rename:'<svg viewBox="0 0 24 24"><path d="M4 20h4L19 9l-4-4L4 16v4z"/><path d="M13 7l4 4"/></svg>',
 card:'<svg viewBox="0 0 24 24"><path d="M4 5h16v14H4z"/><path d="M13 7l4 4"/></svg>',
 close:'<svg viewBox="0 0 24 24"><path d="M6 6l12 12M18 6 6 18"/></svg>',
 fresh:'<svg viewBox="0 0 24 24"><path d="M20 11a8 8 0 1 0-2.3 5.7M20 5v6h-6"/></svg>',
 shrink:'<svg viewBox="0 0 24 24"><path d="M4 14h6v6M20 10h-6V4M10 14l-6 6M14 10l6-6"/></svg>',
 icon:'<svg viewBox="0 0 24 24"><circle cx="11" cy="12" r="8"/><path d="M8 14.5c1.6 1.6 4.4 1.6 6 0"/><path d="M8.5 9.5h.01M13.5 9.5h.01" stroke-width="2.6" stroke-linecap="round"/></svg>',
 icoAdd:'<svg viewBox="0 0 24 24" aria-hidden="true"><circle cx="11" cy="13" r="7.5"/><path d="M8.3 15c1.5 1.4 3.9 1.4 5.4 0"/><path d="M8.8 10.6h.01M13.2 10.6h.01" stroke-width="2.4" stroke-linecap="round"/><path d="M19 2.5v5M16.5 5h5"/></svg>'};
/* ================= 0.5.2: per-window icon ("emoji:🎵" | "sticker:<id>" | null) ================= */
function iconStr(e,cls){ const v=e&&typeof e.icon==='string'?e.icon:''; const c='ico'+(cls?' '+cls:'');
  if(v.startsWith('emoji:')&&v.length>6) return '<span class="'+c+'" aria-hidden="true">'+esc(v.slice(6))+'</span>';
  if(v.startsWith('sticker:')&&/^[a-z0-9-]{1,40}$/.test(v.slice(8))) return '<img class="'+c+' stk" alt="" aria-hidden="true" src="stickers/'+v.slice(8)+'.png">';
  return ''; }
/* the clickable icon spot left of a name: the icon, or a faint "add" face when there is none */
function icoSpot(e,cls){ const has=iconStr(e,cls); return '<button type="button" class="icospot'+(has?'':' empty')+'" data-ico="'+esc(e.id)+'" tabindex="-1" title="Icon (click to change)" aria-label="'+(has?'icon, click to change':'add an icon')+'">'+(has||ICON.icoAdd)+'</button>'; }

/* ================= 0.6.0 (BUILD-NOTE-0.6.0): context fullness, ✕ close (wrap-up), Fresh start, amber nudge ================= */
/* snapshot per entry: ctx null|{pct,tok,win,cmp} · nudge bool (Swift: pct>=70 or cmp>0) · wrap null|{st:wait|wrap|start,mode:close|fresh,at,ask} · twin bool */
function ctxPct(e){ const c=e&&e.ctx; if(!c||typeof c!=='object') return null; const p=Math.round(Number(c.pct)); return Number.isFinite(p)?Math.max(0,Math.min(100,p)):null; }
function ctxCmp(e){ const c=e&&e.ctx, n=c&&typeof c==='object'?Number(c.cmp):0; return Number.isFinite(n)&&n>0?Math.floor(n):0; }
function wrapOf(e){ const w=e&&e.wrap; return w&&typeof w==='object'&&['wait','wrap','start'].includes(w.st)?w:null; }
const WRAP_SLOW=120000;   /* a wait/wrap-up older than 2 min says so (Swift's at, ms) */
function wrapText(w){ const fresh=w.mode==='fresh', slow=Number.isFinite(Number(w.at))&&Number(w.at)>0&&Date.now()-Number(w.at)>WRAP_SLOW&&w.st!=='wait'?' · taking long':'';
  return wrapText0(w,fresh)+slow; }
function wrapText0(w,fresh){
  if(w.st==='wait') return (fresh?'Fresh start when done':'Closes when done')+(w.ask?' · answer it first':'');
  if(w.st==='wrap') return fresh?'Writing the handoff…':'Wrapping up… saving notes';
  return 'Starting the fresh chat…'; }
const isNudge=e=>!!(e&&e.nudge===true&&!wrapOf(e));
/* the thin fullness meter + "NN%" (null ctx = a dim dash) */
function meterStr(e){ const p=ctxPct(e);
  if(p==null) return '<span class="mtr none" title="context: not known yet"><span class="pct">—</span></span>';
  return '<span class="mtr'+(p>=70?' hi':p>=50?' mid':'')+'" title="context '+p+'% full'+(ctxCmp(e)?' · compacted ×'+ctxCmp(e):'')+'"><span class="trk" aria-hidden="true"><i style="width:'+p+'%"></i></span><span class="pct">'+p+'%</span></span>'; }
function ctxSaid(e){ const p=ctxPct(e), c=ctxCmp(e), t=ctxTok(e); return p==null?'context unknown':(t?fmtTok(t)+' tokens, ':'')+'context '+p+'% full'+(c?', compacted '+c+' time'+(c>1?'s':''):''); }
const X_TIP='Close: wrap up (save what matters), then close', X_NOW='Click again = close now, no wrap-up';
function closeBtn(e,cls){ const w=wrapOf(e), t=w?X_NOW:X_TIP;
  return '<button type="button" tabindex="-1" class="kx'+(w?' now':'')+(cls?' '+cls:'')+'" data-act="closeChat" data-id="'+esc(e.id)+'" title="'+t+'" aria-label="'+esc((w?'close now, no wrap-up: ':'close and wrap up: ')+e.title)+'">✕</button>'; }
function freshBtn(e,cls){ return '<button type="button" tabindex="-1" class="fsb'+(cls?' '+cls:'')+'" data-act="fresh" data-id="'+esc(e.id)+'" title="Fresh start: write a handoff, end this chat, start a new one in the same window with it" aria-label="'+esc('fresh start: '+e.title)+'"><span class="g" aria-hidden="true">↻</span>Fresh start</button>'; }
/* ✕ / Fresh start → Swift. A 2nd click of the same kind within 600 ms (a double-click) is dropped, for ANY chat:
   "close now, no wrap-up" needs a deliberate second click, and a closed card's neighbour sliding under the mouse can't catch the 2nd click. */
const ACT_LAST=new Map();
function postAct(a,id){ const t=Date.now(); if(t-(ACT_LAST.get(a)||0)<600) return false; ACT_LAST.set(a,t); post({a,id}); return true; }
function wrapStrip(w,cls){ return '<div class="'+cls+' st-'+esc(w.st)+'" role="status"><i class="spin" aria-hidden="true"></i><span class="wtx">'+esc(wrapText(w))+'</span></div>'; }

/* ================= bridge ================= */
let SNAP=null, BYID=new Map(), LAST_OPEN=null;
function post(o){ if(!DEMO){ try{ const h=window.webkit&&window.webkit.messageHandlers&&window.webkit.messageHandlers.sw1; if(h){ h.postMessage(o); return; } }catch(e){} }
  console.log('[sw1 ->] '+JSON.stringify(o)); if(DEMO&&window.demoAct) window.demoAct(o); }
/* only touch the DOM when the html really changed (Swift updates up to ~10x/s; replacing nodes under the mouse eats clicks) */
function setHTML(el,h){ if(el._h!==h){ el._h=h; el.innerHTML=h; } }
function setText(el,t){ t=String(t==null?'':t); if(el.textContent!==t) el.textContent=t; }
/* keep the same DOM nodes for the same ids (Swift updates up to ~10x/s) */
function reconcile(box,items,make,upd,before){ const have=new Map([...box.children].filter(c=>c.dataset.id!=null).map(c=>[c.dataset.id,c]));
  const nodes=items.map(it=>{ let el=have.get(it.e.id); if(!el) el=make(it.e); upd(el,it); return el; });
  const keep=new Set(items.map(it=>it.e.id)); have.forEach((el,id)=>{ if(!keep.has(id)) el.remove(); });
  /* place from the end; only move a node whose next sibling is wrong (moving a node in place cancels a click under the mouse) */
  for(let i=nodes.length-1;i>=0;i--){ const ref=i===nodes.length-1?(before||null):nodes[i+1]; if(nodes[i].parentNode!==box||nodes[i].nextSibling!==ref) box.insertBefore(nodes[i],ref); } }
/* the page calls sw1Page(render): render(snap, opened) runs on every update; opened = openedAt changed (play the open motion) */
function sw1Page(render,more){
  window.sw1=Object.assign({ theme(th){ if(window.SW1THEME) SW1THEME.apply(th); },   /* 0.7.3: every panel follows the skin */
    update(s){ if(!s) return; SNAP=s; BYID=new Map((s.entries||[]).map(e=>[e.id,e]));
    document.body.dataset.theme=s.theme||'gruvbox'; document.body.classList.toggle('rm',!!s.reduceMotion);
    const opened=s.openedAt!==LAST_OPEN;
    try{ render(s,opened); LAST_OPEN=s.openedAt; }catch(err){ console.error(err); post({a:'error',msg:String(err&&err.message||err).slice(0,300)}); } } },more||{});
  const go=()=>{ if(DEMO){ if(!Q.has('frame')) document.body.classList.add('demo'); demoStart(); } else post({a:'ready'}); RESEND.forEach(f=>f()); };
  if(document.readyState==='loading') document.addEventListener('DOMContentLoaded',go); else go(); }
/* ordered entries: snapshot.order as given (never re-sorted) */
function ordered(s){ return (s.order||[]).map(id=>BYID.get(id)).filter(Boolean); }
/* digit badge: the nth entry of order (1-9), only while digits is on */
function digitOf(s,id){ if(!s.digits) return 0; const i=(s.order||[]).indexOf(id); return i>=0&&i<9?i+1:0; }
/* panel height -> Swift (box + its shadow margins) */
const RESEND=[];
function watchHeight(box){ let last=-1; const send=(force)=>{ const cs=getComputedStyle(box); const h=Math.ceil(box.offsetHeight+parseFloat(cs.marginTop)+parseFloat(cs.marginBottom));
    if(h!==last||force===true){ last=h; post({a:'resize',h}); } };
  new ResizeObserver(()=>send()).observe(box); RESEND.push(()=>send(true)); return send; }
function playOpen(box){ box.classList.remove('opening'); void box.offsetWidth; box.classList.add('opening'); }
/* click on the see-through part of a panel page = close it */
function dismissOnOutside(box){ document.addEventListener('mousedown',e=>{ if(!box.contains(e.target)) post({a:'dismiss',why:'outside'}); }); }

/* ================= V15 helpers (search list, cards) ================= */
const shortAge=m=>m==null?'--':m<1?'now':m<60?Math.round(m)+' min':m<1440?Math.floor(Math.round(m)/60)+' h':Math.floor(m/1440)+'d';
/* spark as a string (inline --c), for rows rebuilt with setHTML */
function sparkStr(w){ const a=act(w); return SPARK.replace('class="spark"','class="'+sparkCls(a)+'" style="--c:'+(a.h.c||'var(--s6)')+'"'); }
function pillStr(w,sm){ const p=statusPill(w); return '<span class="tpill '+p.cls+(sm?' sm':'')+'">'+esc(p.text)+'</span>'; }
const isNeed=e=>e&&e.st==='ask';
/* one line with the match marked. ms/ml = UTF-16 start/length from Swift. Other copies of q are marked too.
   maxPre = keep at most this many chars before the match, trim the front with "…" so the match shows. */
function markHit(t,ms,ml,q,maxPre){ t=String(t==null?'':t); ms=Math.max(0,Math.min(t.length,ms|0)); ml=Math.max(0,Math.min(t.length-ms,ml|0));
  const spans=[[ms,ms+ml]], lo=t.toLowerCase(), s=String(q||'').toLowerCase();
  if(s&&lo.length===t.length){ let p=0; for(;;){ const i=lo.indexOf(s,p); if(i<0) break; if(i+s.length<=ms||i>=ms+ml) spans.push([i,i+s.length]); p=i+Math.max(1,s.length); } }
  spans.sort((a,b)=>a[0]-b[0]);
  let start=0; if(maxPre!=null&&ms>maxPre){ start=ms-Math.floor(maxPre*0.6);
    const c=t.charCodeAt(start); if(c>=0xDC00&&c<=0xDFFF) start--; }   /* never cut a surrogate pair */
  let out=start?'…':'', p=start;
  for(const [a,b] of spans){ if(b<=p||a<p||b<=a) continue; out+=esc(t.slice(p,a))+'<span class="mk">'+esc(t.slice(a,b))+'</span>'; p=b; }
  return out+esc(t.slice(p)); }

/* ================= demo (?demo=1): 17 made-up windows for previews and screenshots =================
   &feat=remote,agents,board,ai (or all) turns the extras on; &rname=<label> names the other Mac. Default = all off. */
const DEMO_W=[
 {id:'blog',title:'blog redesign',f:0,a:0,st:'busy',machine:'remote',chat:1,ts:'blog',dir:'~/code/blog',L:[
  '$ claude','> read DESIGN.md (layout v3, strict thirds)','> backing up src/styles to styles-pre/','  cp -R src/styles src/styles-pre   ok',
  '> new layout: thin header, search, cards, split','> post rows: title, date, tags, read time','> gradient stays on the empty list rows',
  '> no gradient on the hit rows','> build only after the mockup is signed off','> audit: lowest contrast 7.4:1, 0 under 14 px','  writing src/pages/index.html ...']},
 {id:'api',title:'api server: release build',f:3,a:1,st:'busy',machine:'remote',chat:1,ts:'api',dir:'~/code/api-server',L:[
  '$ npm run build','Building for production...','[412/418] Compiling routes/auth.ts','Build complete! (38.2s)','$ npm test','50 passed, 0 failed',
  '> tagged build 2.4.9','> rate limiter: 3 hot paths ok','$ npm run build','Build complete! (12.9s)','> waiting on the review before the next build']},
 {id:'login',title:'fix login bug',f:8,a:6,st:'ask',machine:'remote',chat:1,ts:'login',dir:'~/code/webapp',hist:[2],L:[
  '$ claude','> login bug: session drops after 15 min','> build traced: the refresh token is never sent on retry','> wrote a failing test in auth.test.ts',
  '> fix ready in two flavors, both pass the test','? Which fix: refresh on 401 (A) or refresh early on a timer (B)?']},
 {id:'notes',title:'release notes',f:12,a:2,st:'busy',machine:'remote',chat:1,ts:'notes',dir:'~/code/api-server',L:[
  '$ claude','> release notes: 14 merged PRs since 2.4.8','> grouped by area: auth, billing, search','> drafted the upgrade steps','> 2 breaking changes flagged']},
 {id:'web',title:'webapp - npm run dev',f:20,a:0.5,st:'busy',machine:'local',chat:0,ts:'webapp',dir:'~/code/webapp',L:[
  '> webapp@0.9.2 dev','> vite --host','  VITE v6.1.0  ready in 412 ms','  Local:   http://localhost:5173/','  hmr update /src/pages/Login.tsx',
  '  hmr update /src/styles/gradient.css','  hmr update /src/build/rollup-plugin.ts']},
 {id:'docs',title:'docs site',f:35,a:30,st:'done',machine:'remote',chat:1,ts:'docs',dir:'~/code/docs',L:[
  '$ claude','> docs: getting started page rewritten','> npm run docs:build  7.1 s','> fixed 12 broken links','> done. search index rebuilt']},
 {id:'cli',title:'cli release build',f:55,a:50,st:'idle',machine:'local',chat:0,ts:'cli',dir:'~/code/cli',L:[
  '$ cargo build --release','    Finished release [optimized] target(s) in 41.2s','$ cargo build --tests','$ ./scripts/build-package.sh target/release/cli','  build ok: dist/cli-1.3.0.tar.gz','$']},
 {id:'game',title:'game sprites',f:130,a:120,st:'ask',machine:'remote',chat:1,ts:'game',dir:'~/code/game',L:[
  '$ claude','> sprites: 24 desk props at 128x64','> palette gradient locked to the style guide','> sheet props_v4.png (2048 x 1024)',
  '? Two lamp styles fit. Keep brass (A) or neon tube (B)?']},
 {id:'video',title:'promo video',f:200,a:190,st:'done',machine:'remote',chat:1,ts:'video',dir:'~/code/promo-video',L:[
  '$ claude','> promo: 3 cuts on the beat','> render promo-v2.mp4 (32 s)','> background gradient sweep at 0:04','> done. file in out/promo-v2.mp4']},
 {id:'budget',title:'budget sheet',f:260,a:255,st:'idle',machine:'remote',chat:1,ts:'budget',dir:'~/code/budget',L:[
  '$ claude','> imported 3 months of CSV exports','> categories: 18 rules, 4 new','> monthly chart added to the summary tab']},
 {id:'led',title:'led-engine serve',f:300,a:1,st:'busy',machine:'local',chat:0,ts:'led',dir:'~/code/led-engine',L:[
  '$ node serve.js','[led] DDP 192.168.1.37 frame 18233 ok','[led] effect ember-drift  fps 40','[led] effect gradient-wave fps 40','[led] rebuild effects index (14 effects)']},
 {id:'playlist',title:'playlist tool',f:600,a:590,st:'idle',machine:'remote',chat:1,ts:'playlist',dir:'~/code/playlist-tool',L:[
  '$ claude','> 8 playlists built from the CSV','> duplicates removed (3 songs)','> rebuilt the match report']},
 {id:'grep',title:'notes grep',f:900,a:900,st:'idle',machine:'local',chat:0,ts:'notes',dir:'~/notes',L:[
  '$ rg -n "push-down" projects/','projects/app/notes.md:14: push-down: work area under both bars','$ rg -l "gradient" projects','projects/app/GRADIENT-SPEC.md']},
 {id:'pricing',title:'pricing research',f:1300,a:1290,st:'idle',machine:'remote',chat:1,ts:'pricing',dir:'~/code/pricing',L:[
  '$ claude','> pricing: 3 plan tiers drafted','> cost per seat: $4.20 at 1k users']},
 {id:'printer',title:'3d printer setup',f:2000,a:2000,st:'idle',machine:'remote',chat:1,ts:'printer',dir:'~/code/printer',L:[
  '$ claude','> printer: setup checklist ready','> first print: the calibration cube']},
 {id:'parts',title:'parts order',f:3000,a:3000,st:'idle',machine:'remote',chat:1,ts:'parts',dir:'~/code/parts',L:[
  '$ claude','> power supply: 850W, fully modular','> 3 shops checked, best $109.90 with code']},
 {id:'shader',title:'shader lab',f:5000,a:5000,st:'idle',machine:'local',chat:0,ts:'shader',dir:'~/code/shader-lab',L:[
  '$ npm run dev','  shader lab ready on :5180','  compiled gradient-noise.frag']}];
let DS=null;
function demoFeatures(){ const v=String(Q.get('feat')||''), on=k=>v==='all'||v.split(',').includes(k);
  return {remote:on('remote'),remoteName:Q.get('rname')||'studio',agents:on('agents'),board:on('board'),aiAbout:on('ai')}; }
function demoNeeds(e){ if(e.st==='ask') return 'asking you a question'; if(e.st==='done') return 'finished since you looked'; return ''; }
function demoOrder(){ const pins=DS.entries.filter(e=>e.pin).sort((a,b)=>a.pin-b.pin), rest=DS.entries.filter(e=>!e.pin).sort((a,b)=>(a.f??1e9)-(b.f??1e9));
  DS.order=[...pins,...rest].map(e=>e.id); DS.entries.forEach(e=>e.needs=demoNeeds(e)); DS.needsCount=DS.entries.filter(e=>e.needs).length; }
function demoSnap(){ const panel=document.body.dataset.panel; const now=Date.now(), F=demoFeatures();
  const entries=DEMO_W.map(w=>({id:w.id,title:w.title,kind:'window',machine:F.remote?w.machine:'local',f:w.f,a:w.a,st:w.st,needs:'',pin:null,shrunk:false,current:w.id==='blog',desktop:1,here:true,
    folder:w.dir,cmd:w.chat?'claude':w.L[0].replace(/^[$>] /,''),chat:!!w.chat,tmux:true,tsess:w.ts,twins:2,twl:[],fs:false,auto:w.title,renamed:false,icon:null}));
  if(Q.get('icons')==='1') Object.entries({blog:'🎨',api:'🧑‍💻',login:'🤖',playlist:'🎵',budget:'🏠',parts:'💰'}).forEach(([id,v])=>{ const e=entries.find(x=>x.id===id); if(e) e.icon='emoji:'+v; });
  if(Q.get('need')==='0') entries.forEach(e=>{ if(e.st==='ask') e.st='idle'; });
  if(Q.get('need')==='1') entries.filter(e=>e.st==='ask').slice(1).forEach(e=>e.st='idle');
  if(Q.get('plain')){ const e=entries.find(x=>x.id===Q.get('plain')); if(e){ e.tmux=false; e.tsess=''; e.twins=0; } }
  demo060(entries); demo070(entries);
  if(Q.get('pins')) Q.get('pins').split(',').forEach((id,i)=>{ const e=entries.find(x=>x.id===id); if(e) e.pin=i+1; });
  if(Q.get('st')){ const e=entries.find(x=>x.id===(Q.get('id')||'blog')); if(e) e.st=Q.get('st'); }
  if(Q.get('long')){ const e=entries.find(x=>x.id===(Q.get('id')||'blog')); if(e){ e.title='blog redesign: thin header, search, cards and a dark mode, long name test'; e.folder='~/code/blog/src/components/layout/header/variants/dark/shots/v15'; } }
  DS={v:1,now,theme:Q.get('theme')||'gruvbox',reduceMotion:Q.has('rm')||navigator.webdriver===true,panel,openedAt:now,arg:null,digits:Q.get('digits')==='1',entries,order:[],needsCount:0,
    hotkey:'⌥ Space',version:'0.5.0 (stage1-demo)',toast:null,jumping:null,split:Q.get('split')==='1',searchLast:null,step:null,closeArm:null,
    lines:Object.fromEntries(DEMO_W.filter(w=>w.chat).map(w=>[w.id,w.L.slice(-3)])),features:F,team:[],people:[]};
  if(F.agents) Object.assign(DS,demoTeam(now));
  if(Q.get('alllines')!=='0') DEMO_W.forEach(w=>{ if(!DS.lines[w.id]) DS.lines[w.id]=w.L.slice(-3); });   /* question for Swift: last line of every window for the empty search list */
  demoOrder();
  if(panel==='card'||panel==='menu') DS.arg={id:Q.get('id')||DS.order[0],from:'bar'};
  if(panel==='card'&&Q.get('chat')) DS.arg={id:Q.get('id')||'login',from:'jump',chatHit:{t:'> build traced: the refresh token is never sent on retry',ms:2,ml:5,before:['$ claude','> login bug: session drops after 15 min'],after:['> wrote a failing test in auth.test.ts','> fix ready in two flavors, both pass the test'],note:'older than the scrollback · from the chat history'}};
  if(panel==='title') DS.arg={id:Q.get('id')==='none'?null:(Q.get('id')||'blog')};
  if(Q.get('step')) DS.step={dir:+(Q.get('dir')||1),n:+Q.get('step'),of:entries.length};
  if(Q.get('arm')) DS.closeArm={id:DS.arg&&DS.arg.id||'blog',text:'⌥Q again to close “'+((BYID_DEMO(DS.arg&&DS.arg.id||'blog')||{}).title||'')+'”'};
  if(panel==='jump') DS.arg={query:Q.get('q')||'',sel:Q.get('sel')?+Q.get('sel'):null};
  if(panel==='cards') DS.arg={filter:Q.get('filter')||'all',mac:Q.get('mac')||'both'};
  if(Q.get('last')) DS.searchLast={q:Q.get('last'),n:+(Q.get('hit')||2),of:+(Q.get('of')||10),at:now};
  if(Q.get('open')) DS.open=Q.get('open');
  if(Q.get('cf')) DS.cardsFilter=Q.get('cf');   /* 0.7.1 demo: bar tab lit for Cards vs Agents */
  if(Q.get('toast')) DS.toast={text:Q.get('toast'),at:now}; if(Q.get('jumping')) DS.jumping={id:'cli',desktop:+Q.get('jumping'),at:now};
  if(Q.get('sweep')!=null){ const m=+Q.get('sweep'); DS.entries.forEach(e=>{ if(e.f!=null) e.f=m; }); }
  return DS; }
/* 0.6.0 demo: fullness 12/55/72/93, one compacted, wait / wrap-up / fresh handoff / fresh start states.
   URL helpers: &states=0 (no 0.6.0 states) · &wrap=<id>:<wait|wrap|start>:<close|fresh>[:ask],... or none · &nudge=<id>:<pct>[:<cmp>],... */
const DEMO_060={blog:[55],api:[72],login:[12],notes:[47,0,'wait','close'],docs:[38,1],game:[93],video:[71,0,'wrap','close'],budget:[35,0,'start','fresh'],playlist:[52],pricing:[18],printer:null,parts:[30,0,'wrap','fresh']};
const demoCtx=(pct,cmp)=>({pct,tok:pct*2000,win:200000,cmp:cmp||0});
const demoNudgeSet=e=>{ e.nudge=!!(e.ctx&&(e.ctx.pct>=70||e.ctx.cmp>0)); };
function demo060(entries){ const now=Date.now();
  entries.forEach(e=>{ const d=e.chat?DEMO_060[e.id]:null; e.ctx=d?demoCtx(d[0],d[1]):null; e.wrap=d&&d[2]?{st:d[2],mode:d[3],at:now-20000,ask:false}:null; });
  if(Q.get('states')==='0') entries.forEach(e=>{ e.ctx=null; e.wrap=null; });
  if(Q.get('wrap')==='none') entries.forEach(e=>e.wrap=null);
  else if(Q.get('wrap')) Q.get('wrap').split(',').forEach(x=>{ const [id,st,mode,ask]=x.split(':'), e=entries.find(y=>y.id===id); if(e) e.wrap={st:st||'wait',mode:mode||'close',at:now,ask:ask==='ask'}; });
  if(Q.get('nudge')) Q.get('nudge').split(',').forEach(x=>{ const [id,p,c]=x.split(':'), e=entries.find(y=>y.id===id); if(e) e.ctx=demoCtx(+p||0,+c||0); });
  entries.forEach(demoNudgeSet); entries.forEach(e=>e.twin=!!e.tmux); }
/* 0.7.0 demo: title bar data (agent · about · dn = min since the last finished action · kw = 2 plain keywords) */
const DEMO_070={blog:['designer','Redesigning the blog: thin header, search and cards. Mockup is open in the browser; waiting on a pick of the default color theme.',12,['blog','design']],
  api:['builder','Building 2.4.9: auth refactor and the new rate limiter. All 50 tests pass; one more build after the review.',2,['api server','release']],
  login:['debugger','Login bug traced to the refresh token. Two fixes ready, both pass the new test. Asking which one to keep.',8,['webapp','bug']],
  notes:['writer','Release notes for 2.4.9: 14 PRs grouped by area, upgrade steps drafted.',3,['api server','docs']],
  docs:['writer','Docs site: getting started rewritten, 12 broken links fixed, search index rebuilt.',30,['docs','site']]};
function demo070(entries){ const ag=demoFeatures().agents;
  entries.forEach(e=>{ const d=DEMO_070[e.id]; if(d){ e.agent=ag?d[0]:null; e.about=d[1]; e.dn=d[2]; e.kw=d[3]; }
    else if(e.chat){ e.agent=null; e.about='Turning a side project into a small app: search, cards, one window per chat.'; e.dn=e.a; e.kw=[e.ts||'chat']; } });
  if(Q.get('agent')==='0'){ const e=entries.find(x=>x.id===(Q.get('id')||'blog')); if(e) e.agent=null; }
  if(Q.get('about')==='0') entries.forEach(e=>e.about=null);
  if(Q.get('dn')){ const e=entries.find(x=>x.id===(Q.get('id')||'blog')); if(e) e.dn=+Q.get('dn'); } }
/* demo agent jobs (only with &feat=agents): what Swift sends as snapshot.team / snapshot.people */
function demoTeam(now){ return {team:[{agent:'builder',st:'busy',about:'Nightly build and tests',n:2,of:4,start:now-12*60000,machine:'remote',
    steps:[{t:'Pull and install',s:'done'},{t:'Build',s:'now'},{t:'Run the tests',s:'next'},{t:'Write the report',s:'next'}]}],
  people:[{id:'builder',name:'Builder',role:'builds and tests'},{id:'designer',name:'Designer',role:'looks and mockups'},{id:'debugger',name:'Debugger',role:'finds bugs'},{id:'writer',name:'Writer',role:'notes and docs'}]}; }
/* demo skin: ?skin=<id> from tools/sw1-themes.js (the bundled skins), loaded only in demo pages */
function demoSkin(){ if(!window.SW1THEME||!window.sw1||!window.sw1.theme) return; const L=window.SW1_THEMES||[], id=Q.get('skin')||'dark-red';
  const t=L.find(x=>x.id===id)||L.find(x=>x.id==='dark-red')||{id:'dark-red'}; const T=JSON.parse(JSON.stringify(t));
  if(Q.get('ghostty')==='1') T.ghostty={bg:'#282828',fg:'#ebdbb2',palette:['#282828','#cc241d','#98971a','#d79921','#458588','#b16286','#689d6a','#a89984','#928374','#fb4934','#b8bb26','#fabd2f','#83a598','#d3869b','#8ec07c','#ebdbb2']};
  if(Q.get('preview')==='1') T.preview=true;
  window.sw1.theme(T); }
/* demo of what Swift does on ✕ / Fresh start (BUILD-NOTE-0.6.0 §2/§4): busy or asking = wait; idle = wrap up now; ✕ while wrap = close now */
const DEMO_T=Q.has('fast')?150:1400;
function demoGone(id){ DS.entries=DS.entries.filter(x=>x.id!==id); if(DS.arg&&DS.arg.id===id) DS.arg={id:null}; demoOrder(); demoPush(); }
function demoLater(id,f){ setTimeout(()=>{ const e=DS&&DS.entries.find(x=>x.id===id); if(e&&f(e)!==false){ demoOrder(); demoPush(); } },DEMO_T); }
function demoClose(e){ if(e.wrap){ demoGone(e.id); return false; }
  const busy=e.st==='busy'||e.st==='ask'; e.wrap={st:busy?'wait':'wrap',mode:'close',at:Date.now(),ask:e.st==='ask'};
  if(!busy) demoLater(e.id,x=>{ if(x.wrap&&x.wrap.mode==='close'){ demoGone(x.id); } return false; }); }
function demoFresh(e){ if(e.wrap) return false; const busy=e.st==='busy'||e.st==='ask'; e.wrap={st:busy?'wait':'wrap',mode:'fresh',at:Date.now(),ask:e.st==='ask'};
  if(!busy) demoLater(e.id,x=>{ if(!x.wrap||x.wrap.mode!=='fresh') return false; x.wrap.st='start';
    demoLater(x.id,y=>{ if(!y.wrap||y.wrap.mode!=='fresh') return false; y.wrap=null; y.ctx=demoCtx(2,0); y.st='busy'; y.a=0; y.f=0; demoNudgeSet(y); }); }); }
function BYID_DEMO(id){ return DEMO_W.find(w=>w.id===id); }
/* demo search = what Swift does (BRIDGE "V15 FINAL"): case-insensitive substring, windows in order, name hit first, newest line first */
function demoSearch(q,seq){ const s=q.toLowerCase(), hits=[]; let wins=0;
  for(const id of DS.order){ const w=BYID_DEMO(id), e=DS.entries.find(x=>x.id===id); if(!w||!e) continue; const mine=[];
    const ni=e.title.toLowerCase().indexOf(s); if(ni>=0) mine.push({id,k:'name',t:e.title,ms:ni,ml:q.length,line:0,of:0,pane:'%'+id,at:null});
    const base=9880-w.L.length;
    for(let i=w.L.length-1;i>=0;i--){ const j=w.L[i].toLowerCase().indexOf(s); if(j<0) continue; const chat=(w.hist||[]).includes(i);
      mine.push({id,k:chat?'chat':'line',t:w.L[i],ms:j,ml:q.length,line:chat?0:base+i+1,of:9880,pane:'%'+id,at:chat?DS.now-((w.a??w.f)+(w.L.length-1-i)*4)*60000:null}); }
    if(mine.length){ wins++; hits.push(...mine); } }
  const loc=DS.entries.filter(e=>e.machine!=='remote').length;
  return {seq,q,ms:0.4,total:hits.length,windows:wins,searched:{windows:DS.entries.length,local:loc,remote:DS.entries.length-loc,chats:DS.entries.filter(e=>e.chat).length,lines:DEMO_W.reduce((n,w)=>n+w.L.length,0)},hits}; }
/* 0.5.4 Closed tab demo: 5 closed chats (this Mac + the other Mac when remote is on) */
const DEMO_CLOSED=[
 {sid:'c1a2b3c4-0000-4000-8000-000000000001',mac:'local',name:'audio-loop',icon:'emoji:🎛️',path:'~/code/audio-loop',min:42,first:'build 9: library rescan',L:['> build 9: library rescan + ⌘R','⏺ Rescan done: 1,204 tracks','> phrases 4/8/16 from the track sections']},
 {sid:'c1a2b3c4-0000-4000-8000-000000000002',mac:'remote',name:'brand guide',icon:null,path:'~/code/brand',min:190,first:'brand guide for the logo',L:['> brand guide for the logo','⏺ Palette locked: gruvbox warm','> gradient on the header?']},
 {sid:'c1a2b3c4-0000-4000-8000-000000000003',mac:'local',name:'wall-art',icon:'emoji:🖼️',path:'~/notes',min:60*26,first:'wood frame fit',L:['> wood frame fit','⏺ 3 angles rendered','> swap the gradient print']},
 {sid:'c1a2b3c4-0000-4000-8000-000000000004',mac:'remote',name:'headphones order',icon:null,path:'~/notes',min:60*24*4,first:'find the best price on new headphones',L:['> find the best price on new headphones','⏺ two shops have it in stock']},
 {sid:'c1a2b3c4-0000-4000-8000-000000000005',mac:'local',name:'Raspberry Pi network connectivity',icon:null,path:'~/pi',min:60*24*12,first:'pi wont join wifi',L:['> pi wont join wifi','⏺ wpa_supplicant country code missing']}];
function demoClosed(q,seq){ const s=q.toLowerCase(), now=DS.now||Date.now(), hits=[]; let total=0;
  const F=demoFeatures();
  for(const c of DEMO_CLOSED){ if(c.mac==='remote'&&!F.remote) continue; const base={cid:c.mac+':'+c.sid,sid:c.sid,mac:c.mac,name:c.name,icon:c.icon,path:c.path,mt:now-c.min*60000,first:c.first,at:null};
    if(!s){ hits.push(Object.assign(base,{k:'none',t:'',ms:0,ml:0,count:0})); continue; }
    const m=c.L.map((t,i)=>[t,i]).filter(([t])=>t.toLowerCase().includes(s));
    const nameHit=c.name.toLowerCase().includes(s)||c.path.toLowerCase().includes(s);
    if(!m.length&&!nameHit) continue; total+=m.length+(nameHit?1:0);
    if(m.length){ const t=m[m.length-1][0]; hits.push(Object.assign(base,{k:'line',t,ms:t.toLowerCase().indexOf(s),ml:q.length,count:m.length})); }
    else hits.push(Object.assign(base,{k:'name',t:'',ms:0,ml:0,count:0})); }
  const st=Q.get('cremote')||'ok';
  return {seq,q,total,chats:hits.length,hits,state:{local:'ok',remote:F.remote?st:'none'},days:30}; }
function demoPush(){ DS.now=Date.now(); window.sw1.update(JSON.parse(JSON.stringify(DS))); }
window.demoAct=function(o){ if(!DS) return; const e=DS.entries.find(x=>x.id===o.id);
  if(o.a==='search'){ const r=demoSearch(o.q,o.seq); setTimeout(()=>window.sw1.results&&window.sw1.results(r),5); return; }
  if(o.a==='closedSearch'){ const r=demoClosed(o.q,o.seq); setTimeout(()=>window.sw1.closedResults&&window.sw1.closedResults(r),5); return; }
  if(o.a==='pin'&&e&&!e.pin){ e.pin=DS.entries.filter(x=>x.pin).length+1; }
  else if(o.a==='unpin'&&e){ e.pin=null; DS.entries.filter(x=>x.pin).sort((a,b)=>a.pin-b.pin).forEach((x,i)=>x.pin=i+1); }
  else if(o.a==='shrink'&&e) e.shrunk=true; else if(o.a==='unshrink'&&e) e.shrunk=false;
  else if(o.a==='rename'&&e){ e.title=o.value?o.value:e.auto; e.renamed=!!o.value; }
  else if(o.a==='icon'&&e){ e.icon=o.value||null; }
  else if(o.a==='closeChat'&&e){ if(demoClose(e)===false) return; }
  else if(o.a==='fresh'&&e){ if(demoFresh(e)===false) return; }
  else if(o.a==='split'){ DS.split=!DS.split; }
  else if((o.a==='jump'||o.a==='searchJump')&&e){ e.f=0; if(e.st==='done') e.st='idle'; DS.toast=null; DS.jumping=null;
    if(o.a==='searchJump') DS.searchLast={q:o.q,n:o.n,of:o.of,at:Date.now()}; }
  else return; demoOrder(); demoPush(); };
function demoStart(){ demoSnap();
  if(window.SW1THEME&&!window.SW1_THEMES&&Q.get('skin')!=='none'){ const sc=document.createElement('script'); sc.src='tools/sw1-themes.js'; sc.onload=()=>{ demoSkin(); demoPush(); }; sc.onerror=()=>{ demoSkin(); demoPush(); }; document.head.appendChild(sc); return; }
  demoSkin(); demoPush(); }

/* ================= 0.7.4 token meter: real token count + a live meter ================= */
function ctxTok(e){ const c=e&&e.ctx, n=c&&typeof c==='object'?Number(c.tok):0; return Number.isFinite(n)&&n>0?Math.floor(n):0; }
function fmtTok(n){ n=Math.max(0,Math.round(n)); if(n>=1e6) return (n/1e6).toFixed(n>=1e7?1:2)+'M'; if(n>=1e5) return Math.round(n/1e3)+'k'; if(n>=1e3) return (n/1e3).toFixed(1)+'k'; return String(n); }
const TOK_SEEN=new Map();   /* key -> last number shown (count-ups start from here) */
const tokRM=()=>!!(window.SW1_RM||(window.matchMedia&&matchMedia('(prefers-reduced-motion: reduce)').matches));
/* 0.7.4c: the COUNT is the animation. Digits roll up like an odometer while tokens grow,
   then the number lands with a small duck-and-settle (soft glow fades). No bar effects, no floaters. */
function tokPaint(el,str){
  let sp=el._sp;
  if(!sp||sp.length!==str.length){ el.textContent=''; sp=el._sp=[];
    for(const ch of str){ const c=document.createElement('span'); c.className='tch'; c.textContent=ch; el.appendChild(c); sp.push(c); } return; }
  for(let i=0;i<str.length;i++){ const c=sp[i]; if(c.textContent!==str[i]){ c.textContent=str[i];
    if(/[0-9]/.test(str[i])){ c.classList.remove('roll'); void c.offsetWidth; c.classList.add('roll'); } } } }
function tokAnim(root){ if(!root) return;
  root.querySelectorAll('[data-tok]').forEach(el=>{
    const k=el.dataset.tk||'', to=Number(el.dataset.tok)||0, had=TOK_SEEN.has(k), from=had?TOK_SEEN.get(k):0;
    if(el._tokTo===to&&el._sp) return; el._tokTo=to; TOK_SEEN.set(k,to);
    if(from===to||tokRM()){ el._sp=null; tokPaint(el,fmtTok(to)); return; }
    const td=Number(el.dataset.td)||0; delete el.dataset.td;   /* 0.7.9: optional start delay (cards stagger) */
    const t0=performance.now()+td, ms=had?900:1100, ease=x=>1-Math.pow(1-x,3); let last=-1;
    if(td) tokPaint(el,fmtTok(from));
    const step=t=>{ if(el._tokTo!==to) return; if(t<t0){ requestAnimationFrame(step); return; } const x=Math.min(1,(t-t0)/ms), now=Math.floor((t-t0)/45);
      if(now!==last||x>=1){ last=now; tokPaint(el,fmtTok(from+(to-from)*ease(x))); }
      if(x<1) requestAnimationFrame(step);
      else { el.classList.remove('land'); void el.offsetWidth; el.classList.add('land'); } };
    requestAnimationFrame(step);
  }); }
/* 0.7.14: which AI a window runs, so a Claude chat and a GPT chat are easy to tell apart.
   Claude: the model of the chat's last reply (ctx.model, e.g. "claude-opus-5-5" → "Opus 5.5"). Else engine gpt / gemini. */
function modelOf(w){ if(!w) return null;
  const m=String(w.ctx&&w.ctx.model||'').toLowerCase().replace(/\[.*$/,''), e=String(w.engine||'');
  if(m){ let r=m.match(/^claude-([a-z]+)-(\d+)(?:-(\d{1,2}))?(?:-\d{8})?$/); if(r) return {brand:'claude',text:r[1][0].toUpperCase()+r[1].slice(1)+' '+r[2]+(r[3]?'.'+r[3]:'')};
    r=m.match(/^claude-(\d+)(?:-(\d))?-([a-z]+)/); if(r) return {brand:'claude',text:r[3][0].toUpperCase()+r[3].slice(1)+' '+r[1]+(r[2]?'.'+r[2]:'')};
    if(/gpt|^o\d/.test(m)) return {brand:'gpt',text:m.toUpperCase().replace(/^GPT-/,'GPT ')};
    return {brand:/gemini/.test(m)?'gemini':'claude',text:m.slice(0,24)}; }
  if(e==='gpt') return {brand:'gpt',text:'GPT'};
  if(e==='gemini') return {brand:'gemini',text:'Gemini'};
  if(e==='claude'||w.chat) return {brand:'claude',text:'Claude'};
  return null; }
