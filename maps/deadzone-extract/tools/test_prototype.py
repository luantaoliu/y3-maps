#!/usr/bin/env python3
"""
网页原型测试
=======================================================================
1. 对拍：随机数、城市生成、出货和理化反应是 JS 移植，用同一批种子、同一套输入分别跑
   Lua 与 JS，逐字比较输出，任何一边改了规则而另一边没跟上都会失败。
   城市的每个字段都比：三张图各用一批固定种子，再把各自的街道骨架逐张点名跑一遍。
2. 试跑：网页的单局模拟不碰页面元素，用脚本玩家在三张图上各打几局，检查没有异常、
   没有非数值、能走到撤离结算，并且用到的每个音效键在网页里都有合成配方。

  uv run --with lupa python tools/test_prototype.py      # 需要 Node.js 18+
"""
import json
import re
import shutil
import subprocess
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

from lupa.lua54 import LuaRuntime

import build_prototype_data as builder

SEEDS = [100000, 123456, 582914, 777777, 999999]
WIDE_SEEDS = 30     # 每张图再扫这么多种子，只比整座城的摘要
# [地图, 种子]：第一次裁到的窗口盖不出城、要重来的种子，两边必须重来出同一座城
TRICKY = [[1, 273100], [2, 520056], [2, 426005], [3, 337724]]

