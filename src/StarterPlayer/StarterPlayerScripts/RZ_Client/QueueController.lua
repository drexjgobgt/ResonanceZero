--!strict
-- StarterPlayerScripts.RZ_Client.QueueController
-- Client-side lobby queue lifts: per-client SurfaceGui screens on each lift,
-- local hydraulic door tweens, compact Queue HUD with touch-friendly LEAVE button,
-- and full-screen descent fade-to-black during teleportation.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local UiTheme = require(Shared:WaitForChild("UiTheme"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")

local AudioController = require(script.Parent:WaitForChild("AudioController"))

local QueueController = {}

local localPlayer = Players.LocalPlayer
local LEAVE_KEY = Enum.KeyCode.Q
local LEAVE_GAMEPAD_KEY = Enum.KeyCode.DPadDown
local DOOR_TWEEN_INFO = TweenInfo.new(1.2, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)
local FADE_FALLBACK_SEC = 15.0
local LEAVE_DEBOUNCE_SEC = 0.35

type PipRef = {
	frame: Frame,
	stroke: UIStroke,
}

type RoomEntry = {
	model: Model,
	roomIndex: number,
	screenPart: BasePart?,
	surfaceGui: SurfaceGui?,
	panelStroke: UIStroke?,
	accentStripe: Frame?,
	divider: Frame?,
	displayNameLabel: TextLabel?,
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
	conns: { RBXScriptConnection },
}

local roomsByIndex: { [number]: RoomEntry } = {}
local roomsByModel: { [Model]: RoomEntry } = {}
local queueLeaveRemote: RemoteEvent? = nil
local lastLeaveAt = 0
local lastHudBeep = -1

-- Queue HUD refs (registered with UiScaleController)
local queueGui: ScreenGui? = nil
local hudPanel: Frame? = nil
local hudStroke: UIStroke? = nil
local hudAccentBar: Frame? = nil
local hudDot: Frame? = nil
local hudInfoLabel: TextLabel? = nil
local hudLeaveBtn: TextButton? = nil

-- Full-screen teleport fade refs (unscaled, IgnoreGuiInset = true)
local fadeGui: ScreenGui? = nil
local fadeBackdrop: Frame? = nil
local fadeScanlines: ImageLabel? = nil
local fadeTitle: TextLabel? = nil
local fadeSub: TextLabel? = nil
local fadeActive = false
local fadeToken = 0

local function isMatchServer(): boolean
	return workspace:GetAttribute("RZ_ServerRole") == "Match"
end

local function getRoomIndexAttr(room: Model): number
	local idx = tonumber(room:GetAttribute("RoomIndex"))
	if idx and idx >= 1 then
		return math.floor(idx)
	end
	local parsed = tonumber(string.match(room.Name, "(%d+)$"))
	return if parsed and parsed >= 1 then math.floor(parsed) else 0
end

local function getRoomAttributes(room: Model): (string, string, number, number, number)
	local displayName = tostring(room:GetAttribute("DisplayName") or ("LIFT 0" .. tostring(getRoomIndexAttr(room))))
	local state = tostring(room:GetAttribute("State") or "Idle")
	local count = math.max(0, math.floor(tonumber(room:GetAttribute("Count")) or 0))
	local maxPlayers = math.clamp(math.floor(tonumber(room:GetAttribute("MaxPlayers")) or Config.MaxPlayers), 1, 8)
	local countdown = math.max(0, math.floor(tonumber(room:GetAttribute("Countdown")) or 0))
	return displayName, state, count, maxPlayers, countdown
end

local function formatStatusAndColors(state: string, countdown: number): (string, Color3, Color3)
	-- Returns (statusText, statusColor, accentColor)
	if state == "Filling" then
		local txt = if countdown > 0 then string.format("DESCENT IN %ds", countdown) else "CREW BOARDING"
		local col = if countdown > 0 and countdown <= 5 then Config.Colors.WarnAmber else Config.Colors.CyanZero
		return txt, col, col
	elseif state == "Launching" then
		return "DOORS SEALING", Config.Colors.WarnAmber, Config.Colors.WarnAmber
	elseif state == "Teleporting" then
		return "DESCENDING...", Config.Colors.DangerRed, Config.Colors.DangerRed
	else
		return "AWAITING CREW", Config.Colors.BoneMuted, UiTheme.Palette.Teal
	end
end

local function isLocalPlayerNearRoom(entry: RoomEntry, maxDist: number): boolean
	local queuedIdx = tonumber(localPlayer:GetAttribute("RZ_QueueRoom")) or 0
	if queuedIdx == entry.roomIndex and queuedIdx > 0 then
		return true
	end
	local char = localPlayer.Character
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
	local refPart = entry.screenPart or entry.doorL or entry.doorR
	if hrp and hrp:IsA("BasePart") and refPart then
		return (hrp.Position - refPart.Position).Magnitude <= maxDist
	end
	return false
end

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

	if moved and not isMatchServer() and localPlayer:GetAttribute("InMenu") ~= true and isLocalPlayerNearRoom(entry, 38) then
		AudioController.PlayOneShot("DoorHydraulic", if shouldClose then 0.84 else 1.0, 0.45)
	end
end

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

	local gap = 8
	local offsetDeduction = math.ceil(((maxPlayers - 1) * gap) / maxPlayers)
	for i = 1, maxPlayers do
		local pipFrame = Instance.new("Frame")
		pipFrame.Name = "Pip_" .. tostring(i)
		pipFrame.LayoutOrder = i
		pipFrame.Size = UDim2.new(1 / maxPlayers, -offsetDeduction, 0, 18)
		pipFrame.BackgroundColor3 = Color3.fromRGB(22, 24, 28)
		pipFrame.BackgroundTransparency = 0.05
		pipFrame.BorderSizePixel = 0
		pipFrame.ZIndex = 4
		pipFrame.Parent = entry.pipsRow

		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 2)
		corner.Parent = pipFrame

		local st = Instance.new("UIStroke")
		st.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		st.Color = UiTheme.Palette.BorderMuted
		st.Thickness = 1.5
		st.Transparency = 0.35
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

	local sg = Instance.new("SurfaceGui")
	sg.Name = guiName
	sg.Adornee = screen
	sg.Face = Enum.NormalId.Front
	sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	sg.PixelsPerStud = 50
	sg.LightInfluence = 0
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
		accent = UiTheme.Palette.Teal,
		bg = Config.Colors.InkDark,
		transparency = 0.02,
		withGrunge = true,
		withScratches = true,
		withScanlines = true,
		strokeThickness = 3,
		strokeTransparency = 0.15,
	})
	entry.panelStroke = root:FindFirstChildOfClass("UIStroke")

	local accentStripe = Instance.new("Frame")
	accentStripe.Name = "AccentStripe"
	accentStripe.Position = UDim2.fromOffset(0, 0)
	accentStripe.Size = UDim2.new(0, 8, 1, 0)
	accentStripe.BackgroundColor3 = Config.Colors.CyanZero
	accentStripe.BorderSizePixel = 0
	accentStripe.ZIndex = 3
	accentStripe.Parent = root
	entry.accentStripe = accentStripe

	local inner = Instance.new("Frame")
	inner.Name = "Content"
	inner.Position = UDim2.fromOffset(0, 0)
	inner.Size = UDim2.fromScale(1, 1)
	inner.BackgroundTransparency = 1
	inner.ZIndex = 3
	inner.Parent = root

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 22)
	pad.PaddingRight = UDim.new(0, 16)
	pad.PaddingTop = UDim.new(0, 10)
	pad.PaddingBottom = UDim.new(0, 10)
	pad.Parent = inner

	-- Top Row: DisplayName on left, Count on right
	local topRow = Instance.new("Frame")
	topRow.Name = "TopRow"
	topRow.Position = UDim2.fromOffset(0, 0)
	topRow.Size = UDim2.new(1, 0, 0, 48)
	topRow.BackgroundTransparency = 1
	topRow.ZIndex = 3
	topRow.Parent = inner

	local nameLbl = Instance.new("TextLabel")
	nameLbl.Name = "DisplayName"
	nameLbl.Position = UDim2.fromOffset(0, 0)
	nameLbl.Size = UDim2.new(0.46, 0, 1, 0)
	nameLbl.BackgroundTransparency = 1
	nameLbl.Font = UiTheme.Fonts.Header
	nameLbl.Text = "LIFT 01"
	nameLbl.TextColor3 = Config.Colors.BoneWhite
	nameLbl.TextSize = 48
	nameLbl.TextXAlignment = Enum.TextXAlignment.Left
	nameLbl.TextYAlignment = Enum.TextYAlignment.Center
	nameLbl.TextStrokeColor3 = Color3.new(0, 0, 0)
	nameLbl.TextStrokeTransparency = 0.5
	nameLbl.ZIndex = 4
	nameLbl.Parent = topRow
	entry.displayNameLabel = nameLbl

	local countLbl = Instance.new("TextLabel")
	countLbl.Name = "CountLabel"
	countLbl.AnchorPoint = Vector2.new(1, 0.5)
	countLbl.Position = UDim2.new(1, 0, 0.5, 2)
	countLbl.Size = UDim2.new(0.54, 0, 1, 0)
	countLbl.BackgroundTransparency = 1
	countLbl.Font = UiTheme.Fonts.Mono
	countLbl.Text = "0/6 TECHNICIANS"
	countLbl.TextColor3 = Config.Colors.BoneMuted
	countLbl.TextSize = 22
	countLbl.TextScaled = true
	countLbl.TextXAlignment = Enum.TextXAlignment.Right
	countLbl.TextYAlignment = Enum.TextYAlignment.Center
	countLbl.ZIndex = 4
	countLbl.Parent = topRow
	local countConstraint = Instance.new("UITextSizeConstraint")
	countConstraint.MinTextSize = 14
	countConstraint.MaxTextSize = 26
	countConstraint.Parent = countLbl
	entry.countLabel = countLbl

	-- Middle Row: Player-slot pips
	local pipsRow = Instance.new("Frame")
	pipsRow.Name = "PipsRow"
	pipsRow.Position = UDim2.fromOffset(0, 54)
	pipsRow.Size = UDim2.new(1, 0, 0, 22)
	pipsRow.BackgroundTransparency = 1
	pipsRow.ZIndex = 3
	pipsRow.Parent = inner
	entry.pipsRow = pipsRow

	local pipsLayout = Instance.new("UIListLayout")
	pipsLayout.FillDirection = Enum.FillDirection.Horizontal
	pipsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	pipsLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	pipsLayout.Padding = UDim.new(0, 8)
	pipsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	pipsLayout.Parent = pipsRow

	-- Divider line
	local divider = Instance.new("Frame")
	divider.Name = "Divider"
	divider.Position = UDim2.fromOffset(0, 84)
	divider.Size = UDim2.new(1, 0, 0, 2)
	divider.BackgroundColor3 = UiTheme.Palette.BorderMuted
	divider.BackgroundTransparency = 0.45
	divider.BorderSizePixel = 0
	divider.ZIndex = 3
	divider.Parent = inner
	entry.divider = divider

	-- Bottom Row: Status LED + Status text
	local statusRow = Instance.new("Frame")
	statusRow.Name = "StatusRow"
	statusRow.Position = UDim2.fromOffset(0, 92)
	statusRow.Size = UDim2.new(1, 0, 0, 44)
	statusRow.BackgroundTransparency = 1
	statusRow.ZIndex = 3
	statusRow.Parent = inner

	local statusDot = Instance.new("Frame")
	statusDot.Name = "StatusDot"
	statusDot.AnchorPoint = Vector2.new(0, 0.5)
	statusDot.Position = UDim2.new(0, 0, 0.5, 0)
	statusDot.Size = UDim2.fromOffset(12, 12)
	statusDot.BackgroundColor3 = Config.Colors.BoneMuted
	statusDot.BorderSizePixel = 0
	statusDot.ZIndex = 4
	statusDot.Parent = statusRow
	local dotCorner = Instance.new("UICorner")
	dotCorner.CornerRadius = UDim.new(0, 2)
	dotCorner.Parent = statusDot
	entry.statusDot = statusDot

	local statusLbl = Instance.new("TextLabel")
	statusLbl.Name = "StatusLabel"
	statusLbl.Position = UDim2.new(0, 22, 0, 0)
	statusLbl.Size = UDim2.new(1, -22, 1, 0)
	statusLbl.BackgroundTransparency = 1
	statusLbl.Font = UiTheme.Fonts.Mono
	statusLbl.Text = "AWAITING CREW"
	statusLbl.TextColor3 = Config.Colors.BoneMuted
	statusLbl.TextSize = 28
	statusLbl.TextScaled = true
	statusLbl.TextXAlignment = Enum.TextXAlignment.Left
	statusLbl.TextYAlignment = Enum.TextYAlignment.Center
	statusLbl.TextStrokeColor3 = Color3.new(0, 0, 0)
	statusLbl.TextStrokeTransparency = 0.55
	statusLbl.ZIndex = 4
	statusLbl.Parent = statusRow
	local statusConstraint = Instance.new("UITextSizeConstraint")
	statusConstraint.MinTextSize = 16
	statusConstraint.MaxTextSize = 34
	statusConstraint.Parent = statusLbl
	entry.statusLabel = statusLbl
