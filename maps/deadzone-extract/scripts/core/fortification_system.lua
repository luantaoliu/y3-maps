--[[
    阵地工事与自动炮台系统（Fortification System v1.4）
    ================================================================
    v1.4 核心升级：
    1. 炮台累加器修复 10Hz 对加特林（900 RPM）的射速截断，并接入炮台大师 [C] 火控超频（+50% 射速免耗弹）。
    2. 消除双甲：炮台/陷阱伤害统一 Lua 算穿甲后走 type='真实' + text_type 原生飘字。
    3. 实装铁丝网 45% 真实减速、EMP 震荡干扰塔周期减速与打断特感、工事焊修套件（repair_kit）无 CD 瞬修。
    4. 地雷/高爆汽油桶陷阱接入重装爆破手/爆破专家爆炸增伤与 HeatSystem。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local EditorIDs          = require(ROOT .. 'configs.editor_ids')
local Rarity             = require(ROOT .. 'configs.rarity')
local Fortifications     = require(ROOT .. 'configs.fortifications')
local Zombies            = require(ROOT .. 'configs.zombies')
local LootAndContracts   = require(ROOT .. 'configs.loot_and_contracts')
local ArmorAndThrowables = require(ROOT .. 'configs.armor_and_throwables')
local State              = require(ROOT .. 'scripts.core.state')
local EventBus           = require(ROOT .. 'scripts.core.event_bus')
local HudBridge          = require(ROOT .. 'scripts.ui.hud_bridge')
local NoiseSystem        = require(ROOT .. 'scripts.core.noise_system')
local HeatSystem         = require(ROOT .. 'scripts.core.heat_system')
local InventorySystem    = require(ROOT .. 'scripts.core.inventory_system')
local MapMechanics       = require(ROOT .. 'scripts.core.map_mechanics')
local PlatformStore      = require(ROOT .. 'scripts.meta.platform_store')
local ThrowableSystem    = require(ROOT .. 'scripts.core.throwable_system')

local FortificationSystem = {}

---在指定地面坐标部署背包中的工事（支持 G 键快捷部署与 -deploy <fort_id> 定向部署）
---@param pdata table
---@param target_point Point? 传 nil 时默认放在英雄正前方 180 处
---@param fort_id string? 不传则自动部署背包里第一件工事
---@return boolean
function FortificationSystem.deploy_at_point(pdata, target_point, fort_id)
    if not pdata.alive or pdata.downed or pdata.extracted then
        return false
    end
    local fcfg, item = InventorySystem.find_fort(pdata, fort_id)
    local ext = State.extraction
    local free = not fort_id and ext.active and ext.stage == 'hold' and ext.emergency and ext.emergency[pdata.player_id]
    if free then fcfg = Fortifications.get('wall_riot') end
    if not fcfg then
        HudBridge.notify(pdata.player, '背包里没有可部署的工事（炮台/防护墙/地雷/EMP塔）。')
        return false
    end

    local unit_key = EditorIDs.units[fcfg.unit_id_key]
    if not unit_key or unit_key <= 0 then
        HudBridge.notify(pdata.player, '工事物编 ID 尚未配置。')
        return false
    end

    local hpt = pdata.hero:get_point()
    local face = pdata.hero:get_facing() or 0
    local place_pt = target_point
    if not place_pt then
        local rad = math.rad(face)
        place_pt = y3.point.create(hpt:get_x() + math.cos(rad) * 180, hpt:get_y() + math.sin(rad) * 180, 0)
    else
        face = hpt:get_angle_with(place_pt)
    end

    local now = y3.game.current_game_run_time()
    pdata.busy_until  = now + fcfg.deploy_time
    pdata.busy_action = 'deploy'
    HudBridge.notify(pdata.player, string.format('正在架设 %s（%.1f 秒）...', Rarity.format(fcfg.rarity, fcfg.name), fcfg.deploy_time))

    y3.ltimer.wait(fcfg.deploy_time, function()
        if not State.ready(pdata) or pdata.busy_action ~= 'deploy' then return end
        local pos
        for i, entry in ipairs(pdata.bag) do
            if entry == item then pos = i break end
        end
        if free and (not ext.active or ext.stage ~= 'hold' or not ext.emergency or not ext.emergency[pdata.player_id]) then return end
        if (not free and not pos) or pdata.hero:get_point():get_distance_with(place_pt) > 500 then
            HudBridge.notify(pdata.player, '部署已中断，工事未消耗。')
            return
        end
        local u = y3.unit.create_unit(pdata.player, unit_key, place_pt, face)
        if not u then return end
        if free then ext.emergency[pdata.player_id] = nil else table.remove(pdata.bag, pos) end

        -- 商城加强道具 + 局内三选一 + 永久天赋 + 角色【阵地工兵/炮台大师】耐久/火力加成
        local plated = pdata.boosters and pdata.boosters.fort_plating_kit
        local bcfg = plated and ArmorAndThrowables.CAMP_SHOP.boosters.fort_plating_kit or nil
        local pmods = pdata.perk_mods or {}
        local eng_hp_mult = (pdata.class_cfg and pdata.class_cfg.fort_hp_mult) or 1.0
        local final_hp   = math.floor(fcfg.max_hp * (bcfg and bcfg.fort_hp_mult or 1.0) * (pmods.fort_hp_mult or 1.0) * eng_hp_mult)
        local final_ammo = math.floor((fcfg.max_ammo or 0) * (bcfg and bcfg.turret_ammo or 1.0) * (pmods.turret_ammo_mult or 1.0))
        local dps_mult   = (bcfg and bcfg.turret_dps or 1.0) * (pmods.turret_dps_mult or 1.0)

        u:set_attr('最大生命', final_hp)
        u:set_hp(final_hp)
        u:set_attr('物理防御', fcfg.armor or 0)
        u:add_tag('fortification')
        u:add_tag('fort_' .. fcfg.kind)

        State.fortifications[u:get_id()] = {
            unit            = u,
            cfg             = fcfg,
            owner_pid       = pdata.player_id,
            ammo_left       = final_ammo,
            max_ammo_cap    = final_ammo,
            dps_mult        = dps_mult,
            charges_left    = fcfg.charges or 0,
            next_fire_time  = 0,
            next_pulse_time = 0,
        }

        HudBridge.play_sfx_3d('fort_place', place_pt, true)
        HudBridge.broadcast(string.format('%s 架设了 %s！', HudBridge.display_name(pdata), Rarity.format(fcfg.rarity, fcfg.name)))
        EventBus.emit('fort_deployed', { pdata = pdata, fort_id = fcfg.id })
    end)

    return true
end

---快捷按键 G 向前方部署
function FortificationSystem.deploy_from_bag(pdata, fort_id)
    return FortificationSystem.deploy_at_point(pdata, nil, fort_id)
end

---工兵 [C] 技能：瞬时修复半径内所有友方工事耐久并补充炮台弹链
---@param owner_pdata table
---@param center Point
---@param radius number
---@param hp_ratio number
---@param ammo_ratio number
---@return integer affected_count
function FortificationSystem.rearm_and_repair_in_radius(owner_pdata, center, radius, hp_ratio, ammo_ratio)
    local cnt = 0
    for fid, fdata in y3.util.sortPairs(State.fortifications) do
        local u = fdata.unit
        if u and u:is_alive() then
            if u:get_point():get_distance_with(center) <= radius then
                local max_hp = u:get_attr('最大生命') or fdata.cfg.max_hp
                u:set_hp(math.min(max_hp, u:get_hp() + math.floor(max_hp * hp_ratio)))
                if fdata.cfg.kind == 'turret' and (fdata.max_ammo_cap or 0) > 0 then
                    fdata.ammo_left = math.min(fdata.max_ammo_cap, (fdata.ammo_left or 0) + math.floor(fdata.max_ammo_cap * ammo_ratio))
                end
                cnt = cnt + 1
            end
        else
            State.fortifications[fid] = nil
        end
    end
    if cnt > 0 then
        HudBridge.play_sfx_3d('fort_repair', center, true)
    end
    return cnt
end

---与附近工事交互：补给弹药箱 / 炮台补弹 / 消耗焊修套件瞬修或免费抢修
---@param pdata table
---@return boolean handled
function FortificationSystem.interact_nearby(pdata)
    local hpt = pdata.hero:get_point()
    for fid, fdata in y3.util.sortPairs(State.fortifications) do
        local u = fdata.unit
        if u and u:is_alive() then
            if u:get_point():get_distance_with(hpt) <= 320 then
                local cfg = fdata.cfg

                -- 1) 战术补给弹药箱：全口径补弹
                if cfg.kind == 'supply' and fdata.charges_left > 0 then
                    fdata.charges_left = fdata.charges_left - 1
                    for ammo_id, acfg in y3.util.sortPairs(LootAndContracts.AMMO) do
                        InventorySystem.add_ammo(pdata, ammo_id, math.floor(acfg.max_carry * cfg.refill_ratio))
                    end
                    HudBridge.play_sfx_3d('fort_repair', u:get_point(), true)
                    HudBridge.notify(pdata.player, string.format('从弹药箱补充了全口径备弹！（剩余 %d 次）', fdata.charges_left))
                    if fdata.charges_left <= 0 then
                        u:remove()
                        State.fortifications[fid] = nil
                    end
                    return true
                end

                -- 2) 炮台弹药不足时，用 5.56/12G 补满炮台弹链
                if cfg.kind == 'turret' and fdata.ammo_left < fdata.max_ammo_cap then
                    local ammo_cost_type = (cfg.id == 'turret_shotgun' or cfg.id == 'turret_flamer') and 'shotgun_12g' or 'rifle_556'
                    local need_packs = 25
                    if (pdata.ammo[ammo_cost_type] or 0) >= need_packs then
                        pdata.ammo[ammo_cost_type] = pdata.ammo[ammo_cost_type] - need_packs
                        fdata.ammo_left = fdata.max_ammo_cap
                        HudBridge.play_sfx_3d('fort_repair', u:get_point(), true)
                        HudBridge.notify(pdata.player, string.format('已为 %s 重新装满弹链（%d 发）！', cfg.name, fdata.max_ammo_cap))
                        return true
                    end
                end

                -- 3) 损坏的防护墙/炮台：优先消耗背包【工事焊修套件】瞬修（无冷却），否则免费紧急抢修（4秒CD）
                local max_hp = u:get_attr('最大生命') or cfg.max_hp
                if u:get_hp() < max_hp * 0.95 then
                    local eng_rep = (pdata.class_cfg and pdata.class_cfg.repair_mult) or 1.0
                    local plat_rep = PlatformStore.has_sku(pdata.player, 'auto_utility') and 1.30 or 1.0
                    local bench_lv = (pdata.profile and pdata.profile.armory_level) or 1
                    local bench_rep = 1.0 + (bench_lv - 1) * 0.25

                    local kit_idx = nil
                    for idx, item in ipairs(pdata.bag) do
                        if item.owner_pid == pdata.player_id and item.kind == 'consumable' and item.id == 'repair_kit' then
                            kit_idx = idx
                            break
                        end
                    end
                    if kit_idx then
                        table.remove(pdata.bag, kit_idx)
                        local kit_heal = math.floor(LootAndContracts.CONSUMABLES.repair_kit.repair * eng_rep * plat_rep * bench_rep)
                        u:set_hp(math.min(max_hp, u:get_hp() + kit_heal))
                        HudBridge.play_sfx_3d('fort_repair', u:get_point(), true)
                        HudBridge.notify(pdata.player, string.format('|cFF4ADE80消耗焊修套件瞬修 %s（+%d 耐久）！|r', cfg.name, kit_heal))
                        return true
                    end

                    local heal_val = math.floor((cfg.repair_hp or 500) * eng_rep * plat_rep)
                    local now = y3.game.current_game_run_time()
                    if now < (fdata.next_repair or 0) then return true end
                    fdata.next_repair = now + 4
                    u:set_hp(math.min(max_hp, u:get_hp() + heal_val))
                    HudBridge.play_sfx_3d('fort_repair', u:get_point())
                    HudBridge.notify(pdata.player, string.format('已抢修 %s（+%d 耐久）。', cfg.name, heal_val))
                    return true
                end
            end
        else
            State.fortifications[fid] = nil
        end
    end
    return false
