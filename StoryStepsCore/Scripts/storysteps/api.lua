-- The core's entry point for the two mods. Each mod has its own Lua state, so it loads the core as a library:
--
--   local core_dir = <ue4ss Mods folder> .. "StoryStepsCore\\"
--   package.path = core_dir .. "Scripts\\?.lua;" .. package.path
--   local core = require("storysteps.api").open{log = my_log, min_version = "0.1.0"}
--   if not core then ... end            -- missing or too old: say so, offer nothing
--   core:jump(row, opts, function(result) ... end)              -- ChangeChapter and a teleport, behind a cover
--   core:jump_via_location(row, opts, function(result) ... end) -- the game's own location jump (Chapter Select open)
--
-- The running StoryStepsCore mod (Scripts/main.lua) does the shared start-up duties; this library does the rest.
local util = require("storysteps.util")
local catalogue = require("storysteps.catalogue")
local handshake = require("storysteps.handshake")
local rules = require("storysteps.rules")
local jump = require("storysteps.jump")
local locjump = require("storysteps.locjump")

local api = {}
api.__index = api
api.VERSION = "0.3.1"
api.PAK = "StoryStepsCore_P"

-- The core's folder: two levels above this file (StoryStepsCore\Scripts\storysteps\api.lua).
local function core_dir()
    local here = util.module_dir(1)
    return (here:gsub("[^\\/]+[\\/]$", ""):gsub("[^\\/]+[\\/]$", ""))
end

-- The shared pak sits in <game>\End\Content\Paks\~mods. The core sits in <game>\End\Binaries\Win64\ue4ss\Mods, or in
-- <game>\End\Binaries\Win64\Mods with an older UE4SS layout. Returns both candidates, most likely first.
function api.pak_paths(dir)
    dir = dir or core_dir()
    local tail = "Content\\Paks\\~mods\\" .. api.PAK .. ".utoc"
    return {dir .. "..\\..\\..\\..\\..\\" .. tail, dir .. "..\\..\\..\\..\\" .. tail}
end

-- opts: log, min_version, game (an adapter; default the UE4SS one), dir (the core folder; tests pass their own),
--       file_exists (tests), read_file (tests).
function api.open(opts)
    opts = opts or {}
    if opts.min_version and util.compare_versions(api.VERSION, opts.min_version) < 0 then
        return nil, "core_too_old", api.VERSION
    end
    local self = setmetatable({}, api)
    self.dir = opts.dir or core_dir()
    self.log = opts.log or function() end
    self.read_file = opts.read_file or util.read_file
    self.file_exists = opts.file_exists or function(p) return util.read_file(p) ~= nil end
    local text = self.read_file(self.dir .. "catalogue.tsv")
    if not text then return nil, "catalogue_missing" end
    self.catalogue = catalogue.parse(text)
    self.game = opts.game or require("storysteps.game_ue4ss").new(self.log)
    return self
end

function api:marker()
    return handshake.parse(self.read_file(self.dir .. handshake.FILE))
end

function api:pak_installed()
    for _, p in ipairs(api.pak_paths(self.dir)) do
        if self.file_exists(p) then return true end
    end
    return false
end

-- Whether an action is allowed now ("csp_menu", "csp_jump", "save", "load", "chapter_select", "rematch").
function api:allows(action)
    return handshake.allows(self:marker(), action)
end

function api:difficulties()
    return rules.difficulties(self.game.is_flag)
end

-- The menu's full row count when the core hid the location rows before the list drew (main.lua publishes it as
-- StoryStepsCore.LocationRows); nil when unknown.
function api:shared_rows_total()
    if self.shared_get then return self.shared_get("StoryStepsCore.LocationRows") end
    local ok, v = pcall(function() return ModRef:GetSharedVariable("StoryStepsCore.LocationRows") end)
    return ok and type(v) == "number" and v > 0 and v or nil
end

-- The menu's full row count: the larger of what this API recorded and what main.lua published (a count recorded from
-- a list the steps page had redrawn would be too small; 2026-11-30, the owner's test: 18, every step refused).
function api:full_rows()
    local a, b = self.rows_total, self:shared_rows_total()
    if a and b then return math.max(a, b) end
    return a or b
