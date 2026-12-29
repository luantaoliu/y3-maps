local ROOT = (...):match('^(.*)scripts%.') or ''
local Gear = require(ROOT .. 'configs.rogue_gear')
local Weapons = require(ROOT .. 'configs.weapons')
local State = require(ROOT .. 'scripts.core.state')
local Hud = require(ROOT .. 'scripts.ui.hud_bridge')
local Combat = require(ROOT .. 'scripts.core.combat')
local Inventory = require(ROOT .. 'scripts.core.inventory_system')
local Effects = {}

local function radial(pt, radius, distance, source, inward)
    for _, z in y3.util.sortPairs(State.zombies) do
        if z.unit:is_alive() then
            local at=z.unit:get_point()
            local d=at:get_distance_with(pt)
            if d<=radius then
                local angle=inward and at:get_angle_with(pt) or pt:get_angle_with(at)
                State.world:shove(z.entity,angle,inward and math.min(d,distance) or distance,source)
            end
        end
    end
end

function Effects.on_kill(effect, point, source, rng)
    if effect.chance then
        if rng==nil then rng=math.random end
        local roll=rng()
        assert(type(roll)=='number' and roll>=0 and roll<1,'击杀特效 rng 必须返回 [0,1) 内的数')
        if roll>=effect.chance then return end
    end
    if effect.stimulus then return Combat.apply_on_hit(effect,point,source,1) end
    local left=effect.duration
    Hud.spawn_vfx(effect.vfx,point,{time=left})
    y3.ltimer.loop(effect.interval,function(timer)
        if State.ended then return timer:remove() end
        radial(point,effect.radius,effect.pull,source,true)
        left=left-effect.interval
        if left<=0 then timer:remove() end
    end)
end

function Effects.revive(p)
    local cfg=Gear.passive(p,'revive')
    if not cfg or p.rogue.revived then return false end
    p.rogue.revived=true
    p.rogue.immune_until=y3.game.current_game_run_time()+cfg.duration
    p.hero:set_hp(p.hero:get_attr('最大生命'))
    Combat.release_pin(p)
    radial(p.hero:get_point(),cfg.radius,cfg.push,Combat.source_of(p),false)
    Hud.notify(p.player,'不死之心已触发，生命已恢复。')
    return true
end

local function repair(p,cfg)
    local best,ratio
    for _, f in y3.util.sortPairs(State.fortifications) do
        if cfg.kinds[f.cfg.kind] and f.unit:is_alive() and f.point:get_distance_with(p.hero:get_point())<=cfg.radius then
            local r=f.unit:get_hp()/f.unit:get_attr('最大生命')
            if r<1 and (not ratio or r<ratio) then best,ratio=f.unit,r end
        end
    end
    if best then best:add_hp(best:get_attr('最大生命')*cfg.ratio) end
end

local function supply(p,cfg)
    for _, ally in ipairs(State.get_active_players()) do
        local slot=ally.weapons[ally.active_slot]
        if slot and not slot.unlimited then
            local id=Weapons.get(slot.weapon_id).ammo_type
            Inventory.add_ammo(ally,id,math.ceil(Inventory.ammo_cap(ally,id)*(ally==p and cfg.ratio or cfg.share)))
        end
    end
end

local function periodic(p,key,dt,fn)
    local cfg=Gear.passive(p,key)
    if not cfg then p.rogue[key]=nil return end
    local elapsed=(p.rogue[key] or 0)+dt
    while elapsed>=cfg.interval do
        fn(p,cfg)
        elapsed=elapsed-cfg.interval
    end
    p.rogue[key]=elapsed
end

function Effects.tick(raid,dt)
    local now=y3.game.current_game_run_time()
    for _, p in ipairs(State.get_active_players()) do
        if State.ready(p) and p.rogue then
            periodic(p,'repair',dt,repair)
            periodic(p,'supply',dt,supply)
            local c=Gear.passive(p,'time_warp')
            if c and now>=(p.rogue.warp_ready or 0) and p.hero:get_hp()<p.hero:get_attr('最大生命')*c.below then
                p.rogue.warp_ready=now+c.cooldown
                raid.warp_until,raid.factor=now+c.duration,c.factor
                Hud.broadcast('时间沙漏生效，感染者行动减缓。')
            end
            local scan=Gear.passive(p,'scan')
            if scan then
                p.rogue.seen=p.rogue.seen or {}
                for _, obj in ipairs(raid.objects) do
                    if not obj.gone and not p.rogue.seen[obj] and obj.point:get_distance_with(p.hero:get_point())<=scan.radius then
                        p.rogue.seen[obj]=true
                        Hud.spawn_vfx(scan.vfx,obj.point,{time=scan.duration})
                    end
                end
            end
        end
    end
    if not raid.warp_until then return end
    local active=now<raid.warp_until
    for _,z in y3.util.sortPairs(State.zombies) do
        local u=z.unit
        if u:is_alive() then
            if active and not z.warp then
                z.interval=u:get_attr('攻击间隔')
                z.warp=raid.factor
                if z.interval>0 then u:set_attr('攻击间隔',z.interval/z.warp) end
                Combat.refresh_zombie_speed(z)
            elseif not active and z.warp then
                if z.interval>0 then u:set_attr('攻击间隔',z.interval) end
                z.warp=nil
                Combat.refresh_zombie_speed(z)
            end
        end
    end
    if not active then raid.warp_until=nil end
end

return Effects
