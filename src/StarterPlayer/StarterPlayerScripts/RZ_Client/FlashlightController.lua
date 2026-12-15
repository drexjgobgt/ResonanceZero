--!strict
-- StarterPlayerScripts.RZ_Client.FlashlightController
-- Flashlight toggle [F], battery drain/regen, low-battery & fear/entity-stress output modulation
-- (respects ReduceFlashing & ReducedMotionEnabled), and a camera-aligned 3-layer handheld torch rig:
--   1) Main shadow-casting hot-spot SpotLight (tight bright core, 20-30+ stud throw)
--   2) Shadowless wide spill SpotLight (soft cone edge + warm room spill)
--   3) Shadowless forward-low near-field PointLight (floor & close-wall bounce fill)
-- Zero camera motion (never writes Camera.CFrame or FieldOfView).

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local FlashlightToggleRemote = Remotes:WaitForChild("FlashlightToggle") :: RemoteEvent

local AudioController = require(script.Parent:WaitForChild("AudioController"))

local FlashlightController = {}

-- === Optical rig constants (handheld torch profile) ===
-- Main beam (ONLY shadow-casting light on the rig; one per player is mobile-safe)
local HOTSPOT_BRIGHTNESS = 18.0
local HOTSPOT_ANGLE = 32
local HOTSPOT_RANGE = 60

-- Wide soft cone edge + ambient room spill (shadowless, cheap deferred light)
local SPILL_BRIGHTNESS = 3.6
local SPILL_ANGLE = 84
local SPILL_RANGE = 38

-- Subtle forward-low near-field fill so the floor right in front of the player is never black
local NEAR_FILL_BRIGHTNESS = 1.7
local NEAR_FILL_RANGE = 16

-- Slightly warm halogen palette for FL_Standard (counteracts cool facility ColorCorrection tint
-- and gives a natural reflector gradient from crisp warm-white core to warmer amber-cream spill)
local STANDARD_CORE_COLOR = Color3.fromRGB(255, 242, 218)
local STANDARD_SPILL_COLOR = Color3.fromRGB(255, 224, 180)
local STANDARD_FILL_COLOR = Color3.fromRGB(240, 214, 178)
local LOW_BATTERY_SAG_COLOR = Color3.fromRGB(255, 196, 128)
local STRESS_DRAIN_COLOR = Color3.fromRGB(210, 224, 220)

-- Handheld camera-space offsets (read-only Camera.CFrame; never modifies camera)
local HANDHELD_OFFSET = Vector3.new(0.36, -0.34, -0.18)
local FILL_OFFSET = Vector3.new(0.14, -0.78, -1.45)
local FOCUS_RAY_DIST = 48
local MIN_FOCUS_DIST = 4.0
local MAX_FOCUS_DIST = 32.0
local CLOSE_WALL_START_DIST = 7.5
local CLOSE_WALL_SPAN = 6.0

-- Skin preview lookup from Config.Cosmetics.Flashlights
local skinColorById: { [string]: Color3 } = {}
if Config.Cosmetics and Config.Cosmetics.Flashlights then
	for _, item in ipairs(Config.Cosmetics.Flashlights) do
		if typeof(item.id) == "string" and typeof(item.beamPreview) == "Color3" then
			skinColorById[item.id] = item.beamPreview
		end
	end
end

local localPlayer = Players.LocalPlayer
local enabled = false
local isOn = false
local battery = Config.FlashlightMaxBattery
local reduceFlashing = false
local fearStress = 0
local entityStress = 0
local onChangedCb: ((boolean, number) -> ())? = nil

-- Sync & modulation state (no per-frame allocations)
local lastLocalToggleAt = 0
local warmupAlpha = 1
local smoothClose = 0
local smoothOutput = 1
local dipTimer = 0
local dipHoldLeft = 0
local dipTarget = 1
local steadyClock = 0

-- Local-only world-space attachments & lights on workspace.Terrain (survive respawn, zero self-shadowing)
local beamAttachment: Attachment? = nil
local hotSpotLight: SpotLight? = nil
local spillConeLight: SpotLight? = nil
local fillAttachment: Attachment? = nil
local nearFillLight: PointLight? = nil
local dustAttachment: Attachment? = nil
local dustEmitter: ParticleEmitter? = nil

