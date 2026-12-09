--!strict
-- StarterPlayerScripts.RZ_Client.EchoClientController
-- Client-side procedural locomotion for TheEcho.RZ_Visual (Motor6D lean/bob/sway/facing/Chase head twitch)
-- and player Chase feedback (spotted stinger, looping chase drone with 3s fade-out, proximity heartbeat,
-- stride-synced 3D footsteps, sprint-chase FOV kick, proximity camera shake, red/desat ColorCorrection,
-- and pulsing crimson edge vignette; fully respects ReduceFlashing and ReducedMotionEnabled).

local GuiService = game:GetService("GuiService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))

local AudioController = require(script.Parent:WaitForChild("AudioController"))
local JumpscareController = require(script.Parent:WaitForChild("JumpscareController"))

local EchoClientController = {}

local localPlayer = Players.LocalPlayer

-- bone: torso | head | core | uarm | farm | thigh | shin ; side: "L" | "R" | ""
type VisualJointEntry = {
	part: BasePart,
	motor: Motor6D,
	restLocal: CFrame,
	bone: string,
	side: string,
}

-- Rig v3 joint pivots (HRP-local, studs). Overridden by RZ_Visual "J_<name>" attributes when present.
local DEFAULT_JOINTS: { [string]: Vector3 } = {
	Neck = Vector3.new(0, 4.65, -0.018),
	Pelvis = Vector3.new(0, 0.918, 0.018),
	ShoulderL = Vector3.new(1.036, 3.989, 0.018),
	ShoulderR = Vector3.new(-1.036, 3.989, 0.018),
	ElbowL = Vector3.new(1.321, 2.061, 0.125),
	ElbowR = Vector3.new(-1.321, 2.061, 0.125),
	HipL = Vector3.new(0.357, 0.918, 0.018),
	HipR = Vector3.new(-0.357, 0.918, 0.018),
	KneeL = Vector3.new(0.393, -1.296, -0.089),
	KneeR = Vector3.new(-0.393, -1.296, -0.089),
}
local joints: { [string]: Vector3 } = table.clone(DEFAULT_JOINTS)

-- Smoothed pose parameters (radians / studs), blended toward per-state targets every frame
local pose = {
	crouch = 0.15, lean = 0.12, headPitch = 0.1, headYaw = 0, headRoll = 0,
	armFwd = 0.05, armOut = 0.06, elbow = 0.25, armSwing = 0.3, gaitAmp = 0.35,
	lunge = 0, reachR = 0,
}
local gaitWeight = 0
local idleClock = 0
local idleJerkTimer = 3
local idleJerk = CFrame.new()
local idleJerkCurrent = CFrame.new()

local reduceFlashing = false
local renderBound = false
local RENDER_STEP_NAME = "RZ_EchoClientController"

-- Active Echo rig & locomotion state
local activeEcho: Model? = nil
local activeRoot: BasePart? = nil
local visualJoints: { VisualJointEntry } = {}
local echoAuraLight: PointLight? = nil
local echoAuraBaseBrightness = 2.0
local echoAuraBaseRange = 16.0
local echoConns: { RBXScriptConnection } = {}
local lastEchoState = "Patrol"
local lastSpottedStingerAt = -999

local prevRootPos: Vector3? = nil
local smoothSpeed = 0
local smoothVelDir = Vector3.new(0, 0, -1)
local visualYaw = 0
local visualYawInit = false
local currentLean = 0
local stridePhase = 0
local lastStepHalfCycle = 0

-- Chase twitch micro-noise state
local twitchTimer = 0
local twitchTarget = CFrame.new()
local twitchCurrent = CFrame.new()

-- Player chase feedback state
local BASE_FOV = 70
local currentFov = BASE_FOV
local chaseDroneLevel = 0
local currentThreat = 0
local footstepThumpShake = 0
local shakeClock = 0
local hbPulsePhase = 0

local chaseCC: ColorCorrectionEffect? = nil
local vignetteFrame: Frame? = nil
local vignetteEdges: { Frame } = {}

local function isReducedMotion(): boolean
	return reduceFlashing or GuiService.ReducedMotionEnabled
end

local function shortestAngleDiff(fromAngle: number, toAngle: number): number
	local diff = (toAngle - fromAngle + math.pi) % (math.pi * 2) - math.pi
	if diff < -math.pi then
		diff += math.pi * 2
	end
	return diff
end

local function isPlayerInActiveMatch(): boolean
	if localPlayer:GetAttribute("InMenu") == true then return false end
	if localPlayer:GetAttribute("Spectating") == true then return false end
	if localPlayer:GetAttribute("Alive") ~= true then return false end
	if localPlayer:GetAttribute("InMatch") ~= true then return false end
	local st = tostring(Shared:GetAttribute("MatchState") or "Lobby")
	return st == "Act1" or st == "Act2" or st == "Act3"
end

local function getLocalPlayerRoot(): BasePart?
	local char = localPlayer.Character
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
	if hrp and hrp:IsA("BasePart") then
		return hrp
	end
	return nil
end

local function ensureChaseColorCorrection(): ColorCorrectionEffect
	if chaseCC and chaseCC.Parent == Lighting then
		return chaseCC
	end
	local existing = Lighting:FindFirstChild("RZ_ChaseColorCorrection")
	if existing and existing:IsA("ColorCorrectionEffect") then
		chaseCC = existing
		return existing
	end
	local cc = Instance.new("ColorCorrectionEffect")
	cc.Name = "RZ_ChaseColorCorrection"
	cc.Brightness = 0
	cc.Contrast = 0
	cc.Saturation = 0
	cc.TintColor = Color3.new(1, 1, 1)
	cc.Enabled = false
	cc.Parent = Lighting
	chaseCC = cc
	return cc
end

local function setupVignetteEdges()
	table.clear(vignetteEdges)
	local playerGui = localPlayer:FindFirstChild("PlayerGui")
	local fxGui = if playerGui then playerGui:FindFirstChild("OverlayFxGui") else nil
	local vig = if fxGui then fxGui:FindFirstChild("ChaseVignette") else nil
	if not (vig and vig:IsA("Frame")) then return end
	vignetteFrame = vig
	vig.BackgroundTransparency = 1

	local edgeSpecs = {
		{ name = "EdgeTop", pos = UDim2.fromScale(0, 0), size = UDim2.fromScale(1, 0.28), rot = 90 },
		{ name = "EdgeBottom", pos = UDim2.fromScale(0, 0.72), size = UDim2.fromScale(1, 0.28), rot = 270 },
		{ name = "EdgeLeft", pos = UDim2.fromScale(0, 0), size = UDim2.fromScale(0.22, 1), rot = 0 },
		{ name = "EdgeRight", pos = UDim2.fromScale(0.78, 0), size = UDim2.fromScale(0.22, 1), rot = 180 },
	}

	for _, spec in ipairs(edgeSpecs) do
		local existing = vig:FindFirstChild(spec.name)
		local f: Frame
		if existing and existing:IsA("Frame") then
			f = existing
		else
			f = Instance.new("Frame")
			f.Name = spec.name
			f.Position = spec.pos
			f.Size = spec.size
			f.BorderSizePixel = 0
			f.BackgroundColor3 = Color3.fromRGB(168, 22, 20)
			f.BackgroundTransparency = 1
			f.Active = false
			f.Interactable = false
			f.ZIndex = 2
			f.Parent = vig

			local grad = Instance.new("UIGradient")
			grad.Rotation = spec.rot
			grad.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.0),
				NumberSequenceKeypoint.new(0.45, 0.55),
				NumberSequenceKeypoint.new(1, 1.0),
			})
			grad.Parent = f
		end
		table.insert(vignetteEdges, f)
	end
