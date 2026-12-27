--!strict
-- StarterPlayerScripts.RZ_Client.ChallengeController
-- Client UI & interaction controller for Expanded Multi-Stage Objectives (UiTheme v3):
-- Act 1: 3-Band Frequency + Phase Calibration with Deterministic Acoustic Drift
-- Act 2: Panel A Mimic Spoof Filter (2 channels) -> Verified 5/6-Tone HUD Strip -> Console B Sequence + Mimic Handshake Filter
-- Act 3: Multi-Hit Needle Alignment (Substation Breakers 2x, Ordered Phase Consoles 3x, Central Core Purge 3x)

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local UiTheme = require(Shared:WaitForChild("UiTheme"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local ObjectiveChallengeRemote = Remotes:WaitForChild("ObjectiveChallenge", 10) :: RemoteEvent?

local AudioController = require(script.Parent:WaitForChild("AudioController"))
local CursorController = require(script.Parent:WaitForChild("CursorController"))

local ChallengeController = {}

type ChallengeKind = "None" | "Act1Tune" | "Act2Filter" | "Act2Pattern" | "Act2Route" | "Act2Handshake" | "Act3Phase"

local P = UiTheme.Palette
local BG = P.Bg
local PANEL = P.Panel
local PANEL_HI = P.PanelHi
local STROKE = P.Stroke
local BONE = P.Bone
local MUTED = P.Muted
local SIGNAL = P.Signal
local DANGER = P.Danger
local DANGER_TEXT = P.DangerText
local PAPER = P.Paper
local INK = P.Ink

local localPlayer = Players.LocalPlayer
local challengeGui: ScreenGui? = nil
local isOpen = false
local activeKind: ChallengeKind = "None"
local activeAttemptId = 0
local activeStationId = ""
local activeIsSolo = false
local activeExpiresAt = 0
local activeWindowSec = 26
local expiryHandledFor = 0
local tutorialOpen = false
local currentInputMode: UiTheme.InputMode = UiTheme.GetPreferredInput()
local seenTutorials: { [string]: boolean } = {}

-- Goal / transient result line state
local currentGoalText = ""
local resultFlashToken = 0

-- Act 1 Multi-Band Tuning + Drift state
local targetFreq = 4.5
local targetPhase = 180
local playerFreq = 2.0
local playerPhase = 60
local tuneBandIndex = 1
local tuneBandsTotal = 3
local tuneBandName = "SUB-BASS BAND"
local tuneTolFreq = Config.TuneFreqTol
local tuneTolPhase = Config.TunePhaseTol
local tuneDriftFreqAmp = 0.0
local tuneDriftPhaseAmp = 0
local tuneDriftRate = 0.0
local tuneBandStartedAt = 0.0
local lastTuneBothLocked: boolean? = nil

-- Act 2 Routing & Mimic Filter state
local enteredSeq: { string } = {}
local activePatternLen = 5
local cachedPattern: {
	stationId: string,
	tones: { string },
}? = nil
local patternReplayToken = 0
local handshakePulseIndex = 1
local handshakePulsesTotal = 3

-- Act 3 Multi-Hit Needle state
local phaseMode = "Phase" -- "Breaker" | "Phase" | "CorePurge"
local phaseStationLabel = "PHASE CONSOLE"
local phaseHitIndex = 1
local phaseHitsRequired = 3
local phaseZoneCenter = 50
local phaseZoneTol = 18
local phaseNeedleSpeed = 62
local needlePos = 50
local needleDir = 1
local lastPhaseInBand: boolean? = nil
local renderConn: RBXScriptConnection? = nil

-- Live Echo proximity reference
local liveEchoDist = 999
local onStateChangeCb: ((boolean) -> ())? = nil
local onThrowLureCb: (() -> ())? = nil
local onCaptionCb: ((string, number) -> ())? = nil
local onStepHintCb: ((string) -> ())? = nil
local onRoutingCodeChangedCb: ((string?, { string }?, boolean?) -> ())? = nil

-- UI widget references
local rootCard: Frame? = nil
local headerTitle: TextLabel? = nil
local goalHeaderLbl: TextLabel? = nil
local echoWarnLbl: TextLabel? = nil
local timerTrack: Frame? = nil
local timerBarFill: Frame? = nil
local tuneBody: Frame? = nil
local filterBody: Frame? = nil
local patternBody: Frame? = nil
local routeBody: Frame? = nil
local handshakeBody: Frame? = nil
local phaseBody: Frame? = nil

-- Input-mode responsive UI refs
type ButtonBadgeEntry = {
	btn: TextButton,
	kbKey: Enum.KeyCode,
	gpKey: Enum.KeyCode?,
	badgeHost: Frame,
	badgeWidth: number,
	centeredLabel: boolean,
	isPaper: boolean,
	hintRoom: boolean,
}
local buttonBadges: { ButtonBadgeEntry } = {}

-- Tutorial overlay refs (Paper Archive layer)
local tutorialOverlay: Frame? = nil
local tutTitleLbl: TextLabel? = nil
local tutBodyLbl: TextLabel? = nil
local paperSelectionBox: Frame? = nil

-- Act 1 Tune refs
local scopeStroke: UIStroke? = nil
type Lamp = { body: Frame, stroke: UIStroke }
type Trace = { tol: Path2D, target: Path2D, player: Path2D }

-- Moving parts of the machines: scope traces, match needle, sweep dial, lamps, and the short
-- success / fail reaction they all share. One table, because this file is close to Luau's 200-local limit.
local machine: {
	trace: Trace?,
	matchNeedle: Path2D?,
	matchShadow: Path2D?,
	matchLbl: TextLabel?,
	matchPos: number,
	matchVel: number,
	freqLamp: Lamp?,
	freqLbl: TextLabel?,
	phaseLamp: Lamp?,
	phaseLbl: TextLabel?,
	freqKeys: { [TextButton]: number },
	phaseKeys: { [TextButton]: number },
	freqWay: number?,
	phaseWay: number?,
	freqPointer: Frame?,
	phasePointer: Frame?,
	bandLamps: Frame?,
	legend: TextLabel?,
	lit: { zone: Path2D, halo: Path2D, lamp: Lamp }?,
	liveGoal: string?,
	goalKey: number,
	flashing: boolean,
	fitNote: () -> (),
	holdPanelKeys: (ChallengeKind) -> (),
	dimLockKey: () -> (),
	resultLamp: Lamp?,
	feedbackOk: boolean,
	feedbackUntil: number,
	snapFreq: number,
	snapPhase: number,
	zoneEdges: { Frame },
	strikeMark: Frame?,
	strikePos: number?,
} = {
	matchPos = 0,
	matchVel = 0,
	freqKeys = {},
	phaseKeys = {},
	goalKey = -1,
	flashing = false,
	fitNote = function() end,
	holdPanelKeys = function() end,
	dimLockKey = function() end,
	feedbackOk = false,
	feedbackUntil = 0,
	snapFreq = 0,
	snapPhase = 0,
	zoneEdges = {},
}
local freqValLbl: TextLabel? = nil
local phaseValLbl: TextLabel? = nil
local tuneLockBtn: TextButton? = nil

-- Act 2 Filter refs
type ChannelCardRef = {
	card: Frame,
	telemetryLbl: TextLabel,
	chipsRow: Frame,
	selectBtn: TextButton,
}
local filterChannels: { ChannelCardRef } = {}

-- Act 2 Pattern A refs
type ToneChipRef = {
	frame: Frame,
	stroke: UIStroke,
	numLbl: TextLabel,
	toneLbl: TextLabel,
}
local patternChipsContainer: Frame? = nil
local patternChipRefs: { ToneChipRef } = {}

-- Act 2 Route B refs
local routeSlotsContainer: Frame? = nil
local routeSlotChips: { ToneChipRef } = {}
local routeCacheHintLbl: TextLabel? = nil
local routeCacheChipsRow: Frame? = nil
local routeTransmitBtn: TextButton? = nil

-- Act 2 Handshake refs
local hsCounterLbl: TextLabel? = nil
local hsPulseChipsRow: Frame? = nil
local hsToneBadge: Frame? = nil
local hsHzLbl: TextLabel? = nil
local hsTelemetryLbl: TextLabel? = nil

-- Act 3 Phase refs
local phaseLiveLbl: TextLabel? = nil
local phaseHitChipsRow: Frame? = nil
local phaseTrackStroke: UIStroke? = nil
local phaseZoneBand: Path2D? = nil
local phaseNeedle: Path2D? = nil
local phaseAlignBtn: TextButton? = nil
local cardCompact = false -- set by applyCardLayout; the route cache chips tighten their padding while true

-- touchBody replaces body on touch, where the key and gamepad hints have no meaning.
local TUTORIAL_CARDS: { [string]: { title: string, body: string, touchBody: string? } } = {
	Act1Tune = {
		title = "3-BAND DAMPENER CALIBRATION",
		body = "1. Match frequency (A / D) and phase (W / S) to the signal wave. Hold Shift or L1 for coarse steps.\n\n"
			.. "2. Lock all 3 bands in sequence. Later bands drift slowly.\n\n"
			.. "3. Locked bands stay saved if you abort. Wrong locks spike noise.",
		touchBody = "1. Match frequency (-0.2 / +0.2) and phase (-10 / +10) to the signal wave. The outer buttons take coarse steps.\n\n"
			.. "2. Lock all 3 bands in sequence. Later bands drift slowly.\n\n"
			.. "3. Locked bands stay saved if you abort. Wrong locks spike noise.",
	},
	Act2Filter = {
		title = "MIMIC SIGNAL INTERCEPT",
		body = "1. Compare both incoming channels on Panel A.\n\n"
			.. "2. Genuine facility channels carry a positive Hz carrier and SYNC OK. Mimic spoofs show negative or 0.0 Hz, 180 deg ECHO, or duplicate biosig.\n\n"
			.. "3. Select the genuine channel to pin the routing code.",
	},
	Act2Pattern = {
		title = "VERIFIED ROUTING CODE",
		body = "1. This verified sequence stays pinned to your HUD until the relay opens.\n\n"
			.. "2. Enter the tones in order at Console B, or call them out to a teammate.",
	},
	Act2Route = {
		title = "ROUTING CONSOLE B",
		body = "1. Enter the verified tones from Panel A in order using keys 1 to 4 (or D-Pad).\n\n"
			.. "2. Transmit the sequence, then clear the Mimic Handshake filter.",
		touchBody = "1. Tap the verified tones from Panel A in order.\n\n"
			.. "2. Transmit the sequence, then clear the Mimic Handshake filter.",
	},
	Act2Handshake = {
		title = "MIMIC HANDSHAKE FILTER",
		body = "1. Inspect each incoming carrier pulse.\n\n"
			.. "2. Accept positive SYNC carriers (1 or A). Reject negative, 0.0 Hz, or echo spoofs (2 or X).",
		touchBody = "1. Inspect each incoming carrier pulse.\n\n"
			.. "2. ACCEPT positive SYNC carriers. REJECT negative, 0.0 Hz, or echo spoofs.",
	},
	Act3Phase = {
		title = "MULTI-LOCK PHASE ALIGNMENT",
		body = "1. Watch the needle sweep across the track and lock when it enters the signal band.\n\n"
			.. "2. Complete consecutive locks in a row. Sweep speed rises after each hit.\n\n"
			.. "3. Prime Act 3 Phase Consoles in the exact order logged on the 4 Sequence Clue Terminals.",
	},
}

function ChallengeController.IsOpen(): boolean
	return isOpen
end

function ChallengeController.SetEchoDistance(dist: number)
	liveEchoDist = dist
end

function ChallengeController.GetCachedPatternSummary(): (string?, number)
	if not cachedPattern or #cachedPattern.tones == 0 then return nil, 0 end
	local summary = string.format(
		"%s: %s",
		string.upper(cachedPattern.stationId),
		table.concat(cachedPattern.tones, " - ")
	)
	return summary, 999
end

function ChallengeController.SetCallbacks(
	onStateChange: (boolean) -> (),
	onThrowLure: () -> (),
	onCaption: (string, number) -> (),
	onStepHint: ((string) -> ())?,
	onRoutingCodeChanged: ((string?, { string }?, boolean?) -> ())?
)
	onStateChangeCb = onStateChange
	onThrowLureCb = onThrowLure
	onCaptionCb = onCaption
	onStepHintCb = onStepHint
	onRoutingCodeChangedCb = onRoutingCodeChanged
end

-- Local UI helpers (no UiTheme modifications)
local function sanitizeUiText(text: string): string
	-- Strip any em dash (U+2014) so server or client copy never renders one
	return (string.gsub(text, "\226\128\148", ":"))
end

local function makeStroke(parent: Instance, color: Color3, thickness: number?, trans: number?): UIStroke
	local st = Instance.new("UIStroke")
	st.Color = color
	st.Thickness = thickness or 1
	st.Transparency = trans or 0
	st.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	st.Parent = parent
	return st
end

local function addCorner(parent: Instance, radius: number): UICorner
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
	return c
end

local function applyShrinkTruncate(lbl: TextLabel, minSize: number, maxSize: number)
	lbl.TextScaled = true
	lbl.TextTruncate = Enum.TextTruncate.AtEnd
	local existing = lbl:FindFirstChildOfClass("UITextSizeConstraint")
	local constraint = existing or Instance.new("UITextSizeConstraint")
	constraint.MinTextSize = minSize
	constraint.MaxTextSize = maxSize
	constraint.Parent = lbl
end

local function setButtonText(btn: TextButton, text: string)
	local lbl = btn:FindFirstChild("Label")
	if lbl and lbl:IsA("TextLabel") then
		lbl.Text = sanitizeUiText(text)
	else
		btn.Text = sanitizeUiText(text)
	end
end

local function getPaperSelectionBox(): Frame
	if paperSelectionBox ~= nil and paperSelectionBox.Parent == nil then
		return paperSelectionBox
	end
	local box = Instance.new("Frame")
	box.Name = "RZ_PaperSelectionBox"
	box.BackgroundTransparency = 1
	box.BorderSizePixel = 0
	box.Size = UDim2.fromScale(1, 1)
	box.Active = false
	box.Interactable = false
	addCorner(box, 2)
	makeStroke(box, INK, 1, 0)
	paperSelectionBox = box
	return box
end

local function stylePaperKeycap(cap: Frame)
	cap.BackgroundColor3 = PAPER
	cap.BackgroundTransparency = 0
	local st = cap:FindFirstChildOfClass("UIStroke")
	if st then
		st.Color = INK
		st.Thickness = 1
		st.Transparency = 0.25
	end
	local lbl = cap:FindFirstChild("Label")
	if lbl and lbl:IsA("TextLabel") then
		lbl.TextColor3 = INK
	end
end

local function stylePaperButton(btn: TextButton)
	local baseCol = PAPER
	local hoverCol = Color3.fromRGB(194, 184, 162)
	local pressCol = Color3.fromRGB(182, 172, 150)

	btn.BackgroundColor3 = baseCol
	btn.BackgroundTransparency = 0
	btn.BorderSizePixel = 0
	btn.AutoButtonColor = false
	btn.SelectionImageObject = getPaperSelectionBox()

	addCorner(btn, 2)
	makeStroke(btn, INK, 1, 0.15)

	local isHovered = false
	btn.MouseEnter:Connect(function()
		isHovered = true
		UiTheme.Tween(btn, { BackgroundColor3 = hoverCol }, 0.08)
	end)
	btn.MouseLeave:Connect(function()
		isHovered = false
		UiTheme.Tween(btn, { BackgroundColor3 = baseCol }, 0.08)
	end)
	btn.MouseButton1Down:Connect(function()
		UiTheme.Tween(btn, { BackgroundColor3 = pressCol }, 0.06)
	end)
	btn.MouseButton1Up:Connect(function()
		UiTheme.Tween(btn, { BackgroundColor3 = if isHovered then hoverCol else baseCol }, 0.08)
	end)
end

local function getGamepadGlyphImage(keyCode: Enum.KeyCode?): string
	if not keyCode then return "" end
	local ok, img = pcall(function()
		return UserInputService:GetImageForKeyCode(keyCode)
	end)
	if ok and type(img) == "string" and #img > 0 then
		return img
	end
	return ""
end

local function layoutButtonLabelForBadge(entry: ButtonBadgeEntry, showBadge: boolean)
	local lbl = entry.btn:FindFirstChild("Label")
	if not (lbl and lbl:IsA("TextLabel")) then
		return
	end
	-- A tone key carries its mark over its name. Both are centred in the room the key hint leaves.
	local mark = entry.btn:FindFirstChild("ToneMark")
	if entry.hintRoom then
		local reserve = if showBadge then entry.badgeWidth + 12 else 0
		lbl.TextXAlignment = Enum.TextXAlignment.Center
		lbl.Position = UDim2.new(0, 8, if mark then 0.5 else 0, 0)
		lbl.Size = UDim2.new(1, -(16 + reserve), if mark then 0.42 else 1, 0)
		if mark and mark:IsA("Frame") then mark.Position = UDim2.new(0.5, -reserve / 2, 0.14, 0) end
		return
	end
	if not showBadge then
		lbl.TextXAlignment = Enum.TextXAlignment.Center
		lbl.Position = UDim2.new(0, 4, 0, 0)
		lbl.Size = UDim2.new(1, -8, 1, 0)
		return
	end
	if entry.centeredLabel then
		local inset = entry.badgeWidth + 16
		lbl.TextXAlignment = Enum.TextXAlignment.Center
		lbl.Position = UDim2.new(0, inset, 0, 0)
		lbl.Size = UDim2.new(1, -(inset * 2), 1, 0)
	else
		local rightReserve = entry.badgeWidth + 14
		lbl.TextXAlignment = Enum.TextXAlignment.Left
		lbl.Position = UDim2.new(0, 8, 0, 0)
		lbl.Size = UDim2.new(1, -(8 + rightReserve), 1, 0)
	end
end

-- A key hint is a dark inlay in the cap, so it does not read as a second button on top of the first
local function styleKeyInlay(cap: Frame)
	cap.BackgroundColor3 = BG
	cap.BackgroundTransparency = 0.25
	local st = cap:FindFirstChildOfClass("UIStroke")
	if st then st.Color = BG end
	local lbl = cap:FindFirstChild("Label")
	if lbl and lbl:IsA("TextLabel") then
		local word = #lbl.Text > 1
		lbl.TextSize = if word then 14 else 17
		local pad = cap:FindFirstChildOfClass("UIPadding")
		if pad and word then
			pad.PaddingLeft, pad.PaddingRight = UDim.new(0, 11), UDim.new(0, 11)
		end
	end
end

local function populateInputBadge(entry: ButtonBadgeEntry, mode: UiTheme.InputMode)
	local host = entry.badgeHost
	local zIndex = entry.btn.ZIndex + 3
	for _, c in ipairs(host:GetChildren()) do
		if c:IsA("GuiObject") then c:Destroy() end
	end

	if mode == "Touch" then
		host.Visible = false
		layoutButtonLabelForBadge(entry, false)
		return
	end

	host.Visible = true
	layoutButtonLabelForBadge(entry, true)

	if mode == "Gamepad" and entry.gpKey then
		local glyphImg = getGamepadGlyphImage(entry.gpKey)
		if glyphImg ~= "" then
			local img = Instance.new("ImageLabel")
			img.Name = "GamepadGlyph"
			img.AnchorPoint = Vector2.new(1, 0.5)
			img.Position = UDim2.new(1, 0, 0.5, 0)
			img.Size = UDim2.fromOffset(22, 22)
			img.BackgroundTransparency = 1
			img.Image = glyphImg
			img.ImageColor3 = if entry.isPaper then INK else BONE
			img.ScaleType = Enum.ScaleType.Fit
			img.Active = false
			img.Interactable = false
			img.ZIndex = zIndex
			img.Parent = host
			return
		end
		local cap = UiTheme.MakeKeycap(host, UiTheme.GetKeyLabel(entry.gpKey))
		cap.AnchorPoint = Vector2.new(1, 0.5)
		cap.Position = UDim2.new(1, 0, 0.5, 0)
		cap.ZIndex = zIndex
		local lbl = cap:FindFirstChild("Label")
		if lbl and lbl:IsA("TextLabel") then lbl.ZIndex = zIndex + 1 end
		if entry.isPaper then stylePaperKeycap(cap) else styleKeyInlay(cap) end
		return
	end

	local cap = UiTheme.MakeKeycap(host, UiTheme.GetKeyLabel(entry.kbKey))
	cap.AnchorPoint = Vector2.new(1, 0.5)
	cap.Position = UDim2.new(1, 0, 0.5, 0)
	cap.ZIndex = zIndex
	local lbl = cap:FindFirstChild("Label")
	if lbl and lbl:IsA("TextLabel") then lbl.ZIndex = zIndex + 1 end
	if entry.isPaper then stylePaperKeycap(cap) else styleKeyInlay(cap) end
end

local function attachButtonKeyBadge(
	btn: TextButton,
	kbKey: Enum.KeyCode,
	gpKey: Enum.KeyCode?,
	badgeWidth: number?,
	centeredLabel: boolean?,
	isPaper: boolean?,
	hintRoom: boolean?
): Frame
	local bw = badgeWidth or 48
	local host = Instance.new("Frame")
	host.Name = "InputBadgeHost"
	host.AnchorPoint = Vector2.new(1, 0.5)
	host.Position = UDim2.new(1, -10, 0.5, 0)
	host.Size = UDim2.fromOffset(bw, 26)
	host.BackgroundTransparency = 1
	host.Active = false
	host.Interactable = false
	host.ZIndex = btn.ZIndex + 3
	host.Parent = btn

	local entry: ButtonBadgeEntry = {
		btn = btn,
		kbKey = kbKey,
		gpKey = gpKey,
		badgeHost = host,
		badgeWidth = bw,
		centeredLabel = centeredLabel == true,
		isPaper = isPaper == true,
		hintRoom = hintRoom == true,
	}
	table.insert(buttonBadges, entry)
	populateInputBadge(entry, currentInputMode)
	return host
end

-- Built from the same parts as the noise meter: a steel body, a slotted screw and a pane of glass.
local hardware = {
	-- Teal that holds 4.5:1 as print on the cream dial paper
	tealInk = SIGNAL:Lerp(INK, 0.84),
	keySteel = STROKE:Lerp(MUTED, 0.22),
	keyLit = STROKE:Lerp(MUTED, 0.5),
	quiet = BONE:Lerp(MUTED, 0.55), -- print on a dead slot
	-- A step the wrong way: a shade under the plain key, still a whole raised cap, because it still works
	keyDim = STROKE:Lerp(MUTED, 0.08),
	keyRed = DANGER:Lerp(BG, 0.5),
	-- A key with nothing to do yet is no key at all: a blank slot cut into the panel, darker than the panel
	dead = BG:Lerp(Color3.new(0, 0, 0), 0.5),
	-- The one key a timing panel is about. Bone and signal are equally bright, so the change to signal inside the
	-- zone is a change of colour and never a flash.
	keyMain = BONE:Lerp(MUTED, 0.3),
	-- Waves drawn on a tone's mark: more waves, higher tone; 0.0 Hz is a flat line
	waves = { LOW = 1, MID = 2, HIGH = 4, ZERO = 0 } :: { [string]: number },
}

-- Keys are raised caps standing in a dark well. The button itself is the side of the cap, seen below it as a
-- skirt; pressing slides cap, label and key hint down into the well together.
local KEY_TRAVEL = 6

function hardware.press(btn: GuiButton, down: boolean)
	local travel = btn:FindFirstChild("KeyTravel")
	local skirt = btn:FindFirstChild("KeySkirt")
	if not (travel and travel:IsA("UIPadding") and skirt and skirt:IsA("Frame")) then return end
	if btn:GetAttribute("RZ_Dead") == true then
		travel.PaddingTop, travel.PaddingBottom = UDim.new(), UDim.new()
		return
	end
	local top = if down then KEY_TRAVEL - 1 else 0
	travel.PaddingTop = UDim.new(0, top)
	travel.PaddingBottom = UDim.new(0, KEY_TRAVEL - top)
	skirt.Position = UDim2.fromOffset(0, -top)
end

-- The colour of a key. Call it after every UiTheme.ApplyButton, which resets the button to a flat outline.
-- dead: no cap, only the empty slot, because the key has nothing to do yet.
function hardware.face(btn: GuiButton, face: Color3, dead: boolean?)
	local isDead = dead == true
	for prefix, col in pairs({
		RZ_BaseBg = face,
		RZ_HoverBg = face:Lerp(BONE, if isDead then 0.05 else 0.14),
		RZ_PressBg = face:Lerp(BG, 0.3),
	}) do
		btn:SetAttribute(prefix .. "R", col.R)
		btn:SetAttribute(prefix .. "G", col.G)
		btn:SetAttribute(prefix .. "B", col.B)
	end
	btn:SetAttribute("RZ_BaseTrans", 0)
	btn:SetAttribute("RZ_HoverTrans", 0)
	btn:SetAttribute("RZ_PressTrans", 0)
	btn:SetAttribute("RZ_Dead", isDead)
	for name, shown in pairs({ Cap = not isDead, KeySkirt = not isDead, Recess = isDead }) do
		local part = btn:FindFirstChild(name)
		if part and part:IsA("GuiObject") then part.Visible = shown end
	end
	btn.BackgroundColor3 = face
	btn.BackgroundTransparency = 0
	local corner = btn:FindFirstChildOfClass("UICorner")
	if corner then corner.CornerRadius = UDim.new(0, 5) end
	local well = btn:FindFirstChildOfClass("UIStroke")
	if well then
		well.Color, well.Thickness, well.Transparency = Color3.new(0, 0, 0), 2, 0.25
	end
	hardware.press(btn, false)
end

function hardware.key(btn: GuiButton, face: Color3)
	local travel = Instance.new("UIPadding")
	travel.Name = "KeyTravel"
	travel.Parent = btn
	local skirt = Instance.new("Frame")
	skirt.Name = "KeySkirt"
	skirt.Size = UDim2.new(1, 0, 1, KEY_TRAVEL)
	skirt.BackgroundColor3 = Color3.new(0, 0, 0)
	skirt.BackgroundTransparency = 0.42
	skirt.BorderSizePixel = 0
	skirt.Active = false
	skirt.Interactable = false
	skirt.ZIndex = 1
	skirt.Parent = btn
	addCorner(skirt, 5)
	local cap = Instance.new("Frame")
	cap.Name = "Cap"
	cap.Size = UDim2.fromScale(1, 1)
	cap.BorderSizePixel = 0
	cap.Active = false
	cap.Interactable = false
	cap.ZIndex = 2
	cap.Parent = btn
	addCorner(cap, 5)
	-- Lit from above like the bezel: the top edge catches the light and the face falls off toward the player
	local shade = Instance.new("UIGradient")
	shade.Rotation = 90
	shade.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.new(0.7, 0.7, 0.7))
	shade.Parent = cap
	local rim = makeStroke(cap, Color3.new(1, 1, 1), 1, 0)
	local rimShade = Instance.new("UIGradient")
	rimShade.Rotation = 90
	rimShade.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.new(0, 0, 0))
	rimShade.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.3),
		NumberSequenceKeypoint.new(0.4, 0.85),
		NumberSequenceKeypoint.new(1, 0.4),
	})
	rimShade.Parent = rim
	local wear = Instance.new("ImageLabel")
	wear.Name = "Wear"
	wear.Size = UDim2.fromScale(1, 1)
	wear.BackgroundTransparency = 1
	wear.Image = UiTheme.Textures.Scratches
	wear.ImageColor3 = BONE
	wear.ImageTransparency = 0.78
	wear.ScaleType = Enum.ScaleType.Crop
	wear.ZIndex = 2
	wear.Parent = cap
	addCorner(wear, 5)
	-- The shadow the panel's edge throws into the slot while the key is dead
	local recess = Instance.new("Frame")
	recess.Name = "Recess"
	recess.Size = UDim2.fromScale(1, 1)
	recess.BackgroundColor3 = Color3.new(0, 0, 0)
	recess.BorderSizePixel = 0
	recess.Active = false
	recess.Interactable = false
	recess.Visible = false
	recess.ZIndex = 2
	recess.Parent = btn
	addCorner(recess, 5)
	local fall = Instance.new("UIGradient")
	fall.Rotation = 90
	fall.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.1),
		NumberSequenceKeypoint.new(0.3, 0.85),
		NumberSequenceKeypoint.new(1, 1),
	})
	fall.Parent = recess
	-- Hover and press recolour the button; the cap shows it
	local function follow() cap.BackgroundColor3 = btn.BackgroundColor3 end
	btn:GetPropertyChangedSignal("BackgroundColor3"):Connect(follow)
	btn.MouseButton1Down:Connect(function() hardware.press(btn, true) end)
	btn.MouseButton1Up:Connect(function() hardware.press(btn, false) end)
	btn.MouseLeave:Connect(function() hardware.press(btn, false) end)
	hardware.face(btn, face)
	follow()
