--[[
	CoverEyesController  (StarterPlayerScripts.Client.CoverEyesController)

	Hold [C] (gamepad L1 / mobile button) to cover your eyes.

	  VISION  Hands rise from the bottom of the screen with a dark vignette
	          (only thin slivers of light leak between the fingers).
	  AUDIO   An EqualizerSoundEffect — Roblox's low-pass — is faded in on the
	          SoundService.World group (every world sound is routed there), so
	          3D directional audio stays positional but turns dull and muffled.
	  SERVER  Each press/release is sent via Remotes.CoverEyes. The server owns
	          the result: releasing while Hob is locked on triggers his lunge.

	PHASE 2: set Config.Assets.Images.CoverHands to a hand-painted PNG of
	first-person hands; the procedural hands below are the Phase 1 stand-in.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ContextActionService = game:GetService("ContextActionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Remotes)
local HudTheme = require(Shared.HudTheme)
local SoundUtil = require(Shared.SoundUtil)

local player = Players.LocalPlayer
local cfg = Config.CoverEyes
local Attr = Constants.PlayerAttr

local wantCover = false
local alpha = 0 -- 0 = eyes open, 1 = fully covered

--------------------------------------------------------------------------------
-- Visuals (below the camcorder HUD: you are still recording)
--------------------------------------------------------------------------------
local gui = HudTheme.screenGui("CoverEyes", 5)

local darkness = HudTheme.frame({
	Name = "Darkness",
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Color3.new(0, 0, 0),
	BackgroundTransparency = 1,
})
darkness.Parent = gui

local handsRoot = HudTheme.frame({
	Name = "Hands",
	Size = UDim2.fromScale(1, 1),
	Position = UDim2.fromScale(0, 1),
	BackgroundTransparency = 1,
})
handsRoot.Parent = gui

local SKIN = Color3.fromRGB(52, 40, 36) -- backlit hands read as dark silhouettes

if Config.Assets.Images.CoverHands ~= "" then
	local image = Instance.new("ImageLabel")
	image.BackgroundTransparency = 1
	image.Image = Config.Assets.Images.CoverHands
	image.Size = UDim2.fromScale(1.1, 1.1)
	image.Position = UDim2.fromScale(-0.05, -0.05)
	image.ScaleType = Enum.ScaleType.Stretch
	image.Parent = handsRoot
else
	-- Procedural stand-in: two palms with four fingers each. Finger gaps let
	-- slivers of the scene through, so the player is "almost" blind.
	local function hand(side: number)
		local palm = HudTheme.frame({
			Name = side < 0 and "LeftHand" or "RightHand",
			AnchorPoint = Vector2.new(0.5, 0),
			Position = UDim2.fromScale(0.5 + side * 0.24, 0.42),
			Size = UDim2.fromScale(0.5, 0.62),
			BackgroundColor3 = SKIN,
			Rotation = side * -8,
		})
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0.18, 0)
		corner.Parent = palm
		local gradient = Instance.new("UIGradient")
		gradient.Color = ColorSequence.new(Color3.fromRGB(90, 72, 64), SKIN)
		gradient.Rotation = 90
		gradient.Parent = palm
		for i = 1, 4 do
			local finger = HudTheme.frame({
				Name = `Finger{i}`,
				AnchorPoint = Vector2.new(0.5, 1),
				Position = UDim2.fromScale(0.14 + (i - 1) * 0.24, 0.06),
				Size = UDim2.fromScale(0.205, 0.75 - math.abs(i - 2.5) * 0.12),
				BackgroundColor3 = SKIN,
			})
			local fingerCorner = Instance.new("UICorner")
			fingerCorner.CornerRadius = UDim.new(0.5, 0)
			fingerCorner.Parent = finger
			local fingerGradient = gradient:Clone()
			fingerGradient.Parent = finger
			finger.Parent = palm
		end
		palm.Parent = handsRoot
	end
	hand(-1)
	hand(1)
end

gui.Parent = player:WaitForChild("PlayerGui")

--------------------------------------------------------------------------------
-- Audio muffle
--------------------------------------------------------------------------------
local worldGroup = SoundUtil.getWorldGroup()
local muffle: EqualizerSoundEffect? = nil
local baseGroupVolume = 1
if worldGroup then
	baseGroupVolume = worldGroup.Volume
	local eq = Instance.new("EqualizerSoundEffect")
	eq.Name = "CoverEyesMuffle"
	eq.LowGain = 0
	eq.MidGain = 0
	eq.HighGain = 0
	eq.Priority = 10
	eq.Enabled = false
	eq.Parent = worldGroup
	muffle = eq

	-- Route any world sound that was not given a SoundGroup (local only).
	local function route(item: Instance)
		if item:IsA("Sound") and item.SoundGroup == nil then
			item.SoundGroup = worldGroup
		end
	end
	for _, item in workspace:GetDescendants() do
		route(item)
	end
	workspace.DescendantAdded:Connect(route)
end

--------------------------------------------------------------------------------
-- Input
--------------------------------------------------------------------------------
local function setWant(covering: boolean)
	if covering and player:GetAttribute(Attr.Taken) then
		covering = false
	end
	if wantCover == covering then
		return
	end
	wantCover = covering
	Remotes.CoverEyes:FireServer(covering)
end

ContextActionService:BindAction("HobCoverEyes", function(_, inputState)
	if inputState == Enum.UserInputState.Begin then
		setWant(true)
	elseif inputState == Enum.UserInputState.End or inputState == Enum.UserInputState.Cancel then
		setWant(false)
	end
	return Enum.ContextActionResult.Sink
end, true, cfg.Key, cfg.Gamepad)
ContextActionService:SetTitle("HobCoverEyes", "COVER")

-- Server-forced uncover (taken, dragged, respawn).
player:GetAttributeChangedSignal(Attr.CoveringEyes):Connect(function()
	if not player:GetAttribute(Attr.CoveringEyes) and wantCover then
		if player:GetAttribute(Attr.Taken) or player:GetAttribute(Attr.Dragged) then
			wantCover = false
		end
	end
end)

--------------------------------------------------------------------------------
-- Animation
--------------------------------------------------------------------------------
local function ease(t: number): number
	return t * t * (3 - 2 * t)
end

RunService.RenderStepped:Connect(function(dt)
	local target = wantCover and 1 or 0
	local rate = 1 / (wantCover and cfg.RaiseTime or cfg.LowerTime)
	if alpha < target then
		alpha = math.min(target, alpha + dt * rate)
	elseif alpha > target then
		alpha = math.max(target, alpha - dt * rate)
	end
	local e = ease(alpha)

	handsRoot.Position = UDim2.fromScale(0, 1 - e)
	darkness.BackgroundTransparency = 1 - e * cfg.MaxDarkness
	gui.Enabled = alpha > 0

	if muffle and worldGroup then
		muffle.Enabled = alpha > 0
		muffle.LowGain = cfg.MuffleLowGain * e
		muffle.MidGain = cfg.MuffleMidGain * e
		muffle.HighGain = cfg.MuffleHighGain * e
		worldGroup.Volume = baseGroupVolume * (1 - (1 - cfg.MuffleVolumeScale) * e)
	end
end)
