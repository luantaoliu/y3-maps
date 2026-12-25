--[[
    配置交叉引用：按字段名检查每一处引用是否真的存在
    ================================================================
    返回 problems 列表和已检查的引用数量，由 tools/audit_project.py 调用。
]]

local Ids        = require('configs.editor_ids')
local Laws       = require('configs.world_laws')
local Cues       = require('configs.world_cues')
local Props      = require('configs.street_props')
local Zombies    = require('configs.zombies')
local Weapons    = require('configs.weapons')
local Forts      = require('configs.fortifications')
local Armors     = require('configs.armor_and_throwables')
local Loot       = require('configs.loot_and_contracts')
local Depth      = require('configs.tactical_depth')
local Modes      = require('configs.modes_and_perks')
local Roster     = require('configs.maps_roster')
local MapZones   = require('configs.map_zones')
local Blocks     = require('configs.city_blocks')
local Sound      = require('configs.soundscape')
local Generator  = require('shared.scripts.world.city_generator')

local problems, checked = {}, 0

local function expect(ok, text)
    checked = checked + 1
    if not ok then
        problems[#problems + 1] = text
    end
end

local function in_any(...)
    local sets = { ... }
    return function(v)
        for _, set in ipairs(sets) do
            if set[v] ~= nil then
                return true
            end
        end
        return false
    end
end

local layout = Generator.generate(Blocks, 582914)
local is_sfx, is_vfx = in_any(Ids.sfx), in_any(Ids.vfx)
local is_unit = in_any(Ids.units, Ids.props)

-- 字段名 -> 引用检查
local FIELDS = {
    sfx = is_sfx, sfx_fire = is_sfx, sfx_reload = is_sfx, plant_sfx = is_sfx, warn_sfx = is_sfx,
    vfx = is_vfx, vfx_hit = is_vfx, vfx_muzzle = is_vfx, flare_vfx = is_vfx,
    burst = in_any(Laws.bursts), medium = in_any(Laws.media), becomes = in_any(Laws.media),
    cue = in_any(Cues), carrier_cue = in_any(Cues), material = in_any(Laws.materials),
    status = in_any(Laws.statuses),
    unit_key = is_unit, unit_id_key = is_unit, projectile_key = in_any(Ids.projectiles),
    ammo_type = in_any(Loot.AMMO), landmark = in_any(layout.landmarks), point_key = in_any(layout.landmarks),
}

local seen = {}
local function walk(t, path)
    if seen[t] then
        return
    end
    seen[t] = true
    for k, v in next, t do
        local here = path .. '.' .. tostring(k)
        if type(v) == 'table' then
            walk(v, here)
        elseif FIELDS[k] and type(v) == 'string' then
            expect(FIELDS[k](v), here .. ' 引用了不存在的 ' .. v)
        end
    end
end

for _, name in ipairs({
    'world_laws', 'world_cues', 'street_props', 'zombies', 'weapons', 'fortifications', 'armor_and_throwables',
    'loot_and_contracts', 'tactical_depth', 'map_zones', 'expedition', 'air_support', 'modes_and_perks', 'maps_roster',
}) do
    walk(require('configs.' .. name), name)
end

-- 每个爆发都要有表现，每个表现都要登记过音效或特效
for id, b in next, Laws.bursts do
    expect(b.cue ~= nil, '爆发 ' .. id .. ' 没有声明 cue')
    for _, wave in ipairs(b.waves or {}) do
        expect(Laws.stimuli[wave.kind] ~= nil, '爆发 ' .. id .. ' 使用了未知刺激 ' .. tostring(wave.kind))
    end
end
for id, s in next, Laws.stimuli do
    for _, status in ipairs(s.applies or {}) do
        expect(Laws.statuses[status] ~= nil, '刺激 ' .. id .. ' 附着了未知状态 ' .. status)
    end
end
for _, group in ipairs({ Laws.media, Laws.statuses }) do
    for id, m in next, group do
        for kind in next, m.on or {} do
            expect(Laws.stimuli[kind] ~= nil, id .. ' 对未知刺激 ' .. kind .. ' 有反应')
        end
        for kind in next, m.response or {} do
            expect(Laws.stimuli[kind] ~= nil, id .. ' 对未知刺激 ' .. kind .. ' 有抗性')
        end
    end
end
for id, p in next, Props.LIST do
    for kind in next, p.payload or {} do
        expect(kind == 'broken' or Laws.stimuli[kind] ~= nil, '物件 ' .. id .. ' 的载荷用了未知刺激 ' .. kind)
    end
end
for id, partners in next, Props.rules.partners do
    expect(Props.LIST[id] ~= nil, '伴生规则引用了未知物件 ' .. id)
    for _, e in ipairs(partners) do
        expect(Props.LIST[e[1]] ~= nil, id .. ' 的伴生件 ' .. e[1] .. ' 不存在')
    end
end
for _, a in ipairs(layout.crates) do
    expect(Loot.THEMES[a.theme] ~= nil, '箱子锚点使用了未知主题 ' .. tostring(a.theme))
end

local function each(list, set, text)
    for k, v in next, list or {} do
        local id = type(k) == 'number' and v or k
        expect(set[id] ~= nil, text .. tostring(id) .. ' 不存在')
    end
end
-- 携带补给的特殊感染者定义在 tactical_depth
local monsters = { [Depth.LOOT_CARRIER.id] = Depth.LOOT_CARRIER }
for id, z in next, Zombies.LIST do
    monsters[id] = z
end
for _, m in ipairs(Roster.LIST) do
    local tag = '图' .. m.id .. ' 的'
    each(m.monster_pool, monsters, tag .. '怪物 ')
    each(m.substitutes, Zombies.LIST, tag .. '被替换怪物 ')
    for _, id in next, m.substitutes do
        expect(Zombies.LIST[id] ~= nil, tag .. '替补怪物 ' .. id .. ' 不存在')
    end
    each(m.wave_extra, Zombies.LIST, tag .. '追加怪物 ')
    each(m.banned_weapons, Weapons.LIST, tag .. '禁用枪 ')
    each(m.bonus_weapons, Weapons.LIST, tag .. '加成枪 ')
    each(m.banned_forts, Forts.LIST, tag .. '禁用工事 ')
    each(m.banned_armors, Armors.ARMORS, tag .. '禁用护甲 ')
    each(m.banned_throwables, Armors.THROWABLES, tag .. '禁用投掷物 ')
    each(m.default_contracts, Loot.CONTRACTS, tag .. '悬赏 ')
    each(m.extraction_ids, MapZones.EXTRACTION_POINTS, tag .. '撤离点 ')
    each(m.difficulty.mutator_pool, Modes.MUTATORS, tag .. '词缀 ')
    expect(Sound.profiles[m.music_profile] ~= nil, tag .. '配乐档案不存在')
    expect(is_sfx(Sound.profiles[m.music_profile].track), tag .. '配乐没有登记')
    for _, id in ipairs(m.exclusive_gadgets) do
        expect(Depth.get_gadget(id) ~= nil, tag .. '专属道具 ' .. id .. ' 不存在')
    end
    for _, e in ipairs(m.props.pool) do
        expect(Props.LIST[e[1]] ~= nil, tag .. '街边物件 ' .. e[1] .. ' 不存在')
    end
    for _, spec in ipairs(Blocks.landmarks or {}) do
        expect(m.risk[spec.district] ~= nil, tag .. '片区 ' .. spec.district .. ' 没有风险层')
    end
end
for zone, z in next, Loot.ZONE_LOOT_TABLES do
    each(z.fort_pool, Forts.LIST, zone .. ' 区工事 ')
    each(z.valuable_pool, Loot.VALUABLES, zone .. ' 区战利品 ')
end

table.sort(problems)
return problems, checked
