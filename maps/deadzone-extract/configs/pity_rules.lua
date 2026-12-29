-- soft_start 次未命中后，下次增加 soft_step；第 hard_limit 次必出。
return {
    chest_high = { target_min_rarity = 'epic', soft_start = 4, soft_step = 0.12, hard_limit = 8 },
    boss_red = { target_min_rarity = 'red', soft_start = 2, soft_step = 0.20, hard_limit = 5 },
}
