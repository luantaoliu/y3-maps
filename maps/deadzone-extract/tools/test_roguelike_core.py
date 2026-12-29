"""uv run --with lupa python tools/test_roguelike_core.py"""

from pathlib import Path

from lupa.lua54 import LuaRuntime

ROOT = Path(__file__).resolve().parents[1]

SPEC = r"""
local generate = require('scripts.core.loot_generator').generate
local Tracker = require('scripts.core.pity_tracker')
local Chest = require('scripts.core.chest_spawner')
local Secret = require('scripts.core.secret_trigger')
local Bus = require('scripts.core.event_bus')
local Prng = require('shared.scripts.world.prng')
local rules = require('configs.pity_rules')
local rarities = require('configs.loot_tables').rarities
local function fails(field, fn)
    local ok, err = pcall(fn)
    assert(not ok and tostring(err):find(field, 1, true), field .. ': ' .. tostring(err))
end
local function zero() return 0 end
local function slot(rarity, types)
    return { rarity = rarity, types = types, chance = 1, count = 1 }
end

assert(table.concat(rarities, ',') == 'common,uncommon,rare,epic,legendary,red')
local slots = {
    slot('red', {'weapon', 'accessory'}),
    {rarity='legendary', chance=0, count=1},
    {rarity='epic', chance=1, count=2, types={'attachment','armor'}},
}
for players = 1, 4 do
    local items = generate{slots=slots, pool='military', exclude_ids={'railgun','judgement','void_rifle'},
        rng=zero, player_scale=players}
    assert(#items == 3 and items[1].type == 'accessory')
    assert(items[2].rarity == 'epic' and items[3].type == 'armor')
    items[1].tags[1] = 'mutated'
    assert(#generate{slots={slot('red', {'accessory'})}}[1].tags == 0)
end
assert(#generate{slots={}} == 0)
assert(generate{source='t3_region', count=1, rng=zero}[1].rarity == 'common')
local batch = generate{source={common=1}, count=3, guaranteed_rarity='epic', rng=zero}
assert(#batch == 3 and batch[1].rarity == 'epic' and batch[2].rarity == 'common')
assert(generate{source={red=1}, count=1, guaranteed_rarity='rare'}[1].rarity == 'red')
-- 红色没有护甲。剩余武器与饰品应该按 1:3 分配。
local pool = {armor=999, weapon=1, accessory=3}
local function red(n)
    return generate{source={red=1}, count=1, pool=pool, rng=function() return n end}[1].type
end
assert(red(0.24) == 'weapon' and red(0.25) == 'accessory')
local function only(...)
    local list, wanted = {}, {}
    for _,id in ipairs({...}) do wanted[id]=true end
    for _,item in ipairs(require('configs.loot_tables').items) do
        if wanted[item.id] then list[#list+1]=item end
    end
    return list
end
local locked = {items=only('rifle','capacitor'), source={legendary=1}, count=1, pool={weapon=1, accessory=10}, rng=zero}
assert(generate(locked)[1].id == 'rifle')
locked.exclude_ids = {rifle=true}
fails('无可用物品', function() generate(locked) end)
locked.unlocked_achievements = {restart_abyss=true}
assert(generate(locked)[1].id == 'capacitor')
for _, case in ipairs({
    {'二选一', {}}, {'二选一', {slots={}, source='t3_region'}},
    {'数组', {slots=false}}, {'空洞', {slots={[2]=slot('rare')}}},
    {'types', {slots={slot('epic', {})}}}, {'rarity', {slots={slot('red_loot')}}},
    {'chance', {slots={{rarity='rare', count=1, chance=1.1}}}},
    {'count', {source='t3_region', count=0.5}}, {'source', {source={}, count=1}},
    {'pool', {slots={}, pool={}}}, {'pool', {slots={}, pool=false}},
    {'权重', {source={rare=-1}, count=1}}, {'loot_mode', {slots={}, loot_mode='solo'}},
    {'rng', {slots={slot('common')}, rng=function() return 1 end}},
    {'guaranteed_rarity', {source='t3_region', count=1, guaranteed_rarity=false}},
}) do
    fails(case[1], function() generate(case[2]) end)
end
print('PASS 两种掉落模式、共享、重分配、过滤与参数校验')

local tracker = Tracker.new(rules)
local function query() return tracker:query('chest_high') end
local spec = {source={common=1}, count=3, rng=zero, pity={tracker=tracker, key='chest_high'}}
for n=1,7 do
    assert(not query().hard and generate(spec)[1].rarity == 'common')
    assert(query().misses == n and math.abs(query().bonus - math.max(0,n-3)*0.12) < 1e-9)
end
assert(query().hard and tracker:query('boss_red').misses == 0)
local saved = tracker:serialize()
spec.guaranteed_rarity = 'rare'
local hard = generate(spec)
assert(hard[1].rarity == 'epic' and hard[2].rarity == 'common' and query().misses == 0)
tracker = Tracker.new(rules, saved)
assert(query().hard)
local forced = {slots={slot('common')}, pity={tracker=tracker,key='chest_high'}, items=only('pistol','plate'), exclude_ids={'plate'}}
fails('无可用物品', function() generate(forced) end)
assert(query().hard)
forced.exclude_ids = {}
assert(generate(forced)[1].rarity == 'epic' and query().misses == 0)
tracker:record('boss_red','legendary')
tracker:reset('boss_red')
assert(tracker:query('boss_red').misses == 0)
local mixed = {items=only('pistol','vest','plate','rifle'), slots={slot('common',{'weapon'}), slot('uncommon',{'armor'})},
    pity={tracker=Tracker.new(rules, saved), key='chest_high'}}
local upgraded = generate(mixed)
assert(upgraded[1].rarity == 'common' and upgraded[2].id == 'plate')
mixed.slots = {{rarity='common', types={'weapon'}, chance=0, count=2}}
mixed.pity.tracker = Tracker.new(rules, saved)
local extra = generate(mixed)
assert(#extra == 1 and extra[1].id == 'rifle')
local soft = {source={common=9,epic=1}, count=1, rng=function() return 0.8 end, pity=forced.pity}
for i=1,4 do assert(generate(soft)[1].rarity == 'common') end
assert(generate(soft)[1].rarity == 'epic' and query().misses == 0)
tracker:record('chest_high','common')
tracker:record('chest_high','red')
assert(query().misses == 0)
fails('pity.key', function() tracker:query('unknown') end)
fails('soft_step', function() Tracker.new({bad={target_min_rarity='red',soft_start=0,hard_limit=1,soft_step=-1}}) end)
print('PASS 按批次保底、软保底概率、硬保底、存档及重置')

local point = {x=1,z=2}
local rng = Prng.new(2026)
local tiers = {
    {'tier1_white', 1,.40,.10,0,0,0},
    {'tier2_green', 0,1,.45,.08,0,0},
    {'tier3_blue', 0,0,1,.35,.06,0},
    {'tier4_purple', 0,0,0,1,.30,.04},
    {'tier5_gold', 0,0,0,1,1,.25},
    {'tier6_red', 0,0,0,1,.80,1},
}
for _, tier in ipairs(tiers) do
    local totals = {0,0,0,0,0,0}
    for i=1,1000 do
        local chest = Chest.create{point=point, preset=tier[1], rng=rng}
        assert(chest.point == point and chest.loot_mode == 'shared' and chest.open_time > 0)
        local seen = {}
        for _, item in ipairs(chest:open()) do
            assert(not seen[item.rarity])
            seen[item.rarity] = true
            if tier[1] == 'tier6_red' and item.rarity == 'red' then
                assert(item.type == 'weapon' or item.type == 'accessory')
            end
        end
        for j, rarity in ipairs(rarities) do
            if seen[rarity] then totals[j] = totals[j] + 1 end
        end
    end
    for i=1,6 do
        local p = tier[i+1]
        assert(math.abs(totals[i]-1000*p) <= 5*math.sqrt(1000*p*(1-p)), tier[1] .. rarities[i])
    end
    print('PASS', tier[1], '白/绿/蓝/紫/金/红', table.concat(totals,'/'))
end
Chest.begin_round()
local drops = {}
Bus.on('key_dropped', function(ev) table.insert(drops, ev.key_id) end)
local c = Chest.create{point=point, preset='tier5_gold', lock_id='north', lock_hint='北门',
    slots={slot('common')}, pity=forced.pity}
local items, err, hint = c:open()
assert(not items and err == 'locked' and hint == '北门' and query().misses == 0)
local function kill(id)
    Bus.emit('zombie_killed', {zdata={cfg={drop_key_id=id}}, killer_pdata={pid=2}})
end
kill(nil)
kill('south')
assert(not c:open() and not Chest.can_open('north'))
kill('north')
kill('north')
assert(#drops == 2 and drops[2] == 'north' and Chest.can_open('north'))
assert(c:open()[1].rarity == 'common' and not c:open() and query().misses == 1)
assert(#Chest.create{point=point, preset='tier6_red', slots={}}:open() == 0)
Chest.begin_round()
assert(not Chest.can_open('north') and Chest.can_open(nil))
Chest.grant_key('event')
assert(Chest.can_open('event'))
fails('drop_key_id', function() Chest.on_monster_killed{drop_key_id=false} end)
print('PASS 钥匙掉落、共享门锁、显式覆盖与防重复领取')

local log = {}
local function push(s) table.insert(log,s) end
Secret.register{trigger_item_id='signal', on_use_combat_effect='emp', reveal_fog_zone='fog',
    radio_hint='radio', spawn_event={type='boss'}, achievement_id='ach'}
local ctx = {on_use_combat_effect=push, reveal_fog_zone=push, radio_hint=push,
    spawn_event=function(e) push(e.type) end}
assert(not Secret.on_item_used('other', ctx))
fails('on_achievement', function() Secret.on_item_used('signal', ctx) end)
assert(#log == 0)
ctx.on_achievement = push
assert(Secret.on_item_used('signal',ctx) and not Secret.on_item_used('signal',ctx))
assert(table.concat(log,',') == 'emp,fog,radio,boss,ach')
Secret.register{trigger_item_id='again', once=false, spawn_event=function(c) push(c.label) end}
for i=1,2 do assert(Secret.on_item_used('again',{label='repeat'})) end
assert(#log == 7)
Secret.clear()
assert(not Secret.on_item_used('again'))
print('PASS 隐藏任务回调顺序、一次性触发与重复使用')
"""


