/* SW1FX — shader + animation engine shared by Sw1tcher (bar + title WKWebViews) and the Dictate pill.
 *
 * Plain JS, no deps, no network. Works under CSP default-src 'self' (inline script ok).
 * Ported from the Dictate pill engine (design/v16/engine-ref/pill.html, "per-host shader state" ~L1305-1800)
 * and the theme gallery shader (design/v16/themes/gallery.html ~L228-300, itself grown from
 * playground/bar-lab.html L343-384). Math kept; line refs in comments. Nothing here is Sw1tcher-only:
 * the theme object is the `sw1tcher-theme/1` schema, and a host page only needs canvases + elements.
 *
 * API (PLAN-0.7.0 "FX engine API"):
 *   SW1FX.attach({canvas, area:'bar'|'title', yOffset, spaceH?})  -> host  (call once per panel; several hosts per page ok)
 *   SW1FX.setTheme(T)  SW1FX.setVisible(bool)  SW1FX.setReduce(bool)
 *   SW1FX.play(kind, el, ms, opts?)      -> Promise   pulse shockwave warp scan decode confetti dissolve explode fly
 *   SW1FX.titleIn(el, style, ms)         -> Promise   fade type decode holo neon drop glitch
 *   SW1FX.needsYou(el, style, speed)                  blink ring shock glow pulse   (style null/'off' = stop)
 *   SW1FX.trail(el)                                   caret element or <input>; uses theme.motion.trail (off|ember|glow)
 *   SW1FX.maxFps (30)  SW1FX.dprCap (2)  SW1FX.stats()
 *
 * Budget: <= maxFps drawn frames, DPR <= dprCap, the frame loop is fully stopped (no rAF, no timer) when nothing
 * animates on this page, when setVisible(false), or when the document is hidden. Reduce Motion = one static frame,
 * no rain, bursts/title-ins become a 120 ms fade. WebGL lost/unavailable = no shader, never throws.
 */
(function(root){
'use strict';
if(root.SW1FX) return;

/* ---------------------------------------------------------------- utils */
const hex2rgb = h => {                                   /* pill L518 */
  h = String(h || '').trim().replace('#', '');
  if(h.length === 3) h = h.split('').map(x => x + x).join('');
  const n = parseInt(h, 16);
  return isNaN(n) ? [200,200,200] : [(n>>16)&255, (n>>8)&255, n&255];
};
const rgba = (rgb, a) => 'rgba(' + rgb[0] + ',' + rgb[1] + ',' + rgb[2] + ',' + Math.max(0, Math.min(1, a)).toFixed(3) + ')';   /* pill L531 */
const hash = n => { const x = Math.sin(n*127.1 + 311.7)*43758.5453; return x - Math.floor(x); };                         /* pill L1367 */
const hash2 = (a, b) => { const x = Math.sin(a*127.1 + b*311.7)*43758.5453; return x - Math.floor(x); };                 /* pill hash1 L533 */
const GLYPHS = '01アイウエオカキクケコサシスセソタチツテトナニヌネノハヒフヘホ<>/=*+:;#$'.split('');                   /* pill L1279 */
const rg = () => GLYPHS[(Math.random()*GLYPHS.length)|0];
const SCR = '!<>-_\\/[]{}=+*^?#$%&01'.split('');                                                                      /* pill L1281 */
const rs = () => SCR[(Math.random()*SCR.length)|0];
const clamp01 = v => Math.max(0, Math.min(1, v));
const num = (v, d) => (typeof v === 'number' && isFinite(v)) ? v : d;
const ov01 = v => { v = num(v, 0); return v > 1 ? v/100 : v; };       /* overlay knobs: 0-1 in the theme files, 0-100 in the plan */
const nowMs = () => performance.now();
const wait = ms => new Promise(r => setTimeout(r, Math.max(0, ms)));

/* ---------------------------------------------------------------- theme */
const DEF_SHADER = {mode:'off', area:'bar', strength:35, speed:40, scale:50, colors:[], blend:'screen',
  rain:{on:false, area:'bar+title', amount:100, speed:50, tint:'mixed', color:null},
  overlay:{scanlines:0, vignette:0, flicker:0, chroma:0, bloom:0, halo:false}};
const DEF_MOTION = {needsYou:{style:'blink', speed:1}, wrapUp:{anim:'pulse', ms:650}, freshStart:{anim:'shockwave', ms:700},
  titleIn:{style:'fade', ms:450}, trail:'off', speed:1};
function normTheme(T){
  T = T || {};
  const c = T.colors || {}, s = T.shader || {}, m = T.motion || {}, sh = T.shape || {};
  const accent = c.accent || '#d2412c';
  const shader = Object.assign({}, DEF_SHADER, s);
  shader.rain = Object.assign({}, DEF_SHADER.rain, s.rain || {});
  shader.overlay = Object.assign({}, DEF_SHADER.overlay, s.overlay || {});
  shader.colors = (Array.isArray(s.colors) && s.colors.length ? s.colors : [accent]).slice(0, 3);
  const motion = Object.assign({}, DEF_MOTION, m);
  motion.needsYou = Object.assign({}, DEF_MOTION.needsYou, m.needsYou || {});
  motion.titleIn = Object.assign({}, DEF_MOTION.titleIn, m.titleIn || {});
  motion.wrapUp = Object.assign({}, DEF_MOTION.wrapUp, m.wrapUp || {});
  motion.freshStart = Object.assign({}, DEF_MOTION.freshStart, m.freshStart || {});
  return {id:T.id || '', mode:T.mode === 'light' ? 'light' : 'dark', shader, motion,
    barH:num(sh.barH, 44), titleH:num(sh.titleH, 148), alertGlow:num(sh.alertGlow, 18),
    colors:{text:c.text || '#fbf1c7', titleText:c.titleText || c.text || '#fff6e6', accent, alert:c.alert || '#ff5a47',
      meter:c.meter || c.status || '#fabd2f', bar:c.bar || '#1b0f0d', titleFill:c.titleFill || accent}};
}
let TH = normTheme(null);

/* pill palette C (L517): fg/aqua/green/yellow/orange/red. Sw1tcher maps its theme onto it; the pill can call setPalette. */
const C = {};
function setPal(p){
  for(const k of ['fg','aqua','green','yellow','orange','red']){ C[k] = p[k]; C[k + 'Rgb'] = hex2rgb(p[k]); }
}
function palFromTheme(t){
  const c = t.colors, sc = t.shader.colors;
  return {fg:c.text, aqua:sc[1] || c.accent, green:'#38f56b', yellow:c.meter, orange:c.accent, red:c.alert};
}
setPal(palFromTheme(TH));

/* ---------------------------------------------------------------- state */
const FX = {maxFps:30, dprCap:2, rainGain:.2, version:'0.7.2'};   /* 0.7.2: .4 → .2, as faint as the Bar Lab + Ghostty rain */
const hosts = [];
let visible = true, docHidden = (typeof document !== 'undefined' && document.visibilityState === 'hidden'), reduce = false;
let raf = 0, tid = 0, lastDraw = 0, lastT = 0, frames = 0, schedules = 0, drawMs = 0;
const bursts = [], parts = [], words = [], streaks = [], scans = [];
const carets = [];               /* trail targets */
let trailUntil = 0;
const nyMap = new Map();         /* el -> {style, speed, anims[], ring} */
let over = null;                 /* page overlay canvas for bursts / trails / holo words */

const live = () => visible && !docHidden;
const dprNow = () => Math.min(FX.dprCap, root.devicePixelRatio || 1);
const inArea = (area, page) => area === 'bar+title' || area === page;

/* ---------------------------------------------------------------- shader (gallery FS, seam-aware) */
/* gallery.html L229-271. Changes: (1) fc = this canvas's pixel in the shared bar+title space (yOffset), so
 * patterns continue across the two WKWebViews; (2) rain moved to the 2D pill port below (drawRain); (3) area
 * masking is per page; (4) highp when available because time is Date.now()-based. */
const FS = `#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#else
precision mediump float;
#endif
uniform vec2 R;uniform float T,K,F,D,LT,OFF,LH;uniform vec3 C1,C2,C3;uniform int M;
float h(vec2 p){return fract(sin(dot(p,vec2(127.1,311.7)))*43758.5453);}
float n(vec2 p){vec2 i=floor(p),f=fract(p);f=f*f*(3.-2.*f);return mix(mix(h(i),h(i+vec2(1,0)),f.x),mix(h(i+vec2(0,1)),h(i+1.),f.x),f.y);}
float fbm(vec2 p){float v=0.,a=.5;for(int i=0;i<4;i++){v+=a*n(p);p*=2.;a*=.5;}return v;}
vec3 pal(float t){t=fract(t);return t<.333?mix(C1,C2,t*3.):t<.666?mix(C2,C3,(t-.333)*3.):mix(C3,C1,(t-.666)*3.);}
void main(){float py=OFF+(LH-gl_FragCoord.y);vec2 px=vec2(gl_FragCoord.x,R.y-py);vec2 uv=px/R;float sc=.3+K*2.;
 vec3 col=vec3(0.);
 if(M==1){float v=.5+.5*sin(uv.x*sc*9.+T+sin(uv.y*3.+T*.7)*1.5);v*=.5+.5*sin(uv.x*sc*4.-T*1.3);col=mix(C1,C2,uv.x)*v;}
 else if(M==2){vec2 g=vec2(px.x/((6.+sc*6.)*D),px.y/(4.*D)-T*2.);float s=h(floor(g));float f=fract(g.y);col=pal(s*3.)*step(.93,s)*smoothstep(1.,.2,f)*(1.-uv.y*.3)*1.4;}
 else if(M==3){float v=.3*(.5+.5*sin(px.y/D*3.14159))+exp(-pow((uv.x-fract(T*.08))*10./sc,2.));col=C1*v;}
 else if(M==4){col=C1*h(px+floor(T*30.))*.8;}
 else if(M==5){float v=smoothstep(.35,.85,fbm(vec2(uv.x*sc*3.+T*.3,uv.y*2.-T*.2)));col=pal(fbm(vec2(uv.x*1.5-T*.1,uv.y+T*.05))*1.6)*v;}
 else if(M==6){col=C1*(.5+.5*sin(T*1.5))*(1.-abs(uv.y-.5));}
 else if(M==7){float hz=.55;float y=uv.y;vec3 g=vec3(0.);
  if(y<hz){float z=1./(hz-y+.03);float gx=abs(fract((uv.x-.5)*R.x/R.y*z*.5*sc+.5)-.5);float gy=abs(fract(z*.9-T*.8)-.5);
   float ln=max(smoothstep(.05,0.,gx),smoothstep(.06,0.,gy));g=C1*ln*clamp((hz-y)*3.,0.,1.)*1.3;}
  g+=C2*exp(-abs(y-hz)*R.y/(8.*D))*.8;g+=C3*smoothstep(.25,0.,length((uv-vec2(.5,hz+.18))*vec2(R.x/R.y*.5,1.)))*.35*step(hz,y);col=g;}
 else if(M==8){for(int L=0;L<3;L++){float z=float(L)+1.;vec2 q=px/(D*(10.+z*8.))+vec2(T*z*.6,z*13.);vec2 id=floor(q);vec2 f=fract(q)-.5;float s=h(id);
   vec2 o=vec2(h(id+1.7),h(id+3.1))-.5;float st=step(.86,s)*smoothstep(.12,0.,length(f-o*.6))*(.6+.4*sin(T*3.+s*40.));col+=mix(C1,C2,s)*st*(.6+z*.25);}}
 else if(M==9){for(int L=0;L<3;L++){float z=float(L)+1.;vec2 q=vec2(px.x/(D*(14.+z*6.))+sin(T*.7+z)*.6,(py/D)/(14.+z*6.)-T*(.5+z*.35));vec2 id=floor(q);vec2 f=fract(q)-.5;
   float s=h(id+z);vec2 o=(vec2(h(id+2.3),h(id+5.1))-.5)*.6;col+=C1*step(.7,s)*smoothstep(.09+z*.02,0.,length(f-o))*(.5+z*.2);}}
 else if(M==10){for(int i=0;i<14;i++){float fi=float(i);vec2 c=vec2(fract(h(vec2(fi,1.))+T*.02*(1.+h(vec2(fi,4.)))),fract(h(vec2(fi,2.))+sin(T*.3+fi)*.08));
   float r=(.04+.09*h(vec2(fi,3.)))*sc*.6;float d=length((uv-c)*vec2(R.x/R.y,1.)*.35);col+=pal(fi*.27)*smoothstep(r,r*.55,d)*.55*(.6+.4*sin(T+fi));}}
 else if(M==11){float v=sin(uv.x*R.x/R.y*sc*1.2+T)+sin((uv.y*2.+uv.x*3.)*sc+T*1.3)+sin(length(uv*vec2(R.x/R.y,1.)*sc*.8-vec2(T*.2,0.))*3.-T);col=pal(v*.18+T*.03)*(.55+.45*sin(v*2.));}
 else if(M==12){float band=smoothstep(.0,.9,.5+.5*sin(py/D*.18-T*4.))*.35;float fine=.25*(.5+.5*sin(py/D*2.1));float sweep=exp(-pow((fract(py/R.y*.6-T*.15)-.5)*8.,2.))*.8;
   float fl=.85+.15*h(vec2(floor(T*14.),1.));float edge=exp(-uv.x*14.)+exp(-(1.-uv.x)*14.);col=(C1*(band+fine+sweep)+C2*edge*.6)*fl;}
 else if(M==13){float g1=exp(-length((uv-vec2(.25+.1*sin(T*.4),0.))*vec2(R.x/R.y*.5,1.6))*2.6);float g2=exp(-length((uv-vec2(.75+.1*cos(T*.33),0.))*vec2(R.x/R.y*.5,1.6))*2.6);col=C1*g1+C2*g2;}
 col=clamp(col,0.,1.)*F;
 if(LT>.5)gl_FragColor=vec4(vec3(1.)-col*.9,1.);else gl_FragColor=vec4(col,1.);}`;
/* gallery MODES L272 + aliases */
const MODES = {off:0, flow:1, embers:2, scan:3, grain:4, aurora:5, pulse:6, synthgrid:7, starfield:8, snow:9, bokeh:10, plasma:11, hologram:12, glow:13};
FX.modes = Object.keys(MODES);

function initGL(h){
  h.gl = null;
  try{
    const gl = h.cv.getContext('webgl', {alpha:true, premultipliedAlpha:false, antialias:false, depth:false, stencil:false, preserveDrawingBuffer:false});
    if(!gl) return;
    const sh = (ty, src) => { const o = gl.createShader(ty); gl.shaderSource(o, src); gl.compileShader(o);
      if(!gl.getShaderParameter(o, gl.COMPILE_STATUS) && !gl.isContextLost()) throw new Error(gl.getShaderInfoLog(o)); return o; };
    const pr = gl.createProgram();
    gl.attachShader(pr, sh(gl.VERTEX_SHADER, 'attribute vec2 p;void main(){gl_Position=vec4(p,0.,1.);}'));
    gl.attachShader(pr, sh(gl.FRAGMENT_SHADER, FS));
    gl.linkProgram(pr);
    if(!gl.getProgramParameter(pr, gl.LINK_STATUS) && !gl.isContextLost()) throw new Error(gl.getProgramInfoLog(pr));
    gl.useProgram(pr);
    gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
    gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1,-1,1,-1,-1,1,1,1]), gl.STATIC_DRAW);
    const loc = gl.getAttribLocation(pr, 'p'); gl.enableVertexAttribArray(loc); gl.vertexAttribPointer(loc, 2, gl.FLOAT, false, 0, 0);
    const cache = {};
    h.U = k => (k in cache) ? cache[k] : (cache[k] = gl.getUniformLocation(pr, k));
    h.gl = gl;
  }catch(e){ h.gl = null; try{ console.warn('SW1FX: shader off:', e && e.message || e); }catch(_){} }
}

