-- The core's entry point for the two mods. Each mod has its own Lua state, so it loads the core as a library:
--
--   local core_dir = <ue4ss Mods folder> .. "StoryStepsCore\\"
--   package.path = core_dir .. "Scripts\\?.lua;" .. package.path
--   local core = require("storysteps.api").open{log = my_log, min_version = "0.1.0"}
--   if not core then ... end            -- missing or too old: say so, offer nothing
--   core:jump(row, opts, function(result) ... end)
--
-- The running StoryStepsCore mod (Scripts/main.lua) does the shared start-up duties; this library does the rest.
local util = require("storysteps.util")
local catalogue = require("storysteps.catalogue")
local handshake = require("storysteps.handshake")
local rules = require("storysteps.rules")
local jump = require("storysteps.jump")

local api = {}
api.__index = api
api.VERSION = "0.1.3"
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

function api:context()
    return {catalogue = self.catalogue, game = self.game, marker = self:marker(), pak_installed = self:pak_installed()}
end

function api:check(row, opts)
    return jump.check(self:context(), row, opts)
end

function api:jump(row, opts, on_done)
    return jump.run(self:context(), row, opts, on_done)
end

return api
