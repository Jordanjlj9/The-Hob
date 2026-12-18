--[[
	OpeningsService  (ServerScriptService.Server.OpeningsService)

	Doors, windows, deadbolts and storm doors (tag: "Opening").

	  Kids    [E] Unlock        (PvP: scores Mischief; slower if childproofed)
	  Adults  [E] Lock / Childproof / Barricade a breached opening
	  Tuck    pounds on openings: unlocked ones breach instantly, locked ones
	          take Strain until their Durability is exceeded.
	  Hob     taps on them (HobAIService owns the tap prompt).

	Instance setup (PHASE 2):
	  Tag a BasePart or Model "Opening". Attributes:
	    Kind         "Door" | "Window" | "StormDoor"   (default "Door")
	    Locked       bool (default true)
	    Childproofed bool (default false)
	    StoryKey     string, optional (e.g. "PatioWindow" for Tape 01)
	  Optional children:
	    Attachment "Outside"  - exterior standing point for Tuck/Hob
	    BasePart  "PromptPart" - where the [E] prompt lives
	  When breached, every BasePart in the opening stops colliding so Tuck's
	  Humanoid can path through; Phase 2 can swap this for a swing animation.

	Prompts carry attributes ForRole + Active; PromptFilterController (client)
	hides prompts that are not for the local player's role. The server
	re-validates the role on every trigger.
]]

local Players = game:GetService("Players")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Constants = require(Shared.Constants)
local TargetRules = require(Shared.TargetRules)
local Signal = require(Shared.Signal)
local SoundUtil = require(Shared.SoundUtil)

local Lib = script.Parent:WaitForChild("Lib")
local Services = require(Lib.Services)
local WorldQuery = require(Lib.WorldQuery)

local cfg = Config.Openings
local Roles = Constants.Roles

local Openings = {}
Openings.Unlocked = Signal.new() -- (opening, player?)
Openings.Locked = Signal.new() -- (opening, player?)
Openings.Breached = Signal.new() -- (opening)

type Record = {
	instance: Instance,
	kidPrompt: ProximityPrompt,
	adultPrompt: ProximityPrompt,
	baseCFrame: CFrame,
	collisions: { [BasePart]: boolean },
	lastMischief: number,
}

local records: { [Instance]: Record } = {}

local function isPvP(): boolean
	return TargetRules.getMode() == Constants.Modes.PvP
end

local function promptHost(instance: Instance): Instance?
	local explicit = instance:FindFirstChild("PromptPart")
	if explicit then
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

local function kindOf(instance: Instance): string
	local kind = instance:GetAttribute("Kind")
	return if type(kind) == "string" then kind else "Door"
end

local function durabilityOf(instance: Instance): number
	if kindOf(instance) == "StormDoor" then
		return cfg.StormDoorDurability
	end
	return instance:GetAttribute("Childproofed") and cfg.ChildproofDurability or cfg.Durability
end

local function makePrompt(host: Instance, name: string, forRole: string, key: Enum.KeyCode): ProximityPrompt
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = name
	prompt.KeyboardKeyCode = key
	prompt.MaxActivationDistance = cfg.PromptDistance
	prompt.RequiresLineOfSight = false
	prompt.Style = Enum.ProximityPromptStyle.Default
	prompt:SetAttribute("ForRole", forRole)
	prompt:SetAttribute("Active", false)
	prompt.Parent = host
	return prompt
end

local function setCollisions(record: Record, open: boolean)
	local function apply(part: BasePart)
		if record.collisions[part] == nil then
			record.collisions[part] = part.CanCollide
		end
		part.CanCollide = (not open) and record.collisions[part]
	end
	if record.instance:IsA("BasePart") then
		apply(record.instance)
	end
	for _, part in record.instance:GetDescendants() do
		if part:IsA("BasePart") then
			apply(part)
		end
	end
end

local function refreshPrompts(record: Record)
	local instance = record.instance
	local locked = instance:GetAttribute("Locked") == true
	local breached = instance:GetAttribute("Breached") == true
	local childproofed = instance:GetAttribute("Childproofed") == true
	local label = kindOf(instance) == "StormDoor" and "Storm Door" or kindOf(instance)

	-- Kids: unlock (PvP only).
	local kid = record.kidPrompt
	kid.ObjectText = label
	kid.ActionText = childproofed and "Pick Childproof Lock" or "Unlock"
	kid.HoldDuration = childproofed and cfg.KidUnlockChildproofedHold or cfg.KidUnlockHold
	kid:SetAttribute("Active", isPvP() and locked and not breached)

	-- Adults / Investigators.
	local adult = record.adultPrompt
	adult.ObjectText = label
	if breached then
		adult.ActionText = "Barricade"
		adult.HoldDuration = cfg.AdultRepairHold
		adult:SetAttribute("Active", true)
	elseif not locked then
		adult.ActionText = "Lock"
		adult.HoldDuration = cfg.AdultLockHold
		adult:SetAttribute("Active", true)
	elseif isPvP() and not childproofed then
		adult.ActionText = "Childproof"
		adult.HoldDuration = cfg.AdultChildproofHold
		adult:SetAttribute("Active", true)
	else
		adult:SetAttribute("Active", false)
	end
