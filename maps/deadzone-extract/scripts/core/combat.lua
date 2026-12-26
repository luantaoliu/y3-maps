--[[
    统一伤害出口
    ================================================================
    枪械、炮台、投掷物、工事、环境反应全部从这里结算，护甲、击杀归属、
    爆炸标记只有一份实现。

    伤害来源 source 约定：
      { team = 'squad', pdata = ... }   玩家直接或间接造成
      { team = 'zombie' }               感染者造成
      { team = 'world' }                城市自身隐患
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Balance = require(ROOT .. 'configs.game_balance')
local Zombies = require(ROOT .. 'configs.zombies')
local State   = require(ROOT .. 'scripts.core.state')

local Combat = {
    WORLD = { team = 'world' },
    HORDE = { team = 'zombie' },
    in_script_damage = false,
}

-- 这些伤害渠道计入「爆破击杀」类悬赏
local EXPLOSIVE_CHANNELS = { blast = true, thermal = true }

---玩家对应的伤害来源，整局复用同一张表
---@param pdata table?
---@return table
function Combat.source_of(pdata)
    if not pdata then
        return Combat.WORLD
    end
    if not pdata.world_source then
        pdata.world_source = { team = 'squad', pdata = pdata }
    end
    return pdata.world_source
end

local function usable(unit)
    return unit and unit:is_exist() and unit:is_alive() and unit or nil
end

---@param zdata table
---@param raw number
---@param info table { source, pen, channel, attacker, critical, common_attack }
---@return number final 实际结算伤害
function Combat.hit_zombie(zdata, raw, info)
    local target = zdata.unit
    if raw <= 0 or not usable(target) then
        return 0
    end
    local final = Zombies.apply_armor(raw, zdata.armor or 0, math.min(0.95, info.pen or 0))
    zdata.last_channel = info.channel
    if info.source and info.source.pdata then
        zdata.last_source = info.source
    end
    if EXPLOSIVE_CHANNELS[info.channel] then
        zdata.last_hit_explosive = y3.game.current_game_run_time()
    end
    -- 引擎要求伤害必须有来源单位；环境伤害找不到来源时记在目标自己身上，归属另由 last_source 判定
    local attacker = usable(info.attacker)
        or (info.source and info.source.pdata and usable(info.source.pdata.hero))
        or target
    Combat.in_script_damage = true
    local ok, err = pcall(function()
        attacker:damage({
            target        = target,
            type          = '真实',
            damage        = final,
            text_type     = info.critical and '真实伤害' or '物理伤害',
            common_attack = info.common_attack or false,
            critical      = info.critical or false,
            no_miss       = true,
        })
    end)
    Combat.in_script_damage = false
    if not ok then
        error(err, 0)
    end
    return final
end

---@param pdata table
---@param raw number
---@param info table { attacker }
function Combat.hit_player(pdata, raw, info)
    local hero = pdata.hero
    if raw <= 0 or pdata.downed or pdata.extracted or not usable(hero) then
        return
    end
    local attacker = usable(info.attacker) or hero
    attacker:damage({ target = hero, type = '物理', damage = math.max(1, raw), no_miss = true })
end

---@param fdata table
---@param raw number
---@param info table { attacker }
function Combat.hit_fort(fdata, raw, info)
    local unit = fdata.unit
    if raw <= 0 or not usable(unit) then
        return
    end
    local attacker = usable(info.attacker) or unit
    attacker:damage({ target = unit, type = '物理', damage = math.max(1, raw), no_miss = true })
end

---由近到远返回视线可及的感染者。玩家、炮台和机关选目标都走这里，墙后的不打。
---@param origin Point
---@param range number
---@param player Player
---@param count integer
---@return table[] zdata 列表
function Combat.visible_zombies(origin, range, player, count)
    local list = {}
    local x, y = origin:get_x(), origin:get_y()
    local units = y3.selector.create():in_range(origin, range):is_enemy(player):sort_type('由近到远'):pick()
    for _, u in ipairs(units) do
        local zdata = State.zombies[u:get_id()]
        if zdata and u:is_alive() then
            local p = u:get_point()
            if not State.world:occluded(x, y, p:get_x(), p:get_y()) then
                list[#list + 1] = zdata
                if #list >= count then
                    break
                end
            end
        end
    end
    return list
end

---命中附带的世界作用：榴弹、火焰等由武器配置的 on_hit 声明
---@param on_hit table { burst } 或 { stimulus, power, radius, squad_power }
---@param point Point
---@param source table
---@param scale number
function Combat.apply_on_hit(on_hit, point, source, scale)
    local x, y = point:get_x(), point:get_y()
    if on_hit.burst then
        State.world:burst(on_hit.burst, x, y, { source = source, scale = scale })
    else
        State.world:stimulate(on_hit.stimulus, x, y, on_hit.radius, on_hit.power * scale, {
            source = source, by_team = { squad = on_hit.squad_power, fort = 0 },
        })
    end
end

---感染者移速只在这里写：基础 × 减速效果 × 环境状态
---@param zdata table
function Combat.refresh_zombie_speed(zdata)
    if not usable(zdata.unit) then
        return
    end
    local now = y3.game.current_game_run_time()
    local slow = now < (zdata.slowed_until or 0) and zdata.slow_factor or 1
    local env = zdata.entity and zdata.entity.speed_mult or 1
    zdata.unit:set_attr('移动速度', math.max(20, math.floor(zdata.base_speed * slow * env)))
end

---@param zdata table
---@param ratio number 减速比例 0~1
---@param duration number
function Combat.slow_zombie(zdata, ratio, duration)
    local now = y3.game.current_game_run_time()
    local factor = 1 - ratio
    if now < (zdata.slowed_until or 0) then
        factor = math.min(factor, zdata.slow_factor or 1)
    end
    zdata.slow_factor = factor
    zdata.slowed_until = now + duration
    Combat.refresh_zombie_speed(zdata)
end

---解除压制
---@param pdata table
---@return boolean released
function Combat.release_pin(pdata)
    if not pdata.pin then
        return false
    end
    pdata.pin = nil
    pdata.pinned_until = 0
    pdata.pin_safe_until = y3.game.current_game_run_time() + Balance.PLAYER.pin_grace
    if pdata.hero:is_exist() then
        pdata.hero:remove_state('禁止移动')
    end
    return true
end

---已被按住或刚脱身的人不能再扑
---@param pdata table
---@return boolean
function Combat.can_pin(pdata)
    return not pdata.pin and y3.game.current_game_run_time() >= pdata.pin_safe_until
end

---把队员按在原地。时间到、按住他的感染者死亡或被眩晕，都会松手
---@param pdata table
---@param zdata table
---@param duration number
function Combat.pin_player(pdata, zdata, duration)
    Combat.release_pin(pdata)
    local pin = { by = zdata }
    pdata.pin = pin
    pdata.pinned_until = y3.game.current_game_run_time() + duration
    pdata.hero:stop()
    pdata.hero:add_state('禁止移动')
    y3.ltimer.wait(duration, function()
        if pdata.pin == pin then
            Combat.release_pin(pdata)
        end
    end)
end

---某只感染者失去行动能力时，放开它按住的人
---@param zdata table
---@return table[] freed 脱困的队员
function Combat.release_prey_of(zdata)
    local freed = {}
    for _, pdata in ipairs(State.get_active_players()) do
        if pdata.pin and pdata.pin.by == zdata and Combat.release_pin(pdata) then
            freed[#freed + 1] = pdata
        end
    end
    return freed
end

---眩晕并打断技能
function Combat.stun_zombie(zdata, duration)
    local now = y3.game.current_game_run_time()
    zdata.stunned_until = math.max(zdata.stunned_until or 0, now + duration)
    zdata.last_skill_time = now
    if usable(zdata.unit) then
        zdata.unit:stop()
    end
    Combat.release_prey_of(zdata)
end

return Combat
