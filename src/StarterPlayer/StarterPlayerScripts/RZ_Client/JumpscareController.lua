--!strict
-- StarterPlayerScripts.RZ_Client.JumpscareController
-- Implements all 5 Sprint 2 jumpscares (ArchiveGlass, LockerPeek, CoreHallLightsOut, Mimic, EchoCapture)
-- Layers 2-4 frame CCTV Echo/Mimic stills with 3D ScareModels.RZ_ENT_EchoFace (fallback RZ_ENT_EchoFallback),
-- anticipation -> trigger -> fast release, camera shake + FOV punch, Reduce Flashing single fade-in variants,
-- Act 2 Resonator light stutter, and Act 3 Hinge-free rotating red alarm beacons

local ContentProvider = game:GetService("ContentProvider")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))

local AudioController = require(script.Parent:WaitForChild("AudioController"))

local JumpscareController = {}

local localPlayer = Players.LocalPlayer
local fxGui: ScreenGui? = nil
local reduceFlashing = false
local baseFov = 70
local fovPunchUntil = 0

-- Camera shake & capture rush state (connected only while active)
local shakeConn: RBXScriptConnection? = nil
local shakeRemaining = 0
local shakeDuration = 0.01
local shakeStrength = 0
local captureFaceModel: Model? = nil
local captureProgress = 0
local captureDuration = 0.6

local activeMimic: Model? = nil
local mimicToken = 0
local lockerPeekToken = 0
local stillSequenceToken = 0
local beaconToken = 0
local onPhantomCaptionCb: ((string) -> ())? = nil

function JumpscareController.SetReduceFlashing(val: boolean)
	reduceFlashing = val
end

function JumpscareController.SetPhantomCaptionCallback(cb: (string) -> ())
	onPhantomCaptionCb = cb
end

function JumpscareController.IsFovPunchActive(): boolean
	return os.clock() < fovPunchUntil
end

local function isReduced(): boolean
	return reduceFlashing or GuiService.ReducedMotionEnabled
end

local function getEchoFaceTemplate(): Model?
	local sm = Shared:FindFirstChild("ScareModels")
	if not sm then return nil end
	local primary = sm:FindFirstChild("RZ_ENT_EchoFace")
	if primary and primary:IsA("Model") then
		return primary
	end
	local fallback = sm:FindFirstChild("RZ_ENT_EchoFallback")
	if fallback and fallback:IsA("Model") then
		return fallback
	end
	return nil
end

local function clonePreparedEchoFace(): Model?
	local tpl = getEchoFaceTemplate()
	if not tpl then return nil end
	local clone = tpl:Clone()
	for _, d in ipairs(clone:GetDescendants()) do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.CastShadow = false
		elseif d:IsA("PointLight") and isReduced() then
			d.Brightness *= 0.45
		end
	end
	return clone
end

local function ensureCameraLoop()
	if shakeConn then return end
	-- per-frame: camera shake decay and Capture jumpscare EchoFace rush locked to camera
	shakeConn = RunService.RenderStepped:Connect(function(dt: number)
		local cam = workspace.CurrentCamera
		if not cam then return end

		local keepAlive = false

		if shakeRemaining > 0 then
			keepAlive = true
			shakeRemaining = math.max(0, shakeRemaining - dt)
			local alpha = shakeRemaining / math.max(shakeDuration, 0.01)
			local mag = shakeStrength * alpha * alpha
			if mag > 0.001 then
				local rx = (math.random() * 2 - 1) * mag
				local ry = (math.random() * 2 - 1) * mag
				local rz = (math.random() * 2 - 1) * mag * 1.4
				cam.CFrame = cam.CFrame * CFrame.Angles(rx, ry, rz)
			end
		end

		if captureFaceModel and captureFaceModel.Parent then
			keepAlive = true
			captureProgress = math.min(1, captureProgress + dt / math.max(captureDuration, 0.1))
			local ease = captureProgress * captureProgress * (3 - 2 * captureProgress)
			local dist = 7.4 - (ease * 4.9) -- rushes from 7.4 studs to 2.5 studs in front of camera
			local facePos = cam.CFrame.Position + cam.CFrame.LookVector * dist + Vector3.new(0, -0.35, 0)
			captureFaceModel:PivotTo(CFrame.lookAt(facePos, cam.CFrame.Position))
		end

		if not keepAlive and shakeConn then
			shakeConn:Disconnect()
			shakeConn = nil
		end
	end)
end

