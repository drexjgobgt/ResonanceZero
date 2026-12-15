--!strict
-- StarterPlayerScripts.RZ_Client.JumpscareController
-- Encounter & jumpscare visual/audio director for Resonance Zero.
-- Stages every scare through 4 beats: Build (audio drop + world light die + ink collapse)
-- -> Hard Hit -> Composed Peak Frame (unobstructed close-up, deep vignette, cinema framing)
-- -> Aftermath Frame (DESIGN.md ink/grunge bleed, slanted stencil stamp, 0.0 Hz cyan flatline).
-- Hard comfort rule: ZERO camera shake, sway, head bob, or FOV kicks anywhere in this module.
-- Respects Reduce Flashing / ReducedMotionEnabled across every effect.

local ContentProvider = game:GetService("ContentProvider")
local GuiService = game:GetService("GuiService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local UiTheme = require(Shared:WaitForChild("UiTheme"))

local AudioController = require(script.Parent:WaitForChild("AudioController"))

local JumpscareController = {}

-- Canonical DESIGN.md palette tokens
local INK_BLACK: Color3 = Config.Colors.InkDark       -- #0B0C0D
local BONE_WHITE: Color3 = Config.Colors.BoneWhite    -- #E6E1D3
local BONE_MUTED: Color3 = Config.Colors.BoneMuted    -- #A29E92
local CYAN_ZERO: Color3 = Config.Colors.CyanZero      -- #7FD6E8 (resonance motif only)
local DANGER_RED: Color3 = Config.Colors.DangerRed    -- #C8372D (capture / fatal threat)

local localPlayer = Players.LocalPlayer
local fxGui: ScreenGui? = nil
local reduceFlashing = false

-- Active sequence tokens (prevent overlapping scares from leaving stuck overlays or lighting)
local scareToken = 0
local lockerPeekToken = 0
local mimicToken = 0
local beaconToken = 0
local lightingToken = 0

-- 3D EchoFace close-up state (connected only while a 3D face is active; never writes Camera)
local faceConn: RBXScriptConnection? = nil
local captureFaceModel: Model? = nil
local captureProgress = 0
local captureDuration = 0.42
local activeWorldFace: Model? = nil

-- Active hallway Mimic apparition
local activeMimic: Model? = nil

-- Callbacks wired by ClientBootstrap
local onPhantomCaptionCb: ((string) -> ())? = nil
local onFearSpikeCb: ((number) -> ())? = nil
local onHudGlitchCb: ((number, string) -> ())? = nil

-- Dedicated Lighting post-processing owned strictly by P4 (never touches P1 RZ_ColorCorrection or P3 RZ_ChaseColorCorrection)
local scareCC: ColorCorrectionEffect? = nil
local scareBlur: BlurEffect? = nil
local activeLightingTweens: { Tween } = {}

-- Temporarily darkened local facility lights during build beat (always cleanly restored)
type DimmedLightEntry = {
	light: Light,
	origBrightness: number,
}
local dimmedLights: { DimmedLightEntry } = {}

-- Reusable overlay UI references inside OverlayFxGui.JumpscareOverlay
local activeOverlayTweens: { Tween } = {}
local peakScale: UIScale? = nil
local chromCyan: ImageLabel? = nil
local chromRed: ImageLabel? = nil
local collapseVignette: ImageLabel? = nil
local inkEdges: { Frame } = {}
local dangerEdges: { Frame } = {}
local aftermathSurface: Frame? = nil
local aftermathGhost: ImageLabel? = nil
local aftermathGrunge: ImageLabel? = nil
local aftermathScratches: ImageLabel? = nil
local analogScanlines: ImageLabel? = nil
local letterboxTop: Frame? = nil
local letterboxBottom: Frame? = nil
local topTelemetryLabel: TextLabel? = nil
local topRecDot: Frame? = nil
local topRecLabel: TextLabel? = nil
local buildWaveLine: Frame? = nil
local staticHostFrame: Frame? = nil
local staticBars: { Frame } = {}
local aftermathStamp: Frame? = nil
local aftermathBar: Frame? = nil
local aftermathBarStroke: UIStroke? = nil
local aftermathAccentRule: Frame? = nil
local aftermathTitleLabel: TextLabel? = nil
local aftermathSubLabel: TextLabel? = nil
local waveformBaseline: Frame? = nil
local waveformBars: { Frame } = {}
local impactFlash: Frame? = nil
local lockerEyesFrame: Frame? = nil

-- GPU-resident 2px warm texture cache so first scare never flashes blank
local warmCacheLabels: { ImageLabel } = {}
local warmCacheBuilt = false

-- 19-bar oscilloscope profile: sharp resonance spike collapsing into 0.0 Hz flatline
local WAVEFORM_SPIKE_HEIGHTS: { number } = {
	2, 5, 13, 24, 10, 20, 15, 7, 4, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
}

type EncounterSpec = {
	buildSec: number,
	buildStill: string?,
	killLocalLights: boolean,
	worldTint: Color3,
	worldSat: number,
	worldBright: number,
	worldContrast: number,
	lungeStill: string?,
	lungeSec: number,
	peakStill: string,
	peakTint: Color3?,
	peakHoldSec: number,
	useDangerAccent: boolean,
	useLetterbox: boolean,
	telemetryTag: string,
	aftermathTitle: string,
	aftermathSub: string,
	aftermathSec: number,
	releaseSec: number,
	withTransitionVeil: boolean,
	fearDelta: number,
	withTinnitus: boolean,
	onHitAudio: (() -> ())?,
	onHit3D: (() -> ())?,
}

function JumpscareController.SetReduceFlashing(val: boolean)
	reduceFlashing = val
end

function JumpscareController.SetCameraShake(_val: boolean)
	-- Hard comfort rule: camera shake, sway, bob, and FOV kicks are permanently disabled.
end

function JumpscareController.SetPhantomCaptionCallback(cb: (string) -> ())
	onPhantomCaptionCb = cb
end

function JumpscareController.SetHorrorCallbacks(fearSpikeCb: ((number) -> ())?, hudGlitchCb: ((number, string) -> ())?)
	onFearSpikeCb = fearSpikeCb
	onHudGlitchCb = hudGlitchCb
end

function JumpscareController.IsFovPunchActive(): boolean
	-- Hard comfort rule: zero camera FOV kicks.
	return false
end

local function isReduced(): boolean
	return reduceFlashing or GuiService.ReducedMotionEnabled
end

-- Ensures zero em dashes or en dashes ever appear in player-facing text
local function sanitizeText(raw: string): string
	local clean = string.gsub(raw, "\226\128\148", " - ")
	clean = string.gsub(clean, "\226\128\147", "-")
	return clean
end

local function cancelTweens(list: { Tween })
	for _, tw in ipairs(list) do
		tw:Cancel()
	end
	table.clear(list)
end

local function playTrackedTween(list: { Tween }, obj: Instance, info: TweenInfo, props: { [string]: any }): Tween
	local tw = TweenService:Create(obj, info, props)
	table.insert(list, tw)
	tw:Play()
	return tw
end

-- === Dedicated P4 Lighting Post-Processing ===
local function ensureScareLighting(): (ColorCorrectionEffect, BlurEffect)
	if not (scareCC and scareCC.Parent == Lighting) then
		local existing = Lighting:FindFirstChild("RZ_ScareColorCorrection")
		if existing and existing:IsA("ColorCorrectionEffect") then
			scareCC = existing
		else
			local cc = Instance.new("ColorCorrectionEffect")
			cc.Name = "RZ_ScareColorCorrection"
			cc.Brightness = 0
			cc.Contrast = 0
			cc.Saturation = 0
			cc.TintColor = Color3.new(1, 1, 1)
			cc.Enabled = false
			cc.Parent = Lighting
			scareCC = cc
		end
	end

	if not (scareBlur and scareBlur.Parent == Lighting) then
		local existingBlur = Lighting:FindFirstChild("RZ_ScareBlur")
		if existingBlur and existingBlur:IsA("BlurEffect") then
			scareBlur = existingBlur
		else
			local blur = Instance.new("BlurEffect")
			blur.Name = "RZ_ScareBlur"
			blur.Size = 0
			blur.Enabled = false
			blur.Parent = Lighting
			scareBlur = blur
		end
	end

	return scareCC :: ColorCorrectionEffect, scareBlur :: BlurEffect
end

local function applyWorldCollapse(
	saturation: number,
	brightness: number,
	contrast: number,
	tint: Color3,
	blurSize: number,
	durationSec: number
)
	lightingToken += 1
	cancelTweens(activeLightingTweens)
	local cc, blur = ensureScareLighting()
	cc.Enabled = true
	if blurSize > 0 then
		blur.Enabled = true
	end
	local ti = TweenInfo.new(math.max(0.04, durationSec), Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	playTrackedTween(activeLightingTweens, cc, ti, {
		Saturation = saturation,
		Brightness = brightness,
		Contrast = contrast,
		TintColor = tint,
	})
	playTrackedTween(activeLightingTweens, blur, ti, {
		Size = blurSize,
	})
end

local function releaseWorldCollapse(durationSec: number)
	lightingToken += 1
	local tok = lightingToken
	cancelTweens(activeLightingTweens)
	local cc, blur = ensureScareLighting()
	local ti = TweenInfo.new(math.max(0.08, durationSec), Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
	local tw = playTrackedTween(activeLightingTweens, cc, ti, {
		Saturation = 0,
		Brightness = 0,
		Contrast = 0,
		TintColor = Color3.new(1, 1, 1),
	})
	playTrackedTween(activeLightingTweens, blur, ti, {
		Size = 0,
	})
	tw.Completed:Once(function()
		if lightingToken == tok then
			cc.Enabled = false
			blur.Enabled = false
		end
	end)
end

local function clearWorldCollapseImmediate()
	lightingToken += 1
	cancelTweens(activeLightingTweens)
	if scareCC and scareCC.Parent then
		scareCC.Saturation = 0
		scareCC.Brightness = 0
		scareCC.Contrast = 0
		scareCC.TintColor = Color3.new(1, 1, 1)
		scareCC.Enabled = false
	end
	if scareBlur and scareBlur.Parent then
		scareBlur.Size = 0
		scareBlur.Enabled = false
	end
end

-- === Local Facility Light Die (Build Beat) ===
local function restoreDimmedLights()
	for _, entry in ipairs(dimmedLights) do
		if entry.light and entry.light.Parent then
			entry.light.Brightness = entry.origBrightness
		end
	end
	table.clear(dimmedLights)
end

local function killNearbyLightsTemporarily(radius: number, holdSec: number, tok: number)
	restoreDimmedLights()
	local map = workspace:FindFirstChild("Map")
	local cam = workspace.CurrentCamera
	if not (map and cam) then return end

	local origin = cam.CFrame.Position
	local candidates: { { light: Light, orig: number, dist: number } } = {}
	local containers = {
		map:FindFirstChild("Architecture"),
		map:FindFirstChild("HorrorLamps"),
	}
	for _, container in ipairs(containers) do
		if not container then continue end
		for _, desc in ipairs(container:GetDescendants()) do
			if (desc:IsA("PointLight") or desc:IsA("SpotLight") or desc:IsA("SurfaceLight")) and desc.Parent and desc.Parent:IsA("BasePart") then
				if desc.Parent.Name ~= "AlarmBeacon" and desc.Brightness > 0.02 then
					local d = (desc.Parent.Position - origin).Magnitude
					if d <= radius then
						table.insert(candidates, {
							light = desc,
							orig = desc.Brightness,
							dist = d,
						})
					end
				end
			end
		end
	end

	table.sort(candidates, function(a, b)
		return a.dist < b.dist
	end)

	local maxLights = math.min(#candidates, 20)
	local reduced = isReduced()
	for i = 1, maxLights do
		local c = candidates[i]
		table.insert(dimmedLights, {
			light = c.light,
			origBrightness = c.orig,
		})
		-- Under Reduce Flashing, dim cleanly rather than snapping straight to 0
		c.light.Brightness = if reduced then (c.orig * 0.18) else 0
	end

	task.delay(holdSec, function()
		if scareToken == tok then
			restoreDimmedLights()
		end
	end)
end

-- === 3D RZ_ENT_EchoFace Sculpted Staging ===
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

local function attachHardAngleLights(model: Model, rimColor: Color3)
	local pivotCf = model:GetPivot()
	local reduced = isReduced()

	local function addRigLight(name: string, localOffset: Vector3, color: Color3, brightness: number, range: number)
		local carrier = Instance.new("Part")
		carrier.Name = name
		carrier.Anchored = true
		carrier.CanCollide = false
		carrier.CanQuery = false
		carrier.CanTouch = false
		carrier.CastShadow = false
		carrier.Transparency = 1
		carrier.Size = Vector3.new(0.2, 0.2, 0.2)
		carrier.CFrame = pivotCf * CFrame.new(localOffset)
		carrier.Parent = model

		local pl = Instance.new("PointLight")
		pl.Color = color
		pl.Brightness = if reduced then (brightness * 0.45) else brightness
		pl.Range = range
		pl.Shadows = false
		pl.Parent = carrier
	end

	-- Hard upper-left bone-white key light carves skull planes against pitch-black background
	addRigLight("RZ_ScareKeyLight", Vector3.new(-2.4, 2.2, -2.0), BONE_WHITE, 3.8, 12)
	-- Low opposite-side rim light separates jaw and spikes from the dark void
	addRigLight("RZ_ScareRimLight", Vector3.new(2.1, -1.7, -1.4), rimColor, 2.6, 10)
end

local function clonePreparedEchoFace(rimColor: Color3?): Model?
	local tpl = getEchoFaceTemplate()
	if not tpl then return nil end
	local clone = tpl:Clone()
	local reduced = isReduced()
	for _, d in ipairs(clone:GetDescendants()) do
		if d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
			d.CastShadow = false
		elseif d:IsA("PointLight") and reduced then
			d.Brightness *= 0.45
		end
	end
	attachHardAngleLights(clone, rimColor or DANGER_RED)
	return clone
end

local function clearCaptureFace()
	if captureFaceModel and captureFaceModel.Parent then
		captureFaceModel:Destroy()
	end
	captureFaceModel = nil
	if activeWorldFace and activeWorldFace.Parent then
		activeWorldFace:Destroy()
	end
	activeWorldFace = nil
	if faceConn then
		faceConn:Disconnect()
		faceConn = nil
	end
end

-- Per-frame 3D EchoFace approach only (strictly NEVER touches Camera CFrame or FieldOfView)
local function ensureFaceLoop()
	if faceConn then return end
	faceConn = RunService.RenderStepped:Connect(function(dt: number)
		local cam = workspace.CurrentCamera
		if not (cam and captureFaceModel and captureFaceModel.Parent) then
			if faceConn then
				faceConn:Disconnect()
				faceConn = nil
			end
			return
		end

		captureProgress = math.min(1, captureProgress + dt / math.max(captureDuration, 0.08))
		local ease = 1 - (1 - captureProgress) * (1 - captureProgress) * (1 - captureProgress)
		-- Rushes from 5.8 studs to 2.6 studs with a composed off-axis predatory tilt
		local dist = 5.8 - (ease * 3.2)
		local facePos = cam.CFrame.Position
			+ cam.CFrame.LookVector * dist
			+ cam.CFrame.RightVector * 0.22
			+ Vector3.new(0, -0.25, 0)
		local tilt = CFrame.Angles(math.rad(-5), math.rad(9), math.rad(-7))
		captureFaceModel:PivotTo(CFrame.lookAt(facePos, cam.CFrame.Position) * tilt)
	end)
end

-- === Overlay UI Construction (Reused Across All Scares, Zero Per-Frame Allocations) ===
local function makeEdgeGradientFrame(
	parent: Instance,
	name: string,
	pos: UDim2,
	size: UDim2,
	rot: number,
	color: Color3,
	zIndex: number,
	midStop: number
): Frame
	local existing = parent:FindFirstChild(name)
	local f: Frame
	if existing and existing:IsA("Frame") then
		f = existing
	else
		f = Instance.new("Frame")
		f.Name = name
		f.BorderSizePixel = 0
		f.Active = false
		f.Interactable = false
		f.Parent = parent
	end
	f.Position = pos
	f.Size = size
	f.BackgroundColor3 = color
	f.BackgroundTransparency = 1
	f.ZIndex = zIndex
	f.Visible = false

	local grad = f:FindFirstChildOfClass("UIGradient")
	if not grad then
		grad = Instance.new("UIGradient")
		grad.Parent = f
	end
	grad.Rotation = rot
	grad.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.0),
		NumberSequenceKeypoint.new(midStop, 0.42),
		NumberSequenceKeypoint.new(1, 1.0),
	})
	return f
end

local function ensureOverlayLayers()
	if not fxGui then return end
	local js = fxGui:FindFirstChild("JumpscareOverlay") :: Frame?
	if js then
		js.ClipsDescendants = true
		js.Size = UDim2.fromScale(1, 1)
		js.Position = UDim2.fromScale(0, 0)
		js.BorderSizePixel = 0
		js.Active = false
		js.Interactable = false

		-- Primary peak image (reuse existing ScareImage so any Inspector sees the active asset ID)
		local sImg = js:FindFirstChild("ScareImage") :: ImageLabel?
		if sImg and sImg:IsA("ImageLabel") then
			sImg.AnchorPoint = Vector2.new(0.5, 0.5)
			sImg.Position = UDim2.fromScale(0.5, 0.5)
			sImg.Size = UDim2.fromScale(1.02, 1.02)
			sImg.BackgroundTransparency = 1
			sImg.BorderSizePixel = 0
			sImg.ScaleType = Enum.ScaleType.Crop
			sImg.Active = false
			sImg.Interactable = false
			sImg.ZIndex = 2

			local existingScale = sImg:FindFirstChild("RZ_PeakScale")
			if existingScale and existingScale:IsA("UIScale") then
				peakScale = existingScale
			else
				local sc = Instance.new("UIScale")
				sc.Name = "RZ_PeakScale"
				sc.Scale = 1
				sc.Parent = sImg
				peakScale = sc
			end
		end

		-- Hide legacy dead-center ScareText during peak frames (text is displayed cleanly in AftermathStamp)
		local sTxt = js:FindFirstChild("ScareText") :: TextLabel?
		if sTxt and sTxt:IsA("TextLabel") then
			sTxt.Visible = false
		end

		-- Single-beat impact chromatic tear ghosts (strictly hidden during Peak Hold & ReduceFlashing)
		local function ensureChrom(name: string, col: Color3): ImageLabel
			local ex = js:FindFirstChild(name)
			if ex and ex:IsA("ImageLabel") then
				ex.ImageColor3 = col
				ex.ZIndex = 3
				return ex
			end
			local img = Instance.new("ImageLabel")
			img.Name = name
			img.AnchorPoint = Vector2.new(0.5, 0.5)
			img.Position = UDim2.fromScale(0.5, 0.5)
			img.Size = UDim2.fromScale(1.04, 1.04)
			img.BackgroundTransparency = 1
			img.BorderSizePixel = 0
			img.ImageColor3 = col
			img.ImageTransparency = 1
			img.ScaleType = Enum.ScaleType.Crop
			img.Active = false
			img.Interactable = false
			img.Visible = false
			img.ZIndex = 3
			img.Parent = js
			return img
		end
		chromCyan = ensureChrom("ChromaticCyan", CYAN_ZERO)
		chromRed = ensureChrom("ChromaticRed", DANGER_RED)

		-- Deep collapsing ink vignette + 4 edge gradient crush frames (ZIndex 5: above AftermathSurface)
		local vig = UiTheme.AttachVignette(js, "CollapseVignette", 1, 5)
		vig.ImageColor3 = INK_BLACK
		vig.Visible = false
		collapseVignette = vig

		table.clear(inkEdges)
		local inkSpecs = {
			{ name = "InkEdgeTop", pos = UDim2.fromScale(0, 0), size = UDim2.fromScale(1, 0.34), rot = 90 },
			{ name = "InkEdgeBottom", pos = UDim2.fromScale(0, 0.66), size = UDim2.fromScale(1, 0.34), rot = 270 },
			{ name = "InkEdgeLeft", pos = UDim2.fromScale(0, 0), size = UDim2.fromScale(0.30, 1), rot = 0 },
			{ name = "InkEdgeRight", pos = UDim2.fromScale(0.70, 0), size = UDim2.fromScale(0.30, 1), rot = 180 },
		}
		for _, spec in ipairs(inkSpecs) do
			table.insert(inkEdges, makeEdgeGradientFrame(js, spec.name, spec.pos, spec.size, spec.rot, INK_BLACK, 5, 0.52))
		end

		-- Danger-red perimeter bleed for capture / fatal encounter (ZIndex 6: glows over both Peak and Aftermath)
		table.clear(dangerEdges)
		local dangerSpecs = {
			{ name = "DangerEdgeTop", pos = UDim2.fromScale(0, 0), size = UDim2.fromScale(1, 0.22), rot = 90 },
			{ name = "DangerEdgeBottom", pos = UDim2.fromScale(0, 0.78), size = UDim2.fromScale(1, 0.22), rot = 270 },
			{ name = "DangerEdgeLeft", pos = UDim2.fromScale(0, 0), size = UDim2.fromScale(0.18, 1), rot = 0 },
			{ name = "DangerEdgeRight", pos = UDim2.fromScale(0.82, 0), size = UDim2.fromScale(0.18, 1), rot = 180 },
		}
		for _, spec in ipairs(dangerSpecs) do
			table.insert(dangerEdges, makeEdgeGradientFrame(js, spec.name, spec.pos, spec.size, spec.rot, DANGER_RED, 6, 0.42))
		end

		-- DESIGN.md Aftermath Surface: ink black + grunge + scratches + faint retinal burn (ZIndex 3-4: under Vignette & DangerEdges)
		local surf = js:FindFirstChild("AftermathSurface") :: Frame?
		if not surf then
			surf = Instance.new("Frame")
			surf.Name = "AftermathSurface"
			surf.Size = UDim2.fromScale(1, 1)
			surf.Position = UDim2.fromScale(0, 0)
			surf.BackgroundColor3 = INK_BLACK
			surf.BackgroundTransparency = 1
			surf.BorderSizePixel = 0
			surf.Active = false
			surf.Interactable = false
			surf.Visible = false
			surf.ZIndex = 3
			surf.Parent = js
		else
			surf.ZIndex = 3
		end
		aftermathSurface = surf

		local ghost = surf:FindFirstChild("GhostBurn") :: ImageLabel?
		if not ghost then
			ghost = Instance.new("ImageLabel")
			ghost.Name = "GhostBurn"
			ghost.AnchorPoint = Vector2.new(0.5, 0.5)
			ghost.Position = UDim2.fromScale(0.5, 0.5)
			ghost.Size = UDim2.fromScale(1.08, 1.08)
			ghost.BackgroundTransparency = 1
			ghost.BorderSizePixel = 0
			ghost.ImageColor3 = BONE_MUTED
			ghost.ImageTransparency = 1
			ghost.ScaleType = Enum.ScaleType.Crop
			ghost.Active = false
			ghost.Interactable = false
			ghost.ZIndex = 3
			ghost.Parent = surf
		else
			ghost.ZIndex = 3
		end
		aftermathGhost = ghost

		local grunge = surf:FindFirstChild("GrungeLayer") :: ImageLabel?
		if not grunge then
			grunge = Instance.new("ImageLabel")
			grunge.Name = "GrungeLayer"
			grunge.Size = UDim2.fromScale(1, 1)
			grunge.BackgroundTransparency = 1
			grunge.BorderSizePixel = 0
			grunge.Image = UiTheme.Textures.GrungePanel
			grunge.ImageColor3 = BONE_WHITE
			grunge.ImageTransparency = 1
			grunge.ScaleType = Enum.ScaleType.Stretch
			grunge.Active = false
			grunge.Interactable = false
			grunge.ZIndex = 4
			grunge.Parent = surf
		else
			grunge.ZIndex = 4
		end
		aftermathGrunge = grunge

		local scratches = surf:FindFirstChild("ScratchesLayer") :: ImageLabel?
		if not scratches then
			scratches = Instance.new("ImageLabel")
			scratches.Name = "ScratchesLayer"
			scratches.Size = UDim2.fromScale(1, 1)
			scratches.BackgroundTransparency = 1
			scratches.BorderSizePixel = 0
			scratches.Image = UiTheme.Textures.Scratches
			scratches.ImageColor3 = BONE_WHITE
			scratches.ImageTransparency = 1
			scratches.ScaleType = Enum.ScaleType.Stretch
			scratches.Active = false
			scratches.Interactable = false
			scratches.ZIndex = 4
			scratches.Parent = surf
		else
			scratches.ZIndex = 4
		end
		aftermathScratches = scratches

		-- Ultra-subtle CRT scanlines across peak & aftermath (ZIndex 7)
		local scan = js:FindFirstChild("AnalogScanlines") :: ImageLabel?
		if not scan then
			scan = Instance.new("ImageLabel")
			scan.Name = "AnalogScanlines"
			scan.Size = UDim2.fromScale(1, 1)
			scan.BackgroundTransparency = 1
			scan.BorderSizePixel = 0
			scan.Image = UiTheme.Textures.Scanlines
			scan.ImageColor3 = BONE_WHITE
			scan.ImageTransparency = 0.92
			scan.ScaleType = Enum.ScaleType.Tile
			scan.TileSize = UDim2.fromOffset(64, 64)
			scan.Active = false
			scan.Interactable = false
			scan.Visible = false
			scan.ZIndex = 7
			scan.Parent = js
		end
		analogScanlines = scan

		-- Cinema Letterbox Bars (7.5% ink top & bottom) + tiny corner telemetry (ZIndex 8)
		local lbTop = js:FindFirstChild("LetterboxTop") :: Frame?
		if not lbTop then
			lbTop = Instance.new("Frame")
			lbTop.Name = "LetterboxTop"
			lbTop.Position = UDim2.fromScale(0, 0)
			lbTop.Size = UDim2.fromScale(1, 0.075)
			lbTop.BackgroundColor3 = INK_BLACK
			lbTop.BackgroundTransparency = 1
			lbTop.BorderSizePixel = 0
			lbTop.Active = false
			lbTop.Interactable = false
			lbTop.Visible = false
			lbTop.ZIndex = 8
			lbTop.Parent = js

			local tele = Instance.new("TextLabel")
			tele.Name = "TopTelemetry"
			tele.BackgroundTransparency = 1
			tele.Position = UDim2.fromOffset(22, 0)
			tele.Size = UDim2.fromScale(0.55, 1)
			tele.FontFace = UiTheme.FontFaces.Mono
			tele.TextSize = 13
			tele.TextColor3 = CYAN_ZERO
			tele.TextXAlignment = Enum.TextXAlignment.Left
			tele.TextYAlignment = Enum.TextYAlignment.Center
			tele.Text = "0.0 Hz // CONTACT"
			tele.Active = false
			tele.Interactable = false
			tele.ZIndex = 9
			tele.Parent = lbTop

			local recDot = Instance.new("Frame")
			recDot.Name = "TopRecDot"
			recDot.AnchorPoint = Vector2.new(1, 0.5)
			recDot.Position = UDim2.new(1, -54, 0.5, 0)
			recDot.Size = UDim2.fromOffset(7, 7)
			recDot.BackgroundColor3 = DANGER_RED
			recDot.BorderSizePixel = 0
			recDot.Active = false
			recDot.Interactable = false
			recDot.ZIndex = 9
			recDot.Parent = lbTop
			local dotCorner = Instance.new("UICorner")
			dotCorner.CornerRadius = UDim.new(1, 0)
			dotCorner.Parent = recDot

			local recLbl = Instance.new("TextLabel")
			recLbl.Name = "TopRecLabel"
			recLbl.AnchorPoint = Vector2.new(1, 0.5)
			recLbl.Position = UDim2.new(1, -20, 0.5, 0)
			recLbl.Size = UDim2.fromOffset(30, 18)
			recLbl.BackgroundTransparency = 1
			recLbl.FontFace = UiTheme.FontFaces.Mono
			recLbl.TextSize = 12
			recLbl.TextColor3 = BONE_MUTED
			recLbl.TextXAlignment = Enum.TextXAlignment.Right
			recLbl.TextYAlignment = Enum.TextYAlignment.Center
			recLbl.Text = "REC"
			recLbl.Active = false
			recLbl.Interactable = false
			recLbl.ZIndex = 9
			recLbl.Parent = lbTop
		end
		letterboxTop = lbTop
		topTelemetryLabel = lbTop:FindFirstChild("TopTelemetry") :: TextLabel?
		topRecDot = lbTop:FindFirstChild("TopRecDot") :: Frame?
		topRecLabel = lbTop:FindFirstChild("TopRecLabel") :: TextLabel?

		local lbBot = js:FindFirstChild("LetterboxBottom") :: Frame?
		if not lbBot then
			lbBot = Instance.new("Frame")
			lbBot.Name = "LetterboxBottom"
			lbBot.AnchorPoint = Vector2.new(0, 1)
			lbBot.Position = UDim2.fromScale(0, 1)
			lbBot.Size = UDim2.fromScale(1, 0.075)
			lbBot.BackgroundColor3 = INK_BLACK
			lbBot.BackgroundTransparency = 1
			lbBot.BorderSizePixel = 0
			lbBot.Active = false
			lbBot.Interactable = false
			lbBot.Visible = false
			lbBot.ZIndex = 8
			lbBot.Parent = js
		end
		letterboxBottom = lbBot

		-- Build-beat 0.0 Hz cyan resonance hairline cue (ZIndex 8)
		local bWave = js:FindFirstChild("BuildWaveLine") :: Frame?
		if not bWave then
			bWave = Instance.new("Frame")
			bWave.Name = "BuildWaveLine"
			bWave.AnchorPoint = Vector2.new(0.5, 0.5)
			bWave.Position = UDim2.fromScale(0.5, 0.86)
			bWave.Size = UDim2.new(0.32, 0, 0, 2)
			bWave.BackgroundColor3 = CYAN_ZERO
			bWave.BackgroundTransparency = 1
			bWave.BorderSizePixel = 0
			bWave.Active = false
			bWave.Interactable = false
			bWave.Visible = false
			bWave.ZIndex = 8
			bWave.Parent = js
		end
		buildWaveLine = bWave

		-- Subtle edge-biased 1-2px analog tape tracking hairlines (NEVER thick bars over the face; ZIndex 9)
		local staticHost = js:FindFirstChild("StaticNoiseLayer") :: Frame?
		if not staticHost then
			staticHost = Instance.new("Frame")
			staticHost.Name = "StaticNoiseLayer"
			staticHost.Size = UDim2.fromScale(1, 1)
			staticHost.BackgroundTransparency = 1
			staticHost.BorderSizePixel = 0
			staticHost.Active = false
			staticHost.Interactable = false
			staticHost.Visible = false
			staticHost.ZIndex = 9
			staticHost.Parent = js
		end
		staticHostFrame = staticHost
		table.clear(staticBars)
		for i = 1, 6 do
			local bar = staticHost:FindFirstChild("StaticBar_" .. i) :: Frame?
			if not bar then
				bar = Instance.new("Frame")
				bar.Name = "StaticBar_" .. i
				bar.Size = UDim2.new(1, 0, 0, if i % 2 == 0 then 2 else 1)
				bar.Position = UDim2.fromScale(0, if i <= 3 then (0.08 + i * 0.04) else (0.76 + (i - 3) * 0.04))
				bar.BackgroundColor3 = if i % 3 == 0 then BONE_WHITE else INK_BLACK
				bar.BackgroundTransparency = 0.70
				bar.BorderSizePixel = 0
				bar.Active = false
				bar.Interactable = false
				bar.ZIndex = 9
				bar.Parent = staticHost
			end
			table.insert(staticBars, bar)
		end
		-- Hide any legacy StaticBar_7..10 if they existed from an older session
		for i = 7, 10 do
			local oldBar = staticHost:FindFirstChild("StaticBar_" .. i)
			if oldBar and oldBar:IsA("GuiObject") then
				oldBar.Visible = false
			end
		end

		-- DESIGN.md Aftermath Stamp: slanted ink bar + bone stencil title + dying 0.0 Hz cyan waveform (ZIndex 10)
		local stamp = js:FindFirstChild("AftermathStamp") :: Frame?
		if not stamp then
			stamp = Instance.new("Frame")
			stamp.Name = "AftermathStamp"
			stamp.AnchorPoint = Vector2.new(0.5, 0.5)
			stamp.Position = UDim2.fromScale(0.5, 0.54)
			stamp.Size = UDim2.new(0.76, 0, 0, 150)
			stamp.BackgroundTransparency = 1
			stamp.BorderSizePixel = 0
			stamp.Active = false
			stamp.Interactable = false
			stamp.Visible = false
			stamp.ZIndex = 10
			stamp.Parent = js

			local sizeCon = Instance.new("UISizeConstraint")
			sizeCon.MaxSize = Vector2.new(640, 180)
			sizeCon.MinSize = Vector2.new(280, 120)
			sizeCon.Parent = stamp

			-- Slanted dark tape bar (DESIGN.md motif #3: 2-4 deg slight rotation)
			local bar = Instance.new("Frame")
			bar.Name = "SlantedInkBar"
			bar.AnchorPoint = Vector2.new(0.5, 0)
			bar.Position = UDim2.new(0.5, 0, 0, 6)
			bar.Size = UDim2.new(1, 0, 0, 62)
			bar.BackgroundColor3 = INK_BLACK
			bar.BackgroundTransparency = 0.16
			bar.BorderSizePixel = 0
			bar.Rotation = -1.8
			bar.Active = false
			bar.Interactable = false
			bar.ZIndex = 10
			bar.Parent = stamp

			local barStroke = Instance.new("UIStroke")
			barStroke.Name = "BarStroke"
			barStroke.Color = BONE_WHITE
			barStroke.Thickness = 1
			barStroke.Transparency = 0.72
			barStroke.Parent = bar

			local rule = Instance.new("Frame")
			rule.Name = "AccentRule"
			rule.Position = UDim2.fromOffset(0, 0)
			rule.Size = UDim2.new(1, 0, 0, 2)
			rule.BackgroundColor3 = DANGER_RED
			rule.BackgroundTransparency = 0.15
			rule.BorderSizePixel = 0
			rule.Active = false
			rule.Interactable = false
			rule.ZIndex = 11
			rule.Parent = bar

			local titleLbl = Instance.new("TextLabel")
			titleLbl.Name = "TitleLabel"
			titleLbl.BackgroundTransparency = 1
			titleLbl.Position = UDim2.fromOffset(16, 4)
			titleLbl.Size = UDim2.new(1, -32, 1, -8)
			titleLbl.FontFace = UiTheme.FontFaces.Title
			titleLbl.TextSize = 36
			titleLbl.TextScaled = true
			titleLbl.TextColor3 = BONE_WHITE
			titleLbl.TextStrokeColor3 = INK_BLACK
			titleLbl.TextStrokeTransparency = 0.35
			titleLbl.TextXAlignment = Enum.TextXAlignment.Center
			titleLbl.TextYAlignment = Enum.TextYAlignment.Center
			titleLbl.Text = "CAPTURED BY THE ECHO"
			titleLbl.Active = false
			titleLbl.Interactable = false
			titleLbl.ZIndex = 12
			titleLbl.Parent = bar

			local titleCon = Instance.new("UITextSizeConstraint")
			titleCon.MinTextSize = 20
			titleCon.MaxTextSize = 40
			titleCon.Parent = titleLbl

			-- DESIGN.md motif #2: thin cyan 0.0 Hz resonance waveform trace
			local waveRow = Instance.new("Frame")
			waveRow.Name = "WaveformRow"
			waveRow.AnchorPoint = Vector2.new(0.5, 0)
			waveRow.Position = UDim2.new(0.5, 0, 0, 82)
			waveRow.Size = UDim2.fromOffset(228, 28)
			waveRow.BackgroundTransparency = 1
			waveRow.BorderSizePixel = 0
			waveRow.Active = false
			waveRow.Interactable = false
			waveRow.ZIndex = 11
			waveRow.Parent = stamp

			local baseline = Instance.new("Frame")
			baseline.Name = "ZeroBaseline"
			baseline.AnchorPoint = Vector2.new(0.5, 0.5)
			baseline.Position = UDim2.fromScale(0.5, 0.5)
			baseline.Size = UDim2.new(1, 0, 0, 1)
			baseline.BackgroundColor3 = CYAN_ZERO
			baseline.BackgroundTransparency = 0.55
			baseline.BorderSizePixel = 0
			baseline.Active = false
			baseline.Interactable = false
			baseline.ZIndex = 11
			baseline.Parent = waveRow

			for idx, h in ipairs(WAVEFORM_SPIKE_HEIGHTS) do
				local seg = Instance.new("Frame")
				seg.Name = "WaveSeg_" .. idx
				seg.AnchorPoint = Vector2.new(0.5, 0.5)
				seg.Position = UDim2.fromScale((idx - 0.5) / #WAVEFORM_SPIKE_HEIGHTS, 0.5)
				seg.Size = UDim2.fromOffset(3, h)
				seg.BackgroundColor3 = CYAN_ZERO
				seg.BackgroundTransparency = 0.12
				seg.BorderSizePixel = 0
				seg.Active = false
				seg.Interactable = false
				seg.ZIndex = 12
				seg.Parent = waveRow
			end

			local subLbl = Instance.new("TextLabel")
			subLbl.Name = "SubReadout"
			subLbl.AnchorPoint = Vector2.new(0.5, 0)
			subLbl.Position = UDim2.new(0.5, 0, 0, 116)
			subLbl.Size = UDim2.new(1, 0, 0, 22)
			subLbl.BackgroundTransparency = 1
			subLbl.FontFace = UiTheme.FontFaces.Mono
			subLbl.TextSize = 14
			subLbl.TextColor3 = BONE_MUTED
			subLbl.TextXAlignment = Enum.TextXAlignment.Center
			subLbl.TextYAlignment = Enum.TextYAlignment.Center
			subLbl.Text = "0.0 Hz  |  CARRIER LOST"
			subLbl.Active = false
			subLbl.Interactable = false
			subLbl.ZIndex = 12
			subLbl.Parent = stamp
		end
		aftermathStamp = stamp
		aftermathBar = stamp:FindFirstChild("SlantedInkBar") :: Frame?
		aftermathBarStroke = if aftermathBar then aftermathBar:FindFirstChild("BarStroke") :: UIStroke? else nil
		aftermathAccentRule = if aftermathBar then aftermathBar:FindFirstChild("AccentRule") :: Frame? else nil
		aftermathTitleLabel = if aftermathBar then aftermathBar:FindFirstChild("TitleLabel") :: TextLabel? else nil
		aftermathSubLabel = stamp:FindFirstChild("SubReadout") :: TextLabel?
		table.clear(waveformBars)
		local waveRowRef = stamp:FindFirstChild("WaveformRow")
		waveformBaseline = if waveRowRef then waveRowRef:FindFirstChild("ZeroBaseline") :: Frame? else nil
		if waveRowRef then
			for idx = 1, #WAVEFORM_SPIKE_HEIGHTS do
				local seg = waveRowRef:FindFirstChild("WaveSeg_" .. idx)
				if seg and seg:IsA("Frame") then
					table.insert(waveformBars, seg)
				end
			end
		end

		-- Single-beat hit flash frame (disabled under Reduce Flashing; ZIndex 13)
		local flash = js:FindFirstChild("ImpactFlashFrame") :: Frame?
		if not flash then
			flash = Instance.new("Frame")
			flash.Name = "ImpactFlashFrame"
			flash.Size = UDim2.fromScale(1, 1)
			flash.BackgroundColor3 = DANGER_RED
			flash.BackgroundTransparency = 1
			flash.BorderSizePixel = 0
			flash.Active = false
			flash.Interactable = false
			flash.Visible = false
			flash.ZIndex = 13
			flash.Parent = js
		else
			flash.ZIndex = 13
		end
		impactFlash = flash

		-- Hide legacy FlipbookFrame / FlipbookVignette if left over from an earlier session
		local legacyFb = js:FindFirstChild("FlipbookFrame")
		if legacyFb and legacyFb:IsA("GuiObject") then
			legacyFb.Visible = false
		end
		local legacyFbVig = js:FindFirstChild("FlipbookVignette")
		if legacyFbVig and legacyFbVig:IsA("GuiObject") then
			legacyFbVig.Visible = false
		end
	end

	-- LockerPeek diegetic eyes peering through locker slats
	local vents = fxGui:FindFirstChild("LockerVentsOverlay") :: Frame?
	if vents then
		local eyes = vents:FindFirstChild("LockerEyes") :: Frame?
		if not eyes then
			eyes = Instance.new("Frame")
			eyes.Name = "LockerEyes"
			eyes.AnchorPoint = Vector2.new(0.5, 0.5)
			eyes.Position = UDim2.fromScale(0.5, 0.48)
			eyes.Size = UDim2.fromOffset(196, 34)
			eyes.BackgroundTransparency = 1
			eyes.Active = false
			eyes.Interactable = false
			eyes.Visible = false
			eyes.ZIndex = 12
			eyes.Parent = vents

			for _, xPos in ipairs({ 0.24, 0.76 }) do
				local eye = Instance.new("Frame")
				eye.Name = if xPos < 0.5 then "EyeL" else "EyeR"
				eye.AnchorPoint = Vector2.new(0.5, 0.5)
				eye.Position = UDim2.fromScale(xPos, 0.5)
				eye.Size = UDim2.fromOffset(28, 7)
				eye.BackgroundColor3 = CYAN_ZERO:Lerp(BONE_WHITE, 0.58)
				eye.BackgroundTransparency = 1
				eye.BorderSizePixel = 0
				eye.Active = false
				eye.Interactable = false
				eye.ZIndex = 13
				eye.Parent = eyes

				local c = Instance.new("UICorner")
				c.CornerRadius = UDim.new(1, 0)
				c.Parent = eye

				local pupil = Instance.new("Frame")
				pupil.Name = "Pinpoint"
				pupil.AnchorPoint = Vector2.new(0.5, 0.5)
				pupil.Position = UDim2.fromScale(0.5, 0.5)
				pupil.Size = UDim2.fromOffset(8, 3)
				pupil.BackgroundColor3 = BONE_WHITE
				pupil.BackgroundTransparency = 1
				pupil.BorderSizePixel = 0
				pupil.Active = false
				pupil.Interactable = false
				pupil.ZIndex = 14
				pupil.Parent = eye
				local pc = Instance.new("UICorner")
				pc.CornerRadius = UDim.new(1, 0)
				pc.Parent = pupil
			end
		end
		lockerEyesFrame = eyes
	end
end

local function resetOverlayImmediate()
	cancelTweens(activeOverlayTweens)
	if not fxGui then return end
	local js = fxGui:FindFirstChild("JumpscareOverlay") :: Frame?
	if not js then return end

	js.Visible = false
	js.BackgroundColor3 = INK_BLACK
	js.BackgroundTransparency = 1

	local sImg = js:FindFirstChild("ScareImage") :: ImageLabel?
	if sImg then
		sImg.Visible = false
		sImg.ImageTransparency = 1
		sImg.ImageColor3 = Color3.new(1, 1, 1)
		sImg.Position = UDim2.fromScale(0.5, 0.5)
	end
	local sTxt = js:FindFirstChild("ScareText") :: TextLabel?
	if sTxt then
		sTxt.Visible = false
	end
	if peakScale then
		peakScale.Scale = 1
	end
	if chromCyan then
		chromCyan.Visible = false
		chromCyan.ImageTransparency = 1
	end
	if chromRed then
		chromRed.Visible = false
		chromRed.ImageTransparency = 1
	end
	if collapseVignette then
		collapseVignette.Visible = false
		collapseVignette.ImageTransparency = 1
	end
	for _, e in ipairs(inkEdges) do
		e.Visible = false
		e.BackgroundTransparency = 1
	end
	for _, e in ipairs(dangerEdges) do
		e.Visible = false
		e.BackgroundTransparency = 1
	end
	if aftermathSurface then
		aftermathSurface.Visible = false
		aftermathSurface.BackgroundTransparency = 1
	end
	if aftermathGhost then
		aftermathGhost.ImageTransparency = 1
	end
	if aftermathGrunge then
		aftermathGrunge.ImageTransparency = 1
	end
	if aftermathScratches then
		aftermathScratches.ImageTransparency = 1
	end
	if analogScanlines then
		analogScanlines.Visible = false
		analogScanlines.ImageTransparency = 0.92
	end
	if letterboxTop then
		letterboxTop.Visible = false
		letterboxTop.BackgroundTransparency = 1
	end
	if letterboxBottom then
		letterboxBottom.Visible = false
		letterboxBottom.BackgroundTransparency = 1
	end
	if buildWaveLine then
		buildWaveLine.Visible = false
		buildWaveLine.BackgroundTransparency = 1
	end
	if staticHostFrame then
		staticHostFrame.Visible = false
	end
	if aftermathStamp then
		aftermathStamp.Visible = false
	end
	if impactFlash then
		impactFlash.Visible = false
		impactFlash.BackgroundTransparency = 1
	end
end

-- Keeps all 5 scare stills + 4 UI grunge/vignette textures GPU-resident so frame 1 never renders blank
local function preloadScareAssetsAsync()
	if warmCacheBuilt or not fxGui then return end
	warmCacheBuilt = true

	local existing = fxGui:FindFirstChild("RZ_ScareWarmCache")
	if existing then
		existing:Destroy()
	end
	table.clear(warmCacheLabels)

	local warm = Instance.new("Frame")
	warm.Name = "RZ_ScareWarmCache"
	warm.BackgroundTransparency = 1
	warm.BorderSizePixel = 0
	warm.Size = UDim2.fromOffset(2, 2)
	warm.Position = UDim2.new(1, -2, 1, -2)
	warm.Active = false
	warm.Interactable = false
	warm.ZIndex = 0
	warm.Parent = fxGui

	local ids: { string } = {}
	for _, key in ipairs({ "ScareEcho01", "ScareEcho02", "ScareEcho03", "ScareEcho04", "ScareMimic01" }) do
		local id = Config.ImageAssets[key]
		if typeof(id) == "string" and id ~= "" then
			table.insert(ids, id)
		end
	end
	for _, texId in ipairs({
		UiTheme.Textures.Vignette,
		UiTheme.Textures.GrungePanel,
		UiTheme.Textures.Scratches,
		UiTheme.Textures.Scanlines,
	}) do
		if typeof(texId) == "string" and texId ~= "" then
			table.insert(ids, texId)
		end
	end

	local toLoad: { Instance } = {}
	for i, id in ipairs(ids) do
		local il = Instance.new("ImageLabel")
		il.Name = "Warm_" .. i
		il.BackgroundTransparency = 1
		il.BorderSizePixel = 0
		il.Size = UDim2.fromOffset(2, 2)
		il.ImageTransparency = 0.99
		il.Image = id
		il.Active = false
		il.Interactable = false
		il.Parent = warm
		table.insert(toLoad, il)
		table.insert(warmCacheLabels, il)
	end

	task.spawn(function()
		pcall(function()
			ContentProvider:PreloadAsync(toLoad)
		end)
	end)
end

local function waitWarmCacheReady(maxWait: number)
	local t0 = os.clock()
	while os.clock() - t0 < maxWait do
		local allLoaded = true
		for _, il in ipairs(warmCacheLabels) do
			if not il.IsLoaded then
				allLoaded = false
				break
			end
		end
		if allLoaded then return end
		task.wait()
	end
end

-- Post-scare tinnitus ear-ringing + pounding heartbeat tail + Fear spike
local function playAftershockTail(fearDelta: number, withTinnitus: boolean?)
	if onFearSpikeCb then
		onFearSpikeCb(fearDelta)
	end
	local reduced = isReduced()
	task.delay(0.38, function()
		AudioController.PlayOneShot("Heartbeat", 1.24, if reduced then 0.50 else 0.74)
		AudioController.PlayOneShot("HeavyBreathing", 1.06, if reduced then 0.40 else 0.60)
		if withTinnitus ~= false then
			AudioController.PlayKey("TinnitusRingTail", 1.0, if reduced then 0.30 else 0.52)
		end
	end)
end

-- Subtle edge-only static tracking hairlines (never obscures the center subject)
local function pulseEdgeTrackingLines(visible: boolean, alphaMin: number, alphaMax: number)
	if not staticHostFrame then return end
	if not visible or isReduced() then
		staticHostFrame.Visible = false
		return
	end
	staticHostFrame.Visible = true
	for i, bar in ipairs(staticBars) do
		local bandY = if i <= 3
			then (0.08 + math.random() * 0.14)
			else (0.78 + math.random() * 0.14)
		bar.Visible = true
		bar.Position = UDim2.fromScale(0, bandY)
		bar.Size = UDim2.new(1, 0, 0, if i % 2 == 0 then 2 else 1)
		bar.BackgroundColor3 = if i % 3 == 0 then BONE_WHITE else INK_BLACK
		bar.BackgroundTransparency = alphaMin + math.random() * math.max(0.01, alphaMax - alphaMin)
	end
end

-- === Core 4-Stage Encounter Director (Build -> Hard Hit -> Composed Peak -> DESIGN.md Aftermath) ===
local function playEncounterSequence(spec: EncounterSpec)
	if not fxGui then return end
	ensureOverlayLayers()
	local js = fxGui:FindFirstChild("JumpscareOverlay") :: Frame?
	if not js then return end
	local sImg = js:FindFirstChild("ScareImage") :: ImageLabel?
	local sTxt = js:FindFirstChild("ScareText") :: TextLabel?

	scareToken += 1
	local tok = scareToken
	local reduced = isReduced()

	clearCaptureFace()
	resetOverlayImmediate()

	local cleanTitle = sanitizeText(spec.aftermathTitle)
	local cleanSub = sanitizeText(spec.aftermathSub)
	local cleanTele = sanitizeText(spec.telemetryTag)

	if sTxt then
		sTxt.Text = cleanTitle
		sTxt.Visible = false
	end
	if topTelemetryLabel then
		topTelemetryLabel.Text = cleanTele
	end

	task.spawn(function()
		waitWarmCacheReady(0.10)
		if scareToken ~= tok then return end

		-- =====================================================================
		-- STAGE 1: BUILD BEAT (One beat of wrongness: audio vacuum + light die + world collapse)
		-- =====================================================================
		js.Visible = true
		js.BackgroundColor3 = INK_BLACK
		js.BackgroundTransparency = 1

		applyWorldCollapse(
			spec.worldSat,
			spec.worldBright,
			spec.worldContrast,
			spec.worldTint,
			if reduced then 2 else 6,
			math.max(0.14, spec.buildSec * 0.85)
		)

		if spec.killLocalLights then
			killNearbyLightsTemporarily(44, spec.buildSec + spec.lungeSec + spec.peakHoldSec + 0.35, tok)
		end

		if collapseVignette then
			collapseVignette.Visible = true
			collapseVignette.ImageTransparency = 1
			playTrackedTween(
				activeOverlayTweens,
				collapseVignette,
				TweenInfo.new(math.max(0.12, spec.buildSec * 0.85), Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ ImageTransparency = if reduced then 0.38 else 0.16 }
			)
		end
		for _, edge in ipairs(inkEdges) do
			edge.Visible = true
			edge.BackgroundTransparency = 1
			playTrackedTween(
				activeOverlayTweens,
				edge,
				TweenInfo.new(math.max(0.12, spec.buildSec * 0.85), Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ BackgroundTransparency = if reduced then 0.50 else 0.24 }
			)
		end

		-- Brief 0.0 Hz cyan resonance spike line at lower screen during build (skipped under Reduce Flashing)
		if buildWaveLine and not reduced then
			buildWaveLine.Visible = true
			buildWaveLine.Size = UDim2.new(0.08, 0, 0, 2)
			buildWaveLine.BackgroundTransparency = 0.20
			playTrackedTween(
				activeOverlayTweens,
				buildWaveLine,
				TweenInfo.new(math.max(0.12, spec.buildSec * 0.75), Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ Size = UDim2.new(0.46, 0, 0, 1), BackgroundTransparency = 0.82 }
			)
		end

		-- Optional build-beat silhouette (e.g. Mimic standing motionless in the hallway before the lunge)
		if spec.buildStill and spec.buildStill ~= "" and sImg then
			sImg.Image = spec.buildStill
			sImg.ImageColor3 = Color3.fromRGB(214, 224, 228)
			sImg.Position = UDim2.fromScale(0.5, 0.5)
			sImg.ImageTransparency = 1
			sImg.Visible = true
			if peakScale then
				peakScale.Scale = 1.0
			end
			playTrackedTween(
				activeOverlayTweens,
				js,
				TweenInfo.new(math.max(0.10, spec.buildSec * 0.6), Enum.EasingStyle.Sine, Enum.EasingDirection.Out),
				{ BackgroundTransparency = 0.15 }
			)
			playTrackedTween(
				activeOverlayTweens,
				sImg,
				TweenInfo.new(math.max(0.10, spec.buildSec * 0.65), Enum.EasingStyle.Sine, Enum.EasingDirection.Out),
				{ ImageTransparency = if reduced then 0.22 else 0.10 }
			)
		end

		if spec.buildSec > 0 then
			task.wait(spec.buildSec)
		end
		if scareToken ~= tok then return end

		if buildWaveLine then
			buildWaveLine.Visible = false
		end

		-- =====================================================================
		-- STAGE 2: HARD HIT (Ink cut -> audio slam -> brief impact beat / lunge lead-in)
		-- =====================================================================
		-- 1-frame ink-black vacuum snap right before the creature fills the frame (normal mode only)
		if not reduced then
			js.BackgroundColor3 = INK_BLACK
			js.BackgroundTransparency = 0
			if sImg then
				sImg.Visible = false
			end
			task.wait(0.035)
			if scareToken ~= tok then return end
		end

		if spec.onHitAudio then
			spec.onHitAudio()
		end
		if spec.onHit3D then
			spec.onHit3D()
		end

		-- Cinema letterbox bars lock in to frame the peak composition & mask HUD edges
		if spec.useLetterbox then
			if letterboxTop then
				letterboxTop.Visible = true
				letterboxTop.BackgroundTransparency = if reduced then 0.25 else 0.04
			end
			if letterboxBottom then
				letterboxBottom.Visible = true
				letterboxBottom.BackgroundTransparency = if reduced then 0.25 else 0.04
			end
			if topTelemetryLabel then
				topTelemetryLabel.TextTransparency = 0.15
			end
			if topRecDot then
				topRecDot.BackgroundColor3 = if spec.useDangerAccent then DANGER_RED else CYAN_ZERO
				topRecDot.BackgroundTransparency = 0.10
			end
			if topRecLabel then
				topRecLabel.TextTransparency = 0.22
			end
		end

		if analogScanlines then
			analogScanlines.Visible = true
			analogScanlines.ImageTransparency = if reduced then 0.95 else 0.91
		end

		-- Deep collapsing ink vignette & optional danger-red perimeter glow
		if collapseVignette then
			collapseVignette.Visible = true
			collapseVignette.ImageTransparency = if reduced then 0.24 else 0.08
		end
		for _, edge in ipairs(inkEdges) do
			edge.Visible = true
			edge.BackgroundTransparency = if reduced then 0.32 else 0.14
		end
		for _, dEdge in ipairs(dangerEdges) do
			if spec.useDangerAccent then
				dEdge.Visible = true
				dEdge.BackgroundTransparency = if reduced then 0.68 else 0.42
			else
				dEdge.Visible = false
			end
		end

		-- Brief 1-beat impact accent (replaced by smooth dark fade-in when Reduce Flashing is ON)
		if not reduced and impactFlash then
			impactFlash.Visible = true
			impactFlash.BackgroundColor3 = if spec.useDangerAccent then DANGER_RED else BONE_WHITE
			impactFlash.BackgroundTransparency = if spec.useDangerAccent then 0.54 else 0.68
			task.delay(0.045, function()
				if scareToken == tok and impactFlash then
					impactFlash.Visible = false
					impactFlash.BackgroundTransparency = 1
				end
			end)
		elseif impactFlash then
			impactFlash.Visible = false
		end

		-- Optional fast lunge lead-in frame (e.g. ScareEcho02 tearing out of darkness into ScareEcho04 close-up)
		if spec.lungeStill and spec.lungeStill ~= "" and spec.lungeSec > 0 and sImg and not reduced then
			js.BackgroundColor3 = INK_BLACK
			js.BackgroundTransparency = 0
			sImg.Image = spec.lungeStill
			sImg.ImageColor3 = spec.peakTint or Color3.new(1, 1, 1)
			sImg.Position = UDim2.fromScale(0.5, 0.5)
			sImg.ImageTransparency = 0
			sImg.Visible = true
			if peakScale then
				peakScale.Scale = 1.0
			end

			-- Single crisp 0.05s chromatic tear on exact hit frame only
			if chromCyan and chromRed then
				chromCyan.Image = spec.lungeStill
				chromCyan.Position = UDim2.new(0.5, -10, 0.5, 2)
				chromCyan.ImageTransparency = 0.55
				chromCyan.Visible = true

				chromRed.Image = spec.lungeStill
				chromRed.Position = UDim2.new(0.5, 10, 0.5, -2)
				chromRed.ImageTransparency = 0.52
				chromRed.Visible = true
			end
			pulseEdgeTrackingLines(true, 0.58, 0.80)

			task.wait(spec.lungeSec)
			if scareToken ~= tok then return end
		end

		-- =====================================================================
		-- STAGE 3: COMPOSED PEAK FRAME (Razor-sharp, unobstructed, steady readable hold)
		-- =====================================================================
		-- Clear chromatic ghosts & tracking bars so the peak frame is 100% crisp and readable
		if chromCyan then
			chromCyan.Visible = false
		end
		if chromRed then
			chromRed.Visible = false
		end
		pulseEdgeTrackingLines(false, 0.8, 0.9)

		js.BackgroundColor3 = INK_BLACK
		if sImg then
			sImg.Image = spec.peakStill
			sImg.ImageColor3 = spec.peakTint or Color3.new(1, 1, 1)
			sImg.Position = UDim2.fromScale(0.5, 0.5)
			sImg.Visible = true

			if reduced then
				-- Reduce Flashing: fast, calm dark fade-in instead of hard cut/flash
				js.BackgroundTransparency = 0.55
				sImg.ImageTransparency = 1
				if peakScale then
					peakScale.Scale = 1.0
				end
				playTrackedTween(
					activeOverlayTweens,
					js,
					TweenInfo.new(0.14, Enum.EasingStyle.Sine, Enum.EasingDirection.Out),
					{ BackgroundTransparency = 0.05 }
				)
				playTrackedTween(
					activeOverlayTweens,
					sImg,
					TweenInfo.new(0.14, Enum.EasingStyle.Sine, Enum.EasingDirection.Out),
					{ ImageTransparency = 0.08 }
				)
			else
				js.BackgroundTransparency = 0
				sImg.ImageTransparency = 0
				-- Subtle UI-only slow zoom creep (zero camera motion!) gives menacing weight to the hold
				if peakScale then
					peakScale.Scale = 1.01
					playTrackedTween(
						activeOverlayTweens,
						peakScale,
						TweenInfo.new(spec.peakHoldSec, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
						{ Scale = 1.07 }
					)
				end
				-- Single 0.05s chromatic impact snap when there was no separate lunge frame
				if (not spec.lungeStill or spec.lungeSec <= 0) and chromCyan and chromRed then
					chromCyan.Image = spec.peakStill
					chromCyan.Position = UDim2.new(0.5, -8, 0.5, 1)
					chromCyan.ImageTransparency = 0.62
					chromCyan.Visible = true
					chromRed.Image = spec.peakStill
					chromRed.Position = UDim2.new(0.5, 8, 0.5, -1)
					chromRed.ImageTransparency = 0.58
					chromRed.Visible = true
					task.delay(0.055, function()
						if scareToken == tok then
							if chromCyan then
								chromCyan.Visible = false
							end
							if chromRed then
								chromRed.Visible = false
							end
						end
					end)
				end
			end
		end

		playAftershockTail(spec.fearDelta, spec.withTinnitus)

		task.wait(spec.peakHoldSec)
		if scareToken ~= tok then return end

		-- Clean up 3D close-up model before aftermath bleed
		clearCaptureFace()

		-- =====================================================================
		-- STAGE 4: AFTERMATH FRAME (DESIGN.md ink/grunge bleed + slanted stamp + 0.0 Hz flatline)
		-- =====================================================================
		local accentCol = if spec.useDangerAccent then DANGER_RED else BONE_WHITE

		if aftermathSurface then
			aftermathSurface.Visible = true
			aftermathSurface.BackgroundColor3 = INK_BLACK
			aftermathSurface.BackgroundTransparency = if reduced then 0.35 else 0.06
			if not reduced then
				-- Crisp ink-bleed slam
				aftermathSurface.BackgroundTransparency = 0.45
				playTrackedTween(
					activeOverlayTweens,
					aftermathSurface,
					TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
					{ BackgroundTransparency = 0.06 }
				)
			else
				playTrackedTween(
					activeOverlayTweens,
					aftermathSurface,
					TweenInfo.new(0.18, Enum.EasingStyle.Sine, Enum.EasingDirection.Out),
					{ BackgroundTransparency = 0.12 }
				)
			end
		end

		-- Ghosted retinal-burn afterimage of the creature beneath the ink/grunge texture
		if aftermathGhost then
			aftermathGhost.Image = spec.peakStill
			aftermathGhost.ImageColor3 = if spec.useDangerAccent
				then DANGER_RED:Lerp(BONE_MUTED, 0.55)
				else BONE_MUTED
			aftermathGhost.ImageTransparency = if reduced then 0.90 else 0.85
		end
		if aftermathGrunge then
			aftermathGrunge.ImageTransparency = 0.82
		end
		if aftermathScratches then
			aftermathScratches.ImageTransparency = 0.84
		end
		if sImg then
			playTrackedTween(
				activeOverlayTweens,
				sImg,
				TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ ImageTransparency = 1 }
			)
		end

		-- Soften danger-red perimeter bleed into a bruised aftermath stain
		for _, dEdge in ipairs(dangerEdges) do
			if spec.useDangerAccent then
				dEdge.Visible = true
				playTrackedTween(
					activeOverlayTweens,
					dEdge,
					TweenInfo.new(0.18, Enum.EasingStyle.Sine, Enum.EasingDirection.Out),
					{ BackgroundTransparency = if reduced then 0.72 else 0.48 }
				)
			end
		end

		-- Subtle edge tracking hairlines during aftermath (normal mode only)
		pulseEdgeTrackingLines(true, 0.72, 0.88)

		-- Reveal DESIGN.md slanted tape stamp + 0.0 Hz resonance waveform
		if aftermathStamp then
			aftermathStamp.Visible = true
		end
		if aftermathAccentRule then
			aftermathAccentRule.BackgroundColor3 = accentCol
			aftermathAccentRule.BackgroundTransparency = 0.10
		end
		if aftermathBar then
			aftermathBar.BackgroundTransparency = 0.14
		end
		if aftermathBarStroke then
			aftermathBarStroke.Color = accentCol
			aftermathBarStroke.Transparency = 0.55
		end
		if waveformBaseline then
			waveformBaseline.BackgroundColor3 = CYAN_ZERO
			waveformBaseline.BackgroundTransparency = 0.55
		end
		if aftermathTitleLabel then
			aftermathTitleLabel.Text = string.upper(cleanTitle)
			aftermathTitleLabel.TextColor3 = BONE_WHITE
			aftermathTitleLabel.TextTransparency = 0
		end
		if aftermathSubLabel then
			aftermathSubLabel.Text = cleanSub
			aftermathSubLabel.TextColor3 = BONE_MUTED
			aftermathSubLabel.TextTransparency = 0.08
		end

		-- Animate cyan resonance waveform spiking then collapsing to 0.0 Hz flatline
		for idx, seg in ipairs(waveformBars) do
			local targetH = WAVEFORM_SPIKE_HEIGHTS[idx] or 2
			seg.BackgroundColor3 = CYAN_ZERO
			seg.BackgroundTransparency = 0.10
			seg.Size = UDim2.fromOffset(3, targetH)
			if not reduced and targetH > 2 then
				playTrackedTween(
					activeOverlayTweens,
					seg,
					TweenInfo.new(math.max(0.22, spec.aftermathSec * 0.75), Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
					{ Size = UDim2.fromOffset(3, 2) }
				)
			end
		end

		task.wait(spec.aftermathSec)
		if scareToken ~= tok then return end

		-- Optional TransitionVeil bridge for EchoCapture respawn / spectator handoff
		if spec.withTransitionVeil and fxGui then
			local veil = fxGui:FindFirstChild("TransitionVeil") :: Frame?
			if veil then
				veil.Visible = true
				veil.BackgroundColor3 = INK_BLACK
				veil.BackgroundTransparency = 1
				TweenService:Create(veil, TweenInfo.new(0.18, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
					BackgroundTransparency = 0,
				}):Play()
				task.delay(0.36, function()
					local fadeOut = TweenService:Create(veil, TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
						BackgroundTransparency = 1,
					})
					fadeOut:Play()
					fadeOut.Completed:Once(function()
						if veil.BackgroundTransparency >= 0.98 then
							veil.Visible = false
						end
					end)
				end)
			end
		end

		-- =====================================================================
		-- RELEASE: Smooth fade back to bruised, recovering 3D facility
		-- =====================================================================
		pulseEdgeTrackingLines(false, 0.9, 1)
		local relTi = TweenInfo.new(spec.releaseSec, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)

		if aftermathSurface then
			playTrackedTween(activeOverlayTweens, aftermathSurface, relTi, { BackgroundTransparency = 1 })
		end
		if aftermathGhost then
			playTrackedTween(activeOverlayTweens, aftermathGhost, relTi, { ImageTransparency = 1 })
		end
		if aftermathGrunge then
			playTrackedTween(activeOverlayTweens, aftermathGrunge, relTi, { ImageTransparency = 1 })
		end
		if aftermathScratches then
			playTrackedTween(activeOverlayTweens, aftermathScratches, relTi, { ImageTransparency = 1 })
		end
		if aftermathTitleLabel then
			playTrackedTween(activeOverlayTweens, aftermathTitleLabel, relTi, { TextTransparency = 1 })
		end
		if aftermathSubLabel then
			playTrackedTween(activeOverlayTweens, aftermathSubLabel, relTi, { TextTransparency = 1 })
		end
		if aftermathBar then
			playTrackedTween(activeOverlayTweens, aftermathBar, relTi, { BackgroundTransparency = 1 })
		end
		if aftermathBarStroke then
			playTrackedTween(activeOverlayTweens, aftermathBarStroke, relTi, { Transparency = 1 })
		end
		if aftermathAccentRule then
			playTrackedTween(activeOverlayTweens, aftermathAccentRule, relTi, { BackgroundTransparency = 1 })
		end
		if waveformBaseline then
			playTrackedTween(activeOverlayTweens, waveformBaseline, relTi, { BackgroundTransparency = 1 })
		end
		for _, seg in ipairs(waveformBars) do
			playTrackedTween(activeOverlayTweens, seg, relTi, { BackgroundTransparency = 1 })
		end
		if collapseVignette then
			playTrackedTween(activeOverlayTweens, collapseVignette, relTi, { ImageTransparency = 1 })
		end
		for _, edge in ipairs(inkEdges) do
			playTrackedTween(activeOverlayTweens, edge, relTi, { BackgroundTransparency = 1 })
		end
		for _, dEdge in ipairs(dangerEdges) do
			playTrackedTween(activeOverlayTweens, dEdge, relTi, { BackgroundTransparency = 1 })
		end
		if letterboxTop then
			playTrackedTween(activeOverlayTweens, letterboxTop, relTi, { BackgroundTransparency = 1 })
		end
		if letterboxBottom then
			playTrackedTween(activeOverlayTweens, letterboxBottom, relTi, { BackgroundTransparency = 1 })
		end
		if topTelemetryLabel then
			playTrackedTween(activeOverlayTweens, topTelemetryLabel, relTi, { TextTransparency = 1 })
		end
		if topRecDot then
			playTrackedTween(activeOverlayTweens, topRecDot, relTi, { BackgroundTransparency = 1 })
		end
		if topRecLabel then
			playTrackedTween(activeOverlayTweens, topRecLabel, relTi, { TextTransparency = 1 })
		end
		if analogScanlines then
			playTrackedTween(activeOverlayTweens, analogScanlines, relTi, { ImageTransparency = 1 })
		end

		local jsFade = playTrackedTween(activeOverlayTweens, js, relTi, { BackgroundTransparency = 1 })
		releaseWorldCollapse(0.70)
		restoreDimmedLights()

		jsFade.Completed:Once(function()
			if scareToken == tok then
				resetOverlayImmediate()
			end
		end)
	end)
end

-- === 1. ARCHIVE GLASS (corridor blackout build -> silence vacuum -> hard-lit glass slam + peak + aftermath) ===
local function playArchiveGlass(payload: any)
	local reduced = isReduced()
	AudioController.DuckAmbience(3.0, 0.03)
	AudioController.PlayOneShot("BassRumble", 0.62, 0.52)

	playEncounterSequence({
		buildSec = 0.72,
		buildStill = nil,
		killLocalLights = false, -- server runs sequentialLightBlackout
		worldTint = Color3.fromRGB(192, 206, 214),
		worldSat = -0.82,
		worldBright = -0.28,
		worldContrast = 0.34,
		lungeStill = nil,
		lungeSec = 0,
		peakStill = Config.ImageAssets.ScareEcho01,
		peakTint = Color3.fromRGB(238, 244, 246),
		peakHoldSec = 0.48,
		useDangerAccent = false,
		useLetterbox = true,
		telemetryTag = "0.0 Hz // ARCHIVE OBSERVATION",
		aftermathTitle = tostring(payload.text or "SIGNAL BEHIND ARCHIVE GLASS"),
		aftermathSub = "0.0 Hz  |  GLASS IMPACT LOGGED",
		aftermathSec = 0.48,
		releaseSec = 0.28,
		withTransitionVeil = false,
		fearDelta = 0.42,
		withTinnitus = true,
		onHitAudio = function()
			AudioController.PlayKey("HeavyThudOutside", 1.05, if reduced then 0.52 else 0.82)
			AudioController.PlayKey("EchoScreech", 1.12, if reduced then 0.46 else 0.78)
			AudioController.PlayOneShot("CatastropheSting", 1.0, if reduced then 0.40 else 0.74)
			AudioController.PlayOneShot("StaticBurst", 1.18, if reduced then 0.34 else 0.60)
		end,
		onHit3D = function()
			local cam = workspace.CurrentCamera
			local face = clonePreparedEchoFace(CYAN_ZERO)
			if face and cam then
				local spawnPos = if typeof(payload.originPos) == "Vector3"
					then payload.originPos
					else (cam.CFrame.Position + cam.CFrame.LookVector * 7.5)
				face:PivotTo(CFrame.lookAt(spawnPos, cam.CFrame.Position) * CFrame.Angles(0, math.rad(8), math.rad(-5)))
				face.Parent = workspace
				activeWorldFace = face
			end
		end,
	})
end

-- === 2. LOCKER PEEK (creak -> vacuum -> heavy breath + glowing eyes peering through locker slats) ===
local function playLockerPeek(payload: any)
	lockerPeekToken += 1
	local tok = lockerPeekToken
	local dur = math.clamp(tonumber(payload.duration) or 3.6, 1.8, 4.8)
	local reduced = isReduced()
	ensureOverlayLayers()

	AudioController.DuckAmbience(dur + 0.5, 0.05)
	if typeof(payload.originPos) == "Vector3" then
		AudioController.Play3D("DoorCreak", payload.originPos, 35, 0.70, 0.72)
	end

	-- Cold desaturated dread settles over the locker view (no harsh flash)
	applyWorldCollapse(-0.62, -0.22, 0.24, Color3.fromRGB(186, 200, 210), 2, 0.55)

	task.delay(0.42, function()
		if lockerPeekToken ~= tok then return end
		AudioController.PlayOneShot("HeavyBreathing", 0.78, 0.78)
		AudioController.PlayOneShot("MetalGroan", 0.85, 0.50)
		AudioController.PlayKey("EchoClicks", 0.92, 0.62)
	end)

	if fxGui then
		local vents = fxGui:FindFirstChild("LockerVentsOverlay") :: Frame?
		if vents then
			vents.Visible = true
			vents.BackgroundTransparency = 0.86
			TweenService:Create(vents, TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
				BackgroundTransparency = if reduced then 0.46 else 0.22,
			}):Play()

			if lockerEyesFrame then
				lockerEyesFrame.Visible = true
				for _, eye in ipairs(lockerEyesFrame:GetChildren()) do
					if eye:IsA("Frame") then
						eye.BackgroundTransparency = 1
						local pin = eye:FindFirstChild("Pinpoint")
						if pin and pin:IsA("Frame") then
							pin.BackgroundTransparency = 1
						end
						task.delay(0.60, function()
							if lockerPeekToken ~= tok then return end
							TweenService:Create(eye, TweenInfo.new(0.55, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
								BackgroundTransparency = if reduced then 0.42 else 0.10,
							}):Play()
							if pin and pin:IsA("Frame") then
								TweenService:Create(pin, TweenInfo.new(0.55, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
									BackgroundTransparency = if reduced then 0.35 else 0.05,
								}):Play()
							end
						end)
					end
				end
			end

			task.delay(dur, function()
				if lockerPeekToken ~= tok then return end
				releaseWorldCollapse(0.60)
				if lockerEyesFrame then
					for _, eye in ipairs(lockerEyesFrame:GetChildren()) do
						if eye:IsA("Frame") then
							TweenService:Create(eye, TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.In), {
								BackgroundTransparency = 1,
							}):Play()
							local pin = eye:FindFirstChild("Pinpoint")
							if pin and pin:IsA("Frame") then
								TweenService:Create(pin, TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.In), {
									BackgroundTransparency = 1,
								}):Play()
							end
						end
					end
				end
				local tw = TweenService:Create(vents, TweenInfo.new(0.55, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
					BackgroundTransparency = 1,
				})
				tw:Play()
				tw.Completed:Once(function()
					if lockerPeekToken == tok and vents.BackgroundTransparency >= 0.96 then
						vents.Visible = false
						if lockerEyesFrame then
							lockerEyesFrame.Visible = false
						end
					end
				end)
			end)
		end
	end

	playAftershockTail(0.32, false)
