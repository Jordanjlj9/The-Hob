--[[
	Remotes  (ReplicatedStorage.Shared.Remotes)

	Single source of truth for every network channel. The server creates the
	instances inside ReplicatedStorage.HobRemotes the first time this module is
	required; clients wait for them. Usage:

		local Remotes = require(Shared.Remotes)
		Remotes.CoverEyes:FireServer(true)

	Every client -> server payload is validated by the receiving service.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local FOLDER_NAME = "HobRemotes"

local DEFINITIONS = {
	-- client -> server ---------------------------------------------------------
	CoverEyes = "RemoteEvent", -- (covering: boolean)
	FlashlightToggle = "RemoteEvent", -- (on: boolean)
	LookSync = "UnreliableRemoteEvent", -- (lookVector: Vector3) ~8 Hz camera direction

	-- server -> client ---------------------------------------------------------
	Jumpscare = "RemoteEvent", -- ({ kind, position?, duration?, timeout? })
	LureMessage = "RemoteEvent", -- ({ speaker, text, position, channel })
	DragState = "RemoteEvent", -- ({ victim, state, deadline?, tuck? })
	Notify = "RemoteEvent", -- ({ text, style?, duration? })
	BatteryRefill = "RemoteEvent", -- (amount: number)
}

local Remotes = {}

if RunService:IsServer() then
	local folder = ReplicatedStorage:FindFirstChild(FOLDER_NAME)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = FOLDER_NAME
		folder.Parent = ReplicatedStorage
	end
	for name, className in DEFINITIONS do
		local remote = folder:FindFirstChild(name)
		if not remote then
			local ok, created = pcall(Instance.new, className)
			if not ok then
				-- Older engines without UnreliableRemoteEvent: fall back to reliable.
				created = Instance.new("RemoteEvent")
			end
			created.Name = name
			created.Parent = folder
			remote = created
		end
		Remotes[name] = remote
	end
else
	local folder = ReplicatedStorage:WaitForChild(FOLDER_NAME)
	for name in DEFINITIONS do
		Remotes[name] = folder:WaitForChild(name)
	end
end

return Remotes
