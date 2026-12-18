--[[
	CoverEyesService  (ServerScriptService.Server.CoverEyesService)

	Server half of "Cover Your Eyes" [C]. The client (CoverEyesController)
	handles the hands/vignette and the low-pass audio muffle; the server owns
	the gameplay truth:

	  * CoveringEyes player attribute (Hob cannot acquire a lock while it is set,
	    and HobAIService counts covered time to break an existing lock).
	  * Slower walking while covered.
	  * RELEASE VALIDATION: when a player uncovers while the server says Hob is
	    locked on (HobLockedOn attribute — server-authored, so it cannot be
	    spoofed), HobAIService.onUncovered() re-checks range / line of sight /
	    cooldown and performs the psychological lunge (sanity loss + jumpscare;
	    never damage).
]]

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Remotes)
local TargetRules = require(Shared.TargetRules)

local Lib = script.Parent:WaitForChild("Lib")
local Services = require(Lib.Services)
local PlayerState = require(Lib.PlayerState)

local Attr = Constants.PlayerAttr
local cfg = Config.CoverEyes

local CoverEyes = {}

local coverStarted: { [Player]: number } = {}
local toggleWindow: { [Player]: { start: number, count: number } } = {}

function CoverEyes.isCovering(player: Player): boolean
	return player:GetAttribute(Attr.CoveringEyes) == true
end

-- Seconds the player has been continuously covering (0 if not covering).
function CoverEyes.coverDuration(player: Player): number
	local started = coverStarted[player]
	return started and (os.clock() - started) or 0
end

local function setCovering(player: Player, covering: boolean, fromClient: boolean)
	if CoverEyes.isCovering(player) == covering then
		return
	end
	if covering then
		coverStarted[player] = os.clock()
		player:SetAttribute(Attr.CoveringEyes, true)
		PlayerState.setSpeedModifier(player, "CoverEyes", cfg.WalkSpeed)
	else
		local duration = CoverEyes.coverDuration(player)
		coverStarted[player] = nil
		player:SetAttribute(Attr.CoveringEyes, nil)
		PlayerState.setSpeedModifier(player, "CoverEyes", nil)

		-- Peeking while Hob is still locked on: server-validated lunge.
		if fromClient and player:GetAttribute(Attr.HobLockedOn) then
			local hob = Services.try("HobAI")
			if hob then
				hob.onUncovered(player, duration)
			end
		end
	end
end

-- Forced uncover (taken, dragged, round end) never triggers a lunge.
-- Also cleans up if another system already cleared the attribute.
function CoverEyes.forceUncover(player: Player)
	setCovering(player, false, false)
	coverStarted[player] = nil
	PlayerState.setSpeedModifier(player, "CoverEyes", nil)
end

Remotes.CoverEyes.OnServerEvent:Connect(function(player: Player, covering: any)
	if type(covering) ~= "boolean" then
		return
	end
	-- Spam guard.
	local now = os.clock()
	local window = toggleWindow[player]
	if not window or now - window.start > 1 then
		window = { start = now, count = 0 }
		toggleWindow[player] = window
	end
	window.count += 1
	if window.count > cfg.ToggleSpamLimit then
		return
	end

	if covering and not TargetRules.isActive(player) then
		return
	end
	setCovering(player, covering, true)
end)

local function watch(player: Player)
	local function check()
		if player:GetAttribute(Attr.Taken) or player:GetAttribute(Attr.Dragged) then
			CoverEyes.forceUncover(player)
		end
	end
	player:GetAttributeChangedSignal(Attr.Taken):Connect(check)
	player:GetAttributeChangedSignal(Attr.Dragged):Connect(check)
	player.CharacterAdded:Connect(function()
		CoverEyes.forceUncover(player)
	end)
end

Players.PlayerAdded:Connect(watch)
for _, player in Players:GetPlayers() do
	watch(player)
end
Players.PlayerRemoving:Connect(function(player)
	coverStarted[player] = nil
	toggleWindow[player] = nil
end)

Services.register("CoverEyes", CoverEyes)
