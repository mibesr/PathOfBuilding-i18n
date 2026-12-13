-- i18n_utils.lua: Cross-platform utility helpers for Path of Building localization.
-- Delegates all OS-specific path, filesystem, and profiling operations to i18n/platform.
local dkjson = require("dkjson")
local platform = require("i18n/platform/init")

local M = {}

local UTF8_BOM = "\xEF\xBB\xBF"

M.OS_NAME  = platform.OS_NAME
M.IS_WIN   = platform.IS_WIN
M.IS_MAC   = platform.IS_MAC
M.IS_LINUX = platform.IS_LINUX

function M.detectGame()
    local env = os.getenv("POB_GAME")
    if env == "poe1" or env == "poe2" then return env end

    for _, key in ipairs({ "POB_USER_DIR", "POB_MAC_USER_DIR", "APPDATA", "XDG_DATA_HOME" }) do
        local val = os.getenv(key)
        if val and val:find("PoE2", 1, true) then return "poe2" end
    end

    local f = io.open("manifest.xml", "r")
    if f then
        local ver = f:read("*a"):match('<Version[^>]*number="([^"]+)"')
        f:close()
        if ver and ver:match("^0%.") then return "poe2" end
    end
    return "poe1"
end

function M.resolveUserDir(game)
    return platform.resolveUserDir(game)
end

function M.ensureDir(path)
    if type(path) ~= "string" or path == "" then return end
    path = path:gsub("\\", "/")
    local acc, rest = "", path

    local drive, tail = path:match("^([A-Za-z]:)(.*)$")
    if drive then
        acc, rest = drive, tail
    elseif path:sub(1, 1) == "/" then
        acc, rest = "/", path:sub(2)
    end

    for seg in rest:gmatch("([^/]+)") do
        acc = (acc == "" or acc == "/") and (acc .. seg) or (acc .. "/" .. seg)
        platform.makeDir(acc)
    end
end

function M.isPrimaryModDown()
    return platform.isPrimaryModDown()
end

function M.stripColors(text)
    if type(text) ~= "string" then return "", "" end
    local leading = text:match("^(%^x%x%x%x%x%x%x)") or text:match("^(%^%d)") or ""
    return (text:gsub("%^x%x%x%x%x%x%x", ""):gsub("%^%d", "")), leading
end

function M.normSpace(str)
    return str:match("^%s*(.-)%s*$"):gsub("%s+", " ")
end

function M.getBucketKey(str)
    local b = str:match("^%s*(.-)%s*$"):byte(1)
    if not b then return "#" end
    if b >= 65 and b <= 90 then return string.char(b) end
    if b >= 97 and b <= 122 then return string.char(b - 32) end
    return "#"
end

