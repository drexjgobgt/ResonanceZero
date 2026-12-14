--!strict
-- StarterPlayerScripts.RZ_Client.StoreController
-- Controls StoreGui (FLASHLIGHTS, HEADGEAR, PACKS, and PHANTOM SCARE tabs) in Facility Terminal v3 base layer.
-- Live prices strictly from MarketplaceService:GetProductInfoAsync (zero hard-coded prices, never displays a Robux balance).
-- Cosmetic-only passes & Phantom Scare tokens (Products.ReviveLife stays hidden), Locker loadout equip, and target picker.

local GuiService = game:GetService("GuiService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local UiTheme = require(Shared:WaitForChild("UiTheme"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")

local StoreActionRemote = Remotes:WaitForChild("StoreAction") :: RemoteEvent
local EquipCosmeticRemote = Remotes:WaitForChild("EquipCosmetic") :: RemoteEvent
local PhantomScareRequestRemote = Remotes:WaitForChild("PhantomScareRequest") :: RemoteEvent
local PhantomScareFeedbackRemote = Remotes:WaitForChild("PhantomScareFeedback") :: RemoteEvent
local OpenLoadoutPanelRemote = Remotes:WaitForChild("OpenLoadoutPanel") :: RemoteEvent

local AudioController = require(script.Parent:WaitForChild("AudioController"))
local CursorController = require(script.Parent:WaitForChild("CursorController"))

local StoreController = {}

type InternalTab = "LOADOUT" | "HEADGEAR" | "STORE" | "PHANTOM"
export type OpenTabArg = "STORE" | "LOADOUT" | "HEADGEAR" | "PACKS" | "PHANTOM"

local localPlayer = Players.LocalPlayer
local storeGui: ScreenGui? = nil
local isOpen = false
local activeTab: InternalTab = "LOADOUT"

type PriceEntry = {
	loaded: boolean,
	available: boolean,
	priceText: string,
}

local priceCache: { [string]: PriceEntry } = {}
local lastFeedbackText = ""
local lastFeedbackOk = true

local FLASHLIGHT_ICONS: { [string]: string } = {
	FL_Standard = UiTheme.Icons.flashlightStandard,
	FL_Vintage = UiTheme.Icons.flashlightVintage,
	FL_Military = UiTheme.Icons.flashlightMilitary,
	FL_EchoTouched = UiTheme.Icons.flashlightEcho,
}

local FLASHLIGHT_SHORT_NAMES: { [string]: string } = {
	FL_Standard = "STANDARD",
	FL_Vintage = "VINTAGE",
	FL_Military = "MILITARY",
	FL_EchoTouched = "ECHO-TOUCHED",
}

local function getPriceKey(infoType: Enum.InfoType, id: number): string
	return infoType.Name .. ":" .. tostring(id)
end

local function fetchLivePriceAsync(infoType: Enum.InfoType, id: number, onDone: (PriceEntry) -> ())
	local key = getPriceKey(infoType, id)
	local cached = priceCache[key]
	if cached and cached.loaded and cached.available then
		onDone(cached)
		return
	end

	task.spawn(function()
		local ok, info = pcall(function()
			return MarketplaceService:GetProductInfoAsync(id, infoType)
		end)
		local entry: PriceEntry
		if ok and typeof(info) == "table" and (info :: any).IsForSale ~= false and typeof((info :: any).PriceInRobux) == "number" then
			entry = {
				loaded = true,
				available = true,
				priceText = "R$ " .. tostring((info :: any).PriceInRobux),
			}
			priceCache[key] = entry
		else
			-- Never cache failures permanently; show honest unavailable message and disable buy button
			entry = {
				loaded = true,
				available = false,
				priceText = "Price unavailable",
			}
		end
		onDone(entry)
	end)
end

local function ownsPass(passKey: string?): boolean
	if passKey == nil then return true end
	return localPlayer:GetAttribute("Pass_" .. passKey) == true
end

local function clearChildrenFrames(container: Instance)
	for _, child in ipairs(container:GetChildren()) do
		if child:IsA("GuiObject") then
			child:Destroy()
		end
	end
end

local function setTabSummary(text: string)
	if not storeGui then return end
	local modal = storeGui:FindFirstChild("StoreModal")
	local summary = if modal then modal:FindFirstChild("TabSummary") else nil
	if summary and summary:IsA("TextLabel") then
		summary.Text = text
	end
end

local function styleRowCard(parent: Instance, height: number, layoutOrder: number?, strokeColor: Color3?): Frame
	local card = Instance.new("Frame")
	card.Size = UDim2.new(1, -8, 0, height)
	card.LayoutOrder = layoutOrder or 0
	card.ZIndex = 22
	card.Parent = parent
	UiTheme.ApplyPanel(card, {
		cornerRadius = 2,
		strokeColor = strokeColor or UiTheme.Palette.Stroke,
		strokeThickness = 1,
		transparency = 0.08,
	})

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 14)
	pad.PaddingRight = UDim.new(0, 14)
	pad.PaddingTop = UDim.new(0, 8)
	pad.PaddingBottom = UDim.new(0, 8)
	pad.Parent = card

	return card
end

local function addSectionHeader(parent: Instance, title: string, color: Color3, layoutOrder: number?)
	local hdr = Instance.new("Frame")
	hdr.Size = UDim2.new(1, -8, 0, 26)
	hdr.BackgroundTransparency = 1
	hdr.LayoutOrder = layoutOrder or 0
	hdr.ZIndex = 22
	hdr.Parent = parent

	local lbl = Instance.new("TextLabel")
	lbl.Position = UDim2.fromOffset(0, 0)
	lbl.Size = UDim2.new(1, 0, 1, -2)
	lbl.BackgroundTransparency = 1
	lbl.Text = title
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.TextTruncate = Enum.TextTruncate.AtEnd
	lbl.ZIndex = 23
	lbl.Parent = hdr
	UiTheme.ApplyHeader(lbl, 15, color)

	local line = Instance.new("Frame")
	line.AnchorPoint = Vector2.new(0, 1)
	line.Position = UDim2.new(0, 0, 1, 0)
	line.Size = UDim2.new(1, 0, 0, 1)
	line.BackgroundColor3 = UiTheme.Palette.Stroke
	line.BackgroundTransparency = 0
	line.BorderSizePixel = 0
	line.ZIndex = 23
	line.Parent = hdr
end

