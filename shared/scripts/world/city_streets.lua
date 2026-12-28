--[[
    城市生成 · 第一段：街道
    ================================================================
    真实街道骨架裁一块窗口 → 地标占位 → 太大的街廓再切出小巷 → 断头巷打通 → 全部连成一张网。
    产物是 ctx.plan：每格一个整数
        -1 城市边缘   0 街廓（盖楼）   1 小巷   2 次街   3 主街   4 地标
    只用整数，网页原型里有逐位一致的 JS 版本。
]]

local Streets = {}

-- 地标模板里能从街上直接走进去的字符。D/E/F 门可能被封，不算
local OUTDOOR = { ['.'] = true, P = true, Z = true, X = true, S = true }
local STEP_X, STEP_Y = { 1, -1, 0, 0 }, { 0, 0, 1, -1 }

---把模板顺时针旋转 turns 个 90 度
---@param rows string[]
---@param turns integer
---@return string[]
function Streets.rotate(rows, turns)
    for _ = 1, turns % 4 do
        local n, out = #rows, {}
        for y = 1, #rows[1] do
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

---四邻格，城市最外一圈永远是边缘，所以调用方不用判越界
local function near(ctx, index, k)
    return index + STEP_X[k] + STEP_Y[k] * ctx.w
end
Streets.near = near