end

---炮台单次自动射击（带累加器与火控超频支持）
---@param fdata table
---@param target Unit
---@param now number
---@param tick_dt number
---@param overdrive boolean
local function turret_fire(fdata, target, now, tick_dt, overdrive)
    local u = fdata.unit
    local cfg = fdata.cfg
    local owner = y3.player.get_by_id(fdata.owner_pid)
    local origin = u:get_point()
    local aim_deg = origin:get_angle_with(target:get_point())

    u:set_facing(aim_deg, 0.05)
    if not overdrive then
        fdata.ammo_left = math.max(0, fdata.ammo_left - 1)
    end
    local eff_rpm = cfg.rpm * (overdrive and 1.50 or 1.0)
    local iv = 60.0 / math.max(30, eff_rpm)
    local base_t = math.max(now - tick_dt, fdata.next_fire_time or now)
    fdata.next_fire_time = base_t + iv

    HudBridge.play_sfx_3d(cfg.sfx_fire, origin, false, u:get_id())
    HudBridge.spawn_vfx(cfg.vfx_muzzle, u, { angle = aim_deg, time = 0.14 })
    NoiseSystem.emit(origin, cfg.noise_radius, false)

    local pellets = cfg.pellets or 1
    local pierce  = cfg.pierce or 1
    local enemies = y3.selector.create()
        :in_range(origin, cfg.range)
        :is_enemy(owner)
        :sort_type('由近到远')
        :count(math.max(pellets, pierce))
        :pick()

    -- 图 02 专属联动：便携蓄电池发电机光环（火力 +25%）
    local gen_boost = MapMechanics.get_generator_boost(origin)
    for idx, enemy in ipairs(enemies) do
        if enemy:is_alive() then
            local zdata = State.zombies[enemy:get_id()]
            local armor = (zdata and (zdata.armor or (zdata.cfg and zdata.cfg.armor))) or 0
            -- 霰弹炮台：主目标吃 3 颗弹丸，其余扇形目标各吃 1~2 颗
            local pellet_scale = (pellets > 1) and (idx == 1 and 3 or (idx <= 3 and 2 or 1)) or 1
            local dmg = Zombies.apply_armor(cfg.damage * pellet_scale * (fdata.dps_mult or 1.0) * gen_boost, armor, cfg.armor_pen or 0.2)
            u:damage({ target = enemy, type = '真实', damage = dmg, text_type = '物理伤害', common_attack = true, no_miss = true })

            if cfg.knockback and cfg.knockback > 0 and enemy:is_alive() then
                local kb = (zdata and zdata.cfg and zdata.cfg.is_boss) and (cfg.knockback * 0.25) or cfg.knockback
                local rad = math.rad(aim_deg)
                local ept = enemy:get_point()
                enemy:set_point(y3.point.create(ept:get_x() + math.cos(rad) * kb, ept:get_y() + math.sin(rad) * kb, 0))
            end
        end
    end

    if fdata.ammo_left == 0 then
        HudBridge.broadcast(string.format('|cFFFFC107%s 弹药已耗尽！请靠近按 F 补充弹链！|r', cfg.name))
    end
