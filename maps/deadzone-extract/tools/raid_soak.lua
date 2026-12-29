--[[
    整局浸泡：机器人在模拟环境里从出发打到结算
    ================================================================
    任何脚本报错、调用了不存在的接口、结束后仍在循环的音效都会让用例失败。
    opts 字段：map, mode, players, seed, assets = 'zero'|'bound'|nil, chaos, tough, exit, extract_after, ui
      tough  机器人不会倒下，用来保证整条流程走完
      chaos  机器人乱按所有按键并使用调试指令，用来撞出边角状态
      ui     带上真实界面跑，chaos 时还会乱点背包、地图和强化卡
]]

local opts = ...
if opts.ridge then
    package.preload['configs.baked_city'] = function()
        return { map = 1, seed = require('configs.ridge').seed, plan = 'ridge' }
    end
elseif opts.bayfront then
    package.preload['configs.baked_city'] = function()
        return { map = 1, seed = require('configs.bayfront').seed, plan = 'bayfront' }
    end
end
math.randomseed(opts.seed)

local Mock = require('tools.y3_mock')
Mock.bind_assets(opts.assets)

local Balance = require('configs.game_balance')
Balance.debug_commands = opts.chaos and true or false
local M = Mock.install({ players = opts.players, physics = true, dynamic_ui = opts.ui })
require('scripts.main')
local State = require('scripts.core.state')
local City = require('scripts.core.city')
M.start()
for _, p in Mock.sorted(State.players) do
    if not opts.rogue or opts.map ~= 1 then
        p.profile.map_extracts = { ['1'] = 9, ['2'] = 9, ['3'] = 9 }
    end
    if not opts.rogue then p.profile.cash = 90000 end
end
M.chat('-map ' .. opts.map)
M.chat('-mode ' .. opts.mode)
if opts.rogue then
    assert(not opts.tough and not opts.chaos)
    M.chat('-rogue')
    M.chat('-seed ' .. opts.seed)
    M.chat('-lock_loot')
end
if opts.chaos then
    for i = 1, opts.players do
        for _, item in ipairs({ 'laser_beacon_drop', 'adrenaline_shot', 'insulated_liner', 'lowlight_sense', 'emergency_turret_drop' }) do
            M.chat('-buy ' .. item, i)
        end
    end
end
for pid = 1, opts.players do M.chat('-ready', pid) end
M.advance(0.01)
assert(State.started and State.current_map_id == opts.map, '没有进入指定城市')

