local ROOT = (...):match('^(.*)scripts%.') or ''
local Check = require(ROOT .. 'scripts.core.loot_checks')
local Defaults = require(ROOT .. 'configs.rogue_extraction')
local State = require(ROOT .. 'scripts.core.state')
local Zombies = require(ROOT .. 'configs.zombies')
local Plan = {}

local function validate_count(kind, count)
    assert(Zombies.LIST[kind], '未知尸潮怪物 ' .. tostring(kind))
    Check.integer(count,kind,0)
end

-- 不改动旧模式复用的原始表。波次时间按守点时长同比缩放。
function Plan.build(point, rules)
    if rules == nil then rules = Defaults end
    assert(type(rules)=='table' and type(rules.hold_seconds)=='table', '缺少撤离 hold_seconds 配置')
    local duration = rules.hold_seconds[point.code]
    Check.integer(duration, 'hold_seconds.' .. point.code, 1)
    Check.integer(rules.prep_seconds, 'prep_seconds', 1)
    Check.integer(rules.hold_radius, 'hold_radius', 1)
    local call_sec = rules.call_seconds or 0
    assert(type(call_sec) == 'number' and call_sec >= 0 and call_sec < math.huge, 'call_seconds 必须为非负有限数')
    Check.integer(point.hold_seconds, '原始 hold_seconds', 1)
    assert(Check.array(point.waves,'waves')>0, '撤离尸潮不能为空')
    local waves = {}
    for i, wave in ipairs(point.waves) do
        Check.integer(wave.at_sec,'waves[' .. i .. '].at_sec',0)
        assert(wave.at_sec<point.hold_seconds, '尸潮时间超出守点时长')
        assert(i==1 or wave.at_sec>=point.waves[i-1].at_sec, '撤离波次必须按时间升序')
        assert(type(wave.counts)=='table', 'waves[' .. i .. '].counts 必须是怪物数量表')
        local counts = {}
        for kind, count in next, wave.counts do
            validate_count(kind, count)
            counts[kind] = count
        end
        waves[i] = {at_sec=math.floor(wave.at_sec * duration / point.hold_seconds), counts=counts}
    end
    if rules.extra_waves ~= nil then
        assert(Check.array(rules.extra_waves, 'extra_waves') >= 0, 'extra_waves 必须为波次数组')
        for i, wave in ipairs(rules.extra_waves) do
            assert(type(wave) == 'table', 'extra_waves[' .. i .. '] 必须为表')
            Check.integer(wave.at_sec, 'extra_waves[' .. i .. '].at_sec', 0)
            assert(wave.at_sec <= duration, 'extra_waves[' .. i .. '].at_sec 超出守点时长')
            assert(type(wave.counts) == 'table', 'extra_waves[' .. i .. '].counts 必须是怪物数量表')
            local counts = {}
            for kind, count in next, wave.counts do
                validate_count(kind, count)
                counts[kind] = count
            end
            waves[#waves + 1] = { at_sec = wave.at_sec, counts = counts }
        end
        table.sort(waves, function(a, b) return a.at_sec < b.at_sec end)
    end
    if rules.stay_open ~= nil then
        assert(type(rules.stay_open) == 'boolean', 'stay_open 必须为布尔值')
    end
    if rules.clear_achievement ~= nil then
        Check.id(rules.clear_achievement, 'clear_achievement')
    end
    -- 尾波在载具落地后、延迟 final_wave.delay 秒才刷出，给玩家留出先登机的窗口。
    local final_wave
    if rules.final_wave ~= nil then
        local fw = rules.final_wave
        assert(type(fw) == 'table', 'final_wave 必须为表')
        Check.integer(fw.delay, 'final_wave.delay', 0)
        assert(type(fw.counts) == 'table', 'final_wave.counts 必须是怪物数量表')
        final_wave = { delay = fw.delay, counts = {} }
        for kind, count in next, fw.counts do
            validate_count(kind, count)
            final_wave.counts[kind] = count
        end
    end
    if rules.final_minimum ~= nil then
        assert(type(rules.final_minimum)=='table', 'final_minimum 必须为怪物数量表')
        local counts = final_wave and final_wave.counts or waves[#waves].counts
        for kind, count in next, rules.final_minimum do
            validate_count(kind, count)
            counts[kind] = math.max(count, counts[kind] or 0)
        end
    end
    return setmetatable({call_seconds=call_sec, prep_seconds=rules.prep_seconds, hold_seconds=duration,
        hold_radius=rules.hold_radius, stay_open=rules.stay_open==true,
        clear_achievement=rules.clear_achievement, final_wave=final_wave,
        waves=waves, rogue=true}, {__index=point})
end

function Plan.resolve(point)
    if not State.rogue_raid then return point end
    return Plan.build(point, State.rogue_raid.rules.extraction)
end

function Plan.description(point)
    local cfg = Plan.resolve(point)
    if cfg.rogue then
        return string.format('布防 %d 秒，守点 %d 秒', cfg.prep_seconds, cfg.hold_seconds)
    end
    return string.format('×%.2f  需 %d 秒', cfg.reward_mult, cfg.prep_seconds + cfg.hold_seconds)
end

return Plan
