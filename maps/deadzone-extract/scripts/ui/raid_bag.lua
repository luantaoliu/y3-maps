--[[
    局内背包（Tab）：看清带了什么，点一下就能装备、使用、架设、转交、丢弃
    ================================================================
    打开时游戏不暂停。每个动作都走与按键、聊天指令相同的函数。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Economy = require(ROOT .. 'scripts.core.economy')
local RogueRaid = require(ROOT .. 'scripts.core.rogue_raid')
local Equipment = require(ROOT .. 'scripts.core.rogue_equipment')
local Gear                = require(ROOT .. 'configs.armor_and_throwables')
local Rarity              = require(ROOT .. 'configs.rarity')
local State               = require(ROOT .. 'scripts.core.state')
local Channel             = require(ROOT .. 'scripts.core.channel')
local InventorySystem     = require(ROOT .. 'scripts.core.inventory_system')
local WeaponSystem        = require(ROOT .. 'scripts.core.weapon_system')
local ArmorSystem         = require(ROOT .. 'scripts.core.armor_system')
local FortificationSystem = require(ROOT .. 'scripts.core.fortification_system')
local AttachmentAndClass  = require(ROOT .. 'scripts.core.attachment_and_class')
local MapMechanics        = require(ROOT .. 'scripts.core.map_mechanics')
local HudBridge           = require(ROOT .. 'scripts.ui.hud_bridge')
local Style               = require(ROOT .. 'scripts.ui.camp_style')
local ItemInfo            = require(ROOT .. 'scripts.ui.item_info')

local RaidBag = {}

local COLS, ROWS, CELL = 6, 5, 74
local PER_PAGE = COLS * ROWS
local SAFE_SLOTS, STATS, ACTIONS = 6, 5, 3
local CONFIRM_SEC = 4

---@type table<integer, table>
local views = {}

local function redraw(p)
    RaidBag.refresh(p)
end

---丢到地上就没了，稀有以上的要点两次
local function drop(p, index)
    local item = p.bag[index]
    if item and item.owner_pid == p.player_id then
        table.remove(p.bag, index)
        WeaponSystem.refresh_speed(p)
        HudBridge.notify(p.player, '已丢弃 ' .. ItemInfo.of(item).name)
    end
end

---这件东西主要能干什么
---@return table? { text, run, enabled }
local function main_action(p, item, index)
    local kind = item.kind
    if p.rogue and kind == 'accessory' then
        return { text='装备饰品', run=function()
            local _, msg = Equipment.wear(p, index)
            HudBridge.notify(p.player, msg)
        end }
    elseif p.rogue and kind == 'armor' then
        return { text='穿戴护甲', run=function() ArmorSystem.equip_bag(p, index) end }
    elseif p.rogue and kind == 'trigger_item' then
        return { text='使用任务道具', closes=true, run=function() RogueRaid.use(p, index) end }
    elseif kind == 'weapon' then
        return { text = '换到手上', run = function() WeaponSystem.equip_bag(p, index) end }
    elseif kind == 'attachment' then
        return { text = '装到手上的枪', run = function() AttachmentAndClass.attach_from_bag(p, index) end }
    elseif kind == 'fort' then
        return { text = '就地架设  G', closes = true, run = function() FortificationSystem.deploy_from_bag(p, item.id, item) end }
    elseif kind == 'gadget' then
        return { text = '使用  U', closes = true, run = function() MapMechanics.use_bag_gadget(p, index) end }
    elseif kind == 'valuable' and not p.rogue then
        local full = #p.safe_box >= p.safe_limit
        return { text = full and '安全箱已满' or '放进安全箱', enabled = not full, run = function() InventorySystem.move_to_safe_box(p, index) end }
    elseif item.id == 'bandage' or item.id == 'medkit' then
        return { text = '使用  H', run = function() InventorySystem.use_medical(p, item.id, item) end }
    elseif item.id == 'armor_plate' then
        return { text = '修补护甲  K', run = function() ArmorSystem.use_armor_plate(p, item) end }
    end
end

local function actions_of(p, index)
    local item = p.bag[index]
    if item.owner_pid ~= p.player_id then
        return {}
    end
    local list = { main_action(p, item, index) }
    if item.kind ~= 'cargo' then
        list[#list + 1] = { text = '递给身边队友', run = function() InventorySystem.give_item_to_ally(p, index) end }
    end
    list[#list + 1] = { text = '丢弃', confirm = Rarity.get(ItemInfo.of(item).rarity).tier >= 3, run = function() drop(p, index) end }
    return list
end

local function build(player)
    local canvas, w, h = Style.canvas(player)
    if not canvas then
        return nil
    end
    local view = { nodes = {}, page = 1 }
    local box = Style.box(canvas, w - 440, h / 2 + 30, 820, 640)
    Style.fit(box, math.min(1, w / 1600, h / 900))
    local cover = Style.rect(box, 410, 320, 832, 652, '100F0E')
    if cover.set_intercepts_operations then cover:set_intercepts_operations(true) end
    Style.frame(box, 410, 320, 820, 640)
    view.box = box
    view.title = Style.text(box, 190, 604, 320, 36, '', 24, Style.GOLD)
    view.value = Style.text(box, 560, 604, 330, 30, '', 17, Style.TEXT, '右')
    local close = Style.text_button(box, 764, 604, 72, 36, '关闭', 16)
    view.nodes.close = close.btn
    Style.rect(box, 410, 578, 780, 2, '644F39')

    -- 身上：两把枪、护甲、投掷物
    view.worn = {}
    for i = 1, 6 do
        local x = 64 + (i - 1) * 78
        Style.rect(box, x, 530, 72, 72, '26211D')
        view.worn[i] = { icon = Style.icon(box, x, 533, 60), text = Style.text(box, x, 502, 70, 18, '', 12, 'FFE9A8', '中') }
    end
    view.cells = {}
    for i = 1, PER_PAGE do
        local x = 64 + (i - 1) % COLS * 78
        local y = 440 - (i - 1) // COLS * 78
        local glow = Style.rect(box, x, y, CELL + 4, CELL + 4, 'FFBE42')
        local btn, skin = Style.button(box, x, y, CELL, CELL)
        view.cells[i] = { btn = btn, skin = skin, glow = glow, icon = Style.icon(btn, CELL / 2, CELL / 2 + 1, 60), edge = Style.rect(btn, CELL / 2, 3, CELL - 6, 4, 'D6DCE5') }
        view.nodes['cell_' .. i] = btn
    end
    local turn = Style.text_button(box, 454, 60, 78, 40, '翻页', 15)
    view.turn, view.nodes.turn = turn, turn.btn
    if State.uses_cash() then
        Style.label(box, 52, 60, 56, 40, '安全箱', 14, Style.DIM)
    else
        Style.label(box, 204, 60, 360, 40, '成功撤离点亮图鉴   -codex 查看', 15, Style.DIM)
    end
    view.safe = {}
    for i = 1, SAFE_SLOTS do
        local x = 108 + (i - 1) * 54
        view.safe[i] = { back = Style.rect(box, x, 60, 50, 50, '3A2E1C'), icon = Style.icon(box, x, 60, 44) }
    end

    local panel = Style.box(box, 654, 306, 284, 530)
    view.panel = panel
    Style.rect(panel, 142, 265, 284, 530, '26211D')
    view.edge = Style.rect(panel, 142, 528, 284, 4, 'D6DCE5')
    view.icon = Style.icon(panel, 54, 468, 90)
    view.name = Style.text(panel, 192, 484, 170, 52, '', 18, 'FFE2AD')
    view.sub = Style.text(panel, 192, 442, 170, 24, '', 14, Style.DIM)
    view.body = Style.text(panel, 142, 338, 262, 160, '', 15, Style.TEXT, '左', '上')
    view.stats = {}
    for i = 1, STATS do
        local y = 242 - (i - 1) * 20
        view.stats[i] = { name = Style.text(panel, 46, y, 70, 20, '', 14, Style.DIM), bar = Style.bar(panel, 142, y, 104, 8, 'E3A94A'), value = Style.text(panel, 238, y, 76, 20, '', 14, Style.TEXT, '右') }
    end
    view.acts = {}
    for i = 1, ACTIONS do
        view.acts[i] = Style.text_button(panel, 142, 118 - (i - 1) * 46, 262, 42, '', 17)
        view.nodes['act_' .. i] = view.acts[i].btn
    end
    box:set_visible(false)
    return view
end

local function show_detail(p, view, index)
    local item = index and p.bag[index]
    view.panel:set_visible(item ~= nil)
    view.actions = {}
    if not item then
        return
    end
    local info = ItemInfo.of(item)
    view.edge:set_image_color_hex(Style.rarity_hex(info.rarity), 100)
    view.icon.set(info.icon, info.name, info.rarity)
    view.name.set(Style.wrap(info.name, 170, 18, 2))
    local suffix
    if p.rogue then
        suffix = Economy.eligible(p,item) and '   交换值 ' .. Economy.calc_value(item) or ''
    else
        suffix = '   ' .. Style.money(item.value or 0)
    end
    view.sub.set(info.sub .. suffix, Style.rarity_hex(info.rarity))
    view.body.set(Style.wrap(info.desc, 262, 15, 7))
    for i, row in ipairs(view.stats) do
        local stat = info.stats[i]
        row.name.set(stat and stat[1] or '')
        row.value.set(stat and stat[3] or '')
        row.bar.show(stat ~= nil)
        if stat then row.bar.set(stat[2]) end
    end
    view.actions = actions_of(p, index)
    local asked = view.confirm and y3.game.current_game_run_time() < view.confirm_until and view.confirm
    for i, button in ipairs(view.acts) do
        local act = view.actions[i]
        button.btn:set_visible(act ~= nil)
        if act then
            button.label.set(asked == item and act.confirm and '再点一次丢弃' or act.text)
            button.enable(act.enabled ~= false)
            button.tint(i == 1 and #view.actions > 1 and act.enabled ~= false)
        end
    end
end

function RaidBag.refresh(p)
    local view = views[p.player_id]
    if not view or not view.open then
        return
    end
    if not State.ready(p) then
        RaidBag.close(p)
        return
    end
    view.title.set(string.format('随身背包  %d / %d', #p.bag, p.bag_limit))
    if p.rogue then
        view.value.set('饰品 ' .. #p.rogue.accessories .. '/' .. p.rogue.capacity)
    else
        local total, safe = InventorySystem.calc_total_value(p)
        view.value.set(string.format('估值 %s   保底 %s', Style.money(total), Style.money(safe)))
    end
    local worn = {}
    for slot = 1, 2 do
        local w = p.weapons[slot]
        worn[slot] = w and { { kind = 'weapon', id = w.weapon_id, slot = w }, slot == p.active_slot and '手上' or w.loan and '营地借用' or '备用' } or false
    end
    worn[3] = p.armor and { { kind = 'armor', id = p.armor.id, mod=p.armor.mod }, math.floor(p.armor.durability) .. '/' .. math.floor(p.armor.max_durability) } or false
    for id, n in y3.util.sortPairs(p.throwables) do
        if n > 0 and Gear.get_throwable(id) and #worn < 6 then worn[#worn + 1] = { { kind = 'throwable', id = id }, '×' .. n } end
    end
    for i, slot in ipairs(view.worn) do
        local one = worn[i]
        if one then
            local info = ItemInfo.of(one[1])
            slot.icon.set(info.icon, info.name, info.rarity)
        else
            slot.icon.hide()
        end
        slot.text.set(one and one[2] or '')
    end

    local pages = math.max(1, math.ceil(p.bag_limit / PER_PAGE))
    view.page = math.min(view.page, pages)
    view.turn.btn:set_visible(pages > 1)
    local base = (view.page - 1) * PER_PAGE
    if not p.bag[view.pick or 0] then
        view.pick = p.bag[1] and math.max(1, math.min(view.pick or 1, #p.bag)) or nil
    end
    for i, cell in ipairs(view.cells) do
        local index = base + i
        local item = p.bag[index]
        cell.btn:set_visible(index <= p.bag_limit)
        cell.glow:set_visible(item ~= nil and index == view.pick)
        cell.edge:set_visible(item ~= nil)
        if item then
            local info = ItemInfo.of(item)
            cell.icon.set(info.icon, info.name, info.rarity)
            cell.edge:set_image_color_hex(Style.rarity_hex(info.rarity), 100)
        else
            cell.icon.hide()
        end
    end
    for i, slot in ipairs(view.safe) do
        local item = not p.rogue and p.safe_box[i]
        slot.back:set_visible(not p.rogue and i <= p.safe_limit)
        if item then
            local info = ItemInfo.of(item)
            slot.icon.set(info.icon, info.name, info.rarity)
        else
            slot.icon.hide()
        end
    end
    show_detail(p, view, view.pick)
end

local function press(p, view, i)
    local act = view.actions[i]
    if not act or act.enabled == false or not State.ready(p) then
        return
    end
    if Channel.is_busy(p) then
        HudBridge.notify(p.player, '手上正忙，等读条结束。')
        return
    end
    local item, now = p.bag[view.pick], y3.game.current_game_run_time()
    if act.confirm and not (view.confirm == item and now < view.confirm_until) then
        view.confirm, view.confirm_until = item, now + CONFIRM_SEC
        return
    end
    view.confirm = nil
    if act.closes then
        RaidBag.close(p)
    end
    act.run()
end

local function mount(p)
    local pid = p.player_id
    local ok, view = pcall(build, p.player)
    if not ok then
        log.warn('背包界面创建失败，可用 -bag 代替：' .. tostring(view))
    end
    if not ok or not view then
        return nil
    end
    views[pid] = view
    local function on(key, handler)
        view.nodes[key]:add_fast_event('左键-按下', function()
            local q = State.get_player(pid)
            if q and view.open then
                handler(q)
                redraw(q)
            end
        end)
    end
    on('close', RaidBag.close)
    on('turn', function(q) view.page = view.page % math.max(1, math.ceil(q.bag_limit / PER_PAGE)) + 1 end)
    for i = 1, PER_PAGE do
        on('cell_' .. i, function(q)
            local index = (view.page - 1) * PER_PAGE + i
            if q.bag[index] then view.pick, view.confirm = index, nil end
        end)
    end
    for i = 1, ACTIONS do
        on('act_' .. i, function(q) press(q, view, i) end)
    end
    return view
end

---@return boolean 没有画布可用时返回 false，改走文字
function RaidBag.toggle(p)
    local view = views[p.player_id] or mount(p)
    if not view then
        return false
    end
    if view.open then
        RaidBag.close(p)
    else
        view.open = true
        view.box:set_visible(true)
        RaidBag.refresh(p)
    end
    return true
end

function RaidBag.close(p)
    local view = views[p.player_id]
    if view and view.open then
        view.open = false
        view.box:set_visible(false)
    end
end

---@return table? 界面状态，离线预览和测试用
function RaidBag.view(pid)
    return views[pid]
end

return RaidBag