SHARED_BOXES = r"""
    local M=require('tools.y3_mock')
    M.bind_assets('bound')
    local m=M.install{players=count}
    require('scripts.main')
    local S=require('scripts.core.state')
    m.start()
    for _,p in M.sorted(S.players) do
        p.profile.map_extracts={['1']=9,['2']=9,['3']=9}
        p.profile.first_clears={['1']=true,['2']=true,['3']=true}
    end
    m.chat('-map '..mapid)
    m.chat('-rogue')
    m.chat('-seed 582914')
    m.chat('-lock_loot')
    for i=1,count do m.chat('-ready',i) end
    m.advance(.01)
    assert(S.current_map_id==mapid and #S.rogue_raid.sites==7)
    local boxes, trace={},{}
    for _, obj in ipairs(require('scripts.core.airdrop_and_crates').list()) do
        if obj.chest then table.insert(boxes,obj) end
    end
    assert(#boxes==6)
    for i=1,#boxes do
        local b=boxes[count%2==0 and i or #boxes-i+1]
        local ids={b.stream,b.point:get_x(),b.point:get_y()}
        for _, item in ipairs(b.chest:open()) do table.insert(ids,item.id) end
        table.insert(trace,table.concat(ids,'/'))
    end
    table.sort(trace)
    return table.concat(trace,';')
    """


def check_shared_boxes():
    from test_gameplay import runtime

    for map_id in (1, 2, 3):
        runs = []
        for players in range(1, 5):
            lua = runtime()
            lua.globals().mapid = map_id
            lua.globals().count = players
            runs.append(lua.execute(SHARED_BOXES, name="shared_boxes"))
        assert len(set(runs)) == 1, (map_id, runs)
        print(f"PASS 图{map_id} 在 1~4 人、正反开箱顺序下位置与物品一致")


if __name__ == "__main__":
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.globals().package.path = f"{ROOT}/?.lua;{ROOT.parents[1]}/?.lua"
    lua.execute(SPEC, name="roguelike_core")
    check_shared_boxes()
