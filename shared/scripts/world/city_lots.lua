--[[
    城市生成 · 第二段：街廓
    ================================================================
    路网之间剩下的每一片街廓盖成三种之一：
      rooms  可进的楼：共用隔墙分成几间，两三间连成一栋，多数有前后门，能穿过去抄近路
      yard   院子：四面围墙，留两三个豁口
      solid  进不去的实心楼，只负责挡视线
    只能炸墙才进得去的房间就是密室。
]]

local ROOT = (...):match('^(.*)world%.city_lots$') or ''
local Streets = require(ROOT .. 'world.city_streets')
local near = Streets.near

local Lots = {}

local OPEN, WALL, WEAK, SEALED, DOOR = 0, 1, 2, 3, 4

local function span(ctx, a, b)
    local w = ctx.w
    return math.abs((a - 1) % w - (b - 1) % w) + math.abs((a - 1) // w - (b - 1) // w)
end

---隔墙：两边至少各留两格
local function split(ctx, rng, floor, x0, y0, x1, y1)
    local rw, rh = x1 - x0 + 1, y1 - y0 + 1
    if math.max(rw, rh) < 5 or (rw * rh <= 30 and rng:chance(ctx.spec.hall_permille)) then
        return
    end
    local across = rw >= rh
    local p = across and rng:int(x0 + 2, x1 - 2) or rng:int(y0 + 2, y1 - 2)
    for k = across and y0 or x0, across and y1 or x1 do
        local i = (across and k or p) * ctx.w + (across and p or k) + 1
        if floor[i] then
            floor[i], ctx.cells[i] = nil, WALL
        end
    end
    if across then
        split(ctx, rng, floor, x0, y0, p - 1, y1)
        split(ctx, rng, floor, p + 1, y0, x1, y1)
    else
        split(ctx, rng, floor, x0, y0, x1, p - 1)
        split(ctx, rng, floor, x0, p + 1, x1, y1)
    end
end

---一面墙的一侧是 inside 认可的室内、对侧是街上，就能开门
local function street_doors(ctx, comp, inside)
    local list = {}
    for _, i in ipairs(comp.cells) do
        if ctx.cells[i] == WALL then
            for k = 1, 4 do
                local a, b = near(ctx, i, k), near(ctx, i, k % 2 == 1 and k + 1 or k - 1)
                if inside(a) and ctx.outside(b) then
                    list[#list + 1] = i
                    break
                end
            end
        end
    end
    return list
end

local function set_door(ctx, index, open)
    local x, y = ctx.center(index)
    ctx.cells[index] = open and DOOR or SEALED
    ctx.layout.doors[#ctx.layout.doors + 1] = { x = x, y = y, open = open }
end

---从 list 里挑一个离 anchor 够远的
local function pick_far(ctx, rng, list, anchors, dist)
    local far = {}
    for _, i in ipairs(list) do
        local ok = ctx.cells[i] == WALL
        for _, a in ipairs(anchors) do
            ok = ok and span(ctx, i, a) >= dist
        end
        if ok then
            far[#far + 1] = i
        end
    end
    return rng:pick(far)
end

---靠墙角、不挡门的位置放箱子
local function crate_spot(ctx, rng, cells)
    local corner, any = {}, {}
    for _, i in ipairs(cells) do
        local walls, door = 0, false
        for k = 1, 4 do
            local c = ctx.cells[near(ctx, i, k)]
            walls = walls + (c == WALL and 1 or 0)
            door = door or c == DOOR or c == SEALED
        end
        if not door and not ctx.used[i] then
            any[#any + 1] = i
            if walls >= 2 then
                corner[#corner + 1] = i
            end
        end
    end
    return rng:pick(#corner > 0 and corner or any)
end

local function add_crate(ctx, rng, block, cells)
    local i = crate_spot(ctx, rng, cells)
    if i then
        local x, y = ctx.center(i)
        ctx.used[i] = true
        table.insert(ctx.layout.crates, { x = x, y = y, district = block.district, theme = block.theme })
    end
end

-- ============================================================================
-- 可进的楼
-- ============================================================================

local function build_rooms(ctx, rng, block, comp, floor)
    local w, cells, spec = ctx.w, ctx.cells, ctx.spec
    split(ctx, rng, floor, comp.x0, comp.y0, comp.x1, comp.y1)

    -- 房间编号
    local room_of, rooms = {}, {}
    for _, i in ipairs(comp.cells) do
        if floor[i] and not room_of[i] then
            local room = Streets.gather(ctx, i, {}, function(j) return floor[j] == true end)
            if #room.cells < 2 then
                floor[i], cells[i] = nil, WALL
            else
                rooms[#rooms + 1] = room
                for _, c in ipairs(room.cells) do
                    room_of[c] = #rooms
                end
            end
        end
    end

    -- 相邻房间之间能开口的墙
    local links, link_at = {}, {}
    for _, i in ipairs(comp.cells) do
        if cells[i] == WALL then
            for k = 1, 3, 2 do
                local a, b = room_of[near(ctx, i, k)], room_of[near(ctx, i, k + 1)]
                if a and b and a ~= b then
                    if a > b then a, b = b, a end
                    local key = a * 1000 + b
                    if not link_at[key] then
                        link_at[key] = { a = a, b = b, cells = {} }
                        links[#links + 1] = link_at[key]
                    end
                    table.insert(link_at[key].cells, i)
                end
            end
        end
    end

    -- 两三间连成一栋；不同栋之间偶尔是一碰就碎的薄墙
    local root, size = {}, {}
    for r = 1, #rooms do
        root[r], size[r] = r, 1
    end
    local function find(r)
        while root[r] ~= r do
            r = root[r]
        end
        return r
    end
    for _, link in ipairs(rng:shuffle(links)) do
        local a, b = find(link.a), find(link.b)
        if a ~= b and size[a] + size[b] <= spec.building_rooms then
            cells[rng:pick(link.cells)] = DOOR
            root[b], size[a] = a, size[a] + size[b]
        elseif a ~= b and rng:chance(spec.weak_permille) then
            cells[rng:pick(link.cells)] = WEAK
            link.weak = true
        end
    end

    for r = 1, #rooms do
        if find(r) == r then
            local mine = {}
            for m = 1, #rooms do
                mine[m] = find(m) == r
            end
            local fronts = street_doors(ctx, comp, function(j) return mine[room_of[j]] == true end)
            local open = rng:pick(fronts)
            local alive = open ~= nil
            if open then
                set_door(ctx, open, true)
                local anchors = { open }
                local back = rng:chance(spec.through_permille) and pick_far(ctx, rng, fronts, anchors, 4)
                if back then
                    set_door(ctx, back, not rng:chance(spec.sealed_permille))
                    anchors[2] = back
                end
                local thin = rng:chance(spec.weak_permille) and pick_far(ctx, rng, fronts, anchors, 3)
                if thin then
                    cells[thin] = WEAK
                end
            else
                -- 四面都不临街：靠炸墙进入的密室
                for _, link in ipairs(links) do
                    if mine[link.a] ~= mine[link.b] then
                        if not link.weak and not alive then
                            local spot = pick_far(ctx, rng, link.cells, {}, 0)
                            if spot then
                                cells[spot], link.weak = WEAK, true
                            end
                        end
                        alive = alive or link.weak == true
                    end
                end
            end
            for m = 1, #rooms do
                if mine[m] then
                    if alive then
                        for n = 1, #rooms[m].cells >= 12 and 2 or 1 do
                            if n == 2 or rng:chance(spec.crate_permille) then
                                add_crate(ctx, rng, block, rooms[m].cells)
                            end
                        end
                    end
                    for _, i in ipairs(rooms[m].cells) do
                        cells[i] = alive and OPEN or WALL
                        ctx.surface[i] = alive and 5 or 0
                    end
                end
            end
        end
    end
    return #rooms > 0
end

-- ============================================================================
-- 院子
-- ============================================================================

local function build_yard(ctx, rng, block, comp, floor)
    local gates = street_doors(ctx, comp, function(j) return floor[j] == true end)
    local first = rng:pick(gates)
    if not first then
        return false
    end
    local anchors = { first }
    set_door(ctx, first, true)
    for n = 2, 3 do
        local more = (n == 2 or rng:chance(400)) and pick_far(ctx, rng, gates, anchors, 4)
        if more then
            set_door(ctx, more, true)
            anchors[#anchors + 1] = more
        end
    end
    -- 从门口走不到的角落填实
    local start
    for k = 1, 4 do
        local j = near(ctx, first, k)
        start = floor[j] and j or start
    end
    local reach = {}
    local yard = Streets.gather(ctx, start, reach, function(j) return floor[j] == true or ctx.cells[j] == DOOR end)
    for _, i in ipairs(comp.cells) do
        if floor[i] then
            if reach[i] then
                ctx.surface[i] = 6
            else
                floor[i], ctx.cells[i] = nil, WALL
            end
        end
    end
    local ground = {}
    for _, i in ipairs(yard.cells) do
        if floor[i] then
            ground[#ground + 1] = i
        end
    end
    if rng:chance(ctx.spec.crate_permille) then
        add_crate(ctx, rng, block, ground)
    end
    return true
end

---@param ctx table
---@param rng Prng
function Lots.build(ctx, rng)
    local w, plan, cells = ctx.w, ctx.plan, ctx.cells
    local seen = {}
    local function mass(i)
        return plan[i] == 0
    end
    for start = 1, w * w do
        if plan[start] == 0 and not seen[start] then
            local comp = Streets.gather(ctx, start, seen, mass)
            local cx, cy = (comp.x0 + comp.x1) // 2, (comp.y0 + comp.y1) // 2
            local district = ctx.district_at(cx, cy)
            local cfg = ctx.spec.districts[district]
            local block = {
                district = district, theme = rng:weighted(cfg.themes), kind = 'solid', area = #comp.cells,
                x0 = comp.x0, y0 = comp.y0, x1 = comp.x1, y1 = comp.y1,
                x = ctx.layout.origin + (comp.x0 + comp.x1 + 1) * ctx.layout.cell // 2,
                y = ctx.layout.origin + (comp.y0 + comp.y1 + 1) * ctx.layout.cell // 2,
            }
            local floor, inner = {}, 0
            for _, i in ipairs(comp.cells) do
                ctx.zone[i] = district
                local edge = false
                for dy = -1, 1 do
                    for dx = -1, 1 do
                        edge = edge or plan[i + dy * w + dx] >= 1
                    end
                end
                cells[i] = edge and WALL or OPEN
                if not edge then
                    floor[i], inner = true, inner + 1
                end
            end
            local want = rng:weighted(cfg.lots)
            if want == 'solid' and block.area > ctx.spec.solid_max then
                want = 'rooms'
            end
            local done = false
            if inner >= 4 and want == 'rooms' then
                done = build_rooms(ctx, rng, block, comp, floor)
            elseif inner >= 6 and want == 'yard' then
                done = build_yard(ctx, rng, block, comp, floor)
            end
            if done then
                block.kind = want
            else
                for _, i in ipairs(comp.cells) do
                    cells[i] = WALL
                end
            end
            ctx.layout.blocks[#ctx.layout.blocks + 1] = block
        end
    end
end

return Lots
