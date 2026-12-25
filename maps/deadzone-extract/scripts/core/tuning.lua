--[[
    手感参数结算：模块、配件、角色、天赋的同类加成汇总后统一过软上限
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local ComfortModules = require(ROOT .. 'configs.comfort_modules')

local Tuning = {}

-- 由 main.lua 注入：平台是否拥有某模块（避免依赖局外系统）
Tuning.owns_module = nil

---@param pdata table
---@param module_id string
---@return boolean
function Tuning.has(pdata, module_id)
    if pdata.boosters and pdata.boosters[module_id] then
        return true
    end
    return Tuning.owns_module ~= nil and Tuning.owns_module(pdata, module_id) or false
end

---所有已激活模块在某一项上的乘积
---@param pdata table
---@param stat string
---@return number
function Tuning.mult(pdata, stat)
    local m = 1.0
    for _, id in ipairs(ComfortModules.ORDER) do
        local v = ComfortModules.LIST[id].effects[stat]
        if v and Tuning.has(pdata, id) then
            m = m * v
        end
    end
    return m
end

---加法型参数（移速、穿甲）之和
function Tuning.sum(pdata, stat)
    local total = 0
    for _, id in ipairs(ComfortModules.ORDER) do
        local v = ComfortModules.LIST[id].effects[stat]
        if v and Tuning.has(pdata, id) then
            total = total + v
        end
    end
    return total
end

---开关型参数
function Tuning.flag(pdata, stat)
    return Tuning.sum(pdata, stat) > 0
end

---软上限
---@param stat string
---@param value number 所有来源相乘后的总倍率
---@return number
function Tuning.cap(stat, value)
    local c = ComfortModules.CAPS[stat]
    if not c then
        return value
    end
    if c.limit < c.knee then
        if value < c.knee then
            value = c.knee - (c.knee - value) * c.slope
        end
        return math.max(c.limit, value)
    end
    if value > c.knee then
        value = c.knee + (value - c.knee) * c.slope
    end
    return math.min(c.limit, value)
end

---常用写法：模块加成 × 其他来源，再过软上限
---@param pdata table
---@param stat string
---@param other number?
function Tuning.final(pdata, stat, other)
    return Tuning.cap(stat, Tuning.mult(pdata, stat) * (other or 1))
end

return Tuning
