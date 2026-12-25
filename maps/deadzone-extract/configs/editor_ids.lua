--[[
    Y3 编辑器资源与场景 ID 唯一映射表
    ================================================================
    说明：
    1. 所有业务脚本严禁硬编码编辑器 ID，统一从本表读取。
    2. 在 Windows 上打开 Y3 编辑器搭好物编、音效、特效和地形点位后，
       只需把真实数字 ID 和坐标填入本表，整套 Lua 代码即可直接运行。
    3. 数值为 0 表示“暂未绑定编辑器资源”，脚本会自动安全跳过特效/音效
       或使用占位兜底，不会引起报错崩溃。
    4. 业务脚本一律经 scripts/core/assets.lua 取用，不直接读本表的资源字段。
]]

---@class EditorIDs
local EditorIDs = {}

-- 1. 单位物编 ID（编辑器 -> 物编 -> 单位）
EditorIDs.units = {
    -- 幸存者英雄（玩家主控单位）
    survivor_hero      = 134217857,

    -- 丧尸与特感
    zombie_walker      = 134218001, -- 普通行尸
    zombie_runner      = 134218002, -- 疾跑丧尸
    zombie_riot        = 134218003, -- 防爆警尸
    zombie_boomer      = 134218004, -- 自爆胖子
    zombie_hunter      = 134218005, -- 扑杀猎手
    zombie_screamer    = 134218006, -- 尖叫者
    zombie_tyrant      = 134218007, -- 暴君 Boss
    zombie_loot_carrier= 134218008, -- 武装补给丧尸（背大包高速逃窜，打死爆紫/金装与配件）
    zombie_tanker      = 0,         -- 背罐工程尸（未绑定时借用自爆胖子）
    zombie_spitter     = 0,         -- 防化酸液尸（未绑定时借用尖叫者）

    -- 可部署工事（单位/建筑型）
    fort_wire          = 134219001, -- 铁丝网路障
    fort_wall_riot     = 134219002, -- 防爆防护墙
    fort_claymore      = 134219003, -- 阔剑定向地雷
    fort_ammo_box      = 134219004, -- 战术补给弹药箱
    fort_floodlight    = 134219005, -- 军用探照灯
    fort_turret_mg     = 134219006, -- 轻型机枪炮台
    fort_turret_sg     = 134219007, -- 自动霰弹炮台
    -- 单位物编：新增地图专属工事与装甲列车
    fort_turret_gatling= 134219008, -- 重型加特林炮台
    fort_fuel_barrel   = 134219009, -- 【图2专属】便携高爆汽油桶陷阱
    fort_generator     = 134219010, -- 【图2专属】便携蓄电池发电机（给炮台超频+照明）
    fort_turret_flamer = 134219011, -- 【图3专属】自动火焰喷射炮台
    fort_turret_emp    = 134219012, -- EMP 震荡干扰塔（减速 + 打断特感技能）

    -- 场景交互物
    loot_crate         = 134219101, -- 搜索物资箱/保险箱
    extract_beacon     = 134219102, -- 撤离信号信标
    rescue_heli        = 134219103, -- 救援武装直升机
    airdrop_crate      = 134219104, -- 军用空投补给箱
    ally_relic_bag     = 134219105, -- 阵亡队友遗物装备包
    power_switch       = 134219106, -- 【图2专属】地铁区段配电箱
    armored_train      = 134219107, -- 【图2专属】重装甲撤离列车
    vault_door         = 134219108, -- 隐藏上锁密室门（需对应地图门禁钥匙卡刷卡开启）
    sos_radio          = 134219109, -- 突发无线电求救终端
    comms_hub          = 0,         -- 通讯支点终端（呼叫空袭）
}

-- 1.1 单位降级链：某个单位没绑定时依次借用，最后落到 default。
--     default 必须真实存在，否则刷不出单位。
EditorIDs.unit_fallbacks = {
    default             = 'survivor_hero',
    zombie_tanker       = 'zombie_boomer',
    zombie_spitter      = 'zombie_screamer',
    zombie_screamer     = 'zombie_walker',
    zombie_boomer       = 'zombie_walker',
    zombie_hunter       = 'zombie_runner',
    zombie_runner       = 'zombie_walker',
    zombie_riot         = 'zombie_walker',
    zombie_tyrant       = 'zombie_riot',
    zombie_loot_carrier = 'zombie_riot',
    comms_hub           = 'sos_radio',
    sos_radio           = 'extract_beacon',
    power_switch        = 'extract_beacon',
    vault_door          = 'loot_crate',
    airdrop_crate       = 'loot_crate',
    ally_relic_bag      = 'loot_crate',
}

