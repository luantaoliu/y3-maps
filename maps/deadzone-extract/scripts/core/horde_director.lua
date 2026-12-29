--[[
    尸潮导演：平静 → 施压 → 尸潮 → 喘息
    ================================================================
    - 看全队的压力（挨打、倒地）决定什么时候推一把、什么时候放一马。
    - 小股和尸潮都从看不见的巷子里冒出来，七成在前进方向，三成在身后。
    - 呼叫撤离之后波次由撤离系统接管；全队躲进安全屋时停手。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Flow        = require(ROOT .. 'configs.survival_flow').director
local SoundCfg    = require(ROOT .. 'configs.soundscape')
local State       = require(ROOT .. 'scripts.core.state')
local City        = require(ROOT .. 'scripts.core.city')
local Safehouse   = require(ROOT .. 'scripts.core.safehouse')
local Soundscape  = require(ROOT .. 'scripts.core.soundscape')
local ZombieAI    = require(ROOT .. 'scripts.core.zombie_ai')
local Weapons     = require(ROOT .. 'configs.weapons')
local InventorySystem = require(ROOT .. 'scripts.core.inventory_system')
local HudBridge   = require(ROOT .. 'scripts.ui.hud_bridge')

local HordeDirector = {}

HordeDirector.PHASE_NAMES = { calm = '平静', build = '骚动', rush = '尸潮', relax = '喘息' }

local d = {}

local function enter(phase)
    d.phase, d.since = phase, State.elapsed_sec
    State.director_phase = phase
end

local function squad_center()
    local squad = State.get_active_players()
    local p = squad[math.random(1, #squad)]
    return p and p.hero:get_point()
end

---追在小队身边的感染者
local function chasers()
    local seen, total = {}, 0
    for _, pdata in ipairs(State.get_active_players()) do
        local p = pdata.hero:get_point()
        State.world:each_entity(p:get_x(), p:get_y(), SoundCfg.chase_radius, function(e)
            if e.zdata and not seen[e.id] and e.zdata.unit:is_alive() then
                seen[e.id] = true
                total = total + 1
            end
        end)
    end
    return total
end

local function update_stress()
    local hurt = false
    for _, pdata in ipairs(State.get_active_players()) do
        local hp, max = pdata.hero:get_hp(), pdata.hero:get_attr('最大生命')
        local lost = (pdata.stress_hp or hp) - hp
        pdata.stress_hp = hp
        if lost > 0 then
            hurt = true
            d.stress = d.stress + lost / max * Flow.stress_hurt
        end
        if pdata.downed and not pdata.stress_down then
            hurt = true
            d.stress = d.stress + Flow.stress_down
        end
        pdata.stress_down = pdata.downed
    end
    if not hurt then
        d.stress = d.stress - Flow.stress_decay
    end
    d.stress = math.max(0, math.min(100, d.stress))
end

local function send(counts)
    local center = squad_center()
    if center then
        ZombieAI.spawn_from_alleys(center, counts, Flow.spawn[1], Flow.spawn[2], Flow.ahead_bias)
    end
end

---按人数和城市缩放一波的数量，每种至少一只
---@param counts table<string, integer>
---@param players integer?
---@return table<string, integer>
function HordeDirector.scaled(counts, players)
    local n = players or #State.get_active_players()
    local mult = Flow.squad_scale[math.max(1, math.min(#Flow.squad_scale, n))] * Flow.city_scale[State.current_map_id]
    local out = {}
    for ztype, count in y3.util.sortPairs(counts) do
        out[ztype] = math.max(1, math.floor(count * mult + 0.5))
    end
    return out
end

---本城怪物表里的一种特感
local function pick_special()
    local pool = {}
    for _, ztype in ipairs(State.current_map_cfg.monster_pool) do
        if ZombieAI.is_plain_special(ztype) then
            pool[#pool + 1] = ztype
        end
    end
    return pool[math.random(1, math.max(1, #pool))]
end

local function try_special()
    if State.elapsed_sec - d.special_at < Flow.special_gap or ZombieAI.count_specials() >= Flow.special_cap + (State.human_count >= 3 and 1 or 0) then
        return
    end
    local ztype = pick_special()
    if ztype then
        d.special_at = State.elapsed_sec
        send({ [ztype] = 1 })
    end
end

local function rush()
    enter('rush')
    State.flow_stats.rushes = State.flow_stats.rushes + 1
    Soundscape.raise('rush', Flow.rush_sec)
    HudBridge.play_sfx_2d('zombie_scream', nil)
    HudBridge.broadcast('|cFFFF6B6B远处传来成片的嘶吼——尸潮来了，找个窄处守住！|r')
    send(HordeDirector.scaled(State.phase == 'night' and Flow.rush_night or Flow.rush))
end

---守住一波：站着的人从尸堆里翻出弹药
local function reward()
    for _, pdata in ipairs(State.get_active_players()) do
        if not pdata.downed then
            local kind = Weapons.get(pdata.weapons[pdata.active_slot].weapon_id).ammo_type
            InventorySystem.add_ammo(pdata, kind, math.floor(InventorySystem.ammo_cap(pdata, kind) * Flow.spoils.ammo))
            State.award_cash(pdata, Flow.spoils.cash)
        end
    end
    if not State.uses_cash() then return HudBridge.broadcast('守住了！已补充弹药。') end
    HudBridge.broadcast(string.format('|cFF4ADE80守住了！翻出一批弹药，每人 +$%d。趁安静赶紧走。|r', Flow.spoils.cash))
end

local function tick()
    if State.extraction.active then
        State.director_phase = 'rush'
        return
    end
    update_stress()
    if Safehouse.all_inside() then
        if d.phase ~= 'relax' then
            enter('relax')
        end
        d.since = State.elapsed_sec
        return
    end
    local lasted = State.elapsed_sec - d.since
    if d.phase == 'calm' then
        if lasted >= Flow.grace_sec then
            enter('build')
            d.length = math.random(Flow.build_min, Flow.build_max)
        end
    elseif d.phase == 'build' then
        if d.stress >= Flow.stress_peak then
            enter('relax')
        elseif lasted >= d.length then
            rush()
        else
            if lasted % Flow.group_every == 0 and lasted > 0 then
                send(HordeDirector.scaled(Flow.group))
            end
            try_special()
        end
    elseif d.phase == 'rush' then
        if lasted >= Flow.rush_sec or (lasted >= 8 and State.pending_hordes == 0 and chasers() < Flow.rush_clear) then
            enter('relax')
            State.flow_stats.held = State.flow_stats.held + 1
            reward()
        end
    elseif lasted >= Flow.relax_sec and d.stress < Flow.stress_peak / 2 then
        enter('build')
        d.length = math.random(Flow.build_min, Flow.build_max)
    end
end

---喘息阶段连游荡的也不补
---@return boolean
function HordeDirector.is_relaxing()
    return d.phase == 'relax'
end

---@return number 0~100
function HordeDirector.stress()
    return d.stress or 0
end

function HordeDirector.start()
    d = { stress = 0, special_at = 0, length = Flow.build_max }
    enter('calm')
    y3.ltimer.loop(Flow.tick_sec, function(timer)
        if State.ended then
            timer:remove()
        else
            tick()
        end
    end)
end

return HordeDirector
