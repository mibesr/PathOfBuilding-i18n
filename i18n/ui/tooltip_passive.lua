-- i18n/ui/tooltip_passive.lua: Passive tree node names, Stat ID indexing, and Tattoo/Legion popups.
local utils = require("i18n/utils")
local core = require("i18n/ui/tooltip_core")

local M = {}

local st = core.state
local hasCJK = utils.hasCJK
local trim = utils.trim
local splitLeadColour = utils.splitLeadColour
local splitNoteTail = utils.splitNoteTail
local translateOn = utils.translateOn
local zhRaw = utils.zhRaw
local zhInSource = utils.zhInSource
local zhGlobal = utils.zhGlobal
local zhById = utils.zhById
local zhByIdOnly = utils.zhByIdOnly
local withSlashCtx = utils.withSlashCtx

local LABEL_PAD = string.rep(" ", 48)
local CJK_SEP_END = { ["\239\188\140"] = true, ["\227\128\129"] = true, ["\227\128\130"] = true, ["\239\188\154"] = true, ["\239\188\155"] = true }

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

function M.zhReplaced(source, dn)
    local alt = zhInSource(source, dn)
    return (alt and alt ~= zhGlobal(dn)) and alt or nil
end

function M.nodeNameZh(node, dn, build)
    local zh = node.id ~= nil and zhById("passives", node.id, dn) or nil
    local replSource = (node.isTattoo and "tattoo") or (node.conqueredBy and "legion") or nil
    if replSource and nodeRenamed(node, dn, build, zh) then
        zh = M.zhReplaced(replSource, dn) or zh
    end
    return zh
end

