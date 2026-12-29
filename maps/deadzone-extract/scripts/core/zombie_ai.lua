--[[
    感染者生成、死亡结算与特感技能
    ================================================================
    - 生成统一过两道关：本图怪物池替换、落点不卡墙。
    - 特感技能按 ability.type 查处理表，新增一种技能只需登记一个处理函数。
    - 自爆胖子、背罐工程尸的死亡效果由 payload 声明，走反应世界，不在这里写。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Zombies          = require(ROOT .. 'configs.zombies')
local Weapons          = require(ROOT .. 'configs.weapons')
local LootAndContracts = require(ROOT .. 'configs.loot_and_contracts')
local MapsRoster       = require(ROOT .. 'configs.maps_roster')
local ModesAndPerks    = require(ROOT .. 'configs.modes_and_perks')
local GameBalance      = require(ROOT .. 'configs.game_balance')
local State            = require(ROOT .. 'scripts.core.state')
local Assets           = require(ROOT .. 'scripts.core.assets')
local City             = require(ROOT .. 'scripts.core.city')
local Combat           = require(ROOT .. 'scripts.core.combat')
local WorldSim         = require(ROOT .. 'scripts.core.world_sim')
local EventBus         = require(ROOT .. 'scripts.core.event_bus')
local HudBridge        = require(ROOT .. 'scripts.ui.hud_bridge')
local NoiseSystem      = require(ROOT .. 'scripts.core.noise_system')
local ArmorSystem      = require(ROOT .. 'scripts.core.armor_system')
local ThrowableSystem  = require(ROOT .. 'scripts.core.throwable_system')
local InventorySystem  = require(ROOT .. 'scripts.core.inventory_system')

local ZombieAI = {}

local function squad_scaling(wave)
    local raid=State.rogue_raid
    if raid and raid.rules.squad_scaling then
        -- 只缩减尚未生成的队列。倒地可救的玩家仍在队中，已刷出的敌人和头目血量不变。
        local size=State.human_count
        if wave and raid.rules.scale_by_survivors then
            size=math.max(1,#State.get_active_players())
        end
        return raid.rules.squad_scaling[size]
    end
    return Zombies.get_scaling(State.human_count)
end

-- ============================================================================
-- 生成
-- ============================================================================

---把单位登记为感染者
---@param u Unit
---@param cfg table
---@param stats table { hp, speed, damage, armor }
---@return table zdata
function ZombieAI.register(u, cfg, stats)
    u:set_attr('最大生命', stats.hp)
    u:set_hp(stats.hp)
    u:set_attr('移动速度', stats.speed)
    u:set_attr('物理攻击', stats.damage)
    -- 引擎物防置 0，护甲统一由 Combat 结算
    u:set_attr('物理防御', 0)
    u:add_tag('zombie')
    if cfg.is_special then
        u:add_tag('zombie_special')
    end
    if cfg.is_boss then
        u:add_tag('zombie_boss')
    end
    local zdata = {
        unit = u, cfg = cfg, armor = stats.armor, base_speed = stats.speed,
        last_aggro_time = 0, last_skill_time = 0,
    }
    State.zombies[u:get_id()] = zdata
    WorldSim.enlist_zombie(zdata)
    return zdata
end

---@param zombie_type string
---@param point Point
---@param attack_target_point Point?
---@return Unit?
function ZombieAI.spawn_one(zombie_type, point, attack_target_point)
    local map_cfg = State.current_map_cfg
    zombie_type = MapsRoster.resolve_monster(map_cfg, zombie_type)
    local zcfg = zombie_type and Zombies.LIST[zombie_type]
    if not zcfg then
        return nil
    end
    local spot = City.zombie_spawn(point:get_x(), point:get_y())
    local u = Assets.create_unit(State.get_zombie_ai_player(), zcfg.unit_id_key, spot, math.random(0, 359))
    if not u then
        return nil
    end

    local scaling = squad_scaling()
    local diff = State.difficulty_cfg
    local is_night = State.phase == 'night'
    local elite = zcfg.is_special or zcfg.is_boss
    local hp_mult = (zcfg.is_boss and scaling.boss_hp_mult or scaling.hp_mult) * diff.zombie_hp_mult
    local zdata = ZombieAI.register(u, zcfg, {
        hp     = math.floor(zcfg.hp * hp_mult),
        speed  = math.floor(zcfg.move_speed * (is_night and Zombies.NIGHT_BUFF.speed_mult or 1) * State.mutator_mult('zombie_speed_mult')),
        damage = math.floor(zcfg.attack_dmg * (is_night and Zombies.NIGHT_BUFF.dmg_mult or 1) * diff.zombie_dmg_mult),
        armor  = (zcfg.armor or 0) + (elite and State.mutator_sum('extra_armor') or 0),
    })

    if attack_target_point then
        zdata.hunting = true
        u:attack_move(attack_target_point, 500)
    end
    return u
end

---场上是否还容得下这种感染者
local function has_room(ztype)
    return Zombies.LIST[ztype].is_boss or State.count_alive_zombies() < GameBalance.ZOMBIE_DIRECTOR.alive_cap
end

---把刷怪表按人数、难度与词缀展开成队列
---@param counts table<string, integer>
---@return string[]
function ZombieAI.expand_counts(counts)
    local scaling = squad_scaling(true)
    local ramp=State.rogue_raid and State.rogue_raid.rules.exploration_ramp
    local pressure=1
    if ramp and not State.extraction.active and State.elapsed_sec<ramp.seconds then
        pressure=ramp.initial+(1-ramp.initial)*State.elapsed_sec/ramp.seconds
    end
    local queue = {}
    for ztype, base_n in y3.util.sortPairs(counts) do
        local zcfg = Zombies.LIST[ztype]
        local n = base_n
        if zcfg and not zcfg.is_boss and base_n > 0 then
            local mult = (zcfg.is_special and scaling.special_count_mult or scaling.count_mult) * State.difficulty_cfg.horde_mult
            for id in y3.util.sortPairs(State.active_mutators) do
                local boost = ModesAndPerks.MUTATORS[id].count_mult
                mult = mult * (boost and boost[ztype] or 1)
            end
            n = math.max(1, math.floor(base_n * mult * pressure + 0.5))
        end
        for _ = 1, n do
            queue[#queue + 1] = ztype
        end
    end
    return queue
end

---分帧刷出一波尸潮
---@param center Point 尸潮中心目标
---@param spawn_angles number[] 刷怪方向角度池
---@param counts table<string, integer>
---@param spawn_dist number?
---@param on_spawn function? 每次生成尝试后回调，参数为单位或 nil
---@return integer 本波计划生成数量
function ZombieAI.spawn_horde_staggered(center, spawn_angles, counts, spawn_dist, on_spawn)
    local dist = spawn_dist or GameBalance.ZOMBIE_DIRECTOR.horde_spawn_dist
    -- 巷内目标从对应路口来袭，避免环形落点隔着整片山体。
    local redirects = City.layout.alley_redirect
    local road = redirects and redirects[City.index_at(center:get_x(), center:get_y())]
    local queue = ZombieAI.expand_counts(counts)
    State.pending_hordes = (State.pending_hordes or 0) + 1
    local idx = 1
    y3.ltimer.loop(GameBalance.ZOMBIE_DIRECTOR.horde_batch_interval, function(timer)
        if State.ended or idx > #queue then
            State.pending_hordes = State.pending_hordes - 1
            timer:remove()
            return
        end
        for _ = 1, GameBalance.ZOMBIE_DIRECTOR.horde_batch_size do
            if idx > #queue or not has_room(queue[idx]) then
                break
            end
            local ang = math.rad(spawn_angles[math.random(1, #spawn_angles)] + math.random(-22, 22))
            local r = dist + math.random(-150, 220)
            local x, y = center:get_x(), center:get_y()
            if road then
                x, y = City.cell_center(road)
                r = City.layout.cell
            end
            local unit = ZombieAI.spawn_one(queue[idx], y3.point.create(
                x + math.cos(ang) * r, y + math.sin(ang) * r, 0), center)
            if on_spawn then on_spawn(unit) end
            idx = idx + 1
        end
    end)
    return #queue
end

---从看不见的巷子、院子里冒出来，直扑目标。
---@param center Point
---@param counts table<string, integer>
---@param min_dist number
---@param max_dist number
---@param ahead_bias integer? 从前进方向（离出生点更远的一侧）冒出来的千分比，不给就不分前后
function ZombieAI.spawn_from_alleys(center, counts, min_dist, max_dist, ahead_bias)
    local cx, cy = center:get_x(), center:get_y()
    local squad = State.get_active_players()
    local base = City.steps_from_start(cx, cy) or 0
    local ahead, behind = {}, {}
    for _, s in ipairs(City.spawns_between(cx, cy, min_dist, max_dist)) do
        local seen = false
        for _, pdata in ipairs(squad) do
            local p = pdata.hero:get_point()
            local dx, dy = p:get_x() - s.x, p:get_y() - s.y
            local d2 = dx * dx + dy * dy
            seen = seen or d2 < min_dist * min_dist * 0.5
                or (d2 < GameBalance.VISION.day ^ 2 and not State.world:occluded(s.x, s.y, p:get_x(), p:get_y()))
        end
        if not seen then
            local list = (City.steps_from_start(s.x, s.y) or 0) >= base and ahead or behind
            list[#list + 1] = s
        end
    end
    local queue = ZombieAI.expand_counts(counts)
    State.pending_hordes = (State.pending_hordes or 0) + 1
    local idx = 1
    y3.ltimer.loop(GameBalance.ZOMBIE_DIRECTOR.horde_batch_interval, function(timer)
        if State.ended or idx > #queue then
            State.pending_hordes = State.pending_hordes - 1
            timer:remove()
            return
        end
        for _ = 1, 2 do
            if idx > #queue or not has_room(queue[idx]) then
                break
            end
            local front = not ahead_bias or math.random(1, 1000) <= ahead_bias
            local pool = front and ahead or behind
            pool = #pool > 0 and pool or (front and behind or ahead)
            local point
            if #pool > 0 then
                local s = pool[math.random(1, #pool)]
                point = y3.point.create(s.x, s.y, 0)
            else
                -- 四周一览无余：退到最远处再来
                local ang = math.rad(math.random(0, 359))
                point = y3.point.create(cx + math.cos(ang) * max_dist, cy + math.sin(ang) * max_dist, 0)
            end
            ZombieAI.spawn_one(queue[idx], point, center)
            idx = idx + 1
        end
    end)
end

---首领和补给丧尸以外的特感
function ZombieAI.is_plain_special(ztype)
    local cfg = Zombies.LIST[ztype]
    return cfg ~= nil and cfg.is_special == true and not cfg.is_boss
end

---@return integer
function ZombieAI.count_specials()
    local n = 0
    for _, zdata in y3.util.sortPairs(State.zombies) do
        if zdata.cfg.is_special and not zdata.cfg.is_boss and zdata.unit:is_alive() then
            n = n + 1
        end
    end
    return n
end

-- ============================================================================
-- 特感技能
-- ============================================================================

---烟雾和燃气云一样遮挡视线：介质是否遮挡由世界法则里的 opaque 标签决定
local function is_concealed(point)
    return ThrowableSystem.is_in_smoke(point)
        or State.world:medium_tag_at(point:get_x(), point:get_y(), 'opaque') ~= nil
end

---给特感挑目标：协同度高时优先扑换弹、搜箱和落单的人
---@param accept (fun(pdata: table): boolean)? 额外条件
---@return table? pdata, number dist
local function pick_prey(zpt, range, cunning, accept)
    local best, best_score, best_dist
    local now = y3.game.current_game_run_time()
    local players = State.get_active_players()
    for _, pdata in ipairs(players) do
        if not pdata.downed and (not accept or accept(pdata)) then
            local hpt = pdata.hero:get_point()
            local d = hpt:get_distance_with(zpt)
            if d <= range and not is_concealed(hpt)
                and not State.world:occluded(zpt:get_x(), zpt:get_y(), hpt:get_x(), hpt:get_y()) then
                local score = -d
                if cunning > 0 then
                    if pdata.reloading or now < (pdata.busy_until or 0) then
                        score = score + 400 * cunning
                    end
                    local alone = true
                    for _, ally in ipairs(players) do
                        if ally ~= pdata and ally.hero:get_point():get_distance_with(hpt) < 600 then
                            alone = false
                        end
                    end
                    if alone and #players > 1 then
                        score = score + 300 * cunning
                    end
                end
                if not best_score or score > best_score then
                    best, best_score, best_dist = pdata, score, d
                end
            end
        end
    end
    return best, best_dist
end

---技能处理表：返回 true 表示已施放，进入冷却
---@type table<string, fun(zdata: table, ab: table, zpt: Point, now: number): boolean?>
local ABILITIES = {}

function ABILITIES.scream_summon(zdata, ab, zpt)
    if not pick_prey(zpt, ab.trigger_range, 0) then
        return false
    end
    HudBridge.play_sfx_3d('zombie_scream', zpt, true)
    HudBridge.spawn_vfx('scream_wave', zpt, { scale = 1.8, time = 0.9 })
    HudBridge.broadcast('|cFFFF6B6B尖叫者发出尖啸，正在唤来尸群！优先击杀！|r')
    NoiseSystem.emit(zpt, ab.noise_radius, true)
    for _ = 1, ab.summon_count do
        local ang = math.rad(math.random(0, 359))
        local ztype = math.random() < 0.5 and 'runner' or 'walker'
        if has_room(ztype) then
            ZombieAI.spawn_one(ztype,
                y3.point.create(zpt:get_x() + math.cos(ang) * 750, zpt:get_y() + math.sin(ang) * 750, 0), zpt)
        end
    end
    return true
end

function ABILITIES.pounce(zdata, ab, zpt)
    local pdata = pick_prey(zpt, ab.trigger_range, State.current_map_cfg.sensitivity.coordination, Combat.can_pin)
    if not pdata then
        return false
    end
    local u, hpt = zdata.unit, pdata.hero:get_point()
    -- 落在猎物身前，不与英雄重叠
    local back = math.rad(hpt:get_angle_with(zpt))
    u:set_point(City.open_point(hpt:get_x() + math.cos(back) * 70, hpt:get_y() + math.sin(back) * 70), true)
    Combat.hit_player(pdata, ab.bonus_damage * State.difficulty_cfg.zombie_dmg_mult, { attacker = u })
    local resist = ArmorSystem.get_pounce_resist(pdata)
    if resist >= 1.0 then
        HudBridge.notify(pdata.player, '|cFF38BDF8防爆重盾顶开了猎手扑杀，完全免疫压制！|r')
        return true
    end
    local dur = math.max(1.0, ab.pin_duration * (1.0 - resist))
    Combat.pin_player(pdata, zdata, dur)
    HudBridge.broadcast(string.format('|cFFFF5252%s 被猎手按倒（%.1f 秒）！打死猎手或扔震撼弹救人！|r',
        HudBridge.display_name(pdata), dur))
    return true
end

function ABILITIES.wall_breaker(zdata, ab, zpt)
    local hit = false
    local u = zdata.unit
    for _, fdata in y3.util.sortPairs(State.fortifications) do
        if fdata.unit:is_alive() and fdata.unit:get_point():get_distance_with(zpt) <= ab.cleave_radius then
            Combat.hit_fort(fdata, ab.fort_damage, { attacker = u })
            hit = true
        end
    end
    if hit then
        for _, pdata in ipairs(State.get_active_players()) do
            if pdata.hero:get_point():get_distance_with(zpt) <= ab.cleave_radius then
                Combat.hit_player(pdata, ab.player_damage * State.difficulty_cfg.zombie_dmg_mult, { attacker = u })
            end
        end
        HudBridge.play_sfx_3d('wall_slam', zpt, true)
        HudBridge.broadcast('|cFFEF4444暴君正在猛撞防护墙！全队集火！|r')
    end
    return hit
end

---远程抛射：落点放出一次爆发，工事优先
function ABILITIES.lob_burst(zdata, ab, zpt)
    local target_pt
    if ab.prefers == 'fort' then
        local best
        for _, fdata in y3.util.sortPairs(State.fortifications) do
            if fdata.unit:is_alive() and fdata.cfg.solid then
                local d = fdata.unit:get_point():get_distance_with(zpt)
                if d <= ab.trigger_range and (not best or d < best) then
                    best, target_pt = d, fdata.unit:get_point()
                end
            end
        end
    end
    if not target_pt then
        local pdata = pick_prey(zpt, ab.trigger_range, State.current_map_cfg.sensitivity.coordination)
        target_pt = pdata and pdata.hero:get_point()
    end
    if not target_pt then
        return false
    end
    HudBridge.play_sfx_3d('spitter_spit', zpt, true)
    y3.ltimer.wait(ab.flight_sec, function()
        if not State.ended then
            WorldSim.burst(ab.burst, target_pt, { source = Combat.HORDE })
        end
    end)
    return true
end

---远程特感在高协同城市里保持中远距离；猎手绕侧翼接近
local function keep_position(zdata, ab, zpt, now)
    local coordination = State.current_map_cfg.sensitivity.coordination
    if coordination <= 0 or now < (zdata.next_step_time or 0) then
        return
    end
    zdata.next_step_time = now + 2.5
    local pdata, dist = pick_prey(zpt, 1600, coordination)
    if not pdata then
        return
    end
    local hpt = pdata.hero:get_point()
    local away = hpt:get_angle_with(zpt)
    if ab.keep_range and dist < ab.keep_range * 0.75 then
        local rad = math.rad(away)
        zdata.unit:move_to_pos(City.open_point(hpt:get_x() + math.cos(rad) * ab.keep_range,
            hpt:get_y() + math.sin(rad) * ab.keep_range), 50)
    elseif ab.type == 'pounce' and dist > ab.trigger_range then
        zdata.flank_side = zdata.flank_side or (math.random(1, 2) == 1 and 1 or -1)
        local rad = math.rad(away + 70 * zdata.flank_side)
        local r = ab.trigger_range * 0.9
        zdata.unit:move_to_pos(City.open_point(hpt:get_x() + math.cos(rad) * r, hpt:get_y() + math.sin(rad) * r), 50)
    end
end

---尸潮成员走到集结点后不会原地发呆：定期扑向最近的幸存者，
---否则落单的几只会让「清空本波」永远等不到。分批处理，每只约 5 秒一次。
local function press_hunters(tick)
    local prey = {}
    for _, pdata in ipairs(State.get_active_players()) do
        prey[#prey + 1] = pdata.hero:get_point()
    end
    if #prey == 0 then
        return
    end
    local now = y3.game.current_game_run_time()
    for uid, zdata in y3.util.sortPairs(State.zombies) do
        if zdata.hunting and uid % 5 == tick % 5 and now >= (zdata.stunned_until or 0) and zdata.unit:is_alive() then
            local here = zdata.unit:get_point()
            local best, best_dist
            for _, p in ipairs(prey) do
                local d = p:get_distance_with(here)
                if not best or d < best_dist then
                    best, best_dist = p, d
                end
            end
            zdata.unit:attack_move(best, 500)
        end
    end
end

local function update_special_skills()
    local now = y3.game.current_game_run_time()
    local cd_mult = State.difficulty_cfg.special_cd_mult
    for uid, zdata in y3.util.sortPairs(State.zombies) do
        local u, ab = zdata.unit, zdata.cfg.ability
        if not u:is_exist() or not u:is_alive() then
            State.zombies[uid] = nil
        elseif now < (zdata.stunned_until or 0) then
            u:stop()
        else
            if zdata.slow_factor and now >= (zdata.slowed_until or 0) then
                zdata.slow_factor = nil
                Combat.refresh_zombie_speed(zdata)
            end
            if ab then
                local zpt = u:get_point()
                keep_position(zdata, ab, zpt, now)
                if now - zdata.last_skill_time >= ab.cooldown * cd_mult and ABILITIES[ab.type](zdata, ab, zpt, now) then
                    zdata.last_skill_time = now
                end
            end
        end
    end
end

-- ============================================================================
-- 死亡
-- ============================================================================

---击杀归属：记录的伤害来源优先，其次才看引擎给的来源单位
local function find_killer(zdata, killer)
    if zdata.last_source then
        return zdata.last_source.pdata
    end
    if not killer then
        return nil
    end
    local kpdata = State.get_player_by_unit(killer)
    if kpdata then
        return kpdata
    end
    local owner = killer:get_owner_player()
    return owner and State.get_player(owner:get_id())
end

---【重装暴君】词缀：击杀暴君必掉极品
local function grant_tyrant_bounty(kpdata)
    if State.uses_cash() and math.random() < 0.35 then
        local rcfg = LootAndContracts.VALUABLES.gold_bar_case
        InventorySystem.add_item(kpdata, { kind = 'valuable', id = 'gold_bar_case', value = rcfg.value })
        HudBridge.play_sfx_2d('loot_red_drop', nil)
        HudBridge.broadcast('|cFFFACC15【重装暴君】额外掉落央行金条手提箱！|r')
        return
    end
    local pool = {}
    for _, gid in ipairs(Weapons.BY_RARITY.epic) do
        if MapsRoster.is_weapon_allowed(State.current_map_cfg, Weapons.get(gid)) then
            pool[#pool + 1] = gid
        end
    end
    if #pool > 0 then
        local w = Weapons.get(pool[math.random(1, #pool)])
        InventorySystem.add_item(kpdata, { kind = 'weapon', id = w.id, value = w.value })
        HudBridge.broadcast('|cFFFACC15【重装暴君】额外掉落史诗枪械：' .. w.cn_name .. '！|r')
    end
end

---词缀可以把某种死亡爆发换成另一种
local function swapped_burst(cfg)
    local rule = cfg.payload and cfg.payload.broken
    if rule then
        for id in y3.util.sortPairs(State.active_mutators) do
            local swap = ModesAndPerks.MUTATORS[id].burst_swap
            if swap and swap[rule.burst] then
                return swap[rule.burst]
            end
        end
    end
    return nil
end

local function on_zombie_death(zdata, death_pt, killer)
    local kpdata = find_killer(zdata, killer)
    WorldSim.rupture(zdata.entity, death_pt, Combat.HORDE, swapped_burst(zdata.cfg))
    State.world:remove(zdata.entity)
    for _, pdata in ipairs(Combat.release_prey_of(zdata)) do
        HudBridge.notify(pdata.player, '|cFF4ADE80按住你的感染者倒下了，你已脱困！|r')
    end

    if kpdata then
        kpdata.kills = kpdata.kills + 1
        State.award_cash(kpdata, zdata.cfg.cash_reward or 10)
        if zdata.cfg.is_special or zdata.cfg.is_boss then
            kpdata.special_kills = kpdata.special_kills + 1
            HudBridge.play_sfx_2d('kill_special', kpdata.player)
        end
    end
    if zdata.cfg.is_boss then
        if not zdata.event_enemy and not State.power_unlocked then
            State.power_unlocked = true
            HudBridge.broadcast('|cFF4ADE80【暴君已击杀】主电源密钥到手，停机坪呼救权限已解锁！|r')
        end
        if kpdata and State.mutator_sum('boss_bounty') > 0 then
            grant_tyrant_bounty(kpdata)
        end
    end
    EventBus.emit('zombie_killed', { zdata = zdata, killer_pdata = kpdata })
end

---启动死亡监听与特感技能
function ZombieAI.start()
    y3.game:event('单位-死亡', function(trg, data)
        local dead = data.target_unit or data.unit
        local zdata = dead and State.zombies[dead:get_id()]
        if not zdata then
            return
        end
        State.zombies[dead:get_id()] = nil
        on_zombie_death(zdata, dead:get_point(), data.source_unit)
    end)

    local tick = 0
    y3.ltimer.loop(1.0, function()
        if State.started and not State.ended then
            tick = tick + 1
            update_special_skills()
            press_hunters(tick)
        end
    end)
end

return ZombieAI
