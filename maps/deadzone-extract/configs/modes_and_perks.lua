--[[
    玩法模式、战区词缀、战术强化卡与地图等级
    ================================================================
    难度不在这里：一座城市一个固定难度，见 configs/maps_roster.lua 的 difficulty。
      1) 玩法模式：标准搜打撤 / 极限快撤 / 无尽阵地死守
      2) 战区词缀：每座城市从自己的词缀池里抽，字段由 State.mutator_mult / mutator_sum 汇总
      3) 局内“三选一”战术强化卡
      4) 地图经验等级（团灭也有成长）
]]

local ModesAndPerks = {}

-- ============================================================================
-- 1. 三大游戏模式（同一套核心玩法，覆盖 15 / 30 / 无尽 全场景）
-- ============================================================================
ModesAndPerks.MODES = {
    standard = {
        id             = 'standard',
        name           = '标准模式 · 死城搜打撤',
        duration_hint  = '20~40 分钟',
        desc           = '完整绿→黄→红三层探索 + 悬赏 + 军用空投 + 自选撤离点建防线守尸潮登机。',
        airdrop_times  = { 5 * 60, 15 * 60 }, -- 第 5 分、第 15 分触发中段军用空投高潮
        loot_mult      = 1.0,
        search_speed   = 1.0,
    },
    blitz = {
        id             = 'blitz',
        name           = '快撤模式 · 极限摸金 15 分',
        duration_hint  = '12~15 分钟',
        desc           = '借鉴热门快节奏摸金！搜箱提速 40%、第 5/10 分钟双空投、12 分钟入夜、15 分钟强制死线，爽快一局！',
        airdrop_times  = { 5 * 60, 10 * 60 },
        loot_mult      = 1.25,
        search_speed   = 0.60,
        override_night = 12 * 60,
        override_end   = 15 * 60,
    },
    endless_hold = {
        id             = 'endless_hold',
        name           = '无尽模式 · 阵地死守撤离',
        duration_hint  = '15~35 分钟（每 5 波可选择见好就收登机！）',
        desc           = '借鉴 KK 爆款防守图！开局即选阵地架墙架炮台，每清完 1 波触发三选一战术强化 + 空投补给，每 5 波可选择立刻登机带货或继续贪下一阶冲击排行榜！',
        wave_interval  = 35,   -- 每波间隔 35 秒布防/补给/三选一
        extract_every  = 5,    -- 第 5/10/15/20... 波开放直升机撤离选项
        loot_mult      = 1.15,
        search_speed   = 1.0,
    },
}

-- ============================================================================
-- 2. 随机战区词缀
-- ============================================================================
ModesAndPerks.MUTATORS = {
    blood_moon = {
        id = 'blood_moon',
        name = '【血月狂潮】',
        desc = '全场丧尸移速 +15%，但大红爆率额外 +25%。',
        zombie_speed_mult = 1.15,
        red_bonus = 1.25,
    },
    heavy_patrol = {
        id = 'heavy_patrol',
        name = '【防爆警戒】',
        desc = '特感与暴君护甲 +6，但物资估值 +20%。',
        extra_armor = 6,
        loot_bonus = 1.20,
    },
    arms_smuggling = {
        id = 'arms_smuggling',
        name = '【军火走私】',
        desc = '本局额外多触发 1 次军用空投，但每次空投必带 1 只暴君护卫！',
        extra_airdrop = 1,
        airdrop_boss = 1,
    },
    storm_blackout = {
        id = 'storm_blackout',
        name = '【暴雨断电】',
        desc = '提前 5 分钟入夜，所有消音枪伤害 +15%，撤离倍率额外 +0.2。',
        early_night_sec = 5 * 60,
        suppressed_dmg_mult = 1.15,
        extract_mult_add = 0.20,
    },
    shadow_hunters = {
        id = 'shadow_hunters',
        name = '【猎手暗影】',
        desc = '猎手与疾跑丧尸数量 +40%，冲锋/霰弹伤害 +15%，物资估值 +20%。',
        count_mult = { hunter = 1.40, runner = 1.40 },
        cqb_dmg_mult = 1.15,
        loot_bonus = 1.20,
    },
    ammo_shortage = {
        id = 'ammo_shortage',
        name = '【弹药紧缺】',
        desc = '搜箱获得弹药 -25%，但悬赏赏金与大红爆率 +35%！',
        ammo_drop_mult = 0.75,
        contract_cash_mult = 1.35,
        red_bonus = 1.35,
    },
    toxic_boomers = {
        id = 'toxic_boomers',
        name = '【生化自爆】',
        desc = '自爆胖子爆炸后遗留一滩强酸，全队撤离倍率额外 +0.25！',
        burst_swap = { boomer_blast = 'toxic_boomer_blast' },
        extract_mult_add = 0.25,
    },
    tyrant_vanguard = {
        id = 'tyrant_vanguard',
        name = '【重装暴君】',
        desc = '撤离终波额外增派 1 只暴君，但击杀任意暴君必爆高阶装备或大红！',
        extra_final_tyrant = 1,
        boss_bounty = 1,
    },
}