local function triggerCameraShake(strengthRad: number, durationSec: number, fovPunchDeg: number)
	local reduced = isReduced()
	shakeStrength = if reduced then strengthRad * 0.25 else strengthRad
	shakeDuration = durationSec
	shakeRemaining = durationSec
	ensureCameraLoop()

	local cam = workspace.CurrentCamera
	if cam and not reduced and fovPunchDeg > 0 then
		baseFov = 70
		fovPunchUntil = os.clock() + 0.55
		TweenService:Create(cam, TweenInfo.new(0.10, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
			FieldOfView = baseFov + fovPunchDeg,
		}):Play()
		task.delay(0.12, function()
			if workspace.CurrentCamera then
				TweenService:Create(workspace.CurrentCamera, TweenInfo.new(0.38, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
					FieldOfView = baseFov,
				}):Play()
			end
		end)
	end
end

-- Plays a 2-4 frame flash sequence of uploaded CCTV stills layered with 3D scare models.
-- Under Reduce Flashing: shows ONLY a single smooth fade-in still with zero strobe or rapid frame cuts.
local function playScareStillSequence(frames: { string }, text: string, stepSec: number, imageAlpha: number)
	if not fxGui then return end
	local js = fxGui:FindFirstChild("JumpscareOverlay") :: Frame?
	if not js then return end
	local sImg = js:FindFirstChild("ScareImage") :: ImageLabel?
	local txt = js:FindFirstChild("ScareText") :: TextLabel?
	if txt then txt.Text = text end

	stillSequenceToken += 1
	local tok = stillSequenceToken

	js.Visible = true
	js.BackgroundColor3 = Config.Colors.InkDark

	if isReduced() then
		-- Reduce Flashing variant: single calm fade-in still, no strobe, no white flash
		js.BackgroundTransparency = 0.50
		if sImg and #frames > 0 then
			sImg.Image = frames[1]
			sImg.ImageTransparency = 1
			sImg.Visible = true
			TweenService:Create(sImg, TweenInfo.new(0.24, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
				ImageTransparency = math.clamp(imageAlpha + 0.16, 0.22, 0.72),
			}):Play()
		end
		local totalHold = math.max(0.55, #frames * stepSec)
		task.delay(totalHold, function()
			if stillSequenceToken ~= tok then return end
			if sImg then
				TweenService:Create(sImg, TweenInfo.new(0.42, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
					ImageTransparency = 1,
				}):Play()
			end
			local tw = TweenService:Create(js, TweenInfo.new(0.42, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
				BackgroundTransparency = 1,
			})
			tw:Play()
			tw.Completed:Connect(function()
				if stillSequenceToken == tok and js.BackgroundTransparency >= 0.98 then
					js.Visible = false
					if sImg then sImg.Visible = false end
				end
			end)
		end)
		return
	end

	-- Full intensity 2-4 frame CCTV flash sequence
	js.BackgroundTransparency = 0.34
	task.spawn(function()
		if sImg and #frames > 0 then
			sImg.Visible = true
			for i, imgId in ipairs(frames) do
				if stillSequenceToken ~= tok then return end
				sImg.Image = imgId
				sImg.ImageTransparency = imageAlpha
				js.BackgroundColor3 = if (i % 2 == 0) then Config.Colors.DangerRed else Config.Colors.InkDark
				js.BackgroundTransparency = if (i % 2 == 0) then 0.56 else 0.34
				task.wait(stepSec)
			end
			if stillSequenceToken ~= tok then return end
			TweenService:Create(sImg, TweenInfo.new(0.32, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
				ImageTransparency = 1,
			}):Play()
		end
		js.BackgroundColor3 = Config.Colors.InkDark
		local tw = TweenService:Create(js, TweenInfo.new(0.34, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
			BackgroundTransparency = 1,
		})
		tw:Play()
		tw.Completed:Connect(function()
			if stillSequenceToken == tok and js.BackgroundTransparency >= 0.98 then
				js.Visible = false
				if sImg then sImg.Visible = false end
			end
		end)
	end)
end

-- === 1. ARCHIVE GLASS ===
local function playArchiveGlass(payload: any)
	AudioController.DuckAmbience(2.6, 0.08)
	AudioController.PlayOneShot("BassRumble", 0.72, 0.55)

	task.delay(1.2, function()
		local cam = workspace.CurrentCamera
		local face = clonePreparedEchoFace()
		if face and cam then
			local spawnPos = if typeof(payload.originPos) == "Vector3"
				then payload.originPos
				else (cam.CFrame.Position + cam.CFrame.LookVector * 10)
			face:PivotTo(CFrame.lookAt(spawnPos, cam.CFrame.Position))
			face.Parent = workspace
		end

		AudioController.PlayOneShot("JumpscareStinger", 1.0, if isReduced() then 0.50 else 0.76)
		triggerCameraShake(0.055, 0.55, 11)
		playScareStillSequence(
			{ Config.ImageAssets.ScareEcho01, Config.ImageAssets.ScareEcho03 },
			tostring(payload.text or "SIGNAL BEHIND ARCHIVE GLASS"),
			0.17,
			0.24
		)

		task.delay(0.35, function()
			if face and face.Parent then
				face:Destroy()
			end
		end)
	end)
end

-- === 2. LOCKER PEEK ===
local function playLockerPeek(payload: any)
	lockerPeekToken += 1
	local tok = lockerPeekToken
	local dur = math.clamp(tonumber(payload.duration) or 3.8, 1.5, 5.0)

	AudioController.DuckAmbience(dur, 0.30)
	AudioController.PlayOneShot("HeavyBreathing", 0.85, 0.72)
	if typeof(payload.originPos) == "Vector3" then
		AudioController.Play3D("DoorCreak", payload.originPos, 35, 0.65, 0.78)
	end

	if fxGui then
		local vents = fxGui:FindFirstChild("LockerVentsOverlay") :: Frame?
		if vents then
			vents.Visible = true
			vents.BackgroundTransparency = 0.85
			TweenService:Create(vents, TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
				BackgroundTransparency = if isReduced() then 0.55 else 0.35,
			}):Play()

			task.delay(dur, function()
				if lockerPeekToken ~= tok then return end
				local tw = TweenService:Create(vents, TweenInfo.new(0.5, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
					BackgroundTransparency = 1,
				})
				tw:Play()
				tw.Completed:Connect(function()
					if lockerPeekToken == tok and vents.BackgroundTransparency >= 0.96 then
						vents.Visible = false
					end
				end)
			end)
		end
	end
	triggerCameraShake(0.015, 0.8, 0)
