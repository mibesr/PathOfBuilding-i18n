-- i18n/ui_tooltips.lua: Tooltip line translation, GGPK multi-line grouping, PoE2 affix/jewel rules, and row-ID lookup.
local utils = require("i18n/i18n_utils")
local controls = require("i18n/ui_controls")

local M = {}

local t_insert = table.insert
local hasCJK = utils.hasCJK
local trim = utils.trim
local visible = utils.visible
local splitLeadColour = utils.splitLeadColour
local splitNoteTail = utils.splitNoteTail

local UNIQUE_RARITY = { UNIQUE = true, RELIC = true }
local FULLWIDTH_COLON = "\239\188\154"
local LABEL_PAD = string.rep(" ", 48)
local CJK_SEP_END = { ["\239\188\140"] = true, ["\227\128\129"] = true, ["\227\128\130"] = true, ["\239\188\154"] = true, ["\239\188\155"] = true }

local itemCtx, nodeCtx, affixTipCtx, gemCtx = nil, nil, nil, nil
local nodeTipActive, nodeSdPairs, lineGroups, labelGroups = false, nil, nil, nil
local popupStatIds, labelStatIds, nodeStatIds = nil, nil, nil

local function translateOn() return PobToolsGetTranslate() end
local function zhRaw(text) return visible(PobToolsTranslate(text)) end

local function zhByStat(text, ctx, ids)
    local ok, zh = pcall(PobToolsTranslateStat, text, ctx, ids)
    if ok and type(zh) == "string" and zh ~= "" and zh ~= text then return zh end
    return nil
end

local function zhById(source, id, en)
    if id == nil or type(en) ~= "string" or en == "" then return nil end
    local zh = PobToolsTranslateId(source, id, en)
    return (zh and zh ~= en) and zh or nil
end

local function zhByIdOnly(source, id, en)
    if id == nil or type(en) ~= "string" or en == "" then return nil end
    local okA, a = pcall(PobToolsTranslateId, source, id, en)
    local okB, b = pcall(PobToolsTranslateId, source, id)
    if okA and okB and type(a) == "string" and a ~= "" and a == b and a ~= en then return a end
    return nil
end

local function zhInSource(source, name)
    if type(name) ~= "string" or name == "" then return nil end
    local prev = PobToolsSetSource(source)
    local ok, zh = pcall(PobToolsTranslateDisplay, name)
    PobToolsSetSource(prev)
    return (ok and type(zh) == "string" and zh ~= "" and zh ~= name) and zh or nil
end

local function zhGlobal(s)
    local prev = PobToolsSetSource(nil)
    local ok, zh = pcall(PobToolsTranslateDisplay, s)
    PobToolsSetSource(prev)
    return (ok and type(zh) == "string" and zh ~= "" and zh ~= s) and zh or nil
end

local function withSource(name, fn, ...)
    local prev = PobToolsSetSource(name)
    local ok, a, b, c = pcall(fn, ...)
    PobToolsSetSource(prev)
    if not ok then error(a, 0) end
    return a, b, c
end

local function withSlashCtx(ctx, fn, ...)
    local prev = PobToolsSetSlashContext(ctx)
    local ok, a, b, c = pcall(fn, ...)
    PobToolsSetSlashContext(prev)
    if not ok then error(a, 0) end
    return a, b, c
end

local function originalNodeName(node, build)
    local spec = type(build) == "table" and build.spec or nil
    local tree = type(spec) == "table" and spec.tree or nil
    local nodes = type(tree) == "table" and tree.nodes or nil
    local orig = type(nodes) == "table" and node.id ~= nil and nodes[node.id] or nil
    if type(orig) == "table" and orig ~= node and type(orig.dn) == "string" then return orig.dn end
    local mt = getmetatable(node)
    local base = type(mt) == "table" and rawget(mt, "__index") or nil
    return (type(base) == "table" and base ~= node and type(rawget(base, "dn")) == "string") and rawget(base, "dn") or nil
end

local function nodeRenamed(node, dn, build, idZh)
    local orig = originalNodeName(node, build)
    if orig then return orig ~= dn end
    return idZh == nil or idZh == zhGlobal(dn)
end

local function zhReplaced(source, dn)
    local alt = zhInSource(source, dn)
    return (alt and alt ~= zhGlobal(dn)) and alt or nil
end

local function nodeNameZh(node, dn, build)
    local zh = node.id ~= nil and zhById("passives", node.id, dn) or nil
    local replSource = (node.isTattoo and "tattoo") or (node.conqueredBy and "legion") or nil
    if replSource and nodeRenamed(node, dn, build, zh) then
        zh = zhReplaced(replSource, dn) or zh
    end
    return zh
end

