--[[
    表现线索表：世界法则里的 cue 名 → 音效键 / 特效键
    ================================================================
    逻辑层只喊「发生了什么」，长什么样、什么声音在这里改。
    键指向 configs/editor_ids.lua；ID 为 0 时静默跳过。
    loop 表示跟随介质存续的循环音效，介质消失时一起停。
]]

return {
    water_spill       = { sfx = 'hydrant_burst',  vfx = 'vfx_water_pool' },
    hydrant_burst     = { sfx = 'hydrant_burst',  vfx = 'vfx_hydrant_jet', time = 14 },
    oil_spill         = { sfx = 'oil_spill',      vfx = 'vfx_oil_pool' },
    oil_ignite        = { sfx = 'oil_ignite',     vfx = 'vfx_fuel_blast', time = 1.0 },
    explosion_fuel    = { sfx = 'fuel_blast',     vfx = 'vfx_fuel_blast', time = 1.2, scale = 1.5 },
    fire_pool         = { sfx = 'oil_ignite',     vfx = 'vfx_fire_pool' },
    steam             = { sfx = 'steam_hiss',     vfx = 'vfx_steam', time = 1.2 },
    ice_form          = { sfx = 'ice_form',       vfx = 'vfx_ice_sheet' },
    cryo_burst        = { sfx = 'cryo_burst',     vfx = 'vfx_cryo_burst', time = 1.2, scale = 1.4 },
    acid_pool         = { sfx = 'acid_sizzle',    vfx = 'vfx_acid_pool' },
    acid_splash       = { sfx = 'acid_splash',    vfx = 'vfx_acid_splash', time = 0.8 },
    acid_diluted      = { sfx = 'steam_hiss',     vfx = 'vfx_steam', time = 1.0 },
    gas_leak          = { sfx = 'gas_leak',       vfx = 'vfx_gas_cloud' },
    gas_blast         = { sfx = 'gas_blast',      vfx = 'vfx_gas_blast', time = 1.4, scale = 2.0 },
    electric_arc      = { sfx = 'electric_arc',   vfx = 'vfx_arc', time = 0.5 },
    electric_hum      = { sfx = 'electric_hum',   vfx = 'vfx_arc', time = 0.4, minor = true },
    armor_shatter     = { sfx = 'armor_shatter',  vfx = 'vfx_armor_shatter', time = 0.8 },
    armor_shards      = { vfx = 'vfx_armor_shatter', time = 0.5, minor = true },
    wall_slam         = { sfx = 'wall_slam',      vfx = 'vfx_wall_slam', time = 0.5 },
    explosion_boomer  = { sfx = 'zombie_boomer_boom', vfx = 'explosion_boomer', time = 0.8, scale = 1.4 },
    explosion_frag    = { sfx = 'grenade_frag',   vfx = 'explosion_frag', time = 1.0, scale = 1.4 },
    explosion_claymore= { sfx = 'claymore_boom',  vfx = 'explosion_claymore', time = 0.8 },
    grenade_molotov   = { sfx = 'grenade_molotov' },
    c4_boom           = { sfx = 'c4_boom',        vfx = 'vfx_breach', time = 1.0, scale = 1.5 },
    a10_impact        = { sfx = 'a10_gun',        vfx = 'vfx_a10_impact', time = 0.8 },
    phosphorus_impact = { sfx = 'phosphorus_drop', vfx = 'vfx_phosphorus', time = 1.5 },
    tank_explosion    = { sfx = 'tank_explosion', vfx = 'explosion_frag', time = 1.5, scale = 2.2 },

    -- 附着状态（挂在单位身上）
    status_burning     = { vfx = 'vfx_burning',     time = 5,   minor = true },
    status_electrified = { vfx = 'vfx_electrified', time = 1.1, minor = true },
    status_brittle     = { vfx = 'vfx_frozen',      time = 9,   minor = true },
    status_chilled     = { vfx = 'vfx_frozen',      time = 6,   minor = true },
}
