"""山地生成回归。加 --stress 批量检查 100 组布局，依赖与 test_gameplay.py 一致。"""

import argparse
import json
import tempfile
from pathlib import Path

from generate_map import Mountain, Settings, generate
from test_gameplay import runtime
from y3_import import load_pack, mountain_lua


def check_game(pack, *, raid=False):
    with tempfile.TemporaryDirectory() as folder:
        path = Path(folder) / "scene.json"
        path.write_text(json.dumps(pack), encoding="utf8")
        baked = mountain_lua(load_pack(path))
    lua = runtime()
    lua.execute("package.preload['configs.baked_city'] = function() " + baked + " end")
    lua.execute("""
        require("tools.y3_mock").install({players=2,physics=true})
        local data = require("configs.baked_city")
        local city = require("scripts.core.city")
        local cfg = require("configs.maps_roster").get(1)
        local l = city.generate(cfg,42)
        assert(#city.map_cfg.extraction_ids == data.extraction_count and #cfg.extraction_ids==4)
        assert(l.width==#data.rows and l.cell==140)
        local gen = require("shared.scripts.world.city_generator")
        local spawn = l.landmarks.squad_spawn
        local reached = gen.flood(l,spawn.x,spawn.y)
        local candidates = {}
        for _,c in ipairs(data.exit_candidates or {}) do
            local idx=c[3]*l.width+c[2]+1
            assert(reached[idx], '关闸后撤离候选不可达')
            candidates[idx]=c[1]
        end
        local dynamic = 0
        for _,site in ipairs(data.sites) do
            local p = l.landmarks[site[1]]
            local _,index = gen.cell_at(l,p.x,p.y)
            assert(reached[index])
            if p.exit_kind then
                assert(candidates[index]==p.exit_kind)
                dynamic=dynamic+1
            else
                assert(index==site[3]*l.width+site[2]+1)
            end
        end
        if data.exit_candidates then assert(dynamic==data.extraction_count) end
        assert(#l.cache_guards==3*data.cache_count)
        local expected = {}
        for _,c in ipairs(data.caches) do expected[c[2]*l.width+c[1]+1]=c[3] end
        local found = 0
        for _,box in ipairs(l.crates) do
            if box.hidden then
                local _,idx = gen.cell_at(l,box.x,box.y)
                assert(box.cache_tier==expected[idx])
                found = found + 1
            end
        end
        assert(found==data.cache_count)
        for _,guard in ipairs(l.cache_guards) do
            local _,index = gen.cell_at(l,guard.x,guard.y)
            assert(reached[index])
        end
        for _,list in ipairs({l.crates,l.spawns,l.prop_slots}) do
            assert(#list>0)
            for _,p in ipairs(list) do
                local _,index = gen.cell_at(l,p.x,p.y)
                assert(reached[index])
            end
        end
    """)
    if raid:
        lua = runtime()
        lua.execute("package.preload['configs.baked_city'] = function() " + baked + " end")
        opts = lua.table_from(
            dict(map=1, mode="standard", players=2, seed=21, tough=True, exit=4, assets="bound")
        )
        print(lua.execute(Path(__file__).with_name("raid_soak.lua").read_text(encoding="utf8"), opts))


