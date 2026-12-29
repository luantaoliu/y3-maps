--[[
    战斗信息栏、强化三选一、个人结算页
    ================================================================
    - 全部由脚本在主画布上创建；没有画布时静默跳过，信息仍走聊天栏。
    - 血量、弹药、读条每 0.2 秒刷新，其余每秒刷新；值没变就不碰引擎。
    - 背包面板见 raid_bag.lua，战术地图见 tac_map.lua。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local RogueGear = require(ROOT .. 'configs.rogue_gear')
local IDs           = require(ROOT .. 'configs.resolved_ids')
local Balance       = require(ROOT .. 'configs.game_balance')
local Zones         = require(ROOT .. 'configs.map_zones')
local MetaUnlocks   = require(ROOT .. 'configs.meta_unlocks')
local ModesAndPerks = require(ROOT .. 'configs.modes_and_perks')
local ExpeditionCfg = require(ROOT .. 'configs.expedition')
local Gear          = require(ROOT .. 'configs.armor_and_throwables')
local Weapons       = require(ROOT .. 'configs.weapons')
local State         = require(ROOT .. 'scripts.core.state')
local City          = require(ROOT .. 'scripts.core.city')
local PerkSystem    = require(ROOT .. 'scripts.core.perk_system')
local HordeDirector = require(ROOT .. 'scripts.core.horde_director')
local Hud           = require(ROOT .. 'scripts.ui.hud_bridge')
local Style         = require(ROOT .. 'scripts.ui.camp_style')
local ItemInfo      = require(ROOT .. 'scripts.ui.item_info')
local RaidBag       = require(ROOT .. 'scripts.ui.raid_bag')
local TacMap        = require(ROOT .. 'scripts.ui.tac_map')
local Hotkeys       = require(ROOT .. 'scripts.input.hotkeys')

local UI = {}

UI.prompt = nil          ---@type fun(p: table): string? 身边能按 F 做的事，由 main.lua 接上
UI.vote, UI.exit = nil, nil -- 结算页两个按钮，由 session.lua 接上

local FAST = 0.2
local PLATE = '0E1114'
local PHASE_HEX = { calm = '8EE0B4', build = 'FFC362', rush = 'FF6A55', relax = '8ED0FF' }
local ACTIONS = { heal = '治疗中', search = '搜索中', revive = '救援中', deploy = '架设中', armor_plate = '修补护甲', gate = '撬开闸门',
    hack = '接入通讯', prop = '操作中', safehouse = '关门', supply = '领取补给', call_extract = '呼叫撤离' }
local TALLY_ROWS = {
    { 'kills', '击杀感染者', 'ui_skull' }, { 'specials', '击杀特感', 'skill_weakpoint_mark' }, { 'bosses', '击杀暴君', 'ui_medal' }, { 'crates', '搜索物资箱', 'talent_scavenger' },
    { 'forts', '部署工事', 'fort_wall_riot' }, { 'rushes', '守住尸潮', 'talent_fort_mastery' }, { 'safehouses', '抵达安全屋', 'ui_safehouse' }, { 'gates', '打开警报捷径', 'ui_alarm' },
}

---@type table<integer, table>
local views = {}

local function show(node, on)
    if node.shown_state ~= on then
        node.shown_state = on
        node:set_visible(on)
    end
end

-- ============================================================================
-- 搭建
-- ============================================================================

local function build_top(v, canvas, w, h, scale)
    local top = Style.box(canvas, w / 2, h - 62 * scale, 960, 112)
    Style.fit(top, scale)
    v.top = top
    Style.rect(top, 480, 74, 960, 72, PLATE, 82)
    Style.rect(top, 480, 37, 960, 3, '95704A')
    v.city = Style.text(top, 164, 88, 296, 30, '', 20, 'FFDC92')
    v.mech = Style.text(top, 164, 60, 296, 24, '', 15, 'D9C7A8')
    v.clock = Style.text(top, 480, 88, 260, 36, '', 28, 'F4E9D2', '中')
    v.doom = Style.text(top, 480, 58, 300, 24, '', 16, 'FFC362', '中')
    v.phase = Style.text(top, 890, 88, 110, 30, '', 20, Style.GOOD, '右')
    v.heat_label = Style.text(top, 730, 88, 150, 26, '', 16, 'D9C7A8')
    v.heat = Style.bar(top, 800, 60, 290, 8, 'E3A94A')
    Style.rect(top, 480, 16, 760, 30, PLATE, 72)
    v.goal = Style.text(top, 480, 16, 744, 28, '', 16, '8CE9D0', '中')
end

local function build_self(v, canvas, scale)
    local box = Style.box(canvas, 230 * scale, 96 * scale, 440, 172)
    Style.fit(box, scale)
    v.self = box
    Style.rect(box, 220, 68, 440, 128, PLATE, 80)
    Style.rect(box, 56, 68, 92, 108, '95704A')
    v.portrait = Style.rect(box, 56, 68, 88, 104, '26211D')
    v.name = Style.text(box, 272, 114, 324, 24, '', 16, 'FFE2AD')
    v.hp = Style.bar(box, 262, 84, 304, 20, '5FC07F')
    v.hp_text = Style.text(box, 262, 84, 296, 22, '', 15, 'FFFFFF', '中')
    v.armor = Style.bar(box, 262, 54, 304, 12, '5C9BD6')
    v.armor_text = Style.text(box, 262, 34, 304, 20, '', 14, 'BFD3E6')
    v.bag = Style.text(box, 262, 14, 304, 20, '', 14, 'D9C7A8')
    v.hazard = Style.text(box, 220, 152, 432, 26, '', 16, 'FF9F7A')
end

local function build_arms(v, canvas, w, scale)
    local box = Style.box(canvas, w - 250 * scale, 84 * scale, 480, 148)
    Style.fit(box, scale)
    v.arms = box
    Style.rect(box, 240, 68, 480, 128, PLATE, 80)
    v.gun = Style.icon(box, 62, 76, 100)
    v.gun_name = Style.text(box, 226, 112, 216, 26, '', 17, 'FFE2AD')
    v.mag = Style.text(box, 178, 72, 120, 48, '', 38, 'F4E9D2')
    v.reserve = Style.text(box, 252, 66, 100, 28, '', 18, 'BFB29C')
    v.fire = Style.text(box, 226, 32, 216, 22, '', 14, 'D9C7A8')
    v.quick = {}
    -- 副武器、投掷物、技能、工事
    for i, key in ipairs({ 'Q', 'V', 'C', 'G' }) do
        local x, y = 374 + (i - 1) % 2 * 68, 100 - (i - 1) // 2 * 62
        Style.rect(box, x, y, 60, 58, '26211D')
        v.quick[i] = { icon = Style.icon(box, x, y, 50), shade = Style.rect(box, x, y, 60, 58, '000000', 62), text = Style.text(box, x, y - 18, 56, 20, '', 14, 'FFE9A8', '右') }
        v.quick[i].shade:set_visible(false)
        Style.label(box, x - 21, y + 20, 16, 16, key, 13, 'FFFFFF', '中')
    end
end

local function build_squad(v, canvas, h, scale)
    v.mates = {}
    for i = 1, 3 do
        local box = Style.box(canvas, 146 * scale, h / 2 + (150 - (i - 1) * 62) * scale, 260, 56)
        Style.fit(box, scale)
        Style.rect(box, 130, 28, 260, 56, PLATE, 70)
        v.mates[i] = { box = box, face = Style.rect(box, 28, 28, 44, 48, '26211D'), name = Style.text(box, 158, 38, 200, 22, '', 15, Style.TEXT),
            hp = Style.bar(box, 152, 16, 188, 9, '5FC07F') }
        show(box, false)
    end
end

local function build_center(v, canvas, w, scale)
    local box = Style.box(canvas, w / 2, 250 * scale, 620, 92)
    Style.fit(box, scale)
    v.act_box = Style.box(box, 310, 70, 360, 40)
    Style.rect(v.act_box, 180, 20, 360, 40, PLATE, 80)
    v.act_bar = Style.bar(v.act_box, 180, 9, 340, 8, 'FFC24A')
    v.act_text = Style.text(v.act_box, 180, 26, 340, 22, '', 15, 'FFE9C2', '中')
    v.tip_box = Style.box(box, 310, 22, 560, 38)
    Style.rect(v.tip_box, 280, 19, 560, 38, PLATE, 80)
    Style.rect(v.tip_box, 3, 19, 6, 38, 'FFBE42')
    v.tip = Style.text(v.tip_box, 280, 19, 536, 32, '', 18, 'FFE9C2', '中')
    show(v.act_box, false)
    show(v.tip_box, false)

    local cards = Style.box(canvas, w / 2, 430 * scale, 860, 190)
    Style.fit(cards, scale)
    v.perk_box, v.perks = cards, {}
    Style.label(cards, 430, 174, 500, 28, '战术强化三选一    按 1 / 2 / 3 或点选', 18, Style.GOLD, '中')
    for i = 1, 3 do
        local btn = Style.button(cards, 144 + (i - 1) * 286, 78, 276, 150)
        Style.rect(btn, 138, 75, 264, 138, '1A1715', 88)
        v.perks[i] = { btn = btn, edge = Style.rect(btn, 138, 142, 264, 5, 'D6DCE5'), name = Style.text(btn, 150, 118, 220, 28, '', 19, 'FFE2AD'), desc = Style.text(btn, 138, 52, 240, 88, '', 15, Style.TEXT, '左', '上') }
        Style.label(btn, 24, 118, 26, 28, tostring(i), 22, 'FFC24A', '中')
        v.nodes['perk_' .. i] = btn
    end
    show(cards, false)
    local actions = {
        { 'Q', '切枪' }, { 'R', '换弹' }, { 'C', '技能' }, { 'F', '交互' },
        { 'G', '工事' }, { 'X', '撤离' }, { 'TAB', '背包' }, { 'M', '地图' },
    }
    local bar = Style.box(canvas, w / 2, 26 * scale, 740, 40)
    Style.fit(bar, scale)
    v.action_bar, v.action_keys = bar, actions
    for i, act in ipairs(actions) do
        local bx = 46 + (i - 1) * 92
        local btn = Style.text_button(bar, bx, 20, 86, 34, act[1] .. ' ' .. act[2], 14, 'steel')
        v.nodes['act_' .. act[1]] = btn.btn
    end
end

local function build_results(v, canvas, w, h, scale)
    local box = Style.box(canvas, w / 2, h / 2, 1180, 720)
    Style.fit(box, scale)
    v.box = box
    local cover = Style.rect(box, 590, 360, 1192, 732, '100F0E')
    if cover.set_intercepts_operations then cover:set_intercepts_operations(true) end
    Style.frame(box, 590, 360, 1180, 720)
    v.title = Style.text(box, 210, 672, 340, 56, '', 38, Style.GOLD)
    v.sub = Style.text(box, 770, 672, 760, 34, '', 19, Style.TEXT, '右')
    Style.rect(box, 590, 632, 1130, 2, '644F39')
    Style.label(box, 200, 606, 340, 28, '本局战绩', 20, Style.GOLD)
    v.tally = {}
    for i, row in ipairs(TALLY_ROWS) do
        local x, y = 162 + (i - 1) % 2 * 290, 556 - (i - 1) // 2 * 58
        Style.rect(box, x, y, 278, 52, '26211D')
        Style.icon(box, x - 112, y, 40).set(row[3], row[2])
        Style.label(box, x - 18, y, 130, 26, row[2], 16, Style.DIM)
        v.tally[i] = Style.text(box, x + 92, y, 72, 30, '', 22, Style.TEXT, '右')
    end
    Style.label(box, 800, 606, 360, 28, State.uses_cash() and '带回营地' or '本局战绩', 20, Style.GOLD)
    v.gains = {}
    local rewards = State.uses_cash()
        and { { 'ui_cash', '营地资金' }, { 'ui_exp', '地图经验' }, { 'ui_bag', '实物入仓' }, { 'material_scrap', '建造材料' } }
        or { { 'ui_medal', '撤离积分' }, { 'ui_exp', '完成事件' }, { 'ui_skull', '击败头目' }, { 'ui_bag', '新增图鉴' } }
    for i, row in ipairs(rewards) do
        local y = 556 - (i - 1) * 58
        Style.rect(box, 878, y, 516, 52, '26211D')
        Style.icon(box, 650, y, 40).set(row[1], row[2])
        Style.label(box, 740, y, 120, 26, row[2], 16, Style.DIM)
        v.gains[i] = Style.text(box, 960, y, 330, 32, '', 20, Style.GOOD, '右')
    end
    v.level = Style.text(box, 310, 322, 560, 28, '', 18, 'FFDD91')
    v.level_bar = Style.bar(box, 590, 294, 1130, 14, 'E3A94A')
    v.level_note = Style.text(box, 880, 322, 550, 28, '', 16, Style.DIM, '右')
    v.squad = {}
    for i = 1, 4 do
        local x = 164 + (i - 1) * 284
        Style.rect(box, x, 226, 276, 74, '26211D')
        v.squad[i] = { name = Style.text(box, x, 244, 252, 26, '', 17, Style.TEXT), info = Style.text(box, x, 214, 252, 24, '', 15, Style.DIM) }
    end
    v.notes = Style.text(box, 590, 154, 1130, 28, '', 17, Style.GOLD, '中')
    v.status = Style.text(box, 590, 122, 1130, 26, '', 16, '8CE9D0', '中')
    local back = Style.text_button(box, 420, 62, 320, 66, '返回营地', 24, 'gold')
    back.label.node:set_text_color_hex(Style.INK, 100)
    local quit = Style.text_button(box, 760, 62, 320, 66, '结束本局并退出', 20)
    v.nodes.back, v.nodes.quit = back.btn, quit.btn
    show(box, false)
end

local function mount(p)
    local canvas, w, h = Style.canvas(p.player)
    if not canvas then
        return
    end
    local v = { nodes = {} }
    local scale = math.min(1, w / 1600, h / 900)
    build_top(v, canvas, w, h, scale)
    build_self(v, canvas, scale)
    build_arms(v, canvas, w, scale)
    build_squad(v, canvas, h, scale)
    build_center(v, canvas, w, scale)
    build_results(v, canvas, w, h, scale)
    local pid = p.player_id
    v.nodes.back:add_fast_event('左键-按下', function() UI.vote(State.get_player(pid)) end)
    v.nodes.quit:add_fast_event('左键-按下', function() UI.exit(State.get_player(pid)) end)
    for i = 1, 3 do
        v.nodes['perk_' .. i]:add_fast_event('左键-按下', function()
            local q = State.get_player(pid)
            if State.ready(q) then
                PerkSystem.choose(q, i)
                UI.fast(q)
            end
        end)
    end
    for _, act in ipairs(v.action_keys or {}) do
        local key = act[1]
        v.nodes['act_' .. key]:add_fast_event('左键-按下', function()
            local q = State.get_player(pid)
            if q then
                Hotkeys.trigger_action(q, key)
                UI.fast(q)
            end
        end)
    end
    views[pid] = v
end

-- ============================================================================
-- 刷新
-- ============================================================================

local function face(node, holder, char_id)
    if holder.face_id ~= char_id then
        holder.face_id = char_id
        local id = require(ROOT .. 'configs.ui_art').get(char_id)
        if id then Style.texture(node, id) end
    end
end

local function hp_of(p)
    local hp, max = p.hero:get_hp(), p.hero:get_attr('最大生命') or 0
    return hp, math.max(1, max, hp)
end

local function hp_hex(ratio)
    return ratio > 0.6 and '5FC07F' or ratio > 0.3 and 'E3A94A' or 'E0584A'
end

---血量、弹药、读条这些变得快的
function UI.fast(p)
    local v = views[p.player_id]
    if not v or State.ended or not p.hero then
        return
    end
    local fighting = p.alive and not p.extracted and p.hero:is_alive()
    show(v.self, fighting)
    show(v.arms, fighting)
    show(v.action_bar, fighting)
    if not fighting then
        show(v.act_box, false)
        show(v.tip_box, false)
        show(v.perk_box, false)
        return
    end
    local now = y3.game.current_game_run_time()
    local hp, max = hp_of(p)
    v.hp.set(hp / max, p.downed and 'E0584A' or hp_hex(hp / max))
    v.hp_text.set(p.downed and string.format('倒地  %d 秒内等待救援', math.max(0, math.ceil(p.downed_left or 0))) or string.format('%d / %d', math.ceil(hp), math.floor(max)))
    local worn = p.armor and p.armor.max_durability or 0
    v.armor.set(worn > 0 and p.armor.durability / worn or 0)

    local w = p.weapons[p.active_slot]
    local cfg = w and Weapons.get(w.weapon_id)
    if cfg then
        local unique = RogueGear.unique(w.unique_id)
        local name, rarity = unique and unique.name or cfg.cn_name, unique and unique.rarity or cfg.rarity
        v.gun.set('weapon_' .. w.weapon_id, name, rarity)
        v.gun_name.set(Style.wrap(name, 216, 17, 1), Style.rarity_hex(rarity))
        v.mag.set(p.reloading and '换弹' or tostring(w.mag), not p.reloading and w.mag <= cfg.mag_size * 0.25 and 'FF8A7A' or 'F4E9D2')
        v.reserve.set('/ ' .. (w.unlimited and '不限' or p.ammo[cfg.ammo_type] or 0))
        v.fire.set((p.hold_fire and '已停火  Z 恢复' or '自由开火') .. (p.sneaking and '    潜行中' or ''), p.hold_fire and 'FFC362' or 'D9C7A8')
    end

    -- 读条：总时长在读条开始时记下
    if p.channel and p.busy_until > now then
        if v.token ~= p.channel then
            v.token, v.act_from = p.channel, now
        end
        v.act_text.set(string.format('%s  %.1f 秒', ACTIONS[p.busy_action] or '处理中', p.busy_until - now))
        v.act_bar.set((now - v.act_from) / math.max(0.1, p.busy_until - v.act_from))
        show(v.act_box, true)
    else
        show(v.act_box, false)
    end

    local perks = p.pending_perks
    show(v.perk_box, perks ~= nil)
    if perks and v.perk_set ~= perks then
        v.perk_set = perks
        for i, card in ipairs(v.perks) do
            local perk = perks[i] and ModesAndPerks.PERKS[perks[i]]
            show(card.btn, perk ~= nil)
            if perk then
                card.edge:set_image_color_hex(Style.rarity_hex(perk.rarity), 100)
                card.name.set(perk.name)
                card.desc.set(Style.wrap(p.rogue and perk.rogue_desc or perk.desc, 240, 15, 4))
            end
        end
    end
end

local function route(p)
    if p.downed then return '队友靠近按 F 可以救起你' end
    if State.game_mode_id == 'endless_hold' then
        return '每 5 波清场后输入 -extract_now 撤离'
    end
    local here = p.hero:get_point()
    local best, name, dest
    for _, id in ipairs(State.current_map_cfg.extraction_ids) do
        local e = Zones.EXTRACTION_POINTS[id]
        local at = City.landmark_point(e.point_key)
        local dist = here:get_distance_with(at)
        if not best or dist < best then
            best, name, dest = dist, e.name, at
        end
    end
    if not best then
        return ''
    end
    local short = name:gsub('^.- · ', ''):gsub('（.-）', '')
    if best <= Balance.INTERACTION.extract_call_radius then
        return 'X 在' .. short .. '呼叫撤离'
    end
    return '最近的撤离点  ' .. short .. '  ' .. City.bearing(here:get_x(), here:get_y(), dest:get_x(), dest:get_y())
end

local function refresh_quick(p, v)
    local now = y3.game.current_game_run_time()
    local other = p.weapons[3 - p.active_slot]
    local forts, first = 0, nil
    for _, item in ipairs(p.bag) do
        if item.kind == 'fort' and item.owner_pid == p.player_id then
            forts, first = forts + 1, first or item
        end
    end
    local throw = p.selected_throwable or 'frag_grenade'
    local count = p.throwables[throw] or 0
    local skill = MetaUnlocks.get_character(p.class_id or 'assault').skill
    local wait = math.max(0, math.ceil((p.skill_ready_at or 0) - now))
    local rows = {
        { other and ItemInfo.of({ kind = 'weapon', id = other.weapon_id, slot = other }), other and tostring(other.mag) or '', other == nil },
        { Gear.get_throwable(throw) and ItemInfo.of({ kind = 'throwable', id = throw }), '×' .. count, count == 0 },
        { { icon = 'skill_' .. skill.id, name = skill.name, rarity = 'rare' }, wait > 0 and wait .. 's' or '', wait > 0 },
        { first and ItemInfo.of(first), forts > 0 and '×' .. forts or '', forts == 0 },
    }
    for i, slot in ipairs(v.quick) do
        local info, text, dark = rows[i][1], rows[i][2], rows[i][3]
        if info then slot.icon.set(info.icon, info.name, info.rarity) else slot.icon.hide() end
        slot.text.set(text)
        show(slot.shade, dark)
    end
end

local function refresh_squad(p, v)
    local row = 0
    for id, mate in y3.util.sortPairs(State.players) do
        if id ~= p.player_id and not mate.left and row < #v.mates then
            row = row + 1
            local slot = v.mates[row]
            show(slot.box, true)
            face(slot.face, slot, mate.class_id or 'assault')
            local fighting = mate.alive and not mate.extracted and mate.hero and mate.hero:is_alive()
            local state = mate.offline and '掉线' or mate.extracted and '已撤离' or not fighting and '阵亡' or mate.downed and '倒地求救' or nil
            slot.name.set('P' .. id .. '  ' .. (state or MetaUnlocks.get_character(mate.class_id or 'assault').name:match('· (.+)$')),
                state and (mate.extracted and Style.GOOD or Style.BAD) or Style.TEXT)
            local hp, max = 0, 1
            if fighting then hp, max = hp_of(mate) end
            slot.hp.set(hp / max, mate.downed and 'E0584A' or hp_hex(hp / max))
        end
    end
    for i = row + 1, #v.mates do
        show(v.mates[i].box, false)
    end
end

---每秒一次，由 hud_bridge 调用；fields 是它刚算好的各项文字
function UI.refresh(p, fields)
    local v = views[p.player_id]
    if not v or State.ended then
        return
    end
    local function get(k) return fields[IDs.ui[k]] or '' end
    local phase = ({ day = '白天', dusk = '黄昏', night = '深夜暴走', failed = '城陷' })[State.phase] or '白天'
    v.city.set((State.current_map_cfg.name:gsub('^图%d+ · ', '')) .. '    击杀 ' .. (p.kills or 0))
    v.clock.set(Hud.format_time(State.elapsed_sec))
    local left = math.max(0, State.deadline() - State.elapsed_sec)
    v.doom.set(State.game_mode_id == 'endless_hold' and phase or phase .. '    城陷 ' .. Hud.format_time(left), left < 180 and Style.BAD or Style.WARN)
    v.mech.set(get('txt_map_mechanic'))
    local heat = math.floor(State.street_heat or 0)
    v.heat_label.set('警戒度 ' .. heat .. '%')
    v.heat.set(heat / 100, heat >= 70 and 'E0584A' or heat >= 40 and 'E3A94A' or '8EE0B4')
    local director = State.director_phase
    v.phase.set(HordeDirector.PHASE_NAMES[director] or '', PHASE_HEX[director])
    refresh_squad(p, v)

    if p.extracted or not p.alive or not p.hero:is_alive() then
        v.goal.set(p.extracted and '已撤离，等待队友行动结束' or '已阵亡，等待队友行动结束')
        UI.fast(p)
        return
    end
    local goal = route(p)
    if State.extraction.active then
        goal = get('txt_extract_info')
        if State.extraction.center_point then
            local here, dest = p.hero:get_point(), State.extraction.center_point
            goal = goal .. '    ' .. City.bearing(here:get_x(), here:get_y(), dest:get_x(), dest:get_y())
        end
    end
    v.goal.set(goal)
    v.name.set(MetaUnlocks.get_character(p.class_id or 'assault').name .. '    P' .. p.player_id)
    face(v.portrait, v, p.class_id or 'assault')
    v.armor_text.set(get('txt_armor_info'))
    if p.rogue then
        v.bag.set(string.format('背包 %d/%d    饰品 %d/%d', #p.bag, p.bag_limit, #p.rogue.accessories, p.rogue.capacity))
    else
        v.bag.set(string.format('背包 %d/%d    赏金 %s', #p.bag, p.bag_limit or 8, Style.money(p.cash_earned or 0)))
    end
    v.hazard.set(get('txt_hazard'))
    refresh_quick(p, v)
    local tip = UI.prompt and UI.prompt(p)
    show(v.tip_box, tip ~= nil)
    if tip then v.tip.set(Style.wrap(tip, 536, 18, 1)) end
    UI.fast(p)
    RaidBag.refresh(p)
    TacMap.refresh(p)
end

function UI.start()
    for _, p in y3.util.sortPairs(State.players) do
        if not p.left then
            local ok, err = pcall(mount, p)
            if not ok then log.warn('战斗界面初始化失败：' .. tostring(err)) end
        end
    end
    y3.ltimer.loop(FAST, function(timer)
        if State.ended then
            timer:remove()
            return
        end
        for _, p in y3.util.sortPairs(State.players) do
            if not p.left and not p.offline then UI.fast(p) end
        end
    end)
    y3.ltimer.loop(1, function(timer)
        if State.ended then
            timer:remove()
            return
        end
        TacMap.discover()
    end)
end

-- ============================================================================
-- 结算
-- ============================================================================

local function level_span(exp)
    local floor, goal = 0, nil
    for _, lv in ipairs({ 1, 2, 3, 5, 8, 12 }) do
        local need = ModesAndPerks.MAP_LEVEL_REWARDS[lv].exp_req
        if exp >= need then
            floor = need
        elseif not goal then
            goal = need
        end
    end
    return floor, goal
end

---全队行动结束后，每次有人确认都会重画
function UI.results(ready, total)
    for _, p in y3.util.sortPairs(State.players) do
        local v = views[p.player_id]
        if v and not p.left then
            RaidBag.close(p)
            TacMap.close(p)
            for _, node in ipairs({ v.top, v.self, v.arms, v.act_box, v.tip_box, v.perk_box, v.action_bar, v.mates[1].box, v.mates[2].box, v.mates[3].box }) do
                show(node, false)
            end
            local r, prof = p.result or {}, p.profile
            v.title.set(p.extracted and '撤离成功' or '行动失败', p.extracted and Style.GOLD or Style.BAD)
            v.sub.set(string.format('%s   /   %s   /   用时 %s', (State.current_map_cfg.name:gsub('^图%d+ · ', '')), (State.game_mode_cfg.name:gsub(' · .*', '')), Hud.format_time(r.seconds or State.elapsed_sec)))
            local tally = r.tally or p.tally or {}
            for i, row in ipairs(TALLY_ROWS) do
                v.tally[i].set(tostring(tally[row[1]] or row[1] == 'kills' and p.kills or 0))
            end
            if r.rogue then
                v.gains[1].set(r.balance and ('+' .. r.points .. '    余额 ' .. r.balance) or '0')
                v.gains[2].set(tostring(r.events))
                v.gains[3].set(tostring(r.bosses))
                v.gains[4].set(tostring(r.discoveries))
                local names = {}
                for _, cfg in ipairs(r.unlocks) do names[#names+1] = cfg.name end
                v.level.set(#names > 0 and table.concat(names, '、') or '本局未解锁新成就')
                v.level_bar.show(false)
                v.level_note.set('输入 -codex 查看图鉴与成就')
            else
                v.gains[1].set('+' .. Style.money(math.max(0, r.cash or 0)) .. '    余额 ' .. Style.money(prof.cash))
                v.gains[2].set('+' .. (r.exp or 0))
                v.gains[3].set((r.items or 0) .. ' 件')
                local mats = {}
                for i, n in ipairs(p.extracted and p.salvage or {}) do
                    if n > 0 then mats[#mats + 1] = ExpeditionCfg.materials[i] .. ' ×' .. n end
                end
                v.gains[4].set(#mats > 0 and table.concat(mats, '  ') or '无')
                local exp = prof.map_exp or 0
                local level, title = ModesAndPerks.calc_map_level(exp)
                local floor, goal = level_span(exp)
                local before = ModesAndPerks.calc_map_level(r.old_exp or exp)
                v.level.set(string.format('Lv.%d  %s%s', level, title, level > before and '    升级了！' or ''))
                v.level_bar.set(goal and (exp - floor) / (goal - floor) or 1)
                v.level_note.set(goal and '下一级还差 ' .. goal - exp .. ' 经验' or '已满级')
            end
            local row = 0
            for id, mate in y3.util.sortPairs(State.players) do
                row = row + 1
                local slot = v.squad[row]
                if slot then
                    slot.name.set('P' .. id .. '  ' .. MetaUnlocks.get_character(mate.class_id or 'assault').name)
                    slot.info.set(string.format('%s    击杀 %d    %s', mate.extracted and '已撤离' or mate.left and '已离队' or '未撤出', mate.kills or 0, r.rogue and ('事件 ' .. (mate.result and mate.result.events or 0)) or Style.money(mate.result and math.max(0, mate.result.cash) or 0)),
                        mate.extracted and Style.GOOD or Style.BAD)
                end
            end
            local record = State.game_mode_id == 'endless_hold' and '无尽最高 ' .. (prof.best_endless_wave or 0) .. ' 波'
                or '本图累计撤离 ' .. ((prof.map_extracts or {})[tostring(State.current_map_id)] or 0) .. ' 次'
            v.notes.set(record .. ((r.claimable or 0) > 0 and '    有 ' .. r.claimable .. ' 项任务奖励，回营地领取' or ''))
            v.status.set(string.format('%s    %s    返回营地 %d/%d', r.rogue and not p.extracted and '本局无保底' or r.saved and '档案已写入' or '保存未确认，请检查存档设置',
                p.return_ready and '已确认，等待队友' or '全员确认后重开', ready, total))
            show(v.box, true)
        end
    end
end

---@return table? 界面状态，离线预览和测试用
function UI.view(pid)
    return views[pid]
end

return UI
