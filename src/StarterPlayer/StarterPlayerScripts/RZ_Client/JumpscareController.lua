--!strict
-- StarterPlayerScripts.RZ_Client.JumpscareController
-- Encounter & jumpscare director for Resonance Zero (Gauntlet J r1).
-- The strike is the real sculpted Echo (ScareModels.RZ_ENT_EchoCapture): head, hinged jaw, torso and claws, animated by
-- key poses (CREATURE_TRACKS) on a black stage far outside the map, lit by one hard key light with real shadows.
--   * The camera is borrowed for the render only and handed back every frame (see CreatureStage).
--   * Reduce Flashing plays its own track: no cuts, no snap, no strobe.
--   * If the model is missing, the earlier 2D skull sequence plays instead with the same timing.
--   * os.clock deadlines keep the server timing: aftermath card from 910 ms, veil and release from 1830 ms.
-- No shake, sway, bob or FOV kick ever reaches the gameplay camera.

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
local savedFxDisplayOrder: number? = nil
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

-- Viewport-aware overscan: supports off-center 3/4 framing & sharp kinetic escalation without crop edges
local LAYER_BASE_WIDTH = 1.16
local function computeOverscanSize(): UDim2
	local cam = workspace.CurrentCamera
	local aspect = 16 / 9
	if cam and cam.ViewportSize.Y > 0 then
		aspect = cam.ViewportSize.X / cam.ViewportSize.Y
	end
	local baseH = math.clamp(LAYER_BASE_WIDTH * (aspect / (16 / 9)), 1.30, 1.48)
	return UDim2.fromScale(LAYER_BASE_WIDTH, baseH)
end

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
	creature: string?, -- CREATURE_TRACKS entry; the still below is only the fallback when the scare model is missing
	onCrack: (() -> ())?,
	onBite: (() -> ())?,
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

-- Studio-only capture time-scale hook: reads LocalPlayer:GetAttribute("RZ_ScareTimeScale") (default 1, ignored outside Studio)
local function getScareTimeScale(): number
	if not RunService:IsStudio() then
		return 1
	end
	local raw = localPlayer:GetAttribute("RZ_ScareTimeScale")
	if typeof(raw) == "number" and raw > 0 and raw == raw then
		return math.clamp(raw, 0.1, 50)
	end
	return 1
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

local function waitUntilDeadline(deadline: number, tok: number): boolean
	while scareToken == tok do
		local rem = deadline - os.clock()
		if rem <= 0.004 then
			return true
		end
		task.wait(math.min(rem, 0.025))
	end
	return false
end

-- Always resolves a live, enabled OverlayFxGui inside PlayerGui (prevents silent first-trigger failure on spawn/re-clone)
local function resolveFxGui(): ScreenGui?
	local pg = localPlayer:FindFirstChild("PlayerGui")
	if not pg then
		return nil
	end
	if fxGui and fxGui.Parent == pg then
		fxGui.Enabled = true
		fxGui.ResetOnSpawn = false
		return fxGui
	end
	local found = pg:FindFirstChild("OverlayFxGui")
	if not found then
		found = pg:WaitForChild("OverlayFxGui", 1)
	end
	if found and found:IsA("ScreenGui") then
		fxGui = found
		fxGui.Enabled = true
		fxGui.ResetOnSpawn = false
		warmCacheBuilt = false
		return fxGui
	end
	-- Last-resort fallback ScreenGui so a scare can NEVER fail to render on first trigger
	local created = Instance.new("ScreenGui")
	created.Name = "OverlayFxGui"
	created.ResetOnSpawn = false
	created.IgnoreGuiInset = true
	created.ScreenInsets = Enum.ScreenInsets.None
	created.DisplayOrder = 95
	created.Enabled = true
	created.Parent = pg
	fxGui = created
	warmCacheBuilt = false
	return fxGui
end

-- === Full-Bleed HUD & CoreGui Hiding / Clean Restoration ===
local function hideHudsForScare()
	if hudsHidden then
		return
	end
	hudsHidden = true
	table.clear(hiddenPlayerGuis)
	table.clear(savedCoreGuiStates)

	local activeFx = resolveFxGui()
	local pg = localPlayer:FindFirstChild("PlayerGui")
	if pg then
		for _, child in ipairs(pg:GetChildren()) do
			if child:IsA("ScreenGui") and child ~= activeFx and child.Name ~= "OverlayFxGui" and child.Enabled then
				child.Enabled = false
				table.insert(hiddenPlayerGuis, child)
			end
		end
	end

	if activeFx then
		activeFx.Enabled = true
		if savedFxDisplayOrder == nil then
			savedFxDisplayOrder = activeFx.DisplayOrder
		end
		if activeFx.DisplayOrder < 120 then
			activeFx.DisplayOrder = 120
		end
		local chaseVig = activeFx:FindFirstChild("ChaseVignette")
		if chaseVig and chaseVig:IsA("GuiObject") then
			savedChaseVigVisible = chaseVig.Visible
			chaseVig.Visible = false
		end
		local fearVig = activeFx:FindFirstChild("FearVignette")
		if fearVig and fearVig:IsA("GuiObject") then
			savedFearVigVisible = fearVig.Visible
			fearVig.Visible = false
		end
		local tunerPing = activeFx:FindFirstChild("TunerPingPulse")
		if tunerPing and tunerPing:IsA("GuiObject") then
			tunerPing.Visible = false -- a ping is over before any scare is, so it is not switched back on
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

-- HUD modes, act titles and the lift bar can switch themselves on in the middle of a scare
local function hideLateHuds()
	local pg = localPlayer:FindFirstChild("PlayerGui")
	if not (hudsHidden and pg) then
		return
	end
	for _, child in ipairs(pg:GetChildren()) do
		if child:IsA("ScreenGui") and child.Enabled and child ~= fxGui and child.Name ~= "OverlayFxGui" then
			child.Enabled = false
			if not table.find(hiddenPlayerGuis, child) then
				table.insert(hiddenPlayerGuis, child)
			end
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

	if fxGui and fxGui.Parent then
		if savedFxDisplayOrder ~= nil then
			fxGui.DisplayOrder = savedFxDisplayOrder
			savedFxDisplayOrder = nil
		end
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
	img.Size = computeOverscanSize()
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
	local activeFx = resolveFxGui()
	if not activeFx then
		return
	end
	-- Enforce true edge-to-edge full bleed (zero topbar inset strip) and guarantee live visibility
	activeFx.Enabled = true
	activeFx.ResetOnSpawn = false
	activeFx.IgnoreGuiInset = true
	activeFx.ScreenInsets = Enum.ScreenInsets.None

	local js = activeFx:FindFirstChild("JumpscareOverlay") :: Frame?
	if not js then
		js = Instance.new("Frame")
		js.Name = "JumpscareOverlay"
		js.BackgroundColor3 = INK_BLACK
		js.BackgroundTransparency = 1
		js.Visible = false
		js.ZIndex = 20
		js.Parent = activeFx
	end
	if js then
		js.ClipsDescendants = true
		js.ZIndex = math.max(js.ZIndex, 20)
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
			"JawSpecular",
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

		-- ZIndex 2: Primary hero creature layer (auto-creates ScareImage if missing so first trigger NEVER renders blank)
		local overscanSize = computeOverscanSize()
		local sImgExisting = js:FindFirstChild("ScareImage")
		local sImg: ImageLabel
		if sImgExisting and sImgExisting:IsA("ImageLabel") then
			sImg = sImgExisting
		else
			sImg = Instance.new("ImageLabel")
			sImg.Name = "ScareImage"
			sImg.Visible = false
			sImg.ImageTransparency = 1
			sImg.Parent = js
		end
		sImg.AnchorPoint = Vector2.new(0.5, 0.5)
		sImg.Position = UDim2.fromScale(0.5, 0.5)
		sImg.Size = overscanSize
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

		-- ZIndex 3: Brief velocity trail layer (lunge whip only; cleared before 02 so ZERO double-edged cracks!)
		local mt, mtScale = ensureScaledImageLayer(js, "MotionTrail", 3)
		motionTrail = mt
		motionTrailScale = mtScale

		-- ZIndex 3: Feathered lower-jaw unhinge layer (masked strictly below upper teeth to prevent cheek crack doubling)
		local jp, jpScale = ensureScaledImageLayer(js, "JawParallax", 3)
		local jpGrad = ensureGradient(jp, "RZ_JawParallaxGrad")
		jpGrad.Rotation = 90
		jpGrad.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0.00, 1.00),
			NumberSequenceKeypoint.new(0.64, 1.00),
			NumberSequenceKeypoint.new(0.73, 0.18),
			NumberSequenceKeypoint.new(0.84, 0.00),
			NumberSequenceKeypoint.new(1.00, 0.00),
		})
		jawParallax = jp
		jawParallaxScale = jpScale

		-- ZIndex 4: Full-screen one-sided directional rim / key light wash (spans 100% viewport -> ZERO shape borders!)
		local rim = js:FindFirstChild("DirectionalRimOverlay") :: Frame?
		if not rim then
			rim = Instance.new("Frame")
			rim.Name = "DirectionalRimOverlay"
			rim.Parent = js
		end
		rim.Size = UDim2.fromScale(1, 1)
		rim.Position = UDim2.fromScale(0, 0)
		rim.BackgroundColor3 = Color3.fromRGB(202, 232, 248)
		rim.BackgroundTransparency = 1
		rim.BorderSizePixel = 0
		rim.Active = false
		rim.Interactable = false
		rim.Visible = false
		rim.ZIndex = 4
		local rimGrad = ensureGradient(rim, "RZ_RimGrad")
		rimGrad.Rotation = 144
		rimGrad.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0.00, 0.34),
			NumberSequenceKeypoint.new(0.26, 0.72),
			NumberSequenceKeypoint.new(0.50, 1.00),
			NumberSequenceKeypoint.new(1.00, 1.00),
		})
		directionalRimOverlay = rim

		-- ZIndex 4: Full-screen opposing shadow falloff (deepens dark recesses & sculpts 3D form from one side)
		local shd = js:FindFirstChild("ShadowSideOverlay") :: Frame?
		if not shd then
			shd = Instance.new("Frame")
			shd.Name = "ShadowSideOverlay"
			shd.Parent = js
		end
		shd.Size = UDim2.fromScale(1, 1)
		shd.Position = UDim2.fromScale(0, 0)
		shd.BackgroundColor3 = Color3.fromRGB(7, 8, 10)
		shd.BackgroundTransparency = 1
		shd.BorderSizePixel = 0
		shd.Active = false
		shd.Interactable = false
		shd.Visible = false
		shd.ZIndex = 4
		local shdGrad = ensureGradient(shd, "RZ_ShadowGrad")
		shdGrad.Rotation = 144
		shdGrad.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0.00, 1.00),
			NumberSequenceKeypoint.new(0.42, 0.92),
			NumberSequenceKeypoint.new(0.72, 0.34),
			NumberSequenceKeypoint.new(1.00, 0.06),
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
			ghost.Size = overscanSize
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
			ghost.Size = overscanSize
			ghost.ZIndex = 6
			ghost.Visible = true
		end
		local gScale = ghost:FindFirstChild("RZ_GhostScale")
		if gScale and gScale:IsA("UIScale") then
			aftermathGhostScale = gScale
		else
			local sc = Instance.new("UIScale")
			sc.Name = "RZ_GhostScale"
			sc.Scale = 1.00
			sc.Parent = ghost
			aftermathGhostScale = sc
		end
		aftermathGhost = ghost

		-- Explicitly hide legacy lateral drift ghost (eliminates double-edged crack ghosting in aftermath)
		local oldDrift = surf:FindFirstChild("AftermathDriftGhost")
		if oldDrift and oldDrift:IsA("GuiObject") then
			oldDrift.Visible = false
		end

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
	local vents = activeFx:FindFirstChild("LockerVentsOverlay") :: Frame?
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
		aftermathGhostScale.Scale = 1.00
	end
	if aftermathScratches then
		aftermathScratches.Visible = false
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
		pcall(function()
			ContentProvider:PreloadAsync(ids)
		end)
	end)
