--!strict
-- StarterPlayerScripts.RZ_Client.HudController
-- Wires LobbyGui, GameplayHudGui, OverlayFxGui, EndScreenGui, Unified Caption/Toast Queue,
-- Conditional Stamina/Hints/Controls, Lives HUD, Paper Archive End Report, and Jumpscare routing.

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local UiTheme = require(Shared:WaitForChild("UiTheme"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")

local LobbyReadyRemote = Remotes:WaitForChild("LobbyReady", 5) :: RemoteEvent?
local LobbyStateRemote = Remotes:WaitForChild("LobbyState", 5) :: RemoteEvent?
local ObjectiveStateRemote = Remotes:WaitForChild("ObjectiveState") :: RemoteEvent
local ChaseCueRemote = Remotes:WaitForChild("ChaseCue") :: RemoteEvent
local JumpscareRemote = Remotes:WaitForChild("Jumpscare") :: RemoteEvent
local MatchEndRemote = Remotes:WaitForChild("MatchEnd") :: RemoteEvent
local HideRequestRemote = Remotes:WaitForChild("HideRequest") :: RemoteEvent
local MenuActionRemote = Remotes:WaitForChild("MenuAction") :: RemoteEvent
local AudioLogCollectedRemote = Remotes:WaitForChild("AudioLogCollected") :: RemoteEvent
local LifeLostRemote = Remotes:WaitForChild("LifeLost", 10) :: RemoteEvent?

local AudioController = require(script.Parent:WaitForChild("AudioController"))
local JumpscareController = require(script.Parent:WaitForChild("JumpscareController"))

local HudController = {}

export type LiftOverviewEntry = {
	roomIndex: number,
	displayName: string,
	mode: string,
	difficulty: string,
	count: number,
	maxPlayers: number,
	state: string,
	countdown: number,
}

type LiftOverviewRowRef = {
	row: Frame,
	stroke: UIStroke,
	nameLbl: TextLabel,
	tagBg: Frame,
	tagStroke: UIStroke,
	tagLbl: TextLabel,
	countLbl: TextLabel,
	statusLbl: TextLabel,
}

type ToastTone = "info" | "danger" | "neutral"

type ToastEntry = {
	speaker: string,
	body: string,
	tone: ToastTone,
	duration: number,
	typewriter: boolean,
	onStart: (() -> ())?,
}

local P = UiTheme.Palette
local localPlayer = Players.LocalPlayer
local currentInputMode: UiTheme.InputMode = UiTheme.GetPreferredInput()
local lobbyGui: ScreenGui? = nil
local lobbyGearHintLabel: TextLabel? = nil
local descentLiftsPanel: Frame? = nil
local descentLiftRows: { [number]: LiftOverviewRowRef } = {}
local hudGui: ScreenGui? = nil
local endGui: ScreenGui? = nil
local applyPhoneHudLayout: (boolean) -> ()
local refreshPromptUi: () -> ()
local fxGui: ScreenGui? = nil

-- Unified single-queue caption / tip / toast UI (bottom-center above hotbar)
local subtitleGui: ScreenGui? = nil
local subtitleCard: Frame? = nil
local SUBTITLE_BG = 0.2 -- caption backing: dark enough for 4.5:1 over a lit wall, no border
local subtitleSpeaker: TextLabel? = nil
local subtitleBody: TextLabel? = nil
local toastQueue: { ToastEntry } = {}
local activeToast: ToastEntry? = nil
local toastToken = 0

-- Objective panel & folded ACT timer + conditional 8s hint
local objectiveHintLabel: TextLabel? = nil
local objectiveHintToken = 0
local objectiveHintActive = false
local lastObjectiveTextKey = ""
local lastObjectiveHintKey = ""
local objCountRow: Frame? = nil
local objSideRow: Frame? = nil
local objSideLabel: TextLabel? = nil
local objDetailRow: Frame? = nil
local actTimerInlineLabel: TextLabel? = nil
local controlsKeyHintCap: Frame? = nil
local controlsKeyHintDismissed = false
local routingCodePanel: Frame? = nil
local routingCodeHeader: TextLabel? = nil
local routingCodeChipsRow: Frame? = nil
local act2StepState: "read" | "enter" | "door" = "read"
local act2StepStation = ""
local reduceFlashing = false
local lastShownAct = 0
local lastCountdownBeep = -1
local blindTipToken = 0

-- Folded ACT timer clock state (separate ActTimerPanel retired)
local actTimerStartedAt = 0
local currentActNum = 1
local act3EscapeTimer = 0
local actTimerLoopStarted = false

-- Conditional controls hint state (first 20s of first match in session, or while H is held)
local firstMatchControlsStarted = false
local firstMatchControlsUntil = 0
local controlsKeyHeld = false
local controlsKeyHintUntil = 0

-- Conditional stamina meter state (visible only while < 100%, fades out 1.5s after full)
local staminaHostFrame: Frame? = nil
local staminaFillFrame: Frame? = nil
local staminaValueLabel: TextLabel? = nil
local staminaTitleLabel: TextLabel? = nil
local staminaTrackFrame: Frame? = nil
local staminaVisible = false
local staminaHideScheduled = false
local staminaHideToken = 0

-- Hotbar slot state setters & refs
local hotbarFrame: Frame? = nil
local slotFlashlightSetSelected: ((boolean) -> ())? = nil
local slotLureSetSelected: ((boolean) -> ())? = nil
local slotKeySetSelected: ((boolean) -> ())? = nil
local slotKey: TextButton? = nil
local slotKeyIcon: ImageLabel? = nil
local BATTERY_CELLS = 5
local batteryCells: { Frame } = {}
local slotKeyStatus: TextLabel? = nil
local slotFlashlightBadgeLbl: TextLabel? = nil
local slotTunerBadgeLbl: TextLabel? = nil
local slotLureBadgeLbl: TextLabel? = nil

-- Touch action buttons container (shown when PreferredInput == "Touch")
local touchButtonsPanel: Frame? = nil
local touchCrouchWrap: Frame? = nil

-- Player Lives (Hearts) HUD & animation state
type HeartSlotRef = {
	slot: Frame,
	icon: ImageLabel,
	strike: Frame, -- drawn across a lost heart
	animating: boolean,
}
-- The heartbeat trace: how close real danger is. level comes from NoiseMeterController's attribute.
local pulse = {
	conn = nil :: RBXScriptConnection?,
	strip = nil :: Frame?,
	edge = nil :: Path2D?,
	trace = nil :: Path2D?,
	shield = nil :: Frame?,
	level = -1,
	offset = 0,
	flatUntil = 0,
	flat = false,
	width = 0,
	beat = {} :: { { number } }, -- one heartbeat on the trace
	levels = {} :: { [number]: { gap: number, speed: number } },
	captionAt = nil :: UDim2?, -- where this module last put the caption card
	meterRight = 0, -- right edge of the noise meter in caption units, 0 while it is hidden
	fitObjective = nil :: (() -> ())?, -- narrows the objective's shade to its text
}
local livesPanel: Frame? = nil
local livesCountLabel: TextLabel? = nil
local heartsRow: Frame? = nil
local heartSlots: { HeartSlotRef } = {}
local lifeBanner: Frame? = nil
local lifeBannerScale: UIScale? = nil
local lifeBannerTitle: TextLabel? = nil
local lifeBannerSub: TextLabel? = nil
local lifePulseFrame: Frame? = nil
local lifePulseEdges: { Frame } = {}
local lifeBannerToken = 0
local lifePulseToken = 0
local builtMaxLives = 0
local currentHudMode = "Menu"

-- Modal watcher state (Challenge / Store / Menu)
local modalBlockingHud = false
local watchedModalGuis: { [ScreenGui]: RBXScriptConnection } = {}

-- Spectator state (legacy refs kept dormant; SpectateController owns active spectator UI)
local spectateIndex = 1
local currentSpectateTarget: Player? = nil

local onReturnMenuCb: (() -> ())? = nil
local onLobbyPayloadCb: ((string, boolean, string) -> ())? = nil
local onDistortionCb: ((number, number, number, number?) -> ())? = nil
local onFlashlightTapCb: (() -> ())? = nil
local onTunerTapCb: (() -> ())? = nil
local onLureTapCb: (() -> ())? = nil
local onOpenStoreTabCb: (("STORE" | "LOADOUT" | "PHANTOM") -> ())? = nil

local function sanitizeUiText(raw: string): string
	-- Enforce DESIGN.md R-02: never display em dash (U+2014) in UI copy
	local s = string.gsub(raw, "%s*\u{2014}%s*", ". ")
	return s
end

-- HUD text sits straight on the 3D view, so its dark outline is what keeps it readable
local function outlineText(label: TextLabel)
	label.TextStrokeColor3 = Color3.new(0, 0, 0)
	label.TextStrokeTransparency = 0.3
end

-- Worn steel body shared by the noise meter, the pulse monitor and the tool keys: a lit top edge, scratches
-- and, on the two instruments, the same slotted screws the calibration panel has.
local function steelPlate(frame: GuiObject, radius: number, screwAt: { UDim2 }?)
	for _, ch in ipairs(frame:GetChildren()) do
		if ch:IsA("UIGradient") or ch.Name == "RZ_Steel" then ch:Destroy() end
	end
	frame.BackgroundColor3 = Color3.new(1, 1, 1) -- the gradient carries the colour
	frame.BackgroundTransparency = 0.04
	frame.BorderSizePixel = 0
	local g = Instance.new("UIGradient")
	g.Rotation = 90
	g.Color = ColorSequence.new(P.PanelHi:Lerp(P.Stroke, 0.35), P.Panel)
	g.Parent = frame
	local corner = frame:FindFirstChildOfClass("UICorner") or Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, radius)
	corner.Parent = frame

	-- One layer holds the wear, so a list layout or padding on the plate never moves it
	local wear = Instance.new("ImageLabel")
	wear.Name = "RZ_Steel"
	wear.BackgroundTransparency = 1
	wear.Image = UiTheme.Textures.Scratches
	wear.ImageColor3 = P.Bone
	wear.ImageTransparency = 0.72
	wear.ScaleType = Enum.ScaleType.Crop
	wear.Size = UDim2.fromScale(1, 1)
	wear.Active = false
	wear.Interactable = false
	wear.ZIndex = frame.ZIndex
	local wearCorner = Instance.new("UICorner")
	wearCorner.CornerRadius = UDim.new(0, radius)
	wearCorner.Parent = wear
	local rim = Instance.new("UIStroke")
	rim.Thickness = 1.5
	rim.Color = Color3.new(1, 1, 1)
	local rimShade = Instance.new("UIGradient")
	rimShade.Rotation = 90
	rimShade.Color = ColorSequence.new(P.Muted, P.Bg)
	rimShade.Parent = rim
	rim.Parent = wear
	for i, at in ipairs(screwAt or {}) do
		local screw = Instance.new("Frame")
		screw.Name = "Screw_" .. i
		screw.AnchorPoint = Vector2.new(0.5, 0.5)
		screw.Position = at
		screw.Size = UDim2.fromOffset(8, 8)
		screw.BackgroundColor3 = P.Muted
		screw.BorderSizePixel = 0
		screw.ZIndex = frame.ZIndex + 1
		local round = Instance.new("UICorner")
		round.CornerRadius = UDim.new(1, 0)
		round.Parent = screw
		local slot = Instance.new("Frame")
		slot.AnchorPoint = Vector2.new(0.5, 0.5)
		slot.Position = UDim2.fromScale(0.5, 0.5)
		slot.Size = UDim2.fromOffset(8, 2)
		slot.Rotation = 25 + i * 55
		slot.BackgroundColor3 = P.Bg
		slot.BorderSizePixel = 0
		slot.ZIndex = frame.ZIndex + 2
		slot.Parent = screw
		screw.Parent = wear
	end
	return wear
end

-- Every key of the HUD, tool or movement, is the raised cap of the calibration panel: a steel cap over a dark
-- side. The button is the side. Padding holds the cap and whatever is printed on it, so a press moves both down.
local function raisedKey(btn: GuiButton, name: string)
	local TRAVEL = 6
	local face = P.Stroke:Lerp(P.Muted, 0.22)
	for _, ch in ipairs(btn:GetChildren()) do
		if ch:IsA("UIGradient") or ch.Name == "RZ_Steel" or ch.Name == "KeyTravel" then ch:Destroy() end
	end
	local function round(host: Instance)
		local corner = host:FindFirstChildOfClass("UICorner") or Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 5)
		corner.Parent = host
	end
	btn.BackgroundTransparency = 1
	btn.BorderSizePixel = 0
	round(btn)
	local travel = Instance.new("UIPadding")
	travel.Name = "KeyTravel"
	travel.PaddingBottom = UDim.new(0, TRAVEL)
	travel.Parent = btn
	local function plate(plateName: string, color: Color3, z: number): Frame
		local f = Instance.new("Frame")
		f.Name = plateName
		f.Size = UDim2.fromScale(1, 1)
		f.BackgroundColor3 = color
		f.BorderSizePixel = 0
		f.Active = false
		f.Interactable = false
		f.ZIndex = z
		round(f)
		f.Parent = btn
		return f
	end
	local side = plate(name .. "Side", face:Lerp(P.Bg, 0.62), btn.ZIndex)
	side.Size = UDim2.new(1, 0, 1, TRAVEL)
	local cap = plate(name, face, btn.ZIndex + 1)
	local shade = Instance.new("UIGradient")
	shade.Rotation = 90
	shade.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.new(0.7, 0.7, 0.7))
	shade.Parent = cap
	local rim = Instance.new("UIStroke")
	rim.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	rim.Color = Color3.new(1, 1, 1)
	rim.Parent = cap
	local rimShade = Instance.new("UIGradient")
	rimShade.Rotation = 90
	rimShade.Color = ColorSequence.new(Color3.new(1, 1, 1), Color3.new(0, 0, 0))
	rimShade.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.3),
		NumberSequenceKeypoint.new(0.4, 0.85),
		NumberSequenceKeypoint.new(1, 0.4),
	})
	rimShade.Parent = rim

	local function press(down: boolean)
		local top = if down then TRAVEL - 1 else 0
		travel.PaddingTop, travel.PaddingBottom = UDim.new(0, top), UDim.new(0, TRAVEL - top)
		side.Position = UDim2.fromOffset(0, -top)
	end
	btn.MouseButton1Down:Connect(function() press(true) end)
	local function up() press(false) end
	btn.MouseButton1Up:Connect(up)
	btn.MouseLeave:Connect(up)
	btn:GetPropertyChangedSignal("Visible"):Connect(up) -- hidden under a thumb, it never sees the release
end

-- Red print is under 3:1 on the steel, so a key in trouble turns red itself and keeps bone print, like ABORT
local function keyAlarm(btn: Instance, on: boolean)
	local cap = btn:FindFirstChild("RZ_KeyCap")
	if cap and cap:IsA("Frame") then
		cap.BackgroundColor3 = if on then P.Danger:Lerp(P.Bg, 0.5) else P.Stroke:Lerp(P.Muted, 0.22)
	end
end

-- The dark gap round a key. In use it lights up instead.
local function keyEdge(rim: UIStroke, lit: Color3?)
	rim.Thickness = 2
	rim.Color = lit or Color3.new(0, 0, 0)
	rim.Transparency = if lit then 0 else 0.25
end

local function isReducedMotion(): boolean
	return reduceFlashing or GuiService.ReducedMotionEnabled or localPlayer:GetAttribute("ReduceFlashing") == true
end

local function isModalScreenGui(inst: Instance): boolean
	if not inst:IsA("ScreenGui") then
		return false
	end
	local name = inst.Name
	return string.find(name, "Challenge", 1, true) ~= nil
		or name == "StoreGui"
		or name == "MainMenuGui"
end

local function computeModalBlocking(): boolean
	if localPlayer:GetAttribute("InMenu") == true then
		return true
	end
	local pg = localPlayer:FindFirstChild("PlayerGui")
	if not pg then
		return false
	end
	for _, ch in ipairs(pg:GetChildren()) do
		if ch:IsA("ScreenGui") and ch.Enabled and isModalScreenGui(ch) then
			return true
		end
	end
	return false
end

local pumpToastQueue: () -> ()

local function refreshConditionalHudVisibility()
	modalBlockingHud = computeModalBlocking()
	local isGameplay = (currentHudMode == "Gameplay")
	local isTouch = (currentInputMode == "Touch")
	local isSpec = localPlayer:GetAttribute("Spectating") == true
	local specTopBusy = isSpec and localPlayer:GetAttribute("RZ_SpectateTopBusy") == true
	local now = os.clock()

	if hudGui then
		-- OverlayFxGui (50) darkens the screen edges in a chase, exactly when the gauge and lives matter most.
		-- In play the HUD sits just above it; jumpscares raise the overlay to 120 and still cover everything.
		local cut = hudGui.Parent and hudGui.Parent:FindFirstChild("RZ_CutsceneGui")
		local inCutscene = cut ~= nil and cut:IsA("ScreenGui") and cut.Enabled
		hudGui.DisplayOrder = if isGameplay and not modalBlockingHud and not inCutscene then 51 else 10
		local showPersonal = (currentHudMode == "Descending" or currentHudMode == "Gameplay")
			and (not isSpec)
			and (not modalBlockingHud)
		local hb = hotbarFrame or hudGui:FindFirstChild("Hotbar")
		if hb and hb:IsA("GuiObject") then
			hb.Visible = showPersonal
		end
		local bl = hudGui:FindFirstChild("BottomLeftHud")
		if bl and bl:IsA("GuiObject") then
			bl.Visible = showPersonal
		end
		if livesPanel then
			local st = tostring(Shared:GetAttribute("MatchState") or "Lobby")
			local inAct = (st == "Act1" or st == "Act2" or st == "Act3")
			livesPanel.Visible = isGameplay and inAct and (not modalBlockingHud)
		end

		local objPanel = hudGui:FindFirstChild("ObjectivePanel") :: Frame?
		if objPanel then
			objPanel.Visible = isGameplay and (not specTopBusy) and (not modalBlockingHud)
		end

		local hintsPanel = hudGui:FindFirstChild("ControlHintsPanel") :: GuiObject?
		if hintsPanel then
			local withinFirstMatchIntro = firstMatchControlsStarted and (now < firstMatchControlsUntil)
			local showControls = isGameplay
				and (not isSpec)
				and (not isTouch)
				and (not modalBlockingHud)
				and (withinFirstMatchIntro or controlsKeyHeld)
			hintsPanel.Visible = showControls
		end

		if touchButtonsPanel then
			touchButtonsPanel.Visible = isGameplay and (not isSpec) and isTouch and (not modalBlockingHud)
		end

		if objectiveHintLabel then
			objectiveHintLabel.Visible = isGameplay and (not isSpec) and objectiveHintActive and (not modalBlockingHud)
		end
		if objDetailRow then
			-- Clock and tapes recede with the hint; [H] brings them back. Without a keyboard there is no H,
			-- so they stay. The Act 3 escape clock always stays.
			-- A phone has no room for this row, the least urgent one, so there only the escape clock shows.
			objDetailRow.Visible = act3EscapeTimer > 0
				or (not isTouch and (objectiveHintActive or controlsKeyHeld or currentInputMode ~= "KeyboardAndMouse"))
		end

		if controlsKeyHintCap then
			local showKeyHint = isGameplay
				and (not isSpec)
				and (not isTouch)
				and (not modalBlockingHud)
				and (not controlsKeyHintDismissed)
				and firstMatchControlsStarted
				and (now < controlsKeyHintUntil)
			controlsKeyHintCap.Visible = showKeyHint
		end

		local legacyTip = hudGui:FindFirstChild("BlindEchoTipBanner")
		if legacyTip and legacyTip:IsA("GuiObject") then
			legacyTip.Visible = false
		end
	end

	if subtitleCard then
		if modalBlockingHud then
			subtitleCard.Visible = false
		elseif activeToast ~= nil then
			subtitleCard.Visible = true
		elseif #toastQueue > 0 then
			pumpToastQueue()
		end
	end
	refreshPromptUi()
end

local function watchModalGui(inst: Instance)
	if not (isModalScreenGui(inst) or inst.Name == "RZ_CutsceneGui") then return end
	local sg = inst :: ScreenGui
	if watchedModalGuis[sg] then return end
	watchedModalGuis[sg] = sg:GetPropertyChangedSignal("Enabled"):Connect(refreshConditionalHudVisibility)
	refreshConditionalHudVisibility()
end

function HudController.SetReduceFlashing(val: boolean)
	reduceFlashing = val
	-- UiTheme, CursorController and ChallengeController read the setting from this attribute
	localPlayer:SetAttribute("ReduceFlashing", val)
end

function HudController.SetCallbacks(
	returnMenuCb: () -> (),
	lobbyPayloadCb: (string, boolean, string) -> (),
	distortionCb: (number, number, number, number?) -> (),
	flashlightTapCb: () -> (),
	tunerTapCb: () -> (),
	lureTapCb: () -> (),
	openStoreTabCb: (("STORE" | "LOADOUT" | "PHANTOM") -> ())?
)
	onReturnMenuCb = returnMenuCb
	onLobbyPayloadCb = lobbyPayloadCb
	onDistortionCb = distortionCb
	onFlashlightTapCb = flashlightTapCb
	onTunerTapCb = tunerTapCb
	onLureTapCb = lureTapCb
	onOpenStoreTabCb = openStoreTabCb
end

-- === Unified Bottom-Center Caption / Tip / Toast Queue ===

local function parseSpeakerAndBody(rawText: string, explicitSpeaker: string?): (string, string, ToastTone)
	local cleanRaw = sanitizeUiText(rawText)
	local speaker = explicitSpeaker or ""
	local body = cleanRaw
	if speaker == "" then
		local bracketTag, rest = string.match(cleanRaw, "^%[([^%]]+)%]%s*(.*)$")
		if bracketTag and rest and rest ~= "" then
			speaker = string.upper(bracketTag)
			body = rest
		else
			local colonTag, colonRest = string.match(cleanRaw, "^([A-Za-z0-9 %-#_]+):%s*(.+)$")
			if colonTag and #colonTag <= 24 and colonRest then
				speaker = string.upper(colonTag)
				body = colonRest
			else
				speaker = "OPERATOR"
			end
		end
	else
		speaker = string.upper(sanitizeUiText(speaker))
	end

	local tone: ToastTone = "info"
	if string.find(speaker, "ALERT") or string.find(speaker, "DISTORTED") or string.find(speaker, "ANOMALY") or string.find(speaker, "WARNING") then
		tone = "danger"
	elseif string.find(speaker, "NARRATOR") then
		tone = "neutral"
	end

	if string.sub(speaker, -1) ~= ":" then
		speaker = speaker .. ":"
	end
	return speaker, body, tone
end

