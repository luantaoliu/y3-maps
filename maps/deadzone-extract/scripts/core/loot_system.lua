--[[
    物资搜索与多地图动态分层出货系统（Loot System v1.4）
    ================================================================
    v1.4 核心升级：
    1. 全面接通 8 词缀与摸金天赋/强化卡爆率：blood_moon (+25% 大红)、heavy_patrol/shadow_hunters (+20% 估值)、
       ammo_shortage (-25% 弹药 / +35% 大红)、scavenger 天赋 (+5%/级高阶与大红率)、scavenger_luck (+30%)。
    2. 搜到的地图专属道具（诱饵弹/滤芯/强心剂）与枪械配件改为存入背包，不再原地误引爆或无提醒顶掉旧配件！
    3. 接入暗影斥候 (-30% 搜箱耗时) 与平台【小队战术支援官】(-10% 全队搜箱耗时) 光环。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Rarity             = require(ROOT .. 'configs.rarity')
local Weapons            = require(ROOT .. 'configs.weapons')
local Fortifications     = require(ROOT .. 'configs.fortifications')
local LootAndContracts   = require(ROOT .. 'configs.loot_and_contracts')
local ArmorAndThrowables = require(ROOT .. 'configs.armor_and_throwables')
local TacticalDepth      = require(ROOT .. 'configs.tactical_depth')
local MapZones           = require(ROOT .. 'configs.map_zones')
local MapsRoster         = require(ROOT .. 'configs.maps_roster')
local GameBalance        = require(ROOT .. 'configs.game_balance')
local State              = require(ROOT .. 'scripts.core.state')
local EventBus           = require(ROOT .. 'scripts.core.event_bus')
local HudBridge          = require(ROOT .. 'scripts.ui.hud_bridge')
local InventorySystem    = require(ROOT .. 'scripts.core.inventory_system')
local WeaponSystem       = require(ROOT .. 'scripts.core.weapon_system')
local ArmorSystem        = require(ROOT .. 'scripts.core.armor_system')
local ThrowableSystem    = require(ROOT .. 'scripts.core.throwable_system')
local MapMechanics       = require(ROOT .. 'scripts.core.map_mechanics')
local PlatformStore      = require(ROOT .. 'scripts.meta.platform_store')

local LootSystem = {}

LootSystem.on_crate_searched = nil

local function weighted_pick(weight_map)
    local total = 0
    for _, w in y3.util.sortPairs(weight_map) do
        total = total + w
    end
    if total <= 0 then
        return 'rare'
    end
    local roll = math.random() * total
    local acc = 0
    for k, w in y3.util.sortPairs(weight_map) do
        acc = acc + w
        if roll <= acc then
            return k
        end
    end
    return 'common'
end

---按当前战区地图过滤可用枪械池（按品质）
---@param map_cfg table
---@param rarity_id string
---@return string[]
local function get_allowed_guns(map_cfg, rarity_id)
    local pool = Weapons.BY_RARITY[rarity_id] or {}
    local filtered = {}
    for _, gid in ipairs(pool) do
        local wcfg = Weapons.get(gid)
        if wcfg and MapsRoster.is_weapon_allowed(map_cfg, wcfg) then
            filtered[#filtered + 1] = gid
        end
    end
    return filtered
end

---计算全队是否享有平台【小队战术支援官】搜箱提速光环
local function get_squad_search_mult()
    for _, ally in ipairs(State.get_active_players()) do
        if ally.player and PlatformStore.has_sku(ally.player, 'squad_logistics') then
            return 0.90
        end
    end
    return 1.0
end

---为玩家生成一次完整的物资箱掉落（结合区域 + 地图 + 难度 + 8 词缀 + 摸金直觉/强化卡）
---@param pdata table
---@param zone_id string
local function grant_crate_loot(pdata, zone_id)
    local map_cfg = State.current_map_cfg or MapsRoster.get(1)
    local ztbl = LootAndContracts.ZONE_LOOT_TABLES[zone_id] or LootAndContracts.ZONE_LOOT_TABLES.green
    local player = pdata.player
    local pt = pdata.hero:get_point()
    local muts = State.active_mutators or {}

    local val_mult = ((map_cfg.rules and map_cfg.rules.loot_value_mult) or 1.0)
        * (State.difficulty_cfg and State.difficulty_cfg.loot_mult or 1.0)
        * (State.game_mode_cfg and State.game_mode_cfg.loot_mult or 1.0)
    if muts.heavy_patrol then val_mult = val_mult * 1.20 end
    if muts.shadow_hunters then val_mult = val_mult * 1.20 end

    local scav_lv = (pdata.profile and pdata.profile.talents and pdata.profile.talents.scavenger) or 0
    local perk_luck = (pdata.perk_mods and pdata.perk_mods.luck_bonus) or 0
    local luck_mult = 1.0 + scav_lv * 0.05 + perk_luck

    local red_mult = ((map_cfg.rules and map_cfg.rules.red_loot_mult) or 1.0)
        * (State.difficulty_cfg and State.difficulty_cfg.red_mult or 1.0)
        * luck_mult
    if muts.blood_moon then red_mult = red_mult * 1.25 end
    if muts.ammo_shortage then red_mult = red_mult * 1.35 end

    -- 1. 必给一份弹药（受【弹药紧缺】词缀 0.75x 约束），并概率顺带掉投掷物
    local ammo_keys = { 'pistol_smg', 'rifle_556', 'rifle_762', 'shotgun_12g', 'sniper_heavy' }
    local pick_ammo = ammo_keys[math.random(1, zone_id == 'green' and 4 or 5)]
    local acfg = LootAndContracts.AMMO[pick_ammo]
    local ammo_qty = math.max(1, math.floor(acfg.pack_amount * (muts.ammo_shortage and 0.75 or 1.0)))
    local added = InventorySystem.add_ammo(pdata, pick_ammo, ammo_qty)
    if added > 0 then
        HudBridge.notify(player, string.format('搜到弹药：%s +%d', acfg.name, added))
    end

    if math.random() < GameBalance.INTERACTION.throwable_drop_rate then
        local tpool = {}
        for tid in y3.util.sortPairs(ArmorAndThrowables.THROWABLES) do
            if MapsRoster.is_throwable_allowed(map_cfg, tid) then
                tpool[#tpool + 1] = tid
            end
        end
        if #tpool > 0 then
            local tid = tpool[math.random(1, #tpool)]
            local tcfg = ArmorAndThrowables.get_throwable(tid)
            ThrowableSystem.add(pdata, tid, 1)
            HudBridge.notify(player, '顺手摸到投掷物：' .. Rarity.format(tcfg.rarity, tcfg.name))
        end
    end

    -- 1.5 概率掉当前地图专属道具或枪械战术配件（改为存入背包，由玩家自主按 U / -attach 使用！）
    if map_cfg.exclusive_gadgets and #map_cfg.exclusive_gadgets > 0 and math.random() < 0.28 then
        local gid = map_cfg.exclusive_gadgets[math.random(1, #map_cfg.exclusive_gadgets)]
        local gcfg = TacticalDepth.get_gadget(gid)
        if gcfg then
            if gid == 'thermal_goggles' and not pdata.has_thermal then
                MapMechanics.use_gadget(pdata, gid)
            else
                if InventorySystem.add_item(pdata, { kind = 'gadget', id = gid, value = gcfg.value }) then
                    HudBridge.notify(player, '搜到战区专属道具（按 U 或 -use 格号使用）：' .. Rarity.format(gcfg.rarity, gcfg.name))
                end
            end
        end
    elseif math.random() < 0.22 then
        local att_keys = {}
        for ak in y3.util.sortPairs(TacticalDepth.ATTACHMENTS) do
            att_keys[#att_keys + 1] = ak
        end
        if #att_keys > 0 then
            local aid = att_keys[math.random(1, #att_keys)]
            local att_cfg = TacticalDepth.get_attachment(aid)
            if att_cfg and InventorySystem.add_item(pdata, { kind = 'attachment', id = aid, value = att_cfg.value }) then
                HudBridge.notify(player, '搜到枪械战术配件（-attach 格号安装）：' .. Rarity.format(att_cfg.rarity, att_cfg.name))
            end
        end
    end

    -- 2. 检查是否摸出“大红”镇馆之宝
    if math.random() < ((ztbl.red_chance or 0.01) * red_mult) then
        local red_ids = { 'cipher_drive', 'perfect_serum' }
        local rid = red_ids[math.random(1, #red_ids)]
        local vcfg = LootAndContracts.VALUABLES[rid]
        local final_val = math.floor(vcfg.value * val_mult)
        InventorySystem.add_item(pdata, { kind = 'valuable', id = rid, value = final_val })
        HudBridge.play_sfx_2d('loot_red_drop', nil)
        HudBridge.spawn_vfx('loot_red_beam', pt, { scale = 1.6, time = 4.0 })
        HudBridge.broadcast(string.format(
            '|cFFEF4444【大红出货！】%s 在 %s 摸出了 %s（估值 $%d）！|r',
            HudBridge.display_name(pdata), map_cfg.name, Rarity.format('red_loot', vcfg.name), final_val
        ))
        return
    end

    -- 3. 分支掉落：枪械 / 工事 / 护甲 / 高价变现物
    local roll = math.random()
    if roll < ztbl.weapon_chance then
        local eff_weights = {}
        for rid, w in y3.util.sortPairs(ztbl.weapon_rarity_weights) do
            if w > 0 and #get_allowed_guns(map_cfg, rid) > 0 then
                local boost = (rid == 'epic' or rid == 'legendary' or rid == 'rare') and luck_mult or 1.0
                eff_weights[rid] = w * boost
            end
        end
        local rarity_id = weighted_pick(eff_weights)
        local gun_pool = get_allowed_guns(map_cfg, rarity_id)
        if #gun_pool > 0 then
            local gun_id = gun_pool[math.random(1, #gun_pool)]
            local wcfg = Weapons.get(gun_id)
            if wcfg then
                if not pdata.weapons[2] or pdata.weapons[2].loan then
                    WeaponSystem.equip(pdata, gun_id, 2, true)
                else
                    InventorySystem.add_item(pdata, { kind = 'weapon', id = gun_id, value = math.floor(wcfg.value * val_mult) })
                    HudBridge.notify(player, '搜到枪械（-bag 查看，-equip 格号换装）：' .. Rarity.format(wcfg.rarity, wcfg.cn_name))
                end
            end
        end

    elseif roll < (ztbl.weapon_chance + ztbl.fort_chance) then
        local fpool = {}
        for _, fid in ipairs(ztbl.fort_pool) do
            local fcfg = Fortifications.get(fid)
            if fcfg and MapsRoster.is_fort_allowed(map_cfg, fid, fcfg) then
                fpool[#fpool + 1] = fid
            end
        end
        if #fpool > 0 then
            local fort_id = fpool[math.random(1, #fpool)]
            local fcfg = Fortifications.get(fort_id)
            if fcfg then
                InventorySystem.add_item(pdata, { kind = 'fort', id = fort_id, value = math.floor(fcfg.value * val_mult) })
                HudBridge.notify(player, '搜到撤离防线工事：' .. Rarity.format(fcfg.rarity, fcfg.name))
            end
        end

    elseif roll < (ztbl.weapon_chance + ztbl.fort_chance + GameBalance.INTERACTION.armor_drop_slice) then
        local apool = {}
        for aid in y3.util.sortPairs(ArmorAndThrowables.ARMORS) do
            if MapsRoster.is_armor_allowed(map_cfg, aid) then
                apool[#apool + 1] = aid
            end
        end
        if #apool > 0 then
            local aid = apool[math.random(1, #apool)]
            local acfg = ArmorAndThrowables.get_armor(aid)
            if not pdata.armor then
                ArmorSystem.equip(pdata, aid)
            else
                local cur_cfg = ArmorAndThrowables.get_armor(pdata.armor.id)
                if cur_cfg and acfg.damage_reduce > cur_cfg.damage_reduce then
                    ArmorSystem.equip(pdata, aid)
                else
                    InventorySystem.add_item(pdata, { kind = 'armor', id = aid, value = math.floor(acfg.value * val_mult) })
                    HudBridge.notify(player, '搜到备用护甲：' .. Rarity.format(acfg.rarity, acfg.name))
                end
            end
        end

    else
        -- 变现战利品 + 医疗/防弹插板/焊修套件
        local vid = ztbl.valuable_pool[math.random(1, #ztbl.valuable_pool)]
        local vcfg = LootAndContracts.VALUABLES[vid]
        if vcfg then
            local final_val = math.floor(vcfg.value * val_mult)
            InventorySystem.add_item(pdata, { kind = 'valuable', id = vid, value = final_val })
            HudBridge.notify(player, string.format('搜到物资：%s（$%d）', Rarity.format(vcfg.rarity, vcfg.name), final_val))
        end
        local extra_roll = math.random()
        if extra_roll < 0.35 then
            local cid = (zone_id == 'green') and 'bandage' or 'medkit'
            local ccfg = LootAndContracts.CONSUMABLES[cid]
            InventorySystem.add_item(pdata, { kind = 'consumable', id = cid, value = ccfg.value })
        elseif extra_roll < 0.52 then
            local cid = (math.random() < 0.55) and 'armor_plate' or 'repair_kit'
            local ccfg = LootAndContracts.CONSUMABLES[cid]
            InventorySystem.add_item(pdata, { kind = 'consumable', id = cid, value = ccfg.value })
            HudBridge.notify(player, '附带搜到：' .. Rarity.format(ccfg.rarity, ccfg.name))
        end
    end
end

---开始一次搜索读条
---@param pdata table
---@return boolean
function LootSystem.start_search(pdata, box, consume)
    local now = y3.game.current_game_run_time()
    if not box or box.searcher or not State.ready(pdata) or now < pdata.busy_until then return false end
    if #pdata.bag >= pdata.bag_limit then
        HudBridge.notify(pdata.player, '请先腾出一格。-bag 查看，-safe 格号保管贵重品，-drop 格号丢弃。')
        return false
    end
    local function nearby()
        return box.unit:is_alive() and pdata.hero:get_point():get_distance_with(box.unit:get_point())
            <= GameBalance.INTERACTION.interact_radius
    end
    if not nearby() then return false end
    local pt, zone_id = box.unit:get_point(), box.zone_id
    box.searcher = pdata
    pdata.search_box = box
    local ztbl = LootAndContracts.ZONE_LOOT_TABLES[zone_id] or LootAndContracts.ZONE_LOOT_TABLES.green
    local mode_speed = (State.game_mode_cfg and State.game_mode_cfg.search_speed) or 1.0
    local perk_speed = (pdata.perk_mods and pdata.perk_mods.search_speed_mult) or 1.0
    local class_speed = (pdata.class_cfg and pdata.class_cfg.search_speed_mult) or 1.0
    local squad_speed = get_squad_search_mult()
    local actual_search = math.max(0.5, ztbl.search_time * mode_speed * perk_speed * class_speed * squad_speed)

    pdata.busy_until  = now + actual_search
    pdata.busy_action = 'search'
    pdata.hero:stop()
    HudBridge.play_sfx_3d('loot_open', pt, false, pdata.player_id)
    HudBridge.notify(pdata.player, string.format(
        '正在搜索【%s】物资箱（%.1f 秒，读条期间无法开火，请队友掩护）...',
        MapZones.ZONES[zone_id].name, actual_search
    ))

    local finish = pdata.busy_until
    y3.ltimer.loop(0.1, function(timer)
        local t = y3.game.current_game_run_time()
        local valid = State.ready(pdata) and pdata.search_box == box and pdata.busy_action == 'search'
            and t >= pdata.pinned_until and nearby()
        if valid and t < finish then return end
        timer:remove()
        box.searcher = nil
        if pdata.search_box == box then
            pdata.search_box = nil
            if pdata.busy_action == 'search' then
                pdata.busy_action, pdata.busy_until = nil, 0
            end
        end
        if not valid then
            if State.ready(pdata) then HudBridge.notify(pdata.player, '搜索中断，箱子仍可开启。') end
            return
        end
        if #pdata.bag >= pdata.bag_limit then
            HudBridge.notify(pdata.player, '背包已满，箱子仍可开启。')
            return
        end
        consume()
        grant_crate_loot(pdata, zone_id)
        EventBus.emit('crate_searched', { pdata = pdata, zone_id = zone_id })
    end)
    return true
end

return LootSystem
