# 槐巷场景存档

本次提交保存的是 ProjectName001 的 EntryMap 场景数据及配套脚本，不含完整编辑器工程。EntryMap 下的 terrain.json 和 texture.json 是 Y3 二进制文件，请按原样保留。

- 已保存槐巷建筑、摆件和 configs/coastal_ruins.lua 碰撞表。入口设置见 entry-example.lua。
- 地表仍是上版东湾街区。ground-pending.json 是尚未应用的地表绘制指令，不能直接替换 terrain.json。
- 使用 Python 和 lupa 运行 tools/generate_hutong.py 可以在指定输出目录离线重建候选文件。此操作不会修改编辑器。
- 本场景参考北京南锣鼓巷周边街道。路网经过缩放、裁剪和玩法调整，建筑是虚构的。

道路数据 © [OpenStreetMap contributors](https://www.openstreetmap.org/copyright)，通过 Overpass API 获取。osm.json 和由其派生的路网数据库按 [ODbL 1.0](https://opendatacommons.org/licenses/odbl/1-0/) 提供。发布地图时请保留署名。
