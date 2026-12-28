--[[
    城市生成 · 第三段：动线
    ================================================================
    路和楼都盖好之后，把它变成「一路打过去」的关卡：
      路障      横断大街，逼人钻小巷或穿楼；断开后一定还有绕得过去的路
      警报捷径  绕得最远的几处改成闸门，能开，但开门会拉响警报
      掩体      停在路边的废车，任何时候都给人留一条过道
      物件位    街边和院子里，不占一格宽的小巷
      刷新位    优先放在小巷、死胡同和院子，从视线外冒出来
]]

local ROOT = (...):match('^(.*)world%.city_flow$') or ''
local Streets = require(ROOT .. 'world.city_streets')
local near = Streets.near

local Flow = {}

local OPEN, WALL, SEALED, DOOR = 0, 1, 3, 4

local function gap(ctx, a, b)
    local w = ctx.w
    return math.max(math.abs((a - 1) % w - (b - 1) % w), math.abs((a - 1) // w - (b - 1) // w))
end

---离 list 里每一格都至少 dist
local function clear_of(ctx, index, list, dist)
    for _, i in ipairs(list) do
        if gap(ctx, index, i) < dist then
            return false
        end
    end
    return true
end

local function passable(ctx, i)
    local c = ctx.cells[i]
    return c == OPEN or c == DOOR
end

---步数，超过 limit 视为到不了
local function route(ctx, from, to, limit)
    local dist, queue, head = { [from] = 0 }, { from }, 1
    while queue[head] do
        local i = queue[head]
        head = head + 1
        local d = dist[i] + 1
        if d > limit then
            return nil
        end
        for k = 1, 4 do
            local j = near(ctx, i, k)
            if not dist[j] and passable(ctx, j) then
                if j == to then
                    return d
                end
                dist[j] = d
                queue[#queue + 1] = j
            end
        end
    end
end

---从 i 起、沿 side 方向的一排街面，两头顶着墙，前后都通
---@return integer[]? cells
local function cross_section(ctx, i, side, along)
    local w = ctx.w
    if ctx.cells[i - side] ~= WALL then
        return nil
    end
    local list = {}
    while ctx.plan[i] >= 2 and ctx.plan[i] <= 3 and ctx.cells[i] == OPEN do
        if ctx.cells[i - along] ~= OPEN or ctx.cells[i + along] ~= OPEN then
            return nil
        end
        list[#list + 1] = i
        i = i + side
    end
    return #list >= 2 and #list <= 4 and ctx.cells[i] == WALL and list or nil
end

function Flow.block_streets(ctx, rng)
    local w, spec, layout = ctx.w, ctx.spec, ctx.layout
    local spots = {}
    for i = 1, w * w do
        if ctx.plan[i] == 2 or ctx.plan[i] == 3 then
            spots[#spots + 1] = i
        end
    end
    rng:shuffle(spots)
    local centers, placed, tries = {}, {}, 0
    for _, site in ipairs(ctx.sites) do
        centers[#centers + 1] = (site.y0 + site.th // 2) * w + site.x0 + site.tw // 2 + 1
    end
    for _, i in ipairs(spots) do
        if #layout.gates >= spec.gates and #layout.barricades >= spec.barricades or tries >= spec.block_tries then
            break
        end
        if clear_of(ctx, i, centers, 7) and clear_of(ctx, i, placed, spec.block_gap) then
            local vertical = rng:chance(500)
            local side, along = vertical and w or 1, vertical and 1 or w
            local list = cross_section(ctx, i, side, along)
            if list then
                tries = tries + 1
                for _, c in ipairs(list) do
                    ctx.cells[c] = WALL
                end
                local mid = list[(#list + 1) // 2]
                local detour = route(ctx, mid - along, mid + along, spec.detour_max)
                local gate = detour and detour >= spec.gate_detour and #layout.gates < spec.gates
                local keep = gate or detour and detour >= spec.detour_min and #layout.barricades < spec.barricades
                local x0, y0 = ctx.center(list[1])
                local x1, y1 = ctx.center(list[#list])
                local record = { x = (x0 + x1) // 2, y = (y0 + y1) // 2, cells = list, vertical = vertical, detour = detour }
                for _, c in ipairs(list) do
                    ctx.cells[c] = gate and SEALED or keep and WALL or OPEN
                    layout.skins[c] = gate and 'gate' or keep and 'barricade' or nil
                end
                if keep then
                    placed[#placed + 1] = i
                    table.insert(gate and layout.gates or layout.barricades, record)
                end
            end
        end
    end
end

---占两格的废车能不能停在 i 与 i+along：绕车一圈的空地必须连成一段，
---这样无论停在路边还是路中间，都不会把路堵死，也不会挡门
local function can_park(ctx, i, along)
    local w = ctx.w
    local side = along == 1 and w or 1
    for n = 0, 1 do
        local c = i + along * n
        if not (ctx.plan[c] == 2 or ctx.plan[c] == 3) or ctx.cells[c] ~= OPEN then
            return false
        end
    end
    local ring = {
        i - along - side, i - side, i + along - side, i + along * 2 - side, i + along * 2,
        i + along * 2 + side, i + along + side, i + side, i - along + side, i - along,
    }
    local breaks, open = 0, 0
    for n, c in ipairs(ring) do
        if ctx.cells[c] == DOOR or ctx.cells[c] == SEALED then
            return false
        end
        local here, next_open = passable(ctx, c), passable(ctx, ring[n % #ring + 1])
        open = open + (here and 1 or 0)
        breaks = breaks + ((here and not next_open) and 1 or 0)
    end
    return breaks <= 1 and open >= 4
end

local function park(ctx, i, along)
    local layout = ctx.layout
    for n = 0, 1 do
        ctx.cells[i + along * n], layout.skins[i + along * n] = WALL, 'car'
    end
    local x0, y0 = ctx.center(i)
    local x1, y1 = ctx.center(i + along)
    table.insert(layout.covers, { x = (x0 + x1) // 2, y = (y0 + y1) // 2, vertical = along == ctx.w })
end

---大街太直太长时，在中段横一辆车挡住视线，免得开局就把整条街看穿
function Flow.break_sight(ctx)
    local w, spec = ctx.w, ctx.spec
    for pass = 1, 2 do
        local along, across = pass == 1 and 1 or w, pass == 1 and w or 1
        for line = 1, w - 2 do
            local from = nil
            for n = 0, w - 1 do
                local i = line * across + n * along + 1
                if passable(ctx, i) then
                    from = from or n
                else
                    from = nil
                end
                if from and n - from >= spec.sight_max and #ctx.layout.covers < spec.covers_max then
                    -- 从视线尽头往回找最近能停车的位置
                    for back = 0, spec.sight_max // 2 do
                        local c = i - back * along
                        local dir = can_park(ctx, c, across) and across or can_park(ctx, c - across, across) and -across
                            or can_park(ctx, c, along) and along
                        if dir then
                            if dir < 0 then
                                park(ctx, c - across, across)
                            else
                                park(ctx, c, dir)
                            end
                            from = n - back
                            break
                        end
                    end
                    -- 停不了车的窄巷，走完这一段再看
                    if from and n - from >= spec.sight_max then
                        from = n
                    end
                end
            end
        end
    end
end

---路边停车：一侧贴墙，彼此隔开
function Flow.park_cars(ctx, rng)
    local w, spec, layout = ctx.w, ctx.spec, ctx.layout
    local spots, placed = {}, {}
    for i = 1, w * w do
        if ctx.plan[i] == 2 or ctx.plan[i] == 3 then
            spots[#spots + 1] = i
        end
    end
    for _, i in ipairs(rng:shuffle(spots)) do
        if #placed >= spec.covers or #layout.covers >= spec.covers_max then
            break
        end
        if clear_of(ctx, i, placed, 6) then
            for k = 1, 4 do
                local wall = near(ctx, i, k) - i
                local along = math.abs(wall) == 1 and w or 1
                if ctx.cells[i + wall] == WALL and ctx.cells[i + along + wall] == WALL and can_park(ctx, i, along) then
                    placed[#placed + 1] = i
                    park(ctx, i, along)
                    break
                end
            end
        end
    end
end

---每个片区的物资锚点不少于 crates_min：不够就在死胡同、院子和墙角补货堆
function Flow.top_up_crates(ctx, rng)
    local w, spec, layout = ctx.w, ctx.spec, ctx.layout
    local count, spots, themes = {}, {}, {}
    for _, a in ipairs(layout.crates) do
        count[a.district] = (count[a.district] or 0) + 1
    end
    for i = 1, w * w do
        if ctx.cells[i] == OPEN and not ctx.used[i] and ctx.plan[i] < 4 then
            local walls, door = 0, false
            for k = 1, 4 do
                local c = ctx.cells[near(ctx, i, k)]
                walls, door = walls + (c == WALL and 1 or 0), door or c == DOOR or c == SEALED
            end
            local lane = ctx.plan[i] == 1 and walls >= 3
            if not door and (lane or walls >= 2 and ctx.surface[i] ~= 1) then
                spots[#spots + 1] = i
            end
        end
    end
    for _, i in ipairs(rng:shuffle(spots)) do
        local district = ctx.zone[i]
        if (count[district] or 0) < spec.crates_min then
            local x, y = ctx.center(i)
            count[district] = (count[district] or 0) + 1
            themes[district] = themes[district] or rng:weighted(spec.districts[district].themes)
            ctx.used[i] = true
            table.insert(layout.crates, { x = x, y = y, district = district, theme = themes[district] })
        end
    end
end

---街边物件位：贴墙、不挡门、彼此隔开，所以再实心的物件也堵不死街道
function Flow.prop_slots(ctx, rng)
    local w, spec, layout = ctx.w, ctx.spec, ctx.layout
    local taken, spots = {}, {}
    for i = 1, w * w do
        if ctx.mark[i] == 'P' then
            taken[#taken + 1] = i
        elseif ctx.cells[i] == OPEN and not ctx.used[i]
            and (ctx.surface[i] == 6 or ctx.plan[i] == 2 or ctx.plan[i] == 3) then
            local wall, door = false, false
            for k = 1, 4 do
                local c = ctx.cells[near(ctx, i, k)]
                wall, door = wall or c == WALL, door or c == DOOR or c == SEALED
            end
            if wall and not door then
                spots[#spots + 1] = i
            end
        end
    end
    for _, i in ipairs(rng:shuffle(spots)) do
        if #taken >= spec.prop_slots then
            break
        end
        if clear_of(ctx, i, taken, 3) then
            taken[#taken + 1] = i
        end
    end
    for _, i in ipairs(taken) do
        local x, y = ctx.center(i)
        ctx.used[i] = true
        table.insert(layout.prop_slots, { x = x, y = y, district = ctx.zone[i] })
    end
end

---感染者刷新位：死胡同 > 小巷 > 院子 > 街面
function Flow.spawns(ctx, rng)
    local w, spec, layout = ctx.w, ctx.spec, ctx.layout
    local taken, tiers = {}, { {}, {}, {}, {} }
    for i = 1, w * w do
        if ctx.mark[i] == 'Z' then
            taken[#taken + 1] = i
        elseif ctx.cells[i] == OPEN and not ctx.used[i] and ctx.surface[i] ~= 5 and ctx.plan[i] < 4 then
            local exits = 0
            for k = 1, 4 do
                exits = exits + (passable(ctx, near(ctx, i, k)) and 1 or 0)
            end
            local lane = ctx.plan[i] == 1
            table.insert(tiers[lane and exits <= 1 and 1 or lane and 2 or ctx.surface[i] == 6 and 3 or 4], i)
        end
    end
    for n, tier in ipairs(tiers) do
        for _, i in ipairs(rng:shuffle(tier)) do
            if #taken >= spec.spawns then
                break
            end
            if clear_of(ctx, i, taken, spec.spawn_gap[n]) then
                taken[#taken + 1] = i
            end
        end
    end
    for _, i in ipairs(taken) do
        local x, y = ctx.center(i)
        table.insert(layout.spawns, { x = x, y = y, district = ctx.zone[i] })
    end
end

return Flow
