--!strict
-- StarterPlayerScripts.RZ_Client.EchoClientController
-- Client-side Echo presence (damp charcoal PBR shading, controlled chest/face waveform glow + moody
-- teal anatomy spill, crown/shoulder rim separation, organic recessed dorsal spine shrouds, subtle
-- near-body motes, sound-triangulation head cock), procedural Motor6D locomotion, and balanced
-- proximity/chase dread feedback (spotted stinger, looping chase drone with 3s fade-out, proximity
-- heartbeat, stride-synced 3D footsteps, controlled ColorCorrection & corner vignette that never crushes
-- the upper-body silhouette; zero camera shake/sway/bob or FOV kicks; fully respects ReduceFlashing
-- and ReducedMotionEnabled).

local GuiService = game:GetService("GuiService")
local Lighting = game:GetService("Lighting")
local MaterialService = game:GetService("MaterialService")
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
	-- per-limb idle-act offsets (radians) + torso yaw, lateral weight shift, breathing amount
	armL = 0, armR = 0, elbL = 0, elbR = 0, legL = 0, legR = 0,
	torsoYaw = 0, sway = 0, breathAmt = 1,
}
local lastDigBeat = -1

-- Deterministic pseudo-random in [-1, 1] per integer slot, so every client picks the same jerk
local function slotNoise(slot: number, salt: number): number
	local x = math.sin(slot * 12.9898 + salt * 78.233) * 43758.5453
	return (x - math.floor(x)) * 2 - 1
end

type IdleTargets = {
	crouch: number?, lean: number?, headPitch: number?, headYaw: number?, headRoll: number?,
	armFwd: number?, armOut: number?, elbow: number?,
	armL: number, armR: number, elbL: number, elbR: number, legL: number, legR: number,
	torsoYaw: number, sway: number, breathAmt: number,
	bodyRate: number, headRate: number, dig: boolean,
}

-- Body language for the server-chosen dwell act. t = seconds since the act started.
-- room: 0 = blocked right in front (wall/prop), 1 = clear floor ahead (claw reach scales with it)
local function computeIdleAct(act: string, t: number, reduced: boolean, room: number): IdleTargets
	local o: IdleTargets = {
		armL = 0, armR = 0, elbL = 0, elbR = 0, legL = 0, legR = 0,
		torsoYaw = 0, sway = 0, breathAmt = 1, bodyRate = 6, headRate = 6, dig = false,
	}
	local snap = if reduced then 7 else 18

	if act == "Look" then
		-- freeze and listen, snap head one way, hold, snap the other way, dip
		local c = t % 4.4
		o.headRate = snap
		o.breathAmt = 0.35
		if c < 0.8 then
			o.headYaw, o.headPitch, o.headRoll = 0, 0.02, 0.1
		elseif c < 2.0 then
			o.headYaw, o.headRoll, o.torsoYaw = 1.5, 0.3, 0.38
			o.legR, o.sway = 0.12, 0.08
			o.elbL = 0.25 + 0.08 * math.sin(t * 15)
		elseif c < 2.35 then
			o.headYaw, o.headRoll = 0, 0
		elseif c < 3.6 then
			o.headYaw, o.headRoll, o.torsoYaw = -1.5, -0.34, -0.38
			o.legL, o.sway = 0.12, -0.08
			o.elbR = 0.25 + 0.08 * math.sin(t * 15)
		else
			o.headYaw, o.headPitch, o.headRoll = 0, 0.4, 0.45
		end
		-- fingers curl/uncurl the whole time
		o.armL += math.sin(t * 1.3) * 0.06
		o.armR += math.sin(t * 1.1 + 2) * 0.06
	elseif act == "Crouch" then
		-- sudden drop, claws scrape the floor, head jerks around, sometimes freezes to listen
		local c = t % 3.4
		local listening = c > 2.3 and c < 3.0
		-- with no room ahead the torso stays more upright and the claws tuck under the body
		o.crouch, o.lean = 1.35, 0.55 + 0.45 * room
		o.armFwd, o.armOut, o.elbow = -0.2 + 0.75 * room, 0.06 + 0.14 * room, 0.45 + 0.5 * (1 - room)
		o.bodyRate = if t < 0.35 then (if reduced then 8 else 16) else 6
		o.headRate = snap
		if listening then
			o.headPitch, o.headYaw, o.headRoll = -0.3, 0, 0.15
			o.breathAmt = 0
			o.armL, o.armR = 0.1, 0.1
		else
			local slot = math.floor(t / 0.55)
			o.headPitch = 0.4
			o.headYaw = slotNoise(slot, 1) * 0.6
			o.headRoll = slotNoise(slot, 2) * 0.35
			local amp = (if reduced then 0.16 else 0.3) * (0.4 + 0.6 * room)
			o.armL = math.sin(t * 6.5) * amp
			o.armR = math.sin(t * 6.5 + math.pi) * amp
			o.elbL = 0.35 * math.max(0, math.sin(t * 6.5 + 0.6))
			o.elbR = 0.35 * math.max(0, math.sin(t * 6.5 + math.pi + 0.6))
			o.sway = math.sin(t * 3.25) * 0.06
			o.legL = 0.1 * math.max(0, math.sin(t * 1.6))
			o.legR = 0.1 * math.max(0, -math.sin(t * 1.6))
			o.dig = t > 0.35
		end
	elseif act == "Fidget" then
		-- right claw raised near the face, twitching; left arm swings loose; foot taps
		local burst = math.sin(t * 1.3) > 0.1
		o.armR, o.elbR = 1.15, 1.45 + (if burst and not reduced then 0.2 * math.sin(t * 19) else 0)
		o.armL = 0.32 * math.sin(t * 1.7)
		o.elbL = 0.2 + 0.15 * math.sin(t * 1.7 + 1)
		o.headYaw = -0.35 + 0.12 * math.sin(t * 0.7)
		o.headRoll = 0.45 + 0.1 * math.sin(t * 0.9)
		o.headPitch = 0.18
		o.headRate = 8
		o.armOut = 0.06 + 0.08 * math.sin(t * 0.8)
		o.legL = if (t % 1.5) < 0.28 then 0.38 else 0
		o.sway = 0.1 * math.sin(t * 0.8)
		o.torsoYaw = -0.12
	elseif act == "Still" then
		-- unnaturally still, no breathing, head cocked; rare full-body jerk
		local c = t % 3.3
		o.breathAmt = 0
		o.headPitch, o.headRoll, o.headYaw = 0.22, 0.55, 0.1
		o.headRate = 3
		o.bodyRate = 3
		if c > 2.9 and c < 3.05 and not reduced then
			local slot = math.floor(t / 3.3)
			o.headYaw = slotNoise(slot, 3) * 0.8
			o.headRoll = -0.4
			o.armL, o.armR = 0.45, -0.3
			o.elbL, o.elbR = 0.6, 0.5
			o.headRate, o.bodyRate = 40, 30
		end
	end
	return o
