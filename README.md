# Y3 多地图独立开发工作区（便携版）

本目录采用 **“独立本体 + 共享资产 + 多地图项目”** 结构设计：
- **Mac 零污染**：不在 macOS 上全局安装任何游戏引擎或开发插件。
- **即插即用**：可直接将整个 `y3-maps` 文件夹迁移到 `exFAT` 格式的移动硬盘，插到 Windows 上即可用 Y3 编辑器开发、测试与打包上架 KK 平台。

---

## 目录结构

```text
y3-maps/
├── engine/                       # 【本体区】引擎本体、官方框架、AI Skills、便携工具
│   ├── README.md                 # Windows 便携安装指引
│   ├── y3-lualib/                # [已下载] 网易 Y3 官方 Lua 框架 + API 声明 + 演示 Demo
│   ├── y3-maker-config/          # [已下载] 网易 Y3 官方 AI Skills + 规则 + 30+ 系统模板 + 知识库
│   ├── y3-editor/                # [插 Windows 后安装] Y3 编辑器 / KK 平台本体
│   ├── vscode-portable/          # [可选] Windows 绿色版 VS Code（含插件）
│   └── installers/               # 存放 Windows 安装器备份
├── shared/                       # 【共享区】多张地图复用的公共资产、工具与参考文档
│   ├── assets/                   # 通用 2D 图标、UI 贴图
│   ├── scripts/                  # 多图复用的 Lua 工具函数
│   │   └── world/                # 世界底层：确定性随机、空间网格、理化反应、城市生成器
│   └── docs/
│       ├── balance-formulas.md   # 通用数值公式速查（标准单位、ROI、波次曲线、护甲）
│       └── example-mvp-design.md # 最小可玩原型（MVP）策划参考样例
├── maps/                         # 【多地图区】每张地图一个独立子目录
│   └── _template/                # 空白地图模板（开新坑时直接复制改名即可）
│       ├── docs/
│       ├── configs/
│       ├── assets/
│       └── scripts/
└── docs/
    └── 02-y3-dev-guide.md        # Y3 开发与 Mac/Win 协作指南
```

---

## 快速开新地图流程

1. 复制 `maps/_template/` 并重命名为你的新地图代号（如 `maps/my-first-map/`）。
2. 参考 `engine/y3-maker-config/skills/`、`templates/` 和 `shared/docs/balance-formulas.md` 设计玩法与数值。
3. 迁移到 `exFAT` 移动硬盘，按 [engine/README.md](./engine/README.md) 在 Windows 上把 Y3 编辑器装进 `engine/y3-editor/` 即可开始调试。
