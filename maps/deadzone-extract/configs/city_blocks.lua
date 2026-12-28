--[[
    城市规格：尺寸、片区、街廓脾气、地标与地标模板
    ================================================================
    街道走向来自 configs/city_skeletons.lua（真实老城区），楼、院子、小巷由生成器现盖。
    地标模板是字符画，尺寸不限，字符含义见 shared/scripts/world/city_generator.lua。
    想加一种地标样式，往对应模板里再画一张就行，不用动代码。
    网页原型读取的是由 tools/build_prototype_data.py 从本表导出的同一份数据。
]]

local ROOT = (...):match('^(.*)configs%.') or ''

local CityBlocks = {
    skeletons       = require(ROOT .. 'configs.city_skeletons'),
    width           = 72,    -- 全城 72×72 格
    cell_size       = 140,   -- 每格边长（Y3 单位），全城约 10080×10080
    trunk_cells     = 10,    -- 中间十字商圈的宽度（格）

    -- 小巷
    link_reach      = 8,     -- 断头巷往前几格以内有路就考虑打通
    link_permille   = 750,

    -- 楼
    building_rooms  = 3,     -- 最多几间连成一栋
    hall_permille   = 250,   -- 不隔断、留成大厅的概率
    through_permille = 700,  -- 有后门、能穿堂而过的概率
    sealed_permille = 380,   -- 后门被封堵的概率
    weak_permille   = 260,   -- 薄墙（可炸开）的概率
    solid_max       = 64,    -- 实心楼最大占地（格），再大就改成能进的楼
    crate_permille  = 800,   -- 每间屋子放物资锚点的概率

    -- 动线
    gates           = 4,     -- 警报捷径
    barricades      = 8,     -- 路障
    block_tries     = 60,
    block_gap       = 9,     -- 相邻两处路障至少隔几格
    detour_min      = 6,     -- 绕行太短的路障没意义，太长的会让人烦
    detour_max      = 70,
    gate_detour     = 18,    -- 绕行这么远以上才值得做成警报捷径
    covers          = 20,    -- 路边废车
    covers_max      = 44,    -- 连同挡视线的在内
    sight_max       = 24,    -- 直视距离超过这么多格就在路中间横一辆车
    crates_min      = 18,    -- 每个片区至少这么多物资锚点
    prop_slots      = 130,
    spawns          = 120,
    spawn_gap       = { 3, 4, 4, 6 },  -- 死胡同、小巷、院子、街面各自的最小间隔

    spawn_district  = 'residential',
    core_district   = 'lab',
    trunk_district  = 'downtown',
    side_districts  = { 'civic', 'industrial' },
}

-- 片区：themes 决定出什么箱子；lot 是街廓最大边长（越小巷子越密）；lots 是盖楼、留院子、做实心楼的权重
CityBlocks.districts = {
    residential = {
        name = '生活街区', lot = 8,
        themes = { { 'housing', 75 }, { 'shops', 25 } },
        lots   = { { 'rooms', 64 }, { 'yard', 18 }, { 'solid', 18 } },
    },
    downtown = {
        name = '主干道商圈', lot = 10,
        themes = { { 'shops', 60 }, { 'housing', 40 } },
        lots   = { { 'rooms', 62 }, { 'yard', 10 }, { 'solid', 28 } },
    },
    civic = {
        name = '医院与警务区', lot = 10,
        themes = { { 'hospital', 50 }, { 'precinct', 50 } },
        lots   = { { 'rooms', 66 }, { 'yard', 16 }, { 'solid', 18 } },
    },
    industrial = {
        name = '物流港与轨道', lot = 12,
        themes = { { 'port', 60 }, { 'rail', 40 } },
        lots   = { { 'rooms', 54 }, { 'yard', 30 }, { 'solid', 16 } },
    },
    lab = {
        name = '核心研究所', lot = 11,
        themes = { { 'lab', 100 } },
        lots   = { { 'rooms', 72 }, { 'yard', 14 }, { 'solid', 14 } },
    },
}

