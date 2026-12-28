--[[
    胜率压测模型：一局 = 搜刮 → 布防 → 逐秒守点 → 登机
    ================================================================
    城市、箱子、出货、尸潮构成、人数与难度缩放、护甲公式、软上限全部调用游戏自己的代码，
    这里只补上「玩家会怎么打」。这部分假设集中写在 PLAYSTYLE，改动会影响所有城市，
    调平衡请改 configs/，不要改它。

    由 tools/sim_playtest.py 调用：simulate{ map, players, profile, seed, exit, overtime, log }
]]

require('tools.y3_mock').install({ players = 0 })

local ROSTER     = require('configs.maps_roster')
local Balance    = require('configs.game_balance')
local Weapons    = require('configs.weapons')
local Zombies    = require('configs.zombies')
local Forts      = require('configs.fortifications')
local Gear       = require('configs.armor_and_throwables')
local Loot       = require('configs.loot_and_contracts')
local Laws       = require('configs.world_laws')
local Props      = require('configs.street_props')
local MapZones   = require('configs.map_zones')
local Meta       = require('configs.meta_unlocks')
local Modes      = require('configs.modes_and_perks')
local Modules    = require('configs.comfort_modules')
local Depth      = require('configs.tactical_depth')
local Flow       = require('configs.survival_flow')
local Prng       = require('shared.scripts.world.prng')
local State      = require('scripts.core.state')
local City       = require('scripts.core.city')
local Tuning     = require('scripts.core.tuning')
local Roller     = require('scripts.core.loot_roller')
local ZombieAI   = require('scripts.core.zombie_ai')
local Extraction = require('scripts.core.extraction_system')
local Crates     = require('scripts.core.airdrop_and_crates')
local Defense    = require('scripts.core.defense')
local Director   = require('scripts.core.horde_director')

-- ============================================================================
-- 玩家水平假设（三档画像共用，只随每局状态浮动）
-- ============================================================================
local PLAYSTYLE = {
    accuracy     = 0.72,            -- 理论持续输出里真正打在身上的比例：转火、走位、遮挡
    form         = { 0.43, 1.92 },  -- 每局临场状态
    bite_sec     = 1.4,             -- 感染者两次撕咬的间隔
    max_biters   = 5,               -- 一名队员身边最多挤下几只
    contact      = 0.34,            -- 有枪线、会后退时，实际被咬中的比例
    wall_leak    = 0.10,            -- 防线完好时仍会漏进来的比例
    wall_front   = 7,               -- 每件工事同时被几只围攻
    turret_uptime = 0.72,
    crowd_hits   = 5,               -- 一次爆炸平均命中几只
    engage       = 0.75,            -- 通常在射程的几成处开火（再受昼夜视野限制）
    repair_every = 12,              -- 有人腾得出手时，几秒修一次墙
    device_at    = 8,               -- 贴脸感染者达到几只时启用撤离点机关
    react_every  = 9,               -- 平均几秒能找到一次引爆环境物件的机会
    crates_each  = 8,               -- 每人搜几箱后去撤离
    provoke      = { 0.15, 0.75 },  -- 搜刮时，听见动静的感染者里真正追上来的比例
    crate_travel = 80,              -- 箱子之间赶路与观察的秒数
}