-- 借用单位时的体型，仅在没有专属模型时使用
EditorIDs.fallback_scale = {
    zombie_tanker  = 1.25,
    zombie_spitter = 1.10,
    zombie_screamer = 0.92,
    zombie_boomer  = 1.35,
    zombie_riot    = 1.12,
    zombie_tyrant  = 1.80,
}

-- 1.2 可替换模型槽：填模型 ID 后会对对应单位执行 replace_model，不影响物编数值
EditorIDs.models = {
    -- 8 位角色
    char_assault = 0, char_engineer = 0, char_marksman = 0, char_medic = 0,
    char_scout = 0, char_demoman = 0, char_vanguard = 0, char_turret_master = 0,
    -- 商城皮肤（拥有对应商品时优先于角色模型）
    skin_gold_tracer = 0, skin_blackhawk_flare = 0,
    -- 10 种感染者
    zombie_walker = 0, zombie_runner = 0, zombie_riot = 0, zombie_boomer = 0, zombie_hunter = 0,
    zombie_screamer = 0, zombie_tyrant = 0, zombie_loot_carrier = 0, zombie_tanker = 0, zombie_spitter = 0,
}

-- 1.3 场景物件（可破坏物物编）：城市墙体与街边物件
EditorIDs.props = {
    wall_solid       = 0, -- 承重墙（单格宽 140，长墙按 X 轴缩放）
    wall_weak        = 0, -- 脆弱墙，C4 可炸开
    door_sealed      = 0, -- 封堵门，C4 可炸开
    prop_hydrant     = 0,
    prop_fuel_drum   = 0,
    prop_car         = 0,
    prop_transformer = 0,
    prop_gas_valve   = 0,
    prop_cryo_tank   = 0,
    prop_container   = 0,
}

-- 1.4 特效挂点：第三方模型没有对应挂点时把 socket 设为 nil，改用朝向偏移
EditorIDs.sockets = {
    default = { socket = nil, forward = 0,  height = 60 },
    muzzle  = { socket = 'weapon', forward = 70, height = 95 },
    body    = { socket = 'origin', forward = 0,  height = 0 },
}

-- 1.5 按地图覆盖任意资源，例如 [2] = { sfx = { threat_harbor = 123 } }
EditorIDs.map_overrides = { [1] = {}, [2] = {}, [3] = {} }

-- 1.6 地形碰撞参数
EditorIDs.terrain = {
    collision_step = 50,          -- Y3 默认地形格 50×50
    -- y3.ground.get_collision 返回的「不可通行」类型码。官方文档没有列出取值，
    -- 进编辑器后用 -collision 指令站在墙边读数，再填到这里；留空则只用城市自带碰撞。
    solid_collision_types = {},
}

-- 2. 投射物物编 ID（用于曳光弹/弹道可视化，0 则退化为粒子表现）
EditorIDs.projectiles = {
    bullet_9mm         = 0, -- 细短黄白曳光
    bullet_45acp       = 0, -- 偏粗近距弹道
    bullet_556         = 0, -- 高速明亮步枪曳光
    bullet_762         = 0, -- 粗亮橙红重弹曳光
    bullet_buckshot    = 0, -- 霰弹多弹丸短曳光
    bullet_sniper      = 0, -- 狙击长尾穿刺弹道
    bullet_50bmg       = 0, -- 反器材重狙超亮光束尾迹
    bullet_suppressed  = 0, -- 消音暗淡微光弹道
    bullet_40mm_gl     = 0, -- 【图2专属】M32A1 40mm 榴弹抛物弹道
    bullet_flame_jet   = 0, -- 【图3专属】M2 火焰喷射器扇形火柱
    bullet_gold_tracer = 0, -- 【平台外观】鎏金曳光弹道
}

