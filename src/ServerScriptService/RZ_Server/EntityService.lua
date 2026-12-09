--!strict
-- ServerScriptService.RZ_Server.EntityService
-- Drives The Echo (Patrol/Investigate/Chase/Capture/LostTrack), Lure Pull (6s), Act 2+ High-Noise Boost, Locker Peek, Resonator Zones, and Act 2+ Mimic

local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local ChaseCueRemote = Remotes:WaitForChild("ChaseCue") :: RemoteEvent
local LifeLostRemote = Remotes:WaitForChild("LifeLost", 10) :: RemoteEvent?

local NoiseService = require(script.Parent:WaitForChild("NoiseService"))
local HideService = require(script.Parent:WaitForChild("HideService"))
local JumpscareService = require(script.Parent:WaitForChild("JumpscareService"))

local EntityService = {}

local echoModel: Model? = nil
local echoRoot: BasePart? = nil
local echoHum: Humanoid? = nil
local echoState: string = "Patrol"
local activeToken = 0
local waypoints: { Vector3 } = {}
local resonatorZones: { BasePart } = {}

local targetPlayer: Player? = nil
local investigatePos: Vector3? = nil
local lostTrackUntil = 0
local currentAct = 1
local lastLockerPeekTarget: { [Player]: number } = {}
local capturingPlayers: { [Player]: boolean } = {}
local invulnTokens: { [Player]: number } = {}
local onPlayerCapturedCb: ((Player) -> ())? = nil
local moverConn: RBXScriptConnection? = nil

-- Movement & pursuit tuning (keeps Config speeds & capture range intact)
local DIRECT_PURSUIT_DIST = 45
local DIRECT_MOVETO_INTERVAL = 0.08
local REPATH_INTERVAL = 0.50
local REPATH_GOAL_SHIFT = 4.0
local WAYPOINT_ADVANCE_XZ = 4.2
local STUCK_WINDOW_SEC = 1.0
local STUCK_MIN_DISP = 1.0
local STUCK_MAX_STRIKES = 3
local LUNGE_RAMP_SEC = 0.60
local BRAIN_TICK_SEC = 0.10
local CHASE_LOS_GRACE_SEC = 0.45

function EntityService.SetCaptureCallback(fn: (Player) -> ())
	onPlayerCapturedCb = fn
end

function EntityService.SetAct(act: number)
	currentAct = act
end

function EntityService.UnregisterPlayer(player: Player)
	lastLockerPeekTarget[player] = nil
	capturingPlayers[player] = nil
	invulnTokens[player] = nil
end

function EntityService.GetEchoDebugState(): (string, Vector3?)
	return echoState, if echoRoot and echoRoot.Parent then echoRoot.Position else nil
end

local function setEchoAttributes(state: string, intensity: number)
	if echoModel and echoModel.Parent then
		echoModel:SetAttribute("EchoState", state)
		echoModel:SetAttribute("ChaseIntensity", math.clamp(intensity, 0, 1))
	end
end

local function getPlayerRoot(player: Player): BasePart?
	local char = player.Character
	if not char then return nil end
	local hrp = char:FindFirstChild("HumanoidRootPart")
	if hrp and hrp:IsA("BasePart") then
		return hrp
	end
	return nil
end

local function xzDistance(a: Vector3, b: Vector3): number
	local dx = a.X - b.X
	local dz = a.Z - b.Z
	return math.sqrt(dx * dx + dz * dz)
end

local function hasLineOfSight(fromPos: Vector3, targetRoot: BasePart, widerFov: boolean?): boolean
	local diff = targetRoot.Position - fromPos
	local dist = diff.Magnitude
	local maxRange = if widerFov then Config.EchoSightRange * 1.15 else Config.EchoSightRange
	if dist > maxRange then
		return false
	end

	if echoRoot and dist > 12 then
		local look = echoRoot.CFrame.LookVector
		local flatLook = Vector3.new(look.X, 0, look.Z)
		local flatDiff = Vector3.new(diff.X, 0, diff.Z)
		if flatLook.Magnitude > 0.01 and flatDiff.Magnitude > 0.01 then
			local dot = flatLook.Unit:Dot(flatDiff.Unit)
			local angleDeg = if widerFov then 135 else Config.EchoSightAngleDeg
			local cosHalf = math.cos(math.rad(angleDeg))
			if dot < cosHalf then
				return false
			end
		end
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.RespectCanCollide = true
	local ignore: { Instance } = {}
	if echoModel then table.insert(ignore, echoModel) end
	if targetRoot.Parent then table.insert(ignore, targetRoot.Parent) end
	local zones = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("Zones")
	if zones then table.insert(ignore, zones) end
	params.FilterDescendantsInstances = ignore
	params.IgnoreWater = true

	local origin = fromPos + Vector3.new(0, 2.5, 0)
	local goal = targetRoot.Position + Vector3.new(0, 1.5, 0)
	local result = workspace:Raycast(origin, goal - origin, params)
	return result == nil
end

