"""滨海都会 · 海关大道。用同一份 Lua 街区配置烘焙 65 格点 EntryMap。"""
import argparse
from collections import Counter
import json
import random
from pathlib import Path

import test_gameplay
import y3_import

OUT = Path(__file__).resolve().parents[1] / "assets/scenes/bayfront.json"

# 在 Y3 视口测得的正面宽度和进深（米）。不把招牌或储油罐当成整栋楼。
SPAN = {
    100254: (4.9, 3.6), 100261: (3.6, 3.5), 100056: (4.9, 3.8),
    100054: (4.1, 3.9), 100055: (3.5, 3.5), 100251: (5.7, 5.6),
    200846: (7.8, 7.4), 200850: (6.4, 6.4), 200851: (6.6, 6.6),
    200848: (8.0, 5.4), 200860: (7.2, 4.0),
}
PALETTE = {
    "residential": [100261, 100254, 100056, 100254],
    "downtown": [100251, 200846, 100054],
    "shop": [100054, 100055, 100251],
    "civic": [200846, 100054, 200846, 100251],
    "industrial": [200848, 200860],
    "lab": [200851, 200850, 200848],
}
ROADS = (-26.6, 0, 26.6)
BLOCKS = (-38.5, -14.7, 14.7, 38.5)


def ground():
    # 混合纹理画笔在格点之间插值，先铺整张图，再画次路、主路，避免交叉口断层。
    cells = []
    for x in range(65):
        for z in range(65):
            a, b = abs(x - 32), abs(z - 32)
            if min(a, b) <= 2 or min(abs(a-13), abs(b-13)) <= 1:
                surface = 1
            elif max(a, b) > 26:
                surface = 87 if max(a, b) > 29 else 211
            elif min(a, b) <= 4 or min(abs(a-13), abs(b-13)) <= 2:
                surface = 211
            elif a > 15 and b < 12 and x > 32 and z > 32:
                surface = 207
            elif a > 15 and b > 15 and x < 32 and z > 32:
                surface = 87
            else:
                surface = 176
            cells.append(dict(x=x, z=z, radius=1, texture_type=surface))
    return sorted(cells, key=lambda c: c['texture_type'] == 1)


