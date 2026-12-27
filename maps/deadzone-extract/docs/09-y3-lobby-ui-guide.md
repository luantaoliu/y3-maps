# Y3 营地大厅 / 局外成长 UI 控件命名清单

对应脚本：`scripts/ui/lobby_ui.lua`（根路径配置在 `configs/editor_ids.lua` 的 `EditorIDs.ui.lobby_root = 'deadzone_lobby'`）。

## 直接测试港城大厅

在 ProjectName001 打开 EntryMap，点击运行测试。没有自建 `deadzone_lobby` 时，Lua 会在主画布生成全屏大厅。若已有同名根节点，脚本优先绑定编辑器界面，即使它只有一个空面板。

- 在大厅停留 65 秒，确认没有刷怪。切换战区和模式，检查选中高亮、解锁条件与准备状态。
- 打开角色背包，选择已拥有的干员，核对右侧头像和技能。动态商城先显示商品说明，只有已配置平台商品编号的商品才能点“前往购买”。
- 全员准备后进入战斗。图一成功撤离两次并重新开局，检查图二是否解锁。跨局测试前核对 Y3 存档槽 1 为表，2 至 4 为整数。

### 替换贴图

`assets/ui` 的 PNG 通过 Y3 导入为图标。`configs/camp_art.lua` 记录本工程的 15 个资源编号。迁移到新工程或更换素材后，按文件名去掉 `dz_` 前缀找到对应字段，填入新图标编号，再同步到地图脚本目录。只替换仓库里的 PNG 不会改变编辑器内的图标。

## 自建编辑器界面

以下控件清单适用于手动搭建的大厅。
- 脚本对所有节点都做安全查找——**你在 Y3 UI 编辑器里只建了一部分按钮也能直接运行，没建的会自动跳过，不会报错。**
- 所有按钮的文案都写在它的子文本节点 `.txt` 里（例如按钮叫 `btn_ready`，它下面的文本控件叫 `txt`），脚本会自动刷新金币、等级、解锁状态和价格。
- 整备期自动显示 `deadzone_lobby`，全员点击 `btn_ready`（或输入 `-ready`）立即出发并自动隐藏面板；无倒计时，改图或改模式后需要重新准备。

---

## 一、最小可用版（10 分钟就能点通）

如果第一次上 Windows 只想先跑通选图、准备出发和核心商城，只需要建下面这几个控件：

| 控件路径 | 类型 | 作用 |
|---|---|---|
| `deadzone_lobby` | 面板 | 营地大厅根节点（出发自动隐藏） |
| `deadzone_lobby.txt_header` | 文本 | 资金和地图等级 |
| `deadzone_lobby.btn_ready` (+ `.txt`) | 按钮 | 准备出发 / 取消准备（全员就绪立即开打） |
| `deadzone_lobby.page_deploy` | 面板 | 出征选图页 |
| `deadzone_lobby.page_deploy.btn_map_1` ~ `btn_map_3` (+ `.txt`) | 按钮 | 队长选图（图1~图3） |
| `deadzone_lobby.page_deploy.btn_mode_standard` / `btn_mode_blitz` / `btn_mode_endless_hold` (+ `.txt`) | 按钮 | 队长选模式 |
| `deadzone_lobby.page_deploy.txt_deploy_info` | 文本 | 当前战区/模式/角色/背包/安全箱总览 |

---

## 二、完整 6 页签控件清单

### 顶栏页签切换按钮（放在 `deadzone_lobby` 下）
- `btn_tab_deploy` → 显示 `page_deploy`
- `btn_tab_chars` → 显示 `page_chars`
- `btn_tab_talents` → 显示 `page_talents`
- `btn_tab_stash` → 显示 `page_stash`
- `btn_tab_base` → 显示 `page_base`
- `btn_tab_mall` → 显示 `page_mall`

