--[[
    《死城撤离（Deadzone Extract）》v1.3 主入口
    ================================================================
    融合 KK 平台热门图长线框架 + 我们独创的写实搜打撤阵地守尸潮核心玩法：
      - 3 大模式 ：standard（20~40分标准搜打撤）/ blitz（15分极限快撤）/ endless_hold（无尽死守每5波可撤）
      - 5 档难度 ：N1~N5 难度阶梯（N3+ 自动抽取 1~2 个随机战区变异词缀）
      - 3 张战区 ：图1 郊区隔离带 / 图2 重工业港口地铁 / 图3 零号军事研究所
      - 局内肉鸽 ：完成悬赏/抢空投/无尽清波弹出【战术三选一】（按 1/2/3 或 -pick 选择）
      - 真实实体 ：开局场景物资箱、中段军用补给空投、阵亡队友遗物包返还
      - 营地商城 ：5 种本局加强道具 + 起装 + 避难所永久升级 + 地图经验等级

    默认快捷键（操作模式 B：鼠标右键移动 + 自动锁敌开火）：
      [Q] 切换主/副武器       [R] 手动换弹
      [F] 智能交互（急救队友 > 遗物包/空投/真实箱 > 弹药箱/修墙/炮台补弹）
      [G] 部署防护墙/炮台     [V] 投掷手雷/震撼弹/烟雾弹/燃烧瓶
      [H] 使用绷带/急救箱     [T] 分弹药给附近队友     [X] 撤离点拉信号弹呼救
      [1/2/3] 确认选择“战术三选一”强化卡

    调试与模式指令：
      -mode <standard|blitz|endless_hold>   切换玩法模式
      -diff <1|2|3|4|5>                     切换 N1~N5 难度（N3+自动挂随机词缀）
      -map <1|2|3>                          切换战区地图
      -pick <1|2|3>                         选择三选一战术强化卡
      -airdrop                              立刻在战场呼叫一次军用补给空投测试
      -extract_now                          （无尽模式每5波窗口）立刻登机撤离
      -shop / -buy / -upgrade / -welfare / -gun / -armor / -throw / -fort / -extract / -bag / -night
]]

local ROOT = (...):match('^(.*)scripts%.') or ''

local Balance = require(ROOT .. 'configs.game_balance')
local Base = require(ROOT .. 'scripts.meta.base')
local Expedition = require(ROOT .. 'scripts.core.expedition')
local Defense = require(ROOT .. 'scripts.core.defense')
local EditorIDs           = require(ROOT .. 'configs.editor_ids')
local Fortifications      = require(ROOT .. 'configs.fortifications')
local MapsRoster          = require(ROOT .. 'configs.maps_roster')
local ModesAndPerks       = require(ROOT .. 'configs.modes_and_perks')
local State               = require(ROOT .. 'scripts.core.state')
local EventBus            = require(ROOT .. 'scripts.core.event_bus')
local HudBridge           = require(ROOT .. 'scripts.ui.hud_bridge')
local ArchiveSystem       = require(ROOT .. 'scripts.meta.archive_system')
local PlatformStore       = require(ROOT .. 'scripts.meta.platform_store')
local StashAndLoadout     = require(ROOT .. 'scripts.meta.stash_and_loadout')
local LobbyMeta           = require(ROOT .. 'scripts.meta.lobby_meta')
local InventorySystem     = require(ROOT .. 'scripts.core.inventory_system')
local WeaponSystem        = require(ROOT .. 'scripts.core.weapon_system')
local ArmorSystem         = require(ROOT .. 'scripts.core.armor_system')
local ThrowableSystem     = require(ROOT .. 'scripts.core.throwable_system')
local CampShop            = require(ROOT .. 'scripts.meta.camp_shop')
local ZombieAI            = require(ROOT .. 'scripts.core.zombie_ai')
local FortificationSystem = require(ROOT .. 'scripts.core.fortification_system')
local LootSystem          = require(ROOT .. 'scripts.core.loot_system')
local ContractSystem      = require(ROOT .. 'scripts.core.contract_system')
local ExtractionSystem    = require(ROOT .. 'scripts.core.extraction_system')
local SquadRescue         = require(ROOT .. 'scripts.core.squad_rescue')
local TimeDirector        = require(ROOT .. 'scripts.core.time_director')
local PerkSystem          = require(ROOT .. 'scripts.core.perk_system')
local AirdropAndCrates    = require(ROOT .. 'scripts.core.airdrop_and_crates')
local EndlessMode         = require(ROOT .. 'scripts.core.endless_mode')
local AttachmentAndClass  = require(ROOT .. 'scripts.core.attachment_and_class')
local HeatSystem          = require(ROOT .. 'scripts.core.heat_system')
local MapMechanics        = require(ROOT .. 'scripts.core.map_mechanics')
local WorldEvents         = require(ROOT .. 'scripts.core.world_events')

