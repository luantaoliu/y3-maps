--[[
    确定性内部事件总线（EventBus）
    ================================================================
    设计目的：
    - 彻底解耦各子系统（战斗/搜箱/空投/悬赏/三选一/成就/UI/存档），
      新增功能只需订阅事件，无需修改核心业务文件。
    - 监听器按注册先后顺序存储在数组里（使用 ipairs 遍历），
      100% 保证 Y3 多人帧同步一致性！
]]

---@class DeadzoneEventBus
local EventBus = {}

---@type table<string, { id: integer, fn: fun(payload: table) }[]>
local listeners = {}
local next_id = 0

---订阅一个内部领域事件
---@param event_name string
---@param fn fun(payload: table)
---@return integer listener_id
function EventBus.on(event_name, fn)
    if not listeners[event_name] then
        listeners[event_name] = {}
    end
    next_id = next_id + 1
    local id = next_id
    local list = listeners[event_name]
    list[#list + 1] = { id = id, fn = fn }
    return id
end

---取消订阅
---@param event_name string
---@param listener_id integer
function EventBus.off(event_name, listener_id)
    local list = listeners[event_name]
    if not list then
        return
    end
    for i = #list, 1, -1 do
        if list[i].id == listener_id then
            table.remove(list, i)
            return
        end
    end
end

---派发事件（支持异常隔离，单个监听器报错不影响主循环）
---@param event_name string
---@param payload table?
function EventBus.emit(event_name, payload)
    local list = listeners[event_name]
    if not list or #list == 0 then
        return
    end
    payload = payload or {}
    for _, entry in ipairs(list) do
        local ok, err = pcall(entry.fn, payload)
        if not ok then
            log.error(string.format('[EventBus] 事件 %s 监听回调异常: %s', tostring(event_name), tostring(err)))
        end
    end
end

---清空所有监听（供热重载或重启局使用）
function EventBus.clear()
    listeners = {}
end

return EventBus
