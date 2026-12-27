--[[
    城市规格：街区尺寸、片区、地标与预制块模板
    ================================================================
    模板是 8×8 字符画，字符含义见 shared/scripts/world/city_generator.lua。
    加一种新街区只要往对应主题里再画一张，不用动代码。
    网页原型读取的是由 tools/build_prototype_data.py 从本表导出的同一份数据。
]]

local CityBlocks = {
    blocks          = 7,     -- 7×7 个街区
    block_cells     = 8,     -- 每个街区 8×8 格
    road_cells      = 2,     -- 街区之间的主干道宽度（格）
    cell_size       = 140,   -- 每格边长（Y3 单位），全城约 10080×10080
    sealed_permille = 380,   -- 非保底门被封堵的概率

    spawn_district  = 'residential',
    core_district   = 'lab',
    trunk_district  = 'downtown',
    side_districts  = { 'civic', 'industrial' },
}

-- 片区：主题权重决定盖什么楼、出什么箱子
CityBlocks.districts = {
    residential = { name = '生活街区',     themes = { { 'housing', 75 }, { 'shops', 25 } } },
    downtown    = { name = '主干道商圈',   themes = { { 'shops', 60 }, { 'housing', 40 } } },
    civic       = { name = '医院与警务区', themes = { { 'hospital', 50 }, { 'precinct', 50 } } },
    industrial  = { name = '物流港与轨道', themes = { { 'port', 60 }, { 'rail', 40 } } },
    lab         = { name = '核心研究所',   themes = { { 'lab', 100 } } },
}

-- 地标：每局由种子决定落在本片区的哪个街区
CityBlocks.landmarks = {
    { key = 'squad_spawn',      district = 'residential', template = 'plaza' },
    { key = 'extract_tunnel',   district = 'residential', template = 'checkpoint' },
    { key = 'extract_hospital', district = 'civic',       template = 'plaza' },
    { key = 'extract_overpass', district = 'industrial',  template = 'overpass' },
    { key = 'extract_helipad',  district = 'lab',         template = 'helipad' },
    { key = 'vault',            district = 'civic',       template = 'vault' },
    { key = 'comms_hub',        district = 'downtown',    template = 'plaza' },
    { key = 'switch_1',         district = 'residential', template = 'plaza' },
    { key = 'switch_2',         district = 'civic',       template = 'plaza' },
    { key = 'switch_3',         district = 'industrial',  template = 'plaza' },
    { key = 'site_1',           district = 'industrial',  template = 'plaza' },
    { key = 'site_2',           district = 'downtown',    template = 'plaza' },
    { key = 'site_3',           district = 'civic',       template = 'plaza' },
    { key = 'site_4',           district = 'lab',         template = 'vault' },
    { key = 'site_5',           district = 'residential', template = 'plaza' },
    { key = 'site_6',           district = 'downtown',    template = 'vault' },
}

