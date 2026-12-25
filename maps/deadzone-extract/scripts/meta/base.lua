local ROOT = (...):match('^(.*)scripts%.') or ''
local Config = require(ROOT .. 'configs.expedition')
local Loot = require(ROOT .. 'configs.loot_and_contracts')
local Fort = require(ROOT .. 'configs.fortifications')
local Inventory = require(ROOT .. 'scripts.core.inventory_system')
local Archive = require(ROOT .. 'scripts.meta.archive_system')
local Hud = require(ROOT .. 'scripts.ui.hud_bridge')
local Base = {}

function Base.init(p)
    p.profile.base = p.profile.base or {}
    p.profile.materials = p.profile.materials or {0, 0, 0}
    p.salvage = {0, 0, 0}
end

function Base.show(p)
    local m = p.profile.materials
    Hud.notify(p.player, string.format('基地库存  废铁%d / 元件%d / 抗生素%d  ·  本局待带出 %d/%d/%d', m[1],m[2],m[3],p.salvage[1],p.salvage[2],p.salvage[3]))
    for _, b in ipairs(Config.buildings) do
        local status = p.profile.base[b.id] and '已建' or ('-build '..b.id..'  $5000 + '..Config.materials[b.mat]..'×2')
        Hud.notify(p.player, b.name..' ['..status..'] '..b.effect)
    end
    Hud.notify(p.player, '-craft wall 消耗2废铁 / -craft turret 消耗2废铁和2元件')
end

function Base.build(p, id)
    local prof = p.profile
    for _, b in ipairs(Config.buildings) do
        if b.id == id and not prof.base[id] then
            if prof.cash < 5000 or prof.materials[b.mat] < 2 then
                Hud.notify(p.player, '库存不足，需 $5000 和 '..Config.materials[b.mat]..'×2')
                return
            end
            prof.cash = prof.cash - 5000
            prof.materials[b.mat] = prof.materials[b.mat] - 2
            prof.base[id] = true
            Archive.save_profile(p.player, prof)
            Hud.play_sfx_2d('ui_purchase', p.player)
            Hud.notify(p.player, b.name..'建成。开局补给在出发时发放。')
            return
        end
    end
    Hud.notify(p.player, '设施已建或名称无效，输入 -base 查看。')
end

function Base.craft(p, id)
    local r, m = Config.recipes[id], p.profile.materials
    if not r or not p.profile.base.workshop or m[1] < r.scrap or m[2] < r.chip then
        Hud.notify(p.player, '检查工程车间、材料与配方，输入 -base 查看。')
        return
    end
    local f = Fort.get(r.id)
    if Inventory.add_item(p, {kind='fort', id=r.id, value=f.value}) then
        m[1], m[2] = m[1] - r.scrap, m[2] - r.chip
        Archive.save_profile(p.player, p.profile)
        Hud.play_sfx_2d('ui_purchase', p.player)
        Hud.notify(p.player, f.name..'已放入背包。')
    end
end

function Base.supply(p)
    local b = p.profile.base
    if b.armory then
        for _, id in ipairs({'pistol_smg','rifle_556'}) do
            Inventory.add_ammo(p, id, Loot.AMMO[id].pack_amount)
        end
    end
    if b.clinic then
        Inventory.add_item(p, {kind='consumable', id='medkit', value=Loot.CONSUMABLES.medkit.value})
    end
end

function Base.salvage(p)
    local id = math.random(1,3)
    p.salvage[id] = p.salvage[id] + 1
    Hud.notify(p.player, Config.materials[id]..' +1，撤离后入库。')
end

return Base
