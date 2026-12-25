--[[
    护甲（防弹衣/头盔）与战术投掷物配置表
    ================================================================
    1. 护甲按 5 色品质区分真实防护等级（绝不换皮）：
       白(1级警用防刺) -> 绿(2级凯夫拉) -> 蓝(3级军用插板) -> 紫(4级特战重甲) -> 金(5级防爆重甲)
       护甲同时提供减伤率与耐久度，挨打消耗耐久，耐久归零失效但可用维修套件修复。
    2. 投掷物（4 种写实战术雷）：
       - M67 破片手雷：高爆破片清群 + 破甲
       - M84 震撼弹  ：眩晕周围特感、打断尖叫者并立刻解救被猎手扑倒的队友！
       - M18 烟雾弹  ：制造 10 秒浓烟掩体，烟内大幅降低丧尸仇恨，拉人/最后15秒冲机舱神技！
       - 莫洛托夫燃烧瓶：在墙口/通道铺设 8 秒火墙，持续高额灼烧尸潮
]]

local ArmorAndThrowables = {}

-- 5 档独立写实护甲（含防弹衣+头盔一体化槽位，减低操作复杂度但保留硬核手感）
ArmorAndThrowables.ARMORS = {
    police_vest = {
        id             = 'police_vest',
        name           = '1级 警用轻型防刺背心',
        rarity         = 'common',
        damage_reduce  = 0.16,  -- 减伤 16%
        max_durability = 120,
        move_penalty   = 0,
        pounce_resist  = 0.0,
        value          = 600,
        desc           = '轻便民警背心，阻挡普通行尸抓咬，几乎不影响移动速度。',
    },
    kevlar_ii = {
        id             = 'kevlar_ii',
        name           = '2级 凯夫拉防弹衣 + 警用盔',
        rarity         = 'uncommon',
        damage_reduce  = 0.28,
        max_durability = 220,
        move_penalty   = -5,
        pounce_resist  = 0.15,
        value          = 1800,
        desc           = '常规凯夫拉护甲，提供可靠减伤，有效防止在黄区被疾跑尸秒杀。',
    },
    iotv_iii = {
        id             = 'iotv_iii',
        name           = '3级 IOTV 军用插板防弹衣',
        rarity         = 'rare',
        damage_reduce  = 0.40,
        max_durability = 360,
        move_penalty   = -10,
        pounce_resist  = 0.30,  -- 缩短被猎手扑倒压制时间 30%
        value          = 4600,
        desc           = '正规军陶瓷插板背心，扛住特感突袭与自爆破片的中坚护甲。',
    },
    crye_cpc_iv = {
        id             = 'crye_cpc_iv',
        name           = '4级 特战重型战术胸挂 + FAST盔',
        rarity         = 'epic',
        damage_reduce  = 0.52,
        max_durability = 520,
        move_penalty   = -12,
        pounce_resist  = 0.45,
        value          = 10500,
        desc           = '特种部队高机动重防护套件，红区激战与撤离顶线利器。',
    },
    eod_juggernaut_v = {
        id             = 'eod_juggernaut_v',
        name           = '5级 EOD 重型防爆排爆装甲',
        rarity         = 'legendary',
        damage_reduce  = 0.65,
        max_durability = 780,
        move_penalty   = -22,
        pounce_resist  = 0.65,  -- 极难被猎手控死，能硬吃暴君重击
        value          = 24000,
        desc           = '军工顶级防爆重甲，无视自爆胖子近身冲击，代价是笨重耗体。',
    },
}

ArmorAndThrowables.ARMOR_BY_RARITY = {
    common    = 'police_vest',
    uncommon  = 'kevlar_ii',
    rare      = 'iotv_iii',
    epic      = 'crye_cpc_iv',
    legendary = 'eod_juggernaut_v',
}