-- Cached character/server-light refs to avoid tree searches and table allocations every RenderStepped
local cachedChar: Model? = nil
local cachedServerSpot: SpotLight? = nil
local cachedRayChar: Model? = nil
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.RespectCanCollide = true

local function isReducedFlashing(): boolean
	return reduceFlashing or GuiService.ReducedMotionEnabled
end

local function disableHeldShadows(held: Instance)
	for _, desc in ipairs(held:GetDescendants()) do
		if desc:IsA("BasePart") and desc.CastShadow then
			desc.CastShadow = false
		end
	end
end

local function findActiveSpotLight(char: Model?): SpotLight?
	if not char then
		cachedChar = nil
		cachedServerSpot = nil
		return nil
	end

	if cachedChar == char and cachedServerSpot and cachedServerSpot.Parent and cachedServerSpot:IsDescendantOf(char) then
		return cachedServerSpot
	end

	cachedChar = char
	cachedServerSpot = nil

	local held = char:FindFirstChild("RZ_EquippedFlashlight")
	if held then
		disableHeldShadows(held)
		local spot = held:FindFirstChild("RZ_Flashlight", true)
		if spot and spot:IsA("SpotLight") then
			cachedServerSpot = spot
			return spot
		end
	end

	local head = char:FindFirstChild("Head")
	local fallback = if head then head:FindFirstChild("RZ_Flashlight") else nil
	if fallback and fallback:IsA("SpotLight") then
		cachedServerSpot = fallback
		return fallback
	end
	return nil
end

local function resolveBeamPalette(serverSpot: SpotLight?): (Color3, Color3, Color3)
	local skinId = tostring(localPlayer:GetAttribute("Equipped_Flashlight") or "FL_Standard")
	if skinId == "" or skinId == "FL_Standard" then
		return STANDARD_CORE_COLOR, STANDARD_SPILL_COLOR, STANDARD_FILL_COLOR
	end

	local baseColor = skinColorById[skinId]
	if not baseColor and serverSpot then
		baseColor = serverSpot.Color
	end
	if not baseColor then
		return STANDARD_CORE_COLOR, STANDARD_SPILL_COLOR, STANDARD_FILL_COLOR
	end

	-- Keep a hotter, slightly cleaner core while preserving the cosmetic skin's signature hue in the spill & fill
	local coreColor = baseColor:Lerp(Color3.fromRGB(255, 250, 242), 0.24)
	local spillColor = baseColor
	local fillColor = baseColor:Lerp(Color3.fromRGB(240, 224, 200), 0.15)
	return coreColor, spillColor, fillColor
end

