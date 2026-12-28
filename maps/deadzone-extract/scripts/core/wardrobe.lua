--[[
    换装与素材切换
    ================================================================
    角色出场时穿什么、感染者长什么样、-assets 指令换一套素材后怎么立刻看到。
]]

local ROOT = (...):match('^(.*)scripts%.') or ''
local State         = require(ROOT .. 'scripts.core.state')
local Assets        = require(ROOT .. 'scripts.core.assets')
local FxLights      = require(ROOT .. 'scripts.core.fx_lights')
local HudBridge     = require(ROOT .. 'scripts.ui.hud_bridge')
local PlatformStore = require(ROOT .. 'scripts.meta.platform_store')

local Wardrobe = {}

local SKINS = { 'skin_gold_tracer', 'skin_blackhawk_flare' }

---穿上已拥有的皮肤或角色模型，都没绑定就保持物编原样
function Wardrobe.dress(pdata)
    local model
    for _, skin in ipairs(SKINS) do
        if not model and PlatformStore.has_sku(pdata.player, skin) then
            model = Assets.id('models', skin)
        end
    end
    Assets.set_model(pdata.hero, model or Assets.id('models', 'char_' .. pdata.class_id))
end

---场上所有人和感染者按当前选择重新换一遍
function Wardrobe.refresh()
    for _, pdata in y3.util.sortPairs(State.players) do
        if pdata.hero and pdata.class_id then
            Wardrobe.dress(pdata)
        end
    end
    for _, zdata in y3.util.sortPairs(State.zombies) do
        if zdata.unit:is_alive() then
            Assets.set_model(zdata.unit, Assets.id('models', zdata.cfg.unit_id_key))
        end
    end
end

---`-assets`                    看每一类在用哪套、备好了多少
---`-assets models=cyber`       整类换
---`-assets sfx.fire_akm=mine`  只换一个键。正在响的循环音放完为止，下一次用新的
function Wardrobe.command(pdata, arg)
    local slot, value = arg:match('^([%w_%.]+)=([%w_]+)$')
    if not slot then
        for _, line in ipairs(Assets.describe()) do
            HudBridge.notify(pdata.player, line)
        end
        HudBridge.notify(pdata.player, '换一套：-assets models=cyber；只换一个键：-assets sfx.fire_akm=generated')
        return
    end
    local ok, reason = Assets.use(slot, value)
    if not ok then
        HudBridge.notify(pdata.player, reason)
        return
    end
    FxLights.clear()
    Wardrobe.refresh()
    HudBridge.broadcast(string.format('素材已切换：%s=%s，只管本局。长期使用请运行 y3_import.py use', slot, value))
end

return Wardrobe