end

-- === 3. LIGHTS-OUT CORRIDOR (breaker drop -> silence vacuum -> doorway Echo peak + aftermath) ===
local function playCoreHallLightsOut(payload: any)
	local reduced = isReduced()
	AudioController.DuckAmbience(3.2, 0.03)
	AudioController.PlayOneShot("DampenerStabilized", 0.58, 0.72)
	AudioController.PlayKey("BreakerSnapCascade", 0.94, 0.74)

	playEncounterSequence({
		buildSec = 0.68,
		buildStill = nil,
		killLocalLights = false, -- server runs sequentialLightBlackout
		worldTint = Color3.fromRGB(186, 202, 212),
		worldSat = -0.84,
		worldBright = -0.32,
		worldContrast = 0.36,
		lungeStill = nil,
		lungeSec = 0,
		peakStill = Config.ImageAssets.ScareEcho03,
		peakTint = Color3.fromRGB(232, 240, 244),
		peakHoldSec = 0.50,
		useDangerAccent = false,
		useLetterbox = true,
		telemetryTag = "0.0 Hz // BREAKER FAILURE",
		aftermathTitle = tostring(payload.text or "POWER FAILURE // CORRIDOR"),
		aftermathSub = "0.0 Hz  |  SECTOR 0 BLACKOUT",
		aftermathSec = 0.48,
		releaseSec = 0.30,
		withTransitionVeil = false,
		fearDelta = 0.40,
		withTinnitus = true,
		onHitAudio = function()
			AudioController.PlayOneShot("CatastropheSting", 0.94, if reduced then 0.44 else 0.78)
			AudioController.PlayKey("EchoScreech", 0.96, if reduced then 0.44 else 0.76)
			AudioController.PlayOneShot("BassRumble", 0.70, if reduced then 0.38 else 0.72)
		end,
		onHit3D = function()
			local cam = workspace.CurrentCamera
			local face = clonePreparedEchoFace(CYAN_ZERO)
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
				if lookFlat.Magnitude < 0.01 then
					lookFlat = Vector3.new(0, 0, 1)
				else
					lookFlat = lookFlat.Unit
				end
				local posFar = cam.CFrame.Position + lookFlat * 22 + Vector3.new(0, 0.35, 0)
				face:PivotTo(CFrame.lookAt(posFar, cam.CFrame.Position))
				face.Parent = workspace
				activeWorldFace = face

				local tok = scareToken
				task.delay(0.22, function()
					local c2 = workspace.CurrentCamera
					if scareToken == tok and face and face.Parent and c2 then
						local posNear = c2.CFrame.Position + c2.CFrame.LookVector * 8.5 + Vector3.new(0, 0.15, 0)
						face:PivotTo(CFrame.lookAt(posNear, c2.CFrame.Position))
					end
				end)
			end
		end,
	})
