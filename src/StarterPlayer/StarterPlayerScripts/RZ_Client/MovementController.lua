--!strict
-- StarterPlayerScripts.RZ_Client.MovementController
-- Walk/Sprint/Crouch with Stamina, Smooth Crouch Offset (zero head-bob or tilt), Exhausted Breathing hook, Thrown Noise Lure [G], and Mobile buttons

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local MovementStateRemote = Remotes:WaitForChild("MovementState") :: RemoteEvent
local HideRequestRemote = Remotes:WaitForChild("HideRequest") :: RemoteEvent
local InteractRemote = Remotes:WaitForChild("Interact") :: RemoteEvent

local AudioController = require(script.Parent:WaitForChild("AudioController"))

local MovementController = {}

local localPlayer = Players.LocalPlayer
local enabled = false
local wantSprint = false
local isCrouching = false
local stamina = Config.StaminaMax
local lastDrainTime = 0
local lastSentCrouch = false
local lastSentSprint = false
local lastMoveSentAt = 0
local MOVE_RESEND_SEC = 0.3
local lastStaminaShown = -1
local currentCrouchY = 0
local localBaseHipHeight: number? = nil
local crouchPoseAlpha: { [Player]: number } = {}
local reducedMotion = false
local lastLureTime = -999
local onStaminaChanged: ((number) -> ())? = nil
local onLureCooldown: ((number) -> ())? = nil

function MovementController.SetReducedMotion(val: boolean)
	reducedMotion = val
end

function MovementController.SetCallbacks(staminaCb: (number) -> (), lureCb: (number) -> ())
	onStaminaChanged = staminaCb
	onLureCooldown = lureCb
end

function MovementController.GetStamina(): number
	return stamina
end

function MovementController.TriggerNoiseLure(allowWhilePaused: boolean?)
	if not enabled and not allowWhilePaused then return end
	if localPlayer:GetAttribute("Alive") ~= true or localPlayer:GetAttribute("Hidden") == true then
		AudioController.PlayUiError()
		return
	end
	local stock = tonumber(localPlayer:GetAttribute("LureStock")) or 0
	if stock <= 0 then
		AudioController.PlayUiError()
		return
	end
	local now = os.clock()
	if now - lastLureTime < Config.NoiseLureCooldown then
		AudioController.PlayUiError()
		return
	end
	lastLureTime = now
	local cam = workspace.CurrentCamera
	local aimDir = if cam then cam.CFrame.LookVector else nil
	InteractRemote:FireServer("NoiseLure", aimDir)
	if onLureCooldown then onLureCooldown(Config.NoiseLureCooldown) end
end

local function pushServerMovementState(crouch: boolean, sprint: boolean)
	local changed = crouch ~= lastSentCrouch or sprint ~= lastSentSprint
	if not changed then
		-- The server drops messages that arrive too fast and clears both flags after a capture or a locker.
		-- Without a resend it kept treating a crouching player as walking, so silent movement made noise.
		local drifted = (localPlayer:GetAttribute("Crouching") == true) ~= crouch
			or (localPlayer:GetAttribute("Sprinting") == true) ~= sprint
		changed = drifted and (os.clock() - lastMoveSentAt) >= MOVE_RESEND_SEC
	end
	if changed then
		lastMoveSentAt = os.clock()
		lastSentCrouch = crouch
		lastSentSprint = sprint
		MovementStateRemote:FireServer(crouch, sprint)
	end
end

local syncTouchButtonsFn: (() -> ())? = nil

function MovementController.SetEnabled(state: boolean)
	enabled = state
	if not state then
		wantSprint = false
		isCrouching = false
		AudioController.SetLowStamina(false)
		pushServerMovementState(false, false)
	end
	if syncTouchButtonsFn then
		syncTouchButtonsFn()
	end
end

