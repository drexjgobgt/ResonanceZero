--!strict
-- StarterPlayerScripts.RZ_Client.FlashlightController
-- Flashlight toggle [F], battery drain/regen, low-battery & fear/entity-stress output modulation
-- (respects ReduceFlashing & ReducedMotionEnabled), and a camera-aligned 3-layer handheld torch rig
-- hosted on tiny invisible anchored BaseParts in workspace (never Terrain Attachments, which Roblox
-- spatially culls far from origin):
--   1) Main shadow-casting hot-spot SpotLight (tight, bright 24-deg disc, 60-stud throw)
--   2) Shadowless soft penumbra SpotLight (54-deg warm cone edge, drops to shadow outside beam)
--   3) Shadowless forward-low near-field PointLight (restrained floor & foreground bounce)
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

-- === Optical rig constants (high-contrast handheld parabolic torch profile) ===
-- Main beam (ONLY shadow-casting light on the rig; one per player is mobile-safe)
local HOTSPOT_BRIGHTNESS = 40.0
local HOTSPOT_ANGLE = 24
local HOTSPOT_RANGE = 60

-- Soft penumbra / cone edge around the hot disc (shadowless; kept at mid level for r2 reach
-- while reduced slightly from 2.8 so dynamic cast shadows stay crisp and deep)
local SPILL_BRIGHTNESS = 2.1
local SPILL_ANGLE = 54
local SPILL_RANGE = 36

