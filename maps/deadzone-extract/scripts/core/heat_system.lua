--[[
    街区警戒度（0 ~ 100%）
    ================================================================
    枪声和爆炸让警戒度上涨，安静时回落，满格引来一波围剿尸潮。
    枪声取每秒最响的一把来算，高射速武器和多人同时开火不会把它瞬间打满。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local TacticalDepth = require(ROOT .. 'configs.tactical_depth')
local State         = require(ROOT .. 'scripts.core.state')
local HudBridge     = require(ROOT .. 'scripts.ui.hud_bridge')
local Soundscape    = require(ROOT .. 'scripts.core.soundscape')

local HeatSystem = {}

-- 延迟注入刷怪回调，杜绝与 zombie_ai / throwable_system 的循环依赖
HeatSystem.on_spawn_horde = nil

local last_warn_bucket = 0
local window_sec, window_peak = -1, 0   -- 当前这一秒已计入的最大响度
local next_horde_at = 0

---@param radius number
---@param now number
---@return number 本次枪声让警戒度增加多少
local function gunfire_gain(radius, now)
    local sec = math.floor(now)
    if sec ~= window_sec then
        window_sec, window_peak = sec, 0
    end
    local gain = math.max(0, radius - window_peak) / 1500 * TacticalDepth.HEAT.gunfire_per_sec
    window_peak = math.max(window_peak, radius)
    return gain
end

---@param point Point
---@param noise_radius number
---@param is_explosion boolean?
---@param mult number? 声源自身的抑制系数（亚音速模块等）
function HeatSystem.add_heat(point, noise_radius, is_explosion, mult)
    if not State.started or State.ended or State.extraction.active or State.game_mode_id == 'endless_hold' then
        return
    end
    local hcfg = TacticalDepth.HEAT
    local now = y3.game.current_game_run_time()
    local gain = is_explosion and hcfg.explosion_gain or gunfire_gain(noise_radius, now)
    gain = gain * (mult or 1) * State.current_map_cfg.sensitivity.heat_gain
    local raid=State.rogue_raid
    if raid and raid.rules.heat_gain~=nil then gain=gain*raid.rules.heat_gain end
    State.street_heat = math.min(hcfg.max_heat, State.street_heat + gain)

    if State.street_heat >= 75 and last_warn_bucket < 75 then
        last_warn_bucket = 75
        HudBridge.broadcast('|cFFFF9800【街区警戒度 75%】枪声过大，附近尸群蠢蠢欲动，换消音枪或准备转移。|r')
    end
    -- 上一波还没刷完就先压着，不再叠加
    if State.street_heat < hcfg.horde_trigger_heat or now < next_horde_at or State.pending_hordes > 0 then
        return
    end
    next_horde_at = now + hcfg.horde_cooldown
    State.street_heat = hcfg.reset_after_trigger
    last_warn_bucket = 35
    HudBridge.play_sfx_2d('zombie_scream', nil)
    HudBridge.broadcast('|cFFEF4444【警戒度爆表】枪声惊动了整条街，一波尸潮正包抄过来！|r')
    Soundscape.raise('heat', 20)
    -- 响应越灵敏的城市，留给小队的反应时间越短
    y3.ltimer.wait(State.current_map_cfg.sensitivity.alert_delay, function()
        if not State.ended then
            HeatSystem.on_spawn_horde(point, { 0, 90, 180, 270 }, hcfg.horde_counts, 1250)
        end
    end)
end

function HeatSystem.start()
    y3.ltimer.loop(1.0, function()
        if not State.started or State.ended then
            return
        end
        local cur = State.street_heat
        if cur > 0 then
            local decay_mult = State.difficulty_cfg.heat_decay_mult
            State.street_heat = math.max(0, cur - TacticalDepth.HEAT.decay_per_sec * decay_mult)
            if State.street_heat < 50 then
                last_warn_bucket = 0
            end
        end
    end)
end

return HeatSystem
