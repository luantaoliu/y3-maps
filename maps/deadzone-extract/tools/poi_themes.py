"""通用 POI（兴趣点/片区）主题布置模块。

公共方法只负责按传入的主题配置放置建筑、街边物件和地表贴图；
各等级（T1/T2/T3/T4）或各地图的具体主题内容由调用方或配置表决定。
"""

import math

# T1 首批三套差异化片区主题（全部使用已验证的 Y3 模型与地表编号）
T1_THEMES = {
    "logging_camp": {
        "name": "林间伐木营地",
        "tier": 1,
        "surface_tex": 186,
        "surface_radius": 11.5,
        "buildings": [
            ("林舍", [100254, 100261], 0.82),
        ],
        "props": [
            ("货垛", 200686, (1.15, 1.15, 1.15), 5.6),
            ("货垛", 200686, (0.95, 1.0, 0.95), 7.2),
            ("旧车", 200951, 0.52, 6.8),
            ("路灯", 100213, 0.70, 5.2),
        ],
    },
    "road_checkpoint": {
        "name": "公路检查哨所",
        "tier": 1,
        "surface_tex": 231,
        "surface_radius": 11.0,
        "buildings": [
            ("哨所", [100054, 100055], 0.80),
        ],
        "props": [
            ("路障", 200663, (1.15, 0.80, 0.78), 5.4),
            ("路障", 200663, (1.15, 0.80, 0.78), 5.4),
            ("废车", 200738, 0.52, 6.6),
            ("路灯", 100213, 0.72, 5.0),
        ],
    },
    "river_outpost": {
        "name": "河谷补给前哨",
        "tier": 1,
        "surface_tex": 211,
        "surface_radius": 11.5,
        "buildings": [
            ("补给站", [100251], 0.76),
            ("货仓", [200860], 0.72),
        ],
        "props": [
            ("货垛", 200686, (1.20, 1.25, 1.10), 5.8),
            ("矮墙", 200663, (1.10, 0.75, 0.75), 5.5),
            ("路灯", 100213, 0.70, 5.2),
        ],
    },
}

T1_THEME_ORDER = ("logging_camp", "road_checkpoint", "river_outpost")


def validate_theme(theme, label="theme"):
    if not isinstance(theme, dict):
        raise ValueError(f"{label} 必须是字典")
    for key in ("name", "surface_tex", "surface_radius"):
        if key not in theme:
            raise ValueError(f"{label} 缺少字段 {key}")
    if not isinstance(theme["surface_tex"], int):
        raise ValueError(f"{label}.surface_tex 必须是整数")
    if not isinstance(theme["surface_radius"], (int, float)) or theme["surface_radius"] <= 0:
        raise ValueError(f"{label}.surface_radius 必须是正数")
    return theme


def resolve_themes(themes):
    if themes is None:
        return [T1_THEMES[k] for k in T1_THEME_ORDER]
    if not isinstance(themes, (list, tuple)):
        raise ValueError("poi_themes 必须是主题列表")
    out = []
    for idx, entry in enumerate(themes, 1):
        if isinstance(entry, str):
            if entry not in T1_THEMES:
                raise ValueError(f"poi_themes 第 {idx} 项未知主题名 {entry}")
            out.append(T1_THEMES[entry])
        else:
            out.append(validate_theme(entry, f"poi_themes 第 {idx} 项"))
    return out


def decorate_poi_props(terrain, center, theme, rng, max_props=None):
    """在指定空地边缘布置主题物件，不堵主干道与中心交互点。"""
    validate_theme(theme)
    cx, cz = center
    terrain.poi_patches.append((cx, cz, theme["surface_radius"], theme["surface_tex"], theme["name"]))
    props = list(theme.get("props") or ())
    if max_props is not None:
        props = props[:max_props]
    placed = []
    angles = [k * math.pi / 8 for k in range(16)]
    rng.shuffle(angles)
    for kind, model, scale, radius in props:
        for angle in angles:
            px, pz = cx + radius * math.cos(angle), cz + radius * math.sin(angle)
            if (
                abs(px) > terrain.cfg.width / 2 - 4
                or abs(pz) > terrain.cfg.height / 2 - 4
                or terrain.roads.distance(px, pz) < 4.5
                or any(math.hypot(px - u, pz - v) < 2.6 for u, v in placed)
                or any(math.hypot(px - u, pz - v) < 3.6 for u, v in terrain.cabins)
            ):
                continue
            terrain.add(kind, model, px, pz, scale, math.degrees(-angle) + 90)
            placed.append((px, pz))
            break
    return placed
