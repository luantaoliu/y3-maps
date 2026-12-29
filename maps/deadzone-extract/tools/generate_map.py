"""按米生成山地场景包。只使用标准库，不连接编辑器。"""

import argparse
import heapq
import itertools
import json
import math
import random
from collections import Counter, defaultdict
from dataclasses import asdict, dataclass
from pathlib import Path

from build_ridge import route, smooth
from mountain_rewards import mountain_rewards
from mountain_exits import add_alleys, select_candidates, validate_exits
from terrain_grade import limit_slopes
from poi_themes import decorate_poi_props, resolve_themes
from reward_regions import TIER_COLORS, build_reward_regions

CELL = 1.4
EXITS = ("extract_tunnel", "extract_hospital", "extract_overpass", "extract_helipad")
HUTS = ("squad_spawn", "safehouse_1", "safehouse_2", "safehouse_3")
EVENTS = (
    "vault",
    "comms_hub",
    "switch_1",
    "switch_2",
    "switch_3",
    "site_1",
    "site_2",
    "site_3",
    "site_4",
    "site_5",
    "site_6",
)


@dataclass(frozen=True)
class Settings:
    width: int = 400
    height: int = 400
    seed: int = 582951
    terrain: str = "mountain"
    forest_density: float = 0.65
    building_density: float = 0.08
    mountain_height: float = 12
    river_count: int = 1
    village_count: int = 3
    extraction_count: int = 4
    cache_count: int = 3
    alley_count: int = 5
    alley_width: float = 4.2
    alley_radius: float = 6
    alley_min_length: float = 15
    alley_max_length: float = 30
    alley_candidates: int = 4
    road_candidates: int = 5
    village_candidates: int = 4
    bank_candidates: int = 3
    exit_spacing: float = 24
    exit_spawn_gap: float = 40
    road_slope: float = 6
    trail_slope: float = 10
    mountain_slope: float = 18
    platform_slope: float = 2
    alley_exit_chance: float = 0.65

    def __post_init__(self):
        if self.terrain != "mountain":
            raise ValueError("当前支持 mountain")
        for key, low, high in [
            ("width", 100, 512),
            ("height", 100, 512),
            ("seed", 0, 2147483647),
            ("river_count", 0, 3),
            ("village_count", 1, 8),
            ("extraction_count", 1, 4),
            ("cache_count", 0, 6),
            ("alley_count", 0, 6),
            *((k,0,32) for k in ("alley_candidates","road_candidates","village_candidates","bank_candidates")),
        ]:
            if type(getattr(self, key)) is not int or not low <= getattr(self, key) <= high:
                raise ValueError(f"{key} 需要 {low} 到 {high} 的整数")
        for key, high in [("forest_density", 1), ("building_density", 1), ("mountain_height", 100), ("alley_exit_chance", 1)]:
            value = getattr(self, key)
            if type(value) not in (int, float) or not 0 <= value <= high:
                raise ValueError(f"{key} 范围为 0 到 {high}")

        for name, low, high in [
            ("alley_width",3,5), ("alley_radius",6,9), ("alley_min_length",15,30),
            ("alley_max_length",15,30), ("exit_spacing",1,512), ("exit_spawn_gap",0,512),
            *((k,0,60) for k in ("road_slope","trail_slope","mountain_slope","platform_slope")),
        ]:
            value = getattr(self,name)
            if type(value) not in (float,int) or not low<=value<=high:
                raise ValueError(f"{name} 范围为 {low} 到 {high}")
        if self.alley_min_length>self.alley_max_length:
            raise ValueError("alley_min_length 不得大于 alley_max_length")

    @property
    def grid(self):
        # 编辑器间隔 2 米。玩法范围居中，剩余区域只绘制山体和远景。
        return 1 + 2 ** math.ceil(math.log2(max(self.width, self.height) / 2))


