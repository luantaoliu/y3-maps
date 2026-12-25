--[[
    世界法则数据：刺激、介质、材质、状态、爆发
    ================================================================
    这里只写「什么东西具有什么属性」，反应由 shared/scripts/world/reaction_world.lua 推导。
    严禁在这里或业务脚本里出现「道具 A 遇到道具 B」式的配对。

    数值口径：power 与伤害同单位；距离为 Y3 单位；时间为秒。
]]

local WorldLaws = {}

WorldLaws.tuning = {
    grid_size            = 300,
    max_patches          = 60,
    max_bursts_per_tick  = 6,     -- 连锁爆炸逐帧摊开，既有层次也不卡顿
    edge_power           = 0.35,  -- 爆发边缘保留的威力
    wall_leak            = 0.25,  -- 隔着实心墙时剩余的威力
    probe_step           = 70,
    arc_gap              = 90,    -- 良导体之间的跳弧距离
    contact_gap          = 15,    -- 普通身体要几乎贴上才会触电
    good_conductor       = 0.7,
    max_conduct_hops     = 9,
    max_conduct_nodes    = 40,
    shove_step           = 35,
    max_shove            = 620,
    slam_min             = 60,    -- 剩余推力低于此值视为轻轻碰到
    slam_cap             = 260,
    slam_power           = 0.55,
}

-- ============================================================================
-- 刺激：harm 为伤害系数，team_harm 按阵营再乘一次，applies 为可能附着的状态（取第一个成立的）
-- ============================================================================
WorldLaws.stimuli = {
    thermal   = { harm = 1.0, channel = 'thermal',  pen = 0.70, applies = { 'burning' } },
    electric  = { harm = 1.0, channel = 'electric', pen = 0.85, applies = { 'electrified' }, conducts = true, carrier_cue = 'electric_hum' },
    hydro     = { harm = 0,   channel = 'hydro',    pen = 0,    applies = { 'wet' } },
    cold      = { harm = 0.4, channel = 'cold',     pen = 0.50, applies = { 'brittle', 'chilled' } },
    kinetic   = { harm = 1.0, channel = 'blast',    pen = 0.50 },
    fragment  = { harm = 1.0, channel = 'blast',    pen = 0.35 },
    slam      = { harm = 1.0, channel = 'slam',     pen = 0.60, applies = { 'stunned' }, team_harm = { squad = 0.25 } },
    corrosive = { harm = 1.0, channel = 'acid',     pen = 1.00, applies = { 'corroded' } },
}

-- ============================================================================
-- 介质
--   on        对刺激的反应（drain 表示要先耗尽这片介质的存量）
--   emits     自身持续向范围内释放的刺激
--   contact   接触者受到的影响
--   slip      被推动时的滑行放大
-- ============================================================================
WorldLaws.media = {
    water = {
        name = '积水', ttl = 40, max_radius = 420, cue = 'water_spill',
        conductivity = 0.92, slip = 1.15,
        emits   = { kind = 'hydro', power = 9, every = 0.5 },
        contact = { status = 'wet', duration = 4 },
        on = {
            cold    = { min_power = 12, becomes = 'ice_sheet' },
            thermal = { drain = 0.9, cue = 'steam' },
        },
    },
    oil = {
        name = '燃油', ttl = 60, max_radius = 420, cue = 'oil_spill',
        slip = 1.8,
        contact = { status = 'oiled', duration = 7, speed = 0.62, glide = 0.35 },
        on = {
            thermal  = { min_power = 8, becomes = 'fire', burst = 'oil_flash', delay = 0.15 },
            electric = { min_power = 10, becomes = 'fire', burst = 'oil_flash', delay = 0.15 },
        },
    },
    fire = {
        name = '火场', ttl = 9, max_radius = 420, cue = 'fire_pool',
        emits   = { kind = 'thermal', power = 18, every = 0.5 },
        on = {
            hydro = { drain = 3.2, cue = 'steam' },
            cold  = { min_power = 10, cue = 'steam' },
        },
    },
    acid = {
        name = '强酸', ttl = 16, max_radius = 330, cue = 'acid_pool',
        emits   = { kind = 'corrosive', power = 11, every = 0.5 },
        contact = { speed = 0.85 },
        on = {
            hydro = { drain = 2.6, cue = 'acid_diluted' },
        },
    },
    ice_sheet = {
        name = '冰面', ttl = 26, max_radius = 420, cue = 'ice_form',
        slip = 2.2,
        contact = { speed = 0.9, glide = 0.8 },
        on = {
            thermal = { min_power = 8, becomes = 'water' },
        },
    },
    gas_cloud = {
        name = '可燃气', ttl = 55, max_radius = 420, cue = 'gas_leak',
        opaque = true,
        on = {
            thermal  = { min_power = 1, burst = 'thermobaric' },
            electric = { min_power = 1, burst = 'thermobaric' },
        },
    },
}

