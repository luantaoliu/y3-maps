--[[
    时间导演：昼夜推进、游荡感染者补充、空投时刻与城陷死线
    ================================================================
    - 白天 → 黄昏 → 深夜狂暴 → 城陷，时刻由城市规则与模式给出。
    - 天生黑暗的城市从黄昏视野开始，狂暴时刻另算。
    - 平时不放音乐，配乐由 soundscape 按威胁开关。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local MapZones      = require(ROOT .. 'configs.map_zones')
local GameBalance   = require(ROOT .. 'configs.game_balance')
local State         = require(ROOT .. 'scripts.core.state')
local City          = require(ROOT .. 'scripts.core.city')
local EventBus      = require(ROOT .. 'scripts.core.event_bus')
local HudBridge     = require(ROOT .. 'scripts.ui.hud_bridge')
local ZombieAI      = require(ROOT .. 'scripts.core.zombie_ai')
local Settlement = require(ROOT .. 'scripts.core.raid_settlement')
local SquadRescue   = require(ROOT .. 'scripts.core.squad_rescue')
local HordeDirector = require(ROOT .. 'scripts.core.horde_director')

local TimeDirector = {}

-- 中段军用补给空投回调（由 main 注入）
TimeDirector.on_trigger_airdrop = nil
local fired_airdrops = {}

---按权重表抽取一种丧尸
local function pick_zombie(pool)
    local total = 0
    for _, w in y3.util.sortPairs(pool) do
        total = total + w
    end
    local r = math.random() * total
    local acc = 0
    for ztype, w in y3.util.sortPairs(pool) do
        acc = acc + w
        if r <= acc then
            return ztype
        end
    end
    return 'walker'
end

---不在玩家眼前刷，也不在已清除的巢穴附近刷
local function spawn_allowed(pt)
    if State.cleared_nest and State.cleared_nest:get_distance_with(pt) <= 1800 then
        return false
    end
    for _, pdata in ipairs(State.get_active_players()) do
        if pdata.hero:get_point():get_distance_with(pt) < GameBalance.ZOMBIE_DIRECTOR.ambient_min_dist then
            return false
        end
    end
    return true
end

-- 一局只布置一次。沿用战区怪物映射、安全距离与存活上限。
local function spawn_cache_guards()
    if State.game_mode_id == 'endless_hold' or State.ended then return end
    local cfg = GameBalance.ZOMBIE_DIRECTOR
    local cap = math.min(cfg.alive_cap, cfg.ambient_cap_base + State.human_count * cfg.ambient_cap_per_player)
    local types = { 'walker', 'runner', 'riot' }
    for i, spot in ipairs(City.layout.cache_guards or {}) do
        if State.count_alive_zombies() >= cap then break end
        local pt = y3.point.create(spot.x, spot.y, 0)
        if spawn_allowed(pt) then
            ZombieAI.spawn_one(types[(i-1)%3+1], pt)
        end
    end
end

---在各风险层维持适度的游荡感染者（不超出总上限以保流畅帧率）
local function replenish_ambient_zombies()
    if State.game_mode_id == 'endless_hold' or State.ended then
        return
    end
    local director = GameBalance.ZOMBIE_DIRECTOR
    local total_cap = director.ambient_cap_base + State.human_count * director.ambient_cap_per_player
    if State.count_alive_zombies() >= total_cap then
        return
    end

    local per_zone = State.phase == 'night' and director.ambient_batch_night or director.ambient_batch
    for _, zone_id in ipairs(State.current_map_cfg.zones_enabled) do
        local spots = City.zone_spawns(zone_id)
        for _ = 1, per_zone do
            local s = spots[math.random(1, #spots)]
            local pt = y3.point.create(s.x, s.y, 0)
            if spawn_allowed(pt) then
                ZombieAI.spawn_one(pick_zombie(MapZones.ZONES[zone_id].spawn_pool), pt, nil)
            end
        end
    end
end

---强制立即切入深夜暴走阶段（亦可供测试指令 -night 调用）
function TimeDirector.enter_night_phase()
    if State.phase == 'night' then
        return
    end
    State.phase = 'night'
    y3.game.set_day_night_time(MapZones.TIMELINE.night_hour)
    HudBridge.play_sfx_2d('night_siren', nil)
    HudBridge.broadcast('|cFFEF4444【入夜暴走】全城丧尸狂暴！请尽快撤离，输入 -route 查看剩余时间。|r')
end

---启动时间推进、昼夜与生态刷怪循环
function TimeDirector.start()
    local tl = MapZones.TIMELINE
    fired_airdrops = {}
    if State.current_map_cfg.rules.start_in_darkness then
        State.phase = 'dusk'
        y3.game.set_day_night_time(tl.night_hour)
    else
        y3.game.set_day_night_time(tl.day_hour)
    end

    -- 开局预刷一波基础生态怪
    y3.ltimer.wait(2.0, function()
        spawn_cache_guards()
        replenish_ambient_zombies()
    end)

    -- 每秒推进时间轴 + 刷新玩家 HUD
    y3.ltimer.loop(1.0, function()
        if not State.started or State.ended then
            return
        end
        State.elapsed_sec = State.elapsed_sec + 1

        local mode_cfg  = State.game_mode_cfg
        local night_at  = math.max(60, (mode_cfg.override_night or State.current_map_cfg.rules.night_start_sec)
            - State.mutator_sum('early_night_sec'))
        local deadline_at = State.deadline()
        local left = deadline_at - State.elapsed_sec
        if left == 300 or left == 60 then
            HudBridge.broadcast('距城陷还剩 ' .. left .. ' 秒！输入 -route 查看撤离路线。')
        end

        -- 触发中段随机军用补给空投（标准模式 5:00/15:00，快撤模式 5:00/10:00）
        if mode_cfg.airdrop_times and not State.extraction.active then
            for idx, drop_sec in ipairs(mode_cfg.airdrop_times) do
                if not fired_airdrops[idx] and State.elapsed_sec >= drop_sec then
                    fired_airdrops[idx] = true
                    EventBus.emit('airdrop_requested', { index = idx })
                end
            end
        end

        if mode_cfg.airdrop_times and mode_cfg.airdrop_times[2] and State.mutator_sum('extra_airdrop') > 0 and not fired_airdrops.bonus
            and not State.extraction.active and State.elapsed_sec >= math.floor((mode_cfg.airdrop_times[1]+mode_cfg.airdrop_times[2])/2) then
            fired_airdrops.bonus = true
            EventBus.emit('airdrop_requested', {index=3})
        end

        if State.game_mode_id == 'endless_hold' then
            -- 无尽模式由 EndlessMode 驱动波次，不走 40 分钟超时失败
            for _, pdata in y3.util.sortPairs(State.players) do
                HudBridge.refresh_player_hud(pdata)
            end
            return
        end

        if State.phase == 'day' and State.elapsed_sec >= tl.dusk_start_sec then
            State.phase = 'dusk'
            y3.game.set_day_night_time(tl.dusk_hour)
            HudBridge.broadcast('|cFFFFC107【15:00 黄昏降临】特感活动加剧，建议开始筹备炮台与防护墙、物色撤离点！|r')
        elseif State.phase ~= 'night' and State.elapsed_sec >= night_at then
            TimeDirector.enter_night_phase()
        elseif State.elapsed_sec >= deadline_at then
            State.phase = 'failed'
            HudBridge.broadcast('|cFFEF4444【死城失陷】轰炸覆盖全城，所有未登机幸存者行动失败！|r')
            for _, pdata in y3.util.sortPairs(State.players) do
                if pdata.alive and not pdata.extracted then
                    pdata.alive = false
                    Settlement.settle_player(pdata, false, 1.0)
                end
            end
            SquadRescue.check_match_end()
            return
        end

        for _, pdata in y3.util.sortPairs(State.players) do
            HudBridge.refresh_player_hud(pdata)
        end
    end)

    -- 按配置周期补充游荡丧尸（撤离期间暂停生态刷新，把性能留给撤离尸潮）
    y3.ltimer.loop(GameBalance.ZOMBIE_DIRECTOR.ambient_refill_sec, function()
        if not State.started or State.ended or State.extraction.active or HordeDirector.is_relaxing() then
            return
        end
        replenish_ambient_zombies()
    end)
end

return TimeDirector