end

-- === 4. MIMIC REVEAL SCARE (motionless corridor wrongness -> ink cut -> full corridor lunge -> aftermath) ===
local function playMimicRevealScare(payload: any)
	local reduced = isReduced()
	AudioController.DuckAmbience(2.8, 0.03)
	AudioController.PlayOneShot("BassRumble", 0.64, 0.50)

	playEncounterSequence({
		buildSec = 0.22,
		buildStill = Config.ImageAssets.ScareMimic01,
		killLocalLights = true,
		worldTint = Color3.fromRGB(186, 206, 212),
		worldSat = -0.86,
		worldBright = -0.32,
		worldContrast = 0.36,
		lungeStill = nil,
		lungeSec = 0,
		peakStill = Config.ImageAssets.ScareEcho02,
		peakTint = Color3.fromRGB(236, 242, 244),
		peakHoldSec = 0.50,
		useDangerAccent = true,
		useLetterbox = true,
		telemetryTag = "-0.0 Hz // PHASE MIMIC",
		aftermathTitle = tostring(payload.text or "IT WAS NEVER THEM"),
		aftermathSub = "-0.0 Hz  |  PHASE DRIFT DETECTED",
		aftermathSec = 0.54,
		releaseSec = 0.28,
		withTransitionVeil = false,
		fearDelta = 0.50,
		withTinnitus = true,
		onHitAudio = function()
			AudioController.PlayKey("MimicJumpscareScream", 1.0, if reduced then 0.56 else 0.90)
			AudioController.PlayKey("EchoScreech", 1.16, if reduced then 0.44 else 0.72)
			AudioController.PlayOneShot("CatastropheSting", 1.06, if reduced then 0.42 else 0.74)
			AudioController.PlayOneShot("StaticBurst", 1.24, if reduced then 0.34 else 0.62)
		end,
		onHit3D = function()
			local face = clonePreparedEchoFace(DANGER_RED)
			if face then
				captureFaceModel = face
				captureProgress = 0
				captureDuration = 0.45
				face.Parent = workspace
				ensureFaceLoop()
			end
		end,
	})
