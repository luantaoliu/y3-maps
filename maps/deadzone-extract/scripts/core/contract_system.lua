--[[
    局内悬赏合同系统（Contract System v1.4）
    ================================================================
    支持 6 类团队悬赏目标 + 完成后连环刷新 + 【弹药紧缺】词缀赏金 +35%：
    - kill_special / search_crates / kill_boss / silent_kill / explosive_kill / deploy_forts
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Fortifications   = require(ROOT .. 'configs.fortifications')
local LootAndContracts = require(ROOT .. 'configs.loot_and_contracts')
local State            = require(ROOT .. 'scripts.core.state')
local HudBridge        = require(ROOT .. 'scripts.ui.hud_bridge')
local InventorySystem  = require(ROOT .. 'scripts.core.inventory_system')
local PerkSystem       = require(ROOT .. 'scripts.core.perk_system')

local ContractSystem = {}

---接取一份局内悬赏合同
---@param contract_id string
---@return boolean
function ContractSystem.accept(contract_id)
    local cfg = LootAndContracts.CONTRACTS[contract_id]
    if not cfg then
        return false
    end
    if State.contracts[contract_id] then
        return false
    end
    State.contracts[contract_id] = {
        cfg       = cfg,
        progress  = 0,
        completed = false,
    }
    if not State.uses_cash() then
        HudBridge.broadcast('【任务已接取】' .. cfg.name .. '，目标 ' .. cfg.target_count .. '，完成获得战术强化。')
        return true
    end
    HudBridge.broadcast(string.format(
        '|cFF38BDF8【悬赏已接取】%s：%s（赏金 $%d）|r',
        cfg.name, cfg.desc, cfg.reward_cash
    ))
    return true
end

---推进某类悬赏进度
---@param objective_type string
---@param amount integer
local function advance(objective_type, amount)
    local chain_list = {}
    for _, cdata in y3.util.sortPairs(State.contracts) do
        if not cdata.completed and cdata.cfg.objective_type == objective_type then
            cdata.progress = cdata.progress + amount
            HudBridge.broadcast(string.format(
                '【悬赏进度】%s：%d / %d',
                cdata.cfg.name, math.min(cdata.progress, cdata.cfg.target_count), cdata.cfg.target_count
            ))
            if cdata.progress >= cdata.cfg.target_count then
                cdata.completed = true
                local fcfg = cdata.cfg.bonus_fort and Fortifications.get(cdata.cfg.bonus_fort)
                local active = State.get_active_players()
                if fcfg and active[1] then
                    InventorySystem.add_item(active[1], { kind = 'fort', id = fcfg.id, value = fcfg.value })
                end
                if not State.uses_cash() then
                    HudBridge.broadcast('【任务完成】' .. cdata.cfg.name .. '，全队获得战术强化。')
                else
                    local total = math.floor(cdata.cfg.reward_cash * State.mutator_mult('contract_cash_mult'))
                    local each_cash = math.floor(total / math.max(1, #active))
                    for _, pdata in ipairs(active) do State.award_cash(pdata, each_cash) end
                    HudBridge.broadcast(string.format(
                        '|cFF4ADE80【悬赏达成！】%s 完成！全队每人获得 +$%d%s，并触发一次战术三选一强化！|r',
                        cdata.cfg.name, each_cash, fcfg and ('，并获得防线补给：' .. fcfg.name) or ''
                    ))
                end
                PerkSystem.offer_squad('完成悬赏：' .. cdata.cfg.name)
                if cdata.cfg.next_contract then
                    chain_list[#chain_list + 1] = cdata.cfg.next_contract
                end
            end
        end
    end
    for _, next_id in ipairs(chain_list) do
        ContractSystem.accept(next_id)
    end
end

function ContractSystem.on_zombie_killed(zdata)
    if not zdata or not zdata.cfg then return end
    if zdata.cfg.is_boss then
        advance('kill_boss', 1)
    elseif zdata.cfg.is_special then
        advance('kill_special', 1)
    end
    if (State.street_heat or 0) < 60 then
        advance('silent_kill', 1)
    end
    local now = y3.game.current_game_run_time()
    if zdata.last_hit_explosive and (now - zdata.last_hit_explosive) <= 2.5 then
        advance('explosive_kill', 1)
    end
end

function ContractSystem.on_crate_searched(pdata, zone_id)
    if zone_id == 'yellow' or zone_id == 'red' then
        advance('search_crates', 1)
    end
end

function ContractSystem.on_fort_deployed()
    advance('deploy_forts', 1)
end

return ContractSystem
