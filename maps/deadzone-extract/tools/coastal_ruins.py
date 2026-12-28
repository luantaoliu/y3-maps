"""离线生成滨海废城，使用 Lua 5.4 读取当前地标。距离单位为米，碰撞格边长 1.4 米。"""
import json, math, random, os, collections
from pathlib import Path
from lupa.lua54 import LuaRuntime
import argparse
parser = argparse.ArgumentParser(description='生成离线废城候选和碰撞表，不写入 Y3')
parser.add_argument('output', type=Path)
parser.add_argument('--seed', type=int, default=82174)
parser.add_argument('--count', type=int, default=12)
args = parser.parse_args()
out = args.output.resolve()
out.mkdir(parents=True, exist_ok=True)
src = Path(__file__).resolve().parents[1]
os.chdir(src.parents[1])
lua = LuaRuntime()
lua.execute('DeadzoneCoastalScene=true')
cfg = lua.execute((src / 'configs/city_blocks.lua').read_text(encoding='utf8'))
g = lua.eval("require('shared.scripts.world.city_generator')")[0]
l = g.generate(cfg, cfg.editor_seed)
random.seed(cfg.editor_seed)
U = random.uniform
C = random.choice
R = random.random
sin = math.sin
cos = math.cos
dist = math.dist
paths = [[(-78, -34), (-45, -35), (-32, -32), (-19, -22), (-6, -7), (13, -5), (27, -8), (48, -8), (73, -16)], [(-9, -71), (-9, -38), (-12, -18), (-6, -7), (-8, 12), (-23, 32), (-23, 67)], [(-66, 17), (-44, 20), (-25, 17), (-8, 12), (9, 16), (20, 23), (43, 23), (69, 31)], [(39, -62), (37, -35), (24, -21), (27, -8), (22, 7), (20, 23), (9, 40), (12, 65)], [(-54, -4), (-33, 0), (-25, 17), (-23, 32), (-39, 54)], [(-9, -38), (8, -37), (21, -40), (37, -35), (59, -33)]]
samples = []
for k, path in enumerate(paths):
    for (x, z), (a, b) in zip(path, path[1:]):
        n = math.ceil(math.hypot(a - x, b - z))
        for i in range(n):
            samples.append((x + (a - x) * i / n, z + (b - z) * i / n, math.degrees(math.atan2(b - z, a - x)), k))

def road(x, z):
    return min(((x - a) ** 2 + (z - b) ** 2 for a, b, _, _ in samples)) ** 0.5
items = []

def add(m, n, x, z, s, a=0):
    items.append(dict(model_id=m, name='荒城_' + n + str(len(items) + 1), pos_m=[round(x, 2), 0, round(z, 2)], scale=[round(s, 3)] * 3, yaw_deg=round(a % 360, 2)))

