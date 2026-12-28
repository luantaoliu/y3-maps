"""
物编与素材：y3_import.py 的 objects、resources、use 三个子命令
=======================================================================
objects    把 assets/packs/objects.json 写成工程里的单位和弹道物编，不需要编辑器
resources  按 assets/packs/official.json 从官方资源库挑模型、特效、音效并下载，要开着编辑器
use        查看或切换每一类素材用哪一套

结果写在工程 script/deadzone/configs/ 里：
  asset_bindings.lua   每个来源的编号，游戏运行时读
  asset_bindings.json  同一份内容，加上每个物编上次写了什么，本工具自己读
  asset_choice.lua     选了哪一套，可以手改
  asset_match.md       官方素材挑了哪个、还有哪些候选
重装脚本时这几个文件都会保留。
"""
import ast
import copy
import json
import re
import shutil
import tempfile
from pathlib import Path

# y3_import 载入完成后才会用到本模块，不存在循环引用。
import y3_import as core

PACKS = core.packager.MAP_ROOT / "assets/packs"
AUDIO = core.packager.MAP_ROOT / "assets/audio"
FOLDERS = {"units": "editorunit", "projectiles": "projectileall"}
KINDS = {"model": "模型", "effect": "特效", "sound": "音效"}
MARK = "dz_"             # 物编的编辑器后缀和音频文件名都带这个前缀，用来认出是不是本图的
DOWNLOAD_BATCH = 20
GIVE_UP = 3              # 连续几个下载失败就停，多半是编辑器没登录或断网


# ---- 工程里的记录 -----------------------------------------------------

class Bindings:
    def __init__(self, project):
        self.project = project
        data = core.read_json(project.bindings)
        data = data if isinstance(data, dict) else {}
        self.table = data.get("bindings", {})         # 类别 -> 来源 -> 键 -> 编号
        self.objects = data.get("objects", {})        # 类别.键 -> {id, wrote, texts}
        self.downloaded = data.get("downloaded", {})  # 种类 -> [编号]

    def pack(self, category, source):
        return self.table.setdefault(category, {}).setdefault(source, {})

    def save(self):
        lines = ["-- 由 tools/y3_import.py 写入：每一类素材各来源的编号。想自己指定编号请填 editor_ids.lua。", "return {"]
        for category in sorted(self.table):
            lines.append(f"    {category} = {{")
            for source in sorted(self.table[category]):
                lines.append(f"        {source} = {{")
                lines += [f"            {key} = {number}," for key, number in sorted(self.table[category][source].items())]
                lines.append("        },")
            lines.append("    },")
        # json 是准的，先写它；断在中间时重跑会按它补出 lua。
        data = {"bindings": self.table, "objects": self.objects, "downloaded": self.downloaded}
        core.write_file(self.project.bindings, json.dumps(data, ensure_ascii=False, indent=1, sort_keys=True) + "\n")
        core.write_file(self.project.bindings.with_suffix(".lua"), "\n".join(lines + ["}"]) + "\n")


def categories():
    """asset_sources.lua 一行一类，直接按行读，省得带一个 Lua 解释器。"""
    text = (core.packager.SOURCES["configs"] / "asset_sources.lua").read_text(encoding="utf-8")
    found = re.findall(r"^\s+(\w+)\s*=\s*\{ label = '(.+?)', default = '(.+?)', sources = '(.+?)' \}", text, re.M)
    if not found:
        raise core.Failure("读不懂 configs/asset_sources.lua，请保持一行一类的写法。")
    return {name: {"label": label, "default": default.split(), "sources": sources.split()} for name, label, default, sources in found}


def id_table(path, category):
    """editor_ids.lua 里某一类的 {键: 编号}。"""
    code = core.without_comments(path.read_text(encoding="utf-8-sig"))
    block = re.search(rf"EditorIDs\.{category}\s*=\s*\{{(.*?)\n\}}", code, re.S)
    return {key: int(value) for key, value in re.findall(r"(\w+)\s*=\s*(\d+)", block[1])} if block else {}


