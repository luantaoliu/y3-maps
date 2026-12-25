--[[
    地形种子与物资种子
    ================================================================
    两个种子分开：重玩同一座城时物资默认重新随机；开启锁定后连物资也复现。
    引擎的 math.random 本身是帧同步的，只用来在开局时抽一次种子。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Prng = require(ROOT .. 'shared.scripts.world.prng')

local Seeds = {
    terrain   = 0,
    loot      = 0,
    locked    = false,
    requested = nil,   -- 玩家用 -seed 指定的地形种子
}

local MIN_SEED, MAX_SEED = 100000, 999999

---@param text string?
---@return boolean ok
function Seeds.request(text)
    local n = math.tointeger(tonumber(text or ''))
    if not n or n < MIN_SEED or n > MAX_SEED then
        return false
    end
    Seeds.requested = n
    return true
end

---开局时调用一次，确定本局两个种子
function Seeds.roll()
    Seeds.terrain = Seeds.requested or math.random(MIN_SEED, MAX_SEED)
    if Seeds.locked then
        Seeds.loot = Prng.hash(Seeds.terrain, 'locked_loot')
    else
        Seeds.loot = math.random(1, 0x7FFFFFF)
    end
end

---物资随机流。每个箱子一条，开箱先后顺序不影响各自内容。
---@param label string
---@return Prng
function Seeds.loot_stream(label)
    return Prng.new(Prng.hash(Seeds.loot, label))
end

---@return string
function Seeds.label()
    return string.format('SEED: %d%s', Seeds.terrain, Seeds.locked and '（物资锁定）' or '')
end

return Seeds
