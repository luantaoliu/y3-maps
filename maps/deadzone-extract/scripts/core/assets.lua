--[[
    资源解析：语义键 → 编辑器 ID，唯一出口
    ================================================================
    解析顺序：当前地图覆盖 → 全局绑定 → 降级链 → nil。
    拿到 nil 的调用方直接跳过表现，逻辑继续。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local EditorIDs = require(ROOT .. 'configs.resolved_ids')

local scene = require(ROOT .. 'configs.scene_models')

local function has_scene_model(key)
    return DeadzoneSceneModel and scene[key] and scene[key] > 0
end

local Assets = {
    map_id = 1,
    has_scene_model = has_scene_model,
    scene_model = function(key, x, y, angle)
        if has_scene_model(key) then
            return DeadzoneSceneModel(scene[key], y3.point.create(x, y, 0), angle)
        end
    end,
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

-- 仅本机幸存者模板配置预放单位。其他工程默认走新建单位。
function Assets.camp_hero(player, point)
    local id = EditorIDs.camp_hero_id
    if id and player:get_id() == 1 then
        local u = y3.unit.get_by_id(id)
        if u and u:is_alive() and u:get_key() == Assets.id('units','survivor_hero')
            and u:get_owner_player():get_id() == player:get_id() then
            u:set_point(point)
            return u
        end
    end
    return Assets.create_unit(player,'survivor_hero',point,0)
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
    if not model and is_fallback then model = scene.interactions[key] end
    if model then
        local ok = pcall(function() u:replace_model(model) end)
        if not ok then log.warn('模型加载失败：' .. key) end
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
