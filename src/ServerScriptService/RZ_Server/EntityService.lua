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
local MimicService = require(script.Parent:WaitForChild("MimicService"))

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
local echoCanSee = false
local echoSightStage = 0 -- 0 = blind sealed (Act 1), 1 = cyan sight (Act 2), 2 = burning red-cyan full sight (Act 3)
local cutsceneFrozen = false
local savedPreCutsceneCFrame: CFrame? = nil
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

-- Stuck escalation: repath -> nudge -> give the goal up -> move to an unseen, connected waypoint
local STUCK_ANCHOR_DISP = 6.0
local STUCK_ABANDON_SEC = 5.0
local STUCK_RELOCATE_SEC = 12.0
local STUCK_RELOCATE_FORCE_SEC = 25.0
local RELOCATE_MIN_PLAYER_DIST = 45
local RELOCATE_MAX_PATH_CHECKS = 10
local HUNT_MAX_PATH_FAILS = 4
-- The solid locker keeps the Echo's body this far from someone it saw climb in (measured flat: it may lean up on it)
local LOCKER_PULL_RANGE = 6

-- Search & pacing: after losing a noise the Echo stops, listens, then sweeps the spots around it
local REACT_PAUSE_SEC = 0.55
local REACT_COOLDOWN_SEC = 6
local SWEEP_POINTS = 3
local SWEEP_RADIUS = 20
local SWEEP_MIN_REACH = 8
local SWEEP_SPEED = 11
local PACING_FAR_DIST = 95
local PACING_FAR_SEC = 30
local PACING_NEAR_DIST = 32
local PACING_NEAR_SEC = 25

local retreating = false -- LostTrack used to back off after a capture: no search on arrival
local reachCheckPending = false
local sweepPoints: { Vector3 } = {}

-- Players who cannot act (reveal cutscene), are in respawn grace, or already escaped are never prey
local function isProtected(player: Player): boolean
	return player:GetAttribute("Invulnerable") == true
		or player:GetAttribute("InCutscene") == true
		or player:GetAttribute("Extracted") == true
end

function EntityService.SetCaptureCallback(fn: (Player) -> ())
	onPlayerCapturedCb = fn
end

local function applyEchoEyeVisuals(stage: number)
	if not (echoModel and echoModel.Parent) then return end
	echoModel:SetAttribute("EchoCanSee", echoCanSee)
	echoModel:SetAttribute("EchoSightStage", stage)

	local visual = echoModel:FindFirstChild("RZ_Visual")
	if not visual then return end

	for _, desc in ipairs(visual:GetDescendants()) do
		if desc:IsA("BasePart") and string.find(string.lower(desc.Name), "eye") then
			local existingLight = desc:FindFirstChild("EchoEyeGlow")
			local existingFlare = desc:FindFirstChild("EchoEyeFlare")
			if stage <= 0 then
				-- Act 1 Blind: dull dark scarred/sealed look, zero neon glow
				desc.Material = Enum.Material.Slate
				desc.Color = Color3.fromRGB(28, 22, 26)
				if existingLight and existingLight:IsA("PointLight") then
					existingLight.Enabled = false
				end
				if existingFlare and existingFlare:IsA("ParticleEmitter") then
					existingFlare.Enabled = false
				end
			elseif stage == 1 then
				-- Act 2 Sight Awaken: glowing cyan eyes
				desc.Material = Enum.Material.Neon
				desc.Color = Color3.fromRGB(92, 232, 255)
				local pl: PointLight
				if existingLight and existingLight:IsA("PointLight") then
					pl = existingLight
				else
					pl = Instance.new("PointLight")
					pl.Name = "EchoEyeGlow"
					pl.Shadows = false
					pl.Parent = desc
				end
				pl.Enabled = true
				pl.Color = Color3.fromRGB(80, 224, 255)
				pl.Brightness = 2.4
				pl.Range = 13
				if existingFlare and existingFlare:IsA("ParticleEmitter") then
					existingFlare.Enabled = false
				end
			else
				-- Act 3 Full Sight: burning crimson-red / cyan flare
				desc.Material = Enum.Material.Neon
				desc.Color = Color3.fromRGB(255, 68, 92)
				local pl: PointLight
				if existingLight and existingLight:IsA("PointLight") then
					pl = existingLight
				else
					pl = Instance.new("PointLight")
					pl.Name = "EchoEyeGlow"
					pl.Shadows = false
					pl.Parent = desc
				end
				pl.Enabled = true
				pl.Color = Color3.fromRGB(255, 58, 86)
				pl.Brightness = 3.8
				pl.Range = 20

				local pe: ParticleEmitter
				if existingFlare and existingFlare:IsA("ParticleEmitter") then
					pe = existingFlare
				else
					pe = Instance.new("ParticleEmitter")
					pe.Name = "EchoEyeFlare"
					pe.LightEmission = 1
					pe.Lifetime = NumberRange.new(0.25, 0.55)
					pe.Speed = NumberRange.new(0.6, 2.2)
					pe.SpreadAngle = Vector2.new(70, 70)
					pe.Size = NumberSequence.new({
						NumberSequenceKeypoint.new(0, 0.32),
						NumberSequenceKeypoint.new(1, 0),
					})
					pe.Transparency = NumberSequence.new({
						NumberSequenceKeypoint.new(0, 0.15),
						NumberSequenceKeypoint.new(1, 1),
					})
					pe.Parent = desc
				end
				pe.Color = ColorSequence.new(Color3.fromRGB(255, 70, 95), Color3.fromRGB(90, 225, 255))
				pe.Rate = 26
				pe.Enabled = true
			end
		elseif desc:IsA("PointLight") and desc.Name == "EchoAura" then
			if stage <= 0 then
				desc.Color = Color3.fromRGB(48, 58, 66)
				desc.Brightness = 0.75
			elseif stage == 1 then
				desc.Color = Color3.fromRGB(72, 218, 238)
				desc.Brightness = 1.65
			else
				desc.Color = Color3.fromRGB(220, 56, 72)
				desc.Brightness = 2.35
			end
		end
	end
