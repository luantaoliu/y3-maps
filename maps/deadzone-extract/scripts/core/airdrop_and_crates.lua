--[[
    可交互物资：建筑内物资箱、军用空投、阵亡队友遗物包
    ================================================================
    - 物资箱只出现在城市生成器给出的建筑锚点，每箱自带一条随机流，
      开箱先后顺序不影响各自内容。
    - 交互按坐标判定。模型没绑定时看不见箱子，但照样能搜。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local RogueConfig = require(ROOT .. 'configs.rogue_raid')
local RogueRaid = require(ROOT .. 'scripts.core.rogue_raid')
local Weapons         = require(ROOT .. 'configs.weapons')
local MapZones        = require(ROOT .. 'configs.map_zones')
local Balance         = require(ROOT .. 'configs.game_balance').INTERACTION
local State           = require(ROOT .. 'scripts.core.state')
local Seeds           = require(ROOT .. 'scripts.core.seeds')
local City            = require(ROOT .. 'scripts.core.city')
local Assets          = require(ROOT .. 'scripts.core.assets')
local LootRoller      = require(ROOT .. 'scripts.core.loot_roller')
local HudBridge       = require(ROOT .. 'scripts.ui.hud_bridge')
local InventorySystem = require(ROOT .. 'scripts.core.inventory_system')
local WeaponSystem    = require(ROOT .. 'scripts.core.weapon_system')
local ZombieAI        = require(ROOT .. 'scripts.core.zombie_ai')
local NoiseSystem     = require(ROOT .. 'scripts.core.noise_system')
local PerkSystem      = require(ROOT .. 'scripts.core.perk_system')

local AirdropAndCrates = {}

---@type table[] { kind = 'crate'|'airdrop'|'relic', point, unit?, gone?, ... }
local interactables = {}

local function place(kind, unit_key, owner, point, fields)
    local obj = fields or {}
    obj.kind, obj.point = kind, point
    obj.unit = Assets.create_fixture(owner, unit_key, point, 0)
    interactables[#interactables + 1] = obj
    return obj
end

local function remove(obj)
    obj.gone = true
    if obj.unit then
        obj.unit:remove()
    end
end

---每个风险层开局激活多少箱
---@return table<string, integer>
function AirdropAndCrates.crate_quota(map_cfg, human_count, shared)
    local quota = {}
    for _, zone in ipairs(map_cfg.zones_enabled) do
        local base = zone == 'red' and Balance.crates_per_red or Balance.crates_per_normal
        -- 四人局至少保证每人七次搜索
        quota[zone] = shared and base or math.max(base, math.ceil(human_count * 7 / #map_cfg.zones_enabled))
    end
    return quota
end

function AirdropAndCrates.spawn_map_crates()
    interactables = {}
    local neutral = y3.player.get_by_id(1)
    local quota = AirdropAndCrates.crate_quota(State.current_map_cfg, State.human_count, State.rogue_enabled)
    local anchors = City.pick_crates(Seeds.loot_stream('anchors'), quota)
    if State.rogue_enabled then
        local rules = State.current_map_cfg.rogue_raid
        if rules == nil then rules = RogueConfig.for_map(State.current_map_id,City.baked and City.baked.plan) end
        anchors = RogueRaid.start(rules, anchors, function(key, point, fields)
            return place('rogue', key, neutral, point, fields)
        end, remove)
    end
    for i, a in ipairs(anchors) do
        place('crate', 'loot_crate', neutral, y3.point.create(a.x, a.y, 0), {
            zone_id = a.zone, loot_zone = a.loot_zone, cache_tier = a.cache_tier, theme = a.theme, hidden = a.hidden, rng = Seeds.loot_stream('crate#' .. i),
        })
    end
end

---空投落点：最高风险层里随机一处空地
local function pick_drop_point()
    local zones = State.current_map_cfg.zones_enabled
    local spots = City.zone_spawns(zones[#zones])
    local s = spots[math.random(1, #spots)]
    return City.open_point(s.x, s.y)
end

---@param force_point Point?
function AirdropAndCrates.trigger_airdrop(force_point)
    local point = force_point or pick_drop_point()
    HudBridge.play_sfx_3d('heli_approach', point, true)
    HudBridge.spawn_vfx('flare_red_smoke', point, { scale = 2.0, time = 180 })
    NoiseSystem.emit(point, 2400, true)

    local guards = { walker = 10, runner = 6, riot = 3, boomer = 2, hunter = 1 }
    if State.mutator_sum('airdrop_boss') > 0 then
        guards.tyrant = 1
    end
    ZombieAI.spawn_horde_staggered(point, { 0, 90, 180, 270 }, guards, 550)
    place('airdrop', 'airdrop_crate', y3.player.get_by_id(1), point)

    local x, y = point:get_x(), point:get_y()
    HudBridge.broadcast(string.format('|cFFFACC15【军用空投】落在 %s（%s，%.0f, %.0f），必出高阶枪、重型工事和一次空中支援！|r',
        City.district_name(x, y), MapZones.ZONES[City.zone_at(x, y)].name, x, y))
end

---队友彻底阵亡后原地留下遗物包
---@param dead table
---@param point Point
function AirdropAndCrates.drop_ally_relic_bag(dead, point)
    local items = {}
    for _, item in ipairs(dead.bag) do
        if item.kind ~= 'cargo' and not item.insured then
            item.owner_pid = item.owner_pid or dead.player_id
            items[#items + 1] = item
        end
    end
    for slot = 1, 2 do
        local gun = dead.weapons[slot]
        if gun and not gun.loan and not gun.insured and gun.weapon_id ~= 'glock19' then
            items[#items + 1] = {
                kind = 'weapon', id = gun.weapon_id, value = Weapons.get(gun.weapon_id).value,
                owner_pid = dead.player_id, attachments = gun.attachments, unique_id = gun.unique_id,
            }
        end
    end
    if #items == 0 then
        return
    end
    local name = dead.player:get_name()
    place('relic', 'ally_relic_bag', dead.player, point, { items = items, owner_name = name })
    HudBridge.broadcast(string.format('|cFF38BDF8%s 的遗物包（%d 件）留在原地，按 F 拾取，带出后归还本人。|r', name, #items))
end

-- ============================================================================
-- 交互：按 kind 查处理表
-- ============================================================================

---@type table<string, fun(pdata: table, obj: table, search_fn: function)>
local INTERACT = { rogue = RogueRaid.interact }

function INTERACT.relic(pdata, obj)
    local picked, remaining = 0, {}
    for _, item in ipairs(obj.items) do
        if InventorySystem.add_item(pdata, item) then
            picked = picked + 1
        else
            remaining[#remaining + 1] = item
        end
    end
    obj.items = remaining
    if #remaining == 0 then
        remove(obj)
    end
    HudBridge.broadcast(string.format('|cFF4ADE80%s 收起了 %s 的 %d 件遗物。|r', pdata.player:get_name(), obj.owner_name, picked))
end

function INTERACT.airdrop(pdata, obj)
    if pdata.bag_limit - #pdata.bag < 2 then
        HudBridge.notify(pdata.player, '空投需要两个空位，输入 -bag 检查背包。')
        return
    end
    remove(obj)
    local map_cfg = State.current_map_cfg
    local guns = LootRoller.top_guns(map_cfg)
    WeaponSystem.equip(pdata, guns[math.random(1, #guns)], nil, true)
    local fcfg = LootRoller.first_fort(map_cfg, { 'turret_gatling', 'turret_shotgun' })
    InventorySystem.add_item(pdata, { kind = 'fort', id = fcfg.id, value = fcfg.value })
    State.air_strikes = State.air_strikes + 1
    HudBridge.play_sfx_2d('loot_red_drop', nil)
    HudBridge.broadcast(string.format('|cFFFACC15%s 打开了军用空投，小队获得一次战术三选一和一次空中支援！|r', pdata.player:get_name()))
    PerkSystem.offer_squad('开启军用补给空投')
end

function INTERACT.crate(pdata, obj, search_fn)
    if obj.searcher then
        HudBridge.notify(pdata.player, '队友正在搜索这个箱子。')
        return
    end
    search_fn(pdata, obj, function()
        remove(obj)
    end)
end

function AirdropAndCrates.nearby_label(here)
    local labels = {crate='物资箱', airdrop='空投箱', relic='队友遗物'}
    local dist, label = Balance.interact_radius, nil
    for _,obj in ipairs(interactables) do
        if not obj.gone then
            local d = here:get_distance_with(obj.point)
            if d <= dist then label, dist = obj.label or labels[obj.kind], d end
        end
    end
    return label
end

function AirdropAndCrates.nearest_point(here, max_dist)
    local best, best_d = nil, max_dist or Balance.interact_radius
    for _, obj in ipairs(interactables) do
        if not obj.gone and obj.point then
            local d = here:get_distance_with(obj.point)
            if d <= best_d then best, best_d = obj.point, d end
        end
    end
    return best, best_d
end

---与最近的物资交互（F 键）
---@param pdata table
---@param search_fn fun(pdata: table, obj: table, consume: function)
---@return boolean handled
function AirdropAndCrates.try_interact_nearby(pdata, search_fn)
    local here = pdata.hero:get_point()
    local best, best_dist
    local kept = {}
    for _, obj in ipairs(interactables) do
        if not obj.gone then
            kept[#kept + 1] = obj
            local d = obj.point:get_distance_with(here)
            if d <= Balance.interact_radius and (not best or d < best_dist) then
                best, best_dist = obj, d
            end
        end
    end
    interactables = kept
    if not best then
        return false
    end
    INTERACT[best.kind](pdata, best, search_fn)
    return true
end

---现存物资（测试与路线提示用）
---@return table[]
function AirdropAndCrates.list()
    return interactables
end

return AirdropAndCrates
