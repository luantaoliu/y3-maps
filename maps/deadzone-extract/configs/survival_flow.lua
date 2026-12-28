--[[
    一路打过去的节奏：安全屋、警报捷径、尸潮导演
    ================================================================
    位置都由城市生成器给出（安全屋 = 带 S 门的地标，捷径 = layout.gates），这里只管规则和数值。
]]

return {
    -- 安全屋：关门喘口气，每人每间可领一次补给
    safehouse = {
        names       = { squad_spawn = '出发避难所', safehouse_1 = '商圈安全屋', safehouse_2 = '警务区安全屋', safehouse_3 = '码头安全屋' },
        close_sec   = 1.2,    -- 关门读条
        supply_sec  = 2.0,    -- 翻补给柜读条
        hold_sec    = 60,     -- 门最多撑这么久，之后被撞开
        warn_sec    = 10,     -- 撞开前提前警告
        cooldown    = 75,     -- 撞开或打开后，这么久才能再关
        heal_ratio  = 0.03,   -- 关门后每秒恢复最大生命的比例
        heal_cap    = 0.75,   -- 只能回到这个比例，剩下的靠医疗品
        ammo_ratio  = 0.35,   -- 补给柜：当前两把枪的口径各补携弹上限的这个比例
        armor_ratio = 0.35,   -- 护甲补到的最低耐久比例
        medical     = 'bandage',
        bounty      = 400,    -- 首次抵达每间中途安全屋，全队每人的赏金
        breach_noise = 1300,
    },

    -- 警报捷径：开门省路，代价是一波尸潮
    gate = {
        reach    = 330,
        seconds  = 3.0,
        noise    = 2300,
        alarm    = 14,        -- 警报持续时间，配乐同步
        waves    = 2,         -- 分几波来
        wave_gap = 7,
        counts   = { walker = 7, runner = 5 },
        special  = { hunter = 1 },  -- 第一波附带
        spawn    = { 850, 2100 },   -- 从多远的巷子里冒出来
    },

    -- 导演：平静 → 施压 → 尸潮 → 喘息
    director = {
        grace_sec    = 70,    -- 开局不来尸潮
        tick_sec     = 1,
        build_min    = 95,    -- 施压阶段至少、至多持续多久
        build_max    = 155,
        rush_sec     = 24,    -- 尸潮阶段最长时间，清完提前结束
        rush_clear   = 5,     -- 追兵少于这么多就算清完
        relax_sec    = 38,    -- 喘息：不补游荡怪、不刷小股
        stress_peak  = 55,    -- 压力到这个值直接进喘息，不落井下石
        stress_decay = 3,     -- 没人挨打时每秒回落
        stress_hurt  = 130,   -- 每损失 100% 生命增加的压力
        stress_down  = 55,    -- 有人倒地
        group_every  = 55,    -- 施压阶段每隔几秒来一小股
        group        = { walker = 2, runner = 1 },
        rush         = { walker = 6, runner = 3 },
        rush_night   = { walker = 6, runner = 4 },
        squad_scale  = { 1.00, 0.80, 0.80, 0.85 },  -- 1~4 人时上面数量的倍率
        city_scale   = { 0.66, 0.80, 3.30 },  -- 三座城市再乘一次
        spoils       = { ammo = 0.30, cash = 150 },  -- 守住一波后每人翻到的弹药（占上限比例）和赏金
        spawn        = { 950, 2300 },
        ahead_bias   = 700,   -- 从前进方向刷出的千分比，其余从身后
        special_gap  = 60,    -- 两只特感至少隔几秒
        special_cap  = 1,     -- 同时在场的特感上限，三人以上再加一只
    },
}
