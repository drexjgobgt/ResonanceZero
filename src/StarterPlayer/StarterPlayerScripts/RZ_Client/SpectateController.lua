--!strict
-- StarterPlayerScripts.RZ_Client.SpectateController
-- Downed-player flow once a player loses their LAST life:
--   * "SIGNAL LOST" panel: Second Wind revive offer (developer product, live price), SPECTATE (co-op only), EXIT TO LOBBY.
--   * Third-person spectator camera on living squadmates, cycle with Q/E, Left/Right, L1/R1 or the on-screen arrows.
--   * Server keeps the spectated area streamed in (MenuAction "SpectateTarget").
-- The server owns every rule (eligibility, once-per-match, prompt gating); this module only presents it.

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

local function mkLabel(parent: Instance, name: string, text: string, font: Enum.Font, size: number, color: Color3, order: number, height: number?): TextLabel
	local l = Instance.new("TextLabel")
	l.Name = name
	l.BackgroundTransparency = 1
	l.Size = UDim2.new(1, 0, 0, height or (size + 6))
	l.Font = font
	l.TextSize = size
	l.TextColor3 = color
	l.TextStrokeColor3 = Color3.new(0, 0, 0)
	l.TextStrokeTransparency = 0.65
	l.Text = text
	l.TextWrapped = true
	l.LayoutOrder = order
	l.Parent = parent
	return l
end