end

---对丧尸施加减速状态（铁丝网 / EMP 干扰塔共用，自动恢复基础移速）
---@param zdata table
---@param slow_ratio number
---@param duration number
---@param now number
local function apply_zombie_slow(zdata, slow_ratio, duration, now)
    if not zdata or not zdata.unit or not zdata.unit:is_alive() then return end
    if not zdata.base_speed then
        zdata.base_speed = zdata.unit:get_attr('移动速度') or (zdata.cfg and zdata.cfg.move_speed) or 240
    end
    local target_ratio = math.min(zdata.slow_factor or 1.0, 1.0 - slow_ratio)
    zdata.slow_factor = target_ratio
    zdata.slowed_until = math.max(zdata.slowed_until or 0, now + duration)
    zdata.unit:set_attr('移动速度', math.max(80, math.floor(zdata.base_speed * target_ratio)))
end

---启动自动炮台高频索敌 + 铁丝网减速/流血 + EMP 干扰塔 + 阔剑地雷循环
function FortificationSystem.start()
    local turret_dt = 0.1
    -- 炮台 10Hz 索敌射击循环（带累加器支持 900+ RPM 与火控超频）
    y3.ltimer.loop(turret_dt, function()
        if not State.started or State.ended then
            return
        end
        local now = y3.game.current_game_run_time()

        for fid, fdata in y3.util.sortPairs(State.fortifications) do
            local u = fdata.unit
            if not u or not u:is_alive() then
                State.fortifications[fid] = nil
            elseif fdata.cfg.kind == 'turret' then
                local owner_pdata = State.get_player(fdata.owner_pid)
                local overdrive = owner_pdata and owner_pdata.skill_buff_id == 'turret_overdrive' and now < (owner_pdata.skill_buff_until or 0)
                local shots = 0
                while shots < 2 and (fdata.ammo_left > 0 or overdrive) and now >= (fdata.next_fire_time or 0) do
                    local owner = y3.player.get_by_id(fdata.owner_pid)
                    local enemies = y3.selector.create()
                        :in_range(u:get_point(), fdata.cfg.range)
                        :is_enemy(owner)
                        :sort_type('由近到远')
                        :count(1)
                        :pick()
                    if enemies and enemies[1] and enemies[1]:is_alive() then
                        turret_fire(fdata, enemies[1], now, turret_dt, overdrive)
                        shots = shots + 1
                    else
                        break
                    end
                end
            end
        end
    end)

    -- 铁丝网减速流血 + EMP 震荡塔 + 阔剑/油桶陷阱 + 减速恢复（0.5s 周期）
    y3.ltimer.loop(0.5, function()
        if not State.started or State.ended then
            return
        end
        local now = y3.game.current_game_run_time()

        -- 恢复已过期减速丧尸的正常移速
        for uid, zdata in y3.util.sortPairs(State.zombies) do
            if zdata.unit and zdata.unit:is_alive() then
                if zdata.slowed_until and now >= zdata.slowed_until then
                    if zdata.base_speed then
                        zdata.unit:set_attr('移动速度', zdata.base_speed)
                    end
                    zdata.slowed_until = nil
                    zdata.slow_factor = nil
                end
            else
                State.zombies[uid] = nil
            end
        end

        for fid, fdata in y3.util.sortPairs(State.fortifications) do
            local u = fdata.unit
            if u and u:is_alive() then
                local cfg = fdata.cfg
                local owner = y3.player.get_by_id(fdata.owner_pid)
                local owner_pdata = State.get_player(fdata.owner_pid)
                local pt = u:get_point()

                if cfg.kind == 'barrier' then
                    local enemies = y3.selector.create():in_range(pt, cfg.slow_radius):is_enemy(owner):pick()
                    for _, enemy in ipairs(enemies) do
                        if enemy:is_alive() then
                            local zdata = State.zombies[enemy:get_id()]
                            apply_zombie_slow(zdata, cfg.slow_ratio or 0.45, 1.0, now)
                            u:damage({ target = enemy, type = '真实', damage = cfg.bleed_dps * 0.5, no_miss = true })
                        end
                    end

                elseif cfg.kind == 'emp' and now >= (fdata.next_pulse_time or 0) then
                    local enemies = y3.selector.create():in_range(pt, cfg.pulse_radius):is_enemy(owner):pick()
                    if enemies and #enemies > 0 then
                        fdata.next_pulse_time = now + (cfg.pulse_interval or 4.0)
                        HudBridge.play_sfx_3d(cfg.sfx_fire, pt, false, u:get_id())
                        HudBridge.spawn_vfx(cfg.vfx_muzzle, pt, { scale = 1.5, time = 0.8 })
                        for _, enemy in ipairs(enemies) do
                            if enemy:is_alive() then
                                local zdata = State.zombies[enemy:get_id()]
                                apply_zombie_slow(zdata, cfg.slow_ratio or 0.35, 3.0, now)
                                if zdata and not (zdata.cfg and zdata.cfg.is_boss) then
                                    zdata.stunned_until = math.max(zdata.stunned_until or 0, now + (cfg.stun_sec or 1.6))
                                    zdata.last_skill_time = now
                                end
                            end
                        end
                    end

                elseif cfg.kind == 'trap' then
                    local trigger_e = y3.selector.create():in_range(pt, cfg.trigger_rad):is_enemy(owner):count(1):pick()
                    if trigger_e and trigger_e[1] then
                        local exp_mult = ThrowableSystem.get_explosive_mult(owner_pdata)
                        HudBridge.play_sfx_3d('claymore_boom', pt, true)
                        HudBridge.spawn_vfx('explosion_claymore', pt, { scale = 1.3, time = 0.7 })
                        NoiseSystem.emit(pt, cfg.noise_radius, true)
                        HeatSystem.add_heat(pt, cfg.noise_radius, true, false)
                        local victims = y3.selector.create():in_range(pt, cfg.blast_rad):is_enemy(owner):pick()
                        for _, enemy in ipairs(victims) do
                            if enemy:is_alive() then
                                local zdata = State.zombies[enemy:get_id()]
                                local armor = (zdata and (zdata.armor or (zdata.cfg and zdata.cfg.armor))) or 0
                                if zdata then zdata.last_hit_explosive = now end
                                local dmg = Zombies.apply_armor(cfg.blast_damage * exp_mult, armor, cfg.armor_pen or 0.45)
                                u:damage({ target = enemy, type = '真实', damage = dmg, text_type = '物理伤害', no_miss = true })
                            end
                        end
                        u:remove()
                        State.fortifications[fid] = nil
                    end
                end
            else
                State.fortifications[fid] = nil
            end
        end
    end)
end

return FortificationSystem
