local ROOT = (...):match('^(.*)scripts%.') or ''
local Inventory = require(ROOT .. 'scripts.core.inventory_system')
local Forts = require(ROOT .. 'configs.fortifications')
local Gear = require(ROOT .. 'configs.rogue_gear')
local Weapons = require(ROOT .. 'configs.weapons')
local Depth = require(ROOT .. 'configs.tactical_depth')
local Armor = require(ROOT .. 'configs.armor_and_throwables')
local Check = require(ROOT .. 'scripts.core.loot_checks')
local State = require(ROOT .. 'scripts.core.state')
local Equipment = {}

-- 将生成器的样例 ID 转为背包可识别的底材。特殊效果跟随实例，不污染同型号的旧武器。
function Equipment.item(drop)
    local id = Gear.bases[drop.id] or drop.id
    local configs = {
        weapon = Weapons.get, armor = Armor.get_armor, attachment = Depth.get_attachment, fortification = Forts.get,
        accessory = function(key) return Gear.accessories[key] end,
        trigger_item = function(key) return Gear.triggers[key] end,
    }
    local read = assert(configs[drop.type], '未知装备类型 ' .. tostring(drop.type))
    local cfg = assert(read(id), '没有装备底材 ' .. tostring(id))
    local unique = drop.type == 'weapon' and Gear.unique(drop.id)
    assert(drop.rarity == (unique or cfg).rarity, '底材品质不匹配 ' .. id)
    local kind = drop.type == 'fortification' and 'fort' or drop.type
    return { kind=kind, id=id, mod=drop.mod, unique_id=unique and drop.id or nil, value=cfg.value }
end

function Equipment.start(p, capacity)
    if capacity == nil then capacity = Gear.accessory_slots end
    Check.integer(capacity, 'accessory_slots', 0)
    p.rogue = { capacity=capacity, accessories={}, bars={} }
    for _, bar in ipairs(Gear.bars) do p.rogue.bars[bar.command] = {} end
end

-- 快捷格引用背包物品实例。背包排序、交易或使用后不会误触相邻物品。
function Equipment.shortcuts(p, bar)
    local slots = p.rogue.bars[bar.command]
    for i=1,bar.capacity do
        local item = slots[i]
        if item and (item.owner_pid ~= p.player_id or not Inventory.index_of(p, item)) then slots[i] = nil end
    end
    return slots
end

function Equipment.bind(p, index)
    local item = p.bag[index]
    if not item or item.owner_pid ~= p.player_id then return false, '请选择自己的物品。' end
    for _, bar in ipairs(Gear.bars) do
        if bar.kinds[item.kind] or (item.kind == 'consumable' and bar.consumables and bar.consumables[item.id]) then
            local slots, free = Equipment.shortcuts(p, bar)
            for i=1,bar.capacity do
                if slots[i] == item then
                    slots[i] = nil
                    return true, '已取消快捷位。'
                end
                if not slots[i] and not free then free = i end
            end
            if not free then return false, bar.name .. '快捷位已满。' end
            slots[free] = item
            return true, '已绑定，输入 -' .. bar.command .. ' ' .. free .. ' 使用。'
        end
    end
    return false, '这件物品不能放入快捷位。'
end

function Equipment.limit(slot)
    local unique = Gear.unique(slot.unique_id)
    local rarity = (unique or Weapons.get(slot.weapon_id)).rarity
    return assert(Gear.attachment_limits[rarity], '未配置配件容量 ' .. rarity)
end

function Equipment.count(slot)
    local n = 0
    for _, key in ipairs(Gear.attachment_slots) do
        if slot.attachments and slot.attachments[key] then n = n + 1 end
    end
    return n
end