local function addPassFooterStrip(scroll: ScrollingFrame, passKey: string, ownedText: string, layoutOrder: number)
	local spec = Config.Passes[passKey]
	if not spec then return end
	local owned = ownsPass(passKey)
	local strip = styleRowCard(scroll, 58, layoutOrder, if owned then UiTheme.Palette.Signal else UiTheme.Palette.Stroke)
	strip.Name = "PackStrip_" .. passKey

	local titleLbl = Instance.new("TextLabel")
	titleLbl.Position = UDim2.fromOffset(0, 0)
	titleLbl.Size = UDim2.new(1, -186, 0, 20)
	titleLbl.BackgroundTransparency = 1
	titleLbl.Text = string.upper(spec.name)
	titleLbl.TextXAlignment = Enum.TextXAlignment.Left
	titleLbl.TextTruncate = Enum.TextTruncate.AtEnd
	titleLbl.ZIndex = 23
	titleLbl.Parent = strip
	UiTheme.ApplyHeader(titleLbl, 15, UiTheme.Palette.Bone)

	local subLbl = Instance.new("TextLabel")
	subLbl.Position = UDim2.fromOffset(0, 21)
	subLbl.Size = UDim2.new(1, -186, 0, 18)
	subLbl.BackgroundTransparency = 1
	subLbl.Text = if owned then ownedText else "Loading live pass price..."
	subLbl.TextXAlignment = Enum.TextXAlignment.Left
	subLbl.TextTruncate = Enum.TextTruncate.AtEnd
	subLbl.ZIndex = 23
	subLbl.Parent = strip
	UiTheme.ApplyBody(subLbl, 13, if owned then UiTheme.Palette.Signal else UiTheme.Palette.Muted)

	local btn = Instance.new("TextButton")
	btn.Name = "Btn_FooterPass_" .. passKey
	btn.AnchorPoint = Vector2.new(1, 0.5)
	btn.Position = UDim2.new(1, 0, 0.5, 0)
	btn.Size = UDim2.fromOffset(172, 44)
	btn.TextSize = 14
	btn.ZIndex = 24
	btn.Parent = strip

	if owned then
		btn.Text = "OWNED"
		btn.Active = false
		UiTheme.ApplyButton(btn, nil, {
			variant = "secondary",
			cornerRadius = 2,
			strokeColor = UiTheme.Palette.Signal,
			textColor = UiTheme.Palette.Signal,
			fontFace = UiTheme.FontFaces.Mono,
		})
	else
		btn.Text = "LOADING..."
		btn.Active = false
		UiTheme.ApplyButton(btn, nil, {
			variant = "secondary",
			cornerRadius = 2,
			strokeColor = UiTheme.Palette.Stroke,
			textColor = UiTheme.Palette.Muted,
			fontFace = UiTheme.FontFaces.Mono,
		})

		fetchLivePriceAsync(Enum.InfoType.GamePass, spec.id, function(price)
			if not btn.Parent then return end
			if ownsPass(passKey) then
				StoreController.Refresh()
				return
			end
			if price.available then
				subLbl.Text = spec.description
				subLbl.TextColor3 = UiTheme.Palette.Muted
				btn.Text = "UNLOCK  " .. price.priceText
				btn.Active = true
				UiTheme.ApplyButton(btn, nil, {
					variant = "primary",
					cornerRadius = 2,
					fontFace = UiTheme.FontFaces.Mono,
				})
			else
				subLbl.Text = "Price unavailable. Try again later."
				subLbl.TextColor3 = UiTheme.Palette.DangerText
				btn.Text = "UNAVAILABLE"
				btn.Active = false
				UiTheme.ApplyButton(btn, nil, {
					variant = "secondary",
					cornerRadius = 2,
					strokeColor = UiTheme.Palette.Stroke,
					textColor = UiTheme.Palette.Muted,
					fontFace = UiTheme.FontFaces.Mono,
				})
			end
		end)

		btn.Activated:Connect(function()
			if not btn.Active then return end
			AudioController.PlayUiClick(1.0)
			StoreActionRemote:FireServer("BuyPass", passKey)
		end)
	end
end

