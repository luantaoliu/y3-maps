--[[
    局外营地商店、避难所升级与多地图解锁管理（Camp Shop v1.4）
    ================================================================
    v1.4 核心升级：
    1. 修复避难所背包升级与 5 档大背包打架：改为【战术携行挂具（tactical_rig）】，
       每级永久在任意大背包基础上叠加 +2/+4 格（兼容旧参数 backpack）。
    2. 地图等级 Lv.5 永久 9 折全面覆盖营地起装、单局加强包与避难所升级！
    3. 支持起装购买防弹插板/焊修套件，以及 3 款新单局强化（生化防化包/微光夜视套件/陶瓷插板包）。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Rarity             = require(ROOT .. 'configs.rarity')
local Fortifications     = require(ROOT .. 'configs.fortifications')
local LootAndContracts   = require(ROOT .. 'configs.loot_and_contracts')
local ArmorAndThrowables = require(ROOT .. 'configs.armor_and_throwables')
local MapsRoster         = require(ROOT .. 'configs.maps_roster')
local ModesAndPerks      = require(ROOT .. 'configs.modes_and_perks')
local HudBridge          = require(ROOT .. 'scripts.ui.hud_bridge')
local ArchiveSystem      = require(ROOT .. 'scripts.meta.archive_system')
local InventorySystem    = require(ROOT .. 'scripts.core.inventory_system')
local WeaponSystem       = require(ROOT .. 'scripts.core.weapon_system')
local ThrowableSystem    = require(ROOT .. 'scripts.core.throwable_system')
local StashAndLoadout    = require(ROOT .. 'scripts.meta.stash_and_loadout')

local CampShop = {}

CampShop.equip_armor_fn = nil

local function get_discount(prof)
    local lv = ModesAndPerks.calc_map_level((prof and prof.map_exp) or 0)
    return lv >= 5 and 0.90 or 1.0
end

---计算玩家当前最高已解锁地图编号（1~3）
---@param profile table
---@return integer
function CampShop.get_max_unlocked_map(profile)
    local best = 1
    for id = 1, #MapsRoster.LIST do
        local ok = MapsRoster.is_unlocked(profile, id)
        if ok then
            best = id
        end
    end
    return best
end

---在聊天栏列出当前可买起装与避难所升级状态（-shop）
---@param pdata table
function CampShop.print_shop(pdata)
    local prof = pdata.profile or {}
    local max_map = CampShop.get_max_unlocked_map(prof)
    local disc = get_discount(prof)
    HudBridge.notify(pdata.player, string.format(
        '=== 营地军需处 | 资产 $%d%s | 已解锁最高战区：图0%d ===',
        prof.cash or 0, disc < 1 and '（Lv.5 永久9折）' or '', max_map
    ))
    HudBridge.notify(pdata.player, '指令：-buy <id> 购买起装 | -upgrade <safe_box|tactical_rig|armory_bench> 升级避难所 | -welfare 领低保')
    for _, entry in ipairs(ArmorAndThrowables.CAMP_SHOP.starter_gear) do
        if entry.unlock_map <= max_map then
            HudBridge.notify(pdata.player, string.format('  [%s] %s  价格：$%d', entry.kind, entry.id, math.floor(entry.price * disc)))
        end
    end
    HudBridge.notify(pdata.player, '--- 【本局商城加强道具（高难撤离必备）】---')
    for _, b in y3.util.sortPairs(ArmorAndThrowables.CAMP_SHOP.boosters) do
        HudBridge.notify(pdata.player, string.format('  [booster] %s (%s) $%d - %s', b.id, b.name, math.floor(b.price * disc), b.desc))
    end
end

---购买起装或本局加强道具并直接生效（-buy <id>）
---@param pdata table
---@param item_id string
---@return boolean
function CampShop.buy_item(pdata, item_id)
    local prof = pdata.profile
    if not prof then
        return false
    end
    local max_map = CampShop.get_max_unlocked_map(prof)
    local disc = get_discount(prof)

    -- 1. 优先检查商城本局加强道具（boosters）
    local bcfg = ArmorAndThrowables.CAMP_SHOP.boosters and ArmorAndThrowables.CAMP_SHOP.boosters[item_id]
    if bcfg then
        local price = math.floor(bcfg.price * disc)
        if (prof.cash or 0) < price then
            HudBridge.notify(pdata.player, string.format('营地美元不足（需要 $%d，当前 $%d）。', price, prof.cash or 0))
            return false
        end
        pdata.boosters = pdata.boosters or {}
        if pdata.boosters[item_id] and not bcfg.grant_forts and not bcfg.grant_items then
            HudBridge.notify(pdata.player, '本局已激活该加强道具，无需重复购买。')
            return false
        end
        local need_slots = (bcfg.grant_forts and #bcfg.grant_forts or 0) + (bcfg.grant_items and #bcfg.grant_items or 0)
        if need_slots > 0 and (#pdata.bag + need_slots) > pdata.bag_limit then
            HudBridge.notify(pdata.player, '背包空位不足，未扣款。')
            return false
        end
        prof.cash = prof.cash - price
        pdata.boosters[item_id] = true

        if bcfg.self_revive and bcfg.self_revive > 0 then
            pdata.self_revive_charges = (pdata.self_revive_charges or 0) + bcfg.self_revive
        end
        if bcfg.move_bonus and pdata.hero and pdata.hero:is_alive() then
            WeaponSystem.refresh_speed(pdata)
        end
        if bcfg.extra_filter and bcfg.extra_filter > 0 and (pdata.filter_left_sec or 0) > 0 then
            pdata.filter_left_sec = pdata.filter_left_sec + bcfg.extra_filter
        end
        if bcfg.grant_forts then
            for _, fid in ipairs(bcfg.grant_forts) do
                local fcfg = Fortifications.get(fid)
                if fcfg then
                    InventorySystem.add_item(pdata, { kind = 'fort', id = fcfg.id, value = fcfg.value })
                end
            end
        end
        if bcfg.grant_items then
            for _, cid in ipairs(bcfg.grant_items) do
                local ccfg = LootAndContracts.CONSUMABLES[cid]
                if ccfg then
                    InventorySystem.add_item(pdata, { kind = 'consumable', id = cid, value = ccfg.value })
                end
            end
        end

        ArchiveSystem.save_profile(pdata.player, prof)
        HudBridge.play_sfx_2d('ui_purchase', pdata.player)
        HudBridge.notify(pdata.player, string.format('|cFFFACC15【商城强化生效！】已购买 %s（-$%d，余额 $%d）|r',
            Rarity.format(bcfg.rarity, bcfg.name), price, prof.cash))
        return true
    end

    -- 2. 常规起装（枪/甲/工事/投掷物/维修耗材）
    for _, entry in ipairs(ArmorAndThrowables.CAMP_SHOP.starter_gear) do
        if entry.id == item_id then
            if entry.unlock_map > max_map then
                HudBridge.notify(pdata.player, string.format('需解锁图0%d后才能在军需处购买 %s。', entry.unlock_map, item_id))
                return false
            end
            local price = math.floor(entry.price * disc)
            if (prof.cash or 0) < price then
                HudBridge.notify(pdata.player, string.format('营地美元不足（需要 $%d，当前 $%d）。', price, prof.cash or 0))
                return false
            end

            if entry.kind == 'weapon' then
                if not WeaponSystem.equip(pdata, entry.id, nil, true) then return false end
            elseif entry.kind == 'armor' then
                if CampShop.equip_armor_fn then
                    CampShop.equip_armor_fn(pdata, entry.id)
                end
            elseif entry.kind == 'fort' then
                local fcfg = Fortifications.get(entry.id)
                if not InventorySystem.add_item(pdata, { kind = 'fort', id = entry.id, value = fcfg and fcfg.value or entry.price }) then return false end
            elseif entry.kind == 'consumable' then
                local ccfg = LootAndContracts.CONSUMABLES[entry.id]
                if not InventorySystem.add_item(pdata, { kind = 'consumable', id = entry.id, value = ccfg and ccfg.value or entry.price }) then return false end
            elseif entry.kind == 'throwable' then
                ThrowableSystem.add(pdata, entry.id, 2)
            end

            prof.cash = prof.cash - price
            ArchiveSystem.save_profile(pdata.player, prof)
            HudBridge.play_sfx_2d('ui_purchase', pdata.player)
            HudBridge.notify(pdata.player, string.format('|cFF4ADE80购买成功：%s（-$%d，余额 $%d）|r', entry.id, price, prof.cash))
            return true
        end
    end

    HudBridge.notify(pdata.player, '军需处未售卖该物品：' .. tostring(item_id))
    return false
end

---升级避难所永久设施（safe_box / tactical_rig[兼容 backpack] / armory_bench）
---@param pdata table
---@param upgrade_key string
---@return boolean
function CampShop.upgrade_hideout(pdata, upgrade_key)
    local prof = pdata.profile
    if upgrade_key == 'backpack' then
        upgrade_key = 'tactical_rig'
    end
    local ucfg = ArmorAndThrowables.CAMP_SHOP.upgrades[upgrade_key]
    if not prof or not ucfg then
        HudBridge.notify(pdata.player, '未知避难所设施，可选：safe_box / tactical_rig / armory_bench')
        return false
    end

    local cur_lv = 1
    if upgrade_key == 'safe_box' then
        cur_lv = (prof.safe_slots >= 6) and 3 or ((prof.safe_slots >= 4) and 2 or 1)
    elseif upgrade_key == 'tactical_rig' then
        cur_lv = prof.tactical_rig_level or 1
    elseif upgrade_key == 'armory_bench' then
        cur_lv = prof.armory_level or 1
    end

    local next_cfg = ucfg.levels[cur_lv + 1]
    if not next_cfg then
        HudBridge.notify(pdata.player, ucfg.name .. ' 已达满级！')
        return false
    end
    local cost = math.floor(next_cfg.cost * get_discount(prof))
    if (prof.cash or 0) < cost then
        HudBridge.notify(pdata.player, string.format('升级 %s Lv.%d 需要 $%d（当前 $%d）。',
            ucfg.name, next_cfg.level, cost, prof.cash or 0))
        return false
    end

    prof.cash = prof.cash - cost
    if upgrade_key == 'safe_box' then
        local delta = next_cfg.slots - (prof.safe_slots or 2)
        prof.safe_slots = next_cfg.slots
        pdata.safe_limit = (pdata.safe_limit or 2) + math.max(0, delta)
    elseif upgrade_key == 'tactical_rig' then
        prof.tactical_rig_level = next_cfg.level
        StashAndLoadout.recalc_bag_limit(pdata)
    elseif upgrade_key == 'armory_bench' then
        prof.armory_level = next_cfg.level
    end

    ArchiveSystem.save_profile(pdata.player, prof)
    HudBridge.play_sfx_2d('ui_purchase', pdata.player)
    HudBridge.notify(pdata.player, string.format('|cFFFACC15【避难所升级！】%s 升至 Lv.%d（余额 $%d）！|r',
        ucfg.name, next_cfg.level, prof.cash))
    return true
end

---破产免费低保包
---@param pdata table
function CampShop.claim_welfare_kit(pdata)
    if pdata.welfare_claimed then return false end
    local prof = pdata.profile or {}
    if (prof.cash or 0) >= 600 then
        HudBridge.notify(pdata.player, '你的营地资产超过 $600，暂不符合破产低保条件。')
        return false
    end
    pdata.welfare_claimed = true
    WeaponSystem.equip(pdata, 'glock19', 1, true)
    InventorySystem.add_ammo(pdata, 'pistol_smg', 90)
    InventorySystem.add_item(pdata, { kind = 'consumable', id = 'bandage', value = 0 })
    InventorySystem.add_item(pdata, { kind = 'consumable', id = 'bandage', value = 0 })
    HudBridge.notify(pdata.player, '|cFF4ADE80已领取【拾荒者低保包】：Glock 19 + 90发9mm + 2绷带，稳健发育再战！|r')
    return true
end

return CampShop
