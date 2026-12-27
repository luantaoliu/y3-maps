--[[
    当前城市：把种子生成的布局提供给玩法使用，并在引擎里落地
    ================================================================
    玩法只通过这里拿坐标，不再有写死的点位。
    未绑定模型的墙段开放通行，避免产生看不见的障碍。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local CityBlocks    = require(ROOT .. 'configs.city_blocks')
local StreetProps   = require(ROOT .. 'configs.street_props')
local MapZones      = require(ROOT .. 'configs.map_zones')
local EditorIDs     = require(ROOT .. 'configs.resolved_ids')
local Prng          = require(ROOT .. 'shared.scripts.world.prng')
local Generator     = require(ROOT .. 'shared.scripts.world.city_generator')
local Assets        = require(ROOT .. 'scripts.core.assets')

local City = {
    layout  = nil,
    props   = {},
    map_cfg = nil,
}

local scenery = {}
local walls = {}       -- 单元格下标 -> 墙体可破坏物
local BUILD_BATCH = 40 -- 每帧落地的墙段数，避免开局卡顿

---@param map_cfg table
---@param seed integer
function City.generate(map_cfg, seed)
    City.map_cfg = map_cfg
    City.layout = Generator.generate(CityBlocks, CityBlocks.editor_seed or seed)
    if CityBlocks.editor_seed then
        require(ROOT .. 'configs.coastal_ruins')(City.layout)
    end
    local rules, hotspots, reactive = StreetProps.rules, {}, {}
    for _, entry in ipairs(map_cfg.props.pool) do
        if StreetProps.get(entry[1]).payload then
            reactive[#reactive + 1] = entry
        end
    end
    for i, id in ipairs(map_cfg.extraction_ids) do
        hotspots[i] = City.layout.landmarks[MapZones.EXTRACTION_POINTS[id].point_key]
    end
    City.props = Generator.place_props(City.layout, Prng.new(seed):fork('props'), map_cfg.props.pool, {
        count = map_cfg.props.count, partner_radius = rules.partner_radius, partners = rules.partners,
        hotspots = hotspots, hotspot_pool = reactive, hotspot_count = rules.hotspot_count, hotspot_radius = rules.hotspot_radius,
    })
    local water = map_cfg.standing_water
    City.pools = water and Generator.pick_pools(City.layout, Prng.new(seed):fork('water'), water.district, water.count) or {}
    return City.layout
end

---地标坐标（出生点、撤离点、密室、配电箱、事件点……）
---@param key string
---@return table { x, y, district }
function City.landmark(key)
    return City.layout.landmarks[key]
end

---@param key string
---@return Point
function City.landmark_point(key)
    local lm = City.layout.landmarks[key]
    return y3.point.create(lm.x, lm.y, 0)
end

---@return table block
function City.block_at(x, y)
    local layout = City.layout
    local pitch = (CityBlocks.block_cells + CityBlocks.road_cells) * layout.cell
    local edge = layout.origin + CityBlocks.road_cells * layout.cell // 2
    local n = CityBlocks.blocks
    local bx = math.max(0, math.min(n - 1, math.floor((x - edge) / pitch)))
    local by = math.max(0, math.min(n - 1, math.floor((y - edge) / pitch)))
    return layout.blocks[by * n + bx + 1]
end

---该点的风险层：green / yellow / red
function City.zone_at(x, y)
    return City.map_cfg.risk[City.block_at(x, y).district]
end

function City.district_name(x, y)
    return CityBlocks.districts[City.block_at(x, y).district].name
end

---方位文字。Y3 坐标系里 Y 越小越靠北。
---@return string
function City.bearing(x0, y0, x1, y1)
    local dx, dy = x1 - x0, y1 - y0
    local dist = math.sqrt(dx * dx + dy * dy)
    if dist <= 400 then
        return '就在附近'
    end
    local ns = math.abs(dy) < dist * 0.38 and '' or (dy < 0 and '北' or '南')
    local ew = math.abs(dx) < dist * 0.38 and '' or (dx > 0 and '东' or '西')
    return string.format('%s%s %d 米', ew, ns, math.floor(dist / 100))
end

---是否为实心地形。城市自带的碰撞格是权威数据，编辑器里手摆的地形碰撞作为补充。
function City.is_blocked(x, y)
    local cell = Generator.cell_at(City.layout, x, y)
    if cell == nil then
        return true
    end
    if cell ~= Generator.OPEN and cell ~= Generator.DOOR then
        return true
    end
    local solid = EditorIDs.terrain.solid_collision_types
    if #solid > 0 then
        local kind = y3.ground.get_collision(y3.point.create(x, y, 0))
        for _, v in ipairs(solid) do
            if v == kind then
                return true
            end
        end
    end
    return false
end

---离目标最近的可站立点。刷怪、空投、掉落都先过这一道，杜绝卡墙。
---@return number x, number y
function City.nearest_open(x, y)
    if not City.is_blocked(x, y) then
        return x, y
    end
    local layout = City.layout
    local half = layout.width * layout.cell // 2 - layout.cell
    x = math.max(-half, math.min(half, x))
    y = math.max(-half, math.min(half, y))
    for ring = 1, 12 do
        for step = 0, 7 do
            local rad = math.rad(step * 45)
            local nx, ny = x + math.cos(rad) * ring * layout.cell, y + math.sin(rad) * ring * layout.cell
            if not City.is_blocked(nx, ny) then
                return nx, ny
            end
        end
    end
    local lm = layout.landmarks.squad_spawn
    return lm.x, lm.y
end

---@return Point
function City.open_point(x, y)
    local ox, oy = City.nearest_open(x, y)
    return y3.point.create(ox, oy, 0)
end

---某半径环带内的感染者刷新位
---@param min_dist number
---@param max_dist number
---@return table[]
function City.spawns_between(x, y, min_dist, max_dist)
    local list = {}
    for _, s in ipairs(City.layout.spawns) do
        local dx, dy = s.x - x, s.y - y
        local d2 = dx * dx + dy * dy
        if d2 >= min_dist * min_dist and d2 <= max_dist * max_dist then
            list[#list + 1] = s
        end
    end
    return list
end

---某风险层里的全部感染者刷新位
---@param zone string
---@return table[]
function City.zone_spawns(zone)
    local list = {}
    for _, s in ipairs(City.layout.spawns) do
        if City.map_cfg.risk[s.district] == zone then
            list[#list + 1] = s
        end
    end
    return list
end

---激活物资锚点：每个风险层抽固定数量，并保证各主题都有机会出现
---@param rng Prng
---@param per_zone table<string, integer>
---@return table[] { x, y, zone, theme, hidden }
function City.pick_crates(rng, per_zone)
    local pools = {}
    for _, a in ipairs(City.layout.crates) do
        local zone = City.map_cfg.risk[a.district]
        local key = a.hidden and 'hidden' or zone
        pools[key] = pools[key] or {}
        table.insert(pools[key], { x = a.x, y = a.y, zone = zone, district = a.district, theme = a.theme, hidden = a.hidden })
    end
    local out = {}
    for _, zone in ipairs(City.map_cfg.zones_enabled) do
        local pool = rng:shuffle(pools[zone] or {})
        for i = 1, math.min(per_zone[zone] or 0, #pool) do
            out[#out + 1] = pool[i]
        end
    end
    -- 炸开墙才能进的密室一律有箱
    for _, a in ipairs(pools.hidden or {}) do
        out[#out + 1] = a
    end
    return out
end

-- ============================================================================
-- 引擎落地
-- ============================================================================

local function set_cell_collision(x, y, solid)
    local cell, step = City.layout.cell, EditorIDs.terrain.collision_step
    local n = math.max(1, cell // step)
    local offset = -(n - 1) * step / 2
    for i = 0, n - 1 do
        for j = 0, n - 1 do
            y3.ground.set_collision(
                y3.point.create(x + offset + i * step, y + offset + j * step, 0), true, solid, false)
        end
    end
end

local WALL_ASSET = {
    [Generator.WALL]   = 'wall_solid',
    [Generator.WEAK]   = 'wall_weak',
    [Generator.SEALED] = 'door_sealed',
}

local function place_run(run)
    local layout = City.layout
    -- 分帧建造期间，单格脆弱墙或封堵门可能已经被炸开。
    if run.cells == 1 and Generator.cell_at(layout, run.x, run.y) ~= run.kind then
        return
    end
    if CityBlocks.editor_seed and run.kind == Generator.WALL then
        -- 固定建筑和路障已经保存在 EntryMap，只补玩法碰撞。
        for k = 0, run.cells - 1 do
            local shift = (k * 2 - run.cells + 1) * layout.cell / 2
            set_cell_collision(run.x + (run.vertical and 0 or shift),
                run.y + (run.vertical and shift or 0), true)
        end
        return
    end
    local key = WALL_ASSET[run.kind]
    local placeholder = not Assets.id('props', key)
    local obj = not placeholder and Assets.create_prop(key, y3.point.create(run.x, run.y, 0), run.vertical and 90 or 0, run.cells)
    for k = 0, run.cells - 1 do
        local shift = (k * 2 - run.cells + 1) * layout.cell / 2
        local x = run.x + (run.vertical and 0 or shift)
        local y = run.y + (run.vertical and shift or 0)
        local _, index = Generator.cell_at(layout, x, y)
        if placeholder then
            obj = Assets.scene_model(key, x, y, run.vertical and 90 or 0)
        end
        if obj then
            set_cell_collision(x, y, true)
            walls[index] = obj
        else
            layout.cells[index] = Generator.OPEN
        end
    end
end

---分帧搭建城市
function City.build()
    for _, model in ipairs(scenery) do model:remove() end
    scenery = {}
    local removed = {}
    for _, wall in y3.util.sortPairs(walls) do
        if not removed[wall] then
            wall:remove()
            removed[wall] = true
        end
    end
    walls = {}
    local layout = City.layout
    local visible = {}
    for kind, key in y3.util.sortPairs(WALL_ASSET) do
        visible[kind] = Assets.id('props', key) ~= nil or Assets.has_scene_model(key) == true
    end
    for index, kind in ipairs(City.layout.cells) do
        if visible[kind] == false and not (CityBlocks.editor_seed and kind == Generator.WALL) then
            City.layout.cells[index] = Generator.OPEN
        end
    end
    local runs = Generator.wall_runs(City.layout)
    -- 主路中心线每隔两格放一块铺片，路口只放一次。
    local markers = {}
    if not CityBlocks.editor_seed then
        local pitch = CityBlocks.block_cells + CityBlocks.road_cells
        local function mark(key, x, y, angle)
            if Assets.has_scene_model(key) then
                markers[#markers+1] = {key, layout.origin + x * layout.cell,
                    layout.origin + y * layout.cell, angle}
            end
        end
        for k = 0, CityBlocks.blocks do
            local axis = k * pitch + CityBlocks.road_cells / 2
            for j = 1, layout.width - 1, 2 do
                mark('road', axis, j, 90)
                if (j - 1) % pitch ~= 0 then mark('road', j, axis, 0) end
            end
            for b = 0, CityBlocks.blocks do
                local corner = (k + b) % 2 == 0 and 'lamp' or 'tree'
                mark(corner, axis - 0.75, b * pitch + 0.25, 0)
            end
            -- 路边停放的车辆只作装饰，避开十字路口。
            if k > 0 and k < CityBlocks.blocks then
                local slot = (layout.seed + 3 * k) % CityBlocks.blocks
                mark('car', axis - 0.7, slot * pitch + 6, 90)
                mark('car', ((slot + 2) % CityBlocks.blocks) * pitch + 6, axis + 0.7, 0)
            end
        end
        -- 大型模型放到可玩街区之外，给室内搜刮保留视野。
        local skyline = {'apartment', 'warehouse', 'house'}
        for i = 0, CityBlocks.blocks - 1 do
            local mid = i * pitch + CityBlocks.road_cells + CityBlocks.block_cells / 2
            local edge = layout.width + 5
            mark(skyline[(layout.seed + i) % #skyline + 1], mid, edge, 180)
            mark(skyline[(layout.seed + i + 1) % #skyline + 1], -5, mid, 90)
            mark(i % 2 == 0 and 'truck' or 'container', mid, -2.5, 0)
            mark(i % 2 == 0 and 'container' or 'truck', layout.width + 2.5, mid, 90)
        end
    end
    local i = 1
    y3.ltimer.loop(0.05, function(timer)
        if City.layout ~= layout then timer:remove() return end
        for _ = 1, BUILD_BATCH do
            if runs[i] then
                place_run(runs[i])
            elseif markers[i - #runs] then
                local m = markers[i - #runs]
                local model = Assets.scene_model(m[1], m[2], m[3], m[4])
                if model then scenery[#scenery+1] = model end
            else
                timer:remove()
                return
            end
            i = i + 1
        end
    end)
end

---最近的可炸开墙体
---@return number? x, number? y
function City.nearest_breachable(x, y, radius)
    local layout = City.layout
    local reach = math.ceil(radius / layout.cell)
    local bx, by, best
    for ix = -reach, reach do
        for iy = -reach, reach do
            local cx, cy = x + ix * layout.cell, y + iy * layout.cell
            local cell = Generator.cell_at(layout, cx, cy)
            local d2 = (ix * ix + iy * iy) * layout.cell * layout.cell
            if (cell == Generator.WEAK or cell == Generator.SEALED) and d2 <= radius * radius and (not best or d2 < best) then
                bx, by, best = cx, cy, d2
            end
        end
    end
    return bx, by
end

---炸开范围内的脆弱墙与封堵门
---@return integer opened
function City.breach(x, y, radius)
    local layout = City.layout
    local opened = 0
    local reach = math.ceil(radius / layout.cell)
    for ix = -reach, reach do
        for iy = -reach, reach do
            local cx, cy = x + ix * layout.cell, y + iy * layout.cell
            local cell, index = Generator.cell_at(layout, cx, cy)
            if (cell == Generator.WEAK or cell == Generator.SEALED)
                and (ix * ix + iy * iy) * layout.cell * layout.cell <= radius * radius then
                layout.cells[index] = Generator.DOOR
                opened = opened + 1
                local col, row = (index - 1) % layout.width, (index - 1) // layout.width
                set_cell_collision(layout.origin + col * layout.cell + layout.cell // 2,
                    layout.origin + row * layout.cell + layout.cell // 2, false)
                if walls[index] then
                    walls[index]:remove()
                    walls[index] = nil
                end
            end
        end
    end
    return opened
end

return City