def check_live_caches(pack, players, *, finish=False):
    """按实际发车流程核对分级箱，并可在全新 Lua 环境重读撤离档案。"""
    baked = mountain_lua(pack)

    def start_vm():
        lua = runtime()
        lua.execute("package.preload['configs.baked_city'] = function() " + baked + " end")
        return lua

    lua = start_vm()
    saves, points, entry = lua.execute("""
        local n, finish = ...
        math.randomseed(7)
        local mock = require('tools.y3_mock')
        mock.bind_assets('bound')
        local m = mock.install({players=n, dynamic_ui=finish})
        require('scripts.main')
        m.start()
        m.chat('-seed 582916')
        m.chat('-lock_loot')
        for pid=1,n do m.chat('-ready',pid) end
        m.advance(0.1)
        local state = require('scripts.core.state')
        local city = require('scripts.core.city')
        local raid = assert(state.rogue_raid)
        local expected, boxes = {}, {}
        local function key(x,y) return x..'/'..y end
        for _,a in ipairs(city.layout.crates) do
            if a.cache_tier then expected[key(a.x,a.y)] = a.cache_tier end
        end
        for _,obj in ipairs(require('scripts.core.airdrop_and_crates').list()) do
            local k = key(obj.point:get_x(),obj.point:get_y())
            if obj.cache_tier or expected[k] then
                assert(obj.cache_tier==expected[k] and obj.hidden and not obj.visible, '补给点错位或被占用')
                assert(obj.chest.preset==raid.rules.cache_presets[obj.cache_tier])
                expected[k]=nil
                boxes[#boxes+1]=obj
            end
        end
        assert(not next(expected) and #boxes==require('configs.baked_city').cache_count)
        if not finish then return false,false,false end

        -- 只测交互与结算，移动到目标并提高生命值，战斗难度由整局模拟另测。
        local p=state.players[1]
        p.hero.attrs['最大生命'],p.hero.hp=1e9,1e9
        p.bag_limit=50
        local economy=require('scripts.core.economy')
        local presets=require('configs.chest_presets')
        local entry
        for _,obj in ipairs(boxes) do
            p.hero:set_point(obj.point)
            local before=#p.bag
            m.key('F')
            assert(p.busy_action=='search' and not obj.chest.opened)
            m.advance(obj.chest.open_time+0.2)
            assert(obj.gone and obj.chest.opened and #p.bag>before)
            local guaranteed=presets[obj.chest.preset].rarity
            local found=false
            for i=before+1,#p.bag do
                local item=p.bag[i]
                if economy.rarity(item)==guaranteed then
                    found=true
                    entry=item.kind..'/'..(item.unique_id or item.id)
                end
            end
            assert(found, '未获得保底品质 '..guaranteed)
            assert(not obj.chest:open(), '已领完的补给箱重复发奖')
        end
        p.hero:set_point(city.landmark_point('extract_tunnel'))
        m.key('X')
        assert(p.busy_action=='call_extract')
        m.advance(3)
        local ext=state.extraction
        assert(ext.active and ext.stage=='prep')
        m.advance(ext.stage_left_sec+ext.duration+5)
        assert(state.ended and p.extracted and p.result.saved and p.result.points>0)
        assert(p.profile.roguelike.codex[entry])
        require('scripts.ui.raid_ui').view(1).nodes.back.click()
        m.advance(1)
        assert(m.restarted)
        return m.saves,p.result.points,entry
    """, players, finish)
    if finish:
        new = start_vm()
        # 存档槽只有整数和分块字符串，跨虚拟机复制时保留数字键。
        slots = new.table()
        for key, value in saves.items():
            slots[key] = new.table_from(dict(value.items())) if hasattr(value, "items") else value
        new.execute("""
            local saves,points,entry=...
            local mock=require('tools.y3_mock')
            mock.bind_assets('bound')
            local m=mock.install({players=1,saves=saves})
            require('scripts.main')
            m.start()
            local p=require('scripts.core.state').players[1]
            local saved=p.profile.roguelike
            assert(p.profile.map_extracts['1']==1)
            assert(saved.points==points and saved.maps['1'].clears==1 and saved.codex[entry])
            m.chat('-train')
            m.chat('-ready')
            local rules=require('configs.rogue_growth')
            assert(p.profile.roguelike.points==points-rules.training[1])
            assert(p.growth.reload==rules.roles.assault.levels[1])
            assert(#p.bag==#rules.supplies and not p.weapons[2] and #p.rogue.accessories==0)
        """, slots, points, entry)


def test_shipped_caches():
    for size in (250, 400):
        pack = load_pack(Path(__file__).resolve().parents[1] / f"assets/scenes/mountain_t1_{size}.json")
        for players in (1, 2, 4):
            check_live_caches(pack, players, finish=players == 1)
        print(f"PASS {size} 米成品包单人开箱撤离、读档训练再出发，双人及四人分级补给点")


