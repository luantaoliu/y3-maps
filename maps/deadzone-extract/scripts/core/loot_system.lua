--[[
    搜箱：读条 → 一次性出货 → 发放
    ================================================================
    出什么由 loot_roller 计算，这里负责汇总加成、读条和把东西交到玩家手里。
    开箱读条结束即得，不做逐件检视。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Generator = require(ROOT .. 'scripts.core.loot_generator')
local Patterns = require(ROOT .. 'configs.rogue_affixes')
local Affix = require(ROOT .. 'scripts.core.affix_generator')
local RogueGear = require(ROOT .. 'configs.rogue_gear')
local MetaUnlocks        = require(ROOT .. 'configs.meta_unlocks')
local Rarity             = require(ROOT .. 'configs.rarity')
local Weapons            = require(ROOT .. 'configs.weapons')
local Fortifications     = require(ROOT .. 'configs.fortifications')
local LootAndContracts   = require(ROOT .. 'configs.loot_and_contracts')
local ArmorAndThrowables = require(ROOT .. 'configs.armor_and_throwables')
local TacticalDepth      = require(ROOT .. 'configs.tactical_depth')
local MapZones           = require(ROOT .. 'configs.map_zones')
local GameBalance        = require(ROOT .. 'configs.game_balance')
local State              = require(ROOT .. 'scripts.core.state')
local Tuning             = require(ROOT .. 'scripts.core.tuning')
local Channel            = require(ROOT .. 'scripts.core.channel')
local LootRoller         = require(ROOT .. 'scripts.core.loot_roller')
local EventBus           = require(ROOT .. 'scripts.core.event_bus')
local HudBridge          = require(ROOT .. 'scripts.ui.hud_bridge')
local InventorySystem    = require(ROOT .. 'scripts.core.inventory_system')
local WeaponSystem       = require(ROOT .. 'scripts.core.weapon_system')
local ArmorSystem        = require(ROOT .. 'scripts.core.armor_system')
local ThrowableSystem    = require(ROOT .. 'scripts.core.throwable_system')
local MapMechanics       = require(ROOT .. 'scripts.core.map_mechanics')
local PlatformStore      = require(ROOT .. 'scripts.meta.platform_store')

local LootSystem = {}

---小队正在使用的口径，弹药掉落向它们倾斜
---@return table<string, boolean>
function LootSystem.squad_calibers()
    local set = {}
    for _, pdata in ipairs(State.get_active_players()) do
        for slot = 1, 2 do
            local gun = pdata.weapons[slot]
            if gun then
                set[Weapons.get(gun.weapon_id).ammo_type] = true
            end
        end
    end
    return set
end

---@param pdata table
---@return table
function LootSystem.context(pdata)
    local map_cfg = State.current_map_cfg
    return {
        map_cfg    = map_cfg,
        equipment_only = not State.uses_cash(),
        luck       = 1 + MetaUnlocks.talent_bonus(pdata.profile, 'scavenger') + pdata.perk_mods.luck_bonus,
        red_mult   = State.difficulty_cfg.red_mult * State.mutator_mult('red_bonus'),
        value_mult = map_cfg.rules.loot_value_mult * State.difficulty_cfg.loot_mult * State.game_mode_cfg.loot_mult
            * State.mutator_mult('loot_bonus'),
        ammo_mult  = map_cfg.sensitivity.loose_ammo * State.mutator_mult('ammo_drop_mult') * Tuning.mult(pdata, 'crate_ammo'),
        calibers   = LootSystem.squad_calibers(),
        pity       = pdata.loot_pity,
    }
end

-- ============================================================================
-- 发放：按掉落 kind 查处理表
-- ============================================================================

---@type table<string, fun(pdata: table, drop: table)>
local GRANT = {}

local function to_bag(pdata, drop, name, rarity, hint)
    if InventorySystem.add_item(pdata, { kind = drop.kind, id = drop.id, value = drop.value, mod=drop.mod }) then
        if pdata.rogue then
            HudBridge.notify(pdata.player, '搜到 ' .. Rarity.format(rarity, name) .. (hint or ''))
            return
        end
        HudBridge.notify(pdata.player, string.format('搜到 %s（$%d）%s', Rarity.format(rarity, name), drop.value, hint or ''))
    end
end

function GRANT.ammo(pdata, drop)
    local added = InventorySystem.add_ammo(pdata, drop.id, drop.amount)
    if added > 0 then
        HudBridge.notify(pdata.player, string.format('搜到弹药：%s +%d', LootAndContracts.AMMO[drop.id].name, added))
    end
end

function GRANT.throwable(pdata, drop)
    local cfg = ArmorAndThrowables.get_throwable(drop.id)
    ThrowableSystem.add(pdata, drop.id, drop.amount)
    HudBridge.notify(pdata.player, '搜到投掷物：' .. Rarity.format(cfg.rarity, cfg.name))
end

function GRANT.gadget(pdata, drop)
    local cfg = TacticalDepth.get_gadget(drop.id)
    if cfg.auto_wear and not pdata.has_thermal then
        MapMechanics.use_gadget(pdata, drop.id)
    else
        to_bag(pdata, drop, cfg.name, cfg.rarity, ' 按 U 使用')
    end
end

function GRANT.attachment(pdata, drop)
    local cfg = TacticalDepth.get_attachment(drop.id)
    to_bag(pdata, drop, cfg.name, cfg.rarity, ' -attach 格号安装')
end

function GRANT.weapon(pdata, drop)
    local cfg = Weapons.get(drop.id)
    if not pdata.weapons[2] or pdata.weapons[2].loan then
        if WeaponSystem.equip(pdata, drop.id, 2, true) then
            pdata.weapons[2].mod=drop.mod
            WeaponSystem.refresh_speed(pdata)
        else
            to_bag(pdata, drop, cfg.cn_name, cfg.rarity, ' -equip 格号换装')
        end
    else
        to_bag(pdata, drop, cfg.cn_name, cfg.rarity, ' -equip 格号换装')
    end
end

function GRANT.fort(pdata, drop)
    local cfg = Fortifications.get(drop.id)
    to_bag(pdata, drop, cfg.name, cfg.rarity)
end

function GRANT.armor(pdata, drop)
    local cfg = ArmorAndThrowables.get_armor(drop.id)
    local worn = pdata.armor and ArmorAndThrowables.get_armor(pdata.armor.id)
    if not pdata.rogue and (not worn or cfg.damage_reduce > worn.damage_reduce) then
        ArmorSystem.equip(pdata, drop.id)
    else
        to_bag(pdata, drop, cfg.name, cfg.rarity)
    end
end

function GRANT.valuable(pdata, drop)
    if pdata.rogue then return end
    local cfg = LootAndContracts.VALUABLES[drop.id]
    to_bag(pdata, drop, cfg.name, cfg.rarity)
    if drop.red then
        HudBridge.play_sfx_2d('loot_red_drop', nil)
        HudBridge.spawn_vfx('loot_red_beam', pdata.hero:get_point(), { scale = 1.6, time = 4.0 })
        HudBridge.broadcast(string.format('|cFFEF4444【大红出货】%s 摸出了 %s（估值 $%d）！|r',
            HudBridge.display_name(pdata), Rarity.format('red_loot', cfg.name), drop.value))
    end
end

function GRANT.consumable(pdata, drop)
    local cfg = LootAndContracts.CONSUMABLES[drop.id]
    to_bag(pdata, drop, cfg.name, cfg.rarity)
end

---@param pdata table
---@param drops table[]
function LootSystem.grant(pdata, drops, rng)
    for _, drop in ipairs(drops) do
        if pdata.rogue and drop.mod==nil and (drop.kind=='weapon' or drop.kind=='armor') then
            local base=drop.kind=='weapon' and Weapons.get(drop.id) or ArmorAndThrowables.get_armor(drop.id)
            if Patterns.tiers[base.rarity] then
                drop=setmetatable({mod=Affix.generate(drop.kind,base.rarity,Generator.random_source(rng))},{__index=drop})
            end
        end
        GRANT[drop.kind](pdata, drop)
    end
end

-- ============================================================================
-- 读条
-- ============================================================================

local function squad_search_mult()
    local best = 1
    for _, ally in ipairs(State.get_active_players()) do
        best = math.min(best, PlatformStore.perk(ally.player, 'squad_search_mult', 1))
    end
    return best
end

---@param pdata table
---@param zone_id string
---@return number
function LootSystem.search_seconds(pdata, zone_id)
    local base = LootAndContracts.ZONE_LOOT_TABLES[zone_id].search_time * State.game_mode_cfg.search_speed
    return math.max(0.5, base / (1+(pdata.growth and pdata.growth.search or 0)) / (RogueGear.passive(pdata,'search') or 1) * Tuning.final(pdata, 'interact',
        pdata.perk_mods.search_speed_mult * ((pdata.class_cfg and pdata.class_cfg.search_speed_mult) or 1) * squad_search_mult()))
end

---@param pdata table
---@param box table { point, zone_id, theme, rng, gone? }
---@param consume fun()
---@return boolean
function LootSystem.start_search(pdata, box, consume)
    if box.searcher or not State.ready(pdata) or Channel.is_busy(pdata) then
        return false
    end
    if #pdata.bag >= pdata.bag_limit then
        HudBridge.notify(pdata.player, '请先腾出一格。-bag 查看，-safe 格号保管贵重品，-drop 格号丢弃。')
        return false
    end
    local function nearby()
        return not box.gone and pdata.hero:get_point():get_distance_with(box.point) <= GameBalance.INTERACTION.interact_radius
    end
    if not nearby() then
        return false
    end
    local seconds = LootSystem.search_seconds(pdata, box.zone_id)
    box.searcher = pdata
    pdata.hero:stop()
    HudBridge.play_sfx_3d('loot_open', box.point, false, pdata.player_id)
    HudBridge.notify(pdata.player, string.format('正在打开%s的%s（%.1f 秒，期间无法开火）...',
        MapZones.ZONES[box.zone_id].name, LootAndContracts.THEMES[box.theme].name, seconds))
    Channel.start(pdata, 'search', seconds, function(completed)
        box.searcher = nil
        if not completed or #pdata.bag >= pdata.bag_limit then
            if State.ready(pdata) then
                HudBridge.notify(pdata.player, completed and '背包已满，箱子仍可开启。' or '搜索中断，箱子仍可开启。')
            end
            return
        end
        consume()
        local drops, high = LootRoller.roll_box(box, LootSystem.context(pdata))
        pdata.loot_pity = high and 0 or pdata.loot_pity + 1
        LootSystem.grant(pdata, drops,box.rng)
        EventBus.emit('crate_searched', { pdata = pdata, zone_id = box.zone_id })
    end, nearby)
    return true
end

return LootSystem
