-- 新玩法独立样例池。类型和品质数组同时规定随机抽取的遍历顺序。
local ROOT = (...):match('^(.*)configs%.') or ''
local Gear = require(ROOT .. 'configs.rogue_gear')
local Loot = {
    rarities = { 'common', 'uncommon', 'rare', 'epic', 'legendary', 'red' },
    types = { 'weapon', 'armor', 'attachment', 'accessory', 'trigger_item', 'fortification' },
    default_pool = 'normal_crate',
    pools = {
        normal_crate = { weapon = 4, armor = 3, attachment = 2, accessory = 2, trigger_item = 1 },
        military = { weapon = 5, armor = 3, attachment = 3, accessory = 1 },
    },
    sources = {
        t3_region = { common = 10, uncommon = 25, rare = 40, epic = 20, legendary = 4, red = 1 },
    },
    items = {},
    rank = {},
}

for i, rarity in ipairs(Loot.rarities) do
    Loot.rank[rarity] = i
end

local function sample(id, rarity, item_type, unlock_achievement)
    Loot.items[#Loot.items + 1] = {
        id = id, rarity = rarity, type = item_type, tags = {}, unlock_achievement = unlock_achievement,
    }
end

sample('pistol', 'common', 'weapon')
sample('vest', 'uncommon', 'armor')
sample('carbine', 'rare', 'weapon')
sample('scope', 'epic', 'attachment')
sample('plate', 'epic', 'armor')
sample('berserker', 'epic', 'accessory')
sample('thunder_ak', 'legendary', 'weapon')
sample('hellfire', 'legendary', 'weapon')
sample('rifle', 'legendary', 'weapon')
sample('capacitor', 'legendary', 'accessory', 'restart_abyss')
sample('railgun', 'red', 'weapon')
sample('dominion', 'red', 'accessory', 'hidden_boss')
sample('core', 'red', 'accessory')
sample('crimson_resonator', 'red', 'trigger_item')

sample('turret_mg', 'rare', 'fortification')

local affixes = require(ROOT .. 'configs.rogue_affixes')
for _, rarity in ipairs(Loot.rarities) do
    local bases=affixes.bases[rarity]
    if bases then
        for _, kind in ipairs({'weapon','armor'}) do
            for _,id in ipairs(bases[kind] or {}) do sample(id,rarity,kind) end
        end
    end
end
for _, item in ipairs(Loot.items) do
    item.procedural = affixes.tiers[item.rarity]~=nil and (item.type=='weapon' or item.type=='armor')
end

for _, group in ipairs({'weapons','accessories'}) do
    local ids = {}
    for id in next, Gear[group] do ids[#ids+1]=id end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local found=false
        for _, item in ipairs(Loot.items) do if item.id==id then found=true break end end
        if not found and not Gear[group][id].quest_only then
            sample(id,Gear[group][id].rarity,group=='weapons' and 'weapon' or 'accessory')
        end
    end
end

return Loot
