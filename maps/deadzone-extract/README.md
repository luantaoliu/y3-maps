# 死城撤离（Deadzone Extract）v2.1

> **玩法**：1~4 人合作，写实末日丧尸，搜打撤加自选撤离点守尸潮登机<br>
> **单局上限**：图一 28 分钟，图二、图三 40 分钟，快撤 15 分钟<br>
> **核心**：城市取自真实老城区的街道走向，再由种子裁切生成；水、油、火、电、酸、冰、可燃气和冲击力按同一套世界法则互相反应<br>
> **目标引擎**：网易 Y3 编辑器，基于 [libs/y3-lualib](../../libs/y3-lualib)

标准和快撤模式默认采用[肉鸽玩法](docs/rogue-trial.md)。撤离后保留积分、图鉴和成就，下一局在成长页训练角色或选用起始武器。

## 按尺寸生成山地

[250 米新版场景](assets/scenes/mountain_t1_250.json)有 5 条单入口窄巷。图一每局从[16 个候选点](docs/previews/mountain_t1_250.png)抽 4 个出口，按 M 查看。任一队员完成呼救后，全队共用该出口。

运行 `python tools/generate_map.py mountain.json --width 400 --height 400 --seed 582951 --river-count 2 --cache-count 3` 生成独立场景包。查看[参数、测试与导入](docs/mountain-generator.md)和[400 米样图](docs/previews/mountain-caches.png)。

## 雾松岭 · 当前 Y3 试玩场景

