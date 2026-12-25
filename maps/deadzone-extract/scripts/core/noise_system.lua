--[[
    声学：声音传播与听觉引怪
    ================================================================
    - 声音越大传得越远，实际听到的距离 = 声源半径 × 城市听觉敏感度 × 入夜加成 × 感染者自身听力。
    - 节流按声源分开计，某人的脚步不会吞掉队友的枪声。
    - 查找附近感染者走空间索引，不再每次扫全图。
    - 高敏感度城市里，被惊动的感染者会低吼，把附近没听见的同伴也叫醒。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Zombies     = require(ROOT .. 'configs.zombies')
local GameBalance = require(ROOT .. 'configs.game_balance')
local State       = require(ROOT .. 'scripts.core.state')

local NoiseSystem = {}

NoiseSystem.on_growl = nil -- 连锁惊群的表现回调

local last_emit = {}       -- 声源 -> 上次发声时间

---城市听觉倍率（含入夜）
---@return number
function NoiseSystem.hearing_mult()
    local night = (State.phase == 'night') and Zombies.NIGHT_BUFF.hearing_mult or 1.0
    return State.current_map_cfg.sensitivity.hearing * night
end

---惊动一只感染者
---@return boolean alerted
local function alert(zdata, point, now, force)
    if not force and now - zdata.last_aggro_time < GameBalance.ZOMBIE_DIRECTOR.zombie_reaggro_sec then
        return false
    end
    zdata.last_aggro_time = now
    zdata.alert_until = now + GameBalance.ZOMBIE_DIRECTOR.alert_memory_sec
    zdata.unit:attack_move(point, 500)
    return true
end

---同伴被惊动时的连锁：只传一层，避免一声枪响叫醒整座城
local function chain_growl(woken, point, now)
    local radius = State.current_map_cfg.sensitivity.scream_radius
    if radius <= 0 then
        return 0
    end
    local extra = 0
    local budget = GameBalance.ZOMBIE_DIRECTOR.max_growls_per_noise
    for _, zdata in ipairs(woken) do
        if budget <= 0 then
            break
        end
        if now - (zdata.last_growl_time or -99) >= GameBalance.ZOMBIE_DIRECTOR.growl_cooldown then
            budget = budget - 1
            zdata.last_growl_time = now
            local p = zdata.unit:get_point()
            if NoiseSystem.on_growl then
                NoiseSystem.on_growl(p)
            end
            State.world:each_entity(p:get_x(), p:get_y(), radius, function(e)
                local other = e.zdata
                if other and other ~= zdata and other.unit:is_alive() and now >= (other.alert_until or 0) then
                    if alert(other, point, now, false) then
                        extra = extra + 1
                    end
                end
            end)
        end
    end
    return extra
end

---@param source_point Point
---@param base_radius number
---@param force boolean? 一次性巨响（爆炸/警报）无视节流
---@param source_key string|integer? 声源标识，持续开火时按它节流
---@return integer attracted
function NoiseSystem.emit(source_point, base_radius, force, source_key)
    if not source_point or not base_radius or base_radius <= 0 or not State.world then
        return 0
    end
    local now = y3.game.current_game_run_time()
    if not force then
        local key = source_key or 'shared'
        if now - (last_emit[key] or -99) < GameBalance.ZOMBIE_DIRECTOR.noise_emit_cooldown then
            return 0
        end
        last_emit[key] = now
    end

    local radius = base_radius * NoiseSystem.hearing_mult()
    local woken = {}
    State.world:each_entity(source_point:get_x(), source_point:get_y(), radius * Zombies.MAX_HEARING, function(e, dist)
        local zdata = e.zdata
        if zdata and zdata.unit:is_alive() and dist <= radius * zdata.cfg.hearing_mult then
            local was_idle = now >= (zdata.alert_until or 0)
            if alert(zdata, source_point, now, force) and was_idle then
                woken[#woken + 1] = zdata
            end
        end
    end)
    return #woken + chain_growl(woken, source_point, now)
end

---让一批感染者悄悄转向某点（血腥味、强光），不触发连锁
---@return boolean
function NoiseSystem.lure(zdata, point)
    return alert(zdata, point, y3.game.current_game_run_time(), false)
end

function NoiseSystem.reset()
    last_emit = {}
end

return NoiseSystem
