--!strict
-- StarterPlayerScripts.RZ_Client.MovementController
-- Walk/Sprint/Crouch with Stamina, Camera Bob & Tilt, Exhausted Breathing hook, Thrown Noise Lure [G], and Mobile buttons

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
local bobPhase = 0
local currentTilt = 0
local currentCrouchY = 0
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

	-- per-frame: camera bob, tilt, crouch offset, and stamina drain/regen tied to character velocity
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

		local isReduced = reducedMotion or GuiService.ReducedMotionEnabled
		local bobY = 0
		local bobX = 0
		if moving and not isReduced then
			local freq = if actualSprint then Config.CameraBobFrequencySprint elseif isCrouching then 4.5 else Config.CameraBobFrequencyWalk
			local amp = if actualSprint then Config.CameraBobAmplitudeSprint elseif isCrouching then 0.05 else Config.CameraBobAmplitudeWalk
			bobPhase += dt * freq
			bobY = math.sin(bobPhase) * amp
			bobX = math.cos(bobPhase * 0.5) * amp * 0.5
		else
			bobPhase = 0
		end

		hum.CameraOffset = Vector3.new(bobX, currentCrouchY + bobY, 0)

		local cam = workspace.CurrentCamera
		if cam and cam.CameraType == Enum.CameraType.Custom and not isReduced and not hidden then
			local rightVel = hrp.CFrame.RightVector:Dot(vel)
			local targetTilt = math.clamp(-rightVel / 20, -1, 1) * math.rad(Config.CameraTiltMaxDeg)
			currentTilt += (targetTilt - currentTilt) * math.min(1, dt * 8)
			if math.abs(currentTilt) > 0.001 then
				cam.CFrame = cam.CFrame * CFrame.Angles(0, 0, currentTilt)
			end
		end
	end)
end

return MovementController
