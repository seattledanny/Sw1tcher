// node tools/shots.js -> ui/shots/v15-built/*.png : the REAL V15 panels placed on a 1312 x 848 screen (tools/screen.html),
// every view from BUILD-NOTE-V15 "send me screenshots", gruvbox + plain (+ tokyo for bar, search, cards). Also plain page shots of each panel.
const path=require('path'), fs=require('fs'); const {serve,launch,SIZE,UI}=require('./common');
const OUT=path.join(UI,'shots','v15-built');
const VIEWS=[['01','bar'],['02','bars'],['03','step'],['04','stepwrap'],['05','arm'],['06','search'],['07','typing'],['08','many'],['09','none'],['10','again'],['11','apiname'],['12','cardhit'],['13','cards'],['14','cardsneeds']];
const ONLY060=process.argv[2]==='060';
(async()=>{ if(ONLY060) return; fs.mkdirSync(OUT,{recursive:true}); const {server,base}=await serve(); const br=await launch(); const errs=[];
  const shot=async(file,url,w,h,full)=>{ const p=await br.newPage({viewport:{width:w,height:h},deviceScaleFactor:2});
    p.on('console',m=>{ if(m.type()==='error') errs.push(file+': '+m.text()); }); p.on('pageerror',e=>errs.push(file+': '+e.message));
    p.on('frameattached',()=>{}); await p.goto(base+url); await p.waitForTimeout(700);
    for(const f of p.frames()) f.on&&0; await p.screenshot({path:path.join(OUT,file+'.png'),fullPage:!!full}); await p.close(); };
  for(const t of ['gruvbox','plain','tokyo']) for(const [n,v] of VIEWS){
    if(t==='tokyo'&&!['bar','search','many','cards'].includes(v)) continue;
    await shot('v15b-'+n+'-'+v+'-'+t,'tools/screen.html?view='+v+'&theme='+t,1312,848,v==='bars'); }
  await br.close(); server.close(); console.log(errs.length?'ERRORS:\n'+errs.join('\n'):'no console errors'); console.log('saved to',OUT); })();
// 0.6.0 (BUILD-NOTE-0.6.0): ✕ / fullness / Fresh start / amber / wrap states -> ui/shots/v060/  (node tools/shots.js 060 = only these)
const OUT060=path.join(UI,'shots','v060');
const V060=[ // [page, query, name, themes]
  ['cards','', 'cards-all', ['gruvbox','tokyo','plain']],                       // normal + amber + compacted + all wrap states
  ['cards','states=0','cards-no060-states', ['gruvbox']],                         // 0.6.0 pieces with nothing going on (null ctx)
  ['cards','filter=needs&nudge=game:93,login:72','cards-amber-needs', ['gruvbox','tokyo','plain']],
  ['cards','wrap=login:wait:close:ask,game:wait:fresh:ask','cards-wait-ask', ['gruvbox']],
  ['title','id=blog','title-normal', ['gruvbox','tokyo','plain']],
  ['title','id=game','title-amber', ['gruvbox','tokyo','plain']],
  ['title','id=docs','title-compacted', ['gruvbox']],
  ['title','id=notes','title-wait-close', ['gruvbox']],
  ['title','id=login&wrap=login:wait:close:ask','title-wait-ask', ['gruvbox']],
  ['title','id=video','title-wrapping', ['gruvbox']],
  ['title','id=parts','title-fresh-handoff', ['gruvbox']],
  ['title','id=budget','title-fresh-starting', ['gruvbox']],
  ['title','id=printer','title-no-ctx', ['gruvbox']],
  ['title','id=cli','title-plain-window', ['gruvbox']],
  ['title','id=api&step=2','title-step-wins', ['gruvbox']],
  ['title','id=blog&arm=1','title-arm-wins', ['gruvbox']],
  ['title','id=docs&sweep=120','title-light-tint', ['gruvbox']]];
(async()=>{ if(process.argv[2]&&!ONLY060) return; fs.mkdirSync(OUT060,{recursive:true}); const {server,base}=await serve(); const br=await launch(); const errs=[]; let n=0;
  for(const [pg,q,name,ths] of V060) for(const t of ths){ const [W,H]=SIZE[pg]; const p=await br.newPage({viewport:{width:W,height:pg==='cards'?848-124:80},deviceScaleFactor:2});
    p.on('console',m=>{ if(m.type()==='error') errs.push(name+': '+m.text()); }); p.on('pageerror',e=>errs.push(name+': '+e.message));
    await p.goto(base+pg+'.html?demo=1&frame=1&theme='+t+'&'+q); await p.waitForTimeout(400);
    await p.screenshot({path:path.join(OUT060,name+'-'+t+'.png')}); n++; await p.close(); }
  // hover on ✕ (alert fill) + hover on a nudged card's Fresh start
  { const p=await br.newPage({viewport:{width:1312,height:724},deviceScaleFactor:2}); await p.goto(base+'cards.html?demo=1&frame=1'); await p.waitForTimeout(300);
    await p.hover('.cd[data-id="blog"] .kx'); await p.waitForTimeout(100); await p.screenshot({path:path.join(OUT060,'cards-hover-x-gruvbox.png'),clip:{x:0,y:0,width:1312,height:300}}); n++;
    await p.click('.cd[data-id="blog"] .kx'); await p.waitForTimeout(150); await p.screenshot({path:path.join(OUT060,'cards-after-x-busy-gruvbox.png'),clip:{x:0,y:0,width:1312,height:300}}); n++; await p.close(); }
  await br.close(); server.close(); console.log(errs.length?'ERRORS:\n'+errs.join('\n'):'no console errors'); console.log(n+' shots saved to',OUT060); })();