function MovementController.Init()
	ContextActionService:BindAction("RZ_Sprint", function(_, inputState)
		if not enabled then return Enum.ContextActionResult.Pass end
		if inputState == Enum.UserInputState.Begin then
			wantSprint = true
			if isCrouching then isCrouching = false end
		elseif inputState == Enum.UserInputState.End or inputState == Enum.UserInputState.Cancel then
			wantSprint = false
		end
		return Enum.ContextActionResult.Pass
	end, true, Enum.KeyCode.LeftShift, Enum.KeyCode.ButtonL3)
	ContextActionService:SetTitle("RZ_Sprint", "SPRINT")
	ContextActionService:SetPosition("RZ_Sprint", UDim2.new(1, -155, 1, -130))

	ContextActionService:BindAction("RZ_Crouch", function(_, inputState)
		if not enabled then return Enum.ContextActionResult.Pass end
		if inputState == Enum.UserInputState.Begin then
			isCrouching = not isCrouching
			if isCrouching then wantSprint = false end
		end
		return Enum.ContextActionResult.Sink
	end, true, Enum.KeyCode.C, Enum.KeyCode.LeftControl, Enum.KeyCode.ButtonB)
	ContextActionService:SetTitle("RZ_Crouch", "CROUCH")
	ContextActionService:SetPosition("RZ_Crouch", UDim2.new(1, -85, 1, -130))

	ContextActionService:BindAction("RZ_NoiseLure", function(_, inputState)
		if not enabled then return Enum.ContextActionResult.Pass end
		if inputState == Enum.UserInputState.Begin then
			MovementController.TriggerNoiseLure()
		end
		return Enum.ContextActionResult.Sink
	end, true, Enum.KeyCode.G)
	ContextActionService:SetTitle("RZ_NoiseLure", "LURE")
	ContextActionService:SetPosition("RZ_NoiseLure", UDim2.new(1, -155, 1, -66))

	-- The touch buttons are created by ContextActionService and would otherwise sit on top of the
	-- main menu; they only make sense once the player controls a character. The lure button stays
	-- hidden: on touch the lure lives in a hotbar slot (HudController), and its CAS button would
	-- land on top of CROUCH. LiftHostController raises RZ_LiftConsoleOpen while its setup console
	-- covers the lower right of a phone screen.
	local function isStoreModalOpen(): boolean
		local pg = localPlayer:FindFirstChild("PlayerGui")
		local sg = if pg then pg:FindFirstChild("StoreGui") else nil
		return sg ~= nil and sg:IsA("ScreenGui") and sg.Enabled
	end

	local touchButtons: { [string]: GuiObject } = {}
	local function syncTouchButtons()
		local show = enabled
			and localPlayer:GetAttribute("InMenu") ~= true
			and localPlayer:GetAttribute("RZ_LiftConsoleOpen") ~= true
			and localPlayer:GetAttribute("Spectating") ~= true
			and localPlayer:GetAttribute("Hidden") ~= true
			and not isStoreModalOpen()
		for action, b in pairs(touchButtons) do
			if b.Parent then
				b.Visible = show and action ~= "RZ_NoiseLure"
			end
		end
	end
	syncTouchButtonsFn = syncTouchButtons
	-- GetButton yields until the button exists, which on a PC or gamepad is never. Each button is waited for
	-- on its own thread and joins the table when it turns up, so nothing that calls the sync can hang.
	for _, action in ipairs({ "RZ_Sprint", "RZ_Crouch", "RZ_NoiseLure" }) do
		task.spawn(function()
			local ok, b = pcall(function()
				return ContextActionService:GetButton(action)
			end)
			if ok and b and b:IsA("GuiObject") then
				touchButtons[action] = b
				syncTouchButtons()
			end
		end)
	end
	for _, attr in ipairs({ "InMenu", "RZ_LiftConsoleOpen", "Spectating", "Hidden" }) do
		localPlayer:GetAttributeChangedSignal(attr):Connect(syncTouchButtons)
	end
	task.spawn(function()
		local pg = localPlayer:WaitForChild("PlayerGui", 15)
		if not pg then return end
		local function watchStore(inst: Instance)
			if inst.Name == "StoreGui" and inst:IsA("ScreenGui") then
				inst:GetPropertyChangedSignal("Enabled"):Connect(syncTouchButtons)
				syncTouchButtons()
			end
		end
		for _, ch in ipairs(pg:GetChildren()) do watchStore(ch) end
		pg.ChildAdded:Connect(watchStore)
	end)
	task.defer(syncTouchButtons)

	ContextActionService:BindAction("RZ_ExitHide", function(_, inputState)
		if not enabled then return Enum.ContextActionResult.Pass end
		if inputState == Enum.UserInputState.Begin and localPlayer:GetAttribute("Hidden") == true then
			HideRequestRemote:FireServer("Exit")
			return Enum.ContextActionResult.Sink
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.E)

	-- per-frame: crouch offset and stamina drain/regen tied to character velocity (zero camera bob/tilt)
	RunService.RenderStepped:Connect(function(dt: number)
		if not enabled then return end
		local char = localPlayer.Character
		local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
		local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
		if not (hum and hrp and hrp:IsA("BasePart")) then return end

		local hidden = localPlayer:GetAttribute("Hidden") == true
		local vel = hrp.AssemblyLinearVelocity
		local horizSpeed = Vector3.new(vel.X, 0, vel.Z).Magnitude
		local moving = horizSpeed > 1.5 and not hidden

		local actualSprint = wantSprint and not isCrouching and moving and stamina > 2
		local now = os.clock()

		if actualSprint then
			stamina = math.max(0, stamina - Config.StaminaDrainPerSec * dt)
			lastDrainTime = now
			if stamina <= 0.5 then
				actualSprint = false
			end
		elseif (now - lastDrainTime) >= Config.StaminaRegenDelay then
			stamina = math.min(Config.StaminaMax, stamina + Config.StaminaRegenPerSec * dt)
		end

		AudioController.SetLowStamina(stamina < Config.StaminaLowBreathThreshold)
		if math.abs(stamina - lastStaminaShown) >= 0.25 or (stamina ~= lastStaminaShown and stamina >= Config.StaminaMax) then
			lastStaminaShown = stamina
			localPlayer:SetAttribute("Stamina", math.floor(stamina + 0.5))
			if onStaminaChanged then
				onStaminaChanged(stamina / Config.StaminaMax)
			end
		end

		if not hidden then
			local desiredSpeed = if isCrouching then Config.CrouchSpeed elseif actualSprint then Config.SprintSpeed else Config.WalkSpeed
			if hum.WalkSpeed ~= desiredSpeed then
				hum.WalkSpeed = desiredSpeed
			end
			pushServerMovementState(isCrouching, actualSprint)
		else
			pushServerMovementState(false, false)
		end

		local targetCrouchY = if isCrouching then Config.CrouchCameraOffsetY else 0
		currentCrouchY += (targetCrouchY - currentCrouchY) * math.min(1, dt * 10)
		if math.abs(targetCrouchY - currentCrouchY) < 0.001 then currentCrouchY = targetCrouchY end
		if hum.CameraOffset.Y ~= currentCrouchY then
			hum.CameraOffset = Vector3.new(0, currentCrouchY, 0)
		end

		-- Smooth local HipHeight crouch drop (mirrors server NoiseService so third-person Lobby & vents work identically to in-match)
		if localBaseHipHeight == nil or (not isCrouching and hum.HipHeight > (localBaseHipHeight or 0) + 0.05) then
			if not isCrouching then
				localBaseHipHeight = hum.HipHeight
			end
		end
		if localBaseHipHeight and not hidden then
			local targetHH = if isCrouching then math.max(0.5, localBaseHipHeight - 0.85) else localBaseHipHeight
			local gap = targetHH - hum.HipHeight
			if math.abs(gap) > 0.001 then
				hum.HipHeight += gap * math.min(1, dt * 8)
			end
		end
	end)

	-- Procedural R15/R6 crouch body animation (runs on PreSimulation after Animator so it blends cleanly with walk/idle in BOTH Lobby & Match)
	-- Avatar Joint Upgrade: R15 joints are AnimationConstraints (not Motor6D); both expose .Transform, so accept either.
	local function findMotor(char: Model, partName: string, motorName: string): any
		local part = char:FindFirstChild(partName)
		if not part then return nil end
		local m = part:FindFirstChild(motorName)
		if m and (m:IsA("Motor6D") or m:IsA("AnimationConstraint")) then
			return m
		end
		return nil
	end

	-- Per-character rig cache: leg segment lengths read from the R15 rig attachments + standing HipHeight
	type RigInfo = {
		l1: number,
		l2: number,
		baseHH: number?,
		restSpan: number?,
		sampledAt: number, -- last standing HipHeight / leg span sample
		motorsAt: number, -- last joint lookup
		motors: { [string]: any },
	}
	local STAND_SAMPLE_SEC = 0.2
	local MOTOR_REFRESH_SEC = 0.5 -- joints are replaced when an avatar reloads or rescales
	local rigInfo: { [Model]: RigInfo } = {}
	local gaitPhase: { [Model]: number } = {}

	local function attY(part: Instance?, name: string): number?
		local a = if part then part:FindFirstChild(name) else nil
		if a and a:IsA("Attachment") then
			return a.Position.Y
		end
		return nil
	end

	local function getRigInfo(char: Model): RigInfo
		local info = rigInfo[char]
		if info then return info end
		local ul = char:FindFirstChild("LeftUpperLeg")
		local ll = char:FindFirstChild("LeftLowerLeg")
		local hipY, kneeY = attY(ul, "LeftHipRigAttachment"), attY(ul, "LeftKneeRigAttachment")
		local knee2Y, ankleY = attY(ll, "LeftKneeRigAttachment"), attY(ll, "LeftAnkleRigAttachment")
		local l1 = if hipY and kneeY then math.abs(hipY - kneeY) else 1.0
		local l2 = if knee2Y and ankleY then math.abs(knee2Y - ankleY) else 1.0
		info = { l1 = math.max(l1, 0.2), l2 = math.max(l2, 0.2), baseHH = nil, restSpan = nil, sampledAt = -1, motorsAt = -1, motors = {} }
		rigInfo[char] = info
		char.AncestryChanged:Connect(function(_, parent)
			if parent == nil then
				rigInfo[char] = nil
				gaitPhase[char] = nil
			end
		end)
		return info
	end

	-- 2-bone IK in the sagittal plane. fwd = ankle target in front of the hip (studs), down = below the hip.
	-- Returns hip pitch, knee pitch, ankle pitch (radians) in the same sign convention as the R15 rig
	-- (+hip = thigh forward, -knee = shin folds back, ankle keeps the foot flat).
	local function solveLeg(l1: number, l2: number, fwd: number, down: number): (number, number, number)
		local d = math.clamp(math.sqrt(fwd * fwd + down * down), math.abs(l1 - l2) + 0.01, l1 + l2 - 0.001)
		local base = math.atan2(fwd, down)
		local aHip = math.acos(math.clamp((l1 * l1 + d * d - l2 * l2) / (2 * l1 * d), -1, 1))
		local aShin = math.acos(math.clamp((l2 * l2 + d * d - l1 * l1) / (2 * l2 * d), -1, 1))
		local thigh = base + aHip -- thigh angle from vertical (forward +)
		local shin = base - aShin -- shin angle from vertical
		return thigh, shin - thigh, -shin
	end

	-- ===== Procedural SNEAK (stealth creep) =====
	-- Hunched torso, pelvis that shifts weight over the planted foot, slow careful heel-to-toe
	-- steps with feet that never slide (stance speed matches ground speed), raised "creeping"
	-- hands with dropped wrists, and a nervous head scan when standing still. Zero camera motion.
	local CROUCH_EXTRA_ROOT_DROP = 0.08 -- pelvis drop on top of the HipHeight drop
	local SNEAK_STRIDE = 1.1 -- foot travels +/- this far from the hip during a step (studs): long, deliberate creeping steps
	local SNEAK_LIFT = 0.48 -- swing-foot lift (studs): high, careful knee lift
	local SNEAK_RATE = math.pi / (2 * SNEAK_STRIDE) -- phase rad per stud => planted feet stay planted
	local TWO_PI = math.pi * 2
	local sneakClock: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any
	local gaitSpeed: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any
	local gaitMoving: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any
	local gaitDir: { [Model]: number } = setmetatable({}, { __mode = "k" }) :: any

	local function smooth01(x: number): number
		x = math.clamp(x, 0, 1)
		return x * x * (3 - 2 * x)
	end

	-- One leg's cycle. ph 0..pi = stance (foot planted, slides back under the hip linearly),
	-- pi..2pi = swing (foot peels off, arcs forward, sets down heel-first).
	-- Returns forward (-1..1), lift (0..1), swing progress (0..1, 0 while planted).
	local function footCycle(ph: number): (number, number, number)
		ph = ph % TWO_PI
		if ph < math.pi then
			return 1 - 2 * (ph / math.pi), 0, 0
		end
		local sw = (ph - math.pi) / math.pi
		-- lift peaks early (careful high step), forward travel eases in/out
		local lift = math.sin(math.pi * sw ^ 0.8) -- peaks early, back to 0 only as the foot plants
		return -1 + 2 * smooth01(sw), lift, sw
	end

	local CROUCH_JOINTS = {
		{ "LowerTorso", "Root" },
		{ "UpperTorso", "Waist" },
		{ "Head", "Neck" },
		{ "LeftUpperLeg", "LeftHip" },
		{ "RightUpperLeg", "RightHip" },
		{ "LeftLowerLeg", "LeftKnee" },
		{ "RightLowerLeg", "RightKnee" },
		{ "LeftFoot", "LeftAnkle" },
		{ "RightFoot", "RightAnkle" },
		{ "LeftUpperArm", "LeftShoulder" },
		{ "RightUpperArm", "RightShoulder" },
		{ "LeftLowerArm", "LeftElbow" },
		{ "RightLowerArm", "RightElbow" },
		{ "LeftHand", "LeftWrist" },
		{ "RightHand", "RightWrist" },
	}

	local function applyCrouchPose(char: Model, alpha: number, dt: number)
		if alpha <= 0.005 then return end
		local lowerTorso = char:FindFirstChild("LowerTorso")
		local hum = char:FindFirstChildOfClass("Humanoid")
		local hrp = char:FindFirstChild("HumanoidRootPart") :: BasePart?
		if lowerTorso and hum and hrp then
			local info = getRigInfo(char)
			local motors = info.motors
			local clockNow = os.clock()
			if clockNow - info.motorsAt >= MOTOR_REFRESH_SEC then
				info.motorsAt = clockNow
				for _, j in ipairs(CROUCH_JOINTS) do
					motors[j[2]] = findMotor(char, j[1], j[2])
				end
			end
			local rootM = motors.Root
			local waistM = motors.Waist
			local neckM = motors.Neck
			local lHip = motors.LeftHip
			local rHip = motors.RightHip
			local lKnee = motors.LeftKnee
			local rKnee = motors.RightKnee
			local lAnkle = motors.LeftAnkle
			local rAnkle = motors.RightAnkle
			local lShoulder = motors.LeftShoulder
			local rShoulder = motors.RightShoulder
			local lElbow = motors.LeftElbow
			local rElbow = motors.RightElbow
			local lWrist = motors.LeftWrist
			local rWrist = motors.RightWrist

			local clock = (sneakClock[char] or 0) + dt
			sneakClock[char] = clock

			-- Gait phase from horizontal ground speed (direction-aware so walking backwards steps backwards)
			-- Raw velocity jumps frame to frame (instant Humanoid stop/start, step-ups, replicated
			-- velocity of other players). Feeding it straight into stride/lift made the legs snap, so
			-- speed, the moving weight and the walk direction are all eased per character.
			local vel = hrp.AssemblyLinearVelocity
			local flat = Vector3.new(vel.X, 0, vel.Z)
			local rawSpeed = flat.Magnitude
			local speed = (gaitSpeed[char] or rawSpeed)
			speed += (rawSpeed - speed) * math.min(1, dt * 10)
			gaitSpeed[char] = speed
			local rawMoving = math.clamp((speed - 0.4) / 2.0, 0, 1)
			local moving = gaitMoving[char] or rawMoving
			moving += (rawMoving - moving) * math.min(1, dt * (if rawMoving > moving then 7 else 5))
			gaitMoving[char] = moving
			local rawDir = if rawSpeed > 0.4 and flat:Dot(hrp.CFrame.LookVector) < -0.2 then -1 else 1
			local dir = gaitDir[char] or rawDir
			dir += (rawDir - dir) * math.min(1, dt * 8)
			gaitDir[char] = dir
			local ph = ((gaitPhase[char] or 0) + dt * speed * SNEAK_RATE * dir) % TWO_PI
			gaitPhase[char] = ph

			-- Body height: HipHeight already removed (server/local) + our pelvis drop + step bob / breathing
			local baseHH = info.baseHH or hum.HipHeight
			local hhDrop = math.max(0, baseHH - hum.HipHeight)
			local legLen = info.l1 + info.l2
			local span = math.min(info.restSpan or legLen, legLen)
			-- dips as each foot plants (twice per cycle); slow breathing when still
			local bob = 0.06 * moving * (0.5 + 0.5 * math.cos(2 * ph))
				+ 0.025 * (1 - moving) * (0.5 + 0.5 * math.sin(clock * 2.1))
			local totalDrop = math.min(hhDrop + CROUCH_EXTRA_ROOT_DROP + bob, span * 0.66)
			local down = span - totalDrop

			-- Weight shift over the planted foot + hips turning with the leading leg
			-- Weight shift + counter-rotation live in the UPPER body only: moving the pelvis sideways or
			-- yawing it would drag the planted foot across the floor (the IK legs are sagittal-plane only).
			local sway = math.rad(4) * moving * math.sin(ph) -- torso leans over the planted foot
			local hipYaw = math.rad(-7) * moving * math.cos(ph)

			local lF, lLift, lSw = footCycle(ph)
			local rF, rLift, rSw = footCycle(ph + math.pi)
			local stride = SNEAK_STRIDE * moving
			local lift = SNEAK_LIFT * moving
			-- Foot roll: toe points down as the foot peels off, toe up just before the heel sets down
			local function roll(sw: number, liftAmt: number): number
				if sw <= 0 then return 0 end
				-- toe-down fades as the foot travels; toe-up is back to flat exactly when the foot plants
				local toeDown = -0.45 * liftAmt * (1 - sw)
				local toeUp = 0.22 * math.sin(math.pi * math.clamp((sw - 0.55) / 0.45, 0, 1))
				return (toeDown + toeUp) * moving
			end
			local lRoll, rRoll = roll(lSw, lLift), roll(rSw, rLift)
			-- a rolled foot reaches lower (toe or heel tips down): raise the ankle so it never clips the floor
			local FOOT_TIP = 0.35
			-- In a deep crouch the hip sits barely above the ankle, so a full lift + toe tip could put the
			-- swing-foot target level with (or above) the hip. atan2 then flips the leg through 180 deg in one
			-- frame: that was the "sudden glitch". The raise is soft-capped to the room left above a minimum
			-- hip-to-ankle height, so it saturates smoothly instead of crossing the hip.
			local minDown = legLen * 0.22
			local room = math.max(down - minDown, 0.02)
			local function swingDown(liftAmt: number, rollAmt: number): number
				local raise = liftAmt * lift + math.abs(math.sin(rollAmt)) * FOOT_TIP
				return down - room * (1 - math.exp(-raise / room))
			end
			local lH, lK, lA = solveLeg(info.l1, info.l2, lF * stride + 0.1, swingDown(lLift, lRoll))
			local rH, rK, rA = solveLeg(info.l1, info.l2, rF * stride + 0.1, swingDown(rLift, rRoll))

			local function blend(m: any, target: CFrame)
				if m then
					m.Transform = m.Transform:Lerp(target, alpha)
				end
			end
			if rootM then
				-- Override (not add to) the walk animation's pelvis so the feet stay glued to the floor
				blend(rootM, CFrame.new(0, -(CROUCH_EXTRA_ROOT_DROP + bob), 0))
			end
			-- Knees slightly out for a wide, quiet stance
			blend(lHip, CFrame.Angles(lH, 0, math.rad(-7)))
			blend(rHip, CFrame.Angles(rH, 0, math.rad(7)))
			blend(lKnee, CFrame.Angles(lK, 0, 0))
			blend(rKnee, CFrame.Angles(rK, 0, 0))
			blend(lAnkle, CFrame.Angles(lA + lRoll, 0, math.rad(4)))
			blend(rAnkle, CFrame.Angles(rA + rRoll, 0, math.rad(-4)))

			-- Low crouch with an upright chest, shoulders counter-rotating against the hips, slight roll with the weight shift
			local hunch = math.rad(-12 - 3 * moving) -- slight forward lean, chest stays up
			blend(waistM, CFrame.Angles(hunch, -hipYaw, sway))
			-- Head stays level (compensates the hunch) and scans left/right when standing still
			local scan = math.rad(16) * (1 - moving) * math.sin(clock * 0.55)
				+ math.rad(5) * (1 - moving) * math.sin(clock * 1.7)
			blend(neckM, CFrame.Angles(math.rad(10 + 2 * moving), scan, 0))

			-- Tucked arms (crouch-walk reference): elbows bent ~60 deg, forearms level and angled inward in
			-- front of the chest; a small counter-swing to the opposite leg while moving
			-- (angles solved by forward kinematics on the R15 rig: forearms level, clear of the torso front, hands at the chest)
			local swing = 0.12 * moving * math.cos(ph)
			blend(lShoulder, CFrame.Angles(math.rad(50) - swing, math.rad(-40), math.rad(15)))
			blend(lElbow, CFrame.Angles(math.rad(60), 0, 0))
			blend(lWrist, CFrame.Angles(math.rad(-8), 0, 0))
			if char:FindFirstChild("RZ_EquippedFlashlight") then
				-- Flashlight hand: the light is welded to the hand at its idle orientation, so keep the hand's
				-- net pitch at zero (wrist cancels spine + shoulder + elbow) and the beam keeps pointing ahead.
				local rp = math.rad(28) + swing
				local re = math.rad(58)
				blend(rShoulder, CFrame.Angles(rp, 0, 0))
				blend(rElbow, CFrame.Angles(re, 0, 0))
				blend(rWrist, CFrame.Angles(-(hunch + rp + re), 0, 0))
			else
				blend(rShoulder, CFrame.Angles(math.rad(50) + swing, math.rad(40), math.rad(-15)))
				blend(rElbow, CFrame.Angles(math.rad(60), 0, 0))
				blend(rWrist, CFrame.Angles(math.rad(-8), 0, 0))
			end
		elseif lowerTorso == nil then
			-- R6 fallback crouch bend
			local rootJ = findMotor(char, "HumanoidRootPart", "RootJoint")
			if rootJ then
				rootJ.Transform = rootJ.Transform * CFrame.new(0, 0, -0.85 * alpha) * CFrame.Angles(math.rad(16) * alpha, 0, 0)
			end
		end
	end

	Players.PlayerRemoving:Connect(function(p)
		crouchPoseAlpha[p] = nil
	end)

	localPlayer.CharacterAdded:Connect(function()
		localBaseHipHeight = nil
	end)

	RunService.PreSimulation:Connect(function(dt: number)
		for _, p in ipairs(Players:GetPlayers()) do
			local char = p.Character
			if not char then
				crouchPoseAlpha[p] = nil
				continue
			end
			local wantCrouch = if p == localPlayer
				then (isCrouching and localPlayer:GetAttribute("Hidden") ~= true and localPlayer:GetAttribute("InMenu") ~= true)
				else (p:GetAttribute("Crouching") == true and p:GetAttribute("Hidden") ~= true)
			local cur = crouchPoseAlpha[p] or 0
			local target = if wantCrouch then 1 else 0
			cur += (target - cur) * math.min(1, dt * 12)
			if cur < 0.004 and target == 0 then cur = 0 end
			crouchPoseAlpha[p] = cur
			if cur == 0 and not wantCrouch then
				local known = rigInfo[char]
				if known and os.clock() - known.sampledAt < STAND_SAMPLE_SEC then
					continue
				end
				gaitSpeed[char], gaitMoving[char], gaitDir[char] = nil, nil, nil
				-- Remember the standing HipHeight so the crouch IK knows how far the body was lowered
				local hum = char:FindFirstChildOfClass("Humanoid")
				local lt = char:FindFirstChild("LowerTorso")
				if hum and lt then
					local info = getRigInfo(char)
					info.sampledAt = os.clock()
					info.baseHH = hum.HipHeight
					local hipA = lt:FindFirstChild("LeftHipRigAttachment")
					local foot = char:FindFirstChild("LeftFoot")
					local ankA = if foot then foot:FindFirstChild("LeftAnkleRigAttachment") else nil
					if hipA and ankA and hipA:IsA("Attachment") and ankA:IsA("Attachment") then
						local span = hipA.WorldPosition.Y - ankA.WorldPosition.Y
						if span > 0.3 then
							info.restSpan = math.max(info.restSpan or 0, span) -- max: walk cycles briefly bend the knee
						end
					end
				end
			end
			if cur > 0.005 then
				applyCrouchPose(char, cur, dt)
			end
		end
	end)
end

return MovementController
