--[[
    街区声音警戒度系统（Heat Meter 0 ~ 100%）
    ================================================================
    核心战术深度：
    - 频繁开重枪、打榴弹、扔手雷会让当前街区“警戒度”飙升；
    - 警戒度到达 100% 时触发一次【街区巡逻尸潮围剿】，逼迫队伍边打边转移；
    - 使用消音枪（USP-S / MP5SD / AS VAL）或给步枪装上【军规战术消音器】，
      能把警戒度压在安全线以下，悄无声息摸光高危金库！
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local TacticalDepth = require(ROOT .. 'configs.tactical_depth')
local State         = require(ROOT .. 'scripts.core.state')
local HudBridge     = require(ROOT .. 'scripts.ui.hud_bridge')

local HeatSystem = {}

-- 延迟注入刷怪回调，杜绝与 zombie_ai / throwable_system 的循环依赖
HeatSystem.on_spawn_horde = nil

local last_warn_bucket = 0

---增加当前街区警戒度（由开火或爆炸触发）
---@param point Point
---@param noise_radius number
---@param is_explosion boolean?
---@param is_suppressed boolean?
function HeatSystem.add_heat(point, noise_radius, is_explosion, is_suppressed)
    if not State.started or State.ended or State.extraction.active or State.game_mode_id == 'endless_hold' then
        return
    end
    local hcfg = TacticalDepth.HEAT
    local gain = 0
    if is_explosion then
        gain = hcfg.explosion_gain
    elseif is_suppressed then
        gain = hcfg.suppressed_gain
    else
        gain = (noise_radius or 1000) * hcfg.loud_gain_scale
    end

    State.street_heat = math.min(hcfg.max_heat, (State.street_heat or 0) + gain)

    -- 警戒度跨过 75% 发出预警
    if State.street_heat >= 75 and last_warn_bucket < 75 then
        last_warn_bucket = 75
        HudBridge.broadcast('|cFFFF9800【街区警戒度 75%！】枪声过大，附近尸群正在蠢蠢欲动！建议切消音枪或准备转移！|r')
    end

    -- 满 100% 触发一次局部清剿尸潮！
    if State.street_heat >= hcfg.horde_trigger_heat and point then
        State.street_heat = hcfg.reset_after_trigger
        last_warn_bucket = 35
        HudBridge.play_sfx_2d('zombie_scream', nil)
        HudBridge.broadcast('|cFFEF4444【警戒度爆表！】剧烈枪声引爆了整条街的尸群，一波巡逻尸潮正包抄过来！|r')
        if HeatSystem.on_spawn_horde then
            HeatSystem.on_spawn_horde(point, { 0, 90, 180, 270 }, {
                walker = 16, runner = 8, riot = 2, boomer = 1, hunter = 1,
            }, 1250)
        end
    end
end

---启动每秒警戒度自然冷却循环
function HeatSystem.start()
    y3.ltimer.loop(1.0, function()
        if not State.started or State.ended then
            return
        end
        local cur = State.street_heat or 0
        if cur > 0 then
            local decay_mult = (State.difficulty_cfg and State.difficulty_cfg.heat_decay_mult) or 1.0
            State.street_heat = math.max(0, cur - TacticalDepth.HEAT.decay_per_sec * decay_mult)
            if State.street_heat < 50 then
                last_warn_bucket = 0
            end
        end
    end)
end

return HeatSystem
