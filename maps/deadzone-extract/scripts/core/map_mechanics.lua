--[[
    城市机关与环境压迫：配电箱、视野、毒雾、战区道具
    ================================================================
    - 机关位置来自本局城市的地标，需要几座由地图规则 power_switches_req 决定。
    - 道具按配置里的 effect 查处理表执行。
    - 毒雾只在规则指定的片区内消耗滤芯。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local TacticalDepth      = require(ROOT .. 'configs.tactical_depth')
local ArmorAndThrowables = require(ROOT .. 'configs.armor_and_throwables')
local GameBalance        = require(ROOT .. 'configs.game_balance')
local State              = require(ROOT .. 'scripts.core.state')
local Assets             = require(ROOT .. 'scripts.core.assets')
local City               = require(ROOT .. 'scripts.core.city')
local Tuning             = require(ROOT .. 'scripts.core.tuning')
local HudBridge          = require(ROOT .. 'scripts.ui.hud_bridge')
local NoiseSystem        = require(ROOT .. 'scripts.core.noise_system')

local MapMechanics = {}

-- 延迟注入回调，避免与 weapon_system / zombie_ai 循环依赖
MapMechanics.on_refresh_speed = nil
MapMechanics.on_spawn_ambush  = nil

local SWITCH_KEYS = { 'switch_1', 'switch_2', 'switch_3' }
local FILTER_WARN_SEC = 45

---@type table[] { point, unit?, idx, activated }
local power_switches = {}

---选定城市后布置机关、发放滤芯
function MapMechanics.setup_for_current_map()
    power_switches = {}
    local rules = State.current_map_cfg.rules
    State.power_switches_on  = 0
    local immediate = State.rogue_enabled and State.game_mode_id ~= 'endless_hold'
    State.power_switches_req = immediate and 0 or rules.power_switches_req
    if immediate then State.power_unlocked = true end

    if State.power_switches_req > 0 then
        for idx, key in ipairs(SWITCH_KEYS) do
            local point = City.landmark_point(key)
            power_switches[idx] = {
                point = point, idx = idx, activated = false,
                unit = Assets.create_fixture(y3.player.get_by_id(1), 'power_switch', point, 0),
            }
        end
        HudBridge.broadcast(string.format(
            '|cFFFACC15【轨道断电】全城有 %d 座配电箱，合上其中 %d 座才能呼叫撤离列车。按 M 查看位置。|r',
            #SWITCH_KEYS, rules.power_switches_req))
    end

    if rules.toxic_fog_enabled then
        local kit = ArmorAndThrowables.CAMP_SHOP.boosters.hazmat_kit
        for _, pdata in y3.util.sortPairs(State.players) do
            pdata.filter_left_sec = rules.starter_filter_sec + (pdata.boosters.hazmat_kit and kit.extra_filter or 0)
        end
        HudBridge.broadcast(string.format(
            '|cFF4ADE80【毒雾警告】核心研究所内弥漫毒雾，每人滤芯 %d 秒。沿途可搜 CBRN 滤芯，按 T 分给队友。|r',
            rules.starter_filter_sec))
    end
end

---给路线提示用：尚未合闸的配电箱
---@return table[]
function MapMechanics.pending_switches()
    local list = {}
    for _, sw in ipairs(power_switches) do
        if not sw.activated then
            list[#list + 1] = sw
        end
    end
    return list
end

local function flip(pdata, sw)
    sw.activated = true
    State.power_switches_on = State.power_switches_on + 1
    HudBridge.play_sfx_3d('power_switch_on', sw.point, true)
    NoiseSystem.emit(sw.point, 2000, true)
    MapMechanics.on_spawn_ambush(sw.point, { 0, 120, 240 }, { walker = 6, runner = 4, hunter = 1 }, 950)
    HudBridge.broadcast(string.format('|cFFFACC15【合闸】%s 接通了 %d 号配电箱（%d / %d），轰鸣声引来了尸群！|r',
        HudBridge.display_name(pdata), sw.idx, State.power_switches_on, State.power_switches_req))
    if State.power_switches_on == State.power_switches_req then
        HudBridge.broadcast('|cFF4ADE80【供电恢复】现在可以前往撤离点按 X 呼叫列车！|r')
    end
end

---@return string?
function MapMechanics.prompt(pdata)
    if State.power_switches_on >= State.power_switches_req then
        return nil
    end
    local here = pdata.hero:get_point()
    for _, sw in ipairs(power_switches) do
        if not sw.activated and sw.point:get_distance_with(here) <= 360 then
            return string.format('F 合上 %d 号配电箱（会引来尸群）', sw.idx)
        end
    end
end

---靠近配电箱按 F 合闸
---@param pdata table
---@param force_remote boolean? 测试指令：直接合上下一座
---@return boolean handled
function MapMechanics.try_flip_power_switch(pdata, force_remote)
    if State.power_switches_on >= State.power_switches_req then
        return false
    end
    local here = pdata.hero:get_point()
    for _, sw in ipairs(power_switches) do
        if not sw.activated and (force_remote or sw.point:get_distance_with(here) <= 360) then
            flip(pdata, sw)
            return true
        end
    end
    return false
end

-- ============================================================================
-- 战区道具
-- ============================================================================

---@type table<string, fun(pdata: table, cfg: table)>
local GADGETS = {}

function GADGETS.decoy(pdata, cfg)
    local origin = pdata.hero:get_point()
    local rad = math.rad(pdata.hero:get_facing() or 0)
    local drop = City.open_point(origin:get_x() + math.cos(rad) * 650, origin:get_y() + math.sin(rad) * 650)
    HudBridge.notify(pdata.player, string.format('|cFF4ADE80投出 %s，%d 秒内持续引走尸群。|r', cfg.name, cfg.duration))
    HudBridge.spawn_vfx(cfg.vfx, drop, { scale = 1.2, time = cfg.duration })
    y3.ltimer.loop_count(1.5, cfg.duration // 1.5, function()
        if not State.ended then
            HudBridge.play_sfx_3d(cfg.sfx, drop, true)
            NoiseSystem.emit(drop, cfg.noise_radius, true)
        end
    end)
end

function GADGETS.thermal(pdata, cfg)
    pdata.has_thermal = true
    HudBridge.notify(pdata.player, string.format('|cFFC084FC【%s】已佩戴：黑暗视野惩罚解除，对特感伤害 +%d%%。|r',
        cfg.name, math.floor(cfg.special_dmg_bonus * 100 + 0.5)))
end

function GADGETS.filter(pdata, cfg)
    pdata.filter_left_sec = pdata.filter_left_sec + cfg.add_seconds
    HudBridge.notify(pdata.player, string.format('|cFF4ADE80已更换滤芯（+%d 秒），剩余安全呼吸 %d 秒。|r',
        cfg.add_seconds, math.floor(pdata.filter_left_sec)))
end

function GADGETS.stim(pdata, cfg)
    pdata.toxic_immune_end = y3.game.current_game_run_time() + cfg.immune_sec
    pdata.hero:add_hp(cfg.heal)
    MapMechanics.on_refresh_speed(pdata)
    y3.ltimer.wait(cfg.immune_sec + 0.1, function()
        MapMechanics.on_refresh_speed(pdata)
    end)
    HudBridge.notify(pdata.player, string.format('|cFFC084FC【%s】恢复 %d 生命，%d 秒内免疫毒雾、移速 +%d。|r',
        cfg.name, cfg.heal, cfg.immune_sec, cfg.speed_bonus))
end

function GADGETS.air_strike(pdata, cfg)
    State.air_strikes = State.air_strikes + cfg.charges
    HudBridge.broadcast(string.format('|cFF38BDF8%s 接通了空军频道，小队空中支援次数：%d（J 机炮扫射 / L 白磷）。|r',
        HudBridge.display_name(pdata), State.air_strikes))
end

---@param pdata table
---@param gadget_id string
---@return boolean
function MapMechanics.use_gadget(pdata, gadget_id)
    local cfg = TacticalDepth.get_gadget(gadget_id)
    if not cfg then
        return false
    end
    GADGETS[cfg.effect](pdata, cfg)
    return true
end

---使用背包里的战区道具（按键 U 或 -use <格号>）
---@param pdata table
---@param bag_index integer? 省略时用第一件
---@return boolean
function MapMechanics.use_bag_gadget(pdata, bag_index)
    if not State.ready(pdata) then
        return false
    end
    for i, item in ipairs(pdata.bag) do
        if item.kind == 'gadget' and item.owner_pid == pdata.player_id and (not bag_index or bag_index == i) then
            if MapMechanics.use_gadget(pdata, item.id) then
                table.remove(pdata.bag, i)
                return true
            end
            return false
        end
    end
    return false
end

-- ============================================================================
-- 视野与毒雾
-- ============================================================================

local function has_thermal_optic(pdata)
    local slot = pdata.weapons[pdata.active_slot]
    local optic = slot and slot.attachments and slot.attachments.optic
    return optic and TacticalDepth.get_attachment(optic).ignore_darkness or false
end

---@return number
function MapMechanics.vision_of(pdata)
    local v = GameBalance.VISION
    if pdata.has_thermal or pdata.boosters.night_optics_kit or has_thermal_optic(pdata) then
        return v.thermal
    end
    if State.fort_covering(pdata.hero:get_point(), 'light_radius') then
        return v.floodlight
    end
    if Tuning.flag(pdata, 'lowlight') then
        return v.day
    end
    return v[State.phase] or v.day
end

local function update_vision(pdata)
    local radius = MapMechanics.vision_of(pdata)
    if pdata.last_vision ~= radius then
        pdata.last_vision = radius
        pdata.hero:set_day_vision(radius)
    end
end

local function update_fog(pdata, rules, now)
    local here = pdata.hero:get_point()
    if now < pdata.toxic_immune_end or City.district_at(here:get_x(), here:get_y()) ~= rules.fog_district then
        return
    end
    local before = pdata.filter_left_sec
    pdata.filter_left_sec = math.max(0, before - 1)
    if before > FILTER_WARN_SEC and pdata.filter_left_sec <= FILTER_WARN_SEC then
        HudBridge.notify(pdata.player, '|cFFFF9800滤芯仅剩 45 秒，离开研究所、按 U 换滤芯或按 T 向队友求助。|r')
    end
    if pdata.filter_left_sec > 0 then
        return
    end
    if math.floor(now) % 3 == 0 then
        HudBridge.play_sfx_2d('gas_cough', pdata.player)
        HudBridge.notify(pdata.player, '|cFFEF4444滤芯耗尽，毒雾正在侵蚀生命！|r')
    end
    local dmg = math.max(1, math.floor(rules.toxic_dps * (pdata.boosters.hazmat_kit and ArmorAndThrowables.CAMP_SHOP.boosters.hazmat_kit.toxic_dmg_mult or 1)))
    local hp = pdata.hero:get_hp()
    if hp > dmg then
        pdata.hero:set_hp(hp - dmg)
    else
        pdata.hero:damage({ target = pdata.hero, type = '物理', damage = dmg, no_miss = true })
    end
end

function MapMechanics.start()
    y3.ltimer.loop(1.0, function()
        if not State.started or State.ended then
            return
        end
        local rules = State.current_map_cfg.rules
        local now = y3.game.current_game_run_time()
        for _, pdata in ipairs(State.get_active_players()) do
            update_vision(pdata)
            if rules.toxic_fog_enabled then
                update_fog(pdata, rules, now)
            end
        end
    end)
end

return MapMechanics
