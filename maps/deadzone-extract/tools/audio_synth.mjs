/**
 * 音效合成的基础件：噪声、振荡、滤波、共振、人声、混响、母带
 * =======================================================================
 * 所有函数都收发 Float32Array，单声道。随机数由 seed() 固定，同一个键每次生成的内容相同。
 * 配方在 build_audio.mjs。
 */
export const RATE = 44100;
const TAU = Math.PI * 2;
const count = seconds => Math.max(1, Math.round(seconds * RATE));
const at = value => (typeof value === 'function' ? value : () => value);

let state = 1;
export function seed(text) {
  state = 2166136261;
  for (const char of text) state = Math.imul(state ^ char.charCodeAt(0), 16777619);
}
/** mulberry32 */
export function rnd(low = 0, high = 1) {
  state = (state + 0x6D2B79F5) | 0;
  let t = Math.imul(state ^ (state >>> 15), 1 | state);
  t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
  return low + (high - low) * (((t ^ (t >>> 14)) >>> 0) / 4294967296);
}

/** 从 a 指数滑到 b，用 time 秒走完大半 */
export const sweep = (a, b, time) => t => b + (a - b) * Math.exp(-3 * t / time);
/** 折线：[[时刻, 值], ...] */
export const line = (...points) => t => {
  if (t <= points[0][0]) return points[0][1];
  for (let i = 1; i < points.length; i++) {
    const [t0, v0] = points[i - 1], [t1, v1] = points[i];
    if (t < t1) return v0 + (v1 - v0) * (t - t0) / (t1 - t0);
  }
  return points[points.length - 1][1];
};

// ---- 声源 ---------------------------------------------------------------

export function noise(seconds) {
  return Float32Array.from({ length: count(seconds) }, () => rnd(-1, 1));
}

/** 低频更足的噪声，用来做轰隆和风声 */
export function brown(seconds) {
  let last = 0;
  return Float32Array.from({ length: count(seconds) }, () => (last = last * 0.985 + rnd(-1, 1) * 0.17));
}

const SHAPES = {
  sine: p => Math.sin(p * TAU),
  triangle: p => 1 - 4 * Math.abs(p - 0.5),
  // 抹圆边沿，压住刺耳的混叠
  saw: (p, step) => 2 * p - 1 - soften(p, step),
  square: (p, step) => (p < 0.5 ? 1 : -1) + soften(p, step) - soften((p + 0.5) % 1, step),
};
function soften(p, step) {
  if (p < step) { const x = p / step; return x + x - x * x - 1; }
  if (p > 1 - step) { const x = (p - 1) / step; return x * x + x + x + 1; }
  return 0;
}

/** wobble 为 1 时音高大约有百分之二的飘动 */
export function osc(seconds, freq, shape = 'sine', wobble = 0) {
  const f = at(freq), wave = SHAPES[shape], out = new Float32Array(count(seconds));
  let phase = 0, drift = 0;
  for (let i = 0; i < out.length; i++) {
    if (wobble) drift = drift * 0.9995 + rnd(-1, 1) * wobble * 0.0012;
    const step = f(i / RATE) * (1 + drift) / RATE;
    phase = (phase + step) % 1;
    out[i] = wave(phase, step);
  }
  return out;
}

/** 一组各自衰减的正弦，partials 是 [频率, 衰减到听不见的秒数, 响度]。敲金属、玻璃、木头都用它 */
export function ring(seconds, partials) {
  const out = new Float32Array(count(seconds));
  for (const [freq, decay, gain] of partials) {
    const step = TAU * freq / RATE, fall = Math.exp(-6.9 / (decay * RATE));
    let level = gain, phase = rnd(0, TAU);
    for (let i = 0; i < out.length; i++, level *= fall) out[i] += Math.sin(phase + i * step) * level;
  }
  return out;
}

const METAL = [1, 2.32, 2.76, 4.25, 5.4, 6.63, 8.93];
export const metal = (base, decay, bright = 0.7) => ring(decay * 1.1, METAL.map((ratio, i) =>
  [base * ratio * rnd(0.97, 1.03), decay * rnd(0.6, 1) / (1 + i * 0.35), bright ** i]));

/** 零散的小碎响：碎石、火星、玻璃渣。rate 是每秒几粒 */
export function crackle(seconds, rate, low, high, decay = 0.012) {
  const mix = new Mix(seconds), r = at(rate);
  for (let t = 0; t < seconds;) {
    t += -Math.log(1 - rnd()) / Math.max(1, r(t));
    if (t < seconds) mix.add(ring(decay, [[rnd(low, high), decay, 1], [rnd(low, high), decay * 0.6, 0.6]]), t, rnd(0.1, 1) ** 2);
  }
  return mix.x;
}

