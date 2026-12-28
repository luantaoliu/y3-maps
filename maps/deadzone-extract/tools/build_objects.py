#!/usr/bin/env python3
"""
从配置表生成物编包 assets/packs/objects.json
=======================================================================
Y3 的物编是工程里的一堆 JSON 文件，可以完全由代码写出来。本脚本把感染者、工事的
数值从 configs/ 读出来换算好，配上官方模板，y3_import.py objects 再写进具体工程。

  python tools/build_objects.py           # 重新生成
  python tools/build_objects.py --check   # 只核对是不是最新，不写文件

需要 lupa。改了 configs/zombies.lua、fortifications.lua、scene_models.lua 或本文件后重跑。
长度换算：配置里的距离和坐标同口径（厘米），物编里是米，差 100 倍。
"""
import json
import sys
from pathlib import Path

from lupa.lua54 import LuaRuntime

BASE = Path(__file__).resolve().parents[1]
REPO = BASE.parents[1]
TEMPLATES = REPO / "libs/y3-lualib/doc/skills/y3-obj-edit/data"
OUT = BASE / "assets/packs/objects.json"
OFFICIAL = BASE / "assets/packs/official.json"

NO_ATTACK = 999          # common_atk_type：没有普攻
HERO, BUILDING, MONSTER = 1, 2, 4

# 模板来自通用 MOBA 示例，带着一堆用不上的成长、掉落、货币，统一清零。
BLANK = dict.fromkeys(("agility agility_grow strength strength_grow intelligence intelligence_grow hp_max_grow hp_rec hp_rec_grow "
                       "mp_max mp_max_grow mp_rec mp_rec_grow attack_phy attack_phy_grow attack_speed_grow defense_phy defense_phy_grow "
                       "defense_mag defense_mag_grow reward_exp dead_exp dead_money blood_bar bar_show_name pkg_slot_size").split(), 0.0)
BLANK.update({"gold coin": 0, "has_mp": False, "has_shield": False, "can_flee": False, "attack_speed": 100.0,
              "idle_anim": "idle1", "special_idle_anim": "idle1", "default_behaviour_type": "", "alarm_range": 0.0,
              "cancel_alarm_range": 0.0, "blood_bar": 0, "bar_show_name": 0, "pkg_slot_size": 0, "ori_bits": 0,
              "body_size": 1.0, "destroy_after_die": True, "keep_dead_body_time": 0.0, "need_preview_billboard": False})
IDENTITY = ("key", "uid", "_ref_", "name", "description", "suffix")

# 听觉和仇恨由脚本管，这里只给一个走近才会注意到的警戒圈。(警戒米数, 体型, 普攻间隔)
# 编号按这里的顺序发放，新感染者加在最后
ZOMBIE_FEEL = {
    "zombie_walker": (4.5, 1.0, 1.4), "zombie_runner": (5.5, 1.0, 1.0), "zombie_riot": (4.5, 1.1, 1.6),
    "zombie_boomer": (4.5, 1.1, 1.8), "zombie_hunter": (7.0, 1.0, 1.0), "zombie_screamer": (6.0, 1.0, 1.6),
    "zombie_tanker": (4.5, 1.1, 1.8), "zombie_spitter": (6.0, 1.0, 1.6), "zombie_tyrant": (12.0, 1.5, 1.8),
    "zombie_loot_carrier": (0.0, 1.1, 1.6),
}
BITE_EFFECT = 104061     # 官方“红色嗜血受击”

# 场景交互物：名字、占地半径（米）、缩放
FIXTURES = {
    "loot_crate": ("物资箱", 0.4, 1.0), "extract_beacon": ("撤离信标", 0.3, 1.0), "rescue_heli": ("救援直升机", 0.0, 1.0),
    "airdrop_crate": ("空投补给箱", 0.5, 1.3), "ally_relic_bag": ("队友遗物包", 0.0, 1.0), "power_switch": ("区段配电箱", 0.4, 1.0),
    "armored_train": ("撤离装甲车", 0.0, 1.0), "vault_door": ("密室门", 0.7, 1.0), "sos_radio": ("求救终端", 0.3, 0.6),
    "comms_hub": ("通讯支点终端", 0.4, 0.5),
}
# 工事及其缩放。编号按这里的顺序发放，新工事加在最后
FORTS = {"fort_wire": 1.0, "fort_wall_riot": 1.0, "fort_claymore": 0.35, "fort_ammo_box": 0.8, "fort_floodlight": 1.0,
         "fort_turret_mg": 1.0, "fort_turret_sg": 1.0, "fort_turret_gatling": 1.2, "fort_fuel_barrel": 1.0,
         "fort_generator": 1.0, "fort_turret_flamer": 1.0, "fort_turret_emp": 0.8}

# 弹道：名字、官方特效、缩放
PROJECTILES = {
    "bullet_9mm": ("9mm 曳光", 103705, 0.22), "bullet_45acp": (".45 曳光", 103705, 0.28), "bullet_556": ("5.56 曳光", 103705, 0.25),
    "bullet_762": ("7.62 曳光", 103705, 0.32), "bullet_buckshot": ("鹿弹弹丸", 103705, 0.16), "bullet_sniper": ("狙击弹道", 104350, 0.6),
    "bullet_50bmg": (".50 重弹弹道", 104044, 0.6), "bullet_suppressed": ("消音弹道", 104289, 0.3),
    "bullet_40mm_gl": ("40mm 榴弹", 103353, 0.8), "bullet_flame_jet": ("火焰喷流", 104673, 0.9),
    "bullet_gold_tracer": ("鎏金曳光", 104350, 0.5),
}
FIRST_ID = {"hero": 134217857, "zombie": 134218001, "fort": 134219001, "fixture": 134219101, "projectile": 134220001}


