--[[
    多地图战区体系与渐进解锁/差异化删减配置（Maps Roster）
    ================================================================
    设计核心：
    - 每张地图有明确的【解锁条件】、【新解锁的枪械/工事/投掷物/护甲】、
      以及【主动删减或改造的规则】，让玩家从图 1 -> 图 2 -> 图 3 有极强新鲜感！
]]

local MapsRoster = {}

MapsRoster.LIST = {
    -- ========================================================================
    -- 地图 01：郊区隔离带（初始解锁｜教学成长与经典搜打撤）
    -- ========================================================================
    [1] = {
        id                  = 1,
        code                = 'suburb_quarantine',
        name                = '图01 · 郊区隔离带',
        subtitle            = '标准绿/黄/红三层推进，适合熟悉枪械、工事布防与撤离节奏',
        duration_hint       = '15~28 分钟',
        unlock_rule         = { prev_map_id = nil, min_extracts = 0, min_cash = 0 },

        -- 本图允许出现的最高品质与专属池（不含巴雷特/重加特林/5级防爆甲，留作后续大惊喜）
        allowed_rarities    = { common = true, uncommon = true, rare = true, epic = true, legendary = false },
        -- 红区极低保底可出 SCAR-H 体验金枪，其余金枪留到图 2/图 3
        bonus_weapons       = { 'scar_h' },
        banned_weapons      = { 'as_val', 'm240b', 'barrett_m82' },
        banned_forts        = { 'turret_gatling' },
        banned_armors       = { 'crye_cpc_iv', 'eod_juggernaut_v' },
        banned_throwables   = { 'molotov' }, -- 燃烧瓶留到图 2 港口解锁

        -- 本图可用撤离点（全部 1~4 号，含新手友好的 1 号绿区隧道窄口）
        extraction_ids      = { 1, 2, 3, 4 },
        zones_enabled       = { 'green', 'yellow', 'red' },
        default_contracts   = { 'silent_sweep', 'clear_precinct', 'hospital_samples' },

        -- 特殊环境/规则开关
        rules = {
            start_in_darkness   = false, -- 正常白天起步
            require_power_key   = false, -- 无需先通电即可呼救
            disable_early_solo  = false, -- 允许单人/提前稳健撤离
            extract_vehicle     = 'helicopter',
            power_switches_req  = 0,     -- 无需合闸供电
            toxic_fog_enabled   = false, -- 无毒雾
            zombie_hp_mult      = 1.00,
            loot_value_mult     = 1.00,
            red_loot_mult       = 1.00,
            deadline_sec        = 28 * 60,
            night_start_sec     = 18 * 60,
        },
        exclusive_gadgets = { 'decoy_grenade' },
        unlocks_summary = '图1特色：经典昼夜街区 + 便携发声诱饵弹 + 4大地形自选撤离点（白~紫枪、1~3级甲）',
        removed_summary = '未开放：图2/3专属重器（M32榴弹/M134火神/喷火器/巴雷特）、加特林与喷火炮台、供电与毒雾机制',
    },

    -- ========================================================================
    -- 地图 02：重工业港口与地下地铁（图 1 撤离 2 次解锁｜暗黑巷战与重火解锁）
    -- ========================================================================
    [2] = {
        id                  = 2,
        code                = 'harbor_metro',
        name                = '图02 · 重工业港口与地下地铁',
        subtitle            = '删去安全绿区与简单撤离点，落地即黄昏高压巷战！解锁重火与燃烧瓶',
        duration_hint       = '25~40 分钟',
        unlock_rule         = { prev_map_id = 1, min_extracts = 2, min_cash = 0 },

        -- 新解锁：SCAR-H / AS VAL / M240B 金枪、4级特战甲、重型加特林炮台、莫洛托夫燃烧瓶！
        allowed_rarities    = { common = false, uncommon = true, rare = true, epic = true, legendary = true },
        bonus_weapons       = {},
        banned_weapons      = { 'glock19', 'mp5k', 'remington870', 'barrett_m82' }, -- 删去白装废枪，巴雷特留图 3
        banned_forts        = { 'wire_barricade' }, -- 删去低阶铁丝网，出货更偏高阶工事
        banned_armors       = { 'police_vest', 'eod_juggernaut_v' },
        banned_throwables   = {}, -- 全 4 种投掷物解禁（新解锁莫洛托夫燃烧瓶！）

        -- 删掉 1 号绿区简单撤离点，仅开放 2/3/4 号中高危撤离点
        extraction_ids      = { 2, 3, 4 },
        zones_enabled       = { 'yellow', 'red' }, -- 无安全绿区！落地直接黄区
        default_contracts   = { 'clear_precinct', 'demolition_order', 'fort_defense' },

        rules = {
            start_in_darkness   = true,  -- 开局直接黄昏偏暗（放大探照灯与热成像仪价值！）
            require_power_key   = false,
            disable_early_solo  = false,
            extract_vehicle     = 'armored_train', -- 【图2专属撤离玩法】地下重装甲列车进站！
            power_switches_req  = 2,               -- 【图2专属机制】必须拉通 2 个配电箱给地铁轨道供电！
            toxic_fog_enabled   = false,
            zombie_hp_mult      = 1.28,
            loot_value_mult     = 1.30,  -- 全图物资价值 +30%
            red_loot_mult       = 1.40,  -- 大红爆率提升 40%
            deadline_sec        = 40 * 60,
            night_start_sec     = 22 * 60,
        },
        exclusive_gadgets = { 'thermal_goggles' },
        unlocks_summary = '图2专属玩法与装备：拉通2座配电箱呼叫【装甲撤离列车】！新解锁 PP-19野牛/SPAS-12/M32榴弹枪、汽油桶陷阱、发电机、热成像护目镜、加特林炮台与燃烧瓶',
        removed_summary = '删减项：移除绿区、移除1号简单隧道与常规直升机、移除白装武器与低级铁丝网',
    },

    -- ========================================================================
    -- 地图 03：零号军事研究所（图 2 撤离 3 次或资产 $80,000 解锁｜终局炼狱）
    -- ========================================================================
    [3] = {
        id                  = 3,
        code                = 'sector0_lab',
        name                = '图03 · 零号军事研究所',
        subtitle            = '全图高危红区，必须先夺取门禁/通电才能呼叫唯一停机坪！终局全装备解禁',
        duration_hint       = '30~40 分钟',
        unlock_rule         = { prev_map_id = 2, min_extracts = 3, min_cash = 80000 },

        -- 全顶级装备解禁（巴雷特 M82A1 + 5级 EOD 防爆重甲 + 全高阶炮台）
        allowed_rarities    = { common = false, uncommon = false, rare = true, epic = true, legendary = true },
        bonus_weapons       = {},
        banned_weapons      = { 'glock19', 'mp5k', 'remington870', 'usps_tactical', 'ump45', 'mossberg590', 'akm' },
        banned_forts        = { 'wire_barricade' },
        banned_armors       = { 'police_vest', 'kevlar_ii' },
        banned_throwables   = {},

        -- 删掉 1/2 号撤离点，保留 3 号高架桥与 4 号停机坪，且必须先通电解锁撤离权！
        extraction_ids      = { 3, 4 },
        zones_enabled       = { 'red' },
        default_contracts   = { 'demolition_order', 'hunt_tyrant' },

        rules = {
            start_in_darkness   = true,
            require_power_key   = true,  -- 特色机制：需斩首暴君/主控台通电才能呼救！
            disable_early_solo  = true,  -- 删掉单人偷跑：全队同生死一起守停机坪登机
            extract_vehicle     = 'helicopter',
            power_switches_req  = 0,
            toxic_fog_enabled   = true,  -- 【图3专属机制】研究所生化毒雾！需管理防毒面具滤芯倒计时
            starter_filter_sec  = 240,   -- 开局自带 240 秒（4 分钟）毒区呼吸滤芯，需搜箱续命
            toxic_dps           = 8,     -- 滤芯耗尽后每秒掉 8 血，逼迫团队互换滤芯或果断撤离！
            toxic_core_center   = { x = 3200, y = 3300 }, -- 核心冷库高毒区：滤芯消耗 1.5x
            toxic_core_radius   = 1500,
            zombie_hp_mult      = 1.60,
            loot_value_mult     = 1.65,
            red_loot_mult       = 1.85,  -- 大红爆率接近翻倍！
            deadline_sec        = 40 * 60,
            night_start_sec     = 18 * 60,
        },
        exclusive_gadgets = { 'gas_filter', 'bio_stim' },
        unlocks_summary = '图3终局玩法与装备：【生化毒雾+防毒滤芯生存】+【双暴君屋顶总决战】！独享 FN P90 / M134手提火神 / M2军用喷火器 / 巴雷特、喷火炮台、5级防爆甲与生化强心剂',
        removed_summary = '删减项：移除白/绿装与低危撤离点、禁止未通电呼救与单人早撤',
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
