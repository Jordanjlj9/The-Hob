--[[
	Config  (ReplicatedStorage.Shared.Config)

	Every tunable for The Hob in one place. Server and client both read it.

	PHASE 2 SETUP:
	  * Paste uploaded asset ids into Config.Assets ("rbxassetid://123").
	    An empty string means "not imported yet": every system skips that asset
	    gracefully, so Phase 1 runs without any art or audio.
	  * Animation names match the Blender/Eclipse clip names from GAME.md.
	  * Hob/Tuck rigs go in ServerStorage.Entities as Models named "Hob" and "Tuck"
	    (Humanoid or AnimationController + Animator, PrimaryPart = HumanoidRootPart,
	    a "Head" part). Tuck's neck motors must be named Neck_Lower / Neck_Mid /
	    Neck_Upper and the jaw motor Jaw_Bone.

	CONTENT RATING: Moderate. Nothing here deals damage. Threats reduce Sanity,
	stun, or pull players "into the dark" (spectator) — no blood, no gore.
]]

local Config = {}

Config.Debug = false

--------------------------------------------------------------------------------
-- Assets (Phase 2)
--------------------------------------------------------------------------------
Config.Assets = {
	Animations = {
		Hob_Idle = "",
		Hob_Walk = "",
		Hob_Stare = "",
		Hob_ClosetFold = "",
		Hob_ClosetEmerge = "",
		Hob_WindowTap = "",
		Hob_Lunge = "",
		Tuck_Idle = "",
		Tuck_Walk = "",
		Tuck_DoorPound = "",
		Tuck_NeckHeadClamp = "",
		Tuck_Drag = "",
		Tuck_Recoil = "",
	},
	-- A table of ids picks one at random each play.
	Sounds = {
		LouverRattle = "",
		ClosetCreak = "",
		WindowTap = "",
		DoorTap = "",
		DoorPound = "",
		WindowPound = "",
		OpeningBreach = "",
		HobWhisper = "",
		HobLunge = "",
		JumpscareSting = "",
		BehindYouBreath = "",
		TuckGrowl = "",
		NeckCreak = "",
		DragScrape = "",
		FlashlightClick = "",
		CamcorderBeep = "",
		StaticHiss = "",
		MimicVoice = "",
		Pickup = "",
		TapeInsert = "",
	},
	Images = {
		StaticNoise = "", -- tileable noise texture for the VHS static overlay
		Scanlines = "", -- tileable horizontal scanlines
		CoverHands = "", -- first-person hands covering the lens (transparent PNG)
		HobJumpscareFace = "", -- Hob's featureless face for lunge flashes (no gore)
	},
}

--------------------------------------------------------------------------------
-- Entities
--------------------------------------------------------------------------------
Config.Entities = {
	TemplateFolder = "Entities", -- ServerStorage.Entities
	LiveFolder = "LiveEntities", -- workspace.LiveEntities
	-- Faint cold rim light so silhouettes read at Graphics Quality Level 1.
	-- Skipped if the imported rig already contains a light named "RimLight".
	RimLight = { Enabled = true, Brightness = 0.6, Range = 9, Color = Color3.fromRGB(150, 170, 200) },
	-- Heights used for the invisible logic proxy when a rig is not imported yet.
	ProxyHeight = { Hob = 6.4, Tuck = 7.2 },
}

--------------------------------------------------------------------------------
-- Player
--------------------------------------------------------------------------------
Config.Player = {
	WalkSpeed = 12,
	LimboCFrame = CFrame.new(0, 900, 0), -- where "taken" characters are parked (out of sight)
	LookSyncRate = 8, -- camera look vector reports per second (used for DotProduct checks)
}

Config.Sanity = {
	Max = 100,
	RegenPerSecond = 1.0, -- only inside SafeRoom volumes or while Night-Shot is off and no entity is near
	SafeRoomRegenPerSecond = 4.0,
	DisorientTime = 4, -- Adults/Investigators at 0 sanity are disoriented, never snatched by Hob
	DisorientResetTo = 30,
}

--------------------------------------------------------------------------------
-- 1998 Hi-8 Camcorder HUD
--------------------------------------------------------------------------------
Config.Camcorder = {
	NightShotKey = Enum.KeyCode.F,
	NightShotGamepad = Enum.KeyCode.ButtonY,
	TapeYear = 1998,
	BatteryMax = 100,
	NightShotDrainPerSecond = 1.25, -- ~80 s of Night-Shot per full set of AAs
	IdleDrainPerSecond = 0.02, -- recording always sips a little
	LowBatteryThreshold = 20,
	BatteryPickupAmount = 60,
	RecBlinkPeriod = 1.0,
	NightShotExposureBoost = 1.4,
	NightShotLampRange = 26,
	NightShotLampBrightness = 1.1,
	NightShotTint = Color3.fromRGB(140, 255, 150),
	-- Interference meter: distance (studs) at which each source starts to register.
	StaticRange = { Hob = 60, Tuck = 75, HobDuplicate = 28, HobCloset = 24 },
	StaticWeight = { Hob = 1.0, Tuck = 1.0, HobDuplicate = 0.6, HobCloset = 0.45 },
	StaticSmoothing = 6, -- higher = snappier
	StaticBurstSeconds = 0.9, -- jumpscare spike length
}

