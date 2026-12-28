--[[
    种子城市生成器
    ================================================================
    输入「城市规格 + 地形种子」，输出纯数据布局；不调用 y3 接口。

    流程（每段一个文件）：
      city_streets  裁一块真实老城区的街道骨架，地标占位，切小巷，连成一张网
      city_lots     街廓盖成可进的楼、院子或实心楼
      city_flow     路障、警报捷径、路边停车、物件位、感染者刷新位

    连通性由结构保证，不靠碰运气：
      - 走不到的路段一律用小巷接进主网；
      - 每栋能进的楼至少有一扇敞开的临街门；
      - 路障只在绕得过去时才放。
    单测会对大量种子做洪水填充复核。

    地标模板字符：
      #  承重墙      W  脆弱墙（可炸开）   D/E/F  门（同一字母为一组，至少一扇敞开）
      .  室外地面    ,  室内地面           C      室内物资锚点
      P  街边物件位  Z  感染者刷新位       X      地标中心
      S  安全屋的门（开局敞开，可由玩家关上）
]]

local ROOT = (...):match('^(.*)world%.city_generator$') or ''
local Prng    = require(ROOT .. 'world.prng')
local Streets = require(ROOT .. 'world.city_streets')
local Lots    = require(ROOT .. 'world.city_lots')
local Flow    = require(ROOT .. 'world.city_flow')

local CityGenerator = {}

---单元格类型
CityGenerator.OPEN   = 0
CityGenerator.WALL   = 1
CityGenerator.WEAK   = 2
CityGenerator.SEALED = 3
CityGenerator.DOOR   = 4

---地面类型（layout.surface）：只影响长相，不影响通行
CityGenerator.SURFACES = { [0] = 'solid', 'lane', 'street', 'main', 'landmark', 'indoor', 'yard' }

local DOOR_GROUPS = { D = true, E = true, F = true }

CityGenerator.rotate = Streets.rotate

