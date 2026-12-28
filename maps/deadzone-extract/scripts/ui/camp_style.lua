--[[
    界面基础件：色块、贴图、文字、按钮、图标牌、进度条
    ================================================================
    - 全部用 y3.ui 在画布上动态创建，坐标以父节点左下角为原点、以控件中心定位。
    - 按钮保留原生点击区，外观由不吃点击的子图层负责。
    - 图标没导入时画一块带名称首字的文字牌，界面照样能用。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local Art = require(ROOT .. 'configs.ui_art')
local Rarity = require(ROOT .. 'configs.rarity')

local Style = {}

Style.TEXT, Style.DIM, Style.GOLD = 'F2E8D5', 'B9A98F', 'FFDB92'
Style.GOOD, Style.WARN, Style.BAD, Style.INK = '8EE0B4', 'FFC362', 'FF8A7A', '14212B'

function Style.pass(node)
    if node.set_intercepts_operations then node:set_intercepts_operations(false) end
end

function Style.rect(parent, x, y, w, h, hex, alpha)
    local image = parent:create_child('图片')
    image:set_ui_size(w, h)
    image:set_pos(x, y)
    image:set_image_color_hex(hex, alpha or 100)
    Style.pass(image)
    return image
end

function Style.box(parent, x, y, w, h)
    local node = parent:create_child('空节点')
    node:set_ui_size(w, h)
    node:set_pos(x, y)
    return node
end

function Style.align(label, horizontal, vertical)
    Style.pass(label)
    if label.set_text_alignment then label:set_text_alignment(horizontal or '中', vertical or '中') end
end

---@param align string? 左 / 中 / 右
function Style.label(parent, x, y, w, h, text, size, hex, align, vertical)
    local node = parent:create_child('文本')
    node:set_ui_size(w, h)
    node:set_pos(x, y)
    node:set_font_size(size or 16)
    node:set_text_color_hex(hex or Style.TEXT, 100)
    node:set_text(text or '')
    Style.align(node, align or '左', vertical)
    return node
end

function Style.texture(node, id)
    node:set_image(id)
    node:set_image_color_hex('FFFFFF', 100)
    return node
end

function Style.art(parent, x, y, w, h, id)
    return Style.texture(Style.rect(parent, x, y, w, h, 'FFFFFF'), id)
end

---钢板或铜板底的按钮
---@return table button, table skin
function Style.button(parent, x, y, w, h, texture)
    local btn = parent:create_child('按钮')
    btn:set_ui_size(w, h)
    btn:set_pos(x, y)
    -- Y3 的按钮默认皮肤不响应图片染色，用同尺寸子图片盖住白底
    local skin = Style.art(btn, w / 2, h / 2, w + 1, h + 1, Art.get(texture or 'steel'))
    return btn, skin
end

---带文字的按钮，记住外观，值没变就不碰引擎
---@return table { btn, label, tint(active, texture?), enable(on) }
function Style.text_button(parent, x, y, w, h, text, size, texture)
    local btn, skin = Style.button(parent, x, y, w, h, texture)
    local item = { btn = btn, label = Style.text(btn, w / 2, h / 2, w - 12, h - 2, text, size, 'FFE9C2', '中'), texture = texture or 'steel' }
    ---@param active boolean? 选中态用金色底
    function item.tint(active, texture_name)
        local want = active and 'gold' or texture_name or item.texture
        if item.shown ~= want then
            item.shown = want
            Style.texture(skin, Art.get(want))
            item.label.node:set_text_color_hex(active and Style.INK or 'FFE9C2', 100)
        end
    end
    function item.enable(on)
        if item.on ~= on then
            item.on = on
            btn:set_button_enable(on)
        end
    end
    return item
end

-- 现成的主画布名字，不同模板叫法不一样
local CANVASES = { 'Main', 'panel_2', 'panel_1', 'main', 'Panel_1', 'canvas' }

---找一块能往上加控件的画布，并量出尺寸
---@return table? canvas, number width, number height
function Style.canvas(player)
    for _, name in ipairs(CANVASES) do
        local ok, node = pcall(y3.ui.get_ui, player, name)
        if ok and node and node.create_child then
            local w, h = node:get_width(), node:get_height()
            return node, w and w >= 800 and w or 1920, h and h >= 600 and h or 1080
        end
    end
    return nil, 1920, 1080
end

---小屏整体缩小
function Style.fit(node, scale)
    if scale < 1 and node.set_widget_relative_scale then
        node:set_widget_relative_scale(scale, scale)
    end
end

function Style.frame(parent, x, y, w, h)
    Style.rect(parent, x, y, w + 6, h + 6, '100F0E')
    Style.rect(parent, x, y, w, h, '95704A')
    Style.rect(parent, x, y, w - 4, h - 4, '302923')
    Style.rect(parent, x, y, w - 16, h - 16, '171616')
    for _, dx in ipairs({ -1, 1 }) do
        for _, dy in ipairs({ -1, 1 }) do
            Style.rect(parent, x + dx * (w / 2 - 7), y + dy * (h / 2 - 7), 5, 5, 'BE985C')
        end
    end
end

---品质色，不带 # 号
function Style.rarity_hex(rarity)
    return Rarity.get(rarity).color_hex:sub(2)
end

-- ============================================================================
-- 可更新的小组件：都带 set 方法，值没变就不碰引擎
-- ============================================================================

---图标牌：有图显示图，没图显示品质色底加名称首字
---@return table { set(name, fallback, rarity), show(boolean) }
function Style.icon(parent, x, y, size)
    local plate = Style.rect(parent, x, y, size, size, '2A2622')
    local glyph = Style.label(parent, x, y, size, size, '', math.floor(size * 0.34), Style.TEXT, '中')
    local image = Style.rect(parent, x, y, size, size, 'FFFFFF')
    local icon, last = {}, nil
    function icon.set(name, fallback, rarity)
        local id = name and Art.get(name)
        local key = tostring(id) .. '|' .. tostring(fallback) .. '|' .. tostring(rarity)
        if key == last then
            return
        end
        last = key
        image:set_visible(id ~= nil)
        plate:set_visible(id == nil and fallback ~= nil)
        glyph:set_visible(id == nil and fallback ~= nil)
        if id then
            Style.texture(image, id)
        elseif fallback then
            plate:set_image_color_hex(rarity and Style.rarity_hex(rarity) or '5A4A3A', 45)
            glyph:set_text(Style.head(fallback, 2))
        end
    end
    function icon.hide()
        last = nil
        image:set_visible(false)
        plate:set_visible(false)
        glyph:set_visible(false)
    end
    icon.hide()
    return icon
end

---进度条
---@return table { set(ratio, hex?), show(boolean) }
function Style.bar(parent, x, y, w, h, hex)
    local back = Style.rect(parent, x, y, w, h, '0C0B0A')
    local fill = Style.rect(parent, x, y, w, h, hex or 'E3A94A')
    local bar, last, tint, shown = {}, nil, hex, true
    function bar.set(ratio, new_hex)
        ratio = math.max(0, math.min(1, ratio))
        local px = math.floor(w * ratio + 0.5)
        if px ~= last then
            last = px
            fill:set_visible(shown and px > 0)
            if px > 0 then
                fill:set_ui_size(px, h)
                fill:set_pos(x - w / 2 + px / 2, y)
            end
        end
        if new_hex and new_hex ~= tint then
            tint = new_hex
            fill:set_image_color_hex(new_hex, 100)
        end
    end
    function bar.show(on)
        if on ~= shown then
            shown = on
            back:set_visible(on)
            fill:set_visible(on and (last or 0) > 0)
        end
    end
    return bar
end

---带缓存的文本
---@return table { set(text, hex?) }
function Style.text(...)
    local node = Style.label(...)
    local field, last, tint = { node = node }, nil, nil
    function field.set(text, hex)
        if text ~= last then
            last = text
            node:set_text(text)
        end
        if hex and hex ~= tint then
            tint = hex
            node:set_text_color_hex(hex, 100)
        end
    end
    return field
end

-- ============================================================================
-- 文字处理
-- ============================================================================

---去掉聊天栏用的颜色标记
function Style.plain(text)
    return (text:gsub('|c%x%x%x%x%x%x%x%x', ''):gsub('|r', ''))
end

---前 n 个字
function Style.head(text, n)
    local out = {}
    for _, code in utf8.codes(text) do
        out[#out + 1] = utf8.char(code)
        if #out == n then
            break
        end
    end
    return table.concat(out)
end

local function glyph_width(code, size)
    return code < 128 and size * 0.56 or size
end

local NO_HEAD = '，。、；：！？）'

---切成不能拆开的小段：连着的英文数字算一段，汉字一个一段
local function pieces(text)
    local list, run = {}, nil
    for _, code in utf8.codes(text) do
        local ch = utf8.char(code)
        if code > 32 and code < 128 then
            run = (run or '') .. ch
        else
            list[#list + 1], run = run, nil
            list[#list + 1] = ch
        end
    end
    list[#list + 1] = run
    return list
end

---按像素宽度折行，避免依赖引擎的自动换行；行尾留一格给收尾标点，标点不会跑到下一行行首
---@param width number
---@param size number 字号
---@param max_lines integer?
function Style.wrap(text, width, size, max_lines)
    local lines, line, used = {}, {}, 0
    local limit = max_lines == 1 and width or width - size
    local function push()
        lines[#lines + 1] = table.concat(line)
        line, used = {}, 0
    end
    for _, part in ipairs(pieces(text)) do
        if part == '\n' then
            push()
        else
            local w = 0
            for _, code in utf8.codes(part) do
                w = w + glyph_width(code, size)
            end
            if used > 0 and used + w > limit and not NO_HEAD:find(part, 1, true) then
                push()
            end
            if not (used == 0 and part == ' ') then
                line[#line + 1], used = part, used + w
            end
        end
    end
    push()
    if max_lines and #lines > max_lines then
        lines[max_lines] = Style.head(lines[max_lines], math.max(1, utf8.len(lines[max_lines]) - 1)) .. '…'
        for i = #lines, max_lines + 1, -1 do
            lines[i] = nil
        end
    end
    return table.concat(lines, '\n')
end

function Style.money(n)
    local s = tostring(math.floor(n))
    local sign, digits = s:match('^(-?)(%d+)$')
    return sign .. '$' .. digits:reverse():gsub('(%d%d%d)', '%1,'):reverse():gsub('^,', '')
end

return Style