local function hasClearDirectPath(fromPos: Vector3, toPos: Vector3, targetChar: Instance?): boolean
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.RespectCanCollide = true
	local ignore: { Instance } = {}
	if echoModel then table.insert(ignore, echoModel) end
	if targetChar then table.insert(ignore, targetChar) end
	local zones = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("Zones")
	if zones then table.insert(ignore, zones) end
	params.FilterDescendantsInstances = ignore
	params.IgnoreWater = true

	-- Check chest and knee rays so low obstacles or pillars route via pathfinding
	local delta = Vector3.new(toPos.X - fromPos.X, 0, toPos.Z - fromPos.Z)
	if delta.Magnitude < 0.5 then return true end
	local hitHigh = workspace:Raycast(fromPos + Vector3.new(0, 1.5, 0), delta, params)
	if hitHigh then return false end
	local hitLow = workspace:Raycast(fromPos + Vector3.new(0, -1.2, 0), delta, params)
	if hitLow then return false end
	return true
end

function EntityService.CanSeePlayer(player: Player): boolean
	if not echoRoot then return false end
	local root = getPlayerRoot(player)
	if not root then return false end
	return hasLineOfSight(echoRoot.Position, root)
end

local function findVisiblePlayer(): Player?
	if not echoRoot then return nil end
	local closest: Player? = nil
	local closestDist = Config.EchoSightRange + 1

	for _, player in ipairs(Players:GetPlayers()) do
		if player:GetAttribute("Alive") ~= true then continue end
		if player:GetAttribute("Invulnerable") == true or capturingPlayers[player] then continue end
		if player:GetAttribute("Hidden") == true and not HideService.WasSeenHiding(player) then
			continue
		end
		local root = getPlayerRoot(player)
		if root then
			local dist = (root.Position - echoRoot.Position).Magnitude
			if dist < closestDist and hasLineOfSight(echoRoot.Position, root) then
				closestDist = dist
				closest = player
			end
		end
	end
	return closest
end

local function computeLeadPosition(fromPos: Vector3, targetRoot: BasePart, echoSpeed: number): Vector3
	local tPos = targetRoot.Position
	local tVel = targetRoot.AssemblyLinearVelocity
	local flatVel = Vector3.new(tVel.X, 0, tVel.Z)
	local dist = xzDistance(fromPos, tPos)
	if flatVel.Magnitude < 1.5 or dist < 5.5 then
		return tPos
	end

	local leadTime = math.clamp((dist / math.max(echoSpeed, 14)) * 0.28, 0.05, 0.35)
	local leadOffset = flatVel * leadTime
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.RespectCanCollide = true
	local ignore: { Instance } = {}
	if echoModel then table.insert(ignore, echoModel) end
	if targetRoot.Parent then table.insert(ignore, targetRoot.Parent) end
	params.FilterDescendantsInstances = ignore
	params.IgnoreWater = true

	local hit = workspace:Raycast(tPos + Vector3.new(0, 1.0, 0), leadOffset, params)
	if hit then
		local safeDist = math.max(0, hit.Distance - 2.2)
		return tPos + leadOffset.Unit * safeDist
	end
	return tPos + leadOffset
end

local function configureEchoHumanoid(hum: Humanoid, root: BasePart)
	pcall(function()
		root:SetNetworkOwner(nil)
	end)
	hum:SetStateEnabled(Enum.HumanoidStateType.Climbing, false)
	hum:SetStateEnabled(Enum.HumanoidStateType.Swimming, false)
	hum:SetStateEnabled(Enum.HumanoidStateType.FallingDown, false)
	hum:SetStateEnabled(Enum.HumanoidStateType.Ragdoll, false)
	hum.PlatformStand = false
	hum.AutoRotate = true
end

local function getLifeLostRemote(): RemoteEvent?
	if LifeLostRemote and LifeLostRemote.Parent then
		return LifeLostRemote
	end
	local found = Remotes:FindFirstChild("LifeLost")
	if found and found:IsA("RemoteEvent") then
		LifeLostRemote = found
		return found
	end
	return nil
end

-- Safe respawn checkpoint selector: prefers Map Lift Arrival cab when Echo is >= 45 studs away;
-- otherwise selects the already-reached Act safe point farthest from The Echo.
local function pickSafeRespawnCFrame(): CFrame
	local liftSpawn = Vector3.new(0, -296.5, -1.0)
	local mapFolder = workspace:FindFirstChild("Map")
	local arch = if mapFolder then mapFolder:FindFirstChild("Architecture") else nil
	local arrival = if arch then arch:FindFirstChild("LiftArrival") else nil
	local mapCab = if arrival then arrival:FindFirstChild("RZ_PH_MapElevatorCab") else nil
	local slot2 = if mapCab then mapCab:FindFirstChild("SpawnSlot2") else nil
	if slot2 and slot2:IsA("BasePart") then
		liftSpawn = slot2.Position + Vector3.new(0, 0.5, 0)
	end

	local candidates: { Vector3 } = {
		liftSpawn,
		Vector3.new(0, -296.5, 20),
		Vector3.new(0, -296.5, 46),
	}
	if currentAct >= 2 then
		table.insert(candidates, Vector3.new(-66, -296.5, 74))
		table.insert(candidates, Vector3.new(66, -296.5, 74))
	end
	if currentAct >= 3 then
		table.insert(candidates, Vector3.new(0, -296.5, 134))
		table.insert(candidates, Vector3.new(0, -296.5, 180))
	end

	local chosen = liftSpawn
	if echoRoot and echoRoot.Parent then
		local echoPos = echoRoot.Position
		if (liftSpawn - echoPos).Magnitude < 45 then
			local bestDist = -1
			for _, pt in ipairs(candidates) do
				local d = (pt - echoPos).Magnitude
				if d > bestDist then
					bestDist = d
					chosen = pt
				end
			end
		end
	end

	return CFrame.lookAt(chosen, chosen + Vector3.new(0, 0, 10))
