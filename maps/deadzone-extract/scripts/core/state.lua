--[[
    全局对局状态中心（Single Source of Truth）
    ================================================================
    统一管理 1~4 名幸存者状态、武器槽、弹药、背包、安全箱、
    在场丧尸、已部署工事、时间阶段与撤离状态。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local EditorIDs     = require(ROOT .. 'configs.editor_ids')
local MapsRoster    = require(ROOT .. 'configs.maps_roster')
local ModesAndPerks = require(ROOT .. 'configs.modes_and_perks')

---@class DeadzoneState
local State = {
    started            = false,
    ended              = false,
    elapsed_sec        = 0,
    phase              = 'day', -- 'day' | 'dusk' | 'night' | 'failed'
    human_count        = 1,

    -- 热门模式、N1~N5 难度阶梯与随机战区词缀
    game_mode_id       = 'standard', -- 'standard' | 'blitz' | 'endless_hold'
    game_mode_cfg      = ModesAndPerks.MODES.standard,
    difficulty_level   = 2,          -- N1 ~ N5（默认 N2 标准）
    difficulty_cfg     = ModesAndPerks.DIFFICULTIES[2],
    active_mutators    = {},         -- { blood_moon = true, ... }

    -- 多地图战区状态（默认图 1：郊区隔离带，支持切图 2/图 3 解锁与规则差异）
    current_map_id     = 1,
    current_map_cfg    = MapsRoster.get(1),
    power_unlocked     = false, -- 图 3 研究所专属：通电/斩首后解锁撤离信号权限
    power_switches_on  = 0,     -- 图 2 地铁专属：已合闸配电箱数
    power_switches_req = 0,     -- 图 2 地铁专属：所需合闸配电箱数
    street_heat        = 0,     -- 街区声音警戒度（0~100，满 100 触发巡逻尸潮）
    active_smokes      = {},    -- 场上活跃烟雾弹掩护区列表
    active_toxic_pools = {},    -- 【生化自爆词缀】自爆胖子遗留的剧毒血池
    squad_focus        = nil,   -- { unit, expire_at, bonus } 全队共享集火标记
    weakpoint_target   = nil,   -- { unit, expire_at, bonus } 神枪手激光弱点标定
    endless_site_id    = 1,     -- 无尽模式可选阵地（1~4）
    current_bgm        = nil,   -- 当前动态 BGM 轨道键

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
        busy_until     = 0,  -- 搜箱/布防/急救读条期间不可开火
        busy_action    = nil,
        kills          = 0,
        special_kills  = 0,
        cash_earned    = 0,

        -- 武器栏：1=主武器，2=副武器（初始给一把白装 Glock 19 兜底）
        active_slot    = 1,
        weapons        = {
            [1] = { weapon_id = 'glock19', mag = 15 },
            [2] = nil,
        },
        armor          = nil, -- { id, durability, max_durability }
        class_id       = nil, -- 4 大合作小队职业（assault/engineer/marksman/medic）
        class_cfg      = nil,
        has_thermal         = false, -- 图 2 热成像护目镜
        filter_left_sec     = 0,     -- 图 3 防毒面具滤芯剩余秒数
        toxic_immune_end    = 0,     -- 图 3 生化强心剂免疫截止时间
        boosters            = {},    -- 本局已购买激活的商城加强道具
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
        throwables     = {
            frag_grenade  = 1,
            flashbang     = 1,
            smoke_grenade = 0,
            molotov       = 0,
        },
        next_fire_time = 0,
        reloading      = false,
        reload_finish  = 0,

        -- 5 类弹药备弹
        ammo           = {
            pistol_smg   = 120,
            rifle_556    = 60,
            rifle_762    = 0,
            shotgun_12g  = 0,
            sniper_heavy = 0,
        },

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

function State.ready(p)
    return p and p.alive and not p.downed and not p.extracted and p.hero and p.hero:is_alive()
        and not State.ended
end

return State
