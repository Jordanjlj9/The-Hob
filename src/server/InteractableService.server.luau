--[[
	InteractableService  (ServerScriptService.Server.InteractableService)

	[E] prompts for map pickups and story interactables:
	  AABattery       refills the camcorder battery (client HUD via BatteryRefill)
	  PatientTape     Dr. Bramwell patient cassette (TapeIndex 1..6) -> GameMode profile
	  StoryObjective  advances the current Story stage (ObjectiveId attribute).
	                  Its prompt is only active while that stage is current.

	Instance setup (PHASE 2): tag a BasePart or Model; prompts are created on
	"PromptPart" if present, else the part / PrimaryPart. Optional attributes on
	StoryObjective: ObjectText, ActionText, HoldDuration, Repeatable (bool).
]]

local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Constants = require(Shared.Constants)
local Remotes = require(Shared.Remotes)
local TargetRules = require(Shared.TargetRules)
local SoundUtil = require(Shared.SoundUtil)

local Lib = script.Parent:WaitForChild("Lib")
local Services = require(Lib.Services)

local Tags = Constants.Tags

local prompts: { [Instance]: ProximityPrompt } = {}

local function promptHost(instance: Instance): BasePart?
	local explicit = instance:FindFirstChild("PromptPart")
	if explicit and explicit:IsA("BasePart") then
		return explicit
	end
	if instance:IsA("BasePart") then
		return instance
	end
	if instance:IsA("Model") then
		return instance.PrimaryPart or instance:FindFirstChildWhichIsA("BasePart", true)
	end
	return nil
end

local function setHidden(instance: Instance, hidden: boolean)
	local parts = instance:IsA("BasePart") and { instance } or {}
	for _, item in instance:GetDescendants() do
		if item:IsA("BasePart") then
			table.insert(parts, item)
		end
	end
	for _, part in parts do
		if part:GetAttribute("PickupBaseTransparency") == nil then
			part:SetAttribute("PickupBaseTransparency", part.Transparency)
		end
		part.Transparency = hidden and 1 or part:GetAttribute("PickupBaseTransparency")
	end
	local prompt = prompts[instance]
	if prompt then
		prompt.Enabled = not hidden
	end
end

local function makePrompt(instance: Instance, actionText: string, objectText: string, hold: number): ProximityPrompt?
	if not instance:IsDescendantOf(workspace) or prompts[instance] then
		return nil
	end
	local host = promptHost(instance)
	if not host then
		warn(`[Interactable] {instance:GetFullName()} has no BasePart for its prompt`)
		return nil
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "InteractPrompt"
	prompt.ActionText = actionText
	prompt.ObjectText = objectText
	prompt.HoldDuration = hold
	prompt.MaxActivationDistance = 8
	prompt.RequiresLineOfSight = false
	prompt.Parent = host
	prompts[instance] = prompt
	return prompt
end

--------------------------------------------------------------------------------
-- AA batteries
--------------------------------------------------------------------------------
local function registerBattery(instance: Instance)
	local prompt = makePrompt(instance, "Take", "AA Batteries", 0.3)
	if not prompt then
		return
	end
	prompt.Triggered:Connect(function(player)
		if not TargetRules.isActive(player) or not prompt.Enabled then
			return
		end
		Remotes.BatteryRefill:FireClient(player, Config.Camcorder.BatteryPickupAmount)
		SoundUtil.play("Pickup", promptHost(instance), { Volume = 0.5, RollOffMaxDistance = 20 })
		if TargetRules.getMode() == Constants.Modes.PvP then
			setHidden(instance, true)
			task.delay(60, function()
				if instance.Parent then
					setHidden(instance, false)
				end
			end)
		else
			instance:Destroy()
		end
	end)
end

--------------------------------------------------------------------------------
-- Patient tapes
--------------------------------------------------------------------------------
local function registerPatientTape(instance: Instance)
	local index = instance:GetAttribute("TapeIndex")
	if type(index) ~= "number" then
		warn(`[Interactable] PatientTape {instance:GetFullName()} needs a TapeIndex attribute (1-6)`)
		return
	end
	local prompt = makePrompt(instance, "Take", `Patient Tape #{string.format("%02d", index)}`, 0.5)
	if not prompt then
		return
	end
	prompt.Triggered:Connect(function(player)
		if not TargetRules.isActive(player) then
			return
		end
		local gameMode = Services.get("GameMode", 5)
		if gameMode then
			gameMode.collectPatientTape(player, index)
		end
		SoundUtil.play("TapeInsert", promptHost(instance), { Volume = 0.6, RollOffMaxDistance = 20 })
		instance:Destroy()
	end)
end

--------------------------------------------------------------------------------
-- Story objectives
--------------------------------------------------------------------------------
local objectiveInstances: { [Instance]: string } = {}

local function refreshObjectivePrompts()
	local current = workspace:GetAttribute("StageId")
	for instance, id in objectiveInstances do
		local prompt = prompts[instance]
		if prompt then
			prompt.Enabled = id == current and not instance:GetAttribute("Done")
		end
	end
end

local function registerObjective(instance: Instance)
	local id = instance:GetAttribute("ObjectiveId")
	if type(id) ~= "string" then
		warn(`[Interactable] StoryObjective {instance:GetFullName()} needs an ObjectiveId attribute`)
		return
	end
	local actionText = instance:GetAttribute("ActionText")
	local objectText = instance:GetAttribute("ObjectText")
	local hold = instance:GetAttribute("HoldDuration")
	local prompt = makePrompt(
		instance,
		if type(actionText) == "string" then actionText else "Use",
		if type(objectText) == "string" then objectText else "",
		if type(hold) == "number" then hold else 0.8
	)
	if not prompt then
		return
	end
	objectiveInstances[instance] = id
	prompt.Triggered:Connect(function(player)
		if not TargetRules.isActive(player) or instance:GetAttribute("Done") then
			return
		end
		local gameMode = Services.get("GameMode", 5)
		if gameMode and gameMode.progressObjective(id, 1, player) then
			SoundUtil.play("CamcorderBeep", promptHost(instance), { Volume = 0.4, RollOffMaxDistance = 20 })
			if not instance:GetAttribute("Repeatable") then
				instance:SetAttribute("Done", true)
				prompt.Enabled = false
			end
		end
	end)
	refreshObjectivePrompts()
end

workspace:GetAttributeChangedSignal("StageId"):Connect(refreshObjectivePrompts)

--------------------------------------------------------------------------------
-- Wiring
--------------------------------------------------------------------------------
local function bind(tag: string, register: (Instance) -> ())
	CollectionService:GetInstanceAddedSignal(tag):Connect(register)
	CollectionService:GetInstanceRemovedSignal(tag):Connect(function(instance)
		local prompt = prompts[instance]
		if prompt then
			prompt:Destroy()
		end
		prompts[instance] = nil
		objectiveInstances[instance] = nil
	end)
	for _, instance in CollectionService:GetTagged(tag) do
		task.spawn(register, instance)
	end
end

bind(Tags.AABattery, registerBattery)
bind(Tags.PatientTape, registerPatientTape)
bind(Tags.StoryObjective, registerObjective)
