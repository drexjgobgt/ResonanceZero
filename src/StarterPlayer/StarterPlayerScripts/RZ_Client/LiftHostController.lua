--!strict
-- StarterPlayerScripts.RZ_Client.LiftHostController
-- Lift console shown when a player walks up to a lift barrier in the lobby (all six lifts are identical).
--   Idle lift      -> SETUP: squad size 1-6, mode Standard/Hardcore, access Open/Friends only, OPEN LIFT
--   Your lift      -> HOST: you are already inside the cab, so the console folds to one row
--                     (START n/m + SETUP). SETUP unfolds the live settings and invites.
--   Someone else's -> BOARD: who hosts, mode, access, aboard count, BOARD LIFT
-- The server (QueueService.HandleQueueHost) validates every action; this module only asks.
-- Design: facility terminal base layer (design/ui/DESIGN.md), dials ENERGY 1 / RHYTHM 2 / MOTION 1.
-- One focal point per view: the full-width primary action at the bottom.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SocialService = game:GetService("SocialService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local UiTheme = require(Shared:WaitForChild("UiTheme"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")

local AudioController = require(script.Parent:WaitForChild("AudioController"))

local LiftHostController = {}

type ViewKind = "Setup" | "Host" | "Board"
type Context = { kind: ViewKind, room: Model, index: number }
type Settings = { size: number, difficulty: string, friendsOnly: boolean }

local localPlayer = Players.LocalPlayer
local P = UiTheme.Palette
local F = UiTheme.FontFaces

local RANGE = Config.LiftHostRange or 14
local MAX = Config.MaxPlayers
local PANEL_W = 348
local INNER_W = PANEL_W - 32
local LABEL_W = 78
local CTRL_W = INNER_W - LABEL_W
local PENDING_TIMEOUT = 4.0
local FOLD_W = 104
-- Touch (landscape phone): settings and invites sit side by side so the console fits under the top
-- bar, and the squad cells are 52 units wide (~45 px at the phone UIScale) instead of 36.
local TOUCH_LABEL_W = 64
local TOUCH_CELL_W = 52
-- Phones draw this gui at ~0.84: 53 units come out at 44 px
local TOUCH_ROW_H = 53
local TOUCH_INNER_W = TOUCH_LABEL_W + MAX * TOUCH_CELL_W + 4 * (MAX - 1)
local INVITE_COOLDOWN = Config.QueueHostInviteDuration or 30

local ERR_TEXT: { [string]: string } = {
	TOO_FAR = "Step closer to the lift.",
	LIFT_TAKEN = "Someone opened this lift first.",
	FRIENDS_ONLY = "Friends of the host only. Ask the host for an invite.",
	LIFT_FULL = "This lift is full.",
	LIFT_SEALED = "The doors are already sealing.",
	NO_HOST = "The host left. Open the lift yourself.",
	HOST_CHANGED = "The host changed. Try again.",
	UNAVAILABLE = "That player cannot board right now.",
	SIZE_BELOW_SQUAD = "Squad size cannot go below who is aboard.",
	ALREADY_QUEUED = "You are already in a lift.",
}

local draft: Settings = { size = MAX, difficulty = "Standard", friendsOnly = false }

local gui: ScreenGui? = nil
local panel: Frame? = nil
local titleLbl: TextLabel? = nil
local subLbl: TextLabel? = nil
local sizeRow: Frame? = nil
local modeRow: Frame? = nil
local accessRow: Frame? = nil
local inviteHeader: Frame? = nil
local inviteList: ScrollingFrame? = nil
local inviteEmpty: TextLabel? = nil
local primaryBtn: TextButton? = nil
local actionRow: Frame? = nil
local foldBtn: TextButton? = nil
local divider: Frame? = nil
local feedbackLbl: TextLabel? = nil
local panelLayout: UIListLayout? = nil
local panelPad: UIPadding? = nil
local colMain: Frame? = nil
local colSide: Frame? = nil
local innerW = INNER_W
local columnsOn = false
local sizeBtns: { TextButton } = {}
local modeBtns: { [string]: TextButton } = {}
local accessBtns: { [string]: TextButton } = {}

local current: Context? = nil
local pendingAction: string? = nil
local pendingToken = 0
local inviteSentAt: { [number]: number } = {}
local inviteRowsKey = ""
local hostExpanded = false -- host view starts folded; SETUP unfolds it

-- === Small builders ===

local function mkLabel(parent: Instance, name: string, text: string, font: Font, size: number, color: Color3): TextLabel
	local l = Instance.new("TextLabel")
	l.Name = name
	l.BackgroundTransparency = 1
	l.Text = text
	l.FontFace = font
	l.TextSize = size
	l.TextColor3 = color
	l.TextXAlignment = Enum.TextXAlignment.Left
	l.TextYAlignment = Enum.TextYAlignment.Center
	l.Parent = parent
	return l
end

