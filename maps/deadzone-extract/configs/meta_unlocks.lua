--[[
    首页局外成长、5 档战术大背包、6 大可解锁角色、蓝图与永久天赋树配置
    ========================================================================
    设计核心（融合 KK 热门长线图 + 囤货总攻型搜打撤）：
    1. 5 档独立战术背包（白8格 -> 金24格）：
       想把仓库里前几局攒的防爆墙、自动炮台、弹药箱一次性全带进图通关，
       必须升级或摸出大背包！
    2. 首页金币解锁 6 位差异化角色（2位免费初始 + 4位高阶金币解锁）。
    3. 首页 5 条永久基础天赋（每条 Lv.0~10，让每局赚到的金币都有花处、越玩越强）。
    4. 军械库蓝图解锁（用金币解锁高级枪械起装购买权）。
]]

local MetaUnlocks = {}

-- ============================================================================
-- 1. 5 档独立战术背包（带货 & 一次背全套炮台墙出征通关的关键！）
-- ============================================================================
MetaUnlocks.BACKPACKS = {
    canvas_sling = {
        id = 'canvas_sling', name = '帆布轻型挎包', rarity = 'common',
        slots = 8, fort_extra_slots = 0, price = 0, value = 300,
        desc = '初始简易挎包（8 格），仅够轻装发育搜少量物资。',
    },
    assault_pack = {
        id = 'assault_pack', name = '军用突击战术包', rarity = 'uncommon',
        slots = 12, fort_extra_slots = 1, price = 2200, value = 1200,
        desc = '12 格空间 + 1 个专属工事挂点，适合标准探索发育局。',
    },
    engineer_ruck = {
        id = 'engineer_ruck', name = '野战工程重装背囊', rarity = 'rare',
        slots = 16, fort_extra_slots = 3, price = 6500, value = 3800,
        desc = '16 格 + 3 格工事专用位（共 19 格！），专门用来背多堵防爆墙与自动炮台。',
    },
    specops_modular = {
        id = 'specops_modular', name = '特战模块化行军大包', rarity = 'epic',
        slots = 20, fort_extra_slots = 4, price = 18000, value = 10500,
        desc = '20 格 + 4 格工事专用位，单人即可背一整套高危红区攻防阵地！',
    },
    juggernaut_haul = {
        id = 'juggernaut_haul', name = '军工重型战略运输巨包', rarity = 'legendary',
        slots = 24, fort_extra_slots = 6, price = 42000, value = 25000,
        desc = '顶级 24+6=30 格巨型战略包！把仓库囤的加特林、喷火塔和防爆墙一次性全拉上战场！',
    },
}

MetaUnlocks.BACKPACK_ORDER = {
    'canvas_sling', 'assault_pack', 'engineer_ruck', 'specops_modular', 'juggernaut_haul',
}

