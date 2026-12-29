"""雾松岭。用世界坐标（米）设计公路、林径、坡面和营地，再导出 Y3 地形和玩法格。"""
from collections import Counter
from functools import lru_cache
import argparse
import json
import math
from pathlib import Path
import random

ROOT = Path(__file__).resolve().parents[1]
PACK = ROOT / 'assets/scenes/ridge.json'
DATA = ROOT / 'configs/ridge_data.lua'
SEED = 582951
# 山麓旧公路绕过东侧石脊，折回西部急救站，再攀上北部鞍口。
HIGHWAY = [(-60,47),(-43,43),(-31,39),(-21,29),(-8,26),(6,31),
           (22,39),(34,38),(41,30),(39,22),(29,17),(14,15),
           (5,9),(-4,-2),(-16,-5),(-30,1),(-40,0),(-44,-9),
           (-38,-19),(-28,-25),(-15,-24),(-5,-18),(5,-17),
           (16,-23),(22,-35),(31,-42),(46,-42),(59,-46)]
TRACKS = [
    [(-35,41),(-42,31),(-39,23),(-30,16),(-32,8),(-38,1)],
    [(-21,29),(-17,20),(-6,15),(-1,7),(-5,-3)],
    [(20,38),(14,31),(16,24),(29,17)],
    [(40,26),(44,13),(37,3),(26,-1),(22,-13),(16,-23)],
    [(8,12),(13,5),(26,-1)],
    [(-36,-21),(-40,-33),(-28,-42),(-14,-38),(-8,-20)],
    [(1,-17),(2,-30),(12,-39),(24,-38)],
    [(37,3),(41,-8),(34,-20),(38,-29),(32,-42)],
]
# 空地中心、半径。相邻建筑只出现在补给站，山脊中段留给森林。
CAMPS = [(-38,39,9), (34,29,10), (-35,-10,10), (4,4,8),
         (36,-39,10), (-27,-41,6), (36,3,6)]
HUTS = dict(squad_spawn=(-38,36), safehouse_1=(6,2), safehouse_2=(-33,-12), safehouse_3=(31,27))
MARKS = dict(extract_tunnel=(-40,24), extract_hospital=(-40,-12), extract_overpass=(39,25),
             extract_helipad=(38,-39), vault=(-26,-41), comms_hub=(13,5),
             switch_1=(-20,30),switch_2=(-32,-24),switch_3=(36,3),
             site_1=(22,38),site_2=(-5,14),site_3=(-28,-10),site_4=(21,-33),
             site_5=(-31,16),site_6=(-17,-4))
# 仅五座封闭式建筑。另有四个敞顶避难点。
CABINS = [(-44,39,100056,13), (29,34,200848,12), (-38,-6,100254,-16),
          (30,-37,100261,22), (-28,-45,100261,-12)]


def spline(nodes):
    """沿 Catmull-Rom 曲线取密集样本，沿弧长均匀布置路侧物件。"""
    pts = [nodes[0], *nodes, nodes[-1]]
    line = []
    for i in range(1, len(pts)-2):
        for step in range(32):
            t = step/32
            def axis(a,b,c,d):
                return (2*b + (c-a)*t + (2*a-5*b+4*c-d)*t*t + (3*b-a-3*c+d)*t**3)/2
            line.append(tuple(axis(*v) for v in zip(*pts[i-1:i+3])))
    return line + [nodes[-1]]


ROAD = spline(HIGHWAY)
PATHS = [p for nodes in TRACKS for p in spline(nodes)]


def nearest(x,z,path):
    return math.sqrt(min((x-a)*(x-a)+(z-b)*(z-b) for a,b in path))


@lru_cache(None)
def distances(x,z):
    return nearest(x,z,ROAD), nearest(x,z,PATHS), min(math.hypot(x-a,z-b)-r for a,b,r in CAMPS)


def smooth(t):
    t = min(1,max(0,t))
    return t*t*(3-2*t)


