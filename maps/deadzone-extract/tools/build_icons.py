#!/usr/bin/env python3
"""
用代码绘制全套游戏图标，输出到 assets/ui/icons/<类别>_<编号>.png（128×128 RGBA）
=======================================================================
图标编号直接读 configs/ 里的 Lua 配置，新增条目后重跑即可；没有画法的编号会报错退出。
每个图标由若干零件叠成：矢量轮廓 → 距离场倒角 → 法线打光 → 乘上 dz_steel / dz_gold 的磨损纹理。

  uv run --with lupa --with pillow --with numpy python tools/build_icons.py [--only 关键字] [--sheet 路径]

同样的配置和底图总会得到同样的图片；只用到 Pillow 与 numpy，不联网。
"""
import argparse
import math
import sys
import time
import zlib
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter, ImageFont

MAP_ROOT = Path(__file__).resolve().parents[1]
REPO_ROOT = MAP_ROOT.parents[1]
UI_DIR = MAP_ROOT / "assets" / "ui"
OUT_DIR = UI_DIR / "icons"
SHEET = MAP_ROOT / "docs" / "previews" / "icons.png"
FONT = "C:/Windows/Fonts/msyh.ttc"

SIZE = 128
SS = 4                 # 超采样倍数
BIG = SIZE * SS


# ============================================================================
# 1. 矢量轮廓：一切图形都化成多边形，按顺序填充或挖空
# ============================================================================
class Shape:
    """ops 为 [(1 填充 / 0 挖空, N×2 顶点)]，加号是并集，减号是挖空（被减者的挖空会被忽略）。"""
    __slots__ = ("ops",)

    def __init__(self, ops):
        self.ops = ops

    def __add__(self, other):
        return Shape(self.ops + other.ops)

    def __sub__(self, other):
        return Shape(self.ops + [(0, p) for f, p in other.ops if f])

    def affine(self, m):
        a = np.asarray(m, dtype=float)
        return Shape([(f, p @ a[:, :2].T + a[:, 2]) for f, p in self.ops])

    def mv(self, dx, dy):
        return self.affine([[1, 0, dx], [0, 1, dy]])

    def sc(self, sx, sy=None, cx=0.0, cy=0.0):
        sy = sx if sy is None else sy
        return self.affine([[sx, 0, cx - sx * cx], [0, sy, cy - sy * cy]])

    def rot(self, deg, cx=0.0, cy=0.0):
        c, s = math.cos(math.radians(deg)), math.sin(math.radians(deg))
        return self.affine([[c, -s, cx - c * cx + s * cy], [s, c, cy - s * cx - c * cy]])

    def flip(self, cx=64.0):
        return self.sc(-1, 1, cx, 0)

    def bounds(self):
        pts = np.vstack([p for f, p in self.ops if f])
        return pts.min(0), pts.max(0)


def P(*pts):
    return Shape([(1, np.asarray(pts, dtype=float))])


def RP(pts, r):
    """圆角多边形；r 可以是统一半径，也可以逐点给出。"""
    pts = np.asarray(pts, dtype=float)
    n = len(pts)
    radii = [r] * n if np.isscalar(r) else list(r)
    out = []
    for i in range(n):
        p, a, b = pts[i], pts[i - 1], pts[(i + 1) % n]
        la, lb = np.hypot(*(a - p)), np.hypot(*(b - p))
        k = min(radii[i], la * 0.49, lb * 0.49)
        if k <= 0.01:
            out.append(p)
            continue
        s, e = p + (a - p) / la * k, p + (b - p) / lb * k
        for t in np.linspace(0, 1, 7):
            out.append((1 - t) ** 2 * s + 2 * t * (1 - t) * p + t * t * e)
    return Shape([(1, np.array(out))])


def R(x, y, w, h, r=0.0):
    pts = [(x, y), (x + w, y), (x + w, y + h), (x, y + h)]
    return RP(pts, r) if r else P(*pts)


def E(cx, cy, rx, ry=None, a0=0, a1=360):
    ry = rx if ry is None else ry
    t = np.radians(np.linspace(a0, a1, max(8, int(abs(a1 - a0) / 6)) + 1))
    return Shape([(1, np.stack([cx + rx * np.cos(t), cy + ry * np.sin(t)], 1))])


def ARC(cx, cy, r, a0, a1, w, ry=None):
    """圆弧描边。角度按屏幕方向：0 朝右，90 朝下。"""
    ry = r if ry is None else ry
    t = np.radians(np.linspace(a0, a1, max(6, int(abs(a1 - a0) / 5)) + 1))
    c, s = np.cos(t), np.sin(t)
    outer = np.stack([cx + (r + w / 2) * c, cy + (ry + w / 2) * s], 1)
    inner = np.stack([cx + (r - w / 2) * c, cy + (ry - w / 2) * s], 1)
    return Shape([(1, np.vstack([outer, inner[::-1]]))])


def RING(cx, cy, r, w, ry=None):
    return ARC(cx, cy, r, 0, 360, w, ry)


def L(pts, w, cap=True):
    """折线描边；cap 决定端点是否圆头，拐角总是圆的。"""
    pts = [np.asarray(p, dtype=float) for p in pts]
    out = Shape([])
    for i, (a, b) in enumerate(zip(pts, pts[1:])):
        d = b - a
        ln = np.hypot(*d) or 1e-6
        nrm = np.array([-d[1], d[0]]) / ln * w / 2
        out += Shape([(1, np.array([a + nrm, b + nrm, b - nrm, a - nrm]))])
        if i or cap:
            out += E(a[0], a[1], w / 2)
    if cap:
        out += E(pts[-1][0], pts[-1][1], w / 2)
    return out


def curve(pts, closed=False, step=8):
    """Catmull-Rom 插值，返回加密后的点列。"""
    p = np.asarray(pts, dtype=float)
    n = len(p)
    out = []
    for i in range(n if closed else n - 1):
        if closed:
            p0, p1, p2, p3 = p[i - 1], p[i], p[(i + 1) % n], p[(i + 2) % n]
        else:
            p0, p1, p2, p3 = p[max(i - 1, 0)], p[i], p[i + 1], p[min(i + 2, n - 1)]
        for t in np.linspace(0, 1, step, endpoint=False):
            out.append(0.5 * (2 * p1 + (p2 - p0) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t * t
                              + (3 * p1 - p0 - 3 * p2 + p3) * t ** 3))
    if not closed:
        out.append(p[-1])
    return np.array(out)


def B(*pts):
    """平滑闭合曲线。"""
    return Shape([(1, curve(pts, True))])


def SL(pts, w, cap=True):
    """平滑曲线描边。"""
    return L(curve(pts), w, cap)


def REG(cx, cy, r, n, rot=0.0):
    t = np.radians(rot + np.arange(n) * 360 / n)
    return Shape([(1, np.stack([cx + r * np.cos(t), cy + r * np.sin(t)], 1))])


def STAR(cx, cy, r, inner=0.42, n=5, rot=-90.0):
    t = np.radians(rot + np.arange(2 * n) * 180 / n)
    rr = np.where(np.arange(2 * n) % 2 == 0, r, r * inner)
    return Shape([(1, np.stack([cx + rr * np.cos(t), cy + rr * np.sin(t)], 1))])


def GEAR(cx, cy, r, n=8, depth=0.24, hole=0.36):
    pts = []
    for i in range(n):
        for off, rr in ((-0.32, r * (1 - depth)), (-0.2, r), (0.2, r), (0.32, r * (1 - depth))):
            a = 2 * math.pi * (i + off) / n
            pts.append((cx + rr * math.cos(a), cy + rr * math.sin(a)))
    body = P(*pts)
    return body - E(cx, cy, r * hole) if hole else body


def CROSS(cx, cy, r, w):
    return R(cx - w / 2, cy - r, w, 2 * r) + R(cx - r, cy - w / 2, 2 * r, w)


def BOLT(cx, cy, h):
    """闪电。"""
    k = h / 100
    return P(*[(cx + x * k, cy + y * k) for x, y in
               ((12, -50), (-30, 8), (-4, 8), (-14, 50), (32, -12), (5, -12), (26, -50))])


def rows(shape_at, items):
    out = Shape([])
    for it in items:
        out += shape_at(it)
    return out


# ============================================================================
# 2. 材质
# ============================================================================
# 底色、高光强度、高光锐度、纹理强度、边缘磨亮、织纹、高光色、锈色强度、烟雾软边宽度
def _m(rgb, spec=0.5, gloss=14, tex=1.0, wear=0.35, weave=0.0, tint=None, rusty=0.0, puff=0):
    return dict(rusty=rusty, puff=puff, rgb=np.array(rgb, np.float32), spec=spec, gloss=gloss, tex=tex, wear=wear, weave=weave,
                tint=np.array(tint or (255, 244, 224), np.float32))


MATS = {
    "steel":  _m((160, 161, 158), 0.62, 18, 1.0, 0.45, rusty=1.0),
    "iron":   _m((122, 124, 126), 0.55, 16, 1.1, 0.5, rusty=1.0),
    "gun":    _m((98, 103, 113), 0.68, 18, 0.9, 0.6, rusty=0.7),
    "poly":   _m((68, 69, 73), 0.42, 10, 0.6, 0.35),
    "black":  _m((47, 48, 51), 0.42, 12, 0.6, 0.3),
    "rubber": _m((56, 54, 52), 0.22, 7, 0.7, 0.12),
    "tan":    _m((176, 143, 98), 0.32, 9, 0.9, 0.3),
    "olive":  _m((110, 114, 72), 0.32, 9, 1.0, 0.35, rusty=0.5),
    "wood":   _m((158, 88, 42), 0.4, 14, 1.0, 0.2),
    "brass":  _m((204, 154, 72), 0.75, 20, 0.5, 0.4, tint=(255, 232, 170)),
    "gold":   _m((242, 184, 54), 0.85, 20, 0.7, 0.4, tint=(255, 240, 180)),
    "copper": _m((198, 108, 62), 0.7, 18, 0.5, 0.3, tint=(255, 214, 180)),
    "rust":   _m((142, 78, 44), 0.28, 8, 1.5, 0.3, rusty=0.5),
    "red":    _m((186, 44, 32), 0.45, 14, 1.0, 0.4, rusty=0.5),
    "orange": _m((222, 112, 30), 0.45, 14, 1.0, 0.4, rusty=0.5),
    "yellow": _m((226, 172, 44), 0.42, 14, 1.1, 0.4, rusty=0.5),
    "blue":   _m((58, 106, 156), 0.45, 14, 1.0, 0.35, rusty=0.5),
    "cyan":   _m((74, 176, 198), 0.55, 16, 0.6, 0.3),
    "green":  _m((104, 164, 62), 0.45, 14, 0.8, 0.3),
    "white":  _m((214, 208, 194), 0.36, 12, 0.9, 0.12),
    "paper":  _m((206, 190, 154), 0.12, 8, 1.1, 0.0),
    "canvas": _m((150, 124, 84), 0.12, 6, 0.9, 0.08, 0.14),
    "cloth":  _m((104, 104, 74), 0.12, 6, 0.8, 0.08, 0.14),
    "navy":   _m((66, 78, 98), 0.14, 6, 0.8, 0.08, 0.14),
    "dark":   _m((76, 76, 78), 0.14, 6, 0.8, 0.08, 0.14),
    "leather": _m((128, 80, 46), 0.3, 9, 1.0, 0.2),
    "concrete": _m((136, 128, 116), 0.1, 6, 1.6, 0.1),
    "smoke":  _m((128, 126, 122), 0.0, 5, 0.15, 0.0, puff=2.6),
    "smokehi": _m((170, 168, 162), 0.0, 5, 0.15, 0.0, puff=7),
    "steam":  _m((138, 162, 142), 0.0, 5, 0.15, 0.0, puff=2.6),
    "steamhi": _m((190, 214, 190), 0.0, 5, 0.15, 0.0, puff=7),
    "bluesmoke": _m((44, 82, 138), 0.0, 5, 0.15, 0.0, puff=2.6),
    "bluesmokehi": _m((84, 138, 200), 0.0, 5, 0.15, 0.0, puff=7),
    "hole":   _m((24, 23, 23), 0.12, 8, 0.4, 0.0),
}

# 自发光材质：从边缘到中心的颜色梯度，外加晕光颜色与强度
RAMPS = {
    "fire":    ([(170, 34, 8), (238, 96, 14), (255, 176, 40), (255, 238, 150)], (255, 110, 20), 0.75),
    "ember":   ([(120, 26, 10), (220, 74, 16), (255, 146, 40)], (255, 100, 20), 0.55),
    "laser":   ([(210, 20, 14), (255, 70, 50), (255, 200, 180)], (255, 40, 24), 0.8),
    "arc":     ([(40, 130, 200), (96, 208, 244), (230, 252, 255)], (60, 180, 255), 0.7),
    "ice":     ([(38, 112, 150), (88, 188, 214), (206, 244, 250)], (70, 190, 230), 0.35),
    "toxic":   ([(38, 92, 24), (104, 182, 44), (206, 246, 120)], (120, 220, 50), 0.5),
    "serum":   ([(112, 14, 12), (214, 42, 26), (255, 150, 90)], (255, 60, 30), 0.5),
    "amber":   ([(140, 70, 8), (232, 146, 24), (255, 228, 130)], (255, 170, 40), 0.55),
    "bluelit": ([(20, 52, 110), (44, 116, 214), (150, 210, 255)], (50, 130, 255), 0.6),
    "lens":    ([(20, 26, 32), (38, 58, 72), (92, 132, 148)], None, 0),
    "visor":   ([(30, 26, 22), (92, 54, 22), (214, 128, 46)], None, 0),
    "nvg":     ([(14, 44, 16), (52, 150, 44), (184, 255, 140)], (90, 230, 70), 0.55),
    "lamp":    ([(196, 156, 86), (255, 232, 170), (255, 252, 232)], (255, 214, 130), 0.75),
    "screen":  ([(12, 46, 44), (26, 96, 84), (72, 176, 140)], (60, 190, 150), 0.3),
}


# ============================================================================
# 3. 渲染
# ============================================================================
def _norm(v):
    v = np.array(v, np.float32)
    return v / np.linalg.norm(v)


KEY = _norm((-0.52, -0.62, 0.62))          # 主光：左上
HALF = _norm(KEY + np.array((0, 0, 1)))
RIM = _norm((0.72, 0.58, 0.30))            # 右下暖色轮廓光，与立绘的落日逆光一致