---从 start 出发，把 test 为真的格子圈成一片
---@return table comp { cells, x0, y0, x1, y1 }
function Streets.gather(ctx, start, seen, test)
    local w = ctx.w
    local comp = { cells = { start }, x0 = w, y0 = w, x1 = 0, y1 = 0 }
    local list, head = comp.cells, 1
    seen[start] = true
    while list[head] do
        local i = list[head]
        head = head + 1
        local x, y = (i - 1) % w, (i - 1) // w
        comp.x0, comp.x1 = math.min(comp.x0, x), math.max(comp.x1, x)
        comp.y0, comp.y1 = math.min(comp.y0, y), math.max(comp.y1, y)
        for k = 1, 4 do
            local j = near(ctx, i, k)
            if not seen[j] and test(j) then
                seen[j] = true
                list[#list + 1] = j
            end
        end
    end
    return comp
end

-- ============================================================================
-- 1. 裁窗口
-- ============================================================================

---@param styles string[]? 允许使用的骨架 id，不给就全部可用
function Streets.crop(ctx, rng, styles)
    local pool = {}
    for _, s in ipairs(ctx.spec.skeletons) do
        local ok = not styles
        for _, id in ipairs(styles or {}) do
            ok = ok or id == s.id
        end
        if ok then
            pool[#pool + 1] = s
        end
    end
    local skel, w = rng:pick(pool), ctx.w
    local ox, oy = rng:int(0, skel.size - w), rng:int(0, skel.size - w)
    local turns, mirror = rng:int(0, 3), rng:int(0, 1)
    ctx.layout.skeleton = skel.id
    for y = 0, w - 1 do
        for x = 0, w - 1 do
            local sx, sy = mirror == 1 and w - 1 - x or x, y
            for _ = 1, turns do
                sx, sy = sy, w - 1 - sx
            end
            local kind = math.max(0, skel.rows[oy + sy + 1]:byte(ox + sx + 1) - 48)
            local edge = x == 0 or y == 0 or x == w - 1 or y == w - 1
            ctx.plan[y * w + x + 1] = edge and -1 or kind
        end
    end
end

-- ============================================================================
-- 2. 地标占位：尽量不压主街，又要挨着路
-- ============================================================================

local STREET_WEIGHT = { [0] = 0, 1, 4, 9 }

function Streets.place_landmarks(ctx, rng)
    local w, spec = ctx.w, ctx.spec
    -- 前缀和，任意矩形里压了多少路一步算出
    local sat = {}
    for x = 0, w do
        sat[x] = 0
    end
    for y = 1, w do
        sat[y * (w + 1)] = 0
        local row = 0
        for x = 1, w do
            row = row + (STREET_WEIGHT[ctx.plan[(y - 1) * w + x]] or 0)
            sat[y * (w + 1) + x] = sat[(y - 1) * (w + 1) + x] + row
        end
    end
    local function sum(x0, y0, x1, y1)
        return sat[y1 * (w + 1) + x1] - sat[y0 * (w + 1) + x1] - sat[y1 * (w + 1) + x0] + sat[y0 * (w + 1) + x0]
    end

    local taken = {}
    local function free(x0, y0, tw, th)
        for _, r in ipairs(taken) do
            if x0 <= r.x1 + 1 and r.x0 <= x0 + tw and y0 <= r.y1 + 1 and r.y0 <= y0 + th then
                return false
            end
        end
        return true
    end

    local start_x, start_y = ctx.corner[1] * (w - 1), ctx.corner[2] * (w - 1)
    for _, lm in ipairs(spec.landmarks) do
        local pool = spec.templates[lm.template]
        local rows = Streets.rotate(pool[rng:int(1, #pool)], rng:int(0, 3))
        local tw, th = #rows[1], #rows
        local best, bx, by
        for y0 = 2, w - th - 2 do
            for x0 = 2, w - tw - 2 do
                local cx, cy = x0 + tw // 2, y0 + th // 2
                if ctx.district_at(cx, cy) == lm.district and free(x0, y0, tw, th) then
                    local inside = sum(x0, y0, x0 + tw, y0 + th)
                    local ring = sum(x0 - 1, y0 - 1, x0 + tw + 1, y0 + th + 1) - inside
                    local away = math.abs(cx - start_x) + math.abs(cy - start_y)
                    local score = inside * 3 - math.min(ring, 14) * 3 + rng:int(0, 60) + away * (lm.pull or 0)
                    if not best or score < best then
                        best, bx, by = score, x0, y0
                    end
                end
            end
        end
        assert(best, { no_fit = '地标放不下：' .. lm.key })
        taken[#taken + 1] = { x0 = bx, y0 = by, x1 = bx + tw - 1, y1 = by + th - 1 }
        for y = 0, th - 1 do
            for x = 0, tw - 1 do
                local i = (by + y) * w + bx + x + 1
                ctx.plan[i], ctx.mark[i], ctx.zone[i] = 4, rows[y + 1]:sub(x + 1, x + 1), lm.district
            end
        end
        ctx.sites[#ctx.sites + 1] = { cfg = lm, x0 = bx, y0 = by, tw = tw, th = th }
    end
end

-- ============================================================================
-- 3. 小巷
-- ============================================================================

---街廓太大就从中间切一条带拐弯的小巷，拐弯让人看不到巷子另一头
function Streets.carve_lanes(ctx, rng)
    local w, plan = ctx.w, ctx.plan
    local function mass(i)
        return plan[i] == 0
    end
    local seen, stack = {}, {}
    for i = 1, w * w do
        if plan[i] == 0 and not seen[i] then
            stack[#stack + 1] = Streets.gather(ctx, i, seen, mass)
        end
    end
    while #stack > 0 do
        local comp = table.remove(stack)
        local bw, bh = comp.x1 - comp.x0 + 1, comp.y1 - comp.y0 + 1
        local district = ctx.district_at((comp.x0 + comp.x1) // 2, (comp.y0 + comp.y1) // 2)
        local lot = ctx.spec.districts[district].lot
        if math.min(bw, bh) > lot or math.max(bw, bh) > lot * 3 // 2 then
            local across = bw > bh or (bw == bh and rng:chance(500))
            local lo, len = across and comp.x0 or comp.y0, across and bw or bh
            local v0, v1 = across and comp.y0 or comp.x0, across and comp.y1 or comp.x1
            local p = lo + len * rng:int(38, 62) // 100
            local bend = v0 + (v1 - v0) * rng:int(30, 70) // 100
            local q = p + rng:pick({ -2, -1, 1, 2 })
            for _, i in ipairs(comp.cells) do
                local x, y = (i - 1) % w, (i - 1) // w
                local u, v = across and x or y, across and y or x
                if (v <= bend and u == p) or (v >= bend and u == q)
                    or (v == bend and u >= math.min(p, q) and u <= math.max(p, q)) then
                    plan[i] = 1
                end
            end
            local again = {}
            for _, i in ipairs(comp.cells) do
                if plan[i] == 0 and not again[i] then
                    stack[#stack + 1] = Streets.gather(ctx, i, again, mass)
                end
            end
        end
    end
end

---街上能走的格子：路，加上地标里露天的部分
function Streets.walkable(ctx, i)
    local p = ctx.plan[i]
    return p >= 1 and (p < 4 or OUTDOOR[ctx.mark[i]] == true)
end

---断头巷往前几格就是另一条路时，多半打通；剩下的留作死胡同
function Streets.link_dead_ends(ctx, rng)
    local w, plan, spec = ctx.w, ctx.plan, ctx.spec
    for i = 1, w * w do
        if plan[i] == 1 then
            local exits, back = 0, nil
            for k = 1, 4 do
                if Streets.walkable(ctx, near(ctx, i, k)) then
                    exits, back = exits + 1, k
                end
            end
            if exits == 1 then
                -- 1/2 互为反向，3/4 互为反向
                local ahead = back % 2 == 1 and back + 1 or back - 1
                local path, j = {}, near(ctx, i, ahead)
                while plan[j] == 0 and #path < spec.link_reach do
                    path[#path + 1] = j
                    j = near(ctx, j, ahead)
                end
                if #path > 0 and Streets.walkable(ctx, j) and rng:chance(spec.link_permille) then
                    for _, c in ipairs(path) do
                        plan[c] = 1
                    end
                end
            end
        end
    end
end

-- 封得住的东西；其余字符（含室内地面）都能走
local BARRIER = { ['#'] = true, W = true, D = true, E = true, F = true }
local INDOOR  = { [','] = true, C = true, X = true }

---把走不到的路段用最短的小巷接进来，太碎的直接并回街廓
function Streets.connect(ctx, start)
    local w, plan = ctx.w, ctx.plan
    local function walk(i)
        return plan[i] >= 1 and not (plan[i] == 4 and BARRIER[ctx.mark[i]])
    end
    local reached = {}
    Streets.gather(ctx, start, reached, walk)
    for i = 1, w * w do
        if walk(i) and not reached[i] then
            local own = {}
            local comp = Streets.gather(ctx, i, own, walk)
            local street, indoor = 0, true
            for _, c in ipairs(comp.cells) do
                if plan[c] < 4 then
                    street = street + 1
                end
                -- 金库、厢房这类纯室内的片区，从自己的门进出
                indoor = indoor and plan[c] == 4 and INDOOR[ctx.mark[c]] == true
            end
            if street == #comp.cells and street <= 3 then
                for _, c in ipairs(comp.cells) do
                    plan[c] = 0
                end
            elseif not indoor then
                local from, queue, head, hit = {}, {}, 1, nil
                for n, c in ipairs(comp.cells) do
                    queue[n], from[c] = c, 0
                end
                while queue[head] and not hit do
                    local c = queue[head]
                    head = head + 1
                    for k = 1, 4 do
                        local j = near(ctx, c, k)
                        if reached[j] then
                            hit = hit or c
                        elseif not from[j] and plan[j] == 0 then
                            from[j] = c
                            queue[#queue + 1] = j
                        end
                    end
                end
                assert(hit, { no_fit = '有一段路接不进路网' })
                while hit ~= 0 do
                    if plan[hit] == 0 then
                        plan[hit] = 1
                    end
                    hit = from[hit]
                end
                Streets.gather(ctx, i, reached, walk)
            end
        end
    end
end

return Streets
