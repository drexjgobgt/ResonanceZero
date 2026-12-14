--!strict
-- StarterPlayerScripts.RZ_Client.ChallengeController
-- Client UI & interaction controller for Expanded Multi-Stage Objectives:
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
local TEAL = P.Teal
local CRIMSON = P.Crimson
local AMBER = P.Amber
local BONE = P.Bone
local MUTED = P.Muted
local BG = P.Bg
local STROKE = P.Stroke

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
local echoWarnDot: Frame? = nil
local timerBarFill: Frame? = nil
local statusBanner: TextLabel? = nil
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
	baseText: string,
}
local buttonBadges: { ButtonBadgeEntry } = {}
local tuneControlsRow: Frame? = nil
local routeControlsRow: Frame? = nil
local phaseControlsRow: Frame? = nil
local tuneStepButtons: { TextButton } = {}

-- Tutorial overlay refs
local tutorialOverlay: Frame? = nil
local tutIconImg: ImageLabel? = nil
local tutTitleLbl: TextLabel? = nil
local tutBodyLbl: TextLabel? = nil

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
local patternGuideText: TextLabel? = nil

-- Act 2 Route B refs
local routeSlotsContainer: Frame? = nil
local routeSlotChips: { ToneChipRef } = {}
local routeCacheHintLbl: TextLabel? = nil
local routeCacheChipsRow: Frame? = nil
local routeLiveFeedbackLbl: TextLabel? = nil
local routeTransmitBtn: TextButton? = nil

-- Act 2 Handshake refs
local hsCounterLbl: TextLabel? = nil
local hsPulseChipsRow: Frame? = nil
local hsCardRef: Frame? = nil
local hsToneBadge: Frame? = nil
local setHsToneChip: ((UiTheme.ChipState, string?) -> ())? = nil
local hsHzLbl: TextLabel? = nil
local hsTelemetryLbl: TextLabel? = nil

-- Act 3 Phase refs
local phaseLiveLbl: TextLabel? = nil
local phaseHitChipsRow: Frame? = nil
local phaseZoneBand: Frame? = nil
local phaseNeedle: Frame? = nil
local phaseGuideText: TextLabel? = nil
local phaseAlignBtn: TextButton? = nil

