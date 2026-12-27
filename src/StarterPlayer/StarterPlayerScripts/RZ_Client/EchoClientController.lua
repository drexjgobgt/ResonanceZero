--!strict
-- StarterPlayerScripts.RZ_Client.EchoClientController
-- Client-side Echo presence (warm-desaturated desiccated RZ_EchoFlesh with damp sinew/claw specular,
-- brooding dark crown, recessed translucent face slit & chest organ glow with local cyan rib bounce,
-- silhouette backlight for long-range corridor separation + high 3/4 directional rim light, tucked
-- organic dorsal spine shrouds & sinewy neck core, coiled asymmetric listening posture with shoulders
-- forward, bent elbows and raised claws + procedural Motor6D locomotion), and balanced proximity/chase
-- dread feedback (spotted stinger, looping chase drone with 3s fade-out, proximity heartbeat, stride-synced
-- 3D footsteps, controlled ColorCorrection & corner vignette; zero camera shake/sway/bob or FOV kicks;
-- fully respects ReduceFlashing and ReducedMotionEnabled).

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

-- bone: torso | head | core | uarm | farm | thigh | shin (v4 adds jaw | pelvis | claws | foot) ; side: "L" | "R" | ""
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
	-- Rig v4 (organic body) only; template attributes override these
	Jaw = Vector3.new(0, 3.28, -0.84),
	WristL = Vector3.new(1.36, -1.59, -0.04),
	WristR = Vector3.new(-1.38, -1.90, -0.06),
	AnkleL = Vector3.new(0.42, -4.28, 0.02),
	AnkleR = Vector3.new(-0.42, -4.28, 0.02),
}
local joints: { [string]: Vector3 } = table.clone(DEFAULT_JOINTS)