local function ensureLocalRig(): boolean
	local terrain = workspace.Terrain
	if not terrain then return false end

	if not (beamAttachment and beamAttachment.Parent == terrain) then
		local exBeam = terrain:FindFirstChild("RZ_FP_BeamAtt")
		if exBeam and exBeam:IsA("Attachment") then
			beamAttachment = exBeam
		else
			local att = Instance.new("Attachment")
			att.Name = "RZ_FP_BeamAtt"
			att.Parent = terrain
			beamAttachment = att
		end
	end
	local bAtt = beamAttachment :: Attachment

	if not (hotSpotLight and hotSpotLight.Parent == bAtt) then
		local exHot = bAtt:FindFirstChild("RZ_FP_HotSpot")
		if exHot and exHot:IsA("SpotLight") then
			hotSpotLight = exHot
		else
			local sl = Instance.new("SpotLight")
			sl.Name = "RZ_FP_HotSpot"
			sl.Face = Enum.NormalId.Front
			sl.Shadows = true
			sl.Angle = HOTSPOT_ANGLE
			sl.Range = HOTSPOT_RANGE
			sl.Brightness = HOTSPOT_BRIGHTNESS
			sl.Color = STANDARD_CORE_COLOR
			sl.Enabled = false
			sl.Parent = bAtt
			hotSpotLight = sl
		end
	end

	if not (spillConeLight and spillConeLight.Parent == bAtt) then
		local exSpill = bAtt:FindFirstChild("RZ_FP_SpillCone")
		if exSpill and exSpill:IsA("SpotLight") then
			spillConeLight = exSpill
		else
			local sl = Instance.new("SpotLight")
			sl.Name = "RZ_FP_SpillCone"
			sl.Face = Enum.NormalId.Front
			sl.Shadows = false
			sl.Angle = SPILL_ANGLE
			sl.Range = SPILL_RANGE
			sl.Brightness = SPILL_BRIGHTNESS
			sl.Color = STANDARD_SPILL_COLOR
			sl.Enabled = false
			sl.Parent = bAtt
			spillConeLight = sl
		end
	end

	if not (fillAttachment and fillAttachment.Parent == terrain) then
		local exFillAtt = terrain:FindFirstChild("RZ_FP_FillAtt")
		if exFillAtt and exFillAtt:IsA("Attachment") then
			fillAttachment = exFillAtt
		else
			local att = Instance.new("Attachment")
			att.Name = "RZ_FP_FillAtt"
			att.Parent = terrain
			fillAttachment = att
		end
	end
	local fAtt = fillAttachment :: Attachment

	if not (nearFillLight and nearFillLight.Parent == fAtt) then
		local exFill = fAtt:FindFirstChild("RZ_FP_NearFill")
		if exFill and exFill:IsA("PointLight") then
			nearFillLight = exFill
		else
			local pl = Instance.new("PointLight")
			pl.Name = "RZ_FP_NearFill"
			pl.Shadows = false
			pl.Range = NEAR_FILL_RANGE
			pl.Brightness = NEAR_FILL_BRIGHTNESS
			pl.Color = STANDARD_FILL_COLOR
			pl.Enabled = false
			pl.Parent = fAtt
			nearFillLight = pl
		end
	end

	if not (dustAttachment and dustAttachment.Parent == terrain) then
		local exDustAtt = terrain:FindFirstChild("RZ_FP_DustAtt")
		if exDustAtt and exDustAtt:IsA("Attachment") then
			dustAttachment = exDustAtt
			dustEmitter = exDustAtt:FindFirstChildOfClass("ParticleEmitter")
		else
			local att = Instance.new("Attachment")
			att.Name = "RZ_FP_DustAtt"
			att.Parent = terrain

			local pe = Instance.new("ParticleEmitter")
			pe.Name = "RZ_FlashlightDust"
			pe.Color = ColorSequence.new(STANDARD_SPILL_COLOR)
			pe.Size = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.022),
				NumberSequenceKeypoint.new(0.45, 0.048),
				NumberSequenceKeypoint.new(1, 0.014),
			})
			pe.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.22, 0.48),
				NumberSequenceKeypoint.new(0.75, 0.58),
				NumberSequenceKeypoint.new(1, 1),
			})
			pe.Lifetime = NumberRange.new(1.6, 3.0)
			pe.Rate = 9
			pe.Speed = NumberRange.new(0.10, 0.34)
			pe.SpreadAngle = Vector2.new(180, 180)
			pe.LightInfluence = 0.55
			pe.LightEmission = 0.35
			pe.Enabled = false
			pe.Parent = att

			dustAttachment = att
			dustEmitter = pe
		end
	end

	return true
end

local function setLocalRigEnabled(on: boolean)
	if hotSpotLight then
		hotSpotLight.Enabled = on
	end
	if spillConeLight then
		spillConeLight.Enabled = on
	end
	if nearFillLight then
		nearFillLight.Enabled = on
	end
	if dustEmitter then
		local allowDust = on and (localPlayer:GetAttribute("InMatch") == true) and Lighting.GlobalShadows
		dustEmitter.Enabled = allowDust
	end
end

local function updateFillLight(_spot: SpotLight?, on: boolean)
	-- Ensures local optical rig exists and disables it promptly when off;
	-- live per-frame brightness/color/position updates run in updateLocalRigFrame.
	if not ensureLocalRig() then return end
	if not on then
		setLocalRigEnabled(false)
	end
