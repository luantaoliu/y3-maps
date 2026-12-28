"""真实街道坐标 → 城市骨架。

    python tools/build_city_skeletons.py                 由 tools/city_sources/ 重新生成 configs/city_skeletons.lua
    python tools/build_city_skeletons.py --preview 目录   顺便画一张检查图（需要 Pillow）
    python tools/build_city_skeletons.py --import 文件.json 名称 纬度 经度 半径米
                                                          把一份 Overpass 导出的数据裁剪后存进 tools/city_sources/

处理步骤：经纬度换算成米 → 整体转正 → 按道路等级画进方格 → 清掉重复的并行小路和毛刺。
生成器在游戏里只读方格，不需要联网，也不需要经纬度。

数据来自 OpenStreetMap，© OpenStreetMap contributors，按 ODbL 1.0 使用。
骨架只保留街道走向，不带任何真实地名。
"""

import json
import math
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SOURCES = ROOT / 'tools' / 'city_sources'
TARGET = ROOT / 'configs' / 'city_skeletons.lua'

# 每个骨架：来源文件、每格代表多少米、方格边长、视野中心相对数据中心的偏移（米，东为正、北为正）、气质
# narrow = 哪些等级整体降一级（原图上次干路太密的老城，全按主街画会变成一片空地）
SITES = [
    dict(id='lilong',   source='shanghai_oldtown', scale=4.6, size=104, shift=(0, 0),     note='江南老城厢：密集里弄，横平竖直'),
    dict(id='harbor',   source='qingdao_port',     scale=5.0, size=104, shift=(0, 0), narrow=(),     note='滨海老港：斜坡街道与里院'),
    dict(id='arcade',   source='guangzhou_xiguan', scale=4.6, size=104, shift=(0, 0),     note='岭南骑楼街：长街配窄巷'),
    dict(id='hillside', source='chongqing_shibati', scale=4.8, size=104, shift=(0, -45),  note='山城梯坎：弯折的台阶巷'),
    dict(id='terrace',  source='tianjin_wudadao',  scale=6.0, size=104, shift=(0, 0), narrow=('tertiary',),    note='北方租界区：错落街廓'),
    dict(id='baroque',  source='harbin_daowai',    scale=5.0, size=104, shift=(0, 0), narrow=('tertiary',),    note='东北圈楼：大院套小院'),
    dict(id='avenue',   source='harbin_daoli',     scale=5.4, size=104, shift=(0, 0), narrow=('tertiary',),    note='东北大街：主街带成排辅街'),
    dict(id='hutong',   source='beijing_dashilar', scale=4.8, size=104, shift=(0, 0),     note='北方胡同：狭长、岔口多'),
]

MAIN = {'trunk', 'primary', 'secondary', 'tertiary', 'primary_link', 'secondary_link', 'tertiary_link'}
STREET = {'residential', 'unclassified', 'living_street', 'pedestrian'}
LANE = {'service', 'footway', 'path', 'steps', 'track', 'alley'}
SKIP_FOOTWAY = {'sidewalk', 'crossing', 'traffic_island', 'access_aisle'}


def klass(tags):
    """道路等级：3 主街，2 次街，1 小巷，0 不要（高架、隧道、人行道）。"""
    kind = tags.get('highway')
    if tags.get('tunnel') not in (None, 'no') or tags.get('bridge') not in (None, 'no'):
        return 0
    if tags.get('indoor') == 'yes' or tags.get('area') == 'yes' or tags.get('footway') in SKIP_FOOTWAY:
        return 0
    if tags.get('service') in ('parking_aisle', 'drive-through'):
        return 0
    try:
        if int(tags.get('layer', '0')) != 0:
            return 0
    except ValueError:
        return 0
    return 3 if kind in MAIN else 2 if kind in STREET else 1 if kind in LANE else 0


def import_source(path, name, lat, lon, half):
    data = json.loads(Path(path).read_text(encoding='utf-8'))
    ways = []
    for e in data['elements']:
        k = klass(e.get('tags', {}))
        if k and len(e.get('geometry') or []) > 1:
            ways.append([k, e['tags']['highway'], [[round(g['lat'], 6), round(g['lon'], 6)] for g in e['geometry']]])
    SOURCES.mkdir(exist_ok=True)
    head = {'license': '© OpenStreetMap contributors, ODbL 1.0, https://www.openstreetmap.org/copyright',
            'lat': lat, 'lon': lon, 'half': half}
    body = ',\n'.join(json.dumps(w, separators=(',', ':')) for w in ways)
    text = json.dumps(head, ensure_ascii=False)[:-1] + ', "ways": [\n' + body + '\n]}\n'
    (SOURCES / f'{name}.json').write_text(text, encoding='utf-8', newline='\n')
    print(f'{name}: {len(ways)} 条道路')


