--[[
    KK 对战平台 / Y3 官方商城收费商品配置表（Platform Store SKUs）
    ================================================================
    接入说明：
    1. 在 KK 地图作者后台创建对应商品后，将平台分配的数字 StoreKey
       填入下表每个商品的 store_key 字段即可正式开启收费。
    2. store_key = 0 表示“本地开发尚未上架”，不会报错；开发阶段可用
       聊天指令 -mock_pay <sku_id> 免费模拟充值测试所有付费权益。
    3. 商业化铁律：绝不做逼氪死局——角色、背包、枪械均支持【局外金币肝解锁】
       与【平台商城直购】双轨制；核心付费点聚焦保底安全箱、大仓库囤炮台、
       团灭装备保险、月卡便利与联机酷炫外观。
]]

local ROOT = (...):match('^(.*)configs%.') or ''
local ComfortModules = require(ROOT .. 'configs.comfort_modules')

local PlatformStoreCfg = {}

PlatformStoreCfg.SKUS = {
    field_pack={id='field_pack',name='战地大背包',kind='permanent',store_key=0,accessory_slots=1,bag_slots=4,
        desc='肉鸽撤离模式出发时获得额外 1 个饰品槽和 4 格背包。'},
    -- 1. 破冰首充包（永久型：最高转化率）
    starter_pack = {
        id             = 'starter_pack',
        name           = '新兵特勤首充礼包',
        kind           = 'permanent', -- 'permanent' | 'time_limited' | 'consumable'
        price_rmb      = 6,
        store_key      = 0,           -- 上架 KK 后台后填真实 StoreKey
        safe_slots_add = 1,
        grant_backpack = 'assault_pack',
        grant_gun_bp   = 'm4a1',
        grant_cash     = 10000,
        desc           = '永久安全箱 +1 格 + 绿·13格突击背包 + 蓝·M4A1蓝图 + $10,000 启动金币（限领 1 次）。',
    },

    -- 2. 30天军需特权月卡（限时型：核心长线复购）
    monthly_pass = {
        id                 = 'monthly_pass',
        name               = '30天军需特权月卡',
        kind               = 'time_limited',
        price_rmb          = 30,
        store_key          = 0,
        loot_cash_mult     = 1.20,    -- 撤离变现金币 +20%
        exp_mult           = 1.30,    -- 地图经验 +30%
        stash_slots_add    = 30,      -- 营地仓库额外 +30 格
        daily_free_insure  = true,    -- 每日首局团灭免费全装保险（墙/炮台/好枪全部寄回仓库！）
        desc               = '30天内：撤离收益+20%、经验+30%、仓库+30格、每日首次团灭装备全保寄回仓库！',
    },

    -- 3. 高级赛季战令（限时型）
    season_battlepass = {
        id              = 'season_battlepass',
        name            = '死城突围·高级赛季战令',
        kind            = 'time_limited',
        price_rmb       = 38,
        store_key       = 0,
        exp_mult        = 1.20,
        bonus_cash_rate = 1.10,
        desc            = '解锁赛季战令高级线奖励，地图经验额外 +20%，撤离赏金 +10%。',
    },

    -- 4. 搜打撤头号刚需：黑边安全箱终极扩容（永久型）
    safe_box_plus2 = {
        id             = 'safe_box_plus2',
        name           = '黑边安全箱终极扩容 (+2格)',
        kind           = 'permanent',
        price_rmb      = 28,
        store_key      = 0,
        safe_slots_add = 2,
        desc           = '安全箱永久额外 +2 格（最高可叠至 9 格），摸出多件大红稳如泰山！',
    },

    -- 5. 囤货狂魔刚需：营地战略仓库扩容（永久型）
    stash_plus60 = {
        id              = 'stash_plus60',
        name            = '营地战略仓库扩容 (+60格)',
        kind            = 'permanent',
        price_rmb       = 28,
        store_key       = 0,
        stash_slots_add = 60,
        desc            = '营地实物仓库永久 +60 格（60→120格），疯狂囤积防爆墙、加特林与神枪！',
    },

    -- 6. 便利性特权：战地智能军需助手（永久型）
    auto_utility = {
        id                = 'auto_utility',
        name              = '战地智能军需助手',
        kind              = 'permanent',
        price_rmb         = 18,
        store_key         = 0,
        starter_ammo_mult = 2.0,      -- 开局自带双倍全口径备弹
        repair_bonus      = 0.30,     -- 修墙/修甲效率 +30%
        desc              = '开局自动携带双倍备弹，修墙与修甲效率永久 +30%，省心爽玩。',
    },

    -- 7~8. 角色双轨直购（也可花营地金币免费肝解锁）
    char_scout = {
        id          = 'char_scout',
        name        = '角色直购：暗影斥候·幽灵',
        kind        = 'permanent',
        price_rmb   = 18,
        store_key   = 0,
        unlock_char = 'scout',
        desc        = '立即永久解锁暗影斥候（潜行高速/消音+20%/开箱提速30%/烟幕脱战；也可 $14,000 金币免费解锁）。',
    },
    char_vanguard = {
        id          = 'char_vanguard',
        name        = '角色直购：防化重盾手·堡垒',
        kind        = 'permanent',
        price_rmb   = 24,
        store_key   = 0,
        unlock_char = 'vanguard',
        desc        = '立即永久解锁防化重盾手（护甲耐损-30%/免疫扑倒/嘲讽护盾；也可 $26,000 金币免费解锁）。',
    },
    char_demoman = {
        id          = 'char_demoman',
        name        = '角色直购：重装爆破手·铁锤',
        kind        = 'permanent',
        price_rmb   = 18,
        store_key   = 0,
        unlock_char = 'demoman',
        desc        = '立即永久解锁重装爆破手（也可在首页攒 $22,000 金币免费解锁）。',
    },
    char_turret_master = {
        id          = 'char_turret_master',
        name        = '角色直购：机械炮台大师·博士',
        kind        = 'permanent',
        price_rmb   = 28,
        store_key   = 0,
        unlock_char = 'turret_master',
        desc        = '立即永久解锁机械炮台大师（炮台+25%火力双倍弹链+4工事格；也可 $35,000 金币免费解锁）。',
    },

    -- 9. 单局消耗型：装备防爆全额保险卡（攻克图3总攻局最受欢迎消耗品！）
    insurance_ticket = {
        id        = 'insurance_ticket',
        name      = '单局全装防掉保险卡 (1次)',
        kind      = 'consumable',
        price_rmb = 6,
        store_key = 0,
        desc      = '攻坚高难红区时若不幸团灭，自动消耗 1 张，把背包里的枪、墙与炮台 100% 寄回营地仓库！',
    },

    -- 10. 联机纯外观：鎏金曳光弹道 + 专属进房称号
    skin_gold_tracer = {
        id             = 'skin_gold_tracer',
        name           = '鎏金曳光弹道 & 传说指挥官称号',
        kind           = 'permanent',
        price_rmb      = 18,
        store_key      = 0,
        title_tag      = '【鎏金指挥官】',
        projectile_key = 'bullet_gold_tracer',
        desc           = '纯外观荣誉标识：枪械切换鎏金曳光弹道，并在房间播报与 HUD 显示【鎏金指挥官】专属称号。',
    },

    -- 11. 社交利他型特权：小队战术支援官（开黑房高转化，全队受益）
    squad_logistics = {
        id                   = 'squad_logistics',
        name                 = '小队战术支援官（全队光环）',
        kind                 = 'permanent',
        price_rmb            = 18,
        store_key            = 0,
        squad_search_mult    = 0.90, -- 全队搜索箱子耗时 -10%
        grant_squad_ammo_box = true, -- 开局发 1 个战术弹药箱供全队共用
        desc                 = '进房即生效全队光环：全员搜箱提速 10%，且开局额外赠送 1 个战术补给弹药箱！',
    },

    -- 12. 联机纯外观：幽蓝战术信号弹 & 暗夜黑鹰涂装
    skin_blackhawk_flare = {
        id        = 'skin_blackhawk_flare',
        name      = '幽蓝战术信号弹 & 暗夜黑鹰涂装',
        kind      = 'permanent',
        price_rmb = 12,
        store_key = 0,
        flare_vfx = 'vfx_flare_blue',
        title_tag = '【暗夜黑鹰】',
        desc      = '纯外观：撤离呼救时升起幽蓝色高辨识信号烟柱，附带【暗夜黑鹰】专属荣誉称号。',
    },
}

