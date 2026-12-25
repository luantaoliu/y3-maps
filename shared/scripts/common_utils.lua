--[[
    跨地图公共纯 Lua 工具集（shared/scripts/common_utils.lua）
    ================================================================
    供 y3-maps/maps/* 下所有未来新地图共同复用，遵循 Y3 5.4 帧同步规范。
]]

local CommonUtils = {}

---按权重表确定性抽取 key（依赖 y3.util.sortPairs 保证跨端同步）
---@param weight_map table<string, number>
---@param fallback_key string?
---@return string
function CommonUtils.weighted_pick(weight_map, fallback_key)
    local iter = (y3 and y3.util and y3.util.sortPairs) or pairs
    local total = 0
    for _, w in iter(weight_map) do
        if w > 0 then
            total = total + w
        end
    end
    if total <= 0 then
        return fallback_key or 'common'
    end
    local roll = math.random() * total
    local acc = 0
    for k, w in iter(weight_map) do
        if w > 0 then
            acc = acc + w
            if roll <= acc then
                return k
            end
        end
    end
    return fallback_key or 'common'
end

---格式化 mm:ss 倒计时字符串
---@param sec number
---@return string
function CommonUtils.format_mmss(sec)
    local s = math.max(0, math.floor(sec or 0))
    return string.format('%02d:%02d', math.floor(s / 60), s % 60)
end

---数值夹紧
---@param v number
---@param lo number
---@param hi number
---@return number
function CommonUtils.clamp(v, lo, hi)
    if v < lo then return lo end
    if v > hi then return hi end
    return v
end

---经典非线性护甲减伤（每 1 点有效护甲线性提供 +6% EHP，永不溢出到 100%）
---@param raw_damage number
---@param armor number
---@param armor_pen number? 0~1
---@return number
function CommonUtils.apply_armor(raw_damage, armor, armor_pen)
    local eff = math.max(0, (armor or 0) * (1.0 - (armor_pen or 0)))
    local reduce = (eff * 0.06) / (1.0 + eff * 0.06)
    return math.max(1, raw_damage * (1.0 - reduce))
end

return CommonUtils
