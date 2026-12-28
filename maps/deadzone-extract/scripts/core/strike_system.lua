--[[
    空中支援：通讯支点接入与两种空袭
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Cfg         = require(ROOT .. 'configs.air_support')
local State       = require(ROOT .. 'scripts.core.state')
local City        = require(ROOT .. 'scripts.core.city')
local Assets      = require(ROOT .. 'scripts.core.assets')
local Channel     = require(ROOT .. 'scripts.core.channel')
local Tuning      = require(ROOT .. 'scripts.core.tuning')
local Combat      = require(ROOT .. 'scripts.core.combat')
local WorldSim    = require(ROOT .. 'scripts.core.world_sim')
local ZombieAI    = require(ROOT .. 'scripts.core.zombie_ai')
local NoiseSystem = require(ROOT .. 'scripts.core.noise_system')
local HudBridge   = require(ROOT .. 'scripts.ui.hud_bridge')

local StrikeSystem = {}

local hub = nil          -- { point, uses, ready_at }
local next_call_at = 0

function StrikeSystem.setup()
    next_call_at = 0
    hub = { point = City.landmark_point(Cfg.hub.landmark), uses = Cfg.hub.uses, ready_at = 0 }
    Assets.create_fixture(y3.player.get_by_id(1), 'comms_hub', hub.point, 0)
end

---@return string?
function StrikeSystem.prompt(pdata)
    if not hub or hub.uses <= 0 or pdata.hero:get_point():get_distance_with(hub.point) > Cfg.hub.reach then
        return nil
    end
    local left = math.ceil(hub.ready_at - y3.game.current_game_run_time())
    return left > 0 and string.format('通讯支点校准中，%d 秒', left) or 'F 接入通讯支点（换空中支援）'
end

---F 键：接入通讯支点换取空袭次数
---@return boolean handled
function StrikeSystem.try_hack_hub(pdata)
    if not hub or hub.uses <= 0 or pdata.hero:get_point():get_distance_with(hub.point) > Cfg.hub.reach then
        return false
    end
    local now = y3.game.current_game_run_time()
    if now < hub.ready_at then
        HudBridge.notify(pdata.player, string.format('通讯支点正在重新校准，还需 %d 秒。', math.ceil(hub.ready_at - now)))
        return true
    end
    local seconds = Cfg.hub.seconds * Tuning.final(pdata, 'interact')
    pdata.hero:stop()
    HudBridge.play_sfx_3d('sos_beep', hub.point, true)
    HudBridge.notify(pdata.player, string.format('正在接入通讯支点（%.1f 秒）...', seconds))
    NoiseSystem.emit(hub.point, Cfg.hub.noise, true)
    ZombieAI.spawn_horde_staggered(hub.point, { 0, 180 }, Cfg.hub.ambush, 1000)
    hub.ready_at = now + seconds
    Channel.start(pdata, 'hack', seconds, function(completed)
        if not completed then
            HudBridge.notify(pdata.player, '接入中断。')
            return
        end
        hub.uses = hub.uses - 1
        hub.ready_at = y3.game.current_game_run_time() + Cfg.hub.cooldown
        State.air_strikes = State.air_strikes + Cfg.hub.grant
        HudBridge.broadcast(string.format('|cFF38BDF8【空军频道接通】小队空中支援次数：%d。J 机炮扫射，L 白磷覆盖，瞄准鼠标位置。|r',
            State.air_strikes))
    end, function()
        return pdata.hero:get_point():get_distance_with(hub.point) <= Cfg.hub.reach
    end)
    return true
end

---目标点：鼠标位置，超出射程时收回到最远处
local function aim_point(pdata)
    local from = pdata.hero:get_point()
    local target = pdata.player:get_mouse_pos()
    local dist = from:get_distance_with(target)
    if dist <= Cfg.range then
        return target
    end
    local rad = math.rad(from:get_angle_with(target))
    return y3.point.create(from:get_x() + math.cos(rad) * Cfg.range, from:get_y() + math.sin(rad) * Cfg.range, 0)
end

---@type table<string, fun(cfg: table, center: Point, angle: number, index: integer): number, number>
local PATTERNS = {}

function PATTERNS.line(cfg, center, angle, index)
    local d = (index - (cfg.rounds + 1) / 2) * cfg.spacing
    return center:get_x() + math.cos(angle) * d, center:get_y() + math.sin(angle) * d
end

function PATTERNS.scatter(cfg, center, _, index)
    if index == 1 then
        return center:get_x(), center:get_y()
    end
    local a = (index - 2) / (cfg.rounds - 1) * 2 * math.pi
    return center:get_x() + math.cos(a) * cfg.spread, center:get_y() + math.sin(a) * cfg.spread
end

---@param pdata table
---@param strike_id string
---@return boolean
function StrikeSystem.call(pdata, strike_id)
    local cfg = Cfg.LIST[strike_id]
    if not cfg or not State.ready(pdata) then
        return false
    end
    if State.air_strikes <= 0 then
        HudBridge.notify(pdata.player, '没有空中支援次数。接入通讯支点、使用激光信标或打开军用空投可获得。')
        return false
    end
    local now = y3.game.current_game_run_time()
    if now < next_call_at then
        HudBridge.notify(pdata.player, '战机正在重新进场。')
        return false
    end
    next_call_at = now + Cfg.call_cooldown
    State.air_strikes = State.air_strikes - 1

    local center = aim_point(pdata)
    local angle = math.rad(pdata.hero:get_point():get_angle_with(center))
    local source = Combat.source_of(pdata)
    HudBridge.play_sfx_3d(cfg.warn_sfx, center, true)
    HudBridge.spawn_vfx('flare_red_smoke', center, { scale = 1.2, time = cfg.delay })
    HudBridge.broadcast(string.format('|cFFFF9800【空袭】%s 呼叫了 %s，%.0f 秒后抵达，远离红烟！剩余 %d 次。|r',
        HudBridge.display_name(pdata), cfg.name, cfg.delay, State.air_strikes))
    for i = 1, cfg.rounds do
        y3.ltimer.wait(cfg.delay + (i - 1) * cfg.interval, function()
            if not State.ended then
                local x, y = PATTERNS[cfg.pattern](cfg, center, angle, i)
                WorldSim.burst(cfg.burst, y3.point.create(x, y, 0), { source = source })
            end
        end)
    end
    return true
end

return StrikeSystem
