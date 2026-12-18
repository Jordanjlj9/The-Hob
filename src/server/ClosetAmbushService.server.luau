--[[
	ClosetAmbushService  (ServerScriptService.Server.ClosetAmbushService)

	Real-time state machine for every "AmbushCloset"-tagged closet.

	  Idle ──[E] Kid/Investigator──────────────▶ Occupied (player hiding inside)
	  Occupied ──[E] occupant / anyone─────────▶ Idle (hider leaves / is found)
	  Occupied ──Hob folds in (HobAI)──────────▶ Emptied (Kid snatched; PvP only)
	  Idle ──Hob folds in (HobAI.hobEnter)─────▶ HobInside (faint 12-stud rattles)
	  HobInside ──[E] Kid (PvP)────────────────▶ Emptied (opener pulled in)
	  HobInside ──[E] Adult/Investigator───────▶ Cooldown (psychological startle)
	  HobInside ──timer────────────────────────▶ Idle (Hob slips away)
	  Emptied ──[E] rescuer────────────────────▶ BEHIND-YOU JUMPSCARE ▶ Cooldown ▶ Idle
	  (story)  armEmptyCloset() ───────────────▶ Emptied (staged, no victim)

	EMPTY CLOSET BEHIND-YOU JUMPSCARE
	  The rescuer opens an emptied closet: nothing inside. A phantom Hob is placed
	  BehindDistance studs behind them. Every 0.05 s the server compares the
	  rescuer's reported camera look vector against the direction to the phantom
	  (DotProduct >= BehindTurnDot). When they turn around — or after
	  BehindTimeout — Hob lunges (sanity loss + jumpscare; no damage), vanishes,
	  and any snatched victim tumbles back out of the closet.

	Instance setup (PHASE 2):
	  Tag a Model "AmbushCloset". Its pivot's LookVector must point OUT of the
	  closet door. Optional children:
	    "Interior"   Part/Attachment at the hider's root height (~3 studs up)
	    "Front"      Part/Attachment just outside the door
	    "Door"       Model/Part that swings, with "DoorHinge" Part/Attachment
	    "PromptPart" Part for the [E] prompt
	  Attribute StoryCloset = true marks the Tape 01 set-piece closet.
]]

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Remotes)
local TargetRules = require(Shared.TargetRules)
local Signal = require(Shared.Signal)
local SoundUtil = require(Shared.SoundUtil)

local Lib = script.Parent:WaitForChild("Lib")
local Services = require(Lib.Services)
local PlayerState = require(Lib.PlayerState)
local WorldQuery = require(Lib.WorldQuery)
local EntitySpawner = require(Lib.EntitySpawner)
local AnimationPlayer = require(Lib.AnimationPlayer)

local cfg = Config.Closet
local State = Constants.ClosetState
local Attr = Constants.PlayerAttr

local ClosetAmbush = {}
ClosetAmbush.PlayerSnatched = Signal.new() -- (closet, victim)
ClosetAmbush.EmptyClosetResolved = Signal.new() -- (closet, rescuer, turnedAround)

export type HobSession = {
	-- Called when someone opens the closet while Hob is inside.
	-- Return "Snatch" (only legal for Kids, see TargetRules) or "Startle".
	onOpened: (opener: Player) -> string,
	onExpired: () -> (),
}

type Record = {
	model: Model,
	id: string,
	state: string,
	prompt: ProximityPrompt,
	occupant: Player?,
	victim: Player?,
	hob: HobSession?,
	sessionToken: number,
	emptiedAt: number,
	busy: boolean,
	doorBase: CFrame?,
	doorOpen: boolean,
}

local records: { [Model]: Record } = {}
local nextId = 0

--------------------------------------------------------------------------------
-- Geometry helpers
--------------------------------------------------------------------------------
local function boundingBox(model: Model): (CFrame, Vector3)
	return model:GetBoundingBox()
end

function ClosetAmbush.getInteriorCFrame(model: Model): CFrame
	local interior = WorldQuery.cframeOf(model:FindFirstChild("Interior"))
	if interior then
		return interior
	end
	local center = boundingBox(model)
	local pivot = model:GetPivot()
	return CFrame.lookAt(center.Position, center.Position + pivot.LookVector)