end

-- Computes organic brightness multiplier, range scale, and tint shift for battery low & fear/entity stress.
-- Respects ReduceFlashing and GuiService.ReducedMotionEnabled (strictly smooth dim, zero strobing).
local function stepOutputModulation(dt: number): (number, number, number, number)
	steadyClock += dt
	local reduced = isReducedFlashing()
	local stress = math.max(entityStress, if fearStress > 0.52 then (fearStress - 0.52) / 0.48 else 0)
	local lowBattFrac = if battery < Config.FlashlightFlickerThreshold
		then math.clamp(1 - (battery / Config.FlashlightFlickerThreshold), 0, 1)
		else 0

	local targetOutput = 1.0
	local rangeScale = 1.0
	local warmSag = 0.0
	local stressShift = 0.0

	if lowBattFrac > 0 then
		-- Voltage sag: dim output, warm amber shift, shorter throw
		local baseLevel = math.clamp(0.92 - lowBattFrac * 0.52, 0.38, 0.92)
		rangeScale = math.clamp(1.0 - lowBattFrac * 0.26, 0.74, 1.0)
		warmSag = math.clamp(lowBattFrac * 0.65, 0, 0.65)

		if reduced then
			-- Flash-free monotonic dim under ReduceFlashing
			targetOutput = baseLevel
		else
			-- Gentle organic wave + capped brief sputter dips (never harsh 60Hz strobing)
			local drift = math.sin(steadyClock * 4.3) * 0.06 + math.sin(steadyClock * 9.7) * 0.04
			if dipHoldLeft > 0 then
				dipHoldLeft -= dt
				targetOutput = dipTarget
			else
				dipTimer += dt
				local cadence = math.clamp(0.75 - lowBattFrac * 0.40, 0.32, 0.75)
				if dipTimer >= cadence then
					dipTimer = 0
					local chance = math.clamp(0.22 + lowBattFrac * 0.38, 0.22, 0.60)
					if math.random() < chance then
						dipHoldLeft = 0.07 + math.random() * 0.08
						dipTarget = math.clamp(baseLevel * (0.28 + (1 - lowBattFrac) * 0.28), 0.18, 0.55)
						targetOutput = dipTarget
					else
						targetOutput = math.clamp(baseLevel + drift, 0.32, 0.96)
					end
				else
					targetOutput = math.clamp(baseLevel + drift, 0.32, 0.96)
				end
			end
		end
	elseif stress > 0.12 then
		local baseLevel = math.clamp(1.0 - stress * 0.24, 0.72, 1.0)
		rangeScale = math.clamp(1.0 - stress * 0.14, 0.84, 1.0)
		stressShift = math.clamp(stress * 0.28, 0, 0.28)

		if reduced then
			-- Smooth, flash-free dim under ReduceFlashing
			targetOutput = math.clamp(1.0 - stress * 0.28, 0.68, 1.0)
		else
			local tensionWave = math.sin(steadyClock * 5.6) * (0.04 * stress)
			if dipHoldLeft > 0 then
				dipHoldLeft -= dt
				targetOutput = dipTarget
			else
				dipTimer += dt
				local cadence = math.clamp(0.68 - stress * 0.34, 0.28, 0.68)
				if dipTimer >= cadence then
					dipTimer = 0
					local chance = math.clamp(0.14 + stress * 0.34, 0.14, 0.48)
					if math.random() < chance then
						dipHoldLeft = 0.06 + math.random() * 0.08
						dipTarget = math.clamp(0.28 + (1 - stress) * 0.34, 0.24, 0.64)
						targetOutput = dipTarget
					else
						targetOutput = math.clamp(baseLevel + tensionWave, 0.55, 1.0)
					end
				else
					targetOutput = math.clamp(baseLevel + tensionWave, 0.55, 1.0)
				end
			end
		end
	else
		dipTimer = 0
		dipHoldLeft = 0
		dipTarget = 1.0
		targetOutput = 1.0
	end

	-- Smooth filament inertia (fast enough to read as unsteady sputter, smooth enough to avoid harsh pops)
	local lerpRate = if reduced then 6 else 22
	smoothOutput += (targetOutput - smoothOutput) * math.min(1, dt * lerpRate)
	warmupAlpha = math.min(1, warmupAlpha + dt / 0.07)

	local finalOutput = math.clamp(smoothOutput * warmupAlpha, 0.12, 1.0)
	return finalOutput, rangeScale, warmSag, stressShift
