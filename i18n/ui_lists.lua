-- i18n/ui_lists.lua: Drop-down row-ID translation, search hosts, and database list filters.
local utils = require("i18n/i18n_utils")

local M = {}

local hasCJK = utils.hasCJK
local visible = utils.visible
local splitLeadColour = utils.splitLeadColour
local translateOn = utils.translateOn
local zhDisplay = utils.zhDisplay
local zhRaw = utils.zhRaw
local zhInSource = utils.zhInSource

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
function M.setRowOverride(map)
    activeRowOverride = map
    PobToolsSetDrawOverride(map)
end

function M.withDrawMap(map, fn, ...)
    if type(map) ~= "table" or next(map) == nil or not translateOn() then return fn(...) end
    local prev = activeRowOverride
    M.setRowOverride(map)
    local ok, a, b, c = pcall(fn, ...)
    M.setRowOverride(prev)
    if not ok then error(a, 0) end
    return a, b, c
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
            M.setRowOverride(nil)
            local okT, a, b, c = pcall(tipFn, ...)
            M.setRowOverride(cur)
            if not okT then error(a, 0) end
            return a, b, c
        end)
    end
    M.setRowOverride(map)
    local ok, a, b, c = pcall(orig, self, ...)
    M.setRowOverride(prev)
    rawset(self, "DrawTooltip", ownTip)
    if not ok then error(a, 0) end
    return a, b, c
end