end

-- Standing CFrame just outside the door, facing out of the closet.
function ClosetAmbush.getFrontCFrame(model: Model): CFrame
	local front = WorldQuery.cframeOf(model:FindFirstChild("Front"))
	local pivot = model:GetPivot()
	if front then
		return CFrame.lookAt(front.Position, front.Position + pivot.LookVector)
	end
	local center, size = boundingBox(model)
	local position = center.Position + pivot.LookVector * (size.Z / 2 + 2.5)
	local ground = WorldQuery.groundBelow(position, { model })
	position = ground + Vector3.new(0, 3, 0)
	return CFrame.lookAt(position, position + pivot.LookVector)
end

local function soundHost(record: Record): Instance
	return record.prompt.Parent or record.model
end

--------------------------------------------------------------------------------
-- Door visuals
--------------------------------------------------------------------------------
local function doorParts(record: Record): (Instance?, CFrame?)
	local door = record.model:FindFirstChild("Door")
	local hinge = WorldQuery.cframeOf(record.model:FindFirstChild("DoorHinge"))
	if not door or not hinge then
		return nil, nil
	end
	return door, hinge
end

local function setDoorCFrame(door: Instance, cframe: CFrame)
	if door:IsA("Model") then
		door:PivotTo(cframe)
	elseif door:IsA("BasePart") then
		door.CFrame = cframe
	end
end

local function swingDoor(record: Record, open: boolean, duration: number?)
	if record.doorOpen == open then
		return
	end
	record.doorOpen = open
	local door, hinge = doorParts(record)
	if not door or not hinge or not record.doorBase then
		return
	end
	local base = record.doorBase :: CFrame
	local relative = hinge:ToObjectSpace(base)
	local angle = math.rad(cfg.DoorSwingDegrees)
	local fromAlpha, toAlpha = open and 0 or 1, open and 1 or 0
	local time = duration or 0.3
	task.spawn(function()
		local value = Instance.new("NumberValue")
		value.Value = fromAlpha
		local conn = value.Changed:Connect(function(alpha)
			setDoorCFrame(door, hinge * CFrame.Angles(0, angle * alpha, 0) * relative)
		end)
		local tween = TweenService:Create(value, TweenInfo.new(time, Enum.EasingStyle.Quad), { Value = toAlpha })
		tween:Play()
		tween.Completed:Wait()
		conn:Disconnect()
		value:Destroy()
	end)
end

local function jitterDoor(record: Record)
	local door = doorParts(record)
	if not door or not record.doorBase or record.doorOpen then
		return
	end
	local base = record.doorBase :: CFrame
	task.spawn(function()
		for _ = 1, 4 do
			setDoorCFrame(door, base * CFrame.Angles(0, math.rad((math.random() - 0.5) * 2.5), 0))
			task.wait(0.05)
		end
		if not record.doorOpen then
			setDoorCFrame(door, base)
		end
	end)
end

--------------------------------------------------------------------------------
-- State
--------------------------------------------------------------------------------
local ACTION_TEXT = {
	[State.Idle] = "Hide",
	[State.Occupied] = "Open",
	[State.HobInside] = "Open",
	[State.Emptied] = "Open",
	[State.Cooldown] = "Open",
}

local function setState(record: Record, state: string)
	record.state = state
	record.model:SetAttribute("State", state)
	record.prompt.ActionText = ACTION_TEXT[state] or "Open"
	record.prompt.Enabled = state ~= State.Cooldown
	if state ~= State.HobInside then
		record.hob = nil
		record.sessionToken += 1
	end
	if state == State.Emptied then
		record.emptiedAt = os.clock()
	end
end

local function cooldownThenIdle(record: Record)
	setState(record, State.Cooldown)
	task.delay(cfg.CooldownTime, function()
		if record.state == State.Cooldown then
			setState(record, State.Idle)
		end
	end)
end

