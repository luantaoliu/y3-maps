--[[
    《死城撤离 Deadzone Extract》主入口
    ================================================================
    整备期：小队在营地选城市、模式、种子并备战。
    出发时：定种子 → 生成城市 → 建立反应世界 → 投放物件与机关 → 启动各系统。
    键位见 scripts/input/hotkeys.lua，聊天指令见 scripts/input/commands.lua。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Growth = require(ROOT .. 'scripts.meta.rogue_growth')
local Balance             = require(ROOT .. 'configs.game_balance')
local MapsRoster          = require(ROOT .. 'configs.maps_roster')
local ModesAndPerks       = require(ROOT .. 'configs.modes_and_perks')
local LootAndContracts    = require(ROOT .. 'configs.loot_and_contracts')
local Weapons             = require(ROOT .. 'configs.weapons')
local State               = require(ROOT .. 'scripts.core.state')
local Seeds               = require(ROOT .. 'scripts.core.seeds')
local Assets              = require(ROOT .. 'scripts.core.assets')
local City                = require(ROOT .. 'scripts.core.city')
local WorldSim            = require(ROOT .. 'scripts.core.world_sim')
local Tuning              = require(ROOT .. 'scripts.core.tuning')
local EventBus            = require(ROOT .. 'scripts.core.event_bus')
local HudBridge           = require(ROOT .. 'scripts.ui.hud_bridge')
local LobbyUI             = require(ROOT .. 'scripts.ui.lobby_ui')
local Base                = require(ROOT .. 'scripts.meta.base')
local ArchiveSystem       = require(ROOT .. 'scripts.meta.archive_system')
local PlatformStore       = require(ROOT .. 'scripts.meta.platform_store')
local Missions            = require(ROOT .. 'scripts.meta.missions')
local LobbyMeta           = require(ROOT .. 'scripts.meta.lobby_meta')
local CampShop            = require(ROOT .. 'scripts.meta.camp_shop')
local InventorySystem     = require(ROOT .. 'scripts.core.inventory_system')
local WeaponSystem        = require(ROOT .. 'scripts.core.weapon_system')
local ArmorSystem         = require(ROOT .. 'scripts.core.armor_system')
local ThrowableSystem     = require(ROOT .. 'scripts.core.throwable_system')
local ZombieAI            = require(ROOT .. 'scripts.core.zombie_ai')
local FortificationSystem = require(ROOT .. 'scripts.core.fortification_system')
local ContractSystem      = require(ROOT .. 'scripts.core.contract_system')
local ExtractionSystem    = require(ROOT .. 'scripts.core.extraction_system')
local SquadRescue         = require(ROOT .. 'scripts.core.squad_rescue')
local TimeDirector        = require(ROOT .. 'scripts.core.time_director')
local PerkSystem          = require(ROOT .. 'scripts.core.perk_system')
local AirdropAndCrates    = require(ROOT .. 'scripts.core.airdrop_and_crates')
local EndlessMode         = require(ROOT .. 'scripts.core.endless_mode')
local AttachmentAndClass  = require(ROOT .. 'scripts.core.attachment_and_class')
local NoiseSystem         = require(ROOT .. 'scripts.core.noise_system')
local HeatSystem          = require(ROOT .. 'scripts.core.heat_system')
local MapMechanics        = require(ROOT .. 'scripts.core.map_mechanics')
local StreetProps         = require(ROOT .. 'scripts.core.street_props')
local StrikeSystem        = require(ROOT .. 'scripts.core.strike_system')
local ThreatDirector      = require(ROOT .. 'scripts.core.threat_director')
local HordeDirector       = require(ROOT .. 'scripts.core.horde_director')
local Wardrobe            = require(ROOT .. 'scripts.core.wardrobe')
local Safehouse           = require(ROOT .. 'scripts.core.safehouse')
local AlarmGates          = require(ROOT .. 'scripts.core.alarm_gates')
local WorldEvents         = require(ROOT .. 'scripts.core.world_events')
local Expedition          = require(ROOT .. 'scripts.core.expedition')
local Hotkeys             = require(ROOT .. 'scripts.input.hotkeys')
local Commands            = require(ROOT .. 'scripts.input.commands')

local Session = require(ROOT .. 'scripts.core.session')
local RaidUI = require(ROOT .. 'scripts.ui.raid_ui')
local Main = {}

local SQUAD_GAP = 140
local lobby_tick = nil

local function stop_lobby_timers()
    if lobby_tick then lobby_tick:remove() lobby_tick = nil end
end

local function squad_can_enter(map_id)
    for _, ally in ipairs(State.get_active_players()) do
        local ok, reason = MapsRoster.is_unlocked(ally.profile, map_id)
        if not Balance.debug_commands and not ok then
            HudBridge.broadcast(ally.player:get_name() .. ' 尚未解锁该城市。' .. reason)
            return false
        end
    end
    return true
end

local function select_map(pdata, map_id)
    if State.started or pdata.player_id ~= State.leader then return false end
    local cfg = map_id and MapsRoster.LIST[map_id]
    if not cfg or not squad_can_enter(map_id) then return false end
    if State.game_mode_id == 'endless_hold' and map_id ~= 1 then
        HudBridge.broadcast('无尽模式固定在滨海都会，请先切换模式。')
        return false
    end
    if State.current_map_id ~= map_id then State.lobby_ready = {} end
    State.current_map_id = map_id
    LobbyUI.refresh_all()
    HudBridge.broadcast(string.format('预选 %s · %s', cfg.name, cfg.difficulty.name))
    return true
end

local function select_mode(pdata, mode_id)
    if State.started or pdata.player_id ~= State.leader then return false end
    local mcfg = ModesAndPerks.MODES[mode_id]
    if not mcfg then return false end
    if State.game_mode_id ~= mode_id then State.lobby_ready = {} end
    if mode_id == 'endless_hold' then State.current_map_id = 1 end
    State.game_mode_id, State.game_mode_cfg = mode_id, mcfg
    LobbyUI.refresh_all()
    HudBridge.broadcast(string.format('|cFF38BDF8【模式】%s（%s）%s|r', mcfg.name, mcfg.duration_hint, mcfg.desc))
    return true
end

function Main.toggle_ready(pdata)
    if State.started or not pdata or pdata.left or pdata.offline then return end
    for _, ally in y3.util.sortPairs(State.players) do
        if ally.offline and not ally.left then
            HudBridge.notify(pdata.player, '等待掉线队员重连，最多保留席位 60 秒。')
            return
        end
    end
    local pid = pdata.player_id
    State.lobby_ready[pid] = not State.lobby_ready[pid]
    local active = State.get_active_players()
    local ready = 0
    for _, ally in ipairs(active) do
        if State.lobby_ready[ally.player_id] then
            ready = ready + 1
        end
    end
    HudBridge.broadcast(string.format('%s %s（已准备 %d/%d）',
        HudBridge.display_name(pdata), State.lobby_ready[pid] and '已准备就绪' or '取消了准备', ready, #active))
    LobbyUI.refresh_all()
    if #active > 0 and ready >= #active then
        if not squad_can_enter(State.current_map_id) then
            State.lobby_ready = {}
            LobbyUI.refresh_all()
            return
        end
        HudBridge.broadcast('|cFF4ADE80全员准备就绪，立即出征！|r')
        Main.depart()
    end
end

-- ============================================================================
-- 跨模块接线：系统之间不直接互相引用的回调都在这里注入
-- ============================================================================

local function wire_callbacks()
    EventBus.clear()
    EventBus.on('zombie_killed', function(ev)
        ContractSystem.on_zombie_killed(ev.zdata)
        if ev.zdata.cfg.is_boss then
            Missions.add(ev.killer_pdata, 'bosses')
        elseif ev.zdata.cfg.is_special then
            Missions.add(ev.killer_pdata, 'specials')
        end
    end)
    EventBus.on('crate_searched', function(ev)
        Base.salvage(ev.pdata)
        Missions.add(ev.pdata, 'crates')
        ContractSystem.on_crate_searched(ev.pdata, ev.zone_id)
    end)
    EventBus.on('airdrop_requested', function()
        AirdropAndCrates.trigger_airdrop(nil)
    end)
    EventBus.on('player_confirmed_death', function(ev)
        AirdropAndCrates.drop_ally_relic_bag(ev.pdata, ev.point)
    end)
    EventBus.on('fort_deployed', function(ev)
        Missions.add(ev.pdata, 'forts')
        ContractSystem.on_fort_deployed()
    end)

    ExtractionSystem.on_check_match_end          = SquadRescue.check_match_end
    EndlessMode.on_check_match_end               = SquadRescue.check_match_end
    CampShop.equip_armor_fn                      = ArmorSystem.equip
    LobbyMeta.on_character_changed               = Wardrobe.dress -- 整备期换角色，站在营地里的人当场换装
    ArmorSystem.on_armor_changed                 = WeaponSystem.refresh_speed
    AttachmentAndClass.on_refresh_speed          = WeaponSystem.refresh_speed
    AttachmentAndClass.on_repair_forts_in_radius = FortificationSystem.rearm_and_repair_in_radius
    MapMechanics.on_refresh_speed                = WeaponSystem.refresh_speed
    MapMechanics.on_spawn_ambush                 = ZombieAI.spawn_horde_staggered
    HeatSystem.on_spawn_horde                    = ZombieAI.spawn_horde_staggered
    WorldSim.on_player_mobility                  = WeaponSystem.refresh_speed
    WorldSim.on_breach = function()
        AlarmGates.on_breach()
        Safehouse.on_breach()
    end
    NoiseSystem.on_growl = function(point)
        HudBridge.play_sfx_3d('zombie_growl', point, false, 'growl')
    end
    Tuning.owns_module = function(pdata, module_id)
        return pdata.owned_modules ~= nil and pdata.owned_modules[module_id] == true
    end
    Commands.on_select_map = select_map
    Commands.on_select_mode = select_mode
    Commands.on_toggle_ready       = Main.toggle_ready
    LobbyUI.on_toggle_ready        = Main.toggle_ready
    LobbyUI.on_select_map          = select_map
    LobbyUI.on_select_mode         = select_mode
    PlatformStore.on_store_updated = function(pdata)
        ArchiveSystem.save_profile(pdata.player, pdata.profile)
        LobbyUI.refresh_player(pdata)
    end
end

-- ============================================================================
-- 整备期
-- ============================================================================

---地图等级福利
---@return integer level, string title
local function grant_level_rewards(pdata)
    local level, title = ModesAndPerks.calc_map_level(pdata.profile.map_exp or 0)
    ArmorSystem.equip(pdata, level >= 12 and 'kevlar_ii' or Balance.PLAYER.starter_armor)
    if level >= 2 then
        ThrowableSystem.add(pdata, 'frag_grenade', 1)
    end
    if level >= 3 then
        InventorySystem.add_item(pdata, { kind = 'fort', id = 'wall_riot', value = 900 })
    end
    if level >= 8 then
        pdata.safe_limit = pdata.safe_limit + 1
    end
    return level, title
end

local function spawn_squad()
    local humans = State.get_human_players()
    State.human_count = math.max(1, #humans)
    for idx, player in ipairs(humans) do
        local hero = Assets.camp_hero(player, y3.point.create((idx - 1) * SQUAD_GAP, 0, 0))
        if hero then
            hero:set_attr('最大生命', Balance.PLAYER.base_max_hp)
            hero:set_hp(Balance.PLAYER.base_max_hp)
            hero:add_tag('survivor')
            player:select_unit(hero)
            y3.camera.set_camera_follow_unit(player, hero, 0, 0, 0)

            local pdata = State.init_player(player, hero, ArchiveSystem.load_profile(player))
            State.leader = math.min(State.leader or pdata.player_id, pdata.player_id)
            Base.init(pdata)
            PerkSystem.ensure_mods(pdata)
            PlatformStore.apply_player_perks(pdata)
            LobbyMeta.apply_meta_bonuses_to_hero(pdata)
            WeaponSystem.equip(pdata, Balance.PLAYER.starter_weapon, 1, true)
            WeaponSystem.equip(pdata, 'mp5k', 2, false)
            pdata.weapons[2].loan = true
            WeaponSystem.set_attack_locked(pdata, true)
            local level, title = grant_level_rewards(pdata)
            HudBridge.notify(player, string.format('欢迎归来！地图等级 Lv.%d【%s】', level, title))
        end
    end
end

-- ============================================================================
-- 出发
-- ============================================================================

---按城市定级抽取本局词缀
local function draw_mutators(difficulty)
    State.active_mutators = {}
    local pool, names = {}, {}
    for i, id in ipairs(difficulty.mutator_pool) do
        pool[i] = id
    end
    for _ = 1, math.min(difficulty.mutator_count, #pool) do
        local id = table.remove(pool, math.random(1, #pool))
        State.active_mutators[id] = true
        names[#names + 1] = ModesAndPerks.MUTATORS[id].name
    end
    return names
end

local function announce(map_cfg, mutators)
    HudBridge.broadcast(string.format('|cFFFACC15=== %s · %s · %s ===|r', map_cfg.name, map_cfg.difficulty.name, Seeds.label()))
    HudBridge.broadcast('  · ' .. map_cfg.unlocks_summary)
    HudBridge.broadcast('  · ' .. map_cfg.removed_summary)
    if #mutators > 0 then
        HudBridge.broadcast('|cFFFF9800  · 本局词缀：' .. table.concat(mutators, ' ') .. '|r')
    end
end

---定种子、生成城市、建立反应世界
---@param map_id integer
function Main.build_world(map_id)
    local map_cfg = MapsRoster.get(map_id)
    State.current_map_id  = map_id
    State.current_map_cfg = map_cfg
    State.difficulty_cfg  = map_cfg.difficulty
    State.power_unlocked  = not map_cfg.rules.require_power_key
    State.air_strikes     = 0

    Seeds.roll()
    Assets.map_id = map_id
    City.generate(map_cfg, Seeds.terrain)
    map_cfg = City.map_cfg
    State.current_map_cfg = map_cfg
    WorldSim.create()
    City.build()
    StreetProps.spawn_all()
    WorldSim.fill_standing_water(map_cfg)
    announce(map_cfg, draw_mutators(map_cfg.difficulty))
end

local function deploy_squad()
    local entry = City.landmark('squad_spawn')
    for idx, pdata in ipairs(State.get_active_players()) do
        -- 避难所不大，两两一排站开
        pdata.hero:set_point(City.open_point(entry.x + (idx - 1) % 2 * SQUAD_GAP, entry.y + (idx - 1) // 2 * SQUAD_GAP))
        if not State.uses_cash() then Growth.prepare(pdata,WeaponSystem,ArmorSystem) end
        WorldSim.enlist_player(pdata)
        Wardrobe.dress(pdata)
        if State.uses_cash() then Base.supply(pdata) end
        AttachmentAndClass.grant_class_starter_kit(pdata)
        if Tuning.flag(pdata, 'full_start_ammo') then
            for slot = 1, 2 do
                local gun = pdata.weapons[slot]
                local ammo_type = gun and Weapons.get(gun.weapon_id).ammo_type
                if ammo_type then
                    InventorySystem.add_ammo(pdata, ammo_type, LootAndContracts.AMMO[ammo_type].max_carry * 2)
                end
            end
        end
    end
end

local function start_common()
    WorldSim.start()
    WeaponSystem.start()
    ArmorSystem.start()
    AttachmentAndClass.start_auras()
    ZombieAI.start()
    FortificationSystem.start()
    SquadRescue.start()
    TimeDirector.start()
    ThreatDirector.start()
end

local function start_raid(map_cfg)
    for _, cid in ipairs(map_cfg.default_contracts) do
        ContractSystem.accept(cid)
    end
    MapMechanics.setup_for_current_map()
    WorldEvents.setup_for_current_map()
    StrikeSystem.setup()
    AirdropAndCrates.spawn_map_crates()
    ExtractionSystem.start()
    HeatSystem.start()
    MapMechanics.start()
    WorldEvents.start()
    Expedition.start()
    AlarmGates.setup()
    Safehouse.start()
    HordeDirector.start()
    HudBridge.broadcast('大街多半堵着，钻小巷、穿楼绕过去；撬开警报闸门能抄近路，但会引来尸潮。')
    HudBridge.broadcast('靠近物资箱按 F 搜索，Z 停火，Shift 潜行，空格集火。按 M 看战术地图，X 呼救。')
end

function Main.depart()
    if State.started then return end
    stop_lobby_timers()
    LobbyUI.hide_all()
    local endless = State.game_mode_id == 'endless_hold'
    Main.build_world(endless and 1 or State.current_map_id)
    deploy_squad()
    State.started = true
    RaidUI.prompt = Hotkeys.prompt
    RaidUI.start()
    HudBridge.on_refresh = RaidUI.refresh
    start_common()
    if endless then
        EndlessMode.start()
    else
        start_raid(State.current_map_cfg)
    end
end

y3.game:event('游戏-初始化', function()
    log.info('[Deadzone Extract] 正在初始化...')
    State.lobby_ready = {}
    wire_callbacks()
    Session.register()
    Hotkeys.register()
    Commands.register()
    spawn_squad()
    PlatformStore.start()
    LobbyUI.show_all()
    HudBridge.broadcast('队长选择战区和模式，全员点准备或输入 -ready 后出发。没有时间限制。')
    HudBridge.broadcast('输入 -lobby 看局外成长，-base 看基地，-stash 看仓库，-mall 看商城，-help 看按键。')
    lobby_tick = y3.ltimer.loop(1.0, function()
        if State.started then
            stop_lobby_timers()
            return
        end
        LobbyUI.refresh_all()
    end)
end)

return Main