local function updateSubtitlePosition()
	if not (subtitleCard and subtitleGui) then return end
	local isHidden = localPlayer:GetAttribute("Hidden") == true
	local isSpec = localPlayer:GetAttribute("Spectating") == true
	local isTouch = (currentInputMode == "Touch")
	local isCutscene = (currentHudMode == "Cutscene")
	local sizeCon = subtitleCard:FindFirstChild("SubtitleSizeConstraint") :: UISizeConstraint?
	local scaleObj = subtitleGui:FindFirstChild("RZ_DeviceScale")
	local scale = if scaleObj and scaleObj:IsA("UIScale") then math.max(scaleObj.Scale, 0.01) else 1
	local origin, screenW = subtitleGui.AbsolutePosition, subtitleGui.AbsoluteSize.X / scale

	local function place(anchorY: number, x: number, y: UDim, width: number)
		if not subtitleCard then return end
		if sizeCon then
			sizeCon.MinSize = Vector2.new(0, 36)
			sizeCon.MaxSize = Vector2.new(540, 170)
		end
		subtitleCard.AnchorPoint = Vector2.new(0.5, anchorY)
		pulse.captionAt = UDim2.new(UDim.new(0, x), y)
		subtitleCard.Position = pulse.captionAt :: UDim2
		subtitleCard.Size = UDim2.fromOffset(math.floor(width), 0)
	end

	-- The noise meter must stay readable at every window size, so the caption is laid out around it
	local bl = if hudGui then hudGui:FindFirstChild("BottomLeftHud") else nil
	local meter = if bl then bl:FindFirstChild("NoisePanel") else nil
	local meterShown = hudGui ~= nil and hudGui.Enabled and not isSpec and not isCutscene
		and (currentHudMode == "Gameplay" or currentHudMode == "Descending")
	local meterRight, meterTop = 0, math.huge
	if meterShown and meter and meter:IsA("GuiObject") then
		meterRight = (meter.AbsolutePosition.X + meter.AbsoluteSize.X - origin.X) / scale + 14
		meterTop = ((bl :: GuiObject).AbsolutePosition.Y - origin.Y) / scale
	end
	pulse.meterRight = meterRight
	local width = math.clamp(screenW * 0.44, 280, 540)

	if isTouch and meterShown and not isHidden then
		-- Phone play: top centre, in the gap between the meter and the objective, clear of both thumbs
		local objPanel = (hudGui :: ScreenGui):FindFirstChild("ObjectivePanel")
		local right = screenW - 14
		if objPanel and objPanel:IsA("GuiObject") and objPanel.Visible then
			right = (objPanel.AbsolutePosition.X - origin.X) / scale - 10
		end
		local gap = right - meterRight
		if gap >= 200 then
			place(0, meterRight + gap / 2, UDim.new(0, 56), math.min(gap, 440))
			return
		end
	end

	local lift = if isCutscene then (if isTouch then 68 else 76)
		elseif isHidden or isSpec then (if isTouch then 164 else 172)
		else 110
	local free = screenW - 2 * meterRight
	if meterShown and not isTouch and width > free then
		if free >= 320 then
			width = free
		else -- no room beside the meter: sit above it
			local screenH = subtitleGui.AbsoluteSize.Y / scale
			lift = math.max(lift, screenH - meterTop + 10)
			width = math.min(math.max(width, 320), screenW - 24)
		end
	end
	place(1, screenW / 2, UDim.new(1, -lift), width)
end

local function ensureSubtitleUi()
	local pg = localPlayer:WaitForChild("PlayerGui")
	local existing = pg:FindFirstChild("RZ_SubtitleGui")
	if existing and existing:IsA("ScreenGui") then
		existing:Destroy()
	end

	local sg = Instance.new("ScreenGui")
	sg.Name = "RZ_SubtitleGui"
	sg.DisplayOrder = 45
	sg.IgnoreGuiInset = false
	sg.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	sg.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	sg.ResetOnSpawn = false
	sg.Enabled = true
	sg.Parent = pg
	subtitleGui = sg

	local card = Instance.new("Frame")
	card.Name = "SubtitleCard"
	card.AnchorPoint = Vector2.new(0.5, 1)
	card.Position = UDim2.new(0.5, 0, 1, -110)
	card.Size = UDim2.new(0.44, 0, 0, 0)
	card.AutomaticSize = Enum.AutomaticSize.Y
	card.Active = false
	card.Interactable = false
	card.Visible = false
	card.ZIndex = 46
	card.Parent = sg
	-- Backing only, no outline: captions sit over the scene and must not look like another panel.
	card.BackgroundColor3 = P.Bg
	card.BackgroundTransparency = SUBTITLE_BG
	card.BorderSizePixel = 0
	local cardCorner = Instance.new("UICorner")
	cardCorner.CornerRadius = UDim.new(0, 2)
	cardCorner.Parent = card
	subtitleCard = card

	local sizeCon = Instance.new("UISizeConstraint")
	sizeCon.Name = "SubtitleSizeConstraint"
	sizeCon.MinSize = Vector2.new(280, 44)
	sizeCon.MaxSize = Vector2.new(540, 136)
	sizeCon.Parent = card

	local content = Instance.new("Frame")
	content.Name = "Content"
	content.Position = UDim2.fromOffset(0, 0)
	content.Size = UDim2.new(1, 0, 0, 0)
	content.AutomaticSize = Enum.AutomaticSize.Y
	content.BackgroundTransparency = 1
	content.Active = false
	content.Interactable = false
	content.ZIndex = 47
	content.Parent = card

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 14)
	pad.PaddingRight = UDim.new(0, 14)
	pad.PaddingTop = UDim.new(0, 8)
	pad.PaddingBottom = UDim.new(0, 9)
	pad.Parent = content

	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Vertical
	list.HorizontalAlignment = Enum.HorizontalAlignment.Left
	list.Padding = UDim.new(0, 3)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = content

	local spk = Instance.new("TextLabel")
	spk.Name = "SpeakerTag"
	spk.Size = UDim2.new(1, 0, 0, 16)
	spk.BackgroundTransparency = 1
	spk.Text = "OPERATOR:"
	UiTheme.ApplyMono(spk, 12, P.Signal)
	spk.TextXAlignment = Enum.TextXAlignment.Left
	spk.TextTruncate = Enum.TextTruncate.AtEnd
	spk.LayoutOrder = 1
	spk.Active = false
	spk.Interactable = false
	spk.ZIndex = 48
	spk.Parent = content
	subtitleSpeaker = spk

	local body = Instance.new("TextLabel")
	body.Name = "CaptionText"
	body.Size = UDim2.new(1, 0, 0, 0)
	body.AutomaticSize = Enum.AutomaticSize.Y
	body.BackgroundTransparency = 1
	body.Text = ""
	UiTheme.ApplyBody(body, 15, P.Bone)
	body.TextWrapped = true
	body.TextTruncate = Enum.TextTruncate.AtEnd
	body.TextXAlignment = Enum.TextXAlignment.Left
	body.LayoutOrder = 2
	body.Active = false
	body.Interactable = false
	body.ZIndex = 48
	body.Parent = content
	local bodyCon = Instance.new("UITextSizeConstraint")
	bodyCon.MinTextSize = 14
	bodyCon.MaxTextSize = 18
	bodyCon.Parent = body
	subtitleBody = body

	updateSubtitlePosition()
	-- The lift ride holds the card at a place of its own, on the meter and the tool keys. Its Position stays; the
	-- anchor and width change so the card fits between the two.
	card:GetPropertyChangedSignal("Position"):Connect(function()
		if card.Position == pulse.captionAt or pulse.meterRight <= 0 then return end
		local scaleObj = sg:FindFirstChild("RZ_DeviceScale")
		local scale = if scaleObj and scaleObj:IsA("UIScale") then math.max(scaleObj.Scale, 0.01) else 1
		local screenW = sg.AbsoluteSize.X / scale
		local x = card.Position.X.Scale * screenW + card.Position.X.Offset
		local w = math.max(card.Size.X.Scale * screenW + card.Size.X.Offset, 1)
		if x < screenW / 2 and hotbarFrame then
			local keysLeft = (hotbarFrame.AbsolutePosition.X - sg.AbsolutePosition.X) / scale
			w = math.min(w, math.max(keysLeft - 10 - pulse.meterRight, 240)) -- under 240 the text gets too tall
			card.Size = UDim2.fromOffset(math.floor(w), 0)
		end
		card.AnchorPoint = Vector2.new(math.min(0.5, (x - pulse.meterRight) / w), card.AnchorPoint.Y)
	end)
	-- Window resizes and device scale changes move the meter; the caption follows once both have settled
	sg:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
		task.delay(0.05, updateSubtitlePosition)
	end)
end

local function clearToastQueue()
	table.clear(toastQueue)
	activeToast = nil
	toastToken += 1
	if subtitleCard then
		subtitleCard.Visible = false
	end
end

pumpToastQueue = function()
	if activeToast ~= nil then return end
	if #toastQueue == 0 then return end
	if computeModalBlocking() then return end

	if not (subtitleCard and subtitleSpeaker and subtitleBody) then
		ensureSubtitleUi()
	end
	if not (subtitleCard and subtitleSpeaker and subtitleBody) then return end

	local entry = table.remove(toastQueue, 1) :: ToastEntry
	activeToast = entry
	toastToken += 1
	local tok = toastToken

	if entry.onStart then
		entry.onStart()
	end

	updateSubtitlePosition()
	local reduced = isReducedMotion()

	local speakerColor = if entry.tone == "danger"
		then P.DangerText
		elseif entry.tone == "info" then P.Signal
		else P.Muted

	subtitleSpeaker.Text = entry.speaker
	subtitleSpeaker.TextColor3 = speakerColor

	subtitleCard.Visible = not computeModalBlocking()
	if reduced then
		subtitleCard.BackgroundTransparency = SUBTITLE_BG
		subtitleSpeaker.TextTransparency = 0
		subtitleBody.TextTransparency = 0
	else
		subtitleCard.BackgroundTransparency = 1
		subtitleSpeaker.TextTransparency = 1
		subtitleBody.TextTransparency = 1

		local fadeInTi = TweenInfo.new(0.16, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		TweenService:Create(subtitleCard, fadeInTi, { BackgroundTransparency = SUBTITLE_BG }):Play()
		TweenService:Create(subtitleSpeaker, fadeInTi, { TextTransparency = 0 }):Play()
		TweenService:Create(subtitleBody, fadeInTi, { TextTransparency = 0 }):Play()
	end

	if entry.typewriter and not reduced then
		subtitleBody.Text = ""
		task.spawn(function()
			local len = #entry.body
			local step = 2
			for i = 1, len, step do
				if toastToken ~= tok or not subtitleBody then return end
				subtitleBody.Text = string.sub(entry.body, 1, math.min(len, i + step - 1))
				task.wait(0.022)
			end
			if toastToken == tok and subtitleBody then
				subtitleBody.Text = entry.body
			end
		end)
	else
		subtitleBody.Text = entry.body
	end

	task.delay(entry.duration, function()
		if toastToken ~= tok or not subtitleCard then return end
		if isReducedMotion() then
			subtitleCard.Visible = false
			activeToast = nil
			pumpToastQueue()
			return
		end
		local fadeOutTi = TweenInfo.new(0.22, Enum.EasingStyle.Sine, Enum.EasingDirection.In)
		TweenService:Create(subtitleCard, fadeOutTi, { BackgroundTransparency = 1 }):Play()
		if subtitleSpeaker then
			TweenService:Create(subtitleSpeaker, fadeOutTi, { TextTransparency = 1 }):Play()
		end
		if subtitleBody then
			TweenService:Create(subtitleBody, fadeOutTi, { TextTransparency = 1 }):Play()
		end
		task.delay(0.24, function()
			if toastToken ~= tok or not subtitleCard then return end
			subtitleCard.Visible = false
			activeToast = nil
			pumpToastQueue()
		end)
	end)
end

local function enqueueToast(entry: ToastEntry, preempt: boolean?)
	-- Deduplicate identical active or queued message
	if activeToast and activeToast.body == entry.body then
		return
	end
	for _, queued in ipairs(toastQueue) do
		if queued.body == entry.body then
			return
		end
	end
	if preempt then
		-- Preempt only for cutscenes or urgent overrides, still strictly one visible at a time
		activeToast = nil
		toastToken += 1
		table.insert(toastQueue, 1, entry)
	else
		-- Cap queue depth so stale tips never pile up behind live alerts
		while #toastQueue >= 3 do
			table.remove(toastQueue, 1)
		end
		table.insert(toastQueue, entry)
	end
	pumpToastQueue()
end

function HudController.ShowRadioCaption(text: string, duration: number?, silent: boolean?)
	local dur = duration or 6.0
	local speaker, body, tone = parseSpeakerAndBody(text, nil)
	local isCutscene = (currentHudMode == "Cutscene") or (localPlayer:GetAttribute("InCutscene") == true)
	enqueueToast({
		speaker = speaker,
		body = body,
		tone = tone,
		duration = dur,
		typewriter = true,
		onStart = if not silent
			then function()
				AudioController.DuckAmbience(dur, 0.55)
				AudioController.PlayOneShot("RadioStatic", 1.0, 0.50)
			end
			else nil,
	}, isCutscene)
end

function HudController.ShowTypewriterCaption(title: string, transcript: string, holdAfterSec: number?)
	local dur = holdAfterSec or 9.0
	enqueueToast({
		speaker = string.upper(sanitizeUiText(title)) .. ":",
		body = sanitizeUiText(transcript),
		tone = "info",
		duration = dur,
		typewriter = true,
		onStart = function()
			AudioController.PlayOneShot("StaticBurst", 1.0, 0.55)
			AudioController.DuckAmbience(8.5, 0.48)
		end,
	}, false)
end

function HudController.ShowActCard(title: string, subtitle: string, holdSec: number?)
	if not fxGui then return end
	-- Don't cover reveal / sight cutscenes: wait until the cutscene chain has ended
	if localPlayer:GetAttribute("InCutscene") == true then
		task.spawn(function()
			local waited, clearFor = 0, 0
			while waited < 30 and clearFor < 0.6 do
				task.wait(0.2)
				waited += 0.2
				if localPlayer:GetAttribute("InCutscene") == true then
					clearFor = 0
				else
					clearFor += 0.2
				end
			end
			HudController.ShowActCard(title, subtitle, holdSec)
		end)
		return
	end
	local card = fxGui:FindFirstChild("ActTitleCard") :: Frame?
	if not card then return end
	local tLbl = card:FindFirstChild("ActTitle") :: TextLabel?
	local sLbl = card:FindFirstChild("ActSubtitle") :: TextLabel?
	if tLbl then
		tLbl.Text = sanitizeUiText(title)
		UiTheme.ApplyTitle(tLbl, 40, P.Bone)
	end
	if sLbl then
		sLbl.Text = sanitizeUiText(subtitle)
		UiTheme.ApplyBody(sLbl, 18, P.Muted)
	end

	-- On a phone the instruments fill the upper half and the tool keys the foot, so the title takes the free band
	-- between them. Full height across the middle, it ran under the meter and the objective.
	if currentInputMode == "Touch" then
		card.AnchorPoint = Vector2.new(0.5, 0.5)
		card.Position = UDim2.fromScale(0.5, 0.645)
		card.Size = UDim2.new(1, 0, 0, 88)
		for _, spec in ipairs({ { tLbl or false, 8, 40, 30 }, { sLbl or false, 50, 26, 16 } } :: { { any } }) do
			local lbl = spec[1]
			if lbl then
				lbl.AnchorPoint = Vector2.new(0.5, 0)
				lbl.Position = UDim2.new(0.5, 0, 0, spec[2])
				lbl.Size = UDim2.new(0.8, 0, 0, spec[3])
				lbl.TextSize = spec[4]
			end
		end
	end

	card.BackgroundColor3 = P.Bg
	card.Visible = true
	card.BackgroundTransparency = 1
	TweenService:Create(card, TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
		BackgroundTransparency = 0.25,
	}):Play()

	task.delay(holdSec or 3.0, function()
		local tw = TweenService:Create(card, TweenInfo.new(0.6, Enum.EasingStyle.Sine, Enum.EasingDirection.In), {
			BackgroundTransparency = 1,
		})
		tw:Play()
		tw.Completed:Connect(function()
			task.wait() -- a scare hides this card while a frame is drawn, and tweens complete in that window
			if card.BackgroundTransparency >= 0.98 then
				card.Visible = false
			end
		end)
	end)
end

-- === Spectator Camera & Controls (legacy panel retired; SpectateController owns active UI) ===
local function getAliveTeammates(): { Player }
	local alive: { Player } = {}
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= localPlayer and p:GetAttribute("Alive") == true then
			table.insert(alive, p)
		end
	end
	return alive
end