local function buildCosmeticCard(
	gridFrame: Frame,
	order: number,
	category: "flashlight" | "headgear",
	itemId: string,
	displayTitle: string,
	description: string,
	iconId: string,
	passKey: string?,
	isEquipped: boolean,
	previewHeight: number
)
	local unlocked = ownsPass(passKey)
	local card = Instance.new("Frame")
	card.Name = "Card_" .. itemId
	card.LayoutOrder = order
	card.ZIndex = 23
	card.Parent = gridFrame
	UiTheme.ApplyPanel(card, {
		bg = if isEquipped then UiTheme.Palette.PanelHi else UiTheme.Palette.Panel,
		cornerRadius = 2,
		strokeColor = if isEquipped then UiTheme.Palette.Signal else UiTheme.Palette.Stroke,
		strokeThickness = 1,
		transparency = if isEquipped then 0.04 else 0.08,
	})

	local cp = Instance.new("UIPadding")
	cp.PaddingLeft = UDim.new(0, 10)
	cp.PaddingRight = UDim.new(0, 10)
	cp.PaddingTop = UDim.new(0, 10)
	cp.PaddingBottom = UDim.new(0, 10)
	cp.Parent = card

	local previewBox = Instance.new("Frame")
	previewBox.Name = "PreviewBox"
	previewBox.Position = UDim2.fromOffset(0, 0)
	previewBox.Size = UDim2.new(1, 0, 0, previewHeight)
	previewBox.ZIndex = 24
	previewBox.Parent = card
	UiTheme.ApplyPanel(previewBox, {
		bg = UiTheme.Palette.Bg,
		cornerRadius = 2,
		strokeColor = if isEquipped then UiTheme.Palette.Signal else UiTheme.Palette.Stroke,
		strokeThickness = 1,
		transparency = 0,
	})

	local iconSize = if previewHeight >= 110 then 68 else 56
	local img = Instance.new("ImageLabel")
	img.Name = "ItemIcon"
	img.AnchorPoint = Vector2.new(0.5, 0.5)
	img.Position = UDim2.fromScale(0.5, 0.5)
	img.Size = UDim2.fromOffset(iconSize, iconSize)
	img.BackgroundTransparency = 1
	img.Image = iconId
	img.ImageColor3 = if isEquipped
		then UiTheme.Palette.Signal
		elseif unlocked then UiTheme.Palette.Bone
		else UiTheme.Palette.Muted
	img.ScaleType = Enum.ScaleType.Fit
	img.ZIndex = 25
	img.Parent = previewBox

	local titleLbl = Instance.new("TextLabel")
	titleLbl.Name = "Title"
	titleLbl.Position = UDim2.fromOffset(0, previewHeight + 8)
	titleLbl.Size = UDim2.new(1, 0, 0, 20)
	titleLbl.BackgroundTransparency = 1
	titleLbl.Text = displayTitle
	titleLbl.TextXAlignment = Enum.TextXAlignment.Left
	titleLbl.TextTruncate = Enum.TextTruncate.AtEnd
	titleLbl.ZIndex = 24
	titleLbl.Parent = card
	UiTheme.ApplyHeader(titleLbl, 16, UiTheme.Palette.Bone)

	local descLbl = Instance.new("TextLabel")
	descLbl.Name = "Desc"
	descLbl.Position = UDim2.fromOffset(0, previewHeight + 28)
	descLbl.Size = UDim2.new(1, 0, 0, 32)
	descLbl.BackgroundTransparency = 1
	descLbl.Text = description
	descLbl.TextWrapped = true
	descLbl.TextTruncate = Enum.TextTruncate.AtEnd
	descLbl.TextXAlignment = Enum.TextXAlignment.Left
	descLbl.TextYAlignment = Enum.TextYAlignment.Top
	descLbl.ZIndex = 24
	descLbl.Parent = card
	UiTheme.ApplyBody(descLbl, 13, UiTheme.Palette.Muted)

	-- Plain mono status line (explicit text cue without color-only dependency or decorative icon pills)
	local statusLbl = Instance.new("TextLabel")
	statusLbl.Name = "StatusText"
	statusLbl.AnchorPoint = Vector2.new(0, 1)
	statusLbl.Position = UDim2.new(0, 0, 1, -50)
	statusLbl.Size = UDim2.new(1, 0, 0, 18)
	statusLbl.BackgroundTransparency = 1
	statusLbl.TextXAlignment = Enum.TextXAlignment.Left
	statusLbl.TextTruncate = Enum.TextTruncate.AtEnd
	statusLbl.ZIndex = 24
	statusLbl.Parent = card
	if isEquipped then
		statusLbl.Text = "[EQUIPPED]"
		UiTheme.ApplyMono(statusLbl, 12, UiTheme.Palette.Signal)
	elseif passKey == nil then
		statusLbl.Text = "FREE"
		UiTheme.ApplyMono(statusLbl, 12, UiTheme.Palette.Bone)
	elseif unlocked then
		statusLbl.Text = "OWNED"
		UiTheme.ApplyMono(statusLbl, 12, UiTheme.Palette.Bone)
	else
		statusLbl.Text = "Loading price..."
		UiTheme.ApplyMono(statusLbl, 12, UiTheme.Palette.Muted)
	end

	local actBtn = Instance.new("TextButton")
	actBtn.Name = "Btn_Equip_" .. itemId
	actBtn.AnchorPoint = Vector2.new(0.5, 1)
	actBtn.Position = UDim2.new(0.5, 0, 1, 0)
	actBtn.Size = UDim2.new(1, 0, 0, 44)
	actBtn.TextSize = 14
	actBtn.ZIndex = 25
	actBtn.Parent = card

	if isEquipped then
		actBtn.Text = "EQUIPPED"
		actBtn.Active = false
		UiTheme.ApplyButton(actBtn, nil, {
			variant = "secondary",
			cornerRadius = 2,
			fontFace = UiTheme.FontFaces.Mono,
			textColor = UiTheme.Palette.Signal,
			strokeColor = UiTheme.Palette.Signal,
		})
	elseif unlocked then
		actBtn.Text = "EQUIP"
		actBtn.Active = true
		UiTheme.ApplyButton(actBtn, nil, {
			variant = "primary",
			cornerRadius = 2,
			fontFace = UiTheme.FontFaces.Button,
		})
		actBtn.Activated:Connect(function()
			AudioController.PlayUiClick(1.1)
			EquipCosmeticRemote:FireServer(category, itemId)
		end)
	else
		local passSpec = Config.Passes[passKey :: string]
		actBtn.Text = "LOADING..."
		actBtn.Active = false
		UiTheme.ApplyButton(actBtn, nil, {
			variant = "secondary",
			cornerRadius = 2,
			strokeColor = UiTheme.Palette.Stroke,
			fontFace = UiTheme.FontFaces.Mono,
			textColor = UiTheme.Palette.Muted,
		})

		if passSpec then
			fetchLivePriceAsync(Enum.InfoType.GamePass, passSpec.id, function(price)
				if not actBtn.Parent then return end
				if ownsPass(passKey) then
					StoreController.Refresh()
					return
				end
				if price.available then
					statusLbl.Text = "IN PACK  " .. price.priceText
					statusLbl.TextColor3 = UiTheme.Palette.Signal
					actBtn.Text = "UNLOCK"
					actBtn.Active = true
					UiTheme.ApplyButton(actBtn, nil, {
						variant = "primary",
						cornerRadius = 2,
						fontFace = UiTheme.FontFaces.Button,
					})
				else
					statusLbl.Text = "Price unavailable"
					statusLbl.TextColor3 = UiTheme.Palette.DangerText
					actBtn.Text = "UNAVAILABLE"
					actBtn.Active = false
					UiTheme.ApplyButton(actBtn, nil, {
						variant = "secondary",
						cornerRadius = 2,
						strokeColor = UiTheme.Palette.Stroke,
						fontFace = UiTheme.FontFaces.Mono,
						textColor = UiTheme.Palette.Muted,
					})
				end
			end)
			actBtn.Activated:Connect(function()
				if not actBtn.Active then return end
				AudioController.PlayUiClick(0.95)
				StoreActionRemote:FireServer("BuyPass", passKey)
			end)
		end
	end
end

