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

local LobbyUI = {}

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
local CANVAS_CANDIDATES = { 'panel_1', 'main', 'Panel_1', 'canvas' }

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
    local has_editor_root = pcall(y3.ui.get_ui, player, root_path())
    if has_editor_root then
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
    local W, H = 980, 620
    local cx, cy = 960, 540
    safe_style(function()
        local cw = canvas:get_width()
        local ch = canvas:get_height()
        if cw and cw >= 800 then cx = cw / 2 end
        if ch and ch >= 600 then cy = ch / 2 end
    end)

    -- 根容器（半透明深色底板）
    local root = canvas:create_child('图片')
    safe_style(function()
        root:set_ui_size(W, H)
        root:set_pos(cx, cy)
        root:set_image_color_hex('0F172A', 92)
    end)
    nodes[''] = root

    local function add_label(parent, rel, x, y, w, h, text, size, hex)
        local lbl = parent:create_child('文本')
        safe_style(function()
            lbl:set_ui_size(w, h)
            lbl:set_pos(x, y)
            lbl:set_font_size(size or 16)
            lbl:set_text_color_hex(hex or 'E2E8F0', 100)
            lbl:set_text(text or '')
        end)
        if rel then
            nodes[rel] = lbl
        end
        return lbl
    end

    local function add_btn(parent, rel, x, y, w, h, text, bg_hex, txt_hex)
        local btn = parent:create_child('按钮')
        safe_style(function()
            btn:set_ui_size(w, h)
            btn:set_pos(x, y)
            btn:set_image_color_hex(bg_hex or '1E293B', 95)
        end)
        local lbl = add_label(btn, rel .. '.txt', w / 2, h / 2, w - 12, h - 6, text or '', 15, txt_hex or 'F8FAFC')
        nodes[rel] = btn
        return btn, lbl
    end

    local function add_page(rel)
        local page = root:create_child('空节点')
        safe_style(function()
            page:set_ui_size(W - 40, H - 150)
            page:set_pos(W / 2, H / 2 - 35)
        end)
        nodes[rel] = page
        return page
    end

    -- 顶部标题栏 + 准备按钮
    add_label(root, 'txt_header', 390, H - 36, 720, 36, '死城撤离 · 营地整备中...', 18, 'FACC15')
    add_btn(root, 'btn_ready', W - 115, H - 36, 185, 42, '准备出发', '16A34A', 'FFFFFF')

    -- 顶部 6 个页签按钮
    local tab_w = 148
    for i, tab_id in ipairs(TABS) do
        local tx = 96 + (i - 1) * (tab_w + 8)
        add_btn(root, 'btn_tab_' .. tab_id, tx, H - 88, tab_w, 36, TAB_LABELS[tab_id] or tab_id, '334155', 'E2E8F0')
    end

    local PW, PH = W - 40, H - 150

    -- 1. 出征选图页
    local p_deploy = add_page('page_deploy')
    add_label(p_deploy, nil, 120, PH - 28, 220, 28, '选择战区（队长）', 16, '94A3B8')
    for map_id = 1, #MapsRoster.LIST do
        add_btn(p_deploy, 'page_deploy.btn_map_' .. map_id, 155 + (map_id - 1) * 305, PH - 74, 285, 44, '', '1E293B')
    end
    add_label(p_deploy, nil, 120, PH - 130, 220, 28, '选择模式（队长）', 16, '94A3B8')
    for i, mode_id in ipairs(MODE_ORDER) do
        add_btn(p_deploy, 'page_deploy.btn_mode_' .. mode_id, 155 + (i - 1) * 305, PH - 176, 285, 44, '', '1E293B')
    end
    add_label(p_deploy, 'page_deploy.txt_deploy_info', PW / 2, 130, PW - 40, 140, '', 17, 'E2E8F0')

    -- 2. 角色与背包页
    local p_chars = add_page('page_chars')
    add_label(p_chars, nil, 120, PH - 24, 220, 26, '出战角色（点击解锁/切换）', 15, '94A3B8')
    for i, cid in ipairs(CHAR_ORDER) do
        local col = (i - 1) % 4
        local row = math.floor((i - 1) / 4)
        add_btn(p_chars, 'page_chars.btn_char_' .. cid, 120 + col * 232, PH - 68 - row * 54, 220, 44, '', '1E293B')
    end
    add_label(p_chars, nil, 120, PH - 186, 220, 26, '战术背包（点击购买穿戴）', 15, '94A3B8')
    for i, bid in ipairs(MetaUnlocks.BACKPACK_ORDER) do
        local col = (i - 1) % 3
        local row = math.floor((i - 1) / 3)
        add_btn(p_chars, 'page_chars.btn_bag_' .. bid, 160 + col * 305, PH - 230 - row * 54, 290, 44, '', '1E293B')
    end

    -- 3. 天赋、避难所与枪械蓝图页
    local p_talents = add_page('page_talents')
    add_label(p_talents, nil, 110, PH - 20, 200, 24, '永久天赋', 15, '94A3B8')
    for i, tid in ipairs(TALENT_ORDER) do
        local col = (i - 1) % 3
        local row = math.floor((i - 1) / 3)
        add_btn(p_talents, 'page_talents.btn_talent_' .. tid, 158 + col * 308, PH - 56 - row * 46, 296, 38, '', '1E293B')
    end
    add_label(p_talents, nil, 110, PH - 156, 200, 24, '避难所扩容', 15, '94A3B8')
    for i, uid in ipairs(HIDEOUT_ORDER) do
        add_btn(p_talents, 'page_talents.btn_upgrade_' .. uid, 158 + (i - 1) * 308, PH - 192, 296, 38, '', '1E293B')
    end
    add_label(p_talents, nil, 110, PH - 242, 220, 24, '枪械蓝图（解锁/起装）', 15, '94A3B8')
    for i, wid in ipairs(GUN_BP_ORDER) do
        local col = (i - 1) % 4
        local row = math.floor((i - 1) / 4)
        add_btn(p_talents, 'page_talents.btn_gun_' .. wid, 120 + col * 232, PH - 280 - row * 48, 220, 40, '', '1E293B')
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
        if i <= 18 then
            local col = (i - 1) % 3
            local row = math.floor((i - 1) / 3)
            add_btn(p_mall, 'page_mall.btn_sku_' .. sku_id, 158 + col * 308, PH - 68 - row * 48, 296, 40, '', '1E293B')
        end
    end

    st.nodes = nodes
