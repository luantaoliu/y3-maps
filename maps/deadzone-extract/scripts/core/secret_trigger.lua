local ROOT = (...):match('^(.*)scripts%.') or ''
local Check = require(ROOT .. 'scripts.core.loot_checks')
local SecretTrigger = {}
local registry = {}

-- 按表中顺序派发。配置可直接给函数 fn(ctx)，也可传数据，由 ctx[回调名](数据, ctx) 执行。
local actions = {
    { 'on_use_combat_effect', 'on_use_combat_effect' },
    { 'reveal_fog_zone', 'reveal_fog_zone' },
    { 'radio_hint', 'radio_hint' },
    { 'spawn_event', 'spawn_event' },
    { 'achievement_id', 'on_achievement' },
}

function SecretTrigger.register(config)
    assert(type(config) == 'table', '触发器 config 必须是表')
    local id = Check.id(config.trigger_item_id, 'trigger_item_id')
    assert(not registry[id], '重复注册 trigger_item_id ' .. id)
    assert(config.once == nil or type(config.once) == 'boolean', 'once 必须是布尔值')
    local entry = { once = config.once ~= false }
    for _, action in ipairs(actions) do
        local field, handler = action[1], action[2]
        local value = config[field]
        if value ~= nil then
            if field == 'spawn_event' and type(value) == 'table' then
                assert(next(value), 'spawn_event 事件配置不能为空')
            elseif type(value) ~= 'function' or field == 'achievement_id' then
                Check.id(value, field)
            end
            entry[#entry + 1] = { handler = handler, value = value }
        end
    end
    assert(#entry > 0, '触发器缺少动作 ' .. id)
    registry[id] = entry
end

function SecretTrigger.on_item_used(item_id, ctx)
    local entry = registry[Check.id(item_id, 'item_id')]
    if not entry or entry.used then return false end
    if ctx == nil then ctx = {} end
    assert(type(ctx) == 'table', 'ctx 必须是表')
    -- 先检查全部依赖，避免只执行部分效果。派发前标记，防止回调重入。
    for _, action in ipairs(entry) do
        assert(type(action.value) == 'function' or type(ctx[action.handler]) == 'function',
            '缺少触发回调 ctx.' .. action.handler)
    end
    entry.used = entry.once
    for _, action in ipairs(entry) do
        if type(action.value) == 'function' then
            action.value(ctx)
        else
            ctx[action.handler](action.value, ctx)
        end
    end
    return true
end

function SecretTrigger.clear()
    registry = {}
end

return SecretTrigger
