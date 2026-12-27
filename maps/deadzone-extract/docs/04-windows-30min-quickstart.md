# Windows 上手 Y3 编辑器 · 30 分钟跑通第一局

不需要先做完模型和音效。下面几步做完就能进游戏跑通搜刮、布防、守尸潮、撤离。

## 第 1 步：建图与挂载脚本（5 分钟）

1. 新建空白地图工程，用 VS Code 的 `sumneko.y3-helper` 初始化 `script/y3/`。
2. 在 `maps/deadzone-extract/` 目录执行，把脚本装进工程（路径换成你自己的）：

   ```powershell
   python tools/build_script_package.py "D:/DeadzoneMap/maps/EntryMap/script"
   ```

   它会生成 `script/deadzone/`，里面有 `configs/`、`scripts/` 和跨图共用的 `shared/scripts/`。手动复制时别漏掉仓库根目录的 `shared/`，否则启动就会报找不到模块。
3. 在工程入口脚本（`可重载的代码.lua` 或 `main.lua`）在已有的 `require 'y3'` 后加入以下两行。若已加载游戏入口，只补第一行。

   ```lua
   DeadzoneSceneModel = require('deadzone.shared.scripts.scene_model')(GameAPI, Fix32)
   include 'deadzone.scripts.main'
   ```

以后更新脚本重跑第 2 条即可。工具会把原有的三个目录备份到与 `script` 同级的 `deadzone-backup-*` 目录。若 v1.4 使用了软链接或目录联接，先备份工程编号表，解除链接并保留源目录，再把旧表放回普通目录 `script/deadzone/configs/editor_ids.lua` 后安装。

安装工具会保留工程的 `configs/editor_ids.lua`，加载时从 `configs/editor_defaults.lua` 补齐缺失字段。旧表中已有的 0 也会保留。需要绑定新资源时，参照默认表在旧表的 `return EditorIDs` 之前补入对应字段。

### 运行时占位场景

出发后分帧生成。修改仓库的 `configs/scene_models.lua`，再重新打包、重新运行地图。这里使用模型资源编号，填 0 关闭单项。墙体按 140 单位一格放置，替换时要核对模型原始尺寸和朝向。路面和树仅作装饰。
工程 `editor_ids.lua` 的 props 使用可破坏物编号，优先于同名占位模型。删除入口中的 DeadzoneSceneModel 赋值并重启可关闭整套占位场景。

## 第 2 步：最小物编（10 分钟）

从官方免费资源里挑模型，建好后把数字 ID 填到工程里的 `deadzone/configs/editor_ids.lua`。

| 物编 | 类型 | 填到哪些键 |
|---|---|---|
| 持枪士兵 | 单位 | `units.survivor_hero` |
| 普通丧尸 | 单位 | `units.zombie_walker`、`zombie_runner`、`zombie_screamer` |
| 壮汉丧尸 | 单位 | `units.zombie_riot`、`zombie_boomer`、`zombie_hunter`、`zombie_tyrant` |
| 防护墙 | 单位，带碰撞 | `units.fort_wall_riot`、`fort_wire`、`fort_claymore`、`fort_ammo_box`、`fort_floodlight` |
| 哨戒炮 | 单位 | `units.fort_turret_mg`、`fort_turret_sg`、`fort_turret_gatling` |
| 木箱、信标 | 单位 | `units.loot_crate`、`airdrop_crate`、`extract_beacon`、`rescue_heli`、`ally_relic_bag` |
| **一段墙** | **可破坏物，宽 140** | `props.wall_solid`、`wall_weak`、`door_sealed` |

- **正式试玩请绑定三种墙体**。未绑定的墙段会开放通行，密室和战斗难度会受到影响。
- 表里已有的 `1342…` 数字是占位，**没建对应物编的键要改成 `0`**，这样才会按 `unit_fallbacks` 借用别的单位。`survivor_hero` 必须真实存在。
- 音效、特效、投射物、街边物件首日全留 `0`，脚本会跳过表现，逻辑照常。
- 单位的**攻击范围**在物编里设置，建议值见 [素材清单第五节](02-assets-audio-checklist.md#五物编里要手动设置的数值)。英雄关闭原生自动普攻，否则按 Z 停火后仍会攻击。

## 第 3 步：地形与阵营（5 分钟）

1. 地形至少 `12000 × 12000`，中心在原点，**保持平整空地**。街区、墙、撤离点和刷怪位都由种子生成，占地约 `10080 × 10080`，不需要手摆。
2. 玩家 1~4 设为用户玩家、互为友军；玩家 31 设为与他们敌对。
3. 在存档设置里使用 1 号表槽（禁用整表覆盖，局外档案按键分段保存），将 2、3、4 号槽设置为整数，默认值 0，依次保存三张图各自的成功撤离次数。1 号槽交替保留两份快照，写入后回读再切换。退出并重进后核对仓库、金币与撤离次数。

## 第 4 步：进游戏验证

先用测试工程，不要动正式存档。

1. 队长输入 `-map 1`、`-seed 582914`，全部玩家点准备后开局，等待期间不会自动开始。绕城走一圈，确认墙的位置和碰撞一致。
2. 再开一局同样的种子，城市应完全相同，物资不同；加 `-lock_loot` 后物资也相同。
3. 对着燃油桶开几枪：应先漏油，再遇明火才轰燃。拧开消防栓后走进水里，身上的火应熄灭。
4. 平时应完全没有背景音乐；引来一群追兵后低频脉冲渐入，脱离几秒后渐出。没绑 `threat_*` 时应静默且不报错。
5. 按 M 找到 1 号撤离点，按 X 呼救，布防，按 E 放下闸门。最后八秒先测全员 Y，再测有人不同意，应直接登机。
6. 被猎手按倒时，队友打死猎手或扔震撼弹应立刻脱身。

需要快速调试时，把工程里 `configs/game_balance.lua` 的 `debug_commands` 改为 `true`，可用 `-gun m249`、`-fort turret_mg`、`-strike`、`-airdrop`、`-extract 1`。发布前改回 `false`。

**地形碰撞码**：只有自己在编辑器里手摆了额外障碍时才需要。站到障碍旁输入 `-collision` 读出类型码，填进 `editor_ids.lua` 的 `terrain.solid_collision_types`。官方文档没列出这些取值，所以默认留空。

## ProjectName001 本地联调

当前测试工程使用 Y3 幸存者模板。保留 Main 画板，停用模板的初始化、升级、角色出生和敌人死亡逻辑，避免两套刷怪与镜头控制同时启动。工程本地的 editor_ids.lua 设置了 camp_hero_id = 1 与 ui.hide_survivor_template = true。其他模板请先核对预放单位和画板名称。

1. 重新打开工程再运行。营地里等一分钟，确认不会直接进入战斗。
2. 选滨海都会、标准模式，点准备出发。战斗栏显示生命、武器、弹药、背包与最近撤离点。靠近物资按 F，按 M 查路线，到撤离点按 X 呼救。
3. 撤离或全员阵亡后，核对资金、经验、入仓数量与撤离记录。点击返回营地或输入 `-camp`，全员确认后请求 Y3 重载当前关卡。用 `-exit` 结束个人对局。
4. 第一张图成功撤离两次，再进营地确认第二张图解锁。另行关闭并重开测试，检查角色、仓库和余额是否保留。结算页的写入提示只代表 Y3 表槽即时回读成功，不能证明平台已完成跨局同步。
5. 联机时测试队长掉线、60 秒内重连和超时退出。整备期成员变化会清除准备状态，重新确认后出发。在线但未准备的玩家不会被强制开局。
