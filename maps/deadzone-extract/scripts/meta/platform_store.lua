--[[
    KK 对战平台 / Y3 官方商城收费接入、战令里程碑与实时到账系统（Platform Store v1.4）
    ================================================================
    v1.4 核心升级：
    1. 实装赛季战令 Lv.1~10 免费线 + 高级线里程碑自动发放与 -bp 面板查询。
    2. 实装【鎏金指挥官】弹道与称号挂载、【幽蓝战术信号弹】称号、【小队战术支援官】开局弹药箱与全队搜箱光环。
    3. 补齐【战地智能军需助手】双倍开局备弹与修墙/修甲 +30% 全覆盖。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local PlatformStoreCfg = require(ROOT .. 'configs.platform_store')
local LootAndContracts = require(ROOT .. 'configs.loot_and_contracts')
local Fortifications   = require(ROOT .. 'configs.fortifications')
local BaseCfg          = require(ROOT .. 'configs.expedition')
local State            = require(ROOT .. 'scripts.core.state')
local Tuning           = require(ROOT .. 'scripts.core.tuning')
local HudBridge        = require(ROOT .. 'scripts.ui.hud_bridge')

local PlatformStore = {}

PlatformStore.on_store_updated = nil

---@type table<integer, table<string, integer>> pid -> { sku_id = count }
local mock_owned = {}

local function get_server_timestamp()
    local ok, st = pcall(y3.game.get_current_server_time, 8)
    if ok and st and st.timestamp then
        return st.timestamp
    end
    return 0
end

local function get_today_key()
    local ts = get_server_timestamp()
    if ts <= 0 then
        return 'dev_day'
    end
    return tostring(math.floor((ts + 8 * 3600) / 86400))
end

---今天是第几天（东八区），每日任务据此换日；取不到服务器时间时为 0
---@return integer
function PlatformStore.today()
    local ts = get_server_timestamp()
    return ts > 0 and (ts + 8 * 3600) // 86400 or 0
end

---判断玩家是否拥有某项 KK 平台商品（自动兼容永久/限时月卡/次数型 + 本地 mock 测试）
---@param player Player
---@param sku_id string
---@return boolean owned, integer count
function PlatformStore.has_sku(player, sku_id)
    local cfg = PlatformStoreCfg.get(sku_id)
    if not cfg or not player then
        return false, 0
    end
    local pid = player:get_id()
    local mcnt = mock_owned[pid] and mock_owned[pid][sku_id] or 0
    if mcnt > 0 then
        return true, mcnt
    end

    local key = cfg.store_key
    if not key or key <= 0 then
        return false, 0
    end

    if cfg.kind == 'time_limited' then
        local ok, end_ts = pcall(function() return player:get_store_item_end_time(key) end)
        if ok and end_ts and end_ts > get_server_timestamp() then
            return true, 1
        end
        return false, 0
    else
        local ok, cnt = pcall(function() return player:get_store_item_number(key) end)
        if ok and cnt and cnt > 0 then
            return true, cnt
        end
        return false, 0
    end
end

---已拥有的商品里某项特权的数值，没有则返回 default
---@param player Player
---@param field string 商品配置里的字段，如 repair_bonus / squad_search_mult
---@param default number
---@return number
function PlatformStore.perk(player, field, default)
    for _, sku_id in ipairs(PlatformStoreCfg.SKU_ORDER) do
        local value = PlatformStoreCfg.SKUS[sku_id][field]
        if value and PlatformStore.has_sku(player, sku_id) then
            return value
        end
    end
    return default
end

---计算玩家当前营地实物仓库上限（基础 60 格 + 仓储中心最多 50 + 月卡 30 + 扩容卡 60 = 最高 200 格）
---@param pdata table
---@return integer
function PlatformStore.get_stash_limit(pdata)
    local storage = BaseCfg.building(pdata and pdata.profile, 'storage')
    local limit = 60 + (storage and storage.slots or 0)
    if not pdata or not pdata.player then
        return limit
    end
    if PlatformStore.has_sku(pdata.player, 'monthly_pass') then
        limit = limit + (PlatformStoreCfg.SKUS.monthly_pass.stash_slots_add or 30)
    end
    if PlatformStore.has_sku(pdata.player, 'stash_plus60') then
        limit = limit + (PlatformStoreCfg.SKUS.stash_plus60.stash_slots_add or 60)
    end
    return limit
end

---计算平台特权带来的撤离变现倍率与地图经验倍率
---@param player Player
---@return number cash_mult, number exp_mult
function PlatformStore.get_reward_multipliers(player)
    local cash_mult, exp_mult = 1.0, 1.0
    if PlatformStore.has_sku(player, 'monthly_pass') then
        cash_mult = cash_mult * (PlatformStoreCfg.SKUS.monthly_pass.loot_cash_mult or 1.20)
        exp_mult  = exp_mult  * (PlatformStoreCfg.SKUS.monthly_pass.exp_mult or 1.30)
    end
    if PlatformStore.has_sku(player, 'season_battlepass') then
        cash_mult = cash_mult * (PlatformStoreCfg.SKUS.season_battlepass.bonus_cash_rate or 1.10)
        exp_mult  = exp_mult  * (PlatformStoreCfg.SKUS.season_battlepass.exp_mult or 1.20)
    end
    return cash_mult, exp_mult
end

---检查某位角色是否通过 KK 平台直购解锁（双轨解锁入口）
---@param player Player
---@param char_id string
---@return boolean
function PlatformStore.is_char_purchased(player, char_id)
    for _, sku in y3.util.sortPairs(PlatformStoreCfg.SKUS) do
        if sku.unlock_char == char_id and PlatformStore.has_sku(player, sku.id) then
            return true
        end
    end
    return false
end

---同步并自动补发赛季战令 Lv.1~10 里程碑奖励（免费线 + 高级战令线）
---若传入 min_exp_exclusive，仅发放本局新跨越的里程碑档位（避免把历史积压混入单局结算）
---@param pdata table
---@param min_exp_exclusive integer?
---@return integer newly_claimed
function PlatformStore.sync_battlepass(pdata, min_exp_exclusive)
    if not pdata or not pdata.player or not pdata.profile then
        return 0
    end
    local prof = pdata.profile
    prof.bp_claimed_free = prof.bp_claimed_free or {}
    prof.bp_claimed_prem = prof.bp_claimed_prem or {}
    prof.stash_items = prof.stash_items or {}

    local has_prem = PlatformStore.has_sku(pdata.player, 'season_battlepass')
    local exp = prof.map_exp or 0
    local stash_cap = PlatformStore.get_stash_limit(pdata)
    local claimed = 0

    for _, t in ipairs(PlatformStoreCfg.BATTLEPASS_TIERS or {}) do
        local tk = tostring(t.tier)
        if exp >= t.exp_req and (not min_exp_exclusive or t.exp_req > min_exp_exclusive) then
            if not prof.bp_claimed_free[tk] then
                prof.bp_claimed_free[tk] = true
                prof.cash = (prof.cash or 0) + (t.free_cash or 0)
                claimed = claimed + 1
                HudBridge.notify(pdata.player, string.format(
                    '|cFF4ADE80【赛季战令 Lv.%d 免费线达成】获得营地金币 +$%d！|r',
                    t.tier, t.free_cash or 0
                ))
            end
            if has_prem and not prof.bp_claimed_prem[tk] then
                prof.bp_claimed_prem[tk] = true
                prof.cash = (prof.cash or 0) + (t.premium_cash or 0)
                local extra_str = ''
                if t.premium_fort and #prof.stash_items < stash_cap then
                    local fcfg = Fortifications.get(t.premium_fort)
                    if fcfg then
                        prof.stash_items[#prof.stash_items + 1] = { kind = 'fort', id = fcfg.id, value = fcfg.value }
                        extra_str = ' + 仓库工事：' .. fcfg.name
                    end
                end
                if t.premium_title then
                    prof.title_tag = t.premium_title
                    pdata.title_tag = t.premium_title
                    extra_str = extra_str .. ' + 永久称号 ' .. t.premium_title
                end
                claimed = claimed + 1
                HudBridge.notify(pdata.player, string.format(
                    '|cFFFACC15【高级战令 Lv.%d 里程碑！】+$%d%s！|r',
                    t.tier, t.premium_cash or 0, extra_str
                ))
            end
        end
    end
    return claimed
end

---打印赛季战令进度（-bp）
---@param pdata table
function PlatformStore.print_battlepass(pdata)
    if not pdata or not pdata.profile then return end
    PlatformStore.sync_battlepass(pdata)
    local prof = pdata.profile
    local has_prem = PlatformStore.has_sku(pdata.player, 'season_battlepass')
    HudBridge.notify(pdata.player, string.format(
        '=== 死城突围 · 赛季战令（当前经验 %d | %s）===',
        prof.map_exp or 0, has_prem and '高级战令已激活' or '免费线（-open_shop season_battlepass 解锁高级线）'
    ))
    for _, t in ipairs(PlatformStoreCfg.BATTLEPASS_TIERS or {}) do
        local tk = tostring(t.tier)
        local f_st = (prof.bp_claimed_free and prof.bp_claimed_free[tk]) and '已领' or '未达'
        local p_st = (prof.bp_claimed_prem and prof.bp_claimed_prem[tk]) and '已领' or (has_prem and '未达' or '锁')
        HudBridge.notify(pdata.player, string.format(
            '  Lv.%02d (需%d经验) | 免费:$%d[%s] | 高级:$%d%s[%s]',
            t.tier, t.exp_req, t.free_cash or 0, f_st, t.premium_cash or 0,
            t.premium_fort and ('+' .. t.premium_fort) or (t.premium_title or ''), p_st
        ))
    end
end

---团灭时检查是否触发【装备防掉保险】（优先用月卡每日首保，其次自动消耗 1 张平台保险卡）
---@param pdata table
---@return boolean insured, string reason
function PlatformStore.try_consume_death_insurance(pdata)
    if not pdata or not pdata.player then
        return false, ''
    end
    local player = pdata.player
    local prof = pdata.profile or {}

    if PlatformStore.has_sku(player, 'monthly_pass') then
        local today = get_today_key()
        if prof.last_free_insure_day ~= today then
            prof.last_free_insure_day = today
            return true, '【30天月卡·每日首保生效】'
        end
    end

    local has_ticket, cnt = PlatformStore.has_sku(player, 'insurance_ticket')
    if has_ticket and cnt > 0 then
        local pid = player:get_id()
        if mock_owned[pid] and (mock_owned[pid].insurance_ticket or 0) > 0 then
            mock_owned[pid].insurance_ticket = mock_owned[pid].insurance_ticket - 1
        else
            local key = PlatformStoreCfg.SKUS.insurance_ticket.store_key
            if key and key > 0 then
                pcall(function() player:use_store_item(1, key) end)
            end
        end
        return true, '【消耗 1 张装备防掉保险卡】'
    end

    return false, ''
end

---为刚进图或刚在局内充值的玩家应用所有已购 KK 平台特权（幂等安全，可重复调用）
---@param pdata table
function PlatformStore.apply_player_perks(pdata)
    if not pdata or not pdata.player then
        return
    end
    local player = pdata.player
    local prof = pdata.profile or {}
    pdata.applied_skus = pdata.applied_skus or {}

    -- 0. 手感模块：开火循环里会频繁查询，先查好存着
    pdata.owned_modules = {}
    for _, sku_id in ipairs(PlatformStoreCfg.SKU_ORDER) do
        if PlatformStoreCfg.SKUS[sku_id].module and PlatformStore.has_sku(player, sku_id) then
            pdata.owned_modules[sku_id] = true
        end
    end

    -- 1. 新兵特勤首充包
    if PlatformStore.has_sku(player, 'starter_pack') then
        if not prof.claimed_starter_pack then
            local sc = PlatformStoreCfg.SKUS.starter_pack
            prof.claimed_starter_pack = true
            prof.cash = (prof.cash or 0) + sc.grant_cash
            prof.unlocked_guns = prof.unlocked_guns or {}
            prof.unlocked_guns[sc.grant_gun_bp] = true
            if prof.equipped_backpack == 'canvas_sling' then
                prof.equipped_backpack = sc.grant_backpack
            end
            prof.owned_backpacks = prof.owned_backpacks or {}
            prof.owned_backpacks[sc.grant_backpack] = true
            HudBridge.notify(player, '|cFFFACC15【首充礼包到账！】获得 13格突击背包、M4A1蓝图、安全箱+1格 与 $10,000！|r')
        end
        if not pdata.applied_skus.starter_pack then
            pdata.applied_skus.starter_pack = true
            pdata.safe_limit = (pdata.safe_limit or 2) + PlatformStoreCfg.SKUS.starter_pack.safe_slots_add
        end
    end

    -- 2. 黑边安全箱终极扩容 +2 格
    if PlatformStore.has_sku(player, 'safe_box_plus2') and not pdata.applied_skus.safe_box_plus2 then
        pdata.applied_skus.safe_box_plus2 = true
        pdata.safe_limit = (pdata.safe_limit or 2) + PlatformStoreCfg.SKUS.safe_box_plus2.safe_slots_add
    end

    -- 3. 战地智能军需助手（开局备弹翻倍 + 修墙/修甲效率 +30%）
    if PlatformStore.has_sku(player, 'auto_utility') and not pdata.applied_skus.auto_utility then
        pdata.applied_skus.auto_utility = true
        for aid, acfg in y3.util.sortPairs(LootAndContracts.AMMO) do
            local cur = pdata.ammo[aid] or 0
            local bonus = math.max(acfg.pack_amount, math.floor(cur * (PlatformStoreCfg.SKUS.auto_utility.starter_ammo_mult - 1)))
            pdata.ammo[aid] = math.min(math.floor(acfg.max_carry * Tuning.final(pdata, 'ammo_cap')), cur + bonus)
        end
    end

    -- 4. 小队战术支援官（开局送 1 个战术弹药箱供全队共用 + 全队搜箱提速 10%）
    if PlatformStore.has_sku(player, 'squad_logistics') and not pdata.applied_skus.squad_logistics then
        pdata.applied_skus.squad_logistics = true
        if #pdata.bag < pdata.bag_limit then
            pdata.bag[#pdata.bag + 1] = { kind = 'fort', id = 'ammo_box', value = 1100, owner_pid = pdata.player_id }
        end
        HudBridge.broadcast(string.format('|cFF38BDF8★ 小队战术支援官 %s 已激活全队光环：全员搜箱提速 10%%，并携带额外战术弹药箱！|r',
            player:get_name()))
    end

    -- 5. 鎏金指挥官 / 幽蓝黑鹰专属称号与外观
    if PlatformStore.has_sku(player, 'skin_gold_tracer') and not pdata.applied_skus.skin_gold_tracer then
        pdata.applied_skus.skin_gold_tracer = true
        pdata.title_tag = PlatformStoreCfg.SKUS.skin_gold_tracer.title_tag
        HudBridge.broadcast(string.format('|cFFFACC15★ %s 已空降进入死城战区（鎏金曳光弹道已激活）！|r', HudBridge.display_name(pdata)))
    elseif PlatformStore.has_sku(player, 'skin_blackhawk_flare') and not pdata.applied_skus.skin_blackhawk_flare then
        pdata.applied_skus.skin_blackhawk_flare = true
        if not pdata.title_tag then
            pdata.title_tag = PlatformStoreCfg.SKUS.skin_blackhawk_flare.title_tag
        end
        HudBridge.broadcast(string.format('|cFF38BDF8★ %s 已空降进入死城战区（幽蓝战术信号弹已装配）！|r', HudBridge.display_name(pdata)))
    end

    -- 6. 同步赛季战令里程碑
    PlatformStore.sync_battlepass(pdata)
end

---拉起 KK 平台官方商品购买收银台（-open_shop <sku_id>）
---@param pdata table
---@param sku_id string
function PlatformStore.request_buy(pdata, sku_id)
    local cfg = PlatformStoreCfg.get(sku_id)
    if not cfg then
        HudBridge.notify(pdata.player, '未知平台商品 ID：' .. tostring(sku_id))
        return
    end
    if not cfg.store_key or cfg.store_key <= 0 then
        HudBridge.notify(pdata.player, string.format(
            '【开发预览】%s（%s）尚未绑定 KK 后台 StoreKey，暂不可购买。',
            cfg.name, PlatformStoreCfg.price(cfg)
        ))
        return
    end
    pdata.player:open_platform_shop(cfg.store_key)
end

---开发模式免充模拟购买（-mock_pay <sku_id>）
---@param pdata table
---@param sku_id string
function PlatformStore.mock_purchase(pdata, sku_id)
    if not require(ROOT .. 'configs.game_balance').debug_commands then return false end
    local cfg = PlatformStoreCfg.get(sku_id)
    if not cfg then
        HudBridge.notify(pdata.player, '未知商品 ID，输入 -mall 查看全部可测商品。')
        return false
    end
    local pid = pdata.player_id
    mock_owned[pid] = mock_owned[pid] or {}
    mock_owned[pid][sku_id] = (mock_owned[pid][sku_id] or 0) + 1
    PlatformStore.apply_player_perks(pdata)
    if PlatformStore.on_store_updated then PlatformStore.on_store_updated(pdata) end
    HudBridge.play_sfx_2d('ui_purchase', pdata.player)
    HudBridge.notify(pdata.player, string.format(
        '|cFFFACC15【本地模拟充值成功】已激活 %s（%s）— %s|r',
        cfg.name, PlatformStoreCfg.price(cfg), cfg.desc
    ))
    return true
end

---打印 KK 平台商城商品清单（-mall）
---@param pdata table
function PlatformStore.print_mall(pdata)
    HudBridge.notify(pdata.player, '=== KK 平台官方商城清单（-open_shop <id> 拉起支付 | -bp 查看赛季战令）===')
    for _, sku_id in ipairs(PlatformStoreCfg.SKU_ORDER) do
        local cfg = PlatformStoreCfg.SKUS[sku_id]
        local owned, cnt = PlatformStore.has_sku(pdata.player, sku_id)
        local tag = owned and (cfg.kind == 'consumable' and string.format('[持有×%d]', cnt) or '[已拥有]') or '['..PlatformStoreCfg.price(cfg)..']'
        HudBridge.notify(pdata.player, string.format('  %s %s (%s) — %s', tag, cfg.name, cfg.id, cfg.desc))
    end
end

---启动 KK 平台实时充值监听
function PlatformStore.start()
    y3.game:event('玩家-平台道具变化', function(trg, data)
        local player = data.player
        if not player then return end
        local pdata = State.get_player(player:get_id())
        if not pdata then return end
        PlatformStore.apply_player_perks(pdata)
        if PlatformStore.on_store_updated then PlatformStore.on_store_updated(pdata) end
        HudBridge.play_sfx_2d('ui_purchase', player)
        HudBridge.notify(player, '|cFFFACC15【KK 平台商品实时到账！】相关特权、战令奖励与扩容已立即生效！|r')
    end)
end

return PlatformStore
