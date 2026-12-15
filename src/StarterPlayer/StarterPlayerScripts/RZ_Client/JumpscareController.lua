--!strict
-- StarterPlayerScripts.RZ_Client.JumpscareController
-- Encounter & jumpscare director for Resonance Zero (Gauntlet P4 r5).
-- Builds directly on shipped r3's praised arc (crimson lunge flash, soft bloomed eye cores,
-- crisp cyan-white peak, crack lines, escalating lunge scale ramp, lingering ember eyes):
--   1. On-Contact Loom (200 ms): creature already large & present emerging out of blurred dark
--      corridor depth with subtle peripheral dust/bokeh specks (zero dead black frame).
--   2. Escalating Crimson Lunge Flash (350 ms): overscanned red wash & velocity trail with
--      increasing off-axis tilt (zero forehead crop edge, zero flat shapes on the face).
--   3. 3D-Form Cyan-White Peak & Bite Snap (650 -> 950 ms): crisp cyan-white close-up swinging
--      off-axis with one-sided directional rim light + shadow falloff, organic feathered wet
--      tooth/jaw specular pass, and darkened shoulder/claw silhouettes sweeping frame edges.
--   4. Signal-Loss Collapse Aftermath (1300 -> 1650 ms): seamless radial vignette crush +
--      lateral phase-drift distortion (zero horizontal seam lines) keeping lingering ember eyes
--      and crack lines readable behind the slanted tape stamp and collapsing 0.0 Hz waveform.
-- Full bleed via IgnoreGuiInset + ScreenInsets.None + overscanned overlay (no 1px edge gap).
-- ZERO camera shake, sway, bob, or FOV kicks. Fully respects Reduce Flashing / ReducedMotionEnabled.

local ContentProvider = game:GetService("ContentProvider")
local GuiService = game:GetService("GuiService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local UiTheme = require(Shared:WaitForChild("UiTheme"))

local AudioController = require(script.Parent:WaitForChild("AudioController"))

local JumpscareController = {}

-- Canonical DESIGN.md palette tokens
local INK_BLACK: Color3 = Config.Colors.InkDark -- #0B0C0D
local BONE_WHITE: Color3 = Config.Colors.BoneWhite -- #E6E1D3
local BONE_MUTED: Color3 = Config.Colors.BoneMuted -- #A29E92
local CYAN_ZERO: Color3 = Config.Colors.CyanZero -- #7FD6E8 (resonance motif only)
local DANGER_RED: Color3 = Config.Colors.DangerRed -- #C8372D (capture / fatal threat)

local localPlayer = Players.LocalPlayer
local fxGui: ScreenGui? = nil
local reduceFlashing = false

-- Active sequence tokens (prevent overlapping scares from leaving stuck overlays, HUDs, or lighting)
local scareToken = 0
local lockerPeekToken = 0
local mimicToken = 0
local beaconToken = 0
local lightingToken = 0

-- World-anchored 3D EchoFace state for world scares (never writes Camera CFrame or FOV)
local faceConn: RBXScriptConnection? = nil
local captureFaceModel: Model? = nil
local captureProgress = 0
local captureDuration = 0.55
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

-- Temporarily hidden HUD ScreenGuis & CoreGui pills during full-bleed scares (always cleanly restored)
local hudsHidden = false
local hiddenPlayerGuis: { ScreenGui } = {}
local savedChaseVigVisible: boolean? = nil
local savedFearVigVisible: boolean? = nil
local savedTunerPingVisible: boolean? = nil
local savedCoreGuiStates: { { guiType: Enum.CoreGuiType, enabled: boolean } } = {}

local CORE_GUIS_TO_HIDE: { Enum.CoreGuiType } = {
	Enum.CoreGuiType.Chat,
	Enum.CoreGuiType.PlayerList,
	Enum.CoreGuiType.Backpack,
	Enum.CoreGuiType.Health,
	Enum.CoreGuiType.EmotesMenu,
	Enum.CoreGuiType.SelfView,
	Enum.CoreGuiType.Captures,
}

-- Reusable overlay UI references inside OverlayFxGui.JumpscareOverlay
local activeOverlayTweens: { Tween } = {}
local corridorHazeGrad: Frame? = nil
local peakScale: UIScale? = nil
local depthGhost: ImageLabel? = nil
local depthGhostScale: UIScale? = nil
local motionTrail: ImageLabel? = nil
local motionTrailScale: UIScale? = nil
local jawParallax: ImageLabel? = nil
local jawParallaxScale: UIScale? = nil
local jawSpecular: ImageLabel? = nil
local jawSpecularScale: UIScale? = nil
local directionalRimOverlay: Frame? = nil
local shadowSideOverlay: Frame? = nil
local fgClawLeft: ImageLabel? = nil
local fgClawLeftScale: UIScale? = nil
local fgClawRight: ImageLabel? = nil
local fgClawRightScale: UIScale? = nil
local dustLayer: Frame? = nil

type DustMoteEntry = {
	frame: Frame,
	baseX: number,
	baseY: number,
	dirX: number,
	dirY: number,
	depth: number,
	baseTrans: number,
}
local dustMotes: { DustMoteEntry } = {}

local collapseVignette: ImageLabel? = nil
local dangerRadialVignette: ImageLabel? = nil
local innerDarkRadial: ImageLabel? = nil
local aftermathSurface: Frame? = nil
local aftermathGhost: ImageLabel? = nil
local aftermathGhostScale: UIScale? = nil
local aftermathDriftGhost: ImageLabel? = nil
local aftermathDriftGhostScale: UIScale? = nil
local aftermathScratches: ImageLabel? = nil
local analogScanlines: ImageLabel? = nil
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
	2,
	5,
	13,
	24,
	10,
	20,
	15,
	7,
	4,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
	2,
}

-- Overscanned base scale so tilted lunge/snap frames NEVER expose a straight crop edge
local LAYER_OVERSCAN = 1.36

-- Peripheral-only atmospheric dust & out-of-focus corridor light specks (NEVER placed over the face!)
type DustSeed = {
	x: number,
	y: number,
	size: number,
	depth: number,
	trans: number,
	isBokeh: boolean,
}
local PERIPHERAL_DUST_SEEDS: { DustSeed } = {
	{ x = 0.08, y = 0.18, size = 3, depth = 0.90, trans = 0.56, isBokeh = false },
	{ x = 0.14, y = 0.34, size = 2, depth = 0.72, trans = 0.62, isBokeh = false },
	{ x = 0.19, y = 0.22, size = 5, depth = 1.45, trans = 0.82, isBokeh = true },
	{ x = 0.11, y = 0.54, size = 3, depth = 1.05, trans = 0.58, isBokeh = false },
	{ x = 0.17, y = 0.68, size = 2, depth = 0.80, trans = 0.60, isBokeh = false },
	{ x = 0.07, y = 0.78, size = 6, depth = 1.80, trans = 0.84, isBokeh = true },
	{ x = 0.21, y = 0.84, size = 3, depth = 1.15, trans = 0.62, isBokeh = false },
	{ x = 0.81, y = 0.16, size = 2, depth = 0.75, trans = 0.60, isBokeh = false },
	{ x = 0.89, y = 0.26, size = 5, depth = 1.50, trans = 0.82, isBokeh = true },
	{ x = 0.84, y = 0.42, size = 3, depth = 1.00, trans = 0.56, isBokeh = false },
	{ x = 0.92, y = 0.52, size = 2, depth = 0.82, trans = 0.64, isBokeh = false },
	{ x = 0.79, y = 0.66, size = 3, depth = 1.12, trans = 0.58, isBokeh = false },
	{ x = 0.87, y = 0.76, size = 3, depth = 1.25, trans = 0.60, isBokeh = false },
	{ x = 0.82, y = 0.88, size = 2, depth = 0.88, trans = 0.62, isBokeh = false },
	{ x = 0.15, y = 0.46, size = 2, depth = 0.78, trans = 0.64, isBokeh = false },
	{ x = 0.91, y = 0.36, size = 3, depth = 1.18, trans = 0.58, isBokeh = false },
	{ x = 0.12, y = 0.88, size = 2, depth = 0.92, trans = 0.64, isBokeh = false },
}

