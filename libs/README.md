# Y3 官方代码依赖

- [y3-lualib](y3-lualib) 提供 Lua 框架、API 声明和示例。地图审计工具会读取此目录。
- [y3-maker-config](y3-maker-config) 提供开发规范、技能和项目模板。

主仓库通过 Git 子模块记录版本。初次克隆或切换依赖版本后，在仓库根目录执行以下命令。

```sh
git submodule update --init --recursive
git submodule status
```

Windows 编辑器可使用安装器默认路径 `C:\Program Files\y3`。便携版 VS Code、安装器和虚拟机单独存放在仓库外。