end
local gaitWeight = 0
local idleClock = 0
local idleJerkTimer = 3
local idleJerk = CFrame.new()
local idleJerkCurrent = CFrame.new()

local reduceFlashing = false
local renderBound = false
local RENDER_STEP_NAME = "RZ_EchoClientController"

-- Palette constants (DESIGN.md: Ink #0B0C0D, Cyan #7FD6E8 sparingly, Danger #C8372D)
-- Controlled Neon emissive values keep zigzag waveform teeth sharp inside a tight halo (no white smudge)
local COL_CORE_CRISP_LO = Color3.fromRGB(116, 212, 224)
local COL_CORE_CRISP_HI = Color3.fromRGB(152, 234, 246)
local COL_CORE_CHASE_LO = Color3.fromRGB(220, 66, 60)
local COL_CORE_CHASE_HI = Color3.fromRGB(246, 108, 102)
local COL_CHEST_TEAL = Color3.fromRGB(78, 208, 224)
local COL_CHEST_TEAL_HI = Config.Colors.CyanZero -- #7FD6E8
local COL_AURA_TEAL = Color3.fromRGB(48, 162, 184)
local COL_FACE_GLOW_COLD = Color3.fromRGB(132, 224, 236)
local COL_FACE_GLOW_CHASE = Color3.fromRGB(235, 96, 92)
local COL_CROWN_RIM_COLD = Color3.fromRGB(142, 206, 222)
local COL_CROWN_RIM_CHASE = Color3.fromRGB(212, 68, 64)
local COL_BLIND_SCAR_SLATE = Color3.fromRGB(118, 148, 156)
local COL_DANGER_RED = Config.Colors.DangerRed -- #C8372D
local COL_CHASE_LIGHT = Color3.fromRGB(218, 54, 48)
local COL_CC_COLD_TINT = Color3.fromRGB(206, 222, 230)
local COL_CC_CHASE_TINT = Color3.fromRGB(255, 148, 142)
local COL_EDGE_COLD = Color3.fromRGB(14, 18, 22)
local COL_EDGE_ALERT = Color3.fromRGB(104, 22, 24)
local COL_EDGE_CHASE = Color3.fromRGB(168, 22, 22)

-- Damp charcoal / ash PBR tints (keeps Echo dark while unlocking room light, flashlight, and glow shading)
local COL_FLESH_HEAD_MV = Color3.fromRGB(152, 158, 168)
local COL_FLESH_BODY_MV = Color3.fromRGB(132, 138, 148)
local COL_FLESH_SHIN_MV = Color3.fromRGB(108, 114, 124)
local COL_FLESH_HEAD_RAW = Color3.fromRGB(92, 96, 104)
local COL_FLESH_BODY_RAW = Color3.fromRGB(76, 80, 88)
local COL_FLESH_SHIN_RAW = Color3.fromRGB(60, 64, 72)
local COL_CABLES_METAL = Color3.fromRGB(92, 102, 112)
local COL_CLAWS_CHITIN = Color3.fromRGB(76, 80, 88)

-- Pre-allocated ColorSequences (zero per-frame allocations)
local SEQ_MOTE_PATROL = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(165, 240, 250)),
	ColorSequenceKeypoint.new(0.45, Color3.fromRGB(64, 168, 186)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(12, 16, 18)),
})
local SEQ_MOTE_ALERT = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(215, 252, 255)),
	ColorSequenceKeypoint.new(0.5, COL_CHEST_TEAL_HI),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(12, 18, 22)),
})
local SEQ_MOTE_CHASE = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 128, 120)),
	ColorSequenceKeypoint.new(0.5, COL_DANGER_RED),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(14, 10, 12)),
})
local SEQ_WISP_COLD = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(6, 10, 12)),
	ColorSequenceKeypoint.new(0.6, Color3.fromRGB(18, 42, 48)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(5, 7, 9)),
})
local SEQ_WISP_CHASE = ColorSequence.new({
	ColorSequenceKeypoint.new(0, Color3.fromRGB(10, 6, 8)),
	ColorSequenceKeypoint.new(0.6, Color3.fromRGB(48, 14, 16)),
	ColorSequenceKeypoint.new(1, Color3.fromRGB(6, 5, 6)),
})

-- Active Echo rig & locomotion state
local activeEcho: Model? = nil
local activeRoot: BasePart? = nil
local visualJoints: { VisualJointEntry } = {}
local coreParts: { BasePart } = {}
local blindEyeParts: { BasePart } = {}
local visualFxInstances: { Instance } = {}
local echoAuraLight: PointLight? = nil
local echoAuraBaseBrightness = 1.15
local echoAuraBaseRange = 9.5
local echoChestAtt: Attachment? = nil
local echoChestLight: PointLight? = nil
local echoFaceLight: PointLight? = nil
local echoCrownAtt: Attachment? = nil
local echoCrownRimLight: PointLight? = nil
local echoMotesEmitter: ParticleEmitter? = nil
local echoWispEmitter: ParticleEmitter? = nil
local echoParticlesMode = ""
local coreBreathPhase = 0.25
local smoothHeardNoise = 0
local listenTargetYaw = 0
local listenHoldTimer = 0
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
local currentChaseBlend = 0
local footstepThumpShake = 0
local hbPulsePhase = 0