end

local function pushEchoAwayFrom(safePos: Vector3)
	targetPlayer = nil
	if not (echoRoot and echoRoot.Parent) then return end

	local farthestWp: Vector3? = nil
	local farthestDist = -1
	for _, wp in ipairs(waypoints) do
		local d = (wp - safePos).Magnitude
		if d > farthestDist then
			farthestDist = d
			farthestWp = wp
		end
	end

	echoState = "LostTrack"
	lostTrackUntil = os.clock() + Config.EchoLostTrackDuration
	investigatePos = farthestWp or (safePos + Vector3.new(0, 0, 120))
	setEchoAttributes("LostTrack", if Config.EchoChaseEnabled == true then 0.35 else 0.0)
end

local function capturePlayer(victim: Player): (boolean, string?)
	if victim.Parent ~= Players then return false, "LEFT" end
	if victim:GetAttribute("Alive") ~= true then return false, "NOT_ALIVE" end
	if victim:GetAttribute("InMatch") ~= true then return false, "NOT_IN_MATCH" end
	if capturingPlayers[victim] then return false, "ALREADY_CAPTURING" end
	if victim:GetAttribute("Invulnerable") == true then return false, "INVULNERABLE" end

	capturingPlayers[victim] = true
	if victim:GetAttribute("Hidden") == true then
		HideService.ExitHide(victim, true)
	end

	local maxLives = math.max(1, math.floor(tonumber(victim:GetAttribute("MaxLives")) or Config.LivesStandard))
	local curLives = math.floor(tonumber(victim:GetAttribute("Lives")) or maxLives)
	local newLives = math.max(0, curLives - 1)
	victim:SetAttribute("Lives", newLives)
	NoiseService.ResetPlayer(victim)

	local lifeRemote = getLifeLostRemote()
	if lifeRemote then
		lifeRemote:FireClient(victim, {
			lives = newLives,
			maxLives = maxLives,
			isFinal = (newLives <= 0),
		})
	end

	JumpscareService.Trigger(victim, "EchoCapture", "CAPTURED BY THE ECHO", 1.6, 1.0, true, echoRoot and echoRoot.Position or nil)

	local capToken = activeToken
	if newLives > 0 then
		-- Keep player Alive; grant immediate invulnerability during jumpscare + respawn + 4s grace
		victim:SetAttribute("Invulnerable", true)
		local initialSafeCf = pickSafeRespawnCFrame()
		pushEchoAwayFrom(initialSafeCf.Position)

		task.delay(Config.LifeLostRespawnDelay, function()
			capturingPlayers[victim] = nil
			if victim.Parent ~= Players then return end
			if victim:GetAttribute("InMatch") ~= true or victim:GetAttribute("Alive") ~= true then
				victim:SetAttribute("Invulnerable", false)
				return
			end

			local safeCf = pickSafeRespawnCFrame()
			if echoRoot and echoRoot.Parent and (echoRoot.Position - safeCf.Position).Magnitude < 35 then
				pushEchoAwayFrom(safeCf.Position)
			end

			local char = victim.Character
			local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
			local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
			if hrp and hrp:IsA("BasePart") then
				hrp.Anchored = false
				hrp.AssemblyLinearVelocity = Vector3.zero
				hrp.CFrame = safeCf
			end
			if hum then
				hum.WalkSpeed = Config.WalkSpeed
			end

			local iTok = (invulnTokens[victim] or 0) + 1
			invulnTokens[victim] = iTok
			victim:SetAttribute("Invulnerable", true)
			task.delay(Config.LifeLostInvulnDuration, function()
				if invulnTokens[victim] == iTok and victim.Parent == Players then
					victim:SetAttribute("Invulnerable", false)
				end
			end)
		end)

		return true, "LIFE_LOST"
	else
		-- 0 lives remaining: mark Alive=false immediately, let jumpscare + final heart shatter play, then eliminate
		victim:SetAttribute("Alive", false)
		victim:SetAttribute("Invulnerable", false)

		task.delay(2.75, function()
			capturingPlayers[victim] = nil
			if victim.Parent ~= Players then return end
			if activeToken ~= capToken and victim:GetAttribute("InMatch") ~= true then return end

			victim:SetAttribute("Spectating", true)
			local char = victim.Character
			local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
			local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
			if hrp and hrp:IsA("BasePart") then
				hrp.Anchored = false
				hrp.AssemblyLinearVelocity = Vector3.zero
				hrp.CFrame = CFrame.new(0, 5, 18)
			end
			if hum then
				hum.WalkSpeed = Config.WalkSpeed
			end

			if onPlayerCapturedCb then
				onPlayerCapturedCb(victim)
			end
		end)

		return true, "ELIMINATED"
	end
end

function EntityService.SimulateCaptureForTest(victim: Player): (boolean, string?)
	if not RunService:IsStudio() then
		return false, "NOT_STUDIO"
	end
	return capturePlayer(victim)
end

local function getResonatorDistortion(pos: Vector3): number
	local maxDistort = 0
	for _, zone in ipairs(resonatorZones) do
		if zone.Parent and zone:GetAttribute("Active") == true then
			local dist = (pos - zone.Position).Magnitude
			if dist < Config.ResonatorRadius then
				local d = math.clamp(1 - (dist / Config.ResonatorRadius), 0, 1)
				if d > maxDistort then maxDistort = d end
			end
		end
	end
	return maxDistort
