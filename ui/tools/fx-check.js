// Headless check for ui/fx.js (SW1FX) on fx-lab.html, every theme in tools/sw1-themes.js.
// node ui/tools/fx-check.js [themeId ...]     -> prints a table, writes PNGs to ui/shots/fx/, exit 1 on any FAIL
const fs = require('fs'), path = require('path');
const { serve, UI } = require('./common.js');
const { chromium } = require(process.env.SW1_PLAYWRIGHT || 'playwright');   // see common.js
const EXE = process.env.SW1_CHROMIUM || undefined;
// unthrottled rAF (headless default is ~13/s), so the 30 fps cap is what limits us; headless = nothing on screen
const launch = () => chromium.launch({ executablePath: EXE, args: ['--disable-frame-rate-limit', '--disable-gpu-vsync', '--use-angle=metal', '--disable-background-timer-throttling', '--disable-renderer-backgrounding', '--disable-backgrounding-occluded-windows'] });
const DSF = +(process.env.DSF || 2);
const OUT = path.join(UI, 'shots', 'fx');
fs.mkdirSync(OUT, { recursive: true });

// count raw rAF callbacks + timers the page schedules, so "stopped" means stopped
const INIT = `(() => { const r = window.requestAnimationFrame.bind(window); window.__raf = 0; window.__rafOrig = r;
  window.requestAnimationFrame = cb => r(t => { window.__raf++; cb(t); }); })();`;

