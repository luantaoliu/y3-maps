# 《死城撤离》v1.4 Y3 美术模型、特效、音效与 BGM 完整清单

> 本清单与 [configs/editor_ids.lua](../configs/editor_ids.lua) 100% 一一对应。  
> 切到 Windows 打开 Y3 编辑器后，只需按本表去 **Y3 官方资源商城**（优先免费模型/特效）与 **Freesound.org / Mixkit.co / Sonniss GDC 免费音效包** 下载素材，导入后把生成的数字 ID 填进 `editor_ids.lua` 即可生效。

---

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

## 二、机械、战斗反馈、撤离机关与动态 BGM 完整清单（v1.4 全量）

1. **换弹与弹匣（6 条）**：`reload_pistol`、`reload_rifle`、`reload_shotgun`、`reload_lmg`、`reload_done`（拉栓上膛完成）、`low_ammo_click`（最后 3 发预警）、`dry_fire_click`（空仓咔哒）。
2. **命中与护甲（5 条）**：`hit_crit`（清脆暴击确认音）、`hit_armor_ricochet`（打防爆甲金属叮当跳弹）、`kill_special`（特感/Boss 击杀确认音）、`armor_break`（陶瓷插板碎裂）、`armor_repair`（插板装入咔哒）。
3. **投掷与工事（10 条）**：`grenade_frag`、`grenade_flash`、`grenade_smoke`、`grenade_molotov`、`turret_mg_fire`、`turret_sg_fire`、`turret_gatling`、`turret_flamer_fire`、`turret_emp_pulse`（EMP 电磁脉冲嗡鸣）、`fort_place`、`fort_repair`、`claymore_boom`。
4. **战区专属、撤离机关与危机事件（18 条）**：
   - 战区专属：`decoy_fire_loop`、`train_horn`、`power_switch_on`、`gas_cough`、`vault_alarm`、`sos_beep`
   - 撤离机关：`gate_slam`（1 号隧道闸门重砸）、`med_station`（2 号急救站启动）、`tank_explosion`（3 号油罐大爆炸）、`mounted_mg`（4 号重机枪扫射）
   - 危机与节奏：`zombie_scream`、`zombie_boomer_boom`、`loot_open`、`loot_red_drop`、`flare_launch`、`heli_approach`、`night_siren`、`heartbeat_low_hp`、`ally_downed`、`revive_done`、`vote_tick`
   - 技能与成长：`skill_cast`（角色 `[C]` 技能）、`perk_offer`、`perk_pick`、`ui_purchase`
5. **动态场景 BGM 状态机（5 条，立体声循环 OGG）**：
   - `bgm_day`：低沉稀疏废土吉他/风声（白天探索）
   - `bgm_dusk`：压迫感低频脉冲（黄昏 / 图 2 落地）
   - `bgm_night`：急促弦乐与低鼓（入夜暴走）
   - `bgm_extraction`：高燃战术工业电音/军鼓（撤离守尸潮 / 无尽模式）
   - `bgm_boss`：重铜管震撼 Boss 战主题曲（暴君登场）

---

## 三、粒子特效与单位模型清单（v1.4 增量）

- **新增粒子（5 条）**：`vfx_heal_aura`（军医/医院医疗绿光圈）、`vfx_emp_pulse`（EMP 蓝紫电磁扩散圈）、`vfx_focus_mark`（小队集火/弱点标定红标）、`vfx_flare_blue`（平台幽蓝信号烟柱）、`vfx_taunt_shield`（重盾手防爆护盾光波）。
- **新增工事单位（1 个）**：`fort_turret_emp`（现代三脚架雷达/电磁干扰塔模型）。
- **性能铁律**：次要高频粒子（血雾/火花/抛壳）统一经 `FxManager.spawn_vfx(..., { minor = true })` 限流 `<= 28/秒`，确保 300 尸潮 + 4 人齐射稳定 60 FPS。