end

local function set_text(player, rel, text)
    local node = get_node(player, rel)
    if node then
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
    if not pdata or not pdata.player or State.started then
        return
    end
    local player = pdata.player
    local prof = pdata.profile or {}
    local st = get_state(pdata.player_id)
    local disc = get_discount(prof)
    local lv, title = ModesAndPerks.calc_map_level(prof.map_exp or 0)
    local ready_cnt, total_cnt = count_ready()
    local is_ready = State.lobby_ready[pdata.player_id] == true
    local map_cfg = MapsRoster.get(State.current_map_id)
    local mode_cfg = State.game_mode_cfg or ModesAndPerks.MODES.standard

    -- 顶栏总览与准备按钮
    set_text(player, 'txt_header', string.format(
        '资金 $%d | Lv.%d【%s】| %s · %s | 准备 %d/%d | %ds 后出发',
        prof.cash or 0, lv, title, map_cfg.name, mode_cfg.name,
        ready_cnt, math.max(1, total_cnt), math.max(0, math.ceil(State.lobby_left_sec or 0))
    ))
    set_text(player, 'btn_ready.txt', is_ready and '取消准备 (已就绪)' or '准备出发')

    -- 页签显隐与当前页签高亮
    for _, id in ipairs(TABS) do
        set_visible(player, 'page_' .. id, id == st.tab)
        if st.nodes then
            local tab_btn = get_node(player, 'btn_tab_' .. id)
            if tab_btn then
                safe_style(function()
                    tab_btn:set_image_color_hex(id == st.tab and '2563EB' or '334155', 95)
                end)
            end
        end
    end

    -- 1. 出征选图页
    for map_id = 1, #MapsRoster.LIST do
        local mcfg = MapsRoster.LIST[map_id]
        local unlocked = MapsRoster.is_unlocked(prof, map_id)
        local mark = (State.current_map_id == map_id) and '[已选] ' or (unlocked and '' or '[未解锁] ')
        set_text(player, 'page_deploy.btn_map_' .. map_id .. '.txt', mark .. mcfg.name)
        set_enabled(player, 'page_deploy.btn_map_' .. map_id, pdata.player_id == State.leader)
    end
    for _, mode_id in ipairs(MODE_ORDER) do
        local mcfg = ModesAndPerks.MODES[mode_id]
        local mark = (State.game_mode_id == mode_id) and '[已选] ' or ''
        set_text(player, 'page_deploy.btn_mode_' .. mode_id .. '.txt', mark .. mcfg.name)
        set_enabled(player, 'page_deploy.btn_mode_' .. mode_id, pdata.player_id == State.leader)
    end
    local bp = MetaUnlocks.get_backpack(prof.equipped_backpack or 'canvas_sling')
    local ccfg = MetaUnlocks.get_character(prof.selected_char or 'assault')
    set_text(player, 'page_deploy.txt_deploy_info', string.format(
        '当前战区：%s（%s）\n当前模式：%s\n出战角色：%s | 背包：%s (%d/%d格) | 安全箱 %d 格',
        map_cfg.name, map_cfg.difficulty.name, mode_cfg.name,
        ccfg.name, bp.name, #(pdata.bag or {}), pdata.bag_limit or 8, pdata.safe_limit or 2
    ))

    -- 2. 角色与背包页
    for _, cid in ipairs(CHAR_ORDER) do
        local ch = MetaUnlocks.CHARACTERS[cid]
        local owned = (prof.unlocked_chars and prof.unlocked_chars[cid])
            or PlatformStore.is_char_purchased(player, cid)
        local tag = (prof.selected_char == cid) and '[出战中]'
            or (owned and '[选择]' or string.format('[$%d]', math.floor(ch.unlock_cost * disc)))
        set_text(player, 'page_chars.btn_char_' .. cid .. '.txt', ch.name .. ' ' .. tag)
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
            string.format('%s Lv.%d (%s)', u.name, cur, tail))
    end
    for _, wid in ipairs(GUN_BP_ORDER) do
        local bp_cfg = MetaUnlocks.GUN_BLUEPRINTS[wid]
        local wcfg = Weapons.get(wid)
        local unlocked = prof.unlocked_guns and prof.unlocked_guns[wid]
        local price = math.floor((unlocked and bp_cfg.buy_price or bp_cfg.unlock_cost) * disc)
        local verb = unlocked and '购买' or '解锁'
        set_text(player, 'page_talents.btn_gun_' .. wid .. '.txt',
            string.format('%s [%s $%d]', wcfg and wcfg.cn_name or wid, verb, price))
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
        set_text(player, 'page_mall.btn_sku_' .. sku_id .. '.txt', string.format('%s [%s]', cfg.name, tag))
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

    -- 6. Y3 官方商城按钮
    for _, sku_id in ipairs(PlatformStoreCfg.SKU_ORDER) do
        bind_click(player, 'page_mall.btn_sku_' .. sku_id, function(p)
            PlatformStore.request_buy(p, sku_id)
            LobbyUI.refresh_player(p)
        end)
    end
end

---开局整备期：绑定事件、显示大厅面板并刷新全部玩家
function LobbyUI.show_all()
    for _, pdata in y3.util.sortPairs(State.players) do
        LobbyUI.bind_player(pdata)
        set_visible(pdata.player, '', true)
        LobbyUI.refresh_player(pdata)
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
