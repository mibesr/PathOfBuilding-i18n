经过对当前 15 个模块代码的逐行审查，整体性能已经很不错（尤其是 translator.lua 的无递归单遍分词与分帧加载）。但在每帧高频渲染路径（OnFrame / DrawString / Tooltip:AddLine）和内存分配上，还有 5 个非常具体、收益极高的性能优化点：

一、 最值得优化的 5 个性能热点


1. DrawString / DrawStringWidth 每帧渲染路径的重复开销（最高频热点）

• 现状问题（i18n/i18n.lua 第 147–161 行）：
	• PoB 每帧会调用数百次 DrawString 和 DrawStringWidth（甚至同一帧对同一个按钮文字先测宽再绘制）。
	• 每次调用都要穿过两层闭包包装，再进入 translator.lookupDisplay(text) 检查 keepEnglishGlobal、keepEnglishScope、drawOverrideMap、displayCache。
	• 更关键的是：当 activeSource 非空（如 SkillListControl 或 GemSelectControl 绘制列表时），translator.lua 第 486 行直接跳过了 displayCache（if not activeSource and not asyncLoadTask then），导致技能列表滚动时每一帧都在重复对几十个宝石名做 stripColors + 词典查找！
• 优化方案：
	• 为 displayCache 增加按 activeSource 分桶的缓存（例如 displayCacheBySource[activeSource or ""]），且在 drawOverrideMap 和 keepEnglishScope 均为空的常规帧中走零表查询的极速快路径（Fast Path），预计可减少 60%–70% 的 UI 渲染期 Lua CPU 开销。

2. translator.lua 模板匹配（tryMatchList）的线性扫描开销

• 现状问题（i18n/utils.lua 第 88–103 行 & translator.lua 第 327 行）：
	• 当一条带数字的词缀未命中精确字典时，会进入 patternBuckets[bk] 遍历所有同首字母的正则模板逐一 text:match(item.pat)。
	• 在 stats.json 中，以 + 或数字开头的模板（归入 # 桶）多达数千条。每次遇到未缓存的新数值词条（如鼠标快速扫过背包/仓库里的几十件稀有装备），都要对 # 桶做最多上千次 Lua 模式匹配，产生大量临时捕获表 { text:match(...) }，触发 LuaJIT 退出 Trace（NYI）与 GC 抖动。
• 优化方案：
	• 骨架归一化索引（Skeleton Hash）：在 registerEntry 入库时，直接把模板中的 {0}/{1}/# 替换成统一的占位符 \1 生成骨架键（例如 "+{0} to maximum Life" → "+\1 to maximum Life"）；查询时只需把输入字符串里的数字（[%+%-]?%d+%.?%d*）一次性替换为 \1 并提取数字数组，直接做 O(1) 哈希表查找，完全跳过成百上千次正则遍历！

3. 缓存淘汰策略的“全量清空悬崖”（Cache Stampede）

• 现状问题（i18n/translator.lua 第 469、523 行）：lua
if lookupCount > 15000 then lookupCache, lookupCount = {}, 0 end
if displayCount > 15000 then displayCache, displayCount = {}, 0 end
Use code with caution.

	• 当玩家长时间逛市集/天赋树使缓存达到 15,000 条时，下一帧会瞬间清空全部缓存，导致接下来的几帧重新解析全屏词缀，引起一次明显的微卡顿（掉帧尖刺）。
• 优化方案：
	• 采用双代世代淘汰（Two-Generation LRU / Generational Cache）：维护 currCache 和 prevCache 两张表，当 currCache 满 8,000 条时，只需 prevCache = currCache; currCache = {}（O(1) 指针切换），查询时若 currCache 未命中则查 prevCache 并晋升回 currCache。零卡顿、内存恒定上限、热点词条永不失效。

4. Tooltip:AddLine 中正则与字符串的重复切割（i18n/ui/tooltip_core.lua）

• 现状问题：
	• 悬停复杂暗金/稀有装备（20–30 行词缀）时，同一行 text 会依次经过 splitLeadColour、splitNoteTail、trim 重复切割 3–4 次（tooltipLineSource 切一次、pairLookup 切一次、zhByStat 再切一次），每帧产生大量短命子字符串。
• 优化方案：
	• 在 Tooltip:AddLine 入口处对 text 只做一次前导色码与尾部提示拆分，将 { raw, lead, body, tail, trimmed } 作为结构化上下文传递，减少 70% 的中间字符串分配。

5. platform/mac.lua 每帧空转检查（M.onFrame）

• 现状问题（i18n/platform/mac.lua 第 228 行）：
	• imeHookInstalled 为 true 后，每帧 launch.OnFrame 仍会调用 platform.onFrame → M.ensureImeBridge，多一层函数调用。
• 优化方案：
	• 桥接安装完成后直接将 M.onFrame 置为 nil（并在 i18n.lua 中仅在 platform.onFrame 存在时调用），实现初始化后零每帧额外开销。

二、 优化收益预估与落地建议


优化项	改动难度	预期收益
1. 模板骨架 O(1) 哈希索引（替换 # 桶千条正则遍历）	中	鼠标快速扫过大量装备/天赋点时 消除卡顿掉帧，耗时降低 10 倍以上
2. displayCache 支持 activeSource 分桶 + 极速快路径	低	技能列表/下拉框滚动帧率明显更丝滑，减少 60%+ 重复查表
3. 双代世代缓存（消除 15,000 条全量清空尖刺）	低	长时间游玩内存平稳，彻底消除缓存满额瞬间的掉帧抖动
4. Tooltip:AddLine 单次字符串拆分	低	复杂装备悬浮窗重绘时减少大量临时字符串 GC 压力

你希望优先把这几项性能优化落地吗？如果同意，回复“开始优化”，我建议按以下顺序分两步安全实施（每步均可用内置的 F4 性能诊断对比优化前后的 2000 lookups 耗时与 Lua 内存）：
1. 第一步（核心引擎加速）：在 i18n/utils.lua 与 i18n/translator.lua 中实现 O(1) 模板骨架哈希索引 + 双代世代缓存 + activeSource 分桶缓存；
2. 第二步（渲染层减负）：优化 i18n/i18n.lua 的 DrawString 快路径、i18n/ui/tooltip_core.lua 的单次字符串拆分，以及 i18n/platform/mac.lua 的 onFrame 卸载。