def template(name, **changes):
    data = json.loads((TEMPLATES / f"{name}.json").read_text(encoding="utf-8-sig"))
    data.update(changes)
    return {key: value for key, value in sorted(data.items()) if key not in IDENTITY}


def tuple_of(*values):
    return {"__tuple__": True, "items": list(values)}


def build():
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.globals().package.path = f"{BASE.as_posix()}/?.lua;{REPO.as_posix()}/?.lua"
    load = lambda name: lua.eval(f"(require('configs.{name}'))")
    player = load("game_balance").PLAYER
    models = json.loads(OFFICIAL.read_text(encoding="utf-8"))["models"]["tactical"]
    scenery = load("scene_models").interactions
    ids_table = load("editor_ids")

    units, projectiles = {}, {}

    def add(table, group, key, kind, name, desc, fields):
        index = sum(item["group"] == group for item in table.values())
        table[key] = {"id": FIRST_ID[group] + index, "group": group, "template": kind, "name": name, "desc": desc, "set": fields}

    def body(radius, scale=1.0):
        return {"collision_radius_2": round(radius, 2), "dynamic_collision_r": round(radius, 2), "body_size": scale}

    def hp(value):
        return {"hp_max": float(value), "preview_billboard_health_value": float(value)}

    add(units, "hero", "survivor_hero", "hero", "幸存者", "玩家角色。外观由脚本按所选角色替换。", {
        **hp(player.base_max_hp), **body(0.35), "model": models["char_assault"], "common_atk_type": NO_ATTACK, "ori_speed": 3.0})

    zombies = {cfg.unit_id_key: cfg for cfg in load("zombies").LIST.values()}
    carrier = load("tactical_depth").LOOT_CARRIER
    zombies[carrier.unit_id_key] = carrier
    for key, (alarm, scale, interval) in ZOMBIE_FEEL.items():
        cfg = zombies[key]
        reach = round((cfg.attack_range or 110) / 100, 2)
        add(units, "zombie", key, "monster", cfg.name, "生命、攻击、移速在刷怪时按人数和难度重算，这里是基础值。", {
            **hp(cfg.hp), **body((cfg.body_radius or 40) / 100, scale), "model": models[key],
            "attack_phy": float(cfg.attack_dmg or 0), "ori_speed": round(cfg.move_speed / 100, 2),
            # 射程和间隔真正生效的是 simple_common_atk 里的，根级那份只是镜像
            "attack_range": reach, "simple_common_atk.attack_range": reach,
            "attack_interval": interval, "simple_common_atk.attack_interval": interval,
            "simple_common_atk.hit_effect.effect": BITE_EFFECT, "simple_common_atk.hit_effect.scale": 1.0,
            "default_behaviour_type": "caution" if alarm else "", "alarm_range": alarm, "cancel_alarm_range": round(alarm * 1.8, 1),
            "keep_dead_body_time": 6.0 if cfg.is_boss else 3.0})

    forts = {cfg.unit_id_key: cfg for cfg in load("fortifications").LIST.values()}
    for key, scale in FORTS.items():
        cfg = forts[key]
        # 不挡路的工事（铁丝网、地雷）给一个很小的碰撞，感染者可以踩过去
        radius = cfg.body_radius / 100 if cfg.solid else 0.1
        add(units, "fort", key, "building", cfg.name, cfg.desc, {
            **hp(cfg.max_hp), **body(radius, scale), "model": scenery[key]})

    for key, (name, radius, scale) in FIXTURES.items():
        add(units, "fixture", key, "building", name, "场景交互物，不参与战斗。", {
            **hp(99999), **body(radius, scale), "model": scenery[key]})

    flat = {"anim": "idle1", "base_color_mod": 1, "base_tint_color": [255, 255, 255, 0.5], "is_loop": True, "model": 103014,
            "model_opacity": 1.0, "offset": tuple_of(0.0, 0.0, 0.0), "rotate": tuple_of(0.0, 0.0, 0.0),
            "scale": [1.0, 1.0, 1.0], "use_base_tint_color": False}
    for key, (name, effect, scale) in PROJECTILES.items():
        look = [effect, tuple_of(0.0, 0.0, 0.0), tuple_of(0.0, 0.0, 0.0), tuple_of(scale, scale, scale), 1.0, flat]
        add(projectiles, "projectile", key, "projectile", name, "弹道只负责好看，伤害由脚本结算。", {"effect_friend": look, "effect_foes": look})

    for table, keys in ((units, ids_table.units), (projectiles, ids_table.projectiles)):
        missing = set(keys) ^ set(table)
        if missing:
            raise SystemExit(f"编号表和物编包对不上：{sorted(missing)}")
    still = {**BLANK, "common_atk_type": NO_ATTACK, "ori_speed": 0.0}
    return {
        "templates": {
            "hero": template("jzyx", **{**BLANK, "type": HERO}),
            "monster": template("jzxg", **{**BLANK, "type": MONSTER, "common_atk_type": 0}),
            "building": template("jz", **{**still, "type": BUILDING}),
            "projectile": template("tsw", max_duration=5),
        },
        "units": units,
        "projectiles": projectiles,
    }


def main():
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    pack = build()
    text = json.dumps(pack, ensure_ascii=False, indent=1) + "\n"
    if "--check" in sys.argv[1:]:
        same = OUT.is_file() and OUT.read_text(encoding="utf-8") == text
        print("物编包是最新的" if same else "物编包已过期，请重跑 python tools/build_objects.py")
        return 0 if same else 1
    OUT.write_text(text, encoding="utf-8", newline="\n")
    print(f"已写入 {OUT}：单位 {len(pack['units'])} 个，弹道 {len(pack['projectiles'])} 个")
    return 0


if __name__ == "__main__":
    sys.exit(main())
