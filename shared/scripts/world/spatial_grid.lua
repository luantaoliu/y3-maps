--[[
    均匀网格空间索引
    ================================================================
    把「范围内有谁」从全表扫描降到只看附近格子。
    遍历顺序 = 格子坐标顺序 + 插入顺序，各端一致，可用于帧同步逻辑。
]]

---@class SpatialGrid
local SpatialGrid = {}
SpatialGrid.__index = SpatialGrid

local STRIDE = 1 << 16
local BIAS = 1 << 15

---@param cell_size integer
---@return SpatialGrid
function SpatialGrid.new(cell_size)
    return setmetatable({ size = cell_size, cells = {}, max_radius = 0 }, SpatialGrid)
end

function SpatialGrid:clear()
    self.cells = {}
    self.max_radius = 0
end

---@param item table
---@param x number
---@param y number
---@param radius number?
function SpatialGrid:insert(item, x, y, radius)
    local key = (math.floor(x / self.size) + BIAS) * STRIDE + math.floor(y / self.size) + BIAS
    local bucket = self.cells[key]
    if not bucket then
        bucket = {}
        self.cells[key] = bucket
    end
    bucket[#bucket + 1] = { item = item, x = x, y = y, r = radius or 0 }
    if (radius or 0) > self.max_radius then
        self.max_radius = radius
    end
end

---对与圆相交的元素逐个回调 fn(item, 距离)；fn 返回 true 时提前结束
---@param x number
---@param y number
---@param radius number
---@param fn fun(item: table, dist: number): boolean?
function SpatialGrid:each(x, y, radius, fn)
    local reach = radius + self.max_radius
    local size = self.size
    for cx = math.floor((x - reach) / size), math.floor((x + reach) / size) do
        local column = (cx + BIAS) * STRIDE + BIAS
        for cy = math.floor((y - reach) / size), math.floor((y + reach) / size) do
            local bucket = self.cells[column + cy]
            if bucket then
                for i = 1, #bucket do
                    local e = bucket[i]
                    local dx, dy = e.x - x, e.y - y
                    local limit = radius + e.r
                    local d2 = dx * dx + dy * dy
                    if d2 <= limit * limit and fn(e.item, math.sqrt(d2)) then
                        return
                    end
                end
            end
        end
    end
end

return SpatialGrid
