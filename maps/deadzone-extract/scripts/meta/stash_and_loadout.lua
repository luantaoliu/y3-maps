--[[
    营地永久实物仓库与大背包出征配装系统（Stash & Loadout）
    ================================================================
    核心策略循环：
    - 【发育局】：把局内搜刮的防爆墙、自动炮台、加特林、枪械、护甲带出撤离，
      全部以实物形式永久囤进营地仓库（最多 60 格），不强制变现！
    - 【总攻过关局】：换上紫/金大背包（20~30 格），用 -bring 或 -bring_all_forts
      把前几局攒的整套炮台和防护墙一次性全背进图，在撤离点搭成铜墙铁壁硬刚最后一波！
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local State = require(ROOT .. 'scripts.core.state')
local Rarity          = require(ROOT .. 'configs.rarity')
local MetaUnlocks     = require(ROOT .. 'configs.meta_unlocks')
local ArmorAndThrowables = require(ROOT .. 'configs.armor_and_throwables')
local Weapons         = require(ROOT .. 'configs.weapons')
local Fortifications  = require(ROOT .. 'configs.fortifications')
local HudBridge       = require(ROOT .. 'scripts.ui.hud_bridge')
local InventorySystem = require(ROOT .. 'scripts.core.inventory_system')
local WeaponSystem    = require(ROOT .. 'scripts.core.weapon_system')
local ArmorSystem     = require(ROOT .. 'scripts.core.armor_system')
local ArchiveSystem   = require(ROOT .. 'scripts.meta.archive_system')
local PlatformStore   = require(ROOT .. 'scripts.meta.platform_store')

local StashAndLoadout = {}

---计算玩家当前有效的总背包格数（大背包基础格 + 工事挂点 + 角色加成 + 天赋扩容 + 避难所携行挂具）
---@param pdata table
---@return integer total_slots
function StashAndLoadout.recalc_bag_limit(pdata)
    local prof = pdata.profile or {}
    local bp = MetaUnlocks.get_backpack(prof.equipped_backpack or 'canvas_sling')
    local ccfg = MetaUnlocks.get_character(prof.selected_char or 'assault')
    local mob_lv = (prof.talents and prof.talents.mobility) or 0
    local talent_extra = math.floor(mob_lv / 3)
    local char_extra = (ccfg.bonuses and ccfg.bonuses.bonus_bag_slots) or 0
    local rig_extra = ArmorAndThrowables.hideout_level('tactical_rig', prof.tactical_rig_level).extra_slots

    local total = bp.slots + (bp.fort_extra_slots or 0) + char_extra + talent_extra + rig_extra
    pdata.bag_limit = total
    return total
end

---查看营地永久仓库清单（指令 -stash）
---@param pdata table
function StashAndLoadout.print_stash(pdata)
    local prof = pdata.profile or {}
    local stash = prof.stash_items or {}
    local bp = MetaUnlocks.get_backpack(prof.equipped_backpack or 'canvas_sling')
    local cap = PlatformStore.get_stash_limit(pdata)
    HudBridge.notify(pdata.player, string.format(
        '=== 营地永久实物仓库 (%d/%d) | 资金 $%d | 当前背包：%s (%d/%d格) ===',
        #stash, cap, prof.cash or 0, Rarity.format(bp.rarity, bp.name), #pdata.bag, pdata.bag_limit
    ))
    HudBridge.notify(pdata.player, '指令：-bring <序号> 取出带进图 | -bring_all_forts 一键装满全部墙和炮台 | -sell <序号> 卖掉换钱')
    for i, item in ipairs(stash) do
        HudBridge.notify(pdata.player, string.format(
            '  [仓%d] %s（估值 $%d）', i, InventorySystem.describe_item(item), item.value or 0
        ))
    end
end

---从仓库取出一件实物装备/工事装入当前大背包或直接穿戴（指令 -bring <idx>）
---@param pdata table
---@param stash_idx integer
---@return boolean
function StashAndLoadout.bring_item(pdata, stash_idx)
    if not State.uses_cash() then
        HudBridge.notify(pdata.player,'肉鸽局无法携带仓库装备。')
        return false
    end
    local prof = pdata.profile
    if not prof or not prof.stash_items or not prof.stash_items[stash_idx] then
        HudBridge.notify(pdata.player, '仓库中不存在该编号物品。')
        return false
    end

    local item = prof.stash_items[stash_idx]
    if item.kind == 'weapon' then
        if not WeaponSystem.equip(pdata, item.id, nil, true, item.attachments) then return false end
        table.remove(prof.stash_items, stash_idx)
    elseif item.kind == 'armor' then
        ArmorSystem.equip(pdata, item.id)
        table.remove(prof.stash_items, stash_idx)
    else
        local ok = InventorySystem.add_item(pdata, {
            kind = item.kind, id = item.id, value = item.value, owner_pid = pdata.player_id, from_stash = true,
        })
        if not ok then
            return false
        end
        table.remove(prof.stash_items, stash_idx)
    end

    pdata.withdrawn=true
    ArchiveSystem.save_profile(pdata.player, prof)
    HudBridge.notify(pdata.player, '|cFF4ADE80已从仓库取出出征：|r' .. InventorySystem.describe_item(item))
    return true
end

---【总攻神技】一键把仓库囤的所有防爆墙、炮台、地雷、弹药箱装入大背包一次性带进图！
---@param pdata table
---@return integer loaded_count
function StashAndLoadout.bring_all_forts(pdata)
    if not State.uses_cash() then return 0 end
    local prof = pdata.profile
    if not prof or not prof.stash_items then
        return 0
    end
    local loaded = 0
    for i = #prof.stash_items, 1, -1 do
        local item = prof.stash_items[i]
        if item.kind == 'fort' then
            if #pdata.bag >= pdata.bag_limit then
                break
            end
            local ok = InventorySystem.add_item(pdata, {
                kind = 'fort', id = item.id, value = item.value, owner_pid = pdata.player_id, from_stash = true,
            })
            if ok then
                table.remove(prof.stash_items, i)
                loaded = loaded + 1
            end
        end
    end
    ArchiveSystem.save_profile(pdata.player, prof)
    if loaded > 0 then
        pdata.withdrawn=true
        HudBridge.notify(pdata.player, string.format(
            '|cFFFACC15【全装总攻就绪！】已一次性从仓库装入 %d 件防爆墙/自动炮台进背包（当前 %d/%d 格）！|r',
            loaded, #pdata.bag, pdata.bag_limit
        ))
    else
        HudBridge.notify(pdata.player, '仓库里暂无囤积的工事，或当前背包已满（建议在首页升级更大背包！）。')
    end
    return loaded
end

---把刚从仓库取出、买来或造出来的东西放回仓库（指令 -store <背包格>）
---每局白送的起装不能入库，否则反复开局就能刷
---@param pdata table
---@param bag_idx integer
---@return boolean
function StashAndLoadout.store_item(pdata, bag_idx)
    local prof, item = pdata.profile, pdata.bag[bag_idx]
    if not item or not item.from_stash then
        HudBridge.notify(pdata.player, '这件是每局配发的起装，不能放进仓库。')
        return false
    end
    if #prof.stash_items >= PlatformStore.get_stash_limit(pdata) then
        HudBridge.notify(pdata.player, '仓库满了，先卖掉一些或扩建仓储中心。')
        return false
    end
    table.remove(pdata.bag, bag_idx)
    prof.stash_items[#prof.stash_items + 1] = { kind = item.kind, id = item.id, value = item.value, attachments = item.attachments }
    ArchiveSystem.save_profile(pdata.player, prof)
    HudBridge.notify(pdata.player, '已放回仓库：' .. InventorySystem.describe_item(item))
    return true
end

local KIND_ORDER = { weapon = 1, armor = 2, fort = 3, attachment = 4, consumable = 5, throwable = 6, gadget = 7, valuable = 8 }

---整理仓库：按类别排，类别内按价值从高到低
function StashAndLoadout.sort_stash(pdata)
    local items = pdata.profile.stash_items
    table.sort(items, function(a, b)
        local ka, kb = KIND_ORDER[a.kind] or 9, KIND_ORDER[b.kind] or 9
        if ka ~= kb then
            return ka < kb
        elseif (a.value or 0) ~= (b.value or 0) then
            return (a.value or 0) > (b.value or 0)
        end
        return a.id < b.id
    end)
    ArchiveSystem.save_profile(pdata.player, pdata.profile)
end

---手动把仓库里的某件物品变现换成营地金币（用于首页解锁角色/天赋/蓝图）
---@param pdata table
---@param stash_idx integer
---@return boolean
function StashAndLoadout.sell_item(pdata, stash_idx)
    local prof = pdata.profile
    if not prof or not prof.stash_items or not prof.stash_items[stash_idx] then
        return false
    end
    local item = prof.stash_items[stash_idx]
    local price = math.floor((item.value or 200) * (1 + MetaUnlocks.talent_bonus(prof, 'scavenger')))
    table.remove(prof.stash_items, stash_idx)
    prof.cash = (prof.cash or 0) + price
    ArchiveSystem.save_profile(pdata.player, prof)
    HudBridge.play_sfx_2d('ui_purchase', pdata.player)
    HudBridge.notify(pdata.player, string.format(
        '|cFFFACC15已出售 %s，获得营地金币 +$%d（当前余额 $%d）|r',
        InventorySystem.describe_item(item), price, prof.cash
    ))
    return true
end

return StashAndLoadout
