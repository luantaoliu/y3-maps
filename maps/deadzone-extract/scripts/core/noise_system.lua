--[[
    声音传播与听觉引怪系统（Noise System）
    ================================================================
    核心玩法：
    - 消音枪（USP-S / MP5SD / AS VAL）枪声半径仅 380~450，可潜行搜箱；
    - 步枪/霰弹/重机枪/巴雷特/爆炸/信号弹产生 1400~2600 半径的声波，
      把范围内闲逛的丧尸全部吸引过来，直接让“枪声”成为战术决策！
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Zombies     = require(ROOT .. 'configs.zombies')
local GameBalance = require(ROOT .. 'configs.game_balance')
local State       = require(ROOT .. 'scripts.core.state')

local NoiseSystem = {}

-- 节流表：避免机枪每 0.08 秒都全图扫一遍导致性能抖动
local last_emit_time = 0

---发出一次声音事件，吸引半径内游荡丧尸朝声源攻击移动
---@param source_point Point 声源坐标
---@param base_radius number 基础传播半径（Y3 厘米单位）
---@param force_immediate boolean? 爆炸/尖叫/信号弹强制立刻触发，跳过节流
function NoiseSystem.emit(source_point, base_radius, force_immediate)
    if not source_point or not base_radius or base_radius <= 0 then
        return 0
    end

    local now = y3.game.current_game_run_time()
    if not force_immediate and (now - last_emit_time) < GameBalance.ZOMBIE_DIRECTOR.noise_emit_cooldown then
        return 0
    end
    last_emit_time = now

    -- 入夜后丧尸更警觉，听觉半径扩大
    local night_mult = (State.phase == 'night') and Zombies.NIGHT_BUFF.hearing_mult or 1.0
    local attracted = 0

    for uid, zdata in y3.util.sortPairs(State.zombies) do
        local u = zdata.unit
        if u and u:is_alive() then
            local hear_mult = (zdata.cfg and zdata.cfg.hearing_mult) or 1.0
            local effective_radius = base_radius * night_mult * hear_mult
            local zpt = u:get_point()
            if zpt and zpt:get_distance_with(source_point) <= effective_radius then
                -- 只在超过一定响应间隔后重发移动指令，避免原地鬼畜
                if (now - (zdata.last_aggro_time or 0)) >= GameBalance.ZOMBIE_DIRECTOR.zombie_reaggro_sec or force_immediate then
                    zdata.last_aggro_time = now
                    u:attack_move(source_point, 500)
                    attracted = attracted + 1
                end
            end
        else
            State.zombies[uid] = nil
        end
    end

    return attracted
end

return NoiseSystem