local GUNS = { 'aa12', 'm32_gl', 'flamethrower', 'barrett_m82', 'm134_minigun', 'mp5sd', 'awm' }
local FORTS = { 'fuel_barrel_trap', 'portable_generator', 'turret_flamer', 'turret_emp', 'claymore', 'turret_gatling', 'floodlight', 'ammo_box' }
local GRENADES = { 'molotov', 'cryo_grenade', 'c4_charge', 'smoke_grenade', 'flashbang' }
local CLASSES = { 'medic', 'demoman', 'scout', 'vanguard', 'marksman', 'turret_master', 'engineer', 'assault' }
local KEYS = { 'V', 'B', 'C', 'G', 'J', 'U', 'L', 'K', 'M', 'SPACE', 'Q', 'R', 'T', 'E', 'Y', 'N', 'LSHIFT', 'Z', 'Z' }
if opts.ui then
    for _, key in ipairs({ 'TAB', 'KEY_1', 'TAB', 'KEY_3' }) do KEYS[#KEYS + 1] = key end
end

---把开着的面板上每个看得见的按钮轮流点一下
local function poke(p, turn)
    for _, name in ipairs({ 'raid_bag', 'tac_map', 'raid_ui' }) do
        local view = require('scripts.ui.' .. name).view(p.player_id)
        local keys = {}
        for key, node in Mock.sorted(view and view.nodes or {}) do
            if node.visible ~= false and node.enabled ~= false and key ~= 'back' and key ~= 'quit' then keys[#keys + 1] = key end
        end
        if #keys > 0 then view.nodes[keys[turn * 5 % #keys + 1]].click() end
    end
end

local function chaos(p, sec)
    if sec ~= math.floor(sec) then
        return
    end
    local id = p.player_id
    local turn = sec // 1 + id * 7
    M.key(KEYS[turn % #KEYS + 1], id)
    if opts.ui then poke(p, turn) end
    if turn % 9 == 0 then
        M.chat('-throw ' .. GRENADES[turn // 9 % #GRENADES + 1], id)
    elseif turn % 13 == 0 then
        M.chat('-gun ' .. GUNS[turn // 13 % #GUNS + 1], id)
        M.chat('-strike', id)
    elseif turn % 17 == 0 then
        M.chat('-fort ' .. FORTS[turn // 17 % #FORTS + 1], id)
        M.chat('-attach suppressor_tac', id)
    elseif turn % 61 == 0 then
        M.chat('-class ' .. CLASSES[turn // 61 % #CLASSES + 1], id)
        M.chat('-bag', id)
    end
    if id == 1 and sec == 40 then
        M.chat('-vault') M.chat('-keycard')
    elseif id == 1 and sec == 70 then
        M.chat('-carrier') M.chat('-sos')
    elseif id == 1 and sec == 100 then
        M.chat('-airdrop') M.chat('-night') M.chat('-power') M.chat('-switch') M.chat('-switch')
    end
end

local bot = require('tools.raid_bot').new(M, {
    event_at=opts.event_at, mode = opts.mode, extract_after = opts.extract_after or 200, extraction_id = opts.exit, chaos = opts.chaos and chaos or nil,
})
local stages, backup = {}, 0
local peak, limit = 0, (State.deadline()+10)*2 -- 每步半秒
for step = 1, limit do
    if opts.tough then
        for _, p in ipairs(State.get_active_players()) do
            p.hero.attrs['最大生命'], p.hero.hp = 1e9, 1e9
        end
    end
    M.advance(0.5)
    if State.ended then
        break
    end
    if opts.rogue then
        local p,ext=State.players[1],State.extraction
        local gun=p.weapons[p.active_slot]
        if gun.unlimited then backup=backup+0.5 end
        local stage=ext.active and ext.stage or '探索'
        if stage~=stages.last or step%120==0 then
            stages.last=stage
            stages[#stages+1]=string.format('%ds %s HP%.0f %s %d+%d 击杀%d 事件%d',
                step/2//1,stage,p.hero.hp,gun.unique_id or gun.weapon_id,gun.mag,
                p.ammo[require('configs.weapons').get(gun.weapon_id).ammo_type] or 0,p.kills,p.rogue.run.events)
        end
    end
    bot(step / 2)
    peak = math.max(peak, State.count_alive_zombies())
    if opts.mode == 'endless_hold' then
        M.chat('-extract_now')
    end
    if step % 20 == 0 then
        for _, p in ipairs(State.get_active_players()) do
            assert(not City.is_blocked(p.hero.pt.x, p.hero.pt.y), '玩家卡进了墙里')
        end
    end
end
if not State.ended then
    local ext, p = State.extraction, State.players[1]
    error(string.format('截止时间内没有结束：阶段 %s 剩 %s 秒，加守 %s，在场 %d 只，P1 位置 (%.0f, %.0f)，最后提示：%s',
        ext.stage, tostring(ext.stage_left_sec), tostring(ext.extra), State.count_alive_zombies(),
        p.hero.pt.x, p.hero.pt.y, M.messages[#M.messages][2]))
end
M.advance(10)
assert(next(M.playing) == nil, '结算后仍有循环音效')
if opts.ui then
    for pid = 1, opts.players do
        local view = require('scripts.ui.raid_ui').view(pid)
        assert(view.box.visible and view.tally[1].node.text == tostring(State.players[pid].kills), '结算页没有显示')
    end
end

local extracted, kills = 0, 0
for _, p in Mock.sorted(State.players) do
    assert(p.settled, '有玩家没有结算')
    if opts.rogue then
        assert(p.result.rogue and p.result.cash==0)
        if p.extracted then
            assert(p.result.points>0 and p.result.saved and p.profile.roguelike.points==p.result.points)
        else
            assert(p.result.points==0 and p.result.discoveries==0)
        end
    end
    extracted = extracted + (p.extracted and 1 or 0)
    kills = kills + p.kills
end
if opts.tough then
    assert(extracted == opts.players, '不会倒下的小队没能全员撤离')
end
if opts.assets == 'zero' then
    assert(M.sounds + M.particles + M.projectiles + M.destructibles == 0, '资源编号为 0 仍然创建了表现')
end
if opts.rogue then
    if opts.metrics then
        return {seconds=State.elapsed_sec,kills=kills,peak=peak,extracted=extracted,
            trace=table.concat(stages,' / '),backup=backup,points=State.players[1].result.points,
            events=State.players[1].result.events}
    end
    local r=State.players[1].profile.roguelike
    return table.concat(stages,' / ')..string.format(' 备用枪%.1fs 积分%d ',backup,r and r.points or 0)..
        string.format('%.0f 秒，撤离 %d/%d，击杀 %d，同屏峰值 %d', State.elapsed_sec,extracted,opts.players,kills,peak)
end
return string.format('%.0f 秒，撤离 %d/%d，击杀 %d，同屏峰值 %d', M.clock, extracted, opts.players, kills, peak)
