--[[
    键位
    ================================================================
    倒地、被压制或正在读条时，除 always 标记的键外一律不响应。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local AirSupport          = require(ROOT .. 'configs.air_support')
local State               = require(ROOT .. 'scripts.core.state')
local Channel             = require(ROOT .. 'scripts.core.channel')
local HudBridge           = require(ROOT .. 'scripts.ui.hud_bridge')
local WeaponSystem        = require(ROOT .. 'scripts.core.weapon_system')
local ArmorSystem         = require(ROOT .. 'scripts.core.armor_system')
local ThrowableSystem     = require(ROOT .. 'scripts.core.throwable_system')
local InventorySystem     = require(ROOT .. 'scripts.core.inventory_system')
local FortificationSystem = require(ROOT .. 'scripts.core.fortification_system')
local AttachmentAndClass  = require(ROOT .. 'scripts.core.attachment_and_class')
local LootSystem          = require(ROOT .. 'scripts.core.loot_system')
local AirdropAndCrates    = require(ROOT .. 'scripts.core.airdrop_and_crates')
local SquadRescue         = require(ROOT .. 'scripts.core.squad_rescue')
local MapMechanics        = require(ROOT .. 'scripts.core.map_mechanics')
local StrikeSystem        = require(ROOT .. 'scripts.core.strike_system')
local StreetProps         = require(ROOT .. 'scripts.core.street_props')
local Expedition          = require(ROOT .. 'scripts.core.expedition')
local WorldEvents         = require(ROOT .. 'scripts.core.world_events')
local ExtractionSystem    = require(ROOT .. 'scripts.core.extraction_system')
local Defense             = require(ROOT .. 'scripts.core.defense')
local PerkSystem          = require(ROOT .. 'scripts.core.perk_system')
local Safehouse           = require(ROOT .. 'scripts.core.safehouse')
local AlarmGates          = require(ROOT .. 'scripts.core.alarm_gates')
local RaidBag             = require(ROOT .. 'scripts.ui.raid_bag')
local TacMap              = require(ROOT .. 'scripts.ui.tac_map')

local Hotkeys = {}

-- F 键优先级：排在前面的先判断，处理了就停
-- 每项 { 处理函数, 提示函数 }：提示函数告诉界面「现在按 F 会做什么」，顺序与处理一致
local INTERACTIONS = {
    { SquadRescue.try_revive_nearby, SquadRescue.prompt },
    { MapMechanics.try_flip_power_switch, MapMechanics.prompt },
    { StrikeSystem.try_hack_hub, StrikeSystem.prompt },
    { Expedition.interact, Expedition.prompt },
    { Safehouse.try_interact, Safehouse.prompt },
    { AlarmGates.try_interact, AlarmGates.prompt },
    { WorldEvents.try_interact_nearby, WorldEvents.prompt },
    { function(p) return AirdropAndCrates.try_interact_nearby(p, LootSystem.start_search) end,
        function(p)
            local label = AirdropAndCrates.nearby_label(p.hero:get_point())
            return label and 'F 搜索' .. label
        end },
    { FortificationSystem.interact_nearby, FortificationSystem.prompt },
    { StreetProps.try_interact, StreetProps.prompt },
}

---身边此刻能按 F 做的事
---@return string?
function Hotkeys.prompt(p)
    if Channel.is_busy(p) or p.downed then
        return nil
    end
    for _, item in ipairs(INTERACTIONS) do
        local text = item[2](p)
        if text then
            return text
        end
    end
end

function Hotkeys.interact(p)
    for _, item in ipairs(INTERACTIONS) do
        if item[1](p) then
            return
        end
    end
    HudBridge.notify(p.player, '附近没有交互目标，按 M 查看路线。')
end

local function toggle_fire(p)
    p.hold_fire = not p.hold_fire
    p.focus = nil
    p.focus_prop = nil
    HudBridge.notify(p.player, p.hold_fire and '停止射击，按 Z 恢复。' or '自由开火。')
end

local function toggle_sneak(p)
    p.sneaking = not p.sneaking
    WeaponSystem.refresh_speed(p)
    HudBridge.notify(p.player, p.sneaking and '潜行，脚步声减弱。按 Z 可停火。' or '恢复正常移动。')
end

local function use_gadget_or_plate(p)
    if not MapMechanics.use_bag_gadget(p, nil) then
        ArmorSystem.use_armor_plate(p)
    end
end

---地图和背包一次只开一个；没有画布时退回聊天栏文字
local function toggle_map(p)
    RaidBag.close(p)
    if not TacMap.toggle(p) then
        Expedition.route(p)
    end
end

local function toggle_bag(p)
    TacMap.close(p)
    if not RaidBag.toggle(p) then
        InventorySystem.print_summary(p)
    end
end

---{ 键名, 动作, always = 读条和被压制时也响应 }
local BINDINGS = {
    { 'Z', toggle_fire, always = true },
    { 'Y', function(p) Defense.vote(p, true) end, always = true },
    { 'N', function(p) Defense.vote(p, false) end, always = true },
    { 'SPACE', WeaponSystem.focus_mouse },
    { 'LSHIFT', toggle_sneak },
    { 'RSHIFT', toggle_sneak },
    { 'Q', function(p) WeaponSystem.switch_slot(p) end },
    { 'R', WeaponSystem.start_reload },
    { 'F', Hotkeys.interact },
    { 'G', function(p) FortificationSystem.deploy_from_bag(p) end },
    { 'V', function(p) ThrowableSystem.throw(p, nil) end },
    { 'B', ThrowableSystem.cycle },
    { 'C', AttachmentAndClass.cast_active_skill },
    { 'K', ArmorSystem.use_armor_plate },
    { 'U', use_gadget_or_plate },
    { 'H', InventorySystem.use_medical },
    { 'T', InventorySystem.share_ammo_to_ally },
    { 'X', function(p) ExtractionSystem.call_extraction(p, nil, false) end },
    { 'E', Defense.activate },
    { 'M', toggle_map, always = true },
    { 'TAB', toggle_bag, always = true },
    { 'KEY_1', function(p) PerkSystem.choose(p, 1) end },
    { 'KEY_2', function(p) PerkSystem.choose(p, 2) end },
    { 'KEY_3', function(p) PerkSystem.choose(p, 3) end },
}

local function bind(key_name, handler, always)
    y3.game:event('键盘-按下', y3.const.KeyboardKey[key_name], function(_, data)
        local pdata = data.player and State.get_player(data.player:get_id())
        if not State.started or not State.ready(pdata) then
            return
        end
        if not always and (Channel.is_busy(pdata) or y3.game.current_game_run_time() < pdata.pinned_until) then
            return
        end
        handler(pdata)
    end)
end

function Hotkeys.register()
    y3.config.sync.key = true
    y3.config.sync.mouse = true
    for _, b in ipairs(BINDINGS) do
        bind(b[1], b[2], b.always)
    end
    for _, id in ipairs(AirSupport.ORDER) do
        bind(AirSupport.LIST[id].key, function(p) StrikeSystem.call(p, id) end)
    end
end

return Hotkeys