local function applySpectatorTarget(delta: number)
	if localPlayer:GetAttribute("Spectating") ~= true then return end
	local cam = workspace.CurrentCamera
	local alive = getAliveTeammates()

	local specPanel = if hudGui then hudGui:FindFirstChild("SpectatorPanel") else nil
	local targetLbl = if specPanel then specPanel:FindFirstChild("TargetLabel") :: TextLabel? else nil

	if #alive == 0 then
		currentSpectateTarget = nil
		if targetLbl then
			targetLbl.Text = "NO ALIVE TEAMMATES REMAINING"
		end
		if cam then
			cam.CameraType = Enum.CameraType.Custom
		end
		return
	end

	spectateIndex = ((spectateIndex - 1 + delta) % #alive) + 1
	local target = alive[spectateIndex]
	currentSpectateTarget = target

	if targetLbl then
		targetLbl.Text = string.format("SPECTATING: %s (%d/%d)", target.DisplayName, spectateIndex, #alive)
	end

	if cam and target.Character then
		local hum = target.Character:FindFirstChildOfClass("Humanoid")
		if hum then
			cam.CameraType = Enum.CameraType.Custom
			cam.CameraSubject = hum
		end
	end
end

local function restoreLocalCameraSubject()
	currentSpectateTarget = nil
	local cam = workspace.CurrentCamera
	local char = localPlayer.Character
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	if cam and hum then
		cam.CameraSubject = hum
	end
end

local function updateHideAndSpectatorUI()
	if not hudGui then return end
	local isHidden = localPlayer:GetAttribute("Hidden") == true
	local isSpec = localPlayer:GetAttribute("Spectating") == true

	local exitBtn = hudGui:FindFirstChild("Btn_ExitHide") :: TextButton?
	if exitBtn then
		exitBtn.Visible = isHidden and not isSpec
	end

	-- Personal alive-only HUD elements hide while downed/spectating so they never overlap DownPanel or SpectateBar
	local showPersonal = (currentHudMode == "Descending" or currentHudMode == "Gameplay") and not isSpec
	local hb = hotbarFrame or hudGui:FindFirstChild("Hotbar")
	if hb and hb:IsA("GuiObject") then
		hb.Visible = showPersonal
	end
	local bl = hudGui:FindFirstChild("BottomLeftHud")
	if bl and bl:IsA("GuiObject") then
		bl.Visible = showPersonal
	end

	local oldBanner = hudGui:FindFirstChild("SpectatorBanner") :: TextLabel?
	if oldBanner then
		oldBanner.Visible = false
	end

	-- Legacy SpectatorPanel retired: SpectateController owns the downed/spectator UI + camera
	local specPanel = hudGui:FindFirstChild("SpectatorPanel") :: Frame?
	if specPanel then
		specPanel.Visible = false
	end

	if not isSpec then
		restoreLocalCameraSubject()
	end
	refreshConditionalHudVisibility()
	updateSubtitlePosition()
end

local function setStaminaVisualTransparency(alpha: number, tweenSec: number)
	local reduced = isReducedMotion()
	local targetBgTrans = if alpha >= 1 then 1 else 0
	if staminaTrackFrame then
		if tweenSec > 0 and not reduced then
			UiTheme.Tween(staminaTrackFrame, { BackgroundTransparency = targetBgTrans }, tweenSec)
		else
			staminaTrackFrame.BackgroundTransparency = targetBgTrans
		end
		local trkStroke = staminaTrackFrame:FindFirstChild("RZ_ThemeStroke") or staminaTrackFrame:FindFirstChildOfClass("UIStroke")
		if trkStroke and trkStroke:IsA("UIStroke") then
			if tweenSec > 0 and not reduced then
				UiTheme.Tween(trkStroke, { Transparency = alpha }, tweenSec)
			else
				trkStroke.Transparency = alpha
			end
		end
	end
	if staminaFillFrame then
		if tweenSec > 0 and not reduced then
			UiTheme.Tween(staminaFillFrame, { BackgroundTransparency = alpha }, tweenSec)
		else
			staminaFillFrame.BackgroundTransparency = alpha
		end
	end
	if staminaTitleLabel then
		if tweenSec > 0 and not reduced then
			UiTheme.Tween(staminaTitleLabel, { TextTransparency = alpha }, tweenSec)
		else
			staminaTitleLabel.TextTransparency = alpha
		end
	end
	if staminaValueLabel then
		if tweenSec > 0 and not reduced then
			UiTheme.Tween(staminaValueLabel, { TextTransparency = alpha }, tweenSec)
		else
			staminaValueLabel.TextTransparency = alpha
		end
	end
end

local function resetStaminaVisibility()
	staminaHideToken += 1
	staminaVisible = false
	staminaHideScheduled = false
	if staminaHostFrame then
		staminaHostFrame.Visible = false
	end
	setStaminaVisualTransparency(0, 0)
end

function HudController.SetMode(mode: "Menu" | "Lobby" | "Descending" | "Gameplay" | "Cutscene" | "Ending")
	local isMatchServer = workspace:GetAttribute("RZ_ServerRole") == "Match"
	local showLobby = (mode == "Lobby") and not isMatchServer
	if lobbyGui then lobbyGui.Enabled = showLobby end
	if descentLiftsPanel then descentLiftsPanel.Visible = showLobby and (localPlayer:GetAttribute("InMatch") ~= true) end
	if hudGui then
		currentHudMode = mode
		hudGui.Enabled = (mode == "Descending" or mode == "Gameplay")
		local isGameplay = (mode == "Gameplay")
		local objPanel = hudGui:FindFirstChild("ObjectivePanel") :: Frame?
		if objPanel then objPanel.Visible = isGameplay end
		local separateTimer = hudGui:FindFirstChild("ActTimerPanel")
		if separateTimer and separateTimer:IsA("GuiObject") then
			separateTimer.Visible = false
		end
		local hints = hudGui:FindFirstChild("ControlHints") :: GuiObject?
		if hints then hints.Visible = false end

		if isGameplay and not firstMatchControlsStarted then
			-- Show controls hint panel ONLY for the first 20s of the player's first match in the session
			firstMatchControlsStarted = true
			firstMatchControlsUntil = os.clock() + 20.0
			-- Show tiny [H] keycap hint in the objective line once (stays 8s past auto-collapse)
			controlsKeyHintUntil = os.clock() + 28.0
			task.delay(20.05, refreshConditionalHudVisibility)
			task.delay(28.05, function()
				controlsKeyHintDismissed = true
				refreshConditionalHudVisibility()
			end)
		end

		if livesPanel then
			local st = tostring(Shared:GetAttribute("MatchState") or "Lobby")
			local inAct = (st == "Act1" or st == "Act2" or st == "Act3")
			livesPanel.Visible = (isGameplay and inAct)
		end
		if isGameplay and actTimerStartedAt == 0 then
			actTimerStartedAt = os.clock()
		end
	end
	if endGui then endGui.Enabled = (mode == "Ending") end

	if mode == "Lobby" or mode == "Menu" or mode == "Ending" then
		lastShownAct = 0
		actTimerStartedAt = 0
		act3EscapeTimer = 0
		currentActNum = 1
		act2StepState = "read"
		act2StepStation = ""
		lastObjectiveTextKey = ""
		lastObjectiveHintKey = ""
		objectiveHintActive = false
		objectiveHintToken += 1
		controlsKeyHeld = false
		resetStaminaVisibility()
		HudController.ClearRoutingCode(false)
		restoreLocalCameraSubject()
		if mode ~= "Menu" then
			clearToastQueue()
		end
		if lifeBanner then lifeBanner.Visible = false end
		if lifePulseFrame then lifePulseFrame.Visible = false end
		if fxGui then
			local v = fxGui:FindFirstChild("ChaseVignette") :: Frame?
			if v then v.BackgroundTransparency = 1 end
		end
	end
	refreshConditionalHudVisibility()
	updateHideAndSpectatorUI()
end

function HudController.UpdateStamina(norm: number)
	if not hudGui then return end
	local clamped = math.clamp(norm, 0, 1)
	local low = clamped < 0.25
	local fillCol = if low then P.DangerText else P.Bone
	local textCol = if low then P.DangerText else P.Signal

	if staminaFillFrame then
		staminaFillFrame.Size = UDim2.fromScale(clamped, 1)
		staminaFillFrame.BackgroundColor3 = fillCol
	else
		local bl = hudGui:FindFirstChild("BottomLeftHud")
		local bg = if bl then bl:FindFirstChild("StaminaBarBg") else nil
		local fill = if bg then bg:FindFirstChild("StaminaBarFill") :: Frame? else nil
		if fill then
			fill.Size = UDim2.fromScale(clamped, 1)
			fill.BackgroundColor3 = fillCol
		end
	end
	if staminaValueLabel then
		staminaValueLabel.Text = string.format("%d%%", math.floor(clamped * 100 + 0.5))
		staminaValueLabel.TextColor3 = textCol
	end

	-- Conditional stamina meter: visible only while < 100%, fades out 1.5s after it refills
	if staminaHostFrame then
		if clamped < 0.995 then
			staminaHideToken += 1
			staminaHideScheduled = false
			if not staminaVisible or not staminaHostFrame.Visible then
				staminaVisible = true
				staminaHostFrame.Visible = true
				setStaminaVisualTransparency(0, 0.12)
			end
		elseif staminaVisible and not staminaHideScheduled then
			staminaHideScheduled = true
			staminaHideToken += 1
			local tok = staminaHideToken
			task.delay(1.5, function()
				if staminaHideToken ~= tok then return end
				if isReducedMotion() then
					staminaVisible = false
					staminaHideScheduled = false
					if staminaHostFrame then staminaHostFrame.Visible = false end
					setStaminaVisualTransparency(0, 0)
				else
					setStaminaVisualTransparency(1, 0.25)
					task.delay(0.26, function()
						if staminaHideToken ~= tok then return end
						staminaVisible = false
						staminaHideScheduled = false
						if staminaHostFrame then staminaHostFrame.Visible = false end
						setStaminaVisualTransparency(0, 0)
					end)
				end
			end)
		end
	end
end

local function getEquippedFlashlightIcon(): string
	local eq = tostring(localPlayer:GetAttribute("EquippedFlashlight") or "")
	if eq == "FL_Vintage" then
		return UiTheme.Icons.flashlightVintage
	elseif eq == "FL_Military" then
		return UiTheme.Icons.flashlightMilitary
	elseif eq == "FL_EchoTouched" then
		return UiTheme.Icons.flashlightEcho
	end
	return UiTheme.Icons.flashlight
end

function HudController.UpdateFlashlight(isOn: boolean, battery: number)
	if not hudGui then return end
	local hb = hotbarFrame or hudGui:FindFirstChild("Hotbar")
	if not hb then
		local bl = hudGui:FindFirstChild("BottomLeftHud")
		hb = if bl then bl:FindFirstChild("Hotbar") else nil
	end
	local slot = if hb then hb:FindFirstChild("Slot_Flashlight") else nil
	local ic = if slot then slot:FindFirstChild("Icon") :: ImageLabel? else nil
	local low = battery < Config.FlashlightFlickerThreshold
	if slotFlashlightSetSelected then
		slotFlashlightSetSelected(isOn)
	end
	local lit = math.clamp(math.ceil(battery / 100 * BATTERY_CELLS), 0, BATTERY_CELLS)
	for i, cell in ipairs(batteryCells) do
		cell.BackgroundColor3 = if i > lit then P.Bg else P.Bone
		cell.BackgroundTransparency = if i > lit then 0.35 elseif isOn or low then 0 else 0.35
	end
	if ic then
		ic.Image = getEquippedFlashlightIcon()
		ic.ImageColor3 = if low then P.Bone elseif isOn then P.Signal else P.Bone:Lerp(P.Muted, 0.4)
		ic.ImageTransparency = 0
	end
	-- Switched on: word, icon and edge all light up. LOW replaces the word and turns the key red, on or off.
	if slot then keyAlarm(slot, low) end
	local state = if slot then slot:FindFirstChild("PowerState") else nil
	if state and state:IsA("TextLabel") then
		state.Text = if low then "LOW" elseif isOn then "ON" else "OFF"
		state.TextColor3 = if isOn and not low then P.Signal else P.Bone
	end
	local rim = if slot then slot:FindFirstChild("RZ_ThemeStroke") else nil
	if rim and rim:IsA("UIStroke") then
		keyEdge(rim, if not isOn then nil elseif low then P.DangerText else P.Signal)
	end
end

local lureCooldownActive = false

local function refreshLureStockUi()
	if lureCooldownActive or not hudGui then return end
	local hb = hotbarFrame or hudGui:FindFirstChild("Hotbar")
	if not hb then
		local bl = hudGui:FindFirstChild("BottomLeftHud")
		hb = if bl then bl:FindFirstChild("Hotbar") else nil
	end
	local slot = if hb then hb:FindFirstChild("Slot_Lure") else nil
	local st = if slot then slot:FindFirstChild("Status") :: TextLabel? else nil
	local ic = if slot then slot:FindFirstChild("Icon") :: ImageLabel? else nil
	local stock = tonumber(localPlayer:GetAttribute("LureStock")) or 0
	if st then
		if stock > 0 then
			st.Text = string.format("x%d", stock)
			st.TextColor3 = P.Signal
		else
			st.Text = "x0"
			st.TextColor3 = P.Bone
		end
	end
	if ic then
		ic.ImageColor3 = if stock > 0 then P.Bone else P.Muted
		ic.ImageTransparency = if stock > 0 then 0 else 0.55
	end
	if slotLureSetSelected then
		slotLureSetSelected(false)
	end
end

local function refreshKeyItemSlotUi()
	if not (slotKeyIcon and slotKeyStatus and slotKey) then return end
	local carryingKey = localPlayer:GetAttribute("CarryingOverrideKey") == true
	local carryingFuse = tostring(localPlayer:GetAttribute("CarryingFuse") or "") ~= ""
	slotKey.Visible = carryingKey or carryingFuse
	if carryingKey then
		slotKeyIcon.Image = UiTheme.Icons.keycard
		slotKeyIcon.ImageColor3 = P.Signal
		slotKeyIcon.Visible = true
		slotKeyStatus.Text = "KEY"
		slotKeyStatus.TextColor3 = P.Signal
		if slotKeySetSelected then slotKeySetSelected(true) end
	elseif carryingFuse then
		slotKeyIcon.Image = UiTheme.Icons.keycard
		slotKeyIcon.ImageColor3 = P.Signal
		slotKeyIcon.Visible = true
		slotKeyStatus.Text = "FUSE"
		slotKeyStatus.TextColor3 = P.Signal
		if slotKeySetSelected then slotKeySetSelected(true) end
	else
		slotKeyIcon.Visible = false
		slotKeyStatus.Text = ""
		if slotKeySetSelected then slotKeySetSelected(false) end
	end
end

function HudController.UpdateLureCooldown(seconds: number)
	if not hudGui then return end
	local hb = hotbarFrame or hudGui:FindFirstChild("Hotbar")
	if not hb then
		local bl = hudGui:FindFirstChild("BottomLeftHud")
		hb = if bl then bl:FindFirstChild("Hotbar") else nil
	end
	local slot = if hb then hb:FindFirstChild("Slot_Lure") else nil
	local st = if slot then slot:FindFirstChild("Status") :: TextLabel? else nil
	local ic = if slot then slot:FindFirstChild("Icon") :: ImageLabel? else nil
	if not st then return end
	lureCooldownActive = true
	if slot and slot:IsA("GuiObject") and not isReducedMotion() then
		UiTheme.Pop(slot, 1.06, 0.14)
	end
	task.spawn(function()
		for s = math.ceil(seconds), 1, -1 do
			if not st then break end
			st.Text = string.format("%ds", s)
			st.TextColor3 = P.Bone
			if ic then
				ic.ImageColor3 = P.Muted
				ic.ImageTransparency = 0.55
			end
			task.wait(1)
		end
		lureCooldownActive = false
		refreshLureStockUi()
	end)
end

-- === Player Lives (Hearts) HUD & Life-Lost Animation ===

local function isHardcoreMode(): boolean
	return tostring(Shared:GetAttribute("Difficulty") or "Standard") == "Hardcore"
end

-- One heartbeat on the trace: x in units from the start of the beat, height from -1 (up) to 1 (down)
pulse.beat = { { 5, -0.26 }, { 9, 0 }, { 12, 0.2 }, { 16, -0.9 }, { 20, 0.72 }, { 24, 0 } }
pulse.width = 96
-- Danger brings the beats closer together and moves the strip faster. With Reduce Flashing on the strip
-- stands still, and the spacing and colour alone say the same thing.
pulse.levels = { [0] = { gap = 80, speed = 40 }, [1] = { gap = 52, speed = 70 }, [2] = { gap = 32, speed = 104 } }

local function drawPulse()
	local strip, edge, trace = pulse.strip, pulse.edge, pulse.trace
	if not (strip and edge and trace) then return end
	local gap = pulse.levels[pulse.level].gap
	local beats = math.ceil(pulse.width / gap) + 1
	local width = beats * gap
	strip.Size = UDim2.new(0, width, 1, 0)
	local pts = { Path2DControlPoint.new(UDim2.fromScale(0, 0.5)) }
	if not pulse.flat then
		for b = 0, beats - 1 do
			for _, p in ipairs(pulse.beat) do
				table.insert(pts, Path2DControlPoint.new(UDim2.fromScale((b * gap + p[1]) / width, 0.5 + p[2] * 0.44)))
			end
		end
	end
	table.insert(pts, Path2DControlPoint.new(UDim2.fromScale(1, 0.5)))
	edge:SetControlPoints(pts)
	trace:SetControlPoints(pts)
	trace.Color3 = if pulse.flat or pulse.level == 2 then P.DangerText else P.Bone
	trace.Thickness = if pulse.level == 2 then 3 else 2 -- heavier as well as red, for players who cannot see the red
end

-- The curve is only redrawn when the level changes; in between the finished strip slides.
local function stepPulse(dt: number)
	if not (livesPanel and livesPanel.Visible and pulse.strip) then return end
	local level = math.clamp(tonumber(localPlayer:GetAttribute("RZ_DangerLevel")) or 0, 0, 2)
	local flat = os.clock() < pulse.flatUntil
	if level ~= pulse.level or flat ~= pulse.flat then
		pulse.level, pulse.flat = level, flat
		drawPulse()
	end
	local spec = pulse.levels[level]
	pulse.offset = if isReducedMotion() then 0 else (pulse.offset + spec.speed * dt) % spec.gap
	pulse.strip.Position = UDim2.fromOffset(-pulse.offset, 0)
end

local HEART_PX = 26

local function setHeart(ref: HeartSlotRef, alive: boolean, color: Color3)
	ref.icon.Size = UDim2.fromOffset(HEART_PX, HEART_PX)
	ref.icon.Image = if alive then UiTheme.Icons.heartFull else UiTheme.Icons.heartEmpty
	ref.icon.ImageColor3 = if alive then color else P.Muted
	ref.icon.ImageTransparency = if alive then 0 else 0.25
	ref.strike.Visible = not alive
end

local function buildHeartSlot(parent: Instance, idx: number): HeartSlotRef
	local slot = Instance.new("Frame")
	slot.Name = "Heart_" .. tostring(idx)
	slot.Size = UDim2.fromOffset(HEART_PX, 28)
	slot.BackgroundTransparency = 1
	slot.LayoutOrder = idx
	slot.ZIndex = 5
	slot.Parent = parent
	local icon = Instance.new("ImageLabel")
	icon.Name = "Heart"
	icon.AnchorPoint = Vector2.new(0.5, 0.5)
	icon.Position = UDim2.fromScale(0.5, 0.5)
	icon.BackgroundTransparency = 1
	icon.ScaleType = Enum.ScaleType.Fit
	icon.ZIndex = 5
	icon.Parent = slot
	local strike = Instance.new("Frame")
	strike.Name = "Strike"
	strike.AnchorPoint = Vector2.new(0.5, 0.5)
	strike.Position = UDim2.fromScale(0.5, 0.5)
	strike.Size = UDim2.fromOffset(28, 3)
	strike.Rotation = -45
	strike.BackgroundColor3 = P.DangerText
	strike.BorderSizePixel = 0
	strike.ZIndex = 6
	strike.Parent = slot
	local ref = { slot = slot, icon = icon, strike = strike, animating = false }
	setHeart(ref, true, P.Bone)
	return ref
end

local function rebuildHeartSlots(maxLives: number)
	if not heartsRow then return end
	local clampedMax = math.clamp(math.floor(maxLives), 1, 6)
	if builtMaxLives == clampedMax and #heartSlots == clampedMax then
		return
	end
	builtMaxLives = clampedMax
	for _, ref in ipairs(heartSlots) do
		if ref.slot and ref.slot.Parent then
			ref.slot:Destroy()
		end
	end
	table.clear(heartSlots)

	for i = 1, clampedMax do
		table.insert(heartSlots, buildHeartSlot(heartsRow, i))
	end
end

local function refreshLivesPanelStyle()
	if not livesPanel then return end
	local hc = isHardcoreMode()
	local invuln = localPlayer:GetAttribute("Invulnerable") == true
	local st = tostring(Shared:GetAttribute("MatchState") or "Lobby")
	local inAct = (st == "Act1" or st == "Act2" or st == "Act3")
	livesPanel.Visible = (currentHudMode == "Gameplay" and inAct)

	local defaultMax = if hc then Config.LivesHardcore else Config.LivesStandard
	local maxLives = tonumber(localPlayer:GetAttribute("MaxLives")) or defaultMax
	local curLives = tonumber(localPlayer:GetAttribute("Lives"))
	if curLives == nil then curLives = maxLives end
	curLives = math.clamp(math.floor(curLives), 0, maxLives)

	local color = if curLives <= 1 then P.DangerText else P.Bone
	if livesCountLabel then
		local word = if hc then "  HARDCORE" elseif curLives <= 0 then "  SIGNAL LOST" elseif curLives == 1 then "  LAST LIFE" else ""
		livesCountLabel.Text = string.format("%d/%d%s", curLives, maxLives, word)
		livesCountLabel.TextColor3 = color
	end
	if pulse.shield then pulse.shield.Visible = invuln end
	for idx, ref in ipairs(heartSlots) do
		if not ref.animating then setHeart(ref, idx <= curLives, color) end
	end
end

local function syncHeartsToAttributes()
	local hc = isHardcoreMode()
	local defaultMax = if hc then Config.LivesHardcore else Config.LivesStandard
	rebuildHeartSlots(tonumber(localPlayer:GetAttribute("MaxLives")) or defaultMax)
	refreshLivesPanelStyle()
end

local function ensureLivesUi()
	if hudGui then
		local existingPanel = hudGui:FindFirstChild("LivesPanel")
		if existingPanel then existingPanel:Destroy() end

		-- Top-left: one heart per life, the count, the heartbeat trace, and the shield tag when it is up
		local panel = Instance.new("Frame")
		panel.Name = "LivesPanel"
		panel.Position = UDim2.fromOffset(18, 10) -- same left edge as the meter
		panel.Size = UDim2.fromOffset(0, 40)
		panel.AutomaticSize = Enum.AutomaticSize.X
		panel.BackgroundTransparency = 1
		panel.Visible = false
		panel.ZIndex = 4
		panel.Parent = hudGui
		livesPanel = panel
		-- The monitor is one steel case: hearts and count on the plate, the trace behind its own dark window
		local case = Instance.new("Frame")
		case.Name = "Case"
		case.Size = UDim2.fromOffset(0, 40)
		case.AutomaticSize = Enum.AutomaticSize.X
		case.ZIndex = 4
		case.Parent = panel
		panel = Instance.new("Frame")
		panel.Name = "Readings"
		panel.Size = UDim2.new(0, 0, 1, 0)
		panel.AutomaticSize = Enum.AutomaticSize.X
		panel.BackgroundTransparency = 1
		panel.ZIndex = 4
		panel.Parent = case
		steelPlate(case, 4)
		local panelPad = Instance.new("UIPadding")
		panelPad.PaddingLeft = UDim.new(0, 10)
		panelPad.PaddingRight = UDim.new(0, 8)
		panelPad.Parent = panel

		local hList = Instance.new("UIListLayout")
		hList.FillDirection = Enum.FillDirection.Horizontal
		hList.VerticalAlignment = Enum.VerticalAlignment.Center
		hList.Padding = UDim.new(0, 10)
		hList.SortOrder = Enum.SortOrder.LayoutOrder
		hList.Parent = panel

		local row = Instance.new("Frame")
		row.Name = "HeartsRow"
		row.LayoutOrder = 1
		row.Size = UDim2.fromOffset(0, 28)
		row.AutomaticSize = Enum.AutomaticSize.X
		row.BackgroundTransparency = 1
		row.ZIndex = 5
		row.Parent = panel
		heartsRow = row

		local layout = Instance.new("UIListLayout")
		layout.FillDirection = Enum.FillDirection.Horizontal
		layout.Padding = UDim.new(0, 5)
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.Parent = row

		local countLbl = Instance.new("TextLabel")
		countLbl.Name = "CountLabel"
		countLbl.LayoutOrder = 2
		countLbl.Size = UDim2.fromOffset(0, 22)
		countLbl.AutomaticSize = Enum.AutomaticSize.X
		countLbl.BackgroundTransparency = 1
		countLbl.Text = ""
		UiTheme.ApplyMono(countLbl, 18, P.Bone)
		outlineText(countLbl)
		countLbl.ZIndex = 6
		countLbl.Parent = panel
		livesCountLabel = countLbl

		local window = Instance.new("Frame")
		window.Name = "Heartbeat"
		window.LayoutOrder = 3
		window.Size = UDim2.fromOffset(pulse.width, 28)
		window.BackgroundColor3 = P.Bg
		window.BorderSizePixel = 0
		window.ClipsDescendants = true
		for i = 1, 3 do -- printed scale behind the trace
			local mark = Instance.new("Frame")
			mark.Name = "Scale_" .. i
			mark.Position = UDim2.new(i / 4, 0, 0, 0)
			mark.Size = UDim2.new(0, 1, 1, 0)
			mark.BackgroundColor3 = P.Stroke
			mark.BorderSizePixel = 0
			mark.ZIndex = 5
			mark.Parent = window
		end
		window.ZIndex = 5
		window.Parent = panel
		local strip = Instance.new("Frame")
		strip.Name = "Strip"
		strip.BackgroundTransparency = 1
		strip.ZIndex = 5
		strip.Parent = window
		local function line(name: string, thickness: number, color: Color3, z: number): Path2D
			local p = Instance.new("Path2D")
			p.Name = name
			p.Thickness = thickness
			p.Color3 = color
			p.ZIndex = z
			p.Parent = strip
			return p
		end
		pulse.strip, pulse.level = strip, -1
		pulse.edge = line("Edge", 5, P.Bg, 5)
		pulse.trace = line("Trace", 2, P.Bone, 6)
		if pulse.conn then pulse.conn:Disconnect() end
		pulse.conn = RunService.RenderStepped:Connect(stepPulse)

		-- A plate of its own in the accent colour, so protection never recolours the lives
		local shield = Instance.new("Frame")
		shield.Name = "ShieldTag"
		shield.LayoutOrder = 4
		shield.Size = UDim2.fromOffset(0, 24)
		shield.AutomaticSize = Enum.AutomaticSize.X
		shield.BackgroundColor3 = P.Bg
		shield.BackgroundTransparency = 0
		shield.BorderSizePixel = 0
		shield.Visible = false
		shield.ZIndex = 5
		shield.Parent = panel
		local shieldLbl = Instance.new("TextLabel")
		shieldLbl.Name = "Label"
		shieldLbl.Size = UDim2.new(0, 0, 1, 0)
		shieldLbl.AutomaticSize = Enum.AutomaticSize.X
		shieldLbl.BackgroundTransparency = 1
		shieldLbl.Text = "SHIELD ON"
		UiTheme.ApplyMono(shieldLbl, 14, P.Signal)
		shieldLbl.ZIndex = 6
		shieldLbl.Parent = shield
		local shieldPad = Instance.new("UIPadding")
		shieldPad.PaddingLeft = UDim.new(0, 8)
		shieldPad.PaddingRight = UDim.new(0, 8)
		shieldPad.Parent = shield
		local shieldEdge = Instance.new("UIStroke")
		shieldEdge.Color = P.Signal
		shieldEdge.Transparency = 0.45
		shieldEdge.Thickness = 1
		shieldEdge.Parent = shield
		pulse.shield = shield

		-- Life-lost alert banner (shown briefly after losing a life)
		local existingBanner = hudGui:FindFirstChild("LifeLostBanner")
		if existingBanner then existingBanner:Destroy() end

		local banner = Instance.new("Frame")
		banner.Name = "LifeLostBanner"
		banner.AnchorPoint = Vector2.new(0.5, 0.5)
		banner.Position = UDim2.fromScale(0.5, 0.30)
		banner.Size = UDim2.new(0, 0, 0, 0)
		banner.AutomaticSize = Enum.AutomaticSize.XY
		banner.BorderSizePixel = 0
		banner.Visible = false
		banner.ZIndex = 20
		banner.Parent = hudGui
		UiTheme.ApplyPanel(banner, {
			cornerRadius = 2,
			strokeColor = P.Danger,
			strokeThickness = 1,
			strokeTransparency = 0,
			bg = P.Panel,
			transparency = 0.08,
		})
		lifeBanner = banner

		local bScale = Instance.new("UIScale")
		bScale.Name = "BannerScale"
		bScale.Scale = 1
		bScale.Parent = banner
		lifeBannerScale = bScale

		local bContent = Instance.new("Frame")
		bContent.Name = "Content"
		bContent.Size = UDim2.fromOffset(0, 0)
		bContent.AutomaticSize = Enum.AutomaticSize.XY
		bContent.BackgroundTransparency = 1
		bContent.ZIndex = 21
		bContent.Parent = banner

		local bPad = Instance.new("UIPadding")
		bPad.PaddingLeft = UDim.new(0, 24)
		bPad.PaddingRight = UDim.new(0, 24)
		bPad.PaddingTop = UDim.new(0, 12)
		bPad.PaddingBottom = UDim.new(0, 12)
		bPad.Parent = bContent

		local bLayout = Instance.new("UIListLayout")
		bLayout.FillDirection = Enum.FillDirection.Vertical
		bLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		bLayout.Padding = UDim.new(0, 4)
		bLayout.SortOrder = Enum.SortOrder.LayoutOrder
		bLayout.Parent = bContent

		local bTitle = Instance.new("TextLabel")
		bTitle.Name = "Title"
		bTitle.Size = UDim2.new(0, 0, 0, 0)
		bTitle.AutomaticSize = Enum.AutomaticSize.XY
		bTitle.BackgroundTransparency = 1
		bTitle.Text = "SIGNAL INTEGRITY: 2 LEFT"
		UiTheme.ApplyTitle(bTitle, 28, P.DangerText)
		bTitle.LayoutOrder = 1
		bTitle.ZIndex = 22
		bTitle.Parent = bContent
		lifeBannerTitle = bTitle

		local bSub = Instance.new("TextLabel")
		bSub.Name = "Subtitle"
		bSub.Size = UDim2.new(0, 0, 0, 0)
		bSub.AutomaticSize = Enum.AutomaticSize.XY
		bSub.BackgroundTransparency = 1
		bSub.Text = "Recalibrating at safe checkpoint."
		UiTheme.ApplyBody(bSub, 14, P.Bone)
		bSub.LayoutOrder = 2
		bSub.ZIndex = 22
		bSub.Parent = bContent
		lifeBannerSub = bSub
	end

	if fxGui then
		local existingPulse = fxGui:FindFirstChild("LifeLostPulse")
		if existingPulse then existingPulse:Destroy() end
		table.clear(lifePulseEdges)

		local pulse = Instance.new("Frame")
		pulse.Name = "LifeLostPulse"
		pulse.Size = UDim2.fromScale(1, 1)
		pulse.BackgroundTransparency = 1
		pulse.Active = false
		pulse.Interactable = false
		pulse.Visible = false
		pulse.ZIndex = 12
		pulse.Parent = fxGui
		lifePulseFrame = pulse

		local edgeSpecs = {
			{ name = "EdgeTop", pos = UDim2.fromScale(0, 0), size = UDim2.fromScale(1, 0.24), rot = 90 },
			{ name = "EdgeBottom", pos = UDim2.fromScale(0, 0.76), size = UDim2.fromScale(1, 0.24), rot = 270 },
			{ name = "EdgeLeft", pos = UDim2.fromScale(0, 0), size = UDim2.fromScale(0.18, 1), rot = 0 },
			{ name = "EdgeRight", pos = UDim2.fromScale(0.82, 0), size = UDim2.fromScale(0.18, 1), rot = 180 },
		}
		for _, spec in ipairs(edgeSpecs) do
			local f = Instance.new("Frame")
			f.Name = spec.name
			f.Position = spec.pos
			f.Size = spec.size
			f.BorderSizePixel = 0
			f.BackgroundColor3 = P.Danger
			f.BackgroundTransparency = 1
			f.Active = false
			f.Interactable = false
			f.ZIndex = 12
			f.Parent = pulse

			-- Fullscreen edge-vignette alpha feathering for life-lost impact only (never used on panels)
			local grad = Instance.new("UIGradient")
			grad.Rotation = spec.rot
			grad.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.0),
				NumberSequenceKeypoint.new(0.45, 0.55),
				NumberSequenceKeypoint.new(1, 1.0),
			})
			grad.Parent = f
			table.insert(lifePulseEdges, f)
		end
	end