--------------------------------------------------------------------------------
-- Cover Your Eyes [C]
--------------------------------------------------------------------------------
Config.CoverEyes = {
	Key = Enum.KeyCode.C,
	Gamepad = Enum.KeyCode.ButtonL1,
	RaiseTime = 0.35,
	LowerTime = 0.22,
	MaxDarkness = 0.96, -- screen coverage at full raise (light still leaks between fingers)
	-- EqualizerSoundEffect is Roblox's low-pass: kill highs, dip mids.
	MuffleLowGain = 0,
	MuffleMidGain = -14,
	MuffleHighGain = -40,
	MuffleVolumeScale = 0.6,
	WalkSpeed = 6,
	ToggleSpamLimit = 12, -- max toggles per second before the server ignores input
}

--------------------------------------------------------------------------------
-- Flashlight (Mag-Lite) [Q]
--------------------------------------------------------------------------------
Config.Flashlight = {
	Key = Enum.KeyCode.Q,
	Gamepad = Enum.KeyCode.ButtonX,
	AllowedRoles = { Investigator = true, Adult = true },
	Range = 55,
	BeamDot = 0.94, -- cos(~20°): how centred a target must be in the beam
	Brightness = 3,
	Angle = 40,
	Color = Color3.fromRGB(255, 244, 214),
}

--------------------------------------------------------------------------------
-- Closets
--------------------------------------------------------------------------------
Config.Closet = {
	PromptKey = Enum.KeyCode.E,
	PromptHold = 0.35,
	PromptDistance = 7,
	HideRoles = { Kid = true, Investigator = true }, -- Adults must keep moving in PvP
	RattleRange = 12, -- louver/wood rattles are only audible inside 12 studs
	RattleInterval = { 7, 15 },
	RattleVolume = 0.45,
	FoldDuration = 1.6, -- Hob_ClosetFold fallback length
	SnatchDelay = 1.2,
	CooldownTime = 6,
	EmptiedTimeout = 90, -- an unopened Empty Closet eventually lets its victim go
	BehindDistance = 4.5, -- how far behind the rescuer Hob appears
	BehindTurnDot = 0.55, -- DotProduct threshold: camera look vs direction to Hob
	BehindTimeout = 7,
	BehindSanityLoss = 30,
	DoorSwingDegrees = 95,
}

--------------------------------------------------------------------------------
-- Openings (doors / windows / deadbolts)
--------------------------------------------------------------------------------
Config.Openings = {
	PromptDistance = 8,
	KidUnlockHold = 1.4,
	KidUnlockChildproofedHold = 4.0,
	AdultLockHold = 0.9,
	AdultChildproofHold = 2.2,
	AdultRepairHold = 3.5,
	Durability = 6, -- pound strain a locked opening withstands
	ChildproofDurability = 10,
	StormDoorDurability = 18,
	MischiefCooldown = 30, -- same opening can only score mischief this often
}

--------------------------------------------------------------------------------
-- Hob (targets Children in PvP; manipulates Investigators in Story)
--------------------------------------------------------------------------------
Config.Hob = {
	ThinkInterval = 0.5,
	FastTick = 0.1,
	WalkSpeed = 8,
	StareRange = 45,
	LockAcquireTime = 1.2, -- seconds of unbroken line of sight before Hob locks on
	LockReleaseCoverTime = 4.0, -- covering this long makes Hob lose interest
	LockedLungeTime = 6.0, -- locked and never covered: Hob lunges anyway
	LungeRange = 55,
	LungeCooldown = 8,
	LungeSanityLoss = 35,
	LungeStunTime = 1.4,
	LungeStunSpeed = 3,
	BehaviorCooldowns = { WindowTap = 25, ClosetHide = 30, Duplicates = 35, Mimic = 18, Stalk = 6, HuntCloset = 10 },
	BehaviorWeights = { WindowTap = 3, ClosetHide = 3, Duplicates = 2, Mimic = 2, Stalk = 4 },
	TapDuration = 9,
	TapAcceptRange = 10,
	TapPromptKey = Enum.KeyCode.R,
	TapShooSanityLoss = 4,
	InvitationDuration = 60, -- answered taps mark a Kid as Hob's favourite for this long
	ClosetHideDuration = { 25, 45 },
	SnatchAdultSafeRadius = 18, -- Hob will not snatch a hiding Kid with an Adult this close
	MaxDuplicates = 3,
	DuplicateLifetime = 45,
	DuplicateDissolveBeamTime = 0.7,
	DuplicateSearchRadius = 80,
	MimicHearingRange = 70,
}

