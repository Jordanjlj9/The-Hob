--[[
	PlayerState  (ServerScriptService.Server.Lib.PlayerState)

	Shared server-side helpers for player status. Owns:
	  * Sanity (attribute), with passive regen and safe-room regen
	  * Walk-speed modifiers (cover eyes, stun, drag) combined as a minimum
	  * "Taken into the dark" / release (the Moderate-rating replacement for death)
	  * Camera look vectors reported by clients (LookSync) for server-side
	    DotProduct checks (Empty-Closet turn, Hob being watched)
	  * SafeRoom volume membership (InSafeRoom attribute)

	The update loop starts the first time this module is required.
]]

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Remotes)
local Signal = require(Shared.Signal)

local Attr = Constants.PlayerAttr

local PlayerState = {}

PlayerState.PlayerTaken = Signal.new() -- (player, cause: "Hob"|"Tuck")
PlayerState.PlayerReleased = Signal.new() -- (player)

local speedModifiers: { [Player]: { [string]: number } } = {}
local lookVectors: { [Player]: Vector3 } = {}
local lastLookSync: { [Player]: number } = {}

--------------------------------------------------------------------------------
-- Character helpers
--------------------------------------------------------------------------------
function PlayerState.getRoot(player: Player): BasePart?
	local character = player.Character
	return character and (character:FindFirstChild("HumanoidRootPart") :: BasePart?)
end

function PlayerState.getHumanoid(player: Player): Humanoid?
	local character = player.Character
	return character and character:FindFirstChildOfClass("Humanoid")
end

function PlayerState.getHead(player: Player): BasePart?
	local character = player.Character
	return character and ((character:FindFirstChild("Head") or character:FindFirstChild("HumanoidRootPart")) :: BasePart?)
end

function PlayerState.getActivePlayers(predicate: ((Player) -> boolean)?): { Player }
	local list = {}
	for _, player in Players:GetPlayers() do
		if not predicate or predicate(player) then
			table.insert(list, player)
		end
	end
	return list
end

--------------------------------------------------------------------------------
-- Walk speed modifiers: the lowest active modifier wins.
--------------------------------------------------------------------------------
local function applySpeed(player: Player)
	local humanoid = PlayerState.getHumanoid(player)
	if not humanoid then
		return
	end
	local speed = Config.Player.WalkSpeed
	local modifiers = speedModifiers[player]
	if modifiers then
		for _, value in modifiers do
			speed = math.min(speed, value)
		end
	end
	humanoid.WalkSpeed = speed
end

function PlayerState.setSpeedModifier(player: Player, key: string, speed: number?)
	local modifiers = speedModifiers[player]
	if not modifiers then
		modifiers = {}
		speedModifiers[player] = modifiers
	end
	(modifiers :: any)[key] = speed -- nil removes the modifier
	applySpeed(player)
end

function PlayerState.clearSpeedModifiers(player: Player)
	speedModifiers[player] = {}
	applySpeed(player)
end

--------------------------------------------------------------------------------
-- Sanity
--------------------------------------------------------------------------------
function PlayerState.getSanity(player: Player): number
	return player:GetAttribute(Attr.Sanity) or Config.Sanity.Max
end

function PlayerState.setSanity(player: Player, value: number)
	player:SetAttribute(Attr.Sanity, math.clamp(value, 0, Config.Sanity.Max))
end

-- Returns the new sanity value.
function PlayerState.addSanity(player: Player, delta: number): number
	local value = math.clamp(PlayerState.getSanity(player) + delta, 0, Config.Sanity.Max)
	player:SetAttribute(Attr.Sanity, value)
	return value
end

--------------------------------------------------------------------------------
-- Taken into the dark (spectator) / release
--------------------------------------------------------------------------------
function PlayerState.isTaken(player: Player): boolean
	return player:GetAttribute(Attr.Taken) == true
end

function PlayerState.takeIntoDarkness(player: Player, cause: string)
	if PlayerState.isTaken(player) then
		return
	end
	player:SetAttribute(Attr.Taken, true)
	player:SetAttribute(Attr.TakenBy, cause)
	player:SetAttribute(Attr.HiddenIn, nil)
	player:SetAttribute(Attr.Dragged, nil)
	player:SetAttribute(Attr.HobLockedOn, nil)
	player:SetAttribute(Attr.CoveringEyes, nil)
	player:SetAttribute(Attr.FlashlightOn, nil)

	local root = PlayerState.getRoot(player)
	if root and player.Character then
		root.Anchored = true
		player.Character:PivotTo(Config.Player.LimboCFrame)
	end
	PlayerState.setSpeedModifier(player, "Taken", 0)
	PlayerState.PlayerTaken:Fire(player, cause)
