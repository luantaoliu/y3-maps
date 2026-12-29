-- 试玩法的底材映射。沿用现有枪械、护甲和弹药数据，不改旧抽取池。
local ROOT = (...):match('^(.*)configs%.') or ''
local Affixes = require(ROOT .. 'configs.rogue_affixes')
local Gear = {
    accessory_slots = 4,
    bars = {
        {name='战术', command='quick', capacity=4, kinds={gadget=true, trigger_item=true},
            consumables={bandage='heal', medkit='heal', armor_plate='repair'}},
        {name='工事', command='buildslot', capacity=2, kinds={fort=true}},
    },
    attachment_limits = { common=1, uncommon=2, rare=3, epic=4, legendary=4, red=4 },
    attachment_slots = { 'muzzle', 'magazine', 'optic', 'core' },
    bases = {
        pistol='mp5k', vest='kevlar_ii', carbine='m4a1', plate='crye_cpc_iv',
        scope='tac_laser', rifle='scar_h', railgun='m134_minigun',
        thunder_ak='akm', hellfire='spas12', frost='hk416', acid_twins='kriss_vector',
        shock='mk14_ebr', judgement='barrett_m82', void_rifle='scar_h',
    },
    attachments = {
        iron_sight={id='iron_sight',slot='optic',name='简易白光瞄具',rarity='common',range_mult=1.05,desc='射程提高 5%。'},
        drive_chip = { id='drive_chip', slot='core', name='战术驱动核心', rarity='uncommon',
            rpm_mult=1.08, desc='射速提高 8%。' },
    },
    accessories = {
        medic_clip={name='战地急救扣',rarity='rare',desc='治疗量提高 30%，使用时间缩短 25%。',heal=1.3,heal_time=0.75},
        compass={name='拾荒者罗盘',rarity='rare',desc='搜索速度提高 15%，提示 40 米内的宝箱与线索。',search=1.15,scan={radius=4000,vfx='vfx_focus_mark',duration=3}},
        boots={name='防滑战术靴',rarity='rare',desc='忽略冰面和积水减速，移速 +15。',speed=15,ignore_media={water=true,ice_sheet=true}},
        amplifier={name='元素增幅器',rarity='epic',desc='火电冰酸威力和范围提高 25%。',amplify={thermal=1.25,electric=1.25,cold=1.25,corrosive=1.25}},
        drone={name='战地维修无人机',rarity='epic',desc='每 5 秒修复附近一座炮台或墙体 8% 耐久。',repair={interval=5,radius=1200,ratio=0.08,kinds={wall=true,turret=true,barrier=true}}},
        medal={name='破甲勋章',rarity='epic',desc='对精英和头目穿甲 +20%，弱点伤害提高 12%。',elite_pen=0.2,weakness=1.12},
        vampire={name='吸血核心',rarity='legendary',desc='击杀恢复 5% 最大生命，对头目伤害吸血 3%。',heal_kill=0.05,leech=0.03},
        generator={name='弹药生成器',rarity='legendary',desc='每 6 秒回复当前枪械 15% 备弹，队友回复 3%。',supply={interval=6,ratio=0.15,share=0.03}},
        engineer={name='工程大师芯片',rarity='legendary',desc='炮台攻速提高 35%，射程提高 20%，上限 +1。',turret_speed=1.35,turret_range=1.2,turret_limit=1},
        hourglass={name='时间沙漏',rarity='red',desc='生命低于 15% 时，全场感染者移速与攻速降低 80%，持续 4 秒，冷却 90 秒。',time_warp={below=0.15,duration=4,factor=0.2,cooldown=90}},
        heart={name='不死之心',rarity='red',desc='每局一次满血复活，获得 3 秒无敌并震退周围感染者。',revive={duration=3,radius=850,push=850}},

        berserker = { name='狂战士徽章', rarity='epic', desc='每损失 10% 生命，枪械伤害提高 6%，最多提高 42%。',
            rage={step_pct=10, bonus_pct=6, cap_pct=42} },
        quick_gloves = { name='快速装填手套', rarity='rare', reload_speed=1.25, desc='换弹速度提高 25%。' },
        core = { name='分裂弹头', rarity='red', split_count=2, split_ratio=0.45,
            desc='命中后向附近另外两个目标折射，各造成 45% 伤害。' },
        capacitor = { name='过载电容', rarity='legendary', desc='元素伤害引发范围电弧，冷却 3 秒。',
            reaction={channels={thermal=true, electric=true, cold=true}, cooldown=3, burst='transformer_arc'} },
        dominion = { name='主宰核心', rarity='red', desc='炮台继承当前武器命中特效。', inherit_on_hit=true },
        blood_banner = { name='浴血战旗', rarity='red', quest_only=true,
            desc='周围 12 米内每有 5 只存活感染者，枪械伤害提高 8%，最多提高 48%。仅由红色隐藏任务【猩红收容仓】掉落。',
            crowd_rage={radius=1200, per_enemies=5, bonus_pct=8, cap_pct=48} },
    },
    weapons = {
        frost={name='寒霜脉冲步枪',rarity='legendary',desc='连续命中 4 次冻结并使目标受到的伤害提高 35%。',
            on_hit={stimulus='cold',power=10,radius=80,squad_power=0,freeze={hits=4,window=3,duration=2,mult=1.35}}},
        acid_twins={name='酸蚀双持冲锋',rarity='legendary',desc='强酸削减护甲，遇水扩大腐蚀范围。',
            on_hit={stimulus='corrosive',power=10,radius=85,squad_power=0,strip=0.08,wet_radius=270}},
        shock={name='震荡射手步枪',rarity='legendary',desc='冲击打断压制并将目标击退。',
            on_hit={stimulus='slam',power=45,radius=100,squad_power=0,push=500}},
        judgement={name='天罚狙击枪',rarity='red',desc='射杀目标时召来天雷，麻痹周围感染者。',
            kill={stimulus='electric',radius=380,power=190,squad_power=0}},
        void_rifle={name='虚空步枪',rarity='red',desc='射杀目标时有 30% 概率产生持续 3 秒的引力场。',
            kill={chance=0.30,duration=3,interval=0.25,radius=900,pull=185,vfx='vfx_hazard_mark'}},

        thunder_ak = { name='雷霆 AK47', rarity='legendary', desc='命中时有 20% 概率引发连锁闪电，最多弹射 3 个目标。',
            on_hit={chance=0.2, jumps=3, reach=550, stimulus='electric', power=38, radius=75, squad_power=0} },
        hellfire = { name='地狱火霰弹枪', rarity='legendary', desc='命中引发范围燃烧，可点燃油污与可燃气。',
            on_hit={stimulus='thermal', power=12, radius=165, squad_power=0} },
        railgun = { name='毁灭者重机枪', rarity='red', step_seconds=0.5, rpm_step=0.08, rpm_cap=1.0, full_push=140 },
    },
    triggers = {
        weather_box={name='山顶气象站黑匣子',rarity='red',desc='震退附近感染者，揭开北坡迷雾。'},
        infrared={name='旧式热成像信号弹',rarity='epic',desc='减速附近感染者，定位失落军械库。'},
        passcard={name='实验区高频门禁卡',rarity='legendary',desc='全队获得电击护盾，开启封锁实验区。'},
        deep_beacon = { name='深层信标', rarity='red', desc='更大范围震慑感染者，揭开隐藏巢穴。' },
        crimson_resonator = { name='猩红共鸣器', rarity='red', desc='震慑附近感染者，揭开隐藏巢穴。' },
    },
}

function Gear.passive(p, field)
    if not p or not p.rogue or p.settled then return end
    for _, item in ipairs(p.rogue.accessories) do
        local value = Gear.accessories[item.id][field]
        if value ~= nil then return value end
    end
end

Gear.bases.micro_launcher=Affixes.launcher.base
Gear.specials={micro_launcher=Affixes.launcher}
function Gear.unique(id)
    return Gear.weapons[id] or Gear.specials[id]
end

function Gear.armor(p,field)
    local a=p and p.rogue and p.armor
    if not a or a.durability<=0 then return end
    local profile=Affixes.profiles[a.id]
    return a.mod and a.mod.values[field] or profile and profile[field]
end

return Gear
