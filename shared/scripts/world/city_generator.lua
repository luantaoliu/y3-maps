--[[
    种子城市生成器
    ================================================================
    输入「城市规格 + 地形种子」，输出纯数据布局；不调用 y3 接口。

    连通性由结构保证，不靠碰运气：
      - 街区之间永远留出主干道，任何两个街区都能沿路走到；
      - 模板里同一栋楼的门用同一个字母（D/E/F），每栋至少留一扇敞开。
    单测会对大量种子做洪水填充复核。

    模板字符：
      #  承重墙      W  脆弱墙（可炸开）   D/E/F  门（敞开或封堵，按楼分组）
      .  室外地面    ,  室内地面           C      室内物资锚点
      P  街边物件位  Z  感染者刷新位       X      地标中心
]]

local ROOT = (...):match('^(.*)world%.city_generator$') or ''
local Prng = require(ROOT .. 'world.prng')

local CityGenerator = {}

---单元格类型
CityGenerator.OPEN   = 0
CityGenerator.WALL   = 1
CityGenerator.WEAK   = 2
CityGenerator.SEALED = 3
CityGenerator.DOOR   = 4

local DOOR_GROUPS = { D = true, E = true, F = true }

---把模板顺时针旋转 turns 个 90 度
---@param rows string[]
---@param turns integer
---@return string[]
function CityGenerator.rotate(rows, turns)
    for _ = 1, turns % 4 do
        local n = #rows
        local out = {}
        for y = 1, n do
            local line = {}
            for x = 1, n do
                line[x] = rows[n + 1 - x]:sub(y, y)
            end
            out[y] = table.concat(line)
        end
        rows = out
    end
    return rows
end

---@param spec table
---@param bx integer
---@param by integer
---@param corner table 出生角 { 0|1, 0|1 }
---@param sides string[] 另外两个角的片区
---@return string district
local function district_of(spec, bx, by, corner, sides)
    local mid = (spec.blocks - 1) // 2
    if bx == mid or by == mid then
        return spec.trunk_district
    end
    local cx, cy = bx > mid and 1 or 0, by > mid and 1 or 0
    if cx == corner[1] and cy == corner[2] then
        return spec.spawn_district
    elseif cx ~= corner[1] and cy ~= corner[2] then
        return spec.core_district
    end
    return cx ~= corner[1] and sides[1] or sides[2]
end