function M.register(PATCHES, tooltips)
    PATCHES["DropDownControl"] = function(class)
        local orig = class.Draw
        if type(orig) ~= "function" then error("DropDownControl missing Draw") end
        class.Draw = function(self, ...)
            if type(self) ~= "table" then return orig(self, ...) end
            if self.selIndex == nil and type(self.list) == "table" and self.list[1] ~= nil then self:SetSel(1) end
            if rawget(self, "_ptRowZh") == nil then return orig(self, ...) end
            return M.withRowOverride(self, self.dropped and true or false, orig, ...)
        end
        local origW = class.CheckDroppedWidth
        if type(origW) == "function" then
            class.CheckDroppedWidth = function(self, ...)
                if type(self) ~= "table" or rawget(self, "_ptRowZh") == nil then return origW(self, ...) end
                return M.withRowOverride(self, true, origW, ...)
            end
        end
    end

    PATCHES["SearchHost"] = function(class)
        local orig = class.UpdateSearch
        if not orig then return end
        class.UpdateSearch = function(self)
            local prep = rawget(self, "_ptPrepareList")
            if prep then pcall(prep, self.searchListAccessor and self.searchListAccessor()) end
            orig(self)
            if not hasCJK(self.searchTerm) then return end
            local list = self.searchListAccessor and self.searchListAccessor()
            if not list then return end
            local q = self.searchTerm:lower()
            local changed = false
            for idx, entry in ipairs(list) do
                local info = self.searchInfos[idx]
                if info and not info.matches and not (type(entry) == "table" and entry.searchFilter) then
                    local value = self.valueAccessor and self.valueAccessor(entry) or entry
                    local idZh = (type(entry) == "table" and type(entry.label) == "string" and rawget(self, "_ptRowZh"))
                        and M.rowMapOf(self, list)[entry.label] or nil
                    local zh = idZh and visible(idZh) or (type(value) == "string" and zhRaw(value) or nil)
                    if zh and zh:lower():find(q, 1, true) then
                        info.matches = true
                        info.ranges = {}
                        changed = true
                    end
                end
            end
            if changed then self:UpdateMatchCount() end
        end
    end
    PATCHES["NotableDBControl"] = function(class)
        local orig = class.DoesNotableMatchFilters
        if orig then
            class.DoesNotableMatchFilters = function(self, node)
                local search = self.controls and self.controls.search
                local buf = search and search.buf
                if not hasCJK(buf) then return orig(self, node) end
                search.buf = ""
                local ok, eligible = pcall(orig, self, node)
                search.buf = buf
                if not ok or not eligible then return false end
                local q = buf:lower()
                local mode = self.controls.searchMode and self.controls.searchMode.selIndex or 1
                if (mode == 1 or mode == 2) and node.dn then
                    local dn = zhRaw(node.dn)
                    if dn and dn:lower():find(q, 1, true) then return true end
                end
                if (mode == 1 or mode == 3) and node.sd then
                    for _, line in ipairs(node.sd) do
                        local t = zhRaw(line)
                        if t and t:lower():find(q, 1, true) then return true end
                    end
                end
                return false
            end
        end
        local origRow = class.GetRowValue
        if type(origRow) == "function" then
            class.GetRowValue = function(self, column, index, node, ...)
                local v = origRow(self, column, index, node, ...)
                if type(v) == "string" and type(node) == "table" and type(node.dn) == "string" then
                    local lead, rest = splitLeadColour(v)
                    if rest == node.dn then
                        local zh = zhInSource("anoint", rest)
                        if zh then return lead .. zh end
                    end
                end
                return v
            end
        end
        local origValueTip = class.AddValueTooltip
        if type(origValueTip) == "function" then
            class.AddValueTooltip = function(self, tooltip, index, node, ...)
                return tooltips.withNodeTooltip(node, origValueTip, self, tooltip, index, node, ...)
            end
        end
    end

    PATCHES["ItemDBControl"] = function(class)
        local orig = class.DoesItemMatchFilters
        if not orig then error("ItemDBControl missing DoesItemMatchFilters") end
        local MOD_LINE_FIELDS = { "enchantModLines", "runeModLines", "implicitModLines", "explicitModLines" }
        class.DoesItemMatchFilters = function(self, item)
            local search = self.controls and self.controls.search
            local buf = search and search.buf
            if not hasCJK(buf) then return orig(self, item) end
            search.buf = ""
            local ok, eligible = pcall(orig, self, item)
            search.buf = buf
            if not ok or not eligible then return false end
            local q = buf:lower()
            local mode = self.controls.searchMode and self.controls.searchMode.selIndex or 1
            if (mode == 1 or mode == 2) and item.name then
                local zh = zhDisplay(item.name) or zhRaw(item.name)
                if zh and zh:lower():find(q, 1, true) then return true end
            end
            if mode == 1 or mode == 3 then
                for _, field in ipairs(MOD_LINE_FIELDS) do
                    for _, line in pairs(item[field] or {}) do
                        local t = line.line and zhDisplay(line.line)
                        if t and t:lower():find(q, 1, true) then return true end
                    end
                end
            end
            return false
        end
        local origRow = class.GetRowValue
        if type(origRow) == "function" then
            class.GetRowValue = function(self, column, index, item, ...)
                local v = origRow(self, column, index, item, ...)
                if type(v) ~= "string" or type(item) ~= "table" or hasCJK(v) then return v end
                local lead, rest = splitLeadColour(v)
                local first, second = rest:match("^(.-), (.+)$")
                if not first or first == "" or second:find(", ", 1, true) then return v end
                local zf = (item.rarity == "UNIQUE" or item.rarity == "RELIC") and zhInSource("uniques", first) or PobToolsTranslateDisplay(first)
                if zf == first then zf = nil end
                local zs = zf and zhInSource("items", second)
                return zs and (lead .. zf .. ", " .. zs) or v
            end
        end
    end

    PATCHES["MinionSearchListControl"] = function(class)
        local orig = class.DoesEntryMatchFilters
        if not orig then error("MinionSearchListControl missing DoesEntryMatchFilters") end
        class.DoesEntryMatchFilters = function(self, searchStr, minionId, filterMode)
            if orig(self, searchStr, minionId, filterMode) then return true end
            local search = self.controls and self.controls.searchText
            local buf = search and search.buf
            if not hasCJK(buf) then return false end
            local minion = self.data and self.data.minions and self.data.minions[minionId]
            if not minion then return false end
            local q = buf:lower()
            if (filterMode == 1 or filterMode == 3) and minion.name then
                local zh = zhDisplay(minion.name)
                if zh and zh:lower():find(q, 1, true) then return true end
            end
            if (filterMode == 2 or filterMode == 3) and minion.skillList then
                for _, skillId in ipairs(minion.skillList) do
                    local skill = self.data.skills and self.data.skills[skillId]
                    local zh = skill and skill.name and zhDisplay(skill.name)
                    if zh and zh:lower():find(q, 1, true) then return true end
                end
            end
            return false
        end
    end

    PATCHES["CalcsTab"] = function(class)
        local orig = class.SearchMatch
        if not orig then error("CalcsTab missing SearchMatch") end
        class.SearchMatch = function(self, txt)
            local search = self.controls and self.controls.search
            local buf = search and search.buf
            if type(txt) == "string" and hasCJK(buf) then
                local zh = zhDisplay(txt)
                if zh and zh:lower():find(buf:lower(), 1, true) then return true end
            end
            return orig(self, txt)
        end
    end
end

return M
