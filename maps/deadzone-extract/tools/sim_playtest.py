#!/usr/bin/env python3
"""
《死城撤离》蒙特卡洛胜率压测
=======================================================================
模型在 tools/raid_model.lua，直接调用游戏自己的配置和代码（城市生成、出货、尸潮缩放、
护甲公式、软上限），改完 configs/ 马上能看到胜率变化。

三档画像：zero 零氪常规装；some 随机两项手感模块；full 全部模块、加强道具和大背包。

用法（需要 lupa）：
  uv run --with lupa python tools/sim_playtest.py                      # 全部城市 × 画像 × 1~4 人，每组 300 局
  python tools/sim_playtest.py --runs 1000 --check                     # 胜率不在走廊内时返回非零
  python tools/sim_playtest.py --mode story --map 3 --players 4 --profile zero --seed 7
"""
import argparse
import os
import sys
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

from lupa.lua54 import LuaRuntime

MAP_ROOT = Path(__file__).resolve().parents[1]
REPO_ROOT = MAP_ROOT.parents[1]
MAP_NAMES = {1: "滨海都会", 2: "暗夜港湾", 3: "凛冬零号"}
PROFILE_NAMES = {"zero": "零氪常规装", "some": "两项模块", "full": "全参数拉满"}

# 四种人数平均后的目标走廊（设计文档 07 第 6.2 节），单看某个人数时放宽 SIZE_SLACK
CORRIDORS = {
    (1, "zero"): (55, 66), (2, "zero"): (38, 48), (3, "zero"): (22, 32),
    (1, "full"): (78, 86), (2, "full"): (65, 74), (3, "full"): (50, 62),
}
SIZE_SLACK = 12
MIN_LIFT = 2      # 两项模块至少比零氪高多少个百分点
HARD_CEILING = 95  # 任何一组都不允许接近稳赢

_model = None


def model():
    global _model
    if _model is None:
        lua = LuaRuntime(unpack_returned_tuples=True)
        lua.globals().package.path = f"{MAP_ROOT.as_posix()}/?.lua;{REPO_ROOT.as_posix()}/?.lua"
        simulate, batch = lua.execute((MAP_ROOT / "tools" / "raid_model.lua").read_text(encoding="utf-8"))
        _model = lua, simulate, batch
    return _model


def run_chunk(job):
    spec, first, runs = job
    lua, _, batch = model()
    return spec, runs, batch(lua.table_from(spec), first, runs)


def story(args):
    lua, simulate, _ = model()
    spec = dict(map=args.map, players=args.players, profile=args.profile, seed=args.seed, overtime=args.overtime)
    if args.extract:
        spec["exit"] = args.extract
    table = lua.table_from(spec)
    table["log"] = print
    simulate(table)


def check(rows):
    problems = []
    for (map_id, profile), rates in rows.items():
        mean = sum(rates) / len(rates)
        name = f"图{map_id} {PROFILE_NAMES[profile]}"
        if (map_id, profile) in CORRIDORS:
            low, high = CORRIDORS[map_id, profile]
            if not low <= mean <= high:
                problems.append(f"{name} 平均 {mean:.1f}% 不在 {low}~{high}%")
            for size, rate in enumerate(rates, 1):
                if not low - SIZE_SLACK <= rate <= high + SIZE_SLACK:
                    problems.append(f"{name} {size} 人 {rate:.1f}% 偏离走廊过多")
        if max(rates) > HARD_CEILING:
            problems.append(f"{name} 最高 {max(rates):.1f}%，接近稳赢")
        if profile == "some":
            zero = sum(rows[map_id, "zero"]) / 4
            full = sum(rows[map_id, "full"]) / 4
            if not zero + MIN_LIFT <= mean <= full - MIN_LIFT:
                problems.append(f"{name} {mean:.1f}% 没有落在零氪 {zero:.1f}% 与拉满 {full:.1f}% 之间")
    return problems


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--mode", choices=["batch", "story"], default="batch")
    parser.add_argument("--map", type=int, choices=[1, 2, 3], help="只算一张图；不填时批量模式算全部，story 用图 1")
    parser.add_argument("--players", type=int, choices=[1, 2, 3, 4], default=4)
    parser.add_argument("--profile", choices=list(PROFILE_NAMES), default="zero")
    parser.add_argument("--extract", type=int, choices=[1, 2, 3, 4], help="指定撤离点，默认取该城市的常规选择")
    parser.add_argument("--overtime", type=int, choices=[0, 1, 2], default=0, help="加守次数")
    parser.add_argument("--runs", type=int, default=300, help="每组局数")
    parser.add_argument("--seed", type=int, default=1)
    parser.add_argument("--check", action="store_true", help="校验目标走廊，不达标返回非零")
    parser.add_argument("--jobs", type=int, default=max(1, min(8, (os.cpu_count() or 2) - 1)))
    args = parser.parse_args()
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    if args.mode == "story":
        args.map = args.map or 1
        story(args)
        return 0

    # 每块覆盖一段种子；不同画像用同一批种子，差距只来自装备
    chunk = 50
    jobs = []
    maps = {args.map: MAP_NAMES[args.map]} if args.map else MAP_NAMES
    for map_id in maps:
        for first in range(0, args.runs, chunk):
            for profile in PROFILE_NAMES:
                for players in (1, 2, 3, 4):
                    spec = dict(map=map_id, players=players, profile=profile, overtime=args.overtime)
                    jobs.append((spec, args.seed * 100000 + first, min(chunk, args.runs - first)))
    totals = {}
    with ProcessPoolExecutor(max_workers=args.jobs) as pool:
        for spec, runs, (wins, cash, reds, alive) in pool.map(run_chunk, jobs, chunksize=6):
            row = totals.setdefault((spec["map"], spec["profile"], spec["players"]), [0, 0, 0, 0, 0])
            for i, value in enumerate((runs, wins, cash, reds, alive)):
                row[i] += value

    print(f"每组 {args.runs} 局，加守 {args.overtime} 次。胜 = 至少一人登机。")
    print("城市       画像         1人     2人     3人     4人     平均    走廊      人均带出   大红/局")
    rows = {}
    for map_id, map_name in maps.items():
        for profile, name in PROFILE_NAMES.items():
            cells = [totals[map_id, profile, n] for n in (1, 2, 3, 4)]
            rates = [100 * c[1] / c[0] for c in cells]
            rows[map_id, profile] = rates
            mean = sum(rates) / 4
            band = CORRIDORS.get((map_id, profile))
            cash = sum(c[2] / c[0] for c in cells) / 4
            reds = sum(c[3] / c[0] for c in cells) / 4
            text = " ".join(f"{r:6.1f}%" for r in rates)
            print(f"{map_name}  {name:<6}  {text} {mean:7.1f}%  {f'{band[0]}~{band[1]}' if band else '  -  '}  ${cash:>9,.0f}  {reds:6.2f}")
    if args.overtime:
        return 0
    problems = check(rows)
    for text in problems:
        print("WARN:" if not args.check else "FAIL:", text)
    print(f"RESULT: {'走廊全部达标' if not problems else f'{len(problems)} 处不达标'}")
    return 1 if problems and args.check else 0


if __name__ == "__main__":
    sys.exit(main())
