-- 单局试玩法。事件只管理进度，锚点分配、奖励和数值由地图配置给出。
local ROOT = (...):match('^(.*)scripts%.') or ''
local Effects = require(ROOT .. 'scripts.core.rogue_effects')
local RogueGear = require(ROOT .. 'configs.rogue_gear')
local Check = require(ROOT .. 'scripts.core.loot_checks')
local Boss = require(ROOT .. 'scripts.core.boss_encounter')
local Progress = require(ROOT .. 'scripts.core.rogue_progress')
local Merchants = require(ROOT .. 'scripts.core.merchant_spawner')
local MerchantUI = require(ROOT .. 'scripts.ui.merchant')
local State = require(ROOT .. 'scripts.core.state')
local City = require(ROOT .. 'scripts.core.city')
local Seeds = require(ROOT .. 'scripts.core.seeds')
local Assets = require(ROOT .. 'scripts.core.assets')
local Bus = require(ROOT .. 'scripts.core.event_bus')
local Channel = require(ROOT .. 'scripts.core.channel')
local Chest = require(ROOT .. 'scripts.core.chest_spawner')
local Secret = require(ROOT .. 'scripts.core.secret_trigger')
local Equipment = require(ROOT .. 'scripts.core.rogue_equipment')
local Inventory = require(ROOT .. 'scripts.core.inventory_system')
local Combat = require(ROOT .. 'scripts.core.combat')
local Zombies = require(ROOT .. 'scripts.core.zombie_ai')
local Noise = require(ROOT .. 'scripts.core.noise_system')
local Hud = require(ROOT .. 'scripts.ui.hud_bridge')
local Presets = require(ROOT .. 'configs.chest_presets')
local Weapons = require(ROOT .. 'configs.weapons')
local Ammo = require(ROOT .. 'configs.loot_and_contracts').AMMO
local Reach = require(ROOT .. 'configs.game_balance').INTERACTION.interact_radius
local Raid = {}

local function at(anchor)
    return y3.point.create(anchor.x, anchor.y, 0)
end

local function alarm(site, point, on_spawn)
    local wave = site.cfg.alarm
    if wave==nil then wave=site.raid.rules.alarm end
    assert(type(wave)=='table' and type(wave.enemies)=='table','alarm 必须配置 enemies')
    Noise.emit(point, wave.noise, true)
    return Zombies.spawn_horde_staggered(point, wave.angles, wave.enemies, wave.distance, on_spawn)
end

local reward

