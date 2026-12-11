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
local timerBarFill: Frame? = nil
local statusBanner: TextLabel? = nil
local tuneBody: Frame? = nil
local filterBody: Frame? = nil
local patternBody: Frame? = nil
local routeBody: Frame? = nil
local handshakeBody: Frame? = nil
local phaseBody: Frame? = nil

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
local tuneMatchFill: Frame? = nil
local tuneFreqChip: TextLabel? = nil
local tunePhaseChip: TextLabel? = nil
local freqValLbl: TextLabel? = nil
local phaseValLbl: TextLabel? = nil
local tuneLockBtn: TextButton? = nil

-- Act 2 Filter refs
type ChannelCardRef = {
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
local routeControlsHintLbl: TextLabel? = nil
local routeTransmitBtn: TextButton? = nil

-- Act 2 Handshake refs
local hsCounterLbl: TextLabel? = nil
local hsToneBadge: TextLabel? = nil
local hsHzLbl: TextLabel? = nil
local hsTelemetryLbl: TextLabel? = nil

-- Act 3 Phase refs
local phaseLiveLbl: TextLabel? = nil
local phaseZoneBand: Frame? = nil
local phaseNeedle: Frame? = nil
local phaseGuideText: TextLabel? = nil
local phaseAlignBtn: TextButton? = nil

local GREEN_LOCKED = UiTheme.Palette.MossBright

local TUTORIAL_CARDS: { [string]: { title: string, icon: string, body: string } } = {
	Act1Tune = {
		title = "HOW TO: 3-BAND DAMPENER CALIBRATION",
		icon = Config.Icons.Tuner,
		body = "1. Match FREQUENCY [A]/[D] and PHASE [W]/[S] until both chips read LOCKED (green), then press [SPACE].\n"
			.. "2. Each Dampener requires 3 sequential bands (Sub-Bass, Carrier, Harmonic Lock). Bands 2 & 3 gently DRIFT - track the cyan target!\n"
			.. "3. Locked bands are saved if you press [ESC] to hide from The Echo. Wrong locks cause a loud NOISE SPIKE!",
	},
	Act2Filter = {
		title = "HOW TO: MIMIC SIGNAL INTERCEPT",
		icon = Config.Icons.Objective,
		body = "1. Two signal channels are competing on Panel A: one GENUINE facility code and one MIMIC SPOOF.\n"
			.. "2. Read the Carrier Telemetry line: REAL channels show a POSITIVE Hz carrier & SYNC OK. MIMIC spoofs show NEGATIVE/0.0 Hz, 180 deg ECHO, or DUPLICATE BIOSIG.\n"
			.. "3. Click SELECT on the genuine channel ([1] or [2]) to purge the Mimic and pin the code to your HUD.",
	},
	Act2Pattern = {
		title = "HOW TO: VERIFIED ROUTING CODE",
		icon = Config.Icons.Objective,
		body = "1. The verified tone sequence stays pinned on your top-right HUD until the relay unlocks.\n"
			.. "2. Walk to the matching Console B (or call out the colours to a teammate in co-op) and enter all tones in order.",
	},
	Act2Route = {
		title = "HOW TO: ROUTING CONSOLE B",
		icon = Config.Icons.Objective,
		body = "1. Enter all 5 (or 6 for Archive) coloured tones from Panel A using [1] LOW, [2] MID, [3] HIGH, [4] ZERO.\n"
			.. "2. Press [SPACE] to transmit, then clear the Mimic Handshake Filter (Accept positive Hz pulses, Reject negative/echo spoofs).",
	},
	Act3Phase = {
		title = "HOW TO: MULTI-LOCK PHASE ALIGNMENT",
		icon = Config.Icons.Interact,
		body = "1. Watch the white needle sweep across the oscilloscope track and press [SPACE] when it enters the CYAN TARGET ZONE.\n"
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
	st.Thickness = thickness or 1.5
	st.Transparency = trans or 0.3
	st.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	st.Parent = parent
	return st
end

local function makeButton(parent: Instance, name: string, text: string, accent: Color3, fg: Color3, size: UDim2, pos: UDim2?): TextButton
	local b = Instance.new("TextButton")
	b.Name = name
	b.Size = size
	if pos then b.Position = pos end
	b.Font = Enum.Font.Oswald
	b.Text = text
	b.TextSize = 19
	b.ZIndex = 36
	b.Parent = parent
	local strokeAccent = if accent == Config.Colors.InkPanel or accent == Config.Colors.InkDark or accent == Config.Colors.BoneWhite
		then UiTheme.Palette.Teal
		else accent
	local textCol = if fg == Config.Colors.InkDark then UiTheme.Palette.Bone else fg
	UiTheme.ApplyButton(b, strokeAccent, {
		fillMix = if accent == Config.Colors.InkPanel or accent == Config.Colors.InkDark then 0.10 else 0.24,
		textColor = textCol,
		withScratches = true,
	})
	return b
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

		local yT = 0.5 + math.sin(radTarget) * 0.34
		local yP = 0.5 + math.sin(radPlayer) * 0.34

		local tolBar = targetTolBars[i]
		local tb = targetWaveBars[i]
		local pb = playerWaveBars[i]
		if tolBar then
			tolBar.Position = UDim2.fromScale(x, yT)
			tolBar.BackgroundColor3 = if bothLocked then GREEN_LOCKED else Config.Colors.CyanZero
			tolBar.BackgroundTransparency = if bothLocked then 0.70 else 0.84
		end
		if tb then
			tb.Position = UDim2.fromScale(x, yT)
		end
		if pb then
			pb.Position = UDim2.fromScale(x, yP)
			pb.BackgroundColor3 = if bothLocked then GREEN_LOCKED elseif (freqLocked or phaseLocked) then Color3.fromRGB(245, 214, 92) else Config.Colors.WarnAmber
		end
	end

	if scopeStroke then
		scopeStroke.Color = if bothLocked then GREEN_LOCKED else Config.Colors.CyanZero
		scopeStroke.Thickness = if bothLocked then 2.2 else 1.2
		scopeStroke.Transparency = if bothLocked then 0.1 else 0.45
	end

	local freqScore = math.clamp(1 - (absFreq / 3.5), 0, 1)
	local phaseScore = math.clamp(1 - (absPhase / 180), 0, 1)
	local combined = if bothLocked then 1.0 else math.clamp(freqScore * 0.55 + phaseScore * 0.45, 0.04, 0.88)
	if tuneMatchFill then
		tuneMatchFill.Size = UDim2.fromScale(combined, 1)
		tuneMatchFill.BackgroundColor3 = if bothLocked then GREEN_LOCKED elseif combined >= 0.72 then Config.Colors.WarnAmber else Config.Colors.DangerRed
	end

	if tuneFreqChip then
		if freqLocked then
			tuneFreqChip.Text = "FREQ: LOCKED"
			tuneFreqChip.TextColor3 = GREEN_LOCKED
		elseif absFreq <= tuneTolFreq * 2.2 then
			tuneFreqChip.Text = if freqDiff < 0 then "FREQ: CLOSE (+D)" else "FREQ: CLOSE (-A)"
			tuneFreqChip.TextColor3 = Config.Colors.WarnAmber
		elseif freqDiff < 0 then
			tuneFreqChip.Text = "FREQ: TOO LOW (+D)"
			tuneFreqChip.TextColor3 = Config.Colors.DangerRed
		else
			tuneFreqChip.Text = "FREQ: TOO HIGH (-A)"
			tuneFreqChip.TextColor3 = Config.Colors.DangerRed
		end
	end

	if tunePhaseChip then
		if phaseLocked then
			tunePhaseChip.Text = "PHASE: LOCKED"
			tunePhaseChip.TextColor3 = GREEN_LOCKED
		elseif absPhase <= tuneTolPhase * 2.2 then
			tunePhaseChip.Text = if phaseSigned > 0 then "PHASE: CLOSE (+W)" else "PHASE: CLOSE (-S)"
			tunePhaseChip.TextColor3 = Config.Colors.WarnAmber
		else
			tunePhaseChip.Text = if phaseSigned > 0 then "PHASE: OFF (+W)" else "PHASE: OFF (-S)"
			tunePhaseChip.TextColor3 = Config.Colors.DangerRed
		end
	end

	if freqValLbl then
		local driftTag = if tuneDriftFreqAmp > 0 then " [DRIFT]" else ""
		freqValLbl.Text = string.format("FREQ [A/D]: %.1f Hz (TGT %.1f)%s", playerFreq, curTargetFreq, driftTag)
		freqValLbl.TextColor3 = if freqLocked then GREEN_LOCKED else Config.Colors.BoneWhite
	end
	if phaseValLbl then
		local pDriftTag = if tuneDriftPhaseAmp > 0 then " [DRIFT]" else ""
		phaseValLbl.Text = string.format("PHASE [W/S]: %d deg%s", math.floor(playerPhase + 0.5), pDriftTag)
		phaseValLbl.TextColor3 = if phaseLocked then GREEN_LOCKED else Config.Colors.BoneWhite
	end
	if tuneLockBtn then
		if bothLocked then
			tuneLockBtn.Text = string.format("LOCK BAND %d/%d NOW! [SPACE]", tuneBandIndex, tuneBandsTotal)
			UiTheme.ApplyButton(tuneLockBtn, GREEN_LOCKED, { fillMix = 0.28, textColor = GREEN_LOCKED, strokeThickness = 2.0 })
		else
			tuneLockBtn.Text = string.format("LOCK BAND %d/%d [SPACE] (ALIGN FREQ + PHASE FIRST)", tuneBandIndex, tuneBandsTotal)
			UiTheme.ApplyButton(tuneLockBtn, UiTheme.Palette.Teal, { fillMix = 0.14, textColor = UiTheme.Palette.Bone, strokeThickness = 1.5 })
		end
	end
end

local function getToneColor(tone: string): Color3
	return Config.RouteToneColors[tone] or Config.Colors.CyanZero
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
						chip.stroke.Color = Color3.new(1, 1, 1)
						chip.stroke.Thickness = 3.5
						chip.stroke.Transparency = 0
					else
						chip.stroke.Color = Config.Colors.InkDark
						chip.stroke.Thickness = 1.5
						chip.stroke.Transparency = 0.35
					end
				end
			end
			task.wait(0.34)
		end
		if patternReplayToken == tok and highlightPatternChips then
			for _, chip in ipairs(patternChipRefs) do
				chip.stroke.Color = Config.Colors.BoneWhite
				chip.stroke.Thickness = 1.5
				chip.stroke.Transparency = 0.45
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
		chip.BackgroundColor3 = UiTheme.DarkTint(toneCol, 0.25)
		chip.BorderSizePixel = 0
		chip.ZIndex = 35
		chip.Parent = patternChipsContainer

		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 6)
		corner.Parent = chip

		local st = makeStroke(chip, toneCol, 2.0, 0.05)

		local numLbl = Instance.new("TextLabel")
		numLbl.Name = "StepNum"
		numLbl.Position = UDim2.fromOffset(6, 6)
		numLbl.Size = UDim2.new(1, -12, 0, 20)
		numLbl.BackgroundTransparency = 1
		numLbl.Font = Enum.Font.ArimoBold
		numLbl.Text = "#" .. tostring(i)
		numLbl.TextColor3 = UiTheme.Palette.BoneMuted
		numLbl.TextSize = 14
		numLbl.TextXAlignment = Enum.TextXAlignment.Left
		numLbl.ZIndex = 36
		numLbl.Parent = chip

		local toneLbl = Instance.new("TextLabel")
		toneLbl.Name = "ToneName"
		toneLbl.Position = UDim2.fromOffset(4, 28)
		toneLbl.Size = UDim2.new(1, -8, 1, -34)
		toneLbl.BackgroundTransparency = 1
		toneLbl.Font = Enum.Font.Oswald
		toneLbl.Text = tone
		toneLbl.TextColor3 = toneCol
		toneLbl.TextSize = if count >= 6 then 26 else 30
		toneLbl.ZIndex = 36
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
		sl.BackgroundColor3 = Config.Colors.InkPanel
		sl.BorderSizePixel = 0
		sl.ZIndex = 35
		sl.Parent = routeSlotsContainer

		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 6)
		corner.Parent = sl

		local st = makeStroke(sl, Config.Colors.BoneMuted, 1.5, 0.45)

		local numLbl = Instance.new("TextLabel")
		numLbl.Name = "SlotNum"
		numLbl.Position = UDim2.fromOffset(6, 4)
		numLbl.Size = UDim2.new(1, -12, 0, 16)
		numLbl.BackgroundTransparency = 1
		numLbl.Font = Enum.Font.ArimoBold
		numLbl.Text = tostring(i)
		numLbl.TextColor3 = Config.Colors.BoneMuted
		numLbl.TextSize = 13
		numLbl.TextXAlignment = Enum.TextXAlignment.Left
		numLbl.ZIndex = 36
		numLbl.Parent = sl

		local toneLbl = Instance.new("TextLabel")
		toneLbl.Name = "SlotTone"
		toneLbl.Position = UDim2.fromOffset(2, 20)
		toneLbl.Size = UDim2.new(1, -4, 1, -24)
		toneLbl.BackgroundTransparency = 1
		toneLbl.Font = Enum.Font.Oswald
		toneLbl.Text = "---"
		toneLbl.TextColor3 = Config.Colors.BoneMuted
		toneLbl.TextSize = if n >= 6 then 21 else 24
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
		routeCacheHintLbl.Text = string.format("CODE (%s):", string.upper(cachedPattern.stationId))
		routeCacheHintLbl.TextColor3 = Config.Colors.CyanZero
		routeCacheChipsRow.Visible = true
		local chipW = if #cachedPattern.tones >= 6 then 46 else 52
		for i, tone in ipairs(cachedPattern.tones) do
			local toneCol = getToneColor(tone)
			local chip = Instance.new("TextLabel")
			chip.Name = "RemChip_" .. tostring(i)
			chip.LayoutOrder = i * 2 - 1
			chip.Size = UDim2.new(0, chipW, 0, 24)
			chip.BackgroundColor3 = UiTheme.DarkTint(toneCol, 0.25)
			chip.BorderSizePixel = 0
			chip.Font = Enum.Font.Oswald
			chip.Text = tone
			chip.TextColor3 = toneCol
			chip.TextSize = 14
			chip.ZIndex = 35
			chip.Parent = routeCacheChipsRow
			makeStroke(chip, toneCol, 1.4, 0.1)
			local cr = Instance.new("UICorner")
			cr.CornerRadius = UDim.new(0, 4)
			cr.Parent = chip
		end
	else
		routeCacheHintLbl.Text = "NO CODE CACHED - Filter Panel A first (or ask teammate)"
		routeCacheHintLbl.TextColor3 = Config.Colors.WarnAmber
		routeCacheChipsRow.Visible = false
	end
end

local function refreshRouteSlots()
	for i = 1, activePatternLen do
		local chip = routeSlotChips[i]
		local v = enteredSeq[i]
		if chip then
			if v then
				local col = getToneColor(v)
				chip.frame.BackgroundColor3 = UiTheme.DarkTint(col, 0.25)
				chip.stroke.Color = col
				chip.stroke.Thickness = 2.0
				chip.stroke.Transparency = 0.05
				chip.numLbl.Text = tostring(i)
				chip.numLbl.TextColor3 = UiTheme.Palette.BoneMuted
				chip.toneLbl.Text = v
				chip.toneLbl.TextColor3 = col
			else
				chip.frame.BackgroundColor3 = UiTheme.Palette.BgPanel
				chip.stroke.Color = UiTheme.Palette.BorderMuted
				chip.stroke.Thickness = 1.4
				chip.stroke.Transparency = 0.45
				chip.numLbl.Text = tostring(i)
				chip.numLbl.TextColor3 = UiTheme.Palette.BoneMuted
				chip.toneLbl.Text = "---"
				chip.toneLbl.TextColor3 = UiTheme.Palette.BoneMuted
			end
		end
	end

	local ready = (#enteredSeq == activePatternLen)
	if routeLiveFeedbackLbl then
		if ready then
			routeLiveFeedbackLbl.Text = string.format("ENTERED: %d / %d TONES - READY TO TRANSMIT!", activePatternLen, activePatternLen)
			routeLiveFeedbackLbl.TextColor3 = GREEN_LOCKED
		else
			routeLiveFeedbackLbl.Text = string.format("ENTERED: %d / %d TONES - SELECT TONE #%d", #enteredSeq, activePatternLen, #enteredSeq + 1)
			routeLiveFeedbackLbl.TextColor3 = Config.Colors.BoneWhite
		end
	end
	if routeTransmitBtn then
		if ready then
			routeTransmitBtn.Text = "TRANSMIT CODE [SPACE]"
			UiTheme.ApplyButton(routeTransmitBtn, GREEN_LOCKED, { fillMix = 0.28, textColor = GREEN_LOCKED, strokeThickness = 2.0 })
		else
			routeTransmitBtn.Text = string.format("ENTER %d MORE TONE(S) TO TRANSMIT", activePatternLen - #enteredSeq)
			UiTheme.ApplyButton(routeTransmitBtn, UiTheme.Palette.BorderMuted, { fillMix = 0.10, textColor = UiTheme.Palette.BoneMuted, strokeThickness = 1.3 })
		end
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
			setStatus(string.format("ENTER ALL %d TONES BEFORE TRANSMITTING.", activePatternLen), Config.Colors.WarnAmber)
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
			if liveEchoDist <= Config.EchoDangerRadius then
				echoWarnLbl.Text = string.format("DANGER: ECHO %dm  |  NOISE %ddB  |  LURES %d", math.floor(liveEchoDist), noise, stock)
				echoWarnLbl.TextColor3 = Config.Colors.DangerRed
			else
				echoWarnLbl.Text = string.format("ECHO: CLEAR (%dm)  |  NOISE %ddB  |  LURES %d", math.min(99, math.floor(liveEchoDist)), noise, stock)
				echoWarnLbl.TextColor3 = Config.Colors.CyanZero
			end
		end

		if activeExpiresAt > 0 and activeWindowSec > 0 and not tutorialOpen
			and now > activeExpiresAt + 0.3 and activeAttemptId > 0 and expiryHandledFor ~= activeAttemptId then
			expiryHandledFor = activeAttemptId
			local expiredId = activeAttemptId
			setStatus("SIGNAL WINDOW EXPIRED - RE-OPEN THE STATION TO TRY AGAIN", Config.Colors.DangerRed)
			task.delay(1.3, function()
				if isOpen and activeAttemptId == expiredId then
					ChallengeController.Close(true)
				end
			end)
		end

		if timerBarFill then
			if tutorialOpen and activeExpiresAt > 0 then
				timerBarFill.Size = UDim2.fromScale(1, 1)
				timerBarFill.BackgroundColor3 = Config.Colors.CyanZero
			elseif activeExpiresAt > 0 and activeWindowSec > 0 then
				local rem = math.clamp((activeExpiresAt - now) / activeWindowSec, 0, 1)
				timerBarFill.Size = UDim2.fromScale(rem, 1)
				timerBarFill.BackgroundColor3 = if rem < 0.25 then Config.Colors.DangerRed else Config.Colors.CyanZero
			else
				timerBarFill.Size = UDim2.fromScale(1, 1)
				timerBarFill.BackgroundColor3 = Config.Colors.CyanZero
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
			phaseNeedle.BackgroundColor3 = if inBand then GREEN_LOCKED else Config.Colors.BoneWhite
			if phaseLiveLbl then
				if inBand then
					phaseLiveLbl.Text = string.format("LOCK %d/%d: IN TARGET ZONE - PRESS [SPACE] NOW!", phaseHitIndex, phaseHitsRequired)
					phaseLiveLbl.TextColor3 = GREEN_LOCKED
				else
					phaseLiveLbl.Text = string.format("LOCK %d/%d: WAIT FOR CYAN TARGET BAND...", phaseHitIndex, phaseHitsRequired)
					phaseLiveLbl.TextColor3 = Config.Colors.WarnAmber
				end
			end
			if phaseAlignBtn then
				if inBand then
					phaseAlignBtn.Text = string.format("LOCK HIT %d/%d NOW! [SPACE]", phaseHitIndex, phaseHitsRequired)
					UiTheme.ApplyButton(phaseAlignBtn, GREEN_LOCKED, { fillMix = 0.28, textColor = GREEN_LOCKED, strokeThickness = 2.0 })
				else
					phaseAlignBtn.Text = string.format("LOCK ALIGNMENT (%d/%d) [SPACE]", phaseHitIndex, phaseHitsRequired)
					UiTheme.ApplyButton(phaseAlignBtn, UiTheme.Palette.Teal, { fillMix = 0.14, textColor = UiTheme.Palette.Bone, strokeThickness = 1.5 })
				end
			end
		end
	end)
end

local function buildChallengeGui(): ScreenGui
	local pg = localPlayer:WaitForChild("PlayerGui")
	local existing = pg:FindFirstChild("ChallengeGui")
	if existing and existing:IsA("ScreenGui") then
		existing:Destroy()
	end

	local sg = Instance.new("ScreenGui")
	sg.Name = "ChallengeGui"
	sg.Enabled = false
	sg.DisplayOrder = 32
	sg.ResetOnSpawn = false
	sg.IgnoreGuiInset = false
	sg.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	sg.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	sg.Parent = pg

	local dimmer = Instance.new("Frame")
	dimmer.Name = "Dimmer"
	dimmer.Size = UDim2.fromScale(1, 1)
	dimmer.BackgroundColor3 = Config.Colors.InkDark
	dimmer.BackgroundTransparency = 0.42
	dimmer.BorderSizePixel = 0
	dimmer.Active = true
	dimmer.ZIndex = 30
	dimmer.Parent = sg

	local card = Instance.new("Frame")
	card.Name = "ChallengeCard"
	card.AnchorPoint = Vector2.new(0.5, 0.5)
	card.Position = UDim2.fromScale(0.5, 0.5)
	card.Size = UDim2.fromOffset(720, 540)
	card.ZIndex = 32
	card.Parent = sg
	UiTheme.ApplyPanel(card, {
		accent = UiTheme.Palette.Teal,
		bg = UiTheme.Palette.BgDeep,
		transparency = 0.04,
		withScratches = true,
		withScanlines = true,
		withFrame9 = true,
		strokeThickness = 1.8,
	})
	rootCard = card

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 18)
	pad.PaddingRight = UDim.new(0, 18)
	pad.PaddingTop = UDim.new(0, 12)
	pad.PaddingBottom = UDim.new(0, 12)
	pad.Parent = card

	local topRow = Instance.new("Frame")
	topRow.Size = UDim2.new(1, 0, 0, 40)
	topRow.BackgroundTransparency = 1
	topRow.ZIndex = 33
	topRow.Parent = card

	local hdr = Instance.new("TextLabel")
	hdr.Size = UDim2.new(1, -222, 1, 0)
	hdr.BackgroundTransparency = 1
	hdr.Font = Enum.Font.Oswald
	hdr.Text = "ACOUSTIC TUNER // 0.0 Hz"
	hdr.TextColor3 = Config.Colors.BoneWhite
	hdr.TextSize = 24
	hdr.TextTruncate = Enum.TextTruncate.AtEnd
	hdr.TextXAlignment = Enum.TextXAlignment.Left
	hdr.ZIndex = 34
	hdr.Parent = topRow
	headerTitle = hdr

	local helpBtn = makeButton(topRow, "Btn_Help", "[?] HELP", Config.Colors.InkPanel, Config.Colors.CyanZero, UDim2.fromOffset(84, 40), UDim2.new(1, -216, 0, 0))
	helpBtn.TextSize = 17
	helpBtn.Activated:Connect(function()
		AudioController.PlayUiClick(1.05)
		if tutorialOpen then
			dismissTutorial(true)
		else
			showTutorialForKind(activeKind, true)
		end
	end)

	local abortBtn = makeButton(topRow, "Btn_Abort", "ABORT [ESC]", Config.Colors.InkPanel, Config.Colors.BoneWhite, UDim2.fromOffset(124, 40), UDim2.new(1, -124, 0, 0))
	abortBtn.TextSize = 17
	abortBtn.Activated:Connect(function()
		AudioController.PlayUiClick(0.9)
		ChallengeController.Close(true)
	end)

	local sStrip = Instance.new("Frame")
	sStrip.Name = "SafetyStrip"
	sStrip.Position = UDim2.fromOffset(0, 46)
	sStrip.Size = UDim2.new(1, 0, 0, 38)
	sStrip.BackgroundColor3 = Config.Colors.InkPanel
	sStrip.BorderSizePixel = 0
	sStrip.ZIndex = 33
	sStrip.Parent = card
	makeStroke(sStrip, Config.Colors.BoneMuted, 1, 0.55)

	local warnLbl = Instance.new("TextLabel")
	warnLbl.Position = UDim2.fromOffset(10, 0)
	warnLbl.Size = UDim2.new(1, -172, 1, 0)
	warnLbl.BackgroundTransparency = 1
	warnLbl.Font = Enum.Font.SpecialElite
	warnLbl.Text = "ECHO: CLEAR  |  NOISE 0dB"
	warnLbl.TextColor3 = Config.Colors.CyanZero
	warnLbl.TextSize = 15
	warnLbl.TextXAlignment = Enum.TextXAlignment.Left
	warnLbl.ZIndex = 34
	warnLbl.Parent = sStrip
	echoWarnLbl = warnLbl

	local lureBtn = makeButton(sStrip, "Btn_QuickLure", "THROW LURE [G]", Config.Colors.InkDark, Config.Colors.WarnAmber, UDim2.fromOffset(154, 30), UDim2.new(1, -158, 0, 4))
	lureBtn.TextSize = 15
	lureBtn.Activated:Connect(function()
		if onThrowLureCb then onThrowLureCb() end
	end)

	local tBg = Instance.new("Frame")
	tBg.Position = UDim2.fromOffset(0, 90)
	tBg.Size = UDim2.new(1, 0, 0, 6)
	tBg.BackgroundColor3 = Config.Colors.InkPanel
	tBg.BorderSizePixel = 0
	tBg.ZIndex = 33
	tBg.Parent = card

	local tFill = Instance.new("Frame")
	tFill.Size = UDim2.fromScale(1, 1)
	tFill.BackgroundColor3 = Config.Colors.CyanZero
	tFill.BorderSizePixel = 0
	tFill.ZIndex = 34
	tFill.Parent = tBg
	timerBarFill = tFill

	local goalBar = Instance.new("Frame")
	goalBar.Name = "GoalHeaderBar"
	goalBar.Position = UDim2.fromOffset(0, 102)
	goalBar.Size = UDim2.new(1, 0, 0, 36)
	goalBar.BackgroundColor3 = Color3.fromRGB(13, 24, 28)
	goalBar.BorderSizePixel = 0
	goalBar.ZIndex = 33
	goalBar.Parent = card
	makeStroke(goalBar, Config.Colors.CyanZero, 1, 0.55)

	local goalAccent = Instance.new("Frame")
	goalAccent.Size = UDim2.new(0, 4, 1, 0)
	goalAccent.BackgroundColor3 = Config.Colors.CyanZero
	goalAccent.BorderSizePixel = 0
	goalAccent.ZIndex = 34
	goalAccent.Parent = goalBar

	local gLbl = Instance.new("TextLabel")
	gLbl.Name = "GoalText"
	gLbl.Position = UDim2.fromOffset(12, 2)
	gLbl.Size = UDim2.new(1, -18, 1, -4)
	gLbl.BackgroundTransparency = 1
	gLbl.Font = Enum.Font.ArimoBold
	gLbl.Text = "GOAL: Match the target signal."
	gLbl.TextColor3 = Config.Colors.BoneWhite
	gLbl.TextSize = 14
	gLbl.TextWrapped = true
	gLbl.TextXAlignment = Enum.TextXAlignment.Left
	gLbl.ZIndex = 34
	gLbl.Parent = goalBar
	goalHeaderLbl = gLbl

	local stBanner = Instance.new("TextLabel")
	stBanner.Position = UDim2.fromOffset(0, 142)
	stBanner.Size = UDim2.new(1, 0, 0, 22)
	stBanner.BackgroundTransparency = 1
	stBanner.Font = Enum.Font.SpecialElite
	stBanner.Text = "READY"
	stBanner.TextColor3 = Config.Colors.BoneMuted
	stBanner.TextSize = 14
	stBanner.TextTruncate = Enum.TextTruncate.AtEnd
	stBanner.TextXAlignment = Enum.TextXAlignment.Left
	stBanner.ZIndex = 34
	stBanner.Parent = card
	statusBanner = stBanner

	-- === BODY 1: ACT 1 FREQUENCY TUNING ===
	local tb = Instance.new("Frame")
	tb.Name = "Act1TuneBody"
	tb.Position = UDim2.fromOffset(0, 168)
	tb.Size = UDim2.new(1, 0, 1, -168)
	tb.BackgroundTransparency = 1
	tb.Visible = false
	tb.ZIndex = 33
	tb.Parent = card
	tuneBody = tb

	local scope = Instance.new("Frame")
	scope.Name = "Oscilloscope"
	scope.Size = UDim2.new(1, 0, 0, 96)
	scope.BackgroundColor3 = Color3.fromRGB(7, 10, 12)
	scope.BorderSizePixel = 0
	scope.ClipsDescendants = true
	scope.ZIndex = 34
	scope.Parent = tb
	scopeStroke = makeStroke(scope, Config.Colors.CyanZero, 1.2, 0.45)

	local centerLine = Instance.new("Frame")
	centerLine.Position = UDim2.fromScale(0, 0.5)
	centerLine.Size = UDim2.new(1, 0, 0, 1)
	centerLine.BackgroundColor3 = Config.Colors.BoneMuted
	centerLine.BackgroundTransparency = 0.72
	centerLine.BorderSizePixel = 0
	centerLine.ZIndex = 34
	centerLine.Parent = scope

	local legend = Instance.new("TextLabel")
	legend.Position = UDim2.fromOffset(8, 3)
	legend.Size = UDim2.new(1, -16, 0, 16)
	legend.BackgroundTransparency = 1
	legend.Font = Enum.Font.ArimoBold
	legend.Text = "CYAN = TARGET ZONE  |  YELLOW = YOUR WAVE (GREEN WHEN LOCKED)"
	legend.TextColor3 = Config.Colors.BoneMuted
	legend.TextSize = 12
	legend.TextXAlignment = Enum.TextXAlignment.Right
	legend.ZIndex = 37
	legend.Parent = scope

	table.clear(targetTolBars)
	table.clear(targetWaveBars)
	table.clear(playerWaveBars)
	for _ = 1, 28 do
		local tol = Instance.new("Frame")
		tol.AnchorPoint = Vector2.new(0.5, 0.5)
		tol.Size = UDim2.fromOffset(14, 24)
		tol.BackgroundColor3 = Config.Colors.CyanZero
		tol.BackgroundTransparency = 0.84
		tol.BorderSizePixel = 0
		tol.ZIndex = 34
		tol.Parent = scope
		table.insert(targetTolBars, tol)

		local tDot = Instance.new("Frame")
		tDot.AnchorPoint = Vector2.new(0.5, 0.5)
		tDot.Size = UDim2.fromOffset(7, 7)
		tDot.BackgroundColor3 = Config.Colors.CyanZero
		tDot.BackgroundTransparency = 0.20
		tDot.BorderSizePixel = 0
		tDot.ZIndex = 35
		tDot.Parent = scope
		table.insert(targetWaveBars, tDot)

		local pDot = Instance.new("Frame")
		pDot.AnchorPoint = Vector2.new(0.5, 0.5)
		pDot.Size = UDim2.fromOffset(10, 10)
		pDot.BackgroundColor3 = Config.Colors.WarnAmber
		pDot.BorderSizePixel = 0
		pDot.ZIndex = 36
		pDot.Parent = scope
		table.insert(playerWaveBars, pDot)
	end

	local liveRow = Instance.new("Frame")
	liveRow.Position = UDim2.fromOffset(0, 102)
	liveRow.Size = UDim2.new(1, 0, 0, 28)
	liveRow.BackgroundTransparency = 1
	liveRow.ZIndex = 34
	liveRow.Parent = tb

	local meterBg = Instance.new("Frame")
	meterBg.Size = UDim2.new(0.42, 0, 0, 24)
	meterBg.Position = UDim2.fromOffset(0, 2)
	meterBg.BackgroundColor3 = Config.Colors.InkPanel
	meterBg.BorderSizePixel = 0
	meterBg.ZIndex = 34
	meterBg.Parent = liveRow
	makeStroke(meterBg, Config.Colors.BoneMuted, 1, 0.5)

	local lockZoneMark = Instance.new("Frame")
	lockZoneMark.Position = UDim2.fromScale(0.86, 0)
	lockZoneMark.Size = UDim2.fromScale(0.14, 1)
	lockZoneMark.BackgroundColor3 = GREEN_LOCKED
	lockZoneMark.BackgroundTransparency = 0.72
	lockZoneMark.BorderSizePixel = 0
	lockZoneMark.ZIndex = 35
	lockZoneMark.Parent = meterBg

	local mFill = Instance.new("Frame")
	mFill.Size = UDim2.fromScale(0.2, 1)
	mFill.BackgroundColor3 = Config.Colors.DangerRed
	mFill.BorderSizePixel = 0
	mFill.ZIndex = 35
	mFill.Parent = meterBg
	tuneMatchFill = mFill

	local mLbl = Instance.new("TextLabel")
	mLbl.Size = UDim2.new(1, -8, 1, 0)
	mLbl.Position = UDim2.fromOffset(6, 0)
	mLbl.BackgroundTransparency = 1
	mLbl.Font = Enum.Font.ArimoBold
	mLbl.Text = "MATCH METER (GREEN = LOCK)"
	mLbl.TextColor3 = Config.Colors.BoneWhite
	mLbl.TextSize = 12
	mLbl.TextXAlignment = Enum.TextXAlignment.Left
	mLbl.ZIndex = 36
	mLbl.Parent = meterBg

	local fChip = Instance.new("TextLabel")
	fChip.Position = UDim2.new(0.44, 0, 0, 2)
	fChip.Size = UDim2.new(0.27, 0, 0, 24)
	fChip.BackgroundColor3 = Config.Colors.InkPanel
	fChip.BorderSizePixel = 0
	fChip.Font = Enum.Font.Oswald
	fChip.Text = "FREQ: TOO LOW"
	fChip.TextColor3 = Config.Colors.DangerRed
	fChip.TextSize = 15
	fChip.ZIndex = 35
	fChip.Parent = liveRow
	makeStroke(fChip, Config.Colors.BoneMuted, 1, 0.55)
	tuneFreqChip = fChip

	local pChip = Instance.new("TextLabel")
	pChip.Position = UDim2.new(0.73, 0, 0, 2)
	pChip.Size = UDim2.new(0.27, 0, 0, 24)
	pChip.BackgroundColor3 = Config.Colors.InkPanel
	pChip.BorderSizePixel = 0
	pChip.Font = Enum.Font.Oswald
	pChip.Text = "PHASE: OFF"
	pChip.TextColor3 = Config.Colors.DangerRed
	pChip.TextSize = 15
	pChip.ZIndex = 35
	pChip.Parent = liveRow
	makeStroke(pChip, Config.Colors.BoneMuted, 1, 0.55)
	tunePhaseChip = pChip

	local fRow = Instance.new("Frame")
	fRow.Position = UDim2.fromOffset(0, 138)
	fRow.Size = UDim2.new(1, 0, 0, 44)
	fRow.BackgroundTransparency = 1
	fRow.ZIndex = 34
	fRow.Parent = tb

	local fLbl = Instance.new("TextLabel")
	fLbl.Size = UDim2.new(0.48, 0, 1, 0)
	fLbl.BackgroundTransparency = 1
	fLbl.Font = Enum.Font.SpecialElite
	fLbl.Text = "FREQ [A/D]: 2.0 Hz"
	fLbl.TextColor3 = Config.Colors.BoneWhite
	fLbl.TextSize = 15
	fLbl.TextXAlignment = Enum.TextXAlignment.Left
	fLbl.ZIndex = 35
	fLbl.Parent = fRow
	freqValLbl = fLbl

	makeButton(fRow, "Btn_FreqDownBig", "-1.0", Config.Colors.InkPanel, Config.Colors.BoneWhite, UDim2.fromOffset(72, 42), UDim2.new(0.49, 0, 0, 1)).Activated:Connect(function() stepFreq(-1.0) end)
	makeButton(fRow, "Btn_FreqDown", "-0.2 [A]", Config.Colors.InkPanel, Config.Colors.CyanZero, UDim2.fromOffset(80, 42), UDim2.new(0.61, 0, 0, 1)).Activated:Connect(function() stepFreq(-0.2) end)
	makeButton(fRow, "Btn_FreqUp", "+0.2 [D]", Config.Colors.InkPanel, Config.Colors.CyanZero, UDim2.fromOffset(80, 42), UDim2.new(0.74, 0, 0, 1)).Activated:Connect(function() stepFreq(0.2) end)
	makeButton(fRow, "Btn_FreqUpBig", "+1.0", Config.Colors.InkPanel, Config.Colors.BoneWhite, UDim2.fromOffset(72, 42), UDim2.new(0.88, 0, 0, 1)).Activated:Connect(function() stepFreq(1.0) end)

	local pRow = Instance.new("Frame")
	pRow.Position = UDim2.fromOffset(0, 190)
	pRow.Size = UDim2.new(1, 0, 0, 44)
	pRow.BackgroundTransparency = 1
	pRow.ZIndex = 34
	pRow.Parent = tb

	local pLbl = Instance.new("TextLabel")
	pLbl.Size = UDim2.new(0.48, 0, 1, 0)
	pLbl.BackgroundTransparency = 1
	pLbl.Font = Enum.Font.SpecialElite
	pLbl.Text = "PHASE [W/S]: 60 deg"
	pLbl.TextColor3 = Config.Colors.BoneWhite
	pLbl.TextSize = 15
	pLbl.TextXAlignment = Enum.TextXAlignment.Left
	pLbl.ZIndex = 35
	pLbl.Parent = pRow
	phaseValLbl = pLbl

	makeButton(pRow, "Btn_PhaseDownBig", "-45", Config.Colors.InkPanel, Config.Colors.BoneWhite, UDim2.fromOffset(72, 42), UDim2.new(0.49, 0, 0, 1)).Activated:Connect(function() stepPhase(-45) end)
	makeButton(pRow, "Btn_PhaseDown", "-10 [S]", Config.Colors.InkPanel, Config.Colors.CyanZero, UDim2.fromOffset(80, 42), UDim2.new(0.61, 0, 0, 1)).Activated:Connect(function() stepPhase(-10) end)
	makeButton(pRow, "Btn_PhaseUp", "+10 [W]", Config.Colors.InkPanel, Config.Colors.CyanZero, UDim2.fromOffset(80, 42), UDim2.new(0.74, 0, 0, 1)).Activated:Connect(function() stepPhase(10) end)
	makeButton(pRow, "Btn_PhaseUpBig", "+45", Config.Colors.InkPanel, Config.Colors.BoneWhite, UDim2.fromOffset(72, 42), UDim2.new(0.88, 0, 0, 1)).Activated:Connect(function() stepPhase(45) end)

	local tuneControlsHint = Instance.new("TextLabel")
	tuneControlsHint.Position = UDim2.fromOffset(0, 242)
	tuneControlsHint.Size = UDim2.new(1, 0, 0, 34)
	tuneControlsHint.BackgroundTransparency = 1
	tuneControlsHint.Font = Enum.Font.Arimo
	tuneControlsHint.Text = "CONTROLS: [A]/[D] Freq (SHIFT = big step) | [W]/[S] Phase | [SPACE] Lock Band | Locked bands save if you abort!"
	tuneControlsHint.TextColor3 = Config.Colors.BoneMuted
	tuneControlsHint.TextSize = 13
	tuneControlsHint.TextWrapped = true
	tuneControlsHint.TextXAlignment = Enum.TextXAlignment.Left
	tuneControlsHint.ZIndex = 34
	tuneControlsHint.Parent = tb

	local lockBtn = makeButton(tb, "Btn_LockFrequency", "LOCK BAND [SPACE]", Config.Colors.BoneWhite, Config.Colors.InkDark, UDim2.new(1, 0, 0, 48), UDim2.new(0, 0, 1, -48))
	lockBtn.Activated:Connect(submitActiveChallenge)
	tuneLockBtn = lockBtn

	-- === BODY 2F: ACT 2 PANEL A MIMIC FILTER ===
	local fltB = Instance.new("Frame")
	fltB.Name = "Act2FilterBody"
	fltB.Position = UDim2.fromOffset(0, 168)
	fltB.Size = UDim2.new(1, 0, 1, -168)
	fltB.BackgroundTransparency = 1
	fltB.Visible = false
	fltB.ZIndex = 33
	fltB.Parent = card
	filterBody = fltB

	table.clear(filterChannels)
	for chIdx = 1, 2 do
		local chCard = Instance.new("Frame")
		chCard.Name = "ChannelCard_" .. tostring(chIdx)
		chCard.Position = UDim2.fromOffset(0, (chIdx - 1) * 168)
		chCard.Size = UDim2.new(1, 0, 0, 156)
		chCard.BackgroundColor3 = Color3.fromRGB(13, 17, 22)
		chCard.BorderSizePixel = 0
		chCard.ZIndex = 34
		chCard.Parent = fltB
		makeStroke(chCard, Config.Colors.CyanZero, 1.4, 0.45)

		local telLbl = Instance.new("TextLabel")
		telLbl.Position = UDim2.fromOffset(12, 8)
		telLbl.Size = UDim2.new(1, -24, 0, 24)
		telLbl.BackgroundTransparency = 1
		telLbl.Font = Enum.Font.SpecialElite
		telLbl.Text = "CHANNEL " .. tostring(chIdx)
		telLbl.TextColor3 = Config.Colors.CyanZero
		telLbl.TextSize = 15
		telLbl.TextXAlignment = Enum.TextXAlignment.Left
		telLbl.ZIndex = 35
		telLbl.Parent = chCard

		local row = Instance.new("Frame")
		row.Position = UDim2.fromOffset(12, 38)
		row.Size = UDim2.new(1, -24, 0, 56)
		row.BackgroundTransparency = 1
		row.ZIndex = 35
		row.Parent = chCard
		local lay = Instance.new("UIListLayout")
		lay.FillDirection = Enum.FillDirection.Horizontal
		lay.SortOrder = Enum.SortOrder.LayoutOrder
		lay.Padding = UDim.new(0, 6)
		lay.Parent = row

		local selBtn = makeButton(
			chCard,
			"Btn_SelectCh_" .. tostring(chIdx),
			string.format("VERIFY & CACHE CHANNEL %d [%d]", chIdx, chIdx),
			Config.Colors.InkPanel,
			Config.Colors.BoneWhite,
			UDim2.new(1, -24, 0, 42),
			UDim2.fromOffset(12, 104)
		)
		selBtn.TextSize = 17
		selBtn.Activated:Connect(function()
			submitChannelChoice(chIdx)
		end)

		table.insert(filterChannels, {
			telemetryLbl = telLbl,
			chipsRow = row,
			selectBtn = selBtn,
		})
	end

	-- === BODY 2A: ACT 2 VERIFIED PATTERN PANEL A READOUT ===
	local patB = Instance.new("Frame")
	patB.Name = "Act2PatternBody"
	patB.Position = UDim2.fromOffset(0, 168)
	patB.Size = UDim2.new(1, 0, 1, -168)
	patB.BackgroundTransparency = 1
	patB.Visible = false
	patB.ZIndex = 33
	patB.Parent = card
	patternBody = patB

	local patChipsRow = Instance.new("Frame")
	patChipsRow.Name = "PatternChipsRow"
	patChipsRow.Position = UDim2.fromOffset(0, 4)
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

	local replayBtn = makeButton(patB, "Btn_ReplayTones", "REPLAY TONES", Config.Colors.InkPanel, Config.Colors.CyanZero, UDim2.new(1, 0, 0, 44), UDim2.fromOffset(0, 122))
	replayBtn.TextSize = 18
	replayBtn.Activated:Connect(function()
		if cachedPattern and #cachedPattern.tones > 0 and playToneSequence then
			playToneSequence(cachedPattern.tones, true)
		end
	end)

	local guideBox = Instance.new("Frame")
	guideBox.Position = UDim2.fromOffset(0, 174)
	guideBox.Size = UDim2.new(1, 0, 0, 96)
	guideBox.BackgroundColor3 = Color3.fromRGB(14, 18, 22)
	guideBox.BorderSizePixel = 0
	guideBox.ZIndex = 34
	guideBox.Parent = patB
	makeStroke(guideBox, Config.Colors.BoneMuted, 1, 0.5)

	local pGuide = Instance.new("TextLabel")
	pGuide.Position = UDim2.fromOffset(14, 8)
	pGuide.Size = UDim2.new(1, -28, 1, -16)
	pGuide.BackgroundTransparency = 1
	pGuide.Font = Enum.Font.Arimo
	pGuide.Text = ""
	pGuide.TextColor3 = Config.Colors.BoneWhite
	pGuide.TextSize = 15
	pGuide.TextWrapped = true
	pGuide.TextXAlignment = Enum.TextXAlignment.Left
	pGuide.TextYAlignment = Enum.TextYAlignment.Top
	pGuide.ZIndex = 35
	pGuide.Parent = guideBox
	patternGuideText = pGuide

	local gotItBtn = makeButton(patB, "Btn_ClosePattern", "GOT IT - GO TO CONSOLE B [SPACE]", Config.Colors.BoneWhite, Config.Colors.InkDark, UDim2.new(1, 0, 0, 48), UDim2.new(0, 0, 1, -48))
	gotItBtn.Activated:Connect(function()
		AudioController.PlayUiClick(1.0)
		ChallengeController.Close(false)
	end)

	-- === BODY 2B: ACT 2 ROUTING CONSOLE B KEYPAD ===
	local rtB = Instance.new("Frame")
	rtB.Name = "Act2RouteBody"
	rtB.Position = UDim2.fromOffset(0, 168)
	rtB.Size = UDim2.new(1, 0, 1, -168)
	rtB.BackgroundTransparency = 1
	rtB.Visible = false
	rtB.ZIndex = 33
	rtB.Parent = card
	routeBody = rtB

	local cacheBar = Instance.new("Frame")
	cacheBar.Position = UDim2.fromOffset(0, 0)
	cacheBar.Size = UDim2.new(1, 0, 0, 34)
	cacheBar.BackgroundColor3 = Color3.fromRGB(13, 18, 22)
	cacheBar.BorderSizePixel = 0
	cacheBar.ZIndex = 34
	cacheBar.Parent = rtB
	makeStroke(cacheBar, Config.Colors.CyanZero, 1, 0.55)

	local cacheLbl = Instance.new("TextLabel")
	cacheLbl.Position = UDim2.fromOffset(10, 0)
	cacheLbl.Size = UDim2.new(0.36, 0, 1, 0)
	cacheLbl.BackgroundTransparency = 1
	cacheLbl.Font = Enum.Font.Oswald
	cacheLbl.Text = "CODE:"
	cacheLbl.TextColor3 = Config.Colors.CyanZero
	cacheLbl.TextSize = 15
	cacheLbl.TextXAlignment = Enum.TextXAlignment.Left
	cacheLbl.ZIndex = 35
	cacheLbl.Parent = cacheBar
	routeCacheHintLbl = cacheLbl

	local remRow = Instance.new("Frame")
	remRow.AnchorPoint = Vector2.new(1, 0.5)
	remRow.Position = UDim2.new(1, -8, 0.5, 0)
	remRow.Size = UDim2.new(0, 400, 0, 26)
	remRow.BackgroundTransparency = 1
	remRow.ZIndex = 35
	remRow.Parent = cacheBar
	routeCacheChipsRow = remRow

	local remLayout = Instance.new("UIListLayout")
	remLayout.FillDirection = Enum.FillDirection.Horizontal
	remLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
	remLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	remLayout.Padding = UDim.new(0, 4)
	remLayout.SortOrder = Enum.SortOrder.LayoutOrder
	remLayout.Parent = remRow

	local slotsRow = Instance.new("Frame")
	slotsRow.Name = "EnteredChipsRow"
	slotsRow.Position = UDim2.fromOffset(0, 42)
	slotsRow.Size = UDim2.new(1, 0, 0, 74)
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
	rtLive.Position = UDim2.fromOffset(0, 122)
	rtLive.Size = UDim2.new(1, 0, 0, 22)
	rtLive.BackgroundTransparency = 1
	rtLive.Font = Enum.Font.ArimoBold
	rtLive.Text = "ENTERED: 0 / 5 TONES"
	rtLive.TextColor3 = Config.Colors.BoneWhite
	rtLive.TextSize = 15
	rtLive.TextXAlignment = Enum.TextXAlignment.Left
	rtLive.ZIndex = 35
	rtLive.Parent = rtB
	routeLiveFeedbackLbl = rtLive

	local toneRow = Instance.new("Frame")
	toneRow.Position = UDim2.fromOffset(0, 150)
	toneRow.Size = UDim2.new(1, 0, 0, 64)
	toneRow.BackgroundTransparency = 1
	toneRow.ZIndex = 34
	toneRow.Parent = rtB
	local tLayout = Instance.new("UIListLayout")
	tLayout.FillDirection = Enum.FillDirection.Horizontal
	tLayout.SortOrder = Enum.SortOrder.LayoutOrder
	tLayout.Padding = UDim.new(0, 12)
	tLayout.Parent = toneRow

	for idx, tone in ipairs(Config.RouteTones) do
		local toneCol = getToneColor(tone)
		local tbBtn = makeButton(toneRow, "Btn_Tone_" .. tone, string.format("[%d]  %s", idx, tone), toneCol, toneCol, UDim2.new(0.25, -9, 0, 62))
		tbBtn.LayoutOrder = idx
		tbBtn.TextSize = 22
		local btnCorner = Instance.new("UICorner")
		btnCorner.CornerRadius = UDim.new(0, 6)
		btnCorner.Parent = tbBtn
		UiTheme.ApplyButton(tbBtn, toneCol, {
			fillMix = 0.25,
			textColor = toneCol,
			withScratches = true,
			strokeThickness = 2.0,
		})
		tbBtn.Activated:Connect(function()
			if #enteredSeq >= activePatternLen then return end
			playSingleTone(tone)
			table.insert(enteredSeq, tone)
			refreshRouteSlots()
		end)
	end

	local routeControlsHint = Instance.new("TextLabel")
	routeControlsHint.Position = UDim2.fromOffset(0, 222)
	routeControlsHint.Size = UDim2.new(1, 0, 0, 42)
	routeControlsHint.BackgroundTransparency = 1
	routeControlsHint.Font = Enum.Font.Arimo
	routeControlsHint.Text = "CONTROLS: [1] LOW | [2] MID | [3] HIGH | [4] ZERO  |  [X] Clear  |  [SPACE] Transmit"
	routeControlsHint.TextColor3 = Config.Colors.BoneMuted
	routeControlsHint.TextSize = 14
	routeControlsHint.TextWrapped = true
	routeControlsHint.TextXAlignment = Enum.TextXAlignment.Left
	routeControlsHint.TextYAlignment = Enum.TextYAlignment.Top
	routeControlsHint.ZIndex = 34
	routeControlsHint.Parent = rtB
	routeControlsHintLbl = routeControlsHint

	local clearBtn = makeButton(rtB, "Btn_ClearSeq", "CLEAR [X]", Config.Colors.InkPanel, Config.Colors.BoneWhite, UDim2.new(0.30, -6, 0, 48), UDim2.new(0, 0, 1, -48))
	clearBtn.Activated:Connect(function()
		AudioController.PlayUiClick(0.85)
		table.clear(enteredSeq)
		refreshRouteSlots()
	end)

	local transmitBtn = makeButton(rtB, "Btn_TransmitSeq", "TRANSMIT CODE [SPACE]", Config.Colors.BoneWhite, Config.Colors.InkDark, UDim2.new(0.70, -6, 0, 48), UDim2.new(0.30, 6, 1, -48))
	transmitBtn.Activated:Connect(submitActiveChallenge)
	routeTransmitBtn = transmitBtn

	-- === BODY 2H: ACT 2 CONSOLE B MIMIC HANDSHAKE FILTER ===
	local hsB = Instance.new("Frame")
	hsB.Name = "Act2HandshakeBody"
	hsB.Position = UDim2.fromOffset(0, 168)
	hsB.Size = UDim2.new(1, 0, 1, -168)
	hsB.BackgroundTransparency = 1
	hsB.Visible = false
	hsB.ZIndex = 33
	hsB.Parent = card
	handshakeBody = hsB

	local hsCount = Instance.new("TextLabel")
	hsCount.Position = UDim2.fromOffset(0, 4)
	hsCount.Size = UDim2.new(1, 0, 0, 28)
	hsCount.BackgroundTransparency = 1
	hsCount.Font = Enum.Font.Oswald
	hsCount.Text = "HANDSHAKE PULSE 1 / 3"
	hsCount.TextColor3 = Config.Colors.CyanZero
	hsCount.TextSize = 22
	hsCount.TextXAlignment = Enum.TextXAlignment.Center
	hsCount.ZIndex = 35
	hsCount.Parent = hsB
	hsCounterLbl = hsCount

	local hsCard = Instance.new("Frame")
	hsCard.Position = UDim2.fromOffset(0, 40)
	hsCard.Size = UDim2.new(1, 0, 0, 184)
	hsCard.BackgroundColor3 = Color3.fromRGB(10, 14, 18)
	hsCard.BorderSizePixel = 0
	hsCard.ZIndex = 34
	hsCard.Parent = hsB
	makeStroke(hsCard, Config.Colors.CyanZero, 1.5, 0.35)

	local hTone = Instance.new("TextLabel")
	hTone.AnchorPoint = Vector2.new(0.5, 0)
	hTone.Position = UDim2.new(0.5, 0, 0, 16)
	hTone.Size = UDim2.fromOffset(180, 48)
	hTone.BackgroundColor3 = Color3.fromRGB(20, 28, 34)
	hTone.BorderSizePixel = 0
	hTone.Font = Enum.Font.Oswald
	hTone.Text = "CARRIER: MID"
	hTone.TextColor3 = Config.Colors.CyanZero
	hTone.TextSize = 26
	hTone.ZIndex = 35
	hTone.Parent = hsCard
	hsToneBadge = hTone

	local hHz = Instance.new("TextLabel")
	hHz.Position = UDim2.fromOffset(12, 74)
	hHz.Size = UDim2.new(1, -24, 0, 44)
	hHz.BackgroundTransparency = 1
	hHz.Font = Enum.Font.Oswald
	hHz.Text = "+4.2 Hz"
	hHz.TextColor3 = Config.Colors.BoneWhite
	hHz.TextSize = 36
	hHz.ZIndex = 35
	hHz.Parent = hsCard
	hsHzLbl = hHz

	local hTel = Instance.new("TextLabel")
	hTel.Position = UDim2.fromOffset(12, 126)
	hTel.Size = UDim2.new(1, -24, 0, 42)
	hTel.BackgroundTransparency = 1
	hTel.Font = Enum.Font.SpecialElite
	hTel.Text = "PHASE: 0 deg SYNC | CARRIER VALID"
	hTel.TextColor3 = Config.Colors.BoneMuted
	hTel.TextSize = 18
	hTel.TextWrapped = true
	hTel.ZIndex = 35
	hTel.Parent = hsCard
	hsTelemetryLbl = hTel

	local hsGuide = Instance.new("TextLabel")
	hsGuide.Position = UDim2.fromOffset(0, 232)
	hsGuide.Size = UDim2.new(1, 0, 0, 32)
	hsGuide.BackgroundTransparency = 1
	hsGuide.Font = Enum.Font.Arimo
	hsGuide.Text = "RULE: ACCEPT positive (+) SYNC carriers. REJECT negative (-), 0.0 Hz, or 180 deg ECHO Mimic spoofs!"
	hsGuide.TextColor3 = Config.Colors.WarnAmber
	hsGuide.TextSize = 14
	hsGuide.TextWrapped = true
	hsGuide.ZIndex = 34
	hsGuide.Parent = hsB

	local acceptBtn = makeButton(hsB, "Btn_HsAccept", "[1] ACCEPT GENUINE", GREEN_LOCKED, GREEN_LOCKED, UDim2.new(0.49, 0, 0, 56), UDim2.new(0, 0, 1, -56))
	acceptBtn.TextSize = 21
	acceptBtn.Activated:Connect(function()
		submitHandshakeDecision("Accept")
	end)

	local rejectBtn = makeButton(hsB, "Btn_HsReject", "[2] REJECT MIMIC", Config.Colors.DangerRed, Config.Colors.DangerRed, UDim2.new(0.49, 0, 0, 56), UDim2.new(0.51, 0, 1, -56))
	rejectBtn.TextSize = 21
	rejectBtn.Activated:Connect(function()
		submitHandshakeDecision("Reject")
	end)

	-- === BODY 3: ACT 3 MULTI-HIT PHASE ALIGNMENT ===
	local phB = Instance.new("Frame")
	phB.Name = "Act3PhaseBody"
	phB.Position = UDim2.fromOffset(0, 168)
	phB.Size = UDim2.new(1, 0, 1, -168)
	phB.BackgroundTransparency = 1
	phB.Visible = false
	phB.ZIndex = 33
	phB.Parent = card
	phaseBody = phB

	local phLive = Instance.new("TextLabel")
	phLive.Position = UDim2.fromOffset(0, 4)
	phLive.Size = UDim2.new(1, 0, 0, 26)
	phLive.BackgroundTransparency = 1
	phLive.Font = Enum.Font.Oswald
	phLive.Text = "NEEDLE: WAIT FOR CYAN TARGET BAND..."
	phLive.TextColor3 = Config.Colors.WarnAmber
	phLive.TextSize = 20
	phLive.TextXAlignment = Enum.TextXAlignment.Center
	phLive.ZIndex = 35
	phLive.Parent = phB
	phaseLiveLbl = phLive

	local track = Instance.new("Frame")
	track.Position = UDim2.fromOffset(0, 38)
	track.Size = UDim2.new(1, 0, 0, 88)
	track.BackgroundColor3 = Color3.fromRGB(8, 11, 14)
	track.BorderSizePixel = 0
	track.ZIndex = 34
	track.Parent = phB
	makeStroke(track, Config.Colors.BoneMuted, 1.5, 0.3)

	local band = Instance.new("Frame")
	band.AnchorPoint = Vector2.new(0.5, 0)
	band.Position = UDim2.fromScale(0.5, 0)
	band.Size = UDim2.fromScale(0.36, 1)
	band.BackgroundColor3 = Config.Colors.CyanZero
	band.BackgroundTransparency = 0.62
	band.BorderSizePixel = 0
	band.ZIndex = 35
	band.Parent = track
	makeStroke(band, Config.Colors.CyanZero, 1.5, 0.15)
	phaseZoneBand = band

	local bandLbl = Instance.new("TextLabel")
	bandLbl.Size = UDim2.fromScale(1, 1)
	bandLbl.BackgroundTransparency = 1
	bandLbl.Font = Enum.Font.Oswald
	bandLbl.Text = "TARGET ZONE"
	bandLbl.TextColor3 = Config.Colors.BoneWhite
	bandLbl.TextTransparency = 0.2
	bandLbl.TextSize = 18
	bandLbl.ZIndex = 35
	bandLbl.Parent = band

	local needle = Instance.new("Frame")
	needle.AnchorPoint = Vector2.new(0.5, 0.5)
	needle.Position = UDim2.fromScale(0.5, 0.5)
	needle.Size = UDim2.new(0, 8, 1, 14)
	needle.BackgroundColor3 = Config.Colors.BoneWhite
	needle.BorderSizePixel = 0
	needle.ZIndex = 36
	needle.Parent = track
	phaseNeedle = needle

	local phGuideBox = Instance.new("Frame")
	phGuideBox.Position = UDim2.fromOffset(0, 142)
	phGuideBox.Size = UDim2.new(1, 0, 0, 120)
	phGuideBox.BackgroundColor3 = Color3.fromRGB(14, 18, 22)
	phGuideBox.BorderSizePixel = 0
	phGuideBox.ZIndex = 34
	phGuideBox.Parent = phB
	makeStroke(phGuideBox, Config.Colors.BoneMuted, 1, 0.5)

	local phGuide = Instance.new("TextLabel")
	phGuide.Position = UDim2.fromOffset(14, 10)
	phGuide.Size = UDim2.new(1, -28, 1, -20)
	phGuide.BackgroundTransparency = 1
	phGuide.Font = Enum.Font.Arimo
	phGuide.Text = ""
	phGuide.TextColor3 = Config.Colors.BoneWhite
	phGuide.TextSize = 15
	phGuide.TextWrapped = true
	phGuide.TextXAlignment = Enum.TextXAlignment.Left
	phGuide.TextYAlignment = Enum.TextYAlignment.Top
	phGuide.ZIndex = 35
	phGuide.Parent = phGuideBox
	phaseGuideText = phGuide

	local alignBtn = makeButton(phB, "Btn_AlignPhase", "LOCK ALIGNMENT [SPACE]", Config.Colors.BoneWhite, Config.Colors.InkDark, UDim2.new(1, 0, 0, 50), UDim2.new(0, 0, 1, -50))
	alignBtn.Activated:Connect(submitActiveChallenge)
	phaseAlignBtn = alignBtn

	-- === FIRST-TIME DISMISSABLE TUTORIAL CARD OVERLAY ===
	local tutOv = Instance.new("Frame")
	tutOv.Name = "TutorialOverlay"
	tutOv.Position = UDim2.fromOffset(0, 44)
	tutOv.Size = UDim2.new(1, 0, 1, -44)
	tutOv.Active = true
	tutOv.Visible = false
	tutOv.ZIndex = 50
	tutOv.Parent = card
	UiTheme.ApplyPanel(tutOv, {
		accent = UiTheme.Palette.Amber,
		bg = UiTheme.Palette.BgDeep,
		transparency = 0.02,
		withScratches = true,
		withScanlines = true,
		withFrame9 = true,
		strokeThickness = 1.8,
	})
	tutorialOverlay = tutOv

	local tutPad = Instance.new("UIPadding")
	tutPad.PaddingLeft = UDim.new(0, 24)
	tutPad.PaddingRight = UDim.new(0, 24)
	tutPad.PaddingTop = UDim.new(0, 22)
	tutPad.PaddingBottom = UDim.new(0, 20)
	tutPad.Parent = tutOv

	local tIcon = Instance.new("ImageLabel")
	tIcon.Size = UDim2.fromOffset(44, 44)
	tIcon.Position = UDim2.fromOffset(0, 0)
	tIcon.BackgroundTransparency = 1
	tIcon.Image = Config.Icons.Tuner
	tIcon.ImageColor3 = Config.Colors.CyanZero
	tIcon.ScaleType = Enum.ScaleType.Fit
	tIcon.ZIndex = 52
	tIcon.Parent = tutOv
	tutIconImg = tIcon

	local tTitle = Instance.new("TextLabel")
	tTitle.Position = UDim2.fromOffset(56, 2)
	tTitle.Size = UDim2.new(1, -56, 0, 40)
	tTitle.BackgroundTransparency = 1
	tTitle.Font = Enum.Font.Oswald
	tTitle.Text = "HOW TO PLAY"
	tTitle.TextColor3 = Config.Colors.CyanZero
	tTitle.TextSize = 25
	tTitle.TextXAlignment = Enum.TextXAlignment.Left
	tTitle.ZIndex = 52
	tTitle.Parent = tutOv
	tutTitleLbl = tTitle

	local tBody = Instance.new("TextLabel")
	tBody.Position = UDim2.fromOffset(0, 62)
	tBody.Size = UDim2.new(1, 0, 1, -134)
	tBody.BackgroundTransparency = 1
	tBody.Font = Enum.Font.Arimo
	tBody.Text = ""
	tBody.TextColor3 = Config.Colors.BoneWhite
	tBody.TextSize = 17
	tBody.TextWrapped = true
	tBody.TextXAlignment = Enum.TextXAlignment.Left
	tBody.TextYAlignment = Enum.TextYAlignment.Top
	tBody.LineHeight = 1.25
	tBody.ZIndex = 52
	tBody.Parent = tutOv
	tutBodyLbl = tBody

	local tutBtn = makeButton(tutOv, "Btn_DismissTutorial", "GOT IT - START [SPACE]", Config.Colors.CyanZero, Config.Colors.InkDark, UDim2.new(1, 0, 0, 50), UDim2.new(0, 0, 1, -50))
	tutBtn.ZIndex = 53
	tutBtn.Activated:Connect(function()
		AudioController.PlayUiClick(1.1)
		dismissTutorial(true)
	end)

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
			ref.telemetryLbl.Text = string.format("CHANNEL %d  |  %s", chIdx, tel)
			ref.telemetryLbl.TextColor3 = if isSuspicious then Config.Colors.WarnAmber else Config.Colors.CyanZero

			for _, c in ipairs(ref.chipsRow:GetChildren()) do
				if c:IsA("GuiObject") then c:Destroy() end
			end
			local tones = if typeof(data.tones) == "table" then data.tones :: { string } else {}
			local n = math.max(1, #tones)
			local frac = 1 / n
			for i, tone in ipairs(tones) do
				local col = getToneColor(tone)
				local chip = Instance.new("TextLabel")
				chip.LayoutOrder = i
				chip.Size = UDim2.new(frac, -5, 1, 0)
				chip.BackgroundColor3 = UiTheme.DarkTint(col, 0.25)
				chip.BorderSizePixel = 0
				chip.Font = Enum.Font.Oswald
				chip.Text = string.format("%d: %s", i, tone)
				chip.TextColor3 = col
				chip.TextSize = if n >= 6 then 18 else 21
				chip.ZIndex = 36
				chip.Parent = ref.chipsRow
				makeStroke(chip, col, 1.5, 0.15)
				local cr = Instance.new("UICorner")
				cr.CornerRadius = UDim.new(0, 4)
				cr.Parent = chip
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
	local driftNote = if tuneDriftFreqAmp > 0 then " [DRIFTING]" else ""
	if headerTitle then
		headerTitle.Text = string.format("ACT I // BAND %d/%d: %s%s", tuneBandIndex, tuneBandsTotal, tuneBandName, driftNote)
	end
end

local function updatePhaseZoneVisuals()
	if phaseZoneBand then
		phaseZoneBand.Position = UDim2.fromScale(phaseZoneCenter / 100, 0)
		phaseZoneBand.Size = UDim2.fromScale(math.clamp((phaseZoneTol * 2) / 100, 0.08, 0.6), 1)
	end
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
		setGoalHeader("GOAL: Match FREQ & PHASE across all 3 bands. Track the cyan wave if it drifts!")
		setStatus("Align FREQ [A/D] & PHASE [W/S] until GREEN, then press [SPACE] to lock band.", Config.Colors.BoneWhite)
		showBody("Act1Tune")
	elseif kind == "Act1TuneBandAdvance" then
		AudioController.PlayUiClick(1.25)
		applyAct1BandPayload(payload)
		setStatus(tostring(payload.message or "BAND LOCKED! NEXT BAND..."), GREEN_LOCKED)
	elseif kind == "Act1TuneResult" then
		local ok = payload.ok == true
		local msg = tostring(payload.message or "")
		setStatus(msg, if ok then GREEN_LOCKED else Config.Colors.DangerRed)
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
			setStatus(payload.warning, Config.Colors.DangerRed)
		else
			setStatus("Compare both Carrier Telemetry lines and press [1] or [2] to verify the genuine signal.", Config.Colors.BoneWhite)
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
						.. "- Verified %d-tone code is pinned to your top-right HUD.\n"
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
		setStatus("SIGNAL VERIFIED! PLAYING TONES & PINNING TO TOP-RIGHT HUD.", GREEN_LOCKED)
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
		setGoalHeader(string.format("2. Enter all %d tones from Panel A, press [SPACE], then filter the Mimic Handshake.", activePatternLen))
		if routeControlsHintLbl then
			routeControlsHintLbl.Text = "CONTROLS: [1] LOW | [2] MID | [3] HIGH | [4] ZERO  |  [X] Clear  |  [SPACE] Transmit"
		end
		setStatus(string.format("Select all %d coloured tones in order, then press [SPACE].", activePatternLen), Config.Colors.BoneWhite)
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
		setGoalHeader("STAGE 2: ACCEPT positive (+) SYNC carriers [1]. REJECT negative/echo Mimic spoofs [2]!")
		if hsCounterLbl then
			hsCounterLbl.Text = string.format("INCOMING PULSE %d / %d", handshakePulseIndex, handshakePulsesTotal)
		end
		local pulse = payload.pulse
		if typeof(pulse) == "table" then
			local tone = tostring(pulse.tone or "MID")
			local hzText = tostring(pulse.hzText or "+4.2 Hz")
			local tel = tostring(pulse.telemetry or "")
			local isNeg = string.sub(hzText, 1, 1) == "-"
			if hsToneBadge then
				local col = getToneColor(tone)
				hsToneBadge.Text = "TONE: " .. tone
				hsToneBadge.TextColor3 = col
			end
			if hsHzLbl then
				hsHzLbl.Text = hzText
				hsHzLbl.TextColor3 = if isNeg then Config.Colors.DangerRed else Config.Colors.CyanZero
			end
			if hsTelemetryLbl then
				hsTelemetryLbl.Text = tel
				hsTelemetryLbl.TextColor3 = if isNeg then Config.Colors.WarnAmber else Config.Colors.BoneWhite
			end
		end
		if payload.failed == true then
			AudioController.PlayUiError()
			setStatus(tostring(payload.message or "HANDSHAKE MISMATCH - RETRYING!"), Config.Colors.DangerRed)
		else
			AudioController.PlayUiClick(1.18)
			setStatus(tostring(payload.message or "VERIFY INCOMING CARRIER..."), GREEN_LOCKED)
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
			setStatus(tostring(payload.message or "SIGNAL ROUTED - SOUNDPROOF DOOR OPENED!"), GREEN_LOCKED)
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
			setStatus(tostring(payload.message or "WRONG CODE - RESET. CHECK ROUTING CODE & TRY AGAIN."), Config.Colors.WarnAmber)
		else
			cachedPattern = nil
			if onRoutingCodeChangedCb then
				onRoutingCodeChangedCb(nil, nil, false)
			end
			setStatus(tostring(payload.message or "SEQUENCE REJECTED - NOISE SPIKE! RE-CHECK PANEL A"), Config.Colors.DangerRed)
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
		updatePhaseZoneVisuals()

		if phaseMode == "Breaker" then
			if headerTitle then headerTitle.Text = "ACT III // SUBSTATION BREAKER SURGE" end
			setGoalHeader(string.format("GOAL: Lock %d consecutive voltage hits inside the CYAN band to restore Substation power.", phaseHitsRequired))
		elseif phaseMode == "CorePurge" then
			if headerTitle then headerTitle.Text = "ACT III // ZERO-POINT CORE PURGE" end
			setGoalHeader(string.format("FINAL OVERRIDE: Lock %d overdrive hits to purge 0.0 Hz and unseal East Airlock!", phaseHitsRequired))
		else
			if headerTitle then headerTitle.Text = "ACT III // PHASE ALIGN: " .. string.upper(phaseStationLabel) end
			setGoalHeader(string.format("GOAL: Lock %d consecutive hits inside the CYAN band to prime %s.", phaseHitsRequired, phaseStationLabel))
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
		setStatus("WAIT FOR THE NEEDLE TO TURN GREEN INSIDE THE CYAN BAND, THEN PRESS [SPACE]!", Config.Colors.BoneWhite)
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
		updatePhaseZoneVisuals()
		setStatus(tostring(payload.message or "LOCK CONFIRMED! NEXT HIT..."), GREEN_LOCKED)
	elseif kind == "Act3PhaseResult" then
		local ok = payload.ok == true
		setStatus(tostring(payload.message or ""), if ok then GREEN_LOCKED else Config.Colors.DangerRed)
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
			updatePhaseZoneVisuals()
		end
	end
end

function ChallengeController.Init()
	challengeGui = buildChallengeGui()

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

		if tutorialOpen then
			if input.KeyCode == Enum.KeyCode.Space or input.KeyCode == Enum.KeyCode.Return then
				AudioController.PlayUiClick(1.1)
				dismissTutorial(true)
			end
			return
		end

		if input.KeyCode == Enum.KeyCode.G then
			if onThrowLureCb then onThrowLureCb() end
			return
		end

		if activeKind == "Act1Tune" then
			local shiftHeld = UserInputService:IsKeyDown(Enum.KeyCode.LeftShift) or UserInputService:IsKeyDown(Enum.KeyCode.RightShift)
			local freqStep = if shiftHeld then 1.0 else 0.2
			local phaseStep = if shiftHeld then 45 else 10
			if input.KeyCode == Enum.KeyCode.A or input.KeyCode == Enum.KeyCode.Left then
				stepFreq(-freqStep)
				return
			elseif input.KeyCode == Enum.KeyCode.D or input.KeyCode == Enum.KeyCode.Right then
				stepFreq(freqStep)
				return
			elseif input.KeyCode == Enum.KeyCode.W or input.KeyCode == Enum.KeyCode.Up then
				stepPhase(phaseStep)
				return
			elseif input.KeyCode == Enum.KeyCode.S or input.KeyCode == Enum.KeyCode.Down then
				stepPhase(-phaseStep)
				return
			end
		elseif activeKind == "Act2Filter" then
			if input.KeyCode == Enum.KeyCode.One then
				submitChannelChoice(1)
				return
			elseif input.KeyCode == Enum.KeyCode.Two then
				submitChannelChoice(2)
				return
			end
		elseif activeKind == "Act2Handshake" then
			if input.KeyCode == Enum.KeyCode.One then
				submitHandshakeDecision("Accept")
				return
			elseif input.KeyCode == Enum.KeyCode.Two then
				submitHandshakeDecision("Reject")
				return
			end
		elseif activeKind == "Act2Route" then
			local toneIdx: number? = nil
			if input.KeyCode == Enum.KeyCode.One then
				toneIdx = 1
			elseif input.KeyCode == Enum.KeyCode.Two then
				toneIdx = 2
			elseif input.KeyCode == Enum.KeyCode.Three then
				toneIdx = 3
			elseif input.KeyCode == Enum.KeyCode.Four then
				toneIdx = 4
			elseif input.KeyCode == Enum.KeyCode.X then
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

		if input.KeyCode == Enum.KeyCode.Space or input.KeyCode == Enum.KeyCode.Return then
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
