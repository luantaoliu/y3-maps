--[[
    丧尸与特感配置表 + 1~4 人动态缩放规则
    ================================================================
    护甲公式沿用标准非线性减伤：
        实际护甲 = armor * (1 - weapon.armor_pen)
        减伤率   = (实际护甲 * 0.06) / (1 + 实际护甲 * 0.06)
]]

local Zombies = {}

-- 1~4 人联机动态缩放系数（特感数量独立收敛，防止 3~4 人自爆胖子指数级秒墙）
Zombies.PLAYER_SCALING = {
    [1] = { hp_mult = 0.84, count_mult = 0.60, special_count_mult = 0.70, boss_hp_mult = 0.50 },
    [2] = { hp_mult = 1.08, count_mult = 1.30, special_count_mult = 1.25, boss_hp_mult = 1.25 },
    [3] = { hp_mult = 1.22, count_mult = 2.08, special_count_mult = 1.55, boss_hp_mult = 2.05 },
    [4] = { hp_mult = 1.35, count_mult = 2.95, special_count_mult = 1.85, boss_hp_mult = 2.80 },
}

-- 入夜狂暴加成
Zombies.NIGHT_BUFF = {
    speed_mult = 1.25,
    dmg_mult   = 1.20,
    hearing_mult = 1.35,
}