-- ============================================================================
-- 2. 首页 8 大可解锁角色（2 位初始免费 + 6 位金币/平台双轨解锁，全员自带 [C] 主动战术技能）
-- ============================================================================
MetaUnlocks.CHARACTERS = {
    assault = {
        id = 'assault', name = '突击尖兵 · 雷诺', rarity = 'common',
        unlock_cost = 0,
        desc = '【初始免费】步枪/冲锋枪/霰弹伤害 +12%，换弹提速 15%，开局多 1 枚破片手雷。',
        bonuses = { gun_categories = { ar = true, smg = true, shotgun = true }, dmg_bonus = 0.12, reload_mult = 0.85, extra_throw = 'frag_grenade' },
        skill = { id = 'adrenaline_rush', name = '肾上腺素突袭', cooldown = 40, duration = 8, desc = '8秒内射速 +20%、换弹提速 30%、移速 +35。' },
    },
    engineer = {
        id = 'engineer', name = '阵地工兵 · 老陈', rarity = 'common',
        unlock_cost = 0,
        desc = '【初始免费】防爆墙与炮台耐久 +25%，修墙效率 +40%，开局自带 1 堵防爆墙。',
        bonuses = { fort_hp_mult = 1.25, repair_mult = 1.40, extra_fort = 'wall_riot' },
        skill = { id = 'field_repair_pulse', name = '紧急战地抢修', cooldown = 45, radius = 650, desc = '立即修复 650 内全部工事 35% 耐久并补充炮台 30% 弹链。' },
    },
    marksman = {
        id = 'marksman', name = '幽灵神枪手 · 鹰眼', rarity = 'rare',
        unlock_cost = 8000,
        desc = '【$8,000 解锁】射手/狙击暴击 +18%、穿甲 +15%、全枪射程 +15%，专克暴君与尖叫者。',
        bonuses = { gun_categories = { dmr = true, sniper = true }, crit_add = 0.18, armor_pen_add = 0.15, range_mult = 1.15 },
        skill = { id = 'weakpoint_mark', name = '激光弱点标定', cooldown = 35, duration = 10, desc = '锁定最近高危特感/Boss，10秒内全队对其伤害 +25%。' },
    },
    medic = {
        id = 'medic', name = '战地军医 · 索菲亚', rarity = 'rare',
        unlock_cost = 8000,
        desc = '【$8,000 解锁】2 秒极速拉起倒地队友，治疗量 +40%，每 3 秒为附近队友缓回 4 HP。',
        bonuses = { revive_mult = 0.50, heal_mult = 1.40, aura_heal = 4, aura_radius = 550, extra_med = 'medkit' },
        skill = { id = 'nano_med_mist', name = '战地急救喷雾', cooldown = 45, radius = 600, heal = 65, desc = '为 600 内全体队友回复 65 HP 并立刻解除猎手扑倒压制。' },
    },
    scout = {
        id = 'scout', name = '暗影斥候 · 幽灵', rarity = 'rare',
        unlock_cost = 14000,
        desc = '【$14,000 解锁】潜行移速高达 90%、消音武器伤害 +20%、搜箱耗时 -30%，摸金偷箱之王。',
        bonuses = { stealth_speed_ratio = 0.90, suppressed_dmg_mult = 1.20, search_speed_mult = 0.70, extra_throw = 'smoke_grenade' },
        skill = { id = 'cloak_smoke', name = '光学烟幕脱战', cooldown = 40, duration = 5, radius = 360, desc = '原地释放 5 秒战术隐匿烟幕，并获得 5 秒 +40 移速突围。' },
    },
    demoman = {
        id = 'demoman', name = '重装爆破手 · 铁锤', rarity = 'epic',
        unlock_cost = 22000,
        desc = '【$22,000 解锁】手雷/燃烧瓶/地雷/油桶/M32榴弹伤害 +35%，并减免 50% 自爆胖子爆炸伤害！',
        bonuses = { explosive_mult = 1.35, blast_resist = 0.50, extra_throw = 'frag_grenade' },
        skill = { id = 'cluster_salvo', name = '集束震撼破片', cooldown = 40, radius = 400, burst = 'cluster_charge', salvos = 2, stun_sec = 2.0, desc = '向最近敌群连投 2 枚高穿甲微型震撼破片弹（附带 2 秒眩晕）。' },
    },
    vanguard = {
        id = 'vanguard', name = '防化重盾手 · 堡垒', rarity = 'epic',
        unlock_cost = 26000,
        desc = '【$26,000 解锁】护甲耐久损耗 -30%、护甲移速惩罚减半、免疫猎手扑倒压制！',
        bonuses = { armor_wear_mult = 0.70, armor_slow_mult = 0.50, immune_pounce = true, extra_item = 'armor_plate' },
        skill = { id = 'riot_taunt', name = '防爆战术嘲讽', cooldown = 45, duration = 6, radius = 650, shield = 140, desc = '6秒内嘲讽 650 范围丧尸集火自身，并获得 140 点临时防爆护盾！' },
    },
    turret_master = {
        id = 'turret_master', name = '机械炮台大师 · 博士', rarity = 'legendary',
        unlock_cost = 35000,
        desc = '【$35,000 解锁】你架设的所有炮台射速/火力 +25%、双倍弹链、额外 +4 格背包，出发自带轻机枪炮台！',
        bonuses = { fort_hp_mult = 1.20, turret_dps_mult = 1.25, turret_ammo_mult = 2.0, bonus_bag_slots = 4, extra_fort = 'turret_mg' },
        skill = { id = 'turret_overdrive', name = '火控全局超频', cooldown = 50, duration = 10, desc = '10秒内己方所有炮台射速 +50% 且射击免耗弹药！' },
    },
}

