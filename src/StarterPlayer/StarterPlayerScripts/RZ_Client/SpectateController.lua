--!strict
-- StarterPlayerScripts.RZ_Client.SpectateController
-- Downed-player flow once a player loses their LAST life:
--   * "SIGNAL LOST" panel (Base terminal + Analog found-footage layer): Second Wind revive offer (live price), SPECTATE (co-op only), EXIT TO LOBBY.
--   * Third-person spectator camera on living squadmates with camcorder feed framing (corner brackets, CAM: <name>, REC + timecode), cycle with Q/E, Left/Right, L1/R1 or on-screen arrows.
--   * Server keeps the spectated area streamed in (MenuAction "SpectateTarget").
-- The server owns every rule (eligibility, once-per-match, prompt gating); this module only presents it.

local GuiService = game:GetService("GuiService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local UiTheme = require(Shared:WaitForChild("UiTheme"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local MenuActionRemote = Remotes:WaitForChild("MenuAction") :: RemoteEvent

local AudioController = require(script.Parent:WaitForChild("AudioController"))
local StoreController = require(script.Parent:WaitForChild("StoreController"))

local SpectateController = {}

local localPlayer = Players.LocalPlayer
local P = UiTheme.Palette

type Mode = "None" | "Choice" | "Spectate"
local mode: Mode = "None"

local gui: ScreenGui? = nil
local dim: Frame? = nil
local analogOverlay: Frame? = nil
local downPanel: Frame? = nil
local reviveCard: Frame? = nil
local reviveBtn: TextButton? = nil
local reviveTimer: TextLabel? = nil
local reviveBarFill: Frame? = nil
local reviveNote: TextLabel? = nil
local spectateBtn: TextButton? = nil
local specBar: Frame? = nil
local specKicker: TextLabel? = nil
local specName: TextLabel? = nil
local noTeammatesBanner: Frame? = nil
local viewfinderFrame: Frame? = nil
local feedHeader: Frame? = nil
local feedCamLabel: TextLabel? = nil
local startRecFn: (() -> ())? = nil
local stopRecFn: (() -> ())? = nil
local miniReviveBtn: TextButton? = nil
local hauntBtn: TextButton? = nil

local currentTarget: Player? = nil
local lastSentTargetId: number? = nil
local orbitAngle = 0
local orbitBound = false
local savedZoom: { min: number, max: number }? = nil

local revivePriceText: string? = nil
local revivePriceState: "idle" | "loading" | "ok" | "fail" = "idle"

-- ===================== helpers =====================

local function inActState(): boolean
	local st = tostring(Shared:GetAttribute("MatchState") or "Lobby")
	return st == "Act1" or st == "Act2" or st == "Act3"
end

local function isDowned(): boolean
	return localPlayer:GetAttribute("InMatch") == true
		and inActState()
		and localPlayer:GetAttribute("Alive") ~= true
		and localPlayer:GetAttribute("Spectating") == true
end

local function isSolo(): boolean
	return Shared:GetAttribute("SoloMode") == true
end

local function getAliveSquadmates(): { Player }
	local list: { Player } = {}
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= localPlayer and p:GetAttribute("InMatch") == true and p:GetAttribute("Alive") == true then
			local char = p.Character
			if char and char:FindFirstChildOfClass("Humanoid") then
				table.insert(list, p)
			end
		end
	end
	table.sort(list, function(a, b)
		return a.UserId < b.UserId
	end)
	return list
end

local function reviveSecondsLeft(): number
	local endsAt = localPlayer:GetAttribute("ReviveOfferEndsAt")
	if typeof(endsAt) ~= "number" then return 0 end
	return math.max(0, endsAt - workspace:GetServerTimeNow())
end

local function reviveAvailable(): boolean
	local used = tonumber(localPlayer:GetAttribute("RevivesUsed")) or 0
	return used < Config.RevivesPerPlayerPerMatch and reviveSecondsLeft() > 0
end

local function reviveCredits(): number
	return math.max(0, math.floor(tonumber(localPlayer:GetAttribute("ReviveCredits")) or 0))
end

local function loadRevivePrice()
	if revivePriceState == "loading" or revivePriceState == "ok" then return end
	revivePriceState = "loading"
	task.spawn(function()
		local ok, info = pcall(function()
			return MarketplaceService:GetProductInfoAsync(Config.Products.ReviveLife.id, Enum.InfoType.Product)
		end)
		if ok and typeof(info) == "table" and (info :: any).IsForSale ~= false and typeof((info :: any).PriceInRobux) == "number" then
			revivePriceText = "R$ " .. tostring((info :: any).PriceInRobux)
			revivePriceState = "ok"
		else
			-- Never cache a failure: try again on the next offer
			revivePriceText = nil
			revivePriceState = "fail"
		end
	end)
end

-- ===================== UI construction =====================

local function mkLabel(parent: Instance, name: string, text: string, fontFace: Font, size: number, color: Color3, order: number, height: number?): TextLabel
	local l = Instance.new("TextLabel")
	l.Name = name
	l.BackgroundTransparency = 1
	l.Size = UDim2.new(1, 0, 0, height or (size + 6))
	l.FontFace = fontFace
	l.TextSize = size
	l.TextColor3 = color
	l.Text = text
	l.TextWrapped = true
	l.TextTruncate = Enum.TextTruncate.AtEnd
	l.LayoutOrder = order
	l.Parent = parent
	local con = Instance.new("UITextSizeConstraint")
	con.MinTextSize = 12
	con.MaxTextSize = math.max(size, 14)
	con.Parent = l
	return l
end

local function mkButton(parent: Instance, name: string, text: string, accent: Color3?, size: UDim2, order: number, opts: UiTheme.ButtonOpts?): TextButton
	local b = Instance.new("TextButton")
	b.Name = name
	b.Size = size
	b.Text = text
	b.TextSize = 15
	b.FontFace = UiTheme.FontFaces.Button
	b.LayoutOrder = order
	b.Parent = parent
	local btnOpts: UiTheme.ButtonOpts = {
		variant = if opts then opts.variant else "secondary",
		fontFace = UiTheme.FontFaces.Button,
		textColor = if opts then opts.textColor else nil,
		strokeThickness = if opts and opts.strokeThickness ~= nil then opts.strokeThickness else 1,
		strokeColor = if opts then opts.strokeColor else nil,
		cornerRadius = 2,
	}
	UiTheme.ApplyButton(b, accent, btnOpts)
	return b
end

local function mkContentHost(
	parent: GuiObject,
	zIndex: number,
	padTop: number,
	padBottom: number,
	padLeft: number,
	padRight: number,
	spacing: number
): Frame
	local content = Instance.new("Frame")
	content.Name = "Content"
	content.BackgroundTransparency = 1
	content.BorderSizePixel = 0
	content.Position = UDim2.fromOffset(0, 0)
	content.Size = UDim2.fromScale(1, 0)
	content.AutomaticSize = Enum.AutomaticSize.Y
	content.ZIndex = zIndex
	content.Parent = parent

	local pad = Instance.new("UIPadding")
	pad.PaddingTop = UDim.new(0, padTop)
	pad.PaddingBottom = UDim.new(0, padBottom)
	pad.PaddingLeft = UDim.new(0, padLeft)
	pad.PaddingRight = UDim.new(0, padRight)
	pad.Parent = content

	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Vertical
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.HorizontalAlignment = Enum.HorizontalAlignment.Center
	list.Padding = UDim.new(0, spacing)
	list.Parent = content

	return content
end

local function setButtonEnabled(b: TextButton?, enabled: boolean)
	if not b then return end
	b.Active = enabled
	pcall(function()
		b.Interactable = enabled
	end)
	b.AutoButtonColor = false
end

local function buildGui()
	local pg = localPlayer:WaitForChild("PlayerGui")
	local old = pg:FindFirstChild("RZ_SpectateGui")
	if old then old:Destroy() end

	local sg = Instance.new("ScreenGui")
	sg.Name = "RZ_SpectateGui"
	sg.ResetOnSpawn = false
	sg.IgnoreGuiInset = true
	sg.DisplayOrder = 46
	sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	sg.Enabled = false

	-- Dim + vignette behind the choice panel
	local d = Instance.new("Frame")
	d.Name = "Dim"
	d.Size = UDim2.fromScale(1, 1)
	d.BackgroundColor3 = P.Bg
	d.BackgroundTransparency = 0.42
	d.BorderSizePixel = 0
	d.Active = false
	d.Interactable = false
	d.ZIndex = 1
	d.Parent = sg
	UiTheme.AttachVignette(d, "RZ_DownVignette", 0.35, 1)
	dim = d

	-- ===== Analog found-footage overlay (faint scanlines on overlay only, corner brackets, REC + timecode) =====
	local analog = Instance.new("Frame")
	analog.Name = "AnalogOverlay"
	analog.Size = UDim2.fromScale(1, 1)
	analog.BackgroundTransparency = 1
	analog.BorderSizePixel = 0
	analog.Active = false
	analog.Interactable = false
	analog.Visible = false
	analog.ZIndex = 2
	analog.Parent = sg
	analogOverlay = analog

	local scanlines = Instance.new("ImageLabel")
	scanlines.Name = "Scanlines"
	scanlines.Size = UDim2.fromScale(1, 1)
	scanlines.BackgroundTransparency = 1
	scanlines.BorderSizePixel = 0
	scanlines.Image = UiTheme.Textures.Scanlines
	scanlines.ImageColor3 = P.Bone
	scanlines.ImageTransparency = 0.90
	scanlines.ScaleType = Enum.ScaleType.Tile
	scanlines.TileSize = UDim2.fromOffset(64, 64)
	scanlines.Active = false
	scanlines.Interactable = false
	scanlines.ZIndex = 2
	scanlines.Parent = analog

	-- Thin Bone corner brackets (visible in both Downed Choice and Spectate camera feed)
	local vf = Instance.new("Frame")
	vf.Name = "Viewfinder"
	vf.Size = UDim2.fromScale(1, 1)
	vf.BackgroundTransparency = 1
	vf.Active = false
	vf.Interactable = false
	vf.Visible = false
	vf.ZIndex = 3
	vf.Parent = sg
	viewfinderFrame = vf

	local function makeBracket(name: string, anchor: Vector2, pos: UDim2, hAnchor: Vector2, hPos: UDim2, vAnchor: Vector2, vPos: UDim2)
		local corner = Instance.new("Frame")
		corner.Name = name
		corner.AnchorPoint = anchor
		corner.Position = pos
		corner.Size = UDim2.fromOffset(22, 22)
		corner.BackgroundTransparency = 1
		corner.Active = false
		corner.Interactable = false
		corner.Parent = vf

		local h = Instance.new("Frame")
		h.AnchorPoint = hAnchor
		h.Position = hPos
		h.Size = UDim2.fromOffset(22, 1)
		h.BackgroundColor3 = P.Bone
		h.BackgroundTransparency = 0.40
		h.BorderSizePixel = 0
		h.Parent = corner

		local v = Instance.new("Frame")
		v.AnchorPoint = vAnchor
		v.Position = vPos
		v.Size = UDim2.fromOffset(1, 22)
		v.BackgroundColor3 = P.Bone
		v.BackgroundTransparency = 0.40
		v.BorderSizePixel = 0
		v.Parent = corner
	end

	makeBracket("TopLeft", Vector2.new(0, 0), UDim2.new(0, 22, 0, 56), Vector2.new(0, 0), UDim2.fromScale(0, 0), Vector2.new(0, 0), UDim2.fromScale(0, 0))
	makeBracket("TopRight", Vector2.new(1, 0), UDim2.new(1, -22, 0, 56), Vector2.new(1, 0), UDim2.fromScale(1, 0), Vector2.new(1, 0), UDim2.fromScale(1, 0))
	makeBracket("BottomLeft", Vector2.new(0, 1), UDim2.new(0, 22, 1, -22), Vector2.new(0, 1), UDim2.fromScale(0, 1), Vector2.new(0, 1), UDim2.fromScale(0, 1))
	makeBracket("BottomRight", Vector2.new(1, 1), UDim2.new(1, -22, 1, -22), Vector2.new(1, 1), UDim2.fromScale(1, 1), Vector2.new(1, 1), UDim2.fromScale(1, 1))

	-- Top-right camcorder header inside viewfinder safe area: REC + timecode + "CAM: <name>".
	-- Top-right (not top-left) so it never sits on the HUD lives panel, which stays on screen while downed/spectating.
	local fHeader = Instance.new("Frame")
	fHeader.Name = "FeedHeader"
	fHeader.AnchorPoint = Vector2.new(1, 0)
	fHeader.Position = UDim2.new(1, -34, 0, 64)
	fHeader.Size = UDim2.fromOffset(320, 44)
	fHeader.BackgroundTransparency = 1
	fHeader.Active = false
	fHeader.Interactable = false
	fHeader.Visible = false
	fHeader.ZIndex = 4
	fHeader.Parent = sg
	feedHeader = fHeader

	local fhList = Instance.new("UIListLayout")
	fhList.FillDirection = Enum.FillDirection.Vertical
	fhList.HorizontalAlignment = Enum.HorizontalAlignment.Right
	fhList.Padding = UDim.new(0, 2)
	fhList.SortOrder = Enum.SortOrder.LayoutOrder
	fhList.Parent = fHeader

	local recBadge, startRec, stopRec = UiTheme.MakeRecBadge(fHeader)
	recBadge.LayoutOrder = 1
	recBadge.ZIndex = 5
	startRecFn = startRec
	stopRecFn = stopRec

	local camLbl = Instance.new("TextLabel")
	camLbl.Name = "CamLabel"
	camLbl.LayoutOrder = 2
	camLbl.Size = UDim2.new(1, 0, 0, 18)
	camLbl.BackgroundTransparency = 1
	camLbl.Text = "CAM: SIGNAL LOST"
	UiTheme.ApplyMono(camLbl, 13, P.Bone)
	camLbl.TextXAlignment = Enum.TextXAlignment.Right
	camLbl.TextTruncate = Enum.TextTruncate.AtEnd
	camLbl.Active = false
	camLbl.Interactable = false
	camLbl.ZIndex = 5
	camLbl.Parent = fHeader
	feedCamLabel = camLbl

	-- ===== Choice panel (Flat facility terminal, sharp corners, hairline Danger stroke) =====
	local panel = Instance.new("Frame")
	panel.Name = "DownPanel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(456, 0)
	panel.AutomaticSize = Enum.AutomaticSize.Y
	panel.ZIndex = 5
	panel.Parent = sg
	UiTheme.ApplyPanel(panel, {
		cornerRadius = 2,
		strokeColor = P.Danger,
		strokeThickness = 1,
		strokeTransparency = 0,
		transparency = 0.12,
	})
	local pcon = Instance.new("UISizeConstraint")
	pcon.MinSize = Vector2.new(340, 180)
	pcon.MaxSize = Vector2.new(472, 500)
	pcon.Parent = panel
	downPanel = panel

	local panelContent = mkContentHost(panel, 6, 20, 18, 22, 22, 12)

	-- Header block
	local header = Instance.new("Frame")
	header.Name = "Header"
	header.BackgroundTransparency = 1
	header.Size = UDim2.new(1, 0, 0, 74)
	header.LayoutOrder = 1
	header.Parent = panelContent

	local kicker = mkLabel(header, "Kicker", "0.0 Hz // SIGNAL TERMINATED", UiTheme.FontFaces.Mono, 13, P.DangerText, 1, 16)
	kicker.Position = UDim2.fromOffset(0, 0)

	local titleLbl = mkLabel(header, "Title", "SIGNAL LOST", UiTheme.FontFaces.Title, 32, P.Bone, 2, 36)
	titleLbl.Position = UDim2.fromOffset(0, 18)

	local subLbl = mkLabel(header, "Sub", "You are out of lives.", UiTheme.FontFaces.Body, 14, P.Muted, 3, 18)
	subLbl.Position = UDim2.fromOffset(0, 56)

	-- Hairline divider
	local divider = Instance.new("Frame")
	divider.Name = "Divider"
	divider.Size = UDim2.new(1, 0, 0, 1)
	divider.BackgroundColor3 = P.Stroke
	divider.BackgroundTransparency = 0
	divider.BorderSizePixel = 0
	divider.LayoutOrder = 2
	divider.Parent = panelContent

	-- Revive card (flat terminal sub-panel, zero left accent stripe, zero amber)
	local card = Instance.new("Frame")
	card.Name = "ReviveCard"
	card.Size = UDim2.fromScale(1, 0)
	card.AutomaticSize = Enum.AutomaticSize.Y
	card.LayoutOrder = 3
	card.ZIndex = 7
	card.Parent = panelContent
	UiTheme.ApplyPanel(card, {
		bg = P.Bg,
		cornerRadius = 2,
		strokeColor = P.Signal,
		strokeThickness = 1,
		strokeTransparency = 0,
		transparency = 0.08,
	})
	local ccon = Instance.new("UISizeConstraint")
	ccon.MinSize = Vector2.new(0, 144)
	ccon.MaxSize = Vector2.new(500, 240)
	ccon.Parent = card
	reviveCard = card

	local cardContent = mkContentHost(card, 8, 14, 14, 16, 16, 8)
	mkLabel(cardContent, "Head", "SECOND WIND", UiTheme.FontFaces.Header, 18, P.Bone, 1, 22)
	mkLabel(cardContent, "Desc", "Get back in with 1 life. Once per match.", UiTheme.FontFaces.Body, 14, P.Muted, 2, 18)
	local revBtn = mkButton(cardContent, "Btn_Revive", "REVIVE", nil, UDim2.new(1, 0, 0, 48), 3, {
		variant = "primary",
	})
	revBtn.TextSize = 16
	reviveBtn = revBtn

	local timerWrap = Instance.new("Frame")
	timerWrap.Name = "TimerWrap"
	timerWrap.BackgroundTransparency = 1
	timerWrap.Size = UDim2.new(1, 0, 0, 26)
	timerWrap.LayoutOrder = 4
	timerWrap.Parent = cardContent

	local bar = Instance.new("Frame")
	bar.Name = "TimerBar"
	bar.Position = UDim2.fromOffset(0, 2)
	bar.Size = UDim2.new(1, 0, 0, 4)
	bar.BackgroundColor3 = P.Bg
	bar.BorderSizePixel = 0
	bar.ClipsDescendants = true
	bar.Parent = timerWrap
	local barStroke = Instance.new("UIStroke")
	barStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	barStroke.Color = P.Stroke
	barStroke.Thickness = 1
	barStroke.Parent = bar
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = P.Signal
	fill.BorderSizePixel = 0
	fill.Parent = bar
	reviveBarFill = fill

	local tLbl = mkLabel(timerWrap, "Timer", "", UiTheme.FontFaces.Mono, 12, P.Muted, 2, 16)
	tLbl.Position = UDim2.fromOffset(0, 10)
	reviveTimer = tLbl

	-- Status readout shown when ReviveCard is hidden (expired / already used)
	local noteLbl = mkLabel(panelContent, "Note", "", UiTheme.FontFaces.Body, 14, P.Muted, 4, 34)
	noteLbl.BackgroundColor3 = P.Bg
	noteLbl.BackgroundTransparency = 0.12
	noteLbl.Visible = false
	local noteCorner = Instance.new("UICorner")
	noteCorner.CornerRadius = UDim.new(0, 2)
	noteCorner.Parent = noteLbl
	local noteStroke = Instance.new("UIStroke")
	noteStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	noteStroke.Color = P.Stroke
	noteStroke.Thickness = 1
	noteStroke.Parent = noteLbl
	reviveNote = noteLbl

	-- Spectate / Exit row (46px tall buttons, >= 44px tap target)
	local row = Instance.new("Frame")
	row.Name = "ButtonRow"
	row.BackgroundTransparency = 1
	row.Size = UDim2.new(1, 0, 0, 46)
	row.LayoutOrder = 5
	row.Parent = panelContent
	local rlist = Instance.new("UIListLayout")
	rlist.FillDirection = Enum.FillDirection.Horizontal
	rlist.HorizontalAlignment = Enum.HorizontalAlignment.Center
	rlist.SortOrder = Enum.SortOrder.LayoutOrder
	rlist.Padding = UDim.new(0, 10)
	rlist.Parent = row
	spectateBtn = mkButton(row, "Btn_Spectate", "SPECTATE", nil, UDim2.new(0.5, -5, 1, 0), 1, { variant = "primary" })
	local exitBtn = mkButton(row, "Btn_Exit", "EXIT TO LOBBY", nil, UDim2.new(0.5, -5, 1, 0), 2, { variant = "danger" })

	-- ===== Top-center hairline alert banner: "NO ALIVE TEAMMATES REMAINING" =====
	local alert = Instance.new("Frame")
	alert.Name = "NoTeammatesBanner"
	alert.AnchorPoint = Vector2.new(0.5, 0)
	alert.Position = UDim2.new(0.5, 0, 0, 58)
	alert.Size = UDim2.fromOffset(440, 38)
	alert.Active = false
	alert.Interactable = false
	alert.Visible = false
	alert.ZIndex = 5
	alert.Parent = sg
	UiTheme.ApplyPanel(alert, {
		cornerRadius = 2,
		strokeColor = P.Danger,
		strokeThickness = 1,
		transparency = 0.12,
	})
	noTeammatesBanner = alert

	local alertCon = Instance.new("UISizeConstraint")
	alertCon.MinSize = Vector2.new(260, 34)
	alertCon.MaxSize = Vector2.new(480, 44)
	alertCon.Parent = alert

	local alertLbl = Instance.new("TextLabel")
	alertLbl.Name = "Label"
	alertLbl.Size = UDim2.new(1, -20, 1, 0)
	alertLbl.Position = UDim2.fromOffset(10, 0)
	alertLbl.BackgroundTransparency = 1
	alertLbl.Text = "NO ALIVE TEAMMATES REMAINING"
	UiTheme.ApplyMono(alertLbl, 13, P.DangerText)
	alertLbl.TextXAlignment = Enum.TextXAlignment.Center
	alertLbl.TextYAlignment = Enum.TextYAlignment.Center
	alertLbl.TextTruncate = Enum.TextTruncate.AtEnd
	alertLbl.ZIndex = 6
	alertLbl.Parent = alert

	local alertTxtCon = Instance.new("UITextSizeConstraint")
	alertTxtCon.MinTextSize = 12
	alertTxtCon.MaxTextSize = 14
	alertTxtCon.Parent = alertLbl

	local function syncTopSafeOffset()
		local topInset = GuiService.TopbarInset
		local topY = math.max(52, math.ceil(topInset.Max.Y)) + 10
		alert.Position = UDim2.new(0.5, 0, 0, topY)
		fHeader.Position = UDim2.new(1, -34, 0, topY + 6)
		local tl = vf:FindFirstChild("TopLeft") :: Frame?
		local tr = vf:FindFirstChild("TopRight") :: Frame?
		if tl then tl.Position = UDim2.new(0, 22, 0, topY) end
		if tr then tr.Position = UDim2.new(1, -22, 0, topY) end
	end
	syncTopSafeOffset()
	GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(syncTopSafeOffset)

	-- ===== Spectator bar (bottom-center, flat facility terminal, no decorative icon tile) =====
	local sb = Instance.new("Frame")
	sb.Name = "SpectateBar"
	sb.AnchorPoint = Vector2.new(0.5, 1)
	sb.Position = UDim2.new(0.5, 0, 1, -20)
	sb.Size = UDim2.fromOffset(476, 0)
	sb.AutomaticSize = Enum.AutomaticSize.Y
	sb.ZIndex = 5
	sb.Parent = sg
	UiTheme.ApplyPanel(sb, {
		cornerRadius = 2,
		strokeColor = P.Stroke,
		strokeThickness = 1,
		transparency = 0.12,
	})
	local sbcon = Instance.new("UISizeConstraint")
	sbcon.MinSize = Vector2.new(360, 108)
	sbcon.MaxSize = Vector2.new(500, 160)
	sbcon.Parent = sb
	specBar = sb

	local sbContent = mkContentHost(sb, 6, 12, 12, 12, 12, 10)

	local top = Instance.new("Frame")
	top.Name = "TargetRow"
	top.BackgroundTransparency = 1
	top.Size = UDim2.new(1, 0, 0, 48)
	top.LayoutOrder = 1
	top.Parent = sbContent

	local prevBtn = mkButton(top, "Btn_Prev", "<", nil, UDim2.fromOffset(46, 46), 1, { variant = "secondary" })
	prevBtn.AnchorPoint = Vector2.new(0, 0.5)
	prevBtn.Position = UDim2.fromScale(0, 0.5)
	prevBtn.FontFace = UiTheme.FontFaces.Mono
	prevBtn.TextSize = 16

	local nextBtn = mkButton(top, "Btn_Next", ">", nil, UDim2.fromOffset(46, 46), 3, { variant = "secondary" })
	nextBtn.AnchorPoint = Vector2.new(1, 0.5)
	nextBtn.Position = UDim2.fromScale(1, 0.5)
	nextBtn.FontFace = UiTheme.FontFaces.Mono
	nextBtn.TextSize = 16

	-- Recessed mono camera readout (no decorative eye tile)
	local mid = Instance.new("Frame")
	mid.Name = "Mid"
	mid.BackgroundColor3 = P.Bg
	mid.BackgroundTransparency = 0.12
	mid.BorderSizePixel = 0
	mid.AnchorPoint = Vector2.new(0.5, 0.5)
	mid.Position = UDim2.fromScale(0.5, 0.5)
	mid.Size = UDim2.new(1, -108, 0, 46)
	mid.Parent = top
	local midCorner = Instance.new("UICorner")
	midCorner.CornerRadius = UDim.new(0, 2)
	midCorner.Parent = mid
	local midStroke = Instance.new("UIStroke")
	midStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	midStroke.Color = P.Stroke
	midStroke.Thickness = 1
	midStroke.Parent = mid

	local kick = Instance.new("TextLabel")
	kick.Name = "Kicker"
	kick.BackgroundTransparency = 1
	kick.Position = UDim2.fromOffset(12, 5)
	kick.Size = UDim2.new(1, -24, 0, 14)
	kick.FontFace = UiTheme.FontFaces.Mono
	kick.TextSize = 11
	kick.TextColor3 = P.Signal
	kick.TextXAlignment = Enum.TextXAlignment.Left
	kick.TextYAlignment = Enum.TextYAlignment.Center
	kick.Text = "CAM FEED"
	kick.Parent = mid
	specKicker = kick

	local nm = Instance.new("TextLabel")
	nm.Name = "TargetName"
	nm.BackgroundTransparency = 1
	nm.Position = UDim2.fromOffset(12, 20)
	nm.Size = UDim2.new(1, -24, 0, 22)
	nm.FontFace = UiTheme.FontFaces.Mono
	nm.TextSize = 15
	nm.TextColor3 = P.Bone
	nm.TextXAlignment = Enum.TextXAlignment.Left
	nm.TextYAlignment = Enum.TextYAlignment.Center
	nm.TextTruncate = Enum.TextTruncate.AtEnd
	nm.Text = ""
	nm.Parent = mid
	local nmCon = Instance.new("UITextSizeConstraint")
	nmCon.MinTextSize = 12
	nmCon.MaxTextSize = 16
	nmCon.Parent = nm
	specName = nm

	local sbDiv = Instance.new("Frame")
	sbDiv.Name = "Divider"
	sbDiv.Size = UDim2.new(1, 0, 0, 1)
	sbDiv.BackgroundColor3 = P.Stroke
	sbDiv.BackgroundTransparency = 0
	sbDiv.BorderSizePixel = 0
	sbDiv.LayoutOrder = 2
	sbDiv.Parent = sbContent

	-- Action row: all buttons 44px tall (>= 44px touch target)
	local bottom = Instance.new("Frame")
	bottom.Name = "ActionRow"
	bottom.BackgroundTransparency = 1
	bottom.Size = UDim2.new(1, 0, 0, 44)
	bottom.LayoutOrder = 3
	bottom.Parent = sbContent
	local blist = Instance.new("UIListLayout")
	blist.FillDirection = Enum.FillDirection.Horizontal
	blist.HorizontalAlignment = Enum.HorizontalAlignment.Center
	blist.SortOrder = Enum.SortOrder.LayoutOrder
	blist.Padding = UDim.new(0, 8)
	blist.Parent = bottom
	miniReviveBtn = mkButton(bottom, "Btn_MiniRevive", "REVIVE", nil, UDim2.new(0, 144, 1, 0), 1, { variant = "primary" })
	hauntBtn = mkButton(bottom, "Btn_Haunt", "HAUNT", nil, UDim2.new(0, 130, 1, 0), 2, { variant = "secondary" })
	local specExit = mkButton(bottom, "Btn_SpecExit", "EXIT TO LOBBY", nil, UDim2.new(0, 156, 1, 0), 3, { variant = "danger" })
	for _, b in ipairs({ miniReviveBtn :: TextButton, hauntBtn :: TextButton, specExit }) do
		b.TextSize = 14
	end

	UiTheme.ApplySelectionStyle(sg)
	sg.Parent = pg
	gui = sg

	-- ===== wiring =====
	local function onRevive()
		if not reviveAvailable() then return end
		if reviveCredits() < 1 and revivePriceState ~= "ok" then return end
		AudioController.PlayUiClick(1.05)
		MenuActionRemote:FireServer("UseRevive")
	end
	local function onExit()
		AudioController.PlayUiClick(0.95)
		MenuActionRemote:FireServer("ReturnToLobby")
	end
	local rb = reviveBtn :: TextButton
	local mrb = miniReviveBtn :: TextButton
	rb.Activated:Connect(onRevive)
	mrb.Activated:Connect(onRevive)
	exitBtn.Activated:Connect(onExit)
	specExit.Activated:Connect(onExit)
	local spb = spectateBtn :: TextButton
	spb.Activated:Connect(function()
		if isSolo() or #getAliveSquadmates() == 0 then return end
		AudioController.PlayUiClick(1.0)
		SpectateController.EnterSpectate()
	end)
	prevBtn.Activated:Connect(function()
		AudioController.PlayUiClick(0.95)
		SpectateController.Cycle(-1)
	end)
	nextBtn.Activated:Connect(function()
		AudioController.PlayUiClick(1.05)
		SpectateController.Cycle(1)
	end)
	local hb = hauntBtn :: TextButton
	hb.Activated:Connect(function()
		AudioController.PlayUiClick(1.0)
		StoreController.Open("PHANTOM")
	end)
end

-- ===================== camera =====================

local function sendTarget(p: Player?)
	local id = if p then p.UserId else 0
	if id == lastSentTargetId then return end
	lastSentTargetId = id
	MenuActionRemote:FireServer("SpectateTarget", id)
end

local function setThirdPersonZoom(on: boolean)
	if on then
		if not savedZoom then
			savedZoom = { min = localPlayer.CameraMinZoomDistance, max = localPlayer.CameraMaxZoomDistance }
		end
		localPlayer.CameraMaxZoomDistance = Config.SpectateZoomMax
		localPlayer.CameraMinZoomDistance = Config.SpectateZoomMin
	elseif savedZoom then
		localPlayer.CameraMinZoomDistance = savedZoom.min
		localPlayer.CameraMaxZoomDistance = savedZoom.max
		savedZoom = nil
	end
end

local function stopOrbit()
	if orbitBound then
		RunService:UnbindFromRenderStep("RZ_SpectateOrbit")
		orbitBound = false
	end
end

-- Fallback view (choice screen / nobody left to watch): slow orbit around where this player fell
local function startOrbit()
	if orbitBound then return end
	local dp = localPlayer:GetAttribute("DeathPos")
	if typeof(dp) ~= "Vector3" then return end
	orbitBound = true
	RunService:BindToRenderStep("RZ_SpectateOrbit", Enum.RenderPriority.Camera.Value + 1, function(dt: number)
		local cam = workspace.CurrentCamera
		local pos = localPlayer:GetAttribute("DeathPos")
		if not cam or typeof(pos) ~= "Vector3" then return end
		orbitAngle += dt * 0.12
		cam.CameraType = Enum.CameraType.Scriptable
		local eye = pos + Vector3.new(math.cos(orbitAngle) * 9, 6.5, math.sin(orbitAngle) * 9)
		cam.CFrame = CFrame.lookAt(eye, pos + Vector3.new(0, 1.5, 0))
	end)
end

local function watch(p: Player?)
	currentTarget = p
	sendTarget(p)
	local cam = workspace.CurrentCamera
	if not p then
		startOrbit()
		return
	end
	stopOrbit()
	local char = p.Character
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	if cam and hum then
		cam.CameraType = Enum.CameraType.Custom
		cam.CameraSubject = hum
	end
end

local function restoreOwnCamera()
	stopOrbit()
	setThirdPersonZoom(false)
	local cam = workspace.CurrentCamera
	local char = localPlayer.Character
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	if cam then
		cam.CameraType = Enum.CameraType.Custom
		if hum then cam.CameraSubject = hum end
	end
	currentTarget = nil
	lastSentTargetId = nil
end

-- ===================== state =====================

local function applyVisibility()
	if not gui then return end
	local active = (mode ~= "None")
	gui.Enabled = active
	if dim then dim.Visible = (mode == "Choice") end
	if analogOverlay then analogOverlay.Visible = active end
	if viewfinderFrame then viewfinderFrame.Visible = active end
	if feedHeader then feedHeader.Visible = active end
	if downPanel then downPanel.Visible = (mode == "Choice") end
	if specBar then specBar.Visible = (mode == "Spectate") end
	if noTeammatesBanner and mode ~= "Spectate" then
		noTeammatesBanner.Visible = false
	end

	if active then
		if startRecFn then startRecFn() end
	else
		if stopRecFn then stopRecFn() end
	end
end

function SpectateController.EnterSpectate()
	if mode == "None" then return end
	mode = "Spectate"
	setThirdPersonZoom(true)
	local alive = getAliveSquadmates()
	local keep = currentTarget
	if not (keep and table.find(alive, keep)) then
		keep = alive[1]
	end
	watch(keep)
	applyVisibility()
	if specBar then
		UiTheme.PlayGlitch(specBar, 0.22)
	end
end

function SpectateController.Cycle(delta: number)
	if mode ~= "Spectate" then return end
	local alive = getAliveSquadmates()
	if #alive == 0 then
		watch(nil)
		return
	end
	local idx = if currentTarget then table.find(alive, currentTarget) else nil
	local nextIdx = (((idx or 1) - 1 + delta) % #alive) + 1
	watch(alive[nextIdx])
	if specBar then
		UiTheme.PlayGlitch(specBar, 0.18)
	end
end

local function refresh()
	local downed = isDowned()
	if not downed then
		if mode ~= "None" then
			mode = "None"
			restoreOwnCamera()
			applyVisibility()
		end
		return
	end
	if mode == "None" then
		mode = "Choice"
		lastSentTargetId = nil
		watch(nil)
		applyVisibility()
		if downPanel then
			UiTheme.PlayGlitch(downPanel, 0.28)
		end
	end

	local alive = getAliveSquadmates()
	local secs = reviveSecondsLeft()
	local canRevive = reviveAvailable()
	local credits = reviveCredits()
	if canRevive and credits < 1 then
		loadRevivePrice()
	end

	-- Revive card + mini button
	local reviveLabel: string
	if credits >= 1 then
		reviveLabel = string.format("USE SECOND WIND (%d)", credits)
	elseif revivePriceState == "ok" and revivePriceText then
		reviveLabel = "REVIVE  " .. revivePriceText
	elseif revivePriceState == "fail" then
		reviveLabel = "PRICE UNAVAILABLE"
	else
		reviveLabel = "LOADING PRICE..."
	end
	local buyable = canRevive and (credits >= 1 or revivePriceState == "ok")
	if reviveCard then reviveCard.Visible = canRevive end
	if reviveBtn then
		reviveBtn.Text = reviveLabel
		setButtonEnabled(reviveBtn, buyable)
	end
	if reviveTimer then
		reviveTimer.Text = string.format("Offer ends in %ds", math.ceil(secs))
		reviveTimer.TextColor3 = if secs <= 5 then P.DangerText else P.Muted
	end
	if reviveBarFill then
		reviveBarFill.Size = UDim2.fromScale(math.clamp(secs / Config.ReviveOfferDuration, 0, 1), 1)
		reviveBarFill.BackgroundColor3 = if secs <= 5 then P.Danger else P.Signal
	end
	if miniReviveBtn then
		miniReviveBtn.Visible = canRevive
		miniReviveBtn.Text = if credits >= 1 then "REVIVE (OWNED)" else string.format("REVIVE %ds", math.ceil(secs))
		setButtonEnabled(miniReviveBtn, buyable)
	end
	if reviveNote then
		local used = tonumber(localPlayer:GetAttribute("RevivesUsed")) or 0
		if canRevive then
			reviveNote.Text = ""
			reviveNote.Visible = false
		else
			reviveNote.Visible = true
			reviveNote.Text = if used >= Config.RevivesPerPlayerPerMatch
				then "Second Wind already used this match."
				else "Revive offer expired."
		end
	end

	-- Spectate only makes sense in co-op with someone still standing
	local canSpectate = (not isSolo()) and #alive > 0
	if spectateBtn then
		spectateBtn.Visible = canSpectate
	end
	if hauntBtn then
		local tok = tonumber(localPlayer:GetAttribute("PhantomTokens")) or 0
		hauntBtn.Text = string.format("HAUNT (%d)", tok)
	end

	if mode == "Choice" then
		if feedCamLabel then
			feedCamLabel.Text = "CAM: SIGNAL LOST"
			feedCamLabel.TextColor3 = P.DangerText
		end
	elseif mode == "Spectate" then
		if #alive == 0 then
			if currentTarget ~= nil or not orbitBound then
				watch(nil)
			end
		elseif not (currentTarget and table.find(alive, currentTarget)) then
			watch(alive[1])
		else
			-- Respawned characters get a new Humanoid: keep the camera on it
			local cam = workspace.CurrentCamera
			local char = (currentTarget :: Player).Character
			local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
			if cam and hum and cam.CameraSubject ~= hum then
				cam.CameraSubject = hum
			end
		end
		local idx = if currentTarget then table.find(alive, currentTarget) else nil
		local noneLeft = (#alive == 0)
		if noTeammatesBanner then
			noTeammatesBanner.Visible = noneLeft
		end
		if feedCamLabel then
			if currentTarget then
				feedCamLabel.Text = "CAM: " .. (currentTarget :: Player).DisplayName
				feedCamLabel.TextColor3 = P.Bone
			else
				feedCamLabel.Text = "CAM: NO SIGNAL"
				feedCamLabel.TextColor3 = P.DangerText
			end
		end
		if specKicker then
			if idx then
				specKicker.Text = if #alive > 1 then string.format("CAM FEED  %d / %d", idx, #alive) else "CAM FEED"
				specKicker.TextColor3 = P.Signal
			else
				specKicker.Text = "NO SQUADMATES LEFT"
				specKicker.TextColor3 = P.DangerText
			end
		end
		if specName then
			specName.Text = if currentTarget then ("CAM: " .. (currentTarget :: Player).DisplayName) else "Signal lost"
			specName.TextColor3 = if currentTarget then P.Bone else P.Muted
		end
	end
end

function SpectateController.IsActive(): boolean
	return mode ~= "None"
end

function SpectateController.Init()
	buildGui()
	applyVisibility()

	UserInputService.InputBegan:Connect(function(input: InputObject, gp: boolean)
		if gp or mode ~= "Spectate" then return end
		local k = input.KeyCode
		if k == Enum.KeyCode.Q or k == Enum.KeyCode.Left or k == Enum.KeyCode.ButtonL1 then
			AudioController.PlayUiClick(0.95)
			SpectateController.Cycle(-1)
		elseif k == Enum.KeyCode.E or k == Enum.KeyCode.Right or k == Enum.KeyCode.ButtonR1 then
			AudioController.PlayUiClick(1.05)
			SpectateController.Cycle(1)
		end
	end)

	for _, attr in ipairs({ "Alive", "Spectating", "InMatch", "ReviveOfferEndsAt", "ReviveCredits", "RevivesUsed" }) do
		localPlayer:GetAttributeChangedSignal(attr):Connect(refresh)
	end
	Shared:GetAttributeChangedSignal("MatchState"):Connect(refresh)

	-- Timer text, target validity and price retries
	local acc = 0
	RunService.Heartbeat:Connect(function(dt: number)
		acc += dt
		if acc < 0.25 then return end
		acc = 0
		if revivePriceState == "fail" and mode == "None" then
			revivePriceState = "idle"
		end
		refresh()
	end)
end

return SpectateController
