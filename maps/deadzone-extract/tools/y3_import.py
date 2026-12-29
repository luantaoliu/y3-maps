#!/usr/bin/env python3
"""
把做好的内容导进 Y3 工程
=======================================================================
脚本和物编是纯文件，没有 Y3 编辑器也能先写好。装好编辑器、打开这张地图后再跑 all，
图标、官方素材和场景一次导完。

  python tools/y3_import.py check     <Y3工程>
  python tools/y3_import.py scripts   <Y3工程>
  python tools/y3_import.py objects   <Y3工程>                  # 单位、弹道物编
  python tools/y3_import.py icons     <Y3工程>                  # 要开着编辑器
  python tools/y3_import.py resources <Y3工程>                  # 要开着编辑器：官方模型、特效、音效
  python tools/y3_import.py scene     <Y3工程> pack.json        # 要开着编辑器
  python tools/y3_import.py all       <Y3工程> --scene pack.json

  python tools/y3_import.py use <Y3工程>                        # 看每类素材在用哪一套
  python tools/y3_import.py use <Y3工程> models=cyber sfx=generated sfx.fire_akm=140196

<Y3工程> 可以是工程根目录、maps/EntryMap 或 script 目录。除 check 外都能加 --dry-run
只看不写（use 直接生效）。中断后重跑同一条命令会接着做，已导入且没换过的图标不会重复导入。
退出码 0 为完成，1 为失败。all 在编辑器没开时做完离线部分也返回 0，并给出之后要补跑的命令。
"""
import argparse
import hashlib
import http.client
import json
import math
import os
import re
import shutil
import stat
import sys
import tempfile
import time
import urllib.error
import urllib.request
from collections import Counter
from pathlib import Path

import build_script_package as packager

ART = packager.MAP_ROOT / "assets" / "ui"
URL = "http://127.0.0.1:8765/mcp"
CALL_TIMEOUT = 300       # 下载模型和批量摆放都可能要几分钟
SETTLE = 3               # 编辑器要求改动后隔几秒再保存，否则可能存不全
AFTER_SAVE = 1           # 刚保存完就导入会失败
ICON_WAIT = 5            # 等图标登记文件出现的秒数
MODEL_BATCH, DELETE_BATCH, ADD_BATCH, GROUND_BATCH = 20, 200, 200, 500
TEXTURE_LIMIT = 32       # 编辑器地形纹理面板的格子数
CUSTOM_ICON = 1 << 27    # 自建图标编号从这里起

MODEL_LINE = "DeadzoneSceneModel = require('deadzone.shared.scripts.scene_model')(GameAPI, Fix32)"
START_LINE = "include 'deadzone.scripts.main'"
KEEP = ("camp_art_ids.lua", "camp_art_ids.json", "baked_city.lua",
        "asset_bindings.json", "asset_bindings.lua", "asset_choice.lua", "asset_match.md")
LUA_WORDS = set("and break do else elseif end false for function goto if in local nil not or repeat return then true until while".split())


class Failure(Exception):
    """可以直接给用户看的失败原因。"""


class EditorOffline(Failure):
    """一开始就连不上编辑器。"""


class ConnectionLost(Failure):
    """做到一半断开或超时。最后一次调用是否生效无从得知，不能重试。"""


class ToolError(Failure):
    """编辑器收到了调用，但回报失败。"""


# ---- 编辑器连接 -------------------------------------------------------

class McpClient:
    def __init__(self, url):
        self.url = url
        self.session = None
        self.serial = 0
        # 系统代理会截走发往 127.0.0.1 的请求，这里强制直连。
        self.opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))

    def connect(self):
        try:
            self._post("initialize", {"protocolVersion": "2024-11-05", "capabilities": {},
                                      "clientInfo": {"name": "y3_import", "version": "1.0"}}, timeout=10)
            self._post("notifications/initialized", timeout=10, notify=True)
        except Failure as error:
            raise EditorOffline(f"连不上 Y3 编辑器（{self.url}）：{error}") from error
        return self

    def call(self, tool, arguments=None):
        """返回 (文字, 解析出的对象或 None)。"""
        message = self._post("tools/call", {"name": tool, "arguments": arguments or {}}, label=tool)
        if "error" in message:
            error = message["error"]
            raise ToolError(f"{tool} 报错：{error.get('message', error) if isinstance(error, dict) else error}")
        result = message.get("result") or {}
        texts = [item.get("text", "") for item in result.get("content") or [] if item.get("type") == "text"]
        text = "\n".join(texts)
        payload = next((value for value in map(loads, [text, *texts[:1]]) if value is not None), None)
        if payload is None:
            payload = result.get("structuredContent")
        if result.get("isError") or refused(text, payload):
            raise ToolError(f"{tool} 报错：{text.strip()[:300] or '没有说明原因'}")
        return text, payload

    def save(self):
        time.sleep(SETTLE)
        self.call("save_editor")
        time.sleep(AFTER_SAVE)

    def _post(self, method, params=None, timeout=None, notify=False, label=None):
        label = label or method
        body = {"jsonrpc": "2.0", "method": method}
        if params is not None:
            body["params"] = params
        if not notify:
            self.serial += 1
            body["id"] = self.serial
        headers = {"Content-Type": "application/json", "Accept": "application/json, text/event-stream"}
        if self.session:
            headers["Mcp-Session-Id"] = self.session
        request = urllib.request.Request(self.url, json.dumps(body).encode("utf-8"), headers, method="POST")
        try:
            with self.opener.open(request, timeout=timeout or CALL_TIMEOUT) as reply:
                self.session = reply.headers.get("Mcp-Session-Id") or self.session
                if notify:
                    return None
                for message in messages(reply):
                    if isinstance(message, dict) and str(message.get("id")) == str(self.serial):
                        return message
        except urllib.error.HTTPError as error:
            raise ToolError(f"{label} 返回 HTTP {error.code}：{error.read(300).decode('utf-8', 'replace').strip()}") from error
        except TimeoutError as error:
            raise ConnectionLost(f"{label} 超时，编辑器没有应答") from error
        except (urllib.error.URLError, ConnectionError, http.client.HTTPException) as error:
            if isinstance(getattr(error, "reason", None), TimeoutError):
                raise ConnectionLost(f"{label} 超时，编辑器没有应答") from error
            if isinstance(getattr(error, "reason", None), ConnectionRefusedError):
                raise ConnectionLost("这个地址上没有程序应答，编辑器可能没开") from error
            raise ConnectionLost(f"{label} 时连接断开（{getattr(error, 'reason', None) or error}）") from error
        except json.JSONDecodeError as error:
            raise ToolError(f"{label} 的应答不是 JSON，这个地址可能不是 Y3 编辑器") from error
        raise ToolError(f"{label} 没有返回结果")