local function mkButton(parent: Instance, name: string, text: string, w: number, h: number, font: Font, textSize: number): TextButton
	local b = Instance.new("TextButton")
	b.Name = name
	b.Size = UDim2.fromOffset(w, h)
	b.Text = text
	b.FontFace = font
	b.TextSize = textSize
	b.Selectable = true
	b.Parent = parent
	UiTheme.ApplyButton(b, nil, { variant = "secondary", cornerRadius = 2 })
	b.MouseEnter:Connect(function()
		if b.Active then
			AudioController.PlayUiHover()
		end
	end)
	return b
end

-- The primary action is the only filled control in the lobby: bone fill, ink text, same as PLAY in the menu.
-- Disabled falls back to the outline style, because muted text on a bone fill is unreadable.
local function stylePrimary(b: TextButton)
	local key = if b.Active then "fill" else "dim"
	if b:GetAttribute("RZ_StyleKey") == key then return end
	b:SetAttribute("RZ_StyleKey", key)
	UiTheme.ApplyButton(b, nil, {
		variant = if b.Active then "primary" else "secondary",
		textColor = if b.Active then P.Ink else P.Muted,
		cornerRadius = 2,
	})
	if not b.Active then return end
	for prefix, c in pairs({ Base = P.Bone, Hover = Color3.fromRGB(240, 236, 226), Press = Color3.fromRGB(182, 177, 165) }) do
		b:SetAttribute("RZ_" .. prefix .. "BgR", c.R)
		b:SetAttribute("RZ_" .. prefix .. "BgG", c.G)
		b:SetAttribute("RZ_" .. prefix .. "BgB", c.B)
		b:SetAttribute("RZ_" .. prefix .. "Trans", 0)
	end
	b.BackgroundColor3 = P.Bone
	b.BackgroundTransparency = 0
end

-- A settings row: fixed-width mono label on the left, controls on the right.
local function mkRow(parent: Instance, name: string, label: string, order: number): (Frame, Frame)
	local row = Instance.new("Frame")
	row.Name = name
	row.LayoutOrder = order
	row.Size = UDim2.fromOffset(INNER_W, 44)
	row.BackgroundTransparency = 1
	row.Parent = parent
	local lbl = mkLabel(row, "Label", label, F.Mono, 12, P.Muted)
	lbl.Size = UDim2.fromOffset(LABEL_W, 44)
	local controls = Instance.new("Frame")
	controls.Name = "Controls"
	controls.BackgroundTransparency = 1
	controls.Position = UDim2.fromOffset(LABEL_W, 0)
	controls.Size = UDim2.fromOffset(CTRL_W, 44)
	controls.Parent = row
	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.Padding = UDim.new(0, 4)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.Parent = controls
	return row, controls
end

-- Selected = Signal hairline + Signal text; Hardcore selected = Danger. Disabled = muted (ApplyButton handles Active).
local function styleChoice(b: TextButton, selected: boolean, danger: boolean?)
	-- Restyle only on change: ApplyButton resets the fill, which would cancel a live hover every refresh
	local key = (if selected then "s" else "-") .. (if danger then "d" else "-")
	if b:GetAttribute("RZ_StyleKey") == key then return end
	b:SetAttribute("RZ_StyleKey", key)
	if selected and danger then
		UiTheme.ApplyButton(b, nil, { variant = "danger", cornerRadius = 2 })
	elseif selected then
		UiTheme.ApplyButton(b, nil, { variant = "primary", strokeColor = P.Signal, textColor = P.Signal, cornerRadius = 2 })
	else
		UiTheme.ApplyButton(b, nil, { variant = "secondary", strokeColor = P.Stroke, textColor = P.Muted, cornerRadius = 2 })
	end
end

-- === Remote ===

local function getRemote(): RemoteEvent?
	local r = Remotes:FindFirstChild("QueueHost")
	return if r and r:IsA("RemoteEvent") then r else nil
end

local function setFeedback(text: string, isError: boolean)
	local f = feedbackLbl
	if not f then return end
	f.Text = text
	f.TextColor3 = if isError then P.DangerText else P.Muted
	f.Visible = text ~= ""
	local side = colSide
	if side and columnsOn then
		side.Visible = (inviteHeader ~= nil and inviteHeader.Visible) or f.Visible
	end
end

local function send(action: string, a1: any?, a2: any?): boolean
	local r = getRemote()
	if not r then
		setFeedback("Lift service is offline. Try again in a moment.", true)
		AudioController.PlayUiError()
		return false
	end
	r:FireServer(action, a1, a2)
	return true
end

-- === World reads ===

local function getRoomsFolder(): Instance?
	local lobby = workspace:FindFirstChild("Lobby")
	local hall = if lobby then lobby:FindFirstChild("QueueHall") else nil
	return if hall then hall:FindFirstChild("QueueRooms") else nil
end

local function roomIndexOf(room: Model): number
	local idx = tonumber(room:GetAttribute("RoomIndex")) or tonumber(string.match(room.Name, "(%d+)$"))
	return if idx then math.floor(idx) else 0