end

local function clearVisualEffectsImmediate()
	chaseDroneLevel = 0
	currentThreat = 0
	footstepThumpShake = 0
	AudioController.SetChaseDroneLevel(0)
	AudioController.UpdateHeartbeat(0, false)

	if chaseCC and chaseCC.Parent then
		chaseCC.Saturation = 0
		chaseCC.Contrast = 0
		chaseCC.Brightness = 0
		chaseCC.TintColor = Color3.new(1, 1, 1)
		chaseCC.Enabled = false
	end

	if vignetteFrame and vignetteFrame.Parent then
		vignetteFrame.BackgroundTransparency = 1
	end
	for _, f in ipairs(vignetteEdges) do
		if f.Parent then
			f.BackgroundTransparency = 1
		end
	end

	local cam = workspace.CurrentCamera
	if cam and not JumpscareController.IsFovPunchActive() then
		cam.FieldOfView = BASE_FOV
	end
	currentFov = BASE_FOV
end

local function detachEcho()
	for _, c in ipairs(echoConns) do
		c:Disconnect()
	end
	table.clear(echoConns)

	for _, entry in ipairs(visualJoints) do
		if entry.motor and entry.motor.Parent then
			entry.motor:Destroy()
		end
	end
	table.clear(visualJoints)

	activeEcho = nil
	activeRoot = nil
	echoAuraLight = nil
	prevRootPos = nil
	smoothSpeed = 0
	visualYawInit = false
	currentLean = 0
	stridePhase = 0
	lastStepHalfCycle = 0
	lastEchoState = "Patrol"
	twitchTarget = CFrame.new()
	twitchCurrent = CFrame.new()
end