-- Rig v4: 16 textured organic meshes (RZ_Visual attribute RigVersion >= 4) with extra jaw, pelvis, wrist and ankle
-- bones and planted-foot leg IK. Rig v3 keeps its original code path.
local organicRig = false
local ORGANIC_DROP = 1.16 -- the v4 chest and head sit this much lower than on v3 (studs)
-- Light multipliers for the pale wet v4 skin; an RZ_Visual attribute "L_<name>" overrides one
local ORGANIC_LIGHT_DEFAULT: { [string]: number } = { Chest = 0.35, Aura = 0.35, Face = 1.3, Crown = 1.3, Back = 0.8 }
-- Rig v4 runtime state (one table: the chunk is close to Luau's local limit)
type FootLock = { planted: boolean, pos: Vector3, cF: number, cS: number, eF: number, eS: number, u0: number?, t: number?, r: number }
local function newFoot(): FootLock
	return { planted = false, pos = Vector3.zero, cF = 0, cS = 0, eF = 0, eS = 0, u0 = nil, t = nil, r = 0 }
end
local v4 = {
	scale = 1, soleY = -4.30, -- visual size (feet stay on the floor) and floor height in HRP space
	shrug = 0.12, shrugTarget = 0.12, duck = 0, duckTarget = 0, ceilAt = 0, headTop = 4,
	ceilParams = RaycastParams.new(),
	foot = { L = newFoot(), R = newFoot() },
	-- hunting by ear: snap to a bearing, then hold dead still until the next correction
	sacT = 0, sacYaw = 0, sacRoll = 0, sacPitch = 0, sacHand = 0, sacBearing = 0,
	rest = setmetatable({}, { __mode = "k" }) :: any, -- rest pose per rigged part
	embers = {} :: { BasePart }, ember = 0, headPos = Vector3.new(0, 4, -0.8),
	acc = 0, presAcc = 0, fbAcc = 0, noiseAt = 0, noise = 0, noisePos = nil :: Vector3?,
	prey = nil :: Vector3?, aim = 0, look = 0, -- chase and capture: chest and head turn at the prey
	drive = 0, grab = 0, wideL = 0, wideR = 0, hipRoll = 0, kneeL = 0, kneeR = 0, ikL = 0, ikR = 0, -- weight, stride and reach blends
	shades = {} :: { BasePart },
	craneUp = 0.62, shift = 0, flat = 0, -- head carried up (chase) or low (hunched); slow weight shift; exact planted feet (0 in a chase)
	crane = 0, clear = 99, probe = false, wall = { L = 0, R = 0 }, arm = {}, -- head carried ahead of the chest; free height; reach blocked by walls
	handLight = nil :: PointLight?, footLight = nil :: PointLight?, handPos = Vector3.new(0, 2, -2),
	wallParams = RaycastParams.new(), room = 1, roomGoal = 1, -- free space ahead, 0 to 1
} :: any
v4.wallParams.FilterType = Enum.RaycastFilterType.Exclude
v4.wallParams.RespectCanCollide = true
v4.ceilParams.FilterType = Enum.RaycastFilterType.Exclude
v4.ceilParams.RespectCanCollide = true

-- Skin tint per part: one tone for forearm and hand, big pale masses a little darker. Not lower than this: the wet map keeps
-- its highlight whatever the tint is, so dark skin under the same highlight reads as chrome
v4.skin = {
	echo_torso = Color3.fromRGB(146, 130, 122), echo_pelvis = Color3.fromRGB(122, 108, 102),
	echo_thigh = Color3.fromRGB(136, 121, 114), echo_shin = Color3.fromRGB(150, 133, 125), echo_foot = Color3.fromRGB(170, 151, 142),
	echo_uarm = Color3.fromRGB(146, 130, 122), echo_farm = Color3.fromRGB(158, 140, 132), echo_claws = Color3.fromRGB(164, 146, 137),
	echo_head = Color3.fromRGB(176, 157, 148), echo_jaw = Color3.fromRGB(152, 134, 126),
} :: { [string]: Color3 }

-- Bent knee: slide thigh and shin into each other, so the flat end of the thigh never shows.
-- Hip and ankle stay exactly where they are; only the knee moves. Returns the new thigh and shin
function v4.tuck(thigh: CFrame, shin: CFrame, hip: Vector3, knee: Vector3, ankle: Vector3): (CFrame, CFrame)
	local from, to, k0 = thigh * hip, shin * ankle, thigh * knee
	local a, b, d = (k0 - from).Magnitude, (to - k0).Magnitude, (to - from).Magnitude
	local dir = (to - from) / math.max(d, 0.001)
	local pole = (k0 - from) - dir * (k0 - from):Dot(dir)
	if d < 0.1 or pole.Magnitude < 0.02 then
		return thigh, shin -- straight leg: nothing is open
	end
	local rim, lo, hi = 0.075 * v4.scale, 0, 0.070 * v4.scale -- more than this and both joint domes stick out
	for _ = 1, 10 do
		local e = (lo + hi) * 0.5
		local x, y = a - e, b - e
		local bend = math.pi - math.acos(math.clamp((x * x + y * y - d * d) / (2 * x * y), -1, 1))
		if rim * math.tan(math.min(bend, 2.8) * 0.5) > e then
			lo = e
		else
			hi = e
		end
	end
	local x, y = a - lo, b - lo
	local along = (x * x - y * y + d * d) / (2 * d)
	local k = from + dir * along + pole.Unit * math.sqrt(math.max(0, x * x - along * along))
	return CFrame.new(from) * CFrame.fromRotationBetweenVectors(k0 - from, k - from) * CFrame.new(-from) * thigh,
		CFrame.new(to) * CFrame.fromRotationBetweenVectors(k0 - to, k - to) * CFrame.new(-to) * shin
end

-- Where the reaching hands go, per state and arm: wrist from the root (X outward, Y from the floor), finger direction, `palm` =
-- back of the hand (the claws curl away from it), elbow direction. Never fingers up with the palm at the player: that reads as a friendly wave
v4.hands = {
	grab = {
		L = { at = Vector3.new(1.05, 5.00, -4.80), hand = Vector3.new(-0.25, 0.22, -0.94), palm = Vector3.new(0.35, 0.92, 0.12), pole = Vector3.new(1, -0.80, 0.2) },
		R = { at = Vector3.new(0.95, 5.60, -5.10), hand = Vector3.new(-0.25, 0.22, -0.94), palm = Vector3.new(0.35, 0.92, 0.12), pole = Vector3.new(1, -0.80, 0.2) },
	},
	chase = {
		L = { at = Vector3.new(3.10, 3.50, -3.30), hand = Vector3.new(-0.10, -0.55, -0.83), palm = Vector3.new(0.20, 0.80, -0.55), pole = Vector3.new(1, -0.40, 0.3) },
		R = { at = Vector3.new(1.95, 4.75, -5.00), hand = Vector3.new(-0.15, -0.20, -0.97), palm = Vector3.new(0.20, 0.95, -0.20), pole = Vector3.new(1, -0.50, 0.3) },
	},
	listen = {
		R = { at = Vector3.new(1.45, 3.60, -3.60), hand = Vector3.new(-0.10, -0.55, -0.83), palm = Vector3.new(0.15, 0.80, -0.55), pole = Vector3.new(1, -0.50, 0.2) },
	},
} :: { [string]: { [string]: any } }

-- Rest position of each v4 part from the HRP, its height, and its width where a newer mesh (`_alt`) exists: the closer size wins. Measuring it live is a race: parts and root can arrive in
-- different frames while the Echo moves, and the whole body then stays offset for good (seen 28 studs away from its root)
v4.restAt = {
	echo_head = { Vector3.new(0.0366, 3.7782, -0.8157), 1.420 }, echo_jaw = { Vector3.new(0.0015, 3.5551, -1.0666), 0.714 },
	echo_torso = { Vector3.new(-0.0033, 2.0826, 0.0036), 3.194 }, echo_pelvis = { Vector3.new(-0.0029, 0.3185, 0.0621), 1.189, 1.183 },
	echo_pelvis_alt = { Vector3.new(-0.0010, 0.3452, 0.0623), 1.349, 1.225 }, -- echo_v3c hips
	echo_clawsL_alt = { Vector3.new(1.3669, -1.8846, 0.1179), 1.376, 0.464 }, echo_clawsR_alt = { Vector3.new(-1.3856, -2.2754, 0.0898), 1.542, 0.507 }, -- slim fingers
	echo_uarmL = { Vector3.new(1.0918, 1.9967, -0.0399), 2.053 }, echo_uarmR = { Vector3.new(-1.0916, 1.8940, -0.0624), 2.047 },
	echo_farmL = { Vector3.new(1.3105, -0.0792, 0.0518), 2.451 }, echo_farmR = { Vector3.new(-1.3135, -0.2852, 0.0288), 2.661 },
	echo_clawsL = { Vector3.new(1.3668, -1.8813, 0.0994), 1.370, 0.485 }, echo_clawsR = { Vector3.new(-1.3868, -2.2715, 0.0717), 1.534, 0.532 },
	echo_thighL = { Vector3.new(0.3883, -1.0382, 0.0193), 2.176 }, echo_thighR = { Vector3.new(-0.3877, -1.0378, 0.0122), 2.179 },
	echo_shinL = { Vector3.new(0.4190, -2.9653, 0.0345), 2.089 }, echo_shinR = { Vector3.new(-0.4259, -2.9655, 0.0337), 2.093 },
	echo_footL = { Vector3.new(0.4690, -4.0834, -0.3818), 0.427 }, echo_footR = { Vector3.new(-0.4650, -4.0831, -0.3793), 0.426 },
} :: { [string]: { any } }

-- Where the prey stands (nearest living player in the open), so a charge is thrown at them and not just along the path
function v4.findPrey(from: Vector3): Vector3?
	local best: Vector3?, bestD = nil, 60
	for _, p in ipairs(Players:GetPlayers()) do
		if p:GetAttribute("Alive") == true and p:GetAttribute("Hidden") ~= true then
			local char = p.Character
			local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
			if hrp and hrp:IsA("BasePart") then
				local d = (hrp.Position - from).Magnitude
				if d < bestD then
					best, bestD = hrp.Position, d
				end
			end
		end
	end
	return best
end

-- Two-bone arm toward a point. Returns the upper arm, forearm and hand pose (HRP space, like the rest of the bone chain).
-- w blends from the free arm (0) to the full reach (1); hand is the finger direction, palm the way the palm faces.
local function limbBasis(d: Vector3, front: Vector3): CFrame
	local x = d:Cross(front)
	x = if x.Magnitude > 0.001 then x.Unit else Vector3.xAxis
	return CFrame.fromMatrix(Vector3.zero, x, d.Unit, x:Cross(d.Unit))
end
function v4.reach(s: string, upper: CFrame, farm: CFrame, claws: CFrame, target: Vector3, pole: Vector3, hand: Vector3, palm: Vector3, w: number): (CFrame, CFrame, CFrame)
	local sh, el, wr = joints["Shoulder" .. s], joints["Elbow" .. s], joints["Wrist" .. s]
	local from = upper * sh
	local freeWrist, freeElbow = farm * wr, upper * el
	target = freeWrist:Lerp(target, w)
	pole = (freeElbow - from).Unit:Lerp(pole.Unit, w)
	local a, b = (el - sh).Magnitude, (wr - el).Magnitude
	local to = target - from
	local dir = to.Unit
	local d = math.clamp(to.Magnitude, 0.6, (a + b) * 0.985)
	local x = (a * a - b * b + d * d) / (2 * d)
	local side = pole - dir * pole:Dot(dir)
	side = if side.Magnitude > 0.001 then side.Unit else Vector3.yAxis
	local elbow = from + dir * x + side * math.sqrt(math.max(0, a * a - x * x))
	local wrist = from + dir * d
	local front = Vector3.new(0, 0, -1)
	local function place(restFrom: Vector3, restDir: Vector3, at: Vector3, newDir: Vector3, face: Vector3): CFrame
		return CFrame.new(at) * limbBasis(newDir, face) * limbBasis(restDir, front):Inverse() * CFrame.new(-restFrom)
	end
	local k = math.min(1, w * 3)
	return upper:Lerp(place(sh, el - sh, from, elbow - from, -side), k),
		farm:Lerp(place(el, wr - el, elbow, wrist - elbow, -side), k),
		claws:Lerp(place(wr, Vector3.new(0, -1, 0), wrist, hand, palm), k)
end
local lightMul: { [string]: number } = { Chest = 1, Aura = 1, Face = 1, Crown = 1, Back = 1 }

-- Idle stalking baseline (held immediately from frame 1, even when anchored/staged at zero velocity).
-- Coiled listening posture: hunched upper spine, shoulders rolled forward, elbows bent with claws poised
-- forward cleanly outside the ribcage (no chest clipping, no rear-arm jutting in side view).
local IDLE_CROUCH = 0.56
local IDLE_LEAN = 0.44
local IDLE_HEAD_PITCH = 0.12
local IDLE_HEAD_YAW = 0.28
local IDLE_HEAD_ROLL = 0.28
local IDLE_TORSO_YAW = -math.rad(15)
local IDLE_TORSO_ROLL = math.rad(6.5)
local IDLE_SWAY = -0.08
local IDLE_ARM_FWD = 0.16
local IDLE_ARM_OUT_L = 0.02
local IDLE_ARM_OUT_R = 0.06
local IDLE_ARM_L = 0.06
local IDLE_ARM_R = 0.18
local IDLE_ELBOW = 0.66
local IDLE_ELB_L = 0.02
local IDLE_ELB_R = 0.22
local IDLE_ELB_ROLL_L = -0.18
local IDLE_ELB_ROLL_R = 0.20
local IDLE_STANCE_L = -0.22
local IDLE_STANCE_R = 0.22

-- Smoothed pose parameters (radians / studs), blended toward per-state targets every frame
local pose = {
	crouch = IDLE_CROUCH, lean = IDLE_LEAN,
	headPitch = IDLE_HEAD_PITCH, headYaw = IDLE_HEAD_YAW, headRoll = IDLE_HEAD_ROLL,
	armFwd = IDLE_ARM_FWD, armOutL = IDLE_ARM_OUT_L, armOutR = IDLE_ARM_OUT_R,
	elbow = IDLE_ELBOW, armSwing = 0.3, gaitAmp = 0.35,
	lunge = 0, reachR = 0,
	-- per-limb offsets (radians) + torso twist/roll, lateral weight shift, staggered stance, breathing amount
	armL = IDLE_ARM_L, armR = IDLE_ARM_R,
	elbL = IDLE_ELB_L, elbR = IDLE_ELB_R,
	elbRollL = IDLE_ELB_ROLL_L, elbRollR = IDLE_ELB_ROLL_R,
	legL = 0, legR = 0,
	stanceL = IDLE_STANCE_L, stanceR = IDLE_STANCE_R,
	torsoYaw = IDLE_TORSO_YAW, torsoRoll = IDLE_TORSO_ROLL, sway = IDLE_SWAY, breathAmt = 1,
	jaw = 0, wrist = -0.18, -- rig v4 only
}

local function resetPoseToPredatoryIdle()
	pose.crouch = IDLE_CROUCH
	pose.lean = IDLE_LEAN
	pose.headPitch = IDLE_HEAD_PITCH
	pose.headYaw = IDLE_HEAD_YAW
	pose.headRoll = IDLE_HEAD_ROLL
	pose.armFwd = IDLE_ARM_FWD
	pose.armOutL = IDLE_ARM_OUT_L
	pose.armOutR = IDLE_ARM_OUT_R
	pose.elbow = IDLE_ELBOW
	pose.armSwing = 0.3
	pose.gaitAmp = 0.35
	pose.lunge = 0
	pose.reachR = 0
	pose.armL = IDLE_ARM_L
	pose.armR = IDLE_ARM_R
	pose.elbL = IDLE_ELB_L
	pose.elbR = IDLE_ELB_R
	pose.elbRollL = IDLE_ELB_ROLL_L
	pose.elbRollR = IDLE_ELB_ROLL_R
	pose.legL = 0
	pose.legR = 0
	pose.stanceL = IDLE_STANCE_L
	pose.stanceR = IDLE_STANCE_R
	pose.torsoYaw = IDLE_TORSO_YAW
	pose.torsoRoll = IDLE_TORSO_ROLL
	pose.sway = IDLE_SWAY
	pose.breathAmt = 1
	pose.jaw = 0
	pose.wrist = -0.18
end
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
-- Recessed translucent bioluminescent teal on echo_core (softens flat sticker look; flares on heard noise & chase)
local COL_CORE_CRISP_LO = Color3.fromRGB(40, 102, 114)
local COL_CORE_CRISP_HI = Color3.fromRGB(68, 150, 166)
local COL_CORE_ALERT_HI = Color3.fromRGB(98, 194, 210)
local COL_CORE_CHASE_LO = Color3.fromRGB(195, 52, 46)
local COL_CORE_CHASE_HI = Color3.fromRGB(236, 90, 84)
local COL_CHEST_TEAL = Color3.fromRGB(58, 184, 204)
local COL_CHEST_TEAL_HI = Config.Colors.CyanZero -- #7FD6E8
local COL_AURA_TEAL = Color3.fromRGB(36, 132, 152)
local COL_FACE_GLOW_COLD = Color3.fromRGB(94, 174, 190)
local COL_FACE_GLOW_CHASE = Color3.fromRGB(220, 82, 78)
local COL_CROWN_RIM_COLD = Color3.fromRGB(154, 184, 194)
local COL_CROWN_RIM_CHASE = Color3.fromRGB(216, 70, 64)
local COL_BACKLIGHT_COLD = Color3.fromRGB(92, 124, 134)
local COL_BACKLIGHT_CHASE = Color3.fromRGB(168, 52, 48)
local COL_DANGER_RED = Config.Colors.DangerRed -- #C8372D
local COL_CHASE_LIGHT = Color3.fromRGB(218, 54, 48)
local COL_CC_COLD_TINT = Color3.fromRGB(206, 222, 230)
local COL_CC_CHASE_TINT = Color3.fromRGB(255, 148, 142)
local COL_EDGE_COLD = Color3.fromRGB(14, 18, 22)
local COL_EDGE_ALERT = Color3.fromRGB(104, 22, 24)
local COL_EDGE_CHASE = Color3.fromRGB(168, 22, 22)

-- Warm-desaturated desiccated RZ_EchoFlesh tints with top-to-bottom shadow falloff + damp sinew/claw specular:
-- kills cold dry stone feel, catches directional high-side rim and cyan rib bounce cleanly across all ranges.
local COL_FLESH_HEAD_MV = Color3.fromRGB(90, 86, 82)
local COL_FLESH_BODY_MV = Color3.fromRGB(108, 103, 98)
local COL_FLESH_LIMB_MV = Color3.fromRGB(98, 94, 89)
local COL_FLESH_NECK_MV = Color3.fromRGB(68, 65, 62)
local COL_FLESH_SHROUD_MV = Color3.fromRGB(76, 73, 70)
local COL_FLESH_THIGH_MV = Color3.fromRGB(78, 75, 72)
local COL_FLESH_SHIN_MV = Color3.fromRGB(74, 71, 68)
local COL_FLESH_FOOT_MV = Color3.fromRGB(80, 77, 73)
local COL_FLESH_SINEW_MV = Color3.fromRGB(66, 63, 60)
local COL_FLESH_HEAD_RAW = Color3.fromRGB(56, 54, 52)
local COL_FLESH_BODY_RAW = Color3.fromRGB(68, 65, 62)
local COL_FLESH_NECK_RAW = Color3.fromRGB(44, 42, 40)
local COL_FLESH_THIGH_RAW = Color3.fromRGB(50, 48, 46)
local COL_FLESH_SHIN_RAW = Color3.fromRGB(48, 46, 44)
local COL_CABLES_SINEW = Color3.fromRGB(30, 31, 32)
local COL_CLAWS_KERATIN = Color3.fromRGB(52, 46, 38)
local COL_TOOTH_BONE = Color3.fromRGB(128, 118, 96)
local COL_CAVITY_DARK = Color3.fromRGB(7, 6, 7)
local COL_ORBIT_ACT2 = Color3.fromRGB(86, 214, 232)
local COL_ORBIT_ACT3 = Color3.fromRGB(238, 64, 72)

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

-- Active Echo rig & locomotion state
local activeEcho: Model? = nil
local activeRoot: BasePart? = nil
local visualJoints: { VisualJointEntry } = {}
local coreParts: { BasePart } = {}
local blindEyeParts: { BasePart } = {}
local orbitalSocketParts: { BasePart } = {}
local visualFxInstances: { Instance } = {}
local echoAuraLight: PointLight? = nil
local echoAuraBaseBrightness = 0.60
local echoAuraBaseRange = 6.2
local echoChestAtt: Attachment? = nil
local echoChestLight: PointLight? = nil
local echoFaceLight: PointLight? = nil
local echoCrownAtt: Attachment? = nil
local echoCrownRimLight: PointLight? = nil
local echoBackAtt: Attachment? = nil
local echoBackLight: PointLight? = nil
local echoMotesEmitter: ParticleEmitter? = nil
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
local stridePhase = 0
local lastStepHalfCycle = 0

-- Chase twitch micro-noise state
local twitchTimer = 0
local twitchTarget = CFrame.new()
local twitchCurrent = CFrame.new()

-- Player chase feedback state
local BASE_FOV = 70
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
	table.clear(orbitalSocketParts)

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
	echoBackAtt = nil
	echoBackLight = nil
	echoMotesEmitter = nil
	echoParticlesMode = ""
	smoothHeardNoise = 0
	listenTargetYaw = 0
	listenHoldTimer = 0
	prevRootPos = nil
	smoothSpeed = 0
	visualYawInit = false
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

-- Client-side PBR shading pass on Echo visual meshes: preserves r8's exact charred RZ_EchoFlesh material,
-- colours and lighting; hides original primitive oval head, flat sawtooth eyes, uniform stick limbs, and
-- paddle claws so the welded sculpted anatomical geometry replaces them cleanly.
local function applyEchoPartShading(part: BasePart, lowerName: string, bone: string, hasEchoFlesh: boolean)
	if bone == "core" then
		return
	end
	if string.find(lowerName, "eye")
		or bone == "head"
		or bone == "uarm"
		or bone == "farm"
		or bone == "thigh"
		or bone == "shin"
		or string.find(lowerName, "claw")
	then
		part.Transparency = 1
		return
	end
	if string.find(lowerName, "cable") then
		part.Material = Enum.Material.SmoothPlastic
		part.MaterialVariant = ""
		part.Color = COL_CABLES_SINEW
		part.Reflectance = 0.08
	else
		part.Material = Enum.Material.Slate
		part.Reflectance = 0
		if hasEchoFlesh then
			part.MaterialVariant = "RZ_EchoFlesh"
			part.Color = COL_FLESH_BODY_MV
		else
			part.MaterialVariant = ""
			part.Color = COL_FLESH_BODY_RAW
		end
	end
end

-- Orthonormal right-handed CFrame centered between a and b with +Y pointing from a to b.
-- Guarantees zero gaps or floating pieces between joints, bone segments, fingers, and talons.
local function cframeAlongY(a: Vector3, b: Vector3, fwdHint: Vector3?): (CFrame, number)
	local d = b - a
	local len = d.Magnitude
	if len < 0.001 then
		return CFrame.new(a), 0.001
	end
	local yAxis = d / len
	local hint = fwdHint or Vector3.new(0, 0, -1)
	if math.abs(yAxis:Dot(hint)) > 0.96 then
		hint = Vector3.new(1, 0, 0)
	end
	local xAxis = yAxis:Cross(hint).Unit
	local zAxis = xAxis:Cross(yAxis).Unit
	return CFrame.fromMatrix((a + b) * 0.5, xAxis, yAxis, zAxis), len
end

-- Create a non-colliding sculpted anatomy part rigidly welded to its exact bone host part.
-- Uses ONLY native PBR Part shapes (Cylinder, Ball, WedgePart, Block) so RZ_EchoFlesh PBR renders cleanly
-- (never legacy SpecialMesh, which drops MaterialVariant PBR). C0 = hostRestLocal:Inverse() * hrpRestCF
-- guarantees lockstep rigid attachment in every pose with zero floating pieces.
local function addSculptPart(
	visual: Instance,
	hostPart: BasePart,
	hostRestLocal: CFrame,
	name: string,
	size: Vector3,
	hrpRestCF: CFrame,
	kind: string, -- "cylY" | "ball" | "wedge" | "block"
	mat: Enum.Material,
	matVariant: string,
	color: Color3,
	refl: number
): BasePart
	local old = visual:FindFirstChild(name)
	if old then
		old:Destroy()
	end
	local part: BasePart
	local finalSize = size
	local finalCF = hrpRestCF
	if kind == "wedge" then
		part = Instance.new("WedgePart")
	elseif kind == "ball" then
		local p = Instance.new("Part")
		p.Shape = Enum.PartType.Ball
		local d = math.min(size.X, size.Y, size.Z)
		finalSize = Vector3.new(d, d, d)
		part = p
	elseif kind == "cylY" then
		-- Native Cylinder length axis is X; rotate +90 deg around Z so length (size.Y) aligns with hrpRestCF +Y
		local p = Instance.new("Part")
		p.Shape = Enum.PartType.Cylinder
		local diam = math.min(size.X, size.Z)
		finalSize = Vector3.new(size.Y, diam, diam)
		finalCF = hrpRestCF * CFrame.Angles(0, 0, math.rad(90))
		part = p
	else
		local p = Instance.new("Part")
		p.Shape = Enum.PartType.Block
		part = p
	end

	local c0 = hostRestLocal:Inverse() * finalCF
	part.Name = name
	part.Size = finalSize
	part.Anchored = false
	part.Massless = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = mat
	part.MaterialVariant = matVariant
	part.Color = color
	part.Reflectance = refl
	part.CFrame = hostPart.CFrame * c0
	part.Parent = visual

	local weld = Instance.new("Weld")
	weld.Name = "RZ_EchoSculptWeld"
	weld.Part0 = hostPart
	weld.Part1 = part
	weld.C0 = c0
	weld.C1 = CFrame.new()
	weld.Parent = part

	table.insert(visualFxInstances, part)
	return part
end

-- 1) Hunched trapezius shoulder hood, clavicle bridge, scapular bulk, and sinewy neck core welded to echo_body
local function buildShouldersAndNeck(visual: Instance, bodyPart: BasePart, bodyRest: CFrame, hasEchoFlesh: boolean)
	local mv = if hasEchoFlesh then "RZ_EchoFlesh" else ""
	local trapCol = if hasEchoFlesh then COL_FLESH_BODY_MV else COL_FLESH_BODY_RAW
	local neckCol = if hasEchoFlesh then COL_FLESH_NECK_MV else COL_FLESH_NECK_RAW

	-- Gaunt sinewy neck core
	local neckCF = CFrame.new(joints.Neck + Vector3.new(0, -0.34, 0.03)) * CFrame.Angles(math.rad(-12), 0, 0)
	addSculptPart(visual, bodyPart, bodyRest, "RZ_EchoSculpt_NeckCore", Vector3.new(0.38, 0.86, 0.38), neckCF, "cylY", Enum.Material.Slate, mv, neckCol, 0)

	for _, sideName in ipairs({ "L", "R" }) do
		local s = if sideName == "L" then 1 else -1
		local sh = joints["Shoulder" .. sideName]

		-- Hunched trapezius wedge flowing from back of neck straight into shoulder crest (buries ball joint)
		local trapStart = joints.Neck + Vector3.new(s * 0.14, -0.06, 0.16)
		local trapEnd = sh + Vector3.new(-s * 0.04, 0.10, 0.04)
		local trapCF, trapLen = cframeAlongY(trapStart, trapEnd, Vector3.new(0, -1, 0))
		addSculptPart(
			visual, bodyPart, bodyRest, "RZ_EchoSculpt_Trap" .. sideName,
			Vector3.new(0.38, trapLen * 1.14, 0.36), trapCF, "wedge", Enum.Material.Slate, mv, trapCol, 0
		)

		-- Clavicle / anterior deltoid flow from sternum to shoulder head
		local clavStart = Vector3.new(s * 0.16, 3.92, -0.22)
		local clavEnd = sh + Vector3.new(s * 0.04, 0.04, -0.02)
		local clavCF, clavLen = cframeAlongY(clavStart, clavEnd, Vector3.new(0, 1, 0))
		addSculptPart(
			visual, bodyPart, bodyRest, "RZ_EchoSculpt_Clav" .. sideName,
			Vector3.new(0.28, clavLen * 1.14, 0.28), clavCF, "cylY", Enum.Material.Slate, mv, trapCol, 0
		)

		-- Dorsal scapular crest backing the hunched shoulder (flat back buried inside torso, sloped blade facing +Z rear)
		local scapCF = CFrame.new(s * 0.52, 3.68, 0.32)
			* CFrame.Angles(0, math.rad(180 - s * 16), math.rad(s * 10))
			* CFrame.Angles(math.rad(-14), 0, 0)
		addSculptPart(
			visual, bodyPart, bodyRest, "RZ_EchoSculpt_Scap" .. sideName,
			Vector3.new(0.28, 0.78, 0.28), scapCF, "wedge", Enum.Material.Slate, mv, neckCol, 0
		)
	end
end

