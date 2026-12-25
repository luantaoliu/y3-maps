# 死城撤离（Deadzone Extract）— v1.4 试玩工程

> **玩法定位**：1~4 人合作 · 写实末日丧尸 · 搜打撤 + 自选撤离点阵地守尸潮登机  
> **单局时长**：图一标准局 28 分钟上限，港口与研究所 40 分钟，快撤 15 分钟  
> **操作模式**：经典鼠标右键移动 + 自动瞄准开火 + 手动切枪 / 换弹 / 投掷 / 摆放炮台与防护墙  
> **目标引擎**：网易 Y3 编辑器（基于 [engine/y3-lualib](../../engine/y3-lualib) 官方 Lua 框架）

---

## 从这里开始

- [网页单人试玩](docs/ui-prototype.html) 可直接用桌面浏览器打开。WASD 移动，鼠标瞄准左键开火，按住 Shift 潜行，空格翻滚。F 搜箱，Tab 背包，G 放墙，E 架炮，X 呼救。圈内 B 引爆油罐，Y 加守、N 撤离。橙点是黄金，红圈是撤离点。网页采用压缩时间，战区按钮会重开本局，浏览器本地基地与 Y3 存档分开。
- [v1.4 全维度深化与验证记录](docs/06-design-log-v1.4.md) · [v1.3 设计与验证记录](docs/05-design-log-v1.3.md)
- [Windows 接入步骤](docs/04-windows-30min-quickstart.md)

### Y3 合作版

整备 20 秒，编号最小的真人玩家为队长。可选 `-mode standard|blitz|endless_hold`、`-map 1|2|3` 和 `-diff 1~5`。全员须解锁目标战区。无尽固定图一。已有存档会补齐基地字段。

| 操作 | 按键或命令 |
|---|---|
| 战斗 | 右键移动、Z 停火、Shift 切换潜行、空格全队集火、Q 切枪、R 换弹、C 角色主动技能 |
| 合作 | F 搜箱/救人/修墙、G 部署、V 投掷、B 切投掷物、K 插板修甲、U 用专属道具、H 治疗、T 分弹/滤芯 |
| 撤离 | M 查路线、X 呼救、E 启动机关、Y 同意加守、N 撤离、1/2/3 选强化 |
| 物资 | `-bag` 查看、`-equip 格号` 换枪、`-attach 格号` 装配件、`-give 格号` 递队友、`-deploy 工事ID`、`-safe 格号`、`-drop 格号` |
| 营地与无尽 | `-base` / `-build` / `-craft` / `-stash` / `-bring` / `-shop` / `-mall` / `-bp` 战令 / `-endless_site 1~4` / `-ebuy` 无尽补给 |
| 主要新增模块 | `configs/expedition.lua`、`scripts/core/expedition.lua`、`scripts/core/defense.lua`、`scripts/meta/base.lua` |

## 原型目录索引

