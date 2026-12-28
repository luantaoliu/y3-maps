--[[
    世界法则与纯数据回归：不需要开局
    ================================================================
    由 tools/test_gameplay.py 调用，约定与 gameplay_spec.lua 相同。
    覆盖城市生成、理化反应、出货、软上限和配置完整性。
]]

local World     = require('shared.scripts.world.reaction_world')
local Generator = require('shared.scripts.world.city_generator')
local Prng      = require('shared.scripts.world.prng')
local Laws      = require('configs.world_laws')
local Props     = require('configs.street_props')
local Blocks    = require('configs.city_blocks')
local Roster    = require('configs.maps_roster')

local NAMES = {}
local CASES = setmetatable({}, { __newindex = function(t, k, v)
    NAMES[#NAMES + 1] = k
    rawset(t, k, v)
end })

local function fresh(blocked)
    local cues = {}
    local w = World.new(Laws, {
        blocked = blocked,
        cue = function(name) cues[name] = (cues[name] or 0) + 1 end,
        noise = function() end,
        breach = function() end,
    })
    return w, cues
end

local function body(w, x, y, material, mass, team)
    local z = { hp = 1000, armor = 30, x = x, y = y }
    z.e = w:add({
        team = team or 'zombie', material = material or 'flesh', mass = mass or 1, living = true, radius = 36,
        locate = function()
            if z.hp > 0 then
                return z.x, z.y
            end
        end,
        place = function(a, b) z.x, z.y = a, b end,
        hurt  = function(amount) z.hp = z.hp - amount end,
        strip = function(ratio) z.armor = z.armor * (1 - ratio) end,
    })
    function z.lost()
        return 1000 - z.hp
    end
    return z
end

local function prop(w, id, x, y)
    local c = Props.get(id)
    return w:add({
        team = 'prop', material = c.material, radius = c.radius, integrity = c.integrity, solid = c.solid, anchored = true,
        payload = c.payload, emitter = c.emitter, x = x, y = y,
    })
end

local function run(w, seconds)
    for _ = 1, math.floor(seconds / 0.2 + 0.5) do
        w:tick(0.2)
    end
end

local function media(w)
    local set = {}
    for _, p in ipairs(w.patches) do
        set[p.medium] = true
    end
    return set
end

-- ============================================================================
-- 理化反应：每条只搭场景，不提具体道具配对
-- ============================================================================

CASES['积水把漏电传给水里的人'] = function()
    local w = fresh()
    prop(w, 'transformer', 0, 0)
    w:spill('water', 250, 0, 250)
    local wet, dry = body(w, 450, 0), body(w, 900, 0)
    run(w, 4)
    assert(wet.lost() > 60 and dry.lost() == 0)
end

CASES['遮挡视线的介质由标签决定'] = function()
    local w = fresh()
    w:spill('gas_cloud', 0, 0, 200)
    w:spill('water', 900, 0, 200)
    assert(w:medium_tag_at(0, 0, 'opaque') and not w:medium_tag_at(900, 0, 'opaque') and not w:medium_tag_at(400, 0, 'opaque'))
end

CASES['开局就有的积水不出声'] = function()
    local w = World.new(Laws, { cue = function(_, _, _, opts) assert(opts.quiet) end })
    w:spill('water', 0, 0, 200, { ttl = 5000, quiet = true })
    run(w, 100)
    assert(media(w).water)
end

CASES['燃油遇火蔓延成火场'] = function()
    local w = fresh()
    w:spill('oil', 0, 0, 250)
    local z = body(w, 100, 0)
    w:stimulate('thermal', 200, 0, 30, 20, {})
    run(w, 2)
    assert(z.lost() > 40 and media(w).fire and not media(w).oil)
end

CASES['水能灭火也能冲淡强酸'] = function()
    for _, medium in ipairs({ 'fire', 'acid' }) do
        local w = fresh()
        w:spill(medium, 0, 0, 250)
        w:spill('water', 50, 0, 300)
        run(w, 3)
        assert(not media(w)[medium], medium .. ' 没有被水处理掉')
    end
end

CASES['低温脆化后重击碎甲'] = function()
    local w, cues = fresh()
    local armored, flesh = body(w, 60, 0, 'armor', 2.4), body(w, 60, 120)
    w:burst('cryo_break', 0, 0, {})
    run(w, 0.4)
    assert(w:has_status(armored.e, 'brittle') and not w:has_status(flesh.e, 'brittle'))
    assert(w:has_status(flesh.e, 'chilled'))
    w:touch(armored.e, 'kinetic', 40, { angle = 0 })
    assert(armored.armor == 30, '轻武器不该碎甲')
    w:touch(armored.e, 'kinetic', 86, { angle = 0 })
    assert(armored.armor == 0 and cues.armor_shatter, '重击没有碎甲')
end

CASES['可燃气遇火星云爆'] = function()
    local w = fresh()
    w:spill('gas_cloud', 0, 0, 340)
    local z = body(w, 200, 0)
    run(w, 1)
    assert(z.lost() == 0, '气体本身不该伤人')
    w:stimulate('thermal', 300, 0, 20, 4, { harmless = true })
    run(w, 0.6)
    assert(z.lost() > 200, '没有云爆')
end

CASES['撞墙造成伤害和眩晕'] = function()
    local w = fresh(function(x) return x > 300 end)
    local z = body(w, 200, 0)
    w:shove(z.e, 0, 300)
    assert(z.x <= 300 and z.lost() > 40 and w:has_status(z.e, 'stunned'))
    -- 同样的推力撞在队员身上只算一小部分
    local mate = body(w, 200, 400, 'flesh', 1, 'squad')
    w:shove(mate.e, 0, 300)
    assert(mate.lost() > 0 and mate.lost() < z.lost() * 0.4)
end

CASES['油桶轻打漏油重打爆炸并连锁'] = function()
    local w, cues = fresh()
    local drum = prop(w, 'fuel_drum', 0, 0)
    for _ = 1, 10 do
        w:touch(drum, 'kinetic', Laws.calibers.pistol_smg.impact, {})
    end
    run(w, 0.4)
    assert(drum.gone and media(w).oil and not cues.explosion_fuel)

    local w2, cues2 = fresh()
    for i = 0, 2 do
        prop(w2, 'fuel_drum', i * 260, 0)
    end
    w2:burst('frag', -150, 0, {})
    run(w2, 2)
    assert(cues2.explosion_fuel == 3, '三个油桶没有连爆')
end

CASES['水冻成冰再被火融化'] = function()
    local w = fresh()
    w:spill('water', 0, 0, 250)
    w:burst('cryo_break', 0, 0, {})
    run(w, 0.4)
    assert(media(w).ice_sheet)
    w:stimulate('thermal', 0, 0, 200, 20, {})
    run(w, 0.2)
    assert(media(w).water and not media(w).ice_sheet)
end

CASES['掩体削弱爆炸'] = function()
    local open, walled = fresh(), fresh(function(x) return x > 40 and x < 180 end)
    local a, b = body(open, 220, 0), body(walled, 220, 0)
    open:burst('frag', 0, 0, {})
    walled:burst('frag', 0, 0, {})
    assert(b.lost() < a.lost() * 0.4, string.format('有墙 %.0f，无墙 %.0f', b.lost(), a.lost()))
end

CASES['连锁规模有上限'] = function()
    local w = fresh()
    for i = 0, 7 do
        for j = 0, 7 do
            prop(w, 'fuel_drum', i * 200, j * 200)
        end
    end
    w:burst('frag', 0, 0, {})
    for _ = 1, 100 do
        w:tick(0.2)
        assert(#w.patches <= Laws.tuning.max_patches, '介质片数量失控')
    end
end

-- ============================================================================
-- 城市生成
-- ============================================================================

-- 几个用例查的是同一批城市，生成一次反复用
local cities = {}
local function each_seed(count, fn)
    for i = 1, count do
        local seed = 100000 + (i * 7919) % 900000
        cities[i] = cities[i] or Generator.generate(Blocks, seed)
        fn(seed, cities[i])
    end
end

CASES['同种子同城市不同种子不同城市'] = function()
    local seen, distinct = {}, 0
    each_seed(60, function(seed, layout)
        local fp = Generator.fingerprint(layout)
        assert(fp == Generator.fingerprint(Generator.generate(Blocks, seed)))
        if not seen[fp] then
            seen[fp] = true
            distinct = distinct + 1
        end
    end)
    assert(distinct == 60)
end

-- 这些种子第一次裁到的窗口盖不出城，必须能换一条随机流重来，而不是让整局开不了
CASES['盖不出城的种子会自动重来'] = function()
    local Roster = require('configs.maps_roster')
    for _, t in ipairs({ { 1, 273100 }, { 1, 959153 }, { 2, 520056 }, { 2, 538520 }, { 2, 595066 }, { 2, 799901 },
        { 2, 426005 }, { 2, 574871 }, { 2, 959153 }, { 3, 337724 } }) do
        local styles = Roster.get(t[1]).skeletons
        local layout = Generator.generate(Blocks, t[2], styles)
        assert(layout.seed == t[2], '重来之后种子号变了')
        assert(Generator.fingerprint(layout) == Generator.fingerprint(Generator.generate(Blocks, t[2], styles)), '同一个种子两次不一样')
        local spawn = layout.landmarks.squad_spawn
        local reached = Generator.flood(layout, spawn.x, spawn.y)
        for key, lm in next, layout.landmarks do
            local _, index = Generator.cell_at(layout, lm.x, lm.y)
            assert(reached[index], string.format('图 %d 种子 %d 的 %s 走不到', t[1], t[2], key))
        end
    end
    -- 真正的程序错误不能被当成“盖不出城”吞掉
    local ok, why = pcall(Generator.generate, {}, 1)
    assert(not ok and not tostring(why):find('盖不出城', 1, true), tostring(why))
end

CASES['地标箱子刷新位全部可达'] = function()
    each_seed(80, function(seed, layout)
        local spawn = layout.landmarks.squad_spawn
        local reached = Generator.flood(layout, spawn.x, spawn.y)
        local function check(list, what)
            for k, a in next, list do
                local _, index = Generator.cell_at(layout, a.x, a.y)
                assert(a.hidden or reached[index], string.format('种子 %d 的%s %s 走不到', seed, what, tostring(k)))
            end
        end
        check(layout.landmarks, '地标')
        check(layout.crates, '箱子')
        check(layout.spawns, '刷新位')
    end)
end

CASES['每座城市的箱子锚点够用'] = function()
    each_seed(40, function(seed, layout)
        for _, map_cfg in ipairs(Roster.LIST) do
            local count = {}
            for _, a in ipairs(layout.crates) do
                local zone = map_cfg.risk[a.district]
                count[zone] = (count[zone] or 0) + (a.hidden and 0 or 1)
            end
            for _, zone in ipairs(map_cfg.zones_enabled) do
                assert((count[zone] or 0) >= 14, string.format('种子 %d 图%d 的 %s 区只有 %d 个锚点', seed, map_cfg.id, zone, count[zone] or 0))
            end
        end
    end)
end

CASES['撤离点周边一定有可引爆的物件'] = function()
    local rules = Props.rules
    each_seed(40, function(seed, layout)
        for _, map_cfg in ipairs(Roster.LIST) do
            local spots = {}
            for i, id in ipairs(map_cfg.extraction_ids) do
                spots[i] = layout.landmarks[require('configs.map_zones').EXTRACTION_POINTS[id].point_key]
            end
            local reactive = {}
            for _, entry in ipairs(map_cfg.props.pool) do
                reactive[#reactive + 1] = Props.get(entry[1]).payload and entry or nil
            end
            local list = Generator.place_props(layout, Prng.new(seed):fork('props'), map_cfg.props.pool, {
                count = map_cfg.props.count, partner_radius = rules.partner_radius, partners = rules.partners,
                hotspots = spots, hotspot_pool = reactive, hotspot_count = rules.hotspot_count, hotspot_radius = rules.hotspot_radius,
            })
            assert(#list <= map_cfg.props.count + 4, '物件总数失控：' .. #list)
            for i, spot in ipairs(spots) do
                local n = 0
                for _, p in ipairs(list) do
                    if Props.get(p.id).payload and (p.x - spot.x) ^ 2 + (p.y - spot.y) ^ 2 <= (rules.hotspot_radius + rules.partner_radius) ^ 2 then
                        n = n + 1
                    end
                end
                assert(n >= rules.hotspot_count - 1, string.format('种子 %d 图%d 第 %d 个撤离点周边只有 %d 个可引爆物件', seed, map_cfg.id, i, n))
            end
        end
    end)
end

CASES['每张街道骨架都能用且只含约定字符'] = function()
    local known = {}
    for _, skel in ipairs(Blocks.skeletons) do
        known[skel.id] = true
        assert(#skel.rows == skel.size and skel.size >= Blocks.width, skel.id .. ' 尺寸不对')
        for _, row in ipairs(skel.rows) do
            assert(#row == skel.size and not row:find('[^.123]'), skel.id .. ' 有不认识的字符')
        end
        local layout = Generator.generate(Blocks, 4242, { skel.id })
        assert(layout.skeleton == skel.id)
    end
    for _, map_cfg in ipairs(Roster.LIST) do
        assert(#map_cfg.skeletons >= 3, map_cfg.name .. ' 可用的街道骨架太少')
        for _, id in ipairs(map_cfg.skeletons) do
            assert(known[id], '没有这张骨架：' .. id)
        end
    end
end

CASES['城市有小巷有穿堂楼且视线不会一眼看穿'] = function()
    local sight_sum, count = 0, 0
    each_seed(60, function(seed, layout)
        local w, lane, indoor, best = layout.width, 0, 0, 0
        for i = 1, w * w do
            if not Generator.is_solid(layout, i) then
                lane = lane + (layout.surface[i] == 1 and 1 or 0)
                indoor = indoor + (layout.surface[i] == 5 and 1 or 0)
            end
        end
        assert(lane >= 180, string.format('种子 %d 只有 %d 格小巷', seed, lane))
        assert(indoor >= 220, string.format('种子 %d 只有 %d 格室内', seed, indoor))
        for a = 0, w - 1 do
            local h, v = 0, 0
            for b = 0, w - 1 do
                h = Generator.is_solid(layout, a * w + b + 1) and 0 or h + 1
                v = Generator.is_solid(layout, b * w + a + 1) and 0 or v + 1
                best = math.max(best, h, v)
            end
        end
        assert(best <= 52, string.format('种子 %d 有一条 %d 格的直视线', seed, best))
        sight_sum, count = sight_sum + best, count + 1
    end)
    assert(sight_sum / count <= 32, '直视线平均过长：' .. sight_sum / count)
end

CASES['安全屋前后两道门都通到街上'] = function()
    each_seed(60, function(seed, layout)
        assert(#layout.safehouses == 4, '应有一处避难所和三间安全屋')
        local spawn = layout.landmarks.squad_spawn
        local steps = Generator.distances(layout, spawn.x, spawn.y)
        for _, house in ipairs(layout.safehouses) do
            assert(#house.doors == 2 and #house.floor >= 5, house.key)
            local saved = {}
            for i, cell in ipairs(house.doors) do
                assert(steps[cell], string.format('种子 %d 的 %s 有一道门走不到', seed, house.key))
                saved[i], layout.cells[cell] = layout.cells[cell], Generator.SEALED
            end
            -- 关上两道门就是封闭的一间，且不影响外面任何地方
            local inside = Generator.flood(layout, house.x, house.y)
            local n = 0
            for _ in next, inside do n = n + 1 end
            assert(n == #house.floor, string.format('种子 %d 的 %s 关了门还漏风', seed, house.key))
            for i, cell in ipairs(house.doors) do
                layout.cells[cell] = saved[i]
            end
        end
    end)
end

CASES['路障一定绕得过去且警报捷径确实省路'] = function()
    local gates, barricades = 0, 0
    each_seed(60, function(seed, layout)
        for _, b in ipairs(layout.barricades) do
            assert(b.detour >= Blocks.detour_min and b.detour <= Blocks.detour_max)
            barricades = barricades + 1
        end
        for _, g in ipairs(layout.gates) do
            gates = gates + 1
            local step = g.vertical and 1 or layout.width
            local mid = g.cells[(#g.cells + 1) // 2]
            local x = layout.origin + (mid - step - 1) % layout.width * layout.cell + 70
            local y = layout.origin + (mid - step - 1) // layout.width * layout.cell + 70
            local before = Generator.distances(layout, x, y)[mid + step]
            assert(before and before >= 10, string.format('种子 %d 的捷径两侧只差 %s 格', seed, tostring(before)))
            for _, c in ipairs(g.cells) do
                assert(layout.cells[c] == Generator.SEALED and layout.skins[c] == 'gate')
            end
        end
    end)
    assert(gates >= 60 * 2.5 and barricades >= 60 * 3, gates .. ' / ' .. barricades)
end

CASES['墙段合并后不丢格子也不碰看不见的'] = function()
    each_seed(10, function(_, layout)
        local covered = {}
        for _, run in ipairs(Generator.wall_runs(layout)) do
            for k = 0, run.cells - 1 do
                local shift = (k * 2 - run.cells + 1) * layout.cell / 2
                local kind, index = Generator.cell_at(layout, run.x + (run.vertical and 0 or shift), run.y + (run.vertical and shift or 0))
                assert(kind == run.kind and not covered[index] and layout.skins[index] == run.skin)
                covered[index] = true
            end
        end
        local w = layout.width
        for i = 1, w * w do
            local x, y, seen = (i - 1) % w, (i - 1) // w, false
            for dy = -1, 1 do
                for dx = -1, 1 do
                    if x + dx >= 0 and x + dx < w and y + dy >= 0 and y + dy < w then
                        seen = seen or not Generator.is_solid(layout, i + dy * w + dx)
                    end
                end
            end
            assert(not (Generator.is_solid(layout, i) and seen) or covered[i], '走得到的墙没有实体')
        end
    end)
end

CASES['物件成组出现且不堵路'] = function()
    local grouped, total = 0, 0
    each_seed(30, function(seed, layout)
        for _, map_cfg in ipairs(Roster.LIST) do
            local list = Generator.place_props(layout, Prng.new(seed):fork('props'), map_cfg.props.pool, {
                count = map_cfg.props.count, partner_radius = Props.rules.partner_radius, partners = Props.rules.partners,
            })
            assert(#list >= map_cfg.props.count * 0.8)
            for _, a in ipairs(list) do
                assert(Generator.cell_at(layout, a.x, a.y) == Generator.OPEN)
                total = total + 1
                for _, b in ipairs(list) do
                    if a ~= b and (a.x - b.x) ^ 2 + (a.y - b.y) ^ 2 <= Props.rules.partner_radius ^ 2 then
                        grouped = grouped + 1
                        break
                    end
                end
            end
        end
    end)
    assert(grouped / total > 0.8, string.format('落单的物件太多：只有 %.2f 成组', grouped / total))
end

-- ============================================================================
-- 出货
-- ============================================================================

local Roller = require('scripts.core.loot_roller')

local function context(map_id, over)
    local cfg = Roster.get(map_id)
    local ctx = { map_cfg = cfg, luck = 1, red_mult = cfg.difficulty.red_mult, value_mult = 1, ammo_mult = 1,
        calibers = { rifle_556 = true }, pity = 0 }
    for k, v in next, over or {} do
        ctx[k] = v
    end
    return ctx
end

CASES['箱子内容只由种子决定'] = function()
    local function dump(seed)
        local drops = Roller.roll(Prng.new(seed), 'red', 'precinct', context(1))
        local out = {}
        for i, d in ipairs(drops) do
            out[i] = d.kind .. ':' .. d.id .. ':' .. tostring(d.amount or d.value)
        end
        return table.concat(out, '|')
    end
    local differ = 0
    for seed = 1, 50 do
        assert(dump(seed) == dump(seed))
        differ = differ + (dump(seed) ~= dump(seed + 1000) and 1 or 0)
    end
    assert(differ > 45)
end

CASES['隐性保底与口径偏置'] = function()
    local function rate(over)
        local rng, high, main = Prng.new(99), 0, 0
        for _ = 1, 4000 do
            local drops, got = Roller.roll(rng, 'yellow', 'housing', context(1, over))
            high = high + (got and 1 or 0)
            main = main + (drops[1].id == 'rifle_556' and 1 or 0)
        end
        return high / 4000, main / 4000
    end
    local base, biased = rate({})
    local pity = rate({ pity = 10 })
    local _, plain = rate({ calibers = {} })
    assert(pity > base * 1.5, '连续落空没有提高出货率')
    assert(biased > plain * 1.2, '弹药没有向在用口径倾斜')
end

CASES['出货不违反城市禁用表'] = function()
    for map_id = 1, 3 do
        local cfg = Roster.get(map_id)
        local rng = Prng.new(map_id)
        for _ = 1, 3000 do
            for _, theme in ipairs({ 'housing', 'precinct', 'lab' }) do
                for _, d in ipairs(Roller.roll(rng, cfg.zones_enabled[#cfg.zones_enabled], theme, context(map_id))) do
                    if d.kind == 'weapon' then
                        assert(Roster.is_weapon_allowed(cfg, require('configs.weapons').get(d.id)), d.id)
                    elseif d.kind == 'armor' then
                        assert(Roster.is_armor_allowed(cfg, d.id), d.id)
                    elseif d.kind == 'throwable' then
                        assert(Roster.is_throwable_allowed(cfg, d.id), d.id)
                    end
                end
            end
        end
    end
end

-- ============================================================================
-- 手感模块
-- ============================================================================

CASES['舒适模块受软上限约束'] = function()
    local Tuning = require('scripts.core.tuning')
    local Modules = require('configs.comfort_modules')
    local all = {}
    for _, id in ipairs(Modules.ORDER) do
        all[id] = true
        for stat in next, Modules.LIST[id].effects do
            assert(not stat:find('damage') and not stat:find('dmg'), id .. ' 直接加了伤害')
        end
    end
    local pdata, bare = { boosters = all }, { boosters = {} }
    for stat, cap in next, Modules.CAPS do
        for _, other in ipairs({ 0.2, 0.5, 1, 2, 6 }) do
            local v = Tuning.final(pdata, stat, other)
            if cap.limit < cap.knee then
                assert(v >= cap.limit, stat .. ' 突破下限')
            else
                assert(v <= cap.limit, stat .. ' 突破上限')
            end
        end
        assert(Tuning.final(bare, stat) == 1, stat .. ' 没有模块时应为 1')
    end
    -- 越叠越少，但不会倒退
    assert(Tuning.final(pdata, 'reload', 0.8) <= Tuning.final(pdata, 'reload', 0.9))
end

local name = ...
if not name then
    return table.concat(NAMES, '\n')
end
CASES[name]()
return 'ok'