end

-- === 3. LIGHTS-OUT CORRIDOR (CORE HALL) ===
local function playCoreHallLightsOut(payload: any)
	AudioController.DuckAmbience(3.2, 0.12)
	AudioController.PlayOneShot("DampenerStabilized", 0.65, 0.70)

	task.delay(0.95, function()
		local cam = workspace.CurrentCamera
		local face = clonePreparedEchoFace()
		if face and cam then
			for _, d in ipairs(face:GetDescendants()) do
				if d:IsA("BasePart") and not string.find(string.lower(d.Name), "eye") then
					d.Color = Color3.fromRGB(10, 12, 14)
					if d.Material == Enum.Material.Neon then
						d.Material = Enum.Material.SmoothPlastic
					end
				end
			end
			local lookFlat = Vector3.new(cam.CFrame.LookVector.X, 0, cam.CFrame.LookVector.Z)
			if lookFlat.Magnitude < 0.01 then lookFlat = Vector3.new(0, 0, 1) else lookFlat = lookFlat.Unit end
			local pos = cam.CFrame.Position + lookFlat * 24 + Vector3.new(0, 0.4, 0)
			face:PivotTo(CFrame.lookAt(pos, cam.CFrame.Position))
			face.Parent = workspace
		end

		AudioController.PlayOneShot("JumpscareStinger", 0.92, if isReduced() then 0.48 else 0.72)
		triggerCameraShake(0.042, 0.45, 9)
		playScareStillSequence(
			{ Config.ImageAssets.ScareEcho03, Config.ImageAssets.ScareEcho02 },
			tostring(payload.text or "POWER FAILURE // CORRIDOR"),
			0.18,
			0.30
		)

		task.delay(0.65, function()
			if face and face.Parent then
				face:Destroy()
			end
		end)
	end)
end

