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
local MapsRoster    = require(ROOT .. 'configs.maps_roster')
local EditorIDs     = require(ROOT .. 'configs.resolved_ids')
local Prng          = require(ROOT .. 'shared.scripts.world.prng')
local Generator     = require(ROOT .. 'shared.scripts.world.city_generator')
local Assets        = require(ROOT .. 'scripts.core.assets')

local City = {
    layout  = nil,
    props   = {},
    map_cfg = nil,
    baked   = nil,   -- 场景已经摆进编辑器时 = { map, seed }，城市固定成那一座
}

---编辑器里已经摆好的城市。由 tools/y3_import.py 导入场景后写进工程，没有这个文件就每局现盖。
---@return table?
local function baked_city()
    local ok, cfg = pcall(require, ROOT .. 'configs.baked_city')
    return ok and type(cfg) == 'table' and cfg.seed and cfg or nil
end

local scenery = {}
local walls = {}       -- 单元格下标 -> 墙体可破坏物
local BUILD_BATCH = 40 -- 每帧落地的墙段数，避免开局卡顿

---@param map_cfg table
---@param seed integer
function City.generate(map_cfg, seed)
    City.map_cfg = map_cfg
    City.baked = baked_city()
    local styles = City.baked and MapsRoster.get(City.baked.map).skeletons or map_cfg.skeletons
    if City.baked and City.baked.plan then
        local plan
        if City.baked.plan == 'mountain' then
            local ridge = require(ROOT .. 'configs.ridge')
            local seeds = require(ROOT .. 'scripts.core.seeds')
            -- 只限制本局可用出口，保留战区原本的解锁条件和最高级撤离点。
            local current = {}
            for k, v in y3.util.sortPairs(map_cfg) do current[k] = v end
            current.extraction_ids = {}
            for _, id in ipairs(map_cfg.extraction_ids) do
                if id > 4 - City.baked.extraction_count then
                    table.insert(current.extraction_ids, id)
                end
            end
            map_cfg, City.map_cfg = current, current
            local chosen = {}
            if City.baked.exit_candidates ~= nil then
                local selection = require(ROOT .. 'scripts.core.exit_selection')
                local draw = selection.draw(City.baked.exit_candidates,current.extraction_ids,
                    City.baked.alley_exit_chance,seeds.loot_stream('extraction_sites'))
                for _,id in ipairs(current.extraction_ids) do
                    chosen[MapZones.EXTRACTION_POINTS[id].point_key]=draw[id]
                end
            end
            plan = {seed = City.baked.seed, generate = function()
                return ridge.generate(City.baked, seeds.loot_stream('forest_caches'),chosen,
                    seeds.loot_stream('alley_supplies'))
            end}
        elseif City.baked.plan == 'ridge' then
            plan = require(ROOT .. 'configs.ridge')
        elseif City.baked.plan == 'bayfront' then
            plan = require(ROOT .. 'configs.bayfront')
        end
        assert(plan and City.baked.map == 1 and City.baked.seed == plan.seed, '固定场景包与脚本版本不一致')
        City.layout = plan.generate()
    else
        City.layout = Generator.generate(CityBlocks, City.baked and City.baked.seed or seed, styles)
    end
    City.steps = nil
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

local exit_labels = {alley='林间窄巷', road='公路空地', village='村落', bank='河岸'}
function City.exit_name(cfg)
    local label=exit_labels[City.landmark(cfg.point_key).exit_kind]
    return label and (cfg.id..'号撤离点 · '..label) or cfg.name
end

---该点所在片区。越界按最近的格子算
---@return string district
function City.district_at(x, y)
    local layout = City.layout
    local ix = math.max(0, math.min(layout.width - 1, math.floor((x - layout.origin) / layout.cell)))
    local iy = math.max(0, math.min(layout.width - 1, math.floor((y - layout.origin) / layout.cell)))
    return layout.zone[iy * layout.width + ix + 1]
end

---该点的风险层：green / yellow / red
function City.zone_at(x, y)
    return City.map_cfg.risk[City.district_at(x, y)]
end

function City.district_name(x, y)
    return CityBlocks.districts[City.district_at(x, y)].name