end

local function updateRoomVisuals(entry: RoomEntry, instantDoors: boolean)
	local displayName, state, count, maxPlayers, countdown = getRoomAttributes(entry.model)
	local statusText, statusColor, accentColor = formatStatusAndColors(state, countdown)

	if entry.surfaceGui then
		entry.surfaceGui.Enabled = not isMatchServer()
	end
	if entry.displayNameLabel then
		entry.displayNameLabel.Text = string.upper(displayName)
	end
	if entry.countLabel then
		entry.countLabel.Text = string.format("%d/%d TECHNICIANS", count, maxPlayers)
		entry.countLabel.TextColor3 = if count > 0 then Config.Colors.BoneWhite else Config.Colors.BoneMuted
	end
	if entry.statusLabel then
		entry.statusLabel.Text = statusText
		entry.statusLabel.TextColor3 = statusColor
	end
	if entry.statusDot then
		entry.statusDot.BackgroundColor3 = statusColor
	end
	if entry.accentStripe then
		entry.accentStripe.BackgroundColor3 = accentColor
	end
	if entry.divider then
		entry.divider.BackgroundColor3 = accentColor
	end
	if entry.panelStroke then
		entry.panelStroke.Color = accentColor
		entry.panelStroke.Transparency = if state == "Idle" then 0.45 else 0.15
	end

	rebuildRoomPips(entry, maxPlayers)
	local pipFillColor = if state == "Teleporting"
		then Config.Colors.DangerRed
		elseif state == "Launching" or (state == "Filling" and countdown > 0 and countdown <= 5) then Config.Colors.WarnAmber
		else Config.Colors.CyanZero
	for i, pip in ipairs(entry.pips) do
		local filled = i <= count
		if filled then
			pip.frame.BackgroundColor3 = pipFillColor
			pip.frame.BackgroundTransparency = 0.0
			pip.stroke.Color = pipFillColor
			pip.stroke.Transparency = 0.1
		else
			pip.frame.BackgroundColor3 = Color3.fromRGB(22, 24, 28)
			pip.frame.BackgroundTransparency = 0.05
			pip.stroke.Color = UiTheme.Palette.BorderMuted
			pip.stroke.Transparency = 0.45
		end
	end

	-- Doors: closed during Launching / Teleporting, open during Idle / Filling
	local shouldClose = (state == "Launching" or state == "Teleporting")
	setRoomDoors(entry, shouldClose, instantDoors)
