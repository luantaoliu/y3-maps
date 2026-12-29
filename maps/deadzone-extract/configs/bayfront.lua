-- 滨海都会 · 海关大道。场景打包和游戏只读这一份街区与占地，不从模型反推碰撞。
local ROOT = (...):match('^(.*)configs%.') or ''
local Prng = require(ROOT .. 'shared.scripts.world.prng')
local Flow = require(ROOT .. 'shared.scripts.world.city_flow')
local Gen = require(ROOT .. 'shared.scripts.world.city_generator')
local spec = require(ROOT .. 'configs.city_blocks')
local Bay = { seed = 582950 }

-- 从西北角起逐行。每格街区 13×13，V 把街面转到东西两侧，背街小巷也随之转向。
-- 两排楼从左到右排列，数字表示每间门面宽度，留空处是装卸场或广场。
local blocks = {
    { 'civic',        'H', '65',  '56', 'extract_hospital' },
    { 'civic',        'V', '65',  'S',  'switch_2', 'safehouse_2' },
    { 'lab',          'H', '56',  '65', 'site_4', nil, true },
    { 'lab',          'V', '65',  '',   'extract_helipad' },
    { 'civic',        'H', '56',  '65', 'vault', nil, true },
    { 'downtown',     'V', 'S',   '434','comms_hub', 'safehouse_1' },
    { 'downtown',     'H', '65',  '344','site_2' },
    { 'lab',          'V', '65',  '56' },
    { 'residential',  'V', '56',  '65', 'switch_1' },
    { 'downtown',     'H', '443', '65', 'site_6' },
    { 'downtown',     'V', '434', '56', nil, nil, true },
    { 'industrial',   'H', '65',  'S',  'switch_3', 'safehouse_3' },
    { 'residential',  'H', '56',  'S',  'site_5', 'squad_spawn' },
    { 'residential',  'V', '65',  '56', 'extract_tunnel' },
    { 'industrial',   'H', '65',  '56', 'site_1', nil, true },
    { 'industrial',   'H', '65',  '',   'extract_overpass' },
}
local starts = { 2, 19, 40, 57 }