end

local function updateLocalRigFrame(dt: number)
	local char = localPlayer.Character
	local serverSpot = findActiveSpotLight(char)

	-- Sync if an external server call / harness enabled the flashlight directly
	if enabled and (os.clock() - lastLocalToggleAt) > 0.45 then
		local attrOn = localPlayer:GetAttribute("FlashlightOn") == true
		local spotForceOn = serverSpot ~= nil and serverSpot.Enabled
		if (attrOn or spotForceOn) and not isOn then
			isOn = true
			warmupAlpha = 1
			if onChangedCb then
				onChangedCb(isOn, battery)
			end
		elseif (not attrOn) and isOn and not spotForceOn then
			isOn = false
			if onChangedCb then
				onChangedCb(isOn, battery)
			end
		end
	end

	local effectiveOn = isOn and (char ~= nil)
	if not effectiveOn then
		setLocalRigEnabled(false)
		return
	end

	if not ensureLocalRig() then return end

	-- Mute the server-replicated SpotLight locally so only ONE shadow-casting light renders for the local player.
	-- (Local edits do not replicate, so teammates in co-op continue to see our replicated beam.)
	if serverSpot and serverSpot.Enabled then
		serverSpot.Enabled = false
	end

	-- Update RaycastParams exclude list only when the character model changes (zero per-frame table allocation)
	if cachedRayChar ~= char then
		cachedRayChar = char
		rayParams.FilterDescendantsInstances = { char :: Instance }
	end

	local cam = workspace.CurrentCamera
	local head = (char :: Model):FindFirstChild("Head")
	local headPart = if head and head:IsA("BasePart") then head else nil
	if not cam and not headPart then
		setLocalRigEnabled(false)
		return
	end

	local isFirstPerson = false
	if cam then
		if localPlayer.CameraMode == Enum.CameraMode.LockFirstPerson or not headPart then
			isFirstPerson = true
		else
			isFirstPerson = (cam.CFrame.Position - headPart.Position).Magnitude < 3.0
		end
	end

	local beamCF: CFrame
	local fillPos: Vector3
	local dustPos: Vector3
	local aimDist = FOCUS_RAY_DIST

	if isFirstPerson and cam then
		local camCF = cam.CFrame
		local camPos = camCF.Position
		local camLook = camCF.LookVector

		-- 1) Raycast along camera crosshair for beam convergence & close-wall auto-exposure
		local aimHit = workspace:Raycast(camPos, camLook * FOCUS_RAY_DIST, rayParams)
		if aimHit then
			aimDist = aimHit.Distance
		end

		-- 2) Handheld origin slightly right & below eye, raycast-clamped so it never clips into a wall
		local desiredOrigin = camCF:PointToWorldSpace(HANDHELD_OFFSET)
		local originVec = desiredOrigin - camPos
		local originHit = workspace:Raycast(camPos, originVec, rayParams)
		local beamOrigin = if originHit
			then camPos + originVec.Unit * math.max(0.05, originHit.Distance - 0.14)
			else desiredOrigin

		local focusDist = math.clamp(aimDist, MIN_FOCUS_DIST, MAX_FOCUS_DIST)
		local focusPoint = camPos + camLook * focusDist
		beamCF = CFrame.lookAt(beamOrigin, focusPoint, camCF.UpVector)

		-- 3) Near-field floor fill offset slightly forward & low, raycast-clamped against walls
		local desiredFill = camCF:PointToWorldSpace(FILL_OFFSET)
		local fillVec = desiredFill - camPos
		local fillHit = workspace:Raycast(camPos, fillVec, rayParams)
		fillPos = if fillHit
			then camPos + fillVec.Unit * math.max(0.12, fillHit.Distance - 0.25)
			else desiredFill

		-- 4) Dust motes centered mid-beam (pulled closer if facing a near wall so they never spawn behind it)
		local dustDist = math.clamp(aimDist * 0.60, 1.8, 5.5)
		dustPos = camPos + camLook * dustDist
	else
		-- Third-person (e.g. Lobby Classic camera): anchor cleanly to Head looking forward, zero self-shadow
		local baseCF = if headPart then headPart.CFrame else (cam :: Camera).CFrame
		beamCF = baseCF * CFrame.new(0.42, -0.32, -0.65)
		fillPos = (baseCF * CFrame.new(0.1, -0.65, -1.5)).Position
		dustPos = (baseCF * CFrame.new(0, -0.1, -5.0)).Position
	end

	-- Smooth close-wall exposure/bounce adaptation (prevents white blowout up close while keeping full 20-30 stud throw)
	local targetClose = math.clamp((CLOSE_WALL_START_DIST - aimDist) / CLOSE_WALL_SPAN, 0, 1)
	smoothClose += (targetClose - smoothClose) * math.min(1, dt * 10)
	local hotCloseScale = 1 - smoothClose * 0.44
	local spillCloseScale = 1 - smoothClose * 0.18
	local fillBounceScale = 1 + smoothClose * 0.35

	local outputScale, rangeScale, warmSag, stressShift = stepOutputModulation(dt)
	local coreBase, spillBase, fillBase = resolveBeamPalette(serverSpot)

	local coreColor = coreBase
	local spillColor = spillBase
	local fillColor = fillBase
	if warmSag > 0.001 then
		coreColor = coreColor:Lerp(LOW_BATTERY_SAG_COLOR, warmSag * 0.75)
		spillColor = spillColor:Lerp(LOW_BATTERY_SAG_COLOR, warmSag)
		fillColor = fillColor:Lerp(LOW_BATTERY_SAG_COLOR, warmSag)
	elseif stressShift > 0.001 then
		coreColor = coreColor:Lerp(STRESS_DRAIN_COLOR, stressShift)
		spillColor = spillColor:Lerp(STRESS_DRAIN_COLOR, stressShift * 0.8)
	end

	local bAtt = beamAttachment :: Attachment
	bAtt.WorldCFrame = beamCF
	local fAtt = fillAttachment :: Attachment
	fAtt.WorldPosition = fillPos
	local dAtt = dustAttachment :: Attachment
	dAtt.WorldPosition = dustPos

	local hs = hotSpotLight :: SpotLight
	hs.Color = coreColor
	hs.Brightness = HOTSPOT_BRIGHTNESS * outputScale * hotCloseScale
	hs.Range = math.clamp(HOTSPOT_RANGE * rangeScale, 12, 60)
	hs.Angle = HOTSPOT_ANGLE
	hs.Enabled = true

	local sc = spillConeLight :: SpotLight
	sc.Color = spillColor
	sc.Brightness = SPILL_BRIGHTNESS * outputScale * spillCloseScale
	sc.Range = math.clamp(SPILL_RANGE * rangeScale, 10, 60)
	sc.Angle = SPILL_ANGLE
	sc.Enabled = true

	local nf = nearFillLight :: PointLight
	nf.Color = fillColor
	nf.Brightness = NEAR_FILL_BRIGHTNESS * outputScale * fillBounceScale
	nf.Range = math.clamp(NEAR_FILL_RANGE * (0.85 + 0.15 * rangeScale), 8, 60)
	nf.Enabled = true

	if dustEmitter then
		local allowDust = (localPlayer:GetAttribute("InMatch") == true) and Lighting.GlobalShadows
		dustEmitter.Enabled = allowDust
		if allowDust then
			dustEmitter.Color = ColorSequence.new(spillColor)
		end
	end