end

local function roomByIndex(idx: number): Model?
	local folder = getRoomsFolder()
	if not folder then return nil end
	for _, m in ipairs(folder:GetChildren()) do
		if m:IsA("Model") and roomIndexOf(m) == idx then
			return m
		end
	end
	return nil
end

local function roomSettings(room: Model): Settings
	return {
		size = math.clamp(math.floor(tonumber(room:GetAttribute("MaxPlayers")) or MAX), 1, MAX),
		difficulty = if room:GetAttribute("Difficulty") == "Hardcore" then "Hardcore" else "Standard",
		friendsOnly = room:GetAttribute("FriendsOnly") == true,
	}
end

local function roomCount(room: Model): number
	return math.max(0, math.floor(tonumber(room:GetAttribute("Count")) or 0))
end

local function lobbyActive(): boolean
	if workspace:GetAttribute("RZ_ServerRole") == "Match" then return false end
	if localPlayer:GetAttribute("InMenu") == true or localPlayer:GetAttribute("InMatch") == true then return false end
	local st = Shared:GetAttribute("MatchState")
	return st == nil or st == "Lobby"
end

local function computeContext(): Context?
	if not lobbyActive() then return nil end
	local char = localPlayer.Character
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	if not (hrp and hrp:IsA("BasePart") and hum and hum.Health > 0) then return nil end

	local myIdx = math.floor(tonumber(localPlayer:GetAttribute("RZ_QueueRoom")) or 0)
	if myIdx > 0 then
		local room = roomByIndex(myIdx)
		if room and room:GetAttribute("State") == "Filling" and room:GetAttribute("HostUserId") == localPlayer.UserId then
			return { kind = "Host", room = room, index = myIdx }
		end
		return nil
	end

	local folder = getRoomsFolder()
	if not folder then return nil end
	local best: Model? = nil
	local bestDist = RANGE
	for _, m in ipairs(folder:GetChildren()) do
		if not m:IsA("Model") then continue end
		local anchor = m:FindFirstChild("Blocker") or m:FindFirstChild("Zone")
		if not (anchor and anchor:IsA("BasePart")) then continue end
		local d = hrp.Position - anchor.Position
		local flat = Vector3.new(d.X, 0, d.Z).Magnitude
		if flat <= bestDist and math.abs(d.Y) <= 12 then
			best, bestDist = m, flat
		end
	end
	if not best then return nil end
	local st = best:GetAttribute("State")
	if st == "Idle" or st == nil then
		return { kind = "Setup", room = best, index = roomIndexOf(best) }
	elseif st == "Filling" then
		return { kind = "Board", room = best, index = roomIndexOf(best) }
	end
	return nil
end

-- === Pending (loading) state on the primary button ===

local function setPending(action: string?, label: string?)
	pendingAction = action
	pendingToken += 1
	local tok = pendingToken
	local b = primaryBtn
	if b and action and label then
		b.Text = label
		b.Active = false
	end
	if action then
		task.delay(PENDING_TIMEOUT, function()
			if pendingToken == tok and pendingAction == action then
				pendingAction = nil
				setFeedback("No answer from the lift. Try again.", true)
				LiftHostController.Refresh()
			end
		end)
	end
end

-- === Actions ===

local function currentSettings(): Settings
	local c = current
	if c and c.kind == "Host" then
		return roomSettings(c.room)
	end
	return { size = draft.size, difficulty = draft.difficulty, friendsOnly = draft.friendsOnly }
end

local function applySetting(field: string, value: any)
	local c = current
	if not c then return end
	local s = currentSettings()
	if field == "size" then
		if c.kind == "Host" and value < roomCount(c.room) then
			AudioController.PlayUiError()
			setFeedback(ERR_TEXT.SIZE_BELOW_SQUAD, true)
			return
		end
		s.size = value
	elseif field == "difficulty" then
		s.difficulty = value
	elseif field == "friendsOnly" then
		s.friendsOnly = value
	end
	draft.size, draft.difficulty, draft.friendsOnly = s.size, s.difficulty, s.friendsOnly
	AudioController.PlayUiClick(if field == "difficulty" and value == "Hardcore" then 0.88 else 1.04)
	setFeedback("", false)
	if c.kind == "Host" then
		send("Configure", { size = s.size, difficulty = s.difficulty, friendsOnly = s.friendsOnly })
	end
	LiftHostController.Refresh()
end

local function onPrimary()
	local c = current
	if not c or pendingAction then return end
	AudioController.PlayUiClick(1.1)
	setFeedback("", false)
	if c.kind == "Setup" then
		if send("Open", c.index, { size = draft.size, difficulty = draft.difficulty, friendsOnly = draft.friendsOnly }) then
			setPending("Open", "OPENING...")
		end
	elseif c.kind == "Host" then
		if send("Start") then
			setPending("Start", "SEALING...")
		end
	elseif c.kind == "Board" then
		if send("Join", c.index) then
			setPending("Join", "BOARDING...")
		end
	end
