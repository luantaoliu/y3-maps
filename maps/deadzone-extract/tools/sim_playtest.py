#!/usr/bin/env python3
"""
《死城撤离（Deadzone Extract）》Mac 本地全流程模拟器与数值压测工具
=======================================================================
特点：
1. 直接解析 maps/deadzone-extract/configs/*.lua 中的真实配置表，
   无需安装 Y3 编辑器或本地 Lua，改完 Lua 数值立刻可验证！
2. 支持两种运行模式：
   - story : 输出一局完整 20~40 分钟战报（探索、摸枪/大红/工事、特感遇险、
             投掷物救场、自选撤离点布防、分波尸潮攻防、登机撤离结算）
   - batch : 对 地图1/2/3 × 1~4人 批量跑数百局蒙特卡洛压测，输出胜率、
             防线耐久余量、平均带出美元与各色枪械掉落占比，辅助精准调平衡！

用法示例：
  python3 maps/deadzone-extract/tools/sim_playtest.py --mode story --map 1 --players 4 --extract 2
  python3 maps/deadzone-extract/tools/sim_playtest.py --mode story --map 3 --players 4 --extract 4
  python3 maps/deadzone-extract/tools/sim_playtest.py --mode batch --runs 120
"""

import argparse
import math
import os
import random
import re
from collections import Counter

BASE_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
CFG_DIR = os.path.join(BASE_DIR, "configs")


# ---------------------------------------------------------------------------
# 轻量 Lua 配置表解析器（直接读取 configs/*.lua 真实数值）
# ---------------------------------------------------------------------------
def read_text(rel_path: str) -> str:
    with open(os.path.join(CFG_DIR, rel_path), encoding="utf-8") as f:
        return f.read()


def get_str(body: str, key: str, default: str = "") -> str:
    m = re.search(rf"\b{key}\s*=\s*'([^']*)'", body)
    return m.group(1) if m else default


def get_num(body: str, key: str, default: float = 0.0) -> float:
    m = re.search(rf"\b{key}\s*=\s*(-?[0-9]+(?:\.[0-9]+)?(?:\s*\*\s*[0-9]+)?)", body)
    if not m:
        return default
    expr = m.group(1)
    if "*" in expr:
        a, b = expr.split("*")
        return float(a.strip()) * float(b.strip())
    return float(expr)


def get_bool(body: str, key: str, default: bool = False) -> bool:
    m = re.search(rf"\b{key}\s*=\s*(true|false)", body)
    return (m.group(1) == "true") if m else default


def get_str_list(body: str, key: str):
    m = re.search(rf"\b{key}\s*=\s*\{{([^}}]*)\}}", body, re.S)
    if not m:
        return []
    return re.findall(r"'([^']+)'", m.group(1))


def get_int_list(body: str, key: str):
    m = re.search(rf"\b{key}\s*=\s*\{{([^}}]*)\}}", body, re.S)
    if not m:
        return []
    return [int(x) for x in re.findall(r"\b\d+\b", m.group(1))]


def load_weapons():
    txt = read_text("weapons.lua")
    weapons = {}
    for m in re.finditer(r"^\s{4}([a-z0-9_]+)\s*=\s*\{(.*?)^\s{4}\},", txt, re.M | re.S):
        wid, body = m.group(1), m.group(2)
        if wid in ("common", "uncommon", "rare", "epic", "legendary"):
            continue
        rpm = get_num(body, "rpm", 300)
        dmg = get_num(body, "damage", 20)
        pellets = get_num(body, "pellets", 1)
        mag = get_num(body, "mag_size", 20)
        reload_t = get_num(body, "reload_time", 2.0)
        cc = get_num(body, "crit_chance", 0.1)
        cm = get_num(body, "crit_mult", 1.6)
        shot_iv = 60.0 / rpm
        shot_dmg = dmg * pellets * (1.0 + cc * (cm - 1.0))
        sust_dps = (mag * shot_dmg) / (mag * shot_iv + reload_t)
        weapons[wid] = {
            "id": wid,
            "name": get_str(body, "cn_name", wid),
            "rarity": get_str(body, "rarity", "common"),
            "category": get_str(body, "category", "ar"),
            "sust_dps": sust_dps,
            "armor_pen": get_num(body, "armor_pen", 0.1),
            "pierce": get_num(body, "pierce", 1),
            "noise_radius": get_num(body, "noise_radius", 1200),
            "suppressed": get_bool(body, "suppressed", False),
            "exclusive_map": int(get_num(body, "exclusive_map", 0)),
            "value": int(get_num(body, "value", 500)),
        }
    return weapons