LUA_SIDE = r"""
local seeds, wide, tricky = ...
local Mock = require('tools.y3_mock').install({ players = 0 })
local Prng = require('shared.scripts.world.prng')
local Gen = require('shared.scripts.world.city_generator')
local World = require('shared.scripts.world.reaction_world')
local City = require('scripts.core.city')
local Roster = require('configs.maps_roster')
local Roller = require('scripts.core.loot_roller')
local Laws = require('configs.world_laws')
local Blocks = require('configs.city_blocks')
local out = {}
local function say(...) out[#out + 1] = string.format(...) end
local function join(list, fn)
    local t = {}
    for i, v in ipairs(list) do t[i] = fn(v) end
    return table.concat(t, ' ')
end

-- 随机源
local rng = Prng.new(20260101)
say('prng %s', join({ 1, 2, 3, 4, 5, 6 }, function() return tostring(rng:next()) end))
say('fork %d %d', rng:fork('loot').seed, Prng.hash(582914, '物资'))

-- 一座城的全部字段，每行「字段名 内容」。JS 的格子下标从 0 起，这里统一减 1
local function describe(l)
    local lines = {}
    local function row(name, text) lines[#lines + 1] = name .. ' ' .. text end
    local function cells(list) return table.concat(list, '+', 1, #list):gsub('%d+', function(n) return string.format('%d', n - 1) end) end
    local function all(fn)
        local t = {}
        for i = 1, l.width * l.width do t[i] = tostring(fn(i)) end
        return Prng.hash(0, table.concat(t, ','))
    end
    local steps = Gen.distances(l, l.landmarks.squad_spawn.x, l.landmarks.squad_spawn.y)
    row('grid', string.format('%d %d %d %d corner %d%d', l.seed, l.width, l.cell, l.origin, l.corner[1], l.corner[2]))
    row('cells', all(function(i) return l.cells[i] end) .. ' ' .. Gen.fingerprint(l))
    row('surface', all(function(i) return l.surface[i] end))
    row('zone', all(function(i) return l.zone[i] end))
    row('skins', all(function(i) return l.skins[i] or '-' end))
    row('steps', all(function(i) return steps[i] or -1 end))
    row('blocks', join(l.blocks, function(b)
        return string.format('%s/%s/%s/%d@%d,%d[%d,%d,%d,%d]', b.kind, b.district, b.theme, b.area, b.x, b.y, b.x0, b.y0, b.x1, b.y1)
    end))
    row('anchors', join(l.crates, function(c) return string.format('%s/%s/%s@%d,%d', c.district, c.theme, c.hidden, c.x, c.y) end))
    row('slots', join(l.prop_slots, function(s) return string.format('%s@%d,%d', s.district, s.x, s.y) end))
    row('spawns', join(l.spawns, function(s) return string.format('%s@%d,%d', s.district, s.x, s.y) end))
    row('doors', join(l.doors, function(d) return string.format('%s@%d,%d', d.open, d.x, d.y) end))
    row('landmarks', join(Blocks.landmarks, function(lm)
        local at = l.landmarks[lm.key]
        return string.format('%s/%s@%d,%d', lm.key, at.district, at.x, at.y)
    end))
    row('safehouses', join(l.safehouses, function(h)
        return string.format('%s/%s@%d,%d doors %s floor %s', h.key, h.district, h.x, h.y, cells(h.doors), cells(h.floor))
    end))
    for _, name in ipairs({ 'gates', 'barricades' }) do
        row(name, join(l[name], function(g) return string.format('%d,%d %s %d %s', g.x, g.y, g.vertical, g.detour, cells(g.cells)) end))
    end
    row('covers', join(l.covers, function(c) return string.format('%d,%d %s', c.x, c.y, c.vertical) end))
    return lines
end
local function say_layout(name, layout)
    say('layout %s %s', name, layout.skeleton)
    for _, line in ipairs(describe(layout)) do out[#out + 1] = line end
end

local function digest(map, seed)
    local layout = Gen.generate(Blocks, seed, map.skeletons)
    say('digest map%d %d %s %d', map.id, seed, layout.skeleton, Prng.hash(0, table.concat(describe(layout), '\n')))
end

-- 每张图点名跑一遍自己的每张骨架；再不点名扫一批种子，只比摘要
for _, map in ipairs(Roster.LIST) do
    for n, id in ipairs(map.skeletons) do
        say_layout('map' .. map.id, Gen.generate(Blocks, seeds[1] + map.id * 100 + n, { id }))
    end
    for n = 1, wide do digest(map, 200000 + n * 7919 + map.id) end
end
for _, t in ipairs(tricky) do digest(Roster.LIST[t[1]], t[2]) end

-- 城市、物件、选箱
for _, seed in ipairs(seeds) do
    for _, map in ipairs(Roster.LIST) do
        City.generate(map, seed)
        say_layout('map' .. map.id, City.layout)
        say('city %d map%d %d', seed, map.id, Gen.fingerprint(City.layout))
        say('props %s', join(City.props, function(p) return p.id .. '@' .. p.x .. ',' .. p.y end))
        say('pools %s', join(City.pools, function(p) return p.x .. ',' .. p.y end))
        local crates = City.pick_crates(Prng.new(Prng.hash(seed, 'anchors')), { green = 10, yellow = 10, red = 8 })
        say('crates %s', join(crates, function(c) return c.zone .. ':' .. c.theme .. '@' .. c.x .. ',' .. c.y end))
        for i, c in ipairs(crates) do
            local drops = Roller.roll(Prng.new(Prng.hash(seed, 'crate' .. i)), c.zone, c.theme, {
                map_cfg = map, luck = 1, red_mult = map.difficulty.red_mult, value_mult = map.rules.loot_value_mult,
                ammo_mult = map.sensitivity.loose_ammo, calibers = { rifle_556 = true }, pity = i % 9,
            })
            say('loot %s', join(drops, function(d) return d.kind .. ':' .. d.id .. ':' .. (d.amount or d.value) end))
        end
    end
end

-- 理化反应：把所有物件和怪物材质随机撒在一起，用各种刺激轮流搅动
local Props = require('configs.street_props')
local ids = { 'hydrant', 'fuel_drum', 'transformer', 'gas_valve', 'cryo_tank', 'container', 'wrecked_car' }
local bursts = { 'frag', 'molotov', 'cryo_grenade', 'boomer_blast', 'hydrant_break', 'acid_glob', 'claymore', 'fuel_leak' }
for _, seed in ipairs(seeds) do
    local r = Prng.new(seed)
    local world = World.new(Laws, {
        blocked = function(x, y) return x > 1500 or (y > 700 and y < 840) end,
        cue = function(name, x, y) say('cue %s %.3f %.3f', name, x, y) end,
        noise = function(_, _, radius) say('noise %d', radius) end,
        breach = function() say('breach') end,
    })
    local list = {}
    for i = 1, 40 do
        local cfg = i <= 22 and Props.get(r:pick(ids)) or nil
        local e = { x = r:int(-900, 1400), y = r:int(-900, 1400), team = cfg and 'prop' or (i > 36 and 'squad' or 'zombie') }
        if cfg then
            e.material, e.radius, e.solid, e.integrity = cfg.material, cfg.radius, cfg.solid, cfg.integrity
            e.payload, e.emitter, e.anchored = cfg.payload, cfg.emitter, true
        else
            e.material, e.radius, e.integrity, e.living, e.mass = r:chance(400) and 'armor' or 'flesh', 40, 300, true, 1
            e.place = function(x, y) e.x, e.y = x, y end
        end
        list[i] = world:add(e)
    end
    for step = 1, 60 do
        world:tick(0.25)
        if step % 5 == 0 then
            world:burst(r:pick(bursts), r:int(-900, 1400), r:int(-900, 1400), { angle = r:int(0, 359) })
        end
        for _, e in ipairs(list) do
            if e.place and not e.gone then e.x = e.x + r:int(-20, 20) end
        end
    end
    for i, e in ipairs(list) do
        say('entity %d %s %.3f %.3f %.3f %.3f', i, tostring(e.gone or false), e.x, e.y, e.integrity, e.speed_mult)
    end
end
return table.concat(out, '\n')
"""

