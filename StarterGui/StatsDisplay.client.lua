--!strict
--[[
	StatsDisplay  (LocalScript — runs on the client)
	Location: StarterGui > StatsDisplay

	Builds a small HUD in code (so there's nothing to assemble by hand) and keeps
	it in sync with the server via the StatsSync RemoteEvent. Display only — it
	never sends anything to the server, and the server is always the source of
	truth for the real values.
--]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local DataConfig = require(ReplicatedStorage:WaitForChild("DataConfig"))
local remote = ReplicatedStorage:WaitForChild(DataConfig.StatsSyncRemoteName)

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

----------------------------------------------------------------------
-- Build the HUD
----------------------------------------------------------------------
local screenGui = Instance.new("ScreenGui")
screenGui.Name = "StatsDisplay"
screenGui.ResetOnSpawn = false
screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
screenGui.Parent = playerGui

local frame = Instance.new("Frame")
frame.Name = "Panel"
frame.AnchorPoint = Vector2.new(0, 0)
frame.Position = UDim2.new(0, 16, 0, 16)
frame.Size = UDim2.new(0, 240, 0, 150)
frame.BackgroundColor3 = Color3.fromRGB(25, 27, 34)
frame.BackgroundTransparency = 0.1
frame.BorderSizePixel = 0
frame.Parent = screenGui

local corner = Instance.new("UICorner")
corner.CornerRadius = UDim.new(0, 10)
corner.Parent = frame

local padding = Instance.new("UIPadding")
padding.PaddingTop = UDim.new(0, 12)
padding.PaddingLeft = UDim.new(0, 14)
padding.PaddingRight = UDim.new(0, 14)
padding.Parent = frame

local layout = Instance.new("UIListLayout")
layout.SortOrder = Enum.SortOrder.LayoutOrder
layout.Padding = UDim.new(0, 8)
layout.Parent = frame

-- Helper to make a left-aligned text label.
local function makeLabel(order: number, size: number): TextLabel
	local label = Instance.new("TextLabel")
	label.LayoutOrder = order
	label.Size = UDim2.new(1, 0, 0, size)
	label.BackgroundTransparency = 1
	label.Font = Enum.Font.GothamMedium
	label.TextSize = size - 4
	label.TextColor3 = Color3.fromRGB(235, 238, 245)
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.Text = ""
	label.Parent = frame
	return label
end

local title = makeLabel(1, 22)
title.Font = Enum.Font.GothamBold
title.Text = "Stats"
title.TextColor3 = Color3.fromRGB(255, 255, 255)

local levelLabel = makeLabel(2, 20)
local coinsLabel = makeLabel(3, 20)
local inventoryLabel = makeLabel(4, 20)

-- XP progress bar.
local xpBarBg = Instance.new("Frame")
xpBarBg.LayoutOrder = 5
xpBarBg.Size = UDim2.new(1, 0, 0, 18)
xpBarBg.BackgroundColor3 = Color3.fromRGB(45, 48, 58)
xpBarBg.BorderSizePixel = 0
xpBarBg.Parent = frame
do
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 6)
	c.Parent = xpBarBg
end

local xpBarFill = Instance.new("Frame")
xpBarFill.Size = UDim2.new(0, 0, 1, 0)
xpBarFill.BackgroundColor3 = Color3.fromRGB(90, 200, 120)
xpBarFill.BorderSizePixel = 0
xpBarFill.Parent = xpBarBg
do
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 6)
	c.Parent = xpBarFill
end

local xpText = Instance.new("TextLabel")
xpText.Size = UDim2.new(1, 0, 1, 0)
xpText.BackgroundTransparency = 1
xpText.Font = Enum.Font.GothamMedium
xpText.TextSize = 12
xpText.TextColor3 = Color3.fromRGB(255, 255, 255)
xpText.Text = ""
xpText.Parent = xpBarBg

----------------------------------------------------------------------
-- Update the HUD from a data snapshot pushed by the server
----------------------------------------------------------------------
local function render(data)
	if typeof(data) ~= "table" then
		return
	end

	levelLabel.Text = "Level: " .. tostring(data.Level)
	coinsLabel.Text = "Coins: " .. tostring(data.Coins)

	local itemCount = if typeof(data.Inventory) == "table" then #data.Inventory else 0
	inventoryLabel.Text = "Items: " .. tostring(itemCount)

	local required = DataConfig.RequiredXP(data.Level)
	local ratio = math.clamp((data.XP or 0) / math.max(1, required), 0, 1)
	xpBarFill.Size = UDim2.new(ratio, 0, 1, 0)
	xpText.Text = ("XP %d / %d"):format(data.XP or 0, required)
end

remote.OnClientEvent:Connect(render)
