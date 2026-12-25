--[[
    空中支援
    ================================================================
    次数由全队共用（State.air_strikes），来源：通讯支点接入、激光信标、军用空投。
    打击效果由 configs/world_laws.lua 的 burst 决定：白磷点燃油滩、机炮声引来尸群，
    都是世界法则的自然结果。
      pattern = 'line'     沿呼叫者 → 目标方向依次落弹
      pattern = 'scatter'  以目标为圆心散布
]]

return {
    range         = 1800,   -- 目标点离呼叫者的最远距离
    call_cooldown = 8,

    hub = {
        landmark = 'comms_hub', reach = 380,
        seconds  = 6, noise = 1700, grant = 1,
        uses     = 2, cooldown = 180,
        ambush   = { walker = 8, runner = 5 },
    },

    ORDER = { 'strafe', 'phosphorus' },
    LIST = {
        strafe = {
            name = 'A-10 机炮扫射', key = 'J', burst = 'strafe_round', pattern = 'line',
            delay = 2.4, rounds = 9, spacing = 165, interval = 0.08, warn_sfx = 'a10_dive',
        },
        phosphorus = {
            name = '白磷覆盖', key = 'L', burst = 'phosphorus', pattern = 'scatter',
            delay = 3.0, rounds = 5, spread = 330, interval = 0.30, warn_sfx = 'phosphorus_drop',
        },
    },
}