Zombies.LIST = {
    walker = {
        id             = 'walker',
        name           = '普通行尸',
        unit_id_key    = 'zombie_walker',
        hp             = 140,
        armor          = 0,
        move_speed     = 245,
        attack_dmg     = 20,
        attack_range   = 110,
        wall_dmg_mult  = 1.45,
        hearing_mult   = 1.0,
        material       = 'flesh', mass = 1.0, body_radius = 40,
        cash_reward    = 18,
        is_special     = false,
        is_boss        = false,
        ability        = nil,
    },

    runner = {
        id             = 'runner',
        name           = '疾跑丧尸',
        unit_id_key    = 'zombie_runner',
        hp             = 90,
        armor          = 0,
        move_speed     = 420,
        attack_dmg     = 21,
        attack_range   = 110,
        wall_dmg_mult  = 0.9,
        hearing_mult   = 1.25,
        material       = 'flesh', mass = 0.8, body_radius = 36, scent = 1.0,
        cash_reward    = 28,
        is_special     = false,
        is_boss        = false,
        ability        = nil,
    },

    riot = {
        id             = 'riot',
        name           = '防爆警尸',
        unit_id_key    = 'zombie_riot',
        hp             = 310,
        armor          = 24,    -- 高甲：白/绿无穿甲枪很刮痧，逼出穿甲步枪或商城穿甲钨芯弹盒
        move_speed     = 210,
        attack_dmg     = 26,
        attack_range   = 120,
        wall_dmg_mult  = 1.4,
        hearing_mult   = 0.9,
        material       = 'armor', mass = 1.8, body_radius = 48,
        cash_reward    = 80,
        is_special     = true,
        is_boss        = false,
        ability        = nil,
    },

    boomer = {
        id             = 'boomer',
        name           = '自爆胖子',
        unit_id_key    = 'zombie_boomer',
        hp             = 290,
        armor          = 5,
        move_speed     = 225,
        attack_dmg     = 24,
        attack_range   = 130,
        wall_dmg_mult  = 2.6,
        hearing_mult   = 1.0,
        material       = 'flesh', mass = 1.5, body_radius = 56,
        payload        = { broken = { burst = 'boomer_blast' } },
        cash_reward    = 110,
        is_special     = true,
        is_boss        = false,
        ability        = nil,  -- 自爆由载荷 payload 声明，见 configs/world_laws.lua 的 boomer_blast
    },

    hunter = {
        id             = 'hunter',
        name           = '扑杀猎手',
        unit_id_key    = 'zombie_hunter',
        hp             = 210,
        armor          = 3,
        move_speed     = 450,
        attack_dmg     = 32,
        attack_range   = 130,
        wall_dmg_mult  = 0.8,
        hearing_mult   = 1.35,
        material       = 'flesh', mass = 0.9, body_radius = 40, scent = 1.3,
        cash_reward    = 125,
        is_special     = true,
        is_boss        = false,
        ability        = {
            type            = 'pounce',
            trigger_range   = 470,
            cooldown        = 8.5,
            pin_duration    = 3.8,  -- 扑倒压制，逼队友快速集火/震撼弹解救
            bonus_damage    = 46,
        },
    },

    screamer = {
        id             = 'screamer',
        name           = '尖叫者',
        unit_id_key    = 'zombie_screamer',
        hp             = 175,
        armor          = 0,
        move_speed     = 270,
        attack_dmg     = 16,
        attack_range   = 120,
        wall_dmg_mult  = 0.6,
        hearing_mult   = 1.5,
        material       = 'flesh', mass = 0.9, body_radius = 38,
        cash_reward    = 145,
        is_special     = true,
        is_boss        = false,
        ability        = {
            type            = 'scream_summon',
            trigger_range   = 920,
            cooldown        = 13.0,
            noise_radius    = 2400, -- 吸引大范围丧尸
            summon_count    = 6,    -- 额外召出 6 只疾跑/行尸
            keep_range      = 620,  -- 协同度高的城市里会停在这个距离外
        },
    },

    tanker = {
        id             = 'tanker',
        name           = '背罐工程尸',
        unit_id_key    = 'zombie_tanker',
        hp             = 260,
        armor          = 8,
        move_speed     = 235,
        attack_dmg     = 24,
        attack_range   = 125,
        wall_dmg_mult  = 1.6,
        hearing_mult   = 1.0,
        material       = 'flesh', mass = 1.6, body_radius = 50,
        payload        = {
            thermal = { min_power = 20, burst = 'tanker_rupture', consume = false },
            broken  = { burst = 'tanker_rupture' },
        },
        cash_reward    = 130,
        is_special     = true,
        is_boss        = false,
        ability        = nil,
    },

    spitter = {
        id             = 'spitter',
        name           = '防化酸液尸',
        unit_id_key    = 'zombie_spitter',
        hp             = 230,
        armor          = 10,
        move_speed     = 250,
        attack_dmg     = 18,
        attack_range   = 120,
        wall_dmg_mult  = 1.0,
        hearing_mult   = 1.1,
        material       = 'flesh', mass = 1.1, body_radius = 42,
        cash_reward    = 160,
        is_special     = true,
        is_boss        = false,
        ability        = {
            type            = 'lob_burst',
            burst           = 'acid_glob',
            trigger_range   = 880,
            cooldown        = 7.0,
            flight_sec      = 0.9,  -- 抛射飞行时间，给玩家走位窗口
            prefers         = 'fort',
            keep_range      = 640,
        },
    },

    tyrant = {
        id             = 'tyrant',
        name           = '暴君（重甲变异体）',
        unit_id_key    = 'zombie_tyrant',
        hp             = 3800,
        armor          = 32,
        move_speed     = 260,
        attack_dmg     = 64,
        attack_range   = 185,
        wall_dmg_mult  = 3.6,   -- 拆墙噩梦，需重机枪+狙击+炮台集火
        hearing_mult   = 1.4,
        material       = 'armor', mass = 6.0, body_radius = 90,
        cash_reward    = 1500,
        is_special     = true,
        is_boss        = true,
        ability        = {
            type            = 'wall_breaker',
            cleave_radius   = 280,
            cooldown        = 6.5,
            fort_damage     = 950,
            player_damage   = 36,
        },
    },
}

-- 听力最好的感染者倍率，用于一次性框定声音查询范围
Zombies.MAX_HEARING = 1.5

---获取人数对应的动态倍率
---@param player_count integer
---@return table
function Zombies.get_scaling(player_count)
    local n = math.max(1, math.min(4, player_count or 1))
    return Zombies.PLAYER_SCALING[n]
end

---护甲减伤计算（含枪械护甲穿透）
---@param raw_damage number
---@param armor number
---@param armor_pen number
---@return number final_damage
function Zombies.apply_armor(raw_damage, armor, armor_pen)
    local eff_armor = math.max(0, (armor or 0) * (1.0 - (armor_pen or 0)))
    local reduce = (eff_armor * 0.06) / (1.0 + eff_armor * 0.06)
    return math.max(1, raw_damage * (1.0 - reduce))
end

return Zombies
