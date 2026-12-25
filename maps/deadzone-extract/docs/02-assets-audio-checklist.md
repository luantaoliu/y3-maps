# 《死城撤离》v2.0 美术、特效、音效清单

> 键名与 [configs/editor_ids.lua](../configs/editor_ids.lua) 一一对应。在编辑器里导入素材后，把数字 ID 填到同名键即可生效。
> 留 `0` 的键会静默跳过，玩法不受影响，可以分批补。
>
> **想先听到声音**：在 `maps/deadzone-extract/` 目录执行下面的命令，会生成全部 102 个音效键的单声道占位 WAV，文件名就是键名。
>
> ```powershell
> node tools/build_placeholder_audio.mjs "D:/deadzone-placeholder-sfx"
> ```
>
> 占位音效是合成的，只用来核对触发时机和远近，正式版请换成实录素材。

## 一、26 把真实枪械：独立 3D 音效与弹道特效对照表（含图 2 / 图 3 专属 6 重器）

> **混音与手感铁律**：
> 1. 枪声裁剪开头静音（`< 5ms` 起音），导出为 **WAV / OGG（单声道 Mono）**——Y3 的 3D 空间音效需要单声道音源才能正确按左右声道与距离衰减。
> 2. 高射速武器（Vector / P90 / M249 / M134 / 喷火器 / 加特林）已由 `fx_manager.lua` 按玩家/炮台分源节流，无需做多音轨叠音。

| 品质 | 枪械 | 战区 | `editor_ids.sfx` 键 | 听感特征 | 枪口特效 (`vfx`) | 曳光投射物 (`projectiles`) |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **白** | Glock 19 | 全图 | `fire_glock19` | 清脆短促、偏高音 9mm 爆裂 | `muzzle_pistol` | `bullet_9mm` |
| **白** | HK MP5K | 全图 | `fire_mp5k` | 高频紧凑、略带金属撞针声 | `muzzle_smg` | `bullet_9mm` |
| **白** | Remington 870 | 全图 | `fire_r870` | 宽阔低沉轰响 + 泵动咔嚓尾音 | `muzzle_shotgun` | `bullet_buckshot` |
| **绿** | USP-S 消音 | 全图 | `fire_usps_silenced` | 闷短“噗噗”气流 + 轻金属滑套声 | `muzzle_suppressed` | `bullet_suppressed` |
| **绿** | HK UMP-45 | 全图 | `fire_ump45` | 厚重沉闷的 .45 节奏 | `muzzle_smg` | `bullet_45acp` |
| **绿** | Mossberg 590A1 | 全图 | `fire_m590` | 军用重管低频轰鸣 | `muzzle_shotgun` | `bullet_buckshot` |
| **绿** | AKM | 全图 | `fire_akm` | 粗犷浑厚 7.62 爆响 + 铁片撞击感 | `muzzle_rifle` | `bullet_762` |
| **蓝** | MP5SD 整体消音 | 全图 | `fire_mp5sd_silenced` | 极柔和气动“突突突”，几乎无爆破音 | `muzzle_suppressed` | `bullet_suppressed` |
| **蓝** | M4A1 SOPMOD | 全图 | `fire_m4a1` | 干脆尖锐 5.56 高速裂空声 | `muzzle_rifle` | `bullet_556` |
| **蓝** | Benelli M4 | 全图 | `fire_benelli_m4` | 紧凑短尾半自动连喷重响 | `muzzle_shotgun` | `bullet_buckshot` |
| **蓝** | Mk 14 EBR | 全图 | `fire_mk14_ebr` | 清脆穿透感极强的 7.62 远传回声 | `muzzle_rifle` | `bullet_762` |
| **蓝** | PP-19 野牛 | **图 02** | `fire_bizon` | 清脆高速 9×18 螺旋筒连发 | `muzzle_smg` | `bullet_9mm` |
| **紫** | KRISS Vector | 全图 | `fire_vector` | 极高频、极短尾“拉链撕裂”声 | `muzzle_smg` | `bullet_45acp` |
| **紫** | HK416A5 | 全图 | `fire_hk416` | 比 M4A1 更紧凑清脆、机械质感更强 | `muzzle_rifle` | `bullet_556` |
| **紫** | AA-12 全自动 | 全图 | `fire_aa12` | 连续沉闷低频重锤感 | `muzzle_shotgun` | `bullet_buckshot` |
| **紫** | M249 SAW | 全图 | `fire_m249` | 密集带金属弹链抖动高速扫射 | `muzzle_lmg` | `bullet_556` |
| **紫** | AWM 重狙 | 全图 | `fire_awm` | 震撼裂空音爆 + 长尾户外回响 | `muzzle_sniper` | `bullet_sniper` |
| **紫** | SPAS-12 | **图 02** | `fire_spas12` | 厚重半自动破门金属重喷 | `muzzle_shotgun` | `bullet_buckshot` |
| **紫** | FN P90 | **图 03** | `fire_p90` | 极高速尖锐 5.7mm 穿甲连发 | `muzzle_smg` | `bullet_556` |
| **金** | FN SCAR-H | 全图 | `fire_scar_h` | 极具威慑力的 7.62 重步枪炸响 | `muzzle_rifle` | `bullet_762` |
| **金** | AS VAL | 图 2/3 | `fire_asval_silenced` | 沉稳亚音速微声 + 穿甲破风声 | `muzzle_suppressed` | `bullet_suppressed` |
| **金** | FN M240B | 图 2/3 | `fire_m240b` | 狂暴低沉重机枪嘶吼 | `muzzle_lmg` | `bullet_762` |
| **金** | Barrett M82A1 | **图 03** | `fire_barrett_m82` | 炮鸣级 .50 BMG 冲击波 + 1.5s 回响 | `muzzle_sniper` | `bullet_50bmg` |
| **金** | M32A1 六连榴弹 | **图 02** | `fire_m32_gl` | “咚！”沉闷榴弹发射声 + 破片爆轰 | `muzzle_sniper` | `bullet_40mm_gl` |
| **金** | M134 六管火神 | **图 03** | `fire_m134_minigun` | 电锯般极高频蜂鸣火神扫射 | `muzzle_lmg` | `bullet_762` |
| **金** | M2 军用喷火器 | **图 03** | `fire_flamethrower` | 高压凝固汽油喷射轰鸣 | `vfx_flamer_cone` | `bullet_flame_jet` |

