#!/usr/bin/env python3
"""
《死城撤离》Y3 工程静态审计
=======================================================================
改完配置或脚本后先跑一遍，几秒内给出：
  1. 括号与代码块配对；require 目标是否存在（含 shared/）
  2. Y3 官方 api-safety.mdc 禁令；调用的 y3.* 接口和对象方法在 y3-lualib 里是否真的存在
  3. 多人同步：游戏脚本里不允许裸 pairs()
  4. 素材解耦：除 scripts/core/assets.lua 外不得直接取资源编号；代码里写的音效、特效键必须登记
  5. 数据驱动：脚本不得按具体物件、介质、状态、怪物 ID 写分支
  6. 26 把枪五档持续 DPS 不重叠
  7. 配置字段必须有代码读取，防止规则写进了表里却没接线
  8. 配置交叉引用（需要 lupa，没装会提示并跳过，单测里也会跑）

用法：
  python3 maps/deadzone-extract/tools/audit_project.py
"""

import re
import sys
from pathlib import Path

BASE = Path(__file__).resolve().parents[1]
REPO_ROOT = BASE.parents[1]
LUALIB = REPO_ROOT / "libs" / "y3-lualib"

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

# 编辑器里的非表现类编号（碰撞、玩家槽、存档槽、界面路径）允许直接读取
DIRECT_ID_SECTIONS = {"terrain", "players", "save_slots", "ui"}
# 只给人看、或由编辑器物编承担的字段，不要求脚本读取
DESCRIPTIVE_FIELDS = {
    "attack_range",    # 感染者普攻距离，在物编里设置，这里是推荐值
    "value_per_pack",  # 弹药参考价
    "subtitle", "code", "bonus_desc", "color_hex", "unlock_hint",
    "daily_free_insure", "grant_squad_ammo_box",  # 商品特权说明，由 scripts/meta/platform_store.lua 按商品 ID 发放
}
STRING_METHODS = {"match", "gmatch", "gsub", "sub", "find", "format", "rep", "lower", "upper", "byte", "len"}


LEXEMES = re.compile(r"""(--\[\[.*?\]\]|--[^\n]*)|('(?:[^'\\\n]|\\.)*'|"(?:[^"\\\n]|\\.)*")""", re.S)


def strip_comments(code: str) -> str:
    """去掉注释，字符串里的 -- 原样保留。"""
    return LEXEMES.sub(lambda m: m.group(2) or "", code)


def strip_strings(code: str) -> str:
    return LEXEMES.sub("''", code)


class Source:
    def __init__(self, path: Path):
        self.path = path
        self.rel = path.relative_to(REPO_ROOT).as_posix()
        self.raw = path.read_text(encoding="utf-8")
        self.code = strip_comments(self.raw)
        self.bare = strip_strings(self.code)
        self.is_tool = "/tools/" in self.rel
        self.is_script = "/scripts/" in self.rel or self.rel.startswith("shared/scripts/")


def collect_sources():
    paths = sorted(BASE.rglob("*.lua")) + sorted((REPO_ROOT / "shared").rglob("*.lua"))
    return [Source(p) for p in paths]


def check_structure(src, errors):
    stack, partner = [], {")": "(", "]": "[", "}": "{"}
    for ch in src.bare:
        if ch in "([{":
            stack.append(ch)
        elif ch in ")]}":
            if not stack or stack.pop() != partner[ch]:
                errors.append(f"[SYNTAX] {src.rel}: 多余的 '{ch}'")
    if stack:
        errors.append(f"[SYNTAX] {src.rel}: 未闭合的括号 {stack}")
    words = re.findall(r"[A-Za-z_][A-Za-z0-9_]*", src.bare)
    depth = sum(w in ("function", "if", "for", "while") for w in words) - words.count("end")
    standalone_do = len(re.findall(r"^\s*do\s*$", src.bare, re.M)) + len(re.findall(r"^\s*do local\b", src.bare, re.M))
    if depth + standalone_do != 0:
        errors.append(f"[BLOCK] {src.rel}: 代码块与 end 数量不匹配（{depth + standalone_do:+d}）")


def check_requires(src, errors):
    roots = (BASE, REPO_ROOT, REPO_ROOT / "shared" / "scripts")
    for name in re.findall(r"require\s*\(?\s*(?:ROOT\s*\.\.\s*)?'([\w.]+)'", src.code):
        # 编辑器入口按安装后的命名空间加载，仍校验对应源码是否存在。
        if "assets" in src.path.parts:
            if name == "y3" and (LUALIB / "init.lua").is_file():
                continue
            name = name.removeprefix("deadzone.")
        target = name.replace(".", "/") + ".lua"
        if not name.endswith(".") and not any((root / target).exists() for root in roots):
            errors.append(f"[REQUIRE] {src.rel}: 找不到模块 {name}")