end

-- Post-scare tinnitus ear-ringing + pounding heartbeat tail + Fear spike
local function playAftershockTail(fearDelta: number, withTinnitus: boolean?, timeScale: number?)
	if onFearSpikeCb then
		onFearSpikeCb(fearDelta)
	end
	local reduced = isReduced()
	local ts = timeScale or 1
	task.delay(0.38 * ts, function()
		AudioController.PlayOneShot("Heartbeat", 1.24, if reduced then 0.50 else 0.74)
		AudioController.PlayOneShot("HeavyBreathing", 1.06, if reduced then 0.40 else 0.60)
		if withTinnitus ~= false then
			AudioController.PlayKey("TinnitusRingTail", 1.0, if reduced then 0.30 else 0.52)
		end
	end)
end

-- === Creature Stage: the real sculpted Echo in a black void, one hard key light, real shadows ===
-- The camera is only BORROWED: moved in the last RenderStepped listener, handed back in PreAnimation right after the
-- frame is drawn. CameraType and CameraSubject are never written, and the game's own camera keeps running underneath.
type CreatureTrack = {
	length: number, -- seconds until the aftermath card; later keys play out dimly behind it
	fromStart: boolean, -- true: the lights die at once, false: the encounter's own build beat plays first
	hit: number,
	crack: number?,
	bite: number?,
	keyColor: Color3,
	keys: { { any } },
}