def keys_of(category):
    return id_table(core.packager.SOURCES["configs"] / "editor_ids.lua", category)


def read_choice(project):
    if not project.choice.is_file():
        return {}
    code = core.without_comments(project.choice.read_text(encoding="utf-8-sig"))
    pairs = re.findall(r"""(?:\[\s*['"]([\w.]+)['"]\s*\]|(\w+))\s*=\s*(?:'(\w+)'|"(\w+)"|(\d+))""", code)
    return {quoted or plain: int(number) if number else one or two for quoted, plain, one, two, number in pairs}


def write_choice(project, choice):
    lines = ["-- 选了哪一套素材。可以手改，也可以用 tools/y3_import.py use 改；没写的按 asset_sources.lua 的默认顺序。", "return {"]
    lines += [f"    ['{slot}'] = {value if isinstance(value, int) else repr(value)}," for slot, value in sorted(choice.items())]
    core.write_file(project.choice, "\n".join(lines + ["}"]) + "\n")


# ---- 物编 -------------------------------------------------------------

def text_id(text):
    """32 位有符号的 murmur3，和官方物编脚本同一个算法。

    编辑器给每个名称、描述各发一个编号，从不共用。所以这里传的是字段的身份（哪个物编的哪一栏），
    不是文字内容，免得在编辑器里改一个物编的描述，把别的也带着改了。
    """
    def mix(value):
        value = value * 0xCC9E2D51 & 0xFFFFFFFF
        value = (value << 15 | value >> 17) & 0xFFFFFFFF
        return value * 0x1B873593 & 0xFFFFFFFF

    data, result = text.encode("utf-8"), 0
    whole = len(data) // 4 * 4
    for start in range(0, whole, 4):
        result ^= mix(int.from_bytes(data[start:start + 4], "little"))
        result = (result << 13 | result >> 19) & 0xFFFFFFFF
        result = (result * 5 + 0xE6546B64) & 0xFFFFFFFF
    if data[whole:]:
        result ^= mix(int.from_bytes(data[whole:], "little"))
    result ^= len(data)
    for shift, factor in ((16, 0x85EBCA6B), (13, 0xC2B2AE35), (16, 1)):
        result = (result ^ result >> shift) * factor & 0xFFFFFFFF
    return result - (1 << 32) if result >> 31 else result


def same(disk, ours):
    """编辑器存盘时会把元组和列表、整数和小数互换，还会补上新字段，这些都不算改动。"""
    if isinstance(disk, dict) and disk.get("__tuple__"):
        disk = disk.get("items")
    if isinstance(ours, dict) and ours.get("__tuple__"):
        ours = ours.get("items")
    if isinstance(ours, dict):
        return isinstance(disk, dict) and all(key in disk and same(disk[key], value) for key, value in ours.items())
    if isinstance(ours, list):
        return isinstance(disk, list) and len(disk) == len(ours) and all(map(same, disk, ours))
    if isinstance(ours, (int, float)) and isinstance(disk, (int, float)):
        return abs(disk - ours) < 1e-4
    return disk == ours


def field(data, path, *value):
    """按 a.b.c 读一个字段；给了 value 就写进去。"""
    *parents, last = path.split(".")
    for name in parents:
        data = data.setdefault(name, {}) if value else data.get(name, {}) if isinstance(data, dict) else {}
    if value:
        data[last] = value[0]
        return None
    return data.get(last) if isinstance(data, dict) else None


