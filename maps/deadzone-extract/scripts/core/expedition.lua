local ROOT = (...):match('^(.*)scripts%.') or ''
local Config = require(ROOT .. 'configs.expedition')
local IDs = require(ROOT .. 'configs.editor_ids')
local Zones = require(ROOT .. 'configs.map_zones')
local Fort = require(ROOT .. 'configs.fortifications')
local State = require(ROOT .. 'scripts.core.state')
local Noise = require(ROOT .. 'scripts.core.noise_system')
local Zombies = require(ROOT .. 'scripts.core.zombie_ai')
local Weapon = require(ROOT .. 'scripts.core.weapon_system')
local Inventory = require(ROOT .. 'scripts.core.inventory_system')
local Hud = require(ROOT .. 'scripts.ui.hud_bridge')
local Expedition = {}
local sites = {}

local function describe(site)
    local s = site.cfg
    local reward = s.price and '局内赏金 $1500 换随机炮台' or '全队工事补给'
    if s.cargo then
        local cargo = Config.cargo[s.cargo]
        reward = cargo.name..' $'..cargo.value..' · '..cargo.hint
    end
    return string.format('%s (%d,%d) %s',s.name,site.x,site.y,reward)
end

function Expedition.route(p)
    if State.game_mode_id == 'endless_hold' then
        Hud.notify(p.player, '每5波清场后输入 -extract_now 可全队撤离。')
        return
    end
    local left = State.deadline() - State.elapsed_sec
    Hud.notify(p.player, '距城陷 '..Hud.format_time(left)..'，靠近撤离点按 X 呼救。')
    local here = p.hero:get_point()
    Hud.notify(p.player, string.format('当前位置 (%.0f,%.0f) · 上北右东',here:get_x(),here:get_y()))
    if State.current_map_id==2 and State.power_switches_on < State.power_switches_req then
        Hud.notify(p.player, '合闸点 (-1200,-900) / (900,400) / (2100,-600)，靠近按 F。')
    elseif State.current_map_id==3 and not State.power_unlocked then
        Hud.notify(p.player, '先击杀 (3400,3400) 的守门暴君。')
    end
    for _, id in ipairs(State.current_map_cfg.extraction_ids) do
        local e = Zones.EXTRACTION_POINTS[id]
        local pt = IDs.get_point(e.point_key, State.current_map_id)
        local dx, dy = pt.x-here:get_x(), pt.y-here:get_y()
        local dir = (math.abs(dy)<200 and '' or dy>0 and '北' or '南')..(math.abs(dx)<200 and '' or dx>0 and '东' or '西')
        local distance = math.sqrt(dx*dx+dy*dy)
        local bearing = distance<=750 and '可呼救' or dir..math.floor(distance)
        Hud.notify(p.player, string.format('%s [%s] ×%.2f · 常规需%d秒',e.name,bearing,e.reward_mult,e.prep_seconds+e.hold_seconds))
    end
    for _, site in ipairs(sites) do
        if not site.done and (site.open or p.profile.base.intel) then
            Hud.notify(p.player, (site.open and 'F ' or Hud.format_time(site.at)..' 开放 ')..describe(site))
        end
    end
end

local function claim(site, p)
    local s = site.cfg
    if s.price and p.cash_earned < s.price then
        Hud.notify(p.player, '需要局内赏金 $'..s.price..'，当前 $'..p.cash_earned)
        return
    end
    if s.cargo then
        local cargo = Config.cargo[s.cargo]
        if not Inventory.add_item(p, {kind='cargo',id=s.cargo,value=cargo.value}) then return end
        Weapon.refresh_speed(p)
        Hud.broadcast(p.player:get_name()..' 携带 '..cargo.name..'，无法放入安全箱。'..cargo.hint)
        if s.cargo == 'virus' then
            State.cleared_nest = site.point
            Hud.broadcast('巢穴已清除，附近游荡感染者停止补充。')
        end
    elseif s.price then
        local id = math.random(2) == 1 and 'turret_mg' or 'turret_shotgun'
        if not Inventory.add_item(p,{kind='fort',id=id,value=Fort.get(id).value}) then return end
        p.cash_earned = p.cash_earned - s.price
        Hud.notify(p.player, '交易成功，获得'..Fort.get(id).name)
    else
        for _, ally in ipairs(State.get_active_players()) do
            if not Inventory.add_item(ally,{kind='fort',id='wall_riot',value=900}) then
                ally.cash_earned = ally.cash_earned + 900
            end
        end
        Hud.broadcast('车队获救！每人获得一堵防爆墙，背包满则折算 $900。')
    end
    site.done = true
    if site.unit and site.unit:is_alive() then site.unit:remove() end
