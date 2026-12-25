--[[
    留白式动态配乐
    ================================================================
    平时一律不放音乐。只有真正来怪时才淡入一层压低音量的低频脉冲，
    脱战数秒后淡出归于寂静。
]]

return {
    fade_in       = 4.0,
    fade_out      = 6.0,
    calm_seconds  = 6.0,   -- 威胁全部解除后，再等这么久才淡出
    chase_radius  = 950,   -- 离玩家多近算「正在追击」
    chase_enter   = 9,     -- 追击数达到此值视为尸潮压境
    chase_leave   = 4,     -- 降到此值以下才算解除，避免在临界点反复开关
    boss_weight   = 6,     -- 一只 Boss 抵几只普通感染者
    heat_enter    = 90,

    -- 每座城市一条独立音轨
    profiles = {
        coastal = { track = 'threat_coastal', volume = 38 },
        harbor  = { track = 'threat_harbor',  volume = 34 },
        winter  = { track = 'threat_winter',  volume = 30 },
    },
}
