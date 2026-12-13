-- i18n/ui/tooltip_item.lua: Item mods, unique flavour text, gem tooltips, and PoE2 affix/jewel rules.
local utils = require("i18n/utils")
local lists = require("i18n/ui/lists")
local core = require("i18n/ui/tooltip_core")
local passive = require("i18n/ui/tooltip_passive")

local M = {}

local st = core.state
local t_insert = table.insert
local trim = utils.trim
local splitLeadColour = utils.splitLeadColour
local splitNoteTail = utils.splitNoteTail
local translateOn = utils.translateOn
local zhRaw = utils.zhRaw
local zhById = utils.zhById
local zhByIdOnly = utils.zhByIdOnly
local withSource = utils.withSource

local UNIQUE_RARITY = { UNIQUE = true, RELIC = true }
local FULLWIDTH_COLON = "\239\188\154"

function M.translateAffixLine(text)
    local ctx = st.affixTipCtx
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
            if #shown >= 2 and core.addGroups(map, plain, shown, "item") then found = true end
        end
    end
    return found and map or nil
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
        local shown = type(e) == "table" and e.name == title and core.shownLines(e.text) or nil
        local m = {}
        if shown and #shown >= 2 and core.addGroups(m, plain, shown, "") then
            for k, z in pairs(m) do
                if z then
                    local cut, n = z
                        :gsub("<default>{此物品[能夠]+透過[^{}\n]+的祝福改造}", "")
                        :gsub("<default>{此物品能够通过[^{}\n]+的祝福改造}", "")
                        :gsub("<default>{이 아이템은 [^{}\n]+의 축복으로 변형할 수 있습니다}", "")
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

local FLAVOUR_OWN_SEP = " ‖ "
local function flavourOwnLine(line)
    local item = st.itemCtx and st.itemCtx.item
    if type(item) ~= "table" or not UNIQUE_RARITY[item.rarity] then return nil end
    local title = flavourTitle(item)
    if not title then return nil end
    local lead, body = splitLeadColour(line)
    local zh = PobToolsTranslateDisplay(title .. FLAVOUR_OWN_SEP .. trim(body))
    if type(zh) ~= "string" or zh:find("[A-Za-z]") or zh:find(FLAVOUR_OWN_SEP, 1, true) then return nil end
    return lead .. (zh:gsub("\n", "\n" .. lead))
end

local function flavourGroupLine(line)
    local z = st.itemCtx and core.pairLookup(st.itemCtx.flavourGroups, line)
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