function Bay.generate()
    local w, cell = spec.width, spec.cell_size
    local origin = -(w * cell) // 2
    local rng = Prng.new(Bay.seed)
    local l = {
        seed = Bay.seed, width = w, cell = cell, origin = origin, skeleton = 'bayfront',
        cells = {}, surface = {}, zone = {}, skins = {}, blocks = {}, corner = {0, 1},
        crates = {}, prop_slots = {}, spawns = {}, landmarks = {}, doors = {},
        safehouses = {}, gates = {}, barricades = {}, covers = {}, footprints = {},
    }
    local ctx = { spec = spec, w = w, layout = l, cells = l.cells, surface = l.surface,
                  zone = l.zone, used = {}, plan = {}, mark = {} }
    local function index(x, y) return y * w + x + 1 end
    local function center(i)
        return origin + (i-1)%w*cell + cell//2, origin + (i-1)//w*cell + cell//2
    end
    ctx.center = center
    local function point(i)
        local x, y = center(i)
        ctx.used[i] = true
        return {x=x, y=y, district=l.zone[i]}
    end
    local function street(x)
        if x >= 32 and x < 40 then return 3 end
        if x >= 15 and x < 19 or x >= 53 and x < 57 then return 2 end
        return 1
    end
    for y=0,w-1 do
        for x=0,w-1 do
            local i = index(x,y)
            local road = math.max(street(x),street(y))
            local zone = y < 36 and (x < 36 and 'civic' or 'lab')
                or (x < 36 and 'residential' or 'industrial')
            l.zone[i] = road == 3 and 'downtown' or zone
            l.cells[i], l.surface[i], ctx.plan[i] = 0, road, road
        end
    end
    local function footprint(kind, x, y, dx, dy, yaw)
        for b=y,y+dy-1 do
            for a=x,x+dx-1 do
                local i = index(a,b)
                assert(l.cells[i]==0 and not ctx.used[i], '街区占地冲突')
                l.cells[i], l.surface[i], ctx.plan[i] = 1, 0, -1
                if kind=='car' then l.skins[i]='car' end
            end
        end
        local f = {kind=kind, x=x, y=y, w=dx, h=dy, yaw=yaw, zone=l.zone[index(x,y)]}
        table.insert(l.footprints,f)
        return f
    end
    local function crate(i)
        local a = point(i)
        a.theme = rng:weighted(spec.districts[a.district].themes)
        table.insert(l.crates,a)
    end
    for n,b in ipairs(blocks) do
        local x,y = starts[(n-1)%4+1], starts[(n-1)//4+1]
        local vertical = b[2]=='V'
        local function at(u,v)
            return index(x+(vertical and v or u), y+(vertical and u or v))
        end
        local function rect(kind,u,v,du,dv,yaw)
            if vertical then return footprint(kind,x+v,y+u,dv,du,(270-yaw)%360) end
            return footprint(kind,x+u,y+v,du,dv,yaw)
        end
        for v=0,12 do
            for u=0,12 do
                local i = at(u,v)
                l.zone[i], l.surface[i], ctx.plan[i] = b[1], 6, 0
                if v>=5 and v<=7 then l.surface[i],ctx.plan[i]=1,1 end
            end
        end
        if b[5] then
            local offset = b[5] == 'extract_helipad' and 9 or 6
            l.landmarks[b[5]] = point(at(6,offset))
        end
        if n==1 then l.landmarks.site_3=point(at(1,6)) end
        for row=1,2 do
            local v = row==1 and 1 or 8
            local yaw = row==1 and 180 or 0
            local line = b[2+row]
            if line=='S' then
                -- 两端各一间铺面，中央救援站有前后门。
                rect('shop',1,v,3,4,yaw)
                rect('shop',9,v,3,4,yaw)
                local house = point(at(6,v+2))
                house.key,house.floor,house.doors=b[6],{},{}
                l.landmarks[house.key]=house
                table.insert(l.safehouses,house)
                for _,u in ipairs({4,8}) do rect('parapet',u,v,1,4,90) end
                for _,k in ipairs({v,v+3}) do
                    for _,u in ipairs({5,7}) do rect('parapet',u,k,1,1,0) end
                    local door = at(6,k)
                    l.cells[door]=4
                    table.insert(house.doors,door)
                end
                for k=v+1,v+2 do
                    for u=5,7 do
                        local i = at(u,k)
                        l.surface[i]=5
                        table.insert(house.floor,i)
                    end
                end
                crate(at(5,v+1))
            else
                local u=1
                for span in line:gmatch('%d') do
                    local length=tonumber(span)
                    rect(length<5 and 'shop' or b[1],u,v,length,4,yaw)
                    u=u+length
                end
            end
        end
        if b[7] then
            local gate = point(at(2,6))
            gate.cells,gate.vertical,gate.detour={},not vertical,24
            for v=5,7 do
                local i=at(2,v)
                l.cells[i],l.skins[i]=3,'gate'
                table.insert(gate.cells,i)
            end
            table.insert(l.gates,gate)
        end
        for _,u in ipairs({1,5,10}) do
            for _,v in ipairs({5,7}) do crate(at(u,v)) end
        end
    end
    -- 沿路缘停车，主十字路口和斑马线留空。
    local function car(x,y,vertical)
        local a,b=vertical and 1 or 2,vertical and 2 or 1
        footprint('car',x,y,a,b,vertical and 0 or 90)
        table.insert(l.covers,{x=origin+x*cell+a*cell//2,y=origin+y*cell+b*cell//2,vertical=vertical})
    end
    for _,s in ipairs({6,24,45,62}) do
        car(s,33,false)
        car(38,s,true)
        car(15,s,true)
        car(s,56,false)
    end
    car(43,38,false)
    car(33,9,true)
    car(65,16,false)
    car(55,24,true)
    -- 码头货场的箱垛集中在南侧，留出救援机进场空地。
    footprint('freight',59,66,3,2,0)
    footprint('freight',66,66,2,3,90)
    footprint('freight',59,68,2,1,0)
    Flow.prop_slots(ctx,rng)
    Flow.spawns(ctx,rng)
    local reached=Gen.flood(l,l.landmarks.squad_spawn.x,l.landmarks.squad_spawn.y)
    for i=1,w*w do
        assert(Gen.is_solid(l,i) or reached[i], '街区存在孤立可走格 '..i)
    end
    return l
end
return Bay
