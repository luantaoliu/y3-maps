-- 用 Y3 图片控件绘制色块。按钮保留原生点击区，子图层负责外观。
local Style = {}

function Style.pass(node)
    if node.set_intercepts_operations then node:set_intercepts_operations(false) end
end

function Style.rect(parent,x,y,w,h,hex)
    local image = parent:create_child('图片')
    image:set_ui_size(w,h)
    image:set_pos(x,y)
    image:set_image_color_hex(hex,100)
    Style.pass(image)
    return image
end

function Style.align(label,alignment)
    Style.pass(label)
    if label.set_text_alignment then label:set_text_alignment(alignment or '中','中') end
end

function Style.skin(button,w,h,hex)
    -- Y3 的按钮默认皮肤不响应图片染色，用同尺寸子图片盖住白底。
    return Style.rect(button,w/2,h/2,w+1,h+1,hex)
end

function Style.texture(node,id)
    node:set_image(id)
    node:set_image_color_hex('FFFFFF',100)
    return node
end

function Style.art(parent,x,y,w,h,id)
    return Style.texture(Style.rect(parent,x,y,w,h,'FFFFFF'),id)
end

function Style.frame(parent,x,y,w,h)
    Style.rect(parent,x,y,w+6,h+6,'100F0E')
    Style.rect(parent,x,y,w,h,'95704A')
    Style.rect(parent,x,y,w-4,h-4,'302923')
    Style.rect(parent,x,y,w-16,h-16,'171616')
    for _,dx in ipairs({-1,1}) do
        for _,dy in ipairs({-1,1}) do
            Style.rect(parent,x+dx*(w/2-7),y+dy*(h/2-7),5,5,'BE985C')
        end
    end
end

return Style
