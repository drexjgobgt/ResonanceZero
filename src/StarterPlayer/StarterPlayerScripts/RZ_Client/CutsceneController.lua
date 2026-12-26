--!strict
-- StarterPlayerScripts.RZ_Client.CutsceneController
-- Plays server-triggered Sight-Return Story Cutscenes at the start of Act 2 and Act 3:
-- smooth camera dolly (ZERO shake), letterbox bars, broken relay / core resonance VFX,
-- subtitles via RZ_SubtitleGui (HudController), AudioController keys (EchoSightAwaken,
-- NarratorEchoCanSee, NarratorEchoFullSight), and Hold-Space (1.0s) skip for solo & multiplayer.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local UiTheme = require(Shared:WaitForChild("UiTheme"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local CutsceneRemote = Remotes:WaitForChild("CutsceneEvent", 10) :: RemoteEvent?

local AudioController = require(script.Parent:WaitForChild("AudioController"))

local CutsceneController = {}

local localPlayer = Players.LocalPlayer
local isPlaying = false
local cutsceneToken = 0
local renderConn: RBXScriptConnection? = nil
local skipHoldTime = 0
local skipSent = false
local SKIP_HOLD_REQUIRED = 1.0

local cutsceneGui: ScreenGui? = nil
local topBar: Frame? = nil
local bottomBar: Frame? = nil
local skipPill: Frame? = nil
local skipFill: Frame? = nil
local skipLabel: TextLabel? = nil
local skipInputHost: Frame? = nil
local cutsceneTimecodeBadge: Frame? = nil
local touchSkipHeld = false
local cutsceneVignette: ImageLabel? = nil
local startCutsceneRec: (() -> ())? = nil
local stopCutsceneRec: (() -> ())? = nil
local tempPropsFolder: Folder? = nil

local onStateChangeCb: ((boolean) -> ())? = nil
local onSubtitleCb: ((string, number) -> ())? = nil

function CutsceneController.SetCallbacks(stateCb: (boolean) -> (), subtitleCb: (string, number) -> ())
	onStateChangeCb = stateCb
	onSubtitleCb = subtitleCb
end

function CutsceneController.IsPlaying(): boolean
	return isPlaying
end

local function cleanupTempProps()
	if tempPropsFolder and tempPropsFolder.Parent then
		tempPropsFolder:Destroy()
	end
	tempPropsFolder = nil
end

local function syncCutsceneSafeMargins(mode: UiTheme.InputMode?)
	local m = mode or UiTheme.GetPreferredInput()
	local cam = workspace.CurrentCamera
	local vp = if cam then cam.ViewportSize else Vector2.new(1280, 720)
	local marginX = 24
	local marginY = 20
	if m == "Gamepad" then
		marginX = math.max(32, math.ceil(vp.X * 0.05))
		marginY = math.max(24, math.ceil(vp.Y * 0.05))
	end
	if skipPill then
		skipPill.Position = UDim2.new(1, -marginX, 1, -marginY)
	end
	if cutsceneTimecodeBadge then
		cutsceneTimecodeBadge.Position = UDim2.new(0, marginX, 1, -(marginY + 4))
	end
end

local function refreshSkipInputMode(mode: UiTheme.InputMode)
	syncCutsceneSafeMargins(mode)
	if not (skipPill and skipInputHost and skipLabel) then return end
	for _, c in ipairs(skipInputHost:GetChildren()) do
		if c:IsA("GuiObject") then c:Destroy() end
	end

	if mode == "Touch" then
		skipPill.Size = UDim2.fromOffset(224, 46)
		skipInputHost.Size = UDim2.fromOffset(30, 26)
		local badge = Instance.new("Frame")
		badge.Name = "TouchCap"
		badge.AnchorPoint = Vector2.new(0.5, 0.5)
		badge.Position = UDim2.fromScale(0.5, 0.5)
		badge.Size = UDim2.fromOffset(28, 24)
		badge.BackgroundColor3 = UiTheme.Palette.PanelHi
		badge.BorderSizePixel = 0
		badge.ZIndex = 10
		badge.Parent = skipInputHost
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0, 2)
		c.Parent = badge
		local st = Instance.new("UIStroke")
		st.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		st.Color = UiTheme.Palette.Signal
		st.Thickness = 1
		st.Parent = badge
		local ic = Instance.new("TextLabel")
		ic.Size = UDim2.fromScale(1, 1)
		ic.BackgroundTransparency = 1
		ic.Text = ">>"
		ic.ZIndex = 11
		UiTheme.ApplyMono(ic, 14, UiTheme.Palette.Signal)
		ic.Parent = badge
	elseif mode == "Gamepad" then
		skipPill.Size = UDim2.fromOffset(238, 44)
		skipInputHost.Size = UDim2.fromOffset(32, 26)
		local ok, imgId = pcall(function()
			return UserInputService:GetImageForKeyCode(Enum.KeyCode.ButtonA)
		end)
		if ok and type(imgId) == "string" and #imgId > 0 then
			local img = Instance.new("ImageLabel")
			img.Name = "GamepadGlyph"
			img.AnchorPoint = Vector2.new(0.5, 0.5)
			img.Position = UDim2.fromScale(0.5, 0.5)
			img.Size = UDim2.fromOffset(24, 24)
			img.BackgroundTransparency = 1
			img.Image = imgId
			img.ScaleType = Enum.ScaleType.Fit
			img.ZIndex = 10
			img.Parent = skipInputHost
		else
			local cap = UiTheme.MakeKeycap(skipInputHost, UiTheme.GetKeyLabel(Enum.KeyCode.ButtonA))
			cap.AnchorPoint = Vector2.new(0, 0.5)
			cap.Position = UDim2.fromScale(0, 0.5)
			cap.ZIndex = 10
			local cl = cap:FindFirstChild("Label")
			if cl and cl:IsA("TextLabel") then cl.ZIndex = 11 end
		end
	else
		skipPill.Size = UDim2.fromOffset(256, 42)
		skipInputHost.Size = UDim2.fromOffset(66, 26)
		local cap = UiTheme.MakeKeycap(skipInputHost, UiTheme.GetKeyLabel(Enum.KeyCode.Space))
		cap.AnchorPoint = Vector2.new(0, 0.5)
		cap.Position = UDim2.fromScale(0, 0.5)
		cap.ZIndex = 10
		local cl = cap:FindFirstChild("Label")
		if cl and cl:IsA("TextLabel") then cl.ZIndex = 11 end
	end
end

local function resetSkipPrompt()
	touchSkipHeld = false
	if skipFill then skipFill.Size = UDim2.fromScale(0, 1) end
	if skipLabel then
		skipLabel.Text = "HOLD TO SKIP"
		skipLabel.TextColor3 = UiTheme.Palette.Bone
	end
end

local function isSkipInputHeld(): boolean
	if touchSkipHeld then return true end
	if UserInputService:GetFocusedTextBox() then return false end
	return UserInputService:IsKeyDown(Enum.KeyCode.Space) or UserInputService:IsKeyDown(Enum.KeyCode.ButtonA)
end

local function buildCutsceneGui()
	local pg = localPlayer:WaitForChild("PlayerGui")
	local existing = pg:FindFirstChild("RZ_CutsceneGui")
	if existing and existing:IsA("ScreenGui") then
		existing:Destroy()
	end

	local sg = Instance.new("ScreenGui")
	sg.Name = "RZ_CutsceneGui"
	sg.DisplayOrder = 40
	sg.IgnoreGuiInset = true
	sg.ScreenInsets = Enum.ScreenInsets.DeviceSafeInsets
	sg.ClipToDeviceSafeArea = false
	sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	sg.ResetOnSpawn = false
	sg.Enabled = false
	sg.Parent = pg
	cutsceneGui = sg

	local v = UiTheme.AttachVignette(sg, "CutsceneVignette", 0.34, 1)
	v.AnchorPoint = Vector2.new(0.5, 0.5)
	v.Position = UDim2.fromScale(0.5, 0.5)
	v.Size = UDim2.new(1, 320, 1, 120)
	cutsceneVignette = v

	-- Analog layer: faint scanlines on cutscene overlay only (never on panels)
	local scan = Instance.new("ImageLabel")
	scan.Name = "CutsceneScanlines"
	scan.AnchorPoint = Vector2.new(0.5, 0.5)
	scan.Position = UDim2.fromScale(0.5, 0.5)
	scan.Size = UDim2.new(1, 320, 1, 120)
	scan.BackgroundTransparency = 1
	scan.BorderSizePixel = 0
	scan.Image = UiTheme.Textures.Scanlines
	scan.ImageColor3 = UiTheme.Palette.Bone
	scan.ImageTransparency = 0.92
	scan.ScaleType = Enum.ScaleType.Tile
	scan.TileSize = UDim2.fromOffset(64, 64)
	scan.Active = false
	scan.Interactable = false
	scan.ZIndex = 2
	scan.Parent = sg

	local tBar = Instance.new("Frame")
	tBar.Name = "LetterboxTop"
	tBar.AnchorPoint = Vector2.new(0.5, 0)
	tBar.Position = UDim2.fromScale(0.5, -0.14)
	tBar.Size = UDim2.new(1, 320, 0.13, 0)
	tBar.BackgroundColor3 = UiTheme.Palette.Bg
	tBar.BorderSizePixel = 0
	tBar.Active = false
	tBar.Interactable = false
	tBar.ZIndex = 4
	tBar.Parent = sg
	local tEdge = Instance.new("Frame")
	tEdge.Name = "LetterboxEdge"
	tEdge.AnchorPoint = Vector2.new(0, 1)
	tEdge.Position = UDim2.fromScale(0, 1)
	tEdge.Size = UDim2.new(1, 0, 0, 1)
	tEdge.BackgroundColor3 = UiTheme.Palette.Stroke
	tEdge.BackgroundTransparency = 0.4
	tEdge.BorderSizePixel = 0
	tEdge.ZIndex = 5
	tEdge.Parent = tBar
	topBar = tBar

	local bBar = Instance.new("Frame")
	bBar.Name = "LetterboxBottom"
	bBar.AnchorPoint = Vector2.new(0.5, 1)
	bBar.Position = UDim2.fromScale(0.5, 1.14)
	bBar.Size = UDim2.new(1, 320, 0.13, 0)
	bBar.BackgroundColor3 = UiTheme.Palette.Bg
	bBar.BorderSizePixel = 0
	bBar.Active = false
	bBar.Interactable = false
	bBar.ZIndex = 4
	bBar.Parent = sg
	local bEdge = Instance.new("Frame")
	bEdge.Name = "LetterboxEdge"
	bEdge.Position = UDim2.fromScale(0, 0)
	bEdge.Size = UDim2.new(1, 0, 0, 1)
	bEdge.BackgroundColor3 = UiTheme.Palette.Stroke
	bEdge.BackgroundTransparency = 0.4
	bEdge.BorderSizePixel = 0
	bEdge.ZIndex = 5
	bEdge.Parent = bBar
	bottomBar = bBar

	-- Analog layer: bottom-left REC + mono timecode inside letterbox bar
	local recBadge, startRec, stopRec = UiTheme.MakeRecBadge(sg)
	recBadge.Name = "CutsceneTimecode"
	recBadge.AnchorPoint = Vector2.new(0, 1)
	recBadge.Position = UDim2.new(0, 24, 1, -24)
	recBadge.ZIndex = 9
	cutsceneTimecodeBadge = recBadge
	startCutsceneRec = startRec
	stopCutsceneRec = stopRec

	-- Bottom-right Hold to Skip hairline keycap box (flat facility terminal)
	local pill = Instance.new("Frame")
	pill.Name = "SkipPill"
	pill.AnchorPoint = Vector2.new(1, 1)
	pill.Position = UDim2.new(1, -24, 1, -20)
	pill.Size = UDim2.fromOffset(232, 38)
	pill.ClipsDescendants = true
	pill.ZIndex = 8
	pill.Parent = sg
	UiTheme.ApplyPanel(pill, {
		cornerRadius = 2,
		strokeColor = UiTheme.Palette.Stroke,
		strokeThickness = 1,
		transparency = 0.12,
	})
	skipPill = pill

	local contentRow = Instance.new("Frame")
	contentRow.Name = "ContentRow"
	contentRow.Position = UDim2.fromOffset(10, 2)
	contentRow.Size = UDim2.new(1, -20, 1, -6)
	contentRow.BackgroundTransparency = 1
	contentRow.ZIndex = 9
	contentRow.Parent = pill

	local rowLay = Instance.new("UIListLayout")
	rowLay.FillDirection = Enum.FillDirection.Horizontal
	rowLay.HorizontalAlignment = Enum.HorizontalAlignment.Center
	rowLay.VerticalAlignment = Enum.VerticalAlignment.Center
	rowLay.Padding = UDim.new(0, 8)
	rowLay.SortOrder = Enum.SortOrder.LayoutOrder
	rowLay.Parent = contentRow

	local inHost = Instance.new("Frame")
	inHost.Name = "SkipInputHost"
	inHost.LayoutOrder = 1
	inHost.Size = UDim2.fromOffset(66, 26)
	inHost.BackgroundTransparency = 1
	inHost.ZIndex = 10
	inHost.Parent = contentRow
	skipInputHost = inHost

	local lbl = Instance.new("TextLabel")
	lbl.Name = "SkipLabel"
	lbl.LayoutOrder = 2
	lbl.Size = UDim2.fromOffset(0, 24)
	lbl.AutomaticSize = Enum.AutomaticSize.X
	lbl.BackgroundTransparency = 1
	lbl.Text = "HOLD TO SKIP"
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.ZIndex = 10
	UiTheme.ApplyMono(lbl, 14, UiTheme.Palette.Bone)
	lbl.Parent = contentRow
	skipLabel = lbl

	local track = Instance.new("Frame")
	track.Name = "ProgressTrack"
	track.AnchorPoint = Vector2.new(0, 1)
	track.Position = UDim2.new(0, 0, 1, 0)
	track.Size = UDim2.new(1, 0, 0, 2)
	track.BackgroundColor3 = UiTheme.Palette.Bg
	track.BorderSizePixel = 0
	track.ClipsDescendants = true
	track.ZIndex = 9
	track.Parent = pill

	local fill = Instance.new("Frame")
	fill.Name = "ProgressFill"
	fill.Size = UDim2.fromScale(0, 1)
	fill.BackgroundColor3 = UiTheme.Palette.Signal
	fill.BorderSizePixel = 0
	fill.ZIndex = 10
	fill.Parent = track
	skipFill = fill

	local touchHit = Instance.new("TextButton")
	touchHit.Name = "TouchSkipHitbox"
	touchHit.Size = UDim2.fromScale(1, 1)
	touchHit.BackgroundTransparency = 1
	touchHit.Text = ""
	touchHit.AutoButtonColor = false
	touchHit.ZIndex = 12
	touchHit.Parent = pill
	touchHit.MouseButton1Down:Connect(function()
		touchSkipHeld = true
	end)
	touchHit.MouseButton1Up:Connect(function()
		touchSkipHeld = false
	end)
	touchHit.MouseLeave:Connect(function()
		touchSkipHeld = false
	end)

	UiTheme.ApplySelectionStyle(sg)
	sg:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		syncCutsceneSafeMargins(nil)
	end)
	GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(function()
		syncCutsceneSafeMargins(nil)
	end)
	refreshSkipInputMode(UiTheme.GetPreferredInput())