-- 3. 粒子特效 ID（编辑器 -> 粒子特效库，可按武器差异逐个配置）
EditorIDs.vfx = {
    -- 枪口火焰（按枪型与是否消音区分）
    muzzle_pistol      = 0,
    muzzle_smg         = 0,
    muzzle_suppressed  = 0, -- 消音枪：极微弱冷烟+火星，几乎无火光
    muzzle_shotgun     = 0, -- 霰弹枪：宽扇形剧烈橙红火光+浓烟
    muzzle_rifle       = 0, -- 步枪：锐利十字/星形枪口焰
    muzzle_lmg         = 0, -- 机枪：持续耀眼火舌
    muzzle_sniper      = 0, -- 重狙：强冲击波+大火焰

    -- 命中与环境特效
    hit_flesh          = 0, -- 命中丧尸血雾
    hit_armor_spark    = 0, -- 命中防爆盾/重甲火花
    hit_heavy_blood    = 0, -- 重弹/霰弹/狙击高爆血雾
    shell_eject        = 0, -- 抛壳特效

    -- 战斗与撤离特效
    explosion_boomer   = 0, -- 自爆胖子爆炸
    explosion_claymore = 0, -- 阔剑扇形爆破
    explosion_frag     = 0, -- M67 破片手雷爆炸
    vfx_flashbang      = 0, -- M84 震撼弹白光爆闪
    vfx_smoke_cloud    = 0, -- M18 浓烟掩体烟雾团
    vfx_fire_pool      = 0, -- 莫洛托夫燃烧瓶持续火海
    vfx_decoy_spark    = 0, -- 【图1专属】诱饵弹火花
    vfx_toxic_fog      = 0, -- 【图3专属】研究所生化绿毒雾
    vfx_flamer_cone    = 0, -- 【图3专属】喷火器/喷火塔扇形烈焰
    scream_wave        = 0, -- 尖叫者声波扩散圈
    flare_red_smoke    = 0, -- 撤离红色信号烟柱
    heli_landing_dust  = 0, -- 直升机降落气浪烟尘
    loot_red_beam      = 0, -- 开出“大红”物资冲天红光
    downed_marker      = 0, -- 队友倒地求救标记
    vfx_heal_aura      = 0, -- 医疗站/军医治疗绿光环
    vfx_emp_pulse      = 0, -- EMP 干扰塔电磁脉冲圈
    vfx_focus_mark     = 0, -- 小队集火/弱点标定红标
    vfx_flare_blue     = 0, -- 【平台外观】幽蓝战术撤离信号烟
    vfx_taunt_shield   = 0, -- 防化重盾手护盾与嘲讽光波

    -- v2 物理与化学
    vfx_water_pool     = 0, -- 积水
    vfx_hydrant_jet    = 0, -- 消防栓水柱
    vfx_oil_pool       = 0, -- 油滩
    vfx_fuel_blast     = 0, -- 燃油轰燃
    vfx_steam          = 0, -- 灭火/蒸发水汽
    vfx_ice_sheet      = 0, -- 冰面
    vfx_cryo_burst     = 0, -- 液氮喷发
    vfx_acid_pool      = 0, -- 强酸池
    vfx_acid_splash    = 0, -- 酸液溅射
    vfx_gas_cloud      = 0, -- 可燃气云
    vfx_gas_blast      = 0, -- 云爆
    vfx_arc            = 0, -- 电弧
    vfx_electrified    = 0, -- 触电附着
    vfx_burning        = 0, -- 着火附着
    vfx_frozen         = 0, -- 冻结/脆化附着
    vfx_armor_shatter  = 0, -- 重甲碎裂
    vfx_wall_slam      = 0, -- 撞墙尘土
    vfx_a10_impact     = 0, -- 机炮落点
    vfx_phosphorus     = 0, -- 白磷燃烧
    vfx_breach         = 0, -- C4 破墙
    vfx_hazard_mark    = 0, -- 微光感知：隐患标记
    vfx_alarm_flash    = 0, -- 警报车双闪
}

