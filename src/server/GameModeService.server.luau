--[[
	GameModeService  (ServerScriptService.Server.GameModeService)

	Runs the two modes of The Hob. A server runs ONE mode, resolved in order:
	  1. workspace attribute ForceMode ("Story" | "PvP")  — set it in Studio
	  2. TeleportData.Mode from the first player's join data (lobby place)
	  3. Config.Game.DefaultMode

	STORY — "The Bramwell Archive" (1–4 co-op Investigators, all Adults)
	  Tapes 01–04 from StoryData, each a sequence of objective stages with
	  set-piece hooks (Empty Closet, patio breach, walkie mimicry, sound-only
	  Tuck, storm-door siege). Party wipe (every Investigator taken) -> the
	  "Claimed by the Archive" ending. Finishing Tape 04 -> "6:00 AM Dawn", or
	  "The True Name Frequency" if the party owns all 6 Patient Tapes.
	  Progress, Patient Tapes and endings persist in a DataStore profile.

	PVP — "Who's Your Daddy?!" (Kids vs. Adults, 12:00 AM -> 6:00 AM)
	  Kids win: Mischief goal reached (unlocked openings / answered taps), or
	            every Adult taken by Tuck.
	  Adults win: survive to 6:00 AM (or every Kid leaves).
	  Kids taken by Hob return after KidTakenRespawn (unless held in an Empty
	  Closet, which rescuers must open).

	HUD state is published as workspace attributes (Constants.GameAttr) and
	Notify remotes; GameHudController renders it.

	PHASE 2 SETUP: build maps as ServerStorage.Maps.<Name> (StoryData tape.map,
	Config.PvP.Map). Each map needs PlayerSpawn parts (attribute Team). With no
	map, the current workspace is used as a graybox so systems stay testable.
]]

