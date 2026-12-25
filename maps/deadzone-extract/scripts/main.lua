--[[
    《死城撤离 Deadzone Extract》主入口
    ================================================================
    整备期：小队在营地选城市、模式、种子并备战。
    出发时：定种子 → 生成城市 → 建立反应世界 → 投放物件与机关 → 启动各系统。
    键位见 scripts/input/hotkeys.lua，聊天指令见 scripts/input/commands.lua。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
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
local Base                = require(ROOT .. 'scripts.meta.base')
local ArchiveSystem       = require(ROOT .. 'scripts.meta.archive_system')
local PlatformStore       = require(ROOT .. 'scripts.meta.platform_store')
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
local WorldEvents         = require(ROOT .. 'scripts.core.world_events')
local Expedition          = require(ROOT .. 'scripts.core.expedition')
local Hotkeys             = require(ROOT .. 'scripts.input.hotkeys')
local Commands            = require(ROOT .. 'scripts.input.commands')

local Main = {}

local SQUAD_GAP = 140

-- ============================================================================
-- 跨模块接线：系统之间不直接互相引用的回调都在这里注入
-- ============================================================================

local function wire_callbacks()
    EventBus.clear()
    EventBus.on('zombie_killed', function(ev)
        ContractSystem.on_zombie_killed(ev.zdata)
    end)
    EventBus.on('crate_searched', function(ev)
        Base.salvage(ev.pdata)
        ContractSystem.on_crate_searched(ev.pdata, ev.zone_id)
    end)
    EventBus.on('airdrop_requested', function()
        AirdropAndCrates.trigger_airdrop(nil)
    end)
    EventBus.on('player_confirmed_death', function(ev)
        AirdropAndCrates.drop_ally_relic_bag(ev.pdata, ev.point)
    end)
    EventBus.on('fort_deployed', function()
        ContractSystem.on_fort_deployed()
    end)

    ExtractionSystem.on_check_match_end          = SquadRescue.check_match_end
    EndlessMode.on_check_match_end               = SquadRescue.check_match_end
    CampShop.equip_armor_fn                      = ArmorSystem.equip
    ArmorSystem.on_armor_changed                 = WeaponSystem.refresh_speed
    AttachmentAndClass.on_refresh_speed          = WeaponSystem.refresh_speed
    AttachmentAndClass.on_repair_forts_in_radius = FortificationSystem.rearm_and_repair_in_radius
    MapMechanics.on_refresh_speed                = WeaponSystem.refresh_speed
    MapMechanics.on_spawn_ambush                 = ZombieAI.spawn_horde_staggered
    HeatSystem.on_spawn_horde                    = ZombieAI.spawn_horde_staggered
    WorldSim.on_player_mobility                  = WeaponSystem.refresh_speed
    NoiseSystem.on_growl = function(point)
        HudBridge.play_sfx_3d('zombie_growl', point, false, 'growl')
    end
    Tuning.owns_module = function(pdata, module_id)
        return pdata.owned_modules ~= nil and pdata.owned_modules[module_id] == true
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
        local hero = Assets.create_unit(player, 'survivor_hero', y3.point.create((idx - 1) * SQUAD_GAP, 0, 0), 0)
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
    WorldSim.create()
    City.build()
    StreetProps.spawn_all()
    WorldSim.fill_standing_water(map_cfg)
    announce(map_cfg, draw_mutators(map_cfg.difficulty))
end

---换上已拥有的皮肤或角色模型，都没绑定就保持物编原样
local function dress(pdata)
    local model
    for _, skin in ipairs({ 'skin_gold_tracer', 'skin_blackhawk_flare' }) do
        if not model and PlatformStore.has_sku(pdata.player, skin) then
            model = Assets.id('models', skin)
        end
    end
    model = model or Assets.id('models', 'char_' .. pdata.class_id)
    if model then
        pdata.hero:replace_model(model)
    end
end

local function deploy_squad()
    local entry = City.landmark('squad_spawn')
    for idx, pdata in ipairs(State.get_active_players()) do
        pdata.hero:set_point(City.open_point(entry.x + (idx - 1) * SQUAD_GAP, entry.y))
        WorldSim.enlist_player(pdata)
        dress(pdata)
        Base.supply(pdata)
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
    HudBridge.broadcast('靠近物资箱按 F 搜索，Z 停火，Shift 潜行，空格集火。按 M 规划路线，X 呼救。')
end

function Main.depart()
    local endless = State.game_mode_id == 'endless_hold'
    Main.build_world(endless and 1 or State.current_map_id)
    deploy_squad()
    State.started = true
    start_common()
    if endless then
        EndlessMode.start()
    else
        start_raid(State.current_map_cfg)
    end
end

y3.game:event('游戏-初始化', function()
    log.info('[Deadzone Extract] 正在初始化...')
    wire_callbacks()
    Hotkeys.register()
    Commands.register()
    spawn_squad()
    PlatformStore.start()
    HudBridge.broadcast(string.format('整备 %d 秒 · 队长 P%d 可选 -map 1~3 / -mode standard|blitz|endless_hold / -seed 六位数字',
        Balance.lobby_seconds, State.leader or 1))
    HudBridge.broadcast('输入 -base 查看基地，-stash 查看仓库，-help 查看按键。')
    y3.ltimer.wait(Balance.lobby_seconds, Main.depart)
end)

return Main
