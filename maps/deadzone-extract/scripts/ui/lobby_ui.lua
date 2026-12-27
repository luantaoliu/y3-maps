--[[
    营地大厅 / 局外成长图形化 UI 桥接层（Lobby UI Bridge）
    ================================================================
    设计原则：
    1. 控件全部按 EditorIDs.ui.lobby_root（默认 'deadzone_lobby'）为根路径查找。
    2. 每个节点都通过 pcall 安全获取：在 Y3 UI 编辑器里只建了哪几个按钮，
       就只激活哪几个，未建的节点静默跳过，绝不报错。
    3. 所有按钮回调统一复用现有业务模块（LobbyMeta / CampShop / StashAndLoadout /
       Base / PlatformStore），与聊天指令完全同源。
    4. 控件命名清单见 docs/09-y3-lobby-ui-guide.md。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local EditorIDs          = require(ROOT .. 'configs.resolved_ids')
local MapsRoster         = require(ROOT .. 'configs.maps_roster')
local ModesAndPerks      = require(ROOT .. 'configs.modes_and_perks')
local MetaUnlocks        = require(ROOT .. 'configs.meta_unlocks')
local ArmorAndThrowables = require(ROOT .. 'configs.armor_and_throwables')
local ExpeditionCfg      = require(ROOT .. 'configs.expedition')
local PlatformStoreCfg   = require(ROOT .. 'configs.platform_store')
local Weapons            = require(ROOT .. 'configs.weapons')
local State              = require(ROOT .. 'scripts.core.state')
local InventorySystem    = require(ROOT .. 'scripts.core.inventory_system')
local Base               = require(ROOT .. 'scripts.meta.base')
local LobbyMeta          = require(ROOT .. 'scripts.meta.lobby_meta')
local CampShop           = require(ROOT .. 'scripts.meta.camp_shop')
local StashAndLoadout    = require(ROOT .. 'scripts.meta.stash_and_loadout')
local PlatformStore      = require(ROOT .. 'scripts.meta.platform_store')

local Style = require(ROOT .. 'scripts.ui.camp_style')
local Art = require(ROOT .. 'configs.camp_art')
local LobbyUI = {}
local MODE_LABELS = {standard='标准搜打撤', blitz='快速撤离', endless_hold='无尽防守'}
local function city_name(cfg) return (cfg.name:gsub('^图%d+ · ', '')) end

LobbyUI.on_toggle_ready = nil
LobbyUI.on_select_map   = nil
LobbyUI.on_select_mode  = nil

local TABS = { 'deploy', 'chars', 'talents', 'stash', 'base', 'mall' }
local TAB_LABELS = {
    deploy  = '出征选图',
    chars   = '角色背包',
    talents = '天赋蓝图',
    stash   = '营地仓库',
    base    = '远征基地',
    mall    = '官方商城',
}
local CHAR_ORDER = { 'assault', 'engineer', 'marksman', 'medic', 'scout', 'demoman', 'vanguard', 'turret_master' }
local TALENT_ORDER = { 'vitality', 'mobility', 'gunsmith', 'fort_mastery', 'scavenger' }
local HIDEOUT_ORDER = { 'safe_box', 'tactical_rig', 'armory_bench' }
local GUN_BP_ORDER = { 'm4a1', 'benelli_m4', 'hk416', 'aa12', 'm249', 'awm', 'scar_h', 'm240b' }
local MODE_ORDER = { 'standard', 'blitz', 'endless_hold' }
local STASH_PAGE_SIZE = 6
local CANVAS_CANDIDATES = { 'Main', 'panel_2', 'panel_1', 'main', 'Panel_1', 'canvas' }

---@type table<integer, table> pid -> { tab = string, stash_page = integer, bound = boolean, nodes = table? }
local ui_state = {}

local function get_state(pid)
    local st = ui_state[pid]
    if not st then
        st = { tab = 'deploy', stash_page = 1, bound = false, nodes = nil }
        ui_state[pid] = st
    end
    return st
end

local function root_path()
    return (EditorIDs.ui and EditorIDs.ui.lobby_root) or 'deadzone_lobby'
end

local function child_path(rel)
    if not rel or rel == '' then
        return root_path()
    end
    return root_path() .. '.' .. rel
end

local function get_node(player, rel)
    if not player then return nil end
    local st = ui_state[player:get_id()]
    local key = rel or ''
    if st and st.nodes and st.nodes[key] then
        return st.nodes[key]
    end
    local ok, node = pcall(y3.ui.get_ui, player, child_path(key))
    if ok and node then
        return node
    end
    return nil
end

local function safe_style(fn)
    pcall(fn)
end

---当 Y3 编辑器里尚未手摆 deadzone_lobby 时，用 y3.ui 动态生成一套可直接点击的营地大厅界面
---@param player Player
---@param st table
local function ensure_fallback_ui(player, st)
    if st.nodes then
        return
    end
    local found, editor_root = pcall(y3.ui.get_ui, player, root_path())
    if found and editor_root then
        return
    end
    local canvas = nil
    for _, name in ipairs(CANVAS_CANDIDATES) do
        local ok, node = pcall(y3.ui.get_ui, player, name)
        if ok and node and node.create_child then
            canvas = node
            break
        end
    end
    if not canvas then
        return
    end

    local nodes = {}
    local W, H = 1620, 940
    local cx, cy = 960, 540
    safe_style(function()
        local cw = canvas:get_width()
        local ch = canvas:get_height()
        if cw and cw >= 800 then cx = cw / 2 end
        if ch and ch >= 600 then cy = ch / 2 end
    end)

    local cover = Style.rect(canvas,cx,cy,cx*2+8,cy*2+8,'091219')
    if cover.set_intercepts_operations then cover:set_intercepts_operations(true) end
    Style.texture(cover,Art.harbor)
    local root = cover:create_child('空节点')
    root:set_ui_size(W,H)
    root:set_pos(cx+4,cy+4)
    local scale = math.min(1,cx*2/1660,cy*2/1000)
    if scale < 1 and root.set_widget_relative_scale then root:set_widget_relative_scale(scale,scale) end
    nodes[''] = cover
    local rect = Style.rect
    local function add_label(parent, rel, x, y, w, h, text, size, hex)
        local lbl = parent:create_child('文本')
        safe_style(function()
            lbl:set_ui_size(w, h)
            lbl:set_pos(x, y)
            lbl:set_font_size(size or 16)
            lbl:set_text_color_hex(hex or 'E2E8F0', 100)
            lbl:set_text(text or '')
        end)
        Style.align(lbl, '左')
        if rel then
            nodes[rel] = lbl
        end
        return lbl
    end

    local function button(parent,rel,x,y,w,h,color)
        local btn = parent:create_child('按钮')
        btn:set_ui_size(w,h)
        btn:set_pos(x,y)
        nodes[rel] = btn
        nodes[rel .. '.skin'] = Style.skin(btn,w,h,color)
        Style.texture(nodes[rel .. '.skin'],color=='1E293B' and Art.steel or Art.bronze)
        return btn
    end

    local function add_btn(parent,rel,x,y,w,h,text,bg,fg)
        local btn = button(parent,rel,x,y,w,h,bg)
        local lbl = add_label(btn,rel .. '.txt',w/2,h/2,w-8,h-2,text or '',
            rel=='btn_ready' and 31 or (rel:find('btn_tab_') and 23 or 16),fg or 'F4F6F3')
        Style.align(lbl)
        return btn,lbl
    end

    local function add_page(rel)
        local page = root:create_child('空节点')
        safe_style(function()
            page:set_ui_size(940,510)
            page:set_pos(840, 462)
        end)
        nodes[rel] = page
        return page
    end

    Style.art(root,810,892,1620,94,Art.steel)
    add_label(root,nil,160,898,240,48,'死城撤离',36,'FFDC92')
    add_label(root,nil,160,866,236,22,'D E A D Z O N E     /     01',14,'D2B792')
    for i,tab in ipairs(TABS) do
        add_btn(root,'btn_tab_' .. tab,333+(i-1)*174,892,172,78,TAB_LABELS[tab])
    end
    Style.align(add_label(root,'txt_header',1450,892,266,68,'',20,'FFDD91'))
    Style.frame(root,148,740,288,116)
    add_label(root,'txt_team',151,760,256,32,'',19,'FFE1A7')
    add_label(root,'txt_wait',151,719,256,32,'',17,'FFC362')
    Style.frame(root,840,488,998,624)
    Style.art(root,840,755,980,72,Art.bronze)
    add_label(root,'section',561,755,360,52,'',27,'FFDB92')
    Style.align(add_label(root,'txt_pick',1050,755,490,40,'',20,'F4E9D2'),'右')
    Style.frame(root,1488,488,258,624)
    Style.art(root,1488,755,244,72,Art.bronze)
    Style.align(add_label(root,nil,1488,755,224,42,'出战干员',22,'FFDB92'))
    rect(root,1488,582,162,244,'987247')
    nodes.portrait = Style.art(root,1488,582,156,238,Art.assault)
    Style.align(add_label(root,'operator',1488,431,235,36,'',21,'FFE2AD'))
    Style.align(add_label(root,'skill',1488,394,235,28,'',17,'8EDCCB'))
    rect(root,1488,366,208,2,'644F39')
    add_label(root,'record',1488,277,208,146,'',18,'E4D9C7')
    add_btn(root,'btn_ready',840,86,340,92,'准备出发','F3BA58','14212B')

    local PW,PH = 940,510
    local p_deploy = add_page('page_deploy')
    for id,cfg in ipairs(MapsRoster.LIST) do
        local key = 'page_deploy.btn_map_' .. id
        local card = button(p_deploy,key,164,431-(id-1)*175,326,158,'1E293B')
        nodes[key .. '.skin'] = rect(card,163,79,326,158,'635448')
        Style.art(card,163,105,318,98,({Art.zone1,Art.zone2,Art.zone3})[id])
        rect(card,163,46,318,84,'211C19')
        add_label(card,key .. '.txt',114,62,192,36,city_name(cfg),24,'FFE5A7')
        Style.align(add_label(card,key .. '.status',251,62,108,30,'',17,'FFF2D2'),'右')
        add_label(card,key .. '.detail',164,25,290,28,'',16,'E3D3BD')
    end
    local function intel(key,y,text,size,color)
        add_label(p_deploy,key,655,y,560,36,text,size,color)
    end
    intel('mission',482,'',30,'FFCA6F')
    intel('brief',435,'',19,'F2E8D5')
    intel('reward',396,'',18,'9FD8CD')
    rect(p_deploy,652,364,564,2,'624730')
    intel(nil,331,'行动模式    /    队长选择，全队均须解锁战区',18,'DFBD86')
    for i,mode in ipairs(MODE_ORDER) do
        local key = 'page_deploy.btn_mode_' .. mode
        local btn = button(p_deploy,key,652,276-(i-1)*69,570,62,'334155')
        add_label(btn,key .. '.txt',112,31,164,32,MODE_LABELS[mode],21,'FFE1AE')
        add_label(btn,key .. '.hint',307,31,274,32,'',17,'F5EEDF')
        Style.align(add_label(btn,key .. '.status',494,31,92,32,'',16,'FFE1AE'),'右')
    end
    intel(nil,74,'整备清单',18,'DFBD86')
    intel('page_deploy.txt_deploy_info',31,'',16,'E8DDCA')

    -- 2. 角色与背包页
    local p_chars = add_page('page_chars')
    add_label(p_chars, nil, 120, PH - 24, 220, 26, '出战角色（点击解锁/切换）', 15, 'DAB781')
    for i, cid in ipairs(CHAR_ORDER) do
        local col = (i - 1) % 4
        local row = math.floor((i - 1) / 4)
        local key = 'page_chars.btn_char_' .. cid
        local card = button(p_chars,key,120+col*232,PH-116-row*145,224,138,'1E293B')
        Style.art(card,45,69,74,122,Art[cid])
        Style.align(add_label(card,key .. '.txt',152,69,134,118,'',17,'FFE3AB'))
    end
    add_label(p_chars, nil, 120, PH - 356, 220, 26, '战术背包（点击购买穿戴）', 15, 'DAB781')
    for i, bid in ipairs(MetaUnlocks.BACKPACK_ORDER) do
        local col = (i - 1) % 3
        local row = math.floor((i - 1) / 3)
        add_btn(p_chars, 'page_chars.btn_bag_' .. bid, 160 + col * 305, PH - 404 - row * 57, 290, 44, '', '1E293B')
    end

    -- 3. 天赋、避难所与枪械蓝图页
    local p_talents = add_page('page_talents')
    add_label(p_talents, nil, 110, PH - 20, 200, 24, '永久天赋', 15, 'DAB781')
    for i, tid in ipairs(TALENT_ORDER) do
        local col = (i - 1) % 3
        local row = math.floor((i - 1) / 3)
        add_btn(p_talents, 'page_talents.btn_talent_' .. tid, 158 + col * 308, PH - 56 - row * 46, 296, 38, '', '1E293B')
    end
    add_label(p_talents, nil, 110, PH - 156, 200, 24, '避难所扩容', 15, 'DAB781')
    for i, uid in ipairs(HIDEOUT_ORDER) do
        add_btn(p_talents, 'page_talents.btn_upgrade_' .. uid, 158 + (i - 1) * 308, PH - 192, 296, 38, '', '1E293B')
    end
    add_label(p_talents, nil, 110, PH - 242, 220, 24, '枪械蓝图（解锁/起装）', 15, 'DAB781')
    for i, wid in ipairs(GUN_BP_ORDER) do
        local col = (i - 1) % 4
        local row = math.floor((i - 1) / 4)
        add_btn(p_talents, 'page_talents.btn_gun_' .. wid, 120 + col * 232, PH - 300 - row * 78, 220, 68, '', '1E293B')
    end

    -- 4. 仓库页
    local p_stash = add_page('page_stash')
    add_label(p_stash, 'page_stash.txt_stash_summary', 260, PH - 28, 480, 30, '', 16, 'E2E8F0')
    add_btn(p_stash, 'page_stash.btn_bring_all_forts', 630, PH - 28, 150, 34, '一键带出工事', '2563EB')
    add_btn(p_stash, 'page_stash.btn_welfare', 800, PH - 28, 130, 34, '领取低保包', 'D97706')
    for slot = 1, STASH_PAGE_SIZE do
        local y = PH - 82 - (slot - 1) * 52
        add_btn(p_stash, 'page_stash.btn_stash_bring_' .. slot, 360, y, 640, 42, '', '1E293B')
        add_btn(p_stash, 'page_stash.btn_stash_sell_' .. slot, 800, y, 180, 42, '', '7F1D1D')
    end
    add_btn(p_stash, 'page_stash.btn_stash_prev', 360, 28, 140, 34, '上一页', '334155')
    add_btn(p_stash, 'page_stash.btn_stash_next', 540, 28, 140, 34, '下一页', '334155')

    -- 5. 远征基地页
    local p_base = add_page('page_base')
    add_label(p_base, 'page_base.txt_base_materials', PW / 2, PH - 28, PW - 40, 30, '', 16, 'FACC15')
    for i, b in ipairs(ExpeditionCfg.buildings) do
        local col = (i - 1) % 3
        local row = math.floor((i - 1) / 3)
        add_btn(p_base, 'page_base.btn_build_' .. b.id, 158 + col * 308, PH - 82 - row * 56, 296, 46, '', '1E293B')
    end
    add_btn(p_base, 'page_base.btn_craft_wall', 260, 62, 260, 46, '车间制造：防爆墙', '0F766E')
    add_btn(p_base, 'page_base.btn_craft_turret', 620, 62, 260, 46, '车间制造：机枪炮台', '0F766E')

    -- 6. 官方商城与战令页
    local p_mall = add_page('page_mall')
    add_label(p_mall, 'page_mall.txt_bp_summary', PW / 2, PH - 24, PW - 40, 28, '', 16, 'FACC15')
    for i, sku_id in ipairs(PlatformStoreCfg.SKU_ORDER) do
        local col,row = (i-1)%4,(i-1)//4
        add_btn(p_mall,'page_mall.btn_sku_' .. sku_id,117+col*235,424-row*60,230,56,'','1E293B')
    end
    add_label(p_mall,'sku_detail',357,59,694,108,'',17,'F8E1B5')
    add_btn(p_mall,'buy_sku',823,55,206,58,'查看购买','D97706')
    st.nodes = nodes
end

local function set_text(player, rel, text)
    local node = get_node(player, rel)
    if node then
        local st = ui_state[player:get_id()]
        if st and st.nodes then
            st.last_text = st.last_text or {}
            if st.last_text[rel] == text then return end
            st.last_text[rel] = text
        end
        pcall(function() node:set_text(text) end)
    end
end

local function set_visible(player, rel, visible)
    local node = get_node(player, rel)
    if node then
        pcall(function() node:set_visible(visible) end)
    end
end

local function set_enabled(player, rel, enabled)
    local node = get_node(player, rel)
    if node then
        pcall(function() node:set_button_enable(enabled) end)
    end
end

local function bind_click(player, rel, handler)
    local node = get_node(player, rel)
    if not node then return end
    pcall(function()
        node:add_fast_event('左键-按下', function()
            local pdata = State.get_player(player:get_id())
            if pdata then
                handler(pdata)
            end
        end)
    end)
end

local function get_discount(prof)
    local lv = ModesAndPerks.calc_map_level((prof and prof.map_exp) or 0)
    return lv >= 5 and 0.90 or 1.0
end

local function count_ready()
    local active = State.get_active_players()
    local ready = 0
    for _, p in ipairs(active) do
        if State.lobby_ready[p.player_id] then
            ready = ready + 1
        end
    end
    return ready, #active
end

---切换当前页签（仅控制该玩家自己的页面显隐）
---@param pdata table
---@param tab_id string
function LobbyUI.switch_tab(pdata, tab_id)
    local st = get_state(pdata.player_id)
    st.tab = tab_id
    for _, id in ipairs(TABS) do
        set_visible(pdata.player, 'page_' .. id, id == tab_id)
    end
    LobbyUI.refresh_player(pdata)
end

---刷新单个玩家的全部大厅 UI 文案与状态
---@param pdata table
function LobbyUI.refresh_player(pdata)
    if not pdata or pdata.left or pdata.offline or not pdata.player or State.started then
        return
    end
    local player = pdata.player
    local prof = pdata.profile or {}
    local st = get_state(pdata.player_id)
    local disc = get_discount(prof)
    local lv, title = ModesAndPerks.calc_map_level(prof.map_exp or 0)
    local ready_cnt, total_cnt = count_ready()
    local waiting = {}
    for id,member in y3.util.sortPairs(State.players) do
        if not member.left and not State.lobby_ready[id] then
            waiting[#waiting + 1] = 'P' .. id .. (member.offline and '掉线' or '')
        end
    end
    local is_ready = State.lobby_ready[pdata.player_id] == true
    local map_cfg = MapsRoster.get(State.current_map_id)

    -- 顶栏总览与准备按钮
    local function tint(key,active,normal)
        if not st.nodes then return end
        local id = active and Art.gold or normal or Art.bronze
        st.texture = st.texture or {}
        if st.texture[key]==id then return end
        st.texture[key] = id
        Style.texture(st.nodes[key .. '.skin'],id)
        for _,field in ipairs({'.txt','.hint','.status'}) do
            local label = st.nodes[key .. field]
            if label then label:set_text_color_hex(active and '14212B' or 'FFE9C2',100) end
        end
    end
    set_text(player,'txt_header',string.format('Lv.%d   %s\n营地资金   $%d',lv,title,prof.cash or 0))
    if st.nodes then
        set_text(player,'txt_team',string.format('小队准备   %d / %d      队长  P%d',ready_cnt,total_cnt,State.leader or 1))
        set_text(player,'txt_wait',#waiting > 0 and ('等待  ' .. table.concat(waiting,'  ')) or '全员就绪')
        set_text(player,'txt_pick',city_name(map_cfg) .. '   /   ' .. MODE_LABELS[State.game_mode_id])
    end
    set_text(player,'btn_ready.txt',is_ready and '取消准备' or '准备出发')
    tint('btn_ready',not is_ready)
    if st.nodes then
        set_text(player,'section',TAB_LABELS[st.tab])
        set_text(player,'mission',map_cfg.name .. '    /    ' .. map_cfg.difficulty.name)
        set_text(player,'brief',map_cfg.subtitle)
        set_text(player,'reward',string.format('首次通关奖励   $%d       物资倍率   ×%.2f',map_cfg.difficulty.first_clear_cash,map_cfg.difficulty.loot_mult))
        set_text(player,'record',string.format('累计击杀      %d\n\n成功撤离      %d / %d\n\n单局最高      $%d',
            prof.total_kills or 0,prof.raids_won or 0,prof.raids_played or 0,prof.best_single_loot or 0))
    end
    for _,id in ipairs(TABS) do
        set_visible(player,'page_' .. id,id==st.tab)
        tint('btn_tab_' .. id,id==st.tab)
    end

    local progress = {}
    for id,cfg in ipairs(MapsRoster.LIST) do
        local key = 'page_deploy.btn_map_' .. id
        local selected = State.current_map_id == id
        local unlocked = MapsRoster.is_unlocked(prof,id)
        local wins = (prof.map_extracts or {})[tostring(id)] or 0
        local rule = cfg.unlock_rule
        local detail = string.format('%s   /   成功撤离 %d 次',cfg.difficulty.name,wins)
        if not unlocked then
            local n = (prof.map_extracts or {})[tostring(rule.prev_map_id)] or 0
            detail = string.format('图%d 撤离 %d/%d',rule.prev_map_id,n,rule.min_extracts)
            if rule.min_cash > 0 then detail = detail .. '   或资金 $' .. rule.min_cash end
        end
        local status = selected and '已选中' or (unlocked and '可进入' or '未解锁')
        progress[id] = city_name(cfg) .. '  ' .. detail
        if st.nodes then
            set_text(player,key .. '.status',status)
            set_text(player,key .. '.detail',detail)
            st.nodes[key .. '.status']:set_text_color_hex(selected and 'FFCC74' or (unlocked and '81E0C5' or 'BFCCD3'),100)
            st.nodes[key .. '.skin']:set_image_color_hex(selected and 'FFBE42' or '635448',100)
        else
            set_text(player,key .. '.txt',status .. '  ' .. city_name(cfg))
        end
        set_enabled(player,key,pdata.player_id == State.leader)
    end
    local hints = {standard=string.format('搜集物资  /  %d 分钟',map_cfg.rules.deadline_sec // 60),
        blitz='快速搜刮  /  15 分钟',endless_hold='守住阵地  /  每 5 波可撤离'}
    for _,mode in ipairs(MODE_ORDER) do
        local key = 'page_deploy.btn_mode_' .. mode
        local selected = State.game_mode_id == mode
        if st.nodes then
            tint(key,selected,Art.steel)
            set_text(player,key .. '.hint',hints[mode])
            set_text(player,key .. '.status',selected and '已选中' or '')
        else
            set_text(player,key .. '.txt',(selected and '[已选] ' or '') .. MODE_LABELS[mode])
        end
        set_enabled(player,key,pdata.player_id == State.leader)
    end
    local bp = MetaUnlocks.get_backpack(prof.equipped_backpack or 'canvas_sling')
    local ccfg = MetaUnlocks.get_character(prof.selected_char or 'assault')
    if st.nodes then
        if st.portrait ~= ccfg.id then
            Style.texture(st.nodes.portrait,Art[ccfg.id])
            st.portrait = ccfg.id
        end
        set_text(player,'operator',ccfg.name)
        set_text(player,'skill',ccfg.skill.name .. '   /   ' .. ccfg.skill.cooldown .. ' 秒')
    end
    local info = string.format('出战   %s      /      %s   %d/%d 格      /      安全箱   %d 格',
        ccfg.name,bp.name,#(pdata.bag or {}),pdata.bag_limit or 8,pdata.safe_limit or 2)
    if not st.nodes then info = info .. '\n' .. table.concat(progress,'\n') end
    set_text(player,'page_deploy.txt_deploy_info',info)

    -- 2. 角色与背包页
    for _, cid in ipairs(CHAR_ORDER) do
        local ch = MetaUnlocks.CHARACTERS[cid]
        local owned = (prof.unlocked_chars and prof.unlocked_chars[cid])
            or PlatformStore.is_char_purchased(player, cid)
        local tag = (prof.selected_char == cid) and '[出战中]'
            or (owned and '[选择]' or string.format('[$%d]', math.floor(ch.unlock_cost * disc)))
        tint('page_chars.btn_char_' .. cid,prof.selected_char==cid,Art.steel)
        set_text(player, 'page_chars.btn_char_' .. cid .. '.txt', ch.name:gsub(' · ','\n') .. '\n' .. tag)
    end
    for _, bid in ipairs(MetaUnlocks.BACKPACK_ORDER) do
        local b = MetaUnlocks.BACKPACKS[bid]
        local tag = (prof.equipped_backpack == bid) and '[已穿戴]'
            or (b.price <= 0 and '[免费]' or string.format('[$%d]', math.floor(b.price * disc)))
        set_text(player, 'page_chars.btn_bag_' .. bid .. '.txt',
            string.format('%s(%d格) %s', b.name, b.slots + (b.fort_extra_slots or 0), tag))
    end

    -- 3. 天赋、避难所与枪械蓝图页
    for _, tid in ipairs(TALENT_ORDER) do
        local t = MetaUnlocks.TALENTS[tid]
        local cur = (prof.talents and prof.talents[tid]) or 0
        local next_cost = MetaUnlocks.get_talent_cost(tid, cur)
        local tail = next_cost and string.format('$%d', math.floor(next_cost * disc)) or 'MAX'
        set_text(player, 'page_talents.btn_talent_' .. tid .. '.txt',
            string.format('%s Lv.%d/%d (%s)', t.name, cur, t.max_lv, tail))
    end
    for _, uid in ipairs(HIDEOUT_ORDER) do
        local u = ArmorAndThrowables.CAMP_SHOP.upgrades[uid]
        local cur = 1
        if uid == 'safe_box' then
            cur = (prof.safe_slots >= 6) and 3 or ((prof.safe_slots >= 4) and 2 or 1)
        elseif uid == 'tactical_rig' then
            cur = prof.tactical_rig_level or 1
        elseif uid == 'armory_bench' then
            cur = prof.armory_level or 1
        end
        local nxt = u.levels[cur + 1]
        local tail = nxt and string.format('$%d', math.floor(nxt.cost * disc)) or 'MAX'
        set_text(player, 'page_talents.btn_upgrade_' .. uid .. '.txt',
            string.format('%s Lv.%d (%s)', u.name:gsub('（.*）',''), cur, tail))
    end
    for _, wid in ipairs(GUN_BP_ORDER) do
        local bp_cfg = MetaUnlocks.GUN_BLUEPRINTS[wid]
        local wcfg = Weapons.get(wid)
        local unlocked = prof.unlocked_guns and prof.unlocked_guns[wid]
        local price = math.floor((unlocked and bp_cfg.buy_price or bp_cfg.unlock_cost) * disc)
        local verb = unlocked and '购买' or '解锁'
        set_text(player, 'page_talents.btn_gun_' .. wid .. '.txt',
            string.format('%s\n%s  $%d', wcfg and wcfg.cn_name or wid, verb, price))
    end

    -- 4. 仓库页（分页展示）
    local stash = prof.stash_items or {}
    local stash_cap = PlatformStore.get_stash_limit(pdata)
    local max_page = math.max(1, math.ceil(#stash / STASH_PAGE_SIZE))
    st.stash_page = math.max(1, math.min(st.stash_page, max_page))
    set_text(player, 'page_stash.txt_stash_summary', string.format(
        '仓库 %d/%d 件 | 当前背包 %d/%d 格 | 第 %d/%d 页',
        #stash, stash_cap, #(pdata.bag or {}), pdata.bag_limit or 8, st.stash_page, max_page
    ))
    local offset = (st.stash_page - 1) * STASH_PAGE_SIZE
    for slot = 1, STASH_PAGE_SIZE do
        local item = stash[offset + slot]
        local bring_rel = 'page_stash.btn_stash_bring_' .. slot
        local sell_rel = 'page_stash.btn_stash_sell_' .. slot
        set_visible(player, bring_rel, item ~= nil)
        set_visible(player, sell_rel, item ~= nil)
        if item then
            set_text(player, bring_rel .. '.txt', '带出：' .. InventorySystem.describe_item(item))
            set_text(player, sell_rel .. '.txt', string.format('变现 $%d', item.value or 0))
        end
    end

    -- 5. 远征基地页
    local mats = prof.materials or { 0, 0, 0 }
    set_text(player, 'page_base.txt_base_materials', string.format(
        '废铁 %d | 电子元件 %d | 抗生素 %d', mats[1] or 0, mats[2] or 0, mats[3] or 0
    ))
    for _, b in ipairs(ExpeditionCfg.buildings) do
        local built = prof.base and prof.base[b.id]
        local status = built and '[已建]' or ('[$5000+' .. ExpeditionCfg.materials[b.mat] .. '×2]')
        set_text(player, 'page_base.btn_build_' .. b.id .. '.txt', b.name .. ' ' .. status)
    end

    -- 6. Y3 商城与战令页
    local has_bp = PlatformStore.has_sku(player, 'season_battlepass')
    set_text(player, 'page_mall.txt_bp_summary', string.format(
        '地图经验 %d | 赛季战令：%s',
        prof.map_exp or 0, has_bp and '高级线已激活' or '免费线（购战令解锁双倍厚礼）'
    ))
    for _, sku_id in ipairs(PlatformStoreCfg.SKU_ORDER) do
        local cfg = PlatformStoreCfg.SKUS[sku_id]
        local owned, cnt = PlatformStore.has_sku(player, sku_id)
        local tag = owned and (cfg.kind == 'consumable' and ('持有×' .. cnt) or '已拥有') or ('¥' .. cfg.price_rmb)
        if st.nodes then
            st.sku = st.sku or PlatformStoreCfg.SKU_ORDER[1]
            tint('page_mall.btn_sku_' .. sku_id,st.sku==sku_id,Art.steel)
            if st.sku==sku_id then
                set_text(player,'sku_detail',cfg.name .. '   /   ' .. tag .. '\n' .. (cfg.desc or ''))
                set_text(player,'buy_sku.txt',(cfg.store_key or 0)>0 and '前往购买' or '暂未上架')
                set_enabled(player,'buy_sku',(cfg.store_key or 0)>0)
            end
        end
        set_text(player, 'page_mall.btn_sku_' .. sku_id .. '.txt', string.format('%s\n%s', (cfg.name:gsub(' & .*','')), tag))
    end
end

---为单个玩家绑定全部大厅按钮事件（幂等，只绑定一次）
---@param pdata table
function LobbyUI.bind_player(pdata)
    if not pdata or not pdata.player then return end
    local player = pdata.player
    local st = get_state(pdata.player_id)
    if st.bound then
        return
    end
    if EditorIDs.ui.hide_survivor_template then
        for _,name in ipairs({'技能列表','HUD','游戏时间','游戏分数','label_1','升级三选一'}) do
            pcall(function() y3.ui.get_ui(player,'Main.' .. name):set_visible(false) end)
        end
    end
    ensure_fallback_ui(player, st)
    st.bound = true

    -- 顶栏：准备按钮 + 6 个页签
    bind_click(player, 'btn_ready', function(p)
        if LobbyUI.on_toggle_ready then LobbyUI.on_toggle_ready(p) end
    end)
    for _, tab_id in ipairs(TABS) do
        bind_click(player, 'btn_tab_' .. tab_id, function(p)
            LobbyUI.switch_tab(p, tab_id)
        end)
    end

    -- 1. 出征选图与模式
    for map_id = 1, #MapsRoster.LIST do
        bind_click(player, 'page_deploy.btn_map_' .. map_id, function(p)
            if LobbyUI.on_select_map then LobbyUI.on_select_map(p, map_id) end
            LobbyUI.refresh_all()
        end)
    end
    for _, mode_id in ipairs(MODE_ORDER) do
        bind_click(player, 'page_deploy.btn_mode_' .. mode_id, function(p)
            if LobbyUI.on_select_mode then LobbyUI.on_select_mode(p, mode_id) end
            LobbyUI.refresh_all()
        end)
    end

    -- 2. 角色与背包
    for _, cid in ipairs(CHAR_ORDER) do
        bind_click(player, 'page_chars.btn_char_' .. cid, function(p)
            if State.started then return end
            LobbyMeta.unlock_character(p, cid)
            LobbyUI.refresh_player(p)
        end)
    end
    for _, bid in ipairs(MetaUnlocks.BACKPACK_ORDER) do
        bind_click(player, 'page_chars.btn_bag_' .. bid, function(p)
            if State.started then return end
            LobbyMeta.buy_backpack(p, bid)
            LobbyUI.refresh_player(p)
        end)
    end

    -- 3. 天赋、避难所、枪械蓝图
    for _, tid in ipairs(TALENT_ORDER) do
        bind_click(player, 'page_talents.btn_talent_' .. tid, function(p)
            if State.started then return end
            LobbyMeta.upgrade_talent(p, tid)
            LobbyUI.refresh_player(p)
        end)
    end
    for _, uid in ipairs(HIDEOUT_ORDER) do
        bind_click(player, 'page_talents.btn_upgrade_' .. uid, function(p)
            if State.started then return end
            CampShop.upgrade_hideout(p, uid)
            LobbyUI.refresh_player(p)
        end)
    end
    for _, wid in ipairs(GUN_BP_ORDER) do
        bind_click(player, 'page_talents.btn_gun_' .. wid, function(p)
            if State.started then return end
            LobbyMeta.unlock_gun_blueprint(p, wid)
            LobbyUI.refresh_player(p)
        end)
    end

    -- 4. 仓库、低保与翻页
    bind_click(player, 'page_stash.btn_bring_all_forts', function(p)
        if State.started then return end
        StashAndLoadout.bring_all_forts(p)
        LobbyUI.refresh_player(p)
    end)
    bind_click(player, 'page_stash.btn_welfare', function(p)
        if State.started then return end
        CampShop.claim_welfare_kit(p)
        LobbyUI.refresh_player(p)
    end)
    bind_click(player, 'page_stash.btn_stash_prev', function(p)
        local s = get_state(p.player_id)
        s.stash_page = math.max(1, s.stash_page - 1)
        LobbyUI.refresh_player(p)
    end)
    bind_click(player, 'page_stash.btn_stash_next', function(p)
        local s = get_state(p.player_id)
        s.stash_page = s.stash_page + 1
        LobbyUI.refresh_player(p)
    end)
    for slot = 1, STASH_PAGE_SIZE do
        bind_click(player, 'page_stash.btn_stash_bring_' .. slot, function(p)
            if State.started then return end
            local idx = (get_state(p.player_id).stash_page - 1) * STASH_PAGE_SIZE + slot
            StashAndLoadout.bring_item(p, idx)
            LobbyUI.refresh_player(p)
        end)
        bind_click(player, 'page_stash.btn_stash_sell_' .. slot, function(p)
            if State.started then return end
            local idx = (get_state(p.player_id).stash_page - 1) * STASH_PAGE_SIZE + slot
            StashAndLoadout.sell_item(p, idx)
            LobbyUI.refresh_player(p)
        end)
    end

    -- 5. 远征基地建造与制造
    for _, b in ipairs(ExpeditionCfg.buildings) do
        bind_click(player, 'page_base.btn_build_' .. b.id, function(p)
            if State.started then return end
            Base.build(p, b.id)
            LobbyUI.refresh_player(p)
        end)
    end
    bind_click(player, 'page_base.btn_craft_wall', function(p)
        if State.started then return end
        Base.craft(p, 'wall')
        LobbyUI.refresh_player(p)
    end)
    bind_click(player, 'page_base.btn_craft_turret', function(p)
        if State.started then return end
        Base.craft(p, 'turret')
        LobbyUI.refresh_player(p)
    end)

    if st.nodes then
        bind_click(player,'buy_sku',function(p)
            local cfg = PlatformStoreCfg.SKUS[st.sku]
            if not State.started and cfg and (cfg.store_key or 0)>0 then
                PlatformStore.request_buy(p,st.sku)
            end
        end)
    end
    -- 6. Y3 官方商城按钮
    for _, sku_id in ipairs(PlatformStoreCfg.SKU_ORDER) do
        bind_click(player, 'page_mall.btn_sku_' .. sku_id, function(p)
            if st.nodes then st.sku = sku_id else PlatformStore.request_buy(p, sku_id) end
            LobbyUI.refresh_player(p)
        end)
    end
end

---开局整备期：绑定事件、显示大厅面板并刷新全部玩家
function LobbyUI.show_all()
    for _, pdata in y3.util.sortPairs(State.players) do
        if not pdata.left and not pdata.offline then
            LobbyUI.bind_player(pdata)
            set_visible(pdata.player, '', true)
            LobbyUI.refresh_player(pdata)
        end
    end
end

---刷新全部玩家的营地大厅内容
function LobbyUI.refresh_all()
    for _, pdata in y3.util.sortPairs(State.players) do
        LobbyUI.refresh_player(pdata)
    end
end

---出发开打时隐藏全部玩家的营地大厅面板
function LobbyUI.hide_all()
    for _, pdata in y3.util.sortPairs(State.players) do
        set_visible(pdata.player, '', false)
    end
end

return LobbyUI
