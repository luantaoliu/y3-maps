--[[
    丧尸生成（分帧防卡顿）、1~4 人动态缩放、词缀联动与特感 AI 系统（v1.4）
    ================================================================
    v1.4 核心升级：
    1. 消除双重护甲：动态护甲（基础 + heavy_patrol 词缀 +6）存入 zdata.armor，引擎物防置 0，
       由 Lua 统一通过 Zombies.apply_armor + type='真实' 精确计算穿甲。
    2. 特感数量采用 special_count_mult 收敛，避免 3~4 人局自爆胖子瞬间炸平防线；
       接入 shadow_hunters 词缀 (+40% 猎手/疾跑尸) 与 toxic_boomers 词缀 (爆炸遗留毒池)。
    3. 实装重装爆破手 50% 爆炸减伤、防化重盾手免疫猎手扑倒、N1~N5 特感技能冷却缩放与暴君 Boss BGM。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local EditorIDs        = require(ROOT .. 'configs.editor_ids')
local Zombies          = require(ROOT .. 'configs.zombies')
local Weapons          = require(ROOT .. 'configs.weapons')
local LootAndContracts = require(ROOT .. 'configs.loot_and_contracts')
local MapsRoster       = require(ROOT .. 'configs.maps_roster')
local GameBalance      = require(ROOT .. 'configs.game_balance')
local State            = require(ROOT .. 'scripts.core.state')
local EventBus         = require(ROOT .. 'scripts.core.event_bus')
local HudBridge        = require(ROOT .. 'scripts.ui.hud_bridge')
local NoiseSystem      = require(ROOT .. 'scripts.core.noise_system')
local HeatSystem       = require(ROOT .. 'scripts.core.heat_system')
local ArmorSystem      = require(ROOT .. 'scripts.core.armor_system')
local ThrowableSystem  = require(ROOT .. 'scripts.core.throwable_system')
local InventorySystem  = require(ROOT .. 'scripts.core.inventory_system')

local ZombieAI = {}

ZombieAI.on_zombie_killed = nil

---创建单只丧尸（自动套用 1~4 人难度缩放、入夜强化与战区词缀）
---@param zombie_type string
---@param point Point
---@param attack_target_point Point? 生成后立即朝目标点进攻（用于撤离尸潮）
---@return Unit?
function ZombieAI.spawn_one(zombie_type, point, attack_target_point)
    local zcfg = Zombies.LIST[zombie_type]
    if not zcfg then
        return nil
    end
    local unit_key = EditorIDs.units[zcfg.unit_id_key]
    if not unit_key or unit_key <= 0 then
        return nil
    end

    local ai_player = State.get_zombie_ai_player()
    local u = y3.unit.create_unit(ai_player, unit_key, point, math.random(0, 359))
    if not u then
        return nil
    end

    local scaling = Zombies.get_scaling(State.human_count)
    local map_cfg = State.current_map_cfg or MapsRoster.get(1)
    local diff_cfg = State.difficulty_cfg or { zombie_hp_mult = 1.0, zombie_dmg_mult = 1.0 }
    local map_hp_mult = ((map_cfg.rules and map_cfg.rules.zombie_hp_mult) or 1.0) * (diff_cfg.zombie_hp_mult or 1.0)
    local hp_mult = (zcfg.is_boss and scaling.boss_hp_mult or scaling.hp_mult) * map_hp_mult
    local is_night = (State.phase == 'night')
    local mut_speed = (State.active_mutators and State.active_mutators.blood_moon) and 1.15 or 1.0
    local mut_armor = (State.active_mutators and State.active_mutators.heavy_patrol and (zcfg.is_special or zcfg.is_boss)) and 6 or 0
    local speed_mult = (is_night and Zombies.NIGHT_BUFF.speed_mult or 1.0) * mut_speed
    local dmg_mult   = (is_night and Zombies.NIGHT_BUFF.dmg_mult or 1.0) * (diff_cfg.zombie_dmg_mult or 1.0)

    local final_hp = math.floor(zcfg.hp * hp_mult)
    local final_speed = math.floor(zcfg.move_speed * speed_mult)
    local final_armor = (zcfg.armor or 0) + mut_armor

    u:set_attr('最大生命', final_hp)
    u:set_hp(final_hp)
    u:set_attr('移动速度', final_speed)
    u:set_attr('物理攻击', math.floor(zcfg.attack_dmg * dmg_mult))
    -- 引擎物防置 0，所有枪械/炮台/爆破统一由 Lua Zombies.apply_armor 精确结算穿甲
    u:set_attr('物理防御', 0)
    u:add_tag('zombie')
    if zcfg.is_special then
        u:add_tag('zombie_special')
    end
    if zcfg.is_boss then
        u:add_tag('zombie_boss')
        HudBridge.set_bgm('bgm_boss')
    end

    State.zombies[u:get_id()] = {
        unit            = u,
        cfg             = zcfg,
        armor           = final_armor,
        base_speed      = final_speed,
        last_aggro_time = 0,
        last_skill_time = 0,
    }

    if attack_target_point then
        u:attack_move(attack_target_point, 500)
    end
    return u
end

---分帧刷出一批尸潮（普通怪用 count_mult，特感用 special_count_mult 防止多人爆墙）
---@param center Point 进攻目标点（如撤离阵地中心）
---@param spawn_angles number[] 来怪方向角度列表
---@param counts table<string, integer> { walker = 20, boomer = 2, ... }
---@param spawn_dist number? 刷怪距离中心点距离（默认 1550）
function ZombieAI.spawn_horde_staggered(center, spawn_angles, counts, spawn_dist)
    local dist = spawn_dist or 1550
    local scaling = Zombies.get_scaling(State.human_count)
    local queue = {}

    for ztype, base_n in y3.util.sortPairs(counts) do
        local zcfg = Zombies.LIST[ztype]
        local final_n = base_n
        if zcfg and not zcfg.is_boss then
            local mult = zcfg.is_special and (scaling.special_count_mult or scaling.count_mult) or scaling.count_mult
            if State.active_mutators and State.active_mutators.shadow_hunters and (ztype == 'hunter' or ztype == 'runner') then
                mult = mult * 1.40
            end
            final_n = math.max(1, math.floor(base_n * mult + 0.5))
        end
        for _ = 1, final_n do
            queue[#queue + 1] = ztype
        end
    end

    State.pending_hordes = (State.pending_hordes or 0) + 1
    local idx = 1
    local batch_size = GameBalance.ZOMBIE_DIRECTOR.horde_batch_size
    y3.ltimer.loop(GameBalance.ZOMBIE_DIRECTOR.horde_batch_interval, function(timer)
        if State.ended or idx > #queue then
            State.pending_hordes = State.pending_hordes - 1
            timer:remove()
            return
        end
        for _ = 1, batch_size do
            if idx > #queue then
                break
            end
            local ztype = queue[idx]
            idx = idx + 1
            local base_ang = spawn_angles[math.random(1, #spawn_angles)] or 0
            local ang = math.rad(base_ang + math.random(-22, 22))
            local r = dist + math.random(-150, 220)
            local sp = y3.point.create(
                center:get_x() + math.cos(ang) * r,
                center:get_y() + math.sin(ang) * r,
                0
            )
            ZombieAI.spawn_one(ztype, sp, center)
        end
    end)
end

---自爆胖子死亡爆炸（接入爆破手 50% 防爆减伤、HeatSystem 与【生化自爆】剧毒血池）
---@param zdata table
---@param death_point Point
local function trigger_boomer_explosion(zdata, death_point)
    local ab = zdata.cfg.ability
    if not ab then
        return
    end
    HudBridge.play_sfx_3d('zombie_boomer_boom', death_point, true)
    HudBridge.spawn_vfx('explosion_boomer', death_point, { scale = 1.4, time = 0.8 })
    NoiseSystem.emit(death_point, ab.noise_radius, true)
    HeatSystem.add_heat(death_point, ab.noise_radius, true, false)

    local diff_dmg = (State.difficulty_cfg and State.difficulty_cfg.zombie_dmg_mult) or 1.0

    -- 伤害范围内幸存者（重装爆破手减免 50% 爆炸伤害！）
    for _, pdata in y3.util.sortPairs(State.players) do
        if pdata.alive and not pdata.extracted and pdata.hero and pdata.hero:is_alive() then
            if pdata.hero:get_point():get_distance_with(death_point) <= ab.radius then
                local resist = (pdata.class_cfg and pdata.class_cfg.blast_resist) or 0
                local dmg = math.max(1, math.floor(ab.player_damage * diff_dmg * (1.0 - resist)))
                zdata.unit:damage({
                    target  = pdata.hero,
                    type    = '物理',
                    damage  = dmg,
                    no_miss = true,
                })
            end
        end
    end

    -- 巨额炸伤附近工事（墙和炮台）
    for fid, fdata in y3.util.sortPairs(State.fortifications) do
        if fdata.unit and fdata.unit:is_alive() then
            if fdata.unit:get_point():get_distance_with(death_point) <= ab.radius then
                zdata.unit:damage({
                    target  = fdata.unit,
                    type    = '物理',
                    damage  = math.floor(ab.fort_damage * diff_dmg),
                    no_miss = true,
                })
                HudBridge.broadcast('|cFFFF9800警告：自爆胖子炸伤了防线工事，请及时维修！|r')
            end
        else
            State.fortifications[fid] = nil
        end
    end

    -- 【生化自爆】词缀：爆炸原地遗留 5 秒剧毒血池
    if State.active_mutators and State.active_mutators.toxic_boomers then
        local now = y3.game.current_game_run_time()
        State.active_toxic_pools = State.active_toxic_pools or {}
        State.active_toxic_pools[#State.active_toxic_pools + 1] = {
            point     = death_point,
            radius    = 260,
            dps       = 10,
            expire_at = now + 5.0,
        }
        HudBridge.spawn_vfx('vfx_toxic_fog', death_point, { scale = 1.2, time = 5.0 })
    end
end

---周期性执行特感主动技能（接入 N1~N5 冷却缩放与防化重盾手免疫扑倒）
local function update_special_skills()
    local now = y3.game.current_game_run_time()
    local cd_mult = (State.difficulty_cfg and State.difficulty_cfg.special_cd_mult) or 1.0

    for uid, zdata in y3.util.sortPairs(State.zombies) do
        local u = zdata.unit
        local ab = zdata.cfg and zdata.cfg.ability
        if not u or not u:is_alive() then
            State.zombies[uid] = nil
        elseif zdata.stunned_until and now < zdata.stunned_until then
            u:stop()
        elseif ab and (now - (zdata.last_skill_time or 0)) >= ((ab.cooldown or 10) * cd_mult) then
            local zpt = u:get_point()

            if ab.type == 'scream_summon' then
                local found = false
                for _, pdata in ipairs(State.get_active_players()) do
                    if pdata.hero:get_point():get_distance_with(zpt) <= ab.trigger_range then
                        found = true
                        break
                    end
                end
                if found then
                    zdata.last_skill_time = now
                    HudBridge.play_sfx_3d('zombie_scream', zpt, true)
                    HudBridge.spawn_vfx('scream_wave', zpt, { scale = 1.8, time = 0.9 })
                    HudBridge.broadcast('|cFFFF6B6B尖叫者发出尖啸！正在引来周围尸群，快优先击杀！|r')
                    NoiseSystem.emit(zpt, ab.noise_radius, true)
                    for _ = 1, ab.summon_count do
                        local ang = math.rad(math.random(0, 359))
                        local sp = y3.point.create(zpt:get_x() + math.cos(ang) * 750, zpt:get_y() + math.sin(ang) * 750, 0)
                        ZombieAI.spawn_one(math.random() < 0.5 and 'runner' or 'walker', sp, zpt)
                    end
                end

            elseif ab.type == 'pounce' then
                for _, pdata in ipairs(State.get_active_players()) do
                    local hpt = pdata.hero:get_point()
                    if not pdata.downed and not ThrowableSystem.is_in_smoke(hpt) and hpt:get_distance_with(zpt) <= ab.trigger_range then
                        zdata.last_skill_time = now
                        u:set_point(hpt)
                        u:damage({ target = pdata.hero, type = '物理', damage = ab.bonus_damage, no_miss = true })
                        local resist = ArmorSystem.get_pounce_resist(pdata)
                        if resist >= 1.0 then
                            HudBridge.notify(pdata.player, '|cFF38BDF8防爆重盾顶开了猎手扑杀，完全免疫压制！|r')
                        else
                            local dur = math.max(1.0, ab.pin_duration * (1.0 - resist))
                            pdata.pinned_until = now + dur
                            pdata.hero:stop()
                            HudBridge.broadcast(string.format('|cFFFF5252%s 被扑杀猎手按倒（%.1f 秒）！集火或扔震撼弹救队友！|r',
                                HudBridge.display_name(pdata), dur))
                        end
                        break
                    end
                end

            elseif ab.type == 'wall_breaker' then
                local hit_fort = false
                for _, fdata in y3.util.sortPairs(State.fortifications) do
                    if fdata.unit and fdata.unit:is_alive() and fdata.unit:get_point():get_distance_with(zpt) <= ab.cleave_radius then
                        u:damage({ target = fdata.unit, type = '物理', damage = ab.fort_damage, no_miss = true })
                        hit_fort = true
                    end
                end
                if hit_fort then
                    zdata.last_skill_time = now
                    HudBridge.play_sfx_3d('zombie_boomer_boom', zpt, true)
                    HudBridge.broadcast('|cFFEF4444暴君正在猛撞防护墙！全队集火重甲 Boss！|r')
                end
            end
        end
    end
end

---启动丧尸事件监听与特感 AI 循环
function ZombieAI.start()
    y3.game:event('单位-死亡', function(trg, data)
        local dead = data.target_unit or data.unit
        if not dead then
            return
        end
        local uid = dead:get_id()
        local zdata = State.zombies[uid]
        if not zdata then
            return
        end

        local death_pt = dead:get_point()
        State.zombies[uid] = nil

        if zdata.cfg.ability and zdata.cfg.ability.type == 'explode_on_death' then
            trigger_boomer_explosion(zdata, death_pt)
        end

        local killer = data.source_unit
        local kpdata = State.get_player_by_unit(killer)
        if not kpdata and killer then
            local owner = killer:get_owner_player()
            if owner then
                kpdata = State.get_player(owner:get_id())
            end
        end
        if kpdata then
            kpdata.kills = kpdata.kills + 1
            kpdata.cash_earned = kpdata.cash_earned + (zdata.cfg.cash_reward or 10)
            if zdata.cfg.is_special or zdata.cfg.is_boss then
                kpdata.special_kills = kpdata.special_kills + 1
                HudBridge.play_sfx_2d('kill_special', kpdata.player)
            end
        end

        if zdata.cfg.is_boss then
            if not State.power_unlocked then
                State.power_unlocked = true
                HudBridge.broadcast('|cFF4ADE80【暴君已击杀！】已夺取红区主电源密钥，撤离停机坪呼救权限已解锁！|r')
            end
            -- 【重装暴君】词缀：击杀任意暴君必掉极品装备或大红！
            if State.active_mutators and State.active_mutators.tyrant_vanguard and kpdata then
                if math.random() < 0.35 then
                    local rcfg = LootAndContracts.VALUABLES.gold_bar_case
                    InventorySystem.add_item(kpdata, { kind = 'valuable', id = 'gold_bar_case', value = rcfg.value })
                    HudBridge.play_sfx_2d('loot_red_drop', nil)
                    HudBridge.broadcast('|cFFFACC15【重装暴君赏格】击杀暴君额外爆出央行金条手提箱！|r')
                else
                    local map_cfg = State.current_map_cfg or MapsRoster.get(1)
                    local pool = {}
                    for _, gid in ipairs(Weapons.BY_RARITY.epic or {}) do
                        local w = Weapons.get(gid)
                        if w and MapsRoster.is_weapon_allowed(map_cfg, w) then pool[#pool + 1] = gid end
                    end
                    if #pool > 0 then
                        local gid = pool[math.random(1, #pool)]
                        local w = Weapons.get(gid)
                        InventorySystem.add_item(kpdata, { kind = 'weapon', id = gid, value = w.value })
                        HudBridge.broadcast('|cFFFACC15【重装暴君赏格】击杀暴君额外掉落史诗枪械：' .. w.cn_name .. '！|r')
                    end
                end
            end
        end

        EventBus.emit('zombie_killed', { zdata = zdata, killer_pdata = kpdata })
    end)

    y3.ltimer.loop(1.0, function()
        if not State.started or State.ended then
            return
        end
        update_special_skills()
    end)
end

return ZombieAI