local chaseCC: ColorCorrectionEffect? = nil
local vignetteFrame: Frame? = nil
local radialVignetteImage: ImageLabel? = nil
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
	radialVignetteImage = nil
	local playerGui = localPlayer:FindFirstChild("PlayerGui")
	local fxGui = if playerGui then playerGui:FindFirstChild("OverlayFxGui") else nil
	local vig = if fxGui then fxGui:FindFirstChild("ChaseVignette") else nil
	if not (vig and vig:IsA("Frame")) then return end
	vignetteFrame = vig
	vig.BackgroundTransparency = 1

	-- Organic radial tunnel-vision vignette using existing RZ_UI_Vignette texture
	local existingRadial = vig:FindFirstChild("RZ_RadialDreadVignette")
	if existingRadial and existingRadial:IsA("ImageLabel") then
		radialVignetteImage = existingRadial
	else
		local rad = Instance.new("ImageLabel")
		rad.Name = "RZ_RadialDreadVignette"
		rad.Size = UDim2.fromScale(1, 1)
		rad.Position = UDim2.fromScale(0, 0)
		rad.BackgroundTransparency = 1
		rad.BorderSizePixel = 0
		rad.Image = Config.UiTextures.Vignette
		rad.ScaleType = Enum.ScaleType.Stretch
		rad.ImageColor3 = Color3.new(1, 1, 1)
		rad.ImageTransparency = 1
		rad.Active = false
		rad.Interactable = false
		rad.ZIndex = 1
		rad.Parent = vig
		radialVignetteImage = rad
	end

	local edgeSpecs = {
		{ name = "EdgeTop", pos = UDim2.fromScale(0, 0), size = UDim2.fromScale(1, 0.18), rot = 90 },
		{ name = "EdgeBottom", pos = UDim2.fromScale(0, 0.80), size = UDim2.fromScale(1, 0.20), rot = 270 },
		{ name = "EdgeLeft", pos = UDim2.fromScale(0, 0), size = UDim2.fromScale(0.16, 1), rot = 0 },
		{ name = "EdgeRight", pos = UDim2.fromScale(0.84, 0), size = UDim2.fromScale(0.16, 1), rot = 180 },
	}

	for _, spec in ipairs(edgeSpecs) do
		local existing = vig:FindFirstChild(spec.name)
		local f: Frame
		if existing and existing:IsA("Frame") then
			f = existing
			f.Position = spec.pos
			f.Size = spec.size
		else
			f = Instance.new("Frame")
			f.Name = spec.name
			f.Position = spec.pos
			f.Size = spec.size
			f.BorderSizePixel = 0
			f.BackgroundColor3 = COL_EDGE_CHASE
			f.BackgroundTransparency = 1
			f.Active = false
			f.Interactable = false
			f.ZIndex = 2
			f.Parent = vig

			local grad = Instance.new("UIGradient")
			grad.Rotation = spec.rot
			grad.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.0),
				NumberSequenceKeypoint.new(0.42, 0.52),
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
	currentChaseBlend = 0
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
	if radialVignetteImage and radialVignetteImage.Parent then
		radialVignetteImage.ImageTransparency = 1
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
	table.clear(coreParts)
	table.clear(blindEyeParts)

	for _, inst in ipairs(visualFxInstances) do
		if inst.Parent then
			inst:Destroy()
		end
	end
	table.clear(visualFxInstances)

	activeEcho = nil
	activeRoot = nil
	echoAuraLight = nil
	echoChestAtt = nil
	echoChestLight = nil
	echoFaceLight = nil
	echoCrownAtt = nil
	echoCrownRimLight = nil
	echoMotesEmitter = nil
	echoWispEmitter = nil
	echoParticlesMode = ""
	smoothHeardNoise = 0
	listenTargetYaw = 0
	listenHoldTimer = 0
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
end

-- Client-side PBR shading pass on Echo visual meshes: replaces flat vantablack with dark damp
-- charcoal / metallic cable / wet chitin roughness contrast so flashlight, chest glow, and rim light sculpt volume.
local function applyEchoPartShading(part: BasePart, lowerName: string, bone: string, hasEchoFlesh: boolean)
	if bone == "core" or string.find(lowerName, "eye") then
		return
	end
	if string.find(lowerName, "cable") then
		part.Material = Enum.Material.Metal
		part.MaterialVariant = ""
		part.Color = COL_CABLES_METAL
	elseif string.find(lowerName, "claw") then
		part.Material = Enum.Material.SmoothPlastic
		part.MaterialVariant = ""
		part.Color = COL_CLAWS_CHITIN
	elseif bone == "head" then
		part.Material = Enum.Material.Slate
		if hasEchoFlesh then
			part.MaterialVariant = "RZ_EchoFlesh"
			part.Color = COL_FLESH_HEAD_MV
		else
			part.MaterialVariant = ""
			part.Color = COL_FLESH_HEAD_RAW
		end
	elseif bone == "shin" then
		part.Material = Enum.Material.Slate
		if hasEchoFlesh then
			part.MaterialVariant = "RZ_EchoFlesh"
			part.Color = COL_FLESH_SHIN_MV
		else
			part.MaterialVariant = ""
			part.Color = COL_FLESH_SHIN_RAW
		end
	else
		part.Material = Enum.Material.Slate
		if hasEchoFlesh then
			part.MaterialVariant = "RZ_EchoFlesh"
			part.Color = COL_FLESH_BODY_MV
		else
			part.MaterialVariant = ""
			part.Color = COL_FLESH_BODY_RAW
		end
	end
end

-- Irregular dark damp-flesh dorsal shrouds along the back of echo_core (+Z) so the 8 evenly spaced
-- circular spine nodes read as recessed, asymmetrical organic anatomy instead of debug joint dots.
local SPINE_SHROUD_SPECS = {
	{ frac = 0.06, x = -0.02, zOff = -0.05, size = Vector3.new(0.46, 0.56, 0.36), rx = 12, ry = -8, rz = 6 },
	{ frac = 0.22, x = 0.05, zOff = -0.14, size = Vector3.new(0.36, 0.34, 0.26), rx = -16, ry = 14, rz = -9 },
	{ frac = 0.40, x = -0.03, zOff = -0.06, size = Vector3.new(0.48, 0.60, 0.38), rx = 14, ry = 10, rz = -7 },
	{ frac = 0.58, x = -0.05, zOff = -0.15, size = Vector3.new(0.34, 0.32, 0.25), rx = -12, ry = -16, rz = 11 },
	{ frac = 0.76, x = 0.02, zOff = -0.06, size = Vector3.new(0.44, 0.54, 0.36), rx = 16, ry = -10, rz = -5 },
	{ frac = 0.92, x = 0.04, zOff = -0.14, size = Vector3.new(0.36, 0.36, 0.26), rx = -18, ry = 12, rz = 8 },
}

