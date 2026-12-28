#!/usr/bin/env node
/**
 * 生成全部游戏音效：assets/audio/dz_<键名>.wav（单声道 44.1 kHz 16 位）
 * =======================================================================
 * 键名就是 configs/editor_ids.lua 里 sfx 的键。导入编辑器后不用抄编号，
 * y3_import.py use 会按文件名认领。所有声音都是合成的，没有用到任何外部录音。
 *
 *   node tools/build_audio.mjs                 # 全部生成，并写出试听页 docs/previews/audio.html
 *   node tools/build_audio.mjs fire_ zombie_   # 只重新生成名字包含这些文字的
 *   node tools/build_audio.mjs --check         # 不写文件，只检查响度、接缝和键名是否齐全
 *
 * 需要 Node.js 18+，不依赖任何包。
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import {
  Mix, RATE, brown, crackle, env, filt, line, loopSpace, master, measure, metal, noise, osc, push, ring, rnd, seamless, seed, shape, space, sweep, voice, wav,
} from './audio_synth.mjs';

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const OUT = path.join(ROOT, 'assets/audio');

// ---- 枪械 ---------------------------------------------------------------

/**
 * 一发子弹：撞针脆响 + 膛口爆震 + 胸腔低频 + 枪机 + 街道回声
 * snap 高频脆度  bright 爆震起始频率  punch 低频 [起, 止, 秒]  bark 中频骨架  weight 过载
 */
function shot({ snap = 0.7, bright = 7000, punch = [170, 60, 0.16], bark = 1100, weight = 3, blast = 0.13, mech = 0.18, wet = 0.35, tail = 0.35, place = 'street' }) {
  const mix = new Mix(blast * 2.2 + punch[2]);
  mix.add(env(filt(noise(0.012), 'hp', 3200), 0.0002, 0.012), 0, snap);
  mix.add(push(env(filt(noise(blast * 2), 'lp', sweep(bright, 420, blast * 0.7), 0.8), 0.0004, blast * 1.6), weight), 0, 0.9);
  mix.add(env(filt(noise(blast), 'bp', sweep(bark * 1.5, bark * 0.7, blast), 1.4), 0.0005, blast), 0.001, 1.1);
  mix.add(push(env(osc(punch[2] * 1.4, sweep(punch[0], punch[1], punch[2] * 0.5)), 0.0008, punch[2] * 1.3), 1.8), 0, 0.75);
  if (mech) mix.add(clack(rnd(1500, 1900), 0.05), blast * 0.35 + 0.02, mech);
  return space(push(mix.x, 1.5), place, wet, tail);
}

/** 消音武器：爆震闷掉，剩下气流和枪机 */
function hushed({ air = 1700, body = 150, mech = 0.5, time = 0.1 }) {
  const mix = new Mix(0.3);
  mix.add(env(filt(noise(time * 2), 'lp', sweep(air * 1.8, air * 0.4, time), 0.9), 0.001, time * 1.5), 0, 0.9);
  mix.add(env(osc(0.12, sweep(body, body * 0.5, 0.05)), 0.001, 0.1), 0, 0.55);
  mix.add(clack(rnd(1900, 2300), 0.035), 0.018, mech);
  mix.add(tick(3600), 0.052, mech * 0.6);
  return space(mix.x, 'room', 0.2, 0.12);
}

const tick = (freq = 3000) => {
  const mix = new Mix(0.04);
  return mix.add(env(filt(noise(0.01), 'bp', freq, 1.5), 0.0003, 0.01), 0, 1).add(metal(freq, 0.03, 0.5), 0, 0.25).x;
};
/** 两块金属撞上 */
const clack = (freq = 1400, decay = 0.08) => {
  const mix = new Mix(decay * 1.4 + 0.02);
  return mix.add(env(filt(noise(0.03), 'bp', freq * 1.6, 0.9), 0.0004, 0.03), 0, 1)
    .add(metal(freq, decay, 0.6), 0, 0.3).add(env(osc(0.05, sweep(freq * 0.25, freq * 0.12, 0.02)), 0.0005, 0.04), 0, 0.5).x;
};
/** 金属或布料滑动 */
const slide = (time, from, to, q = 1.2) => shape(filt(noise(time), 'bp', line([0, from], [time, to]), q), t => Math.sin(Math.PI * t / time) ** 1.4);
const cloth = time => shape(filt(noise(time), 'bp', 900, 0.6), t => Math.sin(Math.PI * t / time) * (0.6 + 0.4 * Math.sin(t * 60)));
/** 按时刻排一串声音 */
const layout = (seconds, ...parts) => parts.reduce((mix, [time, sound, gain = 1]) => mix.add(sound, time, gain), new Mix(seconds)).x;

const pump = () => layout(0.4, [0, slide(0.09, 1300, 2600), 0.5], [0.08, clack(1100, 0.07), 0.9], [0.19, slide(0.08, 2400, 1300), 0.5], [0.26, clack(1350, 0.09), 1]);
const bolt = () => layout(0.75, [0, clack(1700, 0.05), 0.6], [0.1, slide(0.14, 1200, 2700), 0.6], [0.23, clack(1200, 0.08), 0.8],
  [0.42, slide(0.12, 2600, 1300), 0.6], [0.53, clack(1450, 0.09), 1], [0.62, tick(2600), 0.7]);
const then = (first, time, second, gain) => new Mix(Math.max(first.length / RATE, time + second.length / RATE)).add(first).add(second, time, gain).x;

// ---- 爆炸、火、水、电 -----------------------------------------------------

/** size 0.5 手雷 … 2 油罐。crack 开头多脆，fire 后面拖多少火，debris 碎屑 */
function blast({ size = 1, crack = 0.8, fire = 0, debris = 0.35, wet = 0.45, place = 'open', tail = 1 }) {
  const time = 0.55 + size * 0.55, mix = new Mix(time * 2 + fire);
  mix.add(env(filt(noise(0.03), 'hp', 1800), 0.0002, 0.03), 0, crack);
  mix.add(push(env(filt(noise(time * 1.6), 'lp', sweep(6500 - size * 900, 130, time * 0.6), 0.8), 0.001, time * 1.4), 4), 0, 1.25);
  mix.add(push(env(osc(time * 1.6, sweep(130 - size * 20, 30, time * 0.45)), 0.002, time * 1.5), 2.6), 0, 0.85);
  mix.add(shape(env(filt(brown(time * 2), 'lp', 190), 0.03, time * 2.2), t => 0.75 + 0.25 * Math.sin(t * 31) * Math.sin(t * 13)), 0.03, 0.9);
  if (debris) mix.add(env(crackle(time * 1.4, sweep(170, 12, time), 900, 5200), 0.05, time * 1.8), 0.12, debris);
  if (fire) mix.add(flames(fire + time, 1), 0.08, 0.5);
  return space(push(mix.x, 1.6), place, wet, tail);
}

