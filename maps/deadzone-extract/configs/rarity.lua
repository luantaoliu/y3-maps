--[[
    品质颜色与等级定义
    ================================================================
    枪械与装备严格按 5 色区分等级，每个等级对应不同真实型号。
    大红（red_loot）专用于顶级摸金战利品，不用于普通枪械换皮。
]]

local Rarity = {}

Rarity.ORDER = { 'common', 'uncommon', 'rare', 'epic', 'legendary', 'red_loot' }

Rarity.TIERS = {
    common = {
        id          = 'common',
        tier        = 1,
        name        = '普通',
        short       = '白',
        color_hex   = '#D6DCE5',
        color_tag   = '|cFFD6DCE5',
        value_mult  = 1.0,
        drop_weight = 48,
    },
    uncommon = {
        id          = 'uncommon',
        tier        = 2,
        name        = '精良',
        short       = '绿',
        color_hex   = '#4ADE80',
        color_tag   = '|cFF4ADE80',
        value_mult  = 2.0,
        drop_weight = 30,
    },
    rare = {
        id          = 'rare',
        tier        = 3,
        name        = '稀有',
        short       = '蓝',
        color_hex   = '#38BDF8',
        color_tag   = '|cFF38BDF8',
        value_mult  = 4.0,
        drop_weight = 14,
    },
    epic = {
        id          = 'epic',
        tier        = 4,
        name        = '史诗',
        short       = '紫',
        color_hex   = '#C084FC',
        color_tag   = '|cFFC084FC',
        value_mult  = 8.5,
        drop_weight = 6,
    },
    legendary = {
        id          = 'legendary',
        tier        = 5,
        name        = '传说',
        short       = '金',
        color_hex   = '#FACC15',
        color_tag   = '|cFFFACC15',
        value_mult  = 18.0,
        drop_weight = 2,
    },
    red_loot = {
        id          = 'red_loot',
        tier        = 6,
        name        = '大红',
        short       = '红',
        color_hex   = '#EF4444',
        color_tag   = '|cFFEF4444',
        value_mult  = 40.0,
        drop_weight = 0.6,
    },
}

---格式化带品质颜色的名称文本（Y3 富文本色值格式）
---@param rarity_id string
---@param text string
---@return string
function Rarity.format(rarity_id, text)
    local info = Rarity.TIERS[rarity_id] or Rarity.TIERS.common
    return string.format('%s[%s]%s|r', info.color_tag, info.short, text)
end

---@param rarity_id string
---@return table
function Rarity.get(rarity_id)
    return Rarity.TIERS[rarity_id] or Rarity.TIERS.common
end

return Rarity