-- One key: time, ease INTO this key, x, y, distance, pitch, yaw, roll, jaw (rad), FOV, key, rim, wet light,
-- claws (0 out, 1 closing), red (0 the track's key colour, 1 impact red)
local WARM_KEY = Color3.fromRGB(255, 236, 214)
local COLD_KEY = Color3.fromRGB(196, 220, 236)
local IMPACT_RED = Color3.fromRGB(255, 160, 138) -- half neutral: the wet light turns the gums red, teeth stay bone

local CREATURE_TRACKS: { [string]: CreatureTrack } = {
	-- A held look, a lunge, neck snap in a blink of dark, claws, recoil, a reach with the jaw past its hinge,
	-- then the mouth goes over the lens and shuts
	Capture = {
		length = 1.030,
		fromStart = true,
		hit = 0.04,
		crack = 0.37,
		bite = 0.98,
		keyColor = WARM_KEY,
		keys = {
			{ 0.000, "cut", 0.03, 0.06, 1.34, 6, -8, 4, 0.04, 62, 5.00, 1.00, 0.30, -0.40, 0.00 },
			{ 0.040, "linear", 0.03, 0.06, 1.30, 6, -8, 4, 0.06, 62, 5.00, 1.00, 0.30, -0.40, 0.00 },
			{ 0.130, "linear", 0.03, 0.07, 1.24, 6, -7, 5, 0.08, 62, 5.00, 1.00, 0.30, -0.40, 0.00 },
			{ 0.165, "out", 0.05, 0.17, 0.94, -6, -20, 30, 0.80, 68, 5.00, 1.00, 1.20, -0.20, 0.00 },
			{ 0.220, "linear", 0.05, 0.18, 0.91, -8, -20, 32, 0.88, 68, 5.00, 1.00, 1.20, -0.10, 0.00 },
			{ 0.315, "push", -0.05, 0.26, 0.62, -16, -22, 10, 1.10, 73, 5.00, 1.00, 1.60, 0.30, 0.00 },
			{ 0.355, "linear", -0.05, 0.27, 0.58, -17, -22, 9, 1.14, 74, 5.00, 1.00, 1.60, 0.35, 0.00 },
			{ 0.365, "cut", -0.05, 0.27, 0.58, -17, -22, 9, 1.14, 74, 0.00, 1.00, 0.00, 0.35, 0.00 },
			{ 0.390, "cut", 0.00, 0.23, 0.86, -12, 20, -18, 0.95, 72, 5.00, 1.00, 1.20, 0.50, 0.00 },
			{ 0.435, "out", 0.00, 0.23, 0.80, -12, 20, -39, 1.16, 72, 5.00, 1.00, 1.40, 1.00, 0.00 },
			{ 0.600, "linear", 0.00, 0.24, 0.76, -12, 19, -35, 1.20, 72, 5.00, 1.00, 1.40, 1.05, 0.00 },
			{ 0.660, "out", 0.02, 0.10, 1.06, 5, 4, -12, 0.40, 70, 5.00, 1.00, 0.80, 0.80, 0.00 },
			{ 0.775, "push", -0.08, 0.29, 0.60, -22, -25, 13, 1.20, 75, 5.00, 0.70, 1.70, 1.05, 0.00 },
			{ 0.855, "smooth", -0.10, 0.29, 0.68, -20, -27, 11, 1.08, 75, 5.00, 0.70, 1.70, 0.96, 0.00 },
			{ 0.915, "push", -0.07, 0.27, 0.39, -21, -25, 18, 1.42, 82, 4.60, 0.70, 2.00, 1.14, 0.00 },
			{ 0.940, "linear", -0.07, 0.27, 0.37, -22, -25, 19, 1.46, 82, 4.60, 0.70, 2.10, 1.16, 0.00 },
			{ 0.945, "cut", 0.00, 0.27, 0.34, -10, -12, 8, 1.08, 62, 4.20, 0.70, 1.60, 1.12, 0.50 },
			{ 0.975, "linear", 0.00, 0.28, 0.33, -9, -12, 8, 0.98, 61, 4.20, 0.70, 1.60, 1.12, 0.50 },
			{ 1.000, "in", 0.00, 0.34, 0.32, -3, -12, 7, 0.24, 60, 4.20, 0.70, 1.40, 1.12, 0.50 },
			{ 1.025, "linear", 0.00, 0.34, 0.32, -2, -12, 7, 0.20, 58, 4.20, 0.70, 1.40, 1.12, 0.50 },
			{ 1.030, "cut", 0.00, 0.34, 0.32, -2, -12, 7, 0.20, 58, 1.20, 0.20, 0.30, 1.12, 0.50 },
			{ 1.190, "smooth", 0.00, 0.34, 0.32, -2, -12, 7, 0.20, 58, 0.00, 0.00, 0.00, 1.12, 0.50 },
		},
	},
	-- Stands there upright with its mouth shut, like a person, then the head tips over and the face comes apart
	Mimic = {
		length = 1.010,
		fromStart = true,
		hit = 0.40,
		crack = 0.34,
		bite = 0.96,
		keyColor = COLD_KEY,
		keys = {
			{ 0.000, "cut", 0.00, 0.05, 1.50, 6, 0, 0, 0.00, 56, 3.40, 1.00, 0.00, -0.40, 0.00 },
			{ 0.050, "linear", 0.00, 0.05, 1.50, 6, 0, 0, 0.00, 56, 3.40, 1.00, 0.00, -0.40, 0.00 },
			{ 0.320, "linear", 0.00, 0.05, 1.44, 6, 2, 0, 0.00, 56, 3.40, 1.00, 0.00, -0.40, 0.00 },
			{ 0.380, "out", -0.02, 0.08, 1.30, 2, 8, -34, 0.18, 60, 4.20, 1.00, 0.40, 0.00, 0.00 },
			{ 0.460, "out", 0.00, 0.20, 0.97, -10, 18, -32, 1.12, 68, 5.00, 1.00, 1.20, 0.50, 0.00 },
			{ 0.640, "linear", 0.00, 0.23, 0.84, -12, 18, -28, 1.20, 70, 5.00, 1.00, 1.40, 1.00, 0.00 },
			{ 0.765, "push", -0.08, 0.29, 0.60, -22, -25, 13, 1.20, 75, 5.00, 0.70, 1.70, 1.05, 0.00 },
			{ 0.835, "smooth", -0.10, 0.29, 0.68, -20, -27, 11, 1.08, 75, 5.00, 0.70, 1.70, 0.96, 0.00 },
			{ 0.895, "push", -0.07, 0.27, 0.39, -21, -25, 18, 1.42, 82, 4.60, 0.70, 2.00, 1.14, 0.00 },
			{ 0.920, "linear", -0.07, 0.27, 0.37, -22, -25, 19, 1.46, 82, 4.60, 0.70, 2.10, 1.16, 0.00 },
			{ 0.925, "cut", 0.00, 0.27, 0.34, -10, -12, 8, 1.08, 62, 4.20, 0.70, 1.60, 1.12, 0.50 },
			{ 0.955, "linear", 0.00, 0.28, 0.33, -9, -12, 8, 0.98, 61, 4.20, 0.70, 1.60, 1.12, 0.50 },
			{ 0.980, "in", 0.00, 0.34, 0.32, -3, -12, 7, 0.24, 60, 4.20, 0.70, 1.40, 1.12, 0.50 },
			{ 1.005, "linear", 0.00, 0.34, 0.32, -2, -12, 7, 0.20, 58, 4.20, 0.70, 1.40, 1.12, 0.50 },
			{ 1.010, "cut", 0.00, 0.34, 0.32, -2, -12, 7, 0.20, 58, 1.20, 0.20, 0.30, 1.12, 0.50 },
			{ 1.170, "smooth", 0.00, 0.34, 0.32, -2, -12, 7, 0.20, 58, 0.00, 0.00, 0.00, 1.12, 0.50 },
		},
	},
	-- The build beat already did the waiting: straight into the open mouth
	Slam = {
		length = 0.600,
		fromStart = false,
		hit = 0.04,
		bite = 0.55,
		keyColor = COLD_KEY,
		keys = {
			{ 0.000, "cut", 0.00, 0.10, 1.10, 0, 15, -13, 0.40, 66, 4.60, 1.00, 0.60, 0.10, 0.00 },
			{ 0.040, "out", 0.00, 0.10, 1.00, -4, 16, -16, 0.60, 68, 4.60, 1.00, 0.80, 0.30, 0.00 },
			{ 0.100, "out", 0.00, 0.21, 0.86, -11, 19, -34, 1.10, 72, 5.00, 1.00, 1.20, 0.90, 0.00 },
			{ 0.240, "linear", 0.00, 0.23, 0.78, -12, 19, -31, 1.20, 72, 5.00, 1.00, 1.40, 1.05, 0.00 },
			{ 0.350, "push", -0.08, 0.29, 0.60, -22, -25, 13, 1.20, 75, 5.00, 0.70, 1.70, 1.05, 0.00 },
			{ 0.425, "smooth", -0.10, 0.29, 0.68, -20, -27, 11, 1.08, 75, 5.00, 0.70, 1.70, 0.96, 0.00 },
			{ 0.485, "push", -0.07, 0.27, 0.39, -21, -25, 18, 1.42, 82, 4.60, 0.70, 2.00, 1.14, 0.00 },
			{ 0.510, "linear", -0.07, 0.27, 0.37, -22, -25, 19, 1.46, 82, 4.60, 0.70, 2.10, 1.16, 0.00 },
			{ 0.515, "cut", 0.00, 0.27, 0.34, -10, -12, 8, 1.08, 62, 4.20, 0.70, 1.60, 1.12, 0.50 },
			{ 0.545, "linear", 0.00, 0.28, 0.33, -9, -12, 8, 0.98, 61, 4.20, 0.70, 1.60, 1.12, 0.50 },
			{ 0.570, "in", 0.00, 0.34, 0.32, -3, -12, 7, 0.24, 60, 4.20, 0.70, 1.40, 1.12, 0.50 },
			{ 0.595, "linear", 0.00, 0.34, 0.32, -2, -12, 7, 0.20, 58, 4.20, 0.70, 1.40, 1.12, 0.50 },
			{ 0.600, "cut", 0.00, 0.34, 0.32, -2, -12, 7, 0.20, 58, 1.20, 0.20, 0.30, 1.12, 0.50 },
			{ 0.760, "smooth", 0.00, 0.34, 0.32, -2, -12, 7, 0.20, 58, 0.00, 0.00, 0.00, 1.12, 0.50 },
		},
	},
	-- Cosmetic and small scares: it only leans in from the edge, looks, and is gone
	Peek = {
		length = 0.520,
		fromStart = false,
		hit = 0.04,
		keyColor = COLD_KEY,
		keys = {
			{ 0.000, "cut", 1.30, 0.00, 1.05, 0, -36, 40, 0.10, 66, 0.0, 0.0, 0.00, 0.00, 0.0 },
			{ 0.040, "cut", 1.05, 0.00, 1.05, 0, -34, 38, 0.10, 66, 4.5, 1.5, 0.72, 0.00, 0.0 },
			{ 0.150, "out", 0.36, 0.08, 0.98, 0, -22, 28, 0.45, 66, 4.5, 1.5, 0.84, 0.00, 0.0 },
			{ 0.400, "linear", 0.28, 0.09, 0.88, -2, -18, 24, 0.80, 66, 4.5, 1.5, 0.96, 0.00, 0.0 },
			{ 0.480, "in", 1.70, 0.00, 1.10, 0, -36, 42, 0.20, 66, 4.0, 1.5, 0.72, 0.00, 0.0 },
			{ 0.500, "cut", 1.70, 0.00, 1.10, 0, -36, 42, 0.20, 66, 0.0, 0.0, 0.00, 0.00, 0.0 },
		},
	},
	-- Reduce Flashing: no cuts, no snap, no red, no strobe; the light swells once and sinks once
	Reduced = {
		length = 0.960,
		fromStart = true,
		hit = 0.10,
		keyColor = WARM_KEY,
		keys = {
			{ 0.000, "cut", 0.00, 0.08, 1.50, 4, -10, 10, 0.10, 62, 0.00, 0.00, 0.00, -0.40, 0.00 },
			{ 0.400, "smooth", 0.00, 0.11, 1.18, -2, -13, 14, 0.45, 64, 3.80, 0.80, 0.60, -0.20, 0.00 },
			{ 0.720, "smooth", -0.02, 0.18, 0.90, -12, -20, 18, 0.95, 66, 4.20, 0.80, 1.10, 0.80, 0.00 },
			{ 0.950, "smooth", -0.02, 0.18, 0.88, -12, -20, 18, 0.95, 66, 0.00, 0.00, 0.00, 0.80, 0.00 },
		},
	},
}

local CREATURE_PARTS = {
	"echo_head",
	"echo_jaw",
	"echo_torso",
	"echo_farmL",
	"echo_farmR",
	"echo_clawsL",
	"echo_clawsR",
}
local STAGE_CF = CFrame.new(3000, 1200, 3000) -- far outside the map; a black box shuts out sky and moonlight
local FILL_SHARE = 0.4 -- of the key light
local KEY_NEAR = Vector3.new(-0.66, 0.42, 0.22)
local KEY_FAR = Vector3.new(-1.0, -0.35, -0.15)
local WET_AT = CFrame.new(0, 3.44, -0.92) -- in front of the throat: red folds, black beyond
local WET_SHARE = 1.1
local FACE_CENTER = Vector3.new(0, 3.72, -1.2) -- rig space, front = -Z

local function clawRotation(pitch: number, yaw: number, roll: number): CFrame
	return CFrame.Angles(math.rad(pitch), math.rad(yaw), math.rad(roll))
end
-- Wrist placement in camera space: below the frame -> closing in from both edges
local CLAW_OUT = {
	L = CFrame.new(-1.35, -1.90, -1.00) * clawRotation(165, 160, 8),
	R = CFrame.new(1.30, -1.80, -1.00) * clawRotation(165, 200, -8),
}
local CLAW_IN = {
	L = CFrame.new(-0.80, -0.62, -0.80) * clawRotation(158, 160, 30),
	R = CFrame.new(0.74, -0.54, -0.80) * clawRotation(158, 200, -34),
}

type CreatureRig = {
	folder: Folder,
	parts: { [string]: { part: BasePart, rest: CFrame } },
	joints: { [string]: Vector3 },
	keyHost: BasePart,
	key: SpotLight,
	rimHost: BasePart,
	rim: SpotLight,
	wetHost: BasePart,
	wet: PointLight,
	fill: PointLight,
	place: PointLight,
	keyColor: Color3,
	dust: ParticleEmitter,
	breath: ParticleEmitter,
	breathHost: BasePart,
}

local CreatureStage = {
	rig = nil :: CreatureRig?,
	active = false,
	step = nil :: (() -> ())?,
	grade = nil :: ColorCorrectionEffect?,
	pose = table.create(13, 0) :: { number },
	-- Borrowed state, handed back after every drawn frame
	borrowed = false,
	camera = nil :: Camera?,
	cameraCF = CFrame.identity,
	cameraFocus = CFrame.identity,
	cameraFov = 70,
	exposure = 0,
	effects = {} :: { PostEffect },
	overlays = {} :: { GuiObject },
}

function CreatureStage.Build(): CreatureRig?
	local current = CreatureStage.rig
	if current and current.folder.Parent then
		return current
	end
	CreatureStage.rig = nil
	local models = Shared:FindFirstChild("ScareModels")
	local template = if models then models:FindFirstChild("RZ_ENT_EchoCapture") else nil
	if not template then
		return nil
	end

	local folder = Instance.new("Folder")
	folder.Name = "RZ_ScareStage"
	local parts: { [string]: { part: BasePart, rest: CFrame } } = {}
	for _, name in ipairs(CREATURE_PARTS) do
		local source = template:FindFirstChild(name)
		if not (source and source:IsA("BasePart")) then
			folder:Destroy()
			return nil
		end
		local part = source:Clone()
		part.Anchored = true
		part.CanCollide = false
		part.CanQuery = false
		part.CanTouch = false
		part.CastShadow = true
		local skin = part:FindFirstChildOfClass("SurfaceAppearance")
		if skin then
			skin.Color = Color3.fromRGB(143, 133, 130) -- greyer, less bronze under the warm key
		end
		part.Parent = folder
		parts[name] = { part = part, rest = source.CFrame }
	end
	local joints: { [string]: Vector3 } = {}
	for _, name in ipairs({ "Neck", "Jaw", "WristL", "WristR" }) do
		local joint = template:GetAttribute("J_" .. name)
		if typeof(joint) ~= "Vector3" then
			folder:Destroy()
			return nil
		end
		joints[name] = joint
	end

	local function makeBox(name: string, size: Vector3, offset: Vector3, transparency: number): Part
		local p = Instance.new("Part")
		p.Name = name
		p.Size = size
		p.CFrame = STAGE_CF * CFrame.new(offset)
		p.Color = Color3.new(0, 0, 0)
		p.Material = Enum.Material.SmoothPlastic
		p.Transparency = transparency
		p.Anchored = true
		p.CanCollide = false
		p.CanQuery = false
		p.CanTouch = false
		p.CastShadow = transparency < 1
		p.Parent = folder
		return p
	end
	for _, axis in ipairs({ Vector3.xAxis, Vector3.yAxis, Vector3.zAxis }) do
		local size = Vector3.new(26, 26, 26) - axis * 25
		makeBox("Void", size, axis * 12, 0)
		makeBox("Void", size, axis * -12, 0)
	end

	local keyHost = makeBox("KeyLight", Vector3.one * 0.05, Vector3.zero, 1)
	local key = Instance.new("SpotLight")
	key.Face = Enum.NormalId.Front
	key.Angle = 78 -- the face; past its edge the lower jaw and chest are left to the wet light and the fill
	key.Range = 4
	key.Shadows = true
	key.Brightness = 0
	key.Parent = keyHost
	local rimHost = makeBox("RimLight", Vector3.one * 0.05, Vector3.zero, 1)
	local rim = Instance.new("SpotLight") -- a cone, so it reaches the teeth but not the corridor walls
	rim.Face = Enum.NormalId.Front
	rim.Angle = 55
	rim.Range = 5
	rim.Shadows = false
	rim.Brightness = 0
	rim.Color = Color3.fromRGB(150, 190, 215)
	rim.Parent = rimHost
	local wetHost = makeBox("WetLight", Vector3.one * 0.05, Vector3.zero, 1)
	local wet = Instance.new("PointLight")
	wet.Range = 0.5
	wet.Shadows = false
	wet.Brightness = 0
	wet.Color = Color3.fromRGB(255, 66, 44) -- red wet gums and throat
	wet.Parent = wetHost

	-- Weak, from the outside and in the key's own colour: the hand on the dark side is the same skin as the other one
	local fillHost = makeBox("FillLight", Vector3.one * 0.05, Vector3.new(-1.45, 0.05, 0.1), 1)
	local fill = Instance.new("PointLight")
	fill.Range = 1.7
	fill.Shadows = false
	fill.Brightness = 0
	fill.Parent = fillHost

	-- Where you are: the end of a corridor behind it, ribs and pipes by one weak wall lamp, dust and wet breath
	local function makeConcrete(size: Vector3, offset: Vector3)
		local p = makeBox("Corridor", size, offset, 0)
		p.Material = Enum.Material.Concrete
		p.Color = Color3.fromRGB(17, 19, 20)
		p.CastShadow = false
	end
	makeConcrete(Vector3.new(0.5, 6, 14), Vector3.new(-3.1, -0.3, -4.1))
	makeConcrete(Vector3.new(0.5, 6, 14), Vector3.new(3.1, -0.3, -4.1))
	makeConcrete(Vector3.new(6.7, 0.5, 14), Vector3.new(0, 2.5, -4.1))
	makeConcrete(Vector3.new(6.7, 0.5, 14), Vector3.new(0, -3.1, -4.1))
	-- Ribs stand dark in front of the lit wall, so it reads as a passage with depth
	for _, z in ipairs({ -3.2, -5.2, -7.6 }) do
		makeConcrete(Vector3.new(0.5, 6, 0.35), Vector3.new(-2.7, -0.3, z))
		makeConcrete(Vector3.new(0.5, 6, 0.35), Vector3.new(2.7, -0.3, z))
		makeConcrete(Vector3.new(6, 0.4, 0.35), Vector3.new(0, 2.1, z))
	end
	for _, y in ipairs({ 1.35, 1.05 }) do
		makeConcrete(Vector3.new(0.16, 0.16, 14), Vector3.new(2.62, y, -4.1))
	end
	local placeHost = makeBox("PlaceLight", Vector3.new(0.05, 0.9, 0.08), Vector3.new(-2.8, 0.85, -4.2), 0)
	placeHost.Material = Enum.Material.Neon
	placeHost.Color = Color3.fromRGB(40, 52, 56)
	local placeLight = Instance.new("PointLight")
	placeLight.Range = 9
	placeLight.Shadows = false
	placeLight.Brightness = 2.2
	placeLight.Color = Color3.fromRGB(120, 164, 178)
	placeLight.Parent = placeHost

	local function makeEmitter(host: BasePart, texture: string): ParticleEmitter
		local emitter = Instance.new("ParticleEmitter")
		emitter.Enabled = false
		emitter.Texture = texture
		emitter.LightInfluence = 1
		emitter.Rotation = NumberRange.new(0, 360)
		emitter.Parent = host
		return emitter
	end
	local dust = makeEmitter(
		makeBox("Dust", Vector3.new(4.5, 2.6, 2.4), Vector3.new(0, 0, -2.6), 1),
		"rbxasset://textures/particles/sparkles_main.dds"
	)
	dust.Size = NumberSequence.new(0.02, 0.012)
	dust.Transparency = NumberSequence.new(0.55)
	dust.Lifetime = NumberRange.new(2, 3)
	dust.Speed = NumberRange.new(0.05, 0.3)
	dust.SpreadAngle = Vector2.new(180, 180)
	local breathHost = makeBox("Breath", Vector3.one * 0.05, Vector3.zero, 1)
	local breath = makeEmitter(breathHost, "rbxasset://textures/particles/smoke_main.dds")
	breath.EmissionDirection = Enum.NormalId.Front
	breath.Size = NumberSequence.new(0.10, 0.55)
	breath.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.2, 0.86),
		NumberSequenceKeypoint.new(1, 1),
	})
	breath.Lifetime = NumberRange.new(0.35, 0.6)
	breath.Speed = NumberRange.new(0.8, 1.6)
	breath.SpreadAngle = Vector2.new(24, 24)

	folder.Parent = workspace
	local rig: CreatureRig = {
		folder = folder,
		parts = parts,
		joints = joints,
		keyHost = keyHost,
		key = key,
		rimHost = rimHost,
		rim = rim,
		wetHost = wetHost,
		wet = wet,
		fill = fill,
		place = placeLight,
		keyColor = WARM_KEY,
		dust = dust,
		breath = breath,
		breathHost = breathHost,
	}
	CreatureStage.SetLit(rig, false)
	CreatureStage.rig = rig
	task.spawn(function()
		pcall(function()
			ContentProvider:PreloadAsync({ folder })
		end)
	end)
	return rig