end

local function setLetterboxVisible(shown: boolean)
	if not cutsceneGui then return end
	local ti = TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
	if shown then
		cutsceneGui.Enabled = true
		if startCutsceneRec then startCutsceneRec() end
		if topBar then
			topBar.Position = UDim2.fromScale(0.5, -0.14)
			TweenService:Create(topBar, ti, { Position = UDim2.fromScale(0.5, 0) }):Play()
		end
		if bottomBar then
			bottomBar.Position = UDim2.fromScale(0.5, 1.14)
			TweenService:Create(bottomBar, ti, { Position = UDim2.fromScale(0.5, 1) }):Play()
		end
	else
		if stopCutsceneRec then stopCutsceneRec() end
		if topBar then
			TweenService:Create(topBar, ti, { Position = UDim2.fromScale(0.5, -0.14) }):Play()
		end
		if bottomBar then
			local tw = TweenService:Create(bottomBar, ti, { Position = UDim2.fromScale(0.5, 1.14) })
			tw:Play()
			tw.Completed:Connect(function()
				if not isPlaying and cutsceneGui then
					cutsceneGui.Enabled = false
				end
			end)
		else
			cutsceneGui.Enabled = false
		end
	end
end

local function spawnCutsceneStageProps(actNum: number, echoPos: Vector3)
	cleanupTempProps()
	local folder = Instance.new("Folder")
	folder.Name = "RZ_CutsceneStageProps"
	folder.Parent = workspace
	tempPropsFolder = folder

	-- Dramatic rim light & relay/core spark emitter so Echo's eyes & silhouette read clearly
	local rimPart = Instance.new("Part")
	rimPart.Name = "CutsceneRimLight"
	rimPart.Anchored = true
	rimPart.CanCollide = false
	rimPart.CanQuery = false
	rimPart.CanTouch = false
	rimPart.Transparency = 1
	rimPart.Size = Vector3.new(1, 1, 1)
	rimPart.Position = echoPos + Vector3.new(2.5, 4.5, -5.5)
	rimPart.Parent = folder

	local rimLight = Instance.new("PointLight")
	rimLight.Color = if actNum == 2 then Color3.fromRGB(95, 220, 245) else Color3.fromRGB(255, 72, 92)
	rimLight.Brightness = 2.6
	rimLight.Range = 28
	rimLight.Shadows = false
	rimLight.Parent = rimPart

	if actNum == 2 then
		-- Broken sparking optical signal relay beside the Echo
		local relay = Instance.new("Part")
		relay.Name = "BrokenOpticalRelay"
		relay.Anchored = true
		relay.CanCollide = false
		relay.Size = Vector3.new(2.2, 4.6, 1.4)
		relay.Material = Enum.Material.CorrodedMetal
		relay.Color = Color3.fromRGB(38, 42, 48)
		relay.CFrame = CFrame.new(echoPos + Vector3.new(-4.0, -1.6, -1.2)) * CFrame.Angles(0, math.rad(24), math.rad(10))
		relay.Parent = folder

		local lens = Instance.new("Part")
		lens.Name = "RelayLens"
		lens.Anchored = true
		lens.CanCollide = false
		lens.Size = Vector3.new(1.1, 1.1, 0.3)
		lens.Material = Enum.Material.Neon
		lens.Color = Color3.fromRGB(85, 224, 245)
		lens.CFrame = relay.CFrame * CFrame.new(0, 1.1, -0.75)
		lens.Parent = folder

		local sparks = Instance.new("ParticleEmitter")
		sparks.Color = ColorSequence.new(Color3.fromRGB(115, 238, 255), Color3.fromRGB(255, 190, 90))
		sparks.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.22), NumberSequenceKeypoint.new(1, 0) })
		sparks.Lifetime = NumberRange.new(0.25, 0.65)
		sparks.Rate = 24
		sparks.Speed = NumberRange.new(3, 9)
		sparks.SpreadAngle = Vector2.new(80, 80)
		sparks.LightEmission = 1
		sparks.Parent = lens
	else
		-- Act 3 Core resonance flare particles framing the Echo
		local flareHost = Instance.new("Part")
		flareHost.Name = "CoreFlareHost"
		flareHost.Anchored = true
		flareHost.CanCollide = false
		flareHost.Transparency = 1
		flareHost.Size = Vector3.new(1, 1, 1)
		flareHost.Position = echoPos + Vector3.new(0, 2.5, 1.5)
		flareHost.Parent = folder

		local flare = Instance.new("ParticleEmitter")
		flare.Color = ColorSequence.new(Color3.fromRGB(255, 65, 86), Color3.fromRGB(85, 224, 245))
		flare.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.45), NumberSequenceKeypoint.new(1, 0) })
		flare.Lifetime = NumberRange.new(0.4, 1.0)
		flare.Rate = 36
		flare.Speed = NumberRange.new(2, 7)
		flare.SpreadAngle = Vector2.new(160, 160)
		flare.LightEmission = 1
		flare.Parent = flareHost
	end
