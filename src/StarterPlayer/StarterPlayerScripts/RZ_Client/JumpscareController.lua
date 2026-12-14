--!strict
-- StarterPlayerScripts.RZ_Client.JumpscareController
-- Implements all 5 Sprint 2 jumpscares (ArchiveGlass, LockerPeek, CoreHallLightsOut, Mimic, EchoCapture)
-- Layers 2-4 frame CCTV Echo/Mimic stills with 3D ScareModels.RZ_ENT_EchoFace (fallback RZ_ENT_EchoFallback),
-- anticipation -> trigger -> fast release, non-motion flash/static/audio feedback (optional Camera Shake OFF by default),
-- Reduce Flashing single fade-in variants, Act 2 Resonator light stutter, and Act 3 Hinge-free rotating red alarm beacons

local ContentProvider = game:GetService("ContentProvider")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local UiTheme = require(Shared:WaitForChild("UiTheme"))

local AudioController = require(script.Parent:WaitForChild("AudioController"))

local JumpscareController = {}

local localPlayer = Players.LocalPlayer
local fxGui: ScreenGui? = nil
local reduceFlashing = false
local cameraShakeEnabled = false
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
local onFearSpikeCb: ((number) -> ())? = nil
local onHudGlitchCb: ((number, string) -> ())? = nil

-- Dynamic screen-space distortion refs inside OverlayFxGui
local chromCyan: ImageLabel? = nil
local chromRed: ImageLabel? = nil
local staticBars: { Frame } = {}
local impactFlash: Frame? = nil
local lockerEyesFrame: Frame? = nil
local flipbookImg: ImageLabel? = nil
local flipbookVignette: ImageLabel? = nil
local flipbookToken = 0

function JumpscareController.SetReduceFlashing(val: boolean)
	reduceFlashing = val
end

function JumpscareController.SetCameraShake(_val: boolean)
	-- Hard comfort rule: camera shake is permanently disabled
	cameraShakeEnabled = false
	shakeRemaining = 0
	shakeStrength = 0
end

function JumpscareController.SetPhantomCaptionCallback(cb: (string) -> ())
	onPhantomCaptionCb = cb
end

function JumpscareController.SetHorrorCallbacks(fearSpikeCb: ((number) -> ())?, hudGlitchCb: ((number, string) -> ())?)
	onFearSpikeCb = fearSpikeCb
	onHudGlitchCb = hudGlitchCb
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
			if cameraShakeEnabled and not isReduced() then
				keepAlive = true
				shakeRemaining = math.max(0, shakeRemaining - dt)
				local alpha = shakeRemaining / math.max(shakeDuration, 0.01)
				local mag = shakeStrength * alpha * alpha
				if mag > 0.001 then
					local rx = (math.random() * 2 - 1) * mag
					local ry = (math.random() * 2 - 1) * mag
					local rz = (math.random() * 2 - 1) * mag * 1.2
					cam.CFrame = cam.CFrame * CFrame.Angles(rx, ry, rz)
				end
			else
				shakeRemaining = 0
				shakeStrength = 0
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

-- Non-motion scare feedback (flash/static overlay + audio).
-- Camera shake is strictly OFF unless the player opted in via Settings > Accessibility > Camera Shake.
-- FOV punch is strictly capped to <= 4 deg and <= 0.15s on the big EchoCapture scare ONLY (0 under ReducedMotion/ReduceFlashing).
local function triggerScareFeedback(optInShakeRad: number, optInShakeSec: number, isBigCapture: boolean?, accentFlash: boolean?)
	local reduced = isReduced()
	if cameraShakeEnabled and not reduced and optInShakeRad > 0 then
		shakeStrength = math.min(optInShakeRad, 0.032)
		shakeDuration = math.min(optInShakeSec, 0.35)
		shakeRemaining = shakeDuration
		ensureCameraLoop()
	else
		shakeRemaining = 0
		shakeStrength = 0
	end

	if accentFlash and not reduced and fxGui then
		local js = fxGui:FindFirstChild("JumpscareOverlay") :: Frame?
		if js and not js.Visible then
			local staticHost = js:FindFirstChild("StaticNoiseLayer") :: Frame?
			local flash = impactFlash
			js.Visible = true
			js.BackgroundColor3 = UiTheme.Palette.Bg
			js.BackgroundTransparency = 0.72
			if staticHost then staticHost.Visible = true end
			for _, bar in ipairs(staticBars) do
				bar.Position = UDim2.fromScale(0, math.random())
				bar.Size = UDim2.new(1, 0, 0, math.random(2, 8))
				bar.BackgroundTransparency = 0.40 + math.random() * 0.40
			end
			if flash then
				flash.Visible = true
				flash.BackgroundColor3 = UiTheme.Palette.Danger
				flash.BackgroundTransparency = 0.68
			end
			local tok = stillSequenceToken
			task.delay(0.16, function()
				if stillSequenceToken ~= tok then return end
				if flash then flash.Visible = false end
				if staticHost then staticHost.Visible = false end
				js.BackgroundTransparency = 1
				js.Visible = false
			end)
		end
	end

	-- Hard comfort rule: zero camera FOV kicks
	fovPunchUntil = 0