local function triggerSpottedStinger(echoRoot: BasePart)
	if Config.EchoChaseEnabled ~= true then return end
	if not isPlayerInActiveMatch() then return end
	local pRoot = getLocalPlayerRoot()
	if not pRoot then return end
	local dist = (pRoot.Position - echoRoot.Position).Magnitude
	if dist > 90 then return end

	local now = os.clock()
	if (now - lastSpottedStingerAt) < 2.5 then return end
	lastSpottedStingerAt = now

	local reduced = isReducedMotion()
	AudioController.DuckAmbience(1.2, 0.35)
	AudioController.PlayKey("EchoScreech", 1.0, if reduced then 0.62 else 0.92)
	AudioController.PlayOneShot("StaticBurst", 1.12, if reduced then 0.42 else 0.68)
	AudioController.PlayOneShot("BassRumble", 0.78, if reduced then 0.45 else 0.65)
	if not reduced then
		footstepThumpShake = math.max(footstepThumpShake, 0.65)
	end
end

local function rigEchoVisual(echoModel: Model)
	detachEcho()
	local root = echoModel.PrimaryPart or echoModel:WaitForChild("HumanoidRootPart", 5)
	if not (root and root:IsA("BasePart")) then return end
	if not echoModel.Parent then return end

	activeEcho = echoModel
	activeRoot = root
	prevRootPos = root.Position
	lastEchoState = tostring(echoModel:GetAttribute("EchoState") or "Patrol")

	local visual = echoModel:FindFirstChild("RZ_Visual") or echoModel:WaitForChild("RZ_Visual", 5)
	if visual and echoModel.Parent then
		joints = table.clone(DEFAULT_JOINTS)
		for name in pairs(DEFAULT_JOINTS) do
			local v = visual:GetAttribute("J_" .. name)
			if typeof(v) == "Vector3" then
				joints[name] = v
			end
		end
		for _, desc in ipairs(visual:GetDescendants()) do
			if desc:IsA("BasePart") then
				local restLocal = root.CFrame:ToObjectSpace(desc.CFrame)
				for _, child in ipairs(desc:GetChildren()) do
					if child:IsA("WeldConstraint") then
						child.Enabled = false
					end
				end

				local existingMotor = desc:FindFirstChild("RZ_EchoAnimMotor")
				if existingMotor then
					existingMotor:Destroy()
				end

				local motor = Instance.new("Motor6D")
				motor.Name = "RZ_EchoAnimMotor"
				motor.Part0 = root
				motor.Part1 = desc
				motor.C0 = restLocal
				motor.C1 = CFrame.new()
				motor.Parent = desc

				-- Map mesh name -> bone (rig v3: echo_head, echo_uarmL, echo_farmR, echo_clawsL, echo_thighR, echo_shinL ...)
				local lowerName = string.lower(desc.Name)
				local lastChar = string.sub(desc.Name, -1)
				local side = if lastChar == "L" or lastChar == "R" then lastChar else ""
				local bone = "torso"
				if string.find(lowerName, "eye") or string.find(lowerName, "head") then
					bone = "head"
				elseif string.find(lowerName, "core") then
					bone = "core"
				elseif side ~= "" and string.find(lowerName, "uarm") then
					bone = "uarm"
				elseif side ~= "" and (string.find(lowerName, "farm") or string.find(lowerName, "claws")) then
					bone = "farm"
				elseif side ~= "" and string.find(lowerName, "thigh") then
					bone = "thigh"
				elseif side ~= "" and string.find(lowerName, "shin") then
					bone = "shin"
				elseif side ~= "" and string.find(lowerName, "arm") then
					bone = "uarm" -- legacy single-piece arm
				end

				table.insert(visualJoints, {
					part = desc,
					motor = motor,
					restLocal = restLocal,
					bone = bone,
					side = side,
				})
			elseif desc:IsA("PointLight") and desc.Name == "EchoAura" then
				echoAuraLight = desc
				echoAuraBaseBrightness = desc.Brightness
				echoAuraBaseRange = desc.Range
			end
		end
	end

	table.insert(echoConns, echoModel:GetAttributeChangedSignal("EchoState"):Connect(function()
		if activeEcho ~= echoModel then return end
		local newState = tostring(echoModel:GetAttribute("EchoState") or "Patrol")
		if newState == "Chase" and lastEchoState ~= "Chase" then
			if activeRoot and activeRoot.Parent then
				triggerSpottedStinger(activeRoot)
			end
		end
		lastEchoState = newState
	end))

	table.insert(echoConns, echoModel.AncestryChanged:Connect(function(_, newParent)
		if newParent == nil and activeEcho == echoModel then
			detachEcho()
			clearVisualEffectsImmediate()
		end
	end))
end