end

local function spawnEyeAwakenBurst(actNum: number, eyePos: Vector3)
	if not tempPropsFolder then return end
	local host = Instance.new("Part")
	host.Name = "EyeAwakenBurst"
	host.Anchored = true
	host.CanCollide = false
	host.Transparency = 1
	host.Size = Vector3.new(0.5, 0.5, 0.5)
	host.Position = eyePos
	host.Parent = tempPropsFolder

	local pe = Instance.new("ParticleEmitter")
	pe.Color = if actNum == 2
		then ColorSequence.new(Color3.fromRGB(115, 242, 255), Color3.fromRGB(40, 130, 128))
		else ColorSequence.new(Color3.fromRGB(255, 68, 92), Color3.fromRGB(95, 232, 255))
	pe.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.35), NumberSequenceKeypoint.new(1, 0) })
	pe.Lifetime = NumberRange.new(0.35, 0.8)
	pe.Speed = NumberRange.new(2.5, 8.5)
	pe.SpreadAngle = Vector2.new(120, 120)
	pe.LightEmission = 1
	pe.Rate = 0
	pe.Parent = host
	pe:Emit(36)
end

local REVEAL_FADE_OUT = 0.3
local REVEAL_FADE_IN = 0.35
local CAMERA_RADIUS = 0.9
local fadeGui: ScreenGui? = nil
local fadeFrame: Frame? = nil

