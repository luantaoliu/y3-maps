-- 雾松岭。曲线路面、坡度和建筑来自同一次烘焙，运行时只生成物资与刷新位。
local ROOT = (...):match('^(.*)configs%.') or ''
local fixed = require(ROOT .. 'configs.ridge_data')
local spec = require(ROOT .. 'configs.city_blocks')
local Gen = require(ROOT .. 'shared.scripts.world.city_generator')
local Flow = require(ROOT .. 'shared.scripts.world.city_flow')
local Prng = require(ROOT .. 'shared.scripts.world.prng')
local Ridge = { seed = fixed.seed }

local function district(x, y)
    if y < -1600 and x > -1300 then return 'lab' end
    if y < -700 or (x < -2300 and y < 1200) then return 'civic' end
    if x > 1800 then return 'industrial' end
    if y > 1900 or x < -2600 then return 'residential' end
    return 'downtown'
end

-- 字符分别对应碰撞、地表。密林山岩在编辑器已摆好，运行时不用重复生成模型。
local tiles = {
    ['#'] = {1,0}, ['='] = {0,3}, ['.'] = {0,1}, ['+'] = {0,6},
    i = {0,5}, D = {4,4}, G = {3,1},
}

local alley_supplies = { {'tier2_green',3}, {'tier4_purple',1}, {false,2} }

function Ridge.generate(data, cache_rng, chosen, supply_rng)
    data = data or fixed
    local w, cell = #data.rows, spec.cell_size
    local scale = spec.width / w
    local origin = -(w*cell)//2
    local rng = Prng.new(data.seed)
    local l = {
        seed=data.seed, width=w, cell=cell, origin=origin, skeleton='ridge',
        cells={}, surface={}, zone={}, skins={}, blocks={}, corner={0,1},
        crates={}, prop_slots={}, spawns={}, landmarks={}, doors={},
        safehouses={}, gates={}, barricades={}, covers={},
    }
    -- 大图增加候选位置，保持每局实际刷怪和物资预算由玩法配置控制。
    local density = math.max(1, math.sqrt(w / spec.width))
    local flow = setmetatable({
        spawns = math.floor(spec.spawns * density),
        prop_slots = math.floor(spec.prop_slots * density),
    }, { __index = spec })
    local ctx = { w=w, spec=flow, layout=l, cells=l.cells, zone=l.zone,
                  surface=l.surface, used={}, plan={}, mark={} }
    function ctx.center(i)
        return origin+(i-1)%w*cell+cell//2, origin+(i-1)//w*cell+cell//2
    end
    local function point(i)
        local x,y=ctx.center(i)
        return { x=x, y=y, district=l.zone[i] }
    end
    for y,row in ipairs(data.rows) do
        for x=1,w do
            local i=(y-1)*w+x
            local tile=tiles[row:sub(x,x)]
            l.cells[i],l.surface[i]=tile[1],tile[2]
            local px, py = ctx.center(i)
            l.zone[i]=district(px * scale, py * scale)
            ctx.plan[i]=tile[2]==6 and 0 or tile[2]
        end
    end
    local selected = {}
    for _,site in ipairs(data.sites) do
        local key,i=site[1],site[3]*w+site[2]+1
        local candidate = chosen and chosen[key]
        if candidate then
            i = candidate[3]*w+candidate[2]+1
            selected[i] = true
        end
        local p=point(i)
        if candidate then p.exit_kind=candidate[1] end
        l.landmarks[key],ctx.used[i]=p,true
        if key=='squad_spawn' or key:match('^safehouse_') then
            p.key,p.doors,p.floor=key,{i-w*2,i+w*2},{}
            for v=-1,1 do
                for u=-1,1 do
                    table.insert(p.floor,i+v*w+u)
                end
            end
            table.insert(l.safehouses,p)
        end
    end
    -- 保留整条巷道，禁止普通刷怪位和事件占用。未启用的阵地独立抽取共享补给。
    l.alley_redirect, l.alley_supplies = {}, {}
    for _,alley in ipairs(data.alleys or {}) do
        local center = alley[2]*w+alley[1]+1
        local road = alley[4]*w+alley[3]+1
        for _,index in ipairs(alley[5]) do
            ctx.used[index], l.alley_redirect[index] = true, road
        end
        if not selected[center] and supply_rng then
            local preset = supply_rng:weighted(alley_supplies)
            if preset then
                local box=point(center)
                box.preset=preset
                table.insert(l.alley_supplies, box)
            end
        end
    end
    for _,line in ipairs(data.gates) do
        local mid=line[1+#line//2]
        local gate=point(mid)
        gate.cells,gate.vertical=line,line[2]-line[1]==w
        local offset=gate.vertical and 1 or w
        local steps=Gen.distances(l,ctx.center(mid-offset))
        gate.detour=assert(steps[mid+offset], '闸门没有绕行路线')
        for _,i in ipairs(line) do l.skins[i]='gate' end
        table.insert(l.gates,gate)
    end
    -- 每局抽取林间补给点。复制列表，避免打乱已加载的地图数据。
    local caches = { table.unpack(data.caches or {}) }
    if cache_rng and (data.cache_count or #caches) < #caches then
        cache_rng:shuffle(caches)
        -- 优先抽齐不同等级，每个等级内仍按本局种子随机。
        local seen, first, rest = {}, {}, {}
        for _, coords in ipairs(caches) do
            local tier = coords[3] or 2
            table.insert(seen[tier] and rest or first, coords)
            seen[tier] = true
        end
        for _, coords in ipairs(rest) do table.insert(first, coords) end
        caches = first
    end
    l.cache_guards = {}
    for n=1,data.cache_count or #caches do
        local coords = caches[n]
        local i = coords[2]*w + coords[1] + 1
        local crate = point(i)
        crate.theme, crate.hidden, crate.loot_zone = 'precinct', true, 'red'
        crate.cache_tier = coords[3] or 2
        table.insert(l.crates, crate)
        for _, offset in ipairs({-3,3,3*w}) do
            table.insert(l.cache_guards, point(i+offset))
        end
        for dz=-4,4 do
            for dx=-4,4 do ctx.used[i+dz*w+dx]=true end
        end
    end
    -- 物资分布在林缘、营地和林径。避开公路中心、闸门、复活点。
    local candidates,count={},{}
    for i,k in ipairs(l.cells) do
        if k==0 and not ctx.used[i] and l.surface[i]~=3 then
            candidates[#candidates+1]=i
        end
    end
    for _,i in ipairs(rng:shuffle(candidates)) do
        local zone=l.zone[i]
        if (count[zone] or 0)<math.floor(20 * density) then
            local crate=point(i)
            crate.theme=rng:weighted(spec.districts[zone].themes)
            table.insert(l.crates,crate)
            count[zone]=(count[zone] or 0)+1
            ctx.used[i]=true
        end
    end
    Flow.prop_slots(ctx,rng)
    Flow.spawns(ctx,rng)
    return l
end
return Ridge
