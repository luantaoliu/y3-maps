--[[
    自选撤离点：呼救 → 布防 → 守尸潮 → 登机
    ================================================================
    撤离点位置来自本局城市的地标；布防时间受城市难度影响，
    本城特有的怪（wave_extra）按波次追加进尸潮。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local MapZones           = require(ROOT .. 'configs.map_zones')
local MapsRoster         = require(ROOT .. 'configs.maps_roster')
local ArmorAndThrowables = require(ROOT .. 'configs.armor_and_throwables')
local State              = require(ROOT .. 'scripts.core.state')
local Assets             = require(ROOT .. 'scripts.core.assets')
local City               = require(ROOT .. 'scripts.core.city')
local Soundscape         = require(ROOT .. 'scripts.core.soundscape')
local HudBridge          = require(ROOT .. 'scripts.ui.hud_bridge')
local NoiseSystem        = require(ROOT .. 'scripts.core.noise_system')
local Balance            = require(ROOT .. 'configs.game_balance')
local ArchiveSystem      = require(ROOT .. 'scripts.meta.archive_system')
local Defense            = require(ROOT .. 'scripts.core.defense')
local PlatformStore      = require(ROOT .. 'scripts.meta.platform_store')

local ExtractionSystem = {}

ExtractionSystem.on_check_match_end = nil

local VEHICLES = {
    helicopter = { unit = 'rescue_heli', sfx = 'heli_approach',
        arrive = '|cFF4ADE80【武装直升机已落地】%d 秒内全员进入撤离圈登机！|r' },
    armored_train = { unit = 'armored_train', sfx = 'train_horn',
        arrive = '|cFF4ADE80【装甲列车进站】车门已打开，%d 秒内全员进入车厢！|r' },
}

---某一波的实际构成：撤离点基础 + 本城特有怪 + 词缀
---@param ecfg table
---@param index integer
---@return table<string, integer>
function ExtractionSystem.wave_counts(ecfg, index)
    local counts = {}
    for ztype, n in y3.util.sortPairs(ecfg.waves[index].counts) do
        counts[ztype] = n
    end
    for ztype, per_wave in y3.util.sortPairs(State.current_map_cfg.wave_extra) do
        counts[ztype] = (counts[ztype] or 0) + (per_wave[index] or 0)
    end
    if index == #ecfg.waves then
        counts.tyrant = (counts.tyrant or 0) + State.mutator_sum('extra_final_tyrant')
    end
    return counts
end

---查找距离玩家最近的本战区开放撤离点编号
---@param point Point
---@return integer? point_id, number dist
function ExtractionSystem.find_nearest_point(point)
    local best_id = nil
    local best_dist = 999999
    for id, ecfg in ipairs(MapZones.EXTRACTION_POINTS) do
        if MapsRoster.is_extraction_enabled(State.current_map_cfg, id) then
            local d = point:get_distance_with(City.landmark_point(ecfg.point_key))
            if d < best_dist then
                best_dist = d
                best_id = id
            end
        end
    end
    return best_id, best_dist
end

---拉响撤离信号弹，启动“布防 → 守尸潮 → 登机”全流程
---@param pdata table
---@param point_id integer? 指定 1~4 号撤离点，不传则检查玩家是否站在撤离点附近
---@param ignore_distance boolean? 测试指令允许远程直接测试
---@return boolean
function ExtractionSystem.call_extraction(pdata, point_id, ignore_distance)
    local ext = State.extraction
    if not State.ready(pdata) or State.game_mode_id == 'endless_hold' then return false end
    if ext.active then
        HudBridge.notify(pdata.player, '撤离行动已经在进行中！')
        return false
    end

    local map_cfg = State.current_map_cfg
    if State.power_switches_on < State.power_switches_req then
        HudBridge.notify(pdata.player, string.format(
            '|cFFFF6B6B地下地铁轨道尚未通电（配电箱进度 %d/%d）！请先拉通配电箱再呼叫装甲列车！|r',
            State.power_switches_on, State.power_switches_req
        ))
        return false
    end
    if map_cfg.rules.require_power_key and not State.power_unlocked then
        HudBridge.notify(pdata.player, '|cFFFF6B6B主电源还锁着。先击杀守门暴君拿到密钥，按 M 查看位置。|r')
        return false
    end

    local chosen_id = point_id
    if not chosen_id then
        local nid, dist = ExtractionSystem.find_nearest_point(pdata.hero:get_point())
        if not nid or (not ignore_distance and dist > Balance.INTERACTION.extract_call_radius) then
            HudBridge.notify(pdata.player, '请先抵达本战区开放的撤离点附近再拉响信号弹！')
            return false
        end
        chosen_id = nid
    end

    if not MapsRoster.is_extraction_enabled(map_cfg, chosen_id) then
        HudBridge.notify(pdata.player, string.format('|cFFFF6B6B%s 已关闭 %d 号低危撤离点，请前往更高危撤离点！|r', map_cfg.name, chosen_id))
        return false
    end

    local ecfg = MapZones.EXTRACTION_POINTS[chosen_id]
    if not ecfg then
        return false
    end

    local prep_sec = math.max(25, ecfg.prep_seconds + State.difficulty_cfg.prep_bonus_sec)
    local duration = ecfg.hold_seconds
    for _, member in ipairs(State.get_active_players()) do
        if member.boosters and member.boosters.extraction_turbo then
            duration = math.floor(duration * ArmorAndThrowables.CAMP_SHOP.boosters.extraction_turbo.hold_time_mult)
            break
        end
    end
    if State.deadline() - State.elapsed_sec <= prep_sec + duration + 1 then
        HudBridge.notify(pdata.player, '时间不足，本点救援无法赶在城陷前到达。')
        return false
    end
    ext.duration = duration
    local center = City.landmark_point(ecfg.point_key)

    ext.active           = true
    ext.point_cfg        = ecfg
    ext.stage            = 'prep'
    ext.stage_left_sec   = prep_sec
    ext.hold_elapsed_sec = 0
    ext.spawned_waves    = {}
    ext.center_point     = center
    Defense.prepare(ext)

    ext.beacon_unit = Assets.create_fixture(pdata.player, 'extract_beacon', center, 0)
    local flare_vfx = PlatformStore.has_sku(pdata.player, 'skin_blackhawk_flare') and 'vfx_flare_blue' or 'flare_red_smoke'
    HudBridge.play_sfx_3d('flare_launch', center, true)
    HudBridge.spawn_vfx(flare_vfx, center, { scale = 1.8, time = prep_sec + duration })
    NoiseSystem.emit(center, 2600, true)

    HudBridge.broadcast(string.format(
        '|cFFFACC15【撤离信号已发射！】%s（综合倍率 ×%.2f）|r',
        ecfg.name, Defense.mult(ext)
    ))
    HudBridge.broadcast(string.format(
        '|cFF4ADE80【布防倒计时 %d 秒】全队立刻用防护墙堵口、架炮台和弹药箱，尸潮马上抵达！|r',
        prep_sec
    ))
    return true
end

---检查并登机撤离所有位于登机圈内的存活玩家
local function check_boarding_players()
    local ext = State.extraction
    local ecfg = ext.point_cfg
    local center = ext.center_point
    if not ecfg or not center then
        return
    end

    if State.current_map_cfg.rules.disable_early_solo then
        local active = State.get_active_players()
        for _, pdata in ipairs(active) do
            if pdata.downed or pdata.hero:get_point():get_distance_with(center) > ecfg.boarding_radius then
                return
            end
        end
    end

    for _, pdata in y3.util.sortPairs(State.players) do
        if pdata.alive and not pdata.downed and not pdata.extracted and pdata.hero and pdata.hero:is_alive() then
            if pdata.hero:get_point():get_distance_with(center) <= ecfg.boarding_radius then
                pdata.extracted = true
                pdata.hero:stop()
                pdata.hero:remove()
                pdata.exit_id = ecfg.id
                ArchiveSystem.settle_player(pdata, true, Defense.mult(ext))
                HudBridge.broadcast(string.format(
                    '|cFF4ADE80%s 已成功登上救援载具！带货撤离！|r',
                    HudBridge.display_name(pdata)
                ))
            end
        end
    end

    if ExtractionSystem.on_check_match_end then
        ExtractionSystem.on_check_match_end()
    end
end

---启动 1 秒一次的撤离状态机循环
function ExtractionSystem.start()
    y3.ltimer.loop(1.0, function()
        if not State.started or State.ended then
            return
        end
        local ext = State.extraction
        if not ext.active or not ext.point_cfg then
            return
        end

        local ecfg = ext.point_cfg
        if ext.stage == 'hold' then
            local occupied = false
            for _, p in ipairs(State.get_active_players()) do
                if not p.downed and p.hero:get_point():get_distance_with(ext.center_point) <= 1100 then
                    occupied = true
                    break
                end
            end
            if not occupied then
                if not ext.paused then HudBridge.broadcast('阵地无人防守，倒计时暂停！请返回信标1100范围。') end
                ext.paused = true
                return
            end
            if ext.paused then HudBridge.broadcast('防线恢复，继续守点。') end
            ext.paused = false
        end
        ext.stage_left_sec = ext.stage_left_sec - 1.0

        if ext.stage == 'prep' then
            if ext.stage_left_sec == 15 then
                HudBridge.broadcast('|cFFFFC107距离尸潮抵达还有 15 秒！检查枪械弹匣与炮台朝向！|r')
            end
            if ext.stage_left_sec <= 0 then
                ext.stage = 'hold'
                local has_turbo = ext.duration < ecfg.hold_seconds
                ext.stage_left_sec = ext.duration
                ext.hold_elapsed_sec = 0
                HudBridge.play_sfx_2d('night_siren', nil)
                Soundscape.hold('extraction')
                HudBridge.broadcast(string.format(
                    '|cFFEF4444【尸潮来袭！】死守阵地 %d 秒%s，撑到武装直升机进场！|r',
                    ext.stage_left_sec, has_turbo and '（高频信标已加速）' or ''
                ))
            end

        elseif ext.stage == 'hold' then
            ext.hold_elapsed_sec = ext.hold_elapsed_sec + 1.0

            for wave_idx, wave in ipairs(ecfg.waves) do
                if not ext.spawned_waves[wave_idx] and ext.hold_elapsed_sec >= wave.at_sec then
                    ext.spawned_waves[wave_idx] = true
                    local counts = ExtractionSystem.wave_counts(ecfg, wave_idx)
                    HudBridge.broadcast(string.format(
                        '|cFFFF6B6B【撤离尸潮第 %d/%d 波】大量丧尸正在逼近防线！|r',
                        wave_idx, #ecfg.waves
                    ))
                    Defense.wave(ext, counts)
                end
            end

            Defense.hold_tick(ext)
            if ext.stage_left_sec <= 0 then
                ext.stage = 'boarding'
                ext.stage_left_sec = ecfg.boarding_window
                local vehicle = VEHICLES[State.current_map_cfg.rules.extract_vehicle]
                HudBridge.play_sfx_3d(vehicle.sfx, ext.center_point, true)
                HudBridge.spawn_vfx('heli_landing_dust', ext.center_point, { scale = 2.0, time = 4.0 })
                ext.heli_unit = Assets.create_fixture(y3.player.get_by_id(1), vehicle.unit, ext.center_point, 0)
                HudBridge.broadcast(string.format(vehicle.arrive, ecfg.boarding_window))
            end

        elseif ext.stage == 'boarding' then
            check_boarding_players()
            if ext.stage_left_sec <= 0 and not State.ended then
                if ext.heli_unit and ext.heli_unit:is_alive() then
                    ext.heli_unit:remove()
                end
                if ext.beacon_unit and ext.beacon_unit:is_alive() then
                    ext.beacon_unit:remove()
                end
                ext.active = false
                ext.stage = 'idle'
                Soundscape.release('extraction')
                HudBridge.broadcast('|cFFFF9800救援载具已离场！未登机队员请立即重整并再次呼叫撤离！|r')
            end
        end
    end)
end

return ExtractionSystem