-- 三档画像。起装按进入该城市的常见进度给：全部是营地里用局内赚来的美元能买到的东西，
-- carry 是出发前顺手带的工事。付费档在此之上加模块、加强道具和大背包。
local STARTER = {
    [1] = { gun = 'mp5k', armor = 'police_vest', bag = 'canvas_sling' },
    [2] = { gun = 'akm',  armor = 'kevlar_ii',   bag = 'assault_pack', carry = { 'wall_riot' } },
    [3] = { gun = 'm4a1', armor = 'iotv_iii',    bag = 'assault_pack', carry = { 'wall_riot', 'ammo_box' } },
}
local PROFILES = {
    zero = { modules = 0 },
    some = { modules = 2 },
    full = { modules = #Modules.ORDER, bag = 'engineer_ruck', boosters = Gear.CAMP_SHOP.booster_limit },
}

-- ============================================================================
-- 随机与小工具
-- ============================================================================

local rng
local function roll()
    return rng:int(0, 999999) / 1000000
end
local function between(a, b)
    return a + (b - a) * roll()
end

local cities = {}  -- 同一批种子复用，生成一次即可
local CITY_POOL = 24

local function enter_city(map_id, seed)
    local cfg = ROSTER.get(map_id)
    State.current_map_id, State.current_map_cfg, State.difficulty_cfg = map_id, cfg, cfg.difficulty
    State.phase, State.game_mode_id, State.game_mode_cfg = 'day', 'standard', Modes.MODES.standard
    local key = map_id * 1000 + seed % CITY_POOL
    local c = cities[key]
    if not c then
        City.generate(cfg, 100000 + (key * 7919) % 900000)
        c = { layout = City.layout, props = City.props }
        cities[key] = c
    end
    City.map_cfg, City.layout, City.props = cfg, c.layout, c.props
    State.active_mutators = {}
    local pool = {}
    for i, id in ipairs(cfg.difficulty.mutator_pool) do
        pool[i] = id
    end
    for _ = 1, math.min(cfg.difficulty.mutator_count, #pool) do
        State.active_mutators[table.remove(pool, rng:int(1, #pool))] = true
    end
    return cfg
end

-- ============================================================================
-- 小队
-- ============================================================================

local function new_player(i, map_id, profile, modules)
    local s = STARTER[map_id]
    local bag = Meta.get_backpack(profile.bag or s.bag)
    local p = {
        id = i, hp = Balance.PLAYER.base_max_hp, alive = true, busy = 0, bleed = 0,
        gun = Weapons.get(s.gun), armor = Gear.get_armor(s.armor), boosters = {}, booster_count = 0,
        ammo = {}, meds = { 45 }, plates = 0, repair_kits = 0, grenades = { frag_grenade = 1, flashbang = 1 }, filters = 0,
        forts = { 'wall_riot' }, value = 0, pity = 0, slots = bag.slots, revives = 0, bandage_revive = true,
    }
    for _, id in ipairs(modules) do
        p.boosters[id] = true
    end
    local shelf = {}
    for id in y3.util.sortPairs(Gear.CAMP_SHOP.boosters) do
        shelf[#shelf + 1] = id
    end
    for _, id in ipairs(profile.pick or rng:shuffle(shelf)) do
        if p.booster_count >= (profile.boosters or 0) then
            break
        end
        p.boosters[id], p.booster_count = true, p.booster_count + 1
        local b = Gear.CAMP_SHOP.boosters[id]
        p.revives = p.revives + (b.self_revive or 0)
        for _, fid in ipairs(b.grant_forts or {}) do
            p.forts[#p.forts + 1] = fid
        end
    end
    for _, fid in ipairs(s.carry or {}) do
        p.forts[#p.forts + 1] = fid
    end
    p.durability = p.armor.max_durability
    for id, n in next, Balance.PLAYER.starter_ammo do
        p.ammo[id] = n
    end
    local own = p.gun.ammo_type
    p.ammo[own] = p.ammo[own] + Loot.AMMO[own].pack_amount * 3
    if Tuning.flag(p, 'full_start_ammo') then
        p.ammo[own] = math.floor(Loot.AMMO[own].max_carry * Tuning.final(p, 'ammo_cap'))
    end
    return p
end

local function kit(p, id)
    return p.boosters[id] and Gear.CAMP_SHOP.boosters[id] or {}
end

---手里这把枪的持续输出、每秒耗弹和穿甲
local function firepower(p, gun)
    local shot = gun.damage * (gun.pellets or 1) * (1 + (gun.crit_chance or 0) * ((gun.crit_mult or 1.5) - 1))
    local reload = gun.reload_time * Tuning.final(p, 'reload', kit(p, 'adrenaline_shot').reload_speed)
    local cycle = gun.mag_size * 60 / gun.rpm + reload
    local spread = 1 + ((gun.pierce or 1) - 1) * 0.25
    return gun.mag_size * shot / cycle * spread, gun.mag_size / cycle,
        math.min(0.95, gun.armor_pen + Tuning.sum(p, 'pen_add') + (kit(p, 'ap_ammo_kit').armor_pen_add or 0))
end

local function gun_score(p, gun)
    return (firepower(p, gun))
end

local function pick_up(p, d)
    if d.kind == 'ammo' then
        local cap = Loot.AMMO[d.id].max_carry * Tuning.final(p, 'ammo_cap')
        p.ammo[d.id] = math.min(cap, (p.ammo[d.id] or 0) + d.amount)
    elseif d.kind == 'throwable' then
        p.grenades[d.id] = (p.grenades[d.id] or 0) + d.amount
    elseif d.kind == 'weapon' then
        local gun = Weapons.get(d.id)
        -- 换枪前先看有没有够打几匣的子弹
        if gun_score(p, gun) > gun_score(p, p.gun) and (p.ammo[gun.ammo_type] or 0) >= gun.mag_size * 2 then
            p.gun = gun
        elseif p.slots > 0 then
            p.slots, p.value = p.slots - 1, p.value + d.value
        end
    elseif d.kind == 'armor' then
        local a = Gear.get_armor(d.id)
        if a.damage_reduce > p.armor.damage_reduce then
            p.armor, p.durability = a, a.max_durability
        end
    elseif d.kind == 'consumable' then
        local c = Loot.CONSUMABLES[d.id]
        if c.heal then
            p.meds[#p.meds + 1] = c.heal
        elseif c.armor_repair then
            p.plates = p.plates + 1
        elseif c.repair then
            p.repair_kits = p.repair_kits + 1
        end
    elseif d.kind == 'gadget' then
        if Depth.get_gadget(d.id).effect == 'filter' then
            p.filters = p.filters + 1
        elseif Depth.get_gadget(d.id).effect == 'air_strike' then
            State.air_strikes = State.air_strikes + 1
        end
    elseif p.slots > 0 then
        p.slots = p.slots - 1
        if d.kind == 'fort' then
            p.forts[#p.forts + 1] = d.id
        else
            p.value = p.value + d.value
        end
    end
end

-- ============================================================================
-- 战斗：逐秒推演
-- ============================================================================

local function alive_players(squad)
    local up, downed = {}, {}
    for _, p in ipairs(squad) do
        if p.alive then
            local list = p.bleed > 0 and downed or up
            list[#list + 1] = p
        end
    end
    return up, downed
end

---小队从多远开始有效射击：射程、昼夜视野、微光模块里取最紧的一个
local function engage_range(squad, night)
    local sum, n = 0, 0
    local sight = night and Balance.VISION.night or Balance.VISION.day
    for _, p in ipairs(squad) do
        if p.alive then
            local see = Tuning.flag(p, 'lowlight') and math.max(sight, Balance.VISION.dusk) or sight
            sum, n = sum + math.min(p.gun.range * PLAYSTYLE.engage, see), n + 1
        end
    end
    return n > 0 and sum / n or 0
end

---把刷怪队列换算成两个时刻：进入火力范围 at、贴到防线 touch
local function arrivals_of(squad, queue, start, dist, night)
    local list, reach = {}, engage_range(squad, night)
    for i, ztype in ipairs(queue) do
        local z = Zombies.LIST[ROSTER.resolve_monster(State.current_map_cfg, ztype)]
        local speed = z.move_speed * (night and Zombies.NIGHT_BUFF.speed_mult or 1) * State.mutator_mult('zombie_speed_mult')
        local born = start + i / 27
        list[#list + 1] = { at = born + math.max(0, dist - reach) / speed, touch = born + dist / speed, z = z }
    end
    return list
end

local function unit_hp(z)
    local s = Zombies.get_scaling(State.human_count)
    return z.hp * (z.is_boss and s.boss_hp_mult or s.hp_mult) * State.difficulty_cfg.zombie_hp_mult
end

local function hurt_player(p, amount)
    if p.durability > 0 then
        local absorbed = amount * p.armor.damage_reduce
        p.durability = p.durability - absorbed
        amount = amount - absorbed
    end
    p.hp = p.hp - amount
end

---@param squad table[]
---@param waves table[] { at, touch, z } 抵达表
---@param site table { duration, walls, turrets, emps, kits, reactions, device, night, form, fog, log }
---@return boolean survived
local function fight(squad, waves, site)
    table.sort(waves, function(a, b)
        return a.at < b.at
    end)
    local active, order = {}, {}   -- 类型 -> { z, n, hp }
    local total, next_i, react_at, nade_at, stun_until, repair_at = 0, 1, 4, 3, 0, 0
    local device, device_until = site.device, 0
    local env_self = State.current_map_cfg.sensitivity.env_self
    local coordination = State.current_map_cfg.sensitivity.coordination
    local dmg_mult = State.difficulty_cfg.zombie_dmg_mult * (site.night and Zombies.NIGHT_BUFF.dmg_mult or 1)

    local function strike(damage, targets, pen, elite_mult)
        -- 平摊到在场目标，剩余血量归整成存活数
        local hit_n = math.min(targets, total)
        if hit_n <= 0 then
            return
        end
        for _, id in ipairs(order) do
            local g = active[id]
            if g.n > 0 then
                local share = g.n / total * hit_n
                local dealt = Zombies.apply_armor(damage, g.z.armor or 0, pen) * share
                if (g.z.is_special or g.z.is_boss) and elite_mult then
                    dealt = dealt * elite_mult
                end
                g.pool = math.max(0, g.pool - dealt)
            end
        end
    end
    local function recount()
        local burst_kills = 0
        total = 0
        for _, id in ipairs(order) do
            local g = active[id]
            local left = math.ceil(g.pool / g.unit - 1e-6)
            if left < g.n and g.z.payload then
                burst_kills = burst_kills + g.n - left
            end
            g.n = left
            total = total + left
        end
        return burst_kills
    end

    for t = 1, 2000 do
        while waves[next_i] and waves[next_i].at <= t and total < Balance.ZOMBIE_DIRECTOR.alive_cap do
            local z = waves[next_i].z
            local g = active[z.id]
            if not g then
                g = { z = z, n = 0, pool = 0, unit = unit_hp(z), touch = {}, reached = 0, near = 0 }
                active[z.id] = g
                order[#order + 1] = z.id
            end
            local w = waves[next_i]
            g.touch[#g.touch + 1] = t + w.touch - w.at  -- 满员排队的会晚到
            g.n, g.pool, total, next_i = g.n + 1, g.pool + g.unit, total + 1, next_i + 1
        end
        if site.duration and t >= site.duration or not site.duration and total == 0 and not waves[next_i] then
            return true, t
        end
        local up, downed = alive_players(squad)
        if #up == 0 then
            return false, t
        end

        -- 枪械：按目标平均护甲结算
        for _, p in ipairs(up) do
            if p.busy > 0 then
                p.busy = p.busy - 1
            elseif total > 0 then
                local gun = p.gun
                if (p.ammo[gun.ammo_type] or 0) <= 0 then
                    gun = Weapons.get(Balance.PLAYER.backup_sidearm)
                end
                local dps, rounds, pen = firepower(p, gun)
                strike(dps * PLAYSTYLE.accuracy * site.form, 1, pen, kit(p, 'ap_ammo_kit').special_mult)
                if gun == p.gun then
                    p.ammo[gun.ammo_type] = p.ammo[gun.ammo_type] - rounds
                end
            end
        end
        -- 炮台
        for _, f in ipairs(site.turrets) do
            if f.hp > 0 and f.ammo > 0 and total > 0 then
                strike(f.dps * PLAYSTYLE.turret_uptime, 1, f.cfg.armor_pen or 0.2)
                f.ammo = f.ammo - f.cfg.rpm / 60
            end
        end
        -- 投掷物、空袭与环境连锁
        if total >= 8 and t >= nade_at then
            for _, p in ipairs(up) do
                if (p.grenades.frag_grenade or 0) > 0 and t >= nade_at then
                    p.grenades.frag_grenade = p.grenades.frag_grenade - 1
                    strike(Laws.bursts.frag.waves[1].power, PLAYSTYLE.crowd_hits, 0.35)
                    nade_at = t + 5
                elseif (p.grenades.molotov or 0) > 0 and t >= nade_at then
                    p.grenades.molotov = p.grenades.molotov - 1
                    strike(Laws.media.fire.emits.power * 10, PLAYSTYLE.crowd_hits, 0.7)
                    nade_at = t + 5
                end
            end
            if State.air_strikes > 0 and total >= 16 and t >= nade_at then
                State.air_strikes = State.air_strikes - 1
                strike(Laws.bursts.strafe_round.waves[1].power * 2, 12, 0.5)
                nade_at = t + 5
            end
        end
        if total >= 6 and site.reactions[1] and t >= react_at then
            local r = table.remove(site.reactions)
            react_at = t + math.floor(PLAYSTYLE.react_every * between(0.5, 1.6))
            strike(r.power, PLAYSTYLE.crowd_hits, 0.6)
            if roll() < 0.35 then
                local victim = up[rng:int(1, #up)]
                hurt_player(victim, r.squad * env_self * Tuning.final(victim, 'env_self'))
            end
        end
        local popped = recount()
        if popped > 0 then
            -- 自爆类死在同伴堆里会炸到自己人，也会震到防线
            strike(Laws.bursts.boomer_blast.waves[1].power, popped * 2, 0.5)
            for _ = 1, popped do
                local w = site.walls[1]
                if w and roll() < 0.35 then
                    w.hp = w.hp - Laws.bursts.boomer_blast.waves[1].by_team.fort * State.current_map_cfg.sensitivity.env_fort
                end
            end
            recount()
        end

        -- 冲在前面的先倒下，剩下已到达的才算贴脸
        local near = 0
        for _, id in ipairs(order) do
            local g = active[id]
            while g.touch[g.reached + 1] and g.touch[g.reached + 1] <= t do
                g.reached = g.reached + 1
            end
            g.near = math.max(0, math.min(g.n, g.reached - (#g.touch - g.n)))
            near = near + g.near
        end
        -- 震撼弹打断，烟雾弹遮蔽，电磁塔周期性麻痹
        if near >= #up * 3 and t >= stun_until then
            for _, p in ipairs(up) do
                for _, id in ipairs({ 'flashbang', 'smoke_grenade' }) do
                    if (p.grenades[id] or 0) > 0 and t >= stun_until then
                        p.grenades[id] = p.grenades[id] - 1
                        local cfg = Gear.get_throwable(id)
                        stun_until = t + (cfg.stun_duration or cfg.duration * 0.5)
                    end
                end
            end
        end
        local calm = t < stun_until and 0.35 or 1
        for _, e in ipairs(site.emps or {}) do
            if e.hp > 0 then
                calm = calm * (1 - 0.6 * e.cfg.stun_sec / e.cfg.pulse_interval)
            end
        end
        -- 撤离点机关
        if device and near >= PLAYSTYLE.device_at * #up / 2 then
            if device.kind == 'strike' then
                local b = Laws.bursts[device.burst]
                strike(b.waves[1].power * Laws.stimuli[b.waves[1].kind].harm, total * 0.35, 0.6)
            end
            device_until, device = t + (device.duration or 0), nil
        end
        if t < device_until then
            local d = site.device
            if d.heal then
                for _, p in ipairs(up) do
                    p.hp = math.min(Balance.PLAYER.base_max_hp, p.hp + d.heal)
                end
            elseif d.damage and up[1].ammo[d.ammo] >= d.ammo_cost then
                up[1].ammo[d.ammo] = up[1].ammo[d.ammo] - d.ammo_cost
                strike(d.damage * PLAYSTYLE.accuracy, d.targets, d.pen)
            end
        end

        -- 防线吃伤害
        local wall_n, worst = 0, nil
        for i = #site.walls, 1, -1 do
            if site.walls[i].hp <= 0 then
                table.remove(site.walls, i)
            else
                wall_n = wall_n + 1
                if not worst or site.walls[i].hp / site.walls[i].max < worst.hp / worst.max then
                    worst = site.walls[i]
                end
            end
        end
        local held = wall_n > 0 and math.min(near * (1 - PLAYSTYLE.wall_leak), wall_n * PLAYSTYLE.wall_front) or 0
        local avg_dmg, avg_wall, cleave, biters = 0, 0, 0, 0
        for _, id in ipairs(order) do
            local g = active[id]
            if g.near > 0 then
                -- 跑得比人慢的容易甩开，跑得快的甩不掉
                local chase = (g.z.move_speed / Balance.PLAYER.base_move_speed) ^ 1.5
                avg_dmg = avg_dmg + g.z.attack_dmg * chase * g.near / near
                avg_wall = avg_wall + g.z.attack_dmg * (g.z.wall_dmg_mult or 1) * g.near / near
                local ab = g.z.ability
                if ab and ab.fort_damage then
                    avg_wall = avg_wall + ab.fort_damage / ab.cooldown * PLAYSTYLE.bite_sec * g.near / near
                    if wall_n > 0 then
                        -- 撞墙的横扫半径有限，守墙的人多数时候退得开
                        cleave = cleave + ab.player_damage / ab.cooldown * g.near * PLAYSTYLE.contact
                    end
                end
            end
        end
        if held > 0 then
            local per_wall = held * avg_wall * dmg_mult * calm / PLAYSTYLE.bite_sec / wall_n
            for _, w in ipairs(site.walls) do
                w.hp = w.hp - per_wall
            end
        end
        if worst and worst.hp > 0 and worst.hp < worst.max * 0.6 and t >= repair_at then
            for _, p in ipairs(up) do
                if p.busy <= 0 and t >= repair_at and p.hp > Balance.PLAYER.base_max_hp * 0.4 then
                    local amount = worst.cfg.repair_hp or 500
                    if (site.kits or 0) > 0 then
                        site.kits, amount = site.kits - 1, Loot.CONSUMABLES.repair_kit.repair
                    end
                    worst.hp = math.min(worst.max, worst.hp + amount)
                    p.busy, repair_at = 2, t + PLAYSTYLE.repair_every
                end
            end
        end

        if cleave > 0 then
            for _, p in ipairs(up) do
                hurt_player(p, cleave * dmg_mult * calm)
            end
        end

        -- 漏进来的咬人
        biters = math.min(#up * PLAYSTYLE.max_biters, near - held)
        if biters > 0 then
            local base_speed = Balance.PLAYER.base_move_speed
            for _, p in ipairs(up) do
                local nimble = Tuning.cap('move', (base_speed + Tuning.sum(p, 'move_add') + (kit(p, 'adrenaline_shot').move_bonus or 0)) / base_speed)
                -- 移速越快、武器越压得住，越不容易被贴身
                -- 被围得越紧越难脱身
                local contact = PLAYSTYLE.contact * calm * (0.4 + 0.6 * biters / #up / PLAYSTYLE.max_biters) / nimble / nimble / site.form
                hurt_player(p, biters / #up * avg_dmg * dmg_mult / PLAYSTYLE.bite_sec * contact)
            end
        end
        local hunters = active.hunter and active.hunter.near or 0
        if hunters > 0 and roll() < math.min(0.5, hunters * 0.05 * (1 + coordination)) then
            local victim = up[rng:int(1, #up)]
            hurt_player(victim, Zombies.LIST.hunter.ability.bonus_damage * dmg_mult)
            victim.busy = math.max(victim.busy, 2)
        end
        if site.fog and site.fog(t) then
            for _, p in ipairs(up) do
                p.hp = p.hp - State.current_map_cfg.rules.toxic_dps * (kit(p, 'hazmat_kit').toxic_dmg_mult or 1)
            end
        end

        -- 倒地、用药、急救
        for _, p in ipairs(up) do
            if p.hp <= 0 then
                if p.revives > 0 then
                    p.revives, p.hp = p.revives - 1, Balance.PLAYER.base_max_hp * Balance.PLAYER.self_revive_hp_ratio
                else
                    p.bleed = Balance.PLAYER.downed_bleed_seconds
                    p.hp = 1
                end
            elseif p.busy <= 0 and p.hp < Balance.PLAYER.base_max_hp * 0.5 and #p.meds > 0 and biters < #up * 4 then
                p.hp = math.min(Balance.PLAYER.base_max_hp, p.hp + table.remove(p.meds))
                p.busy = 2
            elseif p.busy <= 0 and p.durability <= 0 and p.plates > 0 then
                p.plates, p.durability = p.plates - 1, Balance.INTERACTION.armor_plate_repair
                p.busy = 2
            end
        end
        up = alive_players(squad)
        for _, d in ipairs(downed) do
            d.bleed = d.bleed - (biters > 2 and 2 or 1)
            local medic
            for _, p in ipairs(up) do
                if p.busy <= 0 and not medic then
                    medic = p
                end
            end
            if medic and roll() < 0.30 then
                medic.busy = math.ceil(Balance.PLAYER.revive_duration * Tuning.final(medic, 'interact'))
                d.bleed, d.hp = 0, Balance.PLAYER.base_max_hp * Balance.PLAYER.revive_hp_ratio
            elseif #squad == 1 and d.bandage_revive and d.bleed <= Balance.PLAYER.downed_bleed_seconds - Balance.PLAYER.solo_rescue_sec then
                d.bandage_revive = false
                d.bleed, d.hp = 0, Balance.PLAYER.base_max_hp * 0.35
            elseif d.bleed <= 0 then
                d.alive = false
            end
        end
        if #squad == 1 and squad[1].bleed > 0 and squad[1].bandage_revive then
            -- 单人自救期间算作仍在场，下一秒继续
            squad[1].bandage_revive = false
            squad[1].bleed, squad[1].hp = 0, Balance.PLAYER.base_max_hp * 0.35
        end
        if site.log and t % 30 == 0 then
            site.log(string.format('    %3d 秒：在场 %d 只，防线 %d 件，站着 %d 人', t, total, wall_n, #up))
        end
    end
    return true, 2000
end

-- ============================================================================
-- 听觉引怪：枪声半径 × 城市听觉 × 模块，圈里的游荡感染者会赶来
-- ============================================================================

local function lured(squad, night)
    local s = State.current_map_cfg.sensitivity
    local director = Balance.ZOMBIE_DIRECTOR
    local loudest = 0
    for _, p in ipairs(squad) do
        if p.alive then
            loudest = math.max(loudest, p.gun.noise_radius * Tuning.final(p, 'noise'))
        end
    end
    local reach = loudest * s.hearing * (night and Zombies.NIGHT_BUFF.hearing_mult or 1) + s.scream_radius * 0.5
    local side = City.layout.width * City.layout.cell
    local density = (director.ambient_cap_base + State.human_count * director.ambient_cap_per_player) / (side * side)
    return density * math.pi * reach * reach
end

local function ambient_pack(count, zone)
    local pool, queue = MapZones.ZONES[zone].spawn_pool, {}
    local entries = {}
    for ztype, weight in y3.util.sortPairs(pool) do
        entries[#entries + 1] = { ztype, weight }
    end
    for i = 1, math.floor(count + roll()) do
        queue[i] = (rng:weighted(entries))
    end
    return queue
end

---这段路上导演派来的小股和尸潮，节奏与 horde_director 相同，按时间摊开到达
---@return table[] waves, number next_rush, integer rushes
local function directed(squad, from, to, next_rush, night)
    local d, waves = Flow.director, {}
    local function add(counts, at)
        for _, a in ipairs(arrivals_of(squad, ZombieAI.expand_counts(Director.scaled(counts, State.human_count)), at, 1500, night)) do
            waves[#waves + 1] = a
        end
    end
    local quiet = d.rush_sec + d.relax_sec
    local cycle = (d.build_min + d.build_max) / 2 + quiet
    local span = math.max(0, to - math.max(from, d.grace_sec))
    for _ = 1, math.floor(span * (1 - quiet / cycle) / d.group_every + roll()) do
        add(d.group, between(0, span))
    end
    local rushes = 0
    while next_rush <= to do
        rushes = rushes + 1
        add(night and d.rush_night or d.rush, math.max(0, next_rush - from))
        next_rush = next_rush + quiet + between(d.build_min, d.build_max)
    end
    return waves, next_rush, rushes
end

---撤进安全屋：领补给、关门回血
local function rest(squad)
    local cfg = Flow.safehouse
    for _, p in ipairs(squad) do
        if p.alive and p.bleed <= 0 then
            local id = p.gun.ammo_type
            local cap = Loot.AMMO[id].max_carry * Tuning.final(p, 'ammo_cap')
            p.ammo[id] = math.min(cap, (p.ammo[id] or 0) + cap * cfg.ammo_ratio)
            p.meds[#p.meds + 1] = Loot.CONSUMABLES[cfg.medical].heal
            p.durability = math.max(p.durability, p.armor.max_durability * cfg.armor_ratio)
            p.hp = math.max(p.hp, Balance.PLAYER.base_max_hp * cfg.heal_cap)
        end
    end
end

-- ============================================================================
-- 整局
-- ============================================================================

---一个爆发能打出的总伤害：自身冲击 + 介质持续伤害 + 介质被点着后的二次爆发，全部顺着世界法则数据递推
---@return number power, number squad_power
local function burst_value(name, depth)
    local b, sum, own = Laws.bursts[name], 0, 0
    for _, w in ipairs(b.waves or {}) do
        local harm = Laws.stimuli[w.kind].harm
        sum = sum + w.power * harm
        own = own + (w.by_team and w.by_team.squad or w.power) * harm
    end
    for _, spill in ipairs(b.spills or {}) do
        local medium, best, best_own = Laws.media[spill.medium], 0, 0
        if medium.emits then
            best = medium.emits.power * Laws.stimuli[medium.emits.kind].harm * 6
        end
        for _, rule in y3.util.sortPairs(medium.on) do
            if rule.burst and depth > 0 then
                local p, o = burst_value(rule.burst, depth - 1)
                if p > best then
                    best, best_own = p, o
                end
            end
        end
        sum, own = sum + best, own + best_own
    end
    return sum, own
end

local function reactions_near(point, radius)
    local list = {}
    for _, p in ipairs(City.props) do
        local dx, dy = p.x - point.x, p.y - point.y
        local payload = Props.get(p.id).payload
        if payload and dx * dx + dy * dy <= radius * radius then
            local power, squad_power = 0, 0
            for _, rule in y3.util.sortPairs(payload) do
                local sum, own = burst_value(rule.burst, 2)
                if sum > power then
                    power, squad_power = sum, own
                end
            end
            if power > 0 then
                list[#list + 1] = { power = power, squad = squad_power }
            end
        end
    end
    return rng:shuffle(list)
end

---@param spec table { map, players, profile, seed, exit?, overtime?, log? }
---@return boolean win, number cash_each, number reds, number survivors
local function simulate(spec)
    rng = Prng.new(Prng.hash(spec.seed, 'playtest'))
    local say = spec.log or function() end
    State.human_count, State.air_strikes = spec.players, 0
    local cfg = enter_city(spec.map, spec.seed)
    local profile = PROFILES[spec.profile]
    local owned, pool = {}, {}
    for i, id in ipairs(Modules.ORDER) do
        pool[i] = id
    end
    for i = 1, profile.modules do
        owned[i] = table.remove(pool, rng:int(1, #pool))
    end
    owned = profile.fixed or owned  -- 单项分析时指定模块
    local squad = {}
    for i = 1, spec.players do
        squad[i] = new_player(i, spec.map, profile, owned)
    end
    local form = between(PLAYSTYLE.form[1], PLAYSTYLE.form[2])
    say(string.format('=== %s · %d 人 · %s · 模块 %s ===', cfg.name, spec.players, spec.profile, #owned > 0 and table.concat(owned, ' ') or '无'))

    -- 搜刮：由低危到高危逐箱推进
    local rank = {}
    for i, zone in ipairs(cfg.zones_enabled) do
        rank[zone] = i
    end
    local boxes = City.pick_crates(rng:fork('anchors'), Crates.crate_quota(cfg, spec.players))
    table.sort(boxes, function(a, b)
        if a.zone ~= b.zone then
            return rank[a.zone] < rank[b.zone]
        end
        return a.x + a.y * 1.01 < b.x + b.y * 1.01
    end)
    local want = math.min(#boxes, PLAYSTYLE.crates_each * spec.players)
    local clock, reds, fog_time = 60, 0, 0
    local met, rests = clock, #City.layout.safehouses - 1
    local next_rush = Flow.director.grace_sec + between(Flow.director.build_min, Flow.director.build_max)
    for n = 1, want do
        local box = boxes[math.ceil(n * #boxes / want)]
        local up = alive_players(squad)
        if #up == 0 then
            return false, 0, reds, 0
        end
        local p = up[(n - 1) % #up + 1]
        local calibers = {}
        for _, a in ipairs(up) do
            calibers[a.gun.ammo_type] = true
        end
        local drops, high = Roller.roll(rng, box.zone, box.theme, {
            map_cfg = cfg, luck = 1, red_mult = cfg.difficulty.red_mult * State.mutator_mult('red_bonus'),
            value_mult = cfg.rules.loot_value_mult * cfg.difficulty.loot_mult * State.mutator_mult('loot_bonus'),
            ammo_mult = cfg.sensitivity.loose_ammo * State.mutator_mult('ammo_drop_mult') * Tuning.mult(p, 'crate_ammo'),
            calibers = calibers, pity = p.pity,
        })
        p.pity = high and 0 or p.pity + 1
        for _, d in ipairs(drops) do
            reds = reds + (d.red and 1 or 0)
            pick_up(p, d)
        end
        if box.district == cfg.rules.fog_district then
            fog_time = fog_time + PLAYSTYLE.crate_travel / #up
        end
        clock = clock + (Loot.ZONE_LOOT_TABLES[box.zone].search_time * Tuning.final(p, 'interact') + PLAYSTYLE.crate_travel) / #up
        -- 每人轮过一箱，遭遇一次附近的感染者
        if n % spec.players == 0 then
            local night = clock >= cfg.rules.night_start_sec
            local queue = ambient_pack(lured(squad, night) * between(PLAYSTYLE.provoke[1], PLAYSTYLE.provoke[2]), box.zone)
            local sent, rushes
            sent, next_rush, rushes = directed(squad, met, clock, next_rush, night)
            met = clock
            for _, a in ipairs(arrivals_of(squad, queue, 0, 900, night)) do
                sent[#sent + 1] = a
            end
            local ok = fight(squad, sent, { walls = {}, turrets = {}, reactions = {}, night = night, form = form })
            if not ok then
                say('搜刮途中全灭')
                return false, 0, reds, 0
            end
            for _, a in ipairs(squad) do
                a.hp = a.alive and a.bleed <= 0 and math.max(a.hp, Balance.PLAYER.base_max_hp * 0.6) or a.hp
            end
            if rushes > 0 then
                for _, a in ipairs(squad) do
                    local id = a.gun.ammo_type
                    local cap = Loot.AMMO[id].max_carry * Tuning.final(a, 'ammo_cap')
                    a.ammo[id] = math.min(cap, (a.ammo[id] or 0) + cap * Flow.director.spoils.ammo * rushes)
                end
            end
            if rests > 0 and n >= spec.players * 2 then
                rests = rests - 1
                rest(squad)
            end
        end
    end
    -- 三号图先杀守门暴君
    local night = clock >= cfg.rules.night_start_sec
    if cfg.rules.require_power_key then
        local ok, took = fight(squad, arrivals_of(squad, { 'tyrant' }, 0, 1200, night), { walls = {}, turrets = {}, reactions = {}, night = night, form = form })
        clock = clock + took
        if not ok then
            say('倒在守门暴君面前')
            return false, 0, reds, 0
        end
    end

    -- 布防：读条时间决定来得及架多少
    local exit_id = spec.exit or cfg.extraction_ids[math.min(#cfg.extraction_ids, spec.map == 1 and 1 or 2)]
    local ecfg = MapZones.EXTRACTION_POINTS[exit_id]
    local prep = math.max(25, ecfg.prep_seconds + cfg.difficulty.prep_bonus_sec)
    local walls, turrets, emps, kits = {}, {}, {}, 0
    local max_turrets, max_solids = Balance.build_limit(spec.players)
    for _, p in ipairs(squad) do
        local left = p.alive and prep or 0
        kits = kits + p.repair_kits
        local plating = kit(p, 'fort_plating_kit')
        for _, fid in ipairs(p.forts) do
            local f = Forts.get(fid)
            left = left - f.deploy_time * Tuning.final(p, 'deploy') - 4
            local room = not f.solid or #walls < max_solids and (f.kind ~= 'turret' or #turrets < max_turrets)
            if left > 0 and room then
                local body = { cfg = f, hp = f.max_hp * (plating.fort_hp_mult or 1) }
                body.max = body.hp
                if f.kind == 'turret' then
                    body.dps = f.damage * (f.pellets or 1) * f.rpm / 60 * (1 + ((f.pierce or 1) - 1) * 0.25) * (plating.turret_dps or 1)
                    body.ammo = f.max_ammo * Tuning.final(p, 'turret_ammo', plating.turret_ammo)
                    turrets[#turrets + 1] = body
                elseif f.kind == 'emp' then
                    emps[#emps + 1] = body
                elseif f.kind == 'supply' then
                    for _, a in ipairs(squad) do
                        local id = a.gun.ammo_type
                        a.ammo[id] = (a.ammo[id] or 0) + Loot.AMMO[id].max_carry * f.refill_ratio / spec.players
                    end
                end
                if f.solid then
                    walls[#walls + 1] = body
                end
            end
        end
    end

    -- 尸潮：真实波次 + 人数缩放 + 听觉增援
    local waves, turbo = {}, 1
    for _, p in ipairs(squad) do
        turbo = kit(p, 'extraction_turbo').hold_time_mult or turbo
    end
    local duration = math.floor(ecfg.hold_seconds * turbo)
    local function add(queue, at)
        for _, a in ipairs(arrivals_of(squad, queue, at, 1650, night)) do
            waves[#waves + 1] = a
        end
    end
    for i, w in ipairs(ecfg.waves) do
        if w.at_sec < duration then
            local counts = Extraction.wave_counts(ecfg, i)
            if i == #ecfg.waves and ecfg.device.kind == 'gate' then
                counts = Defense.gate_filter(ecfg.device, counts)
            end
            add(ZombieAI.expand_counts(counts), w.at_sec)
        end
    end
    local extra = ambient_pack(lured(squad, night), ecfg.zone)
    for i, ztype in ipairs(extra) do
        add({ ztype }, i * 40 / #extra)
    end
    for round = 1, spec.overtime or 0 do
        add(ZombieAI.expand_counts({ walker = 12, runner = 6, tyrant = round }), duration + 10)
        add(ZombieAI.expand_counts({ walker = 14, runner = 6 * round, riot = 2, boomer = 1 }), duration + 38)
        add(ZombieAI.expand_counts({ walker = 14, runner = 6 * round, riot = 2, boomer = 1 }), duration + 66)
        duration = duration + Balance.overtime_seconds
    end

    -- 毒雾：滤芯总时长减去在研究所里已经耗掉的
    local fog
    if cfg.rules.toxic_fog_enabled and City.landmark(ecfg.point_key).district == cfg.rules.fog_district then
        local filters = 0
        for _, p in ipairs(squad) do
            filters = filters + p.filters
        end
        local air = cfg.rules.starter_filter_sec + (kit(squad[1], 'hazmat_kit').extra_filter or 0)
            + filters / spec.players * Depth.get_gadget('gas_filter').add_seconds - prep - fog_time
        fog = function(t)
            return t > air
        end
    end
    local site = {
        duration = duration, walls = walls, turrets = turrets, emps = emps, kits = kits,
        device = ecfg.device, night = night, form = form, fog = fog,
        reactions = reactions_near(City.landmark(ecfg.point_key), 1100), log = spec.log,
    }
    say(string.format('第 %.0f 分钟在 %s 呼救：工事 %d 件，炮台 %d 座，可引爆物件 %d 处，尸潮 %d 只',
        clock / 60, ecfg.name, #walls, #turrets, #site.reactions, #waves))
    if not fight(squad, waves, site) then
        say('防线崩溃')
        return false, 0, reds, 0
    end
    local ext = { point_cfg = ecfg }
    local mult, cash, survivors = Defense.mult(ext, spec.overtime or 0), 0, 0
    for _, p in ipairs(squad) do
        if p.alive and p.bleed <= 0 then
            survivors = survivors + 1
            cash = cash + p.value * mult
        end
    end
    say(string.format('登机 %d 人，倍率 ×%.2f，人均带出 $%.0f', survivors, mult, cash / spec.players))
    return survivors > 0, cash / spec.players, reds, survivors
end

---一组连跑，减少跨语言调用
---@return integer wins, number cash, number reds, number survivors
local function batch(spec, first, runs)
    local wins, cash, reds, alive = 0, 0, 0, 0
    for i = first, first + runs - 1 do
        spec.seed = i
        local win, c, r, s = simulate(spec)
        wins, cash, reds, alive = wins + (win and 1 or 0), cash + c, reds + r, alive + s
    end
    return wins, cash, reds, alive
end

return simulate, batch