end

local function ensureDistortionLayers()
	if not fxGui then return end
	local js = fxGui:FindFirstChild("JumpscareOverlay") :: Frame?
	if js then
		local sImg = js:FindFirstChild("ScareImage") :: ImageLabel?
		local function ensureChrom(name: string, col: Color3, z: number): ImageLabel
			local ex = js:FindFirstChild(name)
			if ex and ex:IsA("ImageLabel") then return ex end
			local img = Instance.new("ImageLabel")
			img.Name = name
			img.AnchorPoint = Vector2.new(0.5, 0.5)
			img.Position = UDim2.fromScale(0.5, 0.5)
			img.Size = if sImg then sImg.Size else UDim2.fromScale(1, 1)
			img.BackgroundTransparency = 1
			img.ImageColor3 = col
			img.ImageTransparency = 1
			img.ScaleType = Enum.ScaleType.Crop
			img.Visible = false
			img.ZIndex = z
			img.Parent = js
			return img
		end
		chromCyan = ensureChrom("ChromaticCyan", UiTheme.Palette.Signal, 4)
		chromRed = ensureChrom("ChromaticRed", UiTheme.Palette.Danger, 4)

		local sTxt = js:FindFirstChild("ScareText") :: TextLabel?
		if sTxt and sTxt:IsA("TextLabel") then
			UiTheme.ApplyTitle(sTxt, 44, UiTheme.Palette.Bone)
			sTxt.TextStrokeColor3 = UiTheme.Palette.Bg
			sTxt.TextStrokeTransparency = 0.25
			local txtCon = sTxt:FindFirstChildOfClass("UITextSizeConstraint")
			if not txtCon then
				txtCon = Instance.new("UITextSizeConstraint")
				txtCon.Parent = sTxt
			end
			txtCon.MinTextSize = 20
			txtCon.MaxTextSize = 48
		end

		-- Analog layer: faint scanlines on jumpscare overlay only (zero extra colour flashes)
		local scan = js:FindFirstChild("AnalogScanlines") :: ImageLabel?
		if not scan then
			scan = Instance.new("ImageLabel")
			scan.Name = "AnalogScanlines"
			scan.Size = UDim2.fromScale(1, 1)
			scan.BackgroundTransparency = 1
			scan.BorderSizePixel = 0
			scan.Image = UiTheme.Textures.Scanlines
			scan.ImageColor3 = UiTheme.Palette.Bone
			scan.ImageTransparency = 0.90
			scan.ScaleType = Enum.ScaleType.Tile
			scan.TileSize = UDim2.fromOffset(64, 64)
			scan.Active = false
			scan.Interactable = false
			scan.ZIndex = 7
			scan.Parent = js
		end

		local flash = js:FindFirstChild("ImpactFlashFrame") :: Frame?
		if not flash then
			flash = Instance.new("Frame")
			flash.Name = "ImpactFlashFrame"
			flash.Size = UDim2.fromScale(1, 1)
			flash.BackgroundColor3 = UiTheme.Palette.Danger
			flash.BackgroundTransparency = 1
			flash.BorderSizePixel = 0
			flash.Visible = false
			flash.ZIndex = 9
			flash.Parent = js
		end
		impactFlash = flash

		local fbImg = js:FindFirstChild("FlipbookFrame") :: ImageLabel?
		if not fbImg then
			fbImg = Instance.new("ImageLabel")
			fbImg.Name = "FlipbookFrame"
			fbImg.AnchorPoint = Vector2.new(0.5, 0.5)
			fbImg.Position = UDim2.fromScale(0.5, 0.5)
			fbImg.Size = UDim2.fromScale(1.06, 1.06)
			fbImg.BackgroundTransparency = 1
			fbImg.BorderSizePixel = 0
			fbImg.ImageTransparency = 1
			fbImg.ScaleType = Enum.ScaleType.Crop
			fbImg.Active = false
			fbImg.Interactable = false
			fbImg.Visible = false
			fbImg.ZIndex = 6
			fbImg.Parent = js
		end
		flipbookImg = fbImg
		flipbookVignette = UiTheme.AttachVignette(js, "FlipbookVignette", 1, 7)
		if flipbookVignette then
			flipbookVignette.Visible = false
		end

		local staticHost = js:FindFirstChild("StaticNoiseLayer") :: Frame?
		if not staticHost then
			staticHost = Instance.new("Frame")
			staticHost.Name = "StaticNoiseLayer"
			staticHost.Size = UDim2.fromScale(1, 1)
			staticHost.BackgroundTransparency = 1
			staticHost.BorderSizePixel = 0
			staticHost.Visible = false
			staticHost.ZIndex = 8
			staticHost.Parent = js
		end
		table.clear(staticBars)
		for i = 1, 10 do
			local bar = staticHost:FindFirstChild("StaticBar_" .. i) :: Frame?
			if not bar then
				bar = Instance.new("Frame")
				bar.Name = "StaticBar_" .. i
				bar.Size = UDim2.new(1, 0, 0, math.random(2, 7))
				bar.Position = UDim2.fromScale(0, (i - 0.5) / 10)
				bar.BackgroundColor3 = if i % 3 == 0 then UiTheme.Palette.Bone else UiTheme.Palette.Bg
				bar.BackgroundTransparency = 0.45
				bar.BorderSizePixel = 0
				bar.ZIndex = 8
				bar.Parent = staticHost
			end
			table.insert(staticBars, bar)
		end
	end

	local vents = fxGui:FindFirstChild("LockerVentsOverlay") :: Frame?
	if vents then
		local eyes = vents:FindFirstChild("LockerEyes") :: Frame?
		if not eyes then
			eyes = Instance.new("Frame")
			eyes.Name = "LockerEyes"
			eyes.AnchorPoint = Vector2.new(0.5, 0.5)
			eyes.Position = UDim2.fromScale(0.5, 0.48)
			eyes.Size = UDim2.fromOffset(190, 32)
			eyes.BackgroundTransparency = 1
			eyes.Visible = false
			eyes.ZIndex = 12
			eyes.Parent = vents

			for _, xPos in ipairs({ 0.24, 0.76 }) do
				local eye = Instance.new("Frame")
				eye.Name = if xPos < 0.5 then "EyeL" else "EyeR"
				eye.AnchorPoint = Vector2.new(0.5, 0.5)
				eye.Position = UDim2.fromScale(xPos, 0.5)
				eye.Size = UDim2.fromOffset(26, 8)
				eye.BackgroundColor3 = UiTheme.Palette.Signal:Lerp(UiTheme.Palette.Bone, 0.55)
				eye.BackgroundTransparency = 1
				eye.BorderSizePixel = 0
				eye.ZIndex = 13
				eye.Parent = eyes
				-- Rounded organic eye-slit silhouette behind locker vents (world-diegetic scare overlay)
				local c = Instance.new("UICorner")
				c.CornerRadius = UDim.new(1, 0)
				c.Parent = eye
			end
		end
		lockerEyesFrame = eyes
	end
