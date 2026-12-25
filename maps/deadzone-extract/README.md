# 死城撤离（Deadzone Extract）v2.0

> **玩法**：1~4 人合作，写实末日丧尸，搜打撤加自选撤离点守尸潮登机<br>
> **单局上限**：图一 28 分钟，图二、图三 40 分钟，快撤 15 分钟<br>
> **核心**：城市由种子生成；水、油、火、电、酸、冰、可燃气和冲击力按同一套世界法则互相反应<br>
> **目标引擎**：网易 Y3 编辑器，基于 [engine/y3-lualib](../../engine/y3-lualib)

## 从这里开始

| 想做什么 | 看哪里 |
|---|---|
| 马上试玩 | 用桌面浏览器打开 [网页试玩](docs/ui-prototype.html)，按 P 查看全部按键 |
| 接进 Y3 编辑器 | [Windows 接入步骤](docs/04-windows-30min-quickstart.md) |
| 准备模型、特效、音效 | [素材清单](docs/02-assets-audio-checklist.md) |
| 了解这一版改了什么、哪些还没验证 | [v2.0 设计与验证记录](docs/08-design-log-v2.0.md) |
| 玩法目标与设计原则 | [v2.0 规划](docs/07-v2-gameplay-and-systemic-plan.md) |

## 三座城市

难度由城市本身决定，不再手选 N1~N5。

| | 图 1 滨海都会 | 图 2 暗夜港湾 | 图 3 凛冬零号 |
|---|---|---|---|
| 定级 | 标准挑战 | 高压老兵 | 终局噩梦 |
| 解锁 | 初始 | 图 1 撤离 2 次 | 图 2 撤离 3 次，或资产 $80,000 |
| 环境焦点 | 燃油链爆、消防栓导电与灭火、警报车 | 推怪撞墙、积水和钢墙带电 | 液氮碎甲、可燃气云爆、水冲强酸 |
| 尸群反应 | 只听声音 | 听得更远，会被血腥味和强光引来 | 再加嘶吼连锁惊群 |
| 撤离点 | 1、2、3、4 号 | 2、3、4 号 | 4 号，须先击杀守门暴君 |

## 操作（Y3 合作版）

整备 20 秒，编号最小的真人玩家为队长。

| 操作 | 按键或命令 |
|---|---|
| 战斗 | 右键移动，Z 停火，Shift 潜行，空格集火或瞄准街边物件，Q 切枪，R 换弹，C 角色技能 |
| 合作 | F 搜箱、救人、开阀、修墙，G 部署，V 投掷，B 换投掷物，K 插板，U 专属道具，H 治疗，T 分弹或滤芯 |
| 空袭 | J 机炮扫射，L 白磷覆盖（次数来自通讯支点、激光信标和空投，全队共用） |
| 撤离 | M 查路线，X 呼救，E 启动机关，Y 加守，N 撤离，1/2/3 选强化 |
| 队长开局设置 | `-map 1~3`，`-mode standard\|blitz\|endless_hold`，`-seed 六位数字`，`-lock_loot` 连物资一起锁定 |
| 物资 | `-bag`，`-equip 格号`，`-attach 格号`，`-give 格号`，`-deploy 工事ID`，`-safe 格号`，`-drop 格号` |
| 营地 | `-base`，`-build`，`-craft`，`-stash`，`-bring`，`-shop`，`-mall`，`-bp`；无尽模式 `-endless_site 1~4`，`-ebuy` |

## 目录

```text
maps/deadzone-extract/
├── configs/                  只写数据：东西是什么、有什么属性
│   ├── editor_ids.lua        唯一的编辑器编号表，0 表示未绑定，表现静默跳过
│   ├── world_laws.lua        世界法则：刺激、介质、材质、状态、爆发
│   ├── world_cues.lua        反应提示 → 特效与音效键
│   ├── city_blocks.lua       街区尺寸、片区、地标、预制块字符画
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
│   │   └── assets.lua        素材编号的唯一出口与降级链
│   ├── meta/                 存档、基地、商店、战令
│   └── ui/hud_bridge.lua     界面与提示
├── tools/                    离线检查与生成脚本，见下
└── docs/

shared/scripts/world/         跨图复用：随机源、空间网格、反应世界、城市生成器
```

加新内容通常只改 `configs/`。例如给街边物件声明材质和载荷，它就会自动参与导电、燃烧、撞击，不需要写配对代码。

## 离线检查

需要 Python 3.10+ 和 `lupa`；网页测试与占位音效另需 Node.js 18+。在本目录执行：

```powershell
uv run --with lupa python tools/audit_project.py
```

```powershell
uv run --with lupa python tools/test_gameplay.py
```

```powershell
uv run --with lupa python tools/sim_playtest.py --runs 300 --check
```

```powershell
uv run --with lupa python tools/test_prototype.py
```

| 脚本 | 作用 |
|---|---|
| `audit_project.py` | 接口合法性、裸 `pairs`、素材键完整性、没人读取的配置字段 |
| `test_gameplay.py` | 离线 Y3 环境里跑真实脚本：法则与玩法用例、安装检查、整局浸泡。`--quick` 跳过浸泡 |
| `sim_playtest.py` | 三档画像、1~4 人的胜率走廊 |
| `test_prototype.py` | 网页与 Lua 规则逐行对拍，三张图各试跑 |
| `build_prototype_data.py` | 改完 `configs/` 后同步网页数据 |
| `build_script_package.py` | 把脚本装进 Y3 工程 |
| `build_placeholder_audio.mjs` | 生成 102 个单声道占位 WAV |