end

function FlashlightController.SetReduceFlashing(val: boolean)
	reduceFlashing = val
end

function FlashlightController.SetFearAndEntityStress(fear: number, entityClose: number)
	fearStress = math.clamp(fear, 0, 1)
	entityStress = math.clamp(entityClose, 0, 1)
end

function FlashlightController.SetCallback(cb: (boolean, number) -> ())
	onChangedCb = cb
end

function FlashlightController.ResetBattery()
	battery = Config.FlashlightMaxBattery
	if onChangedCb then
		onChangedCb(isOn, battery)
	end
end

function FlashlightController.SetActive(active: boolean)
	enabled = active
	if not active and isOn then
		isOn = false
		lastLocalToggleAt = os.clock()
		setLocalRigEnabled(false)
		FlashlightToggleRemote:FireServer(false)
		if onChangedCb then
			onChangedCb(isOn, battery)
		end
	elseif active and localPlayer:GetAttribute("FlashlightOn") == true and not isOn then
		isOn = true
		warmupAlpha = 1
		if onChangedCb then
			onChangedCb(isOn, battery)
		end
	end
end

function FlashlightController.Toggle()
	if not enabled then return end
	if not isOn and battery <= 1 then
		AudioController.PlayUiError()
		return
	end
	isOn = not isOn
	lastLocalToggleAt = os.clock()
	if isOn then
		warmupAlpha = 0.35
	else
		setLocalRigEnabled(false)
	end
	AudioController.PlayOneShot("FlashlightClick", if isOn then 1.32 else 1.05, 0.85)
	FlashlightToggleRemote:FireServer(isOn)
	if onChangedCb then
		onChangedCb(isOn, battery)
	end
