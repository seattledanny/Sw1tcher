// shared test helpers: static server for ui/ + headless Chromium (Playwright).
// Needs Playwright: `npm i -D playwright && npx playwright install chromium-headless-shell`,
// or point SW1_PLAYWRIGHT at an existing playwright folder. SW1_CHROMIUM = optional browser path.
const http=require('http'), fs=require('fs'), path=require('path');
const { chromium } = require(process.env.SW1_PLAYWRIGHT||'playwright');
const UI=path.resolve(__dirname,'..');
const TYPES={'.html':'text/html','.css':'text/css','.js':'text/javascript','.png':'image/png','.woff2':'font/woff2','.ttf':'font/ttf','.json':'application/json'};
function serve(){ return new Promise(res=>{ const s=http.createServer((q,r)=>{ const p=path.join(UI,decodeURIComponent(q.url.split('?')[0]));
    if(!p.startsWith(UI)||!fs.existsSync(p)||fs.statSync(p).isDirectory()){ r.writeHead(404); r.end(); return; }
    r.writeHead(200,{'content-type':TYPES[path.extname(p)]||'application/octet-stream'}); fs.createReadStream(p).pipe(r); });
  s.listen(0,'127.0.0.1',()=>res({server:s,base:'http://127.0.0.1:'+s.address().port+'/'})); }); }
const SIZE={bar:[1312,36],jump:[832,800],card:[500,620],menu:[300,440],title:[1312,80],cards:[1312,724]};   /* 1312 = a 13-inch screen */
async function launch(){ return chromium.launch(process.env.SW1_CHROMIUM?{executablePath:process.env.SW1_CHROMIUM}:{}); }
module.exports={serve,launch,SIZE,UI};
