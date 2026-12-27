--!strict
-- StarterPlayerScripts.RZ_Client.QueueController
-- Client-side lobby queue lifts:
-- - High-contrast SurfaceGui screens on each lift (readable at 25+ studs) + Mode/Difficulty tags
-- - Optional QueueHall StatusBoard SurfaceGui listing all 6 lifts live
-- - Local hydraulic door tweens + positional hall audio (hum, ding, door clank/creak, launch alarm)
-- - CabLight & lc_lightpanel blinking red warning during Launching (zero camera shake)
-- - Queue HUD with active LEAVE button, Private lift code + host difficulty toggle
-- - Denied player 4-char code entry box & Roblox party invite prompt ([J] / tap JOIN)
-- - Studio & Live Teleporting fade-to-black with clean fade-back-in on match start
-- - Adaptive PreferredInput hints & HudController DESCENT LIFTS overview sync

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local UiTheme = require(Shared:WaitForChild("UiTheme"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")

local AudioController = require(script.Parent:WaitForChild("AudioController"))
local HudController = require(script.Parent:WaitForChild("HudController"))

local QueueController = {}

local localPlayer = Players.LocalPlayer
local LEAVE_KEY = Enum.KeyCode.Q
local LEAVE_GAMEPAD_KEY = Enum.KeyCode.DPadDown
local JOIN_INVITE_KEY = Enum.KeyCode.J
local JOIN_INVITE_GAMEPAD_KEY = Enum.KeyCode.DPadUp

local DOOR_TWEEN_INFO = TweenInfo.new(1.2, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)
local FADE_FALLBACK_SEC = 15.0
local ACTION_DEBOUNCE_SEC = 0.35
local CODE_WALK_AWAY_DIST = 22

local CAB_WARM_COLOR = Color3.fromRGB(255, 214, 160)
local CAB_ALERT_BRIGHT = Color3.fromRGB(255, 42, 36)
local CAB_ALERT_DIM = Color3.fromRGB(130, 18, 16)
local CAB_TELEPORT_RED = Color3.fromRGB(205, 36, 30)
local PANEL_ALERT_DIM = Color3.fromRGB(92, 18, 16)

type PipRef = {
	frame: Frame,
	stroke: UIStroke,
}

type BoardRowRef = {
	row: Frame,
	stroke: UIStroke,
	nameLbl: TextLabel,
	tagBg: Frame,
	tagStroke: UIStroke,
	tagLock: Frame,
	tagLbl: TextLabel,
	countLbl: TextLabel,
	statusLbl: TextLabel,
}

type CodeTileRef = {
	frame: Frame,
	stroke: UIStroke,
	label: TextLabel,
}

type RoomEntry = {
	model: Model,
	roomIndex: number,
	screenPart: BasePart?,
	surfaceGui: SurfaceGui?,
	panelStroke: UIStroke?,
	divider: Frame?,
	displayNameLabel: TextLabel?,
	modeTagBg: Frame?,
	modeTagStroke: UIStroke?,
	modeTagLock: Frame?,
	modeTagLabel: TextLabel?,
	countLabel: TextLabel?,
	statusDot: Frame?,
	statusLabel: TextLabel?,
	pipsRow: Frame?,
	pips: { PipRef },
	builtMaxPlayers: number,
	doorL: BasePart?,
	doorR: BasePart?,
	openL: CFrame?,
	closedL: CFrame?,
	openR: CFrame?,
	closedR: CFrame?,
	doorsClosed: boolean,
	tweenL: Tween?,
	tweenR: Tween?,
	exitPoint: BasePart?,
	cabLampAnchor: BasePart?,
	cabLight: PointLight?,
	cabLightBaseBrightness: number,
	cabLightPanel: BasePart?,
	launchAlarmSound: Sound?,
	conns: { RBXScriptConnection },
}

type PrivateRoomInfo = {
	code: string,
	isHost: boolean,
	difficulty: string,
}

local roomsByIndex: { [number]: RoomEntry } = {}
local roomsByModel: { [Model]: RoomEntry } = {}
local queueHallRef: Instance? = nil
local dressingFolderRef: Instance? = nil

-- Remotes (resolved defensively as server may create them late)
local queueLeaveRemote: RemoteEvent? = nil
local queueJoinCodeRemote: RemoteEvent? = nil
local queueSetDifficultyRemote: RemoteEvent? = nil
local queueAcceptInviteRemote: RemoteEvent? = nil
local boundQueueInfoRemote: RemoteEvent? = nil

-- Debounce / audio / state trackers
local lastLeaveAt = 0
local lastDifficultyAt = 0
local lastJoinCodeAt = 0
local lastAcceptInviteAt = 0
local lastHudBeep = -1
local lastCountdownPop = -1
local lastQueuedRoomIdx = 0

-- Private lift state
local privateInfoByRoom: { [number]: PrivateRoomInfo } = {}
local codeEntryVisible = false
local codeEntryRoomIdx = 0
local codeSuccessToken = 0

-- Hall ambient audio refs
local hallHumAttachment: Attachment? = nil
local hallHumSound: Sound? = nil
local hallCentroid: Vector3? = nil

-- Big StatusBoard SurfaceGui refs
local statusBoardGui: SurfaceGui? = nil
local statusBoardPart: BasePart? = nil
local statusBoardRows: { [number]: BoardRowRef } = {}
local statusBoardEmptyLbl: TextLabel? = nil
local statusBoardRowsBox: Frame? = nil

-- Queue HUD refs (all live inside RZ_QueueGui, registered with UiScaleController)
local queueGui: ScreenGui? = nil
local hudPanel: Frame? = nil
local hudStroke: UIStroke? = nil
local hudDot: Frame? = nil
local hudInfoLabel: TextLabel? = nil
local hudCountLabel: TextLabel? = nil
local hudPipsRow: Frame? = nil
local hudHelpLabel: TextLabel? = nil
local hudCountdownLabel: TextLabel? = nil
local hudLeaveBtn: TextButton? = nil
local hudLeaveContent: Frame? = nil
local hudLeaveKeycap: Frame? = nil
local hudLeaveKeycapLabel: TextLabel? = nil
local hudLeaveTextLabel: TextLabel? = nil
local hudLeaveTouchIcon: ImageLabel? = nil
local hudPrivateToggleBtn: TextButton? = nil
local hudPrivateToggleLabel: TextLabel? = nil
local hudPrivateRow: Frame? = nil
local hudCodeLabel: TextLabel? = nil
local hudCodeTiles: { CodeTileRef } = {}
local hudDiffBtn: TextButton? = nil
local hudDiffLabel: TextLabel? = nil
local privateDetailsExpanded = true

-- Collapsible LobbyGui state (fewer simultaneous panels; secondary info appears on demand)
local lobbyTipsExpanded = false
local liftsUserCollapsed = false
local liftsCollapseDefaulted = false -- phones start with the lifts list folded (it covers the thumbstick)
local liftsScanCompleted = false
local lobbyGearHintRef: TextLabel? = nil
local lobbyTipsToggleBtn: TextButton? = nil
local lobbyLiftsPanelRef: Frame? = nil
local lobbyLiftsRowsRef: Frame? = nil
local lobbyEmptyLiftsLbl: TextLabel? = nil
local lobbyToggleLiftsBtn: TextButton? = nil

-- Code Entry Box refs (inside RZ_QueueGui)
local codePanel: Frame? = nil
local codeTitleLabel: TextLabel? = nil
local codeTextBox: TextBox? = nil
local codeInputTiles: { CodeTileRef } = {}
local codeFeedbackLabel: TextLabel? = nil
local codeFeedbackStroke: UIStroke? = nil

-- Party Invite Prompt refs (inside RZ_QueueGui)
local partyPanel: Frame? = nil
local partyPromptLabel: TextLabel? = nil
local partyJoinBtn: TextButton? = nil
local partyJoinContent: Frame? = nil
local partyJoinKeycap: Frame? = nil
local partyJoinKeycapLabel: TextLabel? = nil
local partyJoinTextLabel: TextLabel? = nil
local partyJoinTouchIcon: ImageLabel? = nil

-- Lobby guide refs (inside RZ_QueueGui): one line that says where the lifts are until the player reaches one
local guidePanel: Frame? = nil
local guideTitle: TextLabel? = nil
local guideSub: TextLabel? = nil
local faceHallToken = 0

-- Full-screen teleport fade refs (unscaled, IgnoreGuiInset = true)
local fadeGui: ScreenGui? = nil
local fadeBackdrop: Frame? = nil
local fadeDivider: Frame? = nil
local fadeTitle: TextLabel? = nil
local fadeSub: TextLabel? = nil
local fadeActive = false
local fadeToken = 0

-- === Helpers ===
local function isMatchServer(): boolean
	return workspace:GetAttribute("RZ_ServerRole") == "Match"
end

local function isInMatchOrNotLobby(): boolean
	if isMatchServer() then return true end
	if localPlayer:GetAttribute("InMatch") == true then return true end
	local st = tostring(Shared:GetAttribute("MatchState") or "Lobby")
	return st ~= "Lobby"
end

local function isLobbyActiveForLocalPlayer(): boolean
	if isInMatchOrNotLobby() then return false end
	if localPlayer:GetAttribute("InMenu") == true then return false end
	return true
end

local function getRoomIndexAttr(room: Model): number
	local idx = tonumber(room:GetAttribute("RoomIndex"))
	if idx and idx >= 1 then
		return math.floor(idx)
	end
	local parsed = tonumber(string.match(room.Name, "(%d+)$"))
	return if parsed and parsed >= 1 then math.floor(parsed) else 0
end

local function getDefaultLiftSpec(idx: number): (string, string, number)
	-- Planned defaults: 1 Solo/Standard (max 1), 2-3 Public/Standard, 4-5 Public/Hardcore, 6 Private/Standard
	if idx == 1 then
		return "Solo", "Standard", 1
	elseif idx == 4 or idx == 5 then
		return "Public", "Hardcore", Config.MaxPlayers
	elseif idx == 6 then
		return "Private", "Standard", Config.MaxPlayers
	else
		return "Public", "Standard", Config.MaxPlayers
	end
end

local function getRoomAttributes(room: Model): (string, string, number, number, number, string, string, number)
	local idx = getRoomIndexAttr(room)
	local defMode, defDiff, defMax = getDefaultLiftSpec(idx)

	local displayName = tostring(room:GetAttribute("DisplayName") or string.format("LIFT %02d", idx))
	local state = tostring(room:GetAttribute("State") or "Idle")
	local count = math.max(0, math.floor(tonumber(room:GetAttribute("Count")) or 0))

	local rawMode = room:GetAttribute("Mode")
	local mode = if typeof(rawMode) == "string" and rawMode ~= "" then rawMode else defMode

	local rawDiff = room:GetAttribute("Difficulty")
	local difficulty = if typeof(rawDiff) == "string" and rawDiff ~= "" then rawDiff else defDiff

	local rawMax = tonumber(room:GetAttribute("MaxPlayers"))
	local maxPlayers = math.clamp(math.floor(rawMax or defMax), 1, 8)
	local countdown = math.max(0, math.floor(tonumber(room:GetAttribute("Countdown")) or 0))
	local hostUserId = math.floor(tonumber(room:GetAttribute("HostUserId")) or 0)

	return displayName, state, count, maxPlayers, countdown, mode, difficulty, hostUserId
end

local function getDisplayNameForRoom(roomIdx: number): string
	local entry = roomsByIndex[roomIdx]
	if entry then
		local displayName = getRoomAttributes(entry.model)
		return string.upper(displayName)
	end
	return string.format("LIFT %02d", roomIdx)
end

local function getKeyString(keyCode: Enum.KeyCode, fallback: string): string
	local str = UiTheme.GetKeyLabel(keyCode)
	if str == "" then
		return fallback
	end
	return str
end

local function isCountdownCritical(state: string, countdown: number): boolean
	return state == "Teleporting"
		or state == "Launching"
		or (state == "Filling" and countdown > 0 and countdown <= 5)
end

local function formatStatusAndColors(state: string, countdown: number): (string, Color3, Color3)
	-- Facility Terminal v3: Signal while filling; DangerText (text) / Danger (stroke/fill) ONLY in last 5s / Launching / Teleporting
	if state == "Filling" then
		local txt = if countdown > 0 then string.format("DESCENT IN %ds", countdown) else "BOARDING"
		if countdown > 0 and countdown <= 5 then
			return txt, UiTheme.Palette.DangerText, UiTheme.Palette.Danger
		end
		return txt, UiTheme.Palette.Signal, UiTheme.Palette.Signal
	elseif state == "Launching" then
		local txt = if countdown > 0 then string.format("SEALING (%ds)", countdown) else "SEALING"
		return txt, UiTheme.Palette.DangerText, UiTheme.Palette.Danger
	elseif state == "Teleporting" then
		return "DESCENDING...", UiTheme.Palette.DangerText, UiTheme.Palette.Danger
	else
		return "WALK UP TO HOST", UiTheme.Palette.Bone, UiTheme.Palette.Stroke
	end
end

local function formatCompactStatus(state: string, countdown: number): (string, Color3)
	if state == "Filling" then
		local txt = if countdown > 0 then string.format("00:%02d", countdown) else "BOARDING"
		local col = if countdown > 0 and countdown <= 5
			then UiTheme.Palette.DangerText
			else UiTheme.Palette.Signal
		return txt, col
	elseif state == "Launching" then
		return if countdown > 0 then string.format("SEAL %ds", countdown) else "SEALING", UiTheme.Palette.DangerText
	elseif state == "Teleporting" then
		return "DESCENDING", UiTheme.Palette.DangerText
	else
		return "FREE", UiTheme.Palette.Muted
	end
end

local function formatHudCountdown(state: string, countdown: number, count: number): (string, Color3)
	if state == "Filling" then
		if countdown > 0 then
			local col = if countdown <= 5 then UiTheme.Palette.DangerText else UiTheme.Palette.Signal
			return string.format("00:%02d", countdown), col
		end
		return "BOARDING", UiTheme.Palette.Signal
	elseif state == "Launching" then
		local txt = if countdown > 0 then string.format("00:%02d", countdown) else "SEALING"
		return txt, UiTheme.Palette.DangerText
	elseif state == "Teleporting" then
		return "00:00", UiTheme.Palette.DangerText
	else
		return if count <= 0 then "QUEUE EMPTY" else "STANDBY", UiTheme.Palette.Muted
	end
end

-- One plain sentence under the queue row: what happens next, and who has to act
local function getQueueHelpText(state: string, countdown: number, isHost: boolean, short: boolean): string
	if state == "Launching" then
		return "Doors are sealing. Last chance to leave."
	elseif state == "Filling" and countdown > 0 then
		return "The lift drops when the timer hits zero."
	elseif isHost and short then
		return "You host. START when ready."
	elseif isHost then
		return "You are the host. Press START, alone or with a crew."
	end
	return if short then "Waiting for the host." else "Waiting for the host to start the descent."
end

local function getModeTagVisuals(mode: string, difficulty: string): (string, Color3, Color3, Color3, boolean)
	-- Returns (text, fillColor, borderColor, textColor, showLockIcon) in Facility Terminal v3 base layer
	if mode == "Solo" then
		return "SOLO", UiTheme.Palette.Bg, UiTheme.Palette.Signal, UiTheme.Palette.Signal, false
	elseif mode == "Private" then
		if difficulty == "Hardcore" then
			return "FRIENDS · HC", UiTheme.Palette.Bg, UiTheme.Palette.Danger, UiTheme.Palette.DangerText, true
		end
		return "FRIENDS", UiTheme.Palette.Bg, UiTheme.Palette.Bone, UiTheme.Palette.Bone, true
	elseif difficulty == "Hardcore" then
		return "HARDCORE", UiTheme.Palette.Bg, UiTheme.Palette.Danger, UiTheme.Palette.DangerText, false
	else
		return "STANDARD", UiTheme.Palette.Bg, UiTheme.Palette.Stroke, UiTheme.Palette.Muted, false
	end
end

local function getLocalHrpPosition(): Vector3?
	local char = localPlayer.Character
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
	if hrp and hrp:IsA("BasePart") then
		return hrp.Position
	end
	return nil
end

local function getRoomReferencePosition(entry: RoomEntry): Vector3?
	local refPart = entry.exitPoint or entry.screenPart or entry.doorL or entry.doorR
	if refPart then
		return refPart.Position
	end
	local pivot = entry.model:GetPivot()
	return pivot.Position
end

local function isLocalPlayerNearRoom(entry: RoomEntry, maxDist: number): boolean
	local queuedIdx = math.floor(tonumber(localPlayer:GetAttribute("RZ_QueueRoom")) or 0)
	if queuedIdx == entry.roomIndex and queuedIdx > 0 then
		return true
	end
	local hrpPos = getLocalHrpPosition()
	local refPos = getRoomReferencePosition(entry)
	if hrpPos and refPos then
		return (hrpPos - refPos).Magnitude <= maxDist
	end
	return false
end

local function getSoundGroupForBus(busName: string): SoundGroup?
	local master = SoundService:FindFirstChild("RZ_Master")
	if not (master and master:IsA("SoundGroup")) then return nil end
	local grp = master:FindFirstChild(busName)
	return if grp and grp:IsA("SoundGroup") then grp else master
end

-- === Refined Button Hover Audio Helper ===
local function bindButtonHoverAudio(btn: GuiButton)
	if btn:GetAttribute("RZ_QueueHoverAudioBound") == true then
		return
	end
	btn:SetAttribute("RZ_QueueHoverAudioBound", true)
	btn.MouseEnter:Connect(function()
		if btn.Active then
			AudioController.PlayUiHover()
		end
	end)
end

-- === Keycap-Styled Single Character Tile (for Private Code display & entry) ===
local function makeCodeCharTile(parent: Instance, index: number, widthPx: number, heightPx: number, textSize: number, zIndex: number): CodeTileRef
	local cap = UiTheme.MakeKeycap(parent, "-")
	cap.Name = "CodeChar_" .. tostring(index)
	cap.LayoutOrder = index
	cap.AutomaticSize = Enum.AutomaticSize.None
	cap.Size = UDim2.fromOffset(widthPx, heightPx)
	cap.ZIndex = zIndex

	local sizeCon = cap:FindFirstChildOfClass("UISizeConstraint")
	if sizeCon then
		sizeCon.MinSize = Vector2.new(widthPx, heightPx)
	end
	local pad = cap:FindFirstChildOfClass("UIPadding")
	if pad then
		pad.PaddingLeft = UDim.new(0, 0)
		pad.PaddingRight = UDim.new(0, 0)
	end
	local corner = cap:FindFirstChildOfClass("UICorner")
	if corner then
		corner.CornerRadius = UDim.new(0, 2)
	end

	local stroke = cap:FindFirstChildOfClass("UIStroke") :: UIStroke
	local lbl = cap:FindFirstChild("Label") :: TextLabel
	lbl.Size = UDim2.fromScale(1, 1)
	lbl.AutomaticSize = Enum.AutomaticSize.None
	lbl.FontFace = UiTheme.FontFaces.Mono
	lbl.TextSize = textSize
	lbl.TextColor3 = UiTheme.Palette.Bone
	lbl.ZIndex = zIndex + 1

	return {
		frame = cap,
		stroke = stroke,
		label = lbl,
	}
end

-- === Geometric Padlock Icon (crisp at any distance, zero external asset dependency) ===
local function createPadlockIcon(parent: Instance, sizePx: number, color: Color3, zIndex: number): Frame
	local holder = Instance.new("Frame")
	holder.Name = "LockIcon"
	holder.Size = UDim2.fromOffset(sizePx, sizePx)
	holder.BackgroundTransparency = 1
	holder.ZIndex = zIndex
	holder.Parent = parent

	local shackleW = math.max(8, math.floor(sizePx * 0.52))
	local shackleH = math.max(8, math.floor(sizePx * 0.44))
	local shackle = Instance.new("Frame")
	shackle.Name = "Shackle"
	shackle.AnchorPoint = Vector2.new(0.5, 0)
	shackle.Position = UDim2.new(0.5, 0, 0.06, 0)
	shackle.Size = UDim2.fromOffset(shackleW, shackleH)
	shackle.BackgroundTransparency = 1
	shackle.BorderSizePixel = 0
	shackle.ZIndex = zIndex
	shackle.Parent = holder

	local shCorner = Instance.new("UICorner")
	shCorner.CornerRadius = UDim.new(1, 0)
	shCorner.Parent = shackle

	local shStroke = Instance.new("UIStroke")
	shStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	shStroke.Color = color
	shStroke.Thickness = math.max(2, math.floor(sizePx * 0.12))
	shStroke.Parent = shackle

	local bodyW = math.max(10, math.floor(sizePx * 0.78))
	local bodyH = math.max(8, math.floor(sizePx * 0.52))
	local body = Instance.new("Frame")
	body.Name = "Body"
	body.AnchorPoint = Vector2.new(0.5, 1)
	body.Position = UDim2.new(0.5, 0, 0.96, 0)
	body.Size = UDim2.fromOffset(bodyW, bodyH)
	body.BackgroundColor3 = color
	body.BorderSizePixel = 0
	body.ZIndex = zIndex + 1
	body.Parent = holder

	local bodyCorner = Instance.new("UICorner")
	bodyCorner.CornerRadius = UDim.new(0, math.max(2, math.floor(sizePx * 0.1)))
	bodyCorner.Parent = body

	return holder
end

local function recolorPadlockIcon(lockHolder: Frame, color: Color3)
	local shackle = lockHolder:FindFirstChild("Shackle")
	if shackle then
		local st = shackle:FindFirstChildOfClass("UIStroke")
		if st then st.Color = color end
	end
	local body = lockHolder:FindFirstChild("Body") :: Frame?
	if body then
		body.BackgroundColor3 = color
	end
end

-- === Hall Ambient Audio & Per-Room Launch Alarm ===
local function recomputeHallHumAnchor()
	local sum = Vector3.zero
	local count = 0
	local hostPart: BasePart? = nil
	for idx = 1, 6 do
		local e = roomsByIndex[idx]
		if e then
			local pos = getRoomReferencePosition(e)
			if pos then
				sum += pos
				count += 1
			end
			if e.screenPart and (not hostPart or idx == 3 or idx == 4) then
				hostPart = e.screenPart
			end
		end
	end
	if count == 0 or not hostPart then return end
	hallCentroid = sum / count

	if not (hallHumAttachment and hallHumAttachment.Parent) then
		local att = Instance.new("Attachment")
		att.Name = "RZ_QueueHallHumEmitter"
		att.Parent = hostPart
		hallHumAttachment = att
	end
	if hallHumAttachment and hallCentroid then
		hallHumAttachment.WorldPosition = hallCentroid
	end

	if not (hallHumSound and hallHumSound.Parent) and hallHumAttachment then
		local soundId, busName, baseVol = AudioController.ResolveKey("LiftWinchLoop")
		if soundId ~= "" then
			local snd = Instance.new("Sound")
			snd.Name = "RZ_HallWinchHum"
			snd.SoundId = soundId
			snd.Looped = true
			snd.RollOffMode = Enum.RollOffMode.InverseTapered
			snd.RollOffMinDistance = 12
			snd.RollOffMaxDistance = 72
			snd.PlaybackSpeed = 0.78
			snd.Volume = math.min(0.14, baseVol * 0.22)
			local grp = getSoundGroupForBus(busName)
			if grp then snd.SoundGroup = grp end
			snd.Parent = hallHumAttachment
			hallHumSound = snd
		end
	end
end

local function ensureRoomLaunchAlarmSound(entry: RoomEntry): Sound?
	if entry.launchAlarmSound and entry.launchAlarmSound.Parent then
		return entry.launchAlarmSound
	end
	local host = entry.cabLampAnchor or entry.screenPart or entry.doorL
	if not host then return nil end

	local soundId, _busName, baseVol = AudioController.ResolveKey("CoreAlarmLoop")
	if soundId == "" then return nil end

	local snd = Instance.new("Sound")
	snd.Name = "RZ_LiftLaunchAlarm_" .. tostring(entry.roomIndex)
	snd.SoundId = soundId
	snd.Looped = true
	snd.RollOffMode = Enum.RollOffMode.InverseTapered
	snd.RollOffMinDistance = 6
	snd.RollOffMaxDistance = 38
	snd.PlaybackSpeed = 1.0
	snd.Volume = math.min(0.20, baseVol * 0.34)
	local grp = getSoundGroupForBus("SFX")
	if grp then snd.SoundGroup = grp end
	snd.Parent = host
	entry.launchAlarmSound = snd
	return snd
end

local function updateRoomLaunchAlarm(entry: RoomEntry, state: string)
	local shouldPlay = (state == "Launching")
		and isLobbyActiveForLocalPlayer()
		and isLocalPlayerNearRoom(entry, 42)

	if shouldPlay then
		local snd = ensureRoomLaunchAlarmSound(entry)
		if snd and not snd.IsPlaying then
			snd:Play()
		end
	else
		if entry.launchAlarmSound and entry.launchAlarmSound.IsPlaying then
			entry.launchAlarmSound:Stop()
		end
	end
end

local function stopAllHallAudio()
	if hallHumSound and hallHumSound.IsPlaying then
		hallHumSound:Stop()
	end
	for _, entry in pairs(roomsByIndex) do
		if entry.launchAlarmSound and entry.launchAlarmSound.IsPlaying then
			entry.launchAlarmSound:Stop()
		end
	end
end

-- === Cab Light & Neon Panel (Item 8) ===
local function resolveCabLightPanel(entry: RoomEntry): BasePart?
	if entry.cabLightPanel and entry.cabLightPanel.Parent then
		return entry.cabLightPanel
	end
	local dressing = dressingFolderRef
	if not dressing and queueHallRef then
		dressing = queueHallRef:FindFirstChild("Dressing")
		dressingFolderRef = dressing
	end
	if not dressing then return nil end
	local interior = dressing:FindFirstChild("CabInterior_" .. tostring(entry.roomIndex))
	if not interior then return nil end
	local panel = interior:FindFirstChild("lc_lightpanel", true)
	if panel and panel:IsA("BasePart") then
		entry.cabLightPanel = panel
		return panel
	end
	return nil
end

local function applyCabLightForState(entry: RoomEntry, state: string, blinkOn: boolean)
	local light = entry.cabLight
	local panel = resolveCabLightPanel(entry)
	if state == "Launching" then
		local reduced = GuiService.ReducedMotionEnabled
		local isBright = reduced or blinkOn
		if light and light.Parent then
			light.Color = if isBright then CAB_ALERT_BRIGHT else CAB_ALERT_DIM
			light.Brightness = if isBright
				then math.max(entry.cabLightBaseBrightness, 2.2)
				else math.max(0.25, entry.cabLightBaseBrightness * 0.28)
		end
		if panel and panel.Parent then
			panel.Color = if isBright then CAB_ALERT_BRIGHT else PANEL_ALERT_DIM
		end
	elseif state == "Teleporting" then
		if light and light.Parent then
			light.Color = CAB_TELEPORT_RED
			light.Brightness = math.max(0.5, entry.cabLightBaseBrightness * 0.7)
		end
		if panel and panel.Parent then
			panel.Color = CAB_TELEPORT_RED
		end
	else
		-- Idle or Filling: restore warm color (255, 214, 160)
		if light and light.Parent then
			light.Color = CAB_WARM_COLOR
			light.Brightness = entry.cabLightBaseBrightness
		end
		if panel and panel.Parent then
			panel.Color = CAB_WARM_COLOR
		end
	end
end

-- === Doors ===
local function setRoomDoors(entry: RoomEntry, shouldClose: boolean, instant: boolean)
	if not instant and entry.doorsClosed == shouldClose then
		return
	end
	entry.doorsClosed = shouldClose

	if entry.tweenL then
		entry.tweenL:Cancel()
		entry.tweenL = nil
	end
	if entry.tweenR then
		entry.tweenR:Cancel()
		entry.tweenR = nil
	end

	local targetL = if shouldClose then entry.closedL else entry.openL
	local targetR = if shouldClose then entry.closedR else entry.openR

	if instant then
		if entry.doorL and targetL then
			entry.doorL.CFrame = targetL
		end
		if entry.doorR and targetR then
			entry.doorR.CFrame = targetR
		end
		return
	end

	local moved = false
	if entry.doorL and targetL then
		local tw = TweenService:Create(entry.doorL, DOOR_TWEEN_INFO, { CFrame = targetL })
		entry.tweenL = tw
		tw:Play()
		moved = true
	end
	if entry.doorR and targetR then
		local tw = TweenService:Create(entry.doorR, DOOR_TWEEN_INFO, { CFrame = targetR })
		entry.tweenR = tw
		tw:Play()
		moved = true
	end

	if moved and isLobbyActiveForLocalPlayer() and isLocalPlayerNearRoom(entry, 38) then
		local anchor = entry.doorL or entry.doorR or entry.screenPart
		local soundKey = if shouldClose then "LiftDoorClank" else "LiftDoorCreak"
		local vol = if shouldClose then 0.45 else 0.40
		local pitch = if shouldClose then 0.92 else 0.96
		if anchor then
			AudioController.PlayKeyOnInstance(soundKey, anchor, 6, 42, vol, pitch)
		else
			AudioController.PlayKey(soundKey, pitch, vol)
		end
	end
end

-- === Per-Lift SurfaceGui (Item 4: crisp & bold at 25+ studs) ===
local function rebuildRoomPips(entry: RoomEntry, maxPlayers: number)
	if not entry.pipsRow then return end
	if entry.builtMaxPlayers == maxPlayers and #entry.pips == maxPlayers then
		return
	end
	entry.builtMaxPlayers = maxPlayers

	for _, pip in ipairs(entry.pips) do
		if pip.frame and pip.frame.Parent then
			pip.frame:Destroy()
		end
	end
	table.clear(entry.pips)

	local gap = 12
	local offsetDeduction = math.ceil(((maxPlayers - 1) * gap) / maxPlayers)
	for i = 1, maxPlayers do
		local pipFrame = Instance.new("Frame")
		pipFrame.Name = "Pip_" .. tostring(i)
		pipFrame.LayoutOrder = i
		pipFrame.Size = UDim2.new(1 / maxPlayers, -offsetDeduction, 0.82, 0)
		pipFrame.BackgroundColor3 = UiTheme.Palette.Bg
		pipFrame.BackgroundTransparency = 0
		pipFrame.BorderSizePixel = 0
		pipFrame.ZIndex = 4
		pipFrame.Parent = entry.pipsRow

		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 2)
		corner.Parent = pipFrame

		local st = Instance.new("UIStroke")
		st.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		st.Color = UiTheme.Palette.Stroke
		st.Thickness = 2
		st.Transparency = 0
		st.Parent = pipFrame

		table.insert(entry.pips, { frame = pipFrame, stroke = st })
	end
end

local function buildRoomSurfaceGui(entry: RoomEntry, playerGui: PlayerGui)
	local screen = entry.screenPart
	if not screen then return end

	local guiName = "RZ_LiftScreen_" .. tostring(entry.roomIndex)
	local existing = playerGui:FindFirstChild(guiName)
	if existing then
		existing:Destroy()
	end

	local aspect = math.clamp(screen.Size.X / math.max(0.5, screen.Size.Y), 1.5, 3.6)
	local canvasH = 380
	local canvasW = math.floor(canvasH * aspect)

	local sg = Instance.new("SurfaceGui")
	sg.Name = guiName
	sg.Adornee = screen
	sg.Face = Enum.NormalId.Front
	sg.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	sg.CanvasSize = Vector2.new(canvasW, canvasH)
	sg.LightInfluence = 0
	sg.Brightness = 1.35
	sg.AlwaysOnTop = false
	sg.ResetOnSpawn = false
	sg.ClipsDescendants = true
	sg.Enabled = not isMatchServer()
	sg.Parent = playerGui
	entry.surfaceGui = sg

	local root = Instance.new("Frame")
	root.Name = "Root"
	root.Size = UDim2.fromScale(1, 1)
	root.ClipsDescendants = true
	root.ZIndex = 1
	root.Parent = sg
	UiTheme.ApplyPanel(root, {
		bg = UiTheme.Palette.Panel,
		transparency = 0,
		cornerRadius = 2,
		strokeColor = UiTheme.Palette.Stroke,
		strokeThickness = 4,
		strokeTransparency = 0,
	})

	local panelStroke = root:FindFirstChildOfClass("UIStroke")
	entry.panelStroke = panelStroke

	local inner = Instance.new("Frame")
	inner.Name = "Content"
	inner.Size = UDim2.fromScale(1, 1)
	inner.BackgroundTransparency = 1
	inner.ZIndex = 3
	inner.Parent = root

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 26)
	pad.PaddingRight = UDim.new(0, 24)
	pad.PaddingTop = UDim.new(0, 18)
	pad.PaddingBottom = UDim.new(0, 18)
	pad.Parent = inner

	-- Band 1 (Top 38%): Lift Name + Mode/Difficulty Chip + Mono Count
	local topRow = Instance.new("Frame")
	topRow.Name = "TopRow"
	topRow.Position = UDim2.fromScale(0, 0)
	topRow.Size = UDim2.fromScale(1, 0.38)
	topRow.BackgroundTransparency = 1
	topRow.ZIndex = 3
	topRow.Parent = inner

	local nameLbl = Instance.new("TextLabel")
	nameLbl.Name = "DisplayName"
	nameLbl.Position = UDim2.fromScale(0, 0)
	nameLbl.Size = UDim2.fromScale(0.38, 1)
	nameLbl.BackgroundTransparency = 1
	nameLbl.FontFace = UiTheme.FontFaces.HeaderHeavy
	nameLbl.Text = "LIFT 01"
	nameLbl.TextColor3 = UiTheme.Palette.Bone
	nameLbl.TextScaled = true
	nameLbl.TextXAlignment = Enum.TextXAlignment.Left
	nameLbl.TextYAlignment = Enum.TextYAlignment.Center
	nameLbl.ZIndex = 4
	nameLbl.Parent = topRow
	local nameCon = Instance.new("UITextSizeConstraint")
	nameCon.MinTextSize = 36
	nameCon.MaxTextSize = 108
	nameCon.Parent = nameLbl
	entry.displayNameLabel = nameLbl

	-- Flat Mode / Difficulty Tag
	local modeTagBg = Instance.new("Frame")
	modeTagBg.Name = "ModeTag"
	modeTagBg.AnchorPoint = Vector2.new(0.5, 0.5)
	modeTagBg.Position = UDim2.fromScale(0.59, 0.5)
	modeTagBg.Size = UDim2.fromScale(0.39, 0.78)
	modeTagBg.BackgroundColor3 = UiTheme.Palette.Bg
	modeTagBg.BorderSizePixel = 0
	modeTagBg.ZIndex = 4
	modeTagBg.Parent = topRow
	entry.modeTagBg = modeTagBg

	local tagCorner = Instance.new("UICorner")
	tagCorner.CornerRadius = UDim.new(0, 2)
	tagCorner.Parent = modeTagBg

	local modeTagStroke = Instance.new("UIStroke")
	modeTagStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	modeTagStroke.Color = UiTheme.Palette.Stroke
	modeTagStroke.Thickness = 2.5
	modeTagStroke.Transparency = 0
	modeTagStroke.Parent = modeTagBg
	entry.modeTagStroke = modeTagStroke

	local tagInner = Instance.new("Frame")
	tagInner.Name = "TagInner"
	tagInner.Size = UDim2.fromScale(1, 1)
	tagInner.BackgroundTransparency = 1
	tagInner.ZIndex = 5
	tagInner.Parent = modeTagBg

	local tagPad = Instance.new("UIPadding")
	tagPad.PaddingLeft = UDim.new(0, 12)
	tagPad.PaddingRight = UDim.new(0, 12)
	tagPad.PaddingTop = UDim.new(0, 4)
	tagPad.PaddingBottom = UDim.new(0, 4)
	tagPad.Parent = tagInner

	local tagLayout = Instance.new("UIListLayout")
	tagLayout.FillDirection = Enum.FillDirection.Horizontal
	tagLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	tagLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	tagLayout.Padding = UDim.new(0, 10)
	tagLayout.SortOrder = Enum.SortOrder.LayoutOrder
	tagLayout.Parent = tagInner

	local lockIcon = createPadlockIcon(tagInner, 40, UiTheme.Palette.Bone, 5)
	lockIcon.LayoutOrder = 1
	lockIcon.Visible = false
	entry.modeTagLock = lockIcon

	local modeTagLbl = Instance.new("TextLabel")
	modeTagLbl.Name = "TagLabel"
	modeTagLbl.LayoutOrder = 2
	modeTagLbl.Size = UDim2.new(0.84, 0, 1, 0)
	modeTagLbl.BackgroundTransparency = 1
	modeTagLbl.FontFace = UiTheme.FontFaces.Mono
	modeTagLbl.Text = "STANDARD"
	modeTagLbl.TextColor3 = UiTheme.Palette.Bone
	modeTagLbl.TextScaled = true
	modeTagLbl.TextXAlignment = Enum.TextXAlignment.Center
	modeTagLbl.TextYAlignment = Enum.TextYAlignment.Center
	modeTagLbl.ZIndex = 5
	modeTagLbl.Parent = tagInner
	local tagCon = Instance.new("UITextSizeConstraint")
	tagCon.MinTextSize = 24
	tagCon.MaxTextSize = 58
	tagCon.Parent = modeTagLbl
	entry.modeTagLabel = modeTagLbl

	local countLbl = Instance.new("TextLabel")
	countLbl.Name = "CountLabel"
	countLbl.AnchorPoint = Vector2.new(1, 0.5)
	countLbl.Position = UDim2.fromScale(1, 0.5)
	countLbl.Size = UDim2.fromScale(0.20, 0.92)
	countLbl.BackgroundTransparency = 1
	countLbl.FontFace = UiTheme.FontFaces.Mono
	countLbl.Text = "0/6"
	countLbl.TextColor3 = UiTheme.Palette.Muted
	countLbl.TextScaled = true
	countLbl.TextXAlignment = Enum.TextXAlignment.Right
	countLbl.TextYAlignment = Enum.TextYAlignment.Center
	countLbl.ZIndex = 4
	countLbl.Parent = topRow
	local countConstraint = Instance.new("UITextSizeConstraint")
	countConstraint.MinTextSize = 32
	countConstraint.MaxTextSize = 86
	countConstraint.Parent = countLbl
	entry.countLabel = countLbl

	-- Band 2 (Middle 22%): Player-slot pips
	local pipsRow = Instance.new("Frame")
	pipsRow.Name = "PipsRow"
	pipsRow.Position = UDim2.fromScale(0, 0.41)
	pipsRow.Size = UDim2.fromScale(1, 0.21)
	pipsRow.BackgroundTransparency = 1
	pipsRow.ZIndex = 3
	pipsRow.Parent = inner
	entry.pipsRow = pipsRow

	local pipsLayout = Instance.new("UIListLayout")
	pipsLayout.FillDirection = Enum.FillDirection.Horizontal
	pipsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	pipsLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	pipsLayout.Padding = UDim.new(0, 12)
	pipsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	pipsLayout.Parent = pipsRow

	-- Divider line
	local divider = Instance.new("Frame")
	divider.Name = "Divider"
	divider.Position = UDim2.fromScale(0, 0.65)
	divider.Size = UDim2.new(1, 0, 0, 2)
	divider.BackgroundColor3 = UiTheme.Palette.Stroke
	divider.BackgroundTransparency = 0
	divider.BorderSizePixel = 0
	divider.ZIndex = 3
	divider.Parent = inner
	entry.divider = divider

	-- Band 3 (Bottom 31%): Status LED + High-Contrast Mono Countdown/Status
	local statusRow = Instance.new("Frame")
	statusRow.Name = "StatusRow"
	statusRow.Position = UDim2.fromScale(0, 0.69)
	statusRow.Size = UDim2.fromScale(1, 0.31)
	statusRow.BackgroundTransparency = 1
	statusRow.ZIndex = 3
	statusRow.Parent = inner

	local statusDot = Instance.new("Frame")
	statusDot.Name = "StatusDot"
	statusDot.AnchorPoint = Vector2.new(0, 0.5)
	statusDot.Position = UDim2.new(0, 0, 0.5, 0)
	statusDot.Size = UDim2.fromOffset(22, 22)
	statusDot.BackgroundColor3 = UiTheme.Palette.Muted
	statusDot.BorderSizePixel = 0
	statusDot.ZIndex = 4
	statusDot.Parent = statusRow
	local dotCorner = Instance.new("UICorner")
	dotCorner.CornerRadius = UDim.new(0, 2)
	dotCorner.Parent = statusDot
	entry.statusDot = statusDot

	local statusLbl = Instance.new("TextLabel")
	statusLbl.Name = "StatusLabel"
	statusLbl.Position = UDim2.new(0, 38, 0, 0)
	statusLbl.Size = UDim2.new(1, -38, 1, 0)
	statusLbl.BackgroundTransparency = 1
	statusLbl.FontFace = UiTheme.FontFaces.Mono
	statusLbl.Text = "QUEUE EMPTY"
	statusLbl.TextColor3 = UiTheme.Palette.Muted
	statusLbl.TextScaled = true
	statusLbl.TextXAlignment = Enum.TextXAlignment.Left
	statusLbl.TextYAlignment = Enum.TextYAlignment.Center
	statusLbl.ZIndex = 4
	statusLbl.Parent = statusRow
	local statusConstraint = Instance.new("UITextSizeConstraint")
	statusConstraint.MinTextSize = 28
	statusConstraint.MaxTextSize = 76
	statusConstraint.Parent = statusLbl
	entry.statusLabel = statusLbl