end

function Expedition.interact(p)
    for _, site in ipairs(sites) do
        if site.open and not site.done and p.hero:get_point():get_distance_with(site.point) <= 340 then
            if site.secured or site.cfg.price then
                claim(site,p)
            elseif not site.progress then
                site.progress = 0
                Noise.emit(site.point,2100,true)
                local strong = site.cfg.seconds >= 25
                Zombies.spawn_horde_staggered(site.point,{0,120,240},
                    {walker=16,runner=9,boomer=2,tyrant=strong and 1 or nil},1100)
                Hud.broadcast(site.cfg.name..'警报！队伍在600范围内坚守'..site.cfg.seconds..'秒，离开暂停。')
            else
                Hud.notify(p.player, '剩余 '..(site.cfg.seconds-site.progress)..' 秒，至少留一人守点。')
            end
            return true
        end
    end
    return false
end

local function tick(site)
    if site.done or State.elapsed_sec < site.at then return end
    if not site.open and State.extraction.active then return end
    if not site.open then
        site.open = true
        local key = IDs.units.loot_crate
        if key and key > 0 then
            site.unit = y3.unit.create_unit(y3.player.get_by_id(1),key,site.point,0)
        end
        Hud.spawn_vfx('flare_red_smoke',site.point,{time=60,scale=1.3})
        Hud.broadcast('【无线电】'..describe(site)..'，靠近按 F。')
    end
    if not site.progress or site.secured then return end
    for _, p in ipairs(State.get_active_players()) do
        if not p.downed and p.hero:get_point():get_distance_with(site.point) <= 600 then
            site.progress = site.progress + 1
            if site.progress >= site.cfg.seconds then
                site.secured = true
                Hud.broadcast(site.cfg.name..'已控制！靠近按 F 领取，特殊货物占一格且阵亡丢失。')
            end
            return
        end
    end
end

function Expedition.start()
    sites = {}
    local pool = {1,2,3,4,5,6}
    local times = State.game_mode_id == 'blitz' and {90,240,420} or {180,480,720}
    local positions = Config.positions[State.current_map_id]
    for _, at in ipairs(times) do
        local i = table.remove(pool, math.random(#pool))
        local s = Config.sites[i]
        local pos = positions and positions[i] or {s.x,s.y}
        sites[#sites+1] = {cfg=s,at=at,x=pos[1],y=pos[2],point=y3.point.create(pos[1],pos[2],0)}
    end
    if State.current_map_id == 3 then
        Zombies.spawn_one('tyrant',y3.point.create(3400,3400,0))
        Hud.broadcast('在 (3400,3400) 击杀守门暴君，夺取电源密钥。')
    end
    for _, p in ipairs(State.get_active_players()) do
        if p.profile.base.intel then Expedition.route(p) end
    end
    y3.ltimer.loop(1,function(timer)
        if State.ended then timer:remove() return end
        for _, site in ipairs(sites) do tick(site) end
        for _, p in ipairs(State.get_active_players()) do
            if not p.downed then
                local pt = p.hero:get_point()
                if p.last_step and pt:get_distance_with(p.last_step) > 40 and not State.extraction.active then
                    Noise.emit(pt,p.sneaking and 80 or 330,true)
                end
                p.last_step = pt
                if State.elapsed_sec % 15 == 0 and Inventory.has_cargo(p,'virus') then
                    Noise.emit(pt,1900,true)
                end
            end
        end
    end)
end

return Expedition