end

--------------------------------------------------------------------------------
-- Public API
--------------------------------------------------------------------------------
function Openings.getAll(filter: ((Instance) -> boolean)?): { Instance }
	local list = {}
	for instance in records do
		if instance:IsDescendantOf(workspace) and (not filter or filter(instance)) then
			table.insert(list, instance)
		end
	end
	return list
end

function Openings.findByStoryKey(key: string): Instance?
	for instance in records do
		if instance:GetAttribute("StoryKey") == key and instance:IsDescendantOf(workspace) then
			return instance
		end
	end
	return nil
end

function Openings.isLocked(instance: Instance): boolean
	return instance:GetAttribute("Locked") == true
end

function Openings.isBreached(instance: Instance): boolean
	return instance:GetAttribute("Breached") == true
end

function Openings.getCFrame(instance: Instance): CFrame
	return WorldQuery.cframeOf(instance) or CFrame.new()
end

--[[
	Exterior standing point. Uses the "Outside" attachment if present; else the
	side of the opening facing away from `insideHint` (e.g. the target player).
]]
function Openings.outsidePoint(instance: Instance, insideHint: Vector3?, distance: number?): Vector3
	local outside = instance:FindFirstChild("Outside", true)
	if outside and outside:IsA("Attachment") then
		return outside.WorldPosition
	end
	local cframe = Openings.getCFrame(instance)
	local d = distance or 3.5
	local front = cframe.Position + cframe.LookVector * d
	local back = cframe.Position - cframe.LookVector * d
	if insideHint then
		return (front - insideHint).Magnitude > (back - insideHint).Magnitude and front or back
	end
	return back
end

function Openings.unlock(instance: Instance, byPlayer: Player?)
	local record = records[instance]
	if not record or not Openings.isLocked(instance) then
		return
	end
	instance:SetAttribute("Locked", false)
	instance:SetAttribute("Childproofed", false)
	refreshPrompts(record)
	Openings.Unlocked:Fire(instance, byPlayer)

	if byPlayer and isPvP() and os.clock() - record.lastMischief >= cfg.MischiefCooldown then
		record.lastMischief = os.clock()
		local gameMode = Services.try("GameMode")
		if gameMode then
			gameMode.addMischief(byPlayer, 1, `unlocked a {kindOf(instance):lower()}`)
		end
	end
end

function Openings.lock(instance: Instance, byPlayer: Player?, childproof: boolean?)
	local record = records[instance]
	if not record then
		return
	end
	instance:SetAttribute("Locked", true)
	if childproof then
		instance:SetAttribute("Childproofed", true)
	end
	refreshPrompts(record)
	Openings.Locked:Fire(instance, byPlayer)
end

function Openings.breach(instance: Instance)
	local record = records[instance]
	if not record or Openings.isBreached(instance) then
		return
	end
	instance:SetAttribute("Breached", true)
	instance:SetAttribute("Locked", false)
	instance:SetAttribute("Strain", 0)
	setCollisions(record, true)
	refreshPrompts(record)
	SoundUtil.play("OpeningBreach", promptHost(instance) or Openings.getCFrame(instance).Position, {
		Volume = 1,
		RollOffMaxDistance = 120,
	})
	Openings.Breached:Fire(instance)
end

function Openings.repair(instance: Instance)
	local record = records[instance]
	if not record then
		return
	end
	instance:SetAttribute("Breached", false)
	instance:SetAttribute("Locked", true)
	instance:SetAttribute("Strain", 0)
	setCollisions(record, false)
	refreshPrompts(record)
end

-- Tuck pounding. Returns true if this blow breached the opening.
function Openings.strain(instance: Instance, amount: number): boolean
	if Openings.isBreached(instance) then
		return true
	end
	if not Openings.isLocked(instance) then
		Openings.breach(instance)
		return true
	end
	local current = instance:GetAttribute("Strain")
	local strain = (if type(current) == "number" then current else 0) + amount
	instance:SetAttribute("Strain", strain)
	if strain >= durabilityOf(instance) then
		Openings.breach(instance)
		return true
	end
	return false
end