/** 火焰：低沉的呼呼声加零星爆裂 */
function flames(time, roar) {
  const flutter = filt(noise(time), 'lp', 9, 0.7).map(v => Math.max(0.15, 0.75 + v * 14));
  const body = filt(noise(time), 'lp', 620, 0.8).map((v, i) => v * flutter[i]);
  return new Mix(time).add(shape(body, line([0, 0], [0.12, 1], [time * 0.55, 0.8], [time, 0])), 0, 1.5 * roar)
    .add(shape(crackle(time, 24, 1200, 4800, 0.008), line([0, 0.4], [time * 0.7, 1], [time, 0])), 0, 0.35).x;
}

const spray = (time, low, high, attack = 0.02) => shape(filt(filt(noise(time), 'hp', low), 'lp', high), line([0, 0], [attack, 1], [time * 0.6, 0.7], [time, 0]));

/** 气泡：一个个往上滑的短音，水和酸都靠它才像液体 */
function bubbles(time, rate, low, high) {
  const mix = new Mix(time);
  for (let i = 0; i < time * rate; i++) {
    const f = rnd(low, high), d = rnd(0.015, 0.05);
    mix.add(env(osc(d * 1.4, t => f * (1 + t * 9)), 0.002, d), rnd(0, Math.max(0.001, time - 0.06)), rnd(0.15, 1) ** 2);
  }
  return mix.x;
}

/** 电弧：100 Hz 一簇簇的炸响，时断时续 */
function arc(time, density = 0.6) {
  const gate = new Float32Array(Math.round(time * 100) + 2).map(() => (rnd() < density ? rnd(0.4, 1) : 0.03));
  const buzz = push(osc(time, 100, 'saw').map(v => v ** 5), 5);
  return filt(noise(time), 'hp', 1900).map((v, i) => (v * Math.abs(buzz[i]) * 1.6 + buzz[i] * 0.25) * gate[Math.floor(i / RATE * 100)]);
}

const splat = (weight = 1) => layout(0.35, [0, env(filt(noise(0.12), 'lp', sweep(2600, 300, 0.05)), 0.001, 0.12), 1], [0, env(osc(0.12, sweep(150, 60, 0.05)), 0.001, 0.11), 0.8 * weight],
  [0.02, bubbles(0.28, 90, 350, 1500), 0.5]);
const glass = (time, rate = 120) => layout(time, [0, env(filt(noise(0.05), 'hp', 3000), 0.0003, 0.05), 0.8],
  [0, env(crackle(time, sweep(rate * 2, 8, time * 0.5), 2600, 9500, 0.07), 0.001, time), 0.9]);

// ---- 提示音 ---------------------------------------------------------------
// 局内提示统一用短促的钟片音色，和枪声的频段错开。

const chime = (freq, decay = 0.4) => layout(decay * 1.1, [0, ring(decay, [[freq, decay, 1], [freq * 2, decay * 0.6, 0.35], [freq * 3.01, decay * 0.3, 0.18], [freq * 5.4, 0.05, 0.12]])], [0, tick(freq * 4), 0.08]);
const notes = (step, decay, ...freqs) => layout(step * freqs.length + decay, ...freqs.map((freq, i) => [i * step, chime(freq, decay), 1 - i * 0.05]));
const beep = (freq, time) => shape(osc(time, freq, 'triangle'), line([0, 0], [0.004, 1], [time - 0.008, 1], [time, 0]));

/** 警报喇叭：锯齿叠加失谐，中间窄两头削，像铁皮喇叭 */
const horn = (time, pitch, tone = 1500) => push(filt(layout(time, [0, osc(time, pitch, 'saw')], [0, osc(time, t => (typeof pitch === 'function' ? pitch(t) : pitch) * 1.007, 'square'), 0.5]), 'bp', tone, 0.6), 2.2);

// ---- 配乐 ---------------------------------------------------------------

/** 威胁配乐：16 拍一圈。拍点、低音、铺底都绕回开头，循环没有接缝 */
function threat({ bpm, root, chord, kick, bass, extra, wet }) {
  const beat = 60 / bpm, total = beat * 16, mix = new Mix(total, true), fit = f => Math.round(f * total) / total;
  for (const [semitone, gain, open] of chord) {
    // 滤波器刚启动时有一小段爬升，多渲染一圈取第二圈
    const f = fit(root * 2 ** (semitone / 12)), laps = total * 2;
    const pad = filt(layout(laps, [0, osc(laps, f, 'saw')], [0, osc(laps, fit(f * 1.006), 'saw'), 0.8]), 'lp', open * 1.8, 0.7).slice(-mix.x.length);
    mix.add(shape(pad, t => 0.65 + 0.35 * Math.sin(2 * Math.PI * t / total * 2 + semitone)), 0, gain);
  }
  for (const [step, gain] of kick) mix.add(env(osc(0.4, sweep(115, 42, 0.07)), 0.002, 0.36), step * beat, gain);
  for (const [step, semitone] of bass) {
    mix.add(push(env(filt(osc(beat * 0.5, root * 2 ** (semitone / 12 + 1), 'saw'), 'lp', sweep(1700, 320, 0.12), 1.5), 0.004, beat * 0.5), 1.6), step * beat, 0.5);
  }
  extra(mix, beat);
  return loopSpace(mix.x, 'hall', wet);
}
const steps = (from, to, by, value) => Array.from({ length: Math.round((to - from) / by) }, (_, i) => [from + i * by, value(i)]);

// ---- 配方：键 -> [响度, 生成函数]。响度是最响 50 毫秒的分贝数 ------------------