const shaderOn = h => !!h.gl && TH.shader.mode !== 'off' && (TH.shader.mode in MODES) && inArea(TH.shader.area, h.area);
const rainOn = h => !reduce && !!TH.shader.rain.on && num(TH.shader.rain.amount, 0) > 0 && inArea(TH.shader.rain.area, h.area); /* pill rainOn L1337 */
const crtOn = h => { const o = TH.shader.overlay; return (ov01(o.scanlines) > 0 || ov01(o.vignette) > 0) && inArea(TH.shader.area, h.area); };
const shaderTime = () => (Date.now() % 3600000)/1000;   /* same on both panels; wraps hourly */

function drawShader(h, staticFrame){
  const gl = h.gl; if(!gl || gl.isContextLost()) return;
  const W = h.cv.width, H = h.cv.height;
  gl.viewport(0, 0, W, H);
  if(!shaderOn(h)){ if(h.glDirty){ gl.clearColor(0,0,0,0); gl.clear(gl.COLOR_BUFFER_BIT); h.glDirty = false; } return; }
  h.glDirty = true;
  const s = TH.shader, U = h.U, d = h.dpr;
  const sp = num(s.speed, 40)/40*num(TH.motion.speed, 1);                     /* gallery paint() L289 */
  const time = staticFrame ? 3 : shaderTime();
  const spaceH = h.spaceH || (TH.barH + TH.titleH);
  let f = clamp01(num(s.strength, 35)/100);
  const fl = ov01(s.overlay.flicker);
  if(fl > 0 && !staticFrame){ const ph = (Date.now() % 4000)/4000;             /* gallery @keyframes flick L48 */
    if(Math.abs(ph - .5) < .02) f *= 1 - fl; else if(Math.abs(ph - .77) < .02) f *= 1 - fl*.6; }
  gl.uniform2f(U('R'), W, spaceH*d);
  gl.uniform1f(U('OFF'), h.yOffset*d);
  gl.uniform1f(U('LH'), H);
  gl.uniform1f(U('T'), time*sp);
  gl.uniform1f(U('K'), clamp01(num(s.scale, 50)/100));
  gl.uniform1f(U('F'), f);
  gl.uniform1f(U('D'), d);
  const lt = s.blend === 'multiply' || (TH.mode === 'light' && s.blend !== 'screen');
  gl.uniform1f(U('LT'), lt ? 1 : 0);
  /* light (multiply): upload 1-C so the output is mix(white, C, v*.9) — the JSON color is the ink you see (SCHEMA pack 2) */
  const cs = s.colors.map(hex2rgb).map(c => c.map(v => lt ? 1 - v/255 : v/255));
  gl.uniform3f(U('C1'), ...cs[0]); gl.uniform3f(U('C2'), ...(cs[1] || cs[0])); gl.uniform3f(U('C3'), ...(cs[2] || cs[1] || cs[0]));
  gl.uniform1i(U('M'), MODES[s.mode] || 0);
  gl.drawArrays(gl.TRIANGLE_STRIP, 0, 4);
}