-- Helper: build a 3-segment tapered organic bone (thick at proximal joint, thin mid-shaft, flared distal joint)
local function buildTaperedBone(
	visual: Instance,
	hostPart: BasePart,
	hostRest: CFrame,
	prefix: string,
	pStart: Vector3,
	pEnd: Vector3,
	wProx: number,
	wMid: number,
	wDist: number,
	addDistalKnob: boolean,
	hasEchoFlesh: boolean,
	color: Color3
)
	local mv = if hasEchoFlesh then "RZ_EchoFlesh" else ""
	local d = pEnd - pStart
	local segs = {
		{ tag = "Prox", t0 = -0.02, t1 = 0.38, w = wProx },
		{ tag = "Mid", t0 = 0.30, t1 = 0.72, w = wMid },
		{ tag = "Dist", t0 = 0.64, t1 = 1.02, w = wDist },
	}
	for _, seg in ipairs(segs) do
		local a = pStart + d * seg.t0
		local b = pStart + d * seg.t1
		local cf, len = cframeAlongY(a, b, Vector3.new(0, 0, -1))
		addSculptPart(
			visual, hostPart, hostRest, prefix .. "_" .. seg.tag,
			Vector3.new(seg.w, len * 1.12, seg.w), cf, "cylY", Enum.Material.Slate, mv, color, 0
		)
	end
	if addDistalKnob then
		local kd = wDist * 1.04
		addSculptPart(
			visual, hostPart, hostRest, prefix .. "_Knob",
			Vector3.new(kd, kd, kd), CFrame.new(pEnd), "ball", Enum.Material.Slate, mv, color, 0
		)
	end
end

-- 2) Sculpted horror skull (23 native-PBR parts welded to echo_head): breaks smooth oval with heavy brow,
-- sunken orbital hollows, nasal bridge, cheekbone planes, acoustic temple ridges, angular jaw, recessed dark
-- mouth cavity, and 7 irregular stained-bone teeth set inside it.
local function buildSculptedHead(visual: Instance, headPart: BasePart, headRest: CFrame, hasEchoFlesh: boolean)
	local half = headPart.Size * 0.5
	local rX = math.abs(headRest.RightVector.X) * half.X + math.abs(headRest.UpVector.X) * half.Y + math.abs(headRest.LookVector.X) * half.Z
	local rY = math.abs(headRest.RightVector.Y) * half.X + math.abs(headRest.UpVector.Y) * half.Y + math.abs(headRest.LookVector.Y) * half.Z
	local rZ = math.abs(headRest.RightVector.Z) * half.X + math.abs(headRest.UpVector.Z) * half.Y + math.abs(headRest.LookVector.Z) * half.Z
	local cx = headRest.Position.X
	local cy = headRest.Position.Y
	local cz = headRest.Position.Z
	local w = math.clamp(rX * 2, 0.92, 1.50)
	local h = math.clamp(rY * 2, 1.25, 1.85)
	local d = math.clamp(rZ * 2, 0.95, 1.55)

	local mv = if hasEchoFlesh then "RZ_EchoFlesh" else ""
	local skullCol = if hasEchoFlesh then COL_FLESH_HEAD_MV else COL_FLESH_HEAD_RAW
	local ridgeCol = if hasEchoFlesh then COL_FLESH_BODY_MV else COL_FLESH_BODY_RAW
	local recessCol = if hasEchoFlesh then COL_FLESH_NECK_MV else COL_FLESH_NECK_RAW

	-- Cranium dome + feral rear occipital sweep
	local cranD = math.min(w, d) * 0.88
	addSculptPart(
		visual, headPart, headRest, "RZ_EchoSculpt_Cranium",
		Vector3.new(cranD, cranD, cranD),
		CFrame.new(cx, cy + h * 0.16, cz + d * 0.04),
		"ball", Enum.Material.Slate, mv, skullCol, 0
	)
	addSculptPart(
		visual, headPart, headRest, "RZ_EchoSculpt_Occipital",
		Vector3.new(w * 0.58, h * 0.38, d * 0.52),
		CFrame.new(cx, cy + h * 0.22, cz + d * 0.28) * CFrame.Angles(0, math.rad(180), 0) * CFrame.Angles(math.rad(-18), 0, 0),
		"wedge", Enum.Material.Slate, mv, skullCol, 0
	)

	-- Heavy overhanging supraorbital brow ridge
	addSculptPart(
		visual, headPart, headRest, "RZ_EchoSculpt_Brow",
		Vector3.new(w * 0.86, h * 0.16, d * 0.32),
		CFrame.new(cx, cy + h * 0.19, cz - d * 0.31) * CFrame.Angles(math.rad(-10), 0, 0),
		"wedge", Enum.Material.Slate, mv, ridgeCol, 0
	)

	-- Two deep sunken eyeless orbital hollows recessed behind brow & nasal bridge
	local orbD = w * 0.26
	for _, sideName in ipairs({ "L", "R" }) do
		local s = if sideName == "L" then 1 else -1
		local orb = addSculptPart(
			visual, headPart, headRest, "RZ_EchoSculpt_Orbit" .. sideName,
			Vector3.new(orbD, orbD, orbD),
			CFrame.new(cx + s * w * 0.20, cy + h * 0.08, cz - d * 0.27),
			"ball", Enum.Material.Slate, "", COL_CAVITY_DARK, 0
		)
		table.insert(orbitalSocketParts, orb)
	end

	-- Central nasal bridge separating the orbital hollows
	addSculptPart(
		visual, headPart, headRest, "RZ_EchoSculpt_NasalBridge",
		Vector3.new(w * 0.14, h * 0.24, d * 0.20),
		CFrame.new(cx, cy + h * 0.08, cz - d * 0.37) * CFrame.Angles(math.rad(10), 0, 0),
		"wedge", Enum.Material.Slate, mv, ridgeCol, 0
	)

	-- Prominent gaunt zygomatic cheekbone planes, dual acoustic sensory ridges, and angular jawbones
	for _, sideName in ipairs({ "L", "R" }) do
		local s = if sideName == "L" then 1 else -1
		addSculptPart(
			visual, headPart, headRest, "RZ_EchoSculpt_Cheek" .. sideName,
			Vector3.new(w * 0.24, h * 0.20, d * 0.48),
			CFrame.new(cx + s * w * 0.33, cy - h * 0.03, cz - d * 0.16) * CFrame.Angles(math.rad(6), math.rad(-s * 24), math.rad(-s * 12)),
			"wedge", Enum.Material.Slate, mv, ridgeCol, 0
		)
		-- Upper & lower swept-back auditory sensory ridges
		addSculptPart(
			visual, headPart, headRest, "RZ_EchoSculpt_AcoustHi" .. sideName,
			Vector3.new(w * 0.12, h * 0.09, d * 0.46),
			CFrame.new(cx + s * w * 0.42, cy + h * 0.12, cz + d * 0.04) * CFrame.Angles(math.rad(-18), math.rad(-s * 16), 0),
			"wedge", Enum.Material.Slate, mv, ridgeCol, 0
		)
		addSculptPart(
			visual, headPart, headRest, "RZ_EchoSculpt_AcoustLo" .. sideName,
			Vector3.new(w * 0.11, h * 0.08, d * 0.40),
			CFrame.new(cx + s * w * 0.40, cy + h * 0.00, cz + d * 0.08) * CFrame.Angles(math.rad(-22), math.rad(-s * 18), 0),
			"wedge", Enum.Material.Slate, mv, recessCol, 0
		)
		-- Angular mandible / jawbone ramus framing the dark mouth cavity
		addSculptPart(
			visual, headPart, headRest, "RZ_EchoSculpt_Jaw" .. sideName,
			Vector3.new(w * 0.20, h * 0.32, d * 0.44),
			CFrame.new(cx + s * w * 0.27, cy - h * 0.24, cz - d * 0.10) * CFrame.Angles(math.rad(14), math.rad(-s * 22), 0),
			"wedge", Enum.Material.Slate, mv, skullCol, 0
		)
	end

	-- Gaunt pointed chin / mandibular symphysis
	addSculptPart(
		visual, headPart, headRest, "RZ_EchoSculpt_Chin",
		Vector3.new(w * 0.36, h * 0.16, d * 0.28),
		CFrame.new(cx, cy - h * 0.38, cz - d * 0.28) * CFrame.Angles(math.rad(192), 0, 0),
		"wedge", Enum.Material.Slate, mv, ridgeCol, 0
	)

	-- Real recessed pitch-dark mouth cavity tucked between maxilla/cheekbones and lower jaw
	addSculptPart(
		visual, headPart, headRest, "RZ_EchoSculpt_MawCavity",
		Vector3.new(w * 0.52, h * 0.24, d * 0.34),
		CFrame.new(cx, cy - h * 0.19, cz - d * 0.22),
		"block", Enum.Material.Slate, "", COL_CAVITY_DARK, 0
	)

	-- 7 irregular, crooked stained-bone teeth set inside the dark mouth cavity (4 upper, 3 lower)
	local upperGumY = cy - h * 0.08
	local lowerGumY = cy - h * 0.30
	local gumZ = cz - d * 0.35
	local upperTeeth = {
		{ xf = -0.20, len = 0.17, dx = 0.02, w = 0.044 },
		{ xf = -0.06, len = 0.21, dx = -0.015, w = 0.052 },
		{ xf = 0.08, len = 0.15, dx = 0.015, w = 0.042 },
		{ xf = 0.21, len = 0.19, dx = -0.025, w = 0.048 },
	}
	for i, t in ipairs(upperTeeth) do
		local gumPt = Vector3.new(cx + w * t.xf, upperGumY, gumZ)
		local tipPt = Vector3.new(cx + w * t.xf + t.dx, upperGumY - t.len, gumZ + 0.03)
		local cf, len = cframeAlongY(gumPt, tipPt, Vector3.new(0, 0, -1))
		addSculptPart(
			visual, headPart, headRest, "RZ_EchoSculpt_ToothU" .. tostring(i),
			Vector3.new(t.w, len * 1.12, 0.054), cf, "wedge", Enum.Material.Slate, "", COL_TOOTH_BONE, 0
		)
	end
	local lowerTeeth = {
		{ xf = -0.14, len = 0.14, dx = -0.015, w = 0.042 },
		{ xf = 0.01, len = 0.18, dx = 0.012, w = 0.048 },
		{ xf = 0.15, len = 0.15, dx = -0.018, w = 0.044 },
	}
	for i, t in ipairs(lowerTeeth) do
		local gumPt = Vector3.new(cx + w * t.xf, lowerGumY, gumZ + 0.01)
		local tipPt = Vector3.new(cx + w * t.xf + t.dx, lowerGumY + t.len, gumZ + 0.035)
		local cf, len = cframeAlongY(gumPt, tipPt, Vector3.new(0, 0, -1))
		addSculptPart(
			visual, headPart, headRest, "RZ_EchoSculpt_ToothL" .. tostring(i),
			Vector3.new(t.w, len * 1.12, 0.050), cf, "wedge", Enum.Material.Slate, "", COL_TOOTH_BONE, 0
		)
	end
end

-- 3) Long, gnarled, 3-segment articulated fingers ending in curved dark keratin talons (13 parts/hand,
-- welded directly to echo_farmL/R starting cleanly at the exact wrist).
local function buildArticulatedHand(
	visual: Instance,
	farmPart: BasePart,
	farmRest: CFrame,
	sideName: string,
	elbow: Vector3,
	wrist: Vector3,
	hasEchoFlesh: boolean
)
	local s = if sideName == "L" then 1 else -1
	local mv = if hasEchoFlesh then "RZ_EchoFlesh" else ""
	local palmCol = if hasEchoFlesh then COL_FLESH_THIGH_MV else COL_FLESH_THIGH_RAW
	local phal1Col = if hasEchoFlesh then COL_FLESH_SHIN_MV else COL_FLESH_SHIN_RAW
	local phal2Col = if hasEchoFlesh then COL_FLESH_NECK_MV else COL_FLESH_NECK_RAW

	local armDir = (wrist - elbow).Unit
	local palmEnd = wrist + armDir * 0.28 + Vector3.new(-s * 0.03, 0, -0.03)
	local palmCF, palmLen = cframeAlongY(wrist - armDir * 0.05, palmEnd, Vector3.new(0, 0, -1))
	addSculptPart(
		visual, farmPart, farmRest, "RZ_EchoSculpt_Palm" .. sideName,
		Vector3.new(0.18, palmLen * 1.12, 0.10), palmCF, "block", Enum.Material.Slate, mv, palmCol, 0
	)

	-- 4 tapered 3-segment fingers curled inward toward the palm (-s*X) so claws hook naturally instead of sticking up like planks
	local fingers = {
		{
			k = Vector3.new(-s * 0.07, -0.18, -0.05),
			d1 = Vector3.new(-s * 0.42, -0.78, -0.45), l1 = 0.21,
			d2 = Vector3.new(-s * 0.72, -0.52, -0.45), l2 = 0.19,
			d3 = Vector3.new(-s * 0.88, -0.14, 0.18), l3 = 0.19,
		},
		{
			k = Vector3.new(-s * 0.05, -0.28, -0.04),
			d1 = Vector3.new(-s * 0.22, -0.90, -0.36), l1 = 0.26,
			d2 = Vector3.new(-s * 0.62, -0.60, -0.42), l2 = 0.23,
			d3 = Vector3.new(-s * 0.84, -0.18, 0.16), l3 = 0.21,
		},
		{
			k = Vector3.new(0.0, -0.30, -0.03),
			d1 = Vector3.new(-s * 0.16, -0.92, -0.34), l1 = 0.29,
			d2 = Vector3.new(-s * 0.60, -0.62, -0.38), l2 = 0.25,
			d3 = Vector3.new(-s * 0.82, -0.16, 0.20), l3 = 0.23,
		},
		{
			k = Vector3.new(s * 0.06, -0.27, -0.01),
			d1 = Vector3.new(-s * 0.08, -0.92, -0.30), l1 = 0.24,
			d2 = Vector3.new(-s * 0.56, -0.64, -0.34), l2 = 0.21,
			d3 = Vector3.new(-s * 0.80, -0.20, 0.22), l3 = 0.20,
		},
	}

	for fi, f in ipairs(fingers) do
		local p0 = wrist + f.k
		local p1 = p0 + f.d1.Unit * f.l1
		local p2 = p1 + f.d2.Unit * f.l2
		local p3 = p2 + f.d3.Unit * f.l3
		local tag = "RZ_EchoSculpt_F" .. sideName .. tostring(fi)

		local cf1, len1 = cframeAlongY(p0, p1, Vector3.new(0, 0, -1))
		addSculptPart(visual, farmPart, farmRest, tag .. "_1", Vector3.new(0.054, len1 * 1.18, 0.054), cf1, "cylY", Enum.Material.Slate, mv, phal1Col, 0)

		local cf2, len2 = cframeAlongY(p1, p2, Vector3.new(0, 0, -1))
		addSculptPart(visual, farmPart, farmRest, tag .. "_2", Vector3.new(0.040, len2 * 1.18, 0.040), cf2, "cylY", Enum.Material.Slate, mv, phal2Col, 0)

		-- Curved dark weathered keratin talon tip (WedgePart wide base at p2, sharp curved point at p3)
		local cf3, len3 = cframeAlongY(p2, p3, Vector3.new(0, 1, 0))
		addSculptPart(visual, farmPart, farmRest, tag .. "_3", Vector3.new(0.032, len3 * 1.16, 0.040), cf3, "wedge", Enum.Material.Slate, "", COL_CLAWS_KERATIN, 0)
	end
end

-- Tightly tucked fissured RZ_EchoFlesh dorsal shrouds along echo_core (+Z) welded directly to echo_body
local SPINE_SHROUD_SPECS = {
	{ frac = 0.06, x = -0.02, zOff = -0.02, diam = 0.36, rx = 12, ry = -8, rz = 6 },
	{ frac = 0.22, x = 0.04, zOff = -0.08, diam = 0.28, rx = -16, ry = 14, rz = -9 },
	{ frac = 0.40, x = -0.03, zOff = -0.02, diam = 0.38, rx = 14, ry = 10, rz = -7 },
	{ frac = 0.58, x = -0.04, zOff = -0.08, diam = 0.28, rx = -12, ry = -16, rz = 11 },
	{ frac = 0.76, x = 0.02, zOff = -0.02, diam = 0.36, rx = 16, ry = -10, rz = -5 },
	{ frac = 0.90, x = 0.03, zOff = -0.06, diam = 0.28, rx = -16, ry = 12, rz = 8 },
	{ frac = 1.00, x = -0.01, zOff = -0.04, diam = 0.30, rx = -14, ry = -8, rz = 5 },
}

