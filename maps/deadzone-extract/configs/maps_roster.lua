--[[
    三座城市的固定定级、世界敏感度与内容增删（Maps Roster）
    ================================================================
    - 一图一定级：难度由城市本身决定，玩家不再选择 N1~N5。
    - 世界敏感度 sensitivity 决定这座城市「怎么反应」，难度主要靠它拉开，
      而不是单纯堆血量。
    - 每张图只引入 2~3 组新机制，同时删掉旧的低阶内容，字段见 banned_* 与 monster_pool。
    - 城市长相由种子决定（configs/city_blocks.lua），这里只写规则。

    sensitivity 字段：
      hearing       听觉半径倍率              scream_radius  受惊嘶吼唤醒同伴的半径（0 关闭）
      heat_gain     街区警戒上涨倍率          blood_radius   残血/倒地者血腥味传播半径（0 关闭）
      light_radius  夜间强光引怪半径（0 关闭） env_self       环境与己方爆炸对小队的伤害系数
      env_fort      环境对己方工事的伤害系数   loose_ammo     散装弹药产出系数
      coordination  特感协同程度 0~1          alert_delay    警报响应延迟（秒，越小越快）
]]

local MapsRoster = {}

MapsRoster.LIST = {
    -- ========================================================================
    -- 地图 01：滨海都会（初始解锁｜标准挑战）
    -- 环境焦点：燃油遇火链爆 / 消防栓积水导电与灭火 / 警报轿车引怪
    -- ========================================================================
    [1] = {
        id                  = 1,
        code                = 'coastal_metropolis',
        name                = '图01 · 滨海都会',
        subtitle            = '白天的滨海大城，适合摸清枪械、布防与环境连锁',
        duration_hint       = '15~28 分钟',
        unlock_rule         = { prev_map_id = nil, min_extracts = 0, min_cash = 0 },

        difficulty = {
            code = 'C1', name = '标准挑战',
            zombie_hp_mult = 1.00, zombie_dmg_mult = 1.00, horde_mult = 1.06,
            loot_mult = 1.00, red_mult = 1.00, exp_mult = 1.25,
            mutator_count = 0, mutator_pool = {},
            prep_bonus_sec = 0, special_cd_mult = 1.00, heat_decay_mult = 1.00,
            first_clear_cash = 6000,
        },
        sensitivity = {
            hearing = 1.00, scream_radius = 0, heat_gain = 1.00, blood_radius = 0, light_radius = 0,
            env_self = 0.30, env_fort = 0.50, loose_ammo = 1.00, coordination = 0, alert_delay = 4.0,
        },
        monster_pool = { 'walker', 'runner', 'riot', 'boomer', 'hunter', 'tyrant', 'loot_carrier' },
        substitutes  = { screamer = 'runner', tanker = 'boomer', spitter = 'riot' },
        wave_extra   = {},

        skeletons    = { 'lilong', 'harbor', 'arcade' },  -- 街道骨架，见 configs/city_skeletons.lua
        -- 片区 → 风险层（决定刷怪上限与掉落表）
        risk         = { residential = 'green', downtown = 'green', civic = 'yellow', industrial = 'yellow', lab = 'red' },
        zones_enabled = { 'green', 'yellow', 'red' },
        props        = { count = 48, pool = { { 'fuel_drum', 32 }, { 'hydrant', 24 }, { 'alarm_car', 20 }, { 'wrecked_car', 16 }, { 'transformer', 12 } } },
        music_profile = 'coastal',

        allowed_rarities    = { common = true, uncommon = true, rare = true, epic = true, legendary = false },
        bonus_weapons       = { 'scar_h' },
        banned_weapons      = { 'as_val', 'm240b', 'barrett_m82' },
        banned_forts        = { 'turret_gatling' },
        banned_armors       = { 'crye_cpc_iv', 'eod_juggernaut_v' },
        banned_throwables   = { 'cryo_grenade' },

        extraction_ids      = { 1, 2, 3, 4 },
        default_contracts   = { 'silent_sweep', 'clear_precinct', 'hospital_samples' },

        rules = {
            start_in_darkness   = false,
            require_power_key   = false,
            disable_early_solo  = false,
            extract_vehicle     = 'helicopter',
            power_switches_req  = 0,
            toxic_fog_enabled   = false,
            loot_value_mult     = 1.00,
            deadline_sec        = 28 * 60,
            night_start_sec     = 18 * 60,
        },
        exclusive_gadgets = { 'decoy_grenade' },
        unlocks_summary = '燃油链爆、消防栓导电与灭火、警报轿车；4 个撤离点；白~紫枪',
        removed_summary = '尖叫者、酸液尸、可燃气与低温脆化都留到后面的城市',
    },

    -- ========================================================================
    -- 地图 02：暗夜港湾（图 1 撤离 2 次解锁｜高压老兵）
    -- 环境焦点：定向气浪撞墙 / 潮湿码头 × 发电机与钢墙整排带电
    -- ========================================================================
    [2] = {
        id                  = 2,
        code                = 'night_harbor',
        name                = '图02 · 暗夜港湾',
        subtitle            = '全程暗夜的港口城市，声音、灯光和血腥味都会招来麻烦',
        duration_hint       = '25~40 分钟',
        unlock_rule         = { prev_map_id = 1, min_extracts = 2, min_cash = 0 },

        difficulty = {
            code = 'C2', name = '高压老兵',
            zombie_hp_mult = 1.15, zombie_dmg_mult = 1.15, horde_mult = 1.35,  -- 港口的压力放在守点波次，路上反而松一些
            loot_mult = 1.25, red_mult = 1.40, exp_mult = 1.80,
            mutator_count = 1, mutator_pool = { 'heavy_patrol', 'arms_smuggling', 'shadow_hunters', 'tyrant_vanguard' },
            prep_bonus_sec = 0, special_cd_mult = 0.90, heat_decay_mult = 0.88,
            first_clear_cash = 16000,
        },
        sensitivity = {
            hearing = 1.22, scream_radius = 0, heat_gain = 1.25, blood_radius = 700, light_radius = 1700,
            env_self = 0.65, env_fort = 0.75, loose_ammo = 1.00, coordination = 0.6, alert_delay = 2.5,
        },
        monster_pool = { 'walker', 'runner', 'riot', 'boomer', 'hunter', 'tyrant', 'loot_carrier', 'screamer', 'tanker' },
        substitutes  = { spitter = 'tanker' },
        wave_extra   = { tanker = { 0, 1, 2 } },

        skeletons    = { 'harbor', 'hillside', 'arcade', 'terrace' },  -- 街道骨架，见 configs/city_skeletons.lua
        risk         = { residential = 'yellow', downtown = 'yellow', civic = 'yellow', industrial = 'red', lab = 'red' },
        zones_enabled = { 'yellow', 'red' },
        props        = { count = 50, pool = { { 'container', 32 }, { 'fuel_drum', 24 }, { 'transformer', 24 }, { 'alarm_car', 14 }, { 'wrecked_car', 8 } } },
        standing_water = { district = 'industrial', count = 14, radius = 330 },
        music_profile = 'harbor',

        allowed_rarities    = { common = false, uncommon = true, rare = true, epic = true, legendary = true },
        bonus_weapons       = {},
        banned_weapons      = { 'glock19', 'mp5k', 'remington870', 'barrett_m82' },
        banned_forts        = { 'wire_barricade' },
        banned_armors       = { 'police_vest', 'eod_juggernaut_v' },
        banned_throwables   = { 'cryo_grenade' },

        extraction_ids      = { 2, 3, 4 },
        default_contracts   = { 'clear_precinct', 'demolition_order', 'fort_defense' },

        rules = {
            start_in_darkness   = true,
            require_power_key   = false,
            disable_early_solo  = false,
            extract_vehicle     = 'armored_train',
            power_switches_req  = 2,
            toxic_fog_enabled   = false,
            loot_value_mult     = 1.30,
            deadline_sec        = 40 * 60,
            night_start_sec     = 24 * 60, -- 全程是黑夜，这里是尸群开始狂暴的时刻
        },
        exclusive_gadgets = { 'thermal_goggles', 'laser_beacon' },
        unlocks_summary = '尖叫者与背罐工程尸登场；集装箱撞墙、码头积水带电；装甲列车撤离',
        removed_summary = '白色民用枪、铁丝网、街头消防栓、诱饵弹、1 号简单撤离点',
    },

    -- ========================================================================
    -- 地图 03：凛冬零号（图 2 撤离 3 次或资产 $80,000 解锁｜终局噩梦）
    -- 环境焦点：液氮脆化 × 重击碎甲 / 可燃气云爆 / 高压水冲酸保墙
    -- ========================================================================
    [3] = {
        id                  = 3,
        code                = 'winter_zero',
        name                = '图03 · 凛冬零号',
        subtitle            = '极寒科研城，一声枪响就可能惊动整条街',
        duration_hint       = '30~40 分钟',
        unlock_rule         = { prev_map_id = 2, min_extracts = 3, min_cash = 80000 },

        difficulty = {
            code = 'C3', name = '终局噩梦',
            zombie_hp_mult = 1.15, zombie_dmg_mult = 1.15, horde_mult = 0.58,  -- 数量少，但听得更远、会互相唤醒、特感更密
            loot_mult = 1.55, red_mult = 2.00, exp_mult = 2.60,
            mutator_count = 1, mutator_pool = { 'blood_moon', 'heavy_patrol', 'toxic_boomers', 'tyrant_vanguard' },
            prep_bonus_sec = -5, special_cd_mult = 0.78, heat_decay_mult = 0.75,
            clear_title = '【凛冬征服者】', first_clear_cash = 40000,
        },
        sensitivity = {
            hearing = 1.42, scream_radius = 850, heat_gain = 1.45, blood_radius = 1300, light_radius = 2100,
            env_self = 1.00, env_fort = 1.00, loose_ammo = 0.80, coordination = 1.0, alert_delay = 1.0,
        },
        monster_pool = { 'walker', 'runner', 'riot', 'boomer', 'hunter', 'tyrant', 'loot_carrier', 'screamer', 'tanker', 'spitter' },
        substitutes  = {},
        wave_extra   = { spitter = { 1, 2, 3 }, tanker = { 0, 1, 1 } },

        skeletons    = { 'baroque', 'avenue', 'hutong' },  -- 街道骨架，见 configs/city_skeletons.lua
        risk         = { residential = 'yellow', downtown = 'red', civic = 'red', industrial = 'red', lab = 'red' },
        zones_enabled = { 'yellow', 'red' },
        props        = { count = 52, pool = { { 'cryo_tank', 30 }, { 'gas_valve', 28 }, { 'hydrant', 22 }, { 'container', 12 }, { 'alarm_car', 10 } } },
        music_profile = 'winter',

        allowed_rarities    = { common = false, uncommon = false, rare = true, epic = true, legendary = true },
        bonus_weapons       = {},
        banned_weapons      = { 'glock19', 'mp5k', 'remington870', 'usps_tactical', 'ump45', 'mossberg590', 'akm' },
        banned_forts        = { 'wire_barricade' },
        banned_armors       = { 'police_vest', 'kevlar_ii' },
        banned_throwables   = {},

        extraction_ids      = { 4 },
        default_contracts   = { 'demolition_order', 'hunt_tyrant' },

        rules = {
            start_in_darkness   = true,
            require_power_key   = true,
            disable_early_solo  = true,
            extract_vehicle     = 'helicopter',
            power_switches_req  = 0,
            toxic_fog_enabled   = true,
            fog_district        = 'lab', -- 只在核心研究所片区内消耗滤芯
            starter_filter_sec  = 240,
            toxic_dps           = 8,
            loot_value_mult     = 1.65,
            deadline_sec        = 40 * 60,
            night_start_sec     = 18 * 60,
        },
        exclusive_gadgets = { 'gas_filter', 'gas_filter', 'bio_stim', 'laser_beacon' },
        unlocks_summary = '防化酸液尸登场；液氮碎甲、可燃气云爆、水冲强酸；双暴君总攻',
        removed_summary = '白绿枪、1~2 级甲、铁丝网、中低危撤离点、单人提前撤离',
    },
}