end

local function makeTerminalButton(
	parent: Instance,
	name: string,
	text: string,
	variant: UiTheme.ButtonVariant,
	size: UDim2,
	pos: UDim2?,
	textSize: number?
): TextButton
	local b = UiTheme.MakeButton(parent, name, sanitizeUiText(text), variant, nil)
	b.Size = size
	if pos then b.Position = pos end
	b.ZIndex = 36
	local lbl = b:FindFirstChild("Label")
	if lbl and lbl:IsA("TextLabel") then
		lbl.ZIndex = 38
		local maxSz = textSize or 16
		lbl.TextSize = maxSz
		applyShrinkTruncate(lbl, 12, maxSz)
		lbl.Position = UDim2.fromOffset(4, 0)
		lbl.Size = UDim2.new(1, -8, 1, 0)
	end
	if variant == "danger" then
		UiTheme.ApplyButton(b, nil, { variant = "danger", textColor = BONE })
	end
	hardware.key(b, if variant == "danger" then hardware.keyRed else hardware.keySteel)
	return b
end

-- A key pressed on the keyboard or gamepad pushes the matching on-screen key down as well.
local function dipKey(key: Enum.KeyCode)
	for _, entry in ipairs(buttonBadges) do
		if entry.kbKey == key and not entry.isPaper then
			local shown = true
			local up: Instance? = entry.btn
			while up and up ~= rootCard do
				if up:IsA("GuiObject") and not up.Visible then shown = false end
				up = up.Parent
			end
			if shown then
				hardware.press(entry.btn, true)
				task.delay(0.09, function() hardware.press(entry.btn, false) end)
				return
			end
		end
	end
end

local function styleToneChip(chipFrame: Frame, text: string, toneCol: Color3, bgFill: Color3?)
	chipFrame.BackgroundColor3 = bgFill or PANEL
	chipFrame.BackgroundTransparency = 0.08
	local st = chipFrame:FindFirstChildOfClass("UIStroke")
	if st then
		st.Color = toneCol
		st.Thickness = 1
		st.Transparency = 0
	end
	local lbl = chipFrame:FindFirstChild("Label")
	if lbl and lbl:IsA("TextLabel") then
		lbl.Text = text
		lbl.TextColor3 = toneCol
	end
end

-- === Machine parts ===
local function isReducedMotion(): boolean
	return GuiService.ReducedMotionEnabled or localPlayer:GetAttribute("ReduceFlashing") == true
end

-- Panel lamp: a dark lens that lights in one colour. Every lamp sits next to words that say the same thing.
local function makeLamp(parent: Instance, name: string, size: number, pos: UDim2, z: number): Lamp
	local body = Instance.new("Frame")
	body.Name = name
	body.Position = pos
	body.Size = UDim2.fromOffset(size, size)
	body.BackgroundColor3 = BG
	body.BorderSizePixel = 0
	body.ZIndex = z
	body.Parent = parent
	addCorner(body, math.ceil(size / 2))
	return { body = body, stroke = makeStroke(body, MUTED, 1, 0.35) }
end

local function setLamp(lamp: Lamp?, color: Color3?)
	if not lamp then return end
	lamp.body.BackgroundColor3 = color or BG
	lamp.stroke.Color = color or MUTED
	lamp.stroke.Transparency = if color then 0 else 0.35
end

local function makePath(host: Instance, name: string, thickness: number, color: Color3, z: number): Path2D
	local p = Instance.new("Path2D")
	p.Name = name
	p.Thickness = thickness
	p.Color3 = color
	p.ZIndex = z
	p.Parent = host
	return p
end

-- Dial geometry in fractions of the dial's face, so a face can be any size with the same proportions.
type Dial = { w: number, h: number, pivotY: number, r: number, span: number }
local MATCH_DIAL: Dial = { w = 124, h = 100, pivotY = 116, r = 82, span = math.rad(41) }
local SWEEP_DIAL: Dial = { w = 400, h = 170, pivotY = 152, r = 134, span = math.rad(80) }
local MATCH_LOCK_FROM = 0.86 -- the reading only passes this when both axes are inside tolerance

function hardware.steel(f: GuiObject, radius: number)
	f.BackgroundColor3 = Color3.new(1, 1, 1)
	f.BackgroundTransparency = 0
	f.BorderSizePixel = 0
	addCorner(f, radius)
	local g = Instance.new("UIGradient")
	g.Rotation = 90
	g.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, STROKE:Lerp(MUTED, 0.3)), -- the top edge catches the light
		ColorSequenceKeypoint.new(0.03, STROKE:Lerp(MUTED, 0.04)),
		ColorSequenceKeypoint.new(1, PANEL_HI),
	})
	g.Parent = f
	makeStroke(f, BG, 2, 0)
	local wear = Instance.new("ImageLabel")
	wear.Name = "Wear"
	wear.Size = UDim2.fromScale(1, 1)
	wear.BackgroundTransparency = 1
	wear.Image = UiTheme.Textures.Scratches
	wear.ImageColor3 = BONE
	wear.ImageTransparency = 0.72
	wear.ScaleType = Enum.ScaleType.Crop
	wear.ZIndex = f.ZIndex
	wear.Parent = f
end

function hardware.screw(host: Instance, name: string, pos: UDim2, rot: number, z: number): Frame
	local screw = Instance.new("Frame")
	screw.Name = name
	screw.AnchorPoint = Vector2.new(0.5, 0.5)
	screw.Position = pos
	screw.Size = UDim2.fromOffset(9, 9)
	screw.Rotation = rot
	screw.BackgroundColor3 = MUTED
	screw.BorderSizePixel = 0
	screw.ZIndex = z
	screw.Parent = host
	addCorner(screw, 5)
	makeStroke(screw, BG, 1, 0)
	local slot = Instance.new("Frame")
	slot.Name = "Slot"
	slot.AnchorPoint = Vector2.new(0.5, 0.5)
	slot.Position = UDim2.fromScale(0.5, 0.5)
	slot.Size = UDim2.new(1, 0, 0, 2)
	slot.BackgroundColor3 = BG
	slot.BorderSizePixel = 0
	slot.ZIndex = z + 1
	slot.Parent = screw
	return screw
end

-- Light lying across the pane, strongest at the top left
function hardware.glass(host: Instance, radius: number, strength: number, z: number)
	local pane = Instance.new("Frame")
	pane.Name = "Glass"
	pane.Size = UDim2.fromScale(1, 1)
	pane.BackgroundColor3 = Color3.new(1, 1, 1)
	pane.BorderSizePixel = 0
	pane.Active = false
	pane.Interactable = false
	pane.ZIndex = z
	pane.Parent = host
	addCorner(pane, radius)
	local shine = Instance.new("UIGradient")
	shine.Rotation = 28
	shine.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1 - strength),
		NumberSequenceKeypoint.new(0.34, 1 - strength * 0.36),
		NumberSequenceKeypoint.new(0.35, 1),
		NumberSequenceKeypoint.new(1, 1),
	})
	shine.Parent = pane
end

-- A dark tube set into a bezel. Everything a panel shows sits in one of these; everything it takes is a key.
function hardware.tube(bezel: Instance, name: string, pos: UDim2, size: UDim2): (Frame, UIStroke)
	local tube = Instance.new("Frame")
	tube.Name = name
	tube.Position = pos
	tube.Size = size
	tube.BackgroundColor3 = BG:Lerp(SIGNAL, 0.035)
	tube.BorderSizePixel = 0
	tube.ClipsDescendants = true
	tube.ZIndex = 35
	tube.Parent = bezel
	addCorner(tube, 8)
	local rim = makeStroke(tube, BG, 3, 0)
	-- The tube curves away at its edges. The shade lies under whatever is shown, so print at the edge stays readable
	local curve = Instance.new("ImageLabel")
	curve.Name = "TubeEdge"
	curve.Size = UDim2.fromScale(1, 1)
	curve.BackgroundTransparency = 1
	curve.Image = UiTheme.Textures.Vignette
	curve.ImageColor3 = Color3.new(0, 0, 0)
	curve.ImageTransparency = 0.6
	curve.ScaleType = Enum.ScaleType.Stretch
	curve.ZIndex = 35
	curve.Parent = tube
	addCorner(curve, 8)
	hardware.glass(tube, 8, 0.07, 39)
	return tube, rim
end

-- The mark of a tone, the same on its key, in the code and in the slot it was entered into
function hardware.mark(host: Instance, tone: string, color: Color3, z: number, pos: UDim2, size: UDim2): Frame
	local f = Instance.new("Frame")
	f.Name = "ToneMark"
	f.AnchorPoint = Vector2.new(0.5, 0)
	f.Position = pos
	f.Size = size
	f.BackgroundTransparency = 1
	f.Active = false
	f.Interactable = false
	f.ZIndex = z
	f.Parent = host
	local waves = hardware.waves[tone] or 0
	local n = math.max(1, waves * 8)
	local pts = {}
	for i = 0, n do
		local x = i / n
		table.insert(pts, Path2DControlPoint.new(UDim2.fromScale(x, 0.5 - 0.42 * math.sin(x * waves * 2 * math.pi))))
	end
	makePath(f, "Wave", 2.5, color, z):SetControlPoints(pts)
	return f
end

-- The key hint on a dead slot is as quiet as the slot
function hardware.dimHint(host: Instance, off: boolean)
	for _, d in ipairs(host:GetDescendants()) do
		if d:IsA("TextLabel") then
			d.TextColor3 = if off then MUTED else BONE
		elseif d:IsA("ImageLabel") then
			d.ImageTransparency = if off then 0.45 else 0
		elseif d:IsA("UIStroke") then
			d.Transparency = if off then 0.5 else 0
		elseif d:IsA("Frame") then
			d.BackgroundTransparency = if off then 1 else 0.08
		end
	end
end

-- A steel bezel with a screw in the middle of each side margin
function hardware.bezel(parent: Instance, name: string, pos: UDim2, size: UDim2): Frame
	local f = Instance.new("Frame")
	f.Name = name
	f.Position = pos
	f.Size = size
	f.ZIndex = 34
	f.Parent = parent
	hardware.steel(f, 6)
	hardware.screw(f, "BezelScrew_1", UDim2.new(0, 9, 0.5, 0), 24, 35)
	hardware.screw(f, "BezelScrew_2", UDim2.new(1, -9, 0.5, 0), 118, 35)
	return f
end

local function dialPoint(d: Dial, frac: number, r: number): UDim2
	local a = -d.span + 2 * d.span * frac
	return UDim2.fromScale(0.5 + math.sin(a) * r / d.w, (d.pivotY - math.cos(a) * r) / d.h)
end

local function setDialArc(p: Path2D, d: Dial, from: number, to: number, r: number)
	local pts = {}
	local n = math.max(3, math.ceil((to - from) * 30))
	for i = 0, n do
		table.insert(pts, Path2DControlPoint.new(dialPoint(d, from + (to - from) * i / n, r)))
	end
	p:SetControlPoints(pts)
end

local function setDialNeedle(p: Path2D, d: Dial, frac: number, r0: number, r1: number)
	p:SetControlPoints({
		Path2DControlPoint.new(dialPoint(d, frac, r0)),
		Path2DControlPoint.new(dialPoint(d, frac, r1)),
	})
end

local function dialTick(host: Instance, d: Dial, frac: number, r: number, w: number, h: number, color: Color3, z: number): Frame
	local t = Instance.new("Frame")
	t.Name = "Tick"
	t.AnchorPoint = Vector2.new(0.5, 0.5)
	t.Position = dialPoint(d, frac, r)
	t.Size = UDim2.fromOffset(w, h)
	t.Rotation = math.deg(-d.span + 2 * d.span * frac)
	t.BackgroundColor3 = color
	t.BorderSizePixel = 0
	t.ZIndex = z
	t.Parent = host
	return t
end

-- Value scale under a FREQ / PHASE readout: the pointer jumps one detent per key press.
local function makeDetentScale(host: Instance, marks: number): Frame
	local rail = Instance.new("Frame")
	rail.Name = "DetentScale"
	rail.Position = UDim2.new(0, 1, 1, -14)
	rail.Size = UDim2.new(1, -18, 0, 12)
	rail.BackgroundTransparency = 1
	rail.ZIndex = 34
	rail.Parent = host
	local ticks: { Frame } = {}
	for i = 0, marks do
		local t = Instance.new("Frame")
		t.Name = "Mark"
		t.BackgroundColor3 = MUTED
		t.BackgroundTransparency = if i % 4 == 0 then 0 else 0.3
		t.BorderSizePixel = 0
		t.ZIndex = 34
		t.Parent = rail
		ticks[i + 1] = t
	end
	-- The gui scale is fractional, so evenly spaced marks fell between pixels and some vanished. Each mark
	-- is put on a whole screen pixel and is always 2 px wide.
	local function snap()
		local size, at = rail.AbsoluteSize, rail.AbsolutePosition
		if size.X < 1 or size.Y < 1 then return end
		for i = 0, marks do
			local t = ticks[i + 1]
			local x = math.round(at.X + size.X * i / marks - 1) - at.X
			local h = math.round(size.Y * (if i % 4 == 0 then 0.7 else 0.4))
			local y = math.round(at.Y + size.Y) - h - at.Y
			t.Position = UDim2.fromScale(x / size.X, y / size.Y)
			t.Size = UDim2.fromScale(2 / size.X, h / size.Y)
		end
	end
	rail:GetPropertyChangedSignal("AbsoluteSize"):Connect(snap)
	rail:GetPropertyChangedSignal("AbsolutePosition"):Connect(snap)
	snap()
	local pointer = Instance.new("Frame")
	pointer.Name = "Pointer"
	pointer.AnchorPoint = Vector2.new(0.5, 1)
	pointer.Position = UDim2.fromScale(0, 1)
	pointer.Size = UDim2.fromOffset(3, 12)
	pointer.BackgroundColor3 = BONE
	pointer.BorderSizePixel = 0
	pointer.ZIndex = 36
	pointer.Parent = rail
	return pointer
end

-- way: -1 the value must go down, 1 up, 0 matched. The plate next to the lamp says so in words, and the keys
-- that go that way are lit while the others are dimmed. Every key still works.
local function setAxisReadout(lamp: Lamp?, lbl: TextLabel?, keys: { [TextButton]: number }, way: number)
	local locked = way == 0
	setLamp(lamp, if locked then SIGNAL else nil)
	if lbl then
		lbl.Text = if locked then "MATCHED" elseif way > 0 then "RAISE \u{25B6}" else "\u{25C0} LOWER"
		lbl.TextColor3 = BG
		lbl.BackgroundColor3 = if locked then SIGNAL else BONE
	end
	for btn, delta in pairs(keys) do
		local helps, hinders = delta * way > 0, delta * way < 0
		hardware.face(btn, if helps then hardware.keyLit elseif hinders then hardware.keyDim else hardware.keySteel)
		local text = btn:FindFirstChild("Label")
		if text and text:IsA("TextLabel") then
			text.TextColor3 = if helps then Color3.new(1, 1, 1) elseif hinders then BONE:Lerp(MUTED, 0.35) else BONE
		end
	end
end

-- Single Goal / Result line: shows concise body goal at rest, or one short mono line on result/warning.
local function restGoalLine()
	machine.flashing = false
	setLamp(machine.resultLamp, if machine.liveGoal and machine.goalKey == 3 then SIGNAL else nil)
	if goalHeaderLbl then
		goalHeaderLbl.FontFace = UiTheme.FontFaces.Body
		goalHeaderLbl.TextColor3 = BONE
		applyShrinkTruncate(goalHeaderLbl, 12, if cardCompact then 17 else 16)
		goalHeaderLbl.Text = machine.liveGoal or currentGoalText
	end
end

local function setGoalLine(goalText: string)
	currentGoalText = sanitizeUiText(goalText)
	machine.liveGoal, machine.goalKey = nil, -1
	resultFlashToken += 1
	restGoalLine()
end

