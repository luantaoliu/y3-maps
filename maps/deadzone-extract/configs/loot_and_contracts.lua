--[[
    弹药、医疗耗材、搜刮战利品（含大红）与悬赏任务配置表
]]

local LootAndContracts = {}

-- 5 类精简口径弹药（兼顾真实感与操作简洁，方便队友互相丢弹药）
LootAndContracts.AMMO = {
    pistol_smg   = { id = 'pistol_smg',   name = '9mm/.45 轻型弹药', pack_amount = 45, max_carry = 300, value_per_pack = 120 },
    rifle_556    = { id = 'rifle_556',    name = '5.56mm 步枪弹药',  pack_amount = 40, max_carry = 360, value_per_pack = 200 },
    rifle_762    = { id = 'rifle_762',    name = '7.62mm 重型弹药',  pack_amount = 35, max_carry = 300, value_per_pack = 260 },
    shotgun_12g  = { id = 'shotgun_12g',  name = '12G 霰弹鹿弹',     pack_amount = 16, max_carry = 120, value_per_pack = 180 },
    sniper_heavy = { id = 'sniper_heavy', name = '.338/.50 重狙弹',  pack_amount = 8,  max_carry = 60,  value_per_pack = 380 },
}

-- 消耗品与投掷物
LootAndContracts.CONSUMABLES = {
    bandage     = { id = 'bandage',     name = '军用止血绷带', rarity = 'common',   heal = 45,  use_time = 2.0, value = 180 },
    medkit      = { id = 'medkit',      name = '野战急救箱',   rarity = 'uncommon', heal = 110, use_time = 3.2, value = 550 },
    armor_plate = { id = 'armor_plate', name = '军用防弹插板', rarity = 'uncommon', armor_repair = 220, use_time = 2.2, value = 450 },
    repair_kit  = { id = 'repair_kit',  name = '工事焊修套件', rarity = 'uncommon', repair = 1100, use_time = 2.5, value = 600 },
    frag_grenade= { id = 'frag_grenade',name = 'M67 破片手雷', rarity = 'rare',     damage = 320, radius = 380, noise = 1900, value = 700 },
}

-- 变现战利品（带出撤离即换钱，可放进安全箱保底）
LootAndContracts.VALUABLES = {
    -- 白/绿常见物资
    canned_food   = { id = 'canned_food',   name = '军用罐头箱',     rarity = 'common',    value = 320 },
    copper_wire   = { id = 'copper_wire',   name = '军规铜缆卷',     rarity = 'common',    value = 420 },
    walkie_talkie = { id = 'walkie_talkie', name = '加密步话机',     rarity = 'uncommon',  value = 950 },
    night_goggles = { id = 'night_goggles', name = '旧式夜视仪',     rarity = 'uncommon',  value = 1350 },
    -- 蓝/紫高价值物资
    medical_serum = { id = 'medical_serum', name = '抗病毒初筛试剂', rarity = 'rare',      value = 3200 },
    gold_watch    = { id = 'gold_watch',    name = '劳力士军表',     rarity = 'rare',      value = 3800 },
    sat_phone     = { id = 'sat_phone',     name = '军用卫星终端',   rarity = 'epic',      value = 8800 },
    gpu_module    = { id = 'gpu_module',    name = '军工火控计算卡', rarity = 'epic',      value = 10500 },
    -- 金/大红镇馆之宝（全队播报 + 红光特效）
    gold_bar_case = { id = 'gold_bar_case', name = '央行金条手提箱', rarity = 'legendary', value = 22000 },
    cipher_drive  = { id = 'cipher_drive',  name = '零号实验室黑匣子', rarity = 'red_loot', value = 48000, announce = true },
    perfect_serum = { id = 'perfect_serum', name = '完美抗体母液罐', rarity = 'red_loot', value = 65000, announce = true },
}

