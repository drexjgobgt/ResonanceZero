--!strict
-- ServerScriptService.RZ_Server.MimicService
-- Mimic v2: Server-authoritative player doppelganger (Act 2+).
-- Clones a living player's full avatar via HumanoidDescription + equipped Cosmetics,
-- copies their Animate animation IDs, replays recorded 10 Hz ghost-trail movement or wanders
-- like a real operator, broadcasts subtle tells, and performs Freeze -> Twist -> Lunge -> Dissolve reveal.

local PathfindingService = game:GetService("PathfindingService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local AudioCueRemote = Remotes:WaitForChild("AudioCue", 10) :: RemoteEvent?
local WorldSfxRemote = Remotes:WaitForChild("WorldSfx") :: RemoteEvent

local CosmeticService = require(script.Parent:WaitForChild("CosmeticService"))
local JumpscareService = require(script.Parent:WaitForChild("JumpscareService"))
local NoiseService = require(script.Parent:WaitForChild("NoiseService"))

local MimicService = {}

type TrailSample = {
	pos: Vector3,
	lookDir: Vector3,
	crouch: boolean,
	sprint: boolean,
	flashlightOn: boolean,
	speed: number,
}

local matchToken = 0
local mimicToken = 0
local currentAct = 1
local mapWaypoints: { Vector3 } = {}
local lockerPoints: { Vector3 } = {}
local playerTrails: { [Player]: { TrailSample } } = {}

local activeMimic: Model? = nil
local activeRoot: BasePart? = nil
local activeHum: Humanoid? = nil
local activeTarget: Player? = nil
local activeState: string = "Idle"
local revealInProgress = false
local onMimicAttackCb: ((Player) -> ())? = nil
local recordLoopRunning = false

local DEFAULT_R15_ANIMS = {
	idle = "rbxassetid://507766388",
	walk = "rbxassetid://507777826",
	run = "rbxassetid://507767714",
}

local DEFAULT_R6_ANIMS = {
	idle = "rbxassetid://180435571",
	walk = "rbxassetid://180426354",
	run = "rbxassetid://180426354",
}

function MimicService.SetAttackCallback(fn: (Player) -> ())
	onMimicAttackCb = fn
end

function MimicService.SetAct(act: number)
	currentAct = act
end

function MimicService.UnregisterPlayer(player: Player)
	playerTrails[player] = nil
	if activeTarget == player then
		MimicService.Despawn()
	end
end

function MimicService.GetMimicPosition(): Vector3?
	if activeRoot and activeRoot.Parent then
		return activeRoot.Position
	end
	return nil
end

function MimicService.GetDebugState(): { active: boolean, state: string, targetName: string, pos: Vector3? }
	return {
		active = (activeMimic ~= nil and activeMimic.Parent ~= nil),
		state = activeState,
		targetName = if activeTarget then activeTarget.DisplayName else "",
		pos = MimicService.GetMimicPosition(),
	}
end

local function getPlayerRoot(player: Player): BasePart?
	local char = player.Character
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
	return if (hrp and hrp:IsA("BasePart")) then hrp else nil
end

local function extractTargetAnimIds(target: Player, rigType: Enum.HumanoidRigType): { idle: string, walk: string, run: string }
	local defaults = if rigType == Enum.HumanoidRigType.R6 then DEFAULT_R6_ANIMS else DEFAULT_R15_ANIMS
	local ids = {
		idle = defaults.idle,
		walk = defaults.walk,
		run = defaults.run,
	}
	local char = target.Character
	local animate = if char then char:FindFirstChild("Animate") else nil
	if not animate then return ids end

	local function readFirstAnim(folderName: string): string?
		local sv = animate:FindFirstChild(folderName)
		if not sv then return nil end
		for _, child in ipairs(sv:GetChildren()) do
			if child:IsA("Animation") and child.AnimationId ~= "" then
				return child.AnimationId
			end
		end
		return nil
	end

	ids.idle = readFirstAnim("idle") or ids.idle
	ids.walk = readFirstAnim("walk") or ids.walk
	ids.run = readFirstAnim("run") or ids.run
	return ids
end

local function fireAudioCue(payload: { [string]: any })
	if not AudioCueRemote then
		AudioCueRemote = Remotes:FindFirstChild("AudioCue") :: RemoteEvent?
	end
	if AudioCueRemote then
		AudioCueRemote:FireAllClients(payload)
	end
end

local function setMimicFlashlight(model: Model?, enabled: boolean)
	if not model then return end
	model:SetAttribute("MimicFlashlightOn", enabled)
	local held = model:FindFirstChild("RZ_EquippedFlashlight")
	if held then
		local spot = held:FindFirstChild("RZ_Flashlight", true)
		if spot and spot:IsA("SpotLight") then
			spot.Enabled = enabled
		end
	end
end

-- Builds a server-side doppelganger of targetPlayer using HumanoidDescription + Cosmetics + Animator
local function buildMimicModel(target: Player, spawnPos: Vector3): (Model?, BasePart?, Humanoid?, { idle: AnimationTrack?, walk: AnimationTrack?, run: AnimationTrack? })
	local char = target.Character
	local targetHum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	local rigType = if targetHum then targetHum.RigType else Enum.HumanoidRigType.R15

	local desc: HumanoidDescription? = nil
	if targetHum then
		local ok, applied = pcall(function()
			return targetHum:GetAppliedDescription()
		end)
		if ok and applied then
			desc = applied
		end
	end
	if not desc then
		local ok, fromUid = pcall(function()
			return Players:GetHumanoidDescriptionFromUserId(target.UserId)
		end)
		if ok and fromUid then
			desc = fromUid
		end
	end
	if not desc then
		desc = Instance.new("HumanoidDescription")
	end

	local okModel, model = pcall(function()
		return Players:CreateHumanoidModelFromDescription(desc :: HumanoidDescription, rigType)
	end)
	if not (okModel and model and model:IsA("Model")) then
		return nil, nil, nil, {}
	end

	model.Name = "TheMimic"
	model:SetAttribute("IsMimic", true)
	model:SetAttribute("MimicTargetUserId", target.UserId)
	model:SetAttribute("MimicTargetName", target.DisplayName)
	model:SetAttribute("MimicState", "Stalk")
	model:SetAttribute("MimicCrouching", false)
	model:SetAttribute("MimicSprinting", false)
	model:SetAttribute("MimicFlashlightOn", target:GetAttribute("FlashlightOn") == true)
	model:SetAttribute("MimicMoveSpeed", 0)

	local hum = model:FindFirstChildOfClass("Humanoid")
	local hrp = model:FindFirstChild("HumanoidRootPart") :: BasePart?
	if not (hum and hrp and hrp:IsA("BasePart")) then
		model:Destroy()
		return nil, nil, nil, {}
	end

	-- Remove any client Animate script that might sit inside a cloned rig
	local oldAnim = model:FindFirstChild("Animate")
	if oldAnim then oldAnim:Destroy() end

	-- Match real player name tag behavior
	hum.DisplayName = target.DisplayName
	hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.Viewer
	hum.NameDisplayDistance = 100
	hum.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
	hum.WalkSpeed = Config.WalkSpeed
	hum.JumpPower = 0
	hum.JumpHeight = 0
	hum.AutoRotate = true
	hum.PlatformStand = false
	hum:SetStateEnabled(Enum.HumanoidStateType.Climbing, false)
	hum:SetStateEnabled(Enum.HumanoidStateType.Swimming, false)
	hum:SetStateEnabled(Enum.HumanoidStateType.FallingDown, false)
	hum:SetStateEnabled(Enum.HumanoidStateType.Ragdoll, false)

	-- Subtle Tell: Mimic casts NO shadow
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("BasePart") then
			d.Anchored = false
			d.CastShadow = false
		end
	end

	local activeEnts = workspace:FindFirstChild("ActiveEntities") or workspace
	model.PrimaryPart = hrp
	model:PivotTo(CFrame.new(spawnPos))
	model.Parent = activeEnts

	pcall(function()
		hrp:SetNetworkOwner(nil)
	end)

	-- Copy exact equipped flashlight skin (with subtle off-color beam tell) & headgear
	CosmeticService.ApplyCosmeticsToModel(model, target, true)

	-- Load exact animation IDs onto server Animator so all clients see identical locomotion
	local animator = hum:FindFirstChildOfClass("Animator")
	if not animator then
		animator = Instance.new("Animator")
		animator.Parent = hum
	end

	local animIds = extractTargetAnimIds(target, rigType)
	model:SetAttribute("AnimIdleId", animIds.idle)
	model:SetAttribute("AnimWalkId", animIds.walk)
	model:SetAttribute("AnimRunId", animIds.run)

	local tracks: { idle: AnimationTrack?, walk: AnimationTrack?, run: AnimationTrack? } = {}
	local function loadTrack(key: "idle" | "walk" | "run", id: string, priority: Enum.AnimationPriority)
		local anim = Instance.new("Animation")
		anim.Name = "MimicAnim_" .. key
		anim.AnimationId = id
		anim.Parent = animator
		local ok, tr = pcall(function()
			return (animator :: Animator):LoadAnimation(anim)
		end)
		if ok and tr then
			tr.Looped = true
			tr.Priority = priority
			tracks[key] = tr
		end
	end

	loadTrack("idle", animIds.idle, Enum.AnimationPriority.Idle)
	loadTrack("walk", animIds.walk, Enum.AnimationPriority.Movement)
	loadTrack("run", animIds.run, Enum.AnimationPriority.Movement)
	if tracks.idle then
		tracks.idle:Play(0.15)
	end

	return model, hrp, hum, tracks
end

-- Server-side reveal face distortion (darkens skin, hides original face, welds glowing eyes & stretched mouth)
local function applyServerRevealDistortion(model: Model)
	local heldLight = model:FindFirstChild("RZ_EquippedFlashlight")
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("BasePart") and not (heldLight and d:IsDescendantOf(heldLight)) then
			if d.Name ~= "HumanoidRootPart" then
				d.Color = Color3.fromRGB(16, 14, 18)
			end
		elseif d:IsA("Shirt") or d:IsA("Pants") then
			d.Color3 = Color3.fromRGB(48, 42, 46)
		end
	end

	local head = model:FindFirstChild("Head")
	if head and head:IsA("BasePart") then
		head.Color = Color3.fromRGB(12, 10, 14)
		for _, child in ipairs(head:GetChildren()) do
			if child:IsA("Decal") then
				child.Transparency = 1
			end
		end

		local function addFacePart(name: string, size: Vector3, offset: Vector3, col: Color3, mat: Enum.Material)
			local p = Instance.new("Part")
			p.Name = name
			p.Size = size
			p.Color = col
			p.Material = mat
			p.Anchored = false
			p.CanCollide = false
			p.CanQuery = false
			p.CanTouch = false
			p.CastShadow = false
			p.Massless = true
			p.CFrame = head.CFrame * CFrame.new(offset)
			p.Parent = head
			local w = Instance.new("WeldConstraint")
			w.Part0 = head
			w.Part1 = p
			w.Parent = p
			return p
		end

		-- Glowing eerie slit eyes
		addFacePart("MimicEyeL", Vector3.new(0.24, 0.11, 0.12), Vector3.new(-0.22, 0.16, -0.56), Color3.fromRGB(235, 250, 255), Enum.Material.Neon)
		addFacePart("MimicEyeR", Vector3.new(0.24, 0.11, 0.12), Vector3.new(0.22, 0.16, -0.56), Color3.fromRGB(235, 250, 255), Enum.Material.Neon)
		-- Stretched unnatural gaping void mouth with crimson rim
		addFacePart("MimicMouthRim", Vector3.new(0.56, 0.72, 0.14), Vector3.new(0, -0.26, -0.54), Color3.fromRGB(145, 18, 22), Enum.Material.Neon)
		addFacePart("MimicMouthVoid", Vector3.new(0.42, 0.58, 0.18), Vector3.new(0, -0.26, -0.57), Color3.fromRGB(6, 5, 8), Enum.Material.SmoothPlastic)

		local eyeGlow = Instance.new("PointLight")
		eyeGlow.Name = "MimicRevealGlow"
		eyeGlow.Color = Config.Colors.DangerRed
		eyeGlow.Brightness = 2.2
		eyeGlow.Range = 12
		eyeGlow.Shadows = false
		eyeGlow.Parent = head
	end
end

local function hasLineOfSight(fromPos: Vector3, toPos: Vector3, ignoreList: { Instance }): boolean
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.RespectCanCollide = true
	params.IgnoreWater = true
	local zones = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("Zones")
	if zones then table.insert(ignoreList, zones) end
	params.FilterDescendantsInstances = ignoreList
	local res = workspace:Raycast(fromPos, toPos - fromPos, params)
	return res == nil
end

local function pickSpawnPosition(observerPos: Vector3): Vector3?
	local best: Vector3? = nil
	local bestScore = -1
	for _, wp in ipairs(mapWaypoints) do
		local d = (wp - observerPos).Magnitude
		if d >= 26 and d <= 62 then
			local score = 100 - math.abs(d - 40) + math.random() * 12
			if score > bestScore then
				bestScore = score
				best = wp + Vector3.new(0, 2.5, 0)
			end
		end
	end
	if not best and #mapWaypoints > 0 then
		best = mapWaypoints[math.random(1, #mapWaypoints)] + Vector3.new(0, 2.5, 0)
	end
	return best
end

local function pickMimicTarget(): Player?
	local alive: { Player } = {}
	for _, p in ipairs(Players:GetPlayers()) do
		if p:GetAttribute("Alive") == true and p:GetAttribute("InMatch") == true and p:GetAttribute("Hidden") ~= true then
			if getPlayerRoot(p) ~= nil then
				table.insert(alive, p)
			end
		end
	end
	if #alive == 0 then return nil end
	return alive[math.random(1, #alive)]
end

local function updateMimicTracks(
	tracks: { idle: AnimationTrack?, walk: AnimationTrack?, run: AnimationTrack? },
	speed: number,
	isSprint: boolean,
	isCrouch: boolean
)
	if speed > 1.4 then
		if tracks.idle and tracks.idle.IsPlaying then
			tracks.idle:Stop(0.15)
		end
		if isSprint and tracks.run then
			if tracks.walk and tracks.walk.IsPlaying then tracks.walk:Stop(0.15) end
			if not tracks.run.IsPlaying then tracks.run:Play(0.15) end
			tracks.run:AdjustSpeed(math.clamp(speed / 16, 0.85, 1.45))
		elseif tracks.walk then
			if tracks.run and tracks.run.IsPlaying then tracks.run:Stop(0.15) end
			if not tracks.walk.IsPlaying then tracks.walk:Play(0.15) end
			local rate = if isCrouch then 0.62 else math.clamp(speed / 12, 0.75, 1.3)
			tracks.walk:AdjustSpeed(rate)
		end
	else
		if tracks.walk and tracks.walk.IsPlaying then tracks.walk:Stop(0.18) end
		if tracks.run and tracks.run.IsPlaying then tracks.run:Stop(0.18) end
		if tracks.idle and not tracks.idle.IsPlaying then
			tracks.idle:Play(0.18)
		end
	end
end

local LUNGE_MAX_SEC = 0.9
local LUNGE_CONTACT_DIST = 6

local function isAttackable(player: Player): boolean
	return player.Parent == Players
		and player:GetAttribute("Alive") == true
		and player:GetAttribute("InMatch") == true
		and player:GetAttribute("Hidden") ~= true
		and player:GetAttribute("Invulnerable") ~= true
		and player:GetAttribute("InCutscene") ~= true
		and player:GetAttribute("Extracted") ~= true
end

local function triggerRevealSequence(victim: Player, tok: number, tracks: { idle: AnimationTrack?, walk: AnimationTrack?, run: AnimationTrack? })
	if revealInProgress or mimicToken ~= tok then return end
	if not (activeMimic and activeMimic.Parent and activeRoot and activeRoot.Parent and activeHum) then return end
	revealInProgress = true

	local model = activeMimic
	local root = activeRoot
	local hum = activeHum
	local vRoot = getPlayerRoot(victim)

	-- Phase 1: FREEZE (0.45s)
	activeState = "Freeze"
	model:SetAttribute("MimicState", "Freeze")
	model:SetAttribute("MimicVictimUserId", victim.UserId)
	hum.WalkSpeed = 0
	hum:MoveTo(root.Position)
	updateMimicTracks(tracks, 0, false, false)

	if vRoot then
		local lookTarget = Vector3.new(vRoot.Position.X, root.Position.Y, vRoot.Position.Z)
		model:PivotTo(CFrame.lookAt(root.Position, lookTarget))
	end

	WorldSfxRemote:FireAllClients({
		soundName = "StaticBurst",
		position = root.Position,
		maxDist = 55,
		volume = 0.45,
		pitch = 0.72,
	})
	task.wait(0.45)
	if mimicToken ~= tok or not model.Parent then return end

	-- Phase 2: TWIST & FACE DISTORTION (0.80s)
	activeState = "Twist"
	model:SetAttribute("MimicState", "Twist")
	applyServerRevealDistortion(model)
	setMimicFlashlight(model, false)
	fireAudioCue({
		key = "MimicRevealSnarl",
		position = root.Position + Vector3.new(0, 1.8, 0),
		maxDist = 70,
		volume = 0.85,
		pitch = 0.96,
	})
	WorldSfxRemote:FireAllClients({
		soundName = "MetalGroan",
		position = root.Position,
		maxDist = 60,
		volume = 0.52,
		pitch = 1.22,
	})
	task.wait(0.80)
	if mimicToken ~= tok or not model.Parent then return end

	-- Phase 3: LUNGE + JUMPSCARE (0.42s)
	activeState = "Lunge"
	model:SetAttribute("MimicState", "Lunge")
	hum.WalkSpeed = 34
	vRoot = getPlayerRoot(victim)
	if vRoot and vRoot.Parent then
		hum:MoveTo(vRoot.Position)
		updateMimicTracks(tracks, 26, true, false)
	end
	fireAudioCue({
		key = "EchoScreech",
		position = root.Position,
		maxDist = 75,
		volume = 0.80,
		pitch = 1.24,
	})

	-- The lunge has to reach the victim: backing off far enough or getting into a locker beats it
	local contact = false
	local lungeUntil = os.clock() + LUNGE_MAX_SEC
	while os.clock() < lungeUntil do
		task.wait(0.08)
		if mimicToken ~= tok or not model.Parent then return end
		if not isAttackable(victim) then break end
		vRoot = getPlayerRoot(victim)
		if not vRoot then break end
		local ignore: { Instance } = { model }
		for _, p in ipairs(Players:GetPlayers()) do
			if p.Character then table.insert(ignore, p.Character) end
		end
		if (vRoot.Position - root.Position).Magnitude <= LUNGE_CONTACT_DIST
			and hasLineOfSight(root.Position + Vector3.new(0, 1.5, 0), vRoot.Position + Vector3.new(0, 1.5, 0), ignore)
		then
			contact = true
			break
		end
		hum:MoveTo(vRoot.Position)
	end

	if contact and vRoot then
		-- Trigger Mimic Jumpscare v2 on victim
		JumpscareService.Trigger(
			victim,
			"Mimic",
			"IT WAS NEVER THEM",
			2.2,
			1.0,
			true,
			root.Position,
			vRoot.Position
		)

		-- Damage gate: Config.MimicAttackEnabled == false in playtest mode (scare only, 0 life lost)
		if Config.MimicAttackEnabled == true and onMimicAttackCb then
			onMimicAttackCb(victim)
		end
	end

	task.wait(0.18)
	if mimicToken ~= tok or not model.Parent then return end

	-- Phase 4: DISSOLVE (0.55s)
	activeState = "Dissolve"
	model:SetAttribute("MimicState", "Dissolve")
	hum.WalkSpeed = 0
	for _, d in ipairs(model:GetDescendants()) do
		if d:IsA("BasePart") then
			d.Transparency = math.min(1, d.Transparency + 0.55)
		elseif d:IsA("PointLight") or d:IsA("SpotLight") then
			d.Enabled = false
		end
	end
	WorldSfxRemote:FireAllClients({
		soundName = "StaticBurst",
		position = root.Position,
		maxDist = 60,
		volume = 0.65,
		pitch = 1.35,
	})

	task.wait(0.55)
	if mimicToken == tok then
		MimicService.Despawn()
	end
end

local function runMimicInstance(target: Player, forcedSpawnPos: Vector3?, forceAutoReveal: boolean?)
	MimicService.Despawn()
	mimicToken += 1
	local tok = mimicToken
	revealInProgress = false
	activeTarget = target

	local tRoot = getPlayerRoot(target)
	if not tRoot then return end

	local spawnPos = forcedSpawnPos or pickSpawnPosition(tRoot.Position)
	if not spawnPos then return end

	local model, root, hum, tracks = buildMimicModel(target, spawnPos)
	if not (model and root and hum) then return end
	-- Building the avatar yields: the match may have ended, or another Mimic started, in the meantime
	if mimicToken ~= tok then
		model:Destroy()
		return
	end

	activeMimic = model
	activeRoot = root
	activeHum = hum
	activeState = "Stalk"

	local baseHipHeight = hum.HipHeight
	local spawnedAt = os.clock()
	local nextWhisperAt = spawnedAt + math.random(5, 11)
	local nextNoiseBumpAt = spawnedAt + 1.5
	local stareAccum: { [Player]: number } = {}

	-- Decide mode: Ghost-Trail replay if target has enough trail samples far enough away, else convincing player wander
	local mode = "Wander"
	local replayIndex = 1
	local trailSnapshot: { TrailSample } = {}
	local rawTrail = playerTrails[target]
	if rawTrail and #rawTrail >= 25 and not forcedSpawnPos then
		-- Copy older half of the trail (6-10s delayed ghost replay)
		local endIdx = math.max(1, #rawTrail - 20)
		local startIdx = math.max(1, endIdx - 50)
		for i = startIdx, endIdx do
			table.insert(trailSnapshot, rawTrail[i])
		end
		if #trailSnapshot >= 12 then
			local firstDist = (trailSnapshot[1].pos - tRoot.Position).Magnitude
			if firstDist >= 18 then
				mode = "GhostTrail"
				model:PivotTo(CFrame.new(trailSnapshot[1].pos))
			end
		end
	end

	-- Async waypoint pathing loop for convincing operator-like wandering & ghost-trail replay
	task.spawn(function()
		local wanderGoal: Vector3? = nil
		local wanderPathPts: { Vector3 } = {}
		local wanderWpIdx = 1
		local pauseUntil = 0
		local crouchUntil = 0
		local isSprintMode = false

		local function computeWanderPath(dest: Vector3)
			local path = PathfindingService:CreatePath({
				AgentRadius = 1.8,
				AgentHeight = 5.5,
				AgentCanJump = false,
				WaypointSpacing = 4,
			})
			local ok = pcall(function()
				path:ComputeAsync(root.Position, dest)
			end)
			if ok and path.Status == Enum.PathStatus.Success then
				local pts = path:GetWaypoints()
				table.clear(wanderPathPts)
				for i = 2, #pts do
					table.insert(wanderPathPts, pts[i].Position)
				end
				wanderWpIdx = 1
			else
				wanderPathPts = { dest }
				wanderWpIdx = 1
			end
		end

		while mimicToken == tok and model.Parent and root.Parent and hum.Parent and not revealInProgress do
			local now = os.clock()
			if (now - spawnedAt) >= Config.MimicMaxLifetime then
				break
			end

			-- 1) Lure whisper from copied player's position
			if now >= nextWhisperAt then
				nextWhisperAt = now + math.random(9, 16)
				fireAudioCue({
					key = ({ "MimicWhisperHelp", "MimicLureComeHere", "MimicLureWaitForMe" })[math.random(1, 3)],
					position = root.Position + Vector3.new(0, 1.8, 0),
					maxDist = 68,
					volume = 0.72,
					pitch = 0.94 + math.random() * 0.08,
				})
			end

			-- 2) Check reveal conditions (any alive non-hidden player < 8.5 studs OR staring for 2.4s within 28 studs)
			local revealVictim: Player? = nil
			for _, p in ipairs(Players:GetPlayers()) do
				if not isAttackable(p) then
					stareAccum[p] = 0
					continue
				end
				local pRoot = getPlayerRoot(p)
				if not pRoot then continue end
				local diff = root.Position - pRoot.Position
				local dist = diff.Magnitude

				-- Subtle Tell: Noise meter subtly jumps when near Mimic
				if dist <= 22 and now >= nextNoiseBumpAt then
					nextNoiseBumpAt = now + 2.6
					NoiseService.AddBurst(p, math.random(8, 14), pRoot.Position)
				end

				if dist <= Config.MimicRevealCloseDist then
					if hasLineOfSight(pRoot.Position + Vector3.new(0, 1.5, 0), root.Position + Vector3.new(0, 1.5, 0), { p.Character :: Instance, model }) then
						revealVictim = p
						break
					end
				elseif dist <= Config.MimicRevealStareDist then
					local flatLook = Vector3.new(pRoot.CFrame.LookVector.X, 0, pRoot.CFrame.LookVector.Z)
					local flatTo = Vector3.new(diff.X, 0, diff.Z)
					if flatLook.Magnitude > 0.01 and flatTo.Magnitude > 0.01 then
						local dot = flatLook.Unit:Dot(flatTo.Unit)
						if dot >= 0.86 and hasLineOfSight(pRoot.Position + Vector3.new(0, 1.5, 0), root.Position + Vector3.new(0, 1.5, 0), { p.Character :: Instance, model }) then
							stareAccum[p] = (stareAccum[p] or 0) + 0.14
							if stareAccum[p] >= Config.MimicRevealStareHoldSec then
								revealVictim = p
								break
							end
						else
							stareAccum[p] = math.max(0, (stareAccum[p] or 0) - 0.10)
						end
					end
				else
					stareAccum[p] = math.max(0, (stareAccum[p] or 0) - 0.14)
				end
			end

			if forceAutoReveal and (now - spawnedAt) >= 2.2 then
				revealVictim = target
			end

			if revealVictim then
				triggerRevealSequence(revealVictim, tok, tracks)
				return
			end

			-- 3) Locomotion: GhostTrail replay OR Player-like wandering
			local isCrouching = false
			local isSprinting = false

			if mode == "GhostTrail" and replayIndex <= #trailSnapshot then
				local sample = trailSnapshot[replayIndex]
				replayIndex += 1
				isCrouching = sample.crouch
				isSprinting = sample.sprint
				setMimicFlashlight(model, sample.flashlightOn)
				hum.WalkSpeed = if isCrouching then Config.CrouchSpeed elseif isSprinting then Config.SprintSpeed else Config.WalkSpeed
				hum.HipHeight = if isCrouching then math.max(0.5, baseHipHeight - 0.85) else baseHipHeight
				hum:MoveTo(sample.pos)
				if replayIndex > #trailSnapshot then
					mode = "Wander"
					pauseUntil = now + 1.4
				end
			else
				if now < pauseUntil then
					hum:MoveTo(root.Position)
					isCrouching = (now < crouchUntil)
					hum.HipHeight = if isCrouching then math.max(0.5, baseHipHeight - 0.85) else baseHipHeight
					-- Gently sweep facing like an operator scanning a hallway with a flashlight
					if math.random() < 0.25 then
						setMimicFlashlight(model, math.random() < 0.78)
					end
				else
					if not wanderGoal or wanderWpIdx > #wanderPathPts then
						-- Pick a doorway/waypoint or locker spot to walk toward like a player
						local dest: Vector3? = nil
						if #lockerPoints > 0 and math.random() < 0.35 then
							dest = lockerPoints[math.random(1, #lockerPoints)]
							crouchUntil = now + 4.5
						elseif #mapWaypoints > 0 then
							dest = mapWaypoints[math.random(1, #mapWaypoints)]
						end
						if dest then
							wanderGoal = dest
							isSprintMode = math.random() < 0.22
							setMimicFlashlight(model, math.random() < 0.82)
							computeWanderPath(dest)
						end
					end

					if wanderWpIdx <= #wanderPathPts then
						local wp = wanderPathPts[wanderWpIdx]
						local distXZ = Vector3.new(wp.X - root.Position.X, 0, wp.Z - root.Position.Z).Magnitude
						if distXZ <= 3.5 then
							wanderWpIdx += 1
							if wanderWpIdx > #wanderPathPts then
								-- Stop at door / locker for 1.5-3.2s like a real player checking corners
								pauseUntil = now + 1.5 + math.random() * 1.7
								wanderGoal = nil
							end
						else
							isCrouching = (now < crouchUntil)
							isSprinting = (not isCrouching) and isSprintMode
							hum.WalkSpeed = if isCrouching then Config.CrouchSpeed elseif isSprinting then Config.SprintSpeed else Config.WalkSpeed
							hum.HipHeight = if isCrouching then math.max(0.5, baseHipHeight - 0.85) else baseHipHeight
							hum:MoveTo(wp)
						end
					end
				end
			end

			local vel = root.AssemblyLinearVelocity
			local hSpeed = Vector3.new(vel.X, 0, vel.Z).Magnitude
			model:SetAttribute("MimicCrouching", isCrouching)
			model:SetAttribute("MimicSprinting", isSprinting)
			model:SetAttribute("MimicMoveSpeed", hSpeed)
			updateMimicTracks(tracks, hSpeed, isSprinting, isCrouching)

			task.wait(0.14)
		end

		if mimicToken == tok and not revealInProgress then
			MimicService.Despawn()
		end
	end)
end

function MimicService.Despawn()
	mimicToken += 1
	revealInProgress = false
	activeState = "Idle"
	activeTarget = nil
	if activeMimic then
		activeMimic:Destroy()
		activeMimic = nil
	end
	local activeEnts = workspace:FindFirstChild("ActiveEntities")
	if activeEnts then
		for _, child in ipairs(activeEnts:GetChildren()) do
			if child.Name == "TheMimic" then
				child:Destroy()
			end
		end
	end
	activeRoot = nil
	activeHum = nil
end

function MimicService.ForceSpawnForTest(target: Player, spawnPos: Vector3?, autoReveal: boolean?): boolean
	if not RunService:IsStudio() then return false end
	if target.Parent ~= Players then return false end
	runMimicInstance(target, spawnPos, autoReveal)
	return activeMimic ~= nil
end

function MimicService.ForceRevealForTest(victim: Player): boolean
	if not RunService:IsStudio() then return false end
	if not (activeMimic and activeMimic.Parent and activeHum) then return false end
	task.spawn(function()
		triggerRevealSequence(victim, mimicToken, {})
	end)
	return true
end

function MimicService.SpawnForMatch(mapFolder: Instance)
	MimicService.Despawn()
	matchToken += 1
	local mTok = matchToken
	currentAct = 1
	table.clear(mapWaypoints)
	table.clear(lockerPoints)
	table.clear(playerTrails)

	local wpFolder = mapFolder:FindFirstChild("Waypoints")
	if wpFolder then
		for _, wp in ipairs(wpFolder:GetChildren()) do
			if wp:IsA("BasePart") then
				table.insert(mapWaypoints, wp.Position)
			end
		end
	end

	local inter = mapFolder:FindFirstChild("Interactive")
	local hideSpots = if inter then inter:FindFirstChild("HideSpots") else nil
	if hideSpots then
		for _, locker in ipairs(hideSpots:GetChildren()) do
			local exitPt = locker:FindFirstChild("ExitPoint")
			if exitPt and exitPt:IsA("BasePart") then
				table.insert(lockerPoints, exitPt.Position + Vector3.new(0, 2, 0))
			end
		end
	end

	-- Act 2+ periodic Mimic director (strictly max 1 Mimic active at any time)
	task.spawn(function()
		local nextSpawnAt = os.clock() + math.random(Config.MimicIntervalMin, Config.MimicIntervalMax)
		while matchToken == mTok do
			task.wait(1.0)
			if currentAct < 2 then continue end
			-- currentAct keeps its last value after a match ends: never spawn in the lobby or a lift ride
			local st = Shared:GetAttribute("MatchState")
			if (st ~= "Act2" and st ~= "Act3") or Shared:GetAttribute("CutsceneActive") == true then continue end
			if activeMimic and activeMimic.Parent then
				nextSpawnAt = os.clock() + math.random(Config.MimicIntervalMin, Config.MimicIntervalMax)
				continue
			end
			if os.clock() >= nextSpawnAt then
				nextSpawnAt = os.clock() + math.random(Config.MimicIntervalMin, Config.MimicIntervalMax)
				local target = pickMimicTarget()
				if target then
					runMimicInstance(target, nil, false)
				end
			end
		end
	end)
end

function MimicService.Init()
	if recordLoopRunning then return end
	recordLoopRunning = true

	-- Server-side 10 Hz movement recorder for Ghost Trail replay
	task.spawn(function()
		local dt = Config.MimicRecordInterval or 0.10
		local maxSamples = Config.MimicRecordMaxSamples or 120
		while recordLoopRunning do
			task.wait(dt)
			local st = tostring(Shared:GetAttribute("MatchState") or "Lobby")
			if st ~= "Act1" and st ~= "Act2" and st ~= "Act3" then
				continue
			end
			for _, player in ipairs(Players:GetPlayers()) do
				if player:GetAttribute("Alive") ~= true or player:GetAttribute("InMatch") ~= true or player:GetAttribute("Hidden") == true then
					continue
				end
				local root = getPlayerRoot(player)
				if not root then continue end

				local trail = playerTrails[player]
				if not trail then
					trail = {}
					playerTrails[player] = trail
				end

				local vel = root.AssemblyLinearVelocity
				local speed = Vector3.new(vel.X, 0, vel.Z).Magnitude
				table.insert(trail, {
					pos = root.Position,
					lookDir = root.CFrame.LookVector,
					crouch = player:GetAttribute("Crouching") == true,
					sprint = player:GetAttribute("Sprinting") == true,
					flashlightOn = player:GetAttribute("FlashlightOn") == true,
					speed = speed,
				})
				if #trail > maxSamples then
					table.remove(trail, 1)
				end
			end
		end
	end)
end

return MimicService