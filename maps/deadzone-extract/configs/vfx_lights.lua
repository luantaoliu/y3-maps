--[[
    代码灯光：不依赖任何美术资源的特效层
    ================================================================
    枪口闪光、爆炸、火海、电弧、警报灯都由点光源现算，叠在粒子特效上，
    没有粒子时也能单独撑住画面。键名与 editor_ids.vfx 相同。

      color  0~1 的红绿蓝     range  照亮半径（与坐标同一口径）
      power  亮度，以引擎新建点光源的默认亮度为 1
      time   秒，不写则跟随特效自身时长
      curve  flash 一闪即灭  fade 缓缓熄灭  flicker 火光跳动  pulse 呼吸
             strobe 双闪     hold 恒亮
]]

local FIRE, HOT   = { 1.0, 0.48, 0.14 }, { 1.0, 0.78, 0.42 }
local RED, BLUE   = { 1.0, 0.12, 0.08 }, { 0.30, 0.62, 1.0 }
local GREEN, ACID = { 0.30, 1.0, 0.45 }, { 0.62, 1.0, 0.16 }
local ICE, WHITE  = { 0.62, 0.90, 1.0 }, { 1.0, 1.0, 1.0 }

return {
    budget     = 28,    -- 同时亮着的灯上限，超出后先放弃次要的
    minor_room = 10,    -- 次要特效至少给重要特效留出这么多盏
    tick       = 0.05,  -- 亮度刷新间隔
    repeat_gap = 0.07,  -- 同一个目标同一种闪光的最小间隔，加特林也不会刷爆

    LIST = {
        -- 枪口
        muzzle_pistol     = { color = HOT, range = 420, power = 1.4, time = 0.08, curve = 'flash' },
        muzzle_smg        = { color = HOT, range = 440, power = 1.4, time = 0.07, curve = 'flash' },
        muzzle_rifle      = { color = HOT, range = 560, power = 1.9, time = 0.08, curve = 'flash' },
        muzzle_lmg        = { color = HOT, range = 620, power = 2.1, time = 0.09, curve = 'flash' },
        muzzle_shotgun    = { color = FIRE, range = 680, power = 2.6, time = 0.11, curve = 'flash' },
        muzzle_sniper     = { color = HOT, range = 820, power = 3.0, time = 0.13, curve = 'flash' },
        vfx_flamer_cone   = { color = FIRE, range = 620, power = 1.8, time = 0.22, curve = 'flicker' },

        -- 爆炸
        explosion_frag     = { color = FIRE, range = 1100, power = 4.0, time = 0.45, curve = 'fade' },
        explosion_claymore = { color = FIRE, range = 950, power = 3.6, time = 0.35, curve = 'fade' },
        explosion_boomer   = { color = ACID, range = 800, power = 2.6, time = 0.45, curve = 'fade' },
        vfx_fuel_blast     = { color = FIRE, range = 1400, power = 4.6, time = 0.80, curve = 'fade' },
        vfx_gas_blast      = { color = HOT, range = 1900, power = 6.0, time = 0.90, curve = 'fade' },
        vfx_breach         = { color = HOT, range = 1200, power = 4.0, time = 0.40, curve = 'fade' },
        vfx_a10_impact     = { color = HOT, range = 900, power = 3.4, time = 0.18, curve = 'flash' },
        vfx_flashbang      = { color = WHITE, range = 1600, power = 8.0, time = 0.55, curve = 'fade' },
        vfx_cryo_burst     = { color = ICE, range = 800, power = 2.4, time = 0.60, curve = 'fade' },
        vfx_emp_pulse      = { color = BLUE, range = 1000, power = 3.0, time = 0.50, curve = 'fade' },

        -- 持续
        vfx_fire_pool    = { color = FIRE, range = 620, power = 1.9, curve = 'flicker' },
        vfx_phosphorus   = { color = WHITE, range = 760, power = 3.0, curve = 'flicker' },
        vfx_burning      = { color = FIRE, range = 300, power = 1.1, curve = 'flicker', follow = true },
        vfx_electrified  = { color = BLUE, range = 300, power = 1.5, curve = 'flicker', follow = true },
        vfx_arc          = { color = BLUE, range = 480, power = 2.2, time = 0.22, curve = 'flicker' },
        vfx_acid_pool    = { color = ACID, range = 360, power = 0.8, curve = 'pulse' },
        vfx_toxic_fog    = { color = GREEN, range = 700, power = 0.8, curve = 'pulse' },
        vfx_decoy_spark  = { color = HOT, range = 420, power = 1.8, curve = 'flicker' },

        -- 信号与标记
        flare_red_smoke  = { color = RED, range = 1200, power = 2.4, curve = 'flicker' },
        vfx_flare_blue   = { color = BLUE, range = 1200, power = 2.4, curve = 'flicker' },
        loot_red_beam    = { color = RED, range = 760, power = 2.6, curve = 'pulse' },
        downed_marker    = { color = RED, range = 420, power = 1.4, curve = 'pulse' },
        vfx_alarm_flash  = { color = RED, range = 760, power = 2.4, curve = 'strobe' },
        vfx_focus_mark   = { color = RED, range = 260, power = 1.2, curve = 'pulse', follow = true },
        vfx_heal_aura    = { color = GREEN, range = 560, power = 1.6, curve = 'fade' },
        vfx_taunt_shield = { color = BLUE, range = 460, power = 1.6, curve = 'pulse', follow = true },
        scream_wave      = { color = { 0.85, 0.30, 1.0 }, range = 620, power = 1.6, curve = 'fade' },
    },
}
