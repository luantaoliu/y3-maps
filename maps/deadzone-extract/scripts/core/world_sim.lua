--[[
    理化世界与对局的接线层
    ================================================================
    把玩家、感染者、工事、街边物件登记成反应世界里的实体，
    并把反应世界的输出（伤害、位移、声响、表现）送回各系统。
    这里只搬运数据，不写任何反应规则。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local RogueGear = require(ROOT .. 'configs.rogue_gear')
local WorldLaws     = require(ROOT .. 'configs.world_laws')
local WorldCues     = require(ROOT .. 'configs.world_cues')
local ReactionWorld = require(ROOT .. 'shared.scripts.world.reaction_world')
local State         = require(ROOT .. 'scripts.core.state')
local City          = require(ROOT .. 'scripts.core.city')
local Combat        = require(ROOT .. 'scripts.core.combat')
local Tuning        = require(ROOT .. 'scripts.core.tuning')
local HudBridge     = require(ROOT .. 'scripts.ui.hud_bridge')
local NoiseSystem   = require(ROOT .. 'scripts.core.noise_system')
local HeatSystem    = require(ROOT .. 'scripts.core.heat_system')

local WorldSim = {
    TICK = 0.2,
    on_player_mobility = nil, -- 由 main.lua 注入，避免依赖武器系统
    on_breach          = nil, -- 有墙被炸开
}

local patch_fx = {} -- { patch = 介质片, fx = 特效句柄 }，介质提前消失时一起移除

local function to_point(x, y)
    return y3.point.create(x, y, 0)
end

local function unit_locator(unit)
    return function()
        if not unit:is_exist() or not unit:is_alive() then
            return nil
        end
        local p = unit:get_point()
        return p:get_x(), p:get_y()
    end
end

local function unit_placer(unit)
    return function(x, y)
        unit:set_point(to_point(x, y), true)
    end
end

-- ============================================================================
-- 世界输出端口
-- ============================================================================

local function present(name, x, y, opts)
    local cue = WorldCues[name]
    if not cue then
        return
    end
    local pt = to_point(x, y)
    if cue.sfx and not opts.quiet then
        HudBridge.play_sfx_3d(cue.sfx, pt, opts.force, name)
    end
    if cue.vfx then
        local scale = opts.radius and opts.radius / 300 or cue.scale or 1
        local fx = HudBridge.spawn_vfx(cue.vfx, pt, {
            scale = scale, time = opts.time or cue.time or 1, angle = opts.angle, minor = cue.minor,
        })
        if fx and opts.patch then
            patch_fx[#patch_fx + 1] = { patch = opts.patch, fx = fx }
        end
    end
end

local function on_noise(x, y, radius, info)
    local pt = to_point(x, y)
    NoiseSystem.emit(pt, radius, true)
    if info.explosive then
        HeatSystem.add_heat(pt, radius, true)
    end
end

-- ============================================================================
-- 实体登记
-- ============================================================================

---@param zdata table
function WorldSim.enlist_zombie(zdata)
    local cfg, unit = zdata.cfg, zdata.unit
    zdata.entity = State.world:add({
        team = 'zombie', material = cfg.material, radius = cfg.body_radius, mass = cfg.mass,
        living = true, payload = cfg.payload, zdata = zdata,
        locate = unit_locator(unit), place = unit_placer(unit),
        hurt = function(amount, channel, source, pen)
            local p = source and source.pdata
            local reaction = RogueGear.passive(p, 'reaction')
            if reaction and reaction.channels[channel] and State.ready(p) then
                local now = y3.game.current_game_run_time()
                if now >= (p.rogue.arc_ready or 0) then
                    p.rogue.arc_ready = now + reaction.cooldown
                    local pt = unit:get_point()
                    State.world:schedule_burst(reaction.burst, pt:get_x(), pt:get_y(), {source=source})
                end
            end
            Combat.hit_zombie(zdata, amount, { source = source, channel = channel, pen = pen })
        end,
        mobility = function()
            Combat.refresh_zombie_speed(zdata)
        end,
        status = function(name, on)
            if on then
                HudBridge.spawn_vfx((WorldCues['status_' .. name] or {}).vfx, unit, WorldCues['status_' .. name])
                if WorldLaws.statuses[name].speed and WorldLaws.statuses[name].speed < 0.2 then
                    Combat.stun_zombie(zdata, WorldLaws.statuses[name].duration)
                end
            end
        end,
        strip = function(ratio)
            zdata.armor = (zdata.armor or 0) * (1 - ratio)
        end,
    })
end

---@param pdata table
function WorldSim.enlist_player(pdata)
    local unit = pdata.hero
    pdata.entity = State.world:add({
        ignore_ground=function(medium)
            local ignore=RogueGear.passive(pdata,'ignore_media')
            return ignore and ignore[medium]
        end,
        team = 'squad', material = 'flesh', radius = 38, mass = 1.6, living = true, pdata = pdata,
        locate = function()
            if pdata.extracted or not unit:is_exist() then
                return nil
            end
            local p = unit:get_point()
            return p:get_x(), p:get_y()
        end,
        place = unit_placer(unit),
        hurt = function(amount, channel, source)
            local mult = 1
            if not source or source.team ~= 'zombie' then
                mult = State.current_map_cfg.sensitivity.env_self
            end
            if channel == 'blast' then
                mult = mult * (1 - ((pdata.class_cfg and pdata.class_cfg.blast_resist) or 0))
            else
                mult = mult * Tuning.final(pdata, 'env_self')
            end
            local a=pdata.armor
            if a and a.durability>0 and a.mod and a.mod.channel==channel then mult=mult*(1-a.mod.resistance) end
            Combat.hit_player(pdata, amount * mult * (RogueGear.armor(pdata,'environment') or 1), {})
        end,
        mobility = function(mult)
            pdata.env_speed = mult
            if WorldSim.on_player_mobility then
                WorldSim.on_player_mobility(pdata)
            end
        end,
        status = function(name, on)
            pdata.env_status = pdata.env_status or {}
            pdata.env_status[name] = on or nil
            if on then
                HudBridge.spawn_vfx((WorldCues['status_' .. name] or {}).vfx, unit, WorldCues['status_' .. name])
            end
        end,
    })
end

---@param fdata table
function WorldSim.enlist_fort(fdata)
    local cfg = fdata.cfg
    fdata.entity = State.world:add({
        team = 'fort', material = cfg.material or 'metal', radius = cfg.body_radius or 60, anchored = true,
        solid = cfg.solid, payload = cfg.payload, emitter = cfg.emitter, fdata = fdata,
        source = Combat.source_of(State.get_player(fdata.owner_pid)),
        locate = unit_locator(fdata.unit),
        hurt = function(amount, _, source)
            local mult = (source and source.team == 'zombie') and 1 or State.current_map_cfg.sensitivity.env_fort
            Combat.hit_fort(fdata, amount * mult, {})
        end,
    })
end

---实体所在单位已被引擎判死时放出它的死亡载荷（自爆囊、背罐、油桶工事……）
---@param entity table
---@param point Point
---@param source table?
---@param burst_override string?
function WorldSim.rupture(entity, point, source, burst_override)
    local rule = entity.payload and entity.payload.broken
    if not rule or entity.payload_spent then
        return
    end
    entity.payload_spent = true
    State.world:burst(burst_override or rule.burst, point:get_x(), point:get_y(), { source = source })
end

---@param id string
---@param point Point
---@param opts table? { source, angle, scale }
function WorldSim.burst(id, point, opts)
    State.world:burst(id, point:get_x(), point:get_y(), opts)
end

-- ============================================================================
-- 启动
-- ============================================================================

function WorldSim.create()
    patch_fx = {}
    State.world = ReactionWorld.new(WorldLaws, {
        blocked = City.is_blocked,
        cue     = present,
        noise   = on_noise,
        breach  = function(x, y, r)
            if City.breach(x, y, r) > 0 then
                HudBridge.broadcast('墙体被炸开，露出了新的通路。')
                if WorldSim.on_breach then
                    WorldSim.on_breach()
                end
            end
        end,
    })
    return State.world
end

---城市自带的积水（港口码头）：整局不会自己干掉，但会被火烤干、被低温冻住
---@param map_cfg table
function WorldSim.fill_standing_water(map_cfg)
    for _, p in ipairs(City.pools) do
        State.world:spill('water', p.x, p.y, map_cfg.standing_water.radius,
            { ttl = map_cfg.rules.deadline_sec * 2, quiet = true })
    end
end

function WorldSim.start()
    y3.ltimer.loop(WorldSim.TICK, function()
        if not State.started or State.ended then
            return
        end
        State.world:tick(WorldSim.TICK)
        local kept = {}
        for _, item in ipairs(patch_fx) do
            if item.patch.gone then
                item.fx:remove()
            else
                kept[#kept + 1] = item
            end
        end
        patch_fx = kept
    end)
end

return WorldSim