--------------------------------------------------------------------------------
-- Hiding players
--------------------------------------------------------------------------------
local function placeCharacter(player: Player, cframe: CFrame, anchored: boolean)
	local character = player.Character
	local root = PlayerState.getRoot(player)
	if not character or not root then
		return
	end
	root.Anchored = anchored
	character:PivotTo(cframe)
	if not anchored then
		pcall(function()
			root:SetNetworkOwner(player)
		end)
	end
end

local function hidePlayer(record: Record, player: Player)
	record.occupant = player
	player:SetAttribute(Attr.HiddenIn, record.id)
	PlayerState.setSpeedModifier(player, "Closet", 0)
	swingDoor(record, true, 0.2)
	SoundUtil.play("ClosetCreak", soundHost(record), { Volume = 0.5, RollOffMaxDistance = 25 })
	placeCharacter(player, ClosetAmbush.getInteriorCFrame(record.model), true)
	task.delay(0.35, function()
		swingDoor(record, false, 0.2)
	end)
	setState(record, State.Occupied)
end

local function releaseOccupant(record: Record, placeOutside: boolean)
	local player = record.occupant
	record.occupant = nil
	if not player then
		return
	end
	player:SetAttribute(Attr.HiddenIn, nil)
	PlayerState.setSpeedModifier(player, "Closet", nil)
	if placeOutside and not PlayerState.isTaken(player) then
		placeCharacter(player, ClosetAmbush.getFrontCFrame(record.model), false)
	end
end

--------------------------------------------------------------------------------
-- Empty Closet: Behind-You jumpscare
--------------------------------------------------------------------------------
local function runBehindYou(record: Record, rescuer: Player)
	record.busy = true
	local victim = record.victim
	record.victim = nil

	swingDoor(record, true, 0.25)
	SoundUtil.play("ClosetCreak", soundHost(record), { Volume = 0.7, RollOffMaxDistance = 30 })

	local root = PlayerState.getRoot(rescuer)
	local turned = false
	if root and TargetRules.hobCanManipulate(rescuer) then
		-- Place the phantom directly behind the rescuer's view.
		local look = PlayerState.getLookVector(rescuer)
		local flat = Vector3.new(look.X, 0, look.Z)
		flat = flat.Magnitude > 0.01 and flat.Unit or root.CFrame.LookVector
		local behind = root.Position - flat * cfg.BehindDistance
		local ground = WorldQuery.groundBelow(behind)

		local phantom = EntitySpawner.cloneStatic("Hob", CFrame.new(behind), Constants.Tags.HobEntity)
		phantom.Name = "HobPhantom"
		phantom:PivotTo(WorldQuery.standingCFrame(ground, WorldQuery.pivotHeight(phantom), root.Position))
		local headPosition = EntitySpawner.getHeadPosition(phantom)
		SoundUtil.play("BehindYouBreath", headPosition, { Volume = 0.6, RollOffMaxDistance = 14 })

		Remotes.Jumpscare:FireClient(rescuer, {
			kind = "BehindYou",
			position = headPosition,
			timeout = cfg.BehindTimeout,
			dot = cfg.BehindTurnDot,
		})

		-- DotProduct turn check (server-authoritative, camera look from LookSync).
		local started = os.clock()
		while os.clock() - started < cfg.BehindTimeout do
			task.wait(0.05)
			if not TargetRules.isActive(rescuer) then
				break
			end
			if PlayerState.isLookingAt(rescuer, headPosition, cfg.BehindTurnDot) then
				turned = true
				break
			end
		end

		if turned then
			AnimationPlayer.play(phantom, "Hob_Lunge", { fallbackLength = 0.4 })
			local toward = (root.Position - phantom:GetPivot().Position) * Vector3.new(1, 0, 1)
			if toward.Magnitude > 0.1 then
				phantom:PivotTo(phantom:GetPivot() + toward.Unit * math.min(2.5, toward.Magnitude - 1))
			end
			SoundUtil.play("HobLunge", headPosition, { Volume = 1, RollOffMaxDistance = 40 })
			PlayerState.addSanity(rescuer, -cfg.BehindSanityLoss)
		end
		Remotes.Jumpscare:FireClient(rescuer, { kind = "BehindYouResolve", turned = turned, position = headPosition })

		-- Nearby witnesses get a smaller startle.
		for _, other in Players:GetPlayers() do
			local otherRoot = PlayerState.getRoot(other)
			if other ~= rescuer and otherRoot and (otherRoot.Position - root.Position).Magnitude < 20 then
				Remotes.Jumpscare:FireClient(other, { kind = "Startle", position = headPosition })
			end
		end

		task.wait(turned and 0.6 or 0.1)
		for step = 1, 8 do
			EntitySpawner.setFade(phantom, step / 8)
			task.wait(0.04)
		end
		phantom:Destroy()
	end

	-- The snatched victim tumbles back out.
	if victim and PlayerState.isTaken(victim) then
		PlayerState.release(victim, ClosetAmbush.getFrontCFrame(record.model))
	end

	swingDoor(record, false, 0.4)
	record.busy = false
	cooldownThenIdle(record)
	ClosetAmbush.EmptyClosetResolved:Fire(record.model, rescuer, turned)
