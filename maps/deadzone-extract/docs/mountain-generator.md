# 按尺寸生成山地

在 `maps/deadzone-extract` 目录使用 Python 3.10 或更新版本。生成器只依赖标准库。同一版程序和参数可复现相同地图。输出文件已存在时会停止。

```sh
python tools/generate_map.py mountain.json --width 250 --height 250 --seed 582951 --river-count 2 --village-count 5 --cache-count 6 --forest-density 0.45 --building-density 0.14
python tools/preview_map.py mountain.json mountain.png
```

第二行绘制俯视示意图，需 Pillow 10.1 或以上。S 为出生点，十字为避难所，A、R、V、B 分别是窄巷、公路、村落、河岸撤离候选点，红色短线为闸门。预览按地表编号着色，河床用蓝灰色标示，实际 Y3 材质和光照会有差异。

![250 米山地候选点](previews/mountain_t1_250.png)

## 每局选点和全队撤离

[250 米成品包](../assets/scenes/mountain_t1_250.json)保留 5 条单口窄巷和 16 个可撤离位置。图一开局时从 4 处窄巷、5 处公路、4 处村落和 3 处河岸中抽 4 个出口。默认 65% 的对局有一个窄巷出口，其余位置从普通候选中无放回抽取。所有玩家共享同一组位置。图二、图三沿用各自的出口数量限制。旧包没有候选数组时沿用固定地标。

按 **M** 查看本局出口，靠近后按 **X**，也可以右键点击。第一名完成 2.5 秒呼救读条的队员为全队锁定唯一出口。读条取消不锁定。布防 30 秒，再守 180 秒。队员全离开守点圈时暂停倒计时。用 `-seed 六位数字` 和 `-lock_loot` 可复现出口与掉落。使用本页 250 米成品包时，在图一整备期依次输入 `-seed 582917`、`-lock_loot`，全员准备后，4 号出口位于窄巷尽头。

[选址代码](../tools/mountain_exits.py)在建筑、闸门和补给支路落位后检查完整的巷道轮廓，边界只留一个连续开口。巷内不分配刷怪点，目标在巷内时尸潮从对应的主路口进入。未作为撤离点的窄巷按[山地配置](../configs/ridge.lua)独立抽取普通补给、高级补给或空地。小图空间不足时减少巷道数量，缺少某类普通候选时优先从其他已启用类型补足。没有合格窄巷时只抽普通出口。普通出口不足以满足本局数量时生成失败。

更新已有 Y3 工程需同时更新脚本和场景。仅替换 Lua 无法给旧场景增加地形、窄巷或候选坐标。

## 参数

| 命令行参数 | 默认值 | 作用 |
| --- | --- | --- |
| `--width`、`--height` | 400、400 | 玩法范围各 100 至 512 米，可设成矩形。道路和建筑保持米制比例 |
| `--seed` | 582951 | 0 至 2147483647，改变坡面、路径、选址和植被 |
| `--terrain` | mountain | 当前支持山地 |
| `--road-slope`、`--trail-slope` | 6、10 | 主路和步道最大坡度，单位为度 |
| `--platform-slope`、`--mountain-slope` | 2、18 | 建筑和撤离平台、全图最大坡度，重叠区取较小值 |
| `--alley-count` | 5 | 尝试生成 0 到 6 条窄巷 |
| `--alley-min-length`、`--alley-max-length` | 15、30 | 主路中线到尽头中心的距离，单位米 |
| `--alley-width`、`--alley-radius` | 4.2、6 | 巷道宽度和尽头空地半径，按 1.4 米碰撞格对齐 |
| `--alley-exit-chance` | 0.65 | 每局出现一处窄巷出口的概率，0 关闭，1 优先保证 |
| `--alley-candidates`、`--road-candidates`、`--village-candidates`、`--bank-candidates` | 4、5、4、3 | 各类候选的目标数量 |
| `--exit-spacing`、`--exit-spawn-gap` | 24、40 | 出口间、出口与出生点间最小直线距离，单位米 |
| `--mountain-height` | 12 | 高度上限，0 至 100 米，小图限制为短边的 23% 以内 |
| `--forest-density` | 0.65 | 0 至 1，控制树木与灌丛生成概率。山岩另算 |
| `--building-density` | 0.08 | 0 至 1，控制每处村落的目标房屋数，受空地、路口与避让间距限制。避难所另算 |
| `--village-count` | 3 | 1 至 8 处聚落选址。面积不足时减少数量或换种子 |
| `--river-count` | 1 | 0 至 3 条河谷，生成下切地形与石质河床，道路交叉处可通行。暂未创建动态水面 |
| `--extraction-count` | 4 | 1 至 4 个开放出口，从 4 号往前保留，与战区原有规则取交集。四处地标仍供任务使用 |

在 Python 内也可调用 `generate_map.generate(width=200, height=144, seed=9)`，返回场景字典。入口位于 `tools`。脚本在编辑器外生成，游戏加载已导入的地图。

## 按数组生成奖励区域

[公共方法](../tools/reward_regions.py)接收数组，每项为 `[x, z, tier]` 或 `{"x":20, "z":20, "tier":3}`。坐标以地图中心为原点，单位米，向右为正 X，向下为正 Z，等级为 1、2、3、4。坐标落在对应的 1.4 米玩法格中心。