-- 地标：每局由种子决定落在本片区的哪里。
-- pull 为正时往出生角靠，为负时往远处推，用来拉开「出门 → 撤离」的路程。
CityBlocks.landmarks = {
    { key = 'squad_spawn',      district = 'residential', template = 'shelter',    pull = 3 },
    { key = 'extract_tunnel',   district = 'residential', template = 'checkpoint', pull = -2 },
    { key = 'extract_hospital', district = 'civic',       template = 'plaza',      pull = -1 },
    { key = 'extract_overpass', district = 'industrial',  template = 'overpass',   pull = -1 },
    { key = 'extract_helipad',  district = 'lab',         template = 'helipad',    pull = -2 },
    { key = 'vault',            district = 'civic',       template = 'vault' },
    { key = 'comms_hub',        district = 'downtown',    template = 'plaza' },
    { key = 'safehouse_1',      district = 'downtown',    template = 'safehouse' },
    { key = 'safehouse_2',      district = 'civic',       template = 'safehouse' },
    { key = 'safehouse_3',      district = 'industrial',  template = 'safehouse' },
    { key = 'switch_1',         district = 'residential', template = 'substation' },
    { key = 'switch_2',         district = 'civic',       template = 'substation' },
    { key = 'switch_3',         district = 'industrial',  template = 'substation' },
    { key = 'site_1',           district = 'industrial',  template = 'market' },
    { key = 'site_2',           district = 'downtown',    template = 'market' },
    { key = 'site_3',           district = 'civic',       template = 'courtyard' },
    { key = 'site_4',           district = 'lab',         template = 'vault' },
    { key = 'site_5',           district = 'residential', template = 'courtyard' },
    { key = 'site_6',           district = 'downtown',    template = 'vault' },
}

CityBlocks.templates = {
    -- 出发点：带两道门的临时避难所，门外就是巷口
    shelter = {
        {
            '.P....P.',
            '.######.',
            '.#C,,,#.',
            '.S,X,,S.',
            '.#,,,C#.',
            '.######.',
            '...P....',
        },
        {
            '..P...P.',
            '.######.',
            '.#,,,CS.',
            '.#,X,,#.',
            '.SC,,,#.',
            '.######.',
            'P....P..',
        },
    },
    -- 中途安全屋：前后两道门，穿过去就是下一段路
    safehouse = {
        {
            '.......',
            '.#####.',
            '.S,,C#.',
            '.#,X,S.',
            '.#####.',
            '...P...',
        },
        {
            '...P..',
            '.#S##.',
            '.#,C#.',
            '.#X,#.',
            '.#,,#.',
            '.##S#.',
            '......',
        },
    },
    -- 四合院：天井能走通，四角是厢房，其中一间要炸墙
    courtyard = {
        {
            '###.####',
            '#C,D.F,#',
            '#,,#.#,#',
            '....X...',
            '#,,#.#,#',
            '#C,E.WC#',
            '####.###',
        },
        {
            '####.###',
            '#,,D.#C#',
            '#C,#.F,#',
            '...X....',
            '##W#.#E#',
            '#C,#..,#',
            '#####.##',
        },
    },
    -- 摊位市场
    market = {
        {
            '..P..P..',
            '.##..##.',
            '........',
            'Z..X...P',
            '.##..##.',
            'P......Z',
            '.##..##.',
        },
        {
            'P.....P.',
            '.#.##.#.',
            '.#....#.',
            '...X...Z',
            '.#....#.',
            '.#.##.#.',
            'Z..P...P',
        },
    },
    -- 变电小院
    substation = {
        {
            'P....P',
            '.##.#.',
            '.#X..Z',
            '.#..#.',
            '.####.',
            'P.....',
        },
    },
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

return CityBlocks
