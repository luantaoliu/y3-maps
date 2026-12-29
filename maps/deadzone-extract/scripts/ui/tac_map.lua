--[[
    战术地图（M）：本局街道、片区风险、队友、撤离点和已发现的地点
    ================================================================
    - 街道按本局布局现画：同类格子先合并成大矩形，再分批创建，第一次打开时才建。
    - 只画街巷和地标，不画楼内通道，留给玩家自己发现。
    - 安全屋和警报闸门要走近才会标出来，情报中心二级开局就全标。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Plan = require(ROOT .. 'scripts.core.evacuation_plan')
local Crates = require(ROOT .. 'scripts.core.airdrop_and_crates')
local CityBlocks    = require(ROOT .. 'configs.city_blocks')
local MapZones      = require(ROOT .. 'configs.map_zones')
local ExpeditionCfg = require(ROOT .. 'configs.expedition')
local State         = require(ROOT .. 'scripts.core.state')
local City          = require(ROOT .. 'scripts.core.city')
local Safehouse     = require(ROOT .. 'scripts.core.safehouse')
local AlarmGates    = require(ROOT .. 'scripts.core.alarm_gates')
local MapMechanics  = require(ROOT .. 'scripts.core.map_mechanics')
local Expedition    = require(ROOT .. 'scripts.core.expedition')
local HudBridge     = require(ROOT .. 'scripts.ui.hud_bridge')
local Style         = require(ROOT .. 'scripts.ui.camp_style')

local TacMap = {}

local SIZE = 864            -- 地图边长（界面像素）
local BATCH, BATCH_GAP = 50, 0.05
local SPOT_RANGE = 1500     -- 走到这么近就算发现
local MAX_MARKS, ROWS = 28, 11
-- 地面类型见 city_generator：1 小巷 2 街道 3 主路。4 地标用单独的方块画，5 室内 6 院子不画
local STREET_HEX = { '6E6558', '8D8472', 'B3A88C' }
local RISK_HEX = { green = '22382F', yellow = '3E3620', red = '46241F' }
local PLAYER_HEX = { '5CC8FF', '8EE07A', 'FFC24A', 'FF8AD0' }

---@type table<integer, table>
local views = {}
local known = {}   -- 全队共享：发现过的安全屋和闸门

-- ============================================================================
-- 街道 → 矩形
-- ============================================================================

---把同类格子合并成尽量大的矩形
---@param class fun(index: integer): any? 返回 nil 的格子不画
---@return table[] { col, row, w, h, kind }，col、row 从 0 起
function TacMap.rects(class)
    local width = City.layout.width
    local kinds, used, list = {}, {}, {}
    for i = 1, width * width do
        kinds[i] = class(i) or false
    end
    for i = 1, width * width do
        local kind = kinds[i]
        if kind and not used[i] then
            local col, w, h = (i - 1) % width, 1, 1
            while col + w < width and kinds[i + w] == kind and not used[i + w] do
                w = w + 1
            end
            local grow = i + width <= width * width
            while grow do
                for k = 0, w - 1 do
                    local at = i + h * width + k
                    if kinds[at] ~= kind or used[at] then
                        grow = false
                        break
                    end
                end
                h = grow and h + 1 or h
            end
            for a = 0, h - 1 do
                for k = 0, w - 1 do
                    used[i + a * width + k] = true
                end
            end
            list[#list + 1] = { col = col, row = (i - 1) // width, w = w, h = h, kind = kind }
        end
    end
    return list
end

---城市坐标 → 地图控件坐标
local function to_map(x, y)
    local layout = City.layout
    local span = layout.width * layout.cell
    local u, v = (x - layout.origin) / span, (y - layout.origin) / span
    return u * SIZE, (City.NORTH < 0 and 1 - v or v) * SIZE
end

local function draw_rect(parent, r, hex, alpha)
    local layout = City.layout
    local x0, y0 = to_map(layout.origin + r.col * layout.cell, layout.origin + r.row * layout.cell)
    local x1, y1 = to_map(layout.origin + (r.col + r.w) * layout.cell, layout.origin + (r.row + r.h) * layout.cell)
    Style.rect(parent, (x0 + x1) / 2, (y0 + y1) / 2, x1 - x0, math.abs(y1 - y0), hex, alpha)
end

---按顺序要画的东西，拆成一条条任务，分批执行
local function land_jobs(view)
    local layout, jobs = City.layout, {}
    for _, r in ipairs(TacMap.rects(function(i) return City.map_cfg.risk[layout.zone[i]] end)) do
        jobs[#jobs + 1] = function() draw_rect(view.land, r, RISK_HEX[r.kind]) end
    end
    for _, r in ipairs(TacMap.rects(function(i) return STREET_HEX[layout.surface[i]] end)) do
        jobs[#jobs + 1] = function() draw_rect(view.land, r, r.kind) end
    end
    -- 只画本来就标在图上的空地；安全屋、事件点不画，免得提前漏底
    for _, key in ipairs({ 'squad_spawn', 'comms_hub', 'extract_tunnel', 'extract_hospital', 'extract_overpass', 'extract_helipad' }) do
        local at = layout.landmarks[key]
        if at then
            jobs[#jobs + 1] = function()
                local x, y = to_map(at.x, at.y)
                Style.rect(view.land, x, y, 46, 46, '8D8472', 70)
            end
        end
    end
    -- 片区名写在各片区的中心
    local sums = {}
    for i, zone in ipairs(layout.zone) do
        local s = sums[zone] or { 0, 0, 0 }
        local x, y = City.cell_center(i)
        sums[zone] = { s[1] + x, s[2] + y, s[3] + 1 }
    end
    for zone, s in y3.util.sortPairs(sums) do
        jobs[#jobs + 1] = function()
            local x, y = to_map(s[1] / s[3], s[2] / s[3])
            Style.label(view.land, x, y, 160, 30, CityBlocks.districts[zone].name, 20, 'F2E8D5', '中')
        end
    end
    return jobs
end

-- ============================================================================
-- 标注
-- ============================================================================

---这名玩家此刻能看到的地点
---@return table[] { icon, name, point, note, hex }
local function places(p)
    local list = {}
    local intel = ExpeditionCfg.building(p.profile, 'intel')
    local function add(icon, name, point, note, hex)
        list[#list + 1] = { icon = icon, name = name, point = point, note = note, hex = hex }
    end
    if State.game_mode_id ~= 'endless_hold' then
        for _, id in ipairs(State.open_exits()) do
            local e = MapZones.EXTRACTION_POINTS[id]
            add('ui_extract', (City.exit_name(e):gsub('撤离点 · ', ' '):gsub('（.-）', '')), City.landmark_point(e.point_key), Plan.description(e), Style.GOOD)
        end
        if State.power_switches_on < State.power_switches_req then
            for _, sw in ipairs(MapMechanics.pending_switches()) do
                add('ui_warning', sw.idx .. ' 号配电箱', sw.point, '合闸后才能撤离', Style.WARN)
            end
        end
        if State.current_map_cfg.rules.require_power_key and not State.power_unlocked then
            add('ui_skull', '守门暴君', City.landmark_point('extract_helipad'), '击杀后解锁停机坪', Style.BAD)
        end
        add('ui_star', '通讯支点', City.landmark_point('comms_hub'), '接入可呼叫空援', Style.GOLD)
        if State.rogue_raid then
            for _, obj in ipairs(Crates.list()) do
                if obj.visible and not obj.gone then
                    add('ui_star', obj.label, obj.point, '前往现场按 F 交互', Style.GOLD)
                end
            end
            for _, site in ipairs(State.rogue_raid.sites) do
                local target = site.destination
                if target and target.visible then
                    add('ui_safehouse', target.label, target.point, '保护幸存者抵达', Style.GOOD)
                end
            end
        end
        for _, site in ipairs(Expedition.known_sites(p)) do
            if not site.done then
                add('ui_medal', site.cfg.name, site.point, site.open and '已开放' or HudBridge.format_time(site.at) .. ' 开放', 'FF9F5A')
            end
        end
    end
    for _, house in ipairs(Safehouse.list()) do
        if house.transit and (known[house] or intel and intel.survey) then
            add('ui_safehouse', house.name, house.point, house.served[p.player_id] and '已领过补给' or '可领补给', '8ED0FF')
        end
    end
    for _, gate in ipairs(AlarmGates.list()) do
        if not gate.opened and (known[gate] or intel and intel.survey) then
            add('ui_alarm', '警报闸门', gate.point, '抄近路，会引来尸潮', Style.BAD)
        end
    end
    return list
end

---走近才算发现；每秒由战斗界面调用一次
function TacMap.discover()
    for _, p in ipairs(State.get_active_players()) do
        local here = p.hero:get_point()
        for _, list in ipairs({ Safehouse.list(), AlarmGates.list() }) do
            for _, spot in ipairs(list) do
                if not known[spot] and spot.point:get_distance_with(here) <= SPOT_RANGE then
                    known[spot] = true
                end
            end
        end
    end
end

-- ============================================================================
-- 界面
-- ============================================================================

local function build(player)
    local canvas, w, h = Style.canvas(player)
    if not canvas then
        return nil
    end
    local view = { nodes = {}, marks = {}, rows = {}, squad = {} }
    local box = Style.box(canvas, w / 2, h / 2, 1260, 940)
    Style.fit(box, math.min(1, w / 1300, h / 980))
    local cover = Style.rect(box, 630, 470, 1268, 948, '100F0E')
    if cover.set_intercepts_operations then cover:set_intercepts_operations(true) end
    Style.frame(box, 630, 470, 1256, 936)
    Style.rect(box, 460, 454, SIZE + 8, SIZE + 8, '95704A')
    Style.rect(box, 460, 454, SIZE, SIZE, '14181A')
    view.box, view.land = box, Style.box(box, 460, 454, SIZE, SIZE)
    local over = Style.box(box, 460, 454, SIZE, SIZE)
    for i = 1, MAX_MARKS do
        local dot = Style.box(over, 0, 0, 40, 40)
        Style.rect(dot, 20, 20, 36, 36, '0E1114', 82)
        view.marks[i] = { dot = dot, icon = Style.icon(dot, 20, 20, 32) }
        dot:set_visible(false)
    end
    for i = 1, 4 do
        local dot = Style.box(over, 0, 0, 34, 34)
        Style.rect(dot, 17, 17, 26, 26, '0E1114')
        Style.rect(dot, 17, 17, 20, 20, PLAYER_HEX[i])
        Style.label(dot, 17, 17, 26, 24, tostring(i), 15, Style.INK, '中')
        view.squad[i] = dot
        dot:set_visible(false)
    end
    view.title = Style.text(box, 238, 912, 420, 36, '', 24, Style.GOLD)
    view.where = Style.text(box, 690, 912, 400, 30, '', 17, Style.TEXT, '右')
    local close = Style.text_button(box, 1190, 912, 84, 36, '关闭 M', 16)
    view.nodes.close = close.btn
    Style.label(box, 1074, 866, 320, 28, '地点与路线', 19, Style.GOLD)
    for i = 1, ROWS do
        local y = 822 - (i - 1) * 56
        view.rows[i] = { back = Style.rect(box, 1078, y, 328, 52, '26211D'), icon = Style.icon(box, 942, y, 38), name = Style.text(box, 1056, y + 11, 176, 24, '', 16, Style.TEXT),
            way = Style.text(box, 1186, y + 11, 104, 24, '', 15, Style.GOOD, '右'), note = Style.text(box, 1100, y - 12, 264, 20, '', 13, Style.DIM) }
    end
    local function legend(x, y, hex, text)
        Style.rect(box, x, y, 18, 18, hex)
        Style.label(box, x + 60, y, 90, 22, text, 14, Style.DIM)
    end
    legend(934, 190, STREET_HEX[3], '主路')
    legend(1050, 190, STREET_HEX[2], '街道')
    legend(1166, 190, STREET_HEX[1], '小巷')
    legend(934, 160, RISK_HEX.green, '低风险')
    legend(1050, 160, RISK_HEX.yellow, '中风险')
    legend(1166, 160, RISK_HEX.red, '高风险')
    Style.label(box, 1078, 112, 324, 44, '楼内通道不在图上。安全屋和警报闸门\n走近后才会标出来。', 14, Style.DIM)
    view.hint = Style.text(box, 1078, 54, 324, 44, '', 14, Style.WARN)
    box:set_visible(false)
    return view
end

function TacMap.refresh(p)
    local view = views[p.player_id]
    if not view or not view.open then
        return
    end
    local here = p.hero:get_point()
    local hx, hy = here:get_x(), here:get_y()
    view.title.set(State.current_map_cfg.name)
    view.where.set('当前位置  ' .. City.district_name(hx, hy))
    local list = places(p)
    for i, mark in ipairs(view.marks) do
        local one = list[i]
        mark.dot:set_visible(one ~= nil)
        if one then
            mark.icon.set(one.icon, one.name)
            mark.dot:set_pos(to_map(one.point:get_x(), one.point:get_y()))
            one.dist = one.point:get_distance_with(here)
        end
    end
    -- 右侧按远近排，撤离点永远在前
    for i, one in ipairs(list) do
        one.order, one.dist = i, one.dist or one.point:get_distance_with(here)
    end
    table.sort(list, function(a, b)
        local ea, eb = a.icon == 'ui_extract', b.icon == 'ui_extract'
        if ea ~= eb then
            return ea
        elseif a.dist ~= b.dist then
            return a.dist < b.dist
        end
        return a.order < b.order
    end)
    for i, row in ipairs(view.rows) do
        local one = list[i]
        row.back:set_visible(one ~= nil)
        if one then
            row.icon.set(one.icon, one.name)
        else
            row.icon.hide()
        end
        row.name.set(one and Style.wrap(one.name, 176, 16, 1) or '', one and one.hex)
        row.way.set(one and City.bearing(hx, hy, one.point:get_x(), one.point:get_y()) or '')
        row.note.set(one and one.note or '')
    end
    for i, dot in ipairs(view.squad) do
        local mate = State.players[i]
        local on = mate ~= nil and not mate.left and mate.alive and not mate.extracted and mate.hero ~= nil and mate.hero:is_alive()
        dot:set_visible(on)
        if on then
            local at = mate.hero:get_point()
            dot:set_pos(to_map(at:get_x(), at:get_y()))
        end
    end
    view.hint.set(State.game_mode_id == 'endless_hold' and '每 5 波清场后可以撤离。'
        or State.extraction.active and ('全队已锁定 '..State.extraction.point_cfg.name)
        or '距城陷 ' .. HudBridge.format_time(math.max(0, State.deadline() - State.elapsed_sec)) .. '，靠近撤离点按 X 呼救。')
end

local function mount(p)
    local ok, view = pcall(build, p.player)
    if not ok then
        log.warn('战术地图创建失败，改用文字路线：' .. tostring(view))
    end
    if not ok or not view then
        return nil
    end
    local pid = p.player_id
    views[pid] = view
    view.nodes.close:add_fast_event('左键-按下', function()
        TacMap.close(State.get_player(pid))
    end)
    local jobs, at = land_jobs(view), 0
    local function batch()
        for _ = 1, BATCH do
            at = at + 1
            if not jobs[at] then
                view.ready = true
                return true
            end
            jobs[at]()
        end
    end
    if not batch() then
        y3.ltimer.loop(BATCH_GAP, function(timer)
            if batch() then
                timer:remove()
            end
        end)
    end
    view.jobs = #jobs
    return view
end

---@return boolean 没有画布可用时返回 false，改走文字路线
function TacMap.toggle(p)
    local view = views[p.player_id] or mount(p)
    if not view then
        return false
    end
    if view.open then
        TacMap.close(p)
    else
        view.open = true
        view.box:set_visible(true)
        TacMap.refresh(p)
    end
    return true
end

function TacMap.close(p)
    local view = p and views[p.player_id]
    if view and view.open then
        view.open = false
        view.box:set_visible(false)
    end
end

---@return table? 界面状态，离线预览和测试用
function TacMap.view(pid)
    return views[pid]
end

return TacMap