-- 分区域搜索出货权重表（搜物资顺畅丰厚，不卡发育；真正的高难留在红区与撤离最后一波！）
LootAndContracts.ZONE_LOOT_TABLES = {
    green = {
        search_time = 2.0,
        weapon_chance = 0.28,
        fort_chance   = 0.34, -- 发育局更容易搜到防护墙与基础炮台，带回仓库囤着！
        weapon_rarity_weights = { common = 48, uncommon = 40, rare = 12, epic = 0, legendary = 0 },
        fort_pool     = { 'wire_barricade', 'wall_riot', 'wall_riot', 'claymore', 'ammo_box', 'floodlight', 'turret_mg' },
        valuable_pool = { 'canned_food', 'copper_wire', 'walkie_talkie', 'night_goggles', 'medical_serum' },
        red_chance    = 0.004,
    },
    yellow = {
        search_time = 2.8,
        weapon_chance = 0.32,
        fort_chance   = 0.36,
        weapon_rarity_weights = { common = 8, uncommon = 38, rare = 38, epic = 14, legendary = 2 },
        fort_pool     = { 'wall_riot', 'claymore', 'ammo_box', 'floodlight', 'turret_mg', 'turret_shotgun', 'turret_emp', 'fuel_barrel_trap', 'portable_generator' },
        valuable_pool = { 'walkie_talkie', 'night_goggles', 'medical_serum', 'gold_watch', 'sat_phone', 'gpu_module' },
        red_chance    = 0.012,
    },
    red = {
        search_time = 4.0,
        weapon_chance = 0.38,
        fort_chance   = 0.36,
        weapon_rarity_weights = { common = 0, uncommon = 6, rare = 26, epic = 46, legendary = 22 },
        fort_pool     = { 'wall_riot', 'ammo_box', 'turret_mg', 'turret_shotgun', 'turret_emp', 'turret_gatling', 'fuel_barrel_trap', 'portable_generator', 'turret_flamer' },
        valuable_pool = { 'sat_phone', 'gpu_module', 'gold_bar_case' },
        red_chance    = 0.038,
    },
}

-- 主题容器：在风险层出货表上再乘一遍倾向，外加本主题特有的附带物
--   weapon / fort / armor / goods   主掉落四大类的权重倍率
--   ammo / throwable / attachment / gadget / red   对应掉落的倍率
--   extras   附带物资千分比，每箱最多出一件
LootAndContracts.THEMES = {
    housing  = { name = '民居储物柜', weapon = 0.8, fort = 0.8, armor = 0.6, goods = 1.4, ammo = 0.8,
        extras = { { 'bandage', 380 }, { 'armor_plate', 60 }, { 'repair_kit', 60 } } },
    shops    = { name = '商铺货柜',   weapon = 0.9, fort = 0.9, armor = 0.8, goods = 1.3, ammo = 1.0,
        extras = { { 'bandage', 250 }, { 'medkit', 80 }, { 'armor_plate', 80 }, { 'repair_kit', 60 } } },
    hospital = { name = '医疗冷链箱', weapon = 0.4, fort = 0.6, armor = 0.5, goods = 1.6, ammo = 0.6,
        extras = { { 'medkit', 650 }, { 'bandage', 250 } } },
    precinct = { name = '警用军械柜', weapon = 1.7, fort = 0.7, armor = 1.8, goods = 0.4, ammo = 1.5,
        throwable = 1.4, attachment = 1.8, extras = { { 'armor_plate', 350 } } },
    port     = { name = '重工工程箱', weapon = 0.6, fort = 1.9, armor = 0.7, goods = 0.8, ammo = 1.0,
        extras = { { 'repair_kit', 380 }, { 'bandage', 80 } } },
    rail     = { name = '轨道检修箱', weapon = 0.8, fort = 1.6, armor = 0.8, goods = 0.9, ammo = 1.1,
        extras = { { 'repair_kit', 300 }, { 'armor_plate', 100 } } },
    lab      = { name = '高密实验箱', weapon = 1.0, fort = 0.8, armor = 1.0, goods = 1.6, ammo = 0.9,
        gadget = 1.7, red = 1.5, extras = { { 'medkit', 250 }, { 'armor_plate', 200 } } },
}

