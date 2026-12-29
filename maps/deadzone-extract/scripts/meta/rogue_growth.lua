local ROOT = (...):match('^(.*)scripts%.') or ''
local Config = require(ROOT .. 'configs.rogue_growth')
local Characters = require(ROOT .. 'configs.meta_unlocks').CHARACTERS
local Store = require(ROOT .. 'scripts.meta.platform_store')
local Products = require(ROOT .. 'configs.platform_store')
local Archive = require(ROOT .. 'scripts.meta.archive_system')
local Hud = require(ROOT .. 'scripts.ui.hud_bridge')
local Growth = {}

local function copy(t)
    local out={}
    for k,v in next,t do out[k]=type(v)=='table' and copy(v) or v end
    return out
end

function Growth.profile(old)
    local r=old or {}
    if r.points==nil then r.points=0 end
    for _,key in ipairs({'maps','codex','achievements','counters'}) do
        if r[key]==nil then r[key]={} end
    end
    r.starters=r.starters or {}
    r.roles=r.roles or {}
    r.levels=r.levels or {}
    r.unlocked_titles=r.unlocked_titles or {}
    r.starter=r.starter or 1
    r.role=r.role or Config.default_role
    return r
end

-- 旧版存档没有成长字段。只在视图副本上补齐，打开界面不会写档。
function Growth.view(p)
    local saved=p.profile.roguelike
    if saved==nil then return Growth.profile() end
    local view={}
    for k,v in next,saved do view[k]=v end
    return Growth.profile(view)
end

function Growth.describe(p)
    local r=Growth.view(p)
    local lines={'撤离积分 '..r.points..'  已选 '..Config.starters[r.starter].name..' / '..Config.roles[r.role].name..
        ' Lv.'..(r.levels[r.role] or 0)..' / '..(r.explore or '未选探索倾向')}
    for i,cfg in ipairs(Config.starters) do
        lines[#lines+1]=i..' '..cfg.name..(r.starters[cfg.id] and ' 已解锁' or ' '..cfg.cost..'分')
    end
    Hud.notify(p.player,table.concat(lines,'  '))
    local roles={}
    for id,cfg in y3.util.sortPairs(Config.roles) do
        roles[#roles+1]=id..' '..cfg.name..(r.roles[id] and ' 已解锁' or ' '..cfg.cost..'分')
    end
    Hud.notify(p.player,table.concat(roles,'  '))
    Hud.notify(p.player,'-starter 编号 / -role 英文名 解锁并选择，已解锁可免费切换。-train 提升当前角色，-explore clue 或 search 选择探索倾向。')
end

-- 在副本上扣分。写档失败时回滚，既不改变选择也不扣余额。
function Growth.change(p, action, arg)
    local old=p.profile.roguelike
    local r=Growth.profile(old and copy(old))
    local cost,label=0
    if action=='starter' then
        local i=tonumber(arg)
        local cfg=Config.starters[i]
        if not cfg then return false,'请用 -growth 查看可选武器。' end
        if not r.starters[cfg.id] then cost=cfg.cost end
        r.starters[cfg.id],r.starter,label=true,i,cfg.name
    elseif action=='role' then
        local role=Config.roles[arg]
        if not role then return false,'请用 -growth 查看可选角色。' end
        if not r.roles[arg] then cost=role.cost end
        r.roles[arg],r.role,label=true,arg,role.name
    elseif action=='train' then
        local level=(r.levels[r.role] or 0)+1
        cost=Config.training[level]
        if not cost then return false,'当前角色已满级。' end
        r.levels[r.role],label=level,Config.roles[r.role].name..' Lv.'..level
    elseif action=='explore' then
        if not Config.exploration[arg] then return false,'请选择 clue 线索或 search 搜索。' end
        r.explore,label=arg,arg=='clue' and '扩大线索感知' or '加快开箱'
    else
        return false,'未知成长操作'
    end
    if r.points<cost then return false,'需要 '..cost..' 分，当前 '..r.points..' 分。' end
    r.points=r.points-cost
    p.profile.roguelike=r
    if not Archive.save_profile(p.player,p.profile) then
        p.profile.roguelike=old
        return false,'保存失败，本次变更已撤销。'
    end
    return true,label..'，消耗 '..cost..' 分，剩余 '..r.points..' 分。'
end

function Growth.pack(p)
    local product=Store.has_sku(p.player,Config.pack) and Products.get(Config.pack)
    return Config.bag_slots+(product and product.bag_slots or 0),product and product.accessory_slots or 0
end

function Growth.prepare(p, weapon, armor)
    local r=Growth.view(p)
    local c=Config.roles[r.role]
    local starter=Config.starters[r.starter]
    p.class_id,p.class_cfg,p.class_kit_granted=r.role,Characters[r.role].bonuses,false
    p.growth={[c.skill]=c.levels[r.levels[r.role] or 0] or 0}
    if r.explore then p.growth[r.explore]=Config.exploration[r.explore] end
    p.bag_limit,p.growth.slots=Growth.pack(p)
    p.bag,p.weapons,p.ammo,p.throwables,p.safe_box={},{},{},{},{}
    for _,id in ipairs(Config.supplies) do
        p.bag[#p.bag+1]={kind=id.kind,id=id.id,owner_pid=p.player_id}
    end
    p.safe_limit,p.self_revive_charges=0,0
    p.boosters={}
    assert(weapon.equip(p,starter.id,1,true,starter.attachments and copy(starter.attachments)))
    p.weapons[1].loan=true
    assert(armor.equip(p,Config.armor))
end
return Growth