/* ---------------------------------------------------------------- matrix rain (pill drawRain/newCol L1328-1362) */
/* The pill moves each column with Math.random() state; two WKWebViews would drift apart. Here every column is a
 * pure function of (slot, Date.now()), with newCol's distributions kept: z .2-1, len 3+z*7, size 7+z*6.5,
 * speed 12+z*38 px/s, respawn above the top at -rand*h*.6 with a fresh x, glyphs flicker ~4%/frame, head full
 * alpha, tail (1-k/len)*.75, near columns (z>.6) aqua when tint is "mixed". */
function rainSlots(h){
  const n = Math.ceil(h.w/9);                                                   /* pill size() L1324 */
  if(h.slots && h.slots.length === n) return h.slots;
  const out = [];
  for(let i=0;i<n;i++){
    const z = .2 + hash2(i, 1)*.8, len = 3 + ((z*7)|0), s = 7 + z*6.5;          /* newCol L1331 */
    out.push({i, z, len, size:s, speed:12 + z*38, gapR:hash2(i, 2), ph:hash2(i, 3), aqua:z > .6});
  }
  out.sort((a, b) => a.z - b.z);
  return (h.slots = out);
}
function drawRain(h){
  const c = h.rc; if(!c) return;
  c.setTransform(h.dpr,0,0,h.dpr,0,0);
  if(h.rainDirty){ c.clearRect(0,0,h.w,h.h); h.rainDirty = false; }
  if(!rainOn(h) || !h.w) return;
  h.rainDirty = true;
  const R = TH.shader.rain;
  const SH = R.area === 'bar' ? TH.barH : (h.spaceH || TH.barH + TH.titleH);
  const t = Date.now()/1000, spd = num(R.speed, 50)/50*num(TH.motion.speed, 1);
  const amt = num(R.amount, 100)/100*FX.rainGain;
  const one = R.color ? hex2rgb(R.color) : null;
  c.textBaseline = 'top';
  for(const col of rainSlots(h)){
    const P = SH + col.len*col.size*1.08 + col.gapR*SH*.6;
    const u = t*col.speed*spd + col.ph*P*7;
    const cyc = Math.floor(u/P);
    const y = (u - cyc*P) - col.gapR*SH*.6 - h.yOffset;                      /* head y in this panel */
    if(y < -col.size || y - col.len*col.size*1.08 > h.h) continue;
    const x = hash2(col.i + cyc*.013, 9.1)*h.w;
    c.font = '500 ' + col.size.toFixed(1) + "px 'Geist Mono', monospace";
    const rgb = one || ((col.aqua && R.tint !== 'green') ? C.aquaRain : C.greenRgb);
    const base = amt*(.2 + .8*col.z);
    for(let k=0;k<col.len;k++){
      const gy = y - k*col.size*1.08;
      if(gy < -col.size || gy > h.h) continue;
      const g = Math.floor(t*1.2/col.len*30/30 + hash2(col.i*7 + k, cyc));
      c.fillStyle = rgba(rgb, base*(k === 0 ? 1 : (1 - k/col.len)*.75));
      c.fillText(GLYPHS[Math.floor(hash2(col.i*13 + k, cyc*3 + g)*GLYPHS.length)], x, gy);
    }
  }
}

/* ---------------------------------------------------------------- CRT overlay (gallery .crt L45-48) */
function drawCrt(h){
  const cv = h.crt; if(!cv) return;
  const c = h.cc; c.setTransform(1,0,0,1,0,0); c.clearRect(0,0,cv.width,cv.height);
  if(!crtOn(h)){ cv.style.display = 'none'; return; }
  cv.style.display = '';
  const o = TH.shader.overlay, d = h.dpr, sc = ov01(o.scanlines), vg = ov01(o.vignette);
  c.setTransform(d,0,0,d,0,0);
  if(sc > 0){ c.fillStyle = 'rgba(0,0,0,' + sc.toFixed(3) + ')'; for(let y=0;y<h.h;y+=3) c.fillRect(0, y, h.w, 1); }
  if(vg > 0){
    const cx = h.w/2, cy = h.h/2, rr = Math.hypot(cx, cy);
    c.save(); c.translate(cx, cy); c.scale(1, h.h/h.w || 1);
    const g = c.createRadialGradient(0,0,0, 0,0, h.w/2*1.414);
    g.addColorStop(0, 'rgba(0,0,0,0)'); g.addColorStop(.55, 'rgba(0,0,0,0)'); g.addColorStop(1, 'rgba(0,0,0,' + vg.toFixed(3) + ')');
    c.fillStyle = g; c.fillRect(-rr*2, -rr*2*h.w/Math.max(1,h.h), rr*4, rr*4*h.w/Math.max(1,h.h)); c.restore();
  }
}
function crtFlicker(h, running){
  if(!h.crt) return;
  const fl = ov01(TH.shader.overlay.flicker);
  if(!running || !fl || reduce){ h.crt.style.opacity = ''; return; }
  const ph = (Date.now() % 4000)/4000;
  h.crt.style.opacity = String(Math.abs(ph - .5) < .02 ? 1 - fl : Math.abs(ph - .77) < .02 ? 1 - fl*.6 : 1);
}

/* ---------------------------------------------------------------- hosts */
function sibling(h, cls, z){
  const cv = document.createElement('canvas');
  cv.className = cls; cv.setAttribute('aria-hidden', 'true');
  h.cv.parentNode.insertBefore(cv, z === 'after' ? h.cv.nextSibling : (h._last || h.cv).nextSibling);
  h._last = cv;
  return cv;
}
function placeSiblings(h){
  const cs = getComputedStyle(h.cv);
  for(const cv of [h.rain, h.crt]){
    if(!cv) continue;
    const st = cv.style;
    st.position = cs.position === 'static' ? 'absolute' : cs.position;
    st.left = h.cv.offsetLeft + 'px'; st.top = h.cv.offsetTop + 'px';
    st.width = h.w + 'px'; st.height = h.h + 'px';
    st.pointerEvents = 'none';
    st.borderRadius = cs.borderRadius;
    if(cs.zIndex !== 'auto' && !cv.dataset.z) st.zIndex = cs.zIndex;
  }
}
function size(h){
  /* 0.7.2 fix: with the shader off (rain only) the GL canvas is display:none and measures 0x0, so the rain canvas
     got 0x0 too and never showed. Measure the box the canvas covers (its parent) when the canvas itself is hidden. */
  const box = h.cv.clientWidth ? h.cv : (h.cv.parentElement || h.cv);
  const w = box.clientWidth, hh = box.clientHeight, d = dprNow();
  if(w === h.w && hh === h.h && d === h.dpr) return false;
  h.w = w; h.h = hh; h.dpr = d;
  for(const cv of [h.cv, h.rain, h.crt]) if(cv){ cv.width = Math.max(1, Math.round(w*d)); cv.height = Math.max(1, Math.round(hh*d)); }
  h.slots = null; h.glDirty = true; h.rainDirty = true;
  placeSiblings(h);
  return true;
}
FX.attach = function(o){
  o = o || {};
  const cv = o.canvas; if(!cv) throw new Error('SW1FX.attach: canvas required');
  const had = hosts.find(x => x.cv === cv);
  if(had){                                       /* idempotent: same canvas = update area/offset only */
    had.area = o.area === 'title' ? 'title' : 'bar';
    had.yOffset = num(o.yOffset, had.yOffset);
    if(o.spaceH != null) had.spaceH = num(o.spaceH, 0);
    had.glDirty = true; had.rainDirty = true;
    refresh();
    return had;
  }
  const h ={cv, area:o.area === 'title' ? 'title' : 'bar', yOffset:num(o.yOffset, 0), spaceH:num(o.spaceH, 0), w:-1, h:-1, dpr:0};
  cv.style.pointerEvents = 'none';
  cv.addEventListener('webglcontextlost', e => { e.preventDefault(); h.gl = null; cv.style.visibility = 'hidden'; });
  cv.addEventListener('webglcontextrestored', () => { initGL(h); cv.style.visibility = ''; h.glDirty = true; refresh(); });
  initGL(h);
  if(o.rain !== false){ h.rain = sibling(h, 'sw1fx-rain'); h.rc = h.rain.getContext('2d'); }
  if(o.crt !== false){ h.crt = sibling(h, 'sw1fx-crt'); h.cc = h.crt.getContext('2d');
    if(o.crtZ != null){ h.crt.style.zIndex = String(o.crtZ); h.crt.dataset.z = '1'; } }
  hosts.push(h);
  size(h);
  if(root.ResizeObserver){ const ro = new ResizeObserver(() => { if(size(h)) refresh(); }); ro.observe(cv); if(cv.parentElement) ro.observe(cv.parentElement); }
  applyBlend(h);
  refresh();
  return h;
};
function applyBlend(h){
  const b = TH.shader.blend === 'multiply' ? 'multiply' : TH.shader.blend === 'normal' ? 'normal' : 'screen';
  h.cv.style.mixBlendMode = b;
  h.cv.style.display = shaderOn(h) ? '' : (h.gl ? 'none' : 'none');
}