class Points:
    """近邻查询只查相邻桶，长路和植被不做全图两两比较。"""

    def __init__(self, size):
        self.size = size
        self.bins = defaultdict(list)

    def add(self, x, z):
        self.bins[x // self.size, z // self.size].append((x, z))

    def distance(self, x, z):
        i, j = x // self.size, z // self.size
        best = self.size**2
        for a in (i - 1, i, i + 1):
            for b in (j - 1, j, j + 1):
                for u, v in self.bins.get((a, b), ()):
                    d = (x - u) ** 2 + (z - v) ** 2
                    best = min(best, d)
        return math.sqrt(best)


def curve(path, radius_limit):
    # 在整条路径上做两轮移动平均，跨段圆滑回头弯，端点固定。
    for _ in range(2):
        path = (
            [path[0]]
            + [
                tuple(sum(axis) / len(axis) for axis in zip(*path[i - radius : i + radius + 1]))
                for i in range(1, len(path) - 1)
                for radius in [min(radius_limit, i, len(path) - 1 - i)]
            ]
            + [path[-1]]
        )
    samples = []
    for (x, z), (u, v) in itertools.pairwise(path):
        n = math.ceil(math.hypot(u - x, v - z))
        samples.extend((x + (u - x) * i / n, z + (v - z) * i / n) for i in range(n))
    return samples + [path[-1]]


@dataclass
class Clearing:
    cell: tuple
    center: tuple
    path: list
    tiles: dict
    radius: float = 8.6


class Mountain:
    def __init__(self, cfg):
        self.cfg = cfg
        self.rng = random.Random(cfg.seed)
        self.w = 2 * math.ceil(max(cfg.width, cfg.height) / (2 * CELL))
        self.phase = [self.rng.uniform(0, math.tau) for _ in range(6)]
        self.roads, self.trails = Points(14), Points(8)
        self.camps = Points(15)
        self.items, self.counts = [], Counter()
        self.poi_patches = []
        self.village_themes = []
        self.alleys = []
        self.sites, self.mask = {}, {}
        self.rivers = [
            (i + 1) * cfg.height / (cfg.river_count + 1) - cfg.height / 2 for i in range(cfg.river_count)
        ]

    def world(self, i, j):
        return ((i + 0.5 - self.w / 2) * CELL, (j + 0.5 - self.w / 2) * CELL)

    def cell(self, x, z):
        return (math.floor(x / CELL + self.w / 2), math.floor(z / CELL + self.w / 2))

    def bank(self, x, z):
        p = self.phase
        return min(
            (
                abs(z - b - 6 * math.sin(x / 16 + p[i]) - 2 * math.cos(x / 7 + p[i + 1]))
                for i, b in enumerate(self.rivers)
            ),
            default=1000,
        )

    def relief(self, x, z):
        # 坡向、褶皱和水系在规划道路之前定型。压低山谷，保留北部高地。
        p, c = self.phase, self.cfg
        wave = (
            math.sin(x / 26 + z / 39 + p[0]) * math.cos(z / 20 + p[1])
            + 0.55 * math.sin(x / 13 - z / 17 + p[2])
            + 0.23 * math.cos(z / 6 + x / 9 + p[3])
        )
        baseline = 0.5 - 0.46 * z / c.height + 0.045 * math.sin(x / 39 + p[4])
        return baseline, wave

    def elevation(self, x, z, edge=10):
        base, wave = self.relief(x, z)
        h = min(self.cfg.mountain_height, 0.23 * min(self.cfg.width, self.cfg.height))
        rough = (0.14 * wave - 0.10 * smooth(1 - self.bank(x, z) / 8)) * smooth(edge / 9)
        # 温和丘陵起伏，保持开阔视野与顺畅通行坡度。
        grade = min(h, 0.10 * self.cfg.height)
        return min(h, max(0, grade * base + rough * h + (h - grade) * 0.45 * smooth(edge / 9)))

    def connect(self, start, end, trail=False):
        # 4 米格上的 A*。急坡惩罚随坡度平方增大，林径可走更陡的地形。
        levels = self.levels
        best, parent = {start: 0}, {}
        queue = [(0, 0, start)]
        while queue:
            _, cost, a = heapq.heappop(queue)
            if cost > best[a]:
                continue
            if a == end:
                path = [a]
                while a != start:
                    a = parent[a]
                    path.append(a)
                return path[::-1]
            for dx, dz in ((4, 0), (-4, 0), (0, 4), (0, -4), (4, 4), (4, -4), (-4, 4), (-4, -4)):
                b = a[0] + dx, a[1] + dz
                if b not in levels:
                    continue
                length = math.hypot(dx, dz)
                slope = (levels[b] - levels[a]) / length
                deviation = max(0, min(start[1], end[1]) - b[1], b[1] - max(start[1], end[1]))
                new = cost + length * (1 + (1.2 if trail else 4) * slope * slope + 0.002 * deviation**2)
                if new < best.get(b, math.inf):
                    best[b], parent[b] = new, a
                    heapq.heappush(queue, (new + math.dist(b, end), new, b))
        raise ValueError("无法连接山路")

    def network(self):
        c, rng = self.cfg, self.rng
        a, b = (c.width // 2 - 8) // 4, (c.height // 2 - 8) // 4
        self.levels = {
            (4 * x, 4 * z): self.elevation(4 * x, 4 * z) for x in range(-a, a + 1) for z in range(-b, b + 1)
        }
        n = max(3, round(c.height / 57) + rng.choice([-1, 0, 1]))
        side = rng.choice([-1, 1])
        anchors = []
        for i in range(n + 1):
            z = b - (2 * b / n) * (i + (rng.uniform(-0.24, 0.24) if 0 < i < n else 0))
            anchors.append((4 * round(side * a * rng.uniform(0.63, 0.99)), 4 * round(z)))
            side *= -1
        nodes, self.paths = [], []
        # 分开回头弯入口与出口，禁止 A* 沿同一条谷底原路折返。
        span = 4 * max(1, min(3, round(b / (2 * n))))
        for i, (start, end) in enumerate(itertools.pairwise(anchors)):
            x, z = end
            entry = (x, z + span) if i < n - 1 else end
            segment = self.connect(nodes[-1] if nodes else start, entry)
            nodes.extend(segment if not nodes else segment[1:])
            if i < n - 1:
                nodes.extend((x, j) for j in range(z + span - 4, z - span - 1, -4))
        radius = min(5, max(2, round(min(c.width, c.height) / 60)))
        self.road = curve(nodes, radius)
        for pos in self.road:
            self.roads.add(*pos)
        # 连接相邻回头弯的两翼，长横坡再开通一条内侧近路。
        # 先在平滑后的路线上找落点，再向最近的寻路节点接驳。
        nearest = [
            min(range(len(self.road)), key=lambda j: math.dist(self.road[j], anchor)) for anchor in anchors
        ]
        for i in range(n - 1):
            for frac in [0.2, 0.61] if c.width >= 180 else [0.36]:

                def landing(index, mid=nearest[i + 1], fraction=frac):
                    t = fraction + rng.uniform(-0.14, 0.14)
                    return self.road[round(mid + (nearest[index] - mid) * t)]

                u, v = landing(i), landing(i + 2)
                if math.dist(u, v) < 14:
                    continue

                def snap(p):
                    return tuple(round(x / 4) * 4 for x in p)

                path = curve([u, *self.connect(snap(u), snap(v), True), v], 2)
                self.paths.append(path)
                for pos in path:
                    self.trails.add(*pos)

    def add(self, kind, model, x, z, scale, yaw=0):
        self.counts[kind] += 1
        if isinstance(scale, (float, int)):
            scale = [scale] * 3
        self.items.append(
            {
                "name": f"dz_city_{kind}{self.counts[kind]}",
                "model_id": model,
                "pos_m": [round(x, 3), 0, round(z, 3)],
                "scale": [round(v, 3) for v in scale],
                "yaw_deg": round(yaw % 360, 3),
            }
        )

    def clearings(self):
        c = self.cfg
        # 从道路两侧寻找坡缓的台地。先选山脚，再按间距和局部高差挑村落。
        pool = []
        for pos, h in self.levels.items():
            x, z = pos
            if not 5.5 < self.roads.distance(x, z) < 9.5 or self.bank(x, z) < 4:
                continue
            grade = sum(
                abs(h - self.elevation(x + dx, z + dz)) for dx, dz in [(4, 0), (-4, 0), (0, 4), (0, -4)]
            )
            pool.append((pos, grade))
        if not pool:
            raise ValueError("山路旁没有可用的台地")
        self.villages = []
        for _ in range(c.village_count):

            def score(entry):
                pos, grade = entry
                gap = min((math.dist(pos, q) for q in self.villages), default=pos[1] + c.height / 2)
                margin = min(c.width / 2 - abs(pos[0]), c.height / 2 - abs(pos[1]))
                if not self.villages:
                    return pos[1] - min(10, grade) + 0.35 * min(20, margin)
                return min(gap, 0.55 * max(c.width, c.height)) - min(15, grade) + 0.55 * min(35, margin)

            pos = max(pool, key=score)[0]
            self.villages.append(pos)
            self.camps.add(*pos)
            pool = [(p, g) for p, g in pool if math.dist(p, pos) > 15]
            if not pool and len(self.villages) < c.village_count:
                raise ValueError("村落过密，请减少 village_count 或扩大地图")
        # 让避难所分散在沿线，门口与道路相通。
        huts = self.villages[:4]
        while len(huts) < 4:
            pos = max(
                (p for p in self.levels if 5 < self.roads.distance(*p) < 9),
                key=lambda p: min(math.dist(p, q) for q in huts),
            )
            huts.append(pos)
            self.camps.add(*pos)
        for key, pos in zip(HUTS, huts):
            self.sites[key] = self.cell(*pos)

    def layout(self):
        c, mask = self.cfg, self.mask
        for i in range(self.w):
            for j in range(self.w):
                x, z = self.world(i, j)
                if abs(x) >= c.width / 2 - CELL or abs(z) >= c.height / 2 - CELL:
                    continue
                r, t, d = self.roads.distance(x, z), self.trails.distance(x, z), self.camps.distance(x, z)
                if r < 3.35:
                    mask[i, j] = "="
                elif t < 1.9:
                    mask[i, j] = "."
                elif r < 5.1 or t < 3.25 or d < 10:
                    mask[i, j] = "+"
        for i, j in self.sites.values():
            x, z = self.world(i, j)
            for u in range(-2, 3):
                for v in range(-2, 3):
                    mask[i + u, j + v] = ("D" if u == 0 else "#") if max(abs(u), abs(v)) == 2 else "i"
            for sign in (-1, 1):
                self.add("掩体", 200663, x + sign * 2.8, z, (3.52, 1.48, 1.9), 90)
                for k in (-1, 1):
                    self.add("掩体", 200663, x + k * 1.4, z + sign * 2.8, (0.75, 1.48, 1.9))
        self.buildings()
        self.start = self.sites["squad_spawn"]
        distances = route(mask, self.start)
        if not set(self.sites.values()) <= distances.keys():
            raise ValueError("避难所断路")
        self.mask = {p: mask[p] for p in distances}
        self.gates = []
        for path in self.paths:
            if len(self.gates) >= 4:
                break
            for x, z in sorted(path[::3], key=lambda p: -self.roads.distance(*p)):
                i, j = self.cell(x, z)
                if self.mask.get((i, j)) != "." or self.camps.distance(x, z) < 12:
                    continue
                if self.gate(i, j):
                    break
        self.landmarks()

    def buildings(self, poi_themes=None):
        c, rng = self.cfg, self.rng
        themes = resolve_themes(poi_themes)
        self.cabins = []
        self.village_themes = []
        for idx, (x, z) in enumerate(self.villages):
            theme = themes[idx % len(themes)] if themes else None
            if theme is not None:
                self.village_themes.append({"x": round(x, 1), "z": round(z, 1), "theme": theme["name"]})
            count = math.ceil(c.building_density * min(30, c.width * c.height / (420 * c.village_count)))
            angles = [j * math.pi / 16 for j in range(32)]
            rng.shuffle(angles)
            b_pool = theme.get("buildings") if theme else None
            for angle in angles:
                if count <= 0:
                    break
                i, j = self.cell(x + 8 * math.cos(angle), z + 8 * math.sin(angle))
                a, b = self.world(i, j)
                if (
                    abs(a) > c.width / 2 - 5
                    or abs(b) > c.height / 2 - 5
                    or self.bank(a, b) < 3
                    or self.roads.distance(a, b) < 6.5
                    or self.trails.distance(a, b) < 4.7
                    or any(max(abs(i - u), abs(j - v)) < 6 for u, v in self.sites.values())
                    or any(max(abs(a - u), abs(b - v)) < 6.9 for u, v in self.cabins)
                ):
                    continue
                self.cabins.append((a, b))
                if b_pool:
                    kind, models, scale = rng.choice(b_pool)
                    self.add(kind, rng.choice(models), a, b, scale, math.degrees(-angle))
                else:
                    self.add("林舍", rng.choice([100261, 100254, 100056]), a, b, 0.82, math.degrees(-angle))
                for u in range(i - 2, i + 3):
                    for v in range(j - 2, j + 3):
                        self.mask[u, v] = "#"
                count -= 1
            if theme is not None:
                decorate_poi_props(self, (x, z), theme, rng)

    def gate(self, i, j):
        for dx, dz in [(1, 0), (0, 1)]:
            line = [(i, j)]
            for sign in (-1, 1):
                for k in range(1, 7):
                    p = i + sign * k * dx, j + sign * k * dz
                    if p not in self.mask:
                        break
                    line.append(p)
            if not 3 <= len(line) <= 5 or any(self.mask[p] not in ".+" for p in line):
                continue
            before = {p: self.mask[p] for p in line}
            self.mask.update(dict.fromkeys(line, "G"))
            a, b = sorted(line)[len(line) // 2]
            reached = route(self.mask, (a - dz, b - dx))
            detour = reached.get((a + dz, b + dx), 0)
            if detour >= 18 and len(reached) == len(self.mask) - sum(map(len, self.gates)) - len(line):
                self.gates.append(sorted(line))
                return True
            self.mask.update(before)
        return False

    def landmarks(self):
        # 在所有闸门关闭的图上取最远撤离点，再用最远点采样分散其余目标。
        steps = route(self.mask, self.start)
        pool = [
            p
            for p in steps
            if self.mask[p] in "=+."
            and all((p[0] + a, p[1] + b) in steps for a, b in [(1, 0), (-1, 0), (0, 1), (0, -1)])
        ]

        def place(key, candidates, score):
            p = max(candidates, key=score)
            self.sites[key] = p
            pool.remove(p)
            return p

        def gap(p):
            return min(math.dist(p, q) for q in self.sites.values())

        max_steps = max(steps.values())
        far = [p for p in pool if steps[p] >= max_steps * 0.45 and gap(p) > 5 and self.mask[p] != "."]
        # 旧版固定地标仍供非撤离玩法使用，实际出口在开局时抽取。
        for key in reversed(EXITS):
            pick = place(key, far, steps.get if key == EXITS[-1] else gap)
            far.remove(pick)
        for key in EVENTS:
            place(key, pool, gap)

    def terrain(self):
        c, n = self.cfg, self.cfg.grid
        ground, heights, grades = [], [], []
        platforms = Points(12)
        for _,u,v in self.exit_candidates:
            platforms.add(*self.world(u,v))
        for pos in self.cabins + self.villages + [self.world(*self.sites[k]) for k in HUTS]:
            platforms.add(*pos)
        for i in range(n):
            for j in range(n):
                x, z = 2 * i - n + 1, 2 * j - n + 1
                r, t, d = self.roads.distance(x, z), self.trails.distance(x, z), self.camps.distance(x, z)
                # 公路、步道和台地共用缓坡基面，切坡带平滑接回原始山体。
                edge = min(r - 4.4, (t - 2.4) * 1.9, (d - 9) * 1.6)
                h = self.elevation(x, z, edge)
                heights.append(round(h * 100))
                # 额外覆盖一个格点对角，确保区域边界上的三角面同样满足上限。
                grade = c.mountain_slope
                if t<6.1:
                    grade=min(grade,c.trail_slope)
                if r<8:
                    grade=min(grade,c.road_slope)
                if platforms.distance(x,z)<9 or d<9:
                    grade=min(grade,c.platform_slope)
                grades.append(grade)
                if r < 3.15:
                    tex = 1
                elif t < 1.7:
                    tex = 186
                elif d < 9:
                    tex = 229
                    for px, pz, pr, ptex, _ in self.poi_patches:
                        if math.hypot(x - px, z - pz) <= pr:
                            tex = ptex
                            break
                elif r < 4.4 or t < 2.4:
                    tex = 231
                elif self.bank(x, z) < 2.4:
                    tex = 211
                elif h > 0.8 * c.mountain_height:
                    tex = 229
                else:
                    wave = self.relief(x, z)[1]
                    tex = 226 if wave > 0.42 else 227 if wave > -0.45 else 145
                ground.append({"x": i, "z": j, "texture_type": tex, "radius": 1})
        self.grades = grades
        return ground, limit_slopes(heights,n,200,grades)

    def forest(self):
        c = self.cfg
        rng = random.Random(c.seed ^ 0x5189)
        used = Points(4)
        # 林缘、河床和山顶稀疏。只种在碰撞图不可通行的位置。
        a, b = min(c.grid - 3, c.width / 2 + 12), min(c.grid - 3, c.height / 2 + 12)
        for _ in range(int(a * b * 1.6)):
            x, z = rng.uniform(-a, a), rng.uniform(-b, b)
            if self.cell(x, z) in self.mask or used.distance(x, z) < 3.25:
                continue
            if (
                self.roads.distance(x, z) < 5.7
                or self.trails.distance(x, z) < 3.9
                or self.camps.distance(x, z) < 12
                or self.bank(x, z) < 2.6
            ):
                continue
            base, wave = self.relief(x, z)
            cover = smooth(0.55 + 0.55 * wave + 0.2 * math.cos(x / 6 + z / 8) - 0.5 * max(0, base - 0.7))
            roll = rng.random()
            if roll < 0.055:
                kind, model = "山岩", rng.choice([40120, 40121, 103397])
            elif roll < 0.055 + c.forest_density * cover:
                kind, model = "林木", rng.choice([40001, 40004, 103030, 103030, 200009, 40008])
            elif roll < 0.055 + c.forest_density * (cover + 0.12):
                kind, model = "灌丛", 100533
            else:
                continue
            used.add(x, z)
            size = rng.uniform(0.72, 1.12) * (0.52 if model == 103030 else 1)
            self.add(kind, model, x, z, size, rng.randrange(360))
        length, next_dash = 0, 0
        for (x, z), (u, v) in zip(self.road, self.road[1:]):
            length += math.hypot(u - x, v - z)
            if length >= next_dash and self.trails.distance(x, z) > 2.2 and self.camps.distance(x, z) > 8:
                self.add(
                    "旧中线", 200698, x, z, (0.71, 0.055, 0.115), -math.degrees(math.atan2(v - z, u - x))
                )
                next_dash = length + 3.1
        self.length = round(length)

    def plan_reward_region(self, x, z):
        # 这里只检查能否落地。靠边程度、出生点距离和奖励等级交给选址函数。
        if abs(x) > self.cfg.width / 2 or abs(z) > self.cfg.height / 2:
            return None
        i, j = self.cell(x, z)
        center = self.world(i, j)
        if (
            self.roads.distance(*center) < 13
            or self.trails.distance(*center) < 8
            or self.camps.distance(*center) < 14
            or any(math.dist(center, q) < 12 for q in self.reward_avoid)
        ):
            return None
        entries, avoid = self.reward_entries, self.reward_avoid
        snap = tuple(4 * round(v / 4) for v in center)
        if snap not in self.levels:
            return None
        for entry in sorted(entries, key=lambda q: math.dist(q, center))[:24]:
            path = curve([center, *self.connect(snap, entry, True)], 2)
            if any(math.dist(a, b) < 8 for a in path for b in avoid):
                continue
            # 避免围绕闸门造出短路。只在已有道路之外增加碰撞格。
            extra = {}
            for x, z in path:
                a, b = self.cell(x, z)
                for u in range(a - 2, a + 3):
                    for v in range(b - 2, b + 3):
                        dist = math.dist(self.world(u, v), (x, z))
                        if dist < 3.2:
                            if dist < 1.85:
                                extra[u, v] = "."
                            else:
                                extra.setdefault((u, v), "+")
            for a in range(i - 6, i + 7):
                for b in range(j - 6, j + 7):
                    if math.hypot(a - i, b - j) * CELL < 8.6:
                        extra[a, b] = "+"
            if any(
                abs(self.world(*q)[0]) >= self.cfg.width / 2 - CELL
                or abs(self.world(*q)[1]) >= self.cfg.height / 2 - CELL
                for q in extra
            ):
                continue
            return Clearing((i, j), center, path, extra)
        return None

    def apply_reward_region(self, plan):
        for q, tile in plan.tiles.items():
            self.mask.setdefault(q, tile)
        self.camps.add(*plan.center)
        for x, z in plan.path:
            if math.dist((x, z), plan.center) > 5:
                self.trails.add(x, z)

    def build_layout(self, reward_regions=None):
        self.network()
        self.clearings()
        self.layout()
        self.reward_avoid = [self.world(*p) for p in self.sites.values()] + self.cabins
        self.reward_avoid += [self.world(*p) for line in self.gates for p in line]
        self.reward_entries = [p for p in self.levels if self.mask.get(self.cell(*p)) in ("=", ".")]
        if reward_regions is None:
            regions = mountain_rewards(self)
            active = min(self.cfg.cache_count, max(1, len(regions) - 1), len(regions))
        else:
            regions = reward_regions(self) if callable(reward_regions) else reward_regions
            active = None
        caches, tiers = build_reward_regions(self, regions)
        themes = resolve_themes(None)
        for idx, (cell, tier) in enumerate(zip(caches, tiers)):
            if tier == 1 and themes:
                decorate_poi_props(self, self.world(*cell), themes[idx % len(themes)], self.rng, max_props=3)

        self.alley_data = add_alleys(self, CELL)
        costs = walking_distances(self.mask, self.sites)
        self.exit_candidates = select_candidates(self, CELL, caches, EXITS, costs)
        rows = ["".join(self.mask.get((i, j), "#") for i in range(self.w)) for j in range(self.w)]
        data = {
            "rows": rows,
            "alleys": self.alley_data,
            "exit_candidates": self.exit_candidates,
            "caches": caches,
            "cache_tiers": tiers,
            "cache_count": len(caches) if active is None else active,
            "sites": [[k, *v] for k, v in self.sites.items()],
            "gates": [[j * self.w + i + 1 for i, j in line] for line in self.gates],
            "extraction_count": self.cfg.extraction_count,
        }
        self.exit_m = validate_layout(data, self.cfg, costs)
        return data

    def build(self, reward_regions=None):
        data = self.build_layout(reward_regions)
        ground, heights = self.terrain()
        self.forest()
        return {
            "tag": "dz_city",
            "map": 1,
            "seed": self.cfg.seed,
            "plan": "mountain",
            "settings": asdict(self.cfg),
            "grid": self.cfg.grid,
            "layout": data,
            "ground": ground,
            "heights": heights,
            "items": self.items,
            "textures": sorted({p["texture_type"] for p in ground}),
            "stats": {
                "road_m": self.length,
                "caches_m": [tuple(round(v, 1) for v in self.world(*q)) for q in data["caches"]],
                "exit_grid_m": self.exit_m,
                "villages": self.villages,
                "village_themes": self.village_themes,
                "alleys_m": [tuple(round(v, 1) for v in self.world(*q)) for q in self.alleys],
                "objects": dict(self.counts),
                "gates": len(self.gates),
            },
        }


def walking_distances(mask, sites):
    """八向最短路，斜走时两侧必须都畅通，禁止穿墙角。"""
    start = sites["squad_spawn"]
    open_cells = {p for p, k in mask.items() if k not in "#G"}
    pending = [(0, start)]
    costs = {start: 0}
    while pending:
        distance, (x, z) = heapq.heappop(pending)
        if distance > costs[x, z]:
            continue
        for i in (x - 1, x, x + 1):
            for j in (z - 1, z, z + 1):
                if (i, j) not in open_cells or (i, z) not in open_cells or (x, j) not in open_cells:
                    continue
                new = distance + math.hypot(i - x, j - z) * CELL
                if new < costs.get((i, j), math.inf):
                    costs[i, j] = new
                    heapq.heappush(pending, (new, (i, j)))
    return costs


def validate_layout(data, cfg, costs=None):
    """生成和导入共用验收。仅允许结构化场景数据进入玩法脚本。"""
    w = 2 * math.ceil(max(cfg.width, cfg.height) / (2 * CELL))
    rows = data["rows"]
    if (
        not isinstance(rows, list)
        or type(data["extraction_count"]) != int
        or len(rows) != w
        or any(type(row) != str or len(row) != w or set(row) - set("#=.+iDG") for row in rows)
        or data["extraction_count"] != cfg.extraction_count
    ):
        raise ValueError("碰撞格尺寸、字符或撤离数错误")
    mask = {(x, z): v for z, row in enumerate(rows) for x, v in enumerate(row) if v != "#"}
    if any(
        abs(i + 0.5 - w / 2) * CELL >= cfg.width / 2 - CELL
        or abs(j + 0.5 - w / 2) * CELL >= cfg.height / 2 - CELL
        for i, j in mask
    ):
        raise ValueError("道路超出玩法边界")
    sites = {}
    for key, i, j in data["sites"]:
        if type(i) != int or type(j) != int or key in sites or (i, j) in sites.values():
            raise ValueError("地标重叠或无效")
        sites[key] = i, j
    if set(sites) != set(EXITS + HUTS + EVENTS):
        raise ValueError("地标不完整")
    for key in HUTS:
        i, j = sites[key]
        if mask.get((i, j)) != "i" or any(mask.get((i, j + k)) != "D" for k in (-2, 2)):
            raise ValueError("避难所门被挡住")
    gates = {j * w + i + 1 for (i, j), v in mask.items() if v == "G"}
    for line in data["gates"]:
        if len(line) not in (3, 4, 5) or any(type(n) != int for n in line):
            raise ValueError("闸门格式错误")
        step = line[1] - line[0]
        if step not in (1, w) or line != [line[0] + i * step for i in range(len(line))]:
            raise ValueError("闸门方向错误")
        j, i = divmod(line[len(line) // 2] - 1, w)
        dx, dz = (1, 0) if step == w else (0, 1)
        if any(mask.get((i + s * dx, j + s * dz), "#") in "#G" for s in (-1, 1)):
            raise ValueError("闸门两侧不通")
        for n in line:
            if n not in gates:
                raise ValueError("闸门与碰撞格不符")
            gates.remove(n)
    steps = route(mask, sites["squad_spawn"])
    if (
        gates
        or set(steps) != {p for p, v in mask.items() if v != "G"}
        or not set(sites.values()) <= steps.keys()
    ):
        raise ValueError("存在断路或闸门不完整")
    caches = data.get("caches", [])
    active = data.get("cache_count", len(caches) if isinstance(caches, list) else 0)
    if not isinstance(caches, list) or type(active) != int or not 0 <= active <= len(caches):
        raise ValueError("补给点数量无效")
    reserved = set(sites.values())
    for i, j in caches:
        if type(i) != int or type(j) != int:
            raise ValueError("补给点坐标无效")
        for pos in ((i, j), (i - 3, j), (i + 3, j), (i, j + 3)):
            if pos in reserved or pos not in steps or mask[pos] != "+":
                raise ValueError("补给点或守卫不可达或重叠")
            reserved.add(pos)
    if "cache_tiers" in data:
        tiers = data["cache_tiers"]
        if (
            not isinstance(tiers, list)
            or len(tiers) != len(caches)
            or any(type(t) != int or t not in TIER_COLORS for t in tiers)
        ):
            raise ValueError("补给点奖励等级无效")
    validate_exits(data, cfg, steps, mask, sites["squad_spawn"], CELL)
    if costs is None:
        costs = walking_distances(mask,sites)
    if "exit_candidates" in data:
        distances = {f"{kind}_{i}":round(costs[x,y],1)
                     for i,(kind,x,y) in enumerate(data["exit_candidates"],1)}
    else:
        distances = {key:round(costs[sites[key]],1) for key in EXITS}
    if min(distances.values()) < 0.3 * max(cfg.width, cfg.height):
        raise ValueError("撤离点过近")
    return distances


def generate(reward_regions=None, **options):
    return Mountain(Settings(**options)).build(reward_regions)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("output", type=Path, help="写入新场景包 JSON")
    for name, value in asdict(Settings()).items():
        parser.add_argument(
            "--" + name.replace("_", "-"), type=Settings.__annotations__[name], default=value, help=f"默认 {value}"
        )
    parser.add_argument(
        "--reward-regions", type=Path, help="奖励区域 JSON 数组，覆盖本地图的自动选址和定级"
    )
    args = vars(parser.parse_args())
    output = args.pop("output")
    if output.exists():
        parser.error("输出文件已存在，另选路径以保留旧场景")
    try:
        if args["reward_regions"] is not None:
            args["reward_regions"] = json.loads(args["reward_regions"].read_text(encoding="utf-8-sig"))
            if not isinstance(args["reward_regions"], list):
                raise ValueError("reward_regions 必须是数组")
        pack = generate(**args)
    except (ValueError, OSError) as error:
        parser.error(str(error))
    output.parent.mkdir(exist_ok=True, parents=True)
    with output.open("x", encoding="utf8") as f:
        json.dump(pack, f, ensure_ascii=False, separators=(",", ":"))
    print(output, "Y3 格点", pack["grid"], "×", pack["grid"], pack["stats"])