end

local function inviteRobloxFriends()
	AudioController.PlayUiClick(1.0)
	task.spawn(function()
		local okCan, can = pcall(function()
			return SocialService:CanSendGameInviteAsync(localPlayer)
		end)
		if okCan and can then
			pcall(function()
				SocialService:PromptGameInvite(localPlayer)
			end)
		else
			setFeedback("Roblox invites are not available on this account.", true)
		end
	end)
end

-- === Invite list (host view) ===

local function candidates(): { Player }
	local out: { Player } = {}
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= localPlayer
			and p:GetAttribute("InMatch") ~= true
			and p:GetAttribute("InMenu") ~= true
			and math.floor(tonumber(p:GetAttribute("RZ_QueueRoom")) or 0) == 0
		then
			table.insert(out, p)
		end
	end
	table.sort(out, function(a, b)
		return a.DisplayName < b.DisplayName
	end)
	return out
end

local function rebuildInviteList(force: boolean)
	local list = inviteList
	if not list then return end
	local cands = candidates()
	list.Visible = #cands > 0
	if inviteEmpty then
		inviteEmpty.Visible = #cands == 0
	end
	local now = os.clock()
	local keyParts = {}
	for _, p in ipairs(cands) do
		local sent = inviteSentAt[p.UserId]
		local isSent = sent ~= nil and now - sent < INVITE_COOLDOWN
		table.insert(keyParts, tostring(p.UserId) .. (if isSent then "s" else ""))
	end
	local key = table.concat(keyParts, ",")
	if key == inviteRowsKey and not force then return end
	inviteRowsKey = key
	local rowH = if columnsOn then TOUCH_ROW_H else 36

	for _, ch in ipairs(list:GetChildren()) do
		if ch:IsA("Frame") then ch:Destroy() end
	end
	for i, p in ipairs(cands) do
		local row = Instance.new("Frame")
		row.Name = "Invite_" .. p.UserId
		row.LayoutOrder = i
		row.Size = UDim2.new(1, -6, 0, rowH)
		row.BackgroundTransparency = 1
		row.Parent = list
		local name = mkLabel(row, "Name", p.DisplayName, F.Body, 15, P.Bone)
		name.Size = UDim2.new(1, -96, 1, 0)
		name.TextTruncate = Enum.TextTruncate.AtEnd
		local sent = inviteSentAt[p.UserId]
		local isSent = sent ~= nil and now - sent < INVITE_COOLDOWN
		local btn = mkButton(row, "InviteButton", if isSent then "SENT" else "INVITE", 88, rowH, F.Button, 15)
		btn.AnchorPoint = Vector2.new(1, 0)
		btn.Position = UDim2.new(1, 0, 0, 0)
		btn.Active = not isSent
		local uid = p.UserId
		btn.Activated:Connect(function()
			if not btn.Active then return end
			AudioController.PlayUiClick(1.06)
			if send("Invite", uid) then
				inviteSentAt[uid] = os.clock()
				btn.Text = "SENT"
				btn.Active = false
			end
		end)
	end
end

-- === Build ===