function M.handleFlavourLine(tooltip, origAddLine, tooltipKeep, size, text, font, a4, ...)
    local item = st.itemCtx and st.itemCtx.item
    if type(item) ~= "table" or not UNIQUE_RARITY[item.rarity] then return false end
    local _, line = splitLeadColour(text)
    if not paragraphTranslated(flavourTitle(item), line) then
        local list = tooltipKeep[tooltip] or {}; tooltipKeep[tooltip] = list; list[#list + 1] = text
        local before = type(tooltip.lines) == "table" and #tooltip.lines or nil
        local r1, r2, r3 = origAddLine(tooltip, size, text, font, a4, ...)
        if before and type(tooltip.lines) == "table" then
            for i = before + 1, #tooltip.lines do
                local l = tooltip.lines[i]
                if type(l) == "table" and l.text ~= text then list[#list + 1] = l.text end
            end
        end
        return true, r1, r2, r3
    end
    local groupZh = flavourGroupLine(text) or flavourOwnLine(text)
    if groupZh == "" then return true end
    if groupZh then return true, origAddLine(tooltip, size, groupZh, font, a4, ...) end
    return false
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

function M.translateSplitTitle(lead, item)
    local base = cleanBaseName(item)
    local preRaw, sufRaw = item.namePrefix, item.nameSuffix
    local pre, suf = trim(preRaw), trim(sufRaw)
    local zp = (pre ~= "" and zhById("affixes", affixModId(item, "prefixes", pre), pre)) or zhSegment("affixes", pre)
    local zb = zp and zhSegment("items", base)
    local zs = zb and ((suf ~= "" and zhById("affixes", affixModId(item, "suffixes", suf), suf)) or zhSegment("affixes", suf))
    if not (zp and zb and zs) then return nil end
    return lead .. zp .. (pre ~= "" and preRaw:match("(%s*)$") or "") .. zb .. (suf ~= "" and sufRaw:match("^(%s*)") or "") .. zs
end

function M.tooltipLineSource(text, a4)
    if type(a4) == "table" and type(a4.line) == "string" then return "modline" end
    local ctx = st.itemCtx
    if not ctx then return nil end
    local item = ctx.item
    local lead, rest = splitLeadColour(text)
    local coreText = trim(rest)
    if coreText == "" then return nil end
    local base = cleanBaseName(item)
    if type(item.title) == "string" then
        if not ctx.titleDone and coreText == item.title then
            ctx.titleDone = true
            return UNIQUE_RARITY[item.rarity] and "uniques" or nil, lead
        end
        if base and coreText == base then ctx.titleDone = true; return "items", lead end
        return nil, lead
    end
    if base and coreText == base then return "items", lead end
    local pre, suf = item.namePrefix, item.nameSuffix
    if base and type(pre) == "string" and type(suf) == "string"
        and (trim(pre) ~= "" or trim(suf) ~= "") and coreText == trim(pre .. base .. suf) then
        return "split", lead
    end
    return nil, lead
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

function M.translateGemLine(text)
    local ctx = st.gemCtx
    if not ctx then return nil end
    local lead, rest = splitLeadColour(text)
    local body, noteTail = splitNoteTail(rest)
    local coreText = trim(body)
    if coreText == "" then return nil end
    if ctx.names[coreText] then
        local nid = ctx.names[coreText]
        local zh = nid ~= true and zhByIdOnly("gem_names", nid, coreText) or nil
        return zh and (lead .. zh .. noteTail) or nil
    end
    local grouped = core.pairLookup(ctx.groups, text)
    if grouped then return grouped end
    local id = ctx.desc[coreText]
    if id ~= nil then
        local zh = zhById("gems_desc", id, coreText)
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
    local scope = ctx.statScopes[coreText]
    local zh = core.zhByStat(lead .. body, scope and ("gem:" .. scope) or "gem", ctx.statIds[coreText])
    return zh and (zh .. noteTail) or nil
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
    if value.modId or #modList == 1 then return core.buildGroupMap("item", affixes[value.modId or modList[1]]) end
    return core.buildGroupMap("item", tierLines(affixes[modList[1]], affixes[modList[#modList]]))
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
    for _, line in ipairs(node.sd) do if type(line) == "string" and line ~= "" then byLine[passive.statLineKey(line)] = ids end end
    return { byLine = byLine, ids = ids }
end

function M.register(PATCHES, wrapConstructor, wrapDrawWithSource)
    PATCHES["SkillListControl"] = function(class)
        if not wrapDrawWithSource(class, "gems") then error("SkillListControl missing Draw") end
        local orig = class.Draw
        class.Draw = function(self, ...)
            local ok, map = pcall(socketGroupNameMap, type(self) == "table" and self.list or nil)
            return lists.withDrawMap(ok and map or nil, orig, self, ...)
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

    PATCHES["ItemsTab"] = function(class)
        local origTip = class.AddItemTooltip
        if type(origTip) == "function" then
            class.AddItemTooltip = function(self, tooltip, item, ...)
                local prevCtx = st.itemCtx
                st.itemCtx = type(item) == "table" and { item = item } or nil
                if st.itemCtx then
                    local _, dbMode = ...
                    local pok, modPairs = pcall(buildItemModPairs, item, dbMode)
                    st.itemCtx.modPairs = pok and modPairs or nil
                    local fok, flavour = pcall(buildFlavourGroups, item)
                    st.itemCtx.flavourGroups = fok and flavour or nil
                end
                local ok, a, b, c = pcall(origTip, self, tooltip, item, ...)
                st.itemCtx = prevCtx
                if not ok then error(a, 0) end
                return a, b, c
            end
            if type(PobToolsItemTitle) == "function" then
                local origTitle = PobToolsItemTitle
                PobToolsItemTitle = function(s, ...)
                    local ctx = st.itemCtx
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
                    local prev, prevGroups, prevIds = st.affixTipCtx, st.lineGroups, st.popupStatIds
                    local okId, id = pcall(idOf, ...)
                    local item = self.displayItem
                    local mods = okId and id and type(item) == "table" and item.affixes or nil
                    local mod = type(mods) == "table" and mods[id] or nil
                    st.affixTipCtx = type(mod) == "table" and { id = id, mod = mod } or nil
                    if groupsOf then local okG, g = pcall(groupsOf, item, ...); st.lineGroups = okG and g or nil end
                    if spanOf then local okS, span = pcall(spanOf, item, ...); if okS and span then st.popupStatIds = span end end
                    local ok2, a, b, c = pcall(orig, tooltip, ...)
                    st.affixTipCtx, st.lineGroups, st.popupStatIds = prev, prevGroups, prevIds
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
end

local patchedGemMods = setmetatable({}, { __mode = "k" })
local describeWraps = setmetatable({}, { __mode = "k" })

local function wrapDescribeStats(dataTbl)
    if type(dataTbl) ~= "table" then return end
    local orig = rawget(dataTbl, "describeStats")
    if type(orig) ~= "function" or describeWraps[orig] then return end
    local wrapped = function(...)
        local r = { n = select("#", ...), orig(...) }
        local ctx = st.gemCtx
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
        local prev = st.gemCtx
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
                local ok, groups = pcall(core.buildGroupMap, "gem", primaryGe.flavourText)
                ctx.groups = ok and groups or nil
            end
        end
        st.gemCtx = ctx
        local ok, a, b, c = pcall(orig, tooltip, build, gemInstance, ...)
        st.gemCtx = prev
        if not ok then error(a, 0) end
        return a, b, c
    end
end

return M