end

function EntityService.SetSightState(canSee: boolean, stage: number)
	echoCanSee = canSee
	echoSightStage = stage
	applyEchoEyeVisuals(stage)
end

function EntityService.SetCutsceneFrozen(frozen: boolean, stageCFrame: CFrame?)
	cutsceneFrozen = frozen
	if frozen then
		targetPlayer = nil
		investigatePos = nil
		if echoModel and echoModel.Parent and echoRoot and echoRoot.Parent then
			-- A second freeze (queued cutscene) must not overwrite the real position with the staged one
			if savedPreCutsceneCFrame == nil then
				savedPreCutsceneCFrame = echoRoot.CFrame
			end
			if stageCFrame then
				echoModel:PivotTo(stageCFrame)
			end
			if echoHum then
				echoHum.WalkSpeed = 0
				echoHum:MoveTo(echoRoot.Position)
			end
			echoRoot.Anchored = true
		end
	else
		if echoModel and echoModel.Parent and echoRoot and echoRoot.Parent then
			echoRoot.Anchored = false
			if savedPreCutsceneCFrame then
				local resumeCf = savedPreCutsceneCFrame
				savedPreCutsceneCFrame = nil
				-- Never resume right on top of a player: fall back to the waypoint farthest from everyone
				local alivePos: { Vector3 } = {}
				for _, p in ipairs(Players:GetPlayers()) do
					local root = if p:GetAttribute("Alive") == true and p.Character then p.Character:FindFirstChild("HumanoidRootPart") else nil
					if root and root:IsA("BasePart") then
						table.insert(alivePos, root.Position)
					end
				end
				local function minDist(pos: Vector3): number
					local m = math.huge
					for _, ap in ipairs(alivePos) do
						m = math.min(m, (ap - pos).Magnitude)
					end
					return m
				end
				if #alivePos > 0 and minDist(resumeCf.Position) < Config.EchoResumeSafeDist then
					local bestWp: Vector3? = nil
					local bestD = -1
					for _, wp in ipairs(waypoints) do
						local d = minDist(wp)
						if d > bestD then
							bestD = d
							bestWp = wp
						end
					end
					if bestWp then
						resumeCf = CFrame.new(bestWp + Vector3.new(0, 3, 0))
					end
				end
				echoModel:PivotTo(resumeCf)
			end
			if echoHum then
				echoHum.WalkSpeed = Config.EchoPatrolSpeed
			end
			-- Act changes close doors and drop debris: make sure the Echo is not sealed off from everyone
			if currentAct >= 2 then
				reachCheckPending = true
			end
		end
	end
end

function EntityService.GetEchoModel(): Model?
	return echoModel
end

function EntityService.SetAct(act: number, deferSightEnable: boolean?)
	currentAct = act
	MimicService.SetAct(act)
	if act <= 1 then
		EntityService.SetSightState(false, 0)
	elseif not deferSightEnable then
		EntityService.SetSightState(true, if act >= 3 then 2 else 1)
	end
end

function EntityService.UnregisterPlayer(player: Player)
	lastLockerPeekTarget[player] = nil
	capturingPlayers[player] = nil
	invulnTokens[player] = nil
	MimicService.UnregisterPlayer(player)
end

function EntityService.GetEchoDebugState(): (string, Vector3?, boolean, number)
	return echoState,
		if echoRoot and echoRoot.Parent then echoRoot.Position else nil,
		echoCanSee,
		echoSightStage
end

local function setEchoAttributes(state: string, intensity: number)
	if echoModel and echoModel.Parent then
		echoModel:SetAttribute("EchoState", state)
		echoModel:SetAttribute("ChaseIntensity", math.clamp(intensity, 0, 1))
	end
end

-- Idle "dwell" acts, replicated so every client plays the same body language (see EchoClientController)
local ECHO_IDLE_ACTS = { "Look", "Look", "Crouch", "Fidget", "Still" }

