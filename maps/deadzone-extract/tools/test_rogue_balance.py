"""离线肉鸽试玩。uv run --with lupa python tools/test_rogue_balance.py --trace"""
import argparse
from concurrent.futures import ProcessPoolExecutor

from test_gameplay import call, runtime

# 地图、锁定种子、尝试呼救秒数。先搜刮，再尝试公开守点，玩家可能中途阵亡。
ROUTES = (
    ("city", 582914, 300), ("city", 582915, 300),
    ("ridge", 582914, 300), ("ridge", 582916, 300),
    ("ridge", 582917, 360), ("ridge", 582918, 360),
    ("city", 582919, 360), ("city", 582920, 360),
)


def play(job):
    players, route, seed, when, event_at, city = job
    lua = runtime()
    opts = dict(map=city, mode="standard", players=players, seed=seed, assets="bound",
                ridge=route == "ridge", rogue=True, metrics=True, extract_after=when,
                event_at=event_at)
    ok, row = call(lua, "raid_soak.lua", lua.table_from(opts))
    if not ok:
        raise RuntimeError(f"{job} {row}")
    return job, dict(row.items())


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--trace", action="store_true", help="每分钟及阶段切换时输出一号位状态")
    parser.add_argument("--jobs", type=int, default=3)
    args = parser.parse_args()
    runs = [(n, *route, 90, 1) for n in range(1, 5) for route in ROUTES]
    extra = [(n, "city", 582914, 120, None, 1) for n in range(1, 5)]
    extra += [(n, "city", 582915, 300, 90, m) for m in (2, 3) for n in (1, 4)]
    extra += [(1, route, seed, 25*60, 90, 1) for route, seed, _ in ROUTES]
    # 保留独立种子复核四人共享资源下的压力，不参与上面的同路线对比。
    extra += [(4, route, seed, 300, 90, 1) for route in ("city", "ridge") for seed in range(582921,582925)]
    # 雾松岭同种子分别在 90 秒、5 分钟尝试守点。
    extra += [(4, "ridge", seed, 420, at, 1) for at in (90, 300) for seed in range(582921,582929)]
    results = []
    with ProcessPoolExecutor(args.jobs) as pool:
        for job, r in pool.map(play, runs + extra):
            n, route, seed, when, event_at, city = job
            print(f"图{city} {route} {seed} {n}人 事件{event_at}s 计划{when}s 实际{r['seconds']}s "
                  f"撤离{r['extracted']}/{n} 击杀{r['kills']} 峰值{r['peak']} "
                  f"P1事件{r['events']} P1积分{r['points']} 备用枪{r['backup']}s", flush=True)
            if args.trace:
                print(r["trace"], flush=True)
            if job in runs:
                results.append((n, r))
    for n in range(1, 5):
        counts = [r["extracted"] for size, r in results if size == n]
        print(f"{n}人 至少一人撤离 {sum(x > 0 for x in counts)}/{len(counts)} "
              f"全员撤离 {counts.count(n)}/{len(counts)} 个人撤离 {sum(counts)}/{n*len(counts)}")
    print(f"完成 {len(runs)+len(extra)} 局。阵亡是玩法结果，脚本异常或结算错误才算测试失败。")


if __name__ == "__main__":
    main()