-- Short shudder for pounds/taps (anchored openings only).
function Openings.shake(instance: Instance, intensity: number?)
	local record = records[instance]
	if not record then
		return
	end
	local amount = intensity or 0.12
	task.spawn(function()
		for _ = 1, 3 do
			local jitter = CFrame.new((math.random() - 0.5) * amount, (math.random() - 0.5) * amount, (math.random() - 0.5) * amount)
			if instance:IsA("Model") then
				instance:PivotTo(record.baseCFrame * jitter)
			elseif instance:IsA("BasePart") and instance.Anchored then
				instance.CFrame = record.baseCFrame * jitter
			end
			task.wait(0.04)
		end
		if instance:IsA("Model") then
			instance:PivotTo(record.baseCFrame)
		elseif instance:IsA("BasePart") and instance.Anchored then
			instance.CFrame = record.baseCFrame
		end
	end)
end

-- Restore every opening to its authored state (round / tape start).
function Openings.resetAll()
	for instance, record in records do
		local authoredLocked = instance:GetAttribute("AuthoredLocked")
		instance:SetAttribute("Locked", authoredLocked ~= false)
		instance:SetAttribute("Childproofed", instance:GetAttribute("AuthoredChildproofed") == true)
		instance:SetAttribute("Breached", false)
		instance:SetAttribute("Strain", 0)
		instance:SetAttribute("HobTapping", nil)
		instance:SetAttribute("TuckPounding", nil)
		setCollisions(record, false)
		record.lastMischief = 0
		refreshPrompts(record)
	end
end

function Openings.refreshAll()
	for _, record in records do
		refreshPrompts(record)
	end
end

--------------------------------------------------------------------------------
-- Registration
--------------------------------------------------------------------------------
local function onTriggered(record: Record, prompt: ProximityPrompt, player: Player)
	if not prompt:GetAttribute("Active") or not TargetRules.isActive(player) then
		return
	end
	local instance = record.instance
	local role = TargetRules.getRole(player)

	if prompt == record.kidPrompt then
		if role ~= Roles.Kid or not Openings.isLocked(instance) then
			return
		end
		Openings.unlock(instance, player)
	else
		if not TargetRules.isAdultRole(role) then
			return
		end
		if Openings.isBreached(instance) then
			Openings.repair(instance)
		elseif not Openings.isLocked(instance) then
			Openings.lock(instance, player, false)
		elseif isPvP() and not instance:GetAttribute("Childproofed") then
			Openings.lock(instance, player, true)
		end
	end
end

local function register(instance: Instance)
	-- Only live map instances (map templates in ServerStorage stay untouched,
	-- so cloning a map never duplicates prompts).
	if records[instance] or not instance:IsDescendantOf(workspace) then
		return
	end
	local host = promptHost(instance)
	if not host then
		warn(`[Openings] {instance:GetFullName()} has no BasePart for its prompt`)
		return
	end
	if instance:GetAttribute("Locked") == nil then
		instance:SetAttribute("Locked", true)
	end
	instance:SetAttribute("AuthoredLocked", instance:GetAttribute("Locked"))
	instance:SetAttribute("AuthoredChildproofed", instance:GetAttribute("Childproofed") == true)

	local record: Record = {
		instance = instance,
		kidPrompt = makePrompt(host, "KidOpeningPrompt", Roles.Kid, Enum.KeyCode.E),
		adultPrompt = makePrompt(host, "AdultOpeningPrompt", `{Roles.Adult},{Roles.Investigator}`, Enum.KeyCode.E),
		baseCFrame = Openings.getCFrame(instance),
		collisions = {},
		lastMischief = 0,
	}
	records[instance] = record
	record.kidPrompt.Triggered:Connect(function(player)
		onTriggered(record, record.kidPrompt, player)
	end)
	record.adultPrompt.Triggered:Connect(function(player)
		onTriggered(record, record.adultPrompt, player)
	end)
	refreshPrompts(record)
end

local function unregister(instance: Instance)
	local record = records[instance]
	if record then
		record.kidPrompt:Destroy()
		record.adultPrompt:Destroy()
		records[instance] = nil
	end
end

CollectionService:GetInstanceAddedSignal(Constants.Tags.Opening):Connect(register)
CollectionService:GetInstanceRemovedSignal(Constants.Tags.Opening):Connect(unregister)
for _, instance in CollectionService:GetTagged(Constants.Tags.Opening) do
	register(instance)
end

-- Prompts depend on the mode (Kids' unlock is PvP-only).
workspace:GetAttributeChangedSignal(Constants.GameAttr.Mode):Connect(Openings.refreshAll)
Players.PlayerAdded:Connect(function()
	Openings.refreshAll()
end)

Services.register("Openings", Openings)
