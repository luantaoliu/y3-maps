--[[
    任意物品的展示信息：名称、品质、图标、说明、属性条
    ================================================================
    仓库、商店、局内背包共用，省得每个界面各写一遍。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local RogueGear = require(ROOT .. 'configs.rogue_gear')
local Weapons        = require(ROOT .. 'configs.weapons')
local Fortifications = require(ROOT .. 'configs.fortifications')
local Gear           = require(ROOT .. 'configs.armor_and_throwables')
local Loot           = require(ROOT .. 'configs.loot_and_contracts')
local Depth          = require(ROOT .. 'configs.tactical_depth')
local Expedition     = require(ROOT .. 'configs.expedition')

local ItemInfo = {}

ItemInfo.KIND_NAMES = {
    accessory = '饰品', trigger_item = '任务道具', weapon = '枪械', armor = '护甲', fort = '工事', attachment = '配件', consumable = '补给',
    throwable = '投掷物', gadget = '战术道具', valuable = '战利品', cargo = '特殊货物',
}

local function weapon(id)
    local w = Weapons.get(id)
    return w and {
        name = w.cn_name, rarity = w.rarity, sub = Weapons.CATEGORY_NAMES[w.category] .. ' · ' .. w.caliber_display, desc = w.desc,
        stats = {
            { '单发伤害', w.damage * (w.pellets or 1) / 200, (w.pellets or 1) > 1 and w.damage .. '×' .. w.pellets or tostring(w.damage) },
            { '射速', w.rpm / 1200, tostring(w.rpm) },
            { '弹匣', w.mag_size / 120, tostring(w.mag_size) },
            { '射程', w.range / 1800, string.format('%.1f 米', w.range / 100) },
            { '噪音', w.noise_radius / 2600, w.suppressed and '消音' or string.format('%.0f 米', w.noise_radius / 100) },
        },
    }
end

local function fort(id)
    local f = Fortifications.get(id)
    if not f then
        return nil
    end
    local stats = {}
    if f.max_hp then stats[#stats + 1] = { '耐久', f.max_hp / 2600, tostring(f.max_hp) } end
    if f.damage and f.rpm then stats[#stats + 1] = { '每秒伤害', f.damage * (f.pellets or 1) * f.rpm / 60 / 500, tostring(math.floor(f.damage * (f.pellets or 1) * f.rpm / 60)) } end
    if f.max_ammo then stats[#stats + 1] = { '弹链', f.max_ammo / 600, tostring(f.max_ammo) } end
    if f.deploy_time then stats[#stats + 1] = { '架设', f.deploy_time / 5, f.deploy_time .. ' 秒' } end
    return { name = f.name, rarity = f.rarity, desc = f.desc, stats = stats }
end

local function armor(id)
    local a = Gear.get_armor(id)
    return a and { name = a.name, rarity = a.rarity, desc = a.desc, stats = {
        { '减伤', a.damage_reduce, math.floor(a.damage_reduce * 100 + 0.5) .. '%' },
        { '耐久', a.max_durability / 700, tostring(a.max_durability) },
        { '移速', math.min(1, -a.move_penalty / 60), tostring(a.move_penalty) },
    } }
end

local function plain(source, fallback)
    return function(id)
        local c = source(id)
        return c and { name = c.name, rarity = c.rarity, desc = c.desc or fallback(c) }
    end
end

local READERS = {
    accessory = plain(function(id) return RogueGear.accessories[id] end),
    trigger_item = plain(function(id) return RogueGear.triggers[id] end),
    weapon = weapon,
    fort = fort,
    armor = armor,
    throwable = plain(Gear.get_throwable),
    attachment = plain(Depth.get_attachment, function() return '' end),
    gadget = plain(Depth.get_gadget, function() return '' end),
    consumable = plain(function(id) return Loot.CONSUMABLES[id] end, function(c)
        return c.heal and '恢复 ' .. c.heal .. ' 点生命。' or c.armor_repair and '修复 ' .. c.armor_repair .. ' 点护甲耐久。'
            or c.repair and '修复工事 ' .. c.repair .. ' 点耐久。' or '投出后爆炸，清理密集尸群。'
    end),
    valuable = plain(function(id) return Loot.VALUABLES[id] end, function(v)
        return v.rarity == 'red_loot' and '顶级战利品，有空位时自动放进安全箱。' or '撤离后按倍率换成营地资金，可以放进安全箱保底。'
    end),
    cargo = plain(function(id)
        local c = Expedition.cargo[id]
        return c and { name = c.name, rarity = 'red_loot', desc = c.hint .. '。不能放进安全箱。' }
    end),
}

---@param item table { kind, id, value?, attachments? }
---@return table { name, rarity, sub, desc, stats, icon }
function ItemInfo.of(item)
    local info = READERS[item.kind] and READERS[item.kind](item.id) or { name = tostring(item.id), rarity = 'common' }
    local unique = RogueGear.unique(item.unique_id or (item.slot and item.slot.unique_id))
    if unique then
        info.name, info.rarity = unique.name, unique.rarity
        info.desc = unique.desc or info.desc
    end
    info.rarity = info.rarity or 'common'
    info.sub = info.sub or ItemInfo.KIND_NAMES[item.kind]
    info.desc = info.desc or ''
    local mod=item.mod or item.slot and item.slot.mod
    if mod then
        if mod.name then info.name=mod.name..' · '..info.name end
        if #mod.names>0 then info.desc=table.concat(mod.names,'，')..'。'..info.desc end
    end
    info.stats = info.stats or {}
    info.icon = item.kind .. '_' .. item.id
    local attached = item.attachments or item.slot and item.slot.attachments
    if attached then
        local names = {}
        for _, id in y3.util.sortPairs(attached) do
            local a = Depth.get_attachment(id)
            names[#names + 1] = a and a.name or tostring(id)
        end
        if #names > 0 then
            info.desc = '已装：' .. table.concat(names, '、') .. '\n' .. info.desc
        end
    end
    return info
end

return ItemInfo