end

-- === 5. ECHO CAPTURE SCARE (Flagship encounter: build + light die -> lunge -> peak close-up -> DESIGN.md aftermath) ===
local function playCaptureScare(payload: any)
	local reduced = isReduced()
	AudioController.DuckAmbience(2.8, 0.03)
	AudioController.PlayOneShot("BassRumble", 0.58, 0.56)

	playEncounterSequence({
		buildSec = 0.24,
		buildStill = nil,
		killLocalLights = true,
		worldTint = Color3.fromRGB(190, 204, 212),
		worldSat = -0.88,
		worldBright = -0.34,
		worldContrast = 0.38,
		lungeStill = Config.ImageAssets.ScareEcho02,
		lungeSec = 0.12,
		peakStill = Config.ImageAssets.ScareEcho04,
		peakTint = Color3.fromRGB(246, 248, 250),
		peakHoldSec = 0.50,
		useDangerAccent = true,
		useLetterbox = true,
		telemetryTag = "0.0 Hz // CONTACT",
		aftermathTitle = tostring(payload.text or "CAPTURED BY THE ECHO"),
		aftermathSub = "0.0 Hz  |  CARRIER LOST",
		aftermathSec = 0.58,
		releaseSec = 0.30,
		withTransitionVeil = true,
		fearDelta = 0.55,
		withTinnitus = true,
		onHitAudio = function()
			AudioController.PlayKey("EchoJumpscareShriek", 1.0, if reduced then 0.56 else 0.92)
			AudioController.PlayKey("EchoCaptureRoar", 1.0, if reduced then 0.50 else 0.80)
			AudioController.PlayOneShot("CatastropheSting", 0.92, if reduced then 0.42 else 0.76)
			AudioController.PlayOneShot("BassRumble", 0.70, if reduced then 0.42 else 0.76)
		end,
		onHit3D = function()
			local face = clonePreparedEchoFace(DANGER_RED)
			if face then
				captureFaceModel = face
				captureProgress = 0
				captureDuration = 0.48
				face.Parent = workspace
				ensureFaceLoop()
			end
		end,
	})