-- ============================================================================
-- 3.5 无尽模式波间战地军需商店（花本局赏金 cash_earned 滚雪球买防线！）
-- ============================================================================
ModesAndPerks.ENDLESS_SHOP = {
    wall    = { id = 'wall',    kind = 'fort',       item_id = 'wall_riot',      price = 900,  name = '防爆防护墙' },
    ammo    = { id = 'ammo',    kind = 'fort',       item_id = 'ammo_box',       price = 1100, name = '战术弹药箱' },
    turret  = { id = 'turret',  kind = 'fort',       item_id = 'turret_mg',      price = 2600, name = '轻型机枪炮台' },
    emp     = { id = 'emp',     kind = 'fort',       item_id = 'turret_emp',     price = 3800, name = 'EMP 震荡干扰塔' },
    shotgun = { id = 'shotgun', kind = 'fort',       item_id = 'turret_shotgun', price = 4400, name = '自动霰弹炮台' },
    gatling = { id = 'gatling', kind = 'fort',       item_id = 'turret_gatling', price = 7800, name = '重型加特林炮台' },
    med     = { id = 'med',     kind = 'consumable', item_id = 'medkit',         price = 550,  name = '野战急救箱' },
    plate   = { id = 'plate',   kind = 'consumable', item_id = 'armor_plate',    price = 450,  name = '军用防弹插板' },
    repair  = { id = 'repair',  kind = 'consumable', item_id = 'repair_kit',     price = 600,  name = '工事焊修套件' },
}