def messages(reply):
    """应答可能是整段 JSON，也可能是事件流，流里还会夹着进度通知。"""
    if "text/event-stream" in reply.headers.get("Content-Type", ""):
        lines = reply    # 逐行读，拿到要的应答就走，不等服务器关流
    else:
        raw = reply.read()
        if raw.lstrip()[:1] in (b"{", b"["):
            data = json.loads(raw.decode("utf-8", "replace"))
            yield from data if isinstance(data, list) else [data]
            return
        lines = raw.splitlines()
    data = []
    for line in lines:
        line = line.decode("utf-8", "replace").rstrip("\r\n")
        if line.startswith("data:"):
            data.append(line[5:].strip())
        elif not line and any(data):
            yield json.loads("\n".join(data))
            data = []
    if any(data):
        yield json.loads("\n".join(data))


def loads(text):
    """工具把 JSON 放在文字里，偶尔会包两层。"""
    for _ in range(2):
        try:
            text = json.loads(text)
        except (ValueError, TypeError):
            return None
        if not isinstance(text, str):
            return text
    return None


def refused(text, payload):
    if isinstance(payload, dict):
        return (payload.get("success") is False or payload.get("ok") is False or bool(payload.get("error"))
                or str(payload.get("status", "")).lower() in ("error", "failed", "fail"))
    return payload is None and bool(re.match(r"\W*(error|traceback|错误|[\u4e00-\u9fff]{0,4}失败)", text, re.I))


def dig(value, key):
    """按字段名逐层找，不依赖外面包了几层。"""
    if isinstance(value, dict):
        if key in value:
            return value[key]
        value = list(value.values())
    if isinstance(value, list):
        for item in value:
            if isinstance(item, (dict, list)):
                found = dig(item, key)
                if found is not None:
                    return found
    return None


def log_tail(client):
    try:
        text, _ = client.call("get_editor_log")
    except Failure:
        return ""
    lines = [line.rstrip() for line in text.splitlines() if line.strip()][-6:]
    return "\n编辑器日志最后几行：\n" + "\n".join("    " + line[:200] for line in lines) if lines else ""


class Editor:
    """用到时才连接，并确认编辑器里开着的就是目标地图。"""

    def __init__(self, url, project):
        self.url, self.project = url, project
        self.client = self.info = self.offline = None
        self.icons_need_save = False    # 有的版本保存后才写图标登记文件

    def open(self):
        if self.offline:    # 连不上要等上两秒，同一次运行里不用反复试
            raise self.offline
        if self.client is None:
            try:
                client = McpClient(self.url).connect()
            except EditorOffline as error:
                self.offline = error
                raise
            text, info = client.call("get_map_info")
            check_same_map(info if info is not None else text, self.project)
            self.client, self.info = client, info
        return self.client


def check_same_map(info, project):
    def strings(value):
        if isinstance(value, str):
            yield value
        elif isinstance(value, (dict, list)):
            for item in value.values() if isinstance(value, dict) else value:
                yield from strings(item)

    def normal(path):
        return os.path.normcase(os.path.realpath(path))

    paths = [normal(text) for text in strings(info) if len(text) < 1000 and os.path.isabs(text)]
    root, here = normal(project.root), normal(project.map_dir)
    in_map = any(path == here or path.startswith(here + os.sep) for path in paths)
    other = [path for path in paths if path.startswith(os.path.join(root, "maps") + os.sep)]
    if in_map or (root in paths and not other):
        return
    raise Failure(f"编辑器里打开的不是这张地图，没有做任何改动。\n  目标：{project.map_dir}\n"
                  f"  编辑器：{json.dumps(info, ensure_ascii=False)[:400]}")


# ---- 工程与文件 -------------------------------------------------------

class Project:
    def __init__(self, root, map_dir):
        self.root, self.map_dir = root, map_dir
        self.script = map_dir / "script"
        self.main = self.script / "main.lua"
        self.package = self.script / packager.PACKAGE
        self.configs = self.package / "configs"
        self.ids, self.sums, self.baked = (self.configs / name for name in KEEP[:3])
        self.bindings, _, self.choice, self.match = (self.configs / name for name in KEEP[3:])

    def guard(self):
        for path in (self.script, self.main):
            if is_link(path):
                raise Failure(f"拒绝写入软链接或目录联接：{path}")
        if not self.script.is_dir():
            raise Failure(f"地图里没有 script 目录：{self.map_dir}\n先在编辑器里新建或打开一次这个工程。")
        packager.check_target(self.package)

    def need_scripts(self):
        if not self.configs.is_dir():
            raise Failure("工程里还没装脚本，先运行 scripts 子命令。")


def is_link(path):
    try:
        info = path.lstat()
    except FileNotFoundError:
        return False
    return stat.S_ISLNK(info.st_mode) or bool(getattr(info, "st_file_attributes", 0) & stat.FILE_ATTRIBUTE_REPARSE_POINT)


def locate(text):
    # 不能用 resolve()，否则目录联接会被悄悄换成真实目录，后面就查不出来了。
    path = Path(os.path.abspath(text))
    if not path.is_dir():
        raise Failure(f"找不到目录：{path}")
    if path.name.lower() == "script" and path.parent.parent.name.lower() == "maps":
        return Project(path.parents[2], path.parent)
    if path.parent.name.lower() == "maps":
        return Project(path.parent.parent, path)
    maps = [item for item in sorted((path / "maps").glob("*")) if (item / "script").is_dir()]
    entry = dig(read_json(path / "header.project"), "entry_map")
    entry = entry.get("name") if isinstance(entry, dict) else "EntryMap"
    picked = [item for item in maps if item.name == entry] or maps
    if len(picked) == 1:
        return Project(path, picked[0])
    if picked:
        raise Failure("工程里有多张地图，请直接给出其中一张的目录：\n" + "\n".join(f"  {item}" for item in picked))
    raise Failure(f"这里不像 Y3 工程：{path}\n请给出工程根目录、maps/EntryMap 或其中的 script 目录。")


def read_json(path):
    try:
        return json.loads(path.read_text(encoding="utf-8-sig"))
    except (OSError, ValueError):
        return None


def write_file(path, data):
    temp = path.with_name(path.name + ".tmp")
    temp.write_bytes(data if isinstance(data, bytes) else data.encode("utf-8"))
    os.replace(temp, path)


