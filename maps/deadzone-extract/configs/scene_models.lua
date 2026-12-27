-- Y3 官方摆件库模型 ID。0 关闭单项；editor_ids.props 的正式物编优先。
return {
    wall_solid = 200663,  -- 黄黑混凝土路障，低矮遮挡
    wall_weak = 200978,   -- 铁丝网围墙
    door_sealed = 100236, -- 白色混凝土围墙
    road = 205148,        -- 沥青路
    tree = 200009,        -- 杨树
    lamp = 100213,        -- 金属路灯
    car = 200951,         -- 白色汽车
    truck = 200742,       -- 红色卡车
    apartment = 200851,   -- 白色楼房
    house = 100256,       -- 混凝土住宅
    warehouse = 200860,   -- 蓝色集装箱仓库
    -- 仅在正式单位物编缺失时使用。飞机和卡车暂代救援载具。
    interactions = {
        loot_crate = 207281, airdrop_crate = 207299, ally_relic_bag = 207299,
        extract_beacon = 201147, rescue_heli = 207812, armored_train = 200742,
        power_switch = 201291, sos_radio = 201147, vault_door = 200978,
        fort_wall_riot = 200874, fort_wire = 200978, fort_ammo_box = 207281,
        fort_floodlight = 201291, fort_fuel_barrel = 200930, fort_generator = 201147,
        fort_turret_mg = 207516, fort_turret_sg = 207516, fort_turret_gatling = 207516,
        fort_turret_flamer = 207516, fort_turret_emp = 207516, fort_claymore = 200665,
    },
    container = 200910,   -- 蓝色集装箱
}
