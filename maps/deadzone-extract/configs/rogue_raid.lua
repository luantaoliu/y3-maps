-- 可替换的试玩布局。只消费本图已有锚点，未选中的箱子保留原有弹药、医疗与工事补给。
local ROOT = (...):match('^(.*)configs%.') or ''
local Raid = {
    merchant = require(ROOT .. 'configs.merchant').trial,
    pool = 'military', -- 共鸣器只由实验室提供，避免提前触发和重复掉落。
    -- 分级补给点独立于普通箱配额，T4 仅由地图显式指定。
    cache_presets = { 'tier3_blue', 'tier4_purple', 'tier5_gold', 'tier6_red' },
    regular = { 'tier1_white', 'tier2_green', 'tier3_blue' },
    supplies = {
        {type='attachment', id='drive_chip', rarity='uncommon'},
        {type='accessory', id='quick_gloves', rarity='rare'},
        {type='attachment', id='fast_mag', rarity='uncommon'},
        {type='attachment', id='compensator_heavy', rarity='rare'},
    },
    regular_count = 6,
    -- 单人不砍难度，多人直接按玩家数量线性放大怪物数量与头目血量，逼出装备、饰品与炮台配合。
    scale_by_survivors = true,
    squad_scaling = {
        {hp_mult=1.0, count_mult=1.0, special_count_mult=1.0, boss_hp_mult=1.0},
        {hp_mult=1.0, count_mult=2.0, special_count_mult=2.0, boss_hp_mult=2.0},
        {hp_mult=1.0, count_mult=3.0, special_count_mult=3.0, boss_hp_mult=3.0},
        {hp_mult=1.0, count_mult=4.0, special_count_mult=4.0, boss_hp_mult=4.0},
    },
    heat_gain = 0.70,
    -- 前五分钟逐步升至常规尸潮强度，主动呼救和头目不享受此缓冲。
    exploration_ramp = { seconds=300, initial=0.45 },
    gun_ammo_packs = 1,
    tick = 1,
    alarm = { angles={0,180}, distance=900, noise=1800, enemies={walker=6, runner=3} },
    hidden_rooms={
        {hidden=true,trigger_item_id='infrared',zone='lost_armory',name='失落军械库',guard='riot',lock_id='lost',
         preset='tier4_purple',next_preset='tier5_gold',radio_hint='热成像发现失落军械库，清除守卫领取物资。',
         slow={radius=4000,ratio=0.3,duration=15,vfx='flare_red_smoke'}},
        {hidden=true,trigger_item_id='passcard',zone='sealed_lab',name='封锁实验区',guard='hunter',lock_id='sealed',
         preset='tier5_gold',next_preset='tier5_gold',radio_hint='门禁已解除，已定位封锁实验区。',
         shield={duration=20,burst='transformer_arc',range=280}},
    },
    sites = {
        { kind='key', public=true, name='废弃军火库', preset='tier5_gold', lock_id='armory', guard='riot',
          hint='先击杀持钥匙的防暴感染者。', guard_offset=950, waves=1, ammo_packs=1 },
        { kind='hold', name='坠毁直升机', reward_item={type='trigger_item',id='infrared',rarity='epic'}, public=true, preset='tier4_purple', duration=60, radius=1400,
          interval=15, ammo_packs=1,
          alarm={angles={0,180}, distance=1250, noise=1400, enemies={walker=4, runner=2}} },
        { kind='switch', hidden=true, clue={far=6000, near=2500, duration=4, sound='vote_tick', vfx='vfx_focus_mark',
              radio='无线电传来断续电流声，附近似乎有设施仍在供电。', hint='发现地下实验室入口，靠近按 F 检查电源。'},
          completion_id='restart_abyss',
          upgrade={achievement='pierce_fog', fields={reward_item={type='trigger_item', id='deep_beacon', rarity='red'}}}, name='地下实验室', preset='tier5_gold', count=3, node_name='备用电源',
          lock_id='lab', guard='hunter', reward_item={type='trigger_item', id='crimson_resonator', rarity='red'} },
        { kind='nest', name='变异巢穴', reward_item={type='trigger_item',id='passcard',rarity='legendary'}, public=true, preset='tier4_purple', count=2, node_name='巢穴核心',
          lock_id='nest', guard='tyrant', core_enemy='boomer' },
        { kind='curse', public=true, completion_id='blood_moon', name='诅咒宝箱', preset='tier5_gold', confirm_seconds=10, waves=2 },
        { kind='secret', hidden=true, completion_id='hidden_boss',
          upgrade={achievement='pierce_fog', fields={trigger_item_id='deep_beacon', radius=2100}}, name='隐藏巢穴', preset='tier6_red', next_preset='tier5_gold', lock_id='secret', guard='tyrant',
          encounter={radius=3200, phases={
              {hp=1, hint='重甲暴君发出嘶吼，尸群正在包围巢穴！',
                  wave={angles={0,120,240}, distance=1100, enemies={walker=9, runner=3}}},
              {hp=0.65, hint='暴君泄出燃油，留意冲锋落点！',
                  hazard={medium='oil', radius=300, ttl=22},
                  charge={delay=2, interval=8, radius=280, range=2000, damage=65, vfx='vfx_hazard_mark'}},
              {hp=0.30, hint='暴君进入决战阶段！',
                  wave={angles={90,270}, distance=1050, enemies={hunter=1, riot=2}},
                  enrage={delay=10, speed_mult=1.5, damage_mult=1.5}},
          }},
          push=600, damage=160, trigger_item_id='crimson_resonator', zone='black_site', stun_seconds=3, radius=1400,
          achievement_id='pierce_fog', radio_hint='干扰消失，隐藏巢穴已在战术地图标出。' },
        { kind='escort', name='幸存者求救', public=true, hp=600, speed=330, follow=450, radius=600,
          ambush_at={0.75,0.35}, rewards={
              {min_hp=0.8, preset='tier5_gold'}, {min_hp=0.5, preset='tier4_purple'},
              {min_hp=0, preset='tier3_blue'},
          } },
        { kind='hold', name='终极信号塔', hidden=true,
          clue={far=6000, near=2500, duration=4, sound='vote_tick', vfx='vfx_focus_mark',
              radio='远处传来重复的求救信号。', hint='发现终极信号塔，靠近按 F 开始防守。'}, unlock_achievement='hidden_boss', preset='tier6_red',
          duration=90, radius=1200, interval=10, ammo_packs=1 },
        { kind='curse', name='血月祭坛', hidden=true,
          clue={far=6000, near=2500, duration=4, sound='vote_tick', vfx='vfx_focus_mark',
              radio='无线电里传出低沉的吟唱声。', hint='发现血月祭坛，靠近按 F 查看诅咒。'}, unlock_achievement='blood_moon', preset='tier6_red',
          confirm_seconds=10, waves=3 },
        { kind='hold', name='猩红收容仓', hidden=true,
          clue={far=6000, near=2500, duration=4, sound='vote_tick', vfx='vfx_focus_mark',
              radio='无线电捕捉到高能猩红收容信号，附近藏有绝密空投仓。',
              hint='发现猩红收容仓，靠近按 F 解除封锁。'},
          unlock_achievement='horde_clear', preset='tier6_red',
          reward_item={type='accessory', id='blood_banner', rarity='red'},
          duration=75, radius=1300, interval=10, ammo_packs=2,
          alarm={angles={0,90,180,270}, distance=1150, noise=2200, enemies={walker=8, runner=4, hunter=1, riot=1}} },
    },
}