-- 4. 3D 音效 ID（编辑器 -> 音频资源库，核心差异化手感来源）
EditorIDs.sfx = {
    -- 枪击音效（每类/重点枪械独立）
    fire_glock19       = 0, -- 清脆轻快 9mm
    fire_mp5k          = 0, -- 高频急促微冲连发
    fire_usps_silenced = 0, -- 低闷“噗噗”消音手枪
    fire_mp5sd_silenced= 0, -- 极轻柔气动消音连发
    fire_asval_silenced= 0, -- 沉稳亚音速穿甲微声
    fire_ump45         = 0, -- 偏低沉 .45 节奏连发
    fire_vector        = 0, -- 极高频拉链式撕裂声
    fire_r870          = 0, -- 厚重轰鸣 + 泵动咔嚓上膛
    fire_m590          = 0, -- 更低沉军用泵动轰鸣
    fire_benelli_m4    = 0, -- 紧凑半自动连喷重响
    fire_aa12          = 0, -- 连续低频重锤轰击
    fire_akm           = 0, -- 标志性粗犷浑厚 7.62 枪声
    fire_m4a1          = 0, -- 干脆利落 5.56 高速连发
    fire_hk416         = 0, -- 紧凑清脆特战步枪
    fire_scar_h        = 0, -- 极富力量感的 7.62 重步枪炸响
    fire_mk14_ebr      = 0, -- 清脆远传半自动重弹声
    fire_awm           = 0, -- 震撼山谷的栓动狙击裂空声
    fire_barrett_m82   = 0, -- 炮鸣级 .50 BMG 轰炸声 + 回响
    fire_m249          = 0, -- 密集金属弹链高速扫射
    fire_m240b         = 0, -- 低沉狂暴重机枪嘶吼
    -- 图2 / 图3 专属新增 6 把重器独立枪声
    fire_bizon         = 0, -- 【图2蓝】PP-19 野牛清脆高速螺旋弹筒连发
    fire_spas12        = 0, -- 【图2紫】SPAS-12 厚重半自动金属轰击
    fire_m32_gl        = 0, -- 【图2金】M32A1 40mm 榴弹“咚！”沉闷发射声 + 爆炸
    fire_p90           = 0, -- 【图3紫】FN P90 极高速尖锐 5.7mm 穿甲连发
    fire_m134_minigun  = 0, -- 【图3金】M134 手提六管火神电锯般蜂鸣扫射
    fire_flamethrower  = 0, -- 【图3金】M2 喷火器高压燃油喷射轰鸣

    -- 机械与战术音效
    reload_pistol      = 0,
    reload_rifle       = 0,
    reload_shotgun     = 0,
    reload_lmg         = 0,
    dry_fire_click     = 0, -- 空仓“咔哒”提示音

    -- 炮台、工事、丧尸与事件音效
    turret_mg_fire     = 0,
    turret_sg_fire     = 0,
    turret_gatling     = 0,
    turret_flamer_fire = 0, -- 【图3专属】喷火炮台烈焰轰鸣
    turret_emp_pulse   = 0, -- EMP 干扰塔脉冲震荡音
    decoy_fire_loop    = 0, -- 【图1专属】诱饵弹模拟枪声
    train_horn         = 0, -- 【图2专属】装甲撤离列车鸣笛进站
    power_switch_on    = 0, -- 【图2专属】配电箱高压合闸轰响
    gas_cough          = 0, -- 【图3专属】滤芯耗尽毒雾咳嗽警报
    vault_alarm        = 0, -- 密室刷卡解锁 15 秒警报铃
    sos_beep           = 0, -- 突发无线电求救信号滴答声
    fort_place         = 0,
    fort_repair        = 0,
    claymore_boom      = 0,
    grenade_frag       = 0, -- M67 手雷破片轰响
    grenade_flash      = 0, -- M84 震撼弹尖锐爆鸣
    grenade_smoke      = 0, -- M18 烟雾弹嗤嗤喷气
    grenade_molotov    = 0, -- 燃烧瓶玻璃碎裂 + 火焰轰燃
    armor_break        = 0, -- 防弹衣插板碎裂警告音
    zombie_scream      = 0,
    zombie_boomer_boom = 0,
    loot_open          = 0,
    loot_red_drop      = 0, -- 摸出大红的震撼音效
    flare_launch       = 0, -- 信号弹升空嘶鸣
    heli_approach      = 0, -- 直升机旋翼轰鸣
    night_siren        = 0, -- 入夜防空警报

    -- v1.4 新增：战斗反馈、撤离机关与成长提示音（18 条）
    hit_crit           = 0, -- 暴击/爆头清脆确认音
    hit_armor_ricochet = 0, -- 命中防爆重甲金属跳弹音
    kill_special       = 0, -- 击杀特感/Boss 确认音效
    reload_done        = 0, -- 换弹完毕拉栓上膛音
    low_ammo_click     = 0, -- 弹匣仅剩 3 发预警提示音
    skill_cast         = 0, -- 角色主动战术技能 [C] 触发音
    heartbeat_low_hp   = 0, -- 濒死低血量心跳预警
    ally_downed        = 0, -- 队友倒地求救警报
    revive_done        = 0, -- 急救拉起成功提示音
    vote_tick          = 0, -- 加守投票倒计时滴答音
    gate_slam          = 0, -- 1号隧道防爆闸门重砸落地
    med_station        = 0, -- 2号医院急救站启动音
    tank_explosion     = 0, -- 3号高架桥油罐连环大爆炸
    mounted_mg         = 0, -- 4号停机坪重机枪扫射
    perk_offer         = 0, -- 战术三选一弹窗展开音
    perk_pick          = 0, -- 强化卡确认装配音
    ui_purchase        = 0, -- 商城/营地/基地建造确认音
    armor_repair       = 0, -- 更换防弹陶瓷插板音

    -- v2 物理与战术音效
    hydrant_burst      = 0, -- 消防栓爆裂喷水
    water_loop         = 0, -- 水流
    oil_spill          = 0, -- 燃油铺洒
    oil_ignite         = 0, -- 油面轰燃
    fuel_blast         = 0, -- 油桶爆炸
    gas_leak           = 0, -- 燃气嘶鸣
    gas_blast          = 0, -- 云爆
    electric_arc       = 0, -- 电弧爆裂
    electric_hum       = 0, -- 积水与钢墙过电嗡鸣
    cryo_burst         = 0, -- 液氮泄放
    ice_form           = 0, -- 结冰
    armor_shatter      = 0, -- 重甲脆裂
    wall_slam          = 0, -- 撞墙闷响
    steam_hiss         = 0, -- 灭火蒸汽
    car_alarm_loop     = 0, -- 警报车（循环，受控启停）
    c4_plant           = 0,
    c4_boom            = 0,
    a10_dive           = 0, -- A-10 俯冲
    a10_gun            = 0, -- 机炮齐射
    phosphorus_drop    = 0,
    acid_splash        = 0,
    acid_sizzle        = 0,
    spitter_spit       = 0,
    zombie_growl       = 0, -- 受惊低吼（连锁惊群）

    -- v2 动态威胁配乐：平时静音，只在来怪时淡入。每座城市一条
    threat_coastal     = 0,
    threat_harbor      = 0,
    threat_winter      = 0,
}

