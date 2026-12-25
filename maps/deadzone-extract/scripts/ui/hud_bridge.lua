--[[
    HUD 展示、全局播报与 3D 音效/特效安全封装（v1.4 全量字段版）
    ================================================================
    特点：
    1. 在尚未搭建 Y3 UI 面板时，自动退化为玩家消息播报，保证首日联调可见。
    2. 音频与粒子特效全部通过 editor_ids.lua 查表，ID 为 0 时安全跳过，绝不报错。
    3. 补全护甲、街区警戒度、当前投掷物、角色主动技 [C] 冷却、战区机制与背包估值刷新。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local EditorIDs          = require(ROOT .. 'configs.editor_ids')
local Rarity             = require(ROOT .. 'configs.rarity')
local Weapons            = require(ROOT .. 'configs.weapons')
local ArmorAndThrowables = require(ROOT .. 'configs.armor_and_throwables')
local MetaUnlocks        = require(ROOT .. 'configs.meta_unlocks')
local State              = require(ROOT .. 'scripts.core.state')
local FxManager          = require(ROOT .. 'scripts.core.fx_manager')

local HudBridge = {}

---获取带荣誉称号前缀的玩家显示名（如 【鎏金指挥官】玩家名）
---@param pdata table
---@return string
function HudBridge.display_name(pdata)
    if not pdata or not pdata.player then
        return '幸存者'
    end
    local name = pdata.player:get_name() or ('P' .. tostring(pdata.player_id or 1))
    local tag = pdata.title_tag or (pdata.profile and pdata.profile.title_tag)
    if tag and tag ~= '' then
        return tag .. name
    end
    return name
end

---向单个玩家发送彩色提示
---@param player Player
---@param msg string
function HudBridge.notify(player, msg)
    if player then
        player:display_message(msg, false)
    end
end

---向全队人类玩家广播消息
---@param msg string
function HudBridge.broadcast(msg)
    for _, pdata in y3.util.sortPairs(State.players) do
        if pdata.player then
            pdata.player:display_message(msg, false)
        end
    end
    log.info('[Deadzone] ' .. msg)
end

---安全播放 2D 提示音效（委托给 FxManager 统一管理）
---@param sfx_name string
---@param player Player? 为 nil 时向全队播放
function HudBridge.play_sfx_2d(sfx_name, player)
    FxManager.play_2d(sfx_name, player)
end

---安全播放 3D 空间枪声/爆炸音效（委托给 FxManager 带分源高射速智能节流）
---@param sfx_name string
---@param point Point
---@param force boolean?
---@param source_key string|integer?
function HudBridge.play_sfx_3d(sfx_name, point, force, source_key)
    FxManager.play_3d(sfx_name, point, force, source_key)
end

---切换场景动态 BGM
---@param bgm_key string
function HudBridge.set_bgm(bgm_key)
    FxManager.set_bgm(bgm_key)
end

---安全创建粒子特效（委托给 FxManager 带尸潮并发预算控制）
---@param vfx_name string
---@param target Point|Unit
---@param opts table? { angle, scale, time, height, socket, minor }
function HudBridge.spawn_vfx(vfx_name, target, opts)
    return FxManager.spawn_vfx(vfx_name, target, opts)
end

---安全尝试更新 Y3 UI 文本控件（若编辑器里尚未建好对应节点则静默忽略）
local function try_set_ui_text(player, ui_path, text)
    if not ui_path or ui_path == '' then
        return
    end
    local ok, ui = pcall(y3.ui.get_ui, player, ui_path)
    if ok and ui then
        pcall(function()
            ui:set_text(text)
        end)
    end
end

---格式化 mm:ss 时间
---@param sec number
---@return string
function HudBridge.format_time(sec)
    local s = math.max(0, math.floor(sec))
    local m = math.floor(s / 60)
    local r = s % 60
    return string.format('%02d:%02d', m, r)
end

---轻量估算背包与安全箱估值（避免与 inventory_system 循环依赖）
local function calc_hud_values(pdata)
    local total, safe = 0, 0
    for _, item in ipairs(pdata.bag or {}) do
        total = total + (item.value or 0)
    end
    for _, item in ipairs(pdata.safe_box or {}) do
        local v = item.value or 0
        total = total + v
        safe = safe + v
    end
    for slot = 1, 2 do
        local sw = pdata.weapons and pdata.weapons[slot]
        if sw and not sw.loan then
            local wcfg = Weapons.get(sw.weapon_id)
            if wcfg then total = total + (wcfg.value or 0) end
        end
    end
    return total, safe
end

---刷新指定玩家的 HUD 全量文本（定时器每秒调用）
---@param pdata table
function HudBridge.refresh_player_hud(pdata)
    if not pdata or not pdata.player then
        return
    end
    local player = pdata.player
    local now = y3.game.current_game_run_time()

    -- 1. 时间与阶段
    local phase_cn = ({
        day    = '白天',
        dusk   = '黄昏',
        night  = '深夜暴走',
        failed = '城陷',
    })[State.phase] or '白天'
    local time_str = string.format('%s | %s', HudBridge.format_time(State.elapsed_sec), phase_cn)
    if State.game_mode_id ~= 'endless_hold' then
        time_str = time_str .. ' · 城陷 ' .. HudBridge.format_time(math.max(0, State.deadline() - State.elapsed_sec))
    end
    try_set_ui_text(player, EditorIDs.ui.txt_time_phase, time_str)

    -- 2. 当前枪械与品质色
    local slot_data = pdata.weapons[pdata.active_slot]
    if slot_data then
        local wcfg = Weapons.get(slot_data.weapon_id)
        if wcfg then
            local gun_str = (pdata.hold_fire and '[停火]' or '') .. (pdata.sneaking and '[潜行]' or '') .. Rarity.format(wcfg.rarity, wcfg.cn_name)
            local reserve = pdata.ammo[wcfg.ammo_type] or 0
            local ammo_str = pdata.reloading
                and '换弹中...'
                or string.format('%d / %d  (备弹 %d)', slot_data.mag, wcfg.mag_size, reserve)
            try_set_ui_text(player, EditorIDs.ui.txt_weapon_info, gun_str)
            try_set_ui_text(player, EditorIDs.ui.txt_ammo_info, ammo_str)
        end
    end

    -- 3. 撤离状态
    local ext = State.extraction
    if ext.active and ext.point_cfg then
        local st_map = {
            prep     = '布防倒计时',
            hold     = ext.paused and '返回阵地' or ext.votes and 'Y加守 / N撤离' or (ext.extra > 0 and '加守' or '死守尸潮'),
            boarding = '救援已到·进入圈内',
        }
        local ext_str = string.format('%s: %ds', st_map[ext.stage] or '', math.ceil(ext.stage_left_sec))
        try_set_ui_text(player, EditorIDs.ui.txt_extract_info, ext_str)
    else
        try_set_ui_text(player, EditorIDs.ui.txt_extract_info, '探索中（可自选撤离点呼救）')
    end

    -- 4. 街区警戒度与地图专属机制
    local heat = math.floor(State.street_heat or 0)
    try_set_ui_text(player, EditorIDs.ui.txt_heat_info, string.format('警戒度 %d%%', heat))
    local mech_str = ''
    if State.current_map_id == 2 and (State.power_switches_req or 0) > 0 then
        mech_str = string.format('地铁供电 %d/%d', State.power_switches_on or 0, State.power_switches_req)
    elseif State.current_map_id == 3 then
        local filt = math.floor(pdata.filter_left_sec or 0)
        mech_str = (now < (pdata.toxic_immune_end or 0))
            and string.format('抗毒免疫 %ds', math.ceil(pdata.toxic_immune_end - now))
            or string.format('防毒滤芯 %ds', filt)
    end
    try_set_ui_text(player, EditorIDs.ui.txt_map_mechanic, mech_str)

    -- 5. 护甲耐久与背包估值
    if pdata.armor then
        local acfg = ArmorAndThrowables.get_armor(pdata.armor.id)
        try_set_ui_text(player, EditorIDs.ui.txt_armor_info, string.format(
            '%s %d/%d',
            acfg and acfg.name or pdata.armor.id,
            math.floor(pdata.armor.durability or 0),
            math.floor(pdata.armor.max_durability or 0)
        ))
    else
        try_set_ui_text(player, EditorIDs.ui.txt_armor_info, '无护甲')
    end
    local total_val, safe_val = calc_hud_values(pdata)
    try_set_ui_text(player, EditorIDs.ui.txt_bag_value, string.format(
        '估值 $%d（保底 $%d）| 包 %d/%d',
        total_val, safe_val, #(pdata.bag or {}), pdata.bag_limit or 8
    ))

    -- 6. 当前投掷物与角色主动技 [C]
    local sel_throw = pdata.selected_throwable or 'frag_grenade'
    local tcfg = ArmorAndThrowables.get_throwable(sel_throw)
    local tcnt = (pdata.throwables and pdata.throwables[sel_throw]) or 0
    try_set_ui_text(player, EditorIDs.ui.txt_throwable_info, string.format(
        '[V]%s ×%d ([B]切换)', tcfg and tcfg.name or sel_throw, tcnt
    ))
    local ccfg = MetaUnlocks.get_character(pdata.class_id or 'assault')
    local sk = ccfg and ccfg.skill
    if sk then
        local cd_left = math.max(0, math.ceil((pdata.skill_ready_at or 0) - now))
        try_set_ui_text(player, EditorIDs.ui.txt_skill_info, cd_left > 0
            and string.format('[C]%s (%ds)', sk.name, cd_left)
            or string.format('[C]%s (就绪)', sk.name))
    end
    try_set_ui_text(player, EditorIDs.ui.txt_title_badge, HudBridge.display_name(pdata))
end

return HudBridge