end

-- === Overview Snapshots & Big StatusBoard (Items 1 & 5) ===
local function collectLiftOverviewSnapshots(): { HudController.LiftOverviewEntry }
	local out: { HudController.LiftOverviewEntry } = {}
	for idx = 1, 6 do
		local entry = roomsByIndex[idx]
		if entry then
			local displayName, state, count, maxPlayers, countdown, mode, difficulty = getRoomAttributes(entry.model)
			table.insert(out, {
				roomIndex = idx,
				displayName = displayName,
				mode = mode,
				difficulty = difficulty,
				count = count,
				maxPlayers = maxPlayers,
				state = state,
				countdown = countdown,
			})
		else
			local defMode, defDiff, defMax = getDefaultLiftSpec(idx)
			table.insert(out, {
				roomIndex = idx,
				displayName = string.format("LIFT %02d", idx),
				mode = defMode,
				difficulty = defDiff,
				count = 0,
				maxPlayers = defMax,
				state = "Idle",
				countdown = 0,
			})
		end
	end
	return out
end

local function updateStatusBoard(snapshots: { HudController.LiftOverviewEntry }, localRoomIdx: number)
	if statusBoardGui then
		statusBoardGui.Enabled = not isMatchServer()
	end
	if not statusBoardGui then return end

	local hasAnyLift = (next(roomsByIndex) ~= nil)
	if statusBoardEmptyLbl then
		statusBoardEmptyLbl.Visible = not hasAnyLift
		statusBoardEmptyLbl.Text = if liftsScanCompleted then "NO DESCENT LIFTS ONLINE" else "SCANNING LOBBY LIFTS..."
	end
	if statusBoardRowsBox then
		statusBoardRowsBox.Visible = hasAnyLift
	end
	if not hasAnyLift then return end

	for _, info in ipairs(snapshots) do
		local ref = statusBoardRows[info.roomIndex]
		if not ref then continue end

		local isLocal = (localRoomIdx > 0 and info.roomIndex == localRoomIdx)
		local tagText, tagFill, tagBorder, tagTextCol, showLock = getModeTagVisuals(info.mode, info.difficulty)
		local statusText, statusColor = formatCompactStatus(info.state, info.countdown)
		local critical = isCountdownCritical(info.state, info.countdown)
		local strokeAccent = if critical
			then UiTheme.Palette.Danger
			elseif isLocal or info.state == "Filling" then UiTheme.Palette.Signal
			else UiTheme.Palette.Stroke

		ref.nameLbl.Text = string.upper(info.displayName)
		ref.tagLbl.Text = tagText
		ref.tagBg.BackgroundColor3 = tagFill
		ref.tagStroke.Color = tagBorder
		ref.tagLbl.TextColor3 = tagTextCol
		ref.tagLock.Visible = showLock
		ref.tagLbl.Size = if showLock then UDim2.new(1, -44, 1, 0) else UDim2.fromScale(1, 1)
		if showLock then
			recolorPadlockIcon(ref.tagLock, tagTextCol)
		end

		ref.countLbl.Text = string.format("%d/%d", info.count, info.maxPlayers)
		ref.countLbl.TextColor3 = UiTheme.Palette.Bone

		ref.statusLbl.Text = statusText
		ref.statusLbl.TextColor3 = if isLocal and info.state == "Idle"
			then UiTheme.Palette.Signal
			elseif statusColor == UiTheme.Palette.Muted then UiTheme.Palette.Bone -- read from across the hall
			else statusColor

		if isLocal then
			ref.row.BackgroundColor3 = UiTheme.Palette.PanelHi
			ref.stroke.Color = strokeAccent
			ref.stroke.Thickness = 2.5
			ref.stroke.Transparency = 0
		else
			ref.row.BackgroundColor3 = UiTheme.Palette.Panel
			ref.stroke.Color = if critical then UiTheme.Palette.Danger else UiTheme.Palette.Stroke
			ref.stroke.Thickness = 1.5
			ref.stroke.Transparency = 0
		end
	end
