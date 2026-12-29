local ROOT = (...):match('^(.*)scripts%.') or ''
local Check = require(ROOT .. 'scripts.core.loot_checks')
local Defaults = require(ROOT .. 'configs.rogue_affixes')
local Affix = {}
function Affix.generate(kind, rarity, rng, rules)
    if rules == nil then rules=Defaults end
    assert(type(rules)=='table' and type(rules.tiers)=='table','缺少词条品质配置 tiers')
    local tier=assert(rules.tiers[rarity],'未配置词条品质 '..tostring(rarity))
    local pool=rules[kind]
    local n=Check.array(pool,'词条池')
    Check.integer(tier.min,'tier.min',0)
    Check.integer(tier.max,'tier.max',tier.min)
    assert(tier.max<=n,'词条数超过词条池容量')
    if rng==nil then rng=math.random end
    assert(type(rng)=='function','词条 rng 必须为函数')
    local function index(count)
        local v=rng()
        assert(type(v)=='number' and v>=0 and v<1,'词条 rng 必须返回 [0,1) 内的数')
        return math.floor(v*count)+1
    end
    local mod={names={},values={}}
    if tier.scale~=nil then
        assert(type(tier.scale)=='number' and tier.scale>0 and tier.scale<math.huge,'tier.scale 必须为有限正数')
        local size=Check.array(rules.elements,'elements')
        assert(size>0,'化学属性池不能为空')
        local e=rules.elements[index(size)]
        mod.element,mod.name,mod.scale=e.id,e.name,tier.scale
        if kind=='armor' then
            mod.channel,mod.resistance=e.resist,rules.resistance*tier.scale
        elseif e.pen then
            mod.pen=e.pen*tier.scale
        else
            mod.on_hit={stimulus=e.stimulus,power=e.power*tier.scale,radius=e.radius*tier.scale,
                squad_power=0,freeze=e.freeze,push=e.push,strip=e.strip,wet_radius=e.wet_radius}
        end
    end
    local count=tier.min
    if tier.max>count then count=count+index(tier.max-count+1)-1 end
    local available={table.unpack(pool)}
    for i=1,count do
        local row=table.remove(available,index(#available))
        local key=Check.id(row[2],'词条效果')
        assert(row[3]~=nil and mod.values[key]==nil,'重复或无效的词条 '..key)
        mod.names[i],mod.values[key]=row[1],row[3]
    end
    return mod
end
return Affix
