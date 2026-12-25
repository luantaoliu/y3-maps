--[[
    读条动作：搜箱、布防、用药、修甲、开阀门共用一份实现
    ================================================================
    倒地、被压制、走开、换做别的事都会中断。物品在读条完成时才扣除，
    中断不会白白损失。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local State = require(ROOT .. 'scripts.core.state')

local Channel = {}

---@param pdata table
---@param action string
---@param seconds number
---@param on_end fun(completed: boolean)
---@param still_valid (fun(): boolean)?
function Channel.start(pdata, action, seconds, on_end, still_valid)
    local finish = y3.game.current_game_run_time() + seconds
    local token = {}
    pdata.channel = token
    pdata.busy_action = action
    pdata.busy_until = finish
    y3.ltimer.loop(0.1, function(timer)
        local now = y3.game.current_game_run_time()
        local valid = pdata.channel == token and State.ready(pdata) and now >= pdata.pinned_until
            and (not still_valid or still_valid())
        if valid and now < finish then
            return
        end
        timer:remove()
        if pdata.channel == token then
            Channel.cancel(pdata)
        end
        on_end(valid)
    end)
end

---清掉当前读条；计时器在下一次检查时按「中断」收尾
---@param pdata table
function Channel.cancel(pdata)
    pdata.channel = nil
    pdata.busy_action = nil
    pdata.busy_until = 0
end

---@param pdata table
---@return boolean
function Channel.is_busy(pdata)
    return pdata.channel ~= nil or y3.game.current_game_run_time() < pdata.busy_until
end

return Channel
