"""不开 Y3 编辑器看界面：在离线环境里跑真实的 Lua 界面代码，用正式素材画成图片。

    python tools/render_ui.py                 全部界面，输出到 docs/previews/ui_*.jpg
    python tools/render_ui.py stash raid      只画名字里带这些字的
    python tools/render_ui.py --out 目录      换个输出目录
    python tools/render_ui.py --no-icons      假装图标还没导入，看文字牌退化效果

控件位置、大小、层级、文字、图片、显隐都来自脚本；字体用本机微软雅黑，字宽和引擎里会有细微差别。
依赖：lupa、pillow。
"""
import argparse
import sys
from functools import lru_cache
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, str(Path(__file__).resolve().parent))
import test_gameplay  # noqa: E402

MAP_ROOT = Path(__file__).resolve().parents[1]
ART = MAP_ROOT / "assets" / "ui"
FONT = "C:/Windows/Fonts/msyh.ttc"
W, H = 1920, 1080

# 一个中期存档：各页都有东西可看
SETUP = """
local Mock = require('tools.y3_mock')
math.randomseed(11)
Mock.bind_assets()
local M = Mock.install({ players = 4, dynamic_ui = true })
require('scripts.main')
local State = require('scripts.core.state')
M.start()
local prof = State.players[1].profile
prof.cash, prof.map_exp, prof.raids_played, prof.raids_won, prof.total_kills, prof.best_single_loot = 18650, 2430, 23, 14, 1874, 41200
prof.map_extracts, prof.first_clears = { ['1'] = 6, ['2'] = 1, ['3'] = 0 }, { ['1'] = true }
prof.talents = { vitality = 4, mobility = 3, gunsmith = 6, fort_mastery = 1, scavenger = 0 }
prof.base, prof.materials = { armory = 2, clinic = 1, workshop = 1 }, { 7, 3, 5 }
prof.owned_backpacks.assault_pack, prof.equipped_backpack = true, 'assault_pack'
prof.unlocked_chars.medic, prof.unlocked_guns.m4a1 = true, true
prof.counters = { kills = 1874, specials = 64, bosses = 2, crates = 97, forts = 31, safehouses = 9, gates = 4, rushes = 12, extracts = 14, cargo = 1 }
prof.achv = { a_kills = 1, a_specials = 1 }
prof.stash_items = {}
for _, it in ipairs({ { 'weapon', 'akm', 2600 }, { 'weapon', 'mp5sd', 4200 }, { 'weapon', 'hk416', 9800 }, { 'armor', 'iotv_iii', 5200 }, { 'fort', 'wall_riot', 900 },
    { 'fort', 'wall_riot', 900 }, { 'fort', 'turret_mg', 2800 }, { 'fort', 'claymore', 1100 }, { 'fort', 'turret_shotgun', 5200 }, { 'attachment', 'holo_sight', 1800 },
    { 'fort', 'ammo_box', 1100 }, { 'fort', 'wire_barricade', 500 }, { 'weapon', 'benelli_m4', 4600 }, { 'attachment', 'suppressor_tac', 2400 } }) do
    prof.stash_items[#prof.stash_items + 1] = { kind = it[1], id = it[2], value = it[3] }
end
require('scripts.meta.lobby_meta').apply_meta_bonuses_to_hero(State.players[1])
State.lobby_ready = { [2] = true, [3] = true }
M.State = State
return M
"""

LOBBY = """
local M, tab, group, pick = ...
local Lobby = require('scripts.ui.lobby_ui')
local screen = Lobby.screen(1)
screen.tab, screen.group[tab] = tab, group
if pick then screen.pick[tab .. '.' .. require('scripts.ui.camp_pages')[tab].groups[group].id] = pick end
Lobby.refresh_player(M.State.players[1])
"""