-- Every accept and reject goes through here, so all the machines answer the same way:
-- accept = signal lamp, trace snaps onto the target, low latch clunk;
-- reject = red lamp, needle kicks back, trace breaks up, error buzz.
local function showResultLine(msg: string, isSuccess: boolean, revertAfterSec: number?)
	local clean = sanitizeUiText(msg)
	resultFlashToken += 1
	local tok = resultFlashToken
	machine.flashing = true
	machine.feedbackOk = isSuccess
	machine.feedbackUntil = os.clock() + (if isSuccess then 0.35 else 0.55)
	setLamp(machine.resultLamp, if isSuccess then SIGNAL else DANGER)
	if isSuccess then
		AudioController.PlayUiClick(0.62)
	else
		AudioController.PlayUiError()
		if not isReducedMotion() then machine.matchVel -= 6 end
	end
	if goalHeaderLbl then
		goalHeaderLbl.FontFace = UiTheme.FontFaces.Mono
		goalHeaderLbl.TextColor3 = if isSuccess then SIGNAL else DANGER_TEXT
		applyShrinkTruncate(goalHeaderLbl, 12, if cardCompact then 16 else 15)
		goalHeaderLbl.Text = string.upper(clean)
	end
	if not isSuccess and rootCard and rootCard.Visible then
		UiTheme.PlayGlitch(rootCard, 0.25)
	end
	if revertAfterSec and revertAfterSec > 0 then
		task.delay(revertAfterSec, function()
			if resultFlashToken == tok and isOpen then
				restGoalLine()
			end
		end)
	end
end

local function stopAnimLoop()
	if renderConn then
		renderConn:Disconnect()
		renderConn = nil
	end
end

local playToneSequence: (({ string }, boolean) -> ())? = nil
local refreshInputModeUI: ((UiTheme.InputMode) -> ())? = nil

local function updateGamepadFocus()
	if not isOpen or UiTheme.GetPreferredInput() ~= "Gamepad" then return end
	local target: GuiObject? = nil
	if tutorialOpen and tutorialOverlay and tutorialOverlay.Visible then
		local btn = tutorialOverlay:FindFirstChild("Btn_DismissTutorial", true)
		if btn and btn:IsA("GuiObject") then target = btn end
	elseif activeKind == "Act1Tune" and tuneLockBtn then
		target = tuneLockBtn
	elseif activeKind == "Act2Filter" and filterChannels[1] then
		target = filterChannels[1].selectBtn
	elseif activeKind == "Act3Phase" and phaseAlignBtn then
		target = phaseAlignBtn
	else
		local activeBody = if activeKind == "Act2Pattern" then patternBody
			elseif activeKind == "Act2Route" then routeBody
			elseif activeKind == "Act2Handshake" then handshakeBody
			else rootCard
		if activeBody then
			for _, d in ipairs(activeBody:GetDescendants()) do
				if d:IsA("TextButton") and d.Visible and d.Active then
					target = d
					break
				end
			end
		end
	end
	if target then
		pcall(function()
			GuiService.SelectedObject = target
		end)
	end
end

local function dismissTutorial(markSeen: boolean)
	local wasOpen = tutorialOpen
	local wasUnseen = activeKind ~= "None"
		and not seenTutorials[activeKind]
		and localPlayer:GetAttribute("RZ_TutSeen_" .. activeKind) ~= true

	tutorialOpen = false
	if tutorialOverlay then
		tutorialOverlay.Visible = false
	end
	if rootCard and isOpen then
		rootCard.Visible = true
	end
	if markSeen and activeKind ~= "None" then
		seenTutorials[activeKind] = true
		localPlayer:SetAttribute("RZ_TutSeen_" .. activeKind, true)
	end
	if markSeen and wasOpen and wasUnseen and isOpen and activeAttemptId > 0 and activeExpiresAt > 0 and activeWindowSec > 0 then
		local now = os.clock()
		activeExpiresAt = now + activeWindowSec
		tuneBandStartedAt = now
		expiryHandledFor = 0
		if ObjectiveChallengeRemote then
			ObjectiveChallengeRemote:FireServer({ action = "Ready", attemptId = activeAttemptId })
		end
	end
	if wasOpen and activeKind == "Act2Pattern" and cachedPattern and #cachedPattern.tones > 0 and playToneSequence then
		playToneSequence(cachedPattern.tones, true)
	end
	task.defer(updateGamepadFocus)
end

local function showTutorialForKind(kind: ChallengeKind, forceShow: boolean)
	local info = TUTORIAL_CARDS[kind]
	if not info or not tutorialOverlay then
		dismissTutorial(false)
		return
	end
	local attrKey = "RZ_TutSeen_" .. kind
	local alreadySeen = seenTutorials[kind] == true or localPlayer:GetAttribute(attrKey) == true
	if not forceShow and alreadySeen then
		dismissTutorial(false)
		return
	end
	if tutTitleLbl then
		tutTitleLbl.Text = sanitizeUiText(info.title)
	end
	if tutBodyLbl then
		local body = if currentInputMode == "Touch" and info.touchBody then info.touchBody else info.body
		tutBodyLbl.TextSize = 17
		tutBodyLbl.Text = sanitizeUiText(body)
		task.defer(machine.fitNote)
	end
	tutorialOpen = true
	tutorialOverlay.Visible = true
	if rootCard then
		rootCard.Visible = false
	end
	task.defer(updateGamepadFocus)
end

function ChallengeController.Close(sendAbort: boolean?)
	local wasOpen = isOpen
	stopAnimLoop()
	tutorialOpen = false
	if tutorialOverlay then
		tutorialOverlay.Visible = false
	end
	if sendAbort and isOpen and activeAttemptId > 0 and ObjectiveChallengeRemote then
		ObjectiveChallengeRemote:FireServer({
			action = "Abort",
			attemptId = activeAttemptId,
		})
	end
	isOpen = false
	activeKind = "None"
	machine.holdPanelKeys("None")
	activeAttemptId = 0
	if challengeGui then
		if GuiService.SelectedObject and GuiService.SelectedObject:IsDescendantOf(challengeGui) then
			pcall(function() GuiService.SelectedObject = nil end)
		end
		challengeGui.Enabled = false
	end
	CursorController.PopUnlock("Minigame")
	if wasOpen and onStateChangeCb then
		task.spawn(onStateChangeCb, false)
	end
end

local function stepFreq(delta: number)
	AudioController.PlayUiClick(1.0 + math.clamp(delta * 0.1, -0.2, 0.2))
	playerFreq = math.clamp(math.floor((playerFreq + delta) * 10 + 0.5) / 10, Config.TuneFreqMin, Config.TuneFreqMax)
end

local function stepPhase(delta: number)
	AudioController.PlayUiClick(1.05)
	playerPhase = (playerPhase + delta) % 360
	if playerPhase < 0 then playerPhase += 360 end
end

local function signedPhaseDiffDeg(cur: number, target: number): number
	local d = ((target - cur + 180) % 360) - 180
	if d < -180 then d += 360 end
	return d
end

local function getDriftedTargets(): (number, number)
	local elapsed = if tutorialOpen then 0 else math.max(0, os.clock() - tuneBandStartedAt)
	local curFreq = math.clamp(targetFreq + tuneDriftFreqAmp * math.sin(elapsed * tuneDriftRate), Config.TuneFreqMin, Config.TuneFreqMax)
	local curPhase = (targetPhase + tuneDriftPhaseAmp * math.sin(elapsed * tuneDriftRate * 0.85)) % 360
	if curPhase < 0 then curPhase += 360 end
	return curFreq, curPhase
end

-- One trace: 44 points joined by tangents that match the sine's slope, so the line stays smooth at 9 Hz.
-- wobble (0..1) breaks the trace up after a rejected lock.
local TRACE_POINTS = 44
local TRACE_MID, TRACE_AMP = 0.5, 0.39
local function tracePoints(freq: number, phaseDeg: number, t: number, wobble: number): { Path2DControlPoint }
	local pts = table.create(TRACE_POINTS)
	local w = freq * math.pi * 1.4
	local base = math.rad(phaseDeg) + t * 2.2
	local reach = 1 / (TRACE_POINTS - 1) / 3
	for i = 1, TRACE_POINTS do
		local x = (i - 1) / (TRACE_POINTS - 1)
		local y = TRACE_MID + math.sin(x * w + base) * TRACE_AMP
		if wobble > 0 then
			y = math.clamp(y + math.noise(x * 31, t * 24) * 0.7 * wobble, 0.04, 0.96)
			pts[i] = Path2DControlPoint.new(UDim2.fromScale(x, y))
		else
			local slope = math.cos(x * w + base) * w * TRACE_AMP * reach
			pts[i] = Path2DControlPoint.new(UDim2.fromScale(x, y), UDim2.fromScale(-reach, -slope), UDim2.fromScale(reach, slope))
		end
	end
	return pts
end

-- The match needle has weight: it swings to the reading and settles.
local function stepMatchNeedle(goal: number, dt: number, color: Color3)
	local p = machine.matchNeedle
	if not p then return end
	local h = math.min(dt, 1 / 30)
	local damping = if isReducedMotion() then 28 else 17
	machine.matchVel += ((goal - machine.matchPos) * 196 - machine.matchVel * damping) * h
	machine.matchPos = math.clamp(machine.matchPos + machine.matchVel * h, -0.03, 1.03)
	p.Color3 = color
	local from = if cardCompact then 50 else 22 -- on a phone the reading is printed under the pivot end
	setDialNeedle(p, MATCH_DIAL, machine.matchPos, from, MATCH_DIAL.r + 3)
	if machine.matchShadow then
		setDialNeedle(machine.matchShadow, MATCH_DIAL, machine.matchPos - 0.02, from, MATCH_DIAL.r)
	end
end

local function updateWaveforms(t: number, dt: number)
	local curTargetFreq, curTargetPhase = getDriftedTargets()
	local freqDiff = playerFreq - curTargetFreq
	local absFreq = math.abs(freqDiff)
	local phaseSigned = signedPhaseDiffDeg(playerPhase, curTargetPhase)
	local absPhase = math.abs(phaseSigned)

	local freqLocked = absFreq <= tuneTolFreq
	local phaseLocked = absPhase <= tuneTolPhase
	local bothLocked = freqLocked and phaseLocked

	local left = machine.feedbackUntil - os.clock()
	local snapped = left > 0 and machine.feedbackOk
	local broken = left > 0 and not machine.feedbackOk

	local trace = machine.trace
	if trace then
		if snapped then
			-- Accepted: both traces sit on the wave that was just locked, before the next band takes the screen.
			local pts = tracePoints(machine.snapFreq, machine.snapPhase, t, 0)
			trace.tol:SetControlPoints(pts)
			trace.target:SetControlPoints(pts)
			trace.player:SetControlPoints(pts)
		else
			local pts = tracePoints(curTargetFreq, curTargetPhase, t, 0)
			trace.tol:SetControlPoints(pts)
			trace.target:SetControlPoints(pts)
			local wobble = if broken and not isReducedMotion() then math.clamp(left / 0.55, 0, 1) else 0
			trace.player:SetControlPoints(tracePoints(playerFreq, playerPhase, t, wobble))
		end
		trace.player.Color3 = if broken then DANGER_TEXT elseif bothLocked or snapped then SIGNAL else BONE
	end

	if scopeStroke then
		scopeStroke.Color = if broken then DANGER elseif bothLocked or snapped then SIGNAL else BG
	end

	local freqScore = math.clamp(1 - (absFreq / 3.5), 0, 1)
	local phaseScore = math.clamp(1 - (absPhase / 180), 0, 1)
	local combined = if bothLocked then 1.0 else math.clamp(freqScore * 0.55 + phaseScore * 0.45, 0.04, 0.85)
	stepMatchNeedle(
		if snapped then 1 else combined,
		dt,
		if broken then P.Stamp else BG
	)
	local lit = bothLocked or snapped
	if machine.lit then
		machine.lit.zone.Color3 = if lit then SIGNAL:Lerp(Color3.new(1, 1, 1), 0.3) else SIGNAL:Lerp(INK, 0.45)
		machine.lit.halo.Visible = lit
		setLamp(machine.lit.lamp, if lit then SIGNAL else nil)
	end
	if machine.matchLbl then
		machine.matchLbl.Text = if snapped then "LOCKED" elseif lit then "MATCHED" else string.format("MATCH %d%%", math.floor(combined * 100 + 0.5))
		-- On a phone the reading is printed on the paper, under the scale
		machine.matchLbl.TextColor3 = if cardCompact then (if lit then hardware.tealInk else INK) elseif lit then SIGNAL else BONE
	end

	-- It says what the + and - here always said, only easier to see, so the puzzle is no easier.
	local freqWay = if freqLocked then 0 elseif freqDiff < 0 then 1 else -1
	if freqWay ~= machine.freqWay then
		machine.freqWay = freqWay
		setAxisReadout(machine.freqLamp, machine.freqLbl, machine.freqKeys, freqWay)
	end
	local phaseWay = if phaseLocked then 0 elseif phaseSigned > 0 then 1 else -1
	if phaseWay ~= machine.phaseWay then
		machine.phaseWay = phaseWay
		setAxisReadout(machine.phaseLamp, machine.phaseLbl, machine.phaseKeys, phaseWay)
	end
	local goalKey = (if freqLocked then 1 else 0) + (if phaseLocked then 2 else 0)
	if goalKey ~= machine.goalKey then
		machine.goalKey = goalKey
		machine.liveGoal = if goalKey == 3 then "Signal matched. Lock the band now."
			elseif goalKey == 1 then "Frequency matched. Now match the phase."
			elseif goalKey == 2 then "Phase matched. Now match the frequency."
			else nil
		if not machine.flashing then restGoalLine() end
	end
	if machine.freqPointer then
		machine.freqPointer.Position = UDim2.fromScale((playerFreq - Config.TuneFreqMin) / (Config.TuneFreqMax - Config.TuneFreqMin), 1)
		machine.freqPointer.BackgroundColor3 = if freqLocked then SIGNAL else BONE
	end
	if machine.phasePointer then
		machine.phasePointer.Position = UDim2.fromScale(playerPhase / 360, 1)
		machine.phasePointer.BackgroundColor3 = if phaseLocked then SIGNAL else BONE
	end
	if freqValLbl then
		freqValLbl.Text = string.format(if cardCompact then "FREQ %.1f/%.1f Hz" else "FREQ %.1f / %.1f Hz", playerFreq, curTargetFreq)
		freqValLbl.TextColor3 = if freqLocked then SIGNAL else BONE
	end
	if phaseValLbl then
		phaseValLbl.Text = string.format("PHASE %03d deg", math.floor(playerPhase + 0.5))
		phaseValLbl.TextColor3 = if phaseLocked then SIGNAL else BONE
	end
	if tuneLockBtn and lastTuneBothLocked ~= bothLocked then
		lastTuneBothLocked = bothLocked
		if bothLocked then
			setButtonText(tuneLockBtn, string.format("LOCK BAND %d/%d", tuneBandIndex, tuneBandsTotal))
			UiTheme.ApplyButton(tuneLockBtn, SIGNAL, { strokeColor = SIGNAL, textColor = BG, strokeThickness = 1 })
			hardware.face(tuneLockBtn, SIGNAL)
			if not isReducedMotion() then UiTheme.Pop(tuneLockBtn, 1.03, 0.14) end
		else
			-- A blank slot until the band can be locked. It still takes a press: locking
			-- too early is the player's mistake to make.
			setButtonText(tuneLockBtn, string.format("BAND %d/%d NOT MATCHED", tuneBandIndex, tuneBandsTotal))
			UiTheme.ApplyButton(tuneLockBtn, nil, { strokeColor = STROKE, textColor = if cardCompact then BONE else BONE:Lerp(MUTED, 0.55), strokeThickness = 1 })
			hardware.face(tuneLockBtn, hardware.dead, true)
		end
		machine.dimLockKey()
	end
end

local function getToneColor(tone: string): Color3
	if tone == "LOW" then return BONE end -- its dim bone in Config reads as switched off on a panel
	return Config.RouteToneColors[tone] or SIGNAL
end

local function playSingleTone(tone: string)
	local pitch = Config.RouteTonePitch[tone] or 1.0
	AudioController.PlayOneShot("CountdownBeep", pitch, 0.78)
end

playToneSequence = function(pattern: { string }, highlightPatternChips: boolean)
	patternReplayToken += 1
	local tok = patternReplayToken
	task.spawn(function()
		for i, tone in ipairs(pattern) do
			if patternReplayToken ~= tok then return end
			playSingleTone(tone)
			if highlightPatternChips then
				for idx, chip in ipairs(patternChipRefs) do
					if idx == i then
						chip.frame.BackgroundColor3 = PANEL_HI
						chip.stroke.Color = BONE
						chip.stroke.Thickness = 1.5
						chip.stroke.Transparency = 0
						UiTheme.Pop(chip.frame, 1.04, 0.14)
					else
						chip.frame.BackgroundColor3 = PANEL
						chip.stroke.Color = getToneColor(pattern[idx] or "ZERO")
						chip.stroke.Thickness = 1
						chip.stroke.Transparency = 0.25
					end
				end
			end
			task.wait(0.34)
		end
		if patternReplayToken == tok and highlightPatternChips then
			for idx, chip in ipairs(patternChipRefs) do
				chip.frame.BackgroundColor3 = PANEL
				chip.stroke.Color = getToneColor(pattern[idx] or "ZERO")
				chip.stroke.Thickness = 1
				chip.stroke.Transparency = 0
			end
		end
	end)
end