end

-- Post-scare tinnitus ear-ringing + pounding heartbeat tail + Fear spike
local function playAftershockTail(fearDelta: number, withTinnitus: boolean?)
	if onFearSpikeCb then
		onFearSpikeCb(fearDelta)
	end
	local reduced = isReduced()
	task.delay(0.45, function()
		AudioController.PlayOneShot("Heartbeat", 1.24, if reduced then 0.52 else 0.76)
		AudioController.PlayOneShot("HeavyBreathing", 1.06, if reduced then 0.42 else 0.62)
		if withTinnitus ~= false then
			-- Subtle ear-ringing tail that fades cleanly
			AudioController.PlayKey("TinnitusRingTail", 1.0, if reduced then 0.32 else 0.55)
		end
	end)
end

-- Preloads any configured JumpscareFlipbooks frame IDs and keeps them GPU-resident.
-- PreloadAsync alone only downloads; the very first scare still hitched while textures decoded,
-- so every frame also lives in a near-invisible 2px ImageLabel inside fxGui for the whole session.
local flipbookWarmLabels: { ImageLabel } = {}
local function preloadFlipbooksAsync()
	local fbTable = Config.JumpscareFlipbooks
	if typeof(fbTable) ~= "table" then return end
	local warm = Instance.new("Frame")
	warm.Name = "RZ_FlipbookWarmCache"
	warm.BackgroundTransparency = 1
	warm.Size = UDim2.fromOffset(2, 2)
	warm.Position = UDim2.new(1, -2, 1, -2)
	warm.ClipsDescendants = false
	local toLoad: { Instance } = {}
	for _, entry in pairs(fbTable) do
		if typeof(entry) == "table" and typeof(entry.frames) == "table" then
			for _, id in ipairs(entry.frames) do
				if typeof(id) == "string" and id ~= "" then
					local il = Instance.new("ImageLabel")
					il.BackgroundTransparency = 1
					il.Size = UDim2.fromOffset(2, 2)
					il.ImageTransparency = 0.99
					il.Image = id
					il.Parent = warm
					table.insert(toLoad, il)
					table.insert(flipbookWarmLabels, il)
				end
			end
		end
	end
	if #toLoad == 0 then
		warm:Destroy()
		return
	end
	if fxGui then
		warm.Parent = fxGui
	end
	task.spawn(function()
		pcall(function()
			ContentProvider:PreloadAsync(toLoad)
		end)
	end)
end

-- Waits (bounded) until every frame is decoded so the first scare never shows blank frames
local function waitFlipbookReady(maxWait: number)
	local t0 = os.clock()
	while os.clock() - t0 < maxWait do
		local allLoaded = true
		for _, il in ipairs(flipbookWarmLabels) do
			if not il.IsLoaded then
				allLoaded = false
				break
			end
		end
		if allLoaded then return end
		task.wait()
	end
end