local function stepEchoVisualLocomotion(dt: number)
	if not (activeEcho and activeEcho.Parent and activeRoot and activeRoot.Parent) then
		return
	end

	local root = activeRoot
	local pos = root.Position
	local st = tostring(activeEcho:GetAttribute("EchoState") or "Patrol")
	local isChase = (st == "Chase")
	local isInvestigate = (st == "Investigate" or st == "LostTrack")
	local reduced = isReducedMotion()

	-- Compute smooth horizontal velocity from root position delta
	local instVel = Vector3.zero
	if prevRootPos then
		local delta = Vector3.new(pos.X - prevRootPos.X, 0, pos.Z - prevRootPos.Z)
		if delta.Magnitude < 12 and dt > 0.0001 then
			instVel = delta / dt
		end
	end
	prevRootPos = pos

	local velAlpha = 1 - math.exp(-12 * dt)
	local instSpeed = instVel.Magnitude
	smoothSpeed += (instSpeed - smoothSpeed) * velAlpha
	if instSpeed > 1.2 then
		smoothVelDir = smoothVelDir:Lerp(instVel.Unit, 1 - math.exp(-10 * dt))
		if smoothVelDir.Magnitude > 0.01 then
			smoothVelDir = smoothVelDir.Unit
		end
	end

	-- Smooth visual facing yaw offset relative to server root yaw
	local rootLook = root.CFrame.LookVector
	local rootYaw = math.atan2(-rootLook.X, -rootLook.Z)
	local targetYaw = rootYaw
	if smoothSpeed > 1.8 and smoothVelDir.Magnitude > 0.1 then
		targetYaw = math.atan2(-smoothVelDir.X, -smoothVelDir.Z)
	end
	if not visualYawInit then
		visualYaw = targetYaw
		visualYawInit = true
	else
		local diff = shortestAngleDiff(visualYaw, targetYaw)
		visualYaw += diff * (1 - math.exp(-10 * dt))
	end
	local relYaw = math.clamp(shortestAngleDiff(rootYaw, visualYaw), -math.rad(32), math.rad(32))

	-- ── Procedural gait (rig v3: thigh/shin/upper-arm/forearm/head bones) ─────────────
	local isCapture = (st == "Capture")
	local isLost = (st == "LostTrack")
	local speedNorm = math.clamp(smoothSpeed / 22, 0, 1)
	local moving = smoothSpeed > 1.2
	idleClock += dt

	-- Per-state pose targets
	local tCrouch, tLean, tHeadPitch, tHeadYaw, tHeadRoll = 0.15, 0.12, 0.08, 0, 0
	local tArmFwd, tArmOut, tElbow, tArmSwing, tLunge, tReachR = 0.05, 0.06, 0.25, 0.30, 0, 0
	if isCapture then
		tCrouch, tLean, tHeadPitch, tHeadRoll = 0.55, 0.55, -0.15, 0
		tArmFwd, tArmOut, tElbow, tArmSwing, tLunge = 1.45, 0.35, 0.1, 0, 0.9
	elseif isChase then
		tCrouch, tLean, tHeadPitch = 0.75, 0.5, 0.35
		tArmFwd, tArmOut, tElbow, tArmSwing = 0.85, 0.28, 0.35, 0.22
	elseif isInvestigate then
		tCrouch, tLean, tHeadPitch = 0.45, 0.3, 0.15
		tHeadYaw = math.sin(idleClock * (if isLost then 2.3 else 0.9)) * (if isLost then 0.75 else 0.55)
		tHeadRoll = 0.22 + math.sin(idleClock * 0.6) * 0.08
		tArmFwd, tArmOut, tElbow, tArmSwing, tReachR = 0.2, 0.1, 0.5, 0.2, 0.55
	elseif moving then
		-- stalking patrol walk: hunched, arms dangling loose
		tCrouch, tLean, tHeadPitch = 0.35, 0.22, 0.12
		tArmFwd, tArmOut, tElbow, tArmSwing = 0.1, 0.08, 0.3, 0.38
	else
		-- idle: slow breathing, drifting head, dangling arms
		tHeadYaw = math.sin(idleClock * 0.37) * 0.3
		tHeadRoll = math.sin(idleClock * 0.23) * 0.12
	end

	local poseAlpha = 1 - math.exp(-(if isCapture then 14 else 6) * dt)
	pose.crouch += (tCrouch - pose.crouch) * poseAlpha
	pose.lean += (tLean - pose.lean) * poseAlpha
	pose.headPitch += (tHeadPitch - pose.headPitch) * poseAlpha
	pose.headYaw += (tHeadYaw - pose.headYaw) * poseAlpha
	pose.headRoll += (tHeadRoll - pose.headRoll) * poseAlpha
	pose.armFwd += (tArmFwd - pose.armFwd) * poseAlpha
	pose.armOut += (tArmOut - pose.armOut) * poseAlpha
	pose.elbow += (tElbow - pose.elbow) * poseAlpha
	pose.armSwing += (tArmSwing - pose.armSwing) * poseAlpha
	pose.lunge += (tLunge - pose.lunge) * poseAlpha
	pose.reachR += (tReachR - pose.reachR) * poseAlpha
	currentLean = pose.lean

	-- Gait phase: advance so stride length roughly matches ground speed (minimises foot sliding)
	gaitWeight += ((if moving then 1 else 0) - gaitWeight) * (1 - math.exp(-8 * dt))
	local legLen = math.max(2, (joints.HipL - joints.KneeL).Magnitude * 2)
	local tGaitAmp = 0.32 + speedNorm * 0.38
	pose.gaitAmp += (tGaitAmp - pose.gaitAmp) * poseAlpha
	local cycleLen = math.max(2, 4 * legLen * math.sin(pose.gaitAmp) * 0.85)
	if moving then
		stridePhase += dt * (2 * math.pi * smoothSpeed / cycleLen)
	end
	local phi = stridePhase

	-- Pelvis motion: bob (2 per cycle), lateral sway, roll
	local breath = math.sin(idleClock * 1.35)
	local bobY = gaitWeight * (0.12 + speedNorm * 0.3) * (math.abs(math.cos(phi)) - 0.5)
		+ (1 - gaitWeight) * breath * 0.05
	local swayX = gaitWeight * math.sin(phi) * (0.08 + speedNorm * 0.12)
		+ (1 - gaitWeight) * math.cos(idleClock * 0.5) * 0.05
	local rollZ = gaitWeight * math.sin(phi) * math.rad(2 + speedNorm * 3.5)
		+ (1 - gaitWeight) * math.sin(idleClock * 0.5) * math.rad(1.2)
	local twist = gaitWeight * math.sin(phi) * math.rad(6 + speedNorm * 6)

	-- Footsteps on every foot plant (each half cycle)
	local halfCycle = math.floor(stridePhase / math.pi)
	if moving and smoothSpeed > 2.2 and halfCycle > lastStepHalfCycle then
		lastStepHalfCycle = halfCycle
		local stepVol = if isChase then 0.92 elseif isInvestigate then 0.72 else 0.58
		local stepPitch = (if isChase then 0.94 else 0.80) + math.random() * 0.14
		AudioController.Play3DOnPart("EchoFootstep", root, 12, 95, stepVol, stepPitch)

		if not reduced and isPlayerInActiveMatch() then
			local pRoot = getLocalPlayerRoot()
			if pRoot then
				local d = (pRoot.Position - pos).Magnitude
				if d < 36 then
					local thump = math.clamp(1 - (d / 36), 0, 1)
					footstepThumpShake = math.max(footstepThumpShake, thump * (if isChase then 0.75 else 0.35))
				end
			end
		end
	elseif not moving then
		lastStepHalfCycle = halfCycle
	end

	-- Head twitch: violent in Chase/Capture, subtle when investigating, rare jerks when idle
	twitchTimer -= dt
	if twitchTimer <= 0 then
		if isChase or isCapture then
			twitchTimer = 0.08 + math.random() * 0.18
			local mult = if reduced then 0.25 else 1.0
			local tPitch = (math.random() * 2 - 1) * math.rad(8) * mult
			local tYaw = (math.random() * 2 - 1) * math.rad(12) * mult
			local tRoll = (math.random() * 2 - 1) * math.rad(16) * mult
			twitchTarget = CFrame.Angles(tPitch, tYaw, tRoll)
		elseif isInvestigate then
			twitchTimer = 0.35 + math.random() * 0.45
			local mult = if reduced then 0.2 else 0.5
			twitchTarget = CFrame.Angles(0, (math.random() * 2 - 1) * math.rad(5) * mult, (math.random() * 2 - 1) * math.rad(7) * mult)
		else
			twitchTimer = 0.6
			twitchTarget = CFrame.new()
		end
	end
	local twitchBlend = if reduced then (1 - math.exp(-6 * dt)) else (1 - math.exp(-26 * dt))
	twitchCurrent = twitchCurrent:Lerp(twitchTarget, twitchBlend)

	idleJerkTimer -= dt
	if idleJerkTimer <= 0 then
		idleJerkTimer = 2.5 + math.random() * 4
		if not moving and not isChase and not reduced then
			idleJerk = CFrame.Angles((math.random() * 2 - 1) * 0.25, (math.random() * 2 - 1) * 0.5, (math.random() * 2 - 1) * 0.6)
		end
	end
	idleJerk = idleJerk:Lerp(CFrame.new(), 1 - math.exp(-2.2 * dt))
	idleJerkCurrent = idleJerkCurrent:Lerp(idleJerk, 1 - math.exp(-30 * dt))

	-- Bone chain (all CFrames in HRP space, rest pose -> animated pose)
	local function pivot(p: Vector3, r: CFrame): CFrame
		return CFrame.new(p) * r * CFrame.new(-p)
	end

	local base = CFrame.new(swayX, bobY - pose.crouch, -pose.lunge) * CFrame.Angles(0, relYaw, 0)
	local torsoCF = base * pivot(joints.Pelvis, CFrame.Angles(-pose.lean - breath * 0.025, twist, rollZ))
	local headCF = torsoCF
		* pivot(joints.Neck, CFrame.Angles(pose.lean * 0.75 + pose.headPitch, pose.headYaw, pose.headRoll)
			* twitchCurrent * idleJerkCurrent)
	local coreShake = if (isChase or isCapture) and not reduced
		then CFrame.new((math.random() * 2 - 1) * 0.025, (math.random() * 2 - 1) * 0.025, 0)
		else CFrame.new()

	-- Legs: crouch handled by symmetric thigh/knee flex so feet stay roughly under the hips
	local thighSeg = math.max(1, (joints.HipL - joints.KneeL).Magnitude)
	local crouchFlex = math.acos(math.clamp(1 - pose.crouch / (2 * thighSeg), -1, 1))
	local legCF: { [string]: CFrame } = {}
	local shinCF: { [string]: CFrame } = {}
	for _, s in ipairs({ "L", "R" }) do
		local hip = joints["Hip" .. s]
		local knee = joints["Knee" .. s]
		local phiS = phi + (if s == "L" then 0 else math.pi)
		local swingFwd = math.max(0, math.cos(phiS))
		local thighPitch = crouchFlex + gaitWeight * pose.gaitAmp * math.sin(phiS)
		local kneeBend = 2 * crouchFlex + gaitWeight * (0.25 + pose.gaitAmp * 1.3) * swingFwd
		local splay = (if hip.X >= 0 then 1 else -1) * math.rad(2.5)
		local thigh = base * pivot(hip, CFrame.Angles(thighPitch, 0, splay))
		legCF[s] = thigh
		shinCF[s] = thigh * pivot(knee, CFrame.Angles(-kneeBend, 0, 0))
	end

	-- Arms: hang against gravity (compensate torso lean), swing opposite to same-side leg
	local uarmCF: { [string]: CFrame } = {}
	local farmCF: { [string]: CFrame } = {}
	for _, s in ipairs({ "L", "R" }) do
		local sh = joints["Shoulder" .. s]
		local el = joints["Elbow" .. s]
		local outSign = if sh.X >= 0 then 1 else -1
		local phiS = phi + (if s == "L" then 0 else math.pi)
		local swing = -gaitWeight * pose.armSwing * math.sin(phiS)
			+ (1 - gaitWeight) * math.sin(idleClock * 0.9 + (if s == "L" then 0 else 1.7)) * 0.05
		local reach = if s == "R" then pose.reachR else 0
		local claw = if isChase and not reduced then math.sin(idleClock * 9 + (if s == "L" then 0 else 2)) * 0.12 else 0
		local upper = torsoCF * pivot(sh, CFrame.Angles(pose.lean + pose.armFwd + reach + swing, 0, outSign * pose.armOut))
		uarmCF[s] = upper
		farmCF[s] = upper * pivot(el, CFrame.Angles(pose.elbow + reach * 0.4 + claw + gaitWeight * 0.15 * math.max(0, -math.sin(phiS)), 0, 0))
	end

	for _, entry in ipairs(visualJoints) do
		if entry.motor.Parent then
			local bone = entry.bone
			local s = entry.side
			local cf: CFrame
			if bone == "head" then
				cf = headCF
			elseif bone == "core" then
				cf = torsoCF * coreShake
			elseif bone == "uarm" and uarmCF[s] then
				cf = uarmCF[s]
			elseif bone == "farm" and farmCF[s] then
				cf = farmCF[s]
			elseif bone == "thigh" and legCF[s] then
				cf = legCF[s]
			elseif bone == "shin" and shinCF[s] then
				cf = shinCF[s]
			else
				cf = torsoCF
			end
			entry.motor.C0 = cf * entry.restLocal
		end
	end

	-- Pulse EchoAura PointLight during Chase (steady when ReduceFlashing is enabled)
	if echoAuraLight and echoAuraLight.Parent then
		if isChase then
			if reduced then
				echoAuraLight.Brightness = echoAuraBaseBrightness * 1.25
				echoAuraLight.Range = echoAuraBaseRange * 1.15
			else
				local pulse = 0.5 + 0.5 * math.sin(os.clock() * 14)
				echoAuraLight.Brightness = echoAuraBaseBrightness * (1.1 + pulse * 0.75)
				echoAuraLight.Range = echoAuraBaseRange * (1.1 + pulse * 0.22)
			end
		else
			echoAuraLight.Brightness = echoAuraBaseBrightness
			echoAuraLight.Range = echoAuraBaseRange
		end
	end
