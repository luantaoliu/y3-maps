-- Deterministic Y3 adapters. Timers are advanced by the tests, without engine physics.
local mode, zone, count = ...
math.randomseed(101)
local events, timers, players, units, clock = {}, {}, {}, {}, 0
local function noop() end
local function sorted(t)
    local keys,i={},0
    for k in next,t do keys[#keys+1]=k end
    table.sort(keys)
    return function()
        i=i+1
        local k=keys[i]
        if k then return k,t[k] end
    end
end
local function schedule(sec,fn,repeatable)
    local t = {source=debug.getinfo(fn,'S').source, sec=sec,fn=fn,repeatable=repeatable,remove=function(self) self.dead=true end}
    timers[#timers+1]=t
    return t
end
local function step(t,n)
    for _=1,n or 1 do
        if t.dead then return end
        clock=clock+t.sec
        t.fn(t)
        if not t.repeatable then t.dead=true end
    end
end
local function point(x,y)
    return {x=x,y=y,get_x=function() return x end,get_y=function() return y end,
        get_distance_with=function(_,p) return math.sqrt((p.x-x)^2+(p.y-y)^2) end,
        get_angle_with=function(_,p) return math.deg(math.atan(p.y-y,p.x-x)) end}
end
local function unit(owner,key,pt)
    local u={id=#units+1,owner=owner,key=key,pt=pt,attrs={['最大生命']=220},hp=220,stop=noop,
        get_facing=function()return 0 end,set_facing=noop,attack_move=noop,move_to_pos=noop,add_tag=noop,
        set_day_vision=function(self,v)self.vision=v end,
        set_point=function(self,p)self.pt=p end,
        get_owner_player=function(self)return self.owner end,
        get_id=function(self)return self.id end,get_point=function(self)return self.pt end,
        is_alive=function(self)return not self.removed end,remove=function(self)self.removed=true end,
        set_attr=function(self,k,v)self.attrs[k]=v end,get_attr=function(self,k)return self.attrs[k] end,
        add_attr=function(self,k,v)self.attrs[k]=(self.attrs[k] or 0)+v end,
        set_hp=function(self,v)self.hp=v end,get_hp=function(self)return self.hp end,
        add_hp=function(self,v)self.hp=math.min(self.attrs['最大生命'] or 9999,(self.hp or 0)+v) end,
        damage=function(self,d) d.target.hit=d.damage d.target.hit_type=d.type d.target.hit_text=d.text_type d.target.hits=(d.target.hits or 0)+1 end}
    units[u.id]=u
    return u
end
local targets={}
local function chain(self) return self end
log={info=noop,error=error}
y3={util={sortPairs=sorted},config={sync={}},const={KeyboardKey=setmetatable({},{__index=function(_,k)return k end}),RoleType={USER=1},RoleStatus={PLAYING=1}},
    player_group={get_all_players=function()return {pick=function()return players end} end},
    player={get_by_id=function(i)return players[i] or {} end},camera={set_camera_follow_unit=noop},
    point={create=point},unit={create_unit=unit},ui={},sound={play=noop,play_3d=noop},particle={create=noop},
    selector={create=function()return {in_range=chain,is_enemy=chain,sort_type=chain,count=chain,pick=function()return targets end} end},
    save_data={load_table_with_cover_enable=function()return nil end,save_table=noop},
    game={current_game_run_time=function()return clock end,set_day_night_time=noop,
        event=function(_,name,k,fn) events[fn and k or name]=fn or k end},
    ltimer={loop_count=noop,wait=schedule,loop=function(sec,fn)return schedule(sec,fn,true)end}}
for i=1,count do
    players[i]={get_controller=function()return 1 end,get_state=function()return 1 end,
        get_id=function()return i end,get_name=function()return 'P'..i end,select_unit=noop,display_message=noop}
end
require('scripts.main')
local State=require('scripts.core.state')
local IDs=require('configs.editor_ids')
local Config=require('configs.expedition')
local Defense=require('scripts.core.defense')
local Archive=require('scripts.meta.archive_system')
local function key(k,i) events[k](nil,{player=players[i or 1]}) end
local function chat(s,i) events['玩家-发送消息'](nil,{player=players[i or 1],str1=s}) end
key('游戏-初始化')
local p,q=State.players[1],State.players[2]
assert(p and State.human_count==count)
if q then chat('-diff 5',2) assert(State.difficulty_level==2) end
for _,ally in ipairs(State.get_active_players()) do
    ally.profile.cash=10000000
    ally.profile.map_extracts={['1']=100,['2']=100,['3']=100}
    ally.profile.map_exp=999999
end
chat('-map '..zone)
chat('-mode '..mode)
p.profile.materials={5,3,2}
chat('-build workshop')
chat('-craft turret')
assert(p.profile.materials[1]==1 and p.profile.materials[2]==1)
chat('-base')
step(timers[#timers])
assert(State.started and State.current_map_id==zone and State.game_mode_id==mode)
chat('-diff 5') chat('-gun scar_h') chat('-extract 1') chat('-power')
assert(State.difficulty_level==2 and p.weapons[2].weapon_id=='mp5k' and not State.extraction.active)
key('Z') assert(p.hold_fire)
local speed=p.hero.attrs['移动速度']
key('LSHIFT') assert(p.hero.attrs['移动速度']<speed)
key('LSHIFT') assert(p.hero.attrs['移动速度']==speed)
key('M')
if mode=='endless_hold' then
    key('X') assert(not State.extraction.active)
    -- v1.4 无尽波间赏金商店验证
    p.cash_earned = 5000
    local b0 = #p.bag
    chat('-ebuy wall')
    assert(#p.bag == b0 + 1 and p.cash_earned == 4100)
    return
end
local expedition_timer=timers[#timers]
if zone==3 then
    assert(not State.power_unlocked)
    for _,z in sorted(State.zombies) do
        if z.cfg.is_boss then events['单位-死亡'](nil,{unit=z.unit,source_unit=p.hero}) end
    end
    assert(State.power_unlocked)
end
if mode=='blitz' then
    events['单位-即将死亡'](nil,{target_unit=p.hero})
    assert(p.downed)
    for _,t in ipairs(timers) do
        if t.source:find('squad_rescue.lua',1,true) then step(t,5) break end
    end
    assert(not p.downed and p.solo_rescue_used and p.hero.hp==77)
end
if zone==2 then
    key('X')
    assert(not State.extraction.active and State.power_switches_req>0)
    for _,u in ipairs(units) do
        if u.key==IDs.units.power_switch then p.hero.pt=u.pt key('F') end
    end
    assert(State.power_switches_on>=State.power_switches_req)
end
if zone~=1 or mode=='blitz' then
    -- 从真实 X 键进入，推进布防、守点、登机和小队结算。
    local controller
    for _,t in ipairs(timers) do
        if t.source:find('extraction_system.lua',1,true) then controller=t end
    end
    local id=zone==1 and 1 or (zone==2 and 2 or 4)
    local ecfg=require('configs.map_zones').EXTRACTION_POINTS[id]
    local dest=IDs.get_point(ecfg.point_key, zone)
    local center=point(dest.x,dest.y)
    p.hero.pt=center
    key('X')
    local x=State.extraction
    assert(x.active and x.point_cfg.id==id and x.stage=='prep')
    step(controller,ecfg.prep_seconds)
    assert(x.stage=='hold')
    p.hero.pt=point(-2000,-4000)
    step(controller)
    assert(x.stage_left_sec==ecfg.hold_seconds and x.paused)
    p.hero.pt=center
    step(controller,ecfg.hold_seconds)
    assert(x.stage=='boarding' and x.spawned_waves[3])
    if zone==3 then step(controller) assert(not p.extracted) end
    for _,ally in ipairs(State.get_active_players()) do ally.hero.pt=center end
    step(controller)
    assert(State.ended and p.extracted and p.settled)
    return
end
local crate
for _,u in ipairs(units) do if u.key==IDs.units.loot_crate then crate=u break end end
local far=point(-9000,-9000)
p.hero.pt=far
key('F') assert(not p.search_box)
p.hero.pt=crate.pt
local limit=p.bag_limit
p.bag_limit=#p.bag
key('F') assert(not p.search_box and not crate.removed)
p.bag_limit=limit
key('F') assert(p.search_box and not crate.removed)
if q then q.hero.pt=crate.pt key('F',2) assert(not q.search_box) end
p.hero.pt=far
step(timers[#timers])
assert(not p.search_box and not crate.removed)
p.hero.pt=crate.pt
key('F')
step(timers[#timers],50)
assert(crate.removed and not p.search_box and p.salvage[1]+p.salvage[2]+p.salvage[3]==1)
State.elapsed_sec=720
local old=#units
step(expedition_timer)
assert(#units==old+3)
for i=old+1,old+3 do
    local u=units[i]
    p.hero.pt=u.pt
    p.cash_earned=3000
    p.bag_limit=50
    key('F')
    step(expedition_timer,36)
    if not u.removed then key('F') end
    assert(u.removed)
end
local Weapon=require('scripts.core.weapon_system')
Weapon.equip(p,'akm',2,true)
p.weapons[2].mag=4
local inv=require('scripts.core.inventory_system')
inv.add_item(p,{kind='weapon',id='m4a1',value=4000})
chat('-equip '..#p.bag)
assert(p.weapons[2].weapon_id=='m4a1')
chat('-equip '..#p.bag)
assert(p.weapons[2].weapon_id=='akm' and p.weapons[2].mag==4)
local ext=State.extraction
local z=unit({},1,point(0,0))
State.zombies[z.id]={unit=z,cfg={}}
targets={z}
p.player.get_mouse_pos=function()return z.pt end
key('SPACE') assert(p.focus==z and not p.hold_fire)
local zones=require('configs.map_zones').EXTRACTION_POINTS
for id=1,4 do
    ext.active,ext.stage,ext.point_cfg,ext.center_point=true,'hold',zones[id],z.pt
    p.hero.pt=z.pt
    Defense.prepare(ext)
    p.hero.hp=100
    key('E') assert(ext.used)
    if id==1 then Defense.wave(ext,{walker=2}) assert(not ext.device) end
    ext.stage_left_sec=10
    Defense.hold_tick(ext)
    if id==2 then assert(p.hero.hp==108) end
    if id==3 then assert(z.hit==1800) end
    if id==4 then assert(z.hit==240) end
end
local function vote()
    ext.stage_left_sec=8
    Defense.hold_tick(ext)
end
vote()
if mode=='blitz' then assert(not ext.votes) return end
key('Y') key('N',2)
ext.stage_left_sec=0 Defense.hold_tick(ext)
assert(ext.extra==0)
for n=1,2 do
    vote() key('Y') key('Y',2)
    ext.stage_left_sec=0 Defense.hold_tick(ext)
    assert(ext.extra==n and ext.stage_left_sec==90)
    assert(ext.emergency[p.player_id]==(n==1))
    if n==1 then
        local size=#p.bag
        key('G')
        step(timers[#timers])
        assert(#p.bag==size and not ext.emergency[p.player_id])
    end
end
vote() assert(not ext.votes and Defense.mult(ext)==3.2)
Defense.prepare(ext)
State.elapsed_sec=State.deadline()-90
vote() assert(not ext.votes)
for i,ally in ipairs({p,q}) do
    ally.exit_id=i==1 and 4 or 1
    ally.bag={{kind='cargo',id='sample',value=Config.cargo.sample.value}}
    ally.cash_earned=0
    ally.profile.cleared_diffs.N2=true
    local cash=ally.profile.cash
    Archive.settle_player(ally,true,2)
    Archive.settle_player(ally,true,2)
    assert(ally.profile.cash-cash==(i==1 and 600000 or 0))
end
-- v1.4 全维度深化专项回归断言（PT-01 ~ PT-12）
(function()
    -- 1. 避难所战术携行挂具(tactical_rig) 叠加验证 & Lv.5 九折验证
    local CampShop = require('scripts.meta.camp_shop')
    local LobbyMeta = require('scripts.meta.lobby_meta')
    local Stash = require('scripts.meta.stash_and_loadout')
    p.profile.cash = 100000
    local lim0 = Stash.recalc_bag_limit(p)
    assert(CampShop.upgrade_hideout(p, 'tactical_rig'))
    assert(Stash.recalc_bag_limit(p) == lim0 + 2)
    assert(p.profile.cash == 100000 - math.floor(9000 * 0.90))
    -- 2. 赛季战令自动同步验证 (-bp)
    local PStore = require('scripts.meta.platform_store')
    assert(PStore.sync_battlepass(p) >= 1)
    -- 3. 8 角色解锁、护甲移速惩罚、[K] 插板修甲、[B] 切换投掷物、[C] 主动技验证
    assert(LobbyMeta.unlock_character(p, 'vanguard'))
    local Armor = require('scripts.core.armor_system')
    assert(Armor.get_pounce_resist(p) == 1.0)
    p.armor = { id = 'eod_juggernaut_v', durability = 100, max_durability = 780 }
    inv.add_item(p, { kind = 'consumable', id = 'armor_plate', value = 450 })
    p.alive, p.downed, p.extracted, p.hero.removed = true, false, false, false
    State.ended = false
    p.busy_until, p.pinned_until = 0, 0
    key('K')
    step(timers[#timers])
    assert(p.armor.durability > 100)
    p.throwables = { frag_grenade = 1, flashbang = 2, smoke_grenade = 0, molotov = 0 }
    p.selected_throwable = 'frag_grenade'
    key('B')
    assert(p.selected_throwable == 'flashbang')
    p.skill_ready_at = 0
    key('C')
    assert((p.temp_shield or 0) == 140)
    -- 4. 配件入包安装 + 替换旧配件退回背包
    inv.add_item(p, { kind = 'attachment', id = 'holo_sight', value = 1900 })
    local idx1 = #p.bag
    chat('-attach ' .. idx1)
    assert(p.weapons[p.active_slot].attachments.optic == 'holo_sight')
    inv.add_item(p, { kind = 'attachment', id = 'thermal_scope', value = 6200 })
    local idx2 = #p.bag
    chat('-attach ' .. idx2)
    assert(p.weapons[p.active_slot].attachments.optic == 'thermal_scope')
    -- 5. 高 RPM 累加器 + 真实伤害 + 原生飘字验证（Vector 1080 RPM -> 1s 内 >= 18 发）
    p.bag_limit = 50
    if q then q.hold_fire = true end
    assert(Weapon.equip(p, 'kriss_vector', p.active_slot, true))
    p.weapons[p.active_slot].mag = 33
    p.hold_fire, p.reloading, p.busy_until, p.pinned_until, p.next_fire_time = false, false, 0, 0, clock
    p.focus, State.squad_focus = nil, nil
    local dummy = unit({}, 1, p.hero.pt)
    State.zombies[dummy.id] = { unit = dummy, cfg = { armor = 24 }, armor = 30 }
    targets = { dummy }
    local wtimer
    for _, t in ipairs(timers) do
        if t.source:find('weapon_system.lua', 1, true) then wtimer = t break end
    end
    step(wtimer, 20)
    assert((dummy.hits or 0) >= 18, 'Vector 1080 RPM 1s shots=' .. tostring(dummy.hits))
    assert(dummy.hit_type == '真实' and dummy.hit_text ~= nil)
    -- 6. 撤离点波次严格递进校验 (#1 < #2 < #3 < #4) & 词缀倍率校验
    local function total_z(eid)
        local n = 0
        for _, w in ipairs(zones[eid].waves) do
            for _, c in sorted(w.counts) do n = n + c end
        end
        return n
    end
    assert(total_z(1) < total_z(2) and total_z(2) < total_z(3) and total_z(3) < total_z(4))
    State.active_mutators = { storm_blackout = true, toxic_boomers = true }
    ext.point_cfg, ext.extra = zones[1], 0
    assert(math.abs(Defense.mult(ext) - 1.45) < 1e-6)
end)()