def load_zombies():
    txt = read_text("zombies.lua")
    zombies = {}
    for m in re.finditer(r"^\s{4}([a-z0-9_]+)\s*=\s*\{(.*?)^\s{4}\},", txt, re.M | re.S):
        zid, body = m.group(1), m.group(2)
        if not get_str(body, "unit_id_key"):
            continue
        zombies[zid] = {
            "id": zid,
            "name": get_str(body, "name", zid),
            "hp": get_num(body, "hp", 100),
            "armor": get_num(body, "armor", 0),
            "attack_dmg": get_num(body, "attack_dmg", 15),
            "wall_dmg_mult": get_num(body, "wall_dmg_mult", 1.0),
            "fort_damage": get_num(body, "fort_damage", 0),
            "is_boss": get_bool(body, "is_boss", False),
            "is_special": get_bool(body, "is_special", False),
        }
    scaling = {}
    for m in re.finditer(r"\[(\d+)\]\s*=\s*\{\s*hp_mult\s*=\s*([0-9.]+),\s*count_mult\s*=\s*([0-9.]+),\s*(?:special_count_mult\s*=\s*([0-9.]+),\s*)?boss_hp_mult\s*=\s*([0-9.]+)", txt):
        scaling[int(m.group(1))] = {
            "hp_mult": float(m.group(2)),
            "count_mult": float(m.group(3)),
            "special_count_mult": float(m.group(4)) if m.group(4) else float(m.group(3)),
            "boss_hp_mult": float(m.group(5)),
        }
    return zombies, scaling


def load_forts():
    txt = read_text("fortifications.lua")
    forts = {}
    for m in re.finditer(r"^\s{4}([a-z0-9_]+)\s*=\s*\{(.*?)^\s{4}\},", txt, re.M | re.S):
        fid, body = m.group(1), m.group(2)
        if not get_str(body, "kind"):
            continue
        rpm = get_num(body, "rpm", 0)
        dps = (get_num(body, "damage", 0) * get_num(body, "pellets", 1) * rpm / 60.0) if rpm > 0 else 0.0
        forts[fid] = {
            "id": fid,
            "name": get_str(body, "name", fid),
            "rarity": get_str(body, "rarity", "common"),
            "kind": get_str(body, "kind"),
            "max_hp": get_num(body, "max_hp", 500),
            "dps": dps,
            "armor_pen": get_num(body, "armor_pen", 0.25),
            "blast_damage": get_num(body, "blast_damage", 0),
            "exclusive_map": int(get_num(body, "exclusive_map", 0)),
            "value": int(get_num(body, "value", 500)),
        }
    return forts