end

function PlayerState.release(player: Player, at: CFrame?)
	if not PlayerState.isTaken(player) then
		return
	end
	player:SetAttribute(Attr.Taken, nil)
	player:SetAttribute(Attr.TakenBy, nil)
	PlayerState.setSanity(player, Config.Sanity.DisorientResetTo)
	PlayerState.setSpeedModifier(player, "Taken", nil)

	local root = PlayerState.getRoot(player)
	if root and player.Character then
		if at then
			player.Character:PivotTo(at)
		end
		root.Anchored = false
		pcall(function()
			root:SetNetworkOwner(player)
		end)
	end
	PlayerState.PlayerReleased:Fire(player)
end

-- Full reset used between rounds / tapes.
function PlayerState.resetForRound(player: Player)
	for _, name in { Attr.Taken, Attr.TakenBy, Attr.HiddenIn, Attr.Dragged, Attr.HobLockedOn, Attr.CoveringEyes, Attr.FlashlightOn, Attr.HobInvited } do
		player:SetAttribute(name, nil)
	end
	PlayerState.setSanity(player, Config.Sanity.Max)
	PlayerState.clearSpeedModifiers(player)
	local root = PlayerState.getRoot(player)
	if root then
		root.Anchored = false
	end
end

--------------------------------------------------------------------------------
-- Look vectors (camera direction reported by LookSync)
--------------------------------------------------------------------------------
function PlayerState.getLookVector(player: Player): Vector3
	local look = lookVectors[player]
	if look and os.clock() - (lastLookSync[player] or 0) < 1.5 then
		return look
	end
	local root = PlayerState.getRoot(player)
	return root and root.CFrame.LookVector or Vector3.zAxis
end

-- Is `position` inside this player's view cone?
function PlayerState.isLookingAt(player: Player, position: Vector3, minDot: number): boolean
	local head = PlayerState.getHead(player)
	if not head then
		return false
	end
	local offset = position - head.Position
	if offset.Magnitude < 0.01 then
		return true
	end
	return PlayerState.getLookVector(player):Dot(offset.Unit) >= minDot
end

Remotes.LookSync.OnServerEvent:Connect(function(player: Player, look: any)
	if typeof(look) ~= "Vector3" then
		return
	end
	local magnitude = look.Magnitude
	if magnitude < 0.5 or magnitude > 1.5 or magnitude ~= magnitude then
		return -- reject NaN / non-unit garbage
	end
	local now = os.clock()
	if now - (lastLookSync[player] or 0) < (1 / (Config.Player.LookSyncRate * 2)) then
		return -- rate limit
	end
	lastLookSync[player] = now
	lookVectors[player] = look.Unit
end)

--------------------------------------------------------------------------------
-- Safe rooms
--------------------------------------------------------------------------------
function PlayerState.isPointInSafeRoom(position: Vector3): boolean
	for _, volume in CollectionService:GetTagged(Constants.Tags.SafeRoom) do
		if volume:IsA("BasePart") and volume:IsDescendantOf(workspace) then
			local localPos = volume.CFrame:PointToObjectSpace(position)
			local half = volume.Size / 2
			if math.abs(localPos.X) <= half.X and math.abs(localPos.Y) <= half.Y and math.abs(localPos.Z) <= half.Z then
				return true
			end
		end
	end
	return false
end

--------------------------------------------------------------------------------
-- Lifecycle + regen loop
--------------------------------------------------------------------------------
local function onPlayerAdded(player: Player)
	speedModifiers[player] = {}
	PlayerState.setSanity(player, Config.Sanity.Max)
	player.CharacterAdded:Connect(function()
		task.defer(applySpeed, player)
	end)
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end

Players.PlayerRemoving:Connect(function(player)
	speedModifiers[player] = nil
	lookVectors[player] = nil
	lastLookSync[player] = nil
end)

task.spawn(function()
	local STEP = 0.5
	while true do
		task.wait(STEP)
		for _, player in Players:GetPlayers() do
			local root = PlayerState.getRoot(player)
			if root and not PlayerState.isTaken(player) then
				local inSafe = PlayerState.isPointInSafeRoom(root.Position)
				if player:GetAttribute(Attr.InSafeRoom) ~= inSafe then
					player:SetAttribute(Attr.InSafeRoom, inSafe or nil)
				end
				local regen = inSafe and Config.Sanity.SafeRoomRegenPerSecond
					or (not player:GetAttribute(Attr.HobLockedOn) and Config.Sanity.RegenPerSecond or 0)
				if regen > 0 and PlayerState.getSanity(player) < Config.Sanity.Max then
					PlayerState.addSanity(player, regen * STEP)
				end
			end
		end
	end
end)

return PlayerState
