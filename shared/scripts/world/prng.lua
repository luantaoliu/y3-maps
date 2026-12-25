--[[
    确定性整数随机源（splitmix32）
    ================================================================
    - 全程 32 位整数运算，不碰实数：Y3 的实数是定点数，用实数做随机会和网页原型对不上。
    - 与引擎的 math.random 完全隔离，战斗里掷多少次骰子都不会影响城市长相。
    - fork(label) 只由「种子 + 标签」决定，和已经抽了多少次无关，
      所以新增一个系统不会让老种子生成出不同的城市。
    - 网页原型 docs/ui-prototype.html 里有逐位一致的 JS 版本，由单测比对。
]]

---@class Prng
---@field seed integer
---@field private state integer
local Prng = {}
Prng.__index = Prng

local MASK = 0xFFFFFFFF

---@param seed integer
---@return Prng
function Prng.new(seed)
    local s = math.tointeger(seed) or math.floor(seed)
    s = s & MASK
    return setmetatable({ seed = s, state = s }, Prng)
end

---FNV-1a：把标签混进种子
---@param seed integer
---@param label string
---@return integer
function Prng.hash(seed, label)
    local h = 0x811C9DC5 ~ (seed & MASK)
    for i = 1, #label do
        h = ((h ~ label:byte(i)) * 0x01000193) & MASK
    end
    return h
end

---派生一条独立随机流
---@param label string
---@return Prng
function Prng:fork(label)
    return Prng.new(Prng.hash(self.seed, label))
end

---@return integer 0 ~ 2^32-1
function Prng:next()
    self.state = (self.state + 0x9E3779B9) & MASK
    local z = self.state
    z = ((z ~ (z >> 16)) * 0x21F0AAAD) & MASK
    z = ((z ~ (z >> 15)) * 0x735A2D97) & MASK
    return z ~ (z >> 15)
end

---闭区间整数
---@param lo integer
---@param hi integer
---@return integer
function Prng:int(lo, hi)
    if hi <= lo then
        return lo
    end
    return lo + self:next() % (hi - lo + 1)
end

---按千分比掷骰
---@param permille integer
---@return boolean
function Prng:chance(permille)
    return self:int(1, 1000) <= permille
end

---@generic T
---@param list T[]
---@return T?
function Prng:pick(list)
    if #list == 0 then
        return nil
    end
    return list[self:int(1, #list)]
end

---原地洗牌
---@generic T
---@param list T[]
---@return T[]
function Prng:shuffle(list)
    for i = #list, 2, -1 do
        local j = self:int(1, i)
        list[i], list[j] = list[j], list[i]
    end
    return list
end

---有序权重表抽取，元素为 { key, 整数权重 }
---@param entries table[]
---@return any key, integer? index
function Prng:weighted(entries)
    local total = 0
    for _, e in ipairs(entries) do
        total = total + math.max(0, e[2])
    end
    if total <= 0 then
        return nil
    end
    local roll = self:int(1, total)
    for i, e in ipairs(entries) do
        roll = roll - math.max(0, e[2])
        if roll <= 0 then
            return e[1], i
        end
    end
    return entries[#entries][1], #entries
end

return Prng