CityBlocks.templates = {
    housing = {
        {
            'Z##D###.',
            '.#,,,C#P',
            '.#,##,#.',
            '.D,C#,#.',
            '.###W##.',
            'P.#,,C#.',
            '..E,,,E.',
            'Z.#####.',
        },
        {
            '###D##.P',
            '#C,,,#..',
            '#,,#,W.Z',
            '#D##,#..',
            '..P#,###',
            '.Z.#,,C#',
            '...D,,,#',
            'P..####.',
        },
        {
            'P.....Z.',
            '.##D###.',
            '.#C,,,D.',
            '.#,,,,#P',
            '.W,##,#.',
            '.#,C#,#.',
            '.###D##.',
            'Z.....P.',
        },
    },
    shops = {
        {
            'P..Z....',
            '#D####D#',
            '#,,#,,,#',
            '#C,#,,C#',
            '#,,W,,,#',
            '##E#F###',
            '.P...P..',
            'Z......P',
        },
        {
            '#####..P',
            '#C,,D...',
            '#,,,#.Z.',
            '#D#W#...',
            '...#,,,#',
            'P..E,,C#',
            '...#,,,#',
            '.Z.##E##',
        },
    },
    hospital = {
        {
            '###D####',
            '#C,,,#C#',
            '#,##,W,#',
            'D,,,,#,#',
            '#,#D##,D',
            '#C#.P#,#',
            '###..###',
            'P.Z....P',
        },
        {
            'P.#D##.Z',
            '..#,,#..',
            '###,,###',
            '#C,,,,CD',
            'D,,,,,,#',
            '###,,###',
            '..#C,W..',
            'Z.##D#.P',
        },
    },
    precinct = {
        {
            '########',
            '#C,#,,C#',
            '#,,W,,,#',
            '#,##,#D#',
            '#,,,,#.P',
            '#D####..',
            '.....PZ.',
            'P.Z.....',
        },
        {
            'P.Z..P..',
            '####D###',
            '#C,,,,C#',
            '#,####,#',
            '#,W,C#,#',
            '#,#,,#,#',
            '#D#D##D#',
            '..Z...P.',
        },
    },
    port = {
        {
            '##.##.##',
            '#C.P#.C#',
            '#D.##.D#',
            '..Z..P..',
            'P..Z....',
            '#D.##.D#',
            '#C.#P.C#',
            '##.##.##',
        },
        {
            'P.####.P',
            '..#C,D..',
            '..W,,#.Z',
            '..##D#..',
            'Z..P....',
            '.###.###',
            '.#C,.,C#',
            '.##D.D##',
        },
        {
            '..#..#.P',
            'P.#Z.#..',
            '..#..#..',
            '..D,,E..',
            'Z.#CC#.P',
            '..W,,#..',
            '..#..#..',
            'P.#..#Z.',
        },
    },
    rail = {
        {
            'Z..P...Z',
            '########',
            '#C,,,,C#',
            'D,,##,,D',
            '#,,W#,,#',
            '##D##D##',
            '........',
            'P..Z...P',
        },
        {
            'P......Z',
            '.##DD##.',
            '.#C,,C#.',
            '.W,,,,W.',
            '.#C,,,#.',
            '.##EE##.',
            '..P..P..',
            'Z.......',
        },
    },
    lab = {
        {
            '###D####',
            '#C,,#,C#',
            '#,#,W,,#',
            '#,#,#,#D',
            'D,#,,,#P',
            '#,####,#',
            '#C,,,,C#',
            '####D###',
        },
        {
            'P.#D#..P',
            '..#,#.Z.',
            '###,####',
            '#C,,,,CD',
            '#,#WW#,#',
            'D,#CC#,#',
            '#,,,,,,#',
            '####D###',
        },
        {
            'Z######.',
            '.#C,,,#P',
            '.D,##,D.',
            '.#,#C,#.',
            '.#,W,,#.',
            '.D,##,#.',
            'P#,,,C#.',
            '.##D###Z',
        },
    },
    -- 地标模板
    plaza = {
        {
            'P.....P.',
            '.#....#.',
            '........',
            'Z...X...',
            '........',
            '........',
            '.#....#.',
            '.P.Z..P.',
        },
    },
    checkpoint = {
        {
            '########',
            '#P....P#',
            '#......#',
            '#...X..#',
            '#......#',
            '#P....P#',
            '###..###',
            'Z......Z',
        },
    },
    overpass = {
        {
            '########',
            'P......P',
            '........',
            '....X...',
            '........',
            'P......P',
            '########',
            'Z..P...Z',
        },
    },
    helipad = {
        {
            '##.P..##',
            '#P....P#',
            '........',
            'P...X..P',
            '........',
            '........',
            '#P....P#',
            '##..P.##',
        },
    },
    vault = {
        {
            'P..Z...P',
            '.#####..',
            '.#C,C#..',
            '.#,X,#.P',
            '.D,,,W..',
            '.#C,,#..',
            '.##D##..',
            'Z.....P.',
        },
    },
}


-- EntryMap 已放置固定街景。保留地标模板及局内随机物资。
if rawget(_G, 'DeadzoneCoastalScene') then
    CityBlocks.editor_seed = 20261227
    local lots = {
        {'Z.P...Z.', '.C....P.', '..####..', '..####..', '..####..', '..####..', '.P....C.', 'Z..P...Z'},
        {'Z..P..Z.', '.C....P.', '..####..', '..####..', '..####..', '..####..', '.P....C.', 'Z...P..Z'},
    }
    for _, key in ipairs({'housing','shops','hospital','precinct','port','rail','lab'}) do
        CityBlocks.templates[key] = lots
    end
end

return CityBlocks
