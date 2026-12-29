local ROOT = (...):match('^(.*)scripts%.') or ''
local Presets = require(ROOT .. 'configs.chest_presets')
local Generator = require(ROOT .. 'scripts.core.loot_generator')
local Check = require(ROOT .. 'scripts.core.loot_checks')
local EventBus = require(ROOT .. 'scripts.core.event_bus')
local ChestSpawner = {}
local Chest = {}
Chest.__index = Chest

-- 每局在 EventBus.clear() 后调用一次 begin_round。门、箱、任务奖励共用这份集合。
local keys, listener = {}, nil

function ChestSpawner.grant_key(key_id)
    Check.id(key_id, 'key_id')
    local fresh = not keys[key_id]
    keys[key_id] = true
    return fresh
end

function ChestSpawner.can_open(lock_id)
    if lock_id == nil then return true end
    Check.id(lock_id, 'lock_id')
    return keys[lock_id] == true
end

function ChestSpawner.on_monster_killed(cfg)
    assert(type(cfg) == 'table', '怪物配置必须是表')
    if cfg.drop_key_id == nil then return nil end
    local id = Check.id(cfg.drop_key_id, 'drop_key_id')
    if ChestSpawner.grant_key(id) then
        EventBus.emit('key_dropped', { key_id = id })
    end
    return id
end

function ChestSpawner.begin_round()
    keys = {}
    if listener then EventBus.off('zombie_killed', listener) end
    listener = EventBus.on('zombie_killed', function(ev)
        ChestSpawner.on_monster_killed(ev.zdata.cfg)
    end)
end

-- 仅创建逻辑箱，point 由地图交互层解释。门可单独调用 can_open。
function ChestSpawner.create(config)
    assert(type(config) == 'table', '宝箱 config 必须是表')
    assert(type(config.point) == 'table' or type(config.point) == 'userdata', 'point 必须是坐标表或引擎点')
    if config.lock_id ~= nil then Check.id(config.lock_id, 'lock_id') end
    if config.lock_hint ~= nil then Check.id(config.lock_hint, 'lock_hint') end
    local slots, preset = config.slots, nil
    if config.preset ~= nil then
        preset = assert(Presets[config.preset], '未知 preset ' .. tostring(config.preset))
        if slots == nil then slots = preset.slots end
    end
    Check.array(slots, '宝箱 slots')
    local mode = Generator.validate_mode(config.loot_mode, config.player_scale)
    return setmetatable({
        point = config.point, preset = config.preset, open_time = preset and preset.open_time,
        lock_id = config.lock_id,
        lock_hint = config.lock_hint, opened = false, loot_mode = mode,
        spec = {
            slots = slots, pool = config.pool, rng = config.rng, pity = config.pity,
            exclude_ids = config.exclude_ids, unlocked_achievements = config.unlocked_achievements,
            loot_mode = mode, player_scale = config.player_scale,
        },
    }, Chest)
end

function Chest:open()
    if self.opened then return nil, 'already_opened' end
    if not ChestSpawner.can_open(self.lock_id) then return nil, 'locked', self.lock_hint end
    local items = Generator.generate(self.spec)
    self.opened = true
    return items
end

return ChestSpawner
