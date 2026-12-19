/* 0.5.2 icon picker: a search box + any emoji by name ("music", "house", "money"…) + None.
   Value format (same as Swift / sw1tcher.db): "emoji:<emoji>" | "sticker:<id>" | null.
   Tabs: Emoji, and Stickers (hidden until ui/stickers/stickers.js lists some).
   Needs shared.js (esc) and emoji-data.js (SW1_EMOJI). Used by card.html and cards.html. */
'use strict';
/* the first screen (empty search): common topics first */
const IPK_TOP=['🎵','🎧','🎛️','💿','🏠','💰','💵','🧾','💻','🧑‍💻','🤖','🛠️','🔧','⚙️','🧪','🚀','🔥','⭐','✅','❗','❓','💬','📝','📅',
  '📦','🛒','📷','🎨','🖌️','🧊','🌲','⛺','🚗','🚐','🍳','❤️','🐶','🎮','📈','🗂️','🔒','🌐','📡','💡','🎬','✂️','🧠','🌙'];
function ipkTokens(s){ return String(s||'').toLowerCase().split(/[^a-z0-9]+/).filter(Boolean); }
/* every typed word must start a word of the name or a keyword; name hits rank first, then shorter names */
function ipkSearch(q,list){ const words=ipkTokens(q); if(!words.length) return null; const out=[];
  for(const r of list){ const nm=ipkTokens(r[1]), all=nm.concat(ipkTokens(r[2])); let ok=true, inName=0;
    for(const w of words){ if(nm.some(t=>t.startsWith(w))) inName++; else if(!all.some(t=>t.startsWith(w))){ ok=false; break; } }
    if(ok) out.push([inName===words.length?0:1, nm[0]===words[0]?0:1, r[1].length, r]); }
  out.sort((a,b)=>a[0]-b[0]||a[1]-b[1]||a[2]-b[2]); return out.map(x=>x[3]); }
const IPK_MAX=320;
let IPK_TOPROWS=null;   /* built once: the first-screen emoji rows (variation selectors ignored when matching) */
function ipkTop(){ if(IPK_TOPROWS) return IPK_TOPROWS; const by=new Map(SW1_EMOJI.map(r=>[r[0].replace(/️/g,''),r]));
  return IPK_TOPROWS=IPK_TOP.map(e=>by.get(e.replace(/️/g,''))).filter(Boolean); }