def xy(i):
    return ((i % 72 - 35.5) * 1.4, (i // 72 - 35.5) * 1.4)

def idx(x, z):
    return int(x / 1.4 + 36) + 72 * int(z / 1.4 + 36)
special = set()
for b in l.blocks.values():
    if b.template in ('vault', 'checkpoint', 'overpass', 'helipad'):
        special.update(((b.by * 10 + 2 + j) * 72 + b.bx * 10 + 2 + i for j in range(8) for i in range(8)))
walls = set()
for i in sorted(special):
    if l.cells[i + 1] == 1:
        walls.add(i)
        x, z = xy(i)
        add(C([200874, 200662, 200686]), '封锁线', x, z, U(0.42, 0.62), U(-10, 10))
marks = [(p.x / 100, p.y / 100) for p in l.landmarks.values()] + [(0, 0), (-6, -6)]

def distances(start, blocked):
    steps = {start: 0}
    queue = collections.deque([start])
    while queue:
        cur = queue.popleft()
        for nxt in (cur - 72, cur + 72, cur - 1, cur + 1):
            if 0 <= nxt < 5184 and abs(nxt % 72 - cur % 72) <= 1 and (nxt not in blocked) and (nxt not in steps):
                steps[nxt] = steps[cur] + 1
                queue.append(nxt)
    return steps

def point(p):
    return idx(p.x / 100, p.y / 100)
spawn = point(l.landmarks.squad_spawn)
exits = sorted((point(p) for key, p in l.landmarks.items() if key.startswith('extract_')))
assert len(exits) == 4
fixed = set(walls)
fixed_items = list(items)
base_samples = samples

def candidate(seed):
    global samples
    random.seed(seed)
    phase = U(0, 6.28)

    def warp(x, z):
        return (x + 3.4 * sin(z * 0.075 + phase) + 1.8 * sin(x * 0.09 + phase), z + 3.7 * cos(x * 0.083 + phase) + 1.3 * sin(z * 0.13))
    samples = []
    for x, z, a, k in base_samples:
        px, pz = warp(x, z)
        tx, tz = warp(x + cos(math.radians(a)), z + sin(math.radians(a)))
        samples.append((px, pz, math.degrees(math.atan2(tz - pz, tx - px)), k))
    walls = set(fixed)
    items[:] = fixed_items
    build = []
    for _ in range(2600):
        if len(build) >= 46:
            break
        x, z = xy(idx(U(-46, 46), U(-46, 46)))
        r = C([1, 1, 2])
        w = r * 1.4 + 0.7
        if road(x, z) < w + 2 or any((dist((x, z), p) < w + 3.5 for p in marks)):
            continue
        if any((dist((x, z), (a, b)) < w + v + U(1.7, 4) for a, b, v in build)):
            continue
        if (x + 27) ** 2 + (z - 6) ** 2 < 115 or (x - 6) ** 2 + (z + 29) ** 2 < 86:
            continue
        foot = {idx(x, z) + j * 72 + i for i in range(-r, r + 1) for j in range(-r, r + 1)}
        if foot & special:
            continue
        walls.update(foot)
        build.append((x, z, w))
        m = C([200848, 200860, 200654]) if x < -12 and z < -10 else C([200846, 200847, 200850, 200851, 100256])
        angle = C([0, 90, 180, 270]) + U(-13, 13)
        add(m, '旧楼', x, z, w * (0.32 if m == 100256 else 0.16), angle)
    blocked = walls | {i for i in special if l.cells[i + 1] in (1, 2, 3)}
    if spawn in blocked or len(build) < 40:
        return
    steps = distances(spawn, blocked)
    if not all((point(p) in steps for p in l.landmarks.values())):
        return
    if 0 not in steps:
        return
    ratios = [steps[i] / (abs(i % 72 - spawn % 72) + abs(i // 72 - spawn // 72)) for i in exits]
    if max(ratios) > 1.8:
        return
    lanes = [idx(x, z) for x, z, a, k in samples if abs(x) < 47 and abs(z) < 47 and (k < 4)]
    clear = sum((all((i + d in steps for d in (0, -72, 72, -1, 1))) for i in lanes)) / len(lanes)
    clusters = sum((any((0 < dist(p[:2], q[:2]) < 10 for q in build)) for p in build)) / len(build)
    fraction = len(steps) / (5184 - len(blocked))
    score = 35 * (1 - abs(clear - 0.78)) + 25 * clusters + 15 * fraction - 25 * abs(sum(ratios) / 4 - 1.28)
    report = dict(seed=seed, score=round(score, 3), clear=round(clear, 3), reachable=round(fraction, 4), exit_steps=[steps[i] for i in exits], buildings=len(build))
    return (report, build, walls, list(items), samples, random.getstate())
reports = []
best = None
for seed in range(args.seed, args.seed + args.count):
    result = candidate(seed)
    if not result:
        reports.append(dict(seed=seed, rejected=True))
        continue
    reports.append(result[0])
    if best is None or result[0]['score'] > best[0]['score']:
        best = result
if best is None:
    raise RuntimeError('没有可用方案')
winner, build, walls, items, samples, state = best
random.setstate(state)
(out / 'scores.json').write_text(json.dumps(dict(winner=winner, candidates=reports), indent=2), encoding='utf8')
print(winner)
for i in range(48):
    a = U(0, 6.28)
    t = U(57, 71) / max(abs(cos(a)), abs(sin(a)))
    x = t * cos(a)
    z = t * sin(a)
    if z < -57 or road(x, z) < 5 or any((dist((x, z), (p, q)) < 8 for p, q, _ in build)):
        continue
    build.append((x, z, 3))
    add(C([200846, 200850, 200851, 200860]), '远郊', x, z, U(0.48, 0.82), U(-18, 18) + C([0, 90]))

def free(x, z):
    return not any((dist((x, z), p) < 2.5 for p in marks)) and (not any((max(abs(x - a), abs(z - b)) < w + 0.4 for a, b, w in build))) and (max(abs(x), abs(z)) > 49 or idx(x, z) not in special)
for i, (x, z, a, k) in enumerate(samples):
    if not free(x, z):
        continue
    if i % 3 == 0 and sin(i * 0.15) + U(-0.7, 0.7) > 0.16 and (k < 4):
        add(205148, '残存车道', x, z, U(0.72, 1), a)
    if i % 14 == 0 and R() < 0.68:
        h = math.radians(a)
        d = C([-2.4, 2.4])
        p = x + d * sin(h)
        q = z - d * cos(h)
        if free(p, q):
            add(100213, '旧路灯', p, q, U(0.48, 0.75), a)
for i in range(25):
    x, z, a, k = C(samples)
    if not free(x, z) or z < -56:
        continue
    add(C([200738, 200742, 200743, 200744, 200951]), '弃车', x, z, U(0.42, 0.63), a + U(-52, 52))
    for j in range(random.randint(2, 5)):
        p = x + U(-3, 3)
        q = z + U(-3, 3)
        if free(p, q):
            add(C([200884, 200686, 200883]), '散落物', p, q, U(0.23, 0.58), U(0, 360))
for i in range(75):
    x, z = (U(-70, 70), U(-59, 72))
    if i < 32:
        x, z, w = C(build)
        x += C([-1, 1]) * (w + 0.8)
    green = sin(x * 0.13 + z * 0.09) + cos(z * 0.17 - x * 0.04) > 0
    for j in range(random.randint(4, 10)):
        p = x + random.gauss(0, 2.5)
        q = z + random.gauss(0, 2.5)
        if not free(p, q) or road(p, q) < 1.8 or q < -59:
            continue
        if green:
            add(C([100001, 100002, 200009, 200009, 100003, 40010]), '荒林', p, q, U(0.27, 0.74), U(0, 360))
        elif R() < 0.22:
            add(C([200686, 200883, 200698, 200884]), '弃物', p, q, U(0.33, 0.86), U(0, 360))
for x, z in [(-48, -50), (-30, -51), (-60, -42), (-24, -57), (12, -55)]:
    for j in range(3):
        add(C([200654, 200903, 200908]), '废港货柜', x + U(-0.5, 0.5), z + j * 2, 0.53, U(-9, 9))
cells = []
water = []
for j in range(27, 106):
    for i in range(23, 106):
        x = (i - 64) * 2
        z = (j - 64) * 2
        if z < -66 + 3 * sin(x * 0.14) + 2 * cos(x * 0.31) + U(-1, 1):
            water.append(dict(x=i, z=j, radius=1))
            continue
        v = sin(0.13 * x + 0.09 * z) + cos(0.17 * z - 0.04 * x) + 0.47 * cos(0.36 * x + 0.28 * z) + U(-0.48, 0.48)
        d = road(x, z)
        t = 145 if v > 1.48 else 87 if v > 0.52 else 48 if v > -0.52 else 15 if v > -1.3 else 1
        if d < 2.2 + U(-0.9, 0.9):
            t = 1 if R() < 0.88 else 186
        elif d < 3.6 + U(-1, 1):
            t = C([186, 186, 48, 87])
        elif any((dist((x, z), (a, b)) < w + U(0.2, 2.2) for a, b, w in build)) and R() < 0.83:
            t = C([176, 176, 186])
        cells.append(dict(x=i, z=j, texture_type=t, radius=1))
print(len(items), len(build), len(walls), len(cells), len(water))
for n, s in [('items', items), ('terrain', cells), ('water', water)]:
    (out / ('ruin-' + n + '.json')).write_text(json.dumps(s, ensure_ascii=False), encoding='utf8')
for i in range(5184):
    if i not in special:
        l.cells[i + 1] = int(i in walls)
seen = g.flood(l, l.landmarks.squad_spawn.x, l.landmarks.squad_spawn.y)
used = set()
for group in [l.landmarks, l.crates, l.spawns, l.prop_slots]:
    for key in sorted(group.keys()):
        p = group[key]
        i = idx(p.x / 100, p.y / 100)
        if not seen[i + 1] or i in used:
            i = min((j for j in range(5184) if j not in used and seen[j + 1]), key=lambda j: dist(xy(j), (p.x / 100, p.y / 100)))
            p.x, p.y = [round(t * 100) for t in xy(i)]
        used.add(i)
print('anchors', len(used))
assert all((seen[idx(p.x / 100, p.y / 100) + 1] for p in l.landmarks.values()))
lines = ['-- EntryMap 固定建筑碰撞及可达锚点，格子边长 140。', 'return function(layout)', '    local rows = {']
for j in range(72):
    lines.append("        '" + ''.join((str(l.cells[1 + j * 72 + i]) for i in range(72))) + "',")
lines += ['    }', '    for y, row in ipairs(rows) do', '        for x = 1, #row do layout.cells[(y-1)*72+x] = tonumber(row:sub(x,x)) end', '    end']
for key in ['crates', 'spawns', 'prop_slots']:
    lines += ['    local ' + key + ' = {' + ','.join((str(idx(p.x / 100, p.y / 100)) for p in (l[key][k] for k in range(1, len(l[key]) + 1)))) + '}', '    for k, i in ipairs(' + key + ') do', '        local p = layout.' + key + '[k]', '        p.x, p.y = (i%72)*140-4970, (i//72)*140-4970', '    end']
lines += ['end']
(out / 'coastal_ruins.lua').write_text('\n'.join(lines) + '\n', encoding='utf8')