end

---格子中心
---@param index integer
---@return number x, number y
function City.cell_center(index)
    local layout = City.layout
    return layout.origin + (index - 1) % layout.width * layout.cell + layout.cell // 2,
        layout.origin + (index - 1) // layout.width * layout.cell + layout.cell // 2
end

---@return integer? index 越界返回 nil
function City.index_at(x, y)
    local _, index = Generator.cell_at(City.layout, x, y)
    return index
end

---这一格是不是还封着（封堵门、闸门、关上的安全屋门）
function City.is_sealed(index)
    return City.layout.cells[index] == Generator.SEALED
end

---从出生点走到该点要几格；导演用它判断哪里算「前面」，哪里算「身后」。到不了返回 nil
---@return integer?
function City.steps_from_start(x, y)
    if not City.steps then
        local lm = City.layout.landmarks.squad_spawn
        City.steps = Generator.distances(City.layout, lm.x, lm.y)
    end
    local _, index = Generator.cell_at(City.layout, x, y)
    return index and City.steps[index]
end

-- 哪边算北（画面上方）：-1 = Y 越小越靠北，1 = Y 越大越靠北。
-- 方位文字和战术地图都看它；进编辑器后若发现上下相反，改这一处就行。
City.NORTH = -1

---方位文字
---@return string
function City.bearing(x0, y0, x1, y1)
    local dx, dy = x1 - x0, y1 - y0
    local dist = math.sqrt(dx * dx + dy * dy)
    if dist <= 400 then
        return '就在附近'
    end
    local ns = math.abs(dy) < dist * 0.38 and '' or (dy * City.NORTH > 0 and '北' or '南')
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