function M.compileTemplate(enKey, trVal)
    if not (enKey:find("{%d+}") or enKey:find("#", 1, true)) then return nil end
    local slots = {}
    local pat = enKey:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1"):gsub("{(%d+)}", function(idx)
        slots[#slots + 1] = tonumber(idx)
        return "([%+%-]?%d+%.?%d*)"
    end)
    if #slots == 0 then
        local seq = 0
        pat = pat:gsub("#", function() slots[#slots + 1] = seq seq = seq + 1 return "([%+%-]?%d+%.?%d*)" end)
    end
    return { pat = "^" .. pat .. "$", lowerPat = "^" .. pat:lower() .. "$", tmpl = trVal, slots = slots }
end

function M.tryMatchList(text, lowerText, list)
    if not list then return nil end
    for i = 1, #list do
        local item = list[i]
        local caps = { text:match(item.pat) }
        if caps[1] == nil and item.lowerPat then caps = { lowerText:match(item.lowerPat) } end
        if caps[1] ~= nil then
            local byIdx = {}
            for s = 1, #item.slots do byIdx[item.slots[s]] = caps[s] or "" end
            local res = item.tmpl:gsub("{(%d+)}", function(idx) return byIdx[tonumber(idx)] or "" end)
            if res == item.tmpl and item.tmpl:find("#", 1, true) then
                local k = 0
                res = item.tmpl:gsub("#", function() k = k + 1 return caps[k] or "" end)
            end
            return res
        end
    end
    return nil
end

function M.extractJsonVal(v)
    return type(v) == "string" and v or (type(v) == "table" and (v.translation or v.zh) or nil)
end

function M.readJsonFile(path)
    local f = io.open(path, "r")
    if not f then return nil end
    local raw = f:read("*a")
    f:close()
    if raw:sub(1, 3) == UTF8_BOM then raw = raw:sub(4) end
    local ok, data = pcall(dkjson.decode, raw)
    return ok and type(data) == "table" and data or nil
end

function M.sampleProcessStats()
    return platform.sampleProcessStats()
end

function M.extractZip(zipPath, destDir)
    local okFfi, ffi = pcall(require, "ffi")
    if not (okFfi and ffi) then return false, "ffi unavailable" end

    local zLib = nil
    for _, name in ipairs(M.IS_WIN and { "zlib1", "zlib", "z" } or { "z", "zlib", "libz.so.1", "libz.dylib" }) do
        local ok, lib = pcall(ffi.load, name)
        if ok and lib then zLib = lib; break end
    end
    if not zLib then return false, "zlib shared library not found" end

    if not _G._pobZlibInflateCdef then
        _G._pobZlibInflateCdef = true
        pcall(ffi.cdef, [[
            typedef struct pob_z_stream_s {
                const unsigned char *next_in;
                unsigned int avail_in;
                unsigned long total_in;
                unsigned char *next_out;
                unsigned int avail_out;
                unsigned long total_out;
                const char *msg;
                void *state;
                void *zalloc;
                void *zfree;
                void *opaque;
                int data_type;
                unsigned long adler;
                unsigned long reserved;
            } pob_z_stream;
            int inflateInit2_(pob_z_stream *strm, int windowBits, const char *version, int stream_size);
            int inflate(pob_z_stream *strm, int flush);
            int inflateEnd(pob_z_stream *strm);
        ]])
    end

    local f = io.open(zipPath, "rb")
    if not f then return false, "Cannot open zip: " .. tostring(zipPath) end
    local fileSize = f:seek("end") or 0
    if fileSize < 22 then f:close(); return false, "Invalid zip size" end

    local searchLen = math.min(fileSize, 65557)
    f:seek("set", fileSize - searchLen)
    local tail = f:read(searchLen) or ""
    local eocdPos = nil
    for i = #tail - 21, 1, -1 do
        if tail:byte(i) == 0x50 and tail:byte(i + 1) == 0x4b and tail:byte(i + 2) == 0x05 and tail:byte(i + 3) == 0x06 then
            eocdPos = i
            break
        end
    end
    if not eocdPos then f:close(); return false, "EOCD signature not found" end

    local function u16(s, o) return s:byte(o) + s:byte(o + 1) * 256 end
    local function u32(s, o) return s:byte(o) + s:byte(o + 1) * 256 + s:byte(o + 2) * 65536 + s:byte(o + 3) * 16777216 end

    local totalEntries = u16(tail, eocdPos + 10)
    local cdSize = u32(tail, eocdPos + 12)
    local cdOffset = u32(tail, eocdPos + 16)

    f:seek("set", cdOffset)
    local cdData = f:read(cdSize) or ""
    if #cdData < cdSize then f:close(); return false, "Truncated central directory" end

    M.ensureDir(destDir)
    local madeDirs = {}
    local function ensureOutDir(dir)
        if not dir or dir == "" or madeDirs[dir] then return end
        M.ensureDir(dir)
        madeDirs[dir] = true
    end

    local pos = 1
    for _ = 1, totalEntries do
        if pos + 45 > #cdData or u32(cdData, pos) ~= 0x02014b50 then
            f:close(); return false, "Invalid central directory header"
        end
        local method = u16(cdData, pos + 10)
        local compSize = u32(cdData, pos + 20)
        local uncompSize = u32(cdData, pos + 24)
        local nameLen = u16(cdData, pos + 28)
        local extraLen = u16(cdData, pos + 30)
        local commentLen = u16(cdData, pos + 32)
        local localOffset = u32(cdData, pos + 42)
        local rawName = cdData:sub(pos + 46, pos + 45 + nameLen)
        pos = pos + 46 + nameLen + extraLen + commentLen

        local name = rawName:gsub("\\", "/"):gsub("^/+", "")
        if name ~= "" and not name:find("%.%.") and not name:match("^__MACOSX/") then
            local fullOut = destDir .. "/" .. name
            if name:sub(-1) == "/" then
                ensureOutDir(fullOut:sub(1, -2))
            else
                local parent = fullOut:match("^(.+)/[^/]+$")
                if parent then ensureOutDir(parent) end

                f:seek("set", localOffset)
                local lh = f:read(30) or ""
                if #lh < 30 or u32(lh, 1) ~= 0x04034b50 then
                    f:close(); return false, "Invalid local header for " .. name
                end
                local lhNameLen = u16(lh, 27)
                local lhExtraLen = u16(lh, 29)
                f:seek("set", localOffset + 30 + lhNameLen + lhExtraLen)
                local compBytes = compSize > 0 and (f:read(compSize) or "") or ""

                local outBytes = nil
                if method == 0 then
                    outBytes = compBytes
                elseif method == 8 then
                    if uncompSize == 0 then
                        outBytes = ""
                    else
                        local strm = ffi.new("pob_z_stream")
                        local inBuf = ffi.new("unsigned char[?]", #compBytes + 1)
                        ffi.copy(inBuf, compBytes, #compBytes)
                        local outBuf = ffi.new("unsigned char[?]", uncompSize)
                        strm.next_in = inBuf
                        strm.avail_in = #compBytes
                        strm.next_out = outBuf
                        strm.avail_out = uncompSize
                        local rcInit = zLib.inflateInit2_(strm, -15, "1.2.11", ffi.sizeof(strm))
                        if rcInit ~= 0 then
                            f:close(); return false, "inflateInit2 failed: " .. tostring(rcInit)
                        end
                        local rcInf = zLib.inflate(strm, 4)
                        zLib.inflateEnd(strm)
                        if rcInf ~= 1 and rcInf ~= 0 then
                            f:close(); return false, "inflate failed (" .. name .. "): " .. tostring(rcInf)
                        end
                        outBytes = ffi.string(outBuf, uncompSize)
                    end
                else
                    f:close(); return false, "Unsupported zip compression method: " .. tostring(method)
                end

                if not platform.writeBinaryFile(fullOut, outBytes) then
                    f:close(); return false, "Cannot open output file: " .. fullOut
                end
            end
        end
    end

    f:close()
    return true
end

function M.writeJsonFile(path, tbl)
    local f = io.open(path, "w")
    if not f then return false end
    f:write(dkjson.encode(tbl, { indent = true }))
    f:close()
    return true
end

local CJK_CHAR = "[\227-\233\239][\128-\191][\128-\191]"
local UTF8_CHAR = "^[%z\1-\127\194-\244][\128-\191]*"
local NO_LINE_START = {}
for _, ch in ipairs({ "，", "。", "、", "；", "：", "！", "？", "）", "」", "』", "】", "》", "…", "’", "”",
    "%", ")", "]", ":", ",", ".", ";", "!", "?" }) do NO_LINE_START[ch] = true end

function M.hasCJK(s)
    return type(s) == "string" and s:find("[\128-\255]") ~= nil
end

function M.trim(s)
    return type(s) == "string" and (s:gsub("^%s+", ""):gsub("%s+$", "")) or ""
end

function M.visible(text)
    if text == nil then return nil end
    if type(StripEscapes) == "function" then return StripEscapes(text) end
    return text
end

function M.splitLeadColour(text)
    local i = 1
    while true do
        local e = text:match("^%^x%x%x%x%x%x%x()", i) or text:match("^%^%d()", i)
        if not e then break end
        i = e
    end
    return text:sub(1, i - 1), text:sub(i)
end

function M.splitNoteTail(s)
    local note = type(main) == "table" and main.notSupportedTooltipText or nil
    if type(note) == "string" and note ~= "" and #s > #note and s:sub(-#note) == note then
        return s:sub(1, #s - #note), note
    end
    return s, ""
end

local function isColourCode(u)
    return u:find("^%^x%x%x%x%x%x%x$") ~= nil or u:find("^%^%d$") ~= nil
end

local function isBlankUnit(u)
    return isColourCode(u) or u:find("^%s") ~= nil
end

local unitWidths = {}
function M.wrapCJK(out, str, height, width)
    local base = DrawStringWidth(height, "VAR", "一")
    local widths = unitWidths[height]
    if not widths or widths[1] ~= base then widths = { base }; unitWidths[height] = widths end
    local function widthOf(u)
        local w = widths[u]
        if not w then w = DrawStringWidth(height, "VAR", "一" .. u .. "一") - 2 * base; widths[u] = w end
        return w
    end
    local line, lineW, visibleCount = {}, 0, 0
    local firstOut = #out
    local function flush(carry)
        for k = #line, 1, -1 do
            if not isBlankUnit(line[k]) then break end
            if not isColourCode(line[k]) then table.remove(line, k) end
        end
        out[#out + 1] = table.concat(line)
        line, lineW, visibleCount = carry or {}, 0, 0
        for _, u in ipairs(line) do
            if not isColourCode(u) then lineW = lineW + widthOf(u) end
            if not isBlankUnit(u) then visibleCount = visibleCount + 1 end
        end
    end
    local i, n = 1, #str
    while i <= n do
        local u = str:match("^%^x%x%x%x%x%x%x", i) or str:match("^%^%d", i)
        if u then
            line[#line + 1] = u
        else
            u = str:match("^%s+", i)
            if u then
                local _, newlines = u:gsub("\n", "")
                if newlines > 0 then
                    for _ = 1, newlines do flush() end
                elseif visibleCount > 0 or #out == firstOut then
                    line[#line + 1] = u
                    lineW = lineW + widthOf(u)
                end
            else
                u = str:match("^" .. CJK_CHAR, i)
                if not u then
                    local j = i
                    repeat
                        j = j + #(str:match(UTF8_CHAR, j) or str:sub(j, j))
                    until j > n or str:find("^%s", j) or str:find("^" .. CJK_CHAR, j)
                        or str:find("^%^x%x%x%x%x%x%x", j) or str:find("^%^%d", j)
                    u = str:sub(i, j - 1)
                end
                local w = widthOf(u)
                if visibleCount > 0 and lineW + w > width then
                    local carry, hang
                    if NO_LINE_START[u:match(UTF8_CHAR)] then
                        local k = #line
                        while k >= 1 and (isBlankUnit(line[k]) or NO_LINE_START[line[k]:match(UTF8_CHAR)]) do k = k - 1 end
                        hang = true
                        for m = 1, k - 1 do
                            if not isBlankUnit(line[m]) then hang = false break end
                        end
                        if not hang then
                            while k > 1 and isColourCode(line[k - 1]) do k = k - 1 end
                            carry = {}
                            for m = k, #line do carry[#carry + 1] = line[m] end
                            for m = #line, k, -1 do line[m] = nil end
                        end
                    end
                    if not hang then flush(carry) end
                end
                line[#line + 1] = u
                lineW = lineW + w
                visibleCount = visibleCount + 1
            end
        end
        i = i + #u
    end
    if visibleCount == 0 and #out > 0 then
        out[#out] = out[#out] .. table.concat(line)
    else
        flush()
    end
    return out
end

-- ===== Shared localization lookup & context helpers =====
function M.translateOn()
    return PobToolsGetTranslate()
end

function M.zhDisplay(text)
    return M.visible(PobToolsTranslateDisplay(text))
end

function M.zhRaw(text)
    return M.visible(PobToolsTranslate(text))
end

function M.zhInSource(source, name)
    if type(name) ~= "string" or name == "" then return nil end
    local prev = PobToolsSetSource(source)
    local ok, zh = pcall(PobToolsTranslateDisplay, name)
    PobToolsSetSource(prev)
    return (ok and type(zh) == "string" and zh ~= "" and zh ~= name) and zh or nil
end

function M.zhGlobal(s)
    local prev = PobToolsSetSource(nil)
    local ok, zh = pcall(PobToolsTranslateDisplay, s)
    PobToolsSetSource(prev)
    return (ok and type(zh) == "string" and zh ~= "" and zh ~= s) and zh or nil
end

function M.zhById(source, id, en)
    if id == nil or type(en) ~= "string" or en == "" then return nil end
    local zh = PobToolsTranslateId(source, id, en)
    return (zh and zh ~= en) and zh or nil
end

function M.zhByIdOnly(source, id, en)
    if id == nil or type(en) ~= "string" or en == "" then return nil end
    local okA, a = pcall(PobToolsTranslateId, source, id, en)
    local okB, b = pcall(PobToolsTranslateId, source, id)
    if okA and okB and type(a) == "string" and a ~= "" and a == b and a ~= en then return a end
    return nil
end

function M.withSource(name, fn, ...)
    local prev = PobToolsSetSource(name)
    local ok, a, b, c = pcall(fn, ...)
    PobToolsSetSource(prev)
    if not ok then error(a, 0) end
    return a, b, c
end

function M.withSlashCtx(ctx, fn, ...)
    local prev = PobToolsSetSlashContext(ctx)
    local ok, a, b, c = pcall(fn, ...)
    PobToolsSetSlashContext(prev)
    if not ok then error(a, 0) end
    return a, b, c
end

local activeKeep = nil
function M.withKeepScope(list, fn, ...)
    if not list then return fn(...) end
    local prev = activeKeep
    activeKeep = list
    PobToolsSetKeepEnglishScope(list)
    local ok, a, b, c = pcall(fn, ...)
    activeKeep = prev
    PobToolsSetKeepEnglishScope(prev)
    if not ok then error(a, 0) end
    return a, b, c
end

return M