local TUTORIAL_CARDS: { [string]: { title: string, icon: string, body: string } } = {
	Act1Tune = {
		title = "HOW TO: 3-BAND DAMPENER CALIBRATION",
		icon = UiTheme.Icons.tuner,
		body = "1. Match FREQUENCY [A]/[D] and PHASE [W]/[S] until both chips read LOCKED (teal), then lock the band.\n"
			.. "2. Each Dampener requires 3 sequential bands (Sub-Bass, Carrier, Harmonic Lock). Bands 2 & 3 gently DRIFT - track the teal target wave!\n"
			.. "3. Locked bands are saved if you abort to hide from The Echo. Wrong locks cause a loud NOISE SPIKE!",
	},
	Act2Filter = {
		title = "HOW TO: MIMIC SIGNAL INTERCEPT",
		icon = UiTheme.Icons.fieldManual,
		body = "1. Two signal channels are competing on Panel A: one GENUINE facility code and one MIMIC SPOOF.\n"
			.. "2. Read the Carrier Telemetry line: REAL channels show a POSITIVE Hz carrier & SYNC OK. MIMIC spoofs show NEGATIVE/0.0 Hz, 180 deg ECHO, or DUPLICATE BIOSIG.\n"
			.. "3. Select the genuine channel to purge the Mimic and pin the routing code to your HUD.",
	},
	Act2Pattern = {
		title = "HOW TO: VERIFIED ROUTING CODE",
		icon = UiTheme.Icons.fieldManual,
		body = "1. The verified tone sequence stays pinned on your HUD until the relay unlocks.\n"
			.. "2. Walk to the matching Console B (or call out the colours to a teammate in co-op) and enter all tones in order.",
	},
	Act2Route = {
		title = "HOW TO: ROUTING CONSOLE B",
		icon = UiTheme.Icons.tuner,
		body = "1. Enter all 5 (or 6 for Archive) coloured tones from Panel A using LOW, MID, HIGH, and ZERO.\n"
			.. "2. Transmit the code, then clear the Mimic Handshake Filter (Accept positive Hz pulses, Reject negative/echo spoofs).",
	},
	Act3Phase = {
		title = "HOW TO: MULTI-LOCK PHASE ALIGNMENT",
		icon = UiTheme.Icons.reticle,
		body = "1. Watch the bone needle sweep across the oscilloscope track and lock when it enters the TEAL TARGET ZONE.\n"
			.. "2. Lock multiple consecutive hits (2x on Substation Breakers, 3x on Phase Consoles & Core Purge). Each hit speeds up slightly!\n"
			.. "3. Act 3 Phase Consoles MUST be primed in the exact order shown on the 4 Sequence Clue Terminals.",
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
	local summary = string.format("%s: %s",
		string.upper(cachedPattern.stationId),
		table.concat(cachedPattern.tones, " - "))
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
		lbl.Text = text
	else
		btn.Text = text
	end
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

local function populateInputBadge(host: Frame, kbKey: Enum.KeyCode, gpKey: Enum.KeyCode?, mode: UiTheme.InputMode, zIndex: number)
	for _, c in ipairs(host:GetChildren()) do
		if c:IsA("GuiObject") then c:Destroy() end
	end

	if mode == "Touch" then
		host.Visible = false
		return
	end

	host.Visible = true
	if mode == "Gamepad" and gpKey then
		local glyphImg = getGamepadGlyphImage(gpKey)
		if glyphImg ~= "" then
			local img = Instance.new("ImageLabel")
			img.Name = "GamepadGlyph"
			img.AnchorPoint = Vector2.new(0.5, 0.5)
			img.Position = UDim2.fromScale(0.5, 0.5)
			img.Size = UDim2.fromOffset(22, 22)
			img.BackgroundTransparency = 1
			img.Image = glyphImg
			img.ScaleType = Enum.ScaleType.Fit
			img.Active = false
			img.Interactable = false
			img.ZIndex = zIndex
			img.Parent = host
			return
		end
		local cap = UiTheme.MakeKeycap(host, UiTheme.GetKeyLabel(gpKey))
		cap.AnchorPoint = Vector2.new(1, 0.5)
		cap.Position = UDim2.new(1, 0, 0.5, 0)
		cap.ZIndex = zIndex
		local lbl = cap:FindFirstChild("Label")
		if lbl and lbl:IsA("TextLabel") then lbl.ZIndex = zIndex + 1 end
		return
	end

	local cap = UiTheme.MakeKeycap(host, UiTheme.GetKeyLabel(kbKey))
	cap.AnchorPoint = Vector2.new(1, 0.5)
	cap.Position = UDim2.new(1, 0, 0.5, 0)
	cap.ZIndex = zIndex
	local lbl = cap:FindFirstChild("Label")
	if lbl and lbl:IsA("TextLabel") then lbl.ZIndex = zIndex + 1 end
end

local function attachButtonKeyBadge(btn: TextButton, kbKey: Enum.KeyCode, gpKey: Enum.KeyCode?): Frame
	local host = Instance.new("Frame")
	host.Name = "InputBadgeHost"
	host.AnchorPoint = Vector2.new(1, 0.5)
	host.Position = UDim2.new(1, -10, 0.5, 0)
	host.Size = UDim2.fromOffset(48, 26)
	host.BackgroundTransparency = 1
	host.Active = false
	host.Interactable = false
	host.ZIndex = btn.ZIndex + 3
	host.Parent = btn

	table.insert(buttonBadges, {
		btn = btn,
		kbKey = kbKey,
		gpKey = gpKey,
		badgeHost = host,
		baseText = "",
	})
	populateInputBadge(host, kbKey, gpKey, currentInputMode, btn.ZIndex + 3)
	return host
end

local function makeRefinedButton(
	parent: Instance,
	name: string,
	text: string,
	variant: UiTheme.ButtonVariant,
	size: UDim2,
	pos: UDim2?,
	iconId: string?,
	textSize: number?
): TextButton
	local b = UiTheme.MakeButton(parent, name, text, variant, iconId)
	b.Size = size
	if pos then b.Position = pos end
	b.ZIndex = 36
	local lbl = b:FindFirstChild("Label")
	if lbl and lbl:IsA("TextLabel") then
		lbl.ZIndex = 38
		if textSize then
			lbl.TextSize = textSize
		end
	end
	local icon = b:FindFirstChild("Icon")
	if icon and icon:IsA("ImageLabel") then
		icon.ZIndex = 38
	end
	return b
end

local function styleChipWithColor(chipFrame: Frame, text: string, accent: Color3, bgFill: Color3, textColor: Color3, strokeThickness: number?)
	chipFrame.BackgroundColor3 = bgFill
	local st = chipFrame:FindFirstChildOfClass("UIStroke")
	if st then
		st.Color = accent
		st.Thickness = strokeThickness or 1.4
		st.Transparency = 0
	end
	local lbl = chipFrame:FindFirstChild("Label")
	if lbl and lbl:IsA("TextLabel") then
		lbl.Text = text
		lbl.TextColor3 = textColor
	end
end

type ControlHintSpec = {
	kbKeys: { Enum.KeyCode },
	gpKey: Enum.KeyCode?,
	label: string,
	touchShort: string?,
	touchAccent: Color3?,
	onTouchTap: (() -> ())?,
}

local function makeRoundTouchButton(parent: Instance, text: string, accent: Color3?, onTap: () -> (), zIndex: number): TextButton
	local btn = Instance.new("TextButton")
	btn.Name = "TouchBtn_" .. text
	btn.Size = UDim2.fromOffset(44, 44)
	btn.Text = text
	btn.AutoButtonColor = false
	btn.FontFace = UiTheme.FontFaces.Mono
	btn.TextSize = 13
	btn.ZIndex = zIndex
	btn.Parent = parent

	local isTeal = accent == TEAL
	UiTheme.ApplyButton(btn, accent or P.Stroke, {
		variant = if isTeal then "primary" else "secondary",
		cornerRadius = 22,
		textColor = if isTeal then BG else BONE,
	})
	local corner = btn:FindFirstChildOfClass("UICorner")
	if corner then
		corner.CornerRadius = UDim.new(1, 0)
	end
	btn.Activated:Connect(onTap)
	return btn
end

local function rebuildControlHintRow(row: Frame?, specs: { ControlHintSpec }, mode: UiTheme.InputMode)
	if not row then return end
	for _, c in ipairs(row:GetChildren()) do
		if c:IsA("GuiObject") then c:Destroy() end
	end

	local zBase = row.ZIndex + 1

	if mode == "Touch" then
		for idx, spec in ipairs(specs) do
			if spec.onTouchTap and spec.touchShort then
				local group = Instance.new("Frame")
				group.Name = "TouchGroup_" .. tostring(idx)
				group.LayoutOrder = idx
				group.Size = UDim2.fromOffset(0, 44)
				group.AutomaticSize = Enum.AutomaticSize.X
				group.BackgroundTransparency = 1
				group.ZIndex = zBase
				group.Parent = row

				local gl = Instance.new("UIListLayout")
				gl.FillDirection = Enum.FillDirection.Horizontal
				gl.VerticalAlignment = Enum.VerticalAlignment.Center
				gl.Padding = UDim.new(0, 6)
				gl.Parent = group

				makeRoundTouchButton(group, spec.touchShort, spec.touchAccent, spec.onTouchTap, zBase + 1)

				local lbl = Instance.new("TextLabel")
				lbl.Size = UDim2.fromOffset(0, 20)
				lbl.AutomaticSize = Enum.AutomaticSize.X
				lbl.BackgroundTransparency = 1
				lbl.Text = spec.label
				lbl.ZIndex = zBase + 1
				UiTheme.ApplyHeader(lbl, 12, MUTED)
				lbl.Parent = group
			end
		end
		return
	end

	for idx, spec in ipairs(specs) do
		local group = Instance.new("Frame")
		group.Name = "HintGroup_" .. tostring(idx)
		group.LayoutOrder = idx
		group.Size = UDim2.fromOffset(0, 28)
		group.AutomaticSize = Enum.AutomaticSize.X
		group.BackgroundTransparency = 1
		group.ZIndex = zBase
		group.Parent = row

		local gl = Instance.new("UIListLayout")
		gl.FillDirection = Enum.FillDirection.Horizontal
		gl.VerticalAlignment = Enum.VerticalAlignment.Center
		gl.Padding = UDim.new(0, 5)
		gl.Parent = group

		if mode == "Gamepad" and spec.gpKey then
			local glyphImg = getGamepadGlyphImage(spec.gpKey)
			if glyphImg ~= "" then
				local iconWrap = Instance.new("Frame")
				iconWrap.Size = UDim2.fromOffset(26, 26)
				iconWrap.BackgroundColor3 = P.SteelHi
				iconWrap.BorderSizePixel = 0
				iconWrap.ZIndex = zBase + 1
				iconWrap.Parent = group
				addCorner(iconWrap, 5)
				makeStroke(iconWrap, STROKE, 1, 0)

				local img = Instance.new("ImageLabel")
				img.AnchorPoint = Vector2.new(0.5, 0.5)
				img.Position = UDim2.fromScale(0.5, 0.5)
				img.Size = UDim2.fromOffset(20, 20)
				img.BackgroundTransparency = 1
				img.Image = glyphImg
				img.ScaleType = Enum.ScaleType.Fit
				img.ZIndex = zBase + 2
				img.Parent = iconWrap
			else
				local cap = UiTheme.MakeKeycap(group, UiTheme.GetKeyLabel(spec.gpKey))
				cap.ZIndex = zBase + 1
				local cl = cap:FindFirstChild("Label")
				if cl and cl:IsA("TextLabel") then cl.ZIndex = zBase + 2 end
			end
		else
			for _, kc in ipairs(spec.kbKeys) do
				local cap = UiTheme.MakeKeycap(group, UiTheme.GetKeyLabel(kc))
				cap.ZIndex = zBase + 1
				local cl = cap:FindFirstChild("Label")
				if cl and cl:IsA("TextLabel") then cl.ZIndex = zBase + 2 end
			end
		end

		local lbl = Instance.new("TextLabel")
		lbl.Size = UDim2.fromOffset(0, 20)
		lbl.AutomaticSize = Enum.AutomaticSize.X
		lbl.BackgroundTransparency = 1
		lbl.Text = spec.label
		lbl.ZIndex = zBase + 1
		UiTheme.ApplyHeader(lbl, 12, MUTED)
		lbl.Parent = group
	end
end

local function setStatus(msg: string, col: Color3)
	if statusBanner then
		statusBanner.Text = msg
		statusBanner.TextColor3 = col
	end
end

local function setGoalHeader(goalText: string)
	if goalHeaderLbl then
		goalHeaderLbl.Text = goalText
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

local function dismissTutorial(markSeen: boolean)
	local wasOpen = tutorialOpen
	tutorialOpen = false
	if tutorialOverlay then
		tutorialOverlay.Visible = false
	end
	if markSeen and activeKind ~= "None" then
		localPlayer:SetAttribute("RZ_TutSeen_" .. activeKind, true)
	end
	if markSeen and wasOpen and isOpen and activeAttemptId > 0 and activeExpiresAt > 0 and activeWindowSec > 0 then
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
end

local function showTutorialForKind(kind: ChallengeKind, forceShow: boolean)
	local info = TUTORIAL_CARDS[kind]
	if not info or not tutorialOverlay then
		dismissTutorial(false)
		return
	end
	local attrKey = "RZ_TutSeen_" .. kind
	if not forceShow and (kind == "Act2Pattern" or kind == "Act2Route" or kind == "Act2Handshake" or localPlayer:GetAttribute(attrKey) == true) then
		dismissTutorial(false)
		return
	end
	if tutIconImg then tutIconImg.Image = info.icon end
	if tutTitleLbl then tutTitleLbl.Text = info.title end
	if tutBodyLbl then tutBodyLbl.Text = info.body end
	tutorialOpen = true
	tutorialOverlay.Visible = true
end

function ChallengeController.Close(sendAbort: boolean?)
	local wasOpen = isOpen
	stopAnimLoop()
	dismissTutorial(false)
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

		local yT = 0.52 + math.sin(radTarget) * 0.34
		local yP = 0.52 + math.sin(radPlayer) * 0.34

		local tolBar = targetTolBars[i]
		local tb = targetWaveBars[i]
		local pb = playerWaveBars[i]
		if tolBar then
			tolBar.Position = UDim2.fromScale(x, yT)
			tolBar.BackgroundColor3 = TEAL
			tolBar.BackgroundTransparency = if bothLocked then 0.68 else 0.86
		end
		if tb then
			tb.Position = UDim2.fromScale(x, yT)
			tb.BackgroundColor3 = TEAL
		end
		if pb then
			pb.Position = UDim2.fromScale(x, yP)
			pb.BackgroundColor3 = if bothLocked then TEAL else BONE
		end
	end

	if scopeStroke then
		scopeStroke.Color = if bothLocked then TEAL else STROKE
		scopeStroke.Thickness = if bothLocked then 2.0 else 1.2
		scopeStroke.Transparency = if bothLocked then 0.05 else 0.1
	end

	local freqScore = math.clamp(1 - (absFreq / 3.5), 0, 1)
	local phaseScore = math.clamp(1 - (absPhase / 180), 0, 1)
	local combined = if bothLocked then 1.0 else math.clamp(freqScore * 0.55 + phaseScore * 0.45, 0.04, 0.88)
	if setTuneMatchMeter then
		local meterCol = if bothLocked then TEAL elseif combined >= 0.72 then AMBER else CRIMSON
		local valText = if bothLocked then "LOCKED" else string.format("%d%%", math.floor(combined * 100 + 0.5))
		setTuneMatchMeter(combined, valText, meterCol)
	end

	if tuneFreqChipFrame and setTuneFreqChip then
		local fKey: string
		if freqLocked then
			fKey = "LOCKED"
			if lastFreqChipKey ~= fKey then
				lastFreqChipKey = fKey
				setTuneFreqChip("done", "FREQ: LOCKED")
			end
		elseif absFreq <= tuneTolFreq * 2.2 then
			fKey = if freqDiff < 0 then "CLOSE+" else "CLOSE-"
			if lastFreqChipKey ~= fKey then
				lastFreqChipKey = fKey
				styleChipWithColor(
					tuneFreqChipFrame,
					if freqDiff < 0 then "FREQ: CLOSE (+)" else "FREQ: CLOSE (-)",
					AMBER,
					UiTheme.DarkTint(AMBER, 0.22),
					AMBER
				)
			end
		else
			fKey = if freqDiff < 0 then "LOW" else "HIGH"
			if lastFreqChipKey ~= fKey then
				lastFreqChipKey = fKey
				styleChipWithColor(
					tuneFreqChipFrame,
					if freqDiff < 0 then "FREQ: LOW (+)" else "FREQ: HIGH (-)",
					CRIMSON,
					UiTheme.DarkTint(CRIMSON, 0.22),
					CRIMSON
				)
			end
		end
	end

	if tunePhaseChipFrame and setTunePhaseChip then
		local pKey: string
		if phaseLocked then
			pKey = "LOCKED"
			if lastPhaseChipKey ~= pKey then
				lastPhaseChipKey = pKey
				setTunePhaseChip("done", "PHASE: LOCKED")
			end
		elseif absPhase <= tuneTolPhase * 2.2 then
			pKey = if phaseSigned > 0 then "CLOSE+" else "CLOSE-"
			if lastPhaseChipKey ~= pKey then
				lastPhaseChipKey = pKey
				styleChipWithColor(
					tunePhaseChipFrame,
					if phaseSigned > 0 then "PHASE: CLOSE (+)" else "PHASE: CLOSE (-)",
					AMBER,
					UiTheme.DarkTint(AMBER, 0.22),
					AMBER
				)
			end
		else
			pKey = if phaseSigned > 0 then "OFF+" else "OFF-"
			if lastPhaseChipKey ~= pKey then
				lastPhaseChipKey = pKey
				styleChipWithColor(
					tunePhaseChipFrame,
					if phaseSigned > 0 then "PHASE: OFF (+)" else "PHASE: OFF (-)",
					CRIMSON,
					UiTheme.DarkTint(CRIMSON, 0.22),
					CRIMSON
				)
			end
		end
	end

	if freqValLbl then
		local driftTag = if tuneDriftFreqAmp > 0 then " [DRIFT]" else ""
		freqValLbl.Text = string.format("FREQ  %.1f Hz  //  TGT %.1f%s", playerFreq, curTargetFreq, driftTag)
		freqValLbl.TextColor3 = if freqLocked then TEAL else BONE
	end
	if phaseValLbl then
		local pDriftTag = if tuneDriftPhaseAmp > 0 then " [DRIFT]" else ""
		phaseValLbl.Text = string.format("PHASE  %03d deg%s", math.floor(playerPhase + 0.5), pDriftTag)
		phaseValLbl.TextColor3 = if phaseLocked then TEAL else BONE
	end
	if tuneLockBtn and lastTuneBothLocked ~= bothLocked then
		lastTuneBothLocked = bothLocked
		if bothLocked then
			setButtonText(tuneLockBtn, string.format("LOCK BAND %d/%d NOW", tuneBandIndex, tuneBandsTotal))
			UiTheme.ApplyButton(tuneLockBtn, nil, { variant = "primary" })
			UiTheme.Pop(tuneLockBtn, 1.03, 0.14)
		else
			setButtonText(tuneLockBtn, string.format("LOCK BAND %d/%d  (ALIGN FREQ + PHASE)", tuneBandIndex, tuneBandsTotal))
			UiTheme.ApplyButton(tuneLockBtn, nil, { variant = "secondary" })
		end
	end
end

local function getToneColor(tone: string): Color3
	return Config.RouteToneColors[tone] or TEAL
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
						chip.stroke.Color = BONE
						chip.stroke.Thickness = 3.0
						chip.stroke.Transparency = 0
						UiTheme.Pop(chip.frame, 1.06, 0.16)
					else
						chip.stroke.Color = getToneColor(pattern[idx] or "ZERO")
						chip.stroke.Thickness = 1.5
						chip.stroke.Transparency = 0.35
					end
				end
			end
			task.wait(0.34)
		end
		if patternReplayToken == tok and highlightPatternChips then
			for idx, chip in ipairs(patternChipRefs) do
				chip.stroke.Color = getToneColor(pattern[idx] or "ZERO")
				chip.stroke.Thickness = 1.8
				chip.stroke.Transparency = 0.1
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
	local frac = 1 / count
	local gap = if count >= 6 then 6 else 8

	for i, tone in ipairs(tones) do
		local toneCol = getToneColor(tone)
		local chip = Instance.new("Frame")
		chip.Name = "PatternChip_" .. tostring(i)
		chip.LayoutOrder = i
		chip.Size = UDim2.new(frac, -gap, 1, 0)
		chip.ZIndex = 35
		chip.Parent = patternChipsContainer
		UiTheme.ApplyPanel(chip, {
			bg = UiTheme.DarkTint(toneCol, 0.24),
			strokeColor = toneCol,
			strokeThickness = 1.8,
			cornerRadius = 8,
			accentTop = toneCol,
			transparency = 0.04,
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
		toneLbl.Position = UDim2.fromOffset(4, 30)
		toneLbl.Size = UDim2.new(1, -8, 1, -36)
		toneLbl.BackgroundTransparency = 1
		toneLbl.Text = tone
		toneLbl.TextXAlignment = Enum.TextXAlignment.Center
		toneLbl.TextYAlignment = Enum.TextYAlignment.Center
		toneLbl.ZIndex = 37
		toneLbl.FontFace = UiTheme.FontFaces.HeaderHeavy
		toneLbl.TextColor3 = toneCol
		toneLbl.TextSize = if count >= 6 then 22 else 26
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
	local frac = 1 / n
	local gap = if n >= 6 then 6 else 8

	for i = 1, n do
		local sl = Instance.new("Frame")
		sl.Name = "Slot_" .. tostring(i)
		sl.LayoutOrder = i
		sl.Size = UDim2.new(frac, -gap, 1, 0)
		sl.BackgroundColor3 = BG
		sl.BorderSizePixel = 0
		sl.ZIndex = 35
		sl.Parent = routeSlotsContainer
		addCorner(sl, 6)
		local st = makeStroke(sl, STROKE, 1.4, 0.1)

		local numLbl = Instance.new("TextLabel")
		numLbl.Name = "SlotNum"
		numLbl.Position = UDim2.fromOffset(7, 5)
		numLbl.Size = UDim2.new(1, -14, 0, 16)
		numLbl.BackgroundTransparency = 1
		numLbl.Text = tostring(i)
		numLbl.TextXAlignment = Enum.TextXAlignment.Left
		numLbl.ZIndex = 36
		UiTheme.ApplyMono(numLbl, 12, MUTED)
		numLbl.Parent = sl

		local toneLbl = Instance.new("TextLabel")
		toneLbl.Name = "SlotTone"
		toneLbl.Position = UDim2.fromOffset(2, 22)
		toneLbl.Size = UDim2.new(1, -4, 1, -26)
		toneLbl.BackgroundTransparency = 1
		toneLbl.FontFace = UiTheme.FontFaces.HeaderHeavy
		toneLbl.Text = "---"
		toneLbl.TextColor3 = MUTED
		toneLbl.TextSize = if n >= 6 then 18 else 21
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
		routeCacheHintLbl.Text = string.format("CODE // %s", string.upper(cachedPattern.stationId))
		routeCacheHintLbl.TextColor3 = TEAL
		routeCacheChipsRow.Visible = true
		for i, tone in ipairs(cachedPattern.tones) do
			local toneCol = getToneColor(tone)
			local chip = UiTheme.MakeChip(routeCacheChipsRow, tone, "done")
			chip.Name = "RemChip_" .. tostring(i)
			chip.LayoutOrder = i
			chip.Size = UDim2.fromOffset(48, 24)
			chip.ZIndex = 36
			styleChipWithColor(chip, tone, toneCol, UiTheme.DarkTint(toneCol, 0.26), toneCol, 1.4)
			local lbl = chip:FindFirstChild("Label")
			if lbl and lbl:IsA("TextLabel") then
				lbl.TextSize = 12
				lbl.ZIndex = 37
			end
		end
	else
		routeCacheHintLbl.Text = "NO CODE CACHED - FILTER PANEL A FIRST"
		routeCacheHintLbl.TextColor3 = AMBER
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
				chip.frame.BackgroundColor3 = UiTheme.DarkTint(col, 0.25)
				chip.stroke.Color = col
				chip.stroke.Thickness = 1.8
				chip.stroke.Transparency = 0
				chip.numLbl.Text = tostring(i)
				chip.numLbl.TextColor3 = MUTED
				chip.toneLbl.Text = v
				chip.toneLbl.TextColor3 = col
			elseif i == nextIndex then
				chip.frame.BackgroundColor3 = P.SteelHi
				chip.stroke.Color = BONE
				chip.stroke.Thickness = 1.6
				chip.stroke.Transparency = 0.1
				chip.numLbl.Text = tostring(i)
				chip.numLbl.TextColor3 = BONE
				chip.toneLbl.Text = "..."
				chip.toneLbl.TextColor3 = BONE
			else
				chip.frame.BackgroundColor3 = BG
				chip.stroke.Color = STROKE
				chip.stroke.Thickness = 1.2
				chip.stroke.Transparency = 0.15
				chip.numLbl.Text = tostring(i)
				chip.numLbl.TextColor3 = MUTED
				chip.toneLbl.Text = "---"
				chip.toneLbl.TextColor3 = MUTED
			end
		end
	end

	local ready = (#enteredSeq == activePatternLen)
	if routeLiveFeedbackLbl then
		if ready then
			routeLiveFeedbackLbl.Text = string.format("ENTERED: %d / %d TONES - READY TO TRANSMIT", activePatternLen, activePatternLen)
			routeLiveFeedbackLbl.TextColor3 = TEAL
		else
			routeLiveFeedbackLbl.Text = string.format("ENTERED: %d / %d TONES - SELECT TONE #%d", #enteredSeq, activePatternLen, #enteredSeq + 1)
			routeLiveFeedbackLbl.TextColor3 = BONE
		end
	end
	if routeTransmitBtn then
		if ready then
			setButtonText(routeTransmitBtn, "TRANSMIT CODE")
			UiTheme.ApplyButton(routeTransmitBtn, nil, { variant = "primary" })
			UiTheme.Pop(routeTransmitBtn, 1.03, 0.14)
		else
			setButtonText(routeTransmitBtn, string.format("ENTER %d MORE TONE(S)", activePatternLen - #enteredSeq))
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
			setStatus(string.format("ENTER ALL %d TONES BEFORE TRANSMITTING.", activePatternLen), AMBER)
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
				echoWarnLbl.Text = string.format("DANGER: ECHO %dm  |  NOISE %ddB  |  LURES %d", math.floor(liveEchoDist), noise, stock)
				echoWarnLbl.TextColor3 = CRIMSON
			else
				echoWarnLbl.Text = string.format("ECHO: CLEAR (%dm)  |  NOISE %ddB  |  LURES %d", math.min(99, math.floor(liveEchoDist)), noise, stock)
				echoWarnLbl.TextColor3 = TEAL
			end
			if echoWarnDot then
				echoWarnDot.BackgroundColor3 = if isDanger then CRIMSON else TEAL
			end
		end

		if activeExpiresAt > 0 and activeWindowSec > 0 and not tutorialOpen
			and now > activeExpiresAt + 0.3 and activeAttemptId > 0 and expiryHandledFor ~= activeAttemptId then
			expiryHandledFor = activeAttemptId
			local expiredId = activeAttemptId
			setStatus("SIGNAL WINDOW EXPIRED - RE-OPEN THE STATION TO TRY AGAIN", CRIMSON)
			task.delay(1.3, function()
				if isOpen and activeAttemptId == expiredId then
					ChallengeController.Close(true)
				end
			end)
		end

		if timerBarFill then
			if not tutorialOpen and activeExpiresAt > 0 and activeWindowSec > 0 then
				local rem = math.clamp((activeExpiresAt - now) / activeWindowSec, 0, 1)
				timerBarFill.Size = UDim2.fromScale(rem, 1)
				timerBarFill.BackgroundColor3 = if rem < 0.25 then CRIMSON else TEAL
			else
				timerBarFill.Size = UDim2.fromScale(1, 1)
				timerBarFill.BackgroundColor3 = TEAL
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
			phaseNeedle.BackgroundColor3 = if inBand then TEAL else BONE
			if phaseLiveLbl then
				if inBand then
					phaseLiveLbl.Text = string.format("LOCK %d/%d: IN TARGET ZONE - LOCK NOW", phaseHitIndex, phaseHitsRequired)
					phaseLiveLbl.TextColor3 = TEAL
				else
					phaseLiveLbl.Text = string.format("LOCK %d/%d: WAIT FOR TEAL TARGET BAND...", phaseHitIndex, phaseHitsRequired)
					phaseLiveLbl.TextColor3 = AMBER
				end
			end
			if phaseAlignBtn and lastPhaseInBand ~= inBand then
				lastPhaseInBand = inBand
				if inBand then
					setButtonText(phaseAlignBtn, string.format("LOCK HIT %d/%d NOW", phaseHitIndex, phaseHitsRequired))
					UiTheme.ApplyButton(phaseAlignBtn, nil, { variant = "primary" })
				else
					setButtonText(phaseAlignBtn, string.format("LOCK ALIGNMENT (%d/%d)", phaseHitIndex, phaseHitsRequired))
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
			populateInputBadge(entry.badgeHost, entry.kbKey, entry.gpKey, mode, entry.btn.ZIndex + 3)
		end
	end

	-- Round touch styling on step buttons when Touch is active
	for _, sBtn in ipairs(tuneStepButtons) do
		local c = sBtn:FindFirstChildOfClass("UICorner")
		if c then
			c.CornerRadius = if mode == "Touch" then UDim.new(1, 0) else UDim.new(0, 6)
		end
	end

	rebuildControlHintRow(tuneControlsRow, {
		{
			kbKeys = { Enum.KeyCode.A, Enum.KeyCode.D },
			gpKey = Enum.KeyCode.DPadLeft,
			label = "FREQ",
			touchShort = "-Hz",
			touchAccent = STROKE,
			onTouchTap = function() stepFreq(-0.2) end,
		},
		{
			kbKeys = { Enum.KeyCode.LeftShift },
			gpKey = Enum.KeyCode.ButtonL1,
			label = "BIG STEP",
			touchShort = "+Hz",
			touchAccent = STROKE,
			onTouchTap = function() stepFreq(0.2) end,
		},
		{
			kbKeys = { Enum.KeyCode.W, Enum.KeyCode.S },
			gpKey = Enum.KeyCode.DPadUp,
			label = "PHASE",
			touchShort = "-10",
			touchAccent = STROKE,
			onTouchTap = function() stepPhase(-10) end,
		},
		{
			kbKeys = { Enum.KeyCode.Space },
			gpKey = Enum.KeyCode.ButtonA,
			label = "LOCK BAND",
			touchShort = "+10",
			touchAccent = TEAL,
			onTouchTap = function() stepPhase(10) end,
		},
	}, mode)

	rebuildControlHintRow(routeControlsRow, {
		{
			kbKeys = { Enum.KeyCode.One, Enum.KeyCode.Two, Enum.KeyCode.Three, Enum.KeyCode.Four },
			gpKey = Enum.KeyCode.DPadRight,
			label = "TONES",
			touchShort = "CLR",
			touchAccent = STROKE,
			onTouchTap = function()
				AudioController.PlayUiClick(0.85)
				table.clear(enteredSeq)
				refreshRouteSlots()
			end,
		},
		{
			kbKeys = { Enum.KeyCode.X },
			gpKey = Enum.KeyCode.ButtonX,
			label = "CLEAR",
			touchShort = "TX",
			touchAccent = TEAL,
			onTouchTap = submitActiveChallenge,
		},
		{
			kbKeys = { Enum.KeyCode.Space },
			gpKey = Enum.KeyCode.ButtonA,
			label = "TRANSMIT",
		},
	}, mode)

	rebuildControlHintRow(phaseControlsRow, {
		{
			kbKeys = { Enum.KeyCode.Space },
			gpKey = Enum.KeyCode.ButtonA,
			label = "LOCK ALIGNMENT IN TEAL ZONE",
			touchShort = "LOCK",
			touchAccent = TEAL,
			onTouchTap = submitActiveChallenge,
		},
		{
			kbKeys = { Enum.KeyCode.G },
			gpKey = Enum.KeyCode.ButtonY,
			label = "THROW LURE",
			touchShort = "LURE",
			touchAccent = AMBER,
			onTouchTap = function()
				if onThrowLureCb then onThrowLureCb() end
			end,
		},
	}, mode)
end

local function buildChallengeGui(): ScreenGui
	local pg = localPlayer:WaitForChild("PlayerGui")
	local existing = pg:FindFirstChild("ChallengeGui")
	if existing and existing:IsA("ScreenGui") then
		existing:Destroy()
	end
	table.clear(buttonBadges)
	table.clear(tuneStepButtons)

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
	dimmer.BackgroundTransparency = 0.42
	dimmer.BorderSizePixel = 0
	dimmer.Active = true
	dimmer.ZIndex = 30
	dimmer.Parent = sg

	local card = Instance.new("Frame")
	card.Name = "ChallengeCard"
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.fromScale(0.5, 0.5)
	card.Size = UDim2.fromOffset(720, 560)
	card.ZIndex = 32
	card.Parent = sg
	UiTheme.ApplyPanel(card, {
		accentTop = true,
		cornerRadius = 8,
		strokeColor = STROKE,
		strokeThickness = 1.2,
		transparency = 0.04,
	})
	rootCard = card

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 18)
	pad.PaddingRight = UDim.new(0, 18)
	pad.PaddingTop = UDim.new(0, 14)
	pad.PaddingBottom = UDim.new(0, 12)
	pad.Parent = card

	-- Top Header Row
	local topRow = Instance.new("Frame")
	topRow.Name = "TopHeaderRow"
	topRow.Size = UDim2.new(1, 0, 0, 44)
	topRow.BackgroundTransparency = 1
	topRow.ZIndex = 33
	topRow.Parent = card

	local hdrIcon = Instance.new("ImageLabel")
	hdrIcon.Name = "HeaderIcon"
	hdrIcon.AnchorPoint = Vector2.new(0, 0.5)
	hdrIcon.Position = UDim2.new(0, 0, 0.5, 0)
	hdrIcon.Size = UDim2.fromOffset(26, 26)
	hdrIcon.BackgroundTransparency = 1
	hdrIcon.Image = UiTheme.Icons.tuner
	hdrIcon.ScaleType = Enum.ScaleType.Fit
	hdrIcon.ZIndex = 34
	hdrIcon.Parent = topRow

	local hdr = Instance.new("TextLabel")
	hdr.Name = "HeaderTitle"
	hdr.Position = UDim2.fromOffset(34, 0)
	hdr.Size = UDim2.new(1, -298, 1, 0)
	hdr.BackgroundTransparency = 1
	hdr.Text = "ACOUSTIC TUNER // 0.0 Hz"
	hdr.TextTruncate = Enum.TextTruncate.AtEnd
	hdr.TextXAlignment = Enum.TextXAlignment.Left
	hdr.ZIndex = 34
	hdr.FontFace = UiTheme.FontFaces.HeaderHeavy
	hdr.TextColor3 = BONE
	hdr.TextSize = 20
	hdr.Parent = topRow
	headerTitle = hdr

	local helpBtn = makeRefinedButton(
		topRow,
		"Btn_Help",
		"HELP",
		"secondary",
		UDim2.fromOffset(96, 44),
		UDim2.new(1, -254, 0, 0),
		UiTheme.Icons.fieldManual,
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

	local abortBtn = makeRefinedButton(
		topRow,
		"Btn_Abort",
		"ABORT",
		"danger",
		UDim2.fromOffset(150, 44),
		UDim2.new(1, -150, 0, 0),
		UiTheme.Icons.close,
		14
	)
	attachButtonKeyBadge(abortBtn, Enum.KeyCode.Escape, Enum.KeyCode.ButtonB)
	local abortLbl = abortBtn:FindFirstChild("Label")
	if abortLbl and abortLbl:IsA("TextLabel") then
		abortLbl.Position = UDim2.new(0, 38, 0, 0)
		abortLbl.Size = UDim2.new(1, -100, 1, 0)
	end
	local abortIcon = abortBtn:FindFirstChild("Icon")
	if abortIcon and abortIcon:IsA("ImageLabel") then
		abortIcon.Position = UDim2.new(0, 10, 0.5, 0)
		abortIcon.Size = UDim2.fromOffset(20, 20)
	end
	abortBtn.Activated:Connect(function()
		AudioController.PlayUiClick(0.9)
		ChallengeController.Close(true)
	end)

	-- Safety Telemetry Strip
	local sStrip = Instance.new("Frame")
	sStrip.Name = "SafetyStrip"
	sStrip.Position = UDim2.fromOffset(0, 50)
	sStrip.Size = UDim2.new(1, 0, 0, 44)
	sStrip.ZIndex = 33
	sStrip.Parent = card
	UiTheme.ApplyPanel(sStrip, {
		bg = BG,
		cornerRadius = 6,
		strokeColor = STROKE,
		strokeThickness = 1,
		transparency = 0.08,
	})

	local warnDot = Instance.new("Frame")
	warnDot.Name = "EchoDot"
	warnDot.AnchorPoint = Vector2.new(0, 0.5)
	warnDot.Position = UDim2.new(0, 12, 0.5, 0)
	warnDot.Size = UDim2.fromOffset(8, 8)
	warnDot.BackgroundColor3 = TEAL
	warnDot.BorderSizePixel = 0
	warnDot.ZIndex = 35
	warnDot.Parent = sStrip
	addCorner(warnDot, 4)
	echoWarnDot = warnDot

	local warnLbl = Instance.new("TextLabel")
	warnLbl.Position = UDim2.fromOffset(28, 0)
	warnLbl.Size = UDim2.new(1, -204, 1, 0)
	warnLbl.BackgroundTransparency = 1
	warnLbl.Text = "ECHO: CLEAR  |  NOISE 0dB"
	warnLbl.TextXAlignment = Enum.TextXAlignment.Left
	warnLbl.TextTruncate = Enum.TextTruncate.AtEnd
	warnLbl.ZIndex = 35
	UiTheme.ApplyMono(warnLbl, 13, TEAL)
	warnLbl.Parent = sStrip
	echoWarnLbl = warnLbl

	local lureBtn = makeRefinedButton(
		sStrip,
		"Btn_QuickLure",
		"THROW LURE",
		"secondary",
		UDim2.fromOffset(168, 36),
		UDim2.new(1, -172, 0, 4),
		nil,
		13
	)
	UiTheme.ApplyButton(lureBtn, AMBER, { fillMix = 0.16, textColor = AMBER, strokeThickness = 1 })
	attachButtonKeyBadge(lureBtn, Enum.KeyCode.G, Enum.KeyCode.ButtonY)
	local lureLbl = lureBtn:FindFirstChild("Label")
	if lureLbl and lureLbl:IsA("TextLabel") then
		lureLbl.TextXAlignment = Enum.TextXAlignment.Left
		lureLbl.Position = UDim2.new(0, 12, 0, 0)
		lureLbl.Size = UDim2.new(1, -54, 1, 0)
	end
	lureBtn.Activated:Connect(function()
		if onThrowLureCb then onThrowLureCb() end
	end)

	-- Signal Window Timer Bar (MakeMeter recessed track style)
	local tBg = Instance.new("Frame")
	tBg.Name = "TimerTrack"
	tBg.Position = UDim2.fromOffset(0, 100)
	tBg.Size = UDim2.new(1, 0, 0, 8)
	tBg.BackgroundColor3 = BG
	tBg.BorderSizePixel = 0
	tBg.ClipsDescendants = true
	tBg.ZIndex = 33
	tBg.Parent = card
	addCorner(tBg, 4)
	makeStroke(tBg, STROKE, 1, 0)

	local tFill = Instance.new("Frame")
	tFill.Name = "TimerFill"
	tFill.Size = UDim2.fromScale(1, 1)
	tFill.BackgroundColor3 = TEAL
	tFill.BorderSizePixel = 0
	tFill.ZIndex = 34
	tFill.Parent = tBg
	addCorner(tFill, 4)
	local tGrad = Instance.new("UIGradient")
	tGrad.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(165, 170, 176)),
		ColorSequenceKeypoint.new(1, Color3.new(1, 1, 1)),
	})
	tGrad.Parent = tFill
	timerBarFill = tFill

	-- Goal Header Banner (MakeBanner style, preserving GoalHeaderBar / GoalText names)
	local goalBar = UiTheme.MakeBanner(card, "GOAL: Match the target signal.", "info")
	goalBar.Name = "GoalHeaderBar"
	goalBar.Position = UDim2.fromOffset(0, 114)
	goalBar.Size = UDim2.new(1, 0, 0, 36)
	bumpZIndex(goalBar, 33)
	local gLbl = goalBar:FindFirstChild("Label") :: TextLabel
	gLbl.Name = "GoalText"
	gLbl.TextSize = 14
	gLbl.TextWrapped = true
	gLbl.TextTruncate = Enum.TextTruncate.None
	gLbl.ZIndex = 35
	goalHeaderLbl = gLbl

	-- Live Status Banner
	local stBanner = Instance.new("TextLabel")
	stBanner.Name = "StatusBanner"
	stBanner.Position = UDim2.fromOffset(2, 154)
	stBanner.Size = UDim2.new(1, -4, 0, 20)
	stBanner.BackgroundTransparency = 1
	stBanner.Text = "READY"
	stBanner.TextTruncate = Enum.TextTruncate.AtEnd
	stBanner.TextXAlignment = Enum.TextXAlignment.Left
	stBanner.ZIndex = 34
	UiTheme.ApplyMono(stBanner, 13, MUTED)
	stBanner.Parent = card
	statusBanner = stBanner

	local BODY_Y = 178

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
	scope.Size = UDim2.new(1, 0, 0, 92)
	scope.ClipsDescendants = true
	scope.ZIndex = 34
	scope.Parent = tb
	UiTheme.ApplyPanel(scope, {
		bg = BG,
		cornerRadius = 8,
		strokeColor = STROKE,
		strokeThickness = 1.2,
		transparency = 0,
		withScanlines = true,
	})
	scopeStroke = scope:FindFirstChildOfClass("UIStroke")

	local centerLine = Instance.new("Frame")
	centerLine.Position = UDim2.fromScale(0, 0.52)
	centerLine.Size = UDim2.new(1, 0, 0, 1)
	centerLine.BackgroundColor3 = STROKE
	centerLine.BackgroundTransparency = 0.45
	centerLine.BorderSizePixel = 0
	centerLine.ZIndex = 34
	centerLine.Parent = scope

	for _, yGrid in ipairs({ 0.24, 0.80 }) do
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
	legend.Text = "TEAL = TARGET WAVE   |   BONE = YOUR WAVE (TEAL WHEN LOCKED)"
	legend.TextXAlignment = Enum.TextXAlignment.Right
	legend.ZIndex = 38
	UiTheme.ApplyMono(legend, 11, MUTED)
	legend.Parent = scope

	table.clear(targetTolBars)
	table.clear(targetWaveBars)
	table.clear(playerWaveBars)
	for _ = 1, 28 do
		local tol = Instance.new("Frame")
		tol.AnchorPoint = Vector2.new(0.5, 0.5)
		tol.Size = UDim2.fromOffset(14, 22)
		tol.BackgroundColor3 = TEAL
		tol.BackgroundTransparency = 0.86
		tol.BorderSizePixel = 0
		tol.ZIndex = 35
		tol.Parent = scope
		addCorner(tol, 3)
		table.insert(targetTolBars, tol)

		local tDot = Instance.new("Frame")
		tDot.AnchorPoint = Vector2.new(0.5, 0.5)
		tDot.Size = UDim2.fromOffset(7, 7)
		tDot.BackgroundColor3 = TEAL
		tDot.BackgroundTransparency = 0.12
		tDot.BorderSizePixel = 0
		tDot.ZIndex = 36
		tDot.Parent = scope
		addCorner(tDot, 4)
		table.insert(targetWaveBars, tDot)

		local pDot = Instance.new("Frame")
		pDot.AnchorPoint = Vector2.new(0.5, 0.5)
		pDot.Size = UDim2.fromOffset(9, 9)
		pDot.BackgroundColor3 = BONE
		pDot.BorderSizePixel = 0
		pDot.ZIndex = 37
		pDot.Parent = scope
		addCorner(pDot, 5)
		table.insert(playerWaveBars, pDot)
	end

	-- Match Meter + Freq/Phase Status Chips Row
	local liveRow = Instance.new("Frame")
	liveRow.Position = UDim2.fromOffset(0, 98)
	liveRow.Size = UDim2.new(1, 0, 0, 40)
	liveRow.BackgroundTransparency = 1
	liveRow.ZIndex = 34
	liveRow.Parent = tb

	local meterFrame, setMeterFn = UiTheme.MakeMeter(liveRow, "TuneMatchMeter", "SIGNAL MATCH", TEAL)
	meterFrame.Size = UDim2.new(0.43, 0, 0, 38)
	meterFrame.Position = UDim2.fromOffset(0, 1)
	bumpZIndex(meterFrame, 35)
	setTuneMatchMeter = setMeterFn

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

	local fChip, setFChip = UiTheme.MakeChip(liveRow, "FREQ: LOW (+)", "empty")
	fChip.Name = "FreqStatusChip"
	fChip.AutomaticSize = Enum.AutomaticSize.None
	fChip.Position = UDim2.new(0.45, 0, 0, 5)
	fChip.Size = UDim2.new(0.265, 0, 0, 30)
	fChip.ZIndex = 35
	local fChipLbl = fChip:FindFirstChild("Label")
	if fChipLbl and fChipLbl:IsA("TextLabel") then
		fChipLbl.Size = UDim2.fromScale(1, 1)
		fChipLbl.AutomaticSize = Enum.AutomaticSize.None
		fChipLbl.TextSize = 12
		fChipLbl.ZIndex = 36
	end
	tuneFreqChipFrame = fChip
	setTuneFreqChip = setFChip

	local pChip, setPChip = UiTheme.MakeChip(liveRow, "PHASE: OFF (+)", "empty")
	pChip.Name = "PhaseStatusChip"
	pChip.AutomaticSize = Enum.AutomaticSize.None
	pChip.Position = UDim2.new(0.735, 0, 0, 5)
	pChip.Size = UDim2.new(0.265, 0, 0, 30)
	pChip.ZIndex = 35
	local pChipLbl = pChip:FindFirstChild("Label")
	if pChipLbl and pChipLbl:IsA("TextLabel") then
		pChipLbl.Size = UDim2.fromScale(1, 1)
		pChipLbl.AutomaticSize = Enum.AutomaticSize.None
		pChipLbl.TextSize = 12
		pChipLbl.ZIndex = 36
	end
	tunePhaseChipFrame = pChip
	setTunePhaseChip = setPChip

	-- Frequency Controls Row (44px touch-safe buttons)
	local fRow = Instance.new("Frame")
	fRow.Position = UDim2.fromOffset(0, 144)
	fRow.Size = UDim2.new(1, 0, 0, 44)
	fRow.BackgroundTransparency = 1
	fRow.ZIndex = 34
	fRow.Parent = tb

	local fLbl = Instance.new("TextLabel")
	fLbl.Size = UDim2.new(0.47, 0, 1, 0)
	fLbl.BackgroundTransparency = 1
	fLbl.Text = "FREQ  2.0 Hz"
	fLbl.TextXAlignment = Enum.TextXAlignment.Left
	fLbl.TextTruncate = Enum.TextTruncate.AtEnd
	fLbl.ZIndex = 35
	UiTheme.ApplyMono(fLbl, 14, BONE)
	fLbl.Parent = fRow
	freqValLbl = fLbl

	local freqSpecs = {
		{ name = "Btn_FreqDownBig", text = "-1.0", delta = -1.0, x = 0.48, w = 78, accent = nil },
		{ name = "Btn_FreqDown", text = "-0.2", delta = -0.2, x = 0.61, w = 80, accent = TEAL },
		{ name = "Btn_FreqUp", text = "+0.2", delta = 0.2, x = 0.74, w = 80, accent = TEAL },
		{ name = "Btn_FreqUpBig", text = "+1.0", delta = 1.0, x = 0.87, w = 78, accent = nil },
	}
	for _, sp in ipairs(freqSpecs) do
		local btn = makeRefinedButton(fRow, sp.name, sp.text, "secondary", UDim2.fromOffset(sp.w, 44), UDim2.new(sp.x, 0, 0, 0), nil, 15)
		if sp.accent then
			UiTheme.ApplyButton(btn, sp.accent, { fillMix = 0.14, textColor = sp.accent, strokeThickness = 1 })
		end
		local l = btn:FindFirstChild("Label")
		if l and l:IsA("TextLabel") then l.FontFace = UiTheme.FontFaces.Mono end
		btn.Activated:Connect(function() stepFreq(sp.delta) end)
		table.insert(tuneStepButtons, btn)
	end

	-- Phase Controls Row (44px touch-safe buttons)
	local pRow = Instance.new("Frame")
	pRow.Position = UDim2.fromOffset(0, 194)
	pRow.Size = UDim2.new(1, 0, 0, 44)
	pRow.BackgroundTransparency = 1
	pRow.ZIndex = 34
	pRow.Parent = tb

	local pLbl = Instance.new("TextLabel")
	pLbl.Size = UDim2.new(0.47, 0, 1, 0)
	pLbl.BackgroundTransparency = 1
	pLbl.Text = "PHASE  060 deg"
	pLbl.TextXAlignment = Enum.TextXAlignment.Left
	pLbl.TextTruncate = Enum.TextTruncate.AtEnd
	pLbl.ZIndex = 35
	UiTheme.ApplyMono(pLbl, 14, BONE)
	pLbl.Parent = pRow
	phaseValLbl = pLbl

	local phaseSpecs = {
		{ name = "Btn_PhaseDownBig", text = "-45", delta = -45, x = 0.48, w = 78, accent = nil },
		{ name = "Btn_PhaseDown", text = "-10", delta = -10, x = 0.61, w = 80, accent = TEAL },
		{ name = "Btn_PhaseUp", text = "+10", delta = 10, x = 0.74, w = 80, accent = TEAL },
		{ name = "Btn_PhaseUpBig", text = "+45", delta = 45, x = 0.87, w = 78, accent = nil },
	}
	for _, sp in ipairs(phaseSpecs) do
		local btn = makeRefinedButton(pRow, sp.name, sp.text, "secondary", UDim2.fromOffset(sp.w, 44), UDim2.new(sp.x, 0, 0, 0), nil, 15)
		if sp.accent then
			UiTheme.ApplyButton(btn, sp.accent, { fillMix = 0.14, textColor = sp.accent, strokeThickness = 1 })
		end
		local l = btn:FindFirstChild("Label")
		if l and l:IsA("TextLabel") then l.FontFace = UiTheme.FontFaces.Mono end
		btn.Activated:Connect(function() stepPhase(sp.delta) end)
		table.insert(tuneStepButtons, btn)
	end

	-- Adaptive Control Hints Row (Keycaps / Gamepad Glyphs / Round Touch Buttons)
	local tCtrl = Instance.new("Frame")
	tCtrl.Name = "TuneControlsRow"
	tCtrl.Position = UDim2.fromOffset(0, 246)
	tCtrl.Size = UDim2.new(1, 0, 0, 48)
	tCtrl.BackgroundTransparency = 1
	tCtrl.ZIndex = 34
	tCtrl.Parent = tb
	local tCtrlLay = Instance.new("UIListLayout")
	tCtrlLay.FillDirection = Enum.FillDirection.Horizontal
	tCtrlLay.VerticalAlignment = Enum.VerticalAlignment.Center
	tCtrlLay.Padding = UDim.new(0, 14)
	tCtrlLay.SortOrder = Enum.SortOrder.LayoutOrder
	tCtrlLay.Parent = tCtrl
	tuneControlsRow = tCtrl

	local lockBtn = makeRefinedButton(tb, "Btn_LockFrequency", "LOCK BAND", "secondary", UDim2.new(1, 0, 0, 50), UDim2.new(0, 0, 1, -50), UiTheme.Icons.tuner, 16)
	attachButtonKeyBadge(lockBtn, Enum.KeyCode.Space, Enum.KeyCode.ButtonA)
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
		chCard.Position = UDim2.fromOffset(0, (chIdx - 1) * 180)
		chCard.Size = UDim2.new(1, 0, 0, 168)
		chCard.ZIndex = 34
		chCard.Parent = fltB
		UiTheme.ApplyPanel(chCard, {
			accentTop = true,
			cornerRadius = 8,
			strokeColor = STROKE,
			strokeThickness = 1,
			transparency = 0.04,
		})

		local telLbl = Instance.new("TextLabel")
		telLbl.Position = UDim2.fromOffset(14, 10)
		telLbl.Size = UDim2.new(1, -28, 0, 22)
		telLbl.BackgroundTransparency = 1
		telLbl.Text = "CHANNEL " .. tostring(chIdx)
		telLbl.TextXAlignment = Enum.TextXAlignment.Left
		telLbl.TextTruncate = Enum.TextTruncate.AtEnd
		telLbl.ZIndex = 36
		UiTheme.ApplyMono(telLbl, 14, TEAL)
		telLbl.Parent = chCard

		local row = Instance.new("Frame")
		row.Position = UDim2.fromOffset(14, 40)
		row.Size = UDim2.new(1, -28, 0, 56)
		row.BackgroundTransparency = 1
		row.ZIndex = 35
		row.Parent = chCard
		local lay = Instance.new("UIListLayout")
		lay.FillDirection = Enum.FillDirection.Horizontal
		lay.SortOrder = Enum.SortOrder.LayoutOrder
		lay.Padding = UDim.new(0, 6)
		lay.Parent = row

		local selBtn = makeRefinedButton(
			chCard,
			"Btn_SelectCh_" .. tostring(chIdx),
			string.format("VERIFY & CACHE CHANNEL %d", chIdx),
			"secondary",
			UDim2.new(1, -28, 0, 46),
			UDim2.fromOffset(14, 108),
			nil,
			15
		)
		local kbKey = if chIdx == 1 then Enum.KeyCode.One else Enum.KeyCode.Two
		local gpKey = if chIdx == 1 then Enum.KeyCode.ButtonX else Enum.KeyCode.ButtonY
		attachButtonKeyBadge(selBtn, kbKey, gpKey)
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
	patChipsRow.Position = UDim2.fromOffset(0, 2)
	patChipsRow.Size = UDim2.new(1, 0, 0, 110)
	patChipsRow.BackgroundTransparency = 1
	patChipsRow.ZIndex = 34
	patChipsRow.Parent = patB
	patternChipsContainer = patChipsRow

	local patChipsLayout = Instance.new("UIListLayout")
	patChipsLayout.FillDirection = Enum.FillDirection.Horizontal
	patChipsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	patChipsLayout.Padding = UDim.new(0, 8)
	patChipsLayout.Parent = patChipsRow

	local replayBtn = makeRefinedButton(patB, "Btn_ReplayTones", "REPLAY TONE SEQUENCE", "secondary", UDim2.new(1, 0, 0, 46), UDim2.fromOffset(0, 120), UiTheme.Icons.tuner, 15)
	replayBtn.Activated:Connect(function()
		if cachedPattern and #cachedPattern.tones > 0 and playToneSequence then
			playToneSequence(cachedPattern.tones, true)
		end
	end)

	local guideBox = Instance.new("Frame")
	guideBox.Position = UDim2.fromOffset(0, 176)
	guideBox.Size = UDim2.new(1, 0, 0, 116)
	guideBox.ZIndex = 34
	guideBox.Parent = patB
	UiTheme.ApplyPanel(guideBox, {
		bg = BG,
		cornerRadius = 8,
		strokeColor = STROKE,
		strokeThickness = 1,
		transparency = 0.08,
	})

	local pGuide = Instance.new("TextLabel")
	pGuide.Position = UDim2.fromOffset(14, 10)
	pGuide.Size = UDim2.new(1, -28, 1, -20)
	pGuide.BackgroundTransparency = 1
	pGuide.Text = ""
	pGuide.TextWrapped = true
	pGuide.TextXAlignment = Enum.TextXAlignment.Left
	pGuide.TextYAlignment = Enum.TextYAlignment.Top
	pGuide.LineHeight = 1.2
	pGuide.ZIndex = 36
	UiTheme.ApplyBody(pGuide, 14, BONE)
	pGuide.Parent = guideBox
	patternGuideText = pGuide

	local gotItBtn = makeRefinedButton(patB, "Btn_ClosePattern", "GOT IT - GO TO CONSOLE B", "primary", UDim2.new(1, 0, 0, 50), UDim2.new(0, 0, 1, -50), nil, 16)
	attachButtonKeyBadge(gotItBtn, Enum.KeyCode.Space, Enum.KeyCode.ButtonA)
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
	cacheBar.Size = UDim2.new(1, 0, 0, 38)
	cacheBar.ZIndex = 34
	cacheBar.Parent = rtB
	UiTheme.ApplyPanel(cacheBar, {
		bg = BG,
		cornerRadius = 6,
		strokeColor = STROKE,
		strokeThickness = 1,
		transparency = 0.08,
	})

	local cacheLbl = Instance.new("TextLabel")
	cacheLbl.Position = UDim2.fromOffset(12, 0)
	cacheLbl.Size = UDim2.new(0.42, 0, 1, 0)
	cacheLbl.BackgroundTransparency = 1
	cacheLbl.Text = "CODE:"
	cacheLbl.TextXAlignment = Enum.TextXAlignment.Left
	cacheLbl.TextTruncate = Enum.TextTruncate.AtEnd
	cacheLbl.ZIndex = 36
	UiTheme.ApplyMono(cacheLbl, 13, TEAL)
	cacheLbl.Parent = cacheBar
	routeCacheHintLbl = cacheLbl

	local remRow = Instance.new("Frame")
	remRow.AnchorPoint = Vector2.new(1, 0.5)
	remRow.Position = UDim2.new(1, -10, 0.5, 0)
	remRow.Size = UDim2.new(0, 390, 0, 26)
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
	slotsRow.Size = UDim2.new(1, 0, 0, 72)
	slotsRow.BackgroundTransparency = 1
	slotsRow.ZIndex = 34
	slotsRow.Parent = rtB
	routeSlotsContainer = slotsRow
	local sLayout = Instance.new("UIListLayout")
	sLayout.FillDirection = Enum.FillDirection.Horizontal
	sLayout.SortOrder = Enum.SortOrder.LayoutOrder
	sLayout.Padding = UDim.new(0, 8)
	sLayout.Parent = slotsRow

	local rtLive = Instance.new("TextLabel")
	rtLive.Position = UDim2.fromOffset(2, 124)
	rtLive.Size = UDim2.new(1, -4, 0, 22)
	rtLive.BackgroundTransparency = 1
	rtLive.Text = "ENTERED: 0 / 5 TONES"
	rtLive.TextXAlignment = Enum.TextXAlignment.Left
	rtLive.ZIndex = 35
	UiTheme.ApplyHeader(rtLive, 14, BONE)
	rtLive.Parent = rtB
	routeLiveFeedbackLbl = rtLive

	local toneRow = Instance.new("Frame")
	toneRow.Position = UDim2.fromOffset(0, 152)
	toneRow.Size = UDim2.new(1, 0, 0, 62)
	toneRow.BackgroundTransparency = 1
	toneRow.ZIndex = 34
	toneRow.Parent = rtB
	local tLayout = Instance.new("UIListLayout")
	tLayout.FillDirection = Enum.FillDirection.Horizontal
	tLayout.SortOrder = Enum.SortOrder.LayoutOrder
	tLayout.Padding = UDim.new(0, 12)
	tLayout.Parent = toneRow

	local toneKeyCodes = { Enum.KeyCode.One, Enum.KeyCode.Two, Enum.KeyCode.Three, Enum.KeyCode.Four }
	local toneGpCodes = { Enum.KeyCode.DPadLeft, Enum.KeyCode.DPadUp, Enum.KeyCode.DPadRight, Enum.KeyCode.DPadDown }
	for idx, tone in ipairs(Config.RouteTones) do
		local toneCol = getToneColor(tone)
		local tbBtn = makeRefinedButton(toneRow, "Btn_Tone_" .. tone, tone, "secondary", UDim2.new(0.25, -9, 0, 60), nil, nil, 19)
		tbBtn.LayoutOrder = idx
		UiTheme.ApplyButton(tbBtn, toneCol, {
			fillMix = 0.24,
			textColor = toneCol,
			strokeThickness = 1.8,
		})
		local lbl = tbBtn:FindFirstChild("Label")
		if lbl and lbl:IsA("TextLabel") then
			lbl.TextXAlignment = Enum.TextXAlignment.Left
			lbl.Position = UDim2.new(0, 14, 0, 0)
			lbl.Size = UDim2.new(1, -56, 1, 0)
		end
		attachButtonKeyBadge(tbBtn, toneKeyCodes[idx] or Enum.KeyCode.One, toneGpCodes[idx])
		tbBtn.Activated:Connect(function()
			if #enteredSeq >= activePatternLen then return end
			playSingleTone(tone)
			table.insert(enteredSeq, tone)
			refreshRouteSlots()
		end)
	end

	local rtCtrl = Instance.new("Frame")
	rtCtrl.Name = "RouteControlsRow"
	rtCtrl.Position = UDim2.fromOffset(0, 222)
	rtCtrl.Size = UDim2.new(1, 0, 0, 48)
	rtCtrl.BackgroundTransparency = 1
	rtCtrl.ZIndex = 34
	rtCtrl.Parent = rtB
	local rtCtrlLay = Instance.new("UIListLayout")
	rtCtrlLay.FillDirection = Enum.FillDirection.Horizontal
	rtCtrlLay.VerticalAlignment = Enum.VerticalAlignment.Center
	rtCtrlLay.Padding = UDim.new(0, 14)
	rtCtrlLay.SortOrder = Enum.SortOrder.LayoutOrder
	rtCtrlLay.Parent = rtCtrl
	routeControlsRow = rtCtrl

	local clearBtn = makeRefinedButton(rtB, "Btn_ClearSeq", "CLEAR", "secondary", UDim2.new(0.30, -6, 0, 50), UDim2.new(0, 0, 1, -50), nil, 15)
	attachButtonKeyBadge(clearBtn, Enum.KeyCode.X, Enum.KeyCode.ButtonX)
	clearBtn.Activated:Connect(function()
		AudioController.PlayUiClick(0.85)
		table.clear(enteredSeq)
		refreshRouteSlots()
	end)

	local transmitBtn = makeRefinedButton(rtB, "Btn_TransmitSeq", "TRANSMIT CODE", "secondary", UDim2.new(0.70, -6, 0, 50), UDim2.new(0.30, 6, 1, -50), nil, 16)
	attachButtonKeyBadge(transmitBtn, Enum.KeyCode.Space, Enum.KeyCode.ButtonA)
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
	hsTopRow.Size = UDim2.new(1, 0, 0, 30)
	hsTopRow.BackgroundTransparency = 1
	hsTopRow.ZIndex = 34
	hsTopRow.Parent = hsB

	local hsCount = Instance.new("TextLabel")
	hsCount.Size = UDim2.new(0.55, 0, 1, 0)
	hsCount.BackgroundTransparency = 1
	hsCount.Text = "HANDSHAKE PULSE 1 / 3"
	hsCount.TextXAlignment = Enum.TextXAlignment.Left
	hsCount.ZIndex = 35
	UiTheme.ApplyHeader(hsCount, 16, TEAL)
	hsCount.Parent = hsTopRow
	hsCounterLbl = hsCount

	local hsProgRow = Instance.new("Frame")
	hsProgRow.AnchorPoint = Vector2.new(1, 0.5)
	hsProgRow.Position = UDim2.new(1, 0, 0.5, 0)
	hsProgRow.Size = UDim2.new(0.45, 0, 0, 26)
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
	hsCard.Size = UDim2.new(1, 0, 0, 190)
	hsCard.ZIndex = 34
	hsCard.Parent = hsB
	UiTheme.ApplyPanel(hsCard, {
		bg = BG,
		accentTop = true,
		cornerRadius = 8,
		strokeColor = STROKE,
		strokeThickness = 1.2,
		transparency = 0.04,
		withScanlines = true,
	})
	hsCardRef = hsCard

	local hTone, setHTone = UiTheme.MakeChip(hsCard, "TONE: MID", "done")
	hTone.Name = "ToneBadge"
	hTone.AnchorPoint = Vector2.new(0.5, 0)
	hTone.Position = UDim2.new(0.5, 0, 0, 16)
	hTone.Size = UDim2.fromOffset(170, 36)
	hTone.ZIndex = 36
	local hToneLbl = hTone:FindFirstChild("Label")
	if hToneLbl and hToneLbl:IsA("TextLabel") then
		hToneLbl.TextSize = 16
		hToneLbl.ZIndex = 37
	end
	hsToneBadge = hTone
	setHsToneChip = setHTone

	local hHz = Instance.new("TextLabel")
	hHz.Position = UDim2.fromOffset(12, 64)
	hHz.Size = UDim2.new(1, -24, 0, 50)
	hHz.BackgroundTransparency = 1
	hHz.Text = "+4.2 Hz"
	hHz.TextXAlignment = Enum.TextXAlignment.Center
	hHz.ZIndex = 36
	UiTheme.ApplyMono(hHz, 38, TEAL)
	hHz.Parent = hsCard
	hsHzLbl = hHz

	local hTel = Instance.new("TextLabel")
	hTel.Position = UDim2.fromOffset(16, 124)
	hTel.Size = UDim2.new(1, -32, 0, 48)
	hTel.BackgroundTransparency = 1
	hTel.Text = "PHASE: 0 deg SYNC | CARRIER VALID"
	hTel.TextWrapped = true
	hTel.TextXAlignment = Enum.TextXAlignment.Center
	hTel.ZIndex = 36
	UiTheme.ApplyMono(hTel, 15, BONE)
	hTel.Parent = hsCard
	hsTelemetryLbl = hTel

	local hsGuide = UiTheme.MakeBanner(hsB, "RULE: ACCEPT positive (+) SYNC carriers. REJECT negative (-), 0.0 Hz, or 180 deg ECHO Mimic spoofs!", "warn")
	hsGuide.Position = UDim2.fromOffset(0, 238)
	hsGuide.Size = UDim2.new(1, 0, 0, 46)
	bumpZIndex(hsGuide, 34)
	local hsGuideLbl = hsGuide:FindFirstChild("Label")
	if hsGuideLbl and hsGuideLbl:IsA("TextLabel") then
		hsGuideLbl.TextSize = 13
		hsGuideLbl.TextWrapped = true
		hsGuideLbl.TextTruncate = Enum.TextTruncate.None
		hsGuideLbl.ZIndex = 36
	end

	local acceptBtn = makeRefinedButton(hsB, "Btn_HsAccept", "ACCEPT GENUINE", "primary", UDim2.new(0.49, 0, 0, 56), UDim2.new(0, 0, 1, -56), nil, 17)
	attachButtonKeyBadge(acceptBtn, Enum.KeyCode.One, Enum.KeyCode.ButtonA)
	acceptBtn.Activated:Connect(function()
		submitHandshakeDecision("Accept")
	end)

	local rejectBtn = makeRefinedButton(hsB, "Btn_HsReject", "REJECT MIMIC", "danger", UDim2.new(0.49, 0, 0, 56), UDim2.new(0.51, 0, 1, -56), nil, 17)
	attachButtonKeyBadge(rejectBtn, Enum.KeyCode.Two, Enum.KeyCode.ButtonX)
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
	phTopRow.Position = UDim2.fromOffset(0, 0)
	phTopRow.Size = UDim2.new(1, 0, 0, 28)
	phTopRow.BackgroundTransparency = 1
	phTopRow.ZIndex = 34
	phTopRow.Parent = phB

	local phLive = Instance.new("TextLabel")
	phLive.Size = UDim2.new(0.68, 0, 1, 0)
	phLive.BackgroundTransparency = 1
	phLive.Text = "NEEDLE: WAIT FOR TEAL TARGET BAND..."
	phLive.TextXAlignment = Enum.TextXAlignment.Left
	phLive.TextTruncate = Enum.TextTruncate.AtEnd
	phLive.ZIndex = 35
	UiTheme.ApplyHeader(phLive, 15, AMBER)
	phLive.Parent = phTopRow
	phaseLiveLbl = phLive

	local phProgRow = Instance.new("Frame")
	phProgRow.AnchorPoint = Vector2.new(1, 0.5)
	phProgRow.Position = UDim2.new(1, 0, 0.5, 0)
	phProgRow.Size = UDim2.new(0.32, 0, 0, 26)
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
	track.Position = UDim2.fromOffset(0, 36)
	track.Size = UDim2.new(1, 0, 0, 90)
	track.ZIndex = 34
	track.Parent = phB
	UiTheme.ApplyPanel(track, {
		bg = BG,
		cornerRadius = 8,
		strokeColor = STROKE,
		strokeThickness = 1.4,
		transparency = 0,
		withScanlines = true,
	})

	local trackMid = Instance.new("Frame")
	trackMid.Position = UDim2.fromScale(0, 0.5)
	trackMid.Size = UDim2.new(1, 0, 0, 1)
	trackMid.BackgroundColor3 = STROKE
	trackMid.BackgroundTransparency = 0.5
	trackMid.BorderSizePixel = 0
	trackMid.ZIndex = 34
	trackMid.Parent = track

	local band = Instance.new("Frame")
	band.Name = "TargetBand"
	band.AnchorPoint = Vector2.new(0.5, 0)
	band.Position = UDim2.fromScale(0.5, 0)
	band.Size = UDim2.fromScale(0.36, 1)
	band.BackgroundColor3 = TEAL
	band.BackgroundTransparency = 0.72
	band.BorderSizePixel = 0
	band.ZIndex = 35
	band.Parent = track
	addCorner(band, 4)
	makeStroke(band, TEAL, 1.6, 0.1)
	phaseZoneBand = band

	local bandLbl = Instance.new("TextLabel")
	bandLbl.Size = UDim2.fromScale(1, 1)
	bandLbl.BackgroundTransparency = 1
	bandLbl.Text = "TARGET ZONE"
	bandLbl.TextTransparency = 0.15
	bandLbl.ZIndex = 36
	UiTheme.ApplyHeader(bandLbl, 14, BONE)
	bandLbl.Parent = band

	local needle = Instance.new("Frame")
	needle.Name = "PhaseNeedle"
	needle.AnchorPoint = Vector2.new(0.5, 0.5)
	needle.Position = UDim2.fromScale(0.5, 0.5)
	needle.Size = UDim2.new(0, 8, 1, 12)
	needle.BackgroundColor3 = BONE
	needle.BorderSizePixel = 0
	needle.ZIndex = 38
	needle.Parent = track
	addCorner(needle, 4)
	makeStroke(needle, BG, 1.5, 0.25)
	phaseNeedle = needle

	local phGuideBox = Instance.new("Frame")
	phGuideBox.Position = UDim2.fromOffset(0, 136)
	phGuideBox.Size = UDim2.new(1, 0, 0, 106)
	phGuideBox.ZIndex = 34
	phGuideBox.Parent = phB
	UiTheme.ApplyPanel(phGuideBox, {
		bg = BG,
		cornerRadius = 8,
		strokeColor = STROKE,
		strokeThickness = 1,
		transparency = 0.08,
	})

	local phGuide = Instance.new("TextLabel")
	phGuide.Position = UDim2.fromOffset(14, 10)
	phGuide.Size = UDim2.new(1, -28, 1, -20)
	phGuide.BackgroundTransparency = 1
	phGuide.Text = ""
	phGuide.TextWrapped = true
	phGuide.TextXAlignment = Enum.TextXAlignment.Left
	phGuide.TextYAlignment = Enum.TextYAlignment.Top
	phGuide.LineHeight = 1.2
	phGuide.ZIndex = 36
	UiTheme.ApplyBody(phGuide, 14, BONE)
	phGuide.Parent = phGuideBox
	phaseGuideText = phGuide

	local phCtrl = Instance.new("Frame")
	phCtrl.Name = "PhaseControlsRow"
	phCtrl.Position = UDim2.fromOffset(0, 250)
	phCtrl.Size = UDim2.new(1, 0, 0, 48)
	phCtrl.BackgroundTransparency = 1
	phCtrl.ZIndex = 34
	phCtrl.Parent = phB
	local phCtrlLay = Instance.new("UIListLayout")
	phCtrlLay.FillDirection = Enum.FillDirection.Horizontal
	phCtrlLay.VerticalAlignment = Enum.VerticalAlignment.Center
	phCtrlLay.Padding = UDim.new(0, 16)
	phCtrlLay.SortOrder = Enum.SortOrder.LayoutOrder
	phCtrlLay.Parent = phCtrl
	phaseControlsRow = phCtrl

	local alignBtn = makeRefinedButton(phB, "Btn_AlignPhase", "LOCK ALIGNMENT", "secondary", UDim2.new(1, 0, 0, 50), UDim2.new(0, 0, 1, -50), UiTheme.Icons.reticle, 16)
	attachButtonKeyBadge(alignBtn, Enum.KeyCode.Space, Enum.KeyCode.ButtonA)
	alignBtn.Activated:Connect(submitActiveChallenge)
	phaseAlignBtn = alignBtn

	-- === FIRST-TIME DISMISSABLE TUTORIAL CARD OVERLAY ===
	local tutOv = Instance.new("Frame")
	tutOv.Name = "TutorialOverlay"
	tutOv.Position = UDim2.fromOffset(0, 48)
	tutOv.Size = UDim2.new(1, 0, 1, -48)
	tutOv.Active = true
	tutOv.Visible = false
	tutOv.ZIndex = 50
	tutOv.Parent = card
	UiTheme.ApplyPanel(tutOv, {
		accentTop = TEAL,
		cornerRadius = 8,
		strokeColor = TEAL,
		strokeThickness = 1.4,
		strokeTransparency = 0.35,
		transparency = 0.02,
	})
	tutorialOverlay = tutOv

	local tutPad = Instance.new("UIPadding")
	tutPad.PaddingLeft = UDim.new(0, 24)
	tutPad.PaddingRight = UDim.new(0, 24)
	tutPad.PaddingTop = UDim.new(0, 22)
	tutPad.PaddingBottom = UDim.new(0, 20)
	tutPad.Parent = tutOv

	local tIcon = Instance.new("ImageLabel")
	tIcon.Size = UDim2.fromOffset(40, 40)
	tIcon.Position = UDim2.fromOffset(0, 0)
	tIcon.BackgroundTransparency = 1
	tIcon.Image = UiTheme.Icons.tuner
	tIcon.ScaleType = Enum.ScaleType.Fit
	tIcon.ZIndex = 52
	tIcon.Parent = tutOv
	tutIconImg = tIcon

	local tTitle = Instance.new("TextLabel")
	tTitle.Position = UDim2.fromOffset(52, 2)
	tTitle.Size = UDim2.new(1, -52, 0, 38)
	tTitle.BackgroundTransparency = 1
	tTitle.Text = "HOW TO PLAY"
	tTitle.TextXAlignment = Enum.TextXAlignment.Left
	tTitle.TextTruncate = Enum.TextTruncate.AtEnd
	tTitle.ZIndex = 52
	tTitle.FontFace = UiTheme.FontFaces.HeaderHeavy
	tTitle.TextColor3 = TEAL
	tTitle.TextSize = 20
	tTitle.Parent = tutOv
	tutTitleLbl = tTitle

	local tDivider = Instance.new("Frame")
	tDivider.Position = UDim2.fromOffset(0, 48)
	tDivider.Size = UDim2.new(1, 0, 0, 1)
	tDivider.BackgroundColor3 = STROKE
	tDivider.BorderSizePixel = 0
	tDivider.ZIndex = 52
	tDivider.Parent = tutOv

	local tBody = Instance.new("TextLabel")
	tBody.Position = UDim2.fromOffset(0, 62)
	tBody.Size = UDim2.new(1, 0, 1, -128)
	tBody.BackgroundTransparency = 1
	tBody.Text = ""
	tBody.TextWrapped = true
	tBody.TextXAlignment = Enum.TextXAlignment.Left
	tBody.TextYAlignment = Enum.TextYAlignment.Top
	tBody.LineHeight = 1.3
	tBody.ZIndex = 52
	UiTheme.ApplyBody(tBody, 16, BONE)
	tBody.Parent = tutOv
	tutBodyLbl = tBody

	local tutBtn = makeRefinedButton(tutOv, "Btn_DismissTutorial", "GOT IT - START", "primary", UDim2.new(1, 0, 0, 50), UDim2.new(0, 0, 1, -50), nil, 16)
	tutBtn.ZIndex = 53
	local tutBtnLbl = tutBtn:FindFirstChild("Label")
	if tutBtnLbl and tutBtnLbl:IsA("TextLabel") then tutBtnLbl.ZIndex = 55 end
	attachButtonKeyBadge(tutBtn, Enum.KeyCode.Space, Enum.KeyCode.ButtonA)
	tutBtn.Activated:Connect(function()
		AudioController.PlayUiClick(1.1)
		dismissTutorial(true)
	end)

	if refreshInputModeUI then
		refreshInputModeUI(currentInputMode)
	end

	return sg
end

local function showBody(kind: ChallengeKind)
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
	if not wasOpen then
		CursorController.ClearManualFreeCursor()
		CursorController.PushUnlock("Minigame")
		if onStateChangeCb then onStateChangeCb(true) end
	end
	showTutorialForKind(kind, false)
	startAnimLoop()
end

local function populateFilterChannels(channels: { any })
	for chIdx = 1, 2 do
		local ref = filterChannels[chIdx]
		local data = channels[chIdx]
		if ref and typeof(data) == "table" then
			local tel = tostring(data.telemetry or "")
			local isSuspicious = string.find(tel, "%-") ~= nil or string.find(tel, "ECHO") ~= nil or string.find(tel, "DUPLICATE") ~= nil or string.find(tel, "MISMATCH") ~= nil or string.find(tel, "NULL") ~= nil
			ref.telemetryLbl.Text = string.format("CHANNEL %d  //  %s", chIdx, tel)
			ref.telemetryLbl.TextColor3 = if isSuspicious then AMBER else TEAL

			local topBar = ref.card:FindFirstChild("RZ_ThemeAccentTop")
			if topBar and topBar:IsA("Frame") then
				topBar.BackgroundColor3 = if isSuspicious then AMBER else TEAL
			end

			for _, c in ipairs(ref.chipsRow:GetChildren()) do
				if c:IsA("GuiObject") then c:Destroy() end
			end
			local tones = if typeof(data.tones) == "table" then data.tones :: { string } else {}
			local n = math.max(1, #tones)
			local frac = 1 / n
			for i, tone in ipairs(tones) do
				local col = getToneColor(tone)
				local chip = UiTheme.MakeChip(ref.chipsRow, string.format("%d: %s", i, tone), "done")
				chip.Name = "ChTone_" .. tostring(i)
				chip.LayoutOrder = i
				chip.AutomaticSize = Enum.AutomaticSize.None
				chip.Size = UDim2.new(frac, -5, 1, 0)
				chip.ZIndex = 36
				styleChipWithColor(chip, string.format("%d: %s", i, tone), col, UiTheme.DarkTint(col, 0.24), col, 1.5)
				local lbl = chip:FindFirstChild("Label")
				if lbl and lbl:IsA("TextLabel") then
					lbl.Size = UDim2.fromScale(1, 1)
					lbl.AutomaticSize = Enum.AutomaticSize.None
					lbl.FontFace = UiTheme.FontFaces.Mono
					lbl.TextSize = if n >= 6 then 15 else 17
					lbl.ZIndex = 37
				end
			end
		end
	end
end

local function applyAct1BandPayload(payload: any)
	tuneBandIndex = tonumber(payload.bandIndex) or 1
	tuneBandsTotal = tonumber(payload.bandsTotal) or Config.DampenerBandsPerStation
	tuneBandName = tostring(payload.bandName or ("BAND " .. tostring(tuneBandIndex)))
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
	local driftNote = if tuneDriftFreqAmp > 0 then " [DRIFTING]" else ""
	if headerTitle then
		headerTitle.Text = string.format("ACT I // BAND %d/%d: %s%s", tuneBandIndex, tuneBandsTotal, tuneBandName, driftNote)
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
			onCaptionCb(payload.message, 4.5)
		end
		return
	end

	if kind == "Act1TuneStart" then
		activeAttemptId = tonumber(payload.attemptId) or 0
		activeStationId = tostring(payload.stationId or "")
		activeIsSolo = payload.isSolo == true
		applyAct1BandPayload(payload)
		setGoalHeader("GOAL: Match FREQ & PHASE across all 3 bands. Track the teal target wave if it drifts!")
		setStatus("Align FREQ & PHASE until both chips lock TEAL, then press LOCK BAND.", BONE)
		showBody("Act1Tune")
	elseif kind == "Act1TuneBandAdvance" then
		AudioController.PlayUiClick(1.25)
		applyAct1BandPayload(payload)
		setStatus(tostring(payload.message or "BAND LOCKED! NEXT BAND..."), TEAL)
	elseif kind == "Act1TuneResult" then
		local ok = payload.ok == true
		local msg = tostring(payload.message or "")
		setStatus(msg, if ok then TEAL else CRIMSON)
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
		if headerTitle then headerTitle.Text = string.upper(activeStationId) .. " PANEL A // MIMIC FILTER" end
		setGoalHeader("GOAL: Select the GENUINE channel (POSITIVE Hz & SYNC OK). Reject the MIMIC SPOOF!")
		if typeof(payload.channels) == "table" then
			populateFilterChannels(payload.channels)
		end
		if typeof(payload.warning) == "string" and payload.warning ~= "" then
			AudioController.PlayUiError()
			setStatus(payload.warning, CRIMSON)
		else
			setStatus("Compare both Carrier Telemetry lines and verify the genuine signal.", BONE)
		end
		showBody("Act2Filter")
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
		if headerTitle then headerTitle.Text = string.upper(sid) .. " BYPASS // VERIFIED CODE" end
		rebuildPatternChips(pat)

		if activeIsSolo then
			setGoalHeader(string.format("1. Mimic purged! Enter these %d colours at %s Console B.", #pat, string.upper(sid)))
			if patternGuideText then
				patternGuideText.Text = string.format(
					"NEXT STEPS (SOLO):\n"
						.. "- Verified %d-tone code is pinned to your HUD.\n"
						.. "- Carry it to %s Console B, enter the colours, and pass the Mimic Handshake.",
					#pat,
					string.upper(sid)
				)
			end
		else
			setGoalHeader(string.format("1. Mimic purged! Call out these %d colours to %s Console B.", #pat, string.upper(sid)))
			if patternGuideText then
				patternGuideText.Text = string.format(
					"NEXT STEPS (CO-OP):\n"
						.. "- Call out all %d colours in order to your teammate at %s Console B, or walk over yourself.\n"
						.. "- Code is pinned on your HUD. Ignore distorted Mimic whispers!",
					#pat,
					string.upper(sid)
				)
			end
		end
		setStatus("SIGNAL VERIFIED! PLAYING TONES & PINNING TO HUD.", TEAL)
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
		if headerTitle then headerTitle.Text = string.upper(activeStationId) .. " BYPASS // CONSOLE B" end
		setGoalHeader(string.format("2. Enter all %d tones from Panel A, transmit, then filter the Mimic Handshake.", activePatternLen))
		setStatus(string.format("Select all %d coloured tones in order, then transmit.", activePatternLen), BONE)
		showBody("Act2Route")
	elseif kind == "Act2HandshakeStep" then
		activeAttemptId = tonumber(payload.attemptId) or activeAttemptId
		handshakePulseIndex = tonumber(payload.pulseIndex) or 1
		handshakePulsesTotal = tonumber(payload.pulsesTotal) or 3
		activeWindowSec = tonumber(payload.windowSec) or 35
		activeExpiresAt = os.clock() + activeWindowSec
		expiryHandledFor = 0
		if headerTitle then
			headerTitle.Text = string.upper(activeStationId) .. " CONSOLE B // MIMIC HANDSHAKE"
		end
		setGoalHeader("STAGE 2: ACCEPT positive (+) SYNC carriers. REJECT negative/echo Mimic spoofs!")
		if hsCounterLbl then
			hsCounterLbl.Text = string.format("INCOMING PULSE %d / %d", handshakePulseIndex, handshakePulsesTotal)
		end
		rebuildProgressChips(hsPulseChipsRow, handshakePulseIndex, handshakePulsesTotal, "P")
		local pulse = payload.pulse
		if typeof(pulse) == "table" then
			local tone = tostring(pulse.tone or "MID")
			local hzText = tostring(pulse.hzText or "+4.2 Hz")
			local tel = tostring(pulse.telemetry or "")
			local isNeg = string.sub(hzText, 1, 1) == "-" or hzText == "0.0 Hz"
			if hsToneBadge and setHsToneChip then
				local col = getToneColor(tone)
				styleChipWithColor(hsToneBadge, "TONE: " .. tone, col, UiTheme.DarkTint(col, 0.25), col, 1.6)
			end
			if hsHzLbl then
				hsHzLbl.Text = hzText
				hsHzLbl.TextColor3 = if isNeg then CRIMSON else TEAL
			end
			if hsTelemetryLbl then
				hsTelemetryLbl.Text = tel
				hsTelemetryLbl.TextColor3 = if isNeg then AMBER else BONE
			end
			if hsCardRef then
				local topBar = hsCardRef:FindFirstChild("RZ_ThemeAccentTop")
				if topBar and topBar:IsA("Frame") then
					topBar.BackgroundColor3 = if isNeg then CRIMSON else TEAL
				end
			end
		end
		if payload.failed == true then
			AudioController.PlayUiError()
			setStatus(tostring(payload.message or "HANDSHAKE MISMATCH - RETRYING!"), CRIMSON)
		else
			AudioController.PlayUiClick(1.18)
			setStatus(tostring(payload.message or "VERIFY INCOMING CARRIER..."), TEAL)
		end
		showBody("Act2Handshake")
	elseif kind == "Act2RouteResult" then
		local ok = payload.ok == true
		local softReset = payload.softReset == true
		if ok then
			cachedPattern = nil
			if onRoutingCodeChangedCb then
				onRoutingCodeChangedCb(nil, nil, true)
			end
			setStatus(tostring(payload.message or "SIGNAL ROUTED - SOUNDPROOF DOOR OPENED!"), TEAL)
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
			setStatus(tostring(payload.message or "WRONG CODE - RESET. CHECK ROUTING CODE & TRY AGAIN."), AMBER)
		else
			cachedPattern = nil
			if onRoutingCodeChangedCb then
				onRoutingCodeChangedCb(nil, nil, false)
			end
			setStatus(tostring(payload.message or "SEQUENCE REJECTED - NOISE SPIKE! RE-CHECK PANEL A"), CRIMSON)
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
		phaseStationLabel = tostring(payload.stationName or activeStationId)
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
			if headerTitle then headerTitle.Text = "ACT III // SUBSTATION BREAKER SURGE" end
			setGoalHeader(string.format("GOAL: Lock %d consecutive voltage hits inside the TEAL band to restore Substation power.", phaseHitsRequired))
		elseif phaseMode == "CorePurge" then
			if headerTitle then headerTitle.Text = "ACT III // ZERO-POINT CORE PURGE" end
			setGoalHeader(string.format("FINAL OVERRIDE: Lock %d overdrive hits to purge 0.0 Hz and unseal East Airlock!", phaseHitsRequired))
		else
			if headerTitle then headerTitle.Text = "ACT III // PHASE ALIGN: " .. string.upper(phaseStationLabel) end
			setGoalHeader(string.format("GOAL: Lock %d consecutive hits inside the TEAL band to prime %s.", phaseHitsRequired, phaseStationLabel))
		end

		if phaseGuideText then
			local holdSec = if activeIsSolo then math.floor(Config.PhaseHoldWindowSolo) else math.floor(Config.PhaseHoldWindowCoop)
			if phaseMode == "Breaker" then
				phaseGuideText.Text = "SUBSTATION POWER RESTORATION:\n"
					.. "- Restore both West Substation Breakers to unlock the 4 Core Phase Consoles.\n"
					.. "- Missing resets your current streak and triggers a NOISE SPIKE!"
			elseif phaseMode == "CorePurge" then
				phaseGuideText.Text = "ZERO-POINT CORE OVERRIDE:\n"
					.. "- Complete all 3 overdrive locks to open the Emergency Exit Airlock East.\n"
					.. "- Be ready to sprint East and slam the Exit Tunnel Blast Door behind you!"
			else
				phaseGuideText.Text = string.format(
					"ORDERED PHASE SYNCHRONIZATION (%ds HOLD, +%ds REFRESH PER CONSOLE):\n"
						.. "- Prime ALPHA, BETA, GAMMA, and DELTA in the exact Sequence Clue order.\n"
						.. "- Missing resets this console's 3-hit streak and triggers a NOISE SPIKE!",
					holdSec,
					math.floor(Config.PhaseHoldRefreshBonus)
				)
			end
		end
		setStatus("WAIT FOR THE NEEDLE TO TURN TEAL INSIDE THE TARGET BAND, THEN LOCK!", BONE)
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
		setStatus(tostring(payload.message or "LOCK CONFIRMED! NEXT HIT..."), TEAL)
	elseif kind == "Act3PhaseResult" then
		local ok = payload.ok == true
		setStatus(tostring(payload.message or ""), if ok then TEAL else CRIMSON)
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

	UiTheme.OnPreferredInputChanged(function(mode: UiTheme.InputMode)
		if refreshInputModeUI then
			refreshInputModeUI(mode)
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

		-- Gamepad: translate the glyphs shown in the hint rows into the matching keyboard actions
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
				-- Same order as toneGpCodes on the tone buttons: Left, Up, Right, Down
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
			local shiftHeld = UserInputService:IsKeyDown(Enum.KeyCode.LeftShift) or UserInputService:IsKeyDown(Enum.KeyCode.RightShift) or UserInputService:IsGamepadButtonDown(Enum.UserInputType.Gamepad1, Enum.KeyCode.ButtonL1)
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