end

-- === Full-screen Teleport Fade ===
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
	backdrop.BackgroundColor3 = Color3.fromRGB(5, 6, 8)
	backdrop.BackgroundTransparency = 1
	backdrop.BorderSizePixel = 0
	backdrop.ZIndex = 80
	backdrop.Parent = sg
	fadeBackdrop = backdrop

	local scan = Instance.new("ImageLabel")
	scan.Name = "Scanlines"
	scan.Size = UDim2.fromScale(1, 1)
	scan.BackgroundTransparency = 1
	scan.Image = UiTheme.Textures.Scanlines
	scan.ImageColor3 = Color3.fromRGB(180, 195, 200)
	scan.ImageTransparency = 1
	scan.ScaleType = Enum.ScaleType.Tile
	scan.TileSize = UDim2.fromOffset(128, 128)
	scan.ZIndex = 81
	scan.Parent = backdrop
	fadeScanlines = scan

	local title = Instance.new("TextLabel")
	title.Name = "DescendingTitle"
	title.AnchorPoint = Vector2.new(0.5, 0.5)
	title.Position = UDim2.fromScale(0.5, 0.47)
	title.Size = UDim2.new(0.8, 0, 0, 56)
	title.BackgroundTransparency = 1
	title.Font = UiTheme.Fonts.Title
	title.Text = "DESCENDING..."
	title.TextColor3 = Config.Colors.BoneWhite
	title.TextSize = 44
	title.TextTransparency = 1
	title.ZIndex = 82
	title.Parent = backdrop
	fadeTitle = title

	local sub = Instance.new("TextLabel")
	sub.Name = "DescendingSub"
	sub.AnchorPoint = Vector2.new(0.5, 0.5)
	sub.Position = UDim2.fromScale(0.5, 0.54)
	sub.Size = UDim2.new(0.8, 0, 0, 28)
	sub.BackgroundTransparency = 1
	sub.Font = UiTheme.Fonts.Header
	sub.Text = "SECTOR 0 // 0.0 Hz"
	sub.TextColor3 = Config.Colors.CyanZero
	sub.TextSize = 20
	sub.TextTransparency = 1
	sub.ZIndex = 82
	sub.Parent = backdrop
	fadeSub = sub