end

local function stepChasePlayerFeedback(dt: number)
	if Config.EchoChaseEnabled ~= true then
		if chaseDroneLevel > 0 or currentThreat > 0 or footstepThumpShake > 0 or (chaseCC and chaseCC.Enabled) then
			clearVisualEffectsImmediate()
		end
		return
	end
	local inMatch = isPlayerInActiveMatch()
	local pRoot = if inMatch then getLocalPlayerRoot() else nil
	local echoPresent = (activeEcho ~= nil and activeEcho.Parent ~= nil and activeRoot ~= nil and activeRoot.Parent ~= nil)

	local dist = 999
	local echoState = "Patrol"
	local echoIntensity = 0
	if echoPresent and activeEcho and activeRoot and pRoot then
		dist = (pRoot.Position - activeRoot.Position).Magnitude
		echoState = tostring(activeEcho:GetAttribute("EchoState") or "Patrol")
		echoIntensity = tonumber(activeEcho:GetAttribute("ChaseIntensity")) or 0
	end

	local isChasing = inMatch and echoPresent and echoState == "Chase"
	local prox = if (inMatch and echoPresent) then math.clamp(1 - (dist / 60), 0, 1) else 0
	local closeProx = if (inMatch and echoPresent) then math.clamp(1 - (dist / 42), 0, 1) else 0
	local reduced = isReducedMotion()

	-- 1) Looping chase drone: fade IN on Chase, fade OUT over ~3.0s on LostTrack/Patrol
	if isChasing then
		local targetDrone = math.clamp(0.50 + prox * 0.50, 0.50, 1.0)
		chaseDroneLevel = math.min(1, chaseDroneLevel + (targetDrone - chaseDroneLevel) * math.min(1, dt * 3.5))
		if chaseDroneLevel < targetDrone then
			chaseDroneLevel = math.min(targetDrone, chaseDroneLevel + dt / 0.65)
		end
	elseif inMatch and echoPresent then
		-- Smooth ~3.0s fade out after LostTrack / Patrol
		chaseDroneLevel = math.max(0, chaseDroneLevel - dt / 3.0)
	else
		chaseDroneLevel = 0
	end
	AudioController.SetChaseDroneLevel(chaseDroneLevel, 1.0 + prox * 0.16)

	-- 2) Real-time distance-scaled Heartbeat SFX
	if inMatch and echoPresent then
		AudioController.UpdateHeartbeat(prox, isChasing)
	else
		AudioController.UpdateHeartbeat(0, false)
	end

	-- 3) Combined threat scalar (drives ColorCorrection, Vignette, Camera shake)
	local targetThreat = 0
	if inMatch and echoPresent then
		if isChasing then
			targetThreat = math.clamp(0.28 + closeProx * 0.72, 0, 1)
		elseif echoState == "Investigate" or echoState == "LostTrack" then
			targetThreat = math.clamp(closeProx * 0.62 + chaseDroneLevel * 0.25, 0, 0.85)
		else
			targetThreat = math.clamp(closeProx * 0.45 * math.max(0.5, echoIntensity), 0, 0.55)
		end
	end
	local threatRate = if targetThreat > currentThreat then 5.0 else 1.8
	currentThreat += (targetThreat - currentThreat) * (1 - math.exp(-threatRate * dt))
	if currentThreat < 0.005 then
		currentThreat = 0
	end

	-- Heartbeat-synced pulse phase for vignette
	local hbHz = 1.05 + prox * 1.35 + (if isChasing then 0.45 else 0)
	hbPulsePhase += dt * hbHz * math.pi * 2

	-- 4) Red/Desat ColorCorrection (dedicated RZ_ChaseColorCorrection so LightingProfiles is untouched)
	local cc = ensureChaseColorCorrection()
	if currentThreat > 0.01 then
		local tintScale = if reduced then 0.52 else 0.85
		local pulseBoost = if reduced then 0 else (0.5 + 0.5 * math.sin(hbPulsePhase)) * 0.08 * currentThreat
		cc.Enabled = true
		cc.Saturation = -0.44 * currentThreat
		cc.Contrast = 0.16 * currentThreat
		cc.Brightness = -0.03 * currentThreat
		cc.TintColor = Color3.new(1, 1, 1):Lerp(
			Color3.fromRGB(255, 162, 156),
			math.clamp(currentThreat * tintScale + pulseBoost, 0, 0.92)
		)
	else
		if cc.Enabled then
			cc.Saturation = 0
			cc.Contrast = 0
			cc.Brightness = 0
			cc.TintColor = Color3.new(1, 1, 1)
			cc.Enabled = false
		end
	end

	-- 5) Crimson Edge Vignette pulse (steady & softer under ReduceFlashing)
	if not vignetteFrame then
		setupVignetteEdges()
	end
	if #vignetteEdges > 0 then
		local pulseWave = if reduced then 0.35 else (0.5 + 0.5 * math.sin(hbPulsePhase))
		local maxEdgeAlpha = if reduced then 0.40 else 0.72
		local vigStrength = currentThreat * (0.68 + 0.32 * pulseWave) * maxEdgeAlpha
		local edgeTrans = math.clamp(1 - vigStrength, 0.24, 1)
		for _, f in ipairs(vignetteEdges) do
			if f.Parent then
				f.BackgroundTransparency = edgeTrans
			end
		end
		if vignetteFrame and vignetteFrame.Parent then
			-- Keep center wash very subtle so the corridor stays readable
			local centerWash = if currentThreat > 0.35 then (currentThreat - 0.35) * (if reduced then 0.12 else 0.22) else 0
			vignetteFrame.BackgroundTransparency = math.clamp(1 - centerWash, 0.84, 1)
		end
	end

	-- 6) Camera FOV kick (+7.5 while sprinting in Chase) + proximity camera shake
	local cam = workspace.CurrentCamera
	if cam and cam.CameraType == Enum.CameraType.Custom then
		local isSprinting = localPlayer:GetAttribute("Sprinting") == true
		if not isSprinting and pRoot then
			local pVel = pRoot.AssemblyLinearVelocity
			if Vector3.new(pVel.X, 0, pVel.Z).Magnitude > 15.5 then
				isSprinting = true
			end
		end

		local targetFov = BASE_FOV
		if inMatch and (isChasing or chaseDroneLevel > 0.25) then
			if isSprinting then
				targetFov = BASE_FOV + (if reduced then 2.5 else 7.5)
			else
				targetFov = BASE_FOV + (if reduced then 0 else 2.5)
			end
		end

		if not JumpscareController.IsFovPunchActive() then
			local fovLerp = 1 - math.exp(-(if targetFov > currentFov then 6.5 else 3.2) * dt)
			currentFov += (targetFov - currentFov) * fovLerp
			if math.abs(cam.FieldOfView - currentFov) > 0.02 then
				cam.FieldOfView = currentFov
			end
		end

		-- Subtle proximity camera shake + footstep thump (strictly 0 under ReduceFlashing / ReducedMotion)
		footstepThumpShake = math.max(0, footstepThumpShake - dt * 3.4)
		if not reduced and inMatch and (currentThreat > 0.08 or footstepThumpShake > 0.01) then
			shakeClock += dt
			local baseAmp = (closeProx * closeProx) * (if isChasing then 0.0095 else 0.004)
			local thumpAmp = footstepThumpShake * 0.0085
			local amp = baseAmp + thumpAmp
			if amp > 0.0004 then
				local rx = math.sin(shakeClock * 31.3) * amp
				local ry = math.cos(shakeClock * 27.7) * amp * 0.85
				local rz = math.sin(shakeClock * 19.1) * amp * 1.25
				cam.CFrame = cam.CFrame * CFrame.Angles(rx, ry, rz)
			end
		end
	end
