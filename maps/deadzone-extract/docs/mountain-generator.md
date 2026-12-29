# 按尺寸生成山地

在 `maps/deadzone-extract` 目录使用 Python 3.10 或更新版本。生成器只依赖标准库。同一版程序和参数可复现相同地图。输出文件已存在时会停止。

```sh
python tools/generate_map.py mountain.json --width 400 --height 400 --seed 582951 --river-count 2 --cache-count 0
python tools/preview_map.py mountain.json mountain.png
```

第二行绘制俯视示意图，需 Pillow 10.1 或以上。S 为出生点，十字为避难所，数字为开放的撤离点，红色短线为闸门。预览按地表编号着色，河床用蓝灰色标示，实际 Y3 材质和光照会有差异。

![山地示意图](previews/mountain-400.png)

## 参数

| 命令行参数 | 默认值 | 作用 |
| --- | --- | --- |
| `--width`、`--height` | 400、400 | 玩法范围各 100 至 512 米，可设成矩形。道路和建筑保持米制比例 |
| `--seed` | 582951 | 0 至 2147483647，改变坡面、路径、选址和植被 |
| `--terrain` | mountain | 当前支持山地 |
| `--mountain-height` | 60 | 高度上限，0 至 100 米，小图限制为短边的 23% 以内 |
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

regions = [[20, 20, 4], [-60, 0, 1], [36, -60, 3], [-80, -80, 2]]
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

每个激活的箱子除了原有掉落，额外抽取一件战利品。以下是初版参数，在 [CACHE_REWARDS](../configs/loot_and_contracts.lua) 调整。物品估值受对局倍率影响，仍需正常携带撤离。

| 等级 | 额外奖励 | 基础估值 |
| --- | --- | --- |
| T1 | 初筛试剂、军表各 50% | 3,200 / 3,800 |
| T2 | 卫星终端 60%、火控计算卡 40% | 8,800 / 10,500 |
| T3 | 火控计算卡 75%、金条手提箱 25% | 10,500 / 22,000 |
| T4 红色 | 零号实验室黑匣子 50%、完美抗体母液罐 50% | 48,000 / 65,000 |

背包空间不足时先发放大红，再发放额外奖励。旧场景包没有等级时按 T2 处理，重新生成并导入后才会启用新的边缘选址和分级。

```sh
python tools/generate_map.py forest.json --width 400 --height 400 --seed 582951 --river-count 2 --cache-count 3
python tools/preview_map.py forest.json forest.png
```

[查看随机选址预览](previews/mountain-caches.png)

激活的军械柜按红区表随机掉落，搜索时长和任务进度仍按所在区域计算。开局约两秒时尝试在每个激活点布置三只守卫，遵守战区怪物限制、玩家安全距离和环境怪上限。无尽模式跳过守卫。

## 生成与验收

先计算地形和河谷，再用坡度加权的 A* 连接山路，平滑回头弯，在相邻路段之间接入林径。道路与空地削坡后再绘制地表。村落优先选在路边缓坡，房屋避开公路、林径与避难所出入口。树林按局部地貌聚集。

运行时沿用 1.4 米碰撞格，矩形短边以不可通行格补齐。导入前验收地标、门、闸门、连通性和撤离距离。输出中的 `exit_grid_m` 为关闸后到四个候选出口的八向最短步行距离，禁止斜穿墙角，未计战斗和坡面额外耗时。物资与刷新候选位置随地图扩大，实际单局数量由玩法配置控制。

```sh
python tools/test_generate_map.py --stress
python tools/test_y3_import.py 参数山地
```

第一行需要项目玩法测试所用的 lupa，覆盖种子复现、100 组布局、三种尺寸的 Lua 可达性和双人模拟撤离。第二行使用模拟编辑器测试尺寸拒绝、导入与坏包拦截。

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