JS_SIDE = r"""
const { Prng, City, Loot, ReactionWorld } = Core, out = [];
const f3 = v => { const s = v.toFixed(3); return s === '-0.000' ? '0.000' : s; };
const say = s => out.push(s);
const rng = new Prng(20260101);
say('prng ' + [1, 2, 3, 4, 5, 6].map(() => rng.next()).join(' '));
say('fork ' + rng.fork('loot').seed + ' ' + Prng.hash(582914, '物资'));
const describe = l => {
  const all = fn => { const t = []; for (let i = 0; i < l.width ** 2; i++) t.push(fn(i)); return Prng.hash(0, t.join(',')); };
  const row = (list, fn) => list.map(fn).join(' '), spawn = l.landmarks.squad_spawn, steps = City.distances(l, spawn.x, spawn.y);
  const block = g => `${g.x},${g.y} ${g.vertical} ${g.detour} ${g.cells.join('+')}`, spot = s => `${s.district}@${s.x},${s.y}`;
  return [
    `grid ${l.seed} ${l.width} ${l.cell} ${l.origin} corner ${l.corner.join('')}`,
    `cells ${all(i => l.cells[i])} ${City.fingerprint(l)}`, `surface ${all(i => l.surface[i])}`, `zone ${all(i => l.zone[i])}`,
    `skins ${all(i => l.skins[i] ?? '-')}`, `steps ${all(i => steps[i])}`,
    'blocks ' + row(l.blocks, b => `${b.kind}/${b.district}/${b.theme}/${b.area}@${b.x},${b.y}[${b.x0},${b.y0},${b.x1},${b.y1}]`),
    'anchors ' + row(l.crates, c => `${c.district}/${c.theme}/${c.hidden}@${c.x},${c.y}`),
    'slots ' + row(l.prop_slots, spot), 'spawns ' + row(l.spawns, spot),
    'doors ' + row(l.doors, d => `${d.open}@${d.x},${d.y}`),
    'landmarks ' + row(DATA.city.landmarks, ({ key }) => { const at = l.landmarks[key]; return `${key}/${at.district}@${at.x},${at.y}`; }),
    'safehouses ' + row(l.safehouses, h => `${h.key}/${h.district}@${h.x},${h.y} doors ${h.doors.join('+')} floor ${h.floor.join('+')}`),
    'gates ' + row(l.gates, block), 'barricades ' + row(l.barricades, block),
    'covers ' + row(l.covers, c => `${c.x},${c.y} ${c.vertical}`),
  ];
};
const sayLayout = (name, l) => { say(`layout ${name} ${l.skeleton}`); out.push(...describe(l)); };
function digest(map, seed) {
  const l = City.generate(DATA.city, seed, map.skeletons);
  say(`digest map${map.id} ${seed} ${l.skeleton} ${Prng.hash(0, describe(l).join('\n'))}`);
}
for (const map of DATA.maps) {
  map.skeletons.forEach((id, n) => sayLayout('map' + map.id, City.generate(DATA.city, SEEDS[0] + map.id * 100 + n + 1, [id])));
  for (let n = 1; n <= WIDE_SEEDS; n++) digest(map, 200000 + n * 7919 + map.id);
}
for (const [id, seed] of TRICKY) digest(DATA.maps[id - 1], seed);
for (const seed of SEEDS) for (const map of DATA.maps) {
  const layout = City.build(DATA, map, seed);
  sayLayout('map' + map.id, layout);
  say(`city ${seed} map${map.id} ${City.fingerprint(layout)}`);
  say('props ' + layout.props.map(p => `${p.id}@${p.x},${p.y}`).join(' '));
  say('pools ' + layout.pools.map(p => `${p.x},${p.y}`).join(' '));
  const crates = City.pickCrates(layout, map, new Prng(Prng.hash(seed, 'anchors')), { green: 10, yellow: 10, red: 8 });
  say('crates ' + crates.map(c => `${c.zone}:${c.theme}@${c.x},${c.y}`).join(' '));
  crates.forEach((c, i) => {
    const { drops } = Loot.roll(DATA, new Prng(Prng.hash(seed, 'crate' + (i + 1))), c.zone, c.theme, {
      map, luck: 1, red_mult: map.difficulty.red_mult, value_mult: map.rules.loot_value_mult,
      ammo_mult: map.sensitivity.loose_ammo, calibers: { rifle_556: true }, pity: (i + 1) % 9 });
    say('loot ' + drops.map(d => `${d.kind}:${d.id}:${d.amount ?? d.value}`).join(' '));
  });
}
const ids = ['hydrant', 'fuel_drum', 'transformer', 'gas_valve', 'cryo_tank', 'container', 'wrecked_car'];
const bursts = ['frag', 'molotov', 'cryo_grenade', 'boomer_blast', 'hydrant_break', 'acid_glob', 'claymore', 'fuel_leak'];
for (const seed of SEEDS) {
  const r = new Prng(seed), list = [];
  const world = new ReactionWorld(DATA.laws, {
    blocked: (x, y) => x > 1500 || (y > 700 && y < 840),
    cue: (name, x, y) => say(`cue ${name} ${f3(x)} ${f3(y)}`), noise: (x, y, radius) => say('noise ' + radius), breach: () => say('breach'),
  });
  for (let i = 1; i <= 40; i++) {
    const cfg = i <= 22 ? DATA.props.LIST[r.pick(ids)] : null;
    const e = { x: r.int(-900, 1400), y: r.int(-900, 1400), team: cfg ? 'prop' : i > 36 ? 'squad' : 'zombie' };
    if (cfg) Object.assign(e, { material: cfg.material, radius: cfg.radius, solid: cfg.solid, integrity: cfg.integrity,
      payload: cfg.payload, emitter: cfg.emitter, anchored: true });
    else Object.assign(e, { material: r.chance(400) ? 'armor' : 'flesh', radius: 40, integrity: 300, living: true, mass: 1,
      place: (x, y) => { e.x = x; e.y = y; } });
    list.push(world.add(e));
  }
  for (let step = 1; step <= 60; step++) {
    world.tick(0.25);
    if (step % 5 === 0) world.burst(r.pick(bursts), r.int(-900, 1400), r.int(-900, 1400), { angle: r.int(0, 359) });
    for (const e of list) if (e.place && !e.gone) e.x += r.int(-20, 20);
  }
  list.forEach((e, i) => say(`entity ${i + 1} ${!!e.gone} ${f3(e.x)} ${f3(e.y)} ${f3(e.integrity)} ${f3(e.speedMult)}`));
}
process.stdout.write(out.join('\n'));
"""


