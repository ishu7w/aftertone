// The five lyric styles of the app, drawn on a canvas. Every picture depends only on the time in the song, so scrolling can run them in both directions.
{
const { clamp, mix, canvas } = AT, WORD = AT.colors.WORD, SANS = 'system-ui, -apple-system, "Segoe UI", sans-serif', MONO = 'ui-monospace, "SF Mono", Menlo, Consolas, monospace';
const rgba = (c, a) => `rgba(${c[0]},${c[1]},${c[2]},${a})`;
// SwiftUI spring(response:dampingFraction:) from 0 to 1
function spring(t, response, z) { if (t <= 0) return 0; const w = 2 * Math.PI / response; if (z >= 1) return 1 - Math.exp(-w * t) * (1 + w * t); const d = w * Math.sqrt(1 - z * z); return 1 - Math.exp(-z * w * t) * (Math.cos(d * t) + z * w / d * Math.sin(d * t)); }
const bez = (x1, y1, x2, y2) => k => { if (k <= 0) return 0; if (k >= 1) return 1; let u = k; const f = (a, b, u) => 3 * a * u * (1 - u) ** 2 + 3 * b * u * u * (1 - u) + u ** 3; for (let i = 0; i < 6; i++) { const e = f(x1, x2, u) - k, d = 3 * x1 * (1 - u) ** 2 + 6 * (x2 - x1) * u * (1 - u) + 3 * (1 - x2) * u * u; u = clamp(u - e / Math.max(d, 1e-4)); } return f(y1, y2, u); };
const easeOut = bez(0, 0, .58, 1), easeInOut = bez(.42, 0, .58, 1);
// Changes over time. Each one starts from where the last had got to.
const sp = (t, to, d = .5, bounce = 0, delay = 0) => ({ t: t + delay, s: t, to, k: a => spring(a, d, 1 - bounce) }), eo = (t, to, d, delay = 0) => ({ t: t + delay, s: t, to, k: a => easeOut(a / d) }), fade = (t, to, d = .3, delay = 0) => ({ t: t + delay, s: t, to, k: a => easeInOut(a / d) });
function run(v, events, t) { let e0 = null, from = v; const at = (e, t) => t <= e.t ? from : from + (e.to - from) * e.k(t - e.t); for (const e of events) { if (e.s > t) break; if (e0) from = at(e0, e.s); e0 = e; } return e0 ? at(e0, t) : v; }

// When each word starts and ends, and the breaks between verses.
const syll = w => Math.max(1, (w.toLowerCase().match(/[aeiouy]+/g)?.length ?? 1) - (/[^l e]e$/i.test(w) && (w.match(/[aeiouy]+/gi)?.length ?? 1) > 1 ? 1 : 0));
function score(T) { const S = T.lyrics, out = [], BAR = T.beat * 4; if (S[0].t > .5) out.push({ pause: true, text: '', start: 0, end: S[0].t, words: [] });
  S.forEach((l, i) => { const next = S[i + 1]?.t ?? T.duration, end = Math.min(next, l.t + BAR), last = l.words.at(-1), sung = Math.min(end, last.t + .35 + .3 * syll(last.w)); out.push({ text: l.text, start: l.t, end, words: l.words.map((w, k) => ({ text: w.w, start: w.t, end: l.words[k + 1]?.t ?? sung })) });
    if (next - end > 1.5) out.push({ pause: true, text: '', start: end, end: next, words: [] }); }); return out; }

const SPREAD = .69 + .35 * .52;
function starLayout(words) { // the constellation the app draws for these words
  const count = words.length, phrase = [...words[0]].reduce((a, c) => a * 31 + c.codePointAt(0), 0), variant = phrase % 16; let seed = (Math.imul(variant + 1, 747796405) + count) >>> 0;
  const rnd = () => { seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0; return (seed >>> 8) / 16777216; }, w = Math.min(.59, .13 + count * .049), h = Math.min(.29, .13 + count * .016), cols = Math.max(2, (count + 1) >> 1), p = [];
  for (let i = 0; i < count; i++) { const x = ((i >> 1) + (rnd() - .5) * .64) / (cols - 1) - .5, y = (i % 2 ? .5 : -.5) * (.43 + .57 * rnd()); p.push([x * w, y * h]); }
  for (let i = 0; i < count - 1; i++) if (rnd() < .56) [p[i], p[i + 1]] = [p[i + 1], p[i]];
  const mid = k => (Math.min(...p.map(q => q[k])) + Math.max(...p.map(q => q[k]))) / 2, cx = mid(0), cy = mid(1), c = p.map(q => [q[0] - cx, q[1] - cy]), diag = [];
  for (let e = 3; e < count; e++) { if (e % 2 && e !== 3) continue; let best = -1, bd = 9; for (let k = Math.max(0, e - 4); k <= e - 2; k++) { const d = Math.hypot(c[k][0] - c[e][0], c[k][1] - c[e][1]); if (d < bd) { bd = d; best = k; } } diag.push([best, e]); }
  return { pts: c, diag }; }

AT.spring = spring;
AT.Words = class {
  constructor(T) { this.lines = score(T); this.sung = this.lines.filter(l => !l.pause); this.order = this.sung.flatMap((l, i) => l.words.map(w => ({ ...w, line: i }))); this.pairs = []; for (let i = 0; i < this.sung.length; i += 2) { let a = this.sung[i], b = this.sung[i + 1]; this.pairs.push([a, b].filter(Boolean)); }
    // the verse about windows and stars shares one constellation, so the pairs start on the second line
    this.pairs = [[0], [1, 2], [3, 4], [5, 6], [7], [8, 9], [10, 11], [12, 13]].map(p => p.map(i => this.sung[i]).filter(Boolean)).filter(p => p.length); this.mx = canvas(8, 8).getContext('2d'); this.scratch = canvas(8, 8); this.sheet = canvas(8, 8); this.resize(1440, 900, 2); }
  resize(w, h, res) { if (this.W === w && this.H === h && this.res === res) return; this.W = w; this.H = h; this.res = res; this.pics = {}; this.m = {}; this.sky = null; this.maps = {}; }
  draw(x, t, style, alpha = 1) { if (alpha <= .003) return; x.save(); x.globalAlpha = alpha; x.textAlign = 'center'; x.textBaseline = 'alphabetic';
    const rest = style === 'Lines' ? 0 : this.rest(t); // in a break the other styles make room for three dots
    if (rest > .003) { const l = this.lines.find(l => l.pause && t < l.end && t >= l.start - 1); if (l) { x.save(); x.translate(this.W / 2, this.H / 2); this.dots(x, t, Math.min(20, this.H * .02), WORD, l, rest); x.restore(); } } x.globalAlpha = alpha * (1 - rest);
    ({ Lines: this.column, 'Big Words': this.big, Lens: this.lens, Stars: this.stars, Terminal: this.terminal })[style].call(this, x, t); x.restore(); }
  rest(t) { for (const l of this.lines) if (l.pause && t >= l.start && t < l.end) return AT.smooth(l.start + .5, l.start + 1.1, t) * (1 - AT.smooth(l.end - .35, l.end - .05, t)); return 0; }
  face(x, size, w, fam = SANS) { x.font = `${w} ${size}px ${fam}`; if ('letterSpacing' in x) x.letterSpacing = size > 60 ? -size * .012 + 'px' : '0px'; }
  size(text, size, w, fam) { const k = text + size + w; if (this.m[k]) return this.m[k]; const x = this.mx; this.face(x, size, w, fam); const up = size * .952, down = size * .241; return this.m[k] = { w: x.measureText(text).width, up, down, h: up + down, base: (up - down) / 2, to: n => (n ? (this.face(x, size, w, fam), x.measureText(text.slice(0, n)).width) : 0) }; }
  text(x, text, size, w, color, cy = 0, fam) { this.face(x, size, w, fam); x.fillStyle = color; x.fillText(text, 0, cy + this.size(text, size, w, fam).base); }
  // a soft copy of a line. The blur is a shadow whose letters are out of the picture, because Safari has no canvas filters
  blurred(text, size, w, color, blur, res) { const k = text + size + blur + color + res; if (this.pics[k]) return this.pics[k]; const m = this.size(text, size, w), pad = Math.ceil(size * .14 + blur * 2.6), pw = Math.ceil(m.w) + pad * 2, ph = Math.ceil(m.h) + pad * 2, c = canvas(Math.ceil(pw * res), Math.ceil(ph * res)), x = c.getContext('2d'); x.shadowColor = color; x.shadowBlur = blur * res * 2; x.shadowOffsetX = pw * res * 2; x.scale(res, res); x.textAlign = 'center'; this.face(x, size, w); x.fillStyle = '#000'; x.fillText(text, pw / 2 - pw * 2, ph / 2 + m.base); return this.pics[k] = { c, w: pw, h: ph }; }
  dots(x, t, size, color, line, on) { const share = Math.max(.2, (line.end - line.start - .6) / 3); x.save(); x.globalAlpha *= on; for (let i = 0; i < 3; i++) { const k = clamp((t - line.start - share * i) / share); x.fillStyle = rgba(color, mix(.22, 1, k)); x.beginPath(); x.arc((i - 1) * size * 1.9, 0, size / 2 * mix(.86, 1.08, k), 0, 7); x.fill(); } x.restore(); }

  column(x, t) { // Lines
    const { W, H, lines: Ls } = this, lead = .16, font = Math.min(82, W / 12.5, H * .086), gap = H * .062, tall = l => l.pause ? font * .7 : font * 1.2, at = s => { let i = 0; Ls.forEach((l, k) => { if (s + lead >= l.start) i = k; }); return i; };
    const place = (k, a) => { let y = H / 2; const d = k > a ? 1 : -1; for (let i = a; i !== k; i += d) y += d * ((tall(Ls[i]) + tall(Ls[i + d] ?? Ls[i])) / 2 + gap); return y; }, a1 = at(t), level = d => ({ 0: 1, 1: .42, '-1': .30, 2: .17 })[d] ?? 0;
    for (let k = Math.max(0, a1 - 3); k <= Math.min(Ls.length - 1, a1 + 2); k++) { const born = Math.max(0, k - 2), first = k <= 2, was = k === 0, steps = []; for (let a = first ? 1 : born; a <= a1; a++) steps.push(a);
      const y0 = place(k, first ? 0 : born - 1), T = a => Ls[a].start - lead, wait = a => .032 * Math.max(0, k - a + 1);
      const y = run(y0, steps.map(a => sp(T(a), place(k, a), .52, .06, wait(a))), t), s = run(was ? 1 : .94, steps.map(a => sp(T(a), a === k ? 1 : .94, .52, 0, wait(a))), t), al = run(first ? level(k) : 0, steps.map(a => fade(T(a), level(k - a), .34, k > a ? wait(a) : 0)), t); const seen = al * (1 - AT.smooth(H * .74, H * .82, y)); if (seen <= .003) continue;
      x.save(); x.translate(W / 2, y); x.scale(s, s); x.globalAlpha *= seen; const l = Ls[k];
      if (l.pause) { this.dots(x, t, font * .24, [255, 255, 255], l, run(was ? 1 : 0, steps.map(a => fade(T(a), a === k ? 1 : 0, a === k ? .4 : .2)), t)); x.restore(); continue; }
      const sharp = run(0, steps.map(a => fade(T(a), a === k ? .36 : 0, .3)), t), soft = run(1, steps.map(a => fade(T(a), a === k ? 0 : 1, .3)), t), lit = run(0, steps.map(a => fade(T(a), a === k ? 1 : 0, a === k ? .12 : .34)), t), g = x.globalAlpha;
      if (soft > .003) { const q = this.blurred(l.text, font, 700, '#fff', font * .045, this.res); x.globalAlpha = g * soft; x.drawImage(q.c, -q.w / 2, -q.h / 2, q.w, q.h); } if (sharp > .003) { x.globalAlpha = g * sharp; this.text(x, l.text, font, 700, '#fff'); }
      if (lit > .003) { x.globalAlpha = g * lit; this.sweep(x, l, font, t); } x.restore(); } }
  sweep(x, l, font, t) { // letters light up from the left, under a soft edge that follows the voice
    const m = this.size(l.text, font, 700), halo = this.blurred(l.text, font, 700, rgba(WORD, 1), font * .34, .5), res = this.res, c = this.scratch, cw = Math.ceil(halo.w * res), ch = Math.ceil(halo.h * res); if (c.width < cw) c.width = cw; if (c.height < ch) c.height = ch; const y = c.getContext('2d'), edge = font * .9, inset = (halo.w - m.w) / 2;
    let n = 0; const from = l.words.map(w => { const a = l.text.indexOf(w.text, n); n = a + w.text.length; return inset + m.to(a); }), last = l.words.at(-1), P = [...from, inset + m.w + edge / 2], Q = [...l.words.map(w => w.start), last.end]; let i = 0; while (i < P.length - 2 && t >= Q[i + 1]) i++;
    const at = t >= last.end ? halo.w + edge : mix(P[i], P[i + 1], clamp((t - Q[i]) / (Q[i + 1] - Q[i])));
    y.resetTransform(); y.globalCompositeOperation = 'source-over'; y.clearRect(0, 0, c.width, c.height); y.save(); y.scale(res, res); y.globalAlpha = .5; y.drawImage(halo.c, 0, 0, halo.w, halo.h); y.globalAlpha = 1; y.textAlign = 'center'; y.translate(halo.w / 2, halo.h / 2); this.text(y, l.text, font, 700, '#fff'); y.translate(-halo.w / 2, -halo.h / 2);
    y.globalCompositeOperation = 'destination-in'; const g = y.createLinearGradient(at - edge / 2, 0, at + edge / 2, 0); for (const [p, a] of [[0, 1], [.3, .72], [.7, .28], [1, 0]]) g.addColorStop(p, `rgba(0,0,0,${a})`); y.fillStyle = g; y.fillRect(0, 0, c.width, c.height); y.restore(); x.drawImage(c, 0, 0, cw, ch, -halo.w / 2, -halo.h / 2, cw / res, ch / res); }

  lens(x, t) { this.big(x, t, true); }
  big(x, t, lens = false) { // Big Words and Lens
    const { W, H, order: O } = this, lead = .07, font = Math.min(W * (W < 600 ? .21 : .16), H * .27), at = s => { let i = 0; O.forEach((w, k) => { if (s + lead >= w.start) i = k; }); return i; }, c1 = at(t), reach = font * .83 + H * .02;
    const far = s => reach * (s === 0 ? 0 : Math.abs(s) === 1 ? 1 : 1.45) * Math.sign(s), level = s => s === 0 ? 1 : s === -1 ? .5 : s === 1 ? (lens ? 1 : .8) : 0, near = s => Math.max(-2, Math.min(2, s)), items = [];
    for (let i = Math.max(0, c1 - 2); i <= Math.min(O.length - 1, c1 + 1); i++) { const first = i <= 1, m = this.size(O[i].text, font, 900), fit = Math.min(1, W * .84 / m.w), rest = Math.min(.38, W * .5 / m.w), J = []; for (let j = first ? 1 : i - 1; j <= c1; j++) { const len = O[j].end - O[j].start; J.push({ t: O[j].start - lead, s: near(i - j), pace: Math.min(.46, Math.max(.2, len * 1.1)) }); }
      const b = e => e.s === 0 && e.pace > .3 ? .18 : 0, spr = (v0, f) => run(v0, J.map(e => sp(e.t, f(e.s), e.pace, b(e))), t), v = first ? i : 2, out = s => s > 0 ? 0 : 1;
      const it = { i, y: spr(far(v), far), s: spr(v === 0 ? fit : rest, s => s === 0 ? fit : rest), turn: lens ? spr(Math.sign(v) * .62, s => Math.sign(s) * .62) : 0, a: run(first ? level(v) : 0, J.map(e => fade(e.t, level(e.s), Math.abs(e.s) > 1 ? Math.min(.24, e.pace) : Math.min(.2, Math.max(.08, e.pace * .6)))), t), main: run(out(v), J.map(e => fade(e.t, out(e.s), .14)), t), chip: lens ? run(v > 0 ? 1 : 0, J.map(e => fade(e.t, e.s > 0 ? 1 : 0, .16)), t) : 0, m, breath: 1 };
      const len = O[i].end - O[i].start, begun = O[i].start - lead; if (i === c1 && len > .45) it.breath = 1 + .045 * clamp((t - begun) / len); items.push(it); }
    items.sort((a, b) => (a.i === c1) - (b.i === c1)); for (const q of items) { if (q.a <= .003) continue; const word = O[q.i].text;
      x.save(); x.globalAlpha *= q.a; const s = q.s * q.breath; x.translate(W / 2, H / 2 + q.y); x.scale(s, s * Math.cos(q.turn)); const g = x.globalAlpha;
      if (q.chip > .003) { x.globalAlpha = g * q.chip; x.fillStyle = rgba(WORD, 1); x.beginPath(); x.roundRect(-(q.m.w + font * .34) / 2, -q.m.h * .51, q.m.w + font * .34, q.m.h * 1.02, font * .1); x.fill(); } if (q.main < .997) { x.globalAlpha = g * (1 - q.main); this.text(x, word, font, 900, lens ? '#000' : '#fff'); } if (q.main > .003) { x.globalAlpha = g * q.main; this.text(x, word, font, 900, rgba(WORD, 1)); } x.restore(); } }

  terminal(x, t) {
    const { W, H, sung: Ls } = this, lead = .03, large = Math.min(48, H * .078, W / 17), small = large * .625, at = s => { let i = 0; Ls.forEach((l, k) => { if (s + lead >= l.start) i = k; }); return i; }, a1 = at(t), y = s => H / 2 + (s === 0 ? large * .6 : -(large * .55 + small * 1.7 * (s - 1))), level = s => [1, .62, .3][s] ?? 0; x.textAlign = 'left';
    for (let k = Math.max(0, a1 - 3); k <= a1; k++) { const J = []; for (let a = k; a <= a1; a++) J.push({ t: Ls[a].start - lead, s: a - k }); const l = Ls[k];
      const text = '// ' + l.words.map(w => w.text).join('·'), m = this.size(text, large, 800, MONO), adv = m.w / text.length, py = run(H / 2 + large * 1.4, J.map(e => sp(e.t, e.s > 2 ? H / 2 - large * 3.4 : y(e.s), e.s > 2 ? .4 : .36)), t), sc = run(1, J.map(e => sp(e.t, e.s ? small / large : 1, .36)), t), al = run(0, J.map(e => fade(e.t, level(e.s), e.s ? .25 : .05)), t);
      let letters = text.length, done = 0; if (k === a1) { let n = 3; const steps = [[l.start, 3]]; l.words.forEach((w, i) => { if (i) n++; const each = Math.min(.045, Math.max(.008, (w.end - w.start) * .7 / w.text.length)); for (let q = 0; q < w.text.length; q++) steps.push([w.start + each * q, ++n]); }); letters = 3; for (const [s, c] of steps) if (t >= s) letters = c; done = t - steps.at(-1)[0] - .02; }
      x.save(); x.globalAlpha *= al; x.translate(W / 2, py); x.scale(sc, sc); this.face(x, large, 800, MONO); x.fillStyle = rgba(WORD, 1); x.fillText(text.slice(0, letters), -m.w / 2, m.base); x.restore();
      if (k === a1 && (done < 0 || done % .9 < .45)) { x.fillStyle = rgba(WORD, .85); x.fillRect(W / 2 - m.w / 2 + letters * adv + large * .1, H / 2 + large * .6 - large * .52, large * .55, large * 1.04); } } }

  stars(x, t) {
    const { W, H } = this, lead = .06; let n = 0; this.pairs.forEach((p, i) => { if (t + lead + .35 >= p[0].start) n = i; }); const words = this.pairs[n].flatMap(l => l.words), slim = W < 600, unit = slim ? W * .0165 : Math.min(W * .011, H * .019), born = words[0].start - lead, tint = WORD, u = unit;
    if (!this.sky) { const w = Math.floor(W * 1.12), h = Math.floor(H * 1.12), c = canvas(w * this.res, h * this.res), y = c.getContext('2d'); y.scale(this.res, this.res); let seed = 20260721; const rnd = () => { seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0; return (seed >>> 8) / 16777216; }; for (let i = 0; i < 190; i++) { const b = rnd(), r = (.5 + b * b * 1.2) * Math.max(.5, h / 1100), k = rnd() * .8; y.fillStyle = rgba(tint.map(q => Math.round(mix(q, 255, k))), .16 + .5 * b * b); const px = rnd() * w, py = rnd() * h; y.beginPath(); y.arc(px + r, h - py - r, r, 0, 7); y.fill(); } this.sky = c; }
    const turn = n * 1.7 + 2.399, was = (n - 1) * 1.7 + 2.399, go = spring(t - born, 2.4, 1), ox = mix(n ? Math.cos(was) : 0, Math.cos(turn), go), oy = mix(n ? Math.sin(was) : 0, Math.sin(turn), go); x.drawImage(this.sky, -W * .06 + ox * W * .035, -H * .06 - oy * H * .035, W * 1.12, H * 1.12);
    const map = this.maps[n] ??= (() => { const { pts, diag } = starLayout(words.map(q => q.text)); return { diag, P: pts.map(([a, b]) => [W * (.5 + a * SPREAD * (slim ? 1.25 : 1)), H * (.46 + b * SPREAD * (slim ? 1.3 : 1))]) }; })(), { P, diag } = map;
    const next = this.pairs[n + 1]?.[0].start ?? 1e9, leave = 1 - easeInOut((t - (next - .42)) / .3); if (t < born || leave <= 0) return;
    let act = 0; words.forEach((q, k) => { if (t + lead >= q.start) act = k; }); const T = k => words[k].start - lead, len = k => words[k].end - words[k].start;
    x.save(); x.globalAlpha *= easeInOut((t - born) / .25) * leave; x.lineCap = 'round';
    const link = (a, b, at, d, wait) => { const k = easeOut((t - at - wait) / d); if (k <= 0) return; x.beginPath(); x.moveTo(...P[a]); x.lineTo(mix(P[a][0], P[b][0], k), mix(P[a][1], P[b][1], k)); x.strokeStyle = rgba(tint, .12); x.lineWidth = Math.max(1.8, u * .47); x.stroke(); x.strokeStyle = rgba(tint, .51); x.lineWidth = Math.max(.5, u * .13); x.stroke(); };
    for (let k = 0; k <= act && k + 1 < words.length; k++) link(k, k + 1, T(k), Math.min(.34, len(k) * .8), Math.min(.06, len(k) * .15)); for (const [a, b] of diag) if (b <= act) link(a, b, T(b), .5, 0);
    for (const k of [...words.keys()].filter(k => k <= act + 1).sort((a, b) => (a === act) - (b === act))) { const E = { layer: [], glow: [], gs: [], core: [], rays: [], lab: [], la: [], ly: [], ring: [], ra: [] }, add = (o) => { for (const n in o) E[n].push(o[n]); }, small = slim ? .46 : .33;
      if (k > 0) { const s = T(k - 1), l = len(k - 1), w = Math.min(.12, l * .3); add({ layer: fade(s, 1, Math.min(.3, l * .7), w), glow: fade(s, .4, .3), core: sp(s, .43, .42, .45, w), rays: sp(s, .075, .4, 0, w), lab: sp(s, small, .4, .15, w), la: fade(s, .6, .2), ly: sp(s, 1.3, .4) }); }
      if (k <= act) { const s = T(k), q = Math.min(.5, Math.max(.22, len(k) * 1.2)); add({ layer: fade(s, 1, .08), glow: fade(s, 1, .12), gs: sp(s, 1.25, q, .2), core: sp(s, 1, q, .35), rays: sp(s, 1, q * 1.1, .1), la: fade(s, 1, .08), lab: sp(s, 1, q, .2), ly: sp(s, 2.7, q), ra: fade(s, .8, .08), ring: sp(s, 1, q * 1.2, .1) }); }
      if (k < act) { const s = T(k + 1); add({ layer: fade(s, 1, .1), glow: fade(s, .5, .5), gs: sp(s, 1, .5), core: sp(s, .43, .5), rays: sp(s, .075, .55), la: fade(s, .6, .35), lab: sp(s, small, .5), ly: sp(s, 1.3, .5), ring: eo(s, 1.5, .5), ra: fade(s, 0, .42) }); }
      const v = (n, v0) => run(v0, E[n], t), al = v('layer', 0); if (al <= .003) continue; x.save(); x.globalAlpha *= al; x.translate(...P[k]); const g0 = x.globalAlpha;
      const gr = Math.max(.01, u * 3.4 * v('gs', 1)), g = x.createRadialGradient(0, 0, 0, 0, 0, gr); for (const [p, a] of [[0, .62], [.25, .34], [.55, .10], [1, 0]]) g.addColorStop(p, rgba(tint, a)); x.globalAlpha = g0 * v('glow', 0); x.fillStyle = g; x.beginPath(); x.arc(0, 0, gr, 0, 7); x.fill(); x.globalAlpha = g0;
      const R = u * 18, rs = Math.max(.001, v('rays', .02)); for (let q = 0; q < 2; q++) { x.save(); x.scale(rs, rs); x.rotate(q * Math.PI / 2); const h = x.createLinearGradient(-R, 0, R, 0); for (const [p, a] of [[0, 0], [.3, .26], [.5, 1], [.7, .26], [1, 0]]) h.addColorStop(p, rgba(tint, a)); x.fillStyle = h; x.beginPath(); x.moveTo(-R, 0); x.quadraticCurveTo(0, 1.9, R, 0); x.quadraticCurveTo(0, -1.9, -R, 0); x.fill(); x.restore(); }
      const ra = v('ra', 0); if (ra > .003) { const s = Math.max(.01, v('ring', .35)); x.globalAlpha = g0 * ra; x.strokeStyle = rgba(tint, 1); x.lineWidth = Math.max(.6, u * .16) * s; x.beginPath(); x.arc(0, 0, u * 3.6 * s, 0, 7); x.stroke(); x.globalAlpha = g0; }
      const cr = Math.max(.01, u * 1.15 * v('core', .1)); x.fillStyle = rgba(tint.map(q => Math.round(mix(q, 255, .35))), 1); x.beginPath(); x.moveTo(0, -cr); for (const [ex, ey] of [[cr, 0], [0, cr], [-cr, 0], [0, -cr]]) x.quadraticCurveTo(0, 0, ex, ey); x.fill();
      const ls = v('lab', .2), m = this.size(words[k].text, u * 4.5, 900); x.globalAlpha = g0 * v('la', 1); x.translate(0, u * v('ly', .9)); x.scale(ls, ls); this.face(x, u * 4.5, 900); x.fillStyle = rgba(tint, 1); x.fillText(words[k].text, 0, m.up); x.restore(); }
    x.restore(); }
};
}
