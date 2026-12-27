-- 运行时创建战斗信息栏和个人结算页，保留原有编辑器 HUD。
local ROOT = (...):match('^(.*)scripts%.') or ''
local State = require(ROOT .. 'scripts.core.state')
local City = require(ROOT .. 'scripts.core.city')
local Zones = require(ROOT .. 'configs.map_zones')
local IDs = require(ROOT .. 'configs.resolved_ids')
local Hud = require(ROOT .. 'scripts.ui.hud_bridge')
local Crates = require(ROOT .. 'scripts.core.airdrop_and_crates')
local Balance = require(ROOT .. 'configs.game_balance')
local Style = require(ROOT .. 'scripts.ui.camp_style')
local UI = {}
local views = {}

local function create(parent, kind, x, y, w, h, color, size)
    local node = parent:create_child(kind)
    node:set_ui_size(w, h)
    node:set_pos(x, y)
    if kind == '文本' then
        Style.align(node)
        node:set_font_size(size or 17)
        node:set_text_color_hex(color, 100)
    elseif kind == '按钮' then
        Style.skin(node,w,h,color)
    else
        pcall(function() node:set_image_color_hex(color, 100) end)
    end
    return node
end

local function mount(p)
    local canvas
    for _, name in ipairs({'Main', 'panel_2', 'panel_1', 'main', 'canvas'}) do
        local ok, c = pcall(y3.ui.get_ui, p.player, name)
        if ok and c and c.create_child then canvas = c break end
    end
    if not canvas then return end
    local w, h = canvas:get_width(), canvas:get_height()
    if not w or w < 800 then w = 1920 end
    if not h or h < 600 then h = 1080 end
    local v = {}
    views[p.player_id] = v
    v.bar = create(canvas, '图片', w/2, h-60, math.min(1080,w-30), 102, '101B29')
    local bw = math.min(1080,w-30)
    v.top = create(v.bar,'文本',bw/2,81,bw-16,28,'F5C96A',18)
    v.gear = create(v.bar,'文本',bw/2,51,bw-16,28,'F3F6FA')
    v.goal = create(v.bar,'文本',bw/2,21,bw-16,28,'8CE9D0')
    local box = create(canvas,'图片',w/2,h/2,700,440,'101B29')
    box:set_visible(false)
    v.box = box
    v.title = create(box,'文本',350,382,660,58,'F5C96A',32)
    v.stats = create(box,'文本',350,236,660,198,'F3F6FA',20)
    v.status = create(box,'文本',350,112,656,34,'8CE9D0')
    local function button(x, color, text, fn)
        local btn = create(box,'按钮',x,54,260,50,color)
        create(btn,'文本',130,25,252,40,'FFFFFF',19):set_text(text)
        btn:add_fast_event('左键-按下',function() fn(p) end)
    end
    button(206,'087D70','返回营地',function(q) UI.vote(q) end)
    button(494,'34475B','结束本局并退出',function(q) UI.exit(q) end)
end

function UI.start()
    for _,p in y3.util.sortPairs(State.players) do
        if not p.left then
            local ok, err = pcall(mount, p)
            if not ok then log.warn('战斗界面初始化失败：' .. tostring(err)) end
        end
    end
end

local function route(p)
    if p.downed then return '倒地等待救援  ·  队友靠近按 F' end
    if State.game_mode_id == 'endless_hold' then
        return '每 5 波清场后输入 -extract_now 撤离'
    end
    local here = p.hero:get_point()
    local best, direction
    for _,id in ipairs(State.current_map_cfg.extraction_ids) do
        local e = Zones.EXTRACTION_POINTS[id]
        local dest = City.landmark_point(e.point_key)
        local dist = here:get_distance_with(dest)
        if not best or dist < best then
            best = dist
            direction = e.name .. ' ' .. City.bearing(here:get_x(),here:get_y(),dest:get_x(),dest:get_y())
        end
    end
    local nearby = Crates.nearby_label(here)
    local prompt = nearby and ('F 搜索' .. nearby) or 'F 交互'
    if best and best <= Balance.INTERACTION.extract_call_radius then
        prompt = 'X 呼叫撤离    ' .. prompt
    end
    return (direction or '') .. '    M 路线   ' .. prompt
end

function UI.refresh(p, fields)
    local v = views[p.player_id]
    if not v or not v.goal or State.ended then return end
    if p.extracted or not p.alive or not p.hero:is_alive() then
        v.top:set_text(p.extracted and '已撤离  ·  等待队友' or '已阵亡  ·  等待队友')
        v.gear:set_text('')
        v.goal:set_text('全队行动结束后显示个人结算')
        return
    end
    local function get(k) return fields[IDs.ui[k]] or '' end
    v.top:set_text(string.format('%s   ·   %s   ·   击杀 %d   ·   %s   %s',
        State.current_map_cfg.name,get('txt_time_phase'),p.kills or 0,get('txt_heat_info'),get('txt_map_mechanic')))
    v.gear:set_text(string.format('生命 %d   |   %s   |   %s  %s   |   背包 %d/%d   %s',
        math.ceil(p.hero:get_hp()),get('txt_armor_info'),get('txt_weapon_info'),get('txt_ammo_info'),
        #p.bag,p.bag_limit or 8,get('txt_skill_info')))
    local goal = State.extraction.active and get('txt_extract_info') or route(p)
    if State.extraction.active and State.extraction.center_point then
        local here, dest = p.hero:get_point(), State.extraction.center_point
        goal = goal .. '  ·  ' .. City.bearing(here:get_x(),here:get_y(),dest:get_x(),dest:get_y())
    end
    v.goal:set_text(goal .. '   ' .. get('txt_hazard'))
end

function UI.results(ready,total)
    for _,p in y3.util.sortPairs(State.players) do
        local v = views[p.player_id]
        if v and v.status and not p.left then
            local r = p.result or {}
            local count = (p.profile.map_extracts or {})[tostring(State.current_map_id)] or 0
            local record = State.game_mode_id == 'endless_hold'
                and ('无尽最高波次  ' .. (p.profile.best_endless_wave or 0)) or ('本图累计撤离  ' .. count .. ' 次')
            v.bar:set_visible(false)
            v.title:set_text(p.extracted and '撤离成功' or '行动失败')
            v.stats:set_text(string.format('%s   ·   %s\n行动用时 %s      击杀 %d\n营地资金 +$%d      经验 +%d      入仓 %d 件\n%s      余额 $%d\n%s',
                State.current_map_cfg.name, State.game_mode_cfg.name, Hud.format_time(r.seconds or State.elapsed_sec),
                p.kills or 0, r.cash or 0, r.exp or 0, r.items or 0, record, p.profile.cash or 0,
                r.saved and '档案已写入' or '保存未确认，请检查存档设置'))
            v.status:set_text(string.format('%s  ·  返回营地 %d/%d', p.return_ready and '已确认，等待队友' or '全员确认后重开',ready,total))
            v.box:set_visible(true)
        end
    end
end

return UI
