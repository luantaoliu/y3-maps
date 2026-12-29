local ROOT = (...):match('^(.*)scripts%.') or ''
local Config = require(ROOT .. 'configs.merchant')
local Gear = require(ROOT .. 'configs.rogue_gear')
local Ranks = require(ROOT .. 'configs.loot_tables').rank
local readers = {
    weapon = require(ROOT .. 'configs.weapons').get,
    armor = require(ROOT .. 'configs.armor_and_throwables').get_armor,
    fortification = require(ROOT .. 'configs.fortifications').get,
    attachment = require(ROOT .. 'configs.tactical_depth').get_attachment,
    accessory = function(id) return Gear.accessories[id] end,
}
local Economy = {}

function Economy.kind(item)
    local kind = item.kind or item.type
    return kind == 'fort' and 'fortification' or kind
end

-- 生成器提供 rarity，旧背包按底材读取，红装实例优先。
function Economy.rarity(item)
    local unique = Gear.unique(item.unique_id)
    if unique then return unique.rarity end
    if item.rarity ~= nil then return item.rarity end
    local read = readers[Economy.kind(item)]
    local cfg = read and read(item.id)
    return cfg and cfg.rarity
end

function Economy.calc_value(item)
    assert(type(item)=='table', '估值物品必须是表')
    local kind, rarity = Economy.kind(item), Economy.rarity(item)
    local base = assert(Config.type_base[kind], '没有类型基准值 ' .. tostring(kind))
    local mult = assert(Config.rarity_mult[rarity], '没有品质倍率 ' .. tostring(rarity))
    local factor = item.slot_factor
    if factor == nil then factor = 1 end
    assert(type(factor)=='number' and factor>0 and factor<math.huge, 'slot_factor 必须是有限正数')
    return base * mult * factor
end

function Economy.eligible(p, item, minimum)
    if not item or item.owner_pid ~= p.player_id or item.loan or item.insured then return false end
    if not Config.accepted[Economy.kind(item)] then return false end
    local rank = Ranks[Economy.rarity(item)]
    return rank ~= nil and (minimum == nil or rank >= Ranks[minimum])
end

function Economy.target(item, cost, random)
    local mult = cost.barter_mult
    if mult == nil then mult = Config.barter_mult end
    assert(type(mult)=='number' and mult>0 and mult<math.huge, 'barter_mult 必须是有限正数')
    local lo, hi = table.unpack(Config.variance)
    return math.ceil(Economy.calc_value(item) * mult * (lo + random() * (hi-lo)))
end

return Economy