def load(source, narrow):
    data = json.loads((SOURCES / f'{source}.json').read_text(encoding='utf-8'))
    kx = 111320 * math.cos(math.radians(data['lat']))
    return [(k - (kind in narrow), [((lon - data['lon']) * kx, (data['lat'] - lat) * 111200) for lat, lon in line])
            for k, kind, line in data['ways']]


def main_angle(ways):
    """整张路网最主要的走向（0~90 度），按长度投票。"""
    votes = [0.0] * 90
    for k, line in ways:
        for (x0, y0), (x1, y1) in zip(line, line[1:]):
            length = math.hypot(x1 - x0, y1 - y0)
            angle = math.degrees(math.atan2(y1 - y0, x1 - x0)) % 90
            for d in range(-3, 4):
                votes[(int(angle) + d) % 90] += length * k * (4 - abs(d))
    best = max(range(90), key=lambda i: votes[i])
    return best if best <= 45 else best - 90


def simplify(points, tol):
    if len(points) < 3:
        return points
    (x0, y0), (x1, y1) = points[0], points[-1]
    dx, dy = x1 - x0, y1 - y0
    n = math.hypot(dx, dy)
    far, at = -1.0, 0
    for i in range(1, len(points) - 1):
        px, py = points[i]
        d = abs((px - x0) * dy - (py - y0) * dx) / n if n else math.hypot(px - x0, py - y0)
        if d > far:
            far, at = d, i
    if far <= tol:
        return [points[0], points[-1]]
    return simplify(points[:at + 1], tol)[:-1] + simplify(points[at:], tol)