-- === 5. CAPTURE SCARE (4-frame Echo still flash layered with 0.6s 3D EchoFace rush) ===
local function playCaptureScare(payload: any)
	AudioController.DuckAmbience(2.0, 0.08)
	AudioController.PlayKey("EchoCaptureRoar", 1.0, if isReduced() then 0.55 else 0.85)

	if captureFaceModel and captureFaceModel.Parent then
		captureFaceModel:Destroy()
	end
	local face = clonePreparedEchoFace()
	if face then
		captureFaceModel = face
		captureProgress = 0
		captureDuration = 0.6
		face.Parent = workspace
		ensureCameraLoop()
	end

	triggerCameraShake(0.07, 0.65, 14)
	playScareStillSequence(
		{
			Config.ImageAssets.ScareEcho01,
			Config.ImageAssets.ScareEcho02,
			Config.ImageAssets.ScareEcho03,
			Config.ImageAssets.ScareEcho04,
		},
		tostring(payload.text or "CAPTURED BY THE ECHO"),
		0.14,
		0.22
	)

	task.delay(0.6, function()
		if captureFaceModel and captureFaceModel.Parent then
			captureFaceModel:Destroy()
			captureFaceModel = nil
		end
		if fxGui then
			local veil = fxGui:FindFirstChild("TransitionVeil") :: Frame?
			if veil then
				veil.Visible = true
				veil.BackgroundTransparency = 1
				TweenService:Create(veil, TweenInfo.new(0.22, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
					BackgroundTransparency = 0,
				}):Play()
				task.delay(0.45, function()
					local fadeOut = TweenService:Create(veil, TweenInfo.new(0.55, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
						BackgroundTransparency = 1,
					})
					fadeOut:Play()
					fadeOut.Completed:Connect(function()
						if veil.BackgroundTransparency >= 0.98 then
							veil.Visible = false
						end
					end)
				end)
			end
		end
	end)
end

-- === 6. PHANTOM SCARE (Player-sent cosmetic haunting; respects Reduce Flashing & reveals sender) ===
local function playPhantomScare(payload: any)
	local senderName = tostring(payload.senderName or "Unknown Operator")
	local reduced = isReduced()

	AudioController.DuckAmbience(2.2, 0.18)
	AudioController.PlayOneShot("PhantomVoice", 0.92, if reduced then 0.50 else 0.72)
	AudioController.PlayOneShot("JumpscareStinger", 1.06, if reduced then 0.44 else 0.68)

	if not reduced then
		triggerCameraShake(0.042, 0.45, 8)
		playScareStillSequence(
			{ Config.ImageAssets.ScareMimic01, Config.ImageAssets.ScareEcho03 },
			"PHANTOM SIGNAL",
			0.18,
			0.26
		)
	else
		-- Reduce Flashing: single calm fade-in still, no strobe, no camera punch
		playScareStillSequence(
			{ Config.ImageAssets.ScareMimic01 },
			"PHANTOM SIGNAL",
			0.55,
			0.34
		)
	end

	-- Mandatory transparency caption revealing the sender so the scare never reads as a bug
	task.delay(0.85, function()
		if onPhantomCaptionCb then
			onPhantomCaptionCb(string.format("A phantom haunted you (sent by %s). Disable player scares anytime in Settings.", senderName))
		end
	end)
end

function JumpscareController.PlayScare(payload: any)
	if typeof(payload) ~= "table" then return end
	local id = tostring(payload.id or "")
	if id == "ArchiveGlass" then
		playArchiveGlass(payload)
	elseif id == "LockerPeek" then
		playLockerPeek(payload)
	elseif id == "CoreHallLightsOut" then
		playCoreHallLightsOut(payload)
	elseif id == "EchoCapture" then
		playCaptureScare(payload)
	elseif id == "Phantom" then
		playPhantomScare(payload)
	else
		AudioController.DuckAmbience(1.4, 0.2)
		AudioController.PlayOneShot("JumpscareStinger", 1.0, if isReduced() then 0.48 else 0.74)
		triggerCameraShake(0.04, 0.4, 8)
		playScareStillSequence(
			{ Config.ImageAssets.ScareEcho01, Config.ImageAssets.ScareEcho04 },
			tostring(payload.text or "SIGNAL ANOMALY"),
			0.18,
			0.25
		)
	end
end