def check_safety(src, errors):
    for pattern, reason in FORBIDDEN_PATTERNS:
        if re.search(pattern, src.code):
            errors.append(f"[Y3_SAFETY] {src.rel}: {reason}")
    if src.is_script and re.search(r"(?<![\w.])pairs\s*\(", src.code):
        errors.append(f"[SYNC] {src.rel}: 发现裸 pairs()，请改用 y3.util.sortPairs() 或 ipairs()")


def lualib_names():
    """y3-lualib 里定义过的所有函数名、方法名，以及 y3.* 的一级模块。"""
    names, modules = set(), set()
    for path in LUALIB.rglob("*.lua"):
        text = path.read_text(encoding="utf-8", errors="ignore")
        names.update(re.findall(r"function\s+[\w.]+[.:](\w+)\s*\(", text))
        names.update(re.findall(r"^\s*[\w.]+\.(\w+)\s*=", text, re.M))
        names.update(re.findall(r"@field\s+(\w+)", text))
        modules.update(re.findall(r"^\s*y3\.(\w+)\s*=", text, re.M))
    return names, modules


def check_api(sources, errors, warnings):
    if not LUALIB.is_dir():
        warnings.append("找不到 libs/y3-lualib，跳过接口存在性检查")
        return
    names, modules = lualib_names()
    local = set(STRING_METHODS)
    for src in sources:
        if not src.is_tool:
            local.update(re.findall(r"function\s+[\w.]+[.:](\w+)\s*\(", src.code))
    for src in sources:
        if src.is_tool:
            continue
        for module, func in sorted(set(re.findall(r"\by3\.(\w+)[.:](\w+)", src.bare))):
            if module not in modules:
                errors.append(f"[API] {src.rel}: y3-lualib 没有 y3.{module}")
            elif module != "const" and func not in names:
                errors.append(f"[API] {src.rel}: y3-lualib 没有 y3.{module}.{func}")
        for method in sorted(set(re.findall(r"[\w\])]:(\w+)\s*\(", src.bare))):
            if method not in names and method not in local:
                errors.append(f"[API] {src.rel}: y3-lualib 和本工程都没有方法 :{method}()")


def table_keys(path: Path, header: str):
    """顶层配置表里缩进四格的键名。"""
    text = strip_comments(path.read_text(encoding="utf-8"))
    match = re.search(rf"{re.escape(header)}\s*=\s*\{{(.*?)\n\}}", text, re.S)
    if not match:
        raise SystemExit(f"{path.name} 里找不到 {header}")
    return set(re.findall(r"^\s{4}(\w+)\s*=", match.group(1), re.M))


def check_assets(sources, errors):
    ids_file = BASE / "configs" / "editor_ids.lua"
    sfx = table_keys(ids_file, "EditorIDs.sfx")
    vfx = table_keys(ids_file, "EditorIDs.vfx")
    for src in sources:
        if not src.is_script:
            continue
        if not src.rel.endswith("scripts/core/assets.lua"):
            for section in sorted(set(re.findall(r"EditorIDs\.(\w+)", src.bare)) - DIRECT_ID_SECTIONS):
                errors.append(f"[ASSET] {src.rel}: 直接读取了 EditorIDs.{section}，请改用 Assets")
        for key in re.findall(r"play_sfx_[23]d\(\s*'(\w+)'", src.code):
            if key not in sfx:
                errors.append(f"[ASSET] {src.rel}: 未登记的音效 {key}")
        for key in re.findall(r"spawn_vfx\(\s*'(\w+)'", src.code):
            if key not in vfx:
                errors.append(f"[ASSET] {src.rel}: 未登记的特效 {key}")


def check_data_driven(sources, errors):
    configs = BASE / "configs"
    ids = set()
    for name, header in (
        ("street_props.lua", "StreetProps.LIST"), ("zombies.lua", "Zombies.LIST"),
        ("world_laws.lua", "WorldLaws.stimuli"), ("world_laws.lua", "WorldLaws.media"),
        ("world_laws.lua", "WorldLaws.materials"), ("world_laws.lua", "WorldLaws.statuses"),
        ("world_laws.lua", "WorldLaws.bursts"), ("fortifications.lua", "Fortifications.LIST"),
        ("weapons.lua", "Weapons.LIST"),
    ):
        ids |= table_keys(configs / name, header)
    for src in sources:
        if not src.is_script:
            continue
        for left, value in sorted(set(re.findall(r"(\w+)\s*[=~]=\s*'(\w+)'", src.code))):
            # 护甲既是材质名也是物品大类；初始手枪不入库是存档规则。两者都与玩法反应无关
            if value in ids and (left, value) != ("kind", "armor") and value != "glock19":
                errors.append(f"[HARDCODE] {src.rel}: 按具体 ID '{value}' 写了分支，请改成配置属性")