local function rebuildPatternChips(tones: { string })
	if not patternChipsContainer then return end
	for _, c in ipairs(patternChipsContainer:GetChildren()) do
		if c:IsA("GuiObject") then c:Destroy() end
	end
	table.clear(patternChipRefs)

	local count = math.max(1, #tones)
	local gap = 6
	local offsetAdj = math.ceil(((count - 1) * gap) / count)
	local frac = 1 / count

	for i, tone in ipairs(tones) do
		local toneCol = getToneColor(tone)
		local chip = Instance.new("Frame")
		chip.Name = "PatternChip_" .. tostring(i)
		chip.LayoutOrder = i
		chip.Size = UDim2.new(frac, -offsetAdj, 1, 0)
		chip.ZIndex = 35
		chip.Parent = patternChipsContainer
		UiTheme.ApplyPanel(chip, {
			bg = PANEL,
			strokeColor = toneCol,
			strokeThickness = 1,
			cornerRadius = 2,
			transparency = 0.08,
		})
		local st = chip:FindFirstChildOfClass("UIStroke") :: UIStroke

		local numLbl = Instance.new("TextLabel")
		numLbl.Name = "StepNum"
		numLbl.Position = UDim2.fromOffset(8, 8)
		numLbl.Size = UDim2.new(1, -16, 0, 18)
		numLbl.BackgroundTransparency = 1
		numLbl.Text = string.format("#%02d", i)
		numLbl.TextXAlignment = Enum.TextXAlignment.Left
		numLbl.ZIndex = 37
		UiTheme.ApplyMono(numLbl, 13, MUTED)
		numLbl.Parent = chip

		local toneLbl = Instance.new("TextLabel")
		toneLbl.Name = "ToneName"
		toneLbl.Position = UDim2.new(0, 6, 0.56, 0)
		toneLbl.Size = UDim2.new(1, -12, 0.36, 0)
		toneLbl.BackgroundTransparency = 1
		toneLbl.Text = tone
		toneLbl.TextXAlignment = Enum.TextXAlignment.Center
		toneLbl.TextYAlignment = Enum.TextYAlignment.Center
		toneLbl.ZIndex = 37
		toneLbl.FontFace = UiTheme.FontFaces.Header
		toneLbl.TextColor3 = toneCol
		applyShrinkTruncate(toneLbl, 14, if count >= 6 then 22 else 24)
		toneLbl.Parent = chip
		hardware.mark(chip, tone, toneCol, 37, UDim2.fromScale(0.5, 0.29), UDim2.new(0.56, 0, 0.2, 0))

		table.insert(patternChipRefs, {
			frame = chip,
			stroke = st,
			numLbl = numLbl,
			toneLbl = toneLbl,
		})
	end
end

local function rebuildRouteSlotChips(count: number)
	if not routeSlotsContainer then return end
	for _, c in ipairs(routeSlotsContainer:GetChildren()) do
		if c:IsA("GuiObject") then c:Destroy() end
	end
	table.clear(routeSlotChips)

	local n = math.max(1, count)
	local gap = 6
	local offsetAdj = math.ceil(((n - 1) * gap) / n)
	local frac = 1 / n

	for i = 1, n do
		local sl = Instance.new("Frame")
		sl.Name = "Slot_" .. tostring(i)
		sl.LayoutOrder = i
		sl.Size = UDim2.new(frac, -offsetAdj, 1, 0)
		sl.BackgroundColor3 = BG
		sl.BorderSizePixel = 0
		sl.ZIndex = 35
		sl.Parent = routeSlotsContainer
		addCorner(sl, 2)
		local st = makeStroke(sl, STROKE, 1, 0)

		local numLbl = Instance.new("TextLabel")
		numLbl.Name = "SlotNum"
		numLbl.Position = UDim2.fromOffset(8, 3)
		numLbl.Size = UDim2.new(1, -16, 0, 22)
		numLbl.BackgroundTransparency = 1
		numLbl.Text = tostring(i)
		numLbl.TextXAlignment = Enum.TextXAlignment.Left
		numLbl.ZIndex = 36
		UiTheme.ApplyMono(numLbl, 19, hardware.quiet)
		numLbl.Parent = sl

		local toneLbl = Instance.new("TextLabel")
		toneLbl.Name = "SlotTone"
		toneLbl.Position = UDim2.new(0, 4, 0.56, 0)
		toneLbl.Size = UDim2.new(1, -8, 0.38, 0)
		toneLbl.BackgroundTransparency = 1
		toneLbl.FontFace = UiTheme.FontFaces.Header
		toneLbl.Text = "---"
		toneLbl.TextColor3 = MUTED
		applyShrinkTruncate(toneLbl, 13, if n >= 6 then 18 else 20)
		toneLbl.ZIndex = 36
		toneLbl.Parent = sl

		table.insert(routeSlotChips, {
			frame = sl,
			stroke = st,
			numLbl = numLbl,
			toneLbl = toneLbl,
		})
	end
end

local function refreshRouteCacheReminder()
	if not (routeCacheHintLbl and routeCacheChipsRow) then return end
	for _, c in ipairs(routeCacheChipsRow:GetChildren()) do
		if c:IsA("GuiObject") then c:Destroy() end
	end
	local pinned = cachedPattern ~= nil and #cachedPattern.tones > 0
	-- Without a code the bar is a lit plate: it holds the thing to do next
	local bar = routeCacheHintLbl.Parent
	if bar and bar:IsA("Frame") then bar.BackgroundColor3 = if pinned then hardware.dead else BONE end
	routeCacheHintLbl.TextColor3 = if pinned then hardware.quiet else BG
	routeCacheHintLbl.FontFace = if pinned then UiTheme.FontFaces.Mono else UiTheme.FontFaces.Header
	applyShrinkTruncate(routeCacheHintLbl, 12, if pinned then 15 else 21)
	routeCacheHintLbl.Size = UDim2.new(if pinned then 0.34 else 1, -20, 1, 0)
	routeCacheChipsRow.Visible = pinned
	if pinned and cachedPattern then
		routeCacheHintLbl.Text = string.format("PINNED: %s", string.upper(cachedPattern.stationId))
		local n = math.max(#cachedPattern.tones, 6)
		for i, tone in ipairs(cachedPattern.tones) do
			local toneCol = getToneColor(tone)
			local chip = Instance.new("Frame")
			chip.Name = "RemChip_" .. tostring(i)
			chip.LayoutOrder = i
			chip.Size = UDim2.new(1 / n, -5, 1, 0)
			chip.BackgroundTransparency = 1
			chip.ZIndex = 36
			chip.Parent = routeCacheChipsRow
			hardware.mark(chip, tone, toneCol, 37, UDim2.new(0.5, 0, 0, 3), UDim2.fromOffset(38, 11))
			local lbl = Instance.new("TextLabel")
			lbl.Name = "Label"
			lbl.Position = UDim2.new(0, 0, 1, -19)
			lbl.Size = UDim2.new(1, 0, 0, 18)
			lbl.BackgroundTransparency = 1
			lbl.Text = tone
			lbl.ZIndex = 37
			UiTheme.ApplyMono(lbl, 15, toneCol)
			lbl.Parent = chip
		end
	else
		routeCacheHintLbl.Text = if activeIsSolo
			then "\u{25B2} NO CODE PINNED: INSPECT PANEL A FIRST"
			else "\u{25B2} NO CODE PINNED: INSPECT PANEL A OR ASK YOUR TEAM"
	end
end

local function refreshRouteSlots()
	local nextIndex = #enteredSeq + 1
	for i = 1, activePatternLen do
		local chip = routeSlotChips[i]
		local v = enteredSeq[i]
		if chip then
			local old = chip.frame:FindFirstChild("ToneMark")
			if old then old:Destroy() end
			chip.numLbl.TextColor3 = if i == nextIndex then BONE else hardware.quiet
			if v then
				hardware.mark(chip.frame, v, getToneColor(v), 37, UDim2.new(0.5, 8, 0.2, 0), UDim2.new(0, 48, 0.28, 0))
				local col = getToneColor(v)
				chip.frame.BackgroundColor3 = PANEL
				chip.stroke.Color = col
				chip.stroke.Thickness = 1
				chip.stroke.Transparency = 0
				chip.numLbl.Text = tostring(i)
				chip.toneLbl.Text = v
				chip.toneLbl.TextColor3 = col
			elseif i == nextIndex then
				chip.frame.BackgroundColor3 = PANEL_HI
				chip.stroke.Color = BONE
				chip.stroke.Thickness = 1
				chip.stroke.Transparency = 0
				chip.numLbl.Text = tostring(i)
				chip.toneLbl.Text = "..."
				chip.toneLbl.TextColor3 = BONE
			else
				chip.frame.BackgroundColor3 = BG
				chip.stroke.Color = STROKE
				chip.stroke.Thickness = 1
				chip.stroke.Transparency = 0
				chip.numLbl.Text = tostring(i)
				chip.toneLbl.Text = "---"
				chip.toneLbl.TextColor3 = MUTED
			end
		end
	end

	local ready = (#enteredSeq == activePatternLen)
	-- The tone keys are the lit ones until the code is full; then TRANSMIT is
	local toneRow = if routeBody then routeBody:FindFirstChild("ToneButtonsRow") else nil
	for _, key in ipairs(if toneRow then toneRow:GetChildren() else {}) do
		if key:IsA("TextButton") then hardware.face(key, if ready then hardware.keySteel else hardware.keyLit) end
	end
	if routeTransmitBtn then
		if ready then
			setButtonText(routeTransmitBtn, "TRANSMIT CODE")
			UiTheme.ApplyButton(routeTransmitBtn, SIGNAL, { strokeColor = SIGNAL, textColor = BG, strokeThickness = 1 })
			hardware.face(routeTransmitBtn, SIGNAL)
			UiTheme.Pop(routeTransmitBtn, 1.03, 0.14)
		else
			setButtonText(routeTransmitBtn, string.format("TRANSMIT (%d/%d)", #enteredSeq, activePatternLen))
			UiTheme.ApplyButton(routeTransmitBtn, nil, { strokeColor = STROKE, textColor = hardware.quiet, strokeThickness = 1 })
			hardware.face(routeTransmitBtn, hardware.dead, true)
		end
		local hint = routeTransmitBtn:FindFirstChild("InputBadgeHost")
		if hint then hardware.dimHint(hint, not ready) end
	end
end

-- One lamp per band, hit or pulse: lit = locked, bone = the one in progress, dark = still to come.
local function rebuildProgressLamps(row: Frame?, currentIdx: number, totalCount: number)
	if not row then return end
	for _, c in ipairs(row:GetChildren()) do
		if c:IsA("GuiObject") then c:Destroy() end
	end
	for i = 1, math.max(1, totalCount) do
		local lamp = makeLamp(row, "ProgLamp_" .. tostring(i), 14, UDim2.new(), 36)
		lamp.body.LayoutOrder = i
		setLamp(lamp, if i < currentIdx then SIGNAL elseif i == currentIdx then BONE else nil)
	end
end

local function submitChannelChoice(chIndex: number)
	if not isOpen or tutorialOpen or activeKind ~= "Act2Filter" or not ObjectiveChallengeRemote then return end
	AudioController.PlayUiClick(1.1)
	ObjectiveChallengeRemote:FireServer({
		action = "Submit",
		attemptId = activeAttemptId,
		channel = chIndex,
	})
end

local function submitHandshakeDecision(decision: "Accept" | "Reject")
	if not isOpen or tutorialOpen or activeKind ~= "Act2Handshake" or not ObjectiveChallengeRemote then return end
	AudioController.PlayUiClick(if decision == "Accept" then 1.15 else 0.9)
	ObjectiveChallengeRemote:FireServer({
		action = "Submit",
		attemptId = activeAttemptId,
		decision = decision,
	})
end

local function submitActiveChallenge()
	if not isOpen or tutorialOpen or not ObjectiveChallengeRemote then return end
	if activeKind == "Act1Tune" then
		AudioController.PlayUiClick(1.1)
		ObjectiveChallengeRemote:FireServer({
			action = "Submit",
			attemptId = activeAttemptId,
			freq = playerFreq,
			phase = playerPhase,
		})
	elseif activeKind == "Act2Pattern" then
		AudioController.PlayUiClick(1.0)
		ChallengeController.Close(false)
	elseif activeKind == "Act2Route" then
		if #enteredSeq ~= activePatternLen then
			showResultLine(string.format("ENTER ALL %d TONES FIRST", activePatternLen), false, 2.0)
			return
		end
		AudioController.PlayUiClick(1.15)
		ObjectiveChallengeRemote:FireServer({
			action = "Submit",
			attemptId = activeAttemptId,
			sequence = enteredSeq,
		})
	elseif activeKind == "Act3Phase" then
		AudioController.PlayUiClick(1.15)
		machine.strikePos = needlePos
		ObjectiveChallengeRemote:FireServer({
			action = "Submit",
			attemptId = activeAttemptId,
			needleValue = needlePos,
		})
	end
end

local function startAnimLoop()
	stopAnimLoop()
	local t = 0
	renderConn = RunService.RenderStepped:Connect(function(dt: number)
		if not isOpen then
			stopAnimLoop()
			return
		end
		t += dt
		local now = os.clock()

		if echoWarnLbl then
			local noise = tonumber(localPlayer:GetAttribute("Noise")) or 0
			local stock = tonumber(localPlayer:GetAttribute("LureStock")) or 0
			local isDanger = liveEchoDist <= Config.EchoDangerRadius
			-- Red marks only the reading that is a threat right now; the others keep their normal colour
			local red = DANGER_TEXT:ToHex()
			local echo = if isDanger
				then string.format('<font color="#%s">\u{25B2} ECHO NEAR %dm</font>', red, math.floor(liveEchoDist))
				else string.format("ECHO %dm", math.min(99, math.floor(liveEchoDist)))
			local loud = string.format("NOISE %ddB", noise)
			if noise >= Config.EchoHighNoiseChaseThreshold then
				loud = string.format('<font color="#%s">\u{25B2} %s</font>', red, loud) -- the sign reads without the red
			end
			-- One reading per row in the narrow phone column, one line on the wide card
			local gap = if cardCompact then "\n" else "    "
			echoWarnLbl.Text = echo .. gap .. loud .. gap .. string.format("LURES %d", stock)
		end

		if activeExpiresAt > 0 and activeWindowSec > 0 and not tutorialOpen
			and now > activeExpiresAt + 0.3 and activeAttemptId > 0 and expiryHandledFor ~= activeAttemptId then
			expiryHandledFor = activeAttemptId
			local expiredId = activeAttemptId
			showResultLine("SIGNAL WINDOW EXPIRED", false)
			task.delay(1.3, function()
				if isOpen and activeAttemptId == expiredId then
					ChallengeController.Close(true)
				end
			end)
		end

		if timerTrack and timerBarFill then
			if activeExpiresAt > 0 and activeWindowSec > 0 then
				timerTrack.Visible = true
				if not tutorialOpen then
					local rem = math.clamp((activeExpiresAt - now) / activeWindowSec, 0, 1)
					timerBarFill.Size = UDim2.fromScale(rem, 1)
					timerBarFill.BackgroundColor3 = if rem < 0.25 then DANGER else SIGNAL
				else
					timerBarFill.Size = UDim2.fromScale(1, 1)
					timerBarFill.BackgroundColor3 = SIGNAL
				end
			else
				timerTrack.Visible = false
			end
		end

		if activeKind == "Act1Tune" then
			updateWaveforms(t, dt)
		elseif activeKind == "Act3Phase" and phaseNeedle then
			if not tutorialOpen then
				needlePos += needleDir * phaseNeedleSpeed * dt
				if needlePos >= 98 then
					needlePos = 98
					needleDir = -1
				elseif needlePos <= 2 then
					needlePos = 2
					needleDir = 1
				end
			end
			setDialNeedle(phaseNeedle, SWEEP_DIAL, needlePos / 100, 0, SWEEP_DIAL.r + 11)
			local inBand = math.abs(needlePos - phaseZoneCenter) <= phaseZoneTol
			phaseNeedle.Color3 = if inBand then SIGNAL else BONE
			if phaseTrackStroke then
				phaseTrackStroke.Color = if inBand then SIGNAL else BG
			end
			if phaseLiveLbl then
				phaseLiveLbl.Text = string.format(if inBand then "HIT %d / %d\nIN ZONE" else "HIT %d / %d", phaseHitIndex, phaseHitsRequired)
				phaseLiveLbl.TextColor3 = if inBand then SIGNAL else BONE
			end
			if phaseAlignBtn and lastPhaseInBand ~= inBand then
				lastPhaseInBand = inBand
				setButtonText(phaseAlignBtn, string.format("LOCK HIT %d/%d", phaseHitIndex, phaseHitsRequired))
				UiTheme.ApplyButton(phaseAlignBtn, SIGNAL, { strokeColor = SIGNAL, textColor = BG, strokeThickness = 1 })
				hardware.face(phaseAlignBtn, if inBand then SIGNAL else hardware.keyMain) -- live at any moment: only the timing decides
			end
		end
	end)
end

refreshInputModeUI = function(mode: UiTheme.InputMode)
	currentInputMode = mode
	for _, entry in ipairs(buttonBadges) do
		if entry.badgeHost.Parent then
			populateInputBadge(entry, mode)
		end
	end
end

local function buildChallengeGui(): ScreenGui
	local pg = localPlayer:WaitForChild("PlayerGui")
	local existing = pg:FindFirstChild("ChallengeGui")
	if existing and existing:IsA("ScreenGui") then
		existing:Destroy()
	end
	table.clear(buttonBadges)
	table.clear(machine.freqKeys)
	table.clear(machine.phaseKeys)

	local sg = Instance.new("ScreenGui")
	sg.Name = "ChallengeGui"
	sg.Enabled = false
	sg.DisplayOrder = 32
	sg.ResetOnSpawn = false
	sg.IgnoreGuiInset = false
	sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	sg.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	sg.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	sg.Parent = pg

	local dimmer = Instance.new("Frame")
	dimmer.Name = "Dimmer"
	-- Oversized so it also covers the top bar area outside the safe insets
	dimmer.Position = UDim2.fromOffset(-200, -200)
	dimmer.Size = UDim2.new(1, 400, 1, 400)
	dimmer.BackgroundColor3 = BG
	dimmer.BackgroundTransparency = 0.38
	dimmer.BorderSizePixel = 0
	dimmer.Active = true
	dimmer.ZIndex = 30
	dimmer.Parent = sg

	-- Base Layer: Damaged Facility Terminal Card (748x464 on 1280x720 and up; applyCardLayout switches short
	-- landscape screens such as phones to a compact two-column card)
	local card = Instance.new("Frame")
	card.Name = "ChallengeCard"
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.fromScale(0.5, 0.5)
	card.Size = UDim2.fromOffset(748, 464)
	card.ZIndex = 32
	card.Parent = sg
	UiTheme.ApplyPanel(card, {
		cornerRadius = 2,
		strokeColor = STROKE,
		strokeThickness = 1,
		transparency = 0.08,
	})
	rootCard = card

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 18)
	pad.PaddingRight = UDim.new(0, 18)
	pad.PaddingTop = UDim.new(0, 14)
	pad.PaddingBottom = UDim.new(0, 14)
	pad.Parent = card

	-- Chassis wear: scratches and four slotted screws make this the front of a bolted unit instead of a
	-- floating web card. Both sit in the margins, under every control.
	local wear = Instance.new("ImageLabel")
	wear.Name = "ChassisWear"
	wear.Position = UDim2.fromOffset(-18, -14)
	wear.Size = UDim2.new(1, 36, 1, 28)
	wear.BackgroundTransparency = 1
	wear.Image = UiTheme.Textures.Scratches
	wear.ImageColor3 = BONE
	wear.ImageTransparency = 0.8
	wear.ScaleType = Enum.ScaleType.Crop
	wear.Active = false
	wear.Interactable = false
	wear.ZIndex = 32
	wear.Parent = card
	for i, spec in ipairs({
		{ x = 0, y = 0, dx = -13, dy = -9, rot = 24 },
		{ x = 1, y = 0, dx = 13, dy = -9, rot = -52 },
		{ x = 0, y = 1, dx = -13, dy = 9, rot = 71 },
		{ x = 1, y = 1, dx = 13, dy = 9, rot = 8 },
	}) do
		local screw = Instance.new("Frame")
		screw.Name = "Screw_" .. i
		screw.AnchorPoint = Vector2.new(0.5, 0.5)
		screw.Position = UDim2.new(spec.x, spec.dx, spec.y, spec.dy)
		screw.Size = UDim2.fromOffset(9, 9)
		screw.Rotation = spec.rot
		screw.BackgroundColor3 = STROKE
		screw.BorderSizePixel = 0
		screw.ZIndex = 33
		screw.Parent = card
		addCorner(screw, 5)
		local slot = Instance.new("Frame")
		slot.Name = "Slot"
		slot.AnchorPoint = Vector2.new(0.5, 0.5)
		slot.Position = UDim2.fromScale(0.5, 0.5)
		slot.Size = UDim2.new(1, 0, 0, 1)
		slot.BackgroundColor3 = BG
		slot.BorderSizePixel = 0
		slot.ZIndex = 34
		slot.Parent = screw
	end

	-- Header: title and echo / noise / lures readings on one line
	local topRow = Instance.new("Frame")
	topRow.Name = "TopHeaderRow"
	topRow.Size = UDim2.new(1, 0, 0, 28)
	topRow.BackgroundTransparency = 1
	topRow.ZIndex = 33
	topRow.Parent = card

	local hdr = Instance.new("TextLabel")
	hdr.Name = "HeaderTitle"
	hdr.Position = UDim2.fromOffset(0, 0)
	hdr.Size = UDim2.new(1, -392, 1, 0)
	hdr.BackgroundTransparency = 1
	hdr.Text = "ACOUSTIC TUNER"
	hdr.TextXAlignment = Enum.TextXAlignment.Left
	hdr.TextYAlignment = Enum.TextYAlignment.Center
	hdr.ZIndex = 34
	UiTheme.ApplyHeader(hdr, 20, BONE)
	applyShrinkTruncate(hdr, 14, 20)
	hdr.Parent = topRow
	headerTitle = hdr

	local sStrip = Instance.new("Frame")
	sStrip.Name = "SafetyStrip"
	-- Below the panel's own keys: the work is read, adjust, commit, and these three are the way out of it
	sStrip.Position = UDim2.new(0, 0, 1, -44)
	sStrip.Size = UDim2.new(1, 0, 0, 44)
	sStrip.BackgroundTransparency = 1
	sStrip.ZIndex = 33
	sStrip.Parent = card

	local helpBtn = makeTerminalButton(
		sStrip,
		"Btn_Help",
		"HELP",
		"secondary",
		UDim2.fromOffset(130, 44),
		UDim2.fromOffset(0, 0),
		17
	)
	helpBtn.Activated:Connect(function()
		AudioController.PlayUiClick(1.05)
		if tutorialOpen then
			dismissTutorial(true)
		else
			showTutorialForKind(activeKind, true)
		end
	end)

	local abortBtn = makeTerminalButton(
		sStrip,
		"Btn_Abort",
		"ABORT",
		"danger",
		-- Set apart from THROW LURE: one costs a lure, the other the whole attempt
		UDim2.fromOffset(204, 44),
		UDim2.new(1, -204, 0, 0),
		17
	)
	-- Escape closes the panel too, but Roblox opens its own menu on it, so it is not the key to show
	attachButtonKeyBadge(abortBtn, Enum.KeyCode.Backspace, Enum.KeyCode.ButtonB, 58, true, false, true)
	abortBtn.Activated:Connect(function()
		AudioController.PlayUiClick(0.9)
		ChallengeController.Close(true)
	end)

	local warnLbl = Instance.new("TextLabel")
	warnLbl.Name = "EchoStatus"
	warnLbl.Position = UDim2.new(1, -384, 0, 0)
	warnLbl.Size = UDim2.new(0, 384, 1, 0)
	warnLbl.BackgroundTransparency = 1
	warnLbl.RichText = true
	warnLbl.Text = "ECHO 99m    NOISE 0dB    LURES 0"
	warnLbl.TextXAlignment = Enum.TextXAlignment.Right
	warnLbl.TextYAlignment = Enum.TextYAlignment.Center
	warnLbl.ZIndex = 35
	UiTheme.ApplyMono(warnLbl, 15, BONE)
	applyShrinkTruncate(warnLbl, 12, 15)
	warnLbl.Parent = topRow
	echoWarnLbl = warnLbl

	local lureBtn = makeTerminalButton(
		sStrip,
		"Btn_QuickLure",
		"THROW LURE",
		"secondary",
		UDim2.fromOffset(200, 44),
		UDim2.fromOffset(140, 0),
		17
	)
	attachButtonKeyBadge(lureBtn, Enum.KeyCode.G, Enum.KeyCode.ButtonY, 34, true, false)
	lureBtn.Activated:Connect(function()
		if onThrowLureCb then onThrowLureCb() end
	end)

	-- Flat 3px Signal Window Timer Hairline (no rounded corners, no gradient)
	local tBg = Instance.new("Frame")
	tBg.Name = "TimerTrack"
	tBg.Position = UDim2.fromOffset(0, 35)
	tBg.Size = UDim2.new(1, 0, 0, 3)
	tBg.BackgroundColor3 = BG
	tBg.BorderSizePixel = 0
	tBg.ClipsDescendants = true
	tBg.ZIndex = 33
	tBg.Parent = card
	makeStroke(tBg, STROKE, 1, 0)
	timerTrack = tBg

	local tFill = Instance.new("Frame")
	tFill.Name = "TimerFill"
	tFill.Size = UDim2.fromScale(1, 1)
	tFill.BackgroundColor3 = SIGNAL
	tFill.BorderSizePixel = 0
	tFill.ZIndex = 34
	tFill.Parent = tBg
	timerBarFill = tFill

	-- ONE Goal / Result Line (preserves GoalHeaderBar / GoalText names, no duplicate StatusBanner)
	local goalBar = Instance.new("Frame")
	goalBar.Name = "GoalHeaderBar"
	goalBar.Position = UDim2.fromOffset(0, 43)
	goalBar.Size = UDim2.new(1, 0, 0, 28)
	goalBar.BackgroundTransparency = 1
	goalBar.ZIndex = 33
	goalBar.Parent = card

	local gLbl = Instance.new("TextLabel")
	gLbl.Name = "GoalText"
	gLbl.Position = UDim2.fromOffset(22, 0)
	gLbl.Size = UDim2.new(1, -22, 1, 0)
	gLbl.BackgroundTransparency = 1
	gLbl.Text = "Match the target signal."
	gLbl.TextXAlignment = Enum.TextXAlignment.Left
	gLbl.TextYAlignment = Enum.TextYAlignment.Center
	gLbl.ZIndex = 35
	UiTheme.ApplyBody(gLbl, 16, BONE)
	applyShrinkTruncate(gLbl, 12, 16)
	gLbl.Parent = goalBar
	goalHeaderLbl = gLbl
	machine.resultLamp = makeLamp(goalBar, "ResultLamp", 12, UDim2.fromOffset(1, 8), 35)

	-- Inner body region: 712 x 308 (436, less 78 above and the 50 of the unit keys below)
	local BODY_Y = 78

	-- === BODY 1: ACT 1 FREQUENCY TUNING ===
	local tb = Instance.new("Frame")
	tb.Name = "Act1TuneBody"
	tb.Position = UDim2.fromOffset(0, BODY_Y)
	tb.Size = UDim2.new(1, 0, 1, -BODY_Y - 50)
	tb.BackgroundTransparency = 1
	tb.Visible = false
	tb.ZIndex = 33
	tb.Parent = card
	tuneBody = tb

	-- The wave is seen through a tube set in a steel bezel. The bezel's top edge carries the lamps and the legend.
	local bezel = Instance.new("Frame")
	bezel.Name = "Oscilloscope"
	bezel.Size = UDim2.new(1, -170, 0, 152)
	bezel.ZIndex = 34
	bezel.Parent = tb
	hardware.steel(bezel, 6)
	for i, spec in ipairs({ { 0, 9, 0, 12, 24 }, { 1, -9, 0, 12, 118 }, { 0, 9, 1, -9, 71 }, { 1, -9, 1, -9, 8 } }) do
		hardware.screw(bezel, "BezelScrew_" .. i, UDim2.new(spec[1], spec[2], spec[3], spec[4]), spec[5], 35)
	end
	local scope, scopeRim = hardware.tube(bezel, "Tube", UDim2.fromOffset(18, 24), UDim2.new(1, -36, 1, -33))
	scopeStroke = scopeRim

	-- Graticule: the printed divisions of a scope tube. They let the eye compare wave spacing (frequency)
	-- and offset (phase), which is the whole task.
	for i = 1, 7 do
		local v = Instance.new("Frame")
		v.Name = "DivV"
		v.Position = UDim2.fromScale(i / 8, 0.04)
		v.Size = UDim2.new(0, 1, 0.92, 0)
		v.BackgroundColor3 = STROKE
		v.BackgroundTransparency = if i == 4 then 0.35 else 0.65
		v.BorderSizePixel = 0
		v.ZIndex = 34
		v.Parent = scope
	end
	for _, y in ipairs({ TRACE_MID - TRACE_AMP, TRACE_MID, TRACE_MID + TRACE_AMP }) do
		local hLine = Instance.new("Frame")
		hLine.Name = "DivH"
		hLine.Position = UDim2.fromScale(0, y)
		hLine.Size = UDim2.new(1, 0, 0, 1)
		hLine.BackgroundColor3 = STROKE
		hLine.BackgroundTransparency = if y == TRACE_MID then 0.35 else 0.65
		hLine.BorderSizePixel = 0
		hLine.ZIndex = 34
		hLine.Parent = scope
	end

	machine.trace = {
		tol = makePath(scope, "TraceTolerance", 16, SIGNAL:Lerp(BG, 0.82), 35),
		target = makePath(scope, "TraceTarget", 2, SIGNAL, 36),
		player = makePath(scope, "TracePlayer", 3, BONE, 37),
	}

	local legend = Instance.new("TextLabel")
	legend.Name = "Legend"
	legend.Position = UDim2.new(1, -180, 0, 2)
	legend.Size = UDim2.fromOffset(160, 20)
	legend.BackgroundTransparency = 1
	legend.RichText = true
	legend.Text = '<font color="#8CCFD2">TARGET</font>   <font color="#D8D3C8">YOURS</font>'
	legend.TextXAlignment = Enum.TextXAlignment.Right
	legend.ZIndex = 38
	UiTheme.ApplyMono(legend, 16, BONE)
	legend.Parent = bezel
	machine.legend = legend

	local bandLamps = Instance.new("Frame")
	bandLamps.Name = "BandLamps"
	bandLamps.Position = UDim2.fromOffset(22, 5)
	bandLamps.Size = UDim2.fromOffset(80, 14)
	bandLamps.BackgroundTransparency = 1
	bandLamps.ZIndex = 38
	bandLamps.Parent = bezel
	local bandLampsLay = Instance.new("UIListLayout")
	bandLampsLay.FillDirection = Enum.FillDirection.Horizontal
	bandLampsLay.Padding = UDim.new(0, 6)
	bandLampsLay.SortOrder = Enum.SortOrder.LayoutOrder
	bandLampsLay.Parent = bandLamps
	machine.bandLamps = bandLamps

	-- Match meter: the noise meter's sister instrument, bolted on beside the scope. The teal end of the scale is
	-- where both axes are in tolerance and the band can be locked.
	local dial = Instance.new("Frame")
	dial.Name = "MatchDial"
	dial.AnchorPoint = Vector2.new(1, 0)
	dial.Position = UDim2.fromScale(1, 0)
	dial.Size = UDim2.fromOffset(160, 152)
	dial.ZIndex = 34
	dial.Parent = tb
	hardware.steel(dial, 6)
	local paper = Instance.new("Frame")
	paper.Name = "Paper"
	paper.Position = UDim2.fromOffset(8, 8)
	paper.Size = UDim2.new(1, -16, 0, 104)
	paper.BackgroundColor3 = PAPER:Lerp(BG, 0.12)
	paper.BorderSizePixel = 0
	paper.ClipsDescendants = true
	paper.ZIndex = 35
	paper.Parent = dial
	addCorner(paper, 5)
	makeStroke(paper, BG, 2, 0)
	local stain = Instance.new("ImageLabel")
	stain.Name = "Stain"
	stain.Size = UDim2.fromScale(1, 1)
	stain.BackgroundTransparency = 1
	stain.Image = UiTheme.Textures.GrungePanel
	stain.ImageColor3 = INK
	stain.ImageTransparency = 0.8
	stain.ScaleType = Enum.ScaleType.Crop
	stain.ZIndex = 35
	stain.Parent = paper
	addCorner(stain, 5)
	-- The scale keeps its proportions; the paper round it may be any width
	local face = Instance.new("Frame")
	face.Name = "Face"
	face.AnchorPoint = Vector2.new(0.5, 0.5)
	face.Position = UDim2.fromScale(0.5, 0.5)
	face.Size = UDim2.fromOffset(140, 113)
	face.BackgroundTransparency = 1
	face.ZIndex = 36
	face.Parent = paper
	local inkCol = INK:Lerp(BG, 0.5)
	setDialArc(makePath(face, "Arc", 2, inkCol, 36), MATCH_DIAL, 0, MATCH_LOCK_FROM - 0.01, MATCH_DIAL.r)
	local halo = makePath(face, "LockZoneHalo", 21, SIGNAL:Lerp(PAPER, 0.35), 35)
	halo.Visible = false
	setDialArc(halo, MATCH_DIAL, MATCH_LOCK_FROM - 0.02, 1.02, MATCH_DIAL.r)
	setDialArc(makePath(face, "LockZoneEdge", 13, inkCol, 36), MATCH_DIAL, MATCH_LOCK_FROM - 0.01, 1.01, MATCH_DIAL.r)
	local zone = makePath(face, "LockZone", 9, SIGNAL, 37)
	setDialArc(zone, MATCH_DIAL, MATCH_LOCK_FROM + 0.01, 0.99, MATCH_DIAL.r)
	for i = 0, 10 do
		dialTick(face, MATCH_DIAL, i / 10, MATCH_DIAL.r - 11, if i % 5 == 0 then 3 else 2, if i % 5 == 0 then 11 else 7, inkCol, 36)
	end
	machine.matchShadow = makePath(face, "NeedleShadow", 3, PAPER:Lerp(BG, 0.45), 38)
	machine.matchNeedle = makePath(face, "Needle", 3, BG, 39)
	for i, x in ipairs({ 0, 1 }) do
		hardware.screw(paper, "PaperScrew_" .. i, UDim2.new(x, if x == 0 then 12 else -12, 1, -12), if x == 0 then 35 else 100, 37)
	end
	hardware.glass(paper, 5, 0.16, 41)

	local matchLbl = Instance.new("TextLabel")
	matchLbl.Name = "MatchValue"
	matchLbl.AnchorPoint = Vector2.new(0.5, 0)
	matchLbl.Position = UDim2.new(0.5, 0, 0, 119)
	matchLbl.Size = UDim2.new(1, -16, 0, 24)
	matchLbl.BackgroundTransparency = 1
	matchLbl.Text = "MATCH 0%"
	matchLbl.TextWrapped = true
	matchLbl.ZIndex = 40
	UiTheme.ApplyHeader(matchLbl, 20, BONE)
	matchLbl.Parent = dial
	machine.matchLbl = matchLbl
	machine.lit = { zone = zone, halo = halo, lamp = makeLamp(dial, "MatchLamp", 14, UDim2.fromOffset(12, 124), 40) }

	-- Machined trays under the two key groups. Shading only: another outline here would read as another button.
	for i = 0, 1 do
		local tray = Instance.new("Frame")
		tray.Name = "Tray_" .. (i + 1)
		tray.Position = UDim2.new(i * 0.5, if i == 0 then -6 else 4, 0, 157)
		tray.Size = UDim2.new(0.5, 2, 0, 94)
		tray.BackgroundColor3 = BG
		tray.BackgroundTransparency = 0.45
		tray.BorderSizePixel = 0
		tray.ZIndex = 33
		tray.Parent = tb
		addCorner(tray, 4)
	end

	-- Each axis is one group: value and state on top, its scale, then its keys. FREQ is the left half, PHASE
	-- the right half.
	local function axisState(host: Frame, axis: string): (Lamp, TextLabel)
		local lamp = makeLamp(host, axis .. "Lamp", 14, UDim2.new(1, -110, 0, 4), 36)
		local lbl = Instance.new("TextLabel")
		lbl.Name = axis .. "State"
		lbl.Position = UDim2.new(1, -90, 0, 0)
		lbl.Size = UDim2.fromOffset(90, 21)
		lbl.BackgroundColor3 = BONE
		lbl.BorderSizePixel = 0
		lbl.Text = ""
		lbl.TextXAlignment = Enum.TextXAlignment.Center
		lbl.ZIndex = 36
		UiTheme.ApplyMono(lbl, 16, BG)
		addCorner(lbl, 3)
		lbl.Parent = host
		return lamp, lbl
	end

	-- Frequency Controls Row (44px touch-safe buttons, A / D keycaps on -0.2 / +0.2)
	local fRow = Instance.new("Frame")
	fRow.Name = "FreqRow"
	fRow.Position = UDim2.new(0, 0, 0, 162)
	fRow.Size = UDim2.new(0.5, -10, 0, 84)
	fRow.BackgroundTransparency = 1
	fRow.ZIndex = 34
	fRow.Parent = tb

	local fReadout = Instance.new("Frame")
	fReadout.Name = "Readout"
	fReadout.Size = UDim2.new(1, 0, 0, 36)
	fReadout.BackgroundTransparency = 1
	fReadout.ZIndex = 34
	fReadout.Parent = fRow
	machine.freqPointer = makeDetentScale(fReadout, 16)

	local fLbl = Instance.new("TextLabel")
	fLbl.Size = UDim2.new(1, -114, 0, 21)
	fLbl.BackgroundTransparency = 1
	fLbl.Text = "FREQ 2.0 / 4.5 Hz"
	fLbl.TextXAlignment = Enum.TextXAlignment.Left
	fLbl.ZIndex = 35
	UiTheme.ApplyMono(fLbl, 18, BONE)
	applyShrinkTruncate(fLbl, 12, 18)
	fLbl.Parent = fReadout
	machine.freqLamp, machine.freqLbl = axisState(fReadout, "Freq")
	freqValLbl = fLbl

	local fBtns = Instance.new("Frame")
	fBtns.Name = "FreqButtons"
	fBtns.AnchorPoint = Vector2.new(1, 0)
	fBtns.Position = UDim2.new(1, 0, 0, 40)
	fBtns.Size = UDim2.new(1, 0, 1, -40)
	fBtns.BackgroundTransparency = 1
	fBtns.ZIndex = 34
	fBtns.Parent = fRow
	local fBtnsLay = Instance.new("UIListLayout")
	fBtnsLay.FillDirection = Enum.FillDirection.Horizontal
	fBtnsLay.HorizontalAlignment = Enum.HorizontalAlignment.Right
	fBtnsLay.VerticalAlignment = Enum.VerticalAlignment.Center
	fBtnsLay.Padding = UDim.new(0, 5)
	fBtnsLay.SortOrder = Enum.SortOrder.LayoutOrder
	fBtnsLay.Parent = fBtns

	local freqSpecs = {
		{ name = "Btn_FreqDownBig", text = "-1.0", delta = -1.0, w = 62, kb = nil, gp = nil },
		{ name = "Btn_FreqDown", text = "-0.2", delta = -0.2, w = 103, kb = Enum.KeyCode.A, gp = Enum.KeyCode.DPadLeft },
		{ name = "Btn_FreqUp", text = "+0.2", delta = 0.2, w = 103, kb = Enum.KeyCode.D, gp = Enum.KeyCode.DPadRight },
		{ name = "Btn_FreqUpBig", text = "+1.0", delta = 1.0, w = 62, kb = nil, gp = nil },
	}
	for idx, sp in ipairs(freqSpecs) do
		local btn = makeTerminalButton(fBtns, sp.name, sp.text, "secondary", UDim2.fromOffset(sp.w, 44), nil, 18)
		btn.LayoutOrder = idx
		local l = btn:FindFirstChild("Label")
		if l and l:IsA("TextLabel") then
			l.FontFace = UiTheme.FontFaces.Mono
		end
		if sp.kb then
			attachButtonKeyBadge(btn, sp.kb, sp.gp, 26, false, false)
		end
		machine.freqKeys[btn] = sp.delta
		btn.Activated:Connect(function() stepFreq(sp.delta) end)
	end

	-- Phase Controls Row (44px touch-safe buttons, S / W keycaps on -10 / +10)
	local pRow = Instance.new("Frame")
	pRow.Name = "PhaseRow"
	pRow.Position = UDim2.new(0.5, 10, 0, 162)
	pRow.Size = UDim2.new(0.5, -10, 0, 84)
	pRow.BackgroundTransparency = 1
	pRow.ZIndex = 34
	pRow.Parent = tb

	local pReadout = Instance.new("Frame")
	pReadout.Name = "Readout"
	pReadout.Size = UDim2.new(1, 0, 0, 36)
	pReadout.BackgroundTransparency = 1
	pReadout.ZIndex = 34
	pReadout.Parent = pRow
	machine.phasePointer = makeDetentScale(pReadout, 12)

	local pLbl = Instance.new("TextLabel")
	pLbl.Size = UDim2.new(1, -114, 0, 21)
	pLbl.BackgroundTransparency = 1
	pLbl.Text = "PHASE 060 deg"
	pLbl.TextXAlignment = Enum.TextXAlignment.Left
	pLbl.ZIndex = 35
	UiTheme.ApplyMono(pLbl, 18, BONE)
	applyShrinkTruncate(pLbl, 12, 18)
	pLbl.Parent = pReadout
	machine.phaseLamp, machine.phaseLbl = axisState(pReadout, "Phase")
	phaseValLbl = pLbl

	local pBtns = Instance.new("Frame")
	pBtns.Name = "PhaseButtons"
	pBtns.AnchorPoint = Vector2.new(1, 0)
	pBtns.Position = UDim2.new(1, 0, 0, 40)
	pBtns.Size = UDim2.new(1, 0, 1, -40)
	pBtns.BackgroundTransparency = 1
	pBtns.ZIndex = 34
	pBtns.Parent = pRow
	local pBtnsLay = Instance.new("UIListLayout")
	pBtnsLay.FillDirection = Enum.FillDirection.Horizontal
	pBtnsLay.HorizontalAlignment = Enum.HorizontalAlignment.Right
	pBtnsLay.VerticalAlignment = Enum.VerticalAlignment.Center
	pBtnsLay.Padding = UDim.new(0, 5)
	pBtnsLay.SortOrder = Enum.SortOrder.LayoutOrder
	pBtnsLay.Parent = pBtns

	local phaseSpecs = {
		{ name = "Btn_PhaseDownBig", text = "-45", delta = -45, w = 62, kb = nil, gp = nil },
		{ name = "Btn_PhaseDown", text = "-10", delta = -10, w = 103, kb = Enum.KeyCode.S, gp = Enum.KeyCode.DPadDown },
		{ name = "Btn_PhaseUp", text = "+10", delta = 10, w = 103, kb = Enum.KeyCode.W, gp = Enum.KeyCode.DPadUp },
		{ name = "Btn_PhaseUpBig", text = "+45", delta = 45, w = 62, kb = nil, gp = nil },
	}
	for idx, sp in ipairs(phaseSpecs) do
		local btn = makeTerminalButton(pBtns, sp.name, sp.text, "secondary", UDim2.fromOffset(sp.w, 44), nil, 18)
		btn.LayoutOrder = idx
		local l = btn:FindFirstChild("Label")
		if l and l:IsA("TextLabel") then
			l.FontFace = UiTheme.FontFaces.Mono
		end
		if sp.kb then
			attachButtonKeyBadge(btn, sp.kb, sp.gp, 26, false, false)
		end
		machine.phaseKeys[btn] = sp.delta
		btn.Activated:Connect(function() stepPhase(sp.delta) end)
	end

	local lockBtn = makeTerminalButton(tb, "Btn_LockFrequency", "LOCK BAND", "secondary", UDim2.new(1, 0, 0, 48), UDim2.new(0, 0, 1, -52), 19)
	local lockKey = attachButtonKeyBadge(lockBtn, Enum.KeyCode.Space, Enum.KeyCode.ButtonA, 66, true, false)
	-- The key hint is as quiet as the bar until the band can be locked. Hints are rebuilt when the input changes.
	machine.dimLockKey = function()
		hardware.dimHint(lockKey, lastTuneBothLocked ~= true)
	end
	lockKey.ChildAdded:Connect(function() task.defer(machine.dimLockKey) end)
	lockBtn.Activated:Connect(submitActiveChallenge)
	tuneLockBtn = lockBtn

	-- === BODY 2F: ACT 2 PANEL A MIMIC FILTER ===
	local fltB = Instance.new("Frame")
	fltB.Name = "Act2FilterBody"
	fltB.Position = UDim2.fromOffset(0, BODY_Y)
	fltB.Size = UDim2.new(1, 0, 1, -BODY_Y - 50)
	fltB.BackgroundTransparency = 1
	fltB.Visible = false
	fltB.ZIndex = 33
	fltB.Parent = card
	filterBody = fltB

	table.clear(filterChannels)
	for chIdx = 1, 2 do
		-- Each channel is one receiver: its reading behind glass, its key on the steel below
		local chCard = hardware.bezel(fltB, "ChannelCard_" .. tostring(chIdx), UDim2.fromOffset(0, (chIdx - 1) * 156), UDim2.new(1, 0, 0, 150))
		local chTube = hardware.tube(chCard, "Tube", UDim2.fromOffset(18, 7), UDim2.new(1, -36, 0, 82))

		local telLbl = Instance.new("TextLabel")
		telLbl.Position = UDim2.fromOffset(12, 5)
		telLbl.Size = UDim2.new(1, -24, 0, 24)
		telLbl.BackgroundTransparency = 1
		telLbl.Text = "CH " .. tostring(chIdx)
		telLbl.TextXAlignment = Enum.TextXAlignment.Left
		telLbl.TextYAlignment = Enum.TextYAlignment.Center
		telLbl.ZIndex = 36
		UiTheme.ApplyMono(telLbl, 17, BONE)
		applyShrinkTruncate(telLbl, 12, 17)
		telLbl.Parent = chTube

		local row = Instance.new("Frame")
		row.Position = UDim2.fromOffset(12, 33)
		row.Size = UDim2.new(1, -24, 0, 44)
		row.BackgroundTransparency = 1
		row.ZIndex = 35
		row.Parent = chTube
		local lay = Instance.new("UIListLayout")
		lay.FillDirection = Enum.FillDirection.Horizontal
		lay.SortOrder = Enum.SortOrder.LayoutOrder
		lay.Padding = UDim.new(0, 6)
		lay.Parent = row

		local selBtn = makeTerminalButton(
			chCard,
			"Btn_SelectCh_" .. tostring(chIdx),
			string.format("SELECT CHANNEL %d", chIdx),
			"primary",
			UDim2.new(1, -36, 0, 44),
			UDim2.fromOffset(18, 94),
			17
		)
		local kbKey = if chIdx == 1 then Enum.KeyCode.One else Enum.KeyCode.Two
		local gpKey = if chIdx == 1 then Enum.KeyCode.DPadLeft else Enum.KeyCode.DPadRight
		attachButtonKeyBadge(selBtn, kbKey, gpKey, 34, true, false)
		selBtn.Activated:Connect(function()
			submitChannelChoice(chIdx)
		end)

		table.insert(filterChannels, {
			card = chCard,
			telemetryLbl = telLbl,
			chipsRow = row,
			selectBtn = selBtn,
		})
	end

	-- === BODY 2A: ACT 2 VERIFIED PATTERN PANEL A READOUT ===
	local patB = Instance.new("Frame")
	patB.Name = "Act2PatternBody"
	patB.Position = UDim2.fromOffset(0, BODY_Y)
	patB.Size = UDim2.new(1, 0, 1, -BODY_Y - 50)
	patB.BackgroundTransparency = 1
	patB.Visible = false
	patB.ZIndex = 33
	patB.Parent = card
	patternBody = patB

	local patChipsRow = Instance.new("Frame")
	patChipsRow.Name = "PatternChipsRow"
	patChipsRow.Position = UDim2.fromOffset(8, 8)
	patChipsRow.Size = UDim2.new(1, -16, 1, -16)
	patChipsRow.BackgroundTransparency = 1
	patChipsRow.ZIndex = 36
	patChipsRow.Parent = hardware.tube(
		hardware.bezel(patB, "CodeBezel", UDim2.new(), UDim2.new(1, 0, 0, 168)),
		"Tube", UDim2.fromOffset(18, 9), UDim2.new(1, -36, 1, -18))
	patternChipsContainer = patChipsRow

	local patChipsLayout = Instance.new("UIListLayout")
	patChipsLayout.FillDirection = Enum.FillDirection.Horizontal
	patChipsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	patChipsLayout.Padding = UDim.new(0, 6)
	patChipsLayout.Parent = patChipsRow

	local replayBtn = makeTerminalButton(
		patB,
		"Btn_ReplayTones",
		"REPLAY TONES",
		"secondary",
		UDim2.fromOffset(220, 44),
		UDim2.new(0.5, -110, 0, 182),
		14
	)
	replayBtn.Activated:Connect(function()
		if cachedPattern and #cachedPattern.tones > 0 and playToneSequence then
			playToneSequence(cachedPattern.tones, true)
		end
	end)

	local gotItBtn = makeTerminalButton(
		patB,
		"Btn_ClosePattern",
		"CONTINUE TO CONSOLE B",
		"primary",
		UDim2.new(1, 0, 0, 48),
		UDim2.new(0, 0, 1, -48),
		16
	)
	attachButtonKeyBadge(gotItBtn, Enum.KeyCode.Space, Enum.KeyCode.ButtonA, 66, true, false)
	gotItBtn.Activated:Connect(function()
		AudioController.PlayUiClick(1.0)
		ChallengeController.Close(false)
	end)

	-- === BODY 2B: ACT 2 ROUTING CONSOLE B KEYPAD ===
	local rtB = Instance.new("Frame")
	rtB.Name = "Act2RouteBody"
	rtB.Position = UDim2.fromOffset(0, BODY_Y)
	rtB.Size = UDim2.new(1, 0, 1, -BODY_Y - 50)
	rtB.BackgroundTransparency = 1
	rtB.Visible = false
	rtB.ZIndex = 33
	rtB.Parent = card
	routeBody = rtB

	local cacheBar = Instance.new("Frame")
	cacheBar.Name = "CacheReminderBar"
	cacheBar.Position = UDim2.fromOffset(0, 0)
	cacheBar.Size = UDim2.new(1, 0, 0, 44)
	cacheBar.ZIndex = 34
	cacheBar.Parent = rtB
	UiTheme.ApplyPanel(cacheBar, {
		bg = hardware.dead,
		cornerRadius = 4,
		strokeColor = Color3.new(0, 0, 0),
		strokeThickness = 2,
		transparency = 0,
	})

	local cacheLbl = Instance.new("TextLabel")
	cacheLbl.Position = UDim2.fromOffset(10, 0)
	cacheLbl.Size = UDim2.new(0.36, 0, 1, 0)
	cacheLbl.BackgroundTransparency = 1
	cacheLbl.Text = "PINNED:"
	cacheLbl.TextXAlignment = Enum.TextXAlignment.Left
	cacheLbl.TextYAlignment = Enum.TextYAlignment.Center
	cacheLbl.ZIndex = 36
	UiTheme.ApplyMono(cacheLbl, 15, MUTED)
	applyShrinkTruncate(cacheLbl, 12, 15)
	cacheLbl.Parent = cacheBar
	routeCacheHintLbl = cacheLbl

	local remRow = Instance.new("Frame")
	remRow.AnchorPoint = Vector2.new(1, 0.5)
	remRow.Position = UDim2.new(1, -10, 0.5, 0)
	remRow.Size = UDim2.new(0.64, 0, 0, 38)
	remRow.BackgroundTransparency = 1
	remRow.ZIndex = 36
	remRow.Parent = cacheBar
	routeCacheChipsRow = remRow

	local remLayout = Instance.new("UIListLayout")
	remLayout.FillDirection = Enum.FillDirection.Horizontal
	remLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	remLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	remLayout.Padding = UDim.new(0, 5)
	remLayout.SortOrder = Enum.SortOrder.LayoutOrder
	remLayout.Parent = remRow

	local slotsRow = Instance.new("Frame")
	slotsRow.Name = "EnteredChipsRow"
	slotsRow.Position = UDim2.fromOffset(6, 6)
	slotsRow.Size = UDim2.new(1, -12, 1, -12)
	slotsRow.BackgroundTransparency = 1
	slotsRow.ZIndex = 36
	slotsRow.Parent = hardware.tube(
		hardware.bezel(rtB, "SlotBezel", UDim2.fromOffset(0, 54), UDim2.new(1, 0, 0, 108)),
		"Tube", UDim2.fromOffset(18, 8), UDim2.new(1, -36, 1, -16))
	routeSlotsContainer = slotsRow
	local sLayout = Instance.new("UIListLayout")
	sLayout.FillDirection = Enum.FillDirection.Horizontal
	sLayout.SortOrder = Enum.SortOrder.LayoutOrder
	sLayout.Padding = UDim.new(0, 6)
	sLayout.Parent = slotsRow

	local toneRow = Instance.new("Frame")
	toneRow.Name = "ToneButtonsRow"
	toneRow.Position = UDim2.fromOffset(0, 174)
	toneRow.Size = UDim2.new(1, 0, 0, 74)
	toneRow.BackgroundTransparency = 1
	toneRow.ZIndex = 34
	toneRow.Parent = rtB
	local tLayout = Instance.new("UIListLayout")
	tLayout.FillDirection = Enum.FillDirection.Horizontal
	tLayout.SortOrder = Enum.SortOrder.LayoutOrder
	tLayout.Padding = UDim.new(0, 8)
	tLayout.Parent = toneRow

	local toneKeyCodes = { Enum.KeyCode.One, Enum.KeyCode.Two, Enum.KeyCode.Three, Enum.KeyCode.Four }
	local toneGpCodes = { Enum.KeyCode.DPadLeft, Enum.KeyCode.DPadUp, Enum.KeyCode.DPadRight, Enum.KeyCode.DPadDown }
	for idx, tone in ipairs(Config.RouteTones) do
		local tbBtn = makeTerminalButton(toneRow, "Btn_Tone_" .. tone, tone, "secondary", UDim2.new(0.25, -6, 1, 0), nil, 20)
		tbBtn.LayoutOrder = idx
		UiTheme.ApplyButton(tbBtn, nil, { strokeColor = STROKE, textColor = Color3.new(1, 1, 1), strokeThickness = 1 })
		hardware.face(tbBtn, hardware.keyLit)
		hardware.mark(tbBtn, tone, Color3.new(1, 1, 1), 38, UDim2.fromScale(0.5, 0.14), UDim2.new(0, 56, 0.3, 0))
		attachButtonKeyBadge(tbBtn, toneKeyCodes[idx] or Enum.KeyCode.One, toneGpCodes[idx], 32, false, false, true)
		tbBtn.Activated:Connect(function()
			if #enteredSeq >= activePatternLen then return end
			playSingleTone(tone)
			table.insert(enteredSeq, tone)
			refreshRouteSlots()
		end)
	end

	local clearBtn = makeTerminalButton(rtB, "Btn_ClearSeq", "CLEAR", "secondary", UDim2.new(0.28, -5, 0, 48), UDim2.new(0, 0, 1, -48), 17)
	attachButtonKeyBadge(clearBtn, Enum.KeyCode.X, Enum.KeyCode.ButtonX, 34, false, false)
	clearBtn.Activated:Connect(function()
		AudioController.PlayUiClick(0.85)
		table.clear(enteredSeq)
		refreshRouteSlots()
	end)

	local transmitBtn = makeTerminalButton(rtB, "Btn_TransmitSeq", "TRANSMIT CODE", "secondary", UDim2.new(0.72, -5, 0, 48), UDim2.new(0.28, 5, 1, -48), 19)
	local transmitKey = attachButtonKeyBadge(transmitBtn, Enum.KeyCode.Space, Enum.KeyCode.ButtonA, 66, true, false)
	transmitKey.ChildAdded:Connect(function()
		task.defer(function() hardware.dimHint(transmitKey, #enteredSeq ~= activePatternLen) end)
	end)
	transmitBtn.Activated:Connect(submitActiveChallenge)
	routeTransmitBtn = transmitBtn

	-- === BODY 2H: ACT 2 CONSOLE B MIMIC HANDSHAKE FILTER ===
	local hsB = Instance.new("Frame")
	hsB.Name = "Act2HandshakeBody"
	hsB.Position = UDim2.fromOffset(0, BODY_Y)
	hsB.Size = UDim2.new(1, 0, 1, -BODY_Y - 50)
	hsB.BackgroundTransparency = 1
	hsB.Visible = false
	hsB.ZIndex = 33
	hsB.Parent = card
	handshakeBody = hsB

	local hsTopRow = Instance.new("Frame")
	hsTopRow.Position = UDim2.fromOffset(0, 0)
	hsTopRow.Size = UDim2.new(1, 0, 0, 28)
	hsTopRow.BackgroundTransparency = 1
	hsTopRow.ZIndex = 34
	hsTopRow.Parent = hsB

	local hsCount = Instance.new("TextLabel")
	hsCount.Size = UDim2.new(0.55, 0, 1, 0)
	hsCount.BackgroundTransparency = 1
	hsCount.Text = "PULSE 1 / 3"
	hsCount.TextXAlignment = Enum.TextXAlignment.Left
	hsCount.TextYAlignment = Enum.TextYAlignment.Center
	hsCount.ZIndex = 35
	UiTheme.ApplyMono(hsCount, 18, BONE)
	applyShrinkTruncate(hsCount, 12, 18)
	hsCount.Parent = hsTopRow
	hsCounterLbl = hsCount

	local hsProgRow = Instance.new("Frame")
	hsProgRow.AnchorPoint = Vector2.new(1, 0.5)
	hsProgRow.Position = UDim2.new(1, 0, 0.5, 0)
	hsProgRow.Size = UDim2.new(0.45, 0, 0, 24)
	hsProgRow.BackgroundTransparency = 1
	hsProgRow.ZIndex = 35
	hsProgRow.Parent = hsTopRow
	local hsProgLay = Instance.new("UIListLayout")
	hsProgLay.FillDirection = Enum.FillDirection.Horizontal
	hsProgLay.HorizontalAlignment = Enum.HorizontalAlignment.Right
	hsProgLay.VerticalAlignment = Enum.VerticalAlignment.Center
	hsProgLay.Padding = UDim.new(0, 6)
	hsProgLay.SortOrder = Enum.SortOrder.LayoutOrder
	hsProgLay.Parent = hsProgRow
	hsPulseChipsRow = hsProgRow

	local hsCard = hardware.tube(
		hardware.bezel(hsB, "PulseBezel", UDim2.fromOffset(0, 36), UDim2.new(1, 0, 0, 208)),
		"Tube", UDim2.fromOffset(18, 10), UDim2.new(1, -36, 1, -20))

	local hTone = UiTheme.MakeChip(hsCard, "TONE: MID", "done")
	hTone.Name = "ToneBadge"
	hTone.AnchorPoint = Vector2.new(0.5, 0)
	hTone.Position = UDim2.new(0.5, 0, 0, 14)
	hTone.Size = UDim2.fromOffset(156, 30)
	hTone.ZIndex = 36
	local hToneLbl = hTone:FindFirstChild("Label")
	if hToneLbl and hToneLbl:IsA("TextLabel") then
		hToneLbl.TextSize = 16
		hToneLbl.ZIndex = 37
	end
	hsToneBadge = hTone

	local hHz = Instance.new("TextLabel")
	hHz.Position = UDim2.fromOffset(16, 52)
	hHz.Size = UDim2.new(1, -32, 0, 56)
	hHz.BackgroundTransparency = 1
	hHz.Text = "+4.2 Hz"
	hHz.TextXAlignment = Enum.TextXAlignment.Center
	hHz.TextYAlignment = Enum.TextYAlignment.Center
	hHz.ZIndex = 36
	UiTheme.ApplyMono(hHz, 36, BONE)
	applyShrinkTruncate(hHz, 22, 36)
	hHz.Parent = hsCard
	hsHzLbl = hHz

	local hTel = Instance.new("TextLabel")
	hTel.Position = UDim2.fromOffset(18, 116)
	hTel.Size = UDim2.new(1, -36, 0, 56)
	hTel.BackgroundTransparency = 1
	hTel.Text = "PHASE: 0 deg SYNC | CARRIER VALID"
	hTel.TextWrapped = true
	hTel.TextXAlignment = Enum.TextXAlignment.Center
	hTel.TextYAlignment = Enum.TextYAlignment.Center
	hTel.ZIndex = 36
	UiTheme.ApplyMono(hTel, 17, BONE)
	hTel.Parent = hsCard
	hsTelemetryLbl = hTel

	local acceptBtn = makeTerminalButton(hsB, "Btn_HsAccept", "ACCEPT", "primary", UDim2.new(0.5, -5, 0, 48), UDim2.new(0, 0, 1, -48), 19)
	attachButtonKeyBadge(acceptBtn, Enum.KeyCode.One, Enum.KeyCode.ButtonA, 34, true, false)
	acceptBtn.Activated:Connect(function()
		submitHandshakeDecision("Accept")
	end)

	local rejectBtn = makeTerminalButton(hsB, "Btn_HsReject", "REJECT", "danger", UDim2.new(0.5, -5, 0, 48), UDim2.new(0.5, 5, 1, -48), 19)
	attachButtonKeyBadge(rejectBtn, Enum.KeyCode.Two, Enum.KeyCode.ButtonX, 34, true, false)
	rejectBtn.Activated:Connect(function()
		submitHandshakeDecision("Reject")
	end)

	-- === BODY 3: ACT 3 MULTI-HIT PHASE ALIGNMENT ===
	local phB = Instance.new("Frame")
	phB.Name = "Act3PhaseBody"
	phB.Position = UDim2.fromOffset(0, BODY_Y)
	phB.Size = UDim2.new(1, 0, 1, -BODY_Y - 50)
	phB.BackgroundTransparency = 1
	phB.Visible = false
	phB.ZIndex = 33
	phB.Parent = card
	phaseBody = phB

	-- The count and the zone's name stand in the corners the half round scale leaves free
	local track, trackRim = hardware.tube(
		hardware.bezel(phB, "SweepBezel", UDim2.new(), UDim2.new(1, 0, 1, -62)),
		"PhaseTrack", UDim2.fromOffset(18, 10), UDim2.new(1, -36, 1, -20))
	local phLive = Instance.new("TextLabel")
	phLive.Position = UDim2.fromOffset(14, 8)
	phLive.Size = UDim2.fromOffset(170, 54)
	phLive.BackgroundTransparency = 1
	phLive.Text = "HIT 1 / 3"
	phLive.TextXAlignment = Enum.TextXAlignment.Left
	phLive.TextYAlignment = Enum.TextYAlignment.Top
	phLive.ZIndex = 36
	UiTheme.ApplyMono(phLive, 20, BONE)
	phLive.Parent = track
	phaseLiveLbl = phLive

	local phProgRow = Instance.new("Frame")
	phProgRow.AnchorPoint = Vector2.new(1, 0)
	phProgRow.Position = UDim2.new(1, -14, 0, 8)
	phProgRow.Size = UDim2.fromOffset(170, 24)
	phProgRow.BackgroundTransparency = 1
	phProgRow.ZIndex = 36
	phProgRow.Parent = track
	local phProgLay = Instance.new("UIListLayout")
	phProgLay.FillDirection = Enum.FillDirection.Horizontal
	phProgLay.HorizontalAlignment = Enum.HorizontalAlignment.Right
	phProgLay.VerticalAlignment = Enum.VerticalAlignment.Center
	phProgLay.Padding = UDim.new(0, 6)
	phProgLay.SortOrder = Enum.SortOrder.LayoutOrder
	phProgLay.Parent = phProgRow
	phaseHitChipsRow = phProgRow

	phaseTrackStroke = trackRim

	-- Sweep dial. The arc is linear in needlePos, so the zone and the needle sit exactly where the server
	-- judges them; only the drawing changed from a strip to an instrument.
	local sweep = Instance.new("Frame")
	sweep.Name = "SweepFace"
	sweep.AnchorPoint = Vector2.new(0.5, 0.5)
	sweep.Position = UDim2.fromScale(0.5, 0.5)
	sweep.Size = UDim2.fromScale(1, 1)
	sweep.BackgroundTransparency = 1
	sweep.ZIndex = 35
	sweep.Parent = track
	local sweepAspect = Instance.new("UIAspectRatioConstraint")
	sweepAspect.AspectRatio = SWEEP_DIAL.w / SWEEP_DIAL.h
	sweepAspect.Parent = sweep

	setDialArc(makePath(sweep, "Arc", 2, BONE, 36), SWEEP_DIAL, 0, 1, SWEEP_DIAL.r - 16)
	for i = 0, 20 do
		local major = i % 5 == 0
		dialTick(sweep, SWEEP_DIAL, i / 20, SWEEP_DIAL.r - 24, if major then 3 else 2, if major then 14 else 8, MUTED, 35)
	end
	phaseZoneBand = makePath(sweep, "TargetBand", 24, SIGNAL:Lerp(BG, 0.55), 36)
	table.clear(machine.zoneEdges)
	for i = 1, 2 do
		machine.zoneEdges[i] = dialTick(sweep, SWEEP_DIAL, 0.5, SWEEP_DIAL.r, 3, 30, SIGNAL, 37)
	end

	-- Where the player last struck: teal if it counted, red if it missed.
	local strike = dialTick(sweep, SWEEP_DIAL, 0.5, SWEEP_DIAL.r, 5, 30, SIGNAL, 37)
	strike.Name = "StrikeMark"
	strike.Visible = false
	machine.strikeMark = strike

	local bandLbl = Instance.new("TextLabel")
	bandLbl.Name = "ZoneLabel"
	bandLbl.AnchorPoint = Vector2.new(1, 0)
	bandLbl.Position = UDim2.new(1, -14, 0, 36)
	bandLbl.Size = UDim2.fromOffset(120, 22)
	bandLbl.TextXAlignment = Enum.TextXAlignment.Right
	bandLbl.BackgroundTransparency = 1
	bandLbl.Text = "LOCK ZONE"
	bandLbl.ZIndex = 36
	UiTheme.ApplyMono(bandLbl, 17, SIGNAL)
	bandLbl.Parent = track

	phaseNeedle = makePath(sweep, "PhaseNeedle", 5, BONE, 38)
	-- The needle turns on this boss
	local boss = hardware.screw(sweep, "NeedlePivot", UDim2.fromScale(0.5, SWEEP_DIAL.pivotY / SWEEP_DIAL.h), 32, 39)
	boss.Size = UDim2.fromOffset(30, 30)
	local bossRound = boss:FindFirstChildOfClass("UICorner")
	if bossRound then bossRound.CornerRadius = UDim.new(1, 0) end

	local alignBtn = makeTerminalButton(phB, "Btn_AlignPhase", "LOCK HIT", "secondary", UDim2.new(1, 0, 0, 48), UDim2.new(0, 0, 1, -48), 19)
	attachButtonKeyBadge(alignBtn, Enum.KeyCode.Space, Enum.KeyCode.ButtonA, 66, true, false)
	alignBtn.Activated:Connect(submitActiveChallenge)
	phaseAlignBtn = alignBtn

	-- Bind visible 1 px Bone gamepad selection across all terminal buttons inside ChallengeCard
	UiTheme.ApplySelectionStyle(card)

	-- === PAPER ARCHIVE LAYER: ONE-TIME MINIGAME TUTORIAL CARD ===
	-- Standalone sibling modal so base terminal layer and paper archive layer never mix in one panel.
	local tutOv = Instance.new("Frame")
	tutOv.Name = "TutorialOverlay"
	tutOv.AnchorPoint = Vector2.new(0.5, 0.5)
	tutOv.Position = UDim2.fromScale(0.5, 0.5)
	tutOv.Size = UDim2.fromOffset(580, 360)
	tutOv.Active = true
	tutOv.Visible = false
	tutOv.ZIndex = 50
	tutOv.Parent = sg
	tutorialOverlay = tutOv

	local tutPad = Instance.new("UIPadding")
	tutPad.PaddingLeft = UDim.new(0, 26)
	tutPad.PaddingRight = UDim.new(0, 26)
	tutPad.PaddingTop = UDim.new(0, 22)
	tutPad.PaddingBottom = UDim.new(0, 20)
	tutPad.Parent = tutOv

	local tTitle = Instance.new("TextLabel")
	tTitle.Name = "TutorialTitle"
	tTitle.Position = UDim2.fromOffset(0, 0)
	-- Leave 120px right clearance for the rotated FIELD NOTE stamp
	tTitle.Size = UDim2.new(1, -120, 0, 34)
	tTitle.BackgroundTransparency = 1
	tTitle.Text = "FIELD INSTRUCTIONS"
	tTitle.TextXAlignment = Enum.TextXAlignment.Left
	tTitle.TextYAlignment = Enum.TextYAlignment.Center
	tTitle.ZIndex = 52
	tTitle.TextSize = 20
	applyShrinkTruncate(tTitle, 14, 20)
	tTitle.Parent = tutOv
	tutTitleLbl = tTitle

	local tDivider = Instance.new("Frame")
	tDivider.Name = "Divider"
	tDivider.Position = UDim2.fromOffset(0, 42)
	tDivider.Size = UDim2.new(1, 0, 0, 1)
	tDivider.BackgroundColor3 = INK
	tDivider.BackgroundTransparency = 0.65
	tDivider.BorderSizePixel = 0
	tDivider.ZIndex = 52
	tDivider.Parent = tutOv

	local tBody = Instance.new("TextLabel")
	tBody.Name = "TutorialBody"
	tBody.Position = UDim2.fromOffset(0, 56)
	tBody.Size = UDim2.new(1, 0, 0, 0)
	tBody.AutomaticSize = Enum.AutomaticSize.Y
	tBody.BackgroundTransparency = 1
	tBody.Text = ""
	tBody.TextWrapped = true
	tBody.TextXAlignment = Enum.TextXAlignment.Left
	tBody.TextYAlignment = Enum.TextYAlignment.Top
	tBody.TextSize = 17
	tBody.LineHeight = 1.3
	tBody.ZIndex = 52
	tBody.Parent = tutOv
	tutBodyLbl = tBody
	tBody:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		machine.fitNote()
	end)

	-- Apply Paper Archive layer BEFORE adding the dismiss button so button/keycap styling stays intact
	UiTheme.ApplyPaper(tutOv, {
		stamp = "FIELD NOTE",
		cornerRadius = 2,
	})

	local tutBtn = Instance.new("TextButton")
	tutBtn.Name = "Btn_DismissTutorial"
	tutBtn.Text = ""
	tutBtn.Position = UDim2.new(0, 0, 1, -48)
	tutBtn.Size = UDim2.new(1, 0, 0, 48)
	tutBtn.ZIndex = 53
	tutBtn.Parent = tutOv
	stylePaperButton(tutBtn)

	local tutBtnLbl = Instance.new("TextLabel")
	tutBtnLbl.Name = "Label"
	tutBtnLbl.BackgroundTransparency = 1
	tutBtnLbl.BorderSizePixel = 0
	tutBtnLbl.Position = UDim2.new(0, 74, 0, 0)
	tutBtnLbl.Size = UDim2.new(1, -148, 1, 0)
	tutBtnLbl.FontFace = UiTheme.FontFaces.Mono
	tutBtnLbl.TextSize = 15
	tutBtnLbl.TextColor3 = INK
	tutBtnLbl.Text = "BEGIN"
	tutBtnLbl.TextXAlignment = Enum.TextXAlignment.Center
	tutBtnLbl.TextYAlignment = Enum.TextYAlignment.Center
	tutBtnLbl.Active = false
	tutBtnLbl.Interactable = false
	tutBtnLbl.ZIndex = 55
	applyShrinkTruncate(tutBtnLbl, 12, 15)
	tutBtnLbl.Parent = tutBtn

	-- The sheet is cut to its text: 56 above it, 18 below, then the key and the margins
	machine.fitNote = function()
		local device = sg:FindFirstChild("RZ_DeviceScale")
		local s = if device and device:IsA("UIScale") then math.max(device.Scale, 0.01) else 1
		local limit = (sg.AbsoluteSize.Y - 12) / s
		local h = 56 + tBody.AbsoluteSize.Y / s + 18 + tutBtn.Size.Y.Offset + 42
		if h > limit + 1 and tBody.TextSize > 14 then
			tBody.TextSize -= 1 -- comes back here through AbsoluteSize
			return
		end
		tutOv.Size = UDim2.fromOffset(if cardCompact then 640 else 580, math.ceil(h))
	end

	attachButtonKeyBadge(tutBtn, Enum.KeyCode.Space, Enum.KeyCode.ButtonA, 66, true, true)
	tutBtn.Activated:Connect(function()
		AudioController.PlayUiClick(1.1)
		dismissTutorial(true)
	end)

	if refreshInputModeUI then
		refreshInputModeUI(currentInputMode)
	end

	return sg
end

-- === Compact card (short landscape screens) ===
-- The card is built on a 464-unit-tall canvas. When that does not fit the screen at the gui's
-- current scale (phones in landscape), the card widens to 96% of the screen, the header stack
-- (title, HELP/ABORT, echo status, quick lure, timer, goal) becomes a left column, and the active
-- body takes the full height on the right. Body rows keep their offsets; only the few that would
-- collide in ~300 units are moved. Every touched property is restored when the card fits again.

local COMPACT_HEADER_W = 220
local COMPACT_GAP = 12
local COMPACT_CARD_W = 0.985
local COMPACT_MARGIN_PX = 12

type SavedProps = { Position: UDim2, Size: UDim2, AnchorPoint: Vector2 }
-- Strong keys on purpose: with weak ones the entries were collected while the card was open, and the next
-- layout pass (a resize or rotation) saved the phone positions as if they were the design.
local designProps: { [GuiObject]: SavedProps } = {}
local designText: { [TextLabel]: { wrapped: boolean, yAlign: Enum.TextYAlignment } } = {}
local designPad: { top: UDim, bottom: UDim, left: UDim, right: UDim }? = nil

local function place(obj: Instance?, pos: UDim2?, size: UDim2?, anchor: Vector2?)
	if not obj or not obj:IsA("GuiObject") then return end
	local g = obj :: GuiObject
	if not designProps[g] then
		designProps[g] = { Position = g.Position, Size = g.Size, AnchorPoint = g.AnchorPoint }
	end
	if anchor then g.AnchorPoint = anchor end
	if pos then g.Position = pos end
	if size then g.Size = size end
end

-- Keys are drawn 44 or 48 units tall; at a phone's gui scale that lands under a 44 px fingertip.
local function growKey(obj: Instance?, keyH: number)
	if not obj or not obj:IsA("GuiButton") then return end
	local b = obj :: GuiButton
	local size, pos = b.Size, b.Position
	if size.Y.Scale ~= 0 or size.Y.Offset >= keyH then return end
	local pinnedLow = pos.Y.Scale == 1 and b.AnchorPoint.Y == 0
	place(b,
		if pinnedLow then UDim2.new(pos.X.Scale, pos.X.Offset, 1, pos.Y.Offset - (keyH - size.Y.Offset)) else nil,
		UDim2.new(size.X.Scale, size.X.Offset, 0, keyH))
end

-- The Act 2 filter keeps its SELECT CHANNEL keys one level down, inside the channel cards
local function growBodyKey(ch: Instance, keyH: number)
	growKey(ch, keyH)
	if string.sub(ch.Name, 1, 12) == "ChannelCard_" then
		for _, key in ipairs(ch:GetChildren()) do growKey(key, keyH) end
	end
end

-- Tablets keep the desktop card. It grows by the extra key height so no row gets squeezed.
local function growCardForTouch(card: Frame, keyH: number)
	local d = keyH - 44
	if d <= 0 then return end
	local function shift(obj: Instance?, dy: number, dh: number)
		if obj and obj:IsA("GuiObject") then
			local g = obj :: GuiObject
			place(g, g.Position + UDim2.fromOffset(0, dy), g.Size + UDim2.fromOffset(0, dh))
		end
	end
	shift(card, 0, 3 * d)
	local keyRow = card:FindFirstChild("SafetyStrip")
	shift(keyRow, -d, d)
	if keyRow then
		for _, ch in ipairs(keyRow:GetChildren()) do growKey(ch, keyH) end
	end
	for _, body in ipairs({ tuneBody, filterBody, patternBody, routeBody, handshakeBody, phaseBody }) do
		shift(body, 0, -d)
		if body then
			for _, ch in ipairs(body:GetChildren()) do growBodyKey(ch, keyH) end
		end
	end
	if tuneBody then
		for _, names in ipairs({ { "FreqRow", "FreqButtons" }, { "PhaseRow", "PhaseButtons" } }) do
			local row = tuneBody:FindFirstChild(names[1])
			shift(row, 0, d)
			local keys = if row then row:FindFirstChild(names[2]) else nil
			if keys then
				for _, ch in ipairs(keys:GetChildren()) do growKey(ch, keyH) end
			end
		end
	end
end

local function restoreDesign()
	for g, d in pairs(designProps) do
		g.Position, g.Size, g.AnchorPoint = d.Position, d.Size, d.AnchorPoint
	end
	for l, d in pairs(designText) do
		l.TextWrapped, l.TextYAlignment = d.wrapped, d.yAlign
	end
	if echoWarnLbl then echoWarnLbl.TextXAlignment = Enum.TextXAlignment.Right end
end

local function applyCardLayout()
	local sg, card = challengeGui, rootCard
	if not sg or not card then return end
	local scaleObj = sg:FindFirstChild("RZ_DeviceScale")
	local s = if scaleObj and scaleObj:IsA("UIScale") then math.max(scaleObj.Scale, 0.01) else 1
	local availPx = sg.AbsoluteSize.Y - COMPACT_MARGIN_PX
	if availPx <= 0 then return end
	local keyH = math.clamp(math.ceil(44 / s), 44, 56)
	local touch = UiTheme.GetPreferredInput() == "Touch"
	local want = (464 + (if touch then 3 * (keyH - 44) else 0)) * s > availPx
	if want ~= cardCompact then
		cardCompact = want
		refreshRouteCacheReminder()
	end
	restoreDesign()
	lastTuneBothLocked = nil -- the lock bar's text colour depends on the layout
	if tuneBody then
		for i = 1, 2 do
			local tray = tuneBody:FindFirstChild("Tray_" .. i)
			if tray and tray:IsA("Frame") then tray.Visible = not want and not touch end
		end
	end
	-- The phone column has room for larger readings than the wide card
	for _, lbl in ipairs({ echoWarnLbl or false, goalHeaderLbl or false }) do
		if lbl then applyShrinkTruncate(lbl, 12, if want then 17 else 16) end
	end
	for _, lbl in ipairs({ freqValLbl or false, phaseValLbl or false }) do
		if lbl then applyShrinkTruncate(lbl, 12, 18) end
	end
	for _, lbl in ipairs({ machine.freqLbl or false, machine.phaseLbl or false }) do
		if lbl then lbl.TextSize = if want then 20 else 16 end
	end
	if machine.legend then machine.legend.TextSize = if want then 20 else 16 end
	local strip0 = card:FindFirstChild("SafetyStrip")
	for _, spec in ipairs({
		{ if strip0 then strip0:FindFirstChild("Btn_Help") else nil, 17, 19 },
		{ if strip0 then strip0:FindFirstChild("Btn_QuickLure") else nil, 17, 18 },
		{ if strip0 then strip0:FindFirstChild("Btn_Abort") else nil, 17, 19 },
		{ tuneLockBtn, 19, 22 },
	} :: { { any } }) do
		local lbl = if spec[1] then spec[1]:FindFirstChild("Label") else nil
		if lbl and lbl:IsA("TextLabel") then
			applyShrinkTruncate(lbl, 12, if want and touch then spec[3] else spec[2])
			lbl.TextWrapped = true
		end
	end
	task.defer(machine.fitNote)
	if phaseBody then
		place(phaseBody:FindFirstChild("SweepBezel"), nil, UDim2.new(1, 0, 1, -(math.max(if touch or want then keyH else 0, 48) + 14)))
	end
	local pad = card:FindFirstChildOfClass("UIPadding")
	if pad and not designPad then
		designPad = { top = pad.PaddingTop, bottom = pad.PaddingBottom, left = pad.PaddingLeft, right = pad.PaddingRight }
	end
	if pad and designPad then
		local d = designPad
		pad.PaddingTop, pad.PaddingBottom, pad.PaddingLeft, pad.PaddingRight = d.top, d.bottom, d.left, d.right
	end
	for i = 1, 4 do
		local screw = card:FindFirstChild("Screw_" .. i)
		if screw and screw:IsA("GuiObject") then screw.Visible = not want end -- no margin for them on a phone
	end
	if not want then
		local dial = if tuneBody then tuneBody:FindFirstChild("MatchDial") else nil
		if dial and dial:IsA("GuiObject") then
			dial.Visible = true
		end
		if touch then growCardForTouch(card, keyH) end
		return
	end

	local cardH = availPx / s
	local bodyX = COMPACT_HEADER_W + COMPACT_GAP
	-- On touch the keys carry no key hints, so all three fit one row; with hints THROW LURE takes a second
	local keysH = if touch then keyH else 2 * keyH + 6
	local innerH = cardH - 16
	place(card, nil, UDim2.new(COMPACT_CARD_W, 0, 0, cardH))
	if pad then
		pad.PaddingTop, pad.PaddingBottom = UDim.new(0, 8), UDim.new(0, 8)
		pad.PaddingLeft, pad.PaddingRight = UDim.new(0, 12), UDim.new(0, 12)
	end

	local top = card:FindFirstChild("TopHeaderRow")
	place(top, UDim2.fromOffset(0, 0), UDim2.fromOffset(COMPACT_HEADER_W, 92))
	if top then
		place(top:FindFirstChild("HeaderTitle"), UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0, 30))
		local status = top:FindFirstChild("EchoStatus")
		place(status, UDim2.fromOffset(0, 32), UDim2.new(1, 0, 0, 60))
		if status and status:IsA("TextLabel") then status.TextXAlignment = Enum.TextXAlignment.Left end
	end
	local strip = card:FindFirstChild("SafetyStrip")
	place(strip, UDim2.new(0, 0, 1, -keysH), UDim2.fromOffset(COMPACT_HEADER_W, keysH))
	if strip then
		local help, lure, abort = strip:FindFirstChild("Btn_Help"), strip:FindFirstChild("Btn_QuickLure"), strip:FindFirstChild("Btn_Abort")
		if touch then
			-- THROW LURE takes two lines, which leaves room for larger letters and for the gap before ABORT
			place(help, UDim2.fromOffset(0, 0), UDim2.fromOffset(62, keyH))
			place(lure, UDim2.fromOffset(68, 0), UDim2.fromOffset(66, keyH))
			place(abort, UDim2.fromOffset(154, 0), UDim2.new(1, -154, 0, keyH))
		else
			place(help, UDim2.fromOffset(0, 0), UDim2.fromOffset(72, keyH))
			place(abort, UDim2.fromOffset(78, 0), UDim2.new(1, -78, 0, keyH))
			place(lure, UDim2.fromOffset(0, keyH + 6), UDim2.new(1, 0, 0, keyH))
		end
	end
	place(card:FindFirstChild("TimerTrack"), UDim2.fromOffset(0, 98), UDim2.fromOffset(COMPACT_HEADER_W, 3))
	local goalBar = card:FindFirstChild("GoalHeaderBar")
	place(goalBar, UDim2.fromOffset(0, 108), UDim2.new(0, COMPACT_HEADER_W, 1, -(108 + keysH + 8)))
	place(if goalBar then goalBar:FindFirstChild("ResultLamp") else nil, UDim2.fromOffset(1, 3))
	local goal = if goalBar then goalBar:FindFirstChild("GoalText") else nil
	if goal and goal:IsA("TextLabel") then
		if not designText[goal] then
			designText[goal] = { wrapped = goal.TextWrapped, yAlign = goal.TextYAlignment }
		end
		goal.TextWrapped = true
		goal.TextYAlignment = Enum.TextYAlignment.Top
	end

	for _, body in ipairs({ tuneBody, filterBody, patternBody, routeBody, handshakeBody, phaseBody }) do
		place(body, UDim2.fromOffset(bodyX, 0), UDim2.new(1, -bodyX, 1, 0))
		if body then
			for _, ch in ipairs(body:GetChildren()) do growBodyKey(ch, keyH) end
		end
	end

	-- Act 1: the wave takes the whole body above the two axis groups, and the match dial fills the column
	-- between the goal and the unit keys. A screen too narrow for four thumb keys per half stacks the groups.
	local tb = tuneBody
	if tb then
		local bodyW = sg.AbsoluteSize.X / s * COMPACT_CARD_W - 24 - bodyX
		local halves = bodyW >= 2 * (4 * keyH + 15) + 12
		local groupH = 40 + keyH
		local scopeH = math.max(innerH - keyH - 10 - (if halves then groupH else 2 * groupH + 6) - 8, 80)
		place(tb:FindFirstChild("Oscilloscope"), nil, UDim2.new(1, 0, 0, scopeH))
		place(tb:FindFirstChild("Btn_LockFrequency"), UDim2.new(0, 0, 1, -keyH))
		place(machine.legend, UDim2.new(1, -210, 0, 0), UDim2.fromOffset(190, 24))
		for i, rowName in ipairs({ "FreqRow", "PhaseRow" }) do
			local row = tb:FindFirstChild(rowName)
			if halves then
				place(row, UDim2.new((i - 1) * 0.5, (i - 1) * 6, 0, scopeH + 8), UDim2.new(0.5, -6, 0, groupH))
			else
				place(row, UDim2.fromOffset(0, scopeH + 8 + (i - 1) * (groupH + 6)), UDim2.new(1, 0, 0, groupH))
			end
			-- The plate and its lamp grow for a phone, and the value beside them gets what is left
			local readout = if row then row:FindFirstChild("Readout") else nil
			if readout then
				local axis = if i == 1 then "Freq" else "Phase"
				place(readout:FindFirstChild(axis .. "State"), UDim2.new(1, -98, 0, -5), UDim2.fromOffset(98, 26))
				place(readout:FindFirstChild(axis .. "Lamp"), UDim2.new(1, -118, 0, 1))
				place(if i == 1 then freqValLbl else phaseValLbl, nil, UDim2.new(1, -122, 0, 21))
			end
			local keys = if row then row:FindFirstChild(if i == 1 then "FreqButtons" else "PhaseButtons") else nil
			if keys then
				local rowW = if halves then bodyW / 2 - 6 else bodyW
				for _, ch in ipairs(keys:GetChildren()) do
					growKey(ch, keyH)
					if ch:IsA("GuiButton") then
						local coarse = string.sub(ch.Name, -3) == "Big"
						local stepLbl = ch:FindFirstChild("Label")
						if stepLbl and stepLbl:IsA("TextLabel") and touch then applyShrinkTruncate(stepLbl, 12, 22) end
						local small = math.max(keyH, (rowW - 15) * 0.245)
						place(ch, nil, UDim2.fromOffset(math.floor(if coarse then small else (rowW - 15) / 2 - small), keyH))
					end
				end
			end
		end
		local dial = tb:FindFirstChild("MatchDial")
		local dialTop = 178
		if dial and dial:IsA("GuiObject") then
			local room = innerH - keysH - 8 - dialTop
			local dialH = math.min(room, 116)
			dial.Visible = dialH >= 80
			-- Wide and low here: the scale fills the paper from side to side and the reading is printed under it
			place(dial, UDim2.fromOffset(-bodyX, dialTop + math.max(0, (room - dialH) / 2)), UDim2.fromOffset(COMPACT_HEADER_W, dialH), Vector2.zero)
			local paper = dial:FindFirstChild("Paper")
			local paperH = dialH - 12
			place(paper, UDim2.fromOffset(6, 6), UDim2.new(1, -12, 0, paperH))
			place(if paper then paper:FindFirstChild("Face") else nil, UDim2.new(0.5, 0, 0, paperH * 0.43), UDim2.fromOffset(paperH * 1.92, paperH * 1.55))
			place(dial:FindFirstChild("MatchValue"), UDim2.new(0.5, 0, 0, 6 + paperH * 0.72), UDim2.fromOffset(110, 26))
			place(dial:FindFirstChild("MatchLamp"), UDim2.new(0.5, -70, 0, 12 + paperH * 0.72))
		end
	end
	-- Act 2 filter: the channel cards stay stacked at full width (side by side truncates the telemetry
	-- line the player has to read and clips the 5th tone chip) and split the body height instead.
	local fb = filterBody
	if fb then
		place(fb:FindFirstChild("ChannelCard_1"), UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0.5, -4))
		place(fb:FindFirstChild("ChannelCard_2"), UDim2.new(0, 0, 0.5, 4), UDim2.new(1, 0, 0.5, -4))
	end
	-- Act 2 console: the slots and the tone keys share whatever height the screen has
	local rb = routeBody
	if rb then
		local spare = math.max(innerH - keyH - 262, -44)
		local slotsH, tonesH = 108 + math.floor(spare * 0.45), 74 + math.floor(spare * 0.55)
		place(rb:FindFirstChild("SlotBezel"), nil, UDim2.new(1, 0, 0, slotsH))
		place(rb:FindFirstChild("ToneButtonsRow"), UDim2.fromOffset(0, 54 + slotsH + 12), UDim2.new(1, 0, 0, tonesH))
	end
	-- Paper tutorial: wider here, so its body wraps into fewer lines (machine.fitNote sets the size)
	if tutorialOverlay then growKey(tutorialOverlay:FindFirstChild("Btn_DismissTutorial"), keyH) end
end

local function showBody(kind: ChallengeKind)
	applyCardLayout()
	if tuneBody then tuneBody.Visible = (kind == "Act1Tune") end
	if filterBody then filterBody.Visible = (kind == "Act2Filter") end
	if patternBody then patternBody.Visible = (kind == "Act2Pattern") end
	if routeBody then routeBody.Visible = (kind == "Act2Route") end
	if handshakeBody then handshakeBody.Visible = (kind == "Act2Handshake") end
	if phaseBody then phaseBody.Visible = (kind == "Act3Phase") end
	if challengeGui then challengeGui.Enabled = true end
	local wasOpen = isOpen
	isOpen = true
	activeKind = kind
	machine.holdPanelKeys(kind)
	if rootCard then
		rootCard.Visible = true
	end
	if not wasOpen then
		CursorController.ClearManualFreeCursor()
		CursorController.PushUnlock("Minigame")
		-- The callback can wait on a touch button that is not built yet; the panel must start without it
		if onStateChangeCb then task.spawn(onStateChangeCb, true) end
	end
	showTutorialForKind(kind, false)
	startAnimLoop()
	task.defer(updateGamepadFocus)
end

local function populateFilterChannels(channels: { any })
	for chIdx = 1, 2 do
		local ref = filterChannels[chIdx]
		local data = channels[chIdx]
		if ref and typeof(data) == "table" then
			local tel = sanitizeUiText(tostring(data.telemetry or ""))
			ref.telemetryLbl.Text = string.format("CH %d  //  %s", chIdx, tel)
			ref.telemetryLbl.TextColor3 = BONE

			for _, c in ipairs(ref.chipsRow:GetChildren()) do
				if c:IsA("GuiObject") then c:Destroy() end
			end
			local tones = if typeof(data.tones) == "table" then data.tones :: { string } else {}
			local n = math.max(1, #tones)
			local gap = 6
			local offsetAdj = math.ceil(((n - 1) * gap) / n)
			local frac = 1 / n
			for i, tone in ipairs(tones) do
				local col = getToneColor(tone)
				local chip = UiTheme.MakeChip(ref.chipsRow, string.format("%d %s", i, tone), "done")
				chip.Name = "ChTone_" .. tostring(i)
				chip.LayoutOrder = i
				chip.AutomaticSize = Enum.AutomaticSize.None
				chip.Size = UDim2.new(frac, -offsetAdj, 1, 0)
				chip.ZIndex = 36
				styleToneChip(chip, string.format("%d %s", i, tone), col, PANEL)
				local lbl = chip:FindFirstChild("Label")
				if lbl and lbl:IsA("TextLabel") then
					lbl.Size = UDim2.fromScale(1, 1)
					lbl.AutomaticSize = Enum.AutomaticSize.None
					lbl.FontFace = UiTheme.FontFaces.Mono
					applyShrinkTruncate(lbl, 12, if n >= 6 then 14 else 16)
					lbl.ZIndex = 37
				end
			end
		end
	end
end

-- Keep the wave that was just accepted, so the trace can sit on it while the next band's values load.
local function holdAcceptedWave()
	machine.snapFreq, machine.snapPhase = getDriftedTargets()
end

local function applyAct1BandPayload(payload: any)
	tuneBandIndex = tonumber(payload.bandIndex) or 1
	tuneBandsTotal = tonumber(payload.bandsTotal) or Config.DampenerBandsPerStation
	tuneBandName = sanitizeUiText(tostring(payload.bandName or ("BAND " .. tostring(tuneBandIndex))))
	targetFreq = tonumber(payload.targetFreq) or 5.0
	targetPhase = tonumber(payload.targetPhase) or 180
	tuneTolFreq = tonumber(payload.tolFreq) or Config.TuneFreqTol
	tuneTolPhase = tonumber(payload.tolPhase) or Config.TunePhaseTol
	tuneDriftFreqAmp = tonumber(payload.driftFreqAmp) or 0
	tuneDriftPhaseAmp = tonumber(payload.driftPhaseAmp) or 0
	tuneDriftRate = tonumber(payload.driftRate) or 0
	activeWindowSec = tonumber(payload.windowSec) or 26
	local now = os.clock()
	tuneBandStartedAt = now
	activeExpiresAt = now + activeWindowSec
	expiryHandledFor = 0
	playerFreq = if targetFreq > 5.0 then 2.2 else 7.4
	playerPhase = (targetPhase + 115) % 360
	lastTuneBothLocked = nil
	rebuildProgressLamps(machine.bandLamps, tuneBandIndex, tuneBandsTotal)
	machine.freqWay, machine.phaseWay = nil, nil
	local driftNote = if tuneDriftFreqAmp > 0 then " [DRIFT]" else ""
	if headerTitle then
		headerTitle.Text = string.format("BAND %d/%d: %s%s", tuneBandIndex, tuneBandsTotal, string.upper(tuneBandName), driftNote)
	end
end

local function updatePhaseZoneVisuals()
	if phaseZoneBand then
		-- Trim the band to the dial (the needle never leaves 0..1, so the visible zone is the same)
		local width = math.clamp((phaseZoneTol * 2) / 100, 0.08, 0.6)
		local centre = phaseZoneCenter / 100
		local from = math.max(0, centre - width / 2)
		local to = math.min(1, centre + width / 2)
		setDialArc(phaseZoneBand, SWEEP_DIAL, from, to, SWEEP_DIAL.r)
		for i, frac in ipairs({ from, to }) do
			local edge = machine.zoneEdges[i]
			if edge then
				edge.Position = dialPoint(SWEEP_DIAL, frac, SWEEP_DIAL.r)
				edge.Rotation = math.deg(SWEEP_DIAL.span * (2 * frac - 1))
			end
		end
	end
	rebuildProgressLamps(phaseHitChipsRow, phaseHitIndex, phaseHitsRequired)
end

local function showStrike(ok: boolean)
	local mark, pos = machine.strikeMark, machine.strikePos
	if not (mark and pos) then return end
	machine.strikePos = nil
	mark.Position = dialPoint(SWEEP_DIAL, pos / 100, SWEEP_DIAL.r)
	mark.Rotation = math.deg(SWEEP_DIAL.span * (2 * pos / 100 - 1))
	mark.BackgroundColor3 = if ok then SIGNAL else DANGER
	mark.Visible = true
	local tok = resultFlashToken
	task.delay(1.4, function()
		if resultFlashToken == tok then mark.Visible = false end
	end)
end

local function handleServerMessage(payload: any)
	if typeof(payload) ~= "table" or typeof(payload.kind) ~= "string" then return end
	local kind = payload.kind :: string

	if kind == "Close" then
		local closeId = tonumber(payload.attemptId)
		if closeId and closeId ~= activeAttemptId then return end
		ChallengeController.Close(false)
		return
	end

	if kind == "MimicDeception" then
		if typeof(payload.message) == "string" and onCaptionCb then
			onCaptionCb(sanitizeUiText(payload.message), 4.5)
		end
		if isOpen and rootCard and rootCard.Visible then
			UiTheme.PlayGlitch(rootCard, 0.25)
		end
		return
	end

	if kind == "Act1TuneStart" then
		machine.feedbackUntil, machine.matchPos, machine.matchVel = 0, 0, 0
		activeAttemptId = tonumber(payload.attemptId) or 0
		activeStationId = tostring(payload.stationId or "")
		activeIsSolo = payload.isSolo == true
		applyAct1BandPayload(payload)
		setGoalLine("Match frequency and phase to the signal wave, then lock the band.")
		showBody("Act1Tune")
	elseif kind == "Act1TuneBandAdvance" then
		holdAcceptedWave()
		AudioController.PlayUiClick(1.25)
		applyAct1BandPayload(payload)
		showResultLine(tostring(payload.message or "BAND LOCKED"), true, 1.8)
	elseif kind == "Act1TuneResult" then
		local ok = payload.ok == true
		if ok then holdAcceptedWave() end
		local msg = tostring(payload.message or (if ok then "CALIBRATION LOCKED" else "CALIBRATION FAILED"))
		showResultLine(msg, ok, if ok then nil else 2.2)
		if ok then
			local doneAid = activeAttemptId
			task.delay(0.65, function()
				if activeKind == "Act1Tune" and activeAttemptId == doneAid then
					ChallengeController.Close(false)
				end
			end)
		end
	elseif kind == "Act2PatternIntercept" then
		activeAttemptId = tonumber(payload.attemptId) or 0
		activeStationId = tostring(payload.stationId or "Bypass")
		activeIsSolo = payload.isSolo == true
		activePatternLen = tonumber(payload.patternLen) or 5
		activeWindowSec = 45
		activeExpiresAt = os.clock() + 45
		expiryHandledFor = 0
		if headerTitle then
			headerTitle.Text = string.upper(activeStationId) .. " PANEL A // INTERCEPT"
		end
		setGoalLine("Select the genuine positive-Hz SYNC channel. Ignore mimic spoofs.")
		if typeof(payload.channels) == "table" then
			populateFilterChannels(payload.channels)
		end
		showBody("Act2Filter")
		if typeof(payload.warning) == "string" and payload.warning ~= "" then
			showResultLine(payload.warning, false, 2.4)
		end
	elseif kind == "Act2PatternRead" then
		local pat = if typeof(payload.pattern) == "table" then payload.pattern :: { string } else {}
		local sid = tostring(payload.stationId or "Bypass")
		activeIsSolo = payload.isSolo == true
		activePatternLen = #pat
		cachedPattern = {
			stationId = sid,
			tones = pat,
		}
		activeExpiresAt = 0
		activeWindowSec = 0
		if headerTitle then
			headerTitle.Text = string.upper(sid) .. " // VERIFIED CODE"
		end
		rebuildPatternChips(pat)

		if activeIsSolo then
			setGoalLine(string.format("Code pinned to HUD. Enter these %d tones at %s Console B.", #pat, string.upper(sid)))
		else
			setGoalLine(string.format("Code pinned to HUD. Call out or enter these %d tones at %s Console B.", #pat, string.upper(sid)))
		end
		if onRoutingCodeChangedCb then
			onRoutingCodeChangedCb(sid, pat, false)
		end
		if onStepHintCb then
			onStepHintCb(string.format("2. Enter verified code at Console B (%s)", sid))
		end
		showBody("Act2Pattern")
		if not tutorialOpen and playToneSequence then
			playToneSequence(pat, true)
		end
	elseif kind == "Act2RouteStart" then
		activeAttemptId = tonumber(payload.attemptId) or 0
		activeStationId = tostring(payload.stationId or "")
		activeIsSolo = payload.isSolo == true
		activePatternLen = tonumber(payload.patternLen) or 5
		activeWindowSec = 60
		activeExpiresAt = os.clock() + 60
		expiryHandledFor = 0
		table.clear(enteredSeq)
		rebuildRouteSlotChips(activePatternLen)
		refreshRouteCacheReminder()
		refreshRouteSlots()
		if headerTitle then
			headerTitle.Text = string.upper(activeStationId) .. " // CONSOLE B"
		end
		setGoalLine(string.format(if cachedPattern
			then "Enter all %d tones in order, then transmit."
			else "This console takes the %d-tone code from Panel A.", activePatternLen))
		showBody("Act2Route")
	elseif kind == "Act2HandshakeStep" then
		activeAttemptId = tonumber(payload.attemptId) or activeAttemptId
		handshakePulseIndex = tonumber(payload.pulseIndex) or 1
		handshakePulsesTotal = tonumber(payload.pulsesTotal) or 3
		activeWindowSec = tonumber(payload.windowSec) or 35
		activeExpiresAt = os.clock() + activeWindowSec
		expiryHandledFor = 0
		if headerTitle then
			headerTitle.Text = string.upper(activeStationId) .. " // HANDSHAKE"
		end
		setGoalLine("Accept positive SYNC carriers. Reject negative, 0.0 Hz, or echo spoofs.")
		if hsCounterLbl then
			hsCounterLbl.Text = string.format("PULSE %d / %d", handshakePulseIndex, handshakePulsesTotal)
		end
		rebuildProgressLamps(hsPulseChipsRow, handshakePulseIndex, handshakePulsesTotal)
		local pulse = payload.pulse
		if typeof(pulse) == "table" then
			local tone = tostring(pulse.tone or "MID")
			local hzText = sanitizeUiText(tostring(pulse.hzText or "+4.2 Hz"))
			local tel = sanitizeUiText(tostring(pulse.telemetry or ""))
			if hsToneBadge then
				local col = getToneColor(tone)
				styleToneChip(hsToneBadge, "TONE: " .. tone, col, PANEL)
			end
			if hsHzLbl then
				hsHzLbl.Text = hzText
				hsHzLbl.TextColor3 = BONE
			end
			if hsTelemetryLbl then
				hsTelemetryLbl.Text = tel
				hsTelemetryLbl.TextColor3 = BONE
			end
		end
		showBody("Act2Handshake")
		if payload.failed == true then
			showResultLine(tostring(payload.message or "HANDSHAKE MISMATCH: RETRY"), false, 2.2)
		elseif typeof(payload.message) == "string" and payload.message ~= "" and handshakePulseIndex > 1 then
			AudioController.PlayUiClick(1.18)
			showResultLine(payload.message, true, 1.5)
		else
			AudioController.PlayUiClick(1.18)
		end
	elseif kind == "Act2RouteResult" then
		local ok = payload.ok == true
		local softReset = payload.softReset == true
		if ok then
			cachedPattern = nil
			if onRoutingCodeChangedCb then
				onRoutingCodeChangedCb(nil, nil, true)
			end
			showResultLine(tostring(payload.message or "SIGNAL ROUTED"), true)
			local doneAid = activeAttemptId
			task.delay(0.75, function()
				if (activeKind == "Act2Route" or activeKind == "Act2Handshake") and activeAttemptId == doneAid then
					ChallengeController.Close(false)
				end
			end)
		elseif softReset then
			table.clear(enteredSeq)
			refreshRouteSlots()
			showResultLine(tostring(payload.message or "SEQUENCE MISMATCH: RETRY"), false, 2.4)
		else
			cachedPattern = nil
			if onRoutingCodeChangedCb then
				onRoutingCodeChangedCb(nil, nil, false)
			end
			showResultLine(tostring(payload.message or "SEQUENCE REJECTED: NOISE SPIKE"), false)
			local doneAid = activeAttemptId
			task.delay(0.85, function()
				if (activeKind == "Act2Route" or activeKind == "Act2Handshake") and activeAttemptId == doneAid then
					ChallengeController.Close(false)
				end
			end)
		end
	elseif kind == "Act3PhaseStart" then
		activeAttemptId = tonumber(payload.attemptId) or 0
		activeStationId = tostring(payload.stationId or "")
		activeIsSolo = payload.isSolo == true
		phaseMode = tostring(payload.mode or "Phase")
		phaseStationLabel = sanitizeUiText(tostring(payload.stationName or activeStationId))
		phaseHitIndex = tonumber(payload.hitIndex) or 1
		phaseHitsRequired = tonumber(payload.hitsRequired) or 3
		phaseZoneCenter = tonumber(payload.targetZoneCenter) or 50
		phaseZoneTol = tonumber(payload.targetZoneTol) or Config.PhaseAlignTol
		phaseNeedleSpeed = tonumber(payload.needleSpeed) or 62
		activeWindowSec = tonumber(payload.windowSec) or 26
		activeExpiresAt = os.clock() + activeWindowSec
		expiryHandledFor = 0
		needlePos = 10
		needleDir = 1
		lastPhaseInBand = nil
		updatePhaseZoneVisuals()

		if phaseMode == "Breaker" then
			if headerTitle then headerTitle.Text = "SUBSTATION BREAKER SURGE" end
			setGoalLine(string.format("Lock %d consecutive hits inside the signal zone to restore breaker power.", phaseHitsRequired))
		elseif phaseMode == "CorePurge" then
			if headerTitle then headerTitle.Text = "ZERO-POINT CORE PURGE" end
			setGoalLine(string.format("Lock %d overdrive hits inside the signal zone to purge 0.0 Hz.", phaseHitsRequired))
		else
			if headerTitle then headerTitle.Text = "PHASE ALIGN: " .. string.upper(phaseStationLabel) end
			setGoalLine(string.format("Lock %d consecutive hits inside the signal zone to prime %s.", phaseHitsRequired, phaseStationLabel))
		end
		showBody("Act3Phase")
	elseif kind == "Act3HitAdvance" then
		AudioController.PlayUiClick(1.25)
		phaseHitIndex = tonumber(payload.hitIndex) or (phaseHitIndex + 1)
		phaseHitsRequired = tonumber(payload.hitsRequired) or phaseHitsRequired
		phaseZoneCenter = tonumber(payload.targetZoneCenter) or 50
		phaseZoneTol = tonumber(payload.targetZoneTol) or phaseZoneTol
		phaseNeedleSpeed = tonumber(payload.needleSpeed) or phaseNeedleSpeed
		activeWindowSec = tonumber(payload.windowSec) or 24
		activeExpiresAt = os.clock() + activeWindowSec
		expiryHandledFor = 0
		needleDir = -needleDir
		lastPhaseInBand = nil
		updatePhaseZoneVisuals()
		showResultLine(tostring(payload.message or "HIT LOCKED"), true, 1.5)
		showStrike(true)
	elseif kind == "Act3PhaseResult" then
		local ok = payload.ok == true
		showResultLine(tostring(payload.message or (if ok then "ALIGNMENT LOCKED" else "ALIGNMENT MISSED")), ok, if ok then nil else 2.2)
		showStrike(ok)
		if ok then
			local doneAid = activeAttemptId
			task.delay(0.6, function()
				if activeKind == "Act3Phase" and activeAttemptId == doneAid then
					ChallengeController.Close(false)
				end
			end)
		elseif payload.resetToHit1 == true then
			phaseHitIndex = 1
			phaseZoneCenter = tonumber(payload.targetZoneCenter) or 50
			phaseZoneTol = tonumber(payload.targetZoneTol) or phaseZoneTol
			phaseNeedleSpeed = tonumber(payload.needleSpeed) or 62
			lastPhaseInBand = nil
			updatePhaseZoneVisuals()
		end
	end
end

function ChallengeController.Init()
	challengeGui = buildChallengeGui()
	do
		local sg = challengeGui :: ScreenGui
		local function bindScale(child: Instance)
			if child.Name == "RZ_DeviceScale" and child:IsA("UIScale") then
				child:GetPropertyChangedSignal("Scale"):Connect(applyCardLayout)
				applyCardLayout()
			end
		end
		for _, ch in ipairs(sg:GetChildren()) do bindScale(ch) end
		sg.ChildAdded:Connect(bindScale)
		sg:GetPropertyChangedSignal("AbsoluteSize"):Connect(applyCardLayout)
		applyCardLayout()
	end

	UiTheme.OnPreferredInputChanged(function(mode: UiTheme.InputMode)
		if refreshInputModeUI then
			refreshInputModeUI(mode)
		end
		applyCardLayout() -- key heights depend on the input mode
		if mode == "Gamepad" and isOpen then
			task.defer(updateGamepadFocus)
		end
	end, true)

	if not ObjectiveChallengeRemote then
		ObjectiveChallengeRemote = Remotes:WaitForChild("ObjectiveChallenge", 10) :: RemoteEvent?
	end
	if ObjectiveChallengeRemote then
		ObjectiveChallengeRemote.OnClientEvent:Connect(handleServerMessage)
	end

	local function onPanelKey(input: InputObject, gp: boolean)
		if not isOpen then return end
		if input.KeyCode == Enum.KeyCode.Escape or input.KeyCode == Enum.KeyCode.Backspace or input.KeyCode == Enum.KeyCode.ButtonB then
			ChallengeController.Close(true)
			return
		end
		if gp then return end

		-- Gamepad: translate controller buttons into the matching keyboard actions
		local key = input.KeyCode
		if input.UserInputType == Enum.UserInputType.Gamepad1 then
			if key == Enum.KeyCode.ButtonA then
				key = if activeKind == "Act2Handshake" and not tutorialOpen then Enum.KeyCode.One else Enum.KeyCode.Space
			elseif key == Enum.KeyCode.ButtonY then
				key = Enum.KeyCode.G
			elseif activeKind == "Act1Tune" then
				if key == Enum.KeyCode.DPadLeft then
					key = Enum.KeyCode.A
				elseif key == Enum.KeyCode.DPadRight then
					key = Enum.KeyCode.D
				elseif key == Enum.KeyCode.DPadUp then
					key = Enum.KeyCode.W
				elseif key == Enum.KeyCode.DPadDown then
					key = Enum.KeyCode.S
				end
			elseif activeKind == "Act2Route" then
				-- Same order as toneGpCodes on the tone buttons: Left, Up, Right, Down = tones 1-4
				if key == Enum.KeyCode.DPadLeft then
					key = Enum.KeyCode.One
				elseif key == Enum.KeyCode.DPadUp then
					key = Enum.KeyCode.Two
				elseif key == Enum.KeyCode.DPadRight then
					key = Enum.KeyCode.Three
				elseif key == Enum.KeyCode.DPadDown then
					key = Enum.KeyCode.Four
				elseif key == Enum.KeyCode.ButtonX then
					key = Enum.KeyCode.X
				end
			elseif activeKind == "Act2Handshake" then
				if key == Enum.KeyCode.ButtonX then
					key = Enum.KeyCode.Two
				end
			elseif activeKind == "Act2Filter" then
				if key == Enum.KeyCode.DPadLeft then
					key = Enum.KeyCode.One
				elseif key == Enum.KeyCode.DPadRight then
					key = Enum.KeyCode.Two
				end
			end
		end

		if tutorialOpen then
			if key == Enum.KeyCode.Space or key == Enum.KeyCode.Return then
				AudioController.PlayUiClick(1.1)
				dismissTutorial(true)
			end
			return
		end

		dipKey(if key == Enum.KeyCode.Return then Enum.KeyCode.Space else key)
		if key == Enum.KeyCode.G then
			if onThrowLureCb then onThrowLureCb() end
			return
		end

		if activeKind == "Act1Tune" then
			local shiftHeld = UserInputService:IsKeyDown(Enum.KeyCode.LeftShift)
				or UserInputService:IsKeyDown(Enum.KeyCode.RightShift)
				or UserInputService:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, Enum.KeyCode.ButtonL1)
			local freqStep = if shiftHeld then 1.0 else 0.2
			local phaseStep = if shiftHeld then 45 else 10
			if key == Enum.KeyCode.A or key == Enum.KeyCode.Left then
				stepFreq(-freqStep)
				return
			elseif key == Enum.KeyCode.D or key == Enum.KeyCode.Right then
				stepFreq(freqStep)
				return
			elseif key == Enum.KeyCode.W or key == Enum.KeyCode.Up then
				stepPhase(phaseStep)
				return
			elseif key == Enum.KeyCode.S or key == Enum.KeyCode.Down then
				stepPhase(-phaseStep)
				return
			end
		elseif activeKind == "Act2Filter" then
			if key == Enum.KeyCode.One then
				submitChannelChoice(1)
				return
			elseif key == Enum.KeyCode.Two then
				submitChannelChoice(2)
				return
			end
		elseif activeKind == "Act2Handshake" then
			if key == Enum.KeyCode.One then
				submitHandshakeDecision("Accept")
				return
			elseif key == Enum.KeyCode.Two then
				submitHandshakeDecision("Reject")
				return
			end
		elseif activeKind == "Act2Route" then
			local toneIdx: number? = nil
			if key == Enum.KeyCode.One then
				toneIdx = 1
			elseif key == Enum.KeyCode.Two then
				toneIdx = 2
			elseif key == Enum.KeyCode.Three then
				toneIdx = 3
			elseif key == Enum.KeyCode.Four then
				toneIdx = 4
			elseif key == Enum.KeyCode.X then
				AudioController.PlayUiClick(0.85)
				table.clear(enteredSeq)
				refreshRouteSlots()
				return
			end
			if toneIdx and #enteredSeq < activePatternLen then
				local tone = Config.RouteTones[toneIdx]
				if tone then
					playSingleTone(tone)
					table.insert(enteredSeq, tone)
					refreshRouteSlots()
					return
				end
			end
		end

		if key == Enum.KeyCode.Space or key == Enum.KeyCode.Return then
			submitActiveChallenge()
		end
	end
	UserInputService.InputBegan:Connect(onPanelKey)

	-- Some panel keys do something else in play, and that got the press first or as well. The tuning keys walked
	-- the player out of the station's range, and the tuner took gamepad X from CLEAR and REJECT. A press goes to
	-- the panel only; a release still passes, so a key held when the panel opened cannot stay down.
	machine.holdPanelKeys = function(kind: ChallengeKind)
		ContextActionService:UnbindAction("RZ_PanelKeys")
		local keys: { Enum.KeyCode } = {}
		if kind == "Act1Tune" then
			keys = {
				Enum.KeyCode.W, Enum.KeyCode.A, Enum.KeyCode.S, Enum.KeyCode.D,
				Enum.KeyCode.Up, Enum.KeyCode.Left, Enum.KeyCode.Down, Enum.KeyCode.Right,
			}
		elseif kind == "Act2Route" or kind == "Act2Handshake" then
			keys = { Enum.KeyCode.ButtonX }
		end
		if #keys == 0 then return end
		ContextActionService:BindActionAtPriority("RZ_PanelKeys", function(_, state, input)
			if state ~= Enum.UserInputState.Begin then return Enum.ContextActionResult.Pass end
			onPanelKey(input, false)
			return Enum.ContextActionResult.Sink
		end, false, Enum.ContextActionPriority.High.Value, table.unpack(keys))
	end

	Shared:GetAttributeChangedSignal("MatchState"):Connect(function()
		local st = tostring(Shared:GetAttribute("MatchState") or "Lobby")
		if st ~= "Act2" then
			cachedPattern = nil
			if onRoutingCodeChangedCb then
				onRoutingCodeChangedCb(nil, nil, false)
			end
		end
		if st == "Lobby" or st == "Ending" then
			ChallengeController.Close(false)
		end
	end)

	localPlayer:GetAttributeChangedSignal("Alive"):Connect(function()
		if localPlayer:GetAttribute("Alive") ~= true then
			ChallengeController.Close(false)
		end
	end)
end

return ChallengeController