/** 喉咙：带抖动的声门脉冲加气声，过三个共振峰。rough 越大越撕裂 */
export function voice(seconds, { pitch, formants, rough = 0.2, breath = 0.3, drive = 2 }) {
  const f = at(pitch), shape = at(formants), n = count(seconds), source = new Float32Array(n);
  let phase = 0, jitter = 0, cycle = 1;
  for (let i = 0; i < n; i++) {
    jitter = jitter * 0.995 + rnd(-1, 1) * rough * 0.03;
    phase += f(i / RATE) * (1 + jitter) / RATE;
    if (phase >= 1) { phase -= 1; cycle = rnd(1 - rough, 1); }
    source[i] = ((1 - phase) ** 3 * 2 - 0.5) * cycle + rnd(-1, 1) * breath;
  }
  const out = new Float32Array(n);
  [1, 0.7, 0.45].forEach((gain, index) => {
    const band = filt(source, 'bp', t => shape(t)[index], 4 + index * 2);
    for (let i = 0; i < n; i++) out[i] += band[i] * gain;
  });
  return push(out, drive);
}

// ---- 加工 ---------------------------------------------------------------

/** 状态变量滤波，freq 可以随时间变 */
export function filt(x, type, freq, q = 0.7) {
  const f = at(freq), out = new Float32Array(x.length), k = 1 / q;
  let a = 0, b = 0, g = 0, h = 0;
  for (let i = 0; i < x.length; i++) {
    if (i % 16 === 0) {
      g = Math.tan(Math.PI * Math.min(0.45, Math.max(10, f(i / RATE)) / RATE));
      h = 1 / (1 + g * (g + k));
    }
    const v3 = x[i] - b, v1 = h * (a + g * v3), v2 = b + g * v1;
    a = 2 * v1 - a;
    b = 2 * v2 - b;
    out[i] = type === 'lp' ? v2 : type === 'bp' ? v1 * k : x[i] - k * v1 - v2;
  }
  return out;
}

/** 音量包络：attack 秒升起来，decay 秒落到听不见 */
export function env(x, attack, decay) {
  const rise = Math.max(1, attack * RATE);
  return x.map((v, i) => v * (i < rise ? i / rise : Math.exp(-6.9 * (i - rise) / (decay * RATE))));
}
export const shape = (x, curve) => x.map((v, i) => v * curve(i / RATE));
/** 过载：变厚、变脏 */
export const push = (x, amount) => x.map(v => Math.tanh(v * amount) / Math.tanh(amount));

export class Mix {
  constructor(seconds, loop = false) { this.x = new Float32Array(count(seconds)); this.loop = loop; }
  /** 循环素材超出末尾的部分绕回开头，接缝天然连续 */
  add(y, time = 0, gain = 1) {
    const n = this.x.length;
    for (let i = 0, j = Math.round(time * RATE); i < y.length; i++, j++) {
      if (j >= n && !this.loop) break;
      this.x[j % n] += y[i] * gain;
    }
    return this;
  }
}

const SPACES = {
  //        早期反射（秒）               尺寸  衰减  高频损失  尾巴进入前的间隔
  street: [[0.023, 0.041, 0.067, 0.109], 1.0, 1.3, 0.45, 0.03],
  open:   [[0.09, 0.17, 0.31, 0.46], 1.6, 2.6, 0.7, 0.08],
  room:   [[0.007, 0.013, 0.019, 0.029], 0.45, 0.5, 0.35, 0.008],
  hall:   [[0.031, 0.047, 0.083, 0.121], 1.5, 2.4, 0.3, 0.03],
};
const LINES = [0.0297, 0.0371, 0.0411, 0.0437, 0.0533, 0.0617, 0.0683, 0.0797];

/** 把干声放进一个地方。返回干声加反射，长度多出 tail 秒 */
export function space(x, place, wet, tail = 0.5) {
  const [early, size, decay, damp, gap] = SPACES[place], n = x.length + count(tail);
  const out = new Float32Array(n), dark = filt(x, 'lp', place === 'open' ? 1800 : 4200);
  const lines = LINES.map(s => new Float32Array(count(s * size))), low = new Float32Array(8), heard = new Float32Array(8);
  const keep = lines.map(buffer => 10 ** (-3 * buffer.length / RATE / decay));
  const offset = count(gap), taps = early.map(count);
  for (let i = 0; i < n; i++) {
    const feed = i >= offset && i - offset < dark.length ? dark[i - offset] : 0;
    let sum = 0;
    for (let k = 0; k < 8; k++) {
      heard[k] = lines[k][i % lines[k].length];
      sum += heard[k];
    }
    let late = 0;
    for (let k = 0; k < 8; k++) {
      low[k] += (1 - damp) * ((heard[k] - sum / 4) * keep[k] - low[k]);
      lines[k][i % lines[k].length] = feed + low[k];
      late += k % 2 ? heard[k] : -heard[k];
    }
    let echo = 0;
    for (let k = 0; k < taps.length; k++) if (i >= taps[k] && i - taps[k] < dark.length) echo += dark[i - taps[k]] * 0.6 / (k + 1);
    out[i] = (i < x.length ? x[i] : 0) + wet * (echo + late * 0.22);
  }
  return out;
}

