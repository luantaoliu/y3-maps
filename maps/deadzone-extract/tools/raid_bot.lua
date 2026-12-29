--[[
    自动玩家：在模拟环境里用真实脚本打完一整局
    ================================================================
    只通过按键、指令和移动参与，不直接改玩法状态，等同于真人操作。
    用途：整局冒烟测试，以及给胜率压测校准数值。
]]

local Bot = {}

local ZONE_COST = { green = 0, yellow = 1500, red = 4500 }

---按城市碰撞网格寻路：以目标格为源做一次广搜，所有单位共用
---@param M table 模拟环境
---@param City table
function Bot.install_nav(M, City)
    local layout = City.layout
    local w, cell, origin = layout.width, layout.cell, layout.origin
    local fields, order = {}, {}
    local function cell_of(p)
        return math.floor((p.x - origin) / cell), math.floor((p.y - origin) / cell)
    end
    local function center(ix, iy)
        return origin + ix * cell + cell / 2, origin + iy * cell + cell / 2
    end
    local solid = {}
    local function open(ix, iy)
        if ix < 0 or iy < 0 or ix >= w or iy >= w then
            return false
        end
        local i = iy * w + ix
        local v = solid[i]
        if v == nil or v.kind ~= layout.cells[i+1] or v.t < M.clock - 20 then
            local x, y = center(ix, iy)
            v = { t = M.clock, kind = layout.cells[i+1], blocked = City.is_blocked(x, y) }
            solid[i] = v
        end
        return not v.blocked
    end
    local function field(gx, gy)
        local key = gy * w + gx
        local f = fields[key]
        if f and f.t > M.clock - 20 then
            return f.dist
        end
        local dist, q, head = { [key] = 0 }, { gx, gy }, 1
        while q[head] do
            local x, y = q[head], q[head + 1]
            head = head + 2
            local d = dist[y * w + x] + 1
            for k = 1, 4 do
                local nx = x + (k == 1 and 1 or k == 2 and -1 or 0)
                local ny = y + (k == 3 and 1 or k == 4 and -1 or 0)
                if dist[ny * w + nx] == nil and open(nx, ny) then
                    dist[ny * w + nx] = d
                    q[#q + 1] = nx
                    q[#q + 1] = ny
                end
            end
        end
        fields[key] = { t = M.clock, dist = dist }
        order[#order + 1] = key
        if #order > 60 then
            fields[table.remove(order, 1)] = nil
        end
        return dist
    end
    function M.nav(from, goal)
        local fx, fy = cell_of(from)
        local gx, gy = cell_of(goal)
        if fx == gx and fy == gy then
            return goal
        end
        if not open(fx, fy) then
            local x, y = City.nearest_open(from.x, from.y)
            return M.point(x, y)
        end
        local dist = field(gx, gy)
        local best, bx, by = dist[fy * w + fx]
        if not best then
            return from
        end
        for dx = -1, 1 do
            for dy = -1, 1 do
                local d = dist[(fy + dy) * w + fx + dx]
                if d and d < best and open(fx + dx, fy + dy)
                    and (dx == 0 or dy == 0 or (open(fx + dx, fy) and open(fx, fy + dy))) then
                    best, bx, by = d, fx + dx, fy + dy
                end
            end
        end
        if not bx then
            -- 安全屋刚关门时旧距离表仍指向门内。原地等下一步重新寻路。
            fields[gy*w+gx]=nil
            return from
        end
        return M.point(center(bx, by))
    end
end

local Weapons = require('configs.weapons')
local Gear = require('configs.rogue_gear')
local Economy = require('scripts.core.economy')

local function nearest_threat(State, p)
    local best, count = nil, 0
    local x, y = p.hero.pt.x, p.hero.pt.y
    State.world:each_entity(x, y, 750, function(e, d)
        if e.zdata and e.zdata.unit:is_alive() and not State.world:occluded(x, y, e.cx, e.cy) then
            count = count + 1
            if not best or d < best.d then
                best = { d = d, x = e.cx, y = e.cy }
            end
        end
    end)
    return best, count
end

local RANK = { common = 1, uncommon = 2, rare = 3, epic = 4, legendary = 5, red = 6 }

---背包里有更好的枪就换上；手里的枪没子弹时，有子弹的都算更好
function Bot.upgrade_gun(M, p)
    local slot = p.weapons[p.active_slot]
    local cur = Weapons.get(slot.weapon_id)
    local dry = slot.unlimited or slot.mag + (p.ammo[cur.ammo_type] or 0) == 0
    for i, item in ipairs(p.bag) do
        if item.kind == 'weapon' then
            local w = Weapons.get(item.id)
            local new,old=Gear.unique(item.unique_id) or w,Gear.unique(slot.unique_id) or cur
            local rounds=(p.ammo[w.ammo_type] or 0)
            local loaded=item.slot and item.slot.mag or w.mag_size
            if (dry or RANK[new.rarity] > RANK[old.rarity]) and
                (rounds >= w.mag_size or p.rogue and loaded>0) then
                M.chat('-equip ' .. i, p.player_id)
                return
            end
        end
    end
end

function Bot.find_boss(State)
    for _, z in require('tools.y3_mock').sorted(State.zombies) do
        if z.cfg.is_boss and z.unit:is_alive() then
            return z
        end
    end
end

---背包满了：值钱的进安全箱，再丢掉最不值钱的，工事和药品留着
function Bot.make_room(M, p)
    local rich, poor
    for i, item in ipairs(p.bag) do
        if item.kind == 'valuable' and (not rich or item.value > p.bag[rich].value) then
            rich = i
        end
        if item.kind ~= 'fort' and item.kind ~= 'consumable' and (not poor or (item.value or 0) < (p.bag[poor].value or 0)) then
            poor = i
        end
    end
    if rich and #p.safe_box < p.safe_limit then
        M.chat('-safe ' .. rich, p.player_id)
    else
        M.chat('-drop ' .. (poor or #p.bag), p.player_id)
    end
end

---@param M table
---@param opts table { mode, extract_after, extraction_id?, chaos? }
---@return function tick 每 0.5 秒调用一次
function Bot.new(M, opts)
    local State = require('scripts.core.state')
    local City = require('scripts.core.city')
    local Crates = require('scripts.core.airdrop_and_crates')
    local Mechanics = require('scripts.core.map_mechanics')
    local Zones = require('configs.map_zones').EXTRACTION_POINTS
    Bot.install_nav(M, City)
    M.forts = function()
        return State.fortifications
    end
    local claimed = {turn=0}
    local Safehouse = require('scripts.core.safehouse')

    local event
    if opts.event_at then
        for _,site in ipairs(State.rogue_raid.sites) do
            if site.cfg.public and site.cfg.kind=='hold' then event=site break end
        end
        assert(event,'没有公开守点事件')
    end
    local function pick_goal(p, sec)
        local ext = State.extraction
        if ext.active then
            return ext.center_point, 'hold'
        end
        for _, ally in ipairs(State.get_active_players()) do
            if ally.downed and ally ~= p then
                return ally.hero.pt, 'revive'
            end
        end
        if opts.mode == 'endless_hold' then
            return City.landmark_point(Zones[1].point_key), 'hold'
        end
        -- 伤得重就近进安全屋，领补给、关门回血
        if p.hero.hp < p.hero.attrs['最大生命'] * (claimed.resting and 0.7 or 0.4) then
            local best, best_dist
            for _, house in ipairs(Safehouse.list()) do
                local d = house.point:get_distance_with(p.hero.pt)
                if (house.closed or M.clock >= house.ready_at) and d < (best_dist or 3200) then
                    best, best_dist = house, d
                end
            end
            claimed.resting = best
            if best then
                return best.point, best.closed and 'stay' or 'use'
            end
        else
            claimed.resting = nil
        end
        if sec >= opts.extract_after then
            if not State.rogue_raid and State.power_switches_on < State.power_switches_req then
                return Mechanics.pending_switches()[1].point, 'use'
            end
            if not State.rogue_raid and not State.power_unlocked then
                local boss = Bot.find_boss(State)
                return boss and boss.unit.pt or City.landmark_point('extract_helipad'), 'fight'
            end
            local id = opts.extraction_id or State.current_map_cfg.extraction_ids[1]
            return City.landmark_point(Zones[id].point_key), 'call'
        end
        if event and sec>=opts.event_at then
            if not event.done then return event.point,event.active and 'hold' or 'use' end
            if not event.reward.gone then return event.reward.point,'use' end
        end
        -- 队伍共用一个目标箱，集体推进
        local crate = claimed.crate
        if not crate or crate.gone or claimed.skip[crate] then
            if crate and crate.gone then claimed.turn=claimed.turn+1 end
            local best
            crate = nil
            claimed.skip = claimed.skip or {}
            for _, o in ipairs(Crates.list()) do
                if not o.gone and not claimed.skip[o] and not o.hidden
                    and (o.kind~='rogue' or o.chest and not o.chest.lock_id) then
                    -- 先搜低风险区，越危险的片区排得越靠后
                    local d = o.point:get_distance_with(p.hero.pt) + ZONE_COST[o.zone_id or 'red']
                    if not best or d < best then
                        best, crate = d, o
                    end
                end
            end
            claimed.crate, claimed.since = crate, sec
        elseif sec - claimed.since > 60 then
            claimed.skip[crate] = true
        end
        -- 共享箱轮流开，避免每次都是同一名队员先按 F。
        if p.rogue and crate and sec-claimed.since<4 then
            local team=State.get_active_players()
            local first=team[1+claimed.turn%#team]
            if first~=p and not first.downed and first.hero.pt:get_distance_with(crate.point)<350 then
                return crate.point,'stay'
            end
        end
        return crate and crate.point, 'use'
    end
    claimed.skip = {}

    return function(sec)
        for _, p in ipairs(State.get_active_players()) do
            local id = p.player_id
            local threat, crowd = nearest_threat(State, p)
            if not p.downed and M.clock >= p.pinned_until then
                local goal, act = pick_goal(p, sec)
                local boss = act == 'fight' and Bot.find_boss(State)
                p.player.mouse = boss and boss.unit.pt or threat and M.point(threat.x, threat.y) or p.hero.pt
                local busy = M.clock < p.busy_until
                local max_hp = p.hero.attrs['最大生命']
                if boss and sec % 2 == 0 and not busy then
                    M.key('SPACE', id) -- 集火首领
                end
                if not busy then
                    if p.hero.hp < max_hp * 0.6 and not (threat and threat.d < 260) then
                        M.key('H', id)
                    end
                    local gun = p.weapons[p.active_slot]
                    local other = p.weapons[3 - p.active_slot]
                    if gun.mag == 0 and (p.ammo[Weapons.get(gun.weapon_id).ammo_type] or 0) == 0 and other then
                        if other.mag>0 or (p.ammo[Weapons.get(other.weapon_id).ammo_type] or 0)>0 then
                            M.key('Q', id)
                        else
                            M.key('R', id)
                        end
                    end
                    if crowd == 0 then
                        if p.rogue then
                            for i,item in ipairs(p.bag) do
                                if item.kind=='accessory' and #p.rogue.accessories<p.rogue.capacity then
                                    M.chat('-wear '..i,id)
                                    break
                                elseif item.kind=='armor' and (not p.armor or p.armor.durability<=0 or
                                    RANK[Economy.rarity(item)]>RANK[Economy.rarity({kind='armor',id=p.armor.id})]) then
                                    M.chat('-wear_armor '..i,id)
                                    break
                                end
                            end
                        end
                        Bot.upgrade_gun(M, p)
                        if gun.mag < Weapons.get(gun.weapon_id).mag_size * 0.6 then
                            M.key('R', id)
                        end
                    end
                    if crowd >= 6 then
                        M.key('V', id)
                    end
                    if crowd >= 8 then
                        M.key('C', id)
                        M.key('J', id)
                    end
                    if #p.bag >= p.bag_limit then
                        Bot.make_room(M, p)
                    end
                    if p.perk_choices or p.pending_perks then
                        M.key('KEY_1', id)
                    end
                end
                busy = M.clock < p.busy_until
                if not busy then
                    if threat and threat.d < (p.reloading and 600 or 420) and (act ~= 'hold' or p.hero.pt:get_distance_with(goal) < 380) then
                        -- 边打边退
                        local dx, dy = p.hero.pt.x - threat.x, p.hero.pt.y - threat.y
                        local d = math.max(1, math.sqrt(dx * dx + dy * dy))
                        p.hero.dest = City.open_point(p.hero.pt.x + dx / d * 260, p.hero.pt.y + dy / d * 260)
                    elseif goal and p.hero.pt:get_distance_with(goal) > 150
                        and (not threat or threat.d > Weapons.get(p.weapons[p.active_slot].weapon_id).range * 0.85 or act == 'hold' or act == 'revive') then
                        p.hero.dest = goal
                    else
                        p.hero.dest = nil
                        if goal then
                            if act == 'call' then
                                M.key('X', id)
                            elseif act == 'stay' then
                                p.hero.dest = nil
                            elseif act == 'hold' then
                                if State.extraction.stage == 'prep' or opts.mode == 'endless_hold' then
                                    M.key('G', id)
                                else
                                    M.key('E', id)
                                end
                            else
                                M.key('F', id)
                            end
                        end
                    end
                end
                if opts.chaos then
                    opts.chaos(p, sec)
                end
            end
        end
    end
end

return Bot