# 脚本玩家：传送搜箱，再去撤离点守到登机。god 局检查流程，普通局检查倒地与失败结算
JS_RAIDS = r"""
const used = new Set(), D = DATA;
for (const k of ['cue', 'fx', 'say', 'loot', 'wall']) Game.out[k] = () => {};
Game.out.sfx = (key, x, y, opts) => { if (!(opts && opts.gun)) used.add(key); };
Game.out.cue = name => { const c = D.cues[name]; if (c && c.sfx) used.add(c.sfx); };
function raid(map, seed, god, minutes) {
  let end = null;
  Game.out.end = r => { end = r; };
  const G = Game.start({ map, seed, lootSeed: seed, modules: god ? D.modules.order : [] }), p = G.p, A = Game.actions;
  const input = { ax: 0, ay: 0, mx: 0, my: 0, fire: false }, go = o => { for (const m of [p, G.ally]) { m.x = o.x; m.y = o.y; } };
  for (let i = 0, stage = 0; i < minutes * 1800 && !end; i++) {
    let near = null, best = 900;
    for (const z of G.zombies) {
      if (!Number.isFinite(z.x + z.y + z.hp)) throw new Error('感染者出现非数值：' + z.type);
      const d = Math.hypot(z.x - p.x, z.y - p.y);
      if (d < best && Game.seen(p, z)) { best = d; near = z; }
    }
    input.fire = !!near && !p.busy;
    if (near) { input.ax = near.x; input.ay = near.y; }
    const back = G.ext && Math.hypot(G.ext.x - p.x, G.ext.y - p.y) > 90;
    [input.mx, input.my] = back ? [G.ext.x - p.x, G.ext.y - p.y] : p.busy || G.ext ? [0, 0] : [Math.sin(i / 40), Math.cos(i / 55)];
    if (i % 90 === 10) A.interact();
    if (p.hp < 120) A.heal();
    if (i % 300 === 0 && stage < 6) { const c = G.crates.find(o => !o.opened && !o.hidden); if (c) go(c); stage++; }
    else if (stage === 6 && !G.ext) { G.switchesOn = 9; G.powerLocked = false; G.time = Math.max(G.time, 60); go(G.exits[seed % G.exits.length]); A.call(); }
    if (G.ext && i % 60 === 0) { A.fort(); A.device(); A.vote(map === 1 && G.ext.extra === 0); if (G.ext.left > 12 && god && !G.ext.extra) G.ext.left -= 2; }
    if (i % 240 === 0) { G.strikes = 1; Game.throwNow(p.x + 400, p.y); Game.airStrike(i % 480 ? 'strafe' : 'phosphorus', p.x + 700, p.y); }
    if (god) p.hp = G.ally.hp = 1e6;
    Game.step(1 / 30, input);
    if (![p.x, p.y, p.hp, p.value, G.heat].every(Number.isFinite)) throw new Error('玩家数据出现非数值');
  }
  return { map, seed, god, end: end && end.result, sec: Math.round(G.time), kills: G.stats.kills, env: G.stats.env, crates: G.stats.crates, value: Math.round(p.value) };
}

// ---------- 警报闸门、安全屋、尸潮导演：按 survival_flow.lua 的数值逐条过 ----------
const F = D.flow, City = Core.City, CELL = D.city.cell_size, said = [], flow = [];
const expect = (name, ok, info) => { if (!ok) flow.push(name + (info === undefined ? '' : '：' + JSON.stringify(info))); };
const near = (a, b, slack) => Math.abs(a - b) <= slack;
///开一局安静的：没有游荡怪，箱子和机关都不抢 F
function quiet(map, seed) {
  said.length = 0;
  Game.out.end = () => {};
  Game.out.say = text => said.push(text);
  const G = Game.start({ map, seed, lootSeed: seed, modules: [] });
  const L = G.layout, still = { ax: 0, ay: 0, mx: 0, my: 0, fire: false };
  const center = i => ({ x: L.origin + (i % L.width + 0.5) * CELL, y: L.origin + (Math.floor(i / L.width) + 0.5) * CELL });
  const put = (o, at) => { o.x = at.x; o.y = at.y; };
  G.zombies.length = 0; G.nextAmbient = 1e9; G.props = [];
  // 记下每一只从巷子里来的：什么时候、哪一种、从多远处冒出来
  const sent = [], push = Array.prototype.push;
  G.spawnQueue.push = function (q) { if (q.at) sent.push({ type: q.type, sec: G.dir.sec, phase: G.dir.phase, far: Math.hypot(q.at.x - G.p.x, q.at.y - G.p.y), seen: Game.seen(q.at, G.p) }); return push.call(this, q); };
  const run = (sec, each) => { for (let i = 0; i < sec * 30 && !G.over; i++) { if (each) each(); Game.step(1 / 30, still); } };
  const label = () => { run(0.1); return G.p.focus ? G.p.focus.label : ''; };
  return { G, L, center, put, run, label, sent };
}

function checkGate(map, seed) {
  const { G, L, center, put, run, label, sent } = quiet(map, seed), g = G.gates[0], C = F.gate, tag = `图${map} 闸门`;
  // 站到闸门边上能走的一格
  const beside = [-1, 1, -L.width, L.width].map(d => g.cells[0] + d).find(i => L.cells[i] === City.OPEN), shut = [...L.cells];
  put(G.p, center(beside)); put(G.ally, center(beside));
  expect(tag + '提示', label() === `打开警报闸门（省 ${Math.floor(g.detour * CELL / 100)} 米，会引来尸潮）`, G.p.focus && G.p.focus.label);
  Game.actions.interact();
  run(C.seconds * Game.Tuning.final('interact') - 0.2);
  expect(tag + '读条没走完就开了', !g.opened);
  const safe = () => { G.p.hp = G.ally.hp = 1e6; G.p.pinnedUntil = 0; G.zombies.length = 0; };
  run(0.6, safe);
  expect(tag + '读条后没打开', g.opened && g.cells.every(i => L.cells[i] === City.DOOR) && G.stats.gates === 1);
  expect(tag + '开门动了别的格子', L.cells.every((c, i) => c === shut[i] || g.cells.includes(i)));
  run(C.wave_gap * 4, safe);
  // 一共 waves 波，每波同样多的普通感染者，特感只跟第一波来
  const plain = sent.filter(q => !C.special[q.type]), secs = [...new Set(sent.map(q => q.sec))], waves = secs.map(t => plain.filter(q => q.sec === t).map(q => q.type).join());
  expect(tag + '波次', secs.length === C.waves && secs[1] - secs[0] === C.wave_gap && waves.every(w => w && w === waves[0]), secs);
  for (const type in C.special) expect(tag + '特感', sent.filter(q => q.type === type).every(q => q.sec === secs[0]) && sent.some(q => q.type === type));

  // 换一道门用炸药炸
  const b = G.gates[1], doorstep = [-1, 1, -L.width, L.width].map(d => b.cells[0] + d).find(i => L.cells[i] === City.OPEN);
  safe(); put(G.p, center(doorstep)); put(G.ally, G.p); G.p.throws = { c4_charge: 1 };
  Game.throwNow(b.x, b.y); run(6, safe);
  expect(tag + 'C4 炸不开', b.opened && b.cells.every(i => L.cells[i] === City.DOOR) && G.stats.gates === 2 && said.includes('闸门被炸开，警报响了！'), said.slice(-3));
}

function checkHouse(map, seed) {
  const { G, L, center, put, run, label } = quiet(map, seed), h = G.houses.find(o => o.transit), S = F.safehouse, tag = `图${map} 安全屋`, p = G.p, a = G.ally;
  const seat = h.seats[0], outside = center(City.indexAt(L, L.landmarks.comms_hub.x, L.landmarks.comms_hub.y));
  const crate = G.crates[0]; crate.hidden = false; crate.opened = false; put(crate, h.seats.at(-1));
  for (const c of G.crates) if (c !== crate) c.opened = true;
  p.hp = 50; p.armor.dur = 1; p.meds.bandage = 0; for (const k in p.ammo) p.ammo[k] = 0;
  put(p, seat); put(a, outside);
  run(1.1);
  expect(tag + '抵达赏金', G.bounty === S.bounty && G.stats.houses === 1, [G.bounty, G.stats.houses]);
  expect(tag + '没给箱子让 F', !label().includes('补给') && !label().includes('关门'), label());
  crate.opened = true;
  expect(tag + '补给提示', label() === '领取补给', label());
  Game.actions.interact(); run(S.supply_sec + 0.2);
  const kinds = [...new Set(p.guns.slice(0, 2).filter(Boolean).map(g => D.weapons[g.id].ammo_type))];
  expect(tag + '补给数量', p.meds.bandage === 1 && near(p.armor.dur, p.armor.max * S.armor_ratio, 0.01) && kinds.every(k => p.ammo[k] > 0), [p.meds, p.armor.dur, p.ammo]);
  expect(tag + '补给能领两次', label() === '关门休整', label());

  Game.actions.interact(); run(S.close_sec + 0.2);
  expect(tag + '丢下队友也关了门', !h.closed && said.at(-1).startsWith('队友还没进屋'), said.at(-1));
  put(a, h.seats[1] || seat);
  const z = Game.spawn('walker', h.seats.at(-1).x, h.seats.at(-1).y); z.hp = 1e9; z.stun = 0;
  p.hp = a.hp = 1e6; Game.actions.interact(); run(S.close_sec + 0.2, () => put(z, h.seats.at(-1)));
  expect(tag + '屋里有感染者也关了门', !h.closed && said.at(-1).startsWith('屋里还有感染者'), said.at(-1));
  G.zombies.length = 0; put(p, seat); put(a, h.seats[1] || seat); p.hp = p.maxHp * 0.5; a.hp = a.maxHp;
  run(0.2); Game.actions.interact(); run(S.close_sec + 0.1);
  const closedAt = G.time;
  expect(tag + '关不上门', h.closed && h.doors.every(i => L.cells[i] === City.SEALED), said.at(-1));
  expect(tag + '关门后外面还能走进来', h.floor.size > 0 && ![...h.floor].some(i => G.reached[i]));
  expect(tag + '开门提示', label().startsWith('开门（还能撑'), label());

  // 外面围一圈感染者：撑住的时间里谁也进不来
  for (const i of h.doors) for (const d of [-1, 1, -L.width, L.width]) if (!City.solidAt(L, center(i + d).x, center(i + d).y) && !h.floor.has(i + d)) { const w = Game.spawn('walker', center(i + d).x, center(i + d).y, true); w.hp = 1e9; }
  const crowd = G.zombies.length;
  run(10); const healed = p.hp / p.maxHp;
  expect(tag + '回血速度', near(healed, Math.min(S.heal_cap, 0.5 + 10 * S.heal_ratio), 0.06), healed);
  let slipped = false;
  run(S.hold_sec - (G.time - closedAt) - 1, () => { slipped ||= G.zombies.some(o => h.floor.has(City.indexAt(L, o.x, o.y))); });
  expect(tag + '关着门还是进来了感染者', crowd > 0 && !slipped, crowd);
  expect(tag + '回血上限', near(p.hp / p.maxHp, S.heal_cap, 0.001), p.hp / p.maxHp);
  expect(tag + '没有预警', said.some(t => t.includes('门快撑不住了')));
  p.hp = a.hp = 1e6; run(2, () => { p.hp = a.hp = 1e6; });
  expect(tag + '到时没被撞开', !h.closed && near(h.readyAt - closedAt, S.hold_sec + S.cooldown, 1.5) && h.doors.every(i => L.cells[i] === City.DOOR), h.readyAt - closedAt);
  G.zombies.length = 0; G.spawnQueue.length = 0;
  expect(tag + '冷却提示', label().startsWith('门还在修') && G.p.focus.idle, label());
  G.time = h.readyAt; run(0.1); G.zombies.length = 0;
  Game.actions.interact(); run(S.close_sec + 0.2);
  expect(tag + '冷却后关不上', h.closed, said.at(-1));
  Game.actions.interact();
  expect(tag + '从里面打不开', !h.closed && h.readyAt > G.time);
  Game.actions.interact(); h.readyAt = 0; run(0.1); Game.actions.interact(); run(S.close_sec + 0.2);
  const door = center(h.doors[0]); G.world.ports.breach(door.x, door.y, 80);
  expect(tag + '门被炸开后还算关着', !h.closed && h.doors.every(i => L.cells[i] === City.DOOR));
}

function checkDirector(map, seed) {
  const { G, run, sent } = quiet(map, seed), C = F.director, d = G.dir, tag = `图${map} 导演`, p = G.p, a = G.ally, log = [];
  const hub = G.hub; p.x = hub.x; p.y = hub.y; a.x = hub.x + 60; a.y = hub.y; a.mode = 'hold';
  let phase = d.phase;
  const watch = () => {
    p.hp = p.maxHp; a.hp = a.maxHp;
    if (d.phase !== phase) log.push([phase = d.phase, d.sec]);
    if (d.phase !== 'rush' || d.sec - d.since > 9) G.zombies.length = 0;
  };
  const ammo = k => p.ammo[k] || 0, kind = D.weapons[Game.gun().id].ammo_type; p.ammo[kind] = 0;
  run(C.grace_sec + C.build_max + C.rush_sec + C.relax_sec + 15, watch);
  const at = name => (log.find(([n]) => n === name) || [])[1];
  expect(tag + '阶段顺序', log.slice(0, 4).map(r => r[0]).join() === 'build,rush,relax,build', log);
  expect(tag + '平静期', at('build') === C.grace_sec, log);
  expect(tag + '骚动时长', at('rush') - at('build') >= C.build_min && at('rush') - at('build') <= C.build_max, log);
  expect(tag + '尸潮时长', at('relax') - at('rush') >= 8 && at('relax') - at('rush') <= C.rush_sec, log);
  expect(tag + '喘息时长', log[3] && log[3][1] - at('relax') === C.relax_sec, log);
  // 骚动期每 group_every 秒一小股；尸潮只在开头推一次；喘息期一只都不来
  const times = (name, types) => [...new Set(sent.filter(q => q.phase === name && types[q.type] && q.sec <= log[3]?.[1]).map(q => q.sec))];
  expect(tag + '小股', times('build', C.group).join() === [1, 2].map(n => at('build') + n * C.group_every).filter(t => t < at('rush')).join(), times('build', C.group));
  expect(tag + '尸潮', times('rush', C.rush).join() === String(at('rush')) && !sent.some(q => q.phase === 'relax' || q.phase === 'calm'), times('rush', C.rush));
  // 中心可能取队友（站在 60 外），落点每轴再抖 45，合起来最多偏 125
  expect(tag + '刷在眼皮底下', sent.every(q => q.far >= C.spawn[0] - 125 && q.far <= C.spawn[1] + 125 && !(q.seen && q.far < D.balance.vision.day)), sent.filter(q => q.seen).length);
  expect(tag + '守住奖励', G.stats.held === 1 && G.bounty === C.spoils.cash && ammo(kind) > 0, [G.stats.held, G.bounty, ammo(kind)]);

  // 骚动期挨打到顶：直接放一马，不落井下石，也不算守住
  d.phase = 'build'; d.since = d.sec; d.length = 999; d.stress = 0;
  p.hp = p.maxHp; run(1.1, () => {}); p.hp = p.maxHp * (1 - (C.stress_peak + C.stress_decay * 2) / C.stress_hurt); run(1.1);
  expect(tag + '压力到顶没有喘息', d.phase === 'relax' && G.stats.held === 1, [d.phase, d.stress]);
}
const FLOW_CASES = [];
for (const [map, seed] of [[1, 400004], [2, 400003], [3, 400005]]) for (const check of [checkGate, checkHouse, checkDirector]) {
  try { check(map, seed); } catch (e) { flow.push(`图${map} ${check.name} 抛错：${e.stack.split('\n').slice(0, 3).join(' | ')}`); }
  FLOW_CASES.push(check.name);
}
const rows = [];
for (const map of [1, 2, 3]) { rows.push(raid(map, 582914 + map, true, 9)); rows.push(raid(map, 777777, false, 4)); }
const silent = [...used].filter(k => k !== 'footstep' && !Sound.BANK[k]);
process.stdout.write(JSON.stringify({ rows, silent, keys: used.size, flow, cases: FLOW_CASES.length }));
"""