end

function api:context()
    return {catalogue = self.catalogue, game = self.game, marker = self:marker(), pak_installed = self:pak_installed(),
        rows_total = self:full_rows()}
end

function api:check(row, opts)
    return jump.check(self:context(), row, opts)
end

function api:jump(row, opts, on_done)
    return jump.run(self:context(), row, opts, on_done)
end

-- The game's own location jump (storysteps/locjump.lua, docs/LOCATION-JUMP.md). Needs the vanilla Chapter Select
-- menu open; the player answers its prompts.
function api:check_location(row, opts)
    return locjump.check(self:context(), row, opts)
end

function api:jump_via_location(row, opts, on_done)
    self.location_run = locjump.run(self:context(), row, opts, on_done)
    return self.location_run
end

-- End a location jump still waiting on the vanilla prompts (the player backed out to the menu). Reported to its
-- on_done as location_jump_cancelled; does nothing once the jump has begun.
function api:cancel_location_jump()
    if self.location_run then self.location_run.cancel() end
end

-- The menu shows one cell per StoryJump row, the pak's ones included. Call when Chapter Select opens: it records how
-- many rows the menu has (the check uses it) and shows only the vanilla chapters. Returns total, shown or nil, err.
function api:hide_location_rows()
    local g = self.game
    if not (g.cs_menu_open and g.cs_menu_open()) then return nil, "chapter_select_closed" end
    local total = g.cs_menu_rows()
    if not total then return nil, "no_chapter_list" end
    if total > locjump.VANILLA_ROWS then self.rows_total = total end
    self.cells_drawn = false -- Chapter Select (re)opened: the list holds every row again
    local ok, err = g.cs_menu_show_rows(locjump.VANILLA_ROWS)
    if not ok then return nil, err end
    -- The menu keeps the highlight of the row last pressed: after a location jump that is a pak row past the 14
    -- shown, and Down from there reaches hidden rows (2026-11-29, Evidence-20261129a: Chapter Select into Chapter 5
    -- loaded Zack's segment, progress 1). Bring it back to the current chapter's row (the first, when unknown).
    if g.cs_menu_selected and g.cs_menu_select then
        local sel = g.cs_menu_selected()
        -- Only a highlight known to be on a hidden row moves (an unread one is left alone: 2026-11-29 the read
        -- answered nothing and moving it then misled the menu walk).
        if type(sel) == "number" and sel >= locjump.VANILLA_ROWS then
            local ch = math.floor((tonumber(g.progress and g.progress()) or 0) / 1000)
            g.cs_menu_select((ch >= 1 and ch <= locjump.VANILLA_ROWS) and (ch - 1) or 0)
        end
    end
    return self.rows_total or total, locjump.VANILLA_ROWS
end

-- Show n cells of the menu's list and redraw them (Chapter Select Plus's steps page, which remaps the cells to a
-- chapter's step rows; n = 14 returns to the chapters). Records the full row count first, as hide_location_rows does.
-- select: the cell to highlight afterwards (the panel follows), or nil.
function api:show_cells(n, select)
    local g = self.game
    if not (g.cs_menu_open and g.cs_menu_open()) then return nil, "chapter_select_closed" end
    -- Only a list this API hasn't redrawn yet holds the full count: after a steps page it reports that page's cells
    -- (Chapter 4's 18), which once became the total and refused every later step (2026-11-30, the owner's test).
    local total = g.cs_menu_rows()
    if total and total > locjump.VANILLA_ROWS and not self.rows_total and not self.cells_drawn then
        self.rows_total = total
    end
    if not g.cs_menu_redraw then return nil, "no_redraw" end
    local ok, err = g.cs_menu_redraw(n, locjump.VANILLA_ROWS) -- more cells than that scroll (owner, 2026-11-26)
    if not ok then return nil, err end
    self.cells_drawn = true
    if select and g.cs_menu_select then g.cs_menu_select(select) end
    return n
end

return api
