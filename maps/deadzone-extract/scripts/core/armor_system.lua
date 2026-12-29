--[[
    防弹衣、临时护盾与防弹插板维修系统（Armor System v1.4）
    ================================================================
    - 5 档独立写实护甲（白 1 级警用防刺 -> 金 5 级 EOD 重型防爆甲）。
    - 在 '单位-受到伤害前' 事件中：
      1) 优先吸收防化重盾手 [C] 产生的临时护盾；
      2) 按护甲减伤率吸收伤害并扣减耐久（受重盾手 -30% 耐损减免）；
      3) 耐久归零触发插板碎裂音效与警告提示。
    - 新增 [K] 键 / -repair_armor 消耗军用防弹插板随时修甲（受军械台 + 平台军需助手 +30% 加成）。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Gear = require(ROOT .. 'configs.rogue_gear')
local Combat = require(ROOT .. 'scripts.core.combat')
local Rarity             = require(ROOT .. 'configs.rarity')
local ArmorAndThrowables = require(ROOT .. 'configs.armor_and_throwables')
local GameBalance        = require(ROOT .. 'configs.game_balance')
local State              = require(ROOT .. 'scripts.core.state')
local HudBridge          = require(ROOT .. 'scripts.ui.hud_bridge')
local PlatformStore      = require(ROOT .. 'scripts.meta.platform_store')
local Channel            = require(ROOT .. 'scripts.core.channel')
local Tuning             = require(ROOT .. 'scripts.core.tuning')
local InventorySystem    = require(ROOT .. 'scripts.core.inventory_system')

local ArmorSystem = {}

-- 延迟注入移速刷新回调（避免与 weapon_system 循环依赖）
ArmorSystem.on_armor_changed = nil

---为玩家穿戴指定护甲
---@param pdata table
---@param armor_id string
---@return boolean
function ArmorSystem.equip(pdata, armor_id, durability)
    local acfg = ArmorAndThrowables.get_armor(armor_id)
    if not acfg then
        return false
    end
    pdata.armor = {
        id             = acfg.id,
        durability     = durability or acfg.max_durability,
        max_durability = acfg.max_durability,
    }
    if ArmorSystem.on_armor_changed then
        ArmorSystem.on_armor_changed(pdata)
    end
    HudBridge.notify(pdata.player, string.format(
        '穿戴护甲：%s（减伤 %d%% | 耐久 %d | 移速修正 %d）',
        Rarity.format(acfg.rarity, acfg.name),
        math.floor(acfg.damage_reduce * 100),
        math.floor(pdata.armor.durability),
        acfg.move_penalty or 0
    ))
    return true
end

function ArmorSystem.equip_bag(p, index)
    local item = p.bag[index]
    if not p.rogue or not item or item.owner_pid ~= p.player_id or item.kind ~= 'armor' then return false end
    local old = p.armor
    if not ArmorSystem.equip(p, item.id, item.durability) then return false end
    p.armor.mod=item.mod
    if ArmorSystem.on_armor_changed then ArmorSystem.on_armor_changed(p) end
    if old then
        p.bag[index] = {kind='armor', id=old.id, owner_pid=p.player_id,
            durability=old.durability, mod=old.mod, value=ArmorAndThrowables.get_armor(old.id).value}
    else
        table.remove(p.bag, index)
    end
    return true
end

---修复当前护甲耐久（配合防弹插板、军械维护台与平台【战地智能军需助手】+30% 加成）
---@param pdata table
---@param amount number
---@return boolean
function ArmorSystem.repair(pdata, amount)
    if not pdata or not pdata.armor then
        return false
    end
    local prof = pdata.profile or {}
    local bench_mult = 1 + ArmorAndThrowables.hideout_level('armory_bench', prof.armory_level).repair_bonus
    local plat_mult = 1 + PlatformStore.perk(pdata.player, 'repair_bonus', 0)
    local gain = math.floor(amount * bench_mult * plat_mult * (Gear.armor(pdata,"repair") or 1))
    pdata.armor.durability = math.min(pdata.armor.max_durability, (pdata.armor.durability or 0) + gain)
    HudBridge.play_sfx_2d('armor_repair', pdata.player)
    HudBridge.notify(pdata.player, string.format(
        '|cFF4ADE80防弹插板更换完毕（+%d）：%d / %d|r',
        gain, math.floor(pdata.armor.durability), math.floor(pdata.armor.max_durability)
    ))
    return true
end