class ObjectPlan:
    """对照工程现状，算出要写哪些文件。只算不写。"""

    def __init__(self, project, force=False):
        self.project = project
        self.pack = core.read_json(PACKS / "objects.json")
        if not isinstance(self.pack, dict):
            raise core.Failure(f"读不了物编包：{PACKS / 'objects.json'}")
        self.bindings = Bindings(project)
        self.tables = project.map_dir / "editor_table"
        self.files, self.created, self.updated, self.moved, self.kept = {}, [], [], [], []
        self.ready = 0
        self.taken = self.used_ids()
        lang = project.map_dir / "zhlanguage.json"
        shared = project.root / "language/zhlanguage.json"
        self.lang_path = lang if lang.is_file() or not shared.is_file() else shared
        self.lang = core.read_json(self.lang_path)
        if self.lang is None and self.lang_path.is_file():
            raise core.Failure(f"文字表读不出来，先不动它：{self.lang_path}")
        self.lang = self.lang or {}
        self.texts = {}
        for category in FOLDERS:
            for key, item in self.pack[category].items():
                self.plan(category, key, item, force)

    def used_ids(self):
        """各类物编和自建资源共用一个号段，哪张表用过都算占用。"""
        found = {int(path.stem) for base in (self.tables, self.project.root / "editor_table")
                 for path in base.glob("*/*.json") if path.stem.isdigit()}
        for path in (self.project.root / "custom").glob("custom_editor_*.py"):
            found |= {int(number) for number in re.findall(r"\b13[4-9]\d{6}\b", path.read_text(encoding="utf-8", errors="ignore"))}
        return found

    def find(self, category, key, item, record):
        """返回 (编号, 工程里已有的内容或 None)。认不出是自己的就换号，绝不覆盖。"""
        folder = self.tables / FOLDERS[category]
        for number in dict.fromkeys(filter(None, (record.get("id"), item["id"]))):
            disk = core.read_json(folder / f"{number}.json")
            if isinstance(disk, dict) and (number == record.get("id") or disk.get("suffix") == MARK + key):
                return number, disk
        number = record.get("id") or item["id"]
        if number in self.taken:
            number = max(entry["id"] for table in FOLDERS for entry in self.pack[table].values()) + 1000
            while number in self.taken:
                number += 1
            self.moved.append(f"{key} 用 {number}")
        self.taken.add(number)
        return number, None

    def text(self, slot, part, value, last, force):
        """返回 (文字编号, 登记的内容)。编辑器里改过的文字保留。"""
        number = text_id(f"{MARK}{slot}.{part}")
        now = self.lang.get(str(number))
        if now != value:
            if now is not None and now != last and not force:
                self.kept.append(f"{slot} 的 {part}")
                return number, last
            self.texts[str(number)] = value
        return number, value

    def plan(self, category, key, item, force):
        slot = f"{category}.{key}"
        record = self.bindings.objects.get(slot, {})
        number, disk = self.find(category, key, item, record)
        texts, before = {}, len(self.texts)
        want = {**item["set"], "suffix": MARK + key}
        for part, value in (("name", item["name"]), ("description", item["desc"])):
            want[part], texts[part] = self.text(slot, part, value, record.get("texts", {}).get(part), force)
        wrote = dict(want)
        if disk is None:
            data = {**copy.deepcopy(self.pack["templates"][item["template"]]), "key": number, "uid": str(number), "_ref_": number}
            for path, value in want.items():
                field(data, path, value)
            self.created.append(item["name"])
        else:
            data, changed, last = copy.deepcopy(disk), len(self.texts) > before, record.get("wrote", {})
            for path, value in want.items():
                now = field(disk, path)
                if same(now, value):
                    continue
                # 和上次写的不一样，说明有人在编辑器里调过，以编辑器为准。
                if not force and not (path in last and same(now, last[path])):
                    self.kept.append(f"{item['name']} 的 {path}")
                    wrote[path] = last.get(path, value)
                    continue
                field(data, path, value)
                changed = True
            if changed:
                self.updated.append(item["name"])
            else:
                data = None
                self.ready += 1
        if data is not None:
            self.files[self.tables / FOLDERS[category] / f"{number}.json"] = data
        self.bindings.objects[slot] = {"id": number, "wrote": wrote, "texts": texts}
        self.bindings.pack(category, "generated")[key] = number

    def summary(self):
        parts = [f"新建 {len(self.created)}", f"更新 {len(self.updated)}", f"已是最新 {self.ready}"]
        print(f"物编：共 {sum(len(self.pack[name]) for name in FOLDERS)} 个，{'，'.join(parts)}")
        if self.moved:
            print(f"  原定编号已被别的物编占用，换号：{'、'.join(self.moved)}")
        if self.kept:
            print(f"  有 {len(self.kept)} 处在编辑器里改过，保留改过的值：{'、'.join(self.kept[:4])}{' 等' if len(self.kept) > 4 else ''}"
                  "\n  想全部恢复成仓库的数值，加 --force 重跑。")

    def write(self):
        """返回备份目录或 None。"""
        backup = None
        lang = {self.lang_path: {**self.lang, **self.texts}} if self.texts else {}
        for path in [*lang, *self.files]:
            if core.is_link(path) or core.is_link(path.parent):
                raise core.Failure(f"拒绝写入软链接或目录联接：{path}")
            if path.is_file():
                backup = backup or Path(tempfile.mkdtemp(dir=self.project.map_dir, prefix="deadzone-backup-"))
                saved = backup / path.parent.name / path.name
                saved.parent.mkdir(exist_ok=True)
                shutil.copy2(path, saved)
        # 先写文字再写物编，断在中间也不会出现没有名字的物编。
        for path, data in {**lang, **self.files}.items():
            path.parent.mkdir(parents=True, exist_ok=True)
            escaped = path.is_file() and b"\\u" in path.read_bytes()    # 跟随原文件的写法，免得整份变动
            core.write_file(path, json.dumps(data, ensure_ascii=escaped, indent=4))
        return backup