end

local function playLifeLostPulse()
	if isReducedMotion() or not lifePulseFrame then return end
	lifePulseToken += 1
	local tok = lifePulseToken
	lifePulseFrame.Visible = true
	for _, edge in ipairs(lifePulseEdges) do
		edge.BackgroundTransparency = 1
		TweenService:Create(edge, TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundTransparency = 0.24,
		}):Play()
	end
	task.delay(0.32, function()
		if lifePulseToken ~= tok then return end
		for _, edge in ipairs(lifePulseEdges) do
			TweenService:Create(edge, TweenInfo.new(0.65, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {
				BackgroundTransparency = 1,
			}):Play()
		end
		task.delay(0.68, function()
			if lifePulseToken == tok and lifePulseFrame then
				lifePulseFrame.Visible = false
			end
		end)
	end)
end

local function showLifeLostBanner(livesLeft: number)
	if not (lifeBanner and lifeBannerTitle and lifeBannerSub) then return end
	lifeBannerToken += 1
	local tok = lifeBannerToken
	local reduced = isReducedMotion()

	if livesLeft <= 0 then
		lifeBannerTitle.Text = "SIGNAL LOST"
		lifeBannerSub.Text = "All lives depleted."
	elseif livesLeft == 1 then
		lifeBannerTitle.Text = "LAST LIFE"
		lifeBannerSub.Text = "Signal critical. Final attempt."
	else
		lifeBannerTitle.Text = string.format("SIGNAL INTEGRITY: %d LEFT", livesLeft)
		lifeBannerSub.Text = "Recalibrating at safe checkpoint."
	end

	lifeBanner.Visible = true
	lifeBanner.BackgroundTransparency = 1
	lifeBannerTitle.TextTransparency = 1
	lifeBannerSub.TextTransparency = 1

	TweenService:Create(lifeBanner, TweenInfo.new(0.18, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
		BackgroundTransparency = 0.08,
	}):Play()
	TweenService:Create(lifeBannerTitle, TweenInfo.new(0.18, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
		TextTransparency = 0,
	}):Play()
	TweenService:Create(lifeBannerSub, TweenInfo.new(0.18, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
		TextTransparency = 0,
	}):Play()

	if lifeBannerScale then
		lifeBannerScale.Scale = 1
	end
	if not reduced then
		UiTheme.PlayGlitch(lifeBanner, 0.22)
	end

	local holdSec = if livesLeft <= 0 then 1.25 else 2.2
	task.delay(holdSec, function()
		if lifeBannerToken ~= tok or not lifeBanner then return end
		TweenService:Create(lifeBanner, TweenInfo.new(0.40, Enum.EasingStyle.Sine, Enum.EasingDirection.In), {
			BackgroundTransparency = 1,
		}):Play()
		if lifeBannerTitle then
			TweenService:Create(lifeBannerTitle, TweenInfo.new(0.40, Enum.EasingStyle.Sine, Enum.EasingDirection.In), {
				TextTransparency = 1,
			}):Play()
		end
		if lifeBannerSub then
			TweenService:Create(lifeBannerSub, TweenInfo.new(0.40, Enum.EasingStyle.Sine, Enum.EasingDirection.In), {
				TextTransparency = 1,
			}):Play()
		end
		task.delay(0.42, function()
			if lifeBannerToken == tok and lifeBanner then
				lifeBanner.Visible = false
			end
		end)
	end)
end

local function animateHeartLost(lostIdx: number)
	local ref = heartSlots[lostIdx]
	if not ref then return end
	ref.animating = true
	pulse.flatUntil = os.clock() + 1.6
	if isReducedMotion() then
		ref.animating = false
		syncHeartsToAttributes()
		return
	end
	-- The trace is flat for a moment while the heart gives three weakening beats, then it is struck out
	task.spawn(function()
		local t0 = os.clock()
		while true do
			local t = (os.clock() - t0) / 1.1
			if t >= 1 or not ref.slot.Parent then break end
			local px = HEART_PX * (1 + 0.3 * (1 - t) * math.abs(math.cos(t * math.pi * 3)))
			ref.icon.Size = UDim2.fromOffset(px, px)
			ref.icon.ImageColor3 = P.DangerText
			RunService.RenderStepped:Wait()
		end
		ref.animating = false
		syncHeartsToAttributes()
	end)
end

local function handleLifeLostEvent(payload: any)
	if typeof(payload) ~= "table" then return end
	local maxLives = math.max(1, math.floor(tonumber(payload.maxLives) or tonumber(localPlayer:GetAttribute("MaxLives")) or Config.LivesStandard))
	local livesLeft = math.clamp(math.floor(tonumber(payload.lives) or 0), 0, maxLives)

	rebuildHeartSlots(maxLives)
	refreshLivesPanelStyle()

	-- Hold the lost heart visibly intact during the EchoCapture jumpscare + blackout veil (~1.45s),
	-- then play the crack/split, red edge pulse, heartbeat, and banner in unobstructed view.
	local lostIdx = livesLeft + 1
	local lostRef = if lostIdx >= 1 and lostIdx <= #heartSlots then heartSlots[lostIdx] else nil
	if lostRef then
		lostRef.animating = true
	end

	task.delay(1.45, function()
		if currentHudMode ~= "Gameplay" then
			if lostRef then lostRef.animating = false end
			syncHeartsToAttributes()
			return
		end

		AudioController.PlayOneShot("Heartbeat", if livesLeft <= 1 then 1.15 else 0.94, 0.90)
		AudioController.PlayKey("HeavyThudOutside", if livesLeft <= 0 then 0.78 else 0.94, 0.72)

		playLifeLostPulse()
		showLifeLostBanner(livesLeft)

		if lostRef then
			animateHeartLost(lostIdx)
		else
			syncHeartsToAttributes()
		end
	end)
end

-- === Objective Step Hints (8s auto-collapse) & Routing Code Chips ===

local function showObjectiveStepHint(hintText: string, accentSignal: boolean?)
	if not objectiveHintLabel then return end
	local clean = sanitizeUiText(hintText)
	if clean == "" then
		objectiveHintActive = false
		objectiveHintLabel.Visible = false
		return
	end
	objectiveHintLabel.Text = clean
	objectiveHintLabel.TextColor3 = if accentSignal then P.Signal else P.Bone
	objectiveHintActive = true
	objectiveHintToken += 1
	local tok = objectiveHintToken
	refreshConditionalHudVisibility()

	task.delay(8.0, function()
		if objectiveHintToken ~= tok then return end
		objectiveHintActive = false
		refreshConditionalHudVisibility()
	end)
end

local function computeObjectiveStepHint(actNum: number, exitUnlocked: boolean, payload: any?): string
	if actNum == 1 then
		if tostring(localPlayer:GetAttribute("CarryingFuse") or "") ~= "" then
			return "Carrying Fuse Cell: follow [T] Tuner to an offline Dampener."
		end
		return "Find 3 Fuse Cells for offline Dampeners and calibrate all 3 bands on 5 Dampeners."
	elseif actNum == 2 then
		if localPlayer:GetAttribute("CarryingOverrideKey") == true then
			return "Carrying Override Key: insert it into Archive Console B inside the Archive Room."
		end
		if act2StepState == "enter" then
			if act2StepStation ~= "" then
				return string.format("Step 2: Enter verified code and pass Mimic Handshake at Console B (%s).", act2StepStation)
			end
			return "Step 2: Enter verified code and pass Mimic Handshake at Console B."
		elseif act2StepState == "door" then
			return "Step 3: Relay routed. Proceed to the next Panel A or grab the Override Key in Records Annex."
		else
			return "Step 1: Filter Mimic spoof at Panel A (Flooded Storage, Specimen Wing, or NW Workshop)."
		end
	elseif actNum == 3 then
		if exitUnlocked then
			return "Follow [T] Tuner east to the open Airlock and step inside to evacuate."
		elseif typeof(payload) == "table" and payload.corePurgeReady == true then
			return "Final step: activate the Central Core Console for Zero-Point Purge."
		elseif typeof(payload) == "table" and (tonumber(payload.subBreakersDone) or 0) < (tonumber(payload.subBreakersTotal) or 2) then
			return "Step 1: Reset 2 Breakers in West Substation and inspect the 4 Sequence Clue Terminals."
		else
			return "Step 2: Prime all 4 Phase Consoles in clue order (3 locks each), then purge the Core."
		end
	end
	return "Follow [T] Tuner Ping toward the active objective. Keep noise low."
end

local function updateAct3SequenceStrip(orderKnown: { string }?)
	if not (routingCodePanel and routingCodeHeader and routingCodeChipsRow) then return end
	if not orderKnown or #orderKnown == 0 then
		routingCodePanel.Visible = false
		return
	end
	routingCodeHeader.Text = "PHASE SEQUENCE"
	for _, c in ipairs(routingCodeChipsRow:GetChildren()) do
		if c:IsA("GuiObject") then c:Destroy() end
	end
	for i, label in ipairs(orderKnown) do
		local known = (label ~= "???")
		local chipText = if known then string.format("%d:%s", i, label) else "--"
		local state: UiTheme.ChipState = if known then "done" else "empty"
		local chip = UiTheme.MakeChip(routingCodeChipsRow, chipText, state)
		chip.Name = "Seq_" .. tostring(i)
		chip.LayoutOrder = i
		chip.ZIndex = 6
		local cpad = chip:FindFirstChildOfClass("UIPadding")
		if cpad then
			cpad.PaddingLeft, cpad.PaddingRight = UDim.new(0, 6), UDim.new(0, 6)
		end
		local lbl = chip:FindFirstChild("Label") :: TextLabel?
		if lbl then lbl.ZIndex = 7 end
	end
	routingCodePanel.Visible = (currentHudMode == "Gameplay")
end

function HudController.SetObjectiveStepHint(hintText: string)
	local clean = sanitizeUiText(hintText)
	if clean ~= lastObjectiveHintKey then
		lastObjectiveHintKey = clean
		showObjectiveStepHint(clean, false)
	end
end

function HudController.SetRoutingCode(stationId: string, pattern: { string })
	act2StepState = "enter"
	act2StepStation = stationId
	local nextHint = computeObjectiveStepHint(2, false)
	lastObjectiveHintKey = nextHint
	showObjectiveStepHint(nextHint, false)
	if not (routingCodePanel and routingCodeHeader and routingCodeChipsRow) then return end

	routingCodeHeader.Text = string.format("ROUTING CODE (%s)", string.upper(stationId))
	for _, c in ipairs(routingCodeChipsRow:GetChildren()) do
		if c:IsA("GuiObject") then c:Destroy() end
	end

	for i, tone in ipairs(pattern) do
		local chip = UiTheme.MakeChip(routingCodeChipsRow, tone, "done")
		chip.Name = "Chip_" .. tostring(i)
		chip.LayoutOrder = i
		chip.ZIndex = 6
		local cpad = chip:FindFirstChildOfClass("UIPadding")
		if cpad then
			cpad.PaddingLeft, cpad.PaddingRight = UDim.new(0, 6), UDim.new(0, 6)
		end
		local toneCol = Config.RouteToneColors[tone]
		if toneCol then
			chip.BackgroundColor3 = P.Panel
			chip.BackgroundTransparency = 0.12
			local st = chip:FindFirstChild("RZ_ThemeStroke") :: UIStroke? or chip:FindFirstChildOfClass("UIStroke")
			if st then
				st.Color = toneCol
				st.Thickness = 1
			end
			local lbl = chip:FindFirstChild("Label") :: TextLabel?
			if lbl then
				lbl.TextColor3 = toneCol
				lbl.ZIndex = 7
			end
		end
	end
	routingCodePanel.Visible = (currentHudMode == "Gameplay")
end

function HudController.ClearRoutingCode(markDoorOpened: boolean?)
	if routingCodePanel then
		routingCodePanel.Visible = false
	end
	if markDoorOpened then
		act2StepState = "door"
		act2StepStation = ""
		local nextHint = computeObjectiveStepHint(2, false)
		lastObjectiveHintKey = nextHint
		showObjectiveStepHint(nextHint, false)
	else
		act2StepState = "read"
		act2StepStation = ""
	end
end

-- === Folded ACT + Timer Readout ("ACT I  04:12") ===

local function formatRomanAct(actNum: number): string
	if actNum == 2 then
		return "ACT II"
	elseif actNum == 3 then
		return "ACT III"
	end
	return "ACT I"
end

-- The red escape clock reads through a dark window cut in the plate: red on the plate itself is under 4.5:1
function pulse.clockWindow(open: boolean)
	local lbl = actTimerInlineLabel
	if not lbl then return end
	local pad = lbl:FindFirstChildOfClass("UIPadding")
	if not pad then
		pad = Instance.new("UIPadding")
		pad.Parent = lbl
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 3)
		corner.Parent = lbl
	end
	local side = UDim.new(0, if open then 7 else 0)
	pad.PaddingLeft, pad.PaddingRight = side, side
	lbl.BackgroundColor3 = P.Bg
	lbl.BackgroundTransparency = if open then 0 else 1
	lbl.TextSize = if open then 16 else 14
	lbl.TextStrokeTransparency = if open then 1 else 0.3
end

local function updateActTimerDisplay()
	if not actTimerInlineLabel then return end
	local actStr = formatRomanAct(currentActNum)
	if currentActNum == 3 and act3EscapeTimer > 0 then
		local mins = math.floor(act3EscapeTimer / 60)
		local secs = math.floor(act3EscapeTimer % 60)
		actTimerInlineLabel.Text = string.format("%s  %02d:%02d", actStr, mins, secs)
		actTimerInlineLabel.TextColor3 = P.DangerText
		pulse.clockWindow(true)
	else
		local elapsed = if actTimerStartedAt > 0 then math.max(0, math.floor(os.clock() - actTimerStartedAt)) else 0
		local mins = math.floor(elapsed / 60)
		local secs = elapsed % 60
		actTimerInlineLabel.Text = string.format("%s  %02d:%02d", actStr, mins, secs)
		actTimerInlineLabel.TextColor3 = P.Bone
		pulse.clockWindow(false)
	end
end

-- Server text is "Calibrate 5 Dampeners (2/5) | Fuses (1/3)". The task is set large, its count becomes
-- one lamp per unit, and the second task gets a row of its own below.
local function renderObjective(objT: TextLabel, raw: string)
	local parts = string.split(raw, " | ")
	local main = parts[1] or ""
	local task_, done, total = string.match(main, "^(.-)%s*%((%d+)/(%d+)%)%s*$")
	objT.Text = task_ or main

	local side = table.concat(parts, "  ", 2)
	local sideTask, sideDone, sideTotal = string.match(side, "^(.-)%s*%((%d+)/(%d+)%)%s*$")
	if objSideLabel then
		objSideLabel.Text = string.upper(sideTask or side)
	end

	-- One object per unit and the number after it: pilot lamps for the main task, glass fuses for the second,
	-- so the two rows can never be read as one count. Lit or fitted units are filled, not only coloured.
	local function box(parent: Instance, size: UDim2, pos: UDim2, color: Color3, z: number, round: boolean): Frame
		local f = Instance.new("Frame")
		f.Size, f.Position = size, pos
		f.BackgroundColor3 = color
		f.BorderSizePixel = 0
		f.ZIndex = z
		if round then
			local c = Instance.new("UICorner")
			c.CornerRadius = UDim.new(1, 0)
			c.Parent = f
		end
		f.Parent = parent
		return f
	end
	local function fillRow(row: Frame?, doneText: string?, totalText: string?, asFuse: boolean)
		if not row then return end
		for _, ch in ipairs(row:GetChildren()) do
			if ch.Name == "Lamp" then ch:Destroy() end
		end
		local lit, count = tonumber(doneText) or 0, tonumber(totalText) or 0
		local edge = if currentInputMode == "Touch" then 3 else 2 -- 2 units can round to no pixel on a phone
		for i = 1, math.min(count, 8) do
			local on = i <= lit
			local full = UDim2.fromScale(1, 1)
			local inset = UDim2.new(1, -2 * edge, 1, -2 * edge)
			local lamp: Frame
			-- Empty is an outline as bright as the lamps' rings round a black hole, end caps too: nothing in it is solid. Only a fitted part
			-- has a lit body and bright metal.
			if asFuse then
				local dim = P.Muted
				lamp = box(row, UDim2.fromOffset(18, 30), UDim2.new(), P.Bg, 6, false)
				lamp.BackgroundTransparency = 1
				local glass = box(lamp, UDim2.new(1, -2, 1, -8), UDim2.fromOffset(1, 4), if on then P.Signal else dim, 6, false)
				if on then
					box(glass, UDim2.new(0, 2, 1, 0), UDim2.new(0.5, -1, 0, 0), P.Bg, 7, false) -- the wire inside
				else
					box(glass, UDim2.new(1, -2 * edge, 1, 0), UDim2.fromOffset(edge, 0), P.Bg, 7, false)
				end
				for _, y in ipairs({ 0, 1 }) do
					local cap = box(lamp, UDim2.new(1, 0, 0, 9), UDim2.new(0, 0, y, -9 * y), if on then P.Bone else dim, 8, false)
					if not on then box(cap, inset, UDim2.fromOffset(edge, edge), P.Bg, 9, false) end
				end
			else
				lamp = box(row, UDim2.fromOffset(22, 22), UDim2.new(), if on then P.Signal else P.Muted, 6, true)
				if on then
					box(lamp, UDim2.fromScale(0.28, 0.28), UDim2.fromScale(0.22, 0.18), P.Bone, 8, true)
				else
					box(lamp, inset, UDim2.fromOffset(edge, edge), P.Bg, 7, true)
				end
			end
			lamp.Name = "Lamp"
			lamp.LayoutOrder = i
		end
		local num = row:FindFirstChild("Count")
		if num and num:IsA("TextLabel") then
			num.Text = if count > 0 then string.format("%d/%d", lit, count) else ""
		end
	end
	fillRow(objCountRow, done, total, false)
	fillRow(objSideRow, sideDone, sideTotal, true)
	if objCountRow then objCountRow.Visible = total ~= nil end
	if objSideRow then objSideRow.Visible = side ~= "" end
	-- A second task with no count is a sentence: it gets the full row and wraps. With a count it is one word.
	if objSideLabel then
		local sentence = sideTotal == nil
		objSideLabel.TextWrapped = sentence
		objSideLabel.TextXAlignment = Enum.TextXAlignment.Right
		objSideLabel.AutomaticSize = if sentence then Enum.AutomaticSize.Y else Enum.AutomaticSize.X
		objSideLabel.Size = if sentence then UDim2.new(1, 0, 0, 20) else UDim2.fromOffset(0, 20)
	end
	if pulse.fitObjective then pulse.fitObjective() end
end

-- === Flat Terminal Touch Buttons ===

local function styleCasTouchButton(actionName: string, iconId: string, labelText: string, pos: UDim2): boolean
	local ok, btn = pcall(function()
		return ContextActionService:GetButton(actionName)
	end)
	if not (ok and btn and btn:IsA("ImageButton")) then
		return false
	end
	btn.Image = ""
	btn.ImageTransparency = 1
	btn.Size = UDim2.fromOffset(60, 64)
	btn.Position = pos
	if btn:FindFirstChild("RZ_CasCap") then return true end

	local defaultTitle = btn:FindFirstChild("ActionTitle")
	if defaultTitle and defaultTitle:IsA("TextLabel") then
		defaultTitle.Visible = false
	end
	raisedKey(btn, "RZ_CasCap")
	local well = Instance.new("UIStroke")
	well.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	keyEdge(well)
	well.Parent = btn

	local icon = Instance.new("ImageLabel")
	icon.Name = "RZ_CasIcon"
	icon.BackgroundTransparency = 1
	icon.AnchorPoint = Vector2.new(0.5, 0)
	icon.Position = UDim2.new(0.5, 0, 0, 6)
	icon.Size = UDim2.fromOffset(28, 28)
	icon.ScaleType = Enum.ScaleType.Fit
	icon.Image = iconId
	icon.ImageColor3 = P.Bone
	icon.ZIndex = btn.ZIndex + 2
	icon.Parent = btn
	local name = Instance.new("TextLabel")
	name.Name = "RZ_CasLabel"
	name.BackgroundTransparency = 1
	name.Position = UDim2.new(0, 0, 1, -21)
	name.Size = UDim2.new(1, 0, 0, 16)
	name.Text = labelText
	name.ZIndex = btn.ZIndex + 2
	UiTheme.ApplyMono(name, 14, P.Bone)
	name.Parent = btn
	return true
end

local function syncCasTouchButtons()
	if currentInputMode ~= "Touch" then return end
	local crouchStyled = styleCasTouchButton("RZ_Crouch", UiTheme.Icons.crouch, "CROUCH", UDim2.new(1, -152, 1, -74))
	styleCasTouchButton("RZ_Sprint", Config.Icons.Sprint, "SPRINT", UDim2.new(1, -220, 1, -74))
	-- Hide redundant CAS Flashlight/Lure buttons on Touch since the hotbar slots are >= 44px tap targets
	for _, redundant in ipairs({ "RZ_Flashlight", "RZ_NoiseLure" }) do
		pcall(function()
			local b = ContextActionService:GetButton(redundant)
			if b and b:IsA("GuiObject") then
				b.Visible = false
			end
		end)
	end
	if touchCrouchWrap then
		touchCrouchWrap.Visible = not crouchStyled
	end
end

-- === Hotbar Slot Styling: key letter and state on top, icon, then the name of the tool ===