/* ---------------------------------------------------------------- overlay canvas (bursts, holo words, trails) */
function ensureOver(){
  if(!over){
    const cv = document.createElement('canvas');
    cv.className = 'sw1fx-over'; cv.setAttribute('aria-hidden', 'true');
    const st = cv.style; st.position = 'fixed'; st.left = '0'; st.top = '0'; st.width = '100vw'; st.height = '100vh';
    st.pointerEvents = 'none'; st.zIndex = '2147483000';
    document.body.appendChild(cv);
    over = {cv, c:cv.getContext('2d'), w:0, h:0, dpr:1, dirty:false};
  }
  const w = root.innerWidth, h = root.innerHeight, d = dprNow();
  if(w !== over.w || h !== over.h || d !== over.dpr){
    over.w = w; over.h = h; over.dpr = d; over.cv.width = Math.max(1, Math.round(w*d)); over.cv.height = Math.max(1, Math.round(h*d));
  }
  return over;
}
function clearOver(){ if(over && over.dirty){ over.c.setTransform(1,0,0,1,0,0); over.c.clearRect(0,0,over.cv.width,over.cv.height); over.dirty = false; } }

/* ---------------------------------------------------------------- frame loop (pill L1756-1800, plus a real stop) */
function animating(){
  if(!live()) return false;
  if(bursts.length || parts.length || words.length || streaks.length || scans.length) return true;
  if(carets.length && nowMs() < trailUntil && TH.motion.trail !== 'off' && !reduce) return true;
  if(reduce) return false;
  return hosts.some(h => shaderOn(h) || rainOn(h));
}
function stopLoop(){ if(raf){ cancelAnimationFrame(raf); raf = 0; } if(tid){ clearTimeout(tid); tid = 0; } }
function kick(){ if(raf || tid || !animating()) return; lastT = nowMs(); schedules++; raf = requestAnimationFrame(frame); }
function frame(now){
  raf = 0;
  if(!live()){ stopLoop(); return; }
  const iv = 1000/FX.maxFps;
  if(now - lastDraw < iv - .5){ tid = setTimeout(() => { tid = 0; raf = requestAnimationFrame(frame); }, Math.max(1, iv - (now - lastDraw))); return; }
  const dt = Math.min(.05, Math.max(0, (now - lastT)/1000)); lastT = now; lastDraw = now; frames++;
  const w0 = nowMs(); drawAll(now, dt, false); drawMs += nowMs() - w0;
  if(animating()){
    const spent = nowMs() - now;
    tid = setTimeout(() => { tid = 0; raf = requestAnimationFrame(frame); }, Math.max(1, iv - spent - 2));
  } else { clearOver(); for(const h of hosts) crtFlicker(h, false); }
}
function drawAll(now, dt, staticFrame){
  for(const h of hosts){
    if(!h.w) continue;
    drawShader(h, staticFrame);
    drawRain(h);
    crtFlicker(h, !staticFrame);
  }
  if(bursts.length || parts.length || words.length || streaks.length || scans.length || (over && over.dirty) || carets.length){
    const o = ensureOver(), c = o.c;
    c.setTransform(1,0,0,1,0,0); c.clearRect(0,0,o.cv.width,o.cv.height);
    o.dirty = true;
    drawWords(now);
    trackCursors(now);
    drawStreaks(now);
    drawBursts(now);
    drawParts(dt);
    drawScans(now);
  }
}
/* one frame without the loop: theme change, resize, Reduce Motion, or when the loop is idle */
function refresh(){
  for(const h of hosts){ applyBlend(h); drawCrt(h); }
  applyRootClasses();
  if(animating()) kick();
  else { drawAll(nowMs(), 0, true); clearOver(); }
}

/* ---------------------------------------------------------------- root classes for CSS-only overlays (gallery L115-117, L205) */
function applyRootClasses(){
  if(typeof document === 'undefined') return;
  const r = document.documentElement, o = TH.shader.overlay, s = TH.shader;
  const halo = !!o.halo && (s.mode !== 'off' || s.rain.on);
  r.classList.toggle('fx-bloom', ov01(o.bloom) > 0);
  r.classList.toggle('fx-chroma', ov01(o.chroma) > 0);
  r.classList.toggle('fx-halo', halo);
  r.classList.toggle('fx-reduce', reduce);
  r.style.setProperty('--fx-bloom', String(ov01(o.bloom)));
  r.style.setProperty('--fx-chroma', String(ov01(o.chroma)));
  r.style.setProperty('--fx-halo-c', TH.colors.bar);
}

/* ---------------------------------------------------------------- holo materialize (pill materialize/drawWord L1366-1510) */
const HOLO = 'rgb(89,217,255)', HOLO_RGB = [89,217,255];
const HOLO_MS = 460, PIX_MS = 340;
const mk = () => { const c = document.createElement('canvas'); return [c, c.getContext('2d')]; };
let OFF = null;
function offs(){ if(!OFF){ const [lo, lx] = mk(), [mC, mx] = mk(), [tC, tx] = mk(), [jC, jx] = mk(), [oC, ox] = mk(); OFF = {lo, lx, mC, mx, tC, tx, jC, jx, oC, ox}; } return OFF; }
function materialize(span, spd){
  const cs = getComputedStyle(span);
  /* 0.7.13: a 2nd holo on the same title while the 1st still runs used to save 'transparent' as the
     color to restore, so the name vanished when it ended. Take over the 1st one's saved color instead. */
  let prev = {color:span.style.color, textShadow:span.style.textShadow};
  for(let i=words.length-1;i>=0;i--) if(words[i].span === span){ prev = words[i].prev; words.splice(i, 1); }
  if(prev.color === 'transparent') prev = {color:'', textShadow:''};
  span.style.color = 'transparent'; span.style.textShadow = 'none';                 /* pill .w.mat L140 */
  words.push({span, prev, fg:cs.color, t0:nowMs(), font:cs.fontWeight + ' ' + cs.fontSize + ' ' + cs.fontFamily,
    text:span.textContent, seed:Math.random()*1000, hd:HOLO_MS/spd, pd:PIX_MS/spd});
  kick();
}
function tint(O, color){                                                              /* pill L1442 */
  O.tx.globalCompositeOperation = 'copy'; O.tx.drawImage(O.mC, 0, 0);
  O.tx.globalCompositeOperation = 'source-in'; O.tx.fillStyle = color; O.tx.fillRect(0, 0, O.tC.width, O.tC.height);
  O.tx.globalCompositeOperation = 'source-over';
}
function drawWord(wd, now){                                                           /* pill L1447-1510 */
  const r = wd.span.getBoundingClientRect();
  if(!r.width) return;
  const O = offs(), o = over;
  const el = now - wd.t0;
  const t = Math.min(1, el/wd.hd), q = Math.min(1, el/wd.pd);
  const pad = 8, dpr = o.dpr;
  const cw = r.width + pad*2, ch = r.height + pad*2;
  const W = Math.ceil(cw*dpr), H = Math.ceil(ch*dpr);
  for(const c of [O.mC, O.tC, O.jC, O.oC]){ c.width = W; c.height = H; }
  if(wd.asc == null){
    O.mx.font = wd.font;
    const m = O.mx.measureText(wd.text);
    const fa = m.fontBoundingBoxAscent, fd = m.fontBoundingBoxDescent;
    wd.asc = (fa != null && fd != null) ? fa + (r.height - fa - fd)/2 : r.height*.78;
  }
  const asc = wd.asc;
  const blk = q < 1/3 ? 3.5 : q < 2/3 ? 2.25 : q < 1 ? 1.4 : 0;
  if(blk){
    const lw = Math.max(1, Math.ceil(cw/blk)), lh = Math.max(1, Math.ceil(ch/blk));
    O.lo.width = lw; O.lo.height = lh;
    O.lx.setTransform(lw/cw,0,0,lh/ch,0,0);
    O.lx.font = wd.font; O.lx.textBaseline = 'alphabetic'; O.lx.fillStyle = '#fff';
    O.lx.fillText(wd.text, pad, pad + asc);
    O.mx.imageSmoothingEnabled = false;
    O.mx.drawImage(O.lo, 0, 0, W, H);
  } else {
    O.mx.setTransform(dpr,0,0,dpr,0,0);
    O.mx.font = wd.font; O.mx.textBaseline = 'alphabetic'; O.mx.fillStyle = '#fff';
    O.mx.fillText(wd.text, pad, pad + asc);
    O.mx.setTransform(1,0,0,1,0,0);
  }
  const solid = t*t;
  const tick40 = Math.floor(now/25);
  if(solid < 1){
    tint(O, HOLO);
    O.tx.globalCompositeOperation = 'destination-out';
    const roll = now/1000*160;
    for(let yy=0; yy<ch; yy++){
      const b = .55 + .45*(.5 + .5*Math.cos(2*Math.PI*(yy - roll)/3));
      O.tx.fillStyle = 'rgba(0,0,0,' + (1-b).toFixed(3) + ')';
      O.tx.fillRect(0, Math.floor(yy*dpr), W, Math.ceil(dpr));
    }
    O.tx.globalCompositeOperation = 'source-over';
    const jit = 1.5*(1-t)*dpr, rowH = Math.max(1, Math.round(2*dpr));
    for(let y=0; y<H; y+=rowH){
      const dx = Math.round((hash(y*.37 + tick40*1.7 + wd.seed)*2 - 1)*jit);
      O.jx.drawImage(O.tC, 0, y, W, rowH, dx, y, W, rowH);
    }
    const flick = .75 + .25*hash(tick40 + wd.seed*3.1);
    const g = 1 - t;
    O.ox.save();
    O.ox.globalAlpha = flick*(1 - solid);
    O.ox.shadowColor = rgba(HOLO_RGB, .9*g);
    O.ox.shadowBlur = 8*dpr*g;
    O.ox.drawImage(O.jC, 0, 0);
    O.ox.restore();
  }
  if(solid > 0){ tint(O, wd.fg); O.ox.globalAlpha = solid; O.ox.drawImage(O.tC, 0, 0); }
  if(q < 1){ tint(O, '#ffffff'); O.ox.globalAlpha = .2*(1 - q); O.ox.drawImage(O.tC, 0, 0); }
  O.ox.globalAlpha = 1;
  o.c.setTransform(1,0,0,1,0,0);
  o.c.drawImage(O.oC, Math.round((r.left - pad)*dpr), Math.round((r.top - pad)*dpr));
}
function endWord(wd){ wd.span.style.color = wd.prev.color === 'transparent' ? '' : wd.prev.color; wd.span.style.textShadow = wd.prev.textShadow; }   /* 0.7.13: never end see-through */
function drawWords(now){
  for(let i=words.length-1;i>=0;i--){
    const wd = words[i], el = now - wd.t0;
    if(el < 0) continue;
    if(el >= Math.max(wd.hd, wd.pd) || reduce || !wd.span.isConnected){ endWord(wd); words.splice(i, 1); continue; }
    drawWord(wd, now);
  }
}