---消耗背包中的 1 块【军用防弹插板】读条修甲（快捷键 K 或 -repair_armor）
---@param pdata table
---@return boolean
function ArmorSystem.use_armor_plate(pdata, selected)
    if not State.ready(pdata) or Channel.is_busy(pdata) then
        return false
    end
    if not pdata.armor then
        HudBridge.notify(pdata.player, '你尚未穿戴任何护甲。')
        return false
    end
    if pdata.armor.durability >= pdata.armor.max_durability then
        HudBridge.notify(pdata.player, '当前护甲耐久已满，无需更换插板。')
        return false
    end
    local index = InventorySystem.find_consumable(pdata, 'armor_plate', selected)
    if not index then
        HudBridge.notify(pdata.player, '背包里没有【军用防弹插板】（可在营地购买或搜箱获取）。')
        return false
    end

    local item = pdata.bag[index]
    local dur = GameBalance.INTERACTION.armor_plate_time * Tuning.final(pdata, 'interact')
    HudBridge.notify(pdata.player, string.format('正在插入防弹陶瓷插板（%.1f 秒）...', dur))
    Channel.start(pdata, 'armor_plate', dur, function(completed)
        local pos = InventorySystem.index_of(pdata, item)
        if completed and pos then
            table.remove(pdata.bag, pos)
            ArmorSystem.repair(pdata, GameBalance.INTERACTION.armor_plate_repair)
        else
            HudBridge.notify(pdata.player, '更换插板被打断，插板未消耗。')
        end
    end)
    return true
end

---获取玩家护甲/角色提供的猎手扑杀控制减免（0 ~ 1.0，防化重盾手完全免疫）
---@param pdata table
---@return number
function ArmorSystem.get_pounce_resist(pdata)
    if pdata and pdata.class_cfg and pdata.class_cfg.immune_pounce then
        return 1.0
    end
    if not pdata or not pdata.armor or pdata.armor.durability <= 0 then
        return 0
    end
    local acfg = ArmorAndThrowables.get_armor(pdata.armor.id)
    return math.min(1,((acfg and acfg.pounce_resist) or 0)+(Gear.armor(pdata,'resist') or 0))
end

---启动护甲与临时护盾减伤监听
function ArmorSystem.start()
    y3.game:event('单位-受到伤害前', function(trg, data)
        local target = data.target_unit or data.unit
        local pdata = State.get_player_by_unit(target)
        if not pdata then
            return
        end
        local inst = data.damage_instance
        if not inst then
            return
        end
        if pdata.rogue and y3.game.current_game_run_time()<(pdata.rogue.immune_until or 0) then
            inst:set_damage(0)
            return
        end
        local raw_dmg = inst:get_damage() or 0
        if raw_dmg <= 0 then
            return
        end

        local now = y3.game.current_game_run_time()
        local shield=pdata.rogue and pdata.rogue.shield
        if shield and now<pdata.rogue.shield_until and data.source_unit and State.zombies[data.source_unit:get_id()] then
            local pt=data.source_unit:get_point()
            if pt:get_distance_with(target:get_point())<=shield.range then
                State.world:schedule_burst(shield.burst,pt:get_x(),pt:get_y(),{source=Combat.source_of(pdata)})
            end
        end
        local remaining = raw_dmg

        -- 1. 优先消耗临时护盾（如防化重盾手 [C] 技能）
        if (pdata.temp_shield or 0) > 0 and now < (pdata.shield_until or 0) then
            local blocked = math.min(pdata.temp_shield, remaining)
            pdata.temp_shield = pdata.temp_shield - blocked
            remaining = remaining - blocked
            if remaining <= 0 then
                inst:set_damage(0)
                return
            end
        end

        -- 2. 防弹衣减伤与耐久损耗
        if not pdata.armor or pdata.armor.durability <= 0 then
            if remaining ~= raw_dmg then
                inst:set_damage(remaining)
            end
            return
        end

        local acfg = ArmorAndThrowables.get_armor(pdata.armor.id)
        if not acfg then
            return
        end

        local mod=pdata.armor.mod
        local shock=Gear.armor(pdata,'shock')
        local resistance=mod and mod.channel=='bullet' and data.is_normal_hit and mod.resistance or 0
        local absorbed = remaining * math.min(1,acfg.damage_reduce+(Gear.armor(pdata,'reduce') or 0)+resistance)
        local final_dmg = math.max(1, remaining - absorbed)
        inst:set_damage(final_dmg)

        local wear_mult = (pdata.class_cfg and pdata.class_cfg.armor_wear_mult) or 1.0
        pdata.armor.durability = math.max(0, pdata.armor.durability - absorbed * wear_mult * (Gear.armor(pdata,'wear') or 1))
        if pdata.armor.durability <= 0 then
            if shock then
                local pt=pdata.hero:get_point()
                -- 击退碰撞可能同步击杀下一只，不能在遍历怪物表时执行击退。
                local targets={}
                for _,z in y3.util.sortPairs(State.zombies) do
                    if z.unit:is_alive() and pt:get_distance_with(z.unit:get_point())<=shock.radius then
                        targets[#targets+1]=z
                    end
                end
                for _,z in ipairs(targets) do
                    if State.zombies[z.unit:get_id()]==z and z.unit:is_alive() then
                        State.world:shove(z.entity,pt:get_angle_with(z.unit:get_point()),shock.push,Combat.source_of(pdata))
                    end
                end
            end
            HudBridge.play_sfx_2d('armor_break', pdata.player)
            HudBridge.notify(pdata.player, '|cFFEF4444警告：你的防弹衣插板已碎裂失效！按 K 用插板修复或更换护甲！|r')
        end
    end)
end

return ArmorSystem
