--[[
    真实场景物资箱、中段军用补给空投与阵亡队友遗物包系统
    ================================================================
    补齐 3 个关键实战交互闭环：
    1. 场景物资箱实体（Crate）：在绿/黄/红区自动刷出可交互箱子，靠近按 F 搜刮，搜完消失防重复刷。
    2. 中段军用空投（Airdrop）：标准模式 5:00 / 15:00（快撤 5:00 / 10:00）坠落，
       冒冲天红烟 + 刷出特感护卫 + 开启必出高阶枪/炮台并全队触发“战术三选一”！
    3. 队友阵亡遗物包（Ally Relic Bag）：队友彻底阵亡后在原地掉落其背包物品，
       存活队友靠近按 F 捡走并带出撤离后，系统自动归还给原主人仓库（杜绝抢装备内耗）！
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local EditorIDs       = require(ROOT .. 'configs.editor_ids')
local Rarity          = require(ROOT .. 'configs.rarity')
local Weapons         = require(ROOT .. 'configs.weapons')
local Fortifications  = require(ROOT .. 'configs.fortifications')
local MapZones        = require(ROOT .. 'configs.map_zones')
local MapsRoster      = require(ROOT .. 'configs.maps_roster')
local State           = require(ROOT .. 'scripts.core.state')
local HudBridge       = require(ROOT .. 'scripts.ui.hud_bridge')
local InventorySystem = require(ROOT .. 'scripts.core.inventory_system')
local WeaponSystem    = require(ROOT .. 'scripts.core.weapon_system')
local ZombieAI        = require(ROOT .. 'scripts.core.zombie_ai')
local NoiseSystem     = require(ROOT .. 'scripts.core.noise_system')
local PerkSystem      = require(ROOT .. 'scripts.core.perk_system')

local Balance = require(ROOT .. 'configs.game_balance').INTERACTION
local AirdropAndCrates = {}

---@type table<integer, table> unit_id -> { unit, zone_id, kind = 'crate'|'airdrop'|'relic', items?, owner_name? }
local interactables = {}

---开局在各开放区域刷出一批真实物资箱实体
function AirdropAndCrates.spawn_map_crates()
    local crate_key = EditorIDs.units.loot_crate
    if not crate_key or crate_key <= 0 then
        return
    end
    local map_cfg = State.current_map_cfg or MapsRoster.get(1)
    local zones = map_cfg.zones_enabled or { 'green', 'yellow', 'red' }
    local neutral_owner = y3.player.get_by_id(1)

    for _, zid in ipairs(zones) do
        local zcfg = MapZones.ZONES[zid]
        if zcfg then
            local count = (zid == 'red') and Balance.crates_per_red or Balance.crates_per_normal
            -- 开放区域较少时按队伍人数补箱，四人局至少每人七次搜索。
            count = math.max(count, math.ceil(State.human_count * 7 / #zones))
            for _ = 1, count do
                local ang = math.rad(math.random(0, 359))
                local r = math.random(280, math.floor(zcfg.radius * 0.85))
                local pt = y3.point.create(zcfg.center.x + math.cos(ang) * r, zcfg.center.y + math.sin(ang) * r, 0)
                local u = y3.unit.create_unit(neutral_owner, crate_key, pt, math.random(0, 359))
                if u then
                    u:add_tag('loot_crate')
                    interactables[u:get_id()] = { unit = u, zone_id = zid, kind = 'crate' }
                end
            end
        end
    end
end

---触发一次军用补给空投（中段高潮事件：冒红烟 + 护卫特感 + 必出极品 + 全队三选一）
---@param force_point Point?
function AirdropAndCrates.trigger_airdrop(force_point)
    local map_cfg = State.current_map_cfg or MapsRoster.get(1)
    local zones = map_cfg.zones_enabled or { 'yellow', 'red' }
    local target_zone = zones[#zones] -- 倾向落在中高危区域
    local zcfg = MapZones.ZONES[target_zone] or MapZones.ZONES.yellow
    local drop_pt = force_point or y3.point.create(
        zcfg.center.x + math.random(-700, 700),
        zcfg.center.y + math.random(-700, 700),
        0
    )

    HudBridge.play_sfx_3d('heli_approach', drop_pt)
    HudBridge.spawn_vfx('flare_red_smoke', drop_pt, { scale = 2.0, time = 180 })
    NoiseSystem.emit(drop_pt, 2400, true)

    -- 刷出护卫特感（若激活【军火走私】词缀则额外刷 1 只暴君护卫！）
    local guard_counts = { walker = 10, runner = 6, riot = 3, boomer = 2, hunter = 1 }
    if State.active_mutators and State.active_mutators.arms_smuggling then
        guard_counts.tyrant = 1
    end
    ZombieAI.spawn_horde_staggered(drop_pt, { 0, 90, 180, 270 }, guard_counts, 550)

    local drop_key = EditorIDs.units.airdrop_crate
    if drop_key and drop_key > 0 then
        local u = y3.unit.create_unit(y3.player.get_by_id(1), drop_key, drop_pt, 0)
        if u then
            u:add_tag('airdrop_crate')
            interactables[u:get_id()] = { unit = u, zone_id = target_zone, kind = 'airdrop' }
        end
    end

    HudBridge.broadcast(string.format(
        '|cFFFACC15【军用补给空投！】空投舱已坠落在【%s】(%.0f, %.0f)！冒红烟处必出高阶枪械/炮台与全队三选一！|r',
        zcfg.name, drop_pt:get_x(), drop_pt:get_y()
    ))
end

---队友彻底阵亡时，在原地掉落装备遗物包（供存活队友捡起并带出返还）
---@param dead_pdata table
---@param death_point Point
function AirdropAndCrates.drop_ally_relic_bag(dead_pdata, death_point)
    if not dead_pdata or not death_point then
        return
    end
    local items = {}
    for _, item in ipairs(dead_pdata.bag or {}) do
        if item.kind ~= 'cargo' and not item.insured then
            item.owner_pid = item.owner_pid or dead_pdata.player_id
            items[#items + 1] = item
        end
    end
    for slot = 1, 2 do
        local sw = dead_pdata.weapons and dead_pdata.weapons[slot]
        if sw and not sw.loan and not sw.insured and sw.weapon_id and sw.weapon_id ~= 'glock19' then
            local wcfg = Weapons.get(sw.weapon_id)
            if wcfg then
                items[#items + 1] = {
                    kind = 'weapon', id = wcfg.id, value = wcfg.value,
                    owner_pid = dead_pdata.player_id, attachments = sw.attachments,
                }
            end
        end
    end
    if #items == 0 then
        return
    end

    local bag_key = EditorIDs.units.ally_relic_bag
    if bag_key and bag_key > 0 then
        local u = y3.unit.create_unit(dead_pdata.player, bag_key, death_point, 0)
        if u then
            interactables[u:get_id()] = {
                unit       = u,
                kind       = 'relic',
                items      = items,
                owner_name = dead_pdata.player:get_name(),
            }
            HudBridge.broadcast(string.format(
                '|cFF38BDF8%s 的装备遗物包（含 %d 件物品）掉落在原地！队友靠近按 F 拾取带出即可返还本人！|r',
                dead_pdata.player:get_name(), #items
            ))
        end
    end
end

---尝试与玩家附近 340 范围内的空投箱 / 队友遗物包 / 真实物资箱交互（F 键优先调用）
---@param pdata table
---@param fallback_search_fn fun(pdata: table, obj: table, consume: function)
---@return boolean handled
function AirdropAndCrates.try_interact_nearby(pdata, fallback_search_fn)
    local hpt = pdata.hero:get_point()
    local best_id, best_obj, best_dist = nil, nil, Balance.interact_radius + 0.001

    for uid, obj in y3.util.sortPairs(interactables) do
        if obj.unit and obj.unit:is_alive() then
            local d = obj.unit:get_point():get_distance_with(hpt)
            if d < best_dist then
                best_dist = d
                best_id = uid
                best_obj = obj
            end
        else
            interactables[uid] = nil
        end
    end

    if not best_obj then
        return false
    end

    -- 1. 拾取阵亡队友遗物包
    if best_obj.kind == 'relic' then
        local picked, remaining = 0, {}
        for _, item in ipairs(best_obj.items or {}) do
            local ok = InventorySystem.add_item(pdata, item)
            if ok then picked = picked + 1 else remaining[#remaining + 1] = item end
        end
        best_obj.items = remaining
        if #remaining == 0 then
            best_obj.unit:remove()
            interactables[best_id] = nil
        end
        HudBridge.broadcast(string.format(
            '|cFF4ADE80%s 收起了 %s 的 %d 件队友遗物！安全撤离后将自动返还给原主人！|r',
            pdata.player:get_name(), best_obj.owner_name or '队友', picked
        ))
        return true
    end

    -- 2. 开启军用补给空投（必出高阶枪 + 重型炮台/墙 + 全队三选一！）
    if best_obj.kind == 'airdrop' then
        if pdata.bag_limit - #pdata.bag < 2 then
            HudBridge.notify(pdata.player,'空投需要两个空位，输入 -bag 检查背包。')
            return true
        end
        local map_cfg = State.current_map_cfg or MapsRoster.get(1)
        best_obj.unit:remove()
        interactables[best_id] = nil

        -- 挑一把本图允许的最高档紫/金枪
        local top_pool = {}
        for _, r in ipairs({ 'legendary', 'epic', 'rare' }) do
            for _, gid in ipairs(Weapons.BY_RARITY[r] or {}) do
                local wcfg = Weapons.get(gid)
                if wcfg and MapsRoster.is_weapon_allowed(map_cfg, wcfg) then
                    top_pool[#top_pool + 1] = gid
                end
            end
            if #top_pool > 0 then break end
        end
        if #top_pool > 0 then
            local gid = top_pool[math.random(1, #top_pool)]
            WeaponSystem.equip(pdata, gid, nil, true)
        end

        local fort_id = MapsRoster.is_fort_allowed(map_cfg, 'turret_gatling') and 'turret_gatling' or 'turret_shotgun'
        local fcfg = Fortifications.get(fort_id)
        if fcfg then
            InventorySystem.add_item(pdata, { kind = 'fort', id = fcfg.id, value = fcfg.value })
        end
        HudBridge.play_sfx_2d('loot_red_drop', nil)
        HudBridge.broadcast(string.format('|cFFFACC15%s 成功开启军用补给空投！全队获得一次战术三选一强化！|r', pdata.player:get_name()))
        PerkSystem.offer_squad('开启军用补给空投')
        return true
    end

    -- 3. 真实场景物资箱（搜完销毁防无限原地白嫖）
    if best_obj.kind == 'crate' then
        if best_obj.searcher then
            HudBridge.notify(pdata.player, '队友正在搜索这个箱子。')
        elseif fallback_search_fn then
            fallback_search_fn(pdata, best_obj, function()
                interactables[best_id] = nil
                best_obj.unit:remove()
            end)
        end
        return true
    end

    return false
end

return AirdropAndCrates
