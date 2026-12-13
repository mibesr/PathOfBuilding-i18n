-- i18n/ui_controls.lua: Cross-platform CJK input, IME positioning, and user-authored name protection.
local utils = require("i18n/i18n_utils")
local platform = require("i18n/platform/init")

local M = {}

local t_insert = table.insert
local hasCJK = utils.hasCJK
local trim = utils.trim
local visible = utils.visible
local translateOn = utils.translateOn
local zhRaw = utils.zhRaw
local zhInSource = utils.zhInSource
local zhByIdOnly = utils.zhByIdOnly
local withKeepScope = utils.withKeepScope

local gemByName = setmetatable({}, { __mode = "k" })
local function gemNameZh(name)
    local gems = type(data) == "table" and data.gems or nil
    if type(name) ~= "string" or name == "" or type(gems) ~= "table" or not translateOn() then return nil end
    local idx = gemByName[gems]
    if not idx then
        idx = { names = {}, zh = {} }
        for _, gd in pairs(gems) do
            if type(gd) == "table" and type(gd.name) == "string" then
                local l = idx.names[gd.name]
                if not l then l = {}; idx.names[gd.name] = l end
                l[#l + 1] = gd
            end
        end
        gemByName[gems] = idx
    end
    local hit = idx.zh[name]
    if hit == nil then
        local first, mixed = nil, false
        for _, gd in ipairs(idx.names[name] or {}) do
            local ge = gd.grantedEffect
            local id = gd.grantedEffectId or (type(ge) == "table" and ge.id) or nil
            local zh = zhByIdOnly("gem_names", id, gd.name) or false
            if first == nil then first = zh elseif zh ~= first then mixed = true break end
        end
        hit = (not mixed and first) or false
        idx.zh[name] = hit
    end
    return hit or nil
end

function M.toLocalizedGemName(name)
    if not translateOn() or type(name) ~= "string" or name == "" or hasCJK(name) then return nil end
    local zh = gemNameZh(name) or zhInSource("gems", name)
    return (type(zh) == "string" and zh ~= "" and zh ~= name) and visible(zh) or nil
end

local function utf8PrevOffset(buf, idx)
    if idx <= 1 then return 1 end
    local i = idx - 1
    while i > 1 and (buf:byte(i) or 0) >= 0x80 and (buf:byte(i) or 0) < 0xC0 do i = i - 1 end
    return i
end

local function utf8NextOffset(buf, idx)
    local n = #buf
    if idx > n then return n + 1 end
    local i = idx + 1
    while i <= n and (buf:byte(i) or 0) >= 0x80 and (buf:byte(i) or 0) < 0xC0 do i = i + 1 end
    return i
end

local function snapCaretToUtf8(self)
    local buf, c = self.buf, self.caret
    if type(buf) ~= "string" or type(c) ~= "number" or c <= 1 or c > #buf then return end
    local b = buf:byte(c)
    if b and b >= 0x80 and b < 0xC0 then
        local l, r = utf8PrevOffset(buf, c), utf8NextOffset(buf, c)
        self.caret = ((c - l) <= (r - c)) and l or r
    end
end

local function editKeepList(self)
    local buf = self.buf
    if type(buf) ~= "string" or buf == "" or self.pobtoolsKeepOff or (self.lineHeight and not self.pobtoolsKeepLines) then
        return nil
    end
    local on = translateOn()
    local memo = self.pobtoolsKeep
    if memo and memo.buf == buf and memo.caret == self.caret and memo.sel == self.sel and memo.on == on then
        return memo.list
    end
    local list = {}
    local function add(s)
        if s ~= "" and PobToolsTranslateDisplay(s) then list[#list + 1] = s end
    end
    local caret = self.caret or 1
    local left, right = math.min(caret, self.sel or caret), math.max(caret, self.sel or caret)
    local textCol, selCol = self.textCol or "", self.selCol or ""
    local strip = type(StripEscapes) == "function" and StripEscapes or function(s) return s end
    add(buf)
    if self.lineHeight then
        for s, line, e in (buf .. "\n"):gmatch("()([^\n]*)\n()") do
            add(line)
            if left > s and left < e then add(line:sub(1, left - s)) end
            if left ~= right and left < e and right > s then
                local sel = selCol .. strip(line:sub(math.max(1, left - s + 1), math.min(#line, right - s)))
                add(sel)
                add(sel .. "  ")
            end
            if right > s and right < e then add(line:sub(right - s + 1)) end
        end
    else
        add(textCol .. buf:sub(1, left - 1))
        add(selCol .. strip(buf:sub(left, right - 1)))
        add(textCol .. buf:sub(right))
        add(buf:sub(right))
    end
    self.pobtoolsKeep = { buf = buf, caret = self.caret, sel = self.sel, on = on, list = list[1] and list or nil }
    return self.pobtoolsKeep.list
end

local function keepOf(strings)
    local list = {}
    for _, s in ipairs(strings) do
        if type(s) == "string" and s ~= "" and PobToolsTranslateDisplay(s) then list[#list + 1] = s end
    end
    return list[1] and list or nil
end

function M.register(PATCHES, wrapConstructor, wrapDrawWithSource)
    PATCHES["EditControl"] = function(class)
        local upstream = class.OnKeyDown
        local origDraw = class.Draw
        if not upstream or not origDraw then error("EditControl missing Draw/OnKeyDown") end

        class.Draw = function(self, ...)
            if type(self) == "table" and self.hasFocus and type(self.GetPos) == "function" and type(self.GetSize) == "function" then
                local okP, px, py = pcall(self.GetPos, self)
                local okS, pw, ph = pcall(self.GetSize, self)
                if okP and okS then PobToolsSetImeCursorRect(px, py, pw, ph) end
            end
            return withKeepScope(editKeepList(self), origDraw, self, ...)
        end

        class.OnKeyDown = function(self, key, doubleClick)
            if not self:IsShown() or not self:IsEnabled() then return end
            local over = self:GetMouseOverControl()
            if over and over.OnKeyDown then
                self.selControl = over
                return over:OnKeyDown(key) and self
            end
            self.selControl = nil

            local modDown = platform.isPrimaryModDown()
            local isPaste = ((key == "v" or key == "V") and modDown)
                or (key == "RIGHTBUTTON" and self.Object and self.Object:IsMouseOver() and not self.disableRightClickPaste)

            if isPaste then
                local pasteFn = (self._isGemSelect and _G.PobToolsRawPaste) or Paste
                local text = type(pasteFn) == "function" and pasteFn() or nil
                if type(text) == "string" and text ~= "" then
                    local CR, LF = string.char(13), string.char(10)
                    text = text:gsub(CR .. LF, LF):gsub(CR, "")
                    if not self.lineHeight then text = trim(text:gsub(LF, " ")) end
                    if self.pasteFilter then text = self.pasteFilter(text) end
                    if text and text ~= "" then
                        if self.sel and self.sel ~= self.caret then self:ReplaceSel(text) else self:Insert(text) end
                    end
                end
                return self
            end

            local hasSel = self.sel and self.sel ~= self.caret
            if not hasSel and not modDown and type(self.buf) == "string" then
                snapCaretToUtf8(self)
                if key == "BACK" and self.caret > 1 then
                    local prev = utf8PrevOffset(self.buf, self.caret)
                    self.buf = self.buf:sub(1, prev - 1) .. self.buf:sub(self.caret)
                    self.caret = prev
                    self.sel = nil
                    if self.ScrollCaretIntoView then self:ScrollCaretIntoView() end
                    self.blinkStart = GetTime and GetTime() or self.blinkStart
                    if self.changeFunc then self.changeFunc(self.buf) end
                    if self.AddUndoState then self:AddUndoState() end
                    return self
                elseif key == "DELETE" and self.caret <= #self.buf then
                    local nxt = utf8NextOffset(self.buf, self.caret)
                    self.buf = self.buf:sub(1, self.caret - 1) .. self.buf:sub(nxt)
                    self.sel = nil
                    self.blinkStart = GetTime and GetTime() or self.blinkStart
                    if self.changeFunc then self.changeFunc(self.buf) end
                    if self.AddUndoState then self:AddUndoState() end
                    return self
                elseif key == "LEFT" and not IsKeyDown("SHIFT") and self.caret > 1 then
                    self.caret = utf8PrevOffset(self.buf, self.caret)
                    self.sel = nil
                    return self
                elseif key == "RIGHT" and not IsKeyDown("SHIFT") and self.caret <= #self.buf then
                    self.caret = utf8NextOffset(self.buf, self.caret)
                    self.sel = nil
                    return self
                end
            end

            local res = withKeepScope(editKeepList(self), upstream, self, key, doubleClick)
            if key == "LEFTBUTTON" then snapCaretToUtf8(self) end
            return res
        end

        for _, other in pairs(common.classes) do
            if other ~= class and rawget(other, "OnKeyDown") == upstream then other.OnKeyDown = class.OnKeyDown end
            if other ~= class and rawget(other, "Draw") == origDraw then other.Draw = class.Draw end
            if type(other.EditControl) == "table" and other.EditControl.OnKeyDown == upstream then
                other.EditControl.OnKeyDown = class.OnKeyDown
            end
        end
    end

    PATCHES["GemSelectControl"] = function(class)
        if not wrapDrawWithSource(class, "gems") then error("GemSelectControl missing Draw") end

        local origGemDraw = class.Draw
        class.Draw = function(self, ...)
            if type(self) == "table" and self.hasFocus and type(self.GetPos) == "function" and type(self.GetSize) == "function" then
                local okP, px, py = pcall(self.GetPos, self)
                local okS, pw, ph = pcall(self.GetSize, self)
                if okP and okS then PobToolsSetImeCursorRect(px, py, pw, ph) end
            end
            return origGemDraw(self, ...)
        end

        if not wrapConstructor(class, "GemSelectControl", function(self)
            self.pobtoolsKeepOff = true
            self._isGemSelect = true
            if main and main.unicode then
                self.filter = "%c"
                self.filterPattern = "[%c]"
                if type(self.EditControl) == "table" then
                    self.EditControl.filter = "%c"
                    self.EditControl.filterPattern = "[%c]"
                    self.EditControl._isGemSelect = true
                    self.EditControl.pobtoolsKeepOff = true
                end
            end
            if type(self.SetText) == "function" then
                local origSetText = self.SetText
                self.SetText = function(ctl, text, ...)
                    local zh = M.toLocalizedGemName(text)
                    if zh then
                        ctl._ptSelEn = text
                        ctl._ptSelZh = zh
                        return origSetText(ctl, zh, ...)
                    end
                    ctl._ptSelEn = nil
                    ctl._ptSelZh = nil
                    return origSetText(ctl, text, ...)
                end
            end
            local initZh = M.toLocalizedGemName(self.buf)
            if initZh then
                self._ptSelEn = self.buf
                self._ptSelZh = initZh
                self.buf = initZh
                self.caret = #initZh + 1
            end
        end) then error("GemSelectControl missing constructor") end

        local origGemKeyDown = class.OnKeyDown
        if type(origGemKeyDown) == "function" then
            class.OnKeyDown = function(self, key, doubleClick)
                if self:IsShown() and self:IsEnabled() then
                    local isPaste = ((key == "v" or key == "V") and platform.isPrimaryModDown())
                        or (key == "RIGHTBUTTON" and self.Object and self.Object:IsMouseOver() and not self.disableRightClickPaste)
                    if isPaste then
                        local pasteFn = _G.PobToolsRawPaste or Paste
                        local text = type(pasteFn) == "function" and pasteFn() or nil
                        if type(text) == "string" and text ~= "" then
                            local CR, LF = string.char(13), string.char(10)
                            text = trim(text:gsub(CR .. LF, LF):gsub(CR, ""):gsub(LF, " "))
                            self.filter = "%c"
                            self.filterPattern = "[%c]"
                            if text ~= "" then
                                if self.sel and self.sel ~= self.caret then self:ReplaceSel(text) else self:Insert(text) end
                                self._ptPasteTime = GetTime and GetTime() or 0
                            end
                        end
                        return self
                    end
                end
                if key == "LEFTBUTTON" and self.dropped and type(self.list) == "table" and type(self.gems) == "table" then
                    local x, y = self:GetPos()
                    local width, height = self:GetSize()
                    local cursorX, cursorY = GetCursorPos()
                    local scrollBar = self.controls and self.controls.scrollBar
                    local dropHeight = (height - 4) * math.min(#self.list, 15) + 2
                    if cursorX >= x and cursorX < x + width and cursorY >= y + height and cursorY < y + height + dropHeight then
                        local offset = scrollBar and scrollBar.offset or 0
                        local idx = math.floor((cursorY - y - height + offset) / (height - 4)) + 1
                        local gemId = self.list[idx]
                        local gemData = gemId and self.gems[gemId]
                        if gemData then
                            self.dropped = false
                            self.selIndex = idx
                            self:SetText(gemData.name)
                            self:UpdateGem(false, true)
                            return self
                        end
                    end
                end
                return origGemKeyDown(self, key, doubleClick)
            end
        end

        local origGemChar = class.OnChar
        if type(origGemChar) == "function" then
            class.OnChar = function(self, key, ...)
                if (key == "v" or key == "V") and self._ptPasteTime and GetTime and (GetTime() - self._ptPasteTime) < 80 then
                    self._ptPasteTime = nil
                    return self
                end
                return origGemChar(self, key, ...)
            end
        end

        local origSync = class.SyncSelection
        if type(origSync) == "function" then
            class.SyncSelection = function(self)
                origSync(self)
                if self.selIndex == 0 and hasCJK(self.buf) and type(self.list) == "table" and type(self.gems) == "table" then
                    for index, gemId in ipairs(self.list) do
                        local gd = self.gems[gemId]
                        local zh = gd and gd.name and M.toLocalizedGemName(gd.name) or nil
                        if zh and zh == self.buf then
                            self.selIndex = index
                            if self.ScrollSelIntoView then self:ScrollSelIntoView() end
                            break
                        end
                    end
                end
            end
        end

        local origUpdateGem = class.UpdateGem
        if type(origUpdateGem) == "function" then
            class.UpdateGem = function(self, setText, addUndo, focusLost)
                if hasCJK(self.buf) and type(self.list) == "table" and type(self.gems) == "table" then
                    local targetEn = (self._ptSelZh == self.buf) and self._ptSelEn or nil
                    local targetIdx = math.max(self.selIndex or 1, 1)
                    local gemId = self.list[targetIdx]
                    local enName = gemId and self.gems[gemId] and self.gems[gemId].name or nil
                    local zhName = enName and M.toLocalizedGemName(enName) or nil

                    if zhName ~= self.buf then
                        for idx, id in ipairs(self.list) do
                            local gd = self.gems[id]
                            if gd and gd.name and ((targetEn and gd.name == targetEn) or M.toLocalizedGemName(gd.name) == self.buf) then
                                self.selIndex = idx
                                gemId, enName, zhName = id, gd.name, self.buf
                                break
                            end
                        end
                    end

                    if zhName ~= self.buf and targetEn then
                        for id, gd in pairs(self.gems) do
                            if gd and gd.name == targetEn then
                                self.list[1] = id
                                self.selIndex = 1
                                self.noMatches = false
                                gemId, enName, zhName = id, gd.name, self.buf
                                break
                            end
                        end
                    end

                    if zhName and self.buf == zhName and enName then
                        self.buf = enName
                        local ok, err = pcall(origUpdateGem, self, false, addUndo, focusLost)
                        self.buf = zhName
                        if setText then self.caret = #zhName + 1 end
                        if not ok then error(err, 0) end
                        return
                    end
                end
                return origUpdateGem(self, setText, addUndo, focusLost)
            end
        end

        local origBuild = class.BuildList
        if origBuild then
            local function appendCJKMatches(self, buf)
                local q = buf:lower()
                if self.noMatches or (self.list[1] == "" and #self.list == 1) then self.list = {} end
                local seen = {}
                for _, id in ipairs(self.list) do seen[id] = true end
                local matchList = {}
                for gemId, gemData in pairs(self.gems) do
                    if not seen[gemId] and gemData.name and self:FilterSupport(gemId, gemData) then
                        local ch = M.toLocalizedGemName(gemData.name) or zhRaw(gemData.name)
                        if ch and ch:lower():find(q, 1, true) then t_insert(matchList, gemId); seen[gemId] = true end
                    end
                end
                self:SortGemList(matchList)
                for _, gemId in ipairs(matchList) do t_insert(self.list, gemId) end
                if self.list[1] then self.noMatches = false else self.list[1] = ""; self.noMatches = true end
            end
            class.BuildList = function(self, buf)
                origBuild(self, buf)
                if not hasCJK(buf) then return end
                local prev = PobToolsSetSource("gems")
                local ok, err = pcall(appendCJKMatches, self, buf)
                PobToolsSetSource(prev)
                if not ok then error(err, 0) end
            end
        end
    end

    local function patchNameList(class)
        local origDraw = class.Draw
        if not origDraw then error("List control missing Draw") end
        class.Draw = function(self, ...)
            local labels = {}
            for i, value in ipairs(type(self.list) == "table" and self.list or {}) do
                local ok, label = pcall(self.GetRowValue, self, 1, i, value)
                if ok and type(label) == "string" then labels[#labels + 1] = label end
            end
            return withKeepScope(keepOf(labels), origDraw, self, ...)
        end
    end
    PATCHES["BuildListControl"] = patchNameList
    PATCHES["FolderListControl"] = patchNameList

    PATCHES["PathControl"] = function(class)
        local origDraw, origSet = class.Draw, class.SetSubPath
        if not origDraw or not origSet then error("PathControl missing Draw/SetSubPath") end
        local function folders(subPath)
            local names = {}
            for folder in tostring(subPath or ""):gmatch("[^/]+") do names[#names + 1] = folder end
            return keepOf(names)
        end
        class.Draw = function(self, ...) return withKeepScope(folders(self.subPath), origDraw, self, ...) end
        class.SetSubPath = function(self, subPath, noUndo) return withKeepScope(folders(subPath), origSet, self, subPath, noUndo) end
    end

    PATCHES["NotesTab"] = function(class)
        if not wrapConstructor(class, "NotesTab", function(self)
            local edit = type(self.controls) == "table" and self.controls.edit
            if type(edit) == "table" then edit.pobtoolsKeepLines = true end
        end) then error("NotesTab missing constructor") end
    end
end

return M