-- Voice-mimicry lines. "{name}" is replaced with a teammate's name.
Config.MimicLines = {
	Story = {
		"...can you hear me? I'm on the second floor. Follow my voice.",
		"I found another tape. In the closet. Come look.",
		"Don't trust the others. Just come to me.",
		"It's safe in here. I promise. Come in.",
		"Static's bad... switch off your light... I'm right here.",
	},
	PvP = {
		"Sweetie? Come here. I have a surprise in the closet.",
		"Hey kiddo, open the window for me. I'm locked out.",
		"Psst. Over here. The grown-ups can't find you here.",
		"Come play. The closet is the best hiding spot.",
	},
}

--------------------------------------------------------------------------------
-- Tuck (targets Adults only: Investigators in Story, Team Adults in PvP)
--------------------------------------------------------------------------------
Config.Tuck = {
	ThinkInterval = 0.25,
	PatrolSpeed = 8,
	ChaseSpeed = 13,
	SightRange = 70,
	SightDot = 0.35, -- forward cone for sight checks
	HearingRange = 40,
	QuietSpeed = 9, -- players moving slower than this are silent
	HuntGiveUpTime = 25,
	InsideMaxTime = 120, -- after this long inside he leaves to patrol again
	PoundCycles = 4,
	PoundInterval = 1.3,
	PoundStrain = 1,
	NeckReach = 16,
	ClampWindup = 0.65,
	ClampCooldown = 4,
	NeckSegmentExtend = 1.8, -- studs each of the 3 neck segments slides out
	NeckExtendAxis = Vector3.new(0, 0, -1), -- motor-local axis the neck extends along
	JawOpenDegrees = 55,
	JawAxis = Vector3.new(1, 0, 0),
	RescueWindow = 3.5, -- seconds teammates have to shine a light on Tuck's head
	RescueBeamTime = 0.3, -- unbroken beam time needed inside the window
	DragSpeed = 7,
	DragHoldOffset = 3.2, -- victim distance in front of Tuck's head while dragged
	StunTime = 6,
}

--------------------------------------------------------------------------------
-- Game modes
--------------------------------------------------------------------------------
Config.Game = {
	DefaultMode = "Story", -- override in Studio with workspace attribute ForceMode = "PvP"
	MapsFolder = "Maps", -- ServerStorage.Maps.<MapName>
	ActiveMapName = "ActiveMap",
	ProfileStore = "TheHob_Profile_v1",
}

Config.Story = {
	MinPlayers = 1,
	MaxPlayers = 4,
	TapeIntroTime = 6,
	TapeOutroTime = 6,
	EndingCardTime = 14,
	-- Studio graybox helper: a "collect" stage with no StoryObjective in the map
	-- auto-completes after this many seconds (Studio only) so tapes can be tested.
	StudioAutoCompleteSeconds = 8,
}

Config.PvP = {
	Map = "SuburbanHouse", -- ServerStorage.Maps.SuburbanHouse (2-story PvP house)
	Lighting = "House",
	MinPlayers = 2,
	AllowSoloInStudio = true,
	IntermissionTime = 20,
	RoundSeconds = 480, -- 12:00 AM -> 6:00 AM
	AdultRatio = 0.4,
	MischiefGoal = 8,
	KidTakenRespawn = 25,
	ResultsTime = 10,
}

--------------------------------------------------------------------------------
-- Lighting presets (Level-1 safe: fog + ambient carry the mood, not shadows)
--------------------------------------------------------------------------------
Config.Lighting = {
	House = {
		ClockTime = 0.5,
		Brightness = 0.4,
		Ambient = Color3.fromRGB(18, 20, 26),
		OutdoorAmbient = Color3.fromRGB(24, 28, 36),
		FogColor = Color3.fromRGB(8, 10, 14),
		FogStart = 10,
		FogEnd = 150,
		ExposureCompensation = 0,
	},
	Clinic = {
		ClockTime = 1.5,
		Brightness = 0.3,
		Ambient = Color3.fromRGB(22, 26, 24),
		OutdoorAmbient = Color3.fromRGB(20, 24, 22),
		FogColor = Color3.fromRGB(12, 16, 14),
		FogStart = 8,
		FogEnd = 120,
		ExposureCompensation = -0.2,
	},
	Void = {
		ClockTime = 0,
		Brightness = 0,
		Ambient = Color3.fromRGB(4, 4, 6),
		OutdoorAmbient = Color3.fromRGB(4, 4, 6),
		FogColor = Color3.fromRGB(0, 0, 0),
		FogStart = 0,
		FogEnd = 55,
		ExposureCompensation = -0.5,
	},
	Estate = {
		ClockTime = 3.5,
		Brightness = 0.5,
		Ambient = Color3.fromRGB(20, 18, 24),
		OutdoorAmbient = Color3.fromRGB(30, 28, 40),
		FogColor = Color3.fromRGB(14, 12, 18),
		FogStart = 15,
		FogEnd = 180,
		ExposureCompensation = 0,
	},
}

return Config