-- 边缘补给点在常规军械柜掉落之外，额外抽一件保底战利品。第二列为相对权重。
LootAndContracts.CACHE_REWARDS = {
    [1] = { { 'medical_serum', 50 }, { 'gold_watch', 50 } },
    [2] = { { 'sat_phone', 60 }, { 'gpu_module', 40 } },
    [3] = { { 'gpu_module', 75 }, { 'gold_bar_case', 25 } },
    [4] = { { 'cipher_drive', 50 }, { 'perfect_serum', 50 } },
}

-- 出货通用规则
LootAndContracts.RULES = {
    ammo_weights = {
        { 'pistol_smg', 30 }, { 'rifle_556', 28 }, { 'rifle_762', 20 }, { 'shotgun_12g', 20 }, { 'sniper_heavy', 12 },
    },
    attachment_chance = 0.20,
    gadget_chance     = 0.28,
    high_value        = 8000,  -- 单件估值达到此值算「出货」，重置隐性保底
    pity_free         = 2,     -- 连续这么多箱没出货之后才开始累计
    pity_cap          = 8,
    pity_red          = 0.25,  -- 每多一箱，大红概率 +25%
    pity_tier         = 0.30,  -- 每多一箱，紫/金枪与高价物权重 +30%
}

-- 局内可选悬赏合同（全队共享赏金，撑起 20~40 分钟目标感）
LootAndContracts.CONTRACTS = {
    clear_precinct = {
        id             = 'clear_precinct',
        name           = '肃清警局街区',
        zone           = 'yellow',
        objective_type = 'kill_special',
        target_count   = 6,
        reward_cash    = 4500,
        bonus_fort     = 'turret_mg',
        desc           = '击杀 6 只特感丧尸，完成后全队平分赏金并空投 1 座轻型机枪炮台。',
    },
    hospital_samples = {
        id             = 'hospital_samples',
        name           = '医院紧急样本回收',
        zone           = 'yellow',
        objective_type = 'search_crates',
        target_count   = 5,
        reward_cash    = 5200,
        bonus_fort     = 'ammo_box',
        desc           = '在黄/红区完成 5 次物资箱搜索，奖励现金与战术弹药箱。',
    },
    hunt_tyrant = {
        id             = 'hunt_tyrant',
        name           = '斩首行动：红区暴君',
        zone           = 'red',
        objective_type = 'kill_boss',
        target_count   = 1,
        reward_cash    = 14000,
        bonus_fort     = 'turret_gatling',
        desc           = '击杀 1 只红区暴君 Boss，奖励巨额赏金与 1 座重型加特林炮台！',
    },
    silent_sweep = {
        id             = 'silent_sweep',
        name           = '静默清剿行动',
        zone           = 'green',
        objective_type = 'silent_kill',
        target_count   = 12,
        reward_cash    = 4200,
        bonus_fort     = 'ammo_box',
        next_contract  = 'clear_precinct',
        desc           = '在街区警戒度低于 60% 时悄无声息击杀 12 只丧尸，奖励赏金与战术弹药箱。',
    },
    demolition_order = {
        id             = 'demolition_order',
        name           = '爆破街区清障',
        zone           = 'yellow',
        objective_type = 'explosive_kill',
        target_count   = 10,
        reward_cash    = 6500,
        bonus_fort     = 'turret_emp',
        next_contract  = 'hunt_tyrant',
        desc           = '使用手雷、燃烧瓶、地雷、油桶或榴弹击杀 10 只丧尸，奖励赏金与 EMP 震荡干扰塔！',
    },
    fort_defense = {
        id             = 'fort_defense',
        name           = '战地防线演练',
        zone           = 'yellow',
        objective_type = 'deploy_forts',
        target_count   = 3,
        reward_cash    = 4800,
        bonus_fort     = 'turret_shotgun',
        desc           = '全队累计部署 3 件防线工事，完成后奖励赏金与自动霰弹炮台！',
    },
}

return LootAndContracts