function layTwice(x) {
  const twice = new Float32Array(x.length * 2);
  twice.set(x);
  twice.set(x, x.length);
  return twice;
}

/** 循环素材的混响：连放两遍取第二遍，上一圈的尾音才会落进这一圈 */
export function loopSpace(x, place, wet) {
  return space(layTwice(x), place, wet, 0.001).slice(x.length, x.length * 2);
}

/** 噪声类循环：多渲染 fade 秒，叠回开头 */
export function seamless(x, fade = 0.4) {
  const f = count(fade), n = x.length - f, out = x.slice(0, n);
  for (let i = 0; i < f; i++) out[i] = x[i] * Math.sin(i / f * Math.PI / 2) + x[n + i] * Math.cos(i / f * Math.PI / 2);
  return out;
}

// ---- 母带与检查 ---------------------------------------------------------

/** 最响的 50 毫秒有多响。整段平均会被尾巴拉低，听感响度更接近这个。低频打折，人耳和小音箱都不敏感 */
export function loudness(source) {
  const deep = filt(source, 'lp', 160), x = source.map((v, i) => v - 0.6 * deep[i]);
  const size = Math.min(x.length, count(0.05));
  let sum = 0, best = 0;
  for (let i = 0; i < x.length; i++) {
    sum += x[i] * x[i] - (i >= size ? x[i - size] * x[i - size] : 0);
    if (i >= size - 1) best = Math.max(best, sum);
  }
  return Math.sqrt(best / size);
}

/** 去直流、定响度、软限幅、掐掉听不见的尾巴。loud 是最响 50 毫秒的目标分贝 */
export function master(x, loud, loop = false) {
  x = loop ? filt(layTwice(x), 'hp', 28).slice(x.length) : filt(x, 'hp', 28);
  // 先压再量，量完不够再推，三轮足够收敛
  for (let round = 0; round < 3; round++) {
    const gain = 10 ** (loud / 20) / (loudness(x) || 1);
    x = x.map(v => {
      const y = Math.abs(v * gain);
      return Math.sign(v) * (y < 0.7 ? y : 0.7 + 0.25 * Math.tanh((y - 0.7) / 0.25));
    });
  }
  if (loop) return x;
  let end = x.length;
  while (end > 1 && Math.abs(x[end - 1]) < 0.0012) end--;
  x = x.slice(0, end);
  const fade = Math.min(count(0.03), x.length);
  for (let i = 0; i < fade; i++) x[x.length - 1 - i] *= i / fade;
  for (let i = 0; i < 12; i++) x[i] *= i / 12;
  return x;
}

export function wav(x) {
  const data = Buffer.alloc(44 + x.length * 2);
  data.write('RIFF', 0); data.writeUInt32LE(36 + x.length * 2, 4); data.write('WAVEfmt ', 8);
  data.writeUInt32LE(16, 16); data.writeUInt16LE(1, 20); data.writeUInt16LE(1, 22);
  data.writeUInt32LE(RATE, 24); data.writeUInt32LE(RATE * 2, 28); data.writeUInt16LE(2, 32); data.writeUInt16LE(16, 34);
  data.write('data', 36); data.writeUInt32LE(x.length * 2, 40);
  for (let i = 0; i < x.length; i++) data.writeInt16LE(Math.round(Math.max(-1, Math.min(1, x[i])) * 32767), 44 + i * 2);
  return data;
}

/** 听感指标：时长、峰值、响度、亮度（能量重心，Hz）、低频占比 */
export function measure(x) {
  let peak = 0, low = 0, all = 0, change = 0;
  const bass = filt(x, 'lp', 160);
  for (let i = 0; i < x.length; i++) {
    peak = Math.max(peak, Math.abs(x[i]));
    all += x[i] * x[i];
    low += bass[i] * bass[i];
    if (i) change += (x[i] - x[i - 1]) ** 2;
  }
  return { seconds: x.length / RATE, peak, loud: 20 * Math.log10(loudness(x)), bright: Math.sqrt(change / all) * RATE / TAU, bass: low / all };
}