-- 赛季战令 Lv.1 ~ Lv.10 里程碑奖励轨（免费线人人可领，高级战令解锁双倍厚礼）
PlatformStoreCfg.BATTLEPASS_TIERS = {
    { tier = 1,  exp_req = 200,  free_cash = 1000, premium_cash = 2500,  premium_fort = 'wall_riot' },
    { tier = 2,  exp_req = 500,  free_cash = 1500, premium_cash = 3000,  premium_fort = 'ammo_box' },
    { tier = 3,  exp_req = 900,  free_cash = 2000, premium_cash = 4000,  premium_fort = 'turret_mg' },
    { tier = 4,  exp_req = 1400, free_cash = 2500, premium_cash = 5000,  premium_fort = 'claymore' },
    { tier = 5,  exp_req = 2000, free_cash = 3500, premium_cash = 7000,  premium_fort = 'turret_shotgun' },
    { tier = 6,  exp_req = 2800, free_cash = 4000, premium_cash = 8000,  premium_fort = 'turret_emp' },
    { tier = 7,  exp_req = 3800, free_cash = 5000, premium_cash = 10000, premium_fort = 'turret_mg' },
    { tier = 8,  exp_req = 5000, free_cash = 6000, premium_cash = 12000, premium_fort = 'turret_gatling' },
    { tier = 9,  exp_req = 6500, free_cash = 8000, premium_cash = 15000, premium_fort = 'turret_gatling' },
    { tier = 10, exp_req = 8500, free_cash = 12000, premium_cash = 25000, premium_title = '【死城战令传奇】' },
}

PlatformStoreCfg.SKU_ORDER = {
    'field_pack',
    'starter_pack', 'monthly_pass', 'season_battlepass',
    'safe_box_plus2', 'stash_plus60', 'auto_utility', 'squad_logistics',
    'char_scout', 'char_demoman', 'char_vanguard', 'char_turret_master',
    'insurance_ticket', 'skin_gold_tracer', 'skin_blackhawk_flare',
}

-- 手感调校模块：数值与说明只在 configs/comfort_modules.lua 维护一份
for _, id in ipairs(ComfortModules.ORDER) do
    local m = ComfortModules.LIST[id]
    PlatformStoreCfg.SKUS[id] = {
        id = id, name = m.name, kind = 'permanent', price_rmb = m.price_rmb, store_key = m.store_key,
        module = true, desc = m.desc,
    }
    table.insert(PlatformStoreCfg.SKU_ORDER, id)
end

function PlatformStoreCfg.price(cfg)
    return cfg.price_rmb and '¥'..cfg.price_rmb or '未定价'
end

function PlatformStoreCfg.get(sku_id)
    return PlatformStoreCfg.SKUS[sku_id]
end

return PlatformStoreCfg
