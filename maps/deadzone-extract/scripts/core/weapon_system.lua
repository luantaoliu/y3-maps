--[[
    写实枪械射击、弹匣换弹、散射穿透与独立视听反馈系统（v1.4）
    ================================================================
    v1.4 核心升级：
    1. 修复 20Hz 循环对 >600 RPM 枪械的射速截断（累加器单 tick 最多连发 2 发，精确还原 Vector 1080 / M134 1150 RPM）。
    2. 消除双重护甲减伤：Lua 完成 Zombies.apply_armor(raw, zdata.armor, pen) 后统一施加 type='真实' 并开启 text_type 原生飘字！
    3. 实装武器类别特性（霰弹贴脸 +20%、机枪架枪稳态、狙击远距 +10% 暴击）、全队共享 SPACE 集火 (+10%) 与神枪手弱点标定 (+25%)。
    4. 实装护甲移速惩罚、生化强心剂加速、潜行/技能移速统一刷新，鎏金曳光弹道，以及低弹匣/换弹完成/暴击/跳弹音效。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local EditorIDs          = require(ROOT .. 'configs.editor_ids')
local Rarity             = require(ROOT .. 'configs.rarity')
local Weapons            = require(ROOT .. 'configs.weapons')
local Zombies            = require(ROOT .. 'configs.zombies')
local LootAndContracts   = require(ROOT .. 'configs.loot_and_contracts')
local ArmorAndThrowables = require(ROOT .. 'configs.armor_and_throwables')
local GameBalance        = require(ROOT .. 'configs.game_balance')
local State              = require(ROOT .. 'scripts.core.state')
local HudBridge          = require(ROOT .. 'scripts.ui.hud_bridge')
local NoiseSystem        = require(ROOT .. 'scripts.core.noise_system')
local AttachmentAndClass = require(ROOT .. 'scripts.core.attachment_and_class')
local HeatSystem         = require(ROOT .. 'scripts.core.heat_system')
local Inventory          = require(ROOT .. 'scripts.core.inventory_system')
local PlatformStore      = require(ROOT .. 'scripts.meta.platform_store')

local WeaponSystem = {}

---同步英雄因持枪重量、护甲负重、天赋、强心剂、技能与潜行导致的移速变化
---@param pdata table
function WeaponSystem.refresh_speed(pdata)
    if not pdata or pdata.downed then return end
    local slot = pdata.weapons[pdata.active_slot]
    local bonus = 0
    if slot then
        local wcfg = Weapons.get(slot.weapon_id)
        if wcfg then
            bonus = wcfg.move_speed_bonus or 0
        end
    end
    if pdata.hero and pdata.hero:is_alive() then
        local now = y3.game.current_game_run_time()
        local adr = (pdata.boosters and pdata.boosters.adrenaline_shot) and (ArmorAndThrowables.CAMP_SHOP.boosters.adrenaline_shot.move_bonus or 0) or 0
        if bonus < 0 and pdata.perk_mods and pdata.perk_mods.ignore_heavy_slow then
            bonus = 0
        end
        -- 护甲负重移速修正（防化重盾手惩罚减半）
        local armor_pen = 0
        if pdata.armor and pdata.armor.durability > 0 then
            local acfg = ArmorAndThrowables.get_armor(pdata.armor.id)
            if acfg and (acfg.move_penalty or 0) < 0 then
                local slow_mult = (pdata.class_cfg and pdata.class_cfg.armor_slow_mult) or 1.0
                armor_pen = acfg.move_penalty * slow_mult
            end
        end
        -- 图 3 生化抗毒强心剂加速 (+45)
        local stim_bonus = (now < (pdata.toxic_immune_end or 0)) and 45 or 0
        -- 角色主动技加速（突击尖兵 +35 / 暗影斥候 +40）
        local skill_bonus = 0
        if now < (pdata.skill_buff_until or 0) then
            if pdata.skill_buff_id == 'adrenaline_rush' then
                skill_bonus = 35
            elseif pdata.skill_buff_id == 'cloak_smoke' then
                skill_bonus = 40
            end
        end

        local talent = (pdata.profile and pdata.profile.talents and pdata.profile.talents.mobility or 0) * 5
        local speed = GameBalance.PLAYER.base_move_speed + bonus + armor_pen + adr + stim_bonus + skill_bonus + talent
        if pdata.sneaking then
            local sneak_ratio = (pdata.class_cfg and pdata.class_cfg.stealth_speed_ratio) or 0.60
            speed = speed * sneak_ratio
        end
        if Inventory.has_cargo(pdata, 'gold') then speed = speed * 0.85 end
        pdata.hero:set_attr('移动速度', math.max(120, math.floor(speed)))
    end
end

---为玩家装备指定枪械到主/副武器槽（支持保留预设配件 table）
---@param pdata table
---@param weapon_id string
---@param slot_idx integer? 默认优先空槽，否则替换当前槽
---@param grant_starter_ammo boolean?
---@param preset_attachments table?
---@return boolean
function WeaponSystem.equip(pdata, weapon_id, slot_idx, grant_starter_ammo, preset_attachments)
    local wcfg = Weapons.get(weapon_id)
    if not wcfg then
        return false
    end

    local target_slot = slot_idx
    if not target_slot then
        if not pdata.weapons[2] or pdata.weapons[2].loan then
            target_slot = 2
        else
            target_slot = pdata.active_slot
        end
    end

    local old = pdata.weapons[target_slot]
    if old and not old.loan and old.weapon_id ~= 'glock19' then
        local prev = Weapons.get(old.weapon_id)
        if not Inventory.add_item(pdata, {
            kind = 'weapon', id = old.weapon_id, value = prev.value,
            slot = old, attachments = old.attachments,
        }) then
            return false
        end
    end
    pdata.weapons[target_slot] = {
        weapon_id   = weapon_id,
        mag         = wcfg.mag_size,
        attachments = preset_attachments,
    }
    pdata.active_slot = target_slot
    pdata.reloading   = false

    if grant_starter_ammo then
        local acfg = LootAndContracts.AMMO[wcfg.ammo_type]
        if acfg then
            local cur = pdata.ammo[wcfg.ammo_type] or 0
            pdata.ammo[wcfg.ammo_type] = math.min(acfg.max_carry, cur + acfg.pack_amount * 2)
        end
    end

    WeaponSystem.refresh_speed(pdata)
    HudBridge.notify(pdata.player, string.format(
        '已装备槽位 %d：%s（%s | 弹匣 %d | 枪声半径 %d%s）',
        target_slot,
        Rarity.format(wcfg.rarity, wcfg.cn_name),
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
    WeaponSystem.refresh_speed(pdata)

    local wcfg = Weapons.get(pdata.weapons[next_slot].weapon_id)
    if wcfg then
        HudBridge.notify(pdata.player, '切换武器 → ' .. Rarity.format(wcfg.rarity, wcfg.cn_name))
    end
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
    local reserve = pdata.ammo[wcfg.ammo_type] or 0
    if reserve <= 0 then
        local now = y3.game.current_game_run_time()
        if (pdata.dry_until or 0) > now then return end
        pdata.dry_until = now + 4
        HudBridge.play_sfx_2d('dry_fire_click', pdata.player)
        HudBridge.notify(pdata.player, '|cFFFF6B6B备弹耗尽！请切换副武器、找弹药箱或向队友要弹药！|r')
        return
    end

    local now = y3.game.current_game_run_time()
    local reload_mult = (pdata.boosters and pdata.boosters.adrenaline_shot) and ArmorAndThrowables.CAMP_SHOP.boosters.adrenaline_shot.reload_speed or 1.0
    local perk_reload = (pdata.perk_mods and pdata.perk_mods.reload_mult) or 1.0
    local actual_reload = math.max(0.45, eff.reload_time * reload_mult * perk_reload)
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
    local reserve = pdata.ammo[wcfg.ammo_type] or 0
    local loaded = math.min(need, reserve)
    slot.mag = slot.mag + loaded
    pdata.ammo[wcfg.ammo_type] = reserve - loaded
    HudBridge.play_sfx_2d('reload_done', pdata.player)
end

---对单只丧尸施加子弹伤害、护甲穿透、暴击、类别特性、团队标记增伤、AOE 溅射与击退
---@param attacker Unit
---@param target Unit
---@param wcfg table
---@param eff table 叠加配件与职业后的实时属性
---@param fire_angle_deg number
---@param shot_dist number
local function apply_bullet_hit(attacker, target, wcfg, eff, fire_angle_deg, shot_dist)
    if not target or not target:is_alive() then
        return
    end
    local now = y3.game.current_game_run_time()
    local zdata = State.zombies[target:get_id()]
    local armor = (zdata and (zdata.armor or (zdata.cfg and zdata.cfg.armor))) or 0

    local pdata = State.get_player_by_unit(attacker)
    local pmods = pdata and pdata.perk_mods or nil
    local raw = eff.damage * ((pmods and pmods.gun_dmg_mult) or 1.0)

    -- 消音武器强化 & 暴雨断电词缀
    if eff.suppressed then
        raw = raw * ((pmods and pmods.suppressed_dmg_mult) or 1.0)
        if State.active_mutators and State.active_mutators.storm_blackout then
            raw = raw * 1.15
        end
    end
    -- 猎手暗影词缀：冲锋枪/霰弹枪伤害 +15%
    if State.active_mutators and State.active_mutators.shadow_hunters and (wcfg.category == 'smg' or wcfg.category == 'shotgun') then
        raw = raw * 1.15
    end
    -- 武器类别战术特性：霰弹贴脸 <= 320 +20% 伤害
    if wcfg.category == 'shotgun' and shot_dist <= 320 then
        raw = raw * 1.20
    end
    -- 基地实验室对特感/暴君 +8%
    if pdata and pdata.profile and pdata.profile.base and pdata.profile.base.lab and zdata and zdata.cfg and (zdata.cfg.is_special or zdata.cfg.is_boss) then
        raw = raw * 1.08
    end
    -- 全队共享 SPACE 集火标记 (+10%) & 神枪手激光弱点标定 (+25%)
    if State.squad_focus and State.squad_focus.unit == target and now < State.squad_focus.expire_at then
        raw = raw * (1.0 + (State.squad_focus.bonus or 0.10))
    end
    if State.weakpoint_target and State.weakpoint_target.unit == target and now < State.weakpoint_target.expire_at then
        raw = raw * (1.0 + (State.weakpoint_target.bonus or 0.25))
    end

    -- 暴击判定（狙击/射手 >= 900 远距额外 +10% 暴击）
    local dist_crit = ((wcfg.category == 'sniper' or wcfg.category == 'dmr') and shot_dist >= 900) and 0.10 or 0.0
    local crit_chance = eff.crit_chance + dist_crit + ((pmods and pmods.crit_chance_add) or 0)
    local crit_mult   = (wcfg.crit_mult or 1.6) + ((pmods and pmods.crit_mult_add) or 0)
    local is_crit = math.random() < crit_chance
    if is_crit then
        raw = raw * crit_mult
    end

    -- 商城穿甲钨芯弹盒 + 肉鸽强化 + 配件/热成像对特感与 Boss 增伤
    local pen = eff.armor_pen + ((pmods and pmods.armor_pen_add) or 0)
    if zdata and zdata.cfg and (zdata.cfg.is_special or zdata.cfg.is_boss) then
        raw = raw * (eff.special_mult or 1.0) * ((pmods and pmods.special_dmg_mult) or 1.0)
    end
    if pdata and pdata.boosters and pdata.boosters.ap_ammo_kit then
        local bcfg = ArmorAndThrowables.CAMP_SHOP.boosters.ap_ammo_kit
        pen = math.min(0.95, pen + (bcfg.armor_pen_add or 0.15))
        if zdata and zdata.cfg and (zdata.cfg.is_special or zdata.cfg.is_boss) then
            raw = raw * (bcfg.special_mult or 1.20)
        end
    end

    local final_dmg = Zombies.apply_armor(raw, armor, math.min(0.95, pen))
    if zdata and wcfg.aoe_radius and wcfg.aoe_radius >= 250 then
        zdata.last_hit_explosive = now
    end

    -- 统一采用 type='真实' 跳过引擎二次物防减伤，同时启用原生伤害飘字！
    attacker:damage({
        target        = target,
        type          = '真实',
        damage        = final_dmg,
        text_type     = is_crit and '真实伤害' or '物理伤害',
        common_attack = true,
        critical      = is_crit,
        no_miss       = true,
    })

    -- 支持 M32A1 榴弹发射器 & M2 喷火器的真实范围溅射伤害
    if wcfg.aoe_radius and wcfg.aoe_radius > 0 and pdata then
        local hit_pt = target:get_point()
        local splash_targets = y3.selector.create():in_range(hit_pt, wcfg.aoe_radius):is_enemy(pdata.player):pick()
        for _, sp_e in ipairs(splash_targets) do
            if sp_e ~= target and sp_e:is_alive() then
                local sz = State.zombies[sp_e:get_id()]
                local sarm = (sz and (sz.armor or (sz.cfg and sz.cfg.armor))) or 0
                if sz and wcfg.aoe_radius >= 250 then sz.last_hit_explosive = now end
                local sdmg = Zombies.apply_armor(raw * 0.72, sarm, math.min(0.95, pen))
                attacker:damage({ target = sp_e, type = '真实', damage = sdmg, text_type = '物理伤害', no_miss = true })
            end
        end
    end

    -- 命中视听区分：重甲跳弹火花+叮当音，暴击清脆音，肉体血雾
    local is_ricochet = (armor >= 15 and pen < 0.45)
    local hit_vfx = is_ricochet and 'hit_armor_spark' or wcfg.vfx_hit
    local hit_pt = target:get_point()
    HudBridge.spawn_vfx(hit_vfx, hit_pt, { scale = is_crit and 1.25 or 0.9, time = 0.35, minor = true })
    if is_ricochet then
        HudBridge.play_sfx_3d('hit_armor_ricochet', hit_pt, false, pdata and pdata.player_id)
    elseif is_crit then
        HudBridge.play_sfx_3d('hit_crit', hit_pt, false, pdata and pdata.player_id)
    end

    -- 霰弹/重狙击退效果（对 Boss 减半再减半）
    local kb = wcfg.knockback or 0
    if kb > 0 and target:is_alive() then
        if zdata and zdata.cfg and zdata.cfg.is_boss then
            kb = kb * 0.25
        end
        local rad = math.rad(fire_angle_deg)
        local tpt = target:get_point()
        local pushed = y3.point.create(
            tpt:get_x() + math.cos(rad) * kb,
            tpt:get_y() + math.sin(rad) * kb,
            0
        )
        target:set_point(pushed)
    end
end

---生成曳光弹可视化投射物（拥有【鎏金指挥官】自动切换金色曳光弹道！）
---@param pdata table
---@param owner Unit
---@param origin Point
---@param angle_deg number
---@param wcfg table
local function spawn_tracer_visual(pdata, owner, origin, angle_deg, wcfg)
    local pkey = wcfg.projectile_key
    if pdata and pdata.player and PlatformStore.has_sku(pdata.player, 'skin_gold_tracer') and EditorIDs.projectiles.bullet_gold_tracer > 0 then
        pkey = 'bullet_gold_tracer'
    end
    local proj_key = EditorIDs.projectiles[pkey]
    if not proj_key or proj_key <= 0 then
        return
    end
    local flight_time = math.max(0.08, wcfg.range / (wcfg.bullet_speed or 2800))
    local proj = y3.projectile.create({
        key    = proj_key,
        target = origin,
        angle  = angle_deg,
        height = 95,
        time   = flight_time,
        owner  = owner,
    })
    if proj then
        proj:mover_line({
            angle    = angle_deg,
            distance = wcfg.range,
            speed    = wcfg.bullet_speed or 2800,
        })
    end
end

---执行单次开火（支持霰弹多弹丸、狙击/机枪贯穿、高射速累加器、分源 3D 音效与特效）
---@param pdata table
---@param target Unit
---@param wcfg table
---@param eff table
---@param slot table
---@param now number
---@param tick_dt number
local function fire_once(pdata, target, wcfg, eff, slot, now, tick_dt)
    local hero = pdata.hero
    local origin = hero:get_point()
    local target_pt = target:get_point()
    local aim_deg = origin:get_angle_with(target_pt)
    local shot_dist = origin:get_distance_with(target_pt)

    hero:set_facing(aim_deg, 0.05)

    -- 扣弹（受【弹药回收专家】免消耗概率加成）& 累加器精确推进下一发时间（不再截断高 RPM！）
    local free_chance = (pdata.perk_mods and pdata.perk_mods.free_shot_chance) or 0
    if math.random() >= free_chance then
        slot.mag = slot.mag - 1
    end
    local iv = 60.0 / math.max(30, eff.rpm or wcfg.rpm)
    local base_t = math.max(now - tick_dt, pdata.next_fire_time or now)
    pdata.next_fire_time = base_t + iv

    -- 低弹匣预警（剩 3 发时清脆提示音）
    if slot.mag == 3 then
        HudBridge.play_sfx_2d('low_ammo_click', pdata.player)
    end

    -- 1. 专属 3D 枪击音效（按玩家分源节流，装消音器自动切微声！）
    local fire_sfx = (eff.suppressed and not wcfg.suppressed) and 'fire_asval_silenced' or wcfg.sfx_fire
    HudBridge.play_sfx_3d(fire_sfx, origin, false, pdata.player_id)

    -- 2. 专属枪口火焰 + 抛壳特效
    local muzzle_vfx = (eff.suppressed and not wcfg.suppressed) and 'muzzle_suppressed' or wcfg.vfx_muzzle
    HudBridge.spawn_vfx(muzzle_vfx, hero, { angle = aim_deg, time = 0.15, socket = 'weapon' })
    HudBridge.spawn_vfx('shell_eject', hero, { angle = aim_deg + 90, time = 0.25, minor = true })

    -- 3. 按弹丸数与贯穿数结算伤害
    local pellets = wcfg.pellets or 1
    local pierce  = wcfg.pierce or 1
    local spread  = eff.spread_deg

    local candidates = nil
    if pellets > 1 or pierce > 1 then
        candidates = y3.selector.create()
            :in_range(origin, eff.range)
            :is_enemy(pdata.player)
            :sort_type('由近到远')
            :pick()
    end

    for _ = 1, pellets do
        local jitter = (math.random() * 2.0 - 1.0) * spread
        local ray_deg = aim_deg + jitter
        spawn_tracer_visual(pdata, hero, origin, ray_deg, wcfg)

        if pellets == 1 and pierce == 1 then
            apply_bullet_hit(hero, target, wcfg, eff, ray_deg, shot_dist)
        else
            local hit_cone = (pellets > 1) and 9.0 or 6.0
            local hits = 0
            for _, enemy in ipairs(candidates or {}) do
                if enemy:is_alive() then
                    local ept = enemy:get_point()
                    local ang = origin:get_angle_with(ept)
                    local diff = math.abs(((ang - ray_deg + 180) % 360) - 180)
                    if diff <= hit_cone then
                        apply_bullet_hit(hero, enemy, wcfg, eff, ray_deg, origin:get_distance_with(ept))
                        hits = hits + 1
                        if hits >= pierce then
                            break
                        end
                    end
                end
            end
            if hits == 0 and target:is_alive() then
                apply_bullet_hit(hero, target, wcfg, eff, ray_deg, shot_dist)
            end
        end
    end

    -- 4. 发射声音波纹并累加街区声音警戒度
    local noise_mult = (pdata.perk_mods and pdata.perk_mods.noise_mult) or 1.0
    local actual_noise = eff.noise_radius * noise_mult
    NoiseSystem.emit(origin, actual_noise, false)
    HeatSystem.add_heat(origin, actual_noise, (wcfg.aoe_radius and wcfg.aoe_radius >= 280), eff.suppressed)

    -- 5. 打空弹匣自动触发换弹
    if slot.mag <= 0 then
        WeaponSystem.start_reload(pdata)
    end
end

---启动 20Hz 自动锁敌开火主循环（带高 RPM 累加器与机枪架枪站定检测）
function WeaponSystem.start()
    local dt = GameBalance.TICKS.weapon_loop_sec
    y3.ltimer.loop(dt, function()
        if not State.started or State.ended then
            return
        end
        local now = y3.game.current_game_run_time()

        for _, pdata in y3.util.sortPairs(State.players) do
            if pdata.alive and not pdata.downed and not pdata.extracted and pdata.hero and pdata.hero:is_alive() then
                update_reload(pdata, now)

                -- 记录站定时间（供轻/重机枪架枪稳态特性）
                local cur_pt = pdata.hero:get_point()
                if pdata.last_move_pt and cur_pt:get_distance_with(pdata.last_move_pt) < 8 then
                    pdata.stand_still_sec = (pdata.stand_still_sec or 0) + dt
                else
                    pdata.stand_still_sec = 0
                end
                pdata.last_move_pt = cur_pt

                local shots = 0
                while shots < 2 do
                    local can_shoot = not pdata.hold_fire and (not pdata.reloading)
                        and (now >= (pdata.busy_until or 0))
                        and (now >= (pdata.pinned_until or 0))
                        and (now >= (pdata.next_fire_time or 0))
                    if not can_shoot then break end

                    local slot = pdata.weapons[pdata.active_slot]
                    local wcfg = slot and Weapons.get(slot.weapon_id)
                    if not wcfg then break end
                    if slot.mag <= 0 then
                        WeaponSystem.start_reload(pdata)
                        break
                    end

                    local eff = AttachmentAndClass.calc_effective_gun(pdata, slot, wcfg)
                    local target_u = nil
                    -- 优先顺序：个人集火 > 团队共享集火 > 射程内最近目标
                    local focus = pdata.focus
                    if focus and now < (pdata.focus_until or 0) and focus:is_alive()
                        and focus:get_point():get_distance_with(cur_pt) <= eff.range then
                        target_u = focus
                    elseif State.squad_focus and State.squad_focus.unit and now < State.squad_focus.expire_at
                        and State.squad_focus.unit:is_alive()
                        and State.squad_focus.unit:get_point():get_distance_with(cur_pt) <= eff.range then
                        target_u = State.squad_focus.unit
                    else
                        local enemies = y3.selector.create()
                            :in_range(cur_pt, eff.range)
                            :is_enemy(pdata.player)
                            :sort_type('由近到远')
                            :count(1)
                            :pick()
                        if enemies and enemies[1] and enemies[1]:is_alive() then
                            target_u = enemies[1]
                        end
                    end

                    if not target_u then
                        break
                    end
                    fire_once(pdata, target_u, wcfg, eff, slot, now, dt)
                    shots = shots + 1
                end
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
    if not WeaponSystem.equip(p, item.id, p.active_slot, false, item.attachments) then
        table.insert(p.bag, index, item)
    elseif item.slot then
        p.weapons[p.active_slot] = item.slot
        WeaponSystem.refresh_speed(p)
    end
end

---按 SPACE 标记鼠标附近目标为【全队共享集火目标】（6 秒内全队伤害 +10%）
function WeaponSystem.focus_mouse(p)
    local pt = p.player:get_mouse_pos()
    local closest, dist = nil, 360
    for _, z in y3.util.sortPairs(State.zombies) do
        if z.unit:is_alive() then
            local d = z.unit:get_point():get_distance_with(pt)
            if d < dist then closest, dist = z.unit, d end
        end
    end
    if not closest then HudBridge.notify(p.player, '鼠标附近没有目标。') return end
    local now = y3.game.current_game_run_time()
    p.focus, p.focus_until, p.hold_fire = closest, now + 6, false
    State.squad_focus = { unit = closest, expire_at = now + 6, bonus = 0.10 }
    HudBridge.spawn_vfx('vfx_focus_mark', closest, { scale = 1.1, time = 6.0 })
    HudBridge.broadcast(string.format('|cFFFACC15【小队集火】%s 标记了目标！6秒内全队优先射击且增伤 +10%%！|r', HudBridge.display_name(p)))
end

return WeaponSystem
