--[[
    20~40 分钟时间导演、昼夜变化、环境游荡刷怪与 HUD 驱动
    ================================================================
    节奏控制：
    - 00:00 ~ 15:00：白天（绿/黄区探索、搜枪、做悬赏、囤炮台与防护墙）
    - 15:00 ~ 30:00：黄昏（特感刷新频率提升，提示小队规划撤离点）
    - 30:00 ~ 40:00：深夜暴走（拉响防空警报、丧尸移速/伤害/听觉强化）
    - 40:00        ：死城全面失陷，所有未撤离幸存者结算失败
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local MapZones      = require(ROOT .. 'configs.map_zones')
local MapsRoster    = require(ROOT .. 'configs.maps_roster')
local GameBalance   = require(ROOT .. 'configs.game_balance')
local State         = require(ROOT .. 'scripts.core.state')
local EventBus      = require(ROOT .. 'scripts.core.event_bus')
local HudBridge     = require(ROOT .. 'scripts.ui.hud_bridge')
local ZombieAI      = require(ROOT .. 'scripts.core.zombie_ai')
local ArchiveSystem = require(ROOT .. 'scripts.meta.archive_system')
local SquadRescue   = require(ROOT .. 'scripts.core.squad_rescue')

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

---在绿/黄/红三区维持适度游荡丧尸生态（不超出总上限以保流畅帧率）
local function replenish_ambient_zombies()
    if State.game_mode_id == 'endless_hold' or State.ended then return end
    local total_cap = GameBalance.ZOMBIE_DIRECTOR.ambient_cap_base + State.human_count * GameBalance.ZOMBIE_DIRECTOR.ambient_cap_per_player
    if State.count_alive_zombies() >= total_cap then
        return
    end

    local map_cfg = State.current_map_cfg or MapsRoster.get(1)
    local enabled = map_cfg.zones_enabled or { 'green', 'yellow', 'red' }
    for _, zone_id in ipairs(enabled) do
        local zcfg = MapZones.ZONES[zone_id]
        local spawn_batch = (State.phase == 'night') and 3 or 2
        for _ = 1, spawn_batch do
            local ang = math.rad(math.random(0, 359))
            local rad = math.random(300, zcfg.radius)
            local pt = y3.point.create(
                zcfg.center.x + math.cos(ang) * rad,
                zcfg.center.y + math.sin(ang) * rad,
                0
            )
            if not State.cleared_nest or State.cleared_nest:get_distance_with(pt) > 1800 then
                ZombieAI.spawn_one(pick_zombie(zcfg.spawn_pool), pt, nil)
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
    if not State.extraction.active then
        HudBridge.set_bgm('bgm_night')
    end
    HudBridge.broadcast('|cFFEF4444【入夜暴走】全城丧尸狂暴！请尽快撤离，输入 -route 查看剩余时间。|r')
end

---启动时间推进、昼夜与生态刷怪循环
function TimeDirector.start()
    local tl = MapZones.TIMELINE
    local map_cfg = State.current_map_cfg or MapsRoster.get(1)
    if map_cfg.rules and map_cfg.rules.start_in_darkness then
        State.phase = 'dusk'
        y3.game.set_day_night_time(tl.dusk_hour)
        HudBridge.set_bgm('bgm_dusk')
    else
        y3.game.set_day_night_time(tl.day_hour)
        HudBridge.set_bgm('bgm_day')
    end

    -- 开局预刷一波基础生态怪
    y3.ltimer.wait(2.0, function()
        replenish_ambient_zombies()
    end)

    -- 每秒推进时间轴 + 刷新玩家 HUD
    y3.ltimer.loop(1.0, function()
        if not State.started or State.ended then
            return
        end
        State.elapsed_sec = State.elapsed_sec + 1

        local cur_rules = (State.current_map_cfg and State.current_map_cfg.rules) or {}
        local mode_cfg  = State.game_mode_cfg or {}
        local early_night = ((State.active_mutators and State.active_mutators.storm_blackout) and 300 or 0)
            + ((State.difficulty_cfg and State.difficulty_cfg.early_night_sec) or 0)
        local night_at    = math.max(60, (mode_cfg.override_night or cur_rules.night_start_sec or tl.night_start_sec) - early_night)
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

        if mode_cfg.airdrop_times and mode_cfg.airdrop_times[2] and State.active_mutators.arms_smuggling and not fired_airdrops.bonus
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
            if not State.extraction.active then HudBridge.set_bgm('bgm_dusk') end
            HudBridge.broadcast('|cFFFFC107【15:00 黄昏降临】特感活动加剧，建议开始筹备炮台与防护墙、物色撤离点！|r')
        elseif State.phase ~= 'night' and State.elapsed_sec >= night_at then
            TimeDirector.enter_night_phase()
        elseif State.elapsed_sec >= deadline_at then
            State.phase = 'failed'
            HudBridge.broadcast('|cFFEF4444【死城失陷】轰炸覆盖全城，所有未登机幸存者行动失败！|r')
            for _, pdata in y3.util.sortPairs(State.players) do
                if pdata.alive and not pdata.extracted then
                    pdata.alive = false
                    ArchiveSystem.settle_player(pdata, false, 1.0)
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
        if not State.started or State.ended or State.extraction.active then
            return
        end
        replenish_ambient_zombies()
    end)
end

return TimeDirector