def build():
    lua = test_gameplay.runtime()
    layout = lua.execute("return require('configs.bayfront').generate()")
    rng = random.Random(layout.seed)
    cell = layout.cell / 100
    items, counts = [], Counter()

    def put(kind, model, x, z, scale, yaw=0):
        counts[kind] += 1
        if isinstance(scale, (float, int)):
            scale = (scale,) * 3
        items.append(dict(name=f"dz_city_{kind}{counts[kind]}", model_id=model,
                          pos_m=[round(x, 3), 0, round(z, 3)], yaw_deg=yaw % 360,
                          scale=[round(s, 3) for s in scale]))

    covered = set()
    for n in range(1, len(layout.footprints) + 1):
        f = layout.footprints[n]
        for x in range(f.x, f.x + f.w):
            for z in range(f.y, f.y + f.h):
                i = z * layout.width + x + 1
                assert i not in covered and layout.cells[i] == 1
                covered.add(i)
        x = layout.origin / 100 + (f.x + f.w / 2) * cell
        z = layout.origin / 100 + (f.y + f.h / 2) * cell
        if f.kind == "car":
            put("废车", rng.choice([200738, 200951, 200951]), x, z, 0.53, f.yaw + rng.choice([0, 180]))
            continue
        if f.kind == "freight":
            put("货垛", 200686, x, z, (f.w*1.32, 1.45, f.h*1.21))
            continue
        if f.kind == "parapet":
            put("安全屋", 200663, x, z, (max(f.w, f.h)*cell/1.48, 1.65, 2.1), 90 if f.h > f.w else 0)
            continue
        models = PALETTE[f.kind]
        model = models[counts[f.kind] % len(models)]
        w, d = SPAN[model]
        front, depth = (f.w, f.h) if f.yaw % 180 == 0 else (f.h, f.w)
        sx, sz = (front * cell - 0.20) / w, (depth * cell - 0.35) / d
        height = min(sx, sz) * rng.uniform(0.87, 1.06)
        if model in (200850, 200851):
            height *= 0.61
        put(f.kind, model, x, z, (sx, height, sz), f.yaw)
    assert covered == {i for i in range(1, layout.width**2 + 1) if layout.cells[i] == 1}

    # 沿两条轴放道路标线、路缘、路灯。扁平的浅色木板作磨损的标线，无碰撞。
    for vertical in (False, True):
        def street(kind, model, u, v, scale, yaw=0):
            x, z = (v, u) if vertical else (u, v)
            put(kind, model, x, z, scale, 90-yaw if vertical else yaw)

        for road in ROADS:
            curb = 4.92 if road == 0 else 2.93
            for center in BLOCKS:
                # 内侧收在交叉口之前，避免路缘顶到横道。
                lo, hi = (29.65, 47.5) if abs(center) > 20 else (5.05, 23.55)
                if center < 0:
                    lo, hi = -hi, -lo
                for sign in (-1, 1):
                    edge = road + sign * curb
                    # 两段式路缘，中间对齐院巷出口。
                    for start, end in ((lo, center-1.5), (center+1.5, hi)):
                        street("路缘", 200663, (start+end)/2, edge,
                               ((end-start)/1.98, 0.19, 0.54))
                    street("路灯", 100213, center + sign*5.5, edge + sign*0.42, 0.68, 180 if sign > 0 else 0)
                    if road == 0 or abs(center) > 20:
                        tree = 200009 if road == 0 or center < 0 else 100001
                        street("行道树", tree, center - sign*4.6, edge + sign*0.64, 0.73)
                if road == 0:
                    for d in (-4.8, -1.6, 1.6, 4.8):
                        street("中线", 200698, center + d, road, (0.77, 0.035, 0.12))
            for cross in ROADS:
                if road and cross:
                    continue
                for sign in (-1, 1):
                    along = cross + sign*(6.25 if not cross else 4.1)
                    for k in range(-4 if not road else -2, 5 if not road else 3):
                        street("斑马线", 200698, along, road + k*0.92, (0.84, 0.035, 0.32))
    # 边缘街景在可玩区域外，防止地图尽头直接露出一圈空地。
    for x in range(-45, 46, 10):
        for sign in (-1, 1):
            put("远景", rng.choice([200846, 200848, 200851]), x, sign*57, (1.16, 0.72, 1.02), 180 if sign > 0 else 0)
            put("远景", rng.choice([200848, 200860, 200850]), sign*57, x, (1.15, 0.67, 1.0), 90 if sign > 0 else 270)
    for x, z in ((-46, -43), (39, -45), (44, 44), (-19, 13)):
        put("指示牌", 100257, x, z, 0.54, 0)

    def stripe(x, z, length, width, angle=0):
        put("地标标线", 200698, x, z, (length/1.94, 0.036, width/1.44), angle)

    # 东北研究所停机坪与真实撤离坐标重合。南侧货场布置装卸泊位。
    pad = layout.landmarks.extract_helipad
    x, z = pad.x / 100, pad.y / 100
    for side in (-1, 1):
        stripe(x+side*1.15, z, 3.7, 0.43, 90)
        stripe(x+side*3.5, z, 7, 0.21, 90)
        stripe(x, z+side*3.5, 7, 0.21)
    stripe(x, z, 2.3, 0.43)
    for i in range(5):
        stripe(34+i*2.6, 43, 5, 0.15, 90)
    stripe(39.2, 45.5, 10.5, 0.16)
    # 医院前的急救十字，以及四处安全屋入口旁的补给箱。
    clinic = layout.landmarks.extract_hospital
    for angle in (0, 90):
        stripe(clinic.x/100, clinic.y/100, 3.1, 0.94, angle)
    for house in layout.safehouses.values():
        put("急救箱", 200686, house.x/100+0.94, house.y/100-0.42, 0.55)

    # 在人行道靠建筑一侧摆小型设施，路口保留净空。
    for x, z, yaw in [(-20, -6.1, 0), (-10.8, 6.1, 180), (18, 6.1, 180), (6, -18, 90)]:
        put("摊伞", 200962, x, z, 0.59, yaw)
        put("摊箱", 200698, x+0.48, z+0.21, 0.4, yaw)
    for x, z in [(-29.8, 8), (18.4, -29.8), (30.2, 18.7), (12.5, 30.2), (-41, -23.2), (-6.2, 32)]:
        put("遗弃物", 200884, x, z, 0.39, rng.randrange(360))
        put("遗弃物", 200883, x+0.64, z-0.48, 0.45, rng.randrange(360))
    pavement = ground()
    assert all(max(map(abs, item["pos_m"])) < 64 for item in items)
    print(dict(counts))
    return dict(tag="dz_city", plan="bayfront", map=1, seed=layout.seed,
                textures=sorted({v["texture_type"] for v in pavement}), items=items, ground=pavement)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args()
    data = json.dumps(build(), ensure_ascii=False, separators=(",", ":")) + "\n"
    if args.check:
        if data != OUT.read_text(encoding="utf-8"):
            raise SystemExit("请重新生成海关大道场景包")
    else:
        OUT.write_text(data, encoding="utf-8", newline="\n")
    pack = y3_import.load_pack(OUT)
    print(f"{OUT.name}  摆件 {len(pack['items'])}  地面 {len(pack['ground'])}")
