-- 旧工程保留自己的编号表。只补缺失字段，显式关闭的资源（0）仍然关闭。
local ROOT = (...):match('^(.*)configs%.') or ''
local ids = require(ROOT .. 'configs.editor_ids')
local defaults = require(ROOT .. 'configs.editor_defaults')

local function fill_missing(target, source)
    for key, value in y3.util.sortPairs(source) do
        if target[key] == nil then
            target[key] = value
        elseif type(value) == 'table' and type(target[key]) == 'table' then
            fill_missing(target[key], value)
        end
    end
end

fill_missing(ids, defaults)
return ids
