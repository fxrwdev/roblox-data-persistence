--!strict
--[[
	Replication  (ModuleScript)
	Location: ServerScriptService > Replication

	Tiny helper that owns the RemoteEvent used to push a player's stats down to
	their client HUD. Kept separate so both StatsAPI and PlayerDataHandler can
	trigger a push without depending on each other.

	Security note: this is SERVER -> CLIENT only. The client never sends data up
	through this remote, so there's nothing to validate/exploit here. The client
	treats whatever it receives as display-only.
--]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local DataConfig = require(ReplicatedStorage:WaitForChild("DataConfig"))

local Replication = {}

-- Create (once) the RemoteEvent the client listens on. Doing it from code means
-- the person setting this up doesn't have to manually add the instance.
local remote = ReplicatedStorage:FindFirstChild(DataConfig.StatsSyncRemoteName)
if not remote then
	remote = Instance.new("RemoteEvent")
	remote.Name = DataConfig.StatsSyncRemoteName
	remote.Parent = ReplicatedStorage
end

-- Push a snapshot of the player's data to their client.
function Replication.Push(player: Player, data: any)
	-- We send a shallow snapshot; the client uses it for display only.
	remote:FireClient(player, data)
end

return Replication
