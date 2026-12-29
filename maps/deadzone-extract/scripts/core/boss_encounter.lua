-- 每次召唤独立保存阶段和预警。由事件的 tick 推进，事件结束后不再调度。
local ROOT = (...):match('^(.*)scripts%.') or ''
local Check = require(ROOT .. 'scripts.core.loot_checks')
local State = require(ROOT .. 'scripts.core.state')
local Combat = require(ROOT .. 'scripts.core.combat')
local City = require(ROOT .. 'scripts.core.city')
local AI = require(ROOT .. 'scripts.core.zombie_ai')
local Enemies = require(ROOT .. 'configs.zombies')
local Laws = require(ROOT .. 'configs.world_laws')
local Hud = require(ROOT .. 'scripts.ui.hud_bridge')
local Boss = {}

local function positive(n, field)
    assert(type(n)=='number' and n>0 and n<math.huge, field .. ' 必须是有限正数')
end

function Boss.validate(cfg)
    assert(type(cfg)=='table','encounter 必须是配置表')
    positive(cfg.radius,'encounter.radius')
    local previous
    for i=1,Check.array(cfg.phases,'phases') do
        local phase = cfg.phases[i]
        assert(type(phase)=='table','phases[' .. i .. '] 必须是阶段表')
        Check.id(phase.hint,'phase.hint')
        Check.probability(phase.hp,'phase.hp')
        assert(i==1 and phase.hp==1 or previous and phase.hp<previous and phase.hp>0,
            'phase.hp 必须从 1 开始严格递减且大于 0')
        previous = phase.hp
        if phase.wave ~= nil then
            local wave = phase.wave
            assert(type(wave)=='table','phase.wave 必须是援军配置表')
            assert(Check.array(wave.angles,'wave.angles')>0,'wave.angles 不能为空')
            for _, angle in ipairs(wave.angles) do
                assert(type(angle)=='number' and math.abs(angle)<math.huge,'wave.angles 必须为有限角度')
            end
            positive(wave.distance,'wave.distance')
            assert(type(wave.enemies)=='table','wave.enemies 必须是怪物数量表')
            for id, count in next, wave.enemies do
                assert(Enemies.LIST[id], '未知援军 ' .. tostring(id))
                Check.integer(count,id,0)
            end
        end
        if phase.hazard ~= nil then
            local h = phase.hazard
            assert(type(h)=='table','phase.hazard 必须是环境配置表')
            assert(Laws.media[h.medium], '未知环境介质 ' .. tostring(h.medium))
            positive(h.radius,'hazard.radius')
            positive(h.ttl,'hazard.ttl')
        end
        if phase.charge ~= nil then
            local c = phase.charge
            assert(type(c)=='table','phase.charge 必须是冲锋配置表')
            for _, key in ipairs({'delay','interval','radius','damage','range'}) do positive(c[key],'charge.' .. key) end
            assert(c.interval>c.delay,'charge.interval 必须大于预警时长')
            if c.burst~=nil then assert(Laws.bursts[c.burst],'未知冲锋爆发 '..tostring(c.burst)) end
            Check.id(c.vfx,'charge.vfx')
        end
        if phase.enrage ~= nil then
            assert(type(phase.enrage)=='table','phase.enrage 必须是狂暴配置表')
            positive(phase.enrage.delay,'enrage.delay')
            positive(phase.enrage.speed_mult,'enrage.speed_mult')
            positive(phase.enrage.damage_mult,'enrage.damage_mult')
        end
    end
end

function Boss.start(unit, home, cfg, closest)
    local z = assert(State.zombies[unit:get_id()], '头目尚未登记')
    local fight = {phase=0, time=0}
    local summoned = {}
    local speed, attack = z.base_speed, unit:get_attr('物理攻击')
    local function enter(index, point)
        local phase = cfg.phases[index]
        fight.phase, fight.target, fight.next_charge = index, nil, fight.time
        fight.enrage_at = phase.enrage and fight.time + phase.enrage.delay
        z.base_speed = speed
        unit:set_attr('物理攻击',attack)
        Combat.refresh_zombie_speed(z)
        local hint = phase.hint
        if phase.enrage then hint = hint .. ' 距离狂暴 ' .. phase.enrage.delay .. ' 秒。' end
        Hud.broadcast(hint)
        local wave = phase.wave
        -- 援军入场后独立存活，避免反复跨越战区边界堆叠同一批援军。
        if wave and not summoned[index] then
            summoned[index] = true
            AI.spawn_horde_staggered(point,wave.angles,wave.enemies,wave.distance)
        end
        local h = phase.hazard
        if h then State.world:spill(h.medium,point:get_x(),point:get_y(),h.radius,{ttl=h.ttl,source=Combat.HORDE}) end
    end
    function fight.tick(dt)
        if not unit:is_alive() or State.ended then return end
        local player = closest(home,cfg.radius)
        if not player then
            fight.target = nil
            if fight.phase>0 then
                unit:set_hp(unit:get_attr('最大生命'))
                unit:set_point(home,true)
                unit:stop()
                z.base_speed, fight.phase, fight.enrage_at = speed, 0, nil
                unit:set_attr('物理攻击',attack)
                Combat.refresh_zombie_speed(z)
                Hud.broadcast('小队已撤出战区，头目恢复了生命。')
            end
            return
        end
        fight.time = fight.time + dt
        local fraction = unit:get_hp()/unit:get_attr('最大生命')
        local index = fight.phase
        while cfg.phases[index+1] and fraction<=cfg.phases[index+1].hp do index=index+1 end
        if index>fight.phase then enter(index,unit:get_point()) end
        local phase = cfg.phases[index]
        if not phase then return end
        if fight.enrage_at and fight.time>=fight.enrage_at then
            fight.enrage_at = nil
            z.base_speed = speed * phase.enrage.speed_mult
            unit:set_attr('物理攻击',attack * phase.enrage.damage_mult)
            Combat.refresh_zombie_speed(z)
            Hud.broadcast('头目已狂暴，移动速度和攻击力提高！')
        end
        local c = phase.charge
        if not c or (z.stunned_until or 0)>y3.game.current_game_run_time() then
            fight.target = nil
            return
        end
        if fight.target and fight.time>=fight.land_at then
            local point = fight.target
            fight.target = nil
            unit:set_point(point,true)
            if c.burst then State.world:burst(c.burst,point:get_x(),point:get_y(),{source=Combat.HORDE}) end
            for _, p in ipairs(State.get_active_players()) do
                if State.ready(p) and p.hero:get_point():get_distance_with(point)<=c.radius then
                    Combat.hit_player(p,c.damage * State.difficulty_cfg.zombie_dmg_mult,{attacker=unit})
                end
            end
        elseif not fight.target and fight.time>=fight.next_charge then
            local pt = player.hero:get_point()
            if unit:get_point():get_distance_with(pt)>c.range then return end
            fight.target = City.open_point(pt:get_x(),pt:get_y())
            fight.land_at, fight.next_charge = fight.time+c.delay, fight.time+c.interval
            Hud.spawn_vfx(c.vfx,fight.target,{time=c.delay})
            Hud.broadcast(Hud.display_name(player) .. ' 被头目锁定，离开标记区域！')
        end
    end
    return fight
end

return Boss
