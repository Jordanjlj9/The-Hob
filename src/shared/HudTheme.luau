--[[
	HudTheme  (ReplicatedStorage.Shared.HudTheme)

	Shared look for every client overlay so the camcorder HUD, subtitles and
	notifications read as one 1998 Hi-8 viewfinder. Also a tiny UI factory.
]]

local HudTheme = {}

HudTheme.Font = Enum.Font.Arcade -- blocky OSD characters
HudTheme.SubtitleFont = Enum.Font.Code
HudTheme.Text = Color3.fromRGB(235, 235, 225)
HudTheme.TextStroke = Color3.fromRGB(0, 0, 0)
HudTheme.Rec = Color3.fromRGB(235, 40, 40)
HudTheme.NightShot = Color3.fromRGB(150, 255, 160)
HudTheme.Warning = Color3.fromRGB(255, 190, 60)
HudTheme.Danger = Color3.fromRGB(255, 70, 60)
HudTheme.Dim = Color3.fromRGB(150, 150, 140)

function HudTheme.screenGui(name: string, displayOrder: number): ScreenGui
	local gui = Instance.new("ScreenGui")
	gui.Name = name
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = displayOrder
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	return gui
end

function HudTheme.label(props: { [string]: any }): TextLabel
	local label = Instance.new("TextLabel")
	label.BackgroundTransparency = 1
	label.Font = HudTheme.Font
	label.TextColor3 = HudTheme.Text
	label.TextStrokeColor3 = HudTheme.TextStroke
	label.TextStrokeTransparency = 0.4
	label.TextScaled = true
	label.Text = ""
	for key, value in props do
		if key ~= "MaxTextSize" then
			(label :: any)[key] = value
		end
	end
	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MaxTextSize = props.MaxTextSize or 34
	constraint.Parent = label
	return label
end

function HudTheme.frame(props: { [string]: any }): Frame
	local frame = Instance.new("Frame")
	frame.BorderSizePixel = 0
	frame.BackgroundColor3 = HudTheme.Text
	for key, value in props do
		(frame :: any)[key] = value
	end
	return frame
end

return HudTheme
