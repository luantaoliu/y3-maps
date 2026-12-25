"""Run with uv run --with lupa python tools/test_gameplay.py from the map directory."""
from pathlib import Path
from lupa.lua54 import LuaRuntime

root = Path(__file__).resolve().parents[1]
for path in root.rglob("*.lua"):
    LuaRuntime().execute("assert(load(...))", path.read_text(), str(path))

harness = (root / "tools/gameplay_spec.lua").read_text()
for mode, zone, players in [('standard', 1, 2), ('blitz', 1, 1), ('standard', 2, 4),
                            ('standard', 3, 3), ('endless_hold', 1, 1)]:
    lua = LuaRuntime()
    lua.globals().package.path = str(root / '?.lua')
    lua.execute(harness, mode, zone, players)
    print('PASS', mode, zone, players)