def edt(mask, limit):
    """到形状外侧的欧氏距离，超过 limit 的部分截断。大半径时降采样计算以省时间。"""
    if limit > 26:
        h, w = mask.shape
        small = np.asarray(Image.fromarray(mask.astype(np.uint8) * 255).resize(
            (max(1, (w + 1) // 2), max(1, (h + 1) // 2)), Image.BOX)) > 127
        d = Image.fromarray(edt(small, limit / 2)).resize((w, h), Image.BILINEAR)
        return np.where(mask, np.maximum(np.asarray(d) * 2, 0.5), 0).astype(np.float32)
    m = np.pad(mask, 1)
    idx = np.broadcast_to(np.arange(m.shape[1], dtype=np.float32), m.shape)
    left = np.maximum.accumulate(np.where(m, -1e4, idx), axis=1)
    right = np.minimum.accumulate(np.where(m, 1e4, idx)[:, ::-1], axis=1)[:, ::-1]
    row = np.minimum(np.minimum(idx - left, right - idx), limit + 1) ** 2
    best = row.copy()
    for dy in range(1, min(int(limit) + 2, m.shape[0])):
        best[dy:] = np.minimum(best[dy:], row[:-dy] + dy * dy)
        best[:-dy] = np.minimum(best[:-dy], row[dy:] + dy * dy)
    return np.minimum(np.sqrt(best[1:-1, 1:-1]), limit)


def lathe(mask, ax, ay):
    """车削件高度：沿轴线逐截面求宽度，再按半圆隆起。"""
    ys, xs = np.nonzero(mask)
    ln = math.hypot(ax, ay)
    ax, ay = ax / ln, ay / ln
    along, cross = xs * ax + ys * ay, ys * ax - xs * ay
    k = (along - along.min()).astype(int)
    lo, hi = np.full(k.max() + 1, 1e9), np.full(k.max() + 1, -1e9)
    np.minimum.at(lo, k, cross)
    np.maximum.at(hi, k, cross)
    half = (hi - lo) / 2 + 1
    u = (cross - (hi + lo)[k] / 2) / half[k]
    out = np.zeros(mask.shape, np.float32)
    out[ys, xs] = np.sqrt(np.maximum(1 - u * u, 0)) * half[k] * 0.86
    return out


def soften(a, times=1):
    for _ in range(times):
        p = np.pad(a, 1, mode="edge")
        a = (p[:-2, 1:-1] + p[2:, 1:-1] + 2 * p[1:-1, 1:-1]) / 4
        p = np.pad(a, 1, mode="edge")
        a = (p[1:-1, :-2] + p[1:-1, 2:] + 2 * p[1:-1, 1:-1]) / 4
    return a


def blur_mask(a, radius):
    img = Image.fromarray(np.clip(a * 255, 0, 255).astype(np.uint8))
    return np.asarray(img.filter(ImageFilter.GaussianBlur(radius)), np.float32) / 255


def raster(shape, x0, y0, w, h):
    img = Image.new("L", (w, h), 0)
    d = ImageDraw.Draw(img)
    for fill, p in shape.ops:
        d.polygon([(x - x0, y - y0) for x, y in p.tolist()], fill=255 if fill else 0)
    return np.asarray(img) > 127


_TEX = {}


def rust_tint(seed):
    """dz_steel 自带的锈色偏差，乘到金属底色上，让图标和按钮底板像同一批铁皮。"""
    if "tint" not in _TEX:
        src = Image.open(UI_DIR / "dz_steel.png").convert("RGB").filter(ImageFilter.GaussianBlur(1.2))
        w, h = src.size
        a = np.asarray(src.crop((90, 38, w - 90, h - 38)), np.float32) + 6
        c = a / a.mean(-1, keepdims=True)
        c /= np.median(c, axis=(0, 1))
        _TEX["tint"] = np.clip(c ** 1.5, 0.55, 1.7)
    t = _TEX["tint"]
    ox = (seed // 7) % (t.shape[1] - t.shape[0])
    tile = np.clip(t[:, ox:ox + t.shape[0]] * 120, 0, 255).astype(np.uint8)
    return np.asarray(Image.fromarray(tile).resize((BIG, BIG), Image.BILINEAR), np.float32) / 120


def texture(name, seed):
    """从金属底板中央截一块当磨损纹理，除掉低频亮度后均值为 1。"""
    if name not in _TEX:
        src = Image.open(UI_DIR / f"dz_{name}.png").convert("L")
        w, h = src.size
        a = np.asarray(src.crop((90, 38, w - 90, h - 38)), np.float32)
        low = np.asarray(Image.fromarray(a.astype(np.uint8)).filter(ImageFilter.GaussianBlur(26)), np.float32)
        t = a / np.maximum(low, 8)
        _TEX[name] = np.clip((t - t.mean()) / (t.std() + 1e-6), -2.6, 2.6)
    t = _TEX[name]
    ox = seed % (t.shape[1] - t.shape[0])
    tile = t[:, ox:ox + t.shape[0]]
    if seed & 1024:
        tile = tile[:, ::-1]
    return np.asarray(Image.fromarray(tile).resize((BIG, BIG), Image.BICUBIC), np.float32)


class Icon:
    """零件清单。坐标随意取，渲染时统一缩放居中到图标内框。"""

    def __init__(self):
        self.parts = []
        self.angle = 0.0
        self.box = (100.0, 100.0)

    def add(self, shape, mat, bevel=2.0, round=False, cut=None, decal=(), depth=1.0, shadow=0.55, clip=None,
            fit=True, height=1.0, axis=None):
        """bevel 为倒角宽度（成品像素）；round=True 时整块隆起成圆柱面，bevel 作为隆起半径上限。
        axis 给出轴线方向时按车削件算截面（弹壳、罐体），避免距离场在中线上挤出折痕。"""
        self.parts.append(dict(shape=shape, mat=mat, bevel=bevel, round=round, cut=cut, decal=decal, depth=depth,
                               shadow=shadow, clip=clip, fit=fit, height=height, axis=axis))
        return self

    def tube(self, shape, mat, r=14.0, **kw):
        return self.add(shape, mat, bevel=r, round=True, **kw)

    def lit(self, shape, ramp, r=6.0, **kw):
        kw.setdefault("shadow", 0.0)
        return self.add(shape, ramp, bevel=r, **kw)

    def rivets(self, pts, r=1.7, mat="steel"):
        for x, y in pts:
            self.add(E(x, y, r), mat, bevel=4, round=True, shadow=0.7)
        return self

    def put(self, other, cx, cy, w, h, rot=None, bevel=0.6, only=None):
        """把另一枚图标整体缩放后嵌进来当零件，倒角按比例收窄。"""
        ang = math.radians(other.angle if rot is None else rot)
        c, s = math.cos(ang), math.sin(ang)
        parts = [p for i, p in enumerate(other.parts) if only is None or i in only]
        bs = [p["shape"].affine([[c, -s, 0], [s, c, 0]]).bounds() for p in parts if p["fit"]]
        lo, hi = np.min([b[0] for b in bs], 0), np.max([b[1] for b in bs], 0)
        k, mid = min(w / (hi[0] - lo[0]), h / (hi[1] - lo[1])), (lo + hi) / 2
        m = [[c * k, -s * k, cx - mid[0] * k], [s * k, c * k, cy - mid[1] * k]]
        for p in parts:
            q = dict(p, shape=p["shape"].affine(m), bevel=p["bevel"] * bevel, depth=p["depth"] * bevel)
            q["cut"] = p["cut"] and p["cut"].affine(m)
            q["axis"] = p["axis"] and (c * p["axis"][0] - s * p["axis"][1], s * p["axis"][0] + c * p["axis"][1])
            q["clip"] = p["clip"] and p["clip"].affine(m)
            q["decal"] = [(d.affine(m), v) for d, v in p["decal"]]
            self.parts.append(q)
        return self

    # ---- 布局 ----
    def layout(self):
        c, s = math.cos(math.radians(self.angle)), math.sin(math.radians(self.angle))
        lo, hi = np.full(2, 1e9), np.full(2, -1e9)
        for p in self.parts:
            if not p["fit"]:
                continue
            a, b = p["shape"].affine([[c, -s, 0], [s, c, 0]]).bounds()
            lo, hi = np.minimum(lo, a), np.maximum(hi, b)
        k = min(self.box[0] / (hi[0] - lo[0]), self.box[1] / (hi[1] - lo[1]))
        mid = (lo + hi) / 2
        k *= SS
        return [[c * k, -s * k, BIG / 2 - mid[0] * k], [s * k, c * k, BIG / 2 - mid[1] * k]]


def shade(icon, seed):
    """逐零件打光，返回成品分辨率的 (颜色, 不透明度, 晕光)。"""
    m = icon.layout()
    col = np.zeros((BIG, BIG, 3), np.float32)
    alpha = np.zeros((BIG, BIG), np.float32)
    glow = np.zeros((BIG // 4, BIG // 4, 3), np.float32)
    steel, gold, rust = texture("steel", seed), texture("gold", seed), rust_tint(seed)
    yy, xx = np.mgrid[0:BIG, 0:BIG].astype(np.float32) / BIG
    fall = 1.13 - 0.26 * (0.4 * xx + 0.6 * yy)

    for part in icon.parts:
        shp = part["shape"].affine(m)
        lo, hi = shp.bounds()
        pad = 3
        x0, y0 = max(0, int(lo[0]) - pad), max(0, int(lo[1]) - pad)
        x1, y1 = min(BIG, int(hi[0]) + pad + 1), min(BIG, int(hi[1]) + pad + 1)
        if x1 - x0 < 2 or y1 - y0 < 2:
            continue
        w, h = x1 - x0, y1 - y0
        mask = raster(shp, x0, y0, w, h)
        if part["clip"] is not None:
            mask &= raster(part["clip"].affine(m), x0, y0, w, h)
        if not mask.any():
            continue
        win = (slice(y0, y1), slice(x0, x1))

        if part["shadow"]:
            # 零件压在下层零件上的接触阴影
            off, soft = 5, 7
            sx0, sy0 = max(0, x0 - 16), max(0, y0 - 16)
            sx1, sy1 = min(BIG, x1 + 24), min(BIG, y1 + 24)
            sh = np.zeros((sy1 - sy0, sx1 - sx0), np.float32)
            ty, tx = y0 - sy0 + off, x0 - sx0 + off
            hh, ww = min(h, sh.shape[0] - ty), min(w, sh.shape[1] - tx)
            sh[ty:ty + hh, tx:tx + ww] = mask[:hh, :ww]
            col[sy0:sy1, sx0:sx1] *= 1 - part["shadow"] * blur_mask(sh, soft)[..., None]

        limit = part["bevel"] * SS
        d = edt(mask, limit)
        if part["mat"] in RAMPS:
            stops, aura, power = RAMPS[part["mat"]]
            top = max(d.max(), 1e-3)
            t = np.clip(d / top, 0, 1)
            xs = np.linspace(0, 1, len(stops))
            rgb = np.stack([np.interp(t, xs, [s[i] for s in stops]) for i in range(3)], -1).astype(np.float32)
            if aura is None:
                # 镜片：左上亮、右下暗，再压一道斜向反光
                u = (xx[win] * 0.6 + yy[win] * 0.8)
                u = (u - u[mask].min()) / max(np.ptp(u[mask]), 1e-3)
                rgb *= (1.35 - 0.8 * u)[..., None]
                rgb += (np.exp(-((u - 0.3) / 0.07) ** 2) * 95)[..., None]
            else:
                gx0, gy0, gx1, gy1 = x0 // 4, y0 // 4, -(-x1 // 4), -(-y1 // 4)
                g = Image.fromarray(mask.astype(np.uint8) * 255).resize((gx1 - gx0, gy1 - gy0), Image.BOX)
                g = np.asarray(g, np.float32)[..., None] / 255 * np.array(aura, np.float32) * power
                glow[gy0:gy1, gx0:gx1] = np.maximum(glow[gy0:gy1, gx0:gx1], g[:BIG // 4 - gy0, :BIG // 4 - gx0])
            np.copyto(col[win], rgb, where=mask[..., None])
            alpha[win][mask] = 1
            continue

        mat = MATS[part["mat"]]
        if part["axis"]:
            (a00, a01, _), (a10, a11, _) = m
            height = lathe(mask, a00 * part["axis"][0] + a01 * part["axis"][1], a10 * part["axis"][0] + a11 * part["axis"][1])
        elif part["round"]:
            r = max(min(limit, d.max()), 1.0)
            u = np.clip(d / r, 0, 1)
            height = np.sqrt(np.maximum(1 - (1 - u) ** 2, 0)) * r * 0.82
        else:
            height = np.minimum(d, limit) * 0.9
        height = soften(height * part["height"], 2)
        if mat["puff"]:
            hw = (max(1, w // 8), max(1, h // 8))
            low = np.asarray(Image.fromarray(height).resize(hw, Image.BOX))
            height = np.asarray(Image.fromarray(soften(low, 1)).resize((w, h), Image.BICUBIC))
        groove = None
        if part["cut"] is not None:
            groove = soften(raster(part["cut"].affine(m), x0, y0, w, h).astype(np.float32), 2)
            height = height - groove * 3.4 * part["depth"]
        gy, gx = np.gradient(height)
        nz = 1 / np.sqrt(gx * gx + gy * gy + 1)
        nx, ny = -gx * nz, -gy * nz
        diff = np.clip(nx * KEY[0] + ny * KEY[1] + nz * KEY[2], 0, 1)
        spec = np.clip(nx * HALF[0] + ny * HALF[1] + nz * HALF[2], 0, 1) ** mat["gloss"]
        rim = np.clip(nx * RIM[0] + ny * RIM[1] + nz * RIM[2] - 0.42, 0, 1)

        base = np.empty((h, w, 3), np.float32)
        base[:] = mat["rgb"]
        for shape, paint in part["decal"]:
            hit = raster(shape.affine(m), x0, y0, w, h)
            base[hit] = MATS[paint]["rgb"] if paint in MATS else paint
        if mat["rusty"]:
            base *= 1 + (rust[win] - 1) * mat["rusty"]
        grain = (gold if part["mat"] in ("gold", "brass", "copper") else steel)[win]
        lum = (0.36 + 0.86 * diff) * (1 + 0.085 * mat["tex"] * grain)
        if not part["round"]:
            # 平面零件沿光照方向带一点渐变，否则大块面会显得像贴纸
            u = xx[win] * 0.45 + yy[win] * 0.9
            lum *= 1.15 - 0.32 * (u - u[0, 0]) / max(u[-1, -1] - u[0, 0], 1e-3)
        if mat["weave"]:
            px, py = np.meshgrid(np.arange(x0, x1), np.arange(y0, y1))
            lum *= 1 + mat["weave"] * np.sign(np.sin((px + py) * 0.52) * np.sin((px - py) * 0.52)) * 0.6
        if groove is not None:
            lum *= 1 - 0.42 * groove * min(part["depth"], 1.4)
        rgb = base * (lum * fall[win])[..., None]
        if mat["wear"]:
            # 磨亮的棱边：只在朝光的边缘、且纹理偏亮处出现
            edge = np.exp(-(d / 3.2) ** 2) * np.clip(0.5 + 0.6 * grain, 0, 1.4) * np.clip(diff - 0.45, 0, 1)
            rgb += (edge * mat["wear"] * 150)[..., None] * (base / 255 * 0.5 + 0.5)
        rgb += (spec * mat["spec"] * 118 * (1 + 0.12 * grain))[..., None] * mat["tint"] / 255
        rgb += (rim * 105 * (0.35 + mat["spec"]))[..., None] * np.array((1.0, 0.55, 0.24), np.float32)
        if mat["puff"]:
            soft = np.clip(edt(mask, mat["puff"] * SS) / (mat["puff"] * SS), 0, 1)
            soft = soft * soft * (3 - 2 * soft)
            under = alpha[win] * (1 - soft)
            total = np.maximum(soft + under, 1e-4)
            col[win] = (rgb * soft[..., None] + col[win] * under[..., None]) / total[..., None]
            alpha[win] = soft + under
            continue
        np.copyto(col[win], rgb, where=mask[..., None])
        alpha[win][mask] = 1

    def down(a):
        return a.reshape(SIZE, SS, SIZE, SS, -1).mean((1, 3))

    a = down(alpha)[..., 0]
    rgb = down(np.clip(col, 0, 255) * alpha[..., None])
    g = np.stack([blur_mask(glow[..., i] / 255, 5) + 0.6 * blur_mask(glow[..., i] / 255, 12) for i in range(3)], -1)
    return rgb, a, g * 255


_PLATE = {}


def plate(seed):
    """凹陷的深色底板 + 细黄铜斜边框。返回 (颜色, 不透明度)。"""
    key = seed % 6
    if key in _PLATE:
        return _PLATE[key]
    n = BIG
    steel, gold = texture("steel", key * 137 + 40), texture("gold", key * 91 + 17)
    outer = raster(R(1.5 * SS, 1.5 * SS, 125 * SS, 125 * SS, 11 * SS), 0, 0, n, n)
    d = edt(outer, 9 * SS) / SS
    yy, xx = np.mgrid[0:n, 0:n].astype(np.float32) / n
    glow = np.exp(-(((xx - 0.46) / 0.42) ** 2 + ((yy - 0.42) / 0.42) ** 2))
    face = np.array((25, 23, 22), np.float32) + glow[..., None] * np.array((49, 44, 38), np.float32)
    face *= (1 + 0.10 * steel)[..., None]
    # 内壁阴影：凹下去的底板，左上被边框遮暗，右下接到一点光
    lip = np.clip(1 - (d - 4.6) / 4.4, 0, 1)
    gy, gx = np.gradient(soften(np.minimum(d, 8), 3))
    side = (gx * -KEY[0] + gy * -KEY[1]) * SS
    face *= (1 - lip * np.clip(0.42 + 0.5 * side, 0, 0.85))[..., None]
    # 边框：外侧迎光、内侧背光的半圆线条
    band = np.clip((d - 0.7) / 3.7, 0, 1)
    slope = np.cos(band * math.pi)
    lit = np.clip(0.56 + 0.62 * side * slope + 0.16 * np.sin(band * math.pi), 0.16, 1.35)
    frame = np.array((170, 128, 70), np.float32) * lit[..., None] * (1 + 0.065 * gold)[..., None]
    rgb = np.where((d < 4.4)[..., None], frame, face)
    rgb = np.where(((d < 0.9) | ((d > 4.0) & (d < 4.8)))[..., None], np.float32((14, 11, 9)), rgb)
    pack = rgb * outer[..., None]
    out = pack.reshape(SIZE, SS, SIZE, SS, 3).mean((1, 3)), outer.astype(np.float32).reshape(
        SIZE, SS, SIZE, SS).mean((1, 3))
    _PLATE[key] = out
    return out


def finish(rgb, a):
    """锐化一点点，再把颜色收到 2 的倍数，肉眼无差但文件小三成。"""
    un = np.where(a[..., None] > 1e-3, rgb / np.maximum(a[..., None], 1e-3), 0)
    img = Image.fromarray(np.clip(un, 0, 255).astype(np.uint8))
    un = np.asarray(img.filter(ImageFilter.UnsharpMask(1.1, 60, 2)), np.int32)
    un = np.minimum((un + 1) // 2 * 2, 255)
    out = np.dstack([un, np.clip(a * 255 + 0.5, 0, 255)]).astype(np.uint8)
    out[out[..., 3] == 0] = 0
    return Image.fromarray(out, "RGBA")


def shift(a, dx, dy):
    out = np.zeros_like(a)
    out[dy:, dx:] = a[:a.shape[0] - dy, :a.shape[1] - dx]
    return out


def compose(icon, seed, bare=False):
    rgb, a, glow = shade(icon, seed)
    halo = np.clip(blur_mask(a, 1.0) * 2.2, 0, 1)                 # 贴身暗边，保证轮廓从底色里跳出来
    if bare:
        drop = np.clip(np.maximum(halo * 0.85, shift(blur_mask(a, 1.6), 1, 2) * 0.8), 0, 1)
        lum = np.clip(glow.max(-1) / 255 * 0.9, 0, 1) * (1 - a)
        under = drop * (1 - a)
        out_a = a + under + (1 - a - under) * lum
        return finish(rgb + np.float32((10, 8, 7)) * under[..., None] + glow * (1 - a[..., None]) * 0.9, out_a)
    base, pa = plate(seed)
    dark = np.maximum(halo * 0.72, np.maximum(shift(blur_mask(a, 3.2), 3, 5) * 0.8, blur_mask(a, 7) * 0.45))
    under = base * (1 - dark[..., None])
    out = rgb + under * (1 - a[..., None])
    inside = blur_mask(np.pad(np.ones((114, 114), np.float32), 7), 1.5)[..., None]
    out = out + glow * inside * (1 - 0.72 * a[..., None])
    return finish(out * (pa[..., None] > 0), pa)


# ============================================================================
# 4. 枪械：枪口朝左、枪管轴线 y=0、全长约 100 的参数化拼装
# ============================================================================
class Gun(Icon):
    def __init__(self, angle=27.0, box=(108, 104)):
        super().__init__()
        self.angle = angle
        self.box = box

    def barrel(self, x0, x1, t=3.4, y=0.0, mat="gun"):
        return self.tube(R(x0, y - t / 2, x1 - x0, t, 0.5), mat)

    def muzzle(self, kind, x=0.0, y=0.0, mat="iron"):
        if kind == "flash":
            return self.tube(R(x, y - 2.7, 8, 5.4, 1.2), mat,
                             cut=rows(lambda i: R(x + 1.6 + i * 2.3, y - 1.7, 1.1, 3.4), range(2)))
        if kind == "slant":
            return self.tube(P((x, y - 1), (x + 3, y - 2.6), (x + 8, y - 2.6), (x + 8, y + 2.6), (x - 1, y + 2.6)), mat)
        if kind == "brake":
            return self.add(RP([(x, y - 3.2), (x + 4.5, y - 5), (x + 5.5, y - 2.6), (x + 7, y - 2.6), (x + 11.5, y - 5),
                                (x + 13, y - 2.4), (x + 13, y + 2.4), (x + 11.5, y + 5), (x + 7, y + 2.6),
                                (x + 5.5, y + 2.6), (x + 4.5, y + 5), (x, y + 3.2)], 0.6), mat, 1.4)
        if kind == "ports":
            return self.tube(R(x, y - 3, 12, 6, 0.8), mat,
                             cut=rows(lambda i: R(x + 2 + i * 3.2, y - 2.2, 1.5, 4.4), range(3)), depth=1.3)
        raise KeyError(kind)

    def supp(self, x0, x1, t=8.0, y=0.0, mat="black"):
        w = x1 - x0
        return self.tube(R(x0, y - t / 2, w, t, 1.4), mat,
                         cut=R(x0 + 2.6, y - t, 0.9, 2 * t) + R(x1 - 4.4, y - t, 0.9, 2 * t) + R(x1 - 6.6, y - t, 0.9, 2 * t))

    def teeth(self, x0, x1, y, h=1.7, mat="gun", pitch=3.4):
        n = max(1, int((x1 - x0) / pitch))
        s = rows(lambda i: R(x0 + i * pitch, y - h, pitch * 0.6, h + 0.6), range(n))
        return self.add(R(x0, y - 0.3, x1 - x0, 1.4) + s, mat, 0.8, shadow=0.3)

    def guard(self, x0, x1, top, bot, kind="rail", mat="gun"):
        w, h, mid = x1 - x0, bot - top, (top + bot) / 2
        body = R(x0, top, w, h, 1.2)
        if kind == "rail":
            self.teeth(x0 + 0.5, x1 - 0.5, top, mat=mat)
            cut = rows(lambda i: R(x0 + 2.4 + i * 4.6, mid - 1.4, 2.8, 2.8, 0.8), range(int((w - 2) / 4.6)))
            return self.add(body, mat, 1.6, cut=cut)
        if kind == "round":
            return self.tube(body, mat, cut=rows(lambda i: R(x0 + 2 + i * 2.7, top, 1.0, h), range(int((w - 2) / 2.7))))
        if kind == "smooth":
            return self.tube(RP([(x0, top + 1), (x1, top), (x1, bot), (x0, bot - 1)], 1.6), mat,
                             cut=L([(x0 + 3, mid + 0.6), (x1 - 3, mid + 0.6)], 0.9))
        if kind == "vent":
            holes = rows(lambda i: E(x0 + 3 + i * 4.4, mid, 1.25), range(int((w - 3) / 4.4) + 1))
            return self.tube(body, mat, cut=holes, depth=1.5)
        raise KeyError(kind)

    def mag(self, kind, x, y, h=22.0, w=7.0, lean=6.0, mat="gun"):
        """x 为弹匣中线、y 为插入处。曲匣向枪口方向弯。"""
        if kind == "curve":
            mid = [(x, y), (x - lean * 0.24, y + h * 0.5), (x - lean, y + h)]
            ribs = rows(lambda k: SL([(px + k, py) for px, py in mid], 0.8, False), (-w * 0.2, w * 0.2))
            self.add(SL(mid, w, False), mat, 1.6, cut=ribs)
            a = math.degrees(math.atan2(lean * 0.76, h * 0.5))
            return self.add(R(x - lean - w / 2 - 0.7, y + h - 1.6, w + 1.4, 2.8, 0.7).rot(a, x - lean, y + h), mat, 1.0)
        if kind == "straight":
            s = P((x - w / 2, y), (x + w / 2, y), (x + w / 2 - lean, y + h), (x - w / 2 - lean, y + h))
            cut = rows(lambda i: L([(x - w / 2 - lean * i / 4, y + h * i / 4), (x + w / 2 - lean * i / 4, y + h * i / 4)], 0.8,
                                   False), (1.6, 2.3, 3.0))
            self.add(s, mat, 1.5, cut=cut)
            return self.add(R(x - w / 2 - lean - 0.7, y + h - 1.8, w + 1.4, 3, 0.7), mat, 1.0)
        if kind == "drum":
            self.add(E(x, y + h * 0.55, h * 0.56), mat, 2.4)
            self.add(E(x, y + h * 0.55, h * 0.40), mat, 1.4, cut=RING(x, y + h * 0.55, h * 0.22, 0.9), shadow=0.35)
            return self.rivets([(x, y + h * 0.55)], h * 0.09, "steel")
        if kind == "box":
            return self.add(RP([(x - w / 2, y), (x + w / 2, y), (x + w / 2, y + h), (x - w / 2, y + h)], 1.6), mat, 1.8,
                            cut=R(x - w / 2 + 2, y + h * 0.3, w - 4, 0.9) + R(x - w / 2 + 2, y + h * 0.66, w - 4, 0.9))
        raise KeyError(kind)

    def grip(self, x, y, h=14.0, mat="poly", lean=5.0, w=6.4):
        s = RP([(x - w / 2, y - 2), (x + w / 2, y - 2), (x + w / 2 + lean + 0.6, y + h), (x - w / 2 + lean, y + h + 0.6)], 1.4)
        cut = rows(lambda i: L([(x - w / 2 + 1.4 + lean * i / 6, y + h * i / 6),
                                (x + w / 2 - 1.2 + lean * i / 6, y + h * i / 6)], 0.75), (2, 3, 4, 5))
        return self.add(s, mat, 1.8, cut=cut)

    def trigger(self, x, y, w=8.0, h=6.0, mat="gun"):
        self.add(L([(x + w * 0.5, y), (x + w * 0.38, y + h * 0.66)], 1.2), "steel", 1, shadow=0)
        return self.add(L([(x, y - 1), (x, y + h * 0.7), (x + 1.4, y + h), (x + w - 1, y + h), (x + w, y + h - 1)], 1.5),
                        mat, 1, shadow=0.3)

    def stock(self, kind, x, y=0.0, mat="poly", length=26.0, drop=14.0):
        e = x + length
        if kind == "m4":
            self.barrel(x - 1, x + length * 0.6, 4.2, y)
            return self.add(RP([(x + 8, y - 3.6), (e - 1, y - 4.6), (e, y - 3), (e, y + drop), (e - 4, y + drop),
                                (x + 14, y + 4.4), (x + 8, y + 3.6)], 1.2), mat, 1.8,
                            cut=L([(x + 11, y + 0.6), (e - 4, y + 0.6)], 1.0) + L([(e - 3, y - 2), (e - 3, y + drop - 2)], 0.8))
        if kind == "fixed":
            return self.add(RP([(x, y - 4), (x + 5, y - 4.2), (e, y - 1), (e, y + drop), (e - 3, y + drop),
                                (x + 6, y + 5.4), (x, y + 5)], 1.4), mat, 2.4, cut=R(e - 3.2, y - 6, 0.9, drop + 10))
        if kind == "solid":      # 军用机枪式厚枪托
            return self.add(RP([(x, y - 4), (e - 8, y - 4.4), (e, y - 5), (e, y + drop), (e - 5, y + drop + 1),
                                (x + 9, y + 5), (x, y + 5)], 1.6), mat, 2.6, cut=R(e - 3.4, y - 7, 0.9, drop + 12))
        if kind == "wire":       # 伸缩杆枪托
            self.barrel(x - 1, e - 1, 2.0, y - 2.4, "steel")
            return self.add(RP([(e - 3, y - 4.4), (e, y - 4.4), (e, y + drop), (e - 3, y + drop - 1)], 1.0), mat, 1.4)
        if kind == "frame":      # 镂空框架枪托
            s = RP([(x, y - 4), (e, y - 4), (e, y + drop), (e - 5, y + drop), (x, y + 5)], 1.2)
            hole = RP([(x + 5, y - 0.6), (e - 5, y - 0.6), (e - 5, y + drop - 5), (e - 7, y + drop - 5), (x + 5, y + 3)], 1.0)
            return self.add(s - hole, mat, 1.7)
        if kind == "thumb":      # 狙击枪拇指孔枪托
            s = RP([(x, y - 3), (x + 8, y - 2), (x + 14, y - 5), (e, y - 5), (e, y + drop), (e - 6, y + drop),
                    (x + 15, y + 9), (x + 11, y + 16), (x + 4, y + 15), (x + 5, y + 6), (x, y + 5)], 1.8)
            return self.add(s - RP([(x + 9, y + 2), (x + 15, y + 1), (x + 15, y + 5), (x + 10, y + 8)], 1.4), mat, 2.4,
                            cut=R(e - 4, y - 8, 0.9, drop + 14) + L([(x + 15, y - 1.4), (e - 6, y - 1.4)], 0.9))
        raise KeyError(kind)

    def post(self, x, y, h=6.0, mat="gun"):
        return self.add(P((x - 0.9, y - h), (x + 0.9, y - h), (x + 2.6, y + 1), (x - 2.6, y + 1)), mat, 1.0, shadow=0.3)

    def scope(self, x0, x1, y, t=5.0, bell=8.0, eye=6.8, mat="black", lens="lens"):
        w = x1 - x0
        self.add(R(x0 + w * 0.3, y, 3, 6) + R(x0 + w * 0.66, y, 3, 6), "gun", 1.0)
        self.tube(P((x0, y - bell / 2), (x0 + w * 0.17, y - bell / 2), (x0 + w * 0.28, y - t / 2), (x0 + w * 0.76, y - t / 2),
                    (x0 + w * 0.84, y - eye / 2), (x1, y - eye / 2), (x1, y + eye / 2), (x0 + w * 0.84, y + eye / 2),
                    (x0 + w * 0.76, y + t / 2), (x0 + w * 0.28, y + t / 2), (x0 + w * 0.17, y + bell / 2), (x0, y + bell / 2)),
                  mat, cut=R(x0 + 2.4, y - 9, 0.8, 18) + R(x1 - 3, y - 9, 0.8, 18))
        self.add(R(x0 + w * 0.46, y - t / 2 - 3, 4.4, 4, 0.8), "gun", 1.0)
        return self.lit(R(x0 - 0.8, y - bell / 2 + 0.9, 1.9, bell - 1.8, 0.8), lens)

    def holo(self, x, y, mat="black", w=11.0, h=9.0, lens="ember"):
        """全息镜：底座 + 方框窗口。"""
        self.add(R(x, y - 2.6, w, 3.2, 0.6), mat, 1.0)
        self.add(R(x + w * 0.12, y - h, w * 0.5, h - 1.4, 1.2), mat, 1.4)
        return self.lit(R(x + w * 0.12 + 1.5, y - h + 1.6, w * 0.5 - 3, h - 4.6, 0.5), lens, 3)

    def dot(self, x, y, mat="black"):
        self.add(R(x + 1.5, y - 3, 3, 4), "gun", 0.8)
        self.tube(R(x, y - 7.4, 8, 5.4, 1.2), mat)
        return self.lit(R(x - 0.6, y - 6.6, 1.6, 3.8, 0.5), "serum", 2)

    def bipod(self, x, y, h=17.0, spread=5.5, mat="steel"):
        for k in (1, -1):
            self.add(L([(x, y), (x + k * spread, y + h)], 1.9), mat, 1.0)
            self.add(L([(x + k * spread - 1.7, y + h), (x + k * spread + 1.7, y + h)], 2.0), "rubber", 1.0)
        return self.add(E(x, y, 2.2), "gun", 1.2)

    def foregrip(self, x, y, h=10.0, mat="poly"):
        return self.add(RP([(x - 2.2, y), (x + 2.2, y), (x + 1.8, y + h), (x - 1.8, y + h)], 1.3), mat, 1.6,
                        cut=rows(lambda i: R(x - 3, y + 3 + i * 2, 6, 0.7), range(3)))

    def ar_body(self, mat="gun", low=None):
        """AR 系机匣：x 45~70。"""
        self.add(RP([(46, 0), (70, 0), (71.5, 4), (67, 7.6), (58, 7.6), (57.4, 10.6), (47.6, 10.6)], 1.0), low or mat, 1.5,
                 cut=L([(57, 2), (57, 9)], 0.8))
        self.add(R(45, -5.4, 26, 7.4, 1.0), mat, 1.6, cut=R(53, -2.4, 9, 2.8, 0.5) + L([(46, 1.3), (70, 1.3)], 0.6))
        self.rivets([(60.5, 4.2), (68, 3.4)], 0.95)
        return self.teeth(45.5, 70, -5.4, mat=mat)


def cartridge(x, y, length, w, tip="copper", case="brass", tip_len=0.36, shot=False):
    """竖直弹药零件表，弹尖朝上；(x, y) 为底面中心。"""
    top, neck = y - length, y - length * (1 - tip_len)
    out = [(R(x - w * 0.56, y - w * 0.22, w * 1.12, w * 0.3, 0.4), case)]
    if shot:
        out.insert(0, (R(x - w / 2, top, w, length * 0.78, w * 0.16), tip))
        out.append((R(x - w / 2, y - length * 0.28, w, length * 0.24, 0.4), case))
        return out
    bw = w * 0.36
    out.insert(0, (Shape([(1, np.vstack([curve([(x - bw, neck + 1), (x - bw * 0.86, neck - (neck - top) * 0.5), (x, top)]),
                                         curve([(x, top), (x + bw * 0.86, neck - (neck - top) * 0.5), (x + bw, neck + 1)])]))]),
                   tip))
    out.append((RP([(x - w / 2, y - w * 0.3), (x - w / 2, neck + w * 0.8), (x - bw * 1.08, neck + w * 0.2), (x - bw * 1.08, neck - 0.5),
                    (x + bw * 1.08, neck - 0.5), (x + bw * 1.08, neck + w * 0.2), (x + w / 2, neck + w * 0.8),
                    (x + w / 2, y - w * 0.3)], 0.5), case))
    return out


def put_rounds(ic, items, deg=0.0, cx=64.0, cy=64.0):
    t = math.radians(deg)
    for shape, mat in items:
        ic.tube(shape.rot(deg, cx, cy) if deg else shape, mat, axis=(-math.sin(t), math.cos(t)))
    return ic


def _pistol(slide, frame, x_end=0.0):
    g = Gun(14, (98, 94))
    g.trigger(35, 8, 15, 11, frame)
    g.add(RP([(12, 2), (70, 2), (72, 10), (66, 14), (76, 44), (56, 46), (48, 15), (36, 13), (12, 10)], 2.2), frame, 2.4,
          cut=rows(lambda i: L([(53.5 + i * 1.6, 21 + i * 4.2), (66 + i * 1.6, 20 + i * 4.2)], 1.1), range(6)))
    g.add(RP([(55, 44), (77, 41.6), (78, 46), (56, 48.6)], 1.0), frame, 1.4)
    g.add(RP([(5, -11), (72, -11), (74, -8), (73, 4), (5, 4)], 1.8), slide, 2.6,
          cut=rows(lambda i: L([(58 + i * 2.8, -9), (57 + i * 2.8, 2)], 1.1), range(5)) + R(31, -9.6, 14, 6, 0.8))
    return g


def w_glock19():
    g = _pistol("gun", "poly")
    g.tube(E(6.2, -3.4, 2.6), "hole")
    g.add(R(8, -13.4, 4, 3, 0.6) + R(66, -13.6, 5, 3.2, 0.6), "iron", 1)
    return g.add(R(14, 5, 16, 1.4) + R(14, 8, 16, 1.4), "black", 0.6, shadow=0.2)


def w_usps_tactical():
    g = _pistol("steel", "black")
    g.box = (108, 100)
    g.supp(-44, 5, 13, -3.4, "black")
    g.add(L([(72, -8), (78, -13)], 4), "iron", 1.4)
    return g.add(R(4, -15, 4, 5, 0.6) + R(64, -15, 5, 5, 0.6), "iron", 1)


def w_mp5k():
    g = Gun(20, (104, 98))
    g.barrel(8, 20, 4)
    g.tube(R(16, -8, 22, 4.4, 1.6), "gun")
    g.mag("curve", 42, 8, 26, 8, 8)
    g.grip(60, 8, 17, "poly", 5, 8)
    g.trigger(47, 9, 9, 7)
    g.add(RP([(16, -3), (36, -3), (36, 7), (31, 8), (30, 24), (22, 24), (21, 8), (15, 6)], 1.6), "poly", 2.0,
          cut=rows(lambda i: R(20, 11 + i * 3.2, 12, 1.0), range(4)))
    g.add(RP([(35, -7), (69, -7), (74, -4), (74, 8), (62, 10), (36, 9)], 1.8), "gun", 2.2,
          cut=R(43, -4, 11, 3.4, 0.6) + L([(37, 2.4), (72, 2.4)], 0.8))
    g.add(RING(20, -9.6, 3.2, 1.6), "iron", 1)
    g.add(R(63, -11, 6, 5, 1), "iron", 1.2)
    return g.rivets([(66, 5), (39.5, 6)], 1.2)


def w_mp5sd():
    g = Gun(23, (110, 104))
    g.stock("wire", 70, 1, "poly", 20, 16)
    g.mag("curve", 47, 8, 27, 8, 9, "iron")
    g.grip(63, 7, 16, "poly", 5, 8)
    g.trigger(51, 8, 9, 7)
    g.supp(4, 40, 13.6, 0.6, "black")
    g.guard(22, 42, -5, 9.6, "round", "poly")
    g.add(RP([(40, -7), (70, -7), (74, -3), (74, 7), (64, 9.6), (41, 9)], 1.6), "gun", 2.2,
          cut=R(47, -4, 11, 3.4, 0.6) + L([(42, 2.6), (72, 2.6)], 0.8))
    g.add(RING(30, -9.4, 3.4, 1.7), "steel", 1)
    return g.add(R(64, -11, 6, 5, 0.8), "iron", 1)


def w_ump45():
    g = Gun(24)
    g.barrel(4, 18, 4.4)
    g.stock("frame", 72, 0, "poly", 27, 16)
    g.mag("straight", 41, 8, 29, 8.4, 1.4, "steel")
    g.grip(63, 8, 15, "poly", 4.6, 7.4)
    g.trigger(50, 9, 9, 7)
    g.add(RP([(12, -5), (18, -7.6), (73, -7.6), (75, 7), (60, 10), (47, 10), (46, 13), (35, 13), (34, 9), (14, 7)], 1.6), "poly", 2.2,
          cut=R(38, -4.4, 11, 3.4, 0.6) + R(16, 0, 15, 1.1) + R(16, 3.2, 15, 1.1) + L([(35, 2), (72, 2)], 0.7))
    g.teeth(20, 68, -7.6)
    g.foregrip(22, 7, 10)
    g.add(R(18, -11.6, 3, 4.4, 0.5) + R(64, -11.6, 4, 4.4, 0.5), "iron", 1)
    return g.rivets([(56, 6), (70, 4)], 1.1)


def w_kriss_vector():
    g = Gun(22, (106, 100))
    g.barrel(6, 26, 4.6, 7)
    g.muzzle("flash", 2, 7)
    g.mag("straight", 41, 18, 27, 7.6, -1.6, "gun")
    g.add(RP([(76, -4), (100, -5), (101, 14), (96, 15), (95, 1), (76, 2)], 1.2), "poly", 1.6)
    g.grip(66, 10, 17, "poly", 4.8, 7.6)
    g.trigger(50, 12, 11, 7)
    g.add(RP([(22, -8), (78, -8), (79, 6), (72, 12), (50, 12), (47, 25), (34, 25), (32, 14), (22, 12)], 1.8), "gun", 2.4,
          cut=L([(33, 13), (44, -2), (70, -2)], 1.2) + R(50, 2, 12, 3.4, 0.6) + L([(35, 21), (46, 21)], 0.9))
    g.add(P((24, -6), (40, -6), (31, 9), (24, 9)), "poly", 1.4, cut=rows(lambda i: R(24, -3 + i * 3.4, 9, 1), range(3)))
    g.teeth(24, 74, -8)
    g.holo(46, -9.4, w=14, h=11)
    return g.foregrip(27, 12, 10)


def w_pp19_bizon():
    g = Gun(24)
    g.barrel(6, 26, 3.8)
    g.muzzle("slant", 4)
    g.post(13, -1, 6.4)
    g.stock("frame", 71, 0, "gun", 23, 14)
    g.grip(62, 8, 15, "leather", 4.6, 7)
    g.trigger(51, 9, 9, 6)
    # 枪管下方的螺旋弹筒是识别点，画得比实物粗
    g.tube(R(12, 7.6, 39, 13.4, 3.4), "steel", cut=rows(lambda i: L([(18 + i * 5.4, 6), (15.6 + i * 5.4, 23)], 1.2), range(6)))
    g.add(R(9.6, 9, 4.4, 10.6, 1.4), "gun", 1.4)
    g.guard(20, 42, -6.4, 7, "smooth", "leather")
    g.add(RP([(41, -7), (68, -7), (72, -2), (72, 8.4), (42, 8.4)], 1.6), "gun", 2.2,
          cut=R(48, -4, 11, 3, 0.6) + L([(43, 3), (70, 3)], 0.8))
    g.add(R(38, -10, 5, 4, 0.8), "iron", 1)
    return g.rivets([(66, 4.6)], 1.1)


def w_fn_p90():
    g = Gun(20, (106, 96))
    g.barrel(-6, 14, 5, 2)
    g.muzzle("flash", -9, 2)
    body = RP([(8, -6), (88, -6), (92, -2), (92, 20), (86, 24), (62, 24), (55, 16), (47, 28), (36, 28), (33, 17), (22, 21),
               (13, 18), (8, 8)], 3.2)
    holes = RP([(24, 7), (33, 6), (35, 12), (26, 16)], 2) + RP([(42, 7), (53, 7), (50, 13), (45, 20), (41, 19)], 2)
    g.add(body - holes, "poly", 3.0, cut=L([(58, 6), (88, 6)], 1.0) + L([(88, 0), (88, 20)], 1.0) + R(64, 11, 16, 5, 1))
    g.add(R(27, -12.4, 58, 7.4, 1.4), "hole", 1.6)
    for i in range(11):      # 半透明顶置弹匣里横躺的子弹
        g.tube(R(30.4 + i * 4.7, -11.4, 3.6, 5.6, 1.4), "brass", shadow=0.3)
    g.add(R(80, -12.4, 8, 8, 1.4), "gun", 1.6)
    g.add(RP([(16, -14), (30, -14), (33, -6), (13, -6)], 1.2), "gun", 1.6)
    return g.dot(19, -13)


def w_akm():
    g = Gun(27)
    g.barrel(4, 34, 3.2)
    g.muzzle("slant", 1)
    g.post(10, -1, 6.6)
    g.barrel(20, 40, 3.0, -4.4)
    g.stock("fixed", 71, 0.4, "wood", 29, 13)
    g.mag("curve", 50, 6, 27, 8, 12, "iron")
    g.grip(68, 7, 13, "wood", 5, 6)
    g.trigger(56, 7, 9, 6)
    g.guard(22, 43, -6.4, 0, "smooth", "wood")
    g.guard(21, 43, -1.6, 6.6, "smooth", "wood")
    g.add(RP([(42, -4), (46, -7), (69, -7), (74, -2), (74, 6.6), (42, 6.6)], 1.4), "gun", 2.0,
          cut=R(52, -3.6, 12, 2.8, 0.5) + L([(44, 1.6), (72, 1.6)], 0.8))
    g.add(P((38, -7), (48, -7), (48, -9.4), (40, -8.6)), "iron", 1)
    return g.rivets([(47, 4.2), (67, 4.2)], 1.0)


def w_m4a1():
    g = Gun(27)
    g.barrel(4, 30, 3.2)
    g.muzzle("flash", 0)
    g.stock("m4", 70, -1, "poly", 28, 13)
    g.mag("curve", 52.6, 9, 20, 7.4, 4.4, "iron")
    g.grip(67, 7, 14, "poly", 5, 6.2)
    g.trigger(57.4, 7.4, 8, 6)
    # 下挂榴弹发射器是 SOPMOD 的识别点
    g.tube(R(15, 5.6, 28, 9, 1.6), "iron", cut=R(18, 4, 1.0, 12) + R(31, 4, 1.0, 12) + rows(lambda i: R(33 + i * 2.2, 4, 0.8, 12), range(4)))
    g.trigger(42, 9, 6, 7)
    g.post(22, -3, 7)
    g.guard(26, 46, -5, 5, "round", "poly")
    g.ar_body()
    return g.dot(52, -6.6)


def w_hk416():
    g = Gun(27)
    g.stock("m4", 70, -1, "tan", 28, 13)
    g.mag("curve", 52.6, 9, 21, 7.4, 4.4, "tan")
    g.grip(67, 7, 14, "tan", 5, 6.2)
    g.trigger(57.4, 7.4, 8, 6)
    g.supp(-10, 15, 8.4)
    g.foregrip(24, 5, 12, "tan")
    g.guard(14, 46, -5.4, 5.6, "rail")
    g.teeth(15, 45, 6.8, 1.6)
    g.ar_body("iron")
    return g.holo(48, -6.8, w=16, h=11)


def w_scar_h():
    g = Gun(27)
    g.barrel(2, 26, 3.8)
    g.muzzle("ports", -4)
    g.stock("frame", 72, -1, "tan", 28, 15)
    g.add(RP([(78, -6), (92, -6), (92, -2), (78, -2)], 1), "tan", 1.4)
    g.mag("straight", 51, 9, 18, 9, 2.4, "gun")
    g.grip(68, 8, 14, "gun", 5, 6.6)
    g.trigger(57, 8, 9, 6)
    g.post(12, -2, 7)
    g.add(RP([(20, -7), (71, -7), (74, -4), (74, 1.4), (20, 1.4)], 1.2), "tan", 2.0,
          cut=R(49, -4.4, 11, 3, 0.6) + rows(lambda i: R(24 + i * 6, -3.6, 3.6, 2.4, 0.8), range(4)))
    g.add(RP([(24, 1), (74, 1), (74, 6), (69, 9), (58, 9), (57, 12), (45, 12), (44, 7), (24, 6)], 1.2), "tan", 1.8,
          cut=L([(44, 2), (44, 7)], 0.8))
    g.teeth(21, 73, -7, mat="gun")
    g.teeth(25, 42, 7, 1.6)
    g.rivets([(63, 5), (71, 4)], 1.1)
    return g.scope(42, 68, -13.4, 5, 8, 7)


def w_as_val():
    g = Gun(25)
    g.supp(0, 42, 12, 0, "black")
    g.add(R(9, -8.6, 4, 4, 0.6), "iron", 1)
    g.stock("frame", 72, 0, "gun", 26, 13)
    g.mag("curve", 51, 6, 19, 8.4, 5, "poly")
    g.grip(66, 7, 14, "wood", 5, 6.6)
    g.trigger(55, 7, 9, 6)
    g.guard(30, 46, -4.6, 7, "smooth", "poly")
    g.add(RP([(44, -6.4), (68, -6.4), (74, -2), (74, 7), (44, 7)], 1.6), "gun", 2.0,
          cut=R(52, -3.4, 11, 2.8, 0.5) + L([(46, 2), (72, 2)], 0.8))
    return g.scope(44, 72, -14, 5, 7, 8, lens="visor")


def w_mk14_ebr():
    g = Gun(30, (112, 106))
    g.barrel(2, 34, 3.4)
    g.muzzle("ports", -8)
    g.stock("m4", 76, 1, "iron", 30, 14)
    g.mag("straight", 56, 8, 19, 9.4, 2.6, "gun")
    g.grip(74, 9, 14, "black", 5, 6.4)
    g.trigger(62, 9, 9, 6)
    g.bipod(24, 5, 20, 6)
    g.guard(18, 50, -4, 6.4, "vent", "steel")
    g.add(RP([(48, -7), (74, -7), (79, -3), (79, 9), (48, 9)], 1.4), "steel", 2.0, cut=R(56, -4, 12, 3, 0.6) + L([(50, 3), (77, 3)], 0.8))
    g.teeth(20, 50, -4, mat="gun")
    g.rivets([(52, 6), (75, 6)], 1.2, "gun")
    return g.scope(40, 76, -14.6, 5.4, 10, 8)


def w_awm():
    g = Gun(33, (116, 110))
    g.barrel(4, 58, 3.6)
    g.muzzle("ports", -5)
    g.bipod(44, 6, 22, 6)
    g.mag("box", 66, 8, 10, 10, mat="gun")
    g.stock("thumb", 80, 2, "olive", 38, 17)
    g.trigger(74, 8, 10, 6)
    g.add(RP([(40, -1), (82, -2), (84, 8), (76, 10), (46, 8), (40, 5)], 1.6), "olive", 2.2, cut=L([(44, 3.6), (60, 3.6)], 1.0))
    g.tube(R(56, -6, 28, 6, 1.4), "gun", cut=R(64, -5, 11, 3))
    g.add(L([(79, -1), (84, 6)], 2.0) + E(84.6, 7, 2.6), "steel", 1.4)
    return g.scope(48, 88, -13.6, 6, 12, 8.4)


def w_barrett_m82():
    g = Gun(33, (118, 112))
    g.barrel(8, 48, 4.8)
    g.muzzle("brake", -6, 0, "steel")
    g.bipod(50, 7, 26, 7)
    g.mag("box", 73, 10, 17, 13, mat="iron")
    g.grip(92, 9, 16, "poly", 5, 7.4)
    g.trigger(81, 10, 9, 7)
    g.add(RP([(98, -6), (120, -6), (121, 16), (116, 17), (110, 9), (98, 9)], 1.4), "gun", 2.0, cut=R(116.4, -8, 1, 26))
    g.add(RP([(42, -5.6), (100, -7.4), (102, 8), (96, 10.4), (46, 9), (42, 6)], 1.6), "gun", 2.4,
          cut=rows(lambda i: E(49 + i * 6, 1.6, 1.8), range(3)) + R(70, -3.6, 15, 4.6, 0.8) + L([(45, 5.6), (98, 5.6)], 0.8))
    g.teeth(58, 98, -6.8)
    g.add(L([(54, -6), (56, -13), (66, -13), (68, -7)], 2.2), "poly", 1.2)
    return g.scope(66, 104, -15.4, 6.4, 13, 9)


def w_remington870():
    g = Gun(29)
    g.barrel(0, 56, 4.0, -2)
    g.barrel(8, 48, 4.0, 3)
    g.add(E(2.4, -5, 1.4), "brass", 1.4, round=True)
    g.stock("fixed", 73, 2, "wood", 34, 13)
    g.trigger(62, 7, 9, 6)
    g.tube(R(24, -0.6, 21, 8.6, 2.0), "wood", cut=rows(lambda i: R(27 + i * 2.7, 0, 1.0, 8), range(6)))
    return g.add(RP([(50, -5.4), (72, -5.4), (77, -1.4), (77, 7), (70, 8.4), (50, 7.4)], 1.6), "gun", 2.2,
                 cut=R(55, -2, 11, 3.6, 0.6)).rivets([(69, 5), (73, 5)], 0.9)


def w_mossberg590():
    g = Gun(29)
    g.barrel(-2, 56, 4.0, -2.4)
    g.barrel(6, 50, 4.6, 3.2)
    g.add(R(5, -7, 4, 13, 0.8), "iron", 1.2)
    g.stock("fixed", 74, 1.6, "poly", 32, 13)
    g.grip(72, 7, 12, "poly", 6, 7)
    g.trigger(60, 7, 9, 6)
    g.guard(14, 48, -7.4, -0.4, "vent", "iron")
    g.tube(R(20, 0.4, 20, 9, 2.0), "poly", cut=rows(lambda i: R(23 + i * 2.7, 0, 1.0, 10), range(6)))
    g.add(RP([(48, -6.6), (70, -6.6), (77, -2), (77, 7.4), (48, 7.4)], 1.6), "gun", 2.2, cut=R(53, -3, 11, 3.6, 0.6))
    # 机匣侧面的备弹插
    for i in range(4):
        g.tube(R(51 + i * 5, 0.6, 3.8, 9.4, 0.8), "red", decal=[(R(50 + i * 5, 7, 6, 4), "brass")])
    return g.add(R(68, -10.4, 5, 4.6, 0.8), "iron", 1)


def w_benelli_m4():
    g = Gun(27)
    g.barrel(-2, 52, 4.4, -2.6)
    g.barrel(4, 44, 4.8, 3.2)
    g.add(R(8, -6.4, 3.8, 12.4, 0.8), "steel", 1.2)
    g.post(3, -4, 5)
    g.stock("m4", 72, -1, "olive", 28, 14)
    g.grip(68, 7, 16, "olive", 5, 7.4)
    g.trigger(56, 7, 9, 6)
    g.guard(20, 47, -6.4, 8.4, "round", "olive")
    g.add(RP([(45, -6.4), (70, -6.4), (75, -2), (75, 7.6), (45, 7.6)], 1.6), "gun", 2.2,
          cut=R(51, -3, 12, 3.8, 0.6) + L([(47, 3.6), (73, 3.6)], 0.7))
    g.teeth(46, 69, -6.4)
    return g.add(RING(66, -11, 3, 1.8), "steel", 1)


def w_spas12():
    g = Gun(26)
    g.barrel(-4, 50, 4.4, -2.6)
    g.barrel(0, 40, 5, 3.4)
    g.add(R(3, -6, 4, 12.4, 0.8), "iron", 1.2)
    # 折叠到机匣上方的钢托与肩钩
    g.add(L([(74, -4), (69, -11.6), (36, -11.6)], 2.2) + L([(38, -11.6), (30, -9.6), (31, -14)], 2.6), "steel", 1.2)
    g.grip(74, 8, 17, "poly", 7, 8)
    g.trigger(60, 8, 11, 7)
    g.guard(12, 46, -8, 0, "vent", "gun")
    g.add(RP([(14, 0), (47, 0), (47, 9), (42, 11), (18, 10), (14, 7)], 1.8), "poly", 2.2,
          cut=rows(lambda i: R(18 + i * 3.6, 2, 1.4, 7), range(8)))
    return g.add(RP([(45, -8), (72, -8), (79, -3), (79, 9), (45, 9)], 1.8), "gun", 2.4,
                 cut=R(51, -4, 13, 4.4, 0.6) + L([(47, 4.4), (77, 4.4)], 0.8)).rivets([(74, 0)], 1.8)


def w_aa12():
    g = Gun(25)
    g.barrel(-4, 24, 5.4, 0)
    g.muzzle("ports", -8)
    g.mag("drum", 41, 7, 27, mat="gun")
    g.grip(64, 9, 16, "poly", 4.6, 7.4)
    g.trigger(53, 9, 8, 7)
    g.add(RP([(16, -8), (100, -8), (101, 14), (94, 15), (80, 9), (36, 9), (30, 8), (16, 6)], 1.8), "gun", 2.4,
          cut=R(38, -4.6, 13, 4, 0.6) + L([(62, -1), (94, -1)], 1.2) + R(96, -9, 1, 26)
          + rows(lambda i: R(19 + i * 4, -4, 2, 7, 0.8), range(4)))
    g.add(L([(24, -8), (26, -13), (58, -13), (60, -8)], 2.4), "poly", 1.2)
    return g.add(R(10, -10, 4, 7, 0.8), "iron", 1)


def belt(g, pts, w=8.0, n=9):
    """悬挂弹链：沿曲线排开的黄铜弹。"""
    c = curve(pts, step=12)
    seg = np.concatenate([[0], np.cumsum(np.hypot(*np.diff(c, axis=0).T))])
    for i in range(n):
        s = seg[-1] * i / (n - 1)
        x, y = np.interp(s, seg, c[:, 0]), np.interp(s, seg, c[:, 1])
        g.tube(R(x - w / 2, y - 1.35, w, 2.7, 0.8), "brass", shadow=0.4)
        g.add(P((x - w / 2 - 3.4, y), (x - w / 2 + 0.4, y - 1.1), (x - w / 2 + 0.4, y + 1.1)), "copper", 0.8, shadow=0)
    return g


def w_m249():
    g = Gun(26, (112, 106))
    g.barrel(0, 40, 3.8)
    g.muzzle("flash", -5)
    g.barrel(16, 40, 3.0, 5)
    g.bipod(17, 5, 21, 6)
    g.stock("frame", 78, 0, "poly", 28, 14)
    g.add(RP([(44, 9), (66, 9), (67, 27), (43, 27)], 2.0), "olive", 2.4, cut=L([(44, 13.6), (66, 13.6)], 1.0) + R(50, 18, 9, 4.4, 0.6))
    g.grip(74, 8, 15, "poly", 5, 7)
    g.trigger(65, 8, 8, 6)
    g.guard(24, 46, -1.6, 8, "smooth", "poly")
    g.add(RP([(43, -5), (78, -5), (80, 8.6), (43, 8.6)], 1.4), "gun", 2.0, cut=L([(45, 2), (78, 2)], 0.8))
    g.add(RP([(47, -9.6), (68, -9.6), (72, -4.4), (46, -4.4)], 1.2), "iron", 1.6, cut=L([(50, -6.6), (67, -6.6)], 0.8))
    g.add(L([(36, -2), (34, -12), (48, -12)], 2.6), "poly", 1.2)
    return g.post(12, -1, 6.4)


def w_m240b():
    g = Gun(26, (114, 108))
    g.barrel(-4, 40, 4.4)
    g.muzzle("flash", -9)
    g.barrel(14, 44, 4.0, 6)
    g.bipod(15, 6, 24, 7)
    g.stock("solid", 80, 1, "wood", 30, 13)
    g.grip(78, 9, 15, "poly", 5, 7)
    g.trigger(68, 9, 9, 6)
    g.guard(22, 46, -4.6, 2.4, "vent", "iron")
    g.add(RP([(43, -6), (82, -6), (83, 9), (43, 9)], 1.4), "gun", 2.2, cut=L([(46, 4.8), (80, 4.8)], 0.9) + R(64, -2, 14, 3, 0.6))
    g.add(RP([(46, -10.4), (72, -10.4), (77, -5), (45, -5)], 1.2), "iron", 1.6, cut=L([(50, -7.4), (72, -7.4)], 0.8))
    g.add(L([(38, -3), (36, -14), (52, -14)], 2.8), "wood", 1.4)
    belt(g, [(54, 3), (52, 14), (56, 24), (54, 34)], 9, 10)
    return g.post(6, -2, 7)


def w_m134_minigun():
    g = Gun(24, (112, 104))
    for i, y in enumerate((-7.2, 7.2, -2.6, 2.6)):
        g.barrel(0, 52, 3.8, y, "iron" if i < 2 else "steel")
    g.add(R(-1, -10, 4.6, 20, 1.2), "gun", 1.6)
    g.add(R(20, -10.6, 4.6, 21.2, 1.2), "gun", 1.6)
    belt(g, [(66, 8), (62, 20), (68, 32), (62, 42)], 11, 11)
    g.add(RP([(46, -12), (76, -12), (80, -8), (80, 9), (74, 13), (46, 12)], 2.0), "gun", 2.6,
          cut=R(50, -13, 1.2, 26) + R(57, -6, 15, 8, 1.2) + R(75, -13, 1, 26))
    g.tube(R(64, 11, 20, 9, 2.4), "iron", cut=rows(lambda i: R(68 + i * 3, 10, 1, 11), range(4)))
    g.add(L([(80, -5), (99, -9), (101, 5), (80, 6)], 3.0), "iron", 1.4)
    g.tube(R(96, -11, 7, 18, 2.4), "rubber", cut=rows(lambda i: R(95, -7 + i * 3, 9, 1), range(4)))
    g.add(L([(52, -12), (54, -20), (72, -20), (74, -12)], 3.2), "poly", 1.6)
    return g.rivets([(49, -8.6), (49, 8.6), (77.6, -7)], 1.3)


def w_m2_flamethrower():
    g = Gun(0, (106, 104))
    # 双罐背负架
    for x in (66, 88):
        g.tube(R(x, 6, 20, 58, 9), "orange", cut=R(x - 2, 20, 24, 1.4) + R(x - 2, 50, 24, 1.4), decal=[(R(x - 2, 30, 24, 10), "black")])
    g.tube(R(79, -4, 16, 30, 6), "steel", cut=R(78, 4, 18, 1.4))
    g.add(L([(76, 6), (76, 0), (98, 0), (98, 6)], 3), "iron", 1.4)
    g.add(SL([(74, 62), (66, 78), (46, 74), (42, 52)], 4.4), "rubber", 2)
    # 喷枪
    wand = lambda s: s.rot(33, 40, 44)
    g.tube(wand(R(-12, 40, 60, 6, 1.6)), "gun", cut=wand(rows(lambda i: R(0 + i * 4, 38, 1.2, 10), range(4))))
    g.tube(wand(R(-20, 37.6, 12, 10.6, 2)), "iron", cut=wand(R(-17, 36, 1.4, 14) + R(-13, 36, 1.4, 14)))
    g.add(wand(RP([(40, 42), (47, 42), (51, 60), (44, 61)], 1.6)), "poly", 1.8)
    g.add(wand(RP([(10, 44), (16, 44), (16, 58), (10, 58)], 1.6)), "poly", 1.8)
    g.lit(B((-9, 10), (-20, 6), (-26, -8), (-40, -16), (-31, -21), (-36, -34), (-22, -26), (-14, -38), (-8, -20), (2, -22), (1, -6), (6, 2), (-1, 11)),
          "fire", 11)
    return g


def w_m32_gl():
    g = Gun(22, (106, 100))
    g.tube(R(0, -7, 36, 13, 2), "gun", cut=R(4, -9, 1.2, 18) + R(8, -9, 1.2, 18))
    g.tube(E(0.6, -0.5, 1.6, 5.4), "hole")
    g.stock("m4", 74, -3, "poly", 28, 15)
    g.grip(70, 9, 16, "poly", 5, 7.4)
    g.trigger(58, 12, 10, 7)
    g.foregrip(20, 6, 16)
    g.add(RP([(34, -12), (76, -9), (77, 6), (70, 12), (62, 12), (34, 15)], 1.6), "gun", 2.0)
    g.tube(R(38, -15, 24, 33, 4), "steel", axis=(1, 0), cut=rows(lambda y: R(43, y, 16, 2, 1), (-9, -1.6, 6, 13)))
    for y, t in ((-11.4, 4.4), (-3.6, 6.4), (6.0, 6.4), (14, 4.4)):      # 弹巢前端露出的榴弹头
        g.tube(E(38, y, 4, t / 2), "orange", r=3, shadow=0.3)
    g.add(R(40, -19, 24, 4, 1), "gun", 1.2)
    return g.dot(48, -19)


WEAPON = {k[2:]: v for k, v in list(globals().items()) if k.startswith("w_")}


# ============================================================================
# 5. 通用零件
# ============================================================================
def new(w=100, h=100):
    ic = Icon()
    ic.box = (w, h)
    return ic


def mirror(shape, cx=64.0):
    return shape + shape.flip(cx)


def flame(cx, cy, s):
    """火焰外形，高约 2s。"""
    k = s / 50
    return Shape([(1, curve([(cx + x * k, cy + y * k) for x, y in
                             ((2, -54), (12, -30), (24, -12), (24, -28), (36, -2), (33, 24), (17, 43), (0, 48), (-19, 42),
                              (-34, 22), (-31, -2), (-23, -16), (-19, -2), (-9, -16), (-10, -36))], True, 5))])


def heart(cx, cy, s):
    t = np.linspace(0, 2 * math.pi, 64, endpoint=False)
    x = 16 * np.sin(t) ** 3
    y = -(13 * np.cos(t) - 5 * np.cos(2 * t) - 2 * np.cos(3 * t) - np.cos(4 * t))
    return Shape([(1, np.stack([cx + x * s / 16, cy + (y - 2.5) * s / 16], 1))])


def shield(cx, cy, w, h):
    half = [(0, -h), (w * 0.5, -h * 0.84), (w, -h * 0.78), (w * 0.98, h * 0.06), (w * 0.7, h * 0.56), (0, h)]
    return RP([(cx + x, cy + y) for x, y in half] + [(cx - x, cy + y) for x, y in half[-2:0:-1]], h * 0.12)


def wrench(cx, cy, ln, w, deg=0.0):
    s = R(cx - w / 2, cy - ln * 0.36, w, ln * 0.72) + E(cx, cy - ln * 0.36, w * 1.3) + E(cx, cy + ln * 0.38, w * 1.05)
    s -= RP([(cx - w * 0.52, cy - ln * 0.36 - w * 2), (cx + w * 0.52, cy - ln * 0.36 - w * 2),
             (cx + w * 0.52, cy - ln * 0.36), (cx, cy - ln * 0.36 + w * 0.4), (cx - w * 0.52, cy - ln * 0.36)], 0)
    s -= E(cx, cy + ln * 0.38, w * 0.48)
    return s.rot(deg, cx, cy)


def hazard(x, y, w, h, pitch=9.0):
    """斜纹警示带，配合 clip 使用。"""
    n = int((w + h) / pitch) + 2
    return rows(lambda i: P((x + i * pitch - h, y + h), (x + i * pitch - h + pitch / 2, y + h),
                            (x + i * pitch + pitch / 2, y), (x + i * pitch, y)), range(n))


def skull(ic, cx, cy, s, mat="white", eye="hole", bevel=4.0):
    k = s / 50
    q = lambda *p: [(cx + x * k, cy + y * k) for x, y in p]
    head = Shape([(1, curve(q((0, -50), (28, -44), (43, -18), (40, 8), (27, 20), (0, 24), (-27, 20), (-40, 8), (-43, -18), (-28, -44)),
                            True))])
    jaw = RP(q((-24, 12), (24, 12), (23, 40), (16, 48), (-16, 48), (-23, 40)), 5 * k)
    teeth = rows(lambda i: L(q((i, 30), (i, 50)), 2.6 * k, False), (-14, -5, 5, 14))
    ic.add(head + jaw, mat, bevel, cut=teeth + L(q((-24, 24), (-14, 17)), 3 * k) + L(q((24, 24), (14, 17)), 3 * k))
    eyes = Shape([(1, curve(q((-31, -8), (-19, -14), (-7, -6), (-9, 7), (-20, 10), (-30, 4)), True))])
    nose = P(*q((0, 4), (6, 16), (-6, 16)))
    if eye in RAMPS:
        ic.add(mirror(eyes, cx), "hole", 1, shadow=0)
        ic.lit(E(cx - 19 * k, cy - 1 * k, 6 * k) + E(cx + 19 * k, cy - 1 * k, 6 * k), eye, 3)
        return ic.add(nose, "hole", 1, shadow=0)
    return ic.add(mirror(eyes, cx) + nose, eye, 1, shadow=0)


def cloud(ic, puffs, mat="smoke"):
    """连成一片的烟团：整体隆起，再用小一号的亮团压出层次。"""
    ic.tube(rows(lambda p: E(*p), puffs), mat, r=20, height=0.62, shadow=0.35)
    return ic.tube(rows(lambda p: E(p[0] - p[2] * 0.2, p[1] - p[2] * 0.24, p[2] * 0.62), puffs), mat + "hi", r=12, height=0.4, shadow=0)


def strap(ic, x, y, w, h, mat="leather"):
    ic.add(R(x, y, w, h, 1), mat, 1.2)
    return ic.add(R(x - 1.6, y + h * 0.5, w + 3.2, w * 0.9, 0.8) - R(x + 1, y + h * 0.5 + 1.8, w - 2, w * 0.9 - 3.6), "brass", 1)


def vest(w=36.0, h=46.0, neck=11.0, arm=13.0, cx=64.0, cy=62.0):
    half = [(neck, -h), (neck + 13, -h + 1), (neck + 14, -h + 18), (w - 5, -h + 18 + arm), (w, -h + 24 + arm), (w - 1, h), (0, h + 2)]
    left = [(-x, y) for x, y in half[-2::-1]]
    pts = [(cx + x, cy + y) for x, y in half + left + [(-neck + 1, -h + 12), (-4, -h + 18), (4, -h + 18), (neck - 1, -h + 12)]]
    return RP(pts, 3.2)


def pouch(ic, x, y, w, h, mat, flap=0.36):
    ic.add(R(x, y, w, h, 2), mat, 2.2)
    ic.add(R(x - 0.7, y - 1, w + 1.4, h * flap + 1, 1.8), mat, 1.8)
    return ic.add(E(x + w / 2, y + h * flap - 1.6, 1.4), "brass", 1, shadow=0.2)


def molle(x, y, w, n, pitch=6.0):
    return rows(lambda i: R(x, y + i * pitch, w, 1.3), range(n))


def tripod(ic, cx=66, top=78, foot=116, spread=32, mat="iron"):
    for dx in (-spread, spread, 4):
        ic.add(L([(cx, top), (cx + dx, foot)], 5.6), mat, 2)
        ic.add(R(cx + dx - 6, foot - 1, 12, 5, 1.6), "gun", 1.4)
    ic.tube(R(cx - 6, top - 14, 12, 26, 2), "steel", cut=R(cx - 8, top - 2, 16, 1.6))
    return ic.add(R(cx - 13, top + 4, 26, 7, 2), "gun", 1.8)


def can(ic, x, y, w, h, mat, band=None, ribs=(), top="steel"):
    """竖放圆柱罐，带椭圆顶盖。"""
    deco = [(R(x - 2, y + h * band[0], w + 4, h * band[1]), band[2])] if band else []
    ic.tube(R(x, y, w, h, 2) + E(x + w / 2, y + h, w / 2, w * 0.13), mat, axis=(0, 1), decal=deco,
            cut=rows(lambda t: ARC(x + w / 2, y + h * t, w / 2, 0, 180, 1.6, w * 0.13), ribs) if ribs else None)
    ic.add(E(x + w / 2, y, w / 2, w * 0.15), top, 1.6, shadow=0.3)
    return ic.add(E(x + w / 2, y + 0.6, w * 0.36, w * 0.09), "gun", 1, shadow=0)


def fuze(ic, cx, y, s=1.0, lever=1, mat="steel"):
    """手雷引信、保险握片和拉环；y 为弹体顶部。"""
    q = lambda *p: [(cx + a * s * lever, y + b * s) for a, b in p]
    ic.tube(RP(q((-7, 3), (-7, -9), (7, -9), (7, 3)), 1.4), "iron", cut=R(cx - 9 * s, y - 3 * s, 18 * s, 1.4))
    ic.add(RP(q((-9, -16), (12, -16), (25, 4), (29, 30), (24.4, 31), (19, 6), (9, -9), (-9, -9)), 1.6), mat, 1.6)
    return ic.add(RING(cx - 15 * s * lever, y - 7 * s, 7 * s, 2.4 * s), "brass", 1)


def waves(ic, cx, cy, rs, a0, a1, w=4.0, mat="brass", **kw):
    for r in rs:
        (ic.lit if mat in RAMPS else ic.add)(ARC(cx, cy, r, a0, a1, w), mat, 2, **kw)
    return ic


def chevrons(ic, cx, y, w, n, step, mat="brass", t=6.0, up=True):
    k = 1 if up else -1
    for i in range(n):
        yy = y + i * step
        (ic.lit if mat in RAMPS else ic.add)(
            P((cx, yy), (cx + w, yy + w * 0.62 * k), (cx + w, yy + (w * 0.62 + t) * k), (cx, yy + t * k),
              (cx - w, yy + (w * 0.62 + t) * k), (cx - w, yy + w * 0.62 * k)), mat, 2)
    return ic


def badge_plus(ic, cx, cy, r=13.0):
    ic.add(E(cx, cy, r + 3), "gun", 2)
    ic.add(E(cx, cy, r), "green", 2)
    return ic.add(CROSS(cx, cy, r * 0.62, r * 0.4), "white", 1.2, shadow=0.3)


# ============================================================================
# 6. 工事
# ============================================================================
def i_fort_ammo_box():
    ic = new(104, 96)
    ic.add(P((30, 34), (110, 34), (118, 8), (40, 8)), "olive", 3, cut=L([(42, 14), (113, 14)], 1.4) + L([(36, 28), (112, 28)], 1.4))
    for i in range(7):
        put_rounds(ic, cartridge(33 + i * 11, 62, 36, 9.4))
    ic.add(R(22, 46, 88, 62, 4), "olive", 3.4, cut=R(28, 54, 76, 1.8) + R(28, 100, 76, 1.8),
           decal=[(R(20, 66, 92, 9), "yellow")])
    ic.add(R(56, 42, 20, 26, 2), "iron", 2, cut=R(60, 48, 12, 2) + R(60, 53, 12, 2))
    for x in (17, 107):
        ic.tube(R(x, 58, 8, 26, 3), "iron")
    ic.add(P((52, 82), (66, 76), (80, 82), (80, 88), (66, 82), (52, 88)), "yellow", 1, shadow=0.2)
    return ic.add(P((52, 91), (66, 85), (80, 91), (80, 97), (66, 91), (52, 97)), "yellow", 1, shadow=0.2)


def i_fort_claymore():
    ic = new(106, 92)
    for x, d in ((34, -1), (94, 1)):
        ic.add(L([(x, 74), (x - 9, 112)], 4) + L([(x, 74), (x + 9, 112)], 4), "iron", 1.4)
    top = curve([(12, 44), (38, 33), (64, 29), (90, 33), (116, 44)])
    bot = curve([(112, 84), (90, 74), (64, 70), (38, 74), (16, 84)])
    body = Shape([(1, np.vstack([top, bot]))])
    balls = rows(lambda k: E(20 + k[0] * 8 + (k[1] % 2) * 4, 47 + k[1] * 7 + ((20 + k[0] * 8 - 64) / 52) ** 2 * 13, 2.2),
                 [(i, j) for i in range(12) for j in range(4)])
    ic.add(body, "olive", 5, cut=balls, depth=0.9)
    ic.add(R(56, 18, 16, 12, 2) - R(60, 21, 8, 5), "gun", 1.6)
    for x in (30, 98):
        ic.tube(R(x - 3.4, 20, 6.8, 18, 1.4), "steel")
    ic.add(SL([(30, 20), (24, 6), (6, 10), (8, 30)], 2.6), "red", 1)
    return ic.lit(E(98, 18, 4), "laser", 3)


def i_fort_floodlight():
    ic = new(104, 106)
    tripod(ic, 70, 84, 118, 26)
    ic.tube(R(66, 44, 8, 42), "steel")
    for x, y, s in ((38, 34, 1.0), (96, 34, 1.0)):
        ic.add(R(x - 28, y - 25, 56, 50, 5), "yellow", 4)
        ic.add(R(x - 22, y - 19, 44, 38, 3), "hole", 2, shadow=0)
        ic.lit(R(x - 20, y - 17, 40, 34, 3), "lamp", 14)
        ic.add(rows(lambda i: R(x - 21 + i * 10.4, y - 18, 1.6, 36), range(1, 4)) + R(x - 21, y - 0.8, 42, 1.6), "gun", 0.8, shadow=0)
    return ic.rivets([(13, 12), (63, 12), (71, 12), (121, 12), (13, 56), (63, 56), (71, 56), (121, 56)], 2)


def i_fort_fuel_barrel_trap():
    ic = new(100, 106)
    can(ic, 34, 26, 62, 82, "red", ribs=(0.3, 0.68), top="rust")
    ic.add(E(52, 25, 6, 2.4), "steel", 1, shadow=0)
    ic.add(REG(65, 68, 23, 4), "hole", 1.6, shadow=0.3)
    ic.add(REG(65, 68, 20.4, 4), "yellow", 1.4, shadow=0)
    ic.add(flame(65, 68, 11.6), "hole", 1, shadow=0)
    # 绑在桶侧的起爆器
    ic.add(R(84, 62, 28, 34, 3), "gun", 2.4, cut=R(88, 80, 20, 1.6) + R(88, 85, 20, 1.6))
    ic.lit(E(98, 71, 4.4), "laser", 3)
    ic.add(SL([(98, 62), (102, 40), (86, 24), (64, 18), (54, 24)], 2.8), "yellow", 1)
    ic.add(SL([(90, 62), (92, 46), (78, 32), (60, 27)], 2.8), "gun", 1)
    ic.lit(flame(30, 100, 14), "fire", 6)
    return ic


def i_fort_portable_generator():
    ic = new(106, 96)
    for x in (30, 98):
        ic.add(E(x, 108, 11), "rubber", 3)
        ic.add(E(x, 108, 5), "steel", 2)
    ic.add(R(20, 58, 88, 42, 4), "gun", 3)
    ic.tube(R(24, 26, 80, 30, 7), "orange", r=16)
    ic.tube(R(40, 18, 14, 9, 2), "black")
    ic.add(R(26, 62, 38, 32, 3), "steel", 2, cut=rows(lambda i: R(28, 66 + i * 4.6, 34, 2.2), range(6)))
    ic.add(R(70, 62, 34, 32, 3), "poly", 2)
    ic.add(R(75, 67, 11, 10, 2) + R(89, 67, 11, 10, 2), "hole", 1, shadow=0)
    ic.lit(E(95, 87, 3.4), "nvg", 3)
    ic.add(R(75, 84, 13, 5, 1), "red", 1, shadow=0.2)
    ic.add(R(12, 14, 104, 92, 9) - R(18, 20, 92, 80, 5), "iron", 2.6)
    ic.lit(BOLT(77, 41, 27), "amber", 4)
    return ic


def i_fort_turret_emp():
    ic = new(100, 108)
    ic.add(RP([(24, 116), (34, 98), (94, 98), (104, 116)], 3), "gun", 3, cut=R(30, 107, 68, 1.6))
    ic.tube(R(50, 50, 28, 50), "iron", r=20)
    for i in range(6):
        ic.tube(R(45, 53 + i * 7.6, 38, 5.4, 2.7), "copper", r=5)
    ic.tube(E(64, 40, 28, 9.5), "steel", r=12)
    ic.tube(E(64, 26, 13), "steel", r=13)
    for pts in ([(50, 22), (40, 12), (34, 20), (18, 8), (14, 20)], [(78, 22), (88, 10), (94, 20), (108, 6), (114, 22)],
                [(38, 42), (24, 48), (28, 58), (12, 62), (16, 76)], [(90, 42), (106, 50), (100, 60), (116, 66), (110, 78)]):
        ic.lit(L(pts, 2.8), "arc", 1.6)
    return ic.rivets([(38, 111), (64, 111), (90, 111)], 2)


def turret_base():
    ic = new(108, 102)
    return tripod(ic, 72, 80, 116, 30)


def up(shape, deg=12.0):
    """炮塔朝左上抬头。"""
    return shape.rot(deg, 72, 52)


def i_fort_turret_mg():
    ic = turret_base()
    ic.tube(up(R(4, 47, 50, 6)), "gun")
    ic.tube(up(R(22, 44, 32, 12, 3)), "iron", cut=up(rows(lambda i: R(25 + i * 5, 42, 2, 16), range(6))))
    ic.tube(up(R(0, 45, 9, 10, 2)), "steel")
    ic.add(R(80, 58, 30, 26, 3), "olive", 2.6, cut=R(83, 65, 24, 1.6))
    belt(ic, [(76, 54), (84, 48), (92, 52), (94, 60)], 7, 6)
    ic.add(up(RP([(50, 36), (92, 36), (98, 42), (98, 62), (50, 64)], 3)), "steel", 3, cut=up(R(58, 44, 20, 1.8) + R(58, 50, 20, 1.8)))
    ic.add(up(R(56, 24, 18, 13, 2.4)), "gun", 2)
    return ic.lit(up(E(58, 30.4, 4)), "laser", 3)


def i_fort_turret_shotgun():
    ic = turret_base()
    for y in (39, 53):
        ic.tube(up(R(12, y, 46, 12, 1)), "gun")
        ic.tube(up(R(8, y - 1.6, 10, 15.2, 2)), "steel")
        ic.tube(up(E(8.4, y + 6, 2.4, 4.6)), "hole", shadow=0)
    ic.add(up(RP([(46, 30), (92, 30), (100, 38), (100, 66), (46, 70)], 3)), "orange", 3.4,
           cut=up(R(52, 50, 40, 1.8)), decal=[(up(hazard(46, 56, 54, 14)), "black")])
    for i in range(4):
        ic.tube(up(R(58 + i * 9, 14, 7.4, 17, 1.4)), "red", decal=[(up(R(56 + i * 9, 25, 12, 8)), "brass")])
    return ic.lit(up(E(54, 40, 4.4)), "laser", 3)


def i_fort_turret_gatling():
    ic = turret_base()
    for y, m in ((37.5, "iron"), (60, "iron"), (43, "steel"), (54.6, "steel"), (48.8, "steel")):
        ic.tube(up(R(0, y - 2.7, 60, 5.4)), m)
    ic.add(up(R(-2, 33, 6, 32, 2)), "gun", 2)
    ic.add(up(R(24, 32, 6, 34, 2)), "gun", 2)
    ic.add(E(98, 68, 21), "olive", 4, cut=RING(98, 68, 12, 1.8))
    ic.rivets([(98, 68)], 4)
    belt(ic, [(72, 62), (80, 72), (88, 66)], 8, 5)
    ic.add(up(RP([(50, 28), (90, 28), (98, 36), (98, 64), (50, 70)], 3)), "gun", 3.4, cut=up(R(56, 40, 26, 2) + R(56, 46, 26, 2) + R(56, 52, 26, 2)))
    ic.add(up(R(58, 14, 22, 15, 3)), "steel", 2)
    return ic.lit(up(E(62, 21.4, 4.6)), "laser", 3)


def i_fort_turret_flamer():
    ic = turret_base()
    for x in (88, 104):
        ic.tube(R(x - 8, 28, 16, 48, 7), "red", cut=R(x - 9, 40, 18, 1.8))
    ic.add(SL([(96, 26), (88, 14), (74, 20), (74, 34)], 4), "copper", 2)
    ic.tube(up(R(26, 45, 28, 10, 2)), "gun", cut=up(rows(lambda i: R(29 + i * 5, 44, 2, 12), range(5))))
    ic.tube(up(P((18, 41), (30, 45), (30, 55), (18, 59))), "steel")
    ic.add(up(RP([(50, 34), (84, 34), (90, 40), (90, 62), (50, 66)], 3)), "iron", 3, cut=up(R(56, 48, 24, 1.8)))
    ic.lit(B((18, 38), (6, 32), (-6, 36), (-20, 20), (-16, 6), (-28, -4), (-8, -4), (-6, -18), (8, -4), (16, -12), (16, 4), (26, 10), (24, 26)), "fire", 13)
    return ic


def i_fort_wall_riot():
    ic = new(104, 100)
    for x in (24, 92):
        ic.add(P((x, 70), (x + 12, 70), (x + 22 if x > 60 else x + 12, 118), (x if x > 60 else x - 10, 118)), "gun", 2.4)
    for i in range(3):
        x = 14 + i * 34
        cut = L([(x + 4, 68), (x + 28, 68)], 1.6)
        ic.add(R(x, 14, 33, 90, 2.4), "steel", 3.4, cut=cut, decal=[(hazard(x, 82, 33, 15), "black")] if i != 1 else
               [(hazard(x + 7, 82, 33, 15), "black")])
        ic.rivets([(x + 5.6, 20), (x + 27.4, 20), (x + 5.6, 76), (x + 27.4, 76)], 2.2)
        if i == 1:
            ic.add(R(x + 4, 32, 25, 15, 2), "iron", 1.6)
            ic.add(R(x + 7, 35.6, 19, 7.6, 1), "lens", 4, shadow=0)
    ic.add(R(10, 54, 108, 9, 2), "iron", 2)
    return ic.rivets([(20, 58.4), (47, 58.4), (81, 58.4), (108, 58.4)], 1.9)


def i_fort_wire_barricade():
    ic = new(108, 88)
    for x in (24, 104):
        ic.add(L([(x - 14, 112), (x + 12, 38)], 7.4), "wood", 2.4)
        ic.add(L([(x + 14, 112), (x - 12, 38)], 7.4), "wood", 2.4)
    ic.tube(R(10, 70, 108, 7, 3), "wood")
    for i in range(6):
        cx = 30 + i * 13.6
        ic.add(RING(cx, 73, 17, 2.8, 27), "steel", 1.2, shadow=0.35)
        for a in (-68, -20, 30, 80, 200, 250):
            t = math.radians(a)
            px, py = cx + 17 * math.cos(t), 73 + 27 * math.sin(t)
            ic.add(L([(px - 4, py - 3), (px + 4, py + 3)], 1.7) + L([(px - 4, py + 3), (px + 4, py - 3)], 1.7), "steel", 0.8, shadow=0)
    return ic


# ============================================================================
# 7. 护甲
# ============================================================================
def helmet(ic, cx, cy, r, mat, visor=None, rim="gun"):
    """正面头盔：盔壳、下缘、夜视支架位；visor 为面罩材质。"""
    ic.add(R(cx - r * 0.92, cy - r * 0.1, r * 1.84, r * 0.74, r * 0.3), "hole", 2)
    dome = Shape([(1, curve([(cx - r, cy + r * 0.34), (cx - r * 0.98, cy - r * 0.3), (cx - r * 0.6, cy - r * 0.86), (cx, cy - r),
                             (cx + r * 0.6, cy - r * 0.86), (cx + r * 0.98, cy - r * 0.3), (cx + r, cy + r * 0.34),
                             (cx + r * 0.72, cy + r * 0.26), (cx + r * 0.6, cy + r * 0.02), (cx, cy - r * 0.08),
                             (cx - r * 0.6, cy + r * 0.02), (cx - r * 0.72, cy + r * 0.26)], True))])
    ic.tube(dome, mat, r=r * 0.62)
    if visor:
        ic.lit(RP([(cx - r * 0.86, cy - r * 0.02), (cx + r * 0.86, cy - r * 0.02), (cx + r * 0.7, cy + r * 0.86),
                   (cx - r * 0.7, cy + r * 0.86)], r * 0.24), visor, 9, shadow=0.4)
    ic.add(R(cx - r * 0.2, cy - r * 0.44, r * 0.4, r * 0.3, 1), rim, 1.4)
    return ic


def i_armor_police_vest():
    ic = new(84, 98)
    ic.add(vest(33, 44, 10, 14), "navy", 5, cut=L([(64, 38), (64, 106)], 1.6))
    ic.add(R(38, 60, 52, 13, 1), "white", 1, shadow=0.2)
    ic.add(R(40, 62.4, 48, 8.2, 1), "navy", 0.8, shadow=0)
    ic.add(shield(48, 48, 6, 7), "gold", 1.6, shadow=0.4)
    pouch(ic, 40, 82, 18, 18, "navy")
    pouch(ic, 70, 82, 18, 18, "navy")
    ic.add(R(78, 38, 7, 16, 1.6), "black", 1.4)
    return ic.add(L([(81, 38), (81, 28)], 2), "black", 1)


def i_armor_kevlar_ii():
    ic = new(92, 108)
    ic.add(vest(36, 38, 11, 11, 64, 82), "dark", 5, cut=molle(36, 78, 56, 6))
    ic.add(R(28, 88, 72, 8, 2), "black", 1.8)
    ic.add(R(56, 86, 16, 12, 2), "steel", 1.6)
    helmet(ic, 64, 32, 27, "gun", "lens")
    return ic.rivets([(41, 26), (87, 26)], 2.4)


def i_armor_iotv_iii():
    ic = new(100, 108)
    for x in (20, 90):       # 护肩
        ic.add(RP([(x, 26), (x + 18, 22), (x + 20, 52), (x + 9, 58), (x - 2, 52)], 4), "canvas", 4, cut=molle(x + 2, 34, 14, 3))
    ic.add(RP([(46, 98), (82, 98), (76, 122), (52, 122)], 4), "canvas", 3.4, cut=L([(56, 110), (72, 110)], 1.4))
    ic.add(vest(38, 42, 11, 12, 64, 60), "canvas", 5.5)
    ic.add(RP([(42, 38), (86, 38), (90, 46), (90, 68), (38, 68), (38, 46)], 3), "canvas", 3, cut=molle(42, 45, 44, 4))
    for i in range(3):
        pouch(ic, 33 + i * 21.4, 74, 19, 25, "canvas")
    return ic.add(R(48, 24, 32, 8, 3), "canvas", 2.6)


def i_armor_crye_cpc_iv():
    ic = new(96, 110)
    camo = [(B((36, 70), (48, 64), (58, 74), (44, 80)), (74, 82, 48)), (B((74, 60), (92, 64), (88, 76), (76, 72)), (74, 82, 48)),
            (B((40, 100), (54, 94), (60, 106), (46, 112)), (138, 122, 78)), (B((78, 96), (96, 90), (94, 106)), (74, 82, 48))]
    ic.add(vest(35, 38, 11, 13, 64, 84), "cloth", 5, decal=camo)
    for i in range(3):       # 前排弹匣露出一截
        x = 35 + i * 20.4
        ic.add(R(x + 3, 72, 12, 16, 1.6), "gun", 1.6, cut=R(x + 5, 75, 8, 1.4))
        ic.add(R(x, 82, 18, 28, 2), "cloth", 2.4, cut=R(x + 2, 92, 14, 1.4), decal=camo)
    ic.add(SL([(94, 58), (98, 44), (86, 34)], 2.4), "black", 1)
    helmet(ic, 64, 31, 27, "olive")
    ic.tube(R(33, 26, 9, 20, 4) + R(86, 26, 9, 20, 4), "black")
    ic.lit(E(54, 13, 5.4) + E(74, 13, 5.4), "nvg", 4)
    return ic.add(RING(54, 13, 6.4, 2.6) + RING(74, 13, 6.4, 2.6) + R(60, 11, 8, 4), "black", 1.2, shadow=0.2)


def i_armor_eod_juggernaut_v():
    ic = new(104, 110)
    for s in (1, -1):        # 巨型护臂
        q = lambda shp: shp if s == 1 else shp.flip()
        ic.add(q(RP([(12, 58), (32, 46), (42, 56), (38, 104), (20, 108), (10, 96)], 7)), "olive", 7,
               cut=q(L([(13, 80), (39, 80)], 2) + L([(12, 92), (39, 92)], 2)))
    ic.add(RP([(30, 50), (98, 50), (102, 76), (96, 120), (32, 120), (26, 76)], 7), "olive", 6)
    for y, h in ((62, 22), (87, 15), (105, 12)):
        ic.add(RP([(37, y), (91, y), (89, y + h), (39, y + h)], 3), "iron", 3.4)
    ic.rivets([(43, 68), (85, 68), (43, 78), (85, 78), (44, 94), (84, 94)], 2.2)
    ic.add(RP([(26, 44), (102, 44), (94, 62), (34, 62)], 6), "olive", 5)
    ic.tube(E(64, 31, 25, 27), "olive", r=22)
    ic.lit(RP([(43, 26), (85, 26), (82, 46), (74, 51), (54, 51), (46, 46)], 6), "visor", 9, shadow=0.5)
    ic.add(RP([(39, 20), (89, 20), (87, 27), (41, 27)], 2), "iron", 2)
    return ic.add(R(56, 5, 16, 6, 2), "yellow", 1.8)


# ============================================================================
# 8. 投掷物与消耗品
# ============================================================================
def i_throwable_frag_grenade():
    ic = new(92, 104)
    ic.tube(E(62, 78, 33, 35), "olive", r=34, cut=R(26, 66, 72, 2.2),
            decal=[(R(20, 55, 90, 6), "yellow")])
    return fuze(ic, 62, 44, 1.3)


def i_consumable_frag_grenade():
    return i_throwable_frag_grenade()


def i_throwable_flashbang():
    ic = new(92, 108)
    ic.tube(R(44, 40, 38, 66), "steel", axis=(0, 1))
    holes = [(44 + 38 * u, 52 + v * 14) for v in range(4) for u in ((0.16, 0.5, 0.84) if v % 2 == 0 else (0.32, 0.68))]
    for x, y in holes:
        ic.add(E(x, y, 3.0 + 1.2 * (1 - abs(x - 63) / 20), 4.4), "hole", 1, shadow=0)
    ic.add(R(39, 102, 48, 11, 2.4), "gun", 2.6, cut=L([(52, 100), (52, 115)], 1.4) + L([(74, 100), (74, 115)], 1.4))
    ic.add(R(39, 32, 48, 11, 2.4), "gun", 2.6, cut=L([(52, 30), (52, 45)], 1.4) + L([(74, 30), (74, 45)], 1.4))
    fuze(ic, 63, 31, 1.15)
    return ic.lit(STAR(28, 74, 17, 0.2, 4, 0) + STAR(28, 74, 10, 0.3, 4, 45), "lamp", 5)


def i_throwable_smoke_grenade():
    ic = new(104, 106)
    cloud(ic, [(22, 44, 15), (36, 24, 17), (12, 22, 13), (54, 10, 14), (2, 42, 11), (26, 4, 12), (12, 62, 9)])
    ic.tube(R(44, 40, 40, 72, 3), "olive", axis=(0, 1), decal=[(R(40, 56, 50, 12), "green")], cut=R(42, 48, 44, 1.8) + R(42, 100, 44, 1.8))
    ic.add(R(42, 34, 44, 8, 2), "iron", 2)
    fuze(ic, 64, 33, 1.15)
    return ic


def i_throwable_molotov():
    ic = new(84, 110)
    ic.add(RP([(56, 40), (56, 26), (72, 26), (72, 40), (82, 56), (86, 66), (86, 110), (82, 114), (46, 114), (42, 110), (42, 66), (46, 56)], 4),
           "green", 7)
    ic.lit(RP([(45, 70), (83, 70), (83, 108), (80, 111), (48, 111), (45, 108)], 4), "amber", 12)
    ic.add(R(46, 80, 36, 22, 1), "paper", 1, shadow=0.2)
    ic.add(flame(64, 91, 8.6), "red", 1.2, shadow=0)
    ic.add(R(48, 60, 3, 46, 1.5), "white", 1, shadow=0)
    ic.add(RP([(54, 34), (74, 34), (76, 24), (72, 14), (58, 14), (52, 24)], 3), "paper", 3, cut=L([(56, 28), (72, 25)], 1.4))
    return ic.lit(flame(66, 0, 22), "fire", 10)


def i_throwable_cryo_grenade():
    ic = new(94, 106)
    ic.tube(R(42, 42, 42, 66, 6), "steel", axis=(0, 1))
    ic.lit(R(49, 54, 28, 42, 4), "ice", 12)
    snow = rows(lambda a: L([(63, 75), (63 + 11 * math.cos(math.radians(a)), 75 + 11 * math.sin(math.radians(a)))], 2.2), range(30, 390, 60))
    ic.add(snow, "white", 1, shadow=0)
    ic.add(R(38, 36, 50, 10, 3), "cyan", 2.4)
    ic.add(R(38, 102, 50, 10, 3), "cyan", 2.4)
    for x, h in ((40, 11), (48, 7), (57, 13), (67, 6), (76, 12), (85, 8)):
        ic.lit(P((x - 3, 111), (x + 3, 111), (x, 111 + h)), "ice", 3)
    return fuze(ic, 63, 35, 1.2)


def i_throwable_c4_charge():
    ic = new(104, 94)
    for i in range(3):
        ic.add(RP([(20 + i * 30, 36), (48 + i * 30, 36), (48 + i * 30, 104), (20 + i * 30, 104)], 4), "paper", 4)
    ic.add(R(14, 46, 100, 9) + R(14, 86, 100, 9), "black", 1.4)
    ic.add(SL([(36, 38), (30, 18), (52, 14), (56, 40)], 3), "red", 1.2)
    ic.add(SL([(94, 38), (104, 20), (82, 10), (76, 40)], 3), "blue", 1.2)
    ic.add(R(38, 40, 54, 40, 4), "gun", 3)
    ic.add(R(44, 46, 32, 16, 2), "hole", 1.4, shadow=0)
    h = (10, 8, 6, 4, 2)
    seg = rows(lambda i: R(47 + i * 5, 58 - h[i], 3, h[i]), range(5))      # 倒计时余量条
    ic.lit(seg, "laser", 1.2)
    ic.lit(E(84, 51, 3.6), "laser", 3)
    for i in range(4):
        ic.add(R(44 + i * 8.4, 67, 6, 7, 1), "steel", 1, shadow=0.3)
    return ic


def i_consumable_bandage():
    ic = new(100, 92)
    ic.add(RP([(56, 84), (112, 74), (122, 92), (118, 104), (60, 108)], 3), "white", 3, cut=L([(76, 88), (118, 81)], 1.4) + L([(76, 99), (118, 93)], 1.4))
    ic.tube(R(24, 34, 56, 76, 4), "white", r=30, cut=rows(lambda i: L([(24, 48 + i * 15), (80, 42 + i * 15)], 1.3), range(5)))
    ic.add(E(52, 35, 28, 12), "white", 2.4, cut=RING(52, 35, 20, 1.4, 8) + RING(52, 35, 12, 1.4, 5))
    ic.add(E(52, 35, 5, 2.2), "hole", 1, shadow=0)
    return ic.add(CROSS(52, 77, 16, 11), "red", 1.8, shadow=0.2)


def i_consumable_medkit():
    ic = new(104, 94)
    ic.add(R(44, 14, 40, 22, 7) - R(51, 21, 26, 18, 4), "gun", 2.4)
    ic.add(R(12, 30, 104, 78, 8), "red", 5, cut=R(12, 52, 104, 2))
    ic.add(R(32, 48, 9, 12, 1.6) + R(87, 48, 9, 12, 1.6), "steel", 1.6)
    ic.add(E(64, 74, 27), "white", 2.4)
    ic.add(CROSS(64, 74, 18, 12), "red", 2, shadow=0.3)
    for x in (12, 100):
        ic.add(R(x, 92, 16, 16, 5), "gun", 2)
    return ic


def i_consumable_armor_plate():
    ic = new(88, 104)
    body = RP([(42, 12), (86, 12), (102, 34), (102, 108), (96, 114), (32, 114), (26, 108), (26, 34)], 6)
    ic.add(body, "iron", 7)
    ic.add(RP([(46, 21), (82, 21), (94, 38), (94, 104), (34, 104), (34, 38)], 4), "steel", 2.6, shadow=0.3,
           decal=[(hazard(34, 90, 60, 14, 12), "black")])
    ic.add(R(48, 58, 32, 22, 2), "olive", 1.2, shadow=0.2)
    ic.add(shield(64, 69, 8, 9), "white", 1.4, shadow=0)
    ic.add(E(80, 42, 5), "gun", 2, shadow=0)
    ic.add(E(80, 42, 2.4), "hole", 1, shadow=0)
    return ic.add(L([(80, 42), (73, 34), (74, 29)], 1.2) + L([(80, 42), (89, 47), (91, 54)], 1.2) + L([(80, 42), (74, 49), (67, 50)], 1.2)
                  + L([(80, 42), (86, 34)], 1.2), "hole", 0.5, shadow=0)


def i_consumable_repair_kit():
    ic = new(106, 98)
    ic.add(wrench(40, 36, 70, 9, -24), "steel", 2.6)
    ic.add(L([(92, 58), (84, 14)], 6), "orange", 2.4)
    ic.add(L([(84, 14), (81, 0)], 3.4), "steel", 1.4)
    ic.add(R(42, 38, 44, 26, 6) - R(49, 45, 30, 22, 3), "gun", 2.4)
    ic.add(R(10, 56, 108, 54, 5), "orange", 4, cut=R(10, 76, 108, 2.2))
    ic.add(R(52, 70, 24, 15, 2), "steel", 2, cut=R(58, 76, 12, 3))
    ic.add(R(24, 70, 10, 13, 2) + R(94, 70, 10, 13, 2), "steel", 1.6)
    ic.add(R(10, 98, 108, 12, 4), "gun", 2)
    return ic


# ============================================================================
# 9. 变现战利品
# ============================================================================
def i_valuable_canned_food():
    ic = new(104, 100)
    can(ic, 62, 20, 44, 46, "steel", (0.24, 0.5, "olive"), (0.12, 0.9))
    can(ic, 18, 52, 50, 56, "steel", (0.22, 0.56, "red"), (0.1, 0.92))
    can(ic, 70, 62, 44, 46, "steel", (0.24, 0.5, "tan"), (0.12, 0.9))
    ic.add(E(43, 84, 10, 9), "yellow", 2, shadow=0.2)
    return ic.add(RING(48, 50, 6, 2.4, 2.8), "brass", 1)


def i_valuable_copper_wire():
    ic = new(100, 98)
    ic.add(E(92, 64, 17, 47), "wood", 4)
    ic.tube(RP([(34, 28), (92, 28), (92, 100), (34, 100)], 1), "copper", r=40, cut=rows(lambda i: R(36 + i * 6, 24, 1.8, 80), range(10)), depth=1.3)
    ic.add(E(34, 64, 17, 47), "wood", 4, cut=RING(34, 64, 11, 1.6, 32))
    ic.add(E(34, 64, 6, 14), "iron", 2)
    ic.add(E(34, 64, 3, 8), "hole", 1, shadow=0)
    return ic.add(SL([(84, 98), (100, 106), (110, 96), (118, 108)], 5), "copper", 2.4)


def i_valuable_walkie_talkie():
    ic = new(70, 110)
    ic.angle = 9
    ic.tube(R(38, -14, 9, 46, 3), "rubber", cut=rows(lambda i: R(36, -8 + i * 6, 14, 1.4), range(6)))
    ic.tube(R(74, 14, 12, 14, 2), "gun", cut=rows(lambda i: R(75.5 + i * 3.4, 12, 1.2, 18), range(4)))
    ic.add(R(34, 24, 60, 94, 7), "olive", 5)
    ic.add(R(41, 32, 46, 22, 3), "hole", 1.6, shadow=0)
    ic.lit(R(44, 35, 40, 16, 1.4), "screen", 7)
    ic.add(rows(lambda i: R(47 + i * 6, 47 - i * 1.8, 3.6, 2 + i * 1.8), range(5)), "green", 0.6, shadow=0)
    for j in range(2):
        for i in range(3):
            ic.add(R(43 + i * 15, 60 + j * 10, 11, 6.6, 1.6), "steel" if j else "orange" if i == 2 else "steel", 1.4, shadow=0.4)
    ic.add(R(43, 83, 42, 28, 3), "black", 2, cut=rows(lambda i: R(47, 87 + i * 4.6, 34, 2), range(5)), depth=1.4)
    return ic.add(R(28, 48, 8, 24, 2), "orange", 1.6)


def goggles(ic, lens, body="black", straps="canvas", tubes=2):
    ic.add(SL([(10, 58), (18, 34), (64, 22), (110, 34), (118, 58)], 11, False), straps, 2.4)
    ic.add(R(46, 16, 36, 24, 4), "gun", 3)
    ic.add(R(58, 34, 12, 20, 2), "iron", 2)
    if tubes == 2:
        spots = ((40, 74, 25), (88, 74, 25))
    elif tubes == 1:
        spots = ((64, 74, 32),)
    else:
        spots = ((23, 78, 17), (105, 78, 17), (48, 72, 19), (80, 72, 19))
    ic.add(R(34, 52, 60, 22, 7), body, 4)
    for x, y, r in spots:
        ic.tube(E(x, y, r), body, r=8)
        ic.add(RING(x, y, r * 0.78, r * 0.12), "steel", 1, shadow=0)
        ic.lit(E(x, y, r * 0.68), lens, r * 0.6)
        ic.add(ARC(x, y, r * 0.44, 195, 265, r * 0.14), "white", 0.6, shadow=0)
    return ic


def i_valuable_night_goggles():
    return goggles(new(108, 84), "nvg", "olive")


def vial(ic, cx, y, w, h, fluid, level=0.36, cap="steel", mat="cyan"):
    """带盖的试剂瓶。"""
    ic.add(R(cx - w / 2, y, w, h, w * 0.22), "steel", 3)
    ic.lit(R(cx - w / 2 + 3, y + 4, w - 6, h - 8, w * 0.16), "lens", 6)
    ic.lit(R(cx - w / 2 + 4, y + h * level, w - 8, h * (1 - level) - 5, w * 0.14), fluid, w * 0.3)
    ic.add(R(cx - w * 0.36, y + 8, w * 0.1, h - 18, 1.4), "white", 0.8, shadow=0)
    ic.tube(R(cx - w * 0.4, y - 12, w * 0.8, 14, 2.4), cap, cut=rows(lambda i: R(cx - w * 0.36 + i * w * 0.12, y - 14, 1.3, 18), range(7)))
    return ic


def i_valuable_medical_serum():
    ic = new(100, 104)
    ic.angle = 0
    vial(ic, 64, 32, 34, 78, "bluelit", 0.34, "red")
    vial(ic, 30, 46, 26, 62, "bluelit", 0.5, "steel")
    vial(ic, 98, 46, 26, 62, "bluelit", 0.44, "steel")
    ic.add(R(8, 82, 112, 34, 4), "white", 3, cut=R(12, 88, 104, 1.6))
    return ic.add(CROSS(64, 101, 10, 7), "red", 1.6, shadow=0.2)


def i_valuable_gold_watch():
    ic = new(82, 110)
    for y0, y1 in ((0, 40), (88, 128)):
        ic.add(RP([(47 if y0 else 50, y0), (81 if y0 else 78, y0), (78 if y0 else 81, y1), (50 if y0 else 47, y1)], 2), "gold", 3,
               cut=rows(lambda i: R(44, y0 + 3 + i * 7, 40, 1.8), range(6)) + R(57, y0, 1.6, 40) + R(69.4, y0, 1.6, 40))
    ic.add(R(97, 58, 9, 12, 2), "gold", 2, cut=R(97, 61, 9, 1.2) + R(97, 65, 9, 1.2))
    ic.tube(E(64, 64, 36), "gold", r=9, cut=rows(lambda i: R(63, 26, 2, 5).rot(i * 15, 64, 64), range(24)))
    ic.add(E(64, 64, 26), "hole", 2, shadow=0)
    ic.lit(E(64, 64, 24.6), "lens", 12)
    ic.add(rows(lambda i: R(62.6, 42, 2.8, 6 if i % 3 == 0 else 3.4).rot(i * 30, 64, 64), range(12)), "gold", 0.8, shadow=0)
    ic.add(L([(64, 64), (54, 55)], 3.4) + L([(64, 64), (75, 48)], 2.6), "white", 1, shadow=0.5)
    ic.add(L([(64, 68), (66, 82)], 1.3), "red", 0.6, shadow=0)
    return ic.add(E(64, 64, 3), "gold", 1.4)


def i_valuable_sat_phone():
    ic = new(100, 104)
    ic.tube(L([(94, 58), (112, 6)], 13), "black", cut=L([(91, 56), (98, 58)], 1.6))
    ic.add(R(16, 34, 84, 78, 5), "gun", 4)
    ic.add(R(16, 12, 84, 26, 4), "olive", 3, cut=rows(lambda i: R(22 + i * 9, 18, 5, 14, 1), range(6)))
    ic.add(R(23, 44, 48, 34, 2.4), "hole", 1.6, shadow=0)
    ic.lit(R(26, 47, 42, 28, 1.6), "screen", 10)
    ic.add(ARC(47, 74, 20, 200, 340, 2) + ARC(47, 74, 13, 205, 335, 2) + E(47, 69, 3), "green", 0.6, shadow=0)
    for j in range(4):
        for i in range(2):
            ic.add(R(77 + i * 10, 46 + j * 8.6, 7.4, 5.6, 1), "steel", 1, shadow=0.3)
    ic.add(R(23, 85, 48, 20, 2), "black", 1.6, cut=rows(lambda i: R(27, 89 + i * 4.4, 40, 1.8), range(3)), depth=1.4)
    ic.lit(E(82, 95, 4), "nvg", 3)
    return ic.add(E(92, 95, 4), "red", 1.6)


def fan(ic, cx, cy, r):
    ic.add(E(cx, cy, r), "hole", 2, shadow=0.2)
    blade = B((cx + r * 0.2, cy - r * 0.12), (cx + r * 0.7, cy - r * 0.42), (cx + r * 0.9, cy - r * 0.02), (cx + r * 0.5, cy + r * 0.18))
    for i in range(7):
        ic.add(blade.rot(i * 360 / 7, cx, cy), "iron", 1.6, shadow=0.3)
    return ic.tube(E(cx, cy, r * 0.27), "steel", r=6)


def i_valuable_gpu_module():
    ic = new(108, 84)
    ic.add(R(4, 26, 7, 82, 1), "steel", 1.4, cut=R(5, 40, 5, 12) + R(5, 58, 5, 12) + R(5, 76, 5, 12))
    ic.add(R(10, 36, 108, 62, 2), "green", 1.8)
    ic.add(R(34, 96, 54, 10, 1), "gold", 1, cut=rows(lambda i: R(37 + i * 4.4, 97, 1.4, 11), range(12)))
    ic.add(RP([(12, 30), (108, 30), (118, 40), (118, 86), (110, 94), (12, 94)], 4), "gun", 3.6, cut=L([(66, 32), (66, 92)], 1.4))
    fan(ic, 39, 62, 24)
    fan(ic, 92, 62, 24)
    ic.lit(R(18, 88.6, 90, 2.4, 1), "arc", 1.4)
    return ic


def i_valuable_gold_bar_case():
    ic = new(108, 98)
    ic.add(P((14, 48), (114, 48), (106, 8), (22, 8)), "black", 3)
    ic.add(P((22, 44), (106, 44), (100, 14), (28, 14)), "red", 2, shadow=0.2)
    bar = lambda x, y: (P((x, y), (x + 5, y - 9), (x + 31, y - 9), (x + 36, y)), P((x, y), (x + 36, y), (x + 36, y + 13), (x, y + 13)))
    for x, y in ((28, 34), (64, 34), (12, 52), (46, 50), (80, 52)):
        top, face = bar(x, y)
        ic.add(top, "gold", 1.6)
        ic.add(face, "gold", 2.4, cut=R(x + 8, y + 4, 20, 4.6))
    ic.add(R(8, 62, 112, 46, 4), "gun", 4, cut=R(12, 69, 104, 1.8))
    ic.add(R(48, 78, 32, 11, 4) - R(54, 82, 20, 7, 2), "steel", 1.8)
    ic.add(R(24, 60, 12, 16, 2) + R(92, 60, 12, 16, 2), "brass", 2)
    for x in (8, 108):
        ic.add(R(x, 96, 12, 12, 3), "steel", 1.6)
    return ic


def i_valuable_cipher_drive():
    ic = new(104, 98)
    ic.add(R(14, 24, 100, 84, 7), "black", 5)
    for x, y in ((20, 30), (108, 30), (20, 102), (108, 102)):
        ic.add(E(x, y, 5), "steel", 2)
        ic.add(R(x - 3.4, y - 0.9, 6.8, 1.8).rot(30, x, y), "hole", 0.6, shadow=0)
    ic.add(R(28, 38, 72, 56, 4), "gun", 3, cut=R(28, 80, 72, 1.6))
    ic.add(REG(64, 60, 18, 6), "hole", 2, shadow=0)
    ic.lit(REG(64, 60, 15, 6), "serum", 9)
    ic.add(REG(64, 60, 7, 6), "black", 1.6, shadow=0)
    ic.lit(E(64, 60, 2.8), "laser", 2)
    for i in range(6):
        ic.lit(R(34 + i * 10.4, 85, 6, 3.4, 1), "laser" if i < 4 else "ember", 1.6)
    for x in (14, 104):
        for i in range(4):
            ic.add(R(x - 6 if x < 60 else x + 6, 44 + i * 12, 12, 6, 1), "gold", 1.2)
    return ic.add(R(44, 14, 40, 14, 5) - R(50, 20, 28, 10, 2), "steel", 2)


def i_valuable_perfect_serum():
    ic = new(84, 110)
    ic.tube(R(40, 28, 48, 74, 3), "gun", r=28)
    ic.lit(R(44, 32, 40, 66, 8), "serum", 17)
    dna = curve([(52, 94), (76, 82), (52, 66), (76, 50), (54, 36)])
    ic.add(L(dna, 3) + L([(128 - x, y) for x, y in dna], 3) + rows(lambda y: R(56, y, 16, 2), (43, 58, 74, 89)), "gold", 1, shadow=0.2)
    ic.add(R(47, 34, 4, 60, 2), "white", 1, shadow=0)
    ic.tube(R(33, 12, 62, 20, 4), "gold", r=20, cut=rows(lambda i: R(37 + i * 7.4, 16, 2, 12), range(8)))
    ic.tube(R(33, 98, 62, 20, 4), "gold", r=20, cut=R(33, 108, 62, 2))
    for x in (32, 90):
        ic.tube(R(x, 28, 6, 74, 2), "steel")
    return ic.add(R(52, 2, 24, 12, 4) - R(58, 7, 12, 8, 2), "steel", 2)


# ============================================================================
# 10. 弹药
# ============================================================================
def i_ammo_pistol_smg():
    """手枪弹要短、直、圆头，和步枪弹拉开差别。"""
    ic = new(100, 88)
    for x, y in ((34, 92), (94, 92), (64, 106)):
        nose = Shape([(1, np.vstack([curve([(x - 11.4, y - 34), (x - 10.4, y - 50), (x, y - 62), (x + 10.4, y - 50), (x + 11.4, y - 34)])]))])
        put_rounds(ic, [(nose, "copper"), (R(x - 12.8, y - 38, 25.6, 34, 1.4), "brass"), (R(x - 13.4, y - 4, 26.8, 6.4, 1.4), "brass")])
    return ic


def i_ammo_rifle_556():
    ic = new(92, 104)
    for x, y in ((38, 100), (90, 100), (64, 110)):
        put_rounds(ic, cartridge(x, y, 92, 21, "green", "brass", 0.34))
    return ic


def i_ammo_rifle_762():
    ic = new(108, 98)
    for i in range(5):
        x = 20 + i * 22
        put_rounds(ic, cartridge(x, 108, 88, 17, "copper", "brass", 0.32))
    for y in (70, 90):       # 弹链节
        ic.tube(R(9, y, 110, 7, 2), "iron", cut=rows(lambda i: R(30 + i * 22, y - 1, 2, 9), range(4)))
    return ic


def i_ammo_shotgun_12g():
    ic = new(100, 100)
    ic.angle = 0
    items = cartridge(0, 0, 66, 28, "red", "brass", shot=True)
    for dx, dy, a in ((36, 96, -13), (92, 96, 13), (64, 106, 0)):
        for s, m in items:
            t = math.radians(a)
            ic.tube(s.rot(a).mv(dx, dy), m, axis=(-math.sin(t), math.cos(t)), cut=rows(lambda i: R(-9 + i * 4.4, -62, 1.2, 40), range(5)).rot(a).mv(dx, dy) if m == "red" else None)
        ic.add(E(0, -66, 11, 3).rot(a).mv(dx, dy), "red", 1.2, shadow=0, cut=rows(lambda t: L([(-8, -66), (8, -66)], 0.8), (0,)).rot(a).mv(dx, dy))
    return ic


def i_ammo_sniper_heavy():
    ic = new(108, 108)
    ic.angle = 40
    put_rounds(ic, cartridge(58, 126, 116, 27, "black", "brass", 0.36))
    put_rounds(ic, cartridge(92, 126, 116, 27, "copper", "brass", 0.36))
    ic.add(P((58, 10), (62.6, 22), (53.4, 22)), "red", 1.4, shadow=0)
    return ic


# ============================================================================
# 11. 地图专属道具与枪械配件
# ============================================================================
def syringe(ic, fluid, body="steel", deg=40.0, cap="orange", needle=True):
    q = lambda s: s.rot(deg, 64, 64)
    if needle:
        ic.tube(q(R(62.4, 98, 3.2, 28)), "steel")
    ic.tube(q(R(57, 90, 14, 12, 2)), cap)
    ic.add(q(R(49, 28, 30, 64, 4)), body, 4)
    ic.lit(q(R(53, 34, 22, 52, 3)), "lens", 6)
    ic.lit(q(R(53, 48, 22, 38, 3)), fluid, 9)
    ic.add(q(rows(lambda i: R(66, 52 + i * 7, 9, 1.8), range(5))), "white", 0.6, shadow=0)
    ic.add(q(R(42, 22, 44, 8, 3)), body, 2.4)
    ic.tube(q(R(59, 4, 10, 20)), "iron")
    ic.add(q(R(50, -2, 28, 8, 3)), cap, 2.4)
    return ic


def i_gadget_bio_stim():
    ic = new(104, 104)
    syringe(ic, "toxic", "olive", 38, "green")
    ic.add(shield(98, 94, 17, 19), "gun", 3)
    ic.add(shield(98, 94, 13, 15), "green", 2.4, shadow=0)
    return ic.add(CROSS(98, 92, 8, 5.4), "white", 1.4, shadow=0.3)


def i_gadget_decoy_grenade():
    ic = new(108, 96)
    ic.tube(R(46, 40, 42, 62, 8), "tan", axis=(0, 1))
    ic.add(R(43, 50, 48, 7, 2) + R(43, 88, 48, 7, 2), "gun", 2)
    ic.add(E(67, 72.5, 14), "gun", 2)
    ic.add(E(67, 72.5, 11), "hole", 2, cut=RING(67, 72.5, 7, 1.4) + RING(67, 72.5, 3, 1.4), shadow=0)
    fuze(ic, 67, 38, 1.0)
    ic.lit(E(82, 45, 2.6), "laser", 2)
    waves(ic, 67, 72, (32, 42, 52), 150, 210, 4.4, "amber")
    return waves(ic, 67, 72, (32, 42, 52), -30, 30, 4.4, "amber")


def i_gadget_gas_filter():
    ic = new(100, 100)
    ic.tube(R(48, 16, 32, 18, 2), "gun", axis=(0, 1), cut=R(46, 21, 36, 1.8) + R(46, 26, 36, 1.8))
    ic.tube(RP([(18, 40), (34, 32), (94, 32), (110, 40), (110, 98), (100, 106), (28, 106), (18, 98)], 5), "olive", axis=(0, 1),
            decal=[(R(10, 62, 110, 26), "yellow")], cut=R(14, 46, 100, 2) + R(14, 98, 100, 2))
    hz = rows(lambda a: RING(64, 69, 5.4, 2.6).rot(a, 64, 75) - E(64, 63.4, 3).rot(a, 64, 75), (0, 120, 240))
    ic.add(hz + E(64, 75, 2.4), "hole", 0.8, shadow=0)
    return ic


def i_gadget_laser_beacon():
    ic = new(108, 100)
    ic.lit(L([(46, 46), (-8, 8)], 4.2), "laser", 2)
    ic.lit(STAR(-6, 9, 13, 0.24, 4, 0), "laser", 4)
    tripod(ic, 74, 82, 114, 24)
    q = lambda s: s.rot(35, 74, 56)
    ic.add(q(R(38, 38, 62, 32, 4)), "olive", 4, cut=q(R(62, 46, 30, 1.8) + R(62, 52, 30, 1.8) + R(62, 58, 30, 1.8)))
    ic.tube(q(R(28, 43, 16, 22, 3)), "gun")
    ic.lit(q(E(29, 54, 3, 8)), "serum", 4)
    ic.tube(q(R(58, 27, 36, 11, 3)), "black")
    ic.lit(q(E(58, 32.5, 2.4, 4.4)), "lens", 3)
    return ic.add(L([(100, 52), (112, 22)], 2.2), "steel", 1)


def i_gadget_thermal_goggles():
    ic = goggles(new(108, 84), "ember", "gun", "black")
    return ic.add(R(52, 20, 24, 14, 2), "orange", 2, cut=rows(lambda i: R(55 + i * 5, 22, 2, 10), range(4)))


def _q(deg):
    return lambda s: s.rot(deg, 64, 64)


def i_attachment_compensator_heavy():
    ic = new(104, 102)
    q = _q(28)
    ic.tube(q(R(92, 53, 26, 22, 2)), "steel", cut=q(rows(lambda i: R(96 + i * 4, 50, 1.6, 28), range(5))))
    for i in range(3):       # 上喷的导气
        ic.lit(q(P((20 + i * 24, 40), (32 + i * 24, 40), (22 + i * 24, 16 + (i == 1) * -5))), "ember", 5)
    ic.add(q(RP([(6, 40), (92, 36), (98, 42), (98, 86), (92, 92), (6, 88)], 5)), "tan", 7)
    for i in range(3):
        ic.add(q(RP([(17 + i * 24, 47), (31 + i * 24, 47), (35 + i * 24, 81), (21 + i * 24, 81)], 3)), "hole", 2, shadow=0)
        ic.add(q(RP([(17 + i * 24, 47), (20 + i * 24, 47), (24 + i * 24, 81), (21 + i * 24, 81)], 1)), "steel", 1, shadow=0)
    return ic.add(q(E(6, 64, 5, 13)), "hole", 2, shadow=0)


def i_attachment_muzzle_ap_brake():
    ic = new(110, 104)
    q = _q(28)
    axis = (math.cos(math.radians(28)), math.sin(math.radians(28)))
    ic.tube(q(R(84, 53, 40, 22, 2)), "gun", axis=axis, cut=q(rows(lambda i: R(104 + i * 4, 50, 1.6, 28), range(5))))
    # 坦克炮式双腔制退器：两节粗腔夹一道细颈
    half = [(0, 50), (4, 38), (12, 30), (36, 30), (41, 46), (48, 46), (53, 30), (77, 30), (86, 44), (94, 50)]
    ic.tube(q(RP(half + [(x, 128 - y) for x, y in half[::-1]], 3)), "steel", axis=axis)
    for x in (24, 65):
        ic.add(q(E(x, 64, 8.6, 21)), "hole", 2, shadow=0)
        ic.tube(q(R(x - 9, 59.6, 18, 9)), "gun", axis=axis, clip=q(E(x, 64, 8.6, 21)), shadow=0)
        ic.add(q(ARC(x, 64, 8.6, 100, 260, 2, 21)), "iron", 1, shadow=0)
    ic.add(q(E(0.6, 64, 4, 11)), "hole", 2, shadow=0)
    ic.lit(q(P((-9, 57), (-9, 71), (4, 66), (4, 62))), "ember", 4)
    return ic.tube(q(P((-38, 64), (-24, 55), (-10, 55), (-10, 73), (-24, 73))), "black", axis=axis)


def i_attachment_suppressor_tac():
    ic = new(108, 100)
    q = _q(30)
    ic.tube(q(R(98, 55, 26, 18, 2)), "steel", cut=q(rows(lambda i: R(102 + i * 4, 50, 1.6, 28), range(5))))
    ic.tube(q(R(2, 44, 100, 40, 5)), "gun", r=20, cut=q(R(12, 40, 2, 48) + R(84, 40, 2, 48) + R(90, 40, 2, 48)
            + rows(lambda i: R(22, 50 + i * 9, 54, 2.2, 1), range(4))))
    return ic.add(q(E(3.6, 64, 4, 9)), "hole", 2, shadow=0)


def magazine(ic, x, y, w, h, mat, deg=0.0, rounds=2, tip="copper", band=None):
    """立放的直弹匣，顶部露出子弹。"""
    q = lambda s: s.rot(deg, x + w / 2, y + h / 2)
    for i in range(rounds):
        yy = y - 5 - i * 6
        ic.tube(q(R(x + 3, yy, w * 0.62, 7.4, 1.4)), "brass")
        ic.tube(q(Shape([(1, curve([(x + 2 + w * 0.62, yy + 0.6), (x + w * 0.86, yy + 1.6), (x + w + 4, yy + 3.7), (x + w * 0.86, yy + 6),
                                    (x + 2 + w * 0.62, yy + 6.8)]))])), tip)
    deco = [(q(R(x - 4, y + h * band[0], w + 8, h * band[1])), band[2])] if band else []
    ic.add(q(RP([(x, y), (x + w, y), (x + w, y + h), (x, y + h)], 2)), mat, 3.4, decal=deco,
           cut=q(rows(lambda i: R(x + 5, y + h * 0.34 + i * h * 0.15, w - 10, 2.2, 1), range(4))))
    return ic.add(q(R(x - 3, y + h - 3, w + 6, 8, 2)), "black", 2)


def i_attachment_fast_mag():
    ic = new(96, 104)
    magazine(ic, 26, 28, 32, 78, "gun", -5)
    magazine(ic, 70, 22, 32, 78, "gun", 5)
    ic.add(RP([(16, 60), (112, 60), (112, 80), (16, 80)], 4), "orange", 3, cut=R(14, 65, 100, 1.6) + R(14, 74, 100, 1.6))
    return ic.add(R(56, 57, 16, 26, 3), "black", 2)


def i_attachment_subsonic_mag():
    ic = new(100, 104)
    magazine(ic, 26, 34, 40, 82, "gun", 0, 2, "blue", (0.14, 0.1, "blue"))
    waves(ic, 72, 26, (14, 25, 36), -42, 30, 4.4, "bluelit")
    return ic.lit(L([(82, 62), (112, 96)], 5.4) + L([(112, 62), (82, 96)], 5.4), "bluelit", 3)


def i_attachment_drum_mag():
    ic = new(92, 104)
    for i in range(2):
        ic.tube(R(46, 4 + i * 7, 26, 6, 1.4), "brass")
        ic.tube(P((71, 4.6 + i * 7), (82, 7 + i * 7), (71, 9.4 + i * 7)), "copper")
    ic.add(RP([(43, 16), (81, 16), (86, 52), (38, 52)], 2), "gun", 3, cut=R(44, 24, 36, 2) + R(43, 31, 38, 2))
    ic.add(E(62, 76, 41), "gun", 5)
    ic.add(E(62, 76, 31), "iron", 3, cut=rows(lambda i: R(60.8, 48, 2.4, 14, 1).rot(i * 45, 62, 76), range(8)), shadow=0.3)
    ic.add(E(62, 76, 13), "gun", 3)
    ic.add(R(60, 64, 4, 24, 1.6).rot(35, 62, 76), "steel", 1.4)
    return ic


def i_attachment_holo_sight():
    ic = new(96, 106)
    # 窗口真正镂空，只留一片淡色镜片反光，避免看成显示器
    frame = RP([(22, 30), (36, 12), (92, 12), (106, 30), (106, 80), (22, 80)], [9, 9, 9, 9, 2, 2])
    window = RP([(32, 34), (42, 21), (86, 21), (96, 34), (96, 72), (32, 72)], [5, 5, 5, 5, 2, 2])
    ic.add(frame - window, "gun", 4)
    ic.add(P((40, 72), (62, 21), (74, 21), (52, 72)), "cyan", 0.6, shadow=0, decal=[(R(0, 0, 128, 128), (52, 62, 66))])
    ic.lit(RING(64, 47, 17, 3) + rows(lambda a: R(62.5, 22, 3, 9).rot(a, 64, 47), (0, 90, 180, 270)) + E(64, 47, 3), "laser", 1.6)
    ic.add(RP([(16, 76), (112, 76), (112, 98), (100, 104), (28, 104), (16, 98)], 4), "tan", 5, cut=R(30, 88, 40, 2))
    ic.add(E(92, 89, 7.4), "steel", 3, cut=R(84, 88, 16, 2.4))
    ic.add(P((34, 104), (94, 104), (102, 118), (26, 118)), "gun", 3, cut=R(28, 110, 72, 2))
    return ic.add(R(6, 82, 12, 13, 2), "steel", 2.4, cut=R(4, 86, 14, 1.4) + R(4, 90, 14, 1.4))


def i_attachment_tac_laser():
    ic = new(108, 96)
    q = _q(24)
    ic.lit(q(R(-40, 46, 62, 4.4, 2)), "laser", 2)
    ic.lit(q(STAR(-38, 48, 14, 0.24, 4, 0)), "laser", 4)
    ic.add(q(R(38, 84, 68, 14, 2)), "gun", 2.4, cut=q(rows(lambda i: R(43 + i * 11, 91, 5, 10), range(6))))
    ic.add(q(RP([(26, 34), (108, 34), (114, 42), (114, 86), (26, 86)], 5)), "tan", 5, cut=q(R(58, 44, 46, 2) + R(58, 50, 46, 2)))
    ic.tube(q(R(16, 38, 16, 20, 3)), "gun")
    ic.tube(q(R(16, 62, 16, 20, 3)), "gun")
    ic.lit(q(E(17, 48, 3, 7)), "serum", 3)
    ic.lit(q(E(17, 72, 3, 7)), "lens", 3)
    ic.add(q(E(74, 69, 8)), "gun", 2.4)
    return ic.add(q(R(90, 63, 13, 12, 3)), "red", 2.4)


def i_attachment_thermal_scope():
    ic = new(108, 96)
    q = _q(20)
    ic.add(q(R(34, 88, 66, 14, 2)), "gun", 2.4, cut=q(rows(lambda i: R(39 + i * 11, 95, 5, 10), range(6))))
    ic.tube(q(R(96, 46, 24, 36, 5)), "rubber", r=18, cut=q(rows(lambda i: R(101 + i * 6, 42, 2, 44), range(3))))
    ic.add(q(RP([(30, 30), (92, 34), (100, 42), (100, 84), (92, 90), (30, 90)], 5)), "gun", 6)
    ic.tube(q(R(6, 26, 30, 64, 5)), "black", r=26, cut=q(R(28, 20, 2, 76)))
    ic.lit(q(E(8, 58, 9, 25)), "ember", 10)
    ic.add(q(R(44, 44, 40, 28, 3)), "hole", 1.6, shadow=0)
    ic.lit(q(R(46, 46, 36, 24, 2)), "bluelit", 9)
    ic.lit(q(E(64, 53, 4.6) + RP([(56, 70), (57, 60), (71, 60), (72, 70)], 3)), "fire", 4)
    for i in range(3):
        ic.add(q(R(48 + i * 12, 24, 8, 8, 2)), "steel", 1.8)
    return ic


# ============================================================================
# 12. 远征货物、材料、基地建筑
# ============================================================================
def bar(ic, x, y, w=40.0, h=15.0):
    ic.add(P((x, y), (x + w * 0.15, y - h * 0.7), (x + w * 0.85, y - h * 0.7), (x + w, y)), "gold", 2)
    return ic.add(P((x, y), (x + w, y), (x + w, y + h), (x, y + h)), "gold", 3, cut=R(x + w * 0.22, y + h * 0.3, w * 0.56, h * 0.36))


def i_cargo_gold():
    ic = new(108, 100)
    for x, y in ((44, 20), (22, 42), (66, 42)):
        bar(ic, x, y, 40, 16)
    ic.add(R(8, 60, 112, 52, 3), "olive", 4, cut=R(8, 84, 112, 2))
    for x in (8, 104):
        ic.add(R(x, 58, 16, 56, 2), "iron", 2.4)
        ic.rivets([(x + 8, 66), (x + 8, 84), (x + 8, 105)], 2.4)
    ic.add(R(46, 68, 36, 34, 3), "iron", 2.6)
    ic.add(E(64, 82, 7) + P((61, 84), (67, 84), (69, 96), (59, 96)), "hole", 1.6, shadow=0)
    return ic


def i_cargo_recorder():
    ic = new(108, 96)
    ic.tube(R(62, 18, 58, 50, 14), "orange", r=25, cut=R(96, 14, 2, 58) + R(108, 14, 2, 58), decal=[(R(98, 14, 10, 58), "white")])
    ic.add(R(10, 40, 72, 58, 4), "orange", 4)
    for i in (0, 1):         # 反光条
        ic.add(P((16 + i * 40, 46), (26 + i * 40, 46), (40 + i * 24, 92), (30 + i * 24, 92)) if i == 0 else
               P((66, 46), (76, 46), (62, 92), (52, 92)), "white", 1, shadow=0.15)
    ic.add(R(4, 96, 112, 12, 2), "gun", 3)
    ic.add(R(20, 26, 34, 16, 5) - R(26, 32, 22, 12, 3), "steel", 2)
    ic.add(R(88, 68, 24, 28, 2), "gun", 2.4, cut=rows(lambda i: R(91, 73 + i * 5, 18, 2), range(4)))
    ic.lit(E(46, 69, 6), "laser", 4)
    return ic.rivets([(15, 45), (77, 45), (15, 93), (77, 93)], 2.4)


def i_cargo_virus():
    ic = new(100, 106)
    ic.tube(R(38, 22, 52, 82, 4), "gun", axis=(0, 1))
    ic.lit(R(43, 28, 42, 70, 7), "toxic", 20)
    def germ(cx, cy, r):
        ic.add(rows(lambda i: L([(cx, cy), (cx + r * 1.5 * math.cos(i * math.pi / 4), cy + r * 1.5 * math.sin(i * math.pi / 4))], r * 0.22)
                    + E(cx + r * 1.5 * math.cos(i * math.pi / 4), cy + r * 1.5 * math.sin(i * math.pi / 4), r * 0.24), range(8)), "hole", 1, shadow=0)
        ic.add(E(cx, cy, r), "hole", 3, shadow=0)
        ic.lit(E(cx - r * 0.25, cy - r * 0.2, r * 0.3), "toxic", 2)
    germ(66, 52, 10)
    germ(56, 82, 6.4)
    germ(75, 80, 4.6)
    for y in (10, 98):
        ic.tube(R(31, y, 66, 18, 4), "yellow", r=18, decal=[(hazard(31, y, 66, 18, 13), "black")])
    return ic.add(R(52, 0, 24, 12, 4) - R(58, 5, 12, 8, 2), "steel", 2)


def i_cargo_sample():
    ic = new(106, 100)
    ic.add(R(12, 42, 104, 66, 6), "white", 5, cut=R(12, 62, 104, 2))
    ic.add(P((18, 42), (110, 42), (104, 10), (24, 10)), "white", 4)
    ic.lit(P((28, 38), (100, 38), (96, 16), (32, 16)), "ice", 12, shadow=0.2)
    for i, x in enumerate((38, 56, 74, 92)):
        ic.tube(R(x - 6, 20, 12, 32, 3), "steel")
        ic.lit(R(x - 3.6, 26, 7.2, 24, 2), "serum" if i == 1 else "arc", 3)
    ic.add(R(12, 46, 104, 9), "cyan", 2.4)
    ic.add(R(24, 56, 12, 14, 2) + R(92, 56, 12, 14, 2), "steel", 2)
    ic.add(R(46, 68, 36, 32, 3), "blue", 2, shadow=0.3)
    flake = rows(lambda a: L([(64, 84), (64 + 11 * math.cos(math.radians(a)), 84 + 11 * math.sin(math.radians(a)))], 2.6), range(30, 390, 60))
    ic.add(flake, "white", 1, shadow=0)
    for x in (16, 30, 98, 110):
        ic.lit(P((x - 4, 107), (x + 4, 107), (x, 120)), "ice", 3)
    return ic


def i_material_scrap():
    ic = new(104, 98)
    ic.add(RP([(8, 66), (54, 40), (118, 62), (106, 104), (40, 112), (16, 98)], 3), "rust", 4,
           cut=L([(20, 80), (62, 58), (108, 72)], 2) + L([(44, 108), (50, 76)], 1.6))
    ic.add(GEAR(44, 50, 32, 9), "steel", 4)
    ic.add(L([(70, 98), (112, 26)], 11), "iron", 4)
    ic.add(REG(113, 24, 12, 6, 12), "iron", 3)
    ic.add(REG(84, 84, 17, 6, 8) - E(84, 84, 7.6), "brass", 3.4)
    return ic.add(REG(36, 98, 11, 6, 20) - E(36, 98, 5), "steel", 2.6)


def i_material_chip():
    ic = new(100, 100)
    legs = rows(lambda i: R(30 + i * 13, 8, 6, 112, 1) + R(8, 30 + i * 13, 112, 6, 1), range(6))
    ic.add(legs, "gold", 1.6)
    ic.add(R(20, 20, 88, 88, 5), "green", 3.4, cut=L([(20, 44), (34, 44), (40, 38)], 1.6) + L([(108, 84), (94, 84), (88, 90)], 1.6)
           + L([(44, 20), (44, 34)], 1.6) + L([(84, 108), (84, 94)], 1.6))
    ic.add(R(34, 34, 60, 60, 4), "black", 5)
    ic.add(R(44, 44, 40, 40, 3), "steel", 2.4, cut=L([(50, 64), (60, 64), (60, 52), (70, 52)], 1.8) + L([(58, 78), (58, 70), (76, 70), (76, 60)], 1.8))
    ic.lit(E(41, 41, 2.6), "nvg", 2)
    return ic


def i_material_antibiotic():
    ic = new(102, 104)
    ic.tube(R(26, 38, 52, 74, 7), "orange", axis=(0, 1))
    ic.tube(R(20, 16, 64, 24, 4), "white", axis=(0, 1), cut=rows(lambda i: R(23 + i * 6, 18, 1.8, 20), range(10)))
    ic.add(R(26, 58, 52, 36, 1), "paper", 1, shadow=0.2)
    ic.add(CROSS(52, 76, 13, 9), "red", 1.6, shadow=0.2)
    for x, y, a in ((94, 76, 62), (98, 102, 8)):
        cap = R(x - 9, y - 19, 18, 38, 9).rot(a, x, y)
        ic.tube(cap, "white", r=9, decal=[(R(x - 12, y - 22, 24, 22).rot(a, x, y), "red")])
    return ic


def ground(ic, y=112, mat="concrete", x0=6, x1=122):
    return ic.add(RP([(x0 + 6, y - 6), (x1 - 6, y - 6), (x1, y + 5), (x0, y + 5)], 2), mat, 2)


def i_building_armory():
    ic = new(104, 104)
    ic.add(R(8, 8, 112, 104, 4), "gun", 4)
    ic.add(R(15, 15, 98, 84, 2), "paper", 2, shadow=0, decal=[(R(0, 0, 128, 128), (74, 52, 36))], cut=rows(lambda i: R(15, 27 + i * 14, 98, 1.6), range(5)))
    for i, name in enumerate(("scar_h", "akm", "spas12")):
        ic.put(WEAPON[name](), 31 + i * 33, 56, 40, 88, rot=90, bevel=0.8)
    ic.add(R(12, 34, 104, 5, 2), "steel", 2)
    ic.add(R(10, 96, 108, 18, 3), "wood", 3, cut=R(12, 104, 104, 1.6))
    return ic.rivets([(13, 13), (115, 13)], 2)


def i_building_clinic():
    ic = new(108, 94)
    ground(ic, 110, "tan")
    ic.add(P((10, 104), (18, 62), (64, 22), (110, 62), (118, 104)), "canvas", 5, cut=L([(64, 24), (30, 104)], 1.4) + L([(64, 24), (98, 104)], 1.4))
    ic.add(P((50, 104), (64, 66), (78, 104)), "hole", 2, shadow=0)
    ic.add(P((50, 104), (64, 66), (58, 104)), "canvas", 1.6)
    ic.add(P((4, 66), (64, 14), (124, 66), (118, 70), (64, 25), (10, 70)), "white", 2.6)
    ic.add(E(64, 50, 16), "white", 2.4)
    ic.add(CROSS(64, 50, 11, 7.6), "red", 1.8, shadow=0.2)
    ic.add(R(86, 88, 26, 18, 2), "white", 2)
    return ic.add(CROSS(99, 97, 5.6, 4), "red", 1, shadow=0)


def i_building_workshop():
    ic = new(108, 98)
    ground(ic)
    ic.tube(R(92, 14, 13, 44, 1), "rust", cut=R(90, 20, 18, 2))
    ic.add(P((12, 108), (12, 56), (40, 36), (40, 56), (68, 36), (68, 56), (96, 36), (96, 56), (116, 56), (116, 108)), "rust", 4,
           cut=rows(lambda i: R(16 + i * 8, 62, 1.6, 46), range(13)))
    for x in (18, 46, 74):
        ic.lit(P((x + 2, 55), (x + 17, 45), (x + 17, 55)), "lamp", 3)
    ic.add(GEAR(64, 80, 30, 9, hole=0), "steel", 4)
    ic.add(E(64, 80, 15), "hole", 2, shadow=0.2)
    return ic.add(wrench(64, 80, 34, 5.4, 45), "brass", 1.6, shadow=0.3)


def i_building_storage():
    ic = new(108, 96)
    ground(ic)
    ic.add(P((8, 108), (8, 46), (64, 18), (120, 46), (120, 108)), "iron", 4)
    ic.add(P((2, 48), (64, 14), (126, 48), (126, 55), (64, 22), (2, 55)), "steel", 2.4)
    ic.add(R(22, 50, 84, 58, 1), "hole", 2, shadow=0)
    ic.add(R(22, 48, 84, 18, 1), "steel", 2, cut=rows(lambda i: R(22, 52 + i * 4.6, 84, 1.6), range(3)))
    for x, y, w, m in ((26, 82, 26, "wood"), (76, 82, 26, "wood"), (51, 84, 26, "olive"), (40, 62, 24, "wood")):
        ic.add(R(x, y, w, 26 if y > 70 else 21, 1), m, 2, cut=L([(x + 3, y + 3), (x + w - 3, y + 21)], 1.6) if m == "wood" else R(x, y + 11, w, 1.6))
    return ic


def i_building_intel():
    ic = new(108, 100)
    ic.add(R(10, 12, 108, 74, 5), "gun", 4)
    ic.add(R(17, 19, 94, 60, 3), "hole", 2, shadow=0)
    ic.lit(R(20, 22, 88, 54, 2), "screen", 20)
    ic.add(RING(64, 49, 23, 1.8) + RING(64, 49, 13, 1.8) + R(63.2, 24, 1.6, 50) + R(38, 48.2, 52, 1.6), "green", 0.6, shadow=0)
    ic.lit(P((64, 49), (88, 34), (80, 26)), "nvg", 8)
    for x, y in ((50, 38), (75, 60), (92, 66)):
        ic.lit(E(x, y, 3.4), "laser", 2.6)
    ic.add(P((52, 86), (76, 86), (80, 98), (48, 98)), "iron", 2)
    ic.add(R(14, 96, 100, 18, 3), "gun", 3, cut=rows(lambda i: R(20 + i * 8, 101, 5, 3), range(9)) + rows(lambda i: R(20 + i * 8, 107, 5, 3), range(9)))
    return ic.lit(E(103, 105, 4), "amber", 3)


def i_building_radio():
    ic = new(104, 108)
    ground(ic, 114)
    ic.add(R(72, 84, 40, 26, 2), "tan", 3, cut=R(78, 92, 10, 18) + R(94, 92, 12, 9))
    ic.add(L([(38, 110), (56, 26)], 5) + L([(82, 110), (64, 26)], 5), "steel", 2)
    for y0, y1 in ((100, 80), (80, 61), (61, 44)):
        f = lambda y: (110 - y) / 84 * 18
        ic.add(L([(38 + f(y0), y0), (82 - f(y1), y1)], 2.6) + L([(82 - f(y0), y0), (38 + f(y1), y1)], 2.6)
               + L([(38 + f(y0), y0), (82 - f(y0), y0)], 2.6), "iron", 1.2, shadow=0.2)
    ic.tube(R(57.6, 8, 4.8, 22, 2), "steel")
    ic.lit(E(60, 8, 5), "laser", 4)
    waves(ic, 60, 14, (18, 30, 42), 152, 212, 4.4, "amber")
    return waves(ic, 60, 14, (18, 30, 42), -32, 28, 4.4, "amber")


def flask(ic, cx, y, s, fluid):
    """三角烧瓶。"""
    q = lambda *p: [(cx + a * s, y + b * s) for a, b in p]
    ic.add(RP(q((-8, 0), (8, 0), (8, 26), (32, 72), (28, 82), (-28, 82), (-32, 72), (-8, 26)), 3 * s), "steel", 3)
    ic.lit(RP(q((-5, 3), (5, 3), (5, 27), (27, 72), (25, 78), (-25, 78), (-27, 72), (-5, 27)), 2 * s), "lens", 8)
    ic.lit(RP(q((-13, 46), (13, 46), (27, 72), (25, 78), (-25, 78), (-27, 72)), 2 * s), fluid, 12)
    ic.lit(E(cx - 5 * s, y + 38 * s, 2.6 * s) + E(cx + 3 * s, y + 31 * s, 1.8 * s), fluid, 2)
    return ic.add(R(cx - 11 * s, y - 5 * s, 22 * s, 7 * s, 2 * s), "steel", 1.8)


def i_building_lab():
    ic = new(108, 104)
    # 显微镜
    ic.add(RP([(56, 104), (118, 104), (122, 116), (52, 116)], 3), "gun", 3)
    ic.add(ARC(82, 70, 32, -62, 72, 11), "white", 4)
    q = lambda s: s.rot(24, 86, 36)
    ic.tube(q(R(78, 8, 18, 50, 3)), "white")
    ic.tube(q(R(80, -4, 14, 14, 2)), "gun")
    ic.tube(q(R(82, 58, 10, 13, 2)), "steel")
    ic.add(R(52, 82, 46, 7, 2), "gun", 2)
    ic.lit(E(70, 81, 8, 2.4), "toxic", 2)
    ic.add(E(108, 74, 8), "steel", 2.4)
    return flask(ic, 32, 28, 1.06, "toxic")


# ============================================================================
# 13. 天赋、营地升级、背包
# ============================================================================
def i_talent_vitality():
    ic = new(104, 98)
    ic.add(heart(64, 64, 50), "gun", 4)
    ic.tube(heart(64, 63, 43), "red", r=24)
    return ic.lit(L([(14, 64), (42, 64), (50, 48), (60, 86), (70, 38), (79, 72), (85, 64), (114, 64)], 4.6), "lamp", 2)


def boot(ic, dx=0.0, dy=0.0, mat="leather"):
    q = lambda s: s.mv(dx, dy)
    ic.add(q(RP([(52, 12), (92, 12), (94, 66), (98, 96), (18, 96), (18, 84), (28, 74), (50, 66)], 7)), mat, 8,
           cut=q(L([(53, 22), (92, 22)], 2) + L([(28, 80), (46, 78), (60, 88)], 1.6)))
    for i in range(5):
        ic.add(q(L([(51 - (i > 3) * 5, 30 + i * 9), (66, 34 + i * 8)], 2.8)), "canvas", 1)
    ic.add(q(RP([(14, 94), (100, 94), (100, 108), (84, 108), (80, 103), (58, 103), (54, 108), (14, 108)], 2.4)), "rubber", 2.6,
           cut=q(rows(lambda i: R(20 + i * 9, 102, 3, 8), range(9))))
    return ic


def i_talent_mobility():
    ic = new(108, 98)
    for y, x0 in ((34, 104), (52, 108), (70, 110), (88, 114)):
        ic.lit(L([(x0, y), (x0 + 26, y)], 4.6), "amber", 2.4)
    boot(ic)
    return ic.add(P((84, 26), (118, 8), (112, 22), (122, 22), (112, 34), (118, 36), (100, 48), (86, 48)), "gold", 3,
                  cut=L([(92, 34), (112, 22)], 1.6) + L([(92, 42), (110, 33)], 1.6))


def i_talent_gunsmith():
    ic = new(108, 100)
    ic.add(wrench(64, 64, 128, 15, 45), "brass", 5)
    ic.put(WEAPON["glock19"](), 62, 60, 84, 84, rot=24, bevel=0.9)
    return ic


def i_talent_fort_mastery():
    ic = new(98, 108)
    ic.add(shield(64, 64, 48, 54), "steel", 6)
    ic.add(shield(64, 63, 39, 44), "gun", 3, shadow=0.3)
    wall = RP([(34, 44), (44, 44), (44, 52), (54, 52), (54, 44), (74, 44), (74, 52), (84, 52), (84, 44), (94, 44), (94, 92), (34, 92)], 1)
    cut = rows(lambda i: R(34, 61 + i * 10, 60, 2), range(3)) + rows(lambda k: R(k[0], k[1], 2, 10), [(50, 52), (76, 52), (42, 62), (63, 62), (84, 62), (52, 72), (74, 72), (42, 82), (63, 82), (84, 82)])
    ic.add(wall, "brass", 2.4, cut=cut, clip=shield(64, 63, 35, 40))
    return ic


def i_talent_scavenger():
    ic = new(104, 104)
    ic.add(L([(82, 82), (114, 114)], 15), "wood", 6)
    ic.add(L([(74, 74), (86, 86)], 11), "steel", 3)
    ic.lit(E(50, 50, 34), "lens", 14)
    for i, y in enumerate((66, 58, 50)):
        ic.add(E(46 + i * 3, y + 3, 16, 7), "brass", 1.4, shadow=0.3)
        ic.add(E(46 + i * 3, y, 16, 7), "gold", 2, shadow=0, cut=RING(46 + i * 3, y, 11, 1.2, 4.4))
    ic.add(REG(62, 34, 9, 6), "red", 3)
    ic.add(RING(50, 50, 38, 10), "steel", 5)
    return ic.add(ARC(50, 50, 27, 190, 250, 4), "white", 1, shadow=0)


def i_upgrade_safe_box():
    ic = new(100, 104)
    ic.add(R(22, 104, 18, 12, 2) + R(88, 104, 18, 12, 2), "gun", 2)
    ic.add(R(10, 12, 108, 96, 6), "gun", 5)
    ic.add(R(20, 22, 88, 76, 4), "iron", 4)
    ic.add(R(12, 34, 10, 16, 2) + R(12, 70, 10, 16, 2), "steel", 2)
    ic.add(E(68, 60, 26), "gun", 3, cut=rows(lambda i: R(67, 37, 2, 6).rot(i * 30, 68, 60), range(12)))
    spokes = rows(lambda i: L([(68, 60), (68 + 20 * math.cos(i * math.pi / 2 + 0.6), 60 + 20 * math.sin(i * math.pi / 2 + 0.6))], 5.4), range(4))
    ic.add(spokes, "brass", 2.4)
    ic.add(E(68, 60, 8), "gold", 4)
    return ic.rivets([(26, 28), (102, 28), (26, 92), (102, 92)], 2.4)


def i_upgrade_tactical_rig():
    ic = new(108, 94)
    ic.add(L([(24, 52), (40, 8)], 11, False) + L([(104, 52), (88, 8)], 11, False), "cloth", 3)
    ic.add(L([(24, 26), (104, 26)], 6, False), "cloth", 2)
    ic.add(R(56, 20, 16, 12, 2), "black", 2)
    ic.add(R(6, 46, 116, 52, 6), "cloth", 4, cut=molle(8, 52, 112, 3))
    for i in range(3):
        x = 32 + i * 22
        ic.add(R(x + 3, 46, 15, 20, 2), "gun", 2, cut=R(x + 6, 50, 9, 1.6))
        ic.add(R(x, 60, 21, 42, 2.4), "cloth", 3, cut=R(x + 2, 72, 17, 1.8))
    pouch(ic, 8, 62, 21, 34, "cloth", 0.4)
    pouch(ic, 100, 62, 21, 34, "cloth", 0.4)
    ic.add(RING(110, 110, 9, 4, 11), "brass", 2)
    return ic


def i_upgrade_armory_bench():
    ic = new(108, 98)
    ic.add(R(12, 10, 104, 46, 3), "gun", 3, cut=rows(lambda k: E(22 + k[0] * 12, 18 + k[1] * 10, 1.6), [(i, j) for i in range(8) for j in range(4)]))
    ic.add(wrench(28, 32, 38, 5, 10), "steel", 1.8)
    ic.add(L([(48, 18), (48, 46)], 5), "orange", 2)
    ic.add(L([(48, 14), (48, 24)], 9, False), "steel", 2)
    ic.put(WEAPON["mp5k"](), 88, 34, 44, 38, rot=8)
    ic.add(R(16, 70, 14, 44, 1) + R(98, 70, 14, 44, 1), "wood", 3)
    ic.add(R(26, 92, 76, 8, 1), "wood", 2)
    ic.add(R(4, 60, 120, 14, 2), "wood", 3, cut=R(6, 66, 116, 1.6))
    ic.add(R(80, 46, 9, 16, 1) + R(98, 46, 9, 16, 1) + R(82, 56, 24, 7, 1), "red", 2.4)
    ic.tube(R(70, 50, 14, 4) + R(68, 46, 3, 12, 1), "steel")
    put_rounds(ic, cartridge(40, 61, 22, 7) + cartridge(50, 61, 22, 7))
    ic.add(R(42, 82, 44, 16, 1), "iron", 2, cut=R(58, 88, 12, 2.4))
    return ic


def pack(ic, x, y, w, h, mat, top=0.3, r=9.0):
    ic.add(R(x + w * 0.36, y - 9, w * 0.28, 16, 5) - R(x + w * 0.42, y - 4, w * 0.16, 12, 3), "black", 2)
    ic.add(R(x, y + 4, w, h - 4, r), mat, 7)
    ic.add(R(x - 2, y, w + 4, h * top, r), mat, 5)
    return ic


def i_backpack_canvas_sling():
    ic = new(98, 104)
    ic.add(SL([(20, 62), (30, 12), (66, 0), (100, 14), (108, 62)], 8, False), "leather", 3)
    ic.add(R(14, 46, 100, 64, 9), "canvas", 6)
    ic.add(RP([(12, 44), (116, 44), (116, 74), (96, 84), (32, 84), (12, 74)], 7), "canvas", 5, cut=L([(20, 70), (36, 78), (92, 78), (108, 70)], 1.4))
    strap(ic, 36, 60, 9, 36)
    strap(ic, 83, 60, 9, 36)
    return ic


def i_backpack_assault_pack():
    ic = new(96, 106)
    ic.add(SL([(30, 30), (12, 62), (20, 104)], 9) + SL([(98, 30), (116, 62), (108, 104)], 9), "canvas", 3)
    pack(ic, 26, 16, 76, 94, "olive", 0.3)
    ic.add(R(34, 60, 60, 42, 6), "olive", 5, cut=R(38, 68, 52, 1.8))
    ic.add(molle(34, 48, 60, 2), "black", 0.8, shadow=0.2)
    strap(ic, 38, 34, 7, 28, "black")
    return strap(ic, 83, 34, 7, 28, "black")


def i_backpack_engineer_ruck():
    ic = new(104, 108)
    ic.add(L([(20, 116), (20, 26)], 6), "wood", 2.6)
    ic.add(RP([(8, 26), (32, 26), (32, 6), (20, -4), (8, 6)], 3), "steel", 3, cut=L([(20, 0), (20, 22)], 1.6))
    ic.add(wrench(110, 52, 88, 8, 8), "steel", 2.6)
    pack(ic, 26, 18, 76, 96, "cloth", 0.28)
    ic.add(R(32, 62, 64, 42, 5), "orange", 5, cut=R(36, 74, 56, 1.8))
    ic.add(GEAR(64, 88, 11, 8), "steel", 2)
    strap(ic, 38, 36, 8, 26)
    return strap(ic, 82, 36, 8, 26)


def i_backpack_specops_modular():
    ic = new(98, 110)
    for x in (4, 98):
        ic.add(R(x, 48, 26, 54, 6), "tan", 5, cut=R(x + 3, 60, 20, 1.8))
    ic.tube(R(20, -6, 88, 20, 10), "cloth", r=10, cut=R(38, -8, 3, 24) + R(87, -8, 3, 24))
    pack(ic, 26, 14, 76, 100, "tan", 0.24)
    ic.add(molle(32, 44, 64, 3, 5.4), "leather", 0.8, shadow=0.2)
    for i in range(2):
        pouch(ic, 31 + i * 35, 62, 31, 22, "tan", 0.36)
        pouch(ic, 31 + i * 35, 88, 31, 22, "tan", 0.36)
    ic.add(L([(108, 48), (114, -10)], 2.6), "black", 1)
    return ic


def i_backpack_juggernaut_haul():
    ic = new(110, 110)
    ic.put(WEAPON["m134_minigun"](), 60, 14, 128, 66, rot=0, bevel=0.8)
    for x in (-4, 104):
        ic.add(R(x, 38, 28, 66, 4), "olive", 5, cut=R(x + 3, 54, 22, 1.8) + R(x + 3, 84, 22, 1.8))
    ic.add(R(20, 20, 88, 74, 9), "cloth", 7)
    ic.add(R(17, 18, 94, 24, 7), "cloth", 5)
    ic.add(R(30, 50, 68, 34, 4), "steel", 4, decal=[(hazard(30, 74, 68, 10, 11), "black")])
    ic.rivets([(36, 56), (92, 56)], 2)
    ic.tube(R(10, 92, 108, 24, 12), "olive", r=12)
    ic.add(RING(16, 104, 5, 1.6), "hole", 0.8, shadow=0)
    for x in (34, 88):
        ic.add(R(x, 16, 7, 102, 1), "leather", 1.6)
        ic.add(R(x - 2, 44, 11, 8, 1), "brass", 1.6)
    return ic


# ============================================================================
# 14. 舒适模块与开局强化
# ============================================================================
def i_module_subsonic_core():
    ic = new(108, 100)
    q = _q(-32)
    ic.tube(q(R(2, 40, 124, 48, 7)), "steel", axis=(math.cos(math.radians(-32)), math.sin(math.radians(-32))),
            cut=q(R(12, 36, 2, 56) + R(114, 36, 2, 56)))
    ic.add(q(R(22, 47, 84, 34, 4)), "hole", 3, shadow=0)
    ic.lit(q(R(22, 60, 84, 8)), "bluelit", 4)
    for i in range(6):       # 剖开的锥形消音碗
        x = 28 + i * 13
        ic.add(q(P((x, 48), (x + 4, 48), (x + 13, 60), (x + 9, 60)) + P((x, 80), (x + 4, 80), (x + 13, 68), (x + 9, 68))), "brass", 1.4)
    return ic


def i_module_mobility_frame():
    ic = new(92, 110)
    ic.add(R(28, 0, 56, 14, 4), "gun", 3, cut=R(36, 6, 40, 2))
    ic.add(L([(58, 14), (72, 58)], 13), "steel", 4, cut=L([(60, 22), (70, 52)], 2))
    ic.add(L([(72, 58), (52, 104)], 12), "steel", 4, cut=L([(70, 68), (56, 98)], 2))
    ic.tube(L([(36, 14), (46, 38)], 9, False), "orange")
    ic.tube(L([(46, 38), (60, 60)], 4.4), "steel")
    ic.tube(L([(86, 66), (76, 90)], 8, False), "orange")
    ic.tube(L([(76, 90), (62, 104)], 4), "steel")
    ic.add(E(58, 14, 11), "gun", 4)
    ic.rivets([(58, 14)], 4.4, "brass")
    ic.add(GEAR(72, 58, 17, 9, hole=0), "gun", 3)
    ic.add(E(72, 58, 9), "orange", 3)
    ic.rivets([(72, 58)], 3.4)
    ic.add(R(80, 26, 18, 10, 3) + R(62, 26, 24, 6), "black", 2)
    ic.add(RP([(58, 96), (66, 106), (66, 118), (18, 118), (18, 110), (42, 100)], 3), "gun", 4, cut=R(18, 112, 48, 1.8))
    return ic


def glove(ic, mat="dark", pad="gun", trim="orange"):
    q = lambda s: s.rot(12, 64, 64)
    ic.add(q(RP([(38, 66), (28, 58), (18, 40), (8, 44), (12, 62), (24, 84), (40, 92)], 5)), mat, 5)
    for x, y, h in ((38, 22, 48), (53, 10, 60), (68, 14, 56), (83, 28, 42)):
        ic.add(q(R(x, y, 13.6, h, 6)), mat, 5)
        ic.add(q(R(x + 2.4, y + h * 0.36, 8.8, h * 0.24, 2.4)), pad, 2.4, shadow=0.3)
    ic.add(q(RP([(37, 58), (97, 58), (96, 92), (90, 104), (44, 104), (37, 88)], 6)), mat, 6)
    ic.add(q(RP([(41, 58), (94, 58), (92, 74), (43, 74)], 5)), pad, 4, cut=q(R(53, 56, 2, 20) + R(66.6, 56, 2, 20) + R(80, 56, 2, 20)))
    return ic.add(q(R(41, 100, 52, 17, 4)), trim, 3, cut=q(R(41, 107, 52, 2)))


def i_module_speed_hands():
    ic = new(108, 108)
    for y, w in ((36, 24), (54, 32), (72, 26)):
        ic.lit(L([(112, y), (112 + w, y - 5)], 4.4), "amber", 2.4)
    return glove(ic)


def padlock(ic, cx, y, s, mat="brass", opened=0.0):
    r = 21 * s
    sh = L([(cx - r, y + 6 * s), (cx - r, y - 14 * s)], 10 * s, False) + ARC(cx, y - 14 * s, r, 180, 360, 10 * s) \
        + L([(cx + r, y - 14 * s), (cx + r, y + (-2 if opened else 6) * s)], 10 * s, False)
    ic.add(sh.rot(opened, cx - r, y), "steel", 4)
    ic.add(R(cx - 36 * s, y, 72 * s, 58 * s, 8 * s), mat, 5, cut=R(cx - 36 * s, y + 9 * s, 72 * s, 1.8) + R(cx - 36 * s, y + 48 * s, 72 * s, 1.8))
    return ic.add(E(cx, y + 24 * s, 7.6 * s) + P((cx - 3.4 * s, y + 26 * s), (cx + 3.4 * s, y + 26 * s), (cx + 5.6 * s, y + 42 * s),
                                                    (cx - 5.6 * s, y + 42 * s)), "hole", 1.6, shadow=0)


def i_module_quick_interact():
    ic = new(106, 104)
    padlock(ic, 56, 58, 0.92, "brass", -24)
    ic.add(SL([(112, -2), (100, -8), (90, 2), (84, 20), (42, 112), (34, 124)], 9.4), "red", 3)
    ic.add(P((106, -8), (118, -4), (114, 6), (108, 2)), "steel", 2)
    return ic.add(P((38, 112), (47, 116), (36, 132), (24, 130)), "steel", 2)


def i_module_lowlight_sense():
    return goggles(new(100, 100), "nvg", "gun", "black", tubes=1)


def i_module_ammo_rig():
    ic = new(92, 106)
    ic.add(vest(38, 48, 11, 12), "tan", 5.5, cut=molle(34, 44, 60, 2))
    pouch(ic, 29, 82, 32, 26, "tan")
    pouch(ic, 67, 82, 32, 26, "tan")
    q = lambda s: s.rot(-38, 64, 60)
    ic.add(q(R(14, 51, 100, 15, 2)), "leather", 2.4)
    for i in range(9):
        for s, m in cartridge(20 + i * 11, 75, 30, 8.4):
            t = math.radians(-38)
            ic.tube(q(s), m, axis=(-math.sin(t), math.cos(t)))
    return ic.add(q(R(14, 60, 100, 5)), "leather", 1.6)


def i_module_insulated_liner():
    ic = new(104, 104)
    quilt = rows(lambda i: L([(-20 + i * 14, 0), (60 + i * 14, 120)], 1.3) + L([(150 - i * 14, 0), (70 - i * 14, 120)], 1.3), range(11))
    for s in (1, -1):
        sl = RP([(36, 16), (22, 24), (4, 80), (22, 88), (38, 52)], 6)
        ic.add(sl if s == 1 else sl.flip(), "steel", 5, cut=quilt)
    ic.add(RP([(36, 14), (50, 10), (64, 26), (78, 10), (92, 14), (98, 40), (96, 112), (32, 112), (30, 40)], 5), "steel", 5, cut=quilt)
    ic.add(P((50, 10), (64, 26), (78, 10), (72, 6), (56, 6)), "orange", 2)
    ic.add(R(62.4, 26, 3.2, 86), "gun", 1)
    ic.add(shield(64, 70, 26, 29), "gun", 4)
    ic.lit(flame(53, 71, 13), "fire", 6)
    return ic.lit(BOLT(77, 70, 32), "arc", 3)


def i_module_fast_deploy():
    ic = new(100, 108)
    ic.add(P((20, 66), (108, 66), (118, 48), (10, 48)), "olive", 3)
    for i in range(3):
        ic.add(R(32 + i * 22, 24, 20, 50, 2), "steel", 3, decal=[(hazard(32 + i * 22 - (i % 2) * 5, 52, 26, 9), "black")])
    chevrons(ic, 64, -14, 26, 2, 15, "amber", 8)
    ic.add(R(14, 66, 100, 46, 4), "olive", 4, cut=R(20, 74, 88, 1.8))
    ic.add(R(52, 60, 24, 20, 2), "iron", 2.4)
    ic.add(R(10, 62, 12, 54, 2) + R(106, 62, 12, 54, 2), "iron", 2.4)
    return ic.add(GEAR(64, 95, 11, 8), "brass", 2)


def i_booster_adrenaline_shot():
    ic = new(104, 106)
    syringe(ic, "serum", "steel", -40, "yellow")
    return ic.lit(BOLT(100, 90, 58), "amber", 5)


def i_booster_ap_ammo_kit():
    ic = new(100, 106)
    for i in range(3):
        x = 34 + i * 30
        put_rounds(ic, cartridge(x, 84, 92 - (i != 1) * 8, 23, "black", "brass", 0.42))
        ic.add(P((x, -9 + (i != 1) * 8), (x + 3.4, 1 + (i != 1) * 8), (x - 3.4, 1 + (i != 1) * 8)), "steel", 1, shadow=0)
    ic.add(R(10, 62, 108, 46, 4), "tan", 4, cut=R(10, 72, 108, 2), decal=[(R(8, 94, 112, 6), "black")])
    ic.add(P((52, 78), (64, 88), (76, 78), (76, 84), (64, 94), (52, 84)), "black", 1, shadow=0)
    return ic.add(R(10, 56, 10, 56, 2) + R(108, 56, 10, 56, 2), "iron", 2)


def plate_part(ic, dx, dy, mat, deg=0.0):
    q = lambda s: s.rot(deg, 64, 64).mv(dx, dy)
    ic.add(q(RP([(44, 18), (84, 18), (98, 38), (98, 104), (92, 110), (36, 110), (30, 104), (30, 38)], 5)), mat, 6)
    return ic.add(q(RP([(48, 27), (80, 27), (90, 42), (90, 102), (38, 102), (38, 42)], 4)), mat, 2, shadow=0.25)


def i_booster_armor_plate_pack():
    ic = new(104, 104)
    plate_part(ic, 18, -10, "iron", 9)
    plate_part(ic, -12, 6, "steel", -7)
    ic.add(R(6, 62, 92, 11).rot(-7, 64, 64), "orange", 2)
    ic.add(R(44, 58, 18, 19, 2).rot(-7, 64, 64) - R(49, 63, 8, 9, 1).rot(-7, 64, 64), "gun", 2)
    return ic


def parachute(ic, cx, y, w, h, mats=("orange", "white")):
    edge = [cx - w + i * w * 2 / 5 for i in range(6)]
    for x in edge:
        ic.add(L([(x, y + h), (cx, y + h * 2.05)], 1.5), "canvas", 0.6, shadow=0)
    top = curve([(cx - w, y + h), (cx - w * 0.86, y + h * 0.4), (cx, y), (cx + w * 0.86, y + h * 0.4), (cx + w, y + h)])
    dome = Shape([(1, np.vstack([top] + [np.array([(edge[5 - i], y + h), ((edge[5 - i] + edge[4 - i]) / 2, y + h * 0.86)])
                                         for i in range(5)]))])
    deco = [(P((cx, y - 4), (edge[i], y + h + 2), (edge[i + 1], y + h + 2)), mats[1]) for i in (1, 3)]
    return ic.tube(dome, mats[0], r=20, decal=deco, height=0.6,
                   cut=rows(lambda x: L([(cx, y), (x, y + h)], 1.4), edge[1:-1]))


def i_booster_emergency_turret_drop():
    ic = new(104, 110)
    parachute(ic, 64, -8, 54, 40)
    ic.put(i_fort_turret_mg(), 58, 70, 70, 44, only=range(6, 25))
    ic.add(R(32, 78, 64, 44, 3), "olive", 4, cut=L([(38, 84), (90, 116)], 2) + L([(90, 84), (38, 116)], 2))
    return ic.add(R(30, 76, 10, 48, 2) + R(88, 76, 10, 48, 2), "iron", 2.4)


def heli(ic, cx, cy, s, mat="olive", lens="lens", rotor="steel"):
    q = lambda *p: [(cx + (x - 64) * s, cy + (y - 56) * s) for x, y in p]
    ic.add(RP(q((80, 46), (124, 42), (126, 49), (82, 62)), 1.4 * s), mat, 3 * s)
    ic.add(RP(q((114, 22), (124, 22), (129, 48), (117, 48)), 1.4 * s), mat, 2.4 * s)
    ic.add(L(q((118, 27), (134, 41)), 2.6 * s) + L(q((132, 27), (120, 41)), 2.6 * s), rotor, 1)
    ic.add(L(q((24, 88), (82, 88)), 4 * s) + L(q((38, 74), (34, 88)), 3 * s) + L(q((68, 74), (72, 88)), 3 * s), "gun", 1.2)
    ic.tube(RP(q((8, 64), (18, 46), (38, 34), (74, 34), (90, 48), (86, 66), (72, 78), (24, 78), (10, 72)), 7 * s), mat, r=15 * s)
    ic.lit(RP(q((13, 61), (21, 47), (35, 40), (37, 58), (28, 63)), 3 * s), lens, 5)
    ic.add(R(*q((44, 44))[0], 20 * s, 22 * s, 2 * s), "hole", 1.4, shadow=0)
    ic.add(R(*q((48, 26))[0], 28 * s, 10 * s, 3 * s), "gun", 2)
    ic.add(R(*q((59, 16))[0], 6 * s, 12 * s), "steel", 1.4)
    return ic.add(P(*q((-10, 12), (62, 15), (134, 10), (134, 15), (62, 21), (-10, 17))), rotor, 1.4)


def i_booster_extraction_turbo():
    ic = new(108, 100)
    heli(ic, 64, 40, 0.92, "olive")
    ic.lit(R(26, 104, 76, 6, 3), "ember", 3)
    return chevrons(ic, 64, 78, 26, 2, 13, "amber", 7)


def i_booster_fort_plating_kit():
    ic = new(106, 102)
    ic.add(wrench(98, 58, 96, 11, 34), "steel", 3)
    ic.add(RP([(10, 18), (78, 10), (86, 84), (18, 94)], 3), "iron", 5, cut=L([(14, 56), (82, 47)], 1.8))
    ic.rivets([(18, 26), (48, 22), (72, 19), (23, 84), (52, 81), (78, 77), (20, 50), (75, 42)], 3)
    ic.add(shield(50, 70, 31, 36), "gun", 4)
    ic.add(shield(50, 70, 25, 29), "blue", 3, shadow=0)
    return ic.add(CROSS(50, 67, 14, 9), "white", 2, shadow=0.3)


def gas_mask(ic, cx=64, cy=58, hood="yellow", lens="lens"):
    if hood:
        ic.add(B((cx, cy - 56), (cx + 38, cy - 42), (cx + 48, cy - 4), (cx + 40, cy + 34), (cx + 54, cy + 58), (cx, cy + 62), (cx - 54, cy + 58),
                 (cx - 40, cy + 34), (cx - 48, cy - 4), (cx - 38, cy - 42)), hood, 7)
    ic.add(RP([(cx - 32, cy - 36), (cx + 32, cy - 36), (cx + 37, cy - 4), (cx + 24, cy + 26), (cx + 14, cy + 38), (cx - 14, cy + 38),
               (cx - 24, cy + 26), (cx - 37, cy - 4)], 10), "black", 7)
    for s in (-1, 1):
        ic.add(E(cx + s * 17, cy - 10, 15.6, 14.6), "steel", 3)
        ic.lit(E(cx + s * 17, cy - 10, 12, 11), lens, 7)
        ic.tube(R(cx + s * 31 - 11, cy + 14, 22, 24, 5).rot(-s * 24, cx + s * 31, cy + 26), "olive", r=9)
        ic.add(R(cx + s * 31 - 12.4, cy + 31, 25, 6, 2).rot(-s * 24, cx + s * 31, cy + 26), "gun", 1.6)
    ic.add(E(cx, cy + 21, 12), "gun", 4, cut=RING(cx, cy + 21, 7, 1.6))
    return ic.add(E(cx, cy + 21, 3.4), "steel", 2)


def i_booster_hazmat_kit():
    return gas_mask(new(102, 108))


def jet(ic, q, mat="gun"):
    """俯视攻击机，机头朝上。"""
    ic.add(q(RP([(64, 50), (4, 66), (4, 78), (64, 76), (124, 78), (124, 66)], 2)), mat, 3, cut=q(R(20, 72, 26, 1.8) + R(82, 72, 26, 1.8)))
    for x in (38, 90, 16, 112):
        ic.tube(q(R(x - 2.6, 54 + abs(x - 64) * 0.1, 5.2, 18, 2)), "orange")
    ic.add(q(RP([(36, 108), (92, 108), (92, 118), (36, 118)], 2)), mat, 2.4)
    ic.add(q(R(34, 100, 6, 22, 2) + R(88, 100, 6, 22, 2)), mat, 2)
    for x in (48, 80):
        ic.tube(q(R(x - 7.4, 80, 14.8, 28, 5)), "iron")
    ic.tube(q(RP([(64, 0), (71, 14), (72, 100), (64, 118), (56, 100), (57, 14)], 6)), mat, r=8)
    return ic.lit(q(E(64, 28, 4.4, 9)), "lens", 4)


def i_booster_laser_beacon_drop():
    ic = new(108, 108)
    jet(ic, lambda s: s.sc(0.86, 0.86, 64, 64).rot(38, 64, 64).mv(12, -10))
    ic.lit(RING(28, 100, 19, 3.4), "laser", 2)
    ic.lit(rows(lambda a: L([(28 + 12 * math.cos(a), 100 + 12 * math.sin(a)), (28 + 28 * math.cos(a), 100 + 28 * math.sin(a))], 3.4),
                [i * math.pi / 2 for i in range(4)]), "laser", 2)
    return ic.lit(E(28, 100, 4), "laser", 3)


def i_booster_night_optics_kit():
    return goggles(new(110, 84), "nvg", "gun", "olive", tubes=4)


# ============================================================================
# 15. 商城商品
# ============================================================================
def i_sku_starter_pack():
    ic = new(104, 106)
    ic.put(WEAPON["m4a1"](), 72, 26, 96, 70, rot=-38, bevel=0.8)
    ic.add(R(14, 56, 100, 56, 4), "olive", 4, cut=R(18, 84, 92, 2))
    ic.add(R(8, 44, 112, 20, 4), "olive", 4)
    ic.add(R(54, 42, 20, 70, 1), "gold", 3)
    for s in (1, -1):        # 蝴蝶结
        bow = RP([(64, 44), (40, 26), (30, 32), (34, 48), (56, 50)], 4) - RP([(54, 43), (42, 34), (38, 38), (42, 45)], 2)
        ic.add(bow if s == 1 else bow.flip(), "gold", 3)
    ic.add(E(64, 45, 7), "gold", 4)
    return ic.add(STAR(64, 84, 17), "red", 3)


def i_sku_monthly_pass():
    ic = new(96, 104)
    ic.add(R(14, 18, 100, 96, 6), "paper", 4)
    ic.add(RP([(14, 18), (114, 18), (114, 46), (14, 46)], [6, 6, 0, 0]), "red", 4)
    for x in (34, 64, 94):
        ic.add(E(x, 26, 5.4), "hole", 1.4, shadow=0)
        ic.add(R(x - 3, 6, 6, 22, 3), "steel", 2.4)
    for j in range(4):
        for i in range(6):
            done = j * 6 + i < 13
            ic.add(R(21 + i * 15, 53 + j * 14.4, 11, 10.4, 1.6), "gold" if done else "canvas", 1.6, shadow=0.25)
    ic.add(E(94, 94, 23), "gun", 3)
    return ic.add(STAR(94, 94, 19), "gold", 4)


def i_sku_season_battlepass():
    ic = new(108, 106)
    for s in (1, -1):        # 两侧展翼
        for i in range(4):
            w = RP([(50, 44 + i * 13), (-2 + i * 9, 24 + i * 17), (4 + i * 9, 38 + i * 16), (50, 58 + i * 12)], 3)
            ic.add(w if s == 1 else w.flip(), "gold", 3, cut=(lambda c: c if s == 1 else c.flip())(L([(46, 50 + i * 13), (8 + i * 9, 32 + i * 17)], 1.4)))
    ic.add(shield(64, 66, 35, 46), "gun", 5)
    ic.add(shield(64, 66, 29, 39), "red", 3, shadow=0.2)
    skull(ic, 64, 64, 25, "white")
    return ic.add(STAR(64, 10, 14), "gold", 3)


def i_sku_safe_box_plus2():
    ic = i_upgrade_safe_box()
    return badge_plus(ic, 104, 98, 20)


def container(ic, x, y, w, h, mat):
    ic.add(R(x, y, w, h, 1.4), mat, 2.4, cut=rows(lambda i: R(x + 6 + i * 6, y + 5, 2, h - 10), range(int((w - 10) / 6))))
    return ic.add(R(x, y, w, 4) + R(x, y + h - 4, w, 4), mat, 1.4, shadow=0.2)


def i_sku_stash_plus60():
    ic = new(106, 100)
    container(ic, 8, 80, 62, 32, "rust")
    container(ic, 72, 80, 50, 32, "blue")
    container(ic, 18, 46, 72, 32, "olive")
    container(ic, 34, 12, 56, 32, "orange")
    return badge_plus(ic, 104, 48, 19)


def i_sku_auto_utility():
    ic = new(108, 104)
    for x in (28, 100):
        ic.add(L([(x, 34), (64, 44)], 8), "gun", 3)
        ic.tube(R(x - 6, 22, 12, 22, 2), "iron")
        ic.add(E(x, 20, 27, 4.4), "steel", 1.6)
        ic.add(E(x, 19, 5), "orange", 2.4)
    ic.add(RP([(42, 26), (86, 26), (96, 42), (86, 62), (42, 62), (32, 42)], 6), "steel", 6)
    ic.add(E(64, 44, 13), "black", 3)
    ic.lit(E(64, 44, 8.6), "bluelit", 5)
    ic.add(L([(44, 60), (32, 76)], 5) + L([(84, 60), (96, 76)], 5), "gun", 1.6)
    ic.add(R(22, 74, 84, 46, 3), "olive", 4, cut=R(28, 82, 72, 1.8), decal=[(R(20, 108, 90, 7), "yellow")])
    for i in range(4):
        put_rounds(ic, cartridge(40 + i * 16, 105, 19, 7))
    return ic


def bust(ic, cx, y, s, body="cloth", face="dark"):
    """半身像：肩膀 + 颈 + 头；头部中心在 y + 26s。"""
    q = lambda *p: [(cx + a * s, y + b * s) for a, b in p]
    ic.add(RP(q((-14, 46), (14, 46), (22, 56), (42, 62), (50, 74), (52, 100), (-52, 100), (-50, 74), (-42, 62), (-22, 56)), 6 * s), body, 5 * s)
    return ic.add(E(cx, y + 28 * s, 20 * s, 25 * s), face, 7 * s)


def i_sku_char_scout():
    ic = new(100, 106)
    bust(ic, 64, 14, 1, "dark", "hole")
    ic.add(B((64, 4), (90, 16), (96, 48), (88, 74), (100, 86), (64, 94), (28, 86), (40, 74), (32, 48), (38, 16)), "cloth", 7,
           cut=L([(64, 78), (64, 94)], 1.6))
    ic.add(B((64, 20), (80, 30), (82, 52), (74, 68), (64, 72), (54, 68), (46, 52), (48, 30)), "hole", 3, shadow=0)
    ic.add(RP([(47, 54), (81, 54), (76, 70), (64, 76), (52, 70)], 4), "dark", 4, cut=L([(52, 61), (76, 61)], 1.4))
    ic.lit(E(56, 44, 5.4, 3) + E(72, 44, 5.4, 3), "nvg", 2)
    return ic


def i_sku_char_demoman():
    ic = new(104, 108)
    bust(ic, 64, 16, 1.04, "leather", "hole")
    ic.add(R(35, 30, 58, 46, 14), "black", 5)
    ic.tube(E(64, 28, 33, 26), "rust", r=22)
    ic.add(RP([(36, 30), (92, 30), (92, 62), (80, 80), (48, 80), (36, 62)], 7), "iron", 6)
    ic.add(R(42, 38, 44, 15, 3), "hole", 2, shadow=0)
    ic.lit(R(44, 40, 40, 11, 2), "visor", 6)
    ic.add(rows(lambda i: L([(54 + i * 5, 62), (54 + i * 5, 73)], 2.2), range(5)), "hole", 0.8, shadow=0)
    ic.add(L([(22, 82), (106, 116)], 9, False), "canvas", 2)
    for x, y in ((38, 92), (62, 101), (86, 110)):
        ic.tube(E(x, y, 9.6, 10.4), "olive", r=9)
        ic.tube(R(x - 3.4, y - 15, 6.8, 8, 1), "steel")
    return ic


def i_sku_char_vanguard():
    ic = new(104, 108)
    bust(ic, 74, 10, 1.0, "yellow", "hole")
    ic.tube(E(74, 34, 27, 30), "yellow", r=20)
    ic.lit(RP([(54, 28), (94, 28), (90, 52), (58, 52)], 6), "visor", 9, shadow=0.4)
    ic.tube(E(74, 57, 9), "gun", r=6, cut=RING(74, 57, 5, 1.4))
    ic.add(RP([(10, 38), (74, 38), (74, 104), (62, 118), (22, 118), (10, 104)], 6), "gun", 6)
    ic.lit(R(20, 48, 44, 18, 3), "lens", 7)
    ic.add(shield(42, 90, 14, 15), "steel", 3, shadow=0.3)
    return ic.rivets([(16, 44), (68, 44), (16, 98), (68, 98)], 2.6)


def i_sku_char_turret_master():
    ic = new(108, 108)
    ic.add(GEAR(64, 52, 58, 14, 0.16, 0.72), "brass", 4)
    bust(ic, 64, 18, 0.94, "white", "tan")
    ic.add(B((44, 34), (48, 14), (64, 8), (80, 14), (84, 34), (76, 28), (64, 26), (52, 28)), "iron", 5)
    ic.add(R(42, 34, 44, 9, 2), "leather", 2)
    for x in (54, 74):
        ic.add(E(x, 40, 10.4), "brass", 3)
        ic.lit(E(x, 40, 7), "arc", 5)
    ic.add(RP([(52, 58), (76, 58), (72, 68), (56, 68)], 3), "iron", 3)
    ic.add(P((52, 72), (64, 84), (76, 72), (84, 76), (64, 100), (44, 76)), "gun", 2)
    return ic


def i_sku_squad_logistics():
    ic = new(112, 104)
    ic.lit(ARC(64, 92, 60, 0, 360, 5, 24), "amber", 2.6)
    for x, y, s, m in ((22, 22, 0.74, "olive"), (106, 22, 0.74, "olive"), (64, 4, 0.9, "tan")):
        bust(ic, x, y, s, m, "hole")
        ic.tube(Shape([(1, curve([(x - 24 * s, y + 30 * s), (x - 21 * s, y + 6 * s), (x, y - 4 * s), (x + 21 * s, y + 6 * s),
                                  (x + 24 * s, y + 30 * s), (x, y + 22 * s)], True))]), m, r=14)
        ic.lit(R(x - 14 * s, y + 26 * s, 28 * s, 8 * s, 3 * s), "visor", 3)
    ic.add(R(30, 74, 68, 40, 3), "olive", 4, cut=R(35, 84, 58, 1.8))
    ic.add(R(28, 72, 10, 44, 2) + R(90, 72, 10, 44, 2), "iron", 2.4)
    return chevrons(ic, 64, 88, 13, 2, 8, "yellow", 4.6)


def i_sku_insurance_ticket():
    ic = new(110, 92)
    ic.angle = -14
    notch = E(38, 28, 7) + E(38, 100, 7) + rows(lambda i: E(8, 38 + i * 13, 3.4) + E(124, 38 + i * 13, 3.4), range(5))
    ic.add(R(8, 28, 116, 72, 3) - notch, "gold", 4, cut=rows(lambda i: R(37, 40 + i * 9, 2, 5), range(6)))
    ic.add(R(46, 36, 70, 56, 2), "paper", 1.6, shadow=0.2, cut=R(50, 40, 62, 1.2) + R(50, 87, 62, 1.2))
    ic.add(shield(81, 64, 20, 23), "blue", 3)
    ic.add(L([(71, 64), (79, 72), (92, 54)], 6), "white", 2, shadow=0.3)
    return ic.add(STAR(23, 64, 11), "red", 2.4)


def i_sku_skin_gold_tracer():
    ic = new(108, 106)
    q = _q(45)
    for x, y0, y1, w in ((64, 62, 158, 13), (42, 74, 134, 5), (86, 74, 134, 5)):
        ic.lit(q(P((x - w, y0), (x + w, y0), (x, y1))), "fire", 7)
    ic.tube(q(Shape([(1, np.vstack([curve([(47, 62), (48, 30), (64, -12), (80, 30), (81, 62)]), np.array([(77, 70), (51, 70)])]))])), "gold",
            axis=(-math.sin(math.radians(45)), math.cos(math.radians(45))), cut=q(R(44, 50, 40, 2.4) + R(44, 56, 40, 2.4)))
    return ic.lit(STAR(108, 30, 15, 0.2, 4, 0), "lamp", 4)


def i_sku_skin_blackhawk_flare():
    ic = new(106, 108)
    cloud(ic, [(38, 52, 13), (24, 40, 14), (38, 30, 14), (20, 18, 14), (34, 8, 13), (10, 32, 10)], "bluesmoke")
    heli(ic, 88, 30, 0.7, "gun", "bluelit")
    q = _q(-20)
    ic.tube(q(R(36, 82, 17, 50, 3)), "red", axis=(math.sin(math.radians(20)), math.cos(math.radians(20))), cut=q(R(34, 92, 22, 2)))
    ic.tube(q(R(34, 76, 21, 9, 2)), "steel")
    return ic.lit(flame(41, 64, 19), "arc", 8)


# ============================================================================
# 16. 角色技能
# ============================================================================
def i_skill_nano_med_mist():
    ic = new(108, 104)
    cloud(ic, [(30, 30, 15), (12, 44, 14), (32, 52, 14), (10, 22, 12), (18, 68, 11), (-4, 34, 10), (36, 12, 9)], "steam")
    for x, y, r in ((22, 38, 10), (6, 58, 6.4), (36, 18, 6.4)):
        ic.lit(CROSS(x, y, r, r * 0.66), "nvg", 3)
    ic.tube(R(56, 46, 50, 72, 7), "white", axis=(0, 1), cut=R(54, 54, 54, 2) + R(54, 108, 54, 2))
    ic.add(CROSS(81, 81, 18, 12), "red", 2, shadow=0.2)
    ic.tube(RP([(60, 46), (102, 46), (94, 34), (68, 34)], 3), "steel", axis=(0, 1))
    ic.add(R(68, 16, 26, 19, 4), "gun", 3)
    return ic.add(R(56, 20, 14, 8, 2), "gun", 2)


def i_skill_field_repair_pulse():
    ic = new(108, 108)
    ic.lit(RING(64, 64, 55, 5), "amber", 2.6)
    ic.lit(ARC(64, 64, 43, 200, 340, 3.4) + ARC(64, 64, 43, 20, 160, 3.4), "ember", 2)
    ic.add(GEAR(64, 64, 37, 10, hole=0.5), "steel", 4)
    return ic.add(wrench(64, 64, 104, 13, 42), "brass", 4)


def i_skill_adrenaline_rush():
    ic = new(104, 104)
    for s in (1, -1):
        for i in range(3):
            l = L([(14, 38 + i * 18), (-6 + i * 6, 38 + i * 18)], 4.6)
            ic.lit(l if s == 1 else l.flip(), "ember", 2.4)
    ic.tube(heart(64, 66, 47), "red", r=24)
    ic.add(BOLT(66, 60, 118), "gun", 2)
    return ic.lit(BOLT(66, 60, 102), "amber", 7)


def i_skill_turret_overdrive():
    ic = new(108, 106)
    ic.lit(flame(20, 34, 25).rot(-68, 20, 34), "fire", 10)
    ic.put(i_fort_turret_gatling(), 68, 62, 100, 100)
    return chevrons(ic, 104, 84, 17, 3, 12, "amber", 6)


def i_skill_riot_taunt():
    ic = new(110, 106)
    waves(ic, 64, 62, (50, 63), 148, 212, 6, "ember")
    waves(ic, 64, 62, (50, 63), -32, 32, 6, "ember")
    # 中间高、两侧低的弧顶长盾，窗口窄一些才不像机柜
    body = RP([(28, 18), (44, 6), (84, 6), (100, 18), (102, 96), (84, 122), (44, 122), (26, 96)], 8)
    ic.add(body, "gun", 7)
    ic.add(body.sc(0.84, 0.88, 64, 64), "iron", 3, shadow=0.3, decal=[(hazard(20, 98, 90, 30, 16), "black")])
    ic.add(R(38, 22, 52, 15, 6), "hole", 2, shadow=0)
    ic.lit(R(40, 24, 48, 11, 5), "visor", 6)
    skull(ic, 64, 70, 29, "yellow", "serum")
    return ic.rivets([(34, 24), (94, 24), (33, 94), (95, 94)], 2.6)


def i_skill_cluster_salvo():
    ic = new(108, 108)
    ic.lit(STAR(64, 60, 62, 0.62, 11), "fire", 20)
    for x, y in ((40, 40), (90, 44), (64, 78)):
        g = new()
        g.tube(E(62, 78, 30, 32), "gun", r=31, cut=R(26, 66, 72, 2.4) + R(26, 84, 72, 2.4), decal=[(R(20, 69, 90, 14), "red")])
        fuze(g, 62, 47, 1.1)
        ic.put(g, x, y, 46, 56, rot=(x - 64) * 0.5, bevel=0.8)
    return ic


def i_skill_cloak_smoke():
    ic = new(108, 108)
    cloud(ic, [(20, 66, 15), (30, 46, 13), (104, 60, 16), (96, 40, 12), (12, 88, 15), (116, 84, 15)])
    ic.add(B((64, 4), (86, 16), (92, 44), (104, 70), (108, 118), (20, 118), (24, 70), (36, 44), (42, 16)), "dark", 7,
           cut=L([(64, 72), (62, 116)], 2) + L([(44, 74), (38, 112)], 1.6) + L([(84, 74), (90, 112)], 1.6))
    ic.add(B((64, 20), (78, 32), (80, 52), (64, 68), (48, 52), (50, 32)), "hole", 3, shadow=0)
    ic.lit(E(57, 44, 4.8, 2.8) + E(71, 44, 4.8, 2.8), "arc", 2)
    return cloud(ic, [(6, 108, 13), (26, 102, 17), (46, 112, 15), (64, 106, 13), (84, 112, 16), (104, 102, 17), (122, 110, 12)])


def i_skill_weakpoint_mark():
    ic = new(108, 108)
    skull(ic, 64, 66, 40, "white", "serum")
    ic.lit(RING(64, 64, 45, 5), "laser", 2.6)
    ic.lit(rows(lambda a: L([(64 + 34 * math.cos(a), 64 + 34 * math.sin(a)), (64 + 60 * math.cos(a), 64 + 60 * math.sin(a))], 5),
                [i * math.pi / 2 for i in range(4)]), "laser", 2.6)
    return ic


# ============================================================================
# 17. 界面图标（透明底，少零件、粗轮廓，24 像素也要能认）
# ============================================================================
def ui(w=112, h=112):
    return new(w, h)


def i_ui_tab_deploy():
    ic = ui()
    ic.add(E(64, 112, 38, 10), "iron", 3)
    a = np.radians(np.linspace(150, 390, 40))
    pin = Shape([(1, np.vstack([np.stack([64 + 37 * np.cos(a), 42 + 37 * np.sin(a)], 1), [(64, 112)]]))])
    ic.add(pin, "gold", 7)
    ic.add(E(64, 42, 22), "hole", 3, shadow=0)
    return ic.add(STAR(64, 42, 18), "red", 3, shadow=0)


def i_ui_tab_chars():
    ic = ui(104, 114)
    ic.add(RP([(12, 118), (16, 92), (40, 78), (88, 78), (112, 92), (116, 118)], 7), "olive", 6)
    ic.add(RP([(36, 82), (92, 82), (90, 118), (38, 118)], 3), "gun", 3, cut=rows(lambda i: R(40, 94 + i * 8, 48, 1.8), range(3)))
    ic.add(RP([(42, 36), (86, 36), (86, 62), (76, 84), (52, 84), (42, 62)], 8), "tan", 6)
    ic.add(R(32, 38, 12, 26, 5) + R(84, 38, 12, 26, 5), "gun", 3)
    ic.add(L([(38, 60), (54, 82), (74, 82), (90, 60)], 4.6), "black", 1.4)
    ic.tube(Shape([(1, curve([(32, 46), (31, 22), (46, 4), (64, 0), (82, 4), (97, 22), (96, 46), (84, 41), (64, 38), (44, 41)], True))]), "olive", r=22)
    ic.add(R(40, 40, 48, 19, 7), "gun", 3)
    return ic.lit(R(44, 43, 40, 13, 5), "visor", 6)


def i_ui_tab_talents():
    ic = ui()
    ic.add(L([(64, 92), (64, 24)], 8) + L([(64, 74), (20, 58), (20, 34)], 8) + L([(64, 74), (108, 58), (108, 34)], 8), "steel", 3)
    ic.add(REG(64, 92, 29, 6, 30), "gold", 5)
    ic.add(BOLT(64, 92, 38), "hole", 2, shadow=0)
    for x, y, m in ((20, 28, "brass"), (108, 28, "brass"), (64, 16, "green")):
        ic.add(R(x - 15, y - 15, 30, 30, 3).rot(45, x, y), "brass", 4)
        ic.add(R(x - 8, y - 8, 16, 16, 2).rot(45, x, y), m if m == "green" else "gun", 3, shadow=0)
    return ic


def i_ui_tab_stash():
    ic = ui()
    ic.add(R(10, 22, 108, 92, 5), "wood", 4, cut=R(10, 52, 108, 2) + R(10, 84, 108, 2))
    ic.add(L([(20, 104), (108, 32)], 14, False), "wood", 3)
    ic.add(R(8, 20, 112, 13, 2) + R(8, 103, 112, 13, 2) + R(8, 20, 13, 96, 2) + R(107, 20, 13, 96, 2), "brass", 3)
    return ic.rivets([(14.5, 26.5), (113.5, 26.5), (14.5, 109.5), (113.5, 109.5)], 3)


def i_ui_tab_base():
    ic = ui()
    ic.add(wrench(64, 64, 118, 14, -45), "steel", 4)
    q = _q(45)
    ic.add(q(R(57, 30, 14, 96, 5)), "wood", 5)
    return ic.add(q(RP([(34, 2), (86, 2), (100, 12), (100, 18), (86, 30), (34, 30)], 4)), "gold", 5)


def i_ui_tab_shop():
    ic = ui()
    ic.add(R(18, 50, 92, 64, 3), "brass", 4)
    ic.add(R(28, 64, 40, 34, 2) + R(78, 64, 22, 50, 2), "hole", 2, shadow=0)
    ic.lit(R(31, 67, 34, 28, 1), "lamp", 6)
    for i in range(5):
        x = 6 + i * 23.2
        ic.tube(RP([(x + 4 - i * 1.2, 14), (x + 23 - i * 1.2, 14), (x + 23.2, 46), (x + 23.2, 54), (x, 54), (x, 46)], [0, 0, 0, 9, 9, 0]),
                "red" if i % 2 == 0 else "white", r=9, height=0.6)
    return ic


def i_ui_tab_tasks():
    ic = ui()
    ic.add(R(18, 14, 92, 106, 7), "brass", 5)
    ic.add(R(28, 28, 72, 82, 2), "paper", 2, shadow=0.3)
    ic.add(R(42, 6, 44, 20, 6), "steel", 4)
    for i, y in enumerate((46, 68, 90)):
        ic.add(L([(36, y), (42, y + 6), (52, y - 7)], 5), "green" if i < 2 else "red", 1.6, shadow=0)
        ic.add(R(60, y - 3, 32, 6, 3), "gun", 1.6, shadow=0)
    return ic


def i_ui_tab_mall():
    """切面宝石：逐个刻面上色，明暗由固定光向决定。"""
    ic = ui()
    ic.add(P((26, 14), (102, 14), (126, 48), (64, 118), (2, 48)), "gun", 3)
    top, mid = [(30, 18), (52, 18), (76, 18), (98, 18)], [(7, 48), (40, 48), (88, 48), (121, 48)]
    faces = [((top[0], mid[0], mid[1]), 1.25), ((top[0], top[1], mid[1]), 1.6), ((top[1], top[2], mid[2], mid[1]), 1.35),
             ((top[2], top[3], mid[2]), 1.05), ((top[3], mid[3], mid[2]), 0.72), ((mid[0], mid[1], (64, 113)), 1.0),
             ((mid[1], mid[2], (64, 113)), 0.82), ((mid[2], mid[3], (64, 113)), 0.52)]
    for pts, k in faces:
        ic.add(P(*pts), "cyan", 1.0, shadow=0, decal=[(P(*pts), tuple(min(255, c * k) for c in (70, 172, 196)))])
    return ic


def i_ui_cash():
    ic = ui(114, 96)
    for i, y in enumerate((74, 62, 50)):
        ic.add(P((4, y), (34, y - 26), (124, y - 26), (94, y)) + P((4, y), (94, y), (94, y + 9), (4, y + 9))
               + P((94, y), (124, y - 26), (124, y - 17), (94, y + 9)), "green", 2.4)
        ic.add(P((36, y), (66, y - 26), (86, y - 26), (56, y)) + R(36, y, 20, 9), "paper", 1.4, shadow=0)
    for i in range(3):
        ic.add(E(96, 96 - i * 9, 25, 11), "gold", 3, cut=None if i < 2 else RING(96, 78, 17, 2, 7))
    return ic


def i_ui_exp():
    ic = ui()
    ic.add(REG(64, 64, 58, 6, 30), "brass", 6)
    ic.add(REG(64, 64, 45, 6, 30), "hole", 3, shadow=0)
    return chevrons(ic, 64, 32, 28, 2, 24, "amber", 13)


def i_ui_lock():
    ic = ui(96, 112)
    return padlock(ic, 64, 54, 1.0, "brass")


def i_ui_check():
    return ui(112, 96).add(L([(14, 66), (48, 100), (114, 24)], 22), "green", 7)


def i_ui_clock():
    ic = ui()
    ic.add(R(56, 0, 16, 16, 3), "steel", 3)
    ic.add(R(92, 14, 16, 10, 3).rot(45, 100, 19), "steel", 3)
    ic.tube(E(64, 68, 52), "brass", r=10)
    ic.add(E(64, 68, 40), "white", 3, shadow=0, cut=rows(lambda i: R(62, 32, 4, 9).rot(i * 30, 64, 68), range(12)))
    ic.add(L([(64, 68), (64, 40)], 7) + L([(64, 68), (84, 80)], 7), "hole", 2, shadow=0.3)
    return ic.add(E(64, 68, 6), "red", 3)


def i_ui_skull():
    return skull(ui(100, 112), 64, 64, 50, "white", bevel=8)


def i_ui_heart():
    ic = ui()
    ic.tube(heart(64, 64, 52), "red", r=26)
    return ic.add(B((30, 40), (40, 30), (52, 34), (42, 42), (36, 54)), "white", 2, shadow=0)


def i_ui_shield():
    ic = ui(98, 112)
    ic.add(shield(64, 64, 47, 54), "steel", 7)
    half = shield(64, 64, 35, 42)
    ic.add(half, "blue", 3, shadow=0.2)
    return ic.add(half, "cyan", 3, shadow=0, clip=R(0, 0, 64, 128))


def i_ui_ammo():
    ic = ui(104, 110)
    for x in (28, 64, 100):
        put_rounds(ic, cartridge(x, 116, 100, 28, "copper", "brass", 0.36))
    return ic


def i_ui_bag():
    ic = ui(96, 112)
    pack(ic, 18, 16, 92, 102, "canvas", 0.34, 12)
    ic.add(R(28, 68, 72, 42, 7), "canvas", 5, cut=R(32, 79, 64, 2.4))
    strap(ic, 38, 36, 10, 30)
    return strap(ic, 80, 36, 10, 30)


def i_ui_map():
    ic = ui(114, 104)
    ys = (22, 12, 22, 12)
    xs = (6, 44, 84, 122)
    for i in range(3):
        k = 1.06 if i % 2 == 0 else 0.86
        pts = ((xs[i], ys[i]), (xs[i + 1], ys[i + 1]), (xs[i + 1], ys[i + 1] + 94), (xs[i], ys[i] + 94))
        ic.add(P(*pts), "paper", 3, decal=[(P(*pts), (206 * k, 188 * k, 148 * k))])
    ic.add(SL([(18, 92), (36, 74), (52, 84), (70, 60), (92, 62)], 6), "red", 2, shadow=0)
    ic.add(L([(88, 28), (110, 50)], 8) + L([(110, 28), (88, 50)], 8), "red", 2, shadow=0.3)
    return ic.add(E(20, 90, 8), "gun", 3)


def i_ui_safehouse():
    ic = ui()
    ic.add(P((20, 60), (64, 26), (108, 60), (108, 116), (20, 116)), "brass", 4)
    ic.add(R(88, 16, 14, 30), "iron", 3)
    ic.add(P((0, 66), (64, 6), (128, 66), (118, 77), (64, 27), (10, 77)), "red", 4)
    ic.add(shield(64, 82, 25, 28), "gun", 4)
    return ic.add(L([(52, 81), (61, 91), (77, 70)], 8), "green", 2.6, shadow=0)


def i_ui_alarm():
    ic = ui()
    for a in (-160, -125, -90, -55, -20):
        t = math.radians(a)
        ic.lit(L([(64 + 47 * math.cos(t), 62 + 47 * math.sin(t)), (64 + 62 * math.cos(t), 62 + 62 * math.sin(t))], 7), "amber", 3)
    dome = Shape([(1, np.vstack([E(64, 60, 34, 34, 180, 360).ops[0][1], [(98, 92), (30, 92)]]))])
    ic.tube(dome, "red", r=22)
    ic.lit(R(56, 46, 16, 42, 7), "lamp", 6)
    ic.add(R(14, 90, 100, 26, 5), "steel", 5)
    return ic.rivets([(26, 103), (102, 103)], 4, "gun")


def i_ui_extract():
    ic = ui(118, 100)
    heli(ic, 62, 42, 0.94, "gold", "lens", "steel")
    return ic.add(P((62, 122), (36, 94), (52, 94), (52, 80), (72, 80), (72, 94), (88, 94)).flip(62).sc(1, -1, 62, 101), "green", 4)


def i_ui_squad():
    ic = ui(116, 100)
    for x, y, s, m in ((26, 32, 0.8, "iron"), (102, 32, 0.8, "iron"), (64, 18, 1.0, "gold")):
        bust(ic, x, y, s, m, m)
        ic.tube(Shape([(1, curve([(x - 23 * s, y + 28 * s), (x - 20 * s, y + 6 * s), (x, y - 4 * s), (x + 20 * s, y + 6 * s), (x + 23 * s, y + 28 * s),
                                  (x, y + 21 * s)], True))]), "steel" if m == "iron" else "brass", r=14)
    return ic


def i_ui_warning():
    ic = ui(116, 106)
    ic.add(RP([(64, 6), (124, 114), (4, 114)], 11), "hole", 4)
    ic.add(RP([(64, 15), (115, 109), (13, 109)], 8), "yellow", 5, shadow=0)
    return ic.add(RP([(55, 42), (73, 42), (69, 80), (59, 80)], 4) + E(64, 93, 7), "hole", 2, shadow=0)


def i_ui_star():
    ic = ui()
    pts = [(64 + r * math.cos(math.radians(-90 + i * 36)), 68 + r * math.sin(math.radians(-90 + i * 36))) for i in range(10)
           for r in ((60 if i % 2 == 0 else 26),)]
    # 五角星每个角拆成左右两个刻面，左亮右暗
    ic.add(P(*pts), "gold", 4)
    for i in range(0, 10, 2):
        for j, k in ((i - 1, 1.12), ((i + 1) % 10, 0.72)):
            tri = P((64, 68), pts[i], pts[j])
            ic.add(tri.sc(0.88, 0.88, 64, 68), "gold", 0.8, shadow=0, decal=[(tri, tuple(min(255, c * k) for c in (242, 184, 54)))])
    return ic


def i_ui_medal():
    ic = ui(92, 114)
    ic.add(P((30, 0), (54, 0), (76, 50), (56, 60)), "red", 3, cut=L([(42, 0), (66, 54)], 3))
    ic.add(P((98, 0), (74, 0), (52, 50), (72, 60)), "red", 3, cut=L([(86, 0), (62, 54)], 3))
    ic.add(E(64, 84, 38), "gold", 7)
    ic.add(E(64, 84, 28), "brass", 3, shadow=0.3)
    return ic.add(STAR(64, 84, 23), "gold", 4)


# ============================================================================
# 18. 编号收集与批量输出
# ============================================================================
PAINT = {tuple(k[2:].split("_", 1)): v for k, v in list(globals().items()) if k.startswith("i_") and callable(v)}
PAINT.update({("weapon", k): v for k, v in WEAPON.items()})

# 配置里没有英文编号的两类：材料按 recipes 的字段名，界面图标由界面脚本约定
MATERIALS = ["scrap", "chip", "antibiotic"]
UI_IDS = ["tab_deploy", "tab_chars", "tab_talents", "tab_stash", "tab_base", "tab_shop", "tab_tasks", "tab_mall", "cash", "exp",
          "lock", "check", "clock", "skull", "heart", "shield", "ammo", "bag", "map", "safehouse", "alarm", "extract", "squad",
          "warning", "star", "medal"]

COLLECT = """
local Gear, Loot   = require('configs.armor_and_throwables'), require('configs.loot_and_contracts')
local Depth, Meta  = require('configs.tactical_depth'), require('configs.meta_unlocks')
local Exped, Mods  = require('configs.expedition'), require('configs.comfort_modules')
local Store        = require('configs.platform_store')

local function sorted(list)
    local out = {}
    for id in next, list do
        out[#out + 1] = id
    end
    table.sort(out)
    return out
end
local function pick(list, get)
    local out = {}
    for _, v in ipairs(list) do
        out[#out + 1] = get(v)
    end
    return out
end
local skills, is_module = {}, {}
for _, c in next, Meta.CHARACTERS do
    if c.skill then
        skills[c.skill.id] = true
    end
end
for _, id in ipairs(Mods.ORDER) do
    is_module[id] = true
end
return {
    { 'weapon', sorted(require('configs.weapons').LIST) },
    { 'fort', sorted(require('configs.fortifications').LIST) },
    { 'armor', sorted(Gear.ARMORS) }, { 'throwable', sorted(Gear.THROWABLES) },
    { 'consumable', sorted(Loot.CONSUMABLES) }, { 'ammo', sorted(Loot.AMMO) }, { 'valuable', sorted(Loot.VALUABLES) },
    { 'gadget', sorted(Depth.MAP_GADGETS) }, { 'attachment', sorted(Depth.ATTACHMENTS) },
    { 'cargo', sorted(Exped.cargo) }, { 'building', pick(Exped.buildings, function(b) return b.id end) },
    { 'talent', sorted(Meta.TALENTS) }, { 'upgrade', sorted(Gear.CAMP_SHOP.upgrades) },
    { 'backpack', sorted(Meta.BACKPACKS) }, { 'skill', sorted(skills) },
    { 'module', pick(Mods.ORDER, function(id) return id end) }, { 'booster', sorted(Gear.CAMP_SHOP.boosters) },
    { 'sku', pick(Store.SKU_ORDER, function(id) return not is_module[id] and id or nil end) },
}
"""


def collect_ids():
    """返回 [(类别, [编号…])…]。"""
    from lupa.lua54 import LuaRuntime
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.globals().package.path = f"{MAP_ROOT.as_posix()}/?.lua;{REPO_ROOT.as_posix()}/?.lua"
    lua.execute("require('tools.y3_mock').install({ players = 0 })")
    groups = [(g[1], [str(v) for v in g[2].values()]) for g in lua.execute(COLLECT).values()]
    at = [k for k, _ in groups].index("building") + 1
    groups.insert(at, ("material", list(MATERIALS)))
    return groups + [("ui", list(UI_IDS))]


def render(job):
    kind, item = job
    name = f"{kind}_{item}"
    img = compose(PAINT[job](), zlib.crc32(name.encode()), bare=kind == "ui")
    path = OUT_DIR / f"{name}.png"
    img.save(path, optimize=True)
    return path.stat().st_size


def contact_sheet(groups, path):
    cols, cell, label, head, pad = 12, SIZE, 20, 34, 12
    height = pad + sum(head + -(-len(ids) // cols) * (cell + label + pad) for _, ids in groups)
    sheet = Image.new("RGB", (pad + cols * (cell + pad), height), (38, 34, 31))
    draw = ImageDraw.Draw(sheet)
    title, small = ImageFont.truetype(FONT, 20), ImageFont.truetype(FONT, 12)
    y = pad
    for kind, ids in groups:
        draw.text((pad, y), f"{kind}  ({len(ids)})", font=title, fill=(226, 184, 104))
        y += head
        for i, item in enumerate(ids):
            x, top = pad + i % cols * (cell + pad), y + i // cols * (cell + label + pad)
            icon = Image.open(OUT_DIR / f"{kind}_{item}.png")
            sheet.paste(icon, (x, top), icon)
            draw.text((x + cell / 2, top + cell + 2), item, font=small, fill=(206, 200, 190), anchor="ma")
        y += -(-len(ids) // cols) * (cell + label + pad)
    path.parent.mkdir(parents=True, exist_ok=True)
    sheet.save(path, optimize=True)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--only", help="只重画文件名含此关键字的图标，例如 weapon_ 或 akm")
    parser.add_argument("--sheet", type=Path, default=SHEET, help="总览图输出位置")
    parser.add_argument("--jobs", type=int, default=None, help="并行进程数，默认等于处理器核数")
    args = parser.parse_args()
    if hasattr(sys.stdout, "reconfigure"):
        sys.stdout.reconfigure(encoding="utf-8")
    start = time.time()
    groups = collect_ids()
    jobs = [(kind, item) for kind, ids in groups for item in ids]
    missing = [f"{k}_{i}" for k, i in jobs if (k, i) not in PAINT]
    if missing:
        print("以下编号还没有画法，请在本脚本里补上对应的 i_<类别>_<编号>（枪械为 w_<编号>）：\n  " + "\n  ".join(missing))
        return 1
    wanted = [j for j in jobs if not args.only or args.only in "_".join(j)]
    if not wanted:
        print(f"没有图标的文件名包含「{args.only}」")
        return 1
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    with ProcessPoolExecutor(args.jobs) as pool:
        list(pool.map(render, wanted, chunksize=4))
    names = {f"{k}_{i}.png" for k, i in jobs}
    absent = sorted(n for n in names if not (OUT_DIR / n).exists())
    if absent:
        print(f"已重画 {len(wanted)} 枚；还缺 {len(absent)} 枚，请先完整跑一次再出总览图")
        return 0
    contact_sheet(groups, args.sheet)
    total = sum((OUT_DIR / n).stat().st_size for n in names)
    print(f"已画 {len(wanted)} 枚，图标共 {len(names)} 枚 / {total / 1048576:.2f} MB，用时 {time.time() - start:.1f} 秒")
    for kind, ids in groups:
        print(f"  {kind:<11}{len(ids)}")
    stale = sorted(p.name for p in OUT_DIR.glob("*.png") if p.name not in names and not p.name.startswith("city_"))
    if stale:
        print("配置里已不存在、可以删除的旧图：" + "、".join(stale))
    return 0


if __name__ == "__main__":
    sys.exit(main())