end

-- The rig stays built between scares, so its lights must cost nothing while idle
function CreatureStage.SetLit(rig: CreatureRig, lit: boolean)
	rig.key.Enabled = lit
	rig.rim.Enabled = lit
	rig.wet.Enabled = lit
	rig.fill.Enabled = lit
	rig.place.Enabled = lit
end

-- Hands camera, exposure and the other post effects back exactly as they were taken
function CreatureStage.Return()
	if not CreatureStage.borrowed then
		return
	end
	CreatureStage.borrowed = false
	local cam = CreatureStage.camera
	if cam then
		cam.CFrame = CreatureStage.cameraCF
		cam.Focus = CreatureStage.cameraFocus
		cam.FieldOfView = CreatureStage.cameraFov
	end
	Lighting.ExposureCompensation = CreatureStage.exposure
	for _, effect in ipairs(CreatureStage.effects) do
		effect.Enabled = true
	end
	table.clear(CreatureStage.effects)
	for _, overlay in ipairs(CreatureStage.overlays) do
		overlay.Visible = true
	end
	table.clear(CreatureStage.overlays)
end

function CreatureStage.Borrow(cam: Camera)
	CreatureStage.camera = cam
	CreatureStage.cameraCF = cam.CFrame
	CreatureStage.cameraFocus = cam.Focus
	CreatureStage.cameraFov = cam.FieldOfView
	CreatureStage.exposure = Lighting.ExposureCompensation
	table.clear(CreatureStage.effects)
	CreatureStage.borrowed = true
	for _, child in ipairs(Lighting:GetChildren()) do
		if child:IsA("PostEffect") and child ~= CreatureStage.grade and child.Enabled then
			table.insert(CreatureStage.effects, child)
			child.Enabled = false
		end
	end
	Lighting.ExposureCompensation = 0.06
	-- Act title, life lost pulse and vignettes share this ScreenGui. They hide only while the frame is drawn. An owner
	-- must not write Visible in that window (tweens complete there), or Return switches its finished card back on.
	-- Moving them off screen instead does not work: a new Position is laid out one frame later
	if fxGui then
		for _, child in ipairs(fxGui:GetChildren()) do
			if
				child:IsA("GuiObject")
				and child.Visible
				and child.Name ~= "JumpscareOverlay"
				and child.Name ~= "TransitionVeil"
			then
				table.insert(CreatureStage.overlays, child)
				child.Visible = false
			end
		end
	end
end

function CreatureStage.Stop()
	CreatureStage.active = false
	CreatureStage.step = nil
	CreatureStage.Return()
	if CreatureStage.grade then
		CreatureStage.grade.Enabled = false
	end
	local rig = CreatureStage.rig
	if rig then
		CreatureStage.SetLit(rig, false)
		rig.dust:Clear()
		rig.breath:Clear()
	end
end

-- Writes the pose at time t into CreatureStage.pose (no allocation per frame)
function CreatureStage.Sample(keys: { { any } }, t: number)
	local index = 1
	while index < #keys and keys[index + 1][1] <= t do
		index += 1
	end
	local from = keys[index]
	local to = keys[index + 1]
	local alpha = 0
	if to and to[2] ~= "cut" then
		alpha = math.clamp((t - from[1]) / math.max(to[1] - from[1], 0.001), 0, 1)
		local ease = to[2]
		if ease == "out" then
			alpha = 1 - (1 - alpha) ^ 4
		elseif ease == "in" then
			alpha = alpha ^ 3
		elseif ease == "push" then
			alpha = alpha ^ 1.6
		elseif ease == "smooth" then
			alpha = alpha * alpha * (3 - 2 * alpha)
		end
	end
	local pose = CreatureStage.pose
	for i = 1, 13 do
		local a = from[i + 2]
		pose[i] = if alpha > 0 then a + (to[i + 2] - a) * alpha else a
	end
end