local function createSpineShrouds(visual: Instance, root: BasePart, corePart: BasePart, hasEchoFlesh: boolean)
	-- Measure exact back (+Z) and vertical extent of echo_core in root local space
	local relCF = root.CFrame:ToObjectSpace(corePart.CFrame)
	local half = corePart.Size * 0.5
	local rY = math.abs(relCF.RightVector.Y) * half.X + math.abs(relCF.UpVector.Y) * half.Y + math.abs(relCF.LookVector.Y) * half.Z
	local rZ = math.abs(relCF.RightVector.Z) * half.X + math.abs(relCF.UpVector.Z) * half.Y + math.abs(relCF.LookVector.Z) * half.Z
	local coreBackZ = math.clamp(relCF.Position.Z + rZ, 0.38, 1.05)
	local coreMinY = math.clamp(relCF.Position.Y - rY, 1.15, 2.15)
	local coreMaxY = math.clamp(relCF.Position.Y + rY, 3.65, 4.55)
	local spanY = math.max(1.4, coreMaxY - coreMinY)

	for i, sp in ipairs(SPINE_SHROUD_SPECS) do
		local name = "RZ_EchoSpineShroud_" .. tostring(i)
		local old = visual:FindFirstChild(name)
		if old then
			old:Destroy()
		end
		local y = coreMinY + spanY * sp.frac
		local restLocal = CFrame.new(sp.x, y, coreBackZ + sp.zOff)
			* CFrame.Angles(math.rad(sp.rx), math.rad(sp.ry), math.rad(sp.rz))

		local p = Instance.new("Part")
		p.Name = name
		p.Shape = Enum.PartType.Ball
		p.Size = sp.size
		p.Anchored = false
		p.Massless = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.Material = Enum.Material.Slate
		if hasEchoFlesh then
			p.MaterialVariant = "RZ_EchoFlesh"
			p.Color = COL_FLESH_BODY_MV
		else
			p.MaterialVariant = ""
			p.Color = COL_FLESH_BODY_RAW
		end
		p.CFrame = root.CFrame * restLocal
		p.Parent = visual

		local motor = Instance.new("Motor6D")
		motor.Name = "RZ_EchoAnimMotor"
		motor.Part0 = root
		motor.Part1 = p
		motor.C0 = restLocal
		motor.C1 = CFrame.new()
		motor.Parent = p

		table.insert(visualJoints, {
			part = p,
			motor = motor,
			restLocal = restLocal,
			bone = "torso",
			side = "",
		})
		table.insert(visualFxInstances, p)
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

	local hasEchoFlesh = MaterialService:FindFirstChild("RZ_EchoFlesh", true) ~= nil
	local visual = echoModel:FindFirstChild("RZ_Visual") or echoModel:WaitForChild("RZ_Visual", 5)
	local headPart: BasePart? = nil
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
				if string.sub(desc.Name, 1, 18) == "RZ_EchoSpineShroud" then
					desc:Destroy()
					continue
				end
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
				if string.find(lowerName, "eye") then
					bone = "head"
					table.insert(blindEyeParts, desc)
				elseif string.find(lowerName, "head") then
					bone = "head"
					if not headPart then
						headPart = desc
					end
				elseif string.find(lowerName, "core") then
					bone = "core"
					table.insert(coreParts, desc)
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

				applyEchoPartShading(desc, lowerName, bone, hasEchoFlesh)

				table.insert(visualJoints, {
					part = desc,
					motor = motor,
					restLocal = restLocal,
					bone = bone,
					side = side,
				})
			elseif desc:IsA("PointLight") and desc.Name == "EchoAura" then
				echoAuraLight = desc
				echoAuraBaseBrightness = math.clamp(desc.Brightness, 1.0, 1.35)
				echoAuraBaseRange = math.clamp(desc.Range, 8.5, 11.0)
			end
		end

		-- Recessed organic dorsal spine plates to break up the uniform circular back dots
		if coreParts[1] then
			createSpineShrouds(visual, root, coreParts[1], hasEchoFlesh)
		end

		-- Fallback chest aura light if template lacked EchoAura
		if not echoAuraLight then
			local coreHost: BasePart = coreParts[1] or root
			local coreLight = Instance.new("PointLight")
			coreLight.Name = "RZ_EchoCoreLight"
			coreLight.Color = COL_AURA_TEAL
			coreLight.Brightness = 1.15
			coreLight.Range = 9.5
			coreLight.Shadows = false
			coreLight.Parent = coreHost
			echoAuraLight = coreLight
			echoAuraBaseBrightness = 1.15
			echoAuraBaseRange = 9.5
			table.insert(visualFxInstances, coreLight)
		end
	end

	-- 1) Chest waveform anatomy spill (-Z = front): lights rib spikes, sternum, inner arms, neck cables, underside of jaw
	local oldChestAtt = root:FindFirstChild("RZ_EchoChestAtt")
	if oldChestAtt then
		oldChestAtt:Destroy()
	end
	local chestAtt = Instance.new("Attachment")
	chestAtt.Name = "RZ_EchoChestAtt"
	chestAtt.Position = Vector3.new(0, 2.95, -1.25)
	chestAtt.Parent = root
	echoChestAtt = chestAtt
	table.insert(visualFxInstances, chestAtt)

	local chestLight = Instance.new("PointLight")
	chestLight.Name = "RZ_EchoChestLight"
	chestLight.Color = COL_CHEST_TEAL
	chestLight.Brightness = 2.0
	chestLight.Range = 11.0
	chestLight.Shadows = false
	chestLight.Parent = chestAtt
	echoChestLight = chestLight
	table.insert(visualFxInstances, chestLight)

	-- 2) Tight face-waveform glow (Range 4.2): illuminates chin, cheekbones, brow overhang, and upper neck cables
	local faceHost: BasePart = headPart or root
	local oldFaceAtt = faceHost:FindFirstChild("RZ_EchoFaceLightAtt")
	if oldFaceAtt then
		oldFaceAtt:Destroy()
	end
	local oldSkullAtt = faceHost:FindFirstChild("RZ_EchoSkullRimAtt")
	if oldSkullAtt then
		oldSkullAtt:Destroy()
	end
	local faceAtt = Instance.new("Attachment")
	faceAtt.Name = "RZ_EchoFaceLightAtt"
	local desiredFaceWorld = root.CFrame:PointToWorldSpace(joints.Neck + Vector3.new(0, 1.05, -1.25))
	faceAtt.Position = faceHost.CFrame:PointToObjectSpace(desiredFaceWorld)
	faceAtt.Parent = faceHost
	table.insert(visualFxInstances, faceAtt)

	local faceLight = Instance.new("PointLight")
	faceLight.Name = "RZ_EchoFaceLight"
	faceLight.Color = COL_FACE_GLOW_COLD
	faceLight.Brightness = 1.45
	faceLight.Range = 4.2
	faceLight.Shadows = false
	faceLight.Parent = faceAtt
	echoFaceLight = faceLight
	table.insert(visualFxInstances, faceLight)

	-- 3) Upper-dorsal crown/shoulder rim light (+Z = behind): separates skull & shoulders from dark ceiling
	local oldCrownAtt = root:FindFirstChild("RZ_EchoCrownRimAtt")
	if oldCrownAtt then
		oldCrownAtt:Destroy()
	end
	local crownAtt = Instance.new("Attachment")
	crownAtt.Name = "RZ_EchoCrownRimAtt"
	crownAtt.Position = Vector3.new(0.45, 6.2, 1.35)
	crownAtt.Parent = root
	echoCrownAtt = crownAtt
	table.insert(visualFxInstances, crownAtt)

	local crownRim = Instance.new("PointLight")
	crownRim.Name = "RZ_EchoCrownRim"
	crownRim.Color = COL_CROWN_RIM_COLD
	crownRim.Brightness = 1.45
	crownRim.Range = 8.5
	crownRim.Shadows = false
	crownRim.Parent = crownAtt
	echoCrownRimLight = crownRim
	table.insert(visualFxInstances, crownRim)

	-- 4) Organic near-body acoustic motes (tiny pale-teal specks drifting off chest core; never rings/outlines)
	local oldMotesAtt = root:FindFirstChild("RZ_EchoMotesAtt")
	if oldMotesAtt then
		oldMotesAtt:Destroy()
	end
	local motesAtt = Instance.new("Attachment")
	motesAtt.Name = "RZ_EchoMotesAtt"
	motesAtt.Position = Vector3.new(0, 2.8, -0.4)
	motesAtt.Parent = root
	table.insert(visualFxInstances, motesAtt)

	local motes = Instance.new("ParticleEmitter")
	motes.Name = "RZ_EchoCoreMotes"
	motes.Color = SEQ_MOTE_PATROL
	motes.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.03),
		NumberSequenceKeypoint.new(0.45, 0.07),
		NumberSequenceKeypoint.new(1, 0),
	})
	motes.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.2, 0.34),
		NumberSequenceKeypoint.new(0.75, 0.60),
		NumberSequenceKeypoint.new(1, 1),
	})
	motes.Lifetime = NumberRange.new(1.0, 2.0)
	motes.Speed = NumberRange.new(0.22, 0.78)
	motes.SpreadAngle = Vector2.new(180, 180)
	motes.Drag = 2.0
	motes.LightEmission = 0.60
	motes.LightInfluence = 0.40
	motes.Rate = 7
	motes.Enabled = false
	motes.Parent = motesAtt
	echoMotesEmitter = motes
	table.insert(visualFxInstances, motes)

	-- 5) Ultra-subtle lower-back shadow vapor (kept low & faint so it never obscures the upper-body silhouette)
	local oldWispAtt = root:FindFirstChild("RZ_EchoWispAtt")
	if oldWispAtt then
		oldWispAtt:Destroy()
	end
	local wispAtt = Instance.new("Attachment")
	wispAtt.Name = "RZ_EchoWispAtt"
	wispAtt.Position = Vector3.new(0, 1.6, 0.35)
	wispAtt.Parent = root
	table.insert(visualFxInstances, wispAtt)

	local wisp = Instance.new("ParticleEmitter")
	wisp.Name = "RZ_EchoVoidWisp"
	wisp.Color = SEQ_WISP_COLD
	wisp.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1.1),
		NumberSequenceKeypoint.new(0.5, 1.75),
		NumberSequenceKeypoint.new(1, 2.1),
	})
	wisp.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.28, 0.90),
		NumberSequenceKeypoint.new(0.72, 0.92),
		NumberSequenceKeypoint.new(1, 1),
	})
	wisp.Lifetime = NumberRange.new(1.5, 2.5)
	wisp.Speed = NumberRange.new(0.10, 0.36)
	wisp.SpreadAngle = Vector2.new(180, 180)
	wisp.RotSpeed = NumberRange.new(-16, 16)
	wisp.Drag = 1.5
	wisp.LightEmission = 0
	wisp.LightInfluence = 0.45
	wisp.Rate = 3
	wisp.Enabled = false
	wisp.Parent = wispAtt
	echoWispEmitter = wisp
	echoParticlesMode = "patrol"
	table.insert(visualFxInstances, wisp)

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