-- ============================================================================
-- 3. 首页 5 条永久天赋加点树（每条 Lv.0 ~ Lv.10，金币长线消耗出口）
-- ============================================================================
---某条天赋当前等级带来的总加成
---@param profile table?
---@param id string
---@return number
function MetaUnlocks.talent_bonus(profile, id)
    local level = profile and profile.talents and profile.talents[id] or 0
    return level * MetaUnlocks.TALENTS[id].per_lv
end

MetaUnlocks.TALENTS = {
    vitality = {
        id = 'vitality', name = '体能强化', max_lv = 10, base_cost = 1200, cost_step = 900,
        per_lv = 15, desc = '每级永久 +15 最大生命值（满级 +150 HP）。',
    },
    mobility = {
        id = 'mobility', name = '行军与扩容', max_lv = 10, base_cost = 1500, cost_step = 1100,
        per_lv = 5, desc = '每级永久 +5 移速；每升 3 级额外永久 +1 背包格！',
    },
    gunsmith = {
        id = 'gunsmith', name = '枪械精通', max_lv = 10, base_cost = 1800, cost_step = 1300,
        per_lv = 0.03, desc = '每级永久全枪伤害 +3%、换弹提速 +2.5%（满级伤害 +30%）。',
    },
    fort_mastery = {
        id = 'fort_mastery', name = '铜墙铁壁', max_lv = 10, base_cost = 1800, cost_step = 1300,
        per_lv = 0.06, desc = '每级永久部署的防爆墙与炮台耐久 +6%（满级 +60%，死守最后一波神技）。',
    },
    scavenger = {
        id = 'scavenger', name = '摸金直觉', max_lv = 10, base_cost = 2000, cost_step = 1500,
        per_lv = 0.05, desc = '每级永久变现收益 +5%、大红与高阶枪出货率 +5%。',
    },
}

-- ============================================================================
-- 4. 军械库蓝图解锁（花金币解锁后，营地商店永久开放对应强力枪械起装购买！）
-- ============================================================================
MetaUnlocks.GUN_BLUEPRINTS = {
    m4a1    = { weapon_id = 'm4a1',    unlock_cost = 8000,  buy_price = 5200 },
    benelli_m4 = { weapon_id = 'benelli_m4', unlock_cost = 9000, buy_price = 5000 },
    hk416   = { weapon_id = 'hk416',   unlock_cost = 18000, buy_price = 11500 },
    aa12    = { weapon_id = 'aa12',    unlock_cost = 20000, buy_price = 12200 },
    m249    = { weapon_id = 'm249',    unlock_cost = 24000, buy_price = 13000 },
    awm     = { weapon_id = 'awm',     unlock_cost = 26000, buy_price = 13500 },
    scar_h  = { weapon_id = 'scar_h',  unlock_cost = 48000, buy_price = 26000 },
    m240b   = { weapon_id = 'm240b',   unlock_cost = 55000, buy_price = 30000 },
}

---计算天赋下一级所需金币
---@param talent_id string
---@param cur_lv integer
---@return integer? cost nil 表示已满级
function MetaUnlocks.get_talent_cost(talent_id, cur_lv)
    local t = MetaUnlocks.TALENTS[talent_id]
    if not t or cur_lv >= t.max_lv then
        return nil
    end
    return t.base_cost + cur_lv * t.cost_step
end

function MetaUnlocks.get_backpack(id)
    return MetaUnlocks.BACKPACKS[id] or MetaUnlocks.BACKPACKS.canvas_sling
end

function MetaUnlocks.get_character(id)
    return MetaUnlocks.CHARACTERS[id] or MetaUnlocks.CHARACTERS.assault
end

return MetaUnlocks
