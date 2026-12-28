--[[
    界面用图编号
    ================================================================
    两处来源合并：camp_art.lua 手工登记的底图与立绘，camp_art_ids.lua 由 tools/y3_import.py 导入图标后写入。
    图标名是「类别_编号」，例如 weapon_akm、fort_wall_riot；没导入的图返回 nil，界面改用文字牌。
]]

local ROOT = (...):match('^(.*)configs%.') or ''
local ids = {}
for name, id in pairs(require(ROOT .. 'configs.camp_art')) do
    ids[name] = id
end
local ok, imported = pcall(require, ROOT .. 'configs.camp_art_ids')
if ok and type(imported) == 'table' then
    for name, id in pairs(imported) do
        ids[name] = id
    end
end

local UiArt = { ids = ids }

---@return integer?
function UiArt.get(name)
    return ids[name]
end

---@param kind string
---@param id string
---@return integer?
function UiArt.icon(kind, id)
    return ids[kind .. '_' .. id]
end

return UiArt