def run_objects(project, editor, dry_run=False, force=False):
    project.guard()
    if not dry_run:
        project.need_scripts()
    try:
        client = editor.open()    # 开着别的地图时在这里就停下
    except core.EditorOffline:
        client = None
    plan = ObjectPlan(project, force)
    if client and plan.files and not dry_run:
        # 编辑器里没存的改动先落盘，否则热更时会被磁盘上的旧内容盖掉。
        client.save()
        plan = ObjectPlan(project, force)
    plan.summary()
    if dry_run:
        for path in plan.files:
            print(f"  将写入 {path}")
        return
    if plan.files:
        backup = plan.write()
        if backup:
            print(f"  改动前的文件备份在 {backup}")
    plan.bindings.save()
    if plan.files and client:
        try:
            client.call("hotfix_object_editor")
            client.save()
            text, _ = client.call("get_object_editor_list", {"object_types": ["editor_unit", "projectile_all"]})
        except core.ToolError as error:
            raise core.Failure(f"物编文件已写好，但编辑器没有热更成功：{error}\n  不要在编辑器里保存，直接关掉重新打开这张地图即可。") from error
        absent = [slot for slot, record in plan.bindings.objects.items() if str(record["id"]) not in text]
        print("  编辑器已热更并保存" + (f"，但列表里没看到：{'、'.join(absent[:5])}" if absent else "，新物编都在列表里"))
    elif plan.files:
        print("  编辑器没开，下次打开这张地图时会读到。")
    own = [key for key, value in id_table(project.configs / "editor_ids.lua", "units").items() if value]
    if own and read_choice(project).get("units") != "generated":
        print(f"  editor_ids.lua 里自己填了 {len(own)} 个单位，它们仍然优先。想全部换成这次生成的：use <工程> units=generated")


# ---- 官方素材 ---------------------------------------------------------

class Resource:
    def __init__(self, row):
        self.id = int(row["ID"])
        self.name = str(row.get("名称") or "")
        tags = row.get("标签") or []
        self.tags = " ".join(map(str, tags)) if isinstance(tags, list) else str(tags)
        self.words = f"{self.name} {self.tags} {row.get('类型') or ''}".lower()
        length = next((value for key, value in row.items() if "时长" in key), None)
        self.seconds = float(length) / 1000 if isinstance(length, (int, float)) and length else None

    def fits(self, term):
        if term[0] in "<>" and term[1:].replace(".", "").isdigit():
            if self.seconds is None:
                return term[0] == "<"
            return self.seconds <= float(term[1:]) if term[0] == "<" else self.seconds >= float(term[1:])
        return term[1:].lower() not in self.words if term[0] == "-" else term.lower() in self.words


