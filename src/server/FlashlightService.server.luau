--[[
	FlashlightService  (ServerScriptService.Server.FlashlightService)

	Server authority for the Mag-Lite [Q]. Adults/Investigators only.
	  * Toggles a replicated SpotLight on the character (others see the beam).
	  * Answers "whose beam is on this point?" for:
	      - Tuck's 3.5 s head-clamp rescue window (TuckAIService)
	      - dissolving Hob's stationary shadow duplicates (HobAIService)
	Beam direction = the camera look vector the client reports via LookSync
	(PlayerState), origin = the character's head, with a line-of-sight raycast.

	PHASE 2: add an Attachment named "FlashlightAttachment" to the player
	character rig's hand if you want the beam to originate from the hand.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Remotes)
local TargetRules = require(Shared.TargetRules)
local SoundUtil = require(Shared.SoundUtil)

local Lib = script.Parent:WaitForChild("Lib")
local Services = require(Lib.Services)
local PlayerState = require(Lib.PlayerState)
local WorldQuery = require(Lib.WorldQuery)

local Attr = Constants.PlayerAttr
local cfg = Config.Flashlight

local Flashlight = {}

local lastToggle: { [Player]: number } = {}

local function getLight(player: Player, create: boolean): SpotLight?
	local character = player.Character
	if not character then
		return nil
	end
	local mount = character:FindFirstChild("FlashlightAttachment", true) or character:FindFirstChild("Head")
	if not mount then
		return nil
	end
	local light = mount:FindFirstChild("HobFlashlight") :: SpotLight?
	if not light and create then
		local created = Instance.new("SpotLight")
		created.Name = "HobFlashlight"
		created.Brightness = cfg.Brightness
		created.Range = cfg.Range
		created.Angle = cfg.Angle
		created.Color = cfg.Color
		created.Shadows = true
		created.Face = Enum.NormalId.Front
		created.Enabled = false
		created.Parent = mount
		light = created
	end
	return light
end

function Flashlight.isAllowed(player: Player): boolean
	return cfg.AllowedRoles[TargetRules.getRole(player)] == true and TargetRules.isActive(player)
end

function Flashlight.setOn(player: Player, on: boolean)
	on = on and Flashlight.isAllowed(player)
	if (player:GetAttribute(Attr.FlashlightOn) == true) == on then
		return
	end
	player:SetAttribute(Attr.FlashlightOn, on or nil)
	local light = getLight(player, on)
	if light then
		light.Enabled = on
	end
	local head = PlayerState.getHead(player)
	if head then
		SoundUtil.play("FlashlightClick", head, { Volume = 0.4, RollOffMaxDistance = 30 })
	end
end

function Flashlight.isOn(player: Player): boolean
	return player:GetAttribute(Attr.FlashlightOn) == true
end

-- Origin + direction of a player's beam, or nil when off.
function Flashlight.getBeam(player: Player): (Vector3?, Vector3?)
	if not Flashlight.isOn(player) then
		return nil, nil
	end
	local head = PlayerState.getHead(player)
	if not head then
		return nil, nil
	end
	return head.Position, PlayerState.getLookVector(player)
end

-- Does this player's beam illuminate `target`? (range + cone + line of sight)
function Flashlight.isBeamOn(player: Player, target: Vector3, ignore: { Instance }?): boolean
	local origin, direction = Flashlight.getBeam(player)
	if not origin or not direction then
		return false
	end
	local offset = target - origin
	local distance = offset.Magnitude
	if distance > cfg.Range or distance < 0.1 then
		return distance < 0.1
	end
	if direction:Dot(offset.Unit) < cfg.BeamDot then
		return false
	end
	return WorldQuery.hasLineOfSight(origin, target, ignore)
end

-- Every player whose beam is on `target`, optionally filtered.
function Flashlight.getBeamersOn(target: Vector3, filter: ((Player) -> boolean)?, ignore: { Instance }?): { Player }
	local result = {}
	for _, player in Players:GetPlayers() do
		if Flashlight.isOn(player) and (not filter or filter(player)) and Flashlight.isBeamOn(player, target, ignore) then
			table.insert(result, player)
		end
	end
	return result
end

Remotes.FlashlightToggle.OnServerEvent:Connect(function(player: Player, on: any)
	if type(on) ~= "boolean" then
		return
	end
	local now = os.clock()
	if now - (lastToggle[player] or 0) < 0.12 then
		return
	end
	lastToggle[player] = now
	Flashlight.setOn(player, on)
end)

local function watchPlayer(player: Player)
	-- Taken / role changes force the light off.
	local function recheck()
		if Flashlight.isOn(player) and not Flashlight.isAllowed(player) then
			player:SetAttribute(Attr.FlashlightOn, nil)
		end
		if not Flashlight.isOn(player) then
			local light = getLight(player, false)
			if light then
				light.Enabled = false
			end
		end
	end
	player:GetAttributeChangedSignal(Attr.Taken):Connect(recheck)
	player:GetAttributeChangedSignal(Attr.Role):Connect(recheck)
	player:GetAttributeChangedSignal(Attr.FlashlightOn):Connect(recheck)
	player.CharacterAdded:Connect(function()
		player:SetAttribute(Attr.FlashlightOn, nil)
	end)
end

Players.PlayerAdded:Connect(watchPlayer)
for _, player in Players:GetPlayers() do
	watchPlayer(player)
end
Players.PlayerRemoving:Connect(function(player)
	lastToggle[player] = nil
end)

Services.register("Flashlight", Flashlight)
