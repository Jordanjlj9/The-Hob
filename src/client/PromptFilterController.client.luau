--[[
	PromptFilterController  (StarterPlayerScripts.Client.PromptFilterController)

	Role-aware ProximityPrompts. Any prompt carrying the attributes
	  ForRole  "Kid" | "Adult,Investigator" | ...   (comma-separated)
	  Active   bool
	is enabled locally only when it is Active AND the local player's Role is
	listed. Kids never see "Childproof", Adults never see "Unlock", etc.
	The server still re-validates the role on every trigger — this is UX only.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Constants = require(Shared.Constants)

local player = Players.LocalPlayer
local tracked: { [ProximityPrompt]: boolean } = {}

local function roleAllowed(forRole: string): boolean
	local role = player:GetAttribute(Constants.PlayerAttr.Role)
	if type(role) ~= "string" then
		return false
	end
	for entry in string.gmatch(forRole, "[^,%s]+") do
		if entry == role then
			return true
		end
	end
	return false
end

local function apply(prompt: ProximityPrompt)
	local forRole = prompt:GetAttribute("ForRole")
	if type(forRole) ~= "string" then
		return
	end
	prompt.Enabled = prompt:GetAttribute("Active") == true and roleAllowed(forRole)
end

local function track(instance: Instance)
	if not instance:IsA("ProximityPrompt") then
		return
	end
	local item = instance :: ProximityPrompt
	if tracked[item] or item:GetAttribute("ForRole") == nil then
		return
	end
	tracked[item] = true
	apply(item)
	item:GetAttributeChangedSignal("Active"):Connect(function()
		apply(item)
	end)
	item:GetAttributeChangedSignal("ForRole"):Connect(function()
		apply(item)
	end)
	item.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			tracked[item] = nil
		end
	end)
end

for _, item in workspace:GetDescendants() do
	track(item)
end
workspace.DescendantAdded:Connect(function(item)
	-- Attributes may arrive a frame after the instance replicates.
	task.defer(track, item)
end)

player:GetAttributeChangedSignal(Constants.PlayerAttr.Role):Connect(function()
	for prompt in tracked do
		apply(prompt)
	end
end)
