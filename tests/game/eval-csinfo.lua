-- Game-turn probe (development only; never shipped): the vanilla Chapter Select menu's _ChapterInfos array, which may be
-- what each list cell is built from. Run by the StoryStepsCoreTest driver ("run") with the menu open. Copy to
-- <driver>\eval.lua; eval-args.txt words:
--   read [from] [n]        count, and n entries from index from (default 0, 20)
--   swap <a> <b>           swap two entries, then RefreshItems() on the list (does the drawn cell follow the array?)
--   keep <i,j,...>         keep only these entries (in this order), SetItemCount to that many, RefreshItems()
local env = ...
local log, core = env.log, env.core
local here = (debug.getinfo(1, "S").source:match("^@(.*[\\/])")) or ""
local f = io.open(here .. "eval-args.txt", "r")
local text = f and f:read("*a") or "read"
if f then f:close() end
local w = {}
for x in text:gmatch("%S+") do w[#w + 1] = x end

local menu
for _, m in ipairs(FindAllOf("EndChapterSelectMenu") or {}) do
    if m:IsValid() and not m:GetFullName():find("Default__", 1, true) and m:IsVisible() then menu = m end
end
if not menu then return "CSI no menu" end
log("CSI menu ok")
local path = menu:GetFullName():match("^%S+ (.+)$")
local list
for _, l in ipairs(FindAllOf("EndVirtualScrollBox") or {}) do
    if l:IsValid() then
        local n = l:GetFullName()
        if n:find(path, 1, true) and n:sub(-#".ChapterList") == ".ChapterList" then list = l end
    end
end
log("CSI list " .. tostring(list ~= nil))

local arr = menu._ChapterInfos
local vals = {}
arr:ForEach(function(i, e) vals[#vals + 1] = e:get():ToString() end)
log("CSI count " .. #vals)

if w[1] == "read" then
    local from, n = tonumber(w[2]) or 0, tonumber(w[3]) or 20
    local out = {}
    for i = from + 1, math.min(#vals, from + n) do out[#out + 1] = (i - 1) .. "=" .. vals[i] end
    return "CSI count=" .. #vals .. " items=" .. tostring(list and list.ItemCount) .. " " .. table.concat(out, " | ")
elseif w[1] == "swap" then
    local a, b = tonumber(w[2]), tonumber(w[3])
    arr[a + 1] = vals[b + 1]
    arr[b + 1] = vals[a + 1]
    log("CSI swapped")
    if list then list:RefreshItems() end
    return "CSI swapped " .. a .. " " .. b .. ": now " .. arr[a + 1]:ToString() .. " / " .. arr[b + 1]:ToString()
elseif w[1] == "keep" then
    local keep = {}
    for x in (w[2] or ""):gmatch("%d+") do keep[#keep + 1] = vals[tonumber(x) + 1] end
    for i, v in ipairs(keep) do arr[i] = v end
    log("CSI kept " .. #keep)
    if list then list:SetItemCount(#keep); list:RefreshItems() end
    return "CSI kept " .. #keep .. " first=" .. tostring(keep[1])
end
if w[1] == "select" then
    -- select <i>: move the list's highlight to cell i, with the callback (the panel follows)
    local i = tonumber(w[2]) or 0
    log("CSI select " .. i)
    list:SetSelectedIndex(0, i, false, true, nil)
    log("CSI selected")
    return "CSI select " .. i .. " now=" .. tostring(list:GetSelectedIndex(0))
end
if w[1] == "remap" or w[1] == "unmap" then
    -- remap <offset> <count>: while mapped, cell i of the list is drawn, highlighted and pressed as row offset+i
    -- (pre-hooks set the CellIndex parameter); SetItemCount(count), RefreshItems(). unmap: undo, 14 cells.
    local M = "/Script/EndGame.EndChapterSelectMenu:"
    _G.CSI_HOOKS = _G.CSI_HOOKS or {}
    for name, ids in pairs(_G.CSI_HOOKS) do pcall(UnregisterHook, M .. name, ids[1], ids[2]) end
    _G.CSI_HOOKS = {}
    local off, count = tonumber(w[2]) or 0, tonumber(w[3]) or 14
    if w[1] == "remap" then
        _G.CSI_OFFSET = off
        local function shift(p) local v = p:get(); if v < 1000 then p:set(v + _G.CSI_OFFSET) end end
        local a1, b1 = RegisterHook(M .. "OnChapterListSetupItem", function(_, _, cell) shift(cell) end)
        local a2, b2 = RegisterHook(M .. "OnChapterListSelectedIndexChanged", function(_, cell) shift(cell) end)
        _G.CSI_HOOKS = {OnChapterListSetupItem = {a1, b1}, OnChapterListSelectedIndexChanged = {a2, b2}}
        log("CSI hooks " .. tostring(a1) .. "," .. tostring(a2))
    else
        count = 14
    end
    if list then list:SetItemCount(count); list:RefreshItems() end
    return "CSI " .. w[1] .. " offset=" .. off .. " count=" .. count
end
return "CSI unknown " .. tostring(w[1])