def sha1(path):
    return hashlib.sha1(path.read_bytes()).hexdigest()


# ---- 脚本与入口 -------------------------------------------------------

def script_changes(package, overwrite_ids=False):
    """和仓库对照，返回 (缺少, 不同, 多余) 的脚本。"""
    expected, current = {}, {}
    for name, source in packager.SOURCES.items():
        for table, base in ((expected, source), (current, package / name)):
            for path in base.rglob("*.lua"):
                table[f"{name}/{path.relative_to(base).as_posix()}"] = path.read_bytes()
    ids, defaults = "configs/editor_ids.lua", "configs/editor_defaults.lua"
    if ids in current and current[ids] != expected[ids] and not overwrite_ids:
        # 安装工具会留下工程自己的编号表，把仓库版本放进 editor_defaults.lua。
        expected[defaults], expected[ids] = expected[ids], current[ids]
    missing = sorted(expected.keys() - current.keys())
    for name in KEEP:
        expected.pop(f"configs/{name}", None)
        current.pop(f"configs/{name}", None)
    changed = sorted(name for name in expected.keys() & current.keys() if expected[name] != current[name])
    return missing, changed, sorted(current.keys() - expected.keys())


def describe(changes):
    parts = [f"{label} {len(names)} 个（{'、'.join(names[:3])}{' 等' if len(names) > 3 else ''}）"
             for label, names in zip(("缺少", "不同", "多余"), changes) if names]
    return "，".join(parts)


LUA_TOKEN = re.compile(r"""--\[(=*)\[.*?(?:\]\1\]|\Z)|--[^\n]*|'(?:\\.|[^'\\\n])*'|"(?:\\.|[^"\\\n])*\"""", re.S)


def without_comments(text):
    return LUA_TOKEN.sub(lambda m: m[0] if m[0][0] in "'\"" else re.sub(r"[^\n]", " ", m[0]), text)


def squash(line):
    return re.sub(r"\s+", "", line).replace('"', "'").rstrip(";")


def line_kind(code):
    code = squash(code)
    if re.fullmatch(r"(?:\w+=)?require\(?'y3'\)?", code):
        return "y3"
    if code == squash(MODEL_LINE):
        return "model"
    if re.fullmatch(r"(?:include|require)\(?'deadzone\.scripts\.main'\)?", code):
        return "start"
    return {"DeadzoneCoastalScene=true": "coastal"}.get(code, "model?" if code.startswith("DeadzoneSceneModel=") else None)


def patch_main(text):
    """返回 (新内容, 说明)。只动接入本地图的几行，其余连同换行符原样保留。"""
    eol = "\r\n" if "\r\n" in text else "\n"
    cr = eol[:-1]
    closed = text.endswith("\n")
    lines = (text if closed else text + eol).split("\n")[:-1]
    kinds = [line_kind(code) for code in without_comments(text).split("\n")][:len(lines)]
    notes = []
    if "y3" not in kinds:
        at = 1 if re.match(r"\s*--(?!\[)", lines[0]) and "resource block" not in lines[0] else 0
        lines.insert(at, "require 'y3'" + cr)
        kinds.insert(at, "y3")
        notes.append("补上 require 'y3'")
    y3 = kinds.index("y3")
    start = next((i for i, kind in enumerate(kinds) if kind == "start" and i > y3), None)
    model = next((i for i, kind in enumerate(kinds) if kind == "model" and y3 < i and (start is None or i < start)), None)
    out = []
    for i, (line, kind) in enumerate(zip(lines, kinds)):
        if kind == "coastal":
            notes.append("去掉已停用的 DeadzoneCoastalScene")
        elif (kind == "model" and i != model) or (kind == "start" and i != start):
            notes.append(f"去掉重复或位置不对的 {line.strip()[:40]}")
        elif kind == "start" and squash(line).startswith("require"):
            out.append(START_LINE + cr)
            notes.append("入口改用 include 载入")
        else:
            out.append(line)
        if kind == "model?":
            notes.append(f"第 {i + 1} 行另有 DeadzoneSceneModel 赋值，没有改动，请自行确认")
        if i == y3 and model is None:
            out.append(MODEL_LINE + cr)
            notes.append("加上 DeadzoneSceneModel")
        if start is None and i == (y3 if model is None else model):
            out.append(START_LINE + cr)
            notes.append("加上 include 'deadzone.scripts.main'")
    result = "\n".join(out) + "\n"
    return (result if closed else result[:-len(eol)]), notes


def plan_main(project):
    """返回 (新的字节内容或 None, 说明)。"""
    if not project.main.is_file():
        raise Failure(f"找不到入口脚本：{project.main}\n先在编辑器里新建或打开一次这个工程。")
    raw = project.main.read_bytes()
    bom = b"\xef\xbb\xbf" if raw.startswith(b"\xef\xbb\xbf") else b""
    text, notes = patch_main(raw[len(bom):].decode("utf-8", "surrogateescape"))
    data = bom + text.encode("utf-8", "surrogateescape")
    return (data if data != raw else None), notes


def install_scripts(project, overwrite_ids=False, dry_run=False):
    project.guard()
    main, notes = plan_main(project)    # 入口改不了就别动脚本
    changes = script_changes(project.package, overwrite_ids)
    if not any(changes):
        print("脚本：已是最新")
    elif dry_run:
        print(f"脚本：将安装到 {project.package}，{describe(changes)}")
    else:
        # 安装工具会整个换掉 configs，这几个只在工程里有的文件要放回去。
        kept = {path: path.read_bytes() for path in (project.configs / name for name in KEEP) if path.is_file()}
        count, ids_kept = packager.install(project.script, overwrite_ids)
        for path, data in kept.items():
            write_file(path, data)
        print(f"脚本：已安装 {count} 个到 {project.package}" + ("，保留了工程自己的 editor_ids.lua" if ids_kept else ""))
    if main is None:
        print("入口：main.lua 已接好")
    elif not dry_run:
        backup = Path(tempfile.mkdtemp(dir=project.map_dir, prefix="deadzone-backup-"))
        shutil.copy2(project.main, backup / "main.lua")
        write_file(project.main, main)
        print(f"入口：main.lua 已改好，原文件备份在 {backup}")
    else:
        print("入口：将修改 main.lua")
    for note in notes:
        print(f"  {note}")
    if not (project.script / "y3/init.lua").is_file():
        print("注意：script/y3 还没有 Y3 的 Lua 库，用 VS Code 的 Y3 开发助手初始化后才能进游戏。")