local function mkButton(parent: Instance, name: string, text: string, accent: Color3, size: UDim2, order: number, opts: UiTheme.ButtonOpts?): TextButton
	local b = Instance.new("TextButton")
	b.Name = name
	b.Size = size
	b.Text = text
	b.TextSize = 17
	b.Font = UiTheme.Fonts.Header
	b.LayoutOrder = order
	b.Parent = parent
	local btnOpts: UiTheme.ButtonOpts = {
		font = UiTheme.Fonts.Header,
		fillMix = if opts and opts.fillMix ~= nil then opts.fillMix else 0.16,
		textColor = if opts and opts.textColor then opts.textColor else P.Bone,
		strokeThickness = if opts and opts.strokeThickness ~= nil then opts.strokeThickness else 1.6,
		withGrunge = if opts and opts.withGrunge ~= nil then opts.withGrunge else true,
		withScratches = if opts and opts.withScratches ~= nil then opts.withScratches else false,
	}
	UiTheme.ApplyButton(b, accent, btnOpts)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, 4)
	c.Parent = b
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
	b.TextTransparency = if enabled then 0 else 0.5
	b.BackgroundTransparency = if enabled then 0.06 else 0.4
	local stroke = b:FindFirstChild("RZ_ThemeStroke")
	if stroke and stroke:IsA("UIStroke") then
		stroke.Transparency = if enabled then 0.15 else 0.65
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
		accent = P.CrimsonBright,
		bg = P.BgPanel,
		transparency = 0.06,
		withGrunge = true,
		withScratches = true,
		withScanlines = true,
		strokeThickness = 1.6,
		strokeTransparency = 0.22,
	})
	local pc = Instance.new("UICorner")
	pc.CornerRadius = UDim.new(0, 4)
	pc.Parent = panel
	local pcon = Instance.new("UISizeConstraint")
	pcon.MinSize = Vector2.new(420, 180)
	pcon.MaxSize = Vector2.new(480, 520)
	pcon.Parent = panel
	local pTopBar = Instance.new("Frame")
	pTopBar.Name = "TopAccent"
	pTopBar.Position = UDim2.fromOffset(0, 0)
	pTopBar.Size = UDim2.new(1, 0, 0, 3)
	pTopBar.BackgroundColor3 = P.CrimsonBright
	pTopBar.BorderSizePixel = 0
	pTopBar.ZIndex = 4
	pTopBar.Parent = panel
	downPanel = panel

	-- Inner Content keeps UIListLayout/UIPadding isolated from ApplyPanel's full-bleed texture layers
	local panelContent = mkContentHost(panel, 3, 22, 20, 24, 24, 12)

	-- Header block (78px)
	local header = Instance.new("Frame")
	header.Name = "Header"
	header.BackgroundTransparency = 1
	header.Size = UDim2.new(1, 0, 0, 78)
	header.LayoutOrder = 1
	header.Parent = panelContent

	local kicker = mkLabel(header, "Kicker", "0.0 Hz // SIGNAL TERMINATED", UiTheme.Fonts.Header, 13, P.CrimsonBright, 1, 16)
	kicker.Position = UDim2.fromOffset(0, 0)
	kicker.TextTransparency = 0.12

	local titleLbl = mkLabel(header, "Title", "SIGNAL LOST", UiTheme.Fonts.Title, 34, P.CrimsonBright, 2, 38)
	titleLbl.Position = UDim2.fromOffset(0, 18)

	local subLbl = mkLabel(header, "Sub", "You are out of lives.", UiTheme.Fonts.Body, 15, P.BoneMuted, 3, 20)
	subLbl.Position = UDim2.fromOffset(0, 58)

	-- Thin crimson divider
	local divider = Instance.new("Frame")
	divider.Name = "Divider"
	divider.Size = UDim2.new(1, 0, 0, 1)
	divider.BackgroundColor3 = P.Crimson
	divider.BackgroundTransparency = 0.45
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
		accent = P.AmberBright,
		bg = UiTheme.DarkTint(P.Amber, 0.16),
		transparency = 0.08,
		withGrunge = false,
		withScratches = true,
		strokeThickness = 1.4,
		strokeTransparency = 0.28,
	})
	local cc = Instance.new("UICorner")
	cc.CornerRadius = UDim.new(0, 4)
	cc.Parent = card
	local ccon = Instance.new("UISizeConstraint")
	ccon.MinSize = Vector2.new(0, 150)
	ccon.MaxSize = Vector2.new(500, 240)
	ccon.Parent = card
	local cardAccent = Instance.new("Frame")
	cardAccent.Name = "CardAccent"
	cardAccent.Position = UDim2.fromOffset(0, 0)
	cardAccent.Size = UDim2.new(0, 3, 1, 0)
	cardAccent.BackgroundColor3 = P.AmberBright
	cardAccent.BorderSizePixel = 0
	cardAccent.ZIndex = 6
	cardAccent.Parent = card
	reviveCard = card

	local cardContent = mkContentHost(card, 5, 14, 14, 18, 16, 8)
	mkLabel(cardContent, "Head", "SECOND WIND", UiTheme.Fonts.Header, 22, P.AmberBright, 1, 26)
	mkLabel(cardContent, "Desc", "Get back in with 1 life. Once per match.", UiTheme.Fonts.Body, 15, P.Bone, 2, 20)
	local revBtn = mkButton(cardContent, "Btn_Revive", "REVIVE", P.AmberBright, UDim2.new(1, 0, 0, 48), 3, {
		fillMix = 0.22,
		strokeThickness = 1.8,
	})
	revBtn.TextSize = 18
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
	bar.Size = UDim2.new(1, 0, 0, 6)
	bar.BackgroundColor3 = P.BgDeep
	bar.BorderSizePixel = 0
	bar.Parent = timerWrap
	local barCorner = Instance.new("UICorner")
	barCorner.CornerRadius = UDim.new(0, 2)
	barCorner.Parent = bar
	local barStroke = Instance.new("UIStroke")
	barStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	barStroke.Color = P.BorderMuted
	barStroke.Thickness = 1
	barStroke.Transparency = 0.35
	barStroke.Parent = bar
	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.Size = UDim2.fromScale(1, 1)
	fill.BackgroundColor3 = P.AmberBright
	fill.BorderSizePixel = 0
	fill.Parent = bar
	local fillCorner = Instance.new("UICorner")
	fillCorner.CornerRadius = UDim.new(0, 2)
	fillCorner.Parent = fill
	reviveBarFill = fill

	local tLbl = mkLabel(timerWrap, "Timer", "", UiTheme.Fonts.Body, 13, P.BoneMuted, 2, 16)
	tLbl.Position = UDim2.fromOffset(0, 12)
	reviveTimer = tLbl

	-- Status readout shown when ReviveCard is hidden (expired / already used)
	local noteLbl = mkLabel(panelContent, "Note", "", UiTheme.Fonts.Body, 14, P.BoneMuted, 4, 34)
	noteLbl.BackgroundColor3 = P.BgDeep
	noteLbl.BackgroundTransparency = 0.28
	noteLbl.Visible = false
	local noteCorner = Instance.new("UICorner")
	noteCorner.CornerRadius = UDim.new(0, 4)
	noteCorner.Parent = noteLbl
	local noteStroke = Instance.new("UIStroke")
	noteStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	noteStroke.Color = P.BorderMuted
	noteStroke.Thickness = 1
	noteStroke.Transparency = 0.35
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
	spectateBtn = mkButton(row, "Btn_Spectate", "SPECTATE", P.TealBright, UDim2.new(0.5, -5, 1, 0), 1)
	local exitBtn = mkButton(row, "Btn_Exit", "EXIT TO LOBBY", P.CrimsonBright, UDim2.new(0.5, -5, 1, 0), 2)

	-- ===== Spectator bar (492 x 129 bottom-center at 1280x720; clears HUD corners & subtitles) =====
	local sb = Instance.new("Frame")
	sb.Name = "SpectateBar"
	sb.AnchorPoint = Vector2.new(0.5, 1)
	sb.Position = UDim2.new(0.5, 0, 1, -18)
	sb.Size = UDim2.fromOffset(492, 0)
	sb.AutomaticSize = Enum.AutomaticSize.Y
	sb.ZIndex = 2
	sb.Parent = sg
	UiTheme.ApplyPanel(sb, {
		accent = P.TealBright,
		bg = P.BgPanel,
		transparency = 0.12,
		withGrunge = true,
		withScratches = true,
		withScanlines = true,
		strokeThickness = 1.4,
		strokeTransparency = 0.25,
	})
	local sbc = Instance.new("UICorner")
	sbc.CornerRadius = UDim.new(0, 4)
	sbc.Parent = sb
	local sbcon = Instance.new("UISizeConstraint")
	sbcon.MinSize = Vector2.new(440, 110)
	sbcon.MaxSize = Vector2.new(520, 160)
	sbcon.Parent = sb
	local sbTopBar = Instance.new("Frame")
	sbTopBar.Name = "TopAccent"
	sbTopBar.Position = UDim2.fromOffset(0, 0)
	sbTopBar.Size = UDim2.new(1, 0, 0, 2)
	sbTopBar.BackgroundColor3 = P.TealBright
	sbTopBar.BorderSizePixel = 0
	sbTopBar.ZIndex = 4
	sbTopBar.Parent = sb
	specBar = sb

	local sbContent = mkContentHost(sb, 3, 10, 10, 12, 12, 8)

	local top = Instance.new("Frame")
	top.Name = "TargetRow"
	top.BackgroundTransparency = 1
	top.Size = UDim2.new(1, 0, 0, 48)
	top.LayoutOrder = 1
	top.Parent = sbContent
	local prevBtn = mkButton(top, "Btn_Prev", "<", P.TealBright, UDim2.fromOffset(46, 46), 1)
	prevBtn.AnchorPoint = Vector2.new(0, 0.5)
	prevBtn.Position = UDim2.fromScale(0, 0.5)
	prevBtn.TextSize = 22
	local nextBtn = mkButton(top, "Btn_Next", ">", P.TealBright, UDim2.fromOffset(46, 46), 3)
	nextBtn.AnchorPoint = Vector2.new(1, 0.5)
	nextBtn.Position = UDim2.fromScale(1, 0.5)
	nextBtn.TextSize = 22
	local mid = Instance.new("Frame")
	mid.Name = "Mid"
	mid.BackgroundTransparency = 1
	mid.AnchorPoint = Vector2.new(0.5, 0.5)
	mid.Position = UDim2.fromScale(0.5, 0.5)
	mid.Size = UDim2.new(1, -108, 1, 0)
	mid.Parent = top
	local kick = Instance.new("TextLabel")
	kick.Name = "Kicker"
	kick.BackgroundTransparency = 1
	kick.Position = UDim2.fromOffset(0, 1)
	kick.Size = UDim2.new(1, 0, 0, 16)
	kick.Font = UiTheme.Fonts.Header
	kick.TextSize = 13
	kick.TextColor3 = P.TealBright
	kick.TextStrokeColor3 = Color3.new(0, 0, 0)
	kick.TextStrokeTransparency = 0.65
	kick.Text = "SPECTATING"
	kick.Parent = mid
	specKicker = kick
	local nm = Instance.new("TextLabel")
	nm.Name = "TargetName"
	nm.BackgroundTransparency = 1
	nm.Position = UDim2.fromOffset(0, 18)
	nm.Size = UDim2.new(1, 0, 0, 28)
	nm.Font = UiTheme.Fonts.Title
	nm.TextSize = 22
	nm.TextColor3 = P.Bone
	nm.TextStrokeColor3 = Color3.new(0, 0, 0)
	nm.TextStrokeTransparency = 0.65
	nm.TextTruncate = Enum.TextTruncate.AtEnd
	nm.Text = ""
	nm.Parent = mid
	specName = nm

	local sbDiv = Instance.new("Frame")
	sbDiv.Name = "Divider"
	sbDiv.Size = UDim2.new(1, 0, 0, 1)
	sbDiv.BackgroundColor3 = P.BorderMuted
	sbDiv.BackgroundTransparency = 0.45
	sbDiv.BorderSizePixel = 0
	sbDiv.LayoutOrder = 2
	sbDiv.Parent = sbContent

	-- Action row: 152 + 8 + 136 + 8 + 164 = 468px exact inner width; all buttons 44px tall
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
	miniReviveBtn = mkButton(bottom, "Btn_MiniRevive", "REVIVE", P.AmberBright, UDim2.new(0, 152, 1, 0), 1, { fillMix = 0.20 })
	hauntBtn = mkButton(bottom, "Btn_Haunt", "HAUNT", P.Violet, UDim2.new(0, 136, 1, 0), 2, { fillMix = 0.24 })
	local specExit = mkButton(bottom, "Btn_SpecExit", "EXIT TO LOBBY", P.CrimsonBright, UDim2.new(0, 164, 1, 0), 3, { fillMix = 0.18 })
	for _, b in ipairs({ miniReviveBtn :: TextButton, hauntBtn :: TextButton, specExit }) do
		b.TextSize = 15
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
		if specKicker then
			specKicker.Text = if idx then string.format("SPECTATING  %d / %d", idx, #alive) else "NO SQUADMATES LEFT"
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
