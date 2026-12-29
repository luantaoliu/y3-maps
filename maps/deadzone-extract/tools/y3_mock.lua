--[[
    离线 Y3 环境：虚拟时钟、单位、伤害、选取、音画句柄
    ================================================================
    只实现脚本实际用到的接口。访问没有实现的字段会直接报错，
    用来拦住写错的 API 名。physics 打开后感染者会真的走过来咬人。
]]

local Mock = {}

local function strict(t, name)
    return setmetatable(t, { __index = function(_, k)
        error(string.format('y3 mock: %s 没有 %s', name, tostring(k)), 2)
    end })
end

function Mock.sorted(t)
    local keys, i = {}, 0
    for k in next, t do
        keys[#keys + 1] = k
    end
    table.sort(keys, function(a, b)
        if type(a) == type(b) then
            return a < b
        end
        return type(a) == 'number'
    end)
    return function()
        i = i + 1
        local k = keys[i]
        if k ~= nil then
            return k, t[k]
        end
    end
end

---代替导入工具写进工程的 asset_bindings.lua，要在载入游戏脚本之前调用
---@param mode string? 'bound' 每一类都有编号；'zero' 只有玩家角色；不填相当于只跑过 objects
---@param root string? 脚本的安装前缀，例如 'deadzone.'
function Mock.bind_assets(mode, root)
    local ids = require((root or '') .. 'configs.editor_ids')
    local n, bindings = 900, {}
    local function fill(category, source)
        local pack = {}
        for key in Mock.sorted(ids[category] or {}) do
            n = n + 1
            pack[key] = n
        end
        bindings[category] = bindings[category] or {}
        bindings[category][source] = pack
    end
    if mode then
        for _, category in ipairs({ 'units', 'models', 'props', 'projectiles', 'vfx', 'sfx' }) do
            for key in Mock.sorted(ids[category] or {}) do
                n = n + 1
                ids[category][key] = category == 'props' and mode == 'bound' and n or 0
            end
        end
    end
    if mode == 'zero' then
        bindings.units = { generated = { survivor_hero = 900 } }
    else
        fill('units', 'generated')
        fill('projectiles', 'generated')
    end
    if mode == 'bound' then
        fill('models', 'tactical')
        fill('models', 'cyber')
        fill('vfx', 'official')
        fill('sfx', 'official')
        fill('sfx', 'generated')
    end
    package.preload[(root or '') .. 'configs.asset_bindings'] = function() return bindings end
    return bindings
end

---@param opts table { players, physics, saves }
function Mock.install(opts)
    local M = {
        clock = 0, seq = 0, units = {}, players = {}, events = {}, keys = {}, messages = {}, ui = {}, ui_visible = {}, ui_clicks = {},
        saves = opts.saves or {}, playing = {}, loops_started = 0, sounds = 0, particles = 0, collisions = 0,
        destructibles = 0, live_destructibles = 0, projectiles = 0, lights = {}, lights_made = 0,
    }

    -- 计时器 -------------------------------------------------------------
    local queue = {}
    local function push(t)
        M.seq = M.seq + 1
        t.seq = M.seq
        local i = #queue + 1
        queue[i] = t
        while i > 1 do
            local p = i // 2
            if queue[p].due < queue[i].due or (queue[p].due == queue[i].due and queue[p].seq < queue[i].seq) then
                break
            end
            queue[p], queue[i] = queue[i], queue[p]
            i = p
        end
    end
    local function pop()
        local top = queue[1]
        local last = table.remove(queue)
        if #queue > 0 and last ~= top then
            queue[1] = last
            local i = 1
            while true do
                local c = i * 2
                if c > #queue then
                    break
                end
                if c < #queue and (queue[c + 1].due < queue[c].due
                    or (queue[c + 1].due == queue[c].due and queue[c + 1].seq < queue[c].seq)) then
                    c = c + 1
                end
                if queue[i].due < queue[c].due or (queue[i].due == queue[c].due and queue[i].seq < queue[c].seq) then
                    break
                end
                queue[i], queue[c] = queue[c], queue[i]
                i = c
            end
        end
        return top
    end
    local function schedule(sec, fn, times)
        assert(type(sec) == 'number' and type(fn) == 'function', '计时器参数错误')
        local t = { due = M.clock + sec, sec = sec, fn = fn, left = times, count = 0 }
        function t:remove()
            self.dead = true
        end
        push(t)
        return t
    end
    function M.advance(seconds)
        local target = M.clock + seconds
        while queue[1] and queue[1].due <= target + 1e-9 do
            local t = pop()
            if not t.dead then
                M.clock = math.max(M.clock, t.due)
                t.count = t.count + 1
                t.fn(t, t.count)
                t.left = t.left and t.left - 1
                if not t.dead and (not t.left or t.left > 0) then
                    t.due = t.due + math.max(t.sec, 0.001)
                    push(t)
                end
            end
        end
        M.clock = target
    end

    -- 点 -----------------------------------------------------------------
    local point_meta = { type = 'point' }
    point_meta.__index = point_meta
    function point_meta:get_x() return self.x end
    function point_meta:get_y() return self.y end
    function point_meta:get_distance_with(p) return math.sqrt((p.x - self.x) ^ 2 + (p.y - self.y) ^ 2) end
    function point_meta:get_angle_with(p) return math.deg(math.atan(p.y - self.y, p.x - self.x)) end
    function M.point(x, y)
        assert(x == x and y == y and math.abs(x) < 1e6 and math.abs(y) < 1e6, '非法坐标')
        return setmetatable({ x = x, y = y }, point_meta)
    end

    -- 事件 ---------------------------------------------------------------
    function M.fire(name, data)
        for _, fn in ipairs(M.events[name] or {}) do
            fn(nil, data)
        end
    end

    -- 单位 ---------------------------------------------------------------
    local unit_meta = { type = 'unit' }
    unit_meta.__index = function(_, k)
        local v = unit_meta[k]
        if v == nil and k ~= 'dest' and k ~= 'removed' and k ~= 'dead' and k ~= 'hit' and k ~= 'hit_type' and k ~= 'hit_text'
            and k ~= 'model' and k ~= 'scale' and k ~= 'vision' and k ~= 'on_death' and k ~= 'moving' and k ~= 'last_anim' then
            error('y3 mock: 单位没有 ' .. tostring(k), 2)
        end
        return v
    end
    function unit_meta:get_id() return self.id end
    function unit_meta:get_key() return self.key end
    function unit_meta:get_owner_player() return self.owner end
    function unit_meta:get_point() return self.pt end
    function unit_meta:set_point(p) assert(p.x) self.pt = p end
    function unit_meta:get_owner_player() return self.owner end
    function unit_meta:get_facing() return self.facing end
    function unit_meta:set_facing(v) self.facing = v end
    function unit_meta:is_exist() return not self.removed end
    function unit_meta:is_alive() return not self.removed and not self.dead end
    function unit_meta:remove() self.removed = true M.units[self.id] = nil end
    function unit_meta:stop() self.dest = nil self.moving = false end
    function unit_meta:attack_move(p) assert(p.x) self.dest = p self.moving = true end
    function unit_meta:attack_target(t) assert(t and t.pt) self.dest = t.pt self.moving = true end
    function unit_meta:move_to_pos(p) assert(p.x) self.dest = p self.moving = true end
    function unit_meta:is_moving() return rawget(self, 'moving') == true end
    function unit_meta:play_animation(name) self.last_anim = name end
    function unit_meta:add_tag() end
    function unit_meta:add_state(name)
        local states = rawget(self, 'states') or {}
        self.states, states[name] = states, (states[name] or 0) + 1
    end
    function unit_meta:remove_state(name) self.states[name] = self.states[name] - 1 assert(self.states[name] >= 0, '状态移除次数多于添加次数') end
    function unit_meta:has_state(name) return ((rawget(self, 'states') or {})[name] or 0) > 0 end
    function unit_meta:replace_model(id)
        assert(id > 0 and not rawget(self, 'model'), '换装前没有先取消上一次替换')
        self.model = id
    end
    function unit_meta:cancel_replace_model(id)
        assert(rawget(self, 'model') == id, '取消了没穿着的模型')
        self.model = nil
    end
    function unit_meta:set_scale(v) self.scale = v end
    function unit_meta:set_day_vision(v) self.vision = v end
    function unit_meta:set_attr(k, v) assert(type(v) == 'number', k) self.attrs[k] = v end
    function unit_meta:get_attr(k) return self.attrs[k] or 0 end
    function unit_meta:add_attr(k, v) self.attrs[k] = (self.attrs[k] or 0) + v end
    function unit_meta:get_hp() return self.hp end
    function unit_meta:set_hp(v) self.hp = v end
    function unit_meta:add_hp(v) self.hp = math.min(self.attrs['最大生命'] or 220, self.hp + v) end
    function unit_meta:damage(d)
        local t = d.target
        assert(t and t.hp and type(d.damage) == 'number' and d.damage == d.damage, '伤害参数错误')
        assert(not self.removed, '已移除的单位不能造成伤害')
        if not t:is_alive() then
            return
        end
        local amount = d.damage
        M.fire('单位-受到伤害前', { unit = t, target_unit = t, source_unit = self, is_normal_hit = d.common_attack, damage_instance = {
            get_damage = function() return amount end,
            set_damage = function(_, v) amount = v end,
        } })
        t.hit, t.hit_type, t.hit_text, t.hits = amount, d.type, d.text_type, t.hits + 1
        t.hp = t.hp - amount
        if t.hp <= 0 then
            M.fire('单位-即将死亡', { unit = t, target_unit = t, source_unit = self, damage = d.damage })
            if t.hp <= 0 and t:is_alive() then
                t.dead = true
                M.fire('单位-死亡', { unit = t, target_unit = t, source_unit = self, damage = d.damage })
                M.units[t.id] = nil
            end
        end
    end
    local next_unit = 0
    function M.create_unit(owner, key, pt, facing)
        assert(key and key > 0 and pt.x, '创建单位参数错误')
        next_unit = next_unit + 1
        local u = setmetatable({
            id = next_unit, owner = owner, key = key, pt = pt, facing = facing or 0,
            attrs = { ['最大生命'] = 220, ['移动速度'] = 300 }, hp = 220, hits = 0, bite_at = 0,
        }, unit_meta)
        M.units[u.id] = u
        return u
    end

    -- 玩家 ---------------------------------------------------------------
    local function make_player(i)
        local p = strict({}, '玩家')
        function p.get_id() return i end
        function p.get_name() return 'P' .. i end
        function p.get_controller() return 1 end
        function p.get_state() return 1 end
        function p.select_unit() end
        function p.display_message(_, msg) assert(type(msg) == 'string') M.messages[#M.messages + 1] = { i, msg, M.clock } end
        rawset(p, 'mouse', M.point(0, 0))
        function p:get_mouse_pos() return self.mouse end
        function p.get_store_item_number() return 0 end
        function p.get_store_item_end_time() return 0 end
        function p.open_platform_shop() end
        return p
    end
    for i = 1, opts.players do
        M.players[i] = make_player(i)
    end
    local ai = make_player(31)

    -- 选取器 -------------------------------------------------------------
    local function selector()
        local s = {}
        function s:in_range(pt, r) self.pt, self.r = pt, r return self end
        function s:is_enemy(player) self.of = player return self end
        function s:sort_type(kind) assert(kind == '由近到远') return self end
        function s:count(n) self.n = n return self end
        function s:pick()
            local list = {}
            for _, u in Mock.sorted(M.units) do
                local d = u.pt:get_distance_with(self.pt)
                if d <= self.r and u:is_alive() and (not self.of or u.owner == ai) then
                    list[#list + 1] = { d, u.id, u }
                end
            end
            table.sort(list, function(a, b) return a[1] < b[1] or (a[1] == b[1] and a[2] < b[2]) end)
            local out = {}
            for i, e in ipairs(list) do
                if not self.n or i <= self.n then
                    out[i] = e[3]
                end
            end
            return out
        end
        return s
    end

    -- 音画 ---------------------------------------------------------------
    local function play(player, id, o)
        assert(player and id > 0, '音效参数错误')
        M.sounds = M.sounds + 1
        local h = { loop = o and o.loop }
        if h.loop then
            M.loops_started = M.loops_started + 1
            M.playing[h] = true
        end
        function h:stop(who) assert(who) M.playing[self] = nil end
        function h:set_volume(who, v) assert(who and v >= 0 and v <= 100) end
        return h
    end

    -- 引擎对灯光单位的口径没有文档，默认按“颜色 0-255、范围用米”模拟，light_units = 'cm' 换另一种
    local fresh = opts.light_units == 'cm' and { light_color_r = 1, light_color_g = 1, light_color_b = 1, light_range = 500, light_intensity = 1 }
        or { light_color_r = 255, light_color_g = 255, light_color_b = 255, light_range = 8, light_intensity = 10 }
    local function new_light(at)
        local light = strict({ at = at, attrs = {} }, '光源')
        for name, value in next, fresh do
            light.attrs[name] = value
        end
        rawset(light, 'get_light_attribute', function(self, name) return assert(self.attrs[name], name) end)
        rawset(light, 'set_point_light_attribute', function(self, name, value)
            assert(not rawget(self, 'gone'), '灯已经灭了')
            assert(type(value) == 'number' and value >= 0 and value == value, '灯光参数错误')
            self.attrs[y3.const.PointLightAttribute[name]] = value
        end)
        rawset(light, 'set_shadow_casting_status', function(_, on) assert(on == false) end)
        rawset(light, 'remove_light', function(self)
            assert(not rawget(self, 'gone'), '重复熄灯')
            rawset(self, 'gone', true)
            M.lights[self] = nil
        end)
        M.lights[light] = true
        M.lights_made = M.lights_made + 1
        return light
    end

    log = { info = function() end, warn = function() end, error = function(msg) error(msg, 0) end }
    y3 = strict({
        util = strict({ sortPairs = Mock.sorted }, 'y3.util'),
        config = { sync = {} },
        const = { KeyboardKey = setmetatable({}, { __index = function(_, k) return k end }),
            MouseKey = setmetatable({}, { __index = function(_, k) return k end }),
            RoleType = { USER = 1 }, RoleStatus = { PLAYING = 1 },
            PointLightAttribute = strict({ ['颜色的R值'] = 'light_color_r', ['颜色的G值'] = 'light_color_g', ['颜色的B值'] = 'light_color_b',
                ['光源范围'] = 'light_range', ['光源强度'] = 'light_intensity' }, 'PointLightAttribute') },
        player_group = strict({ get_all_players = function()
            return { pick = function() return M.players end }
        end }, 'y3.player_group'),
        player = strict({ get_by_id = function(i)
            return i == 31 and ai or M.players[i]
        end }, 'y3.player'),
        camera = strict({ set_camera_follow_unit = function() end }, 'y3.camera'),
        point = strict({ create = M.point }, 'y3.point'),
        unit = strict({ get_by_id = function(id) return M.units[id] end,
            create_unit = function(...) return M.create_unit(...) end }, 'y3.unit'),
        ui = strict({ get_ui = function(player, path)
            if opts.dynamic_ui then
                if path ~= 'Main' then error('missing: ' .. path) end
                M.widgets = M.widgets or {}
                local function widget(parent)
                    local n = { parent = parent, pid = player:get_id(), uid = #M.widgets + 1 }
                    function n:create_child(kind)
                        local child = widget(self)
                        child.kind = kind
                        return child
                    end
                    function n:get_width() return 1920 end
                    function n:get_height() return 1080 end
                    function n:set_ui_size(w,h) self.w,self.h = w,h end
                    function n:set_pos(x,y) self.x,self.y = x,y end
                    function n:set_font_size(size) self.size = size end
                    function n:set_text_color_hex(color) self.color = color end
                    function n:set_image(id) assert(type(id) == 'number' and id > 0, '贴图编号错误') self.image=id end
                    function n:set_image_color_hex(color,alpha)
                        assert(type(color) == 'string' and #color == 6 and type(alpha) == 'number', '颜色参数错误')
                        self.color,self.alpha = color,alpha
                    end
                    function n:set_intercepts_operations(b) self.swallow = b end
                    function n:set_text_alignment(h,v) self.align, self.valign = h, v end
                    function n:set_button_enable(b) assert(type(b) == 'boolean') self.enabled = b end
                    function n:set_text(s) assert(type(s) == 'string') self.text = s end
                    function n:set_visible(b) assert(type(b) == 'boolean') self.visible = b end
                    function n:add_fast_event(_,cb) self.click = cb end
                    M.widgets[#M.widgets + 1] = n
                    return n
                end
                return widget()
            end
            local key = player.get_id() .. ':' .. path
            return {
                set_text = function(_, text)
                    assert(type(text) == 'string')
                    M.ui[key] = text
                end,
                set_visible = function(_, visible)
                    assert(type(visible) == 'boolean')
                    M.ui_visible[key] = visible
                end,
                set_button_enable = function(_, enabled)
                    assert(type(enabled) == 'boolean')
                end,
                add_fast_event = function(_, ev, cb)
                    assert(type(ev) == 'string' and type(cb) == 'function')
                    M.ui_clicks[key] = cb
                end,
            }
        end }, 'y3.ui'),
        sound = strict({ play = play, play_3d = function(player, id, pt, o)
            assert(pt.x)
            return play(player, id, o)
        end }, 'y3.sound'),
        particle = strict({ create = function(o)
            assert(o.type > 0 and o.target and not (o.socket and o.target.type == 'point'))
            M.particles = M.particles + 1
            return { remove = function() end }
        end }, 'y3.particle'),
        light = strict({
            create_point_light_at_point = function(p, height) assert(p.x and height) return new_light(p) end,
            create_point_light_at_unit_socket = function(u, socket, height)
                assert(u.type == 'unit' and type(socket) == 'string' and height)
                return new_light(u)
            end,
        }, 'y3.light'),
        projectile = strict({ create = function(o)
            assert(o.key > 0 and o.target)
            M.projectiles = M.projectiles + 1
            return strict({ remove = function() end, mover_line = function() end, mover_target = function() end }, '投射物')
        end }, 'y3.projectile'),
        ground = strict({
            get_collision = function(p) assert(p.x) return 0 end,
            set_collision = function(p, _, land)
                assert(p.x and type(land) == 'boolean')
                M.collisions = M.collisions + 1
            end,
        }, 'y3.ground'),
        destructible = strict({ create_destructible = function(id, p)
            assert(id > 0 and p.x)
            M.destructibles = M.destructibles + 1
            M.live_destructibles = M.live_destructibles + 1
            return { remove = function(self)
                assert(not self.removed, '重复移除物件')
                self.removed = true
                M.live_destructibles = M.live_destructibles - 1
            end }
        end }, 'y3.destructible'),
        selector = strict({ create = selector }, 'y3.selector'),
        json = MockJson,
        proxy = { raw = function(t) return t end },
        save_data = strict({
            load_table = function(player)
                local id = player:get_id()
                M.saves[id] = M.saves[id] or {}
                return M.saves[id]
            end,
            load_integer = function(player, slot) return M.saves[player:get_id() .. ':' .. slot] or 0 end,
            save_integer = function(player, slot, n) M.saves[player:get_id() .. ':' .. slot] = n end,
            load_table_with_cover_enable = function(player) return M.saves[player.get_id()] end,
            save_table = function(player, _, t) M.saves[player.get_id()] = t end,
        }, 'y3.save_data'),
        game = strict({
            current_game_run_time = function() return M.clock end,
            set_day_night_time = function(h) assert(h >= 0 and h <= 24) M.hour = h end,
            get_current_server_time = function() return { timestamp = 1766500000 } end,
            end_player_game = function() M.finished = true end,
            restart_game = function() M.restarted = true end,
            event = function(_, name, key, fn)
                local id = fn and name .. '#' .. tostring(key) or name
                M.events[id] = M.events[id] or {}
                table.insert(M.events[id], fn or key)
            end,
        }, 'y3.game'),
        ltimer = strict({
            wait = function(sec, fn) return schedule(sec, fn, 1) end,
            loop = function(sec, fn) return schedule(sec, fn, nil) end,
            loop_count = function(sec, n, fn) return schedule(sec, fn, n) end,
        }, 'y3.ltimer'),
    }, 'y3')

    -- 简化的移动与撕咬 -----------------------------------------------------
    local function heroes()
        local list = {}
        for _, u in Mock.sorted(M.units) do
            if M.hero_ids and M.hero_ids[u.id] and u:is_alive() then
                list[#list + 1] = u
            end
        end
        return list
    end
    if opts.physics then
        schedule(0.25, function()
            local prey, biters = heroes(), {}
            for _, u in Mock.sorted(M.units) do
                if u and u:is_alive() then
                    local goal = u.dest
                    if u.owner == ai then
                        local best
                        for _, h in ipairs(prey) do
                            local d = h.pt:get_distance_with(u.pt)
                            if d <= 520 and (not best or d < best) then
                                best, goal = d, h.pt
                                -- 单位有体积，同一时刻最多围上来 6 只
                                biters[h] = (biters[h] or 0) + (d <= 130 and 1 or 0)
                                if d <= 100 and M.clock >= u.bite_at and biters[h] <= 6 and h:is_alive() then
                                    u.bite_at = M.clock + 1.4
                                    u:damage({ target = h, type = '物理', damage = u.attrs['物理攻击'] or 5, common_attack = true })
                                end
                            end
                        end
                    end
                    if u.owner == ai and u:is_alive() then
                        -- 挡路的工事先拆掉
                        for _, f in Mock.sorted(M.forts and M.forts() or {}) do
                            if f.unit:is_alive() and f.unit.pt:get_distance_with(u.pt) <= 120 and M.clock >= u.bite_at then
                                u.bite_at = M.clock + 1.4
                                u:damage({ target = f.unit, type = '物理', damage = u.attrs['物理攻击'] or 5, common_attack = true })
                                goal = nil
                                break
                            end
                        end
                    end
                    if goal and u:is_alive() then
                        if u.pt:get_distance_with(goal) > 60 then
                            local next_pt = M.nav and M.nav(u.pt, goal) or goal
                            local d = u.pt:get_distance_with(next_pt)
                            local move = math.min(d, (u.attrs['移动速度'] or 0) * 0.25)
                            if d > 1 then
                                u.pt = M.point(u.pt.x + (next_pt.x - u.pt.x) / d * move, u.pt.y + (next_pt.y - u.pt.y) / d * move)
                            end
                        elseif u.dest == goal then
                            u.dest = nil
                        end
                    end
                end
            end
        end, nil)
    end

    function M.key(name, i)
        M.fire('键盘-按下#' .. name, { player = M.players[i or 1] })
    end
    function M.chat(text, i)
        M.fire('玩家-发送消息', { player = M.players[i or 1], str1 = text })
    end
    function M.click_ui(path, i)
        local key = (i or 1) .. ':' .. path
        local cb = M.ui_clicks[key]
        assert(cb, '未绑定 UI 点击事件: ' .. key)
        cb(nil, { player = M.players[i or 1] })
    end
    function M.start()
        M.fire('游戏-初始化', {})
        M.hero_ids = {}
        for _, u in Mock.sorted(M.units) do
            M.hero_ids[u.id] = true
        end
    end
    return M
end

return Mock