end

local function watchActiveEntitiesFolder(folder: Instance)
	local existing = folder:FindFirstChild("TheEcho")
	if existing and existing:IsA("Model") then
		task.defer(function()
			if existing.Parent == folder then
				rigEchoVisual(existing)
			end
		end)
	end

	folder.ChildAdded:Connect(function(child)
		if child.Name == "TheEcho" and child:IsA("Model") then
			task.defer(function()
				if child.Parent == folder then
					rigEchoVisual(child)
				end
			end)
		end
	end)

	folder.ChildRemoved:Connect(function(child)
		if child == activeEcho or child.Name == "TheEcho" then
			detachEcho()
			clearVisualEffectsImmediate()
		end
	end)
end

function EchoClientController.SetReduceFlashing(val: boolean)
	reduceFlashing = val
end

function EchoClientController.ResetEffects()
	clearVisualEffectsImmediate()
end

function EchoClientController.Init()
	ensureChaseColorCorrection()
	task.defer(setupVignetteEdges)

	local activeEnts = workspace:FindFirstChild("ActiveEntities")
	if activeEnts then
		watchActiveEntitiesFolder(activeEnts)
	end
	workspace.ChildAdded:Connect(function(child)
		if child.Name == "ActiveEntities" then
			watchActiveEntitiesFolder(child)
		end
	end)

	Shared:GetAttributeChangedSignal("MatchState"):Connect(function()
		local st = tostring(Shared:GetAttribute("MatchState") or "Lobby")
		if st == "Lobby" or st == "Ending" or st == "Countdown" then
			clearVisualEffectsImmediate()
		end
	end)

	localPlayer:GetAttributeChangedSignal("Alive"):Connect(function()
		if localPlayer:GetAttribute("Alive") ~= true then
			clearVisualEffectsImmediate()
		end
	end)

	localPlayer:GetAttributeChangedSignal("InMenu"):Connect(function()
		if localPlayer:GetAttribute("InMenu") == true then
			clearVisualEffectsImmediate()
		end
	end)

	if not renderBound then
		renderBound = true
		RunService:BindToRenderStep(RENDER_STEP_NAME, Enum.RenderPriority.Camera.Value + 5, function(dt: number)
			local clampedDt = math.min(dt, 0.1)
			stepEchoVisualLocomotion(clampedDt)
			stepChasePlayerFeedback(clampedDt)
		end)
	end
end

return EchoClientController