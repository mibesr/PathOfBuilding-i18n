-- i18n/inject.lua: Lightweight class & module patch coordinator for PoB CJK UI and tooltips.
local controls = require("i18n/ui_controls")
local lists = require("i18n/ui_lists")
local tooltips = require("i18n/ui_tooltips")

local M = {}

local function log(msg)
    if type(ConPrintf) == "function" then ConPrintf("[PoB-i18n] %s", tostring(msg)) end
end

local function wrapConstructor(class, className, after)
    local key = rawget(class, "_constructor") and "_constructor" or (rawget(class, className) and className)
    if not key then return false end
    local orig = class[key]
    class[key] = function(self, ...)
        local ret = orig(self, ...)
        after(self)
        return ret
    end
    return true
end

local function wrapDrawWithSource(class, name)
    local orig = class.Draw
    if not orig then return false end
    class.Draw = function(self, ...)
        local prev = PobToolsSetSource(name)
        local ok, a, b, c = pcall(orig, self, ...)
        PobToolsSetSource(prev)
        if not ok then error(a, 0) end
        return a, b, c
    end
    return true
end

function M.install()
    if type(common) ~= "table" or type(common.classes) ~= "table" then return end

    local PATCHES = {}
    controls.register(PATCHES, wrapConstructor, wrapDrawWithSource)
    lists.register(PATCHES, tooltips)
    tooltips.register(PATCHES, wrapConstructor, wrapDrawWithSource)

    local applied = {}
    local function applyPatch(name, class)
        if applied[name] or not class then return end
        applied[name] = true
        local ok, err = pcall(PATCHES[name], class)
        if not ok then log("Patch FAILED " .. name .. ": " .. tostring(err)) end
    end

    local function tryApplyAll()
        for name in pairs(PATCHES) do
            if not applied[name] and common.classes[name] then
                applyPatch(name, common.classes[name])
            end
        end
        pcall(tooltips.patchGlobals)
    end

    tryApplyAll()

    local function isName(name, suffix)
        if type(name) ~= "string" then return false end
        local n = name:gsub("%.lua$", ""):gsub("[\\%.]", "/")
        return n == suffix or n:sub(-(#suffix + 1)) == ("/" .. suffix)
    end

    local patchedImplicit = setmetatable({}, { __mode = "k" })
    local function patchImplicitMod(mod)
        if type(mod) ~= "table" or patchedImplicit[mod] then return end
        local orig = rawget(mod, "AddImplicitToDisplayItem")
        if type(orig) ~= "function" then return end
        patchedImplicit[mod] = true
        mod.AddImplicitToDisplayItem = function(...)
            local a, b, c = orig(...)
            pcall(tooltips.markModPopupRows)
            return a, b, c
        end
    end

    if type(package) == "table" and type(package.loaded) == "table" then
        tooltips.patchGemTooltipModule(package.loaded["Classes.GemTooltip"])
        patchImplicitMod(package.loaded["Modules.AddImplicitPopup"])
    end

    if type(require) == "function" then
        local origRequire = require
        require = function(name, ...)
            local m = origRequire(name, ...)
            if isName(name, "Classes/GemTooltip") then pcall(tooltips.patchGemTooltipModule, m) end
            if isName(name, "Modules/AddImplicitPopup") then pcall(patchImplicitMod, m) end
            return m
        end
    end

    if type(LoadModule) == "function" then
        local origLoadModule = LoadModule
        local depth = 0
        LoadModule = function(...)
            depth = depth + 1
            local ok, a, b, c, d = pcall(origLoadModule, ...)
            depth = depth - 1
            if not ok then error(a, 0) end
            if isName((...), "Classes/GemTooltip") then pcall(tooltips.patchGemTooltipModule, a) end
            if depth == 0 then tryApplyAll() end
            return a, b, c, d
        end
    end

    log("Modular UI & tooltip inject ready")
end

return M
