-- i18n/ui/tooltip_core.lua: Shared tooltip state, GGPK multi-line grouping, CJK wrapping, and CalcBreakdown.
local utils = require("i18n/utils")
local controls = require("i18n/ui/controls")

local M = {}

local t_insert = table.insert
local hasCJK = utils.hasCJK
local trim = utils.trim
local splitLeadColour = utils.splitLeadColour
local splitNoteTail = utils.splitNoteTail
local translateOn = utils.translateOn
local zhInSource = utils.zhInSource
local zhByIdOnly = utils.zhByIdOnly
local withSource = utils.withSource
local withKeepScope = utils.withKeepScope

-- Shared state table read/written by domain tooltip modules (zero circular dependencies)
M.state = {
    itemCtx = nil,
    nodeCtx = nil,
    affixTipCtx = nil,
    gemCtx = nil,
    nodeTipActive = false,
    nodeSdPairs = nil,
    lineGroups = nil,
    labelGroups = nil,
    labelSeq = setmetatable({}, { __mode = "k" }),
    labelPrev = nil,
    popupStatIds = nil,
    labelStatIds = nil,
    nodeStatIds = nil,
}

function M.zhByStat(text, ctx, ids)
    local ok, zh = pcall(PobToolsTranslateStat, text, ctx, ids)
    if ok and type(zh) == "string" and zh ~= "" and zh ~= text then return zh end
    return nil
end

function M.pairLookup(map, text)
    if not map then return nil end
    local lead, rest = splitLeadColour(text)
    local body, tail = splitNoteTail(rest)
    local zh = map[trim(body)]
    if not zh then return nil end
    if zh == "" then return "" end
    return lead .. (zh:gsub("\n", "\n" .. lead)) .. tail
end

function M.addGroups(map, plain, shown, ctx)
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

function M.shownLines(list)
    if type(list) ~= "table" then return nil end
    local shown = {}
    for _, s in ipairs(list) do
        if type(s) ~= "string" then return nil end
        local _, r = splitLeadColour(s)
        shown[#shown + 1] = trim((splitNoteTail(r)))
    end
    return shown
end

function M.buildGroupMap(ctx, ...)
    local map, plain, found = {}, {}, false
    for i = 1, select("#", ...) do
        local shown = M.shownLines((select(i, ...)))
        if shown and #shown >= 2 and M.addGroups(map, plain, shown, ctx) then found = true end
    end
    return found and map or nil
end

function M.register(PATCHES, domainHooks)
    local st = M.state
    local GAME = PobToolsGame()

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

        class.AddLine = function(self, size, text, font, a4, ...)
            if font == "FONTIN SC ITALIC" and type(text) == "string" and text ~= "" and domainHooks.handleFlavourLine then
                local handled, r1, r2, r3 = domainHooks.handleFlavourLine(self, orig, tooltipKeep, size, text, font, a4, ...)
                if handled then return r1, r2, r3 end
            end

            local structural = type(text) == "string" and (text:find("Equipping", 1, true) or text:find("Removing", 1, true))
            if type(text) == "string" and text ~= "" and not structural and not hasCJK(text) then
                local src, lead = domainHooks.tooltipLineSource(text, a4)
                local zh, isNodeName = domainHooks.translateNodeNameLine(text)
                zh = zh or domainHooks.translateAffixLine(text)
                if not zh and not isNodeName then zh = domainHooks.translateAllocatesLine(text) end

                local statZh
                if not zh and not isNodeName then
                    if st.lineGroups then statZh = M.pairLookup(st.lineGroups, text) end
                    if not statZh and st.itemCtx and st.itemCtx.modPairs then statZh = M.pairLookup(st.itemCtx.modPairs, text) end
                    if not statZh and st.popupStatIds and src == nil and not st.itemCtx and not st.gemCtx then
                        statZh = domainHooks.zhByStatIds(text, st.popupStatIds)
                    end
                    if not statZh then
                        if st.gemCtx and not st.itemCtx then
                            statZh = domainHooks.translateGemLine(text)
                        elseif src == "modline" then
                            local l, rest = splitLeadColour(text)
                            local body, tail = splitNoteTail(rest)
                            statZh = M.zhByStat(l .. body, "item")
                            statZh = statZh and (statZh .. tail)
                        elseif src == nil and st.nodeTipActive and not st.itemCtx then
                            statZh = M.pairLookup(st.nodeSdPairs, text) or domainHooks.zhByStatIds(text, st.nodeStatIds)
                            if not statZh then
                                local l, rest = splitLeadColour(text)
                                local body, tail = splitNoteTail(rest)
                                statZh = M.zhByStat(l .. body, "passive")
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
                    elseif src == "split" then zh = domainHooks.translateSplitTitle(lead, st.itemCtx.item) or translateLine(text)
                    elseif src then zh = withSource(src, translateLine, text)
                    else zh = translateLine(text) end
                end
                if zh then text = zh end
            end
            return orig(self, size, text, font, a4, ...)
        end

        local origDraw, origClear, origCheck = class.Draw, class.Clear, class.CheckForUpdate
        if type(origDraw) == "function" then
            class.Draw = function(self, ...) return withKeepScope(tooltipKeep[self], origDraw, self, ...) end
        end
        if type(origClear) == "function" then
            class.Clear = function(self, ...) tooltipKeep[self] = nil; return origClear(self, ...) end
        end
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
                    row.sourceName = (type(node) == "table") and (domainHooks.nodeNameZh(node, en, build) or en)
                        or (domainHooks.zhReplaced("tattoo", en) or domainHooks.zhReplaced("legion", en) or en)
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

function M.patchWrapString(domainHooks)
    if type(main) ~= "table" or type(main.WrapString) ~= "function" or main._i18nWrapHooked then return end
    main._i18nWrapHooked = true
    local st = M.state
    local orig = main.WrapString
    main.WrapString = function(self, str, ...)
        local height, width = ...
        if (st.labelGroups or st.labelStatIds) and type(str) == "string" then
            local lead, rest = splitLeadColour(str)
            local body, tail = splitNoteTail(rest)
            local line = trim(body)
            local seq = st.labelGroups and st.labelSeq[st.labelGroups]
            local z = seq and seq[(st.labelPrev or "") .. "\1" .. line]
            if z then
                if z ~= "" then z = lead .. (z:gsub("\n", "\n" .. lead)) .. tail end
            else
                z = M.pairLookup(st.labelGroups, str)
            end
            if not z then z = domainHooks.zhByStatIds(str, st.labelStatIds) end
            st.labelPrev = line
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

return M