local function upgradeExistingSlotInPlace(slot: TextButton, indexText: string, iconId: string, keyName: string?): ((boolean) -> (), TextLabel?)
	-- Restyles an existing static slot (e.g. Slot_Tuner) in place without destroying the slot or its
	-- Icon/Status children (keeping NoiseMeterController refs intact).
	slot.Text = ""
	slot.AutoButtonColor = false
	slot.Size = UDim2.fromOffset(76, 86)
	slot.BorderSizePixel = 0

	for _, legacyName in ipairs({ "Title", "KeyHint", "RZ_ThemeGrunge", "RZ_ThemeScratches", "RZ_ThemeGradient", "UIAspectRatioConstraint" }) do
		local old = slot:FindFirstChild(legacyName)
		if old then old:Destroy() end
	end
	for _, ch in ipairs(slot:GetChildren()) do
		if ch:IsA("UIGradient") then ch:Destroy() end
	end

	local corner = slot:FindFirstChild("RZ_ThemeCorner") :: UICorner? or slot:FindFirstChildOfClass("UICorner")
	if not corner then
		corner = Instance.new("UICorner")
		corner.Name = "RZ_ThemeCorner"
		corner.Parent = slot
	end
	raisedKey(slot, "RZ_KeyCap")

	local stroke = slot:FindFirstChild("RZ_ThemeStroke") :: UIStroke? or slot:FindFirstChildOfClass("UIStroke")
	if not stroke then
		stroke = Instance.new("UIStroke")
		stroke.Name = "RZ_ThemeStroke"
		stroke.Parent = slot
	end
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	keyEdge(stroke) -- NoiseMeterController lights the tuner's edge while it has news

	local badge = slot:FindFirstChild("IndexBadge") :: Frame?
	if not badge then
		badge = Instance.new("Frame")
		badge.Name = "IndexBadge"
		badge.Parent = slot
	end
	badge.Position = UDim2.fromOffset(3, 1)
	badge.Size = UDim2.fromOffset(24, 24)
	badge.BackgroundTransparency = 1
	badge.BorderSizePixel = 0
	badge.Active = false
	badge.Interactable = false
	badge.ZIndex = slot.ZIndex + 3
	local badgeStroke = badge:FindFirstChildOfClass("UIStroke")
	if badgeStroke then badgeStroke:Destroy() end

	local badgeLbl = badge:FindFirstChild("IndexLabel") :: TextLabel?
	if not badgeLbl then
		badgeLbl = Instance.new("TextLabel")
		badgeLbl.Name = "IndexLabel"
		badgeLbl.Parent = badge
	end
	badgeLbl.BackgroundTransparency = 1
	badgeLbl.Size = UDim2.fromScale(1, 1)
	badgeLbl.Text = indexText
	UiTheme.ApplyMono(badgeLbl, 19, P.Bone)
	outlineText(badgeLbl)
	badgeLbl.Active = false
	badgeLbl.Interactable = false
	badgeLbl.ZIndex = badge.ZIndex + 1

	local icon = slot:FindFirstChild("Icon") :: ImageLabel?
	if not icon then
		icon = Instance.new("ImageLabel")
		icon.Name = "Icon"
		icon.Parent = slot
	end
	icon.BackgroundTransparency = 1
	icon.AnchorPoint = Vector2.new(0.5, 0.5)
	icon.Position = UDim2.new(0.5, 0, 0, 37)
	icon.Size = UDim2.fromOffset(30, 30)
	icon.ScaleType = Enum.ScaleType.Fit
	icon.Image = iconId
	icon.ImageColor3 = P.Bone
	icon.Active = false
	icon.Interactable = false
	icon.ZIndex = slot.ZIndex + 2

	local status = slot:FindFirstChild("Status") :: TextLabel?
	if not status then
		status = Instance.new("TextLabel")
		status.Name = "Status"
		status.Parent = slot
	end
	status.BackgroundTransparency = 1
	status.AnchorPoint = Vector2.new(0.5, 1)
	status.Position = UDim2.new(0.5, 0, 1, -3)
	status.Size = UDim2.new(1, -4, 0, 19)
	UiTheme.ApplyMono(status, 17, P.Bone)
	outlineText(status)
	status.TextXAlignment = Enum.TextXAlignment.Center
	status.TextYAlignment = Enum.TextYAlignment.Center
	status.TextTruncate = Enum.TextTruncate.AtEnd
	status.Active = false
	status.Interactable = false
	status.ZIndex = slot.ZIndex + 3

	-- A tool whose Status is a reading gets it beside the key letter, and its name where the others have theirs
	if keyName then
		status.AnchorPoint = Vector2.new(1, 0)
		status.Position = UDim2.new(1, -5, 0, 2)
		status.Size = UDim2.fromOffset(42, 20)
		status.TextXAlignment = Enum.TextXAlignment.Right
		local old = slot:FindFirstChild("KeyName")
		if old then old:Destroy() end
		local nameLbl = Instance.new("TextLabel")
		nameLbl.Name = "KeyName"
		nameLbl.BackgroundTransparency = 1
		nameLbl.AnchorPoint = Vector2.new(0.5, 1)
		nameLbl.Position = UDim2.new(0.5, 0, 1, -3)
		nameLbl.Size = UDim2.new(1, -4, 0, 19)
		nameLbl.Text = keyName
		UiTheme.ApplyMono(nameLbl, 17, P.Bone)
		nameLbl.Active = false
		nameLbl.Interactable = false
		nameLbl.ZIndex = slot.ZIndex + 3
		nameLbl.Parent = slot
	end

	-- Kept hidden for NoiseMeterController compatibility; selected state uses full 1px Signal stroke
	local activeBar = slot:FindFirstChild("ActiveBar") :: Frame?
	if not activeBar then
		activeBar = Instance.new("Frame")
		activeBar.Name = "ActiveBar"
		activeBar.Parent = slot
	end
	activeBar.Visible = false

	UiTheme.ApplySelectionStyle(slot)

	-- In use: the key letter lights up. The icon colour is set by whoever owns that tool's state.
	local function setSelected(selected: boolean)
		badgeLbl.TextColor3 = if selected then P.Signal else P.Bone
	end

	return setSelected, badgeLbl
end

local function rebuildControlHintsForInput(mode: UiTheme.InputMode)
	if not hudGui then return end
	local hintsPanel = hudGui:FindFirstChild("ControlHintsPanel") :: Frame?
	if not hintsPanel then return end

	local isTouch = (mode == "Touch")
	if isTouch then
		refreshConditionalHudVisibility()
		-- GetButton waits until the button exists, which would hold up the rest of the touch layout
		task.spawn(syncCasTouchButtons)
		return
	end

	local content = hintsPanel:FindFirstChild("HintsContent") :: Frame?
	if not content then return end
	for _, ch in ipairs(content:GetChildren()) do
		if ch:IsA("GuiObject") then ch:Destroy() end
	end

	local entries: { { key: string, action: string, name: string } }
	if mode == "Gamepad" then
		entries = {
			{ key = "L3", action = "Sprint", name = "Hint_Sprint" },
			{ key = "B", action = "Crouch", name = "Hint_Crouch" },
			{ key = "X", action = "Tuner", name = "Hint_Tuner" },
			{ key = "Y", action = "Flashlight", name = "Hint_Flashlight" },
		}
	else
		entries = {
			{ key = UiTheme.GetKeyLabel(Enum.KeyCode.LeftShift), action = "Sprint", name = "Hint_Sprint" },
			{ key = UiTheme.GetKeyLabel(Enum.KeyCode.C), action = "Crouch", name = "Hint_Crouch" },
			{ key = UiTheme.GetKeyLabel(Enum.KeyCode.T), action = "Tuner", name = "Hint_Tuner" },
			{ key = UiTheme.GetKeyLabel(Enum.KeyCode.LeftAlt), action = "Free cursor", name = "Hint_FreeCursor" },
		}
	end

	for idx, entry in ipairs(entries) do
		local row = Instance.new("Frame")
		row.Name = entry.name
		row.LayoutOrder = idx
		row.Size = UDim2.new(1, 0, 0, 26)
		row.BackgroundTransparency = 1
		row.ZIndex = 13
		row.Parent = content

		local cap = UiTheme.MakeKeycap(row, entry.key)
		cap.AnchorPoint = Vector2.new(0, 0.5)
		cap.Position = UDim2.new(0, 0, 0.5, 0)
		cap.Size = UDim2.fromOffset(26, 24)
		cap.ZIndex = 14
		local capLbl = cap:FindFirstChild("Label") :: TextLabel?
		if capLbl then
			capLbl.TextSize = 12
			capLbl.ZIndex = 15
		end
		local capCon = cap:FindFirstChildOfClass("UISizeConstraint")
		if capCon then
			capCon.MinSize = Vector2.new(26, 24)
		end

		local actLbl = Instance.new("TextLabel")
		actLbl.Name = "ActionLabel"
		actLbl.Position = UDim2.new(0, 58, 0, 0)
		actLbl.Size = UDim2.new(1, -58, 1, 0)
		actLbl.BackgroundTransparency = 1
		actLbl.Text = entry.action
		UiTheme.ApplyBody(actLbl, 13, P.Bone)
		actLbl.TextXAlignment = Enum.TextXAlignment.Left
		actLbl.TextYAlignment = Enum.TextYAlignment.Center
		actLbl.TextTruncate = Enum.TextTruncate.AtEnd
		actLbl.ZIndex = 14
		actLbl.Parent = row
	end

	refreshConditionalHudVisibility()
end

-- === Phone HUD ===
-- On touch the noise meter moves up under the lives trace, which frees the bottom-left corner for the
-- thumbstick. Every touched property is saved first and restored on keyboard or gamepad.
local phoneDesign: { [Instance]: { [string]: any } } = setmetatable({}, { __mode = "k" }) :: any

local function phoneSet(obj: Instance?, props: { [string]: any }, on: boolean)
	if not obj then return end
	local saved = phoneDesign[obj]
	if not saved then
		saved = {}
		for k in pairs(props) do
			saved[k] = (obj :: any)[k]
		end
		phoneDesign[obj] = saved
	end
	for k, v in pairs(if on then props else saved) do
		(obj :: any)[k] = v
	end
end

applyPhoneHudLayout = function(isTouch: boolean)
	if not hudGui then return end

	local bl = hudGui:FindFirstChild("BottomLeftHud") :: Frame?
	if bl then
		local lives = hudGui:FindFirstChild("LivesPanel")
		phoneSet(lives, { Position = UDim2.fromOffset(10, 8), Size = UDim2.fromOffset(0, 32) }, isTouch)
		phoneSet(if lives then lives:FindFirstChild("Case") else nil, { Size = UDim2.fromOffset(0, 32) }, isTouch)
		-- 8 (LivesPanel top) + 32 (its height) + 11 gap
		phoneSet(bl, {
			AnchorPoint = Vector2.new(0, 0),
			Position = UDim2.new(0, 10, 0, 51),
		}, isTouch)
		-- The whole meter shrinks as one instrument; NoiseMeterController sets its readings larger to match
		local np = bl:FindFirstChild("NoisePanel")
		phoneSet(if np then np:FindFirstChild("PhoneScale") else nil, { Scale = 0.78 }, isTouch)
		phoneSet(bl:FindFirstChildOfClass("UIListLayout"), { Padding = UDim.new(0, 3) }, isTouch)
	end

	local obj = hudGui:FindFirstChild("ObjectivePanel") :: Frame?
	if obj then
		-- Narrower than on PC: the caption sits between this and the meter
		phoneSet(obj, { Position = UDim2.new(1, -10, 0, 8), Size = UDim2.new(0.3, 0, 0, 0) }, isTouch)
		phoneSet(obj:FindFirstChild("ObjectiveConstraint"), { MinSize = Vector2.new(230, 0) }, isTouch)
		-- The gui is drawn at about 0.72 on a phone, so these land at 19, 14 and 14 px
		phoneSet(obj:FindFirstChild("ObjectiveText", true), { TextSize = 26 }, isTouch)
		phoneSet(objectiveHintLabel, { TextSize = 19 }, isTouch)
		for _, row in ipairs({ objCountRow, objSideRow }) do
			phoneSet(row:FindFirstChild("Count"), { TextSize = 20 }, isTouch)
		end
		phoneSet(objSideLabel, { TextSize = 20 }, isTouch)
	end
end

local function applyInputModeLayout(mode: UiTheme.InputMode)
	currentInputMode = mode
	local isTouch = (mode == "Touch")

	rebuildControlHintsForInput(mode)
	updateSubtitlePosition()

	-- Hotbar slots: phones render this gui at >= 0.72 (UiScaleController touchFloor), so a
	-- slot stays above the 44 px tap target.
	if hotbarFrame then
		-- 82 x 88 units is 59 x 63 px on a phone, the size of SPRINT and CROUCH. Centred, except on the
		-- narrowest phones, where a fourth key would reach under SPRINT.
		local narrow = isTouch and hudGui ~= nil and hudGui.AbsoluteSize.X < 700
		hotbarFrame.Position = UDim2.new(if narrow then 0.46 else 0.5, 0, 1, if isTouch then -14 else -16)
		for _, ch in ipairs(hotbarFrame:GetChildren()) do
			if ch:IsA("TextButton") then
				ch.Size = if isTouch then UDim2.fromOffset(82, 88) else UDim2.fromOffset(76, 86)
				for _, name in ipairs({ "Status", "PowerState", "KeyName" }) do
					phoneSet(ch:FindFirstChild(name), { TextSize = 19 }, isTouch)
				end
			end
		end
	end
	if slotFlashlightBadgeLbl then
		slotFlashlightBadgeLbl.Text = if isTouch then "" elseif mode == "Gamepad" then "Y" else UiTheme.GetKeyLabel(Enum.KeyCode.F)
	end
	if slotTunerBadgeLbl then
		slotTunerBadgeLbl.Text = if isTouch then "" elseif mode == "Gamepad" then "X" else UiTheme.GetKeyLabel(Enum.KeyCode.T)
	end
	if slotLureBadgeLbl then
		slotLureBadgeLbl.Text = if isTouch then "" elseif mode == "Gamepad" then "G" else UiTheme.GetKeyLabel(Enum.KeyCode.G)
	end

	applyPhoneHudLayout(isTouch)
	refreshConditionalHudVisibility()
	refreshPromptUi()

	-- End card: on touch UiScaleController caps it below the top bar (RZ_FitSafeArea), which leaves the
	-- stats box too short for its 4 lines. Trimming the paper margin gives that height back.
	local endCard = if endGui then endGui:FindFirstChild("EndCard") else nil
	local endPad = if endCard then endCard:FindFirstChildOfClass("UIPadding") else nil
	if endPad then
		local v = UDim.new(0, if isTouch then 14 else 26)
		endPad.PaddingTop, endPad.PaddingBottom = v, v
	end

	-- Update Exit Locker button text
	if hudGui then
		local exitBtn = hudGui:FindFirstChild("Btn_ExitHide") :: TextButton?
		if exitBtn then
			if isTouch then
				exitBtn.Text = "EXIT LOCKER"
			elseif mode == "Gamepad" then
				exitBtn.Text = "EXIT LOCKER [X]"
			else
				exitBtn.Text = string.format("EXIT LOCKER [%s]", UiTheme.GetKeyLabel(Enum.KeyCode.E))
			end
		end
	end
end

