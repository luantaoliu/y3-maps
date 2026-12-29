local ROOT = (...):match('^(.*)scripts%.') or ''
local Check = require(ROOT .. 'scripts.core.loot_checks')
local rank = require(ROOT .. 'configs.loot_tables').rank
local PityTracker = {}
PityTracker.__index = PityTracker

-- 可选第二参数是 serialize 返回的连续未命中次数表。
function PityTracker.new(rules, saved)
    assert(type(rules) == 'table', 'rules 必须是规则表')
    local self = setmetatable({ rules = {}, misses = {} }, PityTracker)
    for key, rule in next, rules do
        Check.id(key, 'pity.key')
        assert(type(rule) == 'table' and rank[rule.target_min_rarity], key .. ' 的 target_min_rarity 无效')
        Check.integer(rule.hard_limit, key .. '.hard_limit', 1)
        Check.integer(rule.soft_start, key .. '.soft_start', 0)
        Check.probability(rule.soft_step, key .. '.soft_step')
        assert(rule.soft_start < rule.hard_limit, key .. ' 的 soft_start 必须小于 hard_limit')
        self.rules[key] = rule
        self.misses[key] = 0
    end
    if saved ~= nil then
        assert(type(saved) == 'table', 'saved 必须是计数表')
        for key, n in next, saved do
            Check.integer(n, 'saved.' .. tostring(key), 0)
            local rule = self:rule(key)
            assert(n < rule.hard_limit, key .. ' 的存档计数超过上限')
            self.misses[key] = n
        end
    end
    return self
end

function PityTracker:rule(key)
    return assert(self.rules[key], '未知 pity.key ' .. tostring(key))
end

function PityTracker:query(key)
    local rule, n = self:rule(key), self.misses[key]
    return {
        target_min_rarity = rule.target_min_rarity,
        misses = n,
        bonus = math.min(1, math.max(0, n - rule.soft_start + 1) * rule.soft_step),
        hard = n >= rule.hard_limit - 1,
    }
end

-- 一次生成只记录一次最高品质，nil 表示没有掉落。
function PityTracker:record(key, rarity)
    local rule = self:rule(key)
    assert(rarity == nil or rank[rarity], '未知结果品质 ' .. tostring(rarity))
    if rarity and rank[rarity] >= rank[rule.target_min_rarity] then
        self.misses[key] = 0
    else
        self.misses[key] = math.min(self.misses[key] + 1, rule.hard_limit - 1)
    end
end

function PityTracker:serialize()
    local saved = {}
    for key, n in next, self.misses do saved[key] = n end
    return saved
end

function PityTracker:reset(key)
    if key ~= nil then
        self:rule(key)
        self.misses[key] = 0
    else
        for k in next, self.misses do self.misses[k] = 0 end
    end
end

return PityTracker
