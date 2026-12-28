-- Y3 官方摆件库模型 ID。0 关闭单项；editor_ids.props 的正式物编优先。
return {
    wall_solid = 200663,  -- 黄黑混凝土路障，低矮遮挡
    wall_weak = 200978,   -- 铁丝网围墙
    door_sealed = 100236, -- 白色混凝土围墙
    barricade = 200663,   -- 路障
    gate = 200978,        -- 警报捷径的铁丝网闸门
    road = 205148,        -- 沥青路
    tree = 200009,        -- 杨树
    lamp = 100213,        -- 金属路灯
    car = 200951,         -- 白色汽车
    truck = 200742,       -- 红色卡车
    -- 街边物件。伤害和连锁反应由脚本算，这里只管长相
    prop_hydrant = 201526,     -- 红色消防栓
    prop_fuel_drum = 200930,   -- 红色油桶
    prop_car = 200743,         -- 白色汽车
    prop_transformer = 201160, -- 橙色电箱
    prop_gas_valve = 201435,   -- 白色气罐
    prop_cryo_tank = 201381,   -- 蓝色气罐
    prop_container = 200908,   -- 蓝色集装箱
    apartment = 200851,   -- 白色楼房
    house = 100256,       -- 混凝土住宅
    warehouse = 200860,   -- 蓝色集装箱仓库
    -- 单位物编也按这里选模型（tools/build_objects.py），改完重跑 build_objects.py 与 y3_import.py objects
    interactions = {
        loot_crate = 200689, airdrop_crate = 201272, ally_relic_bag = 201397,       -- 绿色金属箱、布包
        extract_beacon = 201291, rescue_heli = 207812, armored_train = 201585,      -- 信号灯、飞机、装甲车
        power_switch = 201156, sos_radio = 201147, comms_hub = 201107, vault_door = 200982, -- 电箱、雷达、信号塔、金属门
        fort_wall_riot = 200874, fort_wire = 200978, fort_ammo_box = 200697,        -- 沙袋、铁丝网、金属箱
        fort_floodlight = 200701, fort_fuel_barrel = 200930, fort_generator = 201161, -- 探照灯、油桶、电箱
        fort_turret_mg = 207514, fort_turret_sg = 207516, fort_turret_gatling = 207513, -- 三种机枪
        fort_turret_flamer = 207516, fort_turret_emp = 207512, fort_claymore = 200697, -- 机枪、仪器、小箱子
    },
    container = 200910,   -- 蓝色集装箱
}
