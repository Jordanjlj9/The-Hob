--[[
	Constants  (ReplicatedStorage.Shared.Constants)

	CollectionService tags, attribute names, roles and modes shared by the
	server and the client. Nothing in here yields or has side effects.

	PHASE 2 SETUP:
	  Tag Studio instances with the exact tag strings below (Properties > Tags
	  or the Tag Editor). Each tag comment lists the instance type expected and
	  the optional children/attributes the systems look for.
]]

local Constants = {}

Constants.Tags = table.freeze({
	-- Model. Children (all optional): "Interior" (Part/Attachment: where a hider stands),
	-- "Front" (Part/Attachment: where Hob/victims stand outside), "Door" (Model/Part) +
	-- "DoorHinge" (Part/Attachment: pivot for the door swing), "PromptPart" (Part).
	-- Attribute StoryCloset = true marks the Tape 01 Empty-Closet set piece.
	AmbushCloset = "AmbushCloset",

	-- BasePart or Model: a door/window/deadbolt. Attributes: Kind ("Door"|"Window"|"StormDoor"),
	-- Locked (bool, default true), Childproofed (bool), StoryKey (string, e.g. "PatioWindow").
	-- Optional child Attachment "Outside" marks the exterior side (Tuck/Hob stand there).
	Opening = "Opening",

	-- BasePart/Attachment: a dark doorway where Hob's stationary shadow duplicates stand.
	-- The part's LookVector is the direction the duplicate faces.
	DarkDoorway = "DarkDoorway",

	-- BasePart: pitch-black pocket that Tuck drags victims into and Hob retreats to.
	DarknessAnchor = "DarknessAnchor",

	-- BasePart: dark vantage point Hob relocates to while stalking.
	HobLurkPoint = "HobLurkPoint",

	-- BasePart: outdoor patrol waypoint for Tuck.
	TuckPatrolPoint = "TuckPatrolPoint",

	-- BasePart (invisible, CanCollide off): lit safe-room volume. Hob cannot snatch Kids inside.
	SafeRoom = "SafeRoom",

	-- BasePart: spawn point. Attribute Team = "Kids" | "Adults" | "Investigators" | "Lobby".
	PlayerSpawn = "PlayerSpawn",

	-- BasePart/Model: AA battery pickup for the camcorder's Night-Shot.
	AABattery = "AABattery",

	-- BasePart/Model: Dr. Bramwell patient cassette. Attribute TapeIndex = 1..6.
	PatientTape = "PatientTape",

	-- BasePart/Model: story interactable. Attribute ObjectiveId (matches StoryData stage id),
	-- optional ObjectText (prompt label) and ActionText.
	StoryObjective = "StoryObjective",

	-- Applied at runtime by the server; never tag these by hand.
	HobEntity = "HobEntity",
	TuckEntity = "TuckEntity",
	HobDuplicate = "HobDuplicate",
})

Constants.Roles = table.freeze({
	Investigator = "Investigator", -- Story Mode (adults)
	Kid = "Kid", -- PvP Team Kids
	Adult = "Adult", -- PvP Team Adults
	Spectator = "Spectator", -- lobby / waiting for next round
})

Constants.Modes = table.freeze({
	Lobby = "Lobby",
	Story = "Story",
	PvP = "PvP",
})

Constants.TeamNames = table.freeze({
	Kids = "Kids",
	Adults = "Adults",
	Investigators = "Investigators",
})

-- Player attributes. Server-authored; they replicate to every client.
Constants.PlayerAttr = table.freeze({
	Role = "Role",
	Taken = "Taken", -- bool: pulled into darkness (spectating)
	TakenBy = "TakenBy", -- "Hob" | "Tuck"
	Sanity = "Sanity", -- 0..Config.Sanity.Max
	CoveringEyes = "CoveringEyes",
	HobLockedOn = "HobLockedOn",
	HiddenIn = "HiddenIn", -- ClosetId string while hiding in a closet
	Dragged = "Dragged",
	FlashlightOn = "FlashlightOn",
	InSafeRoom = "InSafeRoom",
	HobInvited = "HobInvited", -- server time a Kid answered Hob's tapping
	PatientTapes = "PatientTapes", -- count of collected patient tapes (profile)
})

-- Workspace attributes: global round / story state for HUDs.
Constants.GameAttr = table.freeze({
	Mode = "GameMode",
	RoundState = "RoundState", -- "Waiting" | "Intermission" | "Playing" | "Ending"
	Clock = "ClockMinutes", -- minutes after midnight (float); 360 = 6:00 AM
	Tape = "Tape",
	TapeTitle = "TapeTitle",
	TapeDate = "TapeDate", -- e.g. "OCT.31 1998"
	Objective = "Objective",
	Mischief = "Mischief",
	MischiefGoal = "MischiefGoal",
	Winner = "Winner",
	Ending = "Ending",
	Countdown = "Countdown",
})

-- AmbushCloset states (Model attribute "State").
Constants.ClosetState = table.freeze({
	Idle = "Idle",
	Occupied = "Occupied", -- a player is hiding inside
	HobInside = "HobInside", -- Hob folded in, rattling
	Emptied = "Emptied", -- someone was snatched; Behind-You trap armed
	Cooldown = "Cooldown",
})

return table.freeze(Constants)