def load_armors_and_throwables():
    txt = read_text("armor_and_throwables.lua")
    armors, throws = {}, {}
    for m in re.finditer(r"^\s{4}([a-z0-9_]+)\s*=\s*\{(.*?)^\s{4}\},", txt, re.M | re.S):
        iid, body = m.group(1), m.group(2)
        if "damage_reduce" in body:
            armors[iid] = {
                "id": iid,
                "name": get_str(body, "name", iid),
                "rarity": get_str(body, "rarity", "common"),
                "damage_reduce": get_num(body, "damage_reduce", 0.15),
                "max_durability": get_num(body, "max_durability", 120),
                "value": int(get_num(body, "value", 600)),
            }
        elif "fuse_time" in body:
            throws[iid] = {
                "id": iid,
                "name": get_str(body, "name", iid),
                "rarity": get_str(body, "rarity", "uncommon"),
                "kind": get_str(body, "kind", "damage"),
                "damage": get_num(body, "damage", 0),
                "dps": get_num(body, "dps", 0),
                "duration": get_num(body, "duration", 0),
                "value": int(get_num(body, "value", 600)),
            }
    return armors, throws


def load_maps():
    txt = read_text("maps_roster.lua")
    maps = {}
    for m in re.finditer(r"^\s{4}\[(\d+)\]\s*=\s*\{(.*?)^\s{4}\},", txt, re.M | re.S):
        mid, body = int(m.group(1)), m.group(2)
        allowed_m = re.search(r"allowed_rarities\s*=\s*\{([^}]+)\}", body)
        allowed = {}
        if allowed_m:
            for k, v in re.findall(r"(\w+)\s*=\s*(true|false)", allowed_m.group(1)):
                allowed[k] = (v == "true")
        maps[mid] = {
            "id": mid,
            "name": get_str(body, "name", f"Map {mid}"),
            "allowed_rarities": allowed,
            "bonus_weapons": set(get_str_list(body, "bonus_weapons")),
            "banned_weapons": set(get_str_list(body, "banned_weapons")),
            "banned_forts": set(get_str_list(body, "banned_forts")),
            "banned_armors": set(get_str_list(body, "banned_armors")),
            "banned_throwables": set(get_str_list(body, "banned_throwables")),
            "extraction_ids": get_int_list(body, "extraction_ids"),
            "zones_enabled": get_str_list(body, "zones_enabled"),
            "zombie_hp_mult": get_num(body, "zombie_hp_mult", 1.0),
            "loot_value_mult": get_num(body, "loot_value_mult", 1.0),
            "red_loot_mult": get_num(body, "red_loot_mult", 1.0),
            "require_power_key": get_bool(body, "require_power_key", False),
            "disable_early_solo": get_bool(body, "disable_early_solo", False),
        }
    return maps


def load_extractions():
    txt = read_text("map_zones.lua")
    exts = {}
    for m in re.finditer(r"^\s{4}\[(\d+)\]\s*=\s*\{(.*?)^\s{4}\},", txt, re.M | re.S):
        eid, body = int(m.group(1)), m.group(2)
        waves = []
        for wm in re.finditer(r"counts\s*=\s*\{([^}]+)\}", body):
            cnts = {k: int(v) for k, v in re.findall(r"(\w+)\s*=\s*(\d+)", wm.group(1))}
            waves.append(cnts)
        exts[eid] = {
            "id": eid,
            "name": get_str(body, "name", f"Extract {eid}"),
            "zone": get_str(body, "zone", "green"),
            "prep_seconds": int(get_num(body, "prep_seconds", 45)),
            "hold_seconds": int(get_num(body, "hold_seconds", 120)),
            "reward_mult": get_num(body, "reward_mult", 1.0),
            "waves": waves,
        }
    return exts


def armor_effective_mult(armor: float, pen: float) -> float:
    eff = max(0.0, armor * (1.0 - pen))
    red = (eff * 0.06) / (1.0 + eff * 0.06)
    return 1.0 - red


RARITY_CN = {
    "common": "白", "uncommon": "绿", "rare": "蓝",
    "epic": "紫", "legendary": "金", "red_loot": "大红"
}
RARITY_RANK = {"common": 1, "uncommon": 2, "rare": 3, "epic": 4, "legendary": 5}

