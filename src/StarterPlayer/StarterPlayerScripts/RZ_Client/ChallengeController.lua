--!strict
-- StarterPlayerScripts.RZ_Client.ChallengeController
-- Client UI & interaction controller for Expanded Multi-Stage Objectives (UiTheme v3):
-- Act 1: 3-Band Frequency + Phase Calibration with Deterministic Acoustic Drift
-- Act 2: Panel A Mimic Spoof Filter (2 channels) -> Verified 5/6-Tone HUD Strip -> Console B Sequence + Mimic Handshake Filter
-- Act 3: Multi-Hit Needle Alignment (Substation Breakers 2x, Ordered Phase Consoles 3x, Central Core Purge 3x)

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
local lastFreqChipKey = ""
local lastPhaseChipKey = ""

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
}
local buttonBadges: { ButtonBadgeEntry } = {}

-- Tutorial overlay refs (Paper Archive layer)
local tutorialOverlay: Frame? = nil
local tutTitleLbl: TextLabel? = nil
local tutBodyLbl: TextLabel? = nil
local paperSelectionBox: Frame? = nil

-- Act 1 Tune refs
local scopeStroke: UIStroke? = nil
local targetTolBars: { Frame } = {}
local targetWaveBars: { Frame } = {}
local playerWaveBars: { Frame } = {}
local setTuneMatchMeter: ((number, string?, Color3?) -> ())? = nil
local tuneFreqChipFrame: Frame? = nil
local setTuneFreqChip: ((UiTheme.ChipState, string?) -> ())? = nil
local tunePhaseChipFrame: Frame? = nil
local setTunePhaseChip: ((UiTheme.ChipState, string?) -> ())? = nil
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
local phaseZoneBand: Frame? = nil
local phaseNeedle: Frame? = nil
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

local function bumpZIndex(root: GuiObject, baseZ: number)
	root.ZIndex = baseZ
	for _, desc in ipairs(root:GetDescendants()) do
		if desc:IsA("GuiObject") then
			desc.ZIndex = math.max(desc.ZIndex, baseZ + 1)
		end
	end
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
	if not showBadge then
		lbl.TextXAlignment = Enum.TextXAlignment.Center
		lbl.Position = UDim2.new(0, 8, 0, 0)
		lbl.Size = UDim2.new(1, -16, 1, 0)
		return
	end
	if entry.centeredLabel then
		local inset = entry.badgeWidth + 16
		lbl.TextXAlignment = Enum.TextXAlignment.Center
		lbl.Position = UDim2.new(0, inset, 0, 0)
		lbl.Size = UDim2.new(1, -(inset * 2), 1, 0)
	else
		local rightReserve = entry.badgeWidth + 18
		lbl.TextXAlignment = Enum.TextXAlignment.Left
		lbl.Position = UDim2.new(0, 12, 0, 0)
		lbl.Size = UDim2.new(1, -(12 + rightReserve), 1, 0)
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
		if entry.isPaper then
			stylePaperKeycap(cap)
		end
		return
	end

	local cap = UiTheme.MakeKeycap(host, UiTheme.GetKeyLabel(entry.kbKey))
	cap.AnchorPoint = Vector2.new(1, 0.5)
	cap.Position = UDim2.new(1, 0, 0.5, 0)
	cap.ZIndex = zIndex
	local lbl = cap:FindFirstChild("Label")
	if lbl and lbl:IsA("TextLabel") then lbl.ZIndex = zIndex + 1 end
	if entry.isPaper then
		stylePaperKeycap(cap)
	end
end

local function attachButtonKeyBadge(
	btn: TextButton,
	kbKey: Enum.KeyCode,
	gpKey: Enum.KeyCode?,
	badgeWidth: number?,
	centeredLabel: boolean?,
	isPaper: boolean?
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
	}
	table.insert(buttonBadges, entry)
	populateInputBadge(entry, currentInputMode)
	return host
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
	end
	return b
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

local function styleStatusChip(chipFrame: Frame, text: string, locked: boolean)
	chipFrame.BackgroundColor3 = if locked then PANEL_HI else BG
	chipFrame.BackgroundTransparency = 0.06
	local st = chipFrame:FindFirstChildOfClass("UIStroke")
	if st then
		st.Color = if locked then SIGNAL else STROKE
		st.Thickness = 1
		st.Transparency = 0
	end
	local lbl = chipFrame:FindFirstChild("Label")
	if lbl and lbl:IsA("TextLabel") then
		lbl.Text = text
		lbl.TextColor3 = if locked then SIGNAL else MUTED
	end
end

-- Single Goal / Result line: shows concise body goal at rest, or one short mono line on result/warning.
local function setGoalLine(goalText: string)
	currentGoalText = sanitizeUiText(goalText)
	resultFlashToken += 1
	if goalHeaderLbl then
		goalHeaderLbl.FontFace = UiTheme.FontFaces.Body
		goalHeaderLbl.TextColor3 = BONE
		applyShrinkTruncate(goalHeaderLbl, 12, 14)
		goalHeaderLbl.Text = currentGoalText
	end
end