-- ============================================================================
-- 材质
-- ============================================================================
WorldLaws.materials = {
    flesh    = { conductivity = 0.35, response = { hydro = 1 } },
    armor    = { conductivity = 0.75, temper = true, response = { thermal = 0.75, kinetic = 0.85, corrosive = 1.2 } },
    metal    = { conductivity = 0.96, temper = true, response = { thermal = 0.10, electric = 0, cold = 0, corrosive = 2.4, slam = 0.2 } },
    concrete = { conductivity = 0,    response = { thermal = 0, electric = 0, cold = 0, corrosive = 0.5 } },
}

-- ============================================================================
-- 状态
--   needs / living   只有具备该属性的实体才会附着
--   on               附着期间受到刺激时的反应，触发后状态消耗
-- ============================================================================
WorldLaws.statuses = {
    wet = {
        name = '潮湿', duration = 8, apply_power = 4, cancels = { 'burning' },
        conductivity = 0.9, response = { electric = 1.9, thermal = 0.45, cold = 1.3 },
    },
    oiled = {
        name = '浸油', duration = 10, response = { thermal = 1.6 },
    },
    burning = {
        name = '着火', duration = 5, apply_power = 9, living = true, blocked_by = { 'wet' }, cancels = { 'chilled', 'brittle' },
        tick = { kind = 'thermal', damage = 22, radiate = 9 },
    },
    electrified = {
        name = '触电', duration = 1.1, apply_power = 14, living = true, speed = 0.12,
    },
    chilled = {
        name = '冻僵', duration = 6, apply_power = 8, living = true, blocked_by = { 'burning' }, speed = 0.6,
    },
    brittle = {
        name = '脆化', duration = 9, apply_power = 10, needs = 'temper', blocked_by = { 'burning' }, speed = 0.7,
        on = {
            kinetic = { min_power = 70, strip = 1.0, extra = 1.7, burst = 'armor_shards', spare_holder = true, cue = 'armor_shatter' },
            slam    = { min_power = 60, strip = 1.0, extra = 1.7, burst = 'armor_shards', spare_holder = true, cue = 'armor_shatter' },
        },
    },
    stunned = {
        name = '撞墙眩晕', duration = 1.8, apply_power = 30, living = true, speed = 0.05,
    },
    corroded = {
        name = '腐蚀', duration = 3, apply_power = 8, needs = 'temper', response = { kinetic = 1.15, fragment = 1.15 },
    },
}

