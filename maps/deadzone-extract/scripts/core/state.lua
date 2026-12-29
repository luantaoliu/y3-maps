--[[
    全局对局状态中心（Single Source of Truth）
    ================================================================
    统一管理 1~4 名幸存者状态、武器槽、弹药、背包、安全箱、
    在场丧尸、已部署工事、时间阶段与撤离状态。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local EditorIDs     = require(ROOT .. 'configs.resolved_ids')
local MapsRoster    = require(ROOT .. 'configs.maps_roster')
local ModesAndPerks = require(ROOT .. 'configs.modes_and_perks')
local GameBalance   = require(ROOT .. 'configs.game_balance')

---@class DeadzoneState
local State = {
    started            = false,
    ended              = false,
    elapsed_sec        = 0,
    rogue_enabled      = true,       -- 唯一本体玩法（每局从零发育、无金币、饰品与事件构筑）
    lobby_ready        = {},         -- { [pid] = true } 整备期准备就绪表
    phase              = 'day', -- 'day' | 'dusk' | 'night' | 'failed'
    human_count        = 1,

    -- 模式、城市固定难度与随机战区词缀
    game_mode_id       = 'standard', -- 'standard' | 'blitz' | 'endless_hold'
    game_mode_cfg      = ModesAndPerks.MODES.standard,
    difficulty_cfg     = MapsRoster.get(1).difficulty, -- 由所选城市决定
    active_mutators    = {},         -- { blood_moon = true, ... }

    -- 多地图战区状态（默认图 1：郊区隔离带，支持切图 2/图 3 解锁与规则差异）
    current_map_id     = 1,
    current_map_cfg    = MapsRoster.get(1),
    power_unlocked     = false, -- 图 3 研究所专属：通电/斩首后解锁撤离信号权限
    power_switches_on  = 0,     -- 图 2 地铁专属：已合闸配电箱数
    power_switches_req = 0,     -- 图 2 地铁专属：所需合闸配电箱数
    street_heat        = 0,     -- 街区声音警戒度（0~100，满 100 触发巡逻尸潮）
    active_smokes      = {},    -- 场上活跃烟雾弹掩护区列表
    squad_focus        = nil,   -- { unit, expire_at, bonus } 全队共享集火标记
    weakpoint_target   = nil,   -- { unit, expire_at, bonus } 神枪手激光弱点标定
    endless_site_id    = 1,     -- 无尽模式可选阵地（1~4）
    ---@type ReactionWorld
    world              = nil,   -- 理化反应世界，由 WorldSim.create 建立
    air_strikes        = 0,     -- 小队持有的空中支援次数
    pending_hordes     = 0,     -- 正在分帧刷出的尸潮批数
    director_phase     = 'calm', -- 尸潮导演阶段，见 horde_director.lua
    flow_stats         = { safehouses = 0, gates = 0, rushes = 0, held = 0 }, -- 本局抵达安全屋、开捷径、来袭和守住的尸潮次数

    ---@type table<integer, table> 玩家 ID -> 幸存者运行时数据
    players            = {},
    ---@type table<integer, table> 单位 ID -> 丧尸元数据 { unit, cfg, is_boss, ... }
    zombies            = {},
    ---@type table<integer, table> 单位 ID -> 已部署工事元数据
    fortifications     = {},

    -- 当前已接取的悬赏合同列表
    contracts          = {},

    -- 撤离事件状态
    extraction         = {
        active           = false,
        point_cfg        = nil,
        stage            = 'idle', -- 'idle' | 'prep' | 'hold' | 'boarding'
        stage_left_sec   = 0,
        hold_elapsed_sec = 0,
        spawned_waves    = {},
        beacon_unit      = nil,
        heli_unit        = nil,
        center_point     = nil,
    },
}

---创建单个玩家的运行时数据结构
---@param player Player
---@param hero Unit
---@param profile table? 局外存档
---@return table
function State.init_player(player, hero, profile)
    local function copy_counts(source)
        local out = {}
        for id, n in y3.util.sortPairs(source) do
            out[id] = n
        end
        return out
    end
    local pid = player:get_id()
    local safe_slots = (profile and profile.safe_slots) or 2
    local bag_slots  = (profile and profile.bag_slots)  or 10

    local pdata = {
        player_id      = pid,
        player         = player,
        hero           = hero,
        alive          = true,
        downed         = false,
        downed_left    = 0,
        extracted      = false,
        pinned_until   = 0,  -- 被猎手扑倒压制截止时间
        pin_safe_until = 0,  -- 脱身后的保护截止时间，期间不会再被扑
        busy_until     = 0,  -- 搜箱/布防/急救读条期间不可开火
        busy_action    = nil,
        kills          = 0,
        special_kills  = 0,
        cash_earned    = 0,

        -- 武器栏：1=主武器，2=副武器（初始给一把白装 Glock 19 兜底）
        active_slot    = 1,
        weapons        = {
            [1] = { weapon_id = GameBalance.PLAYER.starter_weapon, mag = 15 },
            [2] = nil,
        },
        armor          = nil, -- { id, durability, max_durability }
        class_id       = nil, -- 4 大合作小队职业（assault/engineer/marksman/medic）
        class_cfg      = nil,
        has_thermal         = false, -- 图 2 热成像护目镜
        filter_left_sec     = 0,     -- 图 3 防毒面具滤芯剩余秒数
        toxic_immune_end    = 0,     -- 图 3 生化强心剂免疫截止时间
        boosters            = {},    -- 本局已购买激活的商城加强道具
        booster_count       = 0,     -- 其中占用携带上限的件数
        self_revive_charges = 0,     -- 肾上腺素强心针提供的濒死自动自救次数
        selected_throwable  = 'frag_grenade', -- 当前 B 键选中的投掷物
        skill_ready_at      = 0,     -- 角色主动技 [C] 冷却就绪时间
        skill_buff_id       = nil,   -- 当前激活的自身技能 Buff 标识
        skill_buff_until    = 0,     -- 当前激活的自身技能 Buff 截止时间
        temp_shield         = 0,     -- 防化重盾手临时护盾值
        shield_until        = 0,     -- 临时护盾截止时间
        stand_still_sec     = 0,     -- 原地站定秒数（轻重机枪架枪稳态判定）
        title_tag           = nil,   -- 荣誉称号前缀
        class_kit_granted   = false, -- 是否已发过角色开局物资
        loot_pity           = 0,     -- 连续多少箱没出高价值物（隐性保底）
        throwables     = copy_counts(GameBalance.PLAYER.starter_throwables),
        next_fire_time = 0,
        reloading      = false,
        reload_finish  = 0,

        -- 5 类弹药备弹
        ammo           = copy_counts(GameBalance.PLAYER.starter_ammo),

        -- 背包与安全箱（元素结构：{ kind = 'valuable'|'fort'|'weapon'|'consumable', id = ..., value = ..., owner_pid = ... }）
        bag_limit      = bag_slots,
        bag            = {
            { kind = 'consumable', id = 'bandage',    value = 180, owner_pid = pid },
            { kind = 'consumable', id = 'bandage',    value = 180, owner_pid = pid },
            { kind = 'fort',       id = 'wall_riot',  value = 900, owner_pid = pid },
        },
        safe_limit     = safe_slots,
        safe_box       = {},

        -- 局外存档引用
        profile        = profile,
    }

    State.players[pid] = pdata
    return pdata
end

---@param pid integer
---@return table?
function State.get_player(pid)
    return State.players[pid]
end

---@param unit Unit?
---@return table?
function State.get_player_by_unit(unit)
    if not unit then
        return nil
    end
    for _, pdata in y3.util.sortPairs(State.players) do
        if pdata.hero == unit then
            return pdata
        end
    end
    return nil
end

---获取所有仍在本局活跃（存活且未撤离）的玩家列表
---@return table[]
function State.get_active_players()
    local list = {}
    for _, pdata in y3.util.sortPairs(State.players) do
        if pdata.alive and not pdata.extracted and pdata.hero and pdata.hero:is_alive() then
            list[#list + 1] = pdata
        end
    end
    return list
end

---获取友军玩家列表（1~4 号人类）
---@return Player[]
function State.get_human_players()
    local list = {}
    local all = y3.player_group.get_all_players():pick()
    for _, p in ipairs(all) do
        local pid = p:get_id()
        if p:get_controller() == y3.const.RoleType.USER and p:get_state() == y3.const.RoleStatus.PLAYING
            and pid >= EditorIDs.players.min_human_id and pid <= EditorIDs.players.max_human_id then
            list[#list + 1] = p
        end
    end
    return list
end

---根据单位获取敌对 AI 玩家对象
---@return Player
function State.get_zombie_ai_player()
    return y3.player.get_by_id(EditorIDs.players.zombie_ai_id)
end

---统计当前在场存活丧尸数量
---@return integer
function State.count_alive_zombies()
    local n = 0
    for uid, zdata in y3.util.sortPairs(State.zombies) do
        if zdata.unit and zdata.unit:is_alive() then
            n = n + 1
        else
            State.zombies[uid] = nil
        end
    end
    return n
end

function State.deadline()
    local rules = State.current_map_cfg and State.current_map_cfg.rules
    return State.game_mode_cfg.override_end or (rules and rules.deadline_sec) or 2400
end

---各词缀在某一项上的乘积，没有词缀时为 1
---@param field string
---@return number
function State.mutator_mult(field)
    local m = 1.0
    for id in y3.util.sortPairs(State.active_mutators) do
        m = m * (ModesAndPerks.MUTATORS[id][field] or 1)
    end
    return m
end

---各词缀在某一项上的总和
---@param field string
---@return number
function State.mutator_sum(field)
    local total = 0
    for id in y3.util.sortPairs(State.active_mutators) do
        total = total + (ModesAndPerks.MUTATORS[id][field] or 0)
    end
    return total
end

---某点是否被一座工事的作用范围覆盖
---@param point Point
---@param field string 工事配置里声明范围的字段，如 light_radius / buff_radius
---@return table? fort_cfg
function State.fort_covering(point, field)
    for _, fdata in y3.util.sortPairs(State.fortifications) do
        local radius = fdata.cfg[field]
        if radius and fdata.unit:is_alive() and fdata.point:get_distance_with(point) <= radius then
            return fdata.cfg
        end
    end
    return nil
end

function State.ready(p)
    return p and not p.offline and not p.left and p.alive and not p.downed and not p.extracted and p.hero and p.hero:is_alive()
        and not State.ended
end

-- 呼救读条完成才锁定，不改动其他对局复用的战区配置。
function State.open_exits()
    local ext = State.extraction
    if ext.active and ext.point_cfg then return {ext.point_cfg.id} end
    return State.current_map_cfg.extraction_ids
end

-- 唯一本体玩法不再使用旧版现金与仓库系统
function State.uses_cash()
    return false
end

function State.award_cash(p, amount)
    if State.uses_cash() then p.cash_earned = p.cash_earned + amount end
end

return State
