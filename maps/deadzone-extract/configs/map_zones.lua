--[[
    风险层刷怪池、单局时间轴、4 个自选撤离点
    ================================================================
    撤离点机关 device 由 scripts/core/defense.lua 按 kind 执行：
      gate         按 block_ratio 拦下下一波普通敌人，Boss 可破门
      aura         范围治疗
      strike       沿直线引爆一串 burst
      mounted_gun  固定机枪，消耗弹药
]]

local MapZones = {}

-- 20~40 分钟单局时间轴（秒）
MapZones.TIMELINE = {
    dusk_start_sec      = 15 * 60,  -- 15:00 进入黄昏（特感增多，提醒考虑路线）
    night_start_sec     = 30 * 60,  -- 30:00 正式入夜暴走（全图警报、丧尸强化）
    day_hour            = 10.0,     -- Y3 昼夜小时：白天
    dusk_hour           = 17.5,     -- Y3 昼夜小时：黄昏
    night_hour          = 23.0,     -- Y3 昼夜小时：深夜
}

-- 三个风险层。哪个片区属于哪一层由 configs/maps_roster.lua 的 risk 决定，位置由城市种子决定
MapZones.ZONES = {
    green = {
        id            = 'green',
        name          = '绿区',
        spawn_pool    = { walker = 72, runner = 24, riot = 4 },
    },
    yellow = {
        id            = 'yellow',
        name          = '黄区',
        spawn_pool    = { walker = 44, runner = 24, riot = 12, boomer = 8, hunter = 7, screamer = 5 },
    },
    red = {
        id            = 'red',
        name          = '红区',
        spawn_pool    = { walker = 26, runner = 22, riot = 16, boomer = 14, hunter = 12, screamer = 10 },
    },
}

-- 4 个特色自选撤离点（把“挑地形建防线守尸潮”和“撤离登机”融为一体）
MapZones.EXTRACTION_POINTS = {
    [1] = {
        id              = 1,
        code            = 'tunnel',
        name            = '1号撤离点 · 南郊隧道检查站（绿区窄口）',
        zone            = 'green',
        point_key       = 'extract_tunnel',
        boarding_radius = 450,
        prep_seconds    = 45,   -- 拉信号后战前布防时间
        hold_seconds    = 135,  -- 守点尸潮总时长
        boarding_window = 25,   -- 直升机落地登机倒计时
        reward_mult     = 1.0,
        device          = { kind = 'gate', hint = '闸门拦下下一波四成普通敌人，暴君可破门', block_ratio = 0.40, sfx = 'gate_slam' },
        spawn_angles    = { 15, 35 }, -- 窄口：主要从单侧涌来，但尸潮与自爆胖子极具压迫感
        -- 难度分层：前两波稳步热身，【第 3 波终局总攻】陡然加压（逼出大背包囤墙+炮台或团队配合！）
        waves           = {
            { at_sec = 0,  counts = { walker = 16, runner = 6,  riot = 2, boomer = 1 } },
            { at_sec = 45, counts = { walker = 24, runner = 10, riot = 3, boomer = 2, hunter = 2, screamer = 1 } },
            { at_sec = 90, counts = { walker = 40, runner = 18, riot = 6, boomer = 5, hunter = 3, screamer = 2 } },
        },
    },
    [2] = {
        id              = 2,
        code            = 'hospital',
        name            = '2号撤离点 · 市立医院急诊广场（黄区双口）',
        zone            = 'yellow',
        point_key       = 'extract_hospital',
        boarding_radius = 480,
        prep_seconds    = 50,
        hold_seconds    = 150,
        boarding_window = 25,
        reward_mult     = 1.2,
        device          = { kind = 'aura', hint = '急救站为圈内队员治疗 15 秒', duration = 15, heal = 8,
            sfx = 'med_station', vfx = 'vfx_heal_aura' },
        spawn_angles    = { 45, 225 }, -- 双路口夹角
        waves           = {
            { at_sec = 0,   counts = { walker = 18, runner = 7,  riot = 2, boomer = 1 } },
            { at_sec = 50,  counts = { walker = 26, runner = 12, riot = 4, boomer = 3, hunter = 2, screamer = 1 } },
            { at_sec = 100, counts = { walker = 38, runner = 18, riot = 6, boomer = 4, hunter = 3, screamer = 2, tyrant = 1 } },
        },
    },
    [3] = {
        id              = 3,
        code            = 'overpass',
        name            = '3号撤离点 · 高速高架桥匝道（黄红直道）',
        zone            = 'yellow',
        point_key       = 'extract_overpass',
        boarding_radius = 460,
        prep_seconds    = 55,
        hold_seconds    = 165,
        boarding_window = 25,
        reward_mult     = 1.35,
        device          = { kind = 'strike', hint = '引爆油罐，重创桥面两侧直线上的敌人', burst = 'train_blast',
            angle = 0, offsets = { -1300, -750, 750, 1300 } },
        spawn_angles    = { 0, 180 }, -- 长直道，利于狙击贯穿与机枪扫射
        waves           = {
            { at_sec = 0,   counts = { walker = 20, runner = 10, riot = 3, boomer = 2 } },
            { at_sec = 55,  counts = { walker = 28, runner = 14, riot = 5, boomer = 3, hunter = 2, screamer = 1 } },
            { at_sec = 110, counts = { walker = 44, runner = 20, riot = 7, boomer = 5, hunter = 3, screamer = 2, tyrant = 1 } },
        },
    },
    [4] = {
        id              = 4,
        code            = 'helipad',
        name            = '4号撤离点 · 军事基地停机坪（红区四面高危）',
        zone            = 'red',
        point_key       = 'extract_helipad',
        boarding_radius = 520,
        prep_seconds    = 60,
        hold_seconds    = 180,
        boarding_window = 30,
        reward_mult     = 1.6,  -- 富贵险中求 ×1.6 撤离倍率
        device          = { kind = 'mounted_gun', hint = '操作重机枪，留在圈内，每秒消耗 3 发 5.56 弹，最多 20 秒',
            duration = 20, ammo = 'rifle_556', ammo_cost = 3, range = 1400, targets = 5, damage = 240, pen = 0.6, sfx = 'mounted_mg' },
        spawn_angles    = { 0, 90, 180, 270 }, -- 四面围攻
        waves           = {
            { at_sec = 0,   counts = { walker = 22, runner = 12, riot = 5,  boomer = 2, hunter = 2 } },
            { at_sec = 60,  counts = { walker = 32, runner = 16, riot = 7,  boomer = 4, hunter = 3, screamer = 2, tyrant = 1 } },
            { at_sec = 120, counts = { walker = 48, runner = 24, riot = 10, boomer = 6, hunter = 4, screamer = 2, tyrant = 2 } },
        },
    },
}

return MapZones
