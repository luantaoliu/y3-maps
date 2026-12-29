"""山地撤离候选点与单入口阵地。所有坐标使用碰撞格，距离使用米。"""
import math
import random

from build_ridge import route

DIRECTIONS = ((1, 0), (-1, 0), (0, 1), (0, -1))
KINDS = ("alley", "road", "village", "bank")


def neighbors(p):
    return [(p[0]+dx, p[1]+dz) for dx, dz in DIRECTIONS]


def add_alleys(m, cell):
    """先检查完整轮廓和一圈碰撞，再写入。补给支路和闸门均已生成。"""
    cfg = m.cfg
    if not cfg.alley_count:
        return []
    rng = random.Random(cfg.seed ^ 0xAD71)
    starts = sorted({m.cell(*p) for p in m.road})
    rng.shuffle(starts)
    steps = route(m.mask, m.start)
    results = []
    half = round((cfg.alley_width / cell - 1) / 2)
    radius = cfg.alley_radius / cell
    disk = [(a,b) for a in range(-math.ceil(radius), math.ceil(radius)+1)
            for b in range(-math.ceil(radius), math.ceil(radius)+1) if math.hypot(a,b) <= radius]
    lengths = list(range(math.ceil(cfg.alley_min_length/cell), math.floor(cfg.alley_max_length/cell)+1))
    if not lengths:
        raise ValueError("巷道长度范围内没有完整碰撞格")
    for x,y in starts:
        if len(results) >= cfg.alley_count:
            break
        if m.mask.get((x,y)) != "=" or (x,y) not in steps:
            continue
        if (steps[x,y]*cell < cfg.exit_spawn_gap or any(math.dist((x,y), q)*cell < 11 for q in m.sites.values())):
            continue
        for dx,dy in rng.sample(DIRECTIONS,4):
            def pos(s,t=0):
                return x+s*dx-t*dy, y+s*dy+t*dx

            mouth = next((s for s in range(1,7) if pos(s) not in m.mask), None)
            if mouth is None or any(m.mask.get(pos(s)) not in ("=", "+", ".") for s in range(mouth)):
                continue
            rng.shuffle(lengths)
            for length in lengths:
                end = pos(length)
                ex,ez = m.world(*end)
                if abs(ex)+cfg.alley_radius+3 >= cfg.width/2 or abs(ez)+cfg.alley_radius+3 >= cfg.height/2:
                    continue
                if math.dist(end,m.start)*cell < cfg.exit_spawn_gap or any(
                    math.dist(end,q)*cell < cfg.exit_spacing for q in m.alleys):
                    continue
                if any(m.bank(*m.world(*pos(s))) < 2.5 for s in range(mouth,length+1)):
                    continue
                room = {pos(length+a,b) for a,b in disk}
                lane = {pos(s,t) for s in range(mouth,length+1) for t in range(-half,half+1)}
                cells = room | lane
                if not cells.isdisjoint(m.mask):
                    continue
                border = {q for p in cells for q in neighbors(p) if q not in cells}
                if any(q in m.mask and q not in [pos(mouth-1,t) for t in range(-half,half+1)] for q in border):
                    continue
                # 入口横截面必须完整接上主路，不允许从斜角或闸门漏入。
                if any(m.mask.get(pos(mouth-1,t)) not in ("=", "+", ".") for t in range(-half,half+1)):
                    continue
                for p in sorted(cells):
                    m.mask[p] = "+" if p in room else "."
                for s in range(length+1):
                    m.trails.add(*m.world(*pos(s)))
                m.camps.add(ex,ez)
                m.poi_patches.append((ex,ez,cfg.alley_radius,231,"林间窄巷阵地"))
                for a,b in sorted(border):
                    if (a,b) in m.mask or (a+b)%2:
                        continue
                    stone = not cfg.forest_density or rng.random() < 0.27
                    m.add("山岩" if stone else "林木", rng.choice([40120,40121,103397] if stone else
                          [100258,100259,100530,100531]), *m.world(a,b), rng.uniform(.76,1), rng.randrange(360))
                for sign,kind,model in [(1,"路灯",100213),(-1,"货垛",200686)]:
                    offset = sign*(cfg.alley_radius-1)
                    m.add(kind,model,ex-dy*offset,ez+dx*offset,0.8,rng.randrange(360))
                m.alleys.append(end)
                results.append([*end,x,y,sorted(j*m.w+i+1 for i,j in cells)])
                break
            else:
                continue
            break
    return results


