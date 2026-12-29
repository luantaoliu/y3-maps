# Windows 上手 Y3 编辑器 · 30 分钟跑通第一局

模型、音效、特效都有现成的。下面几步做完就能进游戏跑通搜刮、布防、守尸潮、撤离。

## 哪些可以提前做，哪些要开着编辑器

| 内容 | 要开编辑器吗 |
|---|---|
| 脚本、配置、界面、入口 `main.lua` | **不用**。工程文件夹在就能装 |
| 图标（184 张）与战区大图 | 要。编号由编辑器分配 |
| 场景：楼房、院墙、废车、路灯、地面贴图 | 要。摆件由编辑器写进地图文件 |
| 单位、弹道的物编 | **不用**。由代码写入，见第 2 步 |
| 官方模型、特效、音效 | 要。自动挑选并下载，见第 5 步 |
| 代码合成的音效 | 要，且需要手动拖进资源管理器一次 |

先新建工程、装好脚本和物编，等编辑器就绪后再跑第 5 步的一条命令，图标、官方素材和场景会一次导完。

## 第 1 步：建图与挂载脚本（5 分钟）

1. 新建空白地图工程，用 VS Code 的 `sumneko.y3-helper` 初始化 `script/y3/`。
2. 在 `maps/deadzone-extract/` 目录执行（路径换成你自己的工程）：

   ```powershell
   python tools/y3_import.py scripts "D:/DeadzoneMap"
   ```

   它会生成 `script/deadzone/`，并在入口 `main.lua` 里接好启动代码。加 `--dry-run` 只看会改什么，不写入。
3. 用 `python tools/y3_import.py check "D:/DeadzoneMap"` 查看脚本、物编、图标、素材、场景各自的状态。

以后更新脚本重跑第 2 条即可，已导入的图标编号和场景记录会保留。工具会把原有的三个目录备份到与 `script` 同级的 `deadzone-backup-*` 目录。若 v1.4 使用了软链接或目录联接，先备份工程编号表，解除链接并保留源目录，再把旧表放回普通目录 `script/deadzone/configs/editor_ids.lua` 后安装。

安装工具会保留工程的 `configs/editor_ids.lua`，加载时从 `configs/editor_defaults.lua` 补齐缺失字段。旧表中已有的 0 也会保留。需要绑定新资源时，参照默认表在旧表的 `return EditorIDs` 之前补入对应字段。

### 运行时占位场景

出发后分帧生成。修改仓库的 `configs/scene_models.lua`，再重新打包、重新运行地图。这里使用模型资源编号，填 0 关闭单项。墙体按 140 单位一格放置，替换时要核对模型原始尺寸和朝向。路面和树仅作装饰。
工程 `editor_ids.lua` 的 props 使用可破坏物编号，优先于同名占位模型。删除入口中的 DeadzoneSceneModel 赋值并重启可关闭整套占位场景。

## 第 2 步：写入物编（1 分钟）

单位和弹道的物编由代码写进工程，不用在编辑器里手动建，也不需要开着编辑器：

```powershell
python tools/y3_import.py objects "D:/DeadzoneMap"
```