local function buildFlashlightsTab(scroll: ScrollingFrame)
	clearChildrenFrames(scroll)

	local equippedFl = tostring(localPlayer:GetAttribute("Equipped_Flashlight") or "FL_Standard")
	local ownsFlPack = ownsPass("FlashlightSkins")
	setTabSummary(if ownsFlPack then "4/4 UNLOCKED (PACK OWNED)" else "1 FREE  |  3 IN PACK")

	local gridFrame = Instance.new("Frame")
	gridFrame.Name = "FlashlightsGrid"
	gridFrame.LayoutOrder = 1
	gridFrame.Size = UDim2.new(1, -8, 0, 286)
	gridFrame.AutomaticSize = Enum.AutomaticSize.Y
	gridFrame.BackgroundTransparency = 1
	gridFrame.ZIndex = 22
	gridFrame.Parent = scroll

	local gridLayout = Instance.new("UIGridLayout")
	gridLayout.CellSize = UDim2.new(0.25, -8, 0, 284)
	gridLayout.CellPadding = UDim2.fromOffset(10, 10)
	gridLayout.SortOrder = Enum.SortOrder.LayoutOrder
	gridLayout.FillDirectionMaxCells = 4
	gridLayout.Parent = gridFrame

	-- Display in order: Standard, Vintage, Military, Echo-Touched
	local displayRank: { [string]: number } = {
		FL_Standard = 1,
		FL_Vintage = 2,
		FL_Military = 3,
		FL_EchoTouched = 4,
	}
	local items = table.clone(Config.Cosmetics.Flashlights)
	table.sort(items, function(a, b)
		return (displayRank[a.id] or 99) < (displayRank[b.id] or 99)
	end)

	for idx, item in ipairs(items) do
		local iconId = FLASHLIGHT_ICONS[item.id] or UiTheme.Icons.flashlight
		local shortName = FLASHLIGHT_SHORT_NAMES[item.id] or string.upper(item.displayName)
		local cleanNote = string.gsub(item.note, " %(Free%)", "")
		buildCosmeticCard(
			gridFrame,
			idx,
			"flashlight",
			item.id,
			shortName,
			cleanNote,
			iconId,
			item.passKey,
			equippedFl == item.id,
			116
		)
	end

	addPassFooterStrip(scroll, "FlashlightSkins", "Pack owned. All 4 flashlight skins are unlocked.", 2)
end

local function buildHeadgearTab(scroll: ScrollingFrame)
	clearChildrenFrames(scroll)

	local equippedHg = tostring(localPlayer:GetAttribute("Equipped_Headgear") or "None")
	local hideOwn = localPlayer:GetAttribute("HideAvatarHeadgear") ~= false
	local ownsHgPack = ownsPass("OperatorHeadgear")
	setTabSummary(if ownsHgPack then "3/3 UNLOCKED (PACK OWNED)" else "1 FREE  |  2 IN PACK")

	local gridFrame = Instance.new("Frame")
	gridFrame.Name = "HeadgearGrid"
	gridFrame.LayoutOrder = 1
	gridFrame.Size = UDim2.new(1, -8, 0, 246)
	gridFrame.AutomaticSize = Enum.AutomaticSize.Y
	gridFrame.BackgroundTransparency = 1
	gridFrame.ZIndex = 22
	gridFrame.Parent = scroll

	local gridLayout = Instance.new("UIGridLayout")
	gridLayout.CellSize = UDim2.new(0.333, -7, 0, 244)
	gridLayout.CellPadding = UDim2.fromOffset(10, 10)
	gridLayout.SortOrder = Enum.SortOrder.LayoutOrder
	gridLayout.FillDirectionMaxCells = 3
	gridLayout.Parent = gridFrame

	local hgPassSpec = Config.Passes.OperatorHeadgear
	local hgPassIcon = if hgPassSpec then hgPassSpec.icon else UiTheme.Icons.inventory

	for idx, item in ipairs(Config.Cosmetics.Headgear) do
		local iconId = if item.passKey == nil then UiTheme.Icons.inventory else hgPassIcon
		local cleanNote = string.gsub(item.note, " %(Free%)", "")
		buildCosmeticCard(
			gridFrame,
			idx,
			"headgear",
			item.id,
			string.upper(item.displayName),
			cleanNote,
			iconId,
			item.passKey,
			equippedHg == item.id,
			84
		)
	end

	-- Option to hide conflicting avatar hat/face accessories
	local optCard = styleRowCard(scroll, 56, 2)
	local optLbl = Instance.new("TextLabel")
	optLbl.Position = UDim2.fromOffset(0, 0)
	optLbl.Size = UDim2.new(1, -154, 1, 0)
	optLbl.BackgroundTransparency = 1
	optLbl.Text = "Hide overlapping Roblox avatar hats and face accessories while headgear is equipped."
	optLbl.TextWrapped = true
	optLbl.TextXAlignment = Enum.TextXAlignment.Left
	optLbl.ZIndex = 23
	optLbl.Parent = optCard
	UiTheme.ApplyBody(optLbl, 13, UiTheme.Palette.Bone)

	local optBtn = Instance.new("TextButton")
	optBtn.Name = "Btn_ToggleHideAvatarHeadgear"
	optBtn.AnchorPoint = Vector2.new(1, 0.5)
	optBtn.Position = UDim2.new(1, 0, 0.5, 0)
	optBtn.Size = UDim2.fromOffset(140, 44)
	optBtn.Text = if hideOwn then "HIDE: ON" else "HIDE: OFF"
	optBtn.TextSize = 14
	optBtn.ZIndex = 24
	optBtn.Parent = optCard
	UiTheme.ApplyButton(optBtn, nil, {
		variant = "secondary",
		cornerRadius = 2,
		strokeColor = if hideOwn then UiTheme.Palette.Signal else UiTheme.Palette.Stroke,
		textColor = if hideOwn then UiTheme.Palette.Signal else UiTheme.Palette.Bone,
		fontFace = UiTheme.FontFaces.Mono,
	})

	optBtn.Activated:Connect(function()
		AudioController.PlayUiClick(1.05)
		local nextVal = not (localPlayer:GetAttribute("HideAvatarHeadgear") ~= false)
		EquipCosmeticRemote:FireServer("hideAvatarHeadgear", if nextVal then "true" else "false")
	end)

	addPassFooterStrip(scroll, "OperatorHeadgear", "Pack owned. All operator headgear is unlocked.", 3)
end