/* ---------------------------------------------------------------- cursor trail (pill trackCursor/drawStreaks L1512-1560) */
let measureCtx = null;
function caretBox(el){
  const r = el.getBoundingClientRect();
  if(!r.height) return null;
  if(el.tagName === 'INPUT' || el.tagName === 'TEXTAREA'){
    const cs = getComputedStyle(el);
    if(!measureCtx) measureCtx = document.createElement('canvas').getContext('2d');
    measureCtx.font = cs.fontWeight + ' ' + cs.fontSize + ' ' + cs.fontFamily;
    const pos = el.selectionStart == null ? el.value.length : el.selectionStart;
    const fs = parseFloat(cs.fontSize) || 14, lh = fs*1.25;
    const x = r.left + (parseFloat(cs.borderLeftWidth) || 0) + (parseFloat(cs.paddingLeft) || 0) + measureCtx.measureText(el.value.slice(0, pos)).width - el.scrollLeft;
    return {x, y:r.top + (r.height - lh)/2, h:lh, left:r.left + (parseFloat(cs.paddingLeft) || 0)};
  }
  return {x:r.left, y:r.top, h:r.height, left:null};
}
function trackCursors(now){
  const mode = reduce ? 'off' : TH.motion.trail;
  for(const cur of carets){
    const el = cur.el;
    if(!el.isConnected) continue;
    const b = caretBox(el); if(!b) continue;
    const x = b.x, y = b.y, hh = b.h, last = cur.last;
    if(last && mode !== 'off' && mode){
      const dx = x - last.x, dy = y - last.y;
      if(Math.abs(dx) > 2 || Math.abs(dy) > 2){
        let x0 = last.x;
        if(dy > 2) x0 = b.left != null ? b.left : 16;
        if(dy >= -2 && x > x0 + 1){
          streaks.push({x0, x1:x, y, h:hh, t0:now, life: mode === 'glow' ? 420 : 280, glow: mode === 'glow'});
          el.classList.add(mode === 'glow' ? 'fx-soft' : 'fx-hot'); cur.hotUntil = now + (mode === 'glow' ? 420 : 260);
        }
      }
    }
    cur.last = {x, y, h:hh};
    if(cur.hotUntil && now > cur.hotUntil){ el.classList.remove('fx-hot', 'fx-soft'); cur.hotUntil = 0; }
  }
}
function drawStreaks(now){
  const c = over.c;
  c.setTransform(over.dpr,0,0,over.dpr,0,0);
  for(let i=streaks.length-1;i>=0;i--) if(now - streaks[i].t0 >= streaks[i].life) streaks.splice(i, 1);
  for(const s of streaks){
    const a = 1 - (now - s.t0)/s.life;
    const g = c.createLinearGradient(s.x0, 0, s.x1, 0);
    if(s.glow){
      g.addColorStop(0, rgba(C.yellowRgb, 0));
      g.addColorStop(1, rgba(C.yellowRgb, .22*a));
      c.fillStyle = g;
      c.fillRect(s.x0, s.y + s.h*.2, s.x1 - s.x0, s.h*.6);
      continue;
    }
    g.addColorStop(0, rgba(C.redRgb, 0));
    g.addColorStop(.55, rgba(C.orangeRgb, .22*a));
    g.addColorStop(1, rgba(C.yellowRgb, .45*a));
    c.fillStyle = g;
    c.beginPath();
    c.moveTo(s.x0, s.y + s.h*.5); c.lineTo(s.x1, s.y + s.h*.12); c.lineTo(s.x1, s.y + s.h*.88);
    c.closePath(); c.fill();
  }
}
FX.trail = function(el){
  if(!el || carets.some(c => c.el === el)) return;
  const cur = {el, last:null, hotUntil:0};
  carets.push(cur);
  const poke = () => { trailUntil = nowMs() + 600; kick(); };
  for(const ev of ['input','keydown','keyup','click','select']) el.addEventListener(ev, poke);
  if(el.tagName !== 'INPUT' && el.tagName !== 'TEXTAREA' && root.MutationObserver){
    new MutationObserver(poke).observe(el.parentNode || el, {childList:true, characterData:true, subtree:true});
  }
};