local Players = game:GetService("Players")
local Teams = game:GetService("Teams")
local Lighting = game:GetService("Lighting")
local ServerStorage = game:GetService("ServerStorage")
local DataStoreService = game:GetService("DataStoreService")
local CollectionService = game:GetService("CollectionService")
local RunService = game:GetService("RunService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Remotes)
local StoryData = require(Shared.StoryData)
local TargetRules = require(Shared.TargetRules)

local Lib = script.Parent:WaitForChild("Lib")
local Services = require(Lib.Services)
local PlayerState = require(Lib.PlayerState)
local WorldQuery = require(Lib.WorldQuery)

local Roles = Constants.Roles
local Modes = Constants.Modes
local GameAttr = Constants.GameAttr
local Attr = Constants.PlayerAttr

local GameMode = {}

local state = {
	mode = Modes.Lobby,
	roundToken = 0,
	mischief = 0,
	stage = nil :: StoryData.Stage?,
	stageProgress = 0,
	stageDone = false,
}

--------------------------------------------------------------------------------
-- Lazy service access
--------------------------------------------------------------------------------
local function hob()
	return Services.get("HobAI", 10)
end
local function tuck()
	return Services.get("TuckAI", 10)
end
local function closets()
	return Services.get("ClosetAmbush", 10)
end
local function openings()
	return Services.get("Openings", 10)
end

--------------------------------------------------------------------------------
-- Profiles (DataStore; safe when Studio API access is off)
--------------------------------------------------------------------------------
type Profile = { patientTapes: { [string]: boolean }, storyTape: number, endings: { [string]: boolean } }

local profileStore: DataStore? = nil
do
	local ok, store = pcall(function()
		return DataStoreService:GetDataStore(Config.Game.ProfileStore)
	end)
	if ok then
		profileStore = store
	end
end

local profiles: { [Player]: Profile } = {}
local dirty: { [Player]: boolean } = {}

local function defaultProfile(): Profile
	return { patientTapes = {}, storyTape = 1, endings = {} }
end

local function countTapes(profile: Profile): number
	local count = 0
	for _ in profile.patientTapes do
		count += 1
	end
	return count
end

local function loadProfile(player: Player)
	local profile = defaultProfile()
	if profileStore then
		local ok, data = pcall(function()
			return (profileStore :: DataStore):GetAsync(`u{player.UserId}`)
		end)
		if ok and type(data) == "table" then
			profile.patientTapes = type(data.patientTapes) == "table" and data.patientTapes or {}
			profile.storyTape = math.clamp(tonumber(data.storyTape) or 1, 1, #StoryData.Tapes)
			profile.endings = type(data.endings) == "table" and data.endings or {}
		end
	end
	profiles[player] = profile
	player:SetAttribute(Attr.PatientTapes, countTapes(profile))
end

local function saveProfile(player: Player)
	local profile = profiles[player]
	if not profile or not profileStore then
		return
	end
	dirty[player] = nil
	pcall(function()
		(profileStore :: DataStore):SetAsync(`u{player.UserId}`, profile)
	end)
end

function GameMode.getProfile(player: Player): Profile?
	return profiles[player]
end

--------------------------------------------------------------------------------
-- World helpers
--------------------------------------------------------------------------------
local function setAttr(name: string, value: any)
	workspace:SetAttribute(name, value)
end

local function notifyAll(text: string, style: string?, duration: number?)
	Remotes.Notify:FireAllClients({ text = text, style = style, duration = duration })
end

local function ensureTeams()
	local colors = {
		[Constants.TeamNames.Kids] = BrickColor.new("Bright yellow"),
		[Constants.TeamNames.Adults] = BrickColor.new("Steel blue"),
		[Constants.TeamNames.Investigators] = BrickColor.new("Medium stone grey"),
	}
	for name, color in colors do
		if not Teams:FindFirstChild(name) then
			local team = Instance.new("Team")
			team.Name = name
			team.TeamColor = color
			team.AutoAssignable = false
			team.Parent = Teams
		end
	end
end

local ROLE_TEAM = {
	[Roles.Kid] = Constants.TeamNames.Kids,
	[Roles.Adult] = Constants.TeamNames.Adults,
	[Roles.Investigator] = Constants.TeamNames.Investigators,
}

local function setRole(player: Player, role: string)
	player:SetAttribute(Attr.Role, role)
	local teamName = ROLE_TEAM[role]
	local team = teamName and Teams:FindFirstChild(teamName)
	;(player :: any).Team = if team and team:IsA("Team") then team else nil
	player.Neutral = teamName == nil
end

local function applyLighting(presetName: string)
	local preset = Config.Lighting[presetName]
	if not preset then
		return
	end
	for property, value in preset do
		pcall(function()
			(Lighting :: any)[property] = value
		end)
	end
end

local function loadMap(name: string)
	local existing = workspace:FindFirstChild(Config.Game.ActiveMapName)
	if existing then
		existing:Destroy()
	end
	local mapsFolder = ServerStorage:FindFirstChild(Config.Game.MapsFolder)
	local template = mapsFolder and mapsFolder:FindFirstChild(name)
	if not template then
		warn(`[GameMode] ServerStorage.{Config.Game.MapsFolder}.{name} not found - using the workspace as a graybox map.`)
		return
	end
	local map = template:Clone()
	map.Name = Config.Game.ActiveMapName
	map.Parent = workspace
end

local SPAWN_TEAM = {
	[Roles.Kid] = "Kids",
	[Roles.Adult] = "Adults",
	[Roles.Investigator] = "Investigators",
	[Roles.Spectator] = "Lobby",
}

local function spawnCFrameFor(player: Player): CFrame?
	local wanted = SPAWN_TEAM[TargetRules.getRole(player)] or "Lobby"
	local _, cframe = WorldQuery.randomTagged(Constants.Tags.PlayerSpawn, function(spawn)
		return spawn:GetAttribute("Team") == wanted
	end)
	if not cframe then
		_, cframe = WorldQuery.randomTagged(Constants.Tags.PlayerSpawn)
	end
	return cframe and (cframe + Vector3.new(0, 3.5, 0)) or nil
end

local function placeCharacter(player: Player)
	local character = player.Character
	local cframe = spawnCFrameFor(player)
	if character and cframe and not PlayerState.isTaken(player) then
		character:PivotTo(cframe)
	end
end

-- Fresh character at the role's spawn.
local function respawn(player: Player)
	PlayerState.resetForRound(player)
	task.spawn(function()
		local ok = pcall(function()
			player:LoadCharacter()
		end)
		if not ok then
			placeCharacter(player)
		end
	end)
end

local function playersInRole(role: string, includeTaken: boolean): { Player }
	local list = {}
	for _, player in Players:GetPlayers() do
		if TargetRules.getRole(player) == role and (includeTaken or not PlayerState.isTaken(player)) then
			table.insert(list, player)
		end
	end
	return list
end

local function disableAI()
	local h, t = Services.try("HobAI"), Services.try("TuckAI")
	if h then
		h.setEnabled(false)
	end
	if t then
		t.setEnabled(false)
	end
end

local function resetWorld()
	disableAI()
	closets().resetAll()
	openings().resetAll()
end

local function waitForPlayers(minimum: number): boolean
	setAttr(GameAttr.RoundState, "Waiting")
	while #Players:GetPlayers() < minimum do
		if minimum > 1 and RunService:IsStudio() and Config.PvP.AllowSoloInStudio and #Players:GetPlayers() >= 1 then
			return true
		end
		task.wait(1)
	end
	return true
end

--------------------------------------------------------------------------------
-- Story objectives
--------------------------------------------------------------------------------
local function objectiveText(): string
	local stage = state.stage
	if not stage then
		return ""
	end
	if stage.kind == "collect" and (stage.count or 1) > 1 then
		return `{stage.text} ({state.stageProgress}/{stage.count})`
	end
	return stage.text
end

local function completeStage()
	if state.stageDone then
		return
	end
	state.stageDone = true
	Remotes.Notify:FireAllClients({ text = "OBJECTIVE COMPLETE", style = "Objective", duration = 2 })
end

-- Called by InteractableService (StoryObjective prompts) and set pieces.
function GameMode.progressObjective(objectiveId: string, amount: number?, _player: Player?): boolean
	local stage = state.stage
	if state.mode ~= Modes.Story or not stage or stage.id ~= objectiveId or state.stageDone then
		return false
	end
	if stage.kind == "collect" then
		state.stageProgress += amount or 1
		setAttr(GameAttr.Objective, objectiveText())
		if state.stageProgress >= (stage.count or 1) then
			completeStage()
		end
		return true
	elseif stage.kind == "event" then
		completeStage()
		return true
	end
	return false
end

-- Set-piece hooks. Each may return a cleanup function.
local STAGE_HOOKS: { [string]: (stage: StoryData.Stage) -> (() -> ())? } = {}

STAGE_HOOKS.ArmEmptyCloset = function(stage)
	local closet = closets().armEmptyCloset(nil)
	if not closet then
		task.delay(3, completeStage) -- graybox without closets
		return nil
	end
	local connection = closets().EmptyClosetResolved:Connect(function(model)
		if model == closet and state.stage == stage then
			completeStage()
		end
	end)
	return function()
		connection:Disconnect()
	end
end

STAGE_HOOKS.ForceBreach = function(stage)
	local args = stage.hookArgs or {}
	local opening = args.storyKey and openings().findByStoryKey(args.storyKey)
	if not opening then
		local windows = openings().getAll(function(o)
			return o:GetAttribute("Kind") == "Window"
		end)
		opening = windows[1]
	end
	if opening then
		tuck().setEnabled(true)
		tuck().forceBreach(opening)
		notifyAll("SOMETHING IS AT THE PATIO WINDOW", "Warning", 3)
	end
	return nil
end

STAGE_HOOKS.WalkieMimicry = function(stage)
	hob().setEnabled(true)
	hob().startMimicFrenzy(stage.duration or 60)
	return function()
		hob().startMimicFrenzy(0)
	end
end

STAGE_HOOKS.TuckHearingOnly = function(_stage)
	tuck().setSenses({ sight = false, hearing = true })
	notifyAll("IT CAN'T SEE YOU. IT CAN HEAR YOU.", "Whisper", 4)
	return function()
		tuck().setSenses(nil)
	end
end

STAGE_HOOKS.BesiegeStormDoors = function(_stage)
	tuck().setBesiege(true)
	return function()
		tuck().setBesiege(false)
	end
end

local function objectivesExistFor(id: string): boolean
	for _, instance in CollectionService:GetTagged(Constants.Tags.StoryObjective) do
		if instance:GetAttribute("ObjectiveId") == id and instance:IsDescendantOf(workspace) then
			return true
		end
	end
	return false
end

local function partyWiped(): boolean
	local all = playersInRole(Roles.Investigator, true)
	if #all == 0 then
		return false
	end
	for _, player in all do
		if not PlayerState.isTaken(player) then
			return false
		end
	end
	return true
end

-- Returns "Done" | "Wiped" | "Empty" | "Aborted"
local function runStage(stage: StoryData.Stage, token: number): string
	state.stage = stage
	state.stageProgress = 0
	state.stageDone = false
	setAttr("StageId", stage.id)
	setAttr(GameAttr.Objective, objectiveText())
	Remotes.Notify:FireAllClients({ text = stage.text:upper(), style = "Objective", duration = 4 })

	local cleanup = nil
	if stage.hook and STAGE_HOOKS[stage.hook] then
		local ok, result = pcall(STAGE_HOOKS[stage.hook], stage)
		if ok then
			cleanup = result
		else
			warn(`[GameMode] Stage hook {stage.hook} failed: {result}`)
		end
	end

	local started = os.clock()
	if stage.kind == "collect" and RunService:IsStudio() and not objectivesExistFor(stage.id) then
		warn(`[GameMode] No StoryObjective with ObjectiveId "{stage.id}" in the map - auto-completing (Studio only).`)
		task.delay(Config.Story.StudioAutoCompleteSeconds, function()
			if state.stage == stage then
				completeStage()
			end
		end)
	end

	local result = "Done"
	while not state.stageDone do
		task.wait(0.5)
		if state.roundToken ~= token then
			result = "Aborted"
			break
		end
		if #Players:GetPlayers() == 0 then
			result = "Empty"
			break
		end
		if partyWiped() then
			result = "Wiped"
			break
		end
		if stage.kind == "survive" and os.clock() - started >= (stage.duration or 60) then
			completeStage()
		elseif stage.kind == "clock" and (workspace:GetAttribute(GameAttr.Clock) or 0) >= (stage.untilMinutes or 360) then
			completeStage()
		end
	end

	if cleanup then
		pcall(cleanup)
	end
	state.stage = nil
	setAttr("StageId", nil)
	return result
end

-- Returns "Complete" | "Wiped" | "Empty" | "Aborted"
local function runTape(tape: StoryData.Tape): string
	state.roundToken += 1
	local token = state.roundToken

	resetWorld()
	loadMap(tape.map)
	applyLighting(tape.lighting)
	task.wait() -- let tagged instances in the new map register
	resetWorld()

	setAttr(GameAttr.Tape, tape.index)
	setAttr(GameAttr.TapeTitle, tape.title)
	setAttr(GameAttr.TapeDate, tape.date)
	setAttr(GameAttr.Clock, tape.clockStart)
	setAttr(GameAttr.Objective, "")
	setAttr(GameAttr.RoundState, "Playing")

	for _, player in Players:GetPlayers() do
		setRole(player, Roles.Investigator)
		respawn(player)
	end
	Remotes.Notify:FireAllClients({ text = tape.title, style = "TapeCard", duration = Config.Story.TapeIntroTime })
	task.wait(Config.Story.TapeIntroTime)

	hob().setEnabled(tape.hob)
	tuck().setEnabled(tape.tuck)

	-- Tape clock (the camcorder timestamp follows it).
	task.spawn(function()
		local started = os.clock()
		while state.roundToken == token do
			local alpha = math.clamp((os.clock() - started) / math.max(tape.clockSeconds, 1), 0, 1)
			setAttr(GameAttr.Clock, tape.clockStart + (tape.clockEnd - tape.clockStart) * alpha)
			task.wait(1)
		end
	end)

	local result = "Complete"
	for _, stage in tape.stages do
		local stageResult = runStage(stage, token)
		if stageResult ~= "Done" then
			result = stageResult
			break
		end
	end

	disableAI()
	if result == "Complete" then
		Remotes.Notify:FireAllClients({ text = "■ STOP — END OF TAPE", style = "TapeCard", duration = Config.Story.TapeOutroTime })
		task.wait(Config.Story.TapeOutroTime)
	end
	state.roundToken += 1 -- stops the clock task
	return result
end

function GameMode.collectPatientTape(player: Player, index: number)
	if index < 1 or index > StoryData.PatientTapeCount then
		return
	end
	-- Co-op: every Investigator in the session archives the tape.
	local recipients = state.mode == Modes.Story and playersInRole(Roles.Investigator, true) or { player }
	if not table.find(recipients, player) then
		table.insert(recipients, player)
	end
	for _, recipient in recipients do
		local profile = profiles[recipient]
		if profile then
			profile.patientTapes[tostring(index)] = true
			recipient:SetAttribute(Attr.PatientTapes, countTapes(profile))
			dirty[recipient] = true
		end
	end
	notifyAll(`PATIENT TAPE {string.format("%02d", index)} RECOVERED — {StoryData.PatientTapes[index] or ""}`, "Tape", 5)
end

local function partyHasAllPatientTapes(): boolean
	local union = {}
	for _, player in Players:GetPlayers() do
		local profile = profiles[player]
		if profile then
			for key in profile.patientTapes do
				union[key] = true
			end
		end
	end
	for index = 1, StoryData.PatientTapeCount do
		if not union[tostring(index)] then
			return false
		end
	end
	return true
end

local function showEnding(ending: { id: string, title: string, text: string })
	setAttr(GameAttr.Ending, ending.id)
	setAttr(GameAttr.RoundState, "Ending")
	Remotes.Notify:FireAllClients({
		text = `{ending.title}\n{ending.text}`,
		style = "Ending",
		duration = Config.Story.EndingCardTime,
	})
	for _, player in Players:GetPlayers() do
		local profile = profiles[player]
		if profile then
			profile.endings[ending.id] = true
			profile.storyTape = 1 -- archive complete: next run starts at Tape 01
			saveProfile(player)
		end
	end
	task.wait(Config.Story.EndingCardTime)
	setAttr(GameAttr.Ending, nil)
end

local function runStory()
	waitForPlayers(Config.Story.MinPlayers)

	-- Resume from the furthest tape any present player has reached.
	local startTape = 1
	for _, player in Players:GetPlayers() do
		local profile = profiles[player]
		if profile then
			startTape = math.max(startTape, profile.storyTape)
		end
	end

	local finished = true
	for index = startTape, #StoryData.Tapes do
		local tape = StoryData.Tapes[index]
		local result = runTape(tape)
		if result == "Wiped" then
			showEnding(StoryData.Endings.Claimed)
			finished = false
			break
		elseif result ~= "Complete" then
			finished = false
			break
		end
		for _, player in Players:GetPlayers() do
			local profile = profiles[player]
			if profile then
				profile.storyTape = math.max(profile.storyTape, math.min(index + 1, #StoryData.Tapes))
				saveProfile(player)
			end
		end
	end

	if finished then
		showEnding(partyHasAllPatientTapes() and StoryData.Endings.TrueName or StoryData.Endings.Dawn)
	end
	resetWorld()
end

--------------------------------------------------------------------------------
-- PvP: "Who's Your Daddy?!"
--------------------------------------------------------------------------------
function GameMode.addMischief(player: Player, amount: number, reason: string?)
	if state.mode ~= Modes.PvP or workspace:GetAttribute(GameAttr.RoundState) ~= "Playing" then
		return
	end
	state.mischief += amount
	setAttr(GameAttr.Mischief, state.mischief)
	notifyAll(`{player.DisplayName} {reason or "caused mischief"} ({state.mischief}/{Config.PvP.MischiefGoal})`, "Mischief", 3)
end

local function assignTeams()
	local list = Players:GetPlayers()
	for i = #list, 2, -1 do
		local j = math.random(1, i)
		list[i], list[j] = list[j], list[i]
	end
	if #list == 1 then
		-- Studio solo test: pick with workspace attribute SoloRole ("Kid"/"Adult").
		local solo = workspace:GetAttribute("SoloRole")
		setRole(list[1], solo == Roles.Adult and Roles.Adult or Roles.Kid)
		return
	end
	local adults = math.clamp(math.floor(#list * Config.PvP.AdultRatio + 0.5), 1, #list - 1)
	for index, player in list do
		setRole(player, index <= adults and Roles.Adult or Roles.Kid)
	end
end

local function pvpWinner(): (string?, string?)
	if state.mischief >= Config.PvP.MischiefGoal then
		return "Kids", "THE HOUSE IS WIDE OPEN"
	end
	local adultsAll = playersInRole(Roles.Adult, true)
	local kidsAll = playersInRole(Roles.Kid, true)
	if #adultsAll > 0 and #playersInRole(Roles.Adult, false) == 0 then
		return "Kids", "EVERY GROWN-UP WAS TAKEN"
	end
	if (workspace:GetAttribute(GameAttr.Clock) or 0) >= 360 then
		return "Adults", "6:00 AM — THE SUN IS UP"
	end
	local solo = #Players:GetPlayers() == 1 and RunService:IsStudio()
	if not solo then
		if #kidsAll == 0 then
			return "Adults", "ALL THE KIDS WENT HOME"
		end
		if #adultsAll == 0 then
			return "Kids", "NO GROWN-UPS LEFT"
		end
	end
	return nil, nil
end

local function runPvPRound()
	waitForPlayers(Config.PvP.MinPlayers)

	-- Intermission in the lobby.
	setAttr(GameAttr.RoundState, "Intermission")
	setAttr(GameAttr.Winner, nil)
	for remaining = Config.PvP.IntermissionTime, 1, -1 do
		setAttr(GameAttr.Countdown, remaining)
		task.wait(1)
	end
	setAttr(GameAttr.Countdown, nil)
	local enough = #Players:GetPlayers() >= Config.PvP.MinPlayers
		or (RunService:IsStudio() and Config.PvP.AllowSoloInStudio and #Players:GetPlayers() >= 1)
	if not enough then
		return
	end

	state.roundToken += 1
	local token = state.roundToken
	resetWorld()
	loadMap(Config.PvP.Map)
	applyLighting(Config.PvP.Lighting)
	task.wait()
	resetWorld()

	state.mischief = 0
	setAttr(GameAttr.Mischief, 0)
	setAttr(GameAttr.MischiefGoal, Config.PvP.MischiefGoal)
	setAttr(GameAttr.Clock, 0)
	setAttr(GameAttr.TapeTitle, "WHO'S YOUR DADDY?!")
	setAttr(GameAttr.TapeDate, "OCT.31 1998")

	assignTeams()
	for _, player in Players:GetPlayers() do
		respawn(player)
	end
	setAttr(GameAttr.RoundState, "Playing")
	notifyAll(
		`KIDS: UNLOCK {Config.PvP.MischiefGoal} DOORS & WINDOWS.  ADULTS: SURVIVE UNTIL 6:00 AM.`,
		"TapeCard",
		6
	)
	hob().setEnabled(true)
	tuck().setEnabled(true)

	local started = os.clock()
	local winner, reason
	while state.roundToken == token do
		task.wait(0.25)
		local alpha = math.clamp((os.clock() - started) / Config.PvP.RoundSeconds, 0, 1)
		setAttr(GameAttr.Clock, alpha * 360)
		if #Players:GetPlayers() == 0 then
			break
		end
		winner, reason = pvpWinner()
		if winner then
			break
		end
	end

	disableAI()
	setAttr(GameAttr.RoundState, "Ending")
	setAttr(GameAttr.Winner, winner)
	if winner then
		notifyAll(`{winner:upper()} WIN — {reason}`, "Ending", Config.PvP.ResultsTime)
	end
	task.wait(Config.PvP.ResultsTime)

	state.roundToken += 1
	resetWorld()
	for _, player in Players:GetPlayers() do
		setRole(player, Roles.Spectator)
		respawn(player)
	end
	setAttr(GameAttr.TapeTitle, nil)
end

-- Kids taken by Hob outside an Empty Closet come back after a while.
PlayerState.PlayerTaken:Connect(function(player: Player, cause: string)
	if state.mode ~= Modes.PvP or cause ~= "Hob" or TargetRules.getRole(player) ~= Roles.Kid then
		return
	end
	local token = state.roundToken
	task.spawn(function()
		local waited = 0
		while waited < Config.PvP.KidTakenRespawn or closets().isHolding(player) do
			task.wait(1)
			waited += 1
			if state.roundToken ~= token or not PlayerState.isTaken(player) or player.Parent == nil then
				return
			end
		end
		PlayerState.release(player, spawnCFrameFor(player))
		Remotes.Notify:FireClient(player, { text = "YOU FOUND YOUR WAY BACK.", style = "Whisper", duration = 3 })
	end)
end)

--------------------------------------------------------------------------------
-- Players
--------------------------------------------------------------------------------
local function resolveMode(): string
	local forced = workspace:GetAttribute("ForceMode")
	if forced == Modes.Story or forced == Modes.PvP then
		return forced
	end
	local first = Players:GetPlayers()[1] or Players.PlayerAdded:Wait()
	local ok, joinData = pcall(function()
		return first:GetJoinData()
	end)
	local teleportData = ok and joinData and joinData.TeleportData
	if type(teleportData) == "table" and (teleportData.Mode == Modes.Story or teleportData.Mode == Modes.PvP) then
		return teleportData.Mode
	end
	return Config.Game.DefaultMode
end

local function onPlayerAdded(player: Player)
	loadProfile(player)
	local playing = workspace:GetAttribute(GameAttr.RoundState) == "Playing"
	if state.mode == Modes.Story and playing then
		setRole(player, Roles.Investigator) -- drop-in co-op
	else
		setRole(player, Roles.Spectator)
	end
	player.CharacterAdded:Connect(function()
		task.defer(placeCharacter, player)
	end)
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end

Players.PlayerRemoving:Connect(function(player)
	saveProfile(player)
	profiles[player] = nil
	dirty[player] = nil
end)

game:BindToClose(function()
	for _, player in Players:GetPlayers() do
		saveProfile(player)
	end
end)

-- Periodic save of dirty profiles (patient tapes).
task.spawn(function()
	while true do
		task.wait(60)
		for player in dirty do
			if player.Parent then
				saveProfile(player)
			end
		end
	end
end)

--------------------------------------------------------------------------------
-- Boot
--------------------------------------------------------------------------------
function GameMode.getMode(): string
	return state.mode
end

Services.register("GameMode", GameMode)

ensureTeams()
setAttr(GameAttr.Mode, Modes.Lobby)

task.spawn(function()
	state.mode = resolveMode()
	setAttr(GameAttr.Mode, state.mode)
	print(`[GameMode] Running {state.mode} mode`)
	while true do
		local ok, err = pcall(state.mode == Modes.Story and runStory or runPvPRound)
		if not ok then
			warn(`[GameMode] loop error: {err}`)
			disableAI()
		end
		task.wait(3)
	end
end)
