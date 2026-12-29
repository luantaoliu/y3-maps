--[[
    营地大厅：出征、干员、天赋、仓库、基地、军需、任务、商城
    ================================================================
    - 画布和控件全部由脚本创建，编辑器里不用摆任何东西。
    - 除「出征」外的七页共用一套「左分类 + 中间格子 + 右详情」，内容见 scripts/ui/camp_pages.lua。
    - 点格子只是查看，花钱或出售要再点详情里的按钮；大额操作要点两次。
    - 所有按钮都调用与聊天指令相同的业务函数。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local RogueGear = require(ROOT .. 'configs.rogue_gear')
local Growth = require(ROOT .. 'scripts.meta.rogue_growth')
local GrowthRules = require(ROOT .. 'configs.rogue_growth')
local GrowthPage = require(ROOT .. 'scripts.ui.rogue_camp')
local EditorIDs     = require(ROOT .. 'configs.resolved_ids')
local MapsRoster    = require(ROOT .. 'configs.maps_roster')
local ModesAndPerks = require(ROOT .. 'configs.modes_and_perks')
local MetaUnlocks   = require(ROOT .. 'configs.meta_unlocks')
local State         = require(ROOT .. 'scripts.core.state')
local Seeds         = require(ROOT .. 'scripts.core.seeds')
local Missions      = require(ROOT .. 'scripts.meta.missions')
local HudBridge     = require(ROOT .. 'scripts.ui.hud_bridge')
local Style         = require(ROOT .. 'scripts.ui.camp_style')
local ItemInfo      = require(ROOT .. 'scripts.ui.item_info')
local PAGES         = require(ROOT .. 'scripts.ui.camp_pages')
local Art           = require(ROOT .. 'configs.ui_art')

local LobbyUI = {}

LobbyUI.on_toggle_ready = nil
LobbyUI.on_select_map   = nil
LobbyUI.on_select_mode  = nil

local ZONE_ART = { 'zone1', 'zone2', 'zone3' }  -- 三个战区的大图
local TABS = { 'deploy', 'chars', 'tasks', 'mall' }
local TAB_LABELS = { deploy = '出征', chars = '成长', tasks = '任务', mall = '商城' }
local MODES = { 'standard', 'blitz' }
local MODE_LABELS = { standard = '标准搜打撤', blitz = '快速撤离' }
local TONES = { good = Style.GOOD, warn = Style.WARN, dim = Style.DIM, gold = 'FFD36B', bad = Style.BAD }
-- 与 configs/city_skeletons.lua 的编号对应
local BLOCK_NAMES = { lilong = '里弄老街', harbor = '海港坡城', arcade = '骑楼老城', hillside = '山城梯坎', terrace = '洋楼街区',
    baroque = '老道外大院', avenue = '放射大道', hutong = '胡同' }

local COLS, ROWS = 4, 3
local PER_PAGE = COLS * ROWS
local MAX_GROUPS, MAX_TOOLS, MAX_STATS, KIT_SLOTS = 5, 3, 5, 12
local CONFIRM_SEC, TOAST_SEC = 4, 6

---@type table<integer, table> 玩家编号 → 界面状态
local screens = {}

local function city_name(cfg)
    return (cfg.name:gsub('^图%d+ · ', ''))
end

-- ============================================================================
-- 搭建
-- ============================================================================

---按钮：登记到 nodes[key]，事件统一在 bind 里挂
local function text_button(view, parent, key, x, y, w, h, text, size, texture)
    local item = Style.text_button(parent, x, y, w, h, text, size, texture)
    view.nodes[key] = item.btn
    return item
end

local function build_top(view, root)
    Style.art(root, 810, 892, 1620, 94, Art.get('steel'))
    Style.label(root, 124, 902, 210, 44, '死城撤离', 33, 'FFDC92')
    Style.label(root, 124, 870, 210, 22, 'D E A D Z O N E', 14, 'D2B792')
    view.tabs = {}
    for i, tab in ipairs(TABS) do
        local item = text_button(view, root, 'tab_' .. tab, 293 + (i - 1) * 134, 892, 131, 78, '', 22, 'bronze')
        Style.icon(item.btn, 31, 39, 40).set('ui_tab_' .. tab)
        item.label.node:set_ui_size(78, 40)
        item.label.node:set_pos(86, 39)
        item.label.set(TAB_LABELS[tab])
        item.badge = Style.text(item.btn, 116, 62, 26, 22, '', 16, 'FF8A7A', '中')
        view.tabs[tab] = item
    end
    view.level = Style.text(root, 1482, 915, 250, 26, '', 18, 'FFDD91')
    view.exp = Style.bar(root, 1482, 895, 250, 8, 'E3A94A')
    Style.icon(root, 1371, 871, 28).set('ui_cash')
    view.cash = Style.text(root, 1502, 871, 220, 28, '', 21, 'F4E9D2')
end

local function build_left(view, root)
    Style.frame(root, 148, 740, 288, 116)
    view.team = Style.text(root, 151, 766, 256, 28, '', 18, 'FFE1A7')
    view.wait = Style.text(root, 151, 737, 256, 28, '', 16, 'FFC362')
    view.seed = Style.text(root, 151, 709, 256, 24, '', 14, Style.DIM)
    view.groups, view.tools = {}, {}
    for i = 1, MAX_GROUPS do
        view.groups[i] = text_button(view, root, 'group_' .. i, 148, 646 - (i - 1) * 58, 284, 52, '', 19)
    end
    for i = 1, MAX_TOOLS do
        view.tools[i] = text_button(view, root, 'tool_' .. i, 148, 316 - (i - 1) * 50, 284, 44, '', 17, 'bronze')
    end
end

local function build_operator(view, root)
    Style.frame(root, 1488, 488, 258, 624)
    Style.art(root, 1488, 755, 244, 72, Art.get('bronze'))
    Style.label(root, 1488, 755, 224, 42, '出战干员', 22, 'FFDB92', '中')
    Style.rect(root, 1488, 582, 162, 244, '987247')
    view.portrait = Style.art(root, 1488, 582, 156, 238, Art.get('assault'))
    view.operator = Style.text(root, 1488, 433, 235, 30, '', 19, 'FFE2AD', '中')
    view.skill_icon = Style.icon(root, 1400, 392, 42)
    view.skill = Style.text(root, 1510, 392, 164, 44, '', 15, '8EDCCB')
    Style.rect(root, 1488, 360, 208, 2, '644F39')
    view.record = {}
    for i = 1, 5 do
        local y = 334 - (i - 1) * 32
        view.record[i] = { name = Style.text(root, 1434, y, 100, 26, '', 16, Style.DIM), value = Style.text(root, 1532, y, 120, 26, '', 17, 'F4E9D2', '右') }
    end
end

local function build_deploy(view, page)
    view.maps = {}
    for id, cfg in ipairs(MapsRoster.LIST) do
        local btn = page:create_child('按钮')
        btn:set_ui_size(326, 158)
        btn:set_pos(164, 431 - (id - 1) * 175)
        local card = { border = Style.rect(btn, 163, 79, 326, 158, '635448') }
        Style.art(btn, 163, 105, 318, 98, Art.get(ZONE_ART[id]))
        Style.rect(btn, 163, 40, 318, 72, '211C19')
        Style.label(btn, 114, 57, 192, 32, city_name(cfg), 23, 'FFE5A7')
        card.status = Style.text(btn, 251, 57, 118, 30, '', 16, 'FFF2D2', '右')
        card.detail = Style.text(btn, 164, 24, 292, 26, '', 15, 'E3D3BD')
        card.lock = Style.icon(btn, 163, 108, 54)
        view.maps[id] = card
        view.nodes['map_' .. id] = btn
    end
    view.mission = Style.text(page, 646, 487, 560, 34, '', 26, 'FFCA6F')
    view.brief = Style.text(page, 646, 456, 560, 26, '', 16, 'F2E8D5')
    view.chips = {}
    for i, icon in ipairs({ 'ui_clock', 'ui_extract', 'ui_warning', 'ui_cash' }) do
        local x = 372 + (i - 1) * 142
        Style.rect(page, x + 59, 416, 136, 40, '26211D')
        Style.icon(page, x + 10, 416, 30).set(icon)
        view.chips[i] = Style.text(page, x + 78, 416, 98, 36, '', 14, 'F2E8D5')
    end
    Style.label(page, 646, 376, 560, 24, '可能出现的街区    每局抽一种，再裁切旋转', 15, 'DFBD86')
    view.blocks = {}
    for i = 1, 4 do
        local x = 420 + (i - 1) * 142
        view.blocks[i] = { icon = Style.icon(page, x, 306, 104), name = Style.text(page, x, 242, 130, 22, '', 15, 'E3D3BD', '中') }
    end
    view.modes = {}
    for i, mode in ipairs(MODES) do
        local item = text_button(view, page, 'mode_' .. mode, 460 + (i - 1) * 189, 192, 184, 58, '', 18)
        item.label.node:set_pos(92, 38)
        item.label.node:set_ui_size(176, 26)
        item.label.set(MODE_LABELS[mode])
        item.hint = Style.text(item.btn, 92, 16, 176, 20, '', 13, 'F5EEDF', '中')
        view.modes[mode] = item
    end
    view.kit_note = Style.text(page, 646, 142, 560, 24, '', 15, 'DFBD86')
    view.kit = {}
    for i = 1, KIT_SLOTS do
        local x = 390 + (i - 1) * 47
        Style.rect(page, x, 104, 45, 45, '26211D')
        view.kit[i] = { icon = Style.icon(page, x, 104, 42), count = Style.text(page, x + 4, 88, 36, 18, '', 13, 'FFE9A8', '右') }
    end
    view.advice = Style.text(page, 646, 44, 560, 56, '', 15, Style.GOOD, '左', '上')
end

local function build_grid(view, page)
    view.cells = {}
    for i = 1, PER_PAGE do
        local x = 74 + (i - 1) % COLS * 150
        local y = 434 - (i - 1) // COLS * 152
        local glow = Style.rect(page, x, y, 146, 148, 'FFBE42')
        local btn = page:create_child('按钮')
        btn:set_ui_size(140, 142)
        btn:set_pos(x, y)
        Style.art(btn, 70, 71, 141, 143, Art.get('steel'))
        Style.rect(btn, 70, 26, 136, 48, '1A1715', 82)
        view.cells[i] = {
            btn = btn, glow = glow, icon = Style.icon(btn, 70, 94, 80), edge = Style.rect(btn, 70, 3, 136, 4, 'D6DCE5'),
            name = Style.text(btn, 70, 38, 134, 22, '', 15, Style.TEXT, '中'), tag = Style.text(btn, 70, 18, 134, 20, '', 14, Style.DIM, '中'),
            bar = Style.bar(btn, 70, 53, 120, 5, '8EE0B4'), mark = Style.icon(btn, 122, 124, 26),
        }
        view.nodes['cell_' .. i] = btn
    end
    view.empty = Style.text(page, 300, 300, 560, 120, '', 19, Style.DIM, '中')
    view.prev = text_button(view, page, 'prev', 214, 27, 100, 36, '上一页', 16)
    view.next = text_button(view, page, 'next', 386, 27, 100, 36, '下一页', 16)
    view.page_no = Style.text(page, 300, 27, 70, 30, '', 16, Style.DIM, '中')

    local panel = Style.box(page, 775, 255, 326, 506)
    view.panel = panel
    Style.rect(panel, 163, 253, 326, 506, '26211D')
    view.d_edge = Style.rect(panel, 163, 504, 326, 4, 'D6DCE5')
    view.d_icon = Style.icon(panel, 62, 444, 104)
    view.d_title = Style.text(panel, 220, 466, 196, 54, '', 19, 'FFE2AD')
    view.d_sub = Style.text(panel, 220, 417, 196, 40, '', 14, Style.DIM)
    view.d_body = Style.text(panel, 163, 286, 302, 206, '', 15, Style.TEXT, '左', '上')
    view.d_stats = {}
    for i = 1, MAX_STATS do
        local y = 176 - (i - 1) * 20
        view.d_stats[i] = { name = Style.text(panel, 50, y, 76, 20, '', 14, Style.DIM), bar = Style.bar(panel, 157, y, 130, 8, 'E3A94A'),
            value = Style.text(panel, 272, y, 88, 20, '', 14, Style.TEXT, '右') }
    end
    view.acts = { text_button(view, panel, 'act_1', 163, 62, 302, 46, '', 18), text_button(view, panel, 'act_2', 163, 20, 302, 32, '', 15) }
end

local function build(player)
    local canvas, w, h = Style.canvas(player)
    if not canvas then
        return nil
    end
    local view = { nodes = {} }
    local cover = Style.rect(canvas, w / 2, h / 2, w + 8, h + 8, '091219')
    if cover.set_intercepts_operations then cover:set_intercepts_operations(true) end
    Style.texture(cover, Art.get('harbor'))
    local root = Style.box(cover, w / 2 + 4, h / 2 + 4, 1620, 940)
    Style.fit(root, math.min(1, w / 1660, h / 1000))
    view.cover = cover
    build_top(view, root)
    build_left(view, root)
    Style.frame(root, 840, 488, 998, 624)
    Style.art(root, 840, 755, 980, 72, Art.get('bronze'))
    view.section = Style.text(root, 561, 755, 360, 52, '', 27, 'FFDB92')
    view.note = Style.text(root, 1050, 755, 490, 40, '', 18, 'F4E9D2', '右')
    build_operator(view, root)
    view.deploy = Style.box(root, 840, 462, 940, 510)
    build_deploy(view, view.deploy)
    view.grid = Style.box(root, 840, 462, 940, 510)
    build_grid(view, view.grid)
    view.ready = text_button(view, root, 'ready', 840, 86, 340, 92, '准备出发', 31, 'bronze')
    view.toast_back = Style.rect(root, 330, 86, 652, 88, '0E1114', 78)
    view.toast = Style.text(root, 330, 86, 620, 84, '', 17, 'FFE1A7')
    Style.rect(root, 1320, 86, 600, 44, '0E1114', 78)
    view.kit_hint = Style.text(root, 1320, 86, 570, 40, '', 16, 'E8D8BC', '中')
    view.toast_back:set_visible(false)
    return view
end

-- ============================================================================
-- 刷新
-- ============================================================================

local function show(node, on)
    node:set_visible(on)
end

local function current_page(screen)
    if not State.uses_cash() and (screen.tab=='chars' or screen.tab=='talents') then return GrowthPage end
    return PAGES[screen.tab]
end

local function current_group(screen)
    local groups = current_page(screen).groups
    return (groups[screen.group[screen.tab] or 1] or groups[1]).id
end

local function refresh_frame(p, screen, view)
    local prof = p.profile
    local level, title = ModesAndPerks.calc_map_level(prof.map_exp)
    local floor, goal = 0, nil
    for _, lv in ipairs({ 1, 2, 3, 5, 8, 12 }) do
        local need = ModesAndPerks.MAP_LEVEL_REWARDS[lv].exp_req
        if prof.map_exp >= need then
            floor = need
        elseif not goal then
            goal = need
        end
    end
    view.level.set(string.format('Lv.%d  %s   %s', level, title, goal and prof.map_exp .. '/' .. goal or '满级'))
    view.exp.set(goal and (prof.map_exp - floor) / (goal - floor) or 1)
    view.cash.set(State.uses_cash() and Style.money(prof.cash) or GrowthPage.note(p))
    view.tabs.chars.label.set(State.uses_cash() and TAB_LABELS.chars or '成长')

    local ready, total, waiting = 0, 0, {}
    for id, member in y3.util.sortPairs(State.players) do
        if not member.left then
            if not member.offline then total = total + 1 end
            if State.lobby_ready[id] then
                ready = ready + 1
            else
                waiting[#waiting + 1] = 'P' .. id .. (member.offline and '掉线' or '')
            end
        end
    end
    view.team.set(string.format('小队准备  %d / %d    队长 P%d', ready, total, State.leader or 1))
    view.wait.set(#waiting > 0 and '等待  ' .. table.concat(waiting, '  ') or '全员就绪')
    view.seed.set(Seeds.requested and 'SEED ' .. Seeds.requested .. (Seeds.locked and '（物资锁定）' or '') or '城市随机生成，-seed 可重现')
    local is_ready = State.lobby_ready[p.player_id] == true
    view.ready.label.set(is_ready and '取消准备' or '准备出发')
    view.ready.tint(not is_ready)

    local claimable = Missions.claimable(prof)
    for _, tab in ipairs(TABS) do
        view.tabs[tab].tint(tab == screen.tab)
        view.tabs[tab].badge.set(tab == 'tasks' and claimable > 0 and tostring(claimable) or '')
    end

    local c = MetaUnlocks.get_character(prof.selected_char)
    if screen.portrait ~= c.id then
        screen.portrait = c.id
        Style.texture(view.portrait, Art.get(c.id))
    end
    view.operator.set(c.name)
    view.skill_icon.set('skill_' .. c.skill.id, c.skill.name, c.rarity)
    view.skill.set(c.skill.name .. '\n[C]  冷却 ' .. c.skill.cooldown .. ' 秒')
    local played = math.max(1, prof.raids_played)
    for i, row in ipairs({ { '成功撤离', prof.raids_won .. ' / ' .. prof.raids_played }, { '撤离率', prof.raids_won * 100 // played .. '%' },
        { '累计击杀', tostring(prof.total_kills) }, { '单局最高', Style.money(prof.best_single_loot or 0) }, { '无尽最高波', tostring(prof.best_endless_wave or 0) } }) do
        view.record[i].name.set(row[1])
        view.record[i].value.set(row[2])
    end
end

local MECHANIC = { '无特殊机关', '先合上配电箱', '夺取电源密钥' }

local function refresh_deploy(p, view)
    local prof, cfg = p.profile, MapsRoster.get(State.current_map_id)
    local is_leader = p.player_id == State.leader
    for id, card_cfg in ipairs(MapsRoster.LIST) do
        local card = view.maps[id]
        local selected, unlocked = State.current_map_id == id, MapsRoster.is_unlocked(prof, id)
        local detail = string.format('%s   /   成功撤离 %d 次', card_cfg.difficulty.name, prof.map_extracts[tostring(id)] or 0)
        if not unlocked then
            local rule = card_cfg.unlock_rule
            detail = string.format('图%d 撤离 %d/%d', rule.prev_map_id, prof.map_extracts[tostring(rule.prev_map_id)] or 0, rule.min_extracts)
                .. (rule.min_cash > 0 and '   或资金 ' .. Style.money(rule.min_cash) or '')
        end
        card.status.set(selected and '已选中' or unlocked and '可进入' or '未解锁', selected and 'FFCC74' or unlocked and '81E0C5' or 'BFCCD3')
        card.detail.set(detail)
        card.border:set_image_color_hex(selected and 'FFBE42' or '635448', 100)
        if unlocked then card.lock.hide() else card.lock.set('ui_lock') end
        view.nodes['map_' .. id]:set_button_enable(is_leader)
    end
    local rules, diff = cfg.rules, cfg.difficulty
    view.mission.set(city_name(cfg) .. '    ' .. diff.name)
    view.brief.set(Style.wrap(cfg.subtitle, 560, 16, 1))
    local minutes = (ModesAndPerks.MODES[State.game_mode_id].override_end or rules.deadline_sec) // 60
    view.chips[1].set(State.game_mode_id == 'endless_hold' and '不限时' or minutes .. ' 分钟\n城陷')
    view.chips[2].set(#cfg.extraction_ids .. ' 个\n撤离点')
    view.chips[3].set(Style.wrap(MECHANIC[cfg.id], 98, 14))
    view.chips[4].set(prof.first_clears[tostring(cfg.id)] and '物资倍率\n×' .. string.format('%.2f', diff.loot_mult) or '首通奖励\n' .. Style.money(diff.first_clear_cash))
    if not State.uses_cash() then
        view.chips[3].set('开局可撤')
        view.chips[4].set('积分倍率\n×'..GrowthRules.difficulty[cfg.id])
    end
    for i, slot in ipairs(view.blocks) do
        local key = cfg.skeletons[i]
        if key then
            slot.icon.set('city_' .. key, BLOCK_NAMES[key], 'rare')
        else
            slot.icon.hide()
        end
        slot.name.set(key and BLOCK_NAMES[key] or '')
    end
    local hints = { standard = '搜物资，' .. rules.deadline_sec // 60 .. ' 分钟内撤离', blitz = '搜箱更快，15 分钟', endless_hold = '每 5 波可以撤离' }
    for _, mode in ipairs(MODES) do
        local item, selected = view.modes[mode], State.game_mode_id == mode
        item.tint(selected)
        item.hint.set(hints[mode], selected and Style.INK or 'F5EEDF')
        item.enable(is_leader)
    end

    -- 随身整备：同类合并计数
    local kit, by_key = {}, {}
    local function put(kind, id, n)
        local key = kind .. id
        if not by_key[key] then
            by_key[key] = { item = { kind = kind, id = id }, n = 0 }
            kit[#kit + 1] = by_key[key]
        end
        by_key[key].n = by_key[key].n + n
    end
    if not State.uses_cash() then
        local r=Growth.view(p)
        local gun=GrowthRules.starters[r.starter]
        local bag,extra=Growth.pack(p)
        put('weapon',gun.id,1)
        put('armor',GrowthRules.armor,1)
        for _,item in ipairs(GrowthRules.supplies) do put(item.kind,item.id,1) end
        view.kit_note.set(string.format('%s  ·  %s    背包 %d 格    饰品 %d 格',
            GrowthRules.roles[r.role].name,gun.name,bag,RogueGear.accessory_slots+extra))
    else
        for slot = 1, 2 do
            if p.weapons[slot] then put('weapon', p.weapons[slot].weapon_id, 1) end
        end
        if p.armor then put('armor', p.armor.id, 1) end
        for id, n in y3.util.sortPairs(p.throwables) do
            if n > 0 then put('throwable', id, n) end
        end
        for _, item in ipairs(p.bag) do put(item.kind, item.id, 1) end
        view.kit_note.set(string.format('随身整备    背包 %d/%d 格    安全箱 %d 格', #p.bag, p.bag_limit, p.safe_limit))
    end
    for i, slot in ipairs(view.kit) do
        local one = kit[i]
        if one then
            local info = ItemInfo.of(one.item)
            slot.icon.set(info.icon, info.name, info.rarity)
        else
            slot.icon.hide()
        end
        slot.count.set(one and one.n > 1 and '×' .. one.n or '')
    end

    -- 出发前值得提醒的事，最多两条
    if not State.uses_cash() then
        view.advice.set('成长页可兑换起始武器、训练角色和选择探索倾向。成功撤离后保留积分、图鉴与成就。')
        return
    end
    local tips, forts = {}, 0
    for _, item in ipairs(prof.stash_items) do forts = forts + (item.kind == 'fort' and 1 or 0) end
    if forts > 0 and #p.bag < p.bag_limit then tips[#tips + 1] = '仓库里还有 ' .. forts .. ' 件工事没带，仓库页可以一键带上。' end
    if Missions.claimable(prof) > 0 then tips[#tips + 1] = '有任务奖励可以领取。' end
    if not p.weapons[2] or p.weapons[2].loan then tips[#tips + 1] = '副武器是营地借的，撤离后不归你，去军需处看看。' end
    if #tips == 0 then tips[1] = '装备齐全，可以出发。' end
    view.advice.set(table.concat(tips, '\n', 1, math.min(2, #tips)))
end

local function refresh_detail(p, screen, view, entry)
    show(view.panel, entry ~= nil)
    screen.actions = {}
    if not entry then
        return
    end
    local d = entry.detail()
    view.d_edge:set_image_color_hex(Style.rarity_hex(d.rarity), 100)
    view.d_icon.set(d.icon, d.title, d.rarity)
    view.d_title.set(Style.wrap(d.title, 196, 19, 2))
    view.d_sub.set(Style.wrap(d.sub or '', 196, 14, 2), Style.rarity_hex(d.rarity))
    local body = {}
    if d.desc and d.desc ~= '' then body[1] = Style.wrap(d.desc, 300, 15) end
    for _, line in ipairs(d.lines or {}) do body[#body + 1] = Style.wrap(line, 300, 15) end
    view.d_body.set(table.concat(body, '\n'))
    for i, row in ipairs(view.d_stats) do
        local stat = d.stats and d.stats[i]
        row.name.set(stat and stat[1] or '')
        row.value.set(stat and stat[3] or '')
        row.bar.show(stat ~= nil)
        if stat then row.bar.set(stat[2]) end
    end
    for i, button in ipairs(view.acts) do
        local act = d.actions[i]
        show(button.btn, act ~= nil)
        if act then
            local key = screen.tab .. current_group(screen) .. tostring(entry.id) .. i
            local asked = act.confirm and screen.confirm == key and y3.game.current_game_run_time() < screen.confirm_until
            button.label.set(asked and '再点一次确认' or act.text)
            button.tint(i == 1 and act.enabled == true, i == 1 and 'steel' or 'bronze')
            button.enable(act.enabled == true)
            screen.actions[i] = { act = act, key = key }
        end
    end
end

local function refresh_grid(p, screen, view)
    local page, group = current_page(screen), current_group(screen)
    local entries = page.entries(p, group)
    local where = screen.tab .. '.' .. group
    local pages = math.max(1, math.ceil(#entries / PER_PAGE))
    local at = math.max(1, math.min(screen.page[where] or 1, pages))
    screen.page[where] = at
    screen.shown = {}
    local picked
    for _, e in ipairs(entries) do
        if e.id == screen.pick[where] then picked = e end
    end
    picked = picked or entries[(at - 1) * PER_PAGE + 1]
    for i, cell in ipairs(view.cells) do
        local e = entries[(at - 1) * PER_PAGE + i]
        show(cell.btn, e ~= nil)
        show(cell.glow, e ~= nil and e == picked)
        if e then
            screen.shown[i] = { where = where, id = e.id }
            cell.icon.set(e.icon, e.name, e.rarity)
            cell.name.set(Style.wrap(e.name, 134, 15, 1))
            cell.tag.set(Style.wrap(e.tag or '', 134, 14, 1), TONES[e.tone or 'dim'])
            cell.edge:set_image_color_hex(Style.rarity_hex(e.rarity), 100)
            cell.bar.show(e.progress ~= nil)
            if e.progress then cell.bar.set(e.progress, e.progress >= 1 and 'E3A94A' or '8EE0B4') end
            if e.mark then cell.mark.set('ui_' .. e.mark) else cell.mark.hide() end
        end
    end
    local empty = page.empty
    view.empty.set(#entries == 0 and (type(empty) == 'function' and empty(p, group) or empty or '这里还没有内容。') or '')
    show(view.prev.btn, pages > 1)
    show(view.next.btn, pages > 1)
    view.prev.enable(at > 1)
    view.next.enable(at < pages)
    view.page_no.set(pages > 1 and at .. ' / ' .. pages or '')
    refresh_detail(p, screen, view, picked)
end

---@param pdata table
function LobbyUI.refresh_player(pdata)
    local screen = pdata and screens[pdata.player_id]
    local view = screen and screen.view
    if not view or pdata.left or pdata.offline or State.started then
        return
    end
    refresh_frame(pdata, screen, view)
    local page = current_page(screen)
    show(view.deploy, page == nil)
    show(view.grid, page ~= nil)
    local tools = page and page.tools and page.tools(pdata, current_group(screen)) or {}
    screen.tools = tools
    for i, item in ipairs(view.groups) do
        local g = page and page.groups[i]
        show(item.btn, g ~= nil)
        if g then
            item.label.set(g.name)
            item.tint(g.id == current_group(screen))
        end
    end
    for i, item in ipairs(view.tools) do
        show(item.btn, tools[i] ~= nil)
        if tools[i] then item.label.set(tools[i].text) end
    end
    if page then
        view.section.set(page.title)
        view.note.set(page.note(pdata, current_group(screen)))
        view.kit_hint.set(page==GrowthPage and '选择装备或角色，消耗积分需再次确认' or '点格子查看详情，花钱的操作都在右侧按钮上')
        refresh_grid(pdata, screen, view)
    else
        view.section.set('出征选图')
        view.note.set(city_name(MapsRoster.get(State.current_map_id)) .. '   /   ' .. MODE_LABELS[State.game_mode_id])
        view.kit_hint.set(pdata.player_id == State.leader and '你是队长，选好城市和模式，全员准备后立即出发' or '城市和模式由队长选择，备好装备后点准备')
        refresh_deploy(pdata, view)
    end
end

---切换页签，只影响这名玩家自己的界面
---@param pdata table
---@param tab string
function LobbyUI.switch_tab(pdata, tab)
    local screen = screens[pdata.player_id]
    if screen then
        screen.tab = tab
        LobbyUI.refresh_player(pdata)
    end
end

-- ============================================================================
-- 事件
-- ============================================================================

local function press_action(p, screen, index)
    local slot = screen.actions[index]
    local act = slot and slot.act
    if not act or not act.enabled or not act.run then
        return
    end
    local now = y3.game.current_game_run_time()
    if act.confirm and not (screen.confirm == slot.key and now < screen.confirm_until) then
        screen.confirm, screen.confirm_until = slot.key, now + CONFIRM_SEC
        y3.ltimer.wait(CONFIRM_SEC + 0.05, function() LobbyUI.refresh_player(p) end)
        return
    end
    screen.confirm = nil
    act.run()
end

local function bind(pdata, screen)
    local pid = pdata.player_id
    local function on(key, handler)
        screen.view.nodes[key]:add_fast_event('左键-按下', function()
            local p = State.get_player(pid)
            if p and not p.left and not State.started then
                handler(p)
                LobbyUI.refresh_player(p)
            end
        end)
    end
    on('ready', function(p) if LobbyUI.on_toggle_ready then LobbyUI.on_toggle_ready(p) end end)
    for _, tab in ipairs(TABS) do
        on('tab_' .. tab, function() screen.tab = tab end)
    end
    for id in ipairs(MapsRoster.LIST) do
        on('map_' .. id, function(p) if LobbyUI.on_select_map then LobbyUI.on_select_map(p, id) end end)
    end
    for _, mode in ipairs(MODES) do
        on('mode_' .. mode, function(p) if LobbyUI.on_select_mode then LobbyUI.on_select_mode(p, mode) end end)
    end
    for i = 1, MAX_GROUPS do
        on('group_' .. i, function() if current_page(screen) and current_page(screen).groups[i] then screen.group[screen.tab] = i end end)
    end
    for i = 1, MAX_TOOLS do
        on('tool_' .. i, function() if screen.tools[i] then screen.tools[i].run() end end)
    end
    for i = 1, PER_PAGE do
        on('cell_' .. i, function()
            local cell = screen.shown[i]
            if cell then screen.pick[cell.where], screen.confirm = cell.id, nil end
        end)
    end
    local function turn(step)
        return function()
            local where = screen.tab .. '.' .. current_group(screen)
            screen.page[where] = (screen.page[where] or 1) + step
            screen.pick[where] = nil
        end
    end
    on('prev', turn(-1))
    on('next', turn(1))
    on('act_1', function(p) press_action(p, screen, 1) end)
    on('act_2', function(p) press_action(p, screen, 2) end)
end

---业务函数的提示同时显示在界面底部
local function toast(player, msg)
    local screen = screens[player:get_id()]
    if screen and screen.view and not State.started then
        screen.toast_id = (screen.toast_id or 0) + 1
        local id = screen.toast_id
        screen.view.toast.set(Style.wrap(Style.plain(msg), 610, 17, 3))
        screen.view.toast_back:set_visible(true)
        y3.ltimer.wait(TOAST_SEC, function()
            if screen.toast_id == id and not State.started then
                screen.view.toast.set('')
                screen.view.toast_back:set_visible(false)
            end
        end)
    end
end

---整备期：建好界面并显示给每名玩家
function LobbyUI.show_all()
    HudBridge.on_notify = toast
    for pid, pdata in y3.util.sortPairs(State.players) do
        if not pdata.left and not pdata.offline then
            if not screens[pid] then
                if EditorIDs.ui.hide_survivor_template then
                    for _, name in ipairs({ '技能列表', 'HUD', '游戏时间', '游戏分数', 'label_1', '升级三选一' }) do
                        pcall(function() y3.ui.get_ui(pdata.player, 'Main.' .. name):set_visible(false) end)
                    end
                end
                local screen = { tab = 'deploy', group = {}, page = {}, pick = {}, shown = {}, tools = {}, actions = {} }
                local ok, view = pcall(build, pdata.player)
                if not ok then
                    log.warn('大厅界面创建失败，可用聊天指令代替：' .. tostring(view))
                elseif view then
                    screen.view = view
                    bind(pdata, screen)
                end
                screens[pid] = screen
            end
            if screens[pid].view then
                screens[pid].view.cover:set_visible(true)
            end
            LobbyUI.refresh_player(pdata)
        end
    end
end

function LobbyUI.refresh_all()
    for _, pdata in y3.util.sortPairs(State.players) do
        LobbyUI.refresh_player(pdata)
    end
end

function LobbyUI.hide_all()
    for _, screen in y3.util.sortPairs(screens) do
        if screen.view then
            screen.view.cover:set_visible(false)
        end
    end
end

---界面状态（离线预览和测试用）
---@param pid integer
---@return table?
function LobbyUI.screen(pid)
    return screens[pid]
end

return LobbyUI