-- 4 种写实战术投掷物
ArmorAndThrowables.THROWABLES = {
    frag_grenade = {
        id            = 'frag_grenade',
        name          = 'M67 破片手雷',
        rarity        = 'uncommon',
        kind          = 'damage',
        cast_range    = 950,
        fuse_time     = 1.2,
        radius        = 390,
        damage        = 340,
        armor_pen     = 0.50,
        noise_radius  = 1950,
        sfx           = 'grenade_frag',
        vfx           = 'explosion_frag',
        value         = 650,
        desc          = '投出 1.2 秒后爆炸，高穿甲破片清扫密集尸群与防爆警尸。',
    },
    flashbang = {
        id            = 'flashbang',
        name          = 'M84 战术震撼弹',
        rarity        = 'uncommon',
        kind          = 'stun',
        cast_range    = 950,
        fuse_time     = 0.7,
        radius        = 460,
        stun_duration = 4.0,   -- 眩晕 4 秒，打断尖叫者与扑杀猎手！
        noise_radius  = 1500,
        sfx           = 'grenade_flash',
        vfx           = 'vfx_flashbang',
        value         = 550,
        desc          = '强光爆震致盲范围内丧尸 4 秒，并立刻震开扑倒队友的猎手！',
    },
    smoke_grenade = {
        id            = 'smoke_grenade',
        name          = 'M18 战术烟雾弹',
        rarity        = 'rare',
        kind          = 'smoke',
        cast_range    = 850,
        fuse_time     = 0.8,
        radius        = 420,
        duration      = 10.0,  -- 10 秒浓烟遮蔽丧尸视线
        noise_radius  = 400,
        sfx           = 'grenade_smoke',
        vfx           = 'vfx_smoke_cloud',
        value         = 750,
        desc          = '制造 10 秒浓烟掩护区，烟内丧尸丢失目标，急救队友与冲机舱神技！',
    },
    molotov = {
        id            = 'molotov',
        name          = '莫洛托夫燃烧瓶',
        rarity        = 'rare',
        kind          = 'fire',
        cast_range    = 880,
        fuse_time     = 0.6,
        radius        = 340,
        duration      = 8.0,   -- 8 秒火墙封口
        dps           = 85,    -- 8 秒总计 680 火焰范围伤害
        armor_pen     = 0.65,  -- 火焰无视大部分物理防爆甲
        noise_radius  = 1100,
        sfx           = 'grenade_molotov',
        vfx           = 'vfx_fire_pool',
        value         = 850,
        desc          = '砸碎后在路口铺开 8 秒火海，封堵墙口、灼烧防爆警尸与尸潮绝佳。',
    },
}

