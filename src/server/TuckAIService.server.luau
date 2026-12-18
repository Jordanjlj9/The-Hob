--[[
	TuckAIService  (ServerScriptService.Server.TuckAIService)

	Tuck — the hooded brute enforcer (assets/blend/tuck.blend, ~7.2 studs
	hunched). Targets ADULTS ONLY (TargetRules.tuckCanTarget): Investigators in
	Story Mode, Team Adults in PvP. Kids are invisible to him.

	STATE MACHINE
	  Patrol  ─▶ walks TuckPatrolPoints outside, picks an Opening
	  Pound   ─▶ Tuck_DoorPound on it. UNLOCKED openings give way on the first
	             blow; locked ones take Strain until Durability is exceeded.
	  Hunt    ─▶ inside: sight (forward cone + line of sight, flashlights are
	             visible from further) and hearing (players moving faster than
	             QuietSpeed). Gives up / leaves after HuntGiveUpTime/InsideMaxTime.
	  Windup  ─▶ in reach: stops, Tuck_NeckHeadClamp — the 3-segment neck
	             (Neck_Lower/Mid/Upper) slides out and Jaw_Bone unhinges.
	             Dodge out of reach / line of sight during ClampWindup to escape.
	  Drag    ─▶ clamps the Adult's head/shoulders and walks BACKWARD toward the
	             darkest DarknessAnchor away from their team. Teammates have
	             RescueWindow (3.5 s) to hold a flashlight beam on his head for
	             RescueBeamTime. Rescued -> he recoils (Stunned) and retreats.
	             Otherwise the victim is pulled into the dark (spectator).
	  No damage, no gore: being "claimed" is a fade to black + spectating.

	PHASE 2: rig at ServerStorage.Entities.Tuck (Humanoid + Animator), Motor6Ds
	Neck_Lower, Neck_Mid, Neck_Upper, Jaw_Bone. Tune NeckExtendAxis/JawAxis in
	Config.Tuck to the rig's bone orientation. Clips: Tuck_Idle, Tuck_Walk,
	Tuck_DoorPound, Tuck_NeckHeadClamp, Tuck_Drag, Tuck_Recoil.
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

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
local EntitySpawner = require(Lib.EntitySpawner)
local AnimationPlayer = require(Lib.AnimationPlayer)
local Mover = require(Lib.Mover)

local cfg = Config.Tuck
local Attr = Constants.PlayerAttr
local Tags = Constants.Tags

local Tuck = {}

local brain = {
	enabled = false,
	model = nil :: Model?,
	mover = nil :: any,
	mode = "Dormant", -- Dormant | Patrol | Pound | Hunt | Windup | Drag | Stunned | Retreat
	token = 0,
	inside = false,
	insideSince = 0,
	entryOpening = nil :: Instance?,
	lastSeenAt = 0,
	lastKnown = nil :: Vector3?,
	lastClamp = 0,
	senses = { sight = true, hearing = true },
	besiege = false,
	forcedOpening = nil :: Instance?,
	dragVictim = nil :: Player?,
}

local function openings()
	return Services.get("Openings", 10)
end

--------------------------------------------------------------------------------
-- Neck rig (procedural extension on top of the clamp animation)
--------------------------------------------------------------------------------
local NECK_MOTORS = { "Neck_Lower", "Neck_Mid", "Neck_Upper" }
local baseC0: { [Motor6D]: CFrame } = setmetatable({}, { __mode = "k" }) :: any
local neckAlpha = 0

local function findMotor(model: Model, name: string): Motor6D?
	local motor = model:FindFirstChild(name, true)
	if motor and motor:IsA("Motor6D") then
		if not baseC0[motor] then
			baseC0[motor] = motor.C0
		end
		return motor
	end
	return nil
end

local function setNeck(model: Model, alpha: number)
	neckAlpha = alpha
	local any = false
	for _, name in NECK_MOTORS do
		local motor = findMotor(model, name)
		if motor then
			any = true
			motor.C0 = baseC0[motor] * CFrame.new(cfg.NeckExtendAxis * cfg.NeckSegmentExtend * alpha)
		end
	end
	local jaw = findMotor(model, "Jaw_Bone")
	if jaw then
		jaw.C0 = baseC0[jaw] * CFrame.fromAxisAngle(cfg.JawAxis, math.rad(cfg.JawOpenDegrees) * alpha)
	end
	-- Logic proxy: slide the invisible head forward so rescue beams aim at the right spot.
	if not any and model:GetAttribute("IsProxy") then
		local root = model.PrimaryPart
		local head = model:FindFirstChild("Head") :: BasePart?
		if root and head then
			local height = Config.Entities.ProxyHeight.Tuck
			head.CFrame = root.CFrame * CFrame.new(0, height / 2 - 0.6, -3 * cfg.NeckSegmentExtend * alpha)
		end
	end
end

local function tweenNeck(model: Model, target: number, duration: number)
	local start = neckAlpha
	local elapsed = 0
	while elapsed < duration do
		elapsed += RunService.Heartbeat:Wait()
		local t = math.clamp(elapsed / duration, 0, 1)
		setNeck(model, start + (target - start) * (1 - (1 - t) ^ 3))
	end
	setNeck(model, target)
end

--------------------------------------------------------------------------------
-- Presence
--------------------------------------------------------------------------------
local function headPosition(): Vector3?
	return brain.model and EntitySpawner.getHeadPosition(brain.model)
end

local function rootPart(): BasePart?
	return brain.model and brain.model.PrimaryPart
end

local function standAt(ground: Vector3, lookAt: Vector3?): CFrame
	local height = brain.model and WorldQuery.pivotHeight(brain.model) or Config.Entities.ProxyHeight.Tuck / 2
	return WorldQuery.standingCFrame(ground, height, lookAt)
end

local function patrolCFrame(farFrom: { Vector3 }?): CFrame
	local origin = rootPart() and (rootPart() :: BasePart).Position or Vector3.zero
	local _, cframe
	if farFrom and #farFrom > 0 then
		_, cframe = WorldQuery.nearestTagged(Tags.TuckPatrolPoint, origin, { awayFrom = farFrom })
	else
		_, cframe = WorldQuery.randomTagged(Tags.TuckPatrolPoint)
	end
	if not cframe then
		_, cframe = WorldQuery.randomTagged(Tags.DarknessAnchor)
	end
	local position = cframe and cframe.Position or Vector3.new(0, 4, 0)
	return standAt(WorldQuery.groundBelow(position))
end

local function ensureModel(): Model
	if not brain.model or brain.model.Parent == nil then
		brain.model = EntitySpawner.spawn("Tuck", patrolCFrame())
		brain.mover = Mover.new(brain.model, cfg.PatrolSpeed)
		brain.mover.agent.AgentRadius = 2.5
		brain.mover.agent.AgentHeight = 7.5
	end
	if EntitySpawner.isStowed(brain.model :: Model) then
		EntitySpawner.unstow(brain.model :: Model, patrolCFrame())
	end
	return brain.model :: Model
end

local function adultPositions(except: Player?): { Vector3 }
	local list = {}
	for _, player in Players:GetPlayers() do
		local root = PlayerState.getRoot(player)
		if player ~= except and root and TargetRules.tuckCanTarget(player) then
			table.insert(list, root.Position)
		end
	end
	return list
end

--------------------------------------------------------------------------------
-- Senses
--------------------------------------------------------------------------------
local function detect(): Player?
	local model = brain.model
	local root = rootPart()
	local eye = headPosition()
	if not model or not root or not eye then
		return nil
	end
	local light = Services.try("Flashlight")
	local best, bestDistance = nil, math.huge
	for _, player in Players:GetPlayers() do
		if TargetRules.tuckCanTarget(player) then
			local target = PlayerState.getRoot(player)
			local head = PlayerState.getHead(player)
			if target and head then
				local offset = head.Position - eye
				local distance = offset.Magnitude
				local detected = false

				if brain.senses.sight and distance <= cfg.SightRange * 1.25 then
					local inCone = distance < 10 or root.CFrame.LookVector:Dot(offset.Unit) >= cfg.SightDot
					local lit = light and light.isOn(player)
					local range = lit and cfg.SightRange * 1.25 or cfg.SightRange
					if (inCone or lit) and distance <= range and WorldQuery.hasLineOfSight(eye, head.Position) then
						detected = true
					end
				end
				if not detected and brain.senses.hearing and distance <= cfg.HearingRange then
					local velocity = target.AssemblyLinearVelocity
					local speed = Vector3.new(velocity.X, 0, velocity.Z).Magnitude
					if speed >= cfg.QuietSpeed then
						detected = true
					end
				end
				if detected and distance < bestDistance then
					best, bestDistance = player, distance
				end
			end
		end
	end
	return best
end

-- Outside, only Adults close by (e.g. who stepped out onto the patio) pull him
-- off his pounding route; Adults seen through glass deeper inside do not.
local OUTSIDE_SPOT_RANGE = 25

local function detectNear(maxDistance: number): Player?
	local player = detect()
	local root = rootPart()
	local target = player and PlayerState.getRoot(player)
	if target and root and (target.Position - root.Position).Magnitude <= maxDistance then
		return player
	end
	return nil
end

--------------------------------------------------------------------------------
-- Drag + rescue window
--------------------------------------------------------------------------------
local function endDrag(victim: Player, outcome: "Rescued" | "Claimed" | "Cancelled", rescuer: Player?)
	brain.dragVictim = nil
	local victimRoot = PlayerState.getRoot(victim)
	if outcome == "Claimed" then
		PlayerState.takeIntoDarkness(victim, "Tuck")
	else
		victim:SetAttribute(Attr.Dragged, nil)
		if victimRoot then
			victimRoot.Anchored = false
			pcall(function()
				victimRoot:SetNetworkOwner(victim)
			end)
		end
		task.delay(0.5, function()
			PlayerState.setSpeedModifier(victim, "TuckDrag", nil)
		end)
	end
	if outcome == "Claimed" then
		PlayerState.setSpeedModifier(victim, "TuckDrag", nil)
	end
	Remotes.DragState:FireAllClients({ victim = victim, state = outcome, rescuer = rescuer })
end

local function startDrag(victim: Player, token: number)
	local model = brain.model :: Model
	local root = rootPart() :: BasePart
	local victimRoot = PlayerState.getRoot(victim)
	if not victimRoot or not victim.Character then
		return
	end
	brain.mode = "Drag"
	brain.dragVictim = victim
	victim:SetAttribute(Attr.Dragged, true)
	PlayerState.setSpeedModifier(victim, "TuckDrag", 0)
	victimRoot.Anchored = true

	-- Destination: darkest pocket away from the victim's team.
	local awayFrom = adultPositions(victim)
	local _, darkCFrame = WorldQuery.nearestTagged(Tags.DarknessAnchor, root.Position, {
		awayFrom = awayFrom,
		maxDistance = 120,
	})
	local destination = darkCFrame and darkCFrame.Position
		or (brain.entryOpening and openings().outsidePoint(brain.entryOpening, root.Position, 6))
		or (root.Position - root.CFrame.LookVector * 30)

	local deadline = workspace:GetServerTimeNow() + cfg.RescueWindow
	Remotes.DragState:FireAllClients({ victim = victim, state = "Start", deadline = deadline, tuck = model })
	local scrape = SoundUtil.play("DragScrape", victimRoot, { Looped = true, Volume = 0.6, RollOffMaxDistance = 50 })
	AnimationPlayer.play(model, "Tuck_Drag", { looped = true })

	local dragging = true
	local rootWasAnchored = root.Anchored
	root.Anchored = true
	task.spawn(function()
		brain.mover:moveTo(destination, {
			forceAnchored = true,
			faceBackward = true,
			speed = cfg.DragSpeed,
			stopDistance = 2,
			shouldContinue = function()
				return dragging
			end,
		})
	end)

	local light = Services.try("Flashlight")
	local beamTime = 0
	local outcome: "Rescued" | "Claimed" | "Cancelled" = "Claimed"
	local rescuer: Player? = nil
	local tuckHeight = WorldQuery.pivotHeight(model)
	while true do
		local dt = RunService.Heartbeat:Wait()
		if not brain.enabled or brain.token ~= token or victim.Parent == nil or not victim.Character then
			outcome = "Cancelled"
			break
		end
		-- Hold the victim's head in the clamp, in front of Tuck's face.
		local holdPosition = root.Position + root.CFrame.LookVector * cfg.DragHoldOffset
		local feet = root.Position.Y - tuckHeight
		holdPosition = Vector3.new(holdPosition.X, feet + 3, holdPosition.Z)
		local currentRoot = PlayerState.getRoot(victim)
		local victimCharacter = victim.Character
		if currentRoot and victimCharacter then
			currentRoot.Anchored = true
			victimCharacter:PivotTo(CFrame.lookAt(holdPosition, Vector3.new(root.Position.X, holdPosition.Y, root.Position.Z)))
		end

		-- Rescue: an unbroken teammate flashlight beam on Tuck's head.
		local head = headPosition() :: Vector3
		local beamers = light
				and light.getBeamersOn(head, function(p: Player)
					return p ~= victim and TargetRules.areTeammates(p, victim) and TargetRules.isActive(p)
				end, { victim.Character })
			or {}
		if #beamers > 0 then
			beamTime += dt
			if beamTime >= cfg.RescueBeamTime then
				outcome = "Rescued"
				rescuer = beamers[1]
				break
			end
		else
			beamTime = 0
		end
		if workspace:GetServerTimeNow() >= deadline then
			outcome = "Claimed"
			break
		end
	end

	dragging = false
	if scrape then
		scrape:Destroy()
	end
	AnimationPlayer.stop(model, "Tuck_Drag")
	brain.mover:stop()
	root.Anchored = rootWasAnchored
	endDrag(victim, outcome, rescuer)

	if outcome == "Rescued" then
		-- Light in his eyes: recoil, stunned, then retreat outside.
		brain.mode = "Stunned"
		AnimationPlayer.play(model, "Tuck_Recoil", { fallbackLength = 1 })
		SoundUtil.play("TuckGrowl", headPosition(), { Volume = 1, RollOffMaxDistance = 80 })
		tweenNeck(model, 0, 0.4)
		task.wait(cfg.StunTime)
		if brain.token == token then
			brain.mode = "Retreat"
			EntitySpawner.stow(model)
			brain.inside = false
			task.wait(6)
		end
	else
		tweenNeck(model, 0, 0.5)
		if outcome == "Claimed" then
			-- Gone into the dark with his prize; returns to patrol later.
			EntitySpawner.stow(model)
			brain.inside = false
			task.wait(10)
		end
	end
end

local function tryClamp(target: Player, token: number)
	local model = brain.model :: Model
	brain.mode = "Windup"
	brain.mover:stop()
	local targetRoot = PlayerState.getRoot(target)
	if targetRoot then
		brain.mover:face(targetRoot.Position)
	end
	AnimationPlayer.play(model, "Tuck_NeckHeadClamp", { fallbackLength = cfg.ClampWindup })
	SoundUtil.play("NeckCreak", headPosition(), { Volume = 0.9, RollOffMaxDistance = 40 })
	tweenNeck(model, 1, cfg.ClampWindup)
	brain.lastClamp = os.clock()

	-- Validate the hit after the windup (dodgeable).
	local eye = headPosition() :: Vector3
	local head = PlayerState.getHead(target)
	local hit = head ~= nil
		and TargetRules.tuckCanTarget(target)
		and (head.Position - eye).Magnitude <= cfg.NeckReach * 0.5 + 4
		and WorldQuery.hasLineOfSight(eye, head.Position)
	if not hit and head then
		-- Generous check against the neck's full reach from the body.
		local root = rootPart() :: BasePart
		hit = TargetRules.tuckCanTarget(target)
			and (head.Position - root.Position).Magnitude <= cfg.NeckReach * 1.15
			and WorldQuery.hasLineOfSight(eye, head.Position)
	end
	if hit and brain.token == token then
		startDrag(target, token)
	else
		tweenNeck(model, 0, 0.35)
	end
	if brain.token == token then
		brain.mode = brain.inside and "Hunt" or "Patrol"
	end
end

--------------------------------------------------------------------------------
-- Patrol / pound
--------------------------------------------------------------------------------
local function chooseOpening(): Instance?
	if brain.forcedOpening and brain.forcedOpening:IsDescendantOf(workspace) then
		return brain.forcedOpening
	end
	local list = openings().getAll(function(o)
		return not o:GetAttribute("HobTapping")
	end)
	if #list == 0 then
		return nil
	end
	local adults = adultPositions()
	local best, bestScore = nil, -math.huge
	for _, opening in list do
		local position = openings().getCFrame(opening).Position
		local score = math.random() * 10
		if openings().isBreached(opening) or not openings().isLocked(opening) then
			score += 40 -- he can sense unlocked doors and windows
		end
		if brain.besiege and opening:GetAttribute("Kind") == "StormDoor" then
			score += 60
		end
		for _, p in adults do
			score -= (p - position).Magnitude * 0.05
		end
		if score > bestScore then
			best, bestScore = opening, score
		end
	end
	return best
end

local function enterThrough(opening: Instance, token: number)
	brain.inside = true
	brain.insideSince = os.clock()
	brain.entryOpening = opening
	brain.lastSeenAt = os.clock()
	if brain.forcedOpening == opening then
		brain.forcedOpening = nil
	end
	local cframe = openings().getCFrame(opening)
	local root = rootPart() :: BasePart
	-- Step through to the far side.
	local through = cframe.Position + (cframe.Position - root.Position) * Vector3.new(1, 0, 1)
	if brain.token == token then
		brain.mover:moveTo(through, { speed = cfg.ChaseSpeed, maxTime = 4, forceAnchored = root.Anchored })
	end
end

local function poundStep(token: number)
	local opening = chooseOpening()
	if not opening then
		-- No openings at all (Tape 03 void): he is already "inside".
		brain.inside = true
		brain.insideSince = os.clock()
		return
	end
	brain.mode = "Patrol"
	local root = rootPart() :: BasePart
	-- Without an "Outside" marker, the exterior is the side facing away from the Adults.
	local outside = openings().outsidePoint(opening, adultPositions()[1], 3)
	AnimationPlayer.play(brain.model :: Model, "Tuck_Walk", { looped = true, priority = Enum.AnimationPriority.Movement })
	brain.mover:moveTo(outside, {
		speed = cfg.PatrolSpeed,
		stopDistance = 2.5,
		maxTime = 25,
		forceAnchored = root.Anchored,
		shouldContinue = function()
			return brain.enabled and brain.token == token and detectNear(OUTSIDE_SPOT_RANGE) == nil
		end,
	})
	AnimationPlayer.stop(brain.model :: Model, "Tuck_Walk")
	if brain.token ~= token or not brain.enabled then
		return
	end
	if detectNear(OUTSIDE_SPOT_RANGE) then
		brain.inside = true -- spotted an Adult nearby: hunt directly
		brain.insideSince = os.clock()
		return
	end

	brain.mode = "Pound"
	brain.mover:face(openings().getCFrame(opening).Position)
	opening:SetAttribute("TuckPounding", true)
	local forced = brain.forcedOpening == opening
	local soundKey = opening:GetAttribute("Kind") == "Window" and "WindowPound" or "DoorPound"
	local breached = false
	for _ = 1, cfg.PoundCycles do
		if brain.token ~= token or not brain.enabled then
			break
		end
		AnimationPlayer.play(brain.model :: Model, "Tuck_DoorPound", { fallbackLength = cfg.PoundInterval })
		SoundUtil.play(soundKey, openings().getCFrame(opening).Position, { Volume = 1, RollOffMaxDistance = 110 })
		openings().shake(opening, 0.25)
		if forced then
			openings().breach(opening)
			breached = true
		else
			breached = openings().strain(opening, cfg.PoundStrain)
		end
		if breached then
			break
		end
		task.wait(cfg.PoundInterval)
	end
	opening:SetAttribute("TuckPounding", nil)

	if breached and brain.token == token then
		SoundUtil.play("TuckGrowl", headPosition(), { Volume = 0.9, RollOffMaxDistance = 90 })
		enterThrough(opening, token)
	elseif brain.token == token then
		-- Held. Move on along the patrol.
		brain.mover:moveTo(patrolCFrame().Position, {
			speed = cfg.PatrolSpeed,
			maxTime = 10,
			forceAnchored = root.Anchored,
			shouldContinue = function()
				return brain.enabled and brain.token == token
			end,
		})
	end
end

--------------------------------------------------------------------------------
-- Hunt
--------------------------------------------------------------------------------
local function huntStep(token: number)
	brain.mode = "Hunt"
	local root = rootPart() :: BasePart
	local target = detect()
	if target then
		brain.lastSeenAt = os.clock()
		local targetRoot = PlayerState.getRoot(target) :: BasePart
		brain.lastKnown = targetRoot.Position
		local distance = (targetRoot.Position - root.Position).Magnitude
		local eye = headPosition() :: Vector3
		local head = PlayerState.getHead(target)
		if distance <= cfg.NeckReach
			and os.clock() - brain.lastClamp >= cfg.ClampCooldown
			and head
			and WorldQuery.hasLineOfSight(eye, head.Position)
		then
			tryClamp(target, token)
			return
		end
		brain.mover:moveTo(targetRoot.Position, {
			speed = cfg.ChaseSpeed,
			maxTime = 0.8,
			stopDistance = cfg.NeckReach * 0.6,
			forceAnchored = root.Anchored,
		})
		return
	end

	local now = os.clock()
	if now - brain.lastSeenAt > cfg.HuntGiveUpTime or now - brain.insideSince > cfg.InsideMaxTime then
		-- Leave the way he came and go back to patrolling.
		brain.mode = "Retreat"
		local exit = brain.entryOpening
			and openings().outsidePoint(brain.entryOpening, root.Position, 6)
			or patrolCFrame().Position
		brain.mover:moveTo(exit, { speed = cfg.PatrolSpeed, maxTime = 15, forceAnchored = root.Anchored })
		brain.inside = false
		brain.entryOpening = nil
		return
	end

	-- Search: last known position, then a dark corner.
	local goal = brain.lastKnown
	if not goal or (goal - root.Position).Magnitude < 4 then
		brain.lastKnown = nil
		local _, dark = WorldQuery.randomTagged(Tags.DarknessAnchor)
		goal = dark and dark.Position or root.Position + Vector3.new(math.random(-20, 20), 0, math.random(-20, 20))
	end
	brain.mover:moveTo(goal :: Vector3, {
		speed = cfg.PatrolSpeed,
		maxTime = 1.5,
		forceAnchored = root.Anchored,
		shouldContinue = function()
			return detect() == nil
		end,
	})
end

local function step()
	local token = brain.token
	ensureModel()
	if brain.inside then
		huntStep(token)
	else
		poundStep(token)
	end
end

--------------------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------------------
function Tuck.setEnabled(enabled: boolean)
	if brain.enabled == enabled then
		return
	end
	brain.enabled = enabled
	brain.token += 1
	brain.inside = false
	brain.entryOpening = nil
	brain.forcedOpening = nil
	brain.besiege = false
	brain.senses = { sight = true, hearing = true }
	brain.mode = enabled and "Patrol" or "Dormant"
	if brain.mover then
		brain.mover:stop()
	end
	local victim = brain.dragVictim
	if victim then
		endDrag(victim, "Cancelled")
	end
	if brain.model then
		setNeck(brain.model, 0)
		AnimationPlayer.stopAll(brain.model)
		if not enabled then
			EntitySpawner.stow(brain.model)
		end
	end
end

function Tuck.isEnabled(): boolean
	return brain.enabled
end

function Tuck.getModel(): Model?
	return brain.model
end

-- Story set piece (e.g. Tape 01 patio window): next pound breaks it open.
function Tuck.forceBreach(opening: Instance)
	brain.forcedOpening = opening
	brain.inside = false
	brain.token += 1 -- interrupt whatever he is doing
end

-- Tape 03: hunt by sound only. Pass nil to restore defaults.
function Tuck.setSenses(senses: { sight: boolean, hearing: boolean }?)
	brain.senses = senses or { sight = true, hearing = true }
end

-- Tape 04: prioritise StormDoor openings.
function Tuck.setBesiege(on: boolean)
	brain.besiege = on
end

--------------------------------------------------------------------------------
-- Loop
--------------------------------------------------------------------------------
task.spawn(function()
	while true do
		task.wait(cfg.ThinkInterval)
		if brain.enabled then
			local ok, err = pcall(step)
			if not ok then
				warn(`[TuckAI] step failed: {err}`)
				task.wait(1)
			end
		end
	end
end)

Players.PlayerRemoving:Connect(function(player)
	if brain.dragVictim == player then
		brain.token += 1
	end
end)

Services.register("TuckAI", Tuck)