const RECIPES = {
  // 手枪与冲锋枪
  fire_glock19: [-9, () => shot({ snap: 0.8, bright: 8200, punch: [240, 95, 0.09], bark: 1500, weight: 2.4, blast: 0.09 })],
  fire_mp5k: [-10, () => shot({ snap: 0.7, bright: 7000, punch: [220, 90, 0.07], bark: 1350, weight: 2.4, blast: 0.07, tail: 0.18, wet: 0.25 })],
  fire_ump45: [-9.5, () => shot({ snap: 0.5, bright: 5200, punch: [175, 68, 0.1], bark: 900, weight: 2.6, blast: 0.09, tail: 0.2, wet: 0.25 })],
  fire_vector: [-10, () => shot({ snap: 0.9, bright: 8800, punch: [210, 90, 0.05], bark: 1700, weight: 3, blast: 0.05, mech: 0.3, tail: 0.12, wet: 0.2 })],
  fire_bizon: [-10, () => shot({ snap: 0.75, bright: 7600, punch: [230, 95, 0.06], bark: 1600, weight: 2.4, blast: 0.065, mech: 0.3, tail: 0.16, wet: 0.25 })],
  fire_p90: [-10, () => shot({ snap: 1, bright: 9800, punch: [250, 110, 0.045], bark: 2100, weight: 2.6, blast: 0.05, tail: 0.14, wet: 0.25 })],
  fire_usps_silenced: [-15, () => hushed({ air: 1500, body: 170, mech: 0.45, time: 0.1 })],
  fire_mp5sd_silenced: [-16, () => hushed({ air: 2300, body: 190, mech: 0.6, time: 0.06 })],
  fire_asval_silenced: [-14, () => hushed({ air: 1250, body: 120, mech: 0.5, time: 0.12 })],
  // 霰弹枪
  fire_r870: [-7.5, () => then(shot({ snap: 0.6, bright: 5600, punch: [140, 46, 0.24], bark: 750, weight: 4, blast: 0.2, mech: 0, tail: 0.5 }), 0.36, pump(), 0.3)],
  fire_m590: [-7.5, () => then(shot({ snap: 0.5, bright: 4600, punch: [120, 40, 0.28], bark: 620, weight: 4.4, blast: 0.22, mech: 0, tail: 0.5 }), 0.4, pump(), 0.28)],
  fire_benelli_m4: [-7.5, () => shot({ snap: 0.7, bright: 6000, punch: [145, 50, 0.2], bark: 820, weight: 4, blast: 0.16, mech: 0.25, tail: 0.4 })],
  fire_spas12: [-7.5, () => shot({ snap: 0.65, bright: 5400, punch: [130, 44, 0.24], bark: 1000, weight: 4.4, blast: 0.18, mech: 0.45, tail: 0.45 })],
  fire_aa12: [-8, () => shot({ snap: 0.45, bright: 4800, punch: [125, 44, 0.16], bark: 680, weight: 3.8, blast: 0.13, mech: 0.3, tail: 0.25, wet: 0.28 })],
  // 步枪与狙击枪
  fire_akm: [-8, () => shot({ snap: 0.75, bright: 6400, punch: [165, 54, 0.17], bark: 850, weight: 4, blast: 0.13, mech: 0.35 })],
  fire_m4a1: [-8.5, () => shot({ snap: 1, bright: 8800, punch: [185, 70, 0.11], bark: 1300, weight: 3.4, blast: 0.1 })],
  fire_hk416: [-8.5, () => shot({ snap: 0.9, bright: 8000, punch: [180, 66, 0.1], bark: 1150, weight: 3.6, blast: 0.09, wet: 0.3, tail: 0.28 })],
  fire_scar_h: [-7.5, () => shot({ snap: 0.95, bright: 7200, punch: [150, 48, 0.21], bark: 950, weight: 4.4, blast: 0.15, wet: 0.4, tail: 0.5 })],
  fire_mk14_ebr: [-8, () => shot({ snap: 1.1, bright: 9000, punch: [160, 55, 0.18], bark: 1100, weight: 3.4, blast: 0.13, wet: 0.5, tail: 0.9, place: 'open' })],
  fire_awm: [-7, () => then(shot({ snap: 1.2, bright: 8600, punch: [125, 38, 0.36], bark: 800, weight: 4.6, blast: 0.24, mech: 0, wet: 0.65, tail: 1.6, place: 'open' }), 0.75, bolt(), 0.16)],
  fire_barrett_m82: [-6.5, () => shot({ snap: 1.1, bright: 7000, punch: [100, 30, 0.55], bark: 560, weight: 5.5, blast: 0.36, mech: 0.3, wet: 0.7, tail: 1.8, place: 'open' })],
  // 机枪与特种
  fire_m249: [-8.5, () => shot({ snap: 0.85, bright: 7600, punch: [170, 62, 0.1], bark: 1150, weight: 3.8, blast: 0.09, mech: 0.5, tail: 0.22, wet: 0.28 })],
  fire_m240b: [-8, () => shot({ snap: 0.65, bright: 5800, punch: [140, 46, 0.16], bark: 780, weight: 4.4, blast: 0.12, mech: 0.42, tail: 0.28, wet: 0.3 })],
  fire_m134_minigun: [-8.5, () => {
    const mix = new Mix(0.16);
    for (let i = 0; i < 4; i++) mix.add(shot({ snap: 0.7, bright: 6800, punch: [165, 70, 0.04], bark: 1000, weight: 4, blast: 0.035, mech: 0, wet: 0, tail: 0.01 }), i * 0.02, 0.8);
    return space(mix.add(osc(0.16, 620, 'saw'), 0, 0.05).x, 'street', 0.25, 0.14);
  }],
  fire_m32_gl: [-9, () => layout(0.6, [0, push(env(osc(0.3, sweep(190, 58, 0.06)), 0.001, 0.26), 2), 1.1], [0, env(filt(noise(0.16), 'lp', sweep(2400, 260, 0.08)), 0.001, 0.15), 0.9],
    [0, ring(0.2, [[310, 0.16, 0.4], [465, 0.1, 0.2]]), 0.8], [0.24, clack(1100, 0.08), 0.35], [0.34, tick(2100), 0.3])],
  fire_flamethrower: [-11, () => flamer(0.7)],

  // 换弹与机件
  reload_pistol: [-15, () => space(layout(0.95, [0, cloth(0.2), 0.12], [0.06, slide(0.1, 1500, 2300), 0.4], [0.17, clack(1700, 0.05), 0.55], [0.46, clack(1250, 0.06), 0.9], [0.72, slide(0.07, 2600, 1700), 0.5], [0.79, clack(1900, 0.07), 1]), 'room', 0.18, 0.1)],
  reload_rifle: [-15, () => space(layout(1.5, [0, cloth(0.3), 0.14], [0.1, tick(2200), 0.6], [0.16, slide(0.13, 1100, 1900), 0.4], [0.3, clack(900, 0.07), 0.45], [0.75, clack(1050, 0.08), 0.9], [0.84, tick(2000), 0.7],
    [1.14, slide(0.1, 1500, 2700), 0.6], [1.24, clack(1500, 0.08), 0.7], [1.34, clack(1250, 0.1), 1]), 'room', 0.18, 0.1)],
  reload_shotgun: [-15, () => space(layout(1.55, ...[0, 0.32, 0.64].flatMap(t => [[t, slide(0.12, 800, 1500), 0.4], [t + 0.12, clack(rnd(950, 1100), 0.06), 0.75]]), [1.08, pump(), 1]), 'room', 0.18, 0.1)],
  reload_lmg: [-14, () => space(layout(2.3, [0, clack(700, 0.12), 0.7], [0.08, slide(0.2, 700, 1400), 0.4], [0.45, cloth(0.35), 0.2], [0.55, crackle(0.7, 40, 1700, 4200, 0.02), 0.5], [1.3, clack(620, 0.14), 1],
    [1.72, slide(0.16, 1000, 2200), 0.6], [1.88, clack(900, 0.1), 0.8], [2.04, clack(1150, 0.12), 0.95]), 'room', 0.2, 0.12)],
  dry_fire_click: [-17, () => layout(0.12, [0, tick(2500), 1], [0.012, clack(1900, 0.03), 0.5])],
  reload_done: [-16, () => layout(0.25, [0, slide(0.06, 1700, 2700), 0.4], [0.06, clack(1600, 0.08), 1])],
  low_ammo_click: [-19, () => layout(0.12, [0, tick(3400), 1], [0.05, tick(3000), 0.6])],

  // 炮台与诱饵
  turret_mg_fire: [-10, () => shot({ snap: 0.6, bright: 6000, punch: [190, 75, 0.07], bark: 1250, weight: 3.2, blast: 0.07, mech: 0.55, tail: 0.16, wet: 0.25 })],
  turret_sg_fire: [-9, () => then(shot({ snap: 0.5, bright: 5000, punch: [135, 48, 0.18], bark: 780, weight: 4, blast: 0.15, mech: 0, tail: 0.3 }), 0.2, clack(850, 0.1), 0.35)],
  turret_gatling: [-9.5, () => {
    const mix = new Mix(0.2);
    for (let i = 0; i < 4; i++) mix.add(shot({ snap: 0.5, bright: 5200, punch: [150, 62, 0.05], bark: 880, weight: 4, blast: 0.045, mech: 0, wet: 0, tail: 0.01 }), i * 0.03, 0.8);
    return space(mix.x, 'street', 0.25, 0.16);
  }],
  turret_flamer_fire: [-12, () => flamer(0.9)],
  turret_emp_pulse: [-11, () => space(layout(0.9, [0, push(osc(0.5, sweep(1500, 55, 0.3), 'saw'), 1.5).map((v, i, x) => v * (1 - i / x.length) ** 1.5), 0.6], [0, env(osc(0.7, sweep(95, 34, 0.3)), 0.003, 0.7), 1], [0.03, env(arc(0.6, 0.6), 0.002, 0.7), 0.5]), 'street', 0.4, 0.4)],
  mounted_mg: [-8, () => shot({ snap: 0.6, bright: 5600, punch: [125, 42, 0.18], bark: 720, weight: 4.8, blast: 0.13, mech: 0.5, tail: 0.32, wet: 0.35 })],
  decoy_fire_loop: [-13, () => {
    const mix = new Mix(2.4);
    for (const t of [0, 0.11, 0.22, 0.33, 0.85, 0.96, 1.07, 1.6, 1.71, 1.82, 1.93]) mix.add(shot({ snap: 0.6, bright: 4800, bark: 1300, punch: [190, 80, 0.06], blast: 0.07, weight: 3, mech: 0, tail: 0.15 }), t + rnd(0, 0.01), rnd(0.8, 1));
    return filt(mix.x, 'bp', 1500, 0.5); // 小喇叭放出来的枪声，没有低频
  }],

  // 工事、开箱、机关
  fort_place: [-14, () => space(layout(0.7, [0, env(osc(0.16, sweep(120, 55, 0.05)), 0.001, 0.15), 1], [0, env(filt(noise(0.09), 'lp', 1400), 0.001, 0.09), 0.8], [0.16, clack(700, 0.12), 0.7], [0.34, clack(1500, 0.06), 0.5], [0.42, clack(1650, 0.06), 0.5]), 'street', 0.2, 0.2)],
  fort_repair: [-15, () => space(layout(0.95, ...[0, 0.27, 0.54].map(t => [t, clack(rnd(1050, 1250), 0.22), 1]), [0.72, slide(0.18, 1600, 3000, 3), 0.35]), 'street', 0.2, 0.2)],
  armor_repair: [-16, () => space(layout(0.95, [0, cloth(0.28), 0.4], [0.24, slide(0.14, 600, 1100), 0.5], [0.4, env(filt(noise(0.05), 'lp', 1900), 0.001, 0.05), 1], [0.4, ring(0.14, [[430, 0.12, 0.6], [1130, 0.07, 0.4]]), 0.8], [0.62, slide(0.24, 3500, 5200, 0.8), 0.45]), 'room', 0.15, 0.1)],
  loot_open: [-16, () => space(layout(0.75, [0, clack(1300, 0.05), 0.7], [0.1, clack(1450, 0.05), 0.7], [0.2, shape(osc(0.26, line([0, 330], [0.26, 520]), 'saw', 1.4), t => 0.5 * Math.sin(Math.PI * t / 0.26)), 0.16], [0.44, env(filt(noise(0.1), 'lp', 900), 0.002, 0.1), 1]), 'room', 0.2, 0.12)],
  power_switch_on: [-10, () => space(layout(1.7, [0, clack(520, 0.2), 1.1], [0, env(osc(0.24, sweep(110, 48, 0.07)), 0.001, 0.22), 1], [0.05, env(arc(0.35, 0.9), 0.001, 0.35), 0.55],
    [0.12, shape(push(osc(1.5, line([0, 60], [0.7, 100]), 'saw'), 1.5), line([0, 0], [0.6, 0.35], [1.5, 0])), 0.5]), 'hall', 0.3, 0.6)],
  gate_slam: [-7, () => space(layout(1.6, [0, slide(0.34, 420, 900, 2), 0.5], [0.32, push(env(osc(0.7, sweep(85, 32, 0.2)), 0.001, 0.7), 2.4), 1.2], [0.32, push(env(filt(noise(0.4), 'lp', sweep(3000, 200, 0.12)), 0.001, 0.35), 3), 0.8], [0.32, metal(190, 1.2, 0.75), 0.4]), 'hall', 0.5, 1)],
  med_station: [-17, () => layout(1.5, [0, spray(0.5, 1500, 5200, 0.05), 0.2], [0.12, notes(0.13, 0.5, 440, 554, 659, 880), 1])],
  sos_beep: [-18, () => {
    const mix = new Mix(2.4);
    let t = 0;
    for (const long of [0, 0, 0, 1, 1, 1, 0, 0, 0]) { mix.add(beep(760, long ? 0.24 : 0.08), t); t += long ? 0.32 : 0.16; }
    return filt(layout(2.4, [0, mix.x], [0, noise(2.4), 0.05]), 'bp', 1100, 0.8);
  }],
  vault_alarm: [-13, () => space(layout(2.4, ...[0, 0.6, 1.2, 1.8].map(t => [t, shape(horn(0.42, line([0, 640], [0.42, 780]), 1700), line([0, 0], [0.01, 1], [0.38, 1], [0.42, 0]))])), 'hall', 0.3, 0.5)],
  car_alarm_loop: [-14, () => {
    const mix = new Mix(3.2, true);
    for (let i = 0; i < 8; i++) mix.add(shape(horn(0.19, i % 2 ? 1050 : 820, 1900), line([0, 0], [0.008, 1], [0.18, 1], [0.19, 0])), i * 0.2);
    for (let i = 0; i < 2; i++) mix.add(shape(horn(0.7, line([0, 600], [0.35, 1500], [0.7, 600]), 1900), line([0, 0], [0.02, 0.9], [0.66, 0.9], [0.7, 0])), 1.7 + i * 0.75);
    return loopSpace(mix.x, 'street', 0.3);
  }, 'loop'],
  night_siren: [-11, () => space(shape(horn(7.4, t => 210 + 250 * Math.sin(Math.PI * Math.min(1, (t % 3.7) / 3.7)) ** 0.7, 900), line([0, 0], [0.5, 1], [6.8, 1], [7.4, 0])), 'open', 0.6, 1.4)],
  train_horn: [-9, () => {
    const time = 2.6, mix = new Mix(time);
    for (const f of [311, 370, 415, 494, 622]) mix.add(filt(osc(time, line([0, f * 0.97], [0.15, f], [2.3, f], [time, f * 0.96]), 'saw', 0.4), 'lp', 2300), 0, 0.3);
    return space(layout(time, [0, shape(push(mix.x, 1.5), line([0, 0], [0.08, 1], [2.25, 1], [time, 0]))], [0, shape(filt(brown(time), 'lp', 140), line([0, 0.2], [time, 0.8])), 0.9]), 'open', 0.5, 1.3);
  }],

  // 爆炸与投掷物
  claymore_boom: [-7, () => blast({ size: 0.7, crack: 1.2, debris: 0.7 })],
  grenade_frag: [-7, () => blast({ size: 0.9, crack: 1, debris: 0.55 })],
  grenade_flash: [-7.5, () => space(layout(1.8, [0, env(filt(noise(0.2), 'hp', 700), 0.0002, 0.16), 1.3], [0, env(osc(0.2, sweep(210, 70, 0.05)), 0.0005, 0.18), 0.8], [0.03, env(osc(1.7, 3700), 0.02, 1.8), 0.14], [0.03, env(osc(1.7, 5150), 0.02, 1.4), 0.07]), 'street', 0.4, 0.3)],
  grenade_smoke: [-16, () => layout(2.2, [0, env(osc(0.1, sweep(260, 110, 0.04)), 0.001, 0.09), 1.2], [0.02, tick(2200), 0.6], [0.08, spray(2.1, 1100, 6800, 0.12), 0.55])],
  grenade_molotov: [-10, () => space(layout(2, [0, glass(0.55), 0.7], [0.07, env(filt(noise(0.7), 'lp', sweep(1900, 260, 0.35)), 0.06, 0.7), 1.3], [0.1, flames(1.8, 1.1), 0.8]), 'street', 0.25, 0.2)],
  c4_plant: [-17, () => layout(1.15, [0, env(filt(noise(0.06), 'lp', 1300), 0.001, 0.06), 1], [0.16, slide(0.12, 1400, 2300), 0.35], [0.3, clack(1500, 0.05), 0.6], ...[0.55, 0.75, 0.95].map(t => [t, beep(1480, 0.07), 0.55]))],
  c4_boom: [-6, () => blast({ size: 1.4, crack: 1.1, debris: 0.45, tail: 1.4 })],
  phosphorus_drop: [-7.5, () => then(blast({ size: 1, crack: 0.5, fire: 1.6, debris: 0.2 }), 0.18, spray(1.8, 2400, 8500, 0.05), 0.35)],
  tank_explosion: [-6, () => then(blast({ size: 1.9, crack: 0.8, fire: 1.6, debris: 0.5, tail: 1.6 }), 0.42, blast({ size: 1.3, crack: 0.7, debris: 0.5, tail: 0.8 }), 0.75)],
  fuel_blast: [-7, () => blast({ size: 1.15, crack: 0.6, fire: 1.1, debris: 0.3 })],
  gas_blast: [-6, () => layout(4.4, [0, shape(filt(noise(0.24), 'bp', line([0, 300], [0.24, 1400]), 0.8), line([0, 0], [0.24, 1])), 0.35], [0.22, blast({ size: 1.8, crack: 0.4, fire: 0.8, debris: 0.25, tail: 1.6 }), 1])],
  zombie_boomer_boom: [-8, () => space(layout(1.5, [0, blast({ size: 0.5, crack: 0.3, debris: 0, wet: 0.1, tail: 0.1 }), 0.8], [0.01, splat(1.4), 1], [0.14, splat(0.6), 0.6], [0.24, bubbles(0.9, 45, 200, 1100), 0.5], [0.36, splat(0.3), 0.35]), 'street', 0.25, 0.3)],
  a10_dive: [-9, () => {
    const time = 3.4, near = t => Math.exp(-(((t - 2.1) / 0.62) ** 2)) + 0.1, pitch = t => 1.35 - 0.6 / (1 + Math.exp(-(t - 2.1) * 6));
    const jet = filt(noise(time), 'bp', t => 900 * pitch(t) + 1500 * near(t), 0.6), whine = osc(time, t => 1650 * pitch(t), 'saw');
    return space(shape(layout(time, [0, jet, 1.4], [0, whine, 0.12], [0, filt(brown(time), 'lp', 240), 1]), t => near(t) * Math.min(1, t * 3) * Math.min(1, (time - t) * 3)), 'open', 0.35, 1);
  }],
  a10_gun: [-6.5, () => {
    const mix = new Mix(1.5), round = Array.from({ length: 5 }, () => shot({ snap: 0.4, bright: 4200, punch: [130, 52, 0.05], bark: 520, weight: 5, blast: 0.05, mech: 0, wet: 0, tail: 0.01 }));
    for (let t = 0, i = 0; t < 1.25; t += 1 / 65, i++) mix.add(round[i % 5], t, 0.75 * Math.min(1, 0.5 + t * 6));
    return space(push(mix.x, 2), 'open', 0.6, 1.5);
  }],
  heli_approach: [-10, () => {
    const time = 6.4, mix = new Mix(time);
    for (let t = 0; t < time - 0.1; t += 0.088) mix.add(push(env(filt(noise(0.09), 'lp', line([0, 700 + t * 130], [0.09, 160])), 0.006, 0.08), 2.2), t, 1).add(env(osc(0.09, sweep(95, 48, 0.04)), 0.004, 0.08), t, 0.9);
    mix.add(osc(time, t => 1250 + t * 25, 'saw'), 0, 0.03).add(filt(noise(time), 'bp', 2600, 0.6), 0, 0.12);
    return space(shape(mix.x, line([0, 0.06], [4.8, 1], [6.1, 1], [time, 0])), 'open', 0.3, 0.6);
  }],
  flare_launch: [-12, () => space(layout(2, [0, env(osc(0.16, sweep(230, 75, 0.05)), 0.001, 0.15), 0.8], [0, env(filt(noise(0.12), 'lp', 2600), 0.001, 0.12), 0.8],
    [0.05, shape(osc(1.7, line([0, 900], [0.5, 2100], [1.7, 1500]), 'saw', 2), line([0, 0], [0.1, 0.5], [1.7, 0])), 0.16], [0.05, shape(filt(noise(1.8), 'bp', line([0, 1800], [0.5, 4200], [1.8, 2600]), 1), line([0, 0], [0.1, 1], [1.8, 0])), 0.6]), 'open', 0.35, 0.5)],

  // 感染者
  zombie_scream: [-9, () => {
    const call = (scale, gain) => shape(voice(1.9, { pitch: line([0, 330 * scale], [0.25, 820 * scale], [1.1, 900 * scale], [1.9, 420 * scale]), formants: t => [950 + 260 * Math.sin(t * 5), 1750, 3300], rough: 0.5, breath: 0.45, drive: 4 }),
      line([0, 0], [0.09, gain], [1.3, gain], [1.9, 0]));
    return space(layout(1.9, [0, call(1, 1)], [0.02, call(1.47, 0.6)], [0.01, call(0.51, 0.5)]), 'street', 0.5, 0.9);
  }],
  zombie_growl: [-13, () => space(shape(voice(1.25, { pitch: line([0, 78], [0.4, 104], [1.25, 62]), formants: t => [430 + 170 * Math.sin(t * 4.2), 960, 2350], rough: 0.65, breath: 0.4, drive: 3 }), line([0, 0], [0.12, 1], [0.8, 0.8], [1.25, 0])), 'street', 0.3, 0.3)],
  spitter_spit: [-12, () => space(layout(0.85, [0, shape(voice(0.36, { pitch: line([0, 95], [0.36, 150]), formants: () => [520, 1250, 2500], rough: 0.8, breath: 0.9, drive: 3 }), t => Math.sin(Math.PI * t / 0.36) * (0.55 + 0.45 * Math.sin(t * 230))), 0.8],
    [0.34, env(filt(noise(0.16), 'bp', sweep(3200, 900, 0.1), 0.9), 0.002, 0.15), 1.1], [0.38, splat(0.5), 0.6]), 'street', 0.25, 0.2)],
  gas_cough: [-14, () => {
    const cough = pitch => shape(voice(0.3, { pitch: line([0, pitch], [0.3, pitch * 0.62]), formants: () => [620, 1350, 2400], rough: 0.4, breath: 1.3, drive: 2.5 }), line([0, 0], [0.012, 1], [0.09, 0.45], [0.3, 0]));
    return filt(layout(1.8, [0, cough(190)], [0.36, cough(175), 0.85], [0.95, cough(200)], [1.27, shape(filt(noise(0.5), 'bp', 1100, 1), t => Math.sin(Math.PI * t / 0.5)), 0.3]), 'lp', 2100, 1.4); // 闷在面罩里
  }],

  // 战斗反馈
  hit_crit: [-14, () => layout(0.28, [0, tick(4200), 1], [0, ring(0.24, [[2350, 0.22, 0.7], [3520, 0.16, 0.45]]), 0.8], [0, env(osc(0.05, sweep(260, 120, 0.02)), 0.0005, 0.05), 0.7])],
  hit_armor_ricochet: [-13, () => layout(0.6, [0, clack(2200, 0.12), 0.9], [0, metal(1450, 0.3, 0.8), 0.35], [0.02, shape(osc(0.5, sweep(4300, 1700, 0.35), 'triangle', 1), line([0, 0], [0.02, 0.6], [0.5, 0])), 0.35]),],
  armor_break: [-11, () => space(layout(0.9, [0, env(filt(noise(0.06), 'lp', 3500), 0.0004, 0.06), 1.2], [0, env(osc(0.18, sweep(180, 70, 0.05)), 0.001, 0.16), 0.9], [0, env(crackle(0.6, sweep(260, 15, 0.25), 1100, 4600, 0.03), 0.001, 0.6), 0.9], [0.3, beep(980, 0.09), 0.25], [0.44, beep(980, 0.09), 0.25]), 'room', 0.2, 0.12)],
  kill_special: [-14, () => layout(0.9, [0, env(osc(0.22, sweep(120, 52, 0.06)), 0.001, 0.2), 1], [0.02, notes(0.08, 0.55, 392, 587, 784), 0.8])],
  skill_cast: [-14, () => layout(0.75, [0, shape(filt(noise(0.35), 'bp', line([0, 500], [0.35, 3200]), 1.1), line([0, 0], [0.26, 1], [0.35, 0])), 0.7], [0.22, notes(0.05, 0.42, 494, 740), 0.8], [0.22, env(osc(0.2, sweep(150, 65, 0.06)), 0.001, 0.18), 0.8])],
  heartbeat_low_hp: [-13, () => layout(0.85, [0, env(osc(0.24, sweep(82, 40, 0.06)), 0.006, 0.2), 1], [0, env(filt(noise(0.05), 'lp', 260), 0.004, 0.05), 0.8], [0.22, env(osc(0.24, sweep(70, 36, 0.06)), 0.006, 0.2), 0.7])],
  ally_downed: [-14, () => layout(1, ...[0, 0.42].flatMap(t => [[t, shape(filt(osc(0.34, line([0, 560], [0.34, 370]), 'square'), 'lp', 1900), line([0, 0], [0.01, 1], [0.3, 0.8], [0.34, 0])), 0.7]]), [0, env(osc(0.3, sweep(110, 50, 0.1)), 0.002, 0.28), 0.7])],
  revive_done: [-15, () => notes(0.11, 0.6, 330, 440, 554, 660)],
  vote_tick: [-19, () => layout(0.12, [0, tick(1900), 0.8], [0, ring(0.1, [[1150, 0.08, 0.6]]), 0.6])],
  perk_offer: [-15, () => layout(1.1, [0, shape(filt(noise(0.3), 'bp', line([0, 700], [0.3, 4200]), 1), t => Math.sin(Math.PI * t / 0.3)), 0.22], [0.12, notes(0.09, 0.6, 523, 659, 988), 0.9])],
  perk_pick: [-15, () => layout(0.75, [0, clack(1500, 0.06), 0.45], [0.05, notes(0.07, 0.5, 659, 988), 0.9])],
  ui_purchase: [-16, () => layout(0.6, [0, tick(2600), 0.5], [0.03, ring(0.4, [[2093, 0.3, 0.6], [3136, 0.22, 0.4]]), 0.7], [0.11, ring(0.4, [[2637, 0.36, 0.6], [3951, 0.24, 0.4]]), 0.8])],
  loot_red_drop: [-11, () => space(layout(2.2, [0, push(env(osc(0.8, sweep(105, 38, 0.2)), 0.002, 0.8), 2), 1], [0, env(filt(noise(0.3), 'lp', 1500), 0.002, 0.3), 0.4], [0.1, notes(0.1, 1.4, 392, 494, 587, 784, 1175), 0.6], [0.5, crackle(1.2, sweep(55, 6, 0.8), 3200, 7800, 0.12), 0.12]), 'hall', 0.35, 0.7)],

  // 环境与化学反应
  hydrant_burst: [-11, () => space(layout(2, [0, clack(600, 0.25), 0.9], [0, env(osc(0.2, sweep(120, 50, 0.06)), 0.001, 0.2), 0.8], [0.03, spray(1.9, 380, 5200, 0.05), 1], [0.1, bubbles(1.7, 50, 400, 1900), 0.35]), 'street', 0.2, 0.2)],
  water_loop: [-20, () => seamless(layout(8.4, [0, filt(filt(noise(8.4), 'hp', 420), 'lp', 2600), 0.35], [0, bubbles(8.4, 42, 380, 1700), 0.8], [0, filt(brown(8.4), 'lp', 300), 0.2])), 'loop'],
  oil_spill: [-16, () => layout(1.4, [0, splat(1), 0.8], [0.1, shape(filt(noise(1.2), 'lp', 700), line([0, 0], [0.1, 1], [1.2, 0])), 0.7], [0.15, bubbles(1.1, 24, 150, 520), 1])],
  oil_ignite: [-10, () => space(layout(1.7, [0, tick(2600), 0.25], [0.04, env(filt(noise(0.8), 'lp', sweep(1500, 220, 0.4)), 0.09, 0.8), 1.4], [0.04, env(osc(0.5, sweep(85, 40, 0.2)), 0.05, 0.5), 0.8], [0.1, flames(1.5, 1), 0.7]), 'street', 0.25, 0.2)],
  gas_leak: [-17, () => layout(1.7, [0, clack(1300, 0.06), 0.3], [0.02, spray(1.65, 2600, 9000, 0.06), 0.9], [0.02, shape(osc(1.65, 3350, 'sine', 1.5), line([0, 0], [0.1, 1], [1.65, 0])), 0.07])],
  steam_hiss: [-15, () => layout(1.5, [0, spray(1.5, 1700, 8000, 0.015), 1], [0, env(crackle(0.8, 60, 1500, 4500), 0.001, 0.8), 0.3])],
  electric_arc: [-11, () => space(layout(0.65, [0, env(filt(noise(0.03), 'hp', 1500), 0.0002, 0.03), 1.3], [0, env(arc(0.55, 0.65), 0.0005, 0.7), 1]), 'street', 0.3, 0.2)],
  electric_hum: [-16, () => layout(1.6, [0, shape(push(filt(osc(1.6, 100, 'saw'), 'lp', 1300), 1.8), line([0, 0], [0.05, 1], [1.3, 0.8], [1.6, 0])), 0.6], [0, shape(arc(1.6, 0.22), line([0, 1], [1.3, 0.7], [1.6, 0])), 0.7])],
  cryo_burst: [-10, () => space(layout(1.7, [0, env(osc(0.2, sweep(170, 60, 0.06)), 0.001, 0.2), 0.9], [0, spray(1.6, 1300, 9000, 0.008), 1.1], [0.12, env(crackle(1.3, sweep(120, 14, 0.8), 3200, 9000, 0.05), 0.02, 1.4), 0.55]), 'street', 0.25, 0.3)],
  ice_form: [-16, () => layout(1.1, [0, shape(crackle(1.05, line([0, 30], [0.6, 160], [1.05, 20]), 2200, 7800, 0.045), line([0, 0.3], [0.6, 1], [1.05, 0.2])), 1], [0.1, shape(osc(0.8, line([0, 1300], [0.8, 2900]), 'sine', 1), t => Math.sin(Math.PI * t / 0.8)), 0.05], [0.68, tick(2900), 0.8])],
  armor_shatter: [-10, () => space(layout(1.1, [0, clack(1200, 0.12), 0.8], [0, env(osc(0.16, sweep(190, 65, 0.05)), 0.001, 0.15), 0.9], [0.01, glass(0.95, 190), 1.1]), 'street', 0.25, 0.25)],
  wall_slam: [-10, () => space(layout(0.5, [0, push(env(osc(0.26, sweep(125, 48, 0.06)), 0.001, 0.24), 2.2), 1.1], [0, env(filt(noise(0.1), 'lp', 1500), 0.0008, 0.1), 0.9], [0.06, env(crackle(0.4, sweep(130, 12, 0.2), 700, 2600), 0.001, 0.4), 0.35]), 'street', 0.25, 0.15)],
  acid_splash: [-12, () => layout(0.95, [0, splat(0.9), 1], [0.1, spray(0.8, 2700, 8200, 0.03), 0.3], [0.1, bubbles(0.8, 60, 500, 2400), 0.45])],
  acid_sizzle: [-18, () => layout(1.2, [0, shape(filt(noise(1.2), 'hp', 3000), t => (0.5 + 0.5 * Math.sin(t * 47) * Math.sin(t * 29)) * Math.min(1, t * 20) * (1 - t / 1.2)), 0.5], [0, shape(crackle(1.2, 130, 2100, 6500, 0.007), t => 1 - t / 1.2), 0.9], [0, bubbles(1.1, 26, 600, 2000), 0.3])],

  // 威胁配乐
  threat_coastal: [-15, () => threat({
    bpm: 118, root: 36.71, wet: 0.3, chord: [[12, 0.16, 420], [19, 0.1, 480], [27, 0.05, 700]],
    kick: [...steps(0, 16, 1, i => (i % 4 ? 0.65 : 1)), [7.5, 0.6], [15.5, 0.7], [15.75, 0.6]],
    bass: steps(0, 16, 0.5, i => [0, 0, 12, 0, 0, 3, 0, 1][i % 8] + (i >= 24 ? 1 : 0)),
    extra: (mix, beat) => { // 军鼓边和碎镲，催着跑
      for (let i = 0; i < 64; i++) mix.add(env(filt(noise(0.05), 'hp', 6500), 0.0008, 0.04), i * beat / 4, i % 4 === 2 ? 0.2 : 0.08);
      for (let i = 0; i < 8; i++) mix.add(env(filt(noise(0.2), 'bp', 1700, 0.8), 0.001, 0.17), (i * 2 + 1) * beat, 0.35);
    },
  }), 'loop'],
  threat_harbor: [-16, () => threat({
    bpm: 88, root: 32.7, wet: 0.5, chord: [[12, 0.2, 300], [18, 0.1, 360], [24, 0.06, 520]],
    kick: [[0, 1], [0.75, 0.6], [4, 1], [6.5, 0.6], [8, 1], [8.75, 0.6], [12, 1], [14.5, 0.7], [15.25, 0.6]],
    bass: [[0, 0], [1.5, 0], [3, 1], [4, 0], [5.5, 0], [7, -2], [8, 0], [9.5, 0], [11, 1], [12, 6], [13.5, 5], [15, 1]],
    extra: (mix, beat) => { // 码头上敲铁皮的回响
      for (const [step, base, gain] of [[2, 210, 0.3], [6, 175, 0.26], [10, 210, 0.3], [13, 140, 0.34], [14, 260, 0.16]]) mix.add(metal(base, 1.6, 0.72), step * beat, gain * 0.5);
      mix.add(shape(horn(beat * 3, 65.4, 380), t => Math.sin(Math.PI * t / (beat * 3))), 9 * beat, 0.14);
    },
  }), 'loop'],
  threat_winter: [-17, () => threat({
    bpm: 72, root: 34.65, wet: 0.7, chord: [[12, 0.16, 330], [15, 0.1, 420], [22, 0.07, 620], [36, 0.018, 1500]],
    kick: steps(0, 16, 1, () => 0).flatMap(([step]) => (step % 2 ? [] : [[step, 0.9], [step + 0.3, 0.55]])), // 心跳
    bass: [[0, 0], [4, 3], [8, -2], [12, 1]],
    extra: (mix, beat) => { // 冰面上的细响和远处的风
      for (const [step, semitone] of [[1, 48], [3.5, 51], [6, 55], [7, 54], [9, 48], [11.5, 58], [14, 55], [15, 49]]) mix.add(ring(2.4, [[34.65 * 2 ** (semitone / 12), 2.2, 1], [34.65 * 2 ** (semitone / 12) * 2.76, 0.9, 0.25]]), step * beat, 0.05);
      const time = beat * 16, wind = filt(noise(time + 1), 'bp', t => 520 + 260 * Math.sin(2 * Math.PI * t / time), 2.2);
      mix.add(seamless(wind, 1), 0, 0.12);
    },
  }), 'loop'],
};

