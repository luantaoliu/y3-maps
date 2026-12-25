# Engine 本体与独立便携开发环境说明

本目录用于存放**与具体地图无关的引擎本体、官方 Lua 库和便携开发工具**，整个 `y3-maps` 迁入移动硬盘后即可在 Windows 上即插即用，**完全不污染你的 Mac 系统**。

---

## 目录说明

```text
engine/
├── y3-lualib/          # [已下载] 网易 Y3 官方 Lua 开发框架、API 类型定义与演示代码
├── y3-editor/          # [Windows 上安装] Y3 编辑器本体（及 KK 平台）安装位置
├── vscode-portable/    # [可选] Windows 免安装绿色版 VS Code + 插件（彻底不污染 Windows）
└── installers/         # 存放 Windows 安装包（如 KK 官方对战平台 / Y3 安装器）
```

---

## 迁移到移动硬盘（exFAT）后的 Windows 初始化步骤

1. **下载并安装 Y3 编辑器本体**：
   - 在 Windows 上访问 [KK 官方对战平台官网](https://www.kkdzpt.com) 或 [Y3 编辑器官网](https://163.com/y3/) 下载 Windows 安装器，放进 `engine/installers/` 备份。
   - 运行安装器时，将安装路径直接选到移动硬盘的 `engine/y3-editor/` 目录下（大约需要 15~25 GB 空间）。
   - 通过 KK 平台安装完成后，编辑器主体位于该目录下的 `Games/y3/game/Editor.exe`。

2. **（可选）搭建全绿色便携版 VS Code**：
   - 从 VS Code 官网下载 **Windows x64 `.zip` 便携版**，解压到 `engine/vscode-portable/`。
   - 在 `engine/vscode-portable/` 内新建一个空文件夹命名为 `data`（VS Code 检测到 `data` 目录会自动进入 Portable 模式，所有配置和插件全存在移动硬盘里，不写 C 盘）。
   - 启动该便携版 VS Code，安装两个插件：
     - `sumneko.lua`（Lua 语言支持）
     - `sumneko.y3-helper`（Y3 开发助手：一键启动游戏、热重载、物编查看）

3. **新建地图项目并关联 `y3-lualib`**：
   - 在 Y3 编辑器中新建地图时，把工程保存到 `../maps/<你的地图名>/project/`。
   - `engine/y3-lualib/` 已预先下载好，后续每张新地图都可以直接复用里面的 Lua 框架、API 文档（`doc/`）和官方演示（`演示/`）。
