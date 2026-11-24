-- Small helpers shared by the Story Steps modules. Pure Lua: no game calls.
local util = {}

-- Split one line on a separator, keeping empty fields.
function util.split(line, sep)
    local out, start = {}, 1
    while true do
        local i = string.find(line, sep, start, true)
        if not i then
            out[#out + 1] = string.sub(line, start)
            return out
        end
        out[#out + 1] = string.sub(line, start, i - 1)
        start = i + #sep
    end
end

-- Lines of a text, without line ends (LF or CRLF).
function util.lines(text)
    local out = {}
    for line in (text .. "\n"):gmatch("(.-)\r?\n") do out[#out + 1] = line end
    if out[#out] == "" then out[#out] = nil end
    return out
end

-- Compare dotted versions ("0.10.2" > "0.9"). Returns -1, 0 or 1.
function util.compare_versions(a, b)
    local pa, pb = util.split(tostring(a), "."), util.split(tostring(b), ".")
    for i = 1, math.max(#pa, #pb) do
        local x, y = tonumber(pa[i]) or 0, tonumber(pb[i]) or 0
        if x ~= y then return x < y and -1 or 1 end
    end
    return 0
end

function util.read_file(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local text = f:read("a")
    f:close()
    return text
end

-- The folder this module file lives in, so other mods can find the core's files wherever UE4SS is installed.
function util.module_dir(level)
    local source = debug.getinfo((level or 1) + 1, "S").source or ""
    return (source:match("^@(.*[\\/])") or "")
end

return util