end

local function syncLobbyLiftsVisualState()
	local hasLifts = (next(roomsByIndex) ~= nil)
	local queuedIdx = math.floor(tonumber(localPlayer:GetAttribute("RZ_QueueRoom")) or 0)
	local collapsed = liftsUserCollapsed or (queuedIdx > 0)
	if queuedIdx > 0 and lobbyLiftsPanelRef then
		-- Once aboard, the list of other lifts has nothing to offer
		lobbyLiftsPanelRef.Visible = false
	end

	if lobbyToggleLiftsBtn then
		lobbyToggleLiftsBtn.Text = if collapsed then "SHOW" else "HIDE"
	end
	if lobbyEmptyLiftsLbl then
		lobbyEmptyLiftsLbl.Visible = (not collapsed) and (not hasLifts)
		lobbyEmptyLiftsLbl.Text = if liftsScanCompleted
			then "No descent lifts available in this lobby."
			else "Scanning lobby lifts..."
	end
	if lobbyLiftsRowsRef then
		lobbyLiftsRowsRef.Visible = (not collapsed) and hasLifts
		-- Keep HudController's lift rows compliant with v3 (strip left colored StateBar stripes, sharp corners)
		for _, ch in ipairs(lobbyLiftsRowsRef:GetChildren()) do
			if ch:IsA("Frame") then
				local sb = ch:FindFirstChild("StateBar")
				if sb and sb:IsA("GuiObject") then
					sb.Visible = false
				end
				local corner = ch:FindFirstChildOfClass("UICorner")
				if corner then
					corner.CornerRadius = UDim.new(0, 2)
				end
				local nameL = ch:FindFirstChild("LiftName")
				if nameL and nameL:IsA("TextLabel") then
					nameL.Position = UDim2.fromOffset(8, 0)
				end
				local tagBg = ch:FindFirstChild("ModeTag")
				if tagBg and tagBg:IsA("Frame") then
					local tc = tagBg:FindFirstChildOfClass("UICorner")
					if tc then tc.CornerRadius = UDim.new(0, 2) end
				end
			end
		end
	end
	if lobbyLiftsPanelRef then
		lobbyLiftsPanelRef.Size = if collapsed
			then UDim2.new(0, 236, 0, 48)
			elseif not hasLifts then UDim2.new(0, 384, 0, 108)
			else UDim2.new(0, 384, 0, 260)
	end
end

local function syncOverviewAndStatusBoard()
	local localRoomIdx = math.floor(tonumber(localPlayer:GetAttribute("RZ_QueueRoom")) or 0)
	local snapshots = collectLiftOverviewSnapshots()
	HudController.UpdateDescentLifts(snapshots, localRoomIdx)
	updateStatusBoard(snapshots, localRoomIdx)
	syncLobbyLiftsVisualState()
end

local function resolveStatusBoardPart(inst: Instance): BasePart?
	if inst:IsA("BasePart") then
		return inst
	end
	if inst:IsA("Model") then
		if inst.PrimaryPart then
			return inst.PrimaryPart
		end
		local named = inst:FindFirstChild("Screen") or inst:FindFirstChild("Board")
		if named and named:IsA("BasePart") then
			return named
		end
		local best: BasePart? = nil
		local bestArea = 0
		for _, desc in ipairs(inst:GetDescendants()) do
			if desc:IsA("BasePart") then
				local area = desc.Size.X * desc.Size.Y
				if area > bestArea then
					bestArea = area
					best = desc
				end
			end
		end
		return best
	end
	return nil
end

local function buildStatusBoardGui(boardInst: Instance, playerGui: PlayerGui)
	local part = resolveStatusBoardPart(boardInst)
	if not part then return end
	if statusBoardPart == part and statusBoardGui and statusBoardGui.Parent then
		return
	end
	statusBoardPart = part

	local existing = playerGui:FindFirstChild("RZ_StatusBoardGui")
	if existing then existing:Destroy() end
	table.clear(statusBoardRows)

	local aspect = math.clamp(part.Size.X / math.max(0.5, part.Size.Y), 1.2, 2.8)
	local canvasH = 720
	local canvasW = math.clamp(math.floor(canvasH * aspect), 960, 1680)

	local sg = Instance.new("SurfaceGui")
	sg.Name = "RZ_StatusBoardGui"
	sg.Adornee = part
	sg.Face = Enum.NormalId.Front
	sg.SizingMode = Enum.SurfaceGuiSizingMode.FixedSize
	sg.CanvasSize = Vector2.new(canvasW, canvasH)
	sg.LightInfluence = 0
	sg.Brightness = 1.35
	sg.AlwaysOnTop = false
	sg.ResetOnSpawn = false
	sg.ClipsDescendants = true
	sg.Enabled = not isMatchServer()
	sg.Parent = playerGui
	statusBoardGui = sg

	local root = Instance.new("Frame")
	root.Name = "Root"
	root.Size = UDim2.fromScale(1, 1)
	root.ClipsDescendants = true
	root.ZIndex = 1
	root.Parent = sg
	UiTheme.ApplyPanel(root, {
		bg = UiTheme.Palette.Panel,
		transparency = 0,
		cornerRadius = 2,
		strokeColor = UiTheme.Palette.Stroke,
		strokeThickness = 4,
		strokeTransparency = 0,
	})

	local content = Instance.new("Frame")
	content.Name = "Content"
	content.Size = UDim2.fromScale(1, 1)
	content.BackgroundTransparency = 1
	content.ZIndex = 3
	content.Parent = root

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 32)
	pad.PaddingRight = UDim.new(0, 32)
	pad.PaddingTop = UDim.new(0, 22)
	pad.PaddingBottom = UDim.new(0, 22)
	pad.Parent = content

	local header = Instance.new("Frame")
	header.Name = "Header"
	header.Size = UDim2.fromScale(1, 0.13)
	header.BackgroundTransparency = 1
	header.ZIndex = 4
	header.Parent = content

	local title = Instance.new("TextLabel")
	title.Name = "Title"
	title.Size = UDim2.fromScale(0.68, 1)
	title.BackgroundTransparency = 1
	title.FontFace = UiTheme.FontFaces.HeaderHeavy
	title.Text = "DESCENT LIFTS // SECTOR 0"
	title.TextColor3 = UiTheme.Palette.Bone
	title.TextScaled = true
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextYAlignment = Enum.TextYAlignment.Center
	title.ZIndex = 5
	title.Parent = header

	local liveTag = Instance.new("TextLabel")
	liveTag.Name = "LiveTag"
	liveTag.AnchorPoint = Vector2.new(1, 0.5)
	liveTag.Position = UDim2.fromScale(1, 0.5)
	liveTag.Size = UDim2.fromScale(0.30, 0.62)
	liveTag.BackgroundTransparency = 1
	liveTag.FontFace = UiTheme.FontFaces.Mono
	liveTag.Text = "QUEUE HALL TELEMETRY"
	liveTag.TextColor3 = UiTheme.Palette.Signal
	liveTag.TextScaled = true
	liveTag.TextXAlignment = Enum.TextXAlignment.Right
	liveTag.TextYAlignment = Enum.TextYAlignment.Center
	liveTag.ZIndex = 5
	liveTag.Parent = header

	local div = Instance.new("Frame")
	div.Name = "Divider"
	div.Position = UDim2.fromScale(0, 0.145)
	div.Size = UDim2.new(1, 0, 0, 2)
	div.BackgroundColor3 = UiTheme.Palette.Stroke
	div.BackgroundTransparency = 0
	div.BorderSizePixel = 0
	div.ZIndex = 4
	div.Parent = content

	local emptyBoard = Instance.new("TextLabel")
	emptyBoard.Name = "EmptyBoardLabel"
	emptyBoard.Position = UDim2.fromScale(0, 0.35)
	emptyBoard.Size = UDim2.fromScale(1, 0.24)
	emptyBoard.BackgroundTransparency = 1
	emptyBoard.FontFace = UiTheme.FontFaces.Mono
	emptyBoard.Text = "SCANNING LOBBY LIFTS..."
	emptyBoard.TextColor3 = UiTheme.Palette.Muted
	emptyBoard.TextScaled = true
	emptyBoard.Visible = false
	emptyBoard.ZIndex = 5
	emptyBoard.Parent = content
	statusBoardEmptyLbl = emptyBoard

	local rowsBox = Instance.new("Frame")
	rowsBox.Name = "Rows"
	rowsBox.Position = UDim2.fromScale(0, 0.17)
	rowsBox.Size = UDim2.fromScale(1, 0.83)
	rowsBox.BackgroundTransparency = 1
	rowsBox.ZIndex = 4
	rowsBox.Parent = content
	statusBoardRowsBox = rowsBox

	local rowGap = 10
	local rowLayout = Instance.new("UIListLayout")
	rowLayout.FillDirection = Enum.FillDirection.Vertical
	rowLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	rowLayout.Padding = UDim.new(0, rowGap)
	rowLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rowLayout.Parent = rowsBox

	local rowOffsetDeduct = math.ceil((5 * rowGap) / 6)
	for idx = 1, 6 do
		local row = Instance.new("Frame")
		row.Name = "BoardRow_" .. tostring(idx)
		row.LayoutOrder = idx
		row.Size = UDim2.new(1, 0, 1 / 6, -rowOffsetDeduct)
		row.ClipsDescendants = true
		row.ZIndex = 4
		row.Parent = rowsBox
		UiTheme.ApplyPanel(row, {
			bg = UiTheme.Palette.Panel,
			transparency = 0,
			cornerRadius = 2,
			strokeColor = UiTheme.Palette.Stroke,
			strokeThickness = 1.5,
			strokeTransparency = 0,
		})

		local rStroke = row:FindFirstChildOfClass("UIStroke") :: UIStroke

		local nameLbl = Instance.new("TextLabel")
		nameLbl.Name = "LiftName"
		nameLbl.Position = UDim2.new(0, 20, 0.08, 0)
		nameLbl.Size = UDim2.new(0.19, 0, 0.84, 0)
		nameLbl.BackgroundTransparency = 1
		nameLbl.FontFace = UiTheme.FontFaces.HeaderHeavy
		nameLbl.Text = string.format("LIFT %02d", idx)
		nameLbl.TextColor3 = UiTheme.Palette.Bone
		nameLbl.TextScaled = true
		nameLbl.TextXAlignment = Enum.TextXAlignment.Left
		nameLbl.TextYAlignment = Enum.TextYAlignment.Center
		nameLbl.ZIndex = 6
		nameLbl.Parent = row

		local tagBg = Instance.new("Frame")
		tagBg.Name = "ModeTag"
		tagBg.AnchorPoint = Vector2.new(0, 0.5)
		tagBg.Position = UDim2.fromScale(0.22, 0.5)
		tagBg.Size = UDim2.fromScale(0.26, 0.72)
		tagBg.BackgroundColor3 = UiTheme.Palette.Bg
		tagBg.BorderSizePixel = 0
		tagBg.ZIndex = 6
		tagBg.Parent = row

		local tCorner = Instance.new("UICorner")
		tCorner.CornerRadius = UDim.new(0, 2)
		tCorner.Parent = tagBg

		local tStroke = Instance.new("UIStroke")
		tStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		tStroke.Color = UiTheme.Palette.Stroke
		tStroke.Thickness = 2
		tStroke.Parent = tagBg

		local tInner = Instance.new("Frame")
		tInner.Size = UDim2.fromScale(1, 1)
		tInner.BackgroundTransparency = 1
		tInner.ZIndex = 7
		tInner.Parent = tagBg

		local tPad = Instance.new("UIPadding")
		tPad.PaddingLeft = UDim.new(0, 10)
		tPad.PaddingRight = UDim.new(0, 10)
		tPad.PaddingTop = UDim.new(0, 4)
		tPad.PaddingBottom = UDim.new(0, 4)
		tPad.Parent = tInner

		local tLayout = Instance.new("UIListLayout")
		tLayout.FillDirection = Enum.FillDirection.Horizontal
		tLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		tLayout.VerticalAlignment = Enum.VerticalAlignment.Center
		tLayout.Padding = UDim.new(0, 8)
		tLayout.SortOrder = Enum.SortOrder.LayoutOrder
		tLayout.Parent = tInner

		local tLock = createPadlockIcon(tInner, 32, UiTheme.Palette.Bone, 7)
		tLock.LayoutOrder = 1
		tLock.Visible = false

		local tLbl = Instance.new("TextLabel")
		tLbl.Name = "TagText"
		tLbl.LayoutOrder = 2
		tLbl.Size = UDim2.fromScale(0.84, 1)
		tLbl.BackgroundTransparency = 1
		tLbl.FontFace = UiTheme.FontFaces.Mono
		tLbl.Text = "STANDARD"
		tLbl.TextColor3 = UiTheme.Palette.Bone
		tLbl.TextScaled = true
		tLbl.TextXAlignment = Enum.TextXAlignment.Center
		tLbl.TextYAlignment = Enum.TextYAlignment.Center
		tLbl.ZIndex = 7
		tLbl.Parent = tInner

		local countLbl = Instance.new("TextLabel")
		countLbl.Name = "Count"
		countLbl.Position = UDim2.fromScale(0.50, 0.10)
		countLbl.Size = UDim2.fromScale(0.13, 0.80)
		countLbl.BackgroundTransparency = 1
		countLbl.FontFace = UiTheme.FontFaces.Mono
		countLbl.Text = "0/6"
		countLbl.TextColor3 = UiTheme.Palette.Bone
		countLbl.TextScaled = true
		countLbl.TextXAlignment = Enum.TextXAlignment.Center
		countLbl.TextYAlignment = Enum.TextYAlignment.Center
		countLbl.ZIndex = 6
		countLbl.Parent = row

		local statusLbl = Instance.new("TextLabel")
		statusLbl.Name = "Status"
		statusLbl.Position = UDim2.fromScale(0.64, 0.10)
		statusLbl.Size = UDim2.new(0.36, -20, 0.80, 0)
		statusLbl.BackgroundTransparency = 1
		statusLbl.FontFace = UiTheme.FontFaces.Mono
		statusLbl.Text = "EMPTY"
		statusLbl.TextColor3 = UiTheme.Palette.Bone
		statusLbl.TextScaled = true
		statusLbl.TextXAlignment = Enum.TextXAlignment.Right
		statusLbl.TextYAlignment = Enum.TextYAlignment.Center
		statusLbl.ZIndex = 6
		statusLbl.Parent = row

		statusBoardRows[idx] = {
			row = row,
			stroke = rStroke,
			nameLbl = nameLbl,
			tagBg = tagBg,
			tagStroke = tStroke,
			tagLock = tLock,
			tagLbl = tLbl,
			countLbl = countLbl,
			statusLbl = statusLbl,
		}
	end

	syncOverviewAndStatusBoard()
end

-- === Room Visual Update ===
-- Once aboard, the camera looks through the gate, and four glowing lines drawn across the player read as interface.
-- For this client only, our own gate becomes two painted steel bars, below the chest and seated in brackets.
-- Everybody else still sees the full light gate.
local ownGate: Folder? = nil
local ownGateRoom: Model? = nil
local function gatePart(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3, material: Enum.Material): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function gateBeams(room: Model): { BasePart }
	local out: { BasePart } = {}
	local beams = room:FindFirstChild("BarrierBeams")
	for _, b in ipairs(if beams then beams:GetChildren() else {}) do
		if b:IsA("BasePart") then table.insert(out, b) end
	end
	table.sort(out, function(a, b) return a.Position.Y < b.Position.Y end)
	return out
end

local function syncOwnGateBeams()
	local mine = math.floor(tonumber(localPlayer:GetAttribute("RZ_QueueRoom")) or 0)
	local entry = if mine > 0 then roomsByIndex[mine] else nil
	local room = if entry then entry.model else nil
	if room == ownGateRoom and (room == nil or ownGate ~= nil) then return end
	if ownGateRoom then
		for _, b in ipairs(gateBeams(ownGateRoom)) do
			b.LocalTransparencyModifier = 0
		end
	end
	if ownGate then ownGate:Destroy() end
	ownGate = nil
	ownGateRoom = room
	if not room then return end
	local beams = gateBeams(room)
	if #beams == 0 then return end
	local folder = Instance.new("Folder")
	folder.Name = "RZ_OwnGate"
	local paint = Color3.fromRGB(128, 98, 34)
	local steel = Color3.fromRGB(62, 58, 52)
	local rust = Color3.fromRGB(74, 54, 38)
	local black = Color3.fromRGB(24, 22, 20)
	for i, b in ipairs(beams) do
		b.LocalTransparencyModifier = 1
		if i <= 2 then
			local long = b.Size.Z
			local bar = gatePart(folder, "Bar", Vector3.new(long, 0.24, 0.24), b.CFrame * CFrame.Angles(0, math.rad(90), 0), paint, Enum.Material.SmoothPlastic)
			bar.Shape = Enum.PartType.Cylinder
			for _, s in ipairs({ -1, 1 }) do
				-- Each end sits in an open cradle: a plate on the post, a jaw above and below the bar, two bolts
				local seat = b.CFrame * CFrame.new(0, 0, s * (long / 2 - 0.12))
				gatePart(folder, "Plate", Vector3.new(0.62, 1.05, 0.12), seat, steel, Enum.Material.SmoothPlastic)
				for _, v in ipairs({ -1, 1 }) do
					gatePart(folder, "Jaw", Vector3.new(0.4, 0.1, 0.62), seat * CFrame.new(0, v * 0.18, -s * 0.34), steel, Enum.Material.SmoothPlastic)
					local bolt = gatePart(folder, "Bolt", Vector3.new(0.1, 0.15, 0.15), seat * CFrame.new(0, v * 0.38, -s * 0.09) * CFrame.Angles(0, math.rad(90), 0), Color3.fromRGB(96, 90, 80), Enum.Material.SmoothPlastic)
					bolt.Shape = Enum.PartType.Cylinder
				end
				-- Paint rubbed down to rust where the bar slides in its cradle
				local worn = gatePart(folder, "Worn", Vector3.new(0.8, 0.25, 0.25), b.CFrame * CFrame.new(0, 0, s * (long / 2 - 0.85)) * CFrame.Angles(0, math.rad(90), 0), rust, Enum.Material.SmoothPlastic)
				worn.Shape = Enum.PartType.Cylinder
			end
			-- Hazard bands, black as long as the yellow between them, laid out from the middle so both ends match
			local pitch = 1.2
			local count = math.floor((long - 2.6) / pitch)
			for n = 1, count do
				local band = gatePart(folder, "Band", Vector3.new(pitch / 2, 0.248, 0.248), b.CFrame * CFrame.new(0, 0, (n - (count + 1) / 2) * pitch) * CFrame.Angles(0, math.rad(90), 0), black, Enum.Material.SmoothPlastic)
				band.Shape = Enum.PartType.Cylinder
			end
		end
	end
	folder.Parent = workspace
	ownGate = folder
