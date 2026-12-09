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

	local function applyCrouchPose(char: Model, alpha: number)
		if alpha <= 0.005 then return end
		local lowerTorso = char:FindFirstChild("LowerTorso")
		if lowerTorso then
			-- R15 procedural tactical crouch (pelvis drop + forward waist lean + knee/hip bend)
			local rootM = findMotor(char, "LowerTorso", "Root")
			local waistM = findMotor(char, "UpperTorso", "Waist")
			local lHip = findMotor(char, "LeftUpperLeg", "LeftHip")
			local rHip = findMotor(char, "RightUpperLeg", "RightHip")
			local lKnee = findMotor(char, "LeftLowerLeg", "LeftKnee")
			local rKnee = findMotor(char, "RightLowerLeg", "RightKnee")
			local lAnkle = findMotor(char, "LeftFoot", "LeftAnkle")
			local rAnkle = findMotor(char, "RightFoot", "RightAnkle")
			local neckM = findMotor(char, "Head", "Neck")

			if rootM then
				rootM.Transform = rootM.Transform * CFrame.new(0, -0.55 * alpha, 0)
			end
			if waistM then
				waistM.Transform = waistM.Transform * CFrame.Angles(math.rad(-22) * alpha, 0, 0)
			end
			if neckM then
				neckM.Transform = neckM.Transform * CFrame.Angles(math.rad(16) * alpha, 0, 0)
			end
			if lHip then
				lHip.Transform = lHip.Transform * CFrame.Angles(math.rad(56) * alpha, 0, math.rad(-4) * alpha)
			end
			if rHip then
				rHip.Transform = rHip.Transform * CFrame.Angles(math.rad(56) * alpha, 0, math.rad(4) * alpha)
			end
			if lKnee then
				lKnee.Transform = lKnee.Transform * CFrame.Angles(math.rad(-78) * alpha, 0, 0)
			end
			if rKnee then
				rKnee.Transform = rKnee.Transform * CFrame.Angles(math.rad(-78) * alpha, 0, 0)
			end
			if lAnkle then
				lAnkle.Transform = lAnkle.Transform * CFrame.Angles(math.rad(22) * alpha, 0, 0)
			end
			if rAnkle then
				rAnkle.Transform = rAnkle.Transform * CFrame.Angles(math.rad(22) * alpha, 0, 0)
			end
		else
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
			if cur > 0.005 then
				applyCrouchPose(char, cur)
			end
		end
	end)
end

return MovementController
