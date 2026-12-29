--[[
    聊天指令表
    ================================================================
    phase  setup 仅队长、仅整备期   camp 仅整备期   raid 仅开局后   不写则随时可用
    debug  只有 GameBalance.debug_commands 打开时可用
    idle   读条或被压制时不响应
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Growth = require(ROOT .. 'scripts.meta.rogue_growth')
local Zombies = require(ROOT .. 'configs.zombies')
local ProgressRules = require(ROOT .. 'configs.rogue_progress')
local ItemInfo = require(ROOT .. 'scripts.ui.item_info')
local MerchantUI = require(ROOT .. 'scripts.ui.merchant')
local RogueGear = require(ROOT .. 'configs.rogue_gear')
local RogueRaid = require(ROOT .. 'scripts.core.rogue_raid')
local Equipment = require(ROOT .. 'scripts.core.rogue_equipment')
local Balance             = require(ROOT .. 'configs.game_balance')
local Fortifications      = require(ROOT .. 'configs.fortifications')
local State               = require(ROOT .. 'scripts.core.state')
local Seeds               = require(ROOT .. 'scripts.core.seeds')
local Channel             = require(ROOT .. 'scripts.core.channel')
local HudBridge           = require(ROOT .. 'scripts.ui.hud_bridge')
local Base                = require(ROOT .. 'scripts.meta.base')
local PlatformStore       = require(ROOT .. 'scripts.meta.platform_store')
local StashAndLoadout     = require(ROOT .. 'scripts.meta.stash_and_loadout')
local LobbyMeta           = require(ROOT .. 'scripts.meta.lobby_meta')
local CampShop            = require(ROOT .. 'scripts.meta.camp_shop')
local InventorySystem     = require(ROOT .. 'scripts.core.inventory_system')
local WeaponSystem        = require(ROOT .. 'scripts.core.weapon_system')
local ArmorSystem         = require(ROOT .. 'scripts.core.armor_system')
local ThrowableSystem     = require(ROOT .. 'scripts.core.throwable_system')
local FortificationSystem = require(ROOT .. 'scripts.core.fortification_system')
local AttachmentAndClass  = require(ROOT .. 'scripts.core.attachment_and_class')
local ContractSystem      = require(ROOT .. 'scripts.core.contract_system')
local ExtractionSystem    = require(ROOT .. 'scripts.core.extraction_system')
local TimeDirector        = require(ROOT .. 'scripts.core.time_director')
local PerkSystem          = require(ROOT .. 'scripts.core.perk_system')
local AirdropAndCrates    = require(ROOT .. 'scripts.core.airdrop_and_crates')
local EndlessMode         = require(ROOT .. 'scripts.core.endless_mode')
local MapMechanics        = require(ROOT .. 'scripts.core.map_mechanics')
local WorldEvents         = require(ROOT .. 'scripts.core.world_events')
local Expedition          = require(ROOT .. 'scripts.core.expedition')
local Wardrobe            = require(ROOT .. 'scripts.core.wardrobe')

local Commands = {}

---@type table<string, table>
local LIST = {}

-- ============================================================================
-- 开局设置（队长）
-- ============================================================================

LIST.growth={run=Growth.describe}
for _,action in ipairs({'starter','role','train','explore'}) do
    LIST[action]={phase='camp',run=function(p,arg)
        if State.uses_cash() then return HudBridge.notify(p.player,'请队长先开启 -rogue 撤离模式。') end
        local _,message=Growth.change(p,action,arg)
        HudBridge.notify(p.player,message)
    end}
end

LIST.codex = { allow_inactive=true, run=function(p)
    local saved = p.profile.roguelike
    if not saved then return HudBridge.notify(p.player, '成功撤离后收录携带的装备和击败的头目。') end
    local names, goals = {}, {}
    for key in y3.util.sortPairs(saved.codex) do
        local kind, id = key:match('^([^/]+)/(.+)$')
        if kind == 'boss' then
            names[#names+1] = Zombies.LIST[id] and Zombies.LIST[id].name or id
        elseif RogueGear.unique(id) then
            names[#names+1] = RogueGear.unique(id).name
        else
            names[#names+1] = ItemInfo.of({kind=kind,id=id}).name
        end
    end
    for _, cfg in ipairs(ProgressRules.achievements) do
        goals[#goals+1] = cfg.name .. ' ' .. (saved.counters[cfg.id] or 0) .. '/' .. cfg.required
    end
    HudBridge.notify(p.player, '图鉴 ' .. #names .. '  ' .. table.concat(names, '、'))
    HudBridge.notify(p.player, table.concat(goals, '  '))
end }

LIST.rogue = { phase='setup', run=function()
    HudBridge.broadcast('当前已直接采用新版玩法，无需再输入 -rogue，直接点准备或输入 -ready 出发即可。')
end }

local function gear_command(fn)
    return {phase='raid', idle=true, run=function(p, arg)
        if not p.rogue then return end
        local _, message = fn(p, arg)
        if message then HudBridge.notify(p.player, message) end
    end}
end

LIST.trade = gear_command(function(p, arg) MerchantUI.action(p, 'buy', tonumber(arg)) end)
LIST.offer = gear_command(function(p, arg) MerchantUI.action(p, 'offer', tonumber(arg)) end)
LIST.reroll = gear_command(function(p) MerchantUI.action(p, 'reroll') end)
LIST.confirm = gear_command(function(p) MerchantUI.action(p, 'confirm') end)

LIST.gear = gear_command(function(p)
    local worn = p.rogue.accessories
    local gun = p.weapons[p.active_slot]
    local lines = {string.format('手持枪配件 %d/%d，饰品 %d/%d', Equipment.count(gun),
        Equipment.limit(gun), #worn, p.rogue.capacity)}
    for _, key in ipairs(RogueGear.attachment_slots) do
        local id = gun.attachments and gun.attachments[key]
        if id then lines[#lines+1] = key .. ' ' .. id end
    end
    for i, item in ipairs(worn) do lines[#lines+1] = i .. ' ' .. RogueGear.accessories[item.id].name end
    for _, bar in ipairs(RogueGear.bars) do
        local slots = Equipment.shortcuts(p, bar)
        for i=1,bar.capacity do
            if slots[i] then
                lines[#lines+1] = '-' .. bar.command .. ' ' .. i .. ' ' .. InventorySystem.describe_item(slots[i])
            end
        end
    end
    lines[#lines+1] = '-bind 背包格号（再绑取消）'
    lines[#lines+1] = '-detach 部位 / -transfer 另一把枪格号 / -unwear 饰品格号'
    return true, table.concat(lines, '\n')
end)
LIST.bind = gear_command(function(p, arg) return Equipment.bind(p, tonumber(arg)) end)
local shortcut_actions = {
    fort = function(p, item) return FortificationSystem.deploy_from_bag(p, item.id, item) end,
    gadget = function(p, _, i) return MapMechanics.use_bag_gadget(p, i) end,
    trigger_item = function(p, _, i) return RogueRaid.use(p, i) end,
    heal = function(p, item) return InventorySystem.use_medical(p, item.id, item) end,
    repair = function(p, item) return ArmorSystem.use_armor_plate(p, item) end,
}
for _, bar in ipairs(RogueGear.bars) do
    LIST[bar.command] = gear_command(function(p, arg)
        local item = Equipment.shortcuts(p, bar)[tonumber(arg)]
        if not item then return false, '空快捷位，输入 -bind 背包格号绑定。' end
        local action = item.kind == 'consumable' and bar.consumables[item.id] or item.kind
        return shortcut_actions[action](p, item, InventorySystem.index_of(p, item))
    end)
end
LIST.wear = gear_command(function(p, arg) return Equipment.wear(p, tonumber(arg)) end)
LIST.unwear = gear_command(function(p, arg) return Equipment.unwear(p, tonumber(arg)) end)
LIST.detach = gear_command(Equipment.detach)
LIST.transfer = gear_command(function(p, arg) return Equipment.transfer(p, tonumber(arg), p.active_slot) end)
LIST.use_secret = gear_command(function(p, arg) return RogueRaid.use(p, tonumber(arg)) end)
LIST.wear_armor = gear_command(function(p, arg) return ArmorSystem.equip_bag(p, tonumber(arg)) end)

LIST.map = { phase = 'setup', run = function(p, arg)
    Commands.on_select_map(p, math.tointeger(tonumber(arg)))
end }

LIST.mode = { phase = 'setup', run = function(p, arg)
    Commands.on_select_mode(p, arg)
end }

LIST.endless_site = { phase = 'setup', run = function(_, arg)
    State.endless_site_id = math.max(1, math.min(4, math.floor(tonumber(arg) or 1)))
    HudBridge.broadcast('无尽模式预选阵地 #' .. State.endless_site_id)
end }

LIST.seed = { phase = 'setup', run = function(p, arg)
    if Seeds.request(arg) then
        HudBridge.broadcast('本局将重现城市 SEED: ' .. Seeds.requested .. '。物资默认重新随机，输入 -lock_loot 可一并锁定。')
    else
        HudBridge.notify(p.player, '种子是 6 位数字，例如 -seed 582914。')
    end
end }

LIST.lock_loot = { phase = 'setup', run = function()
    Seeds.locked = not Seeds.locked
    HudBridge.broadcast(Seeds.locked and '物资已锁定：同一种子下箱子内容完全一致。' or '物资恢复随机。')
end }

-- ============================================================================
-- 整备期
-- ============================================================================

LIST.pick_char       = { phase = 'camp', run = function(p, arg) LobbyMeta.unlock_character(p, arg) end }
LIST.unlock_char     = LIST.pick_char
LIST.bring           = { phase = 'camp', run = function(p, arg) StashAndLoadout.bring_item(p, tonumber(arg) or 1) end }
LIST.bring_all_forts = { phase = 'camp', run = function(p) StashAndLoadout.bring_all_forts(p) end }
LIST.buy             = { phase = 'camp', run = function(p, arg) CampShop.buy_item(p, arg) end }
LIST.welfare         = { phase = 'camp', run = function(p) CampShop.claim_welfare_kit(p) end }
LIST.craft           = { phase = 'camp', run = function(p, arg) Base.craft(p, arg) end }
LIST.build           = { phase = 'camp', run = function(p, arg) Base.build(p, arg) end }
LIST.store           = { phase = 'camp', run = function(p, arg) StashAndLoadout.store_item(p, tonumber(arg) or 0) end }
LIST.claim           = { phase = 'camp', run = function(p, arg) LobbyMeta.claim_mission(p, arg) end }
LIST.sell            = { phase = 'camp', run = function(p, arg) StashAndLoadout.sell_item(p, tonumber(arg) or 1) end }
LIST.buy_bag         = { phase = 'camp', run = function(p, arg) LobbyMeta.buy_backpack(p, arg) end }
LIST.unlock_gun      = { phase = 'camp', run = function(p, arg) LobbyMeta.unlock_gun_blueprint(p, arg) end }
LIST.talent          = { phase = 'camp', run = function(p, arg) LobbyMeta.upgrade_talent(p, arg) end }
LIST.upgrade         = { phase = 'camp', run = function(p, arg) CampShop.upgrade_hideout(p, arg) end }
LIST.ready           = { phase = 'camp', run = function(p)
    if Commands.on_toggle_ready then
        Commands.on_toggle_ready(p)
    end
end }

-- ============================================================================
-- 营地查询与商城（随时可查）
-- ============================================================================

LIST.base       = { run = function(p) Base.show(p) end }
LIST.missions   = { run = function(p) LobbyMeta.print_missions(p) end }
LIST.shop       = { run = function(p) CampShop.print_shop(p) end }
LIST.mall       = { run = function(p) PlatformStore.print_mall(p) end }
LIST.open_shop  = { run = function(p, arg) PlatformStore.request_buy(p, arg) end }
LIST.bp         = { run = function(p) PlatformStore.print_battlepass(p) end }
LIST.lobby      = { run = function(p) LobbyMeta.print_lobby(p) end }
LIST.stash      = { run = function(p) StashAndLoadout.print_stash(p) end }

-- ============================================================================
-- 局内
-- ============================================================================

LIST.bag          = { run = function(p) InventorySystem.print_summary(p) end }
LIST.route        = { phase = 'raid', run = function(p) Expedition.route(p) end }
LIST.equip        = { idle = true, run = function(p, arg) WeaponSystem.equip_bag(p, tonumber(arg) or 0) end }
LIST.safe         = { idle = true, run = function(p, arg) InventorySystem.move_to_safe_box(p, tonumber(arg) or 0) end }
LIST.repair_armor = { idle = true, run = function(p) ArmorSystem.use_armor_plate(p) end }
LIST.skill        = { phase = 'raid', idle = true, run = function(p) AttachmentAndClass.cast_active_skill(p) end }
LIST.give         = { phase = 'raid', idle = true, run = function(p, arg) InventorySystem.give_item_to_ally(p, tonumber(arg) or 0) end }
LIST.deploy       = { phase = 'raid', idle = true, run = function(p, arg) FortificationSystem.deploy_from_bag(p, arg) end }
LIST.ebuy         = { phase = 'raid', run = function(p, arg) EndlessMode.buy_supply(p, arg) end }
LIST.pick         = { phase = 'raid', run = function(p, arg) PerkSystem.choose(p, tonumber(arg) or 1) end }
LIST.extract_now  = { phase = 'raid', run = function() EndlessMode.extract_now() end }

LIST.drop = { idle = true, run = function(p, arg)
    local i = tonumber(arg)
    local item = i and p.bag[i]
    if item and item.owner_pid == p.player_id then
        table.remove(p.bag, i)
        WeaponSystem.refresh_speed(p)
        HudBridge.notify(p.player, '已丢弃 ' .. InventorySystem.describe_item(item))
    end
end }

LIST.attach = { idle = true, run = function(p, arg)
    local index = tonumber(arg)
    if index then
        AttachmentAndClass.attach_from_bag(p, index)
    elseif Balance.debug_commands then
        AttachmentAndClass.attach_to_active_gun(p, arg)
    end
end }

LIST.use = { idle = true, run = function(p, arg)
    if not MapMechanics.use_bag_gadget(p, tonumber(arg)) then
        ArmorSystem.use_armor_plate(p)
    end
end }

LIST.contract = { phase = 'raid', run = function(_, arg)
    ContractSystem.accept(arg ~= '' and arg or 'clear_precinct')
end }

LIST.help = { run = function(p)
    HudBridge.notify(p.player, 'Q切枪 R换弹 F交互 G摆工事 V投掷 B换投掷物 C技能 K插板 U道具 H用药 T分弹/滤芯 X撤离 1/2/3强化')
    HudBridge.notify(p.player, 'Z停火 Shift潜行 空格集火或瞄准物件 M地图 Tab背包 E机关 J机炮扫射 L白磷' .. (State.uses_cash() and ' Y加守 N撤离' or ' -codex 图鉴'))
    HudBridge.notify(p.player, '-bag -gear -equip -attach -wear -give -deploy -drop -growth -codex -ready，队长 -map 1~3 -mode -seed 六位数字 -lock_loot')
end }

-- ============================================================================
-- 调试
-- ============================================================================

local function debug_raid(run)
    return { phase = 'raid', debug = true, run = run }
end

-- 整备期和局内都能用，现场对比不同素材
LIST.assets   = { debug = true, run = function(p, arg) Wardrobe.command(p, arg) end }
LIST.mock_pay = { debug = true, run = function(p, arg) PlatformStore.mock_purchase(p, arg) end }
LIST.class    = debug_raid(function(p, arg)
    if AttachmentAndClass.select_class(p, arg) then
        Wardrobe.dress(p)
    end
end)
LIST.gadget   = debug_raid(function(p, arg) MapMechanics.use_gadget(p, arg) end)
LIST.switch   = debug_raid(function(p) MapMechanics.try_flip_power_switch(p, true) end)
LIST.carrier  = debug_raid(function(p) WorldEvents.spawn_loot_carrier(p.hero:get_point()) end)
LIST.keycard  = debug_raid(function(p) WorldEvents.grant_keycard(p) end)
LIST.vault    = debug_raid(function(p) WorldEvents.try_interact_nearby(p, true) end)
LIST.sos      = debug_raid(function(p) WorldEvents.trigger_sos_event(p.hero:get_point()) end)
LIST.airdrop  = debug_raid(function(p) AirdropAndCrates.trigger_airdrop(p.hero:get_point()) end)
LIST.gun      = debug_raid(function(p, arg)
    if not WeaponSystem.equip(p, arg, nil, true) then
        HudBridge.notify(p.player, '未知枪械 ID：' .. arg)
    end
end)
LIST.armor    = debug_raid(function(p, arg)
    if not ArmorSystem.equip(p, arg) then
        HudBridge.notify(p.player, '未知护甲 ID')
    end
end)
LIST.throw    = debug_raid(function(p, arg)
    if arg ~= '' then
        ThrowableSystem.add(p, arg, 1)
    end
    ThrowableSystem.throw(p, arg ~= '' and arg or nil)
end)
LIST.fort     = debug_raid(function(p, arg)
    local fcfg = Fortifications.get(arg)
    if fcfg then
        InventorySystem.add_item(p, { kind = 'fort', id = fcfg.id, value = fcfg.value })
        HudBridge.notify(p.player, '已发放工事到背包（按 G 部署）：' .. fcfg.name)
    end
end)
LIST.extract  = debug_raid(function(p, arg) ExtractionSystem.call_extraction(p, tonumber(arg) or 1, true) end)
LIST.night    = debug_raid(function() TimeDirector.enter_night_phase() end)
LIST.power    = debug_raid(function()
    State.power_unlocked = true
    HudBridge.broadcast('|cFF4ADE80【主电源已启动】停机坪呼救权限已开启！|r')
end)
LIST.strike   = debug_raid(function()
    State.air_strikes = State.air_strikes + 1
    HudBridge.broadcast('空中支援次数：' .. State.air_strikes)
end)
-- 站在墙边输入，读出当前脚下的碰撞类型码，填进 editor_ids.lua 的 solid_collision_types
LIST.collision = debug_raid(function(p)
    HudBridge.notify(p.player, '碰撞类型码：' .. tostring(y3.ground.get_collision(p.hero:get_point())))
end)

-- ============================================================================

local PHASE_CHECK = {
    setup = function(p) return not State.started and p.player_id == State.leader, '仅队长可在整备期设置。' end,
    camp  = function() return not State.started, '请在开局整备期备战。' end,
    raid  = function() return State.started, nil end,
}

---@param pdata table
---@param msg string
function Commands.handle(pdata, msg)
    local name, arg = msg:match('^%-(%S+)%s*(%S*)')
    local cmd = name and LIST[name]
    if not cmd or not pdata or (not cmd.allow_inactive and not State.ready(pdata)) or (cmd.debug and not Balance.debug_commands) then
        return
    end
    if cmd.phase then
        local ok, reason = PHASE_CHECK[cmd.phase](pdata)
        if not ok then
            if reason then
                HudBridge.notify(pdata.player, reason)
            end
            return
        end
    end
    if cmd.idle and Channel.is_busy(pdata) then
        return
    end
    cmd.run(pdata, arg)
end

function Commands.register()
    y3.game:event('玩家-发送消息', function(_, data)
        local pdata = data.player and State.get_player(data.player:get_id())
        if pdata and data.str1 then
            Commands.handle(pdata, data.str1)
        end
    end)
end

return Commands