-- ============================================================================
-- 4. 局内“战术三选一”小肉鸽强化卡（12 张，完成悬赏/抢空投/无尽清波触发）
-- ============================================================================
ModesAndPerks.PERKS = {
    quick_mag = {
        id = 'quick_mag', name = '快速弹匣', rarity = 'uncommon',
        desc = '所有枪械换弹时间缩短 22%（可叠加）。',
        effect = { reload_mult = 0.78 },
    },
    hollow_point = {
        id = 'hollow_point', name = '空尖暴击弹', rarity = 'rare',
        desc = '枪械暴击率 +12%、暴击伤害 +25%。',
        effect = { crit_chance_add = 0.12, crit_mult_add = 0.25 },
    },
    tungsten_core = {
        id = 'tungsten_core', name = '钨芯破甲弹', rarity = 'rare',
        desc = '所有枪械护甲穿透 +15%、对特感/Boss 伤害 +15%。',
        effect = { armor_pen_add = 0.15, special_dmg_mult = 1.15 },
    },
    silent_operator = {
        id = 'silent_operator', name = '幽灵特勤', rarity = 'uncommon',
        desc = '全枪枪声引怪半径 -30%，消音武器额外 +18% 伤害。',
        effect = { noise_mult = 0.70, suppressed_dmg_mult = 1.18 },
    },
    fort_engineer = {
        id = 'fort_engineer', name = '阵地工兵大师', rarity = 'rare',
        desc = '你部署的防护墙与炮台最大耐久 +35%，并立即获得 1 堵防爆防护墙。',
        effect = { fort_hp_mult = 1.35, grant_fort = 'wall_riot' },
    },
    turret_overclock = {
        id = 'turret_overclock', name = '炮台火控超频', rarity = 'epic',
        desc = '你部署的所有自动炮台射速与伤害 +25%、弹链上限 +40%。',
        effect = { turret_dps_mult = 1.25, turret_ammo_mult = 1.40 },
    },
    demolitionist = {
        id = 'demolitionist', name = '爆破专家', rarity = 'rare',
        desc = '投掷物与阔剑地雷伤害 +35%，立即补给 2 枚 M67 破片手雷。',
        effect = { explosive_mult = 1.35, grant_throw = 'frag_grenade', grant_throw_cnt = 2 },
    },
    combat_medic = {
        id = 'combat_medic', name = '战地急救专家', rarity = 'uncommon',
        desc = '生命上限 +50、急救队友耗时减半，立即获得 1 个野战急救箱。',
        effect = { max_hp_add = 50, revive_speed_mult = 0.5, grant_med = 'medkit' },
    },
    scavenger_luck = {
        id = 'scavenger_luck', name = '黄金摸金手', rarity = 'epic',
        desc = '搜箱速度 +30%，大红与高阶枪械出货率显著提升。',
        effect = { search_speed_mult = 0.70, luck_bonus = 0.30 },
    },
    heavy_gunner = {
        id = 'heavy_gunner', name = '重火压制专家', rarity = 'epic',
        desc = '全枪基础伤害 +15%，抵消轻重机枪与重狙的移速惩罚。',
        effect = { gun_dmg_mult = 1.15, ignore_heavy_slow = true },
    },
    ammo_scrounger = {
        id = 'ammo_scrounger', name = '弹药回收专家', rarity = 'uncommon',
        desc = '开枪 20% 概率不消耗弹匣子弹，立即补充全口径备弹。',
        effect = { free_shot_chance = 0.20, refill_ammo = true },
    },
    emergency_air_support = {
        id = 'emergency_air_support', name = '紧急炮台空投', rarity = 'epic',
        desc = '立刻空投 1 座【蓝】轻型机枪炮台进背包，全队获得 $1,500 赏金。',
        rogue_desc = '立刻获得一座轻型机枪炮台。',
        effect = { grant_fort = 'turret_mg', bonus_cash = 1500 },
    },
}

-- ============================================================================
-- 5. 地图经验等级系统（KK 平台留存标配：每局不管胜负都有经验，永久解锁小福利）
-- ============================================================================
ModesAndPerks.MAP_LEVEL_REWARDS = {
    [1]  = { exp_req = 0,     title = '幸存者',       bonus_desc = '初始起步' },
    [2]  = { exp_req = 300,   title = '拾荒老手',     bonus_desc = '开局额外多带 1 枚 M67 手雷' },
    [3]  = { exp_req = 800,   title = '街区清道夫',   bonus_desc = '开局额外多带 1 堵防爆防护墙' },
    [5]  = { exp_req = 2000,  title = '战术小队长',   bonus_desc = '营地商城所有物品永久 9 折' },
    [8]  = { exp_req = 4500,  title = '死城破晓者',   bonus_desc = '永久额外 +1 格安全箱' },
    [12] = { exp_req = 9000,  title = '零号传奇',     bonus_desc = '开局默认穿戴 2 级凯夫拉防弹衣' },
}

---根据累计经验计算地图等级与称号
---@param exp integer
---@return integer level, string title
function ModesAndPerks.calc_map_level(exp)
    local cur_lv = 1
    local cur_title = '幸存者'
    for _, lv in ipairs({ 1, 2, 3, 5, 8, 12 }) do
        local info = ModesAndPerks.MAP_LEVEL_REWARDS[lv]
        if (exp or 0) >= info.exp_req then
            cur_lv = lv
            cur_title = info.title
        end
    end
    return cur_lv, cur_title
end

return ModesAndPerks