end

function FlashlightController.Init()
	ContextActionService:BindAction("RZ_Flashlight", function(_, inputState)
		if not enabled then return Enum.ContextActionResult.Pass end
		if inputState == Enum.UserInputState.Begin then
			FlashlightController.Toggle()
		end
		return Enum.ContextActionResult.Sink
	end, true, Enum.KeyCode.F, Enum.KeyCode.ButtonY)
	ContextActionService:SetTitle("RZ_Flashlight", "LIGHT")
	ContextActionService:SetPosition("RZ_Flashlight", UDim2.new(1, -85, 1, -66))

	-- Sync if server toggles FlashlightOn directly (respawn reset, lobby/match transitions, or test harness)
	if localPlayer:GetAttribute("FlashlightOn") == true then
		isOn = true
		warmupAlpha = 1
	end
	localPlayer:GetAttributeChangedSignal("FlashlightOn"):Connect(function()
		if (os.clock() - lastLocalToggleAt) < 0.35 then return end
		local attrOn = localPlayer:GetAttribute("FlashlightOn") == true
		if attrOn ~= isOn then
			isOn = attrOn
			if isOn then
				warmupAlpha = 1
			else
				setLocalRigEnabled(false)
			end
			if onChangedCb then
				onChangedCb(isOn, battery)
			end
		end
	end)

	-- Keep cached character refs fresh across respawns
	localPlayer.CharacterAdded:Connect(function()
		cachedChar = nil
		cachedServerSpot = nil
		cachedRayChar = nil
		setLocalRigEnabled(false)
	end)

	-- Camera-aligned per-frame optical rig update (reads Camera.CFrame only; zero camera motion)
	RunService.RenderStepped:Connect(function(dt: number)
		updateLocalRigFrame(math.min(dt, 0.1))
	end)

	-- Battery drain / passive recharge loop
	task.spawn(function()
		local dt = 0.15
		while true do
			task.wait(dt)
			if not enabled then continue end

			if isOn then
				battery = math.max(0, battery - Config.FlashlightDrainPerSec * dt)
				if battery <= 0 then
					isOn = false
					lastLocalToggleAt = os.clock()
					setLocalRigEnabled(false)
					FlashlightToggleRemote:FireServer(false)
					AudioController.PlayUiError()
				end
			else
				battery = math.min(Config.FlashlightMaxBattery, battery + Config.FlashlightRegenPerSec * dt)
			end

			local spot = findActiveSpotLight(localPlayer.Character)
			updateFillLight(spot, isOn)

			if onChangedCb then
				onChangedCb(isOn, battery)
			end
		end
	end)
end

return FlashlightController
