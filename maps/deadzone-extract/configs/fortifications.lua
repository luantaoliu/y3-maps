--[[
    局内可搜刮与可部署工事配置表
    ================================================================
    工事占背包格数，玩家在搜索阶段需要权衡“带大红”还是“带炮台/防护墙”
    用于终局自选撤离点的尸潮防守战。

    世界属性（与街边物件同一套写法，反应由 configs/world_laws.lua 推导）：
      material     材质，metal 会导电
      body_radius  占地半径            solid   是否实心（能把怪撞晕）
      payload      损毁或受热时放出的东西
      emitter      自带能量源          light_radius  强光半径（照明，也会引怪）
]]

local Fortifications = {}

Fortifications.LIST = {
    wire_barricade = {
        id           = 'wire_barricade',
        name         = '铁丝网路障',
        rarity       = 'common',
        kind         = 'barrier',
        unit_id_key  = 'fort_wire',
        material     = 'metal', body_radius = 120,
        max_hp       = 650,
        armor        = 2,
        slow_radius  = 240,
        slow_ratio   = 0.45,  -- 减速 45%
        bleed_dps    = 14,    -- 经过持续刮伤
        deploy_time  = 1.2,
        value        = 350,
        desc         = '铺设在防护墙前方，大幅减速冲锋丧尸并造成持续流血。',
    },

    wall_riot = {
        id           = 'wall_riot',
        name         = '防爆防护墙',
        rarity       = 'uncommon',
        kind         = 'wall',
        unit_id_key  = 'fort_wall_riot',
        material     = 'metal', body_radius = 78, solid = true,
        max_hp       = 2150,
        armor        = 11,
        deploy_time  = 1.8,
        repair_hp    = 850,
        value        = 900,
        desc         = '厚重钢板防爆墙，用于堵死撤离点路口，可被队友反复维修。',
    },

    claymore = {
        id           = 'claymore',
        name         = '阔剑定向地雷',
        rarity       = 'uncommon',
        kind         = 'trap',
        unit_id_key  = 'fort_claymore',
        material     = 'metal', body_radius = 20,
        max_hp       = 120,
        armor        = 0,
        trigger_rad  = 200,
        burst        = 'claymore',
        deploy_time  = 1.0,
        value        = 750,
        desc         = '丧尸踏入触发半径立即爆破，重创特感与密集尸群。',
    },

    ammo_box = {
        id           = 'ammo_box',
        name         = '战术补给弹药箱',
        rarity       = 'uncommon',
        kind         = 'supply',
        unit_id_key  = 'fort_ammo_box',
        material     = 'metal', body_radius = 45,
        max_hp       = 450,
        armor        = 4,
        charges      = 4,     -- 全队总共可补给 4 次
        refill_ratio = 0.75,  -- 每次补满 75% 对应口径备弹
        deploy_time  = 1.0,
        value        = 1100,
        desc         = '撤离守点续航核心，可供全队交互补充各口径弹药与炮台弹链。',
    },

    floodlight = {
        id           = 'floodlight',
        name         = '军用探照灯',
        rarity       = 'uncommon',
        kind         = 'utility',
        unit_id_key  = 'fort_floodlight',
        material     = 'metal', body_radius = 40,
        max_hp       = 500,
        armor        = 4,
        light_radius = 1800,
        gun_range    = 1.10,  -- 照明范围内的枪械射程
        deploy_time  = 1.2,
        value        = 800,
        desc         = '入夜撤离神器，大幅扩展阵地视野并让射程内的狙击/炮台提前索敌。',
    },

    turret_mg = {
        id           = 'turret_mg',
        name         = '轻型机枪炮台',
        rarity       = 'rare',
        kind         = 'turret',
        unit_id_key  = 'fort_turret_mg',
        material     = 'metal', body_radius = 50, solid = true,
        ammo_supply  = 'rifle_556',
        max_hp       = 950,
        armor        = 8,
        deploy_time  = 2.2,
        range        = 1150,
        damage       = 21,
        pellets      = 1,
        rpm          = 460,   -- 持续输出 ~161 DPS
        armor_pen    = 0.22,
        max_ammo     = 260,
        noise_radius = 1550,
        sfx_fire     = 'turret_mg_fire',
        vfx_muzzle   = 'muzzle_rifle',
        value        = 2800,
        desc         = '自动索敌 5.56 机枪哨戒塔，自带 260 发弹链，可架成交叉火力网。',
    },

    turret_shotgun = {
        id           = 'turret_shotgun',
        name         = '自动霰弹炮台',
        rarity       = 'epic',
        kind         = 'turret',
        unit_id_key  = 'fort_turret_sg',
        material     = 'metal', body_radius = 52, solid = true,
        ammo_supply  = 'shotgun_12g',
        max_hp       = 1100,
        armor        = 10,
        deploy_time  = 2.5,
        range        = 680,
        damage       = 24,
        pellets      = 6,     -- 扇形群伤+击退
        rpm          = 110,
        armor_pen    = 0.22,
        knockback    = 110,
        max_ammo     = 80,
        noise_radius = 1850,
        sfx_fire     = 'turret_sg_fire',
        vfx_muzzle   = 'muzzle_shotgun',
        value        = 5600,
        desc         = '架在防爆墙后方的近距清潮炮台，每次开火强力击退冲破防线的尸群。',
    },

    turret_gatling = {
        id           = 'turret_gatling',
        name         = '重型加特林炮台',
        rarity       = 'legendary',
        kind         = 'turret',
        unit_id_key  = 'fort_turret_gatling',
        material     = 'metal', body_radius = 60, solid = true,
        ammo_supply  = 'rifle_556',
        max_hp       = 1500,
        armor        = 14,
        deploy_time  = 3.0,
        range        = 1350,
        damage       = 28,
        pellets      = 1,
        rpm          = 900,   -- 420 DPS 恐怖火力压制！
        armor_pen    = 0.45,
        pierce       = 2,
        max_ammo     = 520,
        noise_radius = 2150,
        sfx_fire     = 'turret_gatling',
        vfx_muzzle   = 'muzzle_lmg',
        value        = 12500,
        desc             = '红区军用极品防线炮台，六管火神狂暴压制，守高危停机坪的镇场核心。',
    },

    -- 【图 02 港口地铁专属工事】
    fuel_barrel_trap = {
        id           = 'fuel_barrel_trap',
        name         = '高爆汽油桶陷阱（图2专属）',
        rarity       = 'rare',
        kind         = 'trap',
        exclusive_map= 2,
        unit_id_key  = 'fort_fuel_barrel',
        material     = 'metal', body_radius = 42,
        payload      = {
            thermal = { min_power = 12, burst = 'fuel_barrel', consume = true, delay = 0.2 },
            kinetic = { min_power = 80, burst = 'fuel_barrel', consume = true },
            broken  = { burst = 'fuel_barrel' },
        },
        max_hp       = 180,
        armor        = 0,
        trigger_rad  = 240,
        burst        = 'fuel_barrel',
        deploy_time  = 1.2,
        value        = 1800,
        desc         = '【图2专属】摆在集装箱路口或地铁站台口，引爆后大范围烈焰爆破重创尸潮！',
    },

    portable_generator = {
        id           = 'portable_generator',
        name         = '便携蓄电池发电机（图2专属）',
        rarity       = 'epic',
        kind         = 'utility',
        exclusive_map= 2,
        unit_id_key  = 'fort_generator',
        material     = 'metal', body_radius = 48, solid = true,
        -- 外壳漏电：贴着钢墙或积水时整排带电，对绝缘手套里的小队威力很小
        emitter      = { kind = 'electric', power = 34, every = 1.0, reach = 60, by_team = { squad = 4 } },
        max_hp       = 800,
        armor        = 6,
        buff_radius  = 650,
        light_radius = 650,
        turret_boost = 1.25,  -- 为周围 6.5 米内所有自动炮台提供 +25% 射速/伤害！
        deploy_time  = 2.0,
        value        = 4200,
        desc         = '【图2专属】照亮周围并给炮台 +25% 火力；外壳漏电，挨着钢墙或站在积水里能让整排通电。',
    },

    -- 【图 03 零号研究所专属工事】
    turret_flamer = {
        id           = 'turret_flamer',
        name         = '自动火焰喷射炮台（图3专属）',
        rarity       = 'legendary',
        kind         = 'turret',
        exclusive_map= 3,
        unit_id_key  = 'fort_turret_flamer',
        material     = 'metal', body_radius = 58, solid = true,
        ammo_supply  = 'shotgun_12g',
        on_hit       = { stimulus = 'thermal', power = 14, radius = 120, squad_power = 3 },
        max_hp       = 1350,
        armor        = 12,
        deploy_time  = 2.6,
        range        = 760,
        damage       = 36,
        pellets      = 1,
        rpm          = 560,
        armor_pen    = 0.78,  -- 火焰穿透重甲！
        pierce       = 4,
        max_ammo     = 420,
        noise_radius = 1550,
        sfx_fire     = 'turret_flamer_fire',
        vfx_muzzle   = 'vfx_flamer_cone',
        value        = 13800,
        desc         = '【图3专属】架在停机坪墙口自动喷射扇形火柱，烧穿防爆警尸与暴君护甲！',
    },

    -- 【v1.4 新增：全图高阶战术干扰工事】
    turret_emp = {
        id             = 'turret_emp',
        name           = 'EMP 震荡干扰塔',
        rarity         = 'epic',
        kind           = 'emp',
        unit_id_key    = 'fort_turret_emp',
        material       = 'metal', body_radius = 50, solid = true,
        max_hp         = 1050,
        armor          = 9,
        deploy_time    = 2.2,
        pulse_interval = 4.0,  -- 每 4 秒释放一次电磁脉冲
        pulse_radius   = 480,
        slow_ratio     = 0.35, -- 减速 35%
        stun_sec       = 1.6,  -- 眩晕并打断尖叫者/猎手技能 1.6 秒
        noise_radius   = 900,
        sfx_fire       = 'turret_emp_pulse',
        vfx_muzzle     = 'vfx_emp_pulse',
        value          = 4800,
        desc           = '周期释放电磁震荡波，减速周围尸潮并打断尖叫者与猎手扑杀，高危撤离核心控制塔！',
    },
}

function Fortifications.get(fort_id)
    return Fortifications.LIST[fort_id]
end

return Fortifications