LOBBY_SCENES = {
    "camp_deploy": ("deploy", 1, None), "camp_chars": ("chars", 1, "medic"), "camp_backpacks": ("chars", 2, "engineer_ruck"),
    "camp_guns": ("chars", 3, "hk416"), "camp_talents": ("talents", 1, "gunsmith"), "camp_upgrades": ("talents", 2, "safe_box"),
    "camp_stash": ("stash", 1, 9), "camp_base": ("base", 1, "workshop"), "camp_craft": ("base", 2, "turret"),
    "camp_shop": ("shop", 1, "akm"), "camp_boosters": ("shop", 4, "ap_ammo_kit"), "camp_daily": ("tasks", 1, None),
    "camp_achievements": ("tasks", 2, "a_crates"), "camp_pass": ("tasks", 3, "5"), "camp_mall": ("mall", 1, "monthly_pass"),
}

# 开局并把局面摆到有东西可看：受伤、背包有货、队友倒地、走近安全屋
RAID = """
local M = ...
for pid = 1, 4 do if not M.State.lobby_ready[pid] then M.chat('-ready', pid) end end
assert(M.State.started, '没有发车')
M.advance(95)
local State = M.State
local p = State.players[1]
local City = require('scripts.core.city')
local house = require('scripts.core.safehouse').list()[2]
p.hero:set_point(house.point)
for id, mate in pairs(State.players) do
    if id > 1 then mate.hero:set_point(M.point(house.point:get_x() + id * 160, house.point:get_y() - 220)) end
    mate.hero:set_hp(mate.hero:get_attr('最大生命') * ({ 0.62, 0.9, 0.35, 1 })[id])
end
for _, it in ipairs({ { 'valuable', 'gpu_module' }, { 'weapon', 'hk416' }, { 'attachment', 'holo_sight' }, { 'fort', 'turret_mg' }, { 'fort', 'claymore' }, { 'consumable', 'medkit' }, { 'consumable', 'armor_plate' }, { 'gadget', 'decoy_grenade' } }) do
    require('scripts.core.inventory_system').add_item(p, { kind = it[1], id = it[2], value = 2600 })
end
p.kills, p.cash_earned, State.street_heat = 47, 1350, 46
require('scripts.meta.missions').add(p, 'crates', 6)
M.advance(2)
"""

RAID_SCENES = {
    "raid_hud": "",
    "raid_perks": "require('scripts.core.perk_system').offer_three(p) M.advance(1)",
    "raid_bag": "p.pending_perks = nil require('scripts.ui.raid_bag').toggle(p)",
    "raid_map": "require('scripts.ui.raid_bag').close(p) require('scripts.ui.tac_map').toggle(p) M.advance(1)",
    "raid_result": """for id, q in pairs(M.State.players) do
        q.extracted, q.alive = id ~= 3, id ~= 3
        require('scripts.meta.archive_system').settle_player(q, id ~= 3, 1.35)
    end
    require('scripts.core.squad_rescue').check_match_end() M.advance(1)""",
}


def art_table():
    """素材名 → (编号, 文件)。编号随便给，只要脚本和画图对得上。"""
    files = {p.stem[3:]: p for p in sorted(ART.glob("dz_*.png"))}
    files.update({p.stem: p for p in sorted((ART / "icons").glob("*.png"))})
    return {name: (900000 + i, path) for i, (name, path) in enumerate(files.items())}


def start(icons=True):
    lua = test_gameplay.runtime()
    table = art_table()
    body = ",".join(f"['{n}']={i}" for n, (i, p) in table.items() if icons or p.parent == ART)
    lua.execute(f"package.loaded['configs.camp_art'] = {{{body}}}")
    return lua, lua.execute(SETUP), {i: p for i, p in table.values()}


@lru_cache(None)
def font(size):
    return ImageFont.truetype(FONT, max(8, int(size)))


@lru_cache(512)
def picture(path, w, h):
    return Image.open(path).convert("RGBA").resize((max(1, w), max(1, h)), Image.LANCZOS)


def rgb(hex_code):
    return tuple(int(hex_code[i:i + 2], 16) for i in (0, 2, 4))