function CreatureStage.Render(rig: CreatureRig, cam: Camera, t: number, tremor: number)
	local pose = CreatureStage.pose
	local x, y, dist = pose[1], pose[2], pose[3]
	local pitch, yaw, roll = pose[4], pose[5], pose[6]
	local jaw = math.max(0, pose[7] + math.sin(t * 71) * 0.022 * tremor * math.min(1, pose[7]))
	roll += math.sin(t * 53) * 0.7 * tremor
	-- A narrow screen would crop the face, so step back a little there
	local view = cam.ViewportSize
	if view.Y > 0 then
		dist *= math.clamp(1.3 / (view.X / view.Y), 1, 2)
	end

	local parts, joints = rig.parts, rig.joints
	local function place(name: string, bone: CFrame)
		local entry = parts[name]
		entry.part.CFrame = bone * entry.rest
	end
	local function hinge(joint: Vector3, rotation: CFrame): CFrame
		return CFrame.new(joint) * rotation * CFrame.new(-joint)
	end

	local face = CFrame.new(x, y, -dist)
	local headCF = STAGE_CF
		* face
		* CFrame.Angles(0, 0, math.rad(roll))
		* CFrame.Angles(math.rad(pitch), math.rad(yaw) + math.pi, 0)
		* CFrame.new(-FACE_CENTER)
	place("echo_head", headCF)
	place("echo_jaw", headCF * hinge(joints.Jaw, CFrame.Angles(-jaw, 0, jaw * 0.06)))
	rig.breathHost.CFrame = headCF * CFrame.new(0, 3.5, -1.25)
	-- The body hangs from the neck and only follows part of the tilt, so the neck reads as broken
	place(
		"echo_torso",
		CFrame.new(headCF * joints.Neck)
			* STAGE_CF.Rotation
			* CFrame.Angles(0, math.pi, math.rad(-roll * 0.2))
			* CFrame.new(-joints.Neck)
	)

	local claw = pose[12]
	for _, side in ipairs({ "L", "R" }) do
		local reach = if side == "L" then claw * 0.94 else claw
		local wrist = joints["Wrist" .. side]
		local arm = STAGE_CF * CLAW_OUT[side]:Lerp(CLAW_IN[side], reach) * CFrame.new(-wrist)
		place("echo_farm" .. side, arm)
		place("echo_claws" .. side, arm) -- rigid: bending the wrist opens the seam between the two meshes
	end

	-- Hard key from the left. Up close it rises to brow height: the upper jaw then shades the mouth, so the wet black
	-- throat throws no white glints, and brow and sockets stay readable
	local near = math.clamp((dist - 0.5) / 0.48, 0, 1)
	local keyPos = KEY_NEAR:Lerp(KEY_FAR, near)
	rig.keyHost.CFrame = CFrame.lookAt(STAGE_CF * keyPos, STAGE_CF * face.Position)
	rig.key.Brightness = pose[9]
	rig.key.Color = rig.keyColor:Lerp(IMPACT_RED, pose[13])
	rig.rimHost.CFrame = CFrame.lookAt(STAGE_CF * Vector3.new(1.35, 1.15, -(dist + 1.15)), STAGE_CF * face.Position)
	rig.rim.Brightness = pose[10]
	rig.wetHost.CFrame = headCF * WET_AT
	rig.wet.Brightness = pose[11] * WET_SHARE -- a glow on the folds, never a white spot
	rig.fill.Color = rig.key.Color
	rig.fill.Brightness = pose[9] * FILL_SHARE -- never lights the blink of dark or the fade

	cam.CFrame = STAGE_CF
	cam.Focus = STAGE_CF * face
	cam.FieldOfView = pose[8]
end

function CreatureStage.Exhale(count: number)
	local rig = CreatureStage.rig
	if rig and CreatureStage.active then
		rig.breath:Emit(count)
	end
end

function CreatureStage.Start(track: CreatureTrack, startClock: number, ts: number, tok: number, tremor: number): boolean
	CreatureStage.Stop()
	local rig = CreatureStage.Build()
	if not rig then
		return false
	end
	local grade = CreatureStage.grade or Instance.new("ColorCorrectionEffect")
	grade.Name = "RZ_ScareStageGrade"
	grade.Contrast = 0.12
	grade.Brightness = 0.01
	grade.Enabled = true
	grade.Parent = Lighting
	CreatureStage.grade = grade
	rig.keyColor = track.keyColor
	CreatureStage.SetLit(rig, true)
	for _, emitter in ipairs({ rig.dust, rig.breath }) do
		emitter.TimeScale = math.clamp(1 / ts, 0.01, 1)
		emitter:Clear()
	end
	rig.dust:Emit(34)

	CreatureStage.active = true
	CreatureStage.step = function()
		local cam = workspace.CurrentCamera
		local t = (os.clock() - startClock) / ts
		if scareToken ~= tok or not cam or not rig.folder.Parent or t > track.length + 3 then
			CreatureStage.Stop()
			return
		end
		local ok, err = pcall(function()
			CreatureStage.Return()
			CreatureStage.Borrow(cam)
			hideLateHuds()
			CreatureStage.Sample(track.keys, t)
			CreatureStage.Render(rig, cam, t, tremor)
		end)
		if not ok then
			CreatureStage.Stop()
			warn("[JumpscareController] creature stage stopped: " .. tostring(err))
		end
	end
	return true
end

-- RenderStepped listeners run newest first. Connecting while this module loads, before any controller's Init, makes this
-- the last one, so the flashlight and the zone checks still read the real camera.
RunService.RenderStepped:Connect(function()
	local step = CreatureStage.step
	if step then
		step()
	end
end)
RunService.PreAnimation:Connect(CreatureStage.Return)

