#!/usr/bin/env node
/**
 * 生成占位音效：把网页原型里的合成配方离线渲染成单声道 WAV，供 Y3 编辑器直接导入
 * =======================================================================
 * 配方只有一份，在 docs/ui-prototype.html 的 deadzone-audio 段；枪声按枪械类别合成。
 * 文件名就是 configs/editor_ids.lua 里 sfx 的键名，导入后把编号填到同名键即可。
 * 占位音效只用来验证触发时机和距离感，正式素材见 docs/02-assets-audio-checklist.md。
 *
 *   node tools/build_placeholder_audio.mjs <输出目录>      # 需要 Node.js 18+，不依赖任何包
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const RATE = 32000;
const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const read = file => fs.readFileSync(path.join(ROOT, file), 'utf8');

const page = read('docs/ui-prototype.html');
const block = id => page.match(new RegExp(`<script id="${id}"[^>]*>([\\s\\S]*?)</script>`))[1];
const DATA = JSON.parse(block('deadzone-data'));
const Sound = new Function('DATA', 'window', `${block('deadzone-audio')}; return Sound;`)(DATA, {});
const { BANK, THREAT, gunLayers } = Sound;

const tone = (f, d, g, w = 0, k = 'triangle') => ({ t: 1, f, d, g, k, w });
const chime = (...notes) => notes.map((f, i) => tone(f, 0.3, 0.25, i * 0.09));
const gun = category => gunLayers({ category }, true);

// 游戏里有、网页没有同名配方的键：借用相近配方，或在这里写一组
const EXTRA = {
  dry_fire_click: BANK.low_ammo_click, reload_done: BANK.weapon_swap, loot_open: BANK.crate_open, flare_launch: BANK.flare,
  power_switch_on: BANK.switch, train_horn: BANK.wave_horn, armor_break: BANK.armor_shatter, ui_purchase: BANK.heal,
  turret_mg_fire: gunLayers({ turret: true }, true), turret_sg_fire: gun('shotgun'), turret_gatling: gun('lmg'),
  turret_flamer_fire: gunLayers({ on_hit: { stimulus: 'heat' } }, true),
  turret_emp_pulse: [tone([900, 60], 0.6, 0.5, 0, 'sawtooth'), ...BANK.electric_arc],
  decoy_fire_loop: [0, 0.11, 0.22, 0.6, 0.71, 1.1].flatMap(w => gun('ar').map(l => ({ ...l, w: (l.w || 0) + w }))),
  heli_approach: Array.from({ length: 28 }, (_, i) => ({ n: 1, f: [320, 120], d: 0.1, g: 0.25 + i * 0.013, k: 'lowpass', w: i * 0.13 })),
  night_siren: [{ ...tone([280, 620], 2, 0.35, 0, 'sawtooth'), lp: 1500, soft: 1 }, { ...tone([620, 280], 2, 0.35, 1.8, 'sawtooth'), lp: 1500, soft: 1 }],
  vault_alarm: [0, 0.5, 1, 1.5].map(w => ({ ...tone(880, 0.35, 0.3, w, 'square'), lp: 2400 })),
  sos_beep: [0, 0.18, 0.36, 0.7, 1.05, 1.4, 1.75, 1.93, 2.11].map((w, i) => tone(720, i > 2 && i < 6 ? 0.28 : 0.1, 0.25, w, 'sine')),
  hit_crit: [tone([1900, 2500], 0.09, 0.3), { n: 1, f: 5200, d: 0.03, g: 0.4, k: 'bandpass', q: 3 }], kill_special: chime(392, 523, 784),
  skill_cast: [tone([300, 900], 0.3, 0.3), ...BANK.throw_whoosh], heartbeat_low_hp: [0, 0.2].map((w, i) => tone([72, 38], 0.2, i ? 0.6 : 0.95, w, 'sine')),
  ally_downed: [tone([520, 330], 0.4, 0.3, 0, 'square'), tone([520, 330], 0.4, 0.3, 0.45, 'square')], revive_done: chime(330, 440, 660),
  vote_tick: [tone(1100, 0.06, 0.3, 0, 'sine')], perk_offer: chime(523, 659, 988), perk_pick: chime(659, 988),
};

const FADE = 0.25; // 循环音效多渲染这么久，把结尾叠进开头，衔接处不会爆音

/** 威胁低频脉冲：每秒一拍，八拍一个循环；音高取整到循环内整数个周期 */
function threatLoop({ root, chord, open, kick }) {
  const loop = 8, fit = f => Math.round(f * loop) / loop;
  const pad = chord.map((c, i) => ({ t: 1, f: fit(root * c), d: loop + FADE, g: 0.3 / (i + 1), k: i ? 'triangle' : 'sawtooth', lp: open, flat: 1 }));
  const pulse = Array.from({ length: loop + 1 }, (_, i) => [0, 0.17].map((w, n) => tone([kick * 1.5, kick * 0.6], 0.2, n ? 0.35 : 0.6, i + w, 'sine'))).flat();
  return { layers: [...pad, ...pulse], loop };
}

const WAVES = {
  sine: p => Math.sin(p * 2 * Math.PI), square: p => (p % 1 < 0.5 ? 1 : -1),
  sawtooth: p => 2 * (p % 1) - 1, triangle: p => 1 - 4 * Math.abs((p % 1) - 0.5),
};