end

-- === 6. CORRIDOR BLACKOUT + BREATH BEHIND ===
local function playCorridorBlackoutBreath(payload: any)
	local reduced = isReduced()
	scareToken += 1
	local breathTok = scareToken
	clearCaptureFace()
	resetOverlayImmediate()

	AudioController.DuckAmbience(3.4, 0.03)
	AudioController.PlayOneShot("BassRumble", 0.60, 0.46)
	AudioController.PlayKey("BreakerSnapCascade", 1.0, 0.84)

	-- Collapse world lighting into cold darkness while the domino lights die toward the player
	applyWorldCollapse(-0.76, -0.26, 0.28, Color3.fromRGB(186, 198, 208), 3, 0.80)

	task.delay(0.85, function()
		if scareToken ~= breathTok then return end
		local cam = workspace.CurrentCamera
		local behindPos = if cam
			then (cam.CFrame.Position - cam.CFrame.LookVector * 2.4)
			else (if typeof(payload.originPos) == "Vector3" then payload.originPos else Vector3.zero)

		AudioController.PlayKey3D("BreathRightBehindNeck", behindPos, 28, 0.95)
		AudioController.PlayKey3D("EchoClicks", behindPos, 35, 0.78, 0.92)

		task.delay(0.45, function()
			if scareToken ~= breathTok then return end
			playEncounterSequence({
				buildSec = 0.08,
				buildStill = nil,
				killLocalLights = false,
				worldTint = Color3.fromRGB(186, 198, 208),
				worldSat = -0.84,
				worldBright = -0.32,
				worldContrast = 0.34,
				lungeStill = nil,
				lungeSec = 0,
				peakStill = Config.ImageAssets.ScareEcho03,
				peakTint = Color3.fromRGB(234, 240, 244),
				peakHoldSec = 0.38,
				useDangerAccent = false,
				useLetterbox = true,
				telemetryTag = "0.0 Hz // PROXIMITY",
				aftermathTitle = tostring(payload.text or "SOMETHING IS RIGHT BEHIND YOU"),
				aftermathSub = "0.0 Hz  |  ACOUSTIC ANOMALY",
				aftermathSec = 0.44,
				releaseSec = 0.28,
				withTransitionVeil = false,
				fearDelta = 0.38,
				withTinnitus = true,
				onHitAudio = function()
					AudioController.PlayOneShot("StaticBurst", 1.15, if reduced then 0.34 else 0.62)
					AudioController.PlayOneShot("CatastropheSting", 1.12, if reduced then 0.36 else 0.64)
				end,
			})
		end)
	end)
