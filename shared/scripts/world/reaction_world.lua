--[[
    理化反应世界（Reaction World）
    ================================================================
    只实现通用法则，不认识任何具体道具、怪物或地图：

      刺激 stimulus   一次能量作用：受热、放电、水冲、深冷、冲击、腐蚀……
      介质 medium     铺在地上或飘在空中的一片东西：水、油、火、酸、冰、可燃气
      材质 material   实体本身：血肉、重甲、金属、混凝土
      状态 status     附着在实体上的暂时属性：潮湿、浸油、着火、触电、脆化
      爆发 burst      一次释放：若干圈刺激 + 若干滩介质 + 声响

    介质、状态、实体载荷（payload）共用同一种反应写法：

      on = { <刺激名> = { min_power=, becomes=, remove=, drain=, burst=, delay=, strip=, extra= } }

    于是「油桶遇火」「冰遇热化水」「脆甲遇重击碎裂」走的是同一段代码。
    新增物件只要在配置里声明属性，就会自动和世界里其他东西起反应。

    本模块不调用任何 y3 接口。落地方通过 ports 和实体上的回调接入：
      ports.blocked(x, y)           -> 该点是否为实心地形
      ports.cue(name, x, y, opts)   -> 表现层（音效/特效）
      ports.noise(x, y, r, source)  -> 声学
      ports.breach(x, y, r)         -> 炸开脆弱墙体
      entity.locate()               -> x, y（已消失时返回 nil）
      entity.hurt(amount, channel, source, pen)
      entity.place(x, y)            -> 位移
      entity.mobility(mult)         -> 移速倍率变化
      entity.status(name, on)       -> 状态变化
      entity.strip(ratio)           -> 永久剥甲
      entity.broken(source)         -> 自身耐久耗尽（仅由本模块管耐久的实体）
      entity.struck(kind, power, source) -> 受到任何刺激（警报器等）
]]

local ROOT = (...):match('^(.*)world%.reaction_world$') or ''
local SpatialGrid = require(ROOT .. 'world.spatial_grid')

---@class ReactionWorld
local World = {}
World.__index = World

