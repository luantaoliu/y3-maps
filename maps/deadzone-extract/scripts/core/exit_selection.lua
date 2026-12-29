-- 候选之间的间距和可达性已在烘焙时校验。每局抽一次，不修改场景数据。
local Selection = {}

function Selection.draw(candidates, ids, chance, rng)
    assert(type(chance)=='number' and chance>=0 and chance<=1, 'alley_exit_chance 必须在 0 到 1 之间')
    local alleys, regular, chosen = {}, {}, {}
    for _, point in ipairs(candidates) do
        table.insert(point[1]=='alley' and alleys or regular,point)
    end
    assert(#regular>=#ids,'普通撤离候选不足')
    rng:shuffle(regular)
    if #ids>0 and #alleys>0 and rng:next()<chance*0x100000000 then
        regular[rng:int(1,#ids)] = rng:pick(alleys)
    end
    for i,id in ipairs(ids) do chosen[id]=regular[i] end
    return chosen
end

return Selection
