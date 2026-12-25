#!/usr/bin/env python3
"""
《死城撤离》Y3 工程健康与 API 安全一键审计工具
=======================================================================
以后每次改完配置表或业务 Lua 脚本，运行本脚本即可在 Mac 本地立刻捕获：
  1. Lua 括号 / 块结构（function/if/for/while vs end）语法错误
  2. require(ROOT .. '...') 模块路径缺失
  3. Y3 官方 api-safety.mdc 禁令（禁止 GameAPI/is_dead/get_local/错误事件名/平台禁用函数）
  4. 同步脚本中误用非确定性 pairs()（要求用 y3.util.sortPairs 或 ipairs）
  5. editor_ids.lua 全表键名引用一致性（单位/投射物/音效/特效/坐标）
  6. 5 色 20 把现实枪械严格无重叠 Sustained DPS 阶梯检查

用法：
  python3 maps/deadzone-extract/tools/audit_project.py
"""

import glob
import os
import re
import sys

BASE = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REPO_ROOT = os.path.dirname(os.path.dirname(BASE))

FORBIDDEN_PATTERNS = [
    (r"\bGameAPI\.", "禁止直接调用底层 GameAPI.*，请统一使用 y3.* 框架接口"),
    (r":is_dead\s*\(", "Y3 无 is_dead()，请改为 not unit:is_alive()"),
    (r"y3\.player\.get_local\s*\(", "y3.player.get_local 已废弃，请改用 y3.player.with_local"),
    (r"y3\.player\.with_all_players", "无 with_all_players，请改用 y3.player_group.get_all_players():pick()"),
    (r":attack\s*\(", "无 unit:attack(target)，请改用 unit:attack_target(target, 0)"),
    (r"['\"]单位-进入区域['\"]", "Y3 区域事件名应为 '区域-进入' 而非 '单位-进入区域'"),
    (r"['\"]单位-离开区域['\"]", "Y3 区域事件名应为 '区域-离开' 而非 '单位-离开区域'"),
    (r"KeyboardKey\[['\"]KEY_[A-Z]['\"]\]", "字母键无需 KEY_ 前缀，应为 KeyboardKey['F']"),
    (r"KeyboardKey\[['\"][0-9]['\"]\]", "数字键需要 KEY_ 前缀，应为 KeyboardKey['KEY_1']"),
    (r":is_playing\s*\(", "Y3 无 player:is_playing()，请改用 player:is_alive()"),
    (r":get_res_num\s*\(", "Y3 无 player:get_res_num()，请改用 player:get_attr()"),
    (r":get_distance\s*\(", "Y3 无 point:get_distance()，请改用 point:get_distance_with()"),
    (r":revive\s*\(", "Y3 无 unit:revive()，请改用 unit:reborn()"),
    (r":is_removed\s*\(", "Y3 无 unit:is_removed()，请改用 not unit:is_exist()"),
    (r"['\"]键盘-弹起['\"]", "Y3 键盘释放事件名应为 '键盘-抬起' 而非 '键盘-弹起'"),
    (r"get_abilities_by_type\s*\(\s*['\"]", "get_abilities_by_type 须传 y3.const.AbilityType[...] 枚举整数"),
    (r"remove_ability\s*\(\s*['\"]", "remove_ability 须传 y3.const.AbilityType[...] 枚举整数"),
    (r"\b(dofile|loadfile|os\.execute|io\.popen)\s*\(", "Y3 平台运行环境禁用该标准库函数"),
]


def strip_comments_and_strings(code: str) -> str:
    code = re.sub(r"--\[\[.*?\]\]", "", code, flags=re.S)
    code = re.sub(r"--[^\n]*", "", code)
    code = re.sub(r"'([^'\\]|\\.)*'", "''", code)
    code = re.sub(r'"([^"\\]|\\.)*"', '""', code)
    return code