local function build()
	local pg = localPlayer:WaitForChild("PlayerGui")
	local old = pg:FindFirstChild("RZ_LiftHostGui")
	if old then old:Destroy() end
	table.clear(sizeBtns)
	table.clear(modeBtns)
	table.clear(accessBtns)

	local sg = Instance.new("ScreenGui")
	sg.Name = "RZ_LiftHostGui"
	sg.DisplayOrder = 26
	sg.ResetOnSpawn = false
	sg.IgnoreGuiInset = false
	sg.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	sg.Enabled = false
	sg.Parent = pg
	UiTheme.ApplySelectionStyle(sg)
	gui = sg

	local p = Instance.new("Frame")
	p.Name = "Console"
	p.Size = UDim2.fromOffset(PANEL_W, 0)
	p.AutomaticSize = Enum.AutomaticSize.Y
	p.Parent = sg
	UiTheme.ApplyPanel(p, { transparency = 0.08, cornerRadius = 2 })
	-- Sink taps on the panel body so they never fall through to lobby buttons drawn underneath
	p.Active = true
	panel = p

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 16)
	pad.PaddingRight = UDim.new(0, 16)
	pad.PaddingTop = UDim.new(0, 14)
	pad.PaddingBottom = UDim.new(0, 14)
	pad.Parent = p
	panelPad = pad
	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 8)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = p
	panelLayout = layout
	-- Touch-only columns; empty and hidden on desktop (see setColumns)
	for i, colName in ipairs({ "ColMain", "ColSide" }) do
		local col = Instance.new("Frame")
		col.Name = colName
		col.LayoutOrder = 100 + i
		col.BackgroundTransparency = 1
		col.Size = UDim2.new()
		col.AutomaticSize = Enum.AutomaticSize.XY
		col.Visible = false
		col.Parent = p
		local cl = Instance.new("UIListLayout")
		cl.Padding = UDim.new(0, 6)
		cl.SortOrder = Enum.SortOrder.LayoutOrder
		cl.Parent = col
		if i == 1 then colMain = col else colSide = col end
	end

	local title = mkLabel(p, "Title", "LIFT 01", F.HeaderHeavy, 22, P.Bone)
	title.LayoutOrder = 1
	title.Size = UDim2.fromOffset(INNER_W, 26)
	titleLbl = title

	local sub = mkLabel(p, "Sub", "", F.Mono, 13, P.Muted)
	sub.LayoutOrder = 2
	sub.Size = UDim2.fromOffset(INNER_W, 0)
	sub.AutomaticSize = Enum.AutomaticSize.Y
	sub.TextWrapped = true
	subLbl = sub

	local div = Instance.new("Frame")
	div.Name = "Divider"
	div.LayoutOrder = 3
	div.Size = UDim2.fromOffset(INNER_W, 1)
	div.BackgroundColor3 = P.Stroke
	div.BorderSizePixel = 0
	div.Parent = p
	divider = div

	-- Squad size 1..6
	local sRow, sCtrl = mkRow(p, "SizeRow", "SQUAD", 4)
	sizeRow = sRow
	local cellW = math.floor((CTRL_W - 4 * (MAX - 1)) / MAX)
	for n = 1, MAX do
		local b = mkButton(sCtrl, "Size" .. n, tostring(n), cellW, 44, F.Mono, 18)
		b.LayoutOrder = n
		b.Activated:Connect(function()
			if b.Active then applySetting("size", n) end
		end)
		sizeBtns[n] = b
	end

	local halfW = math.floor((CTRL_W - 4) / 2)
	local mRow, mCtrl = mkRow(p, "ModeRow", "MODE", 5)
	modeRow = mRow
	for i, d in ipairs({ "Standard", "Hardcore" }) do
		local b = mkButton(mCtrl, d, string.upper(d), halfW, 44, F.Button, 16)
		b.LayoutOrder = i
		b.Activated:Connect(function()
			applySetting("difficulty", d)
		end)
		modeBtns[d] = b
	end

	local aRow, aCtrl = mkRow(p, "AccessRow", "ACCESS", 6)
	accessRow = aRow
	for i, spec in ipairs({ { key = "Open", text = "OPEN", value = false }, { key = "Friends", text = "FRIENDS ONLY", value = true } }) do
		local b = mkButton(aCtrl, spec.key, spec.text, halfW, 44, F.Button, 16)
		b.LayoutOrder = i
		b.Activated:Connect(function()
			applySetting("friendsOnly", spec.value)
		end)
		accessBtns[spec.key] = b
	end

	-- Invite (host only)
	local ih = Instance.new("Frame")
	ih.Name = "InviteHeader"
	ih.LayoutOrder = 7
	ih.Size = UDim2.fromOffset(INNER_W, 36)
	ih.BackgroundTransparency = 1
	ih.Parent = p
	inviteHeader = ih
	local ihl = mkLabel(ih, "Label", "INVITE", F.Mono, 12, P.Muted)
	ihl.Size = UDim2.fromOffset(LABEL_W, 36)
	local rf = mkButton(ih, "RobloxFriends", "ROBLOX FRIENDS", 150, 36, F.Button, 15)
	rf.AnchorPoint = Vector2.new(1, 0)
	rf.Position = UDim2.new(1, 0, 0, 0)
	rf.Activated:Connect(inviteRobloxFriends)

	local list = Instance.new("ScrollingFrame")
	list.Name = "InviteList"
	list.LayoutOrder = 8
	list.Size = UDim2.fromOffset(INNER_W, 76)
	list.BackgroundTransparency = 1
	list.BorderSizePixel = 0
	list.ScrollBarThickness = 3
	list.ScrollBarImageColor3 = P.Stroke
	list.CanvasSize = UDim2.new()
	list.AutomaticCanvasSize = Enum.AutomaticSize.Y
	list.ScrollingDirection = Enum.ScrollingDirection.Y
	list.Parent = p
	local ll = Instance.new("UIListLayout")
	ll.Padding = UDim.new(0, 4)
	ll.SortOrder = Enum.SortOrder.LayoutOrder
	ll.Parent = list
	inviteList = list

	local empty = mkLabel(p, "InviteEmpty", "Nobody else is free in the lobby. Invite Roblox friends instead.", F.Mono, 13, P.Muted)
	empty.LayoutOrder = 9
	empty.Size = UDim2.fromOffset(INNER_W, 0)
	empty.AutomaticSize = Enum.AutomaticSize.Y
	empty.TextWrapped = true
	inviteEmpty = empty

	-- Primary action, with the host's fold toggle beside it (hidden in Setup / Board)
	local ar = Instance.new("Frame")
	ar.Name = "ActionRow"
	ar.LayoutOrder = 10
	ar.Size = UDim2.fromOffset(INNER_W, 48)
	ar.BackgroundTransparency = 1
	ar.Parent = p
	actionRow = ar
	local arl = Instance.new("UIListLayout")
	arl.FillDirection = Enum.FillDirection.Horizontal
	arl.Padding = UDim.new(0, 6)
	arl.SortOrder = Enum.SortOrder.LayoutOrder
	arl.Parent = ar

	local prim = mkButton(ar, "Primary", "OPEN LIFT", INNER_W, 48, F.Button, 20)
	prim.LayoutOrder = 1
	prim.Activated:Connect(onPrimary)
	-- The shared selection outline is bone and vanishes on a bone button: mark focus in Signal
	prim.SelectionGained:Connect(function()
		local st = prim:FindFirstChildOfClass("UIStroke")
		if st then
			st.Color = P.Signal
			st.Thickness = 4
		end
	end)
	prim.SelectionLost:Connect(function()
		local st = prim:FindFirstChildOfClass("UIStroke")
		if st then
			st.Color = P.Bone
			st.Thickness = 1
		end
	end)
	primaryBtn = prim

	local fold = mkButton(ar, "SetupToggle", "SETUP", FOLD_W, 48, F.Button, 20)
	fold.LayoutOrder = 2
	fold.Visible = false
	fold.Activated:Connect(function()
		hostExpanded = not hostExpanded
		AudioController.PlayUiClick(if hostExpanded then 1.04 else 0.96)
		LiftHostController.Refresh()
	end)
	foldBtn = fold

	local fb = mkLabel(p, "Feedback", "", F.Mono, 13, P.Muted)
	fb.LayoutOrder = 11
	fb.Size = UDim2.fromOffset(INNER_W, 0)
	fb.AutomaticSize = Enum.AutomaticSize.Y
	fb.TextWrapped = true
	fb.Visible = false
	feedbackLbl = fb