-- Plays a Blender-rendered jumpscare flipbook if Config.JumpscareFlipbooks[entityKey].frames is non-empty.
-- Returns true if flipbook played, false if caller should fall back to standard CCTV still sequence.
local function playFlipbookScare(entityKey: "Echo" | "Mimic", text: string): boolean
	local fbTable = Config.JumpscareFlipbooks
	local spec = if typeof(fbTable) == "table" then fbTable[entityKey] else nil
	if not (spec and typeof(spec.frames) == "table" and #spec.frames > 0) then
		return false
	end
	if not fxGui then return false end
	ensureDistortionLayers()
	local js = fxGui:FindFirstChild("JumpscareOverlay") :: Frame?
	if not (js and flipbookImg) then return false end

	local frames = spec.frames :: { string }
	local fps = math.clamp(tonumber(spec.fps) or 16, 4, 60)
	local holdLast = math.clamp(tonumber(spec.holdLast) or 0.5, 0.1, 3.0)
	local stepSec = 1 / fps
	local reduced = isReduced()

	flipbookToken += 1
	stillSequenceToken += 1
	local tok = flipbookToken
	AudioController.PlayKey(if entityKey == "Mimic" then "MimicJumpscareScream" else "EchoJumpscareShriek", 1.0, 1.0)

	local sImg = js:FindFirstChild("ScareImage") :: ImageLabel?
	local txt = js:FindFirstChild("ScareText") :: TextLabel?
	if sImg then sImg.Visible = false end
	if chromCyan then chromCyan.Visible = false end
	if chromRed then chromRed.Visible = false end
	if txt then txt.Text = text end

	js.Visible = true
	js.BackgroundColor3 = UiTheme.Palette.Bg
	js.BackgroundTransparency = 0.15

	flipbookImg.Visible = true
	flipbookImg.Position = UDim2.fromScale(0.5, 0.5)
	flipbookImg.ImageTransparency = 0
	if flipbookVignette then
		flipbookVignette.Visible = true
		flipbookVignette.ImageTransparency = if reduced then 0.35 else 0.18
	end

	-- Quick red/white impact flash on frame 1 unless ReduceFlashing is ON
	if impactFlash and not reduced then
		impactFlash.Visible = true
		impactFlash.BackgroundColor3 = UiTheme.Palette.Danger
		impactFlash.BackgroundTransparency = 0.42
		task.delay(0.08, function()
			if flipbookToken ~= tok or not impactFlash then return end
			impactFlash.BackgroundColor3 = UiTheme.Palette.Bone
			impactFlash.BackgroundTransparency = 0.65
			task.delay(0.06, function()
				if flipbookToken == tok and impactFlash then
					impactFlash.Visible = false
				end
			end)
		end)
	elseif impactFlash then
		impactFlash.Visible = false
	end

	task.spawn(function()
		waitFlipbookReady(0.35)
		for _, frameId in ipairs(frames) do
			if flipbookToken ~= tok or not flipbookImg then return end
			flipbookImg.Image = frameId
			-- Slight UI-only position jitter (NEVER camera shake)
			if not reduced then
				local jx = math.random(-10, 10)
				local jy = math.random(-8, 8)
				flipbookImg.Position = UDim2.new(0.5, jx, 0.5, jy)
			else
				flipbookImg.Position = UDim2.fromScale(0.5, 0.5)
			end
			task.wait(stepSec)
		end

		if flipbookToken ~= tok or not flipbookImg then return end
		flipbookImg.Position = UDim2.fromScale(0.5, 0.5)
		task.wait(holdLast)
		if flipbookToken ~= tok or not flipbookImg then return end

		local fadeTi = TweenInfo.new(0.38, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
		TweenService:Create(flipbookImg, fadeTi, { ImageTransparency = 1 }):Play()
		if flipbookVignette then
			TweenService:Create(flipbookVignette, fadeTi, { ImageTransparency = 1 }):Play()
		end
		local tw = TweenService:Create(js, fadeTi, { BackgroundTransparency = 1 })
		tw:Play()
		tw.Completed:Connect(function()
			if flipbookToken == tok then
				js.Visible = false
				if flipbookImg then flipbookImg.Visible = false end
				if flipbookVignette then flipbookVignette.Visible = false end
			end
		end)
	end)

	return true
end

-- Plays a 2-4 frame flash sequence of uploaded CCTV stills layered with chromatic split + CRT static noise.
-- Under Reduce Flashing: shows ONLY a single smooth fade-in still with zero strobe, chromatic split, or flash.
local function playScareStillSequence(frames: { string }, text: string, stepSec: number, imageAlpha: number)
	if not fxGui then return end
	ensureDistortionLayers()
	local js = fxGui:FindFirstChild("JumpscareOverlay") :: Frame?
	if not js then return end
	local sImg = js:FindFirstChild("ScareImage") :: ImageLabel?
	local txt = js:FindFirstChild("ScareText") :: TextLabel?
	local staticHost = js:FindFirstChild("StaticNoiseLayer") :: Frame?
	if txt then txt.Text = text end

	stillSequenceToken += 1
	local tok = stillSequenceToken

	js.Visible = true
	js.BackgroundColor3 = UiTheme.Palette.Bg

	if isReduced() then
		-- Reduce Flashing variant: single calm fade-in still, no strobe, no chromatic split, no flash
		if chromCyan then chromCyan.Visible = false end
		if chromRed then chromRed.Visible = false end
		if staticHost then staticHost.Visible = false end
		if impactFlash then impactFlash.Visible = false end
		js.BackgroundTransparency = 0.52
		if sImg and #frames > 0 then
			sImg.Image = frames[1]
			sImg.ImageTransparency = 1
			sImg.Visible = true
			TweenService:Create(sImg, TweenInfo.new(0.24, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
				ImageTransparency = math.clamp(imageAlpha + 0.18, 0.24, 0.72),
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

	-- Full intensity CCTV flash + chromatic split + static tear lines + brief impact flash
	js.BackgroundTransparency = 0.30
	if staticHost then staticHost.Visible = true end
	task.spawn(function()
		if sImg and #frames > 0 then
			sImg.Visible = true
			if chromCyan then chromCyan.Visible = true end
			if chromRed then chromRed.Visible = true end
			for i, imgId in ipairs(frames) do
				if stillSequenceToken ~= tok then return end
				sImg.Image = imgId
				sImg.ImageTransparency = imageAlpha

				-- Chromatic aberration split offset
				local shiftX = math.random(10, 20) * (if i % 2 == 0 then 1 else -1)
				local shiftY = math.random(-5, 5)
				if chromCyan then
					chromCyan.Image = imgId
					chromCyan.Position = UDim2.new(0.5, -shiftX, 0.5, shiftY)
					chromCyan.ImageTransparency = math.clamp(imageAlpha + 0.28, 0.35, 0.78)
				end
				if chromRed then
					chromRed.Image = imgId
					chromRed.Position = UDim2.new(0.5, shiftX, 0.5, -shiftY)
					chromRed.ImageTransparency = math.clamp(imageAlpha + 0.24, 0.32, 0.76)
				end

				-- Jitter CRT static tear bars
				for _, bar in ipairs(staticBars) do
					bar.Position = UDim2.fromScale(0, math.random())
					bar.Size = UDim2.new(1, 0, 0, math.random(2, 10))
					bar.BackgroundTransparency = 0.35 + math.random() * 0.45
				end

				-- Brief danger/ink impact frame accent
				if impactFlash then
					impactFlash.Visible = true
					impactFlash.BackgroundColor3 = if (i % 2 == 1) then UiTheme.Palette.Danger else UiTheme.Palette.Bg
					impactFlash.BackgroundTransparency = if (i == 1) then 0.45 else 0.78
				end

				js.BackgroundColor3 = if (i % 2 == 0) then UiTheme.Palette.Danger else UiTheme.Palette.Bg
				js.BackgroundTransparency = if (i % 2 == 0) then 0.52 else 0.26
				task.wait(stepSec)
			end
			if stillSequenceToken ~= tok then return end
			if impactFlash then impactFlash.Visible = false end
			if staticHost then staticHost.Visible = false end
			if chromCyan then chromCyan.Visible = false end
			if chromRed then chromRed.Visible = false end
			TweenService:Create(sImg, TweenInfo.new(0.34, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
				ImageTransparency = 1,
			}):Play()
		end
		js.BackgroundColor3 = UiTheme.Palette.Bg
		local tw = TweenService:Create(js, TweenInfo.new(0.36, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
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

-- === 1. ARCHIVE GLASS (build-up -> silence drop -> glass slam + EchoFace + chromatic blitz) ===
local function playArchiveGlass(payload: any)
	AudioController.DuckAmbience(3.4, 0.04)
	AudioController.PlayOneShot("BassRumble", 0.65, 0.50)

	-- 0.85s build-up into near-silence vacuum before the slam
	task.delay(0.85, function()
		local reduced = isReduced()
		local cam = workspace.CurrentCamera
		local face = clonePreparedEchoFace()
		if face and cam then
			local spawnPos = if typeof(payload.originPos) == "Vector3"
				then payload.originPos
				else (cam.CFrame.Position + cam.CFrame.LookVector * 8)
			face:PivotTo(CFrame.lookAt(spawnPos, cam.CFrame.Position))
			face.Parent = workspace
		end

		AudioController.PlayKey("HeavyThudOutside", 1.05, if reduced then 0.55 else 0.82)
		AudioController.PlayKey("EchoScreech", 1.12, if reduced then 0.48 else 0.78)
		AudioController.PlayOneShot("CatastropheSting", 1.0, if reduced then 0.42 else 0.74)
		AudioController.PlayOneShot("StaticBurst", 1.18, if reduced then 0.35 else 0.62)
		triggerScareFeedback(0.028, 0.30, false, false)
		playScareStillSequence(
			{ Config.ImageAssets.ScareEcho01, Config.ImageAssets.ScareEcho03, Config.ImageAssets.ScareEcho04 },
			tostring(payload.text or "SIGNAL BEHIND ARCHIVE GLASS"),
			0.14,
			0.22
		)
		playAftershockTail(0.42, true)

		task.delay(0.48, function()
			if face and face.Parent then
				face:Destroy()
			end
		end)
	end)
end

-- === 2. LOCKER PEEK (creak -> silence -> heavy breath + glowing eyes peering through slats) ===
local function playLockerPeek(payload: any)
	lockerPeekToken += 1
	local tok = lockerPeekToken
	local dur = math.clamp(tonumber(payload.duration) or 3.8, 1.8, 5.0)
	ensureDistortionLayers()

	AudioController.DuckAmbience(dur + 0.6, 0.06)
	if typeof(payload.originPos) == "Vector3" then
		AudioController.Play3D("DoorCreak", payload.originPos, 35, 0.70, 0.72)
	end

	task.delay(0.45, function()
		if lockerPeekToken ~= tok then return end
		AudioController.PlayOneShot("HeavyBreathing", 0.78, 0.78)
		AudioController.PlayOneShot("MetalGroan", 0.85, 0.50)
		AudioController.PlayKey("EchoClicks", 0.92, 0.62)
	end)

	if fxGui then
		local vents = fxGui:FindFirstChild("LockerVentsOverlay") :: Frame?
		if vents then
			vents.Visible = true
			vents.BackgroundTransparency = 0.85
			TweenService:Create(vents, TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
				BackgroundTransparency = if isReduced() then 0.52 else 0.28,
			}):Play()

			if lockerEyesFrame then
				lockerEyesFrame.Visible = true
				for _, eye in ipairs(lockerEyesFrame:GetChildren()) do
					if eye:IsA("Frame") then
						eye.BackgroundTransparency = 1
						task.delay(0.65, function()
							if lockerPeekToken ~= tok then return end
							TweenService:Create(eye, TweenInfo.new(0.55, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
								BackgroundTransparency = if isReduced() then 0.45 else 0.12,
							}):Play()
						end)
					end
				end
			end

			task.delay(dur, function()
				if lockerPeekToken ~= tok then return end
				if lockerEyesFrame then
					for _, eye in ipairs(lockerEyesFrame:GetChildren()) do
						if eye:IsA("Frame") then
							TweenService:Create(eye, TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.In), {
								BackgroundTransparency = 1,
							}):Play()
						end
					end
				end
				local tw = TweenService:Create(vents, TweenInfo.new(0.55, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
					BackgroundTransparency = 1,
				})
				tw:Play()
				tw.Completed:Connect(function()
					if lockerPeekToken == tok and vents.BackgroundTransparency >= 0.96 then
						vents.Visible = false
						if lockerEyesFrame then lockerEyesFrame.Visible = false end
					end
				end)
			end)
		end
	end
	triggerScareFeedback(0.012, 0.28, false, true)
	playAftershockTail(0.32, false)
end

-- === 3. LIGHTS-OUT CORRIDOR (CORE HALL: breaker pop -> 0.7s silence -> two-jump closer face rush) ===
local function playCoreHallLightsOut(payload: any)
	AudioController.DuckAmbience(3.8, 0.04)
	AudioController.PlayOneShot("DampenerStabilized", 0.58, 0.72)

	task.delay(0.75, function()
		local reduced = isReduced()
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
			-- Step 1: appears far down the dark hall (24 studs)
			local posFar = cam.CFrame.Position + lookFlat * 24 + Vector3.new(0, 0.4, 0)
			face:PivotTo(CFrame.lookAt(posFar, cam.CFrame.Position))
			face.Parent = workspace

			-- Step 2: blinks suddenly closer (10 studs) right on the stinger!
			task.delay(0.28, function()
				local c2 = workspace.CurrentCamera
				if face and face.Parent and c2 then
					local posNear = c2.CFrame.Position + c2.CFrame.LookVector * 9.5 + Vector3.new(0, 0.2, 0)
					face:PivotTo(CFrame.lookAt(posNear, c2.CFrame.Position))
				end
			end)
		end

		AudioController.PlayOneShot("CatastropheSting", 0.94, if reduced then 0.46 else 0.78)
		AudioController.PlayKey("EchoScreech", 0.96, if reduced then 0.45 else 0.76)
		AudioController.PlayOneShot("BassRumble", 0.72, if reduced then 0.40 else 0.72)
		triggerScareFeedback(0.026, 0.30, false, false)
		playScareStillSequence(
			{ Config.ImageAssets.ScareEcho03, Config.ImageAssets.ScareEcho02, Config.ImageAssets.ScareEcho04 },
			tostring(payload.text or "POWER FAILURE // CORRIDOR"),
			0.15,
			0.26
		)
		playAftershockTail(0.40, true)

		task.delay(0.75, function()
			if face and face.Parent then
				face:Destroy()
			end
		end)
	end)
end

-- === 4. MIMIC REVEAL SCARE (doppelganger lunge -> distorted face rush + layered screech + tinnitus) ===
local function playMimicRevealScare(payload: any)
	local reduced = isReduced()
	AudioController.DuckAmbience(3.0, 0.04)

	-- Brief 0.16s silence vacuum then violent hit
	task.delay(0.16, function()
		AudioController.PlayKey("EchoScreech", 1.18, if reduced then 0.50 else 0.80)
		AudioController.PlayOneShot("CatastropheSting", 1.08, if reduced then 0.45 else 0.78)
		AudioController.PlayOneShot("StaticBurst", 1.24, if reduced then 0.36 else 0.68)

		if captureFaceModel and captureFaceModel.Parent then
			captureFaceModel:Destroy()
		end
		local face = clonePreparedEchoFace()
		if face then
			captureFaceModel = face
			captureProgress = 0
			captureDuration = 0.52
			face.Parent = workspace
			ensureCameraLoop()
		end

		triggerScareFeedback(0, 0, false, false)
		if not playFlipbookScare("Mimic", tostring(payload.text or "IT WAS NEVER THEM")) then
			playScareStillSequence(
				{
					Config.ImageAssets.ScareMimic01,
					Config.ImageAssets.ScareEcho04,
					Config.ImageAssets.ScareMimic01,
				},
				tostring(payload.text or "IT WAS NEVER THEM"),
				0.13,
				0.20
			)
		end
		playAftershockTail(0.50, true)

		task.delay(0.55, function()
			if captureFaceModel and captureFaceModel.Parent then
				captureFaceModel:Destroy()
				captureFaceModel = nil
			end
		end)
	end)
end

-- === 5. CAPTURE SCARE (0.22s silence drop -> 4-frame chromatic CCTV blitz + 3D EchoFace rush + tinnitus) ===
local function playCaptureScare(payload: any)
	local reduced = isReduced()
	AudioController.DuckAmbience(2.8, 0.04)

	task.delay(0.22, function()
		AudioController.PlayKey("EchoCaptureRoar", 1.0, if reduced then 0.55 else 0.82)
		AudioController.PlayOneShot("CatastropheSting", 0.92, if reduced then 0.45 else 0.76)
		AudioController.PlayOneShot("BassRumble", 0.72, if reduced then 0.45 else 0.76)

		if captureFaceModel and captureFaceModel.Parent then
			captureFaceModel:Destroy()
		end
		local face = clonePreparedEchoFace()
		if face then
			captureFaceModel = face
			captureProgress = 0
			captureDuration = 0.58
			face.Parent = workspace
			ensureCameraLoop()
		end

		triggerScareFeedback(0, 0, false, false)
		if not playFlipbookScare("Echo", tostring(payload.text or "CAPTURED BY THE ECHO")) then
			playScareStillSequence(
				{
					Config.ImageAssets.ScareEcho01,
					Config.ImageAssets.ScareEcho02,
					Config.ImageAssets.ScareEcho03,
					Config.ImageAssets.ScareEcho04,
				},
				tostring(payload.text or "CAPTURED BY THE ECHO"),
				0.12,
				0.20
			)
		end
		playAftershockTail(0.55, true)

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
	end)
end

-- === 7. NEW SCARE: CORRIDOR BLACKOUT + BREATH BEHIND ===
local function playCorridorBlackoutBreath(payload: any)
	local reduced = isReduced()
	-- Lights are dying one by one toward the player on the server; plunge into near-silence first
	AudioController.DuckAmbience(3.6, 0.04)
	AudioController.PlayOneShot("BassRumble", 0.60, 0.45)
	AudioController.PlayKey("BreakerSnapCascade", 1.0, 0.85)

	task.delay(0.95, function()
		local cam = workspace.CurrentCamera
		local behindPos = if cam
			then (cam.CFrame.Position - cam.CFrame.LookVector * 2.4)
			else (if typeof(payload.originPos) == "Vector3" then payload.originPos else Vector3.zero)

		AudioController.PlayKey3D("BreathRightBehindNeck", behindPos, 28, 0.95)
		AudioController.PlayKey3D("EchoClicks", behindPos, 35, 0.78, 0.92)

		task.delay(0.55, function()
			AudioController.PlayOneShot("StaticBurst", 1.15, if reduced then 0.35 else 0.62)
			AudioController.PlayOneShot("CatastropheSting", 1.12, if reduced then 0.38 else 0.64)
			triggerScareFeedback(0.022, 0.26, false, false)
			playScareStillSequence(
				{ Config.ImageAssets.ScareEcho02, Config.ImageAssets.ScareEcho04 },
				tostring(payload.text or "SOMETHING IS RIGHT BEHIND YOU"),
				0.13,
				0.34
			)
			playAftershockTail(0.38, true)
		end)
	end)
end

-- === 8. NEW SCARE: HUD GLITCH + ECHOED FOOTSTEPS BEHIND YOU ===
local function playHudGlitchEcho(payload: any)
	local dur = math.clamp(tonumber(payload.duration) or 3.4, 2.0, 5.0)
	local fakeText = tostring(payload.text or "WARNING: 1 OPERATOR BEHIND YOU (2m)")
	local reduced = isReduced()

	AudioController.DuckAmbience(dur, 0.14)
	AudioController.PlayOneShot("StaticBurst", 1.28, if reduced then 0.38 else 0.58)
	if onHudGlitchCb then
		onHudGlitchCb(dur, fakeText)
	end

	-- 3 accelerating footsteps directly behind the player's back, stopping right at their collar
	local stepDists = { 10.0, 5.5, 2.0 }
	for i, distBehind in ipairs(stepDists) do
		task.delay(0.35 + (i - 1) * 0.42, function()
			local cam = workspace.CurrentCamera
			if not cam then return end
			local pos = cam.CFrame.Position - cam.CFrame.LookVector * distBehind + Vector3.new(0, -1.5, 0)
			AudioController.Play3D("FootstepConcrete", pos, 32, 0.55 + i * 0.10, 0.96 + i * 0.05)
		end)
	end

	task.delay(1.65, function()
		local cam = workspace.CurrentCamera
		if cam then
			local earPos = cam.CFrame.Position - cam.CFrame.LookVector * 1.6 + cam.CFrame.RightVector * 0.8
			AudioController.PlayKey3D("MimicWhisperHelp", earPos, 28, 0.70, 0.84)
		end
		triggerScareFeedback(0.014, 0.22, false, true)
		playAftershockTail(0.30, false)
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
		triggerScareFeedback(0.020, 0.26, false, false)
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
	elseif id == "Mimic" then
		playMimicRevealScare(payload)
	elseif id == "EchoCapture" then
		playCaptureScare(payload)
	elseif id == "Phantom" then
		playPhantomScare(payload)
	elseif id == "CorridorBlackoutBreath" then
		playCorridorBlackoutBreath(payload)
	elseif id == "HallwaySilhouette" then
		if typeof(payload.originPos) == "Vector3" then
			JumpscareController.SpawnMimic(payload.originPos, nil)
		end
	elseif id == "HudGlitchEcho" then
		playHudGlitchEcho(payload)
	else
		AudioController.DuckAmbience(1.8, 0.08)
		AudioController.PlayOneShot("JumpscareStinger", 1.0, if isReduced() then 0.48 else 0.74)
		triggerScareFeedback(0.022, 0.26, false, false)
		playScareStillSequence(
			{ Config.ImageAssets.ScareEcho01, Config.ImageAssets.ScareEcho04 },
			tostring(payload.text or "SIGNAL ANOMALY"),
			0.16,
			0.25
		)
		playAftershockTail(0.32, false)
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
	-- Faint distant pale pinpoint eyes on hallway apparition
	for _, ex in ipairs({ -0.22, 0.22 }) do
		local eye = addPart("SilhouetteEye", Vector3.new(0.14, 0.08, 0.08), Vector3.new(ex, 2.15, -0.58))
		eye.Color = Color3.fromRGB(205, 240, 250)
		eye.Material = Enum.Material.Neon
	end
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

			local distNow = if (c and dummy.PrimaryPart) then (dummy.PrimaryPart.Position - c.CFrame.Position).Magnitude else 999
			if litSec >= 0.22 or distNow <= 13.5 then
				-- Violent vanish when lit by flashlight or approached
				if dummy.PrimaryPart then
					local smokeHost = Instance.new("Part")
					smokeHost.Name = "RZ_SilhouetteVanish"
					smokeHost.Anchored = true
					smokeHost.CanCollide = false
					smokeHost.CanQuery = false
					smokeHost.CanTouch = false
					smokeHost.Transparency = 1
					smokeHost.Size = Vector3.new(1, 1, 1)
					smokeHost.Position = dummy.PrimaryPart.Position + Vector3.new(0, 1, 0)
					smokeHost.Parent = workspace

					local pe = Instance.new("ParticleEmitter")
					pe.Color = ColorSequence.new(Color3.fromRGB(14, 18, 22), Config.Colors.CyanZero)
					pe.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.6), NumberSequenceKeypoint.new(1, 0) })
					pe.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.15), NumberSequenceKeypoint.new(1, 1) })
					pe.Lifetime = NumberRange.new(0.35, 0.75)
					pe.Speed = NumberRange.new(3, 9)
					pe.SpreadAngle = Vector2.new(60, 60)
					pe.Rate = 0
					pe.Parent = smokeHost
					pe:Emit(32)
					task.delay(1.0, function()
						if smokeHost.Parent then smokeHost:Destroy() end
					end)
				end

				AudioController.PlayOneShot("StaticBurst", 1.30, 0.68)
				AudioController.Play3D("FootstepConcrete", mimicPos, 45, 0.62, 0.90)
				triggerScareFeedback(0.018, 0.22, false, false)
				playScareStillSequence(
					{ Config.ImageAssets.ScareEcho03 },
					"HALLWAY SIGNAL VANISHED",
					0.16,
					0.36
				)
				playAftershockTail(0.26, false)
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
	ensureDistortionLayers()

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
	preloadFlipbooksAsync()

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
		if st == "Descending" or st == "Act1" then
			preloadFlipbooksAsync()
		end
		if st == "Lobby" or st == "Ending" then
			JumpscareController.ClearMimic()
		end
	end)
end

return JumpscareController
