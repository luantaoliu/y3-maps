-- 成就按成功撤离的局数累计。积分默认使用 rogue_growth，也可由地图 scoring 覆写。
return {
    kinds = {weapon=true, armor=true, attachment=true, accessory=true, fort=true, trigger_item=true},
    achievements = {
        {id='restart_abyss', name='重启深渊', required=1, reward='过载电容'},
        {id='hidden_boss', name='击败隐藏头目', required=1, reward='主宰核心、终极信号塔'},
        {id='pierce_fog', name='穿透迷雾', required=1, reward='深层信标'},
        {id='blood_moon', name='诅咒幸存者', required=3, reward='血月祭坛'},
        {id='horde_clear', name='尸潮终结者', required=1, reward='红色隐藏任务【猩红收容仓】（限定掉落饰品：浴血战旗）'},
    },
}
