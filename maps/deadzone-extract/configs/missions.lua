--[[
    每日任务与成就
    ================================================================
    counter 是累计计数的名字，局内由 scripts/meta/missions.lua 记账，撤不撤离都算数（extracts、cargo、cash 除外）。
    每天从 daily 里抽 daily_count 条，所有人当天抽到的相同。成就按 tiers 逐档领取。
]]

return {
    counters = {
        kills = '击杀感染者', specials = '击杀特感', bosses = '击杀暴君', crates = '搜索物资箱', forts = '部署工事',
        safehouses = '抵达安全屋', gates = '打开警报捷径', rushes = '守住尸潮', raids = '完成行动', extracts = '成功撤离',
        cargo = '带出特殊货物', cash = '撤离变现金额',
    },

    daily_count = 3,
    daily = {
        { id = 'd_kills',    name = '清理街区',   counter = 'kills',      need = 120,   cash = 1500, exp = 60 },
        { id = 'd_specials', name = '猎杀特感',   counter = 'specials',   need = 6,     cash = 1800, exp = 70 },
        { id = 'd_crates',   name = '搜刮物资',   counter = 'crates',     need = 15,    cash = 1400, exp = 50 },
        { id = 'd_forts',    name = '阵地工程',   counter = 'forts',      need = 6,     cash = 1300, exp = 50 },
        { id = 'd_safe',     name = '中途休整',   counter = 'safehouses', need = 3,     cash = 1600, exp = 60 },
        { id = 'd_gates',    name = '抄近路',     counter = 'gates',      need = 2,     cash = 2000, exp = 80 },
        { id = 'd_rushes',   name = '守住尸潮',   counter = 'rushes',     need = 4,     cash = 1800, exp = 70 },
        { id = 'd_extract',  name = '活着回来',   counter = 'extracts',   need = 1,     cash = 2200, exp = 90 },
        { id = 'd_cash',     name = '满载而归',   counter = 'cash',       need = 20000, cash = 2500, exp = 80 },
    },

    -- mat = { 材料编号, 数量 }，编号见 configs/expedition.lua 的 materials
    achievements = {
        { id = 'a_kills', name = '街区清道夫', counter = 'kills', icon = { 'ui', 'skull' }, tiers = {
            { need = 300, cash = 2000, exp = 80 }, { need = 1500, cash = 6000, exp = 200 }, { need = 6000, cash = 20000, exp = 500 } } },
        { id = 'a_specials', name = '特感猎人', counter = 'specials', icon = { 'skill', 'weakpoint_mark' }, tiers = {
            { need = 20, cash = 2500, exp = 80 }, { need = 100, cash = 8000, exp = 220 }, { need = 400, cash = 24000, exp = 550 } } },
        { id = 'a_bosses', name = '弑君者', counter = 'bosses', icon = { 'ui', 'medal' }, tiers = {
            { need = 1, cash = 3000, exp = 120 }, { need = 8, cash = 10000, exp = 300 }, { need = 30, cash = 30000, exp = 700 } } },
        { id = 'a_extracts', name = '老练的幸存者', counter = 'extracts', icon = { 'ui', 'extract' }, tiers = {
            { need = 3, cash = 3000, exp = 120 }, { need = 15, cash = 12000, exp = 350 }, { need = 60, cash = 40000, exp = 800 } } },
        { id = 'a_crates', name = '拾荒行家', counter = 'crates', icon = { 'talent', 'scavenger' }, tiers = {
            { need = 40, cash = 1800, exp = 60, mat = { 1, 3 } }, { need = 200, cash = 6000, exp = 200, mat = { 2, 4 } }, { need = 800, cash = 18000, exp = 450, mat = { 3, 6 } } } },
        { id = 'a_safe', name = '识途老马', counter = 'safehouses', icon = { 'ui', 'safehouse' }, tiers = {
            { need = 5, cash = 1800, exp = 60 }, { need = 30, cash = 6500, exp = 200 }, { need = 120, cash = 18000, exp = 450 } } },
        { id = 'a_gates', name = '不走寻常路', counter = 'gates', icon = { 'ui', 'alarm' }, tiers = {
            { need = 3, cash = 2200, exp = 80 }, { need = 15, cash = 8000, exp = 240 }, { need = 50, cash = 20000, exp = 500 } } },
        { id = 'a_rushes', name = '人墙', counter = 'rushes', icon = { 'talent', 'fort_mastery' }, tiers = {
            { need = 6, cash = 2200, exp = 80 }, { need = 40, cash = 8000, exp = 240 }, { need = 160, cash = 22000, exp = 550 } } },
        { id = 'a_forts', name = '阵地工程师', counter = 'forts', icon = { 'fort', 'wall_riot' }, tiers = {
            { need = 20, cash = 1800, exp = 60, mat = { 1, 4 } }, { need = 120, cash = 7000, exp = 220, mat = { 2, 5 } }, { need = 400, cash = 20000, exp = 500, mat = { 2, 10 } } } },
        { id = 'a_cargo', name = '特别押运', counter = 'cargo', icon = { 'cargo', 'gold' }, tiers = {
            { need = 1, cash = 4000, exp = 150 }, { need = 5, cash = 15000, exp = 400 }, { need = 20, cash = 45000, exp = 900 } } },
    },
}