/* ---------------------------------------------------------------- bursts (pill charsOf/startBurst L1560-1626) */
function charsOf(container){
  const clip = container.getBoundingClientRect();
  const out = [], fonts = new Map(), range = document.createRange();
  const walker = document.createTreeWalker(container, NodeFilter.SHOW_TEXT);
  let node;
  while((node = walker.nextNode())){
    const p = node.parentElement;
    if(!p || p.classList.contains('ws-out')) continue;
    let f = fonts.get(p);
    if(!f){ const cs = getComputedStyle(p); f = {font:cs.fontWeight + ' ' + cs.fontSize + ' ' + cs.fontFamily, col:cs.color}; fonts.set(p, f); }
    const s = node.data;
    for(let i=0;i<s.length;i++){
      const ch = s[i];
      if(/\s/.test(ch)) continue;
      range.setStart(node, i); range.setEnd(node, i+1);
      const r = range.getBoundingClientRect();
      if(!r.width || r.bottom < clip.top + 2 || r.top > clip.bottom - 2) continue;
      out.push({ch, x:r.left + r.width/2, y:r.top + r.height/2, font:f.font, col:f.col});
      if(out.length > 600) return out;
    }
  }
  return out;
}
const accentCol = () => Math.random() < .5 ? C.aqua : C.yellow;                  /* pill L1583 */
function startBurst(kind, container, durMs){                                      /* pill L1584 */
  const o = ensureOver();
  const W = o.w, H = o.h;
  const chars = charsOf(container);
  if(!chars.length) return null;
  const b = {kind, dpr:o.dpr, W, H, t0:nowMs(), dur:durMs || PASTE_MS[kind] || 380, parts:[]};
  if(kind === 'explode'){
    let cx = 0, cy = 0; chars.forEach(c => { cx += c.x; cy += c.y; }); cx /= chars.length; cy /= chars.length;
    for(const c of chars){
      let dx = c.x - cx, dy = c.y - cy; const len = Math.hypot(dx, dy);
      let ang = len < 1 ? Math.random()*Math.PI*2 : Math.atan2(dy, dx);
      ang += (Math.random() - .5)*1.2;
      const v = 90 + Math.random()*170;
      b.parts.push({ch:c.ch, font:c.font, x:c.x, y:c.y, vx:Math.cos(ang)*v, vy:Math.sin(ang)*v*.7 - 50,
        vr:(Math.random() - .5)*14, life:.7 + Math.random()*.3, col: Math.random() < .18 ? accentCol() : c.col});
    }
  } else if(kind === 'dissolve'){
    const [oc, octx] = mk(); oc.width = Math.ceil(W); oc.height = Math.ceil(H);
    octx.fillStyle = '#fff'; octx.textAlign = 'center'; octx.textBaseline = 'middle';
    for(const c of chars){ octx.font = c.font; octx.fillText(c.ch, c.x, c.y); }
    const data = octx.getImageData(0, 0, oc.width, oc.height).data;
    const step = chars.length > 220 ? 3 : 2;
    const cols = new Map(chars.map(c => [c.col, 1]));
    const fg = cols.size ? [...cols.keys()][0] : C.fg;
    let x0 = 1e9, x1 = -1e9, y0 = 1e9, y1 = -1e9;
    for(const c of chars){ x0 = Math.min(x0, c.x - 40); x1 = Math.max(x1, c.x + 40); y0 = Math.min(y0, c.y - 40); y1 = Math.max(y1, c.y + 40); }
    x0 = Math.max(0, x0|0); y0 = Math.max(0, y0|0); x1 = Math.min(oc.width, x1|0); y1 = Math.min(oc.height, y1|0);
    for(let y=y0;y<y1;y+=step) for(let x=x0;x<x1;x+=step){
      if(data[(y*oc.width + x)*4 + 3] > 110){
        b.parts.push({x, y, s:step, vx:(Math.random() - .5)*30, vy:-(30 + Math.random()*70),
          d:(x/W)*.35 + Math.random()*.15, col: Math.random() < .2 ? C.aqua : fg});
      }
    }
  } else if(kind === 'fly'){
    const [oc, octx] = mk(); oc.width = o.cv.width; oc.height = o.cv.height;
    octx.setTransform(o.dpr,0,0,o.dpr,0,0);
    octx.textAlign = 'center'; octx.textBaseline = 'middle';
    let minY = 1e9, maxY = -1e9, cx = 0;
    for(const c of chars){ octx.fillStyle = c.col; octx.font = c.font; octx.fillText(c.ch, c.x, c.y); minY = Math.min(minY, c.y); maxY = Math.max(maxY, c.y); cx += c.x; }
    b.snap = oc; b.cx = cx/chars.length; b.cy = (minY + maxY)/2;
  }
  bursts.push(b); kick();
  return b;
}
const PASTE_MS = {pulse:950, shockwave:650, explode:650, dissolve:520, fly:360, none:200};   /* pill L1557 */
function startShock(cx, cy, R, dur){                                              /* pill L1628 */
  const o = ensureOver();
  const b = {kind:'shock', dpr:o.dpr, t0:nowMs(), dur, cx, cy, R:Math.max(60, R), spd:650/dur};
  bursts.push(b); kick();
  return b;
}
function drawShock(c, b, t, now){                                                 /* pill drawShock L1636-1680 */
  const cx = b.cx, cy = b.cy, R = b.R, SQ = .62;
  const ms = now - b.t0, flashMs = 140/b.spd;
  const fl = Math.max(0, 1 - ms/flashMs);
  if(fl > 0){
    const r0 = 40 + 70*(1 - fl);
    const g = c.createRadialGradient(cx, cy, 0, cx, cy, r0*1.6);
    g.addColorStop(0, 'rgba(255,255,255,' + (.95*fl).toFixed(3) + ')');
    g.addColorStop(.3, rgba(C.yellowRgb, .7*fl));
    g.addColorStop(1, rgba(C.yellowRgb, 0));
    c.save(); c.translate(cx, cy); c.scale(1, SQ); c.translate(-cx, -cy);
    c.fillStyle = g; c.fillRect(cx - r0*1.6, cy - r0*1.6, r0*3.2, r0*3.2);
    c.restore();
  }
  const rings = [{d:0, s:1, a:1}, {d:.16, s:.78, a:.55}];
  for(const rg of rings){
    const lt = (t - rg.d)/(1 - rg.d);
    if(lt <= 0) continue;
    const e = 1 - Math.pow(1 - lt, 2.2);
    const rx = 18 + (R - 18)*e*rg.s;
    const a = (1 - lt)*rg.a;
    const th = 2 + 15*(1 - e);
    c.save();
    c.translate(cx, cy); c.scale(1, SQ);
    const hg = c.createRadialGradient(0, 0, rx*.45, 0, 0, rx);
    hg.addColorStop(0, rgba(C.yellowRgb, 0));
    hg.addColorStop(.82, rgba(C.yellowRgb, .07*a));
    hg.addColorStop(1, rgba(C.fgRgb, .16*a));
    c.fillStyle = hg; c.beginPath(); c.arc(0, 0, rx, 0, Math.PI*2); c.fill();
    c.lineWidth = th*2.4; c.strokeStyle = rgba(C.yellowRgb, .2*a);
    c.beginPath(); c.arc(0, 0, Math.max(1, rx - th*1.2), 0, Math.PI*2); c.stroke();
    c.lineWidth = Math.max(1, th*.45);
    c.strokeStyle = 'rgba(70,225,255,' + (.6*a).toFixed(3) + ')';
    c.beginPath(); c.arc(1.5, 0, rx + 1.5, 0, Math.PI*2); c.stroke();
    c.strokeStyle = 'rgba(255,70,200,' + (.5*a).toFixed(3) + ')';
    c.beginPath(); c.arc(-1.5, 0, Math.max(1, rx - 1.5), 0, Math.PI*2); c.stroke();
    c.lineWidth = Math.max(1.2, th*.4); c.strokeStyle = 'rgba(255,255,255,' + (.95*a).toFixed(3) + ')';
    c.beginPath(); c.arc(0, 0, rx, 0, Math.PI*2); c.stroke();
    c.restore();
  }
}
function drawBursts(now){                                                         /* pill drawBursts L1682-1730 (one shared overlay: no per-burst clear) */
  const c = over.c;
  for(let i=bursts.length-1;i>=0;i--){
    const b = bursts[i];
    const t = (now - b.t0)/b.dur;
    if(t >= 1){ bursts.splice(i,1); continue; }
    c.setTransform(over.dpr,0,0,over.dpr,0,0);
    const ts = (now - b.t0)/1000;
    if(b.kind === 'shock'){ drawShock(c, b, t, now); continue; }
    if(b.kind === 'explode'){
      c.textAlign = 'center'; c.textBaseline = 'middle';
      for(const p of b.parts){
        const lt = t/p.life; if(lt >= 1) continue;
        c.save();
        c.translate(p.x + p.vx*ts, p.y + p.vy*ts + 180*ts*ts);
        c.rotate(p.vr*ts);
        c.globalAlpha = Math.pow(1 - lt, 1.4);
        c.fillStyle = p.col; c.font = p.font;
        c.fillText(p.ch, 0, 0);
        c.restore();
      }
    } else if(b.kind === 'dissolve'){
      for(const p of b.parts){
        const lt = Math.max(0, (t - p.d)/(1 - p.d));
        if(lt >= 1) continue;
        const tt = lt*b.dur/1000*(1 - p.d);
        c.globalAlpha = 1 - lt;
        c.fillStyle = p.col;
        c.fillRect(p.x + p.vx*tt, p.y + p.vy*tt, p.s, p.s);
      }
      c.globalAlpha = 1;
    } else if(b.kind === 'fly'){
      const e = t*t, sc = 1 - .6*e;
      c.globalAlpha = 1 - e;
      c.translate(b.cx, b.cy + (2 - b.cy)*e);
      c.scale(sc, sc);
      c.drawImage(b.snap, -b.cx, -b.cy, b.snap.width/b.dpr, b.snap.height/b.dpr);
      c.globalAlpha = 1;
    }
  }
}

/* ---------------------------------------------------------------- particles + scan sweep (gallery burst/drawOv L341-372; per-frame math scaled to dt) */
function burst(x, y, cols, n, o){
  o = o || {};
  for(let i=0;i<n;i++){
    const a = Math.random()*Math.PI*2, s = (o.sp || 4)*(.3 + Math.random());
    parts.push({x:x + (o.wx ? (Math.random() - .5)*o.wx : 0), y:y + (o.wy ? (Math.random() - .5)*o.wy : 0),
      vx:Math.cos(a)*s + (o.vx || 0), vy:Math.sin(a)*s + (o.vy || 0), g:o.g == null ? .12 : o.g, life:0,
      max:(o.life || 60)*(.6 + Math.random()*.6), col:cols[i % cols.length], sz:(o.sz || 3)*(.5 + Math.random()), sq:o.sq, line:o.line});
  }
  kick();
}
function drawParts(dt){
  if(!parts.length) return;
  const c = over.c, k = Math.min(3, dt*60);
  c.setTransform(over.dpr,0,0,over.dpr,0,0);
  for(const p of parts){
    p.life += k; p.vy += p.g*k; p.x += p.vx*k; p.y += p.vy*k;
    c.globalAlpha = Math.max(0, 1 - p.life/p.max); c.fillStyle = c.strokeStyle = p.col;
    if(p.line){ c.lineWidth = 2; c.beginPath(); c.moveTo(p.x, p.y); c.lineTo(p.x - p.vx*4, p.y - p.vy*4); c.stroke(); }
    else if(p.sq) c.fillRect(p.x, p.y, p.sz, p.sz);
    else { c.shadowBlur = p.sz*3; c.shadowColor = p.col; c.beginPath(); c.arc(p.x, p.y, p.sz, 0, 7); c.fill(); c.shadowBlur = 0; }
  }
  c.globalAlpha = 1;
  for(let i=parts.length-1;i>=0;i--) if(parts[i].life >= parts[i].max) parts.splice(i, 1);
}
function drawScans(now){
  const c = over.c;
  c.setTransform(over.dpr,0,0,over.dpr,0,0);
  for(let i=scans.length-1;i>=0;i--){
    const s = scans[i], k = (now - s.t0)/s.dur;
    if(k > 1){ scans.splice(i, 1); continue; }
    c.globalAlpha = 1 - k*.5;
    const x = s.l + s.w*k;
    const g = c.createLinearGradient(x - 60, 0, x + 4, 0);
    g.addColorStop(0, 'rgba(0,0,0,0)'); g.addColorStop(1, s.col);
    c.fillStyle = g; c.fillRect(x - 60, s.t, 64, s.h);
  }
  c.globalAlpha = 1;
}