local function ensureObjectiveHintAndControlsUi()
	if not hudGui then return end
	-- Respect Roblox CoreGui top bar on all devices
	hudGui.IgnoreGuiInset = false
	hudGui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	hudGui.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None

	-- Retire legacy top-left RadioCaptionBar & separate ActTimerPanel
	local oldCaption = hudGui:FindFirstChild("RadioCaptionBar")
	if oldCaption and oldCaption:IsA("GuiObject") then
		oldCaption.Visible = false
	end
	local oldTimer = hudGui:FindFirstChild("ActTimerPanel")
	if oldTimer and oldTimer:IsA("GuiObject") then
		oldTimer.Visible = false
	end
	local oldTip = hudGui:FindFirstChild("BlindEchoTipBanner")
	if oldTip and oldTip:IsA("GuiObject") then
		oldTip.Visible = false
	end

	-- ===== 1. Top-right objective: the same steel as the meter, as wide as the longest line =====
	local objPanel = hudGui:FindFirstChild("ObjectivePanel") :: Frame?
	if objPanel then
		objPanel.BackgroundTransparency = 1
		objPanel.AnchorPoint = Vector2.new(1, 0)
		objPanel.Position = UDim2.new(1, -18, 0, 10) -- same margin as the lives on the left
		objPanel.Size = UDim2.new(0.36, 0, 0, 0)
		objPanel.AutomaticSize = Enum.AutomaticSize.Y
		objPanel.ClipsDescendants = false
		objPanel.ZIndex = 4

		for _, legacyName in ipairs({ "GrungeBg", "RZ_ThemeScratches", "RZ_ThemeScanlines", "UIPadding", "ObjectiveIcon", "TapeIcon" }) do
			local old = objPanel:FindFirstChild(legacyName)
			if old then old:Destroy() end
		end
		local objPad = Instance.new("UIPadding")
		objPad.PaddingRight = UDim.new(0, 12)
		objPad.PaddingTop = UDim.new(0, 8)
		objPad.PaddingBottom = UDim.new(0, 8)
		objPad.Parent = objPanel

		local con = objPanel:FindFirstChild("ObjectiveConstraint") :: UISizeConstraint?
		if not con then
			con = Instance.new("UISizeConstraint")
			con.Name = "ObjectiveConstraint"
			con.Parent = objPanel
		end
		con.MinSize = Vector2.new(260, 0)
		con.MaxSize = Vector2.new(400, 400)

		for _, ch in ipairs(objPanel:GetChildren()) do
			if ch:IsA("UIStroke") then ch:Destroy() end
		end

		local actH = objPanel:FindFirstChild("ActHeader", true) :: TextLabel?
		if actH then
			actH.Visible = false
			actH.Parent = objPanel
		end

		local oldContent = objPanel:FindFirstChild("ObjContent")
		if oldContent then oldContent:Destroy() end

		local objContent = Instance.new("Frame")
		objContent.Name = "ObjContent"
		objContent.Size = UDim2.new(1, 0, 0, 0)
		objContent.AutomaticSize = Enum.AutomaticSize.Y
		objContent.BackgroundTransparency = 1
		objContent.ZIndex = 5
		objContent.Parent = objPanel

		local vList = Instance.new("UIListLayout")
		vList.FillDirection = Enum.FillDirection.Vertical
		vList.HorizontalAlignment = Enum.HorizontalAlignment.Right
		vList.Padding = UDim.new(0, 5)
		vList.SortOrder = Enum.SortOrder.LayoutOrder
		vList.Parent = objContent

		-- Reference row under the task: [H] keycap, act clock, tape count. Shown with the hint, then recedes.
		local topRight = Instance.new("Frame")
		topRight.Name = "TopRow"
		topRight.LayoutOrder = 4
		topRight.Size = UDim2.new(1, 0, 0, 20)
		topRight.BackgroundTransparency = 1
		topRight.ZIndex = 6
		topRight.Parent = objContent
		objDetailRow = topRight

		local trLayout = Instance.new("UIListLayout")
		trLayout.FillDirection = Enum.FillDirection.Horizontal
		trLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
		trLayout.VerticalAlignment = Enum.VerticalAlignment.Center
		trLayout.Padding = UDim.new(0, 14)
		trLayout.SortOrder = Enum.SortOrder.LayoutOrder
		trLayout.Parent = topRight

		local actTimerLbl = Instance.new("TextLabel")
		actTimerLbl.Name = "ActTimerLabel"
		actTimerLbl.LayoutOrder = 3
		actTimerLbl.Size = UDim2.fromOffset(0, 20)
		actTimerLbl.AutomaticSize = Enum.AutomaticSize.X
		actTimerLbl.BackgroundTransparency = 1
		actTimerLbl.Text = "ACT I  00:00"
		UiTheme.ApplyMono(actTimerLbl, 14, P.Bone)
		outlineText(actTimerLbl)
		actTimerLbl.TextYAlignment = Enum.TextYAlignment.Center
		actTimerLbl.ZIndex = 6
		actTimerLbl.Parent = topRight
		actTimerInlineLabel = actTimerLbl

		-- One-time tiny keycap hint [H] for toggling controls
		local hCap = UiTheme.MakeKeycap(topRight, UiTheme.GetKeyLabel(Enum.KeyCode.H))
		hCap.Name = "ControlsKeyHint"
		hCap.LayoutOrder = 1
		hCap.Size = UDim2.fromOffset(20, 18)
		hCap.Visible = false
		hCap.ZIndex = 6
		local hCapCon = hCap:FindFirstChildOfClass("UISizeConstraint")
		if hCapCon then hCapCon.MinSize = Vector2.new(20, 18) end
		local hCapPad = hCap:FindFirstChildOfClass("UIPadding")
		if hCapPad then
			hCapPad.PaddingLeft = UDim.new(0, 4)
			hCapPad.PaddingRight = UDim.new(0, 4)
		end
		local hCapLbl = hCap:FindFirstChild("Label") :: TextLabel?
		if hCapLbl then
			hCapLbl.TextSize = 11
			hCapLbl.TextColor3 = P.Muted
			hCapLbl.ZIndex = 7
		end
		controlsKeyHintCap = hCap

		local meta = Instance.new("TextLabel")
		meta.Name = "MetaRow"
		meta.LayoutOrder = 2
		meta.Size = UDim2.fromOffset(0, 18)
		meta.AutomaticSize = Enum.AutomaticSize.X
		meta.BackgroundTransparency = 1
		meta.Text = "TAPES 0/3"
		UiTheme.ApplyMono(meta, 14, P.Bone)
		outlineText(meta)
		meta.TextXAlignment = Enum.TextXAlignment.Right
		meta.TextYAlignment = Enum.TextYAlignment.Center
		meta.ZIndex = 6
		meta.Parent = topRight

		-- The task itself is the only large text on the HUD; everything else here is support for it
		local objT = Instance.new("TextLabel")
		objT.Name = "ObjectiveText"
		objT.LayoutOrder = 1
		objT.Size = UDim2.new(1, 0, 0, 0)
		objT.AutomaticSize = Enum.AutomaticSize.Y
		objT.BackgroundTransparency = 1
		objT.Text = ""
		UiTheme.ApplyHeader(objT, 22, P.Bone)
		objT.TextWrapped = true
		objT.TextXAlignment = Enum.TextXAlignment.Right
		objT.TextYAlignment = Enum.TextYAlignment.Top
		outlineText(objT)
		objT.ZIndex = 6
		objT.Parent = objContent

		-- Count lamps (one per dampener, relay, breaker), then the secondary task in its own row
		local function rowText(parent: Instance, name: string, order: number): TextLabel
			local l = Instance.new("TextLabel")
			l.Name = name
			l.LayoutOrder = order
			l.Size = UDim2.fromOffset(0, 20)
			l.AutomaticSize = Enum.AutomaticSize.X
			l.BackgroundTransparency = 1
			l.Text = ""
			UiTheme.ApplyMono(l, 17, P.Bone)
			outlineText(l)
			l.ZIndex = 6
			l.Parent = parent
			local pad = Instance.new("UIPadding")
			pad.PaddingLeft = UDim.new(0, if order > 0 then 4 else 0)
			pad.PaddingRight = UDim.new(0, if order > 0 then 0 else 6)
			pad.Parent = l
			return l
		end
		local function countRow(name: string, order: number): Frame
			local row = Instance.new("Frame")
			row.Name = name
			row.LayoutOrder = order
			row.Size = UDim2.new(1, 0, 0, 24)
			row.AutomaticSize = Enum.AutomaticSize.Y
			row.BackgroundTransparency = 1
			row.Visible = false
			row.ZIndex = 6
			row.Parent = objContent
			local list = Instance.new("UIListLayout")
			list.FillDirection = Enum.FillDirection.Horizontal
			list.HorizontalAlignment = Enum.HorizontalAlignment.Right
			list.VerticalAlignment = Enum.VerticalAlignment.Center
			list.Padding = UDim.new(0, 6)
			list.SortOrder = Enum.SortOrder.LayoutOrder
			list.Parent = row
			rowText(row, "Count", 99)
			return row
		end
		objCountRow = countRow("CountRow", 2)
		local sideRow = countRow("SideRow", 3)
		objSideRow = sideRow
		objSideLabel = rowText(sideRow, "SideTask", 0)

		-- Conditional objective HINT paragraph (shown 8s on objective change, then collapses)
		local existingHint = Instance.new("TextLabel")
		existingHint.Name = "StepHint"
		existingHint.LayoutOrder = 5
		existingHint.Size = UDim2.new(1, 0, 0, 0)
		existingHint.AutomaticSize = Enum.AutomaticSize.Y
		existingHint.BackgroundTransparency = 1
		existingHint.Text = ""
		UiTheme.ApplyBody(existingHint, 15, P.Bone)
		existingHint.TextWrapped = true
		existingHint.TextXAlignment = Enum.TextXAlignment.Right
		existingHint.TextYAlignment = Enum.TextYAlignment.Top
		outlineText(existingHint)
		existingHint.Visible = false
		existingHint.ZIndex = 6
		existingHint.Parent = objContent
		objectiveHintLabel = existingHint

		-- Embedded ROUTING CODE / PHASE SEQUENCE strip (conditional, hidden at rest)
		local existingStrip = hudGui:FindFirstChild("RoutingCodeStrip") or objContent:FindFirstChild("RoutingCodeStrip")
		if existingStrip then existingStrip:Destroy() end

		local strip = Instance.new("Frame")
		strip.Name = "RoutingCodeStrip"
		strip.LayoutOrder = 6
		strip.Size = UDim2.new(1, 0, 0, 0)
		strip.AutomaticSize = Enum.AutomaticSize.Y
		strip.BackgroundTransparency = 1
		strip.Visible = false
		strip.ZIndex = 6
		strip.Parent = objContent
		routingCodePanel = strip

		local stripLayout = Instance.new("UIListLayout")
		stripLayout.FillDirection = Enum.FillDirection.Vertical
		stripLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
		stripLayout.Padding = UDim.new(0, 4)
		stripLayout.SortOrder = Enum.SortOrder.LayoutOrder
		stripLayout.Parent = strip

		local stripHdr = Instance.new("TextLabel")
		stripHdr.Name = "CodeHeader"
		stripHdr.LayoutOrder = 1
		stripHdr.Size = UDim2.new(1, 0, 0, 14)
		stripHdr.BackgroundTransparency = 1
		stripHdr.Text = "ROUTING CODE"
		UiTheme.ApplyMono(stripHdr, 13, P.Bone)
		outlineText(stripHdr)
		stripHdr.TextXAlignment = Enum.TextXAlignment.Right
		stripHdr.TextYAlignment = Enum.TextYAlignment.Center
		stripHdr.TextTruncate = Enum.TextTruncate.AtEnd
		stripHdr.ZIndex = 6
		stripHdr.Parent = strip
		routingCodeHeader = stripHdr

		local chipsRow = Instance.new("Frame")
		chipsRow.Name = "ChipsRow"
		chipsRow.LayoutOrder = 2
		chipsRow.Size = UDim2.new(1, 0, 0, 0)
		chipsRow.AutomaticSize = Enum.AutomaticSize.Y
		chipsRow.BackgroundTransparency = 1
		chipsRow.ZIndex = 6
		chipsRow.Parent = strip
		routingCodeChipsRow = chipsRow

		local chipsLayout = Instance.new("UIListLayout")
		chipsLayout.FillDirection = Enum.FillDirection.Horizontal
		chipsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right
		chipsLayout.VerticalAlignment = Enum.VerticalAlignment.Center
		chipsLayout.Wraps = true
		chipsLayout.Padding = UDim.new(0, 4)
		chipsLayout.SortOrder = Enum.SortOrder.LayoutOrder
		chipsLayout.Parent = chipsRow

		-- The plate is a sibling, so the panel's padding and automatic height never count it. It is only as wide
		-- as the widest line on it.
		local oldPlate = hudGui:FindFirstChild("ObjectivePlate")
		if oldPlate then oldPlate:Destroy() end
		local plate = Instance.new("Frame")
		plate.Name = "ObjectivePlate"
		plate.AnchorPoint = Vector2.new(1, 0)
		plate.Position = objPanel.Position
		plate.Size = UDim2.fromOffset(0, 0)
		plate.Visible = objPanel.Visible
		plate.ZIndex = 3
		steelPlate(plate, 6)
		-- A shade lighter than the instruments: this is a label, not a window. The foot stays dark enough for the
		-- red Act 3 clock.
		local tone = plate:FindFirstChildOfClass("UIGradient")
		if tone then
			tone.Color = ColorSequence.new(P.PanelHi:Lerp(P.Stroke, 0.85), P.Panel:Lerp(P.PanelHi, 0.35))
		end
		plate.Parent = hudGui
		objPanel:GetPropertyChangedSignal("Visible"):Connect(function()
			plate.Visible = objPanel.Visible
		end)
		objPanel:GetPropertyChangedSignal("Position"):Connect(function()
			plate.Position = objPanel.Position
		end)
		local queued = false
		local function fit()
			if queued then return end
			queued = true
			task.delay(0.05, function()
				queued = false
				local panelW = objPanel.AbsoluteSize.X
				if panelW <= 0 then return end
				local left = objPanel.AbsolutePosition.X + panelW
				local right = left
				for _, d in ipairs(objContent:GetDescendants()) do
					local lamp = d:IsA("Frame") and d.Name == "Lamp"
					if not (lamp or (d:IsA("TextLabel") and d.Text ~= "")) then continue end
					local shown, up = d.Visible, d.Parent
					while shown and up and up ~= objPanel do
						shown = not up:IsA("GuiObject") or up.Visible
						up = up.Parent
					end
					if shown then
						local width = if d:IsA("TextLabel") then d.TextBounds.X else d.AbsoluteSize.X
						left = math.min(left, d.AbsolutePosition.X + d.AbsoluteSize.X - width)
					end
				end
				local device = plate.Parent and (plate.Parent :: Instance):FindFirstChild("RZ_DeviceScale")
				local s = if device and device:IsA("UIScale") then math.max(device.Scale, 0.01) else 1
				plate.Size = UDim2.fromOffset(math.ceil((right - left) / s) + 14, math.ceil(objPanel.AbsoluteSize.Y / s))
			end)
		end
		pulse.fitObjective = fit
		objContent:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
		objPanel:GetPropertyChangedSignal("AbsoluteSize"):Connect(fit)
		fit()
	end

	-- 1 Hz clock tick for folded ACT timer in ObjectivePanel
	if not actTimerLoopStarted then
		actTimerLoopStarted = true
		task.spawn(function()
			while true do
				task.wait(1)
				if currentHudMode == "Gameplay" and hudGui and hudGui.Enabled then
					updateActTimerDisplay()
				end
			end
		end)
	end

	-- ===== 2. Bottom-Left NOISE (+ conditional STAMINA) Panel =====
	local bl = hudGui:FindFirstChild("BottomLeftHud") :: Frame?
	if bl then
		-- Move Hotbar out to hudGui bottom-center BEFORE restyling BottomLeftHud
		local existingHb = bl:FindFirstChild("Hotbar") or hudGui:FindFirstChild("Hotbar")
		if existingHb and existingHb:IsA("Frame") then
			existingHb.Parent = hudGui
			hotbarFrame = existingHb
		end

		bl.AnchorPoint = Vector2.new(0, 1)
		bl.Position = UDim2.new(0, 18, 1, -16)
		bl.Size = UDim2.fromOffset(264, 0)
		bl.AutomaticSize = Enum.AutomaticSize.Y
		bl.ZIndex = 4
		bl.BackgroundTransparency = 1
		for _, ch in ipairs(bl:GetChildren()) do
			if ch:IsA("UIStroke") or ch:IsA("UIPadding") or ch.Name == "GrungeBg" or ch.Name == "RZ_ThemeScratches" or ch.Name == "RZ_ThemeScanlines" then
				ch:Destroy()
			end
		end

		local blList = bl:FindFirstChildOfClass("UIListLayout") or Instance.new("UIListLayout")
		blList.FillDirection = Enum.FillDirection.Vertical
		blList.HorizontalAlignment = Enum.HorizontalAlignment.Left
		blList.Padding = UDim.new(0, 6)
		blList.SortOrder = Enum.SortOrder.LayoutOrder
		blList.Parent = bl

		local np = bl:FindFirstChild("NoisePanel") :: Frame?
		if np then
			np.LayoutOrder = 1
			-- Steel body of the meter. NoiseMeterController puts the paper dial and the tuner line on it.
			np.Size = UDim2.fromOffset(236, 146)
			np.ClipsDescendants = false
			for _, ch in ipairs(np:GetChildren()) do
				if ch:IsA("UIStroke") or ch:IsA("UIPadding") or ch.Name == "GrungeBg" or ch.Name == "RZ_ThemeScratches" or ch.Name == "RZ_ThemeScanlines" then
					ch:Destroy()
				end
			end
			steelPlate(np, 6)
			local phoneScale = np:FindFirstChild("PhoneScale") or Instance.new("UIScale")
			phoneScale.Name = "PhoneScale"
			phoneScale.Parent = np
			local wave = np:FindFirstChild("NoiseWaveform")
			if wave and wave:IsA("Frame") then
				wave.Parent = bl
			end
		end

		local wave = bl:FindFirstChild("NoiseWaveform")
		if wave and wave:IsA("Frame") then
			wave.LayoutOrder = 4
			wave.Position = UDim2.fromOffset(0, 0)
			wave.Size = UDim2.new(1, 0, 0, 10)
		end

		local stamHost = bl:FindFirstChild("StaminaBarBg") :: Frame?
		if stamHost then
			staminaHostFrame = stamHost
			stamHost.LayoutOrder = 2
			stamHost.BackgroundTransparency = 1
			stamHost.Size = UDim2.fromOffset(236, 22)
			stamHost.Visible = false -- Hidden at rest until stamina < 100%
			for _, ch in ipairs(stamHost:GetChildren()) do
				ch:Destroy()
			end
			-- One word and one thin line: the length is the reading, so there is no percentage
			local title = Instance.new("TextLabel")
			title.Name = "Label"
			title.BackgroundTransparency = 1
			title.Position = UDim2.fromOffset(12, 0)
			title.Size = UDim2.new(1, -24, 0, 14)
			title.Text = "STAMINA"
			UiTheme.ApplyMono(title, 12, P.Bone)
			title.TextXAlignment = Enum.TextXAlignment.Left
			outlineText(title)
			title.ZIndex = 5
			title.Parent = stamHost
			staminaTitleLabel = title
			staminaValueLabel = nil
			local trk = Instance.new("Frame")
			trk.Name = "Track"
			trk.AnchorPoint = Vector2.new(0, 1)
			trk.Position = UDim2.new(0, 12, 1, 0)
			trk.Size = UDim2.new(1, -24, 0, 4)
			trk.BackgroundColor3 = P.Bg
			trk.BorderSizePixel = 0
			trk.ZIndex = 5
			trk.Parent = stamHost
			staminaTrackFrame = trk
			local fill = Instance.new("Frame")
			fill.Name = "Fill"
			fill.Size = UDim2.fromScale(1, 1)
			fill.BackgroundColor3 = P.Bone
			fill.BorderSizePixel = 0
			fill.ZIndex = 6
			fill.Parent = trk
			staminaFillFrame = fill
		end
	end

	-- ===== 3. Bottom-Center Hotbar (Flat v3 MakeSlot style, 4 slots) =====
	local hb = hotbarFrame or hudGui:FindFirstChild("Hotbar") :: Frame?
	if hb then
		hotbarFrame = hb
		hb.Parent = hudGui
		hb.AnchorPoint = Vector2.new(0.5, 1)
		hb.Position = UDim2.new(0.5, 0, 1, -16)
		hb.Size = UDim2.fromOffset(0, 86)
		hb.AutomaticSize = Enum.AutomaticSize.XY
		hb.BackgroundTransparency = 1
		hb.ZIndex = 5

		local hbLayout = hb:FindFirstChildOfClass("UIListLayout") or Instance.new("UIListLayout")
		hbLayout.FillDirection = Enum.FillDirection.Horizontal
		hbLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		hbLayout.VerticalAlignment = Enum.VerticalAlignment.Bottom
		hbLayout.Padding = UDim.new(0, 8)
		hbLayout.SortOrder = Enum.SortOrder.LayoutOrder
		hbLayout.Parent = hb

		local fSlot = hb:FindFirstChild("Slot_Flashlight") :: TextButton?
		if fSlot then
			fSlot.LayoutOrder = 1
			slotFlashlightSetSelected, slotFlashlightBadgeLbl = upgradeExistingSlotInPlace(fSlot, UiTheme.GetKeyLabel(Enum.KeyCode.F), getEquippedFlashlightIcon(), "LIGHT")
		end
		local tSlot = hb:FindFirstChild("Slot_Tuner") :: TextButton?
		if tSlot then
			tSlot.LayoutOrder = 2
			local _, badgeLbl = upgradeExistingSlotInPlace(tSlot, UiTheme.GetKeyLabel(Enum.KeyCode.T), UiTheme.Icons.tuner)
			slotTunerBadgeLbl = badgeLbl
		end
		local lSlot = hb:FindFirstChild("Slot_Lure") :: TextButton?
		if lSlot then
			lSlot.LayoutOrder = 3
			slotLureSetSelected, slotLureBadgeLbl = upgradeExistingSlotInPlace(lSlot, UiTheme.GetKeyLabel(Enum.KeyCode.G), Config.Icons.Lure, "LURE")
		end

		local existingKeySlot = hb:FindFirstChild("Slot_KeyItem")
		if existingKeySlot then existingKeySlot:Destroy() end
		-- Only on screen while something is carried: an empty slot tells the player nothing
		local kSlot = UiTheme.MakeSlot(hb, "Slot_KeyItem", "", "")
		kSlot.LayoutOrder = 4
		kSlot.ZIndex = 5
		kSlot.Visible = false
		slotKeySetSelected = upgradeExistingSlotInPlace(kSlot, "", "")
		slotKey = kSlot
		slotKeyIcon = kSlot:FindFirstChild("Icon") :: ImageLabel?
		slotKeyStatus = kSlot:FindFirstChild("Status") :: TextLabel?

		-- Battery cells under the flashlight, read as a count instead of a percentage
		if fSlot then
			local st = fSlot:FindFirstChild("Status")
			if st and st:IsA("TextLabel") then st.Visible = false end
			local oldCells = fSlot:FindFirstChild("BatteryCells")
			if oldCells then oldCells:Destroy() end
			local oldState = fSlot:FindFirstChild("PowerState")
			if oldState then oldState:Destroy() end
			local state = Instance.new("TextLabel")
			state.Name = "PowerState"
			state.AnchorPoint = Vector2.new(1, 0)
			state.Position = UDim2.new(1, -5, 0, 2)
			state.Size = UDim2.fromOffset(42, 20)
			state.BackgroundTransparency = 1
			state.Text = "OFF"
			UiTheme.ApplyMono(state, 17, P.Bone)
			state.TextXAlignment = Enum.TextXAlignment.Right
			outlineText(state)
			state.ZIndex = fSlot.ZIndex + 3
			state.Parent = fSlot
			local cells = Instance.new("Frame")
			cells.Name = "BatteryCells"
			cells.AnchorPoint = Vector2.new(0.5, 1)
			cells.Position = UDim2.new(0.5, 0, 1, -23)
			cells.Size = UDim2.fromOffset(BATTERY_CELLS * 12 - 3, 7)
			cells.BackgroundTransparency = 1
			cells.ZIndex = fSlot.ZIndex + 3
			cells.Parent = fSlot
			table.clear(batteryCells)
			for i = 1, BATTERY_CELLS do
				local cell = Instance.new("Frame")
				cell.Name = "Cell_" .. i
				cell.Position = UDim2.fromOffset((i - 1) * 12, 0)
				cell.Size = UDim2.fromOffset(9, 7)
				cell.BorderSizePixel = 0
				cell.BackgroundColor3 = P.Bone
				cell.ZIndex = fSlot.ZIndex + 3
				cell.Parent = cells
				table.insert(batteryCells, cell)
			end
		end
	end

	-- ===== 4. Restyle Exit Locker Button (flat terminal primary) =====
	local exitBtn = hudGui:FindFirstChild("Btn_ExitHide") :: TextButton?
	if exitBtn then
		local ic = exitBtn:FindFirstChild("Icon")
		if ic then ic:Destroy() end
		exitBtn.AnchorPoint = Vector2.new(0.5, 1)
		exitBtn.Position = UDim2.new(0.5, 0, 1, -114)
		exitBtn.Size = UDim2.fromOffset(220, 46)
		exitBtn.TextSize = 15
		UiTheme.ApplyButton(exitBtn, nil, { variant = "primary", fontFace = UiTheme.FontFaces.Button })
	end

	-- ===== 5. Conditional Bottom-Right Controls Hint Panel + Flat Touch Buttons =====
	local hintsPanel = hudGui:FindFirstChild("ControlHintsPanel") :: Frame?
	if hintsPanel then
		hintsPanel.AnchorPoint = Vector2.new(1, 1)
		hintsPanel.Position = UDim2.new(1, -18, 1, -16)
		hintsPanel.BackgroundTransparency = 1
		hintsPanel.Size = UDim2.fromOffset(186, 0)
		hintsPanel.AutomaticSize = Enum.AutomaticSize.Y
		hintsPanel.Visible = false
		hintsPanel.ZIndex = 12
		for _, ch in ipairs(hintsPanel:GetChildren()) do
			ch:Destroy()
		end
		local hContent = Instance.new("Frame")
		hContent.Name = "HintsContent"
		hContent.Size = UDim2.new(1, 0, 0, 0)
		hContent.AutomaticSize = Enum.AutomaticSize.Y
		hContent.BackgroundTransparency = 1
		hContent.ZIndex = 13
		hContent.Parent = hintsPanel

		local hPad = Instance.new("UIPadding")
		hPad.PaddingLeft = UDim.new(0, 10)
		hPad.PaddingRight = UDim.new(0, 10)
		hPad.PaddingTop = UDim.new(0, 9)
		hPad.PaddingBottom = UDim.new(0, 9)
		hPad.Parent = hContent

		local hList = Instance.new("UIListLayout")
		hList.FillDirection = Enum.FillDirection.Vertical
		hList.HorizontalAlignment = Enum.HorizontalAlignment.Left
		hList.Padding = UDim.new(0, 6)
		hList.SortOrder = Enum.SortOrder.LayoutOrder
		hList.Parent = hContent
	end

	local oldTouch = hudGui:FindFirstChild("TouchButtonsPanel")
	if oldTouch then oldTouch:Destroy() end
	local tPanel = Instance.new("Frame")
	tPanel.Name = "TouchButtonsPanel"
	tPanel.AnchorPoint = Vector2.new(1, 1)
	tPanel.Position = UDim2.new(1, -18, 1, -16)
	tPanel.Size = UDim2.fromOffset(0, 112)
	tPanel.AutomaticSize = Enum.AutomaticSize.X
	tPanel.BackgroundTransparency = 1
	tPanel.Visible = false
	tPanel.ZIndex = 12
	tPanel.Parent = hudGui
	touchButtonsPanel = tPanel

	local tList = Instance.new("UIListLayout")
	tList.FillDirection = Enum.FillDirection.Horizontal
	tList.HorizontalAlignment = Enum.HorizontalAlignment.Right
	tList.VerticalAlignment = Enum.VerticalAlignment.Bottom
	tList.Padding = UDim.new(0, 14)
	tList.SortOrder = Enum.SortOrder.LayoutOrder
	tList.Parent = tPanel

	local function makeTouchButton(parent: Instance, name: string, iconId: string, caption: string, isSignal: boolean, order: number): (Frame, TextButton)
		local wrap = Instance.new("Frame")
		wrap.Name = name .. "_Wrap"
		wrap.LayoutOrder = order
		wrap.Size = UDim2.fromOffset(88, 110)
		wrap.BackgroundTransparency = 1
		wrap.ZIndex = 12
		wrap.Parent = parent

		local btn = Instance.new("TextButton")
		btn.Name = name
		btn.AnchorPoint = Vector2.new(0.5, 0)
		btn.Position = UDim2.new(0.5, 0, 0, 0)
		btn.Size = UDim2.fromOffset(84, 84) -- 84 * 0.56 = 47px >= 44px on phone
		btn.Text = ""
		btn.AutoButtonColor = false
		btn.BackgroundColor3 = P.Panel
		btn.BackgroundTransparency = 0.12
		btn.BorderSizePixel = 0
		btn.ZIndex = 13
		btn.Parent = wrap
		UiTheme.ApplyButton(btn, if isSignal then P.Signal else P.Stroke, {
			cornerRadius = 2,
			strokeColor = if isSignal then P.Signal else P.Stroke,
			strokeThickness = 1,
		})

		local ic = Instance.new("ImageLabel")
		ic.Name = "Icon"
		ic.AnchorPoint = Vector2.new(0.5, 0.5)
		ic.Position = UDim2.fromScale(0.5, 0.5)
		ic.Size = UDim2.fromOffset(40, 40)
		ic.BackgroundTransparency = 1
		ic.Image = iconId
		ic.ImageColor3 = if isSignal then P.Signal else P.Bone
		ic.ScaleType = Enum.ScaleType.Fit
		ic.Active = false
		ic.Interactable = false
		ic.ZIndex = 14
		ic.Parent = btn

		local lbl = Instance.new("TextLabel")
		lbl.Name = "Caption"
		lbl.AnchorPoint = Vector2.new(0.5, 1)
		lbl.Position = UDim2.new(0.5, 0, 1, 0)
		lbl.Size = UDim2.new(1, 8, 0, 20)
		lbl.BackgroundTransparency = 1
		lbl.Text = caption
		UiTheme.ApplyMono(lbl, 14, if isSignal then P.Signal else P.Bone)
		lbl.TextXAlignment = Enum.TextXAlignment.Center
		lbl.Active = false
		lbl.Interactable = false
		lbl.ZIndex = 13
		lbl.Parent = wrap

		return wrap, btn
	end

	local cWrap = makeTouchButton(tPanel, "Btn_TouchCrouch", UiTheme.Icons.crouch, "CROUCH", false, 1)
	touchCrouchWrap = cWrap

	UiTheme.ApplySelectionStyle(hudGui)
end

-- === Lobby Descent Lifts Overview Panel (Flat Facility Terminal v3) ===

local function getOverviewTagStyle(mode: string, difficulty: string): (string, Color3, Color3)
	-- Returns (label, borderColor, textColor)
	if mode == "Solo" then
		return "SOLO", P.Signal, P.Signal
	elseif mode == "Private" then
		if difficulty == "Hardcore" then
			return "PRIV / HC", P.Danger, P.DangerText
		end
		return "PRIVATE", P.Signal, P.Signal
	elseif difficulty == "Hardcore" then
		return "HARDCORE", P.Danger, P.DangerText
	else
		return "STANDARD", P.Stroke, P.Bone
	end
end

local function formatOverviewStatus(state: string, countdown: number): (string, Color3)
	if state == "Filling" then
		local txt = if countdown > 0 then string.format("DESCENT IN %ds", countdown) else "BOARDING"
		local col = if countdown > 0 and countdown <= 5 then P.DangerText else P.Signal
		return txt, col
	elseif state == "Launching" then
		return "SEALING", P.Signal
	elseif state == "Teleporting" then
		return "DESCENDING", P.DangerText
	else
		return "AWAITING CREW", P.Muted
	end
end