function flamer(time) {
  return layout(time + 0.1, [0, shape(push(filt(noise(time), 'lp', line([0, 2600], [0.1, 1300], [time, 700]), 0.9), 2), line([0, 0], [0.03, 1], [time * 0.7, 0.8], [time, 0])), 0.9],
    [0, shape(filt(brown(time), 'lp', 220), line([0, 0], [0.05, 1], [time, 0])), 1], [0, shape(filt(noise(time), 'hp', 3800), line([0, 0.6], [0.12, 0.25], [time, 0])), 0.35]);
}

// ---- 生成 ---------------------------------------------------------------

/** 键名和说明以编号表为准，这样新增一个键忘了写配方会立刻发现 */
function listed() {
  const text = fs.readFileSync(path.join(ROOT, 'configs/editor_ids.lua'), 'utf8');
  const block = text.match(/EditorIDs\.sfx = \{([\s\S]*?)\n\}/)[1], groups = [];
  for (const row of block.split('\n')) {
    const title = row.match(/^\s*--\s*(.+)/), item = row.match(/^\s*(\w+)\s*=\s*\d+,(?:\s*--\s*(.*))?/);
    if (title) groups.push({ title: title[1].trim(), items: [] });
    else if (item) groups[groups.length - 1].items.push({ key: item[1], note: (item[2] || '').trim() });
  }
  return groups;
}

