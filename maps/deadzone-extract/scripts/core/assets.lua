--[[
    资源解析：语义键 → 编辑器 ID，唯一出口
    ================================================================
    解析顺序：当前地图覆盖 → 单键指定 → 选中的那一套 → 默认顺序里的其他来源 → nil。
    有哪些来源见 configs/asset_sources.lua；编号由 tools/y3_import.py 写进
    configs/asset_bindings.lua，选择写进 configs/asset_choice.lua，这两个文件只在工程里有。
    拿到 nil 的调用方直接跳过表现，逻辑继续。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local EditorIDs = require(ROOT .. 'configs.resolved_ids')
local Sources   = require(ROOT .. 'configs.asset_sources')
local scene     = require(ROOT .. 'configs.scene_models')

local function project_file(name)
    local ok, cfg = pcall(require, ROOT .. 'configs.' .. name)
    return ok and type(cfg) == 'table' and cfg or {}
end

local bindings = project_file('asset_bindings')  -- 类别 -> 来源 -> 键 -> 编号
local choice = {}                                -- 类别 或 '类别.键' -> 来源名或编号
for slot, value in y3.util.sortPairs(project_file('asset_choice')) do
    choice[slot] = value
end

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

-- ============================================================================
-- 来源
-- ============================================================================

local function words(text)
    local list = {}
    for word in text:gmatch('%S+') do
        list[#list + 1] = word
    end
    return list
end

local function has_word(text, word)
    return (' ' .. text .. ' '):find(' ' .. word .. ' ', 1, true) ~= nil
end

local function lookup(source, category, key)
    if source == 'mine' then
        return EditorIDs[category][key]
    end
    local pack = bindings[category] and bindings[category][source]
    return pack and pack[key]
end

---这一类现在选的是哪一套；没选过返回默认顺序里的第一个
---@param category string
---@return string
function Assets.source(category)
    local cfg = Sources.categories[category]
    return choice[category] or cfg.default:match('%S+')
end

---@param category string units | props | vfx | sfx | projectiles | models
---@param key string?
---@return integer?
function Assets.id(category, key)
    if not key then
        return nil
    end
    local override = EditorIDs.map_overrides[Assets.map_id]
    local value = override and override[category] and override[category][key]
    if value and value > 0 then
        return value
    end
    local cfg = Sources.categories[category]
    if not cfg then
        value = EditorIDs[category][key]
        return value and value > 0 and value or nil
    end
    local picked = choice[category .. '.' .. key] or choice[category]
    if type(picked) == 'number' then
        return picked > 0 and picked or nil
    elseif picked == 'off' then
        return nil
    end
    value = picked and lookup(picked, category, key)
    if value and value > 0 then
        return value
    end
    for source in cfg.default:gmatch('%S+') do
        value = lookup(source, category, key)
        if value and value > 0 then
            return value
        end
    end
    return nil
end

---换一套素材。只影响本局，长期生效用 tools/y3_import.py use
---@param slot string 'sfx' 或 'sfx.fire_akm'
---@param value string 来源名、编号或 default
---@return boolean ok, string? reason
function Assets.use(slot, value)
    local category, key = slot:match('^(%w+)%.?([%w_]*)$')
    local cfg = category and Sources.categories[category]
    if not cfg then
        return false, '没有这一类，可选：' .. table.concat(Sources.order, ' ')
    end
    if key ~= '' and (not EditorIDs[category] or EditorIDs[category][key] == nil) then
        return false, category .. ' 里没有 ' .. key
    end
    if value == 'default' then
        choice[slot] = nil
    elseif key ~= '' and tonumber(value) then
        choice[slot] = math.tointeger(tonumber(value))
    elseif has_word(cfg.sources, value) then
        choice[slot] = value
    else
        return false, cfg.label .. '可选：' .. cfg.sources .. ' default'
    end
    return true
end

---每一类现在用的哪套、各套备好了多少
---@return string[]
function Assets.describe()
    local lines = {}
    for _, category in ipairs(Sources.order) do
        local cfg, total, parts = Sources.categories[category], 0, {}
        for _ in y3.util.sortPairs(EditorIDs[category] or {}) do
            total = total + 1
        end
        for _, source in ipairs(words(cfg.sources)) do
            local ready = 0
            for key in y3.util.sortPairs(EditorIDs[category] or {}) do
                if source ~= 'off' and source ~= 'on' and (lookup(source, category, key) or 0) > 0 then
                    ready = ready + 1
                end
            end
            local count = (source == 'off' or source == 'on') and '' or string.format(' %d/%d', ready, total)
            parts[#parts + 1] = (choice[category] == source and '▶' or '') .. source .. count
        end
        lines[#lines + 1] = string.format('%s %s：%s%s', cfg.label, category, table.concat(parts, '，'),
            choice[category] and '' or '（默认顺序 ' .. cfg.default .. '）')
    end
    return lines
end

-- ============================================================================
-- 单位与物件
-- ============================================================================

local worn = {} -- 单位 ID -> 正穿着的替换模型

---换外观。model 为 nil 时恢复物编自带的模型
---@param u Unit
---@param model integer?
function Assets.set_model(u, model)
    local uid = u:get_id()
    if worn[uid] == model then
        return
    end
    local ok = pcall(function()
        if worn[uid] then
            u:cancel_replace_model(worn[uid])
        end
        if model then
            u:replace_model(model)
        end
    end)
    worn[uid] = ok and model or nil
    if not ok then
        log.warn('模型加载失败：' .. tostring(model))
    end
end

-- 仅本机幸存者模板配置预放单位。其他工程默认走新建单位。
function Assets.camp_hero(player, point)
    local id = EditorIDs.camp_hero_id
    if id and player:get_id() == 1 then
        local u = y3.unit.get_by_id(id)
        if u and u:is_alive() and u:get_key() == EditorIDs.units.survivor_hero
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
    worn[u:get_id()] = nil
    local model = Assets.id('models', key)
    if not model and is_fallback then
        model = scene.interactions[key]
    end
    if model then
        Assets.set_model(u, model)
    elseif is_fallback then
        -- 借用别的单位时用体型区分，避免测试期分不清
        local scale = EditorIDs.fallback_scale[key]
        if scale then
            u:set_scale(scale)
        end
    end
    return u
end

-- 场景交互物不是战斗单位：不会被打、被选中，也不会引走感染者
local FIXTURE_STATES = { '无敌', '无法被攻击', 'AI无视' }

---物资箱、信标、终端、直升机这类只负责站着的单位
---@return Unit?
function Assets.create_fixture(owner, key, point, facing)
    local u = Assets.create_unit(owner, key, point, facing)
    if u then
        for _, state in ipairs(FIXTURE_STATES) do
            u:add_state(state)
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
