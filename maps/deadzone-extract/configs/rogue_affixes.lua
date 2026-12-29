-- 一条词条只写一项效果。武器、护甲各自无放回抽样。
return {
    bases={
        common={weapon={'glock19','remington870'},armor={'police_vest'}},
        uncommon={weapon={'ump45','akm','usps_tactical'}},
        rare={weapon={'mk14_ebr','benelli_m4','mp5sd'},armor={'iotv_iii'}},
        epic={weapon={'hk416','awm','m249','aa12','micro_launcher'}},
    },
    tiers={
        common={min=0,max=0},
        uncommon={min=1,max=1},
        rare={min=1,max=2,scale=1},
        epic={min=2,max=3,scale=1.4},
    },
    elements={
        {id='physical',name='穿甲',pen=0.14,resist='bullet'},
        {id='fire',name='燃烧',stimulus='thermal',power=14,radius=100,resist='thermal'},
        {id='electric',name='电弧',stimulus='electric',power=16,radius=65,resist='electric'},
        {id='cryo',name='低温',stimulus='cold',power=10,radius=90,resist='cold',freeze={hits=4,window=2,duration=1.2,mult=1.2}},
        {id='acid',name='酸蚀',stimulus='corrosive',power=9,radius=80,resist='acid',strip=0.05,wet_radius=200},
        {id='impact',name='震荡',stimulus='slam',power=28,radius=65,resist='blast',push=220},
    },
    resistance=0.2,
    weapon={
        {'增伤 8%','damage',1.08},{'射速 +8%','rpm',1.08},{'射程 +12%','range',1.12},
        {'换弹时间 -12%','reload_time',0.88},{'暴击 +5%','crit',0.05},
        {'散布 -20%','spread_deg',0.8},{'穿甲 +10%','penetration',0.1},
        {'对精英增伤 15%','special_mult',1.15},{'击杀回弹 2 发','refund',2},
        {'对燃烧目标增伤 20%','burning',1.2},{'对感电目标增伤 25%','electrified',1.25},
        {'对潮湿目标增伤 15%','wet',1.15},
    },
    armor={
        {'减伤 +5%','reduce',0.05},{'耐磨 20%','wear',0.8},{'移速 +12','move',12},
        {'插板修复 +20%','repair',1.2},{'抗扑倒 +15%','resist',0.15},
        {'环境伤害 -12%','environment',0.88},{'破甲时震退尸群','shock',{radius=500,push=450}},
        {'击杀修复 3 点','restore',3},
    },
    profiles={
        police_vest={move=12},kevlar_ii={},iotv_iii={resist=0.15},crye_cpc_iv={environment=0.85},
    },
    launcher={name='微型榴弹发射器',base='mk14_ebr',rarity='epic',rpm=0.45,on_hit={burst='launcher_shell'},scale=0.32},
}