const IPK_STICKERS=()=>typeof SW1_STICKERS!=='undefined'&&Array.isArray(SW1_STICKERS)?SW1_STICKERS.filter(s=>s&&/^[a-z0-9-]{1,40}$/.test(s.id)):[];
/* opts: {value, onPick(value|null), onClose()} → {el, focus(), destroy()} */
function iconPicker(host,opts){
  const el=document.createElement('div'); el.className='ipk'; el.setAttribute('role','dialog'); el.setAttribute('aria-label','Pick an icon');
  const stk=IPK_STICKERS();
  el.innerHTML='<div class="ipk-top"><div class="ipk-tabs" role="tablist"><button type="button" role="tab" data-t="emoji" aria-selected="true">Emoji</button>'+
    '<button type="button" role="tab" data-t="stickers" aria-selected="false"'+(stk.length?'':' hidden')+'>Stickers</button></div>'+
    '<button type="button" class="ipk-none" data-none="1">None</button></div>'+
    '<input class="ipk-q" type="text" spellcheck="false" autocomplete="off" aria-label="find an emoji by name" placeholder="find: music, house, money…">'+
    '<div class="ipk-grid" role="listbox" aria-label="icons"></div><div class="ipk-foot" aria-live="polite"></div>';
  host.appendChild(el);
  const Q_=el.querySelector('.ipk-q'), G=el.querySelector('.ipk-grid'), F=el.querySelector('.ipk-foot');
  let tab='emoji', items=[], sel=0, done=false;
  const cur=opts.value||null;
  function list(){ const q=Q_.value.trim();
    if(tab==='stickers'){ const w=ipkTokens(q); return stk.filter(s=>!w.length||w.every(x=>ipkTokens((s.label||'')+' '+(s.tags||'')).some(t=>t.startsWith(x)))).map(s=>({v:'sticker:'+s.id,label:s.label||s.id,src:s.src||('stickers/'+s.id+'.png')})); }
    const hit=ipkSearch(q,SW1_EMOJI);
    if(hit) return hit.slice(0,IPK_MAX).map(r=>({v:'emoji:'+r[0],e:r[0],label:r[1]}));
    const top=ipkTop();
    const seen=new Set(top.map(r=>r[0]));
    return top.concat(SW1_EMOJI.filter(r=>!seen.has(r[0]))).slice(0,IPK_MAX).map(r=>({v:'emoji:'+r[0],e:r[0],label:r[1]})); }
  function foot(){ const it=items[sel]; F.textContent=it?it.label+'  ·  ↵ pick · esc close':(tab==='stickers'?'No stickers match.':'No emoji match. Try another word.'); }
  function draw(){ items=list(); sel=Math.max(0,Math.min(sel,items.length-1));
    G.innerHTML=items.map((it,i)=>'<button type="button" class="ipk-c'+(i===sel?' sel':'')+(it.v===cur?' cur':'')+'" role="option" aria-selected="'+(i===sel)+'" data-i="'+i+'" title="'+esc(it.label)+'" aria-label="'+esc(it.label)+'">'+
      (it.e?esc(it.e):'<img alt="" src="'+esc(it.src)+'">')+'</button>').join('');
    foot(); }
  function move(d){ if(!items.length) return; const cols=Math.max(1,Math.round(G.clientWidth/(G.firstChild?G.firstChild.offsetWidth+4:44)));
    const n=d==='l'?sel-1:d==='r'?sel+1:d==='u'?sel-cols:sel+cols; if(n<0||n>=items.length) return;
    const a=G.children[sel], b=G.children[n]; if(a){ a.classList.remove('sel'); a.setAttribute('aria-selected','false'); }
    sel=n; if(b){ b.classList.add('sel'); b.setAttribute('aria-selected','true'); b.scrollIntoView({block:'nearest'}); } foot(); }
  function pick(v){ if(done) return; done=true; opts.onPick(v); }
  function close(){ if(done) return; done=true; opts.onClose&&opts.onClose(); }
  Q_.addEventListener('input',()=>{ sel=0; draw(); G.scrollTop=0; });
  el.addEventListener('keydown',ev=>{ ev.stopPropagation(); if(ev.isComposing||ev.keyCode===229) return;
    if(ev.key==='Escape'){ ev.preventDefault(); close(); }
    else if(ev.key==='Enter'){ ev.preventDefault(); if(items[sel]) pick(items[sel].v); }
    else if(ev.key==='ArrowDown'){ ev.preventDefault(); move('d'); } else if(ev.key==='ArrowUp'){ ev.preventDefault(); move('u'); }
    else if((ev.key==='ArrowRight'||ev.key==='ArrowLeft')&&(ev.target!==Q_||Q_.value==='')){ ev.preventDefault(); move(ev.key==='ArrowRight'?'r':'l'); } });
  el.addEventListener('mousedown',ev=>ev.stopPropagation());   /* never a click-outside close from inside the picker */
  el.addEventListener('click',ev=>{ ev.stopPropagation();
    const c=ev.target.closest('.ipk-c'); if(c){ pick(items[+c.dataset.i].v); return; }
    if(ev.target.closest('[data-none]')){ pick(null); return; }
    const t=ev.target.closest('[role=tab]'); if(t&&!t.hidden&&t.dataset.t!==tab){ tab=t.dataset.t; el.querySelectorAll('[role=tab]').forEach(b=>b.setAttribute('aria-selected',String(b===t))); sel=0; draw(); Q_.focus(); } });
  el.addEventListener('mousemove',ev=>{ const c=ev.target.closest('.ipk-c'); if(c&&+c.dataset.i!==sel){ const a=G.children[sel]; if(a){ a.classList.remove('sel'); a.setAttribute('aria-selected','false'); }
    sel=+c.dataset.i; c.classList.add('sel'); c.setAttribute('aria-selected','true'); foot(); } });
  draw();
  return {el, focus(){ Q_.focus(); }, destroy(){ done=true; el.remove(); }};
}