local function buildPacksTab(scroll: ScrollingFrame)
	clearChildrenFrames(scroll)
	setTabSummary("COSMETIC ONLY  |  LIVE PRICES")

	local banner = UiTheme.MakeBanner(scroll, "Cosmetic only. No gameplay advantages, random crates, or gacha.", "info")
	banner.Size = UDim2.new(1, -8, 0, 32)
	banner.LayoutOrder = 1
	banner.ZIndex = 22
	local bLbl = banner:FindFirstChild("Label")
	if bLbl and bLbl:IsA("TextLabel") then
		UiTheme.ApplyBody(bLbl, 13, UiTheme.Palette.Bone)
	end

	-- Section 1: Cosmetic Game Passes
	addSectionHeader(scroll, "COSMETIC SKIN PASSES (PERMANENT)", UiTheme.Palette.Bone, 2)

	local passOrder = { "FlashlightSkins", "OperatorHeadgear" }
	for idx, passKey in ipairs(passOrder) do
		local spec = Config.Passes[passKey]
		if not spec then continue end
		local isOwned = ownsPass(passKey)
		local card = styleRowCard(scroll, 82, 10 + idx, if isOwned then UiTheme.Palette.Signal else UiTheme.Palette.Stroke)

		local iconImg = Instance.new("ImageLabel")
		iconImg.Size = UDim2.fromOffset(48, 48)
		iconImg.Position = UDim2.new(0, 4, 0.5, 0)
		iconImg.AnchorPoint = Vector2.new(0, 0.5)
		iconImg.BackgroundTransparency = 1
		iconImg.Image = spec.icon
		iconImg.ImageColor3 = Color3.new(1, 1, 1)
		iconImg.ScaleType = Enum.ScaleType.Fit
		iconImg.ZIndex = 23
		iconImg.Parent = card

		local titleLbl = Instance.new("TextLabel")
		titleLbl.Position = UDim2.new(0, 64, 0, 0)
		titleLbl.Size = UDim2.new(1, -246, 0, 22)
		titleLbl.BackgroundTransparency = 1
		titleLbl.Text = if isOwned then (string.upper(spec.name) .. "  [OWNED]") else string.upper(spec.name)
		titleLbl.TextXAlignment = Enum.TextXAlignment.Left
		titleLbl.TextTruncate = Enum.TextTruncate.AtEnd
		titleLbl.ZIndex = 23
		titleLbl.Parent = card
		UiTheme.ApplyHeader(titleLbl, 16, if isOwned then UiTheme.Palette.Signal else UiTheme.Palette.Bone)

		local descLbl = Instance.new("TextLabel")
		descLbl.Position = UDim2.new(0, 64, 0, 24)
		descLbl.Size = UDim2.new(1, -246, 1, -24)
		descLbl.BackgroundTransparency = 1
		descLbl.Text = spec.description
		descLbl.TextWrapped = true
		descLbl.TextTruncate = Enum.TextTruncate.AtEnd
		descLbl.TextXAlignment = Enum.TextXAlignment.Left
		descLbl.TextYAlignment = Enum.TextYAlignment.Top
		descLbl.ZIndex = 23
		descLbl.Parent = card
		UiTheme.ApplyBody(descLbl, 13, UiTheme.Palette.Muted)

		local buyBtn = Instance.new("TextButton")
		buyBtn.Name = "Btn_BuyPass_" .. passKey
		buyBtn.AnchorPoint = Vector2.new(1, 0.5)
		buyBtn.Position = UDim2.new(1, 0, 0.5, 0)
		buyBtn.Size = UDim2.fromOffset(172, 44)
		buyBtn.TextSize = 14
		buyBtn.ZIndex = 24
		buyBtn.Parent = card

		if isOwned then
			buyBtn.Text = "OWNED"
			buyBtn.Active = false
			UiTheme.ApplyButton(buyBtn, nil, {
				variant = "secondary",
				cornerRadius = 2,
				fontFace = UiTheme.FontFaces.Mono,
				textColor = UiTheme.Palette.Signal,
				strokeColor = UiTheme.Palette.Signal,
			})
		else
			buyBtn.Text = "LOADING..."
			buyBtn.Active = false
			UiTheme.ApplyButton(buyBtn, nil, {
				variant = "secondary",
				cornerRadius = 2,
				strokeColor = UiTheme.Palette.Stroke,
				fontFace = UiTheme.FontFaces.Mono,
				textColor = UiTheme.Palette.Muted,
			})

			fetchLivePriceAsync(Enum.InfoType.GamePass, spec.id, function(price)
				if not buyBtn.Parent then return end
				if ownsPass(passKey) then
					StoreController.Refresh()
					return
				end
				if price.available then
					buyBtn.Text = "BUY  " .. price.priceText
					buyBtn.Active = true
					UiTheme.ApplyButton(buyBtn, nil, {
						variant = "primary",
						cornerRadius = 2,
						fontFace = UiTheme.FontFaces.Mono,
					})
				else
					descLbl.Text = "Price unavailable. Try again later."
					descLbl.TextColor3 = UiTheme.Palette.DangerText
					buyBtn.Text = "UNAVAILABLE"
					buyBtn.Active = false
					UiTheme.ApplyButton(buyBtn, nil, {
						variant = "secondary",
						cornerRadius = 2,
						strokeColor = UiTheme.Palette.Stroke,
						fontFace = UiTheme.FontFaces.Mono,
						textColor = UiTheme.Palette.Muted,
					})
				end
			end)

			buyBtn.Activated:Connect(function()
				if not buyBtn.Active then return end
				AudioController.PlayUiClick(1.0)
				StoreActionRemote:FireServer("BuyPass", passKey)
			end)
		end
	end

	-- Section 2: Phantom Scare Developer Products (Products.ReviveLife stays hidden in Store)
	addSectionHeader(scroll, "PHANTOM SCARE TOKENS (CONSUMABLE)", UiTheme.Palette.DangerText, 20)

	local prodOrder = { "PhantomScare1", "PhantomScare5" }
	for idx, prodKey in ipairs(prodOrder) do
		local spec = Config.Products[prodKey]
		if not spec or spec.hiddenInStore then continue end
		local card = styleRowCard(scroll, 82, 20 + idx)

		local iconImg = Instance.new("ImageLabel")
		iconImg.Size = UDim2.fromOffset(48, 48)
		iconImg.Position = UDim2.new(0, 4, 0.5, 0)
		iconImg.AnchorPoint = Vector2.new(0, 0.5)
		iconImg.BackgroundTransparency = 1
		iconImg.Image = spec.icon
		iconImg.ImageColor3 = Color3.new(1, 1, 1)
		iconImg.ScaleType = Enum.ScaleType.Fit
		iconImg.ZIndex = 23
		iconImg.Parent = card

		local titleLbl = Instance.new("TextLabel")
		titleLbl.Position = UDim2.new(0, 64, 0, 0)
		titleLbl.Size = UDim2.new(1, -246, 0, 22)
		titleLbl.BackgroundTransparency = 1
		titleLbl.Text = string.upper(spec.name)
		titleLbl.TextXAlignment = Enum.TextXAlignment.Left
		titleLbl.TextTruncate = Enum.TextTruncate.AtEnd
		titleLbl.ZIndex = 23
		titleLbl.Parent = card
		UiTheme.ApplyHeader(titleLbl, 16, UiTheme.Palette.Bone)

		local descLbl = Instance.new("TextLabel")
		descLbl.Position = UDim2.new(0, 64, 0, 24)
		descLbl.Size = UDim2.new(1, -246, 1, -24)
		descLbl.BackgroundTransparency = 1
		descLbl.Text = spec.description
		descLbl.TextWrapped = true
		descLbl.TextTruncate = Enum.TextTruncate.AtEnd
		descLbl.TextXAlignment = Enum.TextXAlignment.Left
		descLbl.TextYAlignment = Enum.TextYAlignment.Top
		descLbl.ZIndex = 23
		descLbl.Parent = card
		UiTheme.ApplyBody(descLbl, 13, UiTheme.Palette.Muted)

		local buyBtn = Instance.new("TextButton")
		buyBtn.Name = "Btn_BuyProduct_" .. prodKey
		buyBtn.AnchorPoint = Vector2.new(1, 0.5)
		buyBtn.Position = UDim2.new(1, 0, 0.5, 0)
		buyBtn.Size = UDim2.fromOffset(172, 44)
		buyBtn.Text = "LOADING..."
		buyBtn.TextSize = 14
		buyBtn.Active = false
		buyBtn.ZIndex = 24
		buyBtn.Parent = card
		UiTheme.ApplyButton(buyBtn, nil, {
			variant = "secondary",
			cornerRadius = 2,
			strokeColor = UiTheme.Palette.Stroke,
			fontFace = UiTheme.FontFaces.Mono,
			textColor = UiTheme.Palette.Muted,
		})

		fetchLivePriceAsync(Enum.InfoType.Product, spec.id, function(price)
			if not buyBtn.Parent then return end
			if price.available then
				buyBtn.Text = "BUY  " .. price.priceText
				buyBtn.Active = true
				UiTheme.ApplyButton(buyBtn, nil, {
					variant = "danger",
					cornerRadius = 2,
					fontFace = UiTheme.FontFaces.Mono,
				})
			else
				descLbl.Text = "Price unavailable. Try again later."
				descLbl.TextColor3 = UiTheme.Palette.DangerText
				buyBtn.Text = "UNAVAILABLE"
				buyBtn.Active = false
				UiTheme.ApplyButton(buyBtn, nil, {
					variant = "secondary",
					cornerRadius = 2,
					strokeColor = UiTheme.Palette.Stroke,
					fontFace = UiTheme.FontFaces.Mono,
					textColor = UiTheme.Palette.Muted,
				})
			end
		end)

		buyBtn.Activated:Connect(function()
			if not buyBtn.Active then return end
			AudioController.PlayUiClick(1.0)
			StoreActionRemote:FireServer("BuyProduct", prodKey)
		end)
	end
