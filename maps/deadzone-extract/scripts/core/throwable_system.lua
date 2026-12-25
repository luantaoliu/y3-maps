--[[
    投掷物
    ================================================================
    [B] 切换，[V] 投出。kind 决定效果类别：
      burst  落地执行 configs/world_laws.lua 的同名爆发（破片、燃烧、液氮、C4）
      stun   震撼：眩晕、打断特感、救出被压制的队友
      smoke  烟幕：遮挡感染者视线
    爆发类的伤害、介质、声响和表现全部由世界法则给出。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Rarity             = require(ROOT .. 'configs.rarity')
local ArmorAndThrowables = require(ROOT .. 'configs.armor_and_throwables')
local State              = require(ROOT .. 'scripts.core.state')
local City               = require(ROOT .. 'scripts.core.city')
local Combat             = require(ROOT .. 'scripts.core.combat')
local WorldSim           = require(ROOT .. 'scripts.core.world_sim')
local HudBridge          = require(ROOT .. 'scripts.ui.hud_bridge')
local NoiseSystem        = require(ROOT .. 'scripts.core.noise_system')

local ThrowableSystem = {}

local ORDER = ArmorAndThrowables.THROW_ORDER
local DEFAULT_THROW_DIST = 520

---角色与强化卡的爆破倍率
---@param pdata table?
---@return number
function ThrowableSystem.get_explosive_mult(pdata)
    if not pdata then
        return 1.0
    end
    return ((pdata.class_cfg and pdata.class_cfg.explosive_mult) or 1.0)
        * ((pdata.perk_mods and pdata.perk_mods.explosive_mult) or 1.0)
end

---@param pdata table
---@param throw_id string
---@param count integer?
---@return boolean
function ThrowableSystem.add(pdata, throw_id, count)
    if not ArmorAndThrowables.get_throwable(throw_id) then
        return false
    end
    pdata.throwables[throw_id] = (pdata.throwables[throw_id] or 0) + (count or 1)
    if (pdata.throwables[pdata.selected_throwable] or 0) <= 0 then
        pdata.selected_throwable = throw_id
    end
    return true
end

---按 B 键在已持有的投掷物间循环切换
---@param pdata table
---@return string?
function ThrowableSystem.cycle(pdata)
    local start = 1
    for i, id in ipairs(ORDER) do
        if id == pdata.selected_throwable then
            start = i
        end
    end
    for step = 1, #ORDER do
        local id = ORDER[(start + step - 1) % #ORDER + 1]
        if (pdata.throwables[id] or 0) > 0 then
            pdata.selected_throwable = id
            local cfg = ArmorAndThrowables.get_throwable(id)
            HudBridge.notify(pdata.player, string.format('切换投掷物 → %s（剩余 %d 枚，按 V 投掷）',
                Rarity.format(cfg.rarity, cfg.name), pdata.throwables[id]))
            return id
        end
    end
    HudBridge.notify(pdata.player, '当前没有任何可用投掷物。')
    return nil
end

---@param point Point
---@return boolean
function ThrowableSystem.is_in_smoke(point)
    local now = y3.game.current_game_run_time()
    for i = #State.active_smokes, 1, -1 do
        local s = State.active_smokes[i]
        if now >= s.expire_at then
            table.remove(State.active_smokes, i)
        elseif point:get_distance_with(s.point) <= s.radius then
            return true
        end
    end
    return false
end

---@param point Point
---@param radius number
---@param duration number
function ThrowableSystem.add_smoke(point, radius, duration)
    State.active_smokes[#State.active_smokes + 1] = {
        point = point, radius = radius, expire_at = y3.game.current_game_run_time() + duration,
    }
end

---落点：C4 贴墙，其余优先砸向最近的敌人，没有敌人就往前扔
local function pick_landing(pdata, cfg)
    local origin = pdata.hero:get_point()
    if cfg.aim == 'wall' then
        local x, y = City.nearest_breachable(origin:get_x(), origin:get_y(), cfg.cast_range)
        if x then
            return y3.point.create(x, y, 0)
        end
        return origin
    end
    local target = Combat.visible_zombies(origin, cfg.cast_range, pdata.player, 1)[1]
    if target then
        return target.unit:get_point()
    end
    local rad = math.rad(pdata.hero:get_facing() or 0)
    return City.open_point(origin:get_x() + math.cos(rad) * DEFAULT_THROW_DIST,
        origin:get_y() + math.sin(rad) * DEFAULT_THROW_DIST)
end

---@type table<string, fun(pdata: table, cfg: table, point: Point)>
local EFFECTS = {}

function EFFECTS.burst(pdata, cfg, point)
    WorldSim.burst(cfg.burst, point, {
        source = Combat.source_of(pdata), scale = ThrowableSystem.get_explosive_mult(pdata),
    })
end

function EFFECTS.stun(pdata, cfg, point)
    State.world:each_entity(point:get_x(), point:get_y(), cfg.radius, function(e)
        if e.zdata then
            Combat.stun_zombie(e.zdata, cfg.stun_duration)
        elseif e.pdata and e.pdata.alive and Combat.release_pin(e.pdata) then
            HudBridge.broadcast(string.format('|cFF4ADE80%s 的震撼弹震开了猎手，救出 %s！|r',
                HudBridge.display_name(pdata), HudBridge.display_name(e.pdata)))
        end
    end)
end

function EFFECTS.smoke(_, cfg, point)
    ThrowableSystem.add_smoke(point, cfg.radius, cfg.duration)
    HudBridge.broadcast(string.format('烟雾弹展开（%.0f 秒掩护）！趁机救人或突围登机！', cfg.duration))
end

---@param pdata table
---@param throw_id string? 不传则投当前选中的，选中的用完则取第一种还有的
---@return boolean
function ThrowableSystem.throw(pdata, throw_id)
    if not State.ready(pdata) then
        return false
    end
    local chosen = throw_id or pdata.selected_throwable
    if not throw_id and (pdata.throwables[chosen] or 0) <= 0 then
        for _, id in ipairs(ORDER) do
            if (pdata.throwables[id] or 0) > 0 then
                chosen = id
                pdata.selected_throwable = id
                break
            end
        end
    end
    if (pdata.throwables[chosen] or 0) <= 0 then
        HudBridge.notify(pdata.player, '当前没有可用的战术投掷物。')
        return false
    end

    local cfg = ArmorAndThrowables.get_throwable(chosen)
    local point = pick_landing(pdata, cfg)
    pdata.throwables[chosen] = pdata.throwables[chosen] - 1
    HudBridge.notify(pdata.player, string.format('投出 %s（剩余 %d）！', Rarity.format(cfg.rarity, cfg.name), pdata.throwables[chosen]))
    HudBridge.play_sfx_3d(cfg.plant_sfx, point, true)

    y3.ltimer.wait(cfg.fuse_time, function()
        if State.ended then
            return
        end
        HudBridge.play_sfx_3d(cfg.sfx, point, true)
        HudBridge.spawn_vfx(cfg.vfx, point, { scale = 1.4, time = cfg.duration or 1.0 })
        NoiseSystem.emit(point, cfg.noise_radius, true)
        EFFECTS[cfg.kind](pdata, cfg, point)
    end)
    return true
end

return ThrowableSystem