# ---- 图标 -------------------------------------------------------------

def icon_sources():
    found = {}
    for path in [*sorted(ART.glob("dz_*.png")), *sorted((ART / "icons").glob("*.png"))]:
        name = path.stem[3:] if path.parent == ART else path.stem
        if name in found:
            raise Failure(f"两张图用了同一个名字 {name}：{found[name]} 和 {path}")
        found[name] = path
    return found


def read_ids(path):
    if not path.is_file():
        return {}
    code = without_comments(path.read_text(encoding="utf-8-sig"))
    pairs = re.findall(r"""(?:([A-Za-z_]\w*)|\[\s*['"]([^'"]+)['"]\s*\])\s*=\s*(\d+)""", code)
    return {plain or quoted: int(value) for plain, quoted, value in pairs if int(value)}


def write_ids(project, ids, sums):
    def key(name):
        plain = re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", name) and name not in LUA_WORDS
        return name if plain else f"[{json.dumps(name, ensure_ascii=False)}]"

    body = "".join(f"    {key(name)} = {ids[name]},\n" for name in sorted(ids))
    # 先写编号再写校验值：断在两次写入之间时，宁可多导一次，也不能把旧编号当成新图。
    write_file(project.ids, "-- 由 tools/y3_import.py 写入：图片名对应的编辑器图标编号。\nreturn {\n" + body + "}\n")
    write_file(project.sums, json.dumps(sums, ensure_ascii=False, indent=1, sort_keys=True) + "\n")


def registered_icons(project):
    table = {}
    for path in (project.root / "editor_table/editoricon").glob("*.json"):
        data = read_json(path)    # 编辑器可能正写到一半，读不出就等下一轮
        if isinstance(data, dict) and str(data.get("key", path.stem)).isdigit():
            table[int(data.get("key", path.stem))] = data
    return table


def original_sums(project):
    """编辑器会压缩图标，但在 OriginalRes 里留着导入时的原图，可以用来判断有没有换过图。"""
    sums = {}
    for path in (project.root / "custom/OriginalRes/icon").glob("*/meta.json"):
        meta = read_json(path)
        if isinstance(meta, dict) and meta.get("id") and meta.get("source_path"):
            image = path.parent / str(meta["source_path"])
            if image.is_file():
                sums[int(meta["id"])] = sha1(image)
    return sums


class IconPlan:
    def __init__(self, project):
        self.ids = read_ids(project.ids)
        self.sums = read_json(project.sums)
        self.sums = self.sums if isinstance(self.sums, dict) else {}
        self.total = 0
        self.kept, self.reused, self.todo = [], [], []    # todo：(名字, 图片, 校验值, 原因)
        self.lost = []    # 有编号，但工程里没登记
        table, originals = registered_icons(project), original_sums(project)
        named = {}
        for icon, data in sorted(table.items()):
            named.setdefault(data.get("name"), []).append(icon)
        for name, path in icon_sources().items():
            self.total += 1
            digest, icon = sha1(path), self.ids.get(name)
            alive = icon in table
            if alive and (self.sums.get(name) or originals.get(icon) or digest) == digest:
                self.kept.append(name)
                self.sums[name] = digest
                continue
            same = named.get(path.stem, [])
            match = [item for item in same if originals.get(item) == digest]
            if not match and not alive and self.sums.get(name, digest) == digest:
                match = [item for item in same if item not in originals]
            if match:
                self.reused.append(name)
                self.ids[name], self.sums[name] = match[0], digest
                continue
            if icon is not None and not alive:
                self.lost.append(name)
            self.todo.append((name, path, digest, "工程里找不到原编号" if name in self.lost else "换过图" if alive or same else "新图"))


def import_icon(editor, project, path):
    before = registered_icons(project)
    text, payload = editor.client.call("import_editor_icon", {"image_path": path.resolve().as_posix()})
    # 返回格式没有文档，只认落在自建图标号段里、且唯一的数字。
    numbers = {int(item) for item in re.findall(r"(?<!\d)\d{9}(?!\d)", text or json.dumps(payload))}
    numbers = {item for item in numbers if CUSTOM_ICON <= item < 2 * CUSTOM_ICON}
    if len(numbers) == 1:
        return numbers.pop()
    for saved in (False, True):
        if saved:
            editor.client.save()
        deadline = time.monotonic() + (0 if editor.icons_need_save and not saved else ICON_WAIT)
        while True:
            icon = find_new_icon(before, registered_icons(project), path)
            if icon:
                editor.icons_need_save = saved
                return icon
            if time.monotonic() >= deadline:
                break
            time.sleep(0.3)
    raise ToolError(f"编辑器没有报错，但工程里也没出现新图标。返回内容：{text.strip()[:200] or '空'}")


def find_new_icon(before, after, path):
    new = [icon for icon in after if icon not in before]
    exact = [icon for icon in new if path.stem == after[icon].get("name") or path.name == after[icon].get("res_name")]
    updated = [icon for icon, data in after.items() if icon in before and data != before[icon] and data.get("name") == path.stem]
    for group in (exact, new, updated):
        if len(group) == 1:
            return group[0]
    return None