end

local function fadeOutDescent(immediate: boolean?)
	if not fadeGui then return end
	if not fadeActive and not fadeGui.Enabled then return end
	fadeActive = false
	fadeToken += 1
	local tok = fadeToken

	if immediate then
		if fadeBackdrop then fadeBackdrop.BackgroundTransparency = 1 end
		if fadeScanlines then fadeScanlines.ImageTransparency = 1 end
		if fadeTitle then fadeTitle.TextTransparency = 1 end
		if fadeSub then fadeSub.TextTransparency = 1 end
		fadeGui.Enabled = false
		return
	end

	local ti = TweenInfo.new(0.65, Enum.EasingStyle.Sine, Enum.EasingDirection.In)
	if fadeBackdrop then TweenService:Create(fadeBackdrop, ti, { BackgroundTransparency = 1 }):Play() end
	if fadeScanlines then TweenService:Create(fadeScanlines, ti, { ImageTransparency = 1 }):Play() end
	if fadeTitle then TweenService:Create(fadeTitle, ti, { TextTransparency = 1 }):Play() end
	if fadeSub then TweenService:Create(fadeSub, ti, { TextTransparency = 1 }):Play() end

	task.delay(0.68, function()
		if fadeToken == tok and fadeGui and not fadeActive then
			fadeGui.Enabled = false
		end
	end)