end

local function computeSafeMimicPos(pRoot: BasePart): Vector3
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local ignore: { Instance } = {}
	if pRoot.Parent then table.insert(ignore, pRoot.Parent) end
	if echoModel then table.insert(ignore, echoModel) end
	local zones = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("Zones")
	if zones then table.insert(ignore, zones) end
	params.FilterDescendantsInstances = ignore

	local look = pRoot.CFrame.LookVector
	local flatLook = Vector3.new(look.X, 0, look.Z)
	if flatLook.Magnitude < 0.01 then flatLook = Vector3.new(0, 0, -1) else flatLook = flatLook.Unit end

	local origin = pRoot.Position + Vector3.new(0, 1.5, 0)
	local desiredDist = 26
	local hit = workspace:Raycast(origin, flatLook * desiredDist, params)
	if hit then
		local dist = math.max(10, hit.Distance - 3.5)
		return Vector3.new(origin.X + flatLook.X * dist, pRoot.Position.Y, origin.Z + flatLook.Z * dist)
	end
	return Vector3.new(origin.X + flatLook.X * desiredDist, pRoot.Position.Y, origin.Z + flatLook.Z * desiredDist)
end

function EntityService.SpawnForMatch(mapFolder: Instance)
	EntityService.Despawn()
	activeToken += 1
	local token = activeToken
	currentAct = 1
	echoState = "Patrol"
	targetPlayer = nil
	investigatePos = nil
	table.clear(waypoints)
	table.clear(resonatorZones)
	table.clear(lastLockerPeekTarget)
	table.clear(capturingPlayers)
	table.clear(invulnTokens)

	local wpFolder = mapFolder:FindFirstChild("Waypoints")
	if wpFolder then
		for _, wp in ipairs(wpFolder:GetChildren()) do
			if wp:IsA("BasePart") then
				table.insert(waypoints, wp.Position)
			end
		end
	end

	local zones = mapFolder:FindFirstChild("Zones")
	if zones then
		for _, z in ipairs(zones:GetChildren()) do
			if z:IsA("BasePart") and string.sub(z.Name, 1, 13) == "ResonatorZone" then
				table.insert(resonatorZones, z)
			end
		end
	end

	local templates = ServerStorage:WaitForChild("RZ_Templates")
	local echoTemplate = templates:FindFirstChild("RZ_PH_Echo")
	if not (echoTemplate and echoTemplate:IsA("Model")) then
		warn("[EntityService] Missing ServerStorage.RZ_Templates.RZ_PH_Echo")
		return
	end

	local clone = echoTemplate:Clone()
	clone.Name = "TheEcho"
	local activeEnts = workspace:FindFirstChild("ActiveEntities") or workspace
	clone.Parent = activeEnts

	local spawnPos = Vector3.new(0, -295, 144)
	clone:PivotTo(CFrame.new(spawnPos))

	echoModel = clone
	echoRoot = clone.PrimaryPart
	echoHum = clone:FindFirstChildOfClass("Humanoid")
	setEchoAttributes("Patrol", 0)

	if echoRoot and echoHum then
		configureEchoHumanoid(echoHum, echoRoot)
	end

	-- Shared mover state written by brain loop, consumed by dedicated Heartbeat mover
	local goalPos: Vector3? = nil
	local goalDirect = false
	local goalTargetRoot: BasePart? = nil
	local desiredSpeed = Config.EchoPatrolSpeed
	local movementPaused = false

	-- Async pathing & stuck recovery state (owned by mover)
	local activePathPts: { Vector3 } = {}
	local activeWpIdx = 1
	local pathComputing = false
	local lastPathComputeAt = 0
	local lastPathGoal: Vector3? = nil
	local forceRepath = false
	local lastMoveToAt = 0
	local lastDirectMoveToAt = 0
	local lastGoodWaypoint: Vector3? = spawnPos
	local stuckSamplePos = spawnPos
	local stuckSampleTime = os.clock()
	local stuckStrikes = 0
	local patrolIdx = math.random(1, math.max(1, #waypoints))
	local patrolUnreachableUntil: { [number]: number } = {}
	local chaseEnteredAt = -999
	local lastChaseLosAt = -999
	local chaseRampStartSpeed = Config.EchoInvestigateSpeed
	local prevBrainState = "Patrol"

	local function pickNextPatrolIndex(now: number): number
		if #waypoints <= 1 then return 1 end
		local candidates: { number } = {}
		for idx = 1, #waypoints do
			if idx ~= patrolIdx and (patrolUnreachableUntil[idx] or 0) <= now then
				table.insert(candidates, idx)
			end
		end
		if #candidates == 0 then
			table.clear(patrolUnreachableUntil)
			return (patrolIdx % #waypoints) + 1
		end
		return candidates[math.random(1, #candidates)]
	end

	local function startAsyncPathCompute(startPos: Vector3, destPos: Vector3, isPatrolGoal: boolean, patrolTargetIdx: number)
		if pathComputing then return end
		pathComputing = true
		lastPathComputeAt = os.clock()
		lastPathGoal = destPos
		forceRepath = false

		task.spawn(function()
			local path = PathfindingService:CreatePath({
				AgentRadius = 2.2,
				AgentHeight = 8.0,
				AgentCanJump = false,
				WaypointSpacing = 4,
				Costs = {
					BlockedDoor = math.huge,
					Glass = math.huge,
				},
			})

			local ok = pcall(function()
				path:ComputeAsync(startPos, destPos)
			end)

			if activeToken ~= token or not echoRoot or not echoHum then
				pathComputing = false
				return
			end

			if ok and path.Status == Enum.PathStatus.Success then
				local rawPts = path:GetWaypoints()
				local newPts: { Vector3 } = {}
				for i = 2, #rawPts do
					table.insert(newPts, rawPts[i].Position)
				end

				if #newPts > 0 then
					-- Pick first waypoint ahead of current root so we never backtrack after async yield
					local curPos = echoRoot.Position
					local startIdx = 1
					for i = 1, #newPts do
						if xzDistance(curPos, newPts[i]) > 3.2 then
							startIdx = i
							break
						end
						startIdx = i
					end

					activePathPts = newPts
					activeWpIdx = startIdx
					if not goalDirect and not movementPaused then
						echoHum:MoveTo(activePathPts[activeWpIdx])
						lastMoveToAt = os.clock()
					end
				end
			else
				if isPatrolGoal and patrolTargetIdx > 0 then
					patrolUnreachableUntil[patrolTargetIdx] = os.clock() + 12.0
					patrolIdx = pickNextPatrolIndex(os.clock())
					if waypoints[patrolIdx] then
						goalPos = waypoints[patrolIdx]
					end
					forceRepath = true
				elseif not goalDirect and not movementPaused and goalPos then
					-- Short fallback steer while waiting for next repath
					echoHum:MoveTo(goalPos)
					lastMoveToAt = os.clock()
				end
			end

			pathComputing = false
		end)
	end

	local function nudgeUnstuck(curPos: Vector3)
		if not (echoModel and echoRoot and echoHum) then return end
		local targetNudge: Vector3? = nil

		if activeWpIdx <= #activePathPts and activePathPts[activeWpIdx] then
			targetNudge = activePathPts[activeWpIdx]
		elseif lastGoodWaypoint and xzDistance(curPos, lastGoodWaypoint) > 1.5 then
			targetNudge = lastGoodWaypoint
		elseif goalPos then
			local dir = Vector3.new(goalPos.X - curPos.X, 0, goalPos.Z - curPos.Z)
			if dir.Magnitude > 0.5 then
				targetNudge = curPos + dir.Unit * 4.0
			end
		end

		if targetNudge then
			local stepDir = Vector3.new(targetNudge.X - curPos.X, 0, targetNudge.Z - curPos.Z)
			local stepDist = math.min(stepDir.Magnitude, 5.0)
			if stepDist > 0.5 then
				local unitDir = stepDir.Unit
				local rp = RaycastParams.new()
				rp.FilterType = Enum.RaycastFilterType.Exclude
				rp.RespectCanCollide = true
				rp.FilterDescendantsInstances = { echoModel }
				local hit = workspace:Raycast(curPos + Vector3.new(0, 1.0, 0), unitDir * (stepDist + 1.5), rp)
				local safeDist = if hit then math.max(0, hit.Distance - 2.2) else stepDist
				if safeDist >= 1.2 then
					local newPos = Vector3.new(curPos.X + unitDir.X * safeDist, curPos.Y, curPos.Z + unitDir.Z * safeDist)
					local lookTarget = newPos + unitDir
					echoModel:PivotTo(CFrame.lookAt(newPos, lookTarget))
				end
			end
		end
	end

	-- Dedicated Heartbeat mover: never blocks brain loop and never lets Humanoid idle while repathing
	moverConn = RunService.Heartbeat:Connect(function()
		if activeToken ~= token or not echoRoot or not echoHum or not echoRoot.Parent then
			if moverConn then
				moverConn:Disconnect()
				moverConn = nil
			end
			return
		end

		local now = os.clock()
		if echoHum.PlatformStand then
			echoHum.PlatformStand = false
		end
		if not echoHum.AutoRotate then
			echoHum.AutoRotate = true
		end

		-- Smooth lunge ramp on entering Chase (Investigate -> Chase speed over ~0.6s)
		local targetWalkSpeed = desiredSpeed
		if echoState == "Chase" then
			local elapsed = now - chaseEnteredAt
			if elapsed < LUNGE_RAMP_SEC then
				local alpha = math.clamp(elapsed / LUNGE_RAMP_SEC, 0, 1)
				local eased = 1 - (1 - alpha) * (1 - alpha)
				targetWalkSpeed = chaseRampStartSpeed + (desiredSpeed - chaseRampStartSpeed) * eased
			end
		end
		if math.abs(echoHum.WalkSpeed - targetWalkSpeed) > 0.05 then
			echoHum.WalkSpeed = targetWalkSpeed
		end

		if movementPaused or not goalPos then
			stuckSamplePos = echoRoot.Position
			stuckSampleTime = now
			stuckStrikes = 0
			return
		end

		local curPos = echoRoot.Position

		-- 1) Direct pursuit mode (Chase + LOS + dist < 45): skip pathfinding, lead target slightly
		if goalDirect and goalTargetRoot and goalTargetRoot.Parent then
			if (now - lastDirectMoveToAt) >= DIRECT_MOVETO_INTERVAL then
				lastDirectMoveToAt = now
				local steerPos = computeLeadPosition(curPos, goalTargetRoot, echoHum.WalkSpeed)
				echoHum:MoveTo(steerPos)
				lastMoveToAt = now
			end
			-- Track good position while actively moving directly
			if xzDistance(curPos, stuckSamplePos) >= STUCK_MIN_DISP then
				lastGoodWaypoint = curPos
			end
		else
			-- 2) Path-following mode: keep walking OLD path while new path computes asynchronously
			local dest = goalPos :: Vector3
			local needCompute = forceRepath
				or (#activePathPts == 0)
				or (activeWpIdx > #activePathPts)
				or (lastPathGoal == nil)
				or (xzDistance(dest, lastPathGoal :: Vector3) > REPATH_GOAL_SHIFT)
				or ((now - lastPathComputeAt) >= REPATH_INTERVAL)

			if needCompute and not pathComputing then
				startAsyncPathCompute(curPos, dest, echoState == "Patrol", patrolIdx)
			end

			-- Advance waypoints early (XZ-only <= 4.2 studs) so Humanoid never brakes to zero
			if #activePathPts > 0 and activeWpIdx <= #activePathPts then
				while activeWpIdx < #activePathPts and xzDistance(curPos, activePathPts[activeWpIdx]) <= WAYPOINT_ADVANCE_XZ do
					lastGoodWaypoint = activePathPts[activeWpIdx]
					activeWpIdx += 1
					echoHum:MoveTo(activePathPts[activeWpIdx])
					lastMoveToAt = now
				end

				local wp = activePathPts[activeWpIdx]
				if wp then
					if xzDistance(curPos, wp) <= WAYPOINT_ADVANCE_XZ then
						lastGoodWaypoint = wp
						activeWpIdx += 1
						-- Keep steering smoothly toward final goal once past final waypoint
						if xzDistance(curPos, dest) > 3.0 then
							echoHum:MoveTo(dest)
							lastMoveToAt = now
						end
					elseif (now - lastMoveToAt) >= 0.45 then
						echoHum:MoveTo(wp)
						lastMoveToAt = now
					end
				end
			elseif (now - lastMoveToAt) >= 0.45 then
				-- No computed path yet: steer directly so Humanoid never idles
				echoHum:MoveTo(dest)
				lastMoveToAt = now
			end
		end

		-- 3) Stuck detection: if horizontal displacement < 1 stud over 1.0s while having a distant goal
		local distToGoalXZ = xzDistance(curPos, goalPos :: Vector3)
		if distToGoalXZ > 4.5 then
			if (now - stuckSampleTime) >= STUCK_WINDOW_SEC then
				local disp = xzDistance(curPos, stuckSamplePos)
				stuckSamplePos = curPos
				stuckSampleTime = now

				if disp < STUCK_MIN_DISP then
					stuckStrikes += 1
					forceRepath = true
					table.clear(activePathPts)
					activeWpIdx = 1
					if echoState == "Patrol" and stuckStrikes >= 2 then
						patrolUnreachableUntil[patrolIdx] = now + 10.0
						patrolIdx = pickNextPatrolIndex(now)
					end
					if stuckStrikes >= STUCK_MAX_STRIKES then
						nudgeUnstuck(curPos)
						stuckStrikes = 0
						stuckSamplePos = echoRoot.Position
					end
				else
					stuckStrikes = 0
					lastGoodWaypoint = curPos
				end
			end
		else
			stuckSamplePos = curPos
			stuckSampleTime = now
			stuckStrikes = 0
		end
	end)

	-- Decoupled Brain Loop (fast ~0.10s cadence, never yields on pathfinding or MoveTo)
	task.spawn(function()
		while activeToken == token and echoRoot and echoHum do
			local now = os.clock()
			local seen = findVisiblePlayer()
			local lurePos, _lureLvl = NoiseService.GetActiveLure()
			local loudPos, loudLevel, loudPlayer = NoiseService.GetLoudestSource(echoRoot.Position, Config.EchoHearRadius)

			local chaseSpeed = if currentAct >= 3 then Config.EchoAct3ChaseSpeed else Config.EchoChaseSpeed
			if Shared:GetAttribute("Difficulty") == "Hardcore" then
				chaseSpeed += 2
			end
			local targetNoise = if targetPlayer then (tonumber(targetPlayer:GetAttribute("Noise")) or 0) else 0
			if currentAct >= 2 and (loudLevel > Config.EchoHighNoiseBoostThreshold or targetNoise > Config.EchoHighNoiseBoostThreshold) then
				chaseSpeed += Config.EchoHighNoiseSpeedBonus
			end

			local lureActive = lurePos ~= nil and (lurePos - echoRoot.Position).Magnitude <= Config.EchoLureHearRadius
			local seenVeryClose = false
			if seen then
				local sRoot = getPlayerRoot(seen)
				if sRoot and (sRoot.Position - echoRoot.Position).Magnitude <= 10 then
					seenVeryClose = true
				end
			end

			local chaseEnabled = Config.EchoChaseEnabled == true

			if lureActive and not seenVeryClose then
				echoState = "Investigate"
				investigatePos = lurePos
				targetPlayer = nil
			elseif seen then
				local seenRoot = getPlayerRoot(seen)
				if chaseEnabled and seenRoot then
					targetPlayer = seen
					investigatePos = seenRoot.Position
					lastChaseLosAt = now
					echoState = "Chase"
				elseif seenRoot then
					targetPlayer = nil
					investigatePos = seenRoot.Position
					echoState = "Investigate"
				end
			elseif loudPos and loudLevel >= Config.EchoHighNoiseChaseThreshold and loudPlayer then
				if chaseEnabled and loudPlayer:GetAttribute("Invulnerable") ~= true then
					targetPlayer = loudPlayer
					investigatePos = loudPos
					lastChaseLosAt = now
					echoState = "Chase"
				else
					targetPlayer = nil
					investigatePos = loudPos
					echoState = "Investigate"
				end
			elseif echoState == "Chase" then
				if not chaseEnabled then
					echoState = if investigatePos then "Investigate" else "Patrol"
					targetPlayer = nil
				else
					local tRoot = if targetPlayer and targetPlayer:GetAttribute("Alive") == true and targetPlayer:GetAttribute("Invulnerable") ~= true then getPlayerRoot(targetPlayer) else nil
					if tRoot and (targetPlayer:GetAttribute("Hidden") ~= true or HideService.WasSeenHiding(targetPlayer)) then
						local d = (tRoot.Position - echoRoot.Position).Magnitude
						if d <= Config.EchoSightRange * 1.15 and hasLineOfSight(echoRoot.Position, tRoot, true) then
							investigatePos = tRoot.Position
							lastChaseLosAt = now
						elseif d <= Config.EchoSightRange * 1.25 and (now - lastChaseLosAt) < CHASE_LOS_GRACE_SEC then
							-- Brief occlusion grace (e.g. corridor pillar) so Chase does not flicker to LostTrack
							investigatePos = tRoot.Position
						else
							echoState = "LostTrack"
							lostTrackUntil = now + Config.EchoLostTrackDuration
						end
					else
						echoState = "LostTrack"
						lostTrackUntil = now + Config.EchoLostTrackDuration
						targetPlayer = nil
					end
				end
			elseif loudPos and loudLevel >= Config.EchoHearThreshold then
				investigatePos = loudPos
				echoState = "Investigate"
			elseif echoState == "LostTrack" and now >= lostTrackUntil then
				echoState = "Patrol"
				investigatePos = nil
				targetPlayer = nil
			end

			if echoState == "Patrol" or echoState == "Investigate" then
				for _, p in ipairs(Players:GetPlayers()) do
					if p:GetAttribute("Alive") == true and p:GetAttribute("Hidden") == true and not HideService.WasSeenHiding(p) then
						local locker = HideService.GetHiddenLocker(p)
						local exitPt = if locker then locker:FindFirstChild("ExitPoint") else nil
						if locker and exitPt and exitPt:IsA("BasePart") then
							local d = (exitPt.Position - echoRoot.Position).Magnitude
							if d <= Config.LockerPeekTriggerDistance and (now - (lastLockerPeekTarget[p] or 0)) > 20 then
								lastLockerPeekTarget[p] = now
								HideService.RecordLockerPeek(p)
								JumpscareService.TriggerLockerPeek(p, exitPt.Position)
								investigatePos = exitPt.Position + exitPt.CFrame.LookVector * 4
								echoState = "Investigate"
								break
							end
						end
					end
				end
			end

			-- Trigger lunge acceleration ramp on entering Chase
			if chaseEnabled and echoState == "Chase" and prevBrainState ~= "Chase" then
				chaseEnteredAt = now
				chaseRampStartSpeed = math.clamp(echoHum.WalkSpeed, Config.EchoInvestigateSpeed, chaseSpeed)
			end
			prevBrainState = echoState

			local chaseInt = if not chaseEnabled then 0.0 elseif echoState == "Chase" then 1.0 elseif echoState == "Investigate" then 0.5 elseif echoState == "LostTrack" then 0.35 else 0.0
			setEchoAttributes(echoState, chaseInt)

			if chaseEnabled and echoState == "Chase" and targetPlayer then
				local tRoot = getPlayerRoot(targetPlayer)
				if tRoot and echoRoot then
					local dist = (tRoot.Position - echoRoot.Position).Magnitude
					if dist <= Config.EchoCaptureRange then
						echoState = "Capture"
						prevBrainState = "Capture"
						movementPaused = true
						goalPos = nil
						goalDirect = false
						goalTargetRoot = nil
						table.clear(activePathPts)
						setEchoAttributes("Capture", 1.0)
						capturePlayer(targetPlayer)
						targetPlayer = nil
						task.wait(1.5)
						if activeToken ~= token then break end
						echoState = "Patrol"
						prevBrainState = "Patrol"
						movementPaused = false
						forceRepath = true
						continue
					else
						movementPaused = false
						desiredSpeed = chaseSpeed
						goalPos = tRoot.Position
						local canDirect = dist < DIRECT_PURSUIT_DIST
							and hasLineOfSight(echoRoot.Position, tRoot, true)
							and hasClearDirectPath(echoRoot.Position, tRoot.Position, tRoot.Parent)
						goalDirect = canDirect
						goalTargetRoot = if canDirect then tRoot else nil
					end
				else
					echoState = "LostTrack"
					lostTrackUntil = now + Config.EchoLostTrackDuration
					goalDirect = false
					goalTargetRoot = nil
				end
			elseif (echoState == "Investigate" or echoState == "LostTrack") and investigatePos then
				movementPaused = false
				goalDirect = false
				goalTargetRoot = nil
				local dist = xzDistance(investigatePos, echoRoot.Position)
				if dist <= 5.5 then
					if echoState == "Investigate" and not lureActive then
						echoState = "Patrol"
						investigatePos = nil
					end
					goalPos = nil
					table.clear(activePathPts)
				else
					local invSpeed = Config.EchoInvestigateSpeed
					if currentAct >= 2 and loudLevel > Config.EchoHighNoiseBoostThreshold then
						invSpeed += Config.EchoHighNoiseSpeedBonus
					end
					desiredSpeed = invSpeed
					goalPos = investigatePos
				end
			else
				movementPaused = false
				goalDirect = false
				goalTargetRoot = nil
				if #waypoints > 0 then
					local wp = waypoints[patrolIdx]
					if wp and xzDistance(wp, echoRoot.Position) <= 5.5 then
						patrolIdx = pickNextPatrolIndex(now)
						wp = waypoints[patrolIdx]
						forceRepath = true
					end
					desiredSpeed = Config.EchoPatrolSpeed
					goalPos = wp
				else
					goalPos = nil
				end
			end

			task.wait(BRAIN_TICK_SEC)
		end
	end)

	task.spawn(function()
		local nextMimicTime = os.clock() + math.random(Config.MimicIntervalMin, Config.MimicIntervalMax)
		local lastResonatorBurst: { [Player]: number } = {}

		while activeToken == token do
			task.wait(0.35)
			if not echoRoot then continue end
			local now = os.clock()
			local playersList = Players:GetPlayers()

			local doMimic = currentAct >= 2 and now >= nextMimicTime
			if doMimic then
				nextMimicTime = now + math.random(Config.MimicIntervalMin, Config.MimicIntervalMax)
			end

			for _, player in ipairs(playersList) do
				if player:GetAttribute("Alive") ~= true then continue end
				local pRoot = getPlayerRoot(player)
				if not pRoot then continue end

				local dist = (pRoot.Position - echoRoot.Position).Magnitude
				local proximity = math.clamp(1 - (dist / 65), 0, 1)
				local intensity = if Config.EchoChaseEnabled == true then proximity else 0
				if Config.EchoChaseEnabled == true and echoState == "Chase" and targetPlayer == player then
					intensity = math.max(intensity, 0.78)
				end

				local distort = getResonatorDistortion(pRoot.Position)
				if distort > 0.25 and (now - (lastResonatorBurst[player] or 0)) > 3.5 then
					lastResonatorBurst[player] = now
					NoiseService.AddBurst(player, Config.NoiseResonatorBurst, pRoot.Position)
				end

				local mimicPos: Vector3? = nil
				if doMimic and player:GetAttribute("Hidden") ~= true then
					local alone = true
					for _, other in ipairs(playersList) do
						if other ~= player and other:GetAttribute("Alive") == true then
							local oRoot = getPlayerRoot(other)
							if oRoot and (oRoot.Position - pRoot.Position).Magnitude <= Config.MimicAloneDistance then
								alone = false
								break
							end
						end
					end
					if alone then
						mimicPos = computeSafeMimicPos(pRoot)
					end
				end

				ChaseCueRemote:FireClient(player, {
					state = echoState,
					intensity = intensity,
					distance = math.floor(dist + 0.5),
					resonatorDistortion = distort,
					mimicPos = mimicPos,
				})
			end
		end
	end)
end

function EntityService.Despawn()
	activeToken += 1
	if moverConn then
		moverConn:Disconnect()
		moverConn = nil
	end
	targetPlayer = nil
	investigatePos = nil
	echoState = "Patrol"
	table.clear(capturingPlayers)
	table.clear(invulnTokens)
	if echoModel then
		for _, d in ipairs(echoModel:GetDescendants()) do
			if d:IsA("Sound") then
				d:Stop()
				d.Volume = 0
			end
		end
		echoModel:Destroy()
		echoModel = nil
	end
	local activeEnts = workspace:FindFirstChild("ActiveEntities")
	if activeEnts then
		for _, child in ipairs(activeEnts:GetChildren()) do
			if child.Name == "TheEcho" then
				for _, d in ipairs(child:GetDescendants()) do
					if d:IsA("Sound") then
						d:Stop()
						d.Volume = 0
					end
				end
				child:Destroy()
			end
		end
	end
	echoRoot = nil
	echoHum = nil
end

function EntityService.Init()
	HideService.SetEchoSightCallback(function(player: Player)
		return EntityService.CanSeePlayer(player)
	end)

	HideService.SetExitCallback(function(player: Player, wasRecentPeek: boolean)
		if not wasRecentPeek or not echoRoot then return end
		local pRoot = getPlayerRoot(player)
		if not pRoot then return end
		if (pRoot.Position - echoRoot.Position).Magnitude < Config.LockerPeekChaseDistance then
			if Config.EchoChaseEnabled == true and player:GetAttribute("Invulnerable") ~= true then
				targetPlayer = player
				investigatePos = pRoot.Position
				echoState = "Chase"
				setEchoAttributes("Chase", 1.0)
			else
				targetPlayer = nil
				investigatePos = pRoot.Position
				echoState = "Investigate"
				setEchoAttributes("Investigate", 0.0)
			end
		end
	end)
end

return EntityService
