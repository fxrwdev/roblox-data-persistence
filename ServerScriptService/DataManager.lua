--!strict
--[[
	DataManager  (ModuleScript)
	Location: ServerScriptService > DataManager

	The core of the persistence system. Generic, game-agnostic. Responsible for:
	  * Loading a player's profile with an atomic SESSION LOCK (UpdateAsync).
	  * Retry with exponential backoff on transient DataStore failures.
	  * Reconciling saved data against the default template (back-fills new fields).
	  * Running versioned migrations for breaking schema changes.
	  * Saving (with or without releasing the lock) and releasing on leave.

	Design notes
	------------
	Each player's record is stored under one key as:

		{
			Data     = <ProfileData>,          -- the actual gameplay data
			MetaData = {
				Version    = <number>,         -- schema version of Data
				LastSave   = <unix time>,
				SessionLock = {                -- nil when no server owns it
					JobId     = <string>,
					PlaceId   = <number>,
					Timestamp = <unix time>,   -- refreshed on every save
				},
			},
		}

	We use UpdateAsync (not Get/SetAsync) for BOTH acquiring and saving so the
	read-modify-write is atomic on the DataStore side. That's what makes the
	session lock reliable across servers.

	This module exposes a thin Profile object per player. Game-specific helpers
	(AddCoins, AddXP, ...) live in StatsAPI, keeping this module reusable.
--]]

