好的，我们不再继续往“未匹配文本强行留框”这个方向深挖（既然目前能搜到的词条已能正常粘贴与点选，保持现有稳定状态是最稳妥的）。
以下是本次在排查与修复 Skills 技能栏跨平台（macOS / Windows / Linux）交互问题 过程中的核心根因与修复总结：

本次技能栏跨平台交互问题的核心根因总结


1. 编辑/删除技能或将光标移至中间时，中文变回英文 & 出现 `` 乱码

• 根本原因：
	1. 原生 GemSelectControl 的内部缓冲区 self.buf 始终保存英文原名，仅依赖 Draw 渲染阶段的整体映射表（withDrawMap({ [英文名] = 中文名 })）在绘制瞬间做视觉替换。一旦按退格删除一个字或将光标移到文本中间，EditControl:Draw 会按光标位置把字符串劈成前后两半分别渲染，导致映射查表失效、整行瞬间显出英文原形。
	2. 原生 EditControl:OnKeyDown 的退格/删除逻辑每次仅移除 1 个字节，而 UTF-8 中文占 3 个字节，导致单次删除留下残缺字节并渲染为菱形问号 ``。
	3. 之前对 BACK 的自定义拦截未清空选区标记 self.sel，导致第二次退格被误判为“清除选区”而被吞掉（出现“删第一个字按 1 下、删第二个字要按 2 下”的现象）。
• 修复方式：
	• 在 GemSelectControl 初始化与 SetText 时直接将英文宝石名转换为本地化中文写入 self.buf（同步记录 _ptSelEn / _ptSelZh）；
	• 在 EditControl 中按完整 UTF-8 字符边界（utf8PrevOffset / utf8NextOffset）接管 BACK、DELETE、LEFT、RIGHT 与 LEFTBUTTON 光标对齐，并及时重置 self.sel = nil。

2. 下拉列表点击技能无法选中装备

• 根本原因：
	1. self.buf 存入中文后，原生 UpdateGem 用 self.buf 直接与英文 gemData.name 做相等校验（bufMatchesGem），导致校验不通过而拒绝装备技能。
	2. 点击下拉列表触发 SetText 时会联动执行 changeFunc 重置 self.selIndex = 0 并重排列表，且 IsMouseOver() 在部分条件下返回 hoverSel = false，导致鼠标点击未命中对应条目。
• 修复方式：
	• 在 GemSelectControl:OnKeyDown 中直接根据鼠标坐标与滚动偏移精确计算点击条目索引；
	• 在 UpdateGem 与 SyncSelection 中通过中英文对照还原为英文原名完成原生校验与装备，再恢复中文显示。

3. 跨平台（macOS / Windows / Linux）粘贴与输入法候选框位置异常

• 根本原因：
	1. 上游 EditControl:OnKeyDown 在粘贴后会执行 text:gsub("[\128-\255]", "?") 将所有非 ASCII 字符替换为问号；同时跨平台主键修饰符判断分散（macOS Command 键在部分引擎构建下键名不统一）。
	2. GemSelectControl:Draw 聚焦时未上报文本框坐标，导致系统输入法候选框停留在屏幕左下角 (0, 0)。
• 修复方式：
	• 将主键判断（Cmd / Ctrl）统一收归至 i18n/platform/init.lua 的 isPrimaryModDown()；
	• 在 GemSelectControl:OnKeyDown 入口直接接管跨平台粘贴（同时过滤 macOS GLFW 紧随 Cmd+V 触发的多余 OnChar("v")），并在 GemSelectControl:Draw 聚焦时上报 PobToolsSetImeCursorRect。
需要我帮你把这几项跨平台输入与控件修复的架构要点补充进 ARCHITECTURE.md，然后生成干净的 git commit 提交命令 吗？



为了保证整个 i18n/ 目录在功能扩展后依然清晰、自解释且零循环依赖，我们按照分层与领域驱动（Layered & Domain-Oriented）规范重新整理目录结构与命名约定。

一、 规范化目录与命名架构（分层单向依赖）

将原先平铺在 i18n/ 根目录下的 10+ 个文件按核心引擎（Core）、平台抽象（Platform）、UI 与领域补丁（UI / Domain）与自定义数据（Custom）四层规整：
text
i18n/
├── i18n.lua                  # [入口门面] 生命周期钩子、全局契约 API 注册与初始化
├── utils.lua                 # [底层工具] 文本/颜色处理、CJK 断行、zlib 解压与查询封装 (原 i18n_utils.lua)
├── translator.lua            # [词典引擎] 多源字典加载、无递归分词、模板匹配与三级缓存
├── updater.lua               # [更新引擎] 语言包增量检查、后台下载与顺序更新流水线
├── platform/                 # [系统抽象层] 跨平台 OS 隔离
│   ├── init.lua              # 统一 OS 门面 (路径、目录、修饰键、IME 坐标接口)
│   ├── win.lua               # Windows UTF-16 文件 API 与进程采样
│   ├── mac.lua               # macOS Cocoa IME 桥接与进程采样
│   └── linux.lua             # Linux XDG 路径与 rusage 采样
├── ui/                       # [UI 与领域补丁层] 按控件类型与游戏领域正交拆分
│   ├── registry.lua          # 类与模块补丁装配中心 (原 inject.lua)
│   ├── popup.lua             # 语言切换弹窗、右上角按钮、快捷键与性能诊断 (原 ui.lua)
│   ├── controls.lua          # 输入与编辑控件 (EditControl, GemSelectControl, 路径/存档名保护)
│   ├── lists.lua             # 下拉与检索控件 (DropDownControl, SearchHost, 各类 DB 列表筛选)
│   ├── tooltip_core.lua      # 通用 Tooltip 调度引擎 (AddLine, 多行分组, WrapString, CalcBreakdown)
│   ├── tooltip_item.lua      # 物品/词缀/暗金风味/宝石领域规则 (含 PoE2 专属规则)
│   └── tooltip_passive.lua   # 天赋树/刺青/军团弹窗领域规则
└── custom/                   # [自定义词典数据层] 随版内置 + 用户目录覆盖
    ├── zh-rCN.json
    ├── zh-rTW.json
    ├── ko-KR.json
    ├── poe1/
    └── poe2/
Use code with caution.

二、 命名规范与架构原则

1. 目录即命名空间，文件名去冗余前缀：
	• 既然已在 i18n/ 下，将 i18n_utils.lua 规范化为 i18n/utils.lua；
	• 所有界面与控件增强统一收归 i18n/ui/ 子目录，去掉重复的 ui_ 前缀（ui/controls.lua、ui/lists.lua、ui/popup.lua、ui/registry.lua、ui/tooltip_*.lua）。
2. 严格单向依赖拓扑（杜绝循环引用）：Show Code
Download diagram SVG
3. 统一全局符号前缀：
	• 仅保留供 PoB 核心引擎或 LaunchSubScript 子线程调用的必要全局函数，全部统一使用 PobI18n* 或既有的 PobTools* 契约前缀，模块内部全部使用局部作用域（local）。
确认采用这套规范化的分层架构吗？回复“开始执行”，我按顺序分段落地（第一步先建立 i18n/ui/ 子目录与 utils.lua / popup.lua / registry.lua 规范化迁移，并同步更新 i18n.lua 与 updater.lua 的引用路径）。
