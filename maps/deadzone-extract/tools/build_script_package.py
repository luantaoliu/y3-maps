#!/usr/bin/env python3
"""
把脚本装进 Y3 工程
=======================================================================
Y3 工程只认自己的 script 目录，跨图共用的 shared/ 也要一起带过去。本脚本把
configs/、scripts/、shared/scripts/ 复制成 <script 目录>/deadzone/，只覆盖这三处。

  python tools/build_script_package.py <Y3工程>/maps/EntryMap/script
  python tools/build_script_package.py <...>/script --overwrite-ids

工程里的 configs/editor_ids.lua 若填过编号、和仓库版本不同，默认保留工程里的那份；
确认仓库版本才是最新时加 --overwrite-ids。
"""
import argparse
import shutil
import sys
import tempfile
import stat
from pathlib import Path

MAP_ROOT = Path(__file__).resolve().parents[1]
REPO_ROOT = MAP_ROOT.parents[1]
PACKAGE = "deadzone"
SOURCES = {"configs": MAP_ROOT / "configs", "scripts": MAP_ROOT / "scripts", "shared/scripts": REPO_ROOT / "shared" / "scripts"}
IDS = Path("configs/editor_ids.lua")


def check_target(package):
    # Windows 目录联接也可能绕过 is_symlink()，因此检查重解析点。
    for path in (package, package / "shared", *(package / name for name in SOURCES), package / IDS):
        if path.is_symlink() or (path.exists() and getattr(path.lstat(), "st_file_attributes", 0)
                                  & stat.FILE_ATTRIBUTE_REPARSE_POINT):
            raise ValueError(f"拒绝覆盖软链接或目录联接：{path}")
    target = package.resolve()
    for source in SOURCES.values():
        source = source.resolve()
        if source == target or source in target.parents or target in source.parents:
            raise ValueError(f"安装目录与源码重叠：{source}")
        if not source.is_dir() or not any(source.rglob("*.lua")):
            raise ValueError(f"缺少脚本源目录或内容：{source}")


def install(script_dir, overwrite_ids=False):
    """先准备完整脚本，再逐目录替换。备份放在 script 之外，避免被 Y3 加载。"""
    script_dir = Path(script_dir).resolve()
    package = script_dir / PACKAGE
    check_target(package)
    ids = package / IDS
    kept = ids.read_bytes() if ids.exists() and not overwrite_ids else None
    count = 0
    with tempfile.TemporaryDirectory(dir=script_dir, prefix=".deadzone-stage-") as tmp:
        stage = Path(tmp)
        for name, source in SOURCES.items():
            for path in sorted(source.rglob("*.lua")):
                out = stage / name / path.relative_to(source)
                out.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(path, out)
                count += 1
        defaults = stage / IDS
        preserve = kept is not None and kept != defaults.read_bytes()
        if preserve:
            shutil.copyfile(defaults, stage / "configs/editor_defaults.lua")
            defaults.write_bytes(kept)

        backup = None
        moved, installed = [], []
        try:
            for name in SOURCES:
                target = package / name
                target.parent.mkdir(parents=True, exist_ok=True)
                if target.exists():
                    if backup is None:
                        backup = Path(tempfile.mkdtemp(dir=script_dir.parent, prefix="deadzone-backup-"))
                        print(f"旧脚本备份存放在 {backup}")
                    saved = backup / name
                    saved.parent.mkdir(parents=True, exist_ok=True)
                    target.rename(saved)
                    moved.append((saved, target))
                (stage / name).rename(target)
                installed.append((target, stage / name))
        except BaseException:
            for target, staged in reversed(installed):
                target.rename(staged)
            for saved, target in reversed(moved):
                saved.rename(target)
            raise
    return count, preserve


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("script_dir", type=Path, help="Y3 工程的 script 目录")
    parser.add_argument("--overwrite-ids", action="store_true", help="用仓库版本覆盖工程里的 editor_ids.lua")
    args = parser.parse_args()
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    if not args.script_dir.is_dir():
        print(f"找不到目录：{args.script_dir}")
        return 1
    try:
        count, kept = install(args.script_dir, args.overwrite_ids)
    except (OSError, ValueError) as error:
        print(f"安装失败：{error}", file=sys.stderr)
        return 1
    print(f"已复制 {count} 个脚本到 {args.script_dir / PACKAGE}")
    if kept:
        print("工程里的 configs/editor_ids.lua 与仓库不同，已保留工程版本。")
    print("入口脚本需要有这一行：include 'deadzone.scripts.main'")
    return 0


if __name__ == "__main__":
    sys.exit(main())
