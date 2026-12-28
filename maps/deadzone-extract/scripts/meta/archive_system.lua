--[[
    局外云存档与撤离结算系统（Archive System）
    ================================================================
    基于 Y3 官方 y3.save_data：
    - 持久化营地现金、武器库收藏、安全箱格数、背包格数、累计撤离次数。
    - 撤离成功：带走全部背包、身上枪械与安全箱（乘以撤离点倍率）。
    - 撤离失败/团灭：仅保底结算安全箱内物品，避免 30 分钟白打。
    - 队友带回阵亡者标记物品时，自动返还给原主人档案。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local MetaUnlocks     = require(ROOT .. 'configs.meta_unlocks')
local EditorIDs       = require(ROOT .. 'configs.resolved_ids')
local Weapons         = require(ROOT .. 'configs.weapons')
local MapsRoster      = require(ROOT .. 'configs.maps_roster')
local ModesAndPerks   = require(ROOT .. 'configs.modes_and_perks')
local State           = require(ROOT .. 'scripts.core.state')
local HudBridge       = require(ROOT .. 'scripts.ui.hud_bridge')
local PlatformStore   = require(ROOT .. 'scripts.meta.platform_store')

local Store = require(ROOT .. 'scripts.meta.profile_store')
local Missions = require(ROOT .. 'scripts.meta.missions')
local ArchiveSystem = {}

local function default_profile()
    return {
        version           = 6,
        cash              = 3500,   -- 初始营地资金
        map_exp           = 0,      -- KK 平台地图累计经验（团灭也加，防挫败）
        safe_slots        = 2,      -- 初始安全箱 2 格（可升级至 6 格）
        bag_slots         = 8,      -- 兼容旧字段（实际由 equipped_backpack 动态算）
        equipped_backpack = 'canvas_sling', -- 当前穿戴的 5 档战术背包
        selected_char     = 'assault',      -- 当前出战角色
        unlocked_chars    = { assault = true, engineer = true },
        unlocked_guns     = {},             -- 首页已解锁军械库蓝图
        talents            = { vitality = 0, mobility = 0, gunsmith = 0, fort_mastery = 0, scavenger = 0 },
        armory_level       = 1,
        tactical_rig_level = 1,      -- 避难所携行挂具（全背包永久叠加格数）
        bp_claimed_free    = {},     -- 赛季战令免费线已领记录
        bp_claimed_prem    = {},     -- 赛季战令高级线已领记录
        title_tag          = nil,    -- 永久荣誉称号
        raids_played      = 0,
        raids_won         = 0,
        total_kills       = 0,
        best_single_loot  = 0,
        best_endless_wave = 0,
        first_clears      = {},     -- 各城市首次撤离奖励是否已领，键为地图编号
        map_extracts      = { ['1'] = 0, ['2'] = 0, ['3'] = 0 },
        stash_items       = {},     -- 【60格营地永久实物仓库】：防爆墙/炮台/枪械/护甲撤离原样囤这里！
        stash_guns        = { 'glock19' },
        owned_backpacks   = { canvas_sling = true },
        base              = {},     -- 设施编号 → 等级
        materials         = { 0, 0, 0 },
        counters          = {},     -- 任务与成就的累计计数，见 configs/missions.lua
        achv              = {},     -- 成就编号 → 已领到第几档
    }
end

---旧档案升级。v4 的首通按 N1~N5 记录，现在一图一难度，按撤离记录折算，
---已经打通过的城市不会重复发首通奖励，也不影响其他进度。
---@param data table
---@return table
local function migrate(data)
    if not data.first_clears then
        data.first_clears = {}
        for map_id, count in y3.util.sortPairs(data.map_extracts or {}) do
            if count > 0 then
                data.first_clears[tostring(map_id)] = true
            end
        end
    end
    -- v5 → v6：设施从「建了没有」改为等级，背包可以囤多个，成就从旧的累计数据起步
    data.base = data.base or {}
    for id, built in y3.util.sortPairs(data.base) do
        data.base[id] = built == true and 1 or tonumber(built) or nil
    end
    data.materials = data.materials or { 0, 0, 0 }
    data.owned_backpacks = data.owned_backpacks or { canvas_sling = true, [data.equipped_backpack or 'canvas_sling'] = true }
    data.counters = data.counters or { kills = data.total_kills or 0, raids = data.raids_played or 0, extracts = data.raids_won or 0 }
    data.achv = data.achv or {}
    data.version = 6
    return data
end

---读取玩家局外档案（开发模式下存档槽未开启时安全回退默认档案）
---@param player Player
---@return table
function ArchiveSystem.load_profile(player)
    local slot = EditorIDs.save_slots.profile_table
    local data, ok = Store.load(player, slot)
    if not ok then HudBridge.notify(player, '档案读取异常，本局不覆盖原档。') end
    local profile = ok and type(data) == 'table' and data.version and migrate(data) or default_profile()
    -- Y3 新版本不支持整表覆盖，2~4 号整数槽独立记录战区进度。
    profile.map_extracts = profile.map_extracts or {}
    for id = 1, #MapsRoster.LIST do
        local key = tostring(id)
        local loaded, count = pcall(y3.save_data.load_integer, player, slot + id)
        if loaded and type(count) == 'number' and count > (profile.map_extracts[key] or 0) then
            profile.map_extracts[key] = count
            profile.first_clears[key] = true
        end
    end
    Missions.roll_day(profile, PlatformStore.today())
    return profile
end

---保存玩家局外档案
---@param player Player
---@param profile table
function ArchiveSystem.save_profile(player, profile)
    if not player or not profile then
        return
    end
    local slot = EditorIDs.save_slots.profile_table
    local saved = Store.save(player, slot, profile)
    if not saved then HudBridge.notify(player, '局外档案未保存，请检查 Y3 存档设置。') end
    return saved
end

---结算单个玩家（成功撤离 or 阵亡保底）
---@param pdata table
---@param extracted boolean
---@param extract_mult number
function ArchiveSystem.settle_player(pdata, extracted, extract_mult)
    if pdata.settled then return end
    pdata.settled = true
    local profile = pdata.profile or default_profile()
    profile.raids_played = (profile.raids_played or 0) + 1
    profile.total_kills  = (profile.total_kills or 0) + (pdata.kills or 0)

    local before = profile.cash or 0
    local old_stash = #profile.stash_items
    local gain_cash = pdata.cash_earned or 0

    -- 1. 安全箱物品 100% 保底变现
    for _, item in ipairs(pdata.safe_box) do
        gain_cash = gain_cash + math.floor((item.value or 0) * (extracted and extract_mult or 1.0))
    end

    -- 2. 只有成功撤离才结算背包与身上枪械：
    --    ★ 防爆墙/自动炮台/枪械/护甲/钥匙卡【实物存入营地永久仓库】，供后续攻坚局一次性带出过关！
    --    ★ 纯变现战利品/大红按撤离倍率与【摸金直觉】天赋折算为营地金币，供首页解锁角色/蓝图/大背包/天赋！
    local stored_to_stash = 0
    local scav_mult = 1 + MetaUnlocks.talent_bonus(profile, 'scavenger')
    local plat_cash_mult, plat_exp_mult = PlatformStore.get_reward_multipliers(pdata.player)
    local stash_cap = PlatformStore.get_stash_limit(pdata)
    profile.stash_items = profile.stash_items or {}

    -- 若不幸团灭，检查是否触发 KK 平台【月卡每日首保】或【单局防掉保险卡】
    local insured_death, insure_reason = false, ''
    if not extracted then
        insured_death, insure_reason = PlatformStore.try_consume_death_insurance(pdata)
        if insured_death then
            for _, item in ipairs(pdata.bag) do
                if (not item.owner_pid or item.owner_pid == pdata.player_id) and (item.kind == 'fort' or item.kind == 'weapon' or item.kind == 'armor' or item.kind == 'attachment') and #profile.stash_items < stash_cap then
                    item.insured = true
                    profile.stash_items[#profile.stash_items + 1] = {
                        kind = item.kind, id = item.id, value = item.value,
                        attachments = (item.slot and item.slot.attachments) or item.attachments,
                    }
                    stored_to_stash = stored_to_stash + 1
                end
            end
            for slot = 1, 2 do
                local sw = pdata.weapons[slot]
                if sw and not sw.loan and sw.weapon_id and sw.weapon_id ~= 'glock19' and #profile.stash_items < stash_cap then
                    local wcfg = Weapons.get(sw.weapon_id)
                    sw.insured = true
                    profile.stash_items[#profile.stash_items + 1] = {
                        kind = 'weapon', id = sw.weapon_id, value = wcfg and wcfg.value or 800,
                        attachments = sw.attachments,
                    }
                    stored_to_stash = stored_to_stash + 1
                end
            end
        end
    end

    local city_win = extracted and State.game_mode_id ~= 'endless_hold'
    local cargo_count = 0
    if extracted then
        if pdata.salvage then
            local m = profile.materials
            for i, count in ipairs(pdata.salvage) do m[i] = (m[i] or 0) + count end
            HudBridge.notify(pdata.player, string.format('带回废铁%d / 元件%d / 抗生素%d', table.unpack(pdata.salvage)))
        end
        profile.raids_won = (profile.raids_won or 0) + 1
        if city_win then
            profile.map_extracts = profile.map_extracts or {}
            local mk = tostring(State.current_map_id or 1)
            profile.map_extracts[mk] = (profile.map_extracts[mk] or 0) + 1

            -- 检查是否刚刚解锁下一张战区地图
            local next_map_id = (State.current_map_id or 1) + 1
            if MapsRoster.LIST[next_map_id] then
                local unlocked = MapsRoster.is_unlocked(profile, next_map_id)
                if unlocked and profile.map_extracts[mk] == MapsRoster.LIST[next_map_id].unlock_rule.min_extracts then
                    HudBridge.notify(pdata.player, string.format(
                        '|cFFFACC15【新战区解锁！】已解锁 %s！（%s）|r',
                        MapsRoster.LIST[next_map_id].name, MapsRoster.LIST[next_map_id].unlocks_summary
                    ))
                end
            end
            local saved = pcall(y3.save_data.save_integer, pdata.player,
                EditorIDs.save_slots.profile_table + State.current_map_id, profile.map_extracts[mk])
            if not saved then HudBridge.notify(pdata.player, '撤离次数保存失败，请检查存档槽。') end
        end

        for _, item in ipairs(pdata.bag) do
            if item.kind == 'cargo' and item.id == 'sample' and pdata.exit_id ~= 4 then
                HudBridge.notify(pdata.player, '核心实验样本未从4号停机坪运出，本次无法兑现。')
            elseif item.owner_pid and item.owner_pid ~= pdata.player_id then
                -- 义气带回：归还给原队友档案！
                local orig = State.get_player(item.owner_pid)
                if orig and orig.profile then
                    orig.profile.cash = (orig.profile.cash or 0) + (item.value or 0)
                    ArchiveSystem.save_profile(orig.player, orig.profile)
                    HudBridge.notify(orig.player, string.format('队友替你带回了遗物并变现 +$%d！', item.value or 0))
                end
            elseif (item.kind == 'fort' or item.kind == 'weapon' or item.kind == 'armor' or item.kind == 'attachment') and #profile.stash_items < stash_cap then
                -- 实物（含枪械已装配件）囤进营地仓库！
                profile.stash_items[#profile.stash_items + 1] = {
                    kind = item.kind, id = item.id, value = item.value,
                    attachments = (item.slot and item.slot.attachments) or item.attachments,
                }
                stored_to_stash = stored_to_stash + 1
            else
                cargo_count = cargo_count + (item.kind == 'cargo' and 1 or 0)
                gain_cash = gain_cash + math.floor((item.value or 0) * extract_mult * scav_mult * plat_cash_mult)
            end
        end

        for slot = 1, 2 do
            local sw = pdata.weapons[slot]
            if sw and not sw.loan and sw.weapon_id then
                if sw.weapon_id ~= 'glock19' and #profile.stash_items < stash_cap then
                    local wcfg = Weapons.get(sw.weapon_id)
                    profile.stash_items[#profile.stash_items + 1] = {
                        kind = 'weapon', id = sw.weapon_id, value = wcfg and wcfg.value or 800,
                        attachments = sw.attachments,
                    }
                    stored_to_stash = stored_to_stash + 1
                end
            end
        end
    end

    profile.cash = (profile.cash or 0) + gain_cash
    -- 无论撤离成败都发放 KK 地图经验（杀怪 + 存活时间 + 成功撤离加成）
    local diff_cfg = State.difficulty_cfg
    local exp_gain = math.floor(((pdata.kills or 0) * 4 + (extracted and 180 or 70)) * diff_cfg.exp_mult * plat_exp_mult)
    local old_exp = profile.map_exp or 0
    local old_lv = ModesAndPerks.calc_map_level(old_exp)
    profile.map_exp = old_exp + exp_gain
    local new_lv, new_title = ModesAndPerks.calc_map_level(profile.map_exp)

    if extracted then
        profile.best_single_loot = math.max(profile.best_single_loot or 0, gain_cash)
        local city_key = tostring(State.current_map_id)
        if city_win and not profile.first_clears[city_key] then
            profile.first_clears[city_key] = true
            profile.cash = profile.cash + diff_cfg.first_clear_cash
            if diff_cfg.clear_title then
                profile.title_tag = diff_cfg.clear_title
                pdata.title_tag = diff_cfg.clear_title
            end
            HudBridge.notify(pdata.player, string.format(
                '|cFFFACC15【%s 首次撤离】额外奖励营地资金 +$%d%s！|r',
                State.current_map_cfg.name, diff_cfg.first_clear_cash,
                diff_cfg.clear_title and (' + 永久称号 ' .. diff_cfg.clear_title) or ''
            ))
        end
    end
    Missions.settle(pdata, { extracted = extracted, cash = gain_cash, cargo = cargo_count })
    PlatformStore.sync_battlepass(pdata, old_exp)
    if new_lv > old_lv then
        HudBridge.notify(pdata.player, string.format(
            '|cFF38BDF8【地图等级提升！】升级至 Lv.%d【%s】，解锁永久福利！|r',
            new_lv, new_title
        ))
    end
    pdata.result = {
        seconds = State.elapsed_sec, cash = profile.cash - before, exp = exp_gain,
        items = #profile.stash_items - old_stash, level = new_lv, old_exp = old_exp, tally = pdata.tally,
        claimable = Missions.claimable(profile), saved = ArchiveSystem.save_profile(pdata.player, profile),
    }

    if extracted then
        HudBridge.notify(pdata.player, string.format(
            '|cFF4ADE80【成功撤离】倍率 ×%.2f | 变现 +$%d | 实物入仓(墙/炮台/枪甲) %d 件 | 营地总金币 $%d|r',
            extract_mult, gain_cash, stored_to_stash, profile.cash
        ))
    elseif insured_death then
        HudBridge.notify(pdata.player, string.format(
            '|cFFFACC15%s 虽未能撤离，但 %d 件枪械/防爆墙/炮台已全额寄回营地仓库！安全箱保底 +$%d|r',
            insure_reason, stored_to_stash, gain_cash
        ))
    else
        HudBridge.notify(pdata.player, string.format(
            '|cFFEF4444【未能撤离】背包与装备已遗失，安全箱保底收益 +$%d | 营地总资产 $%d|r',
            gain_cash, profile.cash
        ))
    end
end

return ArchiveSystem
