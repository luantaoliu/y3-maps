-- 单局交换权重只用于比较物品，不能累积、兑现或找零。
return {
    type_base = {weapon=100, armor=90, accessory=110, fortification=75, attachment=60, consumable=30},
    rarity_mult = {common=0.4, uncommon=0.9, rare=2, epic=4.5, legendary=10, red=22},
    barter_mult = 1,
    variance = {0.85, 1.15},
    accepted = {weapon=true, armor=true, accessory=true, fortification=true, attachment=true},
    trial = {
        spawn_chance=0.65, max_count=1, duration_sec=300,
        announce_mode='nearby_radio', radio_radius=8000,
        inventory={
            {rarity='legendary', count=1, types={'weapon'}, cost={type='hp_max_pct', value=0.30}},
            {rarity='rare', count=1, types={'fortification'}, cost={type='hp_current_pct', value=0.35}},
            {rarity='epic', count=2, types={'attachment','armor'}, cost={type='barter', min_rarity='rare', count=2}},
            -- 商队独立货源，不改各图原有普通枪池。
            {rarity='legendary', count=1, types={'weapon'},
                items={
                    {id='as_val', type='weapon', rarity='legendary', tags={}},
                    {id='m240b', type='weapon', rarity='legendary', tags={}},
                    {id='barrett_m82', type='weapon', rarity='legendary', tags={}},
                },
                cost={type='barter', min_rarity='legendary', count=1, distinct=true},
            },
        },
        reroll={enabled=true, cost={type='hp_current_pct', value=0.20}, max_rerolls=2},
    },
}
