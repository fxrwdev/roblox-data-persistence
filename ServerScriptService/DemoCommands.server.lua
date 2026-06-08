--!strict
--[[
	DemoCommands  (Script — runs on the server)
	Location: ServerScriptService > DemoCommands

	OPTIONAL. A tiny chat-command harness so you can demo the system live without
	building a whole game. Restricted to the place owner (and anyone in Studio)
	so it's safe to leave in while showcasing — it is NOT a real admin system.

	Commands (type them in chat):
		:coins <n>     -> add n coins (negative to remove)
		:xp <n>        -> add n XP (announces level-ups)
		:give <item>   -> add an item to your inventory
		:remove <item> -> remove an item from your inventory
		:data          -> print your full data table to the server output

	Remove this script in production.
--]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")

local StatsAPI = require(script.Parent:WaitForChild("StatsAPI"))
local DataManager = require(script.Parent:WaitForChild("DataManager"))

-- Only the game owner, or anyone testing in Studio, may use these.
local function isAuthorized(player: Player): boolean
	if RunService:IsStudio() then
		return true
	end
	return player.UserId == game.CreatorId
end

local function handleCommand(player: Player, message: string)
	if not isAuthorized(player) then
		return
	end

	-- Split "  :coins   100 " -> { ":coins", "100" }
	local args = {}
	for word in string.gmatch(message, "%S+") do
		table.insert(args, word)
	end
	local command = string.lower(args[1] or "")

	if command == ":coins" then
		local n = tonumber(args[2])
		if n then
			StatsAPI.AddCoins(player, n)
			print(("[Demo] %s -> %+d coins"):format(player.Name, n))
		end
	elseif command == ":xp" then
		local n = tonumber(args[2])
		if n and n >= 0 then
			local gained = StatsAPI.AddXP(player, n)
			if gained > 0 then
				print(("[Demo] %s leveled up %d time(s)!"):format(player.Name, gained))
			end
		end
	elseif command == ":give" then
		local item = args[2]
		if item then
			StatsAPI.AddItem(player, item)
			print(("[Demo] Gave %s a %s"):format(player.Name, item))
		end
	elseif command == ":remove" then
		local item = args[2]
		if item then
			local ok = StatsAPI.RemoveItem(player, item)
			print(("[Demo] Remove %s from %s: %s"):format(item, player.Name, tostring(ok)))
		end
	elseif command == ":data" then
		local data = StatsAPI.GetData(player)
		print(("[Demo] %s's data:"):format(player.Name))
		print(data)
	end
end

Players.PlayerAdded:Connect(function(player)
	player.Chatted:Connect(function(message)
		handleCommand(player, message)
	end)
end)
