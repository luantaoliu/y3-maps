"""用街道骨架画出征页的城区缩略图，输出 assets/ui/icons/city_<编号>.png（128×128，与图标同款边框）。

    python tools/build_city_thumbs.py            加了新城区或改过骨架后重跑

街道走向来自 configs/city_skeletons.lua（OpenStreetMap，ODbL），楼房高低和灯光由编号固定的随机数决定。
依赖：pillow、numpy。
"""
import random
import re
import sys
import zlib
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

sys.path.insert(0, str(Path(__file__).resolve().parent))
import build_icons  # noqa: E402

MAP_ROOT = Path(__file__).resolve().parents[1]
OUT = MAP_ROOT / "assets" / "ui" / "icons"
CELLS, PX = 34, 20          # 取骨架里小巷最密的 34×34 格，每格先画 20 像素再缩小
STREET = {"1": (178, 126, 66), "2": (176, 138, 88), "3": (204, 172, 116)}
ROOFS = [(74, 78, 86), (92, 82, 74), (66, 72, 70), (104, 90, 78), (84, 70, 66)]


def skeletons():
    text = (MAP_ROOT / "configs" / "city_skeletons.lua").read_text(encoding="utf-8")
    for match in re.finditer(r"id = '(\w+)', size = (\d+), rows = \{(.*?)\}", text, re.S):
        yield match[1], re.findall(r"'([.123]+)'", match[3])


def lots(rows, rng):
    """把街廓切成一栋栋楼：从左上角开始尽量取 2~4 格见方的空位。"""
    used = [[ch != "." for ch in row] for row in rows]
    for y in range(CELLS):
        for x in range(CELLS):
            if used[y][x]:
                continue
            want_w, want_h, w, h = rng.randint(2, 4), rng.randint(2, 4), 1, 1
            while w < want_w and x + w < CELLS and not used[y][x + w]:
                w += 1
            while h < want_h and y + h < CELLS and not any(used[y + h][x:x + w]):
                h += 1
            for a in range(h):
                for b in range(w):
                    used[y + a][x + b] = True
            yield x, y, w, h


def paint(name, rows):
    rng = random.Random(zlib.crc32(name.encode()))
    def lanes(spot):
        return sum(row[spot[1]:spot[1] + CELLS].count("1") for row in rows[spot[0]:spot[0] + CELLS])

    room = range(0, len(rows) - CELLS + 1, 5)
    top, left = max(((y, x) for y in room for x in room), key=lanes)
    rows = [row[left:left + CELLS] for row in rows[top:top + CELLS]]
    size = CELLS * PX
    ground = Image.new("RGB", (size, size), (34, 32, 32))
    pen = ImageDraw.Draw(ground)
    glow = Image.new("RGB", (size, size))
    light = ImageDraw.Draw(glow)
    for y, row in enumerate(rows):
        for x, ch in enumerate(row):
            if ch in STREET:
                pen.rectangle((x * PX, y * PX, x * PX + PX, y * PX + PX), fill=STREET[ch])
                light.rectangle((x * PX, y * PX, x * PX + PX, y * PX + PX), fill=tuple(c // 2 for c in STREET[ch]))
    # 斜俯视：楼顶往左上抬，露出下、右两面墙
    for x, y, w, h in sorted(lots(rows, rng), key=lambda r: (r[1] + r[3], r[0] + r[2])):
        rise = rng.randint(4, 8) + 7 * (rng.random() < 0.14)
        x0, y0, x1, y1 = x * PX + 2, y * PX + 2, (x + w) * PX - 2, (y + h) * PX - 2
        roof = rng.choice(ROOFS)
        wall = tuple(int(c * 0.42) for c in roof)
        pen.polygon([(x0, y1), (x1, y1), (x1 - rise // 3, y1 - rise), (x0 - rise // 3, y1 - rise)], fill=wall)
        pen.polygon([(x1, y1), (x1, y0), (x1 - rise // 3, y0 - rise), (x1 - rise // 3, y1 - rise)], fill=tuple(int(c * 0.6) for c in roof))
        box = (x0 - rise // 3, y0 - rise, x1 - rise // 3, y1 - rise)
        pen.rectangle(box, fill=roof, outline=tuple(min(255, int(c * 1.35)) for c in roof), width=2)
        for wx in range(x0 + 5, x1 - 6, 11):
            if rise > 7 and rng.random() < 0.3:
                pen.rectangle((wx, y1 - rise + 2, wx + 4, y1 - 2), fill=(255, 190, 92))
        if rng.random() < 0.1:
            cx, cy = (box[0] + box[2]) // 2, (box[1] + box[3]) // 2
            pen.rectangle((cx - 5, cy - 5, cx + 5, cy + 5), fill=(196, 62, 48))
    pixels = np.asarray(ground, np.float32) + np.asarray(glow.filter(ImageFilter.GaussianBlur(16)), np.float32) * 0.45
    yy, xx = np.mgrid[-1:1:size * 1j, -1:1:size * 1j]
    pixels *= np.clip(1.12 - 0.42 * (xx ** 2 + yy ** 2), 0.35, 1.1)[..., None]
    view = Image.fromarray(np.clip(pixels, 0, 255).astype(np.uint8)).resize((118, 118), Image.LANCZOS)

    base, alpha = build_icons.plate(zlib.crc32(name.encode()))
    out = base.copy()
    inner = np.asarray(Image.new("L", (118, 118), 255), np.float32)[..., None] / 255
    out[5:123, 5:123] = np.asarray(view, np.float32) * inner
    rim = np.clip(build_icons.edt(np.pad(np.ones((118, 118), bool), 5), 9)[..., None] / 6, 0.35, 1)
    out[5:123, 5:123] *= rim[5:123, 5:123]
    return build_icons.finish(out, alpha)


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    names = []
    for name, rows in skeletons():
        paint(name, rows).save(OUT / f"city_{name}.png", optimize=True)
        names.append(name)
    print(f"已画 {len(names)} 张城区缩略图：" + "、".join(names))
    return 0 if names else 1


if __name__ == "__main__":
    raise SystemExit(main())
