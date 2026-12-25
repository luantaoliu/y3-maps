--[[
    三张战区地图专属差异化玩法与视野/环境压迫引擎（Map Mechanics v1.4）
    ================================================================
    v1.4 核心升级：
    1. 实装真实昼夜/地铁暗黑视野系统（unit:set_day_vision）：白天 1650 / 黄昏 1150 / 深夜 900；
       探照灯、便携发电机、热成像护目镜、微光夜视套件与热成像瞄具可破除黑暗！
    2. 图 02 合闸配电箱触发小股尸群反扑；图 03 核心冷库区域毒雾滤芯消耗 1.5x；接入【生化防化增强包】。
    3. 专属道具改为可控背包使用（按键 U 或 -use <格号>），实装生化强心剂 +45 移速与自动到期还原。
    4. 统一驱动【生化自爆】词缀遗留的 5 秒剧毒血池伤害。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local EditorIDs          = require(ROOT .. 'configs.editor_ids')
local Rarity             = require(ROOT .. 'configs.rarity')
local TacticalDepth      = require(ROOT .. 'configs.tactical_depth')
local MapsRoster         = require(ROOT .. 'configs.maps_roster')
local ArmorAndThrowables = require(ROOT .. 'configs.armor_and_throwables')
local GameBalance        = require(ROOT .. 'configs.game_balance')
local State              = require(ROOT .. 'scripts.core.state')
local HudBridge          = require(ROOT .. 'scripts.ui.hud_bridge')
local NoiseSystem        = require(ROOT .. 'scripts.core.noise_system')

local MapMechanics = {}

-- 延迟注入回调，避免与 weapon_system / zombie_ai 循环依赖
MapMechanics.on_refresh_speed = nil
MapMechanics.on_spawn_ambush  = nil

---@type table<integer, table> 图2配电箱实体表
local power_switches = {}

---初始化当前地图的专属场景实体与玩家状态（切图或开局时调用）
function MapMechanics.setup_for_current_map()
    for uid, sw in y3.util.sortPairs(power_switches) do
        if sw.unit and sw.unit:is_alive() then
            sw.unit:remove()
        end
        power_switches[uid] = nil
    end

    local mcfg = State.current_map_cfg or MapsRoster.get(1)
    local rules = mcfg.rules or {}
    State.power_switches_on  = 0
    State.power_switches_req = rules.power_switches_req or 0

    -- 图 02：在港口/地铁三个关键节点刷出区段配电箱
    if mcfg.id == 2 and State.power_switches_req > 0 then
        local sw_key = EditorIDs.units.power_switch
        local positions = {
            { x = -1200, y = -900 },
            { x =   900, y =  400 },
            { x =  2100, y = -600 },
        }
        for idx, pos in ipairs(positions) do
            if sw_key and sw_key > 0 then
                local pt = y3.point.create(pos.x, pos.y, 0)
                local u = y3.unit.create_unit(y3.player.get_by_id(1), sw_key, pt, 0)
                if u then
                    power_switches[u:get_id()] = { unit = u, idx = idx, activated = false }
                end
            end
        end
        HudBridge.broadcast(string.format(
            '|cFFFACC15【图02 地铁轨道断电！】必须找到并拉通 %d 座配电箱合闸供电，才能呼叫重装甲撤离列车！|r',
            State.power_switches_req
        ))
    end

    -- 图 03：初始化全员防毒面具滤芯倒计时（接入【生化防化增强包】+150 秒）
    if rules.toxic_fog_enabled then
        local base_sec = rules.starter_filter_sec or 240
        local hcfg = ArmorAndThrowables.CAMP_SHOP.boosters.hazmat_kit
        for _, pdata in y3.util.sortPairs(State.players) do
            local bonus = (pdata.boosters and pdata.boosters.hazmat_kit) and (hcfg.extra_filter or 150) or 0
            pdata.filter_left_sec  = base_sec + bonus
            pdata.toxic_immune_end = 0
        end
        HudBridge.broadcast(string.format(
            '|cFF4ADE80【图03 生化毒雾警告！】研究所已全面泄露毒雾！基础滤芯 %d 秒（核心冷库区消耗 1.5x），请沿途搜寻【CBRN 滤芯】或按 T 互助！|r',
            base_sec
        ))
    end
end

---【图01专属】投出便携发声诱饵弹（9 秒持续吸引周围丧尸离开）
---@param pdata table
function MapMechanics.use_decoy_grenade(pdata)
    local gcfg = TacticalDepth.get_gadget('decoy_grenade')
    local origin = pdata.hero:get_point()
    local rad = math.rad(pdata.hero:get_facing() or 0)
    local drop_pt = y3.point.create(origin:get_x() + math.cos(rad) * 650, origin:get_y() + math.sin(rad) * 650, 0)

    HudBridge.notify(pdata.player, '|cFF4ADE80投出【便携发声诱饵弹】！9 秒内将持续把整条街的丧尸引开！|r')
    HudBridge.spawn_vfx(gcfg.vfx, drop_pt, { scale = 1.2, time = gcfg.duration })

    local pulses = math.floor(gcfg.duration / 1.5)
    y3.ltimer.loop_count(1.5, pulses, function()
        if State.ended then return end
        HudBridge.play_sfx_3d(gcfg.sfx, drop_pt, true)
        NoiseSystem.emit(drop_pt, gcfg.noise_radius, true)
    end)
end

---【图02专属】靠近配电箱按 F 合闸供电（附带小波警报反扑！）
---@param pdata table
---@param force_remote boolean?
---@return boolean handled
function MapMechanics.try_flip_power_switch(pdata, force_remote)
    if State.power_switches_req <= 0 then
        return false
    end
    local hpt = pdata.hero:get_point()
    for _, sw in y3.util.sortPairs(power_switches) do
        if not sw.activated and sw.unit and sw.unit:is_alive() then
            if force_remote or sw.unit:get_point():get_distance_with(hpt) <= 360 then
                sw.activated = true
                State.power_switches_on = (State.power_switches_on or 0) + 1
                local pt = sw.unit:get_point()
                HudBridge.play_sfx_3d('power_switch_on', pt, true)
                NoiseSystem.emit(pt, 2000, true)
                if MapMechanics.on_spawn_ambush then
                    MapMechanics.on_spawn_ambush(pt, { 0, 120, 240 }, { walker = 6, runner = 4, hunter = 1 }, 950)
                end
                HudBridge.broadcast(string.format(
                    '|cFFFACC15【配电箱合闸！】%s 启动了 %d 号变电节点（进度 %d / %d）！供电轰响引来了周围尸群！|r',
                    HudBridge.display_name(pdata), sw.idx, State.power_switches_on, State.power_switches_req
                ))
                if State.power_switches_on >= State.power_switches_req then
                    HudBridge.broadcast('|cFF4ADE80【地铁主轨道供电恢复！】现已可前往站台按 X 呼叫【重装甲撤离列车】！|r')
                end
                return true
            end
        end
    end
    if force_remote and State.power_switches_on < State.power_switches_req then
        State.power_switches_on = State.power_switches_on + 1
        HudBridge.broadcast(string.format('【测试合闸】地铁供电进度：%d / %d', State.power_switches_on, State.power_switches_req))
        return true
    end
    return false
end

---【图02专属】计算某座自动炮台是否受到附近便携发电机（portable_generator）的电力超频加成
---@param turret_point Point
---@return number boost_mult
function MapMechanics.get_generator_boost(turret_point)
    if not turret_point then
        return 1.0
    end
    for _, fdata in y3.util.sortPairs(State.fortifications) do
        if fdata.unit and fdata.unit:is_alive() and fdata.cfg and fdata.cfg.id == 'portable_generator' then
            if fdata.unit:get_point():get_distance_with(turret_point) <= (fdata.cfg.buff_radius or 650) then
                return fdata.cfg.turret_boost or 1.25
            end
        end
    end
    return 1.0
end

---使用当前地图专属道具（decoy_grenade / thermal_goggles / gas_filter / bio_stim）
---@param pdata table
---@param gadget_id string
---@return boolean
function MapMechanics.use_gadget(pdata, gadget_id)
    local gcfg = TacticalDepth.get_gadget(gadget_id)
    if not gcfg then
        return false
    end
    if gadget_id == 'decoy_grenade' then
        MapMechanics.use_decoy_grenade(pdata)
        return true
    elseif gadget_id == 'thermal_goggles' then
        pdata.has_thermal = true
        HudBridge.notify(pdata.player, '|cFFC084FC【热成像护目镜已佩戴】暗黑视野惩罚解除，对特感伤害 +12%！|r')
        return true
    elseif gadget_id == 'gas_filter' then
        pdata.filter_left_sec = (pdata.filter_left_sec or 0) + gcfg.add_seconds
        HudBridge.notify(pdata.player, string.format(
            '|cFF4ADE80已更换 CBRN 防毒滤芯（+%d 秒），当前剩余安全呼吸 %d 秒！|r',
            gcfg.add_seconds, math.floor(pdata.filter_left_sec)
        ))
        return true
    elseif gadget_id == 'bio_stim' then
        local now = y3.game.current_game_run_time()
        pdata.toxic_immune_end = now + gcfg.immune_sec
        if pdata.hero and pdata.hero:is_alive() then
            pdata.hero:add_hp(gcfg.heal)
        end
        if MapMechanics.on_refresh_speed then
            MapMechanics.on_refresh_speed(pdata)
            y3.ltimer.wait(gcfg.immune_sec + 0.1, function()
                if MapMechanics.on_refresh_speed then
                    MapMechanics.on_refresh_speed(pdata)
                end
            end)
        end
        HudBridge.notify(pdata.player, string.format(
            '|cFFC084FC【注射生化强心剂！】恢复 %d 生命，%d 秒内完全免疫毒雾并获得 +45 移速爆发！|r',
            gcfg.heal, gcfg.immune_sec
        ))
        return true
    end
    return false
end

---从背包中可控使用战区专属道具（按键 U 或 -use <格号>）
---@param pdata table
---@param bag_index integer? 省略时自动使用背包里第一件 gadget
---@return boolean
function MapMechanics.use_bag_gadget(pdata, bag_index)
    if not State.ready(pdata) then return false end
    local target_idx = nil
    if bag_index and bag_index > 0 then
        local it = pdata.bag[bag_index]
        if it and it.owner_pid == pdata.player_id and it.kind == 'gadget' then
            target_idx = bag_index
        end
    else
        for idx, it in ipairs(pdata.bag) do
            if it.owner_pid == pdata.player_id and it.kind == 'gadget' then
                target_idx = idx
                break
            end
        end
    end
    if not target_idx then
        return false
    end
    local item = pdata.bag[target_idx]
    if MapMechanics.use_gadget(pdata, item.id) then
        table.remove(pdata.bag, target_idx)
        return true
    end
    return false
end

---判断玩家是否享有探照灯/发电机照明或热成像/夜视豁免
local function calc_player_vision(pdata)
    local vcfg = GameBalance.VISION
    local has_night_vision = pdata.has_thermal or (pdata.boosters and pdata.boosters.night_optics_kit)
    if not has_night_vision then
        local slot = pdata.weapons and pdata.weapons[pdata.active_slot]
        if slot and slot.attachments and slot.attachments.optic == 'thermal_scope' then
            has_night_vision = true
        end
    end
    if has_night_vision then
        return vcfg.thermal
    end
    if pdata.hero and pdata.hero:is_alive() then
        local hpt = pdata.hero:get_point()
        for _, fdata in y3.util.sortPairs(State.fortifications) do
            if fdata.unit and fdata.unit:is_alive() and fdata.cfg then
                if fdata.cfg.id == 'floodlight' and fdata.unit:get_point():get_distance_with(hpt) <= (fdata.cfg.vision_rad or 1800) then
                    return vcfg.floodlight
                elseif fdata.cfg.id == 'portable_generator' and fdata.unit:get_point():get_distance_with(hpt) <= (fdata.cfg.buff_radius or 650) then
                    return vcfg.floodlight
                end
            end
        end
    end
    if State.phase == 'night' then return vcfg.night end
    if State.phase == 'dusk' then return vcfg.dusk end
    return vcfg.day
end

---启动视野压迫、图 03 毒雾（含核心高毒区）与生化自爆血池每秒检测循环
function MapMechanics.start()
    y3.ltimer.loop(1.0, function()
        if not State.started or State.ended then
            return
        end
        local now = y3.game.current_game_run_time()
        local active = State.get_active_players()

        -- 1. 实时同步真实昼夜/暗黑/探照灯视野半径（安全兼容无此方法的测试替身）
        for _, pdata in ipairs(active) do
            if pdata.hero and pdata.hero.set_day_vision then
                local target_v = calc_player_vision(pdata)
                if pdata.last_vision ~= target_v then
                    pdata.last_vision = target_v
                    pdata.hero:set_day_vision(target_v)
                end
            end
        end

        -- 2. 处理【生化自爆】词缀遗留剧毒血池
        if State.active_toxic_pools and #State.active_toxic_pools > 0 then
            for i = #State.active_toxic_pools, 1, -1 do
                local pool = State.active_toxic_pools[i]
                if now >= pool.expire_at then
                    table.remove(State.active_toxic_pools, i)
                else
                    for _, pdata in ipairs(active) do
                        if not pdata.downed and now >= (pdata.toxic_immune_end or 0)
                            and pdata.hero:get_point():get_distance_with(pool.point) <= pool.radius then
                            local hp = pdata.hero:get_hp()
                            if hp > pool.dps then
                                pdata.hero:set_hp(hp - pool.dps)
                            else
                                pdata.hero:damage({ target = pdata.hero, type = '物理', damage = pool.dps, no_miss = true })
                            end
                        end
                    end
                end
            end
        end

        -- 3. 图 03 研究所生化毒雾（核心冷库区消耗 1.5x，防化增强包毒伤减半）
        local mcfg = State.current_map_cfg or MapsRoster.get(1)
        local rules = mcfg.rules or {}
        if not rules.toxic_fog_enabled then
            return
        end

        local base_toxic_dps = rules.toxic_dps or 8
        local core_c = rules.toxic_core_center
        local core_r = rules.toxic_core_radius or 1500

        for _, pdata in ipairs(active) do
            if now >= (pdata.toxic_immune_end or 0) then
                local drain = 1.0
                if core_c and pdata.hero and pdata.hero:is_alive() then
                    local hpt = pdata.hero:get_point()
                    local dx, dy = hpt:get_x() - core_c.x, hpt:get_y() - core_c.y
                    if (dx * dx + dy * dy) <= (core_r * core_r) then
                        drain = 1.5
                    end
                end
                local prev_f = pdata.filter_left_sec or 0
                pdata.filter_left_sec = math.max(0, prev_f - drain)
                if prev_f > 45 and pdata.filter_left_sec <= 45 then
                    HudBridge.notify(pdata.player, '|cFFFF9800警告：防毒面具滤芯仅剩 45 秒！快搜箱找滤芯、按 T 向队友求助或呼叫撤离！|r')
                elseif pdata.filter_left_sec <= 0 then
                    if math.floor(now) % 3 == 0 then
                        HudBridge.play_sfx_2d('gas_cough', pdata.player)
                        HudBridge.notify(pdata.player, '|cFFEF4444防毒滤芯已耗尽！毒雾正在侵蚀生命，按 U 用滤芯或注射强心剂！|r')
                    end
                    local dmg_mult = (pdata.boosters and pdata.boosters.hazmat_kit) and 0.50 or 1.0
                    local dmg = math.max(1, math.floor(base_toxic_dps * dmg_mult))
                    local hp = pdata.hero:get_hp()
                    if hp > dmg then
                        pdata.hero:set_hp(hp - dmg)
                    else
                        pdata.hero:damage({ target = pdata.hero, type = '物理', damage = dmg, no_miss = true })
                    end
                end
            end
        end
    end)
end

return MapMechanics