end

-- === 7. HUD GLITCH + ECHOED FOOTSTEPS BEHIND YOU ===
local function playHudGlitchEcho(payload: any)
	local dur = math.clamp(tonumber(payload.duration) or 3.4, 2.0, 5.0)
	local fakeText = sanitizeText(tostring(payload.text or "WARNING: 1 OPERATOR BEHIND YOU (2m)"))
	local reduced = isReduced()

	AudioController.DuckAmbience(dur, 0.14)
	AudioController.PlayOneShot("StaticBurst", 1.28, if reduced then 0.36 else 0.56)
	if onHudGlitchCb then
		onHudGlitchCb(dur, fakeText)
	end

	applyWorldCollapse(-0.48, -0.14, 0.18, Color3.fromRGB(198, 214, 222), 1, 0.40)

	-- 3 accelerating footsteps directly behind the player's back, stopping at their collar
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
		-- Subtle cold cyan signal pulse (zero harsh flash, zero camera motion)
		if fxGui then
			ensureOverlayLayers()
			local js = fxGui:FindFirstChild("JumpscareOverlay") :: Frame?
			if js and not js.Visible then
				local tok = scareToken
				js.Visible = true
				js.BackgroundColor3 = INK_BLACK
				js.BackgroundTransparency = 0.82
				if buildWaveLine and not reduced then
					buildWaveLine.Visible = true
					buildWaveLine.Size = UDim2.new(0.42, 0, 0, 2)
					buildWaveLine.BackgroundTransparency = 0.28
				end
				pulseEdgeTrackingLines(true, 0.68, 0.86)
				task.delay(0.22, function()
					if scareToken == tok then
						pulseEdgeTrackingLines(false, 0.9, 1)
						if buildWaveLine then
							buildWaveLine.Visible = false
						end
						js.BackgroundTransparency = 1
						js.Visible = false
					end
				end)
			end
		end
		playAftershockTail(0.30, false)
		task.delay(0.55, function()
			releaseWorldCollapse(0.75)
		end)
	end)