def catalogue(client, kind):
    text, payload = client.call(f"get_official_editor_{kind}")

    def rows(value):
        if isinstance(value, dict):
            if str(value.get("ID", "")).isdigit():
                yield value
            else:
                for item in value.values():
                    yield from rows(item)
        elif isinstance(value, list):
            for item in value:
                yield from rows(item)

    found = {item.id: item for item in map(Resource, rows(payload))}
    if not found:
        raise core.ToolError(f"get_official_editor_{kind} 没有返回资源列表：{text.strip()[:200] or '空'}")
    return found


def candidates(rule, table):
    """按规则从好到差列出 (编号, 第几条规则)。"""
    for rank, option in enumerate(rule.split("|")):
        option = option.strip()
        if option.isdigit():
            if int(option) in table:
                yield int(option), rank
            continue
        hits = [item for item in table.values() if all(map(item.fits, option.split()))]
        for item in sorted(hits, key=lambda item: (len(item.name), item.id)):
            yield item.id, rank


def match(rules, table, before):
    """返回 {键: 编号}。上次挑好的只要还在就不动，相近的键尽量挑不同的素材。"""
    picked = {key: before[key] for key in rules if before.get(key) in table}
    for key, rule in rules.items():
        if key not in picked:
            found = list(candidates(rule, table))
            best = [number for number, rank in found if rank == found[0][1]]
            if best:
                picked[key] = next((number for number in best if number not in picked.values()), best[0])
    return picked


def fetch(client, kind, numbers):
    """分批下载，返回下载失败的编号。"""
    def call(batch):
        # 参数表自相矛盾：属性叫 editor_model_id_list，必填却写 model_id_list。
        try:
            client.call(f"download_editor_{kind}_resource", {f"editor_{kind}_id_list": batch, f"{kind}_id_list": batch})
        except core.ToolError:
            client.call(f"download_editor_{kind}_resource", {f"editor_{kind}_id_list": batch})

    failed, streak = [], 0
    for batch in core.batches(sorted(numbers), DOWNLOAD_BATCH):
        try:
            call(batch)
            continue
        except core.ToolError:
            pass
        for number in batch:    # 整批失败时逐个试，别让一个下架的素材拖累其他的
            try:
                call([number])
                streak = 0
            except core.ToolError as error:
                failed.append(number)
                streak += 1
                if streak == GIVE_UP:
                    raise core.Failure(f"连续 {GIVE_UP} 个{KINDS[kind]}下载失败，先停下：{error}") from error
    return failed


def scenery_models():
    text = core.without_comments((core.packager.SOURCES["configs"] / "scene_models.lua").read_text(encoding="utf-8"))
    return {int(number) for number in re.findall(r"=\s*(\d{6})\b", text)}


def object_effects(value):
    """物编里引用的官方特效。"""
    if isinstance(value, dict):
        for key, item in value.items():
            if key.endswith("effect") and isinstance(item, int) and item:
                yield item
            else:
                yield from object_effects(item)
    elif isinstance(value, list):
        if len(value) == 6 and isinstance(value[0], int):    # 弹道特效：[编号, 偏移, 旋转, 缩放, 透明度, 模型]
            yield value[0]
        for item in value:
            yield from object_effects(item)