-- === 4. MIMIC APPARITION (Act 2+, isolated > 40 studs, dark R15 silhouette with no face + Mimic CCTV still flash on dispel) ===
local function buildFacelessR15Dummy(pos: Vector3, lookAtPos: Vector3): Model
	local model = Instance.new("Model")
	model.Name = "RZ_MimicSilhouette"

	local darkColor = Color3.fromRGB(11, 12, 14)
	local baseCf = CFrame.lookAt(Vector3.new(pos.X, pos.Y, pos.Z), Vector3.new(lookAtPos.X, pos.Y, lookAtPos.Z))

	local function addPart(name: string, size: Vector3, offset: Vector3): Part
		local p = Instance.new("Part")
		p.Name = name
		p.Size = size
		p.Color = darkColor
		p.Material = Enum.Material.SmoothPlastic
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = false
		p.CFrame = baseCf * CFrame.new(offset)
		p.Parent = model
		return p
	end

	local hrp = addPart("HumanoidRootPart", Vector3.new(1.8, 1.8, 1.0), Vector3.new(0, 0, 0))
	hrp.Transparency = 1
	addPart("LowerTorso", Vector3.new(1.9, 0.8, 1.0), Vector3.new(0, -0.4, 0))
	addPart("UpperTorso", Vector3.new(2.0, 1.4, 1.1), Vector3.new(0, 0.7, 0))
	local head = addPart("Head", Vector3.new(1.25, 1.25, 1.25), Vector3.new(0, 2.05, 0))
	head.Shape = Enum.PartType.Ball
	addPart("LeftUpperArm", Vector3.new(0.85, 1.15, 0.85), Vector3.new(-1.45, 0.8, 0))
	addPart("LeftLowerArm", Vector3.new(0.75, 1.1, 0.75), Vector3.new(-1.48, -0.3, 0))
	addPart("RightUpperArm", Vector3.new(0.85, 1.15, 0.85), Vector3.new(1.45, 0.8, 0))
	addPart("RightLowerArm", Vector3.new(0.75, 1.1, 0.75), Vector3.new(1.48, -0.3, 0))
	addPart("LeftUpperLeg", Vector3.new(0.9, 1.25, 0.9), Vector3.new(-0.5, -1.4, 0))
	addPart("LeftLowerLeg", Vector3.new(0.8, 1.25, 0.8), Vector3.new(-0.5, -2.6, 0))
	addPart("RightUpperLeg", Vector3.new(0.9, 1.25, 0.9), Vector3.new(0.5, -1.4, 0))
	addPart("RightLowerLeg", Vector3.new(0.8, 1.25, 0.8), Vector3.new(0.5, -2.6, 0))

	model.PrimaryPart = hrp
	return model
end

function JumpscareController.ClearMimic()
	mimicToken += 1
	if activeMimic and activeMimic.Parent then
		activeMimic:Destroy()
	end
	activeMimic = nil
end

function JumpscareController.SpawnMimic(mimicPos: Vector3, onDispelled: (() -> ())?)
	JumpscareController.ClearMimic()
	mimicToken += 1
	local tok = mimicToken

	local cam = workspace.CurrentCamera
	local lookAt = if cam then cam.CFrame.Position else (mimicPos + Vector3.new(0, 0, -10))
	local dummy = buildFacelessR15Dummy(mimicPos, lookAt)
	dummy.Parent = workspace
	activeMimic = dummy

	AudioController.PlayKey3D("MimicWhisperHelp", mimicPos + Vector3.new(0, 2, 0), 65, 0.82)

	task.spawn(function()
		local litSec = 0
		local elapsed = 0
		local dt = 0.08
		while mimicToken == tok and dummy.Parent and elapsed < 10.0 do
			task.wait(dt)
			elapsed += dt
			local c = workspace.CurrentCamera
			local flOn = localPlayer:GetAttribute("FlashlightOn") == true
			if c and flOn and dummy.PrimaryPart then
				local toDummy = (dummy.PrimaryPart.Position + Vector3.new(0, 1.2, 0)) - c.CFrame.Position
				local dist = toDummy.Magnitude
				if dist < 48 and dist > 1 then
					local dot = c.CFrame.LookVector:Dot(toDummy.Unit)
					if dot > 0.90 then
						litSec += dt
					else
						litSec = math.max(0, litSec - dt * 0.5)
					end
				end
			else
				litSec = math.max(0, litSec - dt * 0.5)
			end

			if litSec >= Config.MimicDispelHoldSec then
				AudioController.PlayOneShot("StaticBurst", 1.25, 0.65)
				triggerCameraShake(0.025, 0.25, 4)
				playScareStillSequence(
					{ Config.ImageAssets.ScareMimic01 },
					"MIMIC SIGNAL DISSOLVED",
					0.24,
					0.36
				)
				JumpscareController.ClearMimic()
				if onDispelled then onDispelled() end
				return
			end
		end
		if mimicToken == tok then
			JumpscareController.ClearMimic()
		end
	end)
end

