"""把一座生成好的城市排成场景包，之后用 tools/y3_import.py 一次导进编辑器。

    python tools/build_scene_pack.py --map 1 --seed 582914       生成 assets/scenes/dz_city_1_582914.json 和俯视预览图
    python tools/build_scene_pack.py --map 2 --scan 40           先比较 40 个种子，挑楼房贴合最好的一座
    python tools/build_scene_pack.py --check                     核对 assets/scenes 里的包和当前生成规则是否一致

楼房、院墙、废车、路灯、树和地面贴图都按同一个种子的真实布局摆放，和脚本里的碰撞一格不差。
导入后 baked_city.lua 会把城市固定成这座；想回到每局随机，删掉那个文件和 dz_city_ 开头的摆件即可。
依赖：lupa、pillow。
"""
import argparse
import json
import math
import random
import sys
from pathlib import Path

from PIL import Image, ImageDraw

sys.path.insert(0, str(Path(__file__).resolve().parent))
import test_gameplay  # noqa: E402
import y3_import  # noqa: E402

MAP_ROOT = Path(__file__).resolve().parents[1]
OUT = MAP_ROOT / "assets" / "scenes"
CELL = 1.4                       # 每格 1.4 米
WALL = 1

# 官方摆件库的模型编号。span 是缩放 1 时的占地边长（米），按以往摆放的间距估出来的，导入后看着偏大偏小就改这里
HOMES = {"ids": (100056, 100254, 100256, 100261), "span": 7.9}
SHOPS = {"ids": (100054, 100055, 100251, 100253, 100257), "span": 7.9}
DEPOTS = {"ids": (200848, 200860, 200865), "span": 9.6}
BLOCKS = {"ids": (200846, 200850, 200851), "span": 9.6}
RUINS = {"ids": (208490, 208580, 208597, 208600, 208603), "span": 10.8}
BY_ZONE = {"residential": HOMES, "downtown": SHOPS, "civic": SHOPS, "industrial": DEPOTS, "lab": BLOCKS}
ZONE_NAMES = {"residential": "住宅", "downtown": "店铺", "civic": "临街楼", "industrial": "仓库", "lab": "研究楼"}
RUIN_RATIO = 0.16
FENCE, FENCE_SCALE, WALL_HEIGHT = 200662, 0.68, 1.0   # 0.68 正好盖住一格
BARRICADES, CARS = (200663, 200874), (200738, 200742, 200951)
LAMP, TREES, SIGNS = 100213, (200009, 100001, 100002), (200962, 200913, 200917)
LITTER = (200686, 200698, 200883, 200884)

# 地面纹理编号：柏油、碎石巷、水泥地、草地、泥地
ASPHALT, GRAVEL, CONCRETE, GRASS, DIRT = 1, 186, 176, 87, 145
GROUND = {0: DIRT, 1: GRAVEL, 2: ASPHALT, 3: ASPHALT, 4: CONCRETE, 5: CONCRETE, 6: GRASS}

LAYOUT = """
return function(map, seed)
    local Roster = require('configs.maps_roster')
    local layout = require('shared.scripts.world.city_generator').generate(require('configs.city_blocks'), seed, Roster.get(map).skeletons)
    local skins, marks = {}, {}
    for i, skin in pairs(layout.skins) do skins[#skins + 1] = i .. '=' .. skin end
    for key, lm in pairs(layout.landmarks) do marks[#marks + 1] = string.format('%s=%d,%d', key, lm.x, lm.y) end
    table.sort(skins) table.sort(marks)
    return layout.width, layout.origin, table.concat(layout.cells), table.concat(layout.surface),
        table.concat(layout.zone, ','), table.concat(skins, ' '), table.concat(marks, ' ')
end
"""


class City:
    def __init__(self, generate, map_id, seed):
        self.map, self.seed = map_id, seed
        w, origin, cells, surface, zone, skins, marks = generate(map_id, seed)
        self.w, self.origin = w, origin / 100
        self.cells, self.surface = [int(c) for c in cells], [int(c) for c in surface]
        self.zone = zone.split(",")
        self.skins = {int(k) - 1: v for k, v in (s.split("=") for s in skins.split())}
        self.marks = {k: tuple(int(n) / 100 for n in v.split(",")) for k, v in (m.split("=") for m in marks.split())}

    def solid(self, x, y):
        """能盖楼的格子：承重墙，且不是路障、废车。界外也算实心。"""
        if not (0 <= x < self.w and 0 <= y < self.w):
            return False
        i = y * self.w + x
        return self.cells[i] == WALL and i not in self.skins

    def street(self, x, y):
        return 0 <= x < self.w and 0 <= y < self.w and self.surface[y * self.w + x] in (1, 2, 3, 4)

    def meters(self, x, y):
        return self.origin + x * CELL, self.origin + y * CELL