def report(project, tables, rules, picked):
    lines = ["# 官方素材匹配结果", "", "由 `y3_import.py resources` 生成。不满意的单独换：`python tools/y3_import.py use <工程> sfx.键=编号`。", ""]
    for category, kind in (("sfx", "sound"), ("vfx", "effect")):
        lines += [f"## {KINDS[kind]}", "", "| 键 | 选用 | 名称 | 时长 | 其他候选 |", "|---|---|---|---|---|"]
        for key, rule in rules[category].items():
            number, table = picked[category].get(key), tables[kind]
            others = [item for item in dict.fromkeys(item for item, _ in candidates(rule, table)) if item != number][:4]
            shown = table[number] if number else None
            seconds = f"{shown.seconds:.1f} 秒" if shown and shown.seconds else ""
            lines.append(f"| `{key}` | {number or '没找到'} | {shown.name if shown else ''} | {seconds} | "
                         + "、".join(f"{item} {table[item].name}" for item in others) + " |")
        lines.append("")
    core.write_file(project.match, "\n".join(lines))


def run_resources(project, editor, dry_run=False, rematch=False):
    project.guard()
    if not dry_run:
        project.need_scripts()
    rules = core.read_json(PACKS / "official.json")
    pack = core.read_json(PACKS / "objects.json")
    if not isinstance(rules, dict) or not isinstance(pack, dict):
        raise core.Failure(f"读不了素材包：{PACKS}")
    client = editor.open()
    tables = {kind: catalogue(client, kind) for kind in KINDS}
    bindings = Bindings(project)
    picked = {category: match(rules[category], tables[kind], {} if rematch else bindings.table.get(category, {}).get("official", {}))
              for category, kind in (("sfx", "sound"), ("vfx", "effect"))}
    for category in picked:
        lack = [key for key in rules[category] if key not in picked[category]]
        print(f"官方{core.dig(categories(), category)['label']}：{len(rules[category])} 个键，找到 {len(picked[category])} 个"
              + (f"，没有合适的 {len(lack)} 个（{'、'.join(lack[:5])}{' 等' if len(lack) > 5 else ''}）" if lack else ""))
    models = {number for items in rules["models"].values() for number in items.values()} | scenery_models()
    models |= {item["set"]["model"] for item in pack["units"].values() if "model" in item["set"]}
    need = {"model": models, "sound": set(picked["sfx"].values()),
            "effect": set(picked["vfx"].values()) | set(object_effects([pack["units"], pack["projectiles"], pack["templates"]]))}
    for kind, numbers in need.items():
        gone = sorted(numbers - tables[kind].keys())
        if gone:
            print(f"注意：官方资源库里已没有这些{KINDS[kind]}：{gone}")
        need[kind] = numbers & tables[kind].keys()
    todo = {kind: need[kind] - (set() if rematch else set(bindings.downloaded.get(kind, []))) for kind in need}
    print("要下载：" + "，".join(f"{KINDS[kind]} {len(todo[kind])} 个" for kind in todo))
    if dry_run:
        return
    try:
        for kind in todo:
            failed = fetch(client, kind, todo[kind])
            if failed:
                print(f"注意：{KINDS[kind]} {failed} 下载失败，这些键会改用其他来源")
            bindings.downloaded[kind] = sorted(set(bindings.downloaded.get(kind, [])) | (todo[kind] - set(failed)))
        client.save()
    finally:
        # 只登记真正下载好的，免得游戏里出现看不见的角色。
        def ready(items, kind):
            return {key: number for key, number in items.items() if number in bindings.downloaded.get(kind, [])}

        bindings.table["models"] = {name: ready(items, "model") for name, items in rules["models"].items()}
        bindings.pack("vfx", "official")
        bindings.table["vfx"]["official"] = ready(picked["vfx"], "effect")
        bindings.pack("sfx", "official")
        bindings.table["sfx"]["official"] = ready(picked["sfx"], "sound")
        bind_sounds(project, bindings)
        bindings.save()
        report(project, tables, rules, picked)
    print(f"官方素材：已就绪，挑选结果见 {project.match}")
    show(project, bindings)


# ---- 生成的音效 -------------------------------------------------------

