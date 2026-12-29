--[[
    写实枪械 3 槽战术配件 & 4 大合作小队职业配置
    ================================================================
    1. 枪械配件（3 槽极简设计，不复杂但手感变化立竿见影）：
       - muzzle   枪口：战术消音器（直接把步枪/狙击枪噪声半径 -55%！）/ 制退补偿器
       - magazine 弹匣：扩容弹鼓（弹匣 +45%）/ 快拔战术弹匣（换弹 -30%）
       - optic    瞄具：全息红点镜（射程+15%/暴击+8%）/ 战术激光指示器（穿甲+10%/特感增伤+12%）
    2. 小队职业（1~4 人开局自由选择，零额外操作门槛但拉满团队配合氛围）：
       - assault  突击手 / engineer 工兵 / marksman 神枪手 / medic 战地医疗兵
    3. 地图专属战术道具（图1诱饵弹、图2油桶陷阱/热成像仪、图3防毒滤芯/生化强心剂）
]]

local ROOT = (...):match('^(.*)configs%.') or ''
local RogueGear = require(ROOT .. 'configs.rogue_gear')
local TacticalDepth = {}

-- ============================================================================
-- 1. 枪械 3 槽战术配件
-- ============================================================================
TacticalDepth.ATTACHMENTS = {
    -- 枪口槽
    suppressor_tac = {
        id = 'suppressor_tac', slot = 'muzzle', name = '军规战术消音器', rarity = 'rare',
        suppressed = true,
        noise_mult = 0.45, dmg_mult = 0.96, value = 2400,
        desc = '将任意非消音枪的枪声引怪半径直接降低 55%，大幅抑制街区警戒度上涨！',
    },
    compensator_heavy = {
        id = 'compensator_heavy', slot = 'muzzle', name = '重型制退补偿器', rarity = 'rare',
        spread_mult = 0.65, dmg_mult = 1.10, noise_mult = 1.10, value = 2200,
        desc = '大幅收紧弹道散布（-35%）并提升 10% 基础伤害，适合撤离守点正面对刚。',
    },
    muzzle_ap_brake = {
        id = 'muzzle_ap_brake', slot = 'muzzle', name = '穿甲膛口制退器', rarity = 'epic',
        armor_pen_add = 0.14, dmg_mult = 1.06, noise_mult = 1.15, value = 3400,
        desc = '枪口导气加速弹丸穿甲 +14%、伤害 +6%，重甲警尸与暴君克星。',
    },
    -- 弹匣槽
    drum_mag = {
        id = 'drum_mag', slot = 'magazine', name = '战术扩容弹鼓', rarity = 'epic',
        mag_mult = 1.45, reload_mult = 1.12, value = 3600,
        desc = '弹匣容量暴增 +45%（换弹时间略增 12%），压制尸潮不断火！',
    },
    fast_mag = {
        id = 'fast_mag', slot = 'magazine', name = '快拔并联弹匣', rarity = 'uncommon',
        reload_mult = 0.70, value = 1800,
        desc = '换弹耗时缩短 30%，高频交火大幅减少真空期。',
    },
    subsonic_mag = {
        id = 'subsonic_mag', slot = 'magazine', name = '亚音速穿甲弹匣', rarity = 'rare',
        noise_mult = 0.72, armor_pen_add = 0.10, special_mult = 1.08, value = 2900,
        desc = '压低枪声 28%，同时提升 10% 护甲穿透与 8% 特感伤害，潜行穿甲兼备。',
    },
    -- 瞄具/激光槽
    holo_sight = {
        id = 'holo_sight', slot = 'optic', name = 'EOTech 全息瞄准镜', rarity = 'uncommon',
        range_mult = 1.15, crit_add = 0.08, value = 1900,
        desc = '有效射程 +15%、暴击率 +8%，中远距点射更准更痛。',
    },
    tac_laser = {
        id = 'tac_laser', slot = 'optic', name = 'PEQ-15 战术激光指示器', rarity = 'epic',
        armor_pen_add = 0.12, special_mult = 1.14, value = 3800,
        desc = '护甲穿透 +12%、对特感与暴君伤害 +14%，防爆警尸克星。',
    },
    thermal_scope = {
        id = 'thermal_scope', slot = 'optic', name = 'FLIR 热成像战术瞄具', rarity = 'legendary',
        range_mult = 1.22, crit_add = 0.12, special_mult = 1.18, ignore_darkness = true, value = 6200,
        desc = '军用热成像瞄具：射程 +22%、暴击 +12%、对特感 +18%，并彻底无视夜战暗黑视野惩罚！',
    },
}

