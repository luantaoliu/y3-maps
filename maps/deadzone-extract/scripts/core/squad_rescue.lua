--[[
    倒地流血救援、阵亡遗物掉落与全队胜负结算系统（Squad Rescue）
    ================================================================
    - 血量归零时不会立刻退场，而是先进入 35 秒倒地流血状态，
      队友靠近按 F（或自动靠近）读条 4 秒即可拉起，强化合作救援感。
    - 全部队员均已撤离或阵亡时自动结束对局并结算局外云存档。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local GameBalance   = require(ROOT .. 'configs.game_balance')
local State         = require(ROOT .. 'scripts.core.state')
local EventBus      = require(ROOT .. 'scripts.core.event_bus')
local HudBridge     = require(ROOT .. 'scripts.ui.hud_bridge')
local ArchiveSystem = require(ROOT .. 'scripts.meta.archive_system')

local WeaponSystem = require(ROOT .. 'scripts.core.weapon_system')
local SquadRescue = {}

---检查整局是否结束（所有玩家都已撤离或彻底阵亡）
function SquadRescue.check_match_end()
    if State.ended then
        return
    end
    local any_remaining = false
    local extracted_cnt = 0
    for _, pdata in y3.util.sortPairs(State.players) do
        if pdata.extracted then
            extracted_cnt = extracted_cnt + 1
        elseif pdata.alive then
            any_remaining = true
        end
    end

    if not any_remaining then
        State.ended = true
        local victory = extracted_cnt > 0
        HudBridge.broadcast(victory
            and string.format('|cFF4ADE80【行动结束】共 %d 名幸存者成功撤离！|r', extracted_cnt)
            or '|cFFEF4444【全队阵亡】本次行动失败，安全箱物资已自动结算至营地仓库。|r'
        )
        y3.ltimer.wait(4.0, function()
            for _, pdata in y3.util.sortPairs(State.players) do
                if pdata.player then
                    y3.game.end_player_game(pdata.player, pdata.extracted and 'victory' or 'defeat', true)
                end
            end
        end)
    end
end

---让一名倒地玩家彻底阵亡（结算安全箱保底）
---@param pdata table
local function confirm_player_death(pdata)
    pdata.downed = false
    pdata.alive  = false
    local death_pt = (pdata.hero and pdata.hero:is_alive()) and pdata.hero:get_point() or nil
    ArchiveSystem.settle_player(pdata, false, 1.0)
    if death_pt then
        EventBus.emit('player_confirmed_death', { pdata = pdata, point = death_pt })
    end
    if pdata.hero and pdata.hero:is_alive() then
        pdata.hero:remove()
    end
    HudBridge.broadcast(string.format('|cFFEF4444%s 已确认阵亡！安全箱物资已保底结算。|r', pdata.player:get_name()))
    SquadRescue.check_match_end()
end

---尝试由 rescuer 拉起附近倒地的队友（按键 F）
---@param rescuer table
---@return boolean
function SquadRescue.try_revive_nearby(rescuer)
    if not rescuer.alive or rescuer.downed or rescuer.extracted then
        return false
    end
    local rpt = rescuer.hero:get_point()
    for _, ally in y3.util.sortPairs(State.players) do
        if ally.player_id ~= rescuer.player_id and ally.alive and ally.downed and ally.hero then
            if ally.hero:get_point():get_distance_with(rpt) <= GameBalance.PLAYER.revive_range then
                local now = y3.game.current_game_run_time()
                local speed_mult = (rescuer.perk_mods and rescuer.perk_mods.revive_speed_mult) or 1.0
                local class_rev  = (rescuer.class_cfg and rescuer.class_cfg.revive_mult) or 1.0
                local rev_dur = GameBalance.PLAYER.revive_duration * speed_mult * class_rev
                rescuer.busy_until  = now + rev_dur
                rescuer.busy_action = 'revive'
                rescuer.hero:stop()
                HudBridge.broadcast(string.format(
                    '|cFF38BDF8%s 正在急救 %s（%.1f 秒，请其他队友架枪掩护）！|r',
                    rescuer.player:get_name(), ally.player:get_name(), rev_dur
                ))
                y3.ltimer.wait(rev_dur, function()
                    if not State.ready(rescuer) or not ally.alive or not ally.downed
                        or rescuer.hero:get_point():get_distance_with(ally.hero:get_point()) > GameBalance.PLAYER.revive_range then
                        return
                    end
                    ally.downed = false
                    ally.downed_left = 0
                    local max_hp = ally.hero:get_attr('最大生命') or GameBalance.PLAYER.base_max_hp
                    ally.hero:set_hp(math.floor(max_hp * GameBalance.PLAYER.revive_hp_ratio))
                    WeaponSystem.refresh_speed(ally)
                    HudBridge.play_sfx_2d('revive_done', ally.player)
                    HudBridge.broadcast(string.format('|cFF4ADE80%s 成功拉起了 %s！|r', HudBridge.display_name(rescuer), HudBridge.display_name(ally)))
                end)
                return true
            end
        end
    end
    return false
end

---启动倒地判定与流血倒计时循环
function SquadRescue.start()
    -- 拦截致命伤，单人每局一次绷带自救。
    y3.game:event('单位-即将死亡', function(trg, data)
        local u = data.target_unit or data.unit
        local pdata = State.get_player_by_unit(u)
        if not pdata or not pdata.alive or pdata.extracted then
            return
        end

        if not pdata.downed then
            -- 商城加强道具：肾上腺素强心针首次濒死自动注射起身自救！
            if (pdata.self_revive_charges or 0) > 0 then
                pdata.self_revive_charges = pdata.self_revive_charges - 1
                local max_hp = u:get_attr('最大生命') or GameBalance.PLAYER.base_max_hp
                u:set_hp(math.floor(max_hp * GameBalance.PLAYER.self_revive_hp_ratio))
                HudBridge.broadcast(string.format(
                    '|cFFFACC15【肾上腺素触发！】%s 濒死自动注射强心针，瞬间起身恢复 55%% 生命！|r',
                    pdata.player:get_name()
                ))
                return
            end
            pdata.downed      = true
            pdata.busy_action, pdata.busy_until = nil, 0
            pdata.downed_left = GameBalance.PLAYER.downed_bleed_seconds
            u:set_hp(1)
            u:set_attr('移动速度', GameBalance.PLAYER.downed_move_speed) -- 倒地极慢爬行
            HudBridge.spawn_vfx('downed_marker', u, { time = GameBalance.PLAYER.downed_bleed_seconds })
            HudBridge.play_sfx_2d('ally_downed', nil)
            HudBridge.broadcast(string.format(
                '|cFFFF5252%s 重伤倒地！剩余流血 %d 秒，快靠近按 F 急救！|r',
                HudBridge.display_name(pdata), GameBalance.PLAYER.downed_bleed_seconds
            ))
        elseif State.human_count == 1 and not pdata.solo_rescue_used
            and pdata.downed_left > GameBalance.PLAYER.downed_bleed_seconds - 5 then
            u:set_hp(1)
        else
            confirm_player_death(pdata)
        end
    end)

    y3.ltimer.loop(1.0, function()
        if not State.started or State.ended then
            return
        end
        for _, pdata in y3.util.sortPairs(State.players) do
            if pdata.alive and pdata.downed then
                pdata.downed_left = pdata.downed_left - 1
                if State.human_count == 1 and not pdata.solo_rescue_used
                    and pdata.downed_left == GameBalance.PLAYER.downed_bleed_seconds - 5 then
                    for i,item in ipairs(pdata.bag) do
                        if item.id == 'bandage' and item.owner_pid == pdata.player_id then
                            table.remove(pdata.bag,i)
                            pdata.solo_rescue_used = true
                            pdata.downed, pdata.downed_left = false, 0
                            pdata.hero:set_hp(math.floor(pdata.hero:get_attr('最大生命')*0.35))
                            WeaponSystem.refresh_speed(pdata)
                            HudBridge.notify(pdata.player,'消耗一条绷带自救，恢复35%生命。本局自救已用尽。')
                            break
                        end
                    end
                end
                if pdata.downed and pdata.downed_left <= 0 then
                    confirm_player_death(pdata)
                end
            end
        end
    end)
end

return SquadRescue