-- Clearance in front of / beside the Echo, sampled a few times a second while it crouches
local crouchRoom = 1
local crouchRoomAt = 0
local roomParams = OverlapParams.new()
roomParams.FilterType = Enum.RaycastFilterType.Exclude
roomParams.RespectCanCollide = false
local floorParams = RaycastParams.new()
floorParams.FilterType = Enum.RaycastFilterType.Exclude

-- Box slices ahead of the Echo where the claws land; the nearest slice holding a visible part sets the room.
-- Catches thin props (railings, pipes, cabinets) that single rays slip past.
local ROOM_SLICES = { 1.4, 2.4, 3.4 } -- slice centres, studs ahead of the root
local function sampleCrouchRoom(root: BasePart, act: string): number
	if act ~= "Crouch" then
		crouchRoom = 1
		return 1
	end
	local now = os.clock()
	if now - crouchRoomAt < 0.25 then
		return crouchRoom
	end
	crouchRoomAt = now
	local ignore: { Instance } = { activeEcho :: Instance }
	for _, p in ipairs(Players:GetPlayers()) do
		if p.Character then
			table.insert(ignore, p.Character)
		end
	end
	roomParams.FilterDescendantsInstances = ignore
	floorParams.FilterDescendantsInstances = ignore

	local cf = root.CFrame
	local floorHit = workspace:Raycast(cf.Position, Vector3.new(0, -8, 0), floorParams)
	local floorY = if floorHit then floorHit.Position.Y else cf.Position.Y - 3
	local bottom = floorY + 0.35 -- ignore the floor itself
	local top = cf.Position.Y + 1.2
	local height = math.max(0.5, top - bottom)
	local midY = (top + bottom) * 0.5 - cf.Position.Y

	local blockedAt = #ROOM_SLICES + 1
	for i, z in ipairs(ROOM_SLICES) do
		local boxCf = cf * CFrame.new(0, midY, -z)
		local parts = workspace:GetPartBoundsInBox(boxCf, Vector3.new(4.6, height, 1.0), roomParams)
		local hit = false
		for _, part in ipairs(parts) do
			if part.Transparency < 0.95 and not part:IsA("Terrain") then
				hit = true
				break
			end
		end
		if hit then
			blockedAt = i
			break
		end
	end
	crouchRoom = (blockedAt - 1) / #ROOM_SLICES
	return crouchRoom
end

-- Sample the loudest audible player within EchoHearRadius (zero allocations, max 6 players)
local function sampleHeardNoise(echoPos: Vector3): (number, Vector3?)
	local maxNoise = 0
	local bestPos: Vector3? = nil
	local hearRadius = Config.EchoHearRadius or 80
	local noiseMax = math.max(1, Config.NoiseMax or 100)

	for _, p in ipairs(Players:GetPlayers()) do
		if p:GetAttribute("Alive") == true and p:GetAttribute("Hidden") ~= true then
			local n = tonumber(p:GetAttribute("Noise")) or 0
			if n >= 6 then
				local char = p.Character
				local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
				if hrp and hrp:IsA("BasePart") then
					local d = (hrp.Position - echoPos).Magnitude
					if d <= hearRadius then
						local distWeight = math.clamp(1 - (d / hearRadius) * 0.65, 0.35, 1)
						local weighted = (n / noiseMax) * distWeight
						if weighted > maxNoise then
							maxNoise = weighted
							bestPos = hrp.Position
						end
					end
				end
			end
		end
	end

	return math.clamp(maxNoise, 0, 1), bestPos
end

