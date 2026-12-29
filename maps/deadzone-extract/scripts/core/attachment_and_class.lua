--[[
    枪械战术配件改装 & 统一 8 大特勤角色与 [C] 主动战术技能系统（v1.4）
    ================================================================
    1. 统一角色数据源：全部以 configs/meta_unlocks.lua 的 8 位特勤为唯一权威。
    2. 开局自动发放角色专属初始支援物资（每局仅一次，防切职业刷道具）。
    3. 全员实装 [C] 键主动战术技能（CD 35~50s）与战地军医被动回血光环。
    4. 配件改装支持从背包安装（-attach <包格>）并退还替换下的旧配件，撤离完整保留！
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Equipment = require(ROOT .. 'scripts.core.rogue_equipment')
local Rarity             = require(ROOT .. 'configs.rarity')
local Weapons            = require(ROOT .. 'configs.weapons')
local Fortifications     = require(ROOT .. 'configs.fortifications')
local LootAndContracts   = require(ROOT .. 'configs.loot_and_contracts')
local ArmorAndThrowables = require(ROOT .. 'configs.armor_and_throwables')
local TacticalDepth      = require(ROOT .. 'configs.tactical_depth')
local MetaUnlocks        = require(ROOT .. 'configs.meta_unlocks')
local State              = require(ROOT .. 'scripts.core.state')
local HudBridge          = require(ROOT .. 'scripts.ui.hud_bridge')
local InventorySystem    = require(ROOT .. 'scripts.core.inventory_system')
local ThrowableSystem    = require(ROOT .. 'scripts.core.throwable_system')
local Combat             = require(ROOT .. 'scripts.core.combat')
local WorldSim           = require(ROOT .. 'scripts.core.world_sim')

local AttachmentAndClass = {}

-- 延迟注入回调，杜绝循环依赖
AttachmentAndClass.on_refresh_speed          = nil
AttachmentAndClass.on_repair_forts_in_radius = nil

---发放出战角色的开局专属支援物资（每局仅一次）
---@param pdata table
function AttachmentAndClass.grant_class_starter_kit(pdata)
    if not pdata or pdata.class_kit_granted then
        return
    end
    local ccfg = MetaUnlocks.get_character(pdata.class_id or (pdata.profile and pdata.profile.selected_char) or 'assault')
    local bonuses = ccfg and ccfg.bonuses
    if not bonuses then
        return
    end
    pdata.class_kit_granted = true

    if bonuses.extra_throw then
        ThrowableSystem.add(pdata, bonuses.extra_throw, 1)
    end
    if bonuses.extra_fort then
        local fcfg = Fortifications.get(bonuses.extra_fort)
        if fcfg then
            InventorySystem.add_item(pdata, { kind = 'fort', id = fcfg.id, value = fcfg.value })
        end
    end
    if bonuses.extra_med then
        local mcfg = LootAndContracts.CONSUMABLES[bonuses.extra_med]
        InventorySystem.add_item(pdata, { kind = 'consumable', id = bonuses.extra_med, value = mcfg and mcfg.value or 550 })
    end
    if bonuses.extra_item then
        local icfg = LootAndContracts.CONSUMABLES[bonuses.extra_item]
        InventorySystem.add_item(pdata, { kind = 'consumable', id = bonuses.extra_item, value = icfg and icfg.value or 450 })
    end
end

---为玩家选择小队职业/角色（指令 -class <id>，统一读取 MetaUnlocks.CHARACTERS）
---@param pdata table
---@param class_id string
---@return boolean
function AttachmentAndClass.select_class(pdata, class_id)
    local ccfg = MetaUnlocks.CHARACTERS[class_id]
    if not ccfg then
        HudBridge.notify(pdata.player, '可选角色：assault / engineer / marksman / medic / scout / demoman / vanguard / turret_master')
        return false
    end
    pdata.class_id  = ccfg.id
    pdata.class_cfg = ccfg.bonuses
    AttachmentAndClass.grant_class_starter_kit(pdata)

    HudBridge.broadcast(string.format(
        '|cFF38BDF8【小队分工】%s 出战角色【%s】— %s（[C] 技能：%s）|r',
        HudBridge.display_name(pdata), ccfg.name, ccfg.desc,
        ccfg.skill and ccfg.skill.name or '无'
    ))
    return true
end

---把一件配件安装到玩家当前手持枪械的对应槽位（muzzle / magazine / optic / core）
---若该槽位已有旧配件，返回旧配件 ID 供调用方退回背包
---@param pdata table
---@param attach_id string
---@return boolean ok, string? replaced_attach_id
function AttachmentAndClass.attach_to_active_gun(pdata, attach_id)
    local acfg = TacticalDepth.get_attachment(attach_id)
    if not acfg then
        HudBridge.notify(pdata.player, '未知配件 ID：' .. tostring(attach_id))
        return false, nil
    end
    local slot = pdata.weapons and pdata.weapons[pdata.active_slot]
    if not slot then
        return false, nil
    end
    local wcfg = Weapons.get(slot.weapon_id)
    if not wcfg then
        return false, nil
    end
    if acfg.suppressed and wcfg.suppressed then
        HudBridge.notify(pdata.player, wcfg.cn_name .. ' 已自带整体消音器，无需再装消音枪口！')
        return false, nil
    end

    slot.attachments = slot.attachments or {}
    local old_id = slot.attachments[acfg.slot]
    if pdata.rogue then
        if old_id == acfg.id then
            HudBridge.notify(pdata.player, '已经安装相同配件。')
            return false
        end
        if not old_id and Equipment.count(slot) >= Equipment.limit(slot) then
            HudBridge.notify(pdata.player, '配件槽已满，请拆下配件或换用更高品质的枪。')
            return false
        end
        if old_id and TacticalDepth.get_attachment(old_id).mag_mult then Equipment.clamp_mag(pdata, slot) end
    end
    slot.attachments[acfg.slot] = acfg.id

    -- 若装上扩容弹鼓，按新弹匣上限补齐增容弹量
    if acfg.mag_mult and not pdata.rogue then
        local new_mag = math.floor(wcfg.mag_size * acfg.mag_mult + 0.5)
        slot.mag = math.min(new_mag, slot.mag + math.floor(wcfg.mag_size * 0.45))
    end

    HudBridge.play_sfx_2d('perk_pick', pdata.player)
    HudBridge.notify(pdata.player, string.format(
        '|cFF4ADE80【改装完成】%s 安装了 %s（%s）！|r',
        Rarity.format(wcfg.rarity, wcfg.cn_name),
        Rarity.format(acfg.rarity, acfg.name),
        acfg.desc
    ))
    return true, old_id
end

---从背包指定格号安装配件（替换下的旧配件自动退回背包）
---@param pdata table
---@param bag_index integer
---@return boolean
function AttachmentAndClass.attach_from_bag(pdata, bag_index)
    local item = pdata.bag and pdata.bag[bag_index]
    if not item or item.kind ~= 'attachment' or item.owner_pid ~= pdata.player_id then
        HudBridge.notify(pdata.player, '请选择自己背包内的枪械配件格号（-bag 查看）。')
        return false
    end
    local ok, old_id = AttachmentAndClass.attach_to_active_gun(pdata, item.id)
    if not ok then
        return false
    end
    table.remove(pdata.bag, bag_index)
    if old_id and old_id ~= item.id then
        local old_cfg = TacticalDepth.get_attachment(old_id)
        if old_cfg then
            InventorySystem.add_item(pdata, { kind = 'attachment', id = old_id, value = old_cfg.value })
            HudBridge.notify(pdata.player, '替换下的旧配件已退回背包：' .. old_cfg.name)
        end
    end
    return true
end

-- ============================================================================
-- 主动技能处理表：返回 false 表示没放出来，不进冷却
-- ============================================================================

---@type table<string, fun(pdata: table, sk: table, hpt: Point, now: number): boolean?>
local SKILLS = {}

---自身限时增益；开始和结束时各重算一次移速
local function start_buff(pdata, sk, now)
    pdata.skill_buff_id = sk.id
    pdata.skill_buff_until = now + sk.duration
    AttachmentAndClass.on_refresh_speed(pdata)
    y3.ltimer.wait(sk.duration + 0.1, function()
        AttachmentAndClass.on_refresh_speed(pdata)
    end)
end

function SKILLS.adrenaline_rush(pdata, sk, _, now)
    start_buff(pdata, sk, now)
    HudBridge.broadcast(string.format('|cFFFACC15【%s】%s 激活肾上腺素突袭（%d 秒射速 +20%%、换弹 -30%%、移速 +35）！|r',
        sk.name, HudBridge.display_name(pdata), sk.duration))
end

function SKILLS.field_repair_pulse(pdata, sk, hpt)
    local count = AttachmentAndClass.on_repair_forts_in_radius(pdata, hpt, sk.radius, 0.35, 0.30)
    HudBridge.spawn_vfx('vfx_heal_aura', hpt, { scale = 1.6, time = 1.2 })
    HudBridge.broadcast(string.format('|cFF4ADE80【%s】%s 修复并补弹了 %d 座防线工事！|r',
        sk.name, HudBridge.display_name(pdata), count))
end

function SKILLS.weakpoint_mark(pdata, sk, hpt, now)
    local best, best_score
    State.world:each_entity(hpt:get_x(), hpt:get_y(), 1900, function(e, d)
        local z = e.zdata
        if z and z.unit:is_alive() then
            local score = (z.cfg.is_boss and 10000 or (z.cfg.is_special and 5000 or 1000)) - d
            if not best_score or score > best_score then
                best, best_score = z.unit, score
            end
        end
    end)
    if not best then
        HudBridge.notify(pdata.player, '19 米内没有可标定的敌方目标。')
        return false
    end
    State.weakpoint_target = { unit = best, expire_at = now + sk.duration, bonus = 0.25 }
    HudBridge.spawn_vfx('vfx_focus_mark', best, { scale = 1.4, time = sk.duration })
    HudBridge.broadcast(string.format('|cFFEF4444【%s】%s 标定了高危目标，%d 秒内全队对其伤害 +25%%！|r',
        sk.name, HudBridge.display_name(pdata), sk.duration))
end

function SKILLS.nano_med_mist(pdata, sk, hpt)
    local healed = 0
    HudBridge.spawn_vfx('vfx_heal_aura', hpt, { scale = 1.8, time = 1.5 })
    HudBridge.play_sfx_3d('med_station', hpt, true)
    for _, ally in ipairs(State.get_active_players()) do
        if not ally.downed and ally.hero:get_point():get_distance_with(hpt) <= sk.radius then
            ally.hero:add_hp(sk.heal)
            Combat.release_pin(ally)
            healed = healed + 1
        end
    end
    HudBridge.broadcast(string.format('|cFF4ADE80【%s】%s 为 %d 名队员回复 %d 生命并解除压制！|r',
        sk.name, HudBridge.display_name(pdata), healed, sk.heal))
end

function SKILLS.cloak_smoke(pdata, sk, hpt, now)
    ThrowableSystem.add_smoke(hpt, sk.radius, sk.duration)
    HudBridge.spawn_vfx('vfx_smoke_cloud', hpt, { scale = 1.2, time = sk.duration })
    start_buff(pdata, sk, now)
    HudBridge.notify(pdata.player, string.format('|cFF38BDF8【%s】烟幕掩护 %d 秒，期间移速提升！|r', sk.name, sk.duration))
end

function SKILLS.cluster_salvo(pdata, sk, hpt)
    local target = Combat.visible_zombies(hpt, 1000, pdata.player, 1)[1]
    local point = target and target.unit:get_point() or hpt
    local source = Combat.source_of(pdata)
    for i = 1, sk.salvos do
        y3.ltimer.wait(0.35 + (i - 1) * 0.45, function()
            if State.ended then
                return
            end
            WorldSim.burst(sk.burst, point, { source = source, scale = ThrowableSystem.get_explosive_mult(pdata) })
            State.world:each_entity(point:get_x(), point:get_y(), sk.radius, function(e)
                if e.zdata then
                    Combat.stun_zombie(e.zdata, sk.stun_sec)
                end
            end)
        end)
    end
    HudBridge.broadcast(string.format('|cFFFF9800【%s】%s 发射集束震撼破片！|r', sk.name, HudBridge.display_name(pdata)))
end

function SKILLS.riot_taunt(pdata, sk, hpt, now)
    pdata.temp_shield = sk.shield
    pdata.shield_until = now + sk.duration
    HudBridge.spawn_vfx('vfx_taunt_shield', pdata.hero, { scale = 1.4, time = sk.duration })
    local taunted = 0
    State.world:each_entity(hpt:get_x(), hpt:get_y(), sk.radius, function(e)
        if e.zdata and e.zdata.unit:is_alive() then
            e.zdata.unit:attack_move(hpt, 400)
            taunted = taunted + 1
        end
    end)
    HudBridge.broadcast(string.format('|cFF38BDF8【%s】%s 举盾嘲讽了 %d 只丧尸并获得 %d 临时护盾！|r',
        sk.name, HudBridge.display_name(pdata), taunted, sk.shield))
end

function SKILLS.turret_overdrive(pdata, sk, _, now)
    start_buff(pdata, sk, now)
    HudBridge.broadcast(string.format('|cFFFACC15【%s】%s 启动全炮台火控超频（%d 秒射速 +50%% 且免耗弹药）！|r',
        sk.name, HudBridge.display_name(pdata), sk.duration))
end

---施放当前角色专属主动战术技能（快捷键 C）
---@param pdata table
---@return boolean
function AttachmentAndClass.cast_active_skill(pdata)
    if not State.ready(pdata) then
        return false
    end
    local ccfg = MetaUnlocks.get_character(pdata.class_id or 'assault')
    local sk = ccfg and ccfg.skill
    if not sk then
        return false
    end

    local now = y3.game.current_game_run_time()
    if now < (pdata.skill_ready_at or 0) then
        HudBridge.notify(pdata.player, string.format(
            '【%s】冷却中，还剩 %d 秒。',
            sk.name, math.ceil((pdata.skill_ready_at or 0) - now)
        ))
        return false
    end

    if SKILLS[sk.id](pdata, sk, pdata.hero:get_point(), now) == false then
        return false
    end
    pdata.skill_ready_at = now + sk.cooldown
    HudBridge.play_sfx_3d('skill_cast', pdata.hero:get_point(), true, pdata.player_id)
    return true
end

---启动角色被动光环（战地军医每 3 秒群体缓回 + 低血量心跳预警）
function AttachmentAndClass.start_auras()
    y3.ltimer.loop(3.0, function()
        if not State.started or State.ended then
            return
        end
        local active = State.get_active_players()
        for _, pdata in ipairs(active) do
            if not pdata.downed and pdata.hero and pdata.hero:is_alive() then
                -- 战地军医被动回血光环
                if pdata.class_cfg and pdata.class_cfg.aura_heal then
                    local hpt = pdata.hero:get_point()
                    local rad = pdata.class_cfg.aura_radius or 550
                    local amt = pdata.class_cfg.aura_heal
                    for _, ally in ipairs(active) do
                        if not ally.downed and ally.hero:get_point():get_distance_with(hpt) <= rad then
                            local max_hp = ally.hero:get_attr('最大生命') or 220
                            if ally.hero:get_hp() < max_hp then
                                ally.hero:add_hp(amt)
                            end
                        end
                    end
                end
                -- 濒死低血量（<= 25%）心跳音效预警
                local max_hp = pdata.hero:get_attr('最大生命') or 220
                if pdata.hero:get_hp() <= max_hp * 0.25 then
                    HudBridge.play_sfx_2d('heartbeat_low_hp', pdata.player)
                end
            end
        end
    end)
end

---计算枪械叠加上【3 槽配件 + 角色专精 + 技能 Buff + 商城套件 + 图2热成像】后的实时有效属性
---@param pdata table
---@param slot table
---@param wcfg table
---@return table eff
function AttachmentAndClass.calc_effective_gun(pdata, slot, wcfg)
    local eff = {
        damage          = wcfg.damage,
        rpm             = wcfg.rpm,
        mag_size        = wcfg.mag_size,
        reload_time     = wcfg.reload_time,
        range           = wcfg.range,
        spread_deg      = wcfg.spread_deg or 2.0,
        armor_pen       = wcfg.armor_pen or 0,
        crit_chance     = wcfg.crit_chance or 0.05,
        noise_radius    = wcfg.noise_radius,
        special_mult    = 1.0,
        suppressed      = wcfg.suppressed or false,
        ignore_darkness = false,
    }

    -- 1. 叠加战术配件
    local atts = slot and slot.attachments
    if atts then
        for _, att_id in y3.util.sortPairs(atts) do
            local a = TacticalDepth.get_attachment(att_id)
            if a then
                if a.rpm_mult then eff.rpm = eff.rpm * a.rpm_mult end
                if a.dmg_mult then eff.damage = eff.damage * a.dmg_mult end
                if a.mag_mult then eff.mag_size = math.floor(eff.mag_size * a.mag_mult + 0.5) end
                if a.reload_mult then eff.reload_time = eff.reload_time * a.reload_mult end
                if a.range_mult then eff.range = eff.range * a.range_mult end
                if a.spread_mult then eff.spread_deg = eff.spread_deg * a.spread_mult end
                if a.armor_pen_add then eff.armor_pen = eff.armor_pen + a.armor_pen_add end
                if a.crit_add then eff.crit_chance = eff.crit_chance + a.crit_add end
                if a.noise_mult then eff.noise_radius = eff.noise_radius * a.noise_mult end
                if a.special_mult then eff.special_mult = eff.special_mult * a.special_mult end
                if a.ignore_darkness then eff.ignore_darkness = true end
                if a.suppressed then eff.suppressed = true end
            end
        end
    end

    -- 2. 叠加 8 大角色专精
    local ccfg = pdata and pdata.class_cfg
    if ccfg then
        if ccfg.reload_mult then eff.reload_time = eff.reload_time * ccfg.reload_mult end
        if ccfg.range_mult then eff.range = eff.range * ccfg.range_mult end
        local cat_match = ccfg.gun_categories and ccfg.gun_categories[wcfg.category]
        if cat_match then
            if ccfg.dmg_bonus then eff.damage = eff.damage * (1.0 + ccfg.dmg_bonus) end
            if ccfg.crit_add then eff.crit_chance = eff.crit_chance + ccfg.crit_add end
            if ccfg.armor_pen_add then eff.armor_pen = eff.armor_pen + ccfg.armor_pen_add end
        end
        if eff.suppressed and ccfg.suppressed_dmg_mult then
            eff.damage = eff.damage * ccfg.suppressed_dmg_mult
        end
        -- 重装爆破手对 M32A1 榴弹等爆炸类重器同样生效 +35%
        if wcfg.on_hit and wcfg.on_hit.burst and ccfg.explosive_mult then
            eff.damage = eff.damage * ccfg.explosive_mult
        end
    end

    -- 3. 突击尖兵 [C] 肾上腺素突袭实时加成
    local now = y3.game.current_game_run_time()
    if pdata and pdata.rogue and slot then Equipment.apply(pdata, slot, eff, now) end
    if pdata and pdata.skill_buff_id == 'adrenaline_rush' and now < (pdata.skill_buff_until or 0) then
        eff.rpm = eff.rpm * 1.20
        eff.reload_time = eff.reload_time * 0.70
    end

    -- 4. 营地【微光夜视套件】暴击加成 & 图 2 热成像护目镜特感增伤
    if pdata and pdata.boosters and pdata.boosters.night_optics_kit then
        local ncfg = ArmorAndThrowables.CAMP_SHOP.boosters.night_optics_kit
        eff.crit_chance = eff.crit_chance + (ncfg.crit_add or 0.06)
        eff.ignore_darkness = true
    end
    if pdata and pdata.has_thermal then
        eff.special_mult = eff.special_mult * (1 + TacticalDepth.get_gadget('thermal_goggles').special_dmg_bonus)
        eff.ignore_darkness = true
    end

    -- 5. 强光照明范围内的射程补偿
    if pdata and pdata.hero and pdata.hero:is_alive() then
        local light = State.fort_covering(pdata.hero:get_point(), 'light_radius')
        eff.range = eff.range * (light and light.gun_range or 1)
    end

    -- 6. 轻/重机枪（lmg）原地架枪稳态（站定 >= 1.5s 散布 -40%、穿甲 +8%）
    if wcfg.category == 'lmg' and pdata and (pdata.stand_still_sec or 0) >= 1.5 then
        eff.spread_deg = eff.spread_deg * 0.60
        eff.armor_pen = eff.armor_pen + 0.08
    end

    eff.armor_pen = math.min(0.95, eff.armor_pen)
    return eff
end

return AttachmentAndClass
