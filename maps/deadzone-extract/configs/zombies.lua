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
    [1] = { hp_mult = 0.84, count_mult = 0.78, special_count_mult = 0.80, boss_hp_mult = 0.80 },
    [2] = { hp_mult = 1.08, count_mult = 1.40, special_count_mult = 1.25, boss_hp_mult = 1.40 },
    [3] = { hp_mult = 1.22, count_mult = 1.95, special_count_mult = 1.55, boss_hp_mult = 2.05 },
    [4] = { hp_mult = 1.35, count_mult = 2.45, special_count_mult = 1.85, boss_hp_mult = 2.80 },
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
        cash_reward    = 110,
        is_special     = true,
        is_boss        = false,
        ability        = {
            type            = 'explode_on_death',
            radius          = 360,
            player_damage   = 54,
            fort_damage     = 960,  -- 极强拆墙炸弹！不远程狙杀或买钢板加固极易破防
            noise_radius    = 1900,
        },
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
        cash_reward    = 145,
        is_special     = true,
        is_boss        = false,
        ability        = {
            type            = 'scream_summon',
            trigger_range   = 920,
            cooldown        = 13.0,
            noise_radius    = 2400, -- 吸引大范围丧尸
            summon_count    = 6,    -- 额外召出 6 只疾跑/行尸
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
        cash_reward    = 1500,
        is_special     = true,
        is_boss        = true,
        ability        = {
            type            = 'wall_breaker',
            cleave_radius   = 280,
            cooldown        = 6.5,
            fort_damage     = 950,
            player_damage   = 56,
        },
    },
}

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