---先做墙体纠正，再把落入窄巷内部的刷怪点移回对应主路。
function City.zombie_spawn(x,y)
    local ox,oy=City.nearest_open(x,y)
    local redirects=City.layout.alley_redirect
    local road=redirects and redirects[City.index_at(ox,oy)]
    if road then ox,oy=City.cell_center(road) end
    return y3.point.create(ox,oy,0)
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
        table.insert(pools[key], { x = a.x, y = a.y, zone = zone, loot_zone = a.loot_zone, cache_tier = a.cache_tier, district = a.district, theme = a.theme, hidden = a.hidden })
    end
    local out = {}
    for _, zone in ipairs(City.map_cfg.zones_enabled) do
        local pool = rng:shuffle(pools[zone] or {})
        for i = 1, math.min(per_zone[zone] or 0, #pool) do
            out[#out + 1] = pool[i]
        end
    end
    -- 密室和偏远补给点固定有箱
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
-- 同样是承重墙，路障、废车、闸门用各自的模型；没配就退回墙体模型
local SKIN_ASSET = { car = 'car', barricade = 'barricade', gate = 'gate' }

local function bound(key)
    return Assets.id('props', key) ~= nil or Assets.has_scene_model(key) == true
end

local function run_asset(kind, skin)
    local key = SKIN_ASSET[skin]
    return key and bound(key) and key or WALL_ASSET[kind]
end

local function place_run(run)
    local layout = City.layout
    -- 分帧建造期间，单格脆弱墙或封堵门可能已经被炸开。
    if run.cells == 1 and Generator.cell_at(layout, run.x, run.y) ~= run.kind then
        return
    end
    local key = run_asset(run.kind, run.skin)
    local placeholder = not Assets.id('props', key)
    local angle = run.vertical and 90 or 0
    local obj
    if City.baked and run.kind == Generator.WALL then
        obj = nil -- 楼和路障已经摆在编辑器里，只补玩法碰撞
    elseif not placeholder then
        obj = Assets.create_prop(key, y3.point.create(run.x, run.y, 0), angle, run.cells)
    elseif run.skin == 'car' then
        obj = Assets.scene_model(key, run.x, run.y, angle)
    end
    for k = 0, run.cells - 1 do
        local shift = (k * 2 - run.cells + 1) * layout.cell / 2
        local x = run.x + (run.vertical and 0 or shift)
        local y = run.y + (run.vertical and shift or 0)
        local _, index = Generator.cell_at(layout, x, y)
        if placeholder and run.skin ~= 'car' and not (City.baked and run.kind == Generator.WALL) then
            obj = Assets.scene_model(key, x, y, angle)
        end
        if obj or City.baked then
            set_cell_collision(x, y, true)
            walls[index] = obj
        else
            layout.cells[index] = Generator.OPEN
        end
    end
end

local SKYLINE = { 'apartment', 'warehouse', 'house' }

---不影响碰撞的街景：路灯、行道树、铺路、城外天际线
---@return table[] { key, x, y, angle }
local function street_scenery(layout)
    local list, w = {}, layout.width
    local function mark(key, x, y, angle)
        if Assets.has_scene_model(key) then
            list[#list + 1] = { key, x, y, angle }
        end
    end
    local lamps = {}
    for index, surface in ipairs(layout.surface) do
        local col, row = (index - 1) % w, (index - 1) // w
        local x, y = City.cell_center(index)
        if surface == 3 and col % 2 == 0 and row % 2 == 0 then
            mark('road', x + layout.cell / 2, y + layout.cell / 2, 0)
        end
        -- 主街、次街贴墙的一侧每隔七格左右立一根灯或一棵树
        if (surface == 2 or surface == 3) and layout.cells[index] == Generator.OPEN
            and (layout.cells[index - 1] == Generator.WALL or layout.cells[index - w] == Generator.WALL) then
            local near = false
            for _, other in ipairs(lamps) do
                near = near or math.max(math.abs(other[1] - col), math.abs(other[2] - row)) < 7
            end
            if not near then
                lamps[#lamps + 1] = { col, row }
                local dx = layout.cells[index - 1] == Generator.WALL and -0.42 or 0
                local dy = dx == 0 and -0.42 or 0
                mark(#lamps % 3 == 0 and 'tree' or 'lamp', x + dx * layout.cell, y + dy * layout.cell, 0)
            end
        end
    end
    -- 大型模型放在可玩范围之外，给室内搜刮保留视野。
    for i = 0, 7 do
        local mid = layout.origin + (i * 9 + 4) * layout.cell
        local lo, hi = layout.origin - 5 * layout.cell, layout.origin + (w + 5) * layout.cell
        mark(SKYLINE[(layout.seed + i) % #SKYLINE + 1], mid, hi, 180)
        mark(SKYLINE[(layout.seed + i + 1) % #SKYLINE + 1], lo, mid, 90)
        mark(i % 2 == 0 and 'truck' or 'container', mid, lo + 2 * layout.cell, 0)
        mark(i % 2 == 0 and 'container' or 'truck', hi - 2 * layout.cell, mid, 90)
    end
    return list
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
    if not City.baked then
        for index, kind in ipairs(layout.cells) do
            if WALL_ASSET[kind] and not bound(run_asset(kind, layout.skins[index])) then
                layout.cells[index] = Generator.OPEN
            end
        end
    end
    local runs = Generator.wall_runs(layout)
    local markers = City.baked and {} or street_scenery(layout)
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

---玩法临时改动几格：关上安全屋的门、升起闸门。solid 为 false 时恢复通行。
---没有可见模型的城市不会出现看不见的墙，返回 false。
---@param cells integer[] 单元格下标
---@param solid boolean
---@param key string? 模型键，默认封堵门
---@return boolean changed
function City.set_barrier(cells, solid, key)
    key = key or 'door_sealed'
    if solid and not bound(key) then
        return false
    end
    local layout = City.layout
    for _, index in ipairs(cells) do
        local x, y = City.cell_center(index)
        if walls[index] then
            walls[index]:remove()
            walls[index] = nil
        end
        if solid then
            local vertical = Generator.is_solid(layout, index - layout.width) and Generator.is_solid(layout, index + layout.width)
            walls[index] = Assets.create_prop(key, y3.point.create(x, y, 0), vertical and 90 or 0)
                or Assets.scene_model(key, x, y, vertical and 90 or 0)
        end
        layout.cells[index] = solid and Generator.SEALED or Generator.DOOR
        set_cell_collision(x, y, solid)
    end
    return true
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

