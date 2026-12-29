--[[
    撤离点防守：点位机关、尸潮投放、加守投票与撤离倍率
    ================================================================
    机关由 configs/map_zones.lua 的 device 声明，按 kind 查处理表执行。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local BaseCfg = require(ROOT .. 'configs.expedition')
local Balance   = require(ROOT .. 'configs.game_balance')
local Weapons   = require(ROOT .. 'configs.weapons')
local Zombies   = require(ROOT .. 'configs.zombies')
local Ammo      = require(ROOT .. 'configs.loot_and_contracts').AMMO
local State     = require(ROOT .. 'scripts.core.state')
local Combat    = require(ROOT .. 'scripts.core.combat')
local WorldSim  = require(ROOT .. 'scripts.core.world_sim')
local ZombieAI  = require(ROOT .. 'scripts.core.zombie_ai')
local Inventory = require(ROOT .. 'scripts.core.inventory_system')
local Hud       = require(ROOT .. 'scripts.ui.hud_bridge')

local Defense = {}

local function resupply(squad, packs)
    for _, p in ipairs(squad) do
        local id = Weapons.get(p.weapons[p.active_slot].weapon_id).ammo_type
        Inventory.add_ammo(p, id, Ammo[id].pack_amount * packs)
    end
end

function Defense.prepare(ext)
    ext.extra, ext.votes, ext.device, ext.used = 0, nil, nil, false
    ext.emergency = {}
    ext.horde_units, ext.horde_pending, ext.horde_cleared, ext.all_waves_sent = {}, 0, false, false
    Hud.broadcast('圈内按 E 启动一次机关 · ' .. ext.point_cfg.device.hint)
    local squad = State.get_active_players()
    local packs, strikes = 0, 0
    for _, p in ipairs(squad) do
        local radio = not p.rogue and BaseCfg.building(p.profile, 'radio')
        if radio then
            packs, strikes = math.max(packs, radio.packs), math.max(strikes, radio.strikes or 0)
        end
        if ext.point_cfg.id ~= 4 and Inventory.has_cargo(p, 'sample') then
            Hud.notify(p.player, '警告！本点无法兑现核心实验样本。')
        end
    end
    if packs > 0 then
        resupply(squad, packs)
        State.air_strikes = State.air_strikes + strikes
        Hud.broadcast('无线电站已为小队补充当前武器弹药' .. (strikes > 0 and '，并申请到一次空中支援。' or '。'))
    end
end

local function inside(ext, p)
    return State.ready(p) and p.hero:get_point():get_distance_with(ext.center_point) <= ext.point_cfg.boarding_radius
end

-- ============================================================================
-- 机关：start 返回错误文案表示启动失败；tick 每秒一次，返回 false 表示结束
-- ============================================================================

---@type table<string, table>
local DEVICES = {}

---闸门：普通敌人按比例挡在外面，首领照常破门
---@return table<string, integer>
function Defense.gate_filter(cfg, counts)
    local passed = {}
    for ztype, n in y3.util.sortPairs(counts) do
        passed[ztype] = Zombies.LIST[ztype].is_boss and n or n - math.floor(n * cfg.block_ratio)
    end
    return passed
end

DEVICES.gate = {
    start = function(ext)
        if ext.extra > 0 or ext.spawned_waves[#ext.point_cfg.waves] then
            return '本轮已没有可阻挡的波次。'
        end
    end,
    filter_wave = function(ext, cfg, counts)
        ext.device = nil
        Hud.play_sfx_3d(cfg.sfx, ext.center_point, true)
        Hud.broadcast('闸门已挡住本波一部分普通敌人，机关损毁！')
        return Defense.gate_filter(cfg, counts)
    end,
}

DEVICES.aura = {
    tick = function(ext, cfg)
        for _, p in ipairs(State.get_active_players()) do
            if inside(ext, p) then
                p.hero:add_hp(cfg.heal)
            end
        end
    end,
}

DEVICES.strike = {
    start = function(ext, cfg, p)
        local rad = math.rad(cfg.angle)
        local x, y = ext.center_point:get_x(), ext.center_point:get_y()
        for _, offset in ipairs(cfg.offsets) do
            WorldSim.burst(cfg.burst, y3.point.create(x + math.cos(rad) * offset, y + math.sin(rad) * offset, 0),
                { source = Combat.source_of(p) })
        end
    end,
}

DEVICES.mounted_gun = {
    start = function(_, cfg, p)
        if (p.ammo[cfg.ammo] or 0) < cfg.ammo_cost then
            return string.format('至少需要 %d 发 %s。', cfg.ammo_cost, Ammo[cfg.ammo].name)
        end
    end,
    tick = function(ext, cfg, p)
        if not inside(ext, p) or (p.ammo[cfg.ammo] or 0) < cfg.ammo_cost then
            Hud.broadcast('机枪操作中断。')
            return false
        end
        local targets = Combat.visible_zombies(ext.center_point, cfg.range, p.player, cfg.targets)
        for _, zdata in ipairs(targets) do
            Combat.hit_zombie(zdata, cfg.damage, { source = Combat.source_of(p), pen = cfg.pen, channel = 'bullet' })
        end
        if #targets > 0 then
            p.ammo[cfg.ammo] = p.ammo[cfg.ammo] - cfg.ammo_cost
            Hud.play_sfx_3d(cfg.sfx, ext.center_point, false, cfg.sfx)
            Hud.spawn_vfx('muzzle_lmg', p.hero, { time = 0.25, socket = 'muzzle' })
        end
    end,
}

function Defense.activate(p)
    local ext = State.extraction
    if not ext.active or ext.stage ~= 'hold' or ext.used or not inside(ext, p) then
        Hud.notify(p.player, '机关仅在守点阶段于圈内启动，每次呼救限一次。')
        return
    end
    local cfg = ext.point_cfg.device
    local handler = DEVICES[cfg.kind]
    local problem = handler.start and handler.start(ext, cfg, p)
    if problem then
        Hud.notify(p.player, problem)
        return
    end
    ext.used = true
    if handler.tick or handler.filter_wave then
        ext.device = { cfg = cfg, handler = handler, owner = p, left = cfg.duration }
    end
    Hud.play_sfx_3d(cfg.sfx, ext.center_point, true)
    Hud.spawn_vfx(cfg.vfx, ext.center_point, { scale = 1.8, time = cfg.duration or 1.5 })
    Hud.broadcast(cfg.hint)
end

function Defense.wave(ext, counts)
    local d = ext.device
    if d and d.handler.filter_wave then
        counts = d.handler.filter_wave(ext, d.cfg, counts)
        if not next(counts) then
            return
        end
    end
    local planned = ZombieAI.spawn_horde_staggered(ext.center_point, ext.point_cfg.spawn_angles, counts, 1650, function(unit)
        ext.horde_pending = math.max(0, (ext.horde_pending or 1) - 1)
        if unit and ext.horde_units then
            ext.horde_units[unit:get_id()] = unit
        end
    end)
    ext.horde_pending = (ext.horde_pending or 0) + planned
end

local function device_tick(ext)
    local d = ext.device
    if not d or not d.handler.tick then
        return
    end
    d.left = d.left - 1
    if d.handler.tick(ext, d.cfg, d.owner) == false or d.left <= 0 then
        ext.device = nil
    end
end

-- ============================================================================
-- 加守投票与倍率
-- ============================================================================

function Defense.vote(p, yes)
    local ext = State.extraction
    if not ext.votes or not State.ready(p) then
        return
    end
    ext.votes[p.player_id] = yes
    Hud.broadcast(Hud.display_name(p) .. (yes and ' 选择加守' or ' 选择撤离'))
end

---撤离总倍率：点位倍率 × 加守轮次 + 词缀加成
---@param ext table
---@param rounds integer? 不传则按当前加守轮次
---@return number
function Defense.mult(ext, rounds)
    if ext.point_cfg.rogue then return 1 end
    return ext.point_cfg.reward_mult * (1 + 0.5 * (rounds or ext.extra or 0)) + State.mutator_sum('extract_mult_add')
end

local function time_for_overtime(ext, left)
    return State.deadline() - State.elapsed_sec > left + Balance.overtime_seconds + ext.point_cfg.boarding_window
end

-- 倒计时末尾投票，缺票或否决不延误原定救援。
function Defense.hold_tick(ext)
    device_tick(ext)
    if ext.point_cfg.rogue then return end
    local left = ext.stage_left_sec
    if ext.extra > 0 and left == 15 then
        Hud.broadcast('救援即将到达，请向撤离圈靠拢。')
    end
    if ext.votes and left > 0 and left <= 5 then
        Hud.play_sfx_2d('vote_tick', nil)
    end
    if ext.extra > 0 then
        if left == Balance.overtime_seconds - 10 then
            Defense.wave(ext, { walker = 12, runner = 6, tyrant = ext.extra })
        elseif left == 52 or left == 24 then
            Defense.wave(ext, { walker = 14, runner = 6 * ext.extra, riot = 2, boomer = 1 })
        end
    end
    if left == Balance.vote_seconds and State.game_mode_id == 'standard' and ext.extra < Balance.overtime_limit
        and time_for_overtime(ext, left) then
        ext.votes = {}
        if ext.extra == 1 then
            Hud.broadcast('最后一轮将遭遇双暴君，无额外防爆墙。')
        end
        Hud.broadcast(string.format('【撤离表决】%d秒内全员按 Y 加守%d秒迎战暴君，收益升至 ×%.2f。N 或不投即按时撤离。',
            left, Balance.overtime_seconds, Defense.mult(ext, ext.extra + 1)))
    end
    if left > 0 or not ext.votes then
        return
    end
    local votes = ext.votes
    ext.votes = nil
    if not time_for_overtime(ext, 0) then
        return
    end
    local squad = State.get_active_players()
    if #squad == 0 then
        return
    end
    for _, p in ipairs(squad) do
        if p.downed or not votes[p.player_id] then
            return
        end
    end
    ext.extra = ext.extra + 1
    ext.stage_left_sec = Balance.overtime_seconds
    Hud.broadcast(string.format('全票加守第%d轮！撤离收益 ×%.2f', ext.extra, Defense.mult(ext)))
    resupply(squad, 2)
    for _, p in ipairs(squad) do
        ext.emergency[p.player_id] = ext.extra == 1
    end
    Hud.broadcast(ext.extra == 1 and '救援机投下两包弹药和临时防爆墙，按 G 优先部署。10秒后暴君抵达！'
        or '最后两包弹药已送达，本轮没有新墙。10秒后双暴君抵达！')
end

return Defense