end

local function fadeInDescent(displayName: string?)
	if isMatchServer() then return end
	if not fadeGui then return end
	if fadeActive then return end
	fadeActive = true
	fadeToken += 1
	local tok = fadeToken

	if fadeSub then
		if displayName and displayName ~= "" then
			fadeSub.Text = string.upper(displayName) .. " // SECTOR 0"
		else
			fadeSub.Text = "SECTOR 0 // 0.0 Hz"
		end
	end

	if fadeBackdrop then fadeBackdrop.BackgroundTransparency = 1 end
	if fadeScanlines then fadeScanlines.ImageTransparency = 1 end
	if fadeTitle then fadeTitle.TextTransparency = 1 end
	if fadeSub then fadeSub.TextTransparency = 1 end
	fadeGui.Enabled = true

	local ti = TweenInfo.new(0.85, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)
	if fadeBackdrop then TweenService:Create(fadeBackdrop, ti, { BackgroundTransparency = 0 }):Play() end
	if fadeScanlines then TweenService:Create(fadeScanlines, ti, { ImageTransparency = 0.84 }):Play() end
	if fadeTitle then TweenService:Create(fadeTitle, ti, { TextTransparency = 0 }):Play() end
	if fadeSub then TweenService:Create(fadeSub, ti, { TextTransparency = 0.15 }):Play() end

	-- Fallback recovery if teleport fails and player remains in lobby after 15s
	task.delay(FADE_FALLBACK_SEC, function()
		if fadeToken == tok and fadeActive then
			fadeOutDescent(false)
		end
	end)