function problems(key, x, loop) {
  const m = measure(x), found = [];
  if (!(m.peak > 0.05)) found.push('没有声音');
  if (m.peak > 0.96) found.push(`峰值 ${m.peak.toFixed(2)} 过高`);
  if (x.some(v => !Number.isFinite(v))) found.push('出现无效数值');
  if (Math.abs(m.loud - RECIPES[key][0]) > 1.5) found.push(`响度 ${m.loud.toFixed(1)}，目标 ${RECIPES[key][0]}`);
  if (loop) {
    // 接缝处的跳变不能比素材内部正常的起伏大
    const steps = Float32Array.from({ length: x.length - 1 }, (_, i) => Math.abs(x[i + 1] - x[i])).sort();
    if (Math.abs(x[0] - x[x.length - 1]) > steps[Math.floor(steps.length * 0.999)]) found.push('循环接缝有跳变');
  }
  return [m, found];
}

function page(groups, stats) {
  const row = ({ key, note }) => {
    const { seconds, wave } = stats[key], bars = wave.map((v, i) => `<rect x="${i * 2}" y="${(16 - v * 15).toFixed(1)}" width="1.4" height="${(v * 30 + 0.6).toFixed(1)}"/>`).join('');
    return `<button data-key="${key}"${RECIPES[key][2] ? ' data-loop' : ''}><b>${note.replace(/【.*?】/g, '') || key}</b><small>${key}・${seconds.toFixed(1)} 秒${RECIPES[key][2] ? '・循环' : ''}</small><svg viewBox="0 0 120 32" aria-hidden="true">${bars}</svg></button>`;
  };
  return `<!DOCTYPE html>
<html lang="zh-CN"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>死城撤离音效试听</title>
<style>
:root{color-scheme:dark}
body{margin:0;background:#14171a;color:#e4e2da;font:15px/1.6 "Microsoft YaHei",system-ui,sans-serif}
main{max-width:1120px;margin:0 auto;padding:32px 20px 80px}
h1{font-size:26px;margin:0 0 6px}h2{font-size:16px;margin:34px 0 10px;color:#d9a441;font-weight:600}
p{margin:0;color:#a5a69f;max-width:70ch}
div{display:grid;grid-template-columns:repeat(auto-fill,minmax(250px,1fr));gap:8px}
button{display:grid;grid-template-columns:1fr 96px;column-gap:12px;align-items:center;text-align:left;padding:10px 12px;background:#1d2226;color:inherit;border:1px solid #2c3338;border-radius:6px;font:inherit;cursor:pointer}
button:hover{border-color:#59646b}button:focus-visible{outline:2px solid #d9a441;outline-offset:2px}
button b{font-weight:500;overflow-wrap:anywhere}button small{grid-column:1;color:#8d938f;font-size:12px;overflow-wrap:anywhere}
svg{grid-column:2;grid-row:1/3;width:96px;height:32px;fill:#6d7a80}button.on{border-color:#d9a441}button.on svg{fill:#d9a441}
</style></head><body><main>
<h1>死城撤离音效试听</h1><p>点一下播放，再点一下停止。这些都是 tools/build_audio.mjs 合成的，游戏里用 sfx=generated 选它们。</p>
${groups.map(group => `<h2>${group.title}</h2><div>${group.items.map(row).join('\n')}</div>`).join('\n')}
</main><script>
const playing = new Map();
document.addEventListener('click', event => {
  const button = event.target.closest('button');
  if (!button) return;
  const old = playing.get(button);
  if (old) { old.pause(); old.onended(); return; }
  const audio = new Audio('../../assets/audio/dz_' + button.dataset.key + '.wav');
  audio.loop = 'loop' in button.dataset;
  audio.onended = () => { playing.delete(button); button.classList.remove('on'); };
  playing.set(button, audio);
  button.classList.add('on');
  audio.play();
});
</script></body></html>
`;
}