local function updateEchoPresence(
	dt: number,
	root: BasePart,
	st: string,
	sightStage: number,
	heardNoise: number,
	reduced: boolean
)
	local pos = root.Position
	local viewerPos: Vector3? = nil
	local pRoot = getLocalPlayerRoot()
	if pRoot then
		viewerPos = pRoot.Position
	else
		local cam = workspace.CurrentCamera
		if cam then
			viewerPos = cam.CFrame.Position
		end
	end
	local viewerDist = if viewerPos then (viewerPos - pos).Magnitude else 24

	local isChase = (st == "Chase")
	local isCapture = (st == "Capture")
	local isInvestigate = (st == "Investigate" or st == "LostTrack")
	local isHostile = isChase or isCapture or sightStage >= 2
	local isAlert = isInvestigate or heardNoise > 0.14 or sightStage == 1

	local period = if reduced then 4.8
		elseif isChase or isCapture then 1.15
		elseif isInvestigate then 1.9
		else 3.4
	coreBreathPhase = (coreBreathPhase + dt / period) % 1
	local pulseWave = if reduced then 0.45 else (0.5 + 0.5 * math.sin(coreBreathPhase * math.pi * 2))
	local noiseFlare = math.clamp(heardNoise * 1.15, 0, 1)

	-- 1) Chest/spine Neon emissive: controlled cyan-teal so zigzag teeth stay sharp inside a tight halo
	local coreColor: Color3
	if isHostile then
		local t = if reduced then 0.5 else (0.25 + 0.75 * pulseWave)
		coreColor = COL_CORE_CHASE_LO:Lerp(COL_CORE_CHASE_HI, t)
	else
		local hot = math.clamp(0.25 + pulseWave * 0.35 + noiseFlare * 0.50 + (if isInvestigate then 0.25 else 0), 0, 1)
		coreColor = COL_CORE_CRISP_LO:Lerp(COL_CORE_CRISP_HI, hot)
	end
	for _, part in ipairs(coreParts) do
		if part.Parent then
			part.Color = coreColor
		end
	end

	-- 2) Chest waveform anatomy spill: lights rib spikes, sternum, inner arms, neck cables, underside of jaw
	local lightsVisible = viewerDist < 74
	if echoChestAtt and echoChestAtt.Parent then
		echoChestAtt.Position = Vector3.new(0, 2.95 - pose.crouch * 0.85, -1.25 - pose.lean * 0.65)
	end
	if echoChestLight and echoChestLight.Parent then
		echoChestLight.Enabled = lightsVisible
		if lightsVisible then
			if isHostile then
				echoChestLight.Color = COL_CHASE_LIGHT
				echoChestLight.Brightness = if reduced then 2.85 else (2.70 + pulseWave * 0.65)
				echoChestLight.Range = 13.5
			else
				local alertBoost = noiseFlare * 0.75 + (if isInvestigate then 0.30 else 0)
				local breath = if reduced then 0.05 else (pulseWave * 0.28 - 0.10)
				echoChestLight.Color = COL_CHEST_TEAL:Lerp(COL_CHEST_TEAL_HI, math.clamp(noiseFlare * 0.70, 0, 1))
				echoChestLight.Brightness = 2.0 + alertBoost + breath
				echoChestLight.Range = 11.0 + noiseFlare * 1.8 + (if isInvestigate then 0.8 else 0)
			end
		end
	end

	-- 3) Core / recessed dorsal spine EchoAura light: restrained deep teal so spine reads as recessed anatomy
	if echoAuraLight and echoAuraLight.Parent then
		echoAuraLight.Enabled = lightsVisible
		if lightsVisible then
			local baseB = math.clamp(echoAuraBaseBrightness, 1.0, 1.35)
			local baseR = math.clamp(echoAuraBaseRange, 8.5, 11.0)
			if isHostile then
				echoAuraLight.Color = COL_DANGER_RED
				echoAuraLight.Brightness = if reduced then (baseB * 1.55) else (baseB * (1.45 + pulseWave * 0.45))
				echoAuraLight.Range = baseR + 2.5
			else
				local breath = if reduced then 0.04 else (pulseWave * 0.18 - 0.06)
				echoAuraLight.Color = COL_AURA_TEAL:Lerp(COL_CHEST_TEAL_HI, math.clamp(noiseFlare * 0.55, 0, 1))
				echoAuraLight.Brightness = baseB + noiseFlare * 0.55 + (if isInvestigate then 0.20 else 0) + breath
				echoAuraLight.Range = baseR + noiseFlare * 1.4
			end
		end
	end

	-- 4) Tight face-waveform glow (Range 4.2): visibly illuminates chin, jaw, cheekbones, and upper neck cables
	if echoFaceLight and echoFaceLight.Parent then
		local faceOn = viewerDist < 68
		echoFaceLight.Enabled = faceOn
		if faceOn then
			if isHostile then
				echoFaceLight.Color = COL_FACE_GLOW_CHASE
				echoFaceLight.Brightness = if reduced then 2.05 else (1.95 + pulseWave * 0.40)
				echoFaceLight.Range = 4.8
			else
				local breath = if reduced then 0.0 else (pulseWave * 0.18 - 0.06)
				echoFaceLight.Color = COL_FACE_GLOW_COLD
				echoFaceLight.Brightness = 1.45 + noiseFlare * 0.45 + (if isInvestigate then 0.20 else 0) + breath
				echoFaceLight.Range = 4.2 + noiseFlare * 0.4
			end
		end
	end

	-- 5) Upper-dorsal crown/shoulder rim light (+Z behind skull): separates skull & shoulders from dark ceiling
	if echoCrownAtt and echoCrownAtt.Parent then
		echoCrownAtt.Position = Vector3.new(0.45, 6.2 - pose.crouch * 0.85, 1.35)
	end
	if echoCrownRimLight and echoCrownRimLight.Parent then
		local rimOn = viewerDist < 72
		echoCrownRimLight.Enabled = rimOn
		if rimOn then
			if isHostile then
				echoCrownRimLight.Color = COL_CROWN_RIM_CHASE
				echoCrownRimLight.Brightness = if reduced then 2.05 else (1.95 + pulseWave * 0.45)
				echoCrownRimLight.Range = 10.0
			else
				local breath = if reduced then 0.0 else (pulseWave * 0.16 - 0.06)
				echoCrownRimLight.Color = COL_CROWN_RIM_COLD
				echoCrownRimLight.Brightness = 1.45 + noiseFlare * 0.40 + (if isInvestigate then 0.22 else 0) + breath
				echoCrownRimLight.Range = 8.5 + noiseFlare * 1.2
			end
		end
	end

	-- Act 1 blind face scar catch: matte Slate (never glowing eyes), lifted so face glow reads the slit cleanly
	if sightStage <= 0 then
		for _, eyePart in ipairs(blindEyeParts) do
			if eyePart.Parent and eyePart.Material ~= Enum.Material.Neon then
				eyePart.Color = COL_BLIND_SCAR_SLATE
			end
		end
	end

	-- 6) Organic near-body acoustic motes & faint lower-back shadow vapor (zero geometric rings or outlines)
	local particlesOn = viewerDist < 66
	local mode = if isHostile then "chase" elseif isAlert then "alert" else "patrol"
	local modeChanged = (mode ~= echoParticlesMode)
	if modeChanged then
		echoParticlesMode = mode
	end

	if echoMotesEmitter and echoMotesEmitter.Parent then
		echoMotesEmitter.Enabled = particlesOn
		if particlesOn then
			if modeChanged then
				if mode == "chase" then
					echoMotesEmitter.Color = SEQ_MOTE_CHASE
				elseif mode == "alert" then
					echoMotesEmitter.Color = SEQ_MOTE_ALERT
				else
					echoMotesEmitter.Color = SEQ_MOTE_PATROL
				end
			end
			local baseRate = if isHostile then 24 elseif isAlert then 16 else 7
			echoMotesEmitter.Rate = if reduced then math.max(3, math.floor(baseRate * 0.45)) else baseRate
		end
	end

	if echoWispEmitter and echoWispEmitter.Parent then
		echoWispEmitter.Enabled = particlesOn
		if particlesOn then
			if modeChanged then
				echoWispEmitter.Color = if mode == "chase" then SEQ_WISP_CHASE else SEQ_WISP_COLD
			end
			local wispRate = if isHostile or isAlert then 5 else 3
			echoWispEmitter.Rate = if reduced then 1 else wispRate
		end
	end
