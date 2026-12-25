--[[
    战术投掷物系统（Throwable System v1.4）
    ================================================================
    4 种写实战术雷：
    - 按 [B] 循环切换当前选中的投掷物类型，按 [V] 精准投出当前选中雷（避免紧急救人扔错雷！）
    - 全量接入重装爆破手（+35%）与爆破专家强化卡（+35%）爆炸伤害加成
    - 爆炸伤害按 Lua 穿甲公式后以 '真实' 伤害结算并开启原生飘字，同步累加街区警戒度 Heat！
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Rarity             = require(ROOT .. 'configs.rarity')
local ArmorAndThrowables = require(ROOT .. 'configs.armor_and_throwables')
local Zombies            = require(ROOT .. 'configs.zombies')
local State              = require(ROOT .. 'scripts.core.state')
local HudBridge          = require(ROOT .. 'scripts.ui.hud_bridge')
local NoiseSystem        = require(ROOT .. 'scripts.core.noise_system')
local HeatSystem         = require(ROOT .. 'scripts.core.heat_system')

local ThrowableSystem = {}

local THROW_ORDER = { 'frag_grenade', 'flashbang', 'smoke_grenade', 'molotov' }

---计算玩家当前的爆破伤害倍率（重装爆破手 + 爆破专家三选一）
---@param pdata table?
---@return number
function ThrowableSystem.get_explosive_mult(pdata)
    if not pdata then return 1.0 end
    local class_mult = (pdata.class_cfg and pdata.class_cfg.explosive_mult) or 1.0
    local perk_mult = (pdata.perk_mods and pdata.perk_mods.explosive_mult) or 1.0
    return class_mult * perk_mult
end

---给玩家增加一枚投掷物
---@param pdata table
---@param throw_id string
---@param count integer?
function ThrowableSystem.add(pdata, throw_id, count)
    local cfg = ArmorAndThrowables.get_throwable(throw_id)
    if not cfg then
        return false
    end
    pdata.throwables = pdata.throwables or {}
    pdata.throwables[throw_id] = (pdata.throwables[throw_id] or 0) + (count or 1)
    if not pdata.selected_throwable or (pdata.throwables[pdata.selected_throwable] or 0) <= 0 then
        pdata.selected_throwable = throw_id
    end
    return true
end

---按 B 键在已持有的投掷物间循环切换
---@param pdata table
---@return string?
function ThrowableSystem.cycle(pdata)
    pdata.throwables = pdata.throwables or {}
    local cur = pdata.selected_throwable or THROW_ORDER[1]
    local start_idx = 1
    for i, tid in ipairs(THROW_ORDER) do
        if tid == cur then
            start_idx = i
            break
        end
    end
    for step = 1, #THROW_ORDER do
        local idx = ((start_idx + step - 1) % #THROW_ORDER) + 1
        local tid = THROW_ORDER[idx]
        if (pdata.throwables[tid] or 0) > 0 then
            pdata.selected_throwable = tid
            local cfg = ArmorAndThrowables.get_throwable(tid)
            HudBridge.notify(pdata.player, string.format(
                '切换投掷物 → %s（剩余 %d 枚，按 V 投掷）',
                Rarity.format(cfg.rarity, cfg.name), pdata.throwables[tid]
            ))
            return tid
        end
    end
    HudBridge.notify(pdata.player, '当前没有任何可用投掷物。')
    return nil
end

---检查某个坐标是否正处于烟雾弹掩护区中
---@param point Point
---@return boolean
function ThrowableSystem.is_in_smoke(point)
    if not point or not State.active_smokes then
        return false
    end
    local now = y3.game.current_game_run_time()
    for idx = #State.active_smokes, 1, -1 do
        local s = State.active_smokes[idx]
        if now >= s.expire_at then
            table.remove(State.active_smokes, idx)
        elseif point:get_distance_with(s.point) <= s.radius then
            return true
        end
    end
    return false
end

---投出指定（或当前 B 键选中）的投掷物
---@param pdata table
---@param throw_id string?
---@return boolean
function ThrowableSystem.throw(pdata, throw_id)
    if not pdata.alive or pdata.downed or pdata.extracted or not pdata.hero then
        return false
    end
    pdata.throwables = pdata.throwables or {}

    local chosen = throw_id
    if not chosen then
        local sel = pdata.selected_throwable
        if sel and (pdata.throwables[sel] or 0) > 0 then
            chosen = sel
        else
            for _, tid in ipairs(THROW_ORDER) do
                if (pdata.throwables[tid] or 0) > 0 then
                    chosen = tid
                    pdata.selected_throwable = tid
                    break
                end
            end
        end
    end

    if not chosen or (pdata.throwables[chosen] or 0) <= 0 then
        HudBridge.notify(pdata.player, '当前没有可用的战术投掷物（手雷/震撼弹/烟雾弹/燃烧瓶）。')
        return false
    end

    local cfg = ArmorAndThrowables.get_throwable(chosen)
    if not cfg then
        return false
    end

    pdata.throwables[chosen] = pdata.throwables[chosen] - 1

    -- 优先朝射程内最近敌人方向投掷，否则沿英雄当前面朝方向投出 520 距离
    local origin = pdata.hero:get_point()
    local target_pt = nil
    local enemies = y3.selector.create()
        :in_range(origin, cfg.cast_range)
        :is_enemy(pdata.player)
        :sort_type('由近到远')
        :count(1)
        :pick()
    if enemies and enemies[1] and enemies[1]:is_alive() then
        target_pt = enemies[1]:get_point()
    else
        local rad = math.rad(pdata.hero:get_facing() or 0)
        target_pt = y3.point.create(origin:get_x() + math.cos(rad) * 520, origin:get_y() + math.sin(rad) * 520, 0)
    end

    HudBridge.notify(pdata.player, string.format('投出 %s（剩余 %d）！', Rarity.format(cfg.rarity, cfg.name), pdata.throwables[chosen]))

    local exp_mult = ThrowableSystem.get_explosive_mult(pdata)

    y3.ltimer.wait(cfg.fuse_time, function()
        if State.ended then
            return
        end
        HudBridge.play_sfx_3d(cfg.sfx, target_pt, true)
        HudBridge.spawn_vfx(cfg.vfx, target_pt, { scale = 1.4, time = cfg.duration or 1.0 })
        NoiseSystem.emit(target_pt, cfg.noise_radius, true)
        if cfg.kind == 'damage' or cfg.kind == 'fire' then
            HeatSystem.add_heat(target_pt, cfg.noise_radius, true, false)
        end

        if cfg.kind == 'damage' then
            local now = y3.game.current_game_run_time()
            local victims = y3.selector.create():in_range(target_pt, cfg.radius):is_enemy(pdata.player):pick()
            for _, enemy in ipairs(victims) do
                if enemy:is_alive() then
                    local zdata = State.zombies[enemy:get_id()]
                    local armor = (zdata and (zdata.armor or (zdata.cfg and zdata.cfg.armor))) or 0
                    if zdata then zdata.last_hit_explosive = now end
                    local dmg = Zombies.apply_armor(cfg.damage * exp_mult, armor, cfg.armor_pen or 0.5)
                    pdata.hero:damage({ target = enemy, type = '真实', damage = dmg, text_type = '物理伤害', no_miss = true })
                end
            end

        elseif cfg.kind == 'stun' then
            local now = y3.game.current_game_run_time()
            local victims = y3.selector.create():in_range(target_pt, cfg.radius):is_enemy(pdata.player):pick()
            for _, enemy in ipairs(victims) do
                if enemy:is_alive() then
                    enemy:stop()
                    local zdata = State.zombies[enemy:get_id()]
                    if zdata then
                        zdata.stunned_until = now + cfg.stun_duration
                        zdata.last_skill_time = now -- 打断尖叫者与猎手技能冷却
                    end
                end
            end
            -- 震撼弹立即解救范围内被猎手扑倒压制的队友！
            for _, ally in y3.util.sortPairs(State.players) do
                if ally.alive and ally.hero and ally.pinned_until and ally.pinned_until > now then
                    if ally.hero:get_point():get_distance_with(target_pt) <= cfg.radius then
                        ally.pinned_until = 0
                        HudBridge.broadcast(string.format('|cFF4ADE80%s 的震撼弹震开了猎手，救出 %s！|r',
                            HudBridge.display_name(pdata), HudBridge.display_name(ally)))
                    end
                end
            end

        elseif cfg.kind == 'smoke' then
            local now = y3.game.current_game_run_time()
            State.active_smokes = State.active_smokes or {}
            State.active_smokes[#State.active_smokes + 1] = {
                point     = target_pt,
                radius    = cfg.radius,
                expire_at = now + cfg.duration,
            }
            HudBridge.broadcast(string.format('烟雾弹展开（%.0f 秒掩护）！趁机救人或突围登机！', cfg.duration))

        elseif cfg.kind == 'fire' then
            local ticks = math.floor(cfg.duration / 0.5)
            local tick_dmg = cfg.dps * 0.5 * exp_mult
            y3.ltimer.loop_count(0.5, ticks, function()
                if State.ended or not pdata.hero then
                    return
                end
                local now = y3.game.current_game_run_time()
                local victims = y3.selector.create():in_range(target_pt, cfg.radius):is_enemy(pdata.player):pick()
                for _, enemy in ipairs(victims) do
                    if enemy:is_alive() then
                        local zdata = State.zombies[enemy:get_id()]
                        local armor = (zdata and (zdata.armor or (zdata.cfg and zdata.cfg.armor))) or 0
                        if zdata then zdata.last_hit_explosive = now end
                        local dmg = Zombies.apply_armor(tick_dmg, armor, cfg.armor_pen or 0.65)
                        pdata.hero:damage({ target = enemy, type = '真实', damage = dmg, text_type = '物理伤害', no_miss = true })
                    end
                end
            end)
        end
    end)

    return true
end

return ThrowableSystem
