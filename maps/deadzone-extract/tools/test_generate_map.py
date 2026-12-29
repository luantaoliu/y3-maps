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
        for _,site in ipairs(data.sites) do
            local p = l.landmarks[site[1]]
            local _,index = gen.cell_at(l,p.x,p.y)
            assert(reached[index] and index==site[3]*l.width+site[2]+1)
        end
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


def test_reward_regions():
    # 包括内陆和红色等级。地图策略不得重排传入等级或减少点数。
    regions = [[20, 20, 4], [-60, 0, 1], {"x": 36, "z": -60, "tier": 3}, [-80, -80, 2]]
    pack = generate(river_count=2, reward_regions=regions)
    data = pack["layout"]
    assert data["cache_tiers"] == [4, 1, 3, 2] and data["cache_count"] == 4
    model = Mountain(Settings(river_count=2))
    assert data["caches"] == [model.cell(x, z) for x, z in [(20, 20), (-60, 0), (36, -60), (-80, -80)]]
    check_game(pack)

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
    test_forest_caches()
    test_generation()
    if args.stress:
        stress()