local function translateNodeNameLine(text)
    local ctx = nodeCtx
    if not ctx or ctx.nameDone then return nil, false end
    local node = ctx.node
    local dn = node.dn
    if type(dn) ~= "string" or dn == "" then return nil, false end
    local lead, rest = splitLeadColour(text)
    local tail = (rest == dn) and "" or ((rest:sub(1, #dn) == dn and rest:sub(#dn + 1) == " [" .. tostring(node.id) .. "]") and rest:sub(#dn + 1) or nil)
    if not tail then return nil, false end
    ctx.nameDone = true
    local zh = nodeNameZh(node, dn, ctx.build)
    return zh and (lead .. zh .. tail) or nil, true
end

local function translateAffixLine(text)
    local ctx = affixTipCtx
    if not ctx then return nil end
    local affix = ctx.mod.affix
    if type(affix) ~= "string" or affix == "" then return nil end
    local lead, rest = splitLeadColour(text)
    if rest ~= "Affix: " .. affix then return nil end
    local zh = PobToolsTranslateId("affixes", ctx.id)
    if not zh or zh == affix then return nil end
    local label = PobToolsTranslateDisplay("Affix:") or "Affix:"
    local gap = label:sub(-#FULLWIDTH_COLON) == FULLWIDTH_COLON and "" or " "
    return lead .. label .. gap .. zh
end

local function pairLookup(map, text)
    if not map then return nil end
    local lead, rest = splitLeadColour(text)
    local body, tail = splitNoteTail(rest)
    local zh = map[trim(body)]
    if not zh then return nil end
    if zh == "" then return "" end
    return lead .. (zh:gsub("\n", "\n" .. lead)) .. tail
end

local statIdCache = setmetatable({}, { __mode = "k" })
local function statLineKey(s)
    return (trim(s):gsub("%(%-?[%d%.]+%-%-?[%d%.]+%)", "#"):gsub("%d+%.%d+", "#"):gsub("%d+", "#"))
end

local function statIdIndex(tree, which)
    local group = type(tree) == "table" and tree[which] or nil
    if type(group) ~= "table" then return nil end
    local hit = statIdCache[group]
    if hit ~= nil then return hit or nil end
    local idSets, sets = {}, {}
    local function addNode(key, node)
        if key == nil or type(node) ~= "table" or type(node.stats) ~= "table" then return end
        local ids = {}
        for id in pairs(node.stats) do if type(id) == "string" then ids[#ids + 1] = id end end
        if #ids == 0 then return end
        local own = idSets[key] or {}
        idSets[key] = own
        for _, id in ipairs(ids) do own[id] = true end
        local lines = {}
        for _, line in ipairs(type(node.sd) == "table" and node.sd or {}) do
            if type(line) == "string" and line ~= "" then lines[#lines + 1] = line end
        end
        if #lines > 1 then lines[#lines + 1] = table.concat(lines, " ") end
        for _, line in ipairs(lines) do
            local k = statLineKey(line)
            local set = sets[k] or {}
            sets[k] = set
            for _, id in ipairs(ids) do set[id] = true end
        end
    end
    if which == "legion" then
        for _, name in ipairs({ "nodes", "additions" }) do
            for _, node in pairs(type(group[name]) == "table" and group[name] or {}) do
                if type(node) == "table" then addNode(node.id, node) end
            end
        end
    elseif type(group.nodes) == "table" then
        for key, node in pairs(group.nodes) do addNode(key, node) end
    end
    local function joined(set)
        local t = {}
        for id in pairs(set) do t[#t + 1] = id end
        table.sort(t)
        return table.concat(t, " ")
    end
    local byId, byLine, any = {}, {}, false
    for key, set in pairs(idSets) do byId[key] = joined(set) end
    for k, set in pairs(sets) do byLine[k] = joined(set); any = true end
    local idx = any and { byId = byId, byLine = byLine } or false
    statIdCache[group] = idx
    return idx or nil
end

local function statIdSpan(tree, which, key)
    local ok, idx = pcall(statIdIndex, tree, which)
    return (ok and idx) and { byLine = idx.byLine, ids = key ~= nil and idx.byId[key] or nil } or nil
end

local function zhByStatIds(text, span)
    if not span then return nil end
    local lead, rest = splitLeadColour(text)
    local body, tail = splitNoteTail(rest)
    if span.skip and span.skip[trim(body)] then return nil end
    local lineIds = span.byLine[statLineKey(body)]
    if not lineIds then return nil end
    local zh = zhByStat(lead .. body, "passive", span.ids or lineIds)
    return zh and zh .. tail or nil
end

local function addGroups(map, plain, shown, ctx)
    local found, answers = false, nil
    local grouped = {}
    local function put(k, z)
        local cur = map[k]
        if cur == nil then map[k] = z elseif cur ~= z then map[k] = false end
        grouped[k] = true
        found = true
    end
    local ok, res = pcall(PobToolsTranslateLines, shown, ctx)
    if ok and type(res) == "table" then
        answers = res
        for i = 1, #shown do
            if type(res[i]) == "string" then put(shown[i], res[i]) end
        end
    end
    for _, k in ipairs(shown) do
        if not grouped[k] and k ~= "" then plain[k] = true end
    end
    for k in pairs(plain) do
        if map[k] then map[k] = false end
    end
    return found, answers
end

local function shownLines(list)
    if type(list) ~= "table" then return nil end
    local shown = {}
    for _, s in ipairs(list) do
        if type(s) ~= "string" then return nil end
        local _, r = splitLeadColour(s)
        shown[#shown + 1] = trim((splitNoteTail(r)))
    end
    return shown
end

local function buildGroupMap(ctx, ...)
    local map, plain, found = {}, {}, false
    for i = 1, select("#", ...) do
        local shown = shownLines((select(i, ...)))
        if shown and #shown >= 2 and addGroups(map, plain, shown, ctx) then found = true end
    end
    return found and map or nil
end

local ITEM_MOD_LISTS = { "enchantModLines", "scourgeModLines", "runeModLines", "implicitModLines", "explicitModLines", "crucibleModLines" }
local function buildItemModPairs(item, dbMode)
    local fmt = type(itemLib) == "table" and itemLib.formatModLine or nil
    if type(item) ~= "table" or type(fmt) ~= "function" then return nil end
    local map, plain, found = {}, {}, false
    for _, key in ipairs(ITEM_MOD_LISTS) do
        local list = item[key]
        if type(list) == "table" then
            local shown = {}
            for _, modLine in ipairs(list) do
                local count = 1
                if type(item.GetModLineVariantCount) == "function" then
                    local ok, n = pcall(item.GetModLineVariantCount, item, modLine)
                    count = ok and type(n) == "number" and n or 0
                end
                local f = count > 0 and fmt(modLine, dbMode) or nil
                if type(f) == "string" then
                    local _, rest = splitLeadColour(f)
                    local shownLine = trim((splitNoteTail(rest)))
                    for _ = 1, count do shown[#shown + 1] = shownLine end
                end
            end
            if #shown >= 2 and addGroups(map, plain, shown, "item") then found = true end
        end
    end
    return found and map or nil
end

local function buildSdPairs(node)
    return type(node) == "table" and buildGroupMap("passive", node.sd, node.reminderText, node.flavourText) or nil
end

local function flavourTitle(item)
    return type(item) == "table" and type(item.title) == "string" and (item.title:gsub("^Foulborn%s+", "")) or nil
end

local function buildFlavourGroups(item)
    if type(item) ~= "table" or not UNIQUE_RARITY[item.rarity] then return nil end
    local list, title = type(data) == "table" and data.flavourText, flavourTitle(item)
    if type(list) ~= "table" or not title then return nil end
    local map, plain, paras = {}, {}, {}
    for _, e in pairs(list) do
        local shown = type(e) == "table" and e.name == title and shownLines(e.text) or nil
        local m = {}
        if shown and #shown >= 2 and addGroups(m, plain, shown, "") then
            for k, z in pairs(m) do
                if z then
                    local cut, n = z:gsub("<default>{此物品能夠透過[^{}\n]+的祝福改造}", "")
                    if n > 0 then m[k] = (cut:gsub("\n%s*\n", "\n"):gsub("^%s*\n", ""):gsub("\n%s*$", "")) end
                end
            end
            local clean = true
            for _, z in pairs(m) do
                if z == false or (z ~= "" and (z:gsub("%^x%x%x%x%x%x%x", ""):gsub("%^%d", "")):find("[A-Za-z]")) then clean = false end
            end
            if clean then paras[#paras + 1] = m end
            for k, z in pairs(m) do
                if not clean or (map[k] ~= nil and map[k] ~= z) then map[k] = false
                elseif map[k] == nil then map[k] = z end
            end
        end
    end
    for k in pairs(plain) do if map[k] ~= nil then map[k] = false end end
    for _, m in ipairs(paras) do
        local broken = false
        for k in pairs(m) do if map[k] == false then broken = true end end
        if broken then for k in pairs(m) do map[k] = false end end
    end
    return next(map) and map or nil
end

local function cleanBaseName(item)
    return type(item.baseName) == "string" and (item.baseName:gsub(" %(.+%)", "")) or nil
end

local function zhSegment(source, seg)
    if seg == "" then return "" end
    local zh = withSource(source, PobToolsTranslateDisplay, seg)
    return (zh and zh ~= seg) and zh or nil
end

local function affixModId(item, listKey, seg)
    local list = item[listKey]
    if type(list) ~= "table" then return nil end
    local found
    for _, a in ipairs(list) do
        local id = type(a) == "table" and a.modId or nil
        if type(id) == "string" and id ~= "" and id ~= "None" then
            if found and found ~= id then return nil end
            found = id
        end
    end
    if not found then return nil end
    local mod = type(item.affixes) == "table" and item.affixes[found] or nil
    if type(mod) == "table" and type(mod.affix) == "string" and trim(mod.affix) ~= seg then return nil end
    return found
end

local function translateSplitTitle(lead, item)
    local base = cleanBaseName(item)
    local preRaw, sufRaw = item.namePrefix, item.nameSuffix
    local pre, suf = trim(preRaw), trim(sufRaw)
    local zp = (pre ~= "" and zhById("affixes", affixModId(item, "prefixes", pre), pre)) or zhSegment("affixes", pre)
    local zb = zp and zhSegment("items", base)
    local zs = zb and ((suf ~= "" and zhById("affixes", affixModId(item, "suffixes", suf), suf)) or zhSegment("affixes", suf))
    if not (zp and zb and zs) then return nil end
    return lead .. zp .. (pre ~= "" and preRaw:match("(%s*)$") or "") .. zb .. (suf ~= "" and sufRaw:match("^(%s*)") or "") .. zs
end

local function statIdsOf(kind, id)
    if id == nil then return nil end
    local ok, v = pcall(PobToolsTranslateId, kind == "mod" and "mod_stats" or "passive_stats", id)
    return (ok and type(v) == "string" and v ~= "") and v or nil
end

local function zhStatRow(row, ctx, ids)
    if type(row) ~= "string" or row == "" or not ids then return nil end
    local ok, zh = pcall(PobToolsTranslateStatRow, row, ctx, ids)
    return (ok and type(zh) == "string" and zh ~= "" and zh ~= row) and zh or nil
end

local modIdCache = setmetatable({}, { __mode = "k" })
local function modIdOf(mod)
    local mods = type(data) == "table" and data.itemMods or nil
    if type(mod) ~= "table" or type(mods) ~= "table" then return nil end
    local idx = modIdCache[mods]
    if not idx then
        idx = setmetatable({}, { __mode = "k" })
        for _, t in pairs(mods) do
            if type(t) == "table" then
                for k, m in pairs(t) do
                    if type(k) == "string" and type(m) == "table" and idx[m] == nil then idx[m] = k end
                end
            end
        end
        modIdCache[mods] = idx
    end
    return idx[mod]
end

local function statIdsOfMods(modIds)
    local seen, out = {}, {}
    for _, id in ipairs(modIds) do
        for s in (statIdsOf("mod", id) or ""):gmatch("%S+") do
            if not seen[s] then seen[s] = true; out[#out + 1] = s end
        end
    end
    if #out == 0 then return nil end
    table.sort(out)
    return table.concat(out, " ")
end

local GAME = PobToolsGame()
local gameRules = {}
if GAME == "poe2" then
    function gameRules.headedRow(label)
        local head, gap, colour, body, tail = label:match("^([^%[]-)( +)(%^%d)%[(.*)%](.*)$")
        if not head then head, gap, body, tail = label:match("^([^%[]-)( +)%[(.*)%](.*)$"); colour = "" end
        if not head or body == "" or head:find("%s$") then return nil end
        local words, rest = {}, tail
        while rest ~= "" do
            local w, r = rest:match("^ %(([^()]*)%)(.*)$")
            if not w then return nil end
            words[#words + 1] = w; rest = r
        end
        return { head = head, gap = gap, colour = colour, body = body, words = words }
    end
    function gameRules.headedRowZh(p, v, modId)
        local ids = modId and statIdsOf("mod", modId) or nil
        if not ids then return nil end
        local hz = ""
        if p.head ~= "" then
            hz = (type(v.essence) == "table" or type(v.emotion) == "table") and zhRaw(p.head) or zhByIdOnly("affixes", modId, p.head)
            if type(hz) ~= "string" or hz == "" or hz == p.head then return nil end
        end
        local bz = zhStatRow(p.body, "item", ids)
        if not bz then return nil end
        local out = { hz, p.gap, p.colour, "[", bz, "]" }
        for _, w in ipairs(p.words) do
            local wz = w ~= "" and zhRaw(w) or ""
            if w ~= "" and (type(wz) ~= "string" or wz == "" or wz == w) then return nil end
            out[#out + 1] = " (" .. wz .. ")"
        end
        return table.concat(out)
    end
    local uniqueRadius
    function gameRules.itemParsed(item)
        if item.type ~= "Jewel" or item.jewelRadiusIndex or item.rarity ~= "UNIQUE" or not item.title or not item.baseName then return end
        if not uniqueRadius then
            uniqueRadius = {}
            for _, list in pairs(data and data.uniques or {}) do
                for _, raw in pairs(list) do
                    if type(raw) == "string" then
                        local t, b = raw:match("^%s*([^\r\n]-)%s*\r?\n%s*([^\r\n]-)%s*\r?\n")
                        local label
                        for l in (raw .. "\n"):gmatch("\nRadius: ([%a ]-)%s*\r?\n") do label = (label == nil or label == l) and l or false end
                        if t and b and label ~= nil then uniqueRadius[t .. "\0" .. b] = label end
                    end
                end
            end
        end
        local label = uniqueRadius[item.title .. "\0" .. item.baseName]
        if not label or label == "Variable" then return end
        for index, info in ipairs(data.jewelRadius or {}) do
            if info.label == label then item.jewelRadiusIndex = index; item.jewelRadiusLabel = label; return end
        end
    end
end

local function affixRowZh(v)
    if type(v) ~= "table" or type(v.label) ~= "string" or type(v.modList) ~= "table" then return nil end
    local p = gameRules.headedRow and gameRules.headedRow(v.label) or nil
    if p then
        local id = v.modId or (#v.modList == 1 and v.modList[1]) or nil
        return id and gameRules.headedRowZh(p, v, id) or nil
    end
    return zhStatRow(v.label, "item", statIdsOfMods(v.modList))
end

local function modRowZh(v)
    if type(v) ~= "table" or type(v.label) ~= "string" or type(v.mod) ~= "table" then return nil end
    local id = modIdOf(v.mod)
    if not id then return nil end
    local p = gameRules.headedRow and gameRules.headedRow(v.label) or nil
    return p and gameRules.headedRowZh(p, v, id) or zhStatRow(v.label, "item", statIdsOf("mod", id))
end

local function joinLines(s)
    return (s:gsub("([^\n]?)\n+([^\n]?)", function(a, b)
        return (a:match("[%w%%%+%-]") or b:match("[%w%%%+%-]")) and (a .. " " .. b) or (a .. b)
    end))
end

local rowZhCache = setmetatable({}, { __mode = "k" })
local function rowZhOf(ctl, v)
    local f = rawget(ctl, "_ptRowZh")
    if type(f) ~= "function" or type(v) ~= "table" then return nil end
    local hit = rowZhCache[v]
    if hit == nil then
        local ok, zh = pcall(f, v)
        hit = ok and type(zh) == "string" and zh ~= "" and zh or false
        if hit and hit:find("\n", 1, true) then hit = joinLines(hit) end
        rowZhCache[v] = hit
    end
    return hit or nil
end

local ROW_CONFLICT = {}
function M.rowMapOf(ctl, list)
    if type(list) ~= "table" then return {} end
    local c = rawget(ctl, "_ptRowMap")
    local n = #list
    if c and c.list == list and c.n == n then
        local rows, i = c.rows, 1
        while i <= n and rows[i] == list[i] do i = i + 1 end
        if i > n then return c.map end
    end
    local map, rows = {}, {}
    for i = 1, n do
        local v = list[i]
        rows[i] = v
        if type(v) == "table" and type(v.label) == "string" then
            local zh = rowZhOf(ctl, v) or false
            local had = map[v.label]
            if had == nil then map[v.label] = zh elseif had ~= zh then map[v.label] = ROW_CONFLICT end
        end
    end
    for k, z in pairs(map) do if type(z) ~= "string" then map[k] = nil end end
    rawset(ctl, "_ptRowMap", { list = list, n = n, rows = rows, map = map })
    return map
end

local activeRowOverride = nil
local function setRowOverride(map)
    activeRowOverride = map
    PobToolsSetDrawOverride(map)
end

function M.withRowOverride(self, full, orig, ...)
    if type(rawget(self, "_ptRowZh")) ~= "function" or not translateOn() then return orig(self, ...) end
    local map = M.rowMapOf(self, self.list)
    if not full then
        local sel = type(self.list) == "table" and self.list[self.selIndex] or nil
        local label = type(sel) == "table" and sel.label or nil
        local zh = type(label) == "string" and map[label] or nil
        map = zh and { [label] = zh } or {}
    end
    if next(map) == nil then return orig(self, ...) end
    local prev = activeRowOverride
    local ownTip = rawget(self, "DrawTooltip")
    local tipFn = self.DrawTooltip
    if type(tipFn) == "function" then
        rawset(self, "DrawTooltip", function(...)
            local cur = activeRowOverride
            setRowOverride(nil)
            local okT, a, b, c = pcall(tipFn, ...)
            setRowOverride(cur)
            if not okT then error(a, 0) end
            return a, b, c
        end)
    end
    setRowOverride(map)
    local ok, a, b, c = pcall(orig, self, ...)
    setRowOverride(prev)
    rawset(self, "DrawTooltip", ownTip)
    if not ok then error(a, 0) end
    return a, b, c
end

function M.withNodeTooltip(node, fn, ...)
    local prev, prevPairs = nodeTipActive, nodeSdPairs
    local pok, pairsMap = pcall(buildSdPairs, node)
    nodeTipActive = true
    nodeSdPairs = pok and pairsMap or nil
    local ok, a, b, c = pcall(fn, ...)
    nodeTipActive, nodeSdPairs = prev, prevPairs
    if not ok then error(a, 0) end
    return a, b, c
end

local effectZhCache = setmetatable({}, { __mode = "k" })
local function effectZh(tbl, id, en)
    local hit = effectZhCache[tbl]
    if hit == nil then hit = zhByIdOnly("gem_names", id, en) or false; effectZhCache[tbl] = hit end
    return hit or nil
end

local function socketGroupNameMap(groups)
    if not translateOn() then return nil end
    local map, bad = {}, {}
    local function add(en, zh)
        if type(en) ~= "string" or not zh or bad[en] then return end
        if map[en] == nil then map[en] = zh elseif map[en] ~= zh then map[en] = nil; bad[en] = true end
    end
    for _, g in ipairs(type(groups) == "table" and groups or {}) do
        for _, gem in ipairs(type(g) == "table" and type(g.gemList) == "table" and g.gemList or {}) do
            local gd = type(gem) == "table" and gem.gemData or nil
            local ge = type(gem) == "table" and (gem.grantedEffect or (type(gd) == "table" and gd.grantedEffect)) or nil
            if type(gd) == "table" and type(gd.name) == "string" then
                add(gd.name, effectZh(gd, gd.grantedEffectId or (type(ge) == "table" and ge.id) or nil, gd.name))
            end
            if type(ge) == "table" and ge.id ~= nil and type(ge.name) == "string" then
                add(ge.name, effectZh(ge, ge.id, ge.name))
            end
        end
    end
    return map
end

local function withDrawMap(map, fn, ...)
    if type(map) ~= "table" or next(map) == nil or not translateOn() then return fn(...) end
    local prev = activeRowOverride
    setRowOverride(map)
    local ok, a, b, c = pcall(fn, ...)
    setRowOverride(prev)
    if not ok then error(a, 0) end
    return a, b, c
end

local function originalSdLines(node, tree)
    local nodes = type(tree) == "table" and tree.nodes or nil
    local orig = type(nodes) == "table" and node.id ~= nil and nodes[node.id] or nil
    if type(orig) ~= "table" or orig == node then
        local mt = getmetatable(node)
        local base = type(mt) == "table" and rawget(mt, "__index") or nil
        orig = type(base) == "table" and base ~= node and base or nil
    end
    local sd = orig and rawget(orig, "sd")
    if type(sd) ~= "table" then return nil end
    local set = {}
    for _, line in ipairs(sd) do if type(line) == "string" then set[trim(line)] = true end end
    return set
end

local renamedItems = setmetatable({}, { __mode = "k" })
local function popupDnById(tree, source)
    local map = {}
    local group = type(tree) == "table" and tree[source] or nil
    for key, node in pairs(type(group) == "table" and type(group.nodes) == "table" and group.nodes or {}) do
        if type(node) == "table" and type(node.dn) == "string" then
            if source == "tattoo" then map[key] = node.dn elseif node.id ~= nil then map[node.id] = node.dn end
        end
    end
    for _, add in pairs(source == "legion" and type(group) == "table" and type(group.additions) == "table" and group.additions or {}) do
        if type(add) == "table" and add.id ~= nil and type(add.dn) == "string" and map[add.id] == nil then map[add.id] = add.dn end
    end
    return map
end

local function setSearchFilter(v, source, dnById, tree, dnBefore)
    local parts = { v.label }
    local s = v.label:find(LABEL_PAD, 1, true)
    local dnEn = (type(dnBefore) == "string" and dnBefore ~= "" and not hasCJK(dnBefore) and dnBefore)
        or (v.id ~= nil and dnById and dnById[v.id]) or nil
    if not dnEn then
        local namePart = s and v.label:sub(1, s - 1) or v.label
        if not hasCJK(namePart) then dnEn = namePart end
    end
    if dnEn then parts[#parts + 1] = dnEn end
    if type(v.descriptions) == "table" then
        local span = statIdSpan(tree, source == "legion" and "legion" or "tattoo", v.id)
        local zhs = {}
        for _, line in ipairs(v.descriptions) do
            if type(line) == "string" and line ~= "" then
                parts[#parts + 1] = line
                local zh = zhByStatIds(line, span) or zhGlobal(line)
                if zh then zhs[#zhs + 1] = zh end
            end
        end
        for _, z in ipairs(zhs) do parts[#parts + 1] = z end
    end
    v.searchFilter = (table.concat(parts, " "):gsub("\n", " "))
end

local function renameListLabels(list, source, dnById, tree)
    for _, v in ipairs(type(list) == "table" and list or {}) do
        if type(v) == "table" and not renamedItems[v] and type(v.label) == "string" then
            renamedItems[v] = true
            local s = v.label:find(LABEL_PAD, 1, true)
            local dn = (v.id ~= nil and dnById and dnById[v.id]) or (s and v.label:sub(1, s - 1) or v.label)
            local zh = zhInSource(source, dn)
            if zh then v.label = zh .. (s and v.label:sub(s) or "") end
            pcall(setSearchFilter, v, source, dnById, tree, dn)
        end
    end
end

function PobToolsTattooLabelSd(node)
    local ok, joined = pcall(function()
        local sd = type(node) == "table" and node.sd or nil
        if type(sd) ~= "table" then return nil end
        local lines = {}
        for i, s in ipairs(sd) do lines[i] = type(s) == "string" and s or "" end
        local groups = nil
        if #lines >= 2 then
            local okG, g = pcall(PobToolsTranslateLines, lines, "passive")
            if okG and type(g) == "table" then groups = g end
        end
        local ids = {}
        for id in pairs(type(node.stats) == "table" and node.stats or {}) do
            if type(id) == "string" then ids[#ids + 1] = id end
        end
        table.sort(ids)
        local idStr = #ids > 0 and table.concat(ids, " ") or nil
        local out = ""
        for i, line in ipairs(lines) do
            local zh = groups and groups[i]
            if zh == nil then zh = (idStr and zhByStat(line, "passive", idStr)) or zhGlobal(line) or line end
            if zh:find("\n", 1, true) then zh = joinLines(zh) end
            if zh ~= "" then
                if out ~= "" and not CJK_SEP_END[out:sub(-3)] then out = out .. "," end
                out = out .. zh
            end
        end
        return out
    end)
    return (ok and type(joined) == "string") and { joined } or nil
end

local tattooGroupCache = setmetatable({}, { __mode = "k" })
local labelSeq = setmetatable({}, { __mode = "k" })
local labelPrev = nil

local function tattooGroups(tree)
    local nodes = type(tree) == "table" and type(tree.tattoo) == "table" and tree.tattoo.nodes or nil
    if type(nodes) ~= "table" or not translateOn() then return nil end
    local hit = tattooGroupCache[nodes]
    if hit ~= nil then return hit or nil end
    local map, plain, found, seq = {}, {}, false, {}
    for _, node in pairs(nodes) do
        local shown = type(node) == "table" and shownLines(node.sd) or nil
        local grouped, res = false, nil
        if shown and #shown >= 2 then grouped, res = addGroups(map, plain, shown, "passive") end
        if grouped then found = true end
        if res then
            for i = 1, #shown do
                if type(res[i]) == "string" then
                    local k = (shown[i - 1] or "") .. "\1" .. shown[i]
                    if seq[k] == nil then seq[k] = res[i] elseif seq[k] ~= res[i] then seq[k] = false end
                end
            end
        end
    end
    if found then labelSeq[map] = seq end
    tattooGroupCache[nodes] = found and map or false
    return found and map or nil
end

local function withLabelGroups(tree, key, fn, ...)
    local prev, prevLine, prevIds = labelGroups, labelPrev, labelStatIds
    local okG, g = pcall(tattooGroups, tree)
    labelGroups = okG and g or nil
    labelStatIds = statIdSpan(tree, "tattoo", key)
    labelPrev = nil
    local ok, a, b, c = pcall(fn, ...)
    labelGroups, labelPrev, labelStatIds = prev, prevLine, prevIds
    if not ok then error(a, 0) end
    return a, b, c
end

local function wrapPopupList(controlName, source, tree)
    local popup = type(main) == "table" and type(main.popups) == "table" and main.popups[1] or nil
    local ctl = type(popup) == "table" and type(popup.controls) == "table" and popup.controls[controlName] or nil
    if type(ctl) ~= "table" or rawget(ctl, "_ptRenameDraw") then return end
    local origDraw = ctl.Draw
    if type(origDraw) ~= "function" then return end
    ctl._ptRenameDraw = true
    local dnById = popupDnById(tree, source)
    ctl._ptPrepareList = function(list) renameListLabels(list, source, dnById, tree) end
    ctl.Draw = function(self, ...)
        pcall(renameListLabels, self.list, source, dnById, tree)
        return origDraw(self, ...)
    end
end

local function wrapTattooPopup(tree)
    local popup = type(main) == "table" and type(main.popups) == "table" and main.popups[1] or nil
    local ctl = type(popup) == "table" and type(popup.controls) == "table" and popup.controls.modSelect or nil
    if type(ctl) ~= "table" or rawget(ctl, "_ptGroupWrap") then return end
    ctl._ptGroupWrap = true
    local origSel = ctl.selFunc
    if type(origSel) == "function" then
        ctl.selFunc = function(...)
            local _, value = ...
            return withLabelGroups(tree, type(value) == "table" and value.id or nil, origSel, ...)
        end
    end
    local origTip = ctl.tooltipFunc
    if type(origTip) == "function" then
        ctl.tooltipFunc = function(tooltip, mode, index, value, ...)
            local prev = lineGroups
            local okG, g = pcall(function() return type(value) == "table" and buildGroupMap("passive", value.descriptions) or nil end)
            lineGroups = okG and g or nil
            local ok, a, b, c = pcall(origTip, tooltip, mode, index, value, ...)
            lineGroups = prev
            if not ok then error(a, 0) end
            return a, b, c
        end
    end
end

local function wrapStatIdTip(controlName, which, tree)
    local popup = type(main) == "table" and type(main.popups) == "table" and main.popups[1] or nil
    local ctl = type(popup) == "table" and type(popup.controls) == "table" and popup.controls[controlName] or nil
    if type(ctl) ~= "table" or rawget(ctl, "_ptStatIdTip") then return end
    local origTip = ctl.tooltipFunc
    if type(origTip) ~= "function" then return end
    ctl._ptStatIdTip = true
    ctl.tooltipFunc = function(tooltip, mode, index, value, ...)
        local prev = popupStatIds
        popupStatIds = statIdSpan(tree, which, type(value) == "table" and value.id or nil)
        local ok, a, b, c = pcall(origTip, tooltip, mode, index, value, ...)
        popupStatIds = prev
        if not ok then error(a, 0) end
        return a, b, c
    end
end

function M.register(PATCHES, wrapConstructor, wrapDrawWithSource)
    PATCHES["SkillListControl"] = function(class)
        if not wrapDrawWithSource(class, "gems") then error("SkillListControl missing Draw") end
        local orig = class.Draw
        class.Draw = function(self, ...)
            local ok, map = pcall(socketGroupNameMap, type(self) == "table" and self.list or nil)
            return withDrawMap(ok and map or nil, orig, self, ...)
        end
    end

    PATCHES["PassiveTreeView"] = function(class)
        local origTip = class.AddNodeTooltip
        if type(origTip) == "function" then
            class.AddNodeTooltip = function(self, ...)
                local prev, prevPairs, prevIds = nodeTipActive, nodeSdPairs, nodeStatIds
                local _, node, build = ...
                local pok, pairsMap = pcall(buildSdPairs, node)
                nodeTipActive, nodeSdPairs = true, pok and pairsMap or nil
                local spec = type(build) == "table" and build.spec or nil
                local span = type(node) == "table" and node.conqueredBy and type(spec) == "table" and statIdSpan(spec.tree, "legion") or nil
                if span then
                    local okO, orig = pcall(originalSdLines, node, spec.tree)
                    span.skip = okO and orig or nil
                    if not span.skip then span = nil end
                end
                nodeStatIds = span
                local ok, a, b, c = pcall(origTip, self, ...)
                nodeTipActive, nodeSdPairs, nodeStatIds = prev, prevPairs, prevIds
                if not ok then error(a, 0) end
                return a, b, c
            end
        end
        local origName = class.AddNodeName
        if type(origName) == "function" then
            class.AddNodeName = function(self, tooltip, node, ...)
                local prevCtx = nodeCtx
                nodeCtx = type(node) == "table" and { node = node, build = (...) } or nil
                local ok, a, b, c = pcall(origName, self, tooltip, node, ...)
                nodeCtx = prevCtx
                if not ok then error(a, 0) end
                return a, b, c
            end
        end
        local origSearch = class.DoesNodeMatchSearchParams
        if origSearch then
            class.DoesNodeMatchSearchParams = function(self, ...)
                local n = select("#", ...)
                local node = n > 0 and select(n, ...) or nil
                local s = self.searchStr
                if node and hasCJK(s) then
                    local q = s:lower()
                    if node.dn then
                        local dn = zhRaw(node.dn)
                        if dn and dn:lower():find(q, 1, true) then return true end
                    end
                    for _, line in ipairs(node.sd or {}) do
                        local t = zhRaw(line)
                        if t and t:lower():find(q, 1, true) then return true end
                    end
                    return false
                end
                return origSearch(self, ...)
            end
        end
    end

    PATCHES["PassiveMasteryControl"] = function(class)
        local orig = class.Draw
        if type(orig) ~= "function" then error("PassiveMasteryControl missing Draw") end
        class.Draw = function(self, ...) return withSlashCtx("passive", orig, self, ...) end
    end

    PATCHES["TreeTab"] = function(class)
        local origMastery = class.OpenMasteryPopup
        if type(origMastery) == "function" then
            class.OpenMasteryPopup = function(self, ...) return withSlashCtx("passive", origMastery, self, ...) end
        end
        for method, spec in pairs({ ModifyNodePopup = { "modSelect", "tattoo" }, FindTimelessJewel = { "nodeSelect", "legion" } }) do
            local orig = class[method]
            if type(orig) == "function" then
                class[method] = function(self, ...)
                    local build = type(self) == "table" and self.build or nil
                    local tree = type(build) == "table" and type(build.spec) == "table" and build.spec.tree or nil
                    local a, b, c = (method == "ModifyNodePopup") and withLabelGroups(tree, nil, orig, self, ...) or orig(self, ...)
                    pcall(wrapPopupList, spec[1], spec[2], tree)
                    pcall(wrapStatIdTip, spec[1], spec[2], tree)
                    if method == "ModifyNodePopup" then pcall(wrapTattooPopup, tree) end
                    return a, b, c
                end
            end
        end
    end

    local ATTR_REQ = { Str = true, Strength = true, Dex = true, Dexterity = true, Int = true, Intelligence = true }
    PATCHES["Item"] = function(class)
        local orig = class.ParseRaw
        if not orig then error("Item missing ParseRaw") end
        class.ParseRaw = function(self, raw, ...)
            if type(raw) == "string" and raw:find("Requirements:", 1, true) then
                local out, seenBlock = {}, false
                for line in (raw .. "\n"):gmatch("([^\n]*)\n") do
                    local trimmed = trim(line)
                    if trimmed == "Requirements:" then
                        seenBlock = true; t_insert(out, line)
                    elseif not (seenBlock and ATTR_REQ[(trimmed:match("^(%a+):%s*%d+"))]) then
                        t_insert(out, line)
                    end
                end
                raw = table.concat(out, "\n")
            end
            local r1, r2, r3 = orig(self, raw, ...)
            if gameRules.itemParsed then gameRules.itemParsed(self) end
            return r1, r2, r3
        end
    end

    local function tierLines(minMod, maxMod)
        if type(minMod) ~= "table" or type(maxMod) ~= "table" then return nil end
        local out = {}
        for l, line in ipairs(minMod) do
            local maxRaw = maxMod[l]
            if type(line) ~= "string" or type(maxRaw) ~= "string" then return nil end
            local minLine = line:gsub("%((%d[%d%.]*)%-(%d[%d%.]*)%)", "%1")
            local maxLine = maxRaw:gsub("%((%d[%d%.]*)%-(%d[%d%.]*)%)", "%2")
            if maxLine == maxRaw then
                out[#out + 1] = maxLine
            else
                local start = 1
                out[#out + 1] = (minLine:gsub("%d[%d%.]*", function(min)
                    local s, e, max = maxLine:find("(%d[%d%.]*)", start)
                    if not s then return min end
                    start = e + 1
                    return (min == max) and min or ("(" .. min .. "-" .. max .. ")")
                end))
            end
        end
        return out
    end

    local function affixDropGroups(item, mode, index, value)
        local modList = type(value) == "table" and value.modList or nil
        local affixes = type(item) == "table" and item.affixes or nil
        if type(modList) ~= "table" or type(affixes) ~= "table" then return nil end
        if value.modId or #modList == 1 then return buildGroupMap("item", affixes[value.modId or modList[1]]) end
        return buildGroupMap("item", tierLines(affixes[modList[1]], affixes[modList[#modList]]))
    end

    local function notableTipSpan(build, item, mode, index, value)
        local modList = type(value) == "table" and value.modList or nil
        local affixes = type(item) == "table" and item.affixes or nil
        if type(modList) ~= "table" or type(affixes) ~= "table" then return nil end
        local mod = affixes[value.modId or modList[1]]
        local first = type(mod) == "table" and mod[1] or nil
        local name = type(first) == "string" and first:match("1 Added Passive Skill is (.*)") or nil
        local spec = name and type(build) == "table" and build.spec or nil
        local map = type(spec) == "table" and type(spec.tree) == "table" and spec.tree.clusterNodeMap or nil
        local node = type(map) == "table" and map[name] or nil
        local ids = type(node) == "table" and statIdsOf("passive", node.id) or nil
        if not ids or type(node.sd) ~= "table" then return nil end
        local byLine = {}
        for _, line in ipairs(node.sd) do if type(line) == "string" and line ~= "" then byLine[statLineKey(line)] = ids end end
        return { byLine = byLine, ids = ids }
    end

    function M.markModPopupRows()
        local popup = type(main) == "table" and type(main.popups) == "table" and main.popups[1] or nil
        local controlsTbl = type(popup) == "table" and popup.controls or nil
        if type(controlsTbl) ~= "table" then return end
        local names = { "modSelect" }
        for i = 1, 10 do names[#names + 1] = "implicit" .. i end
        for _, n in ipairs(names) do
            if type(controlsTbl[n]) == "table" then rawset(controlsTbl[n], "_ptRowZh", modRowZh) end
        end
    end

    PATCHES["ItemsTab"] = function(class)
        local origTip = class.AddItemTooltip
        if type(origTip) == "function" then
            class.AddItemTooltip = function(self, tooltip, item, ...)
                local prevCtx = itemCtx
                itemCtx = type(item) == "table" and { item = item } or nil
                if itemCtx then
                    local _, dbMode = ...
                    local pok, modPairs = pcall(buildItemModPairs, item, dbMode)
                    itemCtx.modPairs = pok and modPairs or nil
                    local fok, flavour = pcall(buildFlavourGroups, item)
                    itemCtx.flavourGroups = fok and flavour or nil
                end
                local ok, a, b, c = pcall(origTip, self, tooltip, item, ...)
                itemCtx = prevCtx
                if not ok then error(a, 0) end
                return a, b, c
            end
            if type(PobToolsItemTitle) == "function" then
                local origTitle = PobToolsItemTitle
                PobToolsItemTitle = function(s, ...)
                    local ctx = itemCtx
                    if ctx and not ctx.titleDone and s == ctx.item.title then
                        ctx.titleDone = true
                        if UNIQUE_RARITY[ctx.item.rarity] then return withSource("uniques", origTitle, s, ...) end
                    end
                    return origTitle(s, ...)
                end
            end
        end
        for _, method in ipairs({ "CorruptDisplayItem", "AddCustomModifierToDisplayItem" }) do
            local origM = class[method]
            if type(origM) == "function" then
                class[method] = function(self, ...)
                    local a, b, c = origM(self, ...)
                    pcall(M.markModPopupRows)
                    return a, b, c
                end
            end
        end
        local origUpdate, origDraw = class.UpdateDisplayItemTooltip, class.Draw
        if type(origUpdate) == "function" and type(origDraw) == "function" then
            class.UpdateDisplayItemTooltip = function(self, ...)
                rawset(self, "_ptPreviewTranslate", translateOn())
                return origUpdate(self, ...)
            end
            class.Draw = function(self, ...)
                local built = rawget(self, "_ptPreviewTranslate")
                if self.displayItem and built ~= nil and built ~= translateOn() then
                    pcall(self.UpdateDisplayItemTooltip, self)
                end
                return origDraw(self, ...)
            end
        end
        if not wrapConstructor(class, "ItemsTab", function(self)
            local function wrapAffixTip(ctl, idOf, groupsOf, spanOf)
                local orig = type(ctl) == "table" and ctl.tooltipFunc or nil
                if type(orig) ~= "function" then return end
                ctl.tooltipFunc = function(tooltip, ...)
                    local prev, prevGroups, prevIds = affixTipCtx, lineGroups, popupStatIds
                    local okId, id = pcall(idOf, ...)
                    local item = self.displayItem
                    local mods = okId and id and type(item) == "table" and item.affixes or nil
                    local mod = type(mods) == "table" and mods[id] or nil
                    affixTipCtx = type(mod) == "table" and { id = id, mod = mod } or nil
                    if groupsOf then local okG, g = pcall(groupsOf, item, ...); lineGroups = okG and g or nil end
                    if spanOf then local okS, span = pcall(spanOf, item, ...); if okS and span then popupStatIds = span end end
                    local ok2, a, b, c = pcall(orig, tooltip, ...)
                    affixTipCtx, lineGroups, popupStatIds = prev, prevGroups, prevIds
                    if not ok2 then error(a, 0) end
                    return a, b, c
                end
            end
            local i = 1
            while type(self.controls) == "table" and self.controls["displayItemAffix" .. i] do
                local drop = self.controls["displayItemAffix" .. i]
                if type(drop) == "table" then rawset(drop, "_ptRowZh", affixRowZh) end
                wrapAffixTip(drop, function(mode, index, value)
                    local modList = type(value) == "table" and value.modList
                    return type(modList) == "table" and (value.modId or (#modList == 1 and modList[1])) or nil
                end, affixDropGroups, function(item, ...) return notableTipSpan(self.build, item, ...) end)
                wrapAffixTip(self.controls["displayItemAffixRange" .. i], function()
                    local sel = drop.list and drop.list[drop.selIndex]
                    local modList = type(sel) == "table" and sel.modList
                    return type(modList) == "table" and #modList == 1 and modList[1] or nil
                end)
                i = i + 1
            end
            for r = 1, 6 do
                local drop = self.controls and self.controls["displayItemRune" .. r]
                if drop and type(drop.selFunc) == "function" then
                    local orig = drop.selFunc
                    drop.selFunc = function(...)
                        orig(...)
                        if self.displayItem and self.displayItem.crafted and self.UpdateAffixControls then self:UpdateAffixControls() end
                    end
                end
            end
        end) then error("ItemsTab missing constructor") end
    end
    local function translateGemLine(text)
        local ctx = gemCtx
        if not ctx then return nil end
        local lead, rest = splitLeadColour(text)
        local body, noteTail = splitNoteTail(rest)
        local core = trim(body)
        if core == "" then return nil end
        if ctx.names[core] then
            local nid = ctx.names[core]
            local zh = nid ~= true and zhByIdOnly("gem_names", nid, core) or nil
            return zh and (lead .. zh .. noteTail) or nil
        end
        local grouped = pairLookup(ctx.groups, text)
        if grouped then return grouped end
        local id = ctx.desc[core]
        if id ~= nil then
            local zh = zhById("gems_desc", id, core)
            if zh then return lead .. zh end
            local whole = withSource("gems", PobToolsTranslateDisplay, text)
            if whole then return whole end
            if text:find("\n", 1, true) then
                local parts, changed = {}, false
                for line in (text .. "\n"):gmatch("([^\n]*)\n") do
                    local z = line ~= "" and withSource("gems", PobToolsTranslateDisplay, line) or nil
                    if z then changed = true end
                    parts[#parts + 1] = z or line
                end
                if changed then return table.concat(parts, "\n") end
            end
            return text
        end
        local scope = ctx.statScopes[core]
        local zh = zhByStat(lead .. body, scope and ("gem:" .. scope) or "gem", ctx.statIds[core])
        return zh and (zh .. noteTail) or nil
    end

    local function translateAllocatesLine(text)
        local lead, rest = splitLeadColour(text)
        local name = rest:match("^Allocates (.+)$")
        if not name then return nil end
        local zh = zhInSource("anoint", trim(name))
        if not zh then return nil end
        return lead .. (PobToolsTranslateDisplay("Allocates") or "Allocates") .. " " .. zh
    end

    local function tooltipLineSource(text, a4)
        if type(a4) == "table" and type(a4.line) == "string" then return "modline" end
        local ctx = itemCtx
        if not ctx then return nil end
        local item = ctx.item
        local lead, rest = splitLeadColour(text)
        local core = trim(rest)
        if core == "" then return nil end
        local base = cleanBaseName(item)
        if type(item.title) == "string" then
            if not ctx.titleDone and core == item.title then
                ctx.titleDone = true
                return UNIQUE_RARITY[item.rarity] and "uniques" or nil, lead
            end
            if base and core == base then ctx.titleDone = true; return "items", lead end
            return nil, lead
        end
        if base and core == base then return "items", lead end
        local pre, suf = item.namePrefix, item.nameSuffix
        if base and type(pre) == "string" and type(suf) == "string"
            and (trim(pre) ~= "" or trim(suf) ~= "") and core == trim(pre .. base .. suf) then
            return "split", lead
        end
        return nil, lead
    end

    PATCHES["Tooltip"] = function(class)
        local orig = class.AddLine
        if not orig then error("Tooltip missing AddLine") end
        local function translateLine(text)
            local whole = PobToolsTranslateDisplay(text)
            if whole then return whole end
            if text:find("\n", 1, true) then
                local parts, changed = {}, false
                for line in (text .. "\n"):gmatch("([^\n]*)\n") do
                    local zh = line ~= "" and PobToolsTranslateDisplay(line) or nil
                    if zh then changed = true end
                    t_insert(parts, zh or line)
                end
                if changed then return table.concat(parts, "\n") end
            end
            return nil
        end
        local tooltipKeep = setmetatable({}, { __mode = "k" })
        local FLAVOUR_OWN_SEP = " ‖ "
        local function flavourOwnLine(line)
            local item = itemCtx and itemCtx.item
            if type(item) ~= "table" or not UNIQUE_RARITY[item.rarity] then return nil end
            local title = flavourTitle(item)
            if not title then return nil end
            local lead, body = splitLeadColour(line)
            local zh = PobToolsTranslateDisplay(title .. FLAVOUR_OWN_SEP .. trim(body))
            if type(zh) ~= "string" or zh:find("[A-Za-z]") or zh:find(FLAVOUR_OWN_SEP, 1, true) then return nil end
            return lead .. (zh:gsub("\n", "\n" .. lead))
        end
        local function flavourGroupLine(line)
            local z = itemCtx and pairLookup(itemCtx.flavourGroups, line)
            if type(z) ~= "string" then return nil end
            return not (z:gsub("%^x%x%x%x%x%x%x", ""):gsub("%^%d", "")):find("[A-Za-z]") and z or nil
        end
        local function paragraphTranslated(title, line)
            local list = type(data) == "table" and data.flavourText
            if type(list) ~= "table" then return false end
            local found = false
            for _, e in pairs(list) do
                if type(e) == "table" and e.name == title and type(e.text) == "table" then
                    for _, l in ipairs(e.text) do
                        if l == line then found = true end
                        local zh = l == "" and "" or PobToolsTranslateDisplay(l)
                        if not flavourGroupLine(l) and not flavourOwnLine(l) and not (type(zh) == "string" and not zh:find("[A-Za-z]")) then
                            return false
                        end
                    end
                end
            end
            return found
        end
        class.AddLine = function(self, size, text, font, a4, ...)
            if font == "FONTIN SC ITALIC" and type(text) == "string" and text ~= "" then
                local item = itemCtx and itemCtx.item
                if type(item) == "table" and UNIQUE_RARITY[item.rarity] then
                    local _, line = splitLeadColour(text)
                    if not paragraphTranslated(flavourTitle(item), line) then
                        local list = tooltipKeep[self] or {}; tooltipKeep[self] = list; list[#list + 1] = text
                        local before = type(self.lines) == "table" and #self.lines or nil
                        local r1, r2, r3 = orig(self, size, text, font, a4, ...)
                        if before and type(self.lines) == "table" then
                            for i = before + 1, #self.lines do
                                local l = self.lines[i]
                                if type(l) == "table" and l.text ~= text then list[#list + 1] = l.text end
                            end
                        end
                        return r1, r2, r3
                    end
                    local groupZh = flavourGroupLine(text) or flavourOwnLine(text)
                    if groupZh == "" then return end
                    if groupZh then return orig(self, size, groupZh, font, a4, ...) end
                end
            end
            local structural = type(text) == "string" and (text:find("Equipping", 1, true) or text:find("Removing", 1, true))
            if type(text) == "string" and text ~= "" and not structural and not hasCJK(text) then
                local src, lead = tooltipLineSource(text, a4)
                local zh, isNodeName = translateNodeNameLine(text)
                zh = zh or translateAffixLine(text)
                if not zh and not isNodeName then zh = translateAllocatesLine(text) end
                local statZh
                if not zh and not isNodeName then
                    if lineGroups then statZh = pairLookup(lineGroups, text) end
                    if not statZh and itemCtx and itemCtx.modPairs then statZh = pairLookup(itemCtx.modPairs, text) end
                    if not statZh and popupStatIds and src == nil and not itemCtx and not gemCtx then statZh = zhByStatIds(text, popupStatIds) end
                    if not statZh then
                        if gemCtx and not itemCtx then
                            statZh = translateGemLine(text)
                        elseif src == "modline" then
                            local l, rest = splitLeadColour(text)
                            local body, tail = splitNoteTail(rest)
                            statZh = zhByStat(l .. body, "item")
                            statZh = statZh and (statZh .. tail)
                        elseif src == nil and nodeTipActive and not itemCtx then
                            statZh = pairLookup(nodeSdPairs, text) or zhByStatIds(text, nodeStatIds)
                            if not statZh then
                                local l, rest = splitLeadColour(text)
                                local body, tail = splitNoteTail(rest)
                                statZh = zhByStat(l .. body, "passive")
                                statZh = statZh and (statZh .. tail)
                            end
                        end
                    end
                end
                if not zh then
                    if statZh then zh = statZh
                    elseif isNodeName then zh = withSource("passives", translateLine, text)
                    elseif src == "modline" then
                        zh = translateLine(text)
                        if not zh or not hasCJK(zh) then zh = withSource("stats", translateLine, text) or zh end
                    elseif src == "split" then zh = translateSplitTitle(lead, itemCtx.item) or translateLine(text)
                    elseif src then zh = withSource(src, translateLine, text)
                    else zh = translateLine(text) end
                end
                if zh then text = zh end
            end
            return orig(self, size, text, font, a4, ...)
        end
        local origDraw, origClear, origCheck = class.Draw, class.Clear, class.CheckForUpdate
        if type(origDraw) == "function" then class.Draw = function(self, ...) return controls.withKeepScope(tooltipKeep[self], origDraw, self, ...) end end
        if type(origClear) == "function" then class.Clear = function(self, ...) tooltipKeep[self] = nil; return origClear(self, ...) end end
        if origCheck then
            class.CheckForUpdate = function(self, ...)
                local doUpdate = origCheck(self, ...)
                local cur = translateOn()
                local params = self.updateParams
                if params and params.pobToolsTranslate ~= cur then
                    params.pobToolsTranslate = cur
                    if not doUpdate then self:Clear(); return true end
                end
                return doUpdate
            end
        end
    end
    PATCHES["CalcBreakdownControl"] = function(class)
        local origDraw = class.DrawBreakdownTable
        if type(class.AddModSection) ~= "function" or type(class.AddBreakdownSection) ~= "function" or type(origDraw) ~= "function" then
            error("CalcBreakdownControl missing methods")
        end
        local function skillZh(id, en, build)
            local skill = build and build.data and build.data.skills and build.data.skills[id]
            local gems = GAME == "poe2" or (type(skill) == "table" and skill.support)
            return zhByIdOnly("gem_names", id, en) or zhInSource(gems and "gems" or "gem_names", en)
        end
        local function nameRows(section, build)
            for _, row in ipairs(section.rowList or {}) do
                local source = type(row.mod) == "table" and row.mod.source
                local key = type(source) == "string" and source:match("^Tree:([%w_]+)")
                local skillId = type(source) == "string" and source:match("^Skill:(.+)")
                if skillId and type(row.sourceName) == "string" then
                    local en = row._ptSourceName or row.sourceName; row._ptSourceName = en
                    row.sourceName = skillZh(skillId, en, build) or en
                elseif row.source == "Gem" and type(row.sourceName) == "string" then
                    local en = row._ptSourceName or row.sourceName; row._ptSourceName = en
                    local lead, name, tail = en:match("^(%^x%x%x%x%x%x%x)(.-)( %^7%d+/%d+)$")
                    local zh = name and controls.toLocalizedGemName(name)
                    row.sourceName = zh and (lead .. zh .. tail) or en
                elseif key and type(row.sourceName) == "string" then
                    local node = row.sourceNameNode
                    local en = row._ptSourceName or row.sourceName; row._ptSourceName = en
                    row.sourceName = (type(node) == "table") and (nodeNameZh(node, en, build) or en)
                        or (zhReplaced("tattoo", en) or zhReplaced("legion", en) or en)
                end
            end
        end
        for _, name in ipairs({ "AddModSection", "AddBreakdownSection" }) do
            local origAdd = class[name]
            class[name] = function(self, ...)
                local a, b, c = origAdd(self, ...)
                for _, section in ipairs(self.sectionList or {}) do nameRows(section, self.calcsTab and self.calcsTab.build) end
                return a, b, c
            end
        end
        class.DrawBreakdownTable = function(self, viewPort, x, y, section, ...)
            if type(section) == "table" then nameRows(section, self.calcsTab and self.calcsTab.build) end
            return origDraw(self, viewPort, x, y, section, ...)
        end
    end
end

local patchedGemMods = setmetatable({}, { __mode = "k" })
local describeWraps = setmetatable({}, { __mode = "k" })

local function wrapDescribeStats(dataTbl)
    if type(dataTbl) ~= "table" then return end
    local orig = rawget(dataTbl, "describeStats")
    if type(orig) ~= "function" or describeWraps[orig] then return end
    local wrapped = function(...)
        local r = { n = select("#", ...), orig(...) }
        local ctx = gemCtx
        if ctx and type(r[2]) == "table" then
            for line, id in pairs(r[2]) do
                if type(line) == "string" and type(id) == "string" then ctx.statIds[trim(line)] = id end
            end
        end
        local _, scope = ...
        if ctx and type(scope) == "string" and scope ~= "" and type(r[1]) == "table" then
            for _, line in ipairs(r[1]) do if type(line) == "string" then ctx.statScopes[trim(line)] = scope end end
        end
        return unpack(r, 1, r.n)
    end
    describeWraps[wrapped] = true
    dataTbl.describeStats = wrapped
end

function M.patchGemTooltipModule(mod)
    if type(mod) ~= "table" or patchedGemMods[mod] then return end
    local orig = rawget(mod, "AddGemTooltip")
    if type(orig) ~= "function" then return end
    patchedGemMods[mod] = true
    mod.AddGemTooltip = function(tooltip, build, gemInstance, ...)
        if type(build) == "table" then wrapDescribeStats(build.data) end
        wrapDescribeStats(data)
        local prev = gemCtx
        local ctx = { desc = {}, names = {}, statIds = {}, statScopes = {} }
        local gemData = type(gemInstance) == "table" and gemInstance.gemData or nil
        if type(gemData) == "table" then
            local function addName(k, id)
                k = trim(k)
                local had = ctx.names[k]
                if had == nil then ctx.names[k] = id or true elseif had ~= (id or true) then ctx.names[k] = true end
            end
            local primaryGe = gemData.grantedEffect
            if type(gemData.name) == "string" then
                addName(gemData.name, gemData.grantedEffectId or (type(primaryGe) == "table" and primaryGe.id) or nil)
            end
            local function addEff(eff)
                if type(eff) ~= "table" then return end
                if type(eff.name) == "string" then addName(eff.name, eff.id) end
                if type(eff.description) == "string" and eff.description ~= "" and eff.id ~= nil and ctx.desc[trim(eff.description)] == nil then
                    ctx.desc[trim(eff.description)] = eff.id
                end
            end
            addEff(gemData.grantedEffect)
            addEff(gemData.secondaryGrantedEffect)
            for _, e in ipairs(type(gemData.additionalGrantedEffects) == "table" and gemData.additionalGrantedEffects or {}) do addEff(e) end
            if type(primaryGe) == "table" and type(primaryGe.flavourText) == "table" then
                local ok, groups = pcall(buildGroupMap, "gem", primaryGe.flavourText)
                ctx.groups = ok and groups or nil
            end
        end
        gemCtx = ctx
        local ok, a, b, c = pcall(orig, tooltip, build, gemInstance, ...)
        gemCtx = prev
        if not ok then error(a, 0) end
        return a, b, c
    end
end

function M.patchGlobals()
    if type(main) == "table" and type(main.WrapString) == "function" and not main._i18nWrapHooked then
        main._i18nWrapHooked = true
        local orig = main.WrapString
        main.WrapString = function(self, str, ...)
            local height, width = ...
            if (labelGroups or labelStatIds) and type(str) == "string" then
                local lead, rest = splitLeadColour(str)
                local body, tail = splitNoteTail(rest)
                local line = trim(body)
                local seq = labelGroups and labelSeq[labelGroups]
                local z = seq and seq[(labelPrev or "") .. "\1" .. line]
                if z then
                    if z ~= "" then z = lead .. (z:gsub("\n", "\n" .. lead)) .. tail end
                else
                    z = pairLookup(labelGroups, str)
                end
                if not z then z = zhByStatIds(str, labelStatIds) end
                labelPrev = line
                if z then str = z end
            end
            if type(str) == "string" and type(height) == "number" and type(width) == "number" then
                local shown = PobToolsTranslateDisplay(str) or str
                if type(shown) == "string" and shown:find("[\227-\233\239][\128-\191][\128-\191]") then
                    local pieces = orig(self, "", ...)
                    if type(pieces) == "table" then
                        for k = #pieces, 1, -1 do pieces[k] = nil end
                        return utils.wrapCJK(pieces, shown, height, width)
                    end
                end
            end
            return orig(self, str, ...)
        end
    end

    if type(main) == "table" and type(main.modes) == "table" and type(main.modes.BUILD) == "table" and not main._i18nAscHooked then
        local build = main.modes.BUILD
        if type(build.Init) == "function" then
            main._i18nAscHooked = true
            local function mark(self)
                local c = type(self) == "table" and type(self.controls) == "table" and self.controls.ascendDrop or nil
                if type(c) == "table" then
                    rawset(c, "_ptRowZh", function(v)
                        if type(v) ~= "table" or v.ascendClassId == nil or type(v.label) ~= "string" then return nil end
                        local spec = type(self) == "table" and self.spec or nil
                        local tree = type(spec) == "table" and spec.tree or nil
                        local cls = type(tree) == "table" and type(tree.classes) == "table" and tree.classes[spec.curClassId] or nil
                        local asc = type(cls) == "table" and type(cls.classes) == "table" and cls.classes[v.ascendClassId] or nil
                        return (type(asc) == "table" and asc.id ~= nil) and zhByIdOnly("ascendancy", asc.id, v.label) or nil
                    end)
                end
            end
            local orig = build.Init
            build.Init = function(self, ...)
                local a, b, c = orig(self, ...)
                pcall(mark, self)
                return a, b, c
            end
            pcall(mark, build)
        end
    end
end

return M
