-- 商人面板和聊天指令共用同一份选择。成交时再次验证距离、库存版本和物品归属。
local ROOT = (...):match('^(.*)scripts%.') or ''
local Style = require(ROOT .. 'scripts.ui.camp_style')
local Info = require(ROOT .. 'scripts.ui.item_info')
local Hud = require(ROOT .. 'scripts.ui.hud_bridge')
local Rarity = require(ROOT .. 'configs.rarity')
local Reach = require(ROOT .. 'configs.game_balance').INTERACTION.interact_radius
local State = require(ROOT .. 'scripts.core.state')
local Channel = require(ROOT .. 'scripts.core.channel')
local Economy = require(ROOT .. 'scripts.core.economy')
local UI = {}
local ROWS = 6

local function cost_text(cost, target)
    if cost.type=='barter' then
        return string.format('%s及以上 ×%d，交换值 ≥ %d', Rarity.get(cost.min_rarity).short, cost.count, target)
    end
    return string.format('%s −%g%%', cost.type=='hp_max_pct' and '生命上限' or '当前生命', cost.value*100)
end

local function label(offer)
    local info = Info.of(offer.item)
    return Rarity.get(info.rarity).short .. ' · ' .. info.name .. '  /  '
        .. (offer.sold and '已售出' or cost_text(offer.cost, offer.target))
end

local function selected(s, item)
    for i, entry in ipairs(s.selected) do if entry==item then return i end end
end

function UI.close(p)
    if p.merchant_view then p.merchant_view.box:set_visible(false) end
    p.merchant_session = nil
end

local function available(p, s)
    return s and not s.shop.closed and State.ready(p)
        and p.hero:get_point():get_distance_with(s.shop.point)<=Reach
end

