--[[
	Mover  (ServerScriptService.Server.Lib.Mover)

	Moves an entity rig along PathfindingService waypoints.

	  * Humanoid rigs (Phase 2): Humanoid:MoveTo per waypoint — walk animations
	    come from the rig's Animator.
	  * Anchored rigs / logic proxies, or `forceAnchored` (Tuck's backward drag):
	    smooth server-side PivotTo stepping along the same waypoints.

		local mover = Mover.new(model, 8)
		local reached = mover:moveTo(goal, { maxTime = 4, stopDistance = 3 })
		mover:stop()
]]

local PathfindingService = game:GetService("PathfindingService")
local RunService = game:GetService("RunService")

local Mover = {}
Mover.__index = Mover

export type MoveOptions = {
	maxTime: number?, -- give up after this long (seconds)
	stopDistance: number?, -- consider arrived within this distance of the goal
	faceBackward: boolean?, -- walk in reverse (Tuck dragging a victim)
	forceAnchored: boolean?, -- PivotTo stepping even on Humanoid rigs
	speed: number?,
	shouldContinue: (() -> boolean)?,
}

function Mover.new(model: Model, speed: number)
	local self = setmetatable({}, Mover)
	self.model = model
	self.speed = speed
	self.token = 0
	self.agent = {
		AgentRadius = 2,
		AgentHeight = 6,
		AgentCanJump = false,
		AgentCanClimb = false,
		WaypointSpacing = 4,
	}
	return self
end

function Mover:_root(): BasePart?
	return self.model.PrimaryPart
end

function Mover:_humanoid(): Humanoid?
	return self.model:FindFirstChildOfClass("Humanoid")
end

function Mover:stop()
	self.token += 1
	local humanoid = self:_humanoid()
	local root = self:_root()
	if humanoid and root and not root.Anchored then
		humanoid:MoveTo(root.Position)
	end
end

function Mover:setSpeed(speed: number)
	self.speed = speed
end

function Mover:teleport(cframe: CFrame)
	self:stop()
	self.model:PivotTo(cframe)
end

-- Rotate in place to face a world position (yaw only).
function Mover:face(position: Vector3)
	local root = self:_root()
	if not root then
		return
	end
	local flat = Vector3.new(position.X, root.Position.Y, position.Z)
	if (flat - root.Position).Magnitude < 0.05 then
		return
	end
	local pivotOffset = root.CFrame:ToObjectSpace(self.model:GetPivot())
	self.model:PivotTo(CFrame.lookAt(root.Position, flat) * pivotOffset)
end

function Mover:_groundOffset(root: BasePart): number
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { self.model }
	local hit = workspace:Raycast(root.Position, Vector3.new(0, -50, 0), params)
	if hit then
		return root.Position.Y - hit.Position.Y
	end
	return root.Size.Y / 2
end

function Mover:_waypoints(from: Vector3, goal: Vector3): { Vector3 }
	local path = PathfindingService:CreatePath(self.agent)
	local ok = pcall(function()
		path:ComputeAsync(from, goal)
	end)
	if ok and path.Status == Enum.PathStatus.Success then
		local points = {}
		for _, waypoint in path:GetWaypoints() do
			table.insert(points, waypoint.Position)
		end
		return points
	end
	-- No navmesh yet (Phase 1 / empty baseplate): straight line.
	return { goal }
end

-- Yields. Returns true if the goal was reached.
function Mover:moveTo(goal: Vector3, options: MoveOptions?): boolean
	local opts: MoveOptions = options or {}
	self.token += 1
	local token = self.token
	local root = self:_root()
	if not root then
		return false
	end

	local started = os.clock()
	local speed = opts.speed or self.speed
	local stopDistance = opts.stopDistance or 1.5
	local humanoid = self:_humanoid()
	local anchoredMode = opts.forceAnchored or not humanoid or root.Anchored

	local groundOffset = self:_groundOffset(root)
	local points = self:_waypoints(root.Position - Vector3.new(0, groundOffset, 0), goal)

	local function cancelled(): boolean
		if self.token ~= token or root.Parent == nil then
			return true
		end
		if opts.maxTime and os.clock() - started > opts.maxTime then
			return true
		end
		local shouldContinue = opts.shouldContinue
		if shouldContinue and not shouldContinue() then
			return true
		end
		return false
	end

	local function arrived(): boolean
		local flatGoal = Vector3.new(goal.X, root.Position.Y, goal.Z)
		return (flatGoal - root.Position).Magnitude <= stopDistance
	end

	if not anchoredMode and humanoid then
		humanoid.WalkSpeed = speed
		for _, point in points do
			humanoid:MoveTo(point)
			local waypointStart = os.clock()
			while true do
				if cancelled() then
					return false
				end
				if arrived() then
					humanoid:MoveTo(root.Position)
					return true
				end
				local flat = Vector3.new(point.X, root.Position.Y, point.Z)
				if (flat - root.Position).Magnitude < 2 or os.clock() - waypointStart > 3 then
					break
				end
				task.wait(0.1)
			end
		end
		return arrived()
	end

	-- Anchored stepping (logic proxy, anchored rig, or forced e.g. dragging).
	local pivotOffset = root.CFrame:ToObjectSpace(self.model:GetPivot())
	for _, point in points do
		local target = point + Vector3.new(0, groundOffset, 0)
		while true do
			if cancelled() then
				return false
			end
			if arrived() then
				return true
			end
			local position = root.Position
			local delta = target - position
			local distance = delta.Magnitude
			if distance < 0.25 then
				break
			end
			local dt = RunService.Heartbeat:Wait()
			local stepLength = math.min(speed * dt, distance)
			local nextPosition = position + delta.Unit * stepLength
			local flatDir = Vector3.new(delta.X, 0, delta.Z)
			local rotation
			if flatDir.Magnitude > 0.01 then
				local lookDir = opts.faceBackward and -flatDir.Unit or flatDir.Unit
				rotation = CFrame.lookAt(nextPosition, nextPosition + lookDir)
			else
				rotation = CFrame.new(nextPosition) * root.CFrame.Rotation
			end
			self.model:PivotTo(rotation * pivotOffset)
		end
	end
	return arrived()
end

return Mover