---获取地图配置（默认地图 1）
---@param map_id integer
---@return table
function MapsRoster.get(map_id)
    return MapsRoster.LIST[map_id] or MapsRoster.LIST[1]
end

---检查玩家局外存档是否已解锁指定地图
---@param profile table?
---@param map_id integer
---@return boolean unlocked, string reason
function MapsRoster.is_unlocked(profile, map_id)
    local mcfg = MapsRoster.LIST[map_id]
    if not mcfg then
        return false, '未知战区地图'
    end
    local rule = mcfg.unlock_rule
    if not rule or (rule.min_extracts == 0 and rule.min_cash == 0) then
        return true, '已解锁'
    end
    profile = profile or {}
    local map_wins = (profile.map_extracts and rule.prev_map_id and profile.map_extracts[tostring(rule.prev_map_id)]) or 0
    local cash = profile.cash or 0

    if rule.min_cash and rule.min_cash > 0 and cash >= rule.min_cash then
        return true, '已通过资产门槛解锁'
    end
    if map_wins >= (rule.min_extracts or 0) then
        return true, '已通过前置地图撤离次数解锁'
    end
    return false, string.format('需在地图 %d 成功撤离 %d 次（当前 %d 次）%s',
        rule.prev_map_id or 1,
        rule.min_extracts or 0,
        map_wins,
        (rule.min_cash and rule.min_cash > 0) and string.format('，或营地资产达 $%d', rule.min_cash) or ''
    )