def cut_houses(city, rng):
    """把实心街廓切成楼。先放大的，剩下的边角留给院墙。返回 [(x, y, w, h)] 和没盖楼的墙格。"""
    left = {(x, y) for y in range(city.w) for x in range(city.w) if city.solid(x, y)}
    houses = []
    for big, small in ((6, 5), (5, 4), (4, 4), (4, 3), (3, 3)):
        spots = sorted(left)
        for x, y in spots:
            for w, h in rng.sample([(big, small), (small, big)], 2):
                block = [(x + a, y + b) for a in range(w) for b in range(h)]
                if all(p in left for p in block):
                    left.difference_update(block)
                    houses.append((x, y, w, h))
                    break
    return houses, left


def wall_runs(left):
    """把墙格连成一段段，返回 [(x, y, w, h)]，每段不超过三格。"""
    rest, runs = set(left), []
    for x, y in sorted(left, key=lambda p: (p[1], p[0])):
        if (x, y) not in rest:
            continue
        w = next(n for n in range(1, 99) if (x + n, y) not in rest)
        h = next(n for n in range(1, 99) if (x, y + n) not in rest)
        w, h = (min(w, 3), 1) if w >= h else (1, min(h, 3))
        rest.difference_update((x + a, y + b) for a in range(w) for b in range(h))
        runs.append((x, y, w, h))
    return runs


def facing(city, x, y, w, h, rng):
    """正门朝向街面最多的一侧。0 朝 +z，90 朝 -x，180 朝 -z，270 朝 +x。"""
    sides = {
        0: sum(city.street(x + a, y + h) for a in range(w)) / w,
        180: sum(city.street(x + a, y - 1) for a in range(w)) / w,
        90: sum(city.street(x - 1, y + b) for b in range(h)) / h,
        270: sum(city.street(x + w, y + b) for b in range(h)) / h,
    }
    best = max(sides.values())
    return rng.choice([a for a, v in sides.items() if v == best]), best