end

local function buildPhantomTab(scroll: ScrollingFrame)
	clearChildrenFrames(scroll)

	local tokens = tonumber(localPlayer:GetAttribute("PhantomTokens")) or 0
	local matchState = tostring(Shared:GetAttribute("MatchState") or "Lobby")
	local inMatch = (matchState == "Act1" or matchState == "Act2" or matchState == "Act3")
	setTabSummary(string.format("TOKENS: %d  |  COSMETIC HAUNT", tokens))

	local infoCard = styleRowCard(scroll, 72, 1)
	local infoTxt = Instance.new("TextLabel")
	infoTxt.Size = UDim2.new(1, -184, 1, 0)
	infoTxt.BackgroundTransparency = 1
	infoTxt.Text = "Send a cosmetic Phantom Scare to a living teammate while spectating, or another player in the lobby. Respects opt-out, Reduce Flashing, 90s cooldown, and 3 scares per round."
	infoTxt.TextWrapped = true
	infoTxt.TextXAlignment = Enum.TextXAlignment.Left
	infoTxt.ZIndex = 23
	infoTxt.Parent = infoCard
	UiTheme.ApplyBody(infoTxt, 13, UiTheme.Palette.Bone)

	local getTokBtn = Instance.new("TextButton")
	getTokBtn.Name = "Btn_GoToTokenStore"
	getTokBtn.AnchorPoint = Vector2.new(1, 0.5)
	getTokBtn.Position = UDim2.new(1, 0, 0.5, 0)
	getTokBtn.Size = UDim2.fromOffset(172, 44)
	getTokBtn.Text = string.format("TOKENS: %d  |  BUY", tokens)
	getTokBtn.TextSize = 14
	getTokBtn.ZIndex = 24
	getTokBtn.Parent = infoCard
	UiTheme.ApplyButton(getTokBtn, nil, {
		variant = "danger",
		cornerRadius = 2,
		fontFace = UiTheme.FontFaces.Mono,
	})

	getTokBtn.Activated:Connect(function()
		AudioController.PlayUiClick(1.0)
		StoreController.Open("PACKS")
	end)

	if lastFeedbackText ~= "" then
		local fbBanner = UiTheme.MakeBanner(scroll, lastFeedbackText, if lastFeedbackOk then "info" else "danger")
		fbBanner.Size = UDim2.new(1, -8, 0, 32)
		fbBanner.LayoutOrder = 2
		fbBanner.ZIndex = 22
	end

	addSectionHeader(scroll, "SELECT TARGET OPERATOR", UiTheme.Palette.DangerText, 3)

	local targets: { Player } = {}
	for _, p in ipairs(Players:GetPlayers()) do
		if p == localPlayer then continue end
		if p:GetAttribute("InMenu") == true then continue end
		if inMatch then
			if p:GetAttribute("InMatch") == true and p:GetAttribute("Alive") == true then
				table.insert(targets, p)
			end
		else
			if p:GetAttribute("InMatch") ~= true then
				table.insert(targets, p)
			end
		end
	end

	if #targets == 0 then
		local empty = styleRowCard(scroll, 68, 4)
		local emptyLbl = Instance.new("TextLabel")
		emptyLbl.Size = UDim2.fromScale(1, 1)
		emptyLbl.BackgroundTransparency = 1
		emptyLbl.Text = if inMatch
			then "No eligible living teammates to haunt right now."
			else "No other players in the lobby right now. Join with friends to test Phantom Scare."
		emptyLbl.TextWrapped = true
		emptyLbl.TextXAlignment = Enum.TextXAlignment.Left
		emptyLbl.ZIndex = 23
		emptyLbl.Parent = empty
		UiTheme.ApplyBody(emptyLbl, 14, UiTheme.Palette.Muted)
		return
	end

	for idx, target in ipairs(targets) do
		local card = styleRowCard(scroll, 64, 10 + idx)
		local allows = target:GetAttribute("AllowPlayerScares") ~= false

		local nm = Instance.new("TextLabel")
		nm.Position = UDim2.fromOffset(0, 2)
		nm.Size = UDim2.new(1, -186, 0, 22)
		nm.BackgroundTransparency = 1
		nm.Text = target.DisplayName
		nm.TextXAlignment = Enum.TextXAlignment.Left
		nm.TextTruncate = Enum.TextTruncate.AtEnd
		nm.ZIndex = 23
		nm.Parent = card
		UiTheme.ApplyHeader(nm, 16, UiTheme.Palette.Bone)

		local sub = Instance.new("TextLabel")
		sub.Position = UDim2.fromOffset(0, 25)
		sub.Size = UDim2.new(1, -186, 0, 20)
		sub.BackgroundTransparency = 1
		sub.Text = if allows then "Eligible for cosmetic Phantom Scare." else "Opted out of player scares in Settings."
		sub.TextXAlignment = Enum.TextXAlignment.Left
		sub.TextTruncate = Enum.TextTruncate.AtEnd
		sub.ZIndex = 23
		sub.Parent = card
		UiTheme.ApplyBody(sub, 13, if allows then UiTheme.Palette.Muted else UiTheme.Palette.DangerText)

		local sendBtn = Instance.new("TextButton")
		sendBtn.Name = "Btn_Haunt_" .. tostring(target.UserId)
		sendBtn.AnchorPoint = Vector2.new(1, 0.5)
		sendBtn.Position = UDim2.new(1, 0, 0.5, 0)
		sendBtn.Size = UDim2.fromOffset(172, 44)
		sendBtn.TextSize = 14
		sendBtn.ZIndex = 24
		sendBtn.Parent = card

		if not allows then
			sendBtn.Text = "OPTED OUT"
			sendBtn.Active = false
			UiTheme.ApplyButton(sendBtn, nil, {
				variant = "secondary",
				cornerRadius = 2,
				strokeColor = UiTheme.Palette.Stroke,
				fontFace = UiTheme.FontFaces.Button,
				textColor = UiTheme.Palette.Muted,
			})
		elseif tokens < 1 then
			sendBtn.Text = "NEED 1 TOKEN"
			sendBtn.Active = true
			UiTheme.ApplyButton(sendBtn, nil, {
				variant = "secondary",
				cornerRadius = 2,
				fontFace = UiTheme.FontFaces.Button,
				textColor = UiTheme.Palette.Bone,
				strokeColor = UiTheme.Palette.Stroke,
			})
			sendBtn.Activated:Connect(function()
				AudioController.PlayUiError()
				StoreController.Open("PACKS")
			end)
		else
			sendBtn.Text = "HAUNT (1 TOKEN)"
			sendBtn.Active = true
			UiTheme.ApplyButton(sendBtn, nil, {
				variant = "danger",
				cornerRadius = 2,
				fontFace = UiTheme.FontFaces.Button,
			})
			sendBtn.Activated:Connect(function()
				AudioController.PlayUiClick(0.9)
				PhantomScareRequestRemote:FireServer(target.UserId)
			end)
		end
	end