-- 5. 场景坐标不再手填：出生点、撤离点、事件点全部由城市种子生成（configs/city_blocks.lua）。

-- 6. UI 控件路径映射（在 Y3 UI 编辑器里拼好界面后填写，未绑定时自动走文本提示）
EditorIDs.ui = {
    lobby_root         = 'deadzone_lobby',
    root_hud           = 'deadzone_hud',
    txt_time_phase     = 'deadzone_hud.top_bar.txt_time',
    txt_extract_info   = 'deadzone_hud.top_bar.txt_extract',
    txt_heat_info      = 'deadzone_hud.top_bar.txt_heat',
    txt_map_mechanic   = 'deadzone_hud.top_bar.txt_map_mechanic',
    txt_weapon_info    = 'deadzone_hud.bottom_right.txt_weapon',
    txt_ammo_info      = 'deadzone_hud.bottom_right.txt_ammo',
    txt_throwable_info = 'deadzone_hud.bottom_right.txt_throwable',
    txt_skill_info     = 'deadzone_hud.bottom_right.txt_skill',
    txt_armor_info     = 'deadzone_hud.bottom_left.txt_armor',
    txt_bag_value      = 'deadzone_hud.bottom_left.txt_value',
    txt_title_badge    = 'deadzone_hud.bottom_left.txt_title',
    txt_seed           = 'deadzone_hud.top_bar.txt_seed',
    txt_hazard         = 'deadzone_hud.bottom_left.txt_hazard',
}

-- 7. 平台玩家 ID 与敌方 AI 玩家 ID
EditorIDs.players = {
    min_human_id = 1,
    max_human_id = 4,
    zombie_ai_id = 31, -- 中立敌对/刷怪用 AI 玩家槽位（按 Y3 阵营设置调整）
}

-- 8. 云存档槽位编号（需在 Y3 编辑器“存档设置”中开启对应表槽位，允许覆盖）
EditorIDs.save_slots = {
    profile_table = 1,
}

return EditorIDs
