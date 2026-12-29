--[[
    营地各页的内容：有哪些格子、每格的详情、能按什么按钮
    ================================================================
    这里只描述数据，不碰控件；怎么画见 scripts/ui/lobby_ui.lua。

    PAGES[页签] = {
        title,
        groups  = { { id, name } },                左侧分类
        note    = function(p, group) -> string     标题栏右侧的一句话
        entries = function(p, group) -> 格子列表
        tools   = function(p, group) -> { { text, run } }   左侧分类下面的快捷操作
        empty   = string | function(p, group)      没有格子时的提示
    }
    格子 = { id, icon, name, tag, tone, rarity, mark, progress, detail = function() -> 详情 }
        tone  good / warn / dim / gold / bad       mark  check / lock / star
    详情 = { title, sub, rarity, icon, desc, stats = { { 名称, 0~1, 文字 } }, lines, actions }
        actions = { { text, run, enabled, confirm } }  confirm 为真时要点两次
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local ModesAndPerks    = require(ROOT .. 'configs.modes_and_perks')
local MetaUnlocks      = require(ROOT .. 'configs.meta_unlocks')
local Gear             = require(ROOT .. 'configs.armor_and_throwables')
local ExpeditionCfg    = require(ROOT .. 'configs.expedition')
local StoreCfg         = require(ROOT .. 'configs.platform_store')
local Modules          = require(ROOT .. 'configs.comfort_modules')
local MissionsCfg      = require(ROOT .. 'configs.missions')
local Fortifications   = require(ROOT .. 'configs.fortifications')
local Rarity           = require(ROOT .. 'configs.rarity')
local Base             = require(ROOT .. 'scripts.meta.base')
local Missions         = require(ROOT .. 'scripts.meta.missions')
local LobbyMeta        = require(ROOT .. 'scripts.meta.lobby_meta')
local CampShop         = require(ROOT .. 'scripts.meta.camp_shop')
local StashAndLoadout  = require(ROOT .. 'scripts.meta.stash_and_loadout')
local PlatformStore    = require(ROOT .. 'scripts.meta.platform_store')
local Tuning           = require(ROOT .. 'scripts.core.tuning')
local Style            = require(ROOT .. 'scripts.ui.camp_style')
local ItemInfo         = require(ROOT .. 'scripts.ui.item_info')

local money = Style.money
local PAGES = {}

-- 花掉这么多以上的操作要点两次
local BIG_SPEND = 5000

local CHAR_ORDER   = { 'assault', 'engineer', 'marksman', 'medic', 'scout', 'demoman', 'vanguard', 'turret_master' }
local TALENT_ORDER = { 'vitality', 'mobility', 'gunsmith', 'fort_mastery', 'scavenger' }
local UPGRADE_ORDER = { 'safe_box', 'tactical_rig', 'armory_bench' }
local GUN_ORDER    = { 'm4a1', 'benelli_m4', 'hk416', 'aa12', 'm249', 'awm', 'scar_h', 'm240b' }
local BOOSTER_ORDER = { 'adrenaline_shot', 'ap_ammo_kit', 'fort_plating_kit', 'emergency_turret_drop', 'armor_plate_pack',
    'extraction_turbo', 'night_optics_kit', 'hazmat_kit', 'laser_beacon_drop' }

local function discount(p)
    return ModesAndPerks.calc_map_level(p.profile.map_exp or 0) >= 5 and 0.9 or 1
end

local function price_of(p, raw)
    return math.floor(raw * discount(p))
end

---花钱按钮：钱不够时变灰并写清差多少
local function pay_action(p, verb, cost, run)
    local short = cost - p.profile.cash
    if short > 0 then
        return { text = '还差 ' .. money(short), enabled = false }
    end
    return { text = cost > 0 and verb .. '  ' .. money(cost) or verb, enabled = true, confirm = cost >= BIG_SPEND, run = run }
end

local function strip_note(name)
    return (name:gsub('（.-）', ''))
end

-- ============================================================================
-- 干员、背包、枪械蓝图
-- ============================================================================

local BONUS_TEXT = {
    dmg_bonus = function(v) return string.format('专精武器伤害 +%.0f%%', v * 100) end,
    reload_mult = function(v) return string.format('换弹耗时 -%.0f%%', (1 - v) * 100) end,
    fort_hp_mult = function(v) return string.format('工事耐久 +%.0f%%', (v - 1) * 100) end,
    repair_mult = function(v) return string.format('维修效率 +%.0f%%', (v - 1) * 100) end,
    crit_add = function(v) return string.format('专精武器暴击 +%.0f%%', v * 100) end,
    armor_pen_add = function(v) return string.format('穿甲 +%.0f%%', v * 100) end,
    range_mult = function(v) return string.format('射程 +%.0f%%', (v - 1) * 100) end,
    revive_mult = function(v) return string.format('急救耗时 -%.0f%%', (1 - v) * 100) end,
    heal_mult = function(v) return string.format('治疗量 +%.0f%%', (v - 1) * 100) end,
    aura_heal = function(v) return '附近队友每 3 秒恢复 ' .. v end,
    stealth_speed_ratio = function(v) return string.format('潜行保留 %.0f%% 移速', v * 100) end,
    suppressed_dmg_mult = function(v) return string.format('消音武器伤害 +%.0f%%', (v - 1) * 100) end,
    search_speed_mult = function(v) return string.format('搜箱耗时 -%.0f%%', (1 - v) * 100) end,
    explosive_mult = function(v) return string.format('爆炸伤害 +%.0f%%', (v - 1) * 100) end,
    blast_resist = function(v) return string.format('爆炸自伤 -%.0f%%', v * 100) end,
    armor_wear_mult = function(v) return string.format('护甲损耗 -%.0f%%', (1 - v) * 100) end,
    armor_slow_mult = function(v) return string.format('护甲减速 -%.0f%%', (1 - v) * 100) end,
    immune_pounce = function() return '不会被猎手扑倒' end,
    turret_dps_mult = function(v) return string.format('炮台火力 +%.0f%%', (v - 1) * 100) end,
    turret_ammo_mult = function(v) return string.format('炮台弹链 ×%g', v) end,
    bonus_bag_slots = function(v) return '背包额外 +' .. v .. ' 格' end,
    extra_throw = function(v) return '自带 ' .. Gear.get_throwable(v).name end,
    extra_fort = function(v) return '自带 ' .. Fortifications.get(v).name end,
    extra_med = function() return '自带急救箱' end,
    extra_item = function() return '自带防弹插板' end,
}

local function character_cells(p)
    local prof, list = p.profile, {}
    for i, id in ipairs(CHAR_ORDER) do
        local c = MetaUnlocks.CHARACTERS[id]
        local owned = prof.unlocked_chars[id] or PlatformStore.is_char_purchased(p.player, id)
        local active = prof.selected_char == id
        local role, name = c.name:match('^(.-) · (.+)$')
        local cost = price_of(p, c.unlock_cost)
        list[i] = {
            id = id, icon = id, name = name, rarity = c.rarity,
            tag = active and '出战中' or owned and role or money(cost),
            tone = active and 'gold' or owned and 'good' or 'dim', mark = active and 'check' or not owned and 'lock' or nil,
            detail = function()
                local lines = {}
                for key, value in y3.util.sortPairs(c.bonuses) do
                    if BONUS_TEXT[key] then
                        lines[#lines + 1] = '· ' .. BONUS_TEXT[key](value)
                    end
                end
                return {
                    title = name, sub = role, rarity = c.rarity, icon = id,
                    desc = '[C] ' .. c.skill.name .. '（' .. c.skill.cooldown .. ' 秒）\n' .. c.skill.desc, lines = lines,
                    actions = { active and { text = '正在出战', enabled = false }
                        or owned and { text = '选择出战', enabled = true, run = function() LobbyMeta.unlock_character(p, id) end }
                        or pay_action(p, '解锁', cost, function() LobbyMeta.unlock_character(p, id) end) },
                }
            end,
        }
    end
    return list
end

local function backpack_cells(p)
    local prof, list = p.profile, {}
    for i, id in ipairs(MetaUnlocks.BACKPACK_ORDER) do
        local b = MetaUnlocks.BACKPACKS[id]
        local worn, owned = prof.equipped_backpack == id, prof.owned_backpacks[id] or b.price == 0
        local slots, cost = b.slots + b.fort_extra_slots, price_of(p, b.price)
        list[i] = {
            id = id, icon = 'backpack_' .. id, name = b.name, rarity = b.rarity,
            tag = worn and '使用中' or owned and slots .. ' 格' or money(cost),
            tone = worn and 'gold' or owned and 'good' or 'dim', mark = worn and 'check' or not owned and 'lock' or nil,
            detail = function()
                return {
                    title = b.name, sub = slots .. ' 格背包', rarity = b.rarity, icon = 'backpack_' .. id, desc = b.desc,
                    stats = { { '通用格', b.slots / 30, tostring(b.slots) }, { '工事挂点', b.fort_extra_slots / 8, '+' .. b.fort_extra_slots },
                        { '现在用的', p.bag_limit / 36, p.bag_limit .. ' 格' } },
                    lines = { '天赋、携行挂具和角色加的格数另算，换包不受影响。' },
                    actions = { worn and { text = '使用中', enabled = false }
                        or owned and { text = '换上', enabled = true, run = function() LobbyMeta.buy_backpack(p, id) end }
                        or pay_action(p, '购买', cost, function() LobbyMeta.buy_backpack(p, id) end) },
                }
            end,
        }
    end
    return list
end

local function gun_cells(p)
    local list = {}
    for i, id in ipairs(GUN_ORDER) do
        local bp = MetaUnlocks.GUN_BLUEPRINTS[id]
        local unlocked = p.profile.unlocked_guns[id]
        local info = ItemInfo.of({ kind = 'weapon', id = id })
        local cost = price_of(p, unlocked and bp.buy_price or bp.unlock_cost)
        local carried = p.weapons[1].weapon_id == id or p.weapons[2] and p.weapons[2].weapon_id == id
        list[i] = {
            id = id, icon = info.icon, name = info.name, rarity = info.rarity,
            tag = carried and '已配发' or (unlocked and '配发 ' or '解锁 ') .. money(cost),
            tone = carried and 'gold' or unlocked and 'good' or 'dim', mark = carried and 'check' or not unlocked and 'lock' or nil,
            detail = function()
                return {
                    title = info.name, sub = info.sub, rarity = info.rarity, icon = info.icon, desc = info.desc, stats = info.stats,
                    lines = { unlocked and '蓝图已解锁，每局可以花钱配发一把。' or '解锁蓝图并立即配发一把，以后每局都能配发。' },
                    actions = { pay_action(p, unlocked and '配发一把' or '解锁蓝图', cost, function() LobbyMeta.unlock_gun_blueprint(p, id) end) },
                }
            end,
        }
    end
    return list
end

PAGES.chars = {
    title = '干员装备',
    groups = { { id = 'char', name = '干员' }, { id = 'bag', name = '背包' }, { id = 'gun', name = '枪械蓝图' } },
    note = function(p)
        return MetaUnlocks.get_character(p.profile.selected_char).name .. '   /   背包 ' .. p.bag_limit .. ' 格'
    end,
    entries = function(p, group)
        return (group == 'char' and character_cells or group == 'bag' and backpack_cells or gun_cells)(p)
    end,
}

-- ============================================================================
-- 天赋与避难所改造
-- ============================================================================

local TALENT_EFFECT = {
    vitality = function(lv) return '+' .. lv * 15 .. ' 生命' end,
    mobility = function(lv) return '+' .. lv * 5 .. ' 移速，+' .. lv // 3 .. ' 格' end,
    gunsmith = function(lv) return string.format('+%.0f%% 伤害，-%.1f%% 换弹', lv * 3, lv * 2.5) end,
    fort_mastery = function(lv) return '+' .. lv * 6 .. '% 工事耐久' end,
    scavenger = function(lv) return '+' .. lv * 5 .. '% 变现与出货' end,
}

local function talent_cells(p)
    local list = {}
    for i, id in ipairs(TALENT_ORDER) do
        local t = MetaUnlocks.TALENTS[id]
        local lv = p.profile.talents[id] or 0
        local raw = MetaUnlocks.get_talent_cost(id, lv)
        list[i] = {
            id = id, icon = 'talent_' .. id, name = t.name, rarity = lv >= t.max_lv and 'legendary' or lv >= 5 and 'epic' or 'rare',
            tag = raw and 'Lv.' .. lv .. '  ' .. money(price_of(p, raw)) or '已满级',
            tone = raw and (price_of(p, raw) <= p.profile.cash and 'good' or 'dim') or 'gold', progress = lv / t.max_lv,
            detail = function()
                local lines = { '现在：' .. (lv > 0 and TALENT_EFFECT[id](lv) or '未投入') }
                if raw then
                    lines[2] = '升级后：' .. TALENT_EFFECT[id](lv + 1)
                end
                return {
                    title = t.name, sub = '永久天赋', rarity = 'epic', icon = 'talent_' .. id, desc = t.desc, lines = lines,
                    stats = { { '等级', lv / t.max_lv, lv .. ' / ' .. t.max_lv } },
                    actions = { raw and pay_action(p, '升级', price_of(p, raw), function() LobbyMeta.upgrade_talent(p, id) end)
                        or { text = '已满级', enabled = false } },
                }
            end,
        }
    end
    return list
end

local UPGRADE_EFFECT = {
    safe_box = function(l) return '安全箱 ' .. l.slots .. ' 格' end,
    tactical_rig = function(l) return '背包 +' .. l.extra_slots .. ' 格' end,
    armory_bench = function(l) return string.format('配枪备弹 +%.0f%%，焊修 +%.0f%%', l.ammo_bonus * 100, l.repair_bonus * 100) end,
}

local function upgrade_level(prof, id)
    if id == 'safe_box' then
        return prof.safe_slots >= 6 and 3 or prof.safe_slots >= 4 and 2 or 1
    end
    return (id == 'tactical_rig' and prof.tactical_rig_level or id == 'armory_bench' and prof.armory_level) or 1
end

local function upgrade_cells(p)
    local list = {}
    for i, id in ipairs(UPGRADE_ORDER) do
        local u = Gear.CAMP_SHOP.upgrades[id]
        local lv = upgrade_level(p.profile, id)
        local nxt = u.levels[lv + 1]
        list[i] = {
            id = id, icon = 'upgrade_' .. id, name = strip_note(u.name), rarity = 'rare',
            tag = nxt and 'Lv.' .. lv .. '  ' .. money(price_of(p, nxt.cost)) or '已满级',
            tone = nxt and (price_of(p, nxt.cost) <= p.profile.cash and 'good' or 'dim') or 'gold', progress = lv / #u.levels,
            detail = function()
                local lines = { '现在：' .. UPGRADE_EFFECT[id](u.levels[lv]) }
                if nxt then
                    lines[2] = '升级后：' .. UPGRADE_EFFECT[id](nxt)
                end
                return {
                    title = strip_note(u.name), sub = '避难所改造', rarity = 'rare', icon = 'upgrade_' .. id, lines = lines,
                    desc = '永久生效，与背包、天赋和角色加成叠加。', stats = { { '等级', lv / #u.levels, lv .. ' / ' .. #u.levels } },
                    actions = { nxt and pay_action(p, '升级', price_of(p, nxt.cost), function() CampShop.upgrade_hideout(p, id) end)
                        or { text = '已满级', enabled = false } },
                }
            end,
        }
    end
    return list
end

PAGES.talents = {
    title = '天赋改造',
    groups = { { id = 'talent', name = '永久天赋' }, { id = 'upgrade', name = '避难所改造' } },
    note = function(p)
        local sum = 0
        for _, id in ipairs(TALENT_ORDER) do sum = sum + (p.profile.talents[id] or 0) end
        return '天赋总等级 ' .. sum .. ' / ' .. #TALENT_ORDER * 10
    end,
    entries = function(p, group) return group == 'talent' and talent_cells(p) or upgrade_cells(p) end,
}

-- ============================================================================
-- 仓库
-- ============================================================================

local STASH_GROUP = { weapon = 'weapon', armor = 'weapon', attachment = 'weapon', fort = 'fort' }

local function item_detail(item, extra, actions)
    local info = ItemInfo.of(item)
    return { title = info.name, sub = info.sub, rarity = info.rarity, icon = info.icon, desc = info.desc, stats = info.stats, lines = extra, actions = actions }
end

local function stash_cells(p, group)
    local list = {}
    if group == 'bag' then
        for i, item in ipairs(p.bag) do
            local info = ItemInfo.of(item)
            list[#list + 1] = {
                id = i, icon = info.icon, name = info.name, rarity = info.rarity, tag = item.from_stash and '可放回' or '本局配发', tone = item.from_stash and 'good' or 'dim',
                detail = function()
                    return item_detail(item, { item.from_stash and '出发前可以放回仓库。' or '每局自动配发，不能入库；带着撤离就归你。' },
                        { { text = '放回仓库', enabled = item.from_stash == true, run = function() StashAndLoadout.store_item(p, i) end } })
                end,
            }
        end
        return list
    end
    local sell_mult = 1 + MetaUnlocks.talent_bonus(p.profile, 'scavenger')
    for i, item in ipairs(p.profile.stash_items) do
        if group == 'all' or (STASH_GROUP[item.kind] or 'misc') == group then
            local info = ItemInfo.of(item)
            local price = math.floor((item.value or 200) * sell_mult)
            list[#list + 1] = {
                id = i, icon = info.icon, name = info.name, rarity = info.rarity, tag = money(price), tone = 'dim',
                detail = function()
                    local worn = item.kind == 'weapon' or item.kind == 'armor'
                    return item_detail(item, { worn and '取出后直接装备。' or '取出后占 1 格背包（' .. #p.bag .. '/' .. p.bag_limit .. '）。' }, {
                        { text = worn and '取出并装备' or '带出', enabled = worn or #p.bag < p.bag_limit, run = function() StashAndLoadout.bring_item(p, i) end },
                        { text = '卖掉  ' .. money(price), enabled = true, confirm = Rarity.get(info.rarity).tier >= 3, run = function() StashAndLoadout.sell_item(p, i) end },
                    })
                end,
            }
        end
    end
    return list
end

PAGES.stash = {
    title = '营地仓库',
    groups = { { id = 'all', name = '全部' }, { id = 'weapon', name = '枪械护甲' }, { id = 'fort', name = '工事' }, { id = 'misc', name = '补给杂项' }, { id = 'bag', name = '随身背包' } },
    note = function(p)
        return string.format('仓库 %d/%d   /   背包 %d/%d', #p.profile.stash_items, PlatformStore.get_stash_limit(p), #p.bag, p.bag_limit)
    end,
    entries = stash_cells,
    empty = function(_, group)
        return group == 'bag' and '背包是空的。\n去仓库或军需处拿点东西再出发。' or '这里还没有东西。\n把枪械、护甲、墙和炮台带着撤离，就会原样存进来。'
    end,
    tools = function(p)
        return {
            { text = '工事全部带上', run = function() StashAndLoadout.bring_all_forts(p) end },
            { text = '整理仓库', run = function() StashAndLoadout.sort_stash(p) end },
            { text = '领取低保包', run = function() CampShop.claim_welfare_kit(p) end },
        }
    end,
}

-- ============================================================================
-- 基地设施与车间
-- ============================================================================

local MATERIAL_ICONS = { 'material_scrap', 'material_chip', 'material_antibiotic' }

local function building_cells(p)
    local list = {}
    for i, b in ipairs(ExpeditionCfg.buildings) do
        local lv = ExpeditionCfg.level(p.profile, b.id)
        local nxt = b.levels[lv + 1]
        local have = p.profile.materials[b.mat] or 0
        local ready = nxt and p.profile.cash >= nxt.cost[1] and have >= nxt.cost[2]
        list[i] = {
            id = b.id, icon = 'building_' .. b.id, name = b.name, rarity = lv >= 3 and 'legendary' or lv == 2 and 'epic' or lv == 1 and 'rare' or 'common',
            tag = nxt and (lv == 0 and '未建' or 'Lv.' .. lv) .. (ready and '  可升级' or '') or '已满级', tone = nxt and (ready and 'good' or 'dim') or 'gold',
            progress = lv / #b.levels,
            detail = function()
                local lines = {}
                for n, level in ipairs(b.levels) do
                    lines[n] = (n <= lv and '● ' or '○ ') .. 'Lv.' .. n .. '  ' .. level.effect
                end
                local actions = { { text = '已满级', enabled = false } }
                if nxt then
                    lines[#lines + 1] = string.format('需要 %s 和 %s×%d（现有 %d）', money(nxt.cost[1]), ExpeditionCfg.materials[b.mat], nxt.cost[2], have)
                    actions[1] = have < nxt.cost[2] and { text = ExpeditionCfg.materials[b.mat] .. '不足', enabled = false }
                        or pay_action(p, lv == 0 and '建造' or '升级', nxt.cost[1], function() Base.build(p, b.id) end)
                end
                return { title = b.name, sub = '基地设施', rarity = 'rare', icon = 'building_' .. b.id, lines = lines,
                    stats = { { '等级', lv / #b.levels, lv .. ' / ' .. #b.levels } }, actions = actions }
            end,
        }
    end
    return list
end

local function recipe_cells(p)
    local list = {}
    for i, id in ipairs(ExpeditionCfg.recipe_order) do
        local r = ExpeditionCfg.recipes[id]
        local info = ItemInfo.of(r)
        local ok, reason = Base.can_craft(p, id)
        list[i] = {
            id = id, icon = info.icon, name = info.name, rarity = info.rarity, tag = ok and '可制造' or reason, tone = ok and 'good' or 'dim',
            mark = ExpeditionCfg.level(p.profile, 'workshop') < r.level and 'lock' or nil,
            detail = function()
                local lines = {}
                for m, n in ipairs(r.mats) do
                    if n > 0 then
                        lines[#lines + 1] = string.format('%s ×%d（现有 %d）', ExpeditionCfg.materials[m], n, p.profile.materials[m] or 0)
                    end
                end
                return { title = info.name, sub = info.sub .. ' · Lv.' .. r.level .. ' 工程车间', rarity = info.rarity, icon = info.icon, desc = info.desc, stats = info.stats, lines = lines,
                    actions = { { text = ok and '制造并放进背包' or reason, enabled = ok, run = function() Base.craft(p, id) end } } }
            end,
        }
    end
    return list
end

local function material_cells(p)
    local list = {}
    for i, name in ipairs(ExpeditionCfg.materials) do
        local uses = {}
        for _, b in ipairs(ExpeditionCfg.buildings) do
            if b.mat == i then uses[#uses + 1] = b.name end
        end
        list[i] = {
            id = i, icon = MATERIAL_ICONS[i], name = name, rarity = 'uncommon', tag = '×' .. (p.profile.materials[i] or 0), tone = 'warn',
            detail = function()
                return { title = name, sub = '建造材料', rarity = 'uncommon', icon = MATERIAL_ICONS[i], desc = '局内搜索物资箱会随机获得，成功撤离后入库。',
                    lines = { '用于建造：' .. table.concat(uses, '、') }, actions = {} }
            end,
        }
    end
    return list
end

PAGES.base = {
    title = '远征基地',
    groups = { { id = 'build', name = '设施' }, { id = 'craft', name = '工程车间' }, { id = 'mat', name = '材料' } },
    note = function(p)
        local m = p.profile.materials
        return string.format('废铁 %d   元件 %d   抗生素 %d', m[1] or 0, m[2] or 0, m[3] or 0)
    end,
    entries = function(p, group) return (group == 'build' and building_cells or group == 'craft' and recipe_cells or material_cells)(p) end,
}

-- ============================================================================
-- 军需处
-- ============================================================================

local SHOP_KIND = { weapon = 'weapon', armor = 'weapon', fort = 'fort', throwable = 'supply', consumable = 'supply' }

local function shelf_cell(p, id, icon, name, rarity, price, unlock_map, owned, detail)
    local locked = unlock_map > CampShop.get_max_unlocked_map(p.profile)
    return {
        id = id, icon = icon, name = name, rarity = rarity,
        tag = locked and '图 ' .. unlock_map .. ' 解锁' or owned and '本局已带' or money(price),
        tone = locked and 'dim' or owned and 'gold' or price <= p.profile.cash and 'good' or 'bad', mark = locked and 'lock' or owned and 'check' or nil,
        detail = function()
            local d = detail()
            d.actions = { locked and { text = '先解锁图 ' .. unlock_map, enabled = false } or owned and { text = '本局已带', enabled = false }
                or pay_action(p, '购买', price, function() CampShop.buy_item(p, id) end) }
            return d
        end,
    }
end

PAGES.shop = {
    title = '军需处',
    groups = { { id = 'weapon', name = '枪械护甲' }, { id = 'fort', name = '工事' }, { id = 'supply', name = '投掷补给' }, { id = 'booster', name = '本局强化' }, { id = 'module', name = '模块体验' } },
    note = function(p, group)
        if group == 'booster' then
            return '本局强化已带 ' .. p.booster_count .. ' / ' .. Gear.CAMP_SHOP.booster_limit
        end
        return money(p.profile.cash) .. (discount(p) < 1 and '   /   Lv.5 永久九折' or '')
    end,
    entries = function(p, group)
        local list = {}
        if group == 'booster' then
            for _, id in ipairs(BOOSTER_ORDER) do
                local b = Gear.CAMP_SHOP.boosters[id]
                if b then
                    list[#list + 1] = shelf_cell(p, id, 'booster_' .. id, strip_note(b.name), b.rarity, price_of(p, b.price), b.unlock_map, p.boosters[id], function()
                        return { title = strip_note(b.name), sub = '本局强化', rarity = b.rarity, icon = 'booster_' .. id, desc = b.desc, lines = { '每局最多带 ' .. Gear.CAMP_SHOP.booster_limit .. ' 件，只在这一局生效。' } }
                    end)
                end
            end
        elseif group == 'module' then
            for _, id in ipairs(Modules.ORDER) do
                local m = Modules.LIST[id]
                list[#list + 1] = shelf_cell(p, id, 'module_' .. id, m.name, 'epic', price_of(p, m.raid_price), 1, Tuning.has(p, id), function()
                    return { title = m.name, sub = '手感模块 · 单局体验', rarity = 'epic', icon = 'module_' .. id, desc = m.desc, lines = { '不占本局强化的名额。' } }
                end)
            end
        else
            for _, entry in ipairs(Gear.CAMP_SHOP.starter_gear) do
                if SHOP_KIND[entry.kind] == group then
                    local info = ItemInfo.of(entry)
                    list[#list + 1] = shelf_cell(p, entry.id, info.icon, info.name, info.rarity, price_of(p, entry.price), entry.unlock_map, false, function()
                        local note = entry.kind == 'throwable' and '每次买 2 枚。' or (entry.kind == 'fort' or entry.kind == 'consumable') and '占 1 格背包，回收价是买价的一半。' or '买下直接装备，换下的枪进背包。'
                        return item_detail(entry, { note })
                    end)
                end
            end
        end
        return list
    end,
}

-- ============================================================================
-- 任务、成就、战令、等级福利
-- ============================================================================

local function reward_text(r)
    return money(r.cash) .. '，经验 +' .. r.exp .. (r.mat and '，' .. ExpeditionCfg.materials[r.mat[1]] .. ' ×' .. r.mat[2] or '')
end

local DAILY_ICONS = { kills = 'ui_skull', specials = 'skill_weakpoint_mark', crates = 'talent_scavenger', forts = 'fort_wall_riot',
    safehouses = 'ui_safehouse', gates = 'ui_alarm', rushes = 'talent_fort_mastery', extracts = 'ui_extract', cash = 'ui_cash' }

local function daily_cells(p)
    local list = {}
    for i, m in ipairs(Missions.daily(p.profile)) do
        local cfg = m.cfg
        list[i] = {
            id = cfg.id, icon = DAILY_ICONS[cfg.counter], name = cfg.name, rarity = 'rare',
            tag = m.claimed and '已领取' or m.done and '可领取' or m.have .. ' / ' .. cfg.need, tone = m.claimed and 'dim' or m.done and 'gold' or 'warn',
            mark = m.claimed and 'check' or m.done and 'star' or nil, progress = m.have / cfg.need,
            detail = function()
                return { title = cfg.name, sub = '今日任务', rarity = 'rare', icon = DAILY_ICONS[cfg.counter],
                    desc = MissionsCfg.counters[cfg.counter] .. ' ' .. (cfg.counter == 'cash' and money(cfg.need) or cfg.need .. ' 次'),
                    stats = { { '进度', m.have / cfg.need, m.have .. ' / ' .. cfg.need } }, lines = { '奖励：' .. reward_text(cfg), '每天零点换新，几局的进度会累加。' },
                    actions = { { text = m.claimed and '已领取' or m.done and '领取奖励' or '还没完成', enabled = m.done and not m.claimed, run = function() LobbyMeta.claim_mission(p, cfg.id) end } } }
            end,
        }
    end
    return list
end

local TIER_RARITY = { 'uncommon', 'rare', 'epic', 'legendary' }

local function achievement_cells(p)
    local list = {}
    for i, a in ipairs(Missions.achievements(p.profile)) do
        local cfg, tier = a.cfg, a.tier
        local icon = cfg.icon[1] .. '_' .. cfg.icon[2]
        list[i] = {
            id = cfg.id, icon = icon, name = cfg.name, rarity = TIER_RARITY[a.got + 1],
            tag = a.finished and '全部完成' or a.done and '可领取' or a.have .. ' / ' .. tier.need, tone = a.finished and 'dim' or a.done and 'gold' or 'warn',
            mark = a.finished and 'check' or a.done and 'star' or nil, progress = a.finished and 1 or a.have / tier.need,
            detail = function()
                local lines = {}
                for n, t in ipairs(cfg.tiers) do
                    lines[n] = (n <= a.got and '● ' or '○ ') .. t.need .. '  ' .. reward_text(t)
                end
                return { title = cfg.name, sub = '成就 · 第 ' .. math.min(a.got + 1, #cfg.tiers) .. ' / ' .. #cfg.tiers .. ' 档', rarity = TIER_RARITY[a.got + 1], icon = icon,
                    desc = '累计' .. MissionsCfg.counters[cfg.counter] .. '：' .. a.have, lines = lines,
                    actions = { { text = a.finished and '全部完成' or a.done and '领取奖励' or '还没达成', enabled = a.done, run = function() LobbyMeta.claim_mission(p, cfg.id) end } } }
            end,
        }
    end
    return list
end

local function battlepass_cells(p)
    local prof, list = p.profile, {}
    local premium = PlatformStore.has_sku(p.player, 'season_battlepass')
    for i, t in ipairs(StoreCfg.BATTLEPASS_TIERS) do
        local key, reached = tostring(t.tier), prof.map_exp >= t.exp_req
        local prize = t.premium_fort and Fortifications.get(t.premium_fort).name or t.premium_title
        local icon = t.premium_fort and 'fort_' .. t.premium_fort or 'ui_medal'
        list[i] = {
            id = key, icon = icon, name = '第 ' .. t.tier .. ' 档', rarity = t.tier >= 10 and 'legendary' or t.tier >= 7 and 'epic' or t.tier >= 4 and 'rare' or 'uncommon',
            tag = reached and '已达成' or t.exp_req .. ' 经验', tone = reached and 'gold' or 'dim', mark = reached and 'check' or nil, progress = math.min(1, prof.map_exp / t.exp_req),
            detail = function()
                local function state(claimed, open) return claimed and '（已发）' or reached and (open and '（待发）' or '（未激活）') or '' end
                return { title = '战令第 ' .. t.tier .. ' 档', sub = '地图经验达到 ' .. t.exp_req .. ' 自动发放', rarity = 'epic', icon = icon,
                    stats = { { '经验', prof.map_exp / t.exp_req, prof.map_exp .. ' / ' .. t.exp_req } },
                    lines = { '免费线：' .. money(t.free_cash) .. state(prof.bp_claimed_free[key], true),
                        '高级线：' .. money(t.premium_cash) .. '，' .. prize .. state(prof.bp_claimed_prem[key], premium) },
                    actions = { { text = premium and '高级线已激活' or '高级线在商城激活', enabled = false } } }
            end,
        }
    end
    return list
end

local function level_cells(p)
    local list = {}
    for _, lv in ipairs({ 1, 2, 3, 5, 8, 12 }) do
        local r = ModesAndPerks.MAP_LEVEL_REWARDS[lv]
        local reached = p.profile.map_exp >= r.exp_req
        list[#list + 1] = {
            id = lv, icon = lv >= 8 and 'ui_medal' or 'ui_exp', name = 'Lv.' .. lv .. ' ' .. r.title, rarity = lv >= 12 and 'legendary' or lv >= 5 and 'epic' or 'rare',
            tag = reached and '已生效' or r.exp_req .. ' 经验', tone = reached and 'good' or 'dim', mark = reached and 'check' or 'lock',
            progress = r.exp_req > 0 and math.min(1, p.profile.map_exp / r.exp_req) or 1,
            detail = function()
                return { title = 'Lv.' .. lv .. ' ' .. r.title, sub = '等级福利', rarity = 'epic', icon = lv >= 8 and 'ui_medal' or 'ui_exp', desc = r.bonus_desc .. '。',
                    lines = { reached and '已永久生效。' or '还差 ' .. r.exp_req - p.profile.map_exp .. ' 经验。', '击杀、存活和撤离都给经验，没撤出来也有。' }, actions = {} }
            end,
        }
    end
    return list
end

PAGES.tasks = {
    title = '任务战令',
    groups = { { id = 'daily', name = '今日任务' }, { id = 'achv', name = '成就' }, { id = 'pass', name = '赛季战令' }, { id = 'level', name = '等级福利' } },
    note = function(p)
        local n = Missions.claimable(p.profile)
        return n > 0 and n .. ' 项奖励可以领取' or '地图经验 ' .. p.profile.map_exp
    end,
    entries = function(p, group)
        return (group == 'daily' and daily_cells or group == 'achv' and achievement_cells or group == 'pass' and battlepass_cells or level_cells)(p)
    end,
    tools = function(p)
        return Missions.claimable(p.profile) > 0 and { { text = '全部领取', run = function() LobbyMeta.claim_mission(p) end } } or {}
    end,
}

-- ============================================================================
-- 商城
-- ============================================================================

local function mall_group(sku)
    return sku.module and 'module' or sku.unlock_char and 'char' or (sku.projectile_key or sku.flare_vfx) and 'skin' or 'pack'
end

PAGES.mall = {
    title = '官方商城',
    groups = { { id = 'pack', name = '礼包特权' }, { id = 'module', name = '手感模块' }, { id = 'char', name = '干员直购' }, { id = 'skin', name = '外观' } },
    note = function() return '角色、背包、枪械都能用局内资金解锁' end,
    entries = function(p, group)
        local list = {}
        for _, id in ipairs(StoreCfg.SKU_ORDER) do
            local sku = StoreCfg.SKUS[id]
            if mall_group(sku) == group then
                local owned, count = PlatformStore.has_sku(p.player, id)
                local icon = sku.module and 'module_' .. id or 'sku_' .. id
                local listed = (sku.store_key or 0) > 0
                local short = strip_note(sku.name):gsub(' & .*', ''):gsub('^角色直购：', ''):gsub(' %(.-%)$', '')
                list[#list + 1] = {
                    id = id, icon = icon, name = short, rarity = sku.module and 'epic' or 'legendary',
                    tag = owned and (sku.kind == 'consumable' and '持有 ' .. count or '已拥有') or StoreCfg.price(sku), tone = owned and 'gold' or 'warn', mark = owned and 'check' or nil,
                    detail = function()
                        return { title = short, sub = ({ permanent = '永久', time_limited = '限时', consumable = '消耗品' })[sku.kind] .. ' · ' .. StoreCfg.price(sku), rarity = 'legendary', icon = icon, desc = sku.desc,
                            actions = { { text = owned and sku.kind ~= 'consumable' and '已拥有' or listed and '前往购买' or '暂未上架', enabled = listed and (not owned or sku.kind == 'consumable'),
                                run = function() PlatformStore.request_buy(p, id) end } } }
                    end,
                }
            end
        end
        return list
    end,
}

return PAGES