def staircase(a, b):
    """两点间走成横平竖直的折线：接近正交的只折一次，真正的斜街每两格以上折一次。"""
    (x0, y0), (x1, y1) = a, b
    dx, dy = x1 - x0, y1 - y0
    long_x = abs(dx) >= abs(dy)
    major, minor = (abs(dx), abs(dy)) if long_x else (abs(dy), abs(dx))
    sx, sy = (dx > 0) - (dx < 0), (dy > 0) - (dy < 0)
    cells = [(x0, y0)]
    steps = 1 if 0 < minor <= 2 else min(minor, max(1, major // 3))
    done = 0
    for i in range(1, major + 1):
        x, y = cells[-1]
        cells.append((x + sx, y) if long_x else (x, y + sy))
        # 走过 (2j+1)/2steps 时折一次
        want = 0 if not steps else minor * ((2 * i * steps // major + 1) // 2) // steps
        while done < want:
            x, y = cells[-1]
            cells.append((x, y + sy) if long_x else (x + sx, y))
            done += 1
    return cells


def stamp(grid, cells, k):
    n = len(grid)
    span = {1: (0,), 2: (0, 1), 3: (-1, 0, 1)}[k]
    for x, y in cells:
        for ox in span:
            for oy in span:
                if 0 <= x + ox < n and 0 <= y + oy < n:
                    grid[y + oy][x + ox] = max(grid[y + oy][x + ox], k)


def fresh(grid, cells, k):
    """去掉贴着同级道路并排走的部分：双向分开画的大街只留一条，贴着大街的小巷不画。"""
    n, r = len(grid), {1: 2, 2: 3, 3: 5}[k]
    far = [i for i, (x, y) in enumerate(cells) if not any(
        grid[j][i2] >= k for j in range(max(0, y - r), min(n, y + r + 1)) for i2 in range(max(0, x - r), min(n, x + r + 1)))]
    if len(far) > len(cells) * 0.4 or k > 1 and len(cells) <= 2 * r + 2:
        return cells
    # 有一截是新的：连同两头的接口一起留下，免得大路中间断开
    return cells[max(0, far[0] - r - 2):far[-1] + r + 3] if k > 1 and far else []


def clean(grid):
    n = len(grid)
    around = ((1, 0), (-1, 0), (0, 1), (0, -1))

    def at(x, y):
        return grid[y][x] if 0 <= x < n and 0 <= y < n else 0

    # 两条并行大路之间只剩一两格的隔离带并进路面
    for _ in range(2):
        fill = []
        for y in range(n):
            for x in range(n):
                if not grid[y][x]:
                    h = min(at(x - 1, y) or at(x - 2, y), at(x + 1, y) or at(x + 2, y))
                    v = min(at(x, y - 1) or at(x, y - 2), at(x, y + 1) or at(x, y + 2))
                    if max(h, v) >= 2:
                        fill.append((x, y, max(h, v)))
        for x, y, k in fill:
            grid[y][x] = k
    # 三格以内的断头毛刺去掉；碰到边界的不算断头
    for x in range(n):
        for y in range(n):
            path, cx, cy = [], x, y
            while grid[cy][cx] == 1 and 0 < cx < n - 1 and 0 < cy < n - 1:
                links = [(cx + dx, cy + dy) for dx, dy in around if at(cx + dx, cy + dy) and (cx + dx, cy + dy) not in path]
                if len(links) != 1 or len(path) >= 3:
                    break
                path.append((cx, cy))
                cx, cy = links[0]
            links = sum(1 for dx, dy in around if at(cx + dx, cy + dy))
            if path and len(path) < 3 and links > 2:
                for px, py in path:
                    grid[py][px] = 0


def build(site):
    ways = load(site['source'], site.get('narrow', ()))
    angle = math.radians(-main_angle(ways))
    ca, sa = math.cos(angle), math.sin(angle)
    n, m = site['size'], site['scale']
    east, north = site['shift']
    grid = [[0] * n for _ in range(n)]

    def place(p):
        x, y = p[0] - east, p[1] + north
        return (x * ca - y * sa) / m + n / 2, (x * sa + y * ca) / m + n / 2

    lines = []
    for k, line in ways:
        pts = [tuple(map(round, p)) for p in simplify([place(p) for p in line], 0.9)]
        cells = []
        for a, b in zip(pts, pts[1:]):
            if a != b:
                cells += staircase(a, b)
        if cells:
            lines.append((k, cells))
    lines.sort(key=lambda t: (-t[0], -len(t[1])))
    for k, cells in lines:
        stamp(grid, fresh(grid, cells, k), k)
    clean(grid)
    return grid


def write_lua(built):
    out = ['''--[[
    城市骨架：真实老城区的街道走向，由 tools/build_city_skeletons.py 生成，请勿手改本文件的字符以外的部分
    ================================================================
    字符：  .  街廓（盖楼的地方）   1  小巷（1 格宽）   2  次街   3  主街
    生成器每局挑一张，再裁一块 72×72 的窗口并随机旋转翻转，所以同一张骨架也能裁出很多座城。
    想改哪条巷子，直接改字符即可；想换城市，见工具文件开头的说明。

    街道数据来自 OpenStreetMap
    © OpenStreetMap contributors — https://www.openstreetmap.org/copyright
    本文件属于衍生数据库，按 Open Database License (ODbL) 1.0 提供。
]]

return {''']
    for site, grid in built:
        out.append(f"    -- {site['note']}")
        out.append(f"    {{ id = '{site['id']}', size = {site['size']}, rows = {{")
        for row in grid:
            out.append("        '" + ''.join('.123'[c] for c in row) + "',")
        out.append('    } },')
    out.append('}\n')
    TARGET.write_text('\n'.join(out), encoding='utf-8', newline='\n')


def preview(built, folder):
    from PIL import Image, ImageDraw
    scale, cols = 5, 4
    n = max(s['size'] for s, _ in built) * scale
    rows = (len(built) + cols - 1) // cols
    sheet = Image.new('RGB', (cols * (n + 12), rows * (n + 30)), '#0d1013')
    pen = ImageDraw.Draw(sheet)
    colors = ['#57504a', '#8ee3cf', '#d8c9a0', '#ffb347']
    for i, (site, grid) in enumerate(built):
        ox, oy = (i % cols) * (n + 12), (i // cols) * (n + 30)
        share = [sum(r.count(k) for r in grid) / len(grid) ** 2 for k in range(4)]
        pen.text((ox + 4, oy + 6), f"{site['id']} {site['scale']}m/cell  lane {share[1]:.0%} street {share[2]:.0%} main {share[3]:.0%}", fill='white')
        for y, row in enumerate(grid):
            for x, c in enumerate(row):
                pen.rectangle((ox + x * scale, oy + 26 + y * scale, ox + (x + 1) * scale - 1, oy + 25 + (y + 1) * scale), fill=colors[c])
    path = Path(folder) / 'skeletons.png'
    sheet.save(path)
    print(path)


def main():
    args = sys.argv[1:]
    if args[:1] == ['--import']:
        import_source(args[1], args[2], float(args[3]), float(args[4]), float(args[5]))
        return
    built = [(site, build(site)) for site in SITES]
    write_lua(built)
    print(f'{TARGET.relative_to(ROOT)}：{len(built)} 张骨架')
    if args[:1] == ['--preview']:
        preview(built, args[1])


if __name__ == '__main__':
    main()