def block(page: str, name: str) -> str:
    return re.search(rf'<script id="{name}"[^>]*>(.*?)</script>', page, re.S).group(1)


def lua_output() -> str:
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.globals().package.path = f"{builder.MAP_ROOT.as_posix()}/?.lua;{builder.REPO_ROOT.as_posix()}/?.lua"
    return lua.execute(LUA_SIDE, lua.table_from(SEEDS), WIDE_SEEDS, lua.table_from(TRICKY, recursive=True))


def run_js(node: str, *parts: str) -> str:
    with tempfile.TemporaryDirectory() as folder:
        script = Path(folder) / "prototype.js"
        script.write_text("\n".join(parts), encoding="utf-8")
        run = subprocess.run([node, str(script)], capture_output=True, encoding="utf-8", timeout=180)
    if run.returncode:
        raise RuntimeError(run.stderr)
    return run.stdout


def check_raids(output: str) -> list:
    result = json.loads(output)
    problems = [f"音效键没有合成配方：{', '.join(result['silent'])}"] if result["silent"] else []
    for row in result["rows"]:
        print("  ", row)
        if row["god"] and row["end"] != "extracted":
            problems.append(f"图{row['map']} 没能走到撤离结算：{row['end']}")
        if not row["god"] and row["end"] not in ("dead", "extracted"):
            problems.append(f"图{row['map']} 普通局没有结算")
    return problems + [f"求生节奏：{text}" for text in result["flow"]]


