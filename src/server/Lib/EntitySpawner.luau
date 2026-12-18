--[[
	EntitySpawner  (ServerScriptService.Server.Lib.EntitySpawner)

	Spawns, hides ("stows") and clones the Hob / Tuck rigs.

	PHASE 2 SETUP:
	  Put the imported Blender rigs in ServerStorage.Entities as Models named
	  "Hob" and "Tuck". Requirements per rig:
	    * PrimaryPart = HumanoidRootPart
	    * Humanoid (or AnimationController) with an Animator
	    * A "Head" BasePart (flashlight rescue/dissolve checks aim at it)
	    * MeshParts with SurfaceAppearance PBR textures (CLAUDE.md rule 1)
	    * Tuck: Motor6Ds Neck_Lower, Neck_Mid, Neck_Upper, Jaw_Bone
	  Optional: a light named "RimLight" (otherwise a faint one is added so the
	  silhouette reads at Graphics Quality Level 1).

	PHASE 1 FALLBACK:
	  If a rig is missing, an INVISIBLE logic proxy (Transparency 1, no
	  collision) is created so the AI state machines can be tested. It is not a
	  character model and never renders — CLAUDE.md forbids primitive-Part
	  characters, so nothing visible is ever built from Parts here.
]]

local ServerStorage = game:GetService("ServerStorage")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("Shared")
local Config = require(Shared.Config)
local Constants = require(Shared.Constants)

local EntitySpawner = {}

local STASH_NAME = "HobStash"

local function getLiveFolder(): Folder
	local folder = workspace:FindFirstChild(Config.Entities.LiveFolder)
	if not folder then
		folder = Instance.new("Folder")
		folder.Name = Config.Entities.LiveFolder
		folder.Parent = workspace
	end
	return folder :: Folder
end

local function getStash(): Folder
	local stash = ServerStorage:FindFirstChild(STASH_NAME)
	if not stash then
		stash = Instance.new("Folder")
		stash.Name = STASH_NAME
		stash.Parent = ServerStorage
	end
	return stash :: Folder
end

function EntitySpawner.getTemplate(kind: string): Model?
	local folder = ServerStorage:FindFirstChild(Config.Entities.TemplateFolder)
	local template = folder and folder:FindFirstChild(kind)
	if template and template:IsA("Model") then
		return template
	end
	return nil
end

local warnedProxy: { [string]: boolean } = {}

local function buildLogicProxy(kind: string): Model
	-- Invisible, non-colliding logic anchor. NOT a character: see header.
	local height = Config.Entities.ProxyHeight[kind] or 6
	local model = Instance.new("Model")
	model.Name = kind

	local root = Instance.new("Part")
	root.Name = "HumanoidRootPart"
	root.Size = Vector3.new(2, height, 1)
	root.Transparency = 1
	root.CanCollide = false
	root.CanQuery = false
	root.CanTouch = false
	root.Anchored = true
	root.CastShadow = false
	root.Parent = model

	local head = Instance.new("Part")
	head.Name = "Head"
	head.Size = Vector3.new(1.2, 1.2, 1.2)
	head.Transparency = 1
	head.CanCollide = false
	head.CanQuery = false
	head.CanTouch = false
	head.Anchored = true
	head.CastShadow = false
	head.CFrame = root.CFrame * CFrame.new(0, height / 2 - 0.6, 0)
	head.Parent = model

	model.PrimaryPart = root
	model:SetAttribute("IsProxy", true)
	if warnedProxy[kind] then
		return model
	end
	warnedProxy[kind] = true
	warn(`[EntitySpawner] ServerStorage.{Config.Entities.TemplateFolder}.{kind} not found - using invisible logic proxy (Phase 2 imports the rig).`)
	return model
end