function M.translateNodeNameLine(text)
    local ctx = st.nodeCtx
    if not ctx or ctx.nameDone then return nil, false end
    local node = ctx.node
    local dn = node.dn
    if type(dn) ~= "string" or dn == "" then return nil, false end
    local lead, rest = splitLeadColour(text)
    local tail = (rest == dn) and "" or ((rest:sub(1, #dn) == dn and rest:sub(#dn + 1) == " [" .. tostring(node.id) .. "]") and rest:sub(#dn + 1) or nil)
    if not tail then return nil, false end
    ctx.nameDone = true
    local zh = M.nodeNameZh(node, dn, ctx.build)
    return zh and (lead .. zh .. tail) or nil, true
end

function M.translateAllocatesLine(text)
    local lead, rest = splitLeadColour(text)
    local name = rest:match("^Allocates (.+)$")
    if not name then return nil end
    local zh = zhInSource("anoint", trim(name))
    if not zh then return nil end
    return lead .. (PobToolsTranslateDisplay("Allocates") or "Allocates") .. " " .. zh
end

local statIdCache = setmetatable({}, { __mode = "k" })
function M.statLineKey(s)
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
            local k = M.statLineKey(line)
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

function M.statIdSpan(tree, which, key)
    local ok, idx = pcall(statIdIndex, tree, which)
    return (ok and idx) and { byLine = idx.byLine, ids = key ~= nil and idx.byId[key] or nil } or nil
end

function M.zhByStatIds(text, span)
    if not span then return nil end
    local lead, rest = splitLeadColour(text)
    local body, tail = splitNoteTail(rest)
    if span.skip and span.skip[trim(body)] then return nil end
    local lineIds = span.byLine[M.statLineKey(body)]
    if not lineIds then return nil end
    local zh = core.zhByStat(lead .. body, "passive", span.ids or lineIds)
    return zh and zh .. tail or nil
end

local function buildSdPairs(node)
    return type(node) == "table" and core.buildGroupMap("passive", node.sd, node.reminderText, node.flavourText) or nil
end

function M.withNodeTooltip(node, fn, ...)
    local prev, prevPairs = st.nodeTipActive, st.nodeSdPairs
    local pok, pairsMap = pcall(buildSdPairs, node)
    st.nodeTipActive = true
    st.nodeSdPairs = pok and pairsMap or nil
    local ok, a, b, c = pcall(fn, ...)
    st.nodeTipActive, st.nodeSdPairs = prev, prevPairs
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
        local span = M.statIdSpan(tree, source == "legion" and "legion" or "tattoo", v.id)
        local zhs = {}
        for _, line in ipairs(v.descriptions) do
            if type(line) == "string" and line ~= "" then
                parts[#parts + 1] = line
                local zh = M.zhByStatIds(line, span) or zhGlobal(line)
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

local function joinLines(s)
    return (s:gsub("([^\n]?)\n+([^\n]?)", function(a, b)
        return (a:match("[%w%%%+%-]") or b:match("[%w%%%+%-]")) and (a .. " " .. b) or (a .. b)
    end))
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
            if zh == nil then zh = (idStr and core.zhByStat(line, "passive", idStr)) or zhGlobal(line) or line end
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
local function tattooGroups(tree)
    local nodes = type(tree) == "table" and type(tree.tattoo) == "table" and tree.tattoo.nodes or nil
    if type(nodes) ~= "table" or not translateOn() then return nil end
    local hit = tattooGroupCache[nodes]
    if hit ~= nil then return hit or nil end
    local map, plain, found, seq = {}, {}, false, {}
    for _, node in pairs(nodes) do
        local shown = type(node) == "table" and core.shownLines(node.sd) or nil
        local grouped, res = false, nil
        if shown and #shown >= 2 then grouped, res = core.addGroups(map, plain, shown, "passive") end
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
    if found then st.labelSeq[map] = seq end
    tattooGroupCache[nodes] = found and map or false
    return found and map or nil
end

local function withLabelGroups(tree, key, fn, ...)
    local prev, prevLine, prevIds = st.labelGroups, st.labelPrev, st.labelStatIds
    local okG, g = pcall(tattooGroups, tree)
    st.labelGroups = okG and g or nil
    st.labelStatIds = M.statIdSpan(tree, "tattoo", key)
    st.labelPrev = nil
    local ok, a, b, c = pcall(fn, ...)
    st.labelGroups, st.labelPrev, st.labelStatIds = prev, prevLine, prevIds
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
            local prev = st.lineGroups
            local okG, g = pcall(function() return type(value) == "table" and core.buildGroupMap("passive", value.descriptions) or nil end)
            st.lineGroups = okG and g or nil
            local ok, a, b, c = pcall(origTip, tooltip, mode, index, value, ...)
            st.lineGroups = prev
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
        local prev = st.popupStatIds
        st.popupStatIds = M.statIdSpan(tree, which, type(value) == "table" and value.id or nil)
        local ok, a, b, c = pcall(origTip, tooltip, mode, index, value, ...)
        st.popupStatIds = prev
        if not ok then error(a, 0) end
        return a, b, c
    end
end

function M.register(PATCHES)
    PATCHES["PassiveTreeView"] = function(class)
        local origTip = class.AddNodeTooltip
        if type(origTip) == "function" then
            class.AddNodeTooltip = function(self, ...)
                local prev, prevPairs, prevIds = st.nodeTipActive, st.nodeSdPairs, st.nodeStatIds
                local _, node, build = ...
                local pok, pairsMap = pcall(buildSdPairs, node)
                st.nodeTipActive, st.nodeSdPairs = true, pok and pairsMap or nil
                local spec = type(build) == "table" and build.spec or nil
                local span = type(node) == "table" and node.conqueredBy and type(spec) == "table" and M.statIdSpan(spec.tree, "legion") or nil
                if span then
                    local okO, orig = pcall(originalSdLines, node, spec.tree)
                    span.skip = okO and orig or nil
                    if not span.skip then span = nil end
                end
                st.nodeStatIds = span
                local ok, a, b, c = pcall(origTip, self, ...)
                st.nodeTipActive, st.nodeSdPairs, st.nodeStatIds = prev, prevPairs, prevIds
                if not ok then error(a, 0) end
                return a, b, c
            end
        end
        local origName = class.AddNodeName
        if type(origName) == "function" then
            class.AddNodeName = function(self, tooltip, node, ...)
                local prevCtx = st.nodeCtx
                st.nodeCtx = type(node) == "table" and { node = node, build = (...) } or nil
                local ok, a, b, c = pcall(origName, self, tooltip, node, ...)
                st.nodeCtx = prevCtx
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
end

function M.patchAscendancyDrop()
    if type(main) ~= "table" or type(main.modes) ~= "table" or type(main.modes.BUILD) ~= "table" or main._i18nAscHooked then return end
    local build = main.modes.BUILD
    if type(build.Init) ~= "function" then return end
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

return M