def main() -> int:
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    page = builder.PAGE.read_text(encoding="utf-8")
    data = builder.build()
    failures = 0
    if block(page, "deadzone-data").strip() != data:
        failures += 1
        print("FAIL 网页内嵌数据已过期，请运行 tools/build_prototype_data.py")
    else:
        print("PASS 网页内嵌数据与 configs/ 一致")
    node = shutil.which("node")
    if not node:
        print("SKIP 没有找到 Node.js，未做 JS 与 Lua 对拍")
        return 1 if failures else 0
    core, consts = block(page, "deadzone-core"), f"const DATA = {data};\nconst SEEDS = {SEEDS}, WIDE_SEEDS = {WIDE_SEEDS}, TRICKY = {TRICKY};"
    with ThreadPoolExecutor(2) as pool:
        parity = pool.submit(run_js, node, core, consts, JS_SIDE)
        raids = pool.submit(run_js, node, core, consts, block(page, "deadzone-game"), block(page, "deadzone-audio"), JS_RAIDS)
        left = lua_output().split("\n")
        right, problems = parity.result().split("\n"), check_raids(raids.result())
    failures += len(problems)
    for text in problems:
        print("FAIL", text)
    if not problems:
        print("PASS 网页单局试跑：三张图都能从开局走到结算，音效键齐全；闸门、安全屋、尸潮导演与 survival_flow.lua 一致")
    for i, (a, b) in enumerate(zip(left, right), 1):
        if a != b:
            failures += 1
            print(f"FAIL 第 {i} 行不一致\n  Lua {a[:300]}\n  JS  {b[:300]}")
            break
    else:
        if len(left) != len(right):
            failures += 1
            print(f"FAIL 输出行数不同：Lua {len(left)}，JS {len(right)}")
        else:
            kinds = {}
            for line in left:
                kinds[line.split(" ")[0]] = kinds.get(line.split(" ")[0], 0) + 1
            print(f"PASS JS 与 Lua 逐行一致，共 {len(left)} 行：{kinds}")
    # 每座城的每种街道骨架都得真的对拍过
    wanted = {(m["id"], name) for m in json.loads(data)["maps"] for name in m["skeletons"]}
    seen = {(int(m), name) for m, name in re.findall(r"^layout map(\d+) (\w+)$", "\n".join(left), re.M)}
    if wanted - seen:
        failures += 1
        print("FAIL 有骨架没跑到：", sorted(wanted - seen))
    print("RESULT:", "FAIL" if failures else "PASS")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
