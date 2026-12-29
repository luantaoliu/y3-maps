--[[
    安全屋：进门、领补给、关门喘息
    ================================================================
    - 位置和两道门来自城市布局，屋里按 F：没领过补给先领补给，领过了就关门；门关着时按 F 开门。
    - 关门是真的把门格封住，外面的感染者进不来；撑满时限会被撞开。
    - 门没有模型可用的城市不会凭空出现看不见的墙，改成原地读条休整。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Flow            = require(ROOT .. 'configs.survival_flow').safehouse
local Weapons         = require(ROOT .. 'configs.weapons')
local LootAndContracts = require(ROOT .. 'configs.loot_and_contracts')
local State           = require(ROOT .. 'scripts.core.state')
local City            = require(ROOT .. 'scripts.core.city')
local Channel         = require(ROOT .. 'scripts.core.channel')
local NoiseSystem     = require(ROOT .. 'scripts.core.noise_system')
local InventorySystem = require(ROOT .. 'scripts.core.inventory_system')
local AirdropAndCrates = require(ROOT .. 'scripts.core.airdrop_and_crates')
local HudBridge       = require(ROOT .. 'scripts.ui.hud_bridge')

local Safehouse = {}

---@type table[] { key, name, point, doors, floor, transit, closed, closed_until, ready_at, served, reached }
local houses = {}

local function now()
    return y3.game.current_game_run_time()
end

function Safehouse.setup()
    houses = {}
    for i, spot in ipairs(City.layout.safehouses) do
        local floor = {}
        for _, index in ipairs(spot.floor) do
            floor[index] = true
        end
        houses[i] = {
            key = spot.key, name = Flow.names[spot.key], doors = spot.doors, floor = floor,
            point = City.landmark_point(spot.key), transit = spot.key ~= 'squad_spawn',
            closed = false, closed_until = 0, ready_at = 0, served = {}, reached = false,
        }
    end
end

---@return table[] 供战术地图标注
function Safehouse.list()
    return houses
end

local function house_of(pdata)
    local p = pdata.hero:get_point()
    local index = City.index_at(p:get_x(), p:get_y())
    for _, house in ipairs(houses) do
        if index and house.floor[index] then
            return house
        end
    end
end

---屋里还有没搜的箱子时，F 先让给箱子
local function crate_waiting(house)
    for _, obj in ipairs(AirdropAndCrates.list()) do
        local index = City.index_at(obj.point:get_x(), obj.point:get_y())
        if index and house.floor[index] then
            return true
        end
    end
    return false
end

---门口有没有人或感染者，有就关不上
local function doorway_clear(house)
    for _, index in ipairs(house.doors) do
        local x, y = City.cell_center(index)
        local blocked = false
        State.world:each_entity(x, y, 95, function(e)
            blocked = blocked or e.living == true
        end)
        if blocked then
            return false
        end
    end
    return true
end

local function intruder(house)
    local p = house.point
    local found = false
    State.world:each_entity(p:get_x(), p:get_y(), 420, function(e)
        local index = e.zdata and e.zdata.unit:is_alive() and City.index_at(e.cx, e.cy)
        found = found or (index and house.floor[index] == true)
    end)
    return found
end

local function open_doors(house, why)
    house.closed = false
    house.ready_at = now() + Flow.cooldown
    City.set_barrier(house.doors, false)
    HudBridge.play_sfx_3d('gate_slam', house.point, true)
    HudBridge.broadcast(why)
end

local function close_doors(pdata, house)
    pdata.hero:stop()
    Channel.start(pdata, 'safehouse', Flow.close_sec, function(completed)
        if not completed or house.closed then
            return
        end
        if intruder(house) then
            HudBridge.notify(pdata.player, '屋里还有感染者，先清干净。')
        elseif not doorway_clear(house) then
            HudBridge.notify(pdata.player, '门口有东西挡着，关不上。')
        elseif City.set_barrier(house.doors, true) then
            house.closed, house.closed_until, house.warned = true, now() + Flow.hold_sec, false
            HudBridge.play_sfx_3d('gate_slam', house.point, true)
            HudBridge.broadcast(string.format('|cFF4ADE80【%s】门已关上，最多撑 %d 秒。屋里的人会慢慢恢复，再按 F 开门。|r', house.name, Flow.hold_sec))
        else
            -- 没有门的模型：原地休整一次
            house.ready_at = now() + Flow.cooldown
            house.resting_until = now() + Flow.hold_sec / 3
            HudBridge.broadcast('【' .. house.name .. '】门轴坏了关不上，抓紧时间包扎，留人看着门口。')
        end
    end)
end

local function hand_out(pdata, house)
    pdata.hero:stop()
    HudBridge.play_sfx_3d('loot_open', house.point)
    Channel.start(pdata, 'supply', Flow.supply_sec, function(completed)
        if not completed or house.served[pdata.player_id] then
            return
        end
        house.served[pdata.player_id] = true
        local got, seen = {}, {}
        for slot = 1, 2 do
            local gun = pdata.weapons[slot]
            local kind = gun and Weapons.get(gun.weapon_id).ammo_type
            if kind and not seen[kind] then
                seen[kind] = true
                local n = InventorySystem.add_ammo(pdata, kind, math.floor(InventorySystem.ammo_cap(pdata, kind) * Flow.ammo_ratio))
                if n > 0 then
                    got[#got + 1] = LootAndContracts.AMMO[kind].name .. ' +' .. n
                end
            end
        end
        local med = LootAndContracts.CONSUMABLES[Flow.medical]
        if InventorySystem.add_item(pdata, { kind = 'consumable', id = Flow.medical, value = med.value }) then
            got[#got + 1] = med.name
        end
        local armor = pdata.armor
        if armor and armor.durability < armor.max_durability * Flow.armor_ratio then
            armor.durability = armor.max_durability * Flow.armor_ratio
            got[#got + 1] = '护甲补强'
        end
        HudBridge.notify(pdata.player, '|cFF4ADE80补给柜：' .. (#got > 0 and table.concat(got, '、') or '你什么都不缺') .. '|r')
    end)
end

---这间屋子现在按 F 会做什么；不在屋里返回 nil
---@return string?
function Safehouse.prompt(pdata)
    local house = house_of(pdata)
    if not house or crate_waiting(house) then
        return nil
    elseif house.closed then
        return string.format('F 开门（还能撑 %d 秒）', math.max(0, math.ceil(house.closed_until - now())))
    elseif house.transit and not house.served[pdata.player_id] then
        return 'F 领取补给'
    elseif now() < house.ready_at then
        return string.format('门还在修，%d 秒后能关', math.ceil(house.ready_at - now()))
    end
    return 'F 关门休整'
end

---@return boolean handled
function Safehouse.try_interact(pdata)
    local house = house_of(pdata)
    if not house or Channel.is_busy(pdata) or crate_waiting(house) then
        return false
    end
    if house.closed then
        open_doors(house, '【' .. house.name .. '】' .. HudBridge.display_name(pdata) .. ' 打开了门，继续前进。')
    elseif house.transit and not house.served[pdata.player_id] then
        hand_out(pdata, house)
    elseif now() < house.ready_at then
        -- 门用不了时不拦着屋里的其他交互
        return false
    else
        close_doors(pdata, house)
    end
    return true
end

---全队是否都躲在关着门的安全屋里，导演据此停手
---@return boolean
function Safehouse.all_inside()
    local squad = State.get_active_players()
    for _, pdata in ipairs(squad) do
        local house = house_of(pdata)
        if not house or not house.closed then
            return false
        end
    end
    return #squad > 0
end

---有墙被炸开时检查：关着的门少了一格就算守不住了
function Safehouse.on_breach()
    for _, house in ipairs(houses) do
        if house.closed then
            for _, index in ipairs(house.doors) do
                if not City.is_sealed(index) then
                    open_doors(house, '|cFFEF4444【' .. house.name .. '】门被炸开了！|r')
                    break
                end
            end
        end
    end
end

local function reach(house)
    house.reached = true
    if not house.transit then
        return
    end
    State.flow_stats.safehouses = State.flow_stats.safehouses + 1
    if not State.uses_cash() then
        HudBridge.broadcast('抵达' .. house.name .. '，按 F 领补给，再按 F 关门休整。')
        return
    end
    for _, ally in ipairs(State.get_active_players()) do
        State.award_cash(ally, Flow.bounty)
    end
    HudBridge.broadcast(string.format('|cFF4ADE80【抵达%s】全队每人 +$%d。按 F 领补给，再按 F 关门休整。|r', house.name, Flow.bounty))
end

local function tick()
    local t = now()
    for _, house in ipairs(houses) do
        if house.closed then
            if t >= house.closed_until then
                NoiseSystem.emit(house.point, Flow.breach_noise, true)
                open_doors(house, '|cFFEF4444【' .. house.name .. '】门被撞开了！|r')
            elseif not house.warned and t >= house.closed_until - Flow.warn_sec then
                house.warned = true
                HudBridge.broadcast('|cFFFF9800【' .. house.name .. '】门快撑不住了，准备出发！|r')
            end
        end
    end
    for _, pdata in ipairs(State.get_active_players()) do
        local house = house_of(pdata)
        if house then
            if not house.reached then
                reach(house)
            end
            if (house.closed or t < (house.resting_until or 0)) and not pdata.downed then
                local max = pdata.hero:get_attr('最大生命')
                local hp = pdata.hero:get_hp()
                if hp < max * Flow.heal_cap then
                    pdata.hero:set_hp(math.min(max * Flow.heal_cap, hp + max * Flow.heal_ratio))
                end
            end
        end
    end
end

function Safehouse.start()
    Safehouse.setup()
    y3.ltimer.loop(1.0, function(timer)
        if State.ended then
            timer:remove()
        else
            tick()
        end
    end)
end

return Safehouse
