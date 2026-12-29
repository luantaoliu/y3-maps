local ROOT = (...):match('^(.*)scripts%.') or ''
local Affix = require(ROOT .. 'scripts.core.affix_generator')
local Loot = require(ROOT .. 'configs.loot_tables')
local Check = require(ROOT .. 'scripts.core.loot_checks')
local Generator = {}

function Generator.random_source(rng)
    if rng == nil then return math.random end
    if type(rng) == 'table' and type(rng.int) == 'function' then
        -- 取项目 Prng 的 24 位随机数，归一化到 [0,1)。
        return function()
            local n = rng:int(0, 0xffffff)
            Check.integer(n, 'rng:int', 0)
            assert(n <= 0xffffff, 'rng:int 返回值越界')
            return n / 0x1000000
        end
    end
    assert(type(rng) == 'function', 'rng 必须为函数或提供 int 方法')
    return function()
        local n = rng()
        assert(type(n) == 'number' and n >= 0 and n < 1, 'rng 必须返回 [0,1) 内的数')
        return n
    end
end

local function id_set(input, field)
    if input == nil then return {} end
    assert(type(input) == 'table', field .. ' 必须是 ID 数组或集合')
    local set = {}
    if input[1] ~= nil then
        Check.array(input, field)
        for _, id in ipairs(input) do set[Check.id(id, field)] = true end
    else
        for id, enabled in next, input do
            Check.id(id, field)
            assert(type(enabled) == 'boolean', field .. ' 集合值必须是布尔值')
            set[id] = enabled
        end
    end
    return set
end

-- source / pool 可传配置名，也可直接传权重字典。
local function weights(value, configs, order, field)
    if type(value) == 'string' then
        value = assert(configs[value], '未知 ' .. field .. ' ' .. value)
    end
    assert(type(value) == 'table', field .. ' 必须是权重表或配置名')
    local known, total = {}, 0.0
    for _, key in ipairs(order) do known[key] = true end
    for key, w in next, value do
        assert(known[key], field .. ' 未知权重项 ' .. tostring(key))
        assert(type(w) == 'number' and w >= 0 and w < math.huge, field .. '.' .. key .. ' 权重无效')
        total = total + w
    end
    assert(total > 0 and total < math.huge, field .. ' 总权重必须为有限正数')
    return value
end

local function choose(order, distribution, random)
    local total, last = 0.0
    for _, key in ipairs(order) do
        local w = distribution[key]
        if w and w > 0 then total, last = total + w, key end
    end
    assert(last, '没有有效权重')
    local roll = random() * total
    for _, key in ipairs(order) do
        roll = roll - (distribution[key] or 0)
        if roll < 0 then return key end
    end
    return last
end

