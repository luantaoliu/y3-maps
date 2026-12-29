--[[
    远征事件：每局从 6 个事件里抽 3 个，落在城市地标上
    ================================================================
    靠近按 F 启动 → 队伍守点 → 领取特殊货物 / 救援奖励；黑市直接花赏金。
    路线提示（M）也在这里：撤离点、配电箱、守门暴君、通讯支点和事件的方位。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Plan = require(ROOT .. 'scripts.core.evacuation_plan')
local Config         = require(ROOT .. 'configs.expedition')
local Zones          = require(ROOT .. 'configs.map_zones')
local Fortifications = require(ROOT .. 'configs.fortifications')
local State          = require(ROOT .. 'scripts.core.state')
local City           = require(ROOT .. 'scripts.core.city')
local Assets         = require(ROOT .. 'scripts.core.assets')
local Soundscape     = require(ROOT .. 'scripts.core.soundscape')
local Noise          = require(ROOT .. 'scripts.core.noise_system')
local ZombieAI       = require(ROOT .. 'scripts.core.zombie_ai')
local WeaponSystem   = require(ROOT .. 'scripts.core.weapon_system')
local Inventory      = require(ROOT .. 'scripts.core.inventory_system')
local MapMechanics   = require(ROOT .. 'scripts.core.map_mechanics')
local Safehouse      = require(ROOT .. 'scripts.core.safehouse')
local Hud            = require(ROOT .. 'scripts.ui.hud_bridge')

local Expedition = {}

local GUARD_RADIUS = 600
local STEP_NOISE, SNEAK_NOISE = 330, 80
local VIRUS_NOISE, VIRUS_EVERY = 1900, 15

local sites = {}

local function describe(site)
    local s = site.cfg
    local reward = s.price and ('局内赏金 $' .. s.price .. ' 换随机炮台') or '全队工事补给'
    if s.cargo then
        local cargo = Config.cargo[s.cargo]
        reward = cargo.name .. ' $' .. cargo.value .. ' · ' .. cargo.hint
    end
    return string.format('%s（%s）%s', s.name, City.district_name(site.x, site.y), reward)
end

-- ============================================================================
-- 路线
-- ============================================================================

local function report(p, label, point, extra)
    local here = p.hero:get_point()
    Hud.notify(p.player, string.format('%s：%s%s', label,
        City.bearing(here:get_x(), here:get_y(), point:get_x(), point:get_y()), extra or ''))
end

function Expedition.route(p)
    if State.game_mode_id == 'endless_hold' then
        Hud.notify(p.player, '每 5 波清场后输入 -extract_now 可全队撤离。')
        return
    end
    Hud.notify(p.player, State.extraction.active and ('全队已锁定 '..State.extraction.point_cfg.name) or '距城陷 ' .. Hud.format_time(State.deadline() - State.elapsed_sec) .. '，靠近撤离点按 X 呼救。')
    if State.power_switches_on < State.power_switches_req then
        for _, sw in ipairs(MapMechanics.pending_switches()) do
            report(p, sw.idx .. ' 号配电箱', sw.point, '，靠近按 F 合闸')
        end
    end
    if State.current_map_cfg.rules.require_power_key and not State.power_unlocked then
        report(p, '守门暴君', City.landmark_point('extract_helipad'), '，击杀后解锁呼救')
    end
    for _, id in ipairs(State.open_exits()) do
        local e = Zones.EXTRACTION_POINTS[id]
        report(p, City.exit_name(e), City.landmark_point(e.point_key),
            ' ' .. Plan.description(e))
    end
    report(p, '通讯支点', City.landmark_point('comms_hub'), '，接入可呼叫空中支援')
    local rest
    for _, house in ipairs(Safehouse.list()) do
        local here = p.hero:get_point()
        if house.transit and not house.served[p.player_id]
            and (not rest or house.point:get_distance_with(here) < rest.point:get_distance_with(here)) then
            rest = house
        end
    end
    if rest then
        report(p, rest.name, rest.point, '，可领补给、关门休整')
    end
    for _, site in ipairs(Expedition.known_sites(p)) do
        if not site.done then
            report(p, site.cfg.name, site.point, site.open and '，按 F 启动' or '，' .. Hud.format_time(site.at) .. ' 开放')
        end
    end
end

-- ============================================================================
-- 事件
-- ============================================================================

local function claim(site, p)
    local s = site.cfg
    if s.price and p.cash_earned < s.price then
        Hud.notify(p.player, '需要局内赏金 $' .. s.price .. '，当前 $' .. p.cash_earned)
        return
    end
    if s.cargo then
        local cargo = Config.cargo[s.cargo]
        if not Inventory.add_item(p, { kind = 'cargo', id = s.cargo, value = cargo.value }) then
            return
        end
        WeaponSystem.refresh_speed(p)
        Hud.broadcast(p.player:get_name() .. ' 携带 ' .. cargo.name .. '，无法放入安全箱。' .. cargo.hint)
        if s.clears_nest then
            State.cleared_nest = site.point
            Hud.broadcast('巢穴已清除，附近游荡感染者停止补充。')
        end
    elseif s.price then
        local fcfg = Fortifications.get(s.goods[math.random(1, #s.goods)])
        if not Inventory.add_item(p, { kind = 'fort', id = fcfg.id, value = fcfg.value }) then
            return
        end
        p.cash_earned = p.cash_earned - s.price
        Hud.notify(p.player, '交易成功，获得' .. fcfg.name)
    else
        local wall = Fortifications.get('wall_riot')
        for _, ally in ipairs(State.get_active_players()) do
            if not Inventory.add_item(ally, { kind = 'fort', id = wall.id, value = wall.value }) then
                State.award_cash(ally, wall.value)
            end
        end
        Hud.broadcast(State.uses_cash() and ('车队获救！每人获得一堵防爆墙，背包满则折算 $' .. wall.value .. '。') or '车队获救，已向有背包空位的队员发放防爆墙。')
    end
    site.done = true
    if site.unit then
        site.unit:remove()
    end
end

---@return string?
function Expedition.prompt(p)
    for _, site in ipairs(sites) do
        if site.open and not site.done and p.hero:get_point():get_distance_with(site.point) <= 340 then
            if site.secured then
                return 'F 领取' .. site.cfg.name .. '的货物'
            elseif site.cfg.price then
                return 'F 花 $' .. site.cfg.price .. ' 交易'
            elseif site.progress then
                return string.format('守点中，还差 %d 秒', site.cfg.seconds - site.progress)
            end
            return 'F 启动' .. site.cfg.name .. '（会引来尸群）'
        end
    end
end

---这名玩家知道位置的事件点：已开放的，加上情报中心提前侦察到的
---@return table[]
function Expedition.known_sites(p)
    local intel, list = Config.building(p.profile, 'intel'), {}
    for _, site in ipairs(sites) do
        if site.open or intel then
            list[#list + 1] = site
        end
    end
    return list
end

function Expedition.interact(p)
    for _, site in ipairs(sites) do
        if site.open and not site.done and p.hero:get_point():get_distance_with(site.point) <= 340 then
            if site.secured or site.cfg.price then
                claim(site, p)
            elseif not site.progress then
                site.progress = 0
                Noise.emit(site.point, 2100, true)
                Soundscape.raise('site', site.cfg.seconds)
                ZombieAI.spawn_horde_staggered(site.point, { 0, 120, 240 },
                    { walker = 16, runner = 9, boomer = 2, tyrant = site.cfg.seconds >= 25 and 1 or 0 }, 1100)
                Hud.broadcast(string.format('%s警报！队伍在 %d 范围内坚守 %d 秒，离开暂停。', site.cfg.name, GUARD_RADIUS, site.cfg.seconds))
            else
                Hud.notify(p.player, '剩余 ' .. (site.cfg.seconds - site.progress) .. ' 秒，至少留一人守点。')
            end
            return true
        end
    end
    return false
end

local function guarded(site)
    for _, p in ipairs(State.get_active_players()) do
        if not p.downed and p.hero:get_point():get_distance_with(site.point) <= GUARD_RADIUS then
            return true
        end
    end
    return false
end

local function tick(site)
    if site.done or State.elapsed_sec < site.at then
        return
    end
    if not site.open then
        if State.extraction.active then
            return
        end
        site.open = true
        site.unit = Assets.create_fixture(y3.player.get_by_id(1), 'loot_crate', site.point, 0)
        Hud.spawn_vfx('flare_red_smoke', site.point, { time = 60, scale = 1.3 })
        Hud.broadcast('【无线电】' .. describe(site) .. '，靠近按 F。')
    end
    if site.progress and not site.secured and guarded(site) then
        site.progress = site.progress + 1
        if site.progress >= site.cfg.seconds then
            site.secured = true
            Hud.broadcast(site.cfg.name .. '已控制！靠近按 F 领取，特殊货物占一格且阵亡丢失。')
        end
    end
end

local function step_noise(p)
    local pt = p.hero:get_point()
    if p.last_step and pt:get_distance_with(p.last_step) > 40 and not State.extraction.active then
        Noise.emit(pt, p.sneaking and SNEAK_NOISE or STEP_NOISE, false, 'step#' .. p.player_id)
    end
    p.last_step = pt
    if State.elapsed_sec % VIRUS_EVERY == 0 and Inventory.has_cargo(p, 'virus') then
        Noise.emit(pt, VIRUS_NOISE, true)
    end
end

function Expedition.start()
    sites = {}
    local pool = {}
    for i = 1, #Config.sites do
        local cfg = Config.sites[i]
        if State.uses_cash() or (not cfg.price and not cfg.cargo) then pool[#pool+1] = i end
    end
    local early = 1
    for _, p in ipairs(State.get_active_players()) do
        local intel = Config.building(p.profile, 'intel')
        early = math.min(early, intel and intel.early or 1)
    end
    for _, at in ipairs(Config.open_times[State.game_mode_id]) do
        if #pool==0 then break end
        local cfg = Config.sites[table.remove(pool, math.random(1, #pool))]
        local lm = City.landmark(cfg.landmark)
        sites[#sites + 1] = { cfg = cfg, at = math.floor(at * early), x = lm.x, y = lm.y, point = City.landmark_point(cfg.landmark) }
    end
    if State.current_map_cfg.rules.require_power_key and not State.rogue_raid then
        ZombieAI.spawn_one('tyrant', City.landmark_point('extract_helipad'))
        Hud.broadcast('停机坪有守门暴君，击杀后夺取电源密钥。按 M 查看方位。')
    end
    for _, p in ipairs(State.get_active_players()) do
        if Config.building(p.profile, 'intel') then
            Expedition.route(p)
        end
    end
    y3.ltimer.loop(1, function(timer)
        if State.ended then
            timer:remove()
            return
        end
        for _, site in ipairs(sites) do
            tick(site)
        end
        for _, p in ipairs(State.get_active_players()) do
            if not p.downed then
                step_noise(p)
            end
        end
    end)
end

return Expedition
