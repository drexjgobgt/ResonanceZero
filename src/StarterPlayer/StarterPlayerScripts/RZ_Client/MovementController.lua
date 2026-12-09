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
	if crouch ~= lastSentCrouch or sprint ~= lastSentSprint then
		lastSentCrouch = crouch
		lastSentSprint = sprint
		MovementStateRemote:FireServer(crouch, sprint)
	end
end

function MovementController.SetEnabled(state: boolean)
	enabled = state
	if not state then
		wantSprint = false
		isCrouching = false
		AudioController.SetLowStamina(false)
		pushServerMovementState(false, false)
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

		localPlayer:SetAttribute("Stamina", math.floor(stamina + 0.5))
		AudioController.SetLowStamina(stamina < Config.StaminaLowBreathThreshold)
		if onStaminaChanged then
			onStaminaChanged(stamina / Config.StaminaMax)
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
		hum.CameraOffset = Vector3.new(0, currentCrouchY, 0)

		-- Smooth local HipHeight crouch drop (mirrors server NoiseService so third-person Lobby & vents work identically to in-match)
		if localBaseHipHeight == nil or (not isCrouching and hum.HipHeight > (localBaseHipHeight or 0) + 0.05) then
			if not isCrouching then
				localBaseHipHeight = hum.HipHeight
			end
		end
		if localBaseHipHeight and not hidden then
			local targetHH = if isCrouching then math.max(0.5, localBaseHipHeight - 0.85) else localBaseHipHeight
			hum.HipHeight += (targetHH - hum.HipHeight) * math.min(1, dt * 12)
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
	type RigInfo = { l1: number, l2: number, baseHH: number?, restSpan: number? }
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
		info = { l1 = math.max(l1, 0.2), l2 = math.max(l2, 0.2), baseHH = nil, restSpan = nil }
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

	local CROUCH_EXTRA_ROOT_DROP = 0.15 -- pelvis drop on top of the HipHeight drop
	local GAIT_STRIDE = 0.42 -- foot travel forward/back while crouch-walking (studs)
	local GAIT_LIFT = 0.28 -- swing-foot lift (studs)
	local GAIT_RATE = 1.9 -- phase radians per stud travelled

	local function applyCrouchPose(char: Model, alpha: number, dt: number)
		if alpha <= 0.005 then return end
		local lowerTorso = char:FindFirstChild("LowerTorso")
		local hum = char:FindFirstChildOfClass("Humanoid")
		local hrp = char:FindFirstChild("HumanoidRootPart") :: BasePart?
		if lowerTorso and hum and hrp then
			-- R15 tactical crouch: pelvis drop + IK legs that keep both feet ON the floor, and a procedural
			-- crouch-walk gait that REPLACES the avatar's own walk legs so every player crouch-walks identically.
			local info = getRigInfo(char)
			local rootM = findMotor(char, "LowerTorso", "Root")
			local waistM = findMotor(char, "UpperTorso", "Waist")
			local neckM = findMotor(char, "Head", "Neck")
			local lHip = findMotor(char, "LeftUpperLeg", "LeftHip")
			local rHip = findMotor(char, "RightUpperLeg", "RightHip")
			local lKnee = findMotor(char, "LeftLowerLeg", "LeftKnee")
			local rKnee = findMotor(char, "RightLowerLeg", "RightKnee")
			local lAnkle = findMotor(char, "LeftFoot", "LeftAnkle")
			local rAnkle = findMotor(char, "RightFoot", "RightAnkle")
			local lShoulder = findMotor(char, "LeftUpperArm", "LeftShoulder")
			local rShoulder = findMotor(char, "RightUpperArm", "RightShoulder")

			-- Total body drop = HipHeight already removed (server/local) + our extra pelvis drop.
			local baseHH = info.baseHH or hum.HipHeight
			local hhDrop = math.max(0, baseHH - hum.HipHeight)
			local rootDrop = CROUCH_EXTRA_ROOT_DROP * alpha
			local legLen = info.l1 + info.l2
			-- restSpan = measured standing hip->ankle height (more exact than l1+l2 for bent idle poses / custom rigs)
			local span = math.min(info.restSpan or legLen, legLen)
			local totalDrop = math.min(hhDrop + rootDrop, span * 0.62)
			local down = span - totalDrop

			-- Gait phase from horizontal ground speed (direction-aware so walking backwards steps backwards)
			local vel = hrp.AssemblyLinearVelocity
			local flat = Vector3.new(vel.X, 0, vel.Z)
			local speed = flat.Magnitude
			local moving = math.clamp((speed - 0.4) / 2.0, 0, 1)
			local dir = if speed > 0.4 and flat:Dot(hrp.CFrame.LookVector) < -0.2 then -1 else 1
			local ph = (gaitPhase[char] or 0) + dt * speed * GAIT_RATE * dir
			gaitPhase[char] = ph % (math.pi * 2)

			local stride = GAIT_STRIDE * moving
			local lift = GAIT_LIFT * moving
			local lFwd = math.sin(ph) * stride + 0.08
			local rFwd = -math.sin(ph) * stride + 0.08
			local lDown = down - math.max(0, math.cos(ph)) * lift
			local rDown = down - math.max(0, -math.cos(ph)) * lift

			local lH, lK, lA = solveLeg(info.l1, info.l2, lFwd, lDown)
			local rH, rK, rA = solveLeg(info.l1, info.l2, rFwd, rDown)

			local function blend(m: any, target: CFrame)
				if m then
					m.Transform = m.Transform:Lerp(target, alpha)
				end
			end
			if rootM then
				-- Override (not add to) the walk animation's pelvis bob/tilt, otherwise the feet dip into the floor mid-stride
				rootM.Transform = rootM.Transform:Lerp(CFrame.new(0, -CROUCH_EXTRA_ROOT_DROP, 0), alpha)
			end
			blend(lHip, CFrame.Angles(lH, 0, math.rad(-4)))
			blend(rHip, CFrame.Angles(rH, 0, math.rad(4)))
			blend(lKnee, CFrame.Angles(lK, 0, 0))
			blend(rKnee, CFrame.Angles(rK, 0, 0))
			blend(lAnkle, CFrame.Angles(lA, 0, 0))
			blend(rAnkle, CFrame.Angles(rA, 0, 0))
			-- Arms: low ready pose with a small counter-swing in time with the legs
			blend(lShoulder, CFrame.Angles(math.rad(18) - math.sin(ph) * 0.35 * moving, 0, 0))
			blend(rShoulder, CFrame.Angles(math.rad(18) + math.sin(ph) * 0.35 * moving, 0, 0))
			if waistM then
				waistM.Transform = waistM.Transform * CFrame.Angles(math.rad(-20) * alpha, 0, 0)
			end
			if neckM then
				neckM.Transform = neckM.Transform * CFrame.Angles(math.rad(15) * alpha, 0, 0)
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
				-- Remember the standing HipHeight so the crouch IK knows how far the body was lowered
				local hum = char:FindFirstChildOfClass("Humanoid")
				local lt = char:FindFirstChild("LowerTorso")
				if hum and lt then
					local info = getRigInfo(char)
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
