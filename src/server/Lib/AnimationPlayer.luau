--[[
	AnimationPlayer  (ServerScriptService.Server.Lib.AnimationPlayer)

	Plays named clips from Config.Assets.Animations on an entity rig. Server-
	played tracks on a server-owned Animator replicate to every client.

		local track, length = AnimationPlayer.play(hob, "Hob_ClosetFold", { fallbackLength = 1.6 })
		task.wait(length)

	If the clip id is "" (not uploaded yet) or the rig has no Animator, nothing
	plays and `fallbackLength` is returned so state-machine timing still works.

	PHASE 2: export the Eclipse clips from hob.blend / tuck.blend, upload them,
	and paste the ids into Config.Assets.Animations. Add animation events named
	"Impact" (pound), "Clamp" (neck) if you want frame-accurate sync later.
]]

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared").Config)

local AnimationPlayer = {}

local animationCache: { [string]: Animation } = {}
local trackCache: { [Instance]: { [string]: AnimationTrack } } = setmetatable({}, { __mode = "k" }) :: any

local function getAnimator(model: Model): Animator?
	local controller = model:FindFirstChildOfClass("Humanoid") or model:FindFirstChildOfClass("AnimationController")
	if not controller then
		return nil
	end
	local animator = controller:FindFirstChildOfClass("Animator")
	if not animator then
		animator = Instance.new("Animator")
		animator.Parent = controller
	end
	return animator
end

export type PlayOptions = {
	fallbackLength: number?,
	looped: boolean?,
	fadeTime: number?,
	speed: number?,
	priority: Enum.AnimationPriority?,
}

function AnimationPlayer.play(model: Model, name: string, options: PlayOptions?): (AnimationTrack?, number)
	local opts: PlayOptions = options or {}
	local fallback = opts.fallbackLength or 1
	local id = Config.Assets.Animations[name]
	if type(id) ~= "string" or id == "" then
		return nil, fallback
	end
	local animator = getAnimator(model)
	if not animator then
		return nil, fallback
	end

	trackCache[animator] = trackCache[animator] or {}
	local track = trackCache[animator][name]
	if not track then
		local animation = animationCache[id]
		if not animation then
			animation = Instance.new("Animation")
			animation.AnimationId = id
			animationCache[id] = animation
		end
		local ok, loaded = pcall(animator.LoadAnimation, animator, animation)
		if not ok then
			warn(`[AnimationPlayer] Failed to load {name}: {loaded}`)
			return nil, fallback
		end
		track = loaded
		trackCache[animator][name] = track
	end

	track.Looped = opts.looped or false
	track.Priority = opts.priority or Enum.AnimationPriority.Action
	track:Play(opts.fadeTime or 0.15, 1, opts.speed or 1)
	local length = track.Length > 0 and track.Length / (opts.speed or 1) or fallback
	return track, length
end

function AnimationPlayer.stop(model: Model, name: string, fadeTime: number?)
	local animator = getAnimator(model)
	local tracks = animator and trackCache[animator]
	local track = tracks and tracks[name]
	if track then
		track:Stop(fadeTime or 0.2)
	end
end

function AnimationPlayer.stopAll(model: Model)
	local animator = getAnimator(model)
	if animator then
		for _, track in animator:GetPlayingAnimationTracks() do
			track:Stop(0.2)
		end
	end
end

return AnimationPlayer