local function ensureRimLight(model: Model)
	local rim = Config.Entities.RimLight
	if not rim.Enabled or model:FindFirstChild("RimLight", true) then
		return
	end
	local root = model.PrimaryPart
	if not root or model:GetAttribute("IsProxy") then
		return
	end
	local light = Instance.new("PointLight")
	light.Name = "RimLight"
	light.Brightness = rim.Brightness
	light.Range = rim.Range
	light.Color = rim.Color
	light.Shadows = false
	light.Parent = root
end

local function prepare(model: Model, kind: string)
	if not model.PrimaryPart then
		model.PrimaryPart = model:FindFirstChild("HumanoidRootPart") :: BasePart?
			or model:FindFirstChildWhichIsA("BasePart", true)
	end
	model:SetAttribute("EntityKind", kind)
	-- Entities never block players' cameras or flashlight raycasts unexpectedly.
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") then
			part.CanTouch = false
			if part:GetAttribute("BaseTransparency") == nil then
				part:SetAttribute("BaseTransparency", part.Transparency)
			end
		elseif part:IsA("Decal") then
			if part:GetAttribute("BaseTransparency") == nil then
				part:SetAttribute("BaseTransparency", part.Transparency)
			end
		end
	end
	ensureRimLight(model)
end

local function setServerOwnership(model: Model)
	for _, part in model:GetDescendants() do
		if part:IsA("BasePart") and not part.Anchored then
			pcall(function()
				part:SetNetworkOwner(nil)
			end)
		end
	end
end

-- Spawn the live entity (Hob or Tuck). The returned model is tagged HobEntity/TuckEntity.
function EntitySpawner.spawn(kind: "Hob" | "Tuck", at: CFrame): Model
	local template = EntitySpawner.getTemplate(kind)
	local model = template and template:Clone() or buildLogicProxy(kind)
	prepare(model, kind)
	CollectionService:AddTag(model, kind == "Hob" and Constants.Tags.HobEntity or Constants.Tags.TuckEntity)
	model:PivotTo(at)
	model.Parent = getLiveFolder()
	setServerOwnership(model)
	return model
end

-- Hide the entity completely (closet fold, retreat). Clients lose sight & static.
function EntitySpawner.stow(model: Model)
	model.Parent = getStash()
end

function EntitySpawner.unstow(model: Model, at: CFrame?)
	if at then
		model:PivotTo(at)
	end
	model.Parent = getLiveFolder()
	setServerOwnership(model)
end

function EntitySpawner.isStowed(model: Model): boolean
	return not model:IsDescendantOf(workspace)
end

-- Stationary clone used for Hob's shadow duplicates and the Behind-You phantom.
function EntitySpawner.cloneStatic(kind: string, at: CFrame, tag: string?): Model
	local template = EntitySpawner.getTemplate(kind)
	local model = template and template:Clone() or buildLogicProxy(kind)
	prepare(model, kind)
	for _, item in model:GetDescendants() do
		if item:IsA("BasePart") then
			item.Anchored = true
			item.CanCollide = false
			item.CanQuery = false
		elseif item:IsA("Script") or item:IsA("LocalScript") then
			item:Destroy()
		end
	end
	local humanoid = model:FindFirstChildOfClass("Humanoid")
	if humanoid then
		humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
	end
	if tag then
		CollectionService:AddTag(model, tag)
	end
	model:PivotTo(at)
	model.Parent = getLiveFolder()
	return model
end

-- Fade every part/decal toward fully transparent (alpha 1) or back to base (alpha 0).
function EntitySpawner.setFade(model: Model, alpha: number)
	for _, item in model:GetDescendants() do
		if item:IsA("BasePart") or item:IsA("Decal") then
			local base = item:GetAttribute("BaseTransparency") or 0
			item.Transparency = base + (1 - base) * alpha
		end
	end
end

function EntitySpawner.getHead(model: Model): BasePart?
	return (model:FindFirstChild("Head", true) :: BasePart?) or model.PrimaryPart
end

function EntitySpawner.getHeadPosition(model: Model): Vector3
	local head = EntitySpawner.getHead(model)
	return head and head.Position or model:GetPivot().Position
end

return EntitySpawner
