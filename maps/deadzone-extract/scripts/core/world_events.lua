--[[
    局内突发：武装补给丧尸、上锁密室、无线电求救
    ================================================================
    1. 武装补给丧尸：定时出现并逃窜，限时击杀必得配件与炮台。
    2. 密室：精英击杀和搜箱掉落门禁卡，刷卡后守住警报即可开门；C4 也能炸开封门。
    3. 无线电求救：限时赶到并守点下载，全队得赏金与三选一。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Rarity             = require(ROOT .. 'configs.rarity')
local LootAndContracts   = require(ROOT .. 'configs.loot_and_contracts')
local TacticalDepth      = require(ROOT .. 'configs.tactical_depth')
local State              = require(ROOT .. 'scripts.core.state')
local City               = require(ROOT .. 'scripts.core.city')
local Assets             = require(ROOT .. 'scripts.core.assets')
local Combat             = require(ROOT .. 'scripts.core.combat')
local Soundscape         = require(ROOT .. 'scripts.core.soundscape')
local LootRoller         = require(ROOT .. 'scripts.core.loot_roller')
local EventBus           = require(ROOT .. 'scripts.core.event_bus')
local HudBridge          = require(ROOT .. 'scripts.ui.hud_bridge')
local InventorySystem    = require(ROOT .. 'scripts.core.inventory_system')
local WeaponSystem       = require(ROOT .. 'scripts.core.weapon_system')
local ZombieAI           = require(ROOT .. 'scripts.core.zombie_ai')
local NoiseSystem        = require(ROOT .. 'scripts.core.noise_system')
local PerkSystem         = require(ROOT .. 'scripts.core.perk_system')
local AttachmentAndClass = require(ROOT .. 'scripts.core.attachment_and_class')

local WorldEvents = {}

local VAULT_REACH, VAULT_GUARD = 520, 700
local SOS_REACH, SOS_GUARD, SOS_SECONDS = 380, 600, 20

local vault = { cfg = nil, point = nil, unit = nil, opened = false, opening = false }
local sos = { active = false, point = nil, unit = nil, downloading = false }

local carrier = nil          -- 当前逃窜中的补给丧尸
local fired_slots = {}

---选定城市后布置密室
function WorldEvents.setup_for_current_map()
    fired_slots = {}
    carrier = nil
    vault.cfg = TacticalDepth.get_vault(State.current_map_id)
    vault.point = City.landmark_point('vault')
    vault.opened, vault.opening = false, false
    vault.unit = Assets.create_fixture(y3.player.get_by_id(1), 'vault_door', vault.point, 0)
end

---发给玩家一张当前地图的专属门禁钥匙卡（击杀特感/搜箱概率掉落或测试指令）
---@param pdata table
function WorldEvents.grant_keycard(pdata)
    local vcfg = vault.cfg
    pdata.keycards = pdata.keycards or {}
    pdata.keycards[vcfg.key_id] = (pdata.keycards[vcfg.key_id] or 0) + 1
    HudBridge.play_sfx_2d('loot_red_drop', pdata.player)
    local here = pdata.hero:get_point()
    HudBridge.broadcast(string.format('|cFFFACC15【门禁卡】%s 找到了 %s，可到【%s】按 F 刷卡（%s）。|r',
        pdata.player:get_name(), Rarity.format(vcfg.key_rarity, vcfg.key_name), vcfg.vault_name,
        City.bearing(here:get_x(), here:get_y(), vault.point:get_x(), vault.point:get_y())))
end

---一名随机在场玩家附近的空地
local function point_near_squad(dist)
    local squad = State.get_active_players()
    if #squad == 0 then
        return nil
    end
    local p = squad[math.random(1, #squad)].hero:get_point()
    local ang = math.rad(math.random(0, 359))
    return City.open_point(p:get_x() + math.cos(ang) * dist, p:get_y() + math.sin(ang) * dist)
end

---刷出一只背满物资逃窜的感染者，限时追杀
---@param near Point? 测试指令指定附近位置
function WorldEvents.spawn_loot_carrier(near)
    local ccfg = TacticalDepth.LOOT_CARRIER
    local point = near and City.open_point(near:get_x() + 900, near:get_y()) or point_near_squad(900)
    if point then point = City.zombie_spawn(point:get_x(), point:get_y()) end
    local unit = point and Assets.create_unit(State.get_zombie_ai_player(), ccfg.unit_id_key, point, math.random(0, 359))
    if not unit then
        return
    end
    local zdata = ZombieAI.register(unit, ccfg, {
        hp = ccfg.hp, speed = ccfg.move_speed, damage = ccfg.attack_dmg, armor = ccfg.armor,
    })
    carrier = zdata
    -- 朝远处的一个刷新位狂奔
    local exits = City.spawns_between(point:get_x(), point:get_y(), 2200, 4200)
    if #exits > 0 then
        local e = exits[math.random(1, #exits)]
        unit:move_to_pos(y3.point.create(e.x, e.y, 0))
    end
    HudBridge.play_sfx_2d('sos_beep', nil)
    HudBridge.broadcast(string.format('|cFFFACC15【突发】%s 出现在 %s！%d 秒内击杀必得配件和炮台，否则会逃掉。|r',
        ccfg.name, City.district_name(point:get_x(), point:get_y()), ccfg.escape_seconds))
    y3.ltimer.wait(ccfg.escape_seconds, function()
        if carrier == zdata and unit:is_exist() and unit:is_alive() then
            carrier = nil
            State.zombies[unit:get_id()] = nil
            State.world:remove(zdata.entity)
            unit:remove()
            HudBridge.broadcast('|cFFFF9800补给丧尸钻进下水道逃走了。|r')
        end
    end)
end

local function add_fort(pdata, wishlist)
    local fcfg = LootRoller.first_fort(State.current_map_cfg, wishlist)
    InventorySystem.add_item(pdata, { kind = 'fort', id = fcfg.id, value = fcfg.value })
end

---给一件大红
local function add_red(pdata, id)
    InventorySystem.add_item(pdata, { kind = 'valuable', id = id, value = LootAndContracts.VALUABLES[id].value })
    HudBridge.play_sfx_2d('loot_red_drop', nil)
    HudBridge.broadcast(string.format('|cFFEF4444【大红】%s 拿到了 %s！|r', HudBridge.display_name(pdata), LootAndContracts.VALUABLES[id].name))
end

local function reward_carrier(killer)
    local target = killer or State.get_active_players()[1]
    if not target then
        return
    end
    local ids = {}
    for id in y3.util.sortPairs(TacticalDepth.ATTACHMENTS) do
        ids[#ids + 1] = id
    end
    AttachmentAndClass.attach_to_active_gun(target, ids[math.random(1, #ids)])
    add_fort(target, { 'turret_shotgun', 'turret_mg' })
    if State.uses_cash() and math.random() < TacticalDepth.LOOT_CARRIER.red_chance then
        add_red(target, 'cipher_drive')
    end
    HudBridge.broadcast('|cFF4ADE80【截杀成功】补给丧尸掉落了高阶配件与炮台。|r')
end

---突发无线电求救：限时赶到并守住下载
---@param near Point?
function WorldEvents.trigger_sos_event(near)
    if sos.active then
        return
    end
    local point = near and City.open_point(near:get_x() + 500, near:get_y()) or point_near_squad(900)
    if not point then
        return
    end
    sos.active, sos.point, sos.downloading = true, point, false
    sos.unit = Assets.create_fixture(y3.player.get_by_id(1), 'sos_radio', point, 0)
    HudBridge.play_sfx_2d('sos_beep', nil)
    HudBridge.spawn_vfx('flare_red_smoke', point, { scale = 1.2, time = 90 })
    HudBridge.broadcast(string.format('|cFF38BDF8【无线电求救】%s 发现失联小队的电台。90 秒内按 F 启动下载并守 %d 秒，全队获得三选一。|r',
        City.district_name(point:get_x(), point:get_y()), SOS_SECONDS))
    y3.ltimer.wait(90.0, function()
        if sos.active and sos.point == point and not sos.downloading then
            sos.active = false
            if sos.unit then
                sos.unit:remove()
            end
            HudBridge.broadcast('|cFF94A3B8求救信号已中断。|r')
        end
    end)
end

---刷卡 → 警报守点 → 开门发奖
local function open_vault(pdata, free)
    local vcfg = vault.cfg
    vault.opening = true
    HudBridge.play_sfx_3d('vault_alarm', vault.point, true)
    NoiseSystem.emit(vault.point, 2200, true)
    Soundscape.raise('vault', vcfg.alarm_sec)
    HudBridge.broadcast(string.format('|cFFFF9800【密室警报】%s 刷开了【%s】，顶住 %d 秒！|r',
        pdata.player:get_name(), vcfg.vault_name, vcfg.alarm_sec))
    ZombieAI.spawn_horde_staggered(vault.point, { 0, 120, 240 }, { walker = 14, runner = 6, riot = 3, boomer = 2 }, 950)

    y3.ltimer.wait(vcfg.alarm_sec, function()
        if State.ended then
            return
        end
        vault.opening = false
        if not State.ready(pdata) or pdata.hero:get_point():get_distance_with(vault.point) > VAULT_GUARD then
            if not free then
                pdata.keycards[vcfg.key_id] = pdata.keycards[vcfg.key_id] + 1
            end
            HudBridge.broadcast('密室守卫失败，持卡人必须留在门口。门禁卡已退回。')
            return
        end
        vault.opened = true
        if vault.unit then
            vault.unit:remove()
        end
        City.breach(vault.point:get_x(), vault.point:get_y(), 520)
        local guns = LootRoller.top_guns(State.current_map_cfg)
        WeaponSystem.equip(pdata, guns[math.random(1, #guns)], nil, true)
        add_fort(pdata, { 'turret_flamer', 'turret_gatling', 'turret_shotgun' })
        if State.uses_cash() and math.random() < vcfg.red_chance then
            add_red(pdata, 'perfect_serum')
            HudBridge.spawn_vfx('loot_red_beam', vault.point, { scale = 1.8, time = 4.0 })
        end
        HudBridge.broadcast(string.format('|cFF4ADE80【%s 已开启】获得顶级重器与防线炮台。|r', vcfg.vault_name))
        PerkSystem.offer_squad('开启隐藏密室：' .. vcfg.vault_name)
    end)
end

local function start_download()
    sos.downloading = true
    NoiseSystem.emit(sos.point, 1800, true)
    Soundscape.raise('sos', SOS_SECONDS)
    HudBridge.broadcast(string.format('|cFF38BDF8【下载启动】守住电台 %d 秒！|r', SOS_SECONDS))
    ZombieAI.spawn_horde_staggered(sos.point, { 0, 180 }, { walker = 12, runner = 6, hunter = 1 }, 900)
    y3.ltimer.wait(SOS_SECONDS, function()
        if State.ended then
            return
        end
        sos.active = false
        if sos.unit then
            sos.unit:remove()
        end
        local held = false
        for _, p in ipairs(State.get_active_players()) do
            held = held or (not p.downed and p.hero:get_point():get_distance_with(sos.point) <= SOS_GUARD)
        end
        if not held then
            HudBridge.broadcast('电台附近无人接收，下载失败。')
            return
        end
        for _, p in ipairs(State.get_active_players()) do
            State.award_cash(p, 2500)
        end
        HudBridge.broadcast(State.uses_cash() and '【数据回收完成】全队每人 +$2,500 并获得战术三选一。' or '【数据回收完成】全队获得战术三选一。')
        PerkSystem.offer_squad('完成突发无线电救援')
    end)
end

---@return string?
function WorldEvents.prompt(pdata)
    local here = pdata.hero:get_point()
    if vault.cfg and not vault.opened and not vault.opening and here:get_distance_with(vault.point) <= VAULT_REACH then
        local cards = pdata.keycards and pdata.keycards[vault.cfg.key_id] or 0
        return cards > 0 and 'F 刷卡开启' .. vault.cfg.vault_name or vault.cfg.vault_name .. '：缺门禁卡，C4 也能炸开'
    end
    if sos.active and not sos.downloading and here:get_distance_with(sos.point) <= SOS_REACH then
        return 'F 启动电台下载'
    end
end

---F 键：密室刷卡或电台下载
---@param pdata table
---@param force_vault boolean? 测试指令：无视距离和门禁卡
---@return boolean handled
function WorldEvents.try_interact_nearby(pdata, force_vault)
    local here = pdata.hero:get_point()
    if vault.cfg and not vault.opened and not vault.opening and (force_vault or here:get_distance_with(vault.point) <= VAULT_REACH) then
        local vcfg = vault.cfg
        if not force_vault then
            local cards = pdata.keycards and pdata.keycards[vcfg.key_id] or 0
            if cards <= 0 then
                HudBridge.notify(pdata.player, string.format('【%s】已锁死，需要 %s，也可以用 C4 炸开封门。',
                    vcfg.vault_name, Rarity.format(vcfg.key_rarity, vcfg.key_name)))
                -- 没卡时不拦截，让附近的箱子还能搜
                return false
            end
            pdata.keycards[vcfg.key_id] = cards - 1
        end
        open_vault(pdata, force_vault)
        return true
    end
    if sos.active and not sos.downloading and here:get_distance_with(sos.point) <= SOS_REACH then
        start_download()
        return true
    end
    return false
end

---启动事件总线监听（击杀特感掉钥匙卡 / 击杀补给丧尸爆奖）与定时随机事件调度
function WorldEvents.start()
    EventBus.on('crate_searched', function(ev)
        if not vault.opened and math.random() < 0.06 then
            WorldEvents.grant_keycard(ev.pdata)
        end
    end)
    EventBus.on('zombie_killed', function(ev)
        local zdata = ev.zdata
        local kpdata = ev.killer_pdata
        if not zdata then return end

        if zdata == carrier then
            carrier = nil
            reward_carrier(kpdata)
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
            if not fired_slots[idx] and State.elapsed_sec >= tsec then
                fired_slots[idx] = true
                WorldEvents.spawn_loot_carrier(nil)
            end
        end
        if not fired_slots.sos1 and State.elapsed_sec >= 9 * 60 then
            fired_slots.sos1 = true
            WorldEvents.trigger_sos_event(nil)
        end
    end)
end

return WorldEvents
