from pathlib import Path
from lupa.lua54 import LuaRuntime
import re,json,random,collections,math
import sys
seed=582
random.seed(seed)
root=Path(__file__).resolve().parents[1]
assets=root/'assets/hutong'
d=Path(sys.argv[1])
d.mkdir(exist_ok=True)
source=(assets/'layout-template.txt').read_text(encoding='utf8')
rows=re.findall('[01234]{72}',source)
cells=list(''.join(rows))
def xy(i):return ((i%72-35.5)*1.4,(i//72-35.5)*1.4)
def index(x,z):return round(x/1.4+35.5)+72*round(z/1.4+35.5)
def flood(s):
 dist={s:0};q=collections.deque([s])
 while q:
  p=q.popleft()
  for i in (p+1,p-1,p+72,p-72):
   if 0<=i<5184 and abs(i%72-p%72)<2 and cells[i] in '04' and i not in dist:
    dist[i]=dist[p]+1;q.append(i)
 return dist
lua=LuaRuntime()
lua.globals().package.path = (root.parents[1] / '?.lua').as_posix()
lua.execute('DeadzoneCoastalScene=true')
cfg=lua.execute((root/'configs/city_blocks.lua').read_text(encoding='utf8'))
g=lua.eval("require('shared.scripts.world.city_generator')")[0]
l=g.generate(cfg,cfg.editor_seed)
marks={k:index(p.x/100,p.y/100) for k,p in l.landmarks.items()}
start=marks['squad_spawn']; original=flood(start)
# © OpenStreetMap contributors https://www.openstreetmap.org/copyright (ODbL)
osm=json.loads((assets/'osm.json').read_text(encoding='utf8'))
paths=[];samples=[];links=[]
for w in osm['elements']:
 name=w['tags'].get('name','支巷')
 pts=[((p['lon']-116.39687)*85300/5+98/5,(39.9356-p['lat'])*111200/5) for p in w['geometry']]
 width=3 if name=='南锣鼓巷' else 2 if name!='支巷' else 1.4
 line=[]
 for (x,z),(u,v) in zip(pts,pts[1:]):
  length=math.hypot(u-x,v-z);n=math.ceil(length/.62)
  for k in range(n):
   a=x+(u-x)*k/n;b=z+(v-z)*k/n
   if abs(a)>78 or not -62<=b<=74:continue
   line.append((a,b,math.degrees(math.atan2(v-z,u-x)),width,name))
 if len(line)>3:
  paths.append(line);samples.extend(line);links.append([w['id'],name,pts])
print(len(paths),len(samples),len(set(p[4] for p in samples if p[4]!='支巷')))
(d/'roads.json').write_text(json.dumps({'attribution':'© OpenStreetMap contributors https://www.openstreetmap.org/copyright (ODbL)','ways':links},ensure_ascii=False),encoding='utf8')
# Cache signed distance to the street edges at half-metre resolution.
from functools import lru_cache
@lru_cache(None)
def clearance(x,z):
 return min(math.hypot(x-a,z-b)-w for a,b,ang,w,name in samples)
def road(x,z):return clearance(round(x*2)/2,round(z*2)/2)
paint=[]
def brush(x,z,t,r=1):paint.append(dict(x=64+round(x/2),z=64+round(z/2),texture_type=t,radius=r))
for x in (-56,0,56):
 for z in (-40,16,72):brush(x,z,176,15)
for x,z,r in [(-52,-38,7),(-26,-54,6),(44,-46,5),(54,36,9),(-64,28,7),(-12,60,7),(8,34,4),(-22,9,3),(-12,-25,3)]:
 brush(x,z,87,r)
 for k in range(6):brush(x+random.randint(-r,r)*2,z+random.randint(-r,r)*2,87,2)
 if r>=5:brush(x,z,145,r-2)
layers={}
for a,b,ang,w,name in samples:
 x,z=round(a/2),round(b/2)
 if w==3:
  for dx in (-1,0,1):layers[x+dx,z]=1
 elif w==2:
  layers.setdefault((x,z),186)
  if abs(math.cos(math.radians(ang)))>.7:layers.setdefault((x,z+(1 if b>z*2 else -1)),186)
 else:layers.setdefault((x,z),87)
for (x,z),t in layers.items():brush(x*2,z*2,t)
C=random.choice;U=random.uniform;items=[]
def add(m,n,x,z,s=1,a=0,tilt=0):
 v=dict(name='槐巷_'+n+str(len(items)+1),model_id=m,pos_m=[round(x,2),0,round(z,2)],scale=[s]*3 if type(s)!=list else s,yaw_deg=round(a%360,2))
 if tilt:v['roll_deg']=tilt
 items.append(v)
special=set()
for b in l.blocks.values():
 if b.template in ('vault','checkpoint','overpass','helipad'):
  special.update((b.by*10+2+j)*72+b.bx*10+2+i for j in range(8) for i in range(8))
for i in range(5184):
 if i not in special:cells[i]='0'
 elif cells[i]=='1':
  x,z=xy(i)
  add(C([200686,200662,200874]),'警戒',x,z,.66,90 if cells[i+72]=='1' else 0)
original=flood(start)
protected={i+a+72*b for i in marks.values() for a in range(-1,2) for b in range(-1,2)}
protected.update(index(x,z) for x,z in [(0,0),(-6,-6),(5,3),(-4,6),(7,7),(2,6)])
barriers={}
def place(path,kind):
 if any(i in protected or cells[i]!='0' for i in path):return False
 for i in path:cells[i]='1'
 reach=flood(start)
 if any(i not in reach for i in marks.values()) or len(reach)<sum(v in '04' for v in cells)-8:
  for i in path:cells[i]='0'
  return False
 if kind!='楼':barriers.update({i:kind for i in path})
 return True

build=[];ruins=[];yards=[]
# Frontage plots follow each sampled tangent. Keep objectives and corners open.
for line in sorted(paths,key=lambda t:-t[0][3]):
 for side in (-1,1):
  for x,z,angle,w,name in line[random.randrange(4): :4]:
   theta=math.radians(angle)
   offset=side*(w+3.65)
   u=x-offset*math.sin(theta);v=z+offset*math.cos(theta)
   u,v=[(round(t/1.4-.5)+.5)*1.4 for t in (u,v)]
   if abs(u)>70 or v<-59 or v>67 or 47<max(abs(u),abs(v))<54:continue
   if any(max(abs(u-p),abs(v-q))<5.32 for p,q in build):continue
   if road(u,v)<2.64:continue
   if abs(u-12)<6 and abs(v-31)<5:continue
   if max(abs(u),abs(v))<47:
    i=index(u,v);foot=[i+72*b+a for a in (-1,0,1) for b in (-1,0,1)]
    if special.intersection(foot) or not place(foot,'楼'):continue
   build.append((u,v))
   yaw=angle+(180 if side>0 else 0)
   k=random.random()
   if k<.22:
    ruins.append((u,v))
    add(C([208490,208580,208597,208600,208603]),'坍塌院落',u,v,.49,yaw)
    for a,b in [(-1.55,0),(0,1.55),(1.5,.7)]:
     add(C([206359,206361,200662,100234]),'断墙',u+a,v+b,.46,90 if a else 0,C([-14,9,15]))
    add(206465,'倒梁',u+.42,v-.8,.67,yaw+38,26)
    add(205156,'焦痕',u,v,1.2,yaw)
   else:
    shop=w==3 or random.random()<.27
    m=C([100054,100055,100251,100253,100257]) if shop else C([100056,100254,100256,100261])
    damaged=k<.69
    add(m,'危楼' if damaged else ('旧店' if shop else '民居'),u,v,[.67,round(U(.62,.94) if damaged else U(.87,1.22),2),.67],yaw,C([-7,5,-4,6]) if damaged else 0)
    a=u+side*math.sin(theta)*2.14;b=v-side*math.cos(theta)*2.14
    if damaged:
     add(C([206604,206465,200662]),'封板',a,b,.62,yaw+U(-16,16),C([22,-20,34]))
     add(C([205154,205155,205156]),'烟渍',a,b,.88,yaw)
     add(C([200883,200884,40010,206465]),'散落物',a+.52,b-.49,.44,yaw+45)
    elif shop:add(C([200917,200913,201123]),'旧招牌',a,b,.5,yaw)
    else:add(C([100001,200009]),'院树',a,b,.31,yaw)
print('houses',len(build),'inner',sum(max(abs(x),abs(z))<47 for x,z in build),'ruins',len(ruins))
for x,z,vertical in [(-17,15,1),(33,-32,1),(20,8,0),(-9,-16,1),(5,31,1),(-34,-5,1),(39,46,1)]:
 i=index(x,z);step=72 if vertical else 1
 strip=[i+k*step for k in range(-3,4)]
 if place(strip,'封路'):
  for j,m in [(1,200742),(4,200738),(6,200669)]:
   u,v=xy(strip[j]);add(m,'街垒',u,v,.61,vertical*90+U(-9,9))
print('closures',len(barriers)//7)
ends=[]
for _ in range(60000):
 if len(ends)>=6:break
 p=random.randrange(8,64)+random.randrange(8,64)*72
 if cells[p]!='1' or p in barriers:continue
 a=random.choice([1,-1,72,-72]);b=72 if abs(a)==1 else 1
 if any(cells[p+b*k]!='1' for k in [-1,0,1]):continue
 depth=random.randrange(3,6)
 zone=[p+a*t+b*k for t in range(1,depth+2) for k in range(-2,3)]
 if any(road(*xy(p+a*t))<-.4 for t in range(1,depth+1)):continue
 if any(i in protected or cells[i]!='0' for i in zone):continue
 if any(math.dist(xy(p),xy(e))<12 for e in ends):continue
 if place([p+a*t+b*k for t in range(1,depth+1) for k in [-2,2]],'后巷'):
  ends.append(p+2*a)
reach=flood(start)
print('barriers',len(barriers),'alleys',len(ends),'exits',[(k,original[v],reach[v]) for k,v in marks.items() if k.startswith('extract')])
assert len(ends)>=1 and all(i in reach for i in ends)
used=set(marks.values());used.update(ends)
for key in ['crates','spawns','prop_slots']:
 match=re.search('local '+key+r' = \{([0-9,]+)\}',source)
 ids=list(map(int,match[1].split(',')))
 pinned=set()
 if key=='crates':
  for e in ends:
   j=min((j for j in range(len(ids)) if j not in pinned),key=lambda j:math.dist(xy(ids[j]),xy(e)))
   ids[j]=e;pinned.add(j)
 for j,i in enumerate(ids):
  if j in pinned:continue
  if i not in reach or i in used:
   i=min((v for v in reach if v not in used),key=lambda v:math.dist(xy(i),xy(v)))
   ids[j]=i
  used.add(i)
 source=source.replace(match[0],'local '+key+' = {'+','.join(map(str,ids))+'}')
it=iter(''.join(cells[i:i+72]) for i in range(0,5184,72))
source=re.sub('[01234]{72}',lambda _:next(it),source)
(d/'avenue.lua').write_text(source,encoding='utf8')



for i,k in sorted(barriers.items()):
 if k=='后巷':
  x,z=xy(i)
  add(C([200662,200662,200686,200680]),'后巷',x,z,.68,90 if i+72 in barriers or i-72 in barriers else 0)


def clear(x,z):
 if max(abs(x),abs(z))<50 and (cells[index(x,z)]!='0' or index(x,z) in protected):return False
 if any(max(abs(x-u),abs(z-v))<2.7 for u,v in build):return False
 return True
decor=[]
for line in paths:
 for j,(x,z,angle,w,name) in enumerate(line):
  if w==3 and j%8==0:add(205148,'残线',x,z,.95,angle)
  if j%23==4:add(C([205150,205151,205161]),'旧路面',x,z,.58,angle)
  if j%16!=2:continue
  off=w*C([-1,1]);a=x-off*math.sin(math.radians(angle));b=z+off*math.cos(math.radians(angle))
  if not clear(a,b) or any(math.dist((a,b),q)<4 for q in decor):continue
  decor.append((a,b))
  add(C([100213,200707,200009,100002,201323]),'巷口',a,b,.5,angle)
for x,z,m,n in [(10,31,200863,'急救站'),(12,34,200864,'急救站'),(16,33,200626,'手术灯'),(37,1,201107,'通信塔'),(-26,24,201147,'撤离雷达'),(10,-27,200861,'临时营地'),(-36,-39,200867,'岗哨'),(11,-24,200686,'补给'),(-22,29,200740,'警车'),(27,7,200738,'警车'),(17,40,200743,'弃车'),(24,-44,200742,'货车')]:
 for dx,dz in [(0,0),(2,0),(-2,0),(0,-2),(0,2),(3,2),(-3,-2)]:
  a=x+dx;b=z+dz
  if clear(a,b) and road(a,b)>0 and all(math.dist((a,b),q)>2.5 for q in decor):
   add(m,n,a,b,.5,0);decor.append((a,b));break
for j in range(11):
 x=-64+j*12
 for z in [-60,-57]:
  if clear(x,z):add(C([200908,200654]),'港区',x,z,.63)
for _ in range(150):
 x=U(-69,69);z=U(-57,67)
 if clear(x,z) and road(x,z)>3.3 and any(math.dist((x,z),q)<10 for q in [(-52,-38),(54,36),(-64,28),(-12,60),(-22,9),(8,34)]):
  add(C([100001,100002,200009,40010]),'荒院',x,z,U(.35,.66))
print(len(items),len(paint),collections.Counter(re.sub('[0-9]','',v['name']) for v in items))
for n,v in [('items',items),('ground',paint)]:
 (d/(n+'.json')).write_text(json.dumps(v,ensure_ascii=False),encoding='utf8')