---@param spec table 见 configs/city_blocks.lua
---@param seed integer
---@return table layout
function CityGenerator.generate(spec, seed)
    local rng = Prng.new(seed)
    local macro = rng:fork('macro')
    local blocks_rng = rng:fork('blocks')

    local n, bsize, road = spec.blocks, spec.block_cells, spec.road_cells
    local pitch = bsize + road
    local width = n * pitch + road
    local cell = spec.cell_size
    local origin = -(width * cell) // 2

    local layout = {
        seed = seed, width = width, cell = cell, origin = origin,
        cells = {}, blocks = {}, crates = {}, prop_slots = {}, spawns = {}, landmarks = {}, doors = {},
    }
    for i = 1, width * width do
        layout.cells[i] = CityGenerator.OPEN
    end

    local function center(ix, iy)
        return origin + ix * cell + cell // 2, origin + iy * cell + cell // 2
    end

    -- 1. 宏观洗牌：出生角、核心对角、两侧片区互换
    local corner = { macro:int(0, 1), macro:int(0, 1) }
    local sides = macro:shuffle({ spec.side_districts[1], spec.side_districts[2] })
    local by_district = {}
    for by = 0, n - 1 do
        for bx = 0, n - 1 do
            local block = { bx = bx, by = by, district = district_of(spec, bx, by, corner, sides) }
            layout.blocks[#layout.blocks + 1] = block
            local list = by_district[block.district] or {}
            by_district[block.district] = list
            list[#list + 1] = block
        end
    end

    -- 2. 地标落位：每个地标占一个本片区街区
    for _, lm in ipairs(spec.landmarks) do
        local free = {}
        for _, b in ipairs(by_district[lm.district]) do
            if not b.landmark then
                free[#free + 1] = b
            end
        end
        local block = macro:pick(free)
        block.landmark = lm.key
        block.template = lm.template
    end

    -- 3. 街区预制块：主题、模板、旋转、门洞
    for _, block in ipairs(layout.blocks) do
        local themes = spec.districts[block.district].themes
        block.theme = blocks_rng:weighted(themes)
        local pool = spec.templates[block.template or block.theme]
        block.template_index = blocks_rng:int(1, #pool)
        block.turns = blocks_rng:int(0, 3)
        local rows = CityGenerator.rotate(pool[block.template_index], block.turns)
        local ox, oy = road + block.bx * pitch, road + block.by * pitch
        block.x, block.y = center(ox + bsize // 2, oy + bsize // 2)
        local groups, group_order = {}, {}

        for ry = 0, bsize - 1 do
            for rx = 0, bsize - 1 do
                local ch = rows[ry + 1]:sub(rx + 1, rx + 1)
                local ix, iy = ox + rx, oy + ry
                local index = iy * width + ix + 1
                local x, y = center(ix, iy)
                if ch == '#' then
                    layout.cells[index] = CityGenerator.WALL
                elseif ch == 'W' then
                    layout.cells[index] = CityGenerator.WEAK
                elseif DOOR_GROUPS[ch] then
                    if not groups[ch] then
                        groups[ch] = {}
                        group_order[#group_order + 1] = ch
                    end
                    table.insert(groups[ch], { index = index, x = x, y = y })
                elseif ch == 'C' then
                    layout.crates[#layout.crates + 1] = { x = x, y = y, district = block.district, theme = block.theme }
                elseif ch == 'P' then
                    layout.prop_slots[#layout.prop_slots + 1] = { x = x, y = y, district = block.district, theme = block.theme }
                elseif ch == 'Z' then
                    layout.spawns[#layout.spawns + 1] = { x = x, y = y, district = block.district }
                elseif ch == 'X' and block.landmark then
                    layout.landmarks[block.landmark] = { x = x, y = y, district = block.district }
                end
            end
        end

        for _, name in ipairs(group_order) do
            local doors = blocks_rng:shuffle(groups[name])
            for i, door in ipairs(doors) do
                local open = i == 1 or not blocks_rng:chance(spec.sealed_permille)
                layout.cells[door.index] = open and CityGenerator.DOOR or CityGenerator.SEALED
                layout.doors[#layout.doors + 1] = { x = door.x, y = door.y, open = open }
            end
        end
    end

    layout.corner = corner

    -- 4. 只能炸开才进得去的锚点标成 hidden，交给上层当密室奖励，绝不放普通物资
    local road_x, road_y = center(0, 0)
    local reached = CityGenerator.flood(layout, road_x, road_y)
    for _, crate in ipairs(layout.crates) do
        local _, index = CityGenerator.cell_at(layout, crate.x, crate.y)
        crate.hidden = not reached[index]
    end
    return layout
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
    for _, list in ipairs({ layout.crates, layout.prop_slots, layout.spawns }) do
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

---把实心单元格合并成横/竖长条，减少需要创建的墙体数量
---@return table[] runs { x, y, cells, vertical, kind }
function CityGenerator.wall_runs(layout)
    local w = layout.width
    local taken, runs = {}, {}
    local function solid(ix, iy, kind)
        if ix >= w or iy >= w then
            return false
        end
        local index = iy * w + ix + 1
        return not taken[index] and layout.cells[index] == kind
    end
    for iy = 0, w - 1 do
        for ix = 0, w - 1 do
            local kind = layout.cells[iy * w + ix + 1]
            local blocking = kind ~= CityGenerator.OPEN and kind ~= CityGenerator.DOOR
            if blocking and not taken[iy * w + ix + 1] then
                local h, v = 1, 1
                if kind == CityGenerator.WALL then
                    while solid(ix + h, iy, kind) do h = h + 1 end
                    while solid(ix, iy + v, kind) do v = v + 1 end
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
                    cells = len, vertical = vertical, kind = kind,
                }
            end
        end
    end
    return runs
end

return CityGenerator