end

-- === Queue HUD (local player while RZ_QueueRoom > 0) ===
local function getLeaveButtonText(): string
	local pref = UserInputService.PreferredInput
	if pref == Enum.PreferredInput.Touch then
		return "LEAVE"
	elseif pref == Enum.PreferredInput.Gamepad then
		return "LEAVE [D-DOWN]"
	else
		local keyStr = UserInputService:GetStringForKeyCode(LEAVE_KEY)
		if keyStr == nil or keyStr == "" then
			keyStr = "Q"
		end
		return string.format("LEAVE [%s]", string.upper(keyStr))
	end
end

local function updateLeaveButtonHint()
	if hudLeaveBtn then
		hudLeaveBtn.Text = getLeaveButtonText()
	end
end

local function resolveQueueLeaveRemote(): RemoteEvent?
	if queueLeaveRemote and queueLeaveRemote.Parent then
		return queueLeaveRemote
	end
	local found = Remotes:FindFirstChild("QueueLeave")
	if found and found:IsA("RemoteEvent") then
		queueLeaveRemote = found
		return found
	end
	return nil
end

local function requestLeaveQueue()
	if isMatchServer() then return end
	if localPlayer:GetAttribute("InMenu") == true then return end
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
	if now - lastLeaveAt < LEAVE_DEBOUNCE_SEC then
		return
	end
	lastLeaveAt = now

	AudioController.PlayUiClick(0.95)
	local remote = resolveQueueLeaveRemote()
	if remote then
		remote:FireServer()
	end
end

local function ensureQueueHud(playerGui: PlayerGui)
	local existing = playerGui:FindFirstChild("RZ_QueueGui")
	if existing then existing:Destroy() end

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

	local panel = Instance.new("Frame")
	panel.Name = "QueueHudPanel"
	panel.AnchorPoint = Vector2.new(0.5, 0)
	-- Positioned top-center cleanly below the CoreUI bar and well above screen crosshair
	panel.Position = UDim2.new(0.5, 0, 0, 14)
	panel.Size = UDim2.new(0, 0, 0, 60)
	panel.AutomaticSize = Enum.AutomaticSize.X
	panel.ClipsDescendants = true
	panel.ZIndex = 10
	panel.Parent = sg
	UiTheme.ApplyPanel(panel, {
		accent = Config.Colors.CyanZero,
		bg = UiTheme.Palette.BgDeep,
		transparency = 0.08,
		withGrunge = true,
		withScratches = true,
		withScanlines = true,
		strokeThickness = 1.6,
		strokeTransparency = 0.2,
	})
	hudPanel = panel
	hudStroke = panel:FindFirstChildOfClass("UIStroke")

	local sizeCon = Instance.new("UISizeConstraint")
	sizeCon.MinSize = Vector2.new(300, 60)
	sizeCon.MaxSize = Vector2.new(660, 64)
	sizeCon.Parent = panel

	local accentBar = Instance.new("Frame")
	accentBar.Name = "AccentBar"
	accentBar.Position = UDim2.fromOffset(0, 0)
	accentBar.Size = UDim2.new(0, 4, 1, 0)
	accentBar.BackgroundColor3 = Config.Colors.CyanZero
	accentBar.BorderSizePixel = 0
	accentBar.ZIndex = 12
	accentBar.Parent = panel
	hudAccentBar = accentBar

	local row = Instance.new("Frame")
	row.Name = "Row"
	row.Position = UDim2.fromOffset(0, 0)
	row.Size = UDim2.new(0, 0, 1, 0)
	row.AutomaticSize = Enum.AutomaticSize.X
	row.BackgroundTransparency = 1
	row.ZIndex = 12
	row.Parent = panel

	local rowPad = Instance.new("UIPadding")
	rowPad.PaddingLeft = UDim.new(0, 16)
	rowPad.PaddingRight = UDim.new(0, 10)
	rowPad.PaddingTop = UDim.new(0, 7)
	rowPad.PaddingBottom = UDim.new(0, 7)
	rowPad.Parent = row

	local rowLayout = Instance.new("UIListLayout")
	rowLayout.FillDirection = Enum.FillDirection.Horizontal
	rowLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	rowLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	rowLayout.Padding = UDim.new(0, 12)
	rowLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rowLayout.Parent = row

	local dot = Instance.new("Frame")
	dot.Name = "StateDot"
	dot.LayoutOrder = 1
	dot.Size = UDim2.fromOffset(10, 10)
	dot.BackgroundColor3 = Config.Colors.CyanZero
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
	info.Font = UiTheme.Fonts.Header
	info.Text = "LIFT 01 \u{00B7} 0/6 \u{00B7} AWAITING CREW"
	info.TextColor3 = Config.Colors.BoneWhite
	info.TextSize = 23
	info.TextXAlignment = Enum.TextXAlignment.Left
	info.TextYAlignment = Enum.TextYAlignment.Center
	info.TextStrokeColor3 = Color3.new(0, 0, 0)
	info.TextStrokeTransparency = 0.55
	info.ZIndex = 13
	info.Parent = row
	hudInfoLabel = info

	local leaveBtn = Instance.new("TextButton")
	leaveBtn.Name = "Btn_LeaveQueue"
	leaveBtn.LayoutOrder = 3
	leaveBtn.Size = UDim2.new(0, 126, 0, 44)
	leaveBtn.Font = UiTheme.Fonts.Header
	leaveBtn.Text = getLeaveButtonText()
	leaveBtn.TextSize = 18
	leaveBtn.Active = true
	leaveBtn.ZIndex = 14
	leaveBtn.Parent = row
	UiTheme.ApplyButton(leaveBtn, UiTheme.Palette.CrimsonBright, {
		fillMix = 0.24,
		textColor = UiTheme.Palette.Bone,
		strokeThickness = 1.6,
		withGrunge = true,
	})
	hudLeaveBtn = leaveBtn

	leaveBtn.Activated:Connect(function()
		requestLeaveQueue()
	end)
