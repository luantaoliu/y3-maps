--[[
    高性能音画管线、分源节流与动态 BGM 状态机（FX Manager v1.4）
    ================================================================
    专门针对《死城撤离》的“26 把枪差异化音效特效 + 300 尸潮同屏”打造：
    1. 3D 枪声分源 + 分枪型节流：不同玩家/炮台同时开火互不吞音，
       单源高射速冲锋枪/轻重机枪/加特林/火神自动防爆音；重狙/霰弹/榴弹 0 延迟绝不漏播。
    2. 非关键粒子（血雾/抛壳/火花）实行每秒预算控制，优先保住枪口火光、爆炸、
       撤离红烟和大红光柱，避免 4 人+炮台齐射时掉帧。
    3. 动态场景 BGM 状态机：按白天/黄昏/深夜/撤离高潮/暴君 Boss 战自动切换循环轨。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local EditorIDs   = require(ROOT .. 'configs.editor_ids')
local GameBalance = require(ROOT .. 'configs.game_balance')
local State       = require(ROOT .. 'scripts.core.state')

local FxManager = {}

---@type table<string, number> throttle_key -> 上次播放游戏逻辑时间
local last_sfx_time = {}
local minor_vfx_window_sec = -1
local minor_vfx_used = 0
local current_bgm_key = nil
---@type table<integer, Sound> pid -> 当前循环播放中的 BGM 句柄
local active_bgm_handles = {}

local function get_now()
    return y3.game.current_game_run_time()
end

---播放 3D 空间音效（自带分源高射速智能节流，ID 为 0 时安全跳过）
---@param sfx_name string
---@param point Point
---@param force boolean? 强制播放（重要事件如爆炸/尖叫/信号弹/重狙）
---@param source_key string|integer? 发声源标识（如玩家 ID 或炮台单位 ID，避免多人同枪互吞）
function FxManager.play_3d(sfx_name, point, force, source_key)
    local audio_id = EditorIDs.sfx[sfx_name]
    if not audio_id or audio_id <= 0 or not point then
        return
    end
    local now = get_now()
    local tkey = source_key and (sfx_name .. '#' .. tostring(source_key)) or sfx_name
    if not force then
        local min_iv = GameBalance.FX_THROTTLE.min_sfx_interval_by_key[sfx_name]
        if min_iv == nil then
            min_iv = GameBalance.FX_THROTTLE.min_sfx_interval_default
        end
        if min_iv > 0 and (now - (last_sfx_time[tkey] or -99)) < min_iv then
            return
        end
    end
    last_sfx_time[tkey] = now

    for _, pdata in y3.util.sortPairs(State.players) do
        if pdata.player then
            y3.sound.play_3d(pdata.player, audio_id, point, { ensure = false })
        end
    end
end

---播放 2D 全局/个人提示音效
---@param sfx_name string
---@param player Player? 为 nil 时向全队播放
function FxManager.play_2d(sfx_name, player)
    local audio_id = EditorIDs.sfx[sfx_name]
    if not audio_id or audio_id <= 0 then
        return
    end
    if player then
        y3.sound.play(player, audio_id)
    else
        for _, pdata in y3.util.sortPairs(State.players) do
            if pdata.player then
                y3.sound.play(pdata.player, audio_id)
            end
        end
    end
end

---切换全局动态场景 BGM（bgm_day / bgm_dusk / bgm_night / bgm_extraction / bgm_boss）
---@param bgm_key string
function FxManager.set_bgm(bgm_key)
    if not bgm_key or current_bgm_key == bgm_key then
        return
    end
    current_bgm_key = bgm_key
    State.current_bgm = bgm_key

    -- 先安全停止旧 BGM 句柄
    for pid, handle in y3.util.sortPairs(active_bgm_handles) do
        if handle and handle.stop then
            pcall(function() handle:stop() end)
        end
        active_bgm_handles[pid] = nil
    end

    local audio_id = EditorIDs.sfx[bgm_key]
    if not audio_id or audio_id <= 0 then
        return
    end

    for pid, pdata in y3.util.sortPairs(State.players) do
        if pdata.player then
            local ok, handle = pcall(y3.sound.play, pdata.player, audio_id, { loop = true })
            if ok and handle then
                active_bgm_handles[pid] = handle
            end
        end
    end
end

---创建粒子特效（区分重要特效与次要高频粒子，防止尸潮掉帧）
---@param vfx_name string
---@param target Point|Unit
---@param opts table? { angle, scale, time, height, socket, minor }
function FxManager.spawn_vfx(vfx_name, target, opts)
    local sfx_id = EditorIDs.vfx[vfx_name]
    if not sfx_id or sfx_id <= 0 or not target then
        return nil
    end
    opts = opts or {}

    if opts.minor then
        local sec = math.floor(get_now())
        if sec ~= minor_vfx_window_sec then
            minor_vfx_window_sec = sec
            minor_vfx_used = 0
        end
        if minor_vfx_used >= (GameBalance.FX_THROTTLE.max_minor_vfx_per_sec or 28) then
            return nil
        end
        minor_vfx_used = minor_vfx_used + 1
    end

    return y3.particle.create({
        type   = sfx_id,
        target = target,
        angle  = opts.angle or 0,
        scale  = opts.scale or 1.0,
        time   = opts.time or 0.6,
        height = opts.height,
        socket = opts.socket,
    })
end

return FxManager