### 1. 角色与背包页（`deadzone_lobby.page_chars`）
- 角色按钮（点击自动解锁或切换出战）：
  `btn_char_assault`、`btn_char_engineer`、`btn_char_marksman`、`btn_char_medic`、`btn_char_scout`、`btn_char_demoman`、`btn_char_vanguard`、`btn_char_turret_master`
- 背包按钮（点击购买并穿戴）：
  `btn_bag_canvas_sling`、`btn_bag_assault_pack`、`btn_bag_engineer_ruck`、`btn_bag_specops_modular`、`btn_bag_juggernaut_haul`

### 2. 天赋、避难所与枪械蓝图页（`deadzone_lobby.page_talents`）
- 5 条永久天赋：
  `btn_talent_vitality`、`btn_talent_mobility`、`btn_talent_gunsmith`、`btn_talent_fort_mastery`、`btn_talent_scavenger`
- 3 条避难所升级：
  `btn_upgrade_safe_box`、`btn_upgrade_tactical_rig`、`btn_upgrade_armory_bench`
- 8 把枪械蓝图（首次点解锁并配发，已解锁点直接购买起装）：
  `btn_gun_m4a1`、`btn_gun_benelli_m4`、`btn_gun_hk416`、`btn_gun_aa12`、`btn_gun_m249`、`btn_gun_awm`、`btn_gun_scar_h`、`btn_gun_m240b`

### 3. 仓库与低保页（`deadzone_lobby.page_stash`）
- `txt_stash_summary`（文本）：仓库件数 / 背包格数 / 页码
- `btn_bring_all_forts`（按钮）：一键把仓库防爆墙和炮台全装进背包
- `btn_welfare`（按钮）：破产低保包（资产 < $600 可领）
- `btn_stash_prev` / `btn_stash_next`（按钮）：仓库翻页
- 每页 6 格快捷按钮：
  `btn_stash_bring_1` ~ `btn_stash_bring_6`（带出，含 `.txt`）
  `btn_stash_sell_1` ~ `btn_stash_sell_6`（变现，含 `.txt`）

### 4. 远征基地页（`deadzone_lobby.page_base`）
- `txt_base_materials`（文本）：废铁 / 电子元件 / 抗生素库存
- 7 座设施建造按钮：
  `btn_build_armory`、`btn_build_clinic`、`btn_build_workshop`、`btn_build_storage`、`btn_build_intel`、`btn_build_radio`、`btn_build_lab`
- 车间制造按钮：
  `btn_craft_wall`（防爆墙）、`btn_craft_turret`（机枪炮台）

### 5. Y3 官方商城与战令页（`deadzone_lobby.page_mall`）
- `txt_bp_summary`（文本）：地图经验与赛季战令状态
- 商品直购按钮（点击直接调 `PlatformStore.request_buy` 拉起 Y3 官方支付收银台）：
  - **推荐首屏主推 6 个**：`btn_sku_starter_pack`、`btn_sku_monthly_pass`、`btn_sku_season_battlepass`、`btn_sku_safe_box_plus2`、`btn_sku_stash_plus60`、`btn_sku_insurance_ticket`
  - **其他常规商品**：`btn_sku_auto_utility`、`btn_sku_squad_logistics`、`btn_sku_char_scout`、`btn_sku_char_demoman`、`btn_sku_char_vanguard`、`btn_sku_char_turret_master`、`btn_sku_skin_gold_tracer`、`btn_sku_skin_blackhawk_flare`
  - **8 个手感模块**：`btn_sku_subsonic_core`、`btn_sku_mobility_frame`、`btn_sku_speed_hands`、`btn_sku_quick_interact`、`btn_sku_lowlight_sense`、`btn_sku_ammo_rig`、`btn_sku_insulated_liner`、`btn_sku_fast_deploy`

> 上架前在 `configs/platform_store.lua` 和 `configs/comfort_modules.lua` 填入后台分配的真实 `store_key` 即可正式收款；本地调试期可保持 `store_key = 0`，用聊天指令 `-mock_pay <sku_id>` 测试所有权益到账与面板刷新。
