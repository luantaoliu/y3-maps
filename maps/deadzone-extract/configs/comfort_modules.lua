--[[
    手感调校模块：可独立售卖、可叠加，全部受软上限约束
    ================================================================
    - 同一模块两种获取方式：平台永久（store_key）或营地金币单局体验（raid_price）。
    - 只买舒适，不买秒杀：没有任何一项直接增加枪械伤害。
    - effects 里的值是乘数（<1 为减少），由 scripts/core/tuning.lua 统一结算。
]]

local ComfortModules = {}

ComfortModules.ORDER = {
    'subsonic_core', 'mobility_frame', 'speed_hands', 'quick_interact',
    'lowlight_sense', 'ammo_rig', 'insulated_liner', 'fast_deploy',
}

ComfortModules.LIST = {
    subsonic_core = {
        id = 'subsonic_core', name = '内置亚音速消音模块', price_rmb = 18, store_key = 0, raid_price = 1800,
        effects = { noise = 0.68, heat = 0.70 },
        desc = '全枪引怪半径 -32%，街区警戒上涨 -30%，不占枪口配件槽。',
    },
    mobility_frame = {
        id = 'mobility_frame', name = '外骨骼减负支架', price_rmb = 18, store_key = 0, raid_price = 1700,
        effects = { move_add = 22, heavy = 0.50 },
        desc = '基础移速 +22，重甲、重机枪和重货的减速减半。',
    },
    speed_hands = {
        id = 'speed_hands', name = '快拔战术手套', price_rmb = 12, store_key = 0, raid_price = 1500,
        effects = { reload = 0.76, swap = 0.60 },
        desc = '换弹耗时 -24%，切枪更快。',
    },
    quick_interact = {
        id = 'quick_interact', name = '多功能破拆工具', price_rmb = 12, store_key = 0, raid_price = 1400,
        effects = { interact = 0.72 },
        desc = '搜箱、撬锁、修甲、急救读条 -28%。',
    },
    lowlight_sense = {
        id = 'lowlight_sense', name = '微光感知目镜', price_rmb = 12, store_key = 0, raid_price = 1500,
        effects = { lowlight = 1, hazard_sense = 1 },
        desc = '抵消黑夜视野缩减，并提前标出附近的环境隐患与特感。',
    },
    ammo_rig = {
        id = 'ammo_rig', name = '扩容携弹背心', price_rmb = 12, store_key = 0, raid_price = 1600,
        effects = { ammo_cap = 1.40, crate_ammo = 1.15, full_start_ammo = 1 },
        desc = '全口径携弹上限 +40%，开局满备弹，搜箱弹药 +15%。',
    },
    insulated_liner = {
        id = 'insulated_liner', name = '阻燃绝缘内衬', price_rmb = 12, store_key = 0, raid_price = 1500,
        effects = { env_self = 0.50, pen_add = 0.05 },
        desc = '火、电、酸对自身伤害 -50%，全枪穿甲 +5%。',
    },
    fast_deploy = {
        id = 'fast_deploy', name = '工事快装弹箱', price_rmb = 18, store_key = 0, raid_price = 2000,
        effects = { deploy = 0.60, turret_ammo = 1.30 },
        desc = '架墙架炮读条 -40%，炮台弹链 +30%。',
    },
}

-- 软上限：总倍率越过 knee 后，超出的部分只按 slope 计入，并且永远不低于/高于 limit。
-- 模块、天赋、角色、强化卡、配件的同类加成全部汇总后再过这一道。
ComfortModules.CAPS = {
    noise       = { knee = 0.55, slope = 0.50, limit = 0.30 },
    heat        = { knee = 0.60, slope = 0.50, limit = 0.45 },
    reload      = { knee = 0.60, slope = 0.40, limit = 0.42 },
    interact    = { knee = 0.60, slope = 0.40, limit = 0.45 },
    deploy      = { knee = 0.60, slope = 0.40, limit = 0.45 },
    env_self    = { knee = 0.50, slope = 0.50, limit = 0.25 },
    ammo_cap    = { knee = 1.40, slope = 0.50, limit = 1.70 },
    turret_ammo = { knee = 1.90, slope = 0.40, limit = 2.60 },
    move        = { knee = 1.22, slope = 0.40, limit = 1.38 },
}

function ComfortModules.get(id)
    return ComfortModules.LIST[id]
end

return ComfortModules