-- === Core 4-Stage Encounter Director (Sync Beat-1 Render -> Red-Key Whip -> Kinetic Peak & Snap -> On-Time Organic Collapse) ===
local function playEncounterSequence(spec: EncounterSpec)
	local activeFx = resolveFxGui()
	if not activeFx then
		return
	end
	ensureOverlayLayers()
	preloadScareAssetsAsync()
	local js = activeFx:FindFirstChild("JumpscareOverlay") :: Frame?
	if not js then
		return
	end
	local sImg = js:FindFirstChild("ScareImage") :: ImageLabel?
	local sTxt = js:FindFirstChild("ScareText") :: TextLabel?
	local track: CreatureTrack? = nil
	if spec.creature and CreatureStage.Build() then
		track = if isReduced() then CREATURE_TRACKS.Reduced else CREATURE_TRACKS[spec.creature]
	end
	local isImmediate = spec.immediateContactLoom == true and not track

	scareToken += 1
	local tok = scareToken
	local reduced = isReduced()

	CreatureStage.Stop()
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

	-- Synchronous Beat 1 setup (ZERO yield before first visible frame -> prevents first-trigger blank render!)
	local creatureImg = spec.creatureStill
	if depthGhost then
		depthGhost.Image = creatureImg
	end
	if motionTrail then
		motionTrail.Image = creatureImg
	end
	if jawParallax then
		jawParallax.Image = creatureImg
	end
	if fgClawLeft then
		fgClawLeft.Image = creatureImg
	end
	if fgClawRight then
		fgClawRight.Image = creatureImg
	end

	local ts = getScareTimeScale()
	local tStart = os.clock()

	-- =====================================================================
	-- STAGE 1: BUILD / OFF-CENTER 3/4 COLD LOOM (00 at 200 ms: synchronous immediate render!)
	-- =====================================================================
	activeFx.Enabled = true
	js.Visible = true
	js.BackgroundColor3 = INK_BLACK
	js.BackgroundTransparency = if isImmediate then 0.48 else 1

	applyWorldCollapse(
		spec.worldSat,
		spec.worldBright,
		spec.worldContrast,
		spec.worldTint,
		if reduced then 4 else 11,
		math.max(0.08, spec.buildSec * 0.80) * ts
	)

	if spec.killLocalLights then
		killNearbyLightsTemporarily(
			46,
			(spec.buildSec + spec.lungeSec + spec.peakSec + spec.biteSnapSec + 0.35) * ts,
			tok
		)
	end

	local buildTi =
		TweenInfo.new(math.max(0.08, spec.buildSec * 0.85) * ts, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

	if corridorHazeGrad then
		corridorHazeGrad.Visible = true
		corridorHazeGrad.BackgroundColor3 = Color3.fromRGB(36, 54, 66)
		corridorHazeGrad.BackgroundTransparency = if isImmediate then 0.44 else 0.78
		playTrackedTween(activeOverlayTweens, corridorHazeGrad, buildTi, {
			BackgroundTransparency = if isImmediate then 0.36 else 0.58,
		})
	end

	if collapseVignette then
		collapseVignette.Visible = true
		collapseVignette.ImageTransparency = if isImmediate then 0.28 else 1
		playTrackedTween(activeOverlayTweens, collapseVignette, buildTi, {
			ImageTransparency = if reduced then 0.30 else 0.14,
		})
	end
	if innerDarkRadial then
		innerDarkRadial.Visible = true
		innerDarkRadial.ImageTransparency = if isImmediate then 0.42 else 1
		playTrackedTween(activeOverlayTweens, innerDarkRadial, buildTi, {
			ImageTransparency = if reduced then 0.42 else 0.24,
		})
	end

	if spec.buildStill and spec.buildStill ~= "" and sImg and not track then
		sImg.Image = spec.buildStill
		sImg.ImageColor3 = Color3.fromRGB(204, 216, 222)
		sImg.Position = UDim2.fromScale(0.5, 0.5)
		sImg.Rotation = 0
		sImg.ImageTransparency = 1
		sImg.Visible = true
		if peakScale then
			peakScale.Scale = 0.98
		end
		playTrackedTween(activeOverlayTweens, js, buildTi, { BackgroundTransparency = 0.20 })
		playTrackedTween(activeOverlayTweens, sImg, buildTi, {
			ImageTransparency = if reduced then 0.20 else 0.08,
		})
	elseif isImmediate and sImg and peakScale then
		-- Stage 1 (0.00-0.24s, captured at 200 ms): off-center left 3/4 cold loom emerging out of blurred dark corridor!
		playTrackedTween(activeOverlayTweens, js, buildTi, {
			BackgroundTransparency = if reduced then 0.42 else 0.32,
		})

		sImg.Image = creatureImg
		sImg.ImageColor3 = Color3.fromRGB(154, 178, 192)
		sImg.ImageTransparency = 0.16
		sImg.Position = UDim2.fromScale(0.458, 0.538)
		sImg.Rotation = -5.0
		sImg.Visible = true
		peakScale.Scale = 0.98
		playTrackedTween(activeOverlayTweens, sImg, buildTi, {
			Position = UDim2.fromScale(0.465, 0.528),
			Rotation = if reduced then -1.8 else -4.0,
			ImageTransparency = if reduced then 0.12 else 0.06,
		})
		playTrackedTween(activeOverlayTweens, peakScale, buildTi, { Scale = 1.03 })

		if jawParallax and jawParallaxScale then
			jawParallax.Visible = true
			jawParallax.ImageColor3 = Color3.fromRGB(136, 154, 166)
			jawParallax.ImageTransparency = 0.24
			jawParallax.Position = UDim2.fromScale(0.460, 0.510)
			jawParallax.Rotation = -5.0
			jawParallaxScale.Scale = 0.98
			playTrackedTween(activeOverlayTweens, jawParallax, buildTi, {
				Position = UDim2.fromScale(0.465, 0.502),
				Rotation = if reduced then -1.8 else -4.0,
			})
			playTrackedTween(activeOverlayTweens, jawParallaxScale, buildTi, { Scale = 1.02 })
		end

		if directionalRimOverlay then
			directionalRimOverlay.Visible = true
			directionalRimOverlay.BackgroundColor3 = Color3.fromRGB(182, 224, 244)
			directionalRimOverlay.BackgroundTransparency = 0.48
		end
		if shadowSideOverlay then
			shadowSideOverlay.Visible = true
			shadowSideOverlay.BackgroundTransparency = 0.24
		end
		stageDustMotes(0.36, 0.80, math.max(0.10, spec.buildSec) * ts, true)
	end

	-- 2D skull strike: only used when the creature model is missing. Returns the moment the aftermath starts.
	local function runStillStrike(): number?
		local tStage2 = tStart + spec.buildSec * ts
		if spec.buildSec > 0 then
			if not waitUntilDeadline(tStage2, tok) then
				return nil
			end
		end

		-- =====================================================================
		-- STAGE 2: RED-KEY STRIKE & OFF-CENTER WHIP (01 at 350 ms: +9.2 deg whip, big push-in, red key on face!)
		-- =====================================================================
		if not reduced and not isImmediate then
			js.BackgroundColor3 = INK_BLACK
			js.BackgroundTransparency = 0
			if sImg then
				sImg.Visible = false
			end
			if not waitUntilDeadline(os.clock() + 0.03 * ts, tok) then
				return nil
			end
			tStage2 = os.clock()
		end

		if spec.onHitAudio then
			spec.onHitAudio()
		end
		if spec.onHit3D then
			spec.onHit3D()
		end

		if collapseVignette then
			collapseVignette.Visible = true
			collapseVignette.ImageTransparency = if reduced then 0.24 else 0.10
		end
		if innerDarkRadial then
			innerDarkRadial.Visible = true
			innerDarkRadial.ImageTransparency = if reduced then 0.38 else 0.20
		end

		local tStage3A = tStage2 + spec.lungeSec * ts
		local tStage3B = tStage3A + spec.peakSec * ts
		local tStage4 = tStage3B + spec.biteSnapSec * ts

		if reduced then
			-- Reduce Flashing: smooth continuous push-in & gentle angle shift (no flashes, no violent snaps)
			js.BackgroundColor3 = INK_BLACK
			js.BackgroundTransparency = if isImmediate then 0.32 else 0.48
			playTrackedTween(
				activeOverlayTweens,
				js,
				TweenInfo.new(0.20 * ts, Enum.EasingStyle.Sine, Enum.EasingDirection.Out),
				{ BackgroundTransparency = 0.12 }
			)
			if dangerRadialVignette then
				dangerRadialVignette.Visible = spec.useDangerAccent
				dangerRadialVignette.ImageTransparency = 0.70
			end
			if directionalRimOverlay then
				directionalRimOverlay.Visible = true
				directionalRimOverlay.BackgroundColor3 = Color3.fromRGB(192, 224, 240)
				directionalRimOverlay.BackgroundTransparency = 0.50
			end
			if shadowSideOverlay then
				shadowSideOverlay.Visible = true
				shadowSideOverlay.BackgroundTransparency = 0.24
			end
			local totalPeak = (spec.lungeSec + spec.peakSec + spec.biteSnapSec) * ts
			if sImg then
				local gentleTi = TweenInfo.new(totalPeak, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
				sImg.Image = creatureImg
				sImg.ImageColor3 = spec.peakTint
				if not isImmediate then
					sImg.Position = UDim2.fromScale(0.47, 0.525)
					sImg.Rotation = -1.5
					sImg.ImageTransparency = 1
					if peakScale then
						peakScale.Scale = 0.98
					end
				end
				sImg.Visible = true
				if peakScale then
					playTrackedTween(activeOverlayTweens, peakScale, gentleTi, { Scale = 1.20 })
				end
				playTrackedTween(activeOverlayTweens, sImg, gentleTi, {
					Position = UDim2.fromScale(0.51, 0.515),
					Rotation = 2.4,
				})
				playTrackedTween(
					activeOverlayTweens,
					sImg,
					TweenInfo.new(0.18 * ts, Enum.EasingStyle.Sine, Enum.EasingDirection.Out),
					{ ImageTransparency = 0.04 }
				)
			end
			stageDustMotes(1.30, 0.84, totalPeak, not isImmediate)
			playAftershockTail(spec.fearDelta, spec.withTinnitus, ts)
			if not waitUntilDeadline(tStage4, tok) then
				return nil
			end
		else
			-- Full-intensity Stage 2 (0.24-0.46s, captured at 350 ms): big scale jump + off-center right whip + directional RED KEY on face!
			js.BackgroundColor3 = INK_BLACK
			js.BackgroundTransparency = 0.16

			if impactFlash then
				impactFlash.Visible = false
				impactFlash.BackgroundTransparency = 1
			end
			if corridorHazeGrad then
				corridorHazeGrad.Visible = true
				corridorHazeGrad.BackgroundColor3 = if spec.useDangerAccent
					then Color3.fromRGB(72, 22, 20)
					else Color3.fromRGB(40, 58, 70)
				corridorHazeGrad.BackgroundTransparency = 0.48
			end
			if dangerRadialVignette then
				dangerRadialVignette.Visible = spec.useDangerAccent
				dangerRadialVignette.ImageTransparency = if spec.useDangerAccent then 0.52 else 1
			end

			-- High-contrast directional red key light on the face (zero milky full-screen wash; shadow side stays pure ink!)
			if directionalRimOverlay then
				directionalRimOverlay.Visible = true
				directionalRimOverlay.BackgroundColor3 = if spec.useDangerAccent
					then Color3.fromRGB(242, 70, 56)
					else Color3.fromRGB(198, 232, 248)
				directionalRimOverlay.BackgroundTransparency = 0.26
				playTrackedTween(
					activeOverlayTweens,
					directionalRimOverlay,
					TweenInfo.new(math.max(0.10, spec.lungeSec) * ts, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
					{ BackgroundTransparency = 0.60 }
				)
			end
			if shadowSideOverlay then
				shadowSideOverlay.Visible = true
				shadowSideOverlay.BackgroundTransparency = 0.14
			end

			local lungeTi =
				TweenInfo.new(math.max(0.08, spec.lungeSec) * ts, Enum.EasingStyle.Cubic, Enum.EasingDirection.Out)

			-- Escalates sharply from 00: off-center right 3/4 whip (+5.2 deg, X = 0.542) & big push-in (1.03 -> 1.14)
			if sImg and peakScale then
				sImg.Image = creatureImg
				sImg.ImageColor3 = spec.lungeTint
				sImg.ImageTransparency = 0.04
				sImg.Position = UDim2.fromScale(0.465, 0.528)
				sImg.Rotation = -4.0
				sImg.Visible = true
				peakScale.Scale = 1.03
				playTrackedTween(activeOverlayTweens, sImg, lungeTi, {
					Position = UDim2.fromScale(0.542, 0.506),
					Rotation = 5.2,
					ImageTransparency = 0.02,
				})
				playTrackedTween(activeOverlayTweens, peakScale, lungeTi, { Scale = 1.14 })
			end

			-- Lower jaw tracks the whip and widens slightly on contact strike
			if jawParallax and jawParallaxScale then
				jawParallax.Visible = true
				jawParallax.ImageColor3 = Color3.fromRGB(210, 72, 60)
				jawParallax.ImageTransparency = 0.18
				jawParallax.Position = UDim2.fromScale(0.465, 0.510)
				jawParallax.Rotation = -4.0
				jawParallaxScale.Scale = 1.03
				playTrackedTween(activeOverlayTweens, jawParallax, lungeTi, {
					Position = UDim2.fromScale(0.544, 0.528),
					Rotation = 5.6,
				})
				playTrackedTween(activeOverlayTweens, jawParallaxScale, lungeTi, { Scale = 1.16 })
			end

			-- Brief kinetic velocity whip trail that vanishes cleanly before 02 (no double-edged cracks!)
			if motionTrail and motionTrailScale then
				motionTrail.Visible = true
				motionTrail.ImageColor3 = spec.lungeTint
				motionTrail.ImageTransparency = 0.64
				motionTrail.Position = UDim2.fromScale(0.456, 0.534)
				motionTrail.Rotation = -4.8
				motionTrailScale.Scale = 1.00
				local trailTi = TweenInfo.new(
					math.min(0.10, spec.lungeSec * 0.50) * ts,
					Enum.EasingStyle.Quad,
					Enum.EasingDirection.Out
				)
				playTrackedTween(activeOverlayTweens, motionTrail, trailTi, {
					Position = UDim2.fromScale(0.526, 0.512),
					Rotation = 2.8,
					ImageTransparency = 1,
				})
				playTrackedTween(activeOverlayTweens, motionTrailScale, trailTi, { Scale = 1.11 })
			end

			stageDustMotes(0.95, 0.96, math.max(0.08, spec.lungeSec) * ts, not isImmediate)
			playAftershockTail(spec.fearDelta, spec.withTinnitus, ts)

			if spec.lungeSec > 0 then
				if not waitUntilDeadline(tStage3A, tok) then
					return nil
				end
			end

			-- =====================================================================
			-- STAGE 3A: OFF-CENTER CYAN-BONE SURGE (02 at 650 ms: tighter 3/4 cant -4.4 deg, Scale 1.14 -> 1.22!)
			-- =====================================================================
			local peakTi =
				TweenInfo.new(math.max(0.10, spec.peakSec) * ts, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

			js.BackgroundTransparency = 0.12
			if motionTrail then
				motionTrail.Visible = false
			end
			if depthGhost then
				depthGhost.Visible = false
			end
			if corridorHazeGrad then
				corridorHazeGrad.BackgroundColor3 = Color3.fromRGB(34, 52, 64)
				corridorHazeGrad.BackgroundTransparency = 0.54
			end
			if dangerRadialVignette and spec.useDangerAccent then
				playTrackedTween(
					activeOverlayTweens,
					dangerRadialVignette,
					TweenInfo.new(0.12 * ts, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
					{ ImageTransparency = 0.76 }
				)
			end
			-- Crisp one-sided cold steel rim light + opposing dark shadow falloff
			if directionalRimOverlay then
				directionalRimOverlay.Visible = true
				directionalRimOverlay.BackgroundColor3 = Color3.fromRGB(200, 236, 252)
				playTrackedTween(activeOverlayTweens, directionalRimOverlay, peakTi, {
					BackgroundTransparency = 0.30,
				})
			end
			if shadowSideOverlay then
				shadowSideOverlay.Visible = true
				playTrackedTween(activeOverlayTweens, shadowSideOverlay, peakTi, {
					BackgroundTransparency = 0.16,
				})
			end

			-- Snaps back off-center left (X = 0.466, -4.4 deg) & pushes clearly closer (1.14 -> 1.22) in tactile cyan-bone grade
			if sImg and peakScale then
				sImg.ImageColor3 = spec.peakTint
				sImg.ImageTransparency = 0.02
				playTrackedTween(activeOverlayTweens, sImg, peakTi, {
					Position = UDim2.fromScale(0.466, 0.500),
					Rotation = -4.4,
				})
				playTrackedTween(activeOverlayTweens, peakScale, peakTi, { Scale = 1.22 })
			end

			-- Clenched lower jaw coiled tight right before the 950 ms bite slam (zero double cheek cracks)
			if jawParallax and jawParallaxScale then
				jawParallax.Visible = true
				jawParallax.ImageColor3 = Color3.fromRGB(194, 174, 166)
				jawParallax.ImageTransparency = 0.16
				playTrackedTween(activeOverlayTweens, jawParallax, peakTi, {
					Position = UDim2.fromScale(0.466, 0.478),
					Rotation = -4.4,
				})
				playTrackedTween(activeOverlayTweens, jawParallaxScale, peakTi, { Scale = 1.20 })
			end

			-- Dark shoulder/claw silhouettes creeping into the lower corners
			if fgClawLeft and fgClawLeftScale and fgClawRight and fgClawRightScale then
				fgClawLeft.Visible = true
				fgClawRight.Visible = true
				fgClawLeft.Position = UDim2.fromScale(-0.16, 1.10)
				fgClawRight.Position = UDim2.fromScale(1.16, 1.10)
				fgClawLeft.Rotation = 1.5
				fgClawRight.Rotation = -1.5
				fgClawLeft.ImageTransparency = 0.64
				fgClawRight.ImageTransparency = 0.64
				fgClawLeftScale.Scale = 0.94
				fgClawRightScale.Scale = 0.94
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

			stageDustMotes(1.50, 0.94, math.max(0.10, spec.peakSec) * ts, false)

			if spec.peakSec > 0 then
				if not waitUntilDeadline(tStage3B, tok) then
					return nil
				end
			end

			-- =====================================================================
			-- STAGE 3B: VIOLENT DUTCH-ANGLE BITE SLAM & JAW-OPEN (03 at 950 ms: sharp, BOTH eyes fit, big slam!)
			-- =====================================================================
			local rawSnapDur = math.min(0.08, spec.biteSnapSec * 0.28)
			local snapDur = rawSnapDur * ts
			local crushDur = math.max(0.12, spec.biteSnapSec - rawSnapDur) * ts
			local snapTi = TweenInfo.new(snapDur, Enum.EasingStyle.Quint, Enum.EasingDirection.Out)
			local crushTi = TweenInfo.new(crushDur, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
			local tSnapDone = tStage3B + snapDur

			js.BackgroundTransparency = 0.05
			if dangerRadialVignette and spec.useDangerAccent then
				playTrackedTween(activeOverlayTweens, dangerRadialVignette, snapTi, { ImageTransparency = 0.36 })
			end
			if collapseVignette then
				playTrackedTween(activeOverlayTweens, collapseVignette, snapTi, { ImageTransparency = 0.05 })
			end
			if directionalRimOverlay then
				directionalRimOverlay.BackgroundColor3 = Color3.fromRGB(236, 226, 224)
				playTrackedTween(activeOverlayTweens, directionalRimOverlay, snapTi, {
					BackgroundTransparency = 0.24,
				})
			end
			if shadowSideOverlay then
				playTrackedTween(activeOverlayTweens, shadowSideOverlay, snapTi, {
					BackgroundTransparency = 0.14,
				})
			end

			-- Violent +11.2 deg dutch-angle slam (-4.4 -> +6.8 deg) & strong push-in (1.22 -> 1.28 -> 1.31, keeping both eyes & crisp detail!)
			if sImg and peakScale then
				sImg.ImageColor3 = spec.biteTint
				sImg.ImageTransparency = 0.01
				playTrackedTween(activeOverlayTweens, sImg, snapTi, {
					Position = UDim2.fromScale(0.528, 0.522),
					Rotation = 6.8,
				})
				playTrackedTween(activeOverlayTweens, peakScale, snapTi, { Scale = 1.28 })
			end

			-- Lower jaw snaps wide open downward & forward (strictly lower-jaw masked -> ZERO upper crack ghosting!)
			if jawParallax and jawParallaxScale then
				jawParallax.Visible = true
				jawParallax.ImageColor3 = Color3.fromRGB(206, 134, 120)
				playTrackedTween(activeOverlayTweens, jawParallax, snapTi, {
					Position = UDim2.fromScale(0.530, 0.562),
					Rotation = 7.6,
					ImageTransparency = 0.06,
				})
				playTrackedTween(activeOverlayTweens, jawParallaxScale, snapTi, { Scale = 1.34 })
			end

			-- Dark shoulder/claw silhouettes sweep decisively into bottom frame edges
			if fgClawLeft and fgClawLeftScale and fgClawRight and fgClawRightScale then
				playTrackedTween(activeOverlayTweens, fgClawLeft, snapTi, {
					Position = UDim2.fromScale(-0.02, 1.05),
					Rotation = 8.5,
					ImageTransparency = 0.14,
				})
				playTrackedTween(activeOverlayTweens, fgClawRight, snapTi, {
					Position = UDim2.fromScale(1.02, 1.05),
					Rotation = -8.5,
					ImageTransparency = 0.14,
				})
				playTrackedTween(activeOverlayTweens, fgClawLeftScale, snapTi, { Scale = 1.22 })
				playTrackedTween(activeOverlayTweens, fgClawRightScale, snapTi, { Scale = 1.22 })
			end

			stageDustMotes(2.05, 1.02, snapDur, false)

			if not waitUntilDeadline(tSnapDone, tok) then
				return nil
			end

			-- Continuous bite crush settle (keeps kinetic life without over-zooming past sharpness!)
			if sImg and peakScale then
				playTrackedTween(activeOverlayTweens, sImg, crushTi, {
					Position = UDim2.fromScale(0.520, 0.518),
					Rotation = 5.6,
				})
				playTrackedTween(activeOverlayTweens, peakScale, crushTi, { Scale = 1.31 })
			end
			if jawParallax and jawParallaxScale then
				playTrackedTween(activeOverlayTweens, jawParallax, crushTi, {
					Position = UDim2.fromScale(0.522, 0.572),
					Rotation = 6.4,
					ImageTransparency = 0.04,
				})
				playTrackedTween(activeOverlayTweens, jawParallaxScale, crushTi, { Scale = 1.38 })
			end
			if fgClawLeft and fgClawLeftScale and fgClawRight and fgClawRightScale then
				playTrackedTween(activeOverlayTweens, fgClawLeft, crushTi, {
					Position = UDim2.fromScale(0.00, 1.04),
					Rotation = 10.0,
					ImageTransparency = 0.08,
				})
				playTrackedTween(activeOverlayTweens, fgClawRight, crushTi, {
					Position = UDim2.fromScale(1.00, 1.04),
					Rotation = -10.0,
					ImageTransparency = 0.08,
				})
				playTrackedTween(activeOverlayTweens, fgClawLeftScale, crushTi, { Scale = 1.34 })
				playTrackedTween(activeOverlayTweens, fgClawRightScale, crushTi, { Scale = 1.34 })
			end
			stageDustMotes(2.55, 1.04, crushDur, false)

			if not waitUntilDeadline(tStage4, tok) then
				return nil
			end
		end

		return tStage4
	end

	-- Real creature strike: dark, glint, hit, snap, maw, bite, black
	local function runCreatureStrike(active: CreatureTrack): number?
		local leadSec = if active.fromStart then 0.03 else spec.buildSec
		local tOpen = tStart + leadSec * ts
		-- The lights die: the world is gone before the camera is
		if active.fromStart then
			js.BackgroundTransparency = 0.35
			playTrackedTween(
				activeOverlayTweens,
				js,
				TweenInfo.new(leadSec * 0.7 * ts, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
				{ BackgroundTransparency = 0 }
			)
		end
		if not waitUntilDeadline(tOpen, tok) then
			return nil
		end
		if not CreatureStage.Start(active, tOpen, ts, tok, if reduced then 0 else 1) then
			return runStillStrike()
		end
		resetOverlayImmediate()
		js.Visible = true

		if not waitUntilDeadline(tOpen + active.hit * ts, tok) then
			return nil
		end
		CreatureStage.Exhale(6)
		-- The mimic cracks its neck before it screams, the others after
		local crackAt = active.crack
		if crackAt and crackAt < active.hit and spec.onCrack then
			spec.onCrack()
		end
		if spec.onHitAudio then
			spec.onHitAudio()
		end
		playAftershockTail(spec.fearDelta, spec.withTinnitus, ts)
		if crackAt and crackAt > active.hit then
			if not waitUntilDeadline(tOpen + crackAt * ts, tok) then
				return nil
			end
			if spec.onCrack then
				spec.onCrack()
			end
		end
		if active.bite then
			if not waitUntilDeadline(tOpen + active.bite * ts, tok) then
				return nil
			end
		end
		if spec.onBite then
			spec.onBite()
		end
		local tBlack = tOpen + active.length * ts
		if not waitUntilDeadline(tBlack, tok) then
			return nil
		end
		return tBlack
	end

	task.spawn(function()
		local tStage4 = if track then runCreatureStrike(track) else runStillStrike()
		if not tStage4 then
			return
		end
		local onStage = CreatureStage.active

		clearCaptureFace()

		-- =====================================================================
		-- STAGE 4: ON-TIME CLEAN ORGANIC AFTERMATH (1.04-1.84s -> BOTH 1300 ms & 1650 ms capture the card!)
		-- =====================================================================
		local accentCol = if spec.useDangerAccent then DANGER_RED else BONE_WHITE
		local rawDecayDur = math.max(0.32, spec.aftermathSec)
		local decayDur = rawDecayDur * ts
		local decayTi = TweenInfo.new(decayDur, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)
		local tRelease = tStage4 + spec.aftermathSec * ts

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
		if analogScanlines then
			analogScanlines.Visible = false
		end
		if aftermathScratches then
			aftermathScratches.Visible = false
		end

		-- Deepen organic lens blur behind the signal-loss collapse
		applyWorldCollapse(
			spec.worldSat,
			-0.36,
			0.24,
			spec.worldTint,
			if reduced then 8 else 16,
			math.min(0.28, rawDecayDur * 0.45) * ts
		)

		if aftermathSurface then
			aftermathSurface.Visible = true
			aftermathSurface.BackgroundColor3 = INK_BLACK
			aftermathSurface.BackgroundTransparency = if onStage then 0.30 elseif reduced then 0.34 else 0.24
			playTrackedTween(
				activeOverlayTweens,
				aftermathSurface,
				TweenInfo.new((if reduced then 0.22 else 0.16) * ts, Enum.EasingStyle.Sine, Enum.EasingDirection.Out),
				{ BackgroundTransparency = if onStage then 0 else 0.04 } -- on the stage nothing is left behind the card
			)
		end

		-- Clean single echo-ghosted ember-eye skull framed with BOTH eyes cleanly above CAPTURED BY THE ECHO
		if aftermathGhost and aftermathGhostScale and not onStage then
			aftermathGhost.Visible = true
			aftermathGhost.Image = creatureImg
			aftermathGhost.ImageColor3 = if spec.useDangerAccent then DANGER_RED:Lerp(BONE_MUTED, 0.42) else BONE_MUTED
			aftermathGhost.Position = UDim2.fromScale(0.50, 0.568)
			aftermathGhost.Rotation = if reduced then 0 else 2.2
			aftermathGhost.ImageTransparency = if reduced then 0.74 else 0.60
			aftermathGhostScale.Scale = if reduced then 0.96 else 0.98

			playTrackedTween(activeOverlayTweens, aftermathGhost, decayTi, {
				Position = UDim2.fromScale(0.50, 0.588),
				Rotation = 0,
				ImageColor3 = if spec.useDangerAccent
					then DANGER_RED:Lerp(Color3.fromRGB(98, 108, 114), 0.56)
					else Color3.fromRGB(96, 106, 114),
				ImageTransparency = if reduced then 0.86 else 0.76,
			})
			playTrackedTween(activeOverlayTweens, aftermathGhostScale, decayTi, {
				Scale = 0.92,
			})
		end

		if sImg then
			playTrackedTween(
				activeOverlayTweens,
				sImg,
				TweenInfo.new(0.14 * ts, Enum.EasingStyle.Sine, Enum.EasingDirection.Out),
				{ ImageTransparency = 1 }
			)
		end

		-- Seamless radial vignette crush (ZERO white horizontal static lines, ZERO double cracks)
		if collapseVignette then
			collapseVignette.Visible = true
			collapseVignette.ImageTransparency = 0.16
			playTrackedTween(activeOverlayTweens, collapseVignette, decayTi, {
				ImageTransparency = 0.00,
			})
		end
		if innerDarkRadial and not onStage then
			innerDarkRadial.Visible = true
			innerDarkRadial.ImageTransparency = 0.28
			playTrackedTween(activeOverlayTweens, innerDarkRadial, decayTi, {
				ImageTransparency = 0.04,
			})
		end
		if dangerRadialVignette then
			if spec.useDangerAccent then
				dangerRadialVignette.Visible = true
				dangerRadialVignette.ImageTransparency = if reduced then 0.70 else 0.32
				playTrackedTween(activeOverlayTweens, dangerRadialVignette, decayTi, {
					ImageTransparency = if reduced then 0.84 else 0.66,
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
					TweenInfo.new(
						math.max(0.28, rawDecayDur * 0.66) * ts,
						Enum.EasingStyle.Quad,
						Enum.EasingDirection.Out
					),
					{ Size = UDim2.fromOffset(3, 2) }
				)
			end
			playTrackedTween(activeOverlayTweens, seg, decayTi, {
				BackgroundTransparency = 0.36,
			})
		end

		if not waitUntilDeadline(tRelease, tok) then
			return
		end

		-- Optional TransitionVeil bridge for EchoCapture respawn / spectator handoff
		if spec.withTransitionVeil and activeFx.Parent then
			local veil = activeFx:FindFirstChild("TransitionVeil") :: Frame?
			if veil then
				veil.Visible = true
				veil.BackgroundColor3 = INK_BLACK
				veil.BackgroundTransparency = 1
				TweenService:Create(veil, TweenInfo.new(0.18 * ts, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
					BackgroundTransparency = 0,
				}):Play()
				-- The creature stays until the veil is shut, then the camera view returns behind it
				task.delay(0.20 * ts, function()
					if scareToken == tok then
						CreatureStage.Stop()
					end
				end)
				task.delay(0.32 * ts, function()
					local fadeOut = TweenService:Create(
						veil,
						TweenInfo.new(0.45 * ts, Enum.EasingStyle.Sine, Enum.EasingDirection.Out),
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

		if onStage and not spec.withTransitionVeil then
			CreatureStage.Stop()
			if aftermathSurface then
				aftermathSurface.BackgroundTransparency = 0
			end
		end

		-- =====================================================================
		-- RELEASE: Smooth fade back to live facility + restore lights, HUDs, DisplayOrder & CoreGui
		-- =====================================================================
		local relTi = TweenInfo.new(spec.releaseSec * ts, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)

		if aftermathSurface then
			playTrackedTween(activeOverlayTweens, aftermathSurface, relTi, { BackgroundTransparency = 1 })
		end
		if aftermathGhost then
			playTrackedTween(activeOverlayTweens, aftermathGhost, relTi, { ImageTransparency = 1 })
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

		local jsFade = playTrackedTween(activeOverlayTweens, js, relTi, { BackgroundTransparency = 1 })
		releaseWorldCollapse(0.65 * ts)
		restoreDimmedLights()

		jsFade.Completed:Once(function()
			if scareToken == tok then
				resetOverlayImmediate()
				restoreHiddenHuds()
			end
		end)
	end)
end

-- One dry snap out of the breaker recording (pitched up, cut before the cascade follows)
local function playNeckCrack(reduced: boolean)
	local crack = AudioController.PlayKey("BreakerSnapCascade", 1.7, if reduced then 0.40 else 0.85)
	if crack then
		task.delay(0.16, function()
			crack:Stop()
		end)
	end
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
		creature = "Slam",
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
					task.wait() -- see CreatureStage.Borrow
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
		creature = "Slam",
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
		creature = "Mimic",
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
		onCrack = function()
			playNeckCrack(reduced)
		end,
		onHit3D = function()
			local face = clonePreparedEchoFace()
			if face then
				captureFaceModel = face
				captureProgress = 0
				captureDuration = 0.55 * getScareTimeScale()
				face.Parent = workspace
				ensureFaceLoop()
			end
		end,
	})
end

-- === 5. ECHO CAPTURE SCARE (Flagship: ONE creature ScareEcho04 across 3/4 cold loom -> red-key whip -> kinetic cyan surge -> dutch bite slam -> on-time aftermath) ===
-- Wall-clock os.clock() deadlines keep every capture beat locked even across Studio frame stalls:
--   0.00-0.24s Off-center left 3/4 cold loom (00 at 200ms) -> 0.24-0.46s Red-key off-center right whip + push-in (01 at 350ms)
--   -> 0.46-0.74s Tighter off-center left cyan-bone surge + cold rim (02 at 650ms)
--   -> 0.74-1.04s Violent dutch-angle slam, jaw-open parallax & edge claws, sharp with both eyes fitting (03 at 950ms)
--   -> 1.04-1.84s Clean organic blur & radial crush with BOTH ember eyes framed above card (04 at 1300ms & 05 at 1650ms) -> Release
local function playCaptureScare(payload: any)
	local reduced = isReduced()
	AudioController.DuckAmbience(3.0, 0.03)
	-- The lights go with one dull click, then nothing at all until it is already there
	AudioController.PlayOneShot("FlashlightClick", 0.52, 0.90)
	local screams: { Sound } = {}

	playEncounterSequence({
		buildSec = 0.24,
		buildStill = nil,
		immediateContactLoom = true,
		killLocalLights = true,
		worldTint = Color3.fromRGB(184, 206, 218),
		worldSat = -0.82,
		worldBright = -0.22,
		worldContrast = 0.34,
		creature = "Capture",
		creatureStill = Config.ImageAssets.ScareEcho04, -- Consistent single creature design across entire strike
		lungeSec = 0.22,
		lungeTint = Color3.fromRGB(234, 82, 68), -- High-contrast red key on face (zero flat milky wash)
		peakSec = 0.28,
		peakTint = Color3.fromRGB(218, 198, 190), -- Tactile cyan-bone peak (crisp impact without garish neon bloom)
		biteSnapSec = 0.30,
		biteTint = Color3.fromRGB(234, 184, 170), -- Warm-bone bite strike keeping cracks & teeth razor-readable
		useDangerAccent = true,
		aftermathTitle = tostring(payload.text or "CAPTURED BY THE ECHO"),
		aftermathSub = "0.0 Hz  |  CARRIER LOST",
		aftermathSec = 0.78,
		releaseSec = 0.28,
		withTransitionVeil = true,
		fearDelta = 0.55,
		withTinnitus = true,
		onHitAudio = function()
			local shriek = AudioController.PlayKey("EchoJumpscareShriek", 1.0, if reduced then 0.56 else 0.92)
			local roar = AudioController.PlayKey("EchoCaptureRoar", 1.0, if reduced then 0.50 else 0.80)
			if shriek then
				table.insert(screams, shriek)
			end
			if roar then
				table.insert(screams, roar)
			end
			AudioController.PlayOneShot("CatastropheSting", 0.92, if reduced then 0.42 else 0.76)
			AudioController.PlayOneShot("BassRumble", 0.70, if reduced then 0.42 else 0.76)
		end,
		onCrack = function()
			playNeckCrack(reduced)
		end,
		onBite = function()
			-- The bite cuts the scream off mid breath
			for _, sound in ipairs(screams) do
				sound:Stop()
			end
			AudioController.PlayKey("HeavyThudOutside", 1.35, if reduced then 0.50 else 0.90)
		end,
		onHit3D = function()
			local face = clonePreparedEchoFace()
			if face then
				captureFaceModel = face
				captureProgress = 0
				captureDuration = 0.55 * getScareTimeScale()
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
	CreatureStage.Stop()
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
				creature = "Slam",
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
		creature = "Peek",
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
			creature = "Peek",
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
					creature = "Peek",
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
	local foundFx = playerGui:WaitForChild("OverlayFxGui", 10)
	if foundFx and foundFx:IsA("ScreenGui") then
		fxGui = foundFx
		fxGui.ResetOnSpawn = false
	end
	resolveFxGui()
	ensureOverlayLayers()
	ensureScareLighting()
	preloadScareAssetsAsync()
	CreatureStage.Build()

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
			CreatureStage.Build()
		end
		if st == "Lobby" or st == "Ending" then
			scareToken += 1
			CreatureStage.Stop()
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