/* ---------------------------------------------------------------- text helpers */
function textNodes(el){
  const out = [], w = document.createTreeWalker(el, NodeFilter.SHOW_TEXT); let n;
  while((n = w.nextNode())) if(n.data.trim()) out.push(n);
  return out;
}
const leaf = el => el.children.length === 0;
/* pill STYLES.decode L1378-1400 (aqua tail span); generic elements: scramble every text node (gallery scramble L374) */
function decodeEl(el, dur, g){
  if(leaf(el)){
    const word = el.textContent, n = word.length;
    const a = document.createTextNode(''), b = document.createElement('span');
    b.className = 'scr'; b.style.color = C.aqua; el.textContent = ''; el.append(a, b);
    const t0 = nowMs(); let lastSwap = 0;
    return new Promise(res => {
      const step = now => {
        if(!el.isConnected || (g != null && el._tg !== g)){ res(); return; }
        const p = (now - t0)/dur;
        if(p >= 1 || reduce || !live()){ el.textContent = word; res(); return; }
        const k = Math.max(0, Math.floor(p*n));
        a.data = word.slice(0, k);
        if(now - lastSwap > 45 || b.textContent.length !== n - k){
          let s = ''; for(let j=k;j<n;j++) s += word[j] === ' ' ? ' ' : rs();
          b.textContent = s; lastSwap = now;
        }
        requestAnimationFrame(step);
      };
      requestAnimationFrame(step);
    });
  }
  return Promise.all(textNodes(el).map(node => {
    const word = node.data, n = word.length, t0 = nowMs(); let lastSwap = 0;
    return new Promise(res => {
      const step = now => {
        const p = (now - t0)/dur;
        if(p >= 1 || !node.isConnected || reduce || !live()){ node.data = word; res(); return; }
        if(now - lastSwap > 45){ const k = Math.floor(p*n);
          node.data = word.slice(0, k) + [...word.slice(k)].map(ch => ch === ' ' ? ' ' : rs()).join(''); lastSwap = now; }
        requestAnimationFrame(step);
      };
      requestAnimationFrame(step);
    });
  }));
}
const anim = (el, kf, o) => { try{ return el.animate(kf, o); }catch(e){ return null; } };
const done = a => a ? a.finished.catch(() => {}) : Promise.resolve();
function quickFade(el){ return done(anim(el, [{opacity:1},{opacity:.35},{opacity:1}], {duration:120})); }

/* ---------------------------------------------------------------- titleIn (pill STYLES L1375-1416 + styleMs L1418) */
/* theme ms = the pill's fade length (340 ms at speed 1) -> spd = 340/ms, and every style keeps the pill's ratios. */
/* 0.7.8d: stop a title-in on el at once (⌥ stepping swaps names instantly) */
FX.stopTitle = function(el){ if(!el) return; el._tg = (el._tg||0) + 1;
  for(let i=words.length-1;i>=0;i--) if(words[i].span === el){ endWord(words[i]); words.splice(i, 1); } };
FX.titleIn = function(el, style, ms){
  if(!el) return Promise.resolve();
  style = style || TH.motion.titleIn.style;
  ms = num(ms, num(TH.motion.titleIn.ms, 450));
  if(reduce || !live()) return quickFade(el);
  const spd = 340/Math.max(60, ms);
  const word = el.textContent, n = word.length, g = el._tg = (el._tg||0) + 1, old = () => el._tg !== g;   /* 0.7.8d */
  switch(style){
    case 'fade': {
      const cs = getComputedStyle(el), inl = cs.display === 'inline';
      if(inl) el.style.display = 'inline-block';
      return done(anim(el, [{opacity:0, transform:'translateY(4px)'}, {opacity:1, transform:'none'}], {duration:300/spd, easing:'ease-out'}))
        .then(() => { if(inl) el.style.display = ''; });
    }
    case 'neon': {                                                                /* pill @keyframes wsNeon L154 */
      const fg = getComputedStyle(el).color, bg = TH.colors.bar;
      return done(anim(el, [
        {opacity:0, color:C.yellow, textShadow:`0 0 3px ${C.orange},0 0 9px ${C.orange},0 0 16px ${rgba(C.orangeRgb, .6)}`},
        {opacity:1, color:C.yellow, textShadow:`0 0 3px ${C.orange},0 0 9px ${C.orange},0 0 16px ${rgba(C.orangeRgb, .6)}`, offset:.22},
        {color:fg, textShadow:`0 0 2px ${bg},0 0 4px ${bg},0 0 0 transparent`}], {duration:850/spd, easing:'ease-out'}));
    }
    case 'decode': return decodeEl(el, Math.min(520, 160 + n*45)/spd, g);
    case 'type': {
      if(!leaf(el)) return FX.titleIn(el, 'fade', ms);
      let k = 0; el.textContent = '';   /* 0.7.8c: from blank */
      return new Promise(res => { const id = setInterval(() => {
        if(old()){ clearInterval(id); res(); return; }
        if(!el.isConnected || reduce){ clearInterval(id); el.textContent = word; res(); return; }
        k++; el.textContent = word.slice(0, k);
        if(k >= word.length){ clearInterval(id); res(); }
      }, 26/spd); });
    }
    case 'drop': {                                                                /* pill @keyframes wsDrop L161 */
      if(!leaf(el)) return FX.titleIn(el, 'fade', ms);
      const d = 24/spd, ws = el.style.whiteSpace;
      el.style.whiteSpace = 'nowrap'; el.textContent = '';
      const all = Array.from(word).map((ch, j) => {
        const s = document.createElement('span'); s.style.display = 'inline-block'; s.textContent = ch === ' ' ? ' ' : ch; el.appendChild(s);
        return done(anim(s, [{opacity:0, transform:'translateY(-.75em)'}, {opacity:1, transform:'translateY(.1em)', offset:.6}, {opacity:1, transform:'none'}],
          {duration:420/spd, delay:j*d, easing:'ease-out', fill:'backwards'}));
      });
      return Promise.all(all).then(() => { if(el.isConnected && !old()){ el.textContent = word; el.style.whiteSpace = ws; } });
    }
    case 'glitch': {                                                              /* 0.7.3: RGB split + jitter + char swaps */
      if(!leaf(el)) return FX.titleIn(el, 'fade', ms);
      const tc = TH.colors, a = tc.accent || '#fe8019', b = (TH.shader.colors && TH.shader.colors[0]) || '#8ec07c';
      const G = '!<>-_\\/[]{}=+*^?#░▒▓', dur = 620/spd, t0 = nowMs();
      const k = anim(el, [
        {transform:'translate(0,0) skewX(0)', textShadow:`3px 0 ${a},-3px 0 ${b}`, opacity:0},
        {transform:'translate(-4px,1px) skewX(-8deg)', textShadow:`-5px 0 ${a},5px 0 ${b}`, opacity:1, offset:.15},
        {transform:'translate(3px,-1px) skewX(6deg)', textShadow:`4px 0 ${a},-4px 0 ${b}`, offset:.3},
        {transform:'translate(-2px,0) skewX(0)', textShadow:`-2px 0 ${a},2px 0 ${b}`, clipPath:'inset(40% 0 20% 0)', offset:.45},
        {transform:'translate(1px,0)', textShadow:`1px 0 ${a},-1px 0 ${b}`, clipPath:'inset(0 0 0 0)', offset:.6},
        {transform:'none', textShadow:'none', opacity:1}], {duration:dur, easing:'steps(12,end)'});
      const cs = getComputedStyle(el); const inl = cs.display === 'inline'; if(inl) el.style.display = 'inline-block';
      return new Promise(res => { const id = setInterval(() => {
        const p = (nowMs() - t0)/dur;
        if(old()){ clearInterval(id); res(); return; }
        if(!el.isConnected || p >= .75){ clearInterval(id); el.textContent = word; done(k).then(() => { if(inl) el.style.display = ''; res(); }); return; }
        el.textContent = Array.from(word).map(ch => ch !== ' ' && Math.random() < (1 - p)*.45 ? G[(Math.random()*G.length)|0] : ch).join('');
      }, 40); });
    }
    case 'holo': {
      materialize(el, spd);
      return wait(Math.max(HOLO_MS, PIX_MS)/spd + 40);
    }
    default: return Promise.resolve();
  }
};

