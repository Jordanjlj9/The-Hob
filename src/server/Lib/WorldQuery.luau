--[[
	WorldQuery  (ServerScriptService.Server.Lib.WorldQuery)

	Spatial helpers shared by the AI services: tagged-point lookup, CFrames of
	mixed instance types, and line-of-sight raycasts that ignore characters and
	entities (so only real walls block sight).
]]

local CollectionService = game:GetService("CollectionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Config = require(ReplicatedStorage:WaitForChild("Shared").Config)

local WorldQuery = {}

-- CFrame of a BasePart, Attachment, Model (pivot) or nil.
function WorldQuery.cframeOf(instance: Instance?): CFrame?
	if instance == nil then
		return nil
	end
	local item = instance :: Instance
	if item:IsA("BasePart") then
		return item.CFrame
	elseif item:IsA("Attachment") then
		return item.WorldCFrame
	elseif item:IsA("Model") then
		return item:GetPivot()
	end
	return nil
end

function WorldQuery.positionOf(instance: Instance?): Vector3?
	local cframe = WorldQuery.cframeOf(instance)
	return cframe and cframe.Position
end

-- Tagged instances that are actually in the live map.
function WorldQuery.tagged(tag: string): { Instance }
	local list = {}
	for _, instance in CollectionService:GetTagged(tag) do
		if instance:IsDescendantOf(workspace) then
			table.insert(list, instance)
		end
	end
	return list
end

export type NearestOptions = {
	maxDistance: number?,
	minDistance: number?,
	awayFrom: { Vector3 }?, -- prefer points far from these positions
	filter: ((Instance) -> boolean)?,
}

-- Best tagged point near `origin`. With awayFrom, score = distance from
-- those positions minus distance from origin (darkest escape route heuristic).
function WorldQuery.nearestTagged(tag: string, origin: Vector3, options: NearestOptions?): (Instance?, CFrame?)
	local opts: NearestOptions = options or {}
	local filter = opts.filter
	local awayFrom = opts.awayFrom
	local best, bestCFrame, bestScore = nil, nil, -math.huge
	for _, instance in WorldQuery.tagged(tag) do
		local cframe = WorldQuery.cframeOf(instance)
		if cframe and (not filter or filter(instance)) then
			local distance = (cframe.Position - origin).Magnitude
			local inRange = (not opts.maxDistance or distance <= opts.maxDistance)
				and (not opts.minDistance or distance >= opts.minDistance)
			if inRange then
				local score = -distance
				if awayFrom and #awayFrom > 0 then
					local closest = math.huge
					for _, p in awayFrom do
						closest = math.min(closest, (cframe.Position - p).Magnitude)
					end
					score = closest * 1.5 - distance * 0.5
				end
				if score > bestScore then
					best, bestCFrame, bestScore = instance, cframe, score
				end
			end
		end
	end
	return best, bestCFrame
end

function WorldQuery.randomTagged(tag: string, filter: ((Instance) -> boolean)?): (Instance?, CFrame?)
	local candidates = {}
	for _, instance in WorldQuery.tagged(tag) do
		if not filter or filter(instance) then
			table.insert(candidates, instance)
		end
	end
	if #candidates == 0 then
		return nil, nil
	end
	local pick = candidates[math.random(1, #candidates)]
	return pick, WorldQuery.cframeOf(pick)
end

local function sightParams(extraIgnore: { Instance }?): RaycastParams
	local ignore = {}
	for _, player in Players:GetPlayers() do
		if player.Character then
			table.insert(ignore, player.Character)
		end
	end
	local live = workspace:FindFirstChild(Config.Entities.LiveFolder)
	if live then
		table.insert(ignore, live)
	end
	if extraIgnore then
		for _, item in extraIgnore do
			table.insert(ignore, item)
		end
	end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = ignore
	params.IgnoreWater = true
	return params
end

-- True if nothing solid (walls, doors) sits between two points.
function WorldQuery.hasLineOfSight(from: Vector3, to: Vector3, extraIgnore: { Instance }?): boolean
	local direction = to - from
	if direction.Magnitude < 0.05 then
		return true
	end
	local params = sightParams(extraIgnore)
	local ignored = params.FilterDescendantsInstances
	-- See-through, non-colliding parts (open glass, SafeRoom volumes, trigger
	-- boxes) do not block sight: skip past them and keep casting.
	for _ = 1, 6 do
		local hit = workspace:Raycast(from, direction, params)
		if not hit then
			return true
		end
		local part = hit.Instance
		if not (part:IsA("BasePart") and part.Transparency >= 0.5 and not part.CanCollide) then
			return false
		end
		table.insert(ignored, part)
		params.FilterDescendantsInstances = ignored
	end
	return true
end

-- Ground position under a point (for placing entities).
function WorldQuery.groundBelow(position: Vector3, ignore: { Instance }?): Vector3
	local hit = workspace:Raycast(position + Vector3.new(0, 3, 0), Vector3.new(0, -60, 0), sightParams(ignore))
	return hit and hit.Position or position
end

-- Standing pivot CFrame for an entity whose pivot sits `pivotHeight` above
-- the floor (see WorldQuery.pivotHeight), facing `lookAt`.
function WorldQuery.standingCFrame(groundPoint: Vector3, pivotHeight: number, lookAt: Vector3?): CFrame
	local position = groundPoint + Vector3.new(0, pivotHeight, 0)
	if lookAt then
		local flat = Vector3.new(lookAt.X, position.Y, lookAt.Z)
		if (flat - position).Magnitude > 0.05 then
			return CFrame.lookAt(position, flat)
		end
	end
	return CFrame.new(position)
end

-- Height of an entity's pivot above the floor. PHASE 2: set the rig Model's
-- "PivotHeight" attribute if its pivot is not at half its height.
function WorldQuery.pivotHeight(model: Model): number
	local explicit = model:GetAttribute("PivotHeight")
	if type(explicit) == "number" then
		return explicit
	end
	local kind = model:GetAttribute("EntityKind")
	return (Config.Entities.ProxyHeight[kind] or 6) / 2
end

return WorldQuery
