--[[
    首页大厅局外解锁与永久养成系统（Lobby Meta Unlocks）
    ================================================================
    让玩家每局带回来的金币都有极强消费正反馈：
    1. 解锁并选用 6 位差异化角色（含重装爆破手、机械炮台大师等隐藏强力角色）
    2. 购买升级 5 档战术大背包（白 8 格 -> 金 30 格战略巨包，一次背全套防线出征！）
    3. 永久解锁紫/金枪械军械库蓝图（解锁后随时可在营地起装直购）
    4. 升级 5 条首页永久天赋（体能/行军扩容/枪械精通/铜墙铁壁/摸金直觉）
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Rarity          = require(ROOT .. 'configs.rarity')
local Weapons         = require(ROOT .. 'configs.weapons')
local MetaUnlocks     = require(ROOT .. 'configs.meta_unlocks')
local ModesAndPerks   = require(ROOT .. 'configs.modes_and_perks')
local HudBridge       = require(ROOT .. 'scripts.ui.hud_bridge')
local ArchiveSystem   = require(ROOT .. 'scripts.meta.archive_system')
local PlatformStore   = require(ROOT .. 'scripts.meta.platform_store')
local Missions        = require(ROOT .. 'scripts.meta.missions')
local StashAndLoadout = require(ROOT .. 'scripts.meta.stash_and_loadout')
local WeaponSystem    = require(ROOT .. 'scripts.core.weapon_system')

local LobbyMeta = {}

LobbyMeta.on_character_changed = nil -- 由 main.lua 注入

---获取玩家首页商城折扣（地图等级 Lv.5 永久享 9 折！）
---@param prof table
---@return number
local function get_discount(prof)
    local lv = ModesAndPerks.calc_map_level((prof and prof.map_exp) or 0)
    return lv >= 5 and 0.90 or 1.0
end

---把已解锁角色 + 5 条首页永久天赋的属性应用到局内英雄身上
---@param pdata table
function LobbyMeta.apply_meta_bonuses_to_hero(pdata)
    local prof = pdata.profile
    if not prof then return end

    local ccfg = MetaUnlocks.get_character(prof.selected_char or 'assault')
    pdata.class_id  = ccfg.id
    pdata.class_cfg = ccfg.bonuses

    local t = prof.talents or {}
    local gun_lv = t.gunsmith or 0
    local extra_hp = MetaUnlocks.talent_bonus(prof, 'vitality')

    -- 先移除上次营地系数，再套用新值，保留本局已选强化。
    local prior = pdata.meta_factors or {}
    local bonuses = ccfg.bonuses or {}
    local factors = {
        gun_dmg_mult = 1 + MetaUnlocks.talent_bonus(prof, 'gunsmith'),
        reload_mult = math.max(0.65, 1 - gun_lv * 0.025),
        fort_hp_mult = 1 + MetaUnlocks.talent_bonus(prof, 'fort_mastery'),
        turret_dps_mult = bonuses.turret_dps_mult or 1,
        turret_ammo_mult = bonuses.turret_ammo_mult or 1,
    }
    local mods = pdata.perk_mods
    for id, mult in y3.util.sortPairs(factors) do
        mods[id] = (mods[id] or 1) / (prior[id] or 1) * mult
    end
    pdata.meta_factors = factors
    if pdata.hero and pdata.hero:is_alive() then
        local delta = extra_hp - (pdata.meta_hp or 0)
        if delta > 0 then
            pdata.hero:add_attr('最大生命', delta)
            pdata.hero:add_hp(delta)
            pdata.meta_hp = extra_hp
        end
        WeaponSystem.refresh_speed(pdata)
        if LobbyMeta.on_character_changed then
            LobbyMeta.on_character_changed(pdata)
        end
    end
    StashAndLoadout.recalc_bag_limit(pdata)
end

---在聊天栏打印首页大厅解锁总览（-lobby）
---@param pdata table
function LobbyMeta.print_lobby(pdata)
    local prof = pdata.profile or {}
    local disc = get_discount(prof)
    HudBridge.notify(pdata.player, string.format(
        '=== 营地首页大厅 | 金币 $%d%s | 仓库 %d件 ===',
        prof.cash or 0, disc < 1 and '（Lv.5 永久9折）' or '', #(prof.stash_items or {})
    ))
    HudBridge.notify(pdata.player, '【1. 角色解锁(8位)】-unlock_char <marksman|medic|scout|demoman|vanguard|turret_master> | -pick_char <id>')
    HudBridge.notify(pdata.player, '【2. 大背包购买】-buy_bag <assault_pack|engineer_ruck|specops_modular|juggernaut_haul>')
    HudBridge.notify(pdata.player, '【3. 枪械蓝图】-unlock_gun <m4a1|hk416|aa12|m249|awm|scar_h|m240b>')
    HudBridge.notify(pdata.player, '【4. 永久天赋】-talent <vitality|mobility|gunsmith|fort_mastery|scavenger>')
    HudBridge.notify(pdata.player, '【5. 仓库与战令】-stash 查看 | -bring_all_forts 一键装墙炮台 | -bp 查看赛季战令！')
end

---用金币解锁角色（-unlock_char <id>）
---@param pdata table
---@param char_id string
function LobbyMeta.unlock_character(pdata, char_id)
    local prof = pdata.profile
    local ccfg = MetaUnlocks.CHARACTERS[char_id]
    if not prof or not ccfg then
        HudBridge.notify(pdata.player, '未知角色 ID：' .. tostring(char_id))
        return false
    end
    prof.unlocked_chars = prof.unlocked_chars or { assault = true, engineer = true }
    -- 双轨解锁检查：【局外金币解锁】或【KK 平台商城直购】满足其一即可直接出战！
    if prof.unlocked_chars[char_id] or PlatformStore.is_char_purchased(pdata.player, char_id) then
        prof.unlocked_chars[char_id] = true
        prof.selected_char = char_id
        ArchiveSystem.save_profile(pdata.player, prof)
        LobbyMeta.apply_meta_bonuses_to_hero(pdata)
        HudBridge.notify(pdata.player, '已切换出战角色 → ' .. Rarity.format(ccfg.rarity, ccfg.name))
        return true
    end
    local cost = math.floor(ccfg.unlock_cost * get_discount(prof))
    if (prof.cash or 0) < cost then
        HudBridge.notify(pdata.player, string.format('解锁 %s 需要 $%d（当前 $%d）。', ccfg.name, cost, prof.cash or 0))
        return false
    end
    prof.cash = prof.cash - cost
    prof.unlocked_chars[char_id] = true
    prof.selected_char = char_id
    ArchiveSystem.save_profile(pdata.player, prof)
    LobbyMeta.apply_meta_bonuses_to_hero(pdata)
    HudBridge.play_sfx_2d('ui_purchase', pdata.player)
    HudBridge.broadcast(string.format('|cFFFACC15【新角色永久解锁！】%s 解锁并出战 %s！|r',
        HudBridge.display_name(pdata), Rarity.format(ccfg.rarity, ccfg.name)))
    return true
end

---购买或换上一款背包（-buy_bag <id>）
---@param pdata table
---@param bag_id string
function LobbyMeta.buy_backpack(pdata, bag_id)
    local prof = pdata.profile
    local bcfg = MetaUnlocks.BACKPACKS[bag_id]
    if not prof or not bcfg then
        HudBridge.notify(pdata.player, '未知背包 ID（assault_pack/engineer_ruck/specops_modular/juggernaut_haul）')
        return false
    end
    local owned = prof.owned_backpacks[bag_id]
    local previous = prof.equipped_backpack
    prof.equipped_backpack = bcfg.id
    local new_limit = StashAndLoadout.recalc_bag_limit(pdata)
    if #pdata.bag > new_limit then
        prof.equipped_backpack = previous
        StashAndLoadout.recalc_bag_limit(pdata)
        HudBridge.notify(pdata.player, string.format('%s只有 %d 格，装不下现在带的 %d 件，先放回一些。', bcfg.name, new_limit, #pdata.bag))
        return false
    end
    local cost = owned and 0 or math.floor(bcfg.price * get_discount(prof))
    if prof.cash < cost then
        prof.equipped_backpack = previous
        StashAndLoadout.recalc_bag_limit(pdata)
        HudBridge.notify(pdata.player, string.format('购买 %s 需要 $%d（当前 $%d）。', bcfg.name, cost, prof.cash))
        return false
    end
    prof.cash = prof.cash - cost
    prof.owned_backpacks[bag_id] = true
    ArchiveSystem.save_profile(pdata.player, prof)
    HudBridge.play_sfx_2d('ui_purchase', pdata.player)
    HudBridge.notify(pdata.player, string.format(
        '|cFF4ADE80已换上 %s，背包共 %d 格。买过的背包可以随时换回来。|r',
        Rarity.format(bcfg.rarity, bcfg.name), new_limit
    ))
    return true
end

---领取一条已完成的每日任务或成就（-claim <id>，不写编号则全部领取）
---@param pdata table
---@param id string?
---@return integer claimed
function LobbyMeta.claim_mission(pdata, id)
    local prof, ids, count = pdata.profile, {}, 0
    if id and id ~= '' then
        ids[1] = id
    else
        for _, m in ipairs(Missions.daily(prof)) do ids[#ids + 1] = m.cfg.id end
        for _, a in ipairs(Missions.achievements(prof)) do ids[#ids + 1] = a.cfg.id end
    end
    local before = prof.map_exp
    local cash, exp = 0, 0
    for _, key in ipairs(ids) do
        local reward = Missions.claim(prof, key)
        while reward do
            count, cash, exp = count + 1, cash + reward.cash, exp + reward.exp
            reward = Missions.claim(prof, key)
        end
    end
    if count == 0 then
        HudBridge.notify(pdata.player, '没有可以领取的奖励。')
        return 0
    end
    PlatformStore.sync_battlepass(pdata, before)
    ArchiveSystem.save_profile(pdata.player, prof)
    HudBridge.play_sfx_2d('ui_purchase', pdata.player)
    HudBridge.notify(pdata.player, string.format('|cFF4ADE80领取 %d 项奖励：+$%d，经验 +%d|r', count, cash, exp))
    return count
end

---在聊天栏列出每日任务与成就（-missions）
function LobbyMeta.print_missions(pdata)
    for _, m in ipairs(Missions.daily(pdata.profile)) do
        HudBridge.notify(pdata.player, string.format('[今日] %s  %d/%d  %s', m.cfg.name, m.have, m.cfg.need,
            m.claimed and '已领取' or m.done and '可领取' or ''))
    end
    for _, a in ipairs(Missions.achievements(pdata.profile)) do
        HudBridge.notify(pdata.player, string.format('[成就] %s  %s', a.cfg.name,
            a.finished and '全部完成' or string.format('%d/%d%s', a.have, a.tier.need, a.done and '  可领取' or '')))
    end
    HudBridge.notify(pdata.player, '输入 -claim 一次领完。')
end

---永久解锁军械库蓝图并立即发一把试射（-unlock_gun <weapon_id>）
---@param pdata table
---@param weapon_id string
function LobbyMeta.unlock_gun_blueprint(pdata, weapon_id)
    local prof = pdata.profile
    local bp = MetaUnlocks.GUN_BLUEPRINTS[weapon_id]
    local wcfg = Weapons.get(weapon_id)
    if not prof or not bp or not wcfg then
        HudBridge.notify(pdata.player, '未知可解锁枪械蓝图：' .. tostring(weapon_id))
        return false
    end
    prof.unlocked_guns = prof.unlocked_guns or {}
    local already = prof.unlocked_guns[weapon_id]
    local cost = math.floor((already and bp.buy_price or bp.unlock_cost) * get_discount(prof))
    if (prof.cash or 0) < cost then
        HudBridge.notify(pdata.player, string.format('%s %s 需要 $%d（当前 $%d）。',
            already and '起装购买' or '解锁蓝图', wcfg.cn_name, cost, prof.cash or 0))
        return false
    end
    prof.cash = prof.cash - cost
    prof.unlocked_guns[weapon_id] = true
    WeaponSystem.equip(pdata, weapon_id, nil, true)
    ArchiveSystem.save_profile(pdata.player, prof)
    HudBridge.notify(pdata.player, string.format('|cFFFACC15【军械库】已%s %s（-$%d）！|r',
        already and '起装购买' or '永久解锁蓝图并配发', Rarity.format(wcfg.rarity, wcfg.cn_name), cost))
    return true
end

---升级首页 5 条永久天赋（-talent <id>）
---@param pdata table
---@param talent_id string
function LobbyMeta.upgrade_talent(pdata, talent_id)
    local prof = pdata.profile
    local tcfg = MetaUnlocks.TALENTS[talent_id]
    if not prof or not tcfg then
        HudBridge.notify(pdata.player, '可选天赋：vitality / mobility / gunsmith / fort_mastery / scavenger')
        return false
    end
    prof.talents = prof.talents or {}
    local cur = prof.talents[talent_id] or 0
    local raw_cost = MetaUnlocks.get_talent_cost(talent_id, cur)
    if not raw_cost then
        HudBridge.notify(pdata.player, tcfg.name .. ' 已满级 (Lv.10)！')
        return false
    end
    local cost = math.floor(raw_cost * get_discount(prof))
    if (prof.cash or 0) < cost then
        HudBridge.notify(pdata.player, string.format('升级 %s Lv.%d 需要 $%d（当前 $%d）。', tcfg.name, cur + 1, cost, prof.cash or 0))
        return false
    end
    prof.cash = prof.cash - cost
    prof.talents[talent_id] = cur + 1
    ArchiveSystem.save_profile(pdata.player, prof)
    LobbyMeta.apply_meta_bonuses_to_hero(pdata)
    HudBridge.play_sfx_2d('ui_purchase', pdata.player)
    HudBridge.notify(pdata.player, string.format(
        '|cFF4ADE80【首页天赋升级！】%s 升至 Lv.%d/%d（余额 $%d）|r',
        tcfg.name, cur + 1, tcfg.max_lv, prof.cash
    ))
    return true
end

return LobbyMeta