end

local function updateRoomVisuals(entry: RoomEntry, instantDoors: boolean)
	local displayName, state, count, maxPlayers, countdown, mode, difficulty = getRoomAttributes(entry.model)
	local statusText, statusColor, stateAccent = formatStatusAndColors(state, countdown)
	local tagText, tagFill, tagBorder, tagTextCol, showLock = getModeTagVisuals(mode, difficulty)

	local frameAccent = if state == "Idle" then tagBorder else stateAccent

	if entry.surfaceGui then
		entry.surfaceGui.Enabled = not isMatchServer()
	end
	if entry.displayNameLabel then
		entry.displayNameLabel.Text = string.upper(displayName)
	end
	if entry.modeTagBg then
		entry.modeTagBg.BackgroundColor3 = tagFill
	end
	if entry.modeTagStroke then
		entry.modeTagStroke.Color = tagBorder
	end
	if entry.modeTagLabel then
		entry.modeTagLabel.Text = tagText
		entry.modeTagLabel.TextColor3 = tagTextCol
	end
	if entry.modeTagLock then
		entry.modeTagLock.Visible = showLock
		if entry.modeTagLabel then
			entry.modeTagLabel.Size = if showLock then UDim2.new(1, -56, 1, 0) else UDim2.fromScale(1, 1)
		end
		if showLock then
			recolorPadlockIcon(entry.modeTagLock, tagTextCol)
		end
	end
	if entry.countLabel then
		entry.countLabel.Text = string.format("%d/%d", count, maxPlayers)
		entry.countLabel.TextColor3 = if count > 0
			then UiTheme.Palette.Bone
			else UiTheme.Palette.Muted
	end
	if entry.statusLabel then
		entry.statusLabel.Text = statusText
		entry.statusLabel.TextColor3 = statusColor
	end
	if entry.statusDot then
		entry.statusDot.BackgroundColor3 = if isCountdownCritical(state, countdown) then UiTheme.Palette.Danger else stateAccent
	end
	if entry.divider then
		entry.divider.BackgroundColor3 = if state == "Idle" then UiTheme.Palette.Stroke else frameAccent
	end
	if entry.panelStroke then
		entry.panelStroke.Color = frameAccent
		entry.panelStroke.Transparency = 0
	end

	rebuildRoomPips(entry, maxPlayers)
	local pipFillColor = if isCountdownCritical(state, countdown)
		then UiTheme.Palette.Danger
		else UiTheme.Palette.Signal
	for i, pip in ipairs(entry.pips) do
		local filled = i <= count
		if filled then
			pip.frame.BackgroundColor3 = pipFillColor
			pip.frame.BackgroundTransparency = 0
			pip.stroke.Color = UiTheme.Palette.Bone
			pip.stroke.Transparency = 0.25
		else
			pip.frame.BackgroundColor3 = UiTheme.Palette.Bg
			pip.frame.BackgroundTransparency = 0
			pip.stroke.Color = UiTheme.Palette.Stroke
			pip.stroke.Transparency = 0
		end
	end

	-- Doors: closed during Launching / Teleporting, open during Idle / Filling
	local shouldClose = (state == "Launching" or state == "Teleporting")
	setRoomDoors(entry, shouldClose, instantDoors)

	-- Cab light & launch alarm
	applyCabLightForState(entry, state, true)
	updateRoomLaunchAlarm(entry, state)
end

-- === Full-screen Teleport Fade (Item 6: Studio + Live) ===
local function ensureFadeUi(playerGui: PlayerGui)
	local existing = playerGui:FindFirstChild("RZ_QueueFadeGui")
	if existing then existing:Destroy() end

	local sg = Instance.new("ScreenGui")
	sg.Name = "RZ_QueueFadeGui"
	sg.DisplayOrder = 80
	sg.IgnoreGuiInset = true
	sg.ResetOnSpawn = false
	sg.Enabled = false
	sg.Parent = playerGui
	fadeGui = sg

	local backdrop = Instance.new("Frame")
	backdrop.Name = "FadeBackdrop"
	backdrop.Size = UDim2.fromScale(1, 1)
	backdrop.BackgroundColor3 = UiTheme.Palette.Bg
	backdrop.BackgroundTransparency = 1
	backdrop.BorderSizePixel = 0
	backdrop.ZIndex = 80
	backdrop.Parent = sg
	fadeBackdrop = backdrop

	local title = Instance.new("TextLabel")
	title.Name = "DescendingTitle"
	title.AnchorPoint = Vector2.new(0.5, 0.5)
	title.Position = UDim2.fromScale(0.5, 0.455)
	title.Size = UDim2.new(0.8, 0, 0, 56)
	title.BackgroundTransparency = 1
	title.FontFace = UiTheme.FontFaces.Title
	title.Text = "DESCENDING..."
	title.TextColor3 = UiTheme.Palette.Bone
	title.TextSize = 44
	title.TextTransparency = 1
	title.ZIndex = 82
	title.Parent = backdrop
	fadeTitle = title

	local divLine = Instance.new("Frame")
	divLine.Name = "Divider"
	divLine.AnchorPoint = Vector2.new(0.5, 0.5)
	divLine.Position = UDim2.fromScale(0.5, 0.505)
	divLine.Size = UDim2.fromOffset(220, 1)
	divLine.BackgroundColor3 = UiTheme.Palette.Stroke
	divLine.BackgroundTransparency = 1
	divLine.BorderSizePixel = 0
	divLine.ZIndex = 82
	divLine.Parent = backdrop
	fadeDivider = divLine

	local sub = Instance.new("TextLabel")
	sub.Name = "DescendingSub"
	sub.AnchorPoint = Vector2.new(0.5, 0.5)
	sub.Position = UDim2.fromScale(0.5, 0.545)
	sub.Size = UDim2.new(0.8, 0, 0, 28)
	sub.BackgroundTransparency = 1
	sub.FontFace = UiTheme.FontFaces.Mono
	sub.Text = "SECTOR 0 // 0.0 Hz"
	sub.TextColor3 = UiTheme.Palette.Signal
	sub.TextSize = 18
	sub.TextTransparency = 1
	sub.ZIndex = 82
	sub.Parent = backdrop
	fadeSub = sub
end

local function fadeOutDescent(immediate: boolean?, delayBeforeFadeSec: number?)
	if not fadeGui then return end
	if not fadeActive and not fadeGui.Enabled then return end
	fadeActive = false
	fadeToken += 1
	local tok = fadeToken

	if immediate then
		if fadeBackdrop then fadeBackdrop.BackgroundTransparency = 1 end
		if fadeDivider then fadeDivider.BackgroundTransparency = 1 end
		if fadeTitle then fadeTitle.TextTransparency = 1 end
		if fadeSub then fadeSub.TextTransparency = 1 end
		fadeGui.Enabled = false
		return
	end

	local function runFadeOut()
		if fadeToken ~= tok or fadeActive then return end
		local ti = TweenInfo.new(0.65, Enum.EasingStyle.Sine, Enum.EasingDirection.In)
		if fadeBackdrop then TweenService:Create(fadeBackdrop, ti, { BackgroundTransparency = 1 }):Play() end
		if fadeDivider then TweenService:Create(fadeDivider, ti, { BackgroundTransparency = 1 }):Play() end
		if fadeTitle then TweenService:Create(fadeTitle, ti, { TextTransparency = 1 }):Play() end
		if fadeSub then TweenService:Create(fadeSub, ti, { TextTransparency = 1 }):Play() end

		task.delay(0.68, function()
			if fadeToken == tok and fadeGui and not fadeActive then
				fadeGui.Enabled = false
			end
		end)
	end

	if delayBeforeFadeSec and delayBeforeFadeSec > 0 then
		task.delay(delayBeforeFadeSec, runFadeOut)
	else
		runFadeOut()
	end
end