local function buildDescentLiftsPanel()
	if not lobbyGui then return end

	local anchor = Vector2.new(0, 0)
	local pos = UDim2.new(0, 18, 0, 14)

	local oldSlots = lobbyGui:FindFirstChild("SlotsPanel")
	if oldSlots then
		if oldSlots:IsA("GuiObject") then
			anchor = oldSlots.AnchorPoint
			pos = oldSlots.Position
		end
		oldSlots:Destroy()
	end

	local existing = lobbyGui:FindFirstChild("DescentLiftsPanel")
	if existing then existing:Destroy() end
	table.clear(descentLiftRows)

	local panel = Instance.new("Frame")
	panel.Name = "DescentLiftsPanel"
	panel.AnchorPoint = anchor
	panel.Position = pos
	panel.Size = UDim2.new(0, 404, 0, 246)
	panel.ClipsDescendants = true
	panel.Active = false
	panel.Interactable = false
	panel.Visible = (workspace:GetAttribute("RZ_ServerRole") ~= "Match") and (localPlayer:GetAttribute("InMatch") ~= true)
	panel.ZIndex = 4
	panel.Parent = lobbyGui
	UiTheme.ApplyPanel(panel, {
		cornerRadius = 2,
		strokeColor = P.Stroke,
		strokeThickness = 1,
		transparency = 0.12,
	})
	descentLiftsPanel = panel

	local content = Instance.new("Frame")
	content.Name = "Content"
	content.Size = UDim2.fromScale(1, 1)
	content.BackgroundTransparency = 1
	content.ZIndex = 5
	content.Parent = panel

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 14)
	pad.PaddingRight = UDim.new(0, 14)
	pad.PaddingTop = UDim.new(0, 10)
	pad.PaddingBottom = UDim.new(0, 10)
	pad.Parent = content

	local headerRow = Instance.new("Frame")
	headerRow.Name = "HeaderRow"
	headerRow.Size = UDim2.new(1, 0, 0, 22)
	headerRow.BackgroundTransparency = 1
	headerRow.ZIndex = 6
	headerRow.Parent = content

	local headerTitle = Instance.new("TextLabel")
	headerTitle.Name = "Title"
	headerTitle.Size = UDim2.new(0.65, 0, 1, 0)
	headerTitle.BackgroundTransparency = 1
	headerTitle.Text = "DESCENT LIFTS"
	UiTheme.ApplyHeader(headerTitle, 15, P.Bone)
	headerTitle.TextXAlignment = Enum.TextXAlignment.Left
	headerTitle.TextYAlignment = Enum.TextYAlignment.Center
	headerTitle.ZIndex = 6
	headerTitle.Parent = headerRow

	local headerMeta = Instance.new("TextLabel")
	headerMeta.Name = "Meta"
	headerMeta.AnchorPoint = Vector2.new(1, 0.5)
	headerMeta.Position = UDim2.new(1, 0, 0.5, 0)
	headerMeta.Size = UDim2.new(0.35, 0, 1, 0)
	headerMeta.BackgroundTransparency = 1
	headerMeta.Text = "QUEUE HALL"
	UiTheme.ApplyMono(headerMeta, 12, P.Muted)
	headerMeta.TextXAlignment = Enum.TextXAlignment.Right
	headerMeta.TextYAlignment = Enum.TextYAlignment.Center
	headerMeta.ZIndex = 6
	headerMeta.Parent = headerRow

	local divider = Instance.new("Frame")
	divider.Name = "Divider"
	divider.Position = UDim2.fromOffset(0, 26)
	divider.Size = UDim2.new(1, 0, 0, 1)
	divider.BackgroundColor3 = P.Stroke
	divider.BackgroundTransparency = 0
	divider.BorderSizePixel = 0
	divider.ZIndex = 6
	divider.Parent = content

	local rowsContainer = Instance.new("Frame")
	rowsContainer.Name = "LiftRows"
	rowsContainer.Position = UDim2.fromOffset(0, 33)
	rowsContainer.Size = UDim2.new(1, 0, 1, -33)
	rowsContainer.BackgroundTransparency = 1
	rowsContainer.ZIndex = 6
	rowsContainer.Parent = content

	local rowsLayout = Instance.new("UIListLayout")
	rowsLayout.FillDirection = Enum.FillDirection.Vertical
	rowsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	rowsLayout.Padding = UDim.new(0, 4)
	rowsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rowsLayout.Parent = rowsContainer

	for idx = 1, 6 do
		local row = Instance.new("Frame")
		row.Name = "LiftRow_" .. tostring(idx)
		row.LayoutOrder = idx
		row.Size = UDim2.new(1, 0, 0, 28)
		row.BackgroundColor3 = P.Panel
		row.BackgroundTransparency = 0.12
		row.BorderSizePixel = 0
		row.ZIndex = 6
		row.Parent = rowsContainer

		local rCorner = Instance.new("UICorner")
		rCorner.CornerRadius = UDim.new(0, 2)
		rCorner.Parent = row

		local rStroke = Instance.new("UIStroke")
		rStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		rStroke.Color = P.Stroke
		rStroke.Thickness = 1
		rStroke.Transparency = 0
		rStroke.Parent = row

		local nameLbl = Instance.new("TextLabel")
		nameLbl.Name = "LiftName"
		nameLbl.Position = UDim2.fromOffset(10, 0)
		nameLbl.Size = UDim2.new(0, 62, 1, 0)
		nameLbl.BackgroundTransparency = 1
		nameLbl.Text = string.format("LIFT %02d", idx)
		UiTheme.ApplyMono(nameLbl, 12, P.Bone)
		nameLbl.TextXAlignment = Enum.TextXAlignment.Left
		nameLbl.TextYAlignment = Enum.TextYAlignment.Center
		nameLbl.ZIndex = 7
		nameLbl.Parent = row

		local tagBg = Instance.new("Frame")
		tagBg.Name = "ModeTag"
		tagBg.AnchorPoint = Vector2.new(0, 0.5)
		tagBg.Position = UDim2.new(0, 76, 0.5, 0)
		tagBg.Size = UDim2.new(0, 76, 0, 20)
		tagBg.BackgroundColor3 = P.Bg
		tagBg.BorderSizePixel = 0
		tagBg.ZIndex = 7
		tagBg.Parent = row

		local tagCorner = Instance.new("UICorner")
		tagCorner.CornerRadius = UDim.new(0, 2)
		tagCorner.Parent = tagBg

		local tagStroke = Instance.new("UIStroke")
		tagStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		tagStroke.Color = P.Stroke
		tagStroke.Thickness = 1
		tagStroke.Parent = tagBg

		local tagLbl = Instance.new("TextLabel")
		tagLbl.Name = "TagText"
		tagLbl.Size = UDim2.fromScale(1, 1)
		tagLbl.BackgroundTransparency = 1
		tagLbl.Text = "STANDARD"
		UiTheme.ApplyMono(tagLbl, 11, P.Bone)
		tagLbl.TextXAlignment = Enum.TextXAlignment.Center
		tagLbl.TextYAlignment = Enum.TextYAlignment.Center
		tagLbl.ZIndex = 8
		tagLbl.Parent = tagBg

		local countLbl = Instance.new("TextLabel")
		countLbl.Name = "Count"
		countLbl.Position = UDim2.fromOffset(158, 0)
		countLbl.Size = UDim2.new(0, 38, 1, 0)
		countLbl.BackgroundTransparency = 1
		countLbl.Text = "0/6"
		UiTheme.ApplyMono(countLbl, 12, P.Muted)
		countLbl.TextXAlignment = Enum.TextXAlignment.Center
		countLbl.TextYAlignment = Enum.TextYAlignment.Center
		countLbl.ZIndex = 7
		countLbl.Parent = row

		local statusLbl = Instance.new("TextLabel")
		statusLbl.Name = "Status"
		statusLbl.Position = UDim2.fromOffset(200, 0)
		statusLbl.Size = UDim2.new(1, -208, 1, 0)
		statusLbl.BackgroundTransparency = 1
		statusLbl.Text = "AWAITING CREW"
		UiTheme.ApplyMono(statusLbl, 12, P.Muted)
		statusLbl.TextTruncate = Enum.TextTruncate.AtEnd
		statusLbl.TextXAlignment = Enum.TextXAlignment.Right
		statusLbl.TextYAlignment = Enum.TextYAlignment.Center
		statusLbl.ZIndex = 7
		statusLbl.Parent = row

		descentLiftRows[idx] = {
			row = row,
			stroke = rStroke,
			nameLbl = nameLbl,
			tagBg = tagBg,
			tagStroke = tagStroke,
			tagLbl = tagLbl,
			countLbl = countLbl,
			statusLbl = statusLbl,
		}
	end

	local defaults: { LiftOverviewEntry } = {
		{ roomIndex = 1, displayName = "LIFT 01", mode = "Solo", difficulty = "Standard", count = 0, maxPlayers = 1, state = "Idle", countdown = 0 },
		{ roomIndex = 2, displayName = "LIFT 02", mode = "Public", difficulty = "Standard", count = 0, maxPlayers = 6, state = "Idle", countdown = 0 },
		{ roomIndex = 3, displayName = "LIFT 03", mode = "Public", difficulty = "Standard", count = 0, maxPlayers = 6, state = "Idle", countdown = 0 },
		{ roomIndex = 4, displayName = "LIFT 04", mode = "Public", difficulty = "Hardcore", count = 0, maxPlayers = 6, state = "Idle", countdown = 0 },
		{ roomIndex = 5, displayName = "LIFT 05", mode = "Public", difficulty = "Hardcore", count = 0, maxPlayers = 6, state = "Idle", countdown = 0 },
		{ roomIndex = 6, displayName = "LIFT 06", mode = "Private", difficulty = "Standard", count = 0, maxPlayers = 6, state = "Idle", countdown = 0 },
	}
	HudController.UpdateDescentLifts(defaults, 0)
end

function HudController.UpdateDescentLifts(lifts: { LiftOverviewEntry }, localRoomIndex: number)
	if descentLiftsPanel then
		local isMatchServer = workspace:GetAttribute("RZ_ServerRole") == "Match"
		descentLiftsPanel.Visible = (not isMatchServer) and (localPlayer:GetAttribute("InMatch") ~= true)
	end

	for _, info in ipairs(lifts) do
		local ref = descentLiftRows[info.roomIndex]
		if not ref then continue end

		local isLocal = (localRoomIndex > 0 and info.roomIndex == localRoomIndex)
		local tagText, tagBorderCol, tagTextCol = getOverviewTagStyle(info.mode, info.difficulty)
		local statusText, statusColor = formatOverviewStatus(info.state, info.countdown)

		ref.nameLbl.Text = string.upper(info.displayName)
		ref.tagLbl.Text = tagText
		ref.tagBg.BackgroundColor3 = P.Bg
		ref.tagStroke.Color = tagBorderCol
		ref.tagLbl.TextColor3 = tagTextCol

		ref.countLbl.Text = string.format("%d/%d", info.count, info.maxPlayers)
		ref.countLbl.TextColor3 = if isLocal or info.count > 0 then P.Bone else P.Muted

		ref.statusLbl.Text = statusText
		ref.statusLbl.TextColor3 = if isLocal and info.state == "Idle" then P.Signal else statusColor

		-- Full 1px Signal hairline stroke for selected lift (zero colored left stripe)
		if isLocal then
			ref.row.BackgroundColor3 = P.PanelHi
			ref.row.BackgroundTransparency = 0.04
			ref.stroke.Color = P.Signal
			ref.stroke.Thickness = 1
			ref.stroke.Transparency = 0
			ref.nameLbl.TextColor3 = P.Signal
		else
			ref.row.BackgroundColor3 = P.Panel
			ref.row.BackgroundTransparency = 0.12
			ref.stroke.Color = P.Stroke
			ref.stroke.Thickness = 1
			ref.stroke.Transparency = 0
			ref.nameLbl.TextColor3 = P.Bone
		end
	end
end

function HudController.UpdateLobbyBottomHint(hintText: string, accentColor: Color3?)
	if lobbyGearHintLabel then
		lobbyGearHintLabel.Text = sanitizeUiText(hintText)
		lobbyGearHintLabel.TextColor3 = accentColor or P.Muted
	end
end

-- === Interaction Prompt ===
-- One screen-space prompt for every ProximityPrompt: a key that sinks when pressed, the verb, the
-- object, and a row of ticks that light up while the key is held. It replaces the default bubble, which
-- floats on the machine and covers it. Only the drawing changes; keys, hold times and range stay the
-- values on the ProximityPrompt.
local PROMPT_TICKS = 12
local KEY_TRAVEL = 4 -- how far the key sits proud of its base, in design px

local promptGui: ScreenGui? = nil
local promptBtn: TextButton? = nil
local promptCap: Frame? = nil
local promptKeyLabel: TextLabel? = nil
local promptKeyImage: ImageLabel? = nil
local promptAction: TextLabel? = nil
local promptObject: TextLabel? = nil
local promptTickRow: Frame? = nil
local promptTicks: { Frame } = {}
local shownPrompts: { ProximityPrompt } = {}
local promptHoldStart = 0
local promptHoldPrompt: ProximityPrompt? = nil
local promptLitTicks = 0
local promptScale: UIScale? = nil

local function lightPromptTicks(n: number)
	if n == promptLitTicks then return end
	promptLitTicks = n
	for i, tick in ipairs(promptTicks) do
		tick.BackgroundColor3 = if i <= n then P.Signal else P.Muted
		tick.BackgroundTransparency = if i <= n then 0 else 0.45
	end
end

local function setPromptKeyDown(down: boolean)
	if promptCap then
		promptCap.Position = UDim2.fromOffset(0, if down then KEY_TRAVEL else 0)
		promptCap.BackgroundColor3 = if down then P.PanelHi else P.Bone
	end
	if promptKeyLabel then promptKeyLabel.TextColor3 = if down then P.Bone else P.Bg end
	if promptKeyImage then promptKeyImage.ImageColor3 = if down then P.Bone else P.Bg end
end