/* ---------------------------------------------------------------- play: freshStart / wrapUp kinds */
const center = el => { const r = el.getBoundingClientRect(); return {x:r.left + r.width/2, y:r.top + r.height/2, w:r.width, h:r.height, l:r.left, t:r.top}; };
FX.play = function(kind, el, ms, opts){
  opts = opts || {};
  if(!el) return Promise.resolve();
  ms = num(ms, PASTE_MS[kind] || 650);
  if(reduce || !live()) return quickFade(el);
  const tc = TH.colors, cols = TH.shader.colors.concat([tc.accent, tc.meter]);
  const restore = () => { if(!opts.hold) el.style.visibility = ''; };
  switch(kind){
    case 'pulse':                                                                 /* gallery L367 / L387 */
      return done(anim(el, [{filter:'brightness(1)'}, {filter:'brightness(1.6)', offset:.25}, {filter:'brightness(1)'}], {duration:ms, easing:'cubic-bezier(.3,.6,.2,1)'}));
    case 'shockwave': {                                                           /* pill playShock L1986 */
      const p = center(el);
      startShock(p.x, p.y, num(opts.radius, Math.max(p.w/2 - 4, 360)), ms);
      return wait(ms);
    }
    case 'explode': case 'dissolve': case 'fly': {
      const b = startBurst(kind, el, ms);
      if(!b) return done(anim(el, [{opacity:1}, {opacity:0}], {duration:ms}));
      el.style.visibility = 'hidden';                                             /* pill startBurst L1591 */
      return wait(ms).then(restore);
    }
    case 'warp': {                                                                /* gallery fresh() warp L380 */
      const p = center(el);
      burst(p.x, p.y, cols, 90, {sp:9, g:0, life:28, line:1});
      return done(anim(el, [{transform:'none', filter:'none'}, {transform:'scale(1.06)', filter:'blur(5px) brightness(1.6)', opacity:.3, offset:.4}, {transform:'none', filter:'none', opacity:1}], {duration:ms}));
    }
    case 'scan': {                                                                /* gallery SCAN L385 */
      const p = center(el);
      scans.push({t0:nowMs(), dur:ms, l:p.l, t:p.t, w:p.w, h:p.h, col:tc.accent}); kick();
      return wait(ms);
    }
    case 'confetti': {                                                            /* gallery L384 */
      const p = center(el);
      burst(p.x, p.y - 10, cols, 160, {sp:8, vy:-5, g:.22, life:90, sz:4, sq:1});
      return wait(ms);
    }
    case 'decode': return decodeEl(el, ms);
    default: return Promise.resolve();
  }
};

/* ---------------------------------------------------------------- needs-you (gallery .ny-* L71-82, as Web Animations) */
function nyStop(el){
  const e = nyMap.get(el); if(!e) return;
  e.anims.forEach(a => { try{ a.cancel(); }catch(_){} });
  if(e.ring) e.ring.remove();
  if(e.pos != null) el.style.position = e.pos;
  if(e.shadow != null) el.style.boxShadow = e.shadow;
  e.anims = []; e.ring = null; e.pos = null; e.shadow = null;
}
function nyStart(el, e){
  const s = e.style, sp = num(e.speed, 1), alert = TH.colors.alert, glow = TH.alertGlow;
  const inf = {iterations:Infinity};
  if(reduce){
    if(s === 'glow' || s === 'ring' || s === 'shock'){ e.shadow = el.style.boxShadow;
      el.style.boxShadow = `0 0 0 1px ${alert},0 0 ${glow}px ${rgba(hex2rgb(alert), .6)}`; }
    return;
  }
  const add = a => { if(a){ e.anims.push(a); if(!live()) a.pause(); } };
  if(s === 'blink'){
    const dot = el.querySelector('.dot') || el;
    add(anim(dot, [{opacity:1}, {opacity:1, offset:.5}, {opacity:0, offset:.5}, {opacity:0}], Object.assign({duration:sp*1000}, inf)));
  } else if(s === 'pulse'){
    add(anim(el, [{transform:'scale(1)', filter:'brightness(1)'}, {transform:'scale(1.05)', filter:'brightness(1.25)'}, {transform:'scale(1)', filter:'brightness(1)'}],
      Object.assign({duration:sp*1200, easing:'ease-in-out'}, inf)));
  } else if(s === 'glow'){
    const base = getComputedStyle(el).boxShadow;
    const b0 = base && base !== 'none' ? base : `0 0 0 1px ${alert}`;
    add(anim(el, [{boxShadow:b0}, {boxShadow:`0 0 0 1px ${alert},0 0 ${glow*2.4}px ${rgba(hex2rgb(alert), .85)}`}, {boxShadow:b0}],
      Object.assign({duration:sp*1600, easing:'ease-in-out'}, inf)));
  } else if(s === 'ring' || s === 'shock'){
    if(getComputedStyle(el).position === 'static'){ e.pos = el.style.position; el.style.position = 'relative'; }
    const r = document.createElement('span');
    r.className = 'fx-ny-ring'; r.setAttribute('aria-hidden', 'true');
    const st = r.style; st.position = 'absolute'; st.inset = '-2px'; st.borderRadius = 'inherit'; st.pointerEvents = 'none';
    st.border = (s === 'shock' ? 3 : 2) + 'px solid ' + alert; st.boxSizing = 'border-box';
    el.appendChild(r); e.ring = r;
    if(s === 'ring') add(anim(r, [{opacity:.9, transform:'scale(1)'}, {opacity:0, transform:'scale(1.35,1.9)'}], Object.assign({duration:sp*1400, easing:'ease-out'}, inf)));
    else {
      add(anim(r, [{opacity:1, transform:'scale(1)'}, {opacity:0, transform:'scale(1.7,3)', offset:.6}, {opacity:0, transform:'scale(1.7,3)'}], Object.assign({duration:2400, easing:'cubic-bezier(.2,.7,.2,1)'}, inf)));
      add(anim(el, [{filter:'brightness(1.7)'}, {filter:'brightness(1.7)', offset:.04}, {filter:'none', offset:.12}, {filter:'none'}], Object.assign({duration:2400}, inf)));
    }
  }
}
FX.needsYou = function(el, style, speed){
  if(!el) return;
  nyStop(el);
  if(!style || style === 'off'){ nyMap.delete(el); return; }
  const e = {style, speed:num(speed, num(TH.motion.needsYou.speed, 1)), anims:[], ring:null, pos:null, shadow:null};
  nyMap.set(el, e);
  nyStart(el, e);
};
function nyRestartAll(){ for(const [el, e] of nyMap){ if(!el.isConnected){ nyStop(el); nyMap.delete(el); continue; } nyStop(el); nyStart(el, e); } }
function nyPause(p){ for(const e of nyMap.values()) e.anims.forEach(a => { try{ p ? a.pause() : a.play(); }catch(_){} }); }

/* ---------------------------------------------------------------- public state setters */
FX.setTheme = function(T){
  TH = normTheme(T);
  setPal(palFromTheme(TH));
  C.aquaRain = [247,247,247];
  for(const h of hosts){ h.slots = null; h.glDirty = true; h.rainDirty = true; }
  nyRestartAll();
  refresh();
};
FX.setPalette = function(p){ setPal(Object.assign({}, C, p || {})); };
FX.setVisible = function(v){
  v = !!v; if(v === visible) return;
  visible = v; onLive();
};
function onLive(){
  if(!live()){
    stopLoop();
    bursts.length = 0; parts.length = 0; scans.length = 0; streaks.length = 0;
    for(const wd of words) endWord(wd); words.length = 0;
    clearOver();
    nyPause(true);
  } else { nyPause(false); refresh(); }
}
FX.setReduce = function(r){
  r = !!r; if(r === reduce) return;
  reduce = r;
  if(reduce){ stopLoop(); bursts.length = 0; parts.length = 0; scans.length = 0; streaks.length = 0; for(const wd of words) endWord(wd); words.length = 0; clearOver(); }
  nyRestartAll();
  refresh();
};
FX.stats = function(){
  return {frames, drawMs, running:!!(raf || tid), schedules, hosts:hosts.map(h => ({area:h.area, yOffset:h.yOffset, w:h.w, h:h.h, dpr:h.dpr, gl:!!h.gl, shader:shaderOn(h), rain:rainOn(h)})),
    visible, docHidden, reduce, theme:TH.id, live:{bursts:bursts.length, parts:parts.length, words:words.length, streaks:streaks.length, scans:scans.length}};
};
FX._theme = () => TH;

C.aquaRain = [247,247,247];     /* gallery rain near-layer white (L238 mix(green, .97)) */
if(typeof document !== 'undefined'){
  document.addEventListener('visibilitychange', () => { docHidden = document.visibilityState === 'hidden'; onLive(); });
  root.addEventListener('resize', () => { if(over) ensureOver(); });
}
root.SW1FX = FX;
})(typeof window !== 'undefined' ? window : this);