-- Restrained near-field floor bounce (short range & fixed output so it never shines through
-- foreground props like Dampener #1 to erase their cast shadows on rear walls)
local NEAR_FILL_BRIGHTNESS = 0.45
local NEAR_FILL_RANGE = 10

-- Slightly warm halogen palette for FL_Standard (preserves r2's high-luminance reach while
-- contrasting warmly against cool shadows)
local STANDARD_CORE_COLOR = Color3.fromRGB(255, 244, 220)
local STANDARD_SPILL_COLOR = Color3.fromRGB(255, 218, 168)
local STANDARD_FILL_COLOR = Color3.fromRGB(235, 206, 168)
local LOW_BATTERY_SAG_COLOR = Color3.fromRGB(255, 196, 128)
local STRESS_DRAIN_COLOR = Color3.fromRGB(210, 224, 220)

-- Handheld camera-space offsets (read-only Camera.CFrame; never modifies camera).
-- Left-hand off-axis offset (-1.25 left, -0.62 down, -0.62 forward) stays clear of the avatar
-- and creates strong shadow parallax rightward/upward across lit rear walls & doorways.
local HANDHELD_OFFSET = Vector3.new(-1.25, -0.62, -0.62)
local FILL_OFFSET = Vector3.new(-0.20, -0.75, -1.20)
local FOCUS_RAY_DIST = 54
local MIN_FOCUS_DIST = 2.4
local MAX_FOCUS_DIST = 34.0
-- Guard only nose-to-wall (< 3.4 studs) so 4-5 stud dampeners/fuses keep full 40.0 shadow-casting punch
local CLOSE_WALL_START_DIST = 3.4
local CLOSE_WALL_SPAN = 2.2
local TELEPORT_SNAP_DIST = 3.5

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
local lastCamPos: Vector3? = nil

-- Local-only invisible anchored BaseParts in workspace (guaranteed spatial grid & Future lighting support)
local rigFolder: Folder? = nil
local beamPart: Part? = nil
local beamAttachment: Attachment? = nil
local hotSpotLight: SpotLight? = nil
local spillConeLight: SpotLight? = nil
local fillPart: Part? = nil
local nearFillLight: PointLight? = nil
local dustPart: Part? = nil
local dustEmitter: ParticleEmitter? = nil

-- Cached character/server-light refs to avoid tree searches and table allocations every RenderStepped
local cachedChar: Model? = nil
local cachedServerSpot: SpotLight? = nil
local cachedRayChar: Model? = nil
local cachedRayFolder: Folder? = nil
local charShadowsMuted = false
local charShadowsMutedModel: Model? = nil

-- Raycast params: one for solid collidable aim targets, one for opaque shadow-casting near geometry
local aimRayParams = RaycastParams.new()
aimRayParams.FilterType = Enum.RaycastFilterType.Exclude
aimRayParams.RespectCanCollide = true

local nearRayParams = RaycastParams.new()
nearRayParams.FilterType = Enum.RaycastFilterType.Exclude
nearRayParams.RespectCanCollide = false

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

-- Locally disable CastShadow on the local player's own avatar parts while in first person so the
-- shadow-casting hotspot never self-occludes on Head/UpperTorso/Accessories (does not replicate).
local function setLocalCharacterShadowsMuted(char: Model, mute: boolean)
	if charShadowsMuted == mute and charShadowsMutedModel == char then
		return
	end
	charShadowsMuted = mute
	charShadowsMutedModel = char

	local held = char:FindFirstChild("RZ_EquippedFlashlight")
	for _, desc in ipairs(char:GetDescendants()) do
		if desc:IsA("BasePart") then
			if held and desc:IsDescendantOf(held) then
				desc.CastShadow = false
			elseif mute then
				if desc:GetAttribute("RZ_OrigCastShadow") == nil then
					desc:SetAttribute("RZ_OrigCastShadow", desc.CastShadow)
				end
				if desc.CastShadow then
					desc.CastShadow = false
				end
			else
				local orig = desc:GetAttribute("RZ_OrigCastShadow")
				if typeof(orig) == "boolean" then
					desc.CastShadow = orig
				end
			end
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

	-- Keep a hotter, slightly cleaner core while preserving the cosmetic skin's signature hue in the penumbra & fill
	local coreColor = baseColor:Lerp(Color3.fromRGB(255, 250, 242), 0.24)
	local spillColor = baseColor
	local fillColor = baseColor:Lerp(Color3.fromRGB(235, 216, 190), 0.18)
	return coreColor, spillColor, fillColor
end

local function createEmitterPart(name: string, parent: Instance): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = Vector3.new(0.2, 0.2, 0.2)
	p.Transparency = 1
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Massless = true
	p.Parent = parent
	return p
end

local function cleanupLegacyTerrainAttachments()
	local terrain = workspace.Terrain
	if not terrain then
		return
	end
	for _, legacyName in ipairs({ "RZ_FP_BeamAtt", "RZ_FP_FillAtt", "RZ_FP_DustAtt" }) do
		local old = terrain:FindFirstChild(legacyName)
		if old then
			old:Destroy()
		end
	end
end

local function ensureLocalRig(): boolean
	if not (rigFolder and rigFolder.Parent == workspace) then
		local exFolder = workspace:FindFirstChild("RZ_LocalFlashlightRig")
		if exFolder and exFolder:IsA("Folder") then
			rigFolder = exFolder
		else
			local f = Instance.new("Folder")
			f.Name = "RZ_LocalFlashlightRig"
			f.Parent = workspace
			rigFolder = f
		end
	end
	local folder = rigFolder :: Folder

	if not (beamPart and beamPart.Parent == folder) then
		local exBeam = folder:FindFirstChild("RZ_FP_BeamPart")
		if exBeam and exBeam:IsA("Part") then
			beamPart = exBeam
		else
			beamPart = createEmitterPart("RZ_FP_BeamPart", folder)
		end
	end
	local bPart = beamPart :: Part

	-- Point-origin Attachment slightly in front of the BasePart face for clean Future-lighting shadows
	if not (beamAttachment and beamAttachment.Parent == bPart) then
		local exAtt = bPart:FindFirstChild("RZ_FP_BeamAtt")
		if exAtt and exAtt:IsA("Attachment") then
			beamAttachment = exAtt
		else
			local att = Instance.new("Attachment")
			att.Name = "RZ_FP_BeamAtt"
			att.Position = Vector3.new(0, 0, -0.15)
			att.Parent = bPart
			beamAttachment = att
		end
	end
	local bAtt = beamAttachment :: Attachment

	if not (hotSpotLight and hotSpotLight.Parent == bAtt) then
		local exHot = bAtt:FindFirstChild("RZ_FP_HotSpot") or bPart:FindFirstChild("RZ_FP_HotSpot")
		if exHot and exHot:IsA("SpotLight") then
			exHot.Parent = bAtt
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
		local exSpill = bAtt:FindFirstChild("RZ_FP_SpillCone") or bPart:FindFirstChild("RZ_FP_SpillCone")
		if exSpill and exSpill:IsA("SpotLight") then
			exSpill.Parent = bAtt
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

	if not (fillPart and fillPart.Parent == folder) then
		local exFill = folder:FindFirstChild("RZ_FP_FillPart")
		if exFill and exFill:IsA("Part") then
			fillPart = exFill
		else
			fillPart = createEmitterPart("RZ_FP_FillPart", folder)
		end
	end
	local fPart = fillPart :: Part

	if not (nearFillLight and nearFillLight.Parent == fPart) then
		local exPl = fPart:FindFirstChild("RZ_FP_NearFill")
		if exPl and exPl:IsA("PointLight") then
			nearFillLight = exPl
		else
			local pl = Instance.new("PointLight")
			pl.Name = "RZ_FP_NearFill"
			pl.Shadows = false
			pl.Range = NEAR_FILL_RANGE
			pl.Brightness = NEAR_FILL_BRIGHTNESS
			pl.Color = STANDARD_FILL_COLOR
			pl.Enabled = false
			pl.Parent = fPart
			nearFillLight = pl
		end
	end

	if not (dustPart and dustPart.Parent == folder) then
		local exDust = folder:FindFirstChild("RZ_FP_DustPart")
		if exDust and exDust:IsA("Part") then
			dustPart = exDust
			dustEmitter = exDust:FindFirstChildOfClass("ParticleEmitter")
		else
			local dPart = createEmitterPart("RZ_FP_DustPart", folder)
			local pe = Instance.new("ParticleEmitter")
			pe.Name = "RZ_FlashlightDust"
			pe.Color = ColorSequence.new(STANDARD_SPILL_COLOR)
			pe.Size = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.020),
				NumberSequenceKeypoint.new(0.45, 0.044),
				NumberSequenceKeypoint.new(1, 0.012),
			})
			pe.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.22, 0.50),
				NumberSequenceKeypoint.new(0.75, 0.60),
				NumberSequenceKeypoint.new(1, 1),
			})
			pe.Lifetime = NumberRange.new(1.6, 3.0)
			pe.Rate = 8
			pe.Speed = NumberRange.new(0.10, 0.32)
			pe.SpreadAngle = Vector2.new(180, 180)
			pe.LightInfluence = 0.55
			pe.LightEmission = 0.30
			pe.Enabled = false
			pe.Parent = dPart

			dustPart = dPart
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
	if not ensureLocalRig() then
		return
	end
	if not on then
		setLocalRigEnabled(false)
	end
