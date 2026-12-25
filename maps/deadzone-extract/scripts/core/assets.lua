--[[
    资源解析：语义键 → 编辑器 ID，唯一出口
    ================================================================
    解析顺序：当前地图覆盖 → 全局绑定 → 降级链 → nil。
    拿到 nil 的调用方直接跳过表现，逻辑继续。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local EditorIDs = require(ROOT .. 'configs.resolved_ids')

local Assets = {
    map_id = 1,
}

---@param category string units | props | vfx | sfx | projectiles | models
---@param key string?
---@return integer?
function Assets.id(category, key)
    if not key then
        return nil
    end
    local override = EditorIDs.map_overrides[Assets.map_id]
    local value = override and override[category] and override[category][key]
    if not value or value <= 0 then
        value = EditorIDs[category][key]
    end
    if value and value > 0 then
        return value
    end
    return nil
end

---单位必须有实体才能参与战斗，所以沿降级链一直找到能用的
---@param key string
---@return integer? id, boolean is_fallback
function Assets.unit_id(key)
    local chain = EditorIDs.unit_fallbacks
    local cur = key
    for _ = 1, 6 do
        local id = Assets.id('units', cur)
        if id then
            return id, cur ~= key
        end
        if cur == chain.default then
            return nil, true
        end
        cur = chain[cur] or chain.default
    end
    return nil, true
end

---@param owner Player
---@param key string
---@param point Point
---@param facing number?
---@return Unit?
function Assets.create_unit(owner, key, point, facing)
    local id, is_fallback = Assets.unit_id(key)
    if not id then
        return nil
    end
    local u = y3.unit.create_unit(owner, id, point, facing or 0)
    if not u then
        return nil
    end
    local model = Assets.id('models', key)
    if model then
        u:replace_model(model)
    elseif is_fallback then
        -- 借用别的单位时用体型区分，避免测试期分不清
        local scale = EditorIDs.fallback_scale[key]
        if scale then
            u:set_scale(scale)
        end
    end
    return u
end

---场景物件（墙体、街边物件）。未绑定时返回 nil，逻辑实体照常存在。
---@return Destructible?
function Assets.create_prop(key, point, facing, scale_x)
    local id = Assets.id('props', key)
    if not id then
        return nil
    end
    return y3.destructible.create_destructible(id, point, facing or 0, scale_x or 1, 1, 1, 0)
end

---特效挂点：模型没有该挂点时改用坐标偏移
---@param key string
---@return table { socket?, forward, height }
function Assets.socket(key)
    return EditorIDs.sockets[key] or EditorIDs.sockets.default
end

return Assets
