return {
    tier1_white = {
        name = "民用补给箱", rarity = "common", open_time = 2.0,
        slots = {
            { rarity = "common",   chance = 1.00, count = 1 },
            { rarity = "uncommon", chance = 0.40, count = 1 },
            { rarity = "rare",     chance = 0.10, count = 1 },
        },
    },
    tier2_green = {
        name = "军规物资箱", rarity = "uncommon", open_time = 2.5,
        slots = {
            { rarity = "uncommon", chance = 1.00, count = 1 },
            { rarity = "rare",     chance = 0.45, count = 1 },
            { rarity = "epic",     chance = 0.08, count = 1 },
        },
    },
    tier3_blue = {
        name = "战术军械箱", rarity = "rare", open_time = 3.0,
        slots = {
            { rarity = "rare",      chance = 1.00, count = 1 },
            { rarity = "epic",      chance = 0.35, count = 1 },
            { rarity = "legendary", chance = 0.06, count = 1 },
        },
    },
    tier4_purple = {
        name = "高危加密箱", rarity = "epic", open_time = 3.5,
        slots = {
            { rarity = "epic",      chance = 1.00, count = 1 },
            { rarity = "legendary", chance = 0.30, count = 1 },
            { rarity = "red",       chance = 0.04, count = 1 },
        },
    },
    tier5_gold = {
        name = "传说保险库", rarity = "legendary", open_time = 4.0,
        slots = {
            { rarity = "legendary", chance = 1.00, count = 1 }, -- 必出 1 金
            { rarity = "red",       chance = 0.25, count = 1 }, -- 25% 搏红
            { rarity = "epic",      chance = 1.00, count = 1 }, -- 附带 1 紫
        },
    },
    tier6_red = {
        name = "秘藏红装箱", rarity = "red", open_time = 4.5,
        slots = {
            { rarity = "red",       chance = 1.00, count = 1, types = { "weapon", "accessory" } }, -- 必出 1 红
            { rarity = "legendary", chance = 0.80, count = 1 },                                    -- 80% 附带 1 金
            { rarity = "epic",      chance = 1.00, count = 1, types = { "attachment", "armor" } },
        },
    },
}
