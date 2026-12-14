--!strict
-- StarterPlayerScripts.RZ_Client.LiftSceneController
-- Drives the playable 28-30s Opening Lift Scene visuals, SurfaceGuis (FloorIndicator & WallMonitor),
-- RZ_LiftFX emergency lights & speaker audio, blackout veil, Noise Meter teaser,
-- and distant corridor yellow light flicker. Zero camera shake by default (opt-in only).

local GuiService = game:GetService("GuiService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local UiTheme = require(Shared:WaitForChild("UiTheme"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local LiftSequenceRemote = Remotes:WaitForChild("LiftSequence", 10) :: RemoteEvent?

local AudioController = require(script.Parent:WaitForChild("AudioController"))

local LiftSceneController = {}

local localPlayer = Players.LocalPlayer
local reduceFlashing = false
local cameraShakeEnabled = false
local seqToken = 0
local joltShakeConn: RBXScriptConnection? = nil
local monitorAnimConn: RBXScriptConnection? = nil
local flickerConn: RBXScriptConnection? = nil
local activeRadioSound: Sound? = nil

local onSubtitleCb: ((string, number) -> ())? = nil
local onNoiseTeaserCb: ((number) -> ())? = nil

local function isReduced(): boolean
	return reduceFlashing or GuiService.ReducedMotionEnabled
end

-- In-cab descent screen overlay refs (Refined RZ telemetry bar, visible only during active lift descent)
local liftOverlayGui: ScreenGui? = nil
local liftOverlayScale: UIScale? = nil
local liftOverlayTopAccent: Frame? = nil
local liftOverlaySideBar: Frame? = nil
local liftOverlayStroke: UIStroke? = nil
local liftOverlayPhaseLbl: TextLabel? = nil
local liftOverlayFloorChip: Frame? = nil
local liftOverlayFloorStroke: UIStroke? = nil
local liftOverlayFloorLbl: TextLabel? = nil
local liftOverlaySignalChip: Frame? = nil
local liftOverlaySignalStroke: UIStroke? = nil
local liftOverlaySignalLbl: TextLabel? = nil

local function updateLiftOverlayScale()
	if not liftOverlayScale then return end
	local cam = workspace.CurrentCamera
	local vp = if cam then cam.ViewportSize else Vector2.new(1280, 720)
	if vp.X <= 1 or vp.Y <= 1 then return end
	liftOverlayScale.Scale = math.clamp(math.min(vp.X / 1280, vp.Y / 720), 0.56, 1.12)
end

local function ensureLiftOverlayGui(): ScreenGui?
	if liftOverlayGui and liftOverlayGui.Parent then
		return liftOverlayGui
	end
	local pg = localPlayer:FindFirstChild("PlayerGui")
	if not (pg and pg:IsA("PlayerGui")) then return nil end

	local existing = pg:FindFirstChild("RZ_LiftOverlayGui")
	if existing then existing:Destroy() end

	local sg = Instance.new("ScreenGui")
	sg.Name = "RZ_LiftOverlayGui"
	sg.DisplayOrder = 18
	sg.IgnoreGuiInset = false
	sg.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	sg.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	sg.ResetOnSpawn = false
	sg.Enabled = false
	sg.Parent = pg
	liftOverlayGui = sg

	local sc = Instance.new("UIScale")
	sc.Name = "RZ_DeviceScale"
	sc.Scale = 1
	sc.Parent = sg
	liftOverlayScale = sc
	updateLiftOverlayScale()

	local bar = Instance.new("Frame")
	bar.Name = "LiftTelemetryBar"
	bar.AnchorPoint = Vector2.new(0.5, 0)
	bar.Position = UDim2.new(0.5, 0, 0, 12)
	bar.Size = UDim2.new(0, 0, 0, 56)
	bar.AutomaticSize = Enum.AutomaticSize.X
	bar.ClipsDescendants = true
	bar.ZIndex = 10
	bar.Parent = sg
	UiTheme.ApplyPanel(bar, {
		bg = UiTheme.Palette.Steel,
		transparency = 0.06,
		cornerRadius = 8,
		strokeColor = UiTheme.Palette.Stroke,
		strokeThickness = 1,
		strokeTransparency = 0,
		accentTop = UiTheme.Palette.Teal,
	})
	liftOverlayStroke = bar:FindFirstChildOfClass("UIStroke")
	local topAcc = bar:FindFirstChild("RZ_ThemeAccentTop")
	liftOverlayTopAccent = if topAcc and topAcc:IsA("Frame") then topAcc else nil

	local barSizeCon = Instance.new("UISizeConstraint")
	barSizeCon.MinSize = Vector2.new(340, 56)
	barSizeCon.MaxSize = Vector2.new(640, 62)
	barSizeCon.Parent = bar

	local sideBar = Instance.new("Frame")
	sideBar.Name = "AccentBar"
	sideBar.AnchorPoint = Vector2.new(0, 0.5)
	sideBar.Position = UDim2.new(0, 5, 0.5, 0)
	sideBar.Size = UDim2.new(0, 4, 1, -14)
	sideBar.BackgroundColor3 = UiTheme.Palette.Teal
	sideBar.BorderSizePixel = 0
	sideBar.ZIndex = 12
	sideBar.Parent = bar
	local sbCorner = Instance.new("UICorner")
	sbCorner.CornerRadius = UDim.new(0, 2)
	sbCorner.Parent = sideBar
	liftOverlaySideBar = sideBar

	local row = Instance.new("Frame")
	row.Name = "Row"
	row.Size = UDim2.new(0, 0, 1, 0)
	row.AutomaticSize = Enum.AutomaticSize.X
	row.BackgroundTransparency = 1
	row.ZIndex = 12
	row.Parent = bar

	local rowPad = Instance.new("UIPadding")
	rowPad.PaddingLeft = UDim.new(0, 18)
	rowPad.PaddingRight = UDim.new(0, 14)
	rowPad.Parent = row

	local rowLayout = Instance.new("UIListLayout")
	rowLayout.FillDirection = Enum.FillDirection.Horizontal
	rowLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	rowLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	rowLayout.Padding = UDim.new(0, 14)
	rowLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rowLayout.Parent = row

	local titleCol = Instance.new("Frame")
	titleCol.Name = "TitleColumn"
	titleCol.LayoutOrder = 1
	titleCol.Size = UDim2.new(0, 0, 0, 38)
	titleCol.AutomaticSize = Enum.AutomaticSize.X
	titleCol.BackgroundTransparency = 1
	titleCol.ZIndex = 12
	titleCol.Parent = row

	local colLayout = Instance.new("UIListLayout")
	colLayout.FillDirection = Enum.FillDirection.Vertical
	colLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	colLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	colLayout.Padding = UDim.new(0, 2)
	colLayout.SortOrder = Enum.SortOrder.LayoutOrder
	colLayout.Parent = titleCol

	local eyebrow = Instance.new("TextLabel")
	eyebrow.Name = "Eyebrow"
	eyebrow.LayoutOrder = 1
	eyebrow.Size = UDim2.new(0, 0, 0, 15)
	eyebrow.AutomaticSize = Enum.AutomaticSize.X
	eyebrow.BackgroundTransparency = 1
	eyebrow.FontFace = UiTheme.FontFaces.Header
	eyebrow.Text = "ELEVATOR CAB // DESCENT"
	eyebrow.TextColor3 = UiTheme.Palette.Muted
	eyebrow.TextSize = 11
	eyebrow.TextXAlignment = Enum.TextXAlignment.Left
	eyebrow.ZIndex = 13
	eyebrow.Parent = titleCol

	local phaseLbl = Instance.new("TextLabel")
	phaseLbl.Name = "PhaseStatus"
	phaseLbl.LayoutOrder = 2
	phaseLbl.Size = UDim2.new(0, 0, 0, 18)
	phaseLbl.AutomaticSize = Enum.AutomaticSize.X
	phaseLbl.BackgroundTransparency = 1
	phaseLbl.FontFace = UiTheme.FontFaces.Mono
	phaseLbl.Text = "DOORS SEALED"
	phaseLbl.TextColor3 = UiTheme.Palette.Bone
	phaseLbl.TextSize = 13
	phaseLbl.TextXAlignment = Enum.TextXAlignment.Left
	phaseLbl.ZIndex = 13
	phaseLbl.Parent = titleCol
	liftOverlayPhaseLbl = phaseLbl

	local floorChip, _ = UiTheme.MakeChip(row, "B1", "active")
	floorChip.Name = "FloorChip"
	floorChip.LayoutOrder = 2
	floorChip.Size = UDim2.fromOffset(60, 32)
	floorChip.ZIndex = 13
	liftOverlayFloorChip = floorChip
	liftOverlayFloorStroke = floorChip:FindFirstChildOfClass("UIStroke")
	local flLbl = floorChip:FindFirstChild("Label")
	if flLbl and flLbl:IsA("TextLabel") then
		flLbl.TextSize = 16
		flLbl.ZIndex = 14
		liftOverlayFloorLbl = flLbl
	end

	local signalChip, _ = UiTheme.MakeChip(row, "LINK OK", "done")
	signalChip.Name = "SignalChip"
	signalChip.LayoutOrder = 3
	signalChip.Size = UDim2.fromOffset(88, 32)
	signalChip.ZIndex = 13
	liftOverlaySignalChip = signalChip
	liftOverlaySignalStroke = signalChip:FindFirstChildOfClass("UIStroke")
	local sigLbl = signalChip:FindFirstChild("Label")
	if sigLbl and sigLbl:IsA("TextLabel") then
		sigLbl.TextSize = 13
		sigLbl.ZIndex = 14
		liftOverlaySignalLbl = sigLbl
	end

	return sg
end

local function setLiftOverlayVisible(visible: boolean)
	local sg = if visible then ensureLiftOverlayGui() else liftOverlayGui
	if not sg then return end
	if visible then
		updateLiftOverlayScale()
	end
	sg.Enabled = visible
end

local function setLiftOverlayAccent(color: Color3, isDanger: boolean)
	if liftOverlayTopAccent then
		liftOverlayTopAccent.BackgroundColor3 = color
	end
	if liftOverlaySideBar then
		liftOverlaySideBar.BackgroundColor3 = color
	end
	if liftOverlayStroke then
		liftOverlayStroke.Color = if isDanger then UiTheme.Palette.Crimson else UiTheme.Palette.Stroke
	end
end

local function setLiftOverlayPhase(text: string, color: Color3?)
	if liftOverlayPhaseLbl then
		liftOverlayPhaseLbl.Text = text
		liftOverlayPhaseLbl.TextColor3 = color or UiTheme.Palette.Bone
	end
end

local function setLiftOverlayFloor(floorLabel: string)
	if not liftOverlayFloorChip or not liftOverlayFloorLbl or not liftOverlayFloorStroke then return end
	local isZero = (floorLabel == "SUB-LEVEL ZERO")
	local col = if isZero then UiTheme.Palette.Teal else UiTheme.Palette.Crimson
	liftOverlayFloorLbl.Text = floorLabel
	liftOverlayFloorLbl.TextColor3 = col
	liftOverlayFloorChip.BackgroundColor3 = UiTheme.DarkTint(col, 0.28)
	liftOverlayFloorStroke.Color = col
	if not isReduced() then
		UiTheme.Pop(liftOverlayFloorChip, 1.09, 0.16)
	end
end

local function setLiftOverlaySignal(isLost: boolean)
	if not liftOverlaySignalChip or not liftOverlaySignalLbl or not liftOverlaySignalStroke then return end
	if isLost then
		liftOverlaySignalLbl.Text = "0.0 Hz LOCK"
		liftOverlaySignalLbl.TextColor3 = UiTheme.Palette.Crimson
		liftOverlaySignalChip.BackgroundColor3 = UiTheme.DarkTint(UiTheme.Palette.Crimson, 0.32)
		liftOverlaySignalStroke.Color = UiTheme.Palette.Crimson
	else
		liftOverlaySignalLbl.Text = "LINK OK"
		liftOverlaySignalLbl.TextColor3 = UiTheme.Palette.Teal
		liftOverlaySignalChip.BackgroundColor3 = UiTheme.DarkTint(UiTheme.Palette.Teal, 0.28)
		liftOverlaySignalStroke.Color = UiTheme.Palette.Teal
	end
end

function LiftSceneController.SetReduceFlashing(val: boolean)
	reduceFlashing = val
end

function LiftSceneController.SetCameraShake(val: boolean)
	cameraShakeEnabled = val
end

function LiftSceneController.SetCallbacks(subtitleCb: (string, number) -> (), noiseTeaserCb: (number) -> ())
	onSubtitleCb = subtitleCb
	onNoiseTeaserCb = noiseTeaserCb
end

local function getLobbyCab(): Model?
	local lobby = workspace:FindFirstChild("Lobby")
	local cab = if lobby then lobby:FindFirstChild("RZ_PH_ElevatorCab") else nil
	return if (cab and cab:IsA("Model")) then cab else nil
end

local function getMapCab(): Model?
	local map = workspace:FindFirstChild("Map")
	local arch = if map then map:FindFirstChild("Architecture") else nil
	local arrival = if arch then arch:FindFirstChild("LiftArrival") else nil
	local cab = if arrival then arrival:FindFirstChild("RZ_PH_MapElevatorCab") else nil
	return if (cab and cab:IsA("Model")) then cab else nil
end

local function getLiftFxFolder(cab: Model?): Folder?
	if not cab then return nil end
	local fx = cab:FindFirstChild("RZ_LiftFX")
	return if (fx and fx:IsA("Folder")) then fx else nil
end

-- Ensures a clean Refined RZ SurfaceGui on RZ_LiftFX.FloorIndicator (Front / -Z face)
local function ensureFloorSurface(cab: Model?): (TextLabel?, Frame?)
	local fx = getLiftFxFolder(cab)
	local part = if fx then fx:FindFirstChild("FloorIndicator") else nil
	if not (part and part:IsA("BasePart")) then return nil, nil end

	local existing = part:FindFirstChild("RZ_FloorGui")
	if existing and existing:IsA("SurfaceGui") then
		return existing:FindFirstChild("FloorText", true) :: TextLabel?, existing:FindFirstChild("Bg") :: Frame?
	end

	local sg = Instance.new("SurfaceGui")
	sg.Name = "RZ_FloorGui"
	sg.Face = Enum.NormalId.Front
	sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	sg.PixelsPerStud = 48
	sg.LightInfluence = 0.08
	sg.AlwaysOnTop = false
	sg.Parent = part

	local bg = Instance.new("Frame")
	bg.Name = "Bg"
	bg.Size = UDim2.fromScale(1, 1)
	bg.ClipsDescendants = true
	bg.Parent = sg
	UiTheme.ApplyPanel(bg, {
		bg = UiTheme.Palette.Steel,
		transparency = 0,
		cornerRadius = 6,
		strokeColor = UiTheme.Palette.Crimson,
		strokeThickness = 3,
		strokeTransparency = 0.15,
		accentTop = UiTheme.Palette.Crimson,
	})

	local deckLbl = Instance.new("TextLabel")
	deckLbl.Name = "DeckEyebrow"
	deckLbl.Size = UDim2.fromScale(0.92, 0.22)
	deckLbl.Position = UDim2.fromScale(0.5, 0.15)
	deckLbl.AnchorPoint = Vector2.new(0.5, 0.5)
	deckLbl.BackgroundTransparency = 1
	deckLbl.FontFace = UiTheme.FontFaces.Mono
	deckLbl.Text = "DECK"
	deckLbl.TextColor3 = UiTheme.Palette.Muted
	deckLbl.TextScaled = true
	deckLbl.ZIndex = 2
	deckLbl.Parent = bg

	local lbl = Instance.new("TextLabel")
	lbl.Name = "FloorText"
	lbl.Size = UDim2.fromScale(0.92, 0.64)
	lbl.Position = UDim2.fromScale(0.5, 0.62)
	lbl.AnchorPoint = Vector2.new(0.5, 0.5)
	lbl.BackgroundTransparency = 1
	lbl.FontFace = UiTheme.FontFaces.Mono
	lbl.Text = "B1"
	lbl.TextColor3 = UiTheme.Palette.Crimson
	lbl.TextScaled = true
	lbl.ZIndex = 2
	lbl.Parent = bg

	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MinTextSize = 18
	constraint.MaxTextSize = 96
	constraint.Parent = lbl

	return lbl, bg
end

-- Ensures a Refined RZ SurfaceGui on RZ_LiftFX.WallMonitor (Facility Map -> vibrating 0.0 Hz flatline)
local function ensureWallMonitor(cab: Model?): (Frame?, Frame?, { Frame }, Frame?)
	local fx = getLiftFxFolder(cab)
	local part = if fx then fx:FindFirstChild("WallMonitor") else nil
	if not (part and part:IsA("BasePart")) then return nil, nil, {}, nil end

	local sg = part:FindFirstChild("RZ_MonitorGui") :: SurfaceGui?
	if not sg then
		sg = Instance.new("SurfaceGui")
		sg.Name = "RZ_MonitorGui"
		sg.Face = Enum.NormalId.Front
		sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		sg.PixelsPerStud = 50
		sg.LightInfluence = 0.05
		sg.Parent = part

		local root = Instance.new("Frame")
		root.Name = "Root"
		root.Size = UDim2.fromScale(1, 1)
		root.ClipsDescendants = true
		root.Parent = sg
		UiTheme.ApplyPanel(root, {
			bg = UiTheme.Palette.Steel,
			transparency = 0,
			cornerRadius = 8,
			strokeColor = UiTheme.Palette.Stroke,
			strokeThickness = 3,
			strokeTransparency = 0,
			accentTop = UiTheme.Palette.Teal,
		})

		-- Page 1: Sector 0 Facility Schematic Map
		local mapPage = Instance.new("Frame")
		mapPage.Name = "MapPage"
		mapPage.Size = UDim2.fromScale(1, 1)
		mapPage.BackgroundTransparency = 1
		mapPage.ZIndex = 2
		mapPage.Parent = root

		local hdr = Instance.new("TextLabel")
		hdr.Size = UDim2.fromScale(0.68, 0.14)
		hdr.Position = UDim2.fromScale(0.04, 0.05)
		hdr.BackgroundTransparency = 1
		hdr.FontFace = UiTheme.FontFaces.HeaderHeavy
		hdr.Text = "SECTOR 0 // SUB-LEVEL SCHEMATIC"
		hdr.TextColor3 = UiTheme.Palette.Bone
		hdr.TextScaled = true
		hdr.TextXAlignment = Enum.TextXAlignment.Left
		hdr.ZIndex = 3
		hdr.Parent = mapPage

		local linkChip = Instance.new("Frame")
		linkChip.Name = "LinkChip"
		linkChip.AnchorPoint = Vector2.new(1, 0)
		linkChip.Position = UDim2.fromScale(0.96, 0.055)
		linkChip.Size = UDim2.fromScale(0.22, 0.11)
		linkChip.BackgroundColor3 = UiTheme.DarkTint(UiTheme.Palette.Teal, 0.28)
		linkChip.BorderSizePixel = 0
		linkChip.ZIndex = 3
		linkChip.Parent = mapPage
		local lcCorner = Instance.new("UICorner")
		lcCorner.CornerRadius = UDim.new(0, 4)
		lcCorner.Parent = linkChip
		local lcStroke = Instance.new("UIStroke")
		lcStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		lcStroke.Color = UiTheme.Palette.Teal
		lcStroke.Thickness = 1.5
		lcStroke.Parent = linkChip
		local lcLbl = Instance.new("TextLabel")
		lcLbl.Size = UDim2.fromScale(0.9, 0.8)
		lcLbl.AnchorPoint = Vector2.new(0.5, 0.5)
		lcLbl.Position = UDim2.fromScale(0.5, 0.5)
		lcLbl.BackgroundTransparency = 1
		lcLbl.FontFace = UiTheme.FontFaces.Mono
		lcLbl.Text = "LINK OK"
		lcLbl.TextColor3 = UiTheme.Palette.Teal
		lcLbl.TextScaled = true
		lcLbl.ZIndex = 4
		lcLbl.Parent = linkChip

		-- Schematic backbone connector lines
		local vSpine = Instance.new("Frame")
		vSpine.Name = "SpineV"
		vSpine.AnchorPoint = Vector2.new(0.5, 0)
		vSpine.Position = UDim2.fromScale(0.50, 0.30)
		vSpine.Size = UDim2.new(0, 3, 0.59, 0)
		vSpine.BackgroundColor3 = UiTheme.Palette.Stroke
		vSpine.BorderSizePixel = 0
		vSpine.ZIndex = 2
		vSpine.Parent = mapPage

		local hSpine = Instance.new("Frame")
		hSpine.Name = "SpineH"
		hSpine.AnchorPoint = Vector2.new(0.5, 0.5)
		hSpine.Position = UDim2.fromScale(0.50, 0.50)
		hSpine.Size = UDim2.new(0.60, 0, 0, 3)
		hSpine.BackgroundColor3 = UiTheme.Palette.Stroke
		hSpine.BorderSizePixel = 0
		hSpine.ZIndex = 2
		hSpine.Parent = mapPage

		-- Geometric schematic nodes (Engine, Central Hub, Sonar, Archive, Core)
		local nodes = {
			{ x = 0.50, y = 0.30, w = 0.20, h = 0.13, lbl = "LIFT" },
			{ x = 0.50, y = 0.50, w = 0.22, h = 0.15, lbl = "HUB" },
			{ x = 0.20, y = 0.50, w = 0.20, h = 0.16, lbl = "DAMP-1" },
			{ x = 0.80, y = 0.50, w = 0.20, h = 0.16, lbl = "DAMP-3" },
			{ x = 0.50, y = 0.71, w = 0.22, h = 0.13, lbl = "DAMP-2" },
			{ x = 0.50, y = 0.89, w = 0.30, h = 0.13, lbl = "CORE 0.0Hz" },
		}
		for _, n in ipairs(nodes) do
			local isCore = (n.lbl == "CORE 0.0Hz")
			local box = Instance.new("TextLabel")
			box.AnchorPoint = Vector2.new(0.5, 0.5)
			box.Position = UDim2.fromScale(n.x, n.y)
			box.Size = UDim2.fromScale(n.w, n.h)
			box.BackgroundColor3 = if isCore then UiTheme.DarkTint(UiTheme.Palette.Crimson, 0.34) else UiTheme.Palette.SteelHi
			box.BorderSizePixel = 0
			box.FontFace = UiTheme.FontFaces.Mono
			box.Text = n.lbl
			box.TextColor3 = if isCore then UiTheme.Palette.Crimson else UiTheme.Palette.Bone
			box.TextScaled = true
			box.ZIndex = 4
			box.Parent = mapPage
			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(0, 5)
			corner.Parent = box
			local st = Instance.new("UIStroke")
			st.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
			st.Color = if isCore then UiTheme.Palette.Crimson else UiTheme.Palette.Teal
			st.Thickness = 2
			st.Parent = box
		end

		-- Page 2: 0.0 Hz Flatline / Vibrating Waveform
		local wavePage = Instance.new("Frame")
		wavePage.Name = "WavePage"
		wavePage.Size = UDim2.fromScale(1, 1)
		wavePage.BackgroundTransparency = 1
		wavePage.Visible = false
		wavePage.ZIndex = 2
		wavePage.Parent = root

		local wHdr = Instance.new("TextLabel")
		wHdr.Size = UDim2.fromScale(0.64, 0.20)
		wHdr.Position = UDim2.fromScale(0.04, 0.06)
		wHdr.BackgroundTransparency = 1
		wHdr.FontFace = UiTheme.FontFaces.Mono
		wHdr.Text = "0.0 Hz // CARRIER LOCK"
		wHdr.TextColor3 = UiTheme.Palette.Crimson
		wHdr.TextScaled = true
		wHdr.TextXAlignment = Enum.TextXAlignment.Left
		wHdr.ZIndex = 3
		wHdr.Parent = wavePage

		local lostChip = Instance.new("Frame")
		lostChip.Name = "LostChip"
		lostChip.AnchorPoint = Vector2.new(1, 0)
		lostChip.Position = UDim2.fromScale(0.96, 0.08)
		lostChip.Size = UDim2.fromScale(0.26, 0.13)
		lostChip.BackgroundColor3 = UiTheme.DarkTint(UiTheme.Palette.Crimson, 0.35)
		lostChip.BorderSizePixel = 0
		lostChip.ZIndex = 3
		lostChip.Parent = wavePage
		local lostCorner = Instance.new("UICorner")
		lostCorner.CornerRadius = UDim.new(0, 4)
		lostCorner.Parent = lostChip
		local lostStroke = Instance.new("UIStroke")
		lostStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		lostStroke.Color = UiTheme.Palette.Crimson
		lostStroke.Thickness = 1.5
		lostStroke.Parent = lostChip
		local lostLbl = Instance.new("TextLabel")
		lostLbl.Size = UDim2.fromScale(0.9, 0.8)
		lostLbl.AnchorPoint = Vector2.new(0.5, 0.5)
		lostLbl.Position = UDim2.fromScale(0.5, 0.5)
		lostLbl.BackgroundTransparency = 1
		lostLbl.FontFace = UiTheme.FontFaces.Mono
		lostLbl.Text = "SIGNAL LOST"
		lostLbl.TextColor3 = UiTheme.Palette.Crimson
		lostLbl.TextScaled = true
		lostLbl.ZIndex = 4
		lostLbl.Parent = lostChip

		local sub = Instance.new("TextLabel")
		sub.Size = UDim2.fromScale(0.92, 0.12)
		sub.Position = UDim2.fromScale(0.04, 0.83)
		sub.BackgroundTransparency = 1
		sub.FontFace = UiTheme.FontFaces.Mono
		sub.Text = "TRANSMISSION LOST // MAINTAIN SILENCE"
		sub.TextColor3 = UiTheme.Palette.Muted
		sub.TextScaled = true
		sub.TextXAlignment = Enum.TextXAlignment.Left
		sub.ZIndex = 3
		sub.Parent = wavePage

		local waveBox = Instance.new("Frame")
		waveBox.Name = "WaveBox"
		waveBox.Size = UDim2.fromScale(0.92, 0.46)
		waveBox.Position = UDim2.fromScale(0.04, 0.31)
		waveBox.BackgroundColor3 = UiTheme.Palette.Bg
		waveBox.BorderSizePixel = 0
		waveBox.ZIndex = 3
		waveBox.Parent = wavePage
		local wbCorner = Instance.new("UICorner")
		wbCorner.CornerRadius = UDim.new(0, 6)
		wbCorner.Parent = waveBox
		local wbStroke = Instance.new("UIStroke")
		wbStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		wbStroke.Color = UiTheme.Palette.Stroke
		wbStroke.Thickness = 2
		wbStroke.Parent = waveBox

		local baseLine = Instance.new("Frame")
		baseLine.Size = UDim2.new(1, 0, 0, 2)
		baseLine.Position = UDim2.fromScale(0, 0.5)
		baseLine.AnchorPoint = Vector2.new(0, 0.5)
		baseLine.BackgroundColor3 = UiTheme.Palette.Teal
		baseLine.BackgroundTransparency = 0.45
		baseLine.BorderSizePixel = 0
		baseLine.ZIndex = 4
		baseLine.Parent = waveBox

		for i = 1, 20 do
			local b = Instance.new("Frame")
			b.Name = "WBar_" .. i
			b.AnchorPoint = Vector2.new(0.5, 0.5)
			b.Position = UDim2.fromScale((i - 0.5) / 20, 0.5)
			b.Size = UDim2.fromScale(0.032, 0.08)
			b.BackgroundColor3 = UiTheme.Palette.Teal
			b.BorderSizePixel = 0
			b.ZIndex = 5
			b.Parent = waveBox
			local bCorner = Instance.new("UICorner")
			bCorner.CornerRadius = UDim.new(0, 2)
			bCorner.Parent = b
		end
	end

	local root = sg:FindFirstChild("Root") :: Frame?
	local mapPage = if root then root:FindFirstChild("MapPage") :: Frame? else nil
	local wavePage = if root then root:FindFirstChild("WavePage") :: Frame? else nil
	local bars: { Frame } = {}
	local wb = if wavePage then wavePage:FindFirstChild("WaveBox") else nil
	if wb then
		for i = 1, 20 do
			local b = wb:FindFirstChild("WBar_" .. i)
			if b and b:IsA("Frame") then
				table.insert(bars, b)
			end
		end
	end
	return mapPage, wavePage, bars, root
end

local function setEmergencyLights(cab: Model?, enabled: boolean, fadeSec: number, blackout: boolean)
	if not cab then return end
	local fx = getLiftFxFolder(cab)
	local foundCustom = false
	if fx then
		for i = 1, 4 do
			local lp = fx:FindFirstChild("EmergencyLight_" .. i)
			if lp then
				local pl = lp:FindFirstChild("Emergency") or lp:FindFirstChildOfClass("PointLight")
				if pl and pl:IsA("PointLight") then
					foundCustom = true
					if enabled and not blackout then
						pl.Enabled = true
						pl.Color = Config.Colors.DangerRed
						TweenService:Create(pl, TweenInfo.new(fadeSec, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
							Brightness = 1.8,
						}):Play()
					else
						local tw = TweenService:Create(pl, TweenInfo.new(math.max(0.1, fadeSec * 0.4), Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
							Brightness = 0,
						})
						tw:Play()
						tw.Completed:Connect(function()
							if pl.Brightness <= 0.02 then
								pl.Enabled = false
							end
						end)
					end
				end
			end
		end
	end

	-- Fallback cab lighting when RZ_LiftFX is not yet present on this cab
	local fallbackLightPart = cab:FindFirstChild("ElevatorLightPart")
	local fallbackLight = if fallbackLightPart then fallbackLightPart:FindFirstChildOfClass("PointLight") else nil
	if fallbackLight then
		if blackout then
			fallbackLight.Enabled = false
			fallbackLight.Brightness = 0
		elseif enabled then
			fallbackLight.Enabled = not foundCustom
			fallbackLight.Color = Config.Colors.DangerRed
			fallbackLight.Brightness = if foundCustom then 0 else 1.45
		else
			fallbackLight.Enabled = true
			fallbackLight.Color = Color3.fromRGB(165, 220, 235)
			fallbackLight.Brightness = 2.0
		end
	end
end

local function setBlackoutVeil(visible: boolean, fadeSec: number)
	local pg = localPlayer:FindFirstChild("PlayerGui")
	local fxGui = if pg then pg:FindFirstChild("OverlayFxGui") else nil
	local veil = if fxGui then fxGui:FindFirstChild("TransitionVeil") :: Frame? else nil
	if not veil then return end
	if visible then
		veil.Visible = true
		veil.BackgroundColor3 = Color3.new(0, 0, 0)
		TweenService:Create(veil, TweenInfo.new(fadeSec, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundTransparency = 0.04,
		}):Play()
	else
		local tw = TweenService:Create(veil, TweenInfo.new(fadeSec, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
			BackgroundTransparency = 1,
		})
		tw:Play()
		tw.Completed:Connect(function()
			if veil.BackgroundTransparency >= 0.96 then
				veil.Visible = false
			end
		end)
	end
end

local function triggerJoltShake()
	if joltShakeConn then
		joltShakeConn:Disconnect()
		joltShakeConn = nil
	end
	-- Default OFF: zero camera shake (rely on audio + lighting + blackout veil for comfort)
	if not cameraShakeEnabled or isReduced() then
		return
	end

	local elapsed = 0
	local dur = 0.45
	joltShakeConn = RunService.RenderStepped:Connect(function(dt: number)
		elapsed += dt
		if elapsed >= dur or not cameraShakeEnabled or isReduced() then
			if joltShakeConn then
				joltShakeConn:Disconnect()
				joltShakeConn = nil
			end
			return
		end
		local cam = workspace.CurrentCamera
		if not cam then return end
		local decay = (1 - elapsed / dur) ^ 2
		local amp = 0.018 * decay
		local rx = (math.random() * 2 - 1) * amp
		local ry = (math.random() * 2 - 1) * amp * 0.7
		local rz = (math.random() * 2 - 1) * amp * 1.2
		cam.CFrame = cam.CFrame * CFrame.Angles(rx, ry, rz)
	end)
end

local function startMonitorWaveform(bars: { Frame })
	if monitorAnimConn then
		monitorAnimConn:Disconnect()
		monitorAnimConn = nil
	end
	if #bars == 0 then return end
	local t = 0
	monitorAnimConn = RunService.Heartbeat:Connect(function(dt: number)
		t += dt
		local reduced = isReduced()
		for i, b in ipairs(bars) do
			if not b.Parent then continue end
			local jitter = if reduced then 0.06 else (0.08 + math.abs(math.sin(t * 14 + i * 0.8)) * 0.42)
			local spike = if (not reduced and math.sin(t * 4.5 + i * 0.4) > 0.85) then 0.28 else 0
			b.Size = UDim2.fromScale(0.032, math.clamp(0.06 + jitter + spike, 0.06, 0.92))
			b.BackgroundColor3 = if spike > 0 then UiTheme.Palette.Crimson else UiTheme.Palette.Teal
		end
	end)
end

-- Flickers the distant yellow corridor ceiling light in HubNorth as the lift opens
local function startCorridorYellowFlicker()
	if flickerConn then
		flickerConn:Disconnect()
		flickerConn = nil
	end
	local map = workspace:FindFirstChild("Map")
	local arch = if map then map:FindFirstChild("Architecture") else nil
	local hubNorth = if arch then arch:FindFirstChild("HubNorth") else nil
	local ceilLight = if hubNorth then hubNorth:FindFirstChild("CeilingLight") else nil
	local pl = if ceilLight then ceilLight:FindFirstChildOfClass("PointLight") else nil
	if not (ceilLight and ceilLight:IsA("BasePart") and pl) then return end

	pl.Color = Color3.fromRGB(235, 190, 92)
	local baseBright = math.max(1.2, pl.Brightness)
	local accum = 0
	local elapsed = 0
	flickerConn = RunService.Heartbeat:Connect(function(dt: number)
		elapsed += dt
		if elapsed > 18 or not pl.Parent then
			if pl.Parent then pl.Brightness = baseBright end
			if flickerConn then
				flickerConn:Disconnect()
				flickerConn = nil
			end
			return
		end
		accum += dt
		if accum < (if isReduced() then 0.9 else 0.14) then return end
		accum = 0
		if isReduced() then
			pl.Brightness = baseBright * 0.78
		else
			pl.Brightness = if math.random() < 0.28 then baseBright * 0.18 else baseBright * (0.8 + math.random() * 0.35)
		end
	end)
end

local function setFloorLabelAllCabs(label: string)
	local isZero = (label == "SUB-LEVEL ZERO")
	local accentCol = if isZero then UiTheme.Palette.Teal else UiTheme.Palette.Crimson
	for _, cab in ipairs({ getLobbyCab(), getMapCab() }) do
		local lbl, bg = ensureFloorSurface(cab)
		if lbl then
			lbl.Text = label
			lbl.TextColor3 = accentCol
			if not isReduced() then
				UiTheme.Pop(lbl, 1.08, 0.14)
			end
		end
		if bg then
			local st = bg:FindFirstChildOfClass("UIStroke")
			if st then st.Color = accentCol end
			local topAcc = bg:FindFirstChild("RZ_ThemeAccentTop")
			if topAcc and topAcc:IsA("Frame") then
				topAcc.BackgroundColor3 = accentCol
			end
		end
	end
	setLiftOverlayFloor(label)
end

local function setMonitorFlatlineAllCabs(isFlatline: boolean)
	local animBars: { Frame } = {}
	local topCol = if isFlatline then UiTheme.Palette.Crimson else UiTheme.Palette.Teal
	for _, cab in ipairs({ getLobbyCab(), getMapCab() }) do
		local mapPage, wavePage, bars, root = ensureWallMonitor(cab)
		if mapPage then mapPage.Visible = not isFlatline end
		if wavePage then wavePage.Visible = isFlatline end
		if root then
			local topAcc = root:FindFirstChild("RZ_ThemeAccentTop")
			if topAcc and topAcc:IsA("Frame") then
				topAcc.BackgroundColor3 = topCol
			end
			local st = root:FindFirstChildOfClass("UIStroke")
			if st then
				st.Color = if isFlatline then UiTheme.Palette.Crimson else UiTheme.Palette.Stroke
			end
		end
		for _, b in ipairs(bars) do
			table.insert(animBars, b)
		end
	end
	setLiftOverlaySignal(isFlatline)
	if isFlatline then
		startMonitorWaveform(animBars)
	elseif monitorAnimConn then
		monitorAnimConn:Disconnect()
		monitorAnimConn = nil
	end
end

local function stopActiveRadio()
	if activeRadioSound then
		pcall(function()
			activeRadioSound:Stop()
			activeRadioSound:Destroy()
		end)
		activeRadioSound = nil
	end
end

function LiftSceneController.Reset()
	seqToken += 1
	stopActiveRadio()
	AudioController.SetKeyLoopActive("LiftWinchLoop", false)
	if joltShakeConn then
		joltShakeConn:Disconnect()
		joltShakeConn = nil
	end
	if monitorAnimConn then
		monitorAnimConn:Disconnect()
		monitorAnimConn = nil
	end
	if flickerConn then
		flickerConn:Disconnect()
		flickerConn = nil
	end
	setBlackoutVeil(false, 0.2)
	setLiftOverlayVisible(false)
	setEmergencyLights(getLobbyCab(), false, 0.2, false)
end

local function handleLiftPayload(payload: any)
	if typeof(payload) ~= "table" or typeof(payload.phase) ~= "string" then return end
	local phase = payload.phase :: string

	if phase == "DoorsClose" then
		seqToken += 1
		stopActiveRadio()
		setLiftOverlayVisible(true)
		setLiftOverlayAccent(UiTheme.Palette.Teal, false)
		setLiftOverlayPhase("DOORS SEALED", UiTheme.Palette.Bone)
		setFloorLabelAllCabs("B1")
		setMonitorFlatlineAllCabs(false)
		setEmergencyLights(getLobbyCab(), true, 1.4, false)
		AudioController.PlayKey("LiftDoorClank", 1.0, 0.95)
		task.delay(0.55, function()
			AudioController.SetKeyLoopActive("LiftWinchLoop", true, 0.85)
		end)
	elseif phase == "FloorUpdate" then
		local fl = tostring(payload.floorLabel or "B1")
		setFloorLabelAllCabs(fl)
		if fl == "SUB-LEVEL ZERO" then
			setLiftOverlayAccent(UiTheme.Palette.Teal, false)
			setLiftOverlayPhase("SUB-LEVEL ZERO REACHED", UiTheme.Palette.Teal)
		end
		AudioController.PlayOneShot("CountdownBeep", if fl == "SUB-LEVEL ZERO" then 0.78 else 0.96, 0.45)
	elseif phase == "BriefingLine" then
		setLiftOverlayPhase("RADIO BRIEFING", UiTheme.Palette.Teal)
		local sub = tostring(payload.subtitle or "")
		local dur = tonumber(payload.duration) or 4.2
		if payload.playAudio == true then
			local lobbyFx = getLiftFxFolder(getLobbyCab())
			local speaker = if lobbyFx then lobbyFx:FindFirstChild("Speaker") else nil
			AudioController.DuckAmbience(11.5, 0.42)
			if speaker and speaker:IsA("BasePart") then
				activeRadioSound = AudioController.PlayKeyOnInstance("RadioBriefing", speaker, 10, 65, 1.0)
			else
				activeRadioSound = AudioController.PlayKey("RadioBriefing", 1.0, 1.0)
			end
		end
		if sub ~= "" and onSubtitleCb then
			onSubtitleCb(sub, dur)
		end
	elseif phase == "RadioCut" then
		stopActiveRadio()
		setLiftOverlayAccent(UiTheme.Palette.Crimson, true)
		setLiftOverlayPhase("CARRIER OVERRIDE", UiTheme.Palette.Crimson)
		local lobbyFx = getLiftFxFolder(getLobbyCab())
		local speaker = if lobbyFx then lobbyFx:FindFirstChild("Speaker") else nil
		if speaker and speaker:IsA("BasePart") then
			AudioController.PlayKeyOnInstance("RadioStaticCut", speaker, 10, 65, 0.95)
		else
			AudioController.PlayKey("RadioStaticCut", 1.0, 0.95)
		end
		setMonitorFlatlineAllCabs(true)
		if typeof(payload.subtitle) == "string" and onSubtitleCb then
			onSubtitleCb(payload.subtitle, tonumber(payload.duration) or 2.8)
		end
	elseif phase == "Jolt" then
		setLiftOverlayAccent(UiTheme.Palette.Crimson, true)
		setLiftOverlayPhase("IMPACT DETECTED", UiTheme.Palette.Crimson)
		AudioController.SetKeyLoopActive("LiftWinchLoop", false)
		AudioController.PlayKey("LiftJolt", 1.0, 1.0)
		triggerJoltShake()
	elseif phase == "Blackout" then
		setLiftOverlayVisible(false)
		setEmergencyLights(getLobbyCab(), false, 0.12, true)
		setEmergencyLights(getMapCab(), false, 0.12, true)
		setBlackoutVeil(true, 0.22)
	elseif phase == "OutsideThreat" then
		local pos = if typeof(payload.threatPos) == "Vector3" then payload.threatPos else Vector3.new(0, -294, 15)
		AudioController.PlayKey3D("MetalScrapeOutside", pos, 95, 0.95)
		task.delay(0.95, function()
			AudioController.PlayKey3D("HeavyThudOutside", pos, 95, 1.0)
			triggerJoltShake()
		end)
	elseif phase == "NoiseTeaser" then
		if onNoiseTeaserCb then
			onNoiseTeaserCb(1.6)
		end
	elseif phase == "EmergencyRestore" then
		setBlackoutVeil(false, 0.65)
		setLiftOverlayVisible(true)
		setLiftOverlayAccent(UiTheme.Palette.Crimson, true)
		setLiftOverlayPhase("EMERGENCY POWER", UiTheme.Palette.Amber)
		setEmergencyLights(getMapCab(), true, 0.9, false)
		setFloorLabelAllCabs("SUB-LEVEL ZERO")
		setMonitorFlatlineAllCabs(true)
		-- Ensure thin eerie corridor fog is active for arrival reveal
		local atmo = Lighting:FindFirstChildOfClass("Atmosphere")
		if atmo then
			TweenService:Create(atmo, TweenInfo.new(1.0, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
				Density = 0.44,
			}):Play()
		end
	elseif phase == "DoorsOpen" then
		local tok = seqToken
		setLiftOverlayAccent(UiTheme.Palette.Teal, false)
		setLiftOverlayPhase("BREACH DOORS UNSEALED", UiTheme.Palette.Teal)
		task.delay(3.2, function()
			if seqToken == tok then
				setLiftOverlayVisible(false)
			end
		end)
		local pos = if typeof(payload.threatPos) == "Vector3" then payload.threatPos else Vector3.new(0, -293, 12)
		AudioController.PlayKey3D("LiftDoorCreak", pos, 85, 0.95)
		task.delay(0.6, function()
			AudioController.PlayKey("LiftArrivalAlert", 1.0, 0.9)
		end)
		startCorridorYellowFlicker()
		if onSubtitleCb then
			onSubtitleCb("[SYSTEM ALERT] Sub-Level Zero breach doors unsealed. Warning: unidentified biosignature detected ahead.", 7.5)
		end
	elseif phase == "Complete" then
		setLiftOverlayVisible(false)
		setBlackoutVeil(false, 0.25)
		AudioController.SetKeyLoopActive("LiftWinchLoop", false)
	end
end

function LiftSceneController.Init()
	if not LiftSequenceRemote then
		LiftSequenceRemote = Remotes:WaitForChild("LiftSequence", 10) :: RemoteEvent?
	end
	if LiftSequenceRemote then
		LiftSequenceRemote.OnClientEvent:Connect(handleLiftPayload)
	end

	local function bindViewportScale(cam: Camera?)
		if not cam then return end
		cam:GetPropertyChangedSignal("ViewportSize"):Connect(updateLiftOverlayScale)
		updateLiftOverlayScale()
	end
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		bindViewportScale(workspace.CurrentCamera)
	end)
	bindViewportScale(workspace.CurrentCamera)

	Shared:GetAttributeChangedSignal("MatchState"):Connect(function()
		local st = tostring(Shared:GetAttribute("MatchState") or "Lobby")
		if st == "Lobby" or st == "Ending" then
			LiftSceneController.Reset()
		end
	end)
end

return LiftSceneController
