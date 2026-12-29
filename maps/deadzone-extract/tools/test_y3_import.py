#!/usr/bin/env python3
"""
导入工具测试
=======================================================================
不需要 Y3 编辑器。起一个本地假编辑器，按真编辑器导出的工具表（tools-city.json）检查每次
调用的参数，再拿真实工程备份的副本跑 y3_import.py 的各个子命令。

  python tools/test_y3_import.py           # 全部
  python tools/test_y3_import.py 图标      # 只跑名字包含这段文字的用例
"""
import argparse
import contextlib
import hashlib
import io
import json
import os
import re
import shlex
import shutil
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time
import traceback
import zlib
from concurrent.futures import ProcessPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from unittest.mock import patch

import y3_assets as assets
import y3_import as tool

DATA = tool.packager.REPO_ROOT.parent
SCHEMAS = DATA / "Y3-previews/tools-city.json"
BACKUP = DATA / "Y3-backups/hutong-20261227-140408"
HUTONG = DATA / "Y3-previews/hutong-map"
MODELS = DATA / "Y3-previews/official-models.json"


# ---- 假编辑器 ---------------------------------------------------------

class Refused(Exception):
    pass


def check_type(value, schema, where):
    kinds = {"integer": int, "number": (int, float), "string": str, "boolean": bool, "array": list, "object": dict}
    kind = schema.get("type")
    if kind and (not isinstance(value, kinds[kind]) or isinstance(value, bool) and kind != "boolean"):
        raise Refused(f"Input validation error: {where} is not of type '{kind}'")
    if kind == "array" and "items" in schema:
        for index, item in enumerate(value):
            check_type(item, schema["items"], f"{where}[{index}]")
    if kind == "object":
        for name in schema.get("required", []):
            if name not in value:
                raise Refused(f"Input validation error: '{name}' is a required property")
        for name, item in value.items():
            if name in schema.get("properties", {}):
                check_type(item, schema["properties"][name], name)


class FakeEditor:
    """
    fail        {工具名: {第几次调用: 方式}}，方式有 error、rpc、soft、drop、hang
    reply       导入图标的返回：id 带编号，text 只有一句话
    flush       图标登记文件何时出现：now 立刻，save 保存后
    replace     同名图标再次导入时沿用原编号
    strict      只认参数表里列出的参数，多一个就报错，也不要求没列出的必填项
    lose        摆放时悄悄丢掉名字包含这段文字的摆件
    gone        这些官方素材下载不下来
    """

    def __init__(self, root, port=0, stream=True, reply="id", flush="now", replace=False, strict=False, lose=None, info=None):
        self.root, self.stream, self.reply, self.flush = Path(root), stream, reply, flush
        self.replace, self.strict, self.lose = replace, strict, lose
        self.tools = {item["name"]: item["inputSchema"] for item in json.loads(SCHEMAS.read_text(encoding="utf-8-sig"))}
        self.info = info or {"project_path": str(self.root).replace("\\", "/"), "map_name": "EntryMap",
                             "map_path": str(self.root / "maps/EntryMap").replace("\\", "/"),
                             "width": 129, "height": 129, "terrain_mode": 1}
        self.fail, self.calls, self.problems = {}, [], []
        self.decorations, self.saved, self.saves = [], None, 0
        self.serial, self.icon = 9000, tool.CUSTOM_ICON + 60000
        self.pending, self.panel, self.painted, self.models = [], [1, 2], [], set()
        self.effects, self.sounds, self.gone = set(), set(), set()
        self.hotfix_object_editor()
        editor = self

        class Handler(BaseHTTPRequestHandler):
            def log_message(self, *args):
                pass

            def do_POST(self):
                body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
                editor.handle(self, body)

        self.server = ThreadingHTTPServer(("127.0.0.1", port), Handler)
        self.server.daemon_threads = True
        self.url = f"http://127.0.0.1:{self.server.server_port}/mcp"

    def __enter__(self):
        threading.Thread(target=self.server.serve_forever, kwargs={"poll_interval": 0.02}, daemon=True).start()
        return self

    def __exit__(self, *_):
        self.server.shutdown()
        self.server.server_close()

    def handle(self, http, body):
        method, serial = body.get("method"), body.get("id")
        if "text/event-stream" not in http.headers.get("Accept", ""):
            return self.send(http, 406, b"Not Acceptable")
        if method == "initialize":
            return self.answer(http, serial, {"protocolVersion": "2024-11-05", "capabilities": {"tools": {}},
                                              "serverInfo": {"name": "fake", "version": "0"}}, session=True)
        if http.headers.get("Mcp-Session-Id") != "fake-session":
            self.problems.append(f"{method} 没带会话编号")
            return self.send(http, 400, b"Bad Request: Missing session ID")
        if method == "notifications/initialized":
            return self.send(http, 202, b"")
        name, arguments = body["params"]["name"], body["params"].get("arguments", {})
        self.calls.append((name, arguments))
        mode = self.fail.get(name, {}).get(self.count(name))
        if mode == "drop":
            http.close_connection = True
            http.connection.shutdown(socket.SHUT_RDWR)
            return None
        if mode == "hang":
            time.sleep(tool.CALL_TIMEOUT + 1)
            return None
        if mode == "rpc":
            return self.answer(http, serial, error={"code": -32603, "message": "模拟内部错误"})
        try:
            if name not in self.tools:
                raise Refused(f"Unknown tool: {name}")
            schema = self.tools[name]
            known = schema["properties"].keys()
            if self.strict:
                schema = {**schema, "required": [key for key in schema.get("required", []) if key in known]}
            check_type(arguments, schema, name)
            extra = arguments.keys() - known
            if extra - set(schema.get("required", [])):
                raise Refused(f"{name}() got an unexpected keyword argument '{sorted(extra)[0]}'")
            if mode == "error":
                raise RuntimeError("模拟工具失败")
            result = {"success": False, "message": "模拟失败"} if mode == "soft" else getattr(self, name)(**arguments)
        except (Refused, RuntimeError) as error:
            if isinstance(error, Refused):
                self.problems.append(str(error))
            return self.answer(http, serial, {"content": [{"type": "text", "text": str(error)}], "isError": True})
        text = result if isinstance(result, str) else json.dumps(result, ensure_ascii=False)
        return self.answer(http, serial, {"content": [{"type": "text", "text": text}], "isError": False})

    def count(self, name):
        return sum(call[0] == name for call in self.calls)

    def answer(self, http, serial, result=None, error=None, session=False):
        body = {"jsonrpc": "2.0", "id": serial, **({"error": error} if error else {"result": result})}
        text = json.dumps(body, ensure_ascii=False)
        if self.stream:
            notice = json.dumps({"jsonrpc": "2.0", "method": "notifications/message", "params": {"level": "info"}})
            text = f"event: message\r\ndata: {notice}\r\n\r\nevent: message\r\ndata: {text}\r\n\r\n"
        self.send(http, 200, text.encode("utf-8"), "text/event-stream" if self.stream else "application/json", session)

    def send(self, http, code, data, kind="text/plain", session=False):
        with contextlib.suppress(OSError):    # 客户端超时后已经挂断
            http.send_response(code)
            http.send_header("Content-Type", kind)
            http.send_header("Content-Length", str(len(data)))
            if session:
                http.send_header("Mcp-Session-Id", "fake-session")
            http.end_headers()
            http.wfile.write(data)

    # 以下与真编辑器的工具同名

    def get_map_info(self):
        return self.info

    def get_editor_log(self):
        return "旧日志\n[ERROR] 假编辑器的日志"

    def save_editor(self):
        self.saves += 1
        self.saved = json.loads(json.dumps(self.decorations))
        self.write_icons()
        # 真编辑器存盘时会用内存里的物编盖掉磁盘上的，没热更过的改动就丢了。元组会存成列表。
        for path, data in self.memory.items():
            put(path, json.dumps(untuple(data), ensure_ascii=False, indent=4))
        return "保存成功"

    def hotfix_object_editor(self):
        base = self.root / "maps/EntryMap"
        paths = [*base.glob("editor_table/editorunit/*.json"), *base.glob("editor_table/projectileall/*.json"), base / "zhlanguage.json"]
        self.memory = {path: json.loads(path.read_text(encoding="utf-8-sig")) for path in paths if path.is_file()}
        return "热更完成"

    def get_object_editor_list(self, object_types=None):
        return {"objects": [{"id": path.stem, "type": path.parent.name} for path in self.memory if path.stem.isdigit()]}

    def get_official_editor_model(self, ID=None):
        return {"data": json.loads(MODELS.read_text(encoding="utf-8-sig"))}

    def get_official_editor_effect(self, ID=None):
        return [{"ID": number, "类型": "特效", "名称": name, "标签": tags.split()} for number, name, tags in EFFECTS]

    def get_official_editor_sound(self, ID=None):
        return [{"ID": number, "类型": "音效", "名称": name, "标签": tags.split(), "时长（毫秒）": length} for number, name, tags, length in SOUNDS]

    def fetch(self, into, numbers):
        if self.gone & set(numbers):
            raise RuntimeError(f"资源不存在：{sorted(self.gone & set(numbers))}")
        into.update(numbers)
        return "下载完成"

    def download_editor_effect_resource(self, editor_effect_id_list, effect_id_list=None):
        return self.fetch(self.effects, editor_effect_id_list)

    def download_editor_sound_resource(self, editor_sound_id_list, sound_id_list=None):
        return self.fetch(self.sounds, editor_sound_id_list)

    def import_editor_icon(self, image_path):
        path = Path(image_path)
        if not path.is_absolute() or not path.is_file():
            raise RuntimeError(f"图片不存在：{image_path}")
        icon = None
        if self.replace:
            icon = next((key for key, data in tool.registered_icons(tool.locate(self.root)).items() if data["name"] == path.stem), None)
        if icon is None:
            self.icon += 7
            icon = self.icon
        self.pending.append((icon, path, path.read_bytes()))
        if self.flush == "now":
            self.write_icons()
        return {"success": True, "data": {"icon_id": icon, "name": path.stem}} if self.reply == "id" else f"已导入图标 {path.stem}"

    def write_icons(self):
        for icon, path, data in self.pending:
            entry = {"key": icon, "name": path.stem, "res_name": path.name, "md5": hashlib.md5(data + b"compressed").hexdigest(),
                     "path": f"ui/{icon}", "sub_type": "icon", "uid": str(icon)}
            put(self.root / f"editor_table/editoricon/{icon}.json", json.dumps(entry, indent=4))
            folder = self.root / f"custom/OriginalRes/icon/{path.stem}.package"
            put(folder / path.name, data)
            put(folder / "meta.json", json.dumps({"id": icon, "source_path": path.name, "res_type": "icon"}))
        self.pending = []

    def download_editor_model_resource(self, editor_model_id_list, model_id_list=None):
        return self.fetch(self.models, editor_model_id_list)

    def ensure_terrain_textures(self, texture_ids):
        added, failed = [], []
        for item in texture_ids:
            if item not in self.panel:
                (added if len(self.panel) < 32 else failed).append(item)
                self.panel += added[-1:] if added and added[-1] == item else []
        return {"added": added, "failed": failed, "not_downloaded": [], "current": self.panel}

    def get_scene_decorations(self, model_id=None):
        found = [item for item in self.decorations if model_id in (None, item["model_id"])]
        return {"count": len(found), "scene_total": len(self.decorations), "decorations": found}

    def add_decoration(self, items, chunk=100):
        for item in items:
            if not isinstance(item.get("model_id"), int) or len(item.get("pos_m", [])) != 3:
                raise Refused("add_decoration: model_id/pos_m 必填")
            if self.lose and self.lose in item["name"]:
                continue
            self.serial += 1
            self.decorations.append({"id": self.serial, "type": 16777216, "pitch_deg": 0.0, "roll_deg": 0.0, **item,
                                     "model_id": str(item["model_id"]), "model_data_id": str(item["model_id"])})
        return {"ok": True, "created": len(items), "invalid": []}

    def delete_decorations(self, ids):
        self.decorations = [item for item in self.decorations if item["id"] not in set(ids)]
        return {"ok": True, "deleted": len(ids)}

    def terrain_hill_flat_block(self, cells):
        if not hasattr(self, "elevation"):
            self.elevation = {}
        for cell in cells:
            self.elevation[cell["x"],cell["z"]] = cell["detail_height"]
        return {"applied": len(cells)}

    def terrain_get_block(self, cells):
        return [dict(cell, detail_height=self.elevation[cell["x"],cell["z"]]) for cell in cells]

    def terrain_draw_texture_block(self, cells):
        for cell in cells:
            if not all(isinstance(cell.get(key), int) for key in ("x", "z", "texture_type")):
                raise Refused("terrain_draw_texture_block: x/z/texture_type 必填")
            if cell["texture_type"] not in self.panel:
                raise Refused(f"纹理 {cell['texture_type']} 不在面板里")
        self.painted += cells
        return {"ok": True, "count": len(cells)}


