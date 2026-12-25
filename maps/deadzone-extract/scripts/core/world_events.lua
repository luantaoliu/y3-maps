--[[
    局内随机小事件 & 上锁隐藏密室系统（World Events）
    ================================================================
    为 20~40 分钟探索期持续制造“惊喜爆点”：
    1. 【游荡武装补给丧尸（Loot Carrier）】：第 7 / 17 / 26 分钟随机刷新，
       背着满包军用物资高速逃窜；50 秒内追杀击毙必爆配件+炮台+高价物（18% 出大红），
       放跑了就会钻进下水道消失！
    2. 【上锁隐藏密室 + 门禁钥匙卡（Keycard Vault）】：
       击杀精英特感或搜箱概率掉本图专属门禁卡；到密室门口按 F 刷卡会触发 15~20 秒
       防盗警报引怪，守完立刻连爆 3 件顶级装备与超高概率大红！
    3. 【突发无线电求救信号（Survivor SOS）】：
       限时赶到信号点守 20 秒下载加密数据，完成后全队拿现金 + 一次【战术三选一】！
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local EditorIDs          = require(ROOT .. 'configs.editor_ids')
local Rarity             = require(ROOT .. 'configs.rarity')
local Weapons            = require(ROOT .. 'configs.weapons')
local Fortifications     = require(ROOT .. 'configs.fortifications')
local LootAndContracts   = require(ROOT .. 'configs.loot_and_contracts')
local TacticalDepth      = require(ROOT .. 'configs.tactical_depth')
local MapsRoster         = require(ROOT .. 'configs.maps_roster')
local State              = require(ROOT .. 'scripts.core.state')
local EventBus           = require(ROOT .. 'scripts.core.event_bus')
local HudBridge          = require(ROOT .. 'scripts.ui.hud_bridge')
local InventorySystem    = require(ROOT .. 'scripts.core.inventory_system')
local WeaponSystem       = require(ROOT .. 'scripts.core.weapon_system')
local ZombieAI           = require(ROOT .. 'scripts.core.zombie_ai')
local NoiseSystem        = require(ROOT .. 'scripts.core.noise_system')
local PerkSystem         = require(ROOT .. 'scripts.core.perk_system')
local AttachmentAndClass = require(ROOT .. 'scripts.core.attachment_and_class')

local WorldEvents = {}

local vault_state = {
    unit     = nil,
    cfg      = nil,
    opened   = false,
    opening  = false,
}

local sos_state = {
    active   = false,
    unit     = nil,
    point    = nil,
    downloading = false,
}

local active_carrier_uid = nil
local spawned_carrier_slots = {}

---初始化当前地图的隐藏密室门实体
function WorldEvents.setup_for_current_map()
    if vault_state.unit and vault_state.unit:is_alive() then
        vault_state.unit:remove()
    end
    vault_state.unit    = nil
    vault_state.opened  = false
    vault_state.opening = false
    vault_state.cfg     = TacticalDepth.get_vault(State.current_map_id or 1)

    local vcfg = vault_state.cfg
    local door_key = EditorIDs.units.vault_door
    if vcfg and door_key and door_key > 0 then
        local pt = y3.point.create(vcfg.point.x, vcfg.point.y, vcfg.point.z or 0)
        vault_state.unit = y3.unit.create_unit(y3.player.get_by_id(1), door_key, pt, 0)
    end
end

---发给玩家一张当前地图的专属门禁钥匙卡（击杀特感/搜箱概率掉落或测试指令）
---@param pdata table
function WorldEvents.grant_keycard(pdata)
    local vcfg = TacticalDepth.get_vault(State.current_map_id or 1)
    if not vcfg then return end
    pdata.keycards = pdata.keycards or {}
    pdata.keycards[vcfg.key_id] = (pdata.keycards[vcfg.key_id] or 0) + 1
    HudBridge.play_sfx_2d('loot_red_drop', pdata.player)
    HudBridge.broadcast(string.format(
        '|cFFFACC15【门禁钥匙卡出货！】%s 找到了 %s！可前往【%s】(%.0f, %.0f) 刷卡开密室！|r',
        pdata.player:get_name(),
        Rarity.format(vcfg.key_rarity, vcfg.key_name),
        vcfg.vault_name,
        vcfg.point.x, vcfg.point.y
    ))
end

---刷出一只游荡的【武装补给丧尸】（50 秒内追杀必爆极品，超时逃跑！）
---@param spawn_point Point?
function WorldEvents.spawn_loot_carrier(spawn_point)
    local ccfg = TacticalDepth.LOOT_CARRIER
    local unit_key = EditorIDs.units.zombie_loot_carrier
    if not unit_key or unit_key <= 0 then
        return
    end
    local active = State.get_active_players()
    local ref_pt = spawn_point or (active[1] and active[1].hero:get_point()) or y3.point.create(0, 0, 0)
    local ang = math.rad(math.random(0, 359))
    local sp = y3.point.create(ref_pt:get_x() + math.cos(ang) * 900, ref_pt:get_y() + math.sin(ang) * 900, 0)

    local u = y3.unit.create_unit(State.get_zombie_ai_player(), unit_key, sp, math.random(0, 359))
    if not u then
        return
    end
    u:set_attr('最大生命', ccfg.hp)
    u:set_hp(ccfg.hp)
    u:set_attr('物理防御', ccfg.armor)
    u:set_attr('移动速度', ccfg.move_speed)
    u:add_tag('zombie')
    u:add_tag('loot_carrier')

    local uid = u:get_id()
    active_carrier_uid = uid
    State.zombies[uid] = {
        unit = u,
        cfg  = {
            id = 'loot_carrier', name = ccfg.name, armor = ccfg.armor,
            cash_reward = ccfg.cash_reward, is_special = true, is_boss = false,
            hearing_mult = 0.5,
        },
    }

    -- 让它沿外围随机狂奔逃窜
    local run_ang = math.rad(math.random(0, 359))
    u:move_to_pos(y3.point.create(sp:get_x() + math.cos(run_ang) * 2600, sp:get_y() + math.sin(run_ang) * 2600, 0))

    HudBridge.play_sfx_2d('sos_beep', nil)
    HudBridge.broadcast(string.format(
        '|cFFFACC15【突发事件】%s 在附近出现！%d 秒内追杀击毙必爆配件/炮台/大红，否则将钻入下水道逃跑！|r',
        ccfg.name, ccfg.escape_seconds
    ))

    -- 50 秒未打死则逃跑消失
    y3.ltimer.wait(ccfg.escape_seconds, function()
        if active_carrier_uid == uid and u and u:is_alive() then
            active_carrier_uid = nil
            State.zombies[uid] = nil
            u:remove()
            HudBridge.broadcast('|cFFFF9800武装补给丧尸钻入下水道逃跑了！下次遇到记得优先集火截杀！|r')
        end
    end)
end

---击杀武装补给丧尸的丰厚奖励结算
local function on_carrier_killed(killer_pdata)
    local target = killer_pdata or State.get_active_players()[1]
    if not target then return end
    local ccfg = TacticalDepth.LOOT_CARRIER
    local map_cfg = State.current_map_cfg or MapsRoster.get(1)

    -- 1. 必给 1 件随机战术配件直接改装
    local att_keys = {}
    for ak in y3.util.sortPairs(TacticalDepth.ATTACHMENTS) do att_keys[#att_keys + 1] = ak end
    if #att_keys > 0 then
        AttachmentAndClass.attach_to_active_gun(target, att_keys[math.random(1, #att_keys)])
    end
    -- 2. 必给 1 座炮台或防爆墙
    local fort_id = MapsRoster.is_fort_allowed(map_cfg, 'turret_shotgun') and 'turret_shotgun' or 'turret_mg'
    local fcfg = Fortifications.get(fort_id)
    if fcfg then
        InventorySystem.add_item(target, { kind = 'fort', id = fcfg.id, value = fcfg.value })
    end
    -- 3. 18% 概率直接爆大红！
    if math.random() < ccfg.red_chance then
        local vcfg = LootAndContracts.VALUABLES.cipher_drive
        InventorySystem.add_item(target, { kind = 'valuable', id = 'cipher_drive', value = vcfg.value })
        HudBridge.play_sfx_2d('loot_red_drop', nil)
        HudBridge.broadcast('|cFFEF4444【武装补给尸爆大红！】掉落 零号实验室黑匣子，全队发财了！|r')
    else
        HudBridge.broadcast(string.format('|cFF4ADE80【截杀成功！】击毙武装补给丧尸，获得高阶配件、炮台与 +$%d！|r', ccfg.cash_reward))
    end
end

---触发一次【突发无线电求救事件】（赶到信号点守 20 秒拿三选一+奖金）
---@param pos Point?
function WorldEvents.trigger_sos_event(pos)
    if sos_state.active then return end
    local active = State.get_active_players()
    local base_pt = pos or (active[1] and active[1].hero:get_point()) or y3.point.create(0, 0, 0)
    local pt = y3.point.create(base_pt:get_x() + math.random(-900, 900), base_pt:get_y() + math.random(-900, 900), 0)

    sos_state.active = true
    sos_state.point = pt
    sos_state.downloading = false
    local radio_key = EditorIDs.units.sos_radio
    if radio_key and radio_key > 0 then
        sos_state.unit = y3.unit.create_unit(y3.player.get_by_id(1), radio_key, pt, 0)
    end
    HudBridge.play_sfx_2d('sos_beep', nil)
    HudBridge.spawn_vfx('flare_red_smoke', pt, { scale = 1.2, time = 90 })
    HudBridge.broadcast(string.format(
        '|cFF38BDF8【突发无线电求救！】坐标 (%.0f, %.0f) 发现失联小队加密电台！90 秒内按 F 启动下载并防守 20 秒可获全队三选一！|r',
        pt:get_x(), pt:get_y()
    ))

    y3.ltimer.wait(90.0, function()
        if sos_state.active and not sos_state.downloading then
            if sos_state.unit and sos_state.unit:is_alive() then sos_state.unit:remove() end
            sos_state.active = false
            HudBridge.broadcast('|cFF94A3B8无线电求救信号已中断消失。|r')
        end
    end)
end

---尝试与隐藏密室门或无线电终端交互（F 键调用，支持指令 -vault / -sos 测试）
---@param pdata table
---@param force_vault boolean?
---@return boolean handled
function WorldEvents.try_interact_nearby(pdata, force_vault)
    local hpt = pdata.hero:get_point()

    -- 1. 隐藏密室刷门禁卡
    local vcfg = vault_state.cfg
    if vcfg and not vault_state.opened and not vault_state.opening then
        local vpt = y3.point.create(vcfg.point.x, vcfg.point.y, vcfg.point.z or 0)
        if force_vault or hpt:get_distance_with(vpt) <= 380 then
            local has_key = (pdata.keycards and (pdata.keycards[vcfg.key_id] or 0) > 0) or force_vault
            if not has_key then
                HudBridge.notify(pdata.player, string.format('【%s】已电子锁死！需要 %s 才能刷卡开启。',
                    vcfg.vault_name, Rarity.format(vcfg.key_rarity, vcfg.key_name)))
                return true
            end
            if pdata.keycards and (pdata.keycards[vcfg.key_id] or 0) > 0 then
                pdata.keycards[vcfg.key_id] = pdata.keycards[vcfg.key_id] - 1
            end
            vault_state.opening = true
            HudBridge.play_sfx_3d('vault_alarm', vpt, true)
            NoiseSystem.emit(vpt, 2200, true)
            HudBridge.broadcast(string.format(
                '|cFFFF9800【密室警报响起！】%s 刷开了【%s】！顶住 %d 秒警报尸群即可掠夺 3 件顶级宝藏！|r',
                pdata.player:get_name(), vcfg.vault_name, vcfg.alarm_sec
            ))
            ZombieAI.spawn_horde_staggered(vpt, { 0, 120, 240 }, { walker = 14, runner = 6, riot = 3, boomer = 2 }, 950)

            y3.ltimer.wait(vcfg.alarm_sec, function()
                if State.ended then return end
                vault_state.opening = false
                if not State.ready(pdata) or pdata.hero:get_point():get_distance_with(vpt) > 600 then
                    if not force_vault then WorldEvents.grant_keycard(pdata) end
                    HudBridge.broadcast('密室守卫失败，持卡人必须留在门口600范围内。')
                    return
                end
                vault_state.opened  = true
                if vault_state.unit and vault_state.unit:is_alive() then vault_state.unit:remove() end

                -- 密室开启 3 连爆！
                local map_cfg = State.current_map_cfg or MapsRoster.get(1)
                local top_guns = {}
                for _, r in ipairs({ 'legendary', 'epic' }) do
                    for _, gid in ipairs(Weapons.BY_RARITY[r] or {}) do
                        local w = Weapons.get(gid)
                        if w and MapsRoster.is_weapon_allowed(map_cfg, w) then top_guns[#top_guns + 1] = gid end
                    end
                    if #top_guns > 0 then break end
                end
                if #top_guns > 0 then
                    WeaponSystem.equip(pdata, top_guns[math.random(1, #top_guns)], nil, true)
                end
                local fort_id = (map_cfg.id == 3 and 'turret_flamer') or (map_cfg.id == 2 and 'turret_gatling') or 'turret_shotgun'
                local fcfg = Fortifications.get(fort_id)
                if fcfg then
                    InventorySystem.add_item(pdata, { kind = 'fort', id = fcfg.id, value = fcfg.value })
                end
                if math.random() < vcfg.red_chance then
                    local rcfg = LootAndContracts.VALUABLES.perfect_serum
                    InventorySystem.add_item(pdata, { kind = 'valuable', id = 'perfect_serum', value = rcfg.value })
                    HudBridge.play_sfx_2d('loot_red_drop', nil)
                    HudBridge.spawn_vfx('loot_red_beam', vpt, { scale = 1.8, time = 4.0 })
                    HudBridge.broadcast('|cFFEF4444【密室爆大红！】完美抗体母液罐已收入囊中！快规划撤离！|r')
                else
                    HudBridge.broadcast(string.format('|cFF4ADE80【%s 已开启！】获得顶级重器与防线炮台！|r', vcfg.vault_name))
                end
                PerkSystem.offer_squad('开启隐藏密室：' .. vcfg.vault_name)
            end)
            return true
        end
    end

    -- 2. 突发无线电下载
    if sos_state.active and not sos_state.downloading and sos_state.point then
        if hpt:get_distance_with(sos_state.point) <= 380 then
            sos_state.downloading = true
            NoiseSystem.emit(sos_state.point, 1800, true)
            HudBridge.broadcast('|cFF38BDF8【数据下载启动】守住电台 20 秒！少量丧尸正在靠近！|r')
            ZombieAI.spawn_horde_staggered(sos_state.point, { 0, 180 }, { walker = 12, runner = 6, hunter = 1 }, 900)
            y3.ltimer.wait(20.0, function()
                if State.ended then return end
                if sos_state.unit and sos_state.unit:is_alive() then sos_state.unit:remove() end
                sos_state.active = false
                local held = false
                for _, p in ipairs(State.get_active_players()) do
                    if not p.downed and p.hero:get_point():get_distance_with(sos_state.point) <= 600 then held = true end
                end
                if not held then HudBridge.broadcast('电台附近无人接收，下载失败。') return end
                for _, p in ipairs(State.get_active_players()) do
                    p.cash_earned = (p.cash_earned or 0) + 2500
                end
                HudBridge.broadcast('|cFF4ADE80【加密数据回收完成！】全队每人 +$2,500 并触发战术三选一！|r')
                PerkSystem.offer_squad('完成突发无线电救援')
            end)
            return true
        end
    end

    return false
end

---启动事件总线监听（击杀特感掉钥匙卡 / 击杀补给丧尸爆奖）与定时随机事件调度
function WorldEvents.start()
    EventBus.on('crate_searched', function(ev)
        if not vault_state.opened and math.random() < 0.06 then WorldEvents.grant_keycard(ev.pdata) end
    end)
    EventBus.on('zombie_killed', function(ev)
        local zdata = ev.zdata
        local kpdata = ev.killer_pdata
        if not zdata then return end

        if zdata.cfg and zdata.cfg.id == 'loot_carrier' then
            active_carrier_uid = nil
            on_carrier_killed(kpdata)
            return
        end
        -- 击杀精英特感 8% / 暴君 100% 掉落本图隐藏密室门禁卡！
        if kpdata and zdata.cfg then
            local drop_rate = zdata.cfg.is_boss and 1.0 or (zdata.cfg.is_special and 0.08 or 0)
            if drop_rate > 0 and math.random() < drop_rate then
                WorldEvents.grant_keycard(kpdata)
            end
        end
    end)

    -- 定时检查触发武装补给丧尸与突发无线电求救
    y3.ltimer.loop(5.0, function()
        if not State.started or State.ended or State.extraction.active or State.game_mode_id == 'endless_hold' then
            return
        end
        for idx, tsec in ipairs(TacticalDepth.LOOT_CARRIER.spawn_times) do
            if not spawned_carrier_slots[idx] and State.elapsed_sec >= tsec then
                spawned_carrier_slots[idx] = true
                WorldEvents.spawn_loot_carrier(nil)
            end
        end
        if not spawned_carrier_slots.sos1 and State.elapsed_sec >= 9 * 60 then
            spawned_carrier_slots.sos1 = true
            WorldEvents.trigger_sos_event(nil)
        end
    end)
end

return WorldEvents
