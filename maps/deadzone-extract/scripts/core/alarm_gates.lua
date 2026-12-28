--[[
    警报捷径：主街上被闸门封住的近路
    ================================================================
    绕过去要走很远，开门立刻省下这段路，但警报会把附近巷子里的感染者全叫过来。
    用炸药炸开也算开门，照样响。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Flow        = require(ROOT .. 'configs.survival_flow').gate
local State       = require(ROOT .. 'scripts.core.state')
local City        = require(ROOT .. 'scripts.core.city')
local Channel     = require(ROOT .. 'scripts.core.channel')
local Tuning      = require(ROOT .. 'scripts.core.tuning')
local Soundscape  = require(ROOT .. 'scripts.core.soundscape')
local NoiseSystem = require(ROOT .. 'scripts.core.noise_system')
local ZombieAI    = require(ROOT .. 'scripts.core.zombie_ai')
local HudBridge   = require(ROOT .. 'scripts.ui.hud_bridge')

local AlarmGates = {}

---@type table[] { cells, point, detour, opened, opening }
local gates = {}

function AlarmGates.setup()
    gates = {}
    for _, g in ipairs(City.layout.gates) do
        -- 没有闸门模型的城市这几格已经是通路，不算捷径
        if City.is_sealed(g.cells[1]) then
            gates[#gates + 1] = { cells = g.cells, detour = g.detour, point = y3.point.create(g.x, g.y, 0), opened = false }
        end
    end
end

---@return table[] 供战术地图标注
function AlarmGates.list()
    return gates
end

local function raise_alarm(gate)
    gate.opened = true
    State.flow_stats.gates = State.flow_stats.gates + 1
    HudBridge.play_sfx_3d('vault_alarm', gate.point, true)
    HudBridge.spawn_vfx('vfx_alarm_flash', gate.point, { time = Flow.alarm, scale = 1.4 })
    NoiseSystem.emit(gate.point, Flow.noise, true)
    Soundscape.raise('gate', Flow.alarm)
    for wave = 1, Flow.waves do
        y3.ltimer.wait((wave - 1) * Flow.wave_gap + 1, function()
            if State.ended or State.extraction.active then
                return
            end
            local counts = {}
            for ztype, n in y3.util.sortPairs(Flow.counts) do
                counts[ztype] = n
            end
            if wave == 1 then
                for ztype, n in y3.util.sortPairs(Flow.special) do
                    counts[ztype] = (counts[ztype] or 0) + n
                end
            end
            ZombieAI.spawn_from_alleys(gate.point, counts, Flow.spawn[1], Flow.spawn[2])
        end)
    end
end

local function nearest(pdata)
    local here = pdata.hero:get_point()
    for _, gate in ipairs(gates) do
        if not gate.opened and gate.point:get_distance_with(here) <= Flow.reach then
            return gate
        end
    end
end

---@return string?
function AlarmGates.prompt(pdata)
    local gate = nearest(pdata)
    return gate and string.format('F 打开警报闸门（省 %d 米，会引来尸潮）', gate.detour * City.layout.cell // 100)
end

---@return boolean handled
function AlarmGates.try_interact(pdata)
    local gate = nearest(pdata)
    if not gate or Channel.is_busy(pdata) then
        return false
    end
    local seconds = Flow.seconds * Tuning.final(pdata, 'interact')
    pdata.hero:stop()
    HudBridge.broadcast(string.format('|cFFFF9800%s 正在撬警报闸门（%.1f 秒），开门会引来尸潮，站好位置！|r',
        HudBridge.display_name(pdata), seconds))
    Channel.start(pdata, 'gate', seconds, function(completed)
        if not completed or gate.opened then
            return
        end
        City.set_barrier(gate.cells, false)
        raise_alarm(gate)
        HudBridge.broadcast('|cFFEF4444【警报】闸门打开，捷径通了，附近巷子里的感染者正在涌来！|r')
    end, function()
        return pdata.hero:get_point():get_distance_with(gate.point) <= Flow.reach + 120
    end)
    return true
end

---有墙被炸开时检查：闸门也没了就照样拉响警报
function AlarmGates.on_breach()
    for _, gate in ipairs(gates) do
        if not gate.opened then
            local left = 0
            for _, index in ipairs(gate.cells) do
                left = left + (City.is_sealed(index) and 1 or 0)
            end
            if left < #gate.cells then
                City.set_barrier(gate.cells, false)
                raise_alarm(gate)
                HudBridge.broadcast('|cFFEF4444【警报】闸门被炸开，警报响了！|r')
            end
        end
    end
end

return AlarmGates