```python
from generate_map import generate

regions = [[20, 20, 4], [-60, 20, 1], [36, -60, 3], [-80, -80, 2]]
pack = generate(width=400, height=400, seed=582951, river_count=2, reward_regions=regions)
```

也可传入 `reward_regions=本地图的选址函数`。函数在路网、建筑、地标和碰撞生成后调用，接收地图对象，返回同样的数组。各图可以独立决定位置和等级。直接传数组或函数时，每项都生成并激活，允许重复等级，忽略自动选址的数量限制。`[]` 表示不生成。非法等级、越界、重叠或无法开路时报告出错项，不更换坐标。

命令行可使用[示例数组](reward-regions.example.json)，对应[示例俯视图](previews/reward-array.png)。

```sh
python tools/generate_map.py custom.json --river-count 2 --reward-regions docs/reward-regions.example.json
```

## 山地地图默认选址

仅省略 `reward_regions` 时，使用[山地选址函数](../tools/mountain_rewards.py)。

`--cache-count` 控制每局最多激活的补给点数量，默认 3，取值 0 至 6。设为 0 可关闭。生成器沿地图四周取宽度为短边 25% 的边缘带，在带内按地图种子随机选取最多两倍的候选空地，中心离主干道中线至少 13 米，离出生点超过 35 米，彼此至少间隔 35 米。每处都有可步行的支路。生成空间有限时会减少数量。

闸门全关时，按四方向步行到最近主路格的距离从近到远排序。同距离时，从出生点更远的排在后面。山地默认按相对排名分成 T1、T2、T3 三档。T4 为红色，由坐标数组或地图选址函数显式指定。开局用物资种子在各档内随机抽取，优先覆盖不同等级。锁定种子可以复现。开发预览标出候选位置和等级。下方示例有六处候选，每局每档激活一处。

新版撤离玩法先保留所有激活的分级补给点，再为事件、密室、商人和普通箱分配其余位置。分级箱不占普通箱配额，战术地图默认隐藏。靠近按 **F** 搜索，队伍共享掉落，背包放不下的物品留给队友。撤离后按新版规则记录积分和图鉴，装备实例仅在本局使用。

| 地图等级 | 共享箱预设 | 保底品质 |
| --- | --- | --- |
| T1 | 战术军械箱 | 蓝 |
| T2 | 高危加密箱 | 紫 |
| T3 | 传说保险库 | 金 |
| T4 | 秘藏红装箱 | 红 |

[等级映射](../configs/rogue_raid.lua)由 `cache_presets` 指定，[箱子预设](../configs/chest_presets.lua)决定开箱时间和额外掉落。旧场景包未标等级时沿用 T2。提供自定义肉鸽规则的地图需要为每个使用的等级配置预设。

```sh
python tools/generate_map.py forest.json --width 400 --height 400 --seed 582951 --river-count 2 --cache-count 3
python tools/preview_map.py forest.json forest.png
```

[查看随机选址预览](previews/mountain-caches.png)

激活的军械柜按红区表随机掉落，搜索时长和任务进度仍按所在区域计算。开局约两秒时尝试在每个激活点布置三只守卫，遵守战区怪物限制、玩家安全距离和环境怪上限。无尽模式跳过守卫。

## 生成与验收

先计算地形和河谷，再用坡度加权的 A* 连接山路，平滑回头弯，在相邻路段之间接入林径。道路与空地削坡后再绘制地表。村落优先选在路边缓坡，房屋避开公路、林径与避难所出入口。树林按局部地貌聚集。

运行时沿用 1.4 米碰撞格，矩形短边以不可通行格补齐。导入前验收地标、门、闸门、连通性和撤离距离。输出中的 `exit_grid_m` 为关闸后到各候选出口的八向最短步行距离，至少为地图长边的 30%，禁止斜穿墙角，未计战斗和坡面额外耗时。物资与刷新候选位置随地图扩大，实际单局数量由玩法配置控制。

```sh
python tools/test_generate_map.py --stress
python tools/test_y3_import.py 参数山地
```

第一行需要项目玩法测试所用的 lupa，覆盖种子复现、100 组布局、三种尺寸的 Lua 可达性和双人模拟撤离。另对 250 米和 400 米成品包检查 1、2、4 人开局补给点，单人用例从开箱、撤离、存档一直跑到新虚拟机读档、训练和再次出发。该用例直接移动到目标并提高生命值和背包容量，仅验证流程。第二行使用模拟编辑器测试尺寸拒绝、导入与坏包拦截。

## 导入 Y3

按长边选择正方形工程。每相邻格点相距 2 米，玩法区域居中。长边 100 至 128 米需要 65×65 格点，129 至 256 米需要 129×129，257 至 512 米需要 257×257。以生成命令输出为准。工具不会调整现有工程尺寸。

备份目标工程并打开对应 EntryMap。在 Windows 源码目录将下列变量改为实际工程路径。先预检尺寸，再更新脚本和场景。最后一条会替换 `dz_city_` 摆件，重绘整个高度和地表，保存并写入 `configs/baked_city.lua`。同一 EntryMap 内各战区共用这套地形。

```powershell
$project = "C:/path/to/Y3Project"
python tools/y3_import.py scene $project mountain.json --dry-run
python tools/y3_import.py scripts $project
python tools/y3_import.py scene $project mountain.json
```

预检时若提示编辑器离线，仍需连接后检查尺寸。大图首次实机运行请核对导入耗时、山坡碰撞、树冠遮挡、帧率和多人同步。
