# PathOfBuilding-i18n

[English](README.md) | **简体中文**

**PathOfBuilding-i18n** 是面向 **《流放之路 1》(PoE 1)** 与 **《流放之路 2》(PoE 2)** 的跨平台（**macOS** / **Windows** / **Linux**）、多语言本地化版本。

本项目最初衍生自 `PathOfBuilding-Mac`，由于在跨平台架构、独立维护的 `SimpleGraphic` 引擎分支以及本地化热更新流水线上已与上游产生显著差异，现已作为**独立仓库**长期维护与演进。

## 核心特性

- **全平台与双架构支持**：原生支持 macOS（Apple Silicon `arm64` 与 Intel `x86_64`）、Windows 及 Linux。
- **双代游戏支持**：同时支持 **PoE 1** 与 **PoE 2**，可通过构建参数或启动环境变量切换。
- **多语言与热重载词典**：内置 **English**、**简体中文**、**繁體中文**、**한국어** 支持；按 `F2`（或 `Ctrl+L` / `Cmd+L`）即可在线切换并自动后台缓存语言包，支持 `i18n/custom/` 用户自定义 JSON 扩展词典（升级官方语言包不覆盖）。
- **独立维护的 `SimpleGraphic` 引擎分支**：在 C++ 引擎层原生实现 UTF-8 `OnChar` 字符输入与系统级 CJK 字体回退（macOS CoreText / Windows GDI / Linux Fontconfig），彻底解决非 ASCII 字符显示异常问题。
- **无缝一体化更新体验**：将语言包版本检测、静默预下载、更新日志合并（防破框自动折行）以及免重启词典热加载完整融入 PoB 左下角原生更新按钮。

## 快捷键与环境变量

- **`F2` / `Ctrl+L` / `Cmd+L`**：打开语言切换弹窗，实时显示下载与词典加载进度。
- **`F4` / `Ctrl+Shift+D` / `Cmd+Shift+D`**：显示当前进程 CPU 占用率、内存消耗及翻译缓存诊断信息（弹窗并输出至控制台）。
- **`Ctrl+Shift+C` / `Cmd+Shift+C`**：打开或关闭内置开发者控制台。
- **剪贴板反向还原**：复制本地化词缀或装备文本时自动反向还原为英文，兼容市集与第三方工具。
- **启动环境变量**：
  - `POB_LOCALE`：指定启动语言（`en`、`zh-rCN`、`zh-rTW`、`ko-KR`）。
  - `POB_GAME`：指定启动游戏版本（`poe1`、`poe2`）。

## 启用旧版天赋树数据（`TreeData`）

为控制安装包体积，默认发行版仅保留了当前及近期版本的天赋树数据（`TreeData`）。如果你导入了早期赛季的历史 Build 并提示缺少对应版本的天赋树数据，可通过修改 `prefs.json` 临时开启原生更新校验来自动补全：

1. 完全退出 Path of Building，打开对应平台的 `prefs.json` 配置文件：
   - **macOS**：`~/Library/Application Support/PathOfBuilding-i18n/pob-i18n/prefs.json`（PoE 2 为 `PathOfBuilding-i18n-PoE2`）
   - **Windows**：`%APPDATA%\Path of Building\pob-i18n\prefs.json`（PoE 2 为 `Path of Building - PoE2`）
   - **Linux**：`~/.local/share/Path of Building/pob-i18n/prefs.json`（PoE 2 为 `Path of Building - PoE2`）
2. 将 `"debug_native_update"` 修改为 `true`（若没有该字段则手动添加）：
   ```json
   {
     "debug_native_update": true
   }
   ```
3. 重新启动 Path of Building，点击左下角 **「检查更新」** 并执行更新，系统会自动从上游补齐缺失的历史 `TreeData` 文件。
4. 下载完成后，退出客户端并将 `"debug_native_update"` 改回 `false` 即可。

## 下载与安装

前往本仓库的 **Releases** 页面下载对应系统的发行包：

- **macOS**：下载对应芯片架构（`arm64` 或 `x86_64`）与游戏版本的 `.dmg`，打开后拖入「应用程序」文件夹即可。
- **Windows / Linux**：解压发行压缩包，直接运行 `PathOfBuilding` 可执行文件。

- **macOS**：下载对应芯片架构（`arm64` 或 `x86_64`）与游戏版本的 `.dmg`，打开后拖入「应用程序」文件夹即可。
  > **首次打开提示**：由于发行包未使用付费 Apple 开发者证书公证，首次打开若系统提示「已损坏，无法打开」或「无法验证开发者」，请打开「终端（Terminal）」执行以下命令解除隔离属性后即可正常启动：
  > ```bash
  > xattr -cr "/Applications/Path of Building.app" "/Applications/Path of Building - PoE2.app" 2>/dev/null || true
  > ```

## 致谢（Credits）

- **[stevschmid/PathOfBuilding-Mac](https://github.com)**：本项目的最初上游仓库，为 macOS 移植、ANGLE/Metal 渲染集成及 CMake 构建管线奠定了重要基础。
- **[PathOfBuildingCommunity](https://github.com)**：感谢官方团队维护的 Path of Building（PoE 1 / PoE 2）核心逻辑与 `SimpleGraphic` 引擎。
- **[Hsiung-Shao/PobTools-zh](https://github.com)**：感谢提供非侵入式 Lua 本地化注入框架与多语言词典数据集（MIT 协议）。
- **[PR #98](https://github.com)** (`@velomeister`)：为 `SimpleGraphic` 跨平台 Linux/GLFW 移植提供早期技术参考。

## 问题反馈与开源协议

由于本项目架构已独立于上游，使用中遇到任何问题请直接在本仓库提交 **Issue**（请勿提交至官方或上游仓库），反馈时请注明系统版本、芯片架构与游戏版本（PoE 1 / PoE 2）。本项目采用 [MIT 协议](LICENSE) 开源。