攻击范围、碰撞大小、移速、英雄关闭原生普攻都已配好。之后在编辑器里调过的数值，重跑不会被冲掉。工程里自己填过编号的单位仍然优先，细节见 [素材切换与物编生成](11-assets-and-objects.md#三物编)。

墙体和街边物件用官方模型直接摆出来，不需要可破坏物的物编。想用自己做的可破坏物，把编号填进 `editor_ids.lua` 的 `props`，墙体单格宽 140。

## 第 3 步：地形与阵营（5 分钟）

1. 地形至少 `12000 × 12000`，中心在原点，**保持平整空地**。街区、墙、撤离点和刷怪位都由种子生成，占地约 `10080 × 10080`，不需要手摆。
2. 玩家 1~4 设为用户玩家、互为友军；玩家 31 设为与他们敌对。
3. 在存档设置里使用 1 号表槽（禁用整表覆盖，局外档案按键分段保存），将 2、3、4 号槽设置为整数，默认值 0，依次保存三张图各自的成功撤离次数。1 号槽交替保留两份快照，写入后回读再切换。退出并重进后核对仓库、金币与撤离次数。

## 第 4 步：进游戏验证

先用测试工程，不要动正式存档。

1. 队长输入 `-map 1`、`-seed 582914`，全部玩家点准备后开局，等待期间不会自动开始。绕城走一圈，确认墙的位置和碰撞一致。
2. 再开一局同样的种子，城市应完全相同，物资不同；加 `-lock_loot` 后物资也相同。
3. 对着燃油桶开几枪：应先漏油，再遇明火才轰燃。拧开消防栓后走进水里，身上的火应熄灭。
4. 平时应完全没有背景音乐；引来一群追兵后低频脉冲渐入，脱离几秒后渐出。`-assets sfx=off` 后应静默且不报错。
5. 按 M 找到 1 号撤离点，按 X 呼救，布防，按 E 放下闸门。最后八秒先测全员 Y，再测有人不同意，应直接登机。
6. 被猎手按倒时，队友打死猎手或扔震撼弹应立刻脱身。

需要快速调试时，把工程里 `configs/game_balance.lua` 的 `debug_commands` 改为 `true`，可用 `-gun m249`、`-fort turret_mg`、`-strike`、`-airdrop`、`-extract 1`。发布前改回 `false`。

**地形碰撞码**：只有自己在编辑器里手摆了额外障碍时才需要。站到障碍旁输入 `-collision` 读出类型码，填进 `editor_ids.lua` 的 `terrain.solid_collision_types`。官方文档没列出这些取值，所以默认留空。

## 雾松岭

本地 `DeadzoneExtract/EntryMap` 已保存雾松岭，可直接运行。战区共用这个场景，网页试玩仍使用随机城市。

重建前备份整个 EntryMap。以下命令会覆盖 65×65 格点的地形高度、地表和 `dz_city_` 摆件。修改生成器后先运行不带 `--check` 的生成命令，更新场景包和玩法数据。安装对应版本的脚本，用 Y3 打开地图后在源码目录执行以下命令。

```powershell
python tools/build_ridge.py --check
python tools/y3_import.py scene "C:/Program Files/y3/games/2.0/game/LocalData/DeadzoneExtract" assets/scenes/ridge.json
```

确认 `script/deadzone/configs/baked_city.lua` 包含 `plan = 'ridge'` 和种子 582951。实测时从山脚出发，分别沿公路和林径到山顶，检查弯道碰撞、树冠遮挡和闸门绕行。

## 海关大道

从雾松岭切回海关大道时会把地形恢复为平地。切换场景会替换已有的 `dz_city_` 摆件并重新绘制地面，请先备份手动修改。保存到 Program Files 需要对工程目录有写权限。

1. 在地图源码目录运行 `python tools/build_bayfront.py --check`。修改街区后去掉 `--check` 重新打包。
2. 安装新版脚本并打开 65×65 格点的工程，再运行以下命令。需要保留现有物编时只运行场景命令。
3. 确认 `script/deadzone/configs/baked_city.lua` 包含 `plan = 'bayfront'` 和种子 582950。检查路口标线与道路平行，楼房没有侵占车道。首次下载模型后如有缺失，保存并重新打开工程。

```powershell
python tools/y3_import.py scene "C:/Program Files/y3/games/2.0/game/LocalData/DeadzoneExtract" assets/scenes/bayfront.json
```

同一个 EntryMap 中切换战区仍沿用固定街区。恢复程序生成的城市时需要同时撤掉场景摆件、固定配置并恢复地面。下一节的常规场景包、海关大道和雾松岭三选一。

## 第 5 步：一键导入图标、官方素材与场景

用编辑器打开这张地图并保持打开，然后执行：

```powershell
python tools/y3_import.py all "D:/DeadzoneMap" --scene assets/scenes/dz_city_1_582941.json
```

本机 `DeadzoneExtract/EntryMap` 是 64×64 格（65×65 格点），上面的标准场景包适用于 129×129 格点。小地图请使用已经生成的 `_65pt.json`，保留可玩区坐标，只裁掉边界外的地表和外围装饰。仅接入场景时运行以下命令。

```powershell
python tools/y3_import.py scene "C:/Program Files/y3/games/2.0/game/LocalData/DeadzoneExtract" assets/scenes/dz_city_1_582941_65pt.json
```

换种子时用 `python tools/build_scene_pack.py --map 1 --seed 582941 --grid-points 65` 重新生成。导入后确认场景已保存，且工程的 `script/deadzone/configs/baked_city.lua` 与场景包的地图编号、种子一致。

- 中断后重跑同一条命令会接着做，不会重复导入。
- 官方素材挑了哪些，写在工程的 `deadzone/configs/asset_match.md`。换一套或换单个，见 [素材切换](11-assets-and-objects.md#二切换素材)。
- 场景只清理名字以 `dz_city_` 开头的旧摆件，其他摆件不动。
- 一张 Y3 地图只能存一套摆件，所以导入后**三个战区都固定用种子 582941 的这座城**，差别只剩敌人、规则和物资。它适合看最终画面。
- **想要每局不同的城市**：不加 `--scene` 即可，墙体会用占位模型现场拼出来。已经导入过的，在编辑器里删掉 `dz_city_` 摆件，再删掉工程里的 `deadzone/configs/baked_city.lua`。
- 换一座城：先 `python tools/build_scene_pack.py --map 1 --seed 你的种子`（需要 `lupa` 和 `pillow`），同名 PNG 是俯视预览。

**导入后先看三处**

1. 小地图和战术地图上北方应朝上。若上下颠倒，把 `scripts/core/city.lua` 里的 `City.NORTH` 由 `-1` 改成 `1`。
2. 楼房应贴合路边。偏大或偏小时，改 `tools/build_scene_pack.py` 开头各类楼房的 `span`，重新生成再导入。
3. 如果用的是以前的联调工程，场上可能还有 `槐巷_` 开头的约一千个旧摆件和 `滨海_中心路灯`。导入工具不会动它们，请在编辑器里自行确认后删除，否则会和新城叠在一起。

## ProjectName001 本地联调

当前测试工程使用 Y3 幸存者模板。保留 Main 画板，停用模板的初始化、升级、角色出生和敌人死亡逻辑，避免两套刷怪与镜头控制同时启动。工程本地的 editor_ids.lua 设置了 camp_hero_id = 1 与 ui.hide_survivor_template = true。其他模板请先核对预放单位和画板名称。

1. 重新打开工程再运行。营地里等一分钟，确认不会直接进入战斗。
2. 选滨海都会、标准模式，点准备出发。战斗栏显示生命、武器、弹药、背包与最近撤离点。靠近物资按 F，按 M 查路线，到撤离点按 X 呼救。
3. 撤离或全员阵亡后，核对资金、经验、入仓数量与撤离记录。点击返回营地或输入 `-camp`，全员确认后请求 Y3 重载当前关卡。用 `-exit` 结束个人对局。
4. 第一张图成功撤离两次，再进营地确认第二张图解锁。另行关闭并重开测试，检查角色、仓库和余额是否保留。结算页的写入提示只代表 Y3 表槽即时回读成功，不能证明平台已完成跨局同步。
5. 联机时测试队长掉线、60 秒内重连和超时退出。整备期成员变化会清除准备状态，重新确认后出发。在线但未准备的玩家不会被强制开局。