> 另设 `bullet_gold_tracer`（鎏金曳光弹道）供平台外观【鎏金指挥官】自动替换。

---

## 二、战斗与操作音效

1. **换弹**：`reload_pistol`、`reload_rifle`、`reload_shotgun`、`reload_lmg`、`reload_done`、`low_ammo_click`（剩 3 发）、`dry_fire_click`（空仓）。
2. **命中与护甲**：`hit_crit`、`hit_armor_ricochet`、`kill_special`、`armor_break`、`armor_repair`。
3. **投掷与工事**：`grenade_frag`、`grenade_flash`、`grenade_smoke`、`grenade_molotov`、`c4_plant`、`c4_boom`、`turret_mg_fire`、`turret_sg_fire`、`turret_gatling`、`turret_flamer_fire`、`turret_emp_pulse`、`fort_place`、`fort_repair`、`claymore_boom`。
4. **感染者**：`zombie_growl`（受惊低吼，连锁惊群的提示）、`zombie_scream`、`zombie_boomer_boom`、`spitter_spit`。
5. **搜刮、撤离与事件**：`loot_open`、`loot_red_drop`、`vault_alarm`、`sos_beep`、`decoy_fire_loop`、`power_switch_on`、`gas_cough`、`flare_launch`、`gate_slam`、`med_station`、`tank_explosion`、`mounted_mg`、`heli_approach`、`train_horn`、`vote_tick`、`night_siren`。
6. **状态与成长**：`heartbeat_low_hp`、`ally_downed`、`revive_done`、`skill_cast`、`perk_offer`、`perk_pick`、`ui_purchase`。

## 三、v2.0 新增：理化反应与空袭

一种反应对应一组声音和特效，对应关系在 [configs/world_cues.lua](../configs/world_cues.lua)，换表现只改那张表。

