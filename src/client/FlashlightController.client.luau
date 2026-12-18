--[[
	FlashlightController  (StarterPlayerScripts.Client.FlashlightController)

	  [Q] Mag-Lite toggle (Adults / Investigators only; the server validates).
	      The server's replicated SpotLight on the head is what OTHER players
	      see. Locally, that one is hidden and a camera-aligned SpotLight is used
	      instead so the beam always points exactly where you look.

	  LookSync: reports the camera look vector ~8x/second. The server uses it
	  for every view-dependent check — flashlight beams (Tuck rescue, dissolving
	  Hob's duplicates), the Empty-Closet DotProduct turn check and Hob's
	  "is he being watched" lock-on.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Remotes)
local TargetRules = require(Shared.TargetRules)

local player = Players.LocalPlayer
local cfg = Config.Flashlight
local Attr = Constants.PlayerAttr

-- Local beam attached to an invisible part that follows the camera.
local beamPart = Instance.new("Part")
beamPart.Name = "LocalFlashlight"
beamPart.Anchored = true
beamPart.CanCollide = false
beamPart.CanQuery = false
beamPart.CanTouch = false
beamPart.Transparency = 1
beamPart.Size = Vector3.one * 0.2
local beam = Instance.new("SpotLight")
beam.Brightness = cfg.Brightness
beam.Range = cfg.Range
beam.Angle = cfg.Angle
beam.Color = cfg.Color
beam.Shadows = true
beam.Face = Enum.NormalId.Front
beam.Parent = beamPart

local function isOn(): boolean
	return player:GetAttribute(Attr.FlashlightOn) == true
end

ContextActionService:BindAction("HobFlashlight", function(_, inputState)
	if inputState ~= Enum.UserInputState.Begin then
		return Enum.ContextActionResult.Pass
	end
	if not cfg.AllowedRoles[TargetRules.getRole(player)] then
		return Enum.ContextActionResult.Pass
	end
	Remotes.FlashlightToggle:FireServer(not isOn())
	return Enum.ContextActionResult.Sink
end, true, cfg.Key, cfg.Gamepad)
ContextActionService:SetTitle("HobFlashlight", "LIGHT")

local function hideServerLight()
	local character = player.Character
	if not character then
		return
	end
	for _, item in character:GetDescendants() do
		if item:IsA("SpotLight") and item.Name == "HobFlashlight" then
			item.Enabled = false -- local override; others still see it
		end
	end
end

local lastSync = 0
local lastLook = Vector3.zero

RunService.RenderStepped:Connect(function()
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local on = isOn()
	if on then
		hideServerLight()
		beamPart.CFrame = camera.CFrame * CFrame.new(0.6, -0.5, -0.5)
		if beamPart.Parent ~= camera then
			beamPart.Parent = camera
		end
	elseif beamPart.Parent then
		beamPart.Parent = nil
	end

	local now = os.clock()
	local look = camera.CFrame.LookVector
	local changed = (look - lastLook).Magnitude > 0.002
	-- Send on change at LookSyncRate, and at least every second as a keep-alive
	-- (the server falls back to the character's facing after 1.5 s of silence).
	if (changed and now - lastSync >= 1 / Config.Player.LookSyncRate) or now - lastSync >= 1 then
		lastSync = now
		lastLook = look
		Remotes.LookSync:FireServer(look)
	end
end)
