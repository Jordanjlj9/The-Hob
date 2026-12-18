--[[
	EntityFXController  (StarterPlayerScripts.Client.EntityFXController)

	Every client-side horror effect driven by the server:

	  Jumpscare  HobLunge   static burst + Hob's face flash + camera kick + sting
	             Startle    small static burst + shake (witnesses)
	             Disorient  wobbling FOV + static (Adults at zero sanity)
	             BehindYou  Empty-Closet trap: breathing behind you. The moment
	                        your camera turns to face him (DotProduct check,
	                        mirrored on the server) he lunges.
	  LureMessage  voice-mimicry subtitle + local 3D voice at the source
	  DragState    Tuck's clamp: victim overlay / teammates' rescue prompt with
	               the 3.5 s countdown
	  Taken        fade to dark + spectate teammates (click / R1 to cycle)
	  HiddenIn     closet hiding camera looking out through the louvers

	Content rating: Moderate — flashes, static and darkness only. No blood/gore.
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local ContextActionService = game:GetService("ContextActionService")
local CollectionService = game:GetService("CollectionService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Remotes)
local HudTheme = require(Shared.HudTheme)
local SoundUtil = require(Shared.SoundUtil)
local TargetRules = require(Shared.TargetRules)

local player = Players.LocalPlayer
local Attr = Constants.PlayerAttr

local gui = HudTheme.screenGui("EntityFX", 30)

--------------------------------------------------------------------------------
-- Shared effect helpers
--------------------------------------------------------------------------------
local function staticBurst(seconds: number)
	local current = player:GetAttribute("StaticBurst")
	local untilTime = os.clock() + seconds
	if type(current) ~= "number" or current < untilTime then
		player:SetAttribute("StaticBurst", untilTime)
	end
end

local shakeUntil, shakeMagnitude = 0, 0
local function shake(seconds: number, magnitude: number)
	shakeUntil = math.max(shakeUntil, os.clock() + seconds)
	shakeMagnitude = math.max(shakeMagnitude, magnitude)
end

RunService:BindToRenderStep("HobCameraShake", Enum.RenderPriority.Camera.Value + 1, function()
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	local remaining = shakeUntil - os.clock()
	if remaining <= 0 then
		shakeMagnitude = 0
		return
	end
	local m = shakeMagnitude * math.clamp(remaining * 2, 0, 1)
	camera.CFrame *= CFrame.Angles(math.rad((math.random() - 0.5) * m), math.rad((math.random() - 0.5) * m), 0)
end)

-- Full-screen flash layer.
local flash = HudTheme.frame({
	Name = "Flash",
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Color3.new(0, 0, 0),
	BackgroundTransparency = 1,
})
flash.Parent = gui

local face: ImageLabel? = nil
if Config.Assets.Images.HobJumpscareFace ~= "" then
	local image = Instance.new("ImageLabel")
	image.Name = "HobFace"
	image.BackgroundTransparency = 1
	image.Image = Config.Assets.Images.HobJumpscareFace
	image.AnchorPoint = Vector2.new(0.5, 0.5)
	image.Position = UDim2.fromScale(0.5, 0.5)
	image.Size = UDim2.fromScale(0.6, 0.9)
	image.ImageTransparency = 1
	image.ScaleType = Enum.ScaleType.Fit
	image.Parent = flash
	face = image
end

local function lungeFlash()
	staticBurst(Config.Camcorder.StaticBurstSeconds)
	shake(0.6, 6)
	SoundUtil.play("JumpscareSting", nil, { Volume = 1 })
	flash.BackgroundTransparency = 0.05
	if face then
		face.ImageTransparency = 0
		face.Size = UDim2.fromScale(0.35, 0.55)
		TweenService:Create(face, TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Size = UDim2.fromScale(0.75, 1.1),
		}):Play()
	end
	task.delay(0.45, function()
		TweenService:Create(flash, TweenInfo.new(0.4), { BackgroundTransparency = 1 }):Play()
		if face then
			TweenService:Create(face, TweenInfo.new(0.3), { ImageTransparency = 1 }):Play()
		end
	end)
end

--------------------------------------------------------------------------------
-- Jumpscares
--------------------------------------------------------------------------------
local behindActive = false
local behindPlayed = false

local function runBehindYou(position: Vector3, timeout: number, dot: number)
	behindActive = true
	behindPlayed = false
	staticBurst(0.25)
	local started = os.clock()
	while behindActive and os.clock() - started < timeout do
		local camera = workspace.CurrentCamera
		if camera then
			local toHob = position - camera.CFrame.Position
			if toHob.Magnitude > 0.01 and camera.CFrame.LookVector:Dot(toHob.Unit) >= dot then
				behindPlayed = true
				lungeFlash()
				break
			end
		end
		RunService.RenderStepped:Wait()
	end
	behindActive = false
end

local disorientUntil = 0
local baseFov: number? = nil

Remotes.Jumpscare.OnClientEvent:Connect(function(payload: { [string]: any })
	if type(payload) ~= "table" then
		return
	end
	local kind = payload.kind
	if kind == "HobLunge" then
		lungeFlash()
	elseif kind == "Startle" then
		staticBurst(0.4)
		shake(0.3, 2)
	elseif kind == "Disorient" then
		disorientUntil = os.clock() + (payload.duration or 4)
		staticBurst(1.2)
	elseif kind == "BehindYou" and typeof(payload.position) == "Vector3" then
		task.spawn(runBehindYou, payload.position, payload.timeout or 7, payload.dot or 0.55)
	elseif kind == "BehindYouResolve" then
		behindActive = false
		if payload.turned and not behindPlayed then
			lungeFlash()
		elseif not payload.turned then
			staticBurst(0.3) -- he was there. You never looked.
		end
		behindPlayed = false
	end
end)

RunService.RenderStepped:Connect(function()
	local camera = workspace.CurrentCamera
	if not camera then
		return
	end
	if os.clock() < disorientUntil then
		baseFov = baseFov or camera.FieldOfView
		camera.FieldOfView = (baseFov :: number) + math.sin(os.clock() * 3) * 9
	elseif baseFov then
		camera.FieldOfView = baseFov
		baseFov = nil
	end
end)

--------------------------------------------------------------------------------
-- Voice-mimicry lures
--------------------------------------------------------------------------------
local subtitle = HudTheme.label({
	Name = "Subtitle",
	Font = HudTheme.SubtitleFont,
	AnchorPoint = Vector2.new(0.5, 1),
	Position = UDim2.fromScale(0.5, 0.78),
	Size = UDim2.fromScale(0.7, 0.05),
	TextTransparency = 1,
	TextStrokeTransparency = 1,
	MaxTextSize = 26,
})
subtitle.Parent = gui
local subtitleToken = 0

Remotes.LureMessage.OnClientEvent:Connect(function(payload: { [string]: any })
	if type(payload) ~= "table" or type(payload.text) ~= "string" then
		return
	end
	subtitleToken += 1
	local token = subtitleToken
	local speaker = tostring(payload.speaker or "???")
	if payload.channel == "Walkie" then
		subtitle.Text = `[WALKIE] {speaker:upper()}: "{payload.text}"`
		subtitle.TextColor3 = HudTheme.NightShot
	else
		subtitle.Text = `{speaker}: "{payload.text}"`
		subtitle.TextColor3 = HudTheme.Text
	end
	subtitle.TextTransparency = 0
	subtitle.TextStrokeTransparency = 0.3
	if typeof(payload.position) == "Vector3" then
		SoundUtil.play("MimicVoice", payload.position, { Volume = 0.8, RollOffMaxDistance = Config.Hob.MimicHearingRange })
	end
	task.delay(5, function()
		if subtitleToken == token then
			TweenService:Create(subtitle, TweenInfo.new(0.8), { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		end
	end)
end)

--------------------------------------------------------------------------------
-- Tuck drag / rescue window
--------------------------------------------------------------------------------
local dragPanel = HudTheme.frame({
	Name = "DragPanel",
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.fromScale(0.5, 0.2),
	Size = UDim2.fromScale(0.5, 0.09),
	BackgroundTransparency = 1,
	Visible = false,
})
dragPanel.Parent = gui
local dragText = HudTheme.label({
	Size = UDim2.fromScale(1, 0.6),
	TextColor3 = HudTheme.Danger,
	MaxTextSize = 28,
})
dragText.Parent = dragPanel
local dragBarBack = HudTheme.frame({
	Position = UDim2.fromScale(0.1, 0.75),
	Size = UDim2.fromScale(0.8, 0.15),
	BackgroundColor3 = Color3.new(0, 0, 0),
	BackgroundTransparency = 0.4,
})
dragBarBack.Parent = dragPanel
local dragBar = HudTheme.frame({
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = HudTheme.Danger,
})
dragBar.Parent = dragBarBack

local victimVeil = HudTheme.frame({
	Name = "DraggedVeil",
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Color3.new(0, 0, 0),
	BackgroundTransparency = 1,
})
victimVeil.Parent = gui

local activeDrag: { victim: Player, deadline: number }? = nil

Remotes.DragState.OnClientEvent:Connect(function(payload: { [string]: any })
	if type(payload) ~= "table" or typeof(payload.victim) ~= "Instance" then
		return
	end
	local victim = payload.victim :: Player
	if payload.state == "Start" then
		activeDrag = { victim = victim, deadline = payload.deadline or (workspace:GetServerTimeNow() + Config.Tuck.RescueWindow) }
		if victim == player then
			staticBurst(0.8)
			shake(0.5, 4)
			dragText.Text = "HE HAS YOU — SCREAM FOR A LIGHT"
		else
			dragText.Text = `[Q] SHINE YOUR LIGHT IN HIS FACE — SAVE {victim.DisplayName:upper()}`
		end
		local relevant = victim == player
			or (TargetRules.areTeammates(player, victim) and not player:GetAttribute(Attr.Taken))
		dragPanel.Visible = relevant
	else
		if activeDrag and activeDrag.victim == victim then
			activeDrag = nil
			dragPanel.Visible = false
			victimVeil.BackgroundTransparency = 1
		end
		local name = victim == player and "YOU WERE" or `{victim.DisplayName:upper()} WAS`
		if payload.state == "Rescued" or payload.state == "Claimed" then
			subtitleToken += 1
			local rescued = payload.state == "Rescued"
			subtitle.Text = rescued and `{name} PULLED FREE` or `{name} PULLED INTO THE DARK`
			subtitle.TextColor3 = rescued and HudTheme.NightShot or HudTheme.Danger
			subtitle.TextTransparency = 0
			local token = subtitleToken
			task.delay(4, function()
				if subtitleToken == token then
					subtitle.TextTransparency = 1
				end
			end)
		end
	end
end)

RunService.RenderStepped:Connect(function()
	local drag = activeDrag
	if not drag then
		return
	end
	local remaining = math.max(0, drag.deadline - workspace:GetServerTimeNow())
	local fraction = remaining / Config.Tuck.RescueWindow
	dragBar.Size = UDim2.fromScale(fraction, 1)
	if drag.victim == player then
		victimVeil.BackgroundTransparency = 0.25 + fraction * 0.6
	end
end)

--------------------------------------------------------------------------------
-- Taken: darkness + spectate
--------------------------------------------------------------------------------
local takenVeil = HudTheme.frame({
	Name = "TakenVeil",
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Color3.new(0, 0, 0),
	BackgroundTransparency = 1,
	Visible = false,
})
takenVeil.Parent = gui
local takenText = HudTheme.label({
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.fromScale(0.5, 0.3),
	Size = UDim2.fromScale(0.6, 0.06),
	Text = "TAKEN INTO THE DARK",
	TextColor3 = HudTheme.Danger,
})
takenText.Parent = takenVeil
local spectateText = HudTheme.label({
	AnchorPoint = Vector2.new(0.5, 0),
	Position = UDim2.fromScale(0.5, 0.37),
	Size = UDim2.fromScale(0.6, 0.035),
	TextColor3 = HudTheme.Dim,
	MaxTextSize = 20,
})
spectateText.Parent = takenVeil

local spectateIndex = 0

local function spectateNext()
	local candidates = {}
	for _, other in Players:GetPlayers() do
		if other ~= player and TargetRules.isActive(other) then
			table.insert(candidates, other)
		end
	end
	local camera = workspace.CurrentCamera
	if #candidates == 0 or not camera then
		spectateText.Text = "NOBODY LEFT TO WATCH"
		return
	end
	spectateIndex = spectateIndex % #candidates + 1
	local target = candidates[spectateIndex]
	local humanoid = target.Character and target.Character:FindFirstChildOfClass("Humanoid")
	if humanoid then
		camera.CameraType = Enum.CameraType.Custom
		camera.CameraSubject = humanoid
		spectateText.Text = `WATCHING {target.DisplayName:upper()}  —  [CLICK] NEXT`
	end
end

local function restoreCamera()
	local camera = workspace.CurrentCamera
	local humanoid = player.Character and player.Character:FindFirstChildOfClass("Humanoid")
	if camera then
		camera.CameraType = Enum.CameraType.Custom
		if humanoid then
			camera.CameraSubject = humanoid
		end
	end
end

local function onTakenChanged()
	local taken = player:GetAttribute(Attr.Taken) == true
	takenVeil.Visible = taken
	if taken then
		takenText.Text = player:GetAttribute(Attr.TakenBy) == "Tuck" and "DRAGGED INTO THE DARK" or "TAKEN INTO THE DARK"
		takenVeil.BackgroundTransparency = 0
		TweenService:Create(takenVeil, TweenInfo.new(2.5), { BackgroundTransparency = 0.55 }):Play()
		staticBurst(1.5)
		ContextActionService:BindAction("HobSpectateNext", function(_, inputState)
			if inputState == Enum.UserInputState.Begin then
				spectateNext()
			end
			return Enum.ContextActionResult.Sink
		end, false, Enum.UserInputType.MouseButton1, Enum.KeyCode.ButtonR1, Enum.UserInputType.Touch)
		task.delay(1.2, spectateNext)
	else
		ContextActionService:UnbindAction("HobSpectateNext")
		restoreCamera()
	end
end
player:GetAttributeChangedSignal(Attr.Taken):Connect(onTakenChanged)

--------------------------------------------------------------------------------
-- Closet hiding view (looking out through the louvers)
--------------------------------------------------------------------------------
local louvers = HudTheme.frame({
	Name = "Louvers",
	Size = UDim2.fromScale(1, 1),
	BackgroundTransparency = 1,
	Visible = false,
})
louvers.Parent = gui
for i = 0, 17 do
	local slat = HudTheme.frame({
		Position = UDim2.fromScale(0, i / 18),
		Size = UDim2.new(1, 0, 1 / 18, -6),
		BackgroundColor3 = Color3.fromRGB(14, 10, 8),
		BackgroundTransparency = 0.04,
	})
	slat.Parent = louvers
end

local hiddenCloset: Model? = nil

local function findCloset(id: string): Model?
	for _, closet in CollectionService:GetTagged(Constants.Tags.AmbushCloset) do
		if closet:GetAttribute("ClosetId") == id and closet:IsA("Model") then
			return closet
		end
	end
	return nil
end

local function onHiddenChanged()
	local id = player:GetAttribute(Attr.HiddenIn)
	hiddenCloset = type(id) == "string" and findCloset(id) or nil
	louvers.Visible = hiddenCloset ~= nil
	if not hiddenCloset and not player:GetAttribute(Attr.Taken) then
		restoreCamera()
	end
end
player:GetAttributeChangedSignal(Attr.HiddenIn):Connect(onHiddenChanged)

RunService:BindToRenderStep("HobClosetView", Enum.RenderPriority.Camera.Value, function()
	local closet = hiddenCloset
	local camera = workspace.CurrentCamera
	if not closet or not camera or player:GetAttribute(Attr.Taken) then
		return
	end
	local interior = closet:FindFirstChild("Interior")
	local origin: CFrame
	if interior and interior:IsA("BasePart") then
		origin = interior.CFrame
	elseif interior and interior:IsA("Attachment") then
		origin = interior.WorldCFrame
	else
		origin = closet:GetBoundingBox()
	end
	local out = closet:GetPivot().LookVector
	local eye = origin.Position + Vector3.new(0, 1.5, 0)
	local sway = Vector3.new(math.sin(os.clock() * 0.7) * 0.04, math.sin(os.clock() * 1.3) * 0.03, 0)
	camera.CameraType = Enum.CameraType.Scriptable
	camera.CFrame = CFrame.lookAt(eye, eye + out + sway)
end)

player.CharacterAdded:Connect(function()
	hiddenCloset = nil
	louvers.Visible = false
	activeDrag = nil
	dragPanel.Visible = false
	victimVeil.BackgroundTransparency = 1
	task.defer(onTakenChanged)
end)

gui.Parent = player:WaitForChild("PlayerGui")
