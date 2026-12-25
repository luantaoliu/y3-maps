local ROOT = (...):match('^(.*)scripts%.') or ''
local State     = require(ROOT .. 'scripts.core.state')
local Hud       = require(ROOT .. 'scripts.ui.hud_bridge')
local Balance   = require(ROOT .. 'configs.game_balance')
local Zombies   = require(ROOT .. 'scripts.core.zombie_ai')
local Inventory = require(ROOT .. 'scripts.core.inventory_system')
local Weapons   = require(ROOT .. 'configs.weapons')
local Heat      = require(ROOT .. 'scripts.core.heat_system')
local Ammo      = require(ROOT .. 'configs.loot_and_contracts').AMMO

local Defense = {}
local hints = {
    '闸门拦下下一波普通敌人，暴君可破门',
    '急救站为圈内队员治疗15秒',
    '引爆油罐，重创桥面两侧直线上的敌人',
    '操作重机枪，留在圈内，每秒消耗3发5.56弹，最多20秒',
}

function Defense.prepare(ext)
    ext.extra, ext.votes, ext.device, ext.used = 0, nil, nil, false
    ext.emergency = {}
    Hud.broadcast('圈内按 E 启动一次机关 · ' .. hints[ext.point_cfg.id])
    local squad = State.get_active_players()
    local supply = false
    for _, p in ipairs(squad) do
        if p.profile and p.profile.base and p.profile.base.radio then supply = true end
        if ext.point_cfg.id ~= 4 and Inventory.has_cargo(p, 'sample') then
            Hud.notify(p.player, '警告！本点无法兑现核心实验样本。')
        end
    end
    if supply then
        for _, p in ipairs(squad) do
            local id = Weapons.get(p.weapons[p.active_slot].weapon_id).ammo_type
            Inventory.add_ammo(p, id, Ammo[id].pack_amount)
        end
        Hud.broadcast('无线电站已为小队补充当前武器弹药。')
    end
end

local function inside(ext, p)
    return State.ready(p) and p.hero:get_point():get_distance_with(ext.center_point) <= ext.point_cfg.boarding_radius
end

local function strike(ext, p, bridge)
    local center = ext.center_point
    local now = y3.game.current_game_run_time()
    local targets = y3.selector.create():in_range(center, bridge and 1800 or 1400)
        :is_enemy(p.player):sort_type('由近到远'):pick()
    local hits = 0
    for _, u in ipairs(targets) do
        if u:is_alive() and State.zombies[u:get_id()] and (not bridge or math.abs(u:get_point():get_y() - center:get_y()) <= 350) then
            if bridge then
                State.zombies[u:get_id()].last_hit_explosive = now
            end
            p.hero:damage({
                target    = u,
                type      = '真实',
                damage    = bridge and 1800 or 240,
                text_type = bridge and '真实伤害' or '物理伤害',
                no_miss   = true,
            })
            hits = hits + 1
            if not bridge and hits >= 5 then break end
        end
    end
    return hits
end

