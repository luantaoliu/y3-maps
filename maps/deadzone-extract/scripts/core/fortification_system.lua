--[[
    防线工事：部署、抢修、炮台射击与陷阱
    ================================================================
    kind 决定主动行为（炮台 / 铁丝网 / 陷阱 / EMP / 补给），查处理表执行。
    导电、漏电、殉爆、照明这些被动性质来自配置里的世界属性标签，
    由反应世界推导，这里不写。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Weapons = require(ROOT .. 'configs.weapons')
local RogueGear = require(ROOT .. 'configs.rogue_gear')
local Rarity             = require(ROOT .. 'configs.rarity')
local Fortifications     = require(ROOT .. 'configs.fortifications')
local LootAndContracts   = require(ROOT .. 'configs.loot_and_contracts')
local ArmorAndThrowables = require(ROOT .. 'configs.armor_and_throwables')
local GameBalance        = require(ROOT .. 'configs.game_balance')
local State              = require(ROOT .. 'scripts.core.state')
local Assets             = require(ROOT .. 'scripts.core.assets')
local City               = require(ROOT .. 'scripts.core.city')
local Combat             = require(ROOT .. 'scripts.core.combat')
local Channel            = require(ROOT .. 'scripts.core.channel')
local Tuning             = require(ROOT .. 'scripts.core.tuning')
local WorldSim           = require(ROOT .. 'scripts.core.world_sim')
local EventBus           = require(ROOT .. 'scripts.core.event_bus')
local HudBridge          = require(ROOT .. 'scripts.ui.hud_bridge')
local NoiseSystem        = require(ROOT .. 'scripts.core.noise_system')
local InventorySystem    = require(ROOT .. 'scripts.core.inventory_system')
local PlatformStore      = require(ROOT .. 'scripts.meta.platform_store')
local ThrowableSystem    = require(ROOT .. 'scripts.core.throwable_system')

local FortificationSystem = {}

local INTERACT_RANGE = 320
local REARM_COST = 25
local FREE_REPAIR_CD = 4

-- ============================================================================
-- 部署
-- ============================================================================

---各来源加成汇总后的工事属性
local function fort_stats(pdata, fcfg)
    local kit = pdata.boosters.fort_plating_kit and ArmorAndThrowables.CAMP_SHOP.boosters.fort_plating_kit or {}
    local mods, class = pdata.perk_mods, pdata.class_cfg or {}
    return {
        hp   = math.floor(fcfg.max_hp * (kit.fort_hp_mult or 1) * mods.fort_hp_mult * (class.fort_hp_mult or 1)),
        ammo = math.floor((fcfg.max_ammo or 0) * Tuning.final(pdata, 'turret_ammo', (kit.turret_ammo or 1) * mods.turret_ammo_mult)),
        dps  = (kit.turret_dps or 1) * mods.turret_dps_mult,
    }
end

---在场上立起一座工事
---@return table fdata
local function raise_fort(pdata, fcfg, unit, point)
    local stats = fort_stats(pdata, fcfg)
    unit:set_attr('最大生命', stats.hp)
    unit:set_hp(stats.hp)
    unit:set_attr('物理防御', fcfg.armor or 0)
    unit:add_tag('fortification')
    unit:add_tag('fort_' .. fcfg.kind)
    local fdata = {
        unit         = unit,
        point        = point,
        cfg          = fcfg,
        owner_pid    = pdata.player_id,
        ammo_left    = stats.ammo,
        max_ammo_cap = stats.ammo,
        dps_mult     = stats.dps,
        charges_left = fcfg.charges or 0,
        next_time    = 0,
    }
    State.fortifications[unit:get_id()] = fdata
    WorldSim.enlist_fort(fdata)
    return fdata
end

---救援机投下的临时防爆墙，加守第一轮可用一次
local function has_emergency_wall(pdata)
    local ext = State.extraction
    return ext.active and ext.stage == 'hold' and ext.emergency and ext.emergency[pdata.player_id] or false
end

---读条完成后才扣背包
---@param pdata table
---@param target_point Point?
---@param fort_id string?
---再架一件会不会超过全队上限
---@return string? reason
local function over_limit(fcfg)
    if not fcfg.solid then
        return nil
    end
    local turrets, solids = 0, 0
    for _, f in y3.util.sortPairs(State.fortifications) do
        if f and f.cfg.solid and f.unit:is_alive() then
            solids = solids + 1
            turrets = turrets + (f.cfg.kind == 'turret' and 1 or 0)
        end
    end
    local max_turrets, max_solids = GameBalance.build_limit(State.human_count)
    for _, member in ipairs(State.get_active_players()) do
        local bonus=RogueGear.passive(member,'turret_limit') or 0
        max_turrets,max_solids=max_turrets+bonus,max_solids+bonus
    end
    if fcfg.kind == 'turret' and turrets >= max_turrets then
        return string.format('全队炮台已达上限（%d 座）。', max_turrets)
    elseif solids >= max_solids then
        return string.format('全队实体工事已达上限（%d 件）。', max_solids)
    end
end

---@return boolean
function FortificationSystem.deploy_at_point(pdata, target_point, fort_id, selected)
    if not State.ready(pdata) or Channel.is_busy(pdata) then
        return false
    end
    local fcfg, item = InventorySystem.find_fort(pdata, fort_id, selected)
    local free = not fort_id and has_emergency_wall(pdata)
    if free then
        fcfg = Fortifications.get('wall_riot')
    end
    if not fcfg then
        HudBridge.notify(pdata.player, '背包里没有可部署的工事（炮台/防护墙/地雷/EMP塔）。')
        return false
    end

    local full = not free and over_limit(fcfg)
    if full then
        HudBridge.notify(pdata.player, full)
        return false
    end

    local here = pdata.hero:get_point()
    local face = pdata.hero:get_facing() or 0
    if target_point then
        face = here:get_angle_with(target_point)
    else
        local rad = math.rad(face)
        target_point = City.open_point(here:get_x() + math.cos(rad) * 180, here:get_y() + math.sin(rad) * 180)
    end

    local seconds = fcfg.deploy_time * Tuning.final(pdata, 'deploy') / (1+(pdata.growth and pdata.growth.engineering or 0))
    HudBridge.notify(pdata.player, string.format('正在架设 %s（%.1f 秒）...', Rarity.format(fcfg.rarity, fcfg.name), seconds))
    Channel.start(pdata, 'deploy', seconds, function(completed)
        local pos = free or InventorySystem.index_of(pdata, item)
        if not completed or not pos or (free and not has_emergency_wall(pdata)) then
            HudBridge.notify(pdata.player, '部署已中断，工事未消耗。')
            return
        end
        local unit = Assets.create_unit(pdata.player, fcfg.unit_id_key, target_point, face)
        if not unit then
            HudBridge.notify(pdata.player, '这里放不下工事。')
            return
        end
        if free then
            State.extraction.emergency[pdata.player_id] = nil
        else
            table.remove(pdata.bag, pos)
        end
        raise_fort(pdata, fcfg, unit, target_point)
        HudBridge.play_sfx_3d('fort_place', target_point, true)
        HudBridge.broadcast(string.format('%s 架设了 %s！', HudBridge.display_name(pdata), Rarity.format(fcfg.rarity, fcfg.name)))
        EventBus.emit('fort_deployed', { pdata = pdata, fort_id = fcfg.id })
    end, function()
        return pdata.hero:get_point():get_distance_with(target_point) <= 500
    end)
    return true
end

---@param pdata table
---@param fort_id string?
---@return boolean
function FortificationSystem.deploy_from_bag(pdata, fort_id, selected)
    return FortificationSystem.deploy_at_point(pdata, nil, fort_id, selected)
end

-- ============================================================================
-- 维护
-- ============================================================================

local function heal_fort(fdata, amount)
    local unit = fdata.unit
    unit:set_hp(math.min(unit:get_attr('最大生命'), unit:get_hp() + amount))
end

---范围抢修 + 补弹（战地工程师主动技）
---@return integer count
function FortificationSystem.rearm_and_repair_in_radius(_, center, radius, hp_ratio, ammo_ratio)
    local count = 0
    for _, fdata in y3.util.sortPairs(State.fortifications) do
        if fdata.unit:is_alive() and fdata.point:get_distance_with(center) <= radius then
            heal_fort(fdata, math.floor(fdata.unit:get_attr('最大生命') * hp_ratio))
            fdata.ammo_left = math.min(fdata.max_ammo_cap, fdata.ammo_left + math.floor(fdata.max_ammo_cap * ammo_ratio))
            count = count + 1
        end
    end
    if count > 0 then
        HudBridge.play_sfx_3d('fort_repair', center, true)
    end
    return count
end

local function dismantle(fdata)
    local uid = fdata.unit:get_id()
    State.world:remove(fdata.entity)
    State.fortifications[uid] = nil
    fdata.unit:remove()
end

---弹药箱：全口径补弹
local function use_supply(pdata, fdata)
    if fdata.charges_left <= 0 then
        return false
    end
    fdata.charges_left = fdata.charges_left - 1
    for ammo_id, acfg in y3.util.sortPairs(LootAndContracts.AMMO) do
        InventorySystem.add_ammo(pdata, ammo_id, math.floor(acfg.max_carry * fdata.cfg.refill_ratio))
    end
    HudBridge.play_sfx_3d('fort_repair', fdata.point, true)
    HudBridge.notify(pdata.player, string.format('从弹药箱补充了全口径备弹！（剩余 %d 次）', fdata.charges_left))
    if fdata.charges_left <= 0 then
        dismantle(fdata)
    end
    return true
end

---用自己的弹药给炮台补满弹链
local function rearm(pdata, fdata)
    local ammo = fdata.cfg.ammo_supply
    if not ammo or fdata.ammo_left >= fdata.max_ammo_cap or (pdata.ammo[ammo] or 0) < REARM_COST then
        return false
    end
    pdata.ammo[ammo] = pdata.ammo[ammo] - REARM_COST
    fdata.ammo_left = fdata.max_ammo_cap
    HudBridge.play_sfx_3d('fort_repair', fdata.point, true)
    HudBridge.notify(pdata.player, string.format('已为 %s 重新装满弹链（%d 发）！', fdata.cfg.name, fdata.max_ammo_cap))
    return true
end

---有焊修套件就瞬修，否则免费抢修一次（有冷却）
local function repair(pdata, fdata)
    if fdata.unit:get_hp() >= fdata.unit:get_attr('最大生命') * 0.95 then
        return false
    end
    local mult = (pdata.class_cfg and pdata.class_cfg.repair_mult or 1) * (1+(pdata.growth and pdata.growth.engineering or 0))
        * (1 + PlatformStore.perk(pdata.player, 'repair_bonus', 0))
    local kit = InventorySystem.find_consumable(pdata, 'repair_kit')
    local now = y3.game.current_game_run_time()
    local amount
    if kit then
        table.remove(pdata.bag, kit)
        local bench = ArmorAndThrowables.hideout_level('armory_bench', (pdata.profile or {}).armory_level)
        amount = math.floor(LootAndContracts.CONSUMABLES.repair_kit.repair * mult * (1 + bench.repair_bonus))
    else
        if now < (fdata.next_repair or 0) then
            return true
        end
        fdata.next_repair = now + FREE_REPAIR_CD
        amount = math.floor((fdata.cfg.repair_hp or 500) * mult)
    end
    heal_fort(fdata, amount)
    HudBridge.play_sfx_3d('fort_repair', fdata.point, true)
    HudBridge.notify(pdata.player, string.format('%s %s（+%d 耐久）。', kit and '消耗焊修套件修复' or '已抢修', fdata.cfg.name, amount))
    return true
end

---@return string?
function FortificationSystem.prompt(pdata)
    local here = pdata.hero:get_point()
    for _, fdata in y3.util.sortPairs(State.fortifications) do
        if fdata.unit:is_alive() and fdata.point:get_distance_with(here) <= INTERACT_RANGE then
            local cfg = fdata.cfg
            if fdata.charges_left and fdata.charges_left > 0 then
                return 'F 从' .. cfg.name .. '补弹'
            elseif cfg.ammo_supply and fdata.ammo_left < fdata.max_ammo_cap and (pdata.ammo[cfg.ammo_supply] or 0) >= REARM_COST then
                return 'F 给' .. cfg.name .. '装弹'
            elseif fdata.unit:get_hp() < fdata.unit:get_attr('最大生命') * 0.95 then
                return 'F 维修' .. cfg.name
            end
        end
    end
end

---F 键：弹药箱 > 炮台补弹 > 维修
---@return boolean
function FortificationSystem.interact_nearby(pdata)
    local here = pdata.hero:get_point()
    for _, fdata in y3.util.sortPairs(State.fortifications) do
        if fdata.unit:is_alive() and fdata.point:get_distance_with(here) <= INTERACT_RANGE
            and (use_supply(pdata, fdata) or rearm(pdata, fdata) or repair(pdata, fdata)) then
            return true
        end
    end
    return false
end

-- ============================================================================
-- 炮台
-- ============================================================================

local function turret_fire(fdata, now, dt, overdrive)
    local cfg, unit, point = fdata.cfg, fdata.unit, fdata.point
    local owner = y3.player.get_by_id(fdata.owner_pid)
    local pellets, pierce = cfg.pellets or 1, cfg.pierce or 1
    local builder = State.get_player(fdata.owner_pid)
    local range=cfg.range*(RogueGear.passive(builder,'turret_range') or 1)
    local rpm=cfg.rpm*(RogueGear.passive(builder,'turret_speed') or 1)
    local targets = Combat.visible_zombies(point, range, owner, math.max(pellets, pierce))
    if #targets == 0 then
        fdata.next_time = now + 0.2
        return false
    end
    local target_pt = targets[1].unit:get_point()
    local aim = point:get_angle_with(target_pt)
    unit:set_facing(aim, 0.05)
    if not overdrive then
        fdata.ammo_left = fdata.ammo_left - 1
    end
    fdata.next_time = math.max(now - dt, fdata.next_time) + 60.0 / (rpm * (overdrive and 1.5 or 1))

    HudBridge.play_sfx_3d(cfg.sfx_fire, point, false, unit:get_id())
    HudBridge.spawn_vfx(cfg.vfx_muzzle, unit, { angle = aim, time = 0.14 })
    NoiseSystem.emit(point, cfg.noise_radius, false, unit:get_id())

    local source = fdata.entity.source
    local boost = State.fort_covering(point, 'buff_radius')
    local dmg = cfg.damage * fdata.dps_mult * (boost and boost.turret_boost or 1)
    for i, zdata in ipairs(targets) do
        -- 霰弹炮台：主目标吃 3 颗弹丸，其余扇形目标各吃 1~2 颗
        local share = pellets > 1 and (i == 1 and 3 or (i <= 3 and 2 or 1)) or 1
        Combat.hit_zombie(zdata, dmg * share, {
            source = source, pen = cfg.armor_pen, channel = 'bullet', attacker = unit, common_attack = true,
        })
        if cfg.knockback and zdata.unit:is_alive() then
            State.world:shove(zdata.entity, aim, cfg.knockback, source)
        end
    end
    if cfg.on_hit then
        Combat.apply_on_hit(cfg.on_hit, target_pt, source, fdata.dps_mult)
    end
    if RogueGear.passive(builder, 'inherit_on_hit') then
        local slot = builder.weapons[builder.active_slot]
        local gun = slot and RogueGear.unique(slot.unique_id)
        local effect = gun and gun.on_hit or slot and Weapons.get(slot.weapon_id).on_hit
        if effect then Combat.gun_effect(effect, targets[1], target_pt, source, fdata.dps_mult) end
    end
    if fdata.ammo_left <= 0 then
        HudBridge.broadcast(string.format('|cFFFFC107%s 弹药已耗尽！请靠近按 F 补充弹链！|r', cfg.name))
    end
    return true
end

local function update_turret(fdata, now, dt)
    local owner = State.get_player(fdata.owner_pid)
    local overdrive = owner and owner.skill_buff_id == 'turret_overdrive' and now < owner.skill_buff_until
    for _ = 1, 2 do
        if (fdata.ammo_left <= 0 and not overdrive) or now < fdata.next_time or not turret_fire(fdata, now, dt, overdrive) then
            return
        end
    end
end

-- ============================================================================
-- 其他工事的周期行为
-- ============================================================================

---@type table<string, fun(fdata: table, now: number)>
local BEHAVIORS = {}

local function each_zombie(fdata, radius, fn)
    State.world:each_entity(fdata.point:get_x(), fdata.point:get_y(), radius, function(e)
        if e.zdata and e.zdata.unit:is_alive() then
            return fn(e.zdata)
        end
    end)
end

function BEHAVIORS.barrier(fdata)
    local cfg = fdata.cfg
    local caught = {}
    each_zombie(fdata, cfg.slow_radius, function(zdata)
        caught[#caught + 1] = zdata
    end)
    for _, zdata in ipairs(caught) do
        Combat.slow_zombie(zdata, cfg.slow_ratio, 1.0)
        Combat.hit_zombie(zdata, cfg.bleed_dps * GameBalance.TICKS.trap_loop_sec, {
            source = fdata.entity.source, pen = 0.5, channel = 'bleed', attacker = fdata.unit,
        })
    end
end

function BEHAVIORS.emp(fdata, now)
    if now < fdata.next_time then
        return
    end
    local cfg = fdata.cfg
    local hit = false
    each_zombie(fdata, cfg.pulse_radius, function(zdata)
        hit = true
        Combat.slow_zombie(zdata, cfg.slow_ratio, 3.0)
        if not zdata.cfg.is_boss then
            Combat.stun_zombie(zdata, cfg.stun_sec)
        end
    end)
    if hit then
        fdata.next_time = now + cfg.pulse_interval
        HudBridge.play_sfx_3d(cfg.sfx_fire, fdata.point, true)
        HudBridge.spawn_vfx(cfg.vfx_muzzle, fdata.point, { scale = 1.5, time = 0.8 })
    end
end

function BEHAVIORS.trap(fdata)
    local tripped = false
    each_zombie(fdata, fdata.cfg.trigger_rad, function()
        tripped = true
        return true
    end)
    if not tripped then
        return
    end
    local source, point = fdata.entity.source, fdata.point
    fdata.entity.payload_spent = true -- 主动引爆，不再触发损毁载荷
    dismantle(fdata)
    WorldSim.burst(fdata.cfg.burst, point, { source = source, scale = ThrowableSystem.get_explosive_mult(source.pdata) })
end

---清理被拆毁的工事，并放出它们的损毁载荷
local function sweep_destroyed()
    for uid, fdata in y3.util.sortPairs(State.fortifications) do
        if not fdata.unit:is_exist() or not fdata.unit:is_alive() then
            State.fortifications[uid] = nil
            WorldSim.rupture(fdata.entity, fdata.point, fdata.entity.source)
            State.world:remove(fdata.entity)
        end
    end
end

---感染者拆工事的快慢由种类决定，只作用于普通攻击，技能伤害已在配置里单独给出
local function start_wall_damage()
    y3.game:event('单位-受到伤害前', function(_, data)
        local source = data.is_normal_hit and data.source_unit
        local zdata = source and State.zombies[source:get_id()]
        if zdata and data.damage_instance and State.fortifications[(data.target_unit or data.unit):get_id()] then
            local inst = data.damage_instance
            inst:set_damage(inst:get_damage() * (zdata.cfg.wall_dmg_mult or 1))
        end
    end)
end

function FortificationSystem.start()
    start_wall_damage()
    local turret_dt = GameBalance.TICKS.turret_loop_sec
    y3.ltimer.loop(turret_dt, function()
        if not State.started or State.ended then
            return
        end
        sweep_destroyed()
        local now = y3.game.current_game_run_time()
        for _, fdata in y3.util.sortPairs(State.fortifications) do
            if fdata.cfg.kind == 'turret' then
                update_turret(fdata, now, turret_dt)
            end
        end
    end)

    y3.ltimer.loop(GameBalance.TICKS.trap_loop_sec, function()
        if not State.started or State.ended then
            return
        end
        local now = y3.game.current_game_run_time()
        for _, fdata in y3.util.sortPairs(State.fortifications) do
            local behave = BEHAVIORS[fdata.cfg.kind]
            if behave and fdata.unit:is_alive() then
                behave(fdata, now)
            end
        end
    end)
end

return FortificationSystem