local Main = {}

---设置本局 N1~N5 难度并按要求抽取随机战区词缀
---@param level integer
function Main.set_difficulty(level)
    local lv = math.max(1, math.min(5, math.floor(level or 2)))
    local dcfg = ModesAndPerks.DIFFICULTIES[lv]
    State.difficulty_level = lv
    State.difficulty_cfg   = dcfg
    State.active_mutators  = {}

    local mut_names = {}
    if dcfg.mutator_count and dcfg.mutator_count > 0 then
        local keys = {}
        for k in y3.util.sortPairs(ModesAndPerks.MUTATORS) do
            keys[#keys + 1] = k
        end
        for _ = 1, dcfg.mutator_count do
            if #keys == 0 then break end
            local idx = math.random(1, #keys)
            local mk = keys[idx]
            table.remove(keys, idx)
            State.active_mutators[mk] = true
            mut_names[#mut_names + 1] = ModesAndPerks.MUTATORS[mk].name
        end
    end

    HudBridge.broadcast(string.format(
        '|cFFFACC15【难度已设定】%s（物资 ×%.2f | 大红 ×%.2f）%s|r',
        dcfg.name, dcfg.loot_mult, dcfg.red_mult,
        #mut_names > 0 and (' 词缀：' .. table.concat(mut_names, ' ')) or ''
    ))
end

---切换游戏模式（standard / blitz / endless_hold）
---@param mode_id string
function Main.select_mode(mode_id)
    local mcfg = ModesAndPerks.MODES[mode_id]
    if not mcfg then
        return false
    end
    State.game_mode_id  = mode_id
    State.game_mode_cfg = mcfg
    HudBridge.broadcast(string.format('|cFF38BDF8【模式切换】%s（%s）— %s|r', mcfg.name, mcfg.duration_hint, mcfg.desc))
    return true
end

---切换战区地图
---@param map_id integer
---@param force_ignore_lock boolean?
---@param caller_pdata table?
function Main.select_map(map_id, force_ignore_lock, caller_pdata)
    local mcfg = MapsRoster.LIST[map_id]
    if not mcfg then
        return false
    end
    if not force_ignore_lock and caller_pdata then
        local ok, reason = MapsRoster.is_unlocked(caller_pdata.profile, map_id)
        if not ok then
            HudBridge.notify(caller_pdata.player, '|cFFFF6B6B战区未解锁：' .. reason .. '|r')
            return false
        end
    end

    State.current_map_id  = map_id
    State.current_map_cfg = mcfg
    State.power_unlocked  = not (mcfg.rules and mcfg.rules.require_power_key)

    HudBridge.broadcast(string.format('|cFFFACC15=== 当前战区：%s（%s）===|r', mcfg.name, mcfg.duration_hint))
    HudBridge.broadcast('  · ' .. mcfg.unlocks_summary)
    HudBridge.broadcast('  · ' .. mcfg.removed_summary)

    for _, cid in ipairs(mcfg.default_contracts or {}) do
        ContractSystem.accept(cid)
    end
    MapMechanics.setup_for_current_map()
    WorldEvents.setup_for_current_map()
    return true
end

local function wire_callbacks()
    -- 全部跨模块协作统一经由确定性 EventBus 解耦，后续加成就/UI/新模式只需追加 EventBus.on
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
end

local function register_hotkeys()
    y3.config.sync.key = true
    y3.config.sync.mouse = true

    local function bind_key(key_name, handler)
        local key_code = y3.const.KeyboardKey[key_name]
        if not key_code then
            return
        end
        y3.game:event('键盘-按下', key_code, function(trg, data)
            local pdata = data.player and State.get_player(data.player:get_id())
            if State.started and State.ready(pdata) then
                if key_name ~= 'Y' and key_name ~= 'N' and key_name ~= 'Z'
                    and (pdata.search_box or y3.game.current_game_run_time() < math.max(pdata.busy_until,pdata.pinned_until)) then return end
                handler(pdata)
            end
        end)
    end

    bind_key('Z', function(p)
        p.hold_fire = not p.hold_fire
        p.focus = nil
        HudBridge.notify(p.player, p.hold_fire and '停止射击，按 Z 恢复。' or '自由开火。')
    end)
    bind_key('SPACE', WeaponSystem.focus_mouse)
    local function sneak(p)
        p.sneaking = not p.sneaking
        WeaponSystem.refresh_speed(p)
        HudBridge.notify(p.player, p.sneaking and '潜行，脚步声减弱。按 Z 可停火。' or '恢复正常移动。')
    end
    bind_key('LSHIFT', sneak)
    bind_key('RSHIFT', sneak)
    bind_key('E', Defense.activate)
    bind_key('Y', function(p) Defense.vote(p,true) end)
    bind_key('N', function(p) Defense.vote(p,false) end)
    bind_key('M', Expedition.route)
    bind_key('Q', function(p) WeaponSystem.switch_slot(p) end)
    bind_key('R', function(p) WeaponSystem.start_reload(p) end)
    bind_key('G', function(p) FortificationSystem.deploy_from_bag(p) end)
    bind_key('V', function(p) ThrowableSystem.throw(p, nil) end)
    bind_key('B', function(p) ThrowableSystem.cycle(p) end)
    bind_key('C', function(p) AttachmentAndClass.cast_active_skill(p) end)
    bind_key('K', function(p) ArmorSystem.use_armor_plate(p) end)
    bind_key('U', function(p)
        if not MapMechanics.use_bag_gadget(p, nil) then
            ArmorSystem.use_armor_plate(p)
        end
    end)
    bind_key('H', function(p) InventorySystem.use_medical(p) end)
    bind_key('T', function(p) InventorySystem.share_ammo_to_ally(p) end)
    bind_key('X', function(p) ExtractionSystem.call_extraction(p, nil, false) end)

    -- 数字键 KEY_1 / KEY_2 / KEY_3 快速选择“战术三选一”强化卡
    bind_key('KEY_1', function(p) PerkSystem.choose(p, 1) end)
    bind_key('KEY_2', function(p) PerkSystem.choose(p, 2) end)
    bind_key('KEY_3', function(p) PerkSystem.choose(p, 3) end)

    -- F 键智能交互：急救队友 > 图2配电箱合闸 > 密室刷卡/无线电 > 空投/遗物包/真实物资箱 > 弹药箱/修墙/炮台补弹
    bind_key('F', function(p)
        if SquadRescue.try_revive_nearby(p) then return end
        if MapMechanics.try_flip_power_switch(p, false) then return end
        if Expedition.interact(p) then return end
        if WorldEvents.try_interact_nearby(p, false) then return end
        if AirdropAndCrates.try_interact_nearby(p, LootSystem.start_search) then return end
        if FortificationSystem.interact_nearby(p) then return end
        HudBridge.notify(p.player,'附近没有交互目标，按 M 查看路线。')
    end)
end

local debug_only = {
    gadget=true, switch=true, carrier=true, keycard=true, vault=true, sos=true,
    airdrop=true, mock_pay=true, gun=true, armor=true, throw=true, fort=true, loot=true,
    extract=true, power=true, night=true, class=true,
}
local setup = { mode=true, diff=true, map=true, endless_site=true }
local camp = { pick_char=true, unlock_char=true, bring=true, bring_all_forts=true, buy=true, welfare=true, craft=true }

local function register_chat_commands()
    y3.game:event('玩家-发送消息', function(trg, data)
        local msg = data.str1 or ''
        local player = data.player
        if not player or msg:sub(1, 1) ~= '-' then
            return
        end
        local pdata = State.get_player(player:get_id())
        if not pdata then
            return
        end

        local cmd, arg1 = msg:match('^%-(%S+)%s*(%S*)')
        if not cmd or not State.ready(pdata) or (debug_only[cmd] and not Balance.debug_commands) then return end
        if setup[cmd] then
            if State.started or pdata.player_id ~= State.leader then
                HudBridge.notify(player,'仅队长可在整备期选择战区、模式和难度。')
                return
            end
            if cmd == 'map' then
                local id = tonumber(arg1)
                if not MapsRoster.LIST[id] then return end
                for _, ally in ipairs(State.get_active_players()) do
                    if not Balance.debug_commands and not MapsRoster.is_unlocked(ally.profile,id) then
                        HudBridge.broadcast(ally.player:get_name()..' 尚未解锁该战区。')
                        return
                    end
                end
                State.current_map_id = id
                HudBridge.broadcast('预选战区 '..MapsRoster.LIST[id].name)
            elseif cmd == 'diff' then
                State.difficulty_level = math.max(1,math.min(5,math.floor(tonumber(arg1) or 2)))
                HudBridge.broadcast('预选难度 N'..State.difficulty_level)
            elseif cmd == 'endless_site' then
                local sid = math.max(1, math.min(4, math.floor(tonumber(arg1) or 1)))
                State.endless_site_id = sid
                HudBridge.broadcast('无尽模式预选阵地 #' .. sid)
            else
                Main.select_mode(arg1)
            end
            return
        end
        if State.started and camp[cmd] then HudBridge.notify(player,'请在开局整备期备战。') return end
        if not State.started and (cmd == 'contract' or (debug_only[cmd] and cmd ~= 'mock_pay')) then return end
        if cmd == 'base' then
            Base.show(pdata)
        elseif cmd == 'build' then
            Base.build(pdata,arg1)
        elseif cmd == 'craft' then
            Base.craft(pdata,arg1)
        elseif cmd == 'route' and State.started then
            Expedition.route(pdata)
        elseif cmd == 'equip' and not pdata.search_box and y3.game.current_game_run_time() >= pdata.busy_until then
            WeaponSystem.equip_bag(pdata,tonumber(arg1) or 0)
        elseif cmd == 'safe' then
            InventorySystem.move_to_safe_box(pdata,tonumber(arg1) or 0)
        elseif cmd == 'drop' and y3.game.current_game_run_time() >= pdata.busy_until then
            local i = tonumber(arg1)
            local item = pdata.bag[i]
            if item and item.owner_pid == pdata.player_id and not pdata.search_box then
                table.remove(pdata.bag,i)
                WeaponSystem.refresh_speed(pdata)
                HudBridge.notify(player,'已丢弃 '..InventorySystem.describe_item(item))
            end
        elseif cmd == 'class' and arg1 ~= '' then
            AttachmentAndClass.select_class(pdata, arg1)
        elseif cmd == 'attach' and arg1 ~= '' then
            local bag_i = tonumber(arg1)
            if bag_i then
                AttachmentAndClass.attach_from_bag(pdata, bag_i)
            elseif Balance.debug_commands then
                AttachmentAndClass.attach_to_active_gun(pdata, arg1)
            end
        elseif cmd == 'use' then
            local bag_i = tonumber(arg1)
            if not MapMechanics.use_bag_gadget(pdata, bag_i) then
                ArmorSystem.use_armor_plate(pdata)
            end
        elseif cmd == 'repair_armor' then
            ArmorSystem.use_armor_plate(pdata)
        elseif cmd == 'skill' and State.started then
            AttachmentAndClass.cast_active_skill(pdata)
        elseif cmd == 'give' and State.started then
            InventorySystem.give_item_to_ally(pdata, tonumber(arg1) or 0)
        elseif cmd == 'deploy' and State.started and arg1 ~= '' then
            FortificationSystem.deploy_from_bag(pdata, arg1)
        elseif cmd == 'ebuy' and State.started then
            EndlessMode.buy_supply(pdata, arg1)
        elseif cmd == 'bp' then
            PlatformStore.print_battlepass(pdata)
        elseif cmd == 'gadget' and arg1 ~= '' then
            MapMechanics.use_gadget(pdata, arg1)
        elseif cmd == 'switch' then
            MapMechanics.try_flip_power_switch(pdata, true)
        elseif cmd == 'carrier' then
            WorldEvents.spawn_loot_carrier(pdata.hero:get_point())
        elseif cmd == 'keycard' then
            WorldEvents.grant_keycard(pdata)
        elseif cmd == 'vault' then
            WorldEvents.try_interact_nearby(pdata, true)
        elseif cmd == 'sos' then
            WorldEvents.trigger_sos_event(pdata.hero:get_point())
        elseif cmd == 'pick' then
            PerkSystem.choose(pdata, tonumber(arg1) or 1)
        elseif cmd == 'airdrop' then
            AirdropAndCrates.trigger_airdrop(pdata.hero:get_point())
        elseif cmd == 'extract_now' then
            EndlessMode.extract_now()
        elseif cmd == 'shop' then
            CampShop.print_shop(pdata)
        elseif cmd == 'mall' then
            PlatformStore.print_mall(pdata)
        elseif cmd == 'open_shop' and arg1 ~= '' then
            PlatformStore.request_buy(pdata, arg1)
        elseif cmd == 'mock_pay' and arg1 ~= '' then
            PlatformStore.mock_purchase(pdata, arg1)
        elseif cmd == 'lobby' then
            LobbyMeta.print_lobby(pdata)
        elseif cmd == 'stash' then
            StashAndLoadout.print_stash(pdata)
        elseif cmd == 'bring' then
            StashAndLoadout.bring_item(pdata, tonumber(arg1) or 1)
        elseif cmd == 'bring_all_forts' then
            StashAndLoadout.bring_all_forts(pdata)
        elseif cmd == 'sell' then
            StashAndLoadout.sell_item(pdata, tonumber(arg1) or 1)
        elseif (cmd == 'unlock_char' or cmd == 'pick_char') and arg1 ~= '' then
            LobbyMeta.unlock_character(pdata, arg1)
        elseif cmd == 'buy_bag' and arg1 ~= '' then
            LobbyMeta.buy_backpack(pdata, arg1)
        elseif cmd == 'unlock_gun' and arg1 ~= '' then
            LobbyMeta.unlock_gun_blueprint(pdata, arg1)
        elseif cmd == 'talent' and arg1 ~= '' then
            LobbyMeta.upgrade_talent(pdata, arg1)
        elseif cmd == 'buy' and arg1 ~= '' then
            CampShop.buy_item(pdata, arg1)
        elseif cmd == 'upgrade' and arg1 ~= '' then
            CampShop.upgrade_hideout(pdata, arg1)
        elseif cmd == 'welfare' then
            CampShop.claim_welfare_kit(pdata)
        elseif cmd == 'gun' and arg1 ~= '' then
            if not WeaponSystem.equip(pdata, arg1, nil, true) then
                HudBridge.notify(player, '未知枪械 ID：' .. arg1)
            end
        elseif cmd == 'armor' and arg1 ~= '' then
            if not ArmorSystem.equip(pdata, arg1) then
                HudBridge.notify(player, '未知护甲 ID')
            end
        elseif cmd == 'throw' then
            if arg1 ~= '' then ThrowableSystem.add(pdata, arg1, 1) end
            ThrowableSystem.throw(pdata, arg1 ~= '' and arg1 or nil)
        elseif cmd == 'fort' and arg1 ~= '' then
            local fcfg = Fortifications.get(arg1)
            if fcfg then
                InventorySystem.add_item(pdata, { kind = 'fort', id = fcfg.id, value = fcfg.value })
                HudBridge.notify(player, '已发放工事到背包（按 G 部署）：' .. fcfg.name)
            end
        elseif cmd == 'loot' then
            AirdropAndCrates.try_interact_nearby(pdata,LootSystem.start_search)
        elseif cmd == 'extract' then
            ExtractionSystem.call_extraction(pdata, tonumber(arg1) or 1, true)
        elseif cmd == 'power' then
            State.power_unlocked = true
            HudBridge.broadcast('|cFF4ADE80【主电源已启动】撤离停机坪呼救权限已开启！|r')
        elseif cmd == 'contract' then
            ContractSystem.accept(arg1 ~= '' and arg1 or 'clear_precinct')
        elseif cmd == 'bag' then
            InventorySystem.print_summary(pdata)
        elseif cmd == 'night' then
            TimeDirector.enter_night_phase()
        elseif cmd == 'help' then
            HudBridge.notify(player, '快捷键：Q切枪 R换弹 F交互 G摆工事 V扔雷 B切雷 C角色技能 K插板修甲 U用道具 H吃药 T分弹/滤芯 X撤离 1/2/3强化')
            HudBridge.notify(player, 'Z停火 Shift潜行 空格集火 M路线 E机关 Y加守 N撤离 · -bag -equip -attach -give -deploy -ebuy -bp -base -shop')
        end
    end)
end

local function spawn_squad()
    local sp = EditorIDs.points.squad_spawn
    local humans = State.get_human_players()
    State.human_count = math.max(1, #humans)

    for idx, player in ipairs(humans) do
        local offset_x = (idx - 1) * 140
        local spawn_pt = y3.point.create(sp.x + offset_x, sp.y, sp.z or 0)
        local hero = y3.unit.create_unit(player, EditorIDs.units.survivor_hero, spawn_pt, 0)
        if hero then
            hero:set_attr('最大生命', 220)
            hero:set_hp(220)
            hero:add_tag('survivor')
            player:select_unit(hero)
            y3.camera.set_camera_follow_unit(player, hero, 0, 0, 0)

            local profile = ArchiveSystem.load_profile(player)
            local pdata = State.init_player(player, hero, profile)
            State.leader = math.min(State.leader or pdata.player_id,pdata.player_id)
            Base.init(pdata)
            PerkSystem.ensure_mods(pdata)
            PlatformStore.apply_player_perks(pdata)
            LobbyMeta.apply_meta_bonuses_to_hero(pdata)
            WeaponSystem.equip(pdata, 'glock19', 1, true)
            WeaponSystem.equip(pdata, 'mp5k', 2, false)
            pdata.weapons[2].loan = true

            -- 应用 KK 平台地图等级永久福利（即使之前团灭攒的经验也有正反馈！）
            local map_lv, title = ModesAndPerks.calc_map_level(profile.map_exp or 0)
            if map_lv >= 12 then
                ArmorSystem.equip(pdata, 'kevlar_ii')
            else
                ArmorSystem.equip(pdata, 'police_vest')
            end
            if map_lv >= 2 then
                ThrowableSystem.add(pdata, 'frag_grenade', 1)
            end
            if map_lv >= 3 then
                InventorySystem.add_item(pdata, { kind = 'fort', id = 'wall_riot', value = 900 })
            end
            if map_lv >= 8 then
                pdata.safe_limit = pdata.safe_limit + 1
            end
            HudBridge.notify(player, string.format('欢迎归来！地图等级 Lv.%d【%s】', map_lv, title))
        end
    end
end

y3.game:event('游戏-初始化', function(trg, data)
    log.info('[Deadzone Extract] v1.3 正在初始化...')

    wire_callbacks()
    register_hotkeys()
    register_chat_commands()

    spawn_squad()
    PlatformStore.start()
    HudBridge.broadcast(string.format('整备 %d 秒 · 队长 P%d 可选 -map 1~3 / -diff 1~5 / -mode standard|blitz|endless_hold', Balance.lobby_seconds,State.leader or 1))
    HudBridge.broadcast('输入 -base 查看基地，-stash 查看仓库，-help 查看按键。')
    y3.ltimer.wait(Balance.lobby_seconds, function()
        Main.set_difficulty(State.difficulty_level)
        local endless = State.game_mode_id == 'endless_hold'
        if endless then
            State.current_map_id, State.current_map_cfg = 1, MapsRoster.get(1)
        else
            Main.select_map(State.current_map_id or 1, true, nil)
            -- 图 2 / 图 3 出发时自动将小队部署到对应战区独立入口
            if State.current_map_id > 1 then
                local sp = EditorIDs.get_point('squad_spawn', State.current_map_id)
                if sp then
                    for idx, p in ipairs(State.get_active_players()) do
                        if p.hero and p.hero:is_alive() then
                            p.hero:set_point(y3.point.create(sp.x + (idx - 1) * 140, sp.y, sp.z or 0))
                        end
                    end
                end
            end
        end
        State.started = true
        for _, p in ipairs(State.get_active_players()) do
            Base.supply(p)
            AttachmentAndClass.grant_class_starter_kit(p)
        end
        WeaponSystem.start()
        ArmorSystem.start()
        AttachmentAndClass.start_auras()
        ZombieAI.start()
        FortificationSystem.start()
        SquadRescue.start()
        TimeDirector.start()
        if endless then
            EndlessMode.start()
        else
            ExtractionSystem.start()
            HeatSystem.start()
            MapMechanics.start()
            WorldEvents.start()
            AirdropAndCrates.spawn_map_crates()
            Expedition.start()
            HudBridge.broadcast('靠近物资箱按 F 搜索，Z 停火，Shift 潜行，空格集火。按 M 规划路线，X 呼救。')
        end
    end)
end)

return Main