local function setEchoIdleAct(act: string)
	if not (echoModel and echoModel.Parent) then return end
	if echoModel:GetAttribute("IdleAct") == act then return end
	echoModel:SetAttribute("IdleAct", act)
	echoModel:SetAttribute("IdleActAt", workspace:GetServerTimeNow())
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

local function getSightParams(widerFov: boolean?): (number, number)
	local baseRange = if currentAct >= 3 then (Config.EchoAct3SightRange or 56) else Config.EchoSightRange
	local baseAngle = if currentAct >= 3 then (Config.EchoAct3SightAngleDeg or 120) else Config.EchoSightAngleDeg
	local maxRange = if widerFov then baseRange * 1.15 else baseRange
	local angleDeg = if widerFov then math.max(135, baseAngle + 20) else baseAngle
	return maxRange, angleDeg
end

-- A locker the target was seen climbing into does not protect them: rays to that player pass through it
local function ignoreSeenLocker(ignore: { Instance }, char: Instance?)
	local player = if char and char:IsA("Model") then Players:GetPlayerFromCharacter(char) else nil
	if player and HideService.WasSeenHiding(player) then
		local locker = HideService.GetHiddenLocker(player)
		if locker then table.insert(ignore, locker) end
	end
end

local function hasLineOfSight(fromPos: Vector3, targetRoot: BasePart, widerFov: boolean?): boolean
	if not echoCanSee or cutsceneFrozen then
		return false
	end
	local diff = targetRoot.Position - fromPos
	local dist = diff.Magnitude
	local maxRange, angleDeg = getSightParams(widerFov)
	if dist > maxRange then
		return false
	end

	if echoRoot and dist > 12 then
		local look = echoRoot.CFrame.LookVector
		local flatLook = Vector3.new(look.X, 0, look.Z)
		local flatDiff = Vector3.new(diff.X, 0, diff.Z)
		if flatLook.Magnitude > 0.01 and flatDiff.Magnitude > 0.01 then
			local dot = flatLook.Unit:Dot(flatDiff.Unit)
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
	ignoreSeenLocker(ignore, targetRoot.Parent)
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
	ignoreSeenLocker(ignore, targetChar)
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

-- Contact needs an open line between the two bodies: no grabs through walls or closed doors
local function hasContactPath(fromPos: Vector3, targetRoot: BasePart): boolean
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.RespectCanCollide = true
	params.IgnoreWater = true
	local ignore: { Instance } = {}
	if echoModel then table.insert(ignore, echoModel) end
	local entities = workspace:FindFirstChild("ActiveEntities")
	if entities then table.insert(ignore, entities) end
	for _, p in ipairs(Players:GetPlayers()) do -- a teammate's body is not a shield
		if p.Character then table.insert(ignore, p.Character) end
	end
	ignoreSeenLocker(ignore, targetRoot.Parent)
	params.FilterDescendantsInstances = ignore
	return workspace:Raycast(fromPos, targetRoot.Position - fromPos, params) == nil
end

function EntityService.CanSeePlayer(player: Player): boolean
	if not echoCanSee or cutsceneFrozen or not echoRoot then return false end
	local root = getPlayerRoot(player)
	if not root then return false end
	return hasLineOfSight(echoRoot.Position, root)
end

local function findVisiblePlayer(): Player?
	if not echoCanSee or cutsceneFrozen or not echoRoot then return nil end
	local closest: Player? = nil
	local maxSightRange = getSightParams(false)
	local closestDist = maxSightRange + 1

	for _, player in ipairs(Players:GetPlayers()) do
		if player:GetAttribute("Alive") ~= true then continue end
		if isProtected(player) or capturingPlayers[player] then continue end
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
	retreating = true
	table.clear(sweepPoints)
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

-- A Mimic hit on one player must not end the Echo's chase of another
local function isEchoChasingOther(victim: Player): boolean
	return echoState == "Chase" and targetPlayer ~= nil and targetPlayer ~= victim
end

