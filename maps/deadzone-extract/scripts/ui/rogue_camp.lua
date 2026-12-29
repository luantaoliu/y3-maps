local ROOT = (...):match('^(.*)scripts%.') or ''
local Growth = require(ROOT .. 'scripts.meta.rogue_growth')
local Rules = require(ROOT .. 'configs.rogue_growth')
local Weapons = require(ROOT .. 'configs.weapons')
local Hud = require(ROOT .. 'scripts.ui.hud_bridge')
local State = require(ROOT .. 'scripts.core.state')
local Page={title='撤离成长',groups={{id='role',name='角色训练'},{id='starter',name='起始武器'},{id='explore',name='探索倾向'}}}

function Page.note(p)
    return '可用撤离积分 '..(p.profile.roguelike and p.profile.roguelike.points or 0)
end

function Page.entries(p,group)
    local saved=Growth.view(p)
    local rows={}
    local function action(text,key,arg,cost,enabled)
        return {text=text,confirm=cost>0,enabled=enabled and saved.points>=cost,run=function()
            if State.started or State.uses_cash() then return end
            local _,msg=Growth.change(p,key,arg)
            Hud.notify(p.player,msg)
        end}
    end
    local function add(id,name,icon,rarity,selected,cost,desc,train)
        local tag=selected and '已选用' or cost>0 and cost..' 积分' or '可选用'
        rows[#rows+1]={id=id,name=name,icon=icon,rarity=rarity,tag=tag,tone=selected and 'good' or 'gold',
            detail=function()
                local actions={action(cost>0 and '解锁并选用' or tag,group,id,cost,not selected)}
                if train then actions[2]=action('训练 '..train..' 分','train',nil,train,true) end
                return {title=name,icon=icon,rarity=rarity,sub=tag,desc=desc,actions=actions}
            end}
    end
    if group=='starter' then
        for i,c in ipairs(Rules.starters) do
            local gun=Weapons.get(c.id)
            local _,dps=Weapons.calc_dps(gun)
            local detail=string.format('基础持续秒伤 %.0f（含换弹），弹匣 %d 发，噪声半径 %.1f 米。',dps,gun.mag_size,gun.noise_radius/100)
            add(i,c.name,'weapon_'..c.id,gun.rarity,saved.starter==i,saved.starters[c.id] and 0 or c.cost,
                detail..(c.attachments and '含简易白光瞄具。' or '')..'局内战利品不跨局。')
        end
    elseif group=='role' then
        local labels={reload='换弹速度',engineering='工事部署和维修效率',weakness='精英弱点伤害',rescue='救援速度'}
        for id,c in y3.util.sortPairs(Rules.roles) do
            local lv=saved.levels[id] or 0
            local selected=saved.role==id
            local next_cost=Rules.training[lv+1]
            local desc=labels[c.skill]..' +'..math.floor((c.levels[lv] or 0)*100+0.5)..'%'
            if next_cost then desc=desc..'，下级 +'..math.floor(c.levels[lv+1]*100+0.5)..'%' end
            add(id,c.name..' Lv.'..lv,'char_'..id,'rare',selected,saved.roles[id] and 0 or c.cost,desc,selected and next_cost)
        end
    else
        for id,n in y3.util.sortPairs(Rules.exploration) do
            add(id,id=='clue' and '线索感知' or '搜索速度','ui_bag','uncommon',saved.explore==id,0,
                '提高 '..math.floor(n*100+0.5)..'%，同一时间只能选择一项。')
        end
    end
    return rows
end
return Page
