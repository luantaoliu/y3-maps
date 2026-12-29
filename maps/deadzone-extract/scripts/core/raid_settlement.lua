-- 所有撤离、阵亡、超时、离队入口在此分流，旧局仍使用原来的结算。
local ROOT = (...):match('^(.*)scripts%.') or ''
local State = require(ROOT .. 'scripts.core.state')
local Progress = require(ROOT .. 'scripts.core.rogue_progress')
local Archive = require(ROOT .. 'scripts.meta.archive_system')
local Hud = require(ROOT .. 'scripts.ui.hud_bridge')
local Settlement = {}

function Settlement.settle_player(p, extracted, mult)
    if p.settled then return end
    if not p.rogue then return Archive.settle_player(p, extracted, mult) end
    local id = State.current_map_id
    local r = Progress.finish(p, extracted, id, State.rogue_raid.rules.scoring)
    p.result, p.settled = r, true
    r.seconds = State.elapsed_sec
    if extracted then
        -- 沿用已有前置地图撤离次数解锁下一张地图，保留旧版首通奖励状态。
        local counts = p.profile.map_extracts
        counts[tostring(id)] = (counts[tostring(id)] or 0) + 1
        r.saved = Archive.save_profile(p.player, p.profile)
        Hud.notify(p.player, string.format('撤离成功，完成 %d 个事件，击败 %d 名头目，新增 %d 条图鉴。',
            r.events, r.bosses, r.discoveries))
        Hud.notify(p.player, string.format('本局获得 %d 撤离积分，余额 %d。营地输入 -growth 查看成长。',r.points,r.balance))
        for _, cfg in ipairs(r.unlocks) do
            Hud.notify(p.player, '达成「' .. cfg.name .. '」，下局解锁 ' .. cfg.reward .. '。')
        end
    else
        Hud.notify(p.player, '行动失败，积分为零，本局未新增图鉴或成就。')
    end
end

return Settlement
