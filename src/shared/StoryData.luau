--[[
	StoryData  (ReplicatedStorage.Shared.StoryData)

	Story Mode — "The Bramwell Archive". Tapes 01–04, their sequential objective
	stages, 6 collectible Patient Tapes and the 3 endings.

	Stage kinds (handled by GameModeService):
	  collect  - advance by triggering StoryObjective-tagged interactables whose
	             ObjectiveId attribute == stage.id, `count` times.
	  event    - completed by a system signal (Empty Closet resolved, exit reached...).
	  survive  - completes after `duration` seconds.
	  clock    - completes when the tape clock (ClockMinutes) reaches `untilMinutes`.

	`hook` names a set-piece GameModeService runs when the stage begins
	(see STAGE_HOOKS in GameModeService.server.luau).

	PHASE 2 SETUP: build each map as ServerStorage.Maps.<map> and tag the
	interactables with StoryObjective + ObjectiveId matching the ids below.
]]

export type Stage = {
	id: string,
	text: string,
	kind: "collect" | "event" | "survive" | "clock",
	count: number?,
	duration: number?,
	untilMinutes: number?,
	hook: string?,
	hookArgs: { [string]: any }?,
}

export type Tape = {
	index: number,
	key: string,
	title: string,
	date: string,
	map: string,
	lighting: string,
	clockStart: number, -- minutes after midnight
	clockEnd: number,
	clockSeconds: number, -- real seconds for clockStart -> clockEnd
	hob: boolean,
	tuck: boolean,
	stages: { Stage },
}

local StoryData = {}

StoryData.Tapes = {
	{
		index = 1,
		key = "Tape01",
		title = "TAPE 01: THE SEALED MERCER HOUSE",
		date = "OCT.30 1998",
		map = "MercerHouse",
		lighting = "House",
		clockStart = 0,
		clockEnd = 120,
		clockSeconds = 900,
		hob = true,
		tuck = true,
		stages = {
			{ id = "recover_camcorders", text = "Recover the Hi-8 camcorders", kind = "collect", count = 3 },
			{ id = "fuse_box", text = "Restore the fuse-box circuits", kind = "collect", count = 3 },
			{
				id = "empty_closet",
				text = "Check the upstairs closet",
				kind = "event",
				hook = "ArmEmptyCloset",
			},
			{
				id = "escape_patio",
				text = "Escape before he gets in",
				kind = "collect", -- StoryObjective exit trigger with ObjectiveId "escape_patio"
				count = 1,
				hook = "ForceBreach",
				hookArgs = { storyKey = "PatioWindow" },
			},
		},
	},
	{
		index = 2,
		key = "Tape02",
		title = "TAPE 02: THE BRAMWELL CLINIC",
		date = "MAR.14 1984",
		map = "BramwellClinic",
		lighting = "Clinic",
		clockStart = 60,
		clockEnd = 180,
		clockSeconds = 900,
		hob = true,
		tuck = false,
		stages = {
			{ id = "mirror_symbols", text = "Read the symbols in the two-way mirrors", kind = "collect", count = 3 },
			{
				id = "resist_mimicry",
				text = "Regroup. Trust nothing on the walkie.",
				kind = "survive",
				duration = 75,
				hook = "WalkieMimicry",
			},
			{ id = "archive_vault", text = "Unlock Dr. Bramwell's archive vault", kind = "collect", count = 1 },
		},
	},
	{
		index = 3,
		key = "Tape03",
		title = "TAPE 03: THE LAND OF NOTHINGNESS",
		date = "??.?? ????",
		map = "VoidRift",
		lighting = "Void",
		clockStart = 0,
		clockEnd = 0,
		clockSeconds = 1,
		hob = false,
		tuck = true,
		stages = {
			{
				id = "cassette_echoes",
				text = "Follow the cassette echoes",
				kind = "collect",
				count = 5,
				hook = "TuckHearingOnly",
			},
			{ id = "exit_rift", text = "Find the way out of the static", kind = "collect", count = 1 },
		},
	},
	{
		index = 4,
		key = "Tape04",
		title = "TAPE 04: BRAMWELL ESTATE",
		date = "OCT.31 1998",
		map = "BramwellEstate",
		lighting = "Estate",
		clockStart = 300,
		clockEnd = 360,
		clockSeconds = 600,
		hob = true,
		tuck = true,
		stages = {
			{
				id = "sync_frequencies",
				text = "Sync the 4 reel-to-reel intercom frequencies",
				kind = "collect",
				count = 4,
				hook = "BesiegeStormDoors",
			},
			{ id = "hold_until_dawn", text = "Hold out until 6:00 AM", kind = "clock", untilMinutes = 360 },
		},
	},
} :: { Tape }

StoryData.PatientTapeCount = 6

StoryData.PatientTapes = {
	[1] = "PATIENT 01 — 'The boy who heard tapping'",
	[2] = "PATIENT 02 — 'Night terrors, closet fixation'",
	[3] = "PATIENT 03 — 'Says the tall one is patient'",
	[4] = "PATIENT 04 — 'Neck. He keeps saying neck.'",
	[5] = "PATIENT 05 — 'Session recorded backwards'",
	[6] = "PATIENT 06 — 'The true name, whispered'",
}

StoryData.Endings = {
	Dawn = { id = "Dawn", title = "6:00 AM — DAWN", text = "The sun comes up. The tape runs out." },
	Claimed = {
		id = "Claimed",
		title = "CLAIMED BY THE ARCHIVE",
		text = "Nobody stopped recording. Nobody came back.",
	},
	TrueName = {
		id = "TrueName",
		title = "THE TRUE NAME FREQUENCY",
		text = "Six voices. One name. The static finally goes quiet.",
	},
}

function StoryData.getTape(index: number): Tape?
	return StoryData.Tapes[index]
end

return StoryData