ZONE_WEIGHTS = {
    "green":  {"common": 58, "uncommon": 34, "rare": 8,  "epic": 0,  "legendary": 0,  "red": 0.002},
    "yellow": {"common": 12, "uncommon": 42, "rare": 34, "epic": 11, "legendary": 1,  "red": 0.008},
    "red":    {"common": 0,  "uncommon": 8,  "rare": 28, "epic": 44, "legendary": 20, "red": 0.032},
}


# ---------------------------------------------------------------------------
# 单局全流程仿真引擎（探索搜箱 -> 悬赏/通电 -> 自选撤离布防 -> 尸潮守点登机）
# ---------------------------------------------------------------------------
def simulate_raid(db, map_id: int, players: int, extract_id: int = None, verbose: bool = False, use_shop_boosts: bool = False, overtime: int = 0):
    mcfg = db["maps"][map_id]
    if extract_id is None or extract_id not in mcfg["extraction_ids"]:
        extract_id = mcfg["extraction_ids"][-1 if map_id == 3 else min(1, len(mcfg["extraction_ids"]) - 1)]
    ecfg = db["extractions"][extract_id]
    waves = list(ecfg["waves"])
    for extra in range(1, overtime + 1):
        waves.append(dict(walker=12, runner=6, tyrant=extra))
        waves.extend([dict(walker=14, runner=6*extra, riot=2, boomer=1)] * 2)
    mult = ecfg["reward_mult"] * (1 + 0.5*overtime)

    log_lines = []
    def log(msg):
        if verbose:
            log_lines.append(msg)

    log(f"================ 《死城撤离》本地战报回放 ================")
    log(f"战区：{mcfg['name']} | 人数：{players}人 | 商城加强道具：{'已购全套强化' if use_shop_boosts else '无(裸装/常规)'} | 撤离点：{ecfg['name']} (倍率 ×{mult:.2f})")

    # 玩家出装初始化（图2/图3默认玩家已经从局外商店带了绿/蓝起装与 2~3 级护甲）
    starter_gun_id = {1: "mp5k", 2: "akm", 3: "m4a1"}[map_id]
    starter_armor_id = {1: "police_vest", 2: "kevlar_ii", 3: "iotv_iii"}[map_id]
    squad = []
    for i in range(players):
        squad.append({
            "name": f"队员{i+1}",
            "gun": db["weapons"][starter_gun_id],
            "armor": db["armors"][starter_armor_id],
            "hp": 220.0,
            "bag_value": 0,
            "safe_value": 0,
            "throws": Counter({"frag_grenade": 1, "flashbang": 1}),
            "alive": True,
        })
    forts_collected = Counter({"wall_riot": players})  # 每人起手 1 堵防爆墙
    if use_shop_boosts:
        # 模拟【仓库囤货 + 大背包一次性全装出征】：每人从仓库多背 2 堵防爆墙 + 全队额外带 2 座炮台 + 商城强化！
        forts_collected["wall_riot"] += players * 2
        forts_collected["turret_mg"] += 1
        forts_collected["turret_gatling" if map_id >= 2 else "turret_shotgun"] += 1
    guns_found_by_rarity = Counter()
    reds_found = 0

    # 1. 探索与搜箱阶段（20~28 分钟，每人搜 6~8 个物资箱 + 团队悬赏）
    zones = mcfg["zones_enabled"]
    # 模拟均分场景箱。实际局内可能有人漏搜或多拿。
    supply = {z: max(8 if z == "red" else 10, math.ceil(players*7/len(zones))) for z in zones}
    crates_per_player = min(7 + map_id, sum(supply.values()) // players)
    allowed_forts = [fid for fid, f in db["forts"].items() if fid not in mcfg["banned_forts"] and (f["exclusive_map"] in (0, map_id))]
    allowed_armors = [aid for aid in db["armors"] if aid not in mcfg["banned_armors"]]
    allowed_throws = [tid for tid in db["throws"] if tid not in mcfg["banned_throwables"]]

    for step in range(crates_per_player):
        minute = 2 + int(step * (15.0 / crates_per_player))
        for p in squad:
            zone = min((z for z in zones if supply[z]), key=lambda z: abs(zones.index(z) - step / crates_per_player * len(zones)))
            supply[zone] -= 1
            zw = ZONE_WEIGHTS[zone]
            # 抽大红
            if random.random() < zw["red"] * mcfg["red_loot_mult"]:
                val = int(random.choice([48000, 65000]) * mcfg["loot_value_mult"])
                p["safe_value"] += val
                reds_found += 1
                log(f"[{minute:02d}:00][{zone.upper()}] 🔥 {p['name']} 摸出【大红】镇馆之宝！已自动入安全箱 (+${val})")
                continue

            roll = random.random()
            if roll < 0.34:
                # 抽本图合法分级枪械
                valid_guns = []
                weights = []
                for gid, w in db["weapons"].items():
                    if gid in mcfg["banned_weapons"]:
                        continue
                    if w["exclusive_map"] not in (0, map_id):
                        continue
                    if not mcfg["allowed_rarities"].get(w["rarity"], False) and gid not in mcfg["bonus_weapons"]:
                        continue
                    wt = zw.get(w["rarity"], 0)
                    if gid in mcfg["bonus_weapons"]:
                        wt = max(wt, 4 if zone == "red" else 0)
                    if wt > 0:
                        valid_guns.append(w)
                        weights.append(wt)
                if valid_guns:
                    picked = random.choices(valid_guns, weights=weights, k=1)[0]
                    guns_found_by_rarity[picked["rarity"]] += 1
                    if picked["sust_dps"] > p["gun"]["sust_dps"]:
                        p["gun"] = picked
                        log(f"[{minute:02d}:00][{zone.upper()}] {p['name']} 换装 [{RARITY_CN[picked['rarity']]}]{picked['name']} (持续DPS {picked['sust_dps']:.0f} | 枪声 {int(picked['noise_radius'])})")
                    else:
                        p["bag_value"] += int(picked["value"] * mcfg["loot_value_mult"])

            elif roll < 0.68:
                # 抽防线工事（红区更高概率出高级炮台）
                fweights = []
                for fid in allowed_forts:
                    f = db["forts"][fid]
                    wt = 30 if f["kind"] in ("wall", "supply", "trap") else (18 if zone != "green" else 5)
                    if f["id"] == "turret_gatling":
                        wt = 16 if zone == "red" else 4
                    fweights.append(wt)
                fid = random.choices(allowed_forts, weights=fweights, k=1)[0]
                forts_collected[fid] += 1
                if db["forts"][fid]["kind"] == "turret":
                    log(f"[{minute:02d}:00][{zone.upper()}] 🛠️ {p['name']} 搜到撤离防线神器：[{RARITY_CN[db['forts'][fid]['rarity']]}]{db['forts'][fid]['name']}！")

            elif roll < 0.82 and allowed_armors:
                aid = random.choice(allowed_armors)
                acfg = db["armors"][aid]
                if acfg["damage_reduce"] > p["armor"]["damage_reduce"]:
                    p["armor"] = acfg
                    log(f"[{minute:02d}:00][{zone.upper()}] 🛡️ {p['name']} 升级护甲 → [{RARITY_CN[acfg['rarity']]}]{acfg['name']} (减伤 {int(acfg['damage_reduce']*100)}%)")
            else:
                v = int(random.choice([950, 1350, 3200, 3800, 8800 if zone != "green" else 1350]) * mcfg["loot_value_mult"])
                p["bag_value"] += v

            # 顺带摸投掷物
            if random.random() < 0.30 and allowed_throws:
                p["throws"][random.choice(allowed_throws)] += 1

    # 悬赏合同完成奖励
    contract_cash = int((4500 + map_id * 3500) * mcfg["loot_value_mult"])
    bonus_turret = "turret_gatling" if (map_id >= 2 and "turret_gatling" not in mcfg["banned_forts"]) else "turret_mg"
    forts_collected[bonus_turret] += 1
    for p in squad:
        p["bag_value"] += contract_cash // players
    log(f"[17:00] 🎯 悬赏合同达成！全队获赏金 ${contract_cash}，并获防线空投：{db['forts'][bonus_turret]['name']}")
    if mcfg["require_power_key"]:
        log(f"[18:00] ⚡ 小队击杀红区守门暴君，启动主电源解锁零号停机坪撤离权限！")

    # 2. 撤离点布防阶段（汇总全队工事 -> 总防线血量 + 炮台 DPS + 地雷/投掷物清潮爆发）
    fort_hp_mult = 1.35 if use_shop_boosts else 1.0
    turret_dps_mult = 1.12 if use_shop_boosts else 1.0
    wall_hp = 0.0
    turret_dps = 0.0
    burst_aoe_pool = 0.0
    deployed_summary = []
    for fid, cnt in forts_collected.items():
        if cnt <= 0:
            continue
        f = db["forts"][fid]
        deployed_summary.append(f"{f['name']}×{cnt}")
        if f["kind"] in ("wall", "barrier"):
            wall_hp += f["max_hp"] * cnt * fort_hp_mult
        elif f["kind"] == "turret":
            turret_dps += f["dps"] * cnt * 0.78 * turret_dps_mult
            wall_hp += f["max_hp"] * 0.4 * cnt * fort_hp_mult
        elif f["kind"] == "emp":
            wall_hp += f["max_hp"] * 0.6 * cnt * fort_hp_mult
            turret_dps += 35.0 * cnt * turret_dps_mult
        elif f["kind"] == "trap":
            burst_aoe_pool += f["blast_damage"] * 2.8 * cnt

    # 投掷物（手雷+燃烧瓶）折算清潮输出，震撼弹+烟雾弹折算容错救场减伤
    smoke_flash_bonus = 0
    for p in squad:
        for tid, cnt in p["throws"].items():
            t = db["throws"][tid]
            if t["kind"] == "damage":
                burst_aoe_pool += t["damage"] * 2.5 * cnt
            elif t["kind"] == "fire":
                burst_aoe_pool += (t["dps"] * t["duration"]) * 2.2 * cnt
            else:
                smoke_flash_bonus += cnt

    log(f"[19:00] 🚨 全队抵达 {ecfg['name']} 打响红色信号弹！布防 {ecfg['prep_seconds']} 秒：")
    log(f"        已部署工事：{', '.join(deployed_summary)}")
    log(f"        小队主武器：{', '.join(p['name'] + '[' + RARITY_CN[p['gun']['rarity']] + ']' + p['gun']['name'] for p in squad)}")
    log(f"        防线总耐久：{wall_hp:.0f} HP | 炮台总DPS：{turret_dps:.0f} | 投掷/地雷爆发池：{burst_aoe_pool:.0f}")

    # 3. 撤离尸潮多波攻防计算（加入走位失误/特感偷袭/换弹空窗真实波动）
    scaling = db["scaling"][players]
    ap_bonus = 0.15 if use_shop_boosts else 0.0
    special_dmg_mult = 1.20 if use_shop_boosts else 1.0
    adr_dps_mult = 1.12 if use_shop_boosts else 1.0   # 肾上腺素换弹加速
    turbo_mult = 0.85 if use_shop_boosts else 1.0     # 高频信标缩短守点时间 15%

    squad_raw_dps = sum(p["gun"]["sust_dps"] * (1.0 + (p["gun"]["pierce"] - 1) * 0.25) for p in squad) * adr_dps_mult
    avg_pen = min(0.95, sum(p["gun"]["armor_pen"] for p in squad) / players + ap_bonus)
    # 含背包自带绷带/急救箱局内回血折算 + 肾上腺素濒死自救
    med_heal_ehp = sum(110.0 / (1.0 - p["armor"]["damage_reduce"]) for p in squad)
    self_revive_ehp = (150.0 * players) if use_shop_boosts else 0.0
    hp_pool_squad = sum(p["hp"] / (1.0 - p["armor"]["damage_reduce"]) for p in squad) * (1.0 + smoke_flash_bonus * 0.09) + med_heal_ehp + self_revive_ehp

    cur_wall_hp = wall_hp
    cur_squad_ehp = hp_pool_squad
    survived_all = True

    for w_idx, counts in enumerate(waves, 1):
        if w_idx == len(ecfg["waves"]) + 1:
            cur_wall_hp += db["forts"]["wall_riot"]["max_hp"] * players * fort_hp_mult
        wave_ehp_needed = 0.0
        wave_fort_threat = 0.0
        wave_player_threat = 0.0
        wave_total_cnt = 0

        # 每波存在随机临场波动（搜箱运气、特感偷袭、换弹时机）
        chaos_factor = random.uniform(0.80, 1.35)

        for ztype, base_n in counts.items():
            z = db["zombies"][ztype]
            mult_cnt = scaling["special_count_mult"] if z["is_special"] else scaling["count_mult"]
            cnt = base_n if z["is_boss"] else max(1, math.floor(base_n * mult_cnt + 0.5))
            hp_mult = (scaling["boss_hp_mult"] if z["is_boss"] else scaling["hp_mult"]) * mcfg["zombie_hp_mult"]
            unit_hp = z["hp"] * hp_mult
            eff_mult = armor_effective_mult(z["armor"], avg_pen) * (special_dmg_mult if (z["is_special"] or z["is_boss"]) else 1.0)
            wave_ehp_needed += (unit_hp * cnt) / max(0.25, eff_mult)
            wave_total_cnt += cnt

            if z["fort_damage"] > 0:
                wave_fort_threat += z["fort_damage"] * cnt * (0.48 if avg_pen >= 0.35 else 0.72)
            wave_fort_threat += z["attack_dmg"] * z["wall_dmg_mult"] * cnt * 1.45
            wave_player_threat += z["attack_dmg"] * cnt * 0.36

        use_aoe = min(burst_aoe_pool, wave_ehp_needed * 0.28)
        burst_aoe_pool -= use_aoe
        net_ehp = max(0.0, wave_ehp_needed - use_aoe)

        total_dps = squad_raw_dps + (turret_dps if cur_wall_hp > 0 else turret_dps * 0.45)
        clear_sec = (net_ehp / max(1.0, total_dps)) * chaos_factor
        wave_budget_sec = (ecfg["hold_seconds"] * turbo_mult) / max(1, len(ecfg["waves"])) if w_idx <= len(ecfg["waves"]) else 30
        pressure = clear_sec / max(10.0, wave_budget_sec)

        wall_loss = wave_fort_threat * min(2.0, max(0.45, pressure * 0.92))
        if cur_wall_hp >= wall_loss:
            cur_wall_hp -= wall_loss
            player_loss = wave_player_threat * 0.22 * max(0.55, pressure) * chaos_factor
        else:
            overflow = wall_loss - cur_wall_hp
            cur_wall_hp = 0.0
            player_loss = wave_player_threat * 0.78 * max(0.65, pressure) * chaos_factor + overflow * 0.16

        cur_squad_ehp -= player_loss
        log(f"  [尸潮第 {w_idx}/{len(waves)} 波] 共 {wave_total_cnt} 只 | 清理用时 {clear_sec:.1f}s | 剩余墙血 {cur_wall_hp:.0f} | 小队余量 {max(0, cur_squad_ehp):.0f} EHP")

        if cur_squad_ehp <= 0:
            survived_all = False
            log(f"  ❌ 防线全面崩溃，小队在第 {w_idx} 波阵亡！仅保底带走安全箱物资。")
            break

    # 4. 结算
    total_payout = 0
    if survived_all:
        for p in squad:
            val = int((p["bag_value"] + p["safe_value"] + p["gun"]["value"]) * mult)
            total_payout += val
        log(f"[登机] 🚁 武装直升机落地！全员成功登机带货撤离！全队总收益：${total_payout:,}（人均 ${total_payout//players:,}）")
    else:
        for p in squad:
            total_payout += p["safe_value"]
        log(f"[结算] 未能撤离，安全箱保底挽回损失：${total_payout:,}")

    return {
        "win": survived_all,
        "payout_per_player": total_payout // players,
        "wall_hp_left": cur_wall_hp,
        "guns_by_rarity": guns_found_by_rarity,
        "reds_found": reds_found,
        "logs": log_lines,
    }


def main():
    parser = argparse.ArgumentParser(description="死城撤离 Mac 本地全流程模拟器")
    parser.add_argument("--mode", choices=["story", "batch"], default="batch")
    parser.add_argument("--map", type=int, default=1, choices=[1, 2, 3])
    parser.add_argument("--players", type=int, default=4, choices=[1, 2, 3, 4])
    parser.add_argument("--extract", type=int, default=None)
    parser.add_argument("--runs", type=int, default=150)
    parser.add_argument("--overtime", type=int, choices=[0, 1, 2], default=0, help="模拟全票追加防守次数")
    parser.add_argument("--seed", type=int, default=42)
    parser.add_argument("--boosted", action="store_true", help="是否启用营地商城全套加强道具")
    args = parser.parse_args()

    random.seed(args.seed)
    zombies, scaling = load_zombies()
    armors, throws = load_armors_and_throwables()
    db = {
        "weapons": load_weapons(),
        "zombies": zombies,
        "scaling": scaling,
        "forts": load_forts(),
        "armors": armors,
        "throws": throws,
        "maps": load_maps(),
        "extractions": load_extractions(),
    }

    if args.mode == "story":
        res = simulate_raid(db, args.map, args.players, args.extract, overtime=args.overtime, verbose=True, use_shop_boosts=args.boosted)
        print("\n".join(res["logs"]))
        return

    print(f"=== 多地图 × 1~4人 蒙特卡洛压测（加守{args.overtime}次，每组 {args.runs} 局：【单局临时防线】vs【仓库囤货大背包一次性总攻】）===")
    print(f"{'战区地图':<22} {'人数':>4} {'撤离':>4} {'临时防线':>8} {'囤货大包总攻':>12} {'人均带出$':>10} {'墙余血':>7} {'大红/局':>7}")
    print("-" * 92)
    for map_id in [1, 2, 3]:
        mcfg = db["maps"][map_id]
        ext_id = mcfg["extraction_ids"][-1] if map_id == 3 else mcfg["extraction_ids"][0 if map_id == 1 else 1]
        for players in [1, 2, 3, 4]:
            w_norm = w_boost = payouts = reds = 0
            walls = 0.0
            for run in range(args.runs):
                # 各轮次用相同搜索样本，避免加守改变后续组的随机序列。
                seed = (args.seed, map_id, players, run)
                random.seed(str(seed))
                rn = simulate_raid(db, map_id, players, ext_id, overtime=args.overtime, verbose=False, use_shop_boosts=False)
                random.seed(str(seed))
                rb = simulate_raid(db, map_id, players, ext_id, overtime=args.overtime, verbose=False, use_shop_boosts=True)
                if rn["win"]: w_norm += 1
                if rb["win"]: w_boost += 1
                payouts += rn["payout_per_player"]
                walls += rn["wall_hp_left"]
                reds += rn["reds_found"]
            print(f"{mcfg['name']:<20} {players:>3}人  #{ext_id:<3} {w_norm/args.runs*100:7.1f}% {w_boost/args.runs*100:11.1f}%  ${payouts//args.runs:>8,} {walls/args.runs:7.0f} {reds/args.runs:7.2f}")


if __name__ == "__main__":
    main()
