--[[
    局内“战术三选一”小肉鸽强化系统（Perk System）
    ================================================================
    KK 平台爆款图核心爽点：
    - 每完成 1 份悬赏、抢下 1 次军用空投、或在无尽模式清完 1 波，
      为全队每人随机弹出 3 张战术强化卡（按 KEY_1 / KEY_2 / KEY_3 或 -pick 1|2|3 选择）。
    - 每局可构筑不同流派：消音刺客流 / 炮台防线流 / 重火压制流 / 爆破清潮流 / 摸金速搜流！
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Rarity           = require(ROOT .. 'configs.rarity')
local Fortifications   = require(ROOT .. 'configs.fortifications')
local LootAndContracts = require(ROOT .. 'configs.loot_and_contracts')
local ModesAndPerks    = require(ROOT .. 'configs.modes_and_perks')
local State            = require(ROOT .. 'scripts.core.state')
local HudBridge        = require(ROOT .. 'scripts.ui.hud_bridge')
local InventorySystem  = require(ROOT .. 'scripts.core.inventory_system')
local ThrowableSystem  = require(ROOT .. 'scripts.core.throwable_system')

local PerkSystem = {}

---初始化玩家的默认肉鸽加成汇总表
---@param pdata table
function PerkSystem.ensure_mods(pdata)
    if not pdata.perk_mods then
        pdata.perk_mods = {
            reload_mult         = 1.0,
            crit_chance_add     = 0.0,
            crit_mult_add       = 0.0,
            armor_pen_add       = 0.0,
            special_dmg_mult    = 1.0,
            noise_mult          = 1.0,
            suppressed_dmg_mult = 1.0,
            fort_hp_mult        = 1.0,
            turret_dps_mult     = 1.0,
            turret_ammo_mult    = 1.0,
            explosive_mult      = 1.0,
            revive_speed_mult   = 1.0,
            search_speed_mult   = 1.0,
            luck_bonus          = 0.0,
            gun_dmg_mult        = 1.0,
            free_shot_chance    = 0.0,
            ignore_heavy_slow   = false,
        }
    end
    return pdata.perk_mods
end

---为指定玩家弹出 3 选 1 战术强化选项
---@param pdata table
---@param reason string?
function PerkSystem.offer_three(pdata, reason)
    if not pdata or not pdata.alive or pdata.extracted then
        return
    end
    local all_ids = {}
    for pid in y3.util.sortPairs(ModesAndPerks.PERKS) do
        all_ids[#all_ids + 1] = pid
    end

    -- 无放回抽取 3 张
    local choices = {}
    for _ = 1, 3 do
        if #all_ids == 0 then break end
        local idx = math.random(1, #all_ids)
        choices[#choices + 1] = all_ids[idx]
        table.remove(all_ids, idx)
    end

    pdata.pending_perks = choices
    HudBridge.play_sfx_2d('perk_offer', pdata.player)
    HudBridge.notify(pdata.player, string.format(
        '|cFFFACC15=== 【战术三选一】%s（按 1 / 2 / 3 或输入 -pick 1|2|3 选择）===|r',
        reason or '获得强化机会'
    ))
    for i, perk_id in ipairs(choices) do
        local pcfg = ModesAndPerks.PERKS[perk_id]
        HudBridge.notify(pdata.player, string.format(
            '  [%d] %s — %s',
            i, Rarity.format(pcfg.rarity, pcfg.name), pdata.rogue and pcfg.rogue_desc or pcfg.desc
        ))
    end
end

---为全队存活成员同时弹出三选一
---@param reason string?
function PerkSystem.offer_squad(reason)
    for _, pdata in ipairs(State.get_active_players()) do
        PerkSystem.offer_three(pdata, reason)
    end
end

---玩家确认选择第 1/2/3 张强化卡
---@param pdata table
---@param choice_idx integer
---@return boolean
function PerkSystem.choose(pdata, choice_idx)
    if not pdata or not pdata.pending_perks or not pdata.pending_perks[choice_idx] then
        return false
    end
    local perk_id = pdata.pending_perks[choice_idx]
    local pcfg = ModesAndPerks.PERKS[perk_id]
    pdata.pending_perks = nil
    if not pcfg then
        return false
    end

    local mods = PerkSystem.ensure_mods(pdata)
    local eff = pcfg.effect or {}

    if eff.reload_mult then mods.reload_mult = mods.reload_mult * eff.reload_mult end
    if eff.crit_chance_add then mods.crit_chance_add = mods.crit_chance_add + eff.crit_chance_add end
    if eff.crit_mult_add then mods.crit_mult_add = mods.crit_mult_add + eff.crit_mult_add end
    if eff.armor_pen_add then mods.armor_pen_add = mods.armor_pen_add + eff.armor_pen_add end
    if eff.special_dmg_mult then mods.special_dmg_mult = mods.special_dmg_mult * eff.special_dmg_mult end
    if eff.noise_mult then mods.noise_mult = mods.noise_mult * eff.noise_mult end
    if eff.suppressed_dmg_mult then mods.suppressed_dmg_mult = mods.suppressed_dmg_mult * eff.suppressed_dmg_mult end
    if eff.fort_hp_mult then mods.fort_hp_mult = mods.fort_hp_mult * eff.fort_hp_mult end
    if eff.turret_dps_mult then mods.turret_dps_mult = mods.turret_dps_mult * eff.turret_dps_mult end
    if eff.turret_ammo_mult then mods.turret_ammo_mult = mods.turret_ammo_mult * eff.turret_ammo_mult end
    if eff.explosive_mult then mods.explosive_mult = mods.explosive_mult * eff.explosive_mult end
    if eff.revive_speed_mult then mods.revive_speed_mult = mods.revive_speed_mult * eff.revive_speed_mult end
    if eff.search_speed_mult then mods.search_speed_mult = mods.search_speed_mult * eff.search_speed_mult end
    if eff.luck_bonus then mods.luck_bonus = mods.luck_bonus + eff.luck_bonus end
    if eff.gun_dmg_mult then mods.gun_dmg_mult = mods.gun_dmg_mult * eff.gun_dmg_mult end
    if eff.free_shot_chance then mods.free_shot_chance = math.min(0.60, mods.free_shot_chance + eff.free_shot_chance) end
    if eff.ignore_heavy_slow then mods.ignore_heavy_slow = true end

    -- 即时物资发放类词条
    if eff.max_hp_add and pdata.hero and pdata.hero:is_alive() then
        pdata.hero:add_attr('最大生命', eff.max_hp_add)
        pdata.hero:add_hp(eff.max_hp_add)
    end
    if eff.grant_fort then
        local fcfg = Fortifications.get(eff.grant_fort)
        if fcfg then
            InventorySystem.add_item(pdata, { kind = 'fort', id = fcfg.id, value = fcfg.value })
        end
    end
    if eff.grant_throw then
        ThrowableSystem.add(pdata, eff.grant_throw, eff.grant_throw_cnt or 1)
    end
    if eff.grant_med then
        local ccfg = LootAndContracts.CONSUMABLES[eff.grant_med]
        if ccfg then
            InventorySystem.add_item(pdata, { kind = 'consumable', id = eff.grant_med, value = ccfg.value })
        end
    end
    if eff.refill_ammo then
        for aid, acfg in y3.util.sortPairs(LootAndContracts.AMMO) do
            InventorySystem.add_ammo(pdata, aid, acfg.pack_amount)
        end
    end
    if eff.bonus_cash then
        State.award_cash(pdata, eff.bonus_cash)
    end

    HudBridge.play_sfx_2d('perk_pick', pdata.player)
    HudBridge.notify(pdata.player, '|cFF4ADE80已激活战术强化：|r' .. Rarity.format(pcfg.rarity, pcfg.name))
    return true
end

return PerkSystem