-- === Act 2 Resonator Light Stutter ===
local lastStutterTime = 0
function JumpscareController.PulseResonatorLights(distort: number)
	if distort < 0.2 then return end
	local now = os.clock()
	if (now - lastStutterTime) < (if isReduced() then 0.8 else 0.22) then return end
	lastStutterTime = now

	local map = workspace:FindFirstChild("Map")
	local arch = map and map:FindFirstChild("Architecture")
	local char = localPlayer.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	if not (arch and hrp and hrp:IsA("BasePart")) then return end

	for _, desc in ipairs(arch:GetDescendants()) do
		if desc:IsA("PointLight") and desc.Parent and desc.Parent:IsA("BasePart") and desc.Parent.Name ~= "AlarmBeacon" then
			if (desc.Parent.Position - hrp.Position).Magnitude <= 36 then
				local baseB = tonumber(desc:GetAttribute("OrigBrightness"))
				if not baseB then
					baseB = desc.Brightness
					desc:SetAttribute("OrigBrightness", baseB)
				end
				if isReduced() then
					desc.Brightness = baseB * (1 - distort * 0.35)
				else
					desc.Brightness = if math.random() < 0.45 then baseB * 0.15 else baseB
				end
			end
		end
	end
end

-- === Act 3 Rotating Red Alarm Beacons (Hinge-free CFrame tweening, respects Reduce Flashing) ===
local function setAct3BeaconsActive(active: boolean)
	beaconToken += 1
	local tok = beaconToken
	local map = workspace:FindFirstChild("Map")
	local arch = map and map:FindFirstChild("Architecture")
	local core = arch and arch:FindFirstChild("CoreChamber")
	if not core then return end

	local beacons: { BasePart } = {}
	for _, c in ipairs(core:GetChildren()) do
		if c.Name == "AlarmBeacon" and c:IsA("BasePart") then
			table.insert(beacons, c)
		end
	end

	if not active then
		for _, b in ipairs(beacons) do
			for _, sl in ipairs(b:GetChildren()) do
				if sl:IsA("SpotLight") then sl.Brightness = 0 end
			end
		end
		return
	end

	task.spawn(function()
		local stepInfo = TweenInfo.new(0.45, Enum.EasingStyle.Linear)
		local pulseOn = true
		while beaconToken == tok do
			local reduced = isReduced()
			for _, b in ipairs(beacons) do
				if not b.Parent then continue end
				local pl = b:FindFirstChildOfClass("PointLight")
				if pl then
					pl.Color = Config.Colors.DangerRed
					pl.Brightness = if reduced then 1.5 else (if pulseOn then 2.8 else 0.9)
				end
				for _, sl in ipairs(b:GetChildren()) do
					if sl:IsA("SpotLight") then
						sl.Brightness = if reduced then 1.2 else 4.2
					end
				end
				if not reduced then
					TweenService:Create(b, stepInfo, {
						CFrame = b.CFrame * CFrame.Angles(0, math.rad(90), 0),
					}):Play()
				end
			end
			pulseOn = not pulseOn
			task.wait(0.45)
		end
	end)
end

function JumpscareController.Init()
	local playerGui = localPlayer:WaitForChild("PlayerGui")
	fxGui = playerGui:WaitForChild("OverlayFxGui", 10) :: ScreenGui?

	-- Preload all jumpscare stills in the background so zero frames flash blank
	task.spawn(function()
		local imgs = {}
		for _, key in ipairs({ "ScareEcho01", "ScareEcho02", "ScareEcho03", "ScareEcho04", "ScareMimic01" }) do
			local id = Config.ImageAssets[key]
			if id then
				local il = Instance.new("ImageLabel")
				il.Image = id
				table.insert(imgs, il)
			end
		end
		pcall(function()
			ContentProvider:PreloadAsync(imgs)
		end)
		for _, il in ipairs(imgs) do
			il:Destroy()
		end
	end)

	localPlayer:GetAttributeChangedSignal("Hidden"):Connect(function()
		if localPlayer:GetAttribute("Hidden") ~= true and fxGui then
			lockerPeekToken += 1
			local vents = fxGui:FindFirstChild("LockerVentsOverlay") :: Frame?
			if vents then
				vents.Visible = false
				vents.BackgroundTransparency = 1
			end
		end
	end)

	Shared:GetAttributeChangedSignal("MatchState"):Connect(function()
		local st = tostring(Shared:GetAttribute("MatchState") or "Lobby")
		setAct3BeaconsActive(st == "Act3")
		if st == "Lobby" or st == "Ending" then
			JumpscareController.ClearMimic()
		end
	end)
end

return JumpscareController
