# Windows 上手 Y3 编辑器 · 30 分钟极速跑通第一局清单

> 当你把 `y3-maps` 迁到 Windows 并装好 Y3 编辑器后，**不需要先做完 20 把枪的模型和 40 条音效**——照下面 5 步，30 分钟内就能进游戏跑通整套搜打撤 + 炮台防线 + 尸潮撤离！

---

## 第 1 步：建图与挂载脚本（5 分钟）
1. 打开 Y3 编辑器，新建空白地图工程（例如 `DeadzoneMap`），用 VS Code 的 `sumneko.y3-helper` 初始化 `script/y3/`。
2. 把本仓库里的 `maps/deadzone-extract/` 复制或软链接为：
   `<你的Y3地图工程>/maps/EntryMap/script/deadzone/`
3. 打开 `<你的Y3地图工程>/maps/EntryMap/script/可重载的代码.lua`（或 `main.lua`），加上一行：
   ```lua
   include 'deadzone.scripts.main'
   ```

---

## 第 2 步：首日只需建 6 个“最小测试物编”（10 分钟）
打开 Y3 物编 → 单位，直接从官方免费现代资源包里挑模型，建出下面 6 个单位并记下它们的数字 ID：

| 最小单位 | 推荐模型（Y3 官方免费库） | 填到 `configs/editor_ids.lua` 哪些键（首日可复用） |
| :--- | :--- | :--- |
| ① 幸存者英雄 | 现代持枪士兵 | `survivor_hero` |
| ② 普通丧尸 | 丧尸/行尸 | `zombie_walker`、`zombie_runner`、`zombie_screamer` |
| ③ 重甲/巨型丧尸 | 体型放大 1.5 倍的壮汉丧尸 | `zombie_riot`、`zombie_boomer`、`zombie_hunter`、`zombie_tyrant` |
| ④ 防爆防护墙 | 沙袋/路障/铁栅栏（设碰撞阻挡） | `fort_wire`、`fort_wall_riot`、`fort_claymore`、`fort_ammo_box`、`fort_floodlight` |
| ⑤ 自动炮台 | 现代哨戒机枪塔/防御塔 | `fort_turret_mg`、`fort_turret_sg`、`fort_turret_gatling` |
| ⑥ 物资箱/信标 | 军用木箱/补给箱 | `loot_crate`、`airdrop_crate`、`extract_beacon`、`rescue_heli`、`ally_relic_bag` |

> **关键省时技巧**：`configs/editor_ids.lua` 里所有音效（`sfx`）、特效（`vfx`）、投射物（`projectiles`）在首日**全保持 `0` 即可**，代码会自动安全跳过，绝不报错！等玩法跑通后再按 [02-assets-audio-checklist.md](./02-assets-audio-checklist.md) 逐批补齐枪声和特效。

---

## 第 3 步：检查阵营与地图大小（5 分钟）
1. 地图尺寸拉到 `14000 × 14000` 以上（保证 `editor_ids.points` 的 `±4200` 坐标都在地形可行走区内）。
2. 玩家设置：
   - 玩家 `1 ~ 4`：用户玩家，同一阵营（友军）。
   - 玩家 `31`（中立敌对/AI 槽位）：设为与玩家 `1 ~ 4` **敌对**，供刷丧尸用。

---

## 第 4 步　验证 v1.3

先在无正式存档的测试工程运行。配置中的数字为待核对的物编映射。按实际启用的系统补齐单位，包括补给丧尸、密室门、电台、配电箱、列车和各类工事。英雄关闭原生自动普攻，防止 Z 停火仍有攻击。高架按东西向铺设。新地点见 `configs/expedition.lua`。

1. 开局 20 秒内选模式、难度和战区。正式设置默认关闭调试指令。整备后右键移动，按 Z 停火，Shift 潜行，空格集火。
2. 空地按 F 不出货。两人同时搜同一箱，先搜者离开范围，另一人应能重新开箱。查看 `-bag` 与 `-base`。
3. 在图一等到 03:00，按 M 找到首个事件。警报事件期间全队离开会暂停，回来继续，完成后按 F 领取。黑市直接交易。
4. 前往隧道按 X，布防后按 E 启动闸门。最后八秒先测试全员 Y，再测试有人拒绝或未投，确认不会强制加守。下局检查材料和现金。
5. 需要快速调试时，在本地测试副本将 `configs/game_balance.lua` 的 `debug_commands` 改为 `true`，重启后可用 `-gun m249`、`-fort turret_mg`、`-airdrop`、`-extract 1`。远程呼救后仍需返回阵地。不要在正式存档或发布版本启用。