本地 `DeadzoneExtract/EntryMap` 使用[雾松岭](configs/ridge.lua)。约 348 米盘山路串起山脚营地、西侧回头弯和山顶停机坪。8 条林径提供近路，4 处闸门全部关闭时仍可撤离。查看[编辑器实景](docs/previews/ridge-y3.png)和[接入方法](docs/04-windows-30min-quickstart.md#雾松岭)。

路线设计参考了[《战区》Verdansk 战术图](https://www.callofduty.com/guides/tac-atlas-verdansk)的林间穿行路线与[《漫漫长夜》Sundered Pass](https://www.thelongdark.com/news/tales-from-the-far-territory-part-five-now-live/)的山顶地标。道路、营地与山体由[本项目的生成器](tools/build_ridge.py)生成。

## 滨海都会 · 海关大道

另保留[海关大道固定街区](configs/bayfront.lua)，共 16 个街区、4 个撤离点、4 间安全屋。查看[编辑器实景](docs/previews/bayfront-y3.png)和[接入方法](docs/04-windows-30min-quickstart.md#海关大道)。网页试玩继续使用随机路网。

## 从这里开始

| 想做什么 | 看哪里 |
|---|---|
| 马上试玩 | 用桌面浏览器打开 [网页试玩](docs/ui-prototype.html)，按 P 查看全部按键 |
| 接进 Y3 编辑器 | [Windows 接入步骤](docs/04-windows-30min-quickstart.md) |
| 换模型、特效、音效，写入物编 | [素材切换与物编生成](docs/11-assets-and-objects.md)，每个键的要求见 [素材清单](docs/02-assets-audio-checklist.md) |
| 听音效 | [试听页](docs/previews/audio.html) |
| 了解这一版改了什么、哪些还没验证 | [v2.1 设计与验证记录](docs/10-design-log-v2.1.md)，上一版见 [v2.0](docs/08-design-log-v2.0.md) |
| 看界面长什么样、怎么改 | [界面说明](docs/09-y3-lobby-ui-guide.md)，成图在 [docs/previews](docs/previews/) |
| 玩法目标与设计原则 | [v2.0 规划](docs/07-v2-gameplay-and-systemic-plan.md) |

## 三座城市

难度由城市本身决定，不再手选 N1~N5。

| | 图 1 滨海都会 | 图 2 暗夜港湾 | 图 3 凛冬零号 |
|---|---|---|---|
| 定级 | 标准挑战 | 高压老兵 | 终局噩梦 |
| 解锁 | 初始 | 图 1 撤离 2 次 | 图 2 撤离 3 次，或资产 $80,000 |
| 街道骨架 | 里弄、老港、骑楼街 | 老港、山城梯坎、骑楼街、租界区 | 圈楼、东北大街、胡同 |
| 环境焦点 | 燃油链爆、消防栓导电与灭火、警报车 | 推怪撞墙、积水和钢墙带电 | 液氮碎甲、可燃气云爆、水冲强酸 |
| 尸群反应 | 只听声音 | 听得更远，会被血腥味和强光引来 | 再加嘶吼连锁惊群 |
| 撤离点 | 1、2、3、4 号 | 2、3、4 号 | 4 号，队员到齐后登机 |

## 一局怎么走

出发避难所 → 穿巷搜刮 → 中途安全屋关门喘口气 → 选择绕路，或撬开警报闸门抄近道并扛住一波尸潮 → 撤离点守到登机。

导演按“平静、施压、尸潮、喘息”循环控制节奏：全队受伤或有人倒地时提前进入喘息，不落井下石；数值都在 `configs/survival_flow.lua`。

## 操作（Y3 合作版）

全员准备后出发，编号最小的真人玩家为队长。

| 操作 | 按键或命令 |
|---|---|
| 战斗 | 右键移动，Z 停火，Shift 潜行，空格集火或瞄准街边物件，Q 切枪，R 换弹，C 角色技能 |
| 合作 | F 搜箱、救人、开阀、修墙、关安全屋的门、撬警报闸门，G 部署，V 投掷，B 换投掷物，K 插板，U 专属道具，H 治疗，T 分弹或滤芯 |
| 空袭 | J 机炮扫射，L 白磷覆盖（次数来自通讯支点、激光信标和空投，全队共用） |
| 界面 | M 战术地图，Tab 背包 |
| 撤离 | X 呼救读条 2.5 秒，布防 30 秒，守点 180 秒，载具到达后进圈登机，1/2/3 选强化 |
| 队长开局设置 | `-map 1~3`，`-mode standard\|blitz\|endless_hold`，`-seed 六位数字`，`-lock_loot` 连物资一起锁定 |
| 物资 | `-bag`，`-equip 格号`，`-attach 格号`，`-give 格号`，`-deploy 工事ID`，`-drop 格号` |
| 营地 | `-growth`，`-train`，`-starter 编号`，`-role 角色`，`-explore clue或search`；无尽模式 `-endless_site 1~4`，`-ebuy` |

## 目录

```text
maps/deadzone-extract/
├── configs/                  只写数据：东西是什么、有什么属性
│   ├── editor_ids.lua        自己指定的编辑器编号，0 表示交给其他来源
│   ├── asset_sources.lua     每类素材有哪几套来源、默认顺序
│   ├── vfx_lights.lua        特效附带的灯光
│   ├── world_laws.lua        世界法则：刺激、介质、材质、状态、爆发
│   ├── world_cues.lua        反应提示 → 特效与音效键
│   ├── city_skeletons.lua    八套真实街道骨架（由工具生成）
│   ├── city_blocks.lua       街区尺寸、片区、地标、预制块字符画
│   ├── survival_flow.lua     安全屋、警报捷径、尸潮导演
│   ├── missions.lua          每日任务与成就
│   ├── expedition.lua        事件点、基地设施、制造配方
│   ├── street_props.lua      街边物件的材质、耐久与载荷
│   ├── maps_roster.lua       三座城市的定级、敏感度、内容增删
│   ├── comfort_modules.lua   八件手感模块与软上限
│   ├── soundscape.lua        动态威胁配乐
│   ├── air_support.lua       空袭与通讯支点
│   └── game_balance.lua 等   基础数值、枪械、感染者、工事、掉落、商城
├── scripts/
│   ├── main.lua              入口与跨模块接线
│   ├── input/                键位、聊天指令
│   ├── core/                 单局系统
│   │   ├── world_sim.lua     把玩家、感染者、工事接进反应世界
│   │   ├── combat.lua        伤害、护甲、击退、压制的唯一出口
│   │   ├── tuning.lua        所有加成汇总并过软上限
│   │   ├── threat_director.lua  刷怪上限、血腥味、灯光引怪
│   │   ├── assets.lua        素材编号的唯一出口与降级链
│   │   └── wardrobe.lua      换装与素材切换指令
│   ├── meta/                 存档、基地、商店、战令
│   └── ui/                   营地、战斗界面、背包、战术地图
├── assets/                   图标、战区图、音效、物编包、素材挑选规则、场景包
├── tools/                    离线检查与生成脚本，见下
└── docs/

shared/scripts/world/         跨图复用：随机源、空间网格、反应世界、城市生成器
```

加新内容通常只改 `configs/`。例如给街边物件声明材质和载荷，它就会自动参与导电、燃烧、撞击，不需要写配对代码。

## 离线检查

需要 Python 3.10+ 和 `lupa`；网页测试与音效生成另需 Node.js 18+。在本目录执行：

```powershell
uv run --with lupa python tools/audit_project.py
```

```powershell
uv run --with lupa python tools/test_gameplay.py
```

```powershell
uv run --with lupa python tools/sim_playtest.py --runs 500 --check
```

```powershell
uv run --with lupa python tools/test_prototype.py
```

| 脚本 | 作用 |
|---|---|
| `audit_project.py` | 接口合法性、裸 `pairs`、素材键完整性、没人读取的配置字段 |
| `test_gameplay.py` | 离线 Y3 环境里跑真实脚本：法则与玩法用例、安装检查、整局浸泡。`--quick` 跳过浸泡，`--part 1/3` 只跑其中一份，方便并行 |
| `sim_playtest.py` | 三档画像、1~4 人的胜率走廊 |
| `test_prototype.py` | 网页与 Lua 规则逐行对拍，三张图各试跑 |
| `test_y3_import.py` | 用假编辑器验证一键导入、物编写入、素材切换 |
| `render_ui.py` | 不开编辑器，把全部界面画成图片并检查文字溢出 |

## 生成与导入

| 脚本 | 作用 |
|---|---|
| `y3_import.py` | 把脚本、物编、图标、官方素材、场景装进 Y3 工程，并切换素材，用法见 [接入步骤](docs/04-windows-30min-quickstart.md) |
| `build_objects.py` | 改完感染者、工事配置后重新生成物编包 |
| `build_audio.mjs` | 合成 102 个音效和试听页，`--check` 只检查 |
| `build_scene_pack.py` | 按种子生成可导入的城市场景包 |
| `build_city_skeletons.py` | 由街道坐标生成城市骨架 |
| `build_city_thumbs.py`、`build_icons.py` | 生成城市缩略图和图标 |
| `build_prototype_data.py` | 改完 `configs/` 后同步网页数据 |
| `build_placeholder_audio.mjs` | 旧的占位音效，已被 `build_audio.mjs` 取代 |

## 街道数据的署名

`tools/city_sources/` 与 `configs/city_skeletons.lua` 来自 OpenStreetMap，© [OpenStreetMap contributors](https://www.openstreetmap.org/copyright)，按 ODbL 1.0 使用。**发布地图时，请在地图介绍里保留这行署名。** 游戏里不出现真实地名。
