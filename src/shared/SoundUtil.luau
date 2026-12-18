--[[
	SoundUtil  (ReplicatedStorage.Shared.SoundUtil)

	Plays Config.Assets.Sounds entries. Missing ids ("") are skipped silently so
	Phase 1 runs with no audio imported.

	All world sounds are routed through SoundService.World (a SoundGroup). The
	Cover-Your-Eyes muffle (EqualizerSoundEffect low-pass) is applied to that
	group on the covering client only.

	PHASE 2 SETUP: any Sound you place by hand in Studio should also set
	SoundGroup = SoundService.World (the client auto-routes orphans as a fallback).
]]

local SoundService = game:GetService("SoundService")
local RunService = game:GetService("RunService")
local Debris = game:GetService("Debris")

local Config = require(script.Parent.Config)

local SoundUtil = {}

local WORLD_GROUP = "World"

function SoundUtil.getWorldGroup(): SoundGroup?
	local group = SoundService:FindFirstChild(WORLD_GROUP)
	if group then
		return group :: SoundGroup
	end
	if RunService:IsServer() then
		local created = Instance.new("SoundGroup")
		created.Name = WORLD_GROUP
		created.Volume = 1
		created.Parent = SoundService
		return created
	end
	return SoundService:WaitForChild(WORLD_GROUP, 5) :: SoundGroup?
end

function SoundUtil.resolveId(key: string): string?
	local entry = Config.Assets.Sounds[key]
	if type(entry) == "table" then
		if #entry == 0 then
			return nil
		end
		entry = entry[math.random(1, #entry)]
	end
	if type(entry) ~= "string" or entry == "" then
		return nil
	end
	return entry
end

export type PlayOptions = {
	Volume: number?,
	PlaybackSpeed: number?,
	RollOffMaxDistance: number?,
	RollOffMinDistance: number?,
	Looped: boolean?,
	Lifetime: number?,
	RollOffMode: Enum.RollOffMode?, -- Linear = hard audible cut-off at RollOffMaxDistance
}

--[[
	Play a sound at a BasePart/Attachment (3D), a Vector3 (3D, temporary
	attachment), or nil (2D, parented to SoundService).
	Returns the Sound, or nil if the asset is not imported yet.
]]
function SoundUtil.play(key: string, at: (Instance | Vector3)?, options: PlayOptions?): Sound?
	local id = SoundUtil.resolveId(key)
	if not id then
		return nil
	end
	local opts: PlayOptions = options or {}

	local sound = Instance.new("Sound")
	sound.Name = key
	sound.SoundId = id
	sound.Volume = opts.Volume or 0.8
	sound.PlaybackSpeed = opts.PlaybackSpeed or 1
	sound.Looped = opts.Looped or false
	sound.RollOffMode = opts.RollOffMode or Enum.RollOffMode.InverseTapered
	sound.RollOffMinDistance = opts.RollOffMinDistance or 4
	sound.RollOffMaxDistance = opts.RollOffMaxDistance or 80
	sound.SoundGroup = SoundUtil.getWorldGroup()

	-- Instance destroyed once a one-shot finishes (temp attachment or the sound itself).
	local disposable: Instance = sound
	if typeof(at) == "Vector3" then
		local attachment = Instance.new("Attachment")
		attachment.Name = key .. "_Emitter"
		attachment.WorldPosition = at
		attachment.Parent = workspace.Terrain
		disposable = attachment
		sound.Parent = attachment
	elseif typeof(at) == "Instance" then
		sound.Parent = at
	else
		sound.Parent = SoundService
	end

	sound:Play()

	if not sound.Looped then
		local lifetime = opts.Lifetime or 12
		Debris:AddItem(disposable, lifetime)
	end
	return sound
end

return SoundUtil