local function capturePlayer(victim: Player, byMimic: boolean?): (boolean, string?)
	if victim.Parent ~= Players then return false, "LEFT" end
	if victim:GetAttribute("Alive") ~= true then return false, "NOT_ALIVE" end
	if victim:GetAttribute("InMatch") ~= true then return false, "NOT_IN_MATCH" end
	if capturingPlayers[victim] then return false, "ALREADY_CAPTURING" end
	if isProtected(victim) then return false, "INVULNERABLE" end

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

	-- The Mimic already played its own scare: do not stack an Echo one that blames the wrong monster
	if byMimic ~= true then
		JumpscareService.Trigger(victim, "EchoCapture", "CAPTURED BY THE ECHO", 1.6, 1.0, true, echoRoot and echoRoot.Position or nil)
	end

	local capToken = activeToken
	if newLives > 0 then
		-- Keep player Alive; grant immediate invulnerability during jumpscare + respawn + 4s grace
		victim:SetAttribute("Invulnerable", true)
		local initialSafeCf = pickSafeRespawnCFrame()
		if not (byMimic == true and isEchoChasingOther(victim)) then
			pushEchoAwayFrom(initialSafeCf.Position)
		end

		task.delay(Config.LifeLostRespawnDelay, function()
			if activeToken ~= capToken then return end -- match ended or restarted meanwhile; its state is not ours
			capturingPlayers[victim] = nil
			if victim.Parent ~= Players then return end
			if victim:GetAttribute("InMatch") ~= true or victim:GetAttribute("Alive") ~= true then
				victim:SetAttribute("Invulnerable", false)
				return
			end

			local safeCf = pickSafeRespawnCFrame()
			if echoRoot and echoRoot.Parent and (echoRoot.Position - safeCf.Position).Magnitude < 35
				and not (byMimic == true and isEchoChasingOther(victim))
			then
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
				if activeToken == capToken and invulnTokens[victim] == iTok and victim.Parent == Players then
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
			-- The player may have left for the lobby, or the match ended / restarted, during the jumpscare
			if activeToken ~= capToken then return end
			capturingPlayers[victim] = nil
			if victim.Parent ~= Players or victim:GetAttribute("InMatch") ~= true or victim:GetAttribute("Alive") == true then
				return
			end

			local char = victim.Character
			local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
			local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
			-- Remember where the player fell so the spectator camera has a fallback view (set before Spectating)
			if hrp and hrp:IsA("BasePart") then
				victim:SetAttribute("DeathPos", hrp.Position)
			end
			victim:SetAttribute("Spectating", true)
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

-- Out of lives, but the final jumpscare is still playing: the revive offer has not opened yet
function EntityService.IsEliminationPending(player: Player): boolean
	return capturingPlayers[player] == true and player:GetAttribute("Alive") ~= true
end

-- Public helpers used by the squad-wipe revive (MatchService)
function EntityService.GetSafeRespawnCFrame(): CFrame
	local cf = pickSafeRespawnCFrame()
	if echoRoot and echoRoot.Parent and (echoRoot.Position - cf.Position).Magnitude < 35 then
		pushEchoAwayFrom(cf.Position)
	end
	return cf
end

function EntityService.CapturePlayerFromMimic(victim: Player): (boolean, string?)
	if Config.MimicAttackEnabled ~= true then
		return false, "MIMIC_ATTACK_DISABLED"
	end
	return capturePlayer(victim, true)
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

local ECHO_PATH_PARAMS = {
	AgentRadius = 2.2,
	AgentHeight = 8.0,
	AgentCanJump = false,
	WaypointSpacing = 4,
	Costs = {
		BlockedDoor = math.huge,
		Glass = math.huge,
	},
}

local function getPreyRoots(): { BasePart }
	local roots: { BasePart } = {}
	for _, p in ipairs(Players:GetPlayers()) do
		if p:GetAttribute("InMatch") == true and p:GetAttribute("Alive") == true and p:GetAttribute("Extracted") ~= true then
			local root = getPlayerRoot(p)
			if root then
				table.insert(roots, root)
			end
		end
	end
	return roots
end

local function nearestRootDistance(roots: { BasePart }, pos: Vector3): number
	local best = math.huge
	for _, r in ipairs(roots) do
		best = math.min(best, (r.Position - pos).Magnitude)
	end
	return best
end

-- Could any of these players have this spot in view (ignores where they are facing)
local function isSpotVisible(roots: { BasePart }, pos: Vector3): boolean
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.IgnoreWater = true
	params.RespectCanCollide = true
	local ignore: { Instance } = {}
	if echoModel then table.insert(ignore, echoModel) end
	for _, r in ipairs(roots) do
		if r.Parent then table.insert(ignore, r.Parent) end
	end
	params.FilterDescendantsInstances = ignore
	for _, r in ipairs(roots) do
		local eye = r.Position + Vector3.new(0, 1.5, 0)
		if workspace:Raycast(eye, pos - eye, params) == nil then
			return true
		end
	end
	return false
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
	echoCanSee = false
	echoSightStage = 0
	cutsceneFrozen = false
	savedPreCutsceneCFrame = nil
	echoState = "Patrol"
	targetPlayer = nil
	investigatePos = nil
	retreating = false
	reachCheckPending = false
	table.clear(sweepPoints)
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

	-- Spawn on the Archive patrol waypoint nearest the old spot (waypoints are open floor, never on
	-- a prop; the old fixed point sat on top of Acoustic Dampener 02). Core waypoints are sealed in Act 1.
	local spawnPos = Vector3.new(0, -295, 156)
	local nearD = math.huge
	for _, wp in ipairs(waypoints) do
		local d = (wp - Vector3.new(0, -298, 154)).Magnitude
		if d < nearD and (Vector3.new(wp.X, 0, wp.Z) - Vector3.new(0, 0, 144)).Magnitude > 6 then
			nearD = d
			spawnPos = wp + Vector3.new(0, 3, 0)
		end
	end
	clone:PivotTo(CFrame.new(spawnPos))

	echoModel = clone
	echoRoot = clone.PrimaryPart
	echoHum = clone:FindFirstChildOfClass("Humanoid")
	setEchoAttributes("Patrol", 0)
	applyEchoEyeVisuals(0)

	if echoRoot and echoHum then
		configureEchoHumanoid(echoHum, echoRoot)
	end
	MimicService.SpawnForMatch(mapFolder)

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
	local dwellUntil = 0
	local goalKind = "Patrol" -- "Patrol" | "Sweep" | "Hunt"
	local sweepFailed = false
	local huntPathFails = 0
	local abandonHunt = false
	local reactUntil = -999
	local stuckAnchor = spawnPos
	local stuckSeconds = 0
	local relocating = false
	local farSince: number? = nil
	local nearSince: number? = nil

	local function startDwell(now: number, act: string, minSec: number, maxSec: number)
		dwellUntil = now + minSec + math.random() * (maxSec - minSec)
		setEchoIdleAct(act)
		if echoHum and echoRoot then
			echoHum:MoveTo(echoRoot.Position) -- plant the feet; otherwise the Humanoid coasts to its last MoveTo
		end
	end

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

		-- Pacing: drift back towards the squad after a long quiet stretch (never right onto them), and
		-- leave after hanging around them for a while without hearing anything
		local wantNear = farSince ~= nil and (now - farSince) >= PACING_FAR_SEC
		local wantFar = nearSince ~= nil and (now - nearSince) >= PACING_NEAR_SEC
		if wantNear or wantFar then
			local roots = getPreyRoots()
			local fitting: { number } = {}
			for _, idx in ipairs(candidates) do
				local d = nearestRootDistance(roots, waypoints[idx])
				if (wantNear and d >= 35 and d <= 80) or (wantFar and d >= 70) then
					table.insert(fitting, idx)
				end
			end
			if #fitting > 0 then
				return fitting[math.random(1, #fitting)]
			end
		end
		return candidates[math.random(1, #candidates)]
	end

	-- Up to SWEEP_POINTS open floor spots around where the noise was, in different directions
	local function beginSweep(center: Vector3)
		table.clear(sweepPoints)
		local params = RaycastParams.new()
		params.FilterType = Enum.RaycastFilterType.Exclude
		params.RespectCanCollide = true
		params.IgnoreWater = true
		local ignore: { Instance } = {}
		if echoModel then table.insert(ignore, echoModel) end
		for _, p in ipairs(Players:GetPlayers()) do
			if p.Character then table.insert(ignore, p.Character) end
		end
		params.FilterDescendantsInstances = ignore

		local origin = center + Vector3.new(0, 1.5, 0)
		local startYaw = math.random() * math.pi * 2
		local found: { { pos: Vector3, reach: number, dir: Vector3 } } = {}
		for i = 0, 7 do
			local yaw = startYaw + i * math.pi / 4
			local dir = Vector3.new(math.cos(yaw), 0, math.sin(yaw))
			local hit = workspace:Raycast(origin, dir * SWEEP_RADIUS, params)
			local reach = if hit then hit.Distance - 3.5 else SWEEP_RADIUS
			if reach >= SWEEP_MIN_REACH then
				local spot = origin + dir * reach
				if workspace:Raycast(spot, Vector3.new(0, -9, 0), params) then
					table.insert(found, { pos = spot, reach = reach + math.random() * 4, dir = dir })
				end
			end
		end
		table.sort(found, function(a, b)
			return a.reach > b.reach
		end)
		local usedDirs: { Vector3 } = {}
		for _, f in ipairs(found) do
			local distinct = true
			for _, d in ipairs(usedDirs) do
				if d:Dot(f.dir) > 0.3 then
					distinct = false
					break
				end
			end
			if distinct then
				table.insert(usedDirs, f.dir)
				table.insert(sweepPoints, f.pos)
				if #sweepPoints >= SWEEP_POINTS then break end
			end
		end
	end

	local function pathConnects(a: Vector3, b: Vector3): boolean
		local path = PathfindingService:CreatePath(ECHO_PATH_PARAMS)
		local ok = pcall(function()
			path:ComputeAsync(a, b)
		end)
		return ok and path.Status == Enum.PathStatus.Success
	end

	-- Last resort for a wedged or sealed-off Echo. Yields; runs in its own thread, one at a time.
	-- onlyIfSealed: leave it alone when it can already walk to somebody.
	local function relocateEcho(onlyIfSealed: boolean)
		if relocating then return end
		relocating = true
		task.spawn(function()
			local roots = getPreyRoots()
			local root = echoRoot
			if #roots > 0 and root then
				local from = root.Position
				table.sort(roots, function(a, b)
					return (a.Position - from).Magnitude < (b.Position - from).Magnitude
				end)
				local prey = roots[1].Position
				local anchorWp: Vector3? = nil
				local anchorD = math.huge
				for _, wp in ipairs(waypoints) do
					local d = (wp - prey).Magnitude
					if d < anchorD then
						anchorD = d
						anchorWp = wp
					end
				end

				local sealed = true
				if onlyIfSealed then
					for _, r in ipairs(roots) do
						if pathConnects(from, r.Position) then
							sealed = false
							break
						end
					end
					if sealed and anchorWp and pathConnects(from, anchorWp) then
						sealed = false
					end
				end

				if sealed then
					local options: { Vector3 } = {}
					for _, wp in ipairs(waypoints) do
						if xzDistance(wp, from) > 6
							and nearestRootDistance(roots, wp) >= RELOCATE_MIN_PLAYER_DIST
							and not isSpotVisible(roots, wp + Vector3.new(0, 4, 0))
						then
							table.insert(options, wp)
						end
					end
					table.sort(options, function(a, b)
						return (a - from).Magnitude < (b - from).Magnitude
					end)
					for i = 1, math.min(#options, RELOCATE_MAX_PATH_CHECKS) do
						local wp = options[i]
						local connected = pathConnects(wp, prey) or (anchorWp ~= nil and pathConnects(wp, anchorWp))
						if activeToken ~= token or not echoRoot or not echoModel then break end
						if connected then
							if not cutsceneFrozen and echoState ~= "Chase" and echoState ~= "Capture" then
								echoModel:PivotTo(CFrame.new(wp + Vector3.new(0, 3, 0)))
								echoState = "Patrol"
								investigatePos = nil
								targetPlayer = nil
								table.clear(sweepPoints)
								table.clear(activePathPts)
								table.clear(patrolUnreachableUntil)
								activeWpIdx = 1
								forceRepath = true
								stuckSeconds = 0
								stuckAnchor = echoRoot.Position
								lastGoodWaypoint = echoRoot.Position
							end
							break
						end
					end
				end
			end
			relocating = false
		end)
	end

	local function startAsyncPathCompute(startPos: Vector3, destPos: Vector3, kind: string, patrolTargetIdx: number)
		if pathComputing then return end
		pathComputing = true
		lastPathComputeAt = os.clock()
		lastPathGoal = destPos
		forceRepath = false

		task.spawn(function()
			local path = PathfindingService:CreatePath(ECHO_PATH_PARAMS)

			local ok = pcall(function()
				path:ComputeAsync(startPos, destPos)
			end)

			if activeToken ~= token or not echoRoot or not echoHum then
				pathComputing = false
				return
			end

			if ok and path.Status == Enum.PathStatus.Success then
				huntPathFails = 0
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
				if kind == "Patrol" and patrolTargetIdx > 0 then
					patrolUnreachableUntil[patrolTargetIdx] = os.clock() + 12.0
					-- Only redirect if the brain is still patrolling (it may have heard something meanwhile)
					if patrolIdx == patrolTargetIdx then
						patrolIdx = pickNextPatrolIndex(os.clock())
						if goalKind == "Patrol" and goalPos and waypoints[patrolIdx] then
							goalPos = waypoints[patrolIdx]
						end
					end
					forceRepath = true
				elseif kind == "Sweep" then
					sweepFailed = true
				elseif not goalDirect and not movementPaused and goalPos then
					huntPathFails += 1
					if huntPathFails >= HUNT_MAX_PATH_FAILS and echoState ~= "Chase" then
						abandonHunt = true
					end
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
	moverConn = RunService.Heartbeat:Connect(function(dt: number)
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

		if movementPaused or cutsceneFrozen or not goalPos then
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
				startAsyncPathCompute(curPos, dest, goalKind, patrolIdx)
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
		if xzDistance(curPos, stuckAnchor) > STUCK_ANCHOR_DISP then
			stuckAnchor = curPos
			stuckSeconds = 0
		elseif distToGoalXZ > 4.5 then
			-- Only time spent trying to move counts; survives goal changes and pauses
			local before = stuckSeconds
			stuckSeconds += dt
			if before < STUCK_ABANDON_SEC and stuckSeconds >= STUCK_ABANDON_SEC then
				if goalKind == "Patrol" then
					patrolUnreachableUntil[patrolIdx] = now + 12.0
					patrolIdx = pickNextPatrolIndex(now)
				elseif goalKind == "Sweep" then
					sweepFailed = true
				elseif echoState ~= "Chase" then
					abandonHunt = true
				end
			end
			if stuckSeconds >= STUCK_RELOCATE_SEC and echoState ~= "Chase" and not relocating
				and math.floor(stuckSeconds) ~= math.floor(before)
				and (stuckSeconds >= STUCK_RELOCATE_FORCE_SEC or not isSpotVisible(getPreyRoots(), curPos))
			then
				relocateEcho(false)
			end
		end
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
					if goalKind == "Patrol" and stuckStrikes >= 2 then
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

			if cutsceneFrozen then
				movementPaused = true
				goalPos = nil
				goalDirect = false
				goalTargetRoot = nil
				setEchoAttributes("Patrol", 0)
				dwellUntil = 0
				table.clear(sweepPoints)
				setEchoIdleAct("")
				task.wait(BRAIN_TICK_SEC)
				continue
			end

			if reachCheckPending then
				reachCheckPending = false
				relocateEcho(true)
			end

			do
				local nearest = nearestRootDistance(getPreyRoots(), echoRoot.Position)
				farSince = if nearest ~= math.huge and nearest > PACING_FAR_DIST then (farSince or now) else nil
				nearSince = if nearest < PACING_NEAR_DIST then (nearSince or now) else nil
			end

			local seen = if echoCanSee then findVisiblePlayer() else nil
			local lurePos, _lureLvl = NoiseService.GetActiveLure()
			local loudPos, loudLevel, loudPlayer = NoiseService.GetLoudestSource(echoRoot.Position, Config.EchoHearRadius)

			-- Act 1 Blind Echo: physical body contact ONLY alerts if that player is actively making noise.
			-- Silent crouching or standing-still players are completely ignored even if Echo walks right past them.
			if not echoCanSee and not loudPlayer then
				for _, p in ipairs(Players:GetPlayers()) do
					if p:GetAttribute("Alive") == true and p:GetAttribute("Hidden") ~= true and not isProtected(p) then
						local pRoot = getPlayerRoot(p)
						if pRoot and (pRoot.Position - echoRoot.Position).Magnitude <= 4.5 then
							if NoiseService.IsPlayerMakingNoise(p, Config.EchoBlindCollisionAlertNoise or 10) then
								loudPos = pRoot.Position
								loudLevel = math.max(loudLevel, Config.EchoHearThreshold + 12)
								loudPlayer = p
								break
							end
						end
					end
				end
			end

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
				if chaseEnabled and not isProtected(loudPlayer) then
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
					local tRoot = if targetPlayer and targetPlayer:GetAttribute("Alive") == true and not isProtected(targetPlayer) then getPlayerRoot(targetPlayer) else nil
					if tRoot and (targetPlayer:GetAttribute("Hidden") ~= true or HideService.WasSeenHiding(targetPlayer)) then
						local d = (tRoot.Position - echoRoot.Position).Magnitude
						if echoCanSee then
							local chaseMaxRange = getSightParams(true)
							if d <= chaseMaxRange and hasLineOfSight(echoRoot.Position, tRoot, true) then
								investigatePos = tRoot.Position
								lastChaseLosAt = now
							elseif d <= chaseMaxRange * 1.1 and (now - lastChaseLosAt) < CHASE_LOS_GRACE_SEC then
								-- Brief occlusion grace (e.g. corridor pillar) so Chase does not flicker to LostTrack
								investigatePos = tRoot.Position
							else
								echoState = "LostTrack"
								lostTrackUntil = now + Config.EchoLostTrackDuration
							end
						else
							-- Blind Act 1: track only if target keeps making loud noise; if they crouch/go silent, lose track to last heard pos
							if loudPlayer == targetPlayer and loudPos and loudLevel >= Config.EchoHearThreshold then
								investigatePos = loudPos
								lastChaseLosAt = now
							else
								echoState = "LostTrack"
								lostTrackUntil = now + Config.EchoLostTrackDuration
								targetPlayer = nil
							end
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

			if echoCanSee and (echoState == "Patrol" or echoState == "Investigate") then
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
			if echoState == "Investigate" and prevBrainState == "Patrol" and not lureActive and (now - reactUntil) > REACT_COOLDOWN_SEC then
				-- It heard you: it stops dead for a beat before coming. Silence is the warning.
				reactUntil = now + REACT_PAUSE_SEC
				echoHum:MoveTo(echoRoot.Position)
			end
			if echoState ~= "Patrol" then
				table.clear(sweepPoints)
				sweepFailed = false
			end
			if echoState ~= "LostTrack" then
				retreating = false
			end
			if abandonHunt then
				abandonHunt = false
				huntPathFails = 0
				if echoState == "Investigate" or echoState == "LostTrack" then
					echoState = "Patrol"
					investigatePos = nil
					startDwell(now, "Look", 1.2, 2.0)
				end
			end
			prevBrainState = echoState

			local chaseInt = if not chaseEnabled then 0.0 elseif echoState == "Chase" then 1.0 elseif echoState == "Investigate" then 0.5 elseif echoState == "LostTrack" then 0.35 else 0.0
			setEchoAttributes(echoState, chaseInt)

			if chaseEnabled and not cutsceneFrozen and echoState == "Chase" and targetPlayer then
				local tRoot = getPlayerRoot(targetPlayer)
				if tRoot and echoRoot then
					local dist = (tRoot.Position - echoRoot.Position).Magnitude
					local targetMakingNoise = NoiseService.IsPlayerMakingNoise(targetPlayer, Config.EchoBlindCollisionAlertNoise or 10)
					local inReach = dist <= Config.EchoCaptureRange
						or (HideService.WasSeenHiding(targetPlayer) and xzDistance(tRoot.Position, echoRoot.Position) <= LOCKER_PULL_RANGE)
					if inReach and (echoCanSee or targetMakingNoise)
						and hasContactPath(echoRoot.Position, tRoot)
					then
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
						-- capturePlayer sends it away (LostTrack to a far waypoint) while the victim respawns: keep that
						if echoState ~= "LostTrack" then
							echoState = "Patrol"
						end
						prevBrainState = echoState
						movementPaused = false
						forceRepath = true
						continue
					else
						movementPaused = false
						desiredSpeed = chaseSpeed
						goalKind = "Hunt"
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
				if now < reactUntil then
					movementPaused = true
					goalPos = nil
				elseif dist <= 5.5 then
					if not lureActive then
						-- Reached the sound: drop down, listen, then sweep the spots around it
						if not retreating then
							beginSweep(investigatePos)
							startDwell(now, "Crouch", 2.2, 3.6)
						end
						retreating = false
						echoState = "Patrol"
						prevBrainState = "Patrol"
						investigatePos = nil
						setEchoAttributes("Patrol", 0)
					end
					goalPos = nil
					table.clear(activePathPts)
				else
					local invSpeed = Config.EchoInvestigateSpeed
					if currentAct >= 2 and loudLevel > Config.EchoHighNoiseBoostThreshold then
						invSpeed += Config.EchoHighNoiseSpeedBonus
					end
					desiredSpeed = invSpeed
					goalKind = "Hunt"
					goalPos = investigatePos
				end
			else
				movementPaused = false
				goalDirect = false
				goalTargetRoot = nil
				if now < dwellUntil then
					-- Dwelling: stand in place and play the idle act (any noise/sight above breaks it next tick)
					movementPaused = true
					goalPos = nil
					table.clear(activePathPts)
				elseif #sweepPoints > 0 then
					setEchoIdleAct("")
					local spot = sweepPoints[1]
					if sweepFailed or xzDistance(spot, echoRoot.Position) <= 5.0 then
						table.remove(sweepPoints, 1)
						if not sweepFailed then
							-- Stand still and listen before moving on
							startDwell(now, if math.random() < 0.5 then "Look" else "Still", 1.4, 2.6)
						end
						sweepFailed = false
						goalPos = nil
						table.clear(activePathPts)
						forceRepath = true
					else
						desiredSpeed = SWEEP_SPEED
						goalKind = "Sweep"
						goalPos = spot
					end
				elseif #waypoints > 0 then
					setEchoIdleAct("")
					goalKind = "Patrol"
					local wp = waypoints[patrolIdx]
					if wp and xzDistance(wp, echoRoot.Position) <= 5.5 then
						patrolIdx = pickNextPatrolIndex(now)
						wp = waypoints[patrolIdx]
						forceRepath = true
						if math.random() < 0.75 then
							startDwell(now, ECHO_IDLE_ACTS[math.random(1, #ECHO_IDLE_ACTS)], 4.0, 7.5)
						end
					end
					desiredSpeed = Config.EchoPatrolSpeed
					goalPos = if now < dwellUntil then nil else wp
				else
					goalPos = nil
					if now >= dwellUntil then
						startDwell(now, ECHO_IDLE_ACTS[math.random(1, #ECHO_IDLE_ACTS)], 4.0, 7.5)
					end
				end
			end
			if echoState ~= "Patrol" then
				dwellUntil = 0
				setEchoIdleAct("")
			end

			task.wait(BRAIN_TICK_SEC)
		end
	end)

	task.spawn(function()
		local lastResonatorBurst: { [Player]: number } = {}

		while activeToken == token do
			task.wait(0.35)
			if not echoRoot then continue end
			local now = os.clock()
			local playersList = Players:GetPlayers()
			local mimicWorldPos = MimicService.GetMimicPosition()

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

				local mimicDist = if mimicWorldPos then math.floor((pRoot.Position - mimicWorldPos).Magnitude + 0.5) else 999

				ChaseCueRemote:FireClient(player, {
					state = echoState,
					intensity = intensity,
					distance = math.floor(dist + 0.5),
					resonatorDistortion = distort,
					mimicDistance = mimicDist,
				})
			end
		end
	end)
end

function EntityService.Despawn()
	activeToken += 1
	MimicService.Despawn()
	if moverConn then
		moverConn:Disconnect()
		moverConn = nil
	end
	targetPlayer = nil
	investigatePos = nil
	echoState = "Patrol"
	echoCanSee = false
	echoSightStage = 0
	cutsceneFrozen = false
	savedPreCutsceneCFrame = nil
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
	MimicService.Init()
	MimicService.SetAttackCallback(function(victim: Player)
		EntityService.CapturePlayerFromMimic(victim)
	end)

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