def run_icons(project, editor, dry_run=False):
    project.guard()
    if not dry_run:
        project.need_scripts()
    plan = IconPlan(project)

    def summary():
        print(f"图标：共 {plan.total} 张，已有编号 {len(plan.kept)}，沿用工程里已登记的 {len(plan.reused)}，待导入 {len(plan.todo)}")

    summary()
    if dry_run:
        for name, path, _, reason in plan.todo:
            print(f"  将导入 {name}（{reason}）：{path}")
        return
    if plan.kept or plan.reused:
        write_ids(project, plan.ids, plan.sums)
    if not plan.todo:
        return
    client = editor.open()
    if plan.lost:
        # 上次导入后没来得及保存时，图标只在编辑器内存里，先落盘再判断是不是真丢了。
        client.save()
        plan = IconPlan(project)
        summary()
        for name in plan.lost:
            del plan.ids[name]
        write_ids(project, plan.ids, plan.sums)
    failed, streak, imported, stop = [], 0, [], None
    try:
        for index, (name, path, digest, reason) in enumerate(plan.todo, 1):
            try:
                icon = import_icon(editor, project, path)
            except ToolError as error:
                failed.append(name)
                streak += 1
                print(f"  [{index}/{len(plan.todo)}] {name} 失败：{error}")
                if streak == 2:
                    raise Failure("连续两张失败，先停下" + log_tail(client)) from error
                continue
            streak = 0
            plan.ids[name], plan.sums[name] = icon, digest
            write_ids(project, plan.ids, plan.sums)
            imported.append(name)
            print(f"  [{index}/{len(plan.todo)}] {name}（{reason}）→ {icon}")
    except (Failure, KeyboardInterrupt) as error:
        stop = error
    saved = "没有需要保存的改动"
    if imported and not isinstance(stop, ConnectionLost):
        try:
            client.save()
            saved = "编辑器已保存"
        except Failure as error:
            saved = f"编辑器没有保存成功（{error}），请手动保存"
            stop = stop or error
    elif imported:
        saved = "编辑器还没保存，恢复后请先手动保存"
    left = len(plan.todo) - len(imported)
    if stop or failed:
        raise Failure(f"图标没有导完：{str(stop) if stop and str(stop) else '部分图片失败' if failed else '手动中断'}\n"
                      f"  已导入 {len(imported)} 张并记下编号，还差 {left} 张；{saved}。\n"
                      f"  处理后重跑同一条命令，只会补剩下的。")
    table = registered_icons(project)
    absent = [name for name in imported if plan.ids[name] not in table]
    print(f"图标：导入完成，编号写在 {project.ids}")
    if absent:
        print(f"注意：{'、'.join(absent)} 已拿到编号，但 editor_table/editoricon 里还没有，请在编辑器的资源库里确认。")


# ---- 场景 -------------------------------------------------------------

PLANS = {"bayfront": 582950, "ridge": 582951}


def mountain_lua(pack):
    # validate_layout 已限制行字符、地标名和坐标。只输出白名单字段。
    layout = pack["layout"]
    count = layout.get("cache_count", len(layout.get("caches", [])))
    points = layout.get("caches", [])
    tiers = layout.get("cache_tiers", [2]*len(points))
    caches = ",".join(f"{{{x},{z},{tier}}}" for (x,z),tier in zip(points,tiers))
    rows = ",\n".join(f"'{row}'" for row in layout["rows"])
    sites = ",".join(f"{{'{key}',{x},{z}}}" for key,x,z in layout["sites"])
    gates = ",".join("{" + ",".join(map(str,line)) + "}" for line in layout["gates"])
    dynamic = ""
    if "exit_candidates" in layout:
        candidates = ",".join(f"{{'{kind}',{x},{y}}}" for kind,x,y in layout["exit_candidates"])
        alleys = ",".join(f"{{{x},{y},{a},{b},{{{','.join(map(str,cells))}}}}}" for x,y,a,b,cells in layout["alleys"])
        dynamic = (f"exit_candidates = {{{candidates}}}, alleys = {{{alleys}}}, "
                   f"alley_exit_chance = {pack['settings']['alley_exit_chance']}, ")
    return (f"return {{ map = 1, seed = {pack['seed']}, plan = 'mountain', {dynamic}"
            f"extraction_count = {int(layout['extraction_count'])}, rows = {{\n{rows}\n}}, "
            f"cache_count = {count}, sites = {{ {sites} }}, gates = {{ {gates} }}, caches = {{ {caches} }} }}\n")


def load_pack(path):
    path = Path(os.path.abspath(path))
    try:
        pack = json.loads(path.read_text(encoding="utf-8-sig"))
    except OSError as error:
        raise Failure(f"读不了场景包 {path}：{error.strerror}") from error
    except ValueError as error:
        raise Failure(f"场景包不是有效的 JSON：{path}：{error}") from error

    def fail(where, need):
        raise Failure(f"场景包 {path.name} 的 {where} 不对：{need}")

    def is_number(value):
        return isinstance(value, (int, float)) and not isinstance(value, bool) and math.isfinite(value)

    def whole(value, where, low=0):
        # 从 Lua 导出的整数常带 .0
        if not is_number(value) or value != int(value) or value < low:
            fail(where, f"要不小于 {low} 的整数")
        return int(value)

    def listed(key):
        if not isinstance(pack.get(key, []), list):
            fail(key, "要一个列表")
        return pack.get(key, [])

    def triple(value, where):
        if not isinstance(value, list) or len(value) != 3 or not all(map(is_number, value)):
            fail(where, "要三个数字")
        return value

    if not isinstance(pack, dict):
        fail("最外层", "要一个对象")
    plan = pack.get("plan")
    grid, layout = 65, None
    if plan == "mountain":
        from generate_map import Settings, validate_layout
        try:
            settings = Settings(**pack["settings"])
            grid, layout = settings.grid, pack["layout"]
            if (pack.get("grid") != grid or pack.get("map") != 1 or pack.get("tag") != "dz_city"
                    or pack.get("seed") != settings.seed or not listed("items")):
                fail("settings", "山地规格与场景不一致")
            validate_layout(layout, settings)
        except (KeyError, TypeError, ValueError, IndexError) as error:
            fail("layout", f"山地玩法数据无效 {error}")
    elif plan is not None and (not isinstance(plan, str) or plan not in PLANS
                             or pack.get("map") != 1 or pack.get("seed") != PLANS[plan]):
        fail("plan", "固定场景名、地图或种子不匹配")
    heights = listed("heights")
    if plan == "mountain":
        if len(heights)!=grid*grid or any(type(v)!=int or not 0<=v<=10000 for v in heights):
            fail("heights", "高度数量或取值超出范围")
    elif plan == "ridge":
        if len(heights) != 65*65 or any(type(v) is not int or abs(v) > 3000 for v in heights):
            fail("heights", "雾松岭要求 65×65 个高度值，单位厘米")
    elif heights:
        fail("heights", "仅雾松岭场景允许写入山地高度")
    tag = pack.get("tag")
    # 清理旧摆件全靠这个前缀，空的会误删。
    if not isinstance(tag, str) or not re.fullmatch(r"\w[\w-]*", tag):
        fail("tag", "要由字母、数字、下划线组成")
    items, ground = [], []
    for index, item in enumerate(listed("items"), 1):
        where = f"items 第 {index} 项"
        if not isinstance(item, dict):
            fail(where, "要一个对象")
        name = str(item.get("name") or index)
        scale = item.get("scale", 1)
        yaw = item.get("yaw_deg", 0)
        if not is_number(yaw):
            fail(f"{where} yaw_deg", "要数字")
        items.append({**item, "name": name if name.startswith(tag + "_") else f"{tag}_{name}",
                      "model_id": whole(item.get("model_id"), f"{where} model_id", 1),
                      "pos_m": triple(item.get("pos_m"), f"{where} pos_m"), "yaw_deg": yaw,
                      "scale": [scale] * 3 if is_number(scale) else triple(scale, f"{where} scale")})
    for index, cell in enumerate(listed("ground"), 1):
        where = f"ground 第 {index} 项"
        if not isinstance(cell, dict):
            fail(where, "要一个对象")
        ground.append({**cell, "x": whole(cell.get("x"), f"{where} x"), "z": whole(cell.get("z"), f"{where} z"),
                       "texture_type": whole(cell.get("texture_type"), f"{where} texture_type", 1),
                       "radius": whole(cell.get("radius", 1), f"{where} radius", 1)})
    if plan == "mountain" and (len(ground)!=grid*grid or any(
            (c["x"],c["z"],c["radius"]) != (*divmod(i, grid),1) for i,c in enumerate(ground))):
        fail("ground", "需要完整的逐点地表")
    textures = {whole(value, "textures", 1) for value in listed("textures")} | {cell["texture_type"] for cell in ground}
    if len(textures) > TEXTURE_LIMIT:
        fail("textures", f"用了 {len(textures)} 种纹理，编辑器最多 {TEXTURE_LIMIT} 种")
    return {"path": path, "tag": tag, "plan": plan, "grid": grid, "layout": layout,
            "settings": {"alley_exit_chance": settings.alley_exit_chance} if plan=="mountain" else {}, "map": whole(pack.get("map"), "map", 1), "seed": whole(pack.get("seed"), "seed"),
            "items": items, "ground": ground, "textures": sorted(textures), "heights": heights}