local function showResultLine(msg: string, isSuccess: boolean, revertAfterSec: number?)
	local clean = sanitizeUiText(msg)
	resultFlashToken += 1
	local tok = resultFlashToken
	if goalHeaderLbl then
		goalHeaderLbl.FontFace = UiTheme.FontFaces.Mono
		goalHeaderLbl.TextColor3 = if isSuccess then SIGNAL else DANGER_TEXT
		applyShrinkTruncate(goalHeaderLbl, 12, 13)
		goalHeaderLbl.Text = string.upper(clean)
	end
	if not isSuccess and rootCard and rootCard.Visible then
		UiTheme.PlayGlitch(rootCard, 0.25)
	end
	if revertAfterSec and revertAfterSec > 0 then
		task.delay(revertAfterSec, function()
			if resultFlashToken == tok and isOpen and goalHeaderLbl then
				goalHeaderLbl.FontFace = UiTheme.FontFaces.Body
				goalHeaderLbl.TextColor3 = BONE
				applyShrinkTruncate(goalHeaderLbl, 12, 14)
				goalHeaderLbl.Text = currentGoalText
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
		tutBodyLbl.Text = sanitizeUiText(body)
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
	activeAttemptId = 0
	if challengeGui then
		if GuiService.SelectedObject and GuiService.SelectedObject:IsDescendantOf(challengeGui) then
			pcall(function() GuiService.SelectedObject = nil end)
		end
		challengeGui.Enabled = false
	end
	CursorController.PopUnlock("Minigame")
	if wasOpen and onStateChangeCb then
		onStateChangeCb(false)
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

local function updateWaveforms(t: number)
	local curTargetFreq, curTargetPhase = getDriftedTargets()
	local freqDiff = playerFreq - curTargetFreq
	local absFreq = math.abs(freqDiff)
	local phaseSigned = signedPhaseDiffDeg(playerPhase, curTargetPhase)
	local absPhase = math.abs(phaseSigned)

	local freqLocked = absFreq <= tuneTolFreq
	local phaseLocked = absPhase <= tuneTolPhase
	local bothLocked = freqLocked and phaseLocked

	local count = #targetWaveBars
	for i = 1, count do
		local x = (i - 1) / math.max(1, count - 1)
		local radTarget = x * curTargetFreq * math.pi * 1.4 + math.rad(curTargetPhase) + t * 2.2
		local radPlayer = x * playerFreq * math.pi * 1.4 + math.rad(playerPhase) + t * 2.2

		local yT = 0.54 + math.sin(radTarget) * 0.34
		local yP = 0.54 + math.sin(radPlayer) * 0.34

		local tolBar = targetTolBars[i]
		local tb = targetWaveBars[i]
		local pb = playerWaveBars[i]
		if tolBar then
			tolBar.Position = UDim2.fromScale(x, yT)
			tolBar.BackgroundColor3 = SIGNAL
			tolBar.BackgroundTransparency = if bothLocked then 0.72 else 0.88
		end
		if tb then
			tb.Position = UDim2.fromScale(x, yT)
			tb.BackgroundColor3 = SIGNAL
		end
		if pb then
			pb.Position = UDim2.fromScale(x, yP)
			pb.BackgroundColor3 = if bothLocked then SIGNAL else BONE
		end
	end

	if scopeStroke then
		scopeStroke.Color = if bothLocked then SIGNAL else STROKE
		scopeStroke.Thickness = 1
		scopeStroke.Transparency = 0
	end

	local freqScore = math.clamp(1 - (absFreq / 3.5), 0, 1)
	local phaseScore = math.clamp(1 - (absPhase / 180), 0, 1)
	local combined = if bothLocked then 1.0 else math.clamp(freqScore * 0.55 + phaseScore * 0.45, 0.04, 0.85)
	if setTuneMatchMeter then
		-- Signal when locked, Bone when near threshold, Muted otherwise (never DangerText/Danger while calmly tuning)
		local meterCol = if bothLocked then SIGNAL elseif combined >= 0.72 then BONE else MUTED
		local valText = if bothLocked then "LOCKED" else string.format("%d%%", math.floor(combined * 100 + 0.5))
		setTuneMatchMeter(combined, valText, meterCol)
	end

	if tuneFreqChipFrame and setTuneFreqChip then
		local fKey: string
		if freqLocked then
			fKey = "OK"
			if lastFreqChipKey ~= fKey then
				lastFreqChipKey = fKey
				setTuneFreqChip("done", "FREQ OK")
			end
		else
			fKey = if freqDiff < 0 then "UP" else "DN"
			if lastFreqChipKey ~= fKey then
				lastFreqChipKey = fKey
				styleStatusChip(
					tuneFreqChipFrame,
					if freqDiff < 0 then "FREQ +" else "FREQ -",
					false
				)
			end
		end
	end

	if tunePhaseChipFrame and setTunePhaseChip then
		local pKey: string
		if phaseLocked then
			pKey = "OK"
			if lastPhaseChipKey ~= pKey then
				lastPhaseChipKey = pKey
				setTunePhaseChip("done", "PHASE OK")
			end
		else
			pKey = if phaseSigned > 0 then "UP" else "DN"
			if lastPhaseChipKey ~= pKey then
				lastPhaseChipKey = pKey
				styleStatusChip(
					tunePhaseChipFrame,
					if phaseSigned > 0 then "PHASE +" else "PHASE -",
					false
				)
			end
		end
	end

	if freqValLbl then
		local driftTag = if tuneDriftFreqAmp > 0 then " DRIFT" else ""
		freqValLbl.Text = string.format("FREQ %.1f / %.1f Hz%s", playerFreq, curTargetFreq, driftTag)
		freqValLbl.TextColor3 = if freqLocked then SIGNAL else BONE
	end
	if phaseValLbl then
		local pDriftTag = if tuneDriftPhaseAmp > 0 then " DRIFT" else ""
		phaseValLbl.Text = string.format("PHASE %03d deg%s", math.floor(playerPhase + 0.5), pDriftTag)
		phaseValLbl.TextColor3 = if phaseLocked then SIGNAL else BONE
	end
	if tuneLockBtn and lastTuneBothLocked ~= bothLocked then
		lastTuneBothLocked = bothLocked
		if bothLocked then
			setButtonText(tuneLockBtn, string.format("LOCK BAND %d/%d", tuneBandIndex, tuneBandsTotal))
			UiTheme.ApplyButton(tuneLockBtn, SIGNAL, { strokeColor = SIGNAL, textColor = SIGNAL, strokeThickness = 1 })
			UiTheme.Pop(tuneLockBtn, 1.03, 0.14)
		else
			setButtonText(tuneLockBtn, string.format("LOCK BAND %d/%d", tuneBandIndex, tuneBandsTotal))
			UiTheme.ApplyButton(tuneLockBtn, nil, { variant = "secondary" })
		end
	end
end

local function getToneColor(tone: string): Color3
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
		toneLbl.Position = UDim2.fromOffset(6, 30)
		toneLbl.Size = UDim2.new(1, -12, 1, -38)
		toneLbl.BackgroundTransparency = 1
		toneLbl.Text = tone
		toneLbl.TextXAlignment = Enum.TextXAlignment.Center
		toneLbl.TextYAlignment = Enum.TextYAlignment.Center
		toneLbl.ZIndex = 37
		toneLbl.FontFace = UiTheme.FontFaces.Header
		toneLbl.TextColor3 = toneCol
		applyShrinkTruncate(toneLbl, 14, if count >= 6 then 22 else 24)
		toneLbl.Parent = chip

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
		numLbl.Position = UDim2.fromOffset(8, 6)
		numLbl.Size = UDim2.new(1, -16, 0, 16)
		numLbl.BackgroundTransparency = 1
		numLbl.Text = tostring(i)
		numLbl.TextXAlignment = Enum.TextXAlignment.Left
		numLbl.ZIndex = 36
		UiTheme.ApplyMono(numLbl, 12, MUTED)
		numLbl.Parent = sl

		local toneLbl = Instance.new("TextLabel")
		toneLbl.Name = "SlotTone"
		toneLbl.Position = UDim2.fromOffset(4, 24)
		toneLbl.Size = UDim2.new(1, -8, 1, -28)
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
	if cachedPattern and #cachedPattern.tones > 0 then
		routeCacheHintLbl.Text = string.format("PINNED: %s", string.upper(cachedPattern.stationId))
		routeCacheHintLbl.TextColor3 = MUTED
		routeCacheHintLbl.Size = UDim2.new(0.36, 0, 1, 0) -- leaves the right side for the pinned tone chips
		routeCacheChipsRow.Visible = true
		for i, tone in ipairs(cachedPattern.tones) do
			local toneCol = getToneColor(tone)
			local chip = UiTheme.MakeChip(routeCacheChipsRow, tone, "done")
			chip.Name = "RemChip_" .. tostring(i)
			chip.LayoutOrder = i
			chip.Size = UDim2.fromOffset(48, 24)
			chip.ZIndex = 36
			styleToneChip(chip, tone, toneCol, BG)
			local lbl = chip:FindFirstChild("Label")
			if lbl and lbl:IsA("TextLabel") then
				lbl.TextSize = 12
				lbl.ZIndex = 37
			end
			-- Compact card: six auto-sized chips would spill left over the PINNED label
			local chipPad = chip:FindFirstChildOfClass("UIPadding")
			if chipPad and cardCompact then
				chipPad.PaddingLeft, chipPad.PaddingRight = UDim.new(0, 4), UDim.new(0, 4)
			end
		end
		local rowLayout = routeCacheChipsRow:FindFirstChildOfClass("UIListLayout")
		if rowLayout then
			rowLayout.Padding = UDim.new(0, if cardCompact then 3 else 5)
		end
	else
		routeCacheHintLbl.Text = "NO CODE PINNED: INSPECT PANEL A FIRST"
		routeCacheHintLbl.TextColor3 = MUTED
		routeCacheHintLbl.Size = UDim2.new(1, -20, 1, 0) -- no chips: use the full bar so the line does not wrap
		routeCacheChipsRow.Visible = false
	end
end

local function refreshRouteSlots()
	local nextIndex = #enteredSeq + 1
	for i = 1, activePatternLen do
		local chip = routeSlotChips[i]
		local v = enteredSeq[i]
		if chip then
			if v then
				local col = getToneColor(v)
				chip.frame.BackgroundColor3 = PANEL
				chip.stroke.Color = col
				chip.stroke.Thickness = 1
				chip.stroke.Transparency = 0
				chip.numLbl.Text = tostring(i)
				chip.numLbl.TextColor3 = MUTED
				chip.toneLbl.Text = v
				chip.toneLbl.TextColor3 = col
			elseif i == nextIndex then
				chip.frame.BackgroundColor3 = PANEL_HI
				chip.stroke.Color = BONE
				chip.stroke.Thickness = 1
				chip.stroke.Transparency = 0
				chip.numLbl.Text = tostring(i)
				chip.numLbl.TextColor3 = BONE
				chip.toneLbl.Text = "..."
				chip.toneLbl.TextColor3 = BONE
			else
				chip.frame.BackgroundColor3 = BG
				chip.stroke.Color = STROKE
				chip.stroke.Thickness = 1
				chip.stroke.Transparency = 0
				chip.numLbl.Text = tostring(i)
				chip.numLbl.TextColor3 = MUTED
				chip.toneLbl.Text = "---"
				chip.toneLbl.TextColor3 = MUTED
			end
		end
	end

	local ready = (#enteredSeq == activePatternLen)
	if routeTransmitBtn then
		if ready then
			setButtonText(routeTransmitBtn, "TRANSMIT CODE")
			UiTheme.ApplyButton(routeTransmitBtn, SIGNAL, { strokeColor = SIGNAL, textColor = SIGNAL, strokeThickness = 1 })
			UiTheme.Pop(routeTransmitBtn, 1.03, 0.14)
		else
			setButtonText(routeTransmitBtn, string.format("TRANSMIT (%d/%d)", #enteredSeq, activePatternLen))
			UiTheme.ApplyButton(routeTransmitBtn, nil, { variant = "secondary" })
		end
	end
end

local function rebuildProgressChips(row: Frame?, currentIdx: number, totalCount: number, prefix: string)
	if not row then return end
	for _, c in ipairs(row:GetChildren()) do
		if c:IsA("GuiObject") then c:Destroy() end
	end
	for i = 1, math.max(1, totalCount) do
		local state: UiTheme.ChipState = if i < currentIdx then "done" elseif i == currentIdx then "active" else "empty"
		local chip = UiTheme.MakeChip(row, string.format("%s%d", prefix, i), state)
		chip.Name = "ProgChip_" .. tostring(i)
		chip.LayoutOrder = i
		chip.Size = UDim2.fromOffset(42, 24)
		chip.ZIndex = 36
		local lbl = chip:FindFirstChild("Label")
		if lbl and lbl:IsA("TextLabel") then lbl.ZIndex = 37 end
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
			AudioController.PlayUiError()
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
			if isDanger then
				echoWarnLbl.Text = string.format("ECHO NEAR %dm  |  NOISE %ddB  |  LURES %d", math.floor(liveEchoDist), noise, stock)
				echoWarnLbl.TextColor3 = DANGER_TEXT
			else
				echoWarnLbl.Text = string.format("ECHO %dm  |  NOISE %ddB  |  LURES %d", math.min(99, math.floor(liveEchoDist)), noise, stock)
				echoWarnLbl.TextColor3 = MUTED
			end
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
			updateWaveforms(t)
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
			phaseNeedle.Position = UDim2.fromScale(needlePos / 100, 0.5)
			local inBand = math.abs(needlePos - phaseZoneCenter) <= phaseZoneTol
			phaseNeedle.BackgroundColor3 = if inBand then SIGNAL else BONE
			if phaseTrackStroke then
				phaseTrackStroke.Color = if inBand then SIGNAL else STROKE
			end
			if phaseLiveLbl then
				if inBand then
					phaseLiveLbl.Text = string.format("HIT %d / %d  IN ZONE", phaseHitIndex, phaseHitsRequired)
					phaseLiveLbl.TextColor3 = SIGNAL
				else
					phaseLiveLbl.Text = string.format("HIT %d / %d", phaseHitIndex, phaseHitsRequired)
					phaseLiveLbl.TextColor3 = MUTED
				end
			end
			if phaseAlignBtn and lastPhaseInBand ~= inBand then
				lastPhaseInBand = inBand
				if inBand then
					setButtonText(phaseAlignBtn, string.format("LOCK HIT %d/%d", phaseHitIndex, phaseHitsRequired))
					UiTheme.ApplyButton(phaseAlignBtn, SIGNAL, { strokeColor = SIGNAL, textColor = SIGNAL, strokeThickness = 1 })
				else
					setButtonText(phaseAlignBtn, string.format("LOCK HIT %d/%d", phaseHitIndex, phaseHitsRequired))
					UiTheme.ApplyButton(phaseAlignBtn, nil, { variant = "secondary" })
				end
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
	dimmer.Size = UDim2.fromScale(1, 1)
	dimmer.BackgroundColor3 = BG
	dimmer.BackgroundTransparency = 0.38
	dimmer.BorderSizePixel = 0
	dimmer.Active = true
	dimmer.ZIndex = 30
	dimmer.Parent = sg

	-- Base Layer: Damaged Facility Terminal Card (680x480 on 1280x720 and up; applyCardLayout switches short
	-- landscape screens such as phones to a compact two-column card)
	local card = Instance.new("Frame")
	card.Name = "ChallengeCard"
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.fromScale(0.5, 0.5)
	card.Size = UDim2.fromOffset(680, 480)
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

	-- Top Header Row (44px): Title + HELP + ABORT [ESC]
	local topRow = Instance.new("Frame")
	topRow.Name = "TopHeaderRow"
	topRow.Size = UDim2.new(1, 0, 0, 44)
	topRow.BackgroundTransparency = 1
	topRow.ZIndex = 33
	topRow.Parent = card

	local hdr = Instance.new("TextLabel")
	hdr.Name = "HeaderTitle"
	hdr.Position = UDim2.fromOffset(0, 0)
	hdr.Size = UDim2.new(1, -238, 1, 0)
	hdr.BackgroundTransparency = 1
	hdr.Text = "ACOUSTIC TUNER"
	hdr.TextXAlignment = Enum.TextXAlignment.Left
	hdr.TextYAlignment = Enum.TextYAlignment.Center
	hdr.ZIndex = 34
	UiTheme.ApplyHeader(hdr, 20, BONE)
	applyShrinkTruncate(hdr, 14, 20)
	hdr.Parent = topRow
	headerTitle = hdr

	local helpBtn = makeTerminalButton(
		topRow,
		"Btn_Help",
		"HELP",
		"secondary",
		UDim2.fromOffset(78, 44),
		UDim2.new(1, -228, 0, 0),
		14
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
		topRow,
		"Btn_Abort",
		"ABORT",
		"danger",
		UDim2.fromOffset(142, 44),
		UDim2.new(1, -142, 0, 0),
		14
	)
	attachButtonKeyBadge(abortBtn, Enum.KeyCode.Escape, Enum.KeyCode.ButtonB, 46, false, false)
	abortBtn.Activated:Connect(function()
		AudioController.PlayUiClick(0.9)
		ChallengeController.Close(true)
	end)

	-- Compact Echo / Noise / Lures Mono Line + Small Secondary THROW LURE Button (44px touch-safe)
	local sStrip = Instance.new("Frame")
	sStrip.Name = "SafetyStrip"
	sStrip.Position = UDim2.fromOffset(0, 50)
	sStrip.Size = UDim2.new(1, 0, 0, 44)
	sStrip.BackgroundTransparency = 1
	sStrip.ZIndex = 33
	sStrip.Parent = card

	local warnLbl = Instance.new("TextLabel")
	warnLbl.Name = "EchoStatus"
	warnLbl.Position = UDim2.fromOffset(0, 0)
	warnLbl.Size = UDim2.new(1, -166, 1, 0)
	warnLbl.BackgroundTransparency = 1
	warnLbl.Text = "ECHO 99m  |  NOISE 0dB  |  LURES 0"
	warnLbl.TextXAlignment = Enum.TextXAlignment.Left
	warnLbl.TextYAlignment = Enum.TextYAlignment.Center
	warnLbl.ZIndex = 35
	UiTheme.ApplyMono(warnLbl, 13, MUTED)
	applyShrinkTruncate(warnLbl, 12, 13)
	warnLbl.Parent = sStrip
	echoWarnLbl = warnLbl

	local lureBtn = makeTerminalButton(
		sStrip,
		"Btn_QuickLure",
		"THROW LURE",
		"secondary",
		UDim2.fromOffset(156, 44),
		UDim2.new(1, -156, 0, 0),
		13
	)
	attachButtonKeyBadge(lureBtn, Enum.KeyCode.G, Enum.KeyCode.ButtonY, 34, false, false)
	lureBtn.Activated:Connect(function()
		if onThrowLureCb then onThrowLureCb() end
	end)

	-- Flat 3px Signal Window Timer Hairline (no rounded corners, no gradient)
	local tBg = Instance.new("Frame")
	tBg.Name = "TimerTrack"
	tBg.Position = UDim2.fromOffset(0, 99)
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
	goalBar.Position = UDim2.fromOffset(0, 108)
	goalBar.Size = UDim2.new(1, 0, 0, 28)
	goalBar.BackgroundTransparency = 1
	goalBar.ZIndex = 33
	goalBar.Parent = card

	local gLbl = Instance.new("TextLabel")
	gLbl.Name = "GoalText"
	gLbl.Position = UDim2.fromOffset(0, 0)
	gLbl.Size = UDim2.fromScale(1, 1)
	gLbl.BackgroundTransparency = 1
	gLbl.Text = "Match the target signal."
	gLbl.TextXAlignment = Enum.TextXAlignment.Left
	gLbl.TextYAlignment = Enum.TextYAlignment.Center
	gLbl.ZIndex = 35
	UiTheme.ApplyBody(gLbl, 14, BONE)
	applyShrinkTruncate(gLbl, 12, 14)
	gLbl.Parent = goalBar
	goalHeaderLbl = gLbl

	-- Inner body region: 644 x 308 (452 - 144)
	local BODY_Y = 144

	-- === BODY 1: ACT 1 FREQUENCY TUNING ===
	local tb = Instance.new("Frame")
	tb.Name = "Act1TuneBody"
	tb.Position = UDim2.fromOffset(0, BODY_Y)
	tb.Size = UDim2.new(1, 0, 1, -BODY_Y)
	tb.BackgroundTransparency = 1
	tb.Visible = false
	tb.ZIndex = 33
	tb.Parent = card
	tuneBody = tb

	local scope = Instance.new("Frame")
	scope.Name = "Oscilloscope"
	scope.Size = UDim2.new(1, 0, 0, 104)
	scope.ClipsDescendants = true
	scope.ZIndex = 34
	scope.Parent = tb
	UiTheme.ApplyPanel(scope, {
		bg = BG,
		cornerRadius = 2,
		strokeColor = STROKE,
		strokeThickness = 1,
		transparency = 0,
	})
	scopeStroke = scope:FindFirstChildOfClass("UIStroke")

	local centerLine = Instance.new("Frame")
	centerLine.Position = UDim2.fromScale(0, 0.54)
	centerLine.Size = UDim2.new(1, 0, 0, 1)
	centerLine.BackgroundColor3 = STROKE
	centerLine.BackgroundTransparency = 0.45
	centerLine.BorderSizePixel = 0
	centerLine.ZIndex = 34
	centerLine.Parent = scope

	for _, yGrid in ipairs({ 0.24, 0.84 }) do
		local gLine = Instance.new("Frame")
		gLine.Position = UDim2.fromScale(0, yGrid)
		gLine.Size = UDim2.new(1, 0, 0, 1)
		gLine.BackgroundColor3 = STROKE
		gLine.BackgroundTransparency = 0.72
		gLine.BorderSizePixel = 0
		gLine.ZIndex = 34
		gLine.Parent = scope
	end

	local legend = Instance.new("TextLabel")
	legend.Position = UDim2.fromOffset(10, 4)
	legend.Size = UDim2.new(1, -20, 0, 16)
	legend.BackgroundTransparency = 1
	legend.Text = "TARGET: SIGNAL  |  YOURS: BONE"
	legend.TextXAlignment = Enum.TextXAlignment.Right
	legend.ZIndex = 38
	UiTheme.ApplyMono(legend, 12, MUTED)
	applyShrinkTruncate(legend, 12, 12)
	legend.Parent = scope

	table.clear(targetTolBars)
	table.clear(targetWaveBars)
	table.clear(playerWaveBars)
	for _ = 1, 28 do
		local tol = Instance.new("Frame")
		tol.AnchorPoint = Vector2.new(0.5, 0.5)
		tol.Size = UDim2.fromOffset(14, 22)
		tol.BackgroundColor3 = SIGNAL
		tol.BackgroundTransparency = 0.88
		tol.BorderSizePixel = 0
		tol.ZIndex = 35
		tol.Parent = scope
		table.insert(targetTolBars, tol)

		local tDot = Instance.new("Frame")
		tDot.AnchorPoint = Vector2.new(0.5, 0.5)
		tDot.Size = UDim2.fromOffset(6, 6)
		tDot.BackgroundColor3 = SIGNAL
		tDot.BackgroundTransparency = 0.15
		tDot.BorderSizePixel = 0
		tDot.ZIndex = 36
		tDot.Parent = scope
		table.insert(targetWaveBars, tDot)

		local pDot = Instance.new("Frame")
		pDot.AnchorPoint = Vector2.new(0.5, 0.5)
		pDot.Size = UDim2.fromOffset(8, 8)
		pDot.BackgroundColor3 = BONE
		pDot.BorderSizePixel = 0
		pDot.ZIndex = 37
		pDot.Parent = scope
		table.insert(playerWaveBars, pDot)
	end

	-- Signal Match Meter + Compact Freq / Phase Status Chips
	local liveRow = Instance.new("Frame")
	liveRow.Position = UDim2.fromOffset(0, 112)
	liveRow.Size = UDim2.new(1, 0, 0, 38)
	liveRow.BackgroundTransparency = 1
	liveRow.ZIndex = 34
	liveRow.Parent = tb

	local meterFrame, setMeterFn = UiTheme.MakeMeter(liveRow, "TuneMatchMeter", "SIGNAL MATCH", SIGNAL)
	meterFrame.Size = UDim2.new(0.54, 0, 0, 36)
	meterFrame.Position = UDim2.fromOffset(0, 1)
	bumpZIndex(meterFrame, 35)
	setTuneMatchMeter = setMeterFn

	-- Verified playtest element: thin 2 px lock threshold at 86% on SIGNAL MATCH track
	local meterTrack = meterFrame:FindFirstChild("Track")
	if meterTrack and meterTrack:IsA("Frame") then
		local lockMark = Instance.new("Frame")
		lockMark.Name = "LockThreshold"
		lockMark.AnchorPoint = Vector2.new(0.5, 0)
		lockMark.Position = UDim2.fromScale(0.86, 0)
		lockMark.Size = UDim2.new(0, 2, 1, 0)
		lockMark.BackgroundColor3 = BONE
		lockMark.BackgroundTransparency = 0.15
		lockMark.BorderSizePixel = 0
		lockMark.ZIndex = 37
		lockMark.Parent = meterTrack
	end

	local fChip, setFChip = UiTheme.MakeChip(liveRow, "FREQ +", "empty")
	fChip.Name = "FreqStatusChip"
	fChip.AutomaticSize = Enum.AutomaticSize.None
	fChip.Position = UDim2.new(0.56, 0, 0, 5)
	fChip.Size = UDim2.new(0.21, 0, 0, 28)
	fChip.ZIndex = 35
	local fChipLbl = fChip:FindFirstChild("Label")
	if fChipLbl and fChipLbl:IsA("TextLabel") then
		fChipLbl.Size = UDim2.fromScale(1, 1)
		fChipLbl.AutomaticSize = Enum.AutomaticSize.None
		applyShrinkTruncate(fChipLbl, 12, 13)
		fChipLbl.ZIndex = 36
	end
	tuneFreqChipFrame = fChip
	setTuneFreqChip = setFChip

	local pChip, setPChip = UiTheme.MakeChip(liveRow, "PHASE +", "empty")
	pChip.Name = "PhaseStatusChip"
	pChip.AutomaticSize = Enum.AutomaticSize.None
	pChip.Position = UDim2.new(0.79, 0, 0, 5)
	pChip.Size = UDim2.new(0.21, 0, 0, 28)
	pChip.ZIndex = 35
	local pChipLbl = pChip:FindFirstChild("Label")
	if pChipLbl and pChipLbl:IsA("TextLabel") then
		pChipLbl.Size = UDim2.fromScale(1, 1)
		pChipLbl.AutomaticSize = Enum.AutomaticSize.None
		applyShrinkTruncate(pChipLbl, 12, 13)
		pChipLbl.ZIndex = 36
	end
	tunePhaseChipFrame = pChip
	setTunePhaseChip = setPChip

	-- Frequency Controls Row (44px touch-safe buttons, A / D keycaps on -0.2 / +0.2)
	local fRow = Instance.new("Frame")
	fRow.Name = "FreqRow"
	fRow.Position = UDim2.fromOffset(0, 158)
	fRow.Size = UDim2.new(1, 0, 0, 44)
	fRow.BackgroundTransparency = 1
	fRow.ZIndex = 34
	fRow.Parent = tb

	local fLbl = Instance.new("TextLabel")
	fLbl.Size = UDim2.new(0, 228, 1, 0)
	fLbl.BackgroundTransparency = 1
	fLbl.Text = "FREQ 2.0 / 4.5 Hz"
	fLbl.TextXAlignment = Enum.TextXAlignment.Left
	fLbl.TextYAlignment = Enum.TextYAlignment.Center
	fLbl.ZIndex = 35
	UiTheme.ApplyMono(fLbl, 14, BONE)
	applyShrinkTruncate(fLbl, 12, 14)
	fLbl.Parent = fRow
	freqValLbl = fLbl

	local fBtns = Instance.new("Frame")
	fBtns.Name = "FreqButtons"
	fBtns.AnchorPoint = Vector2.new(1, 0)
	fBtns.Position = UDim2.new(1, 0, 0, 0)
	fBtns.Size = UDim2.new(0, 404, 1, 0)
	fBtns.BackgroundTransparency = 1
	fBtns.ZIndex = 34
	fBtns.Parent = fRow
	local fBtnsLay = Instance.new("UIListLayout")
	fBtnsLay.FillDirection = Enum.FillDirection.Horizontal
	fBtnsLay.HorizontalAlignment = Enum.HorizontalAlignment.Right
	fBtnsLay.VerticalAlignment = Enum.VerticalAlignment.Center
	fBtnsLay.Padding = UDim.new(0, 8)
	fBtnsLay.SortOrder = Enum.SortOrder.LayoutOrder
	fBtnsLay.Parent = fBtns

	local freqSpecs = {
		{ name = "Btn_FreqDownBig", text = "-1.0", delta = -1.0, w = 82, kb = nil, gp = nil },
		{ name = "Btn_FreqDown", text = "-0.2", delta = -0.2, w = 108, kb = Enum.KeyCode.A, gp = Enum.KeyCode.DPadLeft },
		{ name = "Btn_FreqUp", text = "+0.2", delta = 0.2, w = 108, kb = Enum.KeyCode.D, gp = Enum.KeyCode.DPadRight },
		{ name = "Btn_FreqUpBig", text = "+1.0", delta = 1.0, w = 82, kb = nil, gp = nil },
	}
	for idx, sp in ipairs(freqSpecs) do
		local btn = makeTerminalButton(fBtns, sp.name, sp.text, "secondary", UDim2.fromOffset(sp.w, 44), nil, 14)
		btn.LayoutOrder = idx
		local l = btn:FindFirstChild("Label")
		if l and l:IsA("TextLabel") then
			l.FontFace = UiTheme.FontFaces.Mono
		end
		if sp.kb then
			attachButtonKeyBadge(btn, sp.kb, sp.gp, 32, false, false)
		end
		btn.Activated:Connect(function() stepFreq(sp.delta) end)
	end

	-- Phase Controls Row (44px touch-safe buttons, S / W keycaps on -10 / +10)
	local pRow = Instance.new("Frame")
	pRow.Name = "PhaseRow"
	pRow.Position = UDim2.fromOffset(0, 208)
	pRow.Size = UDim2.new(1, 0, 0, 44)
	pRow.BackgroundTransparency = 1
	pRow.ZIndex = 34
	pRow.Parent = tb

	local pLbl = Instance.new("TextLabel")
	pLbl.Size = UDim2.new(0, 228, 1, 0)
	pLbl.BackgroundTransparency = 1
	pLbl.Text = "PHASE 060 deg"
	pLbl.TextXAlignment = Enum.TextXAlignment.Left
	pLbl.TextYAlignment = Enum.TextYAlignment.Center
	pLbl.ZIndex = 35
	UiTheme.ApplyMono(pLbl, 14, BONE)
	applyShrinkTruncate(pLbl, 12, 14)
	pLbl.Parent = pRow
	phaseValLbl = pLbl

	local pBtns = Instance.new("Frame")
	pBtns.Name = "PhaseButtons"
	pBtns.AnchorPoint = Vector2.new(1, 0)
	pBtns.Position = UDim2.new(1, 0, 0, 0)
	pBtns.Size = UDim2.new(0, 404, 1, 0)
	pBtns.BackgroundTransparency = 1
	pBtns.ZIndex = 34
	pBtns.Parent = pRow
	local pBtnsLay = Instance.new("UIListLayout")
	pBtnsLay.FillDirection = Enum.FillDirection.Horizontal
	pBtnsLay.HorizontalAlignment = Enum.HorizontalAlignment.Right
	pBtnsLay.VerticalAlignment = Enum.VerticalAlignment.Center
	pBtnsLay.Padding = UDim.new(0, 8)
	pBtnsLay.SortOrder = Enum.SortOrder.LayoutOrder
	pBtnsLay.Parent = pBtns

	local phaseSpecs = {
		{ name = "Btn_PhaseDownBig", text = "-45", delta = -45, w = 82, kb = nil, gp = nil },
		{ name = "Btn_PhaseDown", text = "-10", delta = -10, w = 108, kb = Enum.KeyCode.S, gp = Enum.KeyCode.DPadDown },
		{ name = "Btn_PhaseUp", text = "+10", delta = 10, w = 108, kb = Enum.KeyCode.W, gp = Enum.KeyCode.DPadUp },
		{ name = "Btn_PhaseUpBig", text = "+45", delta = 45, w = 82, kb = nil, gp = nil },
	}
	for idx, sp in ipairs(phaseSpecs) do
		local btn = makeTerminalButton(pBtns, sp.name, sp.text, "secondary", UDim2.fromOffset(sp.w, 44), nil, 14)
		btn.LayoutOrder = idx
		local l = btn:FindFirstChild("Label")
		if l and l:IsA("TextLabel") then
			l.FontFace = UiTheme.FontFaces.Mono
		end
		if sp.kb then
			attachButtonKeyBadge(btn, sp.kb, sp.gp, 32, false, false)
		end
		btn.Activated:Connect(function() stepPhase(sp.delta) end)
	end

	local lockBtn = makeTerminalButton(tb, "Btn_LockFrequency", "LOCK BAND", "secondary", UDim2.new(1, 0, 0, 48), UDim2.new(0, 0, 1, -48), 16)
	attachButtonKeyBadge(lockBtn, Enum.KeyCode.Space, Enum.KeyCode.ButtonA, 58, true, false)
	lockBtn.Activated:Connect(submitActiveChallenge)
	tuneLockBtn = lockBtn

	-- === BODY 2F: ACT 2 PANEL A MIMIC FILTER ===
	local fltB = Instance.new("Frame")
	fltB.Name = "Act2FilterBody"
	fltB.Position = UDim2.fromOffset(0, BODY_Y)
	fltB.Size = UDim2.new(1, 0, 1, -BODY_Y)
	fltB.BackgroundTransparency = 1
	fltB.Visible = false
	fltB.ZIndex = 33
	fltB.Parent = card
	filterBody = fltB

	table.clear(filterChannels)
	for chIdx = 1, 2 do
		local chCard = Instance.new("Frame")
		chCard.Name = "ChannelCard_" .. tostring(chIdx)
		chCard.Position = UDim2.fromOffset(0, (chIdx - 1) * 160)
		chCard.Size = UDim2.new(1, 0, 0, 148)
		chCard.ZIndex = 34
		chCard.Parent = fltB
		UiTheme.ApplyPanel(chCard, {
			bg = BG,
			cornerRadius = 2,
			strokeColor = STROKE,
			strokeThickness = 1,
			transparency = 0.04,
		})

		local telLbl = Instance.new("TextLabel")
		telLbl.Position = UDim2.fromOffset(14, 10)
		telLbl.Size = UDim2.new(1, -28, 0, 22)
		telLbl.BackgroundTransparency = 1
		telLbl.Text = "CH " .. tostring(chIdx)
		telLbl.TextXAlignment = Enum.TextXAlignment.Left
		telLbl.TextYAlignment = Enum.TextYAlignment.Center
		telLbl.ZIndex = 36
		UiTheme.ApplyMono(telLbl, 14, BONE)
		applyShrinkTruncate(telLbl, 12, 14)
		telLbl.Parent = chCard

		local row = Instance.new("Frame")
		row.Position = UDim2.fromOffset(14, 38)
		row.Size = UDim2.new(1, -28, 0, 48)
		row.BackgroundTransparency = 1
		row.ZIndex = 35
		row.Parent = chCard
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
			UDim2.new(1, -28, 0, 44),
			UDim2.fromOffset(14, 94),
			15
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
	patB.Size = UDim2.new(1, 0, 1, -BODY_Y)
	patB.BackgroundTransparency = 1
	patB.Visible = false
	patB.ZIndex = 33
	patB.Parent = card
	patternBody = patB

	local patChipsRow = Instance.new("Frame")
	patChipsRow.Name = "PatternChipsRow"
	patChipsRow.Position = UDim2.fromOffset(0, 20)
	patChipsRow.Size = UDim2.new(1, 0, 0, 136)
	patChipsRow.BackgroundTransparency = 1
	patChipsRow.ZIndex = 34
	patChipsRow.Parent = patB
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
	attachButtonKeyBadge(gotItBtn, Enum.KeyCode.Space, Enum.KeyCode.ButtonA, 58, true, false)
	gotItBtn.Activated:Connect(function()
		AudioController.PlayUiClick(1.0)
		ChallengeController.Close(false)
	end)

	-- === BODY 2B: ACT 2 ROUTING CONSOLE B KEYPAD ===
	local rtB = Instance.new("Frame")
	rtB.Name = "Act2RouteBody"
	rtB.Position = UDim2.fromOffset(0, BODY_Y)
	rtB.Size = UDim2.new(1, 0, 1, -BODY_Y)
	rtB.BackgroundTransparency = 1
	rtB.Visible = false
	rtB.ZIndex = 33
	rtB.Parent = card
	routeBody = rtB

	local cacheBar = Instance.new("Frame")
	cacheBar.Name = "CacheReminderBar"
	cacheBar.Position = UDim2.fromOffset(0, 0)
	cacheBar.Size = UDim2.new(1, 0, 0, 34)
	cacheBar.ZIndex = 34
	cacheBar.Parent = rtB
	UiTheme.ApplyPanel(cacheBar, {
		bg = BG,
		cornerRadius = 2,
		strokeColor = STROKE,
		strokeThickness = 1,
		transparency = 0.08,
	})

	local cacheLbl = Instance.new("TextLabel")
	cacheLbl.Position = UDim2.fromOffset(10, 0)
	cacheLbl.Size = UDim2.new(0.36, 0, 1, 0)
	cacheLbl.BackgroundTransparency = 1
	cacheLbl.Text = "PINNED:"
	cacheLbl.TextXAlignment = Enum.TextXAlignment.Left
	cacheLbl.TextYAlignment = Enum.TextYAlignment.Center
	cacheLbl.ZIndex = 36
	UiTheme.ApplyMono(cacheLbl, 13, MUTED)
	applyShrinkTruncate(cacheLbl, 12, 13)
	cacheLbl.Parent = cacheBar
	routeCacheHintLbl = cacheLbl

	local remRow = Instance.new("Frame")
	remRow.AnchorPoint = Vector2.new(1, 0.5)
	remRow.Position = UDim2.new(1, -10, 0.5, 0)
	remRow.Size = UDim2.new(0.62, 0, 0, 24)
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
	slotsRow.Position = UDim2.fromOffset(0, 46)
	slotsRow.Size = UDim2.new(1, 0, 0, 88)
	slotsRow.BackgroundTransparency = 1
	slotsRow.ZIndex = 34
	slotsRow.Parent = rtB
	routeSlotsContainer = slotsRow
	local sLayout = Instance.new("UIListLayout")
	sLayout.FillDirection = Enum.FillDirection.Horizontal
	sLayout.SortOrder = Enum.SortOrder.LayoutOrder
	sLayout.Padding = UDim.new(0, 6)
	sLayout.Parent = slotsRow

	local toneRow = Instance.new("Frame")
	toneRow.Name = "ToneButtonsRow"
	toneRow.Position = UDim2.fromOffset(0, 152)
	toneRow.Size = UDim2.new(1, 0, 0, 64)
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
		local toneCol = getToneColor(tone)
		local tbBtn = makeTerminalButton(toneRow, "Btn_Tone_" .. tone, tone, "secondary", UDim2.new(0.25, -6, 0, 64), nil, 18)
		tbBtn.LayoutOrder = idx
		UiTheme.ApplyButton(tbBtn, toneCol, {
			strokeColor = toneCol,
			textColor = toneCol,
			strokeThickness = 1,
		})
		attachButtonKeyBadge(tbBtn, toneKeyCodes[idx] or Enum.KeyCode.One, toneGpCodes[idx], 32, false, false)
		tbBtn.Activated:Connect(function()
			if #enteredSeq >= activePatternLen then return end
			playSingleTone(tone)
			table.insert(enteredSeq, tone)
			refreshRouteSlots()
		end)
	end

	local clearBtn = makeTerminalButton(rtB, "Btn_ClearSeq", "CLEAR", "secondary", UDim2.new(0.28, -5, 0, 48), UDim2.new(0, 0, 1, -48), 15)
	attachButtonKeyBadge(clearBtn, Enum.KeyCode.X, Enum.KeyCode.ButtonX, 34, false, false)
	clearBtn.Activated:Connect(function()
		AudioController.PlayUiClick(0.85)
		table.clear(enteredSeq)
		refreshRouteSlots()
	end)

	local transmitBtn = makeTerminalButton(rtB, "Btn_TransmitSeq", "TRANSMIT CODE", "secondary", UDim2.new(0.72, -5, 0, 48), UDim2.new(0.28, 5, 1, -48), 16)
	attachButtonKeyBadge(transmitBtn, Enum.KeyCode.Space, Enum.KeyCode.ButtonA, 58, true, false)
	transmitBtn.Activated:Connect(submitActiveChallenge)
	routeTransmitBtn = transmitBtn

	-- === BODY 2H: ACT 2 CONSOLE B MIMIC HANDSHAKE FILTER ===
	local hsB = Instance.new("Frame")
	hsB.Name = "Act2HandshakeBody"
	hsB.Position = UDim2.fromOffset(0, BODY_Y)
	hsB.Size = UDim2.new(1, 0, 1, -BODY_Y)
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
	UiTheme.ApplyMono(hsCount, 14, MUTED)
	applyShrinkTruncate(hsCount, 12, 14)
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

	local hsCard = Instance.new("Frame")
	hsCard.Position = UDim2.fromOffset(0, 38)
	hsCard.Size = UDim2.new(1, 0, 0, 206)
	hsCard.ZIndex = 34
	hsCard.Parent = hsB
	UiTheme.ApplyPanel(hsCard, {
		bg = BG,
		cornerRadius = 2,
		strokeColor = STROKE,
		strokeThickness = 1,
		transparency = 0,
	})

	local hTone = UiTheme.MakeChip(hsCard, "TONE: MID", "done")
	hTone.Name = "ToneBadge"
	hTone.AnchorPoint = Vector2.new(0.5, 0)
	hTone.Position = UDim2.new(0.5, 0, 0, 20)
	hTone.Size = UDim2.fromOffset(156, 30)
	hTone.ZIndex = 36
	local hToneLbl = hTone:FindFirstChild("Label")
	if hToneLbl and hToneLbl:IsA("TextLabel") then
		hToneLbl.TextSize = 14
		hToneLbl.ZIndex = 37
	end
	hsToneBadge = hTone

	local hHz = Instance.new("TextLabel")
	hHz.Position = UDim2.fromOffset(16, 64)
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
	hTel.Position = UDim2.fromOffset(18, 130)
	hTel.Size = UDim2.new(1, -36, 0, 56)
	hTel.BackgroundTransparency = 1
	hTel.Text = "PHASE: 0 deg SYNC | CARRIER VALID"
	hTel.TextWrapped = true
	hTel.TextXAlignment = Enum.TextXAlignment.Center
	hTel.TextYAlignment = Enum.TextYAlignment.Center
	hTel.ZIndex = 36
	UiTheme.ApplyMono(hTel, 14, MUTED)
	local hTelSize = Instance.new("UITextSizeConstraint")
	hTelSize.MinTextSize = 12
	hTelSize.MaxTextSize = 14
	hTelSize.Parent = hTel
	hTel.Parent = hsCard
	hsTelemetryLbl = hTel

	local acceptBtn = makeTerminalButton(hsB, "Btn_HsAccept", "ACCEPT", "primary", UDim2.new(0.5, -5, 0, 48), UDim2.new(0, 0, 1, -48), 16)
	attachButtonKeyBadge(acceptBtn, Enum.KeyCode.One, Enum.KeyCode.ButtonA, 34, true, false)
	acceptBtn.Activated:Connect(function()
		submitHandshakeDecision("Accept")
	end)

	local rejectBtn = makeTerminalButton(hsB, "Btn_HsReject", "REJECT", "danger", UDim2.new(0.5, -5, 0, 48), UDim2.new(0.5, 5, 1, -48), 16)
	attachButtonKeyBadge(rejectBtn, Enum.KeyCode.Two, Enum.KeyCode.ButtonX, 34, true, false)
	rejectBtn.Activated:Connect(function()
		submitHandshakeDecision("Reject")
	end)

	-- === BODY 3: ACT 3 MULTI-HIT PHASE ALIGNMENT ===
	local phB = Instance.new("Frame")
	phB.Name = "Act3PhaseBody"
	phB.Position = UDim2.fromOffset(0, BODY_Y)
	phB.Size = UDim2.new(1, 0, 1, -BODY_Y)
	phB.BackgroundTransparency = 1
	phB.Visible = false
	phB.ZIndex = 33
	phB.Parent = card
	phaseBody = phB

	local phTopRow = Instance.new("Frame")
	phTopRow.Position = UDim2.fromOffset(0, 8)
	phTopRow.Size = UDim2.new(1, 0, 0, 28)
	phTopRow.BackgroundTransparency = 1
	phTopRow.ZIndex = 34
	phTopRow.Parent = phB

	local phLive = Instance.new("TextLabel")
	phLive.Size = UDim2.new(0.62, 0, 1, 0)
	phLive.BackgroundTransparency = 1
	phLive.Text = "HIT 1 / 3"
	phLive.TextXAlignment = Enum.TextXAlignment.Left
	phLive.TextYAlignment = Enum.TextYAlignment.Center
	phLive.ZIndex = 35
	UiTheme.ApplyMono(phLive, 14, MUTED)
	applyShrinkTruncate(phLive, 12, 14)
	phLive.Parent = phTopRow
	phaseLiveLbl = phLive

	local phProgRow = Instance.new("Frame")
	phProgRow.AnchorPoint = Vector2.new(1, 0.5)
	phProgRow.Position = UDim2.new(1, 0, 0.5, 0)
	phProgRow.Size = UDim2.new(0.38, 0, 0, 24)
	phProgRow.BackgroundTransparency = 1
	phProgRow.ZIndex = 35
	phProgRow.Parent = phTopRow
	local phProgLay = Instance.new("UIListLayout")
	phProgLay.FillDirection = Enum.FillDirection.Horizontal
	phProgLay.HorizontalAlignment = Enum.HorizontalAlignment.Right
	phProgLay.VerticalAlignment = Enum.VerticalAlignment.Center
	phProgLay.Padding = UDim.new(0, 6)
	phProgLay.SortOrder = Enum.SortOrder.LayoutOrder
	phProgLay.Parent = phProgRow
	phaseHitChipsRow = phProgRow

	local track = Instance.new("Frame")
	track.Name = "PhaseTrack"
	track.Position = UDim2.fromOffset(0, 52)
	track.Size = UDim2.new(1, 0, 0, 144)
	track.ZIndex = 34
	track.Parent = phB
	UiTheme.ApplyPanel(track, {
		bg = BG,
		cornerRadius = 2,
		strokeColor = STROKE,
		strokeThickness = 1,
		transparency = 0,
	})
	phaseTrackStroke = track:FindFirstChildOfClass("UIStroke")

	local trackMid = Instance.new("Frame")
	trackMid.Position = UDim2.fromScale(0, 0.5)
	trackMid.Size = UDim2.new(1, 0, 0, 1)
	trackMid.BackgroundColor3 = STROKE
	trackMid.BackgroundTransparency = 0.45
	trackMid.BorderSizePixel = 0
	trackMid.ZIndex = 34
	trackMid.Parent = track

	local band = Instance.new("Frame")
	band.Name = "TargetBand"
	band.AnchorPoint = Vector2.new(0, 0)
	band.Position = UDim2.fromScale(0.32, 0)
	band.Size = UDim2.fromScale(0.36, 1)
	band.BackgroundColor3 = SIGNAL
	band.BackgroundTransparency = 0.84
	band.BorderSizePixel = 0
	band.ZIndex = 35
	band.Parent = track
	makeStroke(band, SIGNAL, 1, 0)
	phaseZoneBand = band

	local bandLbl = Instance.new("TextLabel")
	bandLbl.Size = UDim2.fromScale(1, 1)
	bandLbl.BackgroundTransparency = 1
	bandLbl.Text = "LOCK ZONE"
	bandLbl.TextTransparency = 0.25
	bandLbl.ZIndex = 36
	UiTheme.ApplyMono(bandLbl, 12, SIGNAL)
	applyShrinkTruncate(bandLbl, 12, 12)
	bandLbl.Parent = band

	local needle = Instance.new("Frame")
	needle.Name = "PhaseNeedle"
	needle.AnchorPoint = Vector2.new(0.5, 0.5)
	needle.Position = UDim2.fromScale(0.5, 0.5)
	needle.Size = UDim2.new(0, 4, 1, 6)
	needle.BackgroundColor3 = BONE
	needle.BorderSizePixel = 0
	needle.ZIndex = 38
	needle.Parent = track
	phaseNeedle = needle

	local alignBtn = makeTerminalButton(phB, "Btn_AlignPhase", "LOCK HIT", "secondary", UDim2.new(1, 0, 0, 48), UDim2.new(0, 0, 1, -48), 16)
	attachButtonKeyBadge(alignBtn, Enum.KeyCode.Space, Enum.KeyCode.ButtonA, 58, true, false)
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
	tBody.Size = UDim2.new(1, 0, 1, -118)
	tBody.BackgroundTransparency = 1
	tBody.Text = ""
	tBody.TextWrapped = true
	tBody.TextXAlignment = Enum.TextXAlignment.Left
	tBody.TextYAlignment = Enum.TextYAlignment.Top
	tBody.TextSize = 15
	tBody.LineHeight = 1.3
	tBody.ZIndex = 52
	local tBodyConstraint = Instance.new("UITextSizeConstraint")
	tBodyConstraint.MinTextSize = 13
	tBodyConstraint.MaxTextSize = 16
	tBodyConstraint.Parent = tBody
	tBody.Parent = tutOv
	tutBodyLbl = tBody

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

	attachButtonKeyBadge(tutBtn, Enum.KeyCode.Space, Enum.KeyCode.ButtonA, 58, true, true)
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
-- The card is built on a 480-unit-tall canvas. When that does not fit the screen at the gui's
-- current scale (phones in landscape), the card widens to 96% of the screen, the header stack
-- (title, HELP/ABORT, echo status, quick lure, timer, goal) becomes a left column, and the active
-- body takes the full height on the right. Body rows keep their offsets; only the few that would
-- collide in ~300 units are moved. Every touched property is restored when the card fits again.

local COMPACT_HEADER_W = 220
local COMPACT_GAP = 12
local COMPACT_MARGIN_PX = 12

type SavedProps = { Position: UDim2, Size: UDim2, AnchorPoint: Vector2 }
local designProps: { [GuiObject]: SavedProps } = setmetatable({}, { __mode = "k" }) :: any
local designText: { [TextLabel]: { wrapped: boolean, yAlign: Enum.TextYAlignment } } = setmetatable({}, { __mode = "k" }) :: any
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

local function restoreDesign()
	for g, d in pairs(designProps) do
		g.Position, g.Size, g.AnchorPoint = d.Position, d.Size, d.AnchorPoint
	end
	for l, d in pairs(designText) do
		l.TextWrapped, l.TextYAlignment = d.wrapped, d.yAlign
	end
end

local function applyCardLayout()
	local sg, card = challengeGui, rootCard
	if not sg or not card then return end
	local scaleObj = sg:FindFirstChild("RZ_DeviceScale")
	local s = if scaleObj and scaleObj:IsA("UIScale") then math.max(scaleObj.Scale, 0.01) else 1
	local availPx = sg.AbsoluteSize.Y - COMPACT_MARGIN_PX
	if availPx <= 0 then return end
	local want = 480 * s > availPx
	if want ~= cardCompact then
		cardCompact = want
		refreshRouteCacheReminder()
	end
	restoreDesign()
	local pad = card:FindFirstChildOfClass("UIPadding")
	if pad and not designPad then
		designPad = { top = pad.PaddingTop, bottom = pad.PaddingBottom, left = pad.PaddingLeft, right = pad.PaddingRight }
	end
	if pad and designPad then
		local d = designPad
		pad.PaddingTop, pad.PaddingBottom, pad.PaddingLeft, pad.PaddingRight = d.top, d.bottom, d.left, d.right
	end
	if not want then return end

	local cardH = availPx / s
	local bodyX = COMPACT_HEADER_W + COMPACT_GAP
	place(card, nil, UDim2.new(0.96, 0, 0, cardH))
	if pad then
		pad.PaddingTop, pad.PaddingBottom = UDim.new(0, 8), UDim.new(0, 8)
		pad.PaddingLeft, pad.PaddingRight = UDim.new(0, 12), UDim.new(0, 12)
	end

	local top = card:FindFirstChild("TopHeaderRow")
	place(top, UDim2.fromOffset(0, 0), UDim2.fromOffset(COMPACT_HEADER_W, 84))
	if top then
		place(top:FindFirstChild("HeaderTitle"), UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0, 36))
		place(top:FindFirstChild("Btn_Help"), UDim2.fromOffset(0, 40), UDim2.fromOffset(78, 44), Vector2.zero)
		place(top:FindFirstChild("Btn_Abort"), UDim2.fromOffset(84, 40), UDim2.new(1, -84, 0, 44), Vector2.zero)
	end
	local strip = card:FindFirstChild("SafetyStrip")
	place(strip, UDim2.fromOffset(0, 92), UDim2.fromOffset(COMPACT_HEADER_W, 84))
	if strip then
		place(strip:FindFirstChild("EchoStatus"), UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0, 36))
		place(strip:FindFirstChild("Btn_QuickLure"), UDim2.fromOffset(0, 40), UDim2.new(1, 0, 0, 44), Vector2.zero)
	end
	place(card:FindFirstChild("TimerTrack"), UDim2.fromOffset(0, 184), UDim2.fromOffset(COMPACT_HEADER_W, 3))
	local goalBar = card:FindFirstChild("GoalHeaderBar")
	place(goalBar, UDim2.fromOffset(0, 193), UDim2.new(0, COMPACT_HEADER_W, 1, -193))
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
	end

	-- Act 1: tighten the scope so the PHASE row ends above the bottom-anchored lock button
	local tb = tuneBody
	if tb then
		place(tb:FindFirstChild("Oscilloscope"), nil, UDim2.new(1, 0, 0, 90))
		place(tb:FindFirstChild("Frame"), UDim2.fromOffset(0, 96))
		for i, rowName in ipairs({ "FreqRow", "PhaseRow" }) do
			local row = tb:FindFirstChild(rowName)
			place(row, UDim2.fromOffset(0, 140 + (i - 1) * 50))
			local lbl = if row then row:FindFirstChildOfClass("TextLabel") else nil
			place(lbl, nil, UDim2.new(1, -408, 1, 0))
		end
	end
	-- Act 2 filter: the channel cards stay stacked at full width (side by side truncates the telemetry
	-- line the player has to read and clips the 5th tone chip) and split the body height instead.
	local fb = filterBody
	if fb then
		place(fb:FindFirstChild("ChannelCard_1"), UDim2.fromOffset(0, 0), UDim2.new(1, 0, 0.5, -4))
		place(fb:FindFirstChild("ChannelCard_2"), UDim2.new(0, 0, 0.5, 4), UDim2.new(1, 0, 0.5, -4))
	end
	-- Paper tutorial: wider and as tall as the card, so its body wraps into fewer lines
	place(tutorialOverlay, nil, UDim2.fromOffset(640, cardH))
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
	if rootCard then
		rootCard.Visible = true
	end
	if not wasOpen then
		CursorController.ClearManualFreeCursor()
		CursorController.PushUnlock("Minigame")
		if onStateChangeCb then onStateChangeCb(true) end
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
	lastFreqChipKey = ""
	lastPhaseChipKey = ""
	local driftNote = if tuneDriftFreqAmp > 0 then " [DRIFT]" else ""
	if headerTitle then
		headerTitle.Text = string.format("BAND %d/%d: %s%s", tuneBandIndex, tuneBandsTotal, string.upper(tuneBandName), driftNote)
	end
end

local function updatePhaseZoneVisuals()
	if phaseZoneBand then
		-- Trim the band to the track (the needle never leaves 0..1, so the visible zone is the same)
		local width = math.clamp((phaseZoneTol * 2) / 100, 0.08, 0.6)
		local centre = phaseZoneCenter / 100
		local left = math.max(0, centre - width / 2)
		local right = math.min(1, centre + width / 2)
		phaseZoneBand.AnchorPoint = Vector2.new(0, 0)
		phaseZoneBand.Position = UDim2.fromScale(left, 0)
		phaseZoneBand.Size = UDim2.fromScale(math.max(0.02, right - left), 1)
	end
	rebuildProgressChips(phaseHitChipsRow, phaseHitIndex, phaseHitsRequired, "H")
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
		activeAttemptId = tonumber(payload.attemptId) or 0
		activeStationId = tostring(payload.stationId or "")
		activeIsSolo = payload.isSolo == true
		applyAct1BandPayload(payload)
		setGoalLine("Match frequency and phase to the signal wave, then lock the band.")
		showBody("Act1Tune")
	elseif kind == "Act1TuneBandAdvance" then
		AudioController.PlayUiClick(1.25)
		applyAct1BandPayload(payload)
		showResultLine(tostring(payload.message or "BAND LOCKED"), true, 1.8)
	elseif kind == "Act1TuneResult" then
		local ok = payload.ok == true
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
			AudioController.PlayUiError()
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
		setGoalLine(string.format("Enter all %d tones in order, then transmit.", activePatternLen))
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
		rebuildProgressChips(hsPulseChipsRow, handshakePulseIndex, handshakePulsesTotal, "P")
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
				hsTelemetryLbl.TextColor3 = MUTED
			end
		end
		showBody("Act2Handshake")
		if payload.failed == true then
			AudioController.PlayUiError()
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
			AudioController.PlayUiError()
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
	elseif kind == "Act3PhaseResult" then
		local ok = payload.ok == true
		showResultLine(tostring(payload.message or (if ok then "ALIGNMENT LOCKED" else "ALIGNMENT MISSED")), ok, if ok then nil else 2.2)
		if ok then
			local doneAid = activeAttemptId
			task.delay(0.6, function()
				if activeKind == "Act3Phase" and activeAttemptId == doneAid then
					ChallengeController.Close(false)
				end
			end)
		elseif payload.resetToHit1 == true then
			AudioController.PlayUiError()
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

	UserInputService.InputBegan:Connect(function(input, gp)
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
	end)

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
