# PathOfBuilding-i18n 内部技术架构与维护手册

基于上游fork出来的[PathOfBuilding-i18n](https://github.com/mibesr/PathOfBuilding-i18n),准备制作一个跨平台i18n的pob项目,当前已单独fork出[SimpleGraphic](https://github.com/mibesr/PathOfBuilding-SimpleGraphic/tree/cross-platform)独立维护，项目文件中存放的是github下载下来的PathOfBuilding-i18n master分支和PathOfBuilding-SimpleGraphic的cross-platform分支项目代码压缩包，其中poecharm_inject.lua/inject_poe1.lua /inject_poe2.lua 来自[PobTools-zh](https://github.com/Hsiung-Shao/PobTools-zh)的硬拷贝, 尽量不改动，已保证上游兼容性。

---

# PathOfBuilding-i18n 内部技术架构与维护手册

---

## 1. 仓库独立化与整体拓扑

本项目已脱离 `stevschmid/PathOfBuilding-Mac` 独立演进，采用 **“独立跨平台主控仓库 + 定制 `SimpleGraphic` 引擎 Fork + 双上游只读 Lua 子模块”** 的结构：

### 目录与命名架构

```text
PathOfBuilding-i18n/                 # 独立主仓库（跨平台构建、CI/CD、i18n 桥接层）
├── entry.lua                        # 跨平台统一引导入口（加载 i18n 后转交 Launch.lua）
├── i18n/                            # 分层式本地化引擎、UI 领域补丁与跨平台抽象层
│   ├── i18n.lua                     # [入口门面] 生命周期钩子、LaunchSubScript 路由与契约 API
│   ├── utils.lua                    # [底层工具] 文本/颜色处理、CJK 断行、zlib-ffi 解压与查询封装
│   ├── translator.lua               # [词典引擎] 三级字典加载、无递归分词与三级缓存
│   ├── updater.lua                  # [更新引擎] 语言包增量检查、后台预下载与顺序更新流水线
│   ├── platform/                    # [系统抽象层] 跨平台 OS 隔离 (init.lua / win.lua / mac.lua / linux.lua)
│   ├── ui/                          # [UI 与领域补丁层] 按控件类型与游戏领域正交拆分
│   │   ├── registry.lua             # 类与模块补丁装配中心
│   │   ├── popup.lua                # 语言选择弹窗、原生右上角按钮、快捷键与性能诊断
│   │   ├── controls.lua             # 输入控件增强 (EditControl, GemSelectControl, 路径/存档名保护)
│   │   ├── lists.lua                # 下拉与检索控件 (DropDownControl, SearchHost, 各类 DB 列表筛选)
│   │   ├── tooltip_core.lua         # 通用 Tooltip 调度引擎 (AddLine, 多行分组, WrapString, CalcBreakdown)
│   │   ├── tooltip_item.lua         # 物品/词缀/暗金风味/宝石领域规则 (含 PoE2 词缀头与珠宝半径规则)
│   │   └── tooltip_passive.lua      # 天赋树节点、Stat ID 索引与刺青/军团弹窗领域规则
    └── custom/                      # [自定义词典层] 随包内置扩展 JSON 词典（手工维护与脚本抓取物理隔离）
        ├── README.md                # 自定义词典格式规范与维护流程说明
        ├── zh-rCN.json              # 通用简体中文补充词典（PoE 1 & PoE 2 共用）
        ├── zh-rTW.json              # 通用繁体中文补充词典（PoE 1 & PoE 2 共用）
        ├── ko-KR.json               # 通用韩文补充词典（PoE 1 & PoE 2 共用）
        ├── poe1/                    # PoE 1 专属补充词典（*.fetched.json 为抓取层，*.json 为高优先级手工层）
        │   ├── zh-rCN.json
        │   └── zh-rCN.fetched.json  #（按需生成）PoE 1 编年史增量抓取词典
        └── poe2/                    # PoE 2 专属补充词典（*.fetched.json 为抓取层，*.json 为高优先级手工层）
            ├── zh-rCN.json
            └── zh-rCN.fetched.json  #（按需生成）PoE 2 编年史增量抓取词典
├── macos/                           # macOS 启动器、签名/打包脚本与无头 Canary 测试脚本
├── linux/                           # Linux C 启动器（dlopen libSimpleGraphic.so -> entry.lua）
├── SimpleGraphic/                   # [独立 Fork 子模块] 定制 C++ 渲染与窗口引擎
├── PathOfBuilding/                  # [上游只读子模块] PoE 1 Lua 逻辑树
└── PathOfBuilding-PoE2/             # [上游只读子模块] PoE 2 Lua 逻辑树
```

### 严格单向依赖拓扑（杜绝循环引用）

```ASCII
platform/*  ──►  utils.lua  ──►  translator.lua / updater.lua
                     │
                     ▼
     ui/controls.lua  |  ui/lists.lua  |  ui/popup.lua
                     │
                     ▼
   ui/tooltip_item.lua  &  ui/tooltip_passive.lua
                     │
                     ▼
            ui/tooltip_core.lua
                     │
                     ▼
              ui/registry.lua  ◄──  i18n.lua (入口)
```

---

## 2. 独立维护的 `SimpleGraphic` 引擎改动

我们独立维护的 `SimpleGraphic` Fork 已与上游分叉，以下 C++ 引擎层能力与跨平台修复**已直接内置**，构建时无需任何外部 `.patch` 文件：

### 2.1 全平台 UTF-8 `OnChar` 输入（`ui_main.cpp`）
- **上游缺陷**：GLFW 虽通过 `glfwSetCharCallback` → `sys->core->KeyEvent(codepoint, KE_CHAR)` 传递 Unicode 码点，但上游 `CallKeyHandler` 仅对 `< 128` 的 ASCII 字符按 `%c` 压栈，大于等于 `128` 的码点走 `NameForKey(key)` 并返回 `"?"`，导致 Lua 层 `launch.OnChar` 无法接收中日韩/韩文字符。
- **引擎修复**：在 `KE_CHAR` 分支中直接将整数 codepoint 编码为 UTF-8 字节序列，通过 `lua_pushlstring` 传递给 Lua；`OnKeyDown` / `OnKeyUp` 保持原有 `KEY_*` 映射不变。
- **各平台表现与限制**：
  - **Windows**：GLFW 原生接管 TSF / `WM_IME_COMPOSITION`，标准输入法组字上屏开箱即用。
  - **Linux**：GLFW 原生支持 X11 / Wayland 下的 IBus 与 Fcitx5（仅老旧自定义 GLFW 需设置 `GLFW_IM_MODULE=ibus`）。
  - **macOS**：优先使用引擎原生 UTF-8 `OnChar`；`i18n/platform/mac.lua` 中的 Cocoa `insertText:` swizzle 降级保留作为特定环境下的防御性兜底。
  - **范围边界**：引擎内部调试控制台（`textBuffer_c::KeyEvent`）仍按单字节 `char` 处理；输入法组字下划线（Pre-edit）由系统 IME 候选框渲染，仅已提交的 UTF-8 字符串转发给 Lua。

### 2.2 系统原生 CJK 字体回退栈（`sys_glyph_cache.h`）
- 三端渲染层分别对接操作系统原生字体发现与栅格化接口，直接渲染全角符号与生僻字，不回退为 `[U+XXXX]` 码点：
  - **macOS**：CoreText 字体回退。
  - **Windows**：GDI / `Microsoft YaHei UI` 回退。
  - **Linux**：Fontconfig + FreeType2 动态匹配系统 CJK 字体。

### 2.3 引擎层跨平台关键修复速查表

| 模块 / 文件 | 问题描述 | 修复方案 |
| :--- | :--- | :--- |
| **LuaJIT Port (`vcpkg-ports`)** | Apple Silicon 下 `MAP_JIT` 忽略地址提示导致 `LJ_TRERR_MCODEAL`（点击卡顿 1.5s），且旧版不支持 PoB 2.67+ 复合赋值语法 | 升级至包含 `arm64` mcode 蹦床分配与复合赋值语法的 LuaJIT 提交；端口脚本改用 `${TARGET_TRIPLET}`；Linux/macOS 开启 `LUAJIT_ENABLE_GC64` |
| **ANGLE Port & CMake** | macOS 需动态链接 ANGLE 供 GLFW `dlopen`，但默认会生成 `liblibEGL.dylib` 且 `$<TARGET_RUNTIME_DLLS:>` 为空 | 自定义 overlay triplet 动态构建 ANGLE；Apple 平台设置 `PREFIX ""` 并通过 `install(IMPORTED_RUNTIME_ARTIFACTS)` 拷贝动态库 |
| **`r_font.cpp` / `sys_video.cpp`** | Retina 屏下文本裁剪误用逻辑高度导致下半屏文字消失；GLFW 鼠标坐标为逻辑点导致点击偏移 | 文本高度裁剪改用 `VirtualScreenHeight()`；`#ifdef __APPLE__` 下鼠标坐标乘以 `vid.dpiScale` |
| **`ui_main.cpp` / `r_main.cpp`** | `SimpleGraphic.cfg` 与 `imgui.ini` 默认写入 `basePath`，破坏 `.app` 签名或触发 `EACCES` | 读取 `POB_MAC_USER_DIR` 环境变量重定向至用户可写目录 |
| **`sys_main.cpp`** | `NewFileSearch` 对目录调用 `std::filesystem::file_size()` 在 macOS/Linux libc++ 下抛异常（新建文件夹崩溃） | 先判断 `isDirectory`，目录时直接置 `fileSize = 0` |
| **`r_texture.cpp`** | PoE 2 BC7 DDS 纹理在 Metal（无原生 BPTC）Debug 模式下转码断言使用已推进指针导致崩溃 | 保留起始指针 `srcDataStart` / `dstDataStart` 用于断言校验 |
| **`CMakeLists.txt` (lcurl / 平台源)** | Apple 平台 `SIMPLEGRAPHIC_PLATFORM_SOURCES` 被 `set()` 覆盖丢失 `sys_macos.mm`；Apple `ld64` 不支持 `--allow-multiple-definition` | 改用 `list(APPEND ...)`；对 `l52util.c` 单文件重命名 `luaL_setfuncs` 宏避免符号冲突 |

---

## 3. macOS 架构设计与运行时隔离

### 3.1 只读 `.app` 包与双目录运行时状态（`macos/launcher.cpp`）
macOS 签名后的 `.app/Contents/` 受 `_CodeSignature/CodeResources` 密封保护（只读且 `/Applications` 无写权限）。为兼顾签名完整性与可写状态，启动器采用**双目录分离架构**：

- **`~/Library/Application Support/Path of Building/`**：PoB 原生用户数据目录（`Settings.xml`、`Builds/`），保持上游兼容。
- **`~/Library/Application Support/PathOfBuilding-i18n[-PoE2]/`**：包装器可写运行时目录：
  1. **按需迁出（`RelocateRuntime`）**：启动时比对 `.bundle_version` 与编译期常量 `POB_BUNDLE_VERSION_STRING`：版本一致则跳过拷贝（保留已下载的 `TreeData` 或运行时状态）；版本变更（覆盖安装新版 DMG）则全量重置 `src/`，并始终覆盖同步最新引导入口 `entry.lua`。
  2. **ANGLE/Metal 预加载**：启动器按绝对路径依次 `dlopen` `libGLESv2.dylib` 与 `libEGL.dylib`，使 GLFW 后续裸名 `dlopen("libEGL.dylib")` 直接命中已加载镜像，无需污染 `DYLD_LIBRARY_PATH`。
  3. **环境变量契约**：设置 `SG_BASE_PATH`（指向只读 `Contents/Resources` 读取字体与兜底库）、`POB_MAC_USER_DIR`（引导 `SimpleGraphic.cfg` 与 `imgui.ini` 写入 App Support），并在 `LUA_PATH` 中优先检索 App Support 下的 `src/lua`。
  4. **Hardened Runtime 权限 (`macos/entitlements.plist`)**：声明 `allow-jit`（LuaJIT `MAP_JIT` 必需，否则回退解释器导致天赋树点击卡顿 ~1.5s）、`allow-unsigned-executable-memory` 与 `disable-library-validation`（允许 `dlopen` 自带动态库）。

### 3.2 启动与更新器防御性机制
- **POSIX `UpdateCheck.lua` 路径兼容**：上游 `gmatch("([^/]+/)")` 会跳过 POSIX 绝对路径开头的 `/`，导致原生更新器在 `Resources/src/private/tmp/...` 下创建幽灵目录并死循环卡死。引导层在加载时已注入 `sub(1,1) == "/"` 兼容（该修复仅在开启 `debug_native_update` 放行原生更新器时起防御作用；默认状态下原生 `UpdateCheck` 已被 `i18n.lua` 拦截）。
- **早期崩溃诊断 (`GetVirtualScreenSize`)**：在 `Launch.lua:OnInit` 前预先定义 `GetVirtualScreenSize`，防止 `Modules/Common.lua` 加载完成前发生早期错误导致 `DrawPopup` 触发二次 nil 崩溃而静默闪退。
- **根目录数据文件打包**：CMake 安装阶段将 PoB 根目录的 `changelog.txt`、`help.txt`、`LICENSE.md` 迁入 `src/`（兼容 `UpdateCheck.lua` 的 LF/CRLF 双 SHA1 校验）。

---

## 4. Linux 本地构建与运行时架构

### 4.1 系统依赖与工具链
- **编译器与构建工具**：GCC ≥ 13（GCC 15 所需的 `-Wno-*` 标志已内置于 `SimpleGraphic` Fork）、CMake ≥ 3.15、Ninja、以及内置 `SimpleGraphic/vcpkg`（已为 LuaJIT 开启 `LUAJIT_ENABLE_GC64`）。
- **Debian / Ubuntu**：
  ```bash
  sudo apt update && sudo apt install -y \
    build-essential cmake ninja-build pkg-config git curl \
    libgl1-mesa-dev libgles2-mesa-dev libegl1-mesa-dev \
    libx11-dev libxcursor-dev libxrandr-dev libxinerama-dev libxi-dev \
    libcurl4-openssl-dev
  ```
- **Fedora**：
  ```bash
  sudo dnf install -y \
    gcc gcc-c++ cmake ninja-build pkgconf-pkg-config git curl \
    mesa-libGL-devel mesa-libGLES-devel mesa-libEGL-devel \
    libX11-devel libXcursor-devel libXrandr-devel libXinerama-devel libXi-devel \
    libcurl-devel
  ```

### 4.2 克隆、编译与安装布局
```bash
git clone --recursive <YOUR_REPO_URL>/PathOfBuilding-i18n.git
cd PathOfBuilding-i18n

cmake -S . -B build-linux -G Ninja -DCMAKE_BUILD_TYPE=Release
cmake --build build-linux -j"$(nproc)"
cmake --install build-linux --prefix /path/to/install-dir
```

**安装后运行时目录结构**：
```text
<install-dir>/
├── entry.lua                        # 统一 i18n 引导入口
├── i18n/                            # 本地化核心代码与内置扩展词典
├── src/                             # 上游 PoB Lua 逻辑文件（Launch.lua 等）
└── runtime/
    ├── PathOfBuilding               # Linux C 启动器（dlopen libSimpleGraphic.so -> entry.lua）
    ├── libSimpleGraphic.so          # 独立 Fork 引擎动态库
    ├── socket.so  lcurl.so  lua-utf8.so  lzip.so
    ├── lua/                         # 上游运行时 Lua 库
    └── SimpleGraphic/
        ├── Fonts/                   # 字体目录
        └── SimpleGraphic.cfg
```

### 4.3 运行时环境变量与排查表

| 变量 | 作用说明 |
| :--- | :--- |
| `SG_BASE_PATH` | 包含 `SimpleGraphic/Fonts/` 的目录；若未设置，由 `linux/launcher.c` 自动设为启动器所在目录（已修复 POSIX `dirname()` 静态缓冲区覆盖问题）。 |
| `LUA_PATH` | 须包含 `entry.lua`、`i18n/?.lua` 及 `runtime/lua/?.lua`（启动器自动配置）。 |
| `LUA_CPATH` | 须包含原生 C 模块（`socket.so`、`lcurl.so`、`lua-utf8.so`、`lzip.so`）所在目录。 |

**常见故障排查**：

| 现象 | 原因与解决方法 |
| :--- | :--- |
| `Failed to load …/libSimpleGraphic.so` | 启动器与 `.so` 未放在同一 `runtime/` 目录，或安装前缀路径错误。 |
| 黑屏 / 缺少字体字形 | `SG_BASE_PATH` 指向的目录下缺少 `SimpleGraphic/Fonts/`。 |
| `module 'socket' not found` | 检查 `LUA_CPATH`，确保 `socket.so` 安装时未带 `lib` 前缀。 |
| `lua_newstate` 返回 `NULL` | 64 位高地址空间加载动态库需在编译 LuaJIT 时启用 `LUAJIT_ENABLE_GC64`（已内置于 Fork 的 vcpkg port）。 |

---

## 5. 核心子系统实现原理

### 5.1 统一顺序更新流水线（Sequential Update Pipeline）
为了避免与 Path of Building 原生更新机制冲突，同时保持三端（macOS / Windows / Linux）一致的用户体验，`i18n/updater.lua` 与 `i18n/i18n.lua` 在 `launch:OnInit` 之后挂载钩子，将语言包更新无缝融合进左下角原生更新状态机：

1. **检查与顺序预下载（`CheckForUpdate` + `OnFrame` 协调器）**
   - 启动或点击左下角「检查更新」时，调用 `queryLatestPackRelease()` 请求 GitHub Releases API，解析最新的 `data-<N>` 版本号、发布日期与 Release Notes。
   - 若远程版本号大于本地 `prefs.json` 中的 `data_num`（或本地缺失对应语言目录），协调器 `syncSequentialUpdatePipeline()` 会先等待原生 `UpdateCheck` 结束，随后启动后台子脚本（`LaunchSubScript`）将 `.zip` 预下载至用户目录暂存文件，并接管 `launch.updateProgress` 在左下角 `140px` 按钮上展示紧凑进度（`下载语言包 XX%`）。
   - 只有当原生更新（如有）与语言包暂存包**均下载完毕**后，才将 `launch.updateAvailable` 置为 `"normal"`，使左下角按钮亮起绿色的 **「更新已就绪」**。

2. **更新日志合并与防破框折行（`main.OpenUpdatePopup`）**
   - 点击「更新已就绪」打开原生 `800x600` 更新日志弹窗时，钩子自动将 `Language Pack data-XX` 标题及清理后的 Release Notes 追加至 `changeLog.list`。
   - 所有文本行均调用 PoB 原生 `main:WrapString(clean, 14, 730)` 严格按 `730px` 宽度折行，确保文字不会超出 `780px` 滚动列表或遮挡底部按钮。

3. **顺序应用与免重启热重载（`launch.ApplyUpdate`）**
   - 点击弹窗底部「更新」按钮后，立即将按钮置为不可重入的 `语言包更新中...` 状态，并通过后台子脚本解压暂存包、更新 `prefs.data_num` 并删除暂存 zip。
   - 若同时存在原生本体更新，解压完成后自动链式调用原生 `origApplyUpdate` 触发重启；若仅语言包更新，则直接通过 `loadDictionariesAsync` 按帧切片热加载新词典（免重启生效），并在左下角弹出本地化 Toast 提示。

### 5.2 纯进程内 Central Directory 解压（`zlib-ffi`）
- 引擎自带的 C++ `lzip` 绑定仅顺序读取 Local File Header，不支持流式压缩生成的带 `Data Descriptor (0x08)` 标志的 ZIP 包。
- `i18n/utils.lua` 中的 `extractZip()` 直接通过 LuaJIT `ffi` 调用引擎已链接的 `zlib`（macOS/Linux 为 `z`，Windows 为 `zlib1`），从文件尾部定位 End of Central Directory (`0x06054b50`) 读取精确偏移与压缩大小，在进程内存中完成解压，零外部命令依赖且跨平台行为一致。

### 5.3 跨平台系统抽象层（`i18n/platform/`）
- 所有操作系统差异统一收归于 `i18n/platform/init.lua` 门面之下：
  - **`win.lua`**：通过 Windows API `MultiByteToWideChar` + `_wmkdir` / `_wfopen` 以 UTF-16LE 宽字符建目录与写文件，解决含空格或非 ASCII（中文）用户名路径下的文件创建失败问题；通过 `GetProcessTimes` / `GetProcessMemoryInfo` 采样性能。
  - **`mac.lua`**：解析 `~/Library/Application Support/` 路径、保留 Cocoa 原生中文输入法（IME）候选框兜底桥接，并通过 `getrusage` 采样性能。
  - **`linux.lua`**：遵循 `XDG_DATA_HOME` 规范解析用户目录，并通过 `getrusage` 采样性能。

### 5.4 原生更新拦截与 Debug 开关生效原理
Debug 开关无需重新编译即可在运行时即时切换原生更新行为，依赖以下两层机制配合：

1. **构建期解锁 `devMode`（`manifest.xml` 属性注入）**
   - PoB 原生 `Launch.lua` 在 `OnInit()` 中检查 `manifest.xml` 的 `<Version>` 节点：若同时缺少 `branch` 和 `platform` 属性，会自动置 `self.devMode = true`，彻底隐藏左下角更新按钮并跳过启动更新检查。
   - 本项目在构建打包时为 `manifest.xml` 保留了 `branch` 与 `platform` 属性，确保三端运行时的 `launch.devMode` 均为 `false`，使原生更新按钮与 `CheckForUpdate` 调用链处于激活状态。
2. **运行时 `LaunchSubScript` 动态路由（零重编译切换）**
   - 若直接放行原生 `UpdateCheck.lua`，Windows 端（`platform="win32"`）会命中上游清单并把 `--keep-trees` 裁剪掉的旧赛季 `TreeData` 重新下载回来，而 macOS/Linux 因上游无对应 `platform` 节点不会下载，导致三端行为分裂。
   - 因此 `i18n/i18n.lua` 在 `M.onAfterLaunch()` 中包装了全局 `LaunchSubScript`：
     - **关闭状态（默认 `debug_native_update = false`）**：识别到 `UpdateCheck` 子脚本时，将其源码替换为 `return "none"`，使子虚拟机干净退出，三端行为保持完全一致且不破坏资源瘦身；
     - **开启状态（`debug_native_update = true` 或 `POB_DEBUG_NATIVE_UPDATE=1`）**：原样放行 `UpdateCheck.lua` 源码进入子虚拟机，原生检查器会立即连网比对上游 `manifest.xml` 并向控制台打印逐文件校验与缺失警告日志。

### 5.5 三级自定义扩展词典（`i18n/translator.lua`）
加载顺序如下，**后者自动覆盖前者**（支持精确匹配、大小写匹配、正则模板及剪贴板反向还原）：
1. **官方语言包词典**：`<用户目录>/pob-i18n/Data/<locale>/`（在线热更新目标目录）。
2. **随包内置抓取扩展词典**：`i18n/custom/<game>/<locale>.fetched.json`（由 `audit-custom-dict.py` 按需从编年史抓取生成，可随时清空重抓）。
3. **随包内置手工扩展词典**：`i18n/custom/<locale>.json` 与 `i18n/custom/<game>/<locale>.json`（人工维护与界面修复，脚本永不覆盖且优先级高于抓取词典）。
4. **用户本地自定义词典**：`<用户目录>/pob-i18n/custom/<locale>.json` 与 `<用户目录>/pob-i18n/custom/<game>/<locale>.json`（**在线升级官方语言包时永久保留，不会被覆盖**）。

JSON 格式示例（UTF-8 编码）：
```json
{
  "_meta": {
    "description": "Custom dictionary overrides (zh-rCN)",
    "sources": ["manual"],
    "updated": "2026-12-14",
    "entry_count": 1
  },
  "entries": {
    "Prefix tag searches with a colon and exclude tags with a dash. e.g. :fire:lightning:-cold:area": "在标签前加冒号进行标签搜索，加减号排除标签。例如 :fire:lightning:-cold:area"
  }
}
```

---

## 6. 调试开关、内置快捷键与语言包测试流程

### 6.1 内置快捷键（`i18n/ui/popup.lua`）
- **`F2` / `Ctrl+L` / `Cmd+L`**：打开语言切换弹窗（`openLocaleSelectorPopup`），支持切换 `English`、`简体中文`、`繁體中文`、`한국어` 并实时显示下载与词典加载进度（也可点击左下角 `⊕ EN / ⊕ 简 / ⊕ 繁 / ⊕ 한` 按钮触发）。
- **`F4` / `Ctrl+Shift+D` / `Cmd+Shift+D`**：触发性能与缓存诊断采样，弹窗展示并向开发者控制台输出 `[PoB-i18n] Perf Stats` 日志（包含进程 CPU 占用率、Lua 内存、缓存条目数及 2000 次查表耗时）。
- **`Ctrl+Shift+C` / `Cmd+Shift+C`**：直接切换 `launch.showConsole`，绕过各平台键盘布局与反引号键名差异，一键展开或收起原生开发者控制台。

### 6.2 开启 / 关闭原生更新 Debug 开关 (`debug_native_update`)

**方式 A：使用跨平台辅助脚本（推荐）**
```bash
# 查看当前配置状态（debug_native_update、当前语言、本地词典版本号）
python3 scripts/toggle-debug-update.py status

# 一键切换 Debug 开关
python3 scripts/toggle-debug-update.py toggle

# 显式开启 / 关闭（支持 --game=poe1|poe2|all）
python3 scripts/toggle-debug-update.py on --game=poe2
python3 scripts/toggle-debug-update.py off --game=poe2
```

**方式 B：通过环境变量临时开启（不修改配置文件）**
- **macOS / Linux**：
  ```bash
  POB_DEBUG_NATIVE_UPDATE=1 open "stage/poe2/macos-\$(uname -m)/Path of Building - PoE2.app"
  ```
- **Windows (PowerShell)**：
  ```powershell
  \$env:POB_DEBUG_NATIVE_UPDATE="1"; .\PathOfBuilding.exe
  ```

### 6.3 语言包下载与更新测试步骤

1. **关闭 PoB 并模拟旧版本或冷启动状态**：
   ```bash
   # 场景 A：模拟版本落后（将 data_num 设为 28 并启用简体中文，测试增量更新）
   python3 scripts/toggle-debug-update.py test-pack --game=poe2 --data-num=28 --locale=zh-rCN

   # 场景 B：模拟新用户冷启动首次下载（清空本地 Data/ 目录并将 data_num 归零）
   python3 scripts/toggle-debug-update.py test-pack --game=poe2 --clean-data --locale=zh-rCN
   ```
   *(配置文件实际存储路径：)*
   - **macOS**：`~/Library/Application Support/PathOfBuilding-i18n-PoE2/pob-i18n/prefs.json`（PoE 1 为 `PathOfBuilding-i18n`）
   - **Windows**：`%APPDATA%\Path of Building - PoE2\pob-i18n\prefs.json`（PoE 1 为 `Path of Building`）
   - **Linux**：`~/.local/share/Path of Building - PoE2/pob-i18n/prefs.json`（PoE 1 为 `Path of Building`）

2. **启动 PoB 验证完整链路**：
   - **自动检查与预下载**：等待原生检查完成后，左下角按钮显示 `下载语言包 0%` → `100%`，随后变为绿色的 **「更新已就绪」**。
   - **更新日志合并检查**：点击 **「更新已就绪」** 打开原生更新日志弹窗，确认列表展示 **`Language Pack data-XX`** 更新说明且长文本自动折行不破框。
   - **解压与热重载检查**：点击弹窗底部 **「更新」** 按钮，按钮短暂显示 **`语言包更新中...`** 后恢复为 **「检查更新」**，左下角弹出 Toast 提示 **「语言包已更新 / 已加载 data-XX 词典。」**，界面词典即时刷新且无需重启客户端。
   - **最新状态幂等检查**：更新至最新版本号后，再次手动点击 **「检查更新」**，确认提示无可用更新且不重复下载。

---


### 6.4 跨语言词典分析与自定义词典审计（`scripts/audit-custom-dict.py`）

项目采用**“上游语言包为主、按需爬取补充、定期自动淘汰”**的轻量化维护策略，通过 `scripts/audit-custom-dict.py` 实现全生命周期自动化管理，避免自建庞大词库带来的长期维护负担：

#### 1. 核心定位与生命周期闭环
1. **平时完全依赖上游**：日常词条均由上游在线语言包（`PobTools-DataV2-*.zip`）提供。
2. **新赛季/缺漏按需补充**：仅当上游尚未收录关键实体（如 PoE2 野兽库怪物、新赛季刚上线的核心装备/宝石/天赋）时，通过脚本从 `poe2db.tw` / `poedb.tw` 精准抓取补充至 `i18n/custom/`。
3. **上游更新后自动淘汰（`audit --prune`）**：上游官方语言包发布新版并收录相关词条后，执行 `audit --prune` 自动清理已完全一致的冗余词条，并对与上游存在差异的词条输出冲突提示，确保永远不阻塞上游更新。

#### 2. 脚本独立解耦架构
- **分游戏独立策略表（`GAME_STRATEGIES`）**：`poe1`（`poedb.tw`）与 `poe2`（`poe2db.tw`）各自独立维护分类总表路径，自动跳过 `ui.json`、`stats.json`、`title_words.json` 等软件界面与动态词缀模板文件。
- **分类型独立页面解析器**：
  - `parse_standard_page`：通用解析器，提取物品、怪物与天赋纯标题并剥离末尾英文后缀；
  - `parse_unique_page`：暗金专用解析器，从 `<div class="itemName">` 首行提取纯暗金主名，并配对提取 `flavourText` 背景故事；
  - `parse_gem_page`：技能宝石专用解析器，提取宝石名称与 `secDescrText` 技能机制描述。
- **并发与缓存安全**：默认 4 线程并发 + `0.05s` 礼貌请求间隔防限流；内置 `_scraper_schema_hash()` 规则签名校验（规则更新自动作废旧空缓存、保留已命中译文），网络超时不写入负缓存，支持 `Ctrl+C` 优雅中断保存。

#### 3. 自定义词典存放规范（`i18n/custom/`）
- 所有补充类型（实体名称、长段技能/暗金背景、界面修复文本、`#` 数值模板）统一保存在 `i18n/custom/<locale>.json`（通用）或 `i18n/custom/<game>/<locale>.fetched.json`（脚本抓取）与 `i18n/custom/<game>/<locale>.json`（手工维护，优先级更高）的顶层 `"entries"` 字典中，加载时由 `translator.lua` 自动分发；顶层 `"_meta"` 字段自动维护来源、游戏版本号、更新日期与总词条数。

#### 4. 日常维护命令速查

```bash
# 1. 查看本地已下载语言包的逐文件及总词条数统计矩阵
python3 scripts/audit-custom-dict.py stats --game=poe2

# 2. 发现个别漏译时单条检索（本地词典 / 自定义词典 / 在线编年史）
python3 scripts/audit-custom-dict.py query "Mighty Silverfist" --game=poe2 --fetch-db

# 3. 针对指定实体文件按需并发抓取补充（跳过界面与占位符模板）
python3 scripts/audit-custom-dict.py diff --game=poe2 --target=zh-rCN --ref=zh-rTW --files=monsters.json,items.json,gems.json,passives.json --fetch-db --apply

# 4. 上游语言包升级后，自动清理 i18n/custom/ 中已被官方收录的完全一致词条
python3 scripts/audit-custom-dict.py audit --game=poe2 --locale=zh-rCN --prune
```

## 7. 正式发版与 macOS 签名/公证配置

### 7.1 触发全平台发版
仓库的 `.github/workflows/release.yml` 监听 `pob-v*` 格式的 Git Tag（包含 `-rc` / `-beta` / `-test` 会自动标记为 Pre-release）：

1. 确认代码与子模块已全部推送

```bash
git status
git push --no-recurse-submodules
```

2. 推送 pob-v* 格式的 Tag 触发全自动发版

测试版 pob-v0.1.0-test.1

```bash
git tag -d pob-v0.1.0-test.1
git push origin :refs/tags/pob-v0.1.0-test.1

git tag -a pob-v0.1.0-test.1 -m "Test Release cross-platform workflow"
git push origin pob-v0.1.0-test.1
```

正式版 pob-v0.1.0（或预发布版 pob-v0.1.0-rc1）：

```bash
# 创建带注释的发布标签（必须以 pob-v 开头才能触发 release.yml）
git tag -a pob-v0.1.0 -m "Release pob-v0.1.0"

# 推送 Tag 到 GitHub，自动触发 build.yml (macOS arm64/x86_64 + Windows + Linux) 并发布 Release
`git push origin pob-v0.1.0`
```

### 7.2 macOS 代码签名与公证（兼容有/无开发者账号）
`build.yml` 采用**按需自动启用**设计：
- **未配置签名 Secrets 时**：自动跳过 `codesign` 与 `notarytool`，产出未公证 `.dmg`（用户首次打开需运行 `xattr -cr` 清除隔离属性）。
- **未来配置 Apple Developer 账号后**：无需修改工作流代码，直接在 GitHub 仓库 **Settings → Secrets and variables → Actions** 中添加以下 6 个 Secret 即可在下次发版时自动完成签名与公证：
  - `MACOS_CERT_P12_BASE64`：Developer ID Application 证书导出的 `.p12` 文件 Base64 编码
  - `MACOS_CERT_P12_PASSWORD`：`.p12` 证书导出密码
  - `MACOS_CODESIGN_IDENTITY`：证书完整名称（如 `Developer ID Application: Your Name (XXXXXXXXXX)`）
  - `APPLE_ID`：Apple 开发者账号邮箱
  - `APPLE_TEAM_ID`：10 位 Apple Team ID
  - `NOTARYTOOL_PASSWORD`：Apple ID 生成的 App 专用密码（App-Specific Password）

## 8. 附加：开发中的有用命令

### 项目目录结构
本地项目根目录执行 tree -L 3（或 find . -maxdepth 3 -not -path '*/.*'）

`git ls-remote --tags --refs origin | awk '{print $2}' | sed 's|refs/tags/||' | grep -v '^pob-v'`

### 子模块更新 Push
git -C SimpleGraphic ls-remote origin refs/heads/cross-platform
git push --no-recurse-submodules

### 编译 & 运行

```bash
./scripts/build-local.sh poe2 && "stage/poe2/macos-$(uname -m)/Path of Building - PoE2.app/Contents/MacOS/Path of Building - PoE2"
```

### 语言包下载测试
关闭 PoB，修改本地配置文件的 "data_num" 为旧版本号（如 28）:
```python
python3 - <<'EOF'
import json, pathlib
p = pathlib.Path.home() / "Library/Application Support/PathOfBuilding-i18n-PoE2/pob-i18n/prefs.json"
d = json.loads(p.read_text(encoding="utf-8"))
d["data_num"] = 28
d["locale"] = "zh-rCN"
p.write_text(json.dumps(d, indent=2, ensure_ascii=False), encoding="utf-8")
print("Updated prefs.json:", d)
EOF
```

### 使用 GitHub CLI (gh) 可以在本地终端直接控制工作流状态，无需改动任何仓库文件或提交代码。

一、查看当前所有工作流名称与状态

在仓库根目录下运行以下命令，获取工作流的文件名或 ID：
bash
gh workflow list
Use code with caution.

二、一键禁用工作流（开发期间停止自动触发）

直接传入工作流文件名（如 build.yml 和 update-canary.yml）：
bash
gh workflow disable build.yml
gh workflow disable update-canary.yml
Use code with caution.
• 注意：工作流处于 disabled 状态时，不仅 push 和定时任务不会触发，手动触发（Run workflow）也会被锁定。如果需要手动测试构建，需先执行下方的 enable 命令。

三、一键恢复启用工作流

开发完成或需要手动触发测试时，运行：
bash
gh workflow enable build.yml
gh workflow enable update-canary.yml
Use code with caution.
(提示：如果本地尚未登录 gh，首次运行前执行一次 gh auth login 按提示授权即可。)
需要我帮你把 禁用、启用与手动触发构建 封装成一条快捷 Shell 别名（Alias），还是直接使用上述命令即可？

1. 测试场景 1：仅跑 Canary + 版本汇总通知（不更新子模块）
gh workflow run update-canary.yml -f sync_submodules=false

2. 测试场景 2：完整测试（包含子模块写入权限校验）
gh workflow run update-canary.yml -f sync_submodules=true

查看最新一次运行状态与日志

gh run watch

## 8.1 或许有用
https://github.com/meehl/rusty-path-of-building