def build(city, grid_points=129):
    rng = random.Random(city.seed)
    items = []

    def add(kind, model, x, z, scale, yaw=0.0):
        scale = [scale] * 3 if isinstance(scale, (int, float)) else scale
        items.append({"name": f"dz_city_{kind}{len(items) + 1}", "model_id": model, "pos_m": [round(x, 2), 0, round(z, 2)],
                      "yaw_deg": round(yaw % 360, 1), "scale": [round(s, 3) for s in scale]})

    houses, left = cut_houses(city, rng)
    for x, y, w, h in houses:
        zone = city.zone[(y + h // 2) * city.w + x + w // 2]
        ruin = rng.random() < RUIN_RATIO
        kit = RUINS if ruin else BY_ZONE[zone]
        yaw, open_side = facing(city, x, y, w, h, rng)
        front, deep = (w, h) if yaw in (0, 180) else (h, w)
        sx, sz = front * CELL / kit["span"], deep * CELL / kit["span"]
        mx, mz = city.meters(x + w / 2, y + h / 2)
        # 楼高压低一点，俯视镜头才不会挡住巷子
        add("废楼" if ruin else ZONE_NAMES[zone], rng.choice(kit["ids"]), mx, mz, [sx, min(sx, sz) * rng.uniform(0.85, 1.1), sz], yaw)
        if not ruin and zone in ("downtown", "civic") and open_side > 0.6 and rng.random() < 0.55:
            dx, dz = {0: (0, 1), 180: (0, -1), 90: (-1, 0), 270: (1, 0)}[yaw]
            add("店招", rng.choice(SIGNS), mx + dx * (w * CELL / 2 - 0.15), mz + dz * (h * CELL / 2 - 0.15), 0.5, yaw)

    # 剩下的墙格：室内隔墙、院墙、窄边。连成最长三格一段，少摆些摆件；拉伸只沿墙的长度方向
    for x, y, w, h in wall_runs(left):
        mx, mz = city.meters(x + w / 2, y + h / 2)
        add("墙", FENCE, mx, mz, [FENCE_SCALE * max(w, h), WALL_HEIGHT, FENCE_SCALE], 90 if h > w else 0)

    cars = set()
    for i, skin in sorted(city.skins.items()):
        if city.cells[i] != WALL:
            continue                                   # 闸门和封堵门由脚本现摆，能打开
        x, y = i % city.w, i // city.w
        mx, mz = city.meters(x + 0.5, y + 0.5)
        if skin == "car":
            if i in cars:
                continue
            step = 1 if city.skins.get(i + 1) == "car" else city.w
            cars.update((i, i + step))
            sx, sz = (mx + CELL / 2, mz) if step == 1 else (mx, mz + CELL / 2)
            add("废车", rng.choice(CARS), sx, sz, 0.52, (0 if step == 1 else 90) + rng.uniform(-8, 8))
        else:
            add("路障", rng.choice(BARRICADES), mx, mz, 0.55, rng.uniform(-10, 10))

    # 路灯、行道树、墙根杂物：贴着墙摆，不占路中间
    posts = []
    for y in range(1, city.w - 1):
        for x in range(1, city.w - 1):
            i = y * city.w + x
            if city.cells[i] != 0 or not city.street(x, y):
                continue
            near = [(dx, dy) for dx, dy in ((-1, 0), (0, -1), (1, 0), (0, 1)) if city.solid(x + dx, y + dy)]
            if not near:
                continue
            dx, dy = near[0]
            mx, mz = city.meters(x + 0.5 + dx * 0.4, y + 0.5 + dy * 0.4)
            if city.surface[i] in (2, 3) and all(max(abs(x - a), abs(y - b)) >= 7 for a, b in posts):
                posts.append((x, y))
                tree = len(posts) % 3 == 0
                add("街树" if tree else "路灯", rng.choice(TREES) if tree else LAMP, mx, mz, 0.5 if tree else 0.62, rng.uniform(0, 360) if tree else {(-1, 0): 90, (1, 0): 270, (0, -1): 180, (0, 1): 0}[dx, dy])
            elif rng.random() < (0.10 if city.surface[i] == 1 else 0.04):
                add("杂物", rng.choice(LITTER), mx, mz, rng.uniform(0.3, 0.5), rng.uniform(0, 360))

    # 城外天际线，不进可玩范围
    edge = -city.origin
    for k in range(44):
        angle = k / 44 * math.tau + rng.uniform(-0.05, 0.05)
        reach = rng.uniform(edge + 7, edge + 20) / max(abs(math.cos(angle)), abs(math.sin(angle)))
        add("远郊", rng.choice(BLOCKS["ids"] + DEPOTS["ids"]), reach * math.cos(angle), reach * math.sin(angle), rng.uniform(0.6, 0.95), rng.choice((0, 90, 180, 270)) + rng.uniform(-9, 9))

    ground = paint_ground(city, rng)
    if grid_points == 65:
        # 地面按格点计，摆件以地图中心为原点按米计。保留玩法坐标，只裁外围装饰。
        for cell in ground:
            cell["x"] -= 32
            cell["z"] -= 32
        ground = [c for c in ground if 0 <= c["x"] < 65 and 0 <= c["z"] < 65]
        items = [i for i in items if not i["name"].startswith("dz_city_远郊")
                 or max(abs(i["pos_m"][0]), abs(i["pos_m"][2])) <= 60]
        assert all(max(abs(i["pos_m"][0]), abs(i["pos_m"][2])) <= 64 for i in items)
    return houses, left, items, ground


def paint_ground(city, rng):
    """先用大笔触铺一层泥地打底，再按 2 米一点细画。"""
    ground = [{"x": x, "z": z, "texture_type": DIRT, "radius": 4} for z in range(24, 105, 5) for x in range(24, 105, 5)]
    for z in range(39, 90):
        for x in range(39, 90):
            cx, cy = math.floor(((x - 64) * 2 - city.origin) / CELL), math.floor(((z - 64) * 2 - city.origin) / CELL)
            if not (0 <= cx < city.w and 0 <= cy < city.w):
                continue
            # 一笔两米宽，看周围 3×3 格里哪种路面最要紧，窄巷才不会断
            around = [city.surface[b * city.w + a] for b in range(max(0, cy - 1), min(city.w, cy + 2)) for a in range(max(0, cx - 1), min(city.w, cx + 2))]
            here = city.surface[cy * city.w + cx]
            kind = here or (1 if 1 in around else 0)
            texture = GROUND[kind]
            if kind == 0 and rng.random() < 0.25:
                texture = GRASS
            if texture != DIRT:
                ground.append({"x": x, "z": z, "texture_type": texture, "radius": 1})
    return ground


def check(city, houses, left, items):
    """楼和墙必须正好盖住全部实心格，一格不多一格不少。"""
    covered = {(x + a, y + b) for x, y, w, h in houses for a in range(w) for b in range(h)}
    assert len(covered) == sum(w * h for _, _, w, h in houses), "有两栋楼叠在一起"
    solid = {(x, y) for y in range(city.w) for x in range(city.w) if city.solid(x, y)}
    assert covered | left == solid and not covered & left, "楼房和碰撞格对不上"
    assert all(max(abs(i["pos_m"][0]), abs(i["pos_m"][2])) < 126 for i in items), "有摆件出了地图"
    assert len({i["name"] for i in items}) == len(items), "摆件重名"


def preview(city, houses, left, path):
    k = 10
    colors = {0: "#2b2723", 1: "#6E6558", 2: "#8D8472", 3: "#B3A88C", 4: "#8D8472", 5: "#4a4036", 6: "#4c5a3c"}
    img = Image.new("RGB", (city.w * k, city.w * k))
    pen = ImageDraw.Draw(img)
    for i, kind in enumerate(city.surface):
        x, y = i % city.w * k, i // city.w * k
        pen.rectangle((x, y, x + k - 1, y + k - 1), fill=colors[kind])
    for x, y, w, h in houses:
        zone = city.zone[(y + h // 2) * city.w + x + w // 2]
        fill = {"residential": "#5f7f86", "downtown": "#a8834e", "civic": "#8a6f9a", "industrial": "#a05a48", "lab": "#7d8794"}[zone]
        pen.rectangle((x * k + 1, y * k + 1, (x + w) * k - 2, (y + h) * k - 2), fill=fill, outline="#1a1715")
    for x, y in left:
        pen.rectangle((x * k + 2, y * k + 2, x * k + k - 3, y * k + k - 3), fill="#d8cfc0")
    for i, skin in city.skins.items():
        x, y = i % city.w * k, i // city.w * k
        pen.rectangle((x, y, x + k - 1, y + k - 1), fill={"car": "#4aa3ff", "gate": "#ff5fd0"}.get(skin, "#ff9a3c"))
    for key, (mx, mz) in city.marks.items():
        x, y = (mx - city.origin) / CELL * k, (mz - city.origin) / CELL * k
        pen.ellipse((x - 4, y - 4, x + 4, y + 4), fill="#5cff9a" if key.startswith("extract") else "#ffe08a")
    img.save(path, optimize=True)


def dump(city, items, ground):
    pack = {"tag": "dz_city", "map": city.map, "seed": city.seed, "textures": sorted(set(GROUND.values())), "items": items, "ground": ground}
    return json.dumps(pack, ensure_ascii=False, separators=(",", ":"))


def stale(folder=OUT):
    """生成规则改过、场景包却没重做时，画面会和碰撞对不上。返回过期的包名。"""
    generate, old = test_gameplay.runtime().execute(LAYOUT), []
    for path in sorted(folder.glob("dz_city_*.json")):
        grid_points = 65 if path.stem.endswith("_65pt") else 129
        map_id, seed = map(int, path.stem.removesuffix("_65pt").split("_")[2:])
        city = City(generate, map_id, seed)
        if dump(city, *build(city, grid_points)[2:]) != path.read_text(encoding="utf-8"):
            old.append(path.name)
    return old


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--map", type=int, default=1, choices=(1, 2, 3))
    parser.add_argument("--seed", type=int, default=582914)
    parser.add_argument("--grid-points", type=int, choices=(65, 129), default=129, help="Y3 地图格点数，64×64 格地图选 65")
    parser.add_argument("--scan", type=int, default=0, help="从 --seed 起比较多少个种子，挑零碎院墙最少的")
    parser.add_argument("--out", type=Path, default=OUT)
    parser.add_argument("--check", action="store_true", help="只核对已有的场景包有没有过期")
    args = parser.parse_args()
    if args.check:
        old = stale(args.out)
        print("ERROR: 场景包已过期，请重新生成：" + "、".join(old) if old else "场景包和生成规则一致")
        return 1 if old else 0
    generate = test_gameplay.runtime().execute(LAYOUT)
    seed = args.seed
    if args.scan:
        scored = []
        for s in range(args.seed, args.seed + args.scan):
            city = City(generate, args.map, s)
            houses, left = cut_houses(city, random.Random(s))
            scored.append((len(left) / (len(left) + sum(w * h for _, _, w, h in houses)), s))
        scored.sort()
        seed = scored[0][1]
        print("零碎墙占比最低的种子：" + "、".join(f"{s}（{ratio:.0%}）" for ratio, s in scored[:5]))
    city = City(generate, args.map, seed)
    houses, left, items, ground = build(city, args.grid_points)
    check(city, houses, left, items)
    args.out.mkdir(parents=True, exist_ok=True)
    suffix = "_65pt" if args.grid_points == 65 else ""
    path = args.out / f"dz_city_{args.map}_{seed}{suffix}.json"
    path.write_text(dump(city, items, ground), encoding="utf-8", newline="\n")
    y3_import.load_pack(path)                     # 按导入工具的规则再验一遍
    preview(city, houses, left, path.with_suffix(".png"))
    kinds = {}
    for item in items:
        kind = item["name"][8:].rstrip("0123456789")
        kinds[kind] = kinds.get(kind, 0) + 1
    print(f"图 {args.map} 种子 {seed}：摆件 {len(items)} 个（" + "、".join(f"{k} {n}" for k, n in kinds.items()) + f"），地面 {len(ground)} 笔")
    print(f"场景包 {path.relative_to(MAP_ROOT) if path.is_relative_to(MAP_ROOT) else path}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