def height(x,z):
    # 北高南低。公路切进山腹，林径从缓坡穿过，营地压平。
    road, path, camp = distances(x,z)
    base = 0.083*(62-z) + 0.65*math.sin((x+z)/18)
    for a,b,r in CAMPS:
        weight = smooth((r+3-math.hypot(x-a,z-b))/5)
        base += weight*(0.083*(62-b)+0.65*math.sin((a+b)/18)-base)
    rough = math.sin(.33*x+.07*z)*math.cos(.27*z)+.54*math.sin(.47*z-.15*x)
    rock = 5.6 + 2.8*math.sin(.11*x-.08*z) + 1.9*math.cos(.14*z+.12*x) + rough
    ridge = smooth(min((road-4.5)/9,(path-2.3)/7,(camp-0.3)/6))
    return round(100*(base+max(1.6,rock)*ridge))


def terrain():
    cells = []
    for i in range(65):
        for j in range(65):
            x,z = (i-32)*2,(j-32)*2
            r,t,c = distances(x,z)
            h = height(x,z)
            noise = math.sin(.35*x+.17*z) + math.cos(.29*z-.14*x)
            if r < 3.15:
                tex = 1
            elif t < 1.65:
                tex = 186
            elif c < -1:
                tex = 229 if z > -30 else 211
            elif r < 4.45 or t < 2.35:
                tex = 231
            elif h - 8.3*(62-z) > 395+noise*85:
                tex = 211 if noise < .8 else 229
            else:
                tex = 226 if noise > .65 else 227 if noise > -.8 else 145
            cells.append(dict(x=i,z=j,texture_type=tex,radius=1,detail_height=h))
    return cells


def grid(x,z):
    return int(x/1.4+36), int(z/1.4+36)


def world(x,z):
    return (x-35.5)*1.4, (z-35.5)*1.4


def route(mask, start):
    queue = [start]
    steps = {start:0}
    for x,z in queue:
        for p in ((x+1,z),(x-1,z),(x,z+1),(x,z-1)):
            if p not in steps and mask.get(p,'#') not in '#G':
                steps[p] = steps[x,z]+1
                queue.append(p)
    return steps


def layout():
    # # 山岩或建筑，= 公路，. 林径，+ 口袋空地，D 避难所门，G 有绕路的捷径闸门。
    mask,items = {}, []
    for i in range(72):
        for j in range(72):
            x,z = world(i,j)
            r,t,c = distances(x,z)
            if min(i,j,71-i,71-j)==0:
                k = '#'
            elif r < 3.45:
                k = '='
            elif t < 1.95:
                k = '.'
            elif r < 5.65 or t < 3.4 or c < .9:
                k = '+'
            else:
                k = '#'
            mask[i,j] = k
    for x,z,m,yaw in CABINS:
        items.append(('林舍',m,x,z,.82,yaw))
        for i,j in mask:
            a,b = world(i,j)
            if abs(a-x) < 2.9 and abs(b-z) < 2.35:
                mask[i,j]='#'
    for x,z in HUTS.values():
        a,b=grid(x,z)
        x,z=world(a,b)
        for u in range(-2,3):
            for v in range(-2,3):
                if abs(u)==2 or abs(v)==2:
                    mask[a+u,b+v]='D' if u==0 else '#'
                else:
                    mask[a+u,b+v]='i'
        for s in (-1,1):
            items.append(('掩体',200663,x+s*2.8,z,(3.52,1.48,1.9),90))
            for d in (-1,1):
                items.append(('掩体',200663,x+s*1.4,z+d*2.8,(.75,1.48,1.9),0))
    start=grid(*HUTS['squad_spawn'])
    reached=route(mask,start)
    for key,p in {**MARKS,**HUTS}.items():
        assert grid(*p) in reached, (key,p,grid(*p))
    for p in mask.keys()-reached.keys():
        mask[p]='#'
    # 在山径的狭处实测绕行距离，禁止封死主路和营地。
    gates=[]
    for trail in TRACKS:
        candidates=[]
        for x,z in spline(trail)[::6]:
            i,j=grid(x,z)
            if mask[i,j]!='.': continue
            for dx,dz in [(1,0),(0,1)]:
                line=[(i,j)]
                for sign in (-1,1):
                    for n in range(1,7):
                        p=i+sign*n*dx,j+sign*n*dz
                        if mask.get(p,'#')=='#': break
                        line.append(p)
                if not 3 <= len(line) <= 5 or any(mask[p] not in '.+' for p in line):
                    continue
                if any(math.dist((i,j),g[0]) < 14 for g in gates):
                    continue
                old={p:mask[p] for p in line}
                for p in line: mask[p]='G'
                steps=route(mask,(i-dz,j-dx))
                detour=steps.get((i+dz,j+dx),0)
                if 18 <= detour <= 95 and len(steps)==len(reached)-len(line):
                    candidates.append((detour,line))
                mask.update(old)
        if candidates:
            _,line=max(candidates)
            gates.append(line)
            for p in line: mask[p]='G'
            reached=route(mask,start)
        if len(gates)==4: break
    assert len(gates)>=2
    assert all(grid(*p) in reached for p in MARKS.values())
    return mask,items,gates


