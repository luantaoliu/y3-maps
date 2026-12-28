--[[
    代码灯光：按 configs/vfx_lights.lua 点灯、变亮度、到点熄灭
    ================================================================
    由 fx_manager.lua 调用，业务脚本不直接用。整类开关走 Assets（lights=off）。
    闪烁不碰 math.random，免得开关灯光影响刷怪和掉落的随机序列。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Config = require(ROOT .. 'configs.vfx_lights')
local Assets = require(ROOT .. 'scripts.core.assets')

local FxLights = {}

local active = {}      -- 亮着的灯
local last_flash = {}  -- 目标#键 -> 上次点亮时间
local serial = 0
local ticking = false
local scale            -- 引擎对颜色、范围、亮度的口径，点第一盏灯时读出来

---各版本编辑器对颜色和范围的口径没有文档，直接看新灯的默认值
local function calibrate(light)
    local function default(attr)
        return light:get_light_attribute(y3.const.PointLightAttribute[attr])
    end
    local bright, range, power = default('颜色的R值'), default('光源范围'), default('光源强度')
    scale = {
        color = bright > 1 and 255 or 1,
        range = range > 50 and 1 or 0.01,   -- 默认值只有几米时，引擎用的是米
        power = power > 0 and power or 1,
    }
end

local CURVES = {
    hold    = function() return 1 end,
    flash   = function(at) return (1 - at) ^ 2 end,
    fade    = function(at) return (1 - at) ^ 1.6 end,
    pulse   = function(_, now) return 0.7 + 0.3 * math.sin(now * 4.5) end,
    strobe  = function(_, now) return now * 1.6 % 1 < 0.5 and (now * 9.6 % 1 < 0.5 and 1 or 0.1) or 0.05 end,
    flicker = function(at, now, seed)
        local jitter = math.sin(now * 23 + seed * 1.7) * math.sin(now * 37 + seed)
        return (0.78 + 0.22 * jitter) * math.min(1, (1 - at) * 6)
    end,
}

local function put_out(entry)
    if not entry.gone then
        entry.gone = true
        entry.light:remove_light()
    end
end

local function refresh(entry, now)
    local at = math.min(1, (now - entry.born) / entry.time)
    entry.light:set_point_light_attribute('光源强度', math.max(0, CURVES[entry.cfg.curve](at, now, entry.seed)) * entry.power)
end

local function tick(timer)
    local now, kept = y3.game.current_game_run_time(), {}
    for _, entry in ipairs(active) do
        if not entry.gone and now - entry.born >= entry.time then
            put_out(entry)
        end
        if not entry.gone then
            refresh(entry, now)
            kept[#kept + 1] = entry
        end
    end
    active = kept
    if #active == 0 then
        ticking = false
        timer:remove()
    end
end

---@param key string? 特效键
---@param target Point|Unit
---@param opts table { angle, scale, time, minor, socket }
---@return table? handle 带 remove()，没配灯光、关掉或超出上限时返回 nil
function FxLights.spawn(key, target, opts)
    local cfg = key and Config.LIST[key]
    if not cfg or Assets.source('lights') == 'off' then
        return nil
    end
    if #active >= Config.budget - (opts.minor and Config.minor_room or 0) then
        return nil
    end
    local now = y3.game.current_game_run_time()
    local is_unit = target.type == 'unit'
    if cfg.curve == 'flash' and is_unit then
        local slot = target:get_id() .. '#' .. key
        if now - (last_flash[slot] or -9) < Config.repeat_gap then
            return nil
        end
        last_flash[slot] = now
    end

    local socket = Assets.socket(opts.socket)
    local light
    if is_unit and cfg.follow and Assets.socket('body').socket then
        light = y3.light.create_point_light_at_unit_socket(target, Assets.socket('body').socket, socket.height)
    else
        local p = is_unit and target:get_point() or target
        local rad = math.rad(opts.angle or 0)
        local forward = is_unit and opts.socket and socket.forward or 0
        light = y3.light.create_point_light_at_point(
            y3.point.create(p:get_x() + math.cos(rad) * forward, p:get_y() + math.sin(rad) * forward, 0), socket.height + 40)
    end
    if not light then
        return nil
    end
    if not scale then
        calibrate(light)
    end

    local size = math.max(0.6, math.min(1.6, opts.scale or 1))
    light:set_point_light_attribute('颜色的R值', cfg.color[1] * scale.color)
    light:set_point_light_attribute('颜色的G值', cfg.color[2] * scale.color)
    light:set_point_light_attribute('颜色的B值', cfg.color[3] * scale.color)
    light:set_point_light_attribute('光源范围', cfg.range * size * scale.range)
    light:set_shadow_casting_status(false)

    serial = serial + 1
    local entry = {
        light = light, cfg = cfg, born = now, seed = serial, power = cfg.power * scale.power,
        time = math.max(Config.tick, cfg.time or opts.time or 0.6), remove = put_out,
    }
    refresh(entry, now)
    active[#active + 1] = entry
    if not ticking then
        ticking = true
        y3.ltimer.loop(Config.tick, tick)
    end
    return entry
end

---全部熄灭，切换素材时用
function FxLights.clear()
    for _, entry in ipairs(active) do
        put_out(entry)
    end
end

return FxLights
