--[[
    街边物件：把城市生成器给出的物件登记进反应世界
    ================================================================
    属性全部来自 configs/street_props.lua。物件之间、物件与环境之间会发生什么
    由世界法则推导，这里只负责出现、报警、交互和消失。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Config      = require(ROOT .. 'configs.street_props')
local State       = require(ROOT .. 'scripts.core.state')
local City        = require(ROOT .. 'scripts.core.city')
local Assets      = require(ROOT .. 'scripts.core.assets')
local Combat      = require(ROOT .. 'scripts.core.combat')
local Channel     = require(ROOT .. 'scripts.core.channel')
local Tuning      = require(ROOT .. 'scripts.core.tuning')
local FxManager   = require(ROOT .. 'scripts.core.fx_manager')
local NoiseSystem = require(ROOT .. 'scripts.core.noise_system')
local HudBridge   = require(ROOT .. 'scripts.ui.hud_bridge')

local StreetProps = {}

local INTERACT_REACH = 260

-- ============================================================================
-- 报警
-- ============================================================================

local function stop_alarm(prop)
    prop.ringing = false
    FxManager.stop_loop(prop.slot, false)
end

local function start_alarm(prop)
    if prop.ringing or prop.disarmed then
        return
    end
    local alarm = prop.cfg.alarm
    prop.ringing = true
    FxManager.start_loop(prop.slot, 'car_alarm_loop', { point = prop.point, fade_out = 0.6 })
    local left = alarm.duration
    local function ring()
        NoiseSystem.emit(prop.point, alarm.radius, true)
        HudBridge.spawn_vfx('vfx_alarm_flash', prop.point, { time = alarm.every, minor = true })
    end
    ring()
    y3.ltimer.loop(alarm.every, function(timer)
        left = left - alarm.every
        if not prop.ringing or left <= 0 or State.ended then
            timer:remove()
            stop_alarm(prop)
            return
        end
        ring()
    end)
end

-- ============================================================================
-- 出现
-- ============================================================================

local function spawn(index, slot_data)
    local cfg = Config.get(slot_data.id)
    local prop = {
        cfg = cfg, slot = 'alarm#' .. index,
        point = y3.point.create(slot_data.x, slot_data.y, 0),
        partner_of = slot_data.partner_of,
    }
    prop.visual = Assets.create_prop(cfg.unit_key, prop.point, slot_data.angle or 0)
        or Assets.scene_model(cfg.unit_key, slot_data.x, slot_data.y, slot_data.angle or 0)
    prop.entity = State.world:add({
        team = 'prop', label = cfg.name, prop = prop, anchored = true,
        x = slot_data.x, y = slot_data.y,
        material = cfg.material, radius = cfg.radius, solid = cfg.solid, integrity = cfg.integrity,
        payload = cfg.payload, emitter = cfg.emitter, source = Combat.WORLD,
        struck = cfg.alarm and function(kind, power)
            if cfg.alarm.on[kind] and power >= cfg.alarm.trigger_power then
                start_alarm(prop)
            end
        end or nil,
        broken = function()
            if prop.ringing then
                stop_alarm(prop)
            end
            if prop.visual then
                prop.visual:remove()
                prop.visual = nil
            end
        end,
    })
    return prop
end

function StreetProps.spawn_all()
    for i, p in ipairs(City.props) do
        spawn(i, p)
    end
end

-- ============================================================================
-- 交互
-- ============================================================================

---@type table<string, fun(prop: table, pdata: table)>
local EFFECTS = {}

function EFFECTS.release(prop, pdata)
    State.world:break_entity(prop.entity, Combat.source_of(pdata))
end

function EFFECTS.disarm(prop)
    prop.disarmed = true
    prop.entity.emitter_off = true
    prop.entity.payload = nil
    if prop.ringing then
        stop_alarm(prop)
    end
end

---@return string?
function StreetProps.prompt(pdata)
    local here = pdata.hero:get_point()
    local best, best_dist
    State.world:each_entity(here:get_x(), here:get_y(), INTERACT_REACH, function(e, d)
        local prop = e.prop
        if prop and prop.cfg.interact and not prop.disarmed and (not best or d < best_dist) then
            best, best_dist = prop, d
        end
    end)
    return best and 'F ' .. best.cfg.interact.label:gsub('^正在', '') or nil
end

---F 键：对最近的可交互物件动手
---@return boolean handled
function StreetProps.try_interact(pdata)
    local here = pdata.hero:get_point()
    local best, best_dist
    State.world:each_entity(here:get_x(), here:get_y(), INTERACT_REACH, function(e, d)
        local prop = e.prop
        if prop and prop.cfg.interact and not prop.disarmed and (not best or d < best_dist) then
            best, best_dist = prop, d
        end
    end)
    if not best then
        return false
    end
    local act = best.cfg.interact
    pdata.hero:stop()
    HudBridge.notify(pdata.player, act.label .. '...')
    Channel.start(pdata, 'prop', act.time * Tuning.final(pdata, 'interact'), function(completed)
        if completed then
            EFFECTS[act.effect](best, pdata)
        end
    end, function()
        return not best.entity.gone and pdata.hero:get_point():get_distance_with(best.point) <= INTERACT_REACH + 60
    end)
    return true
end

return StreetProps