def batches(values, size):
    for start in range(0, len(values), size):
        yield values[start:start + size]


class SceneImport:
    def __init__(self, project, pack, editor):
        self.project, self.pack, self.editor = project, pack, editor
        self.prefix = pack["tag"] + "_"
        self.part = ""         # 当前步骤做到哪里
        self.saved = False
        self.others = Counter()
        self.old = []
        self.unbaked = False

    def scan(self):
        """返回 (本次标记的摆件, 其他摆件)。"""
        _, payload = self.editor.client.call("get_scene_decorations")
        found = dig(payload, "decorations")
        found = payload if found is None and isinstance(payload, list) else found
        if not isinstance(found, list):
            raise ToolError("get_scene_decorations 的返回里没有 decorations 列表")
        total = dig(payload, "scene_total")
        if isinstance(total, int) and total != len(found):
            raise ToolError(f"场上有 {total} 个摆件，只读回 {len(found)} 个，不敢据此清理")
        own = [item for item in found if str(item.get("name", "")).startswith(self.prefix)]
        return own, [item for item in found if not str(item.get("name", "")).startswith(self.prefix)]

    @staticmethod
    def tally(items):
        # 读回来的 model_id 是字符串
        return Counter((item.get("name"), str(item.get("model_id"))) for item in items)

    def check_bounds(self):
        width, height = dig(self.editor.info, "width"), dig(self.editor.info, "height")
        n = self.pack["grid"]
        if self.pack.get("plan") and (width, height) != (n, n):
            raise Failure(f"场景需要 {n}×{n} 格点，地图尺寸不匹配，未修改场景")
        if not isinstance(width, int) or not isinstance(height, int):
            print("注意：编辑器没给出地图尺寸，跳过越界检查。")
            return
        # 一格 2 米，原点在地图中心，宽高是格点数。
        bad = [item["name"] for item in self.pack["items"]
               if abs(item["pos_m"][0]) > width - 1 or abs(item["pos_m"][2]) > height - 1]
        bad += [f"地面 ({cell['x']}, {cell['z']})" for cell in self.pack["ground"] if cell["x"] >= width or cell["z"] >= height]
        if bad:
            raise Failure(f"有 {len(bad)} 处在地图外（地图 {width}×{height} 格点）：{'、'.join(bad[:5])}。没有做任何改动。")

    def send(self, tool, key, values, size, unit, checkpoint=0):
        for done, batch in enumerate(batches(values, size)):
            self.part = f"{done * size}/{len(values)} {unit}"
            _, payload = self.editor.client.call(tool, {key: batch})
            for field, value in payload.items() if isinstance(payload, dict) else ():
                if value and re.search("invalid|fail|error|warn|missing", field, re.I):
                    print(f"注意：{tool} 提示 {field}：{json.dumps(value, ensure_ascii=False)[:200]}")
            if checkpoint and done > 0 and (done + 1) % checkpoint == 0:
                self.editor.client.save()
        self.part = f"{len(values)}/{len(values)} {unit}"
        return f"{len(values)} {unit}"

    def elevation(self):
        # 绝对高度必须逐格无损写入（Y3 的 detail_height 不按 radius 铺平相邻格，跳格会产生尖刺）。
        n = self.pack["grid"]
        values = self.pack["heights"] or [0] * (n*n)
        cells = [dict(x=i//n, z=i%n, radius=1, detail_height=v) for i,v in enumerate(values)]
        self.send("terrain_hill_flat_block", "cells", cells, 400, "个格点", checkpoint=25 if len(cells) > 10000 else 0)
        for batch in batches(cells, 500):
            ask = [{"x": v["x"], "z": v["z"]} for v in batch]
            _, actual = self.editor.client.call("terrain_get_block", {"cells": ask})
            if not isinstance(actual, list) or len(actual) != len(batch) or any(
                not isinstance(a, dict) or any(a.get(k) != b[k] for k in ("x", "z", "detail_height"))
                for a,b in zip(actual, batch)
            ):
                raise ToolError("地形回读不一致，停止摆放")
        return f"{len(cells)} 个格点一致"

    def placement_items(self):
        items = self.pack["items"]
        if not self.pack.get("plan"):
            return items
        # 实测当前 Y3 的 add_decoration 将 yaw_deg 原样传给弧度旋转。
        # 场景源数据仍用度数，旧场景包继续沿用原先的接口行为。
        return [{**item, "yaw_deg": math.radians(item["yaw_deg"])} for item in items]

    def textures(self):
        wanted = self.pack["textures"]
        if not wanted:
            return "没有用到"
        _, payload = self.editor.client.call("ensure_terrain_textures", {"texture_ids": wanted})
        if dig(payload, "failed"):
            raise ToolError(f"纹理面板放不下：{dig(payload, 'failed')}。在编辑器里删掉不用的纹理再来")
        absent = {int(item) for item in re.findall(r"\d+", json.dumps(dig(payload, "not_downloaded") or []))} & set(wanted)
        if absent:
            print(f"注意：纹理 {sorted(absent)} 还没下载，地面可能显示不出来。在编辑器的纹理面板里点一下下载，再重跑。")
        return f"{len(wanted)} 种"

    def models(self):
        models = sorted({item["model_id"] for item in self.pack["items"]})
        for done, batch in enumerate(batches(models, MODEL_BATCH)):
            self.part = f"{done * MODEL_BATCH}/{len(models)} 种"
            # 编辑器给的参数表自相矛盾：属性叫 editor_model_id_list，必填却写 model_id_list。
            try:
                self.editor.client.call("download_editor_model_resource", {"editor_model_id_list": batch, "model_id_list": batch})
            except ToolError as first:
                try:
                    self.editor.client.call("download_editor_model_resource", {"editor_model_id_list": batch})
                except ToolError as second:
                    raise ToolError(f"{first}；换参数名再试：{second}") from second
        return f"{len(models)} 种"

    def clear(self):
        # 摆件和种子对不上时，游戏里会出现看不见的墙。先撤掉记录，全部成功后再写回。
        self.unbaked = self.project.baked.is_file()
        default = packager.SOURCES["configs"] / self.project.baked.name
        if default.is_file():
            write_file(self.project.baked, default.read_bytes())
        else:
            self.project.baked.unlink(missing_ok=True)
        self.send("delete_decorations", "ids", [int(item["id"]) for item in self.old], DELETE_BATCH, "个")
        own, others = self.scan()
        if own:
            raise ToolError(f"还有 {len(own)} 个旧摆件没删掉")
        self.same_others(others)
        return f"{len(self.old)} 个"

    def same_others(self, others):
        if self.tally(others) != self.others:
            raise ToolError(f"其他摆件从 {sum(self.others.values())} 个变成 {len(others)} 个，为免误存先停下")

    def verify(self):
        own, others = self.scan()
        want, got = self.tally(self.pack["items"]), self.tally(own)
        if want != got:
            lack = [f"{name}（模型 {model}）" for name, model in (want - got)]
            raise ToolError(f"应有 {sum(want.values())} 个摆件，读回 {len(own)} 个"
                            + (f"，对不上的有 {'、'.join(lack[:5])}" if lack else ""))
        self.same_others(others)
        return f"{len(own)} 个一致"

    def save(self):
        self.editor.client.save()
        self.saved = True
        return "完成"

    def bake(self):
        plan = f", plan = '{self.pack['plan']}'" if self.pack.get("plan") else ""
        if self.pack["plan"] == "mountain":
            write_file(self.project.baked, mountain_lua(self.pack))
            return f"山地，种子 {self.pack['seed']}"
        write_file(self.project.baked, f"return {{ map = {self.pack['map']}, seed = {self.pack['seed']}{plan} }}\n")
        return f"图 {self.pack['map']}，种子 {self.pack['seed']}"

    def report(self, title, error, done, left):
        lines = [f"场景没有导完，停在“{title}”：{str(error) or '手动中断'}",
                 f"  已完成：{'；'.join(done) or '无'}" + (f"；{title} {self.part}" if self.part else ""),
                 f"  没有做：{'、'.join(left) or '无'}"]
        lost = isinstance(error, (ConnectionLost, KeyboardInterrupt))
        if lost:
            lines.append(f"  “{title}”的最后一次调用是否生效无法确认。")
        else:
            try:
                lines.append(f"  编辑器里现在有 {len(self.scan()[0])} 个 {self.prefix} 摆件。")
            except Failure:
                lines.append("  读不到场上的摆件，当前数量无法确认。")
        if self.saved:
            lines.append("  编辑器里的场景已保存。")
        elif not (lost and title == "保存"):
            lines.append("  编辑器还没保存，磁盘上的工程仍是导入前的场景。")
        if self.unbaked:
            lines.append("  原来的 baked_city.lua 已撤掉，重跑成功后会写回。")
        lines.append(f"  处理后重跑同一条命令：会先清掉 {self.prefix} 开头的摆件再重摆，不会重复，也不动其他摆件。")
        if not lost and isinstance(error, ToolError):
            lines.append(log_tail(self.editor.client).strip())
        return "\n".join(line for line in lines if line)

    def run(self, dry_run=False):
        pack = self.pack
        print(f"场景：{pack['path'].name}，标记 {pack['tag']}，图 {pack['map']} 种子 {pack['seed']}，"
              f"摆件 {len(pack['items'])} 个，地面 {len(pack['ground'])} 笔，纹理 {len(pack['textures'])} 种")
        self.project.guard()
        if not dry_run:
            self.project.need_scripts()
            if pack.get("plan"):
                required = [f"configs/{pack['plan']}.lua", "scripts/core/city.lua"]
                if pack["plan"] == "mountain":
                    required = ["configs/ridge.lua", "scripts/core/city.lua", "scripts/main.lua",
                                "scripts/core/time_director.lua", "scripts/core/loot_system.lua",
                                "scripts/core/airdrop_and_crates.lua", "scripts/core/loot_roller.lua",
                                "configs/loot_and_contracts.lua"]
                if pack["plan"] == "ridge":
                    required.append("configs/ridge_data.lua")
                for rel in required:
                    installed = self.project.package / rel
                    if not installed.is_file() or installed.read_bytes() != (packager.MAP_ROOT / rel).read_bytes():
                        raise Failure(f"固定场景需要先更新脚本 {rel}，未修改场景")
        try:
            self.editor.open()
        except EditorOffline as error:
            if not dry_run:
                raise
            print(f"  场景包格式没问题。{error}\n  没法预览会清掉多少旧摆件。")
            return
        self.check_bounds()
        self.old, others = self.scan()
        self.others = self.tally(others)
        print(f"  场上有 {len(self.old)} 个 {self.prefix} 摆件要换掉，另外 {len(others)} 个不动")
        if others:
            groups = Counter(re.split(r"[_\d]", item.get("name") or "未命名")[0] or "未命名" for item in others)
            print("  不动的有：" + "、".join(f"{name} {count}" for name, count in groups.most_common(6)))
        if dry_run:
            return
        steps = [("准备纹理", self.textures), ("下载模型", self.models), ("清掉旧摆件", self.clear),
                 ("摆放新摆件", lambda: self.send("add_decoration", "items", self.placement_items(), ADD_BATCH, "个")),
                 ("刷地面", lambda: self.send("terrain_draw_texture_block", "cells", pack["ground"], GROUND_BATCH, "笔")),
                 ("回读核对", self.verify), ("保存", self.save), ("写 baked_city.lua", self.bake)]
        previous = self.project.baked.read_text(encoding="utf-8") if self.project.baked.is_file() else ""
        if pack.get("heights") or (pack.get("plan") == "bayfront" and any(t in previous for t in ("'ridge'", "'mountain'"))):
            steps.insert(3, ("地形高度", self.elevation))
        done = []
        for index, (title, step) in enumerate(steps):
            self.part = ""
            try:
                result = step()
            except (Failure, OSError, KeyboardInterrupt) as error:
                raise Failure(self.report(title, error, done, [name for name, _ in steps[index + 1:]])) from error
            done.append(f"{title} {result}")
            print(f"  {title}：{result}")
        print("场景：导入完成")


# ---- 子命令 -----------------------------------------------------------

def cmd_check(args, project):
    project.guard()
    changes = script_changes(project.package)
    print("脚本：" + ("还没安装" if not project.package.is_dir() else describe(changes) + "，需要更新" if any(changes) else "已装好，和仓库一致"))
    main, notes = plan_main(project)
    print("入口：" + ("main.lua 已接好" if main is None else "main.lua 需要修改"))
    for note in notes:
        print(f"  {note}")
    if not (project.script / "y3/init.lua").is_file():
        print("  script/y3 还没有 Y3 的 Lua 库")
    plan = IconPlan(project)
    print(f"图标：共 {plan.total} 张，已有编号 {len(plan.kept)}，工程里已登记可沿用 {len(plan.reused)}，待导入 {len(plan.todo)}")
    baked = project.baked.read_text(encoding="utf-8").strip() if project.baked.is_file() else "还没有导入"
    print(f"场景：{baked.splitlines()[0]}")
    import y3_assets as assets
    assets.ObjectPlan(project).summary()
    if project.configs.is_dir():
        assets.show(project, assets.Bindings(project))
    try:
        Editor(args.url, project).open()
        print("编辑器：已打开这张地图，可以导入")
    except Failure as error:
        print(f"编辑器：{error}")


def cmd_scripts(args, project):
    install_scripts(project, args.overwrite_ids, args.dry_run)


def cmd_icons(args, project):
    run_icons(project, Editor(args.url, project), args.dry_run)


def cmd_objects(args, project):
    import y3_assets as assets
    assets.run_objects(project, Editor(args.url, project), args.dry_run, args.force)


def cmd_resources(args, project):
    import y3_assets as assets
    assets.run_resources(project, Editor(args.url, project), args.dry_run, args.rematch)


def cmd_use(args, project):
    import y3_assets as assets
    assets.run_use(project, args.changes)


def cmd_scene(args, project):
    SceneImport(project, load_pack(args.pack), Editor(args.url, project)).run(args.dry_run)


def cmd_all(args, project):
    pack = load_pack(args.scene) if args.scene else None    # 包有问题现在就说，别等到开了编辑器才发现
    import y3_assets as assets
    install_scripts(project, args.overwrite_ids, args.dry_run)
    editor = Editor(args.url, project)
    assets.run_objects(project, editor, args.dry_run)
    try:
        try:
            run_icons(project, editor, args.dry_run)
            assets.run_resources(project, editor, args.dry_run)
        except EditorOffline:
            raise
        except Failure as error:
            raise Failure(f"{error}\n  场景还没有开始导入。" if pack else str(error)) from error
        if pack:
            SceneImport(project, pack, editor).run(args.dry_run)
    except EditorOffline as error:
        command = f'python "{Path(__file__).resolve()}" all "{project.map_dir}"'
        if pack:
            command += f' --scene "{pack["path"]}"'
        if args.url != URL:
            command += f' --url "{args.url}"'
        print(f"\n{error}\n离线部分已完成。装好 Y3 编辑器并打开这张地图后，运行这一条补完剩下的：\n  {command}")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest="command", required=True, metavar="子命令")
    for name, run, text in (("check", cmd_check, "只查看状态，不写任何东西"),
                            ("scripts", cmd_scripts, "安装脚本并接好 main.lua，不需要编辑器"),
                            ("objects", cmd_objects, "写入单位和弹道物编，不需要编辑器；开着编辑器会顺便热更"),
                            ("icons", cmd_icons, "导入 assets/ui 的图标"),
                            ("resources", cmd_resources, "从官方资源库挑选并下载模型、特效、音效"),
                            ("use", cmd_use, "查看或切换每一类素材用哪一套"),
                            ("scene", cmd_scene, "导入场景包"),
                            ("all", cmd_all, "依次做 scripts、objects、icons、resources，给了 --scene 再做 scene")):
        sub = commands.add_parser(name, help=text, description=text)
        sub.set_defaults(run=run)
        sub.add_argument("project", help="Y3 工程根目录、maps/EntryMap 或 script 目录")
        if name == "scene":
            sub.add_argument("pack", help="场景包 json")
        if name == "use":
            sub.add_argument("changes", nargs="*", metavar="类别=来源", help="例如 models=cyber、sfx.fire_akm=generated、sfx=default")
        if name == "objects":
            sub.add_argument("--force", action="store_true", help="在编辑器里改过的数值也恢复成仓库的")
        if name == "resources":
            sub.add_argument("--rematch", action="store_true", help="重新挑选并重新下载，不沿用上次的结果")
        if name == "all":
            sub.add_argument("--scene", metavar="pack.json", help="顺便导入这个场景包")
        if name in ("scripts", "all"):
            sub.add_argument("--overwrite-ids", action="store_true", help="用仓库版本覆盖工程里的 editor_ids.lua")
        if name not in ("check", "use"):
            sub.add_argument("--dry-run", action="store_true", help="只说明会做什么，不写入")
        if name not in ("scripts", "use"):
            sub.add_argument("--url", default=URL, help=f"编辑器 MCP 地址，默认 {URL}")
    args = parser.parse_args(argv)
    for stream in (sys.stdout, sys.stderr):
        if hasattr(stream, "reconfigure"):
            stream.reconfigure(encoding="utf-8")
    try:
        project = locate(args.project)
        print(f"工程：{project.root}（地图 {project.map_dir.name}）")
        args.run(args, project)
    except (Failure, OSError, ValueError) as error:
        sys.stdout.flush()
        print(f"没有完成：{error}", file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        print("没有完成：手动中断", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    # y3_assets 要引用本模块，统一走同一份，免得异常类型对不上。
    import y3_import
    sys.exit(y3_import.main())
