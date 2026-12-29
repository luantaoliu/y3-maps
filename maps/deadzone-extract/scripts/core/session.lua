-- 队伍生命周期。主动退出立即离队，网络中断保留 60 秒重连机会。
local ROOT = (...):match('^(.*)scripts%.') or ''
local State = require(ROOT .. 'scripts.core.state')
local Hud = require(ROOT .. 'scripts.ui.hud_bridge')
local Lobby = require(ROOT .. 'scripts.ui.lobby_ui')
local UI = require(ROOT .. 'scripts.ui.raid_ui')
local Archive = require(ROOT .. 'scripts.meta.archive_system')
local Rescue = require(ROOT .. 'scripts.core.squad_rescue')
local Settlement = require(ROOT .. 'scripts.core.raid_settlement')
local Session = {}
local restarting = false

local function online(p) return not p.left and not p.offline end

local function results()
    local ready, total = 0, 0
    for _,p in y3.util.sortPairs(State.players) do
        if online(p) then
            total = total + 1
            if p.return_ready then ready = ready + 1 end
        end
    end
    local ok, err = pcall(UI.results,ready,total)
    if not ok then log.warn('结算界面异常：' .. tostring(err)) end
    if total > 0 and ready == total and not restarting then
        restarting = true
        y3.ltimer.wait(0.5,function()
            local success = pcall(y3.game.restart_game)
            if not success then
                restarting = false
                Hud.broadcast('重开请求失败，可输入 -exit 结束本局。')
            else
                -- 若编辑器未响应切关请求，仍可手动退出或再次确认。
                y3.ltimer.wait(8,function()
                    restarting = false
                    for _,member in y3.util.sortPairs(State.players) do member.return_ready = false end
                    results()
                    Hud.broadcast('尚未切换关卡，请重试或输入 -exit 结束本局。')
                end)
            end
        end)
    end
end

function Session.finish()
    Hud.broadcast('行动已结束。点击返回营地或输入 -camp，全员确认后重开。输入 -exit 退出本局。')
    results()
end

function UI.vote(p)
    if not State.ended or not online(p) or restarting then return end
    p.return_ready = true
    results()
end

function UI.exit(p)
    if not State.ended or not online(p) or restarting then return end
    p.left = true
    y3.game.end_player_game(p.player, p.extracted and 'victory' or 'defeat', true)
    results()
end

local function roster()
    local leader, count = nil, 0
    for id,p in y3.util.sortPairs(State.players) do
        if online(p) then
            leader = leader or id
            count = count + 1
        end
    end
    if not State.leader or not online(State.players[State.leader]) then
        State.leader = leader
        if leader then Hud.broadcast('当前队长 P' .. leader) end
    end
    State.human_count = math.max(1,count)
    State.lobby_ready = {}
    Lobby.refresh_all()
end

local function leave(p)
    if not p or p.left then return end
    p.left = true
    if State.ended then results() return end
    if not State.started then
        Archive.save_profile(p.player,p.profile)
        p.alive = false
        if p.hero and p.hero:is_alive() then p.hero:remove() end
        roster()
    elseif p.alive and not p.extracted then
        p.alive, p.downed = false, false
        Settlement.settle_player(p,false,1)
        if p.hero and p.hero:is_alive() then p.hero:remove() end
        Rescue.check_match_end()
    end
end

function Session.register()
    Rescue.on_finished = Session.finish
    local function who(d) return d.player and State.players[d.player:get_id()] end
    y3.game:event('玩家-离开游戏',function(_,d) leave(who(d)) end)
    y3.game:event('玩家-掉线',function(_,d)
        local p = who(d)
        if not p or p.left or p.offline then return end
        p.offline = true
        p.disconnect_id = (p.disconnect_id or 0) + 1
        local id = p.disconnect_id
        if State.ended then results() return end
        if not State.started then roster() end
        Hud.broadcast('P' .. p.player_id .. ' 掉线，保留席位 60 秒。')
        y3.ltimer.wait(60,function()
            if p.offline and p.disconnect_id == id then leave(p) end
        end)
    end)
    y3.game:event('玩家-重连',function(_,d)
        local p = who(d)
        if not p or p.left or not p.offline then return end
        p.offline = false
        if State.ended then results()
        elseif not State.started then roster() Lobby.show_all()
        else Hud.notify(p.player,'已重新连接，按 M 查看路线。') end
    end)
    y3.game:event('玩家-发送消息',function(_,d)
        if not State.ended then return end
        local p = who(d)
        if p and d.str1 == '-camp' then UI.vote(p) end
        if p and d.str1 == '-exit' then UI.exit(p) end
    end)
end

return Session