end

--------------------------------------------------------------------------------
-- Prompt handling
--------------------------------------------------------------------------------
local function onTriggered(record: Record, player: Player)
	if record.busy or not TargetRules.isActive(player) and player ~= record.occupant then
		return
	end
	local state = record.state

	if state == State.Idle then
		if player:GetAttribute(Attr.HiddenIn) then
			return
		end
		if not cfg.HideRoles[TargetRules.getRole(player)] then
			Remotes.Notify:FireClient(player, { text = "NO TIME TO HIDE. KEEP THEM SAFE.", style = "Warning", duration = 2 })
			return
		end
		hidePlayer(record, player)
	elseif state == State.Occupied then
		-- Occupant leaves, or someone else finds them.
		swingDoor(record, true, 0.2)
		releaseOccupant(record, true)
		setState(record, State.Idle)
		task.delay(0.6, function()
			swingDoor(record, false, 0.3)
		end)
	elseif state == State.HobInside then
		local session = record.hob
		record.busy = true
		swingDoor(record, true, 0.15)
		local outcome = "Startle"
		if session then
			local ok, result = pcall(session.onOpened, player)
			outcome = ok and result or "Startle"
		end
		if outcome == "Snatch" and TargetRules.hobCanSnatch(player) then
			-- Pulled inside: the closet becomes an Empty Closet trap.
			PlayerState.takeIntoDarkness(player, "Hob")
			record.victim = player
			setState(record, State.Emptied)
			ClosetAmbush.PlayerSnatched:Fire(record.model, player)
			task.wait(0.5)
			swingDoor(record, false, 0.12) -- slam
			SoundUtil.play("ClosetCreak", soundHost(record), { Volume = 1, PlaybackSpeed = 1.4, RollOffMaxDistance = 40 })
			record.busy = false
		else
			record.busy = false
			cooldownThenIdle(record)
			task.delay(1.2, function()
				swingDoor(record, false, 0.4)
			end)
		end
	elseif state == State.Emptied then
		runBehindYou(record, player)
	end
end

--------------------------------------------------------------------------------
-- Public API (used by HobAIService and GameModeService)
--------------------------------------------------------------------------------
function ClosetAmbush.getRecordState(model: Model): string?
	local record = records[model]
	return record and record.state
end

function ClosetAmbush.getAll(): { Model }
	local list = {}
	for model in records do
		if model:IsDescendantOf(workspace) then
			table.insert(list, model)
		end
	end
	return list
end

function ClosetAmbush.findById(id: string): Model?
	for model, record in records do
		if record.id == id then
			return model
		end
	end
	return nil
end

-- Idle closets near a point, nearest first.
function ClosetAmbush.findIdleNear(position: Vector3, maxDistance: number): { Model }
	local list = {}
	for model, record in records do
		if record.state == State.Idle and not record.busy and model:IsDescendantOf(workspace) then
			local distance = (model:GetPivot().Position - position).Magnitude
			if distance <= maxDistance then
				table.insert(list, model)
			end
		end
	end
	table.sort(list, function(a, b)
		return (a:GetPivot().Position - position).Magnitude < (b:GetPivot().Position - position).Magnitude
	end)
	return list
