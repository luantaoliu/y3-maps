-- 远征事件与营地基建。奖励由开启者领取。
local Expedition = {
    cargo = {
        gold = { name = '军用黄金箱', value = 80000, hint = '移动速度降低15%' },
        virus = { name = '病毒原液', value = 120000, hint = '每15秒吸引附近感染者' },
        recorder = { name = '绝密飞行记录仪', value = 180000, hint = '阵亡丢失' },
        sample = { name = '核心实验样本', value = 300000, hint = '仅4号停机坪兑现' },
    },
    -- landmark 指向 configs/city_blocks.lua 的地标，每局由城市种子决定落在哪
    sites = {
        { name = '坠毁直升机', landmark = 'site_1', cargo = 'recorder', seconds = 25 },
        { name = '运钞车',     landmark = 'site_2', cargo = 'gold', seconds = 15 },
        { name = '感染巢穴',   landmark = 'site_3', cargo = 'virus', seconds = 20, clears_nest = true },
        { name = '隔离冷库',   landmark = 'site_4', cargo = 'sample', seconds = 35 },
        { name = '幸存者车队', landmark = 'site_5', seconds = 18 },
        { name = '地下黑市',   landmark = 'site_6', price = 1500, goods = { 'turret_mg', 'turret_shotgun' } },
    },
    open_times = { standard = { 180, 480, 720 }, blitz = { 90, 240, 420 } },
    materials = { '废铁', '电子元件', '抗生素' },
    -- 每座设施三级。mat 是建造材料编号，cost = { 资金, 材料数 }，其余字段是该级的效果数值
    buildings = {
        { id = 'armory', name = '武器库', mat = 1, levels = {
            { cost = { 5000, 2 },  packs = { 'pistol_smg', 'rifle_556' }, effect = '开局多一包手枪弹和一包 5.56 步枪弹' },
            { cost = { 14000, 4 }, packs = { 'pistol_smg', 'rifle_556', 'rifle_762', 'shotgun_12g' }, effect = '开局补给再加 7.62 与 12 号霰弹' },
            { cost = { 32000, 8 }, packs = { 'pistol_smg', 'rifle_556', 'rifle_762', 'shotgun_12g', 'sniper_heavy' }, grenades = 2, effect = '开局五种口径各一包，另加 2 枚破片手雷' } } },
        { id = 'clinic', name = '医疗站', mat = 3, levels = {
            { cost = { 5000, 2 },  items = { 'medkit' }, effect = '开局多一个急救箱' },
            { cost = { 14000, 4 }, items = { 'medkit', 'bandage' }, effect = '开局一个急救箱和一卷绷带' },
            { cost = { 32000, 8 }, items = { 'medkit', 'medkit', 'bandage' }, effect = '开局两个急救箱和一卷绷带' } } },
        { id = 'workshop', name = '工程车间', mat = 1, levels = {
            { cost = { 5000, 2 },  effect = '可制造防爆墙、铁丝网和机枪炮台' },
            { cost = { 14000, 4 }, effect = '新增阔剑地雷、弹药箱和焊修套件' },
            { cost = { 32000, 8 }, effect = '新增霰弹炮台和电磁塔' } } },
        { id = 'storage', name = '仓储中心', mat = 1, levels = {
            { cost = { 5000, 2 },  slots = 15, effect = '仓库增加 15 格' },
            { cost = { 14000, 4 }, slots = 30, effect = '仓库共增加 30 格' },
            { cost = { 32000, 8 }, slots = 50, effect = '仓库共增加 50 格' } } },
        { id = 'intel', name = '情报中心', mat = 2, levels = {
            { cost = { 5000, 2 },  effect = '出发时就知道三个事件地点' },
            { cost = { 14000, 4 }, survey = true, effect = '战术地图从开局起标出全部安全屋和警报捷径' },
            { cost = { 32000, 8 }, survey = true, early = 0.75, effect = '事件提前四分之一时间开放（全队生效，不叠加）' } } },
        { id = 'radio', name = '无线电站', mat = 2, levels = {
            { cost = { 5000, 2 },  packs = 1, effect = '每次呼救时为小队补充一包当前武器弹药' },
            { cost = { 14000, 4 }, packs = 2, effect = '呼救时补充两包当前武器弹药' },
            { cost = { 32000, 8 }, packs = 2, strikes = 1, effect = '呼救时补充两包弹药，另加一次空中支援' } } },
        { id = 'lab', name = '实验室', mat = 3, levels = {
            { cost = { 5000, 2 },  bonus = 0.08, effect = '对特感与暴君伤害增加 8%' },
            { cost = { 14000, 4 }, bonus = 0.12, effect = '对特感与暴君伤害增加 12%' },
            { cost = { 32000, 8 }, bonus = 0.16, effect = '对特感与暴君伤害增加 16%' } } },
    },
    recipe_order = { 'wall', 'wire', 'turret', 'claymore', 'ammo_box', 'repair_kit', 'shotgun', 'emp' },
    -- mats 依次是废铁、电子元件、抗生素；level 是需要的车间等级
    recipes = {
        wall       = { kind = 'fort', id = 'wall_riot', mats = { 2, 0, 0 }, level = 1 },
        wire       = { kind = 'fort', id = 'wire_barricade', mats = { 1, 0, 0 }, level = 1 },
        turret     = { kind = 'fort', id = 'turret_mg', mats = { 2, 2, 0 }, level = 1 },
        claymore   = { kind = 'fort', id = 'claymore', mats = { 1, 1, 0 }, level = 2 },
        ammo_box   = { kind = 'fort', id = 'ammo_box', mats = { 3, 0, 0 }, level = 2 },
        repair_kit = { kind = 'consumable', id = 'repair_kit', mats = { 1, 0, 0 }, level = 2 },
        shotgun    = { kind = 'fort', id = 'turret_shotgun', mats = { 4, 3, 0 }, level = 3 },
        emp        = { kind = 'fort', id = 'turret_emp', mats = { 2, 5, 0 }, level = 3 },
    },
}

---某座设施当前等级
---@param profile table?
---@return integer 0 表示没建
function Expedition.level(profile, id)
    return profile and profile.base and profile.base[id] or 0
end

---某座设施当前等级的配置，没建返回 nil
---@param profile table?
---@return table?
function Expedition.building(profile, id)
    for _, b in ipairs(Expedition.buildings) do
        if b.id == id then
            return b.levels[Expedition.level(profile, id)]
        end
    end
end

return Expedition
