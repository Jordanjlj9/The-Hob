--[[
	CamcorderController  (StarterPlayerScripts.Client.CamcorderController)

	The 1998 Hi-8 camcorder viewfinder every player sees through.

	  ● REC        red blinker, top-left, with SP tape counter
	  Timestamp    "PM 11:47:02 / OCT.30 1998" bottom-right. Follows the game
	               clock (workspace ClockMinutes) and tape date (TapeDate); falls
	               back to the real local time in the year Config.Camcorder.TapeYear.
	  [F] NIGHT-SHOT  green/monochrome ColorCorrection + exposure boost + a local
	               IR lamp that only this player sees. Drains the AA battery;
	               an empty battery forces it off. AA pickups refill (BatteryRefill).
	  INTERFERENCE meter + full-screen static/tracking noise. Spikes near Hob,
	               Tuck, Hob's duplicates and closets Hob is folded into, and on
	               jumpscares (local "StaticBurst" attribute set by EntityFXController).

	Readable at Graphics Quality Level 1: everything is flat 2D UI, the IR lamp
	is a plain PointLight, and no post-processing beyond ColorCorrection is used.

	PHASE 2: set Config.Assets.Images.StaticNoise / Scanlines for textured noise.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")
local CollectionService = game:GetService("CollectionService")
local ContextActionService = game:GetService("ContextActionService")
local SoundService = game:GetService("SoundService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Remotes)
local HudTheme = require(Shared.HudTheme)
local SoundUtil = require(Shared.SoundUtil)

local player = Players.LocalPlayer
local cfg = Config.Camcorder
local Tags = Constants.Tags
local GameAttr = Constants.GameAttr

local battery = cfg.BatteryMax
local nightShot = false
local staticLevel = 0
local recordingStarted = os.clock()
local baseExposure: number? = nil

--------------------------------------------------------------------------------
-- GUI
--------------------------------------------------------------------------------
local gui = HudTheme.screenGui("CamcorderHUD", 10)

-- Viewfinder corner brackets.
local function bracket(anchor: Vector2, position: UDim2)
	local holder = HudTheme.frame({
		Name = "Bracket",
		AnchorPoint = anchor,
		Position = position,
		Size = UDim2.fromOffset(46, 46),
		BackgroundTransparency = 1,
	})
	local horizontal = HudTheme.frame({
		Size = UDim2.new(1, 0, 0, 3),
		Position = UDim2.fromScale(0, anchor.Y),
		AnchorPoint = Vector2.new(0, anchor.Y),
		BackgroundTransparency = 0.15,
	})
	local vertical = HudTheme.frame({
		Size = UDim2.new(0, 3, 1, 0),
		Position = UDim2.fromScale(anchor.X, 0),
		AnchorPoint = Vector2.new(anchor.X, 0),
		BackgroundTransparency = 0.15,
	})
	horizontal.Parent = holder
	vertical.Parent = holder
	holder.Parent = gui
end
bracket(Vector2.new(0, 0), UDim2.fromScale(0.04, 0.05))
bracket(Vector2.new(1, 0), UDim2.fromScale(0.96, 0.05))
bracket(Vector2.new(0, 1), UDim2.fromScale(0.04, 0.95))
bracket(Vector2.new(1, 1), UDim2.fromScale(0.96, 0.95))

local recLabel = HudTheme.label({
	Name = "Rec",
	Text = "● REC",
	TextColor3 = HudTheme.Rec,
	TextXAlignment = Enum.TextXAlignment.Left,
	Position = UDim2.fromScale(0.065, 0.075),
	Size = UDim2.fromScale(0.16, 0.05),
})
recLabel.Parent = gui

local counterLabel = HudTheme.label({
	Name = "TapeCounter",
	Text = "SP  0:00:00",
	TextXAlignment = Enum.TextXAlignment.Left,
	Position = UDim2.fromScale(0.065, 0.125),
	Size = UDim2.fromScale(0.16, 0.035),
	MaxTextSize = 24,
})
counterLabel.Parent = gui

local titleLabel = HudTheme.label({
	Name = "TapeTitle",
	TextXAlignment = Enum.TextXAlignment.Left,
	TextColor3 = HudTheme.Dim,
	Position = UDim2.fromScale(0.065, 0.165),
	Size = UDim2.fromScale(0.5, 0.03),
	MaxTextSize = 20,
})
titleLabel.Parent = gui

local timeLabel = HudTheme.label({
	Name = "Time",
	TextXAlignment = Enum.TextXAlignment.Right,
	AnchorPoint = Vector2.new(1, 1),
	Position = UDim2.fromScale(0.935, 0.87),
	Size = UDim2.fromScale(0.25, 0.045),
})
timeLabel.Parent = gui

local dateLabel = HudTheme.label({
	Name = "Date",
	TextXAlignment = Enum.TextXAlignment.Right,
	AnchorPoint = Vector2.new(1, 1),
	Position = UDim2.fromScale(0.935, 0.92),
	Size = UDim2.fromScale(0.25, 0.045),
})
dateLabel.Parent = gui

local nightShotLabel = HudTheme.label({
	Name = "NightShot",
	Text = "NIGHTSHOT",
	TextColor3 = HudTheme.NightShot,
	TextXAlignment = Enum.TextXAlignment.Left,
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.fromScale(0.065, 0.92),
	Size = UDim2.fromScale(0.2, 0.04),
	Visible = false,
})
nightShotLabel.Parent = gui

local hintLabel = HudTheme.label({
	Name = "Hints",
	Text = "[F] NIGHTSHOT   [C] COVER EYES   [Q] LIGHT",
	TextColor3 = HudTheme.Dim,
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.fromScale(0.5, 0.965),
	Size = UDim2.fromScale(0.5, 0.025),
	MaxTextSize = 16,
	TextTransparency = 0.3,
})
hintLabel.Parent = gui

-- AA battery: 4 cells, top-right.
local batteryFrame = HudTheme.frame({
	Name = "Battery",
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.fromScale(0.935, 0.08),
	Size = UDim2.fromOffset(72, 26),
	BackgroundTransparency = 1,
})
batteryFrame.Parent = gui
local batteryOutline = Instance.new("UIStroke")
batteryOutline.Color = HudTheme.Text
batteryOutline.Thickness = 2
local batteryBody = HudTheme.frame({
	Size = UDim2.new(1, -8, 1, 0),
	BackgroundTransparency = 1,
})
batteryOutline.Parent = batteryBody
batteryBody.Parent = batteryFrame
local batteryTip = HudTheme.frame({
	AnchorPoint = Vector2.new(1, 0.5),
	Position = UDim2.fromScale(1, 0.5),
	Size = UDim2.new(0, 6, 0.45, 0),
})
batteryTip.Parent = batteryFrame
local batteryCells = {}
for i = 1, 4 do
	local cell = HudTheme.frame({
		Position = UDim2.new((i - 1) / 4, 3, 0, 3),
		Size = UDim2.new(0.25, -5, 1, -6),
	})
	cell.Parent = batteryBody
	batteryCells[i] = cell
end
local batteryWarn = HudTheme.label({
	Name = "BatteryWarning",
	Text = "REPLACE BATTERY",
	TextColor3 = HudTheme.Danger,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.fromScale(0.935, 0.125),
	Size = UDim2.fromScale(0.22, 0.03),
	MaxTextSize = 20,
	Visible = false,
})
batteryWarn.Parent = gui

-- Interference meter: 10 segments, left side.
local meterLabel = HudTheme.label({
	Name = "InterferenceLabel",
	Text = "INTERFERENCE",
	TextXAlignment = Enum.TextXAlignment.Left,
	TextColor3 = HudTheme.Dim,
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.fromScale(0.065, 0.835),
	Size = UDim2.fromScale(0.16, 0.025),
	MaxTextSize = 16,
})
meterLabel.Parent = gui
local meter = HudTheme.frame({
	Name = "InterferenceMeter",
	AnchorPoint = Vector2.new(0, 1),
	Position = UDim2.fromScale(0.065, 0.87),
	Size = UDim2.fromOffset(150, 12),
	BackgroundTransparency = 1,
})
meter.Parent = gui
local meterSegments = {}
for i = 1, 10 do
	local segment = HudTheme.frame({
		Position = UDim2.new((i - 1) / 10, 1, 0, 0),
		Size = UDim2.new(0.1, -3, 1, 0),
		BackgroundTransparency = 0.8,
	})
	segment.Parent = meter
	meterSegments[i] = segment
end

-- Static overlay: optional noise texture + procedural tracking bars.
local staticLayer = HudTheme.frame({
	Name = "Static",
	Size = UDim2.fromScale(1, 1),
	BackgroundTransparency = 1,
	ZIndex = 0,
})
staticLayer.Parent = gui
local noiseImage: ImageLabel? = nil
if Config.Assets.Images.StaticNoise ~= "" then
	local image = Instance.new("ImageLabel")
	image.Name = "Noise"
	image.BackgroundTransparency = 1
	image.Image = Config.Assets.Images.StaticNoise
	image.ScaleType = Enum.ScaleType.Tile
	image.TileSize = UDim2.fromOffset(256, 256)
	image.Size = UDim2.new(1, 256, 1, 256)
	image.ImageTransparency = 1
	image.ZIndex = 0
	image.Parent = staticLayer
	noiseImage = image
end
if Config.Assets.Images.Scanlines ~= "" then
	local scan = Instance.new("ImageLabel")
	scan.Name = "Scanlines"
	scan.BackgroundTransparency = 1
	scan.Image = Config.Assets.Images.Scanlines
	scan.ScaleType = Enum.ScaleType.Tile
	scan.TileSize = UDim2.fromOffset(4, 4)
	scan.Size = UDim2.fromScale(1, 1)
	scan.ImageTransparency = 0.85
	scan.ZIndex = 0
	scan.Parent = staticLayer
else
	-- Cheap procedural scanlines.
	for i = 0, 47 do
		local line = HudTheme.frame({
			Position = UDim2.fromScale(0, i / 48),
			Size = UDim2.new(1, 0, 0, 1),
			BackgroundColor3 = Color3.new(0, 0, 0),
			BackgroundTransparency = 0.88,
			ZIndex = 0,
		})
		line.Parent = staticLayer
	end
end
local trackingBars = {}
for i = 1, 14 do
	local bar = HudTheme.frame({
		Name = "Tracking",
		Size = UDim2.new(1, 0, 0, 3),
		BackgroundColor3 = Color3.fromRGB(230, 230, 230),
		BackgroundTransparency = 1,
		ZIndex = 0,
	})
	bar.Parent = staticLayer
	trackingBars[i] = bar
end
local snowFlash = HudTheme.frame({
	Name = "Snow",
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Color3.fromRGB(200, 200, 200),
	BackgroundTransparency = 1,
	ZIndex = 0,
})
snowFlash.Parent = staticLayer

gui.Parent = player:WaitForChild("PlayerGui")

--------------------------------------------------------------------------------
-- Night-Shot
--------------------------------------------------------------------------------
local nightCorrection = Instance.new("ColorCorrectionEffect")
nightCorrection.Name = "HobNightShot"
nightCorrection.Enabled = false
nightCorrection.Saturation = -1
nightCorrection.Contrast = 0.25
nightCorrection.Brightness = 0.08
nightCorrection.TintColor = cfg.NightShotTint
nightCorrection.Parent = Lighting

local lampPart = Instance.new("Part")
lampPart.Name = "NightShotLamp"
lampPart.Anchored = true
lampPart.CanCollide = false
lampPart.CanQuery = false
lampPart.CanTouch = false
lampPart.Transparency = 1
lampPart.Size = Vector3.one * 0.2
local lamp = Instance.new("PointLight")
lamp.Range = cfg.NightShotLampRange
lamp.Brightness = cfg.NightShotLampBrightness
lamp.Color = Color3.fromRGB(210, 255, 215)
lamp.Shadows = false
lamp.Enabled = false
lamp.Parent = lampPart

local function setNightShot(on: boolean)
	if on and battery <= 0 then
		on = false
		SoundUtil.play("CamcorderBeep", nil, { Volume = 0.3 })
	end
	if nightShot == on then
		return
	end
	nightShot = on
	nightCorrection.Enabled = on
	lamp.Enabled = on
	lampPart.Parent = on and workspace.CurrentCamera or nil
	nightShotLabel.Visible = on
	if on then
		baseExposure = Lighting.ExposureCompensation
		Lighting.ExposureCompensation = (baseExposure :: number) + cfg.NightShotExposureBoost
	elseif baseExposure then
		Lighting.ExposureCompensation = baseExposure
		baseExposure = nil
	end
	SoundUtil.play("CamcorderBeep", nil, { Volume = 0.25 })
end

ContextActionService:BindAction("HobNightShot", function(_, inputState)
	if inputState == Enum.UserInputState.Begin then
		setNightShot(not nightShot)
	end
	return Enum.ContextActionResult.Sink
end, true, cfg.NightShotKey, cfg.NightShotGamepad)
ContextActionService:SetTitle("HobNightShot", "NIGHT")

Remotes.BatteryRefill.OnClientEvent:Connect(function(amount: number)
	if type(amount) == "number" then
		battery = math.clamp(battery + amount, 0, cfg.BatteryMax)
	end
end)

-- Tape changes reset Lighting on the server; re-apply the night-shot boost on top.
Lighting:GetPropertyChangedSignal("ExposureCompensation"):Connect(function()
	if nightShot and baseExposure then
		local expected = baseExposure + cfg.NightShotExposureBoost
		if math.abs(Lighting.ExposureCompensation - expected) > 0.01 then
			baseExposure = Lighting.ExposureCompensation
			Lighting.ExposureCompensation = baseExposure + cfg.NightShotExposureBoost
		end
	end
end)

--------------------------------------------------------------------------------
-- Static sources
--------------------------------------------------------------------------------
local function sourceLevel(position: Vector3, from: Vector3, range: number, weight: number): number
	local distance = (position - from).Magnitude
	return math.clamp(1 - distance / range, 0, 1) * weight
end

local function computeStatic(cameraPos: Vector3): number
	local level = 0
	local ranges, weights = cfg.StaticRange, cfg.StaticWeight
	for _, model in CollectionService:GetTagged(Tags.HobEntity) do
		if model:IsA("Model") and model:IsDescendantOf(workspace) then
			level = math.max(level, sourceLevel(model:GetPivot().Position, cameraPos, ranges.Hob, weights.Hob))
		end
	end
	for _, model in CollectionService:GetTagged(Tags.TuckEntity) do
		if model:IsA("Model") and model:IsDescendantOf(workspace) then
			level = math.max(level, sourceLevel(model:GetPivot().Position, cameraPos, ranges.Tuck, weights.Tuck))
		end
	end
	for _, model in CollectionService:GetTagged(Tags.HobDuplicate) do
		if model:IsA("Model") and model:IsDescendantOf(workspace) then
			level = math.max(level, sourceLevel(model:GetPivot().Position, cameraPos, ranges.HobDuplicate, weights.HobDuplicate))
		end
	end
	for _, closet in CollectionService:GetTagged(Tags.AmbushCloset) do
		if closet:IsA("Model") and closet:GetAttribute("State") == Constants.ClosetState.HobInside then
			level = math.max(level, sourceLevel(closet:GetPivot().Position, cameraPos, ranges.HobCloset, weights.HobCloset))
		end
	end
	local burst = player:GetAttribute("StaticBurst")
	if type(burst) == "number" and os.clock() < burst then
		level = 1
	end
	return level
end

local hiss: Sound? = SoundUtil.play("StaticHiss", nil, { Looped = true, Volume = 0 })

--------------------------------------------------------------------------------
-- Formatting
--------------------------------------------------------------------------------
local MONTHS = { "JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC" }

local function formatClock(): (string, string)
	local minutes = workspace:GetAttribute(GameAttr.Clock)
	local hour, minute, second
	if type(minutes) == "number" then
		local total = math.floor(minutes * 60)
		hour = math.floor(total / 3600) % 24
		minute = math.floor(total / 60) % 60
		second = total % 60
	else
		local now = os.date("*t")
		hour, minute, second = now.hour, now.min, now.sec
	end
	local suffix = hour >= 12 and "PM" or "AM"
	local hour12 = hour % 12
	if hour12 == 0 then
		hour12 = 12
	end
	local timeText = string.format("%s %2d:%02d:%02d", suffix, hour12, minute, second)

	local date = workspace:GetAttribute(GameAttr.TapeDate)
	if type(date) ~= "string" or date == "" then
		local now = os.date("*t")
		date = string.format("%s.%02d %d", MONTHS[now.month], now.day, cfg.TapeYear)
	end
	return timeText, date
end

--------------------------------------------------------------------------------
-- Frame loop
--------------------------------------------------------------------------------
local lastStaticSample = 0
local targetStatic = 0

RunService.RenderStepped:Connect(function(dt)
	local now = os.clock()
	local camera = workspace.CurrentCamera

	-- REC blink + counter.
	recLabel.TextTransparency = (now % cfg.RecBlinkPeriod) < cfg.RecBlinkPeriod * 0.55 and 0 or 1
	local elapsed = math.floor(now - recordingStarted)
	counterLabel.Text = string.format("SP %2d:%02d:%02d", elapsed // 3600, (elapsed // 60) % 60, elapsed % 60)

	local timeText, dateText = formatClock()
	timeLabel.Text = timeText
	dateLabel.Text = dateText
	local title = workspace:GetAttribute(GameAttr.TapeTitle)
	titleLabel.Text = type(title) == "string" and title or ""

	-- Battery.
	local drain = cfg.IdleDrainPerSecond + (nightShot and cfg.NightShotDrainPerSecond or 0)
	battery = math.max(0, battery - drain * dt)
	if battery <= 0 and nightShot then
		setNightShot(false)
	end
	local fraction = battery / cfg.BatteryMax
	local low = battery <= cfg.LowBatteryThreshold
	for i, cell in batteryCells do
		cell.Visible = fraction > (i - 1) / 4 + 0.001
		cell.BackgroundColor3 = low and HudTheme.Danger or HudTheme.Text
	end
	batteryWarn.Visible = low and (now % 1) < 0.6
	batteryWarn.Text = battery <= 0 and "REPLACE BATTERY" or "BATTERY LOW"

	-- Night-Shot lamp follows the lens.
	if nightShot and camera then
		lampPart.CFrame = camera.CFrame * CFrame.new(0, 0, -1)
	end

	-- Interference (sampled at 10 Hz, smoothed per frame).
	if camera and now - lastStaticSample > 0.1 then
		lastStaticSample = now
		targetStatic = computeStatic(camera.CFrame.Position)
	end
	staticLevel += (targetStatic - staticLevel) * math.clamp(dt * cfg.StaticSmoothing, 0, 1)

	local lit = math.floor(staticLevel * 10 + 0.5)
	for i, segment in meterSegments do
		local on = i <= lit
		segment.BackgroundTransparency = on and 0.05 or 0.8
		segment.BackgroundColor3 = i <= 5 and HudTheme.NightShot or (i <= 8 and HudTheme.Warning or HudTheme.Danger)
	end

	-- Full-screen noise.
	local intensity = staticLevel
	for index, bar in trackingBars do
		if math.random() < intensity * 0.9 and index <= 2 + math.floor(intensity * 12) then
			bar.Position = UDim2.fromScale(0, math.random())
			bar.Size = UDim2.new(1, 0, 0, math.random(1, 2 + math.floor(intensity * 10)))
			bar.BackgroundTransparency = 0.85 - intensity * 0.6 * math.random()
		else
			bar.BackgroundTransparency = 1
		end
	end
	snowFlash.BackgroundTransparency = 1 - math.clamp((intensity - 0.55) * 0.5 * math.random(), 0, 0.35)
	if noiseImage then
		noiseImage.ImageTransparency = 1 - intensity * 0.75
		noiseImage.Position = UDim2.fromOffset(-math.random(0, 255), -math.random(0, 255))
	end
	if hiss then
		hiss.Volume = intensity * 0.6
	end
	-- Slight HUD jitter at high interference sells the tape warble.
	local jitter = intensity > 0.6 and (math.random() - 0.5) * intensity * 6 or 0
	gui.Enabled = true
	recLabel.Position = UDim2.new(0.065, jitter, 0.075, 0)
end)

-- Expose the battery to other local scripts (read-only, local attribute).
task.spawn(function()
	while true do
		player:SetAttribute("CamcorderBattery", math.floor(battery))
		player:SetAttribute("NightShotOn", nightShot or nil)
		task.wait(0.5)
	end
end)

-- Reset Night-Shot if the player is taken into the dark.
player:GetAttributeChangedSignal(Constants.PlayerAttr.Taken):Connect(function()
	if player:GetAttribute(Constants.PlayerAttr.Taken) then
		setNightShot(false)
	end
end)

-- The tape hiss is the camcorder's own audio: keep it 2D and out of the World
-- group so Cover-Your-Eyes does not muffle it.
if hiss then
	(hiss :: any).SoundGroup = nil
	hiss.Parent = SoundService
end
