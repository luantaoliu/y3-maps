# Y3 多地图开发工作区

仓库保存地图源码、配置、项目资源、文档和官方代码依赖。Windows 虚拟机、编辑器、安装包和便携工具单独存放。

首次克隆后，在仓库根目录运行 `git submodule update --init --recursive`，详情见 [依赖说明](libs/README.md)。

## 目录结构

```text
y3-maps/
├── libs/
│   ├── y3-lualib/                # 官方 Lua 框架、API 声明与演示
│   └── y3-maker-config/          # 官方开发规范、技能与模板
├── shared/                       # 【共享区】多张地图复用的公共资产、工具与参考文档
│   ├── assets/                   # 通用 2D 图标、UI 贴图
│   ├── scripts/                  # 多图复用的 Lua 工具函数
│   │   └── world/                # 世界底层：确定性随机、空间网格、理化反应、城市生成器（街道、地块、流程）
│   └── docs/
│       ├── balance-formulas.md   # 通用数值公式速查（标准单位、ROI、波次曲线、护甲）
│       └── example-mvp-design.md # 最小可玩原型（MVP）策划参考样例
├── maps/                         # 【多地图区】每张地图一个独立子目录
│   ├── deadzone-extract/         # 死城撤离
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
2. 参考 `libs/y3-maker-config/skills/`、`templates/` 和 `shared/docs/balance-formulas.md` 设计玩法与数值。
3. 按 [开发指南](docs/02-y3-dev-guide.md) 在 Windows 中创建工程并调试。安装器和便携工具请保存在仓库外，例如 `~/Software/Y3/`。