refreshPromptUi = function()
	if not (promptGui and promptBtn and promptAction and promptObject and promptKeyLabel and promptKeyImage and promptTickRow and promptCap) then
		return
	end
	local prompt = shownPrompts[#shownPrompts]
	promptGui.Enabled = prompt ~= nil and not computeModalBlocking() and currentHudMode ~= "Cutscene"
	if not prompt then return end

	local isTouch = currentInputMode == "Touch"
	local holds = prompt.HoldDuration > 0
	promptAction.Text = sanitizeUiText(prompt.ActionText)
	promptObject.Text = sanitizeUiText(prompt.ObjectText)
	promptObject.Visible = prompt.ObjectText ~= ""
	promptTickRow.Visible = holds

	local glyph = if currentInputMode == "Gamepad" then UserInputService:GetImageForKeyCode(prompt.GamepadKeyCode) else ""
	promptKeyImage.Image = glyph
	promptKeyImage.Visible = glyph ~= ""
	promptKeyLabel.Visible = glyph == ""
	promptKeyLabel.Text = if isTouch
		then (if holds then "HOLD" else "TAP")
		elseif currentInputMode == "Gamepad" then string.gsub(prompt.GamepadKeyCode.Name, "^Button", "")
		else UiTheme.GetKeyLabel(prompt.KeyboardKeyCode)
	local wide = #promptKeyLabel.Text > 2
	promptKeyLabel.TextSize = if isTouch then 20 elseif wide then 16 else 24
	;(promptCap.Parent :: Frame).Size = if isTouch
		then UDim2.fromOffset(80, 48 + KEY_TRAVEL)
		else UDim2.fromOffset(if wide then 66 else 44, 44 + KEY_TRAVEL)
	promptObject.TextSize = 16
	-- On touch the words lie beside the dot, on top of the thing they name, so they bring their own dark backing
	local wordsCol = promptAction.Parent :: Frame
	wordsCol.BackgroundTransparency = if isTouch then 0.2 else 1
	local wordsPad = wordsCol:FindFirstChildOfClass("UIPadding")
	if wordsPad then
		local x, y = UDim.new(0, if isTouch then 10 else 0), UDim.new(0, if isTouch then 5 else 0)
		wordsPad.PaddingLeft, wordsPad.PaddingRight, wordsPad.PaddingTop, wordsPad.PaddingBottom = x, x, y, y
	end

	-- Touch: beside the dot, on the side of the thumb that holds it and clear of the caption above the hotbar.
	-- Elsewhere: just under the dot, where the eye already is.
	promptBtn.AnchorPoint = if isTouch then Vector2.new(0, 0.5) else Vector2.new(0.5, 0)
	promptBtn.Position = if isTouch then UDim2.new(0.5, 20, 0.47, 0) else UDim2.new(0.5, 0, 0.5, 46)
	promptBtn.Interactable = prompt.ClickablePrompt
end

local function buildPromptUi(playerGui: Instance)
	local old = playerGui:FindFirstChild("RZ_PromptGui")
	if old then old:Destroy() end

	local sg = Instance.new("ScreenGui")
	sg.Name = "RZ_PromptGui"
	sg.DisplayOrder = 8
	sg.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	sg.ResetOnSpawn = false
	sg.Enabled = false
	sg.Parent = playerGui
	promptGui = sg
	-- After a capture the scare restores every gui as it was before, but the player has respawned away from the prompt
	sg:GetPropertyChangedSignal("Enabled"):Connect(function()
		if sg.Enabled and #shownPrompts == 0 then sg.Enabled = false end
	end)

	-- The whole prompt is the tap target
	local btn = Instance.new("TextButton")
	btn.Name = "Prompt"
	btn.Text = ""
	btn.AutoButtonColor = false
	btn.Selectable = false -- the gamepad button acts directly; it must not steal menu focus
	btn.BackgroundTransparency = 1
	btn.AutomaticSize = Enum.AutomaticSize.X
	btn.Size = UDim2.fromOffset(0, 60)
	btn.Parent = sg
	promptBtn = btn

	local scale = Instance.new("UIScale")
	scale.Name = "PromptScale"
	scale.Parent = btn
	promptScale = scale

	local row = Instance.new("UIListLayout")
	row.FillDirection = Enum.FillDirection.Horizontal
	row.VerticalAlignment = Enum.VerticalAlignment.Center
	row.SortOrder = Enum.SortOrder.LayoutOrder
	row.Padding = UDim.new(0, 14)
	row.Parent = btn

	local base = Instance.new("Frame")
	base.Name = "KeyBase"
	base.LayoutOrder = 1
	base.BackgroundTransparency = 1
	base.Parent = btn
	local well = Instance.new("Frame")
	well.Name = "Well"
	well.Position = UDim2.fromOffset(0, KEY_TRAVEL)
	well.Size = UDim2.new(1, 0, 1, -KEY_TRAVEL)
	well.BackgroundColor3 = P.Bg
	well.BorderSizePixel = 0
	well.Parent = base
	local wellCorner = Instance.new("UICorner")
	wellCorner.CornerRadius = UDim.new(0, 5)
	wellCorner.Parent = well
	local wellStroke = Instance.new("UIStroke")
	wellStroke.Color = P.Bg
	wellStroke.Thickness = 2
	wellStroke.Parent = well

	local cap = Instance.new("Frame")
	cap.Name = "KeyCap"
	cap.Size = UDim2.new(1, 0, 1, -KEY_TRAVEL)
	cap.BorderSizePixel = 0
	cap.ZIndex = 2
	cap.Parent = base
	local capCorner = Instance.new("UICorner")
	capCorner.CornerRadius = UDim.new(0, 5)
	capCorner.Parent = cap
	promptCap = cap

	local keyLbl = Instance.new("TextLabel")
	keyLbl.Name = "Key"
	keyLbl.BackgroundTransparency = 1
	keyLbl.Size = UDim2.fromScale(1, 1)
	UiTheme.ApplyHeader(keyLbl, 20, P.Bg)
	keyLbl.TextXAlignment = Enum.TextXAlignment.Center
	keyLbl.TextYAlignment = Enum.TextYAlignment.Center
	keyLbl.ZIndex = 3
	keyLbl.Parent = cap
	promptKeyLabel = keyLbl

	local keyImg = Instance.new("ImageLabel")
	keyImg.Name = "Glyph"
	keyImg.BackgroundTransparency = 1
	keyImg.AnchorPoint = Vector2.new(0.5, 0.5)
	keyImg.Position = UDim2.fromScale(0.5, 0.5)
	keyImg.Size = UDim2.fromOffset(28, 28)
	keyImg.ScaleType = Enum.ScaleType.Fit
	keyImg.ZIndex = 3
	keyImg.Parent = cap
	promptKeyImage = keyImg

	local col = Instance.new("Frame")
	col.Name = "Words"
	col.LayoutOrder = 2
	col.BackgroundTransparency = 1
	col.BackgroundColor3 = P.Bg
	col.BorderSizePixel = 0
	col.AutomaticSize = Enum.AutomaticSize.XY
	col.Parent = btn
	local colCorner = Instance.new("UICorner")
	colCorner.CornerRadius = UDim.new(0, 5)
	colCorner.Parent = col
	Instance.new("UIPadding").Parent = col
	local colList = Instance.new("UIListLayout")
	colList.SortOrder = Enum.SortOrder.LayoutOrder
	colList.Padding = UDim.new(0, 1)
	colList.Parent = col

	local function words(name: string, order: number): TextLabel
		local l = Instance.new("TextLabel")
		l.Name = name
		l.LayoutOrder = order
		l.BackgroundTransparency = 1
		l.AutomaticSize = Enum.AutomaticSize.XY
		l.TextXAlignment = Enum.TextXAlignment.Left
		l.TextStrokeColor3 = Color3.new(0, 0, 0)
		l.TextStrokeTransparency = 0.3
		l.Parent = col
		return l
	end
	local action = words("Action", 1)
	UiTheme.ApplyHeader(action, 22, P.Bone)
	promptAction = action
	local object = words("Object", 2)
	UiTheme.ApplyMono(object, 14, P.Bone)
	promptObject = object

	local ticks = Instance.new("Frame")
	ticks.Name = "HoldTicks"
	ticks.LayoutOrder = 3
	ticks.BackgroundTransparency = 1
	ticks.Size = UDim2.fromOffset(PROMPT_TICKS * 10, 9)
	ticks.Parent = col
	promptTickRow = ticks
	table.clear(promptTicks)
	for i = 1, PROMPT_TICKS do
		local tick = Instance.new("Frame")
		tick.Name = "Tick_" .. i
		tick.AnchorPoint = Vector2.new(0, 1)
		tick.Position = UDim2.new(0, (i - 1) * 10, 1, 0)
		tick.Size = UDim2.fromOffset(6, 5)
		tick.BorderSizePixel = 0
		tick.Parent = ticks
		table.insert(promptTicks, tick)
	end
	promptLitTicks = -1
	lightPromptTicks(0)
	setPromptKeyDown(false)

	local function fitPrompt()
		local cam = workspace.CurrentCamera
		if not (cam and promptScale) then return end
		local vp = cam.ViewportSize
		promptScale.Scale = math.clamp(math.min(vp.X / 1280, vp.Y / 720), 0.85, 1.5) -- 60 * 0.85 = 51 px tap height
	end
	fitPrompt()
	local cam = workspace.CurrentCamera
	if cam then cam:GetPropertyChangedSignal("ViewportSize"):Connect(fitPrompt) end

	-- Tap or click drives the same hold the key does
	local pressing: ProximityPrompt? = nil
	local pressInput: InputObject? = nil
	local function release()
		if pressing then
			pressing:InputHoldEnd()
			pressing, pressInput = nil, nil
		end
	end
	btn.InputBegan:Connect(function(input: InputObject)
		if input.UserInputType ~= Enum.UserInputType.Touch and input.UserInputType ~= Enum.UserInputType.MouseButton1 then return end
		local prompt = shownPrompts[#shownPrompts]
		if not prompt or pressing then return end
		pressing, pressInput = prompt, input
		prompt:InputHoldBegin()
	end)
	UserInputService.InputEnded:Connect(function(input: InputObject)
		if input == pressInput then release() end
	end)

	local function adopt(inst: Instance)
		if inst:IsA("ProximityPrompt") then
			inst.Style = Enum.ProximityPromptStyle.Custom
		end
	end
	workspace.DescendantAdded:Connect(adopt)
	for _, d in ipairs(workspace:GetDescendants()) do
		adopt(d)
	end

	local watching: { [ProximityPrompt]: RBXScriptConnection } = {}
	ProximityPromptService.PromptShown:Connect(function(prompt: ProximityPrompt)
		if prompt.Style ~= Enum.ProximityPromptStyle.Custom then return end
		local at = table.find(shownPrompts, prompt)
		if at then table.remove(shownPrompts, at) end
		table.insert(shownPrompts, prompt)
		if not watching[prompt] then
			watching[prompt] = prompt.Changed:Connect(refreshPromptUi)
		end
		lightPromptTicks(0)
		setPromptKeyDown(false)
		refreshPromptUi()
	end)
	ProximityPromptService.PromptHidden:Connect(function(prompt: ProximityPrompt)
		local at = table.find(shownPrompts, prompt)
		if at then table.remove(shownPrompts, at) end
		if watching[prompt] then
			watching[prompt]:Disconnect()
			watching[prompt] = nil
		end
		if pressing == prompt then release() end
		if promptHoldPrompt == prompt then promptHoldPrompt = nil end
		lightPromptTicks(0)
		setPromptKeyDown(false)
		refreshPromptUi()
	end)
	ProximityPromptService.PromptButtonHoldBegan:Connect(function(prompt: ProximityPrompt)
		if prompt ~= shownPrompts[#shownPrompts] then return end
		promptHoldPrompt = prompt
		promptHoldStart = os.clock()
		setPromptKeyDown(true)
	end)
	ProximityPromptService.PromptButtonHoldEnded:Connect(function(prompt: ProximityPrompt)
		if prompt ~= promptHoldPrompt then return end
		promptHoldPrompt = nil
		lightPromptTicks(0)
		setPromptKeyDown(false)
	end)
	ProximityPromptService.PromptTriggered:Connect(function(prompt: ProximityPrompt)
		if prompt ~= shownPrompts[#shownPrompts] then return end
		promptHoldPrompt = nil
		lightPromptTicks(PROMPT_TICKS)
		setPromptKeyDown(true)
		task.delay(0.16, function()
			if promptHoldPrompt then return end
			lightPromptTicks(0)
			setPromptKeyDown(false)
		end)
	end)

	RunService.RenderStepped:Connect(function()
		local prompt = promptHoldPrompt
		if prompt and prompt.HoldDuration > 0 then
			local frac = (os.clock() - promptHoldStart) / prompt.HoldDuration
			lightPromptTicks(math.clamp(math.floor(frac * PROMPT_TICKS), 0, PROMPT_TICKS))
		end
	end)
end

function HudController.Init()
	local playerGui = localPlayer:WaitForChild("PlayerGui")
	lobbyGui = playerGui:WaitForChild("LobbyGui", 10) :: ScreenGui?
	hudGui = playerGui:WaitForChild("GameplayHudGui", 10) :: ScreenGui?
	endGui = playerGui:WaitForChild("EndScreenGui", 10) :: ScreenGui?
	fxGui = playerGui:WaitForChild("OverlayFxGui", 10) :: ScreenGui?

	if lobbyGui then
		local actions = lobbyGui:FindFirstChild("LobbyActions")
		local readyBtn = if actions then actions:FindFirstChild("Btn_Ready") :: TextButton? else nil
		if readyBtn then
			readyBtn.Visible = false
			if LobbyReadyRemote then
				readyBtn.Activated:Connect(function()
					AudioController.PlayUiClick(1.0)
					LobbyReadyRemote:FireServer()
				end)
			end
		end
		local gearHint = if actions then actions:FindFirstChild("GearHint") :: TextLabel? else nil
		if gearHint then
			lobbyGearHintLabel = gearHint
			gearHint.Text = "Walk into a lift to queue  |  [F] Flashlight, [Shift] Sprint, [C] Crouch, [E] Lockers"
		end
		buildDescentLiftsPanel()
		local backMenuBtn = lobbyGui:FindFirstChild("Btn_BackMenu", true) :: TextButton?
		if backMenuBtn then
			backMenuBtn.Activated:Connect(function()
				AudioController.PlayUiClick(0.9)
				MenuActionRemote:FireServer("ReturnToMenu")
				if onReturnMenuCb then onReturnMenuCb() end
			end)
		end
		local lobbyShopBtn = lobbyGui:FindFirstChild("Btn_LobbyShop", true) :: TextButton?
		if lobbyShopBtn then
			lobbyShopBtn.Activated:Connect(function()
				AudioController.PlayUiClick(1.0)
				if onOpenStoreTabCb then onOpenStoreTabCb("STORE") end
			end)
		end
		local lobbyLoadoutBtn = lobbyGui:FindFirstChild("Btn_LobbyLoadout", true) :: TextButton?
		if lobbyLoadoutBtn then
			lobbyLoadoutBtn.Activated:Connect(function()
				AudioController.PlayUiClick(1.0)
				if onOpenStoreTabCb then onOpenStoreTabCb("LOADOUT") end
			end)
		end
		local lobbyPhantomBtn = lobbyGui:FindFirstChild("Btn_LobbyPhantom", true) :: TextButton?
		if lobbyPhantomBtn then
			lobbyPhantomBtn.Activated:Connect(function()
				AudioController.PlayUiClick(1.0)
				if onOpenStoreTabCb then onOpenStoreTabCb("PHANTOM") end
			end)
		end
	end

	if hudGui then
		local exitBtn = hudGui:FindFirstChild("Btn_ExitHide") :: TextButton?
		if exitBtn then
			exitBtn.Activated:Connect(function()
				AudioController.PlayUiClick(1.05)
				HideRequestRemote:FireServer("Exit")
			end)
		end

		local specPanel = hudGui:FindFirstChild("SpectatorPanel")
		if specPanel then
			local prevBtn = specPanel:FindFirstChild("Btn_Prev") :: TextButton?
			local nextBtn = specPanel:FindFirstChild("Btn_Next") :: TextButton?
			if prevBtn then
				prevBtn.Activated:Connect(function()
					AudioController.PlayUiClick(0.95)
					applySpectatorTarget(-1)
				end)
			end
			if nextBtn then
				nextBtn.Activated:Connect(function()
					AudioController.PlayUiClick(1.05)
					applySpectatorTarget(1)
				end)
			end
			local hauntBtn = specPanel:FindFirstChild("Btn_Haunt") :: TextButton?
			if hauntBtn then
				hauntBtn.Activated:Connect(function()
					AudioController.PlayUiClick(1.0)
					if onOpenStoreTabCb then onOpenStoreTabCb("PHANTOM") end
				end)
			end
		end

		local bl = hudGui:FindFirstChild("BottomLeftHud")
		local hb = hudGui:FindFirstChild("Hotbar") or (if bl then bl:FindFirstChild("Hotbar") else nil)
		if hb then
			local fSlot = hb:FindFirstChild("Slot_Flashlight") :: TextButton?
			if fSlot then
				fSlot.Activated:Connect(function()
					if onFlashlightTapCb then onFlashlightTapCb() end
				end)
			end
			local tSlot = hb:FindFirstChild("Slot_Tuner") :: TextButton?
			if tSlot then
				tSlot.Activated:Connect(function()
					if onTunerTapCb then onTunerTapCb() end
				end)
			end
			local lSlot = hb:FindFirstChild("Slot_Lure") :: TextButton?
			if lSlot then
				lSlot.Activated:Connect(function()
					if onLureTapCb then onLureTapCb() end
				end)
			end
		end
	end

	if endGui then
		local card = endGui:FindFirstChild("EndCard") :: Frame?
		local retBtn = if card then card:FindFirstChild("Btn_ReturnLobby") :: TextButton? else nil
		if card then
			UiTheme.ApplyPaper(card, { stamp = "SURVIVED", cornerRadius = 2, styleDescendants = false })
			-- 430 units is taller than a landscape phone; UiScaleController fits it below the top bar on touch
			card:SetAttribute("RZ_FitSafeArea", true)
		end
		if retBtn then
			UiTheme.ApplyButton(retBtn, nil, { variant = "primary", fontFace = UiTheme.FontFaces.Button })
			retBtn.Activated:Connect(function()
				AudioController.PlayUiClick(1.0)
				MenuActionRemote:FireServer("ReturnToLobby")
				HudController.SetMode("Lobby")
			end)
		end
		UiTheme.ApplySelectionStyle(endGui)
	end

	-- Hold [H] to inspect the controls hint panel at any time during gameplay
	UserInputService.InputBegan:Connect(function(input: InputObject, gp: boolean)
		if gp or UserInputService:GetFocusedTextBox() then return end
		if input.KeyCode == Enum.KeyCode.H and currentHudMode == "Gameplay" then
			controlsKeyHeld = true
			controlsKeyHintDismissed = true
			refreshConditionalHudVisibility()
		end
	end)
	UserInputService.InputEnded:Connect(function(input: InputObject)
		if input.KeyCode == Enum.KeyCode.H then
			controlsKeyHeld = false
			refreshConditionalHudVisibility()
		end
	end)
	UserInputService.WindowFocusReleased:Connect(function()
		if controlsKeyHeld then
			controlsKeyHeld = false
			refreshConditionalHudVisibility()
		end
	end)

	localPlayer:GetAttributeChangedSignal("Hidden"):Connect(updateHideAndSpectatorUI)
	localPlayer:GetAttributeChangedSignal("Spectating"):Connect(updateHideAndSpectatorUI)
	localPlayer:GetAttributeChangedSignal("RZ_SpectateTopBusy"):Connect(refreshConditionalHudVisibility)
	localPlayer:GetAttributeChangedSignal("InMenu"):Connect(refreshConditionalHudVisibility)

	local function refreshPhantomBadges()
		local tok = tonumber(localPlayer:GetAttribute("PhantomTokens")) or 0
		if lobbyGui then
			local b = lobbyGui:FindFirstChild("Btn_LobbyPhantom", true)
			local lbl = if b then b:FindFirstChild("Label") :: TextLabel? else nil
			if lbl then
				lbl.Text = string.format("HAUNT (%d)", tok)
			end
		end
		if hudGui then
			local sp = hudGui:FindFirstChild("SpectatorPanel")
			local hb = if sp then sp:FindFirstChild("Btn_Haunt") else nil
			local lbl = if hb then hb:FindFirstChild("Label") :: TextLabel? else nil
			if lbl then
				lbl.Text = string.format("HAUNT (%d)", tok)
			end
		end
	end
	localPlayer:GetAttributeChangedSignal("PhantomTokens"):Connect(refreshPhantomBadges)
	localPlayer:GetAttributeChangedSignal("LureStock"):Connect(refreshLureStockUi)
	localPlayer:GetAttributeChangedSignal("CarryingOverrideKey"):Connect(function()
		refreshKeyItemSlotUi()
		if localPlayer:GetAttribute("CarryingOverrideKey") == true and currentActNum == 2 then
			local h = computeObjectiveStepHint(2, false)
			lastObjectiveHintKey = h
			showObjectiveStepHint(h, true)
		end
	end)
	localPlayer:GetAttributeChangedSignal("CarryingFuse"):Connect(function()
		refreshKeyItemSlotUi()
		if tostring(localPlayer:GetAttribute("CarryingFuse") or "") ~= "" and currentActNum == 1 then
			local h = computeObjectiveStepHint(1, false)
			lastObjectiveHintKey = h
			showObjectiveStepHint(h, true)
		end
	end)
	localPlayer:GetAttributeChangedSignal("Lives"):Connect(syncHeartsToAttributes)
	localPlayer:GetAttributeChangedSignal("MaxLives"):Connect(syncHeartsToAttributes)
	localPlayer:GetAttributeChangedSignal("Invulnerable"):Connect(refreshLivesPanelStyle)
	localPlayer:GetAttributeChangedSignal("InMatch"):Connect(function()
		if descentLiftsPanel then
			descentLiftsPanel.Visible = (workspace:GetAttribute("RZ_ServerRole") ~= "Match")
				and (localPlayer:GetAttribute("InMatch") ~= true)
		end
	end)
	workspace:GetAttributeChangedSignal("RZ_ServerRole"):Connect(function()
		local isMatchServer = workspace:GetAttribute("RZ_ServerRole") == "Match"
		if isMatchServer and lobbyGui then
			lobbyGui.Enabled = false
		end
		if descentLiftsPanel then
			descentLiftsPanel.Visible = (not isMatchServer) and (localPlayer:GetAttribute("InMatch") ~= true)
		end
	end)
	Shared:GetAttributeChangedSignal("Difficulty"):Connect(syncHeartsToAttributes)
	Shared:GetAttributeChangedSignal("MatchState"):Connect(refreshLivesPanelStyle)

	ensureSubtitleUi()
	ensureObjectiveHintAndControlsUi()
	ensureLivesUi()
	syncHeartsToAttributes()
	refreshPhantomBadges()
	refreshLureStockUi()
	refreshKeyItemSlotUi()
	buildPromptUi(playerGui)

	-- Watch Challenge, Store, and Menu ScreenGuis to hide HUD hints, toasts, and controls when open
	for _, ch in ipairs(playerGui:GetChildren()) do
		watchModalGui(ch)
	end
	playerGui.ChildAdded:Connect(function(ch)
		watchModalGui(ch)
		if ch.Name == "TouchGui" and currentInputMode == "Touch" then
			task.delay(0.15, syncCasTouchButtons)
		end
	end)
	playerGui.ChildRemoved:Connect(function(ch)
		if ch:IsA("ScreenGui") and watchedModalGuis[ch] then
			watchedModalGuis[ch]:Disconnect()
			watchedModalGuis[ch] = nil
			refreshConditionalHudVisibility()
		end
	end)

	UiTheme.OnPreferredInputChanged(applyInputModeLayout, true)

	local llRemote = LifeLostRemote or Remotes:FindFirstChild("LifeLost")
	if llRemote and llRemote:IsA("RemoteEvent") then
		llRemote.OnClientEvent:Connect(handleLifeLostEvent)
	end

	if LobbyStateRemote then
		LobbyStateRemote.OnClientEvent:Connect(function(payload: any)
			if typeof(payload) ~= "table" then return end
			if onLobbyPayloadCb then
				onLobbyPayloadCb(tostring(payload.squadCode or "RZ-0000"), payload.isPublic == true, tostring(payload.difficulty or "Standard"))
			end

			if not lobbyGui then return end

			local actions = lobbyGui:FindFirstChild("LobbyActions")
			local readyBtn = if actions then actions:FindFirstChild("Btn_Ready") :: TextButton? else nil
			if readyBtn then
				readyBtn.Visible = false
			end

			local cdBanner = lobbyGui:FindFirstChild("CountdownBanner") :: Frame?
			local cdTxt = if cdBanner then cdBanner:FindFirstChild("CountdownText") :: TextLabel? else nil
			if cdBanner and cdTxt then
				local cd = tonumber(payload.countdown) or 0
				if payload.state == "Countdown" and cd > 0 then
					cdBanner.Visible = true
					cdTxt.Text = string.format("DESCENT IN %d", cd)
					if cd <= 3 and cd ~= lastCountdownBeep then
						lastCountdownBeep = cd
						AudioController.PlayCountdownBeep(cd)
					end
				else
					cdBanner.Visible = false
					lastCountdownBeep = -1
				end
			end
		end)
	end

	ObjectiveStateRemote.OnClientEvent:Connect(function(payload: any)
		if typeof(payload) ~= "table" then return end
		local actNum = tonumber(payload.act) or 1
		if actNum ~= lastShownAct and actNum >= 1 then
			lastShownAct = actNum
			if actNum == 2 then
				act2StepState = "read"
				act2StepStation = ""
			else
				HudController.ClearRoutingCode(false)
			end
			HudController.ShowActCard(tostring(payload.title or ""), tostring(payload.subtitle or ""), 3.6)
			if actNum == 1 then
				blindTipToken += 1
				local bTok = blindTipToken
				-- Single queue: enqueue blind-echo tip once (no overlapping BlindEchoTipBanner)
				task.delay(0.8, function()
					if blindTipToken ~= bTok then return end
					local tipBody: string
					if currentInputMode == "Touch" then
						tipBody = "The Echo is blind. It hunts by sound. Tap CROUCH to move silently."
					elseif currentInputMode == "Gamepad" then
						tipBody = "The Echo is blind. It hunts by sound. Press [B] to crouch silently."
					else
						tipBody = string.format(
							"The Echo is blind. It hunts by sound. Press [%s] to crouch silently.",
							UiTheme.GetKeyLabel(Enum.KeyCode.C)
						)
					end
					enqueueToast({
						speaker = "TACTICAL:",
						body = tipBody,
						tone = "danger",
						duration = 7.5,
						typewriter = true,
						onStart = nil,
					}, false)
					task.delay(2.6, function()
						if blindTipToken == bTok then
							AudioController.PlayKey("NarratorEchoBlindTip", 1.0, 0.95)
						end
					end)
				end)
			end
			local narratorKey = "NarratorAct" .. tostring(actNum)
			AudioController.PlayKey(narratorKey, 1.0, 0.92)
			if actNum == 2 then
				AudioController.PlayOneShot("BassRumble", 0.8, 0.8)
			elseif actNum == 3 then
				AudioController.PlayKey("SoundproofDoorUnlock", 0.95, 0.82)
			end
		end

		if payload.radioMessage and payload.radioMessage ~= "" then
			HudController.ShowRadioCaption(tostring(payload.radioMessage), 6.5)
		end

		if not hudGui then return end
		currentActNum = actNum
		if actNum == 3 then
			act3EscapeTimer = tonumber(payload.escapeTimer) or 0
		else
			act3EscapeTimer = 0
		end
		if actTimerStartedAt == 0 then
			actTimerStartedAt = os.clock()
		end
		updateActTimerDisplay()

		local objPanel = hudGui:FindFirstChild("ObjectivePanel")
		if objPanel then
			local actH = objPanel:FindFirstChild("ActHeader", true) :: TextLabel?
			local objT = objPanel:FindFirstChild("ObjectiveText", true) :: TextLabel?
			local meta = objPanel:FindFirstChild("MetaRow", true) :: TextLabel?
			if actH then
				actH.Text = sanitizeUiText(tostring(payload.title or ""))
			end

			local rawObj = sanitizeUiText(tostring(payload.objectiveText or ""))
			local objChanged = (rawObj ~= lastObjectiveTextKey)
			if objT then
				renderObjective(objT, rawObj)
			end

			-- Show objective HINT paragraph for 8s only when objective or step hint changes
			local nextHint = computeObjectiveStepHint(actNum, payload.exitUnlocked == true, payload)
			if objChanged or nextHint ~= lastObjectiveHintKey then
				lastObjectiveTextKey = rawObj
				lastObjectiveHintKey = nextHint
				local isCarrying = (tostring(localPlayer:GetAttribute("CarryingFuse") or "") ~= "")
					or (localPlayer:GetAttribute("CarryingOverrideKey") == true)
				showObjectiveStepHint(nextHint, isCarrying)
			end

			if actNum == 3 then
				if payload.exitUnlocked == true or payload.corePurgeReady == true then
					if routingCodePanel then routingCodePanel.Visible = false end
				elseif typeof(payload.phaseOrderKnown) == "table" then
					updateAct3SequenceStrip(payload.phaseOrderKnown :: { string })
				end
			end
			if meta then
				local found = tonumber(payload.logsFound) or 0
				local total = tonumber(payload.logsTotal) or 3
				meta.Text = string.format("TAPES %d/%d", found, total)
				meta.TextColor3 = if found >= total then P.Signal else P.Muted
			end
		end
	end)

	AudioLogCollectedRemote.OnClientEvent:Connect(function(payload: any)
		if typeof(payload) ~= "table" then return end
		HudController.ShowTypewriterCaption(tostring(payload.title or "TAPE"), tostring(payload.transcript or ""), 9.5)
	end)

	ChaseCueRemote.OnClientEvent:Connect(function(payload: any)
		if typeof(payload) ~= "table" then return end
		local intensity = tonumber(payload.intensity) or 0
		local distort = tonumber(payload.resonatorDistortion) or 0
		local dist = tonumber(payload.distance) or 999
		local mimicDist = tonumber(payload.mimicDistance) or 999

		AudioController.UpdateChaseAudio(intensity, distort, dist)
		JumpscareController.PulseResonatorLights(distort)
		if onDistortionCb then
			onDistortionCb(distort, intensity, dist, mimicDist)
		end

		if typeof(payload.mimicPos) == "Vector3" then
			JumpscareController.SpawnMimic(payload.mimicPos, function()
				HudController.ShowRadioCaption("[SIGNAL] Phantom silhouette dissolved in your flashlight beam.", 3.5)
			end)
			HudController.ShowRadioCaption("[AUDIO ANOMALY] Distant voice echoing from the corridor...", 4.0)
		end
	end)

	JumpscareRemote.OnClientEvent:Connect(function(payload: any)
		JumpscareController.PlayScare(payload)
	end)

	MatchEndRemote.OnClientEvent:Connect(function(payload: any)
		if typeof(payload) ~= "table" then return end
		HudController.SetMode("Ending")
		if not endGui then return end
		local card = endGui:FindFirstChild("EndCard") :: Frame?
		if not card then return end

		local isDefeat = (payload.result == "Defeat")
		local logsFound = tonumber(payload.logsFound) or 0
		local logsTotal = tonumber(payload.logsTotal) or 3
		local stampText = if isDefeat
			then "FAILED"
			elseif logsFound >= logsTotal then "RECOVERED"
			else "SURVIVED"

		-- Paper Archive post-match report with stamp + single analog intro glitch
		UiTheme.ApplyPaper(card, {
			stamp = stampText,
			cornerRadius = 2,
			styleDescendants = false,
		})
		UiTheme.PlayGlitch(card, 0.25)

		local tLbl = card:FindFirstChild("EndTitle") :: TextLabel?
		local sLbl = card:FindFirstChild("EndSummary") :: TextLabel?
		local stLbl = card:FindFirstChild("EndStats") :: TextLabel?
		if tLbl then
			tLbl.Text = sanitizeUiText(tostring(payload.endingTitle or "ROUND COMPLETE"))
			tLbl.FontFace = UiTheme.FontFaces.Typewriter
			tLbl.TextColor3 = P.Ink
		end
		if sLbl then
			sLbl.Text = sanitizeUiText(tostring(payload.endingSummary or ""))
			sLbl.FontFace = UiTheme.FontFaces.Typewriter
			sLbl.TextColor3 = P.Ink
		end
		if stLbl then
			local survList = if typeof(payload.survivors) == "table" and #payload.survivors > 0
				then table.concat(payload.survivors, ", ")
				else "None"
			local mins = math.floor((tonumber(payload.durationSec) or 0) / 60)
			local secs = (tonumber(payload.durationSec) or 0) % 60
			stLbl.FontFace = UiTheme.FontFaces.Typewriter
			stLbl.TextColor3 = P.Ink
			stLbl.Text = string.format(
				"SURVIVORS (%d/%d): %s\nFIELD TAPES RECOVERED: %d/%d\nELAPSED TIME: %02d:%02d",
				if typeof(payload.survivors) == "table" then #payload.survivors else 0,
				tonumber(payload.totalPlayers) or 1,
				survList,
				logsFound,
				logsTotal,
				mins,
				secs
			)
		end

		local retBtn = card:FindFirstChild("Btn_ReturnLobby") :: TextButton?
		if retBtn then
			UiTheme.ApplyButton(retBtn, nil, { variant = "primary", fontFace = UiTheme.FontFaces.Button })
			if UiTheme.GetPreferredInput() == "Gamepad" then
				pcall(function() GuiService.SelectedObject = retBtn end)
			end
		end
	end)
end

return HudController