local function fadeInDescent(displayName: string?)
	if isMatchServer() then return end
	if localPlayer:GetAttribute("InMatch") == true then return end
	if not fadeGui then return end
	if fadeActive then return end
	fadeActive = true
	fadeToken += 1
	local tok = fadeToken

	if fadeSub then
		if displayName and displayName ~= "" then
			fadeSub.Text = string.upper(displayName) .. " // SECTOR 0 // 0.0 Hz"
		else
			fadeSub.Text = "SECTOR 0 // 0.0 Hz"
		end
	end

	if fadeBackdrop then fadeBackdrop.BackgroundTransparency = 1 end
	if fadeDivider then fadeDivider.BackgroundTransparency = 1 end
	if fadeTitle then fadeTitle.TextTransparency = 1 end
	if fadeSub then fadeSub.TextTransparency = 1 end
	fadeGui.Enabled = true

	local ti = TweenInfo.new(0.80, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
	if fadeBackdrop then TweenService:Create(fadeBackdrop, ti, { BackgroundTransparency = 0 }):Play() end
	if fadeDivider then TweenService:Create(fadeDivider, ti, { BackgroundTransparency = 0 }):Play() end
	if fadeTitle then TweenService:Create(fadeTitle, ti, { TextTransparency = 0 }):Play() end
	if fadeSub then TweenService:Create(fadeSub, ti, { TextTransparency = 0.1 }):Play() end

	-- Fallback recovery if teleport fails or Studio match does not start within timeout
	task.delay(FADE_FALLBACK_SEC, function()
		if fadeToken == tok and fadeActive then
			fadeOutDescent(false, 0)
		end
	end)
end

-- === Remote Resolution ===
local function resolveRemote(cached: RemoteEvent?, name: string): RemoteEvent?
	if cached and cached.Parent then
		return cached
	end
	local found = Remotes:FindFirstChild(name)
	if found and found:IsA("RemoteEvent") then
		return found
	end
	return nil
end

local function getLeaveKeycapText(): string
	local mode = UiTheme.GetPreferredInput()
	if mode == "Gamepad" then
		return "D-DOWN"
	end
	return getKeyString(LEAVE_KEY, "Q")
end

local function getJoinKeycapText(): string
	local mode = UiTheme.GetPreferredInput()
	if mode == "Gamepad" then
		return "D-UP"
	end
	return getKeyString(JOIN_INVITE_KEY, "J")
end

local function applyAdaptiveActionButtons()
	local isTouch = (UiTheme.GetPreferredInput() == "Touch")

	if hudLeaveBtn then
		if isTouch then
			hudLeaveBtn.Size = UDim2.fromOffset(52, 52) -- 44 real px at the phone scale
			UiTheme.ApplyButton(hudLeaveBtn, nil, { variant = "secondary", strokeColor = UiTheme.Palette.Stroke, textColor = UiTheme.Palette.Bone, cornerRadius = 2 })
			if hudLeaveContent then hudLeaveContent.Visible = false end
			if hudLeaveTouchIcon then
				hudLeaveTouchIcon.ImageColor3 = UiTheme.Palette.Bone
				hudLeaveTouchIcon.Visible = true
			end
		else
			hudLeaveBtn.Size = UDim2.fromOffset(134, 44)
			UiTheme.ApplyButton(hudLeaveBtn, nil, { variant = "secondary", strokeColor = UiTheme.Palette.Stroke, textColor = UiTheme.Palette.Bone, cornerRadius = 2 })
			if hudLeaveContent then hudLeaveContent.Visible = true end
			if hudLeaveTouchIcon then hudLeaveTouchIcon.Visible = false end
			if hudLeaveKeycap then hudLeaveKeycap.Visible = true end
			if hudLeaveKeycapLabel then hudLeaveKeycapLabel.Text = getLeaveKeycapText() end
			if hudLeaveTextLabel then
				hudLeaveTextLabel.Text = "LEAVE"
				hudLeaveTextLabel.TextColor3 = UiTheme.Palette.Bone
			end
		end
	end

	if partyJoinBtn then
		if isTouch then
			partyJoinBtn.Size = UDim2.fromOffset(44, 44)
			UiTheme.ApplyButton(partyJoinBtn, nil, { variant = "primary", cornerRadius = 2 })
			if partyJoinContent then partyJoinContent.Visible = false end
			if partyJoinTouchIcon then
				partyJoinTouchIcon.ImageColor3 = UiTheme.Palette.Bone
				partyJoinTouchIcon.Visible = true
			end
		else
			partyJoinBtn.Size = UDim2.fromOffset(112, 44)
			UiTheme.ApplyButton(partyJoinBtn, nil, { variant = "primary", cornerRadius = 2 })
			if partyJoinContent then partyJoinContent.Visible = true end
			if partyJoinTouchIcon then partyJoinTouchIcon.Visible = false end
			if partyJoinKeycap then partyJoinKeycap.Visible = true end
			if partyJoinKeycapLabel then partyJoinKeycapLabel.Text = getJoinKeycapText() end
			if partyJoinTextLabel then
				partyJoinTextLabel.Text = "JOIN"
				partyJoinTextLabel.TextColor3 = UiTheme.Palette.Bone
			end
		end
	end
end

local function getPartyPromptText(roomIdx: number): string
	local name = getDisplayNameForRoom(roomIdx)
	local from = localPlayer:GetAttribute("RZ_InviteFrom")
	local lead = if typeof(from) == "string" and from ~= ""
		then string.format("%s INVITED YOU TO %s", string.upper(from), name)
		else string.format("PARTY IN %s", name)
	if UiTheme.GetPreferredInput() == "Touch" then
		return lead .. " (TAP TO JOIN)"
	end
	return lead
end

-- === Bottom Hint Line Sync (collapsed on demand; zero em dashes) ===
-- On phones the centred LobbyActions strip (56% wide) runs into the touch SPRINT/CROUCH buttons,
-- which HudController places from 214 px off the right edge. Touch keeps the strip between the
-- thumbstick (left quarter) and those buttons; other inputs get the designed layout back.
type LobbyActionsDesign = { pos: UDim2, size: UDim2, anchor: Vector2 }
local lobbyActionsDesign: LobbyActionsDesign? = nil
local lobbyActionsScaleBound = false
local TOUCH_ACTION_BUTTONS_W = 214 + 12

local function layoutLobbyActions()
	local pg = localPlayer:FindFirstChild("PlayerGui")
	local lg = if pg then pg:FindFirstChild("LobbyGui") else nil
	local actions = if lg then lg:FindFirstChild("LobbyActions") else nil
	if not (lg and actions and actions:IsA("Frame")) then return end
	local design = lobbyActionsDesign
	if not design then
		design = { pos = actions.Position, size = actions.Size, anchor = actions.AnchorPoint }
		lobbyActionsDesign = design
	end
	local d = design :: LobbyActionsDesign
	local scaleObj = lg:FindFirstChild("RZ_DeviceScale")
	if scaleObj and scaleObj:IsA("UIScale") and not lobbyActionsScaleBound then
		lobbyActionsScaleBound = true
		scaleObj:GetPropertyChangedSignal("Scale"):Connect(layoutLobbyActions)
	end
	if UiTheme.GetPreferredInput() ~= "Touch" then
		actions.Position, actions.Size, actions.AnchorPoint = d.pos, d.size, d.anchor
		return
	end
	local s = if scaleObj and scaleObj:IsA("UIScale") then math.max(scaleObj.Scale, 0.01) else 1
	actions.AnchorPoint = Vector2.new(0, d.anchor.Y)
	actions.Position = UDim2.new(0.25, 0, d.pos.Y.Scale, d.pos.Y.Offset)
	actions.Size = UDim2.new(0.75, -TOUCH_ACTION_BUTTONS_W / s, d.size.Y.Scale, d.size.Y.Offset)
end

-- On phones the centred queue HUD lands on the lobby top bar. While queued the lifts list has
-- nothing to offer, so on touch the HUD takes its top-left slot and the list steps aside.
local function layoutQueueHud()
	local panel = hudPanel
	if not panel then return end
	local touch = UiTheme.GetPreferredInput() == "Touch"
	-- On a big screen it takes the same corner: centred, it and the START strip under it covered the player's head
	panel.AnchorPoint = Vector2.new(0, 0)
	panel.Position = if touch then UDim2.new(0, 16, 0, 12)
		elseif UiTheme.GetPreferredInput() == "Gamepad" then UDim2.new(0.05, 0, 0.03, 12)
		else UDim2.new(0, 24, 0, 12)
	local pg = localPlayer:FindFirstChild("PlayerGui")
	local lg = if pg then pg:FindFirstChild("LobbyGui") else nil
	local lifts = if lg then lg:FindFirstChild("DescentLiftsPanel") else nil
	if lifts and lifts:IsA("GuiObject") then
		lifts.Visible = not panel.Visible
	end
end

local function refreshLobbyBottomHint()
	local mode = UiTheme.GetPreferredInput()
	layoutLobbyActions()
	layoutQueueHud()
	local roomIdx = math.floor(tonumber(localPlayer:GetAttribute("RZ_QueueRoom")) or 0)
	local deniedIdx = math.floor(tonumber(localPlayer:GetAttribute("RZ_QueueDenied")) or 0)
	local inviteIdx = math.floor(tonumber(localPlayer:GetAttribute("RZ_PartyInvite")) or 0)

	if lobbyGearHintRef then
		-- Hide tips whenever the player is queued, entering a code, or has a party prompt, or when collapsed
		local hideForFocus = (roomIdx > 0) or (deniedIdx > 0) or codeEntryVisible or (inviteIdx > 0)
			or localPlayer:GetAttribute("RZ_LiftConsoleOpen") == true
		lobbyGearHintRef.Visible = (not hideForFocus) and lobbyTipsExpanded
		if lobbyTipsToggleBtn then
			lobbyTipsToggleBtn.Visible = not hideForFocus
			lobbyTipsToggleBtn.Text = if lobbyTipsExpanded then "HIDE CONTROLS" else "CONTROLS"
		end
	end

	if roomIdx > 0 then
		local displayName = getDisplayNameForRoom(roomIdx)
		local entry = roomsByIndex[roomIdx]
		local state = "Idle"
		if entry then
			local _, st = getRoomAttributes(entry.model)
			state = st
		end
		if state == "Teleporting" then
			HudController.UpdateLobbyBottomHint(
				string.format("%s: descending to Sector 0...", displayName),
				UiTheme.Palette.DangerText
			)
		elseif mode == "Touch" then
			HudController.UpdateLobbyBottomHint(
				string.format("Queued in %s. Tap leave to exit.", displayName),
				UiTheme.Palette.Signal
			)
		elseif mode == "Gamepad" then
			HudController.UpdateLobbyBottomHint(
				string.format("Queued in %s. [D-DOWN] Leave.", displayName),
				UiTheme.Palette.Signal
			)
		else
			HudController.UpdateLobbyBottomHint(
				string.format("Queued in %s. [%s] Leave.", displayName, getKeyString(LEAVE_KEY, "Q")),
				UiTheme.Palette.Signal
			)
		end
	elseif deniedIdx > 0 or codeEntryVisible then
		HudController.UpdateLobbyBottomHint("Private lift: enter 4-character access code.", UiTheme.Palette.Bone)
	elseif inviteIdx > 0 then
		local invName = getDisplayNameForRoom(inviteIdx)
		if mode == "Touch" then
			HudController.UpdateLobbyBottomHint(
				string.format("Invite to %s. Tap JOIN to board.", invName),
				UiTheme.Palette.Signal
			)
		elseif mode == "Gamepad" then
			HudController.UpdateLobbyBottomHint(
				string.format("Invite to %s. [D-UP] Join to board.", invName),
				UiTheme.Palette.Signal
			)
		else
			HudController.UpdateLobbyBottomHint(
				string.format("Invite to %s. [%s] Join to board.", invName, getKeyString(JOIN_INVITE_KEY, "J")),
				UiTheme.Palette.Signal
			)
		end
	else
		if mode == "Touch" then
			HudController.UpdateLobbyBottomHint(
				"Walk up to a lift to host or board. Use on-screen controls for Flashlight, Sprint, and Crouch.",
				UiTheme.Palette.Muted
			)
		elseif mode == "Gamepad" then
			HudController.UpdateLobbyBottomHint(
				"Walk up to a lift to host or board. [Y] Flashlight, [L3] Sprint, [B] Crouch.",
				UiTheme.Palette.Muted
			)
		else
			HudController.UpdateLobbyBottomHint(
				"Walk up to a lift to host or board. [F] Flashlight, [SHIFT] Sprint, [C] Crouch, [E] Lockers.",
				UiTheme.Palette.Muted
			)
		end
	end
end

-- === Client -> Server Actions ===
local function requestLeaveQueue()
	if not isLobbyActiveForLocalPlayer() then return end
	local roomIdx = math.floor(tonumber(localPlayer:GetAttribute("RZ_QueueRoom")) or 0)
	if roomIdx <= 0 then return end

	local entry = roomsByIndex[roomIdx]
	if entry then
		local _, state = getRoomAttributes(entry.model)
		if state == "Teleporting" then
			return
		end
	end

	local now = os.clock()
	if now - lastLeaveAt < ACTION_DEBOUNCE_SEC then return end
	lastLeaveAt = now

	AudioController.PlayUiClick(0.95)
	queueLeaveRemote = resolveRemote(queueLeaveRemote, "QueueLeave")
	if queueLeaveRemote then
		queueLeaveRemote:FireServer()
	end
end

local function requestTogglePrivateDifficulty()
	if not isLobbyActiveForLocalPlayer() then return end
	local roomIdx = math.floor(tonumber(localPlayer:GetAttribute("RZ_QueueRoom")) or 0)
	if roomIdx <= 0 then return end

	local entry = roomsByIndex[roomIdx]
	local currentDiff = "Standard"
	local state = "Idle"
	if entry then
		local _, st, _, _, _, _, diff = getRoomAttributes(entry.model)
		state = st
		currentDiff = diff
	elseif privateInfoByRoom[roomIdx] then
		currentDiff = privateInfoByRoom[roomIdx].difficulty
	end
	if state == "Teleporting" then return end

	local now = os.clock()
	if now - lastDifficultyAt < ACTION_DEBOUNCE_SEC then return end
	lastDifficultyAt = now

	local nextDiff = if currentDiff == "Hardcore" then "Standard" else "Hardcore"
	AudioController.PlayUiClick(if nextDiff == "Hardcore" then 0.88 else 1.08)

	queueSetDifficultyRemote = resolveRemote(queueSetDifficultyRemote, "QueueSetDifficulty")
	if queueSetDifficultyRemote then
		queueSetDifficultyRemote:FireServer(roomIdx, nextDiff)
	end
end

local function submitPrivateJoinCode()
	if not isLobbyActiveForLocalPlayer() then return end
	if not codeEntryVisible or codeEntryRoomIdx <= 0 then return end
	if not codeTextBox then return end

	local code = string.upper(string.gsub(codeTextBox.Text, "[^%w]", ""))
	code = string.sub(code, 1, 4)
	if #code < 4 then
		if codeFeedbackLabel then
			codeFeedbackLabel.Text = "Enter a 4-character access code."
			codeFeedbackLabel.TextColor3 = UiTheme.Palette.DangerText
		end
		if codeFeedbackStroke then
			codeFeedbackStroke.Color = UiTheme.Palette.Danger
		end
		AudioController.PlayUiError()
		return
	end

	local now = os.clock()
	if now - lastJoinCodeAt < ACTION_DEBOUNCE_SEC then return end
	lastJoinCodeAt = now

	AudioController.PlayUiClick(1.05)
	if codeFeedbackLabel then
		codeFeedbackLabel.Text = "Verifying access code..."
		codeFeedbackLabel.TextColor3 = UiTheme.Palette.Signal
	end
	if codeFeedbackStroke then
		codeFeedbackStroke.Color = UiTheme.Palette.Signal
	end

	queueJoinCodeRemote = resolveRemote(queueJoinCodeRemote, "QueueJoinCode")
	if queueJoinCodeRemote then
		queueJoinCodeRemote:FireServer(codeEntryRoomIdx, code)
	else
		if codeFeedbackLabel then
			codeFeedbackLabel.Text = "Queue service unavailable."
			codeFeedbackLabel.TextColor3 = UiTheme.Palette.DangerText
		end
		if codeFeedbackStroke then
			codeFeedbackStroke.Color = UiTheme.Palette.Danger
		end
	end
end

local function requestAcceptPartyInvite()
	if not isLobbyActiveForLocalPlayer() then return end
	local inviteIdx = math.floor(tonumber(localPlayer:GetAttribute("RZ_PartyInvite")) or 0)
	if inviteIdx <= 0 then return end
	local queuedIdx = math.floor(tonumber(localPlayer:GetAttribute("RZ_QueueRoom")) or 0)
	if queuedIdx == inviteIdx then return end

	local now = os.clock()
	if now - lastAcceptInviteAt < ACTION_DEBOUNCE_SEC then return end
	lastAcceptInviteAt = now

	AudioController.PlayUiClick(1.1)
	queueAcceptInviteRemote = resolveRemote(queueAcceptInviteRemote, "QueueAcceptInvite")
	if queueAcceptInviteRemote then
		queueAcceptInviteRemote:FireServer(inviteIdx)
	end
end

-- === Forward declaration for mutual HUD refresh ===
local refreshAllQueueUi: () -> ()
local refreshLobbyGuide: () -> ()

local function closeCodeEntryPanel()
	if not codeEntryVisible then return end
	codeEntryVisible = false
	codeEntryRoomIdx = 0
	codeSuccessToken += 1
	if codeTextBox and codeTextBox:IsFocused() then
		codeTextBox:ReleaseFocus()
	end
	refreshAllQueueUi()
end

local function refreshCodeInputTiles()
	local raw = if codeTextBox then codeTextBox.Text else ""
	local focused = (codeTextBox ~= nil and codeTextBox:IsFocused())
	local len = #raw
	for i, tile in ipairs(codeInputTiles) do
		local ch = string.sub(raw, i, i)
		if ch ~= "" then
			tile.label.Text = ch
			tile.label.TextColor3 = UiTheme.Palette.Bone
			tile.frame.BackgroundColor3 = UiTheme.Palette.PanelHi
			tile.stroke.Color = UiTheme.Palette.Signal
			tile.stroke.Thickness = 1
		elseif focused and i == math.min(len + 1, 4) then
			tile.label.Text = "_"
			tile.label.TextColor3 = UiTheme.Palette.Signal
			tile.frame.BackgroundColor3 = UiTheme.Palette.PanelHi
			tile.stroke.Color = UiTheme.Palette.Signal
			tile.stroke.Thickness = 1
		else
			tile.label.Text = "."
			tile.label.TextColor3 = UiTheme.Palette.Muted
			tile.frame.BackgroundColor3 = UiTheme.Palette.Bg
			tile.stroke.Color = UiTheme.Palette.Stroke
			tile.stroke.Thickness = 1
		end
	end
end

local function refreshHudCodeTiles(codeStr: string)
	local clean = string.upper(string.gsub(codeStr, "[^%w]", ""))
	for i, tile in ipairs(hudCodeTiles) do
		local ch = string.sub(clean, i, i)
		if ch ~= "" then
			tile.label.Text = ch
			tile.label.TextColor3 = UiTheme.Palette.Bone
			tile.frame.BackgroundColor3 = UiTheme.Palette.PanelHi
			tile.stroke.Color = UiTheme.Palette.Signal
			tile.stroke.Thickness = 1
		else
			tile.label.Text = "-"
			tile.label.TextColor3 = UiTheme.Palette.Muted
			tile.frame.BackgroundColor3 = UiTheme.Palette.Bg
			tile.stroke.Color = UiTheme.Palette.Stroke
			tile.stroke.Thickness = 1
		end
	end
end

local function openCodeEntryPanel(roomIdx: number)
	if roomIdx <= 0 then return end
	local isNewRoom = (not codeEntryVisible) or (codeEntryRoomIdx ~= roomIdx)
	codeEntryVisible = true
	codeEntryRoomIdx = roomIdx
	codeSuccessToken += 1

	if codeTitleLabel then
		codeTitleLabel.Text = string.format("PRIVATE LIFT // %s", getDisplayNameForRoom(roomIdx))
	end
	if isNewRoom then
		if codeTextBox then
			codeTextBox.Text = ""
		end
		if codeFeedbackLabel then
			codeFeedbackLabel.Text = "Enter 4-character access code."
			codeFeedbackLabel.TextColor3 = UiTheme.Palette.Muted
		end
		if codeFeedbackStroke then
			codeFeedbackStroke.Color = UiTheme.Palette.Stroke
		end
	end
	refreshCodeInputTiles()
	refreshAllQueueUi()
end

-- === Build Queue HUD, Code Entry Box, and Party Invite Prompt (inside RZ_QueueGui) ===
local function ensureQueueHud(playerGui: PlayerGui)
	local existing = playerGui:FindFirstChild("RZ_QueueGui")
	if existing then existing:Destroy() end
	table.clear(hudCodeTiles)
	table.clear(codeInputTiles)

	local sg = Instance.new("ScreenGui")
	sg.Name = "RZ_QueueGui"
	sg.DisplayOrder = 25
	sg.IgnoreGuiInset = false
	sg.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	sg.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	sg.ResetOnSpawn = false
	sg.Enabled = false
	sg.Parent = playerGui
	queueGui = sg
	UiTheme.ApplySelectionStyle(sg)

	-- 1. Main Queue HUD Panel (top-center, flat Facility Terminal v3 panel with mono countdown + LEAVE)
	local panel = Instance.new("Frame")
	panel.Name = "QueueHudPanel"
	panel.AnchorPoint = Vector2.new(0.5, 0)
	panel.Position = UDim2.new(0.5, 0, 0, 12)
	panel.Size = UDim2.new(0, 0, 0, 0)
	panel.AutomaticSize = Enum.AutomaticSize.XY
	panel.ClipsDescendants = true
	panel.Visible = false
	panel.ZIndex = 10
	panel.Parent = sg
	UiTheme.ApplyPanel(panel, {
		bg = UiTheme.Palette.Panel,
		transparency = 0.08,
		cornerRadius = 2,
		strokeColor = UiTheme.Palette.Stroke,
		strokeThickness = 1,
		strokeTransparency = 0,
	})
	hudPanel = panel
	hudStroke = panel:FindFirstChildOfClass("UIStroke")

	local sizeCon = Instance.new("UISizeConstraint")
	sizeCon.MinSize = Vector2.new(310, 58)
	sizeCon.MaxSize = Vector2.new(720, 190)
	sizeCon.Parent = panel

	local stack = Instance.new("Frame")
	stack.Name = "Stack"
	stack.Size = UDim2.new(0, 0, 0, 0)
	stack.AutomaticSize = Enum.AutomaticSize.XY
	stack.BackgroundTransparency = 1
	stack.ZIndex = 12
	stack.Parent = panel

	local stackPad = Instance.new("UIPadding")
	stackPad.PaddingLeft = UDim.new(0, 14)
	stackPad.PaddingRight = UDim.new(0, 12)
	stackPad.PaddingTop = UDim.new(0, 8)
	stackPad.PaddingBottom = UDim.new(0, 8)
	stackPad.Parent = stack

	local stackLayout = Instance.new("UIListLayout")
	stackLayout.FillDirection = Enum.FillDirection.Vertical
	stackLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	stackLayout.Padding = UDim.new(0, 8)
	stackLayout.SortOrder = Enum.SortOrder.LayoutOrder
	stackLayout.Parent = stack

	-- Row 1: State dot + Lift Name (with quiet mode suffix if non-standard) + Mono Count + Mono Countdown + Optional CODE toggle + LEAVE
	local row = Instance.new("Frame")
	row.Name = "Row"
	row.LayoutOrder = 1
	row.Size = UDim2.new(0, 0, 0, 44)
	row.AutomaticSize = Enum.AutomaticSize.X
	row.BackgroundTransparency = 1
	row.ZIndex = 12
	row.Parent = stack

	local rowLayout = Instance.new("UIListLayout")
	rowLayout.FillDirection = Enum.FillDirection.Horizontal
	rowLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	rowLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	rowLayout.Padding = UDim.new(0, 10)
	rowLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rowLayout.Parent = row

	local dot = Instance.new("Frame")
	dot.Name = "StateDot"
	dot.LayoutOrder = 1
	dot.Size = UDim2.fromOffset(8, 8)
	dot.BackgroundColor3 = UiTheme.Palette.Signal
	dot.BorderSizePixel = 0
	dot.ZIndex = 13
	dot.Parent = row
	local dotCorner = Instance.new("UICorner")
	dotCorner.CornerRadius = UDim.new(0, 2)
	dotCorner.Parent = dot
	hudDot = dot

	local info = Instance.new("TextLabel")
	info.Name = "QueueInfo"
	info.LayoutOrder = 2
	info.Size = UDim2.new(0, 0, 1, 0)
	info.AutomaticSize = Enum.AutomaticSize.X
	info.BackgroundTransparency = 1
	info.FontFace = UiTheme.FontFaces.HeaderHeavy
	info.Text = "LIFT 01"
	info.TextColor3 = UiTheme.Palette.Bone
	info.TextSize = 20
	info.TextXAlignment = Enum.TextXAlignment.Left
	info.TextYAlignment = Enum.TextYAlignment.Center
	info.ZIndex = 13
	info.Parent = row
	hudInfoLabel = info

	local countLbl = Instance.new("TextLabel")
	countLbl.Name = "CountLabel"
	countLbl.LayoutOrder = 3
	countLbl.Size = UDim2.new(0, 0, 1, 0)
	countLbl.AutomaticSize = Enum.AutomaticSize.X
	countLbl.BackgroundTransparency = 1
	countLbl.FontFace = UiTheme.FontFaces.Mono
	countLbl.Text = "0/6"
	countLbl.TextColor3 = UiTheme.Palette.Muted
	countLbl.TextSize = 20
	countLbl.TextXAlignment = Enum.TextXAlignment.Center
	countLbl.TextYAlignment = Enum.TextYAlignment.Center
	countLbl.ZIndex = 14
	countLbl.Parent = row
	hudCountLabel = countLbl

	-- Crew as filled squares: readable without parsing "2/6"
	local pipsRow = Instance.new("Frame")
	pipsRow.Name = "CrewPips"
	pipsRow.LayoutOrder = 3
	pipsRow.Size = UDim2.new(0, 0, 0, 16)
	pipsRow.AutomaticSize = Enum.AutomaticSize.X
	pipsRow.BackgroundTransparency = 1
	pipsRow.ZIndex = 13
	pipsRow.Parent = row
	local pipsLayout = Instance.new("UIListLayout")
	pipsLayout.FillDirection = Enum.FillDirection.Horizontal
	pipsLayout.Padding = UDim.new(0, 4)
	pipsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	pipsLayout.Parent = pipsRow
	for i = 1, 8 do
		local pip = Instance.new("Frame")
		pip.Name = "Pip" .. i
		pip.LayoutOrder = i
		pip.Size = UDim2.fromOffset(10, 16)
		pip.BorderSizePixel = 0
		pip.Visible = false
		pip.ZIndex = 14
		pip.Parent = pipsRow
	end
	hudPipsRow = pipsRow

	-- Mono Countdown Box (Signal normally -> DangerText ONLY in the last 5 seconds / Launching / Teleporting)
	local cdBox = Instance.new("Frame")
	cdBox.Name = "CountdownBox"
	cdBox.LayoutOrder = 4
	cdBox.Size = UDim2.new(0, 0, 0, 36)
	cdBox.AutomaticSize = Enum.AutomaticSize.X
	cdBox.BackgroundColor3 = UiTheme.Palette.Bg
	cdBox.BorderSizePixel = 0
	cdBox.ZIndex = 13
	cdBox.Parent = row
	local cdCorner = Instance.new("UICorner")
	cdCorner.CornerRadius = UDim.new(0, 2)
	cdCorner.Parent = cdBox
	local cdStroke = Instance.new("UIStroke")
	cdStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	cdStroke.Color = UiTheme.Palette.Stroke
	cdStroke.Thickness = 1
	cdStroke.Parent = cdBox
	local cdPad = Instance.new("UIPadding")
	cdPad.PaddingLeft = UDim.new(0, 10)
	cdPad.PaddingRight = UDim.new(0, 10)
	cdPad.Parent = cdBox

	local cdLbl = Instance.new("TextLabel")
	cdLbl.Name = "CountdownLabel"
	cdLbl.Size = UDim2.new(0, 0, 1, 0)
	cdLbl.AutomaticSize = Enum.AutomaticSize.X
	cdLbl.BackgroundTransparency = 1
	cdLbl.FontFace = UiTheme.FontFaces.Mono
	cdLbl.Text = "STANDBY"
	cdLbl.TextColor3 = UiTheme.Palette.Muted
	cdLbl.TextSize = 20
	cdLbl.TextXAlignment = Enum.TextXAlignment.Center
	cdLbl.TextYAlignment = Enum.TextYAlignment.Center
	cdLbl.ZIndex = 14
	cdLbl.Parent = cdBox
	hudCountdownLabel = cdLbl

	-- Optional Private Code / Mode Collapse Toggle (appears only in Private lifts)
	local privToggle = Instance.new("TextButton")
	privToggle.Name = "Btn_TogglePrivate"
	privToggle.LayoutOrder = 5
	privToggle.Size = UDim2.fromOffset(74, 44)
	privToggle.Text = ""
	privToggle.Visible = false
	privToggle.Active = true
	privToggle.ZIndex = 14
	privToggle.Parent = row
	UiTheme.ApplyButton(privToggle, nil, { variant = "secondary", strokeColor = UiTheme.Palette.Stroke, cornerRadius = 2 })
	bindButtonHoverAudio(privToggle)
	hudPrivateToggleBtn = privToggle

	local privToggleLbl = Instance.new("TextLabel")
	privToggleLbl.Name = "Label"
	privToggleLbl.Size = UDim2.new(1, -8, 1, 0)
	privToggleLbl.Position = UDim2.fromOffset(4, 0)
	privToggleLbl.BackgroundTransparency = 1
	privToggleLbl.FontFace = UiTheme.FontFaces.Mono
	privToggleLbl.Text = "CODE"
	privToggleLbl.TextColor3 = UiTheme.Palette.Bone
	privToggleLbl.TextSize = 12
	privToggleLbl.Active = false
	privToggleLbl.Interactable = false
	privToggleLbl.ZIndex = 16
	privToggleLbl.Parent = privToggle
	hudPrivateToggleLabel = privToggleLbl

	privToggle.Activated:Connect(function()
		AudioController.PlayUiClick(1.05)
		privateDetailsExpanded = not privateDetailsExpanded
		refreshAllQueueUi()
	end)

	-- LEAVE is quiet on purpose, START is the action here (44 px tall; Keycap + Label on KB/Gamepad, 44x44 Touch button on Touch)
	local leaveBtn = Instance.new("TextButton")
	leaveBtn.Name = "Btn_LeaveQueue"
	leaveBtn.LayoutOrder = 6
	leaveBtn.Size = UDim2.fromOffset(134, 44)
	leaveBtn.Text = ""
	leaveBtn.Active = true
	leaveBtn.ZIndex = 14
	leaveBtn.Parent = row
	UiTheme.ApplyButton(leaveBtn, nil, { variant = "secondary", strokeColor = UiTheme.Palette.Stroke, textColor = UiTheme.Palette.Bone, cornerRadius = 2 })
	bindButtonHoverAudio(leaveBtn)
	hudLeaveBtn = leaveBtn

	local leaveContent = Instance.new("Frame")
	leaveContent.Name = "Content"
	leaveContent.Size = UDim2.fromScale(1, 1)
	leaveContent.BackgroundTransparency = 1
	leaveContent.Active = false
	leaveContent.Interactable = false
	leaveContent.ZIndex = 16
	leaveContent.Parent = leaveBtn
	hudLeaveContent = leaveContent

	local leaveLayout = Instance.new("UIListLayout")
	leaveLayout.FillDirection = Enum.FillDirection.Horizontal
	leaveLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	leaveLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	leaveLayout.Padding = UDim.new(0, 8)
	leaveLayout.SortOrder = Enum.SortOrder.LayoutOrder
	leaveLayout.Parent = leaveContent

	local leaveKeycap = UiTheme.MakeKeycap(leaveContent, getLeaveKeycapText())
	leaveKeycap.Name = "LeaveKeycap"
	leaveKeycap.LayoutOrder = 1
	leaveKeycap.ZIndex = 17
	hudLeaveKeycap = leaveKeycap
	local lkLbl = leaveKeycap:FindFirstChild("Label")
	if lkLbl and lkLbl:IsA("TextLabel") then
		lkLbl.ZIndex = 18
		hudLeaveKeycapLabel = lkLbl
	end

	local leaveText = Instance.new("TextLabel")
	leaveText.Name = "Label"
	leaveText.LayoutOrder = 2
	leaveText.Size = UDim2.new(0, 0, 1, 0)
	leaveText.AutomaticSize = Enum.AutomaticSize.X
	leaveText.BackgroundTransparency = 1
	leaveText.FontFace = UiTheme.FontFaces.Button
	leaveText.Text = "LEAVE"
	leaveText.TextColor3 = UiTheme.Palette.DangerText
	leaveText.TextSize = 20
	leaveText.TextXAlignment = Enum.TextXAlignment.Center
	leaveText.TextYAlignment = Enum.TextYAlignment.Center
	leaveText.Active = false
	leaveText.Interactable = false
	leaveText.ZIndex = 17
	leaveText.Parent = leaveContent
	hudLeaveTextLabel = leaveText

	local leaveTouchIcon = Instance.new("ImageLabel")
	leaveTouchIcon.Name = "TouchIcon"
	leaveTouchIcon.AnchorPoint = Vector2.new(0.5, 0.5)
	leaveTouchIcon.Position = UDim2.fromScale(0.5, 0.5)
	leaveTouchIcon.Size = UDim2.fromOffset(20, 20)
	leaveTouchIcon.BackgroundTransparency = 1
	leaveTouchIcon.Image = UiTheme.Icons.close
	leaveTouchIcon.ImageColor3 = UiTheme.Palette.DangerText
	leaveTouchIcon.ScaleType = Enum.ScaleType.Fit
	leaveTouchIcon.Visible = false
	leaveTouchIcon.Active = false
	leaveTouchIcon.Interactable = false
	leaveTouchIcon.ZIndex = 17
	leaveTouchIcon.Parent = leaveBtn
	hudLeaveTouchIcon = leaveTouchIcon

	leaveBtn.Activated:Connect(function()
		requestLeaveQueue()
	end)

	local help = Instance.new("TextLabel")
	help.Name = "HelpLine"
	help.LayoutOrder = 3
	help.Size = UDim2.new(0, 0, 0, 22)
	help.AutomaticSize = Enum.AutomaticSize.X
	help.BackgroundTransparency = 1
	help.TextXAlignment = Enum.TextXAlignment.Left
	help.Text = ""
	help.ZIndex = 13
	help.Parent = stack
	UiTheme.ApplyBody(help, 16, UiTheme.Palette.Bone)
	hudHelpLabel = help

	-- Lobby guide (bottom centre, above the CONTROLS toggle)
	local guide = Instance.new("Frame")
	guide.Name = "LobbyGuide"
	guide.AnchorPoint = Vector2.new(0.5, 1)
	guide.Position = UDim2.new(0.5, 0, 1, -72)
	guide.Size = UDim2.fromOffset(330, 66)
	guide.Visible = false
	guide.ZIndex = 9
	guide.Parent = sg
	UiTheme.ApplyPanel(guide, { bg = UiTheme.Palette.Bg, transparency = 0.14, cornerRadius = 2, strokeColor = UiTheme.Palette.Bone, strokeTransparency = 0.45 })
	guidePanel = guide
	local gTitle = Instance.new("TextLabel")
	gTitle.Name = "Title"
	gTitle.Position = UDim2.fromOffset(0, 7)
	gTitle.Size = UDim2.new(1, 0, 0, 28)
	gTitle.BackgroundTransparency = 1
	gTitle.FontFace = UiTheme.FontFaces.HeaderHeavy
	gTitle.TextSize = 24
	gTitle.TextColor3 = UiTheme.Palette.Bone
	gTitle.Text = "BOARD A LIFT"
	gTitle.ZIndex = 10
	gTitle.Parent = guide
	guideTitle = gTitle
	local gSub = Instance.new("TextLabel")
	gSub.Name = "Sub"
	gSub.Position = UDim2.fromOffset(0, 36)
	gSub.Size = UDim2.new(1, 0, 0, 20)
	gSub.BackgroundTransparency = 1
	gSub.Text = ""
	gSub.ZIndex = 10
	gSub.Parent = guide
	UiTheme.ApplyBody(gSub, 16, UiTheme.Palette.Bone)
	guideSub = gSub

	-- Row 2: Private Code in Mono with Keycap-Styled Characters + Host Difficulty Toggle (collapsible on demand)
	local privRow = Instance.new("Frame")
	privRow.Name = "PrivateControlsRow"
	privRow.LayoutOrder = 2
	privRow.Size = UDim2.new(0, 0, 0, 44)
	privRow.AutomaticSize = Enum.AutomaticSize.X
	privRow.BackgroundTransparency = 1
	privRow.Visible = false
	privRow.ZIndex = 12
	privRow.Parent = stack
	hudPrivateRow = privRow

	local privLayout = Instance.new("UIListLayout")
	privLayout.FillDirection = Enum.FillDirection.Horizontal
	privLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	privLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	privLayout.Padding = UDim.new(0, 10)
	privLayout.SortOrder = Enum.SortOrder.LayoutOrder
	privLayout.Parent = privRow

	local codeChip = Instance.new("Frame")
	codeChip.Name = "CodeChip"
	codeChip.LayoutOrder = 1
	codeChip.Size = UDim2.new(0, 0, 0, 38)
	codeChip.AutomaticSize = Enum.AutomaticSize.X
	codeChip.BackgroundColor3 = UiTheme.Palette.Bg
	codeChip.BorderSizePixel = 0
	codeChip.ZIndex = 13
	codeChip.Parent = privRow

	local codeChipCorner = Instance.new("UICorner")
	codeChipCorner.CornerRadius = UDim.new(0, 2)
	codeChipCorner.Parent = codeChip

	local codeChipStroke = Instance.new("UIStroke")
	codeChipStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	codeChipStroke.Color = UiTheme.Palette.Stroke
	codeChipStroke.Thickness = 1
	codeChipStroke.Transparency = 0
	codeChipStroke.Parent = codeChip

	local codeChipPad = Instance.new("UIPadding")
	codeChipPad.PaddingLeft = UDim.new(0, 10)
	codeChipPad.PaddingRight = UDim.new(0, 10)
	codeChipPad.Parent = codeChip

	local codeChipLayout = Instance.new("UIListLayout")
	codeChipLayout.FillDirection = Enum.FillDirection.Horizontal
	codeChipLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	codeChipLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	codeChipLayout.Padding = UDim.new(0, 6)
	codeChipLayout.SortOrder = Enum.SortOrder.LayoutOrder
	codeChipLayout.Parent = codeChip

	local codeLbl = Instance.new("TextLabel")
	codeLbl.Name = "CodeLabel"
	codeLbl.LayoutOrder = 0
	codeLbl.Size = UDim2.new(0, 0, 1, 0)
	codeLbl.AutomaticSize = Enum.AutomaticSize.X
	codeLbl.BackgroundTransparency = 1
	codeLbl.FontFace = UiTheme.FontFaces.Mono
	codeLbl.Text = "CODE"
	codeLbl.TextColor3 = UiTheme.Palette.Muted
	codeLbl.TextSize = 12
	codeLbl.TextXAlignment = Enum.TextXAlignment.Left
	codeLbl.TextYAlignment = Enum.TextYAlignment.Center
	codeLbl.ZIndex = 14
	codeLbl.Parent = codeChip
	hudCodeLabel = codeLbl

	for i = 1, 4 do
		local tile = makeCodeCharTile(codeChip, i, 26, 28, 15, 14)
		table.insert(hudCodeTiles, tile)
	end

	local diffBtn = Instance.new("TextButton")
	diffBtn.Name = "Btn_DifficultyToggle"
	diffBtn.LayoutOrder = 2
	diffBtn.Size = UDim2.fromOffset(172, 44)
	diffBtn.Text = ""
	diffBtn.Active = true
	diffBtn.Visible = false
	diffBtn.ZIndex = 14
	diffBtn.Parent = privRow
	UiTheme.ApplyButton(diffBtn, nil, { variant = "secondary", strokeColor = UiTheme.Palette.Stroke, cornerRadius = 2 })
	bindButtonHoverAudio(diffBtn)
	hudDiffBtn = diffBtn

	local diffLbl = Instance.new("TextLabel")
	diffLbl.Name = "Label"
	diffLbl.Size = UDim2.new(1, -16, 1, 0)
	diffLbl.Position = UDim2.fromOffset(8, 0)
	diffLbl.BackgroundTransparency = 1
	diffLbl.FontFace = UiTheme.FontFaces.Button
	diffLbl.Text = "MODE: STANDARD"
	diffLbl.TextColor3 = UiTheme.Palette.Bone
	diffLbl.TextSize = 14
	diffLbl.TextXAlignment = Enum.TextXAlignment.Center
	diffLbl.TextYAlignment = Enum.TextYAlignment.Center
	diffLbl.Active = false
	diffLbl.Interactable = false
	diffLbl.ZIndex = 16
	diffLbl.Parent = diffBtn
	hudDiffLabel = diffLbl

	diffBtn.Activated:Connect(function()
		requestTogglePrivateDifficulty()
	end)

	-- 2. Denied Player Private Code Entry Panel (appears on demand, Facility Terminal v3 base layer)
	local cPanel = Instance.new("Frame")
	cPanel.Name = "CodeEntryPanel"
	cPanel.AnchorPoint = Vector2.new(0.5, 0.5)
	cPanel.Position = UDim2.new(0.5, 0, 0.60, 0)
	cPanel.Size = UDim2.fromOffset(396, 186)
	cPanel.ClipsDescendants = true
	cPanel.Visible = false
	cPanel.ZIndex = 16
	cPanel.Parent = sg
	UiTheme.ApplyPanel(cPanel, {
		bg = UiTheme.Palette.Panel,
		transparency = 0.06,
		cornerRadius = 2,
		strokeColor = UiTheme.Palette.Stroke,
		strokeThickness = 1,
		strokeTransparency = 0,
	})
	codePanel = cPanel

	local cTitle = Instance.new("TextLabel")
	cTitle.Name = "Title"
	cTitle.Position = UDim2.new(0, 16, 0, 12)
	cTitle.Size = UDim2.new(1, -76, 0, 22)
	cTitle.BackgroundTransparency = 1
	cTitle.FontFace = UiTheme.FontFaces.HeaderHeavy
	cTitle.Text = "PRIVATE LIFT // LIFT 06"
	cTitle.TextColor3 = UiTheme.Palette.Bone
	cTitle.TextSize = 18
	cTitle.TextXAlignment = Enum.TextXAlignment.Left
	cTitle.TextYAlignment = Enum.TextYAlignment.Center
	cTitle.TextTruncate = Enum.TextTruncate.AtEnd
	cTitle.ZIndex = 18
	cTitle.Parent = cPanel
	codeTitleLabel = cTitle

	local cSub = Instance.new("TextLabel")
	cSub.Name = "SubTitle"
	cSub.Position = UDim2.new(0, 16, 0, 35)
	cSub.Size = UDim2.new(1, -76, 0, 16)
	cSub.BackgroundTransparency = 1
	cSub.FontFace = UiTheme.FontFaces.Body
	cSub.Text = "Security keycode required to enter."
	cSub.TextColor3 = UiTheme.Palette.Muted
	cSub.TextSize = 13
	cSub.TextXAlignment = Enum.TextXAlignment.Left
	cSub.TextYAlignment = Enum.TextYAlignment.Center
	cSub.ZIndex = 18
	cSub.Parent = cPanel

	local cClose = Instance.new("TextButton")
	cClose.Name = "Btn_CloseCode"
	cClose.AnchorPoint = Vector2.new(1, 0)
	cClose.Position = UDim2.new(1, -12, 0, 10)
	cClose.Size = UDim2.fromOffset(44, 44)
	cClose.Text = "X"
	cClose.TextSize = 16
	cClose.Active = true
	cClose.ZIndex = 19
	cClose.Parent = cPanel
	UiTheme.ApplyButton(cClose, nil, { variant = "danger", cornerRadius = 2, fontFace = UiTheme.FontFaces.Button })
	bindButtonHoverAudio(cClose)

	cClose.Activated:Connect(function()
		AudioController.PlayUiClick(0.9)
		closeCodeEntryPanel()
	end)

	-- 4 Keycap-styled mono character tiles + overlaid transparent TextBox (keeps native keyboard & touch input)
	local slotsHolder = Instance.new("Frame")
	slotsHolder.Name = "CodeSlotsHolder"
	slotsHolder.Position = UDim2.fromOffset(16, 66)
	slotsHolder.Size = UDim2.fromOffset(212, 50)
	slotsHolder.BackgroundTransparency = 1
	slotsHolder.ZIndex = 18
	slotsHolder.Parent = cPanel

	local slotsRow = Instance.new("Frame")
	slotsRow.Name = "CodeSlotsRow"
	slotsRow.Size = UDim2.fromScale(1, 1)
	slotsRow.BackgroundTransparency = 1
	slotsRow.ZIndex = 18
	slotsRow.Parent = slotsHolder

	local slotsLayout = Instance.new("UIListLayout")
	slotsLayout.FillDirection = Enum.FillDirection.Horizontal
	slotsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	slotsLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	slotsLayout.Padding = UDim.new(0, 8)
	slotsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	slotsLayout.Parent = slotsRow

	for i = 1, 4 do
		local tile = makeCodeCharTile(slotsRow, i, 47, 48, 22, 18)
		table.insert(codeInputTiles, tile)
	end

	local cBox = Instance.new("TextBox")
	cBox.Name = "CodeInput"
	cBox.Position = UDim2.fromOffset(16, 66)
	cBox.Size = UDim2.fromOffset(212, 50)
	cBox.BackgroundTransparency = 1
	cBox.BorderSizePixel = 0
	cBox.ClearTextOnFocus = false
	cBox.FontFace = UiTheme.FontFaces.Mono
	cBox.PlaceholderText = ""
	cBox.Text = ""
	cBox.TextTransparency = 1
	cBox.TextStrokeTransparency = 1
	cBox.TextSize = 22
	cBox.TextXAlignment = Enum.TextXAlignment.Center
	cBox.TextYAlignment = Enum.TextYAlignment.Center
	cBox.ZIndex = 20
	cBox.Parent = cPanel
	codeTextBox = cBox

	cBox:GetPropertyChangedSignal("Text"):Connect(function()
		local raw = cBox.Text
		local cleaned = string.sub(string.upper(string.gsub(raw, "[^%w]", "")), 1, 4)
		if cleaned ~= raw then
			cBox.Text = cleaned
		end
		refreshCodeInputTiles()
	end)

	cBox.Focused:Connect(function()
		refreshCodeInputTiles()
	end)

	cBox.FocusLost:Connect(function(enterPressed: boolean)
		refreshCodeInputTiles()
		if enterPressed then
			submitPrivateJoinCode()
		end
	end)

	local cSubmit = UiTheme.MakeButton(cPanel, "Btn_SubmitCode", "SUBMIT", "primary", nil)
	cSubmit.AnchorPoint = Vector2.new(1, 0)
	cSubmit.Position = UDim2.new(1, -16, 0, 68)
	cSubmit.Size = UDim2.fromOffset(138, 46)
	cSubmit.Active = true
	cSubmit.ZIndex = 18
	bindButtonHoverAudio(cSubmit)

	cSubmit.Activated:Connect(function()
		submitPrivateJoinCode()
	end)

	-- Inline Feedback Banner (hairline box + text, zero left accent stripe)
	local cFeedbackFrame = Instance.new("Frame")
	cFeedbackFrame.Name = "FeedbackBanner"
	cFeedbackFrame.Position = UDim2.new(0, 16, 1, -46)
	cFeedbackFrame.Size = UDim2.new(1, -32, 0, 32)
	cFeedbackFrame.BackgroundColor3 = UiTheme.Palette.Bg
	cFeedbackFrame.BorderSizePixel = 0
	cFeedbackFrame.ZIndex = 18
	cFeedbackFrame.Parent = cPanel
	local fbCorner = Instance.new("UICorner")
	fbCorner.CornerRadius = UDim.new(0, 2)
	fbCorner.Parent = cFeedbackFrame
	local fbStroke = Instance.new("UIStroke")
	fbStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	fbStroke.Color = UiTheme.Palette.Stroke
	fbStroke.Thickness = 1
	fbStroke.Parent = cFeedbackFrame
	codeFeedbackStroke = fbStroke

	local cFeedback = Instance.new("TextLabel")
	cFeedback.Name = "FeedbackLabel"
	cFeedback.Position = UDim2.new(0, 10, 0, 0)
	cFeedback.Size = UDim2.new(1, -20, 1, 0)
	cFeedback.BackgroundTransparency = 1
	cFeedback.FontFace = UiTheme.FontFaces.Body
	cFeedback.Text = "Enter 4-character access code."
	cFeedback.TextColor3 = UiTheme.Palette.Muted
	cFeedback.TextSize = 13
	cFeedback.TextTruncate = Enum.TextTruncate.AtEnd
	cFeedback.TextXAlignment = Enum.TextXAlignment.Left
	cFeedback.TextYAlignment = Enum.TextYAlignment.Center
	cFeedback.ZIndex = 19
	cFeedback.Parent = cFeedbackFrame
	codeFeedbackLabel = cFeedback

	refreshCodeInputTiles()

	-- 3. Party Invite Prompt Panel (appears on demand, Facility Terminal v3 base layer)
	local pPanel = Instance.new("Frame")
	pPanel.Name = "PartyInvitePanel"
	pPanel.AnchorPoint = Vector2.new(0.5, 0)
	pPanel.Position = UDim2.new(0.5, 0, 0, 12)
	pPanel.Size = UDim2.new(0, 0, 0, 56)
	pPanel.AutomaticSize = Enum.AutomaticSize.X
	pPanel.ClipsDescendants = true
	pPanel.Visible = false
	pPanel.ZIndex = 14
	pPanel.Parent = sg
	UiTheme.ApplyPanel(pPanel, {
		bg = UiTheme.Palette.Panel,
		transparency = 0.08,
		cornerRadius = 2,
		strokeColor = UiTheme.Palette.Signal,
		strokeThickness = 1,
		strokeTransparency = 0,
	})
	partyPanel = pPanel

	local pSizeCon = Instance.new("UISizeConstraint")
	pSizeCon.MinSize = Vector2.new(280, 56)
	pSizeCon.MaxSize = Vector2.new(600, 62)
	pSizeCon.Parent = pPanel

	local pRow = Instance.new("Frame")
	pRow.Name = "Row"
	pRow.Size = UDim2.new(0, 0, 1, 0)
	pRow.AutomaticSize = Enum.AutomaticSize.X
	pRow.BackgroundTransparency = 1
	pRow.ZIndex = 15
	pRow.Parent = pPanel

	local pPad = Instance.new("UIPadding")
	pPad.PaddingLeft = UDim.new(0, 14)
	pPad.PaddingRight = UDim.new(0, 10)
	pPad.PaddingTop = UDim.new(0, 6)
	pPad.PaddingBottom = UDim.new(0, 6)
	pPad.Parent = pRow

	local pLayout = Instance.new("UIListLayout")
	pLayout.FillDirection = Enum.FillDirection.Horizontal
	pLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	pLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	pLayout.Padding = UDim.new(0, 12)
	pLayout.SortOrder = Enum.SortOrder.LayoutOrder
	pLayout.Parent = pRow

	local pLbl = Instance.new("TextLabel")
	pLbl.Name = "PromptText"
	pLbl.LayoutOrder = 1
	pLbl.Size = UDim2.new(0, 0, 1, 0)
	pLbl.AutomaticSize = Enum.AutomaticSize.X
	pLbl.BackgroundTransparency = 1
	pLbl.FontFace = UiTheme.FontFaces.Header
	pLbl.Text = "PARTY IN LIFT 03"
	pLbl.TextColor3 = UiTheme.Palette.Bone
	pLbl.TextSize = 16
	pLbl.TextXAlignment = Enum.TextXAlignment.Left
	pLbl.TextYAlignment = Enum.TextYAlignment.Center
	pLbl.ZIndex = 16
	pLbl.Parent = pRow
	partyPromptLabel = pLbl

	local pJoin = Instance.new("TextButton")
	pJoin.Name = "Btn_JoinParty"
	pJoin.LayoutOrder = 2
	pJoin.Size = UDim2.fromOffset(112, 44)
	pJoin.Text = ""
	pJoin.Active = true
	pJoin.ZIndex = 16
	pJoin.Parent = pRow
	UiTheme.ApplyButton(pJoin, nil, { variant = "primary", cornerRadius = 2 })
	bindButtonHoverAudio(pJoin)
	partyJoinBtn = pJoin

	local pJoinContent = Instance.new("Frame")
	pJoinContent.Name = "Content"
	pJoinContent.Size = UDim2.fromScale(1, 1)
	pJoinContent.BackgroundTransparency = 1
	pJoinContent.Active = false
	pJoinContent.Interactable = false
	pJoinContent.ZIndex = 18
	pJoinContent.Parent = pJoin
	partyJoinContent = pJoinContent

	local pJoinLayout = Instance.new("UIListLayout")
	pJoinLayout.FillDirection = Enum.FillDirection.Horizontal
	pJoinLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	pJoinLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	pJoinLayout.Padding = UDim.new(0, 8)
	pJoinLayout.SortOrder = Enum.SortOrder.LayoutOrder
	pJoinLayout.Parent = pJoinContent

	local pJoinKeycap = UiTheme.MakeKeycap(pJoinContent, getJoinKeycapText())
	pJoinKeycap.Name = "JoinKeycap"
	pJoinKeycap.LayoutOrder = 1
	pJoinKeycap.ZIndex = 19
	partyJoinKeycap = pJoinKeycap
	local pjkLbl = pJoinKeycap:FindFirstChild("Label")
	if pjkLbl and pjkLbl:IsA("TextLabel") then
		pjkLbl.ZIndex = 20
		partyJoinKeycapLabel = pjkLbl
	end

	local pJoinText = Instance.new("TextLabel")
	pJoinText.Name = "Label"
	pJoinText.LayoutOrder = 2
	pJoinText.Size = UDim2.new(0, 0, 1, 0)
	pJoinText.AutomaticSize = Enum.AutomaticSize.X
	pJoinText.BackgroundTransparency = 1
	pJoinText.FontFace = UiTheme.FontFaces.Button
	pJoinText.Text = "JOIN"
	pJoinText.TextColor3 = UiTheme.Palette.Bone
	pJoinText.TextSize = 15
	pJoinText.TextXAlignment = Enum.TextXAlignment.Center
	pJoinText.TextYAlignment = Enum.TextYAlignment.Center
	pJoinText.Active = false
	pJoinText.Interactable = false
	pJoinText.ZIndex = 19
	pJoinText.Parent = pJoinContent
	partyJoinTextLabel = pJoinText

	local pJoinTouchIcon = Instance.new("ImageLabel")
	pJoinTouchIcon.Name = "TouchIcon"
	pJoinTouchIcon.AnchorPoint = Vector2.new(0.5, 0.5)
	pJoinTouchIcon.Position = UDim2.fromScale(0.5, 0.5)
	pJoinTouchIcon.Size = UDim2.fromOffset(20, 20)
	pJoinTouchIcon.BackgroundTransparency = 1
	pJoinTouchIcon.Image = UiTheme.Icons.play
	pJoinTouchIcon.ImageColor3 = UiTheme.Palette.Bone
	pJoinTouchIcon.ScaleType = Enum.ScaleType.Fit
	pJoinTouchIcon.Visible = false
	pJoinTouchIcon.Active = false
	pJoinTouchIcon.Interactable = false
	pJoinTouchIcon.ZIndex = 19
	pJoinTouchIcon.Parent = pJoin
	partyJoinTouchIcon = pJoinTouchIcon

	pJoin.Activated:Connect(function()
		requestAcceptPartyInvite()
	end)

	applyAdaptiveActionButtons()
end

-- === Refresh Local Queue HUD, Private Controls, Code Entry & Party Invite ===
-- Picks the lift worth walking to (one with a crew waiting, else the nearest free one) and says where it is.
-- Hidden once the player is close enough for the lift console to take over.
local GUIDE_NEAR_DIST = 22
local HALL_DOORWAY = Vector3.new(0, 4, 30) -- the only way from the entrance room into the lift hall
refreshLobbyGuide = function()
	local panel = guidePanel
	if not (panel and queueGui) then return end
	local hrpPos = getLocalHrpPosition()
	local cam = workspace.CurrentCamera
	local busy = (tonumber(localPlayer:GetAttribute("RZ_QueueRoom")) or 0) > 0
		or (tonumber(localPlayer:GetAttribute("RZ_PartyInvite")) or 0) > 0
		or codeEntryVisible or lobbyTipsExpanded
		or localPlayer:GetAttribute("RZ_LiftConsoleOpen") == true
	local best: RoomEntry? = nil
	local bestDist = math.huge
	local bestCrew = false
	local nearest = math.huge
	if hrpPos and cam and not busy and isLobbyActiveForLocalPlayer() then
		for _, entry in pairs(roomsByIndex) do
			local pos = getRoomReferencePosition(entry)
			if pos then
				local _, state, count, maxPlayers = getRoomAttributes(entry.model)
				local dist = (pos - hrpPos).Magnitude
				nearest = math.min(nearest, dist)
				local crew = state == "Filling" and count > 0 and count < maxPlayers
				if crew or state == "Idle" then
					if (crew and not bestCrew) or (crew == bestCrew and dist < bestDist) then
						best, bestDist, bestCrew = entry, dist, crew
					end
				end
			end
		end
	end
	local target = if best then getRoomReferencePosition(best) else nil
	if not (best and target and cam) or nearest < GUIDE_NEAR_DIST then
		panel.Visible = false
		return
	end

	-- In the entrance room the way to any lift is the doorway, not the straight line through the wall
	if hrpPos and hrpPos.Z < HALL_DOORWAY.Z then target = HALL_DOORWAY end
	local rel = (cam :: Camera).CFrame:PointToObjectSpace(target :: Vector3)
	local ang = math.deg(math.atan2(rel.X, -rel.Z))
	local where = if math.abs(ang) <= 45 then "ahead"
		elseif math.abs(ang) >= 135 then "behind you"
		elseif ang > 0 then "on your right"
		else "on your left"
	local name, _, count, maxPlayers = getRoomAttributes((best :: RoomEntry).model)
	if guideTitle then
		guideTitle.Text = if bestCrew then "JOIN " .. string.upper(name) else "BOARD A LIFT"
	end
	if guideSub then
		guideSub.Text = if bestCrew
			then string.format("Crew waiting, %d of %d aboard. It is %s.", count, maxPlayers, where)
			else string.format("The lift hall is %s.", where)
	end
	-- Phones: sit in the gap between the thumbstick and the sprint and crouch buttons
	local scaleObj = queueGui:FindFirstChild("RZ_DeviceScale")
	local s = if scaleObj and scaleObj:IsA("UIScale") then math.max(scaleObj.Scale, 0.01) else 1
	panel.Position = if UiTheme.GetPreferredInput() == "Touch"
		then UDim2.new(0.625, -TOUCH_ACTION_BUTTONS_W / s / 2, 1, -72)
		else UDim2.new(0.5, 0, 1, -72)
	panel.Visible = true
end

-- The spawn faces the sealed service lift. Turn the view once, on arrival, to the hall the player needs.
local function faceLiftHallOnArrival()
	faceHallToken += 1
	local tok = faceHallToken
	task.spawn(function()
		local held, turns = 0, 0
		for _ = 1, 40 do
			task.wait(0.1)
			if tok ~= faceHallToken or not isLobbyActiveForLocalPlayer() then return end
			local cam = workspace.CurrentCamera
			local pos = getLocalHrpPosition()
			local hall = hallCentroid
			if cam and pos and hall and cam.CameraType == Enum.CameraType.Custom then
				local flat = Vector3.new(hall.X - pos.X, 0, hall.Z - pos.Z)
				if flat.Magnitude <= 12 then return end
				local dir = flat.Unit
				local look = cam.CFrame.LookVector * Vector3.new(1, 0, 1)
				-- The camera module can overwrite the first turn while the character settles: check that it stuck
				if look.Magnitude > 0.01 and look.Unit:Dot(dir) > 0.8 then
					held += 1
					if held >= 4 then return end
				else
					held = 0
					turns += 1
					if turns > 3 then return end -- the player is steering: leave the view alone
					-- The touch camera drops a CFrame written while it runs; it adopts one when it takes over from Scriptable
					cam.CameraType = Enum.CameraType.Scriptable
					cam.CFrame = CFrame.lookAt(pos - dir * 11 + Vector3.new(0, 4.5, 0), pos + dir * 10 + Vector3.new(0, 2, 0))
					RunService.Heartbeat:Wait()
					if cam.CameraType == Enum.CameraType.Scriptable then cam.CameraType = Enum.CameraType.Custom end
				end
			end
		end
	end)
end

refreshAllQueueUi = function()
	if not queueGui then return end

	local matchServer = isMatchServer()
	local inMatch = isInMatchOrNotLobby()
	local inMenu = localPlayer:GetAttribute("InMenu") == true

	if matchServer or inMatch then
		stopAllHallAudio()
		queueGui.Enabled = false
		if hudPanel then hudPanel.Visible = false end
		if codePanel then codePanel.Visible = false end
		if partyPanel then partyPanel.Visible = false end
		codeEntryVisible = false
		codeEntryRoomIdx = 0
		lastHudBeep = -1
		if matchServer then
			fadeOutDescent(true)
		elseif fadeActive then
			-- Studio transition: fade back in cleanly right as the match scene begins
			fadeOutDescent(false, 0.20)
		end
		return
	end

	if inMenu then
		stopAllHallAudio()
		queueGui.Enabled = false
		if hudPanel then hudPanel.Visible = false end
		if codePanel then codePanel.Visible = false end
		if partyPanel then partyPanel.Visible = false end
		lastHudBeep = -1
		fadeOutDescent(true)
		return
	end

	local roomIdx = math.floor(tonumber(localPlayer:GetAttribute("RZ_QueueRoom")) or 0)
	local inviteIdx = math.floor(tonumber(localPlayer:GetAttribute("RZ_PartyInvite")) or 0)

	-- Track room join/leave transitions for arrival ding & private cache cleanup
	if roomIdx ~= lastQueuedRoomIdx then
		if lastQueuedRoomIdx > 0 and lastQueuedRoomIdx ~= roomIdx then
			privateInfoByRoom[lastQueuedRoomIdx] = nil
		end
		if roomIdx > 0 then
			-- Item 7: subtle arrival ding when joining a lift
			AudioController.PlayKey("LiftArrivalAlert", 1.06, 0.42)
			-- Hide code entry box immediately on entering any lift
			codeEntryVisible = false
			codeEntryRoomIdx = 0
			-- Default private controls open when first entering a Private lift so host can see the code, collapsible via CODE button
			privateDetailsExpanded = true
		end
		lastQueuedRoomIdx = roomIdx
	end

	-- 1. Main Queue HUD
	local showQueueHud = (roomIdx > 0)
	if showQueueHud then
		local entry = roomsByIndex[roomIdx]
		local displayName = string.format("LIFT %02d", roomIdx)
		local state = "Idle"
		local count = 1
		local maxPlayers = Config.MaxPlayers
		local countdown = 0
		local mode = "Public"
		local difficulty = "Standard"
		local hostUserId = 0

		if entry then
			displayName, state, count, maxPlayers, countdown, mode, difficulty, hostUserId = getRoomAttributes(entry.model)
		end

		local _statusText, _statusColor, accentColor = formatStatusAndColors(state, countdown)
		local cdText, cdColor = formatHudCountdown(state, countdown, count)
		local critical = isCountdownCritical(state, countdown)

		if hudInfoLabel then
			local suffix = ""
			if mode == "Solo" then
				suffix = " // SOLO"
			elseif mode == "Private" then
				suffix = if difficulty == "Hardcore" then " // FRIENDS HC" else " // FRIENDS"
			elseif difficulty == "Hardcore" then
				suffix = " // HARDCORE"
			end
			hudInfoLabel.Text = string.upper(displayName) .. suffix
		end
		if hudCountLabel then
			hudCountLabel.Text = string.format("%d/%d", count, maxPlayers)
			hudCountLabel.TextColor3 = if count > 0 then UiTheme.Palette.Bone else UiTheme.Palette.Muted
		end
		-- A phone panel wide enough for everything lay over the player. There the timer takes the place of the crew
		-- squares while it runs, and without one the line below already says what is happening.
		local touch = UiTheme.GetPreferredInput() == "Touch"
		-- Under the open SETUP console the strip shrinks to its leave button: the rest showed through behind the title
		local leaveOnly = localPlayer:GetAttribute("RZ_LiftConsoleOpen") == true
		for _, it in ipairs({ hudDot, hudInfoLabel, hudCountLabel, hudHelpLabel }) do
			(it :: GuiObject).Visible = not leaveOnly
		end
		local timed = countdown > 0 or state == "Launching" or state == "Teleporting"
		local cdBox = if hudCountdownLabel then hudCountdownLabel.Parent else nil
		if cdBox and cdBox:IsA("Frame") then cdBox.Visible = (not touch or timed) and not leaveOnly end
		local limits = if hudPanel then hudPanel:FindFirstChildOfClass("UISizeConstraint") else nil
		if limits then limits.MinSize = Vector2.new(if leaveOnly then 78 elseif touch then 270 else 310, 58) end
		if hudPipsRow then
			hudPipsRow.Visible = not leaveOnly and (not touch or not (timed or mode == "Private" or difficulty == "Hardcore"))
			for i = 1, 8 do
				local pip = hudPipsRow:FindFirstChild("Pip" .. i)
				if pip and pip:IsA("Frame") then
					pip.Visible = i <= maxPlayers
					pip.BackgroundColor3 = if i <= count then UiTheme.Palette.Bone else UiTheme.Palette.Stroke
				end
			end
		end
		if hudHelpLabel then
			local hosting = hostUserId ~= 0 and hostUserId == localPlayer.UserId
			hudHelpLabel.Text = getQueueHelpText(state, countdown, hosting, touch)
			hudHelpLabel.TextColor3 = if critical then UiTheme.Palette.DangerText else UiTheme.Palette.Bone
		end
		if hudCountdownLabel then
			hudCountdownLabel.Text = cdText
			hudCountdownLabel.TextColor3 = cdColor
			if critical and countdown > 0 and countdown ~= lastCountdownPop then
				lastCountdownPop = countdown
				if not GuiService.ReducedMotionEnabled then
					UiTheme.Pop(hudCountdownLabel, 1.08, 0.14)
				end
			elseif countdown <= 0 or not critical then
				lastCountdownPop = -1
			end
		end
		if hudStroke then
			hudStroke.Color = if critical then UiTheme.Palette.Danger else UiTheme.Palette.Stroke
		end
		if hudDot then
			hudDot.BackgroundColor3 = if critical then UiTheme.Palette.Danger else accentColor
		end
		if hudLeaveBtn then
			local canLeave = (state ~= "Teleporting")
			hudLeaveBtn.Visible = canLeave
			hudLeaveBtn.Active = canLeave
		end

		-- Private lift code in mono keycaps + host difficulty toggle (collapsible on demand)
		local pInfo = privateInfoByRoom[roomIdx]
		local isPrivate = (mode == "Private") or (pInfo ~= nil and pInfo.code ~= "")
		local isHost = (hostUserId ~= 0 and hostUserId == localPlayer.UserId)
			or (pInfo ~= nil and pInfo.isHost == true)
		local codeText = if pInfo and pInfo.code ~= "" then pInfo.code else ""
		local effectiveDiff = if entry then difficulty elseif pInfo then pInfo.difficulty else "Standard"
		-- Retired: access codes and the HUD difficulty toggle moved to the lift host console (LiftHostController)
		local hasPrivateControls = false and isPrivate and (codeText ~= "" or isHost) and (state ~= "Teleporting")

		if hudPrivateToggleBtn then
			hudPrivateToggleBtn.Visible = hasPrivateControls
			if hudPrivateToggleLabel then
				hudPrivateToggleLabel.Text = if privateDetailsExpanded then "HIDE" else "CODE"
			end
		end

		if hudPrivateRow then
			local showPrivRow = hasPrivateControls and privateDetailsExpanded
			hudPrivateRow.Visible = showPrivRow
			if showPrivRow then
				if hudCodeLabel then
					hudCodeLabel.Text = if codeText ~= "" then "CODE" else "PRIVATE"
				end
				refreshHudCodeTiles(codeText)
				if hudDiffBtn then
					local canToggleDiff = isHost and (state == "Filling" or state == "Idle")
					hudDiffBtn.Visible = canToggleDiff
					hudDiffBtn.Active = canToggleDiff
					if canToggleDiff then
						if effectiveDiff == "Hardcore" then
							if hudDiffLabel then
								hudDiffLabel.Text = "MODE: HARDCORE"
								hudDiffLabel.TextColor3 = UiTheme.Palette.DangerText
							end
							UiTheme.ApplyButton(hudDiffBtn, nil, { variant = "danger", cornerRadius = 2 })
						else
							if hudDiffLabel then
								hudDiffLabel.Text = "MODE: STANDARD"
								hudDiffLabel.TextColor3 = UiTheme.Palette.Bone
							end
							UiTheme.ApplyButton(hudDiffBtn, nil, { variant = "secondary", strokeColor = UiTheme.Palette.Stroke, cornerRadius = 2 })
						end
					end
				end
			end
		end

		if hudPanel then
			hudPanel.Visible = (state ~= "Teleporting")
		end

		-- Audio countdown beep for final 3 seconds in local player's queued lift
		if (state == "Filling" or state == "Launching") and countdown > 0 and countdown <= 3 then
			if countdown ~= lastHudBeep then
				lastHudBeep = countdown
				AudioController.PlayCountdownBeep(countdown)
			end
		else
			lastHudBeep = -1
		end

		-- Item 6: Full-screen fade on Teleporting; clear smoothly on non-Teleporting
		if state == "Teleporting" then
			fadeInDescent(displayName)
		elseif fadeActive then
			fadeOutDescent(false, 0)
		end
	else
		if hudPanel then hudPanel.Visible = false end
		lastHudBeep = -1
		if fadeActive then
			-- Brief 0.30s hold prevents a 1-frame lobby flash in Studio right before MatchService flips InMatch
			fadeOutDescent(false, 0.30)
		end
	end

	-- 2. Denied Player Code Entry Box (Item 9B)
	local showCodeBox = codeEntryVisible and (roomIdx <= 0)
	if codePanel then
		codePanel.Visible = showCodeBox
	end

	-- 3. Party Invite Prompt (Item 10)
	local showPartyPrompt = (inviteIdx > 0) and (inviteIdx ~= roomIdx)
	if partyPanel then
		partyPanel.Visible = showPartyPrompt
		if showPartyPrompt then
			local yPos = if (hudPanel and hudPanel.Visible)
				then (if (hudPrivateRow and hudPrivateRow.Visible) then 174 else 120)
				else 12
			partyPanel.Position = UDim2.new(0.5, 0, 0, yPos)
			if partyPromptLabel then
				partyPromptLabel.Text = getPartyPromptText(inviteIdx)
			end
		end
	end

	refreshLobbyGuide()
	queueGui.Enabled = (hudPanel ~= nil and hudPanel.Visible) or showCodeBox or showPartyPrompt
		or (guidePanel ~= nil and guidePanel.Visible)
	syncOverviewAndStatusBoard()
	refreshLobbyBottomHint()
end

-- === Server -> Client QueueInfo Handler (Item 9) ===
local function handleQueueInfo(payload: any)
	if typeof(payload) ~= "table" then return end
	-- Host console traffic ({ kind = "HostResult" | "RoomInfo" }) belongs to LiftHostController
	if payload.kind ~= nil then return end

	local rIdx = math.floor(tonumber(payload.roomIndex) or 0)

	-- Case 1: Code entry reply ({ roomIndex, ok = true } or { roomIndex, ok = false, err = "BAD_CODE" })
	if payload.ok ~= nil then
		if payload.ok == true then
			codeSuccessToken += 1
			local tok = codeSuccessToken
			AudioController.PlayUiClick(1.22)
			if codeFeedbackLabel then
				codeFeedbackLabel.Text = "Access granted. Walk into the lift."
				codeFeedbackLabel.TextColor3 = UiTheme.Palette.Signal
			end
			if codeFeedbackStroke then
				codeFeedbackStroke.Color = UiTheme.Palette.Signal
			end
			task.delay(2.2, function()
				if codeSuccessToken == tok and codeEntryVisible then
					closeCodeEntryPanel()
				end
			end)
		else
			local errStr = tostring(payload.err or "BAD_CODE")
			local msg = if errStr == "BAD_CODE" or errStr == ""
				then "Incorrect code."
				else string.gsub(errStr, "_", " ")
			AudioController.PlayUiError()
			if codeFeedbackLabel then
				codeFeedbackLabel.Text = msg
				codeFeedbackLabel.TextColor3 = UiTheme.Palette.DangerText
			end
			if codeFeedbackStroke then
				codeFeedbackStroke.Color = UiTheme.Palette.Danger
			end
		end
		return
	end

	-- Case 2: Private lift host/member info ({ roomIndex, code, isHost, difficulty })
	if rIdx <= 0 then
		rIdx = math.floor(tonumber(localPlayer:GetAttribute("RZ_QueueRoom")) or 0)
	end
	if rIdx > 0 then
		local existing = privateInfoByRoom[rIdx]
		local codeStr = if typeof(payload.code) == "string"
			then string.upper(payload.code)
			elseif existing then existing.code
			else ""
		local isHost = if payload.isHost ~= nil
			then (payload.isHost == true)
			elseif existing then existing.isHost
			else false
		local diff = if typeof(payload.difficulty) == "string" and payload.difficulty ~= ""
			then payload.difficulty
			elseif existing then existing.difficulty
			else "Standard"

		privateInfoByRoom[rIdx] = {
			code = codeStr,
			isHost = isHost,
			difficulty = diff,
		}
		refreshAllQueueUi()
	end
end

local function bindQueueInfoRemote(rem: RemoteEvent)
	if boundQueueInfoRemote == rem then return end
	boundQueueInfoRemote = rem
	rem.OnClientEvent:Connect(handleQueueInfo)
end

-- === Server Role / Match State Sync ===
local function refreshAllServerRole()
	local match = isMatchServer()
	for _, entry in pairs(roomsByIndex) do
		if entry.surfaceGui then
			entry.surfaceGui.Enabled = not match
		end
	end
	if statusBoardGui then
		statusBoardGui.Enabled = not match
	end
	if match or isInMatchOrNotLobby() then
		stopAllHallAudio()
	end
	refreshAllQueueUi()
end

-- === Bind Individual Queue Room ===
local function bindRoom(room: Model, playerGui: PlayerGui)
	if roomsByModel[room] then return end
	local idx = getRoomIndexAttr(room)
	if idx <= 0 then return end

	local screen = room:FindFirstChild("Screen") or room:WaitForChild("Screen", 5)
	local screenPart: BasePart? = if screen and screen:IsA("BasePart") then screen else nil

	local gateVisual = room:FindFirstChild("GateVisual") or room:WaitForChild("GateVisual", 5)
	local rawDoorL = if gateVisual then gateVisual:FindFirstChild("lift_doorL", true) else nil
	local rawDoorR = if gateVisual then gateVisual:FindFirstChild("lift_doorR", true) else nil
	local doorL: BasePart? = if rawDoorL and rawDoorL:IsA("BasePart") then rawDoorL else nil
	local doorR: BasePart? = if rawDoorR and rawDoorR:IsA("BasePart") then rawDoorR else nil

	local openL = if doorL and typeof(doorL:GetAttribute("OpenCFrame")) == "CFrame" then doorL:GetAttribute("OpenCFrame") :: CFrame else nil
	local closedL = if doorL and typeof(doorL:GetAttribute("ClosedCFrame")) == "CFrame" then doorL:GetAttribute("ClosedCFrame") :: CFrame else nil
	local openR = if doorR and typeof(doorR:GetAttribute("OpenCFrame")) == "CFrame" then doorR:GetAttribute("OpenCFrame") :: CFrame else nil
	local closedR = if doorR and typeof(doorR:GetAttribute("ClosedCFrame")) == "CFrame" then doorR:GetAttribute("ClosedCFrame") :: CFrame else nil

	local exitInst = room:FindFirstChild("ExitPoint")
	local exitPoint: BasePart? = if exitInst and exitInst:IsA("BasePart") then exitInst else nil

	local cabFolder = room:FindFirstChild("Cab")
	local rawLampAnchor = if cabFolder then cabFolder:FindFirstChild("CabLampAnchor") else nil
	local cabLampAnchor: BasePart? = if rawLampAnchor and rawLampAnchor:IsA("BasePart") then rawLampAnchor else nil
	local rawCabLight = if cabLampAnchor
		then (cabLampAnchor:FindFirstChild("CabLight") or cabLampAnchor:FindFirstChildOfClass("PointLight"))
		else room:FindFirstChild("CabLight", true)
	local cabLight: PointLight? = if rawCabLight and rawCabLight:IsA("PointLight") then rawCabLight else nil
	local cabBaseBright = if cabLight and cabLight.Brightness > 0.1 then cabLight.Brightness else 1.8

	local entry: RoomEntry = {
		model = room,
		roomIndex = idx,
		screenPart = screenPart,
		surfaceGui = nil,
		panelStroke = nil,
		divider = nil,
		displayNameLabel = nil,
		modeTagBg = nil,
		modeTagStroke = nil,
		modeTagLock = nil,
		modeTagLabel = nil,
		countLabel = nil,
		statusDot = nil,
		statusLabel = nil,
		pipsRow = nil,
		pips = {},
		builtMaxPlayers = 0,
		doorL = doorL,
		doorR = doorR,
		openL = openL,
		closedL = closedL,
		openR = openR,
		closedR = closedR,
		doorsClosed = false,
		tweenL = nil,
		tweenR = nil,
		exitPoint = exitPoint,
		cabLampAnchor = cabLampAnchor,
		cabLight = cabLight,
		cabLightBaseBrightness = cabBaseBright,
		cabLightPanel = nil,
		launchAlarmSound = nil,
		conns = {},
	}

	roomsByModel[room] = entry
	roomsByIndex[idx] = entry

	resolveCabLightPanel(entry)
	buildRoomSurfaceGui(entry, playerGui)
	recomputeHallHumAnchor()

	-- Snap doors to current state immediately for late joiners
	updateRoomVisuals(entry, true)
	syncOwnGateBeams()
	syncOverviewAndStatusBoard()

	local function onRoomAttrChanged()
		updateRoomVisuals(entry, false)
		syncOverviewAndStatusBoard()
		local queuedIdx = math.floor(tonumber(localPlayer:GetAttribute("RZ_QueueRoom")) or 0)
		local inviteIdx = math.floor(tonumber(localPlayer:GetAttribute("RZ_PartyInvite")) or 0)
		if queuedIdx == entry.roomIndex or inviteIdx == entry.roomIndex or codeEntryRoomIdx == entry.roomIndex then
			refreshAllQueueUi()
		end
	end

	for _, attrName in ipairs({ "State", "Count", "Countdown", "DisplayName", "MaxPlayers", "Mode", "Difficulty", "HostUserId" }) do
		table.insert(entry.conns, room:GetAttributeChangedSignal(attrName):Connect(onRoomAttrChanged))
	end

	if math.floor(tonumber(localPlayer:GetAttribute("RZ_QueueRoom")) or 0) == idx then
		refreshAllQueueUi()
	end
end

-- === Watch QueueHall, QueueRooms, Dressing & StatusBoard ===
local function watchQueueHall(playerGui: PlayerGui)
	task.spawn(function()
		local lobby = workspace:WaitForChild("Lobby", 15)
		if not lobby then return end
		local queueHall = lobby:WaitForChild("QueueHall", 15)
		if not queueHall then return end
		queueHallRef = queueHall

		-- Watch optional big StatusBoard (never block if missing)
		local existingBoard = queueHall:FindFirstChild("StatusBoard")
		if existingBoard then
			buildStatusBoardGui(existingBoard, playerGui)
		end

		-- Watch Dressing for CabInterior_<n> neon panels
		local function bindDressing(dressing: Instance)
			dressingFolderRef = dressing
			for _, entry in pairs(roomsByIndex) do
				resolveCabLightPanel(entry)
			end
			dressing.ChildAdded:Connect(function(child)
				local idx = tonumber(string.match(child.Name, "^CabInterior_(%d+)$"))
				if idx and roomsByIndex[idx] then
					resolveCabLightPanel(roomsByIndex[idx])
				end
			end)
		end
		local existingDressing = queueHall:FindFirstChild("Dressing")
		if existingDressing then
			bindDressing(existingDressing)
		end

		queueHall.ChildAdded:Connect(function(child)
			if child.Name == "StatusBoard" then
				task.defer(function()
					if child.Parent == queueHall then
						buildStatusBoardGui(child, playerGui)
					end
				end)
			elseif child.Name == "Dressing" then
				bindDressing(child)
			end
		end)

		queueHall.ChildRemoved:Connect(function(child)
			if child.Name == "StatusBoard" then
				statusBoardPart = nil
				if statusBoardGui then
					statusBoardGui:Destroy()
					statusBoardGui = nil
				end
				table.clear(statusBoardRows)
			end
		end)

		local queueRooms = queueHall:WaitForChild("QueueRooms", 15)
		if not queueRooms then
			liftsScanCompleted = true
			syncOverviewAndStatusBoard()
			return
		end

		for _, child in ipairs(queueRooms:GetChildren()) do
			if child:IsA("Model") then
				task.spawn(bindRoom, child, playerGui)
			end
		end
		liftsScanCompleted = true
		syncOverviewAndStatusBoard()

		queueRooms.ChildAdded:Connect(function(child)
			if child:IsA("Model") then
				task.spawn(bindRoom, child, playerGui)
			end
		end)
	end)
end

-- === Lightweight Heartbeat: Cab Red Blink, Positional Hall Audio Gating, Code Box Walk-Away ===
local function startLobbyLoop()
	local accum = 0
	RunService.Heartbeat:Connect(function(dt: number)
		accum += dt
		if accum < 0.12 then return end
		accum = 0

		if not isLobbyActiveForLocalPlayer() then
			stopAllHallAudio()
			return
		end

		local blinkOn = (math.floor(os.clock() * 4.5) % 2) == 0
		local hrpPos = getLocalHrpPosition()

		-- Hall ambient hum: play quietly only when near QueueHall
		if hallHumSound and hallHumSound.Parent and hallCentroid and hrpPos then
			local distToHall = (hrpPos - hallCentroid).Magnitude
			if distToHall <= 72 then
				if not hallHumSound.IsPlaying then
					hallHumSound:Play()
				end
			else
				if hallHumSound.IsPlaying then
					hallHumSound:Stop()
				end
			end
		end

		refreshLobbyGuide()
		if queueGui and guidePanel then
			queueGui.Enabled = guidePanel.Visible
				or (hudPanel ~= nil and hudPanel.Visible)
				or (codePanel ~= nil and codePanel.Visible)
				or (partyPanel ~= nil and partyPanel.Visible)
		end

		-- Per-room cab light blink & positional launching alarm
		for _, entry in pairs(roomsByIndex) do
			local _, state = getRoomAttributes(entry.model)
			if state == "Launching" then
				applyCabLightForState(entry, state, blinkOn)
			end
			updateRoomLaunchAlarm(entry, state)
		end

		-- Code entry auto-hide when RZ_QueueDenied == 0 and player walks away (and not typing)
		if codeEntryVisible and codeEntryRoomIdx > 0 then
			local deniedAttr = math.floor(tonumber(localPlayer:GetAttribute("RZ_QueueDenied")) or 0)
			if deniedAttr <= 0 then
				local typing = (codeTextBox ~= nil and codeTextBox:IsFocused())
				if not typing then
					local entry = roomsByIndex[codeEntryRoomIdx]
					local refPos = if entry then getRoomReferencePosition(entry) else nil
					if hrpPos and refPos and (hrpPos - refPos).Magnitude > CODE_WALK_AWAY_DIST then
						closeCodeEntryPanel()
					end
				end
			end
		end
	end)
end

-- === Wire Live Hover/Press, Collapsible Secondary Info & v3 Base Layer Polish on LobbyGui ===
local function wireLobbyGuiRuntimePolish(playerGui: PlayerGui)
	task.spawn(function()
		local lg = playerGui:WaitForChild("LobbyGui", 10)
		if not (lg and lg:IsA("ScreenGui")) then return end

		UiTheme.ApplySelectionStyle(lg)

		-- Polish HudController's DescentLiftsPanel into flat v3 base layer + collapse button + empty state
		local liftsPanel = lg:FindFirstChild("DescentLiftsPanel")
		if liftsPanel and liftsPanel:IsA("Frame") then
			lobbyLiftsPanelRef = liftsPanel
			UiTheme.ApplyPanel(liftsPanel, { cornerRadius = 2, strokeColor = UiTheme.Palette.Stroke, transparency = 0.10 })
			local content = liftsPanel:FindFirstChild("Content")
			if content then
				local pad = content:FindFirstChildOfClass("UIPadding")
				if pad then
					pad.PaddingTop = UDim.new(0, 2)
					pad.PaddingBottom = UDim.new(0, 8)
				end
				local hdrRow = content:FindFirstChild("HeaderRow")
				if hdrRow and hdrRow:IsA("Frame") then
					hdrRow.Size = UDim2.new(1, 0, 0, 44)
					local meta = hdrRow:FindFirstChild("Meta")
					if meta and meta:IsA("TextLabel") then
						meta.Visible = false
					end
					local existingToggle = hdrRow:FindFirstChild("Btn_ToggleLifts")
					if existingToggle then existingToggle:Destroy() end
					local toggleBtn = Instance.new("TextButton")
					toggleBtn.Name = "Btn_ToggleLifts"
					toggleBtn.AnchorPoint = Vector2.new(1, 0.5)
					toggleBtn.Position = UDim2.new(1, 0, 0.5, 0)
					toggleBtn.Size = UDim2.fromOffset(72, 44)
					toggleBtn.Text = "HIDE"
					toggleBtn.TextSize = 18
					toggleBtn.Active = true
					toggleBtn.ZIndex = 8
					toggleBtn.Parent = hdrRow
					UiTheme.ApplyButton(toggleBtn, nil, {
						variant = "secondary",
						strokeColor = UiTheme.Palette.Stroke,
						textColor = UiTheme.Palette.Bone,
						cornerRadius = 2,
						fontFace = UiTheme.FontFaces.Mono,
					})
					bindButtonHoverAudio(toggleBtn)
					toggleBtn.Activated:Connect(function()
						AudioController.PlayUiClick(1.05)
						liftsUserCollapsed = not liftsUserCollapsed
						syncLobbyLiftsVisualState()
					end)
					lobbyToggleLiftsBtn = toggleBtn
					-- Ensure header button is clickable even if HudController set panel.Interactable = false
					liftsPanel.Active = true
					liftsPanel.Interactable = true
				end

				local div = content:FindFirstChild("Divider")
				if div and div:IsA("Frame") then
					div.Position = UDim2.fromOffset(0, 46)
				end

				local rows = content:FindFirstChild("LiftRows")
				if rows and rows:IsA("Frame") then
					rows.Position = UDim2.fromOffset(0, 52)
					rows.Size = UDim2.new(1, 0, 1, -52)
					lobbyLiftsRowsRef = rows
				end

				local existingEmpty = content:FindFirstChild("EmptyLiftsLabel")
				if existingEmpty then existingEmpty:Destroy() end
				local emptyLbl = Instance.new("TextLabel")
				emptyLbl.Name = "EmptyLiftsLabel"
				emptyLbl.Position = UDim2.fromOffset(0, 54)
				emptyLbl.Size = UDim2.new(1, 0, 0, 44)
				emptyLbl.BackgroundTransparency = 1
				emptyLbl.Text = "Scanning lobby lifts..."
				emptyLbl.TextWrapped = true
				emptyLbl.TextXAlignment = Enum.TextXAlignment.Left
				emptyLbl.TextYAlignment = Enum.TextYAlignment.Center
				emptyLbl.Visible = false
				emptyLbl.ZIndex = 7
				emptyLbl.Parent = content
				UiTheme.ApplyBody(emptyLbl, 13, UiTheme.Palette.Muted)
				lobbyEmptyLiftsLbl = emptyLbl
			end
			if not liftsCollapseDefaulted then
				liftsCollapseDefaulted = true
				-- Six rows of the same words hide the room; the guide line covers the common case and SHOW opens the list
				liftsUserCollapsed = true
			end
			syncLobbyLiftsVisualState()
		end

		local topBar = lg:FindFirstChild("LobbyTopBar")
		if topBar then
			local btnSpecs = {
				{ name = "Btn_LobbyPhantom", variant = "secondary" :: UiTheme.ButtonVariant, stroke = UiTheme.Palette.Stroke },
				{ name = "Btn_LobbyLoadout", variant = "secondary" :: UiTheme.ButtonVariant, stroke = UiTheme.Palette.Stroke },
				{ name = "Btn_LobbyShop", variant = "secondary" :: UiTheme.ButtonVariant, stroke = UiTheme.Palette.Stroke },
				{ name = "Btn_BackMenu", variant = "secondary" :: UiTheme.ButtonVariant, stroke = UiTheme.Palette.Stroke },
			}
			for _, spec in ipairs(btnSpecs) do
				local btn = topBar:FindFirstChild(spec.name)
				if btn and btn:IsA("TextButton") then
					UiTheme.ApplyButton(btn, nil, { variant = spec.variant, strokeColor = spec.stroke, cornerRadius = 2 })
					bindButtonHoverAudio(btn)
					local lbl = btn:FindFirstChild("Label")
					local text = if lbl and lbl:IsA("TextLabel") then lbl else btn
					local cap = text:FindFirstChildOfClass("UITextSizeConstraint")
					if cap then cap:Destroy() end
					text.TextSize = if UiTheme.GetPreferredInput() == "Touch" then 16 else 20
					text.TextColor3 = UiTheme.Palette.Bone
				end
			end
		end

		local actions = lg:FindFirstChild("LobbyActions")
		if actions and actions:IsA("Frame") then
			local readyBtn = actions:FindFirstChild("Btn_Ready")
			if readyBtn and readyBtn:IsA("TextButton") then
				UiTheme.ApplyButton(readyBtn, nil, { variant = "primary", cornerRadius = 2 })
				bindButtonHoverAudio(readyBtn)
			end
			local gearHint = actions:FindFirstChild("GearHint")
			if gearHint and gearHint:IsA("TextLabel") then
				local oldBar = gearHint:FindFirstChild("AccentBar")
				if oldBar then oldBar:Destroy() end
				UiTheme.ApplyPanel(gearHint, { cornerRadius = 2, strokeColor = UiTheme.Palette.Stroke, transparency = 0.12 })
				UiTheme.ApplyBody(gearHint, 13, UiTheme.Palette.Muted)
				gearHint.Position = UDim2.new(0.5, 0, 1, -48)
				gearHint.Visible = false
				lobbyGearHintRef = gearHint

				local oldToggle = actions:FindFirstChild("Btn_ToggleLobbyTips")
				if oldToggle then oldToggle:Destroy() end
				local tipBtn = Instance.new("TextButton")
				tipBtn.Name = "Btn_ToggleLobbyTips"
				tipBtn.AnchorPoint = Vector2.new(0.5, 1)
				tipBtn.Position = UDim2.new(0.5, 0, 1, 0)
				tipBtn.Size = UDim2.fromOffset(126, 44)
				tipBtn.Text = "CONTROLS"
				tipBtn.TextSize = 18
				tipBtn.Active = true
				tipBtn.ZIndex = 3
				tipBtn.Parent = actions
				UiTheme.ApplyButton(tipBtn, nil, {
					variant = "secondary",
					strokeColor = UiTheme.Palette.Stroke,
					textColor = UiTheme.Palette.Bone,
					cornerRadius = 2,
					fontFace = UiTheme.FontFaces.Mono,
				})
				bindButtonHoverAudio(tipBtn)
				tipBtn.Activated:Connect(function()
					AudioController.PlayUiClick(1.05)
					lobbyTipsExpanded = not lobbyTipsExpanded
					refreshLobbyBottomHint()
				end)
				lobbyTipsToggleBtn = tipBtn
			end
		end

		local cdBanner = lg:FindFirstChild("CountdownBanner")
		local cdTxt = if cdBanner then cdBanner:FindFirstChild("CountdownText") else nil
		if cdBanner and cdBanner:IsA("Frame") and cdTxt and cdTxt:IsA("TextLabel") then
			UiTheme.ApplyPanel(cdBanner, { cornerRadius = 2, strokeColor = UiTheme.Palette.Stroke, transparency = 0.08 })
			local cdStroke = cdBanner:FindFirstChildOfClass("UIStroke")
			local function syncBannerCountdownColor()
				local num = tonumber(string.match(cdTxt.Text, "(%d+)"))
				local critical = (num ~= nil and num <= 5)
				cdTxt.TextColor3 = if critical then UiTheme.Palette.DangerText else UiTheme.Palette.Signal
				if cdStroke then
					cdStroke.Color = if critical then UiTheme.Palette.Danger else UiTheme.Palette.Stroke
				end
				if critical and not GuiService.ReducedMotionEnabled then
					UiTheme.Pop(cdTxt, 1.06, 0.14)
				end
			end
			cdTxt:GetPropertyChangedSignal("Text"):Connect(syncBannerCountdownColor)
			syncBannerCountdownColor()
		end

		refreshLobbyBottomHint()
	end)
end

-- === Init ===
function QueueController.Init()
	local playerGui = localPlayer:WaitForChild("PlayerGui") :: PlayerGui

	lastQueuedRoomIdx = math.floor(tonumber(localPlayer:GetAttribute("RZ_QueueRoom")) or 0)

	ensureQueueHud(playerGui)
	ensureFadeUi(playerGui)
	wireLobbyGuiRuntimePolish(playerGui)

	-- Non-blocking resolution of all queue remotes (created by server; may arrive late)
	local function wireRemote(child: Instance)
		if not child:IsA("RemoteEvent") then return end
		if child.Name == "QueueLeave" then
			queueLeaveRemote = child
		elseif child.Name == "QueueInfo" then
			bindQueueInfoRemote(child)
		elseif child.Name == "QueueJoinCode" then
			queueJoinCodeRemote = child
		elseif child.Name == "QueueSetDifficulty" then
			queueSetDifficultyRemote = child
		elseif child.Name == "QueueAcceptInvite" then
			queueAcceptInviteRemote = child
		end
	end

	for _, name in ipairs({ "QueueLeave", "QueueInfo", "QueueJoinCode", "QueueSetDifficulty", "QueueAcceptInvite" }) do
		local existing = Remotes:FindFirstChild(name)
		if existing then
			wireRemote(existing)
		else
			task.spawn(function()
				local r = Remotes:WaitForChild(name, 30)
				if r then
					wireRemote(r)
				end
			end)
		end
	end
	Remotes.ChildAdded:Connect(wireRemote)

	-- Bind lifts, optional StatusBoard, and Dressing asynchronously so Init never blocks
	watchQueueHall(playerGui)

	-- The lift console (touch) covers the bottom strip; the tips toggle steps aside meanwhile
	localPlayer:GetAttributeChangedSignal("RZ_LiftConsoleOpen"):Connect(function()
		refreshAllQueueUi()
		refreshLobbyBottomHint()
	end)

	-- Adaptive input hints via PreferredInput (never TouchEnabled)
	UiTheme.OnPreferredInputChanged(function()
		applyAdaptiveActionButtons()
		local inviteIdx = math.floor(tonumber(localPlayer:GetAttribute("RZ_PartyInvite")) or 0)
		if partyPromptLabel and inviteIdx > 0 then
			partyPromptLabel.Text = getPartyPromptText(inviteIdx)
		end
		refreshLobbyBottomHint()
	end, false)

	-- Keyboard / Gamepad bindings (Q / D-Down to leave, J / D-Up to accept party invite)
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if gameProcessed then return end
		if UserInputService:GetFocusedTextBox() ~= nil then return end

		if input.KeyCode == LEAVE_KEY or input.KeyCode == LEAVE_GAMEPAD_KEY then
			requestLeaveQueue()
		elseif input.KeyCode == JOIN_INVITE_KEY or input.KeyCode == JOIN_INVITE_GAMEPAD_KEY then
			requestAcceptPartyInvite()
		end
	end)

	-- React to local player & match state attributes
	localPlayer:GetAttributeChangedSignal("RZ_QueueRoom"):Connect(refreshAllQueueUi)
	localPlayer:GetAttributeChangedSignal("RZ_QueueRoom"):Connect(syncOwnGateBeams)
	localPlayer:GetAttributeChangedSignal("InMenu"):Connect(function()
		refreshAllQueueUi()
		if localPlayer:GetAttribute("InMenu") == false then
			faceLiftHallOnArrival()
		end
	end)
	localPlayer:GetAttributeChangedSignal("InMatch"):Connect(refreshAllQueueUi)
	localPlayer:GetAttributeChangedSignal("RZ_PartyInvite"):Connect(refreshAllQueueUi)
	localPlayer:GetAttributeChangedSignal("RZ_QueueDenied"):Connect(function()
		local deniedIdx = math.floor(tonumber(localPlayer:GetAttribute("RZ_QueueDenied")) or 0)
		if deniedIdx > 0 and isLobbyActiveForLocalPlayer() then
			openCodeEntryPanel(deniedIdx)
		else
			refreshLobbyBottomHint()
		end
	end)

	Shared:GetAttributeChangedSignal("MatchState"):Connect(refreshAllServerRole)
	workspace:GetAttributeChangedSignal("RZ_ServerRole"):Connect(refreshAllServerRole)

	-- Handle pre-existing RZ_QueueDenied if already set on init
	local initialDenied = math.floor(tonumber(localPlayer:GetAttribute("RZ_QueueDenied")) or 0)
	if initialDenied > 0 and isLobbyActiveForLocalPlayer() then
		openCodeEntryPanel(initialDenied)
	end

	startLobbyLoop()
	refreshAllServerRole()
end

return QueueController
