--!strict
-- ServerScriptService.RZ_Server.NoiseService
-- Server-authoritative acoustic noise calculation, movement speed enforcement,
-- and validated throwable Noise Lure (stock, cooldown, range, server raycast arc, RZ_PRP_NoiseLure_01 swap).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local MovementStateRemote = Remotes:WaitForChild("MovementState") :: RemoteEvent
local AudioCueRemote = Remotes:WaitForChild("AudioCue", 10) :: RemoteEvent?

local NoiseService = {}

type NoiseRecord = {
	level: number,
	lastPos: Vector3,
	lastLoudTime: number,
	lastBurstTime: number,
	prevVelY: number,
	baseHipHeight: number?,
}

local playerNoise: { [Player]: NoiseRecord } = {}
local lastMoveRemote: { [Player]: number } = {}
local lastLureThrow: { [Player]: number } = {}
local playerLureStock: { [Player]: number } = {}
local activeLureObj: Instance? = nil
local activeLurePos: Vector3? = nil
local activeLureLevel = 0
local activeLureExpire = 0
local lureToken = 0
local running = false

local function isFiniteNumber(n: any): boolean
	return typeof(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function isFiniteVector3(v: any): boolean
	return typeof(v) == "Vector3" and isFiniteNumber(v.X) and isFiniteNumber(v.Y) and isFiniteNumber(v.Z)
end

local function fireAudioCue(payload: { [string]: any })
	if not AudioCueRemote then
		AudioCueRemote = Remotes:FindFirstChild("AudioCue") :: RemoteEvent?
	end
	if AudioCueRemote then
		AudioCueRemote:FireAllClients(payload)
	end
end

local function getRoot(player: Player): BasePart?
	local char = player.Character
	if not char then return nil end
	local hrp = char:FindFirstChild("HumanoidRootPart")
	if hrp and hrp:IsA("BasePart") then
		return hrp
	end
	return nil
end

function NoiseService.RegisterPlayer(player: Player)
	playerNoise[player] = {
		level = 0,
		lastPos = Vector3.zero,
		lastLoudTime = 0,
		lastBurstTime = 0,
		prevVelY = 0,
		baseHipHeight = nil,
	}
	playerLureStock[player] = Config.LureStockCoop
	player:SetAttribute("Noise", 0)
	player:SetAttribute("Crouching", false)
	player:SetAttribute("Sprinting", false)
	player:SetAttribute("LureStock", Config.LureStockCoop)
end

function NoiseService.UnregisterPlayer(player: Player)
	playerNoise[player] = nil
	lastMoveRemote[player] = nil
	lastLureThrow[player] = nil
	playerLureStock[player] = nil
end

function NoiseService.SetLureStock(player: Player, count: number)
	local clamped = math.clamp(math.floor(count), 0, 12)
	playerLureStock[player] = clamped
	player:SetAttribute("LureStock", clamped)
end

function NoiseService.AddLureStock(player: Player, delta: number)
	local cur = playerLureStock[player] or 0
	NoiseService.SetLureStock(player, cur + delta)
end

function NoiseService.GetLureStock(player: Player): number
	return playerLureStock[player] or 0
end

function NoiseService.AddBurst(player: Player, amount: number, overridePos: Vector3?)
	local rec = playerNoise[player]
	if not rec then return end
	if not isFiniteNumber(amount) then return end
	local clamped = math.clamp(amount, 0, Config.NoiseMax)
	rec.level = math.clamp(rec.level + clamped, 0, Config.NoiseMax)
	local root = getRoot(player)
	if overridePos and isFiniteVector3(overridePos) then
		rec.lastPos = overridePos
	elseif root then
		rec.lastPos = root.Position
	end
	rec.lastLoudTime = os.clock()
	rec.lastBurstTime = os.clock()
	player:SetAttribute("Noise", math.floor(rec.level + 0.5))
end

function NoiseService.AddWorldNoise(pos: Vector3, amount: number, duration: number?)
	if not isFiniteVector3(pos) or not isFiniteNumber(amount) then return end
	activeLurePos = pos
	activeLureLevel = math.clamp(amount, 0, Config.NoiseMax)
	activeLureExpire = os.clock() + math.clamp(duration or Config.NoiseLureDuration, 0.5, 20)
end

function NoiseService.ClearWorldNoise()
	lureToken += 1
	activeLurePos = nil
	activeLureLevel = 0
	activeLureExpire = 0
	if activeLureObj then
		activeLureObj:Destroy()
		activeLureObj = nil
	end
end

function NoiseService.GetActiveLure(): (Vector3?, number)
	if os.clock() < activeLureExpire and activeLurePos then
		return activeLurePos, activeLureLevel
	end
	return nil, 0
end

-- Server-side parabolic raycast trace to validate throw landing point inside collidable geometry
local function computeValidatedLureArc(origin: Vector3, throwDir: Vector3, ignoreChar: Instance?): ({ Vector3 }, Vector3)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.RespectCanCollide = true
	params.IgnoreWater = true
	local ignore: { Instance } = {}
	if ignoreChar then table.insert(ignore, ignoreChar) end
	local activeEnts = workspace:FindFirstChild("ActiveEntities")
	if activeEnts then table.insert(ignore, activeEnts) end
	local map = workspace:FindFirstChild("Map")
	local zones = if map then map:FindFirstChild("Zones") else nil
	if zones then table.insert(ignore, zones) end
	params.FilterDescendantsInstances = ignore

	local dir = throwDir
	if dir.Magnitude < 0.01 then
		dir = Vector3.new(0, 0, -1)
	else
		dir = dir.Unit
	end
	-- Keep vertical aim within reasonable throw pitch
	local horiz = Vector3.new(dir.X, 0, dir.Z)
	if horiz.Magnitude < 0.1 then
		horiz = Vector3.new(0, 0, -1)
	else
		horiz = horiz.Unit
	end
	local launchVel = horiz * 34 + Vector3.new(0, math.clamp(dir.Y * 18 + 11, 4, 18), 0)
	local gravity = Vector3.new(0, -52, 0)

	local points: { Vector3 } = { origin }
	local prev = origin
	local landing = origin
	local maxRange = Config.NoiseLureMaxRange
	local dt = 0.06

	for step = 1, 22 do
		local t = step * dt
		local nextPos = origin + launchVel * t + 0.5 * gravity * (t * t)
		if (nextPos - origin).Magnitude > maxRange then
			nextPos = origin + (nextPos - origin).Unit * maxRange
		end
		local seg = nextPos - prev
		local hit = workspace:Raycast(prev, seg, params)
		if hit then
			landing = hit.Position + hit.Normal * 0.45
			-- Drop to floor if hit a wall
			local floorHit = workspace:Raycast(landing, Vector3.new(0, -14, 0), params)
			if floorHit then
				landing = floorHit.Position + Vector3.new(0, 0.45, 0)
			end
			table.insert(points, landing)
			return points, landing
		end
		table.insert(points, nextPos)
		prev = nextPos
		landing = nextPos
	end

	-- Final floor snap
	local floorHit = workspace:Raycast(landing, Vector3.new(0, -16, 0), params)
	if floorHit then
		landing = floorHit.Position + Vector3.new(0, 0.45, 0)
		table.insert(points, landing)
	end
	return points, landing
end

-- Spawns RZ_PRP_NoiseLure_01 (if present in ReplicatedStorage.RZ_Shared.Props) or clean temporary beacon part
local function createLureVisual(spawnPos: Vector3): (Instance, Instance)
	local props = Shared:FindFirstChild("Props")
	local propTemplate = if props then props:FindFirstChild("RZ_PRP_NoiseLure_01") else nil

	if propTemplate and propTemplate:IsA("Model") then
		local clone = propTemplate:Clone()
		clone.Name = "RZ_NoiseLure"
		for _, d in ipairs(clone:GetDescendants()) do
			if d:IsA("BasePart") then
				d.Anchored = true
				d.CanCollide = false
				d.CanTouch = false
				d.CanQuery = false
			end
		end
		clone:PivotTo(CFrame.new(spawnPos))
		local handle = clone.PrimaryPart or clone:FindFirstChild("Handle") or clone:FindFirstChildWhichIsA("BasePart")
		local emitterHost: Instance = clone
		if handle and handle:IsA("BasePart") then
			local att = handle:FindFirstChild("Emitter")
			if att and att:IsA("Attachment") then
				emitterHost = att
			else
				emitterHost = handle
			end
		end
		return clone, emitterHost
	end

	-- Graceful fallback until Claude's RZ_PRP_NoiseLure_01 is placed in ReplicatedStorage.RZ_Shared.Props
	local flare = Instance.new("Part")
	flare.Name = "RZ_NoiseLure"
	flare.Shape = Enum.PartType.Cylinder
	flare.Size = Vector3.new(0.48, 0.92, 0.92)
	flare.Material = Enum.Material.Neon
	flare.Color = Config.Colors.WarnAmber
	flare.CFrame = CFrame.new(spawnPos) * CFrame.Angles(0, 0, math.rad(90))
	flare.Anchored = true
	flare.CanCollide = false
	flare.CanTouch = false
	flare.CanQuery = false

	local att = Instance.new("Attachment")
	att.Name = "Emitter"
	att.Parent = flare

	return flare, att
end

local function moveLureVisual(obj: Instance, pos: Vector3, spinRad: number)
	if obj:IsA("Model") then
		obj:PivotTo(CFrame.new(pos) * CFrame.Angles(0, spinRad, 0))
	elseif obj:IsA("BasePart") then
		obj.CFrame = CFrame.new(pos) * CFrame.Angles(0, spinRad, math.rad(90))
	end
end

function NoiseService.SpawnNoiseLure(player: Player, clientAimDir: Vector3?): (boolean, string?)
	if player:GetAttribute("Alive") ~= true or player:GetAttribute("Hidden") == true or player:GetAttribute("Extracted") == true then
		return false, "UNAVAILABLE"
	end
	local stock = playerLureStock[player] or 0
	if stock <= 0 then
		return false, "OUT_OF_STOCK"
	end
	local now = os.clock()
	local last = lastLureThrow[player] or -999
	if (now - last) < (Config.NoiseLureCooldown - 0.35) then
		return false, "COOLDOWN"
	end
	local hrp = getRoot(player)
	if not hrp then return false, "NO_CHAR" end

	-- Lock and deduct BEFORE any yield (anti-duplication)
	lastLureThrow[player] = now
	NoiseService.SetLureStock(player, stock - 1)
	NoiseService.ClearWorldNoise()
	lureToken += 1
	local myToken = lureToken

	local aimDir = hrp.CFrame.LookVector
	if clientAimDir and isFiniteVector3(clientAimDir) and clientAimDir.Magnitude > 0.01 then
		aimDir = clientAimDir.Unit
	end

	local spawnPos = hrp.Position + Vector3.new(0, 1.5, 0) + aimDir * 1.8
	local arcPts, landingPos = computeValidatedLureArc(spawnPos, aimDir, player.Character)

	local lureObj, emitterHost = createLureVisual(spawnPos)
	local existingGlow = lureObj:FindFirstChild("LureGlow", true)
	local pl: PointLight
	if existingGlow and existingGlow:IsA("PointLight") then
		pl = existingGlow
		pl.Enabled = true
	else
		pl = Instance.new("PointLight")
		pl.Name = "LureGlow"
		pl.Color = Config.Colors.WarnAmber
		pl.Brightness = 2.4
		pl.Range = 22
		pl.Shadows = false
		pl.Parent = emitterHost
	end

	local particles = Instance.new("ParticleEmitter")
	particles.Color = ColorSequence.new(Config.Colors.WarnAmber, Config.Colors.CyanZero)
	particles.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 0) })
	particles.Lifetime = NumberRange.new(0.25, 0.5)
	particles.Rate = 16
	particles.Speed = NumberRange.new(2, 6)
	particles.SpreadAngle = Vector2.new(35, 35)
	particles.LightEmission = 0.8
	particles.Parent = emitterHost

	local container = workspace:FindFirstChild("ActiveEntities") or workspace
	lureObj.Parent = container

	activeLureObj = lureObj
	activeLurePos = landingPos
	activeLureLevel = Config.NoiseLureBurst
	activeLureExpire = os.clock() + Config.NoiseLureDuration

	-- Small throw noise at player, major lure attraction at landing spot
	NoiseService.AddBurst(player, 10, hrp.Position)
	fireAudioCue({
		key = "LureThrow",
		position = spawnPos,
		maxDist = 65,
		volume = 0.78,
	})

	task.spawn(function()
		-- Smoothly step along server-validated raycast arc (~0.35s)
		local stepCount = math.max(1, #arcPts - 1)
		local stepDelay = math.clamp(0.36 / stepCount, 0.02, 0.06)
		for i = 2, #arcPts do
			if lureToken ~= myToken or not lureObj.Parent then return end
			moveLureVisual(lureObj, arcPts[i], i * 0.6)
			task.wait(stepDelay)
		end

		if lureToken ~= myToken or not lureObj.Parent then return end
		moveLureVisual(lureObj, landingPos, 0)
		activeLurePos = landingPos

		local elapsed = 0
		local nextChirp = 0.0
		while lureToken == myToken and elapsed < Config.NoiseLureDuration do
			if not lureObj.Parent then break end
			if elapsed >= nextChirp then
				nextChirp += 1.15
				fireAudioCue({
					key = "LureBeepLoop",
					position = landingPos,
					maxDist = 95,
					volume = 0.80,
				})
				pl.Brightness = 3.2
			else
				pl.Brightness = 1.4
			end
			task.wait(0.2)
			elapsed += 0.2
		end

		if lureToken == myToken then
			NoiseService.ClearWorldNoise()
		elseif lureObj.Parent then
			lureObj:Destroy()
		end
	end)

	return true, nil
end

function NoiseService.ResetPlayer(player: Player)
	local rec = playerNoise[player]
	if rec then
		rec.level = 0
		rec.lastLoudTime = 0
		rec.lastBurstTime = 0
		rec.prevVelY = 0
		local char = player.Character
		local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
		if hum and rec.baseHipHeight then
			hum.HipHeight = rec.baseHipHeight
		end
	end
	player:SetAttribute("Noise", 0)
	player:SetAttribute("Crouching", false)
	player:SetAttribute("Sprinting", false)
end

function NoiseService.GetPlayerNoiseLevel(player: Player): number
	local rec = playerNoise[player]
	return if rec then rec.level else 0
end

function NoiseService.IsPlayerMakingNoise(player: Player, threshold: number?): boolean
	local rec = playerNoise[player]
	if not rec then return false end
	local minLvl = threshold or Config.EchoBlindCollisionAlertNoise or 10
	if rec.level >= minLvl then
		return true
	end
	if (os.clock() - rec.lastBurstTime) <= 1.2 and rec.level >= 4 then
		return true
	end
	return false
end

function NoiseService.GetLoudestSource(origin: Vector3, radius: number): (Vector3?, number, Player?)
	local bestPos: Vector3? = nil
	local bestLevel = 0
	local bestPlayer: Player? = nil

	local lurePos, lureLvl = NoiseService.GetActiveLure()
	if lurePos and (lurePos - origin).Magnitude <= math.max(radius, Config.EchoLureHearRadius) and lureLvl > bestLevel then
		bestPos = lurePos
		bestLevel = lureLvl
		bestPlayer = nil
	end

	local now = os.clock()
	for player, rec in pairs(playerNoise) do
		if player.Parent == Players and player:GetAttribute("Alive") == true and player:GetAttribute("Hidden") ~= true
			and player:GetAttribute("Extracted") ~= true -- already out: cannot be caught, so must not act as a decoy
		then
			local root = getRoot(player)
			if root and rec.level > bestLevel then
				-- Only report last heard noise position (do not magically track a player who went silent/crouching)
				local noisePos = if rec.lastPos ~= Vector3.zero then rec.lastPos else root.Position
				local recentlyNoisy = (now - rec.lastLoudTime) <= 2.5 or (now - rec.lastBurstTime) <= 2.5
				if recentlyNoisy then
					local dist = (noisePos - origin).Magnitude
					if dist <= radius then
						bestLevel = rec.level
						bestPos = noisePos
						bestPlayer = player
					end
				end
			end
		end
	end

	return bestPos, bestLevel, bestPlayer
end

function NoiseService.Init()
	if running then return end
	running = true

	MovementStateRemote.OnServerEvent:Connect(function(player: Player, crouching: unknown, sprinting: unknown)
		local now = os.clock()
		local last = lastMoveRemote[player] or 0
		if now - last < Config.RemoteRateLimits.MovementState then
			return
		end
		lastMoveRemote[player] = now

		if typeof(crouching) ~= "boolean" or typeof(sprinting) ~= "boolean" then
			return
		end
		if player:GetAttribute("Hidden") == true or player:GetAttribute("InMenu") == true then
			return
		end

		local isCrouching = crouching :: boolean
		local isSprinting = (not isCrouching) and (sprinting :: boolean)

		player:SetAttribute("Crouching", isCrouching)
		player:SetAttribute("Sprinting", isSprinting)

		-- HipHeight is NOT written here: the owning client eases it (MovementController). A server write
		-- replicated back to the owner and snapped the body down/up 0.85 studs mid-ease, which was the
		-- "glitch" when crouch-walking. The client owns the character's physics, so its value is the one seen.
		local char = player.Character
		local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
		if hum and hum.Health > 0 then
			local rec = playerNoise[player]
			if rec and rec.baseHipHeight == nil and not isCrouching then
				rec.baseHipHeight = hum.HipHeight
			end
			if isCrouching then
				hum.WalkSpeed = Config.CrouchSpeed
			elseif isSprinting then
				hum.WalkSpeed = Config.SprintSpeed
			else
				hum.WalkSpeed = Config.WalkSpeed
			end
		end
	end)

	task.spawn(function()
		local dt = Config.NoiseSampleInterval
		while running do
			task.wait(dt)
			for _, player in ipairs(Players:GetPlayers()) do
				local rec = playerNoise[player]
				if not rec then continue end

				local hidden = player:GetAttribute("Hidden") == true
				local inMenu = player:GetAttribute("InMenu") == true
				local root = getRoot(player)

				if hidden or inMenu or not root then
					rec.level = math.max(0, rec.level - Config.NoiseDecayPerSec * 1.5 * dt)
				else
					local vel = root.AssemblyLinearVelocity
					local horizSpeed = Vector3.new(vel.X, 0, vel.Z).Magnitude
					local isCrouching = player:GetAttribute("Crouching") == true

					local char = player.Character
					local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
					if hum and hum.WalkSpeed > Config.SprintSpeed + 1 then
						hum.WalkSpeed = Config.WalkSpeed
					end

					-- Landing / drop impact noise burst
					if rec.prevVelY < -18 and vel.Y > -4 then
						rec.level = math.min(Config.NoiseMax, rec.level + (Config.NoiseLandingBurst or 28))
						rec.lastPos = root.Position
						rec.lastLoudTime = os.clock()
						rec.lastBurstTime = os.clock()
					end
					rec.prevVelY = vel.Y

					if horizSpeed > 15.5 then
						rec.level = math.min(Config.NoiseMax, rec.level + Config.NoiseSprintGainPerSec * dt)
						rec.lastPos = root.Position
						rec.lastLoudTime = os.clock()
					elseif horizSpeed > 2.0 then
						if isCrouching and horizSpeed <= Config.CrouchSpeed + 2.5 then
							-- Crouch-walk stays ~silent and decays any residual noise quickly
							rec.level = math.max(0, rec.level + (Config.NoiseCrouchGainPerSec - Config.NoiseDecayPerSec * 1.1) * dt)
						else
							local walkCap = Config.NoiseWalkCap or 42
							if rec.level < walkCap then
								rec.level = math.min(walkCap, rec.level + Config.NoiseWalkGainPerSec * dt)
							else
								rec.level = math.max(walkCap, rec.level - Config.NoiseDecayPerSec * 0.5 * dt)
							end
							rec.lastPos = root.Position
							rec.lastLoudTime = os.clock()
						end
					else
						rec.level = math.max(0, rec.level - Config.NoiseDecayPerSec * dt)
					end
				end

				local rounded = math.floor(rec.level + 0.5)
				if player:GetAttribute("Noise") ~= rounded then
					player:SetAttribute("Noise", rounded)
				end
			end
		end
	end)
end

return NoiseService