local function getFadeFrame(): Frame
	if fadeFrame and fadeFrame.Parent and fadeGui and fadeGui.Parent then
		return fadeFrame
	end
	local pg = localPlayer:WaitForChild("PlayerGui")
	local old = pg:FindFirstChild("RZ_RevealFade")
	if old then old:Destroy() end
	local sg = Instance.new("ScreenGui")
	sg.Name = "RZ_RevealFade"
	sg.DisplayOrder = 41
	sg.IgnoreGuiInset = true
	sg.ScreenInsets = Enum.ScreenInsets.None
	sg.ResetOnSpawn = false
	sg.Parent = pg
	local f = Instance.new("Frame")
	f.Name = "Fade"
	f.Size = UDim2.fromScale(1, 1)
	f.BackgroundColor3 = UiTheme.Palette.Bg
	f.BackgroundTransparency = 1
	f.BorderSizePixel = 0
	f.Parent = sg
	fadeGui = sg
	fadeFrame = f
	return f
end

local function tweenFade(target: number, t: number)
	local f = getFadeFrame()
	TweenService:Create(f, TweenInfo.new(t, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {
		BackgroundTransparency = target,
	}):Play()
end

local function restorePlayerCamera()
	local cam = workspace.CurrentCamera
	if cam then
		cam.CameraType = Enum.CameraType.Custom
		local char = localPlayer.Character
		local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
		if hum then
			cam.CameraSubject = hum
		end
	end
end

function CutsceneController.Stop()
	if not isPlaying then return end
	isPlaying = false
	cutsceneToken += 1
	skipHoldTime = 0
	skipSent = false

	if renderConn then
		renderConn:Disconnect()
		renderConn = nil
	end
	cleanupTempProps()
	setLetterboxVisible(false)
	resetSkipPrompt()

	restorePlayerCamera()
	-- Always: a fade-out that only just started still reads as fully transparent and would end on black
	if fadeFrame then
		tweenFade(1, REVEAL_FADE_IN)
	end
	if onStateChangeCb then
		onStateChangeCb(false)
	end
end

-- ===== Objective reveal cutscenes =====
-- Fade to black, cut to a wall-safe vantage looking at the triggered thing (door, debris,
-- next minigame), slow eased push-in (zero shake / FOV change), fade, restore the player camera.
local function revealRayParams(): RaycastParams
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local ignore: { Instance } = {}
	for _, p in ipairs(Players:GetPlayers()) do
		if p.Character then table.insert(ignore, p.Character) end
	end
	params.FilterDescendantsInstances = ignore
	params.RespectCanCollide = true
	params.IgnoreWater = true
	return params
end

-- Pick a camera spot near `focus` with clear line of sight, preferring the player's side.
local function computeRevealShot(focus: Vector3, prefFrom: Vector3?): (CFrame, CFrame)
	local params = revealRayParams()
	local lookAt = focus + Vector3.new(0, 1.2, 0)
	local origin = focus + Vector3.new(0, 2.0, 0)
	local DIST, HEIGHT = 15, 4.5
	local prefDir: Vector3? = nil
	if prefFrom then
		local flat = Vector3.new(prefFrom.X - focus.X, 0, prefFrom.Z - focus.Z)
		if flat.Magnitude > 0.5 then prefDir = flat.Unit end
	end
	local bestPos = origin + Vector3.new(0, 3, 0)
	local bestScore = -math.huge
	for i = 0, 15 do
		local yaw = math.rad(i * 22.5)
		local dir = Vector3.new(math.sin(yaw), 0, math.cos(yaw))
		local goal = origin + dir * DIST + Vector3.new(0, HEIGHT - 2.0, 0)
		local delta = goal - origin
		local hit = workspace:Raycast(origin, delta, params)
		local reach = if hit then math.max(0, hit.Distance - CAMERA_RADIUS) else delta.Magnitude
		local score = math.min(reach, 13)
		if prefDir then
			score += dir:Dot(prefDir) * 3.5
		end
		if reach >= 4 and score > bestScore then
			bestScore = score
			bestPos = origin + delta.Unit * reach
		end
	end
	local startCf = CFrame.lookAt(bestPos, lookAt)
	-- Slow push-in: 22% closer, never past 3.5 studs from the focus
	local toFocus = lookAt - bestPos
	local push = math.min(toFocus.Magnitude * 0.22, math.max(0, toFocus.Magnitude - 3.5))
	local endPos = bestPos + toFocus.Unit * push
	return startCf, CFrame.lookAt(endPos, lookAt)
end

function CutsceneController.PlayRevealCutscene(payload: any)
	if typeof(payload) ~= "table" or typeof(payload.shots) ~= "table" then return end
	if not cutsceneGui then
		buildCutsceneGui()
	end
	if isPlaying then
		CutsceneController.Stop()
	end

	local shots = {}
	for _, s in ipairs(payload.shots) do
		if typeof(s) == "table" and typeof(s.focus) == "Vector3" then
			table.insert(shots, s)
		end
	end
	if #shots == 0 then return end

	isPlaying = true
	cutsceneToken += 1
	local tok = cutsceneToken
	skipHoldTime = 0
	skipSent = false

	local char = localPlayer.Character
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") :: BasePart? else nil
	local fromPos = if hrp then hrp.Position else nil

	if onStateChangeCb then
		onStateChangeCb(true)
	end
	setLetterboxVisible(true)
	resetSkipPrompt()
	local total = tonumber(payload.duration) or 5
	AudioController.DuckAmbience(total + 0.4, 0.45)

	local camFrom: CFrame? = nil
	local camTo: CFrame? = nil
	local shotStart = 0
	local shotDur = 1

	local function isLive(): boolean
		return cutsceneToken == tok and isPlaying
	end

	-- Sequencer
	task.spawn(function()
		tweenFade(0, REVEAL_FADE_OUT)
		task.wait(REVEAL_FADE_OUT)
		for _, s in ipairs(shots) do
			if not isLive() then return end
			local d = math.clamp(tonumber(s.dur) or 3, 1.2, 6)
			local a, b = computeRevealShot(s.focus, fromPos)
			camFrom, camTo = a, b
			shotStart = os.clock()
			shotDur = d
			local cam = workspace.CurrentCamera
			if cam then
				cam.CameraType = Enum.CameraType.Scriptable
				cam.CFrame = a
			end
			tweenFade(1, REVEAL_FADE_IN)
			if typeof(s.caption) == "string" and onSubtitleCb then
				onSubtitleCb(s.caption, d + 0.6)
			end
			task.wait(math.max(0.1, d - REVEAL_FADE_OUT))
			if not isLive() then return end
			tweenFade(0, REVEAL_FADE_OUT)
			task.wait(REVEAL_FADE_OUT)
		end
		if not isLive() then return end
		CutsceneController.Stop()
	end)

	renderConn = RunService.RenderStepped:Connect(function(dt: number)
		if not isLive() then return end
		local cam = workspace.CurrentCamera
		if cam and camFrom and camTo then
			if cam.CameraType ~= Enum.CameraType.Scriptable then
				cam.CameraType = Enum.CameraType.Scriptable
			end
			local u = math.clamp((os.clock() - shotStart) / shotDur, 0, 1)
			local s = u * u * (3 - 2 * u)
			cam.CFrame = camFrom:Lerp(camTo, s)
		end

		if not skipSent and isSkipInputHeld() then
			skipHoldTime = math.min(SKIP_HOLD_REQUIRED, skipHoldTime + dt)
			if skipFill then
				skipFill.Size = UDim2.fromScale(skipHoldTime / SKIP_HOLD_REQUIRED, 1)
			end
			if skipHoldTime >= SKIP_HOLD_REQUIRED then
				skipSent = true
				if skipLabel then
					skipLabel.Text = "SKIPPING..."
					skipLabel.TextColor3 = UiTheme.Palette.Signal
				end
				if CutsceneRemote then
					CutsceneRemote:FireServer("Skip")
				end
				CutsceneController.Stop()
			end
		elseif skipHoldTime > 0 then
			skipHoldTime = math.max(0, skipHoldTime - dt * 2.5)
			if skipFill then
				skipFill.Size = UDim2.fromScale(skipHoldTime / SKIP_HOLD_REQUIRED, 1)
			end
		end
	end)
end

function CutsceneController.PlaySightCutscene(actNum: number, durationSec: number?, echoStagePos: Vector3?)
	if not cutsceneGui then
		buildCutsceneGui()
	end
	if isPlaying then
		CutsceneController.Stop()
	end

	isPlaying = true
	cutsceneToken += 1
	local tok = cutsceneToken
	skipHoldTime = 0
	skipSent = false

	local dur = math.clamp(durationSec or 10.0, 6.0, 14.0)
	local echoPos = echoStagePos or (if actNum == 2 then Vector3.new(-8, -295.5, 156) else Vector3.new(-14, -295.5, 226))
	local eyeFocus = echoPos + Vector3.new(0, 4.3, -0.5)

	-- Smooth camera dolly endpoints (ZERO shake / sway / FOV kick)
	local camStart: CFrame
	local camMid: CFrame
	local camEnd: CFrame
	if actNum == 2 then
		camStart = CFrame.lookAt(echoPos + Vector3.new(5.5, 2.2, -16.0), echoPos + Vector3.new(-1.0, 2.5, 0))
		camMid = CFrame.lookAt(echoPos + Vector3.new(2.0, 3.6, -9.5), eyeFocus)
		camEnd = CFrame.lookAt(echoPos + Vector3.new(0.8, 4.1, -6.4), eyeFocus)
	else
		camStart = CFrame.lookAt(echoPos + Vector3.new(-7.5, 1.4, -18.0), echoPos + Vector3.new(0, 3.0, 0))
		camMid = CFrame.lookAt(echoPos + Vector3.new(-2.4, 3.4, -10.5), eyeFocus)
		camEnd = CFrame.lookAt(echoPos + Vector3.new(-0.9, 4.2, -6.8), eyeFocus)
	end

	if onStateChangeCb then
		onStateChangeCb(true)
	end
	setLetterboxVisible(true)
	spawnCutsceneStageProps(actNum, echoPos)
	resetSkipPrompt()

	AudioController.DuckAmbience(dur + 0.5, 0.28)

	-- Beat 1: eyes awaken & glow (~2.6s)
	local awakenAt = if actNum == 2 then 2.8 else 2.4
	task.delay(awakenAt, function()
		if cutsceneToken ~= tok or not isPlaying then return end
		AudioController.PlayKey("EchoSightAwaken", if actNum == 3 then 0.86 else 1.0, 0.92)
		spawnEyeAwakenBurst(actNum, eyeFocus)
	end)

	-- Beat 2: operator narration line + subtitle
	local voiceAt = if actNum == 2 then 3.2 else 2.8
	task.delay(voiceAt, function()
		if cutsceneToken ~= tok or not isPlaying then return end
		if actNum == 2 then
			AudioController.PlayKey("NarratorEchoCanSee", 1.0, 0.95)
			if onSubtitleCb then
				onSubtitleCb(
					"[OPERATOR] ...the resonance is rewiring it. It's adapting: it can SEE now. Stay out of its line of sight.",
					6.2
				)
			end
		else
			AudioController.PlayKey("NarratorEchoFullSight", 1.0, 0.95)
			if onSubtitleCb then
				onSubtitleCb(
					"[OPERATOR] Full sight. Full hearing. It knows this facility better than you. Run.",
					6.2
				)
			end
		end
	end)

	-- Smooth RenderStepped camera dolly (pure ease-in-out CFrame lerp, zero shake) + Hold-Space skip
	local elapsed = 0
	renderConn = RunService.RenderStepped:Connect(function(dt: number)
		if cutsceneToken ~= tok or not isPlaying then return end
		elapsed += dt

		local cam = workspace.CurrentCamera
		if cam then
			if cam.CameraType ~= Enum.CameraType.Scriptable then
				cam.CameraType = Enum.CameraType.Scriptable
			end
			local u = math.clamp(elapsed / dur, 0, 1)
			-- Smooth two-segment dolly: wide -> approach -> close on eyes
			local cf: CFrame
			if u < 0.45 then
				local a = u / 0.45
				local s = a * a * (3 - 2 * a)
				cf = camStart:Lerp(camMid, s)
			else
				local a = (u - 0.45) / 0.55
				local s = a * a * (3 - 2 * a)
				cf = camMid:Lerp(camEnd, s)
			end
			cam.CFrame = cf
		end

		-- Hold Space / Gamepad A / Touch pill for 1.0s to skip
		if not skipSent and isSkipInputHeld() then
			skipHoldTime = math.min(SKIP_HOLD_REQUIRED, skipHoldTime + dt)
			if skipFill then
				skipFill.Size = UDim2.fromScale(skipHoldTime / SKIP_HOLD_REQUIRED, 1)
			end
			if skipHoldTime >= SKIP_HOLD_REQUIRED then
				skipSent = true
				if skipLabel then
					skipLabel.Text = "SKIPPING..."
					skipLabel.TextColor3 = UiTheme.Palette.Signal
				end
				if CutsceneRemote then
					CutsceneRemote:FireServer("Skip")
				end
				CutsceneController.Stop()
				return
			end
		else
			if skipHoldTime > 0 then
				skipHoldTime = math.max(0, skipHoldTime - dt * 2.5)
				if skipFill then
					skipFill.Size = UDim2.fromScale(skipHoldTime / SKIP_HOLD_REQUIRED, 1)
				end
			end
		end

		if elapsed >= dur then
			CutsceneController.Stop()
		end
	end)
end

function CutsceneController.Init()
	buildCutsceneGui()
	UiTheme.OnPreferredInputChanged(refreshSkipInputMode, true)
	if not CutsceneRemote then
		CutsceneRemote = Remotes:WaitForChild("CutsceneEvent", 10) :: RemoteEvent?
	end
	if CutsceneRemote then
		CutsceneRemote.OnClientEvent:Connect(function(payload: any)
			if typeof(payload) ~= "table" then return end
			local action = tostring(payload.action or "")
			if action == "Start" then
				local actNum = tonumber(payload.act) or 2
				local dur = tonumber(payload.duration) or 10.0
				local stagePos = if typeof(payload.echoPos) == "Vector3" then payload.echoPos else nil
				CutsceneController.PlaySightCutscene(actNum, dur, stagePos)
			elseif action == "Reveal" then
				CutsceneController.PlayRevealCutscene(payload)
			elseif action == "End" then
				CutsceneController.Stop()
			end
		end)
	end

	Shared:GetAttributeChangedSignal("MatchState"):Connect(function()
		local st = tostring(Shared:GetAttribute("MatchState") or "Lobby")
		if st == "Lobby" or st == "Ending" then
			CutsceneController.Stop()
		end
	end)
end

return CutsceneController