function main() {
  const args = process.argv.slice(2), check = args.includes('--check'), only = args.filter(arg => !arg.startsWith('--'));
  const groups = listed(), keys = groups.flatMap(group => group.items.map(item => item.key));
  const missing = keys.filter(key => !RECIPES[key]), extra = Object.keys(RECIPES).filter(key => !keys.includes(key));
  if (missing.length || extra.length) {
    console.error(`键名对不上：缺配方 ${missing.join('、') || '无'}；多出来 ${extra.join('、') || '无'}`);
    return 1;
  }
  const stats = {};
  let bad = 0, bytes = 0;
  if (!check) fs.mkdirSync(OUT, { recursive: true });
  for (const key of keys) {
    if (only.length && !only.some(text => key.includes(text))) continue;
    const [loud, make, loop] = RECIPES[key];
    seed(key);
    const x = master(make(), loud, Boolean(loop)), [m, found] = problems(key, x, loop);
    const cell = Math.ceil(x.length / 60);
    stats[key] = { ...m, wave: Array.from({ length: 60 }, (_, i) => x.subarray(i * cell, (i + 1) * cell).reduce((a, v) => Math.max(a, Math.abs(v)), 0)) };
    bad += found.length > 0;
    if (found.length || args.includes('--list')) {
      console.log(`${found.length ? 'FAIL' : '    '} ${key.padEnd(22)} ${m.seconds.toFixed(2)}s 峰值 ${m.peak.toFixed(2)} 响度 ${m.loud.toFixed(1)} 亮度 ${m.bright.toFixed(0)} 低频 ${(m.bass * 100).toFixed(0)}% ${found.join('，')}`);
    }
    const data = wav(x);
    bytes += data.length;
    if (!check) fs.writeFileSync(path.join(OUT, `dz_${key}.wav`), data);
  }
  if (!check && !only.length) {
    fs.mkdirSync(path.join(ROOT, 'docs/previews'), { recursive: true });
    fs.writeFileSync(path.join(ROOT, 'docs/previews/audio.html'), page(groups, stats));
  }
  const total = Object.values(stats).reduce((sum, item) => sum + item.seconds, 0);
  console.log(`${check ? '检查' : '生成'} ${Object.keys(stats).length} 个音效，共 ${total.toFixed(0)} 秒、${(bytes / 1048576).toFixed(1)} MB，${bad} 个有问题`);
  return bad ? 1 : 0;
}

process.exit(main());
