# 素材切换与物编生成

> 日期：2026-12-27。音效、特效、角色模型各有几套来源，一条命令切换；物编由代码写入，不用手动建。
> **还没有在真实 Y3 编辑器里运行过**，第六节列出进编辑器后先确认的事。

## 一、最短的用法

```powershell
python tools/y3_import.py all "D:/DeadzoneMap"
```

依次装脚本、写物编、导图标、下载官方素材。前两步不需要编辑器，后两步要用编辑器打开这张地图。没开编辑器时会先做完前两步，再打印出补跑的命令。

## 二、切换素材

看每一类现在用哪套、备好了多少：

```powershell
python tools/y3_import.py use "D:/DeadzoneMap"
```

整类换，或者只换一个键：

```powershell
python tools/y3_import.py use "D:/DeadzoneMap" models=cyber sfx=generated sfx.fire_akm=140196
```

| 类别 | 可选来源 | 不指定时的顺序 |
|---|---|---|
| `models` 角色与感染者外观 | `tactical` 官方写实军事、`cyber` 官方机械禁卫、`mine`、`off` | mine → tactical |
| `vfx` 粒子特效 | `official` 官方资源库、`mine`、`off` | mine → official |
| `lights` 代码灯光 | `on`、`off` | on |
| `sfx` 音效 | `official` 官方资源库、`generated` 代码合成、`mine`、`off` | mine → official → generated |
| `units` 单位物编 | `generated` 代码写入、`mine` | mine → generated |
| `projectiles` 弹道物编 | `generated`、`mine`、`off` | mine → generated |

- `mine` 是 `editor_ids.lua` 里自己填的编号，填了就优先。`=default` 恢复默认顺序。
- 选中的那套缺某个键时，按默认顺序向其他来源借。只有真正下载或导入过的编号才会登记，不会出现看不见的角色。
- **在游戏里对比**：打开 `debug_commands` 后输入 `-assets models=cyber`，场上的人和感染者当场换装，只管本局。
- 选择存在工程的 `deadzone/configs/asset_choice.lua`，也可以手改。重装脚本不会丢。

## 三、物编

Y3 的物编就是地图目录 `editor_table/` 下的 JSON 文件，可以完全由代码写。

```powershell
python tools/y3_import.py objects "D:/DeadzoneMap"
```

- 写入 33 个单位（玩家、10 种感染者、12 种工事、10 种交互物）和 11 种弹道，连同攻击范围、碰撞、移速、关闭英雄原生普攻都配好。
- 编辑器关着时直接写文件，下次打开就能看到。开着时先保存，再写入、热更、保存。
- **在编辑器里调过的数值会保留**，仓库的更新照常合并。想全部恢复成仓库数值加 `--force`。
- 编号被占用就自动换号，不覆盖别的物编。改动前的文件备份在 `deadzone-backup-*`。
- 工程里原来填过的单位编号仍然优先。想换成这次生成的：`use "D:/DeadzoneMap" units=generated`。

改了感染者、工事的配置后，先重新生成物编包，再跑上面的命令：

```powershell
uv run --with lupa python tools/build_objects.py
```

**没有做成物编的**：可破坏物。墙体和街边物件直接用官方场景模型摆出来，碰撞和血量由脚本负责，同样不用手动建。

## 四、官方素材

```powershell
python tools/y3_import.py resources "D:/DeadzoneMap"
```

要开着编辑器。从官方资源库挑选、下载，登记到工程里。

- 角色和感染者模型是按本机的官方模型目录逐个选定的，两套角色外观加一套感染者。
- 特效一部分用已知编号，其余和音效一起按关键词匹配，规则在 [official.json](../assets/packs/official.json)。
- 匹配结果写在工程的 `deadzone/configs/asset_match.md`，列出选用的和其他候选。**关键词匹配会有不合适的**，听一遍、看一遍，不满意的用 `use` 单独换。
- 重跑只补缺的。加 `--rematch` 重新挑选。

## 五、代码生成的音效和灯光

- **音效**：102 个键全部由 `tools/build_audio.mjs` 合成，在 `assets/audio/`，单声道 WAV，共 16 MB。打开 [试听页](previews/audio.html) 逐个听。
- **导入音效要手动一次**：编辑器没有提供导入音频的接口。打开资源管理器的声音页，把 `assets/audio` 里的 WAV 全选拖进去，保存后再运行一次 `use`，会按文件名自动认领编号。用官方音效则不需要这一步。
- **灯光**：枪口、爆炸、火焰、电弧等 34 种特效各配一盏会闪、会衰减的点光源，参数在 `configs/vfx_lights.lua`。粒子还没绑定时也能看到爆炸的闪光。同屏最多 28 盏。
- **粒子特效和角色模型不生成**：编辑器没有公开的粒子导入格式；角色要带骨骼和动画，官方库里现成的更好。

## 六、进编辑器后先确认

1. **先备份工程**，再第一次运行 `all`。
2. 物编列表里应能看到“幸存者”“普通行尸”等 44 个，名字不是一串数字。
3. 开一局看感染者能否贴身咬到人、隔墙咬不到。不合适就直接在编辑器里改攻击范围，重跑不会被冲掉。
4. 工事和交互物的大小按模型估的，偏大偏小改 `tools/build_objects.py` 里的缩放，或直接在编辑器里改。
5. 灯光过亮过暗时改 `configs/vfx_lights.lua` 的 `power`。引擎没有写明灯光单位，脚本按新建灯的默认值推算。
6. 导入音效后 `use` 若显示 `generated 0/102`，说明编辑器登记音频的位置和预想的不同，把工程里新出现的登记文件发来即可适配。
