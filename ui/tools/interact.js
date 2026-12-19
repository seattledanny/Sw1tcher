// node tools/interact.js -> drives each V15 page in demo mode and checks the actions it posts (console "[sw1 ->]")
const {serve,launch,SIZE}=require('./common');
(async()=>{ const {server,base}=await serve(); const br=await launch(); let ok=0, bad=0;
  const open=async(pg,qs='')=>{ const [W,H]=SIZE[pg]; const p=await br.newPage({viewport:{width:W,height:pg==='bar'||pg==='cards'||pg==='title'?H:800}}); const log=[];
    p.on('console',m=>{ const t=m.text(); if(t.startsWith('[sw1 ->] ')) log.push(JSON.parse(t.slice(9))); if(m.type()==='error') log.push({error:t}); });
    p.on('pageerror',e=>log.push({error:e.message})); await p.goto(base+pg+'.html?demo=1&'+qs); await p.waitForTimeout(200); log.length=0; return {p,log}; };
  const expect=(name,log,pred)=>{ const hit=log.find(pred); if(hit&&!log.some(x=>x.error)){ ok++; console.log('ok  ',name,JSON.stringify(hit).slice(0,220)); } else { bad++; console.log('FAIL',name,JSON.stringify(log).slice(0,600)); } log.length=0; };
  const check=(name,v,pred)=>expect(name,[{v}],x=>pred(x.v));
  const txt=(p,sel)=>p.evaluate(s=>{ const e=document.querySelector(s); return e?e.textContent.replace(/\s+/g,' ').trim():null; },sel);
  const vis=(p,sel)=>p.evaluate(s=>{ const e=document.querySelector(s); return !!e&&!e.closest('.hidden')&&e.getBoundingClientRect().width>0; },sel);

  // ---------- THIN BAR ----------
  { const {p,log}=await open('bar');
    check('bar: 44 px tall (Bar Lab), no window blocks',await p.evaluate(()=>({h:document.getElementById('bar').offsetHeight,blk:document.querySelectorAll('.blk,.wins,#pinz').length})),x=>x.h===44&&x.blk===0);
    await p.click('#logo'); expect('bar: sw1 = sw1 menu with x',log,x=>x.a==='sw1'&&x.x>=0);
    await p.click('#srch'); expect('bar: Search = openSearch',log,x=>x.a==='openSearch');
    await p.click('#cards'); expect('bar: Cards = cards (no filter)',log,x=>x.a==='cards'&&x.filter===null);
    await p.click('#needs'); expect('bar: needs = cards filter needs',log,x=>x.a==='cards'&&x.filter==='needs');
    check('bar: "2 need you" + aria',{t:await txt(p,'#needs'),l:await p.getAttribute('#needs','aria-label')},x=>x.t==='2 need you'&&/2 need you/.test(x.l));
    await p.click('#split'); expect('bar: Split = split toggle',log,x=>x.a==='split');
    await p.waitForTimeout(50); check('bar: split on look after toggle',await p.evaluate(()=>document.getElementById('split').classList.contains('on')),x=>x===true);
    const c=await p.evaluate(()=>{ const r=document.getElementById('srch').getBoundingClientRect(); return {w:Math.round(r.width),mid:Math.round(r.left+r.width/2),vw:innerWidth}; });
    check('bar: Search wide (Bar Lab: 300-760 px, left of the tabs)',c,x=>x.w>=300&&x.w<=760&&x.mid<x.vw/2);
    const b=await p.locator('#cards').boundingBox(); await p.evaluate(([x,y])=>window.sw1Ptr(x,y),[b.x+5,b.y+5]);
    check('bar: sw1Ptr = hover look',await p.evaluate(()=>document.getElementById('cards').classList.contains('fh')),x=>x===true);
    await p.evaluate(()=>window.sw1Ptr(null)); check('bar: sw1Ptr(null) clears',await p.evaluate(()=>document.querySelectorAll('.fh').length),x=>x===0);
    await p.close(); }
  { const {p}=await open('bar','need=0'); check('bar: 0 need you = hidden',await vis(p,'#needs'),x=>x===false); await p.close(); }
  { const {p}=await open('bar','need=1'); check('bar: "1 needs you"',await txt(p,'#needs'),x=>x==='1 needs you'); await p.close(); }
  { const {p}=await open('bar','last=gradient&hit=2&of=10'); check('bar: after search "gradient · hit 2 of 10"',{t:await txt(p,'#stx'),b:await txt(p,'#stx .last')},x=>x.t==='gradient · hit 2 of 10'&&x.b==='gradient');
    await p.evaluate(()=>{ const s=JSON.parse(JSON.stringify(DS)); s.searchLast={q:'old',n:1,of:3,at:Date.now()-31000}; s.now=Date.now(); window.sw1.update(s); });
    check('bar: searchLast older than 30 s = plain label',await txt(p,'#stx'),x=>x==='search open windows · closed chats · tab to switch'); await p.close(); }
  { const {p}=await open('bar','toast=On%20Desktop%202'); await p.waitForTimeout(100); check('bar: toast shows',await p.evaluate(()=>document.getElementById('btoast').classList.contains('show')),x=>x===true); await p.close(); }

  // ---------- TITLE ----------
  { const {p}=await open('title','id=api&step=2&dir=1');
    check('title: step tag + 3 px line',{t:await txt(p,'#tag'),s:await p.evaluate(()=>document.getElementById('tbar').classList.contains('stepping')),bs:await p.evaluate(()=>getComputedStyle(document.getElementById('tbar')).boxShadow)},
      x=>/⌥ →\s*2 of 17\s*· order frozen · let go of ⌥ = stay here/.test(x.t)&&x.s&&/inset/.test(x.bs));
    check('title: name not under the tag',await p.evaluate(()=>{ const t=document.getElementById('tag').getBoundingClientRect(), n=document.getElementById('tn').getBoundingClientRect(); return n.right<=t.left; }),x=>x===true);
    await p.evaluate(()=>{ const s=JSON.parse(JSON.stringify(DS)); s.step=null; window.sw1.update(s); });
    check('title: let go of ⌥ = tag + line gone',{v:await vis(p,'#tag'),s:await p.evaluate(()=>document.getElementById('tbar').classList.contains('stepping'))},x=>!x.v&&!x.s);
    await p.close(); }
  { const {p}=await open('title','id=shader&step=17&dir=-1'); check('title: ⌥ ← wraps "17 of 17"',await txt(p,'#tag'),x=>/⌥ ←\s*17 of 17/.test(x)); await p.close(); }
  { const {p}=await open('title','id=budget&step=3&arm=1'); check('title: ⌥Q armed wins over step (red edge)',{t:await txt(p,'#tag'),arm:await p.evaluate(()=>document.getElementById('tag').classList.contains('arm')),s:await p.evaluate(()=>document.getElementById('tbar').classList.contains('stepping'))},x=>/^⌥Q again/.test(x.t)&&x.arm&&!x.s); await p.close(); }
  { const {p}=await open('title','id=none'); check('title: no window',await txt(p,'#tn'),x=>x==='No Ghostty window yet'); await p.close(); }
  { const {p}=await open('title','id=api'); await p.waitForTimeout(150); check('title: tint transition 120 ms (rm off)',await p.evaluate(()=>{ document.body.classList.remove('rm'); return getComputedStyle(document.getElementById('tbar')).transitionDuration; }),x=>/0\.12s/.test(x)); await p.close(); }

  // ---------- SEARCH (jump.html) ----------
  { const {p,log}=await open('jump');
    check('search: empty = needs you first, then hot',{h:await txt(p,'.lh'),first:await p.getAttribute('.orow >> nth=0','data-id'),sel:await p.getAttribute('.orow.sel','data-id'),cnt:await txt(p,'#cnt')},
      x=>x.h==='Needs you · 2'&&x.first==='login'&&x.sel==='login'&&x.cnt==='17 open windows');
    await p.keyboard.press('Enter'); expect('search: Enter on open = top needs-you window',log,x=>x.a==='jump'&&x.id==='login');
    await p.keyboard.press('ArrowDown'); await p.keyboard.press('Enter'); expect('search: ↓ ↵ = 2nd row',log,x=>x.a==='jump'&&x.id==='game');
    await p.keyboard.press('Alt+Digit3'); expect('search: ⌥3 = 3rd row of this list',log,x=>x.a==='jump'&&x.id==='blog');
    await p.click('.orow >> nth=4',{button:'right'}); expect('search: right-click row = card with x,y',log,x=>x.a==='card'&&x.x>0&&x.y>0);
    await p.close(); }
  { const {p,log}=await open('jump');   /* fresh page: the jumps above re-sorted the demo order */
    await p.keyboard.type('build'); await p.waitForTimeout(120);
    const s1=log.filter(x=>x.a==='search'); check('search: typing sends search {q,seq}',s1[s1.length-1]||{},x=>x.q==='build'&&x.seq===5); log.length=0;
    const v=await p.evaluate(()=>({rows:document.querySelectorAll('.hrow').length,cnt:document.getElementById('cnt').textContent,more:[...document.querySelectorAll('.more')].map(m=>m.textContent),
      mk:document.querySelector('.hrow .mk')&&document.querySelector('.hrow .mk').textContent,rail:document.querySelectorAll('.hrow .rail').length,cont:document.querySelectorAll('.hrow.cont').length,
      name:[...document.querySelectorAll('.hrow .src')].some(s=>s.textContent==='window name'),chat:[...document.querySelectorAll('.hrow .src')].some(s=>s.textContent==='chat history'),
      trim:[...document.querySelectorAll('.hrow .ln')].some(l=>l.textContent.startsWith('…'))}));
    check('search: hits grouped, 3 per window, +N more, rail, marks, window name, chat history, trimmed front',v,x=>/^\d+ hits in \d+ windows$/.test(x.cnt)&&x.more.length>=1&&/^\+\d+ more in api server: release build/.test(x.more[0])&&x.mk&&x.mk.toLowerCase()==='build'&&x.rail>0&&x.cont>0&&x.name&&x.chat&&x.trim);
    const before=await p.locator('.hrow').count(); await p.keyboard.press('ArrowDown'); await p.keyboard.press('ArrowRight'); await p.waitForTimeout(30);
    check('search: → expands that window',{a:before,b:await p.locator('.hrow').count(),m:await p.evaluate(()=>[...document.querySelectorAll('.more')].some(m=>/api server/.test(m.textContent)))},x=>x.b>x.a&&!x.m);
    await p.keyboard.press('ArrowDown'); await p.keyboard.press('Enter');
    expect('search: Enter on a hit = searchJump {id,k,t,line,pane,q,n,of,hist}',log,x=>x.a==='searchJump'&&x.id==='api'&&x.q==='build'&&x.n===3&&x.of>3&&x.line>0&&x.hist===9880&&x.pane&&x.t&&x.k==='line');
    await p.click('.hrow >> nth=0'); expect('search: click hit = searchJump',log,x=>x.a==='searchJump'&&x.n===1);
    await p.click('.more >> nth=0'); await p.waitForTimeout(30); check('search: click "+N more" expands',await p.locator('.more').count(),x=>x===0);
    await p.click('.hrow >> nth=2',{button:'right'}); expect('search: right-click hit = card',log,x=>x.a==='card'&&x.x>0);
    const n0=await p.locator('.hrow').count(); await p.evaluate(()=>window.sw1.results({seq:1,q:'b',total:0,windows:0,hits:[]}));
    check('search: older seq ignored',await p.locator('.hrow').count(),x=>x===n0);
    await p.fill('#q','kubectl'); await p.waitForTimeout(250);
    check('search: no hits screen',await txt(p,'.nohit'),x=>/^No match for “kubectl”/.test(x)&&/Searched all 17 open windows/.test(x)&&/Closed chats and Chrome are not searched/.test(x));
    await p.fill('#q',''); await p.waitForTimeout(50); check('search: cleared = switcher again',await txt(p,'.lh'),x=>x==='Needs you · 2');
    await p.keyboard.press('Escape'); expect('search: Esc = dismiss',log,x=>x.a==='dismiss'); await p.close(); }
  { const {p,log}=await open('jump','q=build&sel=5'); await p.waitForTimeout(100);
    check('search: reopen with sel = that hit selected (again)',await p.evaluate(()=>{ const s=document.querySelector('.hrow.sel'); return s?+s.dataset.i:-1; }),x=>x===4);
    await p.keyboard.press('Enter'); expect('search: again → Enter = hit 5',log,x=>x.a==='searchJump'&&x.n===5); await p.close(); }
  { const {p}=await open('jump','q=api'); await p.waitForTimeout(100);
    check('search: window name is a hit (typing "api" still switches)',await p.evaluate(()=>[...document.querySelectorAll('.hrow')].some(r=>r.querySelector('.src')&&r.querySelector('.src').textContent==='window name'&&/api/.test(r.querySelector('.wn b .mk').textContent))),x=>x===true);
    await p.close(); }
  { const {p}=await open('jump'); await p.evaluate(()=>{ const s=JSON.parse(JSON.stringify(DS)); s.entries[0].title='<img src=x onerror="window.__x=1">'; s.lines.blog=['<b onmouseover=1>"q"</b>']; window.sw1.update(s); });
    await p.keyboard.type('img'); await p.waitForTimeout(300);
    await p.evaluate(()=>window.sw1.results({seq:99,q:'img',total:1,windows:1,hits:[{id:'blog',k:'line',t:'<img src=x onerror="window.__x=2"> img',ms:1,ml:3,line:4,of:9,pane:'%1',at:null}]}));
    await p.waitForTimeout(80);
    check('search: html in titles/lines = text, nothing runs',await p.evaluate(()=>({x:window.__x,img:document.querySelectorAll('#list img,#list b[onmouseover]').length,t:document.querySelector('.hrow .ln').textContent})),x=>x.x===undefined&&x.img===0&&x.t.includes('<img'));
    await p.close(); }

  // ---------- CARD ----------
  { const {p,log}=await open('card');
    for(const [k,a] of [['left','left'],['right','right'],['pin','pin'],['shrink','shrink']]){ await p.click('[data-a="'+k+'"]'); expect('card: '+k,log,x=>x.a===a); }
    await p.click('[data-a="close"]'); const first=log.some(x=>x.a==='close'); await p.click('[data-a="close"]'); expect('card: close needs 2 clicks',log,x=>x.a==='close'&&!first);
    await p.click('[data-a="rename"]'); await p.waitForTimeout(150); await p.keyboard.press('Meta+a'); await p.keyboard.type('blog main'); await p.keyboard.press('Enter'); await p.waitForTimeout(50);
    expect('card: rename',log,x=>x.a==='rename'&&x.value==='blog main');
    check('card: no chat hit block without chatHit',await vis(p,'#chit'),x=>x===false);
    await p.keyboard.press('Escape'); expect('card: esc',log,x=>x.a==='dismiss'); await p.close(); }
  { const {p}=await open('card','chat=1'); check('card: chat hit = note + 2 before + marked line + 2 after',await p.evaluate(()=>({n:document.querySelector('.chit .cn').textContent,l:document.querySelectorAll('.chit .cl').length,mk:document.querySelector('.chit .hl .mk').textContent})),
      x=>x.n==='older than the scrollback · from the chat history'&&x.l===5&&x.mk==='build'); await p.close(); }

  // ---------- CARDS ----------
  // 0.5.3: "no tmux" tag only on plain windows, Cards + list rows, row height unchanged
  { const {p}=await open('cards','plain=login&feat=remote');
    const v=await p.evaluate(()=>{ const t=[...document.querySelectorAll('.notm')]; const r=t[0]&&t[0].getBoundingClientRect(), m=document.querySelector('.cd[data-id="game"] .mtag').getBoundingClientRect();
      return {n:t.length,on:t[0]&&t[0].closest('.cd').dataset.id,txt:t[0]&&t[0].textContent,h:r&&Math.round(r.height),mh:Math.round(m.height),fs:t[0]&&getComputedStyle(t[0]).fontSize,lbl:document.querySelector('.cd[data-id="login"]').getAttribute('aria-label')}; });
    check('cards: no tmux tag on the plain chat only, same height as the Mac tag, 14 px, said',v,x=>x.n===1&&x.on==='login'&&x.txt==='no tmux'&&x.h===x.mh&&x.fs==='14px'&&/no tmux/.test(x.lbl)); await p.close(); }
  { const {p}=await open('cards'); check('cards: no tag when everything is tmux',await p.locator('.notm').count(),x=>x===0); await p.close(); }
  { const {p}=await open('jump','plain=login'); const v=await p.evaluate(()=>[...document.querySelectorAll('.notm')].map(t=>t.closest('[data-id]').dataset.id));
    check('list: no tmux tag on the plain window row only',v,x=>x.length===1&&x[0]==='login'); await p.close(); }
  { const {p,log}=await open('cards');
    const v=await p.evaluate(()=>({n:document.querySelectorAll('.cd').length,hd:document.getElementById('hd').textContent,ids:[...document.querySelectorAll('.cd')].map(c=>c.dataset.id),
      cols:getComputedStyle(document.getElementById('grid')).gridTemplateColumns.split(' ').length,body:document.querySelector('.cd .body').children.length,plain:[...document.querySelectorAll('.cd')].some(c=>['web','cli','led','grep','shader'].includes(c.dataset.id))}));
    check('cards: chats only, needs → working → done, 4 columns at 1312, 3 lines',v,x=>x.n===12&&x.hd==='Active chats · 12'&&x.ids[0]==='login'&&x.ids[1]==='game'&&x.ids[2]==='blog'&&x.cols===4&&x.body===3&&!x.plain);
    check('cards: idle card hides the age (pill says done X ago)',await p.evaluate(()=>{ const c=document.querySelector('.cd[data-id="budget"]'); return {age:!!c.querySelector('.agep'),pill:c.querySelector('.tpill').textContent}; }),x=>!x.age&&/^done .* ago$/.test(x.pill));
    await p.click('[data-f="needs"]'); await p.waitForTimeout(30); check('cards: Needs you filter',await p.locator('.cd').count(),x=>x===2);
    await p.click('[data-f="working"]'); await p.waitForTimeout(30); check('cards: Working filter',await p.locator('.cd').count(),x=>x===3);
    await p.click('[data-f="all"]'); await p.click('[data-m="local"]'); await p.waitForTimeout(30); check('cards: this-Mac filter (demo chats are all on the remote)',await txt(p,'#grid'),x=>x==='No open Claude chats.');
    await p.click('[data-m="both"]'); await p.waitForTimeout(30);
    await p.click('.cd >> nth=2'); expect('cards: click = jump',log,x=>x.a==='jump'&&x.id==='blog');
    await p.waitForTimeout(50); await p.click('.cd >> nth=3',{button:'right'}); expect('cards: right-click = card with x,y',log,x=>x.a==='card'&&x.x>0&&x.y>0);
    await p.keyboard.press('Escape'); expect('cards: Esc = dismiss',log,x=>x.a==='dismiss'); await p.close(); }
  { const {p}=await open('cards','filter=needs'); check('cards: opened from "2 need you" = needs filter',{n:await p.locator('.cd').count(),on:await p.getAttribute('#fst button.on','data-f')},x=>x.n===2&&x.on==='needs'); await p.close(); }

  // ---------- MENU (unused in V15, kept) ----------
  { const {p,log}=await open('menu');
    await p.keyboard.press('ArrowDown'); await p.keyboard.press('ArrowDown'); await p.keyboard.press('Enter'); expect('menu: down down enter = 2nd item (card)',log,x=>x.a==='card');
    await p.keyboard.press('Escape'); expect('menu: esc',log,x=>x.a==='dismiss'); await p.close(); }
  // ---------- 0.5.2 RENAME + ICON ----------
  { const {p,log}=await open('card','icons=1&id=budget');
    await p.dblclick('#t1 .tx'); check('card: double-click name = rename input (prefilled)',await p.evaluate(()=>{ const i=document.querySelector('#t1 input'); return i&&i.value; }),x=>x==='budget sheet');
    check('card: hint says empty = automatic',await txt(p,'#rnh'),x=>/empty = automatic name/.test(x||''));
    await p.fill('#t1 input','Money stuff'); await p.keyboard.press('Enter'); expect('card: Enter saves the name',log,x=>x.a==='rename'&&x.id==='budget'&&x.value==='Money stuff');
    check('card: new name shows',await txt(p,'#t1 .tx'),x=>x==='Money stuff');
    await p.dblclick('#t1 .tx'); await p.keyboard.press('Escape'); await p.waitForTimeout(50);
    check('card: Esc cancels (nothing sent, card stays)',log.filter(x=>x.a==='rename'||x.a==='dismiss').length,x=>x===0);
    await p.dblclick('#t1 .tx'); await p.fill('#t1 input',''); await p.keyboard.press('Enter'); expect('card: empty = back to automatic',log,x=>x.a==='rename'&&x.value==='');
    check('card: automatic name back',await txt(p,'#t1 .tx'),x=>x==='budget sheet');
    await p.click('#ico .icospot'); check('card: icon spot opens the picker',await vis(p,'.ipk'),x=>x===true);
    check('card: Stickers tab hidden (no assets yet)',await p.evaluate(()=>document.querySelector('[data-t=stickers]').hidden),x=>x===true);
    await p.keyboard.type('money'); check('card: "money" finds 💰',await p.evaluate(()=>[...document.querySelectorAll('.ipk-c')].map(b=>b.textContent).join('')),x=>x.includes('💰'));
    await p.keyboard.press('Enter'); expect('card: Enter picks the first emoji',log,x=>x.a==='icon'&&x.id==='budget'&&/^emoji:/.test(x.value));
    check('card: picker closed, icon shown',{pk:await vis(p,'.ipk'),ico:await p.evaluate(()=>!!document.querySelector('#ico .ico'))},x=>!x.pk&&x.ico);
    await p.click('.abtn[data-a=icon]'); await p.keyboard.type('music'); check('card: "music" first hit = musical note',await p.evaluate(()=>document.querySelector('.ipk-c').getAttribute('aria-label')),x=>/music/.test(x||''));
    await p.click('.ipk-none'); expect('card: None clears the icon',log,x=>x.a==='icon'&&x.value===null);
    await p.click('.abtn[data-a=icon]'); await p.keyboard.press('Escape'); await p.waitForTimeout(30);
    check('card: Esc in the picker closes only the picker',{pk:await vis(p,'.ipk'),d:log.some(x=>x.a==='dismiss')},x=>!x.pk&&!x.d);
    await p.click('.abtn[data-a=rename]'); check('card: Rename… opens the input',await vis(p,'#t1 input'),x=>x===true);
    check('card: actions say Rename… and Icon…',await p.evaluate(()=>[...document.querySelectorAll('.abtn span')].map(s=>s.textContent).join('|')),x=>/Rename…/.test(x)&&/Icon…/.test(x));
    await p.close(); }
  { const {p}=await open('card','icons=1&id=playlist&pick=1');
    check('card: arg.icon opens with the picker, current icon marked',await p.evaluate(()=>!!document.querySelector('.ipk')),x=>x===true);
    await p.keyboard.type('music'); check('card: current 🎵 marked',await p.evaluate(()=>!!document.querySelector('.ipk-c.cur')),x=>x===true);
    check('card: emoji ≥ 18 px (picker + spot)',await p.evaluate(()=>Math.min(...[...document.querySelectorAll('.ipk-c,.ico')].map(e=>parseFloat(getComputedStyle(e).fontSize)))),x=>x>=18);
    await p.close(); }
  { const {p,log}=await open('title','id=playlist&icons=1');
    check('title: icon left of the name',await p.evaluate(()=>document.querySelector('#ico .ico').textContent),x=>x==='🎵');
    await p.dblclick('#tn'); expect('title: double-click = titleEdit on (keyboard)',log,x=>x.a==='titleEdit'&&x.on===true);
    await p.waitForTimeout(200); await p.keyboard.press('Meta+A'); await p.keyboard.type('Wedding music'); await p.keyboard.press('Enter');
    expect('title: Enter = rename',log,x=>x.a==='rename'&&x.id==='playlist'&&x.value==='Wedding music');
    check('title: new name shows',await txt(p,'#tn'),x=>x==='Wedding music');
    await p.dblclick('#tn'); await p.waitForTimeout(250); log.length=0; await p.keyboard.press('Escape'); await p.waitForTimeout(50);   /* 0.6.0: 250 ms (was 100: flaked ~1 in 5 runs, also on 0.5.4) */ expect('title: Esc = titleEdit off, no rename',log,x=>x.a==='titleEdit'&&x.on===false);
    await p.click('#ico .icospot'); expect('title: icon spot = card with the picker',log,x=>x.a==='card'&&x.id==='playlist'&&x.icon===true&&x.x>=0&&x.y>0);
    await p.click('#tn',{button:'right'}); expect('title: right-click = card',log,x=>x.a==='card'&&x.id==='playlist'&&!x.icon);
    check('title: icon ≥ 18 px',await p.evaluate(()=>parseFloat(getComputedStyle(document.querySelector('#ico .ico')).fontSize)),x=>x>=18);
    await p.close(); }
  { const {p,log}=await open('cards','icons=1');
    await p.dblclick('.cd:nth-child(2) .nmx'); await p.waitForTimeout(350);
    check('cards: double-click name = input, no jump',{i:await vis(p,'.cin'),j:log.some(x=>x.a==='jump')},x=>x.i&&!x.j);
    await p.fill('.cin','game art'); await p.keyboard.press('Enter'); expect('cards: Enter = rename',log,x=>x.a==='rename'&&x.value==='game art');
    await p.click('.cd:nth-child(3) .nmx'); await p.waitForTimeout(800); expect('cards: single click on the name still jumps',log,x=>x.a==='jump');
    await p.click('.cd:nth-child(3) .icospot'); await p.waitForTimeout(50);
    check('cards: icon spot = picker, no jump',{pk:await vis(p,'#pop .ipk'),j:log.some(x=>x.a==='jump')},x=>x.pk&&!x.j);
    await p.keyboard.type('house'); await p.keyboard.press('Enter'); expect('cards: pick = icon',log,x=>x.a==='icon'&&/^emoji:/.test(x.value));
    await p.click('.cd:nth-child(4) .l2'); expect('cards: plain click still jumps',log,x=>x.a==='jump');
    await p.close(); }
  { const {p}=await open('jump','icons=1');
    check('search: rows show the icon (≥ 18 px)',await p.evaluate(()=>{ const i=[...document.querySelectorAll('.orow .ico')]; return {n:i.length,min:Math.min(...i.map(e=>parseFloat(getComputedStyle(e).fontSize)))}; }),x=>x.n>=6&&x.min>=18);
    await p.close(); }
  // ---------- 0.5.4 CLOSED TAB (jump.html) ----------
  { const {p,log}=await open('jump');
    check('closed: tabs Open (on) | Closed',{o:await p.evaluate(()=>document.getElementById('tOpen').classList.contains('on')),t:await txt(p,'.tabs')},x=>x.o&&/Open/.test(x.t)&&/Closed/.test(x.t));
    await p.keyboard.press('Tab'); expect('closed: Tab = closedTab on',log,x=>x.a==='closedTab'&&x.on===true);
    await p.waitForTimeout(150);
    check('closed: empty query = all 5, newest closed first',await p.evaluate(()=>[...document.querySelectorAll('.crow b')].map(b=>b.textContent)),x=>x.length===5&&x[0]==='audio-loop'&&x[4].startsWith('Raspberry'));
    check('closed: row shows Mac, path, closed age',await txt(p,'.crow'),x=>/~\/code\/audio-loop/.test(x)&&/closed 42 min/.test(x));
    check('closed: count on the tab + placeholder',{n:await txt(p,'#tcn'),ph:await p.getAttribute('#q','placeholder')},x=>x.n==='5'&&/closed chats/.test(x.ph));
    await p.keyboard.press('ArrowDown'); await p.keyboard.press('Enter'); expect('closed: ↓ ↵ = reopen 2nd (remote)',log,x=>x.a==='reopen'&&x.cid.startsWith('remote:')&&x.t==='');
    await p.keyboard.type('gradient'); await p.waitForTimeout(150);
    check('closed: query = only matching chats, line marked',await p.evaluate(()=>({n:document.querySelectorAll('.crow').length,mk:[...document.querySelectorAll('.crow .mk')].map(m=>m.textContent.toLowerCase())})),x=>x.n===2&&x.mk.every(m=>m==='gradient'));
    await p.keyboard.press('Enter'); expect('closed: ↵ on a hit = reopen with the line + query',log,x=>x.a==='reopen'&&/gradient/.test(x.t)&&x.q==='gradient');
    await p.click('#tOpen'); expect('closed: click Open = closedTab off',log,x=>x.a==='closedTab'&&x.on===false);
    await p.waitForTimeout(200); check('closed: Open tab back to hits for the same query',await p.evaluate(()=>({h:document.querySelectorAll('.hrow').length,c:document.querySelectorAll('.crow').length})),x=>x.h>0&&x.c===0);
    await p.click('#tClosed'); expect('closed: click Closed = search closed',log,x=>x.a==='closedSearch'&&x.q==='gradient');
    await p.click('.crow >> nth=1'); expect('closed: click row = reopen',log,x=>x.a==='reopen');
    await p.click('.crow >> nth=0',{button:'right'}); await p.waitForTimeout(30); check('closed: right-click = no card',log.some(x=>x.a==='card'),x=>x===false);
    await p.keyboard.press('Alt+Digit1'); await p.waitForTimeout(30); check('closed: ⌥1 does nothing on Closed',log.some(x=>x.a==='jump'||x.a==='reopen'),x=>x===false);
    await p.close(); }
  { const {p}=await open('jump','cremote=offline&feat=remote'); await p.keyboard.press('Tab'); await p.waitForTimeout(150);
    check('closed: remote offline = said on the list',await txt(p,'.lh'),x=>/studio not reachable/.test(x||''));
    await p.keyboard.type('zzzz'); await p.waitForTimeout(150); check('closed: no hit text',await txt(p,'#nh'),x=>x==='No closed chat has “zzzz”');
    await p.close(); }
  { const {p}=await open('jump'); await p.evaluate(()=>{ window.sw1.closedResults({seq:999,q:'',total:0,chats:1,state:{local:'ok',remote:'none'},days:30,
      hits:[{cid:'local:x',sid:'x',mac:'local',name:'<img src=x onerror="window.__y=1">',icon:null,path:'<b>p</b>',mt:Date.now(),k:'none',t:'',ms:0,ml:0,count:0,first:'<i>f</i>'}]}); });
    await p.keyboard.press('Tab'); await p.waitForTimeout(150);
    check('closed: names/paths escaped',await p.evaluate(()=>({x:window.__y||0,img:document.querySelectorAll('.crow img').length})),x=>x.x===0&&x.img===0);
    await p.close(); }
  // ---------- 0.6.0: ✕ close (wrap-up), fullness, Fresh start, amber nudge ----------
  { const {p,log}=await open('cards');
    const v=await p.evaluate(()=>{ const c=id=>document.querySelector('.cd[data-id="'+id+'"]');
      return {x:document.querySelectorAll('.cd .kx').length, n:document.querySelectorAll('.cd').length,
        pct:['login','blog','api','game'].map(id=>c(id).querySelector('.mtr .pct').textContent), dash:c('printer').querySelector('.mtr .pct').textContent,
        nud:[...document.querySelectorAll('.cd.nudge')].map(e=>e.dataset.id).sort(), cmp:c('docs').querySelector('.fb .lbl').textContent,
        hint:c('game').querySelector('.foot .hint').textContent, fs:[...document.querySelectorAll('.cd .fsb')].map(b=>b.closest('.cd').dataset.id).sort(),
        wait:c('notes').querySelector('.cst').textContent, wrap:c('video').querySelector('.cst').textContent, hand:c('parts').querySelector('.cst').textContent, start:c('budget').querySelector('.cst').textContent,
        xnow:c('video').querySelector('.kx').getAttribute('title'), xnorm:c('blog').querySelector('.kx').getAttribute('title'), lbl:c('game').getAttribute('aria-label'),
        xr:(()=>{ const a=c('blog').getBoundingClientRect(), b=c('blog').querySelector('.kx').getBoundingClientRect(); return Math.round(a.right-b.right)+','+Math.round(b.top-a.top); })() }; });
    check('060 cards: ✕ on every card, top-right corner',v,x=>x.x===x.n&&x.n===12&&x.xr==='8,9');
    check('060 cards: fullness 12/55/72/93 %, null ctx = —',v,x=>x.pct.join()==='12%,55%,72%,93%'&&x.dash==='—');
    check('060 cards: amber on 72/93 % + compacted, not on wrapping 71 %',v,x=>x.nud.join()==='game,api,docs'&&x.cmp==='compacted ×1'&&x.hint==='93% full');
    check('060 cards: Fresh start only on amber cards (hidden while wrapping)',v,x=>x.fs.join()==='game,api,docs');
    check('060 cards: wrap state texts',v,x=>x.wait==='Closes when done'&&x.wrap==='Wrapping up… brief + memory + Build Log'&&x.hand==='Writing the handoff…'&&x.start==='Starting the fresh chat…');
    check('060 cards: ✕ tip = close now while wrapping',v,x=>/close now, no wrap-up/.test(x.xnow)&&/wrap up/.test(x.xnorm)&&!/now/.test(x.xnorm)&&/context 93% full/.test(x.lbl));
    await p.click('.cd[data-id="blog"] .kx'); await p.waitForTimeout(60);
    check('060 cards: ✕ = closeChat, no jump',log.slice(),x=>x.length===1&&x[0].a==='closeChat'&&x[0].id==='blog'); log.length=0;
    check('060 cards: busy chat → "Closes when done", ✕ now = close now',await p.evaluate(()=>{ const c=document.querySelector('.cd[data-id="blog"]'); return {t:c.querySelector('.cst').textContent,now:c.querySelector('.kx').classList.contains('now')}; }),x=>x.t==='Closes when done'&&x.now);
    await p.waitForTimeout(650); await p.click('.cd[data-id="blog"] .kx'); await p.waitForTimeout(60);
    check('060 cards: ✕ again = closeChat again (Swift closes now), card gone in demo',{l:log.slice(),gone:await p.evaluate(()=>!document.querySelector('.cd[data-id="blog"]'))},x=>x.l.length===1&&x.l[0].a==='closeChat'&&x.gone); log.length=0;
    await p.click('.cd[data-id="api"] .fsb'); await p.waitForTimeout(60);
    check('060 cards: Fresh start = fresh, no jump',log.slice(),x=>x.length===1&&x[0].a==='fresh'&&x[0].id==='api'); log.length=0;
    check('060 cards: busy + fresh → "Fresh start when done", button gone',await p.evaluate(()=>{ const c=document.querySelector('.cd[data-id="api"]'); return {t:c.querySelector('.cst').textContent,f:!!c.querySelector('.fsb')}; }),x=>x.t==='Fresh start when done'&&!x.f);
    await p.waitForTimeout(650); await p.click('.cd[data-id="docs"] .fsb'); await p.waitForTimeout(60); log.length=0;
    check('060 cards: idle + fresh → "Writing the handoff…"',await txt(p,'.cd[data-id="docs"] .cst'),x=>x==='Writing the handoff…');
    await p.waitForTimeout(650); await p.click('.cd[data-id="login"] .kx',{clickCount:2}); await p.waitForTimeout(60);
    check('060 cards: double-click ✕ = ONE closeChat (2nd dropped, no accidental close-now), never jump or rename',log.slice(),x=>x.filter(y=>y.a==='closeChat').length===1&&!x.some(y=>y.a==='jump'||y.a==='rename')); log.length=0;
    check('060 cards: after a double-click the card waits (not closed now)',await txt(p,'.cd[data-id="login"] .cst'),x=>x==='Closes when done · answer it first');
    await p.click('.cd[data-id="login"] .fb'); expect('060 cards: click on the context row still jumps',log,x=>x.a==='jump'&&x.id==='login');
    await p.close(); }
  { const {p}=await open('cards','wrap=login:wait:close:ask,game:wait:fresh:ask');
    check('060 cards: asking = "· answer it first"',{a:await txt(p,'.cd[data-id="login"] .cst'),b:await txt(p,'.cd[data-id="game"] .cst')},x=>x.a==='Closes when done · answer it first'&&x.b==='Fresh start when done · answer it first'); await p.close(); }
  { const {p,log}=await open('cards','fast=1'); await p.click('.cd[data-id="pricing"] .kx'); await p.waitForTimeout(40);
    check('060 cards: idle chat → "Wrapping up…" then closes (demo)',await txt(p,'.cd[data-id="pricing"] .cst'),x=>/^Wrapping up…/.test(x||''));
    await p.waitForTimeout(400); check('060 cards: wrapped card gone',await p.evaluate(()=>!!document.querySelector('.cd[data-id="pricing"]')),x=>x===false); await p.close(); }
  { const {p}=await open('cards','states=0'); check('060 cards: no states = no amber, no strips, meters show —',await p.evaluate(()=>({n:document.querySelectorAll('.cd.nudge,.cd .cst,.cd .fsb').length,d:[...document.querySelectorAll('.mtr .pct')].every(e=>e.textContent==='—')})),x=>x.n===0&&x.d); await p.close(); }
  { const {p}=await open('cards'); await p.evaluate(()=>{ const s=JSON.parse(JSON.stringify(DS)); const e=s.entries.find(x=>x.id==='login'); e.title='<img src=x onerror="window.__z=1">'; e.ctx={pct:'<b>9</b>',cmp:'<i>'}; e.wrap={pricing:'wait',mode:'<script>',ask:true}; window.sw1.update(s); });
    await p.waitForTimeout(60); check('060 cards: hostile title/ctx/wrap = text, nothing runs',await p.evaluate(()=>({z:window.__z||0,img:document.querySelectorAll('#grid img:not(.stk),#grid b b,#grid i i').length,t:document.querySelector('.cd[data-id="login"] .cst').textContent})),x=>x.z===0&&x.img===0&&x.t==='Closes when done · answer it first'); await p.close(); }
  // title bar
  { const {p,log}=await open('title','id=game');   /* 0.7.1: selectors ported to the 0.7.0 title markup (.ctx / .fs / .xx); same checks */
    check('060 title: meter 93 % + amber Fresh start + ✕, name clear of them',await p.evaluate(()=>{ const a=document.getElementById('tact'), n=document.getElementById('tn').getBoundingClientRect(), b=a.getBoundingClientRect();
      return {pct:a.querySelector('.ctx b').textContent,fs:!!a.querySelector('.fs.nudge'),x:!!a.querySelector('.xx'),amb:a.querySelector('.ctx').classList.contains('nudge'),clear:n.right<=b.left,lbl:document.getElementById('tbar').getAttribute('aria-label')}; }),
      x=>x.pct==='93%'&&x.fs&&x.x&&x.amb&&x.clear&&/context 93% full/.test(x.lbl));
    await p.click('#tact .fs'); expect('060 title: Fresh start = fresh',log,x=>x.a==='fresh'&&x.id==='game');
    check('060 title: asking chat + fresh = wait text',await txt(p,'#tact .tst'),x=>x==='Fresh start when done · answer it first');
    await p.click('#tact .xx'); expect('060 title: ✕ = closeChat',log,x=>x.a==='closeChat'&&x.id==='game');
    await p.close(); }
  { const {p}=await open('title','id=blog'); check('060 title: normal = quiet Fresh start, 55 %',await p.evaluate(()=>({q:!!document.querySelector('#tact .fs:not(.nudge)'),p:document.querySelector('#tact .ctx b').textContent})),x=>x.q&&x.p==='55%'); await p.close(); }
  { const {p}=await open('title','id=docs'); check('060 title: compacted label',await txt(p,'#tact .ctxl span'),x=>x==='compacted ×1'); await p.close(); }
  for(const [id,t] of [['notes','Closes when done'],['video','Wrapping up… brief + memory + Build Log'],['parts','Writing the handoff…'],['budget','Starting the fresh chat…']]){
    const {p,log}=await open('title','id='+id);
    check('060 title: '+id+' state "'+t+'", no Fresh start, ✕ = close now',await p.evaluate(()=>({t:document.querySelector('#tact .tst').textContent,f:!!document.querySelector('#tact .fs'),k:document.querySelector('#tact .xx').getAttribute('title')})),x=>x.t===t&&!x.f&&/close now/.test(x.k));
    await p.click('#tact .xx'); expect('060 title: '+id+' ✕ again = closeChat',log,x=>x.a==='closeChat'&&x.id===id); await p.close(); }
  { const {p}=await open('title','id=cli'); check('060 title: plain (non-Claude) window = no buttons',await vis(p,'#tact'),x=>x===false); await p.close(); }
  { const {p}=await open('title','id=api&step=2'); check('060 title: ⌥ step tag wins the spot (buttons hidden)',{t:await vis(p,'#tag'),a:await vis(p,'#tact')},x=>x.t&&!x.a); await p.close(); }
  { const {p}=await open('title','id=blog&arm=1'); check('060 title: ⌥Q armed wins the spot',{t:await vis(p,'#tag'),a:await vis(p,'#tact')},x=>x.t&&!x.a);
    await p.evaluate(()=>{ const s=JSON.parse(JSON.stringify(DS)); s.closeArm=null; window.sw1.update(s); }); check('060 title: tag gone = buttons back',await vis(p,'#tact'),x=>x===true); await p.close(); }
  { const {p,log}=await open('title','id=blog'); await p.dblclick('#tact .xx'); await p.waitForTimeout(60);
    check('060 title: double-click ✕ = ONE closeChat, no rename/titleEdit',log.slice(),x=>x.filter(y=>y.a==='closeChat').length===1&&!x.some(y=>y.a==='titleEdit'||y.a==='rename')); log.length=0;
    await p.waitForTimeout(650); await p.click('#tact .xx'); await p.waitForTimeout(60); expect('060 title: deliberate 2nd ✕ = closeChat (close now)',log,x=>x.a==='closeChat'&&x.id==='blog');
    check('060 title: front chat closed (demo) = no window',await txt(p,'#tn'),x=>x==='No Ghostty window yet'); await p.close(); }
  { const {p}=await open('title','id=video'); await p.evaluate(()=>{ const s=JSON.parse(JSON.stringify(DS)); s.entries.find(x=>x.id==='video').wrap.at=Date.now()-130000; window.sw1.update(s); });
    check('060 title: wrap-up over 2 min says "taking long"',await txt(p,'#tact .tst'),x=>/· taking long$/.test(x||'')); await p.close(); }
  { const {p}=await open('title','id=blog'); const b=await p.locator('#tact .xx').boundingBox(); await p.evaluate(([x,y])=>window.sw1Ptr(x,y),[b.x+5,b.y+5]);
    check('060 title: sw1Ptr = hover look on ✕',await p.evaluate(()=>document.querySelector('#tact .xx').classList.contains('fh')),x=>x===true); await p.close(); }
  await br.close(); server.close(); console.log('\n'+ok+' ok, '+bad+' failed'); process.exit(bad?1:0); })();