local function eligible_items(spec)
    local excluded = id_set(spec.exclude_ids, 'exclude_ids')
    local unlocked = id_set(spec.unlocked_achievements, 'unlocked_achievements')
    local items = {}
    local catalog = spec.items
    if catalog == nil then catalog = Loot.items end
    Check.array(catalog, 'items')
    for i, item in ipairs(catalog) do
        assert(type(item)=='table' and Loot.rank[item.rarity], 'items[' .. i .. '].rarity 无效')
        Check.id(item.id, 'items[' .. i .. '].id')
        Check.id(item.type, 'items[' .. i .. '].type')
        Check.array(item.tags, 'items[' .. i .. '].tags')
        if item.unlock_achievement ~= nil then Check.id(item.unlock_achievement, 'unlock_achievement') end
        if not excluded[item.id] and (not item.unlock_achievement or unlocked[item.unlock_achievement]) then
            items[#items + 1] = item
        end
    end
    return items
end

local function draw_item(items, rarity, pool, random)
    local groups, valid = {}, {}
    for _, item in ipairs(items) do
        local kind = item.type
        if item.rarity == rarity and pool[kind] and pool[kind] > 0 then
            groups[kind] = groups[kind] or {}
            table.insert(groups[kind], item)
            valid[kind] = pool[kind]
        end
    end
    assert(next(valid), rarity .. ' 在指定类型、排除和成就过滤后无可用物品')
    local kind = choose(Loot.types, valid, random)
    local list = groups[kind]
    local item = list[math.floor(random() * #list) + 1]
    local mod
    if item.procedural then mod=Affix.generate(kind,rarity,random) end
    return { id = item.id, rarity = rarity, type = kind, mod=mod, tags = { table.unpack(item.tags) },
        unlock_achievement = item.unlock_achievement }
end

local function slot_pool(slot, pool, field)
    if slot.types == nil then return pool end
    assert(Check.array(slot.types, field .. '.types') > 0, field .. '.types 不能为空')
    local selected = {}
    for _, kind in ipairs(slot.types) do
        Check.id(kind, field .. '.types')
        assert(not selected[kind], field .. '.types 重复类型 ' .. kind)
        selected[kind] = 1
    end
    return weights(selected, nil, Loot.types, field .. '.types')
end

local function roll_slots(spec, pool, random, rolls)
    assert(spec.count == nil and spec.guaranteed_rarity == nil, 'slots 不接受顶层 count 或 guaranteed_rarity')
    Check.array(spec.slots, 'slots')
    local candidates = {}
    for i, slot in ipairs(spec.slots) do
        local field = 'slots[' .. i .. ']'
        assert(type(slot) == 'table' and Loot.rank[slot.rarity], field .. '.rarity 无效')
        Check.integer(slot.count, field .. '.count', 1)
        Check.probability(slot.chance, field .. '.chance')
        local types = slot_pool(slot, pool, field)
        candidates[i] = { rarity = slot.rarity, pool = types }
        if random() < slot.chance then
            for j = 1, slot.count do
                rolls[#rolls + 1] = { rarity = slot.rarity, pool = types }
            end
        end
    end
    return candidates
end

-- 按整次生成计保底。将目标及以上的总概率增加 bonus，组内相对权重不变。
local function adjusted(source, correction)
    if not correction or correction.bonus == 0 then return source end
    local target = correction.target_min_rarity
    local high, low = 0.0, 0.0
    for _, rarity in ipairs(Loot.rarities) do
        local w = source[rarity] or 0
        if Loot.rank[rarity] >= Loot.rank[target] then high = high + w else low = low + w end
    end
    if low == 0 then return source end
    local chance = math.min(1, high / (high + low) + correction.bonus)
    local result = {}
    for _, rarity in ipairs(Loot.rarities) do
        local w = source[rarity] or 0
        if Loot.rank[rarity] < Loot.rank[target] then
            result[rarity] = w / low * (1 - chance)
        elseif high > 0 then
            result[rarity] = w / high * chance
        end
    end
    if high == 0 then result[target] = chance end
    return result
end

-- 保留槽位类型限制，优先升级可满足目标的最低品质槽。全未命中时只补一件。
local function guarantee(rolls, target, items, candidates)
    if target == nil then return end
    for _, roll in ipairs(rolls) do
        if Loot.rank[roll.rarity] >= Loot.rank[target] then return end
    end
    local choices = #rolls > 0 and rolls or candidates
    for i = Loot.rank[target], #Loot.rarities do
        local rarity, lowest = Loot.rarities[i], nil
        for _, roll in ipairs(choices) do
            if not lowest or Loot.rank[roll.rarity] < Loot.rank[lowest.rarity] then
                for _, item in ipairs(items) do
                    if item.rarity == rarity and (roll.pool[item.type] or 0) > 0 then
                        lowest = roll
                        break
                    end
                end
            end
        end
        if lowest then
            lowest.rarity = rarity
            if #rolls == 0 then rolls[1] = lowest end
            return
        end
    end
    error(target .. ' 及以上品质在指定类型、排除和成就过滤后无可用物品')
end

function Generator.validate_mode(mode, scale)
    assert(mode == nil or mode == 'shared' or mode == 'per_player', 'loot_mode 无效')
    assert(scale == nil or (type(scale) == 'number' and scale > 0 and scale < math.huge),
        'player_scale 必须是有限正数')
    -- per_player 和 player_scale 仅预留，始终生成一份。
    return mode or 'shared'
end

function Generator.generate(spec)
    assert(type(spec) == 'table', 'spec 必须是表')
    assert((spec.slots ~= nil) ~= (spec.source ~= nil), 'slots 和 source 必须二选一')
    Generator.validate_mode(spec.loot_mode, spec.player_scale)
    local random = Generator.random_source(spec.rng)
    local pool = weights(spec.pool == nil and Loot.default_pool or spec.pool, Loot.pools, Loot.types, 'pool')
    local items = eligible_items(spec)
    local pity, correction = spec.pity
    if pity ~= nil then
        assert(type(pity) == 'table' and type(pity.tracker) == 'table'
            and type(pity.tracker.query) == 'function' and type(pity.tracker.record) == 'function',
            'pity.tracker 必须提供 query 和 record')
        correction = pity.tracker:query(pity.key)
    end

    local rolls = {}
    if spec.slots ~= nil then
        local candidates = roll_slots(spec, pool, random, rolls)
        if #spec.slots == 0 then return {} end
        if correction and (correction.hard or (correction.bonus > 0 and random() < correction.bonus)) then
            guarantee(rolls, correction.target_min_rarity, items, candidates)
        end
    else
        Check.integer(spec.count, 'count', 1)
        local source = weights(spec.source, Loot.sources, Loot.rarities, 'source')
        local first = adjusted(source, correction)
        for i = 1, spec.count do
            rolls[i] = { rarity = choose(Loot.rarities, i == 1 and first or source, random), pool = pool }
        end
        local target = spec.guaranteed_rarity
        assert(target == nil or Loot.rank[target], 'guaranteed_rarity 无效 ' .. tostring(target))
        if correction and correction.hard and (not target or Loot.rank[correction.target_min_rarity] > Loot.rank[target]) then
            target = correction.target_min_rarity
        end
        guarantee(rolls, target, items)
    end

    local result, best = {}
    for i, roll in ipairs(rolls) do
        result[i] = draw_item(items, roll.rarity, roll.pool, random)
        if not best or Loot.rank[roll.rarity] > Loot.rank[best] then best = roll.rarity end
    end
    if pity then pity.tracker:record(pity.key, best) end
    return result
end

return Generator