end

local function syncGamepadSelection(mode: UiTheme.InputMode?)
	if not storeGui or not isOpen then return end
	local inputMode = mode or UiTheme.GetPreferredInput()
	if inputMode == "Gamepad" then
		local modal = storeGui:FindFirstChild("StoreModal")
		local tabRow = if modal then modal:FindFirstChild("TabRow") else nil
		local activeBtn = if tabRow then tabRow:FindFirstChild("Tab_" .. activeTab) else nil
		local fallback = if modal then modal:FindFirstChild("Btn_Close", true) else nil
		local target = activeBtn or fallback
		if target and target:IsA("GuiObject") then
			pcall(function() GuiService.SelectedObject = target end)
		end
	else
		local sel = GuiService.SelectedObject
		if sel and sel:IsDescendantOf(storeGui) then
			pcall(function() GuiService.SelectedObject = nil end)
		end
	end
end

function StoreController.Refresh()
	if not storeGui or not isOpen then return end
	local modal = storeGui:FindFirstChild("StoreModal")
	if not modal then return end

	local topBar = modal:FindFirstChild("TopBar")
	local tokLbl = if topBar then topBar:FindFirstChild("TokenBadge") :: TextLabel? else nil
	if tokLbl then
		local tok = tonumber(localPlayer:GetAttribute("PhantomTokens")) or 0
		tokLbl.Text = string.format("PHANTOM TOKENS: %d", tok)
	end

	local tabRow = modal:FindFirstChild("TabRow")
	if tabRow then
		for _, tabName in ipairs({ "LOADOUT", "HEADGEAR", "STORE", "PHANTOM" }) do
			local tb = tabRow:FindFirstChild("Tab_" .. tabName) :: TextButton?
			if tb then
				local sel = (tabName == activeTab)
				local strokeCol = if sel
					then (if tabName == "PHANTOM" then UiTheme.Palette.Danger else UiTheme.Palette.Signal)
					else UiTheme.Palette.Stroke
				local textCol = if sel
					then (if tabName == "PHANTOM" then UiTheme.Palette.DangerText else UiTheme.Palette.Bone)
					else UiTheme.Palette.Muted
				UiTheme.ApplyButton(tb, nil, {
					variant = "secondary",
					cornerRadius = 2,
					strokeColor = strokeCol,
					textColor = textCol,
				})
				if sel then
					tb.BackgroundColor3 = UiTheme.Palette.PanelHi
					tb.BackgroundTransparency = 0.04
					tb:SetAttribute("RZ_BaseBgR", UiTheme.Palette.PanelHi.R)
					tb:SetAttribute("RZ_BaseBgG", UiTheme.Palette.PanelHi.G)
					tb:SetAttribute("RZ_BaseBgB", UiTheme.Palette.PanelHi.B)
					tb:SetAttribute("RZ_BaseTrans", 0.04)
				end
				local lbl = tb:FindFirstChild("Label") :: TextLabel?
				if lbl then
					lbl.FontFace = UiTheme.FontFaces.Button
					lbl.TextColor3 = textCol
				end
			end
		end
	end

	local scroll = modal:FindFirstChild("ContentScroll") :: ScrollingFrame?
	if not scroll then return end

	if activeTab == "LOADOUT" then
		buildFlashlightsTab(scroll)
	elseif activeTab == "HEADGEAR" then
		buildHeadgearTab(scroll)
	elseif activeTab == "STORE" then
		buildPacksTab(scroll)
	else
		buildPhantomTab(scroll)
	end