# ---- 测试用的工程与素材 -----------------------------------------------

EFFECTS = [(number, f"官方特效{number}", "") for number in sorted(
    {int(part) for rule in json.loads((assets.PACKS / "official.json").read_text(encoding="utf-8"))["vfx"].values()
     for part in rule.split("|") if part.isdigit()} | {103705, 104350, 104044, 104289, 103353, 104673, 104061, 100430, 102115, 105180})]
EFFECTS += [(300001, "枪口火花", "写实 黄色"), (300002, "枪口闪光大", "写实"), (300003, "枪口火光", "写实"), (300004, "蒸汽喷发", "白色")]
SOUNDS = [(400001, "手枪射击", "武器", 600), (400002, "手枪射击重", "武器", 900), (400003, "手枪长音", "武器 射击", 9000),
          (400004, "狙击枪射击", "武器", None), (400005, "紧张氛围", "环境", 60000), (400006, "紧张短句", "环境", 1000),
          (400007, "心跳", "", 1200), (400008, "爆炸", "战斗", 1800)]


def untuple(value):
    if isinstance(value, dict):
        return untuple(value["items"]) if value.get("__tuple__") else {key: untuple(item) for key, item in value.items()}
    return [untuple(item) for item in value] if isinstance(value, list) else value


def put(path, data):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data if isinstance(data, bytes) else data.encode("utf-8"))


def png(shade):
    def chunk(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", struct.pack(">IIBBBBB", 1, 1, 8, 0, 0, 0, 0))
            + chunk(b"IDAT", zlib.compress(bytes([0, shade]))) + chunk(b"IEND", b""))


def make_template(target):
    for part in ("editor_table/editoricon", "custom/OriginalRes/icon", "maps/EntryMap/script/deadzone", "maps/EntryMap/editor_table"):
        shutil.copytree(BACKUP / part, target / part)
    for part in ("header.project", "maps/EntryMap/zhlanguage.json", "custom/custom_editor_sound.py"):
        put(target / part, (BACKUP / part).read_bytes())
    for part in ("main.lua", "y3/init.lua"):
        put(target / "maps/EntryMap/script" / part, (BACKUP / "maps/EntryMap/script" / part).read_bytes())


