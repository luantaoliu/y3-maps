#!/usr/bin/env python3
"""
玩法单测与整局浸泡，全部在离线 Y3 环境里跑真实脚本。

用法（在任意目录执行均可）：
  uv run --with lupa python maps/deadzone-extract/tools/test_gameplay.py
  python tools/test_gameplay.py 撤离          # 只跑名字里带「撤离」的用例
  python tools/test_gameplay.py --quick       # 跳过整局浸泡
"""
import argparse
import os
import sys
import tempfile
from unittest.mock import patch
import time
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

from lupa.lua54 import LuaRuntime

import build_script_package as packager

MAP_ROOT = Path(__file__).resolve().parents[1]
REPO_ROOT = MAP_ROOT.parents[1]
SPECS = ("world_spec.lua", "gameplay_spec.lua")

# 整局浸泡：三座城市 × 各种人数、素材绑定情况，外加无尽、闪电和乱按
SOAKS = [
    dict(map=1, mode="standard", players=2, seed=21, tough=True, exit=4, assets="bound", ridge=True),
    dict(map=1, mode="standard", players=2, seed=17, tough=True, exit=1, assets="bound", bayfront=True),
    dict(map=1, mode="standard", players=1, seed=1, tough=True, exit=1),
    dict(map=1, mode="standard", players=4, seed=2, tough=True, exit=3, assets="bound"),
    dict(map=2, mode="standard", players=3, seed=3, tough=True, exit=2, assets="zero"),
    dict(map=2, mode="standard", players=4, seed=4, tough=True, exit=4, assets="bound"),
    dict(map=3, mode="standard", players=2, seed=5, tough=True, exit=4, assets="bound", extract_after=90),
    dict(map=3, mode="standard", players=4, seed=6, tough=True, exit=4, assets="zero", extract_after=90),
    dict(map=1, mode="blitz", players=1, seed=7, tough=True, exit=2),
    dict(map=1, mode="endless_hold", players=2, seed=8, tough=True, assets="bound"),
    dict(map=1, mode="standard", players=4, seed=9, assets="bound"),
    dict(map=2, mode="standard", players=2, seed=10),
    dict(map=3, mode="standard", players=3, seed=11, assets="zero", ui=True),
    dict(map=1, mode="standard", players=4, seed=12, tough=True, chaos=True, ui=True, assets="bound"),
    dict(map=2, mode="standard", players=4, seed=13, tough=True, chaos=True, ui=True, assets="zero"),
    dict(map=3, mode="standard", players=4, seed=14, tough=True, chaos=True, ui=True, assets="bound"),
]

# 只给安装目录当搜索路径，漏拷任何一个文件都会在这里报错
PACKAGED_START = """
Mock.bind_assets(nil, 'deadzone.')
local M = Mock.install({ players = 2, physics = true })
require('deadzone.scripts.main')
M.start()
for pid = 1, 2 do M.chat('-ready', pid) end
M.advance(5)
assert(require('deadzone.scripts.core.state').started, '没有开局')
for name in next, package.loaded do
    assert(not name:match('^scripts%.') and not name:match('^configs%.') and not name:match('^shared%.'), '绕过了安装目录：' .. name)
end
"""


def new_vm():
    lua = LuaRuntime(unpack_returned_tuples=True)
    codec = REPO_ROOT / "libs/y3-lualib/tools/json.lua"
    lua.globals().MockJson = lua.execute(codec.read_text(encoding="utf-8"))
    return lua


def runtime():
    lua = new_vm()
    lua.globals().package.path = f"{MAP_ROOT.as_posix()}/?.lua;{REPO_ROOT.as_posix()}/?.lua"
    return lua


def run_packaged():
    """按编辑器里的目录安装一遍，再从真实入口开局；同时确认重装不会冲掉工程里填好的编号。"""
    with tempfile.TemporaryDirectory() as root:
        tmp = Path(root) / "script"
        tmp.mkdir()
        count, _ = packager.install(tmp)
        lua = new_vm()
        lua.globals().package.path = f"{Path(tmp).as_posix()}/?.lua"
        lua.globals().Mock = lua.execute((MAP_ROOT / "tools" / "y3_mock.lua").read_text(encoding="utf-8"))
        lua.execute(PACKAGED_START)
        ids = Path(tmp) / packager.PACKAGE / packager.IDS
        ids.write_bytes(ids.read_bytes() + b"-- mine\n")
        assert packager.install(tmp)[1] and ids.read_bytes().endswith(b"-- mine\n"), "重装冲掉了工程里的编号表"
        # v1.4 没有地图覆盖、墙、地形和降级链。已有编号和 0 都必须保留。
        ids.write_text("return {units={survivor_hero=999, zombie_runner=0}}", encoding="utf-8")
        assert packager.install(tmp)[1]
        upgraded = new_vm()
        upgraded.globals().package.path = f"{tmp.as_posix()}/?.lua"
        upgraded.globals().Mock = upgraded.execute((MAP_ROOT / "tools/y3_mock.lua").read_text(encoding="utf-8"))
        upgraded.execute(PACKAGED_START)
        upgraded.execute("""
            local ids = require('deadzone.configs.resolved_ids')
            assert(ids.units.survivor_hero == 999 and ids.units.zombie_runner == 0)
            assert(ids.units.zombie_tanker == 0 and ids.terrain.collision_step > 0)
        """)
        assert not packager.install(tmp, overwrite_ids=True)[1] and ids.read_bytes() == (MAP_ROOT / packager.IDS).read_bytes()
    return True, f"{count} 个脚本"