-- ============================================================================
-- 2. 4 大合作小队职业专精（开局自选，指令 -class <id>）
-- ============================================================================
TacticalDepth.CLASSES = {
    assault = {
        id   = 'assault',
        name = '突击尖兵',
        desc = '步枪/冲锋枪/霰弹伤害 +12%，换弹提速 15%，开局多带 1 枚破片手雷。',
        gun_categories = { ar = true, smg = true, shotgun = true },
        dmg_bonus      = 0.12,
        reload_mult    = 0.85,
        extra_throw    = 'frag_grenade',
    },
    engineer = {
        id   = 'engineer',
        name = '阵地工兵',
        desc = '部署的防爆墙与炮台耐久 +25%，修墙效率 +40%，开局多带 1 堵防爆墙。',
        fort_hp_mult   = 1.25,
        repair_mult    = 1.40,
        extra_fort     = 'wall_riot',
    },
    marksman = {
        id   = 'marksman',
        name = '侦察神枪手',
        desc = '射手/狙击枪暴击率 +15%、护甲穿透 +12%，且全枪射程 +10%。',
        gun_categories = { dmr = true, sniper = true },
        crit_add       = 0.15,
        armor_pen_add  = 0.12,
        range_mult     = 1.10,
    },
    medic = {
        id   = 'medic',
        name = '战地医疗兵',
        desc = '急救队友耗时减半（2秒拉起），治疗量 +35%，开局多带 1 个野战急救箱。',
        revive_mult    = 0.50,
        heal_mult      = 1.35,
        extra_med      = 'medkit',
    },
}

-- ============================================================================
-- 3. 地图专属战术道具（每张战区独有体验，不能跨图乱掉）
-- ============================================================================
TacticalDepth.MAP_GADGETS = {
    -- 图 01 郊区专属：发声诱饵弹
    decoy_grenade = {
        id = 'decoy_grenade', effect = 'decoy', name = '便携发声诱饵弹', rarity = 'uncommon',
        noise_radius = 2300, duration = 9.0, value = 650,
        sfx = 'decoy_fire_loop', vfx = 'vfx_decoy_spark',
        desc = '【图1专属】投出后持续 9 秒模拟步枪枪声，把整条街的丧尸引走，方便偷摸警局金箱！',
    },
    -- 图 02 港口地铁专属：热成像战术护目镜
    thermal_goggles = {
        id = 'thermal_goggles', effect = 'thermal', auto_wear = true, name = '热成像战术护目镜', rarity = 'epic',
        special_dmg_bonus = 0.12, value = 5800,
        desc = '【图2专属】彻底破除地下地铁暗黑视野惩罚，并高亮烟雾与黑暗中的猎手/尖叫者（对特感+12%伤）。',
    },
    -- 图 03 零号研究所专属：CBRN 防毒面具滤芯
    gas_filter = {
        id = 'gas_filter', effect = 'filter', name = 'CBRN 防毒面具滤芯', rarity = 'rare',
        add_seconds = 95, value = 1600,
        desc = '【图3专属】为防毒面具补充 95 秒毒雾安全呼吸时长（支持按 T 分给缺氧队友！）。',
    },
    -- 图 03 零号研究所专属：生化抗毒强心剂
    bio_stim = {
        id = 'bio_stim', effect = 'stim', name = '生化抗毒强心剂', rarity = 'epic',
        heal = 120, immune_sec = 25, speed_bonus = 45, value = 3200,
        desc = '【图3专属】瞬间回血 120、25 秒完全免疫毒雾伤害且移速狂飙，强冲红区实验室神药！',
    },
    -- 激光指示信标：换取一次空中支援
    laser_beacon = {
        id = 'laser_beacon', effect = 'air_strike', name = '激光指示信标', rarity = 'epic',
        charges = 1, value = 3000,
        desc = '接通空军频道，小队获得 1 次空中支援：J 呼叫 A-10 扫射，L 呼叫白磷覆盖。',
    },
}