end

-- === 8. PHANTOM SCARE (Player-sent cosmetic haunting; respects Reduce Flashing & reveals sender) ===
local function playPhantomScare(payload: any)
	local senderName = sanitizeText(tostring(payload.senderName or "Unknown Operator"))
	local reduced = isReduced()

	AudioController.DuckAmbience(2.0, 0.14)

	playEncounterSequence({
		buildSec = 0.14,
		buildStill = nil,
		killLocalLights = false,
		worldTint = Color3.fromRGB(194, 212, 220),
		worldSat = -0.68,
		worldBright = -0.20,
		worldContrast = 0.24,
		lungeStill = if reduced then nil else Config.ImageAssets.ScareMimic01,
		lungeSec = if reduced then 0 else 0.14,
		peakStill = if reduced then Config.ImageAssets.ScareMimic01 else Config.ImageAssets.ScareEcho03,
		peakTint = Color3.fromRGB(224, 238, 244),
		peakHoldSec = 0.36,
		useDangerAccent = false,
		useLetterbox = true,
		telemetryTag = "0.0 Hz // PHANTOM RELAY",
		aftermathTitle = "PHANTOM SIGNAL",
		aftermathSub = "0.0 Hz  |  RELAYED BY " .. string.upper(senderName),
		aftermathSec = 0.38,
		releaseSec = 0.26,
		withTransitionVeil = false,
		fearDelta = 0.22,
		withTinnitus = false,
		onHitAudio = function()
			AudioController.PlayOneShot("PhantomVoice", 0.92, if reduced then 0.48 else 0.72)
			AudioController.PlayOneShot("JumpscareStinger", 1.06, if reduced then 0.42 else 0.66)
		end,
	})

	-- Mandatory transparency caption revealing the sender so the scare never reads as a bug
	task.delay(0.95, function()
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
		local reduced = isReduced()
		AudioController.DuckAmbience(1.8, 0.06)
		playEncounterSequence({
			buildSec = 0.16,
			buildStill = nil,
			killLocalLights = false,
			worldTint = Color3.fromRGB(194, 206, 214),
			worldSat = -0.76,
			worldBright = -0.24,
			worldContrast = 0.28,
			lungeStill = nil,
			lungeSec = 0,
			peakStill = Config.ImageAssets.ScareEcho03,
			peakTint = Color3.fromRGB(236, 242, 246),
			peakHoldSec = 0.36,
			useDangerAccent = false,
			useLetterbox = true,
			telemetryTag = "0.0 Hz // ANOMALY",
			aftermathTitle = tostring(payload.text or "SIGNAL ANOMALY"),
			aftermathSub = "0.0 Hz  |  UNIDENTIFIED CONTACT",
			aftermathSec = 0.40,
			releaseSec = 0.26,
			withTransitionVeil = false,
			fearDelta = 0.32,
			withTinnitus = false,
			onHitAudio = function()
				AudioController.PlayOneShot("JumpscareStinger", 1.0, if reduced then 0.46 else 0.74)
			end,
		})
	end
end

-- === HALLWAY SILHOUETTE APPARITION (Act 2+, dark R15 figure that dissolves when lit by flashlight) ===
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
		eye.Color = CYAN_ZERO:Lerp(BONE_WHITE, 0.60)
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
				-- Vanish into black/cyan acoustic particles when lit or approached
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
					pe.Color = ColorSequence.new(Color3.fromRGB(14, 18, 22), CYAN_ZERO)
					pe.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.6), NumberSequenceKeypoint.new(1, 0) })
					pe.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.15), NumberSequenceKeypoint.new(1, 1) })
					pe.Lifetime = NumberRange.new(0.35, 0.75)
					pe.Speed = NumberRange.new(3, 9)
					pe.SpreadAngle = Vector2.new(60, 60)
					pe.Rate = 0
					pe.Parent = smokeHost
					pe:Emit(32)
					task.delay(1.0, function()
						if smokeHost.Parent then
							smokeHost:Destroy()
						end
					end)
				end

				AudioController.PlayOneShot("StaticBurst", 1.30, 0.68)
				AudioController.Play3D("FootstepConcrete", mimicPos, 45, 0.62, 0.90)
				playEncounterSequence({
					buildSec = 0.04,
					buildStill = nil,
					killLocalLights = false,
					worldTint = Color3.fromRGB(194, 212, 220),
					worldSat = -0.64,
					worldBright = -0.18,
					worldContrast = 0.22,
					lungeStill = nil,
					lungeSec = 0,
					peakStill = Config.ImageAssets.ScareEcho03,
					peakTint = Color3.fromRGB(224, 236, 240),
					peakHoldSec = 0.24,
					useDangerAccent = false,
					useLetterbox = true,
					telemetryTag = "0.0 Hz // SILHOUETTE",
					aftermathTitle = "HALLWAY SIGNAL VANISHED",
					aftermathSub = "0.0 Hz  |  RESIDUAL STATIC",
					aftermathSec = 0.30,
					releaseSec = 0.24,
					withTransitionVeil = false,
					fearDelta = 0.26,
					withTinnitus = false,
				})
				JumpscareController.ClearMimic()
				if onDispelled then
					onDispelled()
				end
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
				if sl:IsA("SpotLight") then
					sl.Brightness = 0
				end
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
					pl.Color = DANGER_RED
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
	ensureOverlayLayers()
	ensureScareLighting()
	preloadScareAssetsAsync()

	localPlayer:GetAttributeChangedSignal("Hidden"):Connect(function()
		if localPlayer:GetAttribute("Hidden") ~= true and fxGui then
			lockerPeekToken += 1
			releaseWorldCollapse(0.35)
			local vents = fxGui:FindFirstChild("LockerVentsOverlay") :: Frame?
			if vents then
				vents.Visible = false
				vents.BackgroundTransparency = 1
			end
			if lockerEyesFrame then
				lockerEyesFrame.Visible = false
			end
		end
	end)

	Shared:GetAttributeChangedSignal("MatchState"):Connect(function()
		local st = tostring(Shared:GetAttribute("MatchState") or "Lobby")
		setAct3BeaconsActive(st == "Act3")
		if st == "Descending" or st == "Act1" then
			preloadScareAssetsAsync()
		end
		if st == "Lobby" or st == "Ending" then
			scareToken += 1
			clearCaptureFace()
			restoreDimmedLights()
			clearWorldCollapseImmediate()
			resetOverlayImmediate()
			JumpscareController.ClearMimic()
		end
	end)
end

return JumpscareController
