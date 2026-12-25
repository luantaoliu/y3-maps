--[[
    威胁配乐状态机：寂静 → 淡入 → 持续 → 冷却 → 淡出 → 寂静
    ================================================================
    其他系统只负责上报「哪种威胁正在发生」，是否放音乐由这里统一判断。
      Soundscape.raise('vault', 15)   密室警报，15 秒后自动失效
      Soundscape.hold('extraction')   持续威胁，直到 release
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Cfg       = require(ROOT .. 'configs.soundscape')
local State     = require(ROOT .. 'scripts.core.state')
local FxManager = require(ROOT .. 'scripts.core.fx_manager')

local Soundscape = {
    active  = false,   -- 当前是否处于威胁段落（未绑定音频时逻辑照常推进）
}

local SLOT = 'threat_music'
local FOREVER = 1000000

local threats = {}     -- 威胁名 -> 失效时间
local calm_since = nil

local function now()
    return y3.game.current_game_run_time()
end

---@param name string
---@param seconds number
function Soundscape.raise(name, seconds)
    threats[name] = math.max(threats[name] or 0, now() + seconds)
end

---@param name string
function Soundscape.hold(name)
    threats[name] = FOREVER
end

---@param name string
function Soundscape.release(name)
    threats[name] = nil
end

---@return boolean
function Soundscape.is_threatened()
    local t = now()
    for name, expire in y3.util.sortPairs(threats) do
        if t < expire then
            return true
        end
        threats[name] = nil
    end
    return false
end

---每秒由威胁导演调用
function Soundscape.update()
    if Soundscape.is_threatened() then
        calm_since = nil
        if not Soundscape.active then
            Soundscape.active = true
            local profile = Cfg.profiles[State.current_map_cfg.music_profile]
            FxManager.start_loop(SLOT, profile.track, {
                fade_in = Cfg.fade_in, fade_out = Cfg.fade_out, volume = profile.volume,
            })
        end
        return
    end
    if not Soundscape.active then
        return
    end
    calm_since = calm_since or now()
    if now() - calm_since >= Cfg.calm_seconds then
        Soundscape.active = false
        calm_since = nil
        FxManager.stop_loop(SLOT, false)
    end
end

function Soundscape.reset()
    threats = {}
    calm_since = nil
    Soundscape.active = false
    FxManager.stop_loop(SLOT, true)
end

return Soundscape
