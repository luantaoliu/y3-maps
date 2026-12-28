--[[
    素材来源：每一类素材有哪几套可选，默认按什么顺序找
    ================================================================
    换一套只要一条命令，不用改任何编号：
      进游戏前  python tools/y3_import.py use <Y3工程> models=cyber sfx=generated
      游戏里试  -assets models=cyber          （只管本局，方便对比）
    只换一个键：sfx.fire_akm=generated 或 vfx.vfx_steam=104289

    各套的编号不在这里。导入工具把真正下载好、导入好的编号写进工程的
    configs/asset_bindings.lua，没导入过的来源自动跳过，不会出现看不见的角色。
    选中的那套缺某个键时，按 default 的顺序借用，全都没有才静默跳过。

    tactical 官方写实军事，cyber 官方机械禁卫，official 官方资源库，generated 代码生成，
    mine 是 configs/editor_ids.lua 里自己填的编号；off 是整类关掉。
    本表由 tools/y3_import.py 按行读取，请保持一行一类。
]]

return {
    order = { 'models', 'vfx', 'lights', 'sfx', 'units', 'projectiles' },
    categories = {
        models      = { label = '角色模型', default = 'mine tactical', sources = 'tactical cyber mine off' },
        vfx         = { label = '粒子特效', default = 'mine official', sources = 'official mine off' },
        lights      = { label = '代码灯光', default = 'on', sources = 'on off' },
        sfx         = { label = '音效', default = 'mine official generated', sources = 'official generated mine off' },
        units       = { label = '单位物编', default = 'mine generated', sources = 'generated mine' },
        projectiles = { label = '弹道物编', default = 'mine generated', sources = 'generated mine off' },
    },
}
