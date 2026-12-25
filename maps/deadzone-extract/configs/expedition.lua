-- 队伍共享事件，奖励由开启者领取。坐标在地形落地后按可行走区域校正。
return {
    cargo = {
        gold = { name = '军用黄金箱', value = 80000, hint = '移动速度降低15%' },
        virus = { name = '病毒原液', value = 120000, hint = '每15秒吸引附近感染者' },
        recorder = { name = '绝密飞行记录仪', value = 180000, hint = '阵亡丢失' },
        sample = { name = '核心实验样本', value = 300000, hint = '仅4号停机坪兑现' },
    },
    sites = {
        { name = '坠毁直升机', x = 2100, y = 1900, cargo = 'recorder', seconds = 25 },
        { name = '运钞车', x = -1300, y = 300, cargo = 'gold', seconds = 15 },
        { name = '感染巢穴', x = 1400, y = -700, cargo = 'virus', seconds = 20 },
        { name = '隔离冷库', x = 2900, y = 3200, cargo = 'sample', seconds = 35 },
        { name = '幸存者车队', x = -1900, y = -1600, seconds = 18, rescue = true },
        { name = '地下黑市', x = 600, y = 900, price = 1500 },
    },
    -- 同一事件在港口和研究所的落点
    positions = {
        [2] = {{1700,700},{-900,200},{2200,2600},{3200,3200},{-1100,-1700},{800,-1000}},
        [3] = {{2500,2500},{4000,2900},{3100,4400},{3000,3300},{4200,4000},{2200,3700}},
    },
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
