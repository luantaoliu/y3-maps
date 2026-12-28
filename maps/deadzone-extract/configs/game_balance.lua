--[[
    全局平衡与系统总控参数表（Game Balance Master Config）
    ================================================================
    设计目的：
    把分散在各个业务脚本里的基础常量全部收拢到这一张表。
    以后在 Windows 上试玩调手感、调节奏、调刷怪上限、调音效节流时，
    直接改这一个文件即可，完全不用翻找业务代码！
]]

local GameBalance = {
    debug_commands = false,
    overtime_seconds = 90,
    overtime_limit = 2,
    vote_seconds = 8,
}

-- 1. 幸存者基础属性
GameBalance.PLAYER = {
    base_max_hp          = 220,
    base_move_speed      = 320,
    downed_move_speed    = 60,
    downed_bleed_seconds = 35,
    pin_grace            = 5,     -- 被扑倒脱身后几秒内不会再被扑，避免多只猎手轮流锁死
    downed_hit_penalty   = 3,     -- 倒地后挨打，流血倒计时少几秒（每秒最多算一次）
    solo_rescue_sec      = 5,     -- 单人倒地后自动用绷带爬起所需时间
    revive_duration      = 4.0,
    revive_range         = 280,
    revive_hp_ratio      = 0.45,
    self_revive_hp_ratio = 0.55,
    ammo_share_range     = 600,
    swap_time            = 0.45,
    ammo_drop_bias       = 2.5,   -- 小队正在使用的口径，掉落权重倍率
    starter_weapon       = 'glock19',
    backup_sidearm       = 'glock19', -- 两把枪都没子弹时拔出的备用手枪，备弹不限，避免无弹可打的死局
    starter_armor        = 'police_vest',
    starter_ammo         = {
        pistol_smg   = 120,
        rifle_556    = 60,
        rifle_762    = 0,
        shotgun_12g  = 0,
        sniper_heavy = 0,
    },
    starter_throwables   = {
        frag_grenade  = 1,
        flashbang     = 1,
        smoke_grenade = 0,
        molotov       = 0,
        cryo_grenade  = 0,
        c4_charge     = 0,
    },
}

-- 2. 声音引怪与刷怪性能上限（保障 300+ 尸潮同屏流畅）
GameBalance.ZOMBIE_DIRECTOR = {
    noise_emit_cooldown    = 0.35,  -- 常规枪声引怪节流间隔（秒）
    zombie_reaggro_sec     = 1.5,   -- 单只丧尸重复接收声源指令最小间隔
    alert_memory_sec       = 12.0,  -- 被惊动后保持警觉的时长，期间不会再次触发连锁低吼
    growl_cooldown         = 9.0,   -- 同一只感染者两次低吼的最小间隔
    max_growls_per_noise   = 3,     -- 一次声响最多引发几只低吼
    ambient_cap_base       = 22,    -- 环境游荡丧尸基础上限（其余压力由 survival_flow 里的导演按节奏给）
    ambient_cap_per_player = 10,    -- 每多 1 名玩家增加的游荡上限
    ambient_batch          = 2,     -- 每次在每个风险层补几只
    ambient_batch_night    = 3,
    ambient_min_dist       = 1100,  -- 离玩家这么近的刷新位跳过
    ambient_refill_sec     = 18.0,  -- 环境补充刷怪周期（撤离期间自动暂停）
    horde_batch_interval   = 0.15,  -- 尸潮分帧刷怪间隔（秒）
    horde_batch_size       = 4,     -- 每帧批次刷出只数
    alive_cap              = 300,   -- 全场感染者总数上限，尸潮满员时排队，腾出位置再继续刷（首领不受限）
    horde_spawn_dist       = 1600,  -- 撤离尸潮刷新距阵地中心距离
}

-- 3. 3D 枪声与粒子特效节流预算（防止 M249/AA-12/加特林 齐射爆音或掉帧）
GameBalance.FX_THROTTLE = {
    -- 同一种枪声的最小重播间隔（秒）：机枪/极速冲锋枪适度合并，重狙/霰弹 0 延迟绝不漏播
    min_sfx_interval_default = 0.06,
    min_sfx_interval_by_key  = {
        fire_vector        = 0.075,
        fire_m249          = 0.08,
        fire_m240b         = 0.085,
        fire_aa12          = 0.12,
        fire_bizon         = 0.075,
        fire_p90           = 0.08,
        fire_m134_minigun  = 0.075,
        fire_flamethrower  = 0.11,
        turret_mg_fire     = 0.09,
        turret_gatling     = 0.08,
        turret_flamer_fire = 0.11,
        fire_awm           = 0.0,
        fire_barrett_m82   = 0.0,
        fire_r870          = 0.0,
        fire_m590          = 0.0,
        fire_spas12        = 0.0,
        fire_m32_gl        = 0.0,
        hit_crit           = 0.08,
        hit_armor_ricochet = 0.10,
    },
    -- 每秒非关键粒子（血雾/抛壳/火花）最大并发预算，优先保证枪口火光/爆炸/信号烟
    max_minor_vfx_per_sec = 28,
}

-- 4. 场景交互与搜索规则
GameBalance.INTERACTION = {
    interact_radius      = 340,
    extract_call_radius  = 750,
    crates_per_normal    = 10,  -- 绿/黄区开局刷出的真实物资箱数
    crates_per_red       = 8,   -- 红区开局刷出的高危保险箱数
    throwable_drop_rate  = 0.30,
    armor_drop_slice     = 0.14,
    armor_plate_repair   = 220,
    armor_plate_time     = 2.2,
}

-- 全队同时架设的工事上限。囤得再多也只能换质量和补位，堆不出无限防线。
GameBalance.BUILD_LIMIT = {
    turret_base = 1, turret_per_player = 1,  -- 自动炮台
    solid_base  = 3, solid_per_player  = 2,  -- 全部实体工事（含炮台）
}

---@param players integer
---@return integer turrets, integer solids
function GameBalance.build_limit(players)
    local b = GameBalance.BUILD_LIMIT
    return b.turret_base + b.turret_per_player * players, b.solid_base + b.solid_per_player * players
end

-- 6. 昼夜与暗黑视野基准（Y3 厘米半径）
GameBalance.VISION = {
    day        = 1650,
    dusk       = 1150,
    night      = 900,
    floodlight = 1800,
    thermal    = 1800,
}

-- 5. 战斗循环与炮台频率
GameBalance.TICKS = {
    weapon_loop_sec      = 0.05, -- 20Hz 玩家自动锁敌射击循环
    turret_loop_sec      = 0.10, -- 10Hz 自动炮台索敌循环
    trap_loop_sec        = 0.50, -- 2Hz 铁丝网/阔剑地雷检测
}

-- 威胁导演
GameBalance.THREAT = {
    lure_every     = 4,     -- 血腥味与灯光每隔几秒扩散一次
    max_sense      = 1.5,   -- 感官倍率（如 scent）的上限，用于框定查询范围
    blood_hp_ratio = 0.40,  -- 生命低于此比例开始流血
    hint_reach     = 320,   -- 人人可见的隐患提示距离
    sense_reach    = 950,   -- 微光感知模块的提示距离
}

return GameBalance