-- ============================================================================
-- 4. 街区声音警戒度（Heat Meter 0 ~ 100）配置
-- ============================================================================
TacticalDepth.HEAT = {
    max_heat            = 100,
    decay_per_sec       = 1.8,   -- 保持静默每秒下降 1.8 点警戒度
    -- 枪声按「每秒最响的一把枪」计，与射速、人数无关：
    -- 每秒上涨 = 枪声半径 / 1500 × 此值。消音枪半径小，涨幅低于自然下降，永远不会爆表。
    gunfire_per_sec     = 5.0,
    explosion_gain      = 18.0,  -- 每次爆炸
    horde_cooldown      = 75.0,  -- 两次围剿尸潮的最短间隔
    horde_trigger_heat  = 100.0, -- 满 100 触发一次街区巡逻清剿尸潮，随后重置至 35
    reset_after_trigger = 35.0,
    horde_counts        = { walker = 16, runner = 8, riot = 2, boomer = 1, hunter = 1 },
}

-- ============================================================================
-- 5. 隐藏上锁密室 & 门禁钥匙卡 + 游荡武装补给丧尸配置
-- ============================================================================
TacticalDepth.VAULTS = {
    [1] = {
        map_id     = 1,
        key_id     = 'keycard_precinct',
        key_name   = '警局秘密军械库门禁卡',
        key_rarity = 'rare',
        vault_name = '警局秘密军械库',
        alarm_sec  = 15,
        red_chance = 0.28,
        desc       = '刷卡后响起 15 秒防盗警报，开门必出 3 件极品（高阶枪/配件/炮台，28% 出大红）！',
    },
    [2] = {
        map_id     = 2,
        key_id     = 'keycard_customs',
        key_name   = '港口海关缉私金库电磁卡',
        key_rarity = 'epic',
        vault_name = '港口海关缉私金库',
        alarm_sec  = 18,
        red_chance = 0.42,
        desc       = '刷卡触发 18 秒港务警报，必出图2专属重器（M32/SPAS-12）与重型工事，42% 出大红！',
    },
    [3] = {
        map_id     = 3,
        key_id     = 'keycard_sector0',
        key_name   = 'P4 核心抗体密室生物密钥',
        key_rarity = 'legendary',
        vault_name = 'P4 核心抗体密室',
        alarm_sec  = 20,
        red_chance = 0.65,
        desc       = '零号研究所终极密室！必出图3终局神器（M134/喷火器/巴雷特）与 65% 超高大红率！',
    },
}

TacticalDepth.LOOT_CARRIER = {
    id             = 'loot_carrier',
    name           = '武装补给丧尸',
    unit_id_key    = 'zombie_loot_carrier',
    material       = 'armor', mass = 1.6, body_radius = 48,
    attack_dmg     = 10,
    hearing_mult   = 0.5,
    is_special     = true,
    is_boss        = false,
    hp             = 720,
    armor          = 14,
    move_speed     = 395,
    escape_seconds = 50, -- 50 秒内未击杀就会钻入下水道逃跑！
    cash_reward    = 3500,
    red_chance     = 0.18,
    spawn_times    = { 7 * 60, 17 * 60, 26 * 60 },
}

function TacticalDepth.get_vault(map_id)
    return TacticalDepth.VAULTS[map_id] or TacticalDepth.VAULTS[1]
end

function TacticalDepth.get_attachment(id)
    return TacticalDepth.ATTACHMENTS[id] or RogueGear.attachments[id]
end

function TacticalDepth.get_class(id)
    return TacticalDepth.CLASSES[id]
end

function TacticalDepth.get_gadget(id)
    return TacticalDepth.MAP_GADGETS[id]
end

return TacticalDepth