end

-- Resize everything in the settings column to a new inner width; row controls split what is left
-- after the row label evenly.
local function setInnerWidth(w: number, labelW: number, rowH: number)
	innerW = w
	for _, l in ipairs({ titleLbl, subLbl }) do
		if l then l.Size = UDim2.fromOffset(w, l.Size.Y.Offset) end
	end
	if divider then divider.Size = UDim2.fromOffset(w, 1) end
	for _, row in ipairs({ sizeRow, modeRow, accessRow }) do
		if row then
			row.Size = UDim2.fromOffset(w, rowH)
			local lbl = row:FindFirstChild("Label") :: TextLabel?
			if lbl then lbl.Size = UDim2.fromOffset(labelW, rowH) end
			local ctrl = row:FindFirstChild("Controls") :: Frame?
			if ctrl then
				local ctrlW = w - labelW
				ctrl.Position = UDim2.fromOffset(labelW, 0)
				ctrl.Size = UDim2.fromOffset(ctrlW, rowH)
				local btns = {}
				for _, b in ipairs(ctrl:GetChildren()) do
					if b:IsA("TextButton") then table.insert(btns, b) end
				end
				local cellW = math.floor((ctrlW - 4 * (#btns - 1)) / math.max(#btns, 1))
				for _, b in ipairs(btns) do b.Size = UDim2.fromOffset(cellW, rowH) end
			end
		end
	end
end

-- Desktop keeps one column. Touch moves the settings into ColMain and the invites/feedback into
-- ColSide, laid out horizontally, because one column is taller than a landscape phone.
local function setColumns(on: boolean)
	local p, main, side, layout, pad = panel, colMain, colSide, panelLayout, panelPad
	if not (p and main and side and layout and pad) then return end
	if on ~= columnsOn then
		columnsOn = on
		local mainItems = { titleLbl, subLbl, divider, sizeRow, modeRow, accessRow, actionRow }
		local sideItems = { inviteHeader, inviteList, inviteEmpty, feedbackLbl }
		for _, it in ipairs(mainItems) do
			if it then it.Parent = if on then main else p end
		end
		for _, it in ipairs(sideItems) do
			if it then it.Parent = if on then side else p end
		end
		main.Visible = on
		layout.FillDirection = if on then Enum.FillDirection.Horizontal else Enum.FillDirection.Vertical
		layout.Padding = UDim.new(0, if on then 16 else 8)
		local v = if on then 10 else 14
		pad.PaddingTop = UDim.new(0, v)
		pad.PaddingBottom = UDim.new(0, v)
		p.Size = if on then UDim2.new() else UDim2.fromOffset(PANEL_W, 0)
		p.AutomaticSize = if on then Enum.AutomaticSize.XY else Enum.AutomaticSize.Y
		if on then setInnerWidth(TOUCH_INNER_W, TOUCH_LABEL_W, TOUCH_ROW_H) else setInnerWidth(INNER_W, LABEL_W, 44) end
		local ih = inviteHeader
		if ih then
			local h = if on then TOUCH_ROW_H else 36
			ih.Size = UDim2.fromOffset(INNER_W, h)
			for _, c in ipairs(ih:GetChildren()) do
				if c:IsA("GuiObject") then c.Size = UDim2.fromOffset(c.Size.X.Offset, h) end
			end
		end
		if inviteList then inviteList.Size = UDim2.fromOffset(INNER_W, if on then 2 * TOUCH_ROW_H + 4 else 76) end
		inviteRowsKey = ""
		if inviteHeader and inviteHeader.Visible then rebuildInviteList(true) end -- same rows, new height
	end
	local fb = feedbackLbl
	side.Visible = on and ((inviteHeader ~= nil and inviteHeader.Visible) or (fb ~= nil and fb.Visible))
end

-- The queue panel's box in this gui's own units, or nil while it is not on screen.
local function queueHudBox(): { x: number, y: number, w: number, h: number }?
	local sg = gui
	local pg = localPlayer:FindFirstChild("PlayerGui")
	local qg = if pg then pg:FindFirstChild("RZ_QueueGui") else nil
	local hud = if qg then qg:FindFirstChild("QueueHudPanel") else nil
	if not (sg and qg and qg:IsA("ScreenGui") and qg.Enabled and hud and hud:IsA("GuiObject") and hud.Visible) then return nil end
	if hud.AbsoluteSize.X < 1 then return nil end
	local sc = sg:FindFirstChild("RZ_DeviceScale")
	local s = if sc and sc:IsA("UIScale") then math.max(sc.Scale, 0.01) else 1
	local pos = (hud.AbsolutePosition - sg.AbsolutePosition) / s
	return { x = pos.X, y = pos.Y, w = hud.AbsoluteSize.X / s, h = hud.AbsoluteSize.Y / s }
end

local function placePanel()
	local p = panel
	if not p then return end
	local c = current
	local folded = c ~= nil and c.kind == "Host" and not hostExpanded
	local touch = UiTheme.GetPreferredInput() == "Touch"
	setColumns(touch and not folded)
	-- The open console reaches the touch SPRINT/CROUCH corner; MovementController hides them meanwhile
	localPlayer:SetAttribute("RZ_LiftConsoleOpen", touch and not folded and c ~= nil)
	-- Phones render this gui at ~0.86 (UiScaleController touch floor): a 64-unit action row is ~55 px
	local rowH = if touch then 64 else 48
	local ar, prim, fold = actionRow, primaryBtn, foldBtn
	local hud = if folded then queueHudBox() else nil
	-- Folded, the strip hangs under the queue panel and takes its width: the line "Press START" sits right above START
	-- (on a phone it may be narrower than the console, or the two of them cover the player)
	local w = if hud then math.max(if touch then 238 else innerW, hud.w - 32) else innerW
	local foldW = if hud and touch then 84 else FOLD_W
	if ar and prim and fold then
		ar.Size = UDim2.fromOffset(w, rowH)
		prim.Size = UDim2.fromOffset(if fold.Visible then w - foldW - 6 else w, rowH)
		prim.TextSize = if folded then 24 else 20
		fold.Size = UDim2.fromOffset(foldW, rowH)
	end
	if not columnsOn then
		p.Size = UDim2.fromOffset(w + 32, 0)
	end
	if hud then
		p.AnchorPoint = Vector2.new(0.5, 0)
		p.Position = UDim2.fromOffset(hud.x + hud.w / 2, hud.y + hud.h + 6)
	elseif touch and not folded then
		-- Thumbstick (left) and jump/crouch (right) own the lower corners on phones.
		-- A host's console keeps right: the queue strip, down to its leave button, needs the left edge.
		local hosting = c ~= nil and c.kind == "Host"
		p.AnchorPoint = Vector2.new(if hosting then 1 else 0.5, 0.5)
		p.Position = if hosting then UDim2.new(1, -4, 0.5, 0) else UDim2.new(0.5, 0, 0.5, 0)
	else
		local rightOff = if UiTheme.GetPreferredInput() == "Gamepad" then -72 else -24
		p.AnchorPoint = Vector2.new(1, 0.5)
		p.Position = UDim2.new(1, rightOff, 0.5, 0)
	end
end

-- === Refresh ===

function LiftHostController.Refresh()
	local c = current
	local sg = gui
	if not sg then return end
	if not c then
		if GuiService.SelectedObject and GuiService.SelectedObject:IsDescendantOf(sg) then
			pcall(function() GuiService.SelectedObject = nil end)
		end
		sg.Enabled = false
		localPlayer:SetAttribute("RZ_LiftConsoleOpen", nil)
		return
	end
	sg.Enabled = true

	local isHost = c.kind == "Host"
	local isBoard = c.kind == "Board"
	local s = if isBoard then roomSettings(c.room) else currentSettings()
	local count = roomCount(c.room)
	local liftName = string.format("LIFT %02d", c.index)

	if titleLbl then
		titleLbl.Text = if isHost then liftName .. " // YOUR LIFT" elseif isBoard then liftName .. " // BOARDING" else liftName
	end
	if subLbl then
		if c.kind == "Setup" then
			subLbl.Text = "Open this lift as host. Nobody descends until you start."
		elseif isHost then
			subLbl.Text = "Doors stay open. Start when your squad is aboard."
		else
			local hostId = tonumber(c.room:GetAttribute("HostUserId")) or 0
			local host = Players:GetPlayerByUserId(hostId)
			subLbl.Text = string.format("Hosted by %s // %s // %s",
				if host then host.DisplayName else "unknown",
				string.upper(s.difficulty),
				if s.friendsOnly then "FRIENDS ONLY" else "OPEN")
		end
	end

	-- Folded host view: only the action row stays, so the player inside the cab sees one small strip
	local folded = isHost and not hostExpanded
	if titleLbl then titleLbl.Visible = not folded end
	if subLbl then subLbl.Visible = not folded end
	if divider then divider.Visible = not folded end
	local editable = not isBoard and not folded
	for _, row in ipairs({ sizeRow, modeRow, accessRow }) do
		if row then row.Visible = editable end
	end
	local showInvites = isHost and not folded
	if inviteHeader then inviteHeader.Visible = showInvites end
	if inviteList then inviteList.Visible = showInvites end
	if inviteEmpty then inviteEmpty.Visible = false end
	if showInvites then
		rebuildInviteList(false)
	end
	local fold = foldBtn
	if fold then
		fold.Visible = isHost
		fold.Text = if hostExpanded then "HIDE" else "SETUP"
	end

	if editable then
		for n, b in ipairs(sizeBtns) do
			local allowed = (not isHost) or n >= count
			if b.Active ~= allowed then
				b.Active = allowed
			end
			styleChoice(b, n == s.size, false)
		end
		for d, b in pairs(modeBtns) do
			styleChoice(b, s.difficulty == d, d == "Hardcore")
		end
		styleChoice(accessBtns.Open, not s.friendsOnly, false)
		styleChoice(accessBtns.Friends, s.friendsOnly, false)
	end

	local b = primaryBtn
	if b and not pendingAction then
		local full = count >= s.size
		if c.kind == "Setup" then
			b.Text = "OPEN LIFT"
			b.Active = true
		elseif isHost then
			b.Text = string.format("START  %d/%d", count, s.size)
			b.Active = true
		else
			b.Text = if full then "LIFT FULL" else string.format("BOARD LIFT  %d/%d", count, s.size)
			b.Active = not full
		end
	end
	if b then stylePrimary(b) end
	placePanel()
	if UiTheme.GetPreferredInput() == "Gamepad" and primaryBtn and primaryBtn.Active then
		local sel = GuiService.SelectedObject
		local selGui = if sel and sel:IsDescendantOf(game) then sel:FindFirstAncestorOfClass("ScreenGui") else nil
		local otherGuiHoldingFocus = sel ~= nil and sel.Visible and selGui ~= nil and selGui ~= sg and selGui.Enabled
		if not otherGuiHoldingFocus and not (sel and sel:IsDescendantOf(sg) and sel.Visible) then
			pcall(function() GuiService.SelectedObject = primaryBtn end)
		end
	end
end

local function contextKey(c: Context?): string
	if not c then return "" end
	return c.kind .. ":" .. c.index
end

local function onHostResult(payload: any)
	if typeof(payload) ~= "table" then return end
	if payload.kind == "HostResult" then
		local action = tostring(payload.action)
		if pendingAction == action then
			pendingAction = nil
			pendingToken += 1
		end
		if payload.ok == true then
			if action == "Invite" then
				setFeedback("Invite sent.", false)
			else
				setFeedback("", false)
			end
		else
			local err = tostring(payload.err or "")
			setFeedback(ERR_TEXT[err] or "The lift refused that. Try again.", true)
			AudioController.PlayUiError()
			if action == "Invite" then
				inviteRowsKey = "" -- let the row re-enable on next rebuild
				for uid in pairs(inviteSentAt) do
					inviteSentAt[uid] = nil
				end
			end
		end
		LiftHostController.Refresh()
	end
end

function LiftHostController.Init()
	build()
	local infoRemote = Remotes:WaitForChild("QueueInfo", 10)
	if infoRemote and infoRemote:IsA("RemoteEvent") then
		infoRemote.OnClientEvent:Connect(onHostResult)
	end
	UiTheme.OnPreferredInputChanged(function()
		placePanel()
		LiftHostController.Refresh()
	end)

	local acc = 0
	RunService.Heartbeat:Connect(function(dt: number)
		acc += dt
		if acc < 0.15 then return end
		acc = 0
		local nextCtx = computeContext()
		if contextKey(nextCtx) ~= contextKey(current) then
			local wasOpen = current ~= nil
			current = nextCtx
			pendingAction = nil
			inviteRowsKey = ""
			hostExpanded = false
			setFeedback("", false)
			if nextCtx and not wasOpen then
				AudioController.PlayUiHover()
			end
		else
			current = nextCtx
		end
		LiftHostController.Refresh()
	end)
end

return LiftHostController