def run_install_safety():
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp).resolve()
        script = root / "script"
        script.mkdir()
        package = script / packager.PACKAGE
        source = root / "source"
        source.mkdir()
        marker = source / "custom.lua"
        marker.write_bytes(b"-- custom")
        # Windows 未开启开发者模式时无法创建软链接，仍测试真实路径重叠。
        try:
            package.symlink_to(source, target_is_directory=True)
        except OSError:
            if os.name != "nt":
                raise
        else:
            try:
                packager.install(script)
            except ValueError:
                pass
            else:
                raise AssertionError("没有拒绝软链接")
            package.unlink()
            assert marker.read_bytes() == b"-- custom" and list(source.iterdir()) == [marker]
        packager.install(script)
        custom = package / "configs/custom.lua"
        custom.write_bytes(marker.read_bytes())
        with patch.dict(packager.SOURCES, {"configs": package / "configs"}):
            try:
                packager.install(script)
            except ValueError:
                pass
            else:
                raise AssertionError("没有拒绝同源安装")
        rename = Path.rename

        def interrupted(path, target):
            if target == package / "scripts" and path.parent.name.startswith(".deadzone-stage-"):
                raise PermissionError("模拟目录占用")
            return rename(path, target)

        with patch.object(Path, "rename", interrupted):
            try:
                packager.install(script)
            except PermissionError:
                pass
            else:
                raise AssertionError("未触发模拟中断")
        assert custom.read_bytes() == marker.read_bytes() and (package / "scripts/main.lua").exists()
        packager.install(script)
        assert any(root.glob("deadzone-backup-*/configs/custom.lua"))
    return True, "安装保护与回滚"


def call(lua, script, *args):
    """执行 tools/ 下的脚本，失败时带上 Lua 调用栈。"""
    source = (MAP_ROOT / "tools" / script).read_text(encoding="utf-8")
    runner = lua.eval(
        "function(source, name, ...)"
        " local chunk = assert(load(source, '@' .. name)) local args = table.pack(...)"
        " return xpcall(function() return chunk(table.unpack(args, 1, args.n)) end, debug.traceback) end"
    )
    return runner(source, script, *args)


def run_job(job):
    kind, script, arg = job
    start = time.time()
    try:
        lua = runtime()
        if kind == "safety":
            ok, detail = run_install_safety()
        elif kind == "package":
            ok, detail = run_packaged()
        else:
            ok, detail = call(lua, script, arg if kind == "case" else lua.table_from(arg))
    except Exception as err:  # noqa: BLE001 - 单个用例出错不影响其余用例
        ok, detail = False, repr(err)
    return job, bool(ok), str(detail), time.time() - start


def label(job):
    kind, script, arg = job
    if kind != "soak":
        return arg
    flags = [f"图{arg['map']}", arg["mode"], f"{arg['players']}人", {"zero": "素材全空", "bound": "素材全绑"}.get(arg.get("assets"), "当前绑定")]
    flags += [text for key, text in (("ridge", "雾松岭"), ("bayfront", "海关大道"), ("tough", "走完流程"), ("chaos", "乱按"), ("ui", "带界面")) if arg.get(key)]
    return "整局浸泡 " + " ".join(flags)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("filter", nargs="?", default="", help="只跑名字包含这段文字的用例")
    parser.add_argument("--quick", action="store_true", help="跳过整局浸泡")
    parser.add_argument("--part", default="1/1", help="只跑第几份，例如 2/3，方便拆开并行")
    parser.add_argument("--jobs", type=int, default=max(1, min(8, (os.cpu_count() or 2) - 1)))
    args = parser.parse_args()
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    os.environ.setdefault("PYTHONIOENCODING", "utf-8")    # 子进程里安装脚本也会打印中文

    bad_syntax = 0
    lua = runtime()
    compile_lua = lua.eval("function(source, name) local f, err = load(source, '@' .. name) return err end")
    sources = sorted(MAP_ROOT.rglob("*.lua")) + sorted((REPO_ROOT / "shared").rglob("*.lua"))
    for path in sources:
        err = compile_lua(path.read_text(encoding="utf-8"), path.name)
        if err:
            bad_syntax += 1
            print("FAIL 语法", err)
    print(f"语法检查 {len(sources)} 个 Lua 文件，{bad_syntax} 个有误")

    jobs = [] if args.quick else [("soak", "raid_soak.lua", opts) for opts in SOAKS]
    for spec in SPECS:
        ok, names = call(runtime(), spec)
        if not ok:
            print("FAIL", spec, names)
            return 1
        jobs += [("case", spec, name) for name in names.split("\n")]
    jobs.append(("safety", None, "拒绝危险安装路径，替换中断可回滚，成功后保留备份"))
    jobs.append(("package", None, "安装到 Y3 工程目录后能从 deadzone.scripts.main 开局"))
    jobs = [job for job in jobs if args.filter in label(job)]
    part, parts = map(int, args.part.split("/"))
    jobs = jobs[part - 1::parts]

    failed = bad_syntax
    with ProcessPoolExecutor(max_workers=args.jobs) as pool:
        for job, ok, detail, seconds in pool.map(run_job, jobs):
            failed += not ok
            extra = f"：{detail}" if job[0] == "soak" or not ok else ""
            print(f"{'PASS' if ok else 'FAIL'} {label(job)}（{seconds:.1f}s）{extra}", flush=True)
    print(f"RESULT: {'PASS' if not failed else 'FAIL'}（{len(jobs) - failed + bad_syntax}/{len(jobs)} 通过）")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