end

-- Closets with a snatchable Kid hiding inside (PvP).
function ClosetAmbush.findSnatchableOccupied(): { { closet: Model, occupant: Player } }
	local list = {}
	for model, record in records do
		local occupant = record.occupant
		if record.state == State.Occupied and occupant and not record.busy and TargetRules.hobCanSnatch(occupant) then
			table.insert(list, { closet = model, occupant = occupant })
		end
	end
	return list
end

-- Hob folds into an idle closet. Returns false if it is not available.
function ClosetAmbush.hobEnter(model: Model, duration: number, session: HobSession): boolean
	local record = records[model]
	if not record or record.state ~= State.Idle or record.busy then
		return false
	end
	setState(record, State.HobInside)
	record.hob = session
	local token = record.sessionToken

	swingDoor(record, true, 0.2)
	task.delay(0.5, function()
		swingDoor(record, false, 0.3)
	end)

	-- Faint louver/wood rattles: audible only inside RattleRange (12 studs).
	task.spawn(function()
		while record.sessionToken == token and record.state == State.HobInside do
			task.wait(cfg.RattleInterval[1] + math.random() * (cfg.RattleInterval[2] - cfg.RattleInterval[1]))
			if record.sessionToken ~= token or record.state ~= State.HobInside then
				break
			end
			SoundUtil.play("LouverRattle", soundHost(record), {
				Volume = cfg.RattleVolume,
				RollOffMinDistance = 2,
				RollOffMaxDistance = cfg.RattleRange,
				RollOffMode = Enum.RollOffMode.Linear,
				PlaybackSpeed = 0.9 + math.random() * 0.2,
			})
			model:SetAttribute("LastRattle", workspace:GetServerTimeNow())
			jitterDoor(record)
		end
	end)

	task.delay(duration, function()
		if record.sessionToken == token and record.state == State.HobInside and not record.busy then
			local expired = record.hob
			setState(record, State.Idle)
			if expired then
				task.spawn(expired.onExpired)
			end
		end
	end)
	return true
end

-- Hob leaves voluntarily (e.g. AI disabled). Safe to call any time.
function ClosetAmbush.hobLeave(model: Model)
	local record = records[model]
	if record and record.state == State.HobInside then
		setState(record, State.Idle)
	end
end

-- Hob takes the Kid hiding inside. Returns the victim or nil.
function ClosetAmbush.snatchOccupant(model: Model): Player?
	local record = records[model]
	if not record or record.state ~= State.Occupied or record.busy then
		return nil
	end
	local victim = record.occupant
	if not victim or not TargetRules.hobCanSnatch(victim) then
		return nil
	end
	record.busy = true
	for _ = 1, 3 do
		jitterDoor(record)
		SoundUtil.play("LouverRattle", soundHost(record), {
			Volume = 0.9,
			RollOffMaxDistance = cfg.RattleRange * 1.5,
			RollOffMode = Enum.RollOffMode.Linear,
		})
		task.wait(0.25)
	end
	releaseOccupant(record, false)
	PlayerState.takeIntoDarkness(victim, "Hob")
	record.victim = victim
	setState(record, State.Emptied)
	record.busy = false
	ClosetAmbush.PlayerSnatched:Fire(model, victim)
	return victim
end

-- Story set piece: stage an Empty Closet with nobody inside.
function ClosetAmbush.armEmptyCloset(model: Model?): Model?
	local target = model
	if not target then
		for candidate, record in records do
			if candidate:GetAttribute("StoryCloset") and candidate:IsDescendantOf(workspace) and record.state == State.Idle then
				target = candidate
				break
			end
		end
	end
	if not target then
		for candidate, record in records do
			if candidate:IsDescendantOf(workspace) and record.state == State.Idle then
				target = candidate
				break
			end
		end
	end
	local record = target and records[target]
	if not record then
		warn("[ClosetAmbush] armEmptyCloset: no idle AmbushCloset in the map")
		return nil
	end
	releaseOccupant(record, true)
	record.victim = nil
	setState(record, State.Emptied)
	return target