local function createSpineShrouds(visual: Instance, root: BasePart, hostPart: BasePart, hostRest: CFrame, corePart: BasePart, hasEchoFlesh: boolean)
	local relCF = root.CFrame:ToObjectSpace(corePart.CFrame)
	local half = corePart.Size * 0.5
	local rY = math.abs(relCF.RightVector.Y) * half.X + math.abs(relCF.UpVector.Y) * half.Y + math.abs(relCF.LookVector.Y) * half.Z
	local rZ = math.abs(relCF.RightVector.Z) * half.X + math.abs(relCF.UpVector.Z) * half.Y + math.abs(relCF.LookVector.Z) * half.Z
	local coreBackZ = math.clamp(relCF.Position.Z + rZ, 0.38, 1.05)
	local coreMinY = math.clamp(relCF.Position.Y - rY, 1.15, 2.15)
	local coreMaxY = math.clamp(relCF.Position.Y + rY, 3.65, 4.55)
	local spanY = math.max(1.4, coreMaxY - coreMinY)
	local mv = if hasEchoFlesh then "RZ_EchoFlesh" else ""
	local col = if hasEchoFlesh then COL_FLESH_SHROUD_MV else COL_FLESH_BODY_RAW

	for i, sp in ipairs(SPINE_SHROUD_SPECS) do
		local y = coreMinY + spanY * sp.frac
		local restLocal = CFrame.new(sp.x, y, coreBackZ + sp.zOff)
			* CFrame.Angles(math.rad(sp.rx), math.rad(sp.ry), math.rad(sp.rz))
		addSculptPart(
			visual, hostPart, hostRest, "RZ_EchoSculpt_SpineShroud_" .. tostring(i),
			Vector3.new(sp.diam, sp.diam, sp.diam), restLocal, "ball", Enum.Material.Slate, mv, col, 0
		)
	end
end