end

function StoreController.Open(tab: OpenTabArg?)
	if not storeGui then return end
	if tab == "PACKS" then
		activeTab = "STORE"
	elseif tab == "HEADGEAR" then
		activeTab = "HEADGEAR"
	elseif tab == "PHANTOM" then
		activeTab = "PHANTOM"
	else
		-- Both "STORE" (Shop button) and "LOADOUT" (Locker) land on Flashlights view
		activeTab = "LOADOUT"
	end
	isOpen = true
	storeGui.Enabled = true
	CursorController.PushUnlock("Store")
	StoreController.Refresh()
	syncGamepadSelection()
end

function StoreController.Close()
	isOpen = false
	CursorController.PopUnlock("Store")
	if storeGui then
		local sel = GuiService.SelectedObject
		if sel and sel:IsDescendantOf(storeGui) then
			pcall(function() GuiService.SelectedObject = nil end)
		end
		storeGui.Enabled = false
	end
end

function StoreController.IsOpen(): boolean
	return isOpen
end

function StoreController.Init()
	local playerGui = localPlayer:WaitForChild("PlayerGui")
	storeGui = playerGui:WaitForChild("StoreGui", 10) :: ScreenGui?
	if not storeGui then return end
	storeGui.Enabled = false

	UiTheme.ApplySelectionStyle(storeGui)

	local modal = storeGui:FindFirstChild("StoreModal")
	if modal and modal:IsA("Frame") then
		-- UiScaleController caps the modal to the space below the top bar on touch; ContentScroll scrolls.
		modal:SetAttribute("RZ_FitSafeArea", true)
		UiTheme.ApplyPanel(modal, {
			cornerRadius = 2,
			transparency = 0.06,
			strokeColor = UiTheme.Palette.Stroke,
		})
		local topAcc = modal:FindFirstChild("ModalTopAccent")
		if topAcc then topAcc:Destroy() end

		local closeBtn = modal:FindFirstChild("Btn_Close", true) :: TextButton?
		if closeBtn then
			closeBtn.Size = UDim2.fromOffset(44, 44)
			UiTheme.ApplyButton(closeBtn, nil, {
				variant = "danger",
				cornerRadius = 2,
				fontFace = UiTheme.FontFaces.Button,
			})
			closeBtn.Activated:Connect(function()
				AudioController.PlayUiClick(0.9)
				StoreController.Close()
			end)
		end

		local scroll = modal:FindFirstChild("ContentScroll")
		if scroll and scroll:IsA("ScrollingFrame") then
			local inset = scroll:FindFirstChildOfClass("UIPadding")
			if not inset then
				inset = Instance.new("UIPadding")
				inset.Parent = scroll
			end
			inset.PaddingTop = UDim.new(0, 4)
			inset.PaddingLeft = UDim.new(0, 2)
			inset.PaddingRight = UDim.new(0, 2)
			inset.PaddingBottom = UDim.new(0, 4)
		end

		local tabRow = modal:FindFirstChild("TabRow")
		if tabRow then
			for _, tabName in ipairs({ "LOADOUT", "HEADGEAR", "STORE", "PHANTOM" }) do
				local tb = tabRow:FindFirstChild("Tab_" .. tabName) :: TextButton?
				if tb then
					tb.Activated:Connect(function()
						AudioController.PlayUiClick(1.1)
						activeTab = tabName :: InternalTab
						StoreController.Refresh()
					end)
				end
			end
		end
	end

	OpenLoadoutPanelRemote.OnClientEvent:Connect(function()
		AudioController.PlayUiClick(1.0)
		StoreController.Open("LOADOUT")
	end)

	PhantomScareFeedbackRemote.OnClientEvent:Connect(function(payload: any)
		if typeof(payload) ~= "table" then return end
		lastFeedbackOk = payload.ok == true
		lastFeedbackText = tostring(payload.message or "")
		if lastFeedbackOk then
			AudioController.PlayOneShot("StaticBurst", 1.15, 0.55)
		else
			AudioController.PlayUiError()
		end
		if isOpen and activeTab == "PHANTOM" then
			StoreController.Refresh()
		end
	end)

	-- Live attribute reactivity: refresh open store/loadout/phantom panel immediately when server updates state
	for _, attr in ipairs({
		"PhantomTokens",
		"Pass_FlashlightSkins",
		"Pass_OperatorHeadgear",
		"Equipped_Flashlight",
		"Equipped_Headgear",
		"HideAvatarHeadgear",
	}) do
		localPlayer:GetAttributeChangedSignal(attr):Connect(function()
			if isOpen then
				StoreController.Refresh()
			end
		end)
	end

	Players.PlayerAdded:Connect(function()
		if isOpen and activeTab == "PHANTOM" then StoreController.Refresh() end
	end)
	Players.PlayerRemoving:Connect(function()
		if isOpen and activeTab == "PHANTOM" then StoreController.Refresh() end
	end)

	UiTheme.OnPreferredInputChanged(function(mode)
		syncGamepadSelection(mode)
	end, false)

	UserInputService.InputBegan:Connect(function(input, gp)
		if gp then return end
		if isOpen and (input.KeyCode == Enum.KeyCode.Backspace or input.KeyCode == Enum.KeyCode.ButtonB or input.KeyCode == Enum.KeyCode.Escape) then
			StoreController.Close()
		end
	end)
end

return StoreController