function biquad(kind, freq, q) {
  const w = 2 * Math.PI * Math.min(freq, RATE * 0.48) / RATE, cos = Math.cos(w), alpha = Math.sin(w) / (2 * q), a0 = 1 + alpha;
  const b = kind === 'lowpass' ? [(1 - cos) / 2, 1 - cos, (1 - cos) / 2] : kind === 'highpass' ? [(1 + cos) / 2, -1 - cos, (1 + cos) / 2] : [alpha, 0, -alpha];
  return [b[0] / a0, b[1] / a0, b[2] / a0, -2 * cos / a0, (1 - alpha) / a0];
}

function mixLayer(out, l, random) {
  const [f0, f1] = Array.isArray(l.f) ? l.f : [l.f, l.f], start = Math.floor((l.w || 0) * RATE), n = Math.floor(l.d * RATE);
  const filter = l.n ? l.k : l.lp ? 'lowpass' : null, attack = l.soft ? 0.2 : 0;
  let phase = 0, c, x1 = 0, x2 = 0, y1 = 0, y2 = 0;
  for (let i = 0; i < n && start + i < out.length; i++) {
    const at = i / n, freq = f0 * (Math.max(20, f1) / f0) ** at;
    let v;
    if (l.n) v = random() * 2 - 1;
    else { v = WAVES[l.k](phase); phase += (freq + (l.vib ? l.vib * Math.sin(2 * Math.PI * 23 * i / RATE) : 0)) / RATE; }
    if (filter) {
      if (i % 32 === 0) c = biquad(filter, l.n ? freq : l.lp, l.q || 0.8);
      const y = c[0] * v + c[1] * x1 + c[2] * x2 - c[3] * y1 - c[4] * y2;
      x2 = x1; x1 = v; y2 = y1; y1 = y; v = y;
    }
    const env = l.flat ? 1 : at < attack ? at / attack : 0.0005 ** ((at - attack) / (1 - attack));
    out[start + i] += v * l.g * env;
  }
}

const WATER = { layers: [[1300, 0.3, 'bandpass'], [420, 0.25, 'lowpass']].map(([f, g, k]) => ({ n: 1, f, d: 3 + FADE, g, k, q: 0.6, flat: 1 })), loop: 3 };

function render({ layers, loop }) {
  let seed = 20260101;
  const random = () => { seed = Math.imul(seed, 48271) >>> 0; return seed / 4294967296; };
  let out = new Float64Array(Math.ceil((loop ? loop + FADE : Math.max(...layers.map(l => l.d + (l.w || 0)))) * RATE));
  for (const l of layers) mixLayer(out, l, random);
  if (loop) {
    const n = loop * RATE, fade = FADE * RATE;
    for (let i = 0; i < fade; i++) out[i] = out[i] * (i / fade) + out[n + i] * (1 - i / fade);
    out = out.slice(0, n);
  }
  const peak = out.reduce((m, v) => Math.max(m, Math.abs(v)), 0);
  const gain = 0.89 / Math.max(peak, 0.35); // 原本就轻的声音保持较轻，不全部拉满
  return out.map(v => v * gain);
}

function wav(samples) {
  const data = Buffer.alloc(44 + samples.length * 2);
  data.write('RIFF', 0); data.writeUInt32LE(36 + samples.length * 2, 4); data.write('WAVEfmt ', 8);
  data.writeUInt32LE(16, 16); data.writeUInt16LE(1, 20); data.writeUInt16LE(1, 22); data.writeUInt32LE(RATE, 24);
  data.writeUInt32LE(RATE * 2, 28); data.writeUInt16LE(2, 32); data.writeUInt16LE(16, 34); data.write('data', 36); data.writeUInt32LE(samples.length * 2, 40);
  samples.forEach((v, i) => data.writeInt16LE(Math.round(v * 32767), 44 + i * 2));
  return data;
}

function recipe(key, weapons) {
  if (key.startsWith('threat_')) return threatLoop(THREAT[key.slice(7)]);
  if (weapons[key]) return { layers: gunLayers(weapons[key], true) };
  if (key === 'water_loop') return WATER;
  const layers = EXTRA[key] || BANK[key];
  return layers && { layers };
}

const target = process.argv[2];
if (!target) { console.error('用法：node tools/build_placeholder_audio.mjs <输出目录>'); process.exit(2); }
const keys = [...read('configs/editor_ids.lua').split('EditorIDs.sfx = {')[1].split('\n}')[0].matchAll(/^\s+(\w+)\s*=/gm)].map(m => m[1]);
const weapons = Object.fromEntries(Object.values(DATA.weapons).map(w => [w.sfx_fire, w]));
fs.mkdirSync(target, { recursive: true });
const missing = [];
let bytes = 0;
for (const key of keys) {
  const r = recipe(key, weapons);
  if (!r) { missing.push(key); continue; }
  const file = wav(render(r));
  fs.writeFileSync(path.join(target, `${key}.wav`), file);
  bytes += file.length;
}
console.log(`已生成 ${keys.length - missing.length}/${keys.length} 个占位音效，共 ${(bytes / 1048576).toFixed(1)} MB → ${path.resolve(target)}`);
if (missing.length) { console.error('缺少配方：' + missing.join('、')); process.exit(1); }