def check_unread_fields(sources, errors):
    """配置表里的字段（不含以 ID 为键的条目）至少要在一处脚本或配置函数里被读到。"""
    reader = "\n".join(s.code for s in sources if s.is_script)
    tables = [s for s in sources if "configs" in s.path.parts]
    text = "\n".join(s.code for s in tables)
    known = set(re.findall(r"[a-z_][a-z0-9_]*", reader)) | set(re.findall(r"\.([a-z_][a-z0-9_]*)", text))
    # 在别处当条目 ID（值是表的键、或以字符串出现）的名字由查表读取，不算字段
    known |= set(re.findall(r"([a-z_][a-z0-9_]*)\s*=\s*\{", text)) | set(re.findall(r"'([a-z_0-9]+)'", text))
    ids = next(s.code for s in tables if s.path.name == "editor_ids.lua")
    known |= set(re.findall(r"([a-z_][a-z0-9_]*)\s*=", ids))
    for src in tables:
        # 数值 for 的初值不是配置字段，保留换行用于定位。
        code = re.sub(r"\bfor[ \t]+[a-z_]\w*[ \t]*=", "for ", src.code)
        for name, line in {m[1]: code.count("\n", 0, m.start()) + 1 for m in re.finditer(
                r"(?<![\w.])([a-z_][a-z0-9_]*)\s*=\s*(?:-?[\d.]+|true|false|'[^'\n]*')\s*[,}]", code)}.items():
            if name not in known and name not in DESCRIPTIVE_FIELDS:
                errors.append(f"{src.rel}:{line} 配置字段 {name} 没有任何代码读取")


def check_weapon_ladder(errors):
    text = (BASE / "configs" / "weapons.lua").read_text(encoding="utf-8")
    order = ("common", "uncommon", "rare", "epic", "legendary")
    tiers = {tier: [] for tier in order}
    for match in re.finditer(r"^\s{4}(\w+)\s*=\s*\{(.*?)^\s{4}\},", text, re.M | re.S):
        body = match.group(2)
        rarity = re.search(r"\brarity\s*=\s*'(\w+)'", body)
        if not rarity:
            continue

        def num(key, default=0.0):
            found = re.search(rf"\b{key}\s*=\s*(-?[0-9]+(?:\.[0-9]+)?)", body)
            return float(found.group(1)) if found else default

        shot = num("damage") * num("pellets", 1) * (1 + num("crit_chance") * (num("crit_mult", 1.5) - 1))
        magazine = num("mag_size")
        tiers[rarity.group(1)].append(magazine * shot / (magazine * 60 / num("rpm", 300) + num("reload_time", 2)))
    ceiling = 0.0
    for tier in order:
        if not tiers[tier]:
            errors.append(f"[BALANCE] 品质 {tier} 没有配置任何枪械")
            continue
        if min(tiers[tier]) <= ceiling:
            errors.append(f"[BALANCE] 品质 {tier} 最低持续 DPS {min(tiers[tier]):.1f} 与上一档最高 {ceiling:.1f} 重叠")
        ceiling = max(tiers[tier])
    return sum(len(v) for v in tiers.values())


def check_configs(errors, warnings):
    try:
        from lupa.lua54 import LuaRuntime
    except ImportError:
        warnings.append("未安装 lupa，跳过配置交叉引用检查（uv run --with lupa python tools/audit_project.py）")
        return 0
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.globals().package.path = f"{BASE.as_posix()}/?.lua;{REPO_ROOT.as_posix()}/?.lua"
    problems, checked = lua.execute((BASE / "tools" / "config_refs.lua").read_text(encoding="utf-8"))
    errors.extend(f"[REF] {text}" for text in problems.values())
    return checked


def main():
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    sources = collect_sources()
    errors, warnings = [], []
    for src in sources:
        check_structure(src, errors)
        check_requires(src, errors)
        check_safety(src, errors)
    check_api(sources, errors, warnings)
    check_assets(sources, errors)
    check_data_driven(sources, errors)
    check_unread_fields(sources, errors)
    guns = check_weapon_ladder(errors)
    refs = check_configs(errors, warnings)

    print(f"已审计 {len(sources)} 个 Lua 文件（含 shared/），{guns} 把枪的 DPS 阶梯，{refs} 处配置引用")
    for text in warnings:
        print("WARN:", text)
    for text in errors:
        print("FAIL:", text)
    print(f"RESULT: {'FAIL' if errors else 'PASS'} ({len(errors)} errors)")
    return 1 if errors else 0


if __name__ == "__main__":
    sys.exit(main())
