--!strict
--[[
	StatsAPI  (ModuleScript)
	Location: ServerScriptService > StatsAPI

	Game-specific convenience layer on top of the generic DataManager. This is
	what the rest of your game calls to change a player's stats. It:
	  * reads the live Profile from DataManager,
	  * mutates the data safely (with validation),
	  * and pushes an updated snapshot to the client HUD.

	Keeping gameplay rules here (coins, XP/level curve, inventory) means the
	DataManager stays reusable across projects.

	Usage from any server script:
		local StatsAPI = require(game.ServerScriptService.StatsAPI)
		StatsAPI.AddCoins(player, 100)
		local ok = StatsAPI.TrySpendCoins(player, 50)
		local levelsGained = StatsAPI.AddXP(player, 80)
		StatsAPI.AddItem(player, "Sword")
--]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local DataConfig = require(ReplicatedStorage:WaitForChild("DataConfig"))
local DataManager = require(script.Parent:WaitForChild("DataManager"))
local Replication = require(script.Parent:WaitForChild("Replication"))

local StatsAPI = {}

-- Fetch the live data table, or nil if the player's profile isn't loaded yet.
local function getData(player: Player)
	local profile = DataManager.GetProfile(player)
	return profile and profile.Data or nil
end

-- Push the latest snapshot to the player's HUD.
local function sync(player: Player)
	local data = getData(player)
	if data then
		Replication.Push(player, data)
	end
end

-- Public so PlayerDataHandler can do an initial HUD push right after load.
StatsAPI.Sync = sync
StatsAPI.GetData = getData

----------------------------------------------------------------------
-- Coins
----------------------------------------------------------------------
function StatsAPI.AddCoins(player: Player, amount: number): boolean
	assert(type(amount) == "number" and amount == amount, "amount must be a number") -- amount==amount rejects NaN
	local data = getData(player)
	if not data then
		return false
	end
	data.Coins = math.max(0, math.floor(data.Coins + amount))
	sync(player)
	return true
end

-- Returns true only if the player could afford it (and the coins were spent).
function StatsAPI.TrySpendCoins(player: Player, cost: number): boolean
	assert(type(cost) == "number" and cost >= 0, "cost must be a non-negative number")
	local data = getData(player)
	if not data or data.Coins < cost then
		return false
	end
	data.Coins -= cost
	sync(player)
	return true
end

----------------------------------------------------------------------
-- XP / Levels
----------------------------------------------------------------------
-- Adds XP and rolls over into levels using the shared curve. Returns how many
-- levels were gained (0 if none).
function StatsAPI.AddXP(player: Player, amount: number): number
	assert(type(amount) == "number" and amount >= 0, "amount must be a non-negative number")
	local data = getData(player)
	if not data then
		return 0
	end

	data.XP += math.floor(amount)
	local levelsGained = 0

	-- Roll the XP bar over as many times as needed (handles big XP grants).
	while data.XP >= DataConfig.RequiredXP(data.Level) do
		data.XP -= DataConfig.RequiredXP(data.Level)
		data.Level += 1
		levelsGained += 1
	end

	sync(player)
	return levelsGained
end

----------------------------------------------------------------------
-- Inventory
----------------------------------------------------------------------
function StatsAPI.HasItem(player: Player, itemId: string): boolean
	local data = getData(player)
	if not data then
		return false
	end
	return table.find(data.Inventory, itemId) ~= nil
end

function StatsAPI.AddItem(player: Player, itemId: string): boolean
	assert(type(itemId) == "string" and itemId ~= "", "itemId must be a non-empty string")
	local data = getData(player)
	if not data then
		return false
	end
	table.insert(data.Inventory, itemId)
	sync(player)
	return true
end

function StatsAPI.RemoveItem(player: Player, itemId: string): boolean
	local data = getData(player)
	if not data then
		return false
	end
	local index = table.find(data.Inventory, itemId)
	if not index then
		return false
	end
	table.remove(data.Inventory, index)
	sync(player)
	return true
end

return StatsAPI