type EncounterSpec = {
	buildSec: number,
	buildStill: string?,
	immediateContactLoom: boolean?, -- Land creature immediately at frame 00 (200 ms) out of blurred corridor
	killLocalLights: boolean,
	worldTint: Color3,
	worldSat: number,
	worldBright: number,
	worldContrast: number,
	creatureStill: string, -- Single consistent creature asset across contact -> lunge -> peak -> bite snap -> retinal burn
	lungeSec: number,
	lungeTint: Color3,
	peakSec: number,
	peakTint: Color3,
	biteSnapSec: number,
	biteTint: Color3,
	useDangerAccent: boolean,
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

-- === Full-Bleed HUD & CoreGui Hiding / Clean Restoration ===
local function hideHudsForScare()
	if hudsHidden then
		return
	end
	hudsHidden = true
	table.clear(hiddenPlayerGuis)
	table.clear(savedCoreGuiStates)

	local pg = localPlayer:FindFirstChild("PlayerGui")
	if pg then
		for _, child in ipairs(pg:GetChildren()) do
			if child:IsA("ScreenGui") and child ~= fxGui and child.Enabled then
				child.Enabled = false
				table.insert(hiddenPlayerGuis, child)
			end
		end
	end

	if fxGui then
		local chaseVig = fxGui:FindFirstChild("ChaseVignette")
		if chaseVig and chaseVig:IsA("GuiObject") then
			savedChaseVigVisible = chaseVig.Visible
			chaseVig.Visible = false
		end
		local fearVig = fxGui:FindFirstChild("FearVignette")
		if fearVig and fearVig:IsA("GuiObject") then
			savedFearVigVisible = fearVig.Visible
			fearVig.Visible = false
		end
		local tunerPing = fxGui:FindFirstChild("TunerPingPulse")
		if tunerPing and tunerPing:IsA("GuiObject") then
			savedTunerPingVisible = tunerPing.Visible
			tunerPing.Visible = false
		end
	end

	for _, guiType in ipairs(CORE_GUIS_TO_HIDE) do
		local okGet, wasEnabled = pcall(function()
			return StarterGui:GetCoreGuiEnabled(guiType)
		end)
		if okGet and wasEnabled == true then
			table.insert(savedCoreGuiStates, { guiType = guiType, enabled = true })
			pcall(function()
				StarterGui:SetCoreGuiEnabled(guiType, false)
			end)
		end
	end
end

local function restoreHiddenHuds()
	if not hudsHidden then
		return
	end
	hudsHidden = false

	for _, gui in ipairs(hiddenPlayerGuis) do
		if gui and gui.Parent then
			gui.Enabled = true
		end
	end
	table.clear(hiddenPlayerGuis)

	if fxGui then
		if savedChaseVigVisible ~= nil then
			local chaseVig = fxGui:FindFirstChild("ChaseVignette")
			if chaseVig and chaseVig:IsA("GuiObject") then
				chaseVig.Visible = savedChaseVigVisible
			end
			savedChaseVigVisible = nil
		end
		if savedFearVigVisible ~= nil then
			local fearVig = fxGui:FindFirstChild("FearVignette")
			if fearVig and fearVig:IsA("GuiObject") then
				fearVig.Visible = savedFearVigVisible
			end
			savedFearVigVisible = nil
		end
		if savedTunerPingVisible ~= nil then
			local tunerPing = fxGui:FindFirstChild("TunerPingPulse")
			if tunerPing and tunerPing:IsA("GuiObject") then
				tunerPing.Visible = savedTunerPingVisible
			end
			savedTunerPingVisible = nil
		end
	end

	for _, entry in ipairs(savedCoreGuiStates) do
		pcall(function()
			StarterGui:SetCoreGuiEnabled(entry.guiType, entry.enabled)
		end)
	end
	table.clear(savedCoreGuiStates)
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

	-- Disable any leftover DepthOfFieldEffect from an earlier session
	local oldDof = Lighting:FindFirstChild("RZ_ScareDepthOfField")
	if oldDof and oldDof:IsA("DepthOfFieldEffect") then
		oldDof.Enabled = false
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
	blur.Enabled = blurSize > 0.05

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
	if not (map and cam) then
		return
	end

	local origin = cam.CFrame.Position
	local candidates: { { light: Light, orig: number, dist: number } } = {}
	local containers = {
		map:FindFirstChild("Architecture"),
		map:FindFirstChild("HorrorLamps"),
	}
	for _, container in ipairs(containers) do
		if not container then
			continue
		end
		for _, desc in ipairs(container:GetDescendants()) do
			if
				(desc:IsA("PointLight") or desc:IsA("SpotLight") or desc:IsA("SurfaceLight"))
				and desc.Parent
				and desc.Parent:IsA("BasePart")
			then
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
		c.light.Brightness = if reduced then (c.orig * 0.20) else 0
	end

	task.delay(holdSec, function()
		if scareToken == tok then
			restoreDimmedLights()
		end
	end)
end

-- === World-Anchored 3D EchoFace Helper (for ArchiveGlass / CoreHallLightsOut world presence) ===
local function getEchoFaceTemplate(): Model?
	local sm = Shared:FindFirstChild("ScareModels")
	if not sm then
		return nil
	end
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
	if not tpl then
		return nil
	end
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

-- Strictly moves only the world-space model (NEVER writes Camera CFrame or FieldOfView)
local function ensureFaceLoop()
	if faceConn then
		return
	end
	faceConn = RunService.RenderStepped:Connect(function(dt: number)
		local cam = workspace.CurrentCamera
		if not (cam and captureFaceModel and captureFaceModel.Parent) then
			if faceConn then
				faceConn:Disconnect()
				faceConn = nil
			end
			return
		end
		captureProgress = math.min(1, captureProgress + dt / math.max(captureDuration, 0.1))
		local ease = 1 - (1 - captureProgress) * (1 - captureProgress) * (1 - captureProgress)
		local dist = 7.2 - (ease * 2.2)
		local facePos = cam.CFrame.Position + cam.CFrame.LookVector * dist + Vector3.new(0, -0.25, 0)
		captureFaceModel:PivotTo(CFrame.lookAt(facePos, cam.CFrame.Position))
	end)
end

-- === Overlay UI Construction (Full Bleed, Overscanned Layers, Directional Rim, Seamless Aftermath) ===
local function ensureGradient(parent: GuiObject, name: string): UIGradient
	local existing = parent:FindFirstChild(name)
	if existing and existing:IsA("UIGradient") then
		return existing
	end
	local grad = Instance.new("UIGradient")
	grad.Name = name
	grad.Parent = parent
	return grad
end

local function ensureScaledImageLayer(parent: Instance, name: string, zIndex: number): (ImageLabel, UIScale)
	local existing = parent:FindFirstChild(name)
	local img: ImageLabel
	if existing and existing:IsA("ImageLabel") then
		img = existing
	else
		img = Instance.new("ImageLabel")
		img.Name = name
		img.Parent = parent
	end
	img.AnchorPoint = Vector2.new(0.5, 0.5)
	img.Position = UDim2.fromScale(0.5, 0.5)
	img.Size = UDim2.fromScale(LAYER_OVERSCAN, LAYER_OVERSCAN)
	img.BackgroundTransparency = 1
	img.BorderSizePixel = 0
	img.ScaleType = Enum.ScaleType.Crop
	img.Active = false
	img.Interactable = false
	img.Visible = false
	img.ZIndex = zIndex

	local exScale = img:FindFirstChild("RZ_LayerScale")
	local sc: UIScale
	if exScale and exScale:IsA("UIScale") then
		sc = exScale
	else
		sc = Instance.new("UIScale")
		sc.Name = "RZ_LayerScale"
		sc.Scale = 1
		sc.Parent = img
	end
	return img, sc
end

local function ensureRadialVignette(
	parent: Instance,
	name: string,
	color: Color3,
	overscan: number,
	zIndex: number
): ImageLabel
	local existing = parent:FindFirstChild(name)
	local img: ImageLabel
	if existing and existing:IsA("ImageLabel") then
		img = existing
	else
		img = Instance.new("ImageLabel")
		img.Name = name
		img.Parent = parent
	end
	img.AnchorPoint = Vector2.new(0.5, 0.5)
	img.Position = UDim2.fromScale(0.5, 0.5)
	img.Size = UDim2.fromScale(overscan, overscan)
	img.BackgroundTransparency = 1
	img.BorderSizePixel = 0
	img.Image = UiTheme.Textures.Vignette
	img.ImageColor3 = color
	img.ImageTransparency = 1
	img.ScaleType = Enum.ScaleType.Stretch
	img.Active = false
	img.Interactable = false
	img.Visible = false
	img.ZIndex = zIndex
	return img
end

local function ensureOverlayLayers()
	if not fxGui then
		return
	end
	-- Enforce true edge-to-edge full bleed (zero topbar inset strip)
	fxGui.IgnoreGuiInset = true
	fxGui.ScreenInsets = Enum.ScreenInsets.None

	local js = fxGui:FindFirstChild("JumpscareOverlay") :: Frame?
	if js then
		js.ClipsDescendants = true
		-- Overscan by 6px on every edge so zero 1px left/top/right/bottom border gaps ever appear
		js.Position = UDim2.fromOffset(-6, -6)
		js.Size = UDim2.new(1, 12, 1, 12)
		js.BorderSizePixel = 0
		js.Active = false
		js.Interactable = false

		-- Hide legacy topbar/letterbox/REC/rectangular-edge/glitch children from earlier versions
		for _, legacyName in ipairs({
			"ScareText",
			"ChromaticCyan",
			"ChromaticRed",
			"LetterboxTop",
			"LetterboxBottom",
			"BuildWaveLine",
			"StaticNoiseLayer",
			"FlipbookFrame",
			"FlipbookVignette",
			"InkEdgeTop",
			"InkEdgeBottom",
			"InkEdgeLeft",
			"InkEdgeRight",
			"DangerEdgeTop",
			"DangerEdgeBottom",
			"DangerEdgeLeft",
			"DangerEdgeRight",
			"SignalRollBar",
			"SignalRollSub",
		}) do
			local leg = js:FindFirstChild(legacyName)
			if leg and leg:IsA("GuiObject") then
				leg.Visible = false
			end
		end

		-- ZIndex 1: Dim atmospheric corridor haze band behind creature (breaks dead-black void)
		local haze = js:FindFirstChild("CorridorHazeGrad") :: Frame?
		if not haze then
			haze = Instance.new("Frame")
			haze.Name = "CorridorHazeGrad"
			haze.Parent = js
		end
		haze.Size = UDim2.fromScale(1, 1)
		haze.Position = UDim2.fromScale(0, 0)
		haze.BackgroundColor3 = Color3.fromRGB(38, 56, 68)
		haze.BackgroundTransparency = 1
		haze.BorderSizePixel = 0
		haze.Active = false
		haze.Interactable = false
		haze.Visible = false
		haze.ZIndex = 1
		local hazeGrad = ensureGradient(haze, "RZ_HazeGrad")
		hazeGrad.Rotation = 90
		hazeGrad.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0.00, 0.96),
			NumberSequenceKeypoint.new(0.42, 0.62),
			NumberSequenceKeypoint.new(0.70, 0.78),
			NumberSequenceKeypoint.new(1.00, 0.98),
		})
		corridorHazeGrad = haze

		-- ZIndex 1: Depth shadow ghost behind main creature (slow-moving overscanned parallax base)
		local dg, dgScale = ensureScaledImageLayer(js, "ParallaxDepth", 1)
		depthGhost = dg
		depthGhostScale = dgScale

		-- ZIndex 2: Primary hero creature layer (overscanned 1.36x1.36; ZERO flat shapes placed on face!)
		local sImg = js:FindFirstChild("ScareImage") :: ImageLabel?
		if sImg and sImg:IsA("ImageLabel") then
			sImg.AnchorPoint = Vector2.new(0.5, 0.5)
			sImg.Position = UDim2.fromScale(0.5, 0.5)
			sImg.Size = UDim2.fromScale(LAYER_OVERSCAN, LAYER_OVERSCAN)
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

		-- ZIndex 3: Motion-blur velocity trail layer (used during crimson lunge flash & bite snap)
		local mt, mtScale = ensureScaledImageLayer(js, "MotionTrail", 3)
		motionTrail = mt
		motionTrailScale = mtScale

		-- ZIndex 3: Feathered lower-jaw parallax layer (smooth vertical gradient, ZERO hard horizontal seam)
		local jp, jpScale = ensureScaledImageLayer(js, "JawParallax", 3)
		local jpGrad = ensureGradient(jp, "RZ_JawParallaxGrad")
		jpGrad.Rotation = 90
		jpGrad.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0.00, 1.00),
			NumberSequenceKeypoint.new(0.48, 1.00),
			NumberSequenceKeypoint.new(0.70, 0.36),
			NumberSequenceKeypoint.new(1.00, 0.08),
		})
		jawParallax = jp
		jawParallaxScale = jpScale

		-- ZIndex 3: Organic wet teeth/jaw specular rim pass (feathered ScareEcho04 highlight offset 3px toward key light; ZERO pill shapes!)
		local jsp, jspScale = ensureScaledImageLayer(js, "JawSpecular", 3)
		local jspGrad = ensureGradient(jsp, "RZ_JawSpecGrad")
		jspGrad.Rotation = 90
		jspGrad.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0.00, 1.00),
			NumberSequenceKeypoint.new(0.54, 1.00),
			NumberSequenceKeypoint.new(0.68, 0.34),
			NumberSequenceKeypoint.new(0.84, 0.46),
			NumberSequenceKeypoint.new(1.00, 1.00),
		})
		jawSpecular = jsp
		jawSpecularScale = jspScale

		-- ZIndex 4: Full-screen one-sided directional rim light wash (spans 100% viewport so ZERO shape borders appear on face!)
		local rim = js:FindFirstChild("DirectionalRimOverlay") :: Frame?
		if not rim then
			rim = Instance.new("Frame")
			rim.Name = "DirectionalRimOverlay"
			rim.Parent = js
		end
		rim.Size = UDim2.fromScale(1, 1)
		rim.Position = UDim2.fromScale(0, 0)
		rim.BackgroundColor3 = Color3.fromRGB(184, 228, 246)
		rim.BackgroundTransparency = 1
		rim.BorderSizePixel = 0
		rim.Active = false
		rim.Interactable = false
		rim.Visible = false
		rim.ZIndex = 4
		local rimGrad = ensureGradient(rim, "RZ_RimGrad")
		rimGrad.Rotation = 146
		rimGrad.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0.00, 0.44),
			NumberSequenceKeypoint.new(0.24, 0.78),
			NumberSequenceKeypoint.new(0.48, 1.00),
			NumberSequenceKeypoint.new(1.00, 1.00),
		})
		directionalRimOverlay = rim

		-- ZIndex 4: Full-screen opposing shadow falloff (sculpts 3D chiaroscuro form without any shapes on the face)
		local shd = js:FindFirstChild("ShadowSideOverlay") :: Frame?
		if not shd then
			shd = Instance.new("Frame")
			shd.Name = "ShadowSideOverlay"
			shd.Parent = js
		end
		shd.Size = UDim2.fromScale(1, 1)
		shd.Position = UDim2.fromScale(0, 0)
		shd.BackgroundColor3 = INK_BLACK
		shd.BackgroundTransparency = 1
		shd.BorderSizePixel = 0
		shd.Active = false
		shd.Interactable = false
		shd.Visible = false
		shd.ZIndex = 4
		local shdGrad = ensureGradient(shd, "RZ_ShadowGrad")
		shdGrad.Rotation = 146
		shdGrad.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0.00, 1.00),
			NumberSequenceKeypoint.new(0.46, 0.96),
			NumberSequenceKeypoint.new(0.76, 0.46),
			NumberSequenceKeypoint.new(1.00, 0.14),
		})
		shadowSideOverlay = shd

		-- ZIndex 5: Dark silhouetted shoulder/claw tendrils sweeping lower-left & lower-right frame edges by 950 ms
		local function ensureFgClaw(name: string, anchor: Vector2, gradRot: number): (ImageLabel, UIScale)
			local ex = js:FindFirstChild(name)
			local img: ImageLabel
			if ex and ex:IsA("ImageLabel") then
				img = ex
			else
				img = Instance.new("ImageLabel")
				img.Name = name
				img.Parent = js
			end
			img.AnchorPoint = anchor
			img.Position = UDim2.fromScale(if anchor.X < 0.5 then -0.14 else 1.14, 1.08)
			img.Size = UDim2.fromScale(0.60, 0.72)
			img.BackgroundTransparency = 1
			img.BorderSizePixel = 0
			img.ImageColor3 = Color3.fromRGB(10, 14, 18)
			img.ImageTransparency = 1
			img.ScaleType = Enum.ScaleType.Crop
			img.Active = false
			img.Interactable = false
			img.Visible = false
			img.ZIndex = 5

			local g = ensureGradient(img, "RZ_ClawFeather")
			g.Rotation = gradRot
			g.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0.00, 0.08),
				NumberSequenceKeypoint.new(0.26, 0.30),
				NumberSequenceKeypoint.new(0.52, 1.00),
				NumberSequenceKeypoint.new(1.00, 1.00),
			})

			local exSc = img:FindFirstChild("RZ_ClawScale")
			local sc: UIScale
			if exSc and exSc:IsA("UIScale") then
				sc = exSc
			else
				sc = Instance.new("UIScale")
				sc.Name = "RZ_ClawScale"
				sc.Scale = 1
				sc.Parent = img
			end
			return img, sc
		end

		local fcl, fclScale = ensureFgClaw("FgClawLeft", Vector2.new(0, 1), -42)
		fgClawLeft = fcl
		fgClawLeftScale = fclScale
		local fcr, fcrScale = ensureFgClaw("FgClawRight", Vector2.new(1, 1), -138)
		fgClawRight = fcr
		fgClawRightScale = fcrScale

		-- ZIndex 5: Peripheral-only atmospheric dust & out-of-focus corridor light specks (ZERO dots over the face!)
		local dLayer = js:FindFirstChild("DustMotesLayer") :: Frame?
		if not dLayer then
			dLayer = Instance.new("Frame")
			dLayer.Name = "DustMotesLayer"
			dLayer.Parent = js
		end
		dLayer.Size = UDim2.fromScale(1, 1)
		dLayer.Position = UDim2.fromScale(0, 0)
		dLayer.BackgroundTransparency = 1
		dLayer.BorderSizePixel = 0
		dLayer.Active = false
		dLayer.Interactable = false
		dLayer.Visible = false
		dLayer.ZIndex = 5
		dustLayer = dLayer

		table.clear(dustMotes)
		for idx, seed in ipairs(PERIPHERAL_DUST_SEEDS) do
			local mName = "Mote_" .. idx
			local m = dLayer:FindFirstChild(mName) :: Frame?
			if not m then
				m = Instance.new("Frame")
				m.Name = mName
				m.Parent = dLayer
				local mc = Instance.new("UICorner")
				mc.CornerRadius = UDim.new(1, 0)
				mc.Parent = m
			end
			m.AnchorPoint = Vector2.new(0.5, 0.5)
			m.Position = UDim2.fromScale(seed.x, seed.y)
			m.Size = UDim2.fromOffset(seed.size, seed.size)
			m.BackgroundColor3 = if seed.isBokeh then Color3.fromRGB(172, 206, 224) else Color3.fromRGB(204, 218, 226)
			m.BackgroundTransparency = 1
			m.BorderSizePixel = 0
			m.Active = false
			m.Interactable = false
			m.ZIndex = 5

			local dx = seed.x - 0.5
			local dy = seed.y - 0.5
			local mag = math.max(0.10, math.sqrt(dx * dx + dy * dy))
			table.insert(dustMotes, {
				frame = m,
				baseX = seed.x,
				baseY = seed.y,
				dirX = (dx / mag) * 0.036,
				dirY = (dy / mag) * 0.036 + 0.008,
				depth = seed.depth,
				baseTrans = seed.trans,
			})
		end

		-- ZIndex 6: DESIGN.md Aftermath Surface (pure #0B0C0D ink + lingering ember eyes + subtle phase-drift echo, ZERO seam lines!)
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
			surf.ZIndex = 6
			surf.Parent = js
		else
			surf.ZIndex = 6
		end
		aftermathSurface = surf

		-- Explicitly hide legacy bordered GrungeLayer (caused rectangular inner seam)
		local oldGrunge = surf:FindFirstChild("GrungeLayer")
		if oldGrunge and oldGrunge:IsA("GuiObject") then
			oldGrunge.Visible = false
		end

		local ghost = surf:FindFirstChild("GhostBurn") :: ImageLabel?
		if not ghost then
			ghost = Instance.new("ImageLabel")
			ghost.Name = "GhostBurn"
			ghost.AnchorPoint = Vector2.new(0.5, 0.5)
			ghost.Position = UDim2.fromScale(0.5, 0.5)
			ghost.Size = UDim2.fromScale(LAYER_OVERSCAN, LAYER_OVERSCAN)
			ghost.BackgroundTransparency = 1
			ghost.BorderSizePixel = 0
			ghost.ImageColor3 = BONE_MUTED
			ghost.ImageTransparency = 1
			ghost.ScaleType = Enum.ScaleType.Crop
			ghost.Active = false
			ghost.Interactable = false
			ghost.ZIndex = 6
			ghost.Parent = surf
		else
			ghost.Size = UDim2.fromScale(LAYER_OVERSCAN, LAYER_OVERSCAN)
			ghost.ZIndex = 6
			ghost.Visible = true
		end
		local gScale = ghost:FindFirstChild("RZ_GhostScale")
		if gScale and gScale:IsA("UIScale") then
			aftermathGhostScale = gScale
		else
			local sc = Instance.new("UIScale")
			sc.Name = "RZ_GhostScale"
			sc.Scale = 1.24
			sc.Parent = ghost
			aftermathGhostScale = sc
		end
		aftermathGhost = ghost

		-- Soft lateral phase-drift distortion ghost for signal-loss collapse (ZERO horizontal line seams!)
		local dGhost, dGhostScale = ensureScaledImageLayer(surf, "AftermathDriftGhost", 6)
		aftermathDriftGhost = dGhost
		aftermathDriftGhostScale = dGhostScale

		local scratches = surf:FindFirstChild("ScratchesLayer") :: ImageLabel?
		if not scratches then
			scratches = Instance.new("ImageLabel")
			scratches.Name = "ScratchesLayer"
			scratches.AnchorPoint = Vector2.new(0.5, 0.5)
			scratches.Position = UDim2.fromScale(0.5, 0.5)
			scratches.Size = UDim2.fromScale(1.16, 1.16)
			scratches.BackgroundTransparency = 1
			scratches.BorderSizePixel = 0
			scratches.Image = UiTheme.Textures.Scratches
			scratches.ImageColor3 = BONE_WHITE
			scratches.ImageTransparency = 1
			scratches.ScaleType = Enum.ScaleType.Stretch
			scratches.Active = false
			scratches.Interactable = false
			scratches.ZIndex = 7
			scratches.Parent = surf
		else
			scratches.AnchorPoint = Vector2.new(0.5, 0.5)
			scratches.Position = UDim2.fromScale(0.5, 0.5)
			scratches.Size = UDim2.fromScale(1.16, 1.16)
			scratches.ZIndex = 7
		end
		aftermathScratches = scratches

		-- ZIndex 8-9: Seamless Oversized Radial Vignettes (100% feathered, ZERO rectangular or horizontal seams!)
		collapseVignette = ensureRadialVignette(js, "CollapseVignette", INK_BLACK, 1.22, 8)
		dangerRadialVignette = ensureRadialVignette(js, "DangerRadialVignette", DANGER_RED, 1.20, 8)
		innerDarkRadial = ensureRadialVignette(js, "InnerDarkRadial", INK_BLACK, 1.10, 9)

		-- ZIndex 10: Subtle analog scanlines (used softly on Aftermath only; off on crisp Peak)
		local scan = js:FindFirstChild("AnalogScanlines") :: ImageLabel?
		if not scan then
			scan = Instance.new("ImageLabel")
			scan.Name = "AnalogScanlines"
			scan.Size = UDim2.fromScale(1, 1)
			scan.BackgroundTransparency = 1
			scan.BorderSizePixel = 0
			scan.Image = UiTheme.Textures.Scanlines
			scan.ImageColor3 = BONE_WHITE
			scan.ImageTransparency = 0.94
			scan.ScaleType = Enum.ScaleType.Tile
			scan.TileSize = UDim2.fromOffset(64, 64)
			scan.Active = false
			scan.Interactable = false
			scan.Visible = false
			scan.ZIndex = 10
			scan.Parent = js
		else
			scan.ZIndex = 10
		end
		analogScanlines = scan

		-- ZIndex 11: DESIGN.md Aftermath Stamp (slanted ink tape bar + bone stencil title + 0.0 Hz cyan waveform)
		local stamp = js:FindFirstChild("AftermathStamp") :: Frame?
		if not stamp then
			stamp = Instance.new("Frame")
			stamp.Name = "AftermathStamp"
			stamp.AnchorPoint = Vector2.new(0.5, 0.5)
			stamp.Position = UDim2.fromScale(0.5, 0.52)
			stamp.Size = UDim2.new(0.76, 0, 0, 150)
			stamp.BackgroundTransparency = 1
			stamp.BorderSizePixel = 0
			stamp.Active = false
			stamp.Interactable = false
			stamp.Visible = false
			stamp.ZIndex = 11
			stamp.Parent = js

			local sizeCon = Instance.new("UISizeConstraint")
			sizeCon.MaxSize = Vector2.new(640, 180)
			sizeCon.MinSize = Vector2.new(280, 120)
			sizeCon.Parent = stamp

			local bar = Instance.new("Frame")
			bar.Name = "SlantedInkBar"
			bar.AnchorPoint = Vector2.new(0.5, 0)
			bar.Position = UDim2.new(0.5, 0, 0, 6)
			bar.Size = UDim2.new(1, 0, 0, 62)
			bar.BackgroundColor3 = INK_BLACK
			bar.BackgroundTransparency = 0.14
			bar.BorderSizePixel = 0
			bar.Rotation = -1.8
			bar.Active = false
			bar.Interactable = false
			bar.ZIndex = 11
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
			rule.ZIndex = 12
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
			titleLbl.ZIndex = 13
			titleLbl.Parent = bar

			local titleCon = Instance.new("UITextSizeConstraint")
			titleCon.MinTextSize = 20
			titleCon.MaxTextSize = 40
			titleCon.Parent = titleLbl

			local waveRow = Instance.new("Frame")
			waveRow.Name = "WaveformRow"
			waveRow.AnchorPoint = Vector2.new(0.5, 0)
			waveRow.Position = UDim2.new(0.5, 0, 0, 82)
			waveRow.Size = UDim2.fromOffset(228, 28)
			waveRow.BackgroundTransparency = 1
			waveRow.BorderSizePixel = 0
			waveRow.Active = false
			waveRow.Interactable = false
			waveRow.ZIndex = 12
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
			baseline.ZIndex = 12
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
				seg.ZIndex = 13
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
			subLbl.ZIndex = 13
			subLbl.Parent = stamp
		else
			stamp.ZIndex = 11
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

		-- ZIndex 14: Single-beat crimson hit flash frame (disabled under Reduce Flashing)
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
			flash.ZIndex = 14
			flash.Parent = js
		else
			flash.ZIndex = 14
		end
		impactFlash = flash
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
				eye.Size = UDim2.fromOffset(22, 5)
				eye.BackgroundColor3 = BONE_MUTED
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
				pupil.Size = UDim2.fromOffset(6, 2)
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

local function stageDustMotes(progress: number, opacityMult: number, durationSec: number, resetFirst: boolean)
	if not dustLayer then
		return
	end
	dustLayer.Visible = true
	local ti = if durationSec > 0.01
		then TweenInfo.new(durationSec, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		else nil
	for _, m in ipairs(dustMotes) do
		if resetFirst then
			m.frame.Position = UDim2.fromScale(m.baseX, m.baseY)
			m.frame.BackgroundTransparency = 1
		end
		local tx = m.baseX + m.dirX * m.depth * progress
		local ty = m.baseY + m.dirY * m.depth * progress
		local targetTrans = math.clamp(1 - (1 - m.baseTrans) * opacityMult, 0.34, 0.98)
		if ti then
			playTrackedTween(activeOverlayTweens, m.frame, ti, {
				Position = UDim2.fromScale(tx, ty),
				BackgroundTransparency = targetTrans,
			})
		else
			m.frame.Position = UDim2.fromScale(tx, ty)
			m.frame.BackgroundTransparency = targetTrans
		end
	end
end

local function resetOverlayImmediate()
	cancelTweens(activeOverlayTweens)
	if not fxGui then
		return
	end
	local js = fxGui:FindFirstChild("JumpscareOverlay") :: Frame?
	if not js then
		return
	end

	js.Visible = false
	js.BackgroundColor3 = INK_BLACK
	js.BackgroundTransparency = 1

	if corridorHazeGrad then
		corridorHazeGrad.Visible = false
		corridorHazeGrad.BackgroundTransparency = 1
	end

	local sImg = js:FindFirstChild("ScareImage") :: ImageLabel?
	if sImg then
		sImg.Visible = false
		sImg.ImageTransparency = 1
		sImg.ImageColor3 = Color3.new(1, 1, 1)
		sImg.Position = UDim2.fromScale(0.5, 0.5)
		sImg.Rotation = 0
	end
	if peakScale then
		peakScale.Scale = 1
	end
	if depthGhost then
		depthGhost.Visible = false
		depthGhost.ImageTransparency = 1
		depthGhost.Position = UDim2.fromScale(0.5, 0.5)
		depthGhost.Rotation = 0
	end
	if depthGhostScale then
		depthGhostScale.Scale = 1
	end
	if motionTrail then
		motionTrail.Visible = false
		motionTrail.ImageTransparency = 1
		motionTrail.Position = UDim2.fromScale(0.5, 0.5)
		motionTrail.Rotation = 0
	end
	if motionTrailScale then
		motionTrailScale.Scale = 1
	end
	if jawParallax then
		jawParallax.Visible = false
		jawParallax.ImageTransparency = 1
		jawParallax.Position = UDim2.fromScale(0.5, 0.5)
		jawParallax.Rotation = 0
	end
	if jawParallaxScale then
		jawParallaxScale.Scale = 1
	end
	if jawSpecular then
		jawSpecular.Visible = false
		jawSpecular.ImageTransparency = 1
		jawSpecular.Position = UDim2.fromScale(0.5, 0.5)
		jawSpecular.Rotation = 0
	end
	if jawSpecularScale then
		jawSpecularScale.Scale = 1
	end
	if directionalRimOverlay then
		directionalRimOverlay.Visible = false
		directionalRimOverlay.BackgroundTransparency = 1
	end
	if shadowSideOverlay then
		shadowSideOverlay.Visible = false
		shadowSideOverlay.BackgroundTransparency = 1
	end
	if fgClawLeft then
		fgClawLeft.Visible = false
		fgClawLeft.ImageTransparency = 1
		fgClawLeft.Position = UDim2.fromScale(-0.14, 1.08)
		fgClawLeft.Rotation = 0
	end
	if fgClawLeftScale then
		fgClawLeftScale.Scale = 1
	end
	if fgClawRight then
		fgClawRight.Visible = false
		fgClawRight.ImageTransparency = 1
		fgClawRight.Position = UDim2.fromScale(1.14, 1.08)
		fgClawRight.Rotation = 0
	end
	if fgClawRightScale then
		fgClawRightScale.Scale = 1
	end
	if dustLayer then
		dustLayer.Visible = false
		for _, m in ipairs(dustMotes) do
			m.frame.BackgroundTransparency = 1
			m.frame.Position = UDim2.fromScale(m.baseX, m.baseY)
		end
	end
	if collapseVignette then
		collapseVignette.Visible = false
		collapseVignette.ImageTransparency = 1
	end
	if dangerRadialVignette then
		dangerRadialVignette.Visible = false
		dangerRadialVignette.ImageTransparency = 1
	end
	if innerDarkRadial then
		innerDarkRadial.Visible = false
		innerDarkRadial.ImageTransparency = 1
	end
	if aftermathSurface then
		aftermathSurface.Visible = false
		aftermathSurface.BackgroundTransparency = 1
	end
	if aftermathGhost then
		aftermathGhost.ImageTransparency = 1
		aftermathGhost.Rotation = 0
		aftermathGhost.Position = UDim2.fromScale(0.5, 0.5)
	end
	if aftermathGhostScale then
		aftermathGhostScale.Scale = 1.24
	end
	if aftermathDriftGhost then
		aftermathDriftGhost.Visible = false
		aftermathDriftGhost.ImageTransparency = 1
		aftermathDriftGhost.Position = UDim2.fromScale(0.5, 0.5)
		aftermathDriftGhost.Rotation = 0
	end
	if aftermathDriftGhostScale then
		aftermathDriftGhostScale.Scale = 1.24
	end
	if aftermathScratches then
		aftermathScratches.ImageTransparency = 1
	end
	if analogScanlines then
		analogScanlines.Visible = false
		analogScanlines.ImageTransparency = 0.94
	end
	if aftermathStamp then
		aftermathStamp.Visible = false
	end
	if impactFlash then
		impactFlash.Visible = false
		impactFlash.BackgroundTransparency = 1
	end
end

-- Keeps all 5 scare stills + radial vignette/scratches/scanlines GPU-resident so frame 1 never flashes blank
local function preloadScareAssetsAsync()
	if warmCacheBuilt or not fxGui then
		return
	end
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
		if allLoaded then
			return
		end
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

-- === Core 4-Stage Encounter Director (On-Contact Loom -> Crimson Lunge -> 3D-Form Peak & Snap -> Signal-Loss Collapse) ===
local function playEncounterSequence(spec: EncounterSpec)
	if not fxGui then
		return
	end
	ensureOverlayLayers()
	local js = fxGui:FindFirstChild("JumpscareOverlay") :: Frame?
	if not js then
		return
	end
	local sImg = js:FindFirstChild("ScareImage") :: ImageLabel?
	local sTxt = js:FindFirstChild("ScareText") :: TextLabel?
	local isImmediate = spec.immediateContactLoom == true

	scareToken += 1
	local tok = scareToken
	local reduced = isReduced()

	clearCaptureFace()
	restoreDimmedLights()
	resetOverlayImmediate()
	hideHudsForScare()

	local cleanTitle = sanitizeText(spec.aftermathTitle)
	local cleanSub = sanitizeText(spec.aftermathSub)
	if sTxt then
		sTxt.Text = cleanTitle
		sTxt.Visible = false
	end

	task.spawn(function()
		waitWarmCacheReady(if isImmediate then 0.02 else 0.06)
		if scareToken ~= tok then
			return
		end

		local creatureImg = spec.creatureStill

		-- Assign the single creature asset across all overscanned parallax, specular & claw layers up front
		if depthGhost then
			depthGhost.Image = creatureImg
		end
		if motionTrail then
			motionTrail.Image = creatureImg
		end
		if jawParallax then
			jawParallax.Image = creatureImg
		end
		if jawSpecular then
			jawSpecular.Image = creatureImg
		end
		if fgClawLeft then
			fgClawLeft.Image = creatureImg
		end
		if fgClawRight then
			fgClawRight.Image = creatureImg
		end

		-- =====================================================================
		-- STAGE 1: BUILD / ON-CONTACT LOOM (200 ms: creature already large & in-world for EchoCapture!)
		-- =====================================================================
		js.Visible = true
		js.BackgroundColor3 = INK_BLACK
		js.BackgroundTransparency = if isImmediate then 0.56 else 1

		applyWorldCollapse(
			spec.worldSat,
			spec.worldBright,
			spec.worldContrast,
			spec.worldTint,
			if reduced then 4 else 11,
			math.max(0.08, spec.buildSec * 0.80)
		)

		if spec.killLocalLights then
			killNearbyLightsTemporarily(46, spec.buildSec + spec.lungeSec + spec.peakSec + spec.biteSnapSec + 0.35, tok)
		end

		local buildTi =
			TweenInfo.new(math.max(0.08, spec.buildSec * 0.85), Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

		if corridorHazeGrad then
			corridorHazeGrad.Visible = true
			corridorHazeGrad.BackgroundTransparency = if isImmediate then 0.42 else 0.78
			playTrackedTween(activeOverlayTweens, corridorHazeGrad, buildTi, {
				BackgroundTransparency = if isImmediate then 0.36 else 0.56,
			})
		end

		if collapseVignette then
			collapseVignette.Visible = true
			collapseVignette.ImageTransparency = if isImmediate then 0.34 else 1
			playTrackedTween(activeOverlayTweens, collapseVignette, buildTi, {
				ImageTransparency = if reduced then 0.32 else 0.16,
			})
		end
		if innerDarkRadial then
			innerDarkRadial.Visible = true
			innerDarkRadial.ImageTransparency = if isImmediate then 0.48 else 1
			playTrackedTween(activeOverlayTweens, innerDarkRadial, buildTi, {
				ImageTransparency = if reduced then 0.44 else 0.28,
			})
		end

		if spec.buildStill and spec.buildStill ~= "" and sImg then
			-- Dedicated build-beat still (e.g. Mimic standing motionless in the hallway before striking)
			sImg.Image = spec.buildStill
			sImg.ImageColor3 = Color3.fromRGB(208, 220, 226)
			sImg.Position = UDim2.fromScale(0.5, 0.5)
			sImg.Rotation = 0
			sImg.ImageTransparency = 1
			sImg.Visible = true
			if peakScale then
				peakScale.Scale = 0.94
			end
			playTrackedTween(activeOverlayTweens, js, buildTi, { BackgroundTransparency = 0.20 })
			playTrackedTween(activeOverlayTweens, sImg, buildTi, {
				ImageTransparency = if reduced then 0.20 else 0.08,
			})
		elseif isImmediate and sImg and peakScale then
			-- Catch lands ON CONTACT: face is already present, large & off-axis over blurred corridor depth (zero dead black 00!)
			playTrackedTween(activeOverlayTweens, js, buildTi, {
				BackgroundTransparency = if reduced then 0.44 else 0.36,
			})
			if depthGhost and depthGhostScale then
				depthGhost.Visible = true
				depthGhost.ImageColor3 = Color3.fromRGB(64, 88, 102)
				depthGhost.ImageTransparency = 0.62
				depthGhost.Position = UDim2.fromScale(0.495, 0.525)
				depthGhost.Rotation = -0.8
				depthGhostScale.Scale = 0.86
				playTrackedTween(activeOverlayTweens, depthGhost, buildTi, {
					Position = UDim2.fromScale(0.508, 0.508),
					Rotation = -2.2,
				})
				playTrackedTween(activeOverlayTweens, depthGhostScale, buildTi, { Scale = 0.92 })
			end

			sImg.Image = creatureImg
			sImg.ImageColor3 = Color3.fromRGB(180, 208, 226)
			sImg.ImageTransparency = 0.20
			sImg.Position = UDim2.fromScale(0.500, 0.515)
			sImg.Rotation = -1.6
			sImg.Visible = true
			peakScale.Scale = 0.88
			playTrackedTween(activeOverlayTweens, sImg, buildTi, {
				Position = UDim2.fromScale(0.515, 0.500),
				Rotation = if reduced then -1.2 else -3.2,
				ImageTransparency = if reduced then 0.16 else 0.10,
			})
			playTrackedTween(activeOverlayTweens, peakScale, buildTi, { Scale = 0.96 })

			if directionalRimOverlay then
				directionalRimOverlay.Visible = true
				directionalRimOverlay.BackgroundColor3 = Color3.fromRGB(178, 224, 246)
				directionalRimOverlay.BackgroundTransparency = 0.58
			end
			if shadowSideOverlay then
				shadowSideOverlay.Visible = true
				shadowSideOverlay.BackgroundTransparency = 0.34
			end
			stageDustMotes(0.38, 0.82, math.max(0.10, spec.buildSec), true)
		end

		if spec.buildSec > 0 then
			task.wait(spec.buildSec)
		end
		if scareToken ~= tok then
			return
		end

		-- =====================================================================
		-- STAGE 2: ESCALATING CRIMSON LUNGE FLASH (350 ms: keeps r3 red wash + overscanned off-axis ramp!)
		-- =====================================================================
		-- Brief 1-frame ink vacuum cut for delayed scares (skipped for on-contact capture & Reduce Flashing)
		if not reduced and not isImmediate then
			js.BackgroundColor3 = INK_BLACK
			js.BackgroundTransparency = 0
			if sImg then
				sImg.Visible = false
			end
			task.wait(0.03)
			if scareToken ~= tok then
				return
			end
		end

		if spec.onHitAudio then
			spec.onHitAudio()
		end
		if spec.onHit3D then
			spec.onHit3D()
		end

		-- Seamless radial vignettes active throughout Peak (ZERO rectangular edge frames, ZERO seam lines)
		if collapseVignette then
			collapseVignette.Visible = true
			collapseVignette.ImageTransparency = if reduced then 0.26 else 0.14
		end
		if innerDarkRadial then
			innerDarkRadial.Visible = true
			innerDarkRadial.ImageTransparency = if reduced then 0.40 else 0.26
		end

		if reduced then
			-- Reduce Flashing: smooth continuous approach over subtle blurred corridor (no flash, no violent snap)
			js.BackgroundColor3 = INK_BLACK
			js.BackgroundTransparency = if isImmediate then 0.36 else 0.50
			playTrackedTween(
				activeOverlayTweens,
				js,
				TweenInfo.new(0.20, Enum.EasingStyle.Sine, Enum.EasingDirection.Out),
				{ BackgroundTransparency = 0.14 }
			)
			if dangerRadialVignette then
				dangerRadialVignette.Visible = spec.useDangerAccent
				dangerRadialVignette.ImageTransparency = 0.66
			end
			if directionalRimOverlay then
				directionalRimOverlay.Visible = true
				directionalRimOverlay.BackgroundColor3 = Color3.fromRGB(184, 226, 246)
				directionalRimOverlay.BackgroundTransparency = 0.54
			end
			if shadowSideOverlay then
				shadowSideOverlay.Visible = true
				shadowSideOverlay.BackgroundTransparency = 0.32
			end
			if sImg then
				local totalPeak = spec.lungeSec + spec.peakSec + spec.biteSnapSec
				local gentleTi = TweenInfo.new(totalPeak, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
				sImg.Image = creatureImg
				sImg.ImageColor3 = spec.peakTint
				if not isImmediate then
					sImg.Position = UDim2.fromScale(0.5, 0.5)
					sImg.Rotation = 0
					sImg.ImageTransparency = 1
					if peakScale then
						peakScale.Scale = 0.94
					end
				end
				sImg.Visible = true
				if peakScale then
					playTrackedTween(activeOverlayTweens, peakScale, gentleTi, { Scale = 1.12 })
				end
				playTrackedTween(activeOverlayTweens, sImg, gentleTi, {
					Position = UDim2.fromScale(0.50, 0.45),
					Rotation = -2.2,
				})
				playTrackedTween(
					activeOverlayTweens,
					sImg,
					TweenInfo.new(0.18, Enum.EasingStyle.Sine, Enum.EasingDirection.Out),
					{ ImageTransparency = 0.06 }
				)
			end
			stageDustMotes(1.30, 0.84, spec.lungeSec + spec.peakSec + spec.biteSnapSec, not isImmediate)
			playAftershockTail(spec.fearDelta, spec.withTinnitus)
			task.wait(spec.lungeSec + spec.peakSec + spec.biteSnapSec)
			if scareToken ~= tok then
				return
			end
		else
			-- Full-intensity Stage 2: Escalating Crimson Flash Lunge (preserves r3 red wash + blurred room depth!)
			js.BackgroundColor3 = INK_BLACK
			js.BackgroundTransparency = 0.24

			if corridorHazeGrad then
				corridorHazeGrad.Visible = true
				corridorHazeGrad.BackgroundColor3 = if spec.useDangerAccent
					then Color3.fromRGB(78, 26, 26)
					else Color3.fromRGB(40, 58, 70)
				corridorHazeGrad.BackgroundTransparency = 0.46
			end

			if impactFlash then
				impactFlash.Visible = true
				impactFlash.BackgroundColor3 = if spec.useDangerAccent then DANGER_RED else BONE_WHITE
				impactFlash.BackgroundTransparency = if spec.useDangerAccent then 0.54 else 0.72
				playTrackedTween(
					activeOverlayTweens,
					impactFlash,
					TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
					{ BackgroundTransparency = 1 }
				)
			end

			if dangerRadialVignette then
				dangerRadialVignette.Visible = spec.useDangerAccent
				dangerRadialVignette.ImageTransparency = if spec.useDangerAccent then 0.26 else 1
			end

			if directionalRimOverlay then
				directionalRimOverlay.Visible = true
				directionalRimOverlay.BackgroundColor3 = if spec.useDangerAccent
					then Color3.fromRGB(246, 122, 108)
					else Color3.fromRGB(196, 232, 248)
				directionalRimOverlay.BackgroundTransparency = 0.42
			end
			if shadowSideOverlay then
				shadowSideOverlay.Visible = true
				shadowSideOverlay.BackgroundTransparency = 0.28
			end

			local lungeTi =
				TweenInfo.new(math.max(0.08, spec.lungeSec), Enum.EasingStyle.Cubic, Enum.EasingDirection.Out)

			if depthGhost and depthGhostScale then
				depthGhost.Visible = true
				depthGhost.ImageColor3 = Color3.fromRGB(116, 36, 36)
				depthGhost.ImageTransparency = 0.42
				depthGhost.Position = UDim2.fromScale(0.525, 0.520)
				depthGhost.Rotation = -4.2
				depthGhostScale.Scale = 0.93
				playTrackedTween(activeOverlayTweens, depthGhost, lungeTi, {
					Position = UDim2.fromScale(0.515, 0.490),
					Rotation = -3.8,
				})
				playTrackedTween(activeOverlayTweens, depthGhostScale, lungeTi, { Scale = 1.02 })
			end

			if sImg and peakScale then
				sImg.Image = creatureImg
				sImg.ImageColor3 = spec.lungeTint
				sImg.ImageTransparency = 0.08
				sImg.Position = UDim2.fromScale(0.515, 0.502)
				sImg.Rotation = -3.2
				sImg.Visible = true
				peakScale.Scale = 0.96
				playTrackedTween(activeOverlayTweens, sImg, lungeTi, {
					Position = UDim2.fromScale(0.524, 0.480),
					Rotation = -5.2,
					ImageTransparency = 0.05,
				})
				playTrackedTween(activeOverlayTweens, peakScale, lungeTi, { Scale = 1.08 })
			end

			-- Lagging crimson velocity echo creates visceral forward lunge blur on the same creature
			if motionTrail and motionTrailScale then
				motionTrail.Visible = true
				motionTrail.ImageColor3 = spec.lungeTint
				motionTrail.ImageTransparency = 0.50
				motionTrail.Position = UDim2.fromScale(0.535, 0.525)
				motionTrail.Rotation = -5.6
				motionTrailScale.Scale = 0.90
				playTrackedTween(activeOverlayTweens, motionTrail, lungeTi, {
					Position = UDim2.fromScale(0.520, 0.488),
					Rotation = -4.6,
					ImageTransparency = 0.78,
				})
				playTrackedTween(activeOverlayTweens, motionTrailScale, lungeTi, { Scale = 1.02 })
			end

			stageDustMotes(0.95, 1.00, math.max(0.08, spec.lungeSec), not isImmediate)
			playAftershockTail(spec.fearDelta, spec.withTinnitus)

			if spec.lungeSec > 0 then
				task.wait(spec.lungeSec)
				if scareToken ~= tok then
					return
				end
			end

			-- =====================================================================
			-- STAGE 3A: CRISP CYAN-WHITE PEAK LOCK (650 ms: 3D off-axis tilt, cold rim, wet jaw sheen)
			-- =====================================================================
			local peakTi = TweenInfo.new(math.max(0.10, spec.peakSec), Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

			js.BackgroundTransparency = 0.20
			if impactFlash then
				impactFlash.Visible = false
				impactFlash.BackgroundTransparency = 1
			end
			if motionTrail then
				motionTrail.Visible = false
			end
			if corridorHazeGrad then
				corridorHazeGrad.BackgroundColor3 = Color3.fromRGB(38, 60, 74)
				corridorHazeGrad.BackgroundTransparency = 0.52
			end
			if dangerRadialVignette and spec.useDangerAccent then
				playTrackedTween(
					activeOverlayTweens,
					dangerRadialVignette,
					TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
					{ ImageTransparency = 0.62 }
				)
			end
			-- One-sided cold steel directional rim light + opposing shadow falloff (full-screen gradients, ZERO face shapes)
			if directionalRimOverlay then
				directionalRimOverlay.Visible = true
				directionalRimOverlay.BackgroundColor3 = Color3.fromRGB(184, 228, 248)
				playTrackedTween(activeOverlayTweens, directionalRimOverlay, peakTi, {
					BackgroundTransparency = 0.44,
				})
			end
			if shadowSideOverlay then
				shadowSideOverlay.Visible = true
				playTrackedTween(activeOverlayTweens, shadowSideOverlay, peakTi, {
					BackgroundTransparency = 0.26,
				})
			end

			if depthGhost and depthGhostScale then
				depthGhost.ImageColor3 = Color3.fromRGB(84, 110, 126)
				depthGhost.ImageTransparency = 0.58
				playTrackedTween(activeOverlayTweens, depthGhost, peakTi, {
					Position = UDim2.fromScale(0.492, 0.478),
					Rotation = 2.0,
				})
				playTrackedTween(activeOverlayTweens, depthGhostScale, peakTi, { Scale = 1.10 })
			end

			-- Crisp cyan-white peak swinging off-axis (+4.4 deg) & continuing forward scale ramp (1.08 -> 1.18)
			if sImg and peakScale then
				sImg.ImageColor3 = spec.peakTint
				sImg.ImageTransparency = 0.05
				playTrackedTween(activeOverlayTweens, sImg, peakTi, {
					Position = UDim2.fromScale(0.484, 0.460),
					Rotation = 4.4,
				})
				playTrackedTween(activeOverlayTweens, peakScale, peakTi, { Scale = 1.18 })
			end

			-- Organic feathered wet specular highlight pass along the painted teeth & jaw (offset 3px toward key light)
			if jawSpecular and jawSpecularScale then
				jawSpecular.Visible = true
				jawSpecular.ImageColor3 = Color3.fromRGB(255, 252, 246)
				jawSpecular.ImageTransparency = 0.64
				jawSpecular.Position = UDim2.fromScale(0.521, 0.476)
				jawSpecular.Rotation = -5.2
				jawSpecularScale.Scale = 1.09
				playTrackedTween(activeOverlayTweens, jawSpecular, peakTi, {
					Position = UDim2.fromScale(0.481, 0.456),
					Rotation = 4.4,
					ImageTransparency = 0.56,
				})
				playTrackedTween(activeOverlayTweens, jawSpecularScale, peakTi, { Scale = 1.19 })
			end

			-- Dark shoulder/claw silhouettes starting to creep into the bottom frame edges
			if fgClawLeft and fgClawLeftScale and fgClawRight and fgClawRightScale then
				fgClawLeft.Visible = true
				fgClawRight.Visible = true
				fgClawLeft.Position = UDim2.fromScale(-0.16, 1.10)
				fgClawRight.Position = UDim2.fromScale(1.16, 1.10)
				fgClawLeft.Rotation = 1.5
				fgClawRight.Rotation = -1.5
				fgClawLeft.ImageTransparency = 0.68
				fgClawRight.ImageTransparency = 0.68
				fgClawLeftScale.Scale = 0.92
				fgClawRightScale.Scale = 0.92
				playTrackedTween(activeOverlayTweens, fgClawLeft, peakTi, {
					Position = UDim2.fromScale(-0.09, 1.08),
					Rotation = 4.5,
					ImageTransparency = 0.36,
				})
				playTrackedTween(activeOverlayTweens, fgClawRight, peakTi, {
					Position = UDim2.fromScale(1.09, 1.08),
					Rotation = -4.5,
					ImageTransparency = 0.36,
				})
				playTrackedTween(activeOverlayTweens, fgClawLeftScale, peakTi, { Scale = 1.08 })
				playTrackedTween(activeOverlayTweens, fgClawRightScale, peakTi, { Scale = 1.08 })
			end

			stageDustMotes(1.50, 0.96, math.max(0.10, spec.peakSec), false)

			if spec.peakSec > 0 then
				task.wait(spec.peakSec)
				if scareToken ~= tok then
					return
				end
			end

			-- =====================================================================
			-- STAGE 3B: VIOLENT OFF-AXIS BITE SNAP, WET JAW PARALLAX & EDGE CLAWS (950 ms)
			-- =====================================================================
			local snapDur = math.min(0.09, spec.biteSnapSec * 0.28)
			local crushDur = math.max(0.12, spec.biteSnapSec - snapDur)
			local snapTi = TweenInfo.new(snapDur, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
			local crushTi = TweenInfo.new(crushDur, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

			js.BackgroundTransparency = 0.08
			if dangerRadialVignette and spec.useDangerAccent then
				playTrackedTween(activeOverlayTweens, dangerRadialVignette, snapTi, { ImageTransparency = 0.26 })
			end
			if collapseVignette then
				playTrackedTween(activeOverlayTweens, collapseVignette, snapTi, { ImageTransparency = 0.06 })
			end
			if directionalRimOverlay then
				directionalRimOverlay.BackgroundColor3 = if spec.useDangerAccent
					then Color3.fromRGB(246, 174, 162)
					else Color3.fromRGB(206, 236, 250)
				playTrackedTween(activeOverlayTweens, directionalRimOverlay, snapTi, {
					BackgroundTransparency = 0.36,
				})
			end
			if shadowSideOverlay then
				playTrackedTween(activeOverlayTweens, shadowSideOverlay, snapTi, {
					BackgroundTransparency = 0.20,
				})
			end

			-- Background depth layer lags behind the surging skull for real 2.5D depth parallax
			if depthGhost and depthGhostScale then
				depthGhost.ImageColor3 = Color3.fromRGB(130, 52, 50)
				depthGhost.ImageTransparency = 0.50
				playTrackedTween(activeOverlayTweens, depthGhost, snapTi, {
					Position = UDim2.fromScale(0.506, 0.445),
					Rotation = -3.2,
				})
				playTrackedTween(activeOverlayTweens, depthGhostScale, snapTi, { Scale = 1.20 })
			end

			-- Hero skull snaps sharply off-axis (-6.6 deg) and surges aggressively into the lens
			if sImg and peakScale then
				sImg.ImageColor3 = spec.biteTint
				sImg.ImageTransparency = 0.02
				playTrackedTween(activeOverlayTweens, sImg, snapTi, {
					Position = UDim2.fromScale(0.520, 0.415),
					Rotation = -6.6,
				})
				playTrackedTween(activeOverlayTweens, peakScale, snapTi, { Scale = 1.30 })
			end

			-- Feathered lower-jaw parallax layer surges larger & lower so the maw visibly unhinges forward
			if jawParallax and jawParallaxScale then
				jawParallax.Visible = true
				jawParallax.ImageColor3 = Color3.fromRGB(248, 166, 154)
				jawParallax.ImageTransparency = 0.34
				jawParallax.Position = UDim2.fromScale(0.516, 0.445)
				jawParallax.Rotation = -6.4
				jawParallaxScale.Scale = 1.33
				playTrackedTween(activeOverlayTweens, jawParallax, snapTi, {
					Position = UDim2.fromScale(0.524, 0.468),
					Rotation = -7.4,
					ImageTransparency = 0.22,
				})
				playTrackedTween(activeOverlayTweens, jawParallaxScale, snapTi, { Scale = 1.42 })
			end

			-- Wet teeth/jaw specular rim intensifies as the fangs lunge into the key light
			if jawSpecular and jawSpecularScale then
				jawSpecular.Visible = true
				jawSpecular.ImageColor3 = Color3.fromRGB(255, 250, 242)
				playTrackedTween(activeOverlayTweens, jawSpecular, snapTi, {
					Position = UDim2.fromScale(0.521, 0.462),
					Rotation = -7.2,
					ImageTransparency = 0.48,
				})
				playTrackedTween(activeOverlayTweens, jawSpecularScale, snapTi, { Scale = 1.43 })
			end

			-- Dark shoulder/claw silhouettes sweep decisively into bottom-left & bottom-right frame edges!
			if fgClawLeft and fgClawLeftScale and fgClawRight and fgClawRightScale then
				playTrackedTween(activeOverlayTweens, fgClawLeft, snapTi, {
					Position = UDim2.fromScale(-0.03, 1.05),
					Rotation = 8.5,
					ImageTransparency = 0.14,
				})
				playTrackedTween(activeOverlayTweens, fgClawRight, snapTi, {
					Position = UDim2.fromScale(1.03, 1.05),
					Rotation = -8.5,
					ImageTransparency = 0.14,
				})
				playTrackedTween(activeOverlayTweens, fgClawLeftScale, snapTi, { Scale = 1.24 })
				playTrackedTween(activeOverlayTweens, fgClawRightScale, snapTi, { Scale = 1.24 })
			end

			-- Single ultra-brief crimson motion ghost on the snap beat
			if motionTrail and motionTrailScale then
				motionTrail.Visible = true
				motionTrail.ImageColor3 = spec.biteTint
				motionTrail.ImageTransparency = 0.58
				motionTrail.Position = UDim2.fromScale(0.484, 0.460)
				motionTrail.Rotation = 4.4
				motionTrailScale.Scale = 1.18
				playTrackedTween(activeOverlayTweens, motionTrail, snapTi, {
					ImageTransparency = 1,
					Position = UDim2.fromScale(0.528, 0.408),
					Rotation = -7.0,
				})
				playTrackedTween(activeOverlayTweens, motionTrailScale, snapTi, { Scale = 1.35 })
			end

			stageDustMotes(2.00, 1.04, snapDur, false)

			task.wait(snapDur)
			if scareToken ~= tok then
				return
			end
			if motionTrail then
				motionTrail.Visible = false
			end

			-- Continuous forward crush through the bite hold (zero static frames!)
			if sImg and peakScale then
				playTrackedTween(activeOverlayTweens, sImg, crushTi, {
					Position = UDim2.fromScale(0.510, 0.395),
					Rotation = -5.2,
				})
				playTrackedTween(activeOverlayTweens, peakScale, crushTi, { Scale = 1.40 })
			end
			if jawParallax and jawParallaxScale then
				playTrackedTween(activeOverlayTweens, jawParallax, crushTi, {
					Position = UDim2.fromScale(0.516, 0.452),
					Rotation = -6.2,
					ImageTransparency = 0.18,
				})
				playTrackedTween(activeOverlayTweens, jawParallaxScale, crushTi, { Scale = 1.52 })
			end
			if jawSpecular and jawSpecularScale then
				playTrackedTween(activeOverlayTweens, jawSpecular, crushTi, {
					Position = UDim2.fromScale(0.513, 0.448),
					Rotation = -6.0,
					ImageTransparency = 0.46,
				})
				playTrackedTween(activeOverlayTweens, jawSpecularScale, crushTi, { Scale = 1.53 })
			end
			if depthGhost and depthGhostScale then
				playTrackedTween(activeOverlayTweens, depthGhost, crushTi, {
					Position = UDim2.fromScale(0.502, 0.432),
					Rotation = -2.2,
				})
				playTrackedTween(activeOverlayTweens, depthGhostScale, crushTi, { Scale = 1.26 })
			end
			if fgClawLeft and fgClawLeftScale and fgClawRight and fgClawRightScale then
				playTrackedTween(activeOverlayTweens, fgClawLeft, crushTi, {
					Position = UDim2.fromScale(-0.01, 1.04),
					Rotation = 10.5,
					ImageTransparency = 0.08,
				})
				playTrackedTween(activeOverlayTweens, fgClawRight, crushTi, {
					Position = UDim2.fromScale(1.01, 1.04),
					Rotation = -10.5,
					ImageTransparency = 0.08,
				})
				playTrackedTween(activeOverlayTweens, fgClawLeftScale, crushTi, { Scale = 1.36 })
				playTrackedTween(activeOverlayTweens, fgClawRightScale, crushTi, { Scale = 1.36 })
			end
			stageDustMotes(2.55, 1.06, crushDur, false)

			task.wait(crushDur)
			if scareToken ~= tok then
				return
			end
		end

		clearCaptureFace()

		-- =====================================================================
		-- STAGE 4: SIGNAL-LOSS COLLAPSE AFTERMATH (1300 -> 1650 ms: vignette crush + lateral phase-drift, ZERO seam lines!)
		-- =====================================================================
		local accentCol = if spec.useDangerAccent then DANGER_RED else BONE_WHITE
		local decayDur = math.max(0.32, spec.aftermathSec)
		local decayTi = TweenInfo.new(decayDur, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)

		if corridorHazeGrad then
			corridorHazeGrad.Visible = false
		end
		if depthGhost then
			depthGhost.Visible = false
		end
		if motionTrail then
			motionTrail.Visible = false
		end
		if jawParallax then
			jawParallax.Visible = false
		end
		if jawSpecular then
			jawSpecular.Visible = false
		end
		if directionalRimOverlay then
			directionalRimOverlay.Visible = false
		end
		if shadowSideOverlay then
			shadowSideOverlay.Visible = false
		end
		if fgClawLeft then
			fgClawLeft.Visible = false
		end
		if fgClawRight then
			fgClawRight.Visible = false
		end
		if dustLayer then
			dustLayer.Visible = false
		end
		if impactFlash then
			impactFlash.Visible = false
			impactFlash.BackgroundTransparency = 1
		end

		if aftermathSurface then
			aftermathSurface.Visible = true
			aftermathSurface.BackgroundColor3 = INK_BLACK
			aftermathSurface.BackgroundTransparency = if reduced then 0.40 else 0.30
			playTrackedTween(
				activeOverlayTweens,
				aftermathSurface,
				TweenInfo.new(if reduced then 0.18 else 0.11, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ BackgroundTransparency = 0.03 }
			)
		end

		-- Lingering ember eyes & crack lines stay readable across 1300 -> 1650 ms while subtly receding into collapse
		if aftermathGhost and aftermathGhostScale then
			aftermathGhost.Image = creatureImg
			aftermathGhost.ImageColor3 = if spec.useDangerAccent then DANGER_RED:Lerp(BONE_MUTED, 0.48) else BONE_MUTED
			aftermathGhost.Position = UDim2.fromScale(0.50, 0.45)
			aftermathGhost.Rotation = if reduced then -0.8 else -3.6
			aftermathGhost.ImageTransparency = if reduced then 0.80 else 0.68
			aftermathGhostScale.Scale = if reduced then 1.14 else 1.26

			playTrackedTween(activeOverlayTweens, aftermathGhost, decayTi, {
				Position = UDim2.fromScale(0.492, 0.50),
				Rotation = if reduced then 0.2 else -1.4,
				ImageColor3 = if spec.useDangerAccent
					then DANGER_RED:Lerp(Color3.fromRGB(108, 128, 138), 0.54)
					else Color3.fromRGB(104, 118, 128),
				ImageTransparency = if reduced then 0.88 else 0.80,
			})
			playTrackedTween(activeOverlayTweens, aftermathGhostScale, decayTi, {
				Scale = if reduced then 1.06 else 1.10,
			})
		end

		-- Subtle lateral phase-drift distortion echo (gives signal-loss warp with ZERO horizontal seam lines!)
		if aftermathDriftGhost and aftermathDriftGhostScale then
			aftermathDriftGhost.Image = creatureImg
			aftermathDriftGhost.ImageColor3 = Color3.fromRGB(122, 180, 198)
			aftermathDriftGhost.Visible = not reduced
			aftermathDriftGhost.Position = UDim2.fromScale(0.522, 0.452)
			aftermathDriftGhost.Rotation = -4.2
			aftermathDriftGhost.ImageTransparency = 0.85
			aftermathDriftGhostScale.Scale = 1.27
			if not reduced then
				playTrackedTween(activeOverlayTweens, aftermathDriftGhost, decayTi, {
					Position = UDim2.fromScale(0.478, 0.504),
					Rotation = -0.8,
					ImageTransparency = 0.93,
				})
				playTrackedTween(activeOverlayTweens, aftermathDriftGhostScale, decayTi, {
					Scale = 1.11,
				})
			end
		end

		if aftermathScratches then
			aftermathScratches.Position = UDim2.fromScale(0.50, 0.49)
			aftermathScratches.ImageTransparency = 0.84
			playTrackedTween(activeOverlayTweens, aftermathScratches, decayTi, {
				Position = UDim2.fromScale(0.50, 0.52),
				ImageTransparency = 0.92,
			})
		end
		if analogScanlines then
			analogScanlines.Visible = true
			analogScanlines.ImageTransparency = if reduced then 0.96 else 0.94
		end
		if sImg then
			playTrackedTween(
				activeOverlayTweens,
				sImg,
				TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ ImageTransparency = 1 }
			)
		end

		-- Signal-loss radial vignette crush tightening cleanly from 1300 ms -> 1650 ms (ZERO seams!)
		if collapseVignette then
			collapseVignette.Visible = true
			collapseVignette.ImageTransparency = 0.16
			playTrackedTween(activeOverlayTweens, collapseVignette, decayTi, {
				ImageTransparency = 0.00,
			})
		end
		if innerDarkRadial then
			innerDarkRadial.Visible = true
			innerDarkRadial.ImageTransparency = 0.30
			playTrackedTween(activeOverlayTweens, innerDarkRadial, decayTi, {
				ImageTransparency = 0.04,
			})
		end
		if dangerRadialVignette then
			if spec.useDangerAccent then
				dangerRadialVignette.Visible = true
				dangerRadialVignette.ImageTransparency = if reduced then 0.68 else 0.32
				playTrackedTween(activeOverlayTweens, dangerRadialVignette, decayTi, {
					ImageTransparency = if reduced then 0.82 else 0.64,
				})
			else
				dangerRadialVignette.Visible = false
			end
		end

		-- Reveal DESIGN.md slanted tape stamp + collapsing 0.0 Hz cyan resonance waveform
		if aftermathStamp then
			aftermathStamp.Visible = true
		end
		if aftermathAccentRule then
			aftermathAccentRule.BackgroundColor3 = accentCol
			aftermathAccentRule.BackgroundTransparency = 0.10
		end
		if aftermathBar then
			aftermathBar.BackgroundTransparency = 0.12
		end
		if aftermathBarStroke then
			aftermathBarStroke.Color = accentCol
			aftermathBarStroke.Transparency = 0.52
		end
		if waveformBaseline then
			waveformBaseline.BackgroundColor3 = CYAN_ZERO
			waveformBaseline.BackgroundTransparency = 0.54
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

		for idx, seg in ipairs(waveformBars) do
			local targetH = WAVEFORM_SPIKE_HEIGHTS[idx] or 2
			seg.BackgroundColor3 = CYAN_ZERO
			seg.BackgroundTransparency = 0.10
			seg.Size = UDim2.fromOffset(3, targetH)
			if not reduced and targetH > 2 then
				playTrackedTween(
					activeOverlayTweens,
					seg,
					TweenInfo.new(math.max(0.28, decayDur * 0.66), Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
					{ Size = UDim2.fromOffset(3, 2) }
				)
			end
			playTrackedTween(activeOverlayTweens, seg, decayTi, {
				BackgroundTransparency = 0.36,
			})
		end

		task.wait(spec.aftermathSec)
		if scareToken ~= tok then
			return
		end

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
				task.delay(0.32, function()
					local fadeOut = TweenService:Create(
						veil,
						TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.Out),
						{
							BackgroundTransparency = 1,
						}
					)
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
		-- RELEASE: Smooth fade back to live facility + restore lights, HUDs, and CoreGui
		-- =====================================================================
		local relTi = TweenInfo.new(spec.releaseSec, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)

		if aftermathSurface then
			playTrackedTween(activeOverlayTweens, aftermathSurface, relTi, { BackgroundTransparency = 1 })
		end
		if aftermathGhost then
			playTrackedTween(activeOverlayTweens, aftermathGhost, relTi, { ImageTransparency = 1 })
		end
		if aftermathDriftGhost then
			playTrackedTween(activeOverlayTweens, aftermathDriftGhost, relTi, { ImageTransparency = 1 })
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
		if dangerRadialVignette then
			playTrackedTween(activeOverlayTweens, dangerRadialVignette, relTi, { ImageTransparency = 1 })
		end
		if innerDarkRadial then
			playTrackedTween(activeOverlayTweens, innerDarkRadial, relTi, { ImageTransparency = 1 })
		end
		if analogScanlines then
			playTrackedTween(activeOverlayTweens, analogScanlines, relTi, { ImageTransparency = 1 })
		end

		local jsFade = playTrackedTween(activeOverlayTweens, js, relTi, { BackgroundTransparency = 1 })
		releaseWorldCollapse(0.65)
		restoreDimmedLights()

		jsFade.Completed:Once(function()
			if scareToken == tok then
				resetOverlayImmediate()
				restoreHiddenHuds()
			end
		end)
	end)
end

-- === 1. ARCHIVE GLASS (corridor blackout build -> single-creature glass slam -> push-in -> aftermath) ===
local function playArchiveGlass(payload: any)
	local reduced = isReduced()
	AudioController.DuckAmbience(3.0, 0.03)
	AudioController.PlayOneShot("BassRumble", 0.62, 0.52)

	playEncounterSequence({
		buildSec = 0.68,
		buildStill = nil,
		killLocalLights = false, -- server runs sequentialLightBlackout
		worldTint = Color3.fromRGB(192, 206, 214),
		worldSat = -0.82,
		worldBright = -0.28,
		worldContrast = 0.34,
		creatureStill = Config.ImageAssets.ScareEcho01,
		lungeSec = 0.14,
		lungeTint = Color3.fromRGB(194, 210, 218),
		peakSec = 0.24,
		peakTint = Color3.fromRGB(238, 244, 248),
		biteSnapSec = 0.22,
		biteTint = Color3.fromRGB(246, 232, 228),
		useDangerAccent = false,
		aftermathTitle = tostring(payload.text or "SIGNAL BEHIND ARCHIVE GLASS"),
		aftermathSub = "0.0 Hz  |  GLASS IMPACT LOGGED",
		aftermathSec = 0.58,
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
			local face = clonePreparedEchoFace()
			if face and cam then
				local spawnPos = if typeof(payload.originPos) == "Vector3"
					then payload.originPos
					else (cam.CFrame.Position + cam.CFrame.LookVector * 8.0)
				face:PivotTo(CFrame.lookAt(spawnPos, cam.CFrame.Position))
				face.Parent = workspace
				activeWorldFace = face
			end
		end,
	})
end

-- === 2. LOCKER PEEK (creak -> vacuum -> heavy breath + restrained eyes peering through slats) ===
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

	applyWorldCollapse(-0.62, -0.22, 0.24, Color3.fromRGB(186, 200, 210), 2, 0.55)

	task.delay(0.42, function()
		if lockerPeekToken ~= tok then
			return
		end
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
							if lockerPeekToken ~= tok then
								return
							end
							TweenService
								:Create(eye, TweenInfo.new(0.55, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
									BackgroundTransparency = if reduced then 0.52 else 0.24,
								})
								:Play()
							if pin and pin:IsA("Frame") then
								TweenService
									:Create(pin, TweenInfo.new(0.55, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
										BackgroundTransparency = if reduced then 0.40 else 0.12,
									})
									:Play()
							end
						end)
					end
				end
			end

			task.delay(dur, function()
				if lockerPeekToken ~= tok then
					return
				end
				releaseWorldCollapse(0.60)
				if lockerEyesFrame then
					for _, eye in ipairs(lockerEyesFrame:GetChildren()) do
						if eye:IsA("Frame") then
							TweenService
								:Create(eye, TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.In), {
									BackgroundTransparency = 1,
								})
								:Play()
							local pin = eye:FindFirstChild("Pinpoint")
							if pin and pin:IsA("Frame") then
								TweenService
									:Create(pin, TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.In), {
										BackgroundTransparency = 1,
									})
									:Play()
							end
						end
					end
				end
				local tw =
					TweenService:Create(vents, TweenInfo.new(0.55, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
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

-- === 3. LIGHTS-OUT CORRIDOR (breaker drop -> silence vacuum -> doorway Echo push-in -> aftermath) ===
local function playCoreHallLightsOut(payload: any)
	local reduced = isReduced()
	AudioController.DuckAmbience(3.2, 0.03)
	AudioController.PlayOneShot("DampenerStabilized", 0.58, 0.72)
	AudioController.PlayKey("BreakerSnapCascade", 0.94, 0.74)

	playEncounterSequence({
		buildSec = 0.65,
		buildStill = nil,
		killLocalLights = false, -- server runs sequentialLightBlackout
		worldTint = Color3.fromRGB(186, 202, 212),
		worldSat = -0.84,
		worldBright = -0.32,
		worldContrast = 0.36,
		creatureStill = Config.ImageAssets.ScareEcho03,
		lungeSec = 0.14,
		lungeTint = Color3.fromRGB(190, 206, 216),
		peakSec = 0.24,
		peakTint = Color3.fromRGB(234, 242, 246),
		biteSnapSec = 0.24,
		biteTint = Color3.fromRGB(246, 224, 220),
		useDangerAccent = false,
		aftermathTitle = tostring(payload.text or "POWER FAILURE // CORRIDOR"),
		aftermathSub = "0.0 Hz  |  SECTOR 0 BLACKOUT",
		aftermathSec = 0.58,
		releaseSec = 0.28,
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
			local face = clonePreparedEchoFace()
			if face and cam then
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
			end
		end,
	})
end

-- === 4. MIMIC REVEAL SCARE (motionless corridor build -> consistent stalker lunge -> bite snap -> aftermath) ===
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
		creatureStill = Config.ImageAssets.ScareEcho02,
		lungeSec = 0.18,
		lungeTint = Color3.fromRGB(218, 78, 72),
		peakSec = 0.28,
		peakTint = Color3.fromRGB(238, 244, 246),
		biteSnapSec = 0.30,
		biteTint = Color3.fromRGB(252, 214, 206),
		useDangerAccent = true,
		aftermathTitle = tostring(payload.text or "IT WAS NEVER THEM"),
		aftermathSub = "-0.0 Hz  |  PHASE DRIFT DETECTED",
		aftermathSec = 0.68,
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
			local face = clonePreparedEchoFace()
			if face then
				captureFaceModel = face
				captureProgress = 0
				captureDuration = 0.55
				face.Parent = workspace
				ensureFaceLoop()
			end
		end,
	})
end

-- === 5. ECHO CAPTURE SCARE (Flagship: ONE creature ScareEcho04 across on-contact loom -> crimson flash -> cyan-white peak -> bite snap -> signal collapse) ===
-- Timeline calibrated (accounting for ~80-120ms RemoteEvent trigger latency) to hit every capture beat cleanly:
--   0.00-0.16s On-contact loom over blurred corridor (00 at 200ms) -> 0.16-0.40s Escalating crimson lunge flash (01 at 350ms)
--   -> 0.40-0.68s Crisp cyan-white peak, directional rim & wet jaw sheen (02 at 650ms)
--   -> 0.68-1.02s Violent off-axis bite snap, jaw parallax & edge claw silhouettes (03 at 950ms)
--   -> 1.02-1.80s Signal-loss vignette crush, lateral phase drift & lingering ember eyes (04 at 1300ms & 05 at 1650ms) -> Release
local function playCaptureScare(payload: any)
	local reduced = isReduced()
	AudioController.DuckAmbience(3.0, 0.03)
	AudioController.PlayOneShot("BassRumble", 0.58, 0.56)

	playEncounterSequence({
		buildSec = 0.16,
		buildStill = nil,
		immediateContactLoom = true,
		killLocalLights = true,
		worldTint = Color3.fromRGB(184, 206, 218),
		worldSat = -0.80,
		worldBright = -0.20,
		worldContrast = 0.34,
		creatureStill = Config.ImageAssets.ScareEcho04, -- Consistent single creature design across entire strike
		lungeSec = 0.24,
		lungeTint = Color3.fromRGB(234, 82, 74),
		peakSec = 0.28,
		peakTint = Color3.fromRGB(242, 248, 255),
		biteSnapSec = 0.34,
		biteTint = Color3.fromRGB(255, 224, 216),
		useDangerAccent = true,
		aftermathTitle = tostring(payload.text or "CAPTURED BY THE ECHO"),
		aftermathSub = "0.0 Hz  |  CARRIER LOST",
		aftermathSec = 0.78,
		releaseSec = 0.28,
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
			local face = clonePreparedEchoFace()
			if face then
				captureFaceModel = face
				captureProgress = 0
				captureDuration = 0.55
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
	restoreDimmedLights()
	resetOverlayImmediate()

	AudioController.DuckAmbience(3.4, 0.03)
	AudioController.PlayOneShot("BassRumble", 0.60, 0.46)
	AudioController.PlayKey("BreakerSnapCascade", 1.0, 0.84)

	applyWorldCollapse(-0.76, -0.26, 0.28, Color3.fromRGB(186, 198, 208), 3, 0.80)

	task.delay(0.85, function()
		if scareToken ~= breathTok then
			return
		end
		local cam = workspace.CurrentCamera
		local behindPos = if cam
			then (cam.CFrame.Position - cam.CFrame.LookVector * 2.4)
			else (if typeof(payload.originPos) == "Vector3" then payload.originPos else Vector3.zero)

		AudioController.PlayKey3D("BreathRightBehindNeck", behindPos, 28, 0.95)
		AudioController.PlayKey3D("EchoClicks", behindPos, 35, 0.78, 0.92)

		task.delay(0.45, function()
			if scareToken ~= breathTok then
				return
			end
			playEncounterSequence({
				buildSec = 0.06,
				buildStill = nil,
				killLocalLights = false,
				worldTint = Color3.fromRGB(186, 198, 208),
				worldSat = -0.84,
				worldBright = -0.32,
				worldContrast = 0.34,
				creatureStill = Config.ImageAssets.ScareEcho03,
				lungeSec = 0.14,
				lungeTint = Color3.fromRGB(196, 208, 218),
				peakSec = 0.22,
				peakTint = Color3.fromRGB(234, 240, 244),
				biteSnapSec = 0.22,
				biteTint = Color3.fromRGB(246, 224, 218),
				useDangerAccent = false,
				aftermathTitle = tostring(payload.text or "SOMETHING IS RIGHT BEHIND YOU"),
				aftermathSub = "0.0 Hz  |  ACOUSTIC ANOMALY",
				aftermathSec = 0.54,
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

	local stepDists = { 10.0, 5.5, 2.0 }
	for i, distBehind in ipairs(stepDists) do
		task.delay(0.35 + (i - 1) * 0.42, function()
			local cam = workspace.CurrentCamera
			if not cam then
				return
			end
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
		creatureStill = if reduced then Config.ImageAssets.ScareMimic01 else Config.ImageAssets.ScareEcho03,
		lungeSec = 0.14,
		lungeTint = Color3.fromRGB(184, 212, 226),
		peakSec = 0.22,
		peakTint = Color3.fromRGB(224, 238, 244),
		biteSnapSec = 0.18,
		biteTint = Color3.fromRGB(234, 242, 248),
		useDangerAccent = false,
		aftermathTitle = "PHANTOM SIGNAL",
		aftermathSub = "0.0 Hz  |  RELAYED BY " .. string.upper(senderName),
		aftermathSec = 0.44,
		releaseSec = 0.26,
		withTransitionVeil = false,
		fearDelta = 0.22,
		withTinnitus = false,
		onHitAudio = function()
			AudioController.PlayOneShot("PhantomVoice", 0.92, if reduced then 0.48 else 0.72)
			AudioController.PlayOneShot("JumpscareStinger", 1.06, if reduced then 0.42 else 0.66)
		end,
	})

	task.delay(1.05, function()
		if onPhantomCaptionCb then
			onPhantomCaptionCb(
				string.format(
					"A phantom haunted you (sent by %s). Disable player scares anytime in Settings.",
					senderName
				)
			)
		end
	end)
end

function JumpscareController.PlayScare(payload: any)
	if typeof(payload) ~= "table" then
		return
	end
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
			creatureStill = Config.ImageAssets.ScareEcho03,
			lungeSec = 0.14,
			lungeTint = Color3.fromRGB(198, 210, 220),
			peakSec = 0.22,
			peakTint = Color3.fromRGB(236, 242, 246),
			biteSnapSec = 0.20,
			biteTint = Color3.fromRGB(244, 228, 224),
			useDangerAccent = false,
			aftermathTitle = tostring(payload.text or "SIGNAL ANOMALY"),
			aftermathSub = "0.0 Hz  |  UNIDENTIFIED CONTACT",
			aftermathSec = 0.46,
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
	for _, ex in ipairs({ -0.22, 0.22 }) do
		local eye = addPart("SilhouetteEye", Vector3.new(0.14, 0.07, 0.08), Vector3.new(ex, 2.15, -0.58))
		eye.Color = Color3.fromRGB(185, 192, 196)
		eye.Material = Enum.Material.Glass
		eye.Reflectance = 0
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

			local distNow = if (c and dummy.PrimaryPart)
				then (dummy.PrimaryPart.Position - c.CFrame.Position).Magnitude
				else 999
			if litSec >= 0.22 or distNow <= 13.5 then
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
					pe.Color = ColorSequence.new(Color3.fromRGB(14, 16, 20), Color3.fromRGB(120, 136, 146))
					pe.Size =
						NumberSequence.new({ NumberSequenceKeypoint.new(0, 1.6), NumberSequenceKeypoint.new(1, 0) })
					pe.Transparency =
						NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.20), NumberSequenceKeypoint.new(1, 1) })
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
					worldTint = Color3.fromRGB(194, 210, 218),
					worldSat = -0.64,
					worldBright = -0.18,
					worldContrast = 0.22,
					creatureStill = Config.ImageAssets.ScareEcho03,
					lungeSec = 0.10,
					lungeTint = Color3.fromRGB(204, 220, 228),
					peakSec = 0.14,
					peakTint = Color3.fromRGB(224, 236, 240),
					biteSnapSec = 0.14,
					biteTint = Color3.fromRGB(234, 240, 244),
					useDangerAccent = false,
					aftermathTitle = "HALLWAY SIGNAL VANISHED",
					aftermathSub = "0.0 Hz  |  RESIDUAL STATIC",
					aftermathSec = 0.36,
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
	if distort < 0.2 then
		return
	end
	local now = os.clock()
	if (now - lastStutterTime) < (if isReduced() then 0.8 else 0.22) then
		return
	end
	lastStutterTime = now

	local map = workspace:FindFirstChild("Map")
	local arch = map and map:FindFirstChild("Architecture")
	local char = localPlayer.Character
	local hrp = char and char:FindFirstChild("HumanoidRootPart")
	if not (arch and hrp and hrp:IsA("BasePart")) then
		return
	end

	for _, desc in ipairs(arch:GetDescendants()) do
		if
			desc:IsA("PointLight")
			and desc.Parent
			and desc.Parent:IsA("BasePart")
			and desc.Parent.Name ~= "AlarmBeacon"
		then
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
	if not core then
		return
	end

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
				if not b.Parent then
					continue
				end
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
			restoreHiddenHuds()
			JumpscareController.ClearMimic()
		end
	end)
end

return JumpscareController