-- ============================================================================
-- 爆发
--   waves  逐圈刺激；by_team 按阵营给不同威力，没写的用 power
--   spills 留下的介质
--   jet    挂在载体上持续喷射
-- ============================================================================
WorldLaws.bursts = {
    oil_flash = {
        cue = 'oil_ignite', noise = 1500, explosive = true,
        waves = { { kind = 'thermal', radius = 330, power = 62 } },
    },
    fuel_barrel = {
        cue = 'explosion_fuel', noise = 2200, explosive = true,
        waves = {
            { kind = 'kinetic', radius = 430, power = 300, push = 240, by_team = { squad = 95, fort = 260 } },
            { kind = 'thermal', radius = 300, power = 60 },
        },
        spills = { { medium = 'oil', radius = 250 }, { medium = 'fire', radius = 170 } },
    },
    fuel_leak = {
        cue = 'oil_spill', noise = 500,
        spills = { { medium = 'oil', radius = 300 } },
    },
    tanker_rupture = {
        cue = 'explosion_fuel', noise = 1900, explosive = true,
        waves = {
            { kind = 'kinetic', radius = 330, power = 210, push = 200, by_team = { squad = 46, fort = 320 } },
            { kind = 'thermal', radius = 280, power = 58 },
        },
        spills = { { medium = 'oil', radius = 280 }, { medium = 'fire', radius = 190 } },
    },
    boomer_blast = {
        cue = 'explosion_boomer', noise = 1900, explosive = true,
        waves = { { kind = 'kinetic', radius = 360, power = 230, push = 260, by_team = { squad = 54, fort = 960 } } },
    },
    toxic_boomer_blast = {
        cue = 'explosion_boomer', noise = 1900, explosive = true,
        waves = { { kind = 'kinetic', radius = 360, power = 230, push = 260, by_team = { squad = 54, fort = 960 } } },
        spills = { { medium = 'acid', radius = 240, ttl = 8 } },
    },
    thermobaric = {
        cue = 'gas_blast', noise = 2700, explosive = true,
        waves = {
            { kind = 'kinetic', radius = 560, power = 420, push = 420, by_team = { squad = 130, fort = 520 } },
            { kind = 'thermal', radius = 420, power = 46 },
        },
    },
    gas_vent = {
        cue = 'gas_leak', noise = 420,
        spills = { { medium = 'gas_cloud', radius = 340 } },
    },
    hydrant_break = {
        cue = 'hydrant_burst', noise = 650,
        spills = { { medium = 'water', radius = 330 } },
        jet = { kind = 'hydro', radius = 330, power = 26, push = 45, every = 0.5, duration = 14 },
    },
    cryo_break = {
        cue = 'cryo_burst', noise = 700,
        waves = { { kind = 'cold', radius = 400, power = 48 } },
    },
    acid_glob = {
        cue = 'acid_splash', noise = 0,
        waves = { { kind = 'corrosive', radius = 170, power = 26, by_team = { zombie = 0 } } },
        spills = { { medium = 'acid', radius = 190, ttl = 11 } },
    },
    transformer_arc = {
        cue = 'electric_arc', noise = 900,
        waves = { { kind = 'electric', radius = 230, power = 85 } },
    },
    armor_shards = {
        cue = 'armor_shards', noise = 0,
        waves = { { kind = 'fragment', radius = 300, power = 85, cone = 100, by_team = { squad = 0, fort = 0 } } },
    },
    frag = {
        cue = 'explosion_frag', noise = 1950, explosive = true,
        waves = { { kind = 'kinetic', radius = 390, power = 340, push = 190, by_team = { squad = 90, fort = 60 } } },
    },
    launcher_shell = {
        cue = 'explosion_frag', noise = 1950, explosive = true,
        waves = { { kind = 'kinetic', radius = 320, power = 300, push = 150, by_team = { squad = 60, fort = 40 } } },
    },
    cluster_charge = {
        cue = 'explosion_frag', noise = 1600, explosive = true,
        waves = { { kind = 'kinetic', radius = 400, power = 260, push = 90, by_team = { squad = 0, fort = 0 }, pen = 0.55 } },
    },
    claymore = {
        cue = 'explosion_claymore', noise = 1800, explosive = true,
        waves = { { kind = 'kinetic', radius = 420, power = 420, push = 230, by_team = { squad = 0, fort = 0 } } },
    },
    molotov = {
        cue = 'grenade_molotov', noise = 700,
        waves = { { kind = 'thermal', radius = 230, power = 22 } },
        spills = { { medium = 'fire', radius = 260, ttl = 8 } },
    },
    cryo_grenade = {
        cue = 'cryo_burst', noise = 500,
        waves = { { kind = 'cold', radius = 380, power = 55, by_team = { squad = 0 } } },
        spills = { { medium = 'ice_sheet', radius = 240, ttl = 10 } },
    },
    breach_charge = {
        cue = 'c4_boom', noise = 2300, explosive = true, breach = 320,
        waves = { { kind = 'kinetic', radius = 380, power = 480, push = 320, by_team = { squad = 120, fort = 300 } } },
    },
    strafe_round = {
        cue = 'a10_impact', noise = 2600, explosive = true,
        waves = {
            { kind = 'kinetic', radius = 260, power = 330, push = 150, by_team = { squad = 80, fort = 70 } },
            { kind = 'thermal', radius = 200, power = 20 },
        },
    },
    phosphorus = {
        cue = 'phosphorus_impact', noise = 2100, explosive = true,
        waves = { { kind = 'thermal', radius = 300, power = 46 } },
        spills = { { medium = 'fire', radius = 280, ttl = 15 } },
    },
    train_blast = {
        cue = 'tank_explosion', noise = 2600, explosive = true,
        waves = {
            { kind = 'kinetic', radius = 620, power = 900, push = 380, by_team = { squad = 0, fort = 0 } },
            { kind = 'thermal', radius = 480, power = 60, by_team = { squad = 0, fort = 0 } },
        },
        spills = { { medium = 'fire', radius = 300, ttl = 12 } },
    },
}

-- ============================================================================
-- 枪械对世界的作用：按弹种声明，不按具体枪名
--   impact       动能冲击（决定能否击碎脆甲、打爆物件）
--   muzzle       枪口火焰的热量，未消音时能点燃可燃气
--   close_range  超过此距离冲击只剩三成（霰弹）
-- 击退距离由枪械自身的 knockback 决定。
-- ============================================================================
WorldLaws.calibers = {
    pistol_smg   = { impact = 14,  muzzle = 3 },
    rifle_556    = { impact = 26,  muzzle = 4 },
    rifle_762    = { impact = 40,  muzzle = 5 },
    shotgun_12g  = { impact = 86,  muzzle = 6, close_range = 420 },
    sniper_heavy = { impact = 140, muzzle = 7 },
}

return WorldLaws