-- 营地局外商店与避难所升级规则
ArmorAndThrowables.CAMP_SHOP = {
    -- 可直接花营地美元购买带入下一局的起装清单
    starter_gear = {
        -- 枪械（只卖白~蓝，紫/金只能靠进图搜或高难地图掉落，保持搜打撤核心驱动力）
        { kind = 'weapon', id = 'glock19',       price = 500,  unlock_map = 1 },
        { kind = 'weapon', id = 'remington870',  price = 950,  unlock_map = 1 },
        { kind = 'weapon', id = 'usps_tactical', price = 1800, unlock_map = 1 },
        { kind = 'weapon', id = 'akm',           price = 2800, unlock_map = 1 },
        { kind = 'weapon', id = 'mp5sd',         price = 5200, unlock_map = 2 },
        { kind = 'weapon', id = 'm4a1',          price = 6200, unlock_map = 2 },
        { kind = 'weapon', id = 'mk14_ebr',      price = 6800, unlock_map = 2 },

        -- 护甲
        { kind = 'armor',  id = 'police_vest',   price = 650,  unlock_map = 1 },
        { kind = 'armor',  id = 'kevlar_ii',     price = 2000, unlock_map = 1 },
        { kind = 'armor',  id = 'iotv_iii',      price = 5400, unlock_map = 2 },

        -- 工事（允许大佬直接带墙带炮台进图，富贵险中求）
        { kind = 'fort',   id = 'wall_riot',     price = 1000, unlock_map = 1 },
        { kind = 'fort',   id = 'ammo_box',      price = 1200, unlock_map = 1 },
        { kind = 'fort',   id = 'turret_mg',     price = 3400, unlock_map = 1 },
        { kind = 'fort',   id = 'turret_shotgun',price = 6800, unlock_map = 2 },

        -- 投掷物与战地维修耗材
        { kind = 'throwable',  id = 'frag_grenade',  price = 700, unlock_map = 1 },
        { kind = 'throwable',  id = 'flashbang',     price = 600, unlock_map = 1 },
        { kind = 'throwable',  id = 'smoke_grenade', price = 850, unlock_map = 2 },
        { kind = 'throwable',  id = 'molotov',       price = 950, unlock_map = 2 },
        { kind = 'consumable', id = 'armor_plate',   price = 450, unlock_map = 1 },
        { kind = 'consumable', id = 'repair_kit',    price = 600, unlock_map = 1 },
    },

    -- 【营地商城加强道具（单局生效消耗型强化，专攻高难撤离！）】
    boosters = {
        ap_ammo_kit = {
            id             = 'ap_ammo_kit',
            name           = '穿甲钨芯弹盒（本局强化）',
            rarity         = 'rare',
            price          = 1800,
            unlock_map     = 1,
            armor_pen_add  = 0.15,  -- 全枪械额外 +15% 穿甲
            special_mult   = 1.20,  -- 对特感与暴君 Boss 额外 +20% 伤害
            desc           = '本局所有枪械穿甲 +15%，对防爆警尸、自爆胖子与暴君伤害 +20%。',
        },
        adrenaline_shot = {
            id             = 'adrenaline_shot',
            name           = '战地肾上腺素强心针（本局强化）',
            rarity         = 'rare',
            price          = 1400,
            unlock_map     = 1,
            reload_speed   = 0.72,  -- 换弹时间缩短 28%
            move_bonus     = 25,    -- 移速 +25
            self_revive    = 1,     -- 首次重伤倒地自动注射起身恢复 55% 血量！
            desc           = '换弹提速 28%、移速 +25，且本局首次倒地时自动触发 1 次强心自救！',
        },
        fort_plating_kit = {
            id             = 'fort_plating_kit',
            name           = '防爆钢板加固包（本局强化）',
            rarity         = 'epic',
            price          = 2400,
            unlock_map     = 1,
            fort_hp_mult   = 1.35,  -- 部署的墙与炮台耐久 +35%
            turret_ammo    = 1.30,  -- 炮台弹链容量 +30%
            turret_dps     = 1.12,  -- 炮台射速/输出 +12%
            desc           = '你部署的防护墙与炮台耐久 +35%、炮台火力 +12% 且弹链扩容 30%，死守撤离点神器！',
        },
        extraction_turbo = {
            id             = 'extraction_turbo',
            name           = '高频紧急撤离信标（全队生效）',
            rarity         = 'epic',
            price          = 2800,
            unlock_map     = 1,
            hold_time_mult = 0.85,  -- 直升机加速进场，守点总时长缩短 15%！
            desc           = '本局拉响撤离信号后，救援直升机提前 15% 抵达，大幅降低终局崩盘风险。',
        },
        emergency_turret_drop = {
            id             = 'emergency_turret_drop',
            name           = '战地工事空投包（开局物资）',
            rarity         = 'epic',
            price          = 3600,
            unlock_map     = 1,
            grant_forts    = { 'turret_mg', 'wall_riot', 'wall_riot' },
            desc           = '开局立刻额外获得 1 座轻型机枪炮台 + 2 堵防爆防护墙，直接拉满撤离防线底气！',
        },
        hazmat_kit = {
            id              = 'hazmat_kit',
            name            = '生化防化增强包（本局强化）',
            rarity          = 'rare',
            price           = 2000,
            unlock_map      = 1,
            extra_filter    = 150,  -- 图 3 开局防毒滤芯 +150 秒
            toxic_dmg_mult  = 0.50, -- 毒雾伤害减半
            desc            = '图 3 研究所攻坚必备：开局防毒滤芯 +150 秒，毒雾侵蚀伤害永久减半！',
        },
        night_optics_kit = {
            id              = 'night_optics_kit',
            name            = '微光夜视套件（本局强化）',
            rarity          = 'rare',
            price           = 1600,
            unlock_map      = 1,
            ignore_darkness = true, -- 豁免黄昏/入夜/地铁暗黑视野缩减
            crit_add        = 0.06, -- 全枪暴击 +6%
            desc            = '彻底豁免黄昏、深夜与地铁的暗黑视野惩罚，并提升全枪暴击率 +6%！',
        },
        armor_plate_pack = {
            id              = 'armor_plate_pack',
            name            = '备用陶瓷插板包（开局物资）',
            rarity          = 'uncommon',
            price           = 1200,
            unlock_map      = 1,
            grant_items     = { 'armor_plate', 'armor_plate' },
            desc            = '开局直接带 2 块军用防弹插板（按 K 键随时修复防弹衣 +220 耐久），持久拉锯战必备！',
        },
    },

    -- 避难所 3 条永久局外养成线（已与 5 档大背包彻底解耦为叠加加成）
    upgrades = {
        safe_box = {
            name = '安全箱扩容',
            levels = {
                { level = 1, slots = 2, cost = 0 },
                { level = 2, slots = 4, cost = 12000 },
                { level = 3, slots = 6, cost = 42000 },
            },
        },
        tactical_rig = {
            name = '战术携行挂具（全背包永久叠加格数）',
            levels = {
                { level = 1, extra_slots = 0, cost = 0 },
                { level = 2, extra_slots = 2, cost = 9000 },
                { level = 3, extra_slots = 4, cost = 28000 },
            },
        },
        armory_bench = {
            name = '军械维护台（起装额外备弹 & 维修加成）',
            levels = {
                { level = 1, ammo_bonus = 0.0,  repair_bonus = 0.0,  cost = 0 },
                { level = 2, ammo_bonus = 0.25, repair_bonus = 0.25, cost = 15000 },
                { level = 3, ammo_bonus = 0.50, repair_bonus = 0.50, cost = 48000 },
            },
        },
    },
}

function ArmorAndThrowables.get_armor(id)
    return ArmorAndThrowables.ARMORS[id]
end

function ArmorAndThrowables.get_throwable(id)
    return ArmorAndThrowables.THROWABLES[id]
end

return ArmorAndThrowables