local rigEchoVisual: (Model) -> ()
function rigEchoVisual(echoModel: Model)
	detachEcho()
	local root = echoModel.PrimaryPart or echoModel:WaitForChild("HumanoidRootPart", 5)
	if not (root and root:IsA("BasePart")) then return end
	if not echoModel.Parent then return end

	activeEcho = echoModel
	activeRoot = root
	prevRootPos = root.Position
	lastEchoState = tostring(echoModel:GetAttribute("EchoState") or "Patrol")
	resetPoseToPredatoryIdle()

	local hasEchoFlesh = MaterialService:FindFirstChild("RZ_EchoFlesh", true) ~= nil
	local visual = echoModel:FindFirstChild("RZ_Visual") or echoModel:WaitForChild("RZ_Visual", 5)
	-- StreamingEnabled can deliver (or take away and bring back) the body parts one by one: wait for a whole body, and rig
	-- again when a part returns
	local wantParts = if visual then tonumber(visual:GetAttribute("PartCount")) or 0 else 0
	if visual and wantParts > 0 then
		local function countParts(): number
			local n = 0
			for _, d in ipairs(visual:GetChildren()) do
				if d:IsA("MeshPart") then
					n += 1
				end
			end
			return n
		end
		local deadline = os.clock() + 5
		while countParts() < wantParts and os.clock() < deadline do
			task.wait(0.1)
		end
		if activeEcho ~= echoModel or not echoModel.Parent then return end
		local pending = false
		table.insert(echoConns, visual.ChildAdded:Connect(function(d)
			if d:IsA("MeshPart") and not pending then
				pending = true
				task.delay(0.1, function()
					if activeEcho == echoModel and echoModel.Parent then
						rigEchoVisual(echoModel)
					end
				end)
			end
		end))
	end
	local headPart: BasePart? = nil
	local headRest: CFrame? = nil
	local bodyPart: BasePart? = nil
	local bodyRest: CFrame? = nil
	local boneHosts: { [string]: { part: BasePart, rest: CFrame } } = {}
	if visual and echoModel.Parent then
		joints = table.clone(DEFAULT_JOINTS)
		for name in pairs(DEFAULT_JOINTS) do
			local v = visual:GetAttribute("J_" .. name)
			if typeof(v) == "Vector3" then
				joints[name] = v
			end
		end
		organicRig = (tonumber(visual:GetAttribute("RigVersion")) or 3) >= 4
		for name, default in pairs(ORGANIC_LIGHT_DEFAULT) do
			lightMul[name] = if organicRig then (tonumber(visual:GetAttribute("L_" .. name)) or default) else 1
		end
		v4.scale = 1
		v4.embers = {}
		v4.foot.L, v4.foot.R = newFoot(), newFoot()
		v4.duck, v4.duckTarget, v4.acc, v4.presAcc = 0, 0, 0, 0
		v4.aim, v4.look, v4.ikL, v4.ikR = 0, 0, 0, 0
		v4.crane, v4.clear, v4.wall, v4.arm = 0, 99, { L = 0, R = 0 }, {}
		v4.wallGoal = nil
		v4.wallParams.FilterDescendantsInstances = { echoModel }
		v4.ceilParams.FilterDescendantsInstances = { echoModel }
		if organicRig then
			-- Looming size: scaled about the floor, visual only (hitbox and ranges are the server's and stay the same)
			v4.scale = math.clamp(tonumber(visual:GetAttribute("VisualScale")) or 1.10, 1, 1.12)
			v4.soleY = joints.AnkleL.Y - 0.36
			for name, v in pairs(joints) do
				joints[name] = v * v4.scale + Vector3.new(0, v4.soleY * (1 - v4.scale), 0)
			end
		end
		-- Disable any WeldConstraint attached to visual parts (even if parented to root/model)
		for _, inst in ipairs(echoModel:GetDescendants()) do
			if inst:IsA("WeldConstraint") then
				local p0 = inst.Part0
				local p1 = inst.Part1
				if (p0 and p0:IsDescendantOf(visual)) or (p1 and p1:IsDescendantOf(visual)) then
					inst.Enabled = false
				end
			end
		end
		for _, desc in ipairs(visual:GetDescendants()) do
			if desc:IsA("BasePart") then
				if string.sub(desc.Name, 1, 14) == "RZ_EchoSculpt_"
					or string.sub(desc.Name, 1, 18) == "RZ_EchoSpineShroud"
					or desc.Name == "RZ_EchoNeckMass"
				then
					desc:Destroy()
					continue
				end
				local restLocal = root.CFrame:ToObjectSpace(desc.CFrame)
				local known = if organicRig then v4.rest[desc] else nil
				local fixed = if organicRig then v4.restAt[desc.Name] else nil
				local alt = if organicRig then v4.restAt[desc.Name .. "_alt"] else nil
				if fixed and alt then
					local function off(e: { any }): number
						return math.abs(desc.Size.Y / e[2] - 1) + math.abs(desc.Size.X / e[3] - 1)
					end
					fixed = if off(alt) < off(fixed) then alt else fixed
				end
				if fixed and math.abs(desc.Size.Y / fixed[2] - 1) < 0.03 then
					restLocal = CFrame.new(fixed[1]) * CFrame.Angles(0, math.pi, 0)
				end
				if known then
					restLocal = known.rest
					desc.Size = known.size -- rigged before: its current CFrame is a pose, not the rest
				elseif organicRig and v4.scale ~= 1 then
					desc.Size *= v4.scale
					restLocal = CFrame.new(restLocal.Position * v4.scale + Vector3.new(0, v4.soleY * (1 - v4.scale), 0)) * restLocal.Rotation
				end
				if organicRig then
					v4.rest[desc] = { rest = restLocal, size = desc.Size }
				end
				desc.Anchored = false
				if organicRig then
					local tint = v4.skin[string.lower((string.gsub(desc.Name, "[LR]$", "")))]
					local surface = desc:FindFirstChildOfClass("SurfaceAppearance")
					if tint and surface and visual:GetAttribute("KeepTint") ~= true then
						surface.Color = tint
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
				if organicRig and lowerName == "echo_jaw" then
					bone = "jaw"
				elseif organicRig and lowerName == "echo_pelvis" then
					bone = "pelvis"
				elseif organicRig and side ~= "" and string.find(lowerName, "foot") then
					bone = "foot"
				elseif organicRig and side ~= "" and string.find(lowerName, "claws") then
					bone = "claws"
				elseif string.find(lowerName, "eye") then
					bone = "head"
					table.insert(blindEyeParts, desc)
				elseif string.find(lowerName, "head") then
					bone = "head"
					if not headPart then
						headPart = desc
						headRest = restLocal
					end
				elseif string.find(lowerName, "core") then
					bone = "core"
					table.insert(coreParts, desc)
				elseif string.find(lowerName, "body") or lowerName == "echo_torso" then
					bone = "torso"
					if not bodyPart then
						bodyPart = desc
						bodyRest = restLocal
					end
				elseif side ~= "" and (string.find(lowerName, "farm") or string.find(lowerName, "claws")) then
					bone = "farm"
					if string.find(lowerName, "farm") then
						boneHosts["farm" .. side] = { part = desc, rest = restLocal }
					end
				elseif side ~= "" and (string.find(lowerName, "uarm") or string.find(lowerName, "arm")) then
					bone = "uarm" -- uarm or legacy single-piece arm
					boneHosts["uarm" .. side] = { part = desc, rest = restLocal }
				elseif side ~= "" and string.find(lowerName, "thigh") then
					bone = "thigh"
					boneHosts["thigh" .. side] = { part = desc, rest = restLocal }
				elseif side ~= "" and string.find(lowerName, "shin") then
					bone = "shin"
					boneHosts["shin" .. side] = { part = desc, rest = restLocal }
				end

				if not organicRig then
					applyEchoPartShading(desc, lowerName, bone, hasEchoFlesh)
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
				echoAuraBaseBrightness = math.clamp(desc.Brightness * 0.54, 0.52, 0.70)
				echoAuraBaseRange = math.clamp(desc.Range * 0.64, 5.8, 6.8)
			end
		end

		-- Rig v4: the living cue sits inside the flesh, deep in both ear folds and the throat. It answers sound, and from
		-- Act 2 on it stays lit: "it can see now"
		if organicRig and headPart and headRest then
			local k = v4.scale
			for i, spec in ipairs({
				{ Vector3.new(0.36, -0.03, -0.27), Vector3.new(0.05, 0.42, 0.08) },
				{ Vector3.new(-0.35, 0.02, -0.26), Vector3.new(0.05, 0.34, 0.08) },
				{ Vector3.new(0, -0.16, -0.16), Vector3.new(0.14, 0.12, 0.10) },
			}) do
				local em = Instance.new("Part")
				em.Name = "RZ_EchoEmber" .. i
				em.Shape = Enum.PartType.Ball
				em.Size = spec[2] * k
				local mesh = Instance.new("SpecialMesh")
				mesh.MeshType = Enum.MeshType.Sphere
				mesh.Parent = em
				em.Material = Enum.Material.Neon
				em.Transparency = 1
				em.CanCollide, em.CanTouch, em.CanQuery, em.CastShadow, em.Massless = false, false, false, false, true
				local rest = CFrame.new(joints.Neck + spec[1] * k)
				local m = Instance.new("Motor6D")
				m.Name = "RZ_EchoAnimMotor"
				m.Part0, m.Part1 = root, em
				m.C0 = rest
				m.Parent = em
				em.Parent = visual
				table.insert(v4.embers, em)
				table.insert(visualFxInstances, em)
				table.insert(visualJoints, { part = em, motor = m, restLocal = rest, bone = "head", side = "" })
			end
			-- Contact shade: two soft dark discs under each sole, so the feet sit on the floor instead of hovering over it
			v4.shades = {}
			for _, s in ipairs({ "L", "R" }) do
				for i, spec in ipairs({ { 1.45, 1.95, 0.78 }, { 0.95, 1.40, 0.58 } }) do
					local disc = Instance.new("Part")
					disc.Name = "RZ_EchoShade" .. s .. i
					disc.Size = Vector3.new(spec[1], 0.05, spec[2])
					local mesh = Instance.new("SpecialMesh")
					mesh.MeshType = Enum.MeshType.Sphere
					mesh.Parent = disc
					disc.Color = Color3.new(0, 0, 0)
					disc.Material = Enum.Material.SmoothPlastic
					disc.Reflectance = 0
					disc.Transparency = spec[3]
					disc.CanCollide, disc.CanTouch, disc.CanQuery, disc.CastShadow, disc.Massless = false, false, false, false, true
					local m = Instance.new("Motor6D")
					m.Name = "RZ_EchoAnimMotor"
					m.Part0, m.Part1 = root, disc
					m.Parent = disc
					disc.Parent = visual
					table.insert(v4.shades, disc)
					table.insert(visualFxInstances, disc)
					table.insert(visualJoints, { part = disc, motor = m, restLocal = CFrame.new(), bone = "shade", side = s })
				end
			end
			if echoAuraLight then
				echoAuraLight.Enabled = false
			end
			do
				local att = Instance.new("Attachment")
				att.Name = "RZ_EchoEmberAtt"
				att.Position = headRest:PointToObjectSpace(joints.Neck + Vector3.new(0, -0.05, -0.30) * k)
				att.Parent = headPart
				local glow = Instance.new("PointLight")
				glow.Name = "RZ_EchoEmberLight"
				glow.Shadows = false
				glow.Parent = att
				echoAuraLight = glow
				table.insert(visualFxInstances, att)
			end
		end

		-- Build sculpted anatomical replacements rigidly welded to each bone host part (99 sculpted parts total, under 120):
		local torsoHost = bodyPart or root
		local torsoRest = bodyRest or CFrame.new()
		if not organicRig then
			buildShouldersAndNeck(visual, torsoHost, torsoRest, hasEchoFlesh)

			if headPart and headRest then
				buildSculptedHead(visual, headPart, headRest, hasEchoFlesh)
			end

			-- Tapered arms + elbow sinew + 3-segment articulated clawed hands; tapered legs + knee sinew + planted feet
			local mv = if hasEchoFlesh then "RZ_EchoFlesh" else ""
			local limbCol = if hasEchoFlesh then COL_FLESH_LIMB_MV else COL_FLESH_BODY_RAW
			local thighCol = if hasEchoFlesh then COL_FLESH_THIGH_MV else COL_FLESH_THIGH_RAW
			local shinCol = if hasEchoFlesh then COL_FLESH_SHIN_MV else COL_FLESH_SHIN_RAW
			local footCol = if hasEchoFlesh then COL_FLESH_FOOT_MV else COL_FLESH_THIGH_RAW
			local sinewCol = if hasEchoFlesh then COL_FLESH_SINEW_MV else COL_FLESH_NECK_RAW

			for _, sideName in ipairs({ "L", "R" }) do
				local s = if sideName == "L" then 1 else -1
				local sh = joints["Shoulder" .. sideName]
				local el = joints["Elbow" .. sideName]
				local uarmH = boneHosts["uarm" .. sideName]
				if uarmH then
					buildTaperedBone(visual, uarmH.part, uarmH.rest, "RZ_EchoSculpt_UArm" .. sideName, sh, el, 0.38, 0.20, 0.30, true, hasEchoFlesh, limbCol)
				end

				local farmH = boneHosts["farm" .. sideName]
				if farmH then
					local fCenter = farmH.rest.Position
					local rawVec = (fCenter - el) * 2
					local fLen = math.clamp(rawVec.Magnitude, 1.45, 2.40)
					local fDir = if rawVec.Magnitude > 0.01 then rawVec.Unit else Vector3.new(s * 0.08, -0.99, 0.02).Unit
					local wrist = el + fDir * fLen
					buildTaperedBone(visual, farmH.part, farmH.rest, "RZ_EchoSculpt_FArm" .. sideName, el, wrist, 0.28, 0.16, 0.22, false, hasEchoFlesh, limbCol)

					-- Taut flexor sinew strand seated cleanly inside the inner elbow crease across any bend angle
					local eSinA = el + Vector3.new(-s * 0.03, 0.14, -0.12)
					local eSinB = el + Vector3.new(s * 0.02, -0.46, -0.10)
					local eSinCF, eSinLen = cframeAlongY(eSinA, eSinB, Vector3.new(0, 0, -1))
					addSculptPart(
						visual, farmH.part, farmH.rest, "RZ_EchoSculpt_ElbSinew" .. sideName,
						Vector3.new(0.085, eSinLen * 1.08, 0.085), eSinCF, "cylY", Enum.Material.Slate, mv, sinewCol, 0
					)

					-- Gnarled 3-segment articulated hand + curved dark keratin talons welded at exact wrist
					buildArticulatedHand(visual, farmH.part, farmH.rest, sideName, el, wrist, hasEchoFlesh)
				end

				local hip = joints["Hip" .. sideName]
				local knee = joints["Knee" .. sideName]
				local thighH = boneHosts["thigh" .. sideName]
				if thighH then
					buildTaperedBone(visual, thighH.part, thighH.rest, "RZ_EchoSculpt_Thigh" .. sideName, hip, knee, 0.44, 0.24, 0.34, true, hasEchoFlesh, thighCol)
				end

				local shinH = boneHosts["shin" .. sideName]
				if shinH then
					local sCenter = shinH.rest.Position
					local rawLeg = (sCenter - knee) * 2
					local sLen = math.clamp(rawLeg.Magnitude, 1.55, 2.50)
					local sDir = if rawLeg.Magnitude > 0.01 then rawLeg.Unit else Vector3.new(0, -1, 0)
					local ankle = knee + sDir * sLen
					buildTaperedBone(visual, shinH.part, shinH.rest, "RZ_EchoSculpt_Shin" .. sideName, knee, ankle, 0.32, 0.18, 0.23, false, hasEchoFlesh, shinCol)

					-- Posterior hamstring/knee tendon seated cleanly behind the knee crease across crouch bends
					local kSinA = knee + Vector3.new(0, 0.16, 0.14)
					local kSinB = knee + Vector3.new(0, -0.48, 0.13)
					local kSinCF, kSinLen = cframeAlongY(kSinA, kSinB, Vector3.new(0, 0, -1))
					addSculptPart(
						visual, shinH.part, shinH.rest, "RZ_EchoSculpt_KneeSinew" .. sideName,
						Vector3.new(0.095, kSinLen * 1.08, 0.095), kSinCF, "cylY", Enum.Material.Slate, mv, sinewCol, 0
					)

					-- Heel + planted elongated gaunt foot counter-pitched +22 deg so sole sits flush with heel on floor in crouch
					addSculptPart(
						visual, shinH.part, shinH.rest, "RZ_EchoSculpt_Heel" .. sideName,
						Vector3.new(0.24, 0.24, 0.24), CFrame.new(ankle), "ball", Enum.Material.Slate, mv, footCol, 0
					)
					local footCF = CFrame.new(ankle + Vector3.new(0, 0.04, -0.28)) * CFrame.Angles(math.rad(22), math.rad(s * 6), 0)
					addSculptPart(
						visual, shinH.part, shinH.rest, "RZ_EchoSculpt_Foot" .. sideName,
						Vector3.new(0.30, 0.16, 0.78), footCF, "wedge", Enum.Material.Slate, mv, footCol, 0
					)
					local shadowPart = addSculptPart(
						visual, shinH.part, shinH.rest, "RZ_EchoSculpt_ContactShadow" .. sideName,
						Vector3.new(1.12, 0.03, 1.12), footCF * CFrame.new(0, -0.09, 0.02),
						"cylY", Enum.Material.Fabric, "", Color3.fromRGB(4, 3, 3), 0
					)
					shadowPart.Transparency = 0.34
				end
			end

			-- Tightly tucked organic dorsal spine shrouds welded to echo_body
			if coreParts[1] then
				createSpineShrouds(visual, root, torsoHost, torsoRest, coreParts[1], hasEchoFlesh)
			end
		end

		-- Fallback chest aura light if template lacked EchoAura
		if not echoAuraLight then
			local coreHost: BasePart = coreParts[1] or bodyPart or root
			local coreLight = Instance.new("PointLight")
			coreLight.Name = "RZ_EchoCoreLight"
			coreLight.Color = COL_AURA_TEAL
			coreLight.Brightness = 0.60
			coreLight.Range = 6.2
			coreLight.Shadows = false
			coreLight.Parent = coreHost
			echoAuraLight = coreLight
			echoAuraBaseBrightness = 0.60
			echoAuraBaseRange = 6.2
			table.insert(visualFxInstances, coreLight)
		end
	end

	-- 1) Tight chest-cavity cyan bounce (-Z = front): lights adjacent ribs, sternum, and coiled inner forearms
	local oldChestAtt = root:FindFirstChild("RZ_EchoChestAtt")
	if oldChestAtt then
		oldChestAtt:Destroy()
	end
	local chestAtt = Instance.new("Attachment")
	chestAtt.Name = "RZ_EchoChestAtt"
	local drop = if organicRig then ORGANIC_DROP else 0
	chestAtt.Position = Vector3.new(-IDLE_TORSO_ROLL * 2.0, 2.88 - drop - IDLE_CROUCH * 0.85, -1.02 - IDLE_LEAN * 1.45)
	chestAtt.Parent = root
	echoChestAtt = chestAtt
	table.insert(visualFxInstances, chestAtt)

	local chestLight = Instance.new("PointLight")
	chestLight.Name = "RZ_EchoChestLight"
	chestLight.Color = COL_CHEST_TEAL
	chestLight.Brightness = 1.60
	chestLight.Range = 7.2
	chestLight.Shadows = false
	chestLight.Parent = chestAtt
	echoChestLight = chestLight
	table.insert(visualFxInstances, chestLight)

	-- 2) Soft lower-jaw acoustic bounce (Range 3.0): catches fissured chin/jaw without brightening the slit into a sticker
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
	local desiredFaceWorld = root.CFrame:PointToWorldSpace(joints.Neck + Vector3.new(0, 0.68, -1.00))
	faceAtt.Position = if organicRig and headRest
		then headRest:PointToObjectSpace(joints.Neck + Vector3.new(0.35, 1.05, -1.75))
		else faceHost.CFrame:PointToObjectSpace(desiredFaceWorld)
	faceAtt.Parent = faceHost
	table.insert(visualFxInstances, faceAtt)

	local faceLight = Instance.new("PointLight")
	faceLight.Name = "RZ_EchoFaceLight"
	faceLight.Color = COL_FACE_GLOW_COLD
	faceLight.Brightness = 0.65
	faceLight.Range = 3.0
	faceLight.Shadows = false
	faceLight.Parent = faceAtt
	echoFaceLight = faceLight
	table.insert(visualFxInstances, faceLight)

	-- 3) High 3/4 directional rim light: carves chiaroscuro highlights on skull, shoulders, outer ribs, and damp claws at range
	local oldCrownAtt = root:FindFirstChild("RZ_EchoCrownRimAtt")
	if oldCrownAtt then
		oldCrownAtt:Destroy()
	end
	local crownAtt = Instance.new("Attachment")
	crownAtt.Name = "RZ_EchoCrownRimAtt"
	crownAtt.Position = Vector3.new(1.5, 5.8 - drop - IDLE_CROUCH * 0.85, -0.45 - IDLE_LEAN * 1.4)
	crownAtt.Parent = root
	echoCrownAtt = crownAtt
	table.insert(visualFxInstances, crownAtt)

	local crownRim = Instance.new("PointLight")
	crownRim.Name = "RZ_EchoCrownRim"
	crownRim.Color = COL_CROWN_RIM_COLD
	crownRim.Brightness = 1.75
	crownRim.Range = 9.5
	crownRim.Shadows = false
	crownRim.Parent = crownAtt
	echoCrownRimLight = crownRim
	table.insert(visualFxInstances, crownRim)

	-- 4) Silhouette separation backlight (+Z behind Echo): paints a faint cold pool onto the wall/floor behind the Echo
	-- so its tall hunched silhouette reads cleanly at range (00) without flatly lighting the front
	local oldBackAtt = root:FindFirstChild("RZ_EchoBacklightAtt")
	if oldBackAtt then
		oldBackAtt:Destroy()
	end
	local backAtt = Instance.new("Attachment")
	backAtt.Name = "RZ_EchoBacklightAtt"
	backAtt.Position = Vector3.new(0, 3.3 - drop - IDLE_CROUCH * 0.7, 2.8)
	backAtt.Parent = root
	echoBackAtt = backAtt
	table.insert(visualFxInstances, backAtt)

	local backLight = Instance.new("PointLight")
	backLight.Name = "RZ_EchoBacklight"
	backLight.Color = COL_BACKLIGHT_COLD
	backLight.Brightness = 1.25
	backLight.Range = 14.5
	backLight.Shadows = false
	backLight.Parent = backAtt
	echoBackLight = backLight
	table.insert(visualFxInstances, backLight)

	-- v4: two small pale fills, one ahead of the raised hand and one low ahead of the feet, so neither sinks into black
	v4.handLight, v4.footLight = nil, nil
	if organicRig then
		for _, key in ipairs({ "handLight", "footLight" }) do
			local att = Instance.new("Attachment")
			att.Name = if key == "handLight" then "RZ_EchoHandFillAtt" else "RZ_EchoFootFillAtt"
			att.Position = if key == "handLight" then v4.handPos else Vector3.new(0.2, v4.soleY + 1.5, -2.3)
			att.Parent = root
			table.insert(visualFxInstances, att)
			local fill = Instance.new("PointLight")
			fill.Name = if key == "handLight" then "RZ_EchoHandFill" else "RZ_EchoFootFill"
			fill.Color = Color3.fromRGB(190, 188, 182)
			fill.Brightness = 0
			fill.Range = if key == "handLight" then 3.6 else 4.8
			fill.Shadows = false
			fill.Parent = att
			table.insert(visualFxInstances, fill)
			v4[key] = fill
		end
	end

	-- 4) Organic near-chest acoustic motes (tiny pale-teal specks drifting off chest core; zero leg haze, never rings/outlines)
	local oldMotesAtt = root:FindFirstChild("RZ_EchoMotesAtt")
	if oldMotesAtt then
		oldMotesAtt:Destroy()
	end
	local oldWispAtt = root:FindFirstChild("RZ_EchoWispAtt")
	if oldWispAtt then
		oldWispAtt:Destroy()
	end
	local motesAtt = Instance.new("Attachment")
	motesAtt.Name = "RZ_EchoMotesAtt"
	motesAtt.Position = Vector3.new(0, 2.8 - drop - IDLE_CROUCH * 0.85, -0.45 - IDLE_LEAN * 0.55)
	motesAtt.Parent = root
	table.insert(visualFxInstances, motesAtt)

	local motes = Instance.new("ParticleEmitter")
	motes.Name = "RZ_EchoCoreMotes"
	motes.Color = SEQ_MOTE_PATROL
	motes.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.025),
		NumberSequenceKeypoint.new(0.45, 0.055),
		NumberSequenceKeypoint.new(1, 0),
	})
	motes.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.2, 0.36),
		NumberSequenceKeypoint.new(0.75, 0.64),
		NumberSequenceKeypoint.new(1, 1),
	})
	motes.Lifetime = NumberRange.new(0.9, 1.7)
	motes.Speed = NumberRange.new(0.18, 0.55)
	motes.SpreadAngle = Vector2.new(180, 180)
	motes.Drag = 2.4
	motes.LightEmission = 0.58
	motes.LightInfluence = 0.42
	motes.Rate = 5
	motes.Enabled = false
	motes.Parent = motesAtt
	echoMotesEmitter = motes
	echoParticlesMode = "patrol"
	table.insert(visualFxInstances, motes)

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

	-- 1) Chest/spine translucent organ glow: recessed bioluminescent teal (kills flat sticker look; flares on noise/chase)
	local coreColor: Color3
	local coreTrans: number
	if isHostile then
		local t = if reduced then 0.5 else (0.25 + 0.75 * pulseWave)
		coreColor = COL_CORE_CHASE_LO:Lerp(COL_CORE_CHASE_HI, t)
		coreTrans = 0.16
	else
		local baseHot = math.clamp(0.22 + pulseWave * 0.42 + (if isInvestigate then 0.25 else 0), 0, 1)
		local calmColor = COL_CORE_CRISP_LO:Lerp(COL_CORE_CRISP_HI, baseHot)
		coreColor = calmColor:Lerp(COL_CORE_ALERT_HI, math.clamp(noiseFlare * 0.85, 0, 1))
		coreTrans = math.clamp(0.36 - noiseFlare * 0.18 - (if isInvestigate then 0.08 else 0) - pulseWave * 0.04, 0.18, 0.40)
	end
	for _, part in ipairs(coreParts) do
		if part.Parent then
			part.Color = coreColor
			part.Transparency = coreTrans
		end
	end

	local drop = if organicRig then ORGANIC_DROP else 0
	-- 2) Tight chest-cavity cyan bounce: lights adjacent protruding ribs, sternum, and coiled inner forearms (no leg wash)
	local lightsVisible = viewerDist < 85
	if echoChestAtt and echoChestAtt.Parent then
		echoChestAtt.Position = Vector3.new(-pose.torsoRoll * 2.0, 2.88 - drop - pose.crouch * 0.85, -1.02 - pose.lean * 1.45)
		if organicRig then
			-- the raised hand passes in front of the chest light and went black: hold the light out ahead of it
			-- (only while it reaches: held out in front of a standing Echo it drew hard metallic lines down the ribs)
			echoChestAtt.Position = echoChestAtt.Position:Lerp(
				CFrame.Angles(0, v4.aim, 0) * Vector3.new(0, v4.soleY + 6.4, -6.9),
				math.clamp(math.max(v4.drive, v4.grab), 0, 1)
			)
		end
	end
	if echoChestLight and echoChestLight.Parent then
		echoChestLight.Enabled = lightsVisible
		if lightsVisible then
			if isHostile then
				echoChestLight.Color = if organicRig then Color3.fromRGB(214, 142, 130) else COL_CHASE_LIGHT
				echoChestLight.Brightness = (if reduced then 2.35 else (2.20 + pulseWave * 0.55)) * lightMul.Chest * (if organicRig then 2.2 else 1)
				echoChestLight.Range = if organicRig then 8.5 else 10.0
			else
				local alertBoost = noiseFlare * 0.65 + (if isInvestigate then 0.25 else 0)
				local breath = if reduced then 0.03 else (pulseWave * 0.20 - 0.07)
				echoChestLight.Color = COL_CHEST_TEAL:Lerp(COL_CHEST_TEAL_HI, math.clamp(noiseFlare * 0.70, 0, 1))
				echoChestLight.Brightness = (1.60 + alertBoost + breath) * lightMul.Chest
				echoChestLight.Range = 7.2 + noiseFlare * 1.2 + (if isInvestigate then 0.5 else 0)
			end
		end
	end

	-- 3) Core / recessed dorsal spine EchoAura light: restrained deep teal so spine reads as recessed anatomy
	if echoAuraLight and echoAuraLight.Parent then
		echoAuraLight.Enabled = lightsVisible
		if organicRig then
			-- Ear-fold and throat ember: silent and dark while blind, flares with what it hears, steady cyan once it can
			-- see (Act 2), hot red in Act 3 and in a chase. Reduce Flashing: no pulse, slow fades only
			local seen = sightStage >= 1 or isHostile
			local level = if isHostile then 0.85 elseif seen then 0.66 + 0.34 * noiseFlare else 0.05 + 0.80 * noiseFlare
			if not reduced and level > 0.1 then
				level += (pulseWave - 0.5) * 0.16
			end
			v4.ember += (level - v4.ember) * (1 - math.exp(-(if reduced then 1.5 elseif level > v4.ember then 14 else 3) * dt))
			local col = if isHostile then COL_ORBIT_ACT3 elseif seen then COL_ORBIT_ACT2 else COL_CHEST_TEAL_HI
			-- The slits are a few pixels wide past 20 studs, so they swell with distance to keep the cue readable
			local far = math.clamp((viewerDist - 12) / 18, 0, 1)
			local swell = Vector3.new(1 + 1.5 * far, 1 + 0.15 * far, 1 + 0.8 * far)
			for i, em in ipairs(v4.embers) do
				em.Color = col
				em.Transparency = 1 - math.clamp(v4.ember, 0, 1) * ((if isHostile then 0.24 else 0.75) - 0.12 * far) -- lit from within, never a flat lamp
				if i == 3 and pose.jaw > 0.30 then
					em.Transparency = 1 -- behind an open mouth the throat ember is a visible ball: leave only its light
				end
				local mesh = em:FindFirstChildOfClass("SpecialMesh")
				if mesh then
					mesh.Scale = swell
				end
			end
			echoAuraLight.Color = col
			echoAuraLight.Brightness = (3.2 + math.clamp(viewerDist - 10, 0, 40) * 0.22) * v4.ember -- holds the read at 30 studs
			echoAuraLight.Range = 2.6 + 0.8 * v4.ember + math.clamp(viewerDist - 10, 0, 40) * 0.03
		elseif lightsVisible then
			local baseB = math.clamp(echoAuraBaseBrightness, 0.52, 0.70)
			local baseR = math.clamp(echoAuraBaseRange, 5.8, 6.8)
			if isHostile then
				echoAuraLight.Color = COL_DANGER_RED
				echoAuraLight.Brightness = (if reduced then (baseB * 1.60) else (baseB * (1.45 + pulseWave * 0.45))) * lightMul.Aura
				echoAuraLight.Range = baseR + 2.0
			else
				local breath = if reduced then 0.02 else (pulseWave * 0.10 - 0.04)
				echoAuraLight.Color = COL_AURA_TEAL:Lerp(COL_CHEST_TEAL_HI, math.clamp(noiseFlare * 0.55, 0, 1))
				echoAuraLight.Brightness = (baseB + noiseFlare * 0.38 + (if isInvestigate then 0.14 else 0) + breath) * lightMul.Aura
				echoAuraLight.Range = baseR + noiseFlare * 0.8
			end
		end
	end

	-- 4) Soft lower-jaw acoustic bounce (Range 3.0): subtly catches fissured chin/jaw without brightening dark crown or slit
	if echoFaceLight and echoFaceLight.Parent then
		local faceOn = viewerDist < 76
		echoFaceLight.Enabled = faceOn
		if faceOn then
			if isHostile then
				-- v4: a pale, steady fill keeps the brow and cheeks out of the red grade; it lights skin, it does not glow
				echoFaceLight.Color = if organicRig then Color3.fromRGB(206, 184, 174) else COL_FACE_GLOW_CHASE
				echoFaceLight.Brightness = (if organicRig then 2.30 elseif reduced then 1.40 else (1.30 + pulseWave * 0.28)) * lightMul.Face
				echoFaceLight.Range = if organicRig then 4.6 else 3.8
			else
				local breath = if reduced then 0.0 else (pulseWave * 0.10 - 0.03)
				echoFaceLight.Color = if organicRig then Color3.fromRGB(178, 188, 186) else COL_FACE_GLOW_COLD
				echoFaceLight.Brightness = (0.65 + noiseFlare * 0.35 + (if isInvestigate then 0.14 else 0) + breath) * lightMul.Face * (if organicRig then 2.0 else 1)
				echoFaceLight.Range = (if organicRig then 4.4 else 3.0) + noiseFlare * 0.35
			end
		end
	end

	if v4.handLight and v4.footLight and v4.handLight.Parent and v4.footLight.Parent then
		local near = math.clamp((44 - viewerDist) / 8, 0, 1)
		v4.handLight.Enabled, v4.footLight.Enabled = near > 0, near > 0
		if near > 0 then
			v4.handLight.Parent.Position = v4.handPos
			v4.handLight.Brightness = near * ((if isHostile then 1.5 else 1.1) + 1.4 * v4.grab)
			v4.handLight.Range = 3.6 + 3.2 * v4.grab -- both hands in a grab
			v4.footLight.Brightness = near * 0.8
		end
	end

	-- 5) High 3/4 directional rim light: sculpts skull, shoulders, outer ribs, and damp claws so silhouette reads at range
	if echoCrownAtt and echoCrownAtt.Parent then
		echoCrownAtt.Position = if organicRig
			then v4.headPos + Vector3.new(1.15, 0.85, 1.55) -- behind the shoulder: only a thin edge faces the viewer
			else Vector3.new(1.5, 5.8 - drop - pose.crouch * 0.85, -0.45 - pose.lean * 1.4)
	end
	if echoCrownRimLight and echoCrownRimLight.Parent then
		local rimOn = viewerDist < 85
		echoCrownRimLight.Enabled = rimOn
		if rimOn then
			if isHostile then
				echoCrownRimLight.Color = if organicRig then COL_CROWN_RIM_COLD else COL_CROWN_RIM_CHASE -- v4: pale edge survives the red grade
				echoCrownRimLight.Brightness = (if reduced then 2.15 else (2.00 + pulseWave * 0.40)) * lightMul.Crown * (if organicRig then 1.4 else 1)
				echoCrownRimLight.Range = 10.2
			else
				local breath = if reduced then 0.0 else (pulseWave * 0.14 - 0.05)
				echoCrownRimLight.Color = COL_CROWN_RIM_COLD
				echoCrownRimLight.Brightness = (1.75 + noiseFlare * 0.35 + (if isInvestigate then 0.20 else 0) + breath) * lightMul.Crown
				echoCrownRimLight.Range = 9.5 + noiseFlare * 0.9
			end
		end
	end

	-- 6) Silhouette separation backlight (+Z behind Echo): dimly lights the corridor wall/floor behind the Echo at range (00)
	if echoBackAtt and echoBackAtt.Parent then
		echoBackAtt.Position = Vector3.new(0, 3.3 - drop - pose.crouch * 0.7, 2.8)
	end
	if echoBackLight and echoBackLight.Parent then
		echoBackLight.Enabled = lightsVisible
		if lightsVisible then
			if isHostile then
				echoBackLight.Color = COL_BACKLIGHT_CHASE
				echoBackLight.Brightness = (if reduced then 1.65 else (1.55 + pulseWave * 0.35)) * lightMul.Back
				echoBackLight.Range = 16.0
			else
				local breath = if reduced then 0.0 else (pulseWave * 0.10 - 0.04)
				echoBackLight.Color = COL_BACKLIGHT_COLD
				echoBackLight.Brightness = (1.25 + noiseFlare * 0.28 + (if isInvestigate then 0.15 else 0) + breath) * lightMul.Back
				echoBackLight.Range = 14.5 + noiseFlare * 1.2
			end
		end
	end

	-- Keep flat sawtooth echo_eyes permanently hidden; drive sculpted sunken orbital hollows across Act 1/2/3
	for _, eyePart in ipairs(blindEyeParts) do
		if eyePart.Parent then
			eyePart.Transparency = 1
		end
	end
	for _, orb in ipairs(orbitalSocketParts) do
		if orb.Parent then
			if sightStage <= 0 then
				orb.Material = Enum.Material.Slate
				orb.Color = COL_CAVITY_DARK
			elseif sightStage == 1 then
				orb.Material = Enum.Material.Neon
				orb.Color = COL_ORBIT_ACT2
			else
				orb.Material = Enum.Material.Neon
				orb.Color = COL_ORBIT_ACT3
			end
		end
	end

	-- 6) Organic near-chest acoustic motes (zero cyan leg haze, zero geometric rings or outlines)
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
			local baseRate = if isHostile then 22 elseif isAlert then 14 else 5
			echoMotesEmitter.Rate = if reduced then math.max(2, math.floor(baseRate * 0.45)) else baseRate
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
	local now = os.clock()
	if now - v4.noiseAt >= 0.1 then
		v4.noiseAt = now
		v4.noise, v4.noisePos = sampleHeardNoise(pos)
		v4.prey = if organicRig and (isChase or st == "Capture") then v4.findPrey(pos) else nil
	end
	local rawHeardNoise, heardPos = v4.noise, v4.noisePos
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

	-- Per-state pose targets (coiled asymmetric predator baseline at idle/zero velocity; cancels A-pose splay)
	local tCrouch, tLean, tHeadPitch, tHeadYaw, tHeadRoll = IDLE_CROUCH, IDLE_LEAN, IDLE_HEAD_PITCH, IDLE_HEAD_YAW, IDLE_HEAD_ROLL
	local tArmFwd, tArmOutL, tArmOutR, tElbow, tArmSwing, tLunge, tReachR = IDLE_ARM_FWD, IDLE_ARM_OUT_L, IDLE_ARM_OUT_R, IDLE_ELBOW, 0.30, 0, 0
	local tArmL, tArmR, tElbL, tElbR = IDLE_ARM_L, IDLE_ARM_R, IDLE_ELB_L, IDLE_ELB_R
	local tElbRollL, tElbRollR = IDLE_ELB_ROLL_L, IDLE_ELB_ROLL_R
	local tStanceL, tStanceR = IDLE_STANCE_L, IDLE_STANCE_R
	local tTorsoYaw, tTorsoRoll, tSway = IDLE_TORSO_YAW, IDLE_TORSO_ROLL, IDLE_SWAY
	if isCapture then
		tCrouch, tLean, tHeadPitch, tHeadYaw, tHeadRoll = 0.55, 0.55, -0.15, 0, 0
		tArmFwd, tArmOutL, tArmOutR, tElbow, tArmSwing, tLunge = 1.45, 0.25, 0.25, 0.15, 0, 0.9
		tArmL, tArmR, tElbL, tElbR = 0, 0, 0, 0
		tElbRollL, tElbRollR = -0.18, 0.18
		tStanceL, tStanceR = 0, 0
		tTorsoYaw, tTorsoRoll, tSway = 0, 0, 0
	elseif isChase then
		tCrouch, tLean, tHeadPitch, tHeadYaw, tHeadRoll = 0.75, 0.52, 0.22, 0, 0.12
		tArmFwd, tArmOutL, tArmOutR, tElbow, tArmSwing = 0.85, 0.14, 0.14, 0.48, 0.22
		tArmL, tArmR, tElbL, tElbR = 0, 0, 0, 0
		tElbRollL, tElbRollR = -0.22, 0.22
		tStanceL, tStanceR = 0, 0
		tTorsoYaw, tTorsoRoll, tSway = 0, 0.05, 0
	elseif isInvestigate then
		tCrouch, tLean, tHeadPitch = 0.50, 0.38, 0.10
		tHeadYaw = math.sin(idleClock * (if isLost then 2.3 else 0.9)) * (if isLost then 0.75 else 0.55)
		tHeadRoll = 0.24 + math.sin(idleClock * 0.6) * 0.08
		tArmFwd, tArmOutL, tArmOutR, tElbow, tArmSwing, tReachR = 0.16, -0.06, 0.02, 0.50, 0.2, 0.45
		tArmL, tArmR, tElbL, tElbR = -0.04, 0.12, 0, 0.18
		tElbRollL, tElbRollR = -0.08, 0.12
		tStanceL, tStanceR = if moving then 0 else -0.18, if moving then 0 else 0.18
		tTorsoYaw, tTorsoRoll, tSway = -math.rad(10), math.rad(5), -0.06
	elseif moving then
		-- stalking patrol walk: hunched, elbows coiled forward-downward, zero A-pose splay
		tCrouch, tLean, tHeadPitch, tHeadYaw, tHeadRoll = 0.40, 0.28, 0.08, 0.06, 0.12
		tArmFwd, tArmOutL, tArmOutR, tElbow, tArmSwing = 0.12, -0.06, -0.04, 0.44, 0.38
		tArmL, tArmR, tElbL, tElbR = 0, 0.08, 0, 0.10
		tElbRollL, tElbRollR = -0.08, 0.08
		tStanceL, tStanceR = 0, 0
		tTorsoYaw, tTorsoRoll, tSway = -math.rad(5), math.rad(4), 0
	else
		-- standing predatory idle: coiled 3/4 hunch, crooked arms, staggered stance, subtle listening drift
		tHeadYaw = IDLE_HEAD_YAW + math.sin(idleClock * 0.37) * 0.12
		tHeadRoll = IDLE_HEAD_ROLL + math.sin(idleClock * 0.23) * 0.07
	end

	-- Rig v4 extras: jaw, wrist, and arm targets for its longer forearms (claws must not mask the face up close)
	local tJaw, tWrist = 0.03 + smoothHeardNoise * 0.22, -0.18
	local wideL, wideR, hipRoll, kneeL, kneeR, drive, ikL, ikR, crane, grab = 0, 0, 0, 0, 0, 0, 0, 0, 0.10, 0
	local calm = organicRig and not isChase and not isCapture -- patrol, listening, searching: hunched, uneven, slow
	local slump = 0 -- how far one shoulder hangs below the other (radians, after the hips have shifted)
	if organicRig then
		v4.shrugTarget = 0.12
		wideL, wideR = 0.05, 0.05
		if isCapture then
			-- both hands raised in front of the prey, fingers closing toward the face (arm targets below)
			tArmFwd, tArmOutL, tArmOutR, tElbow = 0.74, 0.08, 0.08, 0.80
			tElbRollL, tElbRollR = -0.25, 0.25
			tHeadPitch, tCrouch, tLean, tLunge, crane = 0, 0.50, 0.66, 0.55, 0.15
			tStanceL, tStanceR = 0.21, -0.15
			tJaw, tWrist = 0.98, -0.30
			v4.shrugTarget = 0.20
			ikL, ikR, grab = 1, 1, 1
		elseif isChase then
			-- a sprint at the prey: chest low, face level with the mouth open, both arms spread with hooked claws, knees driving high
			tCrouch, tLean, tHeadPitch, tHeadRoll, crane = 1.15, 1.00, 0.22, 0.10, 0.28
			tArmFwd, tArmOutL, tArmOutR, tElbow, tArmSwing = 0.30, 0.42, 0.10, 0.30, 0.45
			tArmL, tElbL = -0.25, 0.75
			tElbRollL, tElbRollR = -0.45, 0
			tTorsoRoll = 0
			tJaw = 0.85 + (if reduced then 0 else 0.10 * math.sin(idleClock * 7.3))
			tWrist = -0.15
			v4.shrugTarget = 0.18
			wideL, wideR, kneeL, kneeR = 0.14, 0.14, 0.20, 0.20
			drive, ikL, ikR = 1, 1, 1
		elseif isInvestigate then
			tCrouch, tLean, tHeadPitch, tArmOutR = 0.72, 0.70, -0.08, 0.08
			tReachR, tWrist = 0.55, -0.50
			tJaw += 0.10
			slump, kneeL, kneeR, wideR = 0.20, 0.18, 0.28, 0.12
			if not moving then
				tStanceL, tStanceR, tSway = -0.06, 0.20, 0.18
				wideR, hipRoll, kneeR = 0.24, -0.13, 0.40
			end
		elseif moving then
			-- back bent, head hung low ahead of it, one long arm trailing near the floor and the other half drawn up
			tCrouch, tLean, tHeadPitch, tTorsoYaw = 0.72, 0.74, -0.14, -0.12
			slump, kneeL, kneeR, wideL, wideR = 0.22, 0.20, 0.32, 0.08, 0.15
			tArmFwd, tArmOutL, tArmOutR = 0.10, 0.08, 0.12
			tArmR, tElbR, tElbRollR = 0.18, 0.50, 0.18
		else
			-- weight sunk into one hip, the other foot forward and turned out, one hand held tense in mid-air
			tCrouch, tLean, tHeadPitch = 0.80, 0.80, -0.14
			tStanceL, tStanceR, tSway, slump = -0.045, 0.26, 0.20, 0.27
			wideL, wideR, hipRoll, kneeL, kneeR = -0.04, 0.30, -0.16, 0.22, 0.50
			tArmOutL, tElbow = 0.10, 0.55
			tReachR, tWrist, tArmOutR, tElbRollR = 0.40, -0.58, 0.40, 0.14
			ikR = 1 -- the free hand hangs out ahead of it, claw hooked (arm targets below)
		end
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
		if a.armOut ~= nil then
			tArmOutL = a.armOut - 0.10
			tArmOutR = a.armOut - 0.04
		end
		tElbow = a.elbow or tElbow
		tArmL, tArmR = a.armL, a.armR
		tElbL, tElbR = a.elbL, a.elbR
		tTorsoYaw = a.torsoYaw
		tSway = a.sway
		if organicRig then
			if a.headPitch and idleAct ~= "Crouch" then
				tHeadPitch = a.headPitch - 0.20
			end
			if idleAct ~= "Still" then
				ikR = 0
				tReachR, tWrist = 0, -0.18
			end
			if idleAct == "Fidget" then
				-- longer forearm: keep the claw beside the face with the hand curled over, not waving above the head
				tArmR, tElbR, tWrist = math.min(a.armR, 0.60), a.elbR - 0.30, -0.90
			elseif idleAct == "Crouch" then
				tArmFwd, tElbow = tArmFwd - 0.18, tElbow * 0.60 -- claws down on the floor (the floor clamp stops them there)
				tWrist = 0.35
			end
		end

		-- claw scrape sound on each dig stroke
		local beat = math.floor(actT * 6.5 / math.pi)
		if a.dig and beat ~= lastDigBeat then
			lastDigBeat = beat
			AudioController.Play3DOnPart("EchoFootstep", root, 6, 40, 0.22, 1.5 + math.random() * 0.3)
		end
	end

	-- The slump is measured against level hips, so cancel the lean-back that every hip shift adds
	local shift = 0
	if calm then
		tTorsoRoll = slump + tSway * 0.6
		shift = if moving then 0 else 0.10 * math.sin(idleClock * 0.55)
	end

	-- Blind hunter acoustic head cock toward nearby player noise
	local listeningToSound = (listenHoldTimer > 0) and not isChase and not isCapture
	if listeningToSound then
		local soundTension = math.clamp(math.max(smoothHeardNoise, (listenHoldTimer / 1.1) * 0.5), 0, 1)
		local earTilt = (if listenTargetYaw >= 0 then 1 else -1) * 0.26 + 0.08
		tHeadYaw = tHeadYaw + (listenTargetYaw - tHeadYaw) * soundTension
		tHeadRoll = tHeadRoll + (earTilt - tHeadRoll) * soundTension
	end

	-- Rig v4 hunts by ear: it snaps the side of its head to a sound, freezes, corrects, freezes again
	local frozen = false
	if organicRig and not isChase and not isCapture and (listeningToSound or act == nil) then
		frozen = not moving
		v4.sacT -= dt
		if listeningToSound and math.abs(shortestAngleDiff(v4.sacBearing, listenTargetYaw)) > 0.40 then
			v4.sacT = math.min(v4.sacT, 0.08)
		end
		if v4.sacT <= 0 then
			local jitter = math.random() * 2 - 1
			if listeningToSound then
				v4.sacBearing = listenTargetYaw
				local ear = if listenTargetYaw >= 0 then 1 else -1
				v4.sacYaw = math.clamp(listenTargetYaw - ear * 1.15, -0.95, 0.95) + jitter * 0.09
				v4.sacRoll = ear * 0.42 + jitter * 0.06
				v4.sacPitch = -0.08 + math.random() * 0.10 -- a sound lifts the hanging head a little
				v4.sacT = 0.45 + math.random() * 0.75
			else
				v4.sacYaw = (if moving then 0.35 else 0.50) * jitter
				v4.sacRoll = (if jitter >= 0 then 1 else -1) * (if moving then 0.16 + math.random() * 0.14 else 0.36 + math.random() * 0.14)
				v4.sacPitch = -0.22 + math.random() * 0.12
				v4.sacT = 1.2 + math.random() * 1.9
			end
			v4.sacHand = (math.random() * 2 - 1) * (if reduced then 0.04 else 0.11)
		end
		tHeadYaw, tHeadRoll, tHeadPitch = v4.sacYaw, v4.sacRoll, v4.sacPitch
		tArmR += v4.sacHand
	end

	local bodyRate = if isCapture then 14 elseif act then act.bodyRate elseif calm then 3.5 else 6
	local headRate = if organicRig and (frozen or listeningToSound) then (if reduced then 8 else 24)
		elseif listeningToSound then (if reduced then 8 else 15) elseif act then act.headRate elseif calm then 6 else bodyRate
	local poseAlpha = 1 - math.exp(-bodyRate * dt)
	local headAlpha = 1 - math.exp(-headRate * dt)
	local limbAlpha = 1 - math.exp(-(if act then math.max(bodyRate, 9) else math.min(bodyRate, 6)) * dt)
	local poseAny = pose :: any
	local function blendLimb(key: string, target: number)
		poseAny[key] += (target - poseAny[key]) * limbAlpha
	end
	blendLimb("armL", tArmL)
	blendLimb("armR", tArmR)
	blendLimb("elbL", tElbL)
	blendLimb("elbR", tElbR)
	blendLimb("elbRollL", tElbRollL)
	blendLimb("elbRollR", tElbRollR)
	blendLimb("legL", if act then act.legL else 0)
	blendLimb("legR", if act then act.legR else 0)
	blendLimb("stanceL", tStanceL)
	blendLimb("stanceR", tStanceR)
	blendLimb("torsoYaw", tTorsoYaw)
	blendLimb("torsoRoll", tTorsoRoll)
	blendLimb("sway", tSway)
	blendLimb("wrist", tWrist)
	v4.shift += (shift - v4.shift) * (1 - math.exp(-3 * dt))
	pose.jaw += (tJaw - pose.jaw) * (1 - math.exp(-(if isCapture then 22 elseif isChase then 12 else 5) * dt))
	pose.breathAmt += ((if act then act.breathAmt elseif frozen then 0.25 else 1) - pose.breathAmt) * poseAlpha
	if organicRig then
		-- Low ceilings and door heads: look up above the body and one stride ahead, then stoop under them
		if now - v4.ceilAt > 0.15 then
			v4.ceilAt = now
			local ahead = if moving then smoothVelDir * 2.6 else root.CFrame.LookVector * 1.2
			local clear = 99
			for _, o in ipairs({ pos, pos + ahead }) do
				local hit = workspace:Raycast(o, Vector3.new(0, 9, 0), v4.ceilParams)
				if hit then
					clear = math.min(clear, hit.Position.Y - pos.Y)
				end
			end
			v4.clear, v4.probe = clear, true
			local front = workspace:Raycast(pos + Vector3.new(0, 2.2, 0), root.CFrame.LookVector * 5, v4.wallParams)
			v4.roomGoal = if front then math.clamp((front.Distance - 1.3) / 2.9, 0, 1) else 1
			local skip: { Instance } = { echoModel :: Instance }
			for _, p in ipairs(Players:GetPlayers()) do
				if p.Character then
					table.insert(skip, p.Character)
				end
			end
			v4.wallParams.FilterDescendantsInstances = skip
			v4.duckTarget = math.clamp(v4.headTop + v4.duck + 0.25 - clear, 0, 1.9)
		end
		v4.duck += (v4.duckTarget - v4.duck) * (1 - math.exp(-7 * dt))
		-- face to a wall: stand up straight instead of leaning head and arms through it
		v4.room += (v4.roomGoal - v4.room) * (1 - math.exp(-10 * dt))
		tLean *= v4.room ^ (if isChase then 2.5 else 1) -- the deep lunge has to give way sooner
		tLunge *= v4.room
		tArmFwd *= v4.room
		if calm then -- close to a wall the long arms hang straight down instead of through it
			tElbow *= v4.room * v4.room
		end
		crane = (if calm then 0.24 else crane) * v4.room
		v4.shrug += (v4.shrugTarget - v4.shrug) * poseAlpha
		for key, target in pairs({ wideL = wideL, wideR = wideR, hipRoll = hipRoll, kneeL = kneeL, kneeR = kneeR, drive = drive, ikL = ikL, ikR = ikR, crane = crane, craneUp = if calm then 0.15 else 0.62, flat = if calm then 1 else 0, grab = grab }) do
			v4[key] += (target - v4[key]) * poseAlpha
		end
		-- Face the prey: the chest turns as far as a spine can, the head takes the rest
		local bearing = 0
		if v4.prey then
			local at = root.CFrame:PointToObjectSpace(v4.prey)
			if at.X * at.X + at.Z * at.Z > 1 then
				bearing = shortestAngleDiff(relYaw, math.atan2(-at.X, -at.Z))
				bearing = if math.abs(bearing) > 2.2 then 0 else bearing -- behind it: keep running
			end
		end
		local aim = math.clamp(bearing, -0.60, 0.60)
		local turn = 1 - math.exp(-9 * dt)
		v4.aim += (aim - v4.aim) * turn
		v4.look += (math.clamp(bearing - aim, -0.70, 0.70) - v4.look) * turn
	end
	pose.crouch += (tCrouch - pose.crouch) * poseAlpha
	pose.lean += (tLean - pose.lean) * poseAlpha
	pose.headPitch += (tHeadPitch - pose.headPitch) * headAlpha
	pose.headYaw += (tHeadYaw - pose.headYaw) * headAlpha
	pose.headRoll += (tHeadRoll - pose.headRoll) * headAlpha
	pose.armFwd += (tArmFwd - pose.armFwd) * poseAlpha
	pose.armOutL += (tArmOutL - pose.armOutL) * poseAlpha
	pose.armOutR += (tArmOutR - pose.armOutR) * poseAlpha
	pose.elbow += (tElbow - pose.elbow) * poseAlpha
	pose.armSwing += (tArmSwing - pose.armSwing) * poseAlpha
	pose.lunge += (tLunge - pose.lunge) * poseAlpha
	pose.reachR += (tReachR - pose.reachR) * poseAlpha

	-- Gait phase: advance so stride length roughly matches ground speed (minimises foot sliding)
	gaitWeight += ((if moving then 1 else 0) - gaitWeight) * (1 - math.exp(-8 * dt))
	local legLen = math.max(2, (joints.HipL - joints.KneeL).Magnitude * 2)
	local tGaitAmp = if organicRig then 0.36 + speedNorm * 0.62 else 0.32 + speedNorm * 0.38
	pose.gaitAmp += (tGaitAmp - pose.gaitAmp) * (if calm and act == nil then 1 - math.exp(-6 * dt) else poseAlpha)
	local cycleLen = math.max(2, 4 * legLen * math.sin(pose.gaitAmp) * 0.85)
	-- Rig v4: half-stride the leg can really reach from the current hip height, so ground speed and feet agree exactly
	local organicStep = 0
	if organicRig then
		legLen = (joints.HipL.Y - joints.AnkleL.Y)
		local hipH = legLen - pose.crouch - v4.duck - 0.12
		local reachMax = math.sqrt(math.max(0.2, (legLen * 0.99) ^ 2 - hipH * hipH))
		organicStep = math.min(legLen * math.sin(pose.gaitAmp), reachMax - 0.45 * v4.drive - 0.35 * v4.flat)
		cycleLen = math.max(2, 4 * organicStep)
	end
	if moving then
		-- v4 advances by the distance really covered this frame, so speed changes cannot desync the feet
		local travelled = if organicRig then math.min(instSpeed * dt, 2.5) else smoothSpeed * dt
		stridePhase += 2 * math.pi * travelled / cycleLen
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

	if organicRig then
		bobY = gaitWeight * (0.05 + speedNorm * 0.07) * math.cos(2 * phi) + (1 - gaitWeight) * breath * 0.05
	end

	-- Footsteps on every foot plant (each half cycle)
	local halfCycle = math.floor((if organicRig then stridePhase + math.pi / 2 else stridePhase) / math.pi)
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

	local crouch = if organicRig then pose.crouch + v4.duck else pose.crouch
	local base = CFrame.new(swayX + pose.sway + v4.shift, bobY - crouch, -pose.lunge) * CFrame.Angles(0, relYaw, 0)
	local aimCF = if organicRig then base * pivot(joints.Pelvis, CFrame.Angles(0, v4.aim, 0)) else base
	local torsoCF = aimCF * pivot(joints.Pelvis, CFrame.Angles(-pose.lean - breath * 0.025, twist + pose.torsoYaw, rollZ + pose.torsoRoll - pose.sway * 0.6 + v4.shift * 0.8))
	-- Subtle forward neck crane when hunched/listening while staying seated on RZ_EchoNeckMass
	local headCrane = CFrame.new(0, -0.03 * pose.lean, -0.12 * pose.lean)
	if organicRig and v4.crane > 0.001 then
		-- carried forward and up out of the ribs, level with the floor, so brow and jaw read apart from the chest
		headCrane = torsoCF:Inverse() * CFrame.new(CFrame.Angles(0, relYaw + v4.aim, 0) * Vector3.new(0, v4.craneUp, -1) * v4.crane) * torsoCF * headCrane
	end
	local headCF = torsoCF
		* headCrane
		* pivot(joints.Neck, CFrame.Angles(pose.lean * 0.86 + pose.headPitch, pose.headYaw + v4.look, pose.headRoll)
			* twitchCurrent * idleJerkCurrent)
	local coreShake = if (isChase or isCapture) and not reduced
		then CFrame.new((math.random() * 2 - 1) * 0.025, (math.random() * 2 - 1) * 0.025, 0)
		else CFrame.new()

	-- Legs: crouch + staggered idle stance (equal floor height for both feet)
	local thighSeg = math.max(1, (joints.HipL - joints.KneeL).Magnitude)
	local crouchFlex = math.acos(math.clamp(1 - pose.crouch / (2 * thighSeg), -1, 1))
	local legCF: { [string]: CFrame } = {}
	local shinCF: { [string]: CFrame } = {}
	local footCF: { [string]: CFrame } = {}
	local rootBase = root.CFrame * base
	for _, s in ipairs({ "L", "R" }) do
		local hip = joints["Hip" .. s]
		local knee = joints["Knee" .. s]
		local phiS = phi + (if s == "L" then 0 else math.pi)
		local swingFwd = math.max(0, math.cos(phiS))
		local lift = if s == "L" then pose.legL else pose.legR
		local stance = if s == "L" then pose.stanceL else pose.stanceR
		local thighPitch = crouchFlex + stance + gaitWeight * pose.gaitAmp * math.sin(phiS) + lift
		local kneeBend = 2 * crouchFlex + gaitWeight * (0.25 + pose.gaitAmp * 1.3) * swingFwd + lift * 1.7
		local splay = (if hip.X >= 0 then 1 else -1) * math.rad(2.5)
		local footPitch, legBell, legGoal = 0, 0, Vector3.zero
		if organicRig then
			-- Planted-foot IK: linear heel-to-toe travel while the foot is down, eased lifted return while it is up
			local cyc = (phiS - math.pi / 2) % (2 * math.pi)
			local travel, bell = 0, 0
			if cyc < math.pi then
				travel = 1 - 2 * cyc / math.pi
			else
				local u = (cyc - math.pi) / math.pi
				-- in a sprint the foot leaves late and the knee drives through high, so the shin never folds away behind it
				travel = -math.cos(math.pi * u ^ (1 - 0.2 * v4.drive))
				bell = math.sin(math.pi * u ^ (1 + 0.35 * v4.drive))
			end
			local len = joints.HipL.Y - joints.AnkleL.Y
			local side0 = splay * len + (if hip.X >= 0 then v4.wideL else -v4.wideR) - v4.shift -- the hips move, the feet stay
			local proc = gaitWeight * (organicStep * travel + 0.45 * v4.drive) + (1 - gaitWeight) * len * math.sin(stance) * 0.8
			-- World-space foot lock: a planted foot keeps its exact spot on the floor until its next swing
			local f, other = v4.foot[s], v4.foot[if s == "L" then "R" else "L"]
			local u: number? = if moving and cyc >= math.pi then (cyc - math.pi) / math.pi else nil
			if moving then
				f.t = nil
			elseif f.t then
				local t = f.t + dt / 0.28
				if t >= 1 then
					f.t = nil
					f.planted = false
				else
					f.t, u = t, t
					bell = math.sin(math.pi * t) * 0.7
				end
			else
				bell = 0
			end
			if u then
				if f.planted or f.u0 == nil then
					f.eF, f.eS, f.u0, f.planted = f.cF - proc, f.cS - side0, u, false
				end
				local u0 = f.u0 or 0
				local k = math.clamp((1 - u * u * (3 - 2 * u)) / math.max(0.05, 1 - u0 * u0 * (3 - 2 * u0)), 0, 1)
				f.cF, f.cS = proc + f.eF * k, side0 + f.eS * k
			else
				f.u0 = nil
				if f.planted then
					local at = rootBase:PointToObjectSpace(Vector3.new(f.pos.X, rootBase.Y, f.pos.Z))
					f.cF, f.cS = hip.Z - at.Z, at.X - hip.X
					local eF, eS = f.cF - proc, f.cS - side0
					local limit = if moving then 0.9 else 1.3
					if math.abs(eF) > limit or math.abs(eS) > limit then
						f.cF, f.cS = proc + math.clamp(eF, -limit, limit), side0 + math.clamp(eS, -limit, limit)
						f.planted = false
					elseif not moving and other.t == nil and (math.abs(eF) > 0.28 or math.abs(eS) > 0.22) then
						f.t = 0 -- standing: shuffle this foot back under the body
					end
				end
				if not f.planted then
					if math.abs(f.cF - proc) > 1.4 then
						f.cF, f.cS = proc, side0
					end
					f.planted = true
					f.pos = rootBase * Vector3.new(hip.X + f.cS, 0, hip.Z - f.cF)
				end
			end
			local tRaise = bell * (if moving then gaitWeight else 1) * (0.30 + pose.gaitAmp * 0.55 + 0.50 * v4.drive)
			f.r = if moving then tRaise else f.r + (tRaise - f.r) * (1 - math.exp(-24 * dt))
			local fwd, sideways = f.cF + lift * 0.9, f.cS
			local h = math.max(1, len - crouch + bobY - f.r - lift * 1.3)
			local flex = math.acos(math.clamp(math.sqrt(fwd * fwd + h * h + sideways * sideways) / len, 0.2, 1))
			thighPitch = math.atan2(fwd, h) + flex
			kneeBend = 2 * flex
			splay = math.asin(math.clamp(sideways / (len * 0.5 * (1 + math.cos(kneeBend))), -0.6, 0.6))
			footPitch = kneeBend - thighPitch - gaitWeight * bell * 0.32
			legBell, legGoal = bell, Vector3.new(sideways, -h, -fwd)
		end
		local thigh = base * pivot(hip, CFrame.Angles(thighPitch, 0, splay))
		legCF[s] = thigh
		shinCF[s] = thigh * pivot(knee, CFrame.Angles(-kneeBend, 0, 0))
		if organicRig then
			local ankle = joints["Ankle" .. s]
			footCF[s] = shinCF[s] * pivot(ankle, CFrame.Angles(footPitch, 0, -splay))
			if v4.flat > 0.01 then
				-- Deep crouch and wide stance: turn the leg onto its exact target and keep the sole level, or the planted foot creeps
				local from = thigh * hip
				local have, want = shinCF[s] * ankle - from, base * (hip + legGoal) - from
				local axis = have:Cross(want)
				if axis.Magnitude > 0.0001 then
					local angle = math.asin(math.clamp(axis.Magnitude / (have.Magnitude * want.Magnitude), 0, 1)) * v4.flat
					local fix = CFrame.new(from) * CFrame.fromAxisAngle(axis.Unit, angle) * CFrame.new(-from)
					legCF[s], shinCF[s], footCF[s] = fix * legCF[s], fix * shinCF[s], fix * footCF[s]
				end
				local level = CFrame.new(shinCF[s] * ankle) * base.Rotation * CFrame.Angles(-gaitWeight * legBell * 0.32, 0, 0) * CFrame.new(-ankle)
				footCF[s] = footCF[s]:Lerp(level, v4.flat)
			end
			-- Turn the knee out about the hip-ankle line; the planted foot does not move
			local knob = if s == "L" then v4.kneeL else v4.kneeR
			if math.abs(knob) > 0.01 then
				local from, to = legCF[s] * hip, footCF[s] * joints["Ankle" .. s]
				local axis = (to - from).Unit
				local swivel = CFrame.new(from) * CFrame.fromAxisAngle(axis, if hip.X >= 0 then knob else -knob) * CFrame.new(-from)
				legCF[s], shinCF[s] = swivel * legCF[s], swivel * shinCF[s]
			end
			legCF[s], shinCF[s] = v4.tuck(legCF[s], shinCF[s], hip, knee, ankle)
		end
	end

	-- Arms: roll shoulders slightly forward/inward, bend elbows clearly with claws poised forward outside torso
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
		local armOut = if s == "L" then pose.armOutL else pose.armOutR
		local elbRoll = if s == "L" then pose.elbRollL else pose.elbRollR
		local shInRoll = outSign * 0.12
		if organicRig then
			swing *= 1 - 0.75 * math.min(1, reach)
			if frozen then
				swing = 0
			end
		end
		local shoulderCF = if organicRig then torsoCF * CFrame.new(0, v4.shrug, 0) else torsoCF
		local upper = shoulderCF * pivot(sh, CFrame.Angles(pose.lean + pose.armFwd + reach + swing + extraArm, shInRoll, outSign * armOut))
		uarmCF[s] = upper
		farmCF[s] = upper * pivot(el, CFrame.Angles(pose.elbow + extraElb + reach * 0.4 + claw + gaitWeight * 0.15 * math.max(0, -math.sin(phiS)), 0, elbRoll))
	end

	if organicRig then
		v4.headPos = headCF * (joints.Neck + Vector3.new(0, 0.5, -0.1))
		v4.headTop = (headCF * (joints.Neck + Vector3.new(0, 1.0 * v4.scale, 0.1))).Y
	end
	local pelvisCF, jawCF = torsoCF, headCF
	local clawsCF: { [string]: CFrame } = {}
	if organicRig then
		pelvisCF = base * pivot((joints.HipL + joints.HipR) * 0.5, CFrame.Angles(-pose.lean * 0.12, v4.aim * 0.5, rollZ * 0.5 + v4.hipRoll))
		jawCF = headCF * pivot(joints.Jaw, CFrame.Angles(-pose.jaw, 0, pose.jaw * 0.06))
		for _, s in ipairs({ "L", "R" }) do
			local wrist = joints["Wrist" .. s]
			local wristCF = pivot(wrist, CFrame.Angles(if s == "L" then math.max(pose.wrist, -0.2) else pose.wrist, 0, 0))
			-- Claw tips never sink through the floor: fold the elbow by exactly the missing angle
			local elbow = uarmCF[s] * joints["Elbow" .. s]
			local rel = farmCF[s] * wristCF * (wrist - Vector3.new(0, (if s == "L" then 1.30 else 1.46) * v4.scale, 0)) - elbow
			local floorRel = v4.soleY + 0.03 - elbow.Y
			if rel.Y < floorRel then
				local reachLen = math.max(0.1, math.sqrt(rel.Y * rel.Y + rel.Z * rel.Z))
				local fold = math.acos(math.clamp(-floorRel / reachLen, -1, 1)) - math.atan2(-rel.Z, -rel.Y)
				farmCF[s] = CFrame.new(elbow) * CFrame.Angles(fold, 0, 0) * CFrame.new(-elbow) * farmCF[s]
			end
			clawsCF[s] = farmCF[s] * wristCF
			local w = if s == "L" then v4.ikL else v4.ikR
			if w > 0.02 then
				-- Reaching hands: fixed points in front of the prey-facing chest, heights measured from the floor
				local side = if s == "L" then 1 else -1
				local face = CFrame.Angles(0, relYaw + v4.aim, 0)
				local set = if isCapture then v4.hands.grab elseif isChase then v4.hands.chase else v4.hands.listen
				local spec = set[s] or v4.hands.chase[s] -- the left arm only passes through here on its way out of a chase
				local out = Vector3.new(side, 1, 1)
				local at, hand, palm, pole = spec.at * out, spec.hand * out, spec.palm * out, spec.pole * out
				-- one state's target glides into the next one
				local arm = v4.arm[s]
				if not arm or w < 0.05 then
					arm = { at = at, hand = hand, palm = palm, pole = pole }
					v4.arm[s] = arm
				end
				for key, goal in pairs({ at = at, hand = hand, palm = palm, pole = pole }) do
					arm[key] = arm[key]:Lerp(goal, poseAlpha)
				end
				at, hand, palm, pole = arm.at, arm.hand, arm.palm, arm.pole
				at = Vector3.new(at.X, at.Y + v4.soleY - v4.duck, at.Z + 0.45 * v4.drive * side * math.sin(phi)) -- the arms pump against the legs
				local from = uarmCF[s] * joints["Shoulder" .. s]
				local goal = face * at
				local span = goal - from
				if v4.probe then
					-- a wall inside the reach: first drop the hand, then draw the arm in, so claws do not pass through it
					local toTip = span + face * hand.Unit * 1.55
					local hit = workspace:Raycast(root.CFrame:PointToWorldSpace(from), root.CFrame:VectorToWorldSpace(toTip), v4.wallParams)
					v4.wallGoal = v4.wallGoal or {}
					v4.wallGoal[s] = if hit then toTip.Magnitude - hit.Distance + 0.15 else 0
				end
				local want = if v4.wallGoal then v4.wallGoal[s] or 0 else 0
				v4.wall[s] += (want - v4.wall[s]) * (1 - math.exp(-14 * dt))
				local short = v4.wall[s]
				if short > 0.02 then
					local fold = math.clamp(short / 1.2, 0, 1)
					hand, palm = hand.Unit:Lerp(Vector3.new(0, -1, 0.15), fold), palm.Unit:Lerp(Vector3.new(0, -0.15, -1), fold)
					goal = from + span.Unit * math.max(0.9, span.Magnitude - math.max(0, short - 0.7))
				end
				local top = v4.clear - 0.15 - 1.5 * math.max(0, hand.Unit.Y)
				if goal.Y > top then
					goal = Vector3.new(goal.X, top, goal.Z)
				end
				uarmCF[s], farmCF[s], clawsCF[s] =
					v4.reach(s, uarmCF[s], farmCF[s], clawsCF[s], goal, face * pole, face * hand, face * palm, math.min(1, w))
			end
		end
	end

	if organicRig then
		v4.probe = false
		local palmR = clawsCF.R * (joints.WristR + Vector3.new(0, -0.8, 0))
		local palmL = clawsCF.L * (joints.WristL + Vector3.new(0, -0.8, 0))
		v4.handPos = palmR:Lerp((palmL + palmR) * 0.5, v4.grab * 0.5)
			+ CFrame.Angles(0, relYaw + v4.aim, 0) * Vector3.new(0.35 * (1 - v4.grab), 0.95 - 1.05 * v4.grab, -0.95 - 1.35 * v4.grab)
	end

	for _, entry in ipairs(visualJoints) do
		if entry.motor.Parent then
			local bone = entry.bone
			local s = entry.side
			local cf: CFrame
			if bone == "head" then
				cf = headCF
			elseif bone == "core" then
				-- Recess chest waveform +0.06 studs deeper inside the sculpted protruding ribcage
				cf = torsoCF * CFrame.new(0, 0, 0.06) * coreShake
			elseif bone == "uarm" and uarmCF[s] then
				cf = uarmCF[s]
			elseif bone == "farm" and farmCF[s] then
				cf = farmCF[s]
			elseif bone == "thigh" and legCF[s] then
				cf = legCF[s]
			elseif bone == "shin" and shinCF[s] then
				cf = shinCF[s]
			elseif bone == "jaw" then
				cf = jawCF
			elseif bone == "pelvis" then
				cf = pelvisCF
			elseif bone == "foot" and footCF[s] then
				cf = footCF[s]
			elseif bone == "claws" and clawsCF[s] then
				cf = clawsCF[s]
			elseif bone == "shade" then
				local sole = footCF[s] * (joints["Ankle" .. s] + Vector3.new(0, 0, -0.30))
				cf = CFrame.new(sole.X, v4.soleY + 0.03, sole.Z) * CFrame.Angles(0, relYaw, 0)
				entry.part.LocalTransparencyModifier = math.clamp(v4.foot[s].r * 1.4, 0, 1)
			else
				cf = torsoCF
			end
			entry.motor.C0 = cf * entry.restLocal
		end
	end

	-- Update white-hot chest core, moody teal rib/wall spill, tight skull rim, and organic near-body particles
	-- (v4: lights and particles at 20 Hz are plenty)
	if organicRig then
		v4.presAcc += dt
		if v4.presAcc < 0.05 then
			return
		end
		dt = v4.presAcc
		v4.presAcc = 0
	end
	updateEchoPresence(dt, root, st, sightStage, smoothHeardNoise, reduced)
