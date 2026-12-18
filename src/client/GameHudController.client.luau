--[[
	GameHudController  (StarterPlayerScripts.Client.GameHudController)

	Mode / round information layered on the camcorder viewfinder:
	  * Story objective line (workspace "Objective")
	  * PvP role, Mischief counter and intermission countdown
	  * Sanity readout (shown only once it drops)
	  * Notify banners from the server (tape title cards, objectives, endings,
	    patient tapes, mischief, whispers)
]]

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Remotes)
local HudTheme = require(Shared.HudTheme)

local player = Players.LocalPlayer
local GameAttr = Constants.GameAttr
local Attr = Constants.PlayerAttr

local gui = HudTheme.screenGui("GameHUD", 12)

local objectiveLabel = HudTheme.label({
	Name = "Objective",
	TextXAlignment = Enum.TextXAlignment.Left,
	Position = UDim2.fromScale(0.065, 0.2),
	Size = UDim2.fromScale(0.45, 0.032),
	MaxTextSize = 20,
})
objectiveLabel.Parent = gui

local roundLabel = HudTheme.label({
	Name = "Round",
	TextXAlignment = Enum.TextXAlignment.Right,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.fromScale(0.935, 0.165),
	Size = UDim2.fromScale(0.35, 0.03),
	MaxTextSize = 20,
})
roundLabel.Parent = gui

local sanityLabel = HudTheme.label({
	Name = "Sanity",
	TextXAlignment = Enum.TextXAlignment.Right,
	AnchorPoint = Vector2.new(1, 0),
	Position = UDim2.fromScale(0.935, 0.2),
	Size = UDim2.fromScale(0.25, 0.03),
	MaxTextSize = 18,
})
sanityLabel.Parent = gui

local banner = HudTheme.label({
	Name = "Banner",
	AnchorPoint = Vector2.new(0.5, 0.5),
	Position = UDim2.fromScale(0.5, 0.42),
	Size = UDim2.fromScale(0.75, 0.12),
	TextTransparency = 1,
	TextStrokeTransparency = 1,
	TextWrapped = true,
	MaxTextSize = 40,
})
banner.Parent = gui

local cardBackdrop = HudTheme.frame({
	Name = "CardBackdrop",
	Size = UDim2.fromScale(1, 1),
	BackgroundColor3 = Color3.fromRGB(10, 14, 40), -- VHS blue screen
	BackgroundTransparency = 1,
	ZIndex = 0,
})
cardBackdrop.Parent = gui

gui.Parent = player:WaitForChild("PlayerGui")

--------------------------------------------------------------------------------
-- Notify banners
--------------------------------------------------------------------------------
local STYLE_COLORS = {
	TapeCard = HudTheme.Text,
	Objective = HudTheme.NightShot,
	Warning = HudTheme.Warning,
	Whisper = HudTheme.Dim,
	Mischief = HudTheme.Warning,
	Tape = HudTheme.NightShot,
	Ending = HudTheme.Text,
}
local bannerToken = 0

Remotes.Notify.OnClientEvent:Connect(function(payload: { [string]: any })
	if type(payload) ~= "table" or type(payload.text) ~= "string" then
		return
	end
	bannerToken += 1
	local token = bannerToken
	local style = payload.style or "Objective"
	local duration = payload.duration or 3
	banner.Text = payload.text
	banner.TextColor3 = STYLE_COLORS[style] or HudTheme.Text
	banner.Font = style == "Whisper" and HudTheme.SubtitleFont or HudTheme.Font
	banner.Position = (style == "Mischief" or style == "Tape") and UDim2.fromScale(0.5, 0.28) or UDim2.fromScale(0.5, 0.42)
	banner.TextTransparency = 0
	banner.TextStrokeTransparency = 0.3
	local isCard = style == "TapeCard" or style == "Ending"
	cardBackdrop.BackgroundTransparency = isCard and 0.15 or 1
	task.delay(duration, function()
		if bannerToken ~= token then
			return
		end
		local info = TweenInfo.new(0.6)
		TweenService:Create(banner, info, { TextTransparency = 1, TextStrokeTransparency = 1 }):Play()
		TweenService:Create(cardBackdrop, info, { BackgroundTransparency = 1 }):Play()
	end)
end)

--------------------------------------------------------------------------------
-- Round info
--------------------------------------------------------------------------------
local function clockText(minutes: number): string
	local hour = math.floor(minutes / 60)
	local display = hour == 0 and 12 or hour
	return string.format("%d:%02d AM", display, math.floor(minutes % 60))
end

local accumulator = 0
RunService.Heartbeat:Connect(function(dt)
	accumulator += dt
	if accumulator < 0.2 then
		return
	end
	accumulator = 0

	local mode = workspace:GetAttribute(GameAttr.Mode)
	local roundState = workspace:GetAttribute(GameAttr.RoundState)
	local objective = workspace:GetAttribute(GameAttr.Objective)
	objectiveLabel.Text = (mode == "Story" and type(objective) == "string" and objective ~= "") and `▸ {objective:upper()}` or ""

	if mode == "PvP" then
		local role = player:GetAttribute(Attr.Role) or "Spectator"
		if roundState == "Intermission" then
			roundLabel.Text = `NEXT ROUND IN {workspace:GetAttribute(GameAttr.Countdown) or 0}`
		elseif roundState == "Playing" then
			local mischief = workspace:GetAttribute(GameAttr.Mischief) or 0
			local goal = workspace:GetAttribute(GameAttr.MischiefGoal) or Config.PvP.MischiefGoal
			local clock = workspace:GetAttribute(GameAttr.Clock) or 0
			roundLabel.Text = `{string.upper(role)}  ·  MISCHIEF {mischief}/{goal}  ·  {clockText(clock)}`
		elseif roundState == "Waiting" then
			roundLabel.Text = "WAITING FOR PLAYERS"
		else
			roundLabel.Text = ""
		end
	elseif mode == "Story" and roundState == "Waiting" then
		roundLabel.Text = "WAITING FOR INVESTIGATORS"
	else
		roundLabel.Text = ""
	end

	local sanity = player:GetAttribute(Attr.Sanity) or Config.Sanity.Max
	if sanity < Config.Sanity.Max - 0.5 then
		sanityLabel.Text = `NERVE {math.floor(sanity)}%`
		sanityLabel.TextColor3 = sanity < 30 and HudTheme.Danger or (sanity < 60 and HudTheme.Warning or HudTheme.Text)
	else
		sanityLabel.Text = ""
	end
end)
