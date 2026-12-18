--[[
	HobAIService  (ServerScriptService.Server.HobAIService)

	Hob — the gaunt, pale manipulator (assets/blend/hob.blend, ~6.4 studs).
	Hob never walks where you can see him: he APPEARS in darkness, stares,
	taps, hides in closets and VANISHES. Every behaviour goes through
	TargetRules:
	  * PvP   — preys on Team Kids (snatch via closets / zero-sanity lunge).
	  * Story — manipulates Investigators (sanity, lures, jumpscares). He never
	            physically takes an Adult: zero sanity only disorients them.

	BEHAVIOURS (weighted, with cooldowns — see Config.Hob)
	  Stalk       Appear at a dark lurk point near the target. If the target
	              sees him for LockAcquireTime he LOCKS ON (HobLockedOn attr):
	                - cover eyes [C] for LockReleaseCoverTime -> he loses interest
	                - uncover early (CoverEyesService -> onUncovered) -> LUNGE
	                - never cover for LockedLungeTime -> LUNGE
	  WindowTap   Taps on a window/door near the target from outside. Kids may
	              [R] answer (unlocks it = Mischief, marks them "invited");
	              Adults [R] bang the glass to shoo him (small sanity cost).
	  ClosetHide  Real-time Hob_ClosetFold into an idle closet; ClosetAmbush
	              rattles it. Opened by a Kid (PvP) -> Snatch; by an Adult -> startle.
	  HuntCloset  (PvP) Folds into a closet where a Kid is hiding with no Adult
	              nearby and snatches them -> Empty Closet trap.
	  Duplicates  Stationary shadow duplicates in DarkDoorway spots. Adult/
	              Investigator flashlights dissolve them.
	  Mimic       Voice-mimicry lure: a subtitle + 3D voice "from" a teammate.

	PHASE 2: rig at ServerStorage.Entities.Hob (see EntitySpawner). Clips:
	Hob_Idle, Hob_Stare, Hob_WindowTap, Hob_ClosetFold, Hob_ClosetEmerge, Hob_Lunge.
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

local cfg = Config.Hob
local Attr = Constants.PlayerAttr
local Tags = Constants.Tags
local Roles = Constants.Roles

local Hob = {}

type Duplicate = { model: Model, expires: number, beam: number, dissolving: boolean }

local brain = {
	enabled = false,
	model = nil :: Model?,
	mode = "Dormant", -- Dormant | Stalk | Lunge | WindowTap | ClosetHide | HuntCloset
	busy = false,
	token = 0,
	target = nil :: Player?,
	targetChosenAt = 0,
	cooldowns = {} :: { [string]: number },
	lastLunge = {} :: { [Player]: number },
	acquire = {} :: { [Player]: number },
	lock = nil :: { target: Player, coverTime: number, openTime: number }?,
	duplicates = {} :: { Duplicate },
	mimicFrenzyUntil = 0,
	closet = nil :: Model?,
}

--------------------------------------------------------------------------------
-- Services (resolved lazily so script order never matters)
--------------------------------------------------------------------------------
local function closets()
	return Services.get("ClosetAmbush", 10)
end
local function openings()
	return Services.get("Openings", 10)
end
local function coverEyes()
	return Services.try("CoverEyes")
end

--------------------------------------------------------------------------------
-- Presence helpers
--------------------------------------------------------------------------------
local function isPresent(): boolean
	return brain.model ~= nil and not EntitySpawner.isStowed(brain.model)
end

local function headPosition(): Vector3?
	return brain.model and EntitySpawner.getHeadPosition(brain.model)
end

local function ensureModel(at: CFrame): Model
	if not brain.model or brain.model.Parent == nil then
		local model = EntitySpawner.spawn("Hob", at)
		if model.PrimaryPart then
			model.PrimaryPart.Anchored = true -- Hob never walks; he appears.
		end
		brain.model = model
	end
	return brain.model :: Model
end

local function appear(at: CFrame)
	local model = ensureModel(at)
	EntitySpawner.unstow(model, at)
	EntitySpawner.setFade(model, 0)
	AnimationPlayer.play(model, "Hob_Idle", { looped = true, priority = Enum.AnimationPriority.Idle })
end

local function vanish()
	local model = brain.model
	if model and isPresent() then
		AnimationPlayer.stopAll(model)
		EntitySpawner.stow(model)
	end
end

local function standAt(ground: Vector3, lookAt: Vector3?): CFrame
	local height = brain.model and WorldQuery.pivotHeight(brain.model) or Config.Entities.ProxyHeight.Hob / 2
	return WorldQuery.standingCFrame(ground, height, lookAt)
end

local function faceToward(position: Vector3)
	local model = brain.model
	if not model or not isPresent() then
		return
	end
	local pivot = model:GetPivot()
	local flat = Vector3.new(position.X, pivot.Y, position.Z)
	if (flat - pivot.Position).Magnitude > 0.1 then
		model:PivotTo(CFrame.lookAt(pivot.Position, flat))
	end
end

local function startBehavior(name: string): number
	brain.token += 1
	brain.busy = true
	brain.mode = name
	brain.cooldowns[name] = os.clock()
	return brain.token
end

local function finishBehavior(token: number)
	if brain.token == token then
		brain.busy = false
		brain.mode = "Dormant"
	end
end

local function offCooldown(name: string): boolean
	local last = brain.cooldowns[name]
	return not last or os.clock() - last >= (cfg.BehaviorCooldowns[name] or 10)
end

local function witnessesStartle(position: Vector3, except: Player?, radius: number)
	for _, other in Players:GetPlayers() do
		local root = PlayerState.getRoot(other)
		if other ~= except and root and (root.Position - position).Magnitude <= radius then
			Remotes.Jumpscare:FireClient(other, { kind = "Startle", position = position })
		end
	end
end

--------------------------------------------------------------------------------
-- Targeting
--------------------------------------------------------------------------------
local function candidateTargets(): { Player }
	return PlayerState.getActivePlayers(TargetRules.hobPrefers)
end

local function pickTarget(): Player?
	local now = workspace:GetServerTimeNow()
	-- Invited Kids (answered his tapping) are his favourites.
	for _, player in candidateTargets() do
		local invited = player:GetAttribute(Attr.HobInvited)
		if type(invited) == "number" and now - invited < cfg.InvitationDuration then
			return player
		end
	end
	local current = brain.target
	if current and TargetRules.hobPrefers(current) and os.clock() - brain.targetChosenAt < 20 then
		return current
	end
	local list = candidateTargets()
	if #list == 0 then
		return nil
	end
	brain.target = list[math.random(1, #list)]
	brain.targetChosenAt = os.clock()
	return brain.target
end

-- Can Hob (present) see this player's head?
local function canSee(player: Player, range: number): boolean
	local head = PlayerState.getHead(player)
	local hobHead = headPosition()
	if not head or not hobHead or not isPresent() then
		return false
	end
	if player:GetAttribute(Attr.HiddenIn) then
		return false
	end
	if (head.Position - hobHead).Magnitude > range then
		return false
	end
	return WorldQuery.hasLineOfSight(hobHead, head.Position)
end

-- Dark spot 12–45 studs from the target, outside their view, with sight to them.
local function findLurkSpot(target: Player): CFrame?
	local root = PlayerState.getRoot(target)
	local head = PlayerState.getHead(target)
	if not root or not head then
		return nil
	end
	local best, bestScore = nil, -math.huge
	for _, tag in { Tags.HobLurkPoint, Tags.DarkDoorway, Tags.DarknessAnchor } do
		for _, instance in WorldQuery.tagged(tag) do
			local cframe = WorldQuery.cframeOf(instance)
			if cframe then
				local distance = (cframe.Position - root.Position).Magnitude
				if distance >= 12 and distance <= cfg.StareRange then
					local ground = WorldQuery.groundBelow(cframe.Position)
					local eye = ground + Vector3.new(0, Config.Entities.ProxyHeight.Hob - 0.6, 0)
					if WorldQuery.hasLineOfSight(eye, head.Position) and not PlayerState.isPointInSafeRoom(ground) then
						local inView = PlayerState.isLookingAt(target, eye, 0.5)
						local score = (inView and -50 or 0) - math.abs(distance - 25) + math.random() * 6
						if score > bestScore then
							best, bestScore = standAt(ground, root.Position), score
						end
					end
				end
			end
		end
	end
	if best then
		return best
	end
	-- Fallback (graybox maps without tags): behind the target at 20 studs.
	local look = PlayerState.getLookVector(target)
	local flat = Vector3.new(look.X, 0, look.Z)
	flat = flat.Magnitude > 0.01 and flat.Unit or Vector3.zAxis
	local ground = WorldQuery.groundBelow(root.Position - flat * 20)
	return standAt(ground, root.Position)
end

--------------------------------------------------------------------------------
-- Lock-on
--------------------------------------------------------------------------------
local function releaseLock()
	local lock = brain.lock
	brain.lock = nil
	if lock and lock.target.Parent then
		lock.target:SetAttribute(Attr.HobLockedOn, nil)
	end
	if brain.model then
		AnimationPlayer.stop(brain.model, "Hob_Stare")
	end
end

local function acquireLock(player: Player)
	brain.lock = { target = player, coverTime = 0, openTime = 0 }
	player:SetAttribute(Attr.HobLockedOn, true)
	if brain.model then
		AnimationPlayer.play(brain.model, "Hob_Stare", { looped = true })
	end
	SoundUtil.play("HobWhisper", headPosition(), { Volume = 0.5, RollOffMaxDistance = 35 })
end

function Hob.isLockedOn(player: Player): boolean
	return brain.lock ~= nil and brain.lock.target == player
end

--------------------------------------------------------------------------------
-- Lunge (psychological — sanity, stun, jumpscare; Kids at 0 sanity are taken)
--------------------------------------------------------------------------------
function Hob.lunge(player: Player, reason: string): boolean
	if not brain.enabled or not TargetRules.hobCanManipulate(player) then
		return false
	end
	local last = brain.lastLunge[player]
	if last and os.clock() - last < cfg.LungeCooldown then
		return false
	end
	local root = PlayerState.getRoot(player)
	local head = PlayerState.getHead(player)
	if not root or not head then
		return false
	end
	brain.lastLunge[player] = os.clock()
	releaseLock()
	local token = startBehavior("Lunge")

	task.spawn(function()
		-- Snap right into the player's face.
		local look = PlayerState.getLookVector(player)
		local flat = Vector3.new(look.X, 0, look.Z)
		flat = flat.Magnitude > 0.01 and flat.Unit or root.CFrame.LookVector
		local ground = WorldQuery.groundBelow(root.Position + flat * 3)
		appear(standAt(ground, root.Position))
		local _, length = AnimationPlayer.play(brain.model :: Model, "Hob_Lunge", { fallbackLength = 0.6 })
		local hobHead = headPosition() :: Vector3
		SoundUtil.play("HobLunge", hobHead, { Volume = 1, RollOffMaxDistance = 45 })
		Remotes.Jumpscare:FireClient(player, { kind = "HobLunge", position = hobHead, reason = reason })
		witnessesStartle(hobHead, player, 25)

		local sanity = PlayerState.addSanity(player, -cfg.LungeSanityLoss)
		PlayerState.setSpeedModifier(player, "HobLunge", cfg.LungeStunSpeed)
		task.delay(cfg.LungeStunTime, function()
			PlayerState.setSpeedModifier(player, "HobLunge", nil)
		end)

		if sanity <= 0 then
			if TargetRules.hobCanSnatch(player) then
				-- Children only (PvP Kids): pulled into the dark.
				PlayerState.takeIntoDarkness(player, "Hob")
			else
				-- Adults are never taken by Hob — only disoriented.
				Remotes.Jumpscare:FireClient(player, { kind = "Disorient", duration = Config.Sanity.DisorientTime })
				PlayerState.setSpeedModifier(player, "Disorient", cfg.LungeStunSpeed)
				task.delay(Config.Sanity.DisorientTime, function()
					PlayerState.setSpeedModifier(player, "Disorient", nil)
					if player.Parent then
						PlayerState.setSanity(player, Config.Sanity.DisorientResetTo)
					end
				end)
			end
		end

		task.wait(math.max(length, 0.6))
		vanish()
		finishBehavior(token)
	end)
	return true
end

-- Called by CoverEyesService when a player releases [C].
function Hob.onUncovered(player: Player, _coveredFor: number)
	local lock = brain.lock
	if not lock or lock.target ~= player or not isPresent() then
		return
	end
	local root = PlayerState.getRoot(player)
	local hobHead = headPosition()
	if not root or not hobHead or (root.Position - hobHead).Magnitude > cfg.LungeRange then
		releaseLock()
		return
	end
	Hob.lunge(player, "Uncovered")
end

local function updateLock(dt: number)
	if brain.mode ~= "Stalk" or not isPresent() then
		return
	end
	local lock = brain.lock
	if lock then
		local target = lock.target
		if not TargetRules.hobCanManipulate(target) or target:GetAttribute(Attr.HiddenIn) then
			releaseLock()
			return
		end
		local head = PlayerState.getHead(target)
		local hobHead = headPosition()
		if not head or not hobHead or (head.Position - hobHead).Magnitude > cfg.StareRange * 1.4 then
			releaseLock()
			return
		end
		faceToward(head.Position)
		local cover = coverEyes()
		if cover and cover.isCovering(target) then
			lock.coverTime += dt
			if lock.coverTime >= cfg.LockReleaseCoverTime then
				-- Patience wins: Hob loses interest and melts back into the dark.
				releaseLock()
				brain.mode = "StalkEnded"
			end
		else
			lock.openTime += dt
			if lock.openTime >= cfg.LockedLungeTime then
				Hob.lunge(target, "Stared")
			end
		end
		return
	end

	-- Acquire: the stalk target must SEE Hob (and not be covering) long enough.
	local target = brain.target
	if not target then
		return
	end
	local cover = coverEyes()
	local covering = cover and cover.isCovering(target)
	local hobHead = headPosition() :: Vector3
	local watching = not covering and canSee(target, cfg.StareRange) and PlayerState.isLookingAt(target, hobHead, 0.75)
	local value = brain.acquire[target] or 0
	value = watching and value + dt or math.max(0, value - dt * 0.5)
	brain.acquire[target] = value
	if value >= cfg.LockAcquireTime then
		brain.acquire[target] = 0
		acquireLock(target)
	end
end

--------------------------------------------------------------------------------
-- Shadow duplicates
--------------------------------------------------------------------------------
local function dissolveDuplicate(dup: Duplicate)
	if dup.dissolving then
		return
	end
	dup.dissolving = true
	task.spawn(function()
		for step = 1, 10 do
			if dup.model.Parent == nil then
				break
			end
			EntitySpawner.setFade(dup.model, step / 10)
			task.wait(0.05)
		end
		dup.model:Destroy()
	end)
end

local function clearDuplicates()
	for _, dup in brain.duplicates do
		dup.model:Destroy()
	end
	table.clear(brain.duplicates)
end

local function updateDuplicates(dt: number)
	if #brain.duplicates == 0 then
		return
	end
	local light = Services.try("Flashlight")
	local now = os.clock()
	for index = #brain.duplicates, 1, -1 do
		local dup = brain.duplicates[index]
		if dup.model.Parent == nil then
			table.remove(brain.duplicates, index)
		elseif not dup.dissolving then
			if now >= dup.expires then
				dissolveDuplicate(dup)
			elseif light then
				local head = EntitySpawner.getHeadPosition(dup.model)
				local beamers = light.getBeamersOn(head, function(p: Player)
					return TargetRules.isAdultRole(TargetRules.getRole(p))
				end, { dup.model })
				if #beamers > 0 then
					dup.beam += dt
					if dup.beam >= cfg.DuplicateDissolveBeamTime then
						dissolveDuplicate(dup)
					end
				else
					dup.beam = math.max(0, dup.beam - dt)
				end
			end
		end
	end
end

local function spawnDuplicates(target: Player): boolean
	local root = PlayerState.getRoot(target)
	if not root then
		return false
	end
	local free = cfg.MaxDuplicates - #brain.duplicates
	if free <= 0 then
		return false
	end
	local spots = {}
	for _, doorway in WorldQuery.tagged(Tags.DarkDoorway) do
		local cframe = WorldQuery.cframeOf(doorway)
		if cframe and (cframe.Position - root.Position).Magnitude <= cfg.DuplicateSearchRadius then
			if not PlayerState.isPointInSafeRoom(cframe.Position) then
				table.insert(spots, cframe)
			end
		end
	end
	if #spots == 0 then
		return false
	end
	for i = #spots, 2, -1 do
		local j = math.random(1, i)
		spots[i], spots[j] = spots[j], spots[i]
	end
	local spawned = 0
	for i = 1, math.min(free, #spots) do
		local cframe = spots[i]
		local ground = WorldQuery.groundBelow(cframe.Position)
		local model = EntitySpawner.cloneStatic("Hob", CFrame.new(ground), Tags.HobDuplicate)
		model.Name = "HobDuplicate"
		model:PivotTo(WorldQuery.standingCFrame(ground, WorldQuery.pivotHeight(model), ground + cframe.LookVector))
		AnimationPlayer.play(model, "Hob_Stare", { looped = true })
		table.insert(brain.duplicates, {
			model = model,
			expires = os.clock() + cfg.DuplicateLifetime,
			beam = 0,
			dissolving = false,
		})
		spawned += 1
	end
	if spawned > 0 then
		local first = brain.duplicates[#brain.duplicates]
		SoundUtil.play("HobWhisper", EntitySpawner.getHeadPosition(first.model), { Volume = 0.35, RollOffMaxDistance = 30 })
	end
	return spawned > 0
end

--------------------------------------------------------------------------------
-- Voice mimicry
--------------------------------------------------------------------------------
local function mimic(target: Player): boolean
	if not TargetRules.hobCanManipulate(target) then
		return false
	end
	local mode = TargetRules.getMode()
	local lines = mode == Constants.Modes.PvP and Config.MimicLines.PvP or Config.MimicLines.Story
	local teammates = PlayerState.getActivePlayers(function(p)
		return p ~= target and TargetRules.areTeammates(p, target) and TargetRules.isActive(p)
	end)
	local speaker
	if #teammates > 0 then
		speaker = teammates[math.random(1, #teammates)].DisplayName
	elseif mode == Constants.Modes.PvP then
		speaker = "Mom"
	else
		speaker = "Unit 2"
	end
	-- Where the voice comes from: Hob's closet, a lurk point, or somewhere nearby.
	local root = PlayerState.getRoot(target)
	if not root then
		return false
	end
	local source: Vector3
	if brain.closet and brain.closet.Parent then
		source = brain.closet:GetPivot().Position
	else
		local _, lurk = WorldQuery.nearestTagged(Tags.HobLurkPoint, root.Position, {
			minDistance = 15,
			maxDistance = cfg.MimicHearingRange,
		})
		source = lurk and lurk.Position
			or root.Position + Vector3.new(math.random(-20, 20), 0, math.random(-20, 20))
	end
	Remotes.LureMessage:FireClient(target, {
		speaker = speaker,
		text = lines[math.random(1, #lines)],
		position = source,
		channel = mode == Constants.Modes.Story and "Walkie" or "Voice",
	})
	return true
end

--------------------------------------------------------------------------------
-- Behaviours
--------------------------------------------------------------------------------
local Behaviors = {}

function Behaviors.Stalk(target: Player)
	local spot = findLurkSpot(target)
	if not spot then
		return
	end
	local token = startBehavior("Stalk")
	brain.target = target
	appear(spot)
	local deadline = os.clock() + 14
	while brain.enabled and brain.token == token do
		if brain.mode ~= "Stalk" then
			break
		end
		-- Keep stalking while locked; otherwise give up at the deadline.
		if not brain.lock and os.clock() > deadline then
			break
		end
		task.wait(0.2)
	end
	if brain.token == token then
		releaseLock()
		vanish()
		finishBehavior(token)
	end
end

function Behaviors.WindowTap(target: Player)
	local root = PlayerState.getRoot(target)
	if not root then
		return
	end
	local list = openings().getAll(function(o)
		local kind = o:GetAttribute("Kind") or "Door"
		return (kind == "Window" or kind == "Door")
			and not o:GetAttribute("Breached")
			and not o:GetAttribute("TuckPounding")
			and not o:GetAttribute("HobTapping")
	end)
	local opening, best = nil, 40
	for _, candidate in list do
		local distance = (openings().getCFrame(candidate).Position - root.Position).Magnitude
		if distance < best then
			opening, best = candidate, distance
		end
	end
	if not opening then
		return
	end

	local token = startBehavior("WindowTap")
	local openingPos = openings().getCFrame(opening).Position
	local ground = WorldQuery.groundBelow(openings().outsidePoint(opening, root.Position, 2.5))
	appear(standAt(ground, openingPos))
	AnimationPlayer.play(brain.model :: Model, "Hob_WindowTap", { looped = true })
	opening:SetAttribute("HobTapping", true)

	local host = opening:FindFirstChild("PromptPart")
		or (opening:IsA("BasePart") and opening)
		or (opening:IsA("Model") and (opening.PrimaryPart or opening:FindFirstChildWhichIsA("BasePart", true)))
	local prompts = {}
	local resolved: { player: Player, answered: boolean }? = nil
	local function makePrompt(name: string, text: string, forRole: string)
		if not host then
			return
		end
		local prompt = Instance.new("ProximityPrompt")
		prompt.Name = name
		prompt.ActionText = text
		prompt.ObjectText = "Tapping"
		prompt.KeyboardKeyCode = cfg.TapPromptKey
		prompt.HoldDuration = 0.6
		prompt.MaxActivationDistance = cfg.TapAcceptRange
		prompt.RequiresLineOfSight = false
		prompt:SetAttribute("ForRole", forRole)
		prompt:SetAttribute("Active", true)
		prompt.Parent = host
		prompt.Triggered:Connect(function(player)
			if resolved or not TargetRules.isActive(player) then
				return
			end
			local role = TargetRules.getRole(player)
			if name == "HobTapAnswer" and role == Roles.Kid then
				resolved = { player = player, answered = true }
			elseif name == "HobTapShoo" and TargetRules.isAdultRole(role) then
				resolved = { player = player, answered = false }
			end
		end)
		table.insert(prompts, prompt)
	end
	if TargetRules.getMode() == Constants.Modes.PvP then
		makePrompt("HobTapAnswer", "Answer the Tapping", Roles.Kid)
	end
	makePrompt("HobTapShoo", "Bang on the Glass", `{Roles.Adult},{Roles.Investigator}`)

	local tapSound = (opening:GetAttribute("Kind") == "Window") and "WindowTap" or "DoorTap"
	local started = os.clock()
	while brain.enabled and brain.token == token and not resolved and os.clock() - started < cfg.TapDuration do
		for _ = 1, 3 do
			SoundUtil.play(tapSound, host or openingPos, { Volume = 0.7, RollOffMaxDistance = 45 })
			openings().shake(opening, 0.04)
			task.wait(0.22)
		end
		task.wait(1.1)
	end

	for _, prompt in prompts do
		prompt:Destroy()
	end
	opening:SetAttribute("HobTapping", nil)

	local outcome = resolved
	if outcome and outcome.answered then
		-- A Kid let him in: the opening unlocks (Mischief) and they are "invited".
		openings().unlock(opening, outcome.player)
		outcome.player:SetAttribute(Attr.HobInvited, workspace:GetServerTimeNow())
		brain.target = outcome.player
		brain.targetChosenAt = os.clock()
		Remotes.Notify:FireClient(outcome.player, { text = "SOMETHING SAYS THANK YOU.", style = "Whisper", duration = 3 })
	elseif outcome then
		PlayerState.addSanity(outcome.player, -cfg.TapShooSanityLoss)
		openings().shake(opening, 0.2)
	end

	if brain.token == token then
		vanish()
		finishBehavior(token)
	end
end

function Behaviors.ClosetHide(target: Player)
	local root = PlayerState.getRoot(target)
	if not root then
		return
	end
	local list = closets().findIdleNear(root.Position, 45)
	local closet = nil
	for _, candidate in list do
		if not PlayerState.isLookingAt(target, candidate:GetPivot().Position, 0.6) then
			closet = candidate
			break
		end
	end
	closet = closet or list[1]
	if not closet then
		return
	end

	local token = startBehavior("ClosetHide")
	-- Real-time fold: anyone watching sees him squeeze in.
	local front = closets().getFrontCFrame(closet)
	local ground = WorldQuery.groundBelow(front.Position)
	appear(standAt(ground, closet:GetPivot().Position))
	local _, foldLength = AnimationPlayer.play(brain.model :: Model, "Hob_ClosetFold", { fallbackLength = Config.Closet.FoldDuration })
	task.wait(foldLength)
	vanish()
	if brain.token ~= token or not brain.enabled then
		finishBehavior(token)
		return
	end

	local done = false
	local duration = cfg.ClosetHideDuration[1] + math.random() * (cfg.ClosetHideDuration[2] - cfg.ClosetHideDuration[1])
	brain.closet = closet
	local entered = closets().hobEnter(closet, duration, {
		onOpened = function(opener: Player): string
			done = true
			if TargetRules.hobCanSnatch(opener) then
				return "Snatch" -- Kids only: pulled in, closet becomes an Empty Closet trap.
			end
			-- Anyone else: he unfolds in their face, then is gone.
			task.spawn(function()
				local openerRoot = PlayerState.getRoot(opener)
				appear(standAt(ground, openerRoot and openerRoot.Position or front.Position + front.LookVector))
				AnimationPlayer.play(brain.model :: Model, "Hob_ClosetEmerge", { fallbackLength = 0.8 })
				local hobHead = headPosition() :: Vector3
				Remotes.Jumpscare:FireClient(opener, { kind = "HobLunge", position = hobHead, reason = "Closet" })
				witnessesStartle(hobHead, opener, 20)
				PlayerState.addSanity(opener, -cfg.LungeSanityLoss * 0.5)
				task.wait(1)
				vanish()
			end)
			return "Startle"
		end,
		onExpired = function()
			done = true
		end,
	})
	if entered then
		local deadline = os.clock() + duration + 2
		while not done and brain.enabled and os.clock() < deadline do
			task.wait(0.5)
		end
		if not brain.enabled then
			closets().hobLeave(closet)
		end
		task.wait(1.2)
	end
	brain.closet = nil
	finishBehavior(token)
end

function Behaviors.HuntCloset(entry: { closet: Model, occupant: Player })
	local token = startBehavior("HuntCloset")
	local closet = entry.closet
	local front = closets().getFrontCFrame(closet)
	local ground = WorldQuery.groundBelow(front.Position)
	appear(standAt(ground, closet:GetPivot().Position))
	local _, foldLength = AnimationPlayer.play(brain.model :: Model, "Hob_ClosetFold", { fallbackLength = Config.Closet.FoldDuration })
	task.wait(foldLength)
	vanish()
	if brain.enabled and brain.token == token then
		task.wait(Config.Closet.SnatchDelay)
		closets().snatchOccupant(closet)
	end
	finishBehavior(token)
end

-- Is any Adult guarding this position?
local function adultNear(position: Vector3, radius: number): boolean
	for _, player in Players:GetPlayers() do
		local root = PlayerState.getRoot(player)
		if root and TargetRules.isAdultRole(TargetRules.getRole(player)) and TargetRules.isActive(player) then
			if (root.Position - position).Magnitude <= radius then
				return true
			end
		end
	end
	return false
end

local function decide()
	-- PvP: a Kid hiding alone in a closet is irresistible.
	if TargetRules.getMode() == Constants.Modes.PvP and offCooldown("HuntCloset") then
		for _, entry in closets().findSnatchableOccupied() do
			if not adultNear(entry.closet:GetPivot().Position, cfg.SnatchAdultSafeRadius) then
				Behaviors.HuntCloset(entry)
				return
			end
		end
	end

	local target = pickTarget()
	if not target then
		return
	end

	-- Story hook: walkie-talkie mimicry frenzy (Tape 02).
	if os.clock() < brain.mimicFrenzyUntil and (not brain.cooldowns.Mimic or os.clock() - brain.cooldowns.Mimic > 8) then
		brain.cooldowns.Mimic = os.clock()
		mimic(target)
	end

	local options = {}
	local total = 0
	for name, weight in cfg.BehaviorWeights do
		if offCooldown(name) then
			table.insert(options, { name = name, weight = weight })
			total += weight
		end
	end
	if total <= 0 then
		return
	end
	local roll = math.random() * total
	local choice = options[#options].name
	for _, option in options do
		roll -= option.weight
		if roll <= 0 then
			choice = option.name
			break
		end
	end

	if choice == "Duplicates" then
		brain.cooldowns.Duplicates = os.clock()
		spawnDuplicates(target)
	elseif choice == "Mimic" then
		brain.cooldowns.Mimic = os.clock()
		mimic(target)
	elseif Behaviors[choice] then
		Behaviors[choice](target)
	end
end

--------------------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------------------
function Hob.setEnabled(enabled: boolean)
	if brain.enabled == enabled then
		return
	end
	brain.enabled = enabled
	brain.token += 1
	brain.busy = false
	brain.mode = "Dormant"
	if not enabled then
		releaseLock()
		clearDuplicates()
		if brain.closet then
			local cl = Services.try("ClosetAmbush")
			if cl then
				cl.hobLeave(brain.closet)
			end
			brain.closet = nil
		end
		vanish()
		brain.target = nil
		table.clear(brain.acquire)
		table.clear(brain.cooldowns)
		brain.mimicFrenzyUntil = 0
	else
		-- Short grace period at round/tape start.
		for name in cfg.BehaviorCooldowns do
			brain.cooldowns[name] = os.clock() - (cfg.BehaviorCooldowns[name] or 0) + 8
		end
	end
end

function Hob.isEnabled(): boolean
	return brain.enabled
end

function Hob.getModel(): Model?
	return brain.model
end

-- Story hook: Hob floods the walkie channel with mimicry for `duration` seconds.
function Hob.startMimicFrenzy(duration: number)
	brain.mimicFrenzyUntil = os.clock() + duration
end

--------------------------------------------------------------------------------
-- Loops
--------------------------------------------------------------------------------
task.spawn(function()
	while true do
		task.wait(cfg.ThinkInterval)
		if brain.enabled and not brain.busy then
			local ok, err = pcall(decide)
			if not ok then
				warn(`[HobAI] decide failed: {err}`)
				brain.busy = false
			end
		end
	end
end)

local accumulator = 0
RunService.Heartbeat:Connect(function(dt)
	accumulator += dt
	if accumulator < cfg.FastTick then
		return
	end
	local step = accumulator
	accumulator = 0
	if brain.enabled then
		updateLock(step)
	end
	updateDuplicates(step)
end)

Players.PlayerRemoving:Connect(function(player)
	if brain.lock and brain.lock.target == player then
		releaseLock()
	end
	brain.acquire[player] = nil
	brain.lastLunge[player] = nil
	if brain.target == player then
		brain.target = nil
	end
end)

Services.register("HobAI", Hob)