```text
maps/deadzone-extract/
├── README.md                          # 本文件：架构说明与 Windows 编辑器接入清单
├── docs/
│   └── 01-game-design-v1.md           # 第一版完整策划案（循环、分区、20 把分级现实枪械、工事、特感、撤离）
├── configs/
│   ├── editor_ids.lua                 # 【唯一编辑器 ID 映射表】上 Windows 后只需替换此表中的真实物编/音效/特效 ID
│   ├── rarity.lua                     # 品质颜色体系（白/绿/蓝/紫/金 + 战利品大红）
│   ├── weapons.lua                    # 5 档品质 × 26 把独立真实枪械参数、弹道、3D 音效与特效规格
│   ├── zombies.lua                    # 7 种写实丧尸/特感/Boss 参数 + 1~4 人动态难度缩放
│   ├── fortifications.lua             # 8 种局内可搜刮与部署的防线工事（墙、铁丝网、3 档炮台、地雷、弹药箱、探照灯）
│   ├── loot_and_contracts.lua         # 搜索容器、战利品/大红物资、弹药补给、悬赏任务配置
│   └── map_zones.lua                  # 绿/黄/红分层区域、4 个特色撤离点、昼夜与暴走时间轴
└── scripts/
    ├── main.lua                       # 统一入口（挂载至 Y3 地图的 script/ 后由 main/可重载的代码.lua 加载）
    ├── core/
    │   ├── state.lua                  # 全局对局状态中心（玩家、背包、安全箱、工事、尸潮、时间阶段）
    │   ├── time_director.lua          # 20~40 分钟昼夜推进、入夜暴走与超时结算
    │   ├── noise_system.lua           # 声音分贝传播 → 听觉警报吸引半径内丧尸集结
    │   ├── weapon_system.lua          # 枪械切换、自动锁敌开火、弹匣换弹、散射/穿透、独立 3D 枪声与枪口/曳光/命中特效
    │   ├── inventory_system.lua       # 背包、安全箱、队友互助丢物资、阵亡队友遗物标记与带出返还
    │   ├── loot_system.lua            # 搜索点交互读条（搜箱无法开枪需队友架枪）、按区域权重出货
    │   ├── fortification_system.lua   # 防护墙/铁丝网/自动炮台/地雷/弹药箱部署、炮台索敌射击、修墙补弹
    │   ├── zombie_ai.lua              # 分帧刷怪防卡顿、听觉响应、特感技能（自爆/尖叫/扑杀/撞墙）
    │   ├── contract_system.lua        # 局内悬赏合同（接取、进度推进、全队赏金发放）
    │   ├── extraction_system.lua      # 自选撤离点打信号弹 → 布防倒计时 → 多波尸潮进攻 → 直升机落地登机
    │   └── squad_rescue.lua           # 倒地流血、队友急救读条、团灭/全员撤离结算
    ├── meta/
    │   └── archive_system.lua         # 局外云存档（资产现金、安全箱格数、仓库枪械、营地天赋）
    └── ui/
        └── hud_bridge.lua             # HUD 与提示桥接（无美术 UI 时自带消息/聊天指令兜底，方便首日联调）
```

---

## Windows 端接入 Y3 编辑器 4 步清单

在 Windows 上安装 Y3 编辑器并新建地图工程后：

1. **挂载脚本目录**：
   - 将 `engine/y3-lualib/` 放入 `<地图工程>/maps/EntryMap/script/y3/`（或按官方 `sumneko.y3-helper` 初始化）。
   - 将本目录的 `configs/` 与 `scripts/` 软链接或复制到 `<地图工程>/maps/EntryMap/script/deadzone/`。
   - 在 Y3 入口脚本（如 `可重载的代码.lua` 或 `main.lua`）加入：
     ```lua
     include 'deadzone.scripts.main'
     ```
2. **在编辑器内准备最小物编清单**（全部 ID 统一填进 `configs/editor_ids.lua`）：
   - 单位物编：幸存者英雄（1 个）、丧尸/特感（7 个，初期可先复用 2~3 个模型再细化）、工事建筑（8 个）、搜索箱/撤离信标（2 个）。
   - 投射物与特效：不同口径曳光弹、枪口火光、弹壳/火花/血雾、爆炸/信号弹烟雾。
   - 3D 音效：手枪、消音枪、冲锋枪、霰弹枪、步枪（5.56 / 7.62）、轻机枪、狙击枪、反器材重狙、换弹拉栓、丧尸尖叫、直升机螺旋桨。
3. **摆放地图场景点位**：
   - 在 `configs/editor_ids.lua` 中填入出生点、绿/黄/红区刷新点、4 个撤离点坐标（后续也可改为编辑器点位 ResID）。
4. **验证流程**。保持 `configs/game_balance.lua` 中 `debug_commands = false`。仅限隔离的开发地图和测试档可临时打开，详见 [Windows 接入步骤](docs/04-windows-30min-quickstart.md)。
