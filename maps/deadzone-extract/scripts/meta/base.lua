local ROOT = (...):match('^(.*)scripts%.') or ''
local Config = require(ROOT .. 'configs.expedition')
local Loot = require(ROOT .. 'configs.loot_and_contracts')
local Fort = require(ROOT .. 'configs.fortifications')
local Inventory = require(ROOT .. 'scripts.core.inventory_system')
local Archive = require(ROOT .. 'scripts.meta.archive_system')
local Hud = require(ROOT .. 'scripts.ui.hud_bridge')
local Base = {}

function Base.init(p)
    p.salvage = {0, 0, 0}
end

function Base.show(p)
    local m = p.profile.materials
    Hud.notify(p.player, string.format('基地库存  废铁%d / 元件%d / 抗生素%d  ·  本局待带出 %d/%d/%d', m[1],m[2],m[3],p.salvage[1],p.salvage[2],p.salvage[3]))
    for _, b in ipairs(Config.buildings) do
        local lv = Config.level(p.profile, b.id)
        local nxt = b.levels[lv + 1]
        local status = nxt and string.format('-build %s  $%d + %s×%d', b.id, nxt.cost[1], Config.materials[b.mat], nxt.cost[2]) or '满级'
        Hud.notify(p.player, string.format('%s Lv.%d [%s] %s', b.name, lv, status, (nxt or b.levels[lv]).effect))
    end
    Hud.notify(p.player, '车间制造：-craft ' .. table.concat(Config.recipe_order, ' / '))
end

---建造或升级一座设施
---@return boolean
function Base.build(p, id)
    local prof = p.profile
    for _, b in ipairs(Config.buildings) do
        local lv = Config.level(prof, b.id)
        local nxt = b.levels[lv + 1]
        if b.id == id and nxt then
            local cash, count = nxt.cost[1], nxt.cost[2]
            if prof.cash < cash or prof.materials[b.mat] < count then
                Hud.notify(p.player, string.format('库存不足，%s Lv.%d 需要 $%d 和 %s×%d', b.name, lv + 1, cash, Config.materials[b.mat], count))
                return false
            end
            prof.cash = prof.cash - cash
            prof.materials[b.mat] = prof.materials[b.mat] - count
            prof.base[id] = lv + 1
            Archive.save_profile(p.player, prof)
            Hud.play_sfx_2d('ui_purchase', p.player)
            Hud.notify(p.player, string.format('%s 升至 Lv.%d：%s。', b.name, lv + 1, nxt.effect))
            return true
        end
    end
    Hud.notify(p.player, '设施已满级或名称无效，输入 -base 查看。')
    return false
end

---配方要的材料够不够、车间等级够不够
---@return boolean ok, string? reason
function Base.can_craft(p, id)
    local r, have = Config.recipes[id], p.profile.materials
    if not r then
        return false, '没有这张配方'
    elseif Config.level(p.profile, 'workshop') < r.level then
        return false, '需要 Lv.' .. r.level .. ' 工程车间'
    end
    for i, n in ipairs(r.mats) do
        if (have[i] or 0) < n then
            return false, Config.materials[i] .. '不足'
        end
    end
    return true
end

---@return boolean
function Base.craft(p, id)
    local ok, reason = Base.can_craft(p, id)
    if not ok then
        Hud.notify(p.player, reason .. '，输入 -base 查看。')
        return false
    end
    local r, have = Config.recipes[id], p.profile.materials
    local cfg = r.kind == 'fort' and Fort.get(r.id) or Loot.CONSUMABLES[r.id]
    if not Inventory.add_item(p, { kind = r.kind, id = r.id, value = cfg.value, from_stash = true }) then
        return false
    end
    for i, n in ipairs(r.mats) do
        have[i] = have[i] - n
    end
    Archive.save_profile(p.player, p.profile)
    Hud.play_sfx_2d('ui_purchase', p.player)
    Hud.notify(p.player, cfg.name .. '已放入背包。')
    return true
end

---出发时发放设施补给
function Base.supply(p)
    local armory, clinic = Config.building(p.profile, 'armory'), Config.building(p.profile, 'clinic')
    for _, id in ipairs(armory and armory.packs or {}) do
        Inventory.add_ammo(p, id, Loot.AMMO[id].pack_amount)
    end
    if armory and armory.grenades then
        p.throwables.frag_grenade = (p.throwables.frag_grenade or 0) + armory.grenades
    end
    for _, id in ipairs(clinic and clinic.items or {}) do
        Inventory.add_item(p, { kind = 'consumable', id = id, value = Loot.CONSUMABLES[id].value })
    end
end

function Base.salvage(p)
    local id = math.random(1,3)
    p.salvage[id] = p.salvage[id] + 1
    Hud.notify(p.player, Config.materials[id]..' +1，撤离后入库。')
end

return Base
