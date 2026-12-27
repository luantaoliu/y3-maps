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
    if opts.assets then
        local ids = require('configs.editor_ids')
        local n = 900
        for _, cat in ipairs({ 'units', 'models', 'props', 'projectiles', 'vfx', 'sfx' }) do
            for k, v in Mock.sorted(ids[cat]) do
                n = n + 1
                if opts.assets == 'bound' then
                    ids[cat][k] = v == 0 and n or v
                elseif k ~= 'survivor_hero' then
                    ids[cat][k] = 0
                end
            end
        end
    end
    local M = Mock.install({ players = opts.players or 1, saves = opts.saves })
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
local function extraction_flow(map, exit_id)
    local M, State = raid({ map = map, players = 2 })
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
    if State.current_map_cfg.rules.require_power_key then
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
    assert(ext.active and ext.point_cfg.id == exit_id and ext.stage == 'prep', '呼救没有进入布防阶段')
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
    assert(p.profile.raids_won == 1 and p.profile.raids_played == 1)
    assert(said(M, 'SEED: 582914'), '战报没有写种子')
end

for _, e in ipairs({ { 1, 1 }, { 1, 2 }, { 1, 3 }, { 1, 4 }, { 2, 2 }, { 2, 3 }, { 3, 4 } }) do
    CASES[string.format('撤离全流程_图%d_%d号点', e[1], e[2])] = function()
        extraction_flow(e[1], e[2])
    end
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
    assert(City.block_at(p.x, p.y).district == water.district, '积水不在码头片区')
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
    assert(Gen.fingerprint(City.layout) == Gen.fingerprint(Gen.generate(blocks, 582914)), '-seed 没有重现城市')
    assert(Gen.fingerprint(City.layout) ~= Gen.fingerprint(Gen.generate(blocks, 582915)))
    M.advance(1)
    local shown = false
    for _, text in Mock.sorted(M.ui) do
        shown = shown or text:find('582914', 1, true) ~= nil
    end
    assert(shown, '界面上没有显示种子')
    assert(State.current_map_id == 1)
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
    local M = Mock.install({players = 2})
    require('scripts.main')
    local State = require('scripts.core.state')
    M.start()
    M.advance(90)
    assert(not State.started and M.ui_visible['1:deadzone_lobby'])
    local p, q = State.players[1], State.players[2]
    p.profile.map_extracts['1'] = 2
    q.profile.map_extracts['1'] = 1
    M.chat('-map 2')
    assert(State.current_map_id == 1)
    M.click_ui('deadzone_lobby.page_deploy.btn_map_2', 1)
    assert(State.current_map_id == 1)
    q.profile.map_extracts['1'] = 2
    M.chat('-ready', 2)
    M.click_ui('deadzone_lobby.page_deploy.btn_map_2', 1)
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
    local u = M.create_unit(M.players[1],ids.units.survivor_hero,M.point(0,0),0)
    ids.camp_hero_id=u.id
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
    for name,id in pairs(art) do assert(images[id], '缺少大厅贴图 ' .. name) end
    find('角色背包').parent.click()
    assert(find('阵地工兵').parent.click)
    find('官方商城').parent.click()
    find('工事快装弹箱').parent.click()
    assert(find('工事快装弹箱   /').parent.visible)
    assert(find('暂未上架').parent.enabled == false)
    find('出征选图').parent.click()
    assert(find('准备出发').color == '14212B')
    assert(find('滨海都会').swallow == false)
    assert(find('图1 撤离 0/2').parent.click)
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
    find('生命 ')
    find('M 路线')
    local p = S.players[1]
    p.extracted = true
    require('scripts.meta.archive_system').settle_player(p,true,1)
    require('scripts.core.squad_rescue').check_match_end()
    assert(find('撤离成功').parent.visible)
    find('档案已写入')
    M.advance(6)
    assert(not M.finished and not M.restarted)
    find('返回营地').parent.click()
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
    assert(profile.version == 5 and profile.cash >= 777 and #profile.stash_items == 1, '升级丢了进度 ' .. profile.version .. ' ' .. profile.cash .. ' ' .. #profile.stash_items)
    assert(profile.first_clears['1'] and not profile.first_clears['2'], '首通记录折算错误')
end

CASES['大厅UI准备发车与整备期权限'] = function()
    math.randomseed(1)
    local M = Mock.install({ players = 2 })
    require('scripts.main')
    local State = require('scripts.core.state')
    M.start()
    local p1, p2 = State.players[1], State.players[2]
    assert(M.ui_visible['1:deadzone_lobby'] == true, '开局未显示大厅界面')

    p1.profile.cash = 10000
    M.click_ui('deadzone_lobby.page_talents.btn_talent_vitality', 1)
    assert(p1.profile.talents.vitality == 1, '点击天赋按钮未升级')

    M.click_ui('deadzone_lobby.btn_ready', 1)
    assert(not State.started, '单人准备不应直接发车')
    M.click_ui('deadzone_lobby.btn_ready', 2)
    assert(State.started, '全员准备后未立即发车')
    assert(M.ui_visible['1:deadzone_lobby'] == false, '发车后未隐藏大厅界面')

    local cash_before = p1.profile.cash
    M.chat('-talent vitality', 1)
    M.chat('-buy_bag assault_pack', 1)
    M.chat('-unlock_gun m4a1', 1)
    assert(p1.profile.cash == cash_before and p1.profile.talents.vitality == 1, '局内不应允许调用整备期养成指令')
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

local name = ...
if not name then
    return table.concat(NAMES, '\n')
end
CASES[name]()
return 'ok'