def serialize(mask,gates):
    rows = [''.join(mask[x,z] for x in range(72)) for z in range(72)]
    out = ['-- 由 tools/build_ridge.py 生成。行从北到南，和地形共用坐标。',
           'return {',f'    seed = {SEED},','    rows = {']
    out += [f"        '{s}'," for s in rows]
    out += ['    },','    sites = {']
    for key,pos in {**HUTS,**MARKS}.items():
        a,b=grid(*pos)
        out.append(f"        {{ '{key}', {a}, {b} }},")
    out += ['    },','    gates = {']
    for line in gates:
        out.append('        { '+', '.join(str(j*72+i+1) for i,j in sorted(line))+' },')
    return '\n'.join(out+['    },','}', ''])


def scenery(mask, fixed):
    rng=random.Random(SEED)
    items,counts=[],Counter()

    def add(kind,model,x,z,scale,yaw):
        counts[kind]+=1
        if isinstance(scale,(float,int)): scale=[scale]*3
        items.append(dict(name=f'dz_city_{kind}{counts[kind]}',model_id=model,
                          pos_m=[round(x,3),0,round(z,3)],scale=[round(v,3) for v in scale],
                          yaw_deg=round(yaw%360,3)))
    for obj in fixed: add(*obj)

    # 里程而非格点驱动中线、护栏和警示桩。岔路和空地不设栏。
    arc=0
    next_dash=next_rail=next_lamp=0
    for (x,z),(u,v) in zip(ROAD,ROAD[1:]):
        length=math.hypot(u-x,v-z)
        arc+=length
        dx,dz=(u-x)/length,(v-z)/length
        angle=-math.degrees(math.atan2(dz,dx))
        r,t,c=distances(x,z)
        if arc>=next_dash:
            if t>2.2: add('旧中线',200698,x,z,(.71,.055,.115),angle)
            next_dash=arc+3.1
        if arc>=next_rail:
            # 只在下坡侧的急弯断续设栏。
            side=1 if dx>0 else -1
            px,pz=x-dz*3.62*side,z+dx*3.62*side
            if distances(px,pz)[1]>4 and c>1 and (abs(x)>28 or abs(dz)>.48):
                add('山道护栏',200663,px,pz,(1.17,.75,.76),angle)
            next_rail=arc+2.75
        if arc>=next_lamp and c<3 and t>3:
            px,pz=x+dz*3.75,z-dx*3.75
            if mask.get(grid(px,pz))=='+':
                add('路灯',100213,px,pz,.71,angle)
                next_lamp=arc+10
    # 山顶停机坪，另两处物资集散点用旧车辨识。
    x,z=MARKS['extract_helipad']
    for sign in (-1,1):
        add('停机坪',200698,x+sign*1.1,z,(1.94,.045,.25),90)
    add('停机坪',200698,x,z,(1.17,.045,.25),0)
    for x,z,a in [(-31,42,67),(25,34,120),(-43,-16,27),(35,-35,86)]:
        add('旧车',200951,x,z,.51,a)
    # 按坡面成团落林，临路使用矮树、岩石和灌木。地形深处的大树形成轮廓线。
    used=[]
    for _ in range(4800):
        x,z=rng.uniform(-62,62),rng.uniform(-62,62)
        if any((x-a)**2+(z-b)**2<11.8 for a,b in used): continue
        r,t,c=distances(x,z)
        edge=min(r-4.9,t-3.0,c)
        if edge<0.7 or mask.get(grid(x,z),'#')!='#': continue
        if math.cos(.26*x+.15*z)+math.sin(.27*z-.06*x)<-1.34 and rng.random()<.84: continue
        used.append((x,z))
        size=rng.uniform(.72,1.13)
        if edge<2.0:
            size*=.75
        if rng.random()<.17 or (edge<2 and rng.random()<.33):
            add('山岩',rng.choice([40120,40121,103397]),x,z,size*rng.uniform(.62,1.16),rng.randrange(360))
        else:
            pine = rng.random()<.42
            tree = 103030 if pine else rng.choice([40001,40004,40004,200009,40008])
            size*=.52 if pine else 1
            add('林木',tree,x,z,(size,size*rng.uniform(.93,1.38),size),rng.randrange(360))
        if len(used)>=665: break
    for x,z in used[::3]:
        a,b=x+rng.uniform(-1.6,1.6),z+rng.uniform(-1.6,1.6)
        if abs(a)<63 and abs(b)<63 and mask.get(grid(a,b),'#')=='#':
            add('灌丛',100533,a,b,rng.uniform(.65,1.41),rng.randrange(360))
    # 成片的次生林，避开岔口、营地和可行走格。保留山脊裸岩和林间空隙。
    for cx,cz,radius in [(-17,-15,14),(-2,-34,10),(9,-8,12),(31,-14,12),
                         (-22,10,13),(7,21,10),(31,28,11),(-44,15,10),(-5,42,14)]:
        for _ in range(230):
            x,z=rng.gauss(cx,radius*.55),rng.gauss(cz,radius*.55)
            if max(abs(x),abs(z))>49 or math.hypot(x-cx,z-cz)>radius: continue
            if mask.get(grid(x,z))!='#': continue
            if any((x-a)**2+(z-b)**2<4.65 for a,b in used): continue
            r,t,c=distances(x,z)
            if min(r-5.8,t-3.6,c-1.5)<0: continue
            used.append((x,z))
            model=rng.choice([40001,40004,103030,103030])
            size=rng.uniform(.68,1.02)*(.52 if model==103030 else 1)
            add('林木',model,x,z,(size,size*rng.uniform(.83,1.16),size),rng.randrange(360))
    print(dict(counts),round(arc),'米')
    return items


def build():
    mask,fixed,gates=layout()
    cells=terrain()
    ground=[{k:v for k,v in c.items() if k!='detail_height'} for c in cells]
    items=scenery(mask,fixed)
    result=dict(tag='dz_city',map=1,seed=SEED,plan='ridge',items=items,
                textures=sorted({c['texture_type'] for c in cells}),ground=ground,
                heights=[c['detail_height'] for c in cells])
    return result,serialize(mask,gates)


if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true')
    result,data=build()
    serialized=json.dumps(result,ensure_ascii=False,separators=(',',':'))+'\n'
    if parser.parse_args().check:
        if DATA.read_text(encoding='utf8')!=data or PACK.read_text(encoding='utf8')!=serialized:
            raise SystemExit('雾松岭地形与脚本不同步')
    else:
        DATA.write_text(data,encoding='utf8',newline='\n')
        PACK.write_text(serialized,encoding='utf8',newline='\n')