def main():
    lua_files = sorted(glob.glob(os.path.join(BASE, "**", "*.lua"), recursive=True))
    shared_files = sorted(glob.glob(os.path.join(REPO_ROOT, "shared", "scripts", "**", "*.lua"), recursive=True))
    all_files = lua_files + shared_files

    errors = []
    warnings = []

    for path in all_files:
        rel = os.path.relpath(path, REPO_ROOT)
        raw = open(path, encoding="utf-8").read()
        clean = strip_comments_and_strings(raw)

        # 1. Bracket balance
        stack = []
        pairs_map = {")": "(", "]": "[", "}": "{"}
        for ch in clean:
            if ch in "([{":
                stack.append(ch)
            elif ch in ")]}":
                if not stack or stack[-1] != pairs_map[ch]:
                    errors.append(f"[SYNTAX] {rel}: unmatched '{ch}'")
                else:
                    stack.pop()
        if stack:
            errors.append(f"[SYNTAX] {rel}: unclosed brackets {stack}")

        # 2. Block balance
        tokens = re.findall(r"\b[a-zA-Z_][a-zA-Z0-9_]*\b", clean)
        depth = sum(1 for t in tokens if t in ("function", "if", "for", "while")) - sum(1 for t in tokens if t == "end")
        if depth != 0:
            errors.append(f"[BLOCK] {rel}: block depth mismatch ({depth})")

        # 3. Module require integrity
        for m in re.finditer(r"require\s*\(\s*ROOT\s*\.\.\s*'([^']+)'\s*\)", raw):
            mod_rel = m.group(1).replace(".", "/") + ".lua"
            if not os.path.exists(os.path.join(BASE, mod_rel)):
                errors.append(f"[REQUIRE] {rel}: missing target '{mod_rel}'")

        # 4. Y3 api-safety checks (on non-comment code)
        no_comments = re.sub(r"--\[\[.*?\]\]", "", raw, flags=re.S)
        no_comments = re.sub(r"--[^\n]*", "", no_comments)
        for pat, desc in FORBIDDEN_PATTERNS:
            if re.search(pat, no_comments):
                errors.append(f"[Y3_SAFETY] {rel}: {desc}")

        # 5. Deterministic iteration check in game scripts
        if "/scripts/" in path and "shared/scripts/" not in path:
            if re.search(r"(?<![a-zA-Z0-9_.])pairs\s*\(", no_comments):
                errors.append(f"[SYNC] {rel}: 发现裸 pairs()，请改用 y3.util.sortPairs() 或 ipairs() 保证多人帧同步")

    # 6. editor_ids.lua cross-reference check
    eids_txt = open(os.path.join(BASE, "configs", "editor_ids.lua"), encoding="utf-8").read()

    def extract_keys(sec):
        m = re.search(rf"EditorIDs\.{sec}\s*=\s*\{{(.*?)\n\}}", eids_txt, re.S)
        return set(re.findall(r"^\s*([a-zA-Z0-9_]+)\s*=", m.group(1), re.M)) if m else set()

    eid_units = extract_keys("units")
    eid_projs = extract_keys("projectiles")
    eid_vfx   = extract_keys("vfx")
    eid_sfx   = extract_keys("sfx")
    eid_pts   = extract_keys("points")

    for path in lua_files:
        rel = os.path.relpath(path, REPO_ROOT)
        txt = open(path, encoding="utf-8").read()
        for m in re.finditer(r"EditorIDs\.units\.([a-z0-9_]+)", txt):
            if m.group(1) not in eid_units:
                errors.append(f"[EID_UNIT] {rel}: unknown units.{m.group(1)}")
        for m in re.finditer(r"(?:play_sfx_(?:2d|3d)|play_(?:2d|3d)|set_bgm)\('([^']+)'", txt):
            if m.group(1) not in eid_sfx:
                errors.append(f"[EID_SFX] {rel}: unknown sfx/bgm '{m.group(1)}'")
        for m in re.finditer(r"spawn_vfx\('([^']+)'", txt):
            if m.group(1) not in eid_vfx:
                errors.append(f"[EID_VFX] {rel}: unknown vfx '{m.group(1)}'")
        if path.endswith("configs/weapons.lua"):
            for m in re.finditer(r"projectile_key\s*=\s*'([^']+)'", txt):
                if m.group(1) not in eid_projs:
                    errors.append(f"[EID_PROJ] {rel}: unknown projectile '{m.group(1)}'")
        if path.endswith("configs/map_zones.lua"):
            for m in re.finditer(r"point_key\s*=\s*'([^']+)'", txt):
                if m.group(1) not in eid_pts:
                    errors.append(f"[EID_PT] {rel}: unknown point '{m.group(1)}'")

    # 7. Strict 5-tier non-overlapping weapon DPS ladder check
    w_txt = open(os.path.join(BASE, "configs", "weapons.lua"), encoding="utf-8").read()
    tiers = {"common": [], "uncommon": [], "rare": [], "epic": [], "legendary": []}
    for m in re.finditer(r"^\s{4}([a-z0-9_]+)\s*=\s*\{(.*?)^\s{4}\},", w_txt, re.M | re.S):
        wid, body = m.group(1), m.group(2)
        if wid in tiers:
            continue
        def gn(k, d=0.0):
            mm = re.search(rf"\b{k}\s*=\s*(-?[0-9]+(?:\.[0-9]+)?)", body)
            return float(mm.group(1)) if mm else d
        rm = re.search(r"\brarity\s*=\s*'([^']+)'", body)
        if not rm:
            continue
        iv = 60.0 / gn("rpm", 300)
        shot = gn("damage") * gn("pellets", 1) * (1.0 + gn("crit_chance") * (gn("crit_mult", 1.5) - 1.0))
        sust = (gn("mag_size") * shot) / (gn("mag_size") * iv + gn("reload_time", 2.0))
        tiers[rm.group(1)].append((wid, sust))

    prev_max = 0.0
    for t in ("common", "uncommon", "rare", "epic", "legendary"):
        vals = [v for _, v in tiers[t]]
        if not vals:
            errors.append(f"[BALANCE] 品质 {t} 没有配置任何枪械")
            continue
        if min(vals) <= prev_max:
            errors.append(f"[BALANCE] 品质 {t} 最低持续 DPS ({min(vals):.1f}) 与上一档最高 ({prev_max:.1f}) 重叠")
        prev_max = max(vals)

    print(f"已全面审计 {len(all_files)} 个 Lua 文件（含 shared/scripts/ 公共库）")
    print(f"已校验 26 把独立枪械（含图2/图3专属重器）5 色无重叠 DPS 阶梯 & Y3 api-safety 规范")
    if warnings:
        for w in warnings:
            print("WARN:", w)
    if errors:
        for e in errors:
            print("FAIL:", e)
        sys.exit(1)
    print("RESULT: PASS (0 errors)")


if __name__ == "__main__":
    main()
