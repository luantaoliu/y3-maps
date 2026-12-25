#!/usr/bin/env python3
"""
网页原型测试
=======================================================================
1. 对拍：随机数、城市生成、出货和理化反应是 JS 移植，用同一批种子、同一套输入分别跑
   Lua 与 JS，逐字比较输出，任何一边改了规则而另一边没跟上都会失败。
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

LUA_SIDE = r"""
local seeds = ...
local Mock = require('tools.y3_mock').install({ players = 0 })
local Prng = require('shared.scripts.world.prng')
local Gen = require('shared.scripts.world.city_generator')
local World = require('shared.scripts.world.reaction_world')
local City = require('scripts.core.city')
local Roster = require('configs.maps_roster')
local Roller = require('scripts.core.loot_roller')
local Laws = require('configs.world_laws')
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

-- 城市、物件、选箱
for _, seed in ipairs(seeds) do
    for _, map in ipairs(Roster.LIST) do
        City.generate(map, seed)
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
for (const seed of SEEDS) for (const map of DATA.maps) {
  const layout = City.build(DATA, map, seed);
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
const rows = [];
for (const map of [1, 2, 3]) { rows.push(raid(map, 582914 + map, true, 9)); rows.push(raid(map, 777777, false, 4)); }
const silent = [...used].filter(k => k !== 'footstep' && !Sound.BANK[k]);
process.stdout.write(JSON.stringify({ rows, silent, keys: used.size }));
"""


def block(page: str, name: str) -> str:
    return re.search(rf'<script id="{name}"[^>]*>(.*?)</script>', page, re.S).group(1)


def lua_output() -> str:
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.globals().package.path = f"{builder.MAP_ROOT.as_posix()}/?.lua;{builder.REPO_ROOT.as_posix()}/?.lua"
    return lua.execute(LUA_SIDE, lua.table_from(SEEDS))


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
    return problems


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
    core, consts = block(page, "deadzone-core"), f"const DATA = {data};\nconst SEEDS = {SEEDS};"
    with ThreadPoolExecutor(2) as pool:
        parity = pool.submit(run_js, node, core, consts, JS_SIDE)
        raids = pool.submit(run_js, node, core, consts, block(page, "deadzone-game"), block(page, "deadzone-audio"), JS_RAIDS)
        left = lua_output().split("\n")
        right, problems = parity.result().split("\n"), check_raids(raids.result())
    failures += len(problems)
    for text in problems:
        print("FAIL", text)
    if not problems:
        print("PASS 网页单局试跑：三张图都能从开局走到结算，音效键齐全")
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
    print("RESULT:", "FAIL" if failures else "PASS")
    return 1 if failures else 0


if __name__ == "__main__":
    sys.exit(main())
