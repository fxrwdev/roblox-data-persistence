--!strict
--[[
	DataConfig  (ModuleScript)
	Location: ReplicatedStorage > DataConfig

	Shared, read-only configuration for the data persistence system.

	This module is placed in ReplicatedStorage so that BOTH the server (which
	performs the actual DataStore reads/writes) and the client (which only needs
	the default template shape + the XP formula for its HUD) can require it.

	IMPORTANT: Nothing secret lives here. All real DataStore access happens on the
	server only. The client never touches DataStoreService.
--]]

local DataConfig = {}

-- The DataStore name + scope. Changing DataStoreName effectively wipes access to
-- old data (it points at a different store), so treat it as permanent once live.
DataConfig.DataStoreName = "PlayerData_v1"
DataConfig.DataStoreScope = "global"

-- Bump this whenever you change the SHAPE of the saved data in a breaking way and
-- add a matching migration in DataManager.Migrations. Used to run migrations.
DataConfig.DataVersion = 1

-- How often (seconds) the server auto-saves every active player's data.
-- 60-120s is a good balance between data safety and staying under DataStore limits.
DataConfig.AutoSaveInterval = 90

-- Session locking ----------------------------------------------------------
-- A "session lock" stamps each player's saved data with the server (JobId) that
-- currently owns it. This prevents two servers (e.g. on a fast rejoin/teleport)
-- from loading and saving the same data simultaneously and corrupting it.
DataConfig.Lock = {
	-- A lock older than this many seconds is considered abandoned (the owning
	-- server probably crashed) and may be safely stolen. The owning server
	-- refreshes its lock on every auto-save, so keep this comfortably larger
	-- than AutoSaveInterval.
	ExpireSeconds = 60 * 5,

	-- When loading, how many times we re-attempt to acquire a contested (but
	-- still-live) lock, waiting between each. Covers the normal fast-rejoin case
	-- where the previous server is in the middle of releasing the lock.
	AcquireAttempts = 8,
	AcquireRetryDelay = 4, -- seconds between acquire attempts
}

-- Retry policy for individual DataStore calls (exponential backoff).
DataConfig.Retry = {
	MaxAttempts = 5,
	BaseDelay = 1, -- seconds; doubles each attempt: 1, 2, 4, 8, 16
}

-- The default profile for a brand-new player. Every player's loaded data is
-- "reconciled" against this template, so adding a new field here automatically
-- back-fills it for existing players (see DataManager.reconcile).
--
-- Keep this to JSON-serialisable values only: numbers, strings, booleans, and
-- tables of those. No Instances, Vector3s, functions, NaN, inf, or mixed
-- array/dictionary tables.
export type ProfileData = {
	Coins: number,
	Level: number,
	XP: number,
	Inventory: { string },
	Stats: {
		Playtime: number, -- total seconds played across all sessions
		JoinCount: number,
	},
}

DataConfig.DefaultData = {
	Coins = 0,
	Level = 1,
	XP = 0,
	Inventory = {},
	Stats = {
		Playtime = 0,
		JoinCount = 0,
	},
} :: ProfileData

-- Pure XP curve, shared by server (level-up logic) and client (HUD progress bar)
-- so the two never disagree. Returns the XP required to advance FROM `level` to
-- the next level.
function DataConfig.RequiredXP(level: number): number
	return 100 + (level - 1) * 50
end

-- Name of the RemoteEvent the server uses to push a player's stats to their
-- client HUD. Created at runtime by the Replication module (server side).
DataConfig.StatsSyncRemoteName = "StatsSync"

return DataConfig
