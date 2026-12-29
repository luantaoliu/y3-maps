local Check = {}

function Check.id(value, field)
    assert(type(value) == 'string' and value:find('%S'), field .. ' 必须是非空字符串')
    return value
end

function Check.integer(value, field, minimum)
    assert(type(value) == 'number' and math.tointeger(value) and value >= minimum,
        field .. ' 必须是整数且 >= ' .. minimum)
end

function Check.probability(value, field)
    assert(type(value) == 'number' and value >= 0 and value <= 1, field .. ' 必须在 [0,1] 内')
end

function Check.array(value, field)
    assert(type(value) == 'table', field .. ' 必须是数组')
    local n, max_index = 0, 0
    for k in next, value do
        Check.integer(k, field .. ' 下标', 1)
        n = n + 1
        max_index = math.max(max_index, k)
    end
    assert(n == max_index, field .. ' 数组不能有空洞')
    return n
end

return Check