local DataStoreService = game:GetService("DataStoreService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local DataConfig = require(ReplicatedStorage:WaitForChild("DataConfig"))

type ProfileData = DataConfig.ProfileData

-- A live, in-memory handle for one player's data while they're in this server.
export type Profile = {
	Player: Player,
	UserId: number,
	Data: ProfileData,
	IsActive: boolean, -- false once released; guards against late writes
}

local DataManager = {}

-- The single DataStore instance for this place.
local store = DataStoreService:GetDataStore(DataConfig.DataStoreName, DataConfig.DataStoreScope)

-- Active profiles, keyed by UserId. Source of truth for who is loaded here.
local profiles: { [number]: Profile } = {}

----------------------------------------------------------------------
-- Small utilities
----------------------------------------------------------------------

-- Deep copy a JSON-safe table (used to clone the default template per player).
local function deepCopy<T>(original: T): T
	if typeof(original) ~= "table" then
		return original
	end
	local copy = {}
	for key, value in pairs(original :: any) do
		copy[key] = deepCopy(value)
	end
	return (copy :: any) :: T
end

-- Recursively fill any missing keys in `data` from `template`. This is what lets
-- you add a new field to DataConfig.DefaultData and have existing players get it
-- automatically on their next load.
local function reconcile(data: { [any]: any }, template: { [any]: any })
	for key, templateValue in pairs(template) do
		if data[key] == nil then
			data[key] = if typeof(templateValue) == "table" then deepCopy(templateValue) else templateValue
		elseif typeof(templateValue) == "table" and typeof(data[key]) == "table" then
			reconcile(data[key], templateValue)
		end
	end
end

-- Generic retry wrapper with exponential backoff. Returns ok, result/err.
local function retryAsync<T>(label: string, callback: () -> T): (boolean, T?)
	local attempts = 0
	local ok: boolean = false
	local result: any = nil
	repeat
		attempts += 1
		ok, result = pcall(callback)
		if not ok then
			warn(("[DataManager] %s failed (attempt %d/%d): %s"):format(label, attempts, DataConfig.Retry.MaxAttempts, tostring(result)))
			if attempts < DataConfig.Retry.MaxAttempts then
				task.wait(DataConfig.Retry.BaseDelay * 2 ^ (attempts - 1))
			end
		end
	until ok or attempts >= DataConfig.Retry.MaxAttempts
	return ok, result
end

-- Is the given lock currently owned by a *different, still-live* server?
local function lockedByAnother(lock): boolean
	if not lock then
		return false
	end
	if lock.JobId == game.JobId then
		return false -- it's our own lock; safe to take/refresh
	end
	return (os.time() - lock.Timestamp) < DataConfig.Lock.ExpireSeconds
end

----------------------------------------------------------------------
-- Versioned migrations
----------------------------------------------------------------------
-- Each entry transforms data from version N to N+1. They run in order during
-- load if a player's stored Version is behind DataConfig.DataVersion.
--
-- Example (left here as a template / documentation):
--   [1] = function(data) data.NewField = 0 end,  -- migrate v1 -> v2
local Migrations: { [number]: (ProfileData) -> () } = {
	-- No breaking migrations needed yet for v1. Add them here as the schema grows.
}

local function runMigrations(data: ProfileData, fromVersion: number)
	for version = fromVersion, DataConfig.DataVersion - 1 do
		local migrate = Migrations[version]
		if migrate then
			local ok, err = pcall(migrate, data)
			if not ok then
				warn(("[DataManager] Migration v%d->v%d failed: %s"):format(version, version + 1, tostring(err)))
			end
		end
	end
end

----------------------------------------------------------------------
-- Lock acquisition (one attempt)
----------------------------------------------------------------------
-- Returns: ok (no DataStore error), acquired (we now hold the lock), record.
local function tryAcquire(key: string): (boolean, boolean, any)
	local acquired = false
	local record: any = nil

	local ok = retryAsync("UpdateAsync(acquire)", function()
		store:UpdateAsync(key, function(old)
			old = old
				or {
					Data = nil,
					MetaData = { Version = DataConfig.DataVersion, LastSave = 0, SessionLock = nil },
				}
			old.MetaData = old.MetaData or { Version = DataConfig.DataVersion, LastSave = 0, SessionLock = nil }

			if lockedByAnother(old.MetaData.SessionLock) then
				-- Another live server owns this. Abort the write (return nil) and
				-- let the caller wait + retry; the other server is likely about to
				-- release it (fast rejoin) or its lock will expire (crash).
				acquired = false
				return nil
			end

			-- Stamp our lock and commit.
			old.MetaData.SessionLock = {
				JobId = game.JobId,
				PlaceId = game.PlaceId,
				Timestamp = os.time(),
			}
			acquired = true
			record = old
			return old
		end)
	end)

	return ok, acquired, record
end

----------------------------------------------------------------------
-- Public: LoadProfile
----------------------------------------------------------------------
-- Loads (and locks) a player's data. Returns a Profile, or nil on failure.
-- The caller (PlayerDataHandler) decides how to handle nil (e.g. kick).
function DataManager.LoadProfile(player: Player): Profile?
	local userId = player.UserId
	local key = "Player_" .. userId

	-- Guard: already loaded in this server (shouldn't normally happen).
	if profiles[userId] then
		warn("[DataManager] Profile already loaded for " .. player.Name)
		return profiles[userId]
	end

	-- Try to acquire the session lock, retrying while it's held by a live server.
	local record: any = nil
	for attempt = 1, DataConfig.Lock.AcquireAttempts do
		if not player.Parent then
			-- Player left while we were waiting for the lock; abort cleanly.
			return nil
		end

		local ok, acquired, result = tryAcquire(key)
		if ok and acquired then
			record = result
			break
		elseif not ok then
			-- DataStore is erroring even after retries; give up for safety.
			warn("[DataManager] Could not reach DataStore to load " .. player.Name)
			return nil
		end

		-- Lock contested by another live server: wait and try again.
		warn(("[DataManager] %s's data is session-locked elsewhere; retry %d/%d")
			:format(player.Name, attempt, DataConfig.Lock.AcquireAttempts))
		task.wait(DataConfig.Lock.AcquireRetryDelay)
	end

	if not record then
		warn("[DataManager] Failed to acquire session lock for " .. player.Name)
		return nil
	end

	-- Build the working data: stored data, or a fresh copy of the template.
	local data: ProfileData
	if record.Data then
		data = record.Data
		runMigrations(data, record.MetaData.Version or 0)
	else
		data = deepCopy(DataConfig.DefaultData)
	end

	-- Back-fill any newly added template fields.
	reconcile(data :: any, DataConfig.DefaultData :: any)

	local profile: Profile = {
		Player = player,
		UserId = userId,
		Data = data,
		IsActive = true,
	}
	profiles[userId] = profile

	-- Light session-level housekeeping.
	profile.Data.Stats.JoinCount += 1

	print(("[DataManager] Loaded profile for %s (Level %d, %d coins)")
		:format(player.Name, data.Level, data.Coins))
	return profile
end

----------------------------------------------------------------------
-- Public: GetProfile
----------------------------------------------------------------------
function DataManager.GetProfile(player: Player): Profile?
	return profiles[player.UserId]
end

----------------------------------------------------------------------
-- Internal save (used by SaveProfile and ReleaseProfile)
----------------------------------------------------------------------
local function saveData(profile: Profile, releaseLock: boolean): boolean
	local key = "Player_" .. profile.UserId

	local ok = retryAsync("UpdateAsync(save)", function()
		store:UpdateAsync(key, function(old)
			old = old or { MetaData = {} }
			old.MetaData = old.MetaData or {}

			-- Safety: if another live server has taken the lock since we loaded
			-- (extremely rare), do NOT overwrite — that would clobber their data.
			if lockedByAnother(old.MetaData.SessionLock) then
				warn(("[DataManager] Lost session lock for %s; aborting save to avoid data loss")
					:format(profile.Player.Name))
				return nil
			end

			old.Data = profile.Data
			old.MetaData.Version = DataConfig.DataVersion
			old.MetaData.LastSave = os.time()
			old.MetaData.SessionLock = if releaseLock
				then nil
				else { JobId = game.JobId, PlaceId = game.PlaceId, Timestamp = os.time() }
			return old
		end)
	end)

	if ok then
		print(("[DataManager] %s %s for %s")
			:format(if releaseLock then "Saved & released" else "Saved", "data", profile.Player.Name))
	else
		warn("[DataManager] FAILED to save data for " .. profile.Player.Name)
	end
	return ok
end

----------------------------------------------------------------------
-- Public: SaveProfile (auto-save; keeps the lock)
----------------------------------------------------------------------
function DataManager.SaveProfile(player: Player): boolean
	local profile = profiles[player.UserId]
	if not profile or not profile.IsActive then
		return false
	end
	return saveData(profile, false)
end

----------------------------------------------------------------------
-- Public: ReleaseProfile (final save + release lock, on leave/shutdown)
----------------------------------------------------------------------
function DataManager.ReleaseProfile(player: Player): boolean
	local profile = profiles[player.UserId]
	if not profile then
		return false
	end
	profile.IsActive = false
	local ok = saveData(profile, true)
	profiles[player.UserId] = nil
	return ok
end

----------------------------------------------------------------------
-- Public: GetActiveProfiles (used by auto-save loop & BindToClose)
----------------------------------------------------------------------
function DataManager.GetActiveProfiles(): { [number]: Profile }
	return profiles
end

return DataManager