end

local function refreshLocalQueueHud()
	if not queueGui then return end

	if isMatchServer() then
		queueGui.Enabled = false
		fadeOutDescent(true)
		return
	end

	local inMenu = localPlayer:GetAttribute("InMenu") == true
	local roomIdx = math.floor(tonumber(localPlayer:GetAttribute("RZ_QueueRoom")) or 0)
	if inMenu or roomIdx <= 0 then
		queueGui.Enabled = false
		lastHudBeep = -1
		if roomIdx <= 0 then
			fadeOutDescent(false)
		end
		return
	end

	local entry = roomsByIndex[roomIdx]
	local displayName = "LIFT 0" .. tostring(roomIdx)
	local state = "Idle"
	local count = 1
	local maxPlayers = Config.MaxPlayers
	local countdown = 0
	if entry then
		displayName, state, count, maxPlayers, countdown = getRoomAttributes(entry.model)
	end

	local statusText, statusColor, accentColor = formatStatusAndColors(state, countdown)
	if hudInfoLabel then
		hudInfoLabel.Text = string.format("%s \u{00B7} %d/%d \u{00B7} %s", string.upper(displayName), count, maxPlayers, statusText)
	end
	if hudStroke then
		hudStroke.Color = accentColor
	end
	if hudAccentBar then
		hudAccentBar.BackgroundColor3 = accentColor
	end
	if hudDot then
		hudDot.BackgroundColor3 = statusColor
	end
	if hudLeaveBtn then
		local canLeave = (state ~= "Teleporting")
		hudLeaveBtn.Visible = canLeave
		hudLeaveBtn.Active = canLeave
	end

	queueGui.Enabled = true

	-- Audio countdown beep for final 3 seconds in local player's queued lift
	if state == "Filling" and countdown > 0 and countdown <= 3 then
		if countdown ~= lastHudBeep then
			lastHudBeep = countdown
			AudioController.PlayCountdownBeep(countdown)
		end
	else
		lastHudBeep = -1
	end

	-- Full-screen fade on Teleporting; clear on any non-Teleporting state
	if state == "Teleporting" then
		fadeInDescent(displayName)
	else
		fadeOutDescent(false)
	end
