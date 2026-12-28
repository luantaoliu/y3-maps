--[[
    每日任务与成就：记账、抽取、领奖
    ================================================================
    - 局内只往 pdata.tally 记账，结算时并进档案的 counters。
    - 每日任务的进度 = 当前累计 − 当天第一次进营地时的累计，所以不需要另外记账。
    - 本模块只改内存里的档案，存盘由调用方负责。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Config = require(ROOT .. 'configs.missions')
local State  = require(ROOT .. 'scripts.core.state')
local Prng   = require(ROOT .. 'shared.scripts.world.prng')

local Missions = {}

---@param pdata table?
function Missions.add(pdata, counter, n)
    if pdata then
        pdata.tally = pdata.tally or {}
        pdata.tally[counter] = (pdata.tally[counter] or 0) + (n or 1)
    end
end

---换日时重新抽取
---@param profile table
---@param day integer
function Missions.roll_day(profile, day)
    profile.counters = profile.counters or {}
    profile.achv = profile.achv or {}
    if profile.daily and profile.daily.day == day then
        return
    end
    local base = {}
    for counter in y3.util.sortPairs(Config.counters) do
        base[counter] = profile.counters[counter] or 0
    end
    profile.daily = { day = day, base = base, claimed = {} }
end

---当天的几条任务
---@return table[] { cfg, have, done, claimed }
function Missions.daily(profile)
    local daily, pool = profile.daily, {}
    for i, cfg in ipairs(Config.daily) do
        pool[i] = cfg
    end
    local order = Prng.new(Prng.hash(daily.day, 'daily')):shuffle(pool)
    local list = {}
    for i = 1, Config.daily_count do
        local cfg = order[i]
        local have = math.max(0, (profile.counters[cfg.counter] or 0) - (daily.base[cfg.counter] or 0))
        list[i] = { cfg = cfg, have = math.min(have, cfg.need), done = have >= cfg.need, claimed = daily.claimed[cfg.id] == true }
    end
    return list
end

---@return table[] { cfg, tier, have, need, done, finished }，tier 是正在进行的那一档
function Missions.achievements(profile)
    local list = {}
    for i, cfg in ipairs(Config.achievements) do
        local got = profile.achv[cfg.id] or 0
        local tier = cfg.tiers[got + 1]
        local have = profile.counters[cfg.counter] or 0
        list[i] = { cfg = cfg, got = got, tier = tier, have = have, done = tier ~= nil and have >= tier.need, finished = tier == nil }
    end
    return list
end

---可以领奖的条数，界面用来亮红点
---@return integer
function Missions.claimable(profile)
    local n = 0
    for _, m in ipairs(Missions.daily(profile)) do
        n = n + (m.done and not m.claimed and 1 or 0)
    end
    for _, a in ipairs(Missions.achievements(profile)) do
        n = n + (a.done and 1 or 0)
    end
    return n
end

---领取一条，返回发了什么；没得领返回 nil
---@return table? reward { cash, exp, mat? }
function Missions.claim(profile, id)
    local reward
    for _, m in ipairs(Missions.daily(profile)) do
        if m.cfg.id == id and m.done and not m.claimed then
            profile.daily.claimed[id] = true
            reward = m.cfg
        end
    end
    for _, a in ipairs(Missions.achievements(profile)) do
        if a.cfg.id == id and a.done then
            profile.achv[id] = a.got + 1
            reward = a.tier
        end
    end
    if reward then
        profile.cash = profile.cash + reward.cash
        profile.map_exp = (profile.map_exp or 0) + reward.exp
        if reward.mat then
            profile.materials[reward.mat[1]] = (profile.materials[reward.mat[1]] or 0) + reward.mat[2]
        end
    end
    return reward
end

---一局结束时入账
---@param pdata table
---@param outcome table { extracted, cash, cargo }
function Missions.settle(pdata, outcome)
    local flow = State.flow_stats
    Missions.add(pdata, 'kills', pdata.kills)
    Missions.add(pdata, 'raids', 1)
    Missions.add(pdata, 'safehouses', flow.safehouses)
    Missions.add(pdata, 'gates', flow.gates)
    Missions.add(pdata, 'rushes', flow.held)
    if outcome.extracted then
        Missions.add(pdata, 'extracts', 1)
        Missions.add(pdata, 'cargo', outcome.cargo)
        Missions.add(pdata, 'cash', math.max(0, outcome.cash))
    end
    local counters = pdata.profile.counters
    for counter, n in y3.util.sortPairs(pdata.tally) do
        counters[counter] = (counters[counter] or 0) + n
    end
end

return Missions