def registered_sounds(project):
    """工程里登记过的自建音频 {文件名: 编号}。新旧编辑器存放位置不同，都看一遍。"""
    entries = [core.read_json(path) for base in (project.root, project.map_dir) for path in (base / "editor_table/editorsound").glob("*.json")]
    legacy = project.root / "custom/custom_editor_sound.py"
    if legacy.is_file():
        text = legacy.read_text(encoding="utf-8", errors="ignore")
        try:
            data = ast.literal_eval(text[text.index("data"):].split("=", 1)[1].strip())
            entries += data.values() if isinstance(data, dict) else []
        except (ValueError, SyntaxError, IndexError):
            print(f"注意：读不懂 {legacy}，跳过")
    found = {}
    for entry in entries:
        number = str(entry.get("key") or entry.get("uid") or "") if isinstance(entry, dict) else ""
        if number.isdigit():
            for name in (entry.get("name"), entry.get("res_name")):
                if isinstance(name, str) and name:
                    found.setdefault(re.sub(r"\.(wav|mp3|ogg)$", "", name, flags=re.I), int(number))
    return found


def bind_sounds(project, bindings):
    """按文件名认领导入过的音频，返回仓库里一共有多少个。"""
    known, files = registered_sounds(project), [path.stem for path in sorted(AUDIO.glob(f"{MARK}*.wav"))]
    bindings.pack("sfx", "generated")
    bindings.table["sfx"]["generated"] = {name[len(MARK):]: known[name] for name in files if name in known}
    return len(files)


# ---- 切换 -------------------------------------------------------------

def show(project, bindings):
    choice, own = read_choice(project), project.configs / "editor_ids.lua"
    print("素材：")
    for category, cfg in categories().items():
        total, parts = len(keys_of(category)), []
        for source in cfg["sources"]:
            count = ""
            if source not in ("on", "off"):
                pack = id_table(own, category) if source == "mine" else bindings.table.get(category, {}).get(source, {})
                count = f" {sum(value > 0 for value in pack.values())}/{total}"
            parts.append(("▶" if choice.get(category) == source else "") + source + count)
        print(f"  {cfg['label']} {category}：{'，'.join(parts)}" + ("" if category in choice else f"（默认顺序 {' '.join(cfg['default'])}）"))
    single = [f"{slot}={value}" for slot, value in sorted(choice.items()) if "." in slot]
    if single:
        print("  单独指定：" + "，".join(single))


def apply(project, changes):
    cfgs, choice = categories(), read_choice(project)
    for change in changes:
        slot, _, value = change.partition("=")
        category, _, key = slot.partition(".")
        cfg = cfgs.get(category)
        if not cfg or not value:
            raise core.Failure(f"看不懂 {change}。写法是 类别=来源 或 类别.键=来源，类别有 {' '.join(cfgs)}")
        if key and key not in keys_of(category):
            raise core.Failure(f"{category} 里没有 {key} 这个键")
        if value == "default":
            choice.pop(slot, None)
        elif key and value.isdigit():
            choice[slot] = int(value)
        elif value in cfg["sources"]:
            choice[slot] = value
        else:
            raise core.Failure(f"{cfg['label']}可以选 {' '.join(cfg['sources'])} default" + ("，或者直接写编号" if key else ""))
    return choice


def run_use(project, changes):
    project.guard()
    project.need_scripts()
    choice = apply(project, changes)
    bindings = Bindings(project)
    total = bind_sounds(project, bindings)
    if changes:
        write_choice(project, choice)
    bindings.save()
    show(project, bindings)
    empty = [slot for slot, value in choice.items() if "." not in slot and value not in ("on", "off", "mine")
             and not bindings.table.get(slot, {}).get(value)]
    for slot in empty:
        if (slot, choice[slot]) == ("sfx", "generated"):
            print(f"注意：生成的音效还没导入。打开编辑器的 资源管理器 → 声音，把 {AUDIO} 里的 {total} 个 WAV 一次拖进去，保存后再运行一次 use。")
        else:
            step = "objects" if choice[slot] == "generated" else "resources"
            print(f"注意：{slot} 的 {choice[slot]} 还没有内容，先运行 {step}。在那之前按默认顺序找。")
    if changes:
        print("已保存，下次进游戏生效。游戏里可以用 -assets 指令现场对比。")