local function sorted_keys(t)
    local keys = {}
    for k in next, t do
        keys[#keys + 1] = k
    end
    table.sort(keys)
    return keys
end

---@param laws table  { stimuli, media, materials, statuses, bursts, tuning }
---@param ports table
---@return ReactionWorld
function World.new(laws, ports)
    return setmetatable({
        laws         = laws,
        ports        = ports or {},
        tuning       = laws.tuning,
        status_order = sorted_keys(laws.statuses),
        time         = 0,
        next_id      = 1,
        entities     = {},   -- 按加入顺序排列，遍历稳定
        by_id        = {},
        patches      = {},
        queue        = {},   -- 延迟爆发
        grid         = SpatialGrid.new(laws.tuning.grid_size),
        grid_time    = -1,
    }, World)
end

-- ============================================================================
-- 实体
-- ============================================================================

---@param e table { team, material, radius, mass, solid, integrity, payload, emitter, x, y, ... }
---@return table
function World:add(e)
    e.id = self.next_id
    self.next_id = self.next_id + 1
    e.states = {}
    e.radius = e.radius or 40
    e.mass = e.mass or 1
    e.speed_mult = 1
    self.entities[#self.entities + 1] = e
    self.by_id[e.id] = e
    self.grid_time = -1
    return e
end

function World:remove(e)
    if e and not e.gone then
        e.gone = true
        self.by_id[e.id] = nil
        self.grid_time = -1
    end
end

---@return number? x, number? y
local function locate(e)
    if e.gone then
        return nil
    end
    if e.locate then
        return e.locate()
    end
    return e.x, e.y
end

---刷新空间索引；同一时刻只重建一次
function World:refresh_index(force)
    if self.grid_time == self.time and not force then
        return
    end
    self.grid_time = self.time
    self.grid:clear()
    local kept = {}
    for _, e in ipairs(self.entities) do
        local x, y = locate(e)
        if x then
            kept[#kept + 1] = e
            e.prev_x, e.prev_y = e.cx or x, e.cy or y
            e.cx, e.cy = x, y
            self.grid:insert(e, x, y, e.radius)
        elseif not e.gone then
            e.gone = true
            self.by_id[e.id] = nil
        end
    end
    self.entities = kept
end

---@param x number
---@param y number
---@param radius number
---@param fn fun(e: table, dist: number): boolean?
function World:each_entity(x, y, radius, fn)
    self:refresh_index()
    self.grid:each(x, y, radius, function(e, d)
        if not e.gone then
            return fn(e, d)
        end
    end)
end

---先收集再处理，避免处理途中增删实体影响遍历
function World:gather(x, y, radius)
    local list = {}
    self:each_entity(x, y, radius, function(e, d)
        list[#list + 1] = { e, d }
    end)
    return list
end

-- ============================================================================
-- 属性
-- ============================================================================

---实体对某种刺激的响应系数 = 材质 × 所有附着状态
function World:response(e, kind)
    local mat = self.laws.materials[e.material]
    local c = (mat and mat.response and mat.response[kind]) or 1
    for _, name in ipairs(self.status_order) do
        if e.states[name] then
            local r = self.laws.statuses[name].response
            if r and r[kind] then
                c = c * r[kind]
            end
        end
    end
    return c
end

function World:conductivity(e)
    local mat = self.laws.materials[e.material]
    local c = (mat and mat.conductivity) or 0
    for _, name in ipairs(self.status_order) do
        if e.states[name] then
            c = math.max(c, self.laws.statuses[name].conductivity or 0)
        end
    end
    return c
end

function World:has_status(e, name)
    return e.states[name] ~= nil
end

function World:clear_status(e, name)
    if e.states[name] then
        e.states[name] = nil
        if e.status then
            e.status(name, false)
        end
    end
end

---@return boolean applied
function World:add_status(e, name, source, duration)
    local law = self.laws.statuses[name]
    local mat = self.laws.materials[e.material]
    if law.needs and not (mat and mat[law.needs]) then
        return false
    end
    if law.living and not e.living then
        return false
    end
    for _, other in ipairs(law.blocked_by or {}) do
        if e.states[other] then
            return false
        end
    end
    for _, other in ipairs(law.cancels or {}) do
        self:clear_status(e, other)
    end
    local until_time = self.time + (duration or law.duration)
    local st = e.states[name]
    if st then
        st.expire = math.max(st.expire, until_time)
        st.source = source or st.source
        return true
    end
    e.states[name] = { expire = until_time, source = source, next_tick = self.time + 1 }
    if e.status then
        e.status(name, true)
    end
    return true
end

-- ============================================================================
-- 通用反应执行
-- ============================================================================

function World:cue(name, x, y, opts)
    if name and self.ports.cue then
        self.ports.cue(name, x, y, opts or {})
    end
end

---把一条反应规则作用到载体上。holder 是介质片或实体。
---@return number extra 对本次伤害的额外倍率
function World:apply_rule(rule, holder, kind, power, opts)
    local x, y = holder.cx or holder.x, holder.cy or holder.y
    if rule.cue then
        self:cue(rule.cue, x, y, { source = opts.source })
    end
    if rule.strip and holder.strip then
        holder.strip(rule.strip, opts.source)
    end
    if rule.burst then
        self:schedule_burst(rule.burst, x, y, {
            source = opts.source,
            angle  = opts.angle,
            ignore = rule.spare_holder and holder or nil,
            carrier = holder,
        }, rule.delay or 0)
    end
    return rule.extra or 1
end

---刺激作用在一片介质上
function World:touch_patch(patch, kind, power, opts)
    local rule = self.laws.media[patch.medium].on[kind]
    if patch.gone or not rule or power < (rule.min_power or 0) then
        return
    end
    if rule.drain then
        patch.charge = patch.charge - power * rule.drain
        if patch.charge > 0 then
            return
        end
    end
    self:apply_rule(rule, patch, kind, power, opts)
    if rule.becomes then
        self:convert_patch(patch, rule.becomes, opts.source)
    else
        patch.gone = true
    end
end

---刺激作用在一个实体上
---@param opts table? { source, angle, push, harmless, pen }
function World:touch(e, kind, power, opts)
    if e.gone or power <= 0 then
        return
    end
    opts = opts or {}
    if e.struck then
        e.struck(kind, power, opts.source)
    end
    local law = self.laws.stimuli[kind]
    local extra = 1

    for _, name in ipairs(self.status_order) do
        local st = e.states[name]
        local rule = st and self.laws.statuses[name].on and self.laws.statuses[name].on[kind]
        if rule and power >= (rule.min_power or 0) then
            if not e.cx then
                e.cx, e.cy = locate(e)
            end
            extra = extra * self:apply_rule(rule, e, kind, power, opts)
            self:clear_status(e, name)
            if rule.becomes then
                self:add_status(e, rule.becomes, opts.source)
            end
        end
    end

    local rule = e.payload and not e.payload_spent and e.payload[kind]
    if rule and power >= (rule.min_power or 0) then
        self:release_payload(e, rule, opts)
    end

    for _, name in ipairs(law.applies or {}) do
        if power >= (self.laws.statuses[name].apply_power or 0) and self:add_status(e, name, opts.source) then
            break
        end
    end

    if opts.push and opts.angle then
        self:shove(e, opts.angle, opts.push, opts.source)
    end

    if law.harm and not opts.harmless then
        local by_team = law.team_harm and law.team_harm[e.team] or 1
        self:hurt(e, power * law.harm * by_team * self:response(e, kind) * extra, law.channel, opts.source, opts.pen or law.pen)
    end
end

function World:hurt(e, amount, channel, source, pen)
    if e.gone or amount <= 0 then
        return
    end
    if e.hurt then
        e.hurt(amount, channel, source, pen or 0)
        return
    end
    if e.integrity then
        e.integrity = e.integrity - amount
        if e.integrity <= 0 then
            self:break_entity(e, source)
        end
    end
end

---耐久归零：先放出载荷，再移除
function World:break_entity(e, source)
    if e.gone or e.breaking then
        return
    end
    e.breaking = true
    if e.payload and e.payload.broken and not e.payload_spent then
        self:release_payload(e, e.payload.broken, { source = source })
    end
    if e.broken then
        e.broken(source)
    end
    self:remove(e)
end

---释放实体载荷（油桶、背罐、液氮罐、自爆囊……）
function World:release_payload(e, rule, opts)
    if e.payload_spent then
        return
    end
    e.payload_spent = true
    if not e.cx then
        e.cx, e.cy = locate(e)
    end
    self:apply_rule(rule, e, 'broken', 0, opts)
    if rule.consume and not e.breaking then
        self:break_entity(e, opts.source)
    end
end

-- ============================================================================
-- 介质
-- ============================================================================

---@param opts table? { ttl, source, charge, quiet } quiet：只出画面不出声，用于开局就存在的介质
function World:spill(medium, x, y, radius, opts)
    opts = opts or {}
    local law = self.laws.media[medium]
    local ttl = opts.ttl or law.ttl
    for _, p in ipairs(self.patches) do
        if not p.gone and p.medium == medium then
            local dx, dy = p.x - x, p.y - y
            local near = p.r * 0.5
            if dx * dx + dy * dy <= near * near then
                p.r = math.min(law.max_radius, math.max(p.r, radius) + radius * 0.15)
                p.expire = math.max(p.expire, self.time + ttl)
                p.charge = 100
                p.source = opts.source or p.source
                return p
            end
        end
    end
    local alive = 0
    local oldest
    for _, p in ipairs(self.patches) do
        if not p.gone then
            alive = alive + 1
            if not oldest or p.expire < oldest.expire then
                oldest = p
            end
        end
    end
    if alive >= self.tuning.max_patches and oldest then
        oldest.gone = true
    end
    local patch = {
        medium = medium, x = x, y = y, r = math.min(radius, law.max_radius),
        charge = opts.charge or 100, expire = self.time + ttl,
        next_emit = self.time, source = opts.source,
    }
    self.patches[#self.patches + 1] = patch
    self:cue(law.cue, x, y, { radius = patch.r, time = ttl, loop = true, patch = patch, quiet = opts.quiet })
    return patch
end

function World:convert_patch(patch, medium, source)
    patch.gone = true
    return self:spill(medium, patch.x, patch.y, patch.r, { source = source or patch.source })
end

function World:each_patch(x, y, radius, fn)
    -- 处理过程中可能新增介质，只看进入时已有的
    for i = 1, #self.patches do
        local p = self.patches[i]
        if not p.gone then
            local dx, dy = p.x - x, p.y - y
            local limit = p.r + radius
            if dx * dx + dy * dy <= limit * limit then
                fn(p)
            end
        end
    end
end

---某点是否处在带指定标签的介质里（如 opaque 遮蔽视线）
function World:medium_tag_at(x, y, tag)
    for _, p in ipairs(self.patches) do
        if not p.gone and self.laws.media[p.medium][tag] then
            local dx, dy = p.x - x, p.y - y
            if dx * dx + dy * dy <= p.r * p.r then
                return p
            end
        end
    end
    return nil
end

-- ============================================================================
-- 刺激传播
-- ============================================================================

---两点之间是否被实心地形隔开
function World:occluded(x0, y0, x1, y1)
    local blocked = self.ports.blocked
    if not blocked then
        return false
    end
    local dx, dy = x1 - x0, y1 - y0
    local dist = math.sqrt(dx * dx + dy * dy)
    local steps = math.floor(dist / self.tuning.probe_step)
    for i = 1, steps - 1 do
        local t = i / steps
        if blocked(x0 + dx * t, y0 + dy * t) then
            return true
        end
    end
    return false
end

local function angle_to(x0, y0, x1, y1)
    return math.deg(math.atan(y1 - y0, x1 - x0))
end

local function angle_gap(a, b)
    return math.abs((a - b + 180) % 360 - 180)
end

---范围刺激。会导电的刺激沿连续导体扩散，其余按距离衰减。
---@param opts table? { source, angle, cone, push, by_team, pen, ignore, flat, harmless }
function World:stimulate(kind, x, y, radius, power, opts)
    opts = opts or {}
    if self.laws.stimuli[kind].conducts then
        return self:discharge(kind, x, y, radius, power, opts)
    end
    self:each_patch(x, y, radius, function(p)
        self:touch_patch(p, kind, power, opts)
    end)
    for _, pair in ipairs(self:gather(x, y, radius)) do
        local e, d = pair[1], pair[2]
        if e ~= opts.ignore then
            local dir = d > 1 and angle_to(x, y, e.cx, e.cy) or (opts.angle or 0)
            if not opts.cone or angle_gap(dir, opts.angle or 0) <= opts.cone / 2 or d <= e.radius then
                local base = (opts.by_team and opts.by_team[e.team]) or power
                local fall = opts.flat and 1 or math.max(self.tuning.edge_power, 1 - d / (radius + e.radius))
                if self:occluded(x, y, e.cx, e.cy) then
                    fall = fall * self.tuning.wall_leak
                end
                self:touch(e, kind, base * fall, {
                    source = opts.source, angle = opts.cone and opts.angle or dir, pen = opts.pen,
                    push = opts.push and opts.push * fall or nil, harmless = opts.harmless,
                })
            end
        end
    end
end

---沿导体的广度优先放电：水体、金属、潮湿的身体都算导体
function World:discharge(kind, x, y, radius, power, opts)
    local t = self.tuning
    self:refresh_index()
    local seen_e, seen_p, touched = {}, {}, 0
    if opts.origin then
        seen_e[opts.origin.id] = true
    end
    local frontier = { { x = x, y = y, r = radius, power = power, hops = 0 } }
    local head = 1
    while frontier[head] and touched < t.max_conduct_nodes do
        local node = frontier[head]
        head = head + 1
        self:each_patch(node.x, node.y, node.r, function(p)
            if not seen_p[p] then
                seen_p[p] = true
                local c = self.laws.media[p.medium].conductivity or 0
                self:touch_patch(p, kind, node.power, opts)
                if c > 0 and not p.gone and node.hops < t.max_conduct_hops then
                    self:cue(self.laws.stimuli[kind].carrier_cue, p.x, p.y, { radius = p.r })
                    frontier[#frontier + 1] = { x = p.x, y = p.y, r = p.r, power = node.power * c, hops = node.hops + 1 }
                end
            end
        end)
        for _, pair in ipairs(self:gather(node.x, node.y, node.r + t.arc_gap)) do
            local e, d = pair[1], pair[2]
            local c = self:conductivity(e)
            local reach = node.r + e.radius + (c >= t.good_conductor and t.arc_gap or t.contact_gap)
            if not seen_e[e.id] and e ~= opts.ignore and d <= reach then
                seen_e[e.id] = true
                touched = touched + 1
                -- by_team 给的是源头威力，沿途损耗按同一比例折算
                local base = opts.by_team and opts.by_team[e.team]
                self:touch(e, kind, base and base * node.power / power or node.power, opts)
                if c >= t.good_conductor and node.hops < t.max_conduct_hops then
                    frontier[#frontier + 1] = { x = e.cx, y = e.cy, r = e.radius, power = node.power * c, hops = node.hops + 1 }
                end
            end
        end
    end
    return touched
end

-- ============================================================================
-- 力学：推移与撞墙
-- ============================================================================

function World:solid_at(x, y, except)
    local hit
    self.grid:each(x, y, except.radius * 0.6, function(e)
        if e ~= except and e.solid and not e.gone then
            hit = e
            return true
        end
    end)
    return hit
end

function World:shove(e, angle, distance, source)
    if not e.place or e.anchored or distance <= 0 then
        return
    end
    local x, y = locate(e)
    if not x then
        return
    end
    local slip = 1
    self:each_patch(x, y, 0, function(p)
        slip = math.max(slip, self.laws.media[p.medium].slip or 1)
    end)
    local total = math.min(distance * slip / e.mass, self.tuning.max_shove)
    local step = self.tuning.shove_step
    local rad = math.rad(angle)
    local ux, uy = math.cos(rad), math.sin(rad)
    local moved, obstacle, hit_terrain = 0, nil, false
    self:refresh_index()
    while moved < total do
        local len = math.min(step, total - moved)
        local nx, ny = x + ux * len, y + uy * len
        if self.ports.blocked and self.ports.blocked(nx, ny) then
            hit_terrain = true
            break
        end
        obstacle = self:solid_at(nx, ny, e)
        if obstacle then
            break
        end
        x, y, moved = nx, ny, moved + len
    end
    if moved > 0 then
        e.place(x, y)
        e.cx, e.cy = x, y
    end
    if (hit_terrain or obstacle) and total - moved >= self.tuning.slam_min then
        local power = math.min(total - moved, self.tuning.slam_cap) * self.tuning.slam_power
        self:cue('wall_slam', x, y, {})
        self:touch(e, 'slam', power, { source = source })
        if obstacle then
            self:touch(obstacle, 'kinetic', power * 0.5, { source = source })
        end
    end
end

-- ============================================================================
-- 爆发
-- ============================================================================

function World:schedule_burst(id, x, y, opts, delay)
    self.queue[#self.queue + 1] = { at = self.time + (delay or 0), id = id, x = x, y = y, opts = opts or {} }
end

---立即执行一次爆发
---@param opts table? { source, angle, ignore, carrier, scale }
function World:burst(id, x, y, opts)
    opts = opts or {}
    local b = self.laws.bursts[id]
    local scale = opts.scale or 1
    self:cue(b.cue, x, y, { angle = opts.angle, source = opts.source, force = true })
    if b.noise and self.ports.noise then
        self.ports.noise(x, y, b.noise, { source = opts.source, explosive = b.explosive, id = id })
    end
    if b.breach and self.ports.breach then
        self.ports.breach(x, y, b.breach)
    end
    for _, w in ipairs(b.waves or {}) do
        self:stimulate(w.kind, x, y, w.radius, w.power * scale, {
            source = opts.source, angle = opts.angle, cone = w.cone, push = w.push,
            by_team = w.by_team, pen = w.pen, ignore = opts.ignore, flat = w.flat,
        })
    end
    for _, s in ipairs(b.spills or {}) do
        self:spill(s.medium, x, y, s.radius, { ttl = s.ttl, source = opts.source })
    end
    if b.jet and opts.carrier then
        opts.carrier.jet = { law = b.jet, expire = self.time + b.jet.duration, next = self.time, source = opts.source,
            x = x, y = y }
        self.jets = self.jets or {}
        self.jets[#self.jets + 1] = opts.carrier.jet
    end
end

-- ============================================================================
-- 直线检测（子弹擦过街边物件）
-- ============================================================================

---返回线段上最先碰到、且满足 accept 的实体
function World:raycast(x0, y0, x1, y1, accept)
    self:refresh_index()
    local dx, dy = x1 - x0, y1 - y0
    local len2 = dx * dx + dy * dy
    if len2 <= 1 then
        return nil
    end
    local best, best_t
    local half = math.sqrt(len2) / 2
    self.grid:each((x0 + x1) / 2, (y0 + y1) / 2, half, function(e)
        if not e.gone and accept(e) then
            local t = ((e.cx - x0) * dx + (e.cy - y0) * dy) / len2
            if t > 0 and t < 1 and (not best_t or t < best_t) then
                local px, py = x0 + dx * t - e.cx, y0 + dy * t - e.cy
                if px * px + py * py <= e.radius * e.radius then
                    best, best_t = e, t
                end
            end
        end
    end)
    return best, best_t
end

-- ============================================================================
-- 推进
-- ============================================================================

function World:run_queue()
    local budget = self.tuning.max_bursts_per_tick
    local pending = self.queue
    self.queue = {}
    for _, item in ipairs(pending) do
        if budget > 0 and item.at <= self.time then
            budget = budget - 1
            self:burst(item.id, item.x, item.y, item.opts)
        else
            self.queue[#self.queue + 1] = item
        end
    end
end

---持续喷射（消防栓水柱等）
function World:run_jets()
    if not self.jets then
        return
    end
    local kept = {}
    for _, j in ipairs(self.jets) do
        if self.time < j.expire then
            kept[#kept + 1] = j
            if self.time >= j.next then
                j.next = self.time + j.law.every
                self:stimulate(j.law.kind, j.x, j.y, j.law.radius, j.law.power,
                    { source = j.source, push = j.law.push })
            end
        end
    end
    self.jets = kept
end

function World:run_patches()
    local kept = {}
    for i = 1, #self.patches do
        local p = self.patches[i]
        if not p.gone and self.time >= p.expire then
            p.gone = true
        end
        if not p.gone then
            local law = self.laws.media[p.medium]
            if law.emits and self.time >= p.next_emit then
                p.next_emit = self.time + law.emits.every
                self:stimulate(law.emits.kind, p.x, p.y, p.r, law.emits.power,
                    { source = p.source, flat = true })
            end
            if law.contact and not p.gone then
                for _, pair in ipairs(self:gather(p.x, p.y, p.r)) do
                    local e = pair[1]
                    if law.contact.status then
                        self:add_status(e, law.contact.status, p.source, law.contact.duration)
                    end
                    local ignore=e.ignore_ground and e.ignore_ground(p.medium)
                    if law.contact.speed and not ignore then
                        e.contact_speed = math.min(e.contact_speed or 1, law.contact.speed)
                    end
                    if not ignore and law.contact.glide and e.place and not e.anchored then
                        self:glide(e, law.contact.glide)
                    end
                end
            end
        end
    end
    for _, p in ipairs(self.patches) do
        if not p.gone then
            kept[#kept + 1] = p
        end
    end
    self.patches = kept
end

---冰面惯性：沿上一刻的运动方向多滑一段，遇到障碍停下
function World:glide(e, ratio)
    if e.glide_time == self.time or not e.prev_x then
        return
    end
    e.glide_time = self.time
    local dx, dy = (e.cx - e.prev_x) * ratio, (e.cy - e.prev_y) * ratio
    local len = math.sqrt(dx * dx + dy * dy)
    if len < 6 or len > self.tuning.max_shove then
        return
    end
    local nx, ny = e.cx + dx, e.cy + dy
    if not (self.ports.blocked and self.ports.blocked(nx, ny)) and not self:solid_at(nx, ny, e) then
        e.place(nx, ny)
        e.cx, e.cy = nx, ny
    end
end

function World:run_statuses()
    for _, e in ipairs(self.entities) do
        if not e.gone then
            local speed = e.contact_speed or 1
            e.contact_speed = nil
            for _, name in ipairs(self.status_order) do
                local st = e.states[name]
                if st then
                    local law = self.laws.statuses[name]
                    if self.time >= st.expire then
                        self:clear_status(e, name)
                    else
                        speed = speed * (law.speed or 1)
                        if law.tick and self.time >= st.next_tick then
                            st.next_tick = self.time + 1
                            self:hurt(e, law.tick.damage * self:response(e, law.tick.kind),
                                self.laws.stimuli[law.tick.kind].channel, st.source, self.laws.stimuli[law.tick.kind].pen)
                            if law.tick.radiate and not e.gone then
                                -- 着火的身体会点燃脚下的油和气，但不会自己点自己
                                self:each_patch(e.cx, e.cy, e.radius, function(p)
                                    self:touch_patch(p, law.tick.kind, law.tick.radiate, { source = st.source })
                                end)
                            end
                        end
                    end
                end
                if e.gone then
                    break
                end
            end
            if not e.gone and speed ~= e.speed_mult then
                e.speed_mult = speed
                if e.mobility then
                    e.mobility(speed)
                end
            end
        end
    end
end

---自带能量源的实体（发电机、裸露的配电箱）
function World:run_emitters()
    for _, e in ipairs(self.entities) do
        local em = e.emitter
        if em and not e.gone and not e.emitter_off and self.time >= (e.next_emit or 0) then
            e.next_emit = self.time + em.every
            self:stimulate(em.kind, e.cx, e.cy, e.radius + (em.reach or 0), em.power,
                { source = e.source, origin = e, ignore = e, by_team = em.by_team })
        end
    end
end

---@param dt number
function World:tick(dt)
    self.time = self.time + dt
    self:refresh_index()
    self:run_queue()
    self:run_jets()
    self:run_emitters()
    self:run_patches()
    self:run_statuses()
end

return World
