--[[
    无尽阵地死守撤离模式（Endless Hold Mode v1.4）
    ================================================================
    v1.4 核心升级：
    1. 支持整备期自选无尽阵地（-endless_site 1|2|3|4 对应隧道/医院/高架/停机坪）。
    2. 新增波间战地军需补给商店（-ebuy <wall|ammo|turret|emp|shotgun|gatling|med|plate|repair>），
       让无尽局内赚到的 cash_earned 形成滚雪球正循环！
    3. 每 3 波触发随机战术特殊波（疾跑狂潮 / 自爆工兵 / 暗影猎手群），每 5 波保留暴君 + 见好就收撤离窗口；
       且补给枪械改为进背包（空副槽时自动装备），不再强行顶掉玩家喜爱的改枪！
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local EditorIDs        = require(ROOT .. 'configs.editor_ids')
local Rarity           = require(ROOT .. 'configs.rarity')
local Fortifications   = require(ROOT .. 'configs.fortifications')
local LootAndContracts = require(ROOT .. 'configs.loot_and_contracts')
local Weapons          = require(ROOT .. 'configs.weapons')
local MapZones         = require(ROOT .. 'configs.map_zones')
local ModesAndPerks    = require(ROOT .. 'configs.modes_and_perks')
local State            = require(ROOT .. 'scripts.core.state')
local HudBridge        = require(ROOT .. 'scripts.ui.hud_bridge')
local InventorySystem  = require(ROOT .. 'scripts.core.inventory_system')
local WeaponSystem     = require(ROOT .. 'scripts.core.weapon_system')
local ZombieAI         = require(ROOT .. 'scripts.core.zombie_ai')
local PerkSystem       = require(ROOT .. 'scripts.core.perk_system')
local ArchiveSystem    = require(ROOT .. 'scripts.meta.archive_system')

local EndlessMode = {}

EndlessMode.on_check_match_end = nil

local endless = {
    active         = false,
    wave           = 0,
    in_wave        = false,
    extract_open   = false,
    center_point   = nil,
    spawn_angles   = { 0, 90, 180, 270 },
    prep_left      = 0,
}

---根据波次动态构造尸潮构成（每 3 波触发特色突变波，每 5 波触发暴君 Boss）
---@param wave integer
---@return table<string, integer>, string? special_label
local function build_wave_counts(wave)
    local counts = {
        walker = 18 + wave * 6,
        runner = 6 + wave * 3,
    }
    if wave >= 2 then counts.riot = 1 + math.floor(wave * 0.8) end
    if wave >= 3 then counts.boomer = 1 + math.floor(wave * 0.6) end
    if wave >= 4 then counts.hunter = 1 + math.floor(wave * 0.5) end
    if wave >= 5 then counts.screamer = 1 + math.floor(wave * 0.35) end
    if wave % 5 == 0 then
        counts.tyrant = math.max(1, math.floor(wave / 5))
        return counts, '【暴君降临波】'
    end
    if wave % 3 == 0 then
        local roll = math.random(1, 3)
        if roll == 1 then
            counts.runner = (counts.runner or 0) + 12 + wave * 2
            return counts, '【疾跑狂潮波】'
        elseif roll == 2 then
            counts.boomer = (counts.boomer or 0) + 3 + math.floor(wave * 0.4)
            return counts, '【自爆工兵波】'
        else
            counts.hunter = (counts.hunter or 0) + 4 + math.floor(wave * 0.4)
            return counts, '【暗影猎手波】'
        end
    end
    return counts, nil
end

---波间战地军需补给商店（-ebuy <key>，消耗本局赏金 cash_earned）
---@param pdata table
---@param key string
---@return boolean
function EndlessMode.buy_supply(pdata, key)
    if not endless.active or State.game_mode_id ~= 'endless_hold' then
        HudBridge.notify(pdata.player, '战地军需补给站仅在无尽模式可用。')
        return false
    end
    if not key or key == '' then
        HudBridge.notify(pdata.player, string.format('=== 无尽战地补给站（当前本局赏金 $%d）| -ebuy <项> ===', pdata.cash_earned or 0))
        for k, entry in y3.util.sortPairs(ModesAndPerks.ENDLESS_SHOP) do
            HudBridge.notify(pdata.player, string.format('  -ebuy %-8s %s ($%d)', k, entry.name, entry.price))
        end
        return true
    end
    local entry = ModesAndPerks.ENDLESS_SHOP[key]
    if not entry then
        HudBridge.notify(pdata.player, '未知补给项，输入 -ebuy 查看完整清单。')
        return false
    end
    if (pdata.cash_earned or 0) < entry.price then
        HudBridge.notify(pdata.player, string.format('本局赏金不足（需要 $%d，当前 $%d）。', entry.price, pdata.cash_earned or 0))
        return false
    end

    local val = entry.price
    if entry.kind == 'fort' then
        local fcfg = Fortifications.get(entry.item_id)
        val = fcfg and fcfg.value or val
    elseif entry.kind == 'consumable' then
        local ccfg = LootAndContracts.CONSUMABLES[entry.item_id]
        val = ccfg and ccfg.value or val
    end

    if not InventorySystem.add_item(pdata, { kind = entry.kind, id = entry.item_id, value = val }) then
        return false
    end
    pdata.cash_earned = pdata.cash_earned - entry.price
    HudBridge.play_sfx_2d('ui_purchase', pdata.player)
    HudBridge.notify(pdata.player, string.format('|cFF4ADE80已购入 %s（-$%d，剩余赏金 $%d）！|r', entry.name, entry.price, pdata.cash_earned))
    return true
end

---每波结算后自动给每位存活队员空投补给 + 升级枪械池（不强行顶掉已装好枪！）
local function grant_wave_supply(wave)
    local tier = (wave >= 12 and 'legendary')
        or (wave >= 8 and 'epic')
        or (wave >= 4 and 'rare')
        or 'uncommon'
    local gun_pool = Weapons.BY_RARITY[tier] or Weapons.BY_RARITY.uncommon

    for _, pdata in ipairs(State.get_active_players()) do
        pdata.cash_earned = (pdata.cash_earned or 0) + (800 + wave * 450)
        local fort_id = (wave % 2 == 1) and 'wall_riot' or (wave >= 8 and 'turret_gatling' or 'turret_mg')
        local fcfg = Fortifications.get(fort_id)
        if fcfg then
            InventorySystem.add_item(pdata, { kind = 'fort', id = fcfg.id, value = fcfg.value })
        end
        if wave % 3 == 0 and #gun_pool > 0 then
            local gid = gun_pool[math.random(1, #gun_pool)]
            local wcfg = Weapons.get(gid)
            if wcfg then
                if not pdata.weapons[2] or pdata.weapons[2].loan then
                    WeaponSystem.equip(pdata, gid, 2, true)
                else
                    InventorySystem.add_item(pdata, { kind = 'weapon', id = gid, value = wcfg.value })
                    HudBridge.notify(pdata.player, '波次空投武器进背包（-equip 格号换装）：' .. Rarity.format(wcfg.rarity, wcfg.cn_name))
                end
            end
        end
    end
end

---在每满 5 波的窗口期内，全队选择见好就收立即撤离！
function EndlessMode.extract_now()
    if not endless.active or not endless.extract_open then
        HudBridge.broadcast('当前未处于每 5 波的直升机撤离窗口（清完第 5/10/15... 波即可选择登机）！')
        return false
    end
    local mult = 1.0 + endless.wave * 0.12
    endless.active = false
    for _, pdata in ipairs(State.get_active_players()) do
        pdata.extracted = true
        if pdata.profile then
            pdata.profile.best_endless_wave = math.max(pdata.profile.best_endless_wave or 0, endless.wave)
        end
        ArchiveSystem.settle_player(pdata, true, mult)
    end
    HudBridge.broadcast(string.format(
        '|cFF4ADE80【无尽撤离成功！】小队成功守完第 %d 波见好就收（倍率 ×%.2f），满载而归！|r',
        endless.wave, mult
    ))
    if EndlessMode.on_check_match_end then
        EndlessMode.on_check_match_end()
    end
    return true
end

---启动无尽阵地死守模式
function EndlessMode.start()
    local site_id = math.max(1, math.min(4, State.endless_site_id or 1))
    local ecfg = MapZones.EXTRACTION_POINTS[site_id]
    local sp = (ecfg and EditorIDs.get_point(ecfg.point_key, 1)) or EditorIDs.points.squad_spawn

    endless.active       = true
    endless.wave         = 0
    endless.in_wave      = false
    endless.extract_open = false
    endless.center_point = y3.point.create(sp.x, sp.y, sp.z or 0)
    endless.spawn_angles = (ecfg and ecfg.spawn_angles) or { 0, 90, 180, 270 }
    endless.prep_left    = 25

    -- 把全队传送至选定无尽阵地并配发初始工事
    for idx, pdata in ipairs(State.get_active_players()) do
        if pdata.hero and pdata.hero:is_alive() then
            pdata.hero:set_point(y3.point.create(sp.x + (idx - 1) * 120, sp.y, sp.z or 0))
        end
        InventorySystem.add_item(pdata, { kind = 'fort', id = 'wall_riot', value = 900 })
        InventorySystem.add_item(pdata, { kind = 'fort', id = 'turret_mg', value = 2800 })
    end

    HudBridge.set_bgm('bgm_extraction')
    HudBridge.broadcast(string.format(
        '|cFFFACC15=== 【无尽模式·阵地死守】阵地：%s | 25 秒后第 1 波来袭！按 G 架墙炮台，波间可用 -ebuy 买补给！===|r',
        ecfg and ecfg.name or '出生阵地'
    ))

    y3.ltimer.loop(1.0, function(timer)
        if not endless.active or State.ended then
            timer:remove()
            return
        end

        if endless.in_wave then
            if (State.pending_hordes or 0) == 0 and State.count_alive_zombies() <= 0 then
                endless.in_wave = false
                endless.prep_left = ModesAndPerks.MODES.endless_hold.wave_interval
                grant_wave_supply(endless.wave)
                PerkSystem.offer_squad(string.format('无尽第 %d 波防守成功', endless.wave))

                if endless.wave % ModesAndPerks.MODES.endless_hold.extract_every == 0 then
                    endless.extract_open = true
                    HudBridge.broadcast(string.format(
                        '|cFF4ADE80【第 %d 波突破！直升机撤离窗口已开启（%d 秒）】输入 -extract_now 见好就收带走 ×%.2f 收益，或用 -ebuy 补防硬扛下一阶！|r',
                        endless.wave, endless.prep_left, 1.0 + endless.wave * 0.12
                    ))
                else
                    HudBridge.broadcast(string.format(
                        '|cFF38BDF8第 %d 波已清空！输入 -ebuy 用赏金买工事/补给，%d 秒后下一波来袭！|r',
                        endless.wave, endless.prep_left
                    ))
                end
            end
        else
            endless.prep_left = endless.prep_left - 1
            if endless.prep_left <= 0 then
                endless.wave = endless.wave + 1
                endless.in_wave = true
                endless.extract_open = false
                local counts, tag = build_wave_counts(endless.wave)
                HudBridge.play_sfx_2d('night_siren', nil)
                HudBridge.broadcast(string.format('|cFFEF4444【无尽第 %d 波%s来袭！】守住阵地！|r', endless.wave, tag or ''))
                ZombieAI.spawn_horde_staggered(endless.center_point, endless.spawn_angles, counts, 1450)
            end
        end
    end)
end

return EndlessMode
