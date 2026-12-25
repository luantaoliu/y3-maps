-- 远征事件与营地基建。奖励由开启者领取。
return {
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
    buildings = {
        { id = 'armory', name = '武器库', mat = 1, effect = '开局增加一包手枪弹和步枪弹' },
        { id = 'clinic', name = '医疗站', mat = 3, effect = '开局多一个急救箱' },
        { id = 'workshop', name = '工程车间', mat = 1, effect = '开放防爆墙与机枪塔制造' },
        { id = 'storage', name = '仓储中心', mat = 1, effect = '仓库增加15格' },
        { id = 'intel', name = '情报中心', mat = 2, effect = '提前获知三个事件地点' },
        { id = 'radio', name = '无线电站', mat = 2, effect = '每次呼救时为小队补充当前武器弹药' },
        { id = 'lab', name = '实验室', mat = 3, effect = '对特感与暴君伤害增加8%' },
    },
    recipes = {
        wall = { id = 'wall_riot', scrap = 2, chip = 0 },
        turret = { id = 'turret_mg', scrap = 2, chip = 2 },
    },
}
