-- 每个商人独享一份库存，同队共享。报价在上架时确定，查看、失败重试不重抽。
local ROOT = (...):match('^(.*)scripts%.') or ''
local Check = require(ROOT .. 'scripts.core.loot_checks')
local Generator = require(ROOT .. 'scripts.core.loot_generator')
local Economy = require(ROOT .. 'scripts.core.economy')
local Equipment = require(ROOT .. 'scripts.core.rogue_equipment')
local Rank = require(ROOT .. 'configs.loot_tables').rank
local Merchant = {}
Merchant.__index = Merchant

local function positive(n, field)
    assert(type(n)=='number' and n>0 and n<math.huge, field .. ' 必须为有限正数')
end

local function check_cost(cost, refresh)
    assert(type(cost)=='table', '缺少交易 cost')
    if cost.type == 'barter' then
        Check.integer(cost.count, 'barter.count', 1)
        assert(Rank[cost.min_rarity], 'barter.min_rarity 无效')
        assert(cost.distinct==nil or type(cost.distinct)=='boolean', 'barter.distinct 必须是布尔值')
        if cost.barter_mult ~= nil then positive(cost.barter_mult, 'barter_mult') end
        if refresh then positive(cost.target_value, '刷新易物 target_value') end
    else
        assert(cost.type=='hp_current_pct' or cost.type=='hp_max_pct', '不支持的交易代价 ' .. tostring(cost.type))
        positive(cost.value, '献祭比例')
        assert(cost.value<1, '献祭比例必须小于 1')
    end
end