end

---把刷怪表里本图没有的怪换成替代者，保证每张图的怪物池干净
---@param map_cfg table
---@param zombie_type string
---@return string? 本图不该出现且没有替代者时返回 nil
function MapsRoster.resolve_monster(map_cfg, zombie_type)
    for _ = 1, 4 do
        for _, id in ipairs(map_cfg.monster_pool) do
            if id == zombie_type then
                return zombie_type
            end
        end
        zombie_type = map_cfg.substitutes[zombie_type]
        if not zombie_type then
            return nil
        end
    end
    return nil
end

---判断某武器/工事/护甲/投掷物在当前地图是否允许产出
local function in_list(list, val)
    if not list then return false end
    for _, v in ipairs(list) do
        if v == val then return true end
    end
    return false
end

function MapsRoster.is_weapon_allowed(map_cfg, weapon_cfg)
    if not map_cfg or not weapon_cfg then return true end
    -- 专属地图武器只允许在对应战区掉落（例如 M32 榴弹只在图2，M134/喷火器只在图3）
    if weapon_cfg.exclusive_map and weapon_cfg.exclusive_map ~= map_cfg.id then
        return false
    end
    if in_list(map_cfg.banned_weapons, weapon_cfg.id) then return false end
    if in_list(map_cfg.bonus_weapons, weapon_cfg.id) then return true end
    return map_cfg.allowed_rarities[weapon_cfg.rarity] == true
end

function MapsRoster.is_fort_allowed(map_cfg, fort_id, fort_cfg)
    if not map_cfg then return true end
    if fort_cfg and fort_cfg.exclusive_map and fort_cfg.exclusive_map ~= map_cfg.id then
        return false
    end
    return not in_list(map_cfg.banned_forts, fort_id)
end

function MapsRoster.is_armor_allowed(map_cfg, armor_id)
    if not map_cfg then return true end
    return not in_list(map_cfg.banned_armors, armor_id)
end

function MapsRoster.is_throwable_allowed(map_cfg, throw_id)
    if not map_cfg then return true end
    return not in_list(map_cfg.banned_throwables, throw_id)
end

function MapsRoster.is_extraction_enabled(map_cfg, extract_id)
    if not map_cfg then return true end
    return in_list(map_cfg.extraction_ids, extract_id)
end

return MapsRoster