local function collect(p, obj)
    while #obj.remaining > 0 and #p.bag < p.bag_limit do
        local item = obj.remaining[1]
        if not Inventory.add_item(p, item) then break end
        -- 只在第一次从共享箱中取出枪时发配套弹药，换枪和转交不会再发。
        local packs=obj.raid.rules.gun_ammo_packs
        if item.kind=='weapon' and packs and packs>0 then
            local ammo=Weapons.get(item.id).ammo_type
            Inventory.add_ammo(p,ammo,Ammo[ammo].pack_amount*packs)
        end
        table.remove(obj.remaining, 1)
        Hud.notify(p.player, '拾取 ' .. Inventory.describe_item(item))
    end
    if #obj.remaining == 0 then
        obj.raid.remove(obj)
        if obj.next_preset then
            local next_box = reward(obj.raid, obj.point, obj.next_preset, obj.stream .. '/next')
            next_box.visible = true
            Hud.broadcast(next_box.label .. '已出现。')
        end
    else
        Hud.notify(p.player, '箱内还有 ' .. #obj.remaining .. ' 件物品，队友也可领取。')
    end
end

local function search(p, obj)
    if obj.remaining then return collect(p, obj) end
    if #p.bag >= p.bag_limit then return Hud.notify(p.player, '先腾出一格背包。') end
    if not Chest.can_open(obj.chest.lock_id) then return Hud.notify(p.player, obj.chest.lock_hint) end
    obj.searcher = p
    p.hero:stop()
    Hud.notify(p.player, '正在搜索' .. obj.label .. '…')
    Channel.start(p, 'search', obj.chest.open_time/(RogueGear.passive(p,'search') or 1)/(1+(p.growth and p.growth.search or 0)), function(done)
        obj.searcher = nil
        if not done or #p.bag >= p.bag_limit then return end
        local drops = assert(obj.chest:open())
        if obj.bonus then drops[#drops+1] = obj.bonus end
        obj.remaining = {}
        for i, drop in ipairs(drops) do obj.remaining[i] = Equipment.item(drop) end
        if obj.ammo_packs then
            local gun = p.weapons[p.active_slot]
            local ammo = Weapons.get(gun.weapon_id).ammo_type
            Inventory.add_ammo(p, ammo, Ammo[ammo].pack_amount * obj.ammo_packs)
        end
        collect(p, obj)
        Bus.emit('crate_searched', {pdata=p, zone_id=obj.zone_id})
    end, function()
        return not obj.gone and p.hero:get_point():get_distance_with(obj.point) <= Reach
    end)
end

function reward(raid, point, preset, stream, bonus, site)
    local cfg = site and site.cfg or {}
    local chest = Chest.create{point=point, preset=preset, lock_id=cfg.lock_id, lock_hint=cfg.hint,
        pool=raid.rules.pool, unlocked_achievements=raid.unlocked, rng=Seeds.loot_stream(stream)}
    local obj = raid.place('loot_crate', point, {
        label=Presets[preset].name, stream=stream, chest=chest, bonus=bonus, raid=raid, action=search, next_preset=cfg.next_preset,
        zone_id=City.zone_at(point:get_x(), point:get_y()), ammo_packs=cfg.ammo_packs,
    })
    raid.objects[#raid.objects+1]=obj
    if site then
        site.reward = obj
        obj.visible = true
        Hud.broadcast(site.cfg.name .. '完成，' .. obj.label .. '已解锁。')
    end
    return obj
end

local function finish(site, preset, point)
    if site.done then return end
    site.done = true
    Progress.complete(State.get_active_players(), site.cfg.completion_id, site.cfg.hidden)
    if site.obj then site.raid.remove(site.obj) end
    if site.cfg.lock_id then Chest.grant_key(site.cfg.lock_id) end
    reward(site.raid, point or site.point, preset or site.cfg.preset, site.stream, site.cfg.reward_item, site)
end

local function spawn(site, enemy, point, on_death, key)
    local u = assert(Zombies.spawn_one(enemy, point), '事件无法生成怪物 ' .. tostring(enemy))
    local z = State.zombies[u:get_id()]
    z.event_enemy = true
    -- 只给本次生成的实例绑定钥匙，不能改写所有同类感染者。
    if key then z.cfg = setmetatable({drop_key_id=key}, {__index=z.cfg}) end
    site.raid.deaths[z] = on_death
    return u
end

local function closest(point, limit)
    local best, distance = nil, limit
    for _, p in ipairs(State.get_active_players()) do
        if State.ready(p) then
            local d = p.hero:get_point():get_distance_with(point)
            if not distance or d <= distance then best, distance = p, d end
        end
    end
    return best, distance
end

local function marker(site, key, action)
    local obj = site.raid.place(key, site.point, {label=site.cfg.name, action=action, visible=site.cfg.public})
    site.obj = obj
    return obj
end

-- 仅统计本次伏击的单位，环境击杀也能完成，其他尸潮不影响进度。
local function ambush(site, waves)
    local left = 0
    site.enemies = {}
    site.obj.action = function(p) Hud.notify(p.player, '清理伏击，还剩 ' .. left .. ' 个目标。') end
    site.obj.visible = true
    local function cleared()
        left = left - 1
        if left == 0 then finish(site) end
    end
    local function track(u)
        if not u then return cleared() end
        site.enemies[#site.enemies+1] = u
        site.raid.deaths[State.zombies[u:get_id()]] = cleared
    end
    for i=1,waves do left = left + alarm(site, site.point, track) end
    if left == 0 then finish(site) end
end

local setup = {}

function setup.key(site)
    local cfg, pt = site.cfg, site.point
    local guard = City.open_point(pt:get_x()+cfg.guard_offset, pt:get_y())
    local door = marker(site, 'vault_door', function(p, obj)
        obj.visible = true
        if not Chest.can_open(cfg.lock_id) then
            local target = site.guard:get_point()
            return Hud.notify(p.player, cfg.hint .. City.bearing(pt:get_x(), pt:get_y(), target:get_x(), target:get_y()))
        end
        if cfg.waves then return ambush(site, cfg.waves) end
        finish(site)
    end)
    site.guard = spawn(site, cfg.guard, guard, function()
        door.visible = true
        Hud.broadcast(cfg.name .. '钥匙已由全队共享。')
    end, cfg.lock_id)
end

function setup.hold(site)
    local cfg = site.cfg
    site.elapsed = 0
    marker(site, 'sos_radio', function(p, obj)
        if site.active then return Hud.notify(p.player, obj.label) end
        site.active = true
        Hud.broadcast(cfg.name .. '信标启动，守住现场，离开范围会暂停。')
        local next_wave = 0
        site.tick = function(dt)
            if not closest(site.point, cfg.radius) then return end
            if site.elapsed >= next_wave then
                alarm(site, site.point)
                next_wave = next_wave + cfg.interval
            end
            site.elapsed = site.elapsed + dt
            obj.label = cfg.name .. ' ' .. site.elapsed .. '/' .. cfg.duration
            if site.elapsed >= cfg.duration then finish(site) end
        end
    end)
end

function setup.switch(site)
    local cfg = site.cfg
    site.progress = 0
    local door = marker(site, 'vault_door', function(p, obj)
        obj.visible = true
        for _, node in ipairs(site.nodes) do node.visible = true end
        Hud.notify(p.player, cfg.node_name .. ' ' .. site.progress .. '/' .. cfg.count .. '，按 M 查看位置。')
    end)
    for i, anchor in ipairs(site.anchors) do
        site.nodes[i] = site.raid.place('power_switch', at(anchor), {
            label=cfg.node_name .. i, action=function(_, obj)
                site.raid.remove(obj)
                door.visible = true
                site.progress = site.progress + 1
                alarm(site, obj.point)
                spawn(site, cfg.guard, obj.point)
                Hud.broadcast(cfg.node_name .. ' ' .. site.progress .. '/' .. cfg.count)
                if site.progress == cfg.count then finish(site) end
            end,
        })
    end
end

function setup.nest(site)
    local cfg = site.cfg
    site.progress = 0
    marker(site, 'sos_radio', function(p)
        Hud.notify(p.player, cfg.node_name .. ' ' .. site.progress .. '/' .. cfg.count)
    end)
    for i, anchor in ipairs(site.anchors) do
        local point = at(anchor)
        local node = site.raid.place('loot_crate', point, {
            label=cfg.node_name .. i, visible=true, action=function(p) Hud.notify(p.player, '击杀附近的核心感染者。') end,
        })
        site.nodes[i] = node
        node.enemy = spawn(site, cfg.core_enemy, point, function()
            site.raid.remove(node)
            site.progress = site.progress + 1
            alarm(site, point)
            if site.progress == cfg.count then
                site.guard = spawn(site, cfg.guard, site.point, function() finish(site) end, cfg.lock_id)
                Hud.broadcast(cfg.name .. '头目出现。')
            end
        end)
    end
end

function setup.curse(site)
    local cfg = site.cfg
    marker(site, 'loot_crate', function(p)
        local now = y3.game.current_game_run_time()
        if site.accepted_by ~= p or now > site.until_time then
            site.accepted_by, site.until_time = p, now + cfg.confirm_seconds
            return Hud.notify(p.player, '接受将触发 ' .. cfg.waves .. ' 波伏击，限时内再按 F 确认。')
        end
        ambush(site, cfg.waves)
    end)
end

function setup.secret(site)
    local cfg = site.cfg
    if cfg.encounter ~= nil then Boss.validate(cfg.encounter) end
    Secret.register{
        trigger_item_id=cfg.trigger_item_id, radio_hint=cfg.radio_hint, achievement_id=cfg.achievement_id,
        on_use_combat_effect=function(ctx)
            local pt = ctx.player.hero:get_point()
            for _, z in y3.util.sortPairs(State.zombies) do
                if z.unit:is_alive() and z.unit:get_point():get_distance_with(pt) <= cfg.radius then
                    Combat.stun_zombie(z, cfg.stun_seconds)
                    local source=Combat.source_of(ctx.player)
                    if cfg.push then State.world:shove(z.entity,pt:get_angle_with(z.unit:get_point()),cfg.push,source) end
                    if cfg.damage then Combat.hit_zombie(z,cfg.damage,{source=source,channel='blast'}) end
                end
            end
        end,
        reveal_fog_zone=cfg.zone,
        spawn_event=function()
            marker(site, 'sos_radio', function(p) Hud.notify(p.player, '击败隐藏头目。') end).visible = true
            site.guard = spawn(site, cfg.guard, site.point, function() finish(site) end, cfg.lock_id)
            State.zombies[site.guard:get_id()].hidden_boss=true
            if cfg.encounter and #cfg.encounter.phases>0 then
                site.fight = Boss.start(site.guard, site.point, cfg.encounter, closest)
                site.tick = site.fight.tick
            end
        end,
    }
end

local function hidden_room(raid, cfg, anchor, stream)
    local site={raid=raid,cfg=cfg,stream=stream,point=at(anchor)}
    Secret.register{
        trigger_item_id=cfg.trigger_item_id,reveal_fog_zone=cfg.zone,radio_hint=cfg.radio_hint,
        on_use_combat_effect=function(ctx)
            local pt=ctx.player.hero:get_point()
            if cfg.slow then
                local c=cfg.slow
                Hud.spawn_vfx(c.vfx,pt,{time=c.duration})
                for _,z in y3.util.sortPairs(State.zombies) do
                    if z.unit:is_alive() and pt:get_distance_with(z.unit:get_point())<=c.radius then
                        Combat.slow_zombie(z,c.ratio,c.duration)
                    end
                end
            end
            if cfg.shield then
                for _,p in ipairs(State.get_active_players()) do
                    p.rogue.shield=cfg.shield
                    p.rogue.shield_until=y3.game.current_game_run_time()+cfg.shield.duration
                end
            end
        end,
        spawn_event=function()
            marker(site,'vault_door',function(p) Hud.notify(p.player,'击败密室守卫。') end).visible=true
            site.guard=spawn(site,cfg.guard,site.point,function() finish(site) end,cfg.lock_id)
        end,
    }
    raid.rooms[cfg.trigger_item_id]=site
end

function Raid.use(p, index)
    local item, raid = p.bag[index], State.rogue_raid
    if not raid or not item or item.kind ~= 'trigger_item' or item.owner_pid ~= p.player_id then return false end
    local ok = Secret.on_item_used(item.id, {
        player=p, radio_hint=Hud.broadcast,
        reveal_fog_zone=function(zone)
            raid.revealed[zone] = true
            Bus.emit('fog_zone_revealed', {zone=zone, pdata=p})
        end,
        on_achievement=function(id)
            Progress.mark(p, id)
            Bus.emit('secret_achievement', {achievement_id=id, pdata=p})
        end,
    })
    if ok then
        local pos=Inventory.index_of(p,item)
        if pos then table.remove(p.bag,pos) end
    end
    return ok
end

function setup.escort(site)
    local cfg = site.cfg
    marker(site, 'sos_radio', function(p, obj)
        local dest, distance
        for _, house in ipairs(City.layout.safehouses) do
            local point = City.landmark_point(house.key)
            local d = site.point:get_distance_with(point)
            if not distance or d < distance then dest, distance = point, d end
        end
        if not dest then return Hud.notify(p.player, '本图没有可用安全屋。') end
        local npc = assert(Assets.create_unit(p.player, 'survivor_hero', site.point, 0), '无法生成幸存者')
        npc:set_attr('最大生命', cfg.hp)
        npc:set_hp(cfg.hp)
        npc:set_attr('移动速度', cfg.speed)
        site.npc, site.dest = npc, dest
        site.raid.remove(obj)
        site.obj = nil
        site.destination = {visible=true, point=dest, label='护送终点'}
        local wave = 1
        site.tick = function()
            if not npc:is_alive() then
                site.done, site.destination.visible = true, false
                Hud.broadcast('幸存者遇难，护送失败。')
                return
            end
            local here = npc:get_point()
            local ally, gap = closest(here)
            if not ally then return end
            local left = here:get_distance_with(dest)
            if left <= cfg.radius and gap <= cfg.radius then
                for _, tier in ipairs(cfg.rewards) do
                    if npc:get_hp() >= tier.min_hp * cfg.hp then
                        site.destination.visible = false
                        npc:remove()
                        return finish(site, tier.preset, dest)
                    end
                end
                error('护送奖励缺少最低血量档位')
            end
            if gap > cfg.follow then npc:move_to_pos(ally.hero:get_point()) else npc:stop() end
            if cfg.ambush_at[wave] and left <= distance * cfg.ambush_at[wave] then
                alarm(site, here)
                wave = wave + 1
            end
        end
        Hud.broadcast('请护送幸存者至地图标记的安全屋。')
    end)
end

-- 候选点来自剩余物资锚点。只有实际出现的商人才占用锚点。
local function spawn_merchants(raid, unused)
    local cfg = raid.rules.merchant
    if cfg == nil then return unused end
    assert(type(cfg)=='table', 'merchant 必须是配置表')
    local options = setmetatable({}, {__index=cfg})
    if cfg.unlocked_achievements == nil then options.unlocked_achievements = raid.unlocked end
    if cfg.rng == nil then options.rng = Seeds.loot_stream('rogue/merchants') end
    local anchors, occupied = {}, {}
    if cfg.candidate_points == nil then
        options.candidate_points = {}
        for i, a in ipairs(unused) do
            local point = at(a)
            options.candidate_points[i], anchors[point] = point, a
        end
    end
    if cfg.announce_mode=='nearby_radio' then
        assert(cfg.radio_radius~=nil, 'nearby_radio 必须配置 radio_radius')
    end
    raid.merchants = Merchants.spawn(options)
    for _, shop in ipairs(raid.merchants) do
        if anchors[shop.point] then occupied[anchors[shop.point]] = true end
        local function open(p, obj)
            obj.visible = true
            MerchantUI.open(p, shop)
        end
        shop.obj = raid.place('sos_radio',shop.point,{label='神秘商人', action=open, visible=cfg.announce_mode=='global'})
        if shop.obj.visible then Hud.broadcast('神秘商人已在战术地图标出。') end
    end
    local rest = {}
    for _, a in ipairs(unused) do if not occupied[a] then rest[#rest+1] = a end end
    return rest
end

local function tick_merchants(raid, dt)
    for _, shop in ipairs(raid.merchants) do
        if not shop.closed then
            shop:advance(dt)
            if shop.closed then
                raid.remove(shop.obj)
                if shop.obj.visible then Hud.broadcast('神秘商人已离开。') end
            elseif not shop.obj.visible and shop.config.announce_mode=='nearby_radio'
                and closest(shop.point, shop.config.radio_radius) then
                shop.obj.visible = true
                Hud.broadcast('无线电收到商队信号，按 M 查找神秘商人，靠近按 F 交易。')
            end
        end
    end
    for _, p in y3.util.sortPairs(State.players) do MerchantUI.tick(p) end
end

-- 提示只发给进入相应距离的玩家，不改变全队地图的揭雾状态。
local function clue_tracker(site, cfg)
    assert(type(cfg)=='table', 'clue 必须是表')
    Check.integer(cfg.near,'clue.near',1)
    Check.integer(cfg.far,'clue.far',cfg.near+1)
    Check.integer(cfg.duration,'clue.duration',1)
    for _, key in ipairs({'radio','hint','vfx','sound'}) do Check.id(cfg[key],'clue.'..key) end
    local sent = {}
    return function()
        if not site.obj or site.obj.visible or site.obj.gone then return end
        for _, p in ipairs(State.get_active_players()) do
            if State.ready(p) then
                local distance = p.hero:get_point():get_distance_with(site.point)
                distance=distance/(1+(p.growth and p.growth.clue or 0))
                if distance<cfg.near and sent[p]~='near' then
                    sent[p] = 'near'
                    Hud.notify(p.player,cfg.hint)
                    Hud.play_sfx_2d(cfg.sound,p.player)
                    Hud.spawn_vfx(cfg.vfx,site.point,{time=cfg.duration})
                elseif distance<=cfg.far and not sent[p] then
                    sent[p] = 'radio'
                    Hud.notify(p.player,cfg.radio)
                end
            end
        end
    end
end

function Raid.start(rules, anchors, place, remove)
    assert(type(rules) == 'table' and type(rules.plan) == 'function', 'rogue_raid.plan 必须是选址函数')
    assert(type(rules.tick) == 'number' and rules.tick > 0 and rules.tick < math.huge, 'rogue_raid.tick 必须为有限正数')
    if rules.gun_ammo_packs~=nil then Check.integer(rules.gun_ammo_packs,'gun_ammo_packs',0) end
    if rules.heat_gain~=nil then
        assert(type(rules.heat_gain)=='number' and rules.heat_gain>=0 and rules.heat_gain<math.huge,
            'heat_gain 必须为有限非负数')
    end
    local ramp=rules.exploration_ramp
    if ramp~=nil then
        assert(type(ramp)=='table','exploration_ramp 必须为表')
        Check.integer(ramp.seconds,'exploration_ramp.seconds',1)
        Check.probability(ramp.initial,'exploration_ramp.initial')
    end
    if rules.scale_by_survivors~=nil then
        assert(type(rules.scale_by_survivors)=='boolean','scale_by_survivors 必须为布尔值')
    end
    if rules.squad_scaling~=nil or rules.scale_by_survivors then
        local count=Check.array(rules.squad_scaling,'squad_scaling')
        assert(count>=State.human_count,'squad_scaling 缺少人数配置 '..State.human_count)
        for i,row in ipairs(rules.squad_scaling) do
            assert(type(row)=='table','squad_scaling 第 '..i..' 行必须为表')
            for _,key in ipairs({'hp_mult','count_mult','special_count_mult','boss_hp_mult'}) do
                assert(type(row[key])=='number' and row[key]>0 and row[key]<math.huge,
                    'squad_scaling['..i..'].'..key..' 必须为有限正数')
            end
        end
    end
    local players = State.get_active_players()
    for _, p in ipairs(players) do
        local capacity=rules.accessory_slots
        if capacity==nil then capacity=RogueGear.accessory_slots+(p.growth and p.growth.slots or 0) end
        Equipment.start(p,capacity)
    end
    local unlocked = Progress.begin(players)
    -- 地图已选中的分级补给点不参与事件、密室、商人和普通箱选址。
    local available, caches = {}, {}
    for _, anchor in ipairs(anchors) do
        if anchor.cache_tier ~= nil then
            caches[#caches+1] = anchor
        else
            available[#available+1] = anchor
        end
    end
    local plans, ordinary, unused = rules.plan(available, rules, unlocked)
    local raid = {rules=rules, objects={}, rooms={}, unlocked=unlocked, place=place, remove=remove, sites={}, deaths={}, revealed={}, merchants={}}
    State.rogue_raid = raid
    Chest.begin_round()
    Secret.clear()
    Bus.on('zombie_killed', function(ev)
        local killer = ev.killer_pdata
        local restore=RogueGear.armor(killer,'restore')
        if restore and State.ready(killer) then
            local a=killer.armor
            a.durability=math.min(a.max_durability,a.durability+restore)
        end
        local heal=RogueGear.passive(killer,'heal_kill')
        if heal and State.ready(killer) then killer.hero:add_hp(heal*killer.hero:get_attr('最大生命')) end
        if killer and killer.rogue and not killer.settled and ev.zdata.cfg.is_boss then
            local run = killer.rogue.run
            run.bosses = run.bosses + 1
            if ev.zdata.hidden_boss then run.hidden_bosses=run.hidden_bosses+1 end
            run.defeated[ev.zdata.cfg.id] = true
        end
        local callback = raid.deaths[ev.zdata]
        if callback then
            raid.deaths[ev.zdata] = nil
            callback()
        end
    end)
    for i, plan in ipairs(plans) do
        local site = {raid=raid, stream='rogue/site/' .. i, cfg=plan.config, point=at(plan.anchor), nodes={}, anchors=plan.nodes}
        raid.sites[i] = site
        if site.cfg.clue ~= nil then
            site.clue = clue_tracker(site, site.cfg.clue)
        end
        assert(setup[site.cfg.kind], '未知事件 ' .. tostring(site.cfg.kind))(site)
        if site.clue and site.obj then raid.objects[#raid.objects+1]=site.obj end
    end
    for i, anchor in ipairs(City.layout.alley_supplies or {}) do
        reward(raid, at(anchor), anchor.preset, 'rogue/alley/' .. i)
    end
    for i, anchor in ipairs(caches) do
        local tier = anchor.cache_tier
        local preset = assert(rules.cache_presets and rules.cache_presets[tier],
            '缺少补给箱配置 cache_presets[' .. tostring(tier) .. ']')
        local obj = reward(raid, at(anchor), preset, 'rogue/cache/' .. i)
        obj.hidden, obj.cache_tier = true, tier
        obj.theme, obj.loot_zone = anchor.theme, anchor.loot_zone
    end
    for i, box in ipairs(ordinary) do
        reward(raid, at(box.anchor), box.preset, 'rogue/box/' .. i, box.bonus)
    end
    if rules.hidden_rooms~=nil then
        for i=1,Check.array(rules.hidden_rooms,'hidden_rooms') do
            local cfg=rules.hidden_rooms[i]
            local anchor=table.remove(unused)
            if anchor then
                hidden_room(raid,cfg,anchor,'rogue/room/'..i)
            else
                for _,site in ipairs(raid.sites) do
                    local item=site.cfg.reward_item
                    if item and item.id==cfg.trigger_item_id then
                        local copy={}
                        for k,v in y3.util.sortPairs(site.cfg) do if k~='reward_item' then copy[k]=v end end
                        site.cfg=copy
                    end
                end
            end
        end
    end
    unused = spawn_merchants(raid, unused)
    y3.ltimer.loop(rules.tick, function(timer)
        if State.ended or State.rogue_raid ~= raid then
            for _, p in y3.util.sortPairs(State.players) do MerchantUI.close(p) end
            return timer:remove()
        end
        Effects.tick(raid,rules.tick)
        tick_merchants(raid, rules.tick)
        for _, site in ipairs(raid.sites) do
            if site.clue and not site.done then site.clue() end
            if site.tick and not site.done then site.tick(rules.tick) end
        end
    end)
    Hud.broadcast('行动开始。右键点击箱子/机关/撤离点可直接交互，M 查看地图，Tab 打开背包。')
    return unused
end

function Raid.interact(p, obj)
    if obj.searcher then return Hud.notify(p.player, '队友正在搜索。') end
    if not obj.gone and State.ready(p) and not Channel.is_busy(p) then obj.action(p, obj) end
end

return Raid
