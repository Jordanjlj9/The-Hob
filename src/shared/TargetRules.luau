--[[
	TargetRules  (ReplicatedStorage.Shared.TargetRules)

	THE single authority for CLAUDE.md "Strict Target Rules". Every AI service
	asks this module before acting on a player.

	  * Hob physically snatches CHILDREN ONLY (Team Kids in PvP).
	  * Hob may psychologically manipulate anyone (lures, taps, lock-on lunge
	    sanity loss, Empty-Closet jumpscare) — never physically take an Adult.
	  * Tuck targets ADULTS ONLY (Investigators in Story, Team Adults in PvP).

	Reads only replicated attributes, so it is safe on both server and client.
]]

local Constants = require(script.Parent.Constants)

local Roles = Constants.Roles
local Attr = Constants.PlayerAttr

local TargetRules = {}

function TargetRules.getMode(): string
	return workspace:GetAttribute(Constants.GameAttr.Mode) or Constants.Modes.Lobby
end

function TargetRules.getRole(player: Player): string
	return player:GetAttribute(Attr.Role) or Roles.Spectator
end

function TargetRules.isAdultRole(role: string): boolean
	return role == Roles.Adult or role == Roles.Investigator
end

-- In play, alive, not already taken/dragged.
function TargetRules.isActive(player: Player): boolean
	if player.Parent == nil then
		return false
	end
	if TargetRules.getRole(player) == Roles.Spectator then
		return false
	end
	if player:GetAttribute(Attr.Taken) or player:GetAttribute(Attr.Dragged) then
		return false
	end
	local character = player.Character
	local humanoid = character and character:FindFirstChildOfClass("Humanoid")
	return humanoid ~= nil and humanoid.Health > 0 and character.PrimaryPart ~= nil
end

-- Hob: physical snatch (closet fold / lunge at zero sanity). Children only.
function TargetRules.hobCanSnatch(player: Player): boolean
	return TargetRules.getMode() == Constants.Modes.PvP
		and TargetRules.getRole(player) == Roles.Kid
		and TargetRules.isActive(player)
		and not player:GetAttribute(Attr.InSafeRoom)
end

-- Hob: psychological manipulation (any role in play).
function TargetRules.hobCanManipulate(player: Player): boolean
	return TargetRules.isActive(player)
end

-- Hob's primary prey for stalking/lock-on in the current mode.
function TargetRules.hobPrefers(player: Player): boolean
	if TargetRules.getMode() == Constants.Modes.PvP then
		return TargetRules.getRole(player) == Roles.Kid and TargetRules.isActive(player)
	end
	return TargetRules.getRole(player) == Roles.Investigator and TargetRules.isActive(player)
end

-- Tuck: Adults only. Hidden players (in closets) are invisible to him.
function TargetRules.tuckCanTarget(player: Player): boolean
	return TargetRules.isAdultRole(TargetRules.getRole(player))
		and TargetRules.isActive(player)
		and player:GetAttribute(Attr.HiddenIn) == nil
end

-- Same side? (flashlight rescues, spectating)
function TargetRules.areTeammates(a: Player, b: Player): boolean
	local ra, rb = TargetRules.getRole(a), TargetRules.getRole(b)
	if TargetRules.isAdultRole(ra) and TargetRules.isAdultRole(rb) then
		return true
	end
	return ra == rb and ra ~= Roles.Spectator
end

return TargetRules