-- 主事件优先占用高风险、隐蔽锚点。子目标选距主事件最近的未使用点。
function Raid.plan(anchors, rules, unlocked)
    local Check = require(ROOT .. 'scripts.core.loot_checks')
    if unlocked == nil then unlocked = {} end
    assert(type(unlocked)=='table', 'unlocked 必须是成就集合')
    Check.array(anchors, 'anchors')
    Check.array(rules.sites, 'sites')
    Check.array(rules.supplies, 'supplies')
    Check.integer(rules.regular_count, 'regular_count', 0)
    local tiers = Check.array(rules.regular, 'regular')
    assert(tiers > 0 or rules.regular_count == 0, '有普通箱时 regular 不能为空')
    local free, plans = {}, {}
    for i, a in ipairs(anchors) do free[i] = a end
    for _, site in ipairs(rules.sites) do
        local count = site.count
        if count == nil then count = 0 end
        Check.integer(count, 'site.count', 0)
        if site.waves ~= nil then Check.integer(site.waves, 'site.waves', 1) end
        local gate = site.unlock_achievement
        if (gate == nil or unlocked[gate]) and #free >= count + 1 then
            local upgrade = site.upgrade
            local cfg = site
            if upgrade and unlocked[upgrade.achievement] then
                cfg = setmetatable({}, {__index=site})
                for k,v in next, upgrade.fields do cfg[k] = v end
            end
            local a = table.remove(free)
            local plan = { anchor=a, config=cfg, nodes={} }
            for n=1,count do
                local best, dist
                for j, b in ipairs(free) do
                    local d = (a.x-b.x)^2 + (a.y-b.y)^2
                    if not dist or d < dist then best, dist = j, d end
                end
                plan.nodes[n] = table.remove(free, best)
            end
            plans[#plans+1] = plan
        end
    end
    local ordinary = {}
    local n = math.min(rules.regular_count, #free)
    for i=1,n do
        local index = math.ceil(i * (#free + i - 1) / n) - i + 1
        ordinary[i] = { anchor=table.remove(free,index), preset=rules.regular[(i-1)%#rules.regular+1],
            bonus=rules.supplies[i] }
    end
    return plans, ordinary, free
end

-- 地图只替换有差异的字段，保留显式地图配置优先级。
local variants={
    [1]={name='高压母体',zone='老港禁区',medium='oil',burst='transformer_arc'},
    [2]={name='钢墙母体',zone='暗夜港湾',medium='water',burst='transformer_arc'},
    [3]={name='凛冬零号',zone='液氮密室',medium='gas_cloud',burst='cryo_break'},
    mountain={
        name='雪崩暴君',zone='北坡',medium='ice_sheet',burst='cryo_break',item='weather_box',
        door='山顶气象站',armory='林间废弃军火库',curse='冻土诅咒宝箱'},
}

-- 旧版固定雾松岭与新版生成山地共用同一套事件。
variants.ridge=variants.mountain

local function copy(t)
    local out={}
    for k,v in next,t do out[k]=type(v)=='table' and copy(v) or v end
    return out
end

function Raid.for_map(id,plan)
    local v=variants[plan] or assert(variants[id],'缺少地图隐藏任务配置 '..tostring(id))
    local rules=copy(Raid)
    if v.squad_scaling then
        for size,row in next,v.squad_scaling do rules.squad_scaling[size]=copy(row) end
    end
    for _,site in ipairs(rules.sites) do
        if site.lock_id then site.lock_id=v.zone..'/'..site.lock_id end
        if site.kind=='secret' then
            site.name,site.zone=v.name,v.zone
            site.radio_hint=v.zone..'迷雾消散，'..v.name..'已经苏醒。'
            local phase=site.encounter.phases[2]
            phase.hazard.medium,phase.charge.burst=v.medium,v.burst
            phase.hint=v.name..'释放了'..require(ROOT..'configs.world_laws').media[v.medium].name..'，避开冲锋落点！'
            if v.item then site.trigger_item_id=v.item end
        elseif site.kind=='switch' and v.item then
            site.name,site.reward_item.id=v.door,v.item
            site.clue.hint='发现'..v.door..'，靠近按 F 检查电源。'
        elseif site.kind=='key' and v.armory then site.name=v.armory
        elseif site.kind=='curse' and site.completion_id and v.curse then site.name=v.curse end
    end
    for _,room in ipairs(rules.hidden_rooms) do room.lock_id=v.zone..'/'..room.lock_id end
    return rules
end

return Raid
