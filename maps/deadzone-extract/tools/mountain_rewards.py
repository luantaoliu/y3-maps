"""山地地图的默认选址策略，可替换为其他返回 [[x, z, tier], ...] 的方法。"""

import math
import random
from build_ridge import route


def mountain_rewards(terrain):
    spawn = terrain.world(*terrain.start)

    def eligible(p):
        x, z = p
        return (
            abs(x) <= terrain.cfg.width / 2 - 11
            and abs(z) <= terrain.cfg.height / 2 - 11
            and near_edge(terrain.cfg, x, z)
            and math.dist(p, spawn) > 35
            and terrain.bank(x, z) > 3
            and terrain.roads.distance(x, z) >= 13
            and terrain.trails.distance(x, z) >= 8
            and terrain.camps.distance(x, z) >= 14
            and all(math.dist(p, q) > 16 for q in terrain.reward_avoid)
        )

    if not terrain.cfg.cache_count:
        return []
    candidates = [p for p in terrain.levels if eligible(p)]
    random.Random(terrain.cfg.seed + 71).shuffle(candidates)
    selected = []
    mask, trails = terrain.mask.copy(), []
    for p in candidates:
        if len(selected) >= 2 * terrain.cfg.cache_count:
            break
        i, j = terrain.cell(*p)
        center = terrain.world(i, j)
        if not eligible(center) or any(math.dist(center, terrain.world(*q)) < 35 for q in selected):
            continue
        if any(math.dist(center, q) < 8 for q in trails):
            continue
        plan = terrain.plan_reward_region(*center)
        if plan is None:
            continue
        selected.append(plan.cell)
        trails.extend(q for q in plan.path if math.dist(q, center) > 5)
        for q, tile in plan.tiles.items():
            mask.setdefault(q, tile)
    tiers = cache_tiers(mask, selected, terrain.start)
    return [[*terrain.world(*p), t] for p, t in zip(selected, tiers)]


def near_edge(cfg, x, z):
    # 按短边计算外圈宽度。小图也给避让边界和修路留出余量。
    return min(cfg.width / 2 - abs(x), cfg.height / 2 - abs(z)) <= min(cfg.width, cfg.height) * 0.25


def cache_tiers(mask, caches, start):
    """按离开主路后的步行格数排序，同距时优先奖励离出生点更远的位置。"""
    if not caches:
        return []
    queue = [p for p, t in mask.items() if t == "="]
    steps = dict.fromkeys(queue, 0)
    for x, z in queue:
        for p in ((x - 1, z), (x + 1, z), (x, z - 1), (x, z + 1)):
            if p not in steps and mask.get(p, "#") not in "#G":
                steps[p] = steps[x, z] + 1
                queue.append(p)
    from_spawn = route(mask, start)
    order = sorted(
        range(len(caches)), key=lambda k: (steps[tuple(caches[k])], from_spawn[tuple(caches[k])])
    )
    tiers = [2] * len(caches)
    for rank, k in enumerate(order):
        tiers[k] = 1 + ((2 * rank + 1) * 3) // (2 * len(order))
    return tiers