---把一个地标模板落到格子上
local function stamp_site(ctx, rng, site)
    local layout, w, lm = ctx.layout, ctx.w, site.cfg
    local groups, order = {}, {}
    local safe = { key = lm.key, district = lm.district, doors = {}, floor = {} }
    for y = site.y0, site.y0 + site.th - 1 do
        for x = site.x0, site.x0 + site.tw - 1 do
            local i = y * w + x + 1
            local ch = ctx.mark[i]
            local px, py = ctx.center(i)
            local indoor = ch == ',' or ch == 'C'
            ctx.surface[i] = indoor and 5 or 4
            if ch == '#' then
                ctx.cells[i], ctx.surface[i] = CityGenerator.WALL, 0
            elseif ch == 'W' then
                ctx.cells[i] = CityGenerator.WEAK
            elseif ch == 'S' then
                ctx.cells[i] = CityGenerator.DOOR
                table.insert(safe.doors, i)
            elseif DOOR_GROUPS[ch] then
                if not groups[ch] then
                    groups[ch] = {}
                    order[#order + 1] = ch
                end
                table.insert(groups[ch], { index = i, x = px, y = py })
            elseif ch == 'X' then
                layout.landmarks[lm.key] = { x = px, y = py, district = lm.district }
                safe.x, safe.y = px, py
            end
            if ch == 'C' then
                table.insert(layout.crates, { x = px, y = py, district = lm.district, theme = site.theme })
            end
            if indoor or ch == 'X' then
                table.insert(safe.floor, i)
            end
        end
    end
    for _, name in ipairs(order) do
        for n, door in ipairs(rng:shuffle(groups[name])) do
            local open = n == 1 or not rng:chance(ctx.spec.sealed_permille)
            ctx.cells[door.index] = open and CityGenerator.DOOR or CityGenerator.SEALED
            layout.doors[#layout.doors + 1] = { x = door.x, y = door.y, open = open }
        end
    end
    if #safe.doors > 0 then
        layout.safehouses[#layout.safehouses + 1] = safe
    end
end

local TRIES = 10

---@param stream integer 真正驱动随机的数，第一次就是种子本身
local function build(spec, seed, stream, styles)
    local rng = Prng.new(stream)
    local macro = rng:fork('macro')
    local w, cell = spec.width, spec.cell_size
    local origin = -(w * cell) // 2

    local layout = {
        seed = seed, width = w, cell = cell, origin = origin,
        cells = {}, surface = {}, zone = {}, skins = {},
        blocks = {}, crates = {}, prop_slots = {}, spawns = {}, landmarks = {}, doors = {},
        safehouses = {}, gates = {}, barricades = {}, covers = {},
        corner = { macro:int(0, 1), macro:int(0, 1) },
    }
    -- 宏观洗牌：出生角、核心对角、两侧片区互换；中间一条十字带是商圈
    local corner = layout.corner
    local sides = macro:shuffle({ spec.side_districts[1], spec.side_districts[2] })
    local lo, hi = (w - spec.trunk_cells) // 2, (w + spec.trunk_cells) // 2
    local ctx = {
        spec = spec, w = w, layout = layout, corner = corner,
        cells = layout.cells, surface = layout.surface, zone = layout.zone,
        plan = {}, mark = {}, used = {}, sites = {},
    }
    function ctx.district_at(x, y)
        if (x >= lo and x < hi) or (y >= lo and y < hi) then
            return spec.trunk_district
        end
        local cx, cy = x >= hi and 1 or 0, y >= hi and 1 or 0
        if cx == corner[1] and cy == corner[2] then
            return spec.spawn_district
        elseif cx ~= corner[1] and cy ~= corner[2] then
            return spec.core_district
        end
        return cx ~= corner[1] and sides[1] or sides[2]
    end
    function ctx.center(index)
        return origin + (index - 1) % w * cell + cell // 2, origin + (index - 1) // w * cell + cell // 2
    end
    function ctx.outside(index)
        return Streets.walkable(ctx, index)
    end

    -- 1. 街道
    local streets = rng:fork('streets')
    Streets.crop(ctx, streets, styles)
    Streets.place_landmarks(ctx, streets)
    Streets.carve_lanes(ctx, streets)
    Streets.link_dead_ends(ctx, streets)
    local first = ctx.sites[1]
    for y = first.y0, first.y0 + first.th - 1 do
        for x = first.x0, first.x0 + first.tw - 1 do
            if ctx.mark[y * w + x + 1] == 'X' then
                Streets.connect(ctx, y * w + x + 1)
            end
        end
    end

    -- 2. 盖楼
    for i = 1, w * w do
        local p = ctx.plan[i]
        ctx.cells[i] = p == -1 and CityGenerator.WALL or CityGenerator.OPEN
        ctx.surface[i] = math.max(0, p)
        ctx.zone[i] = ctx.zone[i] or ctx.district_at((i - 1) % w, (i - 1) // w)
    end
    local lots = rng:fork('blocks')
    for _, site in ipairs(ctx.sites) do
        site.theme = lots:weighted(spec.districts[site.cfg.district].themes)
        stamp_site(ctx, lots, site)
    end
    Lots.build(ctx, lots)

    -- 3. 动线
    local flow = rng:fork('flow')
    Flow.block_streets(ctx, flow)
    Flow.break_sight(ctx)
    Flow.park_cars(ctx, flow)
    Flow.top_up_crates(ctx, flow)
    Flow.prop_slots(ctx, flow)
    Flow.spawns(ctx, flow)

    -- 4. 只能炸开才进得去的锚点标成 hidden，交给上层当密室奖励，绝不放普通物资
    local spawn = layout.landmarks.squad_spawn
    local reached = CityGenerator.flood(layout, spawn.x, spawn.y)
    for _, crate in ipairs(layout.crates) do
        local _, index = CityGenerator.cell_at(layout, crate.x, crate.y)
        crate.hidden = not reached[index]
    end
    return layout
end

---约千分之二的种子裁到的窗口放不下地标或接不通路，换一条随机流重来；同一个种子永远得到同一座城
---@param spec table 见 configs/city_blocks.lua
---@param seed integer
---@param styles string[]? 允许使用的街道骨架，不给就全部可用
---@return table layout
function CityGenerator.generate(spec, seed, styles)
    local why
    for try = 0, TRIES - 1 do
        local ok, result = pcall(build, spec, seed, try == 0 and seed or Prng.hash(seed, 'retry' .. try), styles)
        if ok then
            return result
        end
        why = type(result) == 'table' and result.no_fit
        if not why then
            error(result, 0)
        end
    end
    error(string.format('种子 %d 试了 %d 次都盖不出城：%s', seed, TRIES, why))
end

---按「物理搭子」规则摆放街边物件：先定主件，再在战术半径内补能与它起反应的伴生件
---@param layout table
---@param rng Prng
---@param pool table[] { {道具 id, 权重}, ... }
---@param rules table { count, partner_radius, partners = { [id] = { {伴生 id, 千分比}, ... } }, hotspots? = { {x, y}, ... }, hotspot_pool?, hotspot_count?, hotspot_radius? }
---@return table[] props { id, x, y, district }
function CityGenerator.place_props(layout, rng, pool, rules)
    local allowed = {}
    for _, e in ipairs(pool) do
        allowed[e[1]] = true
    end
    local slots = {}
    for i, s in ipairs(layout.prop_slots) do
        slots[i] = s
    end
    rng:shuffle(slots)
    local used, props = {}, {}

    local function put(id, slot, partner_of)
        used[slot] = true
        props[#props + 1] = { id = id, x = slot.x, y = slot.y, district = slot.district, partner_of = partner_of }
    end

    local limit2 = rules.partner_radius * rules.partner_radius

    ---离主件最近的空位
    ---@return boolean placed
    local function put_near(id, slot, partner_of)
        local near, near_d
        for _, other in ipairs(slots) do
            if not used[other] then
                local dx, dy = other.x - slot.x, other.y - slot.y
                local d2 = dx * dx + dy * dy
                if d2 <= limit2 and (not near_d or d2 < near_d) then
                    near, near_d = other, d2
                end
            end
        end
        if near then
            put(id, near, partner_of)
        end
        return near ~= nil
    end

    ---放一个主件和它的伴生件
    local function put_group(slot, from)
        local id = rng:weighted(from)
        put(id, slot)
        local fallback, paired = nil, false
        for _, partner in ipairs(rules.partners[id] or {}) do
            if allowed[partner[1]] then
                fallback = fallback or partner[1]
                if rng:chance(partner[2]) then
                    paired = put_near(partner[1], slot, id) or paired
                end
            end
        end
        -- 一个伴生件都没抽中时补上首选的那个，主件不落单
        if fallback and not paired then
            put_near(fallback, slot, id)
        end
    end

    -- 必有战斗的地点先摆够，剩下的再撒满全城
    for _, spot in ipairs(rules.hotspots or {}) do
        local left, reach2 = rules.hotspot_count, rules.hotspot_radius * rules.hotspot_radius
        for _, slot in ipairs(slots) do
            local dx, dy = slot.x - spot.x, slot.y - spot.y
            if left > 0 and not used[slot] and dx * dx + dy * dy <= reach2 then
                put_group(slot, rules.hotspot_pool)
                left = left - 1
            end
        end
    end
    for _, slot in ipairs(slots) do
        if #props >= rules.count then
            break
        end
        if not used[slot] then
            put_group(slot, pool)
        end
    end
    return props
end

---某片区里的露天积水位置：从物件槽位里抽，已经站着物件的槽位也算，
---所以漏电的配电箱有机会正好泡在水里
---@param rng Prng
---@param district string
---@param count integer
---@return table[] pools { x, y }
function CityGenerator.pick_pools(layout, rng, district, count)
    local slots, pools = {}, {}
    for _, slot in ipairs(layout.prop_slots) do
        if slot.district == district then
            slots[#slots + 1] = slot
        end
    end
    rng:shuffle(slots)
    for i = 1, math.min(count, #slots) do
        pools[i] = { x = slots[i].x, y = slots[i].y }
    end
    return pools
end

---@return integer? cell 越界返回 nil
function CityGenerator.cell_at(layout, x, y)
    local ix = math.floor((x - layout.origin) / layout.cell)
    local iy = math.floor((y - layout.origin) / layout.cell)
    if ix < 0 or iy < 0 or ix >= layout.width or iy >= layout.width then
        return nil
    end
    local index = iy * layout.width + ix + 1
    return layout.cells[index], index
end

---布局指纹，用来核对两端生成结果是否一致
---@return integer
function CityGenerator.fingerprint(layout)
    local h = 0x811C9DC5
    local function feed(v)
        h = ((h ~ (v & 0xFF)) * 0x01000193) & 0xFFFFFFFF
    end
    for _, c in ipairs(layout.cells) do
        feed(c)
    end
    for _, list in ipairs({ layout.crates, layout.prop_slots, layout.spawns, layout.gates, layout.covers }) do
        for _, p in ipairs(list) do
            feed(p.x)
            feed(p.y)
        end
    end
    return h
end

---从某点出发能走到的单元格集合（封堵门与脆弱墙视为不可走）
---@return table<integer, boolean> reached 以单元格下标为键
function CityGenerator.flood(layout, x, y)
    local _, start = CityGenerator.cell_at(layout, x, y)
    local w = layout.width
    local reached, queue, head = { [start] = true }, { start }, 1
    local function visit(index)
        local c = layout.cells[index]
        if not reached[index] and (c == CityGenerator.OPEN or c == CityGenerator.DOOR) then
            reached[index] = true
            queue[#queue + 1] = index
        end
    end
    while queue[head] do
        local i = queue[head]
        head = head + 1
        local col = (i - 1) % w
        if col > 0 then visit(i - 1) end
        if col < w - 1 then visit(i + 1) end
        if i > w then visit(i - w) end
        if i <= w * (w - 1) then visit(i + w) end
    end
    return reached
end

---从某点出发到每一格的步数
---@return table<integer, integer> steps 以单元格下标为键，走不到的没有记录
function CityGenerator.distances(layout, x, y)
    local _, start = CityGenerator.cell_at(layout, x, y)
    local w = layout.width
    local steps, queue, head = { [start] = 0 }, { start }, 1
    while queue[head] do
        local i = queue[head]
        head = head + 1
        local col = (i - 1) % w
        for k = 1, 4 do
            local j = i + (k == 1 and 1 or k == 2 and -1 or k == 3 and w or -w)
            local wraps = (k == 1 and col == w - 1) or (k == 2 and col == 0)
            if not wraps and layout.cells[j] and not steps[j] and not CityGenerator.is_solid(layout, j) then
                steps[j] = steps[i] + 1
                queue[#queue + 1] = j
            end
        end
    end
    return steps
end

---越界算实心
function CityGenerator.is_solid(layout, index)
    local c = layout.cells[index]
    return c ~= CityGenerator.OPEN and c ~= CityGenerator.DOOR
end

---把实心单元格合并成横/竖长条，减少需要创建的墙体数量。
---四面八方全是墙的格子看不见也走不到，直接跳过。
---@return table[] runs { x, y, cells, vertical, kind, skin }
function CityGenerator.wall_runs(layout)
    local w = layout.width
    local taken, runs = {}, {}
    for iy = 0, w - 1 do
        for ix = 0, w - 1 do
            local buried = true
            for dy = math.max(0, iy - 1), math.min(w - 1, iy + 1) do
                for dx = math.max(0, ix - 1), math.min(w - 1, ix + 1) do
                    buried = buried and layout.cells[dy * w + dx + 1] == CityGenerator.WALL
                end
            end
            taken[iy * w + ix + 1] = buried or nil
        end
    end
    local function solid(ix, iy, kind, skin)
        if ix >= w or iy >= w then
            return false
        end
        local index = iy * w + ix + 1
        return not taken[index] and layout.cells[index] == kind and layout.skins[index] == skin
    end
    for iy = 0, w - 1 do
        for ix = 0, w - 1 do
            local kind, skin = layout.cells[iy * w + ix + 1], layout.skins[iy * w + ix + 1]
            local blocking = kind ~= CityGenerator.OPEN and kind ~= CityGenerator.DOOR
            if blocking and not taken[iy * w + ix + 1] then
                local h, v = 1, 1
                if kind == CityGenerator.WALL then
                    while solid(ix + h, iy, kind, skin) do h = h + 1 end
                    while solid(ix, iy + v, kind, skin) do v = v + 1 end
                end
                local vertical = v > h
                local len = vertical and v or h
                for k = 0, len - 1 do
                    taken[(vertical and iy + k or iy) * w + (vertical and ix or ix + k) + 1] = true
                end
                local span = (len - 1) * layout.cell // 2
                runs[#runs + 1] = {
                    x = layout.origin + ix * layout.cell + layout.cell // 2 + (vertical and 0 or span),
                    y = layout.origin + iy * layout.cell + layout.cell // 2 + (vertical and span or 0),
                    cells = len, vertical = vertical, kind = kind, skin = skin,
                }
            end
        end
    end
    return runs
end

return CityGenerator