def test_reward_regions():
    # 包括内陆和红色等级。地图策略不得重排传入等级或减少点数。
    regions = [[20, 20, 4], [-60, 20, 1], {"x": 36, "z": -60, "tier": 3}, [-80, -80, 2]]
    pack = generate(river_count=2, reward_regions=regions)
    data = pack["layout"]
    assert data["cache_tiers"] == [4, 1, 3, 2] and data["cache_count"] == 4
    model = Mountain(Settings(river_count=2))
    assert data["caches"] == [model.cell(x, z) for x, z in [(20, 20), (-60, 20), (36, -60), (-80, -80)]]
    check_game(pack)
    check_live_caches(pack, 1, finish=True)
    check_live_caches(generate(reward_regions=[]), 2)

    def custom_map(terrain):
        assert terrain.cfg.width == 400 and terrain.road
        return regions

    assert model.build_layout(custom_map) == data
    assert not Mountain(Settings()).build_layout([])["caches"]
    for invalid in ([[20, 20, 5]], [[20, 20, 0]], [[20, 20, 1], [20, 20, 3]], [[999, 12, 2]], [[20, 20, True]]):
        try:
            Mountain(Settings(river_count=2)).build_layout(invalid)
        except ValueError as e:
            assert "reward_regions" in str(e)
        else:
            raise AssertionError(invalid)
    print("PASS 坐标数组、地图回调、空数组、错误拦截及 Lua 实际奖励等级")


def test_forest_caches():
    pack = generate(river_count=2)
    assert len(pack["layout"]["caches"]) == 6
    assert pack["layout"]["cache_count"] == 3
    check_game(pack, raid=True)
    trial = runtime()
    trial.execute("package.preload['configs.baked_city'] = function() " + mountain_lua(pack) + " end")
    trial.execute("""
        local Mock = require("tools.y3_mock")
        Mock.bind_assets("bound")
        local m = Mock.install({players=2,dynamic_ui=true})
        require("scripts.main")
        m.start()
        m.chat("-rogue")
        m.chat("-ready",1)
        m.chat("-ready",2)
        m.advance(0.1)
        local state = require("scripts.core.state")
        local raid = assert(state.rogue_raid)
        assert(raid.rooms.infrared and raid.rooms.passcard)
        local sites = {}
        for _,site in ipairs(raid.sites) do sites[site.cfg.kind]=site end
        local station, secret = sites.switch, sites.secret
        assert(station.cfg.reward_item.id=="weather_box" and secret.cfg.name=="雪崩暴君")
        local p = state.players[1]
        p.hold_fire,p.bag_limit=true,50
        local function visit(obj)
            p.hero:set_point(obj.point)
            m.key("F")
        end
        visit(station.obj)
        for _,node in ipairs(station.nodes) do visit(node) end
        visit(station.reward)
        m.advance(4.3)
        assert(p.bag[#p.bag].id==secret.cfg.trigger_item_id)
        m.chat("-use_secret "..#p.bag)
        assert(raid.revealed["北坡"] and secret.guard and secret.guard:is_alive())
    """)
    print("PASS 雾松岭肉鸽双人气象站、黑匣子、北坡揭雾与头目召唤")
    lua = runtime()
    lua.execute("package.preload['configs.baked_city'] = function() " + mountain_lua(pack) + " end")
    lua.execute("""
        local Mock = require("tools.y3_mock")
        Mock.bind_assets("bound")
        local M = Mock.install({players=2,physics=true})
        require("scripts.main")
        M.start()
        M.chat("-ready",1)
        M.chat("-ready",2)
        M.advance(2.01)
        local city = require("scripts.core.city")
        local state = require("scripts.core.state")
        local crates = require("scripts.core.airdrop_and_crates").list()
        local seen, count = {}, 0
        for _,box in ipairs(crates) do
            if box.hidden then
                assert(box.loot_zone=="red" and box.theme=="precinct")
                assert(not seen[box.cache_tier])
                seen[box.cache_tier]=true
                count=count+1
            end
        end
        assert(count==3, "补给箱数量 " .. count)
        local guards = 0
        for _,spot in ipairs(city.layout.cache_guards) do
            for _,z in pairs(state.zombies) do
                if z.unit:get_point():get_distance_with(y3.point.create(spot.x,spot.y,0)) < 100 then
                    guards=guards+1
                    break
                end
            end
        end
        assert(guards==9, "守卫数量 " .. guards)
        local seeds = require("scripts.core.seeds")
        local function chosen(seed)
            seeds.loot = seed
            local layout = city.generate(require("configs.maps_roster").get(1),42)
            local list = {}
            for _,crate in ipairs(layout.crates) do
                if crate.hidden then list[#list+1]=crate.x..","..crate.y end
            end
            table.sort(list)
            assert(#list==3)
            return table.concat(list,"/")
        end
        local first = chosen(41)
        local patterns = {}
        for seed=41,48 do patterns[chosen(seed)]=true end
        local distinct = 0
        for _ in pairs(patterns) do distinct=distinct+1 end
        assert(distinct>=3 and first==chosen(41))
    """)
    print("PASS 三处林间军械箱与九个守卫")