end

-- Rig v4 budget: full rate only when the Echo can be seen up close; far away or off screen it updates in coarse steps
-- (footstep sounds keep their timing because the gait follows the distance travelled)
local function stepEchoBudgeted(dt: number)
	if not organicRig or not (activeRoot and activeRoot.Parent) then
		stepEchoVisualLocomotion(dt)
		return
	end
	v4.acc += dt
	local cam = workspace.CurrentCamera
	local interval = 0
	if cam then
		local p = activeRoot.Position
		local dist = (cam.CFrame.Position - p).Magnitude
		if dist > 14 then
			local v, size = cam:WorldToViewportPoint(p), cam.ViewportSize
			local margin = size.X * 0.25
			local onScreen = v.Z > -8 and v.X > -margin and v.X < size.X + margin
			interval = if not onScreen then (if dist > 70 then 0.2 else 0.1) elseif dist > 130 then 0.1 elseif dist > 70 then 0.033 else 0
		end
	end
	if v4.acc < interval then
		return
	end
	local step = math.min(v4.acc, 0.25)
	v4.acc = 0
	stepEchoVisualLocomotion(step)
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
			stepEchoBudgeted(clampedDt)
			-- Nothing to fade or pulse while the threat is zero: ten checks a second are enough then
			v4.fbAcc += clampedDt
			if currentThreat > 0 or chaseDroneLevel > 0 or v4.fbAcc >= 0.1 then
				local fbDt = math.min(v4.fbAcc, 0.1)
				v4.fbAcc = 0
				stepChasePlayerFeedback(fbDt)
			end
		end)
	end
end

return EchoClientController