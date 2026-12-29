-- 撤离守点 180 秒，载具落地后原地待命不离场。
-- 145 秒降临先遣混合潮；载具落地后再过 final_wave.delay 秒才刷终局大潮，先登机的人可以直接走。
-- 留下来清光全部撤离尸潮可解锁隐藏成就与红色任务。
return {
    call_seconds = 2.5,
    prep_seconds = 30,
    hold_radius = 1100,
    hold_seconds = { tunnel=180, hospital=180, overpass=180, helipad=180 },
    stay_open = true,
    clear_achievement = 'horde_clear',
    final_minimum = { tyrant=1 },
    extra_waves = {
        { at_sec = 145, counts = { walker=18, runner=10, riot=3, boomer=2, hunter=2, screamer=1, spitter=1 } },
    },
    final_wave = {
        delay = 20,
        counts = { walker=80, runner=45, riot=14, boomer=10, hunter=8, screamer=4, spitter=6, tanker=4, tyrant=1 },
    },
}