(async () => {
  const { server, base } = await serve();
  const browser = await launch();
  const ctx = await browser.newContext({ viewport: { width: 1312, height: 420 }, deviceScaleFactor: DSF });
  await ctx.addInitScript(INIT);
  const page = await ctx.newPage();
  let errs = [];
  page.on('console', m => { if (m.type() === 'error' || (m.type() === 'warning' && /SW1FX/.test(m.text()))) errs.push(m.text()); });
  page.on('pageerror', e => errs.push(String(e)));
  const load = async (id, extra = '') => { errs = []; await page.goto(base + 'fx-lab.html?shot=1&theme=' + id + extra); await page.waitForFunction(() => window.SW1FX && document.fonts.ready); await page.waitForTimeout(250); };
  // pump = an unwrapped free rAF loop: headless only makes frames on demand (~8-13/s otherwise), so the pump
  // gives the engine unlimited vsyncs and the 30 fps cap is what we measure. Stop tests run without it.
  const sample = async (ms, pump) => page.evaluate(([ms, pump]) => new Promise(res => { let pn = 0, on = pump; if (pump) { const P = () => { pn++; if (on) window.__rafOrig(P); }; window.__rafOrig(P); } const f0 = SW1FX.stats().frames, d0 = SW1FX.stats().drawMs, r0 = window.__raf;
    setTimeout(() => { const st = SW1FX.stats(), f = st.frames - f0; on = false; res({ pump: pn, frames: f, ms: f ? +((st.drawMs - d0)/f).toFixed(1) : 0, raf: window.__raf - r0, running: st.running }); }, ms); }), [ms, pump]);

  await page.goto(base + 'fx-lab.html?shot=1'); await page.waitForFunction(() => window.SW1_THEMES);
  let themes = await page.evaluate(() => SW1_THEMES.map(t => ({ id: t.id, mode: t.shader.mode, area: t.shader.area, rain: t.shader.rain.on })));
  if (process.argv.length > 2) themes = themes.filter(t => process.argv.slice(2).includes(t.id));
  const rows = [], fails = [];
  const gl = await page.evaluate(() => SW1FX.stats().hosts.map(h => h.gl));
  console.log('WebGL in headless:', gl.join(','));

  for (const t of themes) {
    await load(t.id);
    const s = await sample(1000, true);
    const st = await page.evaluate(() => SW1FX.stats());
    const anim = t.mode !== 'off' || t.rain;
    let ok = s.frames <= 31 && !errs.length;
    if (anim && s.frames < 20) ok = false;                 // should be animating
    if (!anim && (s.frames > 0 || s.raf > 0)) ok = false;   // should be fully stopped
    // title page must draw nothing for area 'bar' themes
    const titleShader = st.hosts[1].shader;
    if (t.area === 'bar' && titleShader) ok = false;
    rows.push({ id: t.id, mode: t.mode, area: t.area, rain: t.rain, fps: s.frames, ms: s.ms, raf: s.raf, titleShader, errs: errs.length, ok });
    if (!ok) fails.push(t.id + ' ' + JSON.stringify(s) + ' ' + errs.join(' | '));
    if (anim) await page.locator('#stage').screenshot({ path: path.join(OUT, t.id + '.png') });
  }

  // stop tests on an animated theme
  const extra = [];
  const check = (name, cond, detail) => { extra.push({ name, ok: !!cond, detail }); if (!cond) fails.push(name + ' ' + JSON.stringify(detail)); };
  await load('synthwave-84');
  await page.evaluate(() => SW1FX.setVisible(false)); await page.waitForTimeout(100);
  let s = await sample(1000); check('setVisible(false) stops rAF', s.frames === 0 && s.raf === 0 && !s.running, s);
  await page.evaluate(() => SW1FX.setVisible(true)); s = await sample(1000, true); check('setVisible(true) resumes <=31fps', s.frames >= 10 && s.frames <= 31, s);
  await page.evaluate(() => { Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => 'hidden' }); document.dispatchEvent(new Event('visibilitychange')); });
  await page.waitForTimeout(100); s = await sample(1000); check('document hidden stops rAF', s.frames === 0 && s.raf === 0, s);
  await page.evaluate(() => { Object.defineProperty(document, 'visibilityState', { configurable: true, get: () => 'visible' }); document.dispatchEvent(new Event('visibilitychange')); });
  s = await sample(600, true); check('document visible resumes', s.frames > 10, s);
  await page.evaluate(() => SW1FX.setReduce(true)); await page.waitForTimeout(100);
  s = await sample(1000); check('reduce motion = static, no rAF', s.frames === 0 && s.raf === 0, s);
  await page.evaluate(() => SW1FX.play('explode', document.getElementById('nm'), 650)); s = await sample(500);
  check('reduce: burst = 120 ms fade, no loop', s.frames === 0, s);
  await page.evaluate(() => SW1FX.setReduce(false));
  // idempotent attach
  const n0 = await page.evaluate(() => { const c = document.getElementById('cvTitle'); SW1FX.attach({ canvas: c, area: 'title', yOffset: 44 }); SW1FX.attach({ canvas: c, area: 'title', yOffset: 44 });
    return { hosts: SW1FX.stats().hosts.length, canvases: document.querySelectorAll('#title canvas').length }; });
  check('attach is idempotent', n0.hosts === 2 && n0.canvases === 3, n0);
  s = await sample(1000, true); check('fps after re-attach still <=31', s.frames <= 31 && s.frames >= 10, s);
  // every effect kind fires with no errors, then the loop stops again on a still theme
  await load('dark-red');
  errs = [];
  for (const k of ['pulse', 'shockwave', 'warp', 'scan', 'decode', 'confetti', 'dissolve', 'explode', 'fly']) {
    await page.evaluate(k => SW1FX.play(k, document.getElementById(['shockwave', 'confetti'].includes(k) ? 'fs' : 'nm')), k);
    await page.waitForTimeout(250);
    if (['shockwave', 'explode', 'dissolve', 'confetti'].includes(k)) await page.locator('#stage').screenshot({ path: path.join(OUT, 'play-' + k + '.png') });
    await page.waitForTimeout(800);
  }
  for (const k of ['fade', 'type', 'decode', 'holo', 'neon', 'drop']) {
    await page.evaluate(k => SW1FX.titleIn(document.getElementById('nm'), k, 450), k);
    await page.waitForTimeout(k === 'holo' ? 200 : 100);
    if (k === 'holo') await page.locator('#stage').screenshot({ path: path.join(OUT, 'titlein-holo.png') });
    await page.waitForTimeout(1300);
  }
  const nmText = await page.evaluate(() => document.getElementById('nm').textContent);
  check('title text restored after effects', nmText === 'sw1tcher V16 reskin', nmText);
  for (const k of ['blink', 'ring', 'shock', 'glow', 'pulse', null]) await page.evaluate(k => SW1FX.needsYou(document.getElementById('need'), k, 1.1), k);
  check('effects: no console errors', !errs.length, errs);
  await page.waitForTimeout(400);
  s = await sample(1000); check('still theme: loop stops after effects', s.frames === 0 && s.raf === 0, s);
  // trail (ember) on the search input
  await load('dark-red-ember');
  await page.click('#q'); await page.keyboard.type('ghostty sw', { delay: 40 });
  await page.waitForTimeout(60);
  await page.locator('#stage').screenshot({ path: path.join(OUT, 'trail-ember.png') });
  const stTrail = await page.evaluate(() => SW1FX.stats());
  check('trail: no errors', !errs.length, errs);
  // WebGL context loss -> no throw, shader off
  await load('night-shift');
  const lost = await page.evaluate(() => { const c = document.getElementById('cvBar'), g = c.getContext('webgl'), x = g && g.getExtension('WEBGL_lose_context');
    if (!x) return 'no-ext'; x.loseContext(); return 'lost'; });
  await page.waitForTimeout(300); s = await sample(500);
  check('WebGL lost: no throw', !errs.length, { lost, errs, s });

  console.log('\nid                 mode       area       rain  fps ms/frame raf titleShader errs ok');
  for (const r of rows) console.log(r.id.padEnd(18), r.mode.padEnd(10), r.area.padEnd(10), String(r.rain).padEnd(5), String(r.fps).padStart(3), String(r.ms).padStart(8), String(r.raf).padStart(3), String(r.titleShader).padEnd(11), r.errs, r.ok ? 'PASS' : 'FAIL');
  console.log('');
  for (const e of extra) console.log((e.ok ? 'PASS ' : 'FAIL ') + e.name.padEnd(42), JSON.stringify(e.detail));
  console.log('\n' + (fails.length ? 'FAILS:\n' + fails.join('\n') : 'ALL PASS') + '\nshots: ' + OUT);
  await browser.close(); server.close();
  process.exit(fails.length ? 1 : 0);
})().catch(e => { console.error(e); process.exit(2); });