local function draw(p, announce)
    local s, v = p.merchant_session, p.merchant_view
    if not available(p,s) then return UI.close(p) end
    local shop, total = s.shop, 0
    for _, item in ipairs(s.selected) do total = total + Economy.calc_value(item) end
    local hint = '选择商品后确认。易物只收勾选的装备，包含枪上配件，不找零。'
    if s.index then
        local q, reason = shop:quote(p, s.index, s.selected)
        if not q then
            hint = reason
        elseif q.hp then
            hint = string.format('成交后生命 %g / %g，降低的上限本局不恢复。', q.hp, q.cap)
        else
            hint = '确认交出所选物品及其配件，无找零。'
        end
    end
    local r = shop.config.reroll
    local refresh = r and r.enabled and string.format('刷新 %d/%d  %s', shop.rerolls, r.max_rerolls,
        cost_text(r.cost, r.cost.target_value))
    if not v then
        if announce then
            for i, offer in ipairs(shop.offers) do Hud.notify(p.player, i .. '  ' .. label(offer)) end
            if refresh then Hud.notify(p.player, '-reroll  ' .. refresh) end
            Hud.notify(p.player, '-trade 商品号，-offer 背包格号，-confirm 成交。')
        end
        Hud.notify(p.player, hint .. '  已选 ' .. #s.selected .. ' 件，交换值 ' .. total)
        return
    end
    v.box:set_visible(true)
    v.hint.set(hint)
    v.summary.set(string.format('已选 %d 件   交换值 %g', #s.selected, total))
    v.refresh.btn:set_visible(not not refresh)
    if refresh then v.refresh.label.set(refresh) end
    v.refresh.tint(s.index=='reroll')
    v.confirm.label.set(s.index=='reroll' and '确认刷新全队库存' or '确认交易')
    for i=1,ROWS do
        local pos = (s.page-1)*ROWS+i
        local offer, button = shop.offers[pos], v.goods[i]
        button.btn:set_visible(offer~=nil)
        if offer then
            button.label.set(label(offer))
            button.tint(s.index==pos)
            button.enable(not offer.sold)
        end
        local j = (s.bag_page-1)*ROWS+i
        local item, row = p.bag[j], v.items[i]
        row.btn:set_visible(item~=nil)
        if item then
            local ok = Economy.eligible(p,item)
            row.label.set(j .. '  ' .. Info.of(item).name .. '  /  ' .. (ok and Economy.calc_value(item) or '不可交换'))
            row.enable(ok)
            row.tint(selected(s,item)~=nil)
        end
    end
end

function UI.action(p, action, index)
    local s = p.merchant_session
    if not available(p,s) then
        UI.close(p)
        return Hud.notify(p.player, '请在商人附近按 F 查看商品。')
    end
    if Channel.is_busy(p) or y3.game.current_game_run_time() < p.pinned_until then return end
    local shop = s.shop
    if s.revision ~= shop.revision then
        UI.open(p, shop)
        return Hud.notify(p.player, '队友已刷新商品，请重新选择。')
    end
    if action=='buy' then
        local offer = shop.offers[index]
        if not offer or offer.sold then return Hud.notify(p.player, '无此商品或已售出。') end
        s.index, s.selected = index, {}
    elseif action=='reroll' then
        s.index, s.selected = 'reroll', {}
    elseif action=='offer' then
        local item = p.bag[index]
        if not Economy.eligible(p,item) then return Hud.notify(p.player, '只能选择自己的可交换装备。') end
        local i = selected(s,item)
        if i then table.remove(s.selected,i) else table.insert(s.selected,item) end
    elseif action=='confirm' then
        if not s.index then return Hud.notify(p.player, '请先选择商品或刷新。') end
        local ok, reason = shop:trade(p, s.index, s.selected, s.revision)
        if not ok then return Hud.notify(p.player, reason) end
        Hud.notify(p.player, s.index=='reroll' and '已刷新全队库存。' or '成交，物品已放入背包。')
        return UI.open(p, shop)
    elseif action=='page' then
        s.page = s.page % math.max(1, math.ceil(#shop.offers/ROWS)) + 1
    elseif action=='bag_page' then
        s.bag_page = s.bag_page % math.max(1, math.ceil(#p.bag/ROWS)) + 1
    end
    draw(p)
end

local function build(p)
    local canvas, w, h = Style.canvas(p.player)
    if not canvas then return end
    local box = Style.box(canvas,w/2,h/2,920,610)
    Style.fit(box,math.min(1,w/1100,h/740))
    local bg = Style.rect(box,460,305,920,610,'100F0E')
    if bg.set_intercepts_operations then bg:set_intercepts_operations(true) end
    Style.frame(box,460,305,920,610)
    local function button(x,y,width,text,fn)
        local b = Style.text_button(box,x,y,width,42,text,16)
        b.btn:add_fast_event('左键-按下',function()
            if p.merchant_session then fn() end
        end)
        return b
    end
    local v = {box=box, goods={}, items={}}
    Style.label(box,195,565,330,40,'神秘商人  /  全队共享库存',22,Style.GOLD)
    v.summary = Style.text(box,660,565,330,36,'',18,Style.TEXT)
    v.close = button(862,565,66,'关闭',function() UI.close(p) end)
    for i=1,ROWS do
        v.goods[i] = button(255,505-(i-1)*50,450,'',function()
            UI.action(p,'buy',(p.merchant_session.page-1)*ROWS+i)
        end)
        v.items[i] = button(694,505-(i-1)*50,390,'',function()
            UI.action(p,'offer',(p.merchant_session.bag_page-1)*ROWS+i)
        end)
    end
    button(255,196,450,'商品翻页',function() UI.action(p,'page') end)
    button(694,196,390,'背包翻页',function() UI.action(p,'bag_page') end)
    v.hint = Style.text(box,460,136,850,42,'',17,Style.WARN)
    v.refresh = button(255,65,450,'',function() UI.action(p,'reroll') end)
    v.confirm = button(694,65,390,'确认交易',function() UI.action(p,'confirm') end)
    return v
end

function UI.open(p, shop)
    if not p.merchant_view then p.merchant_view = build(p) end
    p.merchant_session = {shop=shop, revision=shop.revision, selected={}, page=1, bag_page=1}
    draw(p,true)
end

function UI.tick(p)
    local s = p.merchant_session
    if not s then return end
    if not available(p,s) then return UI.close(p) end
    if p.merchant_view and s.revision == s.shop.revision then draw(p) end
end

return UI
