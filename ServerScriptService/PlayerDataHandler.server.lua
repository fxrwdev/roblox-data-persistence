--!strict
--[[
	PlayerDataHandler  (Script — runs on the server)
	Location: ServerScriptService > PlayerDataHandler

	Wires the DataManager into the player lifecycle:
	  * PlayerAdded     -> load + lock profile, push HUD. Kick if load fails.
	  * PlayerRemoving  -> final save + release lock.
	  * Auto-save loop  -> periodically save everyone (refreshes their locks).
	  * BindToClose     -> save everyone before the server shuts down.

	This is the only place that owns the join/leave flow, so the rules are all in
	one readable spot.
--]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local DataConfig = require(ReplicatedStorage:WaitForChild("DataConfig"))
local DataManager = require(script.Parent:WaitForChild("DataManager"))
local StatsAPI = require(script.Parent:WaitForChild("StatsAPI"))

-- Tracks the playtime start tick per user so we can accumulate Stats.Playtime.
local sessionStart: { [number]: number } = {}

----------------------------------------------------------------------
-- Join
----------------------------------------------------------------------
local function onPlayerAdded(player: Player)
	sessionStart[player.UserId] = os.clock()

	local profile = DataManager.LoadProfile(player)

	-- If the load failed (DataStore down, or another server still holds the
	-- lock), the safest thing is to kick rather than risk running with default
	-- data and overwriting their real save. The player can rejoin.
	if not profile then
		player:Kick(
			"Your data could not be loaded right now (it may be saving on another "
				.. "server). Please rejoin in a moment — your progress is safe."
		)
		return
	end

	-- Player may have left during the (possibly multi-second) load.
	if not player.Parent then
		DataManager.ReleaseProfile(player)
		return
	end

	-- Initial HUD push so the client shows real values immediately.
	StatsAPI.Sync(player)
end

----------------------------------------------------------------------
-- Leave
----------------------------------------------------------------------
local function onPlayerRemoving(player: Player)
	-- Bank this session's playtime before the final save.
	local profile = DataManager.GetProfile(player)
	if profile and sessionStart[player.UserId] then
		local elapsed = os.clock() - sessionStart[player.UserId]
		profile.Data.Stats.Playtime += math.floor(elapsed)
	end
	sessionStart[player.UserId] = nil

	DataManager.ReleaseProfile(player)
end

----------------------------------------------------------------------
-- Connect lifecycle events. Handle players who joined before this script ran
-- (e.g. during a fast Studio start) by iterating GetPlayers() too.
----------------------------------------------------------------------
Players.PlayerAdded:Connect(function(player)
	-- task.spawn so a slow load for one player never blocks others.
	task.spawn(onPlayerAdded, player)
end)
Players.PlayerRemoving:Connect(onPlayerRemoving)

for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(onPlayerAdded, player)
end

----------------------------------------------------------------------
-- Auto-save loop
----------------------------------------------------------------------
task.spawn(function()
	while true do
		task.wait(DataConfig.AutoSaveInterval)
		for _, profile in pairs(DataManager.GetActiveProfiles()) do
			-- Keep running playtime fresh so auto-saves persist it too.
			if sessionStart[profile.UserId] then
				local elapsed = os.clock() - sessionStart[profile.UserId]
				profile.Data.Stats.Playtime += math.floor(elapsed)
				sessionStart[profile.UserId] = os.clock()
			end
			-- task.spawn so one slow save doesn't delay the rest.
			task.spawn(DataManager.SaveProfile, profile.Player)
		end
	end
end)

----------------------------------------------------------------------
-- Server shutdown: save & release everyone. Roblox gives BindToClose up to ~30s.
-- We save in parallel and wait for all of them to finish.
----------------------------------------------------------------------
game:BindToClose(function()
	-- In Studio, DataStores are unavailable unless API access is enabled, and
	-- BindToClose fires on stop. Skip the wait in Studio to avoid a hang.
	if RunService:IsStudio() then
		return
	end

	local remaining = 0
	local done = Instance.new("BindableEvent")

	for _, profile in pairs(DataManager.GetActiveProfiles()) do
		remaining += 1
		task.spawn(function()
			DataManager.ReleaseProfile(profile.Player)
			remaining -= 1
			if remaining <= 0 then
				done:Fire()
			end
		end)
	end

	if remaining > 0 then
		done.Event:Wait()
	end
end)

print("[PlayerDataHandler] Data persistence system is running.")