def select_candidates(m, cell, caches, exits, costs):
    """按地形分组，先取稀缺的点。所有入选位置两两保持间距。"""
    c = m.cfg
    min_walk = 0.3 * max(c.width,c.height)
    gap = c.exit_spacing / cell
    spawn_gap = c.exit_spawn_gap / cell
    reserved = [p for k,p in m.sites.items() if k not in exits] + list(caches)
    chosen = []
    pools = {kind: [] for kind in KINDS}
    for q in m.alleys:
        if costs[q]>=min_walk:
            pools['alley'].append(q)
    protected = {i for alley in m.alley_data for i in alley[4]}
    for p,distance in costs.items():
        if distance<min_walk or p[1]*m.w+p[0]+1 in protected:
            continue
        if m.mask[p] not in '=+.' or math.dist(p,m.start)<spawn_gap:
            continue
        if any(math.dist(p,q)*cell < 7 for q in reserved) or any(math.dist(p,q)*cell < 12 for q in m.alleys):
            continue
        if not all(m.mask.get(q) in ('=','+','.') for q in neighbors(p)):
            continue
        x,z = m.world(*p)
        if any(math.dist((x,z),v)<=11 for v in m.villages):
            pools['village'].append(p)
        if m.bank(x,z)<8:
            pools['bank'].append(p)
        if m.mask[p]=='=':
            pools['road'].append(p)
    def take(kind, count):
        pool = pools[kind]
        for _ in range(count):
            if not pool:
                break
            choice = max(pool,key=lambda p: min((math.dist(p,q) for q in chosen),default=math.dist(p,m.start)))
            chosen.append(choice)
            result.append([kind,*choice])
            for name,points in pools.items():
                pools[name] = [p for p in points if math.dist(p,choice)>=gap and p!=choice]
            pool=pools[kind]
    result = []
    take('alley',c.alley_candidates)
    take('village',c.village_candidates)
    take('bank',c.bank_candidates)
    take('road',c.road_candidates)
    # 有限空间优先保证普通出口够用，避免概率为零时被迫选中窄巷。
    target = c.village_candidates+c.bank_candidates+c.road_candidates
    for kind in ('road','bank','village'):
        if getattr(c,kind+'_candidates')>0:
            take(kind,target-sum(row[0]!='alley' for row in result))
    return result


def validate_exits(data, cfg, steps, mask, start, cell):
    if 'exit_candidates' not in data and 'alleys' not in data:
        return  # 兼容已发布的固定场景包
    candidates, alleys = data['exit_candidates'], data['alleys']
    if not isinstance(candidates,list) or not isinstance(alleys,list):
        raise ValueError('撤离候选与窄巷必须是数组')
    w = len(data['rows'])
    occupied, ends = set(), set()
    for x,y,a,b,indices in alleys:
        if (not all(type(i)==int for i in (x,y,a,b)) or not isinstance(indices,list)
                or not all(type(i)==int and 1<=i<=w*w for i in indices) or mask.get((a,b))!='='):
            raise ValueError('窄巷格或巷外主路坐标无效')
        cells = {((i-1)%w,(i-1)//w) for i in indices}
        if (x,y) not in cells or not cells<=steps.keys() or cells & occupied or len(cells)!=len(indices):
            raise ValueError('窄巷区域重叠或不可达')
        if len(route(dict.fromkeys(cells,'+'),(x,y)))!=len(cells):
            raise ValueError('窄巷内部断路')
        edge = {q for p in cells for q in neighbors(p) if q in mask and q not in cells}
        if not edge or len(edge)>math.ceil(cfg.alley_width/cell) or len(route(dict.fromkeys(edge,'+'),min(edge)))!=len(edge):
            raise ValueError('窄巷必须只有一个连续入口')
        occupied.update(cells)
        ends.add((x,y))
    chosen = []
    for kind,x,y in candidates:
        q = (x,y)
        if (kind not in KINDS or type(x)!=int or type(y)!=int or q not in steps or
                (kind=='alley' and q not in ends) or (kind!='alley' and q in occupied)):
            raise ValueError('撤离候选类型、坐标或连通性无效')
        if math.dist(q,start)*cell < cfg.exit_spawn_gap or any(math.dist(q,p)*cell<cfg.exit_spacing for p in chosen):
            raise ValueError('撤离候选间距不足或离出生点过近')
        chosen.append(q)
    if sum(row[0]!='alley' for row in candidates)<cfg.extraction_count:
        raise ValueError('普通撤离候选不足，请降低间距或扩大地图')
