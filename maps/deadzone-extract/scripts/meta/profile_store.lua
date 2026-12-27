-- 1 号表槽按键写入。先写备用副本，回读成功后再切换，避免中途退出损坏当前档。
local Store = {}
local blocked = {}

local function read(t, bank)
    local n = t[bank .. '_count']
    if type(n) ~= 'number' or n < 1 or n > 1024 then return nil end
    local parts = {}
    for i = 1, n do
        local v = t[bank .. i]
        if type(v) ~= 'string' then return nil end
        parts[i] = v
    end
    local text = table.concat(parts)
    local ok, data = pcall(y3.json.decode, text)
    if ok and type(data) == 'table' and data.version then return data, text end
end

local function other(bank)
    return bank == 'dz_a' and 'dz_b' or 'dz_a'
end

function Store.load(player, slot)
    local ok, result = pcall(function()
        local t = y3.save_data.load_table(player, slot, true)
        local bank = t.dz_current
        if bank == 'dz_a' or bank == 'dz_b' then
            local data = read(t, bank)
            if data then return data end
            local previous = read(t, other(bank))
            if not previous then error('两份档案均不可读') end
            t.dz_current = other(bank)
            return previous
        end
        local legacy = y3.proxy.raw(t)
        if legacy.version then
            local copy = {}
            for k,v in y3.util.sortPairs(legacy) do
                if type(k) ~= 'string' or k:sub(1,3) ~= 'dz_' then copy[k] = v end
            end
            return copy
        end
    end)
    blocked[player] = not ok
    if not ok then
        log.warn('局外档案读取失败，禁止覆盖原档：' .. tostring(result))
        return nil, false
    end
    return result, true
end

function Store.save(player, slot, profile)
    if blocked[player] then return false end
    local ok, err = pcall(function()
        local t = y3.save_data.load_table(player, slot, true)
        local bank = other(t.dz_current)
        local text = y3.json.encode(profile)
        local start, n = 1, 0
        while start <= #text do
            local last = math.min(#text, start + 179)
            while last < #text and text:byte(last + 1) >= 128 and text:byte(last + 1) < 192 do
                last = last - 1
            end
            n = n + 1
            assert(n <= 1024, '档案过大')
            local chunk = text:sub(start,last)
            if t[bank .. n] ~= chunk then t[bank .. n] = chunk end
            start = last + 1
        end
        t[bank .. '_count'] = n
        local _, written = read(t, bank)
        assert(written == text, '存档回读不一致')
        t.dz_current = bank
    end)
    if not ok then log.warn('玩家档案写入失败：' .. tostring(err)) end
    return ok
end

return Store