end

local function refreshAllServerRole()
	local match = isMatchServer()
	for _, entry in pairs(roomsByIndex) do
		if entry.surfaceGui then
			entry.surfaceGui.Enabled = not match
		end
	end
	refreshLocalQueueHud()
end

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

	local entry: RoomEntry = {
		model = room,
		roomIndex = idx,
		screenPart = screenPart,
		surfaceGui = nil,
		panelStroke = nil,
		accentStripe = nil,
		divider = nil,
		displayNameLabel = nil,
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
		conns = {},
	}

	roomsByModel[room] = entry
	roomsByIndex[idx] = entry

	buildRoomSurfaceGui(entry, playerGui)
	-- Snap doors to current state immediately for late joiners
	updateRoomVisuals(entry, true)

	local function onRoomAttrChanged()
		updateRoomVisuals(entry, false)
		local queuedIdx = math.floor(tonumber(localPlayer:GetAttribute("RZ_QueueRoom")) or 0)
		if queuedIdx == entry.roomIndex then
			refreshLocalQueueHud()
		end
	end

	for _, attrName in ipairs({ "State", "Count", "Countdown", "DisplayName", "MaxPlayers" }) do
		table.insert(entry.conns, room:GetAttributeChangedSignal(attrName):Connect(onRoomAttrChanged))
	end

	-- If player was already queued in this room before the room bound, refresh HUD now
	if math.floor(tonumber(localPlayer:GetAttribute("RZ_QueueRoom")) or 0) == idx then
		refreshLocalQueueHud()
	end
end

local function watchQueueRooms(playerGui: PlayerGui)
	task.spawn(function()
		local lobby = workspace:WaitForChild("Lobby", 15)
		if not lobby then return end
		local queueHall = lobby:WaitForChild("QueueHall", 15)
		if not queueHall then return end
		local queueRooms = queueHall:WaitForChild("QueueRooms", 15)
		if not queueRooms then return end

		for _, child in ipairs(queueRooms:GetChildren()) do
			if child:IsA("Model") then
				task.spawn(bindRoom, child, playerGui)
			end
		end

		queueRooms.ChildAdded:Connect(function(child)
			if child:IsA("Model") then
				task.spawn(bindRoom, child, playerGui)
			end
		end)
	end)
end

function QueueController.Init()
	local playerGui = localPlayer:WaitForChild("PlayerGui") :: PlayerGui

	ensureQueueHud(playerGui)
	ensureFadeUi(playerGui)

	-- Non-blocking resolution of QueueLeave remote (created by server)
	task.spawn(function()
		local r = Remotes:WaitForChild("QueueLeave", 30)
		if r and r:IsA("RemoteEvent") then
			queueLeaveRemote = r
		end
	end)
	Remotes.ChildAdded:Connect(function(child)
		if child.Name == "QueueLeave" and child:IsA("RemoteEvent") then
			queueLeaveRemote = child
		end
	end)

	-- Bind all lift rooms asynchronously so Init never blocks on Match servers
	watchQueueRooms(playerGui)

	-- Input hint adaptation using PreferredInput (no TouchEnabled)
	UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(updateLeaveButtonHint)
	updateLeaveButtonHint()

	-- Keyboard / Gamepad leave keybind
	UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if gameProcessed then return end
		if input.KeyCode == LEAVE_KEY or input.KeyCode == LEAVE_GAMEPAD_KEY then
			requestLeaveQueue()
		end
	end)

	-- React to local player queue room, menu state, and server role changes
	localPlayer:GetAttributeChangedSignal("RZ_QueueRoom"):Connect(refreshLocalQueueHud)
	localPlayer:GetAttributeChangedSignal("InMenu"):Connect(refreshLocalQueueHud)
	workspace:GetAttributeChangedSignal("RZ_ServerRole"):Connect(refreshAllServerRole)

	refreshAllServerRole()
end

return QueueController