def copy_sources(target):
    """仓库脚本可能正在被改，测试全程用开始时的这一份。"""
    sources = {name: target / name for name in tool.packager.SOURCES}
    for name, path in tool.packager.SOURCES.items():
        shutil.copytree(path, sources[name], ignore=lambda folder, names: [
            item for item in names if not item.endswith(".lua") and not (Path(folder) / item).is_dir()])
    for name in tool.KEEP:
        (sources["configs"] / name).unlink(missing_ok=True)
    return sources


class Case:
    """一个用例的工作目录：工程副本加一套小图标。"""

    def __init__(self, template, folder):
        self.root = folder / "ProjectName001"
        shutil.copytree(template, self.root)
        self.script = self.root / "maps/EntryMap/script"
        self.configs = self.script / "deadzone/configs"
        self.art = folder / "ui"
        self.names = ["alpha", "beta", "end", "gamma", "medkit"]
        for index, name in enumerate(self.names):
            put(self.art / (f"dz_{name}.png" if index < 2 else f"icons/{name}.png"), png(index))
        put(self.art / "readme.png", png(200))    # 不带 dz_ 前缀的不该被导入
        tool.ART = self.art

    def run(self, *args, code=0):
        out = io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(out):
            got = tool.main([str(arg) for arg in args])
        assert got == code, f"退出码 {got}，应为 {code}：\n{out.getvalue()}"
        return out.getvalue()

    def ids(self):
        return tool.read_ids(self.configs / "camp_art_ids.lua")

    def pack(self, count=450, **changes):
        items = [{"name": f"墙{i}", "model_id": 200662 + i % 3, "pos_m": [i % 100 - 50, 0, i // 100], "yaw_deg": i % 360,
                  "scale": [0.5, 1, 0.5]} for i in range(count)]
        pack = {"tag": "dz_city", "map": 1, "seed": 123456, "textures": [176, 87], "items": items,
                "ground": [{"x": i % 128, "z": 5, "texture_type": 87, "radius": 2} for i in range(600)], **changes}
        path = self.root.parent / "pack.json"
        put(path, json.dumps(pack, ensure_ascii=False))
        return path


def snapshot(root):
    return {path.relative_to(root).as_posix(): path.read_bytes() if path.is_file() else None for path in root.rglob("*")}


def objects(case):
    """{物编后缀去掉 dz_: (路径, 内容)}，只算本图写的。"""
    base, found = case.root / "maps/EntryMap/editor_table", {}
    for path in [*base.glob("editorunit/*.json"), *base.glob("projectileall/*.json")]:
        data = json.loads(path.read_text(encoding="utf-8-sig"))
        if str(data.get("suffix", "")).startswith(assets.MARK):
            found[data["suffix"][3:]] = path, data
    return found


def bound(case):
    return json.loads((case.configs / "asset_bindings.json").read_text(encoding="utf-8"))["bindings"]


def ours(editor):
    return [item for item in editor.decorations if item["name"].startswith("dz_city_")]


def free_url():
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        return f"http://127.0.0.1:{sock.getsockname()[1]}/mcp"


REAL_SCENE = [{"id": 1, "name": "滨海_中心路灯", "model_id": "100213", "pos_m": [-6.0, 0.0, -6.0]},
              {"id": 2, "name": "dz_cityhall", "model_id": "100213", "pos_m": [0, 0, 0]},
              {"id": 3, "name": "my_dz_city_lamp", "model_id": "100213", "pos_m": [0, 0, 0]},
              {"id": 4, "name": "", "model_id": "100213", "pos_m": [0, 0, 0]},
              {"id": 5, "name": "dz_city_旧墙", "model_id": "200662", "pos_m": [0, 0, 0]},
              {"id": 6, "name": "dz_city_旧灯", "model_id": "100213", "pos_m": [1, 0, 0]}]


# ---- 用例 -------------------------------------------------------------

def test_scripts_install(case):
    """脚本：离线安装，三种路径写法都认，重跑不再改动"""
    before = snapshot(case.root)
    case.run("scripts", case.root, "--dry-run")
    assert snapshot(case.root) == before, "--dry-run 写了文件"
    ids = (case.configs / "editor_ids.lua").read_bytes()
    case.run("scripts", case.root)
    package = case.script / "deadzone"
    assert not any(tool.script_changes(package))
    assert (case.configs / "editor_ids.lua").read_bytes() == ids, "工程编号表没有保留"
    first = snapshot(case.root)
    for path in (case.root, case.script.parent, case.script):
        assert "已是最新" in case.run("scripts", path)
    assert snapshot(case.root) == first, "重跑改动了文件"
    # 更新脚本时，只在工程里有的编号表和场景记录不能丢。
    for name in tool.KEEP:
        put(case.configs / name, f"-- {name}")
    put(package / "scripts/main.lua", "-- 旧版")
    put(package / "scripts/stale.lua", "-- 仓库里已删除")
    assert "不同 1 个" in case.run("check", case.root, "--url", free_url())
    case.run("scripts", case.root)
    assert all((case.configs / name).read_text(encoding="utf-8") == f"-- {name}" for name in tool.KEEP)
    assert not (package / "scripts/stale.lua").exists() and not any(tool.script_changes(package))
    case.run("scripts", case.root, "--overwrite-ids")
    assert (case.configs / "editor_ids.lua").read_bytes() == (tool.packager.SOURCES["configs"] / "editor_ids.lua").read_bytes()


def test_scripts_refuse(case):
    """脚本：拒绝目录联接、缺入口和不是工程的目录"""
    real = case.root.parent / "elsewhere"
    case.script.rename(real)
    before = snapshot(real)
    if os.name == "nt":
        import _winapi
        _winapi.CreateJunction(str(real), str(case.script))
    else:
        case.script.symlink_to(real, target_is_directory=True)
    pack = case.pack()
    for args in (("scripts", case.root), ("scripts", case.script), ("icons", case.root), ("scene", case.root, pack), ("all", case.root)):
        assert "目录联接" in case.run(*args, code=1)
    assert snapshot(real) == before
    os.unlink(case.script) if os.name != "nt" else os.rmdir(case.script)
    real.rename(case.script)
    (case.script / "main.lua").unlink()
    before = snapshot(case.root)
    assert "main.lua" in case.run("scripts", case.root, code=1)
    assert snapshot(case.root) == before, "入口有问题时不该先装脚本"
    assert "不像 Y3 工程" in case.run("scripts", case.art, code=1)
    assert "找不到目录" in case.run("scripts", case.root / "nothing", code=1)


def test_main_real(case):
    """入口：真实 main.lua 去掉固定场景开关，其余字节不变，先备份"""
    path = case.script / "main.lua"
    old = path.read_bytes()
    assert b"DeadzoneCoastalScene = true\r\n" in old
    case.run("scripts", case.root)
    assert path.read_bytes() == old.replace(b"DeadzoneCoastalScene = true\r\n", b"")
    backups = [item.read_bytes() for item in case.script.parent.glob("deadzone-backup-*/main.lua")]
    assert backups == [old]


def test_main_forms(case):
    """入口：全新、已接好、写乱和带注释的 main.lua"""
    y3, model, start = "require 'y3'", tool.MODEL_LINE, tool.START_LINE
    done = f"{y3}\n{model}\n{start}\n"
    table = {
        "全新": ("require 'y3'\n", done),
        "没有结尾换行": ("require 'y3'", done[:-1]),
        "已接好": (done, done),
        "引擎模板": ("---require your logic here---\r\n\r\n---resource block start---",
                 f"---require your logic here---\r\n{y3}\r\n{model}\r\n{start}\r\n\r\n---resource block start---"),
        "空文件": ("", done),
        "双引号写法": (f'local y3 = require("y3")\n{model}  -- 说明\ninclude("deadzone.scripts.main")\n',) * 2,
        "重复与顺序错": (f"{start}\n{y3}\nprint(1)\n{start}\n{model}\n{start}\n", f"{y3}\n{model}\nprint(1)\n{start}\n"),
        "块注释里的不算": (f"--[[\n{y3}\n{start}\n]]\n{y3}\n-- {start}\nfoo()\n", f"--[[\n{y3}\n{start}\n]]\n{y3}\n{model}\n{start}\n-- {start}\nfoo()\n"),
        "改用 include": (f"{y3}\n{model}\nrequire 'deadzone.scripts.main'\n", done),
        "关闭的开关不动": (f"{done}DeadzoneCoastalScene = false\n-- DeadzoneCoastalScene = true\n",) * 2,
    }
    for name, (old, want) in table.items():
        got, _ = tool.patch_main(old)
        assert got == want, f"{name}：{got!r}"
        assert tool.patch_main(got)[0] == got, f"{name}：再跑一次又变了"
    path = case.script / "main.lua"
    odd = b"\xef\xbb\xbfrequire 'y3'\n-- \xb5\xd8\xcd\xbc\n"    # BOM 加 GBK 注释
    path.write_bytes(odd)
    case.run("scripts", case.root)
    assert path.read_bytes() == odd.replace(b"'y3'\n", f"'y3'\n{model}\n{start}\n".encode())


def test_icons_real(case):
    """图标：真实工程的 15 张全部沿用已登记编号，不开编辑器也能完成"""
    tool.ART = case.root.parent / "real"
    for path in (BACKUP / "custom/OriginalRes/icon").glob("*/dz_*.png"):
        put(tool.ART / path.name, path.read_bytes())
    case.run("icons", case.root, "--url", free_url())
    want = tool.read_ids(BACKUP / "maps/EntryMap/script/deadzone/configs/camp_art.lua")
    assert len(want) == 15 and case.ids() == want, case.ids()


def test_icons_resume(case):
    """图标：导到一半失败后续传，没换的跳过，换过的重导"""
    with FakeEditor(case.root) as editor:
        run = lambda code=0: case.run("icons", case.root, "--url", editor.url, code=code)
        before = snapshot(case.root)
        assert "将导入 medkit" in case.run("icons", case.root, "--dry-run")
        assert snapshot(case.root) == before and not editor.calls
        editor.fail["import_editor_icon"] = {3: "error", 4: "soft"}
        text = run(code=1)
        assert "连续两张失败" in text and "已导入 2 张" in text and "假编辑器的日志" in text, text
        assert sorted(case.ids()) == ["alpha", "beta"] and editor.saves == 1
        assert set(json.loads((case.configs / "camp_art_ids.json").read_text(encoding="utf-8"))) == {"alpha", "beta"}
        run()
        first = case.ids()
        assert sorted(first) == case.names and editor.count("import_editor_icon") == 4 + 3
        lua = (case.configs / "camp_art_ids.lua").read_text(encoding="utf-8")
        keys = re.findall(r"^    (\S+) = \d+,$", lua, re.M)
        assert keys == ["alpha", "beta", '["end"]', "gamma", "medkit"] and "return {" in lua, lua
        run()
        assert editor.count("import_editor_icon") == 7, "没换过的图又导了一遍"
        put(case.art / "icons/gamma.png", png(99))
        run()
        after = case.ids()
        assert editor.count("import_editor_icon") == 8 and after["gamma"] != first["gamma"]
        assert {**after, "gamma": 0} == {**first, "gamma": 0}
        # 编号表丢了也能从工程里认回来，同名的两份要认出新的那份。
        for name in tool.KEEP[:2]:
            (case.configs / name).unlink()
        run()
        assert case.ids() == after and editor.count("import_editor_icon") == 8
        assert not editor.problems, editor.problems


def test_icons_skip_bad(case):
    """图标：单张失败不挡住后面的，结束时报错"""
    with FakeEditor(case.root, stream=False) as editor:
        editor.fail["import_editor_icon"] = {2: "rpc"}
        text = case.run("icons", case.root, "--url", editor.url, code=1)
        assert "beta 失败" in text and "还差 1 张" in text, text
        assert sorted(case.ids()) == [name for name in case.names if name != "beta"]


def test_icons_no_id(case):
    """图标：返回里没有编号时，从登记文件认编号"""
    for options in ({"flush": "now"}, {"flush": "save"}, {"flush": "save", "replace": True, "stream": False}):
        with FakeEditor(case.root, reply="text", **options) as editor:
            for name in tool.KEEP[:2]:
                (case.configs / name).unlink(missing_ok=True)
            for index, path in enumerate(sorted(case.art.rglob("*.png"))):
                put(path, png(os.urandom(1)[0]) + options["flush"].encode() + bytes([index, len(options)]))
            case.run("icons", case.root, "--url", editor.url)
            table = tool.registered_icons(tool.locate(case.root))
            sums = tool.original_sums(tool.locate(case.root))
            assert sorted(case.ids()) == case.names
            for name, icon in case.ids().items():
                source = tool.icon_sources()[name]
                assert table[icon]["name"] == source.stem and sums[icon] == tool.sha1(source), (options, name)


def test_icons_silent(case):
    """图标：编辑器说成功却没有新图标时不乱记编号"""
    with FakeEditor(case.root, reply="text", flush="never") as editor, patch.object(FakeEditor, "write_icons", lambda self: None):
        text = case.run("icons", case.root, "--url", editor.url, code=1)
        assert "没出现新图标" in text and not case.ids(), text


def test_icons_cut(case):
    """图标：连接断开或超时立即停下，已导入的不丢"""
    for mode in ("drop", "hang"):
        with FakeEditor(case.root) as editor:
            editor.fail["import_editor_icon"] = {2: mode}
            text = case.run("icons", case.root, "--url", editor.url, code=1)
            assert editor.calls[-1][0] == "import_editor_icon" and editor.count("import_editor_icon") == 2, "断开后还在调用"
            assert "已导入 1 张" in text and "还没保存" in text, text
    assert sorted(case.ids()) == ["alpha", "beta"]


def test_icons_lost(case):
    """图标：编号还在但工程里没有时，先保存再判断，确实没有才重导"""
    with FakeEditor(case.root, flush="save") as editor:
        editor.fail["import_editor_icon"] = {3: "drop"}
        case.run("icons", case.root, "--url", editor.url, code=1)
        first = case.ids()
        case.run("icons", case.root, "--url", editor.url)
        assert editor.count("import_editor_icon") == 3 + 3 and {**case.ids(), **first} == case.ids(), "没保存的图标被重复导入"
        (case.root / f"editor_table/editoricon/{first['alpha']}.json").unlink()
        shutil.rmtree(case.root / "custom/OriginalRes/icon/dz_alpha.package")
        editor.fail["import_editor_icon"][7] = "drop"
        case.run("icons", case.root, "--url", editor.url, code=1)
        assert "alpha" not in case.ids(), "确认丢失的编号不该留在表里"
        case.run("icons", case.root, "--url", editor.url)
        assert editor.count("import_editor_icon") == 8 and case.ids()["alpha"] != first["alpha"]


def test_scene_tag(case):
    """场景：真实胡同数据导入，只换自己标记的摆件"""
    items = json.loads((HUTONG / "items.json").read_text(encoding="utf-8-sig"))
    ground = json.loads((HUTONG / "ground.json").read_text(encoding="utf-8-sig"))
    saved = json.loads((HUTONG / "saved.json").read_text(encoding="utf-8-sig"))["decorations"]
    pack = case.pack(items=items, ground=ground, textures=[176])
    for stream in (True, False):
        with FakeEditor(case.root, stream=stream) as editor:
            editor.decorations = saved + [{**item, "id": item["id"] + 100000} for item in REAL_SCENE]
            hand = [item for item in editor.decorations if not item["name"].startswith("dz_city_")]
            before = snapshot(case.root)
            assert "有 2 个 dz_city_ 摆件要换掉，另外 1046 个不动" in case.run("scene", case.root, pack, "--url", editor.url, "--dry-run")
            assert snapshot(case.root) == before and {name for name, _ in editor.calls} == {"get_map_info", "get_scene_decorations"}
            for _ in range(2):    # 第二遍应当换掉第一遍的，而不是叠加
                case.run("scene", case.root, pack, "--url", editor.url)
                assert len(ours(editor)) == len(items) and [i for i in editor.decorations if i["id"] in {h["id"] for h in hand}] == hand
                assert len(editor.decorations) == len(items) + len(hand) and editor.saved == editor.decorations
            assert editor.painted == ground * 2 and editor.models == {item["model_id"] for item in items}
            assert set(editor.panel) >= {1, 87, 145, 176, 186}
            tilted = next(item for item in items if "roll_deg" in item)
            assert next(i for i in ours(editor) if i["name"] == "dz_city_" + tilted["name"])["roll_deg"] == tilted["roll_deg"]
            assert (case.configs / "baked_city.lua").read_text(encoding="utf-8") == "return { map = 1, seed = 123456 }\n"
            assert not editor.problems, editor.problems


def test_scene_broken(case):
    """场景：中途失败说清做到哪，不保存、不留旧记录，重跑能补好"""
    pack = case.pack()
    baked = case.configs / "baked_city.lua"
    table = [("download_editor_model_resource", {1: "error", 2: "error"}, "下载模型", 2),
             ("delete_decorations", {1: "soft"}, "清掉旧摆件", 2), ("add_decoration", {2: "error"}, "摆放新摆件", 200),
             ("terrain_draw_texture_block", {2: "rpc"}, "刷地面", 450), ("save_editor", {1: "error"}, "保存", 450)]
    for name, fail, title, left in table:
        put(baked, "return { map = 2, seed = 7 }\n")
        with FakeEditor(case.root) as editor:
            editor.decorations = list(REAL_SCENE)
            editor.fail[name] = fail
            text = case.run("scene", case.root, pack, "--url", editor.url, code=1)
            assert f"停在“{title}”" in text and f"现在有 {left} 个" in text and "还没保存" in text, text
            assert "写 baked_city.lua" in text.split("没有做：")[1].split("\n")[0], text
            assert len(ours(editor)) == left and editor.saves == 0
            assert baked.exists() == (title == "下载模型"), "清理开始后旧记录必须撤掉"
            if name == "add_decoration":
                assert "摆放新摆件 200/450 个" in text and "刷地面、回读核对、保存" in text, text
            case.run("scene", case.root, pack, "--url", editor.url)
            assert len(ours(editor)) == 450 and len(editor.decorations) == 454 and "123456" in baked.read_text(encoding="utf-8")


def test_defaults(case):
    """默认表：仓库自带空的编号表和场景记录时，工程里的那份优先，撤掉记录时换回默认"""
    configs = case.root.parent / "configs"
    shutil.copytree(tool.packager.SOURCES["configs"], configs)
    for name in ("camp_art_ids.lua", "baked_city.lua"):
        put(configs / name, "return {}\n")
    baked = case.configs / "baked_city.lua"
    with patch.dict(tool.packager.SOURCES, {"configs": configs}), FakeEditor(case.root) as editor:
        case.run("scripts", case.root)
        assert baked.read_text(encoding="utf-8") == "return {}\n" and not case.ids()
        case.run("all", case.root, "--scene", case.pack(), "--url", editor.url)
        put(case.configs / "extra.lua", "-- 触发重新安装")
        case.run("scripts", case.root)
        assert "123456" in baked.read_text(encoding="utf-8") and sorted(case.ids()) == case.names
        assert "已是最新" in case.run("scripts", case.root)
        editor.fail["add_decoration"] = {4: "error"}
        case.run("scene", case.root, case.pack(), "--url", editor.url, code=1)
        assert baked.read_text(encoding="utf-8") == "return {}\n"


def test_scene_cut(case):
    """场景：超时或断开后不再调用，也不重试"""
    for mode in ("hang", "drop"):
        with FakeEditor(case.root) as editor:
            editor.fail["add_decoration"] = {2: mode}
            text = case.run("scene", case.root, case.pack(), "--url", editor.url, code=1)
            assert editor.calls[-1][0] == "add_decoration" and editor.count("add_decoration") == 2
            assert "是否生效无法确认" in text and "200/450" in text, text


def test_scene_verify(case):
    """场景：读回数量对不上就不保存"""
    with FakeEditor(case.root, lose="墙77") as editor:
        text = case.run("scene", case.root, case.pack(), "--url", editor.url, code=1)
        assert "停在“回读核对”" in text and "dz_city_墙77（模型" in text and "应有 450 个摆件，读回 449 个" in text, text
        assert editor.saves == 0 and not (case.configs / "baked_city.lua").exists()


def test_scene_params(case):
    """场景：下载模型的参数名自相矛盾，两种实现都能用；系统代理不影响本地连接"""
    for strict in (False, True):
        with FakeEditor(case.root, strict=strict) as editor, patch.dict(os.environ, {"http_proxy": free_url(), "no_proxy": ""}):
            case.run("scene", case.root, case.pack(5), "--url", editor.url)
            assert editor.models == {200662, 200663, 200664}


def test_scene_target(case):
    """场景与图标：编辑器开着别的工程或别的地图时拒绝"""
    other = case.root.parent / "Other"
    for info in ({"project_path": str(other), "map_path": str(other / "maps/EntryMap")},
                 {"project_path": str(case.root), "map_path": str(case.root / "maps/Second")}, {"map_name": "EntryMap"}):
        with FakeEditor(case.root, info=info) as editor:
            for args in (("scene", case.root, case.pack()), ("icons", case.root)):
                assert "不是这张地图" in case.run(*args, "--url", editor.url, code=1)
            assert {name for name, _ in editor.calls} == {"get_map_info"}


def test_shipped_scene(case):
    """场景：仓库自带的城市包没有过期，能整包导入并写好固定种子"""
    import build_scene_pack
    assert not build_scene_pack.stale(), "生成规则改过，请重跑 tools/build_scene_pack.py"
    packs = sorted(build_scene_pack.OUT.glob("dz_city_*.json"))
    assert packs
    case.run("scripts", case.root)
    for path in packs:
        with FakeEditor(case.root) as editor:
            case.run("scene", case.root, path, "--url", editor.url)
            pack = tool.load_pack(path)
            assert len(editor.saved) == len(pack["items"]) and not editor.problems
        baked = (case.configs / "baked_city.lua").read_text(encoding="utf-8")
        assert f"map = {pack['map']}, seed = {pack['seed']}" in baked, baked


def test_bayfront(case):
    """场景：海关大道拒绝错误尺寸，在 65 格点地图保存后切换到固定街区"""
    import build_bayfront
    path = build_bayfront.OUT
    assert json.loads(path.read_text(encoding="utf-8")) == build_bayfront.build()
    case.run("scripts", case.root)
    with FakeEditor(case.root) as editor:
        args = ("scene", case.root, path, "--url", editor.url)
        assert "尺寸不匹配" in case.run(*args, code=1)
        assert not editor.saved
        editor.info.update(width=65, height=65)
        case.run(*args)
        assert len(editor.saved) == len(tool.load_pack(path)["items"]) and not editor.problems
        assert "plan = 'bayfront'" in (case.configs / "baked_city.lua").read_text(encoding="utf-8")
        lines = [d for d in editor.saved if d["name"].startswith("dz_city_中线")]
        assert {round(d["yaw_deg"], 4) for d in lines} == {0, 1.5708}
        (case.configs / "bayfront.lua").unlink()
        assert "先更新脚本" in case.run(*args, code=1)


def test_ridge(case):
    """场景：雾松岭绝对高度回读、再次导入与切回平地"""
    import build_ridge
    pack, data = build_ridge.build()
    assert pack == json.loads(build_ridge.PACK.read_text(encoding="utf-8"))
    assert data == build_ridge.DATA.read_text(encoding="utf-8")
    case.run("scripts", case.root)
    with FakeEditor(case.root) as editor:
        editor.info.update(width=65, height=65)
        for _ in range(2):
            case.run("scene", case.root, build_ridge.PACK, "--url", editor.url)
            assert len(editor.saved) == len(pack["items"])
            assert [editor.elevation[x,z] for x in range(65) for z in range(65)] == pack["heights"]
        assert "plan = 'ridge'" in (case.configs / "baked_city.lua").read_text(encoding="utf-8")
        case.run("scene", case.root, build_ridge.PACK.with_name("bayfront.json"), "--url", editor.url)
        assert set(editor.elevation.values()) == {0}


def test_mountain(case):
    """场景：参数山地核对工程尺寸、地形、脚本和坏包拦截"""
    import generate_map
    pack = generate_map.generate(width=200, height=144, seed=9, extraction_count=2)
    path = case.pack(**pack)
    case.run("scripts", case.root)
    with FakeEditor(case.root) as editor:
        args = ("scene", case.root, path, "--url", editor.url)
        editor.info.update(width=65, height=65)
        assert "129×129" in case.run(*args, code=1)
        assert not editor.saves and not editor.decorations
        editor.info.update(width=129, height=129)
        case.run(*args)
        assert len(editor.saved) == len(pack["items"])
        assert [editor.elevation[x,z] for x in range(129) for z in range(129)] == pack["heights"]
        assert (case.configs / "baked_city.lua").read_text(encoding="utf8") == tool.mountain_lua(pack)
        pack["layout"]["sites"][0][0] = "invalid"
        case.pack(**pack)
        before = len(editor.calls)
        assert "layout" in case.run(*args, code=1)
        assert len(editor.calls) == before


def test_scene_pack(case):
    """场景：场景包有错时不碰编辑器"""
    good = {"name": "a", "model_id": 1, "pos_m": [0, 0, 0]}
    cell = {"x": 1, "z": 1, "texture_type": 5}
    bad = [{"tag": ""}, {"tag": "a b"}, {"tag": None}, {"seed": "1"}, {"seed": 1.5}, {"map": True}, {"items": {}},
           {"items": [{**good, "pos_m": [0, 0]}]}, {"items": [{**good, "model_id": "x"}]}, {"items": [{**good, "scale": [1, None, 1]}]},
           {"ground": [{**cell, "x": -1}]}, {"ground": [{**cell, "texture_type": i + 1} for i in range(33)]}]
    with FakeEditor(case.root) as editor:
        for changes in bad:
            assert "场景包 pack.json 的" in case.run("scene", case.root, case.pack(**changes), "--url", editor.url, code=1)
        assert not editor.calls
        for changes in ({"items": [{**good, "pos_m": [128.5, 0, 0]}]}, {"ground": [{**cell, "z": 129}]}):
            assert "在地图外" in case.run("scene", case.root, case.pack(**changes), "--url", editor.url, code=1)
        assert {name for name, _ in editor.calls} == {"get_map_info"}
        case.run("scene", case.root, case.pack(items=[{**good, "model_id": 1.0}], ground=[{**cell, "x": 2.0}]), "--url", editor.url)
        editor.panel = list(range(1000, 1032))
        assert "纹理面板放不下" in case.run("scene", case.root, case.pack(), "--url", editor.url, code=1)
        assert len(ours(editor)) == 1 and not editor.problems, editor.problems


def test_objects_offline(case):
    """物编：不开编辑器写入 44 个，文字和编号都不与原工程冲突，重跑不改动"""
    lang_path = case.root / "maps/EntryMap/zhlanguage.json"
    old_lang, url = json.loads(lang_path.read_text(encoding="utf-8")), free_url()
    case.run("scripts", case.root)
    before = snapshot(case.root)
    assert "新建 44" in case.run("objects", case.root, "--dry-run", "--url", url)
    assert snapshot(case.root) == before, "--dry-run 写了文件"
    case.run("objects", case.root, "--url", url)
    after = snapshot(case.root)
    allowed = ("zhlanguage.json", "asset_bindings.json", "asset_bindings.lua")
    touched = [name for name, data in before.items() if after.get(name) != data]
    assert all(name.endswith(allowed) for name in touched), f"动了工程原有的文件：{touched}"
    made, lang = objects(case), json.loads(lang_path.read_text(encoding="utf-8"))
    assert len(made) == 44 and lang.items() >= old_lang.items(), "丢了原来的文字"
    texts = [data[part] for _, data in made.values() for part in ("name", "description")]
    assert len(set(texts)) == 88 and all(lang[str(number)] for number in texts), "文字编号应当各用各的"
    assert not {str(number) for number in texts} & old_lang.keys()
    for key, (path, data) in made.items():
        assert int(path.stem) == data["key"] == data["_ref_"] == int(data["uid"]), key
        assert bound(case)["units" if path.parent.name == "editorunit" else "projectiles"]["generated"][key] == data["key"]
    # 字段名和值的类型都要在真实工程的物编或官方模板里出现过
    for kind in ("editorunit", "projectileall"):
        real = [json.loads(path.read_text(encoding="utf-8-sig")) for path in (BACKUP / "maps/EntryMap/editor_table" / kind).glob("*.json")]
        pack = json.loads((assets.PACKS / "objects.json").read_text(encoding="utf-8"))["templates"]
        known = set().union(*real, *pack.values())
        for key, (path, data) in made.items():
            assert path.parent.name != kind or data.keys() <= known, f"{key} 有陌生字段 {data.keys() - known}"
    hero, walker = made["survivor_hero"][1], made["zombie_walker"][1]
    assert hero["type"] == 1 and hero["common_atk_type"] == 999 and walker["type"] == 4
    assert walker["simple_common_atk"]["attack_range"] == 1.1 and walker["ori_speed"] == 2.45, "米和厘米没换算对"
    again = snapshot(case.root)
    assert "已是最新 44" in case.run("objects", case.root, "--url", url) and snapshot(case.root) == again, "重跑改动了文件"
    lua = (case.configs / "asset_bindings.lua").read_text(encoding="utf-8")
    assert f"zombie_walker = {walker['key']}," in lua


def test_objects_tuned(case):
    """物编：编辑器里调过的数值和文字保留，仓库改动照常更新，--force 全部恢复"""
    url, packs = free_url(), case.root.parent / "packs"
    shutil.copytree(assets.PACKS, packs)
    lang_path = case.root / "maps/EntryMap/zhlanguage.json"
    case.run("scripts", case.root)
    case.run("objects", case.root, "--url", url)
    path, data = objects(case)["zombie_walker"]
    data["hp_max"], data["simple_common_atk"]["attack_range"], data["my_field"] = 777.0, 2.0, 1
    put(path, json.dumps(untuple(data)))
    lang = json.loads(lang_path.read_text(encoding="utf-8"))
    lang[str(data["name"])] = "我的行尸"
    put(lang_path, json.dumps(lang, ensure_ascii=False))
    pack = json.loads((packs / "objects.json").read_text(encoding="utf-8"))
    pack["units"]["zombie_walker"]["set"]["ori_speed"] = 2.9
    pack["units"]["zombie_walker"]["set"]["hp_max"] = 150.0
    pack["units"]["zombie_runner"]["name"] = "飞毛腿"
    put(packs / "objects.json", json.dumps(pack, ensure_ascii=False))
    with patch.object(assets, "PACKS", packs):
        out = case.run("objects", case.root, "--url", url)
        assert "更新 2" in out and "3 处" in out, out
        for _ in range(2):    # 第二遍也不能忘记哪些是编辑器里改的
            now = objects(case)["zombie_walker"][1]
            assert (now["hp_max"], now["simple_common_atk"]["attack_range"], now["ori_speed"], now["my_field"]) == (777.0, 2.0, 2.9, 1)
            lang = json.loads(lang_path.read_text(encoding="utf-8"))
            assert lang[str(now["name"])] == "我的行尸" and "飞毛腿" in lang.values() and "疾跑丧尸" not in lang.values()
            out = case.run("objects", case.root, "--url", url)
            assert "更新 0" in out and "3 处" in out
        case.run("objects", case.root, "--url", url, "--force")
        now = objects(case)["zombie_walker"][1]
        assert (now["hp_max"], now["simple_common_atk"]["attack_range"], now["my_field"]) == (150.0, 1.1, 1)
        assert json.loads(lang_path.read_text(encoding="utf-8"))[str(now["name"])] == "普通行尸"
    assert any(case.root.glob("maps/EntryMap/deadzone-backup-*/editorunit/*.json")), "改动前没有备份"


def test_objects_taken(case):
    """物编：编号被占用就换号，不覆盖别人的物编，记录丢了能认回自己的"""
    url, base = free_url(), case.root / "maps/EntryMap/editor_table"
    for name in ("editorunit/134218001.json", "abilityall/134218002.json"):
        put(base / name, '{"key": 1, "name": 5}')
    case.run("scripts", case.root)
    assert "换号" in case.run("objects", case.root, "--url", url)
    made = objects(case)
    assert (base / "editorunit/134218001.json").read_text() == '{"key": 1, "name": 5}'
    assert not {made[key][1]["key"] for key in ("zombie_walker", "zombie_runner")} & {134218001, 134218002}
    (case.configs / "asset_bindings.json").unlink()
    out = case.run("objects", case.root, "--url", url)
    assert "已是最新 42" in out and len(objects(case)) >= 44, out


def test_objects_live(case):
    """物编：开着编辑器时先保存、写入、热更、再保存，热更失败会说明怎么办"""
    case.run("scripts", case.root)
    with FakeEditor(case.root) as editor:
        editor.memory[case.root / "maps/EntryMap/editor_table/editorunit/134999999.json"] = {"key": 134999999, "suffix": "没存盘的改动"}
        assert "新物编都在列表里" in case.run("objects", case.root, "--url", editor.url)
        assert [name for name, _ in editor.calls if name != "get_map_info"] == [
            "save_editor", "hotfix_object_editor", "save_editor", "get_object_editor_list"]
        assert len(objects(case)) == 44 and not editor.problems, editor.problems
        assert (case.root / "maps/EntryMap/editor_table/editorunit/134999999.json").is_file(), "丢了编辑器里没存盘的改动"
        out = case.run("objects", case.root, "--url", editor.url)
        assert "已是最新 44" in out, "编辑器存盘改了写法就误报：" + out
        path, data = objects(case)["zombie_walker"]
        put(path, json.dumps({**data, "ori_speed": 9.0}))
        editor.hotfix_object_editor()
        editor.fail = {"hotfix_object_editor": {2: "error"}}
        out = case.run("objects", case.root, "--url", editor.url, "--force", code=1)
        assert "不要在编辑器里保存" in out, out


def test_resources(case):
    """素材：核对、挑选、下载官方模型特效音效，只登记下载成功的，重跑不重复下载"""
    case.run("scripts", case.root)
    with FakeEditor(case.root) as editor:
        assert "要下载" in case.run("resources", case.root, "--dry-run", "--url", editor.url)
        assert not editor.models and not (case.configs / "asset_bindings.json").exists()
        editor.gone = {200947, 400001}
        out = case.run("resources", case.root, "--url", editor.url)
        assert "[200947] 下载失败" in out and "[400001] 下载失败" in out and "已没有" not in out, out
        # 下载失败时会换另一种参数写法再试一次，假编辑器只会为这个抱怨
        assert all("_id_list' is a required property" in text for text in editor.problems), editor.problems
        packs, table = bound(case), {number for number, *_ in SOUNDS}
        assert "zombie_walker" not in packs["models"]["tactical"] and packs["models"]["tactical"]["zombie_runner"] == 200948
        assert set(packs["models"]["cyber"].values()) <= editor.models and {200662, 100213} & editor.models, "墙体模型也要下载"
        assert {103705, 104350} <= editor.effects, "弹道物编引用的特效也要下载"
        assert set(packs["sfx"]["official"].values()) <= editor.sounds <= table and "fire_glock19" not in packs["sfx"]["official"]
        assert packs["sfx"]["official"]["heartbeat_low_hp"] == 400007 and packs["sfx"]["official"]["fire_awm"] == 400004
        assert packs["sfx"]["official"]["threat_coastal"] == 400005, "时长条件没生效"
        assert len({packs["vfx"]["official"][key] for key in ("muzzle_pistol", "muzzle_smg", "muzzle_shotgun")}) == 3, "相近的键应当挑不同的素材"
        assert "| `fire_awm` | 400004 | 狙击枪射击 |" in (case.configs / "asset_match.md").read_text(encoding="utf-8")
        editor.gone = set()
        count = editor.count("download_editor_model_resource")
        case.run("resources", case.root, "--url", editor.url)
        assert editor.count("download_editor_model_resource") == count + 1, "已下载的又下了一遍"
        assert bound(case)["models"]["tactical"]["zombie_walker"] == 200947 and bound(case)["sfx"]["official"]["fire_glock19"] == 400001


def test_resources_broken(case):
    """素材：参数表两种写法都能下载，连续失败就停下并保住已完成的部分"""
    case.run("scripts", case.root)
    with FakeEditor(case.root, strict=True) as editor:
        case.run("resources", case.root, "--url", editor.url)
        assert editor.models and editor.sounds and editor.effects
    shutil.rmtree(case.configs)
    case.run("scripts", case.root)
    with FakeEditor(case.root) as editor:
        editor.gone = {number for number, *_ in SOUNDS}
        assert "先停下" in case.run("resources", case.root, "--url", editor.url, code=1)
        assert bound(case)["models"]["tactical"] and not bound(case)["sfx"]["official"]
    assert "连不上" in case.run("resources", case.root, "--url", free_url(), code=1)


def test_use(case):
    """切换：整类、单键、恢复默认，写错会说明可选项，认领手动导入的音频"""
    audio, choice = case.root.parent / "audio", case.configs / "asset_choice.lua"
    for name in ("dz_fire_akm", "dz_fire_awm", "dz_loot_open"):
        put(audio / f"{name}.wav", b"RIFF")
    case.run("scripts", case.root)
    with patch.object(assets, "AUDIO", audio):
        assert "默认顺序" in case.run("use", case.root) and not choice.exists()
        out = case.run("use", case.root, "models=cyber", "sfx=generated", "sfx.fire_akm=140196", "lights=off")
        assert "先运行 resources" in out and "3 个 WAV" in out, out
        assert tool.without_comments(choice.read_text(encoding="utf-8")).split() == (
            "return { ['lights'] = 'off', ['models'] = 'cyber', ['sfx'] = 'generated', ['sfx.fire_akm'] = 140196, }").split()
        # 新编辑器登记在 editor_table，旧编辑器登记在 custom 的 py 文件里
        put(case.root / "editor_table/editorsound/134300001.json", json.dumps({"key": 134300001, "name": "dz_fire_akm"}))
        put(case.root / "custom/custom_editor_sound.py", "# -*- encoding:utf-8 -*-\n_reload_all = True\n\n\n"
            "data = {134300002: {'key': 134300002, 'name': 'dz_fire_awm.wav'}, 134300003: {'key': 134300003, 'name': '别人的'}}")
        out = case.run("use", case.root, "sfx.fire_akm=default", "models=default")
        assert bound(case)["sfx"]["generated"] == {"fire_akm": 134300001, "fire_awm": 134300002} and "WAV" not in out
        assert assets.read_choice(tool.locate(case.root)) == {"lights": "off", "sfx": "generated"}
        put(choice, "return { models = 'cyber', [\"sfx.fire_akm\"] = 'official', -- lights = 'off'\n}")
        case.run("use", case.root, "vfx=off")
        assert assets.read_choice(tool.locate(case.root)) == {"models": "cyber", "sfx.fire_akm": "official", "vfx": "off"}, "手改的内容丢了"
        saved = choice.read_bytes()
        for bad, hint in (("models=nope", "tactical"), ("music=off", "类别有"), ("sfx.nope=off", "没有 nope"), ("models", "写法"), ("models=5", "tactical")):
            assert hint in case.run("use", case.root, bad, code=1) and choice.read_bytes() == saved
    # 重装脚本不能丢掉选择和编号
    case.run("scripts", case.root)
    assert choice.read_bytes() == saved and bound(case)["sfx"]["generated"]


def test_offline(case):
    """离线：all 先做完能做的，照提示补跑一条命令即可完成"""
    url, pack = free_url(), case.pack()
    before = snapshot(case.root)
    case.run("all", case.root, "--scene", pack, "--url", url, "--dry-run")
    assert "编辑器：连不上" in case.run("check", case.root, "--url", url)
    assert snapshot(case.root) == before, "check 或 --dry-run 写了文件"
    assert "连不上 Y3 编辑器" in case.run("icons", case.root, "--url", url, code=1)
    assert "连不上 Y3 编辑器" in case.run("scene", case.root, pack, "--url", url, code=1)
    text = case.run("all", case.root, "--scene", pack, "--url", url)
    assert not any(tool.script_changes(case.script / "deadzone")) and "离线部分已完成" in text, text
    commands = [line.strip() for line in text.splitlines() if line.strip().startswith("python ")]
    assert len(commands) == 1, text
    words = shlex.split(commands[0].replace("\\", "/"))
    assert Path(words[1]) == Path(tool.__file__).resolve()
    with FakeEditor(case.root, port=int(url.split(":")[2].split("/")[0])) as editor:
        case.run(*words[2:])
        assert sorted(case.ids()) == case.names and len(ours(editor)) == 450 and (case.configs / "baked_city.lua").exists()
        assert "编辑器：已打开这张地图" in case.run("check", case.root, "--url", editor.url)
        assert set(bound(case)) == {"models", "projectiles", "sfx", "units", "vfx"} and len(objects(case)) == 44
        done = len(editor.calls)
        case.run("all", case.root, "--url", editor.url)
        again = {name for name, _ in editor.calls[done:]}
        assert not [name for name in again if name.startswith(("import_", "download_", "hotfix_"))], f"重跑又导了一遍：{again}"
        put(case.art / "dz_alpha.png", png(77))
        editor.fail["import_editor_icon"] = {6: "drop"}
        assert "场景还没有开始导入" in case.run("all", case.root, "--scene", pack, "--url", editor.url, code=1)


def test_command_line(case):
    """命令行：直接运行时的退出码与中文输出"""
    def run(*args):
        script = Path(tool.__file__).resolve()
        return subprocess.run([sys.executable, str(script), *map(str, args)], capture_output=True, encoding="utf-8", timeout=30,
                              env={key: value for key, value in os.environ.items() if key != "PYTHONUTF8"})
    with FakeEditor(case.root) as editor:
        done = run("check", case.root, "--url", editor.url)
        assert done.returncode == 0 and "编辑器：已打开这张地图，可以导入" in done.stdout, done
    done = run("scripts", case.art)
    assert done.returncode == 1 and "没有完成：这里不像 Y3 工程" in done.stderr, done
    assert run("nothing", case.root).returncode == 2


def test_fake_editor(case):
    """假编辑器：按工具表拒绝未知工具、缺参数和类型错误"""
    with FakeEditor(case.root) as editor:
        client = tool.McpClient(editor.url).connect()
        for name, arguments in (("no_such_tool", {}), ("import_editor_icon", {}), ("import_editor_icon", {"image_path": 1}),
                                ("delete_decorations", {"ids": ["1"]}), ("delete_decorations", {"ids": [True]}),
                                ("save_editor", {"x": 1}), ("download_editor_model_resource", {"editor_model_id_list": [1]})):
            try:
                client.call(name, arguments)
            except tool.ToolError:
                continue
            raise AssertionError(f"假编辑器放过了 {name} {arguments}")
        assert len(editor.problems) == 7


def prepare(sources):
    tool.packager.SOURCES.update(sources)
    tool.SETTLE = tool.AFTER_SAVE = 0
    tool.ICON_WAIT, tool.CALL_TIMEOUT = 0.2, 2


def run_case(name, template, folder):
    start = time.time()
    folder.mkdir()
    try:
        globals()[name](Case(template, folder))
        error = ""
    except Exception:  # noqa: BLE001 - 单个用例出错不影响其余用例
        error = "\n" + traceback.format_exc()
    return name, time.time() - start, error


def stamps(root):
    return {path: (path.stat().st_size, path.stat().st_mtime_ns) for path in root.rglob("*") if path.is_file()}


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("filter", nargs="?", default="", help="只跑名字包含这段文字的用例")
    args = parser.parse_args()
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    absent = [path for path in (SCHEMAS, BACKUP, HUTONG) if not path.exists()]
    if absent:
        print("缺少测试数据：" + "、".join(map(str, absent)))
        return 1

    names = [name for name, value in globals().items() if name.startswith("test_") and args.filter in value.__doc__]
    before, failed = stamps(BACKUP), 0
    with tempfile.TemporaryDirectory(prefix="y3-import-") as tmp:
        base = Path(tmp).resolve()
        make_template(base / "template")
        with ProcessPoolExecutor(max(1, min(8, (os.cpu_count() or 2) - 1)), initializer=prepare,
                                 initargs=(copy_sources(base / "sources"),)) as pool:
            jobs = [pool.submit(run_case, name, base / "template", base / str(index)) for index, name in enumerate(names)]
            for job in jobs:
                name, seconds, error = job.result()
                failed += bool(error)
                print(f"{'FAIL' if error else 'PASS'} {globals()[name].__doc__}（{seconds:.1f}s）{error}", flush=True)
    if stamps(BACKUP) != before:
        failed += 1
        print("FAIL 测试改动了备份工程")
    print(f"RESULT: {'FAIL' if failed else 'PASS'}（{len(names) - failed}/{len(names)} 通过）")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
