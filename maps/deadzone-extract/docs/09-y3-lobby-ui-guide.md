# 界面说明：营地、战斗界面与离线预览

> 全部界面由脚本在运行时创建，**不需要在 Y3 的界面编辑器里摆任何控件**。旧版手动搭建 `deadzone_lobby` 的做法已取消。

## 一、有哪些界面

| 界面 | 打开方式 | 脚本 |
|---|---|---|
| 营地八页：出征、干员、天赋、仓库、基地、军需、任务、商城 | 开局自动显示，出发后隐藏 | `scripts/ui/lobby_ui.lua` 画，`scripts/ui/camp_pages.lua` 出内容 |
| 战斗界面：目标、血量护甲、武器、快捷栏、队友、读条、F 键提示、三选一强化 | 出发后自动显示 | `scripts/ui/raid_ui.lua` |
| 背包 | Tab | `scripts/ui/raid_bag.lua` |
| 战术地图 | M | `scripts/ui/tac_map.lua` |
| 结算页 | 撤离或全员阵亡后自动显示 | `scripts/ui/raid_ui.lua` |

战术地图只显示已经走近过的安全屋和警报捷径。情报中心升到 2 级后，开局就全部标出。

颜色、字号、按钮、进度条统一写在 `scripts/ui/camp_style.lua`，换配色只改这一个文件。

## 二、不开编辑器看界面

在 `maps/deadzone-extract/` 目录执行，需要 `lupa` 和 `pillow`：

```powershell
uv run --with lupa --with pillow python tools/render_ui.py
```

它跑的是真实的界面脚本，把每一页画成 `docs/previews/ui_*.jpg`，并检查文字有没有超出框。只看某几页时在后面加名字，例如 `stash raid`。

预览用的是本机微软雅黑，引擎里的字宽会有细微差别。

## 三、图标

- 图标在 `assets/ui/icons/`，共 184 张：176 张由 `tools/build_icons.py` 画出，8 张城市缩略图由 `tools/build_city_thumbs.py` 按真实骨架生成。干员和战区大图在 `assets/ui/`。
- 图标导入编辑器后才有编号，由 [一键导入](04-windows-30min-quickstart.md#第-5-步一键导入图标官方素材与场景) 自动写进 `configs/camp_art_ids.lua`，不用手填。
- **还没导入时界面照样能用**：图标的位置改显示文字牌。
- 换掉某张图标：覆盖同名 PNG，再跑一次导入，只会重传改过的图。

## 四、改内容去哪里

| 想改什么 | 文件 |
|---|---|
| 每日任务、成就 | `configs/missions.lua` |
| 基地设施、制造配方 | `configs/expedition.lua` |
| 天赋、角色、背包、商店价格 | `configs/` 下对应文件，界面自动跟着变 |
| 某一页的文字与按钮 | `scripts/ui/camp_pages.lua` |

## 五、防误触与小屏

- 一次花费 5000 以上、或出售稀有物品，要点两次才生效。
- 每位玩家只看到自己的面板，准备状态全队同步。
- 画面比 1920×1080 小时整体等比缩小。

## 六、商城上架

在 `configs/platform_store.lua` 和 `configs/comfort_modules.lua` 填入后台分配的 `store_key`。没填的商品只显示说明，不能购买。本地调试先把 `configs/game_balance.lua` 的 `debug_commands` 改为 `true`，再用 `-mock_pay 商品ID` 检查权益是否到账，发布前改回。
