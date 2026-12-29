--[[
    出货计算：风险层 × 主题 × 保底 × 口径偏置 → 掉落清单
    ================================================================
    纯计算，不碰引擎和玩家状态，单测和胜率压测直接调用同一份。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Weapons            = require(ROOT .. 'configs.weapons')
local Fortifications     = require(ROOT .. 'configs.fortifications')
local LootAndContracts   = require(ROOT .. 'configs.loot_and_contracts')
local ArmorAndThrowables = require(ROOT .. 'configs.armor_and_throwables')
local TacticalDepth      = require(ROOT .. 'configs.tactical_depth')
local MapsRoster         = require(ROOT .. 'configs.maps_roster')
local GameBalance        = require(ROOT .. 'configs.game_balance')

local LootRoller = {}

local RULES = LootAndContracts.RULES
local RED_ITEMS = { 'cipher_drive', 'perfect_serum' }
local RARITY_ORDER = { 'common', 'uncommon', 'rare', 'epic', 'legendary' }
local HIGH_TIER = { epic = true, legendary = true }

local function hit(rng, chance)
    return rng:int(1, 100000) <= chance * 100000
end

local function sorted_keys(t)
    local keys = {}
    for k in next, t do
        keys[#keys + 1] = k
    end
    table.sort(keys)
    return keys
end

---本图允许的枪，按品质
---@return string[]
function LootRoller.guns_of(map_cfg, rarity)
    local list = {}
    for _, gid in ipairs(Weapons.BY_RARITY[rarity] or {}) do
        if MapsRoster.is_weapon_allowed(map_cfg, Weapons.get(gid)) then
            list[#list + 1] = gid
        end
    end
    return list
end

---本图允许的最高品质枪池，用于空投、密室
---@return string[]
function LootRoller.top_guns(map_cfg)
    for i = #RARITY_ORDER, 1, -1 do
        local list = LootRoller.guns_of(map_cfg, RARITY_ORDER[i])
        if #list > 0 then
            return list
        end
    end
    return {}
end

---第一件本图允许的工事
---@param wishlist string[] 从最想要的排起
---@return table? fort_cfg
function LootRoller.first_fort(map_cfg, wishlist)
    for _, fid in ipairs(wishlist) do
        local fcfg = Fortifications.get(fid)
        if MapsRoster.is_fort_allowed(map_cfg, fid, fcfg) then
            return fcfg
        end
    end
    return nil
end

---@param rng Prng
---@param ctx table
local function roll_ammo(rng, ctx, theme, zone_id)
    local entries = {}
    for _, e in ipairs(RULES.ammo_weights) do
        if zone_id ~= 'green' or e[1] ~= 'sniper_heavy' then
            local bias = ctx.calibers[e[1]] and GameBalance.PLAYER.ammo_drop_bias or 1
            entries[#entries + 1] = { e[1], math.floor(e[2] * bias * 10) }
        end
    end
    local id = rng:weighted(entries)
    local amount = LootAndContracts.AMMO[id].pack_amount * (theme.ammo or 1) * ctx.ammo_mult
    return { kind = 'ammo', id = id, amount = math.max(1, math.floor(amount + 0.5)) }
end

local function allowed_ids(list, is_allowed)
    local out = {}
    for _, id in ipairs(sorted_keys(list)) do
        if is_allowed(id) then
            out[#out + 1] = id
        end
    end
    return out
end

---@type table<string, fun(rng: Prng, ctx: table, ztbl: table, tier: number): table?>
local MAIN = {}

function MAIN.weapon(rng, ctx, ztbl, tier)
    local entries = {}
    for _, rarity in ipairs(RARITY_ORDER) do
        local w = ztbl.weapon_rarity_weights[rarity]
        if w > 0 and #LootRoller.guns_of(ctx.map_cfg, rarity) > 0 then
            local boost = HIGH_TIER[rarity] and tier or (rarity == 'rare' and ctx.luck or 1)
            entries[#entries + 1] = { rarity, math.floor(w * boost * 100) }
        end
    end
    if #entries == 0 then
        -- 该层的品质本图都不产出时，给本图最低档，避免空箱
        for _, rarity in ipairs(RARITY_ORDER) do
            if #entries == 0 and #LootRoller.guns_of(ctx.map_cfg, rarity) > 0 then
                entries[1] = { rarity, 1 }
            end
        end
    end
    local wcfg = Weapons.get(rng:pick(LootRoller.guns_of(ctx.map_cfg, (rng:weighted(entries)))))
    return { kind = 'weapon', id = wcfg.id, value = math.floor(wcfg.value * ctx.value_mult), high = HIGH_TIER[wcfg.rarity] }
end

function MAIN.fort(rng, ctx, ztbl)
    local pool = {}
    for _, fid in ipairs(ztbl.fort_pool) do
        if MapsRoster.is_fort_allowed(ctx.map_cfg, fid, Fortifications.get(fid)) then
            pool[#pool + 1] = fid
        end
    end
    local fcfg = Fortifications.get(rng:pick(pool))
    return { kind = 'fort', id = fcfg.id, value = math.floor(fcfg.value * ctx.value_mult) }
end

function MAIN.armor(rng, ctx)
    local pool = allowed_ids(ArmorAndThrowables.ARMORS, function(id)
        return MapsRoster.is_armor_allowed(ctx.map_cfg, id)
    end)
    local acfg = ArmorAndThrowables.get_armor(rng:pick(pool))
    return { kind = 'armor', id = acfg.id, value = math.floor(acfg.value * ctx.value_mult) }
end

function MAIN.goods(rng, ctx, ztbl, tier)
    local entries = {}
    for _, vid in ipairs(ztbl.valuable_pool) do
        local boost = LootAndContracts.VALUABLES[vid].value >= RULES.high_value and tier or 1
        entries[#entries + 1] = { vid, math.floor(100 * boost) }
    end
    local vcfg = LootAndContracts.VALUABLES[rng:weighted(entries)]
    return { kind = 'valuable', id = vcfg.id, value = math.floor(vcfg.value * ctx.value_mult), high = vcfg.value >= RULES.high_value }
end

---开一个箱子
---@param rng Prng
---@param zone_id string
---@param theme_id string
---@param ctx table { map_cfg, luck, red_mult, value_mult, ammo_mult, calibers, pity }
---@return table[] drops, boolean high 是否出了高价值物
function LootRoller.roll(rng, zone_id, theme_id, ctx)
    local ztbl = LootAndContracts.ZONE_LOOT_TABLES[zone_id]
    local theme = LootAndContracts.THEMES[theme_id]
    local pity = math.max(0, math.min(RULES.pity_cap, ctx.pity - RULES.pity_free))
    local tier = ctx.luck * (1 + pity * RULES.pity_tier)
    local drops = { roll_ammo(rng, ctx, theme, zone_id) }

    if hit(rng, GameBalance.INTERACTION.throwable_drop_rate * (theme.throwable or 1)) then
        drops[#drops + 1] = { kind = 'throwable', amount = 1, id = rng:pick(allowed_ids(ArmorAndThrowables.THROWABLES, function(id)
            return MapsRoster.is_throwable_allowed(ctx.map_cfg, id)
        end)) }
    end
    if hit(rng, RULES.gadget_chance * (theme.gadget or 1)) then
        local gcfg = TacticalDepth.get_gadget(rng:pick(ctx.map_cfg.exclusive_gadgets))
        drops[#drops + 1] = { kind = 'gadget', id = gcfg.id, value = gcfg.value }
    elseif hit(rng, RULES.attachment_chance * (theme.attachment or 1)) then
        local acfg = TacticalDepth.get_attachment(rng:pick(sorted_keys(TacticalDepth.ATTACHMENTS)))
        drops[#drops + 1] = { kind = 'attachment', id = acfg.id, value = acfg.value }
    end

    if not ctx.equipment_only and hit(rng, ztbl.red_chance * ctx.red_mult * ctx.luck * (theme.red or 1) * (1 + pity * RULES.pity_red)) then
        local vcfg = LootAndContracts.VALUABLES[rng:pick(RED_ITEMS)]
        drops[#drops + 1] = { kind = 'valuable', id = vcfg.id, value = math.floor(vcfg.value * ctx.value_mult), high = true, red = true }
        return drops, true
    end

    local slice = GameBalance.INTERACTION.armor_drop_slice
    local kind = rng:weighted({
        { 'weapon', math.floor(ztbl.weapon_chance * theme.weapon * 1000) },
        { 'fort',   math.floor(ztbl.fort_chance * theme.fort * 1000) },
        { 'armor',  math.floor(slice * theme.armor * 1000) },
        { 'goods',  ctx.equipment_only and 0 or math.floor((1 - ztbl.weapon_chance - ztbl.fort_chance - slice) * theme.goods * 1000) },
    })
    local main = MAIN[kind](rng, ctx, ztbl, tier)
    drops[#drops + 1] = main

    local roll, acc = rng:int(1, 1000), 0
    for _, e in ipairs(theme.extras) do
        acc = acc + e[2]
        if roll <= acc then
            drops[#drops + 1] = { kind = 'consumable', id = e[1], value = LootAndContracts.CONSUMABLES[e[1]].value }
            break
        end
    end
    return drops, main.high or false
end

---普通箱沿用原有随机流。边缘奖励优先入包，避免只剩一格时被普通物资挤掉。
function LootRoller.roll_box(box, ctx)
    local drops, high = LootRoller.roll(box.rng, box.loot_zone or box.zone_id, box.theme, ctx)
    if ctx.equipment_only or not box.cache_tier then return drops, high end
    local pool = assert(LootAndContracts.CACHE_REWARDS[box.cache_tier])
    local item = LootAndContracts.VALUABLES[box.rng:fork('cache_bonus'):weighted(pool)]
    local bonus = { kind = 'valuable', id = item.id, value = math.floor(item.value * ctx.value_mult),
        high = item.value >= RULES.high_value, red = item.rarity == 'red_loot' }
    -- 常规抽到大红时先保留大红。
    table.insert(drops, 1, bonus)
    for i, drop in ipairs(drops) do
        if drop.red then
            table.insert(drops, 1, table.remove(drops, i))
            break
        end
    end
    return drops, high or bonus.high
end

return LootRoller
