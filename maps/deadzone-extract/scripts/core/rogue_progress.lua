-- 只保存图鉴、成就和计分依据。任何单局物品、装备实例或引擎引用都不入档。
local ROOT = (...):match('^(.*)scripts%.') or ''
local Economy = require(ROOT .. 'scripts.core.economy')
local Config = require(ROOT .. 'configs.rogue_growth')
local Growth = require(ROOT .. 'scripts.meta.rogue_growth')
local Rules = require(ROOT .. 'configs.rogue_progress')
local Gear = require(ROOT .. 'configs.rogue_gear')
local Check = require(ROOT .. 'scripts.core.loot_checks')
local Progress = {}

function Progress.begin(players)
    local unlocked = {}
    for _, p in ipairs(players) do
        p.rogue.run = {events=0, hidden=0, hidden_bosses=0, bosses=0, defeated={}, pending={}}
        if p.profile.roguelike then
            local saved = Growth.view(p)
            for id, enabled in next, saved.achievements do
                if enabled then unlocked[id] = true end
            end
        end
    end
    return unlocked
end

function Progress.mark(p, id)
    if p.rogue and not p.settled then
        p.rogue.run.pending[Check.id(id,'achievement_id')] = true
    end
end

function Progress.complete(players, achievement, hidden)
    for _, p in ipairs(players) do
        if p.rogue and not p.settled then
            p.rogue.run.events = p.rogue.run.events + 1
            if hidden then p.rogue.run.hidden=p.rogue.run.hidden+1 end
            if achievement ~= nil then Progress.mark(p, achievement) end
        end
    end
end

-- 同一底材只计一次；独特武器按 unique_id 收录，已装配件单独计入。
function Progress.collect(p)
    local entries = {}
    local function add(kind, id)
        if Rules.kinds[kind] then
            local unique=Gear.unique(id) or Gear.triggers[id]
            entries[kind .. '/' .. Check.id(id, '图鉴物品 ID')] =
                unique and unique.rarity or Economy.rarity({kind=kind,id=id}) or true
        end
    end
    local function attachments(slots)
        if not slots then return end
        for _, slot in ipairs(Gear.attachment_slots) do
            if slots[slot] then add('attachment',slots[slot]) end
        end
    end
    for _, item in ipairs(p.bag) do
        if not item.loan and (item.owner_pid == nil or item.owner_pid == p.player_id) then
            add(item.kind, item.unique_id or item.id)
            attachments(item.slot and item.slot.attachments or item.attachments)
        end
    end
    for _, gun in y3.util.sortPairs(p.weapons) do
        if not gun.loan then add('weapon', gun.unique_id or gun.weapon_id) end
        attachments(gun.attachments)
    end
    if p.armor then add('armor', p.armor.id) end
    for _, item in ipairs(p.rogue.accessories) do add(item.kind, item.id) end
    for id in next, p.rogue.run.defeated do entries['boss/' .. id] = true end
    return entries
end

-- 详细计分区分暗线、隐藏头目和图鉴品质，兼容旧地图的统一单价。
function Progress.score(stats, weights)
    if weights == nil then return nil end
    assert(type(weights)=='table', 'scoring 必须是积分配置表')
    if type(weights.discoveries)=='table' then
        local function price(n,name)
            assert(type(n)=='number' and n>=0 and n<math.huge,'无效积分配置 '..name)
            return n
        end
        local d=stats.by_rarity
        local sum=stats.clears*price(weights.clears,'clears')
            +(stats.events-stats.hidden)*price(weights.events,'events')
            +stats.hidden*price(weights.hidden,'hidden')
            +stats.hidden_bosses*price(weights.bosses,'bosses')
        for _,rarity in ipairs({'epic','legendary','red'}) do
            sum=sum+d[rarity]*price(weights.discoveries[rarity],rarity)
        end
        local factor=price(weights.difficulty_mult,'difficulty_mult')
        assert(factor>0,'难度倍率必须大于零')
        return math.floor(sum*factor+0.5)
    end
    local total = 0
    for _, key in ipairs({'clears','events','bosses','discoveries'}) do
        local value = weights[key]
        assert(type(value)=='number' and value>=0 and value<math.huge, 'scoring.' .. key .. ' 必须是非负有限数')
        total = total + stats[key] * value
    end
    local factor = weights.difficulty_mult
    assert(type(factor)=='number' and factor>0 and factor<math.huge, 'scoring.difficulty_mult 必须是有限正数')
    return total * factor
end

function Progress.finish(p, success, map_id, weights)
    local run = p.rogue.run
    local result = {rogue=true, cash=0, exp=0, items=0, events=run.events, bosses=run.bosses,
        discoveries=0, unlocks={}, points=0}
    if not success then return result end
    local saved = Growth.profile(p.profile.roguelike)
    local by_rarity={epic=0,legendary=0,red=0}
    local entries = Progress.collect(p)
    for key,rarity in next,entries do
        if not saved.codex[key] then
            result.discoveries=result.discoveries+1
            if by_rarity[rarity] then by_rarity[rarity]=by_rarity[rarity]+1 end
        end
    end
    local stats = {clears=1, events=run.events, bosses=run.bosses, discoveries=result.discoveries}
    stats.hidden,stats.hidden_bosses=run.hidden,run.hidden_bosses
    result.hidden,result.hidden_bosses,result.by_rarity=run.hidden,run.hidden_bosses,by_rarity
    if weights==nil then
        weights=setmetatable({difficulty_mult=assert(Config.difficulty[map_id],'缺少地图积分倍率')},{__index=Config.score})
    end
    stats.by_rarity=by_rarity
    result.points = Progress.score(stats, weights)
    stats.by_rarity=nil
    for key in next, entries do saved.codex[key] = true end
    for _, cfg in ipairs(Rules.achievements) do
        if run.pending[cfg.id] and not saved.achievements[cfg.id] then
            local n = (saved.counters[cfg.id] or 0) + 1
            saved.counters[cfg.id] = n
            if n >= cfg.required then
                saved.achievements[cfg.id] = true
                result.unlocks[#result.unlocks+1] = cfg
            end
        end
    end
    local key = tostring(map_id)
    local history = saved.maps[key] or {}
    for name, n in next, stats do history[name] = (history[name] or 0) + n end
    saved.maps[key] = history
    if result.points then saved.points = saved.points + result.points end
    result.balance=saved.points
    p.profile.roguelike = saved
    return result
end

return Progress
