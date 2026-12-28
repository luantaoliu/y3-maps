#!/usr/bin/env python3
"""
把 Lua 配置导出成 JSON，写进网页原型 docs/ui-prototype.html
=======================================================================
网页原型不另外维护数值：街道骨架、地标模板、世界法则、枪械、怪物、出货表、关卡节奏都来自 configs/。
改完配置后跑一次本脚本即可同步；--check 只核对是否过期，供测试使用。

  uv run --with lupa python tools/build_prototype_data.py [--check]
"""
import argparse
import json
import re
import sys
from pathlib import Path

from lupa.lua54 import LuaRuntime, lua_type

MAP_ROOT = Path(__file__).resolve().parents[1]
REPO_ROOT = MAP_ROOT.parents[1]
PAGE = MAP_ROOT / "docs" / "ui-prototype.html"
BLOCK = re.compile(r'(<script id="deadzone-data" type="application/json">)(.*?)(</script>)', re.S)

# 只在编辑器或商城里有意义的字段，网页用不到
SKIP = {"unit_id_key", "unit_key", "store_key", "vfx_muzzle", "cash_reward", "exp_mult", "first_clear_cash",
        "unlock_rule", "unlocks_summary", "removed_summary", "default_contracts", "clear_title", "price_rmb"}

# 街道骨架是 OpenStreetMap 的衍生数据库，按 ODbL 分发时署名要跟着数据走，网页界面也显示这一行
CREDIT = {"text": "© OpenStreetMap contributors，ODbL", "url": "https://www.openstreetmap.org/copyright"}

COLLECT = """
local Roster   = require('configs.maps_roster')
local Weapons  = require('configs.weapons')
local Forts    = require('configs.fortifications')
local Gear     = require('configs.armor_and_throwables')
local Loot     = require('configs.loot_and_contracts')
local Depth    = require('configs.tactical_depth')
local Balance  = require('configs.game_balance')
local Zombies  = require('configs.zombies')
local Zones    = require('configs.map_zones')
local Laws     = require('configs.world_laws')
local Modules  = require('configs.comfort_modules')
local Roller   = require('scripts.core.loot_roller')

local function allowed(list, test)
    local out = {}
    for id, cfg in next, list do
        if test(id, cfg) then
            out[#out + 1] = id
        end
    end
    table.sort(out)
    return out
end
local function sorted(list)
    return allowed(list, function() return true end)
end

local maps = {}
for id, cfg in ipairs(Roster.LIST) do
    local guns = {}
    for _, rarity in ipairs({ 'common', 'uncommon', 'rare', 'epic', 'legendary' }) do
        guns[rarity] = Roller.guns_of(cfg, rarity)
    end
    maps[id] = {
        id = id, name = cfg.name, difficulty = cfg.difficulty, sensitivity = cfg.sensitivity, risk = cfg.risk,
        monster_pool = cfg.monster_pool, substitutes = cfg.substitutes, wave_extra = cfg.wave_extra,
        zones_enabled = cfg.zones_enabled, props = cfg.props, standing_water = cfg.standing_water,
        music_profile = cfg.music_profile, extraction_ids = cfg.extraction_ids, rules = cfg.rules,
        exclusive_gadgets = cfg.exclusive_gadgets, guns = guns, skeletons = cfg.skeletons,
        throwables = allowed(Gear.THROWABLES, function(t) return Roster.is_throwable_allowed(cfg, t) end),
        armors = allowed(Gear.ARMORS, function(a) return Roster.is_armor_allowed(cfg, a) end),
        forts = allowed(Forts.LIST, function(f, fc) return Roster.is_fort_allowed(cfg, f, fc) end),
    }
end

return {
    city = require('configs.city_blocks'), maps = maps, laws = Laws, cues = require('configs.world_cues'),
    props = require('configs.street_props'), weapons = Weapons.LIST, forts = Forts.LIST,
    armors = Gear.ARMORS, throwables = Gear.THROWABLES, throw_order = Gear.THROW_ORDER,
    zombies = Zombies.LIST, scaling = Zombies.PLAYER_SCALING, night_buff = Zombies.NIGHT_BUFF,
    loot = { rules = Loot.RULES, tables = Loot.ZONE_LOOT_TABLES, themes = Loot.THEMES, ammo = Loot.AMMO,
        consumables = Loot.CONSUMABLES, valuables = Loot.VALUABLES, gadgets = Depth.MAP_GADGETS,
        attachments = Depth.ATTACHMENTS, attachment_order = sorted(Depth.ATTACHMENTS) },
    balance = { player = Balance.PLAYER, interaction = Balance.INTERACTION, vision = Balance.VISION,
        build_limit = Balance.BUILD_LIMIT, director = Balance.ZOMBIE_DIRECTOR },
    extraction = Zones.EXTRACTION_POINTS, zone_pools = { green = Zones.ZONES.green.spawn_pool,
        yellow = Zones.ZONES.yellow.spawn_pool, red = Zones.ZONES.red.spawn_pool },
    heat = Depth.HEAT, modules = { order = Modules.ORDER, list = Modules.LIST, caps = Modules.CAPS },
    soundscape = require('configs.soundscape'), air = require('configs.air_support'),
    flow = require('configs.survival_flow'),
}
"""


def to_python(value):
    if lua_type(value) != "table":
        return value
    keys = list(value.keys())
    if keys and all(isinstance(k, int) for k in keys) and sorted(keys) == list(range(1, len(keys) + 1)):
        return [to_python(value[i]) for i in range(1, len(keys) + 1)]
    out = {}
    for key in sorted(keys, key=str):
        item = value[key]
        if key in SKIP or lua_type(item) == "function":
            continue
        out[str(key)] = to_python(item)
    return out


def build() -> str:
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.globals().package.path = f"{MAP_ROOT.as_posix()}/?.lua;{REPO_ROOT.as_posix()}/?.lua"
    lua.execute("require('tools.y3_mock').install({ players = 0 })")
    data = to_python(lua.execute(COLLECT))
    data["credit"] = CREDIT
    return json.dumps(data, ensure_ascii=False, separators=(",", ":"), sort_keys=True).replace("</", "<\\/")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--check", action="store_true", help="只检查网页里的数据是否与配置一致")
    args = parser.parse_args()
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    page = PAGE.read_text(encoding="utf-8")
    found = BLOCK.search(page)
    if not found:
        print("ERROR: 网页里找不到 deadzone-data 数据块")
        return 1
    fresh = build()
    if args.check:
        same = found.group(2).strip() == fresh
        print("网页数据与配置一致" if same else "ERROR: 网页数据已过期，请运行 tools/build_prototype_data.py")
        return 0 if same else 1
    page = page[: found.start(2)] + "\n" + fresh + "\n" + page[found.end(2):]
    PAGE.write_text(page, encoding="utf-8", newline="\n")
    print(f"已写入 {len(fresh) // 1024} KB 配置数据")
    return 0


if __name__ == "__main__":
    sys.exit(main())
