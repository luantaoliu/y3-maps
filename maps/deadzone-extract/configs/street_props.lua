--[[
    街边物件：只声明材质、耐久和载荷，反应由世界法则推导
    ================================================================
    payload[刺激名 | 'broken'] 与介质、状态用同一种反应写法。
    interact.effect 是通用动作名，由 scripts/core/street_props.lua 的动作表执行：
      release  主动放出 broken 载荷（拧开阀门）
      disarm   解除报警 / 关闭能量源
    partners：与自己同处一个战术半径内更容易出现的伴生件（千分比）。
]]

local StreetProps = {}

StreetProps.LIST = {
    hydrant = {
        name = '消防栓', material = 'metal', integrity = 90, radius = 34, unit_key = 'prop_hydrant',
        payload  = { broken = { burst = 'hydrant_break' } },
        interact = { label = '拧开消防栓', time = 1.2, effect = 'release' },
        hint = '打爆或拧开后喷水：灭火、冲酸、积水导电',
    },
    fuel_drum = {
        name = '燃油桶', material = 'metal', integrity = 110, radius = 42, unit_key = 'prop_fuel_drum', solid = true,
        payload  = {
            thermal = { min_power = 12, burst = 'fuel_barrel', consume = true, delay = 0.2 },
            kinetic = { min_power = 80, burst = 'fuel_barrel', consume = true },
            broken  = { burst = 'fuel_leak' },
        },
        interact = { label = '放倒油桶', time = 1.5, effect = 'release' },
        hint = '轻武器打穿只会漏油，重击或明火直接轰燃',
    },
    alarm_car = {
        name = '警报轿车', material = 'metal', integrity = 420, radius = 90, unit_key = 'prop_car', solid = true,
        alarm    = {
            trigger_power = 6, radius = 1700, every = 1.5, duration = 16,
            on = { kinetic = true, fragment = true, slam = true, thermal = true, electric = true },
        },
        interact = { label = '拆除车辆警报', time = 2.0, effect = 'disarm' },
        hint = '挨打就会鸣笛引怪；车壳是导体',
    },
    wrecked_car = {
        name = '废弃车辆', material = 'metal', integrity = 520, radius = 90, unit_key = 'prop_car', solid = true,
        hint = '实心掩体，也是导体',
    },
    transformer = {
        name = '破损配电箱', material = 'metal', integrity = 160, radius = 44, unit_key = 'prop_transformer', solid = true,
        emitter  = { kind = 'electric', power = 30, every = 1.0, reach = 40 },
        payload  = { broken = { burst = 'transformer_arc' } },
        interact = { label = '拉下电闸', time = 1.5, effect = 'disarm' },
        hint = '持续漏电，附近有水或金属就会带电',
    },
    gas_valve = {
        name = '燃气阀', material = 'metal', integrity = 100, radius = 36, unit_key = 'prop_gas_valve',
        payload  = { broken = { burst = 'gas_vent' } },
        interact = { label = '拧开燃气阀', time = 1.5, effect = 'release' },
        hint = '泄漏后遇明火、电火花或未消音枪口焰即云爆',
    },
    cryo_tank = {
        name = '液氮罐', material = 'metal', integrity = 95, radius = 40, unit_key = 'prop_cryo_tank',
        payload  = { broken = { burst = 'cryo_break' } },
        interact = { label = '泄放液氮', time = 1.2, effect = 'release' },
        hint = '极寒让重甲变脆，再用重火力一击碎甲',
    },
    container = {
        name = '集装箱', material = 'metal', integrity = 4000, radius = 120, unit_key = 'prop_container', solid = true,
        hint = '实心金属，适合把尸群推上去撞晕',
    },
}

StreetProps.rules = {
    partner_radius = 650,
    hotspot_count  = 3,     -- 每个撤离点周边至少放几组，保证决战时有东西可以引爆
    hotspot_radius = 1000,
    partners = {
        alarm_car   = { { 'fuel_drum', 700 }, { 'hydrant', 350 }, { 'gas_valve', 500 } },
        hydrant     = { { 'transformer', 650 } },
        transformer = { { 'hydrant', 500 }, { 'container', 300 } },
        fuel_drum   = { { 'wrecked_car', 400 }, { 'fuel_drum', 350 }, { 'container', 300 } },
        wrecked_car = { { 'fuel_drum', 600 } },
        container   = { { 'fuel_drum', 400 }, { 'transformer', 350 } },
        cryo_tank   = { { 'container', 350 }, { 'gas_valve', 250 } },
        gas_valve   = { { 'alarm_car', 350 } },
    },
}

function StreetProps.get(id)
    return StreetProps.LIST[id]
end

return StreetProps
