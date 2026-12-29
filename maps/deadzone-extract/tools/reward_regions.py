"""奖励区域公共入口。选址、定级由调用者负责，地形实现负责开路和清场。"""

import math

TIER_COLORS = {1: '#8fd1ff', 2: '#d4b3ff', 3: '#ffac51', 4: '#db242c'}


def build_reward_regions(terrain, regions):
    """按输入顺序生成，每项为 {x, z, tier} 或 [x, z, tier]，世界坐标单位米。"""
    if not isinstance(regions, (tuple, list)):
        raise ValueError("reward_regions 必须是数组")
    plans, tiers = [], []
    for n, item in enumerate(regions, 1):
        label = f"reward_regions 第 {n} 项"
        if isinstance(item, dict) and set(item) == {"x", "z", "tier"}:
            x, z, tier = item["x"], item["z"], item["tier"]
        elif isinstance(item, (tuple, list)) and len(item) == 3:
            x, z, tier = item
        else:
            raise ValueError(f"{label} 需要 x、z、tier")
        if not all(type(v) in (int, float) and math.isfinite(v) for v in (x, z)):
            raise ValueError(f"{label} 坐标必须是有限数字")
        if type(tier) != int or tier not in TIER_COLORS:
            raise ValueError(f"{label} 奖励等级 tier 必须为 1、2、3 或 4")
        plan = terrain.plan_reward_region(x, z)
        if plan is None:
            raise ValueError(f"{label} ({x}, {z}) 越界、与已有设施冲突或无法接入道路")
        if any(math.dist(plan.center, other.center) < plan.radius + other.radius for other in plans):
            raise ValueError(f"{label} ({x}, {z}) 与其他奖励区域重叠")
        plans.append(plan)
        tiers.append(tier)

    # 整批校验成功后再修改地图，禁止失败时静默换位置或改等级。
    for plan in plans:
        terrain.apply_reward_region(plan)
    return [plan.cell for plan in plans], tiers
