--[[
    枪械：魔兽原生操作手感（移动停火 / 站定警戒 / 点怪追击 / A地板）、换弹、散射穿透与命中结算
    ================================================================
    - 遵循魔兽 / Y3 原生习惯：右键移动赶路绝不开火；停步自动警戒射击；
      右键点怪追击至射程后停步集火；A 地板遇敌停步开火，清完继续推进。
    - 切枪与换弹同步英雄原生「攻击范围」「攻击间隔」及「禁止普攻」状态，
      并拦截引擎原生普攻默认伤害，由本模块统一结算穿甲、暴击、枪声与物理冲击。
    - 伤害走 Combat，动能冲击、枪口焰、榴弹爆炸走反应世界，
      按弹种和 on_hit 声明，不按枪名写分支。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Effects = require(ROOT .. 'scripts.core.rogue_effects')
local RogueGear = require(ROOT .. 'configs.rogue_gear')
local Equipment = require(ROOT .. 'scripts.core.rogue_equipment')
local BaseCfg            = require(ROOT .. 'configs.expedition')
local MetaUnlocks        = require(ROOT .. 'configs.meta_unlocks')
local Rarity             = require(ROOT .. 'configs.rarity')
local Weapons            = require(ROOT .. 'configs.weapons')
local WorldLaws          = require(ROOT .. 'configs.world_laws')
local LootAndContracts   = require(ROOT .. 'configs.loot_and_contracts')
local ArmorAndThrowables = require(ROOT .. 'configs.armor_and_throwables')
local GameBalance        = require(ROOT .. 'configs.game_balance')
local State              = require(ROOT .. 'scripts.core.state')
local Assets             = require(ROOT .. 'scripts.core.assets')
local Combat             = require(ROOT .. 'scripts.core.combat')
local Tuning             = require(ROOT .. 'scripts.core.tuning')
local HudBridge          = require(ROOT .. 'scripts.ui.hud_bridge')
local NoiseSystem        = require(ROOT .. 'scripts.core.noise_system')
local AttachmentAndClass = require(ROOT .. 'scripts.core.attachment_and_class')
local HeatSystem         = require(ROOT .. 'scripts.core.heat_system')
local Inventory          = require(ROOT .. 'scripts.core.inventory_system')
local PlatformStore      = require(ROOT .. 'scripts.meta.platform_store')

local WeaponSystem = {}

local STIM_SPEED = 45
local SKILL_SPEED = { adrenaline_rush = 35, cloak_smoke = 40 }

---重算移速：增益汇总后过软上限，负重类惩罚单独计，最后乘潜行与环境
---@param pdata table
function WeaponSystem.refresh_speed(pdata)
    if not pdata or pdata.downed or not pdata.hero or not pdata.hero:is_alive() then
        return
    end
    local now = y3.game.current_game_run_time()
    local base = GameBalance.PLAYER.base_move_speed

    local slot = pdata.weapons[pdata.active_slot]
    local wcfg = slot and Weapons.get(slot.weapon_id)
    local gun = wcfg and wcfg.move_speed_bonus or 0
    local gain = (RogueGear.passive(pdata,'speed') or 0) + math.max(0, gun) + Tuning.sum(pdata, 'move_add')
    local burden = math.min(0, gun)
    if pdata.perk_mods and pdata.perk_mods.ignore_heavy_slow then
        burden = 0
    end

    if pdata.boosters and pdata.boosters.adrenaline_shot then
        gain = gain + ArmorAndThrowables.CAMP_SHOP.boosters.adrenaline_shot.move_bonus
    end
    if now < (pdata.toxic_immune_end or 0) then
        gain = gain + STIM_SPEED
    end
    if now < (pdata.skill_buff_until or 0) then
        gain = gain + (SKILL_SPEED[pdata.skill_buff_id] or 0)
    end
    gain = gain + MetaUnlocks.talent_bonus(pdata.profile, 'mobility')

    if pdata.armor and pdata.armor.durability > 0 then
        local acfg = ArmorAndThrowables.get_armor(pdata.armor.id)
        burden = burden + (acfg.move_penalty or 0) * ((pdata.class_cfg and pdata.class_cfg.armor_slow_mult) or 1)
    end
    gain=gain+(RogueGear.armor(pdata,'move') or 0)
    if Inventory.has_cargo(pdata, 'gold') then
        burden = burden - base * 0.15
    end

    local speed = base * Tuning.cap('move', (base + gain) / base) + burden * Tuning.mult(pdata, 'heavy')
    if pdata.sneaking then
        speed = speed * ((pdata.class_cfg and pdata.class_cfg.stealth_speed_ratio) or 0.60)
    end
    speed = math.max(120, speed) * (pdata.env_speed or 1)
    pdata.hero:set_attr('移动速度', math.max(40, math.floor(speed)))
    WeaponSystem.sync_hero_attack(pdata)
end

---同步英雄原生攻击范围与攻击间隔，让 Y3 原生追击/A地板射程与当前枪械一致
---@param pdata table
function WeaponSystem.sync_hero_attack(pdata)
    if not pdata or not pdata.hero or not pdata.hero:is_alive() then
        return
    end
    local slot = pdata.weapons and pdata.weapons[pdata.active_slot]
    local wcfg = slot and Weapons.get(slot.weapon_id)
    if not wcfg then
        return
    end
    local eff = AttachmentAndClass.calc_effective_gun(pdata, slot, wcfg)
    pdata.hero:set_attr('攻击范围', math.max(150, math.floor(eff.range)))
    pdata.hero:set_attr('攻击间隔', 60.0 / math.max(30, eff.rpm))
end

---配对开关英雄原生「禁止普攻」状态（整备/换弹/停火/倒地/读条时禁止原生抬手）
---@param pdata table
---@param locked boolean
function WeaponSystem.set_attack_locked(pdata, locked)
    if not pdata or not pdata.hero or not pdata.hero:is_exist() then
        return
    end
    local want = locked == true
    if (pdata.attack_locked == true) == want then
        return
    end
    pdata.attack_locked = want
    if want then
        pdata.hero:add_state('禁止普攻')
    else
        pdata.hero:remove_state('禁止普攻')
    end
end

---为玩家装备指定枪械到主/副武器槽（支持保留预设配件 table）
---@param pdata table
---@param weapon_id string
---@param slot_idx integer? 默认优先空槽，否则替换当前槽
---@param grant_starter_ammo boolean?
---@param preset_attachments table?
---@return boolean
function WeaponSystem.equip(pdata, weapon_id, slot_idx, grant_starter_ammo, preset_attachments, unique_id)
    local wcfg = Weapons.get(weapon_id)
    if not wcfg then
        return false
    end

    local target_slot = slot_idx
    if not target_slot then
        if not pdata.weapons[2] or pdata.weapons[2].loan then
            target_slot = 2
        else
            target_slot = math.min(2, pdata.active_slot)
        end
    end

    local old = pdata.weapons[target_slot]
    if pdata.rogue and Equipment.count({attachments=preset_attachments}) > Equipment.limit({weapon_id=weapon_id, unique_id=unique_id}) then
        HudBridge.notify(pdata.player, '该武器的预装配件超出品质容量。')
        return false
    end
    if old and pdata.rogue and (old.loan or old.weapon_id == 'glock19') and Equipment.count(old) > 0 then
        HudBridge.notify(pdata.player, '请先迁移或拆下起始枪的配件。')
        return false
    end
    if old and not old.loan and old.weapon_id ~= 'glock19' then
        local prev = Weapons.get(old.weapon_id)
        if not Inventory.add_item(pdata, {
            kind = 'weapon', id = old.weapon_id, value = prev.value,
            slot = old, mod=old.mod, attachments = old.attachments, unique_id = old.unique_id,
        }) then
            return false
        end
    end
    pdata.weapons[target_slot] = {
        weapon_id   = weapon_id,
        mag         = wcfg.mag_size,
        attachments = preset_attachments, unique_id = unique_id,
    }
    pdata.active_slot = target_slot
    pdata.reloading   = false

    if grant_starter_ammo then
        local bonus=0
        if State.uses_cash() then
            bonus=ArmorAndThrowables.hideout_level('armory_bench', (pdata.profile or {}).armory_level).ammo_bonus
        end
        Inventory.add_ammo(pdata, wcfg.ammo_type,
            math.floor(LootAndContracts.AMMO[wcfg.ammo_type].pack_amount * 2 * (1 + bonus)))
    end

    WeaponSystem.refresh_speed(pdata)
    local unique = RogueGear.unique(unique_id)
    HudBridge.notify(pdata.player, string.format(
        '已装备槽位 %d：%s（%s | 弹匣 %d | 枪声半径 %d%s）',
        target_slot,
        Rarity.format(unique and unique.rarity or wcfg.rarity, unique and unique.name or wcfg.cn_name),
        wcfg.caliber_display,
        wcfg.mag_size,
        wcfg.noise_radius,
        wcfg.suppressed and ' · 消音' or ''
    ))
    return true
end

---在主副武器间快速切换（按键 Q）
---@param pdata table
---@param target_slot integer?
function WeaponSystem.switch_slot(pdata, target_slot)
    local next_slot = target_slot or (pdata.active_slot == 1 and 2 or 1)
    if not pdata.weapons[next_slot] then
        HudBridge.notify(pdata.player, '副武器槽为空，去搜索武器箱获取第二把枪吧。')
        return
    end
    pdata.active_slot = next_slot
    pdata.reloading   = false
    pdata.next_fire_time = y3.game.current_game_run_time() + GameBalance.PLAYER.swap_time * Tuning.mult(pdata, 'swap')
    WeaponSystem.refresh_speed(pdata)

    local wcfg = Weapons.get(pdata.weapons[next_slot].weapon_id)
    if wcfg then
        local unique = RogueGear.unique(pdata.weapons[next_slot].unique_id)
        HudBridge.notify(pdata.player, '切换武器 → ' .. Rarity.format(
            unique and unique.rarity or wcfg.rarity, unique and unique.name or wcfg.cn_name))
    end
end

---备弹数，备用手枪不限
---@return number
function WeaponSystem.reserve_of(pdata, slot, wcfg)
    return slot.unlimited and math.huge or pdata.ammo[wcfg.ammo_type] or 0
end

---主副武器都彻底没有子弹
local function out_of_ammo(pdata)
    for i = 1, 2 do
        local slot = pdata.weapons[i]
        if slot and (slot.mag > 0 or WeaponSystem.reserve_of(pdata, slot, Weapons.get(slot.weapon_id)) > 0) then
            return false
        end
    end
    return true
end

---拔出备用手枪。它不占主副武器槽，按 Q 随时换回。
local function draw_sidearm(pdata)
    local id = GameBalance.PLAYER.backup_sidearm
    pdata.weapons[3] = { weapon_id = id, mag = Weapons.get(id).mag_size, loan = true, unlimited = true }
    WeaponSystem.switch_slot(pdata, 3)
    HudBridge.notify(pdata.player, '|cFFFF9800主副武器都打空了，已拔出备用手枪（备弹不限）。找到子弹后按 Q 换回。|r')
end

---触发手动/自动换弹（按键 R）
---@param pdata table
function WeaponSystem.start_reload(pdata)
    if pdata.reloading or pdata.downed or not pdata.alive then
        return
    end
    local slot = pdata.weapons[pdata.active_slot]
    if not slot then
        return
    end
    local wcfg = Weapons.get(slot.weapon_id)
    if not wcfg then return end
    local eff = AttachmentAndClass.calc_effective_gun(pdata, slot, wcfg)
    if slot.mag >= eff.mag_size then
        return
    end
    if WeaponSystem.reserve_of(pdata, slot, wcfg) <= 0 then
        if out_of_ammo(pdata) then
            draw_sidearm(pdata)
            return
        end
        local now = y3.game.current_game_run_time()
        if (pdata.dry_until or 0) > now then return end
        pdata.dry_until = now + 4
        HudBridge.play_sfx_2d('dry_fire_click', pdata.player)
        HudBridge.notify(pdata.player, '|cFFFF6B6B备弹耗尽！请切换副武器、找弹药箱或向队友要弹药！|r')
        return
    end

    local now = y3.game.current_game_run_time()
    local other = eff.reload_time / wcfg.reload_time * ((pdata.perk_mods and pdata.perk_mods.reload_mult) or 1.0)
    if pdata.boosters and pdata.boosters.adrenaline_shot then
        other = other * ArmorAndThrowables.CAMP_SHOP.boosters.adrenaline_shot.reload_speed
    end
    local actual_reload = math.max(0.45, wcfg.reload_time * Tuning.final(pdata, 'reload', other))
    pdata.reloading     = true
    pdata.reload_finish = now + actual_reload
    HudBridge.play_sfx_3d(wcfg.sfx_reload, pdata.hero:get_point(), false, pdata.player_id)
    HudBridge.notify(pdata.player, string.format('换弹中（%.1f 秒）...', actual_reload))
end

---检查并完成换弹
---@param pdata table
---@param now number
local function update_reload(pdata, now)
    if not pdata.reloading or now < pdata.reload_finish then
        return
    end
    pdata.reloading = false
    local slot = pdata.weapons[pdata.active_slot]
    if not slot then
        return
    end
    local wcfg = Weapons.get(slot.weapon_id)
    if not wcfg then
        return
    end
    local eff = AttachmentAndClass.calc_effective_gun(pdata, slot, wcfg)
    local need = eff.mag_size - slot.mag
    local loaded = math.min(need, WeaponSystem.reserve_of(pdata, slot, wcfg))
    slot.mag = slot.mag + loaded
    if not slot.unlimited then
        pdata.ammo[wcfg.ammo_type] = pdata.ammo[wcfg.ammo_type] - loaded
    end
    HudBridge.play_sfx_2d('reload_done', pdata.player)
end

---一颗弹丸对一只感染者的伤害（护甲之前）
---@return number raw, number pen, boolean critical
local function roll_damage(pdata, zdata, wcfg, eff, dist)
    local now = y3.game.current_game_run_time()
    local mods = pdata.perk_mods
    local elite = zdata.cfg.is_special or zdata.cfg.is_boss
    local raw = eff.damage * mods.gun_dmg_mult

    if eff.affixes then
        for _, status in ipairs({'wet','burning','electrified'}) do
            if eff.affixes[status] and State.world:has_status(zdata.entity,status) then raw=raw*eff.affixes[status] end
        end
    end
    if eff.suppressed then
        raw = raw * mods.suppressed_dmg_mult * State.mutator_mult('suppressed_dmg_mult')
    end
    if wcfg.category == 'smg' or wcfg.category == 'shotgun' then
        raw = raw * State.mutator_mult('cqb_dmg_mult')
    end
    -- 霰弹贴脸 +20%
    if wcfg.category == 'shotgun' and dist <= 320 then
        raw = raw * 1.20
    end
    if elite then
        raw = raw * eff.special_mult * mods.special_dmg_mult
        local lab = BaseCfg.building(pdata.profile, 'lab')
        if lab then
            raw = raw * (1 + lab.bonus)
        end
    end
    -- 小队集火与弱点标定
    for _, mark in ipairs({ State.squad_focus or false, State.weakpoint_target or false }) do
        if mark and mark.unit == zdata.unit and now < mark.expire_at then
            raw = raw * (1 + mark.bonus)
        end
    end

    local pen = eff.armor_pen + mods.armor_pen_add + Tuning.sum(pdata, 'pen_add')
    if elite and eff.elite_pen then pen=pen+eff.elite_pen end
    if pdata.boosters.ap_ammo_kit then
        local kit = ArmorAndThrowables.CAMP_SHOP.boosters.ap_ammo_kit
        pen = pen + kit.armor_pen_add
        if elite then
            raw = raw * kit.special_mult
        end
    end

    -- 狙击/射手步枪远距额外 +10% 暴击
    local far = (wcfg.category == 'sniper' or wcfg.category == 'dmr') and dist >= 900
    local critical = math.random() < eff.crit_chance + mods.crit_chance_add + (far and 0.10 or 0)
    if critical then
        if elite and eff.weakness then raw=raw*eff.weakness end
        raw = raw * ((wcfg.crit_mult or 1.6) + mods.crit_mult_add)
    end
    return raw, math.min(0.95, pen), critical
end

---命中一只感染者：伤害 + 命中反馈
local function hit_zombie(pdata, zdata, wcfg, eff, dist, first_hit)
    local raw, pen, critical = roll_damage(pdata, zdata, wcfg, eff, dist)
    local armor = zdata.armor or 0
    local point = zdata.unit:get_point()
    Combat.hit_zombie(zdata, raw, {
        source = Combat.source_of(pdata), pen = pen, channel = 'bullet',
        attacker = pdata.hero, critical = critical, common_attack = true,
    })
    if first_hit and eff.on_hit then
        Combat.gun_effect(eff.on_hit, zdata, point, Combat.source_of(pdata), eff.damage / wcfg.damage * (eff.effect_scale or 1))
    end
    if first_hit and eff.chem then Combat.gun_effect(eff.chem,zdata,point,Combat.source_of(pdata),1) end
    if not zdata.unit:is_alive() and eff.affixes and eff.affixes.refund then
        local slot=pdata.weapons[pdata.active_slot]
        slot.mag=math.min(eff.mag_size,slot.mag+eff.affixes.refund)
    end
    if not zdata.unit:is_alive() and eff.kill then
        Effects.on_kill(eff.kill,point,Combat.source_of(pdata),math.random)
    end
    if eff.push and zdata.unit:is_alive() then
        State.world:shove(zdata.entity,pdata.hero:get_point():get_angle_with(point),eff.push,Combat.source_of(pdata))
    end
    if eff.split then
        local remaining = eff.split.split_count
        for _, other in ipairs(Combat.visible_zombies(point, eff.range, pdata.player, remaining + 1)) do
            if other ~= zdata then
                Combat.hit_zombie(other, raw * eff.split.split_ratio, {
                    source=Combat.source_of(pdata), pen=pen, channel='bullet', attacker=pdata.hero,
                })
                remaining = remaining - 1
                if remaining == 0 then break end
            end
        end
    end
    -- 重甲跳弹火花与叮当声，暴击清脆音，肉体血雾
    local ricochet = armor >= 15 and pen < 0.45
    HudBridge.spawn_vfx(ricochet and 'hit_armor_spark' or wcfg.vfx_hit, point,
        { scale = critical and 1.25 or 0.9, time = 0.35, minor = true })
    if ricochet then
        HudBridge.play_sfx_3d('hit_armor_ricochet', point, false, pdata.player_id)
    elseif critical then
        HudBridge.play_sfx_3d('hit_crit', point, false, pdata.player_id)
    end
end

---子弹的动能冲击：击退、撞墙、击碎脆甲、打爆油桶都由世界法则接手
local function impact(pdata, entity, wcfg, angle, dist, pellets)
    local caliber = WorldLaws.calibers[wcfg.ammo_type]
    local power = caliber.impact
    if caliber.close_range and dist > caliber.close_range then
        power = power * 0.3
    end
    State.world:touch(entity, 'kinetic', power, {
        source = Combat.source_of(pdata), angle = angle,
        push = (wcfg.knockback or 0) * (1 + 0.25 * (pellets - 1)),
        harmless = entity.living, -- 对活体的伤害已由 hit_zombie 结算
    })
end

local function is_prop(entity)
    return entity.team == 'prop'
end

---曳光弹表现（拥有【鎏金指挥官】时换成金色弹道）
local function spawn_tracer(pdata, origin, angle_deg, wcfg)
    local id = PlatformStore.has_sku(pdata.player, 'skin_gold_tracer') and Assets.id('projectiles', 'bullet_gold_tracer')
        or Assets.id('projectiles', wcfg.projectile_key)
    if not id then
        return
    end
    local speed = wcfg.bullet_speed or 2800
    local proj = y3.projectile.create({
        key    = id,
        target = origin,
        angle  = angle_deg,
        height = 95,
        time   = math.max(0.08, wcfg.range / speed),
        owner  = pdata.hero,
    })
    if proj then
        proj:mover_line({ angle = angle_deg, distance = wcfg.range, speed = speed })
    end
end

---枪声、枪口焰与警戒
local function report(pdata, origin, aim_deg, wcfg, eff)
    local hero = pdata.hero
    local muted = eff.suppressed and not wcfg.suppressed
    HudBridge.play_sfx_3d(muted and 'fire_asval_silenced' or wcfg.sfx_fire, origin, false, pdata.player_id)
    HudBridge.spawn_vfx(muted and 'muzzle_suppressed' or wcfg.vfx_muzzle, hero,
        { angle = aim_deg, time = 0.15, socket = 'muzzle' })
    HudBridge.spawn_vfx('shell_eject', hero, { angle = aim_deg + 90, time = 0.25, minor = true })

    local quiet = Tuning.final(pdata, 'noise', eff.noise_radius / wcfg.noise_radius * pdata.perk_mods.noise_mult)
    local radius = wcfg.noise_radius * quiet
    NoiseSystem.emit(origin, radius, false, pdata.player_id)
    HeatSystem.add_heat(origin, radius, false, Tuning.final(pdata, 'heat'))

    -- 未消音的枪口焰是一个小火源，会点着身边的可燃气
    if not eff.suppressed then
        local rad = math.rad(aim_deg)
        State.world:stimulate('thermal', origin:get_x() + math.cos(rad) * 60, origin:get_y() + math.sin(rad) * 60, 50,
            WorldLaws.calibers[wcfg.ammo_type].muzzle, { source = Combat.source_of(pdata), harmless = true })
    end
end

---@param aim table { point, zdata? , prop? }
local function fire_once(pdata, aim, wcfg, eff, slot, now, tick_dt)
    if slot.unique_id then Equipment.fired(slot, now) end
    local hero = pdata.hero
    local origin = hero:get_point()
    local aim_deg = origin:get_angle_with(aim.point)
    local aim_dist = origin:get_distance_with(aim.point)
    hero:set_facing(aim_deg, 0.05)
    if now >= (pdata.next_anim_time or 0) then
        pdata.next_anim_time = now + math.max(0.22, math.min(0.60, 60.0 / math.max(30, eff.rpm)))
        pcall(function()
            hero:play_animation('attack1', 1.2, 0, -1, false, true)
        end)
    end

    if math.random() >= pdata.perk_mods.free_shot_chance then
        slot.mag = slot.mag - 1
    end
    pdata.next_fire_time = math.max(now - tick_dt, pdata.next_fire_time) + 60.0 / math.max(30, eff.rpm)
    if slot.mag == 3 then
        HudBridge.play_sfx_2d('low_ammo_click', pdata.player)
    end

    local pellets, pierce = wcfg.pellets or 1, wcfg.pierce or 1
    local candidates = {}
    if aim.zdata and (pellets > 1 or pierce > 1) then
        for _, zdata in ipairs(Combat.visible_zombies(origin, eff.range, pdata.player, 24)) do
            local p = zdata.unit:get_point()
            candidates[#candidates + 1] = { zdata = zdata, angle = origin:get_angle_with(p), dist = origin:get_distance_with(p) }
        end
    end

    -- 逐弹丸结算伤害，冲击按目标合并成一次
    local struck, order = {}, {}
    local function land(zdata, angle, dist)
        local rec = struck[zdata]
        if not rec then
            rec = { angle = angle, dist = dist, pellets = 0 }
            struck[zdata] = rec
            order[#order + 1] = zdata
        end
        rec.pellets = rec.pellets + 1
        hit_zombie(pdata, zdata, wcfg, eff, dist, rec.pellets == 1)
    end
    local cone = pellets > 1 and 9.0 or 6.0
    for _ = 1, pellets do
        local ray = aim_deg + (math.random() * 2.0 - 1.0) * eff.spread_deg
        spawn_tracer(pdata, origin, ray, wcfg)
        if aim.zdata then
            local hits = 0
            for _, c in ipairs(candidates) do
                if hits < pierce and c.zdata.unit:is_alive() and math.abs((c.angle - ray + 180) % 360 - 180) <= cone then
                    land(c.zdata, ray, c.dist)
                    hits = hits + 1
                end
            end
            if hits == 0 and aim.zdata.unit:is_alive() then
                land(aim.zdata, ray, aim_dist)
            end
        end
    end
    for _, zdata in ipairs(order) do
        local rec = struck[zdata]
        if zdata.unit:is_alive() then
            impact(pdata, zdata.entity, wcfg, rec.angle, rec.dist, rec.pellets)
        end
    end

    -- 瞄准的物件，或者子弹途中擦到的物件
    local prop = aim.prop or State.world:raycast(origin:get_x(), origin:get_y(), aim.point:get_x(), aim.point:get_y(), is_prop)
    if prop and not prop.gone then
        impact(pdata, prop, wcfg, aim_deg, aim_dist, 1)
    end
    if wcfg.on_hit then
        Combat.apply_on_hit(wcfg.on_hit, aim.point, Combat.source_of(pdata),
            eff.damage * pdata.perk_mods.gun_dmg_mult / wcfg.damage)
    end

    report(pdata, origin, aim_deg, wcfg, eff)
    if slot.mag <= 0 then
        WeaponSystem.start_reload(pdata)
    end
end

---选目标：右键点选目标 > 个人标记的物件 > 个人集火 > 小队集火 > 视线内最近
---@return table? aim
local function acquire(pdata, range, now)
    local origin = pdata.hero:get_point()
    local function usable(unit)
        return unit and unit:is_alive() and unit:get_point():get_distance_with(origin) <= range
    end
    if pdata.attack_target then
        if not pdata.attack_target:is_alive() then
            pdata.attack_target = nil
        elseif usable(pdata.attack_target) then
            local z = State.zombies[pdata.attack_target:get_id()]
            if z then
                local pt = pdata.attack_target:get_point()
                if not State.world:occluded(origin:get_x(), origin:get_y(), pt:get_x(), pt:get_y()) then
                    return { point = pt, zdata = z }
                end
            end
        end
    end
    if now < (pdata.focus_until or 0) then
        local prop = pdata.focus_prop
        if prop and not prop.gone then
            local point = y3.point.create(prop.x, prop.y, 0)
            if point:get_distance_with(origin) <= range then
                return { point = point, prop = prop }
            end
        elseif usable(pdata.focus) then
            return { point = pdata.focus:get_point(), zdata = State.zombies[pdata.focus:get_id()] }
        end
    end
    local shared = State.squad_focus
    if shared and now < shared.expire_at and usable(shared.unit) and State.zombies[shared.unit:get_id()] then
        return { point = shared.unit:get_point(), zdata = State.zombies[shared.unit:get_id()] }
    end
    local zdata = Combat.visible_zombies(origin, range, pdata.player, 1)[1]
    return zdata and { point = zdata.unit:get_point(), zdata = zdata }
end

local IDLE_SCAN_SEC = 0.15 -- 视野里没有目标时的重新索敌间隔

local function is_hero_moving(pdata, here)
    local moved = pdata.last_move_pt and here:get_distance_with(pdata.last_move_pt) or 0
    local engine_moving = false
    if pdata.hero.is_moving then
        local ok, res = pcall(function() return pdata.hero:is_moving() end)
        engine_moving = ok and res == true
    end
    return engine_moving or moved >= 8, moved
end

local function update_shooter(pdata, now, dt)
    update_reload(pdata, now)

    -- 站定时长与移动状态检测（魔兽原生逻辑：纯移动绝不开火，停步/A地板遇敌/右键点怪才开火）
    local here = pdata.hero:get_point()
    local moving, moved = is_hero_moving(pdata, here)
    if not moving and moved < 8 then
        pdata.stand_still_sec = pdata.stand_still_sec + dt
        pdata.move_only = false
        if pdata.amove_point and here:get_distance_with(pdata.amove_point) <= 120 then
            pdata.amove_point = nil
        end
    else
        pdata.stand_still_sec = 0
    end
    pdata.last_move_pt = here

    local slot = pdata.weapons[pdata.active_slot]
    local wcfg = slot and Weapons.get(slot.weapon_id)
    local blocked = pdata.hold_fire or pdata.reloading or not wcfg or (slot.mag <= 0)
        or now < math.max(pdata.busy_until, pdata.pinned_until)
    WeaponSystem.set_attack_locked(pdata, blocked or pdata.move_only == true)

    -- 移动中：普通右键赶路直接停火；仅 A 地板或右键点怪追击进入射程时自动停步开火
    if moving then
        if pdata.move_only or (not pdata.amove_point and not pdata.attack_target) then
            return
        end
        if blocked then
            return
        end
        local eff = AttachmentAndClass.calc_effective_gun(pdata, slot, wcfg)
        local aim = acquire(pdata, eff.range, now)
        if not aim then
            return
        end
        pdata.hero:stop()
        if now >= pdata.next_fire_time then
            fire_once(pdata, aim, wcfg, eff, slot, now, dt)
        end
        return
    end

    for _ = 1, 2 do
        if pdata.hold_fire or pdata.reloading or now < math.max(pdata.busy_until, pdata.pinned_until, pdata.next_fire_time) then
            return
        end
        slot = pdata.weapons[pdata.active_slot]
        wcfg = slot and Weapons.get(slot.weapon_id)
        if not wcfg then
            return
        end
        if slot.mag <= 0 then
            WeaponSystem.start_reload(pdata)
            return
        end
        local eff = AttachmentAndClass.calc_effective_gun(pdata, slot, wcfg)
        local aim = acquire(pdata, eff.range, now)
        if not aim then
            -- A 地板清完眼前敌人后，自动继续向目标点推进
            if pdata.amove_point and here:get_distance_with(pdata.amove_point) > 120 then
                pdata.hero:attack_move(pdata.amove_point)
            elseif pdata.attack_target and pdata.attack_target:is_alive() then
                pdata.hero:attack_target(pdata.attack_target, 0)
            end
            pdata.next_fire_time = now + IDLE_SCAN_SEC
            return
        end
        fire_once(pdata, aim, wcfg, eff, slot, now, dt)
    end
end

local function find_pdata_by_hero(unit)
    if not unit then return nil end
    local uid = unit:get_id()
    for _, pdata in y3.util.sortPairs(State.players) do
        if pdata.hero and pdata.hero:get_id() == uid then
            return pdata
        end
    end
    return nil
end

local function on_unit_command(data)
    local pdata = find_pdata_by_hero(data and data.unit)
    if not pdata or not State.started or pdata.downed or not pdata.alive then
        return
    end
    local cmd = tostring(data.cmd_type or ''):lower()
    local target = data.target_unit
    local pt = data.point

    if target and State.zombies[target:get_id()] then
        -- 右键点怪 / 攻击目标：追击到射程内自动停步集火
        pdata.move_only = false
        pdata.amove_point = nil
        pdata.attack_target = target
    elseif cmd == '2' or cmd:find('attack_move', 1, true) or cmd:find('攻击移动', 1, true) then
        -- A 地板（攻击移动）：推进途中遇敌自动停下开火
        pdata.move_only = false
        pdata.attack_target = nil
        pdata.amove_point = pt
    elseif cmd == '1' or cmd:find('move', 1, true) or cmd:find('移动', 1, true) then
        -- 右键点空地：纯赶路，移动中绝不开火
        pdata.move_only = true
        pdata.attack_target = nil
        pdata.amove_point = nil
    elseif cmd == '4' or cmd == '5' or cmd:find('stop', 1, true) or cmd:find('hold', 1, true)
        or cmd:find('停止', 1, true) or cmd:find('保持', 1, true) then
        -- S 停止 / H 保持原位：立刻站定警戒开火
        pdata.move_only = false
        pdata.amove_point = nil
    end
end

function WeaponSystem.start()
    -- 拦截 Y3 引擎原生普攻默认伤害，统一由本模块按枪械/穿甲/暴击规则结算，避免双重扣血
    y3.game:event('单位-受到伤害前', function(_, data)
        if Combat.in_script_damage or not data or not data.is_normal_hit or not data.source_unit or not data.damage_instance then
            return
        end
        local pdata = find_pdata_by_hero(data.source_unit)
        if pdata then
            data.damage_instance:set_damage(0)
        end
    end)

    -- 监听魔兽原生移动 / 停止 / 点怪 / A 地板命令
    y3.game:event('单位-接收命令', function(_, data)
        on_unit_command(data)
    end)

    for _, pdata in ipairs(State.get_active_players()) do
        WeaponSystem.sync_hero_attack(pdata)
        WeaponSystem.set_attack_locked(pdata, false)
    end

    local dt = GameBalance.TICKS.weapon_loop_sec
    y3.ltimer.loop(dt, function()
        if not State.started or State.ended then
            return
        end
        local now = y3.game.current_game_run_time()
        for _, pdata in ipairs(State.get_active_players()) do
            if not pdata.downed then
                update_shooter(pdata, now, dt)
            else
                WeaponSystem.set_attack_locked(pdata, true)
            end
        end
    end)
end

function WeaponSystem.equip_bag(p, index)
    local item = p.bag[index]
    if not item or item.kind ~= 'weapon' or item.owner_pid ~= p.player_id then
        HudBridge.notify(p.player, '请选择自己背包内的枪械。')
        return
    end
    table.remove(p.bag, index)
    -- 备用枪位会在断弹时重建，不能把背包里的正式武器装到该位置。
    local target=p.active_slot
    if p.rogue and target==3 then target=2 end
    if not WeaponSystem.equip(p, item.id, target, false, item.attachments, item.unique_id) then
        table.insert(p.bag, index, item)
    else
        if item.slot then p.weapons[p.active_slot] = item.slot end
        p.weapons[p.active_slot].mod=item.mod or p.weapons[p.active_slot].mod
        WeaponSystem.refresh_speed(p)
    end
end

---空格：标记鼠标附近的感染者（全队增伤集火），或标记街边物件（只有自己打它）
function WeaponSystem.focus_mouse(p)
    local pt = p.player:get_mouse_pos()
    local now = y3.game.current_game_run_time()
    local best, best_dist = nil, 360
    State.world:each_entity(pt:get_x(), pt:get_y(), 360, function(e, dist)
        if (e.zdata and e.zdata.unit:is_alive() or e.team == 'prop') and dist < best_dist then
            best, best_dist = e, dist
        end
    end)
    if not best then
        HudBridge.notify(p.player, '鼠标附近没有目标。')
        return
    end
    p.focus_until, p.hold_fire, p.next_fire_time = now + 6, false, now
    if best.team == 'prop' then
        p.focus, p.focus_prop = nil, best
        HudBridge.notify(p.player, '瞄准 ' .. best.label .. '。')
        return
    end
    p.focus, p.focus_prop = best.zdata.unit, nil
    State.squad_focus = { unit = p.focus, expire_at = now + 6, bonus = 0.10 }
    HudBridge.spawn_vfx('vfx_focus_mark', p.focus, { scale = 1.1, time = 6.0 })
    HudBridge.broadcast(string.format('|cFFFACC15【小队集火】%s 标记了目标！6秒内全队优先射击且增伤 +10%%！|r', HudBridge.display_name(p)))
end

Equipment.on_change = WeaponSystem.refresh_speed
return WeaponSystem