end

-- Raycasts for nearby opaque shadow-casting geometry so the emitter never clips behind a wall or
-- decorative non-collidable mesh, while ignoring transparent trigger volumes.
local function clampAgainstOpaqueNear(origin: Vector3, vec: Vector3, pullback: number, minDist: number): (Vector3, number?)
	local hit = workspace:Raycast(origin, vec, nearRayParams)
	if hit and hit.Instance:IsA("BasePart") then
		local bp = hit.Instance
		if bp.Transparency < 0.85 and (bp.CanCollide or bp.CastShadow) then
			local safeDist = math.max(minDist, hit.Distance - pullback)
			return origin + vec.Unit * safeDist, hit.Distance
		end
		-- Transparent trigger intercepted first: fall back to collidable-only check
		local solidHit = workspace:Raycast(origin, vec, aimRayParams)
		if solidHit then
			local safeDist = math.max(minDist, solidHit.Distance - pullback)
			return origin + vec.Unit * safeDist, solidHit.Distance
		end
	end
	return origin + vec, nil
end

-- Two-step handheld emitter placement: advance forward clear of the avatar first, then shift left
-- and down for strong rightward/upward shadow parallax without ever clipping into a side wall.
local function resolveHandheldOrigin(camCF: CFrame): (Vector3, number?)
	local camPos = camCF.Position
	local fwdVec = camCF.LookVector * (-HANDHELD_OFFSET.Z)
	local fwdPos, fwdHitDist = clampAgainstOpaqueNear(camPos, fwdVec, 0.20, 0.08)

	local sideDownVec = camCF.RightVector * HANDHELD_OFFSET.X + camCF.UpVector * HANDHELD_OFFSET.Y
	local beamOrigin = clampAgainstOpaqueNear(fwdPos, sideDownVec, 0.22, 0.06)
	return beamOrigin, fwdHitDist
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

	if not ensureLocalRig() then
		return
	end

	-- Mute the server-replicated SpotLight locally so only ONE shadow-casting light renders for the local player.
	-- (Local edits do not replicate, so teammates in co-op continue to see our replicated beam.)
	if serverSpot and serverSpot.Enabled then
		serverSpot.Enabled = false
	end

	-- Update RaycastParams exclude list only when the character or rig folder changes (zero per-frame table alloc)
	local folder = rigFolder :: Folder
	if cachedRayChar ~= char or cachedRayFolder ~= folder then
		cachedRayChar = char
		cachedRayFolder = folder
		local filterList: { Instance } = { char :: Instance, folder }
		aimRayParams.FilterDescendantsInstances = filterList
		nearRayParams.FilterDescendantsInstances = filterList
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

	setLocalCharacterShadowsMuted(char :: Model, isFirstPerson)

	local beamCF: CFrame
	local fillPos: Vector3
	local dustPos: Vector3
	local aimDist = FOCUS_RAY_DIST
	local camJumped = false

	if isFirstPerson and cam then
		local camCF = cam.CFrame
		local camPos = camCF.Position
		local camLook = camCF.LookVector

		if lastCamPos and (camPos - lastCamPos).Magnitude > TELEPORT_SNAP_DIST then
			camJumped = true
		end
		lastCamPos = camPos

		-- 1) Raycast along camera crosshair for beam convergence & close-wall auto-exposure
		local aimHit = workspace:Raycast(camPos, camLook * FOCUS_RAY_DIST, aimRayParams)
		if aimHit then
			aimDist = aimHit.Distance
		end

		-- 2) Two-step forward + left-hand off-axis origin for visible cast shadows & zero wall clip
		local beamOrigin, fwdHitDist = resolveHandheldOrigin(camCF)
		if fwdHitDist and fwdHitDist < aimDist then
			aimDist = fwdHitDist
		end

		local focusDist = math.clamp(aimDist, MIN_FOCUS_DIST, MAX_FOCUS_DIST)
		local focusPoint = camPos + camLook * focusDist
		beamCF = CFrame.lookAt(beamOrigin, focusPoint, camCF.UpVector)

		-- 3) Near-field floor fill offset slightly forward & low, clamped against opaque walls
		local desiredFill = camCF:PointToWorldSpace(FILL_OFFSET)
		fillPos = clampAgainstOpaqueNear(camPos, desiredFill - camPos, 0.25, 0.12)

		-- 4) Dust motes centered mid-beam (pulled closer if facing a near wall so they never spawn behind it)
		local dustDist = math.clamp(aimDist * 0.58, 1.8, 5.2)
		dustPos = camPos + camLook * dustDist
	else
		-- Third-person (e.g. Lobby Classic camera): anchor cleanly to Head looking forward, zero self-shadow
		local baseCF = if headPart then headPart.CFrame else (cam :: Camera).CFrame
		beamCF = baseCF * CFrame.new(-0.55, -0.32, -0.90)
		fillPos = (baseCF * CFrame.new(-0.1, -0.65, -1.4)).Position
		dustPos = (baseCF * CFrame.new(0, -0.1, -5.0)).Position
	end

	-- Gentle nose-to-wall exposure guard only inside 3.4 studs (keeps full 40.0 punch at 4-35+ studs;
	-- no near-fill close boost so foreground shadows on rear walls stay crisp and deep)
	local targetClose = math.clamp((CLOSE_WALL_START_DIST - aimDist) / CLOSE_WALL_SPAN, 0, 1)
	if camJumped then
		smoothClose = targetClose
	else
		smoothClose += (targetClose - smoothClose) * math.min(1, dt * 10)
	end
	local hotCloseScale = 1 - smoothClose * 0.32
	local spillCloseScale = 1 - smoothClose * 0.22
	local fillBounceScale = 1.0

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

	local bPart = beamPart :: Part
	bPart.CFrame = beamCF
	local fPart = fillPart :: Part
	fPart.CFrame = CFrame.new(fillPos)
	local dPart = dustPart :: Part
	dPart.CFrame = CFrame.new(dustPos)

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
	if not enabled then
		return
	end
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
	cleanupLegacyTerrainAttachments()

	ContextActionService:BindAction("RZ_Flashlight", function(_, inputState)
		if not enabled then
			return Enum.ContextActionResult.Pass
		end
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
		if (os.clock() - lastLocalToggleAt) < 0.35 then
			return
		end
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
		charShadowsMuted = false
		charShadowsMutedModel = nil
		lastCamPos = nil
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
			if not enabled then
				continue
			end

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
