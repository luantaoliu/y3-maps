--[[
    背包、安全箱、队友物资互助与阵亡遗物系统（Inventory System v1.4）
    ================================================================
    设计要点：
    1. 背包可存放：战利品(大红)、工事(墙/炮台)、消耗品(绷带/急救箱/防弹插板/焊修套件)、
       备用枪械（含配件保留）、枪械配件(attachment)、战区专属道具(gadget)。
    2. 医疗品支持【战地军医】heal_mult (+40%) 治疗加成。
    3. 按 [T] 智能互助：图 3 优先分防毒滤芯给缺氧队友，否则分弹药；
       新增 -give <包格> 与队友互递任意墙/炮台/枪/医疗品。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Economy = require(ROOT .. 'scripts.core.economy')
local RogueGear = require(ROOT .. 'configs.rogue_gear')
local GameBalance        = require(ROOT .. 'configs.game_balance')
local Rarity             = require(ROOT .. 'configs.rarity')
local Weapons            = require(ROOT .. 'configs.weapons')
local Fortifications     = require(ROOT .. 'configs.fortifications')
local LootAndContracts   = require(ROOT .. 'configs.loot_and_contracts')
local ArmorAndThrowables = require(ROOT .. 'configs.armor_and_throwables')
local TacticalDepth      = require(ROOT .. 'configs.tactical_depth')
local State              = require(ROOT .. 'scripts.core.state')
local HudBridge          = require(ROOT .. 'scripts.ui.hud_bridge')
local Tuning             = require(ROOT .. 'scripts.core.tuning')
local Channel            = require(ROOT .. 'scripts.core.channel')

local Cargo = require(ROOT .. 'configs.expedition').cargo
local InventorySystem = {}

function InventorySystem.has_cargo(p, id)
    for _, item in ipairs(p.bag) do
        if item.kind == 'cargo' and item.id == id then return true end
    end
    return false
end

---获取任意物品的可读名称与品质
---@param item table
---@return string display_name, string rarity_id
function InventorySystem.describe_item(item)
    local special = RogueGear.unique(item.unique_id) or RogueGear.accessories[item.id] or RogueGear.triggers[item.id]
    if special then return Rarity.format(special.rarity, special.name), special.rarity end
    if item.kind == 'cargo' then return Cargo[item.id].name .. ' · ' .. Cargo[item.id].hint, 'red_loot' end
    if item.kind == 'weapon' then
        local w = Weapons.get(item.id)
        if w then
            local att_cnt = 0
            if item.slot and item.slot.attachments then
                for _ in y3.util.sortPairs(item.slot.attachments) do att_cnt = att_cnt + 1 end
            elseif item.attachments then
                for _ in y3.util.sortPairs(item.attachments) do att_cnt = att_cnt + 1 end
            end
            local suffix = att_cnt > 0 and string.format('(+%d配件)', att_cnt) or ''
            return Rarity.format(w.rarity, w.cn_name .. suffix), w.rarity
        end
    elseif item.kind == 'fort' then
        local f = Fortifications.get(item.id)
        if f then
            return Rarity.format(f.rarity, '[工事]' .. f.name), f.rarity
        end
    elseif item.kind == 'valuable' then
        local v = LootAndContracts.VALUABLES[item.id]
        if v then
            return Rarity.format(v.rarity, v.name), v.rarity
        end
    elseif item.kind == 'consumable' then
        local c = LootAndContracts.CONSUMABLES[item.id]
        if c then
            return Rarity.format(c.rarity, c.name), c.rarity
        end
    elseif item.kind == 'armor' then
        local a = ArmorAndThrowables.get_armor(item.id)
        if a then
            return Rarity.format(a.rarity, '[护甲]' .. a.name), a.rarity
        end
    elseif item.kind == 'throwable' then
        local t = ArmorAndThrowables.get_throwable(item.id)
        if t then
            return Rarity.format(t.rarity, '[投掷]' .. t.name), t.rarity
        end
    elseif item.kind == 'attachment' then
        local a = TacticalDepth.get_attachment(item.id)
        if a then
            return Rarity.format(a.rarity, '[配件]' .. a.name), a.rarity
        end
    elseif item.kind == 'gadget' then
        local g = TacticalDepth.get_gadget(item.id)
        if g then
            return Rarity.format(g.rarity, '[战术]' .. g.name), g.rarity
        end
    end
    return tostring(item.id), 'common'
end

---尝试向玩家背包添加物品（自动优先把大红放进有空位的安全箱！）
---@param pdata table
---@param item table { kind, id, value, owner_pid? }
---@return boolean ok, string target_container
function InventorySystem.add_item(pdata, item)
    item.owner_pid = item.owner_pid or pdata.player_id

    -- 大红物资若安全箱有空位，自动优先保护进安全箱
    if not pdata.rogue and item.kind == 'valuable' then
        local vcfg = LootAndContracts.VALUABLES[item.id]
        if item.owner_pid == pdata.player_id and vcfg and vcfg.rarity == 'red_loot' and #pdata.safe_box < pdata.safe_limit then
            pdata.safe_box[#pdata.safe_box + 1] = item
            HudBridge.notify(pdata.player, '已自动存入安全箱：' .. InventorySystem.describe_item(item))
            return true, 'safe_box'
        end
    end

    if #pdata.bag >= pdata.bag_limit then
        HudBridge.notify(pdata.player, '|cFFFF6B6B背包已满！请部署工事、丢弃低价物品或尽快撤离。|r')
        return false, 'full'
    end

    pdata.bag[#pdata.bag + 1] = item
    return true, 'bag'
end

---把背包内某格高价值物品移入安全箱
---@param pdata table
---@param bag_index integer
---@return boolean
function InventorySystem.move_to_safe_box(pdata, bag_index)
    if pdata.rogue then
        HudBridge.notify(pdata.player, '肉鸽模式没有安全箱，成功撤离才能点亮图鉴。')
        return false
    end
    local item = pdata.bag[bag_index]
    if not item then
        return false
    end
    if item.kind ~= 'valuable' or item.owner_pid ~= pdata.player_id then
        HudBridge.notify(pdata.player, '安全箱仅支持存放高价值战利品（不可放大型枪械/工事）。')
        return false
    end
    if #pdata.safe_box >= pdata.safe_limit then
        HudBridge.notify(pdata.player, '安全箱已满！')
        return false
    end
    table.remove(pdata.bag, bag_index)
    pdata.safe_box[#pdata.safe_box + 1] = item
    HudBridge.notify(pdata.player, '已转入安全箱保底：' .. InventorySystem.describe_item(item))
    return true
end

---补充某口径弹药（受上限约束）
---@param pdata table
---@param ammo_type string
---@param amount integer
---@return integer added
function InventorySystem.add_ammo(pdata, ammo_type, amount)
    if not LootAndContracts.AMMO[ammo_type] then
        return 0
    end
    local cur = pdata.ammo[ammo_type] or 0
    local next_val = math.max(cur, math.min(InventorySystem.ammo_cap(pdata, ammo_type), cur + amount))
    pdata.ammo[ammo_type] = next_val
    return next_val - cur
end

---携弹上限（扩容背心等加成已计入）
---@return integer
function InventorySystem.ammo_cap(pdata, ammo_type)
    return math.floor(LootAndContracts.AMMO[ammo_type].max_carry * Tuning.final(pdata, 'ammo_cap'))
end

---查找附近 6 米内最近存活队友
local function find_nearest_ally(pdata, max_dist)
    local my_pt = pdata.hero:get_point()
    local best_ally = nil
    local best_dist = max_dist or 600
    for _, ally in y3.util.sortPairs(State.players) do
        if ally.player_id ~= pdata.player_id and ally.alive and not ally.extracted and ally.hero then
            local d = my_pt:get_distance_with(ally.hero:get_point())
            if d < best_dist then
                best_dist = d
                best_ally = ally
            end
        end
    end
    return best_ally
end

---队友互助（按键 T）：图 3 优先给缺氧队友分防毒滤芯，否则分当前口径弹药
---@param pdata table
---@return boolean
function InventorySystem.share_ammo_to_ally(pdata)
    local best_ally = find_nearest_ally(pdata, GameBalance.PLAYER.ammo_share_range)
    if not best_ally then
        HudBridge.notify(pdata.player, '附近 6 米内没有存活队友。')
        return false
    end

    -- 图 3 生化毒雾智能互助：队友滤芯低于 90 秒时优先分滤芯！
    if State.current_map_id == 3 and (best_ally.filter_left_sec or 0) < 90 then
        for idx, item in ipairs(pdata.bag) do
            if item.owner_pid == pdata.player_id and item.kind == 'gadget' and item.id == 'gas_filter' then
                table.remove(pdata.bag, idx)
                local add_s = (TacticalDepth.get_gadget('gas_filter') or {}).add_seconds or 95
                best_ally.filter_left_sec = (best_ally.filter_left_sec or 0) + add_s
                HudBridge.notify(pdata.player, string.format('你向队友递出了 1 个 CBRN 防毒滤芯（+%d秒）！', add_s))
                HudBridge.notify(best_ally.player, string.format('|cFF4ADE80队友支援了你 CBRN 防毒滤芯（+%d秒）！|r', add_s))
                return true
            end
        end
        if (pdata.filter_left_sec or 0) >= 140 then
            pdata.filter_left_sec = pdata.filter_left_sec - 60
            best_ally.filter_left_sec = (best_ally.filter_left_sec or 0) + 60
            HudBridge.notify(pdata.player, '你将 60 秒防毒面具滤芯余量分给了缺氧队友！')
            HudBridge.notify(best_ally.player, '|cFF4ADE80队友紧急分给你 60 秒防毒面具滤芯！|r')
            return true
        end
    end

    local slot = pdata.weapons[pdata.active_slot]
    if not slot then
        return false
    end
    local wcfg = Weapons.get(slot.weapon_id)
    if not wcfg then
        return false
    end
    local acfg = LootAndContracts.AMMO[wcfg.ammo_type]
    local give = math.floor(acfg.pack_amount * 0.5)
    if (pdata.ammo[wcfg.ammo_type] or 0) < give then
        HudBridge.notify(pdata.player, '当前口径备弹不足，无法分给队友。')
        return false
    end

    local added = InventorySystem.add_ammo(best_ally, wcfg.ammo_type, give)
    pdata.ammo[wcfg.ammo_type] = pdata.ammo[wcfg.ammo_type] - added
    HudBridge.notify(pdata.player, string.format('你向队友递出了 %d 发 %s。', added, acfg.name))
    HudBridge.notify(best_ally.player, string.format('队友支援了你 %d 发 %s！', added, acfg.name))
    return true
end

---把背包内某格物资（墙/炮台/枪/医疗/配件等）递给附近 6 米内的队友（-give <格号>）
---@param pdata table
---@param bag_index integer
---@return boolean
function InventorySystem.give_item_to_ally(pdata, bag_index)
    local item = pdata.bag[bag_index]
    if not item or item.owner_pid ~= pdata.player_id then
        HudBridge.notify(pdata.player, '请选择自己背包内的物品格号（-bag 查看）。')
        return false
    end
    if item.kind == 'cargo' then
        HudBridge.notify(pdata.player, '高危特殊货物不支持中途转交。')
        return false
    end
    local ally = find_nearest_ally(pdata, GameBalance.PLAYER.ammo_share_range)
    if not ally then
        HudBridge.notify(pdata.player, '附近 6 米内没有存活队友可接收物资。')
        return false
    end
    if #ally.bag >= ally.bag_limit then
        HudBridge.notify(pdata.player, '队友背包已满，无法接收！')
        return false
    end
    table.remove(pdata.bag, bag_index)
    item.owner_pid = ally.player_id
    ally.bag[#ally.bag + 1] = item
    local desc = InventorySystem.describe_item(item)
    HudBridge.notify(pdata.player, '已将 ' .. desc .. ' 递给 ' .. HudBridge.display_name(ally))
    HudBridge.notify(ally.player, '|cFF4ADE80收到队友递来的 ' .. desc .. '！|r')
    return true
end

---使用背包中的医疗消耗品（绷带/急救箱，接入【战地军医】heal_mult 加成！）
---@param pdata table
---@param id string? 指定用绷带还是急救箱，不填先用急救箱
---@return boolean
function InventorySystem.use_medical(pdata, id, selected)
    if not State.ready(pdata) or Channel.is_busy(pdata) then
        return false
    end
    local index = InventorySystem.find_consumable(pdata, id or 'medkit', selected)
    if not index and not selected then index = InventorySystem.find_consumable(pdata, 'bandage') end
    if not index then
        HudBridge.notify(pdata.player, '背包里没有绷带或急救箱！')
        return false
    end
    local item = pdata.bag[index]
    local cfg = LootAndContracts.CONSUMABLES[item.id]
    local seconds = cfg.use_time * Tuning.final(pdata, 'interact')
    local amount = math.floor(cfg.heal * ((pdata.class_cfg and pdata.class_cfg.heal_mult) or 1.0))
    amount=math.floor(amount*(RogueGear.passive(pdata,'heal') or 1))
    seconds=seconds*(RogueGear.passive(pdata,'heal_time') or 1)
    HudBridge.notify(pdata.player, string.format('正在使用 %s（%.1f 秒）...', cfg.name, seconds))
    Channel.start(pdata, 'heal', seconds, function(completed)
        local pos = InventorySystem.index_of(pdata, item)
        if not completed or not pos then
            HudBridge.notify(pdata.player, '治疗被打断，药品未消耗。')
            return
        end
        table.remove(pdata.bag, pos)
        pdata.hero:add_hp(amount)
        HudBridge.notify(pdata.player, string.format('治疗完成，恢复 %d 生命值。', amount))
    end)
    return true
end

---背包里第一件自己的指定消耗品
---@return integer? index
function InventorySystem.find_consumable(pdata, id, selected)
    for i, item in ipairs(pdata.bag) do
        if item.owner_pid == pdata.player_id and item.kind == 'consumable' and item.id == id and (not selected or selected == item) then
            return i
        end
    end
    return nil
end

---物品当前所在格号（读条期间背包可能变动）
---@return integer? index
function InventorySystem.index_of(pdata, item)
    for i, entry in ipairs(pdata.bag) do
        if entry == item then
            return i
        end
    end
    return nil
end

---查找工事，部署成功后再从背包扣除
---@param pdata table
---@param fort_id string? 不传则自动取背包里第一件工事
---@return table? fort_cfg, table? item
function InventorySystem.find_fort(pdata, fort_id, selected)
    for _, item in ipairs(pdata.bag) do
        if item.owner_pid == pdata.player_id and item.kind == 'fort' and (not fort_id or item.id == fort_id)
            and (not selected or selected == item) then
            local cfg = Fortifications.get(item.id)
            return cfg, item
        end
    end
    return nil
end

---统计玩家当前携带物资总估值（背包 + 安全箱 + 身上枪械）
---@param pdata table
---@return integer total_value, integer safe_value
function InventorySystem.calc_total_value(pdata)
    local total = 0
    local safe  = 0
    for _, item in ipairs(pdata.bag) do
        total = total + (item.value or 0)
    end
    for _, item in ipairs(pdata.safe_box) do
        local v = item.value or 0
        total = total + v
        safe  = safe + v
    end
    for slot = 1, 2 do
        local sw = pdata.weapons[slot]
        if sw and not sw.loan then
            local wcfg = Weapons.get(sw.weapon_id)
            if wcfg then
                total = total + (wcfg.value or 0)
            end
        end
    end
    return total, safe
end

---打印背包与安全箱摘要（测试指令 -bag）
---@param pdata table
function InventorySystem.print_summary(pdata)
    if pdata.rogue then
        HudBridge.notify(pdata.player, string.format('背包 %d/%d', #pdata.bag, pdata.bag_limit))
        for i, item in ipairs(pdata.bag) do
            local score = Economy.eligible(pdata, item) and '  交换值 ' .. Economy.calc_value(item) or ''
            HudBridge.notify(pdata.player, '[包' .. i .. '] ' .. InventorySystem.describe_item(item) .. score)
        end
        return
    end
    local total, safe = InventorySystem.calc_total_value(pdata)
    HudBridge.notify(pdata.player, string.format(
        '=== 资产概览：总估值 $%d（安全箱保底 $%d）| 背包 %d/%d | 安全箱 %d/%d ===',
        total, safe, #pdata.bag, pdata.bag_limit, #pdata.safe_box, pdata.safe_limit
    ))
    for i, item in ipairs(pdata.bag) do
        HudBridge.notify(pdata.player, string.format('  [包%d] %s ($%d)', i, InventorySystem.describe_item(item), item.value or 0))
    end
    for i, item in ipairs(pdata.safe_box) do
        HudBridge.notify(pdata.player, string.format('  [安全箱%d] %s ($%d)', i, InventorySystem.describe_item(item), item.value or 0))
    end
end

return InventorySystem