function Defense.activate(p)
    local ext = State.extraction
    if not ext.active or ext.stage ~= 'hold' or not inside(ext, p) or ext.used then
        Hud.notify(p.player, '机关仅在守点阶段于圈内启动，每次呼救限一次。')
        return
    end
    local id = ext.point_cfg.id
    if id == 4 and p.ammo.rifle_556 < 3 then Hud.notify(p.player, '至少需要3发5.56弹。') return end
    if id == 1 and (ext.extra > 0 or ext.spawned_waves[#ext.point_cfg.waves]) then
        Hud.notify(p.player, '本轮已没有可阻挡的波次。')
        return
    end
    if id == 3 then
        local n = strike(ext, p, true)
        Hud.play_sfx_3d('tank_explosion', ext.center_point, true)
        Hud.spawn_vfx('explosion_frag', ext.center_point, { scale = 2.2, time = 1.5 })
        Heat.add_heat(ext.center_point, 2400, true, false)
        Hud.broadcast('油罐连环爆炸，命中 ' .. n .. ' 个目标！')
    else
        ext.device = { id = id, owner = p, left = id == 2 and 15 or 20 }
        if id == 1 then
            Hud.play_sfx_3d('gate_slam', ext.center_point, true)
        elseif id == 2 then
            Hud.play_sfx_3d('med_station', ext.center_point, true)
            Hud.spawn_vfx('vfx_heal_aura', ext.center_point, { scale = 1.8, time = 15.0 })
        end
        Hud.broadcast(hints[id])
    end
    ext.used = true
end

function Defense.wave(ext, counts)
    if ext.device and ext.device.id == 1 then
        ext.device = nil
        Hud.play_sfx_3d('gate_slam', ext.center_point, true)
        Hud.broadcast('闸门已拦下本波普通敌人，机关损毁！')
        if not counts.tyrant then return end
        counts = { tyrant = counts.tyrant }
    end
    Zombies.spawn_horde_staggered(ext.center_point, ext.point_cfg.spawn_angles, counts, 1650)
end

local function device_tick(ext)
    local d = ext.device
    if not d or d.id == 1 then return end
    if d.id == 2 then
        for _, p in ipairs(State.get_active_players()) do
            if inside(ext, p) then
                p.hero:set_hp(math.min(p.hero:get_attr('最大生命'), p.hero:get_hp() + 8))
            end
        end
    else
        local p = d.owner
        if not inside(ext, p) or p.ammo.rifle_556 < 3 then
            ext.device = nil
            Hud.broadcast('机枪操作中断。')
            return
        end
        if strike(ext, p, false) > 0 then
            p.ammo.rifle_556 = p.ammo.rifle_556 - 3
            Hud.play_sfx_3d('mounted_mg', ext.center_point, false, 'mounted_mg')
            Hud.spawn_vfx('muzzle_lmg', p.hero, { time = 0.25 })
        end
    end
    d.left = d.left - 1
    if d.left <= 0 then ext.device = nil end
end

function Defense.vote(p, yes)
    local ext = State.extraction
    if not ext.votes or not State.ready(p) then return end
    ext.votes[p.player_id] = yes
    Hud.broadcast(Hud.display_name(p) .. (yes and ' 选择加守' or ' 选择撤离'))
end

---计算撤离总倍率（基础点位倍率 × 加守轮次 + 暴雨断电/生化自爆词缀加成！）
function Defense.mult(ext)
    local base = ext.point_cfg.reward_mult * (1 + 0.5 * (ext.extra or 0))
    local bonus = 0
    if State.active_mutators then
        if State.active_mutators.storm_blackout then bonus = bonus + 0.20 end
        if State.active_mutators.toxic_boomers then bonus = bonus + 0.25 end
    end
    return base + bonus
end

-- 倒计时末尾投票，缺票或否决不延误原定救援。
function Defense.hold_tick(ext)
    device_tick(ext)
    if ext.extra > 0 and ext.stage_left_sec == 15 then
        Hud.broadcast('救援即将到达，请向撤离圈靠拢。')
    end
    local left = ext.stage_left_sec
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
        and State.deadline() - State.elapsed_sec > left + Balance.overtime_seconds + ext.point_cfg.boarding_window then
        ext.votes = {}
        if ext.extra == 1 then Hud.broadcast('最后一轮将遭遇双暴君，无额外防爆墙。') end
        local next_mult = ext.point_cfg.reward_mult * (1 + 0.5 * (ext.extra + 1))
        if State.active_mutators then
            if State.active_mutators.storm_blackout then next_mult = next_mult + 0.20 end
            if State.active_mutators.toxic_boomers then next_mult = next_mult + 0.25 end
        end
        Hud.broadcast(string.format('【撤离表决】%d秒内全员按 Y 加守%d秒迎战暴君，收益升至 ×%.2f。N 或不投即按时撤离。',
            left, Balance.overtime_seconds, next_mult))
    end
    if left > 0 or not ext.votes then return end
    local votes = ext.votes
    ext.votes = nil
    if State.deadline() - State.elapsed_sec <= Balance.overtime_seconds + ext.point_cfg.boarding_window then return end
    local squad = State.get_active_players()
    if #squad == 0 then return end
    for _, p in ipairs(squad) do
        if p.downed or not votes[p.player_id] then return end
    end
    ext.extra = ext.extra + 1
    ext.stage_left_sec = Balance.overtime_seconds
    Hud.broadcast(string.format('全票加守第%d轮！撤离收益 ×%.2f', ext.extra, Defense.mult(ext)))
    for _, p in ipairs(squad) do
        local id = Weapons.get(p.weapons[p.active_slot].weapon_id).ammo_type
        Inventory.add_ammo(p, id, Ammo[id].pack_amount * 2)
        ext.emergency[p.player_id] = ext.extra == 1
    end
    Hud.broadcast(ext.extra == 1 and '救援机投下两包弹药和临时防爆墙，按 G 优先部署。10秒后暴君抵达！'
        or '最后两包弹药已送达，本轮没有新墙。10秒后双暴君抵达！')
end

return Defense
