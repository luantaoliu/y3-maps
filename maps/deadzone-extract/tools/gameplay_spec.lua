--[[
    局内玩法回归：每条用例在独立虚拟机里开一局真实对局
    ================================================================
    由 tools/test_gameplay.py 调用。不带参数时返回用例名清单，带名字时执行该用例。
    用例只通过按键、指令、走位和时间推进来驱动，断言写在玩家看得到的结果上。
]]

local Mock = require('tools.y3_mock')

local NAMES = {}
local CASES = setmetatable({}, { __newindex = function(t, k, v)
    NAMES[#NAMES + 1] = k
    rawset(t, k, v)
end })

-- ============================================================================
-- 开局工具
-- ============================================================================

---@param opts table { players, map, mode, seed, saves, assets = 'zero'|'bound', chat, camp }
---@return table M, table State
local function raid(opts)
    opts = opts or {}
    math.randomseed(opts.rng or 7)
    local bindings = Mock.bind_assets(opts.assets)
    if opts.bind then
        opts.bind(bindings)
    end
    local M = Mock.install({ players = opts.players or 1, saves = opts.saves, dynamic_ui = opts.dynamic_ui })
    M.packs = bindings
    require('scripts.main')
    local State = require('scripts.core.state')
    M.start()
    for _, p in Mock.sorted(State.players) do
        p.profile.map_extracts = { ['1'] = 9, ['2'] = 9, ['3'] = 9 }
        p.profile.first_clears = { ['1'] = true, ['2'] = true, ['3'] = true }
        p.profile.cash = 100000
    end
    M.chat('-map ' .. (opts.map or 1))
    M.chat('-mode ' .. (opts.mode or 'standard'))
    M.chat('-seed ' .. (opts.seed or 582914))
    if opts.camp then
        opts.camp(M, State)
    end
    for pid = 1, (opts.players or 1) do M.chat('-ready', pid) end
    M.advance(0.01)
    assert(State.started, '没有按时出发')
    return M, State
end

local function goto_landmark(State, key)
    local point = require('scripts.core.city').landmark_point(key)
    for _, p in ipairs(State.get_active_players()) do
        p.hero:set_point(point)
    end
    return point
end

local function said(M, text, pid)
    for _, m in ipairs(M.messages) do
        if (not pid or m[1] == pid) and m[2]:find(text, 1, true) then
            return true
        end
    end
    return false
end

local function near(a, b, eps)
    return math.abs(a - b) <= (eps or 1e-6)
end

---在指定位置放一只不会动的感染者
local function dummy(M, State, kind, x, y, hp)
    local Zombies = require('configs.zombies')
    local ZombieAI = require('scripts.core.zombie_ai')
    local u = M.create_unit(State.get_zombie_ai_player(), 99, M.point(x, y), 0)
    local z = ZombieAI.register(u, Zombies.LIST[kind], { hp = hp or 100000, damage = 0, speed = 0, armor = Zombies.LIST[kind].armor })
    u.attrs['最大生命'] = hp or 100000
    u.hp = hp or 100000
    return z, u
end

local function clear_zombies(State)
    for id, z in Mock.sorted(State.zombies) do
        State.world:remove(z.entity)
        z.unit:remove()
        State.zombies[id] = nil
    end
end

-- ============================================================================
-- 撤离：四个撤离点、三座城市
-- ============================================================================

---从真实 X 键进入，推进布防、守点、登机和结算
local function extraction_flow(map, exit_id, rogue)
    local M, State = raid({ map = map, players = 2, dynamic_ui=rogue, assets=rogue and 'bound',
        camp=rogue and function(m) m.chat('-rogue') end })
    local cash, stash = State.players[1].profile.cash, #State.players[1].profile.stash_items
    local Zones = require('configs.map_zones').EXTRACTION_POINTS
    local ecfg = Zones[exit_id]
    local p = State.players[1]
    if State.power_switches_req > 0 then
        goto_landmark(State, ecfg.point_key)
        M.key('X')
        assert(not State.extraction.active, '没合闸就能呼救')
        for _, s in ipairs(require('scripts.core.map_mechanics').pending_switches()) do
            p.hero:set_point(s.point)
            M.key('F')
            M.advance(12)
        end
        assert(State.power_switches_on >= State.power_switches_req, '配电箱没有合上')
    end
    if not rogue and State.current_map_cfg.rules.require_power_key then
        goto_landmark(State, ecfg.point_key)
        M.key('X')
        assert(not State.extraction.active, '没拿到密钥就能呼救')
        for _, z in Mock.sorted(State.zombies) do
            if z.cfg.is_boss then
                p.hero:damage({ target = z.unit, damage = 1e6 })
            end
        end
        assert(State.power_unlocked, '守门暴君死后没有掉密钥')
    end
    -- 这条用例只查流程，不查生存
    for _, a in Mock.sorted(State.players) do
        a.hero.attrs['最大生命'], a.hero.hp = 1e9, 1e9
    end
    local center = goto_landmark(State, ecfg.point_key)
    M.key('X')
    local ext = State.extraction
    if rogue then
        assert(not ext.active and p.busy_action == 'call_extract', '呼救应先进入读条防误触')
        M.advance(2.6)
    end
    assert(ext.active and ext.point_cfg.id == exit_id and ext.stage == 'prep', '呼救没有进入布防阶段')
    if rogue then
        assert(State.elapsed_sec < 4 and ext.stage_left_sec == 30)
        assert(ext.duration == 180)
        assert(ext.point_cfg.final_wave.counts.tyrant >= 1)
    end
    M.advance(ext.stage_left_sec + 0.5)
    assert(ext.stage == 'hold', '布防结束后没有进入守点')

    -- 离开阵地暂停，回来继续
    local far = require('scripts.core.city').landmark_point(exit_id == 4 and 'squad_spawn' or 'extract_helipad')
    for _, a in ipairs(State.get_active_players()) do
        a.hero:set_point(far)
    end
    M.advance(1)
    local frozen = ext.stage_left_sec
    M.advance(5)
    assert(ext.paused and ext.stage_left_sec == frozen, '无人防守时倒计时没有暂停')
    goto_landmark(State, ecfg.point_key)

    -- 三号图禁止单人先走
    M.advance(frozen - 1)
    if State.current_map_cfg.rules.disable_early_solo then
        State.players[2].hero:set_point(far)
        M.advance(4)
        assert(ext.stage == 'boarding' and not p.extracted, '队友没到齐就让人登机了 ' .. ext.stage .. tostring(p.extracted) .. tostring(p.alive))
        State.players[2].hero:set_point(center)
    end
    M.advance(4)
    for i = 1, #ecfg.waves do
        assert(ext.spawned_waves[i], '第 ' .. i .. ' 波没有出现')
    end
    assert(State.ended and p.extracted and p.settled, '登机后没有结算')
    if rogue then
        local d=p.result.by_rarity
        local expected=(200+d.epic*30+d.legendary*60+d.red*120)*({1,1.35,1.8})[map]
        assert(p.result.rogue and p.result.saved and p.result.points==math.floor(expected+0.5))
        assert(p.profile.cash == cash and #p.profile.stash_items == stash)
        assert(p.profile.roguelike.maps[tostring(map)].clears == 1)
        assert(require('scripts.core.defense').mult(ext)==1)
        assert(require('scripts.ui.raid_ui').view(1).gains[1])
        return
    end
    assert(p.profile.raids_won == 1 and p.profile.raids_played == 1)
    assert(said(M, 'SEED: 582914'), '战报没有写种子')
end

for _, e in ipairs({ { 1, 1 }, { 1, 2 }, { 1, 3 }, { 1, 4 }, { 2, 2 }, { 2, 3 }, { 3, 4 } }) do
    CASES[string.format('撤离全流程_图%d_%d号点', e[1], e[2])] = function()
        extraction_flow(e[1], e[2])
    end
end

for _, e in ipairs({{1,1},{2,2},{2,3},{3,4}}) do
    CASES[string.format('肉鸽 · 图%d开局撤离与守潮%d', e[1], e[2])] = function()
        extraction_flow(e[1], e[2], true)
    end
end

---营地界面：第 pid 名玩家的界面状态、按下某个按钮
local function lobby(pid)
    return require('scripts.ui.lobby_ui').screen(pid)
end

local function press(pid, key)
    local node = assert(lobby(pid).view.nodes[key], '没有按钮 ' .. key)
    if node.visible ~= false and node.enabled ~= false then
        node.click()
    end
end

---只到营地，不出发
local function camp(options)
    options = options or {}
    options.players = options.players or 1
    options.dynamic_ui = true
    math.randomseed(1)
    local M = Mock.install(options)
    require('scripts.main')
    M.start()
    local State = require('scripts.core.state')
    return M, State, State.players[1]
end

CASES['撤离波次逐点递进'] = function()
    local _, State = raid()
    local Zones = require('configs.map_zones').EXTRACTION_POINTS
    local Extraction = require('scripts.core.extraction_system')
    local Roster = require('configs.maps_roster')
    local function total(id)
        local n = 0
        for i in ipairs(Zones[id].waves) do
            for _, c in Mock.sorted(Extraction.wave_counts(Zones[id], i)) do
                n = n + c
            end
        end
        return n
    end
    assert(total(1) < total(2) and total(2) < total(3) and total(3) < total(4), '撤离点难度没有递进')
    -- 同一撤离点在后面的城市只会更难
    local on_first = total(4)
    State.current_map_cfg = Roster.get(3)
    assert(total(4) > on_first, '三号图没有追加专属怪')
end

CASES['撤离点机关'] = function()
    local M, State = raid({ players = 2 })
    local Zones = require('configs.map_zones').EXTRACTION_POINTS
    local Defense = require('scripts.core.defense')
    local p = State.players[1]
    p.hold_fire, State.players[2].hold_fire = true, true
    clear_zombies(State)
    local ext = State.extraction
    local center = goto_landmark(State, 'extract_overpass')
    local _, boss = dummy(M, State, 'walker', center.x + 750, center.y)
    local function open_site(id)
        ext.active, ext.stage, ext.point_cfg, ext.center_point = true, 'hold', Zones[id], center
        ext.spawned_waves = {}
        Defense.prepare(ext)
        ext.stage_left_sec = 100
        M.key('E')
        assert(ext.used, id .. ' 号点机关没有启动')
    end

    open_site(1)
    Defense.wave(ext, { walker = 10, tyrant = 1 })
    assert(not ext.device, '闸门拦截后应当损毁')
    M.advance(1)
    local bosses, walkers = 0, 0
    for _, z in Mock.sorted(State.zombies) do
        bosses = bosses + (z.cfg.is_boss and 1 or 0)
        walkers = walkers + (z.cfg.id == 'walker' and z.unit ~= boss and 1 or 0)
    end
    local expand = require('scripts.core.zombie_ai').expand_counts
    local expect = #expand(Defense.gate_filter(Zones[1].device, { walker = 10 }))
    assert(bosses > 0 and walkers == expect and expect < #expand({ walker = 10 }), '闸门应当按比例拦下普通敌人并放过首领')

    p.hero.hp = 100
    open_site(2)
    Defense.hold_tick(ext)
    assert(p.hero.hp == 100 + Zones[2].device.heal, '急救站没有治疗')

    local before = boss.hp
    open_site(3)
    M.advance(0.5)
    assert(before - boss.hp > 300, '油罐爆破没有伤到桥面目标')

    ext.point_cfg,ext.used=Zones[4],false
    p.ammo.rifle_556=nil
    M.key('E')
    assert(not ext.used,'缺弹不能消耗固定机枪的使用次数')
    p.ammo.rifle_556 = 100
    boss:set_point(M.point(center.x + 300, center.y))
    boss.hit = nil
    open_site(4)
    Defense.hold_tick(ext)
    assert(boss.hit and boss.hit > 0 and p.ammo.rifle_556 == 97, '重机枪没有开火或没有耗弹')
end

CASES['加守投票与倍率'] = function()
    local M, State = raid({ players = 2 })
    local Defense = require('scripts.core.defense')
    local Zones = require('configs.map_zones').EXTRACTION_POINTS
    local ext = State.extraction
    for _, p in Mock.sorted(State.players) do
        p.hold_fire = true
    end
    ext.active, ext.stage, ext.point_cfg = true, 'hold', Zones[4]
    ext.center_point = goto_landmark(State, 'extract_helipad')
    Defense.prepare(ext)
    local vote_at = require('configs.game_balance').vote_seconds
    local function finish()
        ext.stage_left_sec = 0
        Defense.hold_tick(ext)
    end
    local function open_vote()
        ext.stage_left_sec = vote_at
        Defense.hold_tick(ext)
    end

    open_vote()
    M.key('Y', 1) M.key('N', 2)
    finish()
    assert(ext.extra == 0, '有人反对仍然加守')
    for round = 1, 2 do
        open_vote()
        M.key('Y', 1) M.key('Y', 2)
        finish()
        assert(ext.extra == round and ext.stage_left_sec == 90, '全票后没有进入加守')
        assert(ext.emergency[1] == (round == 1), '临时防爆墙只该在第一轮发放')
        if round == 1 then
            local size = #State.players[1].bag
            M.key('G')
            M.advance(6)
            assert(#State.players[1].bag == size and not ext.emergency[1], '临时墙不应占用背包')
        end
    end
    open_vote()
    assert(not ext.votes, '加守超过了两轮上限')
    assert(near(Defense.mult(ext), 3.2), '两轮加守倍率应为 3.2')

    State.active_mutators = { storm_blackout = true, toxic_boomers = true }
    ext.point_cfg, ext.extra = Zones[1], 0
    assert(near(Defense.mult(ext), 1.45), '词缀倍率叠加不正确')

    -- 城陷前来不及再守一轮时不再发起投票
    State.active_mutators = {}
    Defense.prepare(ext)
    State.elapsed_sec = State.deadline() - 90
    open_vote()
    assert(not ext.votes, '时间不足仍然发起加守')
end

CASES['核心样本只认四号点且只结算一次'] = function()
    local _, State = raid({ players = 2 })
    local Archive = require('scripts.meta.archive_system')
    local cargo = require('configs.expedition').cargo.sample
    local gain = {}
    for i, p in Mock.sorted(State.players) do
        p.exit_id = i == 1 and 4 or 1
        p.bag = { { kind = 'cargo', id = 'sample', value = cargo.value } }
        p.safe_box, p.cash_earned, p.weapons = {}, 0, {}
        local cash = p.profile.cash
        Archive.settle_player(p, true, 2)
        Archive.settle_player(p, true, 2)
        gain[i] = p.profile.cash - cash
    end
    -- 两人还会各自拿到同样的升级奖励，差额就是样本本身
    assert(gain[1] - gain[2] == cargo.value * 2, '样本结算错误：' .. gain[1] .. ' / ' .. gain[2])
end

-- ============================================================================
-- 搜箱、装备、读条
-- ============================================================================

CASES['搜箱规则'] = function()
    local M, State = raid({ players = 2 })
    local Crates = require('scripts.core.airdrop_and_crates')
    clear_zombies(State)
    local p, q = State.players[1], State.players[2]
    local box
    for _, o in ipairs(Crates.list()) do
        if o.kind == 'crate' and not o.hidden and o.zone_id == 'green' then
            box = o
        end
    end
    local far = M.point(-9000, -9000)
    p.hero:set_point(far)
    M.key('F')
    assert(not box.searcher, '隔着整张图也能搜箱')

    p.hero:set_point(box.point)
    local limit = p.bag_limit
    p.bag_limit = #p.bag
    M.key('F')
    assert(not box.searcher and not box.gone, '满包仍能开箱')
    p.bag_limit = limit

    M.key('F')
    assert(box.searcher == p, '箱子没有开始搜索')
    q.hero:set_point(box.point)
    M.key('F', 2)
    assert(box.searcher == p and q.channel == nil, '两个人搜了同一个箱子')
    p.hero:set_point(far)
    M.advance(0.3)
    assert(not box.searcher and not box.gone, '走开后箱子应当保留')

    q.hero:set_point(far)
    p.hero:set_point(box.point)
    M.key('F')
    M.advance(6)
    assert(box.gone and not p.channel, '搜索没有完成')
    assert(p.salvage[1] + p.salvage[2] + p.salvage[3] == 1, '没有获得营地材料')
end

CASES['据点与通讯支点'] = function()
    local M, State = raid()
    local p = State.players[1]
    clear_zombies(State)
    p.hold_fire = true
    p.bag_limit = 50
    local hub = require('configs.air_support').hub
    local before = State.air_strikes
    goto_landmark(State, hub.landmark)
    M.key('F')
    M.advance(1)
    p.hero:set_point(M.point(-9000, -9000))
    M.advance(1)
    assert(State.air_strikes == before, '中途离开也拿到了空袭')
    goto_landmark(State, hub.landmark)
    M.advance(hub.seconds)
    M.key('F')
    M.advance(hub.seconds + 0.5)
    assert(State.air_strikes == before + hub.grant, '接入通讯支点没有给空袭次数')

    clear_zombies(State)
    p.hero:set_point(require('scripts.core.city').landmark_point('squad_spawn'))
    local x, y = p.hero.pt.x + 700, p.hero.pt.y
    local _, u = dummy(M, State, 'walker', x, y)
    p.player.mouse = M.point(x, y)
    M.key('J')
    M.advance(8)
    assert(State.air_strikes == before + hub.grant - 1 and u.hits > 0, '机炮扫射没有命中')
end

CASES['枪械切换与保留弹匣'] = function()
    local M, State = raid()
    local p = State.players[1]
    clear_zombies(State)
    local Weapon = require('scripts.core.weapon_system')
    local Inventory = require('scripts.core.inventory_system')
    Weapon.equip(p, 'akm', 2, true)
    p.weapons[2].mag = 4
    p.bag = {}
    Inventory.add_item(p, { kind = 'weapon', id = 'm4a1', value = 4000 })
    M.chat('-equip 1')
    assert(p.weapons[2].weapon_id == 'm4a1')
    M.chat('-equip 1')
    assert(p.weapons[2].weapon_id == 'akm' and p.weapons[2].mag == 4, '换回旧枪后弹匣不对')

    Inventory.add_item(p, { kind = 'attachment', id = 'holo_sight', value = 1900 })
    M.chat('-attach ' .. #p.bag)
    assert(p.weapons[p.active_slot].attachments.optic == 'holo_sight')
    Inventory.add_item(p, { kind = 'attachment', id = 'thermal_scope', value = 6200 })
    M.chat('-attach ' .. #p.bag)
    assert(p.weapons[p.active_slot].attachments.optic == 'thermal_scope', '新配件没有替换旧配件')
end

CASES['高射速枪的真实伤害与射速'] = function()
    local M, State = raid()
    local p = State.players[1]
    clear_zombies(State)
    local Weapon = require('scripts.core.weapon_system')
    local spawn = goto_landmark(State, 'squad_spawn')
    assert(Weapon.equip(p, 'kriss_vector', p.active_slot, true))
    p.weapons[p.active_slot].mag = 33
    p.next_fire_time = M.clock
    local _, u = dummy(M, State, 'walker', spawn.x + 200, spawn.y)
    M.advance(1)
    assert(u.hits >= 18, 'Vector 一秒只打出 ' .. u.hits .. ' 发')
    assert(u.hit_type == '真实' and u.hit_text ~= nil, '枪伤应走真实伤害并带原生飘字')
end

CASES['弹尽时有备用手枪兜底'] = function()
    local M, State = raid()
    local p = State.players[1]
    clear_zombies(State)
    local spawn = goto_landmark(State, 'squad_spawn')
    local _, u = dummy(M, State, 'walker', spawn.x + 200, spawn.y)
    for k in Mock.sorted(p.ammo) do
        p.ammo[k] = 0
    end
    for slot = 1, 2 do
        p.weapons[slot].mag = 0
    end
    M.advance(20)
    assert(p.active_slot == 3 and u.hits > 20, '弹尽后没有备用手枪可用')
    M.key('Q')
    assert(p.active_slot == 1, '不能从备用手枪换回主武器')
    -- 捡到新枪仍然进主副武器槽
    p.active_slot = 3
    p.weapons[2].loan = nil
    require('scripts.core.weapon_system').equip(p, 'akm', nil, true)
    assert(p.active_slot <= 2 and p.weapons[p.active_slot].weapon_id == 'akm')
end

CASES['全场感染者有总量上限'] = function()
    local M, State = raid({ players = 4 })
    clear_zombies(State)
    local ZombieAI = require('scripts.core.zombie_ai')
    local cap = require('configs.game_balance').ZOMBIE_DIRECTOR.alive_cap
    for _, p in Mock.sorted(State.players) do
        p.hold_fire = true
        p.hero.attrs['最大生命'], p.hero.hp = 1e9, 1e9
    end
    for _ = 1, 6 do
        ZombieAI.spawn_horde_staggered(State.players[1].hero.pt, { 0, 90, 180, 270 }, { walker = 60, tyrant = 1 }, 1600)
    end
    M.advance(30)
    local bosses = 0
    for _, z in Mock.sorted(State.zombies) do
        bosses = bosses + (z.cfg.is_boss and 1 or 0)
    end
    local n = State.count_alive_zombies()
    assert(n - bosses <= cap and n >= cap - 5 and State.pending_hordes > 0, '上限没有生效：' .. n)
    -- 腾出位置后继续刷完
    for _ = 1, 40 do
        clear_zombies(State)
        M.advance(2)
    end
    assert(State.pending_hordes == 0, '排队的尸潮没有刷完')
end

CASES['工事架设有全队上限'] = function()
    local M, State = raid({ assets = 'bound' })
    local p = State.players[1]
    clear_zombies(State)
    goto_landmark(State, 'squad_spawn')
    p.bag_limit = 99
    local Forts, Fort = require('configs.fortifications'), require('scripts.core.fortification_system')
    local function build(id, times)
        for _ = 1, times do
            require('scripts.core.inventory_system').add_item(p, { kind = 'fort', id = id, value = Forts.get(id).value })
            Fort.deploy_from_bag(p, id)
            M.advance(4)
        end
    end
    local function count(kind)
        local n = 0
        for _, f in Mock.sorted(State.fortifications) do
            n = n + ((not kind and f.cfg.solid or f.cfg.kind == kind) and 1 or 0)
        end
        return n
    end
    local turrets, solids = require('configs.game_balance').build_limit(State.human_count)
    build('turret_mg', turrets + 2)
    assert(count('turret') == turrets, '炮台数量没有封顶：' .. count('turret'))
    build('wall_riot', solids)
    assert(count() == solids, '实体工事没有封顶：' .. count())
    build('claymore', 1)
    assert(count('trap') == 1, '地雷不该占用实体工事名额')
end

CASES['码头常驻积水且不会自己干掉'] = function()
    local M, State = raid({ map = 2 })
    local City, water = require('scripts.core.city'), State.current_map_cfg.standing_water
    assert(#City.pools == water.count, '积水数量不对：' .. #City.pools)
    local p = City.pools[1]
    assert(City.district_at(p.x, p.y) == water.district, '积水不在码头片区')
    local patch = State.world:medium_tag_at(p.x, p.y, 'conductivity')
    assert(patch and patch.medium == 'water')
    M.advance(120)
    assert(patch.expire - State.world.time > 600, '积水会在局内干掉')
end

CASES['拆工事的快慢由感染者种类决定'] = function()
    local M, State = raid({ assets = 'bound' })
    local p = State.players[1]
    clear_zombies(State)
    goto_landmark(State, 'squad_spawn')
    require('scripts.core.fortification_system').deploy_from_bag(p, 'wall_riot')
    M.advance(4)
    local _, fort = next(State.fortifications)
    local AI = require('scripts.core.zombie_ai')
    local function bite(ztype, normal)
        local z = State.zombies[AI.spawn_one(ztype, p.hero:get_point()):get_id()]
        local before = fort.unit:get_hp()
        z.unit:damage({ target = fort.unit, type = '物理', damage = 10, common_attack = normal })
        return before - fort.unit:get_hp()
    end
    local Z = require('configs.zombies').LIST
    assert(math.abs(bite('boomer', true) - 10 * Z.boomer.wall_dmg_mult) < 0.01, '普攻没有乘拆墙倍率')
    assert(math.abs(bite('hunter', true) - 10 * Z.hunter.wall_dmg_mult) < 0.01)
    assert(math.abs(bite('boomer', false) - 10) < 0.01, '技能伤害不该再乘一次')
end

CASES['只有带嗅觉的感染者循血而来'] = function()
    local M, State = raid({ map = 2, assets = 'bound' })
    local p = State.players[1]
    clear_zombies(State)
    goto_landmark(State, 'squad_spawn')
    local here, AI = p.hero:get_point(), require('scripts.core.zombie_ai')
    local at = y3.point.create(here:get_x() + 600, here:get_y(), 0)
    local walker = State.zombies[AI.spawn_one('walker', at):get_id()]
    local runner = State.zombies[AI.spawn_one('runner', at):get_id()]
    for _, z in ipairs({ walker, runner }) do
        z.alert_until, z.hunting = 0, nil
    end
    p.busy_until = M.clock + 60 -- 不开枪，排除枪声的干扰
    p.hero:set_hp(p.hero:get_attr('最大生命') * 0.2)
    M.advance(5)
    assert((runner.alert_until or 0) > 0, '疾跑丧尸没有闻到血腥味')
    assert((walker.alert_until or 0) == 0, '普通行尸不该有嗅觉')
end

CASES['避难所设施与商城特权按配置生效'] = function()
    raid({ camp = function(_, State)
        local p = State.players[1]
        local Weapon, Armor = require('scripts.core.weapon_system'), require('scripts.core.armor_system')
        local Gear = require('configs.armor_and_throwables')
        local function starter_ammo(level)
            p.profile.armory_level, p.ammo.rifle_762 = level, 0
            Weapon.equip(p, 'akm', 2, true)
            return p.ammo.rifle_762
        end
        local plain, benched = starter_ammo(1), starter_ammo(3)
        assert(benched == math.floor(plain * (1 + Gear.hideout_level('armory_bench', 3).ammo_bonus)), '维护台没有增加备弹')
        p.armor.durability = 0
        p.profile.armory_level = 1
        Armor.repair(p, 40)
        assert(p.armor.durability == 40)
        require('configs.game_balance').debug_commands = true
        assert(require('scripts.meta.platform_store').mock_purchase(p, 'auto_utility'))
        p.armor.durability = 0
        Armor.repair(p, 40)
        assert(p.armor.durability == 52, '智能军需的维修加成没有生效')
    end })
end

CASES['强化道具每局限带两件'] = function()
    raid({ camp = function(_, State)
        local p = State.players[1]
        local Shop = require('scripts.meta.camp_shop')
        assert(Shop.buy_item(p, 'ap_ammo_kit') and Shop.buy_item(p, 'adrenaline_shot'))
        local cash = p.profile.cash
        assert(not Shop.buy_item(p, 'fort_plating_kit') and p.profile.cash == cash, '超出上限仍然扣了款')
        assert(Shop.buy_item(p, 'speed_hands'), '手感模块不该占用强化道具名额')
    end })
end

CASES['隔墙不能互相伤害'] = function()
    local M, State = raid({ assets = 'bound' })
    local City = require('scripts.core.city')
    local Gen = require('shared.scripts.world.city_generator')
    local p = State.players[1]
    clear_zombies(State)
    local L = City.layout
    -- 找一段墙，墙两侧都是空地
    local wall_x, wall_y
    for i = 1, #L.cells do
        local col, row = (i - 1) % L.width, (i - 1) // L.width
        if not wall_x and col > 2 and col < L.width - 3 and L.cells[i] == Gen.WALL
            and L.cells[i - 1] == Gen.OPEN and L.cells[i + 1] == Gen.OPEN then
            wall_x, wall_y = L.origin + col * L.cell + L.cell // 2, L.origin + row * L.cell + L.cell // 2
        end
    end
    p.hero:set_point(M.point(wall_x - L.cell, wall_y))
    local _, u = dummy(M, State, 'walker', wall_x + L.cell, wall_y)
    M.advance(1.5)
    assert(u.hits == 0, '子弹穿墙了')
    p.hero:set_point(M.point(wall_x + L.cell * 1.6, wall_y))
    M.advance(1.5)
    assert(u.hits > 0, '同侧无遮挡却没有开火')
end

CASES['读条被打断不扣物品'] = function()
    local M, State = raid()
    local Armor = require('scripts.core.armor_system')
    local Inventory = require('scripts.core.inventory_system')
    local p = State.players[1]
    clear_zombies(State)
    Armor.equip(p, 'police_vest')
    p.armor.durability = 10
    p.bag = {}
    Inventory.add_item(p, { kind = 'consumable', id = 'armor_plate', value = 450 })
    M.key('K')
    M.advance(0.5)
    p.pinned_until = M.clock + 1
    M.advance(4)
    assert(#p.bag == 1 and p.armor.durability == 10, '被打断仍然消耗了插板')
    M.key('K')
    M.advance(4)
    assert(#p.bag == 0 and p.armor.durability > 10, '插板没有修甲')
end

-- ============================================================================
-- 警戒、救援、配乐
-- ============================================================================

CASES['打死或眩晕猎手会放开被按住的人'] = function()
    local M, State = raid({ players = 2 })
    clear_zombies(State)
    local Combat = require('scripts.core.combat')
    local ZombieAI = require('scripts.core.zombie_ai')
    local p = State.players[1]
    local function hunter()
        return State.zombies[ZombieAI.spawn_one('hunter', p.hero.pt):get_id()]
    end
    local z = hunter()
    Combat.pin_player(p, z, 3)
    assert(p.hero:has_state('禁止移动') and p.pinned_until > M.clock)
    Combat.hit_zombie(z, 99999, { source = Combat.source_of(State.players[2]), pen = 1, channel = 'bullet' })
    M.advance(0.2)
    assert(p.pinned_until == 0 and not p.hero:has_state('禁止移动'), '猎手死了仍然按着人')
    Combat.pin_player(p, hunter(), 3)
    Combat.stun_zombie(p.pin.by, 2)
    assert(p.pinned_until == 0, '猎手被眩晕仍然按着人')
    -- 旧的倒计时不能提前放开新的压制
    clear_zombies(State)
    Combat.pin_player(p, {}, 1)
    M.advance(0.5)
    Combat.pin_player(p, {}, 2)
    M.advance(1)
    assert(p.hero:has_state('禁止移动'), '旧计时提前解除了新压制')
    M.advance(1.5)
    assert(not p.hero:has_state('禁止移动') and p.pin == nil)
end

CASES['多只猎手不能轮流把人锁死'] = function()
    local M, State = raid({ players = 1 })
    clear_zombies(State)
    local Balance = require('configs.game_balance')
    local ZombieAI = require('scripts.core.zombie_ai')
    local p = State.players[1]
    p.hold_fire = true
    for i = 1, 5 do
        ZombieAI.spawn_one('hunter', y3.point.create(p.hero.pt.x + i * 20, p.hero.pt.y, 0))
    end
    local pinned, free, longest, run = 0, 0, 0, 0
    for _ = 1, 600 do
        p.hero.hp = 1e9
        M.advance(0.1)
        if M.clock < p.pinned_until then
            pinned, run = pinned + 0.1, run + 0.1
            longest = math.max(longest, run)
        else
            free, run = free + 0.1, 0
        end
    end
    assert(pinned > 5, '猎手没有扑人')
    assert(longest < 4 and free > pinned, string.format('一分钟里被按 %.1f 秒，最长连续 %.1f 秒', pinned, longest))
    assert(Balance.PLAYER.pin_grace > 0)
end

CASES['多人扫射不会连环触发尸潮'] = function()
    local M, State = raid({ players = 4 })
    clear_zombies(State)
    local Weapon = require('scripts.core.weapon_system')
    local Heat = require('scripts.core.heat_system')
    local hordes = 0
    Heat.on_spawn_horde = function() hordes = hordes + 1 end
    local spawn = goto_landmark(State, 'squad_spawn')
    local _, u = dummy(M, State, 'walker', spawn.x + 200, spawn.y)
    for _, p in Mock.sorted(State.players) do
        Weapon.equip(p, 'm249', p.active_slot, true)
    end
    for _ = 1, 60 do
        u:set_point(M.point(spawn.x + 200, spawn.y)) -- 会被击退，每秒放回原位
        for _, p in Mock.sorted(State.players) do
            p.weapons[p.active_slot].mag = 100
        end
        M.advance(1)
    end
    assert(hordes >= 1, '四挺机枪扫了一分钟都没有引来围剿 heat=' .. State.street_heat .. ' mag=' .. State.players[1].weapons[State.players[1].active_slot].mag)
    assert(hordes <= 1, '一分钟内触发了 ' .. hordes .. ' 次围剿')
end

CASES['消音枪不会引来围剿'] = function()
    local M, State = raid()
    clear_zombies(State)
    local Weapon = require('scripts.core.weapon_system')
    local spawn = goto_landmark(State, 'squad_spawn')
    dummy(M, State, 'walker', spawn.x + 200, spawn.y)
    local p = State.players[1]
    Weapon.equip(p, 'mp5sd', p.active_slot, true)
    for _ = 1, 60 do
        p.weapons[p.active_slot].mag = 30
        M.advance(1)
    end
    assert(State.street_heat == 0 or p.weapons[p.active_slot].mag < 30, '消音枪没有开火')
    assert(State.street_heat < 75, '消音枪一分钟把警戒打到了 ' .. State.street_heat)
end

CASES['倒地与急救'] = function()
    local M, State = raid({ players = 2 })
    local p, q = State.players[1], State.players[2]
    clear_zombies(State)
    p.armor = nil
    goto_landmark(State, 'squad_spawn')
    local _, biter = dummy(M, State, 'walker', 0, 0)
    local function bite()
        biter:damage({ target = p.hero, damage = 500, type = '物理' })
    end
    bite()
    assert(p.downed and p.alive, '致命伤没有进入倒地')
    for _ = 1, 6 do
        bite()
    end
    assert(p.downed and p.alive, '倒地后同一秒被群殴就直接死亡')
    M.key('F', 2)
    M.advance(6)
    assert(not p.downed and p.hero.hp > 50, '队友没有拉起来')
    bite()
    M.advance(40)
    assert(not p.alive and p.settled and not State.ended, '流血结束应当阵亡，队友继续')
    q.armor = nil
    biter:damage({ target = q.hero, damage = 500, type = '物理' })
    M.advance(40)
    assert(State.ended, '全员阵亡后没有结束对局')
end

CASES['单人绷带自救一次'] = function()
    local M, State = raid()
    local Inventory = require('scripts.core.inventory_system')
    local p = State.players[1]
    clear_zombies(State)
    p.armor, p.bag, p.self_revive_charges = nil, {}, 0
    for _ = 1, 2 do
        Inventory.add_item(p, { kind = 'consumable', id = 'bandage', value = 180 })
    end
    local _, biter = dummy(M, State, 'walker', 0, 0)
    biter:damage({ target = p.hero, damage = 500, type = '物理' })
    M.advance(7)
    assert(not p.downed and p.solo_rescue_used and #p.bag == 1, '单人自救没有生效')
    biter:damage({ target = p.hero, damage = 500, type = '物理' })
    M.advance(7)
    assert(p.downed, '单人自救每局只能一次')
end

CASES['探索无配乐威胁淡入淡出'] = function()
    local M, State = raid({ assets = 'bound' })
    local Soundscape = require('scripts.core.soundscape')
    clear_zombies(State)
    State.players[1].hold_fire = true
    M.advance(5)
    local base = M.loops_started
    M.advance(5)
    assert(not Soundscape.active, '探索时放了配乐')
    Soundscape.raise('vault', 6)
    M.advance(2)
    assert(Soundscape.active and M.loops_started == base + 1, '威胁出现没有起配乐')
    M.advance(40)
    assert(not Soundscape.active, '威胁解除后配乐没有收尾')
end

CASES['素材全空也能打完一局'] = function()
    local M, State = raid({ assets = 'zero', players = 2 })
    goto_landmark(State, 'extract_tunnel')
    M.key('X')
    assert(State.extraction.active)
    for _, p in Mock.sorted(State.players) do
        p.hero.attrs['最大生命'], p.hero.hp = 1e9, 1e9
    end
    M.advance(300)
    assert(State.ended and State.players[1].extracted)
    assert(M.sounds == 0 and M.particles == 0 and M.projectiles == 0 and M.destructibles == 0,
        '资源编号为 0 仍然创建了表现')
end

-- ============================================================================
-- 地图与种子
-- ============================================================================

CASES['未绑定墙体时不写入碰撞'] = function()
    local M = raid({ assets = 'zero' })
    M.advance(3)
    local City = require('scripts.core.city')
    local Gen = require('shared.scripts.world.city_generator')
    assert(#Gen.wall_runs(City.layout) == 0 and M.collisions == 0)
end

CASES['仅绑定承重墙时保留对应碰撞'] = function()
    local M = raid({ assets = 'zero', camp = function()
        require('configs.editor_ids').props.wall_solid = 123
    end })
    M.advance(3)
    local City = require('scripts.core.city')
    local Gen = require('shared.scripts.world.city_generator')
    local runs = Gen.wall_runs(City.layout)
    assert(#runs > 0 and M.collisions > 0 and M.destructibles == #runs)
    for _, run in ipairs(runs) do
        assert(run.kind == Gen.WALL and City.is_blocked(run.x, run.y))
    end
end

CASES['同一种子重现城市与战报'] = function()
    local Gen = require('shared.scripts.world.city_generator')
    local M, State = raid({ seed = 582914, assets = 'bound' })
    local City = require('scripts.core.city')
    local blocks = require('configs.city_blocks')
    assert(Gen.fingerprint(City.layout) == Gen.fingerprint(Gen.generate(blocks, 582914, State.current_map_cfg.skeletons)), '-seed 没有重现城市')
    assert(Gen.fingerprint(City.layout) ~= Gen.fingerprint(Gen.generate(blocks, 582915, State.current_map_cfg.skeletons)))
    M.advance(1)
    local shown = false
    for _, text in Mock.sorted(M.ui) do
        shown = shown or text:find('582914', 1, true) ~= nil
    end
    assert(shown, '界面上没有显示种子')
    assert(State.current_map_id == 1)
end

CASES['雾松岭：闸门封闭时撤离、物资与林间刷新点均可达'] = function()
    package.preload['configs.baked_city'] = function()
        return {map=1, seed=582951, plan='ridge'}
    end
    local M = raid({ players=2, assets='bound' })
    local city = require('scripts.core.city').layout
    local gen = require('shared.scripts.world.city_generator')
    local spawn = city.landmarks.squad_spawn
    local reached = gen.flood(city, spawn.x, spawn.y)
    assert(city.skeleton == 'ridge' and #city.gates >= 2 and #city.safehouses == 4)
    for _,cfg in ipairs(require('configs.city_blocks').landmarks) do
        local p = assert(city.landmarks[cfg.key])
        local _, i = gen.cell_at(city,p.x,p.y)
        assert(reached[i],cfg.key)
    end
    for _,list in ipairs({city.crates,city.spawns,city.prop_slots}) do
        assert(#list >= 90)
        for _,p in ipairs(list) do
            local _,i = gen.cell_at(city,p.x,p.y)
            assert(reached[i])
        end
    end
    M.advance(10)
end

CASES['海关大道：双人开局后四个撤离口和所有物资都能步行到达'] = function()
    package.preload['configs.baked_city'] = function()
        return { map = 1, seed = 582950, plan = 'bayfront' }
    end
    local M = raid({ players = 2, seed = 123456, assets = 'bound' })
    M.advance(15)
    local gen = require('shared.scripts.world.city_generator')
    local city = require('scripts.core.city').layout
    assert(city.skeleton == 'bayfront' and #city.safehouses == 4 and #city.gates == 4)
    assert(#city.spawns >= 100 and #city.prop_slots >= 100)
    local start = city.landmarks.squad_spawn
    local reached = gen.flood(city, start.x, start.y)
    local function check(p)
        local _, index = gen.cell_at(city, p.x, p.y)
        assert(reached[index], '不可达位置 ' .. index)
    end
    for _, site in ipairs(require('configs.city_blocks').landmarks) do
        check(assert(city.landmarks[site.key], site.key))
    end
    for _, crate in ipairs(city.crates) do check(crate) end
end

CASES['导入场景后城市固定，墙有碰撞但不重复摆模型'] = function()
    package.preload['configs.baked_city'] = function() return { map = 1, seed = 582941 } end
    local made, cars = {}, 0
    local scene = require('configs.scene_models')
    DeadzoneSceneModel = function(id)
        made[id] = (made[id] or 0) + 1
        return { remove = function() end }
    end
    -- 换了图、换了种子，城市也必须还是摆在编辑器里的那一座
    local M, State = raid({ map = 2, seed = 123456 })
    local Gen, City = require('shared.scripts.world.city_generator'), require('scripts.core.city')
    local want = Gen.generate(require('configs.city_blocks'), 582941, require('configs.maps_roster').get(1).skeletons)
    assert(Gen.fingerprint(City.layout) == Gen.fingerprint(want), '城市没有固定成导入的那一座')
    M.advance(20)
    for i, kind in ipairs(want.cells) do
        assert(City.layout.cells[i] == kind, '有墙被当成没绑定的墙打开了：第 ' .. i .. ' 格')
        cars = cars + (want.skins[i] == 'car' and 1 or 0)
    end
    assert(cars > 0 and M.collisions > 500, '墙没有碰撞')
    assert(not made[scene.car] and not made[scene.lamp] and not made[scene.road], '编辑器里已有的街景又摆了一遍')
    assert(made[scene.wall_weak] or made[scene.door_sealed], '能炸开的墙和门没有摆出来')
    assert(#City.props > 0 and next(State.players), '街边物件没有刷出来')
end

-- ============================================================================
-- 动线：安全屋、警报捷径、尸潮导演
-- ============================================================================

CASES['安全屋领补给关门回血再被撞开'] = function()
    local M, State = raid({ assets = 'bound', players = 2 })
    local City = require('scripts.core.city')
    local Safehouse = require('scripts.core.safehouse')
    local Hotkeys = require('scripts.input.hotkeys')
    local Flow = require('configs.survival_flow').safehouse
    M.advance(3)
    local p, q = State.players[1], State.players[2]
    local cash = p.cash_earned
    goto_landmark(State, 'safehouse_1')
    clear_zombies(State)
    M.advance(1.2)
    assert(p.cash_earned == cash + Flow.bounty and State.flow_stats.safehouses == 1, '抵达安全屋没有发赏金')
    local house
    for _, h in ipairs(Safehouse.list()) do
        house = h.key == 'safehouse_1' and h or house
    end
    local function press_until(want)
        for _ = 1, 6 do
            if Hotkeys.prompt(p) and Hotkeys.prompt(p):find(want, 1, true) then
                return true
            end
            clear_zombies(State)
            M.key('F')
            M.advance(4)
        end
    end
    assert(press_until('领取补给'), '屋里没有补给提示：' .. tostring(Hotkeys.prompt(p)))
    local kind = require('configs.weapons').get(p.weapons[1].weapon_id).ammo_type
    p.ammo[kind] = 0
    M.key('F')
    M.advance(Flow.supply_sec + 0.3)
    assert(p.ammo[kind] > 0 and house.served[1] and not house.served[2], '补给柜没给弹药或者被队友领走')
    assert(Hotkeys.prompt(p) == 'F 关门休整', tostring(Hotkeys.prompt(p)))
    -- 感染者堵在门口时关不上
    local dx, dy = City.cell_center(house.doors[1])
    dummy(M, State, 'walker', dx, dy)
    M.key('F')
    M.advance(Flow.close_sec + 0.3)
    assert(not house.closed, '门口站着感染者也关上了门')
    clear_zombies(State)
    p.hero.hp = 40
    M.key('F')
    M.advance(Flow.close_sec + 0.3)
    assert(house.closed and City.is_blocked(dx, dy), '门没有关上')
    clear_zombies(State)
    M.advance(8)
    assert(p.hero.hp > 60 and Safehouse.all_inside(), '关门后没有回血')
    assert(require('scripts.core.horde_director').is_relaxing(), '全队进屋后导演没有停手')
    M.advance(Flow.hold_sec)
    assert(not house.closed and not City.is_blocked(dx, dy), '超过时限门还没被撞开')
    assert(Hotkeys.prompt(p):find('门还在修', 1, true), '刚撞开又能关门')
    assert(q.alive)
end

CASES['安全屋的门被炸开后不再当作关着'] = function()
    local M, State = raid({ assets = 'bound' })
    local City, Safehouse = require('scripts.core.city'), require('scripts.core.safehouse')
    local p = State.players[1]
    M.advance(3)
    goto_landmark(State, 'safehouse_1')
    clear_zombies(State)
    M.advance(1.2)
    local house
    for _, h in ipairs(Safehouse.list()) do
        house = h.key == 'safehouse_1' and h or house
    end
    for _ = 1, 8 do
        if house.closed then break end
        clear_zombies(State)
        M.key('F')
        M.advance(4)
    end
    assert(house.closed and Safehouse.all_inside(), '门没有关上')
    local x, y = City.cell_center(house.doors[1])
    State.world.ports.breach(x, y, 60)
    assert(not house.closed and not Safehouse.all_inside(), '门炸没了还算躲在屋里')
    for _, index in ipairs(house.doors) do
        assert(not City.is_sealed(index), '另一道门还封着')
    end
    clear_zombies(State)
    p.hero.hp = 40
    M.advance(3)
    assert(p.hero.hp <= 45, '门没了还在回血')
end

CASES['没有门模型的城市安全屋不会出现隐形墙'] = function()
    local M, State = raid({ assets = 'zero' })
    local City = require('scripts.core.city')
    local Safehouse = require('scripts.core.safehouse')
    M.advance(3)
    goto_landmark(State, 'squad_spawn')
    clear_zombies(State)
    for _ = 1, 8 do
        M.key('F')
        M.advance(4)
        clear_zombies(State)
    end
    for _, house in ipairs(Safehouse.list()) do
        assert(not house.closed)
        for _, index in ipairs(house.doors) do
            assert(not City.is_blocked(City.cell_center(index)))
        end
    end
    assert(#require('scripts.core.alarm_gates').list() == 0, '没有闸门模型却登记了捷径')
end

---@return table gate, table M, table State
local function at_gate(seed)
    local M, State = raid({ assets = 'bound', seed = seed })
    M.advance(3)
    local gate = require('scripts.core.alarm_gates').list()[1]
    assert(gate, '这个种子没有警报捷径')
    local City = require('scripts.core.city')
    local w = City.layout.width
    local step = gate.cells[2] - gate.cells[1] == 1 and w or 1
    clear_zombies(State)
    State.players[1].hero:set_point(M.point(City.cell_center(gate.cells[1] + step)))
    State.players[1].hero.attrs['最大生命'], State.players[1].hero.hp = 1e9, 1e9
    return gate, M, State
end

CASES['警报捷径开门通路并从巷子里引来尸潮'] = function()
    local gate, M, State = at_gate(582914)
    local City = require('scripts.core.city')
    local Hotkeys = require('scripts.input.hotkeys')
    local x, y = City.cell_center(gate.cells[1])
    assert(City.is_blocked(x, y) and Hotkeys.prompt(State.players[1]):find('警报闸门', 1, true))
    M.key('F')
    M.advance(1)
    assert(not gate.opened, '读条没走完就开了门')
    M.advance(3)
    assert(gate.opened and not City.is_blocked(x, y) and State.flow_stats.gates == 1)
    M.advance(5)
    local n = 0
    for _, z in Mock.sorted(State.zombies) do
        n = n + (z.unit:is_alive() and 1 or 0)
    end
    assert(n >= 8, '警报没有引来尸潮，只有 ' .. n)
end

CASES['闸门被炸开也会拉响警报'] = function()
    local gate, M, State = at_gate(582914)
    State.world:burst('breach_charge', gate.point:get_x(), gate.point:get_y(), {})
    M.advance(1.5)
    assert(gate.opened and said(M, '闸门被炸开'), '炸开闸门没有警报')
end

CASES['导演按平静施压尸潮喘息循环'] = function()
    local M, State = raid({ assets = 'bound', players = 2 })
    for _, p in Mock.sorted(State.players) do
        p.hero.attrs['最大生命'], p.hero.hp = 1e9, 1e9
    end
    local Director = require('scripts.core.horde_director')
    local seen, order = {}, {}
    for _ = 1, 420 do
        M.advance(1)
        if State.director_phase ~= order[#order] then
            order[#order + 1] = State.director_phase
            seen[State.director_phase] = true
        end
        assert(State.count_alive_zombies() <= require('configs.game_balance').ZOMBIE_DIRECTOR.alive_cap)
        if seen.rush and seen.relax then break end
    end
    assert(seen.calm and seen.build and seen.rush and seen.relax, '阶段不完整：' .. table.concat(order, ' '))
    assert(order[1] == 'calm' and order[2] == 'build' and State.flow_stats.rushes >= 1)
    assert(Director.is_relaxing() and said(M, '尸潮来了'))
end

CASES['有人倒地时导演不再加码'] = function()
    local M, State = raid({ assets = 'bound', players = 2 })
    local Flow = require('configs.survival_flow').director
    M.advance(Flow.grace_sec + 5)
    assert(State.director_phase == 'build', State.director_phase)
    clear_zombies(State)
    local p, q = State.players[1], State.players[2]
    p.hero:set_hp(p.hero:get_attr('最大生命') * 0.3)
    q.armor = nil
    local _, biter = dummy(M, State, 'walker', 0, 0)
    biter:damage({ target = q.hero, damage = 500, type = '物理' })
    assert(q.downed)
    M.advance(1.1)
    assert(State.director_phase == 'relax', '压力爆表还在施压：' .. State.director_phase)
end

CASES['城市敏感度逐图加重'] = function()
    local _, State = raid()
    local Roster = require('configs.maps_roster')
    local a, b, c = Roster.get(1), Roster.get(2), Roster.get(3)
    for _, field in ipairs({ 'hearing', 'heat_gain', 'blood_radius', 'light_radius', 'env_self', 'coordination' }) do
        assert(a.sensitivity[field] <= b.sensitivity[field] and b.sensitivity[field] <= c.sensitivity[field]
            and a.sensitivity[field] < c.sensitivity[field], field .. ' 没有逐图加重')
    end
    assert(a.sensitivity.alert_delay > b.sensitivity.alert_delay and b.sensitivity.alert_delay > c.sensitivity.alert_delay)
    assert(c.sensitivity.loose_ammo == 0.80, '三号图散弹药应减少 20%')
    -- 每座城市出场的怪都在本城怪物表里
    assert(State.current_map_cfg == a)
end

CASES['出场怪物只来自本城怪物表'] = function()
    local M, State = raid({ map = 1 })
    clear_zombies(State)
    local ZombieAI = require('scripts.core.zombie_ai')
    local p = State.players[1]
    p.hold_fire = true
    ZombieAI.spawn_horde_staggered(p.hero.pt, { 0, 90 }, { screamer = 3, tanker = 3, spitter = 3 }, 1200)
    M.advance(3)
    local allowed = {}
    for _, id in ipairs(State.current_map_cfg.monster_pool) do
        allowed[id] = true
    end
    local n = 0
    for _, z in Mock.sorted(State.zombies) do
        n = n + 1
        assert(allowed[z.cfg.id], '一号图刷出了 ' .. z.cfg.id)
    end
    assert(n >= 9, '被替换的怪没有刷出来')
end

CASES['新玩家不能直接进后面的城市'] = function()
    math.randomseed(1)
    local M = Mock.install({ players = 1 })
    require('scripts.main')
    local State = require('scripts.core.state')
    M.start()
    M.chat('-map 3')
    assert(State.current_map_id == 1, '未解锁也能选三号图')
end

-- ============================================================================
-- 局外养成
-- ============================================================================

CASES['营地养成与舒适模块'] = function()
    local M, State = raid({ camp = function(M, State)
        local p = State.players[1]
        local Camp = require('scripts.meta.camp_shop')
        local Lobby = require('scripts.meta.lobby_meta')
        local Stash = require('scripts.meta.stash_and_loadout')
        p.profile.map_exp = 100000 -- 高等级享九折
        local before = Stash.recalc_bag_limit(p)
        local cash = p.profile.cash
        assert(Camp.upgrade_hideout(p, 'tactical_rig'))
        assert(Stash.recalc_bag_limit(p) == before + 2, '携行挂具没有加格子')
        assert(cash - p.profile.cash == math.floor(9000 * 0.90), '高等级九折没有生效')
        assert(Lobby.unlock_character(p, 'vanguard'))
        M.chat('-buy speed_hands')
        M.chat('-buy subsonic_core')
        assert(p.boosters.speed_hands and p.boosters.subsonic_core, '营地金币买不到单局模块')
    end })
    local p = State.players[1]
    clear_zombies(State)
    local Tuning = require('scripts.core.tuning')
    assert(near(Tuning.mult(p, 'reload'), 0.76) and near(Tuning.mult(p, 'noise'), 0.68))
    assert(require('scripts.core.armor_system').get_pounce_resist(p) == 1.0, '重盾手应免疫扑倒')

    p.throwables = { frag_grenade = 1, flashbang = 2, smoke_grenade = 0, molotov = 0 }
    p.selected_throwable = 'frag_grenade'
    M.key('B')
    assert(p.selected_throwable == 'flashbang')
    p.skill_ready_at = 0
    M.key('C')
    assert(p.temp_shield == 140, '重盾手技能没有给护盾')
end

CASES['平台永久模块直接生效'] = function()
    local _, State = raid({ camp = function(M, State)
        require('configs.game_balance').debug_commands = true
        local sku = require('configs.comfort_modules').ORDER[1]
        M.chat('-mock_pay ' .. sku)
        assert(State.players[1])
    end })
    local Tuning = require('scripts.core.tuning')
    assert(Tuning.has(State.players[1], require('configs.comfort_modules').ORDER[1]), '买断的模块没有生效')
end

CASES['无尽模式波次与补给'] = function()
    local M, State = raid({ mode = 'endless_hold', players = 2 })
    local p = State.players[1]
    for _, a in Mock.sorted(State.players) do
        a.hold_fire = true
        a.hero.attrs['最大生命'], a.hero.hp = 1e9, 1e9
    end
    M.key('X')
    assert(not State.extraction.active, '无尽模式不该能呼救')
    p.cash_earned = 5000
    p.bag_limit = 50
    local size = #p.bag
    M.chat('-ebuy wall')
    assert(#p.bag == size + 1 and p.cash_earned == 4100, '波间商店没有发货')
    for wave = 1, 5 do
        M.advance(60)
        for _ = 1, 20 do
            for _, z in Mock.sorted(State.zombies) do
                if z and z.unit:is_alive() then
                    p.hero:damage({ target = z.unit, damage = 1e7 })
                end
            end
            M.advance(1)
        end
        assert(said(M, string.format('第 %d 波', wave)), '第 ' .. wave .. ' 波没有打完')
    end
    M.chat('-extract_now')
    M.advance(2)
    assert(State.ended and p.extracted, '第五波后无法撤离')
end

CASES['大厅等待、组队门槛和改图重新准备'] = function()
    local M = Mock.install({players = 2, dynamic_ui = true})
    require('scripts.main')
    local State = require('scripts.core.state')
    M.start()
    M.advance(90)
    assert(not State.started and lobby(1).view.cover.visible)
    local p, q = State.players[1], State.players[2]
    p.profile.map_extracts['1'] = 2
    q.profile.map_extracts['1'] = 1
    M.chat('-map 2')
    assert(State.current_map_id == 1)
    press(1, 'map_2')
    assert(State.current_map_id == 1)
    q.profile.map_extracts['1'] = 2
    M.chat('-ready', 2)
    press(1, 'map_2')
    assert(State.current_map_id == 2 and not State.lobby_ready[2])
    M.chat('-ready', 1)
    M.chat('-mode blitz')
    assert(not State.lobby_ready[1])
    M.chat('-ready', 2)
    M.chat('-ready', 1)
    assert(State.started and State.current_map_id == 2)
end

CASES['个人首通和独立撤离存档'] = function()
    local M, State = raid({players = 2})
    local archive = require('scripts.meta.archive_system')
    local maps = require('configs.maps_roster')
    for _, p in ipairs(State.get_active_players()) do
        p.profile.map_extracts = {}
        p.profile.first_clears = {}
        archive.settle_player(p, p.player_id == 1, 1)
    end
    assert(M.saves['1:2'] == 1 and not M.saves['2:2'])
    M.saves[1] = nil
    local restored = archive.load_profile(State.players[1].player)
    assert(restored.first_clears['1'] and restored.map_extracts['1'] == 1)
    assert(not maps.is_unlocked(restored, 2))
    M.saves['1:2'] = 2
    assert(maps.is_unlocked(archive.load_profile(State.players[1].player), 2))
end

CASES['无尽撤离不计城市首通'] = function()
    local M, State = raid({mode = 'endless_hold'})
    local p = State.players[1]
    p.profile.map_extracts, p.profile.first_clears = {}, {}
    require('scripts.meta.archive_system').settle_player(p, true, 1)
    assert(not p.profile.first_clears['1'] and not M.saves['1:2'] and not p.profile.map_extracts['1'])
end

CASES['模板复用预放英雄且不重复创建'] = function()
    local M = Mock.install({players=1})
    local ids = require('configs.resolved_ids')
    local u = M.create_unit(M.players[1],77,M.point(0,0),0)
    ids.camp_hero_id=u.id
    ids.units.survivor_hero=u.key
    require('scripts.main')
    M.start()
    assert(require('scripts.core.state').players[1].hero==u)
end

CASES['动态大厅进入战斗、显示个人结算并返回营地'] = function()
    local M = Mock.install({players=1,dynamic_ui=true})
    require('scripts.main')
    local S = require('scripts.core.state')
    M.start()
    local function find(text)
        for _,w in ipairs(M.widgets) do
            if w.text == text then return w end
        end
        for _,w in ipairs(M.widgets) do
            if w.text and w.text:find(text,1,true) then return w end
        end
        error('界面没有 ' .. text)
    end
    M.advance(65)
    assert(not S.started and next(S.zombies) == nil, '营地阶段不应产生感染者')
    local art = require('configs.camp_art')
    local images = {}
    for _,w in ipairs(M.widgets) do
        if w.image then images[w.image]=true end
    end
    press(1, 'tab_chars')
    for _,w in ipairs(M.widgets) do
        if w.image then images[w.image]=true end
    end
    for name,id in pairs(art) do assert(images[id], '缺少大厅贴图 ' .. name) end
    assert(find('准备出发').color == '14212B')
    assert(find('滨海都会').swallow == false)
    assert(find('图1 撤离 0/2').parent.click)
    press(1, 'tab_mall')
    assert(find('暂未上架').parent.enabled == false)
    press(1, 'tab_deploy')
    local ready = find('准备出发').parent
    assert(ready.kind == '按钮')
    for _, node in ipairs(M.widgets) do
        if node.kind == '按钮' then
            local painted = false
            for _, child in ipairs(M.widgets) do
                if child.parent == node and child.kind == '图片' and child.alpha == 100 and child.swallow == false then
                    painted = true
                    break
                end
            end
            assert(painted,'原生按钮缺少不拦截点击的底色')
        end
    end
    ready.click()
    assert(S.started)
    M.advance(2)
    local hud = require('scripts.ui.raid_ui').view(1)
    assert(hud.hp_text.node.text:find('/') and hud.goal.node.text:find('撤离点') and hud.mag.node.text ~= '')
    local p = S.players[1]
    p.extracted = true
    require('scripts.meta.archive_system').settle_player(p,true,1)
    require('scripts.core.squad_rescue').check_match_end()
    assert(hud.box.visible and hud.title.node.text == '撤离成功')
    find('档案已写入')
    M.advance(6)
    assert(not M.finished and not M.restarted)
    hud.nodes.back.click()
    M.advance(1)
    assert(M.restarted)
end

CASES['档案深层仓库回读与备用副本'] = function()
    local M = Mock.install({players=1})
    require('scripts.main')
    M.start()
    local archive = require('scripts.meta.archive_system')
    local p = require('scripts.core.state').players[1]
    local a = p.profile
    a.cash, a.talents.mobility, a.title_tag = 8888, 2, '幸存者'
    a.stash_items = {}
    for i=1,60 do
        a.stash_items[i]={kind='weapon',id='m4a1',attachments={scope='red',barrel='long'}}
    end
    assert(archive.save_profile(p.player,a))
    a.cash = 7777
    assert(archive.save_profile(p.player,a))
    local restored = archive.load_profile(p.player)
    assert(restored.cash==7777 and restored.title_tag=='幸存者')
    assert(restored.stash_items[60].attachments.scope=='red' and restored.talents.mobility==2)
    local t = M.saves[1]
    t[t.dz_current .. '1'] = 'invalid'
    assert(archive.load_profile(p.player).cash==8888)
    t[t.dz_current .. '1'] = 'invalid'
    archive.load_profile(p.player)
    assert(not archive.save_profile(p.player,a))
end

CASES['掉线换队长、重连及离队'] = function()
    local M = Mock.install({players=2})
    require('scripts.main')
    local S = require('scripts.core.state')
    M.start()
    local d = {player=M.players[1]}
    M.fire('玩家-掉线',d)
    assert(S.leader==2)
    M.chat('-ready',2)
    assert(not S.started)
    M.fire('玩家-重连',d)
    M.advance(61)
    assert(not S.players[1].left and S.human_count==2)
    M.fire('玩家-离开游戏',d)
    M.chat('-ready',2)
    assert(S.started and S.human_count==1)
end

CASES['战斗掉线超时及结算投票'] = function()
    local M,S=raid({players=2})
    local p=S.players[1]
    M.fire('玩家-掉线',{player=p.player})
    M.advance(61)
    assert(p.left and p.settled and not p.extracted)
    M.fire('玩家-离开游戏',{player=M.players[2]})
    assert(S.ended and not M.restarted)
end

CASES['全队结算后等待确认和退出'] = function()
    local M,S=raid({players=2})
    for _,p in ipairs(S.get_active_players()) do
        p.alive=false
        require('scripts.meta.archive_system').settle_player(p,false,1)
    end
    require('scripts.core.squad_rescue').check_match_end()
    M.chat('-camp',1)
    M.advance(6)
    assert(not M.restarted)
    M.chat('-exit',2)
    M.advance(1)
    assert(M.finished and M.restarted)
end

CASES['旧存档升级'] = function()
    local old = {
        version = 4, cash = 777, map_exp = 1234, safe_slots = 3, bag_slots = 8, equipped_backpack = 'canvas_sling',
        selected_char = 'assault', unlocked_chars = { assault = true }, unlocked_guns = {},
        talents = { vitality = 1, mobility = 0, gunsmith = 0, fort_mastery = 0, scavenger = 0 },
        armory_level = 1, tactical_rig_level = 1, bp_claimed_free = {}, bp_claimed_prem = {},
        raids_played = 9, raids_won = 5, total_kills = 100, best_single_loot = 0, best_endless_wave = 0,
        cleared_diffs = { N1 = true, N2 = true }, map_extracts = { ['1'] = 3, ['2'] = 0, ['3'] = 0 },
        stash_items = { { kind = 'fort', id = 'wall_riot', value = 900 } }, stash_guns = { 'glock19' },
    }
    math.randomseed(1)
    local M = Mock.install({ players = 1, saves = { old } })
    require('scripts.main')
    local State = require('scripts.core.state')
    M.start()
    local profile = State.players[1].profile
    assert(profile.version == 6 and profile.cash >= 777 and #profile.stash_items == 1, '升级丢了进度 ' .. profile.version .. ' ' .. profile.cash .. ' ' .. #profile.stash_items)
    assert(profile.first_clears['1'] and not profile.first_clears['2'], '首通记录折算错误')
    assert(profile.counters.kills == 100 and profile.counters.extracts == 5 and profile.owned_backpacks.canvas_sling, '旧战绩没有折算进成就')
end

CASES['大厅UI准备发车与整备期权限'] = function()
    math.randomseed(1)
    local M = Mock.install({ players = 2, dynamic_ui = true })
    require('scripts.main')
    local State = require('scripts.core.state')
    M.start()
    local p1, p2 = State.players[1], State.players[2]
    assert(lobby(1).view.cover.visible and lobby(2).view.cover.visible, '开局未显示大厅界面')

    p1.profile.cash = 10000
    press(1, 'tab_talents')
    press(1, 'cell_1')
    assert(p1.profile.talents.vitality == 0, '点格子只能查看，不能花钱')
    press(1, 'act_1')
    assert(p1.profile.talents.vitality == 1, '点击天赋按钮未升级')

    press(1, 'ready')
    assert(not State.started, '单人准备不应直接发车')
    press(2, 'ready')
    assert(State.started, '全员准备后未立即发车')
    assert(lobby(1).view.cover.visible == false, '发车后未隐藏大厅界面')

    local cash_before = p1.profile.cash
    M.chat('-talent vitality', 1)
    M.chat('-buy_bag assault_pack', 1)
    M.chat('-unlock_gun m4a1', 1)
    assert(p1.profile.cash == cash_before and p1.profile.talents.vitality == 1, '局内不应允许调用整备期养成指令')
end

local function click_through(cash)
    local M, _, p = camp()
    local pages = require('scripts.ui.camp_pages')
    p.profile.cash, p.profile.map_exp = cash, cash > 0 and 9000 or 0
    p.profile.map_extracts['1'], p.profile.map_extracts['2'] = cash > 0 and 4 or 0, cash > 0 and 4 or 0
    for i = 1, 30 do
        p.profile.stash_items[i] = { kind = i % 3 == 0 and 'fort' or 'weapon', id = i % 3 == 0 and 'claymore' or 'akm', value = 1000 }
    end
    for _, tab in ipairs({ 'chars', 'talents', 'stash', 'base', 'shop', 'tasks', 'mall' }) do
        press(1, 'tab_' .. tab)
        for g in ipairs(pages[tab].groups) do
            press(1, 'group_' .. g)
            local before = p.profile.cash
            for _ = 1, 3 do
                for c = 1, 12 do press(1, 'cell_' .. c) end
                press(1, 'next')
            end
            assert(p.profile.cash == before, tab .. ' 点格子花了钱')
            press(1, 'prev')
            -- 再把每个格子的主按钮点两下（大额操作要确认），存档不能变成负数
            for c = 1, 12 do
                press(1, 'cell_' .. c)
                press(1, 'act_1')
                press(1, 'act_1')
                assert(p.profile.cash >= 0 and #p.bag <= p.bag_limit, tab .. ' 把资金或背包点坏了')
            end
        end
        for t = 1, 3 do press(1, 'tool_' .. t) end
    end
    for _, w in ipairs(M.widgets) do
        assert(not (w.text and w.text:find('nil', 1, true)), '界面出现 nil：' .. tostring(w.text))
    end
end

CASES['营地各页逐格点一遍：穷号不报错、点格子不花钱'] = function() click_through(0) end
CASES['营地各页逐格点一遍：富号不报错、点格子不花钱'] = function() click_through(900000) end

CASES['大额花费和出售贵重物品要点两次，过期作废'] = function()
    local M, _, p = camp()
    p.profile.cash = 50000
    press(1, 'tab_chars')
    press(1, 'group_3')
    press(1, 'cell_3')
    press(1, 'act_1')
    assert(p.profile.cash == 50000 and lobby(1).view.acts[1].label.node.text == '再点一次确认', '一次就花了大钱')
    M.advance(5)
    assert(lobby(1).view.acts[1].label.node.text ~= '再点一次确认', '确认没有过期')
    press(1, 'act_1')
    press(1, 'cell_3')
    press(1, 'act_1')
    assert(p.profile.cash == 50000, '换格子后旧的确认还有效')
    press(1, 'act_1')
    assert(p.profile.cash < 50000 and p.profile.unlocked_guns.hk416, '确认后没有解锁')
end

CASES['基地三级设施、配方门槛和出发补给'] = function()
    local M, State, p = camp()
    local Base = require('scripts.meta.base')
    p.profile.cash, p.profile.materials = 500000, { 60, 60, 60 }
    assert(not Base.craft(p, 'wall'), '没有车间也能造')
    assert(Base.build(p, 'workshop') and Base.craft(p, 'wall') and not Base.craft(p, 'shotgun'), '一级车间配方不对')
    assert(Base.build(p, 'workshop') and Base.build(p, 'workshop') and not Base.build(p, 'workshop'), '车间应该正好三级')
    assert(Base.craft(p, 'shotgun') and p.bag[#p.bag].id == 'turret_shotgun' and p.bag[#p.bag].from_stash)
    local limit = require('scripts.meta.platform_store').get_stash_limit(p)
    assert(Base.build(p, 'storage') and require('scripts.meta.platform_store').get_stash_limit(p) > limit, '仓储中心没有扩容')
    for _ = 1, 3 do Base.build(p, 'intel') Base.build(p, 'clinic') Base.build(p, 'armory') end
    p.profile.materials = { 0, 0, 0 }
    assert(not Base.build(p, 'lab') and not Base.craft(p, 'wire'), '没有材料也能造')
    local frags = p.throwables.frag_grenade or 0
    M.chat('-ready')
    assert(State.started and (p.throwables.frag_grenade or 0) > frags, '武器库没有发手雷')
    local at = require('scripts.core.expedition').known_sites(p)
    local first = require('configs.expedition').open_times.standard[1]
    assert(#at > 0 and at[1].at < first, '三级情报中心没有让事件提前')
end

CASES['每日任务按天换新、成就逐档领取'] = function()
    local M, State, p = camp({ players = 2 })
    local Missions = require('scripts.meta.missions')
    local prof = p.profile
    local mine, theirs = Missions.daily(prof), Missions.daily(State.players[2].profile)
    for i, m in ipairs(mine) do
        assert(m.cfg.id == theirs[i].cfg.id and not m.done, '同一天的任务应当相同且从零开始')
    end
    assert(Missions.claimable(prof) == 0 and not Missions.claim(prof, mine[1].cfg.id), '没完成也能领')
    prof.counters[mine[1].cfg.counter] = (prof.counters[mine[1].cfg.counter] or 0) + mine[1].cfg.need
    local cash = prof.cash
    M.chat('-claim ' .. mine[1].cfg.id)
    assert(prof.cash >= cash + mine[1].cfg.cash, '日常奖励没有发')
    cash = prof.cash
    M.chat('-claim ' .. mine[1].cfg.id)
    assert(not Missions.claim(prof, mine[1].cfg.id) or prof.cash == cash, '重复领取')
    prof.counters.kills = 1600
    assert(Missions.claim(prof, 'a_kills') and Missions.claim(prof, 'a_kills') and not Missions.claim(prof, 'a_kills'), '成就应当能领两档')
    Missions.roll_day(prof, prof.daily.day + 1)
    for _, m in ipairs(Missions.daily(prof)) do
        assert(m.have == 0 and not m.claimed, '换日后进度没有清零')
    end
    -- 局内记账与结算
    M.chat('-ready', 1)
    M.chat('-ready', 2)
    assert(State.started)
    local crates = prof.counters.crates or 0
    Missions.add(p, 'crates', 3)
    p.kills = 12
    require('scripts.meta.archive_system').settle_player(p, false, 1)
    assert(prof.counters.crates == crates + 3 and prof.counters.kills == 1612 and p.result.tally, '没撤出来的战绩也要入账')
end

CASES['仓库取放、整理与背包自由切换'] = function()
    local M, _, p = camp()
    local Stash, Meta = require('scripts.meta.stash_and_loadout'), require('scripts.meta.lobby_meta')
    local prof = p.profile
    prof.cash = 100000
    prof.stash_items = { { kind = 'fort', id = 'claymore', value = 1100 }, { kind = 'weapon', id = 'akm', value = 2600 }, { kind = 'fort', id = 'claymore', value = 1100 } }
    local before = #p.bag
    Stash.bring_item(p, 1)
    assert(#p.bag == before + 1 and #prof.stash_items == 2)
    for i = #p.bag, 1, -1 do Stash.store_item(p, i) end
    assert(#p.bag == before and #prof.stash_items == 3, '只有仓库来的东西能放回去')
    Stash.sort_stash(p)
    assert(prof.stash_items[1].kind == 'weapon' and prof.stash_items[2].id == prof.stash_items[3].id, '整理后同类没有挨在一起')
    local start = prof.equipped_backpack
    Meta.buy_backpack(p, 'assault_pack')
    local cash, big = prof.cash, p.bag_limit
    assert(prof.equipped_backpack == 'assault_pack' and cash < 100000)
    Meta.buy_backpack(p, start)
    assert(prof.equipped_backpack == start and prof.cash == cash and p.bag_limit < big, '换回旧包不该花钱')
    Meta.buy_backpack(p, 'assault_pack')
    while #p.bag < p.bag_limit do p.bag[#p.bag + 1] = { kind = 'fort', id = 'wall_riot', value = 900 } end
    Meta.buy_backpack(p, start)
    assert(prof.equipped_backpack == 'assault_pack' and prof.cash == cash, '装不下还能换小包')
    M.advance(1)
end

CASES['局内背包面板：换枪、放安全箱、转交、丢弃'] = function()
    local M, State = raid({ players = 2, dynamic_ui = true })
    local p, q = State.players[1], State.players[2]
    clear_zombies(State)
    q.hero:set_point(p.hero:get_point())
    p.bag = {}
    local Bag = require('scripts.ui.raid_bag')
    local add = require('scripts.core.inventory_system').add_item
    add(p, { kind = 'weapon', id = 'hk416', value = 9800 })
    add(p, { kind = 'valuable', id = 'cipher_drive', value = 48000 })
    add(p, { kind = 'fort', id = 'claymore', value = 1100 })
    M.key('TAB', 1)
    local view = Bag.view(1)
    assert(view.open and view.box.visible and not Bag.view(2), '按 Tab 没有打开自己的背包')
    view.nodes.cell_1.click()
    view.nodes.act_1.click()
    assert(p.weapons[p.active_slot].weapon_id == 'hk416', '没有换到手上')
    -- 换下来的枪和其余东西都还在包里
    local before = #q.bag
    for i, item in ipairs(p.bag) do
        if item.id == 'claymore' then view.nodes['cell_' .. i].click() end
    end
    view.nodes.act_2.click()
    assert(#q.bag == before + 1 and q.bag[#q.bag].owner_pid == 2, '没有递给队友')
    add(p, { kind = 'weapon', id = 'awm', value = 12000 })
    view.nodes['cell_' .. #p.bag].click()
    local count = #p.bag
    view.nodes.act_3.click()
    assert(#p.bag == count, '贵重物品一次就丢了')
    view.nodes.act_3.click()
    assert(#p.bag == count - 1, '确认后没有丢弃')
    M.key('M', 1)
    assert(not view.open and require('scripts.ui.tac_map').view(1).open, '地图和背包应当只开一个')
    M.key('M', 1)
    p.hero:damage({ target = p.hero, damage = 1 })
    M.key('TAB', 1)
    p.extracted = true
    Bag.refresh(p)
    assert(not view.open, '撤离后背包没有关闭')
end

CASES['战术地图不提前泄露安全屋，走近或有情报才标出'] = function()
    local M, State = raid({ dynamic_ui = true })
    local p = State.players[1]
    clear_zombies(State)
    local Map, City = require('scripts.ui.tac_map'), require('scripts.core.city')
    local covered = 0
    for _, r in ipairs(Map.rects(function(i) return City.layout.surface[i] > 0 and 1 or nil end)) do covered = covered + r.w * r.h end
    local open = 0
    for _, s in ipairs(City.layout.surface) do open = open + (s > 0 and 1 or 0) end
    assert(covered == open, '矩形合并漏画或重复')
    local house
    for _, h in ipairs(require('scripts.core.safehouse').list()) do
        if h.transit then house = h end
    end
    local function listed()
        for _, row in ipairs(Map.view(1).rows) do
            if row.name.node.text == house.name then return true end
        end
        return false
    end
    M.key('M', 1)
    M.advance(1)
    local view = Map.view(1)
    assert(view.open and view.ready and not listed(), '没走近就标出了安全屋')
    p.hero:set_point(house.point)
    clear_zombies(State)
    M.advance(2.1)
    assert(listed(), '走近后没有标出安全屋')
end

CASES['魔兽式操作移动停火与A地板遇敌停步射击'] = function()
    local M, State = raid({ map = 1, seed = 582914 })
    local p = State.players[1]
    clear_zombies(State)
    local pt = p.hero:get_point()
    local _, z_unit = dummy(M, State, 'walker', pt:get_x() + 260, pt:get_y(), 5000)

    -- 1. 右键移动赶路：移动期间绝不开火
    p.hero:move_to_pos(M.point(pt:get_x() + 800, pt:get_y()))
    M.fire('单位-接收命令', { unit = p.hero, cmd_type = 'move', point = M.point(pt:get_x() + 800, pt:get_y()) })
    local mag_before = p.weapons[p.active_slot].mag
    M.advance(0.6)
    assert(p.weapons[p.active_slot].mag == mag_before and z_unit.hits == 0, '右键纯移动过程中不应自动开火')

    -- 2. 停下（到达或按 S 停止）：自动警戒开火并播放攻击动画
    p.hero:stop()
    M.fire('单位-接收命令', { unit = p.hero, cmd_type = 'stop' })
    M.advance(0.6)
    assert(z_unit.hits > 0 and p.hero.last_anim == 'attack1', '停步后未自动警戒开火或未播放攻击动画')

    -- 3. A 地板（攻击移动）：射程内有怪自动停步开火，清光后继续往前推进
    local dest = M.point(pt:get_x() + 1200, pt:get_y())
    p.hero:attack_move(dest)
    M.fire('单位-接收命令', { unit = p.hero, cmd_type = 'attack_move', point = dest })
    local hits_before = z_unit.hits
    M.advance(0.35)
    assert(not p.hero:is_moving() and z_unit.hits > hits_before, 'A 地板遇敌时未自动停步开火')

    -- 4. 引擎原生普攻默认伤害应被拦截，避免与枪械伤害叠算
    local hp_before = z_unit:get_hp()
    p.hero:damage({ target = z_unit, type = '物理', damage = 999, common_attack = true })
    assert(z_unit:get_hp() == hp_before, '原生普攻默认伤害未被拦截，会造成双重伤害')
end

-- ============================================================================
-- 素材来源切换、灯光、换装
-- ============================================================================

CASES['素材可以整类换、单键换、关掉，换完立刻生效'] = function()
    require('configs.game_balance').debug_commands = true
    local M, State = raid({ assets = 'bound', players = 2 })
    local Assets = require('scripts.core.assets')
    local packs = M.packs
    local hero = State.players[1].hero
    local class = 'char_' .. State.players[1].class_id
    clear_zombies(State)
    local z = require('scripts.core.zombie_ai').spawn_one('walker', M.point(hero.pt.x + 900, hero.pt.y))
    assert(hero.model == packs.models.tactical[class] and z.model == packs.models.tactical.zombie_walker, '默认没有穿官方写实模型')

    M.chat('-assets models=cyber')
    assert(hero.model == packs.models.cyber[class] and z.model == packs.models.cyber.zombie_walker, '整类换模型没有立刻生效')
    M.chat('-assets models=off')
    assert(not rawget(hero, 'model') and not rawget(z, 'model'), '关掉后没有恢复物编原样')
    M.chat('-assets models=default')
    assert(hero.model == packs.models.tactical[class], '没有回到默认')

    assert(Assets.id('sfx', 'fire_akm') == packs.sfx.official.fire_akm)
    M.chat('-assets sfx.fire_akm=generated')
    assert(Assets.id('sfx', 'fire_akm') == packs.sfx.generated.fire_akm and Assets.id('sfx', 'fire_awm') == packs.sfx.official.fire_awm)
    M.chat('-assets sfx.fire_akm=140196')
    assert(Assets.id('sfx', 'fire_akm') == 140196)
    M.chat('-assets sfx=off')
    assert(Assets.id('sfx', 'fire_akm') == 140196 and Assets.id('sfx', 'fire_awm') == nil, '单键指定应当优先于整类')

    M.chat('-assets sfx.no_such_key=off')
    assert(said(M, '没有 no_such_key', 1))
    M.chat('-assets models=nope')
    assert(said(M, '可选', 1))
    M.chat('-assets')
    assert(said(M, '单位物编', 1) and not said(M, '单位物编', 2), '状态只该发给输入指令的人')
end

CASES['选中的一套缺某个键时借用默认顺序，自己填的编号优先'] = function()
    local M, State = raid({ assets = 'bound', bind = function(packs)
        packs.models.cyber.zombie_walker = nil
        package.preload['configs.asset_choice'] = function() return { models = 'cyber', ['vfx.explosion_frag'] = 104627 } end
        require('configs.editor_ids').sfx.fire_awm = 4242
    end })
    local Assets, packs = require('scripts.core.assets'), M.packs
    assert(State.players[1].hero.model == packs.models.cyber['char_' .. State.players[1].class_id], '没有读取工程里的选择')
    assert(Assets.id('models', 'zombie_walker') == packs.models.tactical.zombie_walker)
    assert(Assets.id('vfx', 'explosion_frag') == 104627 and Assets.id('sfx', 'fire_awm') == 4242)
end

CASES['爆炸和枪口会打出灯光，到点熄灭，数量有上限'] = function()
    for _, units in ipairs({ 'm', 'cm' }) do
        local M
        for name in next, package.loaded do
            if name:match('^scripts%.') or name:match('^configs%.') then
                package.loaded[name] = nil
            end
        end
        M = Mock.install({ players = 1, light_units = units })
        require('scripts.main')
        M.start()
        local FxLights, Config = require('scripts.core.fx_lights'), require('configs.vfx_lights')
        local cfg = Config.LIST.explosion_frag
        local handle = FxLights.spawn('explosion_frag', M.point(0, 0), {})
        local light = next(M.lights)
        assert(near(light.attrs.light_range, cfg.range * (units == 'm' and 0.01 or 1), 1e-6), '光源范围换算错了')
        assert(near(light.attrs.light_color_r, cfg.color[1] * (units == 'm' and 255 or 1), 1e-6), '颜色换算错了')
        local bright = light.attrs.light_intensity
        M.advance(cfg.time / 2)
        assert(light.attrs.light_intensity < bright, '爆闪没有衰减')
        M.advance(cfg.time)
        assert(next(M.lights) == nil, '灯没有熄灭')
        handle:remove()

        for i = 1, Config.budget * 2 do
            FxLights.spawn('explosion_frag', M.point(i, 0), { minor = i % 2 == 0 })
        end
        local lit = 0
        for _ in next, M.lights do lit = lit + 1 end
        assert(lit > Config.budget - Config.minor_room and lit <= Config.budget, '同屏灯光数量不对：' .. lit)
        FxLights.clear()
        assert(next(M.lights) == nil)
        require('scripts.core.assets').use('lights', 'off')
        assert(not FxLights.spawn('explosion_frag', M.point(0, 0), {}) and next(M.lights) == nil, '关掉后仍然点灯')
    end
end

CASES['物资箱和信标不会被攻击或引走感染者，工事照常挨打'] = function()
    local M, State = raid({ map = 1 })
    local found
    for _, u in Mock.sorted(M.units) do
        if u.key == M.packs.units.generated.loot_crate then
            found = u
            assert(u:has_state('无敌') and u:has_state('无法被攻击') and u:has_state('AI无视'))
        end
    end
    assert(found, '场上没有物资箱')
    assert(not State.players[1].hero:has_state('无敌'))
end

-- ============================================================================

local function rogue_raid(map)
    local M, state = raid({players=2, map=map, assets='bound', camp=function()
        assert(require('scripts.core.state').rogue_enabled)
    end})
    local sites = {}
    for _, site in ipairs(state.rogue_raid.sites) do sites[site.cfg.kind] = site end
    for _, p in ipairs(state.get_active_players()) do
        p.hold_fire = true
        p.bag_limit = 50
    end
    local function visit(obj, pid)
        state.players[pid or 1].hero:set_point(obj.point)
        M.key('F', pid or 1)
    end
    local function kill(u)
        state.players[1].hero:damage({target=u, type='真实', damage=1000000})
        assert(not u:is_alive())
    end
    return M, state, sites, visit, kill
end

CASES['肉鸽 · 实际钥匙、共享领取和搜索中断'] = function()
    local M, state, sites, visit, kill = rogue_raid(1)
    local key = sites.key
    visit(key.obj)
    assert(not key.done)
    kill(key.guard)
    assert(require('scripts.core.chest_spawner').can_open(key.cfg.lock_id))
    visit(key.obj, 2)
    assert(not key.reward)
    M.advance(1.5)
    for _, u in ipairs(key.enemies) do if u:is_alive() then kill(u) end end
    local chest = assert(key.reward)
    local p, q = state.players[1], state.players[2]
    visit(chest)
    visit(chest, 2)
    assert(chest.searcher == p and not q.channel)
    p.hero:set_point(M.point(-8000,-8000))
    M.advance(0.3)
    assert(not chest.searcher and not chest.chest.opened)
    p.bag_limit = #p.bag+1
    visit(chest)
    M.advance(4.3)
    assert(chest.chest.opened and not chest.gone and #chest.remaining > 0)
    local before, left = #q.bag, #chest.remaining
    visit(chest, 2)
    assert(chest.gone and #q.bag == before+left)
end

CASES['肉鸽 · 实验室、道具揭雾、隐藏头目与必红箱'] = function()
    local M, state, sites, visit, kill = rogue_raid(1)
    local lab, secret = sites.switch, sites.secret
    assert(not secret.obj and not secret.guard)
    visit(lab.obj)
    for i, node in ipairs(lab.nodes) do
        assert(node.visible)
        visit(node)
        assert(lab.progress == i)
    end
    assert(lab.done)
    visit(lab.reward)
    M.advance(4.3)
    local p = state.players[1]
    assert(p.bag[#p.bag].kind == 'trigger_item')
    local n = #p.bag
    M.chat('-use_secret ' .. n)
    -- 共鸣器震荡波击杀周围敌人可能同时发放补给，按实例检查消耗。
    assert(state.rogue_raid.revealed[secret.cfg.zone])
    for _,it in ipairs(p.bag) do assert(it.id~=secret.cfg.trigger_item_id) end
    assert(secret.obj.visible and secret.guard)
    kill(secret.guard)
    n=#p.bag+1
    visit(secret.reward)
    M.advance(4.8)
    local item = p.bag[n]
    assert(require('scripts.ui.item_info').of(item).rarity == 'red')
end

CASES['肉鸽 · 巢穴、诅咒确认和护送评级'] = function()
    local M, state, sites, visit, kill = rogue_raid(2)
    for _, node in ipairs(sites.nest.nodes) do kill(node.enemy) end
    local power = state.power_unlocked
    kill(sites.nest.guard)
    assert(state.power_unlocked == power)
    assert(sites.nest.reward)
    visit(sites.curse.obj)
    assert(not sites.curse.reward)
    visit(sites.curse.obj)
    assert(not sites.curse.reward)
    M.advance(2)
    for _, u in ipairs(sites.curse.enemies) do if u:is_alive() then kill(u) end end
    assert(sites.curse.reward)
    local escort = sites.escort
    visit(escort.obj)
    assert(escort.npc)
    escort.npc:set_hp(escort.cfg.hp*0.6)
    escort.npc:set_point(escort.dest)
    state.players[1].hero:set_point(escort.dest)
    M.advance(1.2)
    assert(escort.reward.chest.preset == 'tier4_purple')
end

CASES['肉鸽 · 坠机防守离开暂停、队友接力'] = function()
    local M, state, sites, visit = rogue_raid(3)
    local hold = sites.hold
    visit(hold.obj)
    M.advance(2.1)
    local elapsed = hold.elapsed
    assert(elapsed > 0)
    for _, p in ipairs(state.get_active_players()) do p.hero:set_point(M.point(-8000,-8000)) end
    M.advance(2)
    assert(hold.elapsed == elapsed)
    state.players[2].hero:set_point(hold.point)
    M.advance(hold.cfg.duration-elapsed+0.2)
    assert(hold.reward and hold.elapsed == hold.cfg.duration)
end

CASES['肉鸽 · 穿戴、配件容量、拆卸迁移和战斗属性'] = function()
    local M, state = rogue_raid(1)
    local p = state.players[1]
    local eq = require('scripts.core.rogue_equipment')
    local mods = require('scripts.core.attachment_and_class')
    local guns = require('configs.weapons')
    local function add(kind, id, rarity)
        local item = eq.item{type=kind,id=id,rarity=rarity}
        assert(require('scripts.core.inventory_system').add_item(p, item))
        return #p.bag
    end
    p.weapons = {{weapon_id='mp5k',mag=2},{weapon_id='hk416',mag=3}}
    p.active_slot = 1
    M.chat('-attach ' .. add('attachment','drive_chip','uncommon'))
    local a,b = p.weapons[1], p.weapons[2]
    assert(eq.count(a)==1 and eq.limit(a)==1)
    local index = add('attachment','fast_mag','uncommon')
    M.chat('-attach ' .. index)
    assert(p.bag[index] and eq.count(a)==1)
    M.key('Q')
    M.chat('-transfer 1')
    assert(eq.count(a)==0 and eq.count(b)==1)
    M.chat('-attach ' .. index)
    M.chat('-attach ' .. add('attachment','scope','epic'))
    M.chat('-attach ' .. add('attachment','compensator_heavy','rare'))
    assert(eq.count(b)==4)
    local function stats() return mods.calc_effective_gun(p,b,guns.get(b.weapon_id)) end
    local before = stats()
    M.chat('-detach core')
    assert(eq.count(b)==3 and stats().rpm < before.rpm)
    M.chat('-wear ' .. add('accessory','quick_gloves','rare'))
    assert(stats().reload_time < before.reload_time)
    M.chat('-unwear 1')
    assert(stats().reload_time == before.reload_time)
    for i=1,5 do M.chat('-wear ' .. add('accessory','core','red')) end
    assert(#p.rogue.accessories==4 and p.bag[#p.bag].kind=='accessory' and stats().split)
    M.chat('-wear_armor ' .. add('armor','vest','uncommon'))
    p.armor.durability=11
    M.chat('-wear_armor ' .. add('armor','plate','epic'))
    M.chat('-wear_armor ' .. #p.bag)
    assert(p.armor.durability==11)
    M.chat('-equip ' .. add('weapon','railgun','red'))
    local gun = p.weapons[p.active_slot]
    assert(gun.unique_id=='railgun' and eq.limit(gun)==4)
    M.chat('-gear')
end

CASES['肉鸽 · 快捷位上限、背包位置变化和实际使用'] = function()
    local M, state = rogue_raid(1)
    local p = state.players[1]
    local eq = require('scripts.core.rogue_equipment')
    local gear = require('configs.rogue_gear')
    local inv = require('scripts.core.inventory_system')
    p.bag = {}
    for i=1,5 do
        inv.add_item(p, {kind='consumable',id='bandage'})
        M.chat('-bind ' .. i)
    end
    for i=1,3 do
        inv.add_item(p, {kind='fort',id='claymore'})
        M.chat('-bind ' .. #p.bag)
    end
    assert(#p.rogue.bars.quick == 4 and #p.rogue.bars.buildslot == 2)
    M.chat('-drop 1')
    assert(not eq.shortcuts(p, gear.bars[1])[1])
    M.chat('-quick 4')
    M.advance(2.5)
    assert(#p.bag == 6 and not eq.shortcuts(p, gear.bars[1])[4])
    M.chat('-buildslot 2')
    M.advance(5)
    assert(#p.bag == 5 and not eq.shortcuts(p, gear.bars[2])[2])
    eq.start(p, 5)
    assert(p.rogue.capacity == 5)
    eq.start(p, 0)
    assert(p.rogue.capacity == 0)
end

CASES['肉鸽 · Tab 装备与 M 地图、护送失败'] = function()
    local M, state = raid({dynamic_ui=true, camp=function(m) m.chat('-rogue') end})
    local p = state.players[1]
    p.bag = {{kind='accessory', id='quick_gloves', owner_pid=p.player_id}}
    M.key('TAB')
    local view = require('scripts.ui.raid_bag').view(1)
    view.nodes.cell_1.click()
    view.nodes.act_1.click()
    assert(#p.bag==0 and #p.rogue.accessories==1)
    M.key('M')
    assert(require('scripts.ui.tac_map').view(1).open)
    M.key('M')
    for _, site in ipairs(state.rogue_raid.sites) do
        if site.cfg.kind == 'escort' then
            p.hero:set_point(site.point)
            M.key('F')
            p.hero:damage({target=site.npc, type='真实', damage=1000000})
            M.advance(1.2)
            assert(site.done and not site.reward and not site.destination.visible)
            return
        end
    end
    error('缺少护送事件')
end

CASES['肉鸽 · 显式布局与空配置'] = function()
    local cfg = require('configs.rogue_raid')
    local input = {{x=0,y=0},{x=10,y=20},{x=50,y=100}}
    local rules = {sites={},regular={},regular_count=0,supplies={}}
    local sites, boxes, rest = cfg.plan(input, rules)
    assert(#sites==0 and #boxes==0 and #rest==3)
    rules.sites={{kind='switch',count=1}}
    rules.regular={'tier2_green'}
    rules.regular_count=1
    sites, boxes, rest = cfg.plan(input, rules)
    assert(sites[1].anchor == input[3] and sites[1].nodes[1] == input[2])
    assert(boxes[1].preset=='tier2_green' and #rest==0 and #input==3)
    rules.regular={}
    assert(not pcall(cfg.plan,input,rules))
end

local function merchant_raid(dynamic)
    local M, state = raid({players=2, dynamic_ui=dynamic, assets='bound', camp=function(m)
        local cfg = require('configs.merchant').trial
        cfg.spawn_chance, cfg.duration_sec = 1, 8
        m.chat('-rogue')
        m.chat('-lock_loot')
    end})
    local shop = assert(state.rogue_raid.merchants[1])
    for _, p in ipairs(state.get_active_players()) do
        p.hold_fire = true
        p.hero:set_point(shop.point)
        p.hero:set_attr('最大生命',200)
        p.hero:set_hp(200)
        p.bag = {}
        M.key('F', p.player_id)
        assert(p.merchant_session and p.merchant_session.shop==shop)
    end
    return M, state, shop, state.players[1], state.players[2]
end

CASES['肉鸽 · 商人鲜血契约与共享库存'] = function()
    local M, state, shop, p, q = merchant_raid(true)
    local view = p.merchant_view
    assert(view and view.box.visible)
    view.goods[1].btn.click()
    assert(p.hero:get_hp()==200 and not shop.offers[1].sold)
    M.chat('-trade 1',2)
    view.confirm.btn.click()
    assert(p.hero:get_attr('最大生命')==140 and p.hero:get_hp()==140)
    assert(shop.offers[1].sold and #p.bag==1 and p.bag[1].owner_pid==1)
    M.chat('-confirm',2)
    assert(q.hero:get_hp()==200 and #q.bag==0)
    q.hero:set_hp(1)
    M.chat('-trade 2',2)
    M.chat('-confirm',2)
    assert(q.hero:get_hp()==1 and not shop.offers[2].sold)
    q.hero:set_hp(100)
    q.bag_limit=0
    M.chat('-confirm',2)
    assert(q.hero:get_hp()==100 and not shop.offers[2].sold)
    q.bag_limit=1
    M.chat('-confirm',2)
    assert(q.hero:get_hp()==65 and q.hero:get_attr('最大生命')==200 and q.bag[1].kind=='fort')
    assert(p.cash_earned==0 and q.cash_earned==0)
    M.advance(8.2)
    assert(shop.closed and shop.obj.gone and not view.box.visible and not q.merchant_session)
end

CASES['肉鸽 · 商人易物校验、满包交换和物品移位'] = function()
    local M, state, shop, p = merchant_raid(true)
    local e = require('scripts.core.economy')
    assert(e.calc_value({type='weapon',rarity='rare',slot_factor=1.5})==300)
    assert(e.calc_value({kind='weapon',id='m134_minigun',unique_id='railgun'})==2200)
    local a = {kind='weapon', id='scar_h', owner_pid=1, value=0}
    local b = {kind='weapon', id='m4a1', owner_pid=1, value=1}
    local low = {kind='weapon', id='mp5k', owner_pid=1, value=999999}
    local other = {kind='armor', id='crye_cpc_iv', owner_pid=2}
    p.bag, p.bag_limit = {a,b,low,other}, 4
    local function refuse(items)
        assert(not shop:trade(p,3,items,shop.revision))
        assert(not shop.offers[3].sold and #p.bag==4 and p.hero:get_hp()==200)
    end
    refuse({a})
    refuse({a,a})
    refuse({a,other})
    refuse({a,low})
    refuse({a,{kind='weapon',id='scar_h',owner_pid=1}})
    assert(not shop:trade(p,5,{b},shop.revision))
    assert(shop.offers[1].item.id~=shop.offers[5].item.id)
    local same = {kind='weapon', id=shop.offers[5].item.id, owner_pid=1}
    p.bag[1] = same
    assert(not shop:trade(p,5,{same,b},shop.revision))
    p.bag[1] = a
    local view = p.merchant_view
    view.goods[3].btn.click()
    view.items[1].btn.click()
    view.items[2].btn.click()
    p.bag[1],p.bag[3]=p.bag[3],p.bag[1]
    view.confirm.btn.click()
    assert(shop.offers[3].sold and #p.bag==3 and p.bag[1]==low and p.bag[2]==other)
    assert(p.bag[3]==shop.offers[3].item and p.hero:get_hp()==200)
end

CASES['肉鸽 · 商人刷新上限与过期报价'] = function()
    local M, state, shop, p, q = merchant_raid(false)
    M.chat('-trade 1',2)
    M.chat('-reroll')
    assert(p.hero:get_hp()==200)
    M.chat('-confirm')
    assert(shop.rerolls==1 and p.hero:get_hp()==160)
    M.chat('-confirm',2)
    assert(#q.bag==0 and q.hero:get_hp()==200 and not shop.offers[1].sold)
    M.chat('-reroll')
    M.chat('-confirm')
    assert(shop.rerolls==2 and p.hero:get_hp()==128)
    M.chat('-reroll')
    M.chat('-confirm')
    assert(shop.rerolls==2 and p.hero:get_hp()==128)
    M.chat('-trade 1')
    p.hero:set_point(M.point(-9000,-9000))
    M.chat('-confirm')
    assert(not p.merchant_session and p.hero:get_hp()==128 and #p.bag==0)
end

CASES['肉鸽 · 商人选址与单局无货币'] = function()
    local M, state, sites, visit, kill = rogue_raid(1)
    local merchant = require('scripts.core.merchant_spawner')
    local cfg={inventory={},spawn_chance=1,max_count=3,candidate_points={},announce_mode='hidden'}
    assert(#merchant.spawn(cfg)==0)
    cfg.candidate_points={M.point(1,1),M.point(2,2)}
    local shops = merchant.spawn(cfg)
    assert(#shops==2 and shops[1].point~=shops[2].point)
    shops[1]:advance(9999)
    assert(not shops[1].closed and #shops[1].offers==0)
    cfg.spawn_chance=0
    assert(#merchant.spawn(cfg)==0)
    cfg.inventory={{count=1,rarity='rare',cost={type='gold'}}}
    assert(not pcall(merchant.spawn,cfg))
    local p = state.players[1]
    local balance = p.profile.cash
    kill(sites.key.guard)
    p.pending_perks={'emergency_air_support'}
    M.chat('-pick 1')
    local contracts=require('scripts.core.contract_system')
    contracts.accept('fort_defense')
    for i=1,state.contracts.fort_defense.cfg.target_count do contracts.on_fort_deployed() end
    assert(state.contracts.fort_defense.completed and p.pending_perks)
    local ctx = require('scripts.core.loot_system').context(p)
    local roller = require('scripts.core.loot_roller')
    local rng = require('shared.scripts.world.prng').new(9)
    for i=1,300 do
        local drops = roller.roll_box({rng=rng, zone_id='red',theme='precinct',cache_tier=2},ctx)
        for _, drop in ipairs(drops) do assert(drop.kind~='valuable') end
    end
    assert(p.cash_earned==0 and state.players[2].cash_earned==0 and p.profile.cash==balance)
end

CASES['肉鸽 · 个人撤离、存档重读和下局共享解锁'] = function()
    local M, state, sites, visit, kill = rogue_raid(1)
    local p, mate = state.players[1], state.players[2]
    visit(sites.switch.obj)
    for _, node in ipairs(sites.switch.nodes) do visit(node) end
    visit(sites.switch.reward)
    M.advance(4.3)
    M.chat('-use_secret ' .. #p.bag)
    kill(sites.secret.guard)
    assert(p.rogue.run.bosses==1 and mate.rogue.run.bosses==0)
    assert(not state.rogue_raid.unlocked.hidden_boss)
    M.fire('玩家-离开游戏',{player=mate.player})
    assert(mate.result.points==0 and not mate.profile.roguelike)
    p.bag[#p.bag+1] = {kind='accessory', id='core'}
    p.bag[#p.bag+1] = {kind='accessory', id='core'}
    p.bag[#p.bag+1] = {kind='accessory', id='quick_gloves',owner_pid=2}
    p.hero.attrs['最大生命'],p.hero.hp=1e9,1e9
    goto_landmark(state,require('configs.map_zones').EXTRACTION_POINTS[1].point_key)
    M.key('X')
    M.advance(216)
    assert(p.extracted and p.result.saved and p.result.events==2)
    M.chat('-codex')
    assert(said(M, '重启深渊 1/1') and said(M,'分裂弹头'))
    require('scripts.core.raid_settlement').settle_player(p,true,10)
    local saved = require('scripts.meta.archive_system').load_profile(p.player)
    local record = saved.roguelike
    assert(record.maps['1'].clears==1 and record.codex['boss/tyrant'])
    assert(record.codex['accessory/core'] and not record.codex['accessory/quick_gloves'])
    assert(record.achievements.restart_abyss and record.achievements.hidden_boss and record.achievements.pierce_fog)
    local next_player={profile=saved, rogue={}}
    local unlocked=require('scripts.core.rogue_progress').begin({{profile={},rogue={}},next_player})
    local loot=require('scripts.core.loot_generator')
    for _, tier in ipairs({'legendary','red'}) do
        local drops=loot.generate{slots={{rarity=tier, chance=1, count=1, types={'accessory'}}},
            unlocked_achievements=unlocked, exclude_ids={'core'},rng=function() return 0 end}
        assert(drops[1].id==(tier=='red' and 'dominion' or 'capacitor'))
    end
    local cfg=require('configs.rogue_raid')
    local anchors={}
    for i=1,30 do anchors[i]={x=i,y=0} end
    local plans=cfg.plan(anchors,cfg,unlocked)
    assert(#plans==8 and plans[8].config.name=='终极信号塔')
    assert(plans[3].config.reward_item.id=='deep_beacon' and plans[6].config.trigger_item_id=='deep_beacon')
    assert(cfg.sites[6].trigger_item_id=='crimson_resonator')
end

CASES['肉鸽 · 超时不写入图鉴或成就'] = function()
    local M, state = rogue_raid(1)
    require('scripts.core.rogue_progress').complete(state.get_active_players(),'restart_abyss')
    state.elapsed_sec=state.deadline()-1
    M.advance(4)
    assert(state.ended)
    for _, p in Mock.sorted(state.players) do
        assert(p.settled and p.result.points==0 and p.result.discoveries==0 and not p.profile.roguelike)
    end
end

CASES['肉鸽 · 自定义守点配置、积分和跨局累计'] = function()
    local M,state=rogue_raid(1)
    local plan=require('scripts.core.evacuation_plan')
    local point={code='test',hold_seconds=50,waves={{at_sec=20,counts={walker=1}}}}
    local cfg={prep_seconds=3,hold_seconds={test=10},hold_radius=450,final_minimum={}}
    local result=plan.build(point,cfg)
    assert(result.waves[1].at_sec==4 and not result.waves[1].counts.tyrant)
    cfg.final_minimum={walker=3}
    assert(plan.build(point,cfg).waves[1].counts.walker==3 and point.waves[1].counts.walker==1)
    assert(not pcall(plan.build,point,{}))
    local progress=require('scripts.core.rogue_progress')
    local p={profile={},rogue={accessories={}},bag={{kind='accessory',id='core'}},weapons={}}
    local weights={clears=2,events=3,bosses=4,discoveries=5,difficulty_mult=2}
    for i=1,3 do
        progress.begin({p})
        progress.complete({p},'blood_moon')
        p.rogue.run.bosses=1
        local r=progress.finish(p,true,1,weights)
        assert(r.points==(i==1 and 28 or 18) and #r.unlocks==(i==3 and 1 or 0))
    end
    assert(p.profile.roguelike.points==64 and p.profile.roguelike.achievements.blood_moon)
    assert(not pcall(progress.finish,p,true,1,{}))
end

CASES['肉鸽 · 成就饰品的电弧冷却与炮台继承'] = function()
    local M,state=rogue_raid(1)
    clear_zombies(state)
    local p=state.players[1]
    local center=goto_landmark(state,'squad_spawn')
    p.rogue.accessories={{kind='accessory',id='capacitor'},{kind='accessory',id='dominion'}}
    local z=dummy(M,state,'walker',center:get_x()+500,center:get_y())
    local source=require('scripts.core.combat').source_of(p)
    local world=state.world
    local n=#world.queue
    world:hurt(z.entity,10,'electric',source)
    world:hurt(z.entity,10,'thermal',source)
    assert(#world.queue==n+1 and world.queue[n+1].id=='transformer_arc')
    M.advance(3.2)
    n=#world.queue
    world:hurt(z.entity,10,'cold',source)
    assert(#world.queue==n+1)
    clear_zombies(state)
    require('scripts.core.inventory_system').add_item(p,{kind='fort',id='turret_mg'})
    require('scripts.core.fortification_system').deploy_from_bag(p,'turret_mg')
    M.advance(4)
    local _, f=next(state.fortifications)
    assert(f,M.messages[#M.messages][2])
    p.weapons[p.active_slot].weapon_id='m2_flamethrower'
    local combat=require('scripts.core.combat')
    local apply,hits=combat.apply_on_hit,0
    combat.apply_on_hit=function(effect,pt,src,scale)
        if effect.stimulus=='thermal' and src.pdata==p then hits=hits+1 end
        apply(effect,pt,src,scale)
    end
    dummy(M,state,'walker',f.point:get_x()+95,f.point:get_y())
    M.advance(1)
    assert(hits>0, '炮台未继承火焰效果')
    local before=hits
    p.rogue.accessories={}
    M.advance(1)
    assert(hits==before)
end

CASES['肉鸽 · 阵亡无保底并保留已解锁记录'] = function()
    local M,state=rogue_raid(1)
    local p=state.players[1]
    p.profile.roguelike={codex={['accessory/core']=true},points=12,achievements={},counters={},maps={}}
    require('scripts.core.rogue_progress').mark(p,'hidden_boss')
    clear_zombies(state)
    p.armor=nil
    local _, biter=dummy(M,state,'walker',0,0)
    biter:damage({target=p.hero,damage=500,type='物理'})
    M.advance(40)
    assert(p.settled and p.result.points==0 and not state.ended)
    local saved=p.profile.roguelike
    assert(saved.points==12 and saved.codex['accessory/core'] and not saved.achievements.hidden_boss)
end

CASES['肉鸽 · 线索按距离分层且不提前揭雾'] = function()
    local M,state,sites,visit=rogue_raid(1)
    local lab=sites.switch
    local cfg=lab.cfg.clue
    local function move(pid,d)
        state.players[pid].hero:set_point(M.point(lab.point:get_x()+d,lab.point:get_y()))
    end
    move(1,cfg.far+1)
    move(2,cfg.far+1)
    M.advance(1)
    assert(not said(M,cfg.radio) and not lab.obj.visible)
    move(1,cfg.far)
    M.advance(1)
    assert(said(M,cfg.radio,1) and not said(M,cfg.radio,2) and not lab.obj.visible)
    move(1,cfg.near-1)
    M.advance(3)
    local n=0
    for _,msg in ipairs(M.messages) do if msg[2]:find(cfg.hint,1,true) then n=n+1 end end
    assert(n==1 and not lab.obj.visible and not sites.secret.obj)
    visit(lab.obj)
    assert(lab.obj.visible and lab.nodes[1].visible and not sites.secret.obj)
end

CASES['肉鸽 · 隐藏头目分阶段、预警躲避、狂暴与脱战'] = function()
    local M,state,sites,visit,kill=rogue_raid(1)
    local site,p=sites.secret,state.players[1]
    local cfg=site.cfg.encounter
    local function offset(d) return M.point(site.point:get_x()+d,site.point:get_y()) end
    for _,member in ipairs(state.get_active_players()) do
        member.hero.attrs['最大生命'],member.hero.hp=1e8,1e8
        member.hero:set_point(offset(cfg.radius+500))
    end
    p.bag={{kind='trigger_item',id=site.cfg.trigger_item_id,owner_pid=1}}
    M.chat('-use_secret 1')
    local u, fight=site.guard,site.fight
    local cap, attack=u:get_attr('最大生命'),u:get_attr('物理攻击')
    M.advance(1)
    assert(fight.phase==0)
    p.hero:set_point(offset(450))
    M.advance(1)
    assert(fight.phase==1 and said(M,cfg.phases[1].hint))
    u:set_hp(cap*cfg.phases[2].hp)
    M.advance(1)
    assert(fight.phase==2 and fight.target)
    local oil=false
    for _,patch in ipairs(state.world.patches) do
        if patch.medium=='oil' and not patch.gone then oil=true end
    end
    assert(oil)
    local mark=fight.target
    p.hero:set_point(offset(1500))
    M.advance(cfg.phases[2].charge.delay)
    assert(not fight.target and u:get_point():get_distance_with(mark)<1)
    assert(p.hero:get_point():get_distance_with(mark)>cfg.phases[2].charge.radius)
    M.advance(cfg.phases[2].charge.interval-cfg.phases[2].charge.delay)
    assert(fight.target)
    p.hero:set_point(fight.target)
    p.armor=nil
    local hp=p.hero:get_hp()
    M.advance(cfg.phases[2].charge.delay)
    assert(p.hero:get_hp()<hp and not fight.target)
    u:set_hp(cap*0.2)
    M.advance(1)
    assert(fight.phase==3 and u:get_attr('物理攻击')==attack)
    M.advance(cfg.phases[3].enrage.delay)
    assert(u:get_attr('物理攻击')>attack)
    p.hero:set_point(offset(cfg.radius+100))
    M.advance(1)
    assert(fight.phase==0 and u:get_hp()==cap and u:get_attr('物理攻击')==attack and not site.reward)
    p.hero:set_point(site.point)
    M.advance(1)
    assert(fight.phase==1)
    kill(u)
    local reward=site.reward
    M.advance(3)
    assert(reward and reward==site.reward and p.rogue.run.events==1 and p.rogue.run.bosses==1)
end

CASES['肉鸽 · 头目配置空阶段及非法参数'] = function()
    Mock.install({players=1})
    local validate=require('scripts.core.boss_encounter').validate
    validate({radius=500,phases={}})
    validate({radius=800,phases={{hp=1,hint='开始'},{hp=0.4,hint='增援'}}})
    assert(not pcall(validate,{radius=500,phases={{hp=1,hint='a'},{hp=1,hint='b'}}}))
    assert(not pcall(validate,{radius=500,phases={{hp=1,hint='a',hazard={medium='unknown'}}}}))
    assert(not pcall(validate,{radius=0,phases={}}))
end

CASES['肉鸽 · 金枪换装、低血增伤和油面点燃'] = function()
    local M,state=rogue_raid(1)
    local p=state.players[1]
    local eq=require('scripts.core.rogue_equipment')
    local inv=require('scripts.core.inventory_system')
    local mods=require('scripts.core.attachment_and_class')
    local guns=require('configs.weapons')
    local function equip(id)
        assert(inv.add_item(p,eq.item{type='weapon',id=id,rarity='legendary'}))
        M.chat('-equip '..#p.bag)
        local slot=p.weapons[p.active_slot]
        assert(slot.unique_id==id and eq.limit(slot)==4)
        return slot
    end
    clear_zombies(state)
    local pt=goto_landmark(state,'squad_spawn')
    local ak=equip('thunder_ak')
    local function damage()
        return mods.calc_effective_gun(p,ak,guns.get(ak.weapon_id)).damage
    end
    local base=damage()
    p.rogue.accessories={{kind='accessory',id='berserker'}}
    p.hero.attrs['最大生命']=1000
    p.hero.hp=900
    assert(near(damage(),base*1.06))
    p.hero.hp=100
    assert(near(damage(),base*1.42))
    p.hero.hp=1000
    local gun=equip('hellfire')
    assert(p.bag[#p.bag].unique_id=='thunder_ak')
    local x,y=pt:get_x()+150,pt:get_y()
    dummy(M,state,'walker',x,y)
    local oil=state.world:spill('oil',x,y,120)
    p.hold_fire=false
    M.advance(0.5)
    local burning=false
    state.world:each_patch(x,y,0,function(patch)
        if patch.medium=='fire' and patch.source.pdata==p then burning=true end
    end)
    assert(gun.mag<guns.get(gun.weapon_id).mag_size and oil.gone and burning)
    assert(not guns.get(gun.weapon_id).on_hit)
end

CASES['肉鸽 · 雷霆概率边界、弹射上限与导电'] = function()
    local M,state=rogue_raid(1)
    clear_zombies(state)
    local pt=goto_landmark(state,'squad_spawn')
    local combat=require('scripts.core.combat')
    local effect=require('configs.rogue_gear').weapons.thunder_ak.on_hit
    local source=combat.source_of(state.players[1])
    local targets={}
    for i=1,6 do targets[i]=dummy(M,state,'walker',pt:get_x()+i*70,pt:get_y()) end
    M.advance(0.3)
    local points={}
    local stimulate=state.world.stimulate
    state.world.stimulate=function(world,kind,x,y,...)
        if kind=='electric' then points[#points+1]=x end
        return stimulate(world,kind,x,y,...)
    end
    local function fire(n)
        combat.gun_effect(effect,targets[1],targets[1].unit:get_point(),source,1,function() return n end)
    end
    fire(0.2)
    assert(#points==0)
    fire(0.19)
    assert(#points==4 and targets[1].unit:get_hp()<100000)
    for i=2,#points do assert(points[i]~=points[i-1]) end
    assert(not pcall(fire,1))
end

CASES['肉鸽 · 八把独特枪与十六饰品、冻结融甲和天雷'] = function()
    local M,state=rogue_raid(1)
    local gear=require('configs.rogue_gear')
    local eq=require('scripts.core.rogue_equipment')
    local combat=require('scripts.core.combat')
    local effects=require('scripts.core.rogue_effects')
    local p=state.players[1]
    local source=combat.source_of(p)
    for _, group in ipairs({'weapons','accessories'}) do
        local count=0
        for id,c in Mock.sorted(gear[group]) do
            local kind=group=='weapons' and 'weapon' or 'accessory'
            local item=eq.item{type=kind,id=id,rarity=c.rarity}
            assert(require('scripts.ui.item_info').of(item).name==c.name)
            local found=false
            for _,drop in ipairs(require('configs.loot_tables').items) do
                if id==drop.id and kind==drop.type then found=true end
            end
            assert(id=='blood_banner' and not found or id~='blood_banner' and found)
            count=count+1
        end
        assert(count==(group=='weapons' and 8 or 17))
    end
    clear_zombies(state)
    local pt=goto_landmark(state,'squad_spawn')
    local z,u=dummy(M,state,'riot',pt:get_x()+180,pt:get_y())
    M.advance(0.3)
    local function hit(id) combat.gun_effect(gear.weapons[id].on_hit,z,u:get_point(),source,1) end
    local armor=z.armor
    hit('acid_twins')
    assert(z.armor<armor)
    for i=1,4 do hit('frost') end
    assert(z.fragile_mult==1.35 and z.stunned_until>0)
    local old=u:get_hp()
    effects.on_kill(gear.weapons.judgement.kill,u:get_point(),source)
    assert(u:get_hp()<old)
    local calls=0
    local shove=state.world.shove
    state.world.shove=function(world,e,...)
        if e==z.entity then calls=calls+1 end
        shove(world,e,...)
    end
    hit('shock')
    assert(calls>0)
    local before=calls
    effects.on_kill(gear.weapons.void_rifle.kill,pt,source,function() return 0.3 end)
    M.advance(0.4)
    assert(calls==before)
    effects.on_kill(gear.weapons.void_rifle.kill,pt,source,function() return 0 end)
    M.advance(0.4)
    assert(calls>before)
end

CASES['肉鸽 · 沙漏恢复速度、不死之心只复活一次'] = function()
    local M,state=rogue_raid(1)
    local p=state.players[1]
    p.armor=nil
    p.hero.attrs['最大生命'],p.hero.hp=1000,100
    p.rogue.accessories={{kind='accessory',id='hourglass'},{kind='accessory',id='heart'}}
    local z,u=dummy(M,state,'walker',0,0)
    u:set_attr('攻击间隔',1)
    M.advance(1.1)
    assert(z.warp==0.2 and u:get_attr('攻击间隔')==5)
    M.advance(4.1)
    assert(not z.warp and u:get_attr('攻击间隔')==1)
    local function fatal() u:damage({target=p.hero,damage=5000,type='物理'}) end
    fatal()
    assert(p.hero.hp==1000 and not p.downed and p.rogue.revived)
    fatal()
    assert(p.hero.hp==1000)
    M.advance(3.2)
    fatal()
    assert(p.downed)
end

CASES['肉鸽 · 四种地域剧本与两间道具密室'] = function()
    local M,state,sites,visit,kill=rogue_raid(1)
    local config=require('configs.rogue_raid')
    local locks={}
    local ridge=config.for_map(1,'ridge')
    assert(ridge.sites[6].name=='雪崩暴君' and ridge.sites[3].reward_item.id=='weather_box')
    for _,key in ipairs({1,2,3,'mountain'}) do
        local rules=config.for_map(key,key)
        local hidden=rules.sites[6]
        assert(not locks[hidden.lock_id] and hidden.trigger_item_id==rules.sites[3].reward_item.id)
        locks[hidden.lock_id]=true
        require('scripts.core.boss_encounter').validate(hidden.encounter)
    end
    local p=state.players[1]
    for _,id in ipairs({'infrared','passcard'}) do
        local room=assert(state.rogue_raid.rooms[id])
        assert(not room.obj)
        p.bag={{kind='trigger_item',id=id,owner_pid=1}}
        M.chat('-use_secret 1')
        assert(room.guard and room.obj.visible and state.rogue_raid.revealed[room.cfg.zone])
        kill(room.guard)
        assert(room.reward and room.reward.chest.preset==room.cfg.preset)
        visit(room.reward)
        M.advance(5)
        local found=false
        for _,obj in ipairs(require('scripts.core.airdrop_and_crates').list()) do
            if obj.stream==room.stream..'/next' then found=obj.chest.preset==room.cfg.next_preset end
        end
        assert(found)
    end
    assert(p.rogue.shield_until==state.players[2].rogue.shield_until and p.rogue.shield_until>0)
end

CASES['肉鸽 · 程序化装备品质、元素、词条与实例保留'] = function()
    local M,s=rogue_raid(1)
    local p=s.players[1]
    local gen=require('scripts.core.loot_generator')
    local roll=require('scripts.core.affix_generator').generate
    local cfg=require('configs.rogue_affixes')
    local eq=require('scripts.core.rogue_equipment')
    local inv=require('scripts.core.inventory_system')
    local rng=require('shared.scripts.world.prng').new(814)
    local elements={}
    for _,kind in ipairs({'armor','weapon'}) do
        for _,tier in ipairs({'common','uncommon','rare','epic'}) do
            local rule=cfg.tiers[tier]
            for i=1,80 do
                local d=gen.generate{slots={{rarity=tier,types={kind},count=1,chance=1}},rng=rng}[1]
                local item=eq.item(d)
                local mod=assert(item.mod)
                assert(#mod.names>=rule.min and #mod.names<=rule.max and (mod.element~=nil)==(rule.scale~=nil))
                local n=0
                for _ in next,mod.values do n=n+1 end
                assert(n==#mod.names)
                if mod.element then elements[mod.element]=true end
                assert(require('scripts.ui.item_info').of(item).rarity==tier)
            end
        end
    end
    for _,e in ipairs(cfg.elements) do assert(elements[e.id]) end
    assert(not pcall(roll,'armor','epic',function() return 1 end))
    assert(not pcall(roll,'armor','epic',nil,{tiers=cfg.tiers,armor={}}))
    local mod=roll('weapon','epic',function() return 0 end)
    local item=eq.item{type='weapon',id='hk416',rarity='epic',mod=mod}
    inv.add_item(p,item)
    M.chat('-equip '..#p.bag)
    local gun=p.weapons[p.active_slot]
    local w=require('configs.weapons').get(gun.weapon_id)
    local eff=require('scripts.core.attachment_and_class').calc_effective_gun(p,gun,w)
    assert(gun.mod==mod and eff.damage>w.damage and eff.armor_pen>w.armor_pen)
    inv.add_item(p,eq.item{type='weapon',id='hellfire',rarity='legendary'})
    M.chat('-equip '..#p.bag)
    assert(p.bag[#p.bag].mod==mod)
    M.chat('-equip '..#p.bag)
    assert(p.weapons[p.active_slot].mod==mod)
    local armor=roll('armor','rare',function() return 0.2 end)
    inv.add_item(p,eq.item{type='armor',id='iotv_iii',rarity='rare',mod=armor})
    for _=1,3 do M.chat('-wear_armor '..#p.bag) end
    assert(p.armor.mod==armor and armor.channel=='thermal')
end

CASES['肉鸽 · 撤离明暗事件、隐藏击杀与首次图鉴计分'] = function()
    local M,s=rogue_raid(1)
    local progress=require('scripts.core.rogue_progress')
    local p=s.players[1]
    p.bag={{kind='weapon',id='hk416'},{kind='weapon',id='akm',unique_id='thunder_ak'},
        {kind='accessory',id='core'},{kind='accessory',id='core'}}
    progress.complete({p})
    progress.complete({p},'hidden_boss',true)
    p.rogue.run.bosses,p.rogue.run.hidden_bosses=3,1
    local first=progress.finish(p,true,1)
    assert(first.points==200+60+120+250+30+60+120 and first.by_rarity.red==1)
    progress.begin({p})
    assert(progress.finish(p,true,2).points==270)
    assert(progress.finish(p,false,3).points==0 and p.profile.roguelike.points==first.points+270)
end

CASES['肉鸽 · 营地训练、兑换、存档回滚与战地大背包'] = function()
    local growth
    local M,s=raid{players=2,assets='bound',dynamic_ui=true,camp=function(m,state)
        m.chat('-rogue')
        local p=state.players[1]
        growth=require('scripts.meta.rogue_growth')
        -- 模拟成长上线前已经有积分和图鉴的存档。
        p.profile.roguelike={points=5000,maps={},codex={},achievements={},counters={}}
        m.chat('-growth')
        press(1,'tab_chars')
        press(1,'group_2')
        assert(lobby(1).shown[1].where=='chars.starter')
        assert(p.profile.roguelike.starters==nil)
        m.chat('-starter 5')
        m.chat('-starter 5')
        m.chat('-role engineer')
        m.chat('-train')
        m.chat('-train')
        m.chat('-train')
        m.chat('-train')
        m.chat('-explore clue')
        m.chat('-explore search')
        local r=p.profile.roguelike
        assert(r.points==1800 and r.explore=='search' and r.levels.engineer==3)
        local archive=require('scripts.meta.archive_system')
        local save=archive.save_profile
        archive.save_profile=function() return false end
        assert(not growth.change(p,'starter','2'))
        archive.save_profile=save
        local loaded=archive.load_profile(p.player).roguelike
        assert(loaded.points==1800 and loaded.starter==5 and p.profile.roguelike==r)
        assert(not growth.change(state.players[2],'role','medic'))
        require('configs.game_balance').debug_commands=true
        m.chat('-mock_pay field_pack')
        m.chat('-mock_pay field_pack')
    end}
    local p,q=s.players[1],s.players[2]
    assert(p.rogue.capacity==5 and q.rogue.capacity==4 and p.bag_limit==q.bag_limit+4)
    assert(p.class_id=='engineer' and p.growth.engineering==0.15 and p.growth.search==0.10 and not p.growth.clue)
    assert(p.weapons[1].weapon_id=='usps_tactical' and p.weapons[1].attachments.optic=='iron_sight')
    assert(q.weapons[1].weapon_id=='glock19' and not q.weapons[2])
    p.rogue.accessories={{kind='accessory',id='core'}}
    local old=p.profile.roguelike.points
    growth.prepare(p,require('scripts.core.weapon_system'),require('scripts.core.armor_system'))
    require('scripts.core.rogue_equipment').start(p)
    assert(#p.rogue.accessories==0 and p.profile.roguelike.points==old)
end

CASES['肉鸽 · 探索压力渐增，撤离和头目不减量'] = function()
    local _,s=rogue_raid(1)
    local z=require('scripts.core.zombie_ai')
    local ramp=s.rogue_raid.rules.exploration_ramp
    local function wave(t)
        s.elapsed_sec=t
        assert(#z.expand_counts({tyrant=1})==1)
        return #z.expand_counts({walker=100})
    end
    local early,mid,late=wave(0),wave(ramp.seconds/2),wave(ramp.seconds)
    assert(early<mid and mid<late and late==wave(ramp.seconds*2))
    s.extraction.active=true
    assert(wave(0)==late)
    s.players[2].downed=true
    assert(wave(0)==late)
    s.players[2].alive=false
    assert(wave(0)<late)
    s.rogue_raid.rules.scale_by_survivors=false
    assert(wave(0)==late)
end

CASES['肉鸽 · 共享枪弹随领取者发放且备用枪不吞装备'] = function()
    local M,s,_,visit=rogue_raid(1)
    local p,q=s.players[1],s.players[2]
    local box
    for _,obj in ipairs(s.rogue_raid.objects) do if obj.chest and not obj.chest.lock_id then box=obj break end end
    local id='akm'
    local kind=require('configs.weapons').get(id).ammo_type
    local amount=require('configs.loot_and_contracts').AMMO[kind].pack_amount
    box.remaining={{kind='weapon',id=id},{kind='weapon',id=id}}
    p.bag_limit=#p.bag+1
    visit(box)
    assert(p.ammo[kind]==amount and (q.ammo[kind] or 0)==0)
    visit(box,2)
    assert(q.ammo[kind]==amount and box.gone)
    local w=require('scripts.core.weapon_system')
    p.weapons[1].mag=0
    p.ammo[require('configs.weapons').get(p.weapons[1].weapon_id).ammo_type]=0
    w.start_reload(p)
    assert(p.active_slot==3)
    M.chat('-equip '..#p.bag)
    assert(p.active_slot==2 and p.weapons[2].weapon_id==id and p.weapons[3].unlimited)
    assert(p.ammo[kind]==amount)
end

CASES['肉鸽 · 破甲击退中连锁击杀不会访问已移除目标'] = function()
    local M,s=rogue_raid(1)
    clear_zombies(s)
    local p=s.players[1]
    local pt=p.hero:get_point()
    local _,a=dummy(M,s,'walker',pt.x+50,pt.y)
    local _,b=dummy(M,s,'walker',pt.x+80,pt.y)
    p.armor.durability=1
    p.armor.mod={values={shock={radius=500,push=450}}}
    local hits=0
    s.world.shove=function()
        hits=hits+1
        s.zombies[b:get_id()]=nil
        b:remove()
    end
    a:damage({target=p.hero,type='物理',damage=50,common_attack=true})
    assert(hits==1 and p.armor.durability==0)
end

CASES['肉鸽 · 载具常驻、全清终局尸潮解锁猩红收容仓与浴血战旗'] = function()
    local M,s=rogue_raid(1)
    local p=s.players[1]
    p.hero.attrs['最大生命'],p.hero.hp=1e9,1e9
    local ecfg=require('configs.map_zones').EXTRACTION_POINTS[1]
    local center=goto_landmark(s,ecfg.point_key)
    M.key('X')
    M.advance(2.6)
    local ext=s.extraction
    M.advance(ext.stage_left_sec+0.5)
    assert(ext.stage=='hold' and ext.duration==180)
    -- 撤离点 180 秒结束时刷出最后一大波，载具落地后原地待命不离场
    local far=require('scripts.core.city').landmark_point('extract_helipad')
    M.advance(179)
    -- 提前走到登机圈外，验证载具常驻不会 25 秒飞走
    p.hero:set_point(far)
    M.advance(2)
    assert(ext.stage=='boarding' and not ext.all_waves_sent, '终局大潮不应在载具落地的同一秒刷出')
    M.advance(ext.point_cfg.final_wave.delay + 1)
    assert(ext.all_waves_sent, '落地延迟后终局大潮没有刷出')
    M.advance(40)
    assert(ext.active and ext.stage=='boarding' and not p.extracted, 'stay_open 载具不应超时离场')
    -- 彻底清光所有撤离尸潮怪物（等待分帧队列刷完并清零）
    for _=1,30 do
        clear_zombies(s)
        M.advance(1)
        if ext.horde_cleared then break end
    end
    assert(ext.horde_cleared and p.rogue.run.pending.horde_clear, '全清撤离尸潮未触发成就')
    assert(said(M, '[系统] 成就解锁【尸潮终结者】'), '未弹出系统成就公告')
    -- 验证浴血战旗按周围活怪数增伤（且不在普通红箱池）
    clear_zombies(s)
    local eq=require('scripts.core.rogue_equipment')
    local banner=eq.item{type='accessory',id='blood_banner',rarity='red'}
    banner.owner_pid=p.player_id
    p.bag[#p.bag+1]=banner
    assert(eq.wear(p,#p.bag))
    local slot=p.weapons[p.active_slot]
    local base={damage=100,rpm=300,range=1000,reload_time=2,spread_deg=2,crit_chance=0,armor_pen=0}
    eq.apply(p,slot,base,0)
    local pt2=p.hero:get_point()
    for i=1,10 do dummy(M,s,'walker',pt2.x+100+i*10,pt2.y) end
    local boosted={damage=100,rpm=300,range=1000,reload_time=2,spread_deg=2,crit_chance=0,armor_pen=0}
    eq.apply(p,slot,boosted,0)
    assert(math.abs(boosted.damage-base.damage*1.16)<0.01, '浴血战旗未按周围怪物数正确增伤')
    -- 随后走回登机圈撤离入档
    p.hero:set_point(center)
    M.advance(2)
    assert(p.extracted)
    local saved=require('scripts.meta.archive_system').load_profile(p.player)
    assert(saved.roguelike and saved.roguelike.achievements.horde_clear)
end

CASES['肉鸽 · 右键智能交互与底部操作栏按钮'] = function()
    local M,s=rogue_raid(1)
    local p=s.players[1]
    local Hotkeys=require('scripts.input.hotkeys')
    -- 1. 右键点远处的撤离点：挂起自动呼救，走进范围后进入 2.5s 防误触读条
    local ecfg=require('configs.map_zones').EXTRACTION_POINTS[1]
    local center=require('scripts.core.city').landmark_point(ecfg.point_key)
    assert(Hotkeys.right_click(p, center))
    assert(p.pending_interact and p.pending_interact.kind=='extract')
    p.hero:set_point(center)
    M.advance(0.3)
    assert(not s.extraction.active and p.busy_action=='call_extract', '右键撤离点应先读条防误触')
    -- 读条期间右键空地应立即取消呼救
    Hotkeys.right_click(p, y3.point.create(center:get_x()+2000, center:get_y()+2000, 0))
    M.advance(0.2)
    assert(not s.extraction.active and not p.busy_action, '右键移动应取消撤离读条')
    -- 再次右键撤离点并等满 2.5 秒读条后正式启动撤离
    assert(Hotkeys.right_click(p, center))
    M.advance(2.6)
    assert(s.extraction.active and s.extraction.point_cfg.id==1, '读条完成后未启动撤离')
    -- 2. 底部操作栏按钮点击切枪与换弹
    p.weapons[2]={weapon_id='akm',mag=30,attachments={}}
    assert(Hotkeys.trigger_action(p, 'Q'))
    assert(p.active_slot==2, '点击切枪动作未切换武器')
end

local name = ...
if not name then
    return table.concat(NAMES, '\n')
end
Mock.bind_assets() -- 默认是跑过 objects 的工程，raid() 会按用例要求重新绑定
CASES[name]()
return 'ok'
