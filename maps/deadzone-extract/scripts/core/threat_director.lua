--[[
    威胁导演：血腥味、灯光引怪、追击判定、隐患提示
    ================================================================
    - 血腥味与灯光是否生效、传多远，由城市敏感度决定；为 0 的城市里不存在这条规则。
    - 追击数和警戒度交给 soundscape，由它决定配乐淡入淡出。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local SoundCfg    = require(ROOT .. 'configs.soundscape')
local GameBalance = require(ROOT .. 'configs.game_balance')
local State       = require(ROOT .. 'scripts.core.state')
local City        = require(ROOT .. 'scripts.core.city')
local Tuning      = require(ROOT .. 'scripts.core.tuning')
local Soundscape  = require(ROOT .. 'scripts.core.soundscape')
local NoiseSystem = require(ROOT .. 'scripts.core.noise_system')
local HudBridge   = require(ROOT .. 'scripts.ui.hud_bridge')

local ThreatDirector = {}

local Balance = GameBalance.THREAT
local chased = false
local ticks = 0

---@param sense string? 感染者配置里的感官字段（如 scent），没有该感官的不受影响，数值是感知距离倍率
local function lure_idle(point, radius, sense)
    local now = y3.game.current_game_run_time()
    local count = 0
    State.world:each_entity(point:get_x(), point:get_y(), radius * Balance.max_sense, function(e, dist)
        local z = e.zdata
        local reach = z and radius * (sense and z.cfg[sense] or sense and 0 or 1)
        if z and dist <= reach and z.unit:is_alive() and now >= (z.alert_until or 0) and NoiseSystem.lure(z, point) then
            count = count + 1
        end
    end)
    return count
end

---残血或倒地的人在血腥味敏感的城市里会暴露位置
local function spread_blood(pdata, radius, now)
    local wounded = pdata.downed or pdata.hero:get_hp() < pdata.hero:get_attr('最大生命') * Balance.blood_hp_ratio
    if not wounded then
        return
    end
    if lure_idle(pdata.hero:get_point(), radius, 'scent') > 0 and now >= (pdata.blood_hint_at or 0) then
        pdata.blood_hint_at = now + 30
        HudBridge.notify(pdata.player, '|cFFEF4444你的血腥味正在引来感染者，尽快包扎！|r')
    end
end

---天黑后开着的强光会把远处的感染者引过来
local function spread_light(radius)
    for _, fdata in y3.util.sortPairs(State.fortifications) do
        if fdata.cfg.light_radius and fdata.unit:is_alive() then
            lure_idle(fdata.point, radius)
        end
    end
end

---离小队足够近的感染者数量，Boss 按多只计
local function count_chasers()
    local seen, total = {}, 0
    for _, pdata in ipairs(State.get_active_players()) do
        local p = pdata.hero:get_point()
        State.world:each_entity(p:get_x(), p:get_y(), SoundCfg.chase_radius, function(e)
            if e.zdata and not seen[e.id] and e.zdata.unit:is_alive() then
                seen[e.id] = true
                total = total + (e.zdata.cfg.is_boss and SoundCfg.boss_weight or 1)
            end
        end)
    end
    return total
end

local function update_music()
    local total = count_chasers()
    chased = total >= (chased and SoundCfg.chase_leave or SoundCfg.chase_enter)
    if chased then
        Soundscape.raise('chase', 2)
    end
    if (State.street_heat or 0) >= SoundCfg.heat_enter then
        Soundscape.raise('heat_high', 2)
    end
    Soundscape.update()
end

---附近的环境隐患。所有人都能看到脚边的；微光感知模块看得更远，还能标出特感。
local function update_hazards(pdata)
    local p = pdata.hero:get_point()
    local x, y = p:get_x(), p:get_y()
    local sensing = Tuning.flag(pdata, 'hazard_sense')
    local reach = sensing and Balance.sense_reach or Balance.hint_reach
    local best, best_dist
    State.world:each_entity(x, y, reach, function(e, d)
        local is_hazard = e.prop and not e.prop.disarmed and (e.payload or e.prop.cfg.alarm or e.emitter)
        local is_special = sensing and e.zdata and e.zdata.cfg.is_special
        if is_hazard or is_special then
            if not best or d < best_dist then
                best, best_dist = e, d
            end
            if sensing then
                HudBridge.spawn_vfx('vfx_hazard_mark', y3.point.create(e.cx, e.cy, 0), { time = 1.8, minor = true })
            end
        end
    end)
    pdata.hazard_text = ''
    if best then
        local what = best.prop and (best.prop.cfg.name .. '：' .. best.prop.cfg.hint) or best.zdata.cfg.name
        pdata.hazard_text = string.format('%s %s', City.bearing(x, y, best.cx, best.cy), what)
    end
end

local function tick()
    ticks = ticks + 1
    local now = y3.game.current_game_run_time()
    local sens = State.current_map_cfg.sensitivity
    if ticks % Balance.lure_every == 0 then
        if sens.blood_radius > 0 then
            for _, pdata in ipairs(State.get_active_players()) do
                spread_blood(pdata, sens.blood_radius, now)
            end
        end
        if sens.light_radius > 0 and State.phase ~= 'day' then
            spread_light(sens.light_radius)
        end
    end
    if ticks % 2 == 0 then
        for _, pdata in ipairs(State.get_active_players()) do
            update_hazards(pdata)
        end
    end
    update_music()
end

function ThreatDirector.start()
    chased, ticks = false, 0
    y3.ltimer.loop(1.0, function(timer)
        if State.ended then
            timer:remove()
        elseif State.started then
            tick()
        end
    end)
end

return ThreatDirector
