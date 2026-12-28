--[[
    音画管线：分源节流、粒子预算、循环音效句柄
    ================================================================
    1. 3D 音效按「音效 + 声源」节流：不同玩家互不吞音，单源高射速自动防爆音。
    2. 次要粒子（血雾/抛壳/火花）每秒限量，保证枪口焰、爆炸、信号烟不掉。
    3. 所有循环音都走 start_loop / stop_loop，句柄集中管理，停止时淡出。
       配乐的开关时机由 soundscape.lua 决定，这里不做判断。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local GameBalance = require(ROOT .. 'configs.game_balance')
local State       = require(ROOT .. 'scripts.core.state')
local Assets      = require(ROOT .. 'scripts.core.assets')
local FxLights    = require(ROOT .. 'scripts.core.fx_lights')

local FxManager = {}

local last_sfx_time = {}
local minor_vfx_window_sec = -1
local minor_vfx_used = 0

---循环音槽位：slot -> { { player, handle }, ... }
local loops = {}

local function get_now()
    return y3.game.current_game_run_time()
end

---播放 3D 空间音效
---@param sfx_name string?
---@param point Point
---@param force boolean? 为 true 时无视节流（爆炸/关键事件）
---@param source_key string|integer? 声源标识（玩家 ID 或炮台单位 ID），隔离多源节流
function FxManager.play_3d(sfx_name, point, force, source_key)
    local audio_id = Assets.id('sfx', sfx_name)
    if not audio_id or not point then
        return
    end
    local now = get_now()
    local tkey = source_key and (sfx_name .. '#' .. tostring(source_key)) or sfx_name
    if not force then
        local min_iv = GameBalance.FX_THROTTLE.min_sfx_interval_by_key[sfx_name]
            or GameBalance.FX_THROTTLE.min_sfx_interval_default
        if min_iv > 0 and (now - (last_sfx_time[tkey] or -99)) < min_iv then
            return
        end
    end
    last_sfx_time[tkey] = now
    for _, pdata in y3.util.sortPairs(State.players) do
        y3.sound.play_3d(pdata.player, audio_id, point, { ensure = false })
    end
end

---播放 2D 提示音效
---@param sfx_name string?
---@param player Player? nil 时向全队播放
function FxManager.play_2d(sfx_name, player)
    local audio_id = Assets.id('sfx', sfx_name)
    if not audio_id then
        return
    end
    if player then
        y3.sound.play(player, audio_id)
        return
    end
    for _, pdata in y3.util.sortPairs(State.players) do
        y3.sound.play(pdata.player, audio_id)
    end
end

---开始一段循环音。同一槽位重复调用不会叠音。
---@param slot string
---@param sfx_name string?
---@param opts table? { fade_in, fade_out, volume, point }
---@return boolean playing 资源未绑定时返回 false
function FxManager.start_loop(slot, sfx_name, opts)
    if loops[slot] then
        return true
    end
    local audio_id = Assets.id('sfx', sfx_name)
    if not audio_id then
        return false
    end
    opts = opts or {}
    local entry = {}
    local play_opts = { loop = true, fade_in = opts.fade_in or 0, fade_out = opts.fade_out or 0 }
    for _, pdata in y3.util.sortPairs(State.players) do
        local handle
        if opts.point then
            handle = y3.sound.play_3d(pdata.player, audio_id, opts.point, play_opts)
        else
            handle = y3.sound.play(pdata.player, audio_id, play_opts)
        end
        if handle then
            if opts.volume then
                handle:set_volume(pdata.player, opts.volume)
            end
            entry[#entry + 1] = { player = pdata.player, handle = handle }
        end
    end
    loops[slot] = entry
    return true
end

---停止循环音，默认按播放时给的 fade_out 淡出
---@param slot string
---@param immediately boolean?
function FxManager.stop_loop(slot, immediately)
    local entry = loops[slot]
    if not entry then
        return
    end
    loops[slot] = nil
    for _, item in ipairs(entry) do
        item.handle:stop(item.player, immediately or false)
    end
end

---对局结束时收尾
function FxManager.stop_all_loops()
    local slots = {}
    for slot in y3.util.sortPairs(loops) do
        slots[#slots + 1] = slot
    end
    for _, slot in ipairs(slots) do
        FxManager.stop_loop(slot, false)
    end
end

---创建特效：粒子加一层代码灯光，两层可以分别开关（见 configs/asset_sources.lua）
---@param vfx_name string?
---@param target Point|Unit
---@param opts table? { angle, scale, time, height, minor, socket }  socket 为 configs/editor_ids.lua 中 sockets 的语义键
---@return { remove: fun(self) }? 粒子、灯光或两者的句柄
function FxManager.spawn_vfx(vfx_name, target, opts)
    if not vfx_name or not target then
        return nil
    end
    opts = opts or {}
    if opts.minor then
        local sec = math.floor(get_now())
        if sec ~= minor_vfx_window_sec then
            minor_vfx_window_sec = sec
            minor_vfx_used = 0
        end
        if minor_vfx_used >= GameBalance.FX_THROTTLE.max_minor_vfx_per_sec then
            return nil
        end
        minor_vfx_used = minor_vfx_used + 1
    end

    local light = FxLights.spawn(vfx_name, target, opts)
    local vfx_id = Assets.id('vfx', vfx_name)
    if not vfx_id then
        return light
    end
    local socket = opts.socket and Assets.socket(opts.socket)
    local height = opts.height
    if socket and not socket.socket and target.type == 'unit' then
        -- 模型没有这个挂点：在单位前方按偏移生成
        local rad = math.rad(opts.angle or target:get_facing() or 0)
        local p = target:get_point()
        target = y3.point.create(p:get_x() + math.cos(rad) * socket.forward, p:get_y() + math.sin(rad) * socket.forward, 0)
        height = height or socket.height
    end
    local particle = y3.particle.create({
        type   = vfx_id,
        target = target,
        angle  = opts.angle or 0,
        scale  = opts.scale or 1.0,
        time   = opts.time or 0.6,
        height = height,
        socket = socket and socket.socket or nil,
    })
    if not light or not particle then
        return particle or light
    end
    return { remove = function()
        light:remove()
        particle:remove()
    end }
end

return FxManager