| 现象 | 音效键 | 特效键 | 素材要点 |
|---|---|---|---|
| 消防栓喷水、积水 | `hydrant_burst`、`water_loop` | `vfx_hydrant_jet`、`vfx_water_pool` | 水柱约 14 秒；积水贴地，半透明反光 |
| 燃油铺开、轰燃 | `oil_spill`、`oil_ignite`、`fuel_blast` | `vfx_oil_pool`、`vfx_fuel_blast` | 轰燃先吸气后闷响 |
| 可燃气、云爆 | `gas_leak`、`gas_blast` | `vfx_gas_cloud`、`vfx_gas_blast` | 气云要能遮挡视线；云爆是全场最响的一声 |
| 电弧、导电 | `electric_arc`、`electric_hum` | `vfx_arc`、`vfx_electrified` | 嗡鸣音量压低，会反复触发 |
| 液氮、结冰、碎甲 | `cryo_burst`、`ice_form`、`armor_shatter` | `vfx_cryo_burst`、`vfx_ice_sheet`、`vfx_frozen`、`vfx_armor_shatter` | 碎甲要清脆，和普通跳弹区分开 |
| 强酸 | `acid_splash`、`acid_sizzle` | `vfx_acid_splash`、`vfx_acid_pool` | 黄绿色，与燃油一眼可分 |
| 灭火、冲酸 | `steam_hiss` | `vfx_steam` | |
| 撞墙 | `wall_slam` | `vfx_wall_slam` | 低频闷响加尘土 |
| 着火附着、破墙、隐患标记 | — | `vfx_burning`、`vfx_breach`、`vfx_hazard_mark` | |
| 警报车 | `car_alarm_loop` | `vfx_alarm_flash` | 脚本负责启停，素材本身做成可循环 |
| A-10、白磷 | `a10_dive`、`a10_gun`、`phosphorus_drop` | `vfx_a10_impact`、`vfx_phosphorus` | 俯冲声比落弹早 2.4 秒 |

**沿用旧版的特效键**：命中 `hit_flesh`、`hit_heavy_blood`、`hit_armor_spark`、`shell_eject`；爆炸与投掷 `explosion_boomer`、`explosion_claymore`、`explosion_frag`、`vfx_flashbang`、`vfx_smoke_cloud`、`vfx_fire_pool`、`vfx_decoy_spark`；技能与状态 `scream_wave`、`downed_marker`、`vfx_heal_aura`、`vfx_emp_pulse`、`vfx_focus_mark`、`vfx_taunt_shield`、`vfx_toxic_fog`；撤离与掉落 `flare_red_smoke`、`vfx_flare_blue`、`heli_landing_dust`、`loot_red_beam`。

**动态威胁配乐**（立体声循环 OGG）：`threat_coastal`、`threat_harbor`、`threat_winter`，每座城市一条。平时完全没有音乐，被追时 4 秒淡入，脱离后 6 秒淡出。素材应是克制的低频脉冲，不要旋律和人声。旧版五条 `bgm_*` 已取消，不用再做。

## 四、模型与场景物件

| 分类 | 键 | 说明 |
|---|---|---|
| **城市墙体，优先做** | `props.wall_solid`、`wall_weak`、`door_sealed` | 可破坏物，单格宽 140，长墙沿 X 轴拉伸。未绑定的墙段会开放通行。脆弱墙要有裂纹，封堵门要有木板或铁链，让人看出能炸 |
| 街边物件 | `props.prop_hydrant`、`prop_fuel_drum`、`prop_car`、`prop_transformer`、`prop_gas_valve`、`prop_cryo_tank`、`prop_container` | 没绑时逻辑仍在但看不见，因此图 1 至少要先绑油桶、消防栓、轿车 |
| 新增感染者 | `units.zombie_tanker`（背罐工程尸）、`zombie_spitter`（防化酸液尸） | 没绑时借用自爆胖子和尖叫者 |
| 通讯支点 | `units.comms_hub` | 没绑时借用求救终端 |
| 角色与皮肤外观 | `models.char_*`、`models.skin_*`、`models.zombie_*` | 只换模型，不影响物编数值 |
| 单张地图换素材 | `map_overrides[地图编号]` | 例如图 3 的行尸换成雪地款 |

第三方模型没有 `weapon`、`origin` 挂点时，把 `sockets` 里对应的 `socket` 设为 `nil`，会改用朝向偏移。

## 五、物编里要手动设置的数值

普通攻击由 Y3 单位自己完成，脚本不会改攻击范围，需要在物编里照这张表填，否则感染者可能够不到墙后的人或隔着墙打人。下表与坐标同一口径（一格墙宽 140）。物编界面显示的单位可能不同，填完请拿一格墙宽对照实测。

| 感染者 | 攻击范围 |
|---|---|
| 普通行尸 | 110 |
| 疾跑丧尸 | 110 |
| 防爆警尸 | 120 |
| 自爆胖子 | 130 |
| 扑杀猎手 | 130 |
| 尖叫者 | 120 |
| 背罐工程尸 | 125 |
| 防化酸液尸 | 120 |
| 暴君（重甲变异体） | 185 |

其余生命、攻击、移速由脚本在刷怪时写入。

## 六、性能

血雾、火花、抛壳等次要粒子统一限流，每秒最多 28 个。同一种枪声按声源限制重播间隔，不同玩家互不吞音。全场感染者上限 300。数值都在 [configs/game_balance.lua](../configs/game_balance.lua)。
