// The album cover: paper ridges and a low sun, drawn in code. The same ridges are the landscape of the page.
window.AT = {}; {
const clamp = (x, a = 0, b = 1) => Math.min(b, Math.max(a, x)), mix = (a, b, k) => a + (b - a) * k, smooth = (a, b, x) => { const k = clamp((x - a) / (b - a)); return k * k * (3 - 2 * k); };
const canvas = (w, h) => { const c = document.createElement('canvas'); c.width = w; c.height = h; return c; };
const PTS = [ // ridge outlines in cover coordinates, back to front, extended past the frame for the window view
  [[-1.5,.63],[-1.2,.56],[-.9,.61],[-.6,.55],[-.3,.62],[0,.62],[.12,.60],[.22,.62],[.32,.60],[.45,.585],[.52,.55],[.58,.50],[.66,.475],[.725,.438],[.77,.46],[.82,.52],[.88,.53],[.94,.555],[1.0,.565],[1.12,.53],[1.25,.565],[1.4,.60],[1.7,.55],[2.0,.60],[2.5,.58]],
  [[-1.5,.60],[-1.1,.64],[-.8,.58],[-.5,.63],[-.2,.60],[0,.64],[.10,.61],[.22,.555],[.31,.612],[.38,.585],[.44,.60],[.54,.535],[.62,.58],[.69,.63],[.76,.72],[.9,.76],[1.05,.70],[1.2,.62],[1.35,.59],[1.5,.64],[1.8,.60],[2.1,.65],[2.5,.62]],
  [[-1.5,.68],[-1.2,.62],[-.9,.67],[-.6,.61],[-.35,.66],[-.15,.61],[.04,.582],[.11,.605],[.17,.625],[.22,.69],[.28,.76],[.4,.82],[.55,.82],[.7,.76],[.83,.70],[.90,.635],[.97,.58],[1.06,.605],[1.18,.67],[1.3,.70],[1.45,.65],[1.6,.62],[1.9,.68],[2.5,.64]],
  [[-1.5,.72],[-1.2,.77],[-.9,.70],[-.6,.76],[-.3,.71],[0,.78],[.1,.84],[.2,.86],[.32,.80],[.40,.74],[.46,.705],[.53,.725],[.59,.71],[.67,.762],[.75,.72],[.82,.722],[.90,.70],[.95,.745],[1.02,.81],[1.15,.84],[1.3,.77],[1.45,.73],[1.6,.78],[1.9,.72],[2.5,.77]],
  [[-1.5,.82],[-1.2,.75],[-.9,.81],[-.6,.76],[-.3,.84],[0,.85],[.08,.835],[.15,.862],[.24,.79],[.31,.765],[.385,.728],[.44,.77],[.52,.84],[.62,.94],[.72,.99],[.9,.97],[1.05,.93],[1.2,.86],[1.35,.81],[1.5,.85],[1.8,.79],[2.1,.85],[2.5,.82]],
  [[-1.5,.90],[-1.2,.95],[-.9,.88],[-.6,.94],[-.3,.86],[-.1,.85],[.02,.875],[.10,.955],[.17,.93],[.25,.945],[.34,.94],[.41,1.0],[.5,1.05],[.61,.98],[.70,.90],[.80,.832],[.87,.875],[.94,.895],[1.0,.885],[1.15,.94],[1.3,.90],[1.5,.95],[1.8,.89],[2.1,.95],[2.5,.91]]];
function noise(x, s) { let v = 0, a = 1; for (let o = 0; o < 4; o++) { const p = x * (26 * 2 ** o) + s * 17.3, i = Math.floor(p), f = p - i, h = n => { const q = Math.sin((n + s * 31.7) * 127.1) * 43758.5453; return q - Math.floor(q); }; const k = f * f * (3 - 2 * f); v += a * (mix(h(i), h(i + 1), k) - .5); a *= .5; } return v; }
const RN = 4096, ridges = new Float32Array(RN * 6);
for (let l = 0; l < 6; l++) for (let i = 0; i < RN; i++) {
  const u = -1.5 + 4 * i / (RN - 1), P = PTS[l]; let j = 0; while (j < P.length - 2 && P[j + 1][0] < u) j++;
  const [a, b] = [P[j], P[j + 1]], k = clamp((u - a[0]) / (b[0] - a[0])), e = mix(k, k * k * (3 - 2 * k), .6);
  ridges[l * RN + i] = mix(a[1], b[1], e) + noise(u, l + 1) * .022;
}
const RC = ['#99496a', '#7c3d5b', '#61314c', '#46263d', '#2b1a2f', '#100f20'];
function makeCover(size) {
  const c = canvas(size, size), x = c.getContext('2d'), g = x.createLinearGradient(0, 0, 0, size);
  for (const [p, q] of [[0, '#251a48'], [.24, '#91538d'], [.47, '#ef876c'], [.6, '#f2a478'], [1, '#f2a478']]) g.addColorStop(p, q);
  x.fillStyle = g; x.fillRect(0, 0, size, size);
  const r = x.createRadialGradient(.76 * size, .44 * size, 0, .76 * size, .44 * size, .40 * size); r.addColorStop(0, 'rgba(214,132,62,.85)'); r.addColorStop(.35, 'rgba(204,116,72,.62)'); r.addColorStop(1, 'rgba(120,70,100,0)'); x.fillStyle = r; x.fillRect(0, 0, size, size);
  x.fillStyle = '#fbe7b6'; x.beginPath(); x.arc(.76 * size, .44 * size, .105 * size, 0, 7); x.fill();
  for (let l = 0; l < 6; l++) { x.fillStyle = RC[l]; x.beginPath(); x.moveTo(0, size); for (let i = 0; i <= size; i += 1) { const u = i / size, k = (u + 1.5) / 4 * (RN - 1); x.lineTo(i, ridges[l * RN + Math.round(k)] * size); } x.lineTo(size, size); x.fill(); }
  return c;
}


// The two strongest hues in a 40 x 40 copy of the cover, by the app's own rule.
function hsb(h, s, v) { const f = n => { const k = (n + h * 6) % 6; return Math.round(255 * (v - v * s * Math.max(0, Math.min(k, 4 - k, 1)))); }; return [f(5), f(3), f(1)]; }
function palette(cover) {
  const c = canvas(40, 40), x = c.getContext('2d'); x.imageSmoothingQuality = 'high'; x.drawImage(cover, 0, 0, 40, 40); const d = x.getImageData(0, 0, 40, 40).data, N = 24, B = Array.from({ length: N }, () => [0, 0, 0, 0, 0]);
  for (let i = 0; i < d.length; i += 4) { const [r, g, b] = [d[i] / 255, d[i + 1] / 255, d[i + 2] / 255], hi = Math.max(r, g, b), lo = Math.min(r, g, b), s = hi > 0 ? (hi - lo) / hi : 0; if (!(s > .18 && hi > .15)) continue;
    const q = hi === r ? (g - b) / (hi - lo) : hi === g ? 2 + (b - r) / (hi - lo) : 4 + (r - g) / (hi - lo), h = (q / 6 + 1) % 1, w = s * s * hi, k = Math.min(N - 1, Math.floor(h * N)); B[k][0] += w; B[k][1] += Math.cos(h * 2 * Math.PI) * w; B[k][2] += Math.sin(h * 2 * Math.PI) * w; B[k][3] += s * w; B[k][4] += hi * w; }
  const G = B.map((_, i) => { const n = [B[(i + N - 1) % N], B[i], B[(i + 1) % N]], sum = k => n.reduce((a, q) => a + q[k], 0), w = sum(0); if (!w) return [0]; const h = Math.atan2(sum(2), sum(1)) / (2 * Math.PI); return [w, h < 0 ? h + 1 : h, sum(3) / w, sum(4) / w]; });
  let f = 0; G.forEach((g, i) => { if (g[0] > G[f][0]) f = i; }); let s = -1; G.forEach((g, i) => { const q = Math.abs(i - f); if (Math.min(q, N - q) >= 3 && g[0] > G[f][0] * .12 && (s < 0 || g[0] > G[s][0])) s = i; });
  const light = (g, b) => hsb(g[1], g[2] < .08 ? 0 : Math.max(.38, g[2]), b), second = s < 0 ? [1, (G[f][1] + .1) % 1, G[f][2]] : G[s];
  const PRIMARY = light(G[f], 1), COMPANION = light(second, 1), PINK = light(G[f], .93); const lum = (.2126 * PRIMARY[0] + .7152 * PRIMARY[1] + .0722 * PRIMARY[2]) / 255; return { PRIMARY, COMPANION, PINK, WORD: PRIMARY.map(q => Math.round(mix(q, 255, Math.max(0, .6 - lum)))) }; }

// A soft copy without canvas filters, which Safari does not have: down in steps, then up again.
function soften(c, small, big) { let from = c; for (let s = c.width / 2; s > small; s /= 2) { const n = canvas(s, s), y = n.getContext('2d'); y.imageSmoothingQuality = 'high'; y.drawImage(from, 0, 0, s, s); from = n; }
  const n = canvas(big, big), y = n.getContext('2d'); y.imageSmoothingQuality = 'high'; for (const [d, a] of [[0, 1], [big / small * .33, .5], [-big / small * .33, .33]]) { y.globalAlpha = a; y.drawImage(from, d, d * .7, big, big); } return n; }
const cover = makeCover(1024);
Object.assign(AT, { clamp, mix, smooth, canvas, RN, ridges, cover, soft: soften(cover, 12, 256), colors: palette(cover) });
}