def draw(widgets, files, background="3A4148"):
    """按创建顺序画：父先子后，同级后建的在上面。返回图片和越界、溢出问题清单。"""
    nodes = [w for w in widgets]
    index = {id_of(w): i for i, w in enumerate(nodes)}
    children = [[] for _ in nodes]
    roots = []
    for i, w in enumerate(nodes):
        parent = w["parent"]
        (children[index[id_of(parent)]] if parent is not None and id_of(parent) in index else roots).append(i)
    img = Image.new("RGBA", (W, H), rgb(background) + (255,))
    issues = []

    def visit(i, left, bottom):
        w = nodes[i]
        if w["visible"] is False:
            return
        width, height = w["w"] or W, w["h"] or H
        if w["x"] is not None:
            left, bottom = left + w["x"] - width / 2, bottom + w["y"] - height / 2
        box = (round(left), round(H - bottom - height), round(width), round(height))
        kind = w["kind"]
        if kind == "图片":
            alpha = round((w["alpha"] if w["alpha"] is not None else 100) * 2.55)
            if w["image"]:
                layer = picture(files[w["image"]], box[2], box[3])
                img.alpha_composite(layer, (max(0, box[0]), max(0, box[1])), (max(0, -box[0]), max(0, -box[1])))
            else:
                img.alpha_composite(Image.new("RGBA", (max(1, box[2]), max(1, box[3])), rgb(w["color"] or "FFFFFF") + (alpha,)), (max(0, box[0]), max(0, box[1])), (max(0, -box[0]), max(0, -box[1])))
        elif kind == "文本" and w["text"]:
            f = font(w["size"] or 16)
            pen = ImageDraw.Draw(img)
            lines = w["text"].split("\n")
            step = (w["size"] or 16) * 1.36
            top = box[1] if w["valign"] == "上" else box[1] + (box[3] - step * len(lines)) / 2
            for n, line in enumerate(lines):
                tw = pen.textlength(line, font=f)
                x = box[0] + {"左": 0, "中": (box[2] - tw) / 2, "右": box[2] - tw}[w["align"] or "左"]
                pen.text((x, top + n * step), line, font=f, fill=rgb(w["color"] or "FFFFFF"))
                if tw > box[2] + 3:
                    issues.append(f"文字超宽 {tw:.0f}>{box[2]}：{line}")
            if step * len(lines) > box[3] + step * 0.45:
                issues.append(f"文字超高 {len(lines)} 行放进 {box[3]}：{lines[0]}")
        for c in children[i]:
            visit(c, left, bottom)

    for i in roots:
        visit(i, 0, 0)
    return img.convert("RGB"), issues


def id_of(table):
    return table["uid"]


def widgets_of(M, pid=1):
    return [w for w in M["widgets"].values() if w["pid"] == pid]


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("names", nargs="*")
    parser.add_argument("--out", type=Path, default=MAP_ROOT / "docs" / "previews")
    parser.add_argument("--no-icons", action="store_true")
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    failed = 0

    def report(out, name, img, issues):
        nonlocal failed
        img.convert("RGB").save(out / f"ui_{name}.jpg", quality=88)
        failed += bool(issues)
        print(("OK  " if not issues else "WARN") + f" {name}", *issues[:6], sep="\n     " if issues else " ")

    lua, M, files = start(not args.no_icons)
    run = lua.eval("function(code, ...) return load(code)(...) end")
    for name, scene in LOBBY_SCENES.items():
        if args.names and not any(n in name for n in args.names):
            continue
        run(LOBBY, M, *scene)
        report(args.out, name, *draw(widgets_of(M), files))
    wanted = [n for n in RAID_SCENES if not args.names or any(x in n for x in args.names)]
    if wanted:
        run(RAID, M)
        for name, code in RAID_SCENES.items():
            run("local M = ... local p = M.State.players[1] " + code, M)
            if name in wanted:
                report(args.out, name, *draw(widgets_of(M), files))
    print("RESULT:", "PASS" if not failed else f"{failed} 个界面有文字放不下")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