end

function ClosetAmbush.isHolding(player: Player): boolean
	for _, record in records do
		if record.victim == player then
			return true
		end
	end
	return false
end

-- Round/tape reset.
function ClosetAmbush.resetAll()
	for _, record in records do
		releaseOccupant(record, true)
		record.victim = nil
		record.busy = false
		swingDoor(record, false, 0.1)
		setState(record, State.Idle)
	end
end

--------------------------------------------------------------------------------
-- Registration
--------------------------------------------------------------------------------
local function register(instance: Instance)
	if not instance:IsA("Model") or records[instance] or not instance:IsDescendantOf(workspace) then
		return
	end
	local model = instance :: Model
	local host = model:FindFirstChild("PromptPart") or model.PrimaryPart or model:FindFirstChildWhichIsA("BasePart", true)
	if not host then
		warn(`[ClosetAmbush] {model:GetFullName()} has no BasePart for its prompt`)
		return
	end
	nextId += 1
	local id = `Closet_{nextId}`
	model:SetAttribute("ClosetId", id)

	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "ClosetPrompt"
	prompt.ObjectText = "Closet"
	prompt.KeyboardKeyCode = cfg.PromptKey
	prompt.HoldDuration = cfg.PromptHold
	prompt.MaxActivationDistance = cfg.PromptDistance
	prompt.RequiresLineOfSight = false
	prompt.Parent = host

	local door = model:FindFirstChild("Door")
	local record: Record = {
		model = model,
		id = id,
		state = State.Idle,
		prompt = prompt,
		occupant = nil,
		victim = nil,
		hob = nil,
		sessionToken = 0,
		emptiedAt = 0,
		busy = false,
		doorBase = door and WorldQuery.cframeOf(door) or nil,
		doorOpen = false,
	}
	records[model] = record
	setState(record, State.Idle)
	prompt.Triggered:Connect(function(player)
		onTriggered(record, player)
	end)
end

local function unregister(model: Instance)
	local record = records[model :: Model]
	if record then
		releaseOccupant(record, false)
		if record.prompt then
			record.prompt:Destroy()
		end
		records[model :: Model] = nil
	end
end

CollectionService:GetInstanceAddedSignal(Constants.Tags.AmbushCloset):Connect(register)
CollectionService:GetInstanceRemovedSignal(Constants.Tags.AmbushCloset):Connect(unregister)
for _, model in CollectionService:GetTagged(Constants.Tags.AmbushCloset) do
	register(model)
end

-- Occupants who leave / respawn / get taken elsewhere free the closet.
local function clearPlayer(player: Player)
	for _, record in records do
		if record.occupant == player then
			record.occupant = nil
			if record.state == State.Occupied then
				setState(record, State.Idle)
			end
		end
		if record.victim == player and not PlayerState.isTaken(player) then
			record.victim = nil -- released elsewhere; the trap itself stays armed
		end
	end
end

Players.PlayerRemoving:Connect(clearPlayer)
Players.PlayerAdded:Connect(function(player)
	player.CharacterAdded:Connect(function()
		clearPlayer(player)
		player:SetAttribute(Attr.HiddenIn, nil)
	end)
end)
PlayerState.PlayerReleased:Connect(clearPlayer)

-- Emptied closets eventually let their victim go.
task.spawn(function()
	while true do
		task.wait(2)
		for _, record in records do
			if record.state == State.Emptied and not record.busy and os.clock() - record.emptiedAt > cfg.EmptiedTimeout then
				local victim = record.victim
				record.victim = nil
				if victim and PlayerState.isTaken(victim) then
					PlayerState.release(victim, ClosetAmbush.getFrontCFrame(record.model))
				end
				setState(record, State.Idle)
			end
		end
	end
end)

Services.register("ClosetAmbush", ClosetAmbush)