end

local function stepEchoVisualLocomotion(dt: number)
	if not (activeEcho and activeEcho.Parent and activeRoot and activeRoot.Parent) then
		return
	end

	local root = activeRoot
	local pos = root.Position
	local st = tostring(activeEcho:GetAttribute("EchoState") or "Patrol")
	local sightStage = tonumber(activeEcho:GetAttribute("EchoSightStage")) or 0
	local isChase = (st == "Chase")
	local isInvestigate = (st == "Investigate" or st == "LostTrack")
	local reduced = isReducedMotion()

	-- Sample audible player noise for visual core flare & subtle blind-hunter head cock
	local rawHeardNoise, heardPos = sampleHeardNoise(pos)
	local noiseBlendRate = if rawHeardNoise > smoothHeardNoise then 9.0 else 2.6
	smoothHeardNoise += (rawHeardNoise - smoothHeardNoise) * (1 - math.exp(-noiseBlendRate * dt))
	if smoothHeardNoise < 0.005 then
		smoothHeardNoise = 0
	end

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

	-- Sound-triangulation bearing when a nearby player makes noise
	if heardPos and rawHeardNoise >= 0.08 then
		local localDir = root.CFrame:VectorToObjectSpace(heardPos - pos)
		if (localDir.X * localDir.X + localDir.Z * localDir.Z) > 0.25 then
			listenTargetYaw = math.clamp(math.atan2(-localDir.X, -localDir.Z), -math.rad(65), math.rad(65))
			listenHoldTimer = 1.1
		end
	else
		listenHoldTimer = math.max(0, listenHoldTimer - dt)
	end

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

	-- Server-chosen dwell act (Look / Crouch / Fidget / Still) while standing in Patrol
	local idleAct = tostring(activeEcho:GetAttribute("IdleAct") or "")
	local act: IdleTargets? = nil
	if idleAct ~= "" and st == "Patrol" and smoothSpeed < 3 then
		local startedAt = tonumber(activeEcho:GetAttribute("IdleActAt")) or workspace:GetServerTimeNow()
		local actT = math.max(0, workspace:GetServerTimeNow() - startedAt)
		local a = computeIdleAct(idleAct, actT, reduced, sampleCrouchRoom(root, idleAct))
		act = a
		tCrouch = a.crouch or tCrouch
		tLean = a.lean or tLean
		tHeadPitch = a.headPitch or tHeadPitch
		tHeadYaw = a.headYaw or tHeadYaw
		tHeadRoll = a.headRoll or tHeadRoll
		tArmFwd = a.armFwd or tArmFwd
		tArmOut = a.armOut or tArmOut
		tElbow = a.elbow or tElbow

		-- claw scrape sound on each dig stroke
		local beat = math.floor(actT * 6.5 / math.pi)
		if a.dig and beat ~= lastDigBeat then
			lastDigBeat = beat
			AudioController.Play3DOnPart("EchoFootstep", root, 6, 40, 0.22, 1.5 + math.random() * 0.3)
		end
	end

	-- Blind hunter acoustic head cock toward nearby player noise
	local listeningToSound = (listenHoldTimer > 0) and not isChase and not isCapture
	if listeningToSound then
		local soundTension = math.clamp(math.max(smoothHeardNoise, (listenHoldTimer / 1.1) * 0.5), 0, 1)
		local earTilt = (if listenTargetYaw >= 0 then 1 else -1) * 0.26 + 0.08
		tHeadYaw = tHeadYaw + (listenTargetYaw - tHeadYaw) * soundTension
		tHeadRoll = tHeadRoll + (earTilt - tHeadRoll) * soundTension
	end

	local bodyRate = if isCapture then 14 elseif act then act.bodyRate else 6
	local headRate = if listeningToSound then (if reduced then 8 else 15) elseif act then act.headRate else bodyRate
	local poseAlpha = 1 - math.exp(-bodyRate * dt)
	local headAlpha = 1 - math.exp(-headRate * dt)
	local limbAlpha = 1 - math.exp(-(if act then math.max(bodyRate, 9) else 6) * dt)
	local poseAny = pose :: any
	local function blendLimb(key: string, target: number)
		poseAny[key] += (target - poseAny[key]) * limbAlpha
	end
	blendLimb("armL", if act then act.armL else 0)
	blendLimb("armR", if act then act.armR else 0)
	blendLimb("elbL", if act then act.elbL else 0)
	blendLimb("elbR", if act then act.elbR else 0)
	blendLimb("legL", if act then act.legL else 0)
	blendLimb("legR", if act then act.legR else 0)
	blendLimb("torsoYaw", if act then act.torsoYaw else 0)
	blendLimb("sway", if act then act.sway else 0)
	pose.breathAmt += ((if act then act.breathAmt else 1) - pose.breathAmt) * poseAlpha
	pose.crouch += (tCrouch - pose.crouch) * poseAlpha
	pose.lean += (tLean - pose.lean) * poseAlpha
	pose.headPitch += (tHeadPitch - pose.headPitch) * headAlpha
	pose.headYaw += (tHeadYaw - pose.headYaw) * headAlpha
	pose.headRoll += (tHeadRoll - pose.headRoll) * headAlpha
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
	local breath = math.sin(idleClock * 1.35) * pose.breathAmt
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

	local base = CFrame.new(swayX + pose.sway, bobY - pose.crouch, -pose.lunge) * CFrame.Angles(0, relYaw, 0)
	local torsoCF = base * pivot(joints.Pelvis, CFrame.Angles(-pose.lean - breath * 0.025, twist + pose.torsoYaw, rollZ - pose.sway * 0.6))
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
		local lift = if s == "L" then pose.legL else pose.legR
		local thighPitch = crouchFlex + gaitWeight * pose.gaitAmp * math.sin(phiS) + lift
		local kneeBend = 2 * crouchFlex + gaitWeight * (0.25 + pose.gaitAmp * 1.3) * swingFwd + lift * 1.7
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
		local extraArm = if s == "L" then pose.armL else pose.armR
		local extraElb = if s == "L" then pose.elbL else pose.elbR
		local upper = torsoCF * pivot(sh, CFrame.Angles(pose.lean + pose.armFwd + reach + swing + extraArm, 0, outSign * pose.armOut))
		uarmCF[s] = upper
		farmCF[s] = upper * pivot(el, CFrame.Angles(pose.elbow + extraElb + reach * 0.4 + claw + gaitWeight * 0.15 * math.max(0, -math.sin(phiS)), 0, 0))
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

	-- Update white-hot chest core, moody teal rib/wall spill, tight skull rim, and organic near-body particles
	updateEchoPresence(dt, root, st, sightStage, smoothHeardNoise, reduced)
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

	local isChasing = inMatch and echoPresent and (echoState == "Chase" or echoState == "Capture")
	local isInvestigating = inMatch and echoPresent and (echoState == "Investigate" or echoState == "LostTrack")
	local prox = if (inMatch and echoPresent) then math.clamp(1 - (dist / 60), 0, 1) else 0
	local closeProx = if (inMatch and echoPresent) then math.clamp(1 - (dist / 44), 0, 1) else 0
	local localNoiseNorm = math.clamp((tonumber(localPlayer:GetAttribute("Noise")) or 0) / math.max(1, Config.NoiseMax or 100), 0, 1)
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

	-- 3) Combined dread scalar + chase-color blend (preserves close-range upper-body readability; zero camera motion)
	local targetThreat = 0
	local targetChaseBlend = 0
	if inMatch and echoPresent then
		if isChasing then
			targetThreat = math.clamp(0.45 + closeProx * 0.55, 0, 1)
			targetChaseBlend = 1
		elseif isInvestigating then
			targetThreat = math.clamp(closeProx * 0.68 + chaseDroneLevel * 0.25 + localNoiseNorm * 0.14, 0, 0.85)
			targetChaseBlend = math.clamp(0.28 + chaseDroneLevel * 0.5, 0, 0.78)
		else
			local proximityCurve = math.pow(closeProx, 1.2)
			targetThreat = math.clamp(proximityCurve * (0.52 + localNoiseNorm * 0.20) + echoIntensity * 0.15, 0, 0.62)
			targetChaseBlend = math.clamp(chaseDroneLevel * 0.65 + localNoiseNorm * closeProx * 0.20, 0, 0.36)
		end
	end

	local threatRate = if targetThreat > currentThreat then 5.2 else 1.8
	currentThreat += (targetThreat - currentThreat) * (1 - math.exp(-threatRate * dt))
	if currentThreat < 0.005 then
		currentThreat = 0
	end

	local blendRate = if targetChaseBlend > currentChaseBlend then 4.5 else 1.6
	currentChaseBlend += (targetChaseBlend - currentChaseBlend) * (1 - math.exp(-blendRate * dt))

	-- Heartbeat-synced pulse phase for vignette & tint (flat under ReduceFlashing)
	local hbHz = 1.05 + prox * 1.35 + (if isChasing then 0.50 else 0)
	hbPulsePhase += dt * hbHz * math.pi * 2

	-- 4) Balanced dread ColorCorrection: subtle cold mood in Patrol (never crushes head/shoulders) -> crimson panic in Chase
	local cc = ensureChaseColorCorrection()
	if currentThreat > 0.01 then
		local tintScale = if reduced then 0.46 else (0.55 + 0.28 * currentChaseBlend)
		local pulseBoost = if reduced then 0 else (0.5 + 0.5 * math.sin(hbPulsePhase)) * (0.02 + 0.06 * currentChaseBlend) * currentThreat
		local targetTint = COL_CC_COLD_TINT:Lerp(COL_CC_CHASE_TINT, currentChaseBlend)
		cc.Enabled = true
		cc.Saturation = -(0.24 + 0.22 * currentChaseBlend) * currentThreat
		cc.Contrast = (0.10 + 0.10 * currentChaseBlend) * currentThreat
		cc.Brightness = -(0.015 + 0.022 * currentChaseBlend) * currentThreat
		cc.TintColor = Color3.new(1, 1, 1):Lerp(
			targetTint,
			math.clamp(currentThreat * tintScale + pulseBoost, 0, 0.88)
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

	-- 5) Layered Corner Vignette: light enough in Patrol that looming upper-body silhouette survives at 9 studs
	if not vignetteFrame then
		setupVignetteEdges()
	end
	if #vignetteEdges > 0 or radialVignetteImage then
		local pulseWave = if reduced then 0.35 else (0.5 + 0.5 * math.sin(hbPulsePhase))

		if radialVignetteImage and radialVignetteImage.Parent then
			local maxRadAlpha = if reduced then 0.36 else (0.32 + 0.38 * currentChaseBlend)
			local radPulse = if reduced then 0.92 else (0.88 + 0.12 * pulseWave)
			local radAlpha = currentThreat * maxRadAlpha * radPulse
			radialVignetteImage.ImageTransparency = math.clamp(1 - radAlpha, 0.28, 1)
		end

		local edgeColor: Color3
		if currentChaseBlend < 0.45 then
			edgeColor = COL_EDGE_COLD:Lerp(COL_EDGE_ALERT, currentChaseBlend / 0.45)
		else
			edgeColor = COL_EDGE_ALERT:Lerp(COL_EDGE_CHASE, (currentChaseBlend - 0.45) / 0.55)
		end

		local maxEdgeAlpha = if reduced then 0.32 else (0.16 + 0.48 * currentChaseBlend)
		local vigStrength = currentThreat * (0.74 + 0.26 * pulseWave) * maxEdgeAlpha
		local edgeTrans = math.clamp(1 - vigStrength, 0.32, 1)
		for _, f in ipairs(vignetteEdges) do
			if f.Parent then
				f.BackgroundColor3 = edgeColor
				f.BackgroundTransparency = edgeTrans
			end
		end

		if vignetteFrame and vignetteFrame.Parent then
			local centerWash = if currentThreat > 0.48 and currentChaseBlend > 0.45
				then (currentThreat - 0.48) * currentChaseBlend * (if reduced then 0.08 else 0.14)
				else 0
			vignetteFrame.BackgroundTransparency = math.clamp(1 - centerWash, 0.88, 1)
		end
	end

	-- 6) Comfort mode: zero camera shake, zero sway, zero head bob, zero FOV kick
	footstepThumpShake = 0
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