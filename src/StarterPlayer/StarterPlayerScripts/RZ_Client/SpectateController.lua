--!strict
-- StarterPlayerScripts.RZ_Client.SpectateController
-- Downed-player flow once a player loses their LAST life:
--   * "SIGNAL LOST" panel: Second Wind revive offer (developer product, live price), SPECTATE (co-op only), EXIT TO LOBBY.
--   * Third-person spectator camera on living squadmates, cycle with Q/E, Left/Right, L1/R1 or the on-screen arrows.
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
local specEyeBadge: Frame? = nil
local noTeammatesBanner: Frame? = nil
local viewfinderFrame: Frame? = nil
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
	l.LayoutOrder = order
	l.Parent = parent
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
		variant = if opts then opts.variant else nil,
		fontFace = UiTheme.FontFaces.Button,
		fillMix = if opts and opts.fillMix ~= nil then opts.fillMix else 0.18,
		textColor = if opts then opts.textColor else nil,
		strokeThickness = if opts and opts.strokeThickness ~= nil then opts.strokeThickness else 1,
		strokeColor = if opts then opts.strokeColor else nil,
		cornerRadius = if opts and opts.cornerRadius ~= nil then opts.cornerRadius else 6,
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
	b.AutoButtonColor = false
	b.TextTransparency = if enabled then 0 else 0.55
	local baseTrans = tonumber(b:GetAttribute("RZ_BaseTrans")) or 0
	b.BackgroundTransparency = if enabled then baseTrans else 0.45
	local stroke = b:FindFirstChild("RZ_ThemeStroke")
	if stroke and stroke:IsA("UIStroke") then
		stroke.Transparency = if enabled then 0.2 else 0.65
	end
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
	d.BackgroundColor3 = Color3.new(0, 0, 0)
	d.BackgroundTransparency = 0.48
	d.BorderSizePixel = 0
	d.ZIndex = 1
	d.Parent = sg
	UiTheme.AttachVignette(d, "RZ_DownVignette", 0.35, 1)
	dim = d

	-- ===== Choice panel (464 x 377 active / 464 x 237 expired at 1280x720) =====
	local panel = Instance.new("Frame")
	panel.Name = "DownPanel"
	panel.AnchorPoint = Vector2.new(0.5, 0.5)
	panel.Position = UDim2.fromScale(0.5, 0.5)
	panel.Size = UDim2.fromOffset(464, 0)
	panel.AutomaticSize = Enum.AutomaticSize.Y
	panel.ZIndex = 2
	panel.Parent = sg
	UiTheme.ApplyPanel(panel, {
		accentTop = P.Crimson,
		cornerRadius = 10,
		strokeColor = P.Crimson,
		strokeThickness = 1.2,
		strokeTransparency = 0.35,
		transparency = 0.05,
	})
	local pcon = Instance.new("UISizeConstraint")
	pcon.MinSize = Vector2.new(400, 180)
	pcon.MaxSize = Vector2.new(480, 520)
	pcon.Parent = panel
	downPanel = panel

	-- Inner Content keeps UIListLayout/UIPadding isolated from ApplyPanel's decorative layers
	local panelContent = mkContentHost(panel, 3, 24, 20, 24, 24, 12)

	-- Header block (78px)
	local header = Instance.new("Frame")
	header.Name = "Header"
	header.BackgroundTransparency = 1
	header.Size = UDim2.new(1, 0, 0, 78)
	header.LayoutOrder = 1
	header.Parent = panelContent

	local kicker = mkLabel(header, "Kicker", "0.0 Hz // SIGNAL TERMINATED", UiTheme.FontFaces.Mono, 13, P.Crimson, 1, 16)
	kicker.Position = UDim2.fromOffset(0, 0)

	local titleLbl = mkLabel(header, "Title", "SIGNAL LOST", UiTheme.FontFaces.Title, 34, P.Bone, 2, 38)
	titleLbl.Position = UDim2.fromOffset(0, 18)

	local subLbl = mkLabel(header, "Sub", "You are out of lives.", UiTheme.FontFaces.Body, 15, P.Muted, 3, 20)
	subLbl.Position = UDim2.fromOffset(0, 58)

	-- Thin crimson divider
	local divider = Instance.new("Frame")
	divider.Name = "Divider"
	divider.Size = UDim2.new(1, 0, 0, 1)
	divider.BackgroundColor3 = P.Crimson
	divider.BackgroundTransparency = 0.55
	divider.BorderSizePixel = 0
	divider.LayoutOrder = 2
	divider.Parent = panelContent

	-- Revive card (416 x 174 at 1280x720)
	local card = Instance.new("Frame")
	card.Name = "ReviveCard"
	card.Size = UDim2.fromScale(1, 0)
	card.AutomaticSize = Enum.AutomaticSize.Y
	card.LayoutOrder = 3
	card.ZIndex = 4
	card.Parent = panelContent
	UiTheme.ApplyPanel(card, {
		bg = UiTheme.DarkTint(P.Amber, 0.14),
		cornerRadius = 8,
		strokeColor = P.Amber,
		strokeThickness = 1,
		strokeTransparency = 0.35,
		transparency = 0.08,
	})
	local ccon = Instance.new("UISizeConstraint")
	ccon.MinSize = Vector2.new(0, 150)
	ccon.MaxSize = Vector2.new(500, 240)
	ccon.Parent = card
	local cardAccent = Instance.new("Frame")
	cardAccent.Name = "CardAccent"
	cardAccent.AnchorPoint = Vector2.new(0, 0.5)
	cardAccent.Position = UDim2.new(0, 5, 0.5, 0)
	cardAccent.Size = UDim2.new(0, 3, 1, -14)
	cardAccent.BackgroundColor3 = P.Amber
	cardAccent.BorderSizePixel = 0
	cardAccent.ZIndex = 6
	cardAccent.Parent = card
	local cardAccentCorner = Instance.new("UICorner")
	cardAccentCorner.CornerRadius = UDim.new(0, 2)
	cardAccentCorner.Parent = cardAccent
	reviveCard = card

	local cardContent = mkContentHost(card, 5, 14, 14, 20, 16, 8)
	mkLabel(cardContent, "Head", "SECOND WIND", UiTheme.FontFaces.HeaderHeavy, 20, P.Amber, 1, 24)
	mkLabel(cardContent, "Desc", "Get back in with 1 life. Once per match.", UiTheme.FontFaces.Body, 14, P.Bone, 2, 18)
	local revBtn = mkButton(cardContent, "Btn_Revive", "REVIVE", P.Amber, UDim2.new(1, 0, 0, 48), 3, {
		fillMix = 0.30,
		strokeColor = P.Amber,
		strokeThickness = 1.2,
		textColor = P.Bone,
	})
	revBtn.TextSize = 16
	reviveBtn = revBtn

	local timerWrap = Instance.new("Frame")
	timerWrap.Name = "TimerWrap"
	timerWrap.BackgroundTransparency = 1
	timerWrap.Size = UDim2.new(1, 0, 0, 28)
	timerWrap.LayoutOrder = 4
	timerWrap.Parent = cardContent

	local bar = Instance.new("Frame")
	bar.Name = "TimerBar"
	bar.Position = UDim2.fromOffset(0, 2)
	bar.Size = UDim2.new(1, 0, 0, 8)
	bar.BackgroundColor3 = P.Bg
	bar.BorderSizePixel = 0
	bar.ClipsDescendants = true
	bar.Parent = timerWrap
	local barCorner = Instance.new("UICorner")
	barCorner.CornerRadius = UDim.new(0, 4)
	barCorner.Parent = bar
	local barStroke = Instance.new("UIStroke")
	barStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	barStroke.Color = P.Stroke
	barStroke.Thickness = 1
	barStroke.Parent = bar
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = P.Amber
	fill.BorderSizePixel = 0
	fill.Parent = bar
	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(0, 4)
	fillCorner.Parent = fill
	reviveBarFill = fill

	local tLbl = mkLabel(timerWrap, "Timer", "", UiTheme.FontFaces.Mono, 12, P.Muted, 2, 16)
	tLbl.Position = UDim2.fromOffset(0, 13)
	reviveTimer = tLbl

	-- Status readout shown when ReviveCard is hidden (expired / already used)
	local noteLbl = mkLabel(panelContent, "Note", "", UiTheme.FontFaces.Body, 14, P.Muted, 4, 34)
	noteLbl.BackgroundColor3 = P.Bg
	noteLbl.BackgroundTransparency = 0.2
	noteLbl.Visible = false
	local noteCorner = Instance.new("UICorner")
	noteCorner.CornerRadius = UDim.new(0, 6)
	noteCorner.Parent = noteLbl
	local noteStroke = Instance.new("UIStroke")
	noteStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	noteStroke.Color = P.Stroke
	noteStroke.Thickness = 1
	noteStroke.Parent = noteLbl
	reviveNote = noteLbl

	-- Spectate / Exit row (46px tall buttons, >= 44px tap target at base scale)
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

	-- ===== Viewfinder Corner Brackets (visible during Spectate mode, per Spectate render) =====
	local vf = Instance.new("Frame")
	vf.Name = "Viewfinder"
	vf.Size = UDim2.fromScale(1, 1)
	vf.BackgroundTransparency = 1
	vf.Active = false
	vf.Interactable = false
	vf.Visible = false
	vf.ZIndex = 1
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
		h.Size = UDim2.fromOffset(22, 2)
		h.BackgroundColor3 = P.Stroke
		h.BackgroundTransparency = 0.25
		h.BorderSizePixel = 0
		h.Parent = corner

		local v = Instance.new("Frame")
		v.AnchorPoint = vAnchor
		v.Position = vPos
		v.Size = UDim2.fromOffset(2, 22)
		v.BackgroundColor3 = P.Stroke
		v.BackgroundTransparency = 0.25
		v.BorderSizePixel = 0
		v.Parent = corner
	end

	makeBracket("TopLeft", Vector2.new(0, 0), UDim2.new(0, 22, 0, 56), Vector2.new(0, 0), UDim2.fromScale(0, 0), Vector2.new(0, 0), UDim2.fromScale(0, 0))
	makeBracket("TopRight", Vector2.new(1, 0), UDim2.new(1, -22, 0, 56), Vector2.new(1, 0), UDim2.fromScale(1, 0), Vector2.new(1, 0), UDim2.fromScale(1, 0))
	makeBracket("BottomLeft", Vector2.new(0, 1), UDim2.new(0, 22, 1, -22), Vector2.new(0, 1), UDim2.fromScale(0, 1), Vector2.new(0, 1), UDim2.fromScale(0, 1))
	makeBracket("BottomRight", Vector2.new(1, 1), UDim2.new(1, -22, 1, -22), Vector2.new(1, 1), UDim2.fromScale(1, 1), Vector2.new(1, 1), UDim2.fromScale(1, 1))

	-- ===== Top-center crimson alert banner: "NO ALIVE TEAMMATES REMAINING" =====
	local alert = Instance.new("Frame")
	alert.Name = "NoTeammatesBanner"
	alert.AnchorPoint = Vector2.new(0.5, 0)
	alert.Position = UDim2.new(0.5, 0, 0, 58)
	alert.Size = UDim2.fromOffset(480, 44)
	alert.BackgroundColor3 = Color3.fromRGB(38, 13, 18)
	alert.BackgroundTransparency = 0.08
	alert.BorderSizePixel = 0
	alert.Active = false
	alert.Interactable = false
	alert.Visible = false
	alert.ZIndex = 3
	alert.Parent = sg
	noTeammatesBanner = alert

	local alertCorner = Instance.new("UICorner")
	alertCorner.CornerRadius = UDim.new(0, 6)
	alertCorner.Parent = alert

	local alertStroke = Instance.new("UIStroke")
	alertStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	alertStroke.Color = P.Crimson
	alertStroke.Thickness = 1.5
	alertStroke.Parent = alert

	local alertGrad = Instance.new("UIGradient")
	alertGrad.Rotation = 0
	alertGrad.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(28, 12, 16)),
		ColorSequenceKeypoint.new(0.5, Color3.fromRGB(58, 18, 24)),
		ColorSequenceKeypoint.new(1, Color3.fromRGB(28, 12, 16)),
	})
	alertGrad.Parent = alert

	local alertCon = Instance.new("UISizeConstraint")
	alertCon.MinSize = Vector2.new(280, 38)
	alertCon.MaxSize = Vector2.new(520, 48)
	alertCon.Parent = alert

	local alertLbl = Instance.new("TextLabel")
	alertLbl.Name = "Label"
	alertLbl.Size = UDim2.fromScale(1, 1)
	alertLbl.BackgroundTransparency = 1
	alertLbl.Text = "NO ALIVE TEAMMATES REMAINING"
	alertLbl.FontFace = UiTheme.FontFaces.HeaderHeavy
	alertLbl.TextSize = 15
	alertLbl.TextColor3 = P.Bone
	alertLbl.TextXAlignment = Enum.TextXAlignment.Center
	alertLbl.TextYAlignment = Enum.TextYAlignment.Center
	alertLbl.ZIndex = 4
	alertLbl.Parent = alert

	local alertTxtCon = Instance.new("UITextSizeConstraint")
	alertTxtCon.MinTextSize = 12
	alertTxtCon.MaxTextSize = 16
	alertTxtCon.Parent = alertLbl

	local function syncTopSafeOffset()
		local topInset = GuiService.TopbarInset
		local topY = math.max(52, math.ceil(topInset.Max.Y)) + 10
		alert.Position = UDim2.new(0.5, 0, 0, topY)
		local tl = vf:FindFirstChild("TopLeft") :: Frame?
		local tr = vf:FindFirstChild("TopRight") :: Frame?
		if tl then tl.Position = UDim2.new(0, 22, 0, topY) end
		if tr then tr.Position = UDim2.new(1, -22, 0, topY) end
	end
	syncTopSafeOffset()
	GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(syncTopSafeOffset)

	-- ===== Spectator bar (bottom-center; Refined RZ panel matching Spectate render) =====
	local sb = Instance.new("Frame")
	sb.Name = "SpectateBar"
	sb.AnchorPoint = Vector2.new(0.5, 1)
	sb.Position = UDim2.new(0.5, 0, 1, -22)
	sb.Size = UDim2.fromOffset(492, 0)
	sb.AutomaticSize = Enum.AutomaticSize.Y
	sb.ZIndex = 2
	sb.Parent = sg
	UiTheme.ApplyPanel(sb, {
		accentTop = true,
		cornerRadius = 10,
		strokeColor = P.Stroke,
		strokeThickness = 1,
		transparency = 0.06,
	})
	local sbcon = Instance.new("UISizeConstraint")
	sbcon.MinSize = Vector2.new(410, 112)
	sbcon.MaxSize = Vector2.new(520, 168)
	sbcon.Parent = sb
	specBar = sb

	local sbContent = mkContentHost(sb, 3, 14, 12, 14, 14, 10)

	local top = Instance.new("Frame")
	top.Name = "TargetRow"
	top.BackgroundTransparency = 1
	top.Size = UDim2.new(1, 0, 0, 52)
	top.LayoutOrder = 1
	top.Parent = sbContent

	local prevBtn = mkButton(top, "Btn_Prev", "\u{25C0}", nil, UDim2.fromOffset(46, 46), 1, { variant = "secondary" })
	prevBtn.AnchorPoint = Vector2.new(0, 0.5)
	prevBtn.Position = UDim2.fromScale(0, 0.5)
	prevBtn.TextSize = 15

	local nextBtn = mkButton(top, "Btn_Next", "\u{25B6}", nil, UDim2.fromOffset(46, 46), 3, { variant = "secondary" })
	nextBtn.AnchorPoint = Vector2.new(1, 0.5)
	nextBtn.Position = UDim2.fromScale(1, 0.5)
	nextBtn.TextSize = 15

	-- Recessed center target card with eye icon + "SPECTATING" + player name
	local mid = Instance.new("Frame")
	mid.Name = "Mid"
	mid.BackgroundColor3 = P.Bg
	mid.BackgroundTransparency = 0.14
	mid.BorderSizePixel = 0
	mid.AnchorPoint = Vector2.new(0.5, 0.5)
	mid.Position = UDim2.fromScale(0.5, 0.5)
	mid.Size = UDim2.new(1, -112, 0, 50)
	mid.Parent = top
	local midCorner = Instance.new("UICorner")
	midCorner.CornerRadius = UDim.new(0, 6)
	midCorner.Parent = mid
	local midStroke = Instance.new("UIStroke")
	midStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	midStroke.Color = P.Stroke
	midStroke.Thickness = 1
	midStroke.Parent = mid

	local eyeBadge = Instance.new("Frame")
	eyeBadge.Name = "EyeBadge"
	eyeBadge.AnchorPoint = Vector2.new(0, 0.5)
	eyeBadge.Position = UDim2.new(0, 7, 0.5, 0)
	eyeBadge.Size = UDim2.fromOffset(36, 36)
	eyeBadge.BackgroundColor3 = Color3.fromRGB(18, 44, 52)
	eyeBadge.BorderSizePixel = 0
	eyeBadge.Parent = mid
	local eyeCorner = Instance.new("UICorner")
	eyeCorner.CornerRadius = UDim.new(0, 5)
	eyeCorner.Parent = eyeBadge
	local eyeStroke = Instance.new("UIStroke")
	eyeStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	eyeStroke.Color = P.Teal
	eyeStroke.Thickness = 1
	eyeStroke.Transparency = 0.25
	eyeStroke.Parent = eyeBadge
	specEyeBadge = eyeBadge

	local eyeIcon = Instance.new("ImageLabel")
	eyeIcon.Name = "EyeIcon"
	eyeIcon.AnchorPoint = Vector2.new(0.5, 0.5)
	eyeIcon.Position = UDim2.fromScale(0.5, 0.5)
	eyeIcon.Size = UDim2.fromOffset(24, 24)
	eyeIcon.BackgroundTransparency = 1
	eyeIcon.Image = UiTheme.Icons.spectate
	eyeIcon.ScaleType = Enum.ScaleType.Fit
	eyeIcon.Active = false
	eyeIcon.Interactable = false
	eyeIcon.Parent = eyeBadge

	local kick = Instance.new("TextLabel")
	kick.Name = "Kicker"
	kick.BackgroundTransparency = 1
	kick.Position = UDim2.fromOffset(52, 6)
	kick.Size = UDim2.new(1, -60, 0, 15)
	kick.FontFace = UiTheme.FontFaces.HeaderHeavy
	kick.TextSize = 11
	kick.TextColor3 = P.Teal
	kick.TextXAlignment = Enum.TextXAlignment.Left
	kick.TextYAlignment = Enum.TextYAlignment.Center
	kick.Text = "SPECTATING"
	kick.Parent = mid
	specKicker = kick

	local nm = Instance.new("TextLabel")
	nm.Name = "TargetName"
	nm.BackgroundTransparency = 1
	nm.Position = UDim2.fromOffset(52, 22)
	nm.Size = UDim2.new(1, -60, 0, 22)
	nm.FontFace = UiTheme.FontFaces.Mono
	nm.TextSize = 17
	nm.TextColor3 = P.Bone
	nm.TextXAlignment = Enum.TextXAlignment.Left
	nm.TextYAlignment = Enum.TextYAlignment.Center
	nm.TextTruncate = Enum.TextTruncate.AtEnd
	nm.Text = ""
	nm.Parent = mid
	specName = nm

	local sbDiv = Instance.new("Frame")
	sbDiv.Name = "Divider"
	sbDiv.Size = UDim2.new(1, 0, 0, 1)
	sbDiv.BackgroundColor3 = P.Stroke
	sbDiv.BackgroundTransparency = 0.45
	sbDiv.BorderSizePixel = 0
	sbDiv.LayoutOrder = 2
	sbDiv.Parent = sbContent

	-- Action row: all buttons 44px tall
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
	miniReviveBtn = mkButton(bottom, "Btn_MiniRevive", "REVIVE", P.Amber, UDim2.new(0, 148, 1, 0), 1, { fillMix = 0.28, strokeColor = P.Amber })
	hauntBtn = mkButton(bottom, "Btn_Haunt", "HAUNT", P.Violet, UDim2.new(0, 134, 1, 0), 2, { fillMix = 0.24, strokeColor = P.Violet })
	local specExit = mkButton(bottom, "Btn_SpecExit", "EXIT TO LOBBY", nil, UDim2.new(0, 162, 1, 0), 3, { variant = "danger" })
	for _, b in ipairs({ miniReviveBtn :: TextButton, hauntBtn :: TextButton, specExit }) do
		b.TextSize = 14
	end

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
	gui.Enabled = (mode ~= "None")
	if dim then dim.Visible = (mode == "Choice") end
	if downPanel then downPanel.Visible = (mode == "Choice") end
	if specBar then specBar.Visible = (mode == "Spectate") end
	if viewfinderFrame then viewfinderFrame.Visible = (mode == "Spectate") end
	if noTeammatesBanner and mode ~= "Spectate" then
		noTeammatesBanner.Visible = false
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
	end
	if reviveBarFill then
		reviveBarFill.Size = UDim2.fromScale(math.clamp(secs / Config.ReviveOfferDuration, 0, 1), 1)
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

	if mode == "Spectate" then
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
		if specEyeBadge then
			local st = specEyeBadge:FindFirstChildOfClass("UIStroke")
			if noneLeft then
				specEyeBadge.BackgroundColor3 = Color3.fromRGB(48, 16, 22)
				if st then st.Color = P.Crimson end
			else
				specEyeBadge.BackgroundColor3 = Color3.fromRGB(18, 44, 52)
				if st then st.Color = P.Teal end
			end
		end
		if specKicker then
			if idx then
				specKicker.Text = if #alive > 1 then string.format("SPECTATING  %d / %d", idx, #alive) else "SPECTATING"
				specKicker.TextColor3 = P.Teal
			else
				specKicker.Text = "NO SQUADMATES LEFT"
				specKicker.TextColor3 = P.Crimson
			end
		end
		if specName then
			specName.Text = if currentTarget then (currentTarget :: Player).DisplayName else "Signal lost"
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