def test_generation():
    opts = dict(width=100, height=100, seed=11, extraction_count=1)
    first = generate(**opts)
    assert first == generate(**opts)
    other = generate(width=100, height=100, seed=12)
    assert first["layout"]["rows"] != other["layout"]["rows"]
    assert first["heights"] != other["heights"]
    sparse = generate(**opts, forest_density=0)
    assert first["layout"] == sparse["layout"] and "林木" not in sparse["stats"]["objects"]
    for settings in [dict(width=10), dict(seed=-1), dict(forest_density=1.1), dict(extraction_count=5)]:
        try:
            Settings(**settings)
        except ValueError:
            continue
        raise AssertionError(settings)
    for pack, size in [
        (first, 65),
        (generate(width=200, height=144, seed=9, extraction_count=2), 129),
        (generate(river_count=2), 257),
    ]:
        assert pack["grid"] == size and len(pack["heights"]) == size**2
        assert len(pack["layout"]["sites"]) == 19
        ids = [i["name"] for i in pack["items"]]
        assert len(ids) == len(set(ids))
        check_game(pack, raid=size == 257)
        print("PASS", size, pack["stats"])


def test_mountain_exits():
    from collections import Counter
    import math
    from build_ridge import route
    path = Path(__file__).resolve().parents[1] / 'assets/scenes/mountain_t1_250.json'
    pack = json.loads(path.read_text(encoding='utf8'))
    cfg = Settings(**pack['settings'])
    terrain = Mountain(cfg)
    assert json.loads(json.dumps(terrain.build())) == pack
    data = pack['layout']
    assert Counter(row[0] for row in data['exit_candidates']) == dict(alley=4,road=5,village=4,bank=3)
    assert 4 <= len(data['alleys']) <= 6
    for x,y,a,b,cells in data['alleys']:
        assert cfg.alley_min_length<=math.dist(terrain.world(x,y),terrain.world(a,b))<=cfg.alley_max_length
        interior = {((i-1)%terrain.w,(i-1)//terrain.w) for i in cells}
        outside = terrain.mask.copy()
        for u,v in interior:
            for q in ((u-1,v),(u+1,v),(u,v-1),(u,v+1)):
                if q not in interior:
                    outside.pop(q,None)
        assert set(route(outside,(x,y)))==interior
    h,n = pack['heights'],pack['grid']
    assert 800 <= max(h)-min(h) <= 1200
    peak = {}
    for i,grade in enumerate(terrain.grades):
        dx = max(abs(h[i]-h[j]) for j in (i-1,i+1) if j//n==i//n)
        dz = max(abs(h[i]-h[j]) for j in (i-n,i+n) if 0<=j<len(h))
        angle = math.degrees(math.atan(math.hypot(dx,dz)/200))
        assert angle<=grade, (i,angle,grade)
        peak[grade]=max(peak.get(grade,0),round(angle,2))
    print("PASS 地形坡度（上限、实测最大值）", peak)
    lua = runtime()
    lua.execute("package.preload['configs.baked_city'] = function() " + mountain_lua(load_pack(path)) + " end")
    count = lua.execute("""
        local data=require('configs.baked_city')
        local draw=require('scripts.core.exit_selection').draw
        local rng=require('shared.scripts.world.prng')
        local ids={1,2,3,4}
        local function roll(seed,chance)
            local result=draw(data.exit_candidates,ids,chance,rng.new(seed))
            local hits, seen=0,{}
            for _,id in ipairs(ids) do
                local row=result[id]
                assert(not seen[row])
                seen[row]=true
                if row[1]=='alley' then hits=hits+1 end
            end
            assert(hits<=1)
            return hits,result
        end
        assert(roll(1,0)==0 and roll(1,1)==1)
        assert(not pcall(draw,{},ids,0,rng.new(1)))
        local count=0
        for seed=1,1000 do
            local n,result=roll(seed,data.alley_exit_chance)
            local _,again=roll(seed,data.alley_exit_chance)
            for _,id in ipairs(ids) do assert(result[id]==again[id]) end
            count=count+n
        end
        assert(count>590 and count<710)
        math.randomseed(1)
        local mock=require('tools.y3_mock')
        mock.bind_assets('bound')
        local m=mock.install({players=2,dynamic_ui=true})
        require('scripts.main')
        m.start()
        local state=require('scripts.core.state')
        local city=require('scripts.core.city')
        local seeds=require('scripts.core.seeds')
        local zones=require('configs.map_zones').EXTRACTION_POINTS
        local tac=require('scripts.ui.tac_map')
        local extraction=require('scripts.core.extraction_system')
        m.chat('-seed 582917')
        m.chat('-lock_loot')
        m.chat('-ready',1)
        m.chat('-ready',2)
        m.advance(.2)
        local expected=draw(data.exit_candidates,ids,data.alley_exit_chance,seeds.loot_stream('extraction_sites'))
        local alley,other
        for _,id in ipairs(ids) do
            local pt=city.landmark(zones[id].point_key)
            assert(city.index_at(pt.x,pt.y)==expected[id][3]*city.layout.width+expected[id][2]+1)
            if pt.exit_kind=='alley' then alley=id else other=id end
        end
        assert(alley==4 and other and #state.open_exits()==4)
        for _,a in ipairs(data.alleys) do
            for _,index in ipairs(a[5]) do
                local pt=city.zombie_spawn(city.cell_center(index))
                assert(city.index_at(pt.x,pt.y)==a[4]*city.layout.width+a[3]+1)
            end
        end
        local p,q=state.players[1],state.players[2]
        for _,player in ipairs({p,q}) do
            player.hero.attrs['最大生命'],player.hero.hp=1e9,1e9
        end
        local center=city.landmark_point(zones[alley].point_key)
        local far=city.landmark_point(zones[other].point_key)
        p.hero:set_point(far)
        m.key('X',1)
        assert(p.busy_action=='call_extract')
        p.hero:set_point(center)
        m.advance(3)
        assert(not state.extraction.active and #state.open_exits()==4)
        p.hero:set_point(far)
        q.hero:set_point(center)
        m.key('X',2)
        m.advance(.3)
        m.key('X',1)
        assert(p.busy_action=='call_extract' and q.busy_action=='call_extract')
        m.advance(3)
        local ext=state.extraction
        assert(ext.active and ext.point_cfg.id==alley and #state.open_exits()==1)
        assert(not extraction.call_extraction(p,other,true) and extraction.find_nearest_point(far)==alley)
        for _,player in ipairs({p,q}) do
            assert(tac.toggle(player))
            local view=tac.view(player.player_id)
            assert(view.hint.node.text:find('全队已锁定') and view.rows[1].name.node.text:find('林间窄巷'))
            assert(not view.rows[2].name.node.text:find('号撤离点'))
            tac.close(player)
        end
        p.hero:set_point(center)
        m.advance(ext.stage_left_sec+2)
        assert(ext.stage=='hold' and not ext.paused)
        m.advance(ext.stage_left_sec+5)
        assert(state.ended and p.extracted and q.extracted and p.result.saved and q.result.saved)
        return count
    """)
    print(f"PASS 1000 个种子中 {count} 局含窄巷，取消呼救、队员抢先锁定、双人地图与守巷登机")


def stress():
    for n in range(100):
        cfg = Settings(
            width=[100, 128, 200, 100, 300][n % 5],
            height=[100, 110, 200, 250, 160][n % 5],
            seed=n,
            village_count=1 + n % 8,
            river_count=n % 4,
            building_density=(n % 6) / 5,
        )
        mountain = Mountain(cfg)
        data = mountain.build_layout()
        for i, j in data["caches"]:
            assert mountain.roads.distance(*mountain.world(i, j)) >= 13
        assert data["cache_count"] <= cfg.cache_count
    print("PASS 100 组布局")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--stress", action="store_true")
    args = parser.parse_args()
    test_reward_regions()
    test_mountain_exits()
    test_shipped_caches()
    test_forest_caches()
    test_generation()
    if args.stress:
        stress()