local function stock(shop)
    local offers = {}
    for _, spec in ipairs(shop.config.inventory) do
        local drops = Generator.generate{
            slots={{rarity=spec.rarity, types=spec.types, count=spec.count, chance=1}},
            items=spec.items, pool=shop.config.pool, rng=shop.random,
            unlocked_achievements=shop.config.unlocked_achievements, exclude_ids=shop.config.exclude_ids,
        }
        for _, drop in ipairs(drops) do
            local offer = {item=Equipment.item(drop), cost=spec.cost}
            if spec.cost.type=='barter' then
                offer.target = Economy.target(offer.item, spec.cost, shop.random)
            end
            offers[#offers+1] = offer
        end
    end
    return offers
end

function Merchant.spawn(config)
    assert(type(config)=='table', 'merchant config 必须是表')
    Check.probability(config.spawn_chance, 'spawn_chance')
    Check.integer(config.max_count, 'max_count', 0)
    Check.array(config.candidate_points, 'candidate_points')
    Check.array(config.inventory, 'inventory')
    local points = {}
    for i, pt in ipairs(config.candidate_points) do
        assert(type(pt)=='table' or type(pt)=='userdata', 'candidate_points 坐标无效 ' .. i)
        points[i] = pt
    end
    local mode = config.announce_mode
    assert(mode=='global' or mode=='nearby_radio' or mode=='hidden', 'announce_mode 无效')
    if config.radio_radius ~= nil then positive(config.radio_radius, 'radio_radius') end
    if config.duration_sec ~= nil then positive(config.duration_sec, 'duration_sec') end
    for _, spec in ipairs(config.inventory) do
        assert(type(spec)=='table' and Rank[spec.rarity], 'inventory.rarity 无效')
        Check.integer(spec.count, 'inventory.count', 1)
        if spec.types ~= nil then assert(Check.array(spec.types, 'inventory.types')>0, 'inventory.types 不能为空') end
        check_cost(spec.cost)
    end
    local reroll = config.reroll
    if reroll ~= nil then
        assert(type(reroll)=='table' and type(reroll.enabled)=='boolean', 'reroll.enabled 必须是布尔值')
        if reroll.enabled then
            Check.integer(reroll.max_rerolls, 'max_rerolls', 0)
            check_cost(reroll.cost, true)
        end
    end
    local random = Generator.random_source(config.rng)
    local shops = {}
    if #points==0 or config.max_count==0 or random()>=config.spawn_chance then return shops end
    for i=1,math.min(#points, config.max_count) do
        local shop = setmetatable({config=config, random=random, point=table.remove(points, math.floor(random()*#points)+1),
            rerolls=0, revision=1, elapsed=0}, Merchant)
        shop.offers = stock(shop)
        shops[i] = shop
    end
    return shops
end

function Merchant:advance(dt)
    positive(dt, '商人计时')
    self.elapsed = self.elapsed + dt
    if self.config.duration_sec and self.elapsed >= self.config.duration_sec then self.closed = true end
end

-- 预览和成交走同一套校验。选中的是物品引用，格号变动不会扣到其他物品。
function Merchant:quote(p, index, selected)
    if self.closed then return nil, '商人已离开。' end
    local cost, target, item
    if index == 'reroll' then
        local rule = self.config.reroll
        if not rule or not rule.enabled or self.rerolls >= rule.max_rerolls then return nil, '不能再刷新。' end
        cost, target = rule.cost, rule.cost.target_value
    else
        local offer = self.offers[index]
        if not offer or offer.sold then return nil, '商品不存在或已售出。' end
        cost, target, item = offer.cost, offer.target, offer.item
    end
    if selected == nil then selected = {} end
    local count = Check.array(selected, '交换物品')
    local q = {item=item, indices={}, revision=self.revision, cost=cost, target=target}
    if cost.type == 'barter' then
        if count < cost.count then return nil, '交换物品数量不足。' end
        local seen, total = {}, 0
        for _, entry in ipairs(selected) do
            if seen[entry] then return nil, '不能重复提交同一件物品。' end
            seen[entry] = true
            if not Economy.eligible(p, entry, cost.min_rarity) then return nil, '物品归属、类型或品质不符。' end
            if cost.distinct and item and entry.kind==item.kind and entry.id==item.id then
                return nil, '请选择其他型号交换。'
            end
            local pos
            for i, bag_item in ipairs(p.bag) do if bag_item==entry then pos=i break end end
            if not pos then return nil, '交换物已不在背包内。' end
            q.indices[#q.indices+1] = pos
            total = total + Economy.calc_value(entry)
        end
        if total < target then return nil, '交换分量不足，当前合计 ' .. total .. '，需要 ' .. target end
        table.sort(q.indices, function(a,b) return a>b end)
    else
        if count>0 then return nil, '鲜血契约无需交出物品。' end
        local hp, cap = p.hero:get_hp(), p.hero:get_attr('最大生命')
        local maximum = cost.type=='hp_max_pct'
        local loss = math.ceil((maximum and cap or hp) * cost.value)
        q.cap = maximum and cap-loss or cap
        q.hp = maximum and math.min(hp, q.cap) or hp-loss
        if loss<1 or q.hp<1 or q.cap<1 then return nil, '生命不足，不能献祭。' end
    end
    if item and #p.bag - count >= p.bag_limit then return nil, '背包已满。' end
    return q
end

function Merchant:trade(p, index, selected, revision)
    if revision ~= self.revision then return false, '商品已变化，请重新查看。' end
    local q, reason = self:quote(p, index, selected)
    if not q then return false, reason end
    -- 先生成新库存，生成失败也不会先收费。
    local replacement
    if index=='reroll' then replacement = stock(self) end
    for _, pos in ipairs(q.indices) do table.remove(p.bag, pos) end
    if q.hp then
        if q.cost.type=='hp_max_pct' then p.hero:set_attr('最大生命', q.cap) end
        p.hero:set_hp(q.hp)
    end
    if replacement then
        self.offers, self.rerolls = replacement, self.rerolls+1
        self.revision = self.revision+1
    else
        self.offers[index].sold = true
        q.item.owner_pid = p.player_id
        p.bag[#p.bag+1] = q.item
    end
    return true
end

return Merchant