function Equipment.wear(p, index)
    local item = p.bag[index]
    if not p.rogue or not item or item.owner_pid ~= p.player_id or item.kind ~= 'accessory' then
        return false, '请选择自己的饰品。'
    end
    local worn = p.rogue.accessories
    if #worn >= p.rogue.capacity then return false, '饰品槽已满，先用 -unwear 格号卸下。' end
    assert(Gear.accessories[item.id], '未知饰品 ' .. tostring(item.id))
    worn[#worn+1] = table.remove(p.bag, index)
    if Equipment.on_change then Equipment.on_change(p) end
    return true, '已装备 ' .. Gear.accessories[item.id].name
end

function Equipment.unwear(p, index)
    local worn = p.rogue and p.rogue.accessories
    if not worn or not worn[index] then return false, '请选择已装备的饰品。' end
    if #p.bag >= p.bag_limit then return false, '背包已满。' end
    p.bag[#p.bag+1] = table.remove(worn, index)
    if Equipment.on_change then Equipment.on_change(p) end
    return true, '饰品已放回背包。'
end

function Equipment.apply(p, slot, eff, now)
    eff.reload_time=eff.reload_time/(1+(p.growth and p.growth.reload or 0))
    for _, item in ipairs(p.rogue.accessories) do
        local a = Gear.accessories[item.id]
        if a.reload_speed then eff.reload_time = eff.reload_time / a.reload_speed end
        if a.split_count then eff.split = a end
    end
    local gun = Gear.unique(slot.unique_id)
    local rage = Gear.passive(p,'rage')
    if rage then
        local cap = p.hero:get_attr('最大生命')
        local lost = math.max(0, cap - p.hero:get_hp())
        local steps = math.floor(lost * 100 / (cap * rage.step_pct))
        eff.damage = eff.damage * (1 + math.min(steps * rage.bonus_pct, rage.cap_pct) / 100)
    end
    local crowd = Gear.passive(p,'crowd_rage')
    if crowd then
        local pt = p.hero:get_point()
        local nearby = 0
        for _, z in y3.util.sortPairs(State.zombies) do
            if z.unit:is_alive() and z.unit:get_point():get_distance_with(pt) <= crowd.radius then
                nearby = nearby + 1
            end
        end
        local steps = math.floor(nearby / crowd.per_enemies)
        if steps > 0 then
            eff.damage = eff.damage * (1 + math.min(steps * crowd.bonus_pct, crowd.cap_pct) / 100)
        end
    end
    if gun then
        eff.on_hit,eff.kill,eff.effect_scale=gun.on_hit,gun.kill,gun.scale
        eff.rpm=eff.rpm*(gun.rpm or 1)
    end
    local mod=slot.mod
    if mod then
        local v=mod.values
        for _,key in ipairs({'damage','rpm','range','reload_time','spread_deg','special_mult'}) do
            if v[key] then eff[key]=eff[key]*v[key] end
        end
        eff.crit_chance=eff.crit_chance+(v.crit or 0)
        eff.armor_pen=eff.armor_pen+(v.penetration or 0)+(mod.pen or 0)
        eff.chem,eff.affixes=mod.on_hit,v
    end
    eff.elite_pen,eff.weakness = Gear.passive(p,'elite_pen'),(Gear.passive(p,'weakness') or 1)*(1+(p.growth and p.growth.weakness or 0))
    if gun and gun.step_seconds and slot.last_round and now - slot.last_round <= gun.step_seconds then
        local steps = math.floor((now - slot.burst_start) / gun.step_seconds)
        if steps*gun.rpm_step>=gun.rpm_cap then eff.push=gun.full_push end
        eff.rpm = eff.rpm * (1 + math.min(gun.rpm_cap, steps * gun.rpm_step))
    end
end

function Equipment.fired(slot, now)
    local gun = Gear.unique(slot.unique_id)
    if not gun or not gun.step_seconds then return end
    if not slot.last_round or now - slot.last_round > gun.step_seconds then slot.burst_start = now end
    slot.last_round = now
end

-- 迁移前完整校验，冲突或容量不足时两把枪都不改。
function Equipment.transfer(p, from, to)
    local a, b = p.weapons[from], p.weapons[to]
    if not p.rogue or not a or not b or a == b then return false, '请选择另一把枪。' end
    local count = Equipment.count(a)
    if count == 0 then return false, '来源枪没有配件。' end
    if count + Equipment.count(b) > Equipment.limit(b) then return false, '目标枪配件槽不足。' end
    for _, key in ipairs(Gear.attachment_slots) do
        local id = a.attachments[key]
        if id and b.attachments and b.attachments[key] then return false, '请先拆下同类配件。' end
        if id and Depth.get_attachment(id).suppressed and Weapons.get(b.weapon_id).suppressed then
            return false, '目标枪已消音。'
        end
    end
    b.attachments = b.attachments or {}
    for _, key in ipairs(Gear.attachment_slots) do
        if a.attachments[key] then b.attachments[key] = a.attachments[key] end
    end
    a.attachments = {}
    Equipment.clamp_mag(p, a)
    return true, '配件已迁移。'
end

function Equipment.clamp_mag(p, slot)
    local cfg = Weapons.get(slot.weapon_id)
    local excess = slot.mag - cfg.mag_size
    if excess > 0 then
        slot.mag = cfg.mag_size
        Inventory.add_ammo(p, cfg.ammo_type, excess)
    end
end

function Equipment.detach(p, key)
    local slot = p.weapons[p.active_slot]
    local id = slot and slot.attachments and slot.attachments[key]
    if not p.rogue or not id then return false, '没有该配件。可选 muzzle / magazine / optic / core。' end
    if #p.bag >= p.bag_limit then return false, '背包已满。' end
    local cfg = Depth.get_attachment(id)
    p.bag[#p.bag+1] = {kind='attachment', id=id, value=cfg.value, owner_pid=p.player_id}
    slot.attachments[key] = nil
    if cfg.mag_mult then Equipment.clamp_mag(p, slot) end
    return true, '已拆下 ' .. cfg.name
end

return Equipment
