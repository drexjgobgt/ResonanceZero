--!strict
-- StarterPlayerScripts.RZ_Client.StoreController
-- Controls StoreGui (FLASHLIGHTS, HEADGEAR, PACKS, and PHANTOM SCARE tabs).
-- Live prices strictly from MarketplaceService:GetProductInfoAsync (zero hard-coded prices, never displays a Robux balance).
-- Cosmetic-only passes & Phantom Scare tokens, Locker loadout equip, and target picker.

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

local function styleRowCard(parent: Instance, height: number, layoutOrder: number?): Frame
	local card = Instance.new("Frame")
	card.Size = UDim2.new(1, -10, 0, height)
	card.LayoutOrder = layoutOrder or 0
	card.ZIndex = 22
	card.Parent = parent
	UiTheme.ApplyPanel(card, {
		cornerRadius = 8,
		strokeColor = UiTheme.Palette.Stroke,
		strokeThickness = 1,
		transparency = 0.05,
	})

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 14)
	pad.PaddingRight = UDim.new(0, 14)
	pad.PaddingTop = UDim.new(0, 10)
	pad.PaddingBottom = UDim.new(0, 10)
	pad.Parent = card

	return card
end

local function addSectionHeader(parent: Instance, iconId: string, title: string, accent: Color3, layoutOrder: number?)
	local hdr = Instance.new("Frame")
	hdr.Size = UDim2.new(1, -10, 0, 30)
	hdr.BackgroundTransparency = 1
	hdr.LayoutOrder = layoutOrder or 0
	hdr.ZIndex = 22
	hdr.Parent = parent

	local ic = Instance.new("ImageLabel")
	ic.Size = UDim2.fromOffset(20, 20)
	ic.Position = UDim2.new(0, 0, 0.5, 0)
	ic.AnchorPoint = Vector2.new(0, 0.5)
	ic.BackgroundTransparency = 1
	ic.Image = iconId
	ic.ImageColor3 = Color3.new(1, 1, 1)
	ic.ScaleType = Enum.ScaleType.Fit
	ic.ZIndex = 23
	ic.Parent = hdr

	local lbl = Instance.new("TextLabel")
	lbl.Position = UDim2.new(0, 28, 0, 0)
	lbl.Size = UDim2.new(1, -28, 1, 0)
	lbl.BackgroundTransparency = 1
	lbl.Text = title
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.ZIndex = 23
	lbl.Parent = hdr
	UiTheme.ApplyHeader(lbl, 15, accent)

	local line = Instance.new("Frame")
	line.AnchorPoint = Vector2.new(0, 1)
	line.Position = UDim2.new(0, 0, 1, 0)
	line.Size = UDim2.new(1, 0, 0, 1)
	line.BackgroundColor3 = UiTheme.Palette.Stroke
	line.BackgroundTransparency = 0.25
	line.BorderSizePixel = 0
	line.ZIndex = 23
	line.Parent = hdr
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
	isRare: boolean,
	previewHeight: number
)
	local unlocked = ownsPass(passKey)
	local card = Instance.new("Frame")
	card.Name = "Card_" .. itemId
	card.LayoutOrder = order
	card.ZIndex = 23
	card.Parent = gridFrame
	UiTheme.ApplyPanel(card, {
		cornerRadius = 8,
		strokeColor = if isRare then UiTheme.Palette.Teal else UiTheme.Palette.Stroke,
		strokeThickness = if isRare then 1.5 else 1,
		transparency = 0.04,
	})

	local cp = Instance.new("UIPadding")
	cp.PaddingLeft = UDim.new(0, 12)
	cp.PaddingRight = UDim.new(0, 12)
	cp.PaddingTop = UDim.new(0, 12)
	cp.PaddingBottom = UDim.new(0, 12)
	cp.Parent = card

	local previewBox = Instance.new("Frame")
	previewBox.Name = "PreviewBox"
	previewBox.Position = UDim2.fromOffset(0, 0)
	previewBox.Size = UDim2.new(1, 0, 0, previewHeight)
	previewBox.ZIndex = 24
	previewBox.Parent = card
	UiTheme.ApplyPanel(previewBox, {
		bg = if isRare then Color3.fromRGB(14, 34, 40) else UiTheme.Palette.Bg,
		cornerRadius = 6,
		strokeColor = if isRare then UiTheme.Palette.Teal else UiTheme.Palette.Stroke,
		strokeTransparency = if isRare then 0.25 else 0.35,
		transparency = 0.04,
	})

	local iconSize = if previewHeight >= 140 then 88 else 76
	local img = Instance.new("ImageLabel")
	img.Name = "ItemIcon"
	img.AnchorPoint = Vector2.new(0.5, 0.5)
	img.Position = UDim2.fromScale(0.5, 0.52)
	img.Size = UDim2.fromOffset(iconSize, iconSize)
	img.BackgroundTransparency = 1
	img.Image = iconId
	img.ImageColor3 = Color3.new(1, 1, 1)
	img.ScaleType = Enum.ScaleType.Fit
	img.ZIndex = 25
	img.Parent = previewBox

	if isRare then
		local rareBadge = Instance.new("Frame")
		rareBadge.Name = "RareBadge"
		rareBadge.AnchorPoint = Vector2.new(1, 0)
		rareBadge.Position = UDim2.new(1, -8, 0, 8)
		rareBadge.Size = UDim2.fromOffset(74, 24)
		rareBadge.ZIndex = 26
		rareBadge.Parent = previewBox
		UiTheme.ApplyPanel(rareBadge, {
			bg = Color3.fromRGB(16, 40, 48),
			cornerRadius = 5,
			strokeColor = UiTheme.Palette.Teal,
			strokeThickness = 1,
			transparency = 0.05,
		})

		local rIcon = Instance.new("ImageLabel")
		rIcon.Name = "RareIcon"
		rIcon.AnchorPoint = Vector2.new(0, 0.5)
		rIcon.Position = UDim2.new(0, 6, 0.5, 0)
		rIcon.Size = UDim2.fromOffset(14, 14)
		rIcon.BackgroundTransparency = 1
		rIcon.Image = UiTheme.Icons.rare
		rIcon.ImageColor3 = Color3.new(1, 1, 1)
		rIcon.ScaleType = Enum.ScaleType.Fit
		rIcon.ZIndex = 27
		rIcon.Parent = rareBadge

		local rLbl = Instance.new("TextLabel")
		rLbl.Name = "RareLabel"
		rLbl.Position = UDim2.fromOffset(22, 0)
		rLbl.Size = UDim2.new(1, -26, 1, 0)
		rLbl.BackgroundTransparency = 1
		rLbl.Text = "RARE"
		rLbl.TextXAlignment = Enum.TextXAlignment.Left
		rLbl.ZIndex = 27
		rLbl.Parent = rareBadge
		UiTheme.ApplyHeader(rLbl, 11, UiTheme.Palette.Teal)
	end

	local titleLbl = Instance.new("TextLabel")
	titleLbl.Name = "Title"
	titleLbl.Position = UDim2.fromOffset(0, previewHeight + 10)
	titleLbl.Size = UDim2.new(1, 0, 0, 22)
	titleLbl.BackgroundTransparency = 1
	titleLbl.Text = displayTitle
	titleLbl.TextXAlignment = Enum.TextXAlignment.Center
	titleLbl.TextTruncate = Enum.TextTruncate.AtEnd
	titleLbl.ZIndex = 24
	titleLbl.Parent = card
	UiTheme.ApplyHeader(titleLbl, 15, if isRare then UiTheme.Palette.Teal else UiTheme.Palette.Bone)
	titleLbl.FontFace = UiTheme.FontFaces.HeaderHeavy

	local descLbl = Instance.new("TextLabel")
	descLbl.Name = "Desc"
	descLbl.Position = UDim2.fromOffset(0, previewHeight + 34)
	descLbl.Size = UDim2.new(1, 0, 0, 34)
	descLbl.BackgroundTransparency = 1
	descLbl.Text = description
	descLbl.TextWrapped = true
	descLbl.TextXAlignment = Enum.TextXAlignment.Center
	descLbl.TextYAlignment = Enum.TextYAlignment.Top
	descLbl.ZIndex = 24
	descLbl.Parent = card
	UiTheme.ApplyBody(descLbl, 13, UiTheme.Palette.Muted)

	-- Status pill (FREE / IN PACK / OWNED)
	local pillText = if passKey == nil then "FREE" elseif unlocked then "OWNED" else "IN PACK"
	local pill = Instance.new("Frame")
	pill.Name = "StatusPill"
	pill.AnchorPoint = Vector2.new(0.5, 1)
	pill.Position = UDim2.new(0.5, 0, 1, -48)
	pill.Size = UDim2.fromOffset(118, 28)
	pill.ZIndex = 24
	pill.Parent = card
	UiTheme.ApplyPanel(pill, {
		bg = UiTheme.Palette.Bg,
		cornerRadius = 6,
		strokeColor = if (passKey ~= nil and unlocked) then UiTheme.Palette.Teal else UiTheme.Palette.Stroke,
		strokeTransparency = if (passKey ~= nil and unlocked) then 0.35 else 0,
		transparency = 0.05,
	})

	local pIcon = Instance.new("ImageLabel")
	pIcon.Name = "PillIcon"
	pIcon.AnchorPoint = Vector2.new(0, 0.5)
	pIcon.Position = UDim2.new(0, 12, 0.5, 0)
	pIcon.Size = UDim2.fromOffset(16, 16)
	pIcon.BackgroundTransparency = 1
	pIcon.Image = UiTheme.Icons.credit
	pIcon.ImageColor3 = Color3.new(1, 1, 1)
	pIcon.ScaleType = Enum.ScaleType.Fit
	pIcon.ZIndex = 25
	pIcon.Parent = pill

	local pLbl = Instance.new("TextLabel")
	pLbl.Name = "PillLabel"
	pLbl.Position = UDim2.fromOffset(32, 0)
	pLbl.Size = UDim2.new(1, -38, 1, 0)
	pLbl.BackgroundTransparency = 1
	pLbl.Text = pillText
	pLbl.TextXAlignment = Enum.TextXAlignment.Left
	pLbl.ZIndex = 25
	pLbl.Parent = pill
	UiTheme.ApplyMono(pLbl, 12, if (passKey ~= nil and unlocked) then UiTheme.Palette.Teal else UiTheme.Palette.Bone)

	local actBtn = Instance.new("TextButton")
	actBtn.Name = "Btn_Equip_" .. itemId
	actBtn.AnchorPoint = Vector2.new(0.5, 1)
	actBtn.Position = UDim2.new(0.5, 0, 1, -2)
	actBtn.Size = UDim2.new(1, 0, 0, 38)
	actBtn.TextSize = 14
	actBtn.ZIndex = 25
	actBtn.Parent = card

	if isEquipped then
		actBtn.Text = "EQUIPPED"
		actBtn.Active = false
		UiTheme.ApplyButton(actBtn, nil, {
			variant = "secondary",
			cornerRadius = 6,
			fontFace = UiTheme.FontFaces.Button,
			textColor = UiTheme.Palette.Teal,
			strokeColor = UiTheme.Palette.Teal,
		})
	elseif unlocked then
		actBtn.Text = "EQUIP"
		actBtn.Active = true
		UiTheme.ApplyButton(actBtn, nil, {
			variant = "primary",
			cornerRadius = 6,
			fontFace = UiTheme.FontFaces.Button,
		})
		actBtn.Activated:Connect(function()
			AudioController.PlayUiClick(1.1)
			EquipCosmeticRemote:FireServer(category, itemId)
		end)
	else
		local passSpec = Config.Passes[passKey :: string]
		actBtn.Text = "UNLOCK"
		actBtn.Active = false
		UiTheme.ApplyButton(actBtn, nil, {
			variant = if isRare then "primary" else "secondary",
			cornerRadius = 6,
			fontFace = UiTheme.FontFaces.Button,
		})

		if passSpec then
			fetchLivePriceAsync(Enum.InfoType.GamePass, passSpec.id, function(price)
				if not actBtn.Parent then return end
				if ownsPass(passKey) then
					StoreController.Refresh()
					return
				end
				if price.available then
					actBtn.Text = "UNLOCK"
					actBtn.Active = true
					UiTheme.ApplyButton(actBtn, nil, {
						variant = if isRare then "primary" else "secondary",
						cornerRadius = 6,
						fontFace = UiTheme.FontFaces.Button,
					})
				else
					actBtn.Text = "UNAVAILABLE"
					actBtn.Active = false
					UiTheme.ApplyButton(actBtn, nil, {
						variant = "secondary",
						cornerRadius = 6,
						fontFace = UiTheme.FontFaces.Button,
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
	setTabSummary(if ownsFlPack then "4 OF 4 UNLOCKED · SKINS PACK OWNED" else "1 FREE · 3 IN SKINS PACK")

	local gridFrame = Instance.new("Frame")
	gridFrame.Name = "FlashlightsGrid"
	gridFrame.LayoutOrder = 1
	gridFrame.Size = UDim2.new(1, -10, 0, 342)
	gridFrame.AutomaticSize = Enum.AutomaticSize.Y
	gridFrame.BackgroundTransparency = 1
	gridFrame.ZIndex = 22
	gridFrame.Parent = scroll

	local gridLayout = Instance.new("UIGridLayout")
	gridLayout.CellSize = UDim2.new(0.25, -9, 0, 336)
	gridLayout.CellPadding = UDim2.fromOffset(12, 12)
	gridLayout.SortOrder = Enum.SortOrder.LayoutOrder
	gridLayout.FillDirectionMaxCells = 4
	gridLayout.Parent = gridFrame

	-- Display in render order (Standard, Vintage, Military, Echo-Touched) while preserving any future Config entries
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
			item.id == "FL_EchoTouched",
			146
		)
	end
end

local function buildHeadgearTab(scroll: ScrollingFrame)
	clearChildrenFrames(scroll)

	local equippedHg = tostring(localPlayer:GetAttribute("Equipped_Headgear") or "None")
	local hideOwn = localPlayer:GetAttribute("HideAvatarHeadgear") ~= false
	local ownsHgPack = ownsPass("OperatorHeadgear")
	setTabSummary(if ownsHgPack then "3 OF 3 UNLOCKED · HEADGEAR PACK OWNED" else "1 FREE · 2 IN HEADGEAR PACK")

	local gridFrame = Instance.new("Frame")
	gridFrame.Name = "HeadgearGrid"
	gridFrame.LayoutOrder = 1
	gridFrame.Size = UDim2.new(1, -10, 0, 294)
	gridFrame.AutomaticSize = Enum.AutomaticSize.Y
	gridFrame.BackgroundTransparency = 1
	gridFrame.ZIndex = 22
	gridFrame.Parent = scroll

	local gridLayout = Instance.new("UIGridLayout")
	gridLayout.CellSize = UDim2.new(0.333, -8, 0, 290)
	gridLayout.CellPadding = UDim2.fromOffset(12, 12)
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
			false,
			112
		)
	end

	-- Option to hide conflicting avatar hat/face accessories
	local optCard = styleRowCard(scroll, 58, 2)
	local optLbl = Instance.new("TextLabel")
	optLbl.Position = UDim2.fromOffset(0, 0)
	optLbl.Size = UDim2.new(1, -142, 1, 0)
	optLbl.BackgroundTransparency = 1
	optLbl.Text = "Hide overlapping Roblox avatar hats & face accessories while headgear is equipped"
	optLbl.TextWrapped = true
	optLbl.TextXAlignment = Enum.TextXAlignment.Left
	optLbl.ZIndex = 23
	optLbl.Parent = optCard
	UiTheme.ApplyBody(optLbl, 14, UiTheme.Palette.Bone)

	local optBtn = Instance.new("TextButton")
	optBtn.Name = "Btn_ToggleHideAvatarHeadgear"
	optBtn.AnchorPoint = Vector2.new(1, 0.5)
	optBtn.Position = UDim2.new(1, 0, 0.5, 0)
	optBtn.Size = UDim2.fromOffset(126, 40)
	optBtn.Text = if hideOwn then "HIDE: ON" else "HIDE: OFF"
	optBtn.TextSize = 14
	optBtn.ZIndex = 24
	optBtn.Parent = optCard
	UiTheme.ApplyButton(optBtn, nil, {
		variant = if hideOwn then "primary" else "secondary",
		cornerRadius = 6,
		fontFace = UiTheme.FontFaces.Button,
	})

	optBtn.Activated:Connect(function()
		AudioController.PlayUiClick(1.05)
		local nextVal = not (localPlayer:GetAttribute("HideAvatarHeadgear") ~= false)
		EquipCosmeticRemote:FireServer("hideAvatarHeadgear", if nextVal then "true" else "false")
	end)
end

local function buildPacksTab(scroll: ScrollingFrame)
	clearChildrenFrames(scroll)
	setTabSummary("COSMETIC ONLY · LIVE PRICES")

	local banner = UiTheme.MakeBanner(scroll, "COSMETIC ONLY: NO PAY-TO-WIN ADVANTAGES. NO RANDOM CRATES OR GACHA.", "info")
	banner.Size = UDim2.new(1, -10, 0, 32)
	banner.LayoutOrder = 1
	banner.ZIndex = 22

	-- Section 1: Cosmetic Game Passes
	addSectionHeader(scroll, UiTheme.Icons.shop, "COSMETIC SKIN PASSES (PERMANENT)", UiTheme.Palette.Teal, 2)

	local passOrder = { "FlashlightSkins", "OperatorHeadgear" }
	for idx, passKey in ipairs(passOrder) do
		local spec = Config.Passes[passKey]
		if not spec then continue end
		local card = styleRowCard(scroll, 86, 10 + idx)
		local isOwned = ownsPass(passKey)

		local iconBox = Instance.new("Frame")
		iconBox.AnchorPoint = Vector2.new(0, 0.5)
		iconBox.Position = UDim2.new(0, 0, 0.5, 0)
		iconBox.Size = UDim2.fromOffset(64, 64)
		iconBox.ZIndex = 23
		iconBox.Parent = card
		UiTheme.ApplyPanel(iconBox, {
			bg = UiTheme.Palette.Bg,
			cornerRadius = 6,
			strokeColor = UiTheme.Palette.Stroke,
			transparency = 0.05,
		})

		local iconImg = Instance.new("ImageLabel")
		iconImg.Size = UDim2.fromOffset(52, 52)
		iconImg.Position = UDim2.fromScale(0.5, 0.5)
		iconImg.AnchorPoint = Vector2.new(0.5, 0.5)
		iconImg.BackgroundTransparency = 1
		iconImg.Image = spec.icon
		iconImg.ImageColor3 = Color3.new(1, 1, 1)
		iconImg.ScaleType = Enum.ScaleType.Fit
		iconImg.ZIndex = 24
		iconImg.Parent = iconBox

		local titleLbl = Instance.new("TextLabel")
		titleLbl.Position = UDim2.new(0, 78, 0, 2)
		titleLbl.Size = UDim2.new(1, -256, 0, 24)
		titleLbl.BackgroundTransparency = 1
		titleLbl.Text = string.upper(spec.name)
		titleLbl.TextXAlignment = Enum.TextXAlignment.Left
		titleLbl.TextTruncate = Enum.TextTruncate.AtEnd
		titleLbl.ZIndex = 23
		titleLbl.Parent = card
		UiTheme.ApplyHeader(titleLbl, 17, UiTheme.Palette.Bone)

		local descLbl = Instance.new("TextLabel")
		descLbl.Position = UDim2.new(0, 78, 0, 28)
		descLbl.Size = UDim2.new(1, -256, 1, -28)
		descLbl.BackgroundTransparency = 1
		descLbl.Text = spec.description
		descLbl.TextWrapped = true
		descLbl.TextXAlignment = Enum.TextXAlignment.Left
		descLbl.TextYAlignment = Enum.TextYAlignment.Top
		descLbl.ZIndex = 23
		descLbl.Parent = card
		UiTheme.ApplyBody(descLbl, 13, UiTheme.Palette.Muted)

		local buyBtn = Instance.new("TextButton")
		buyBtn.Name = "Btn_BuyPass_" .. passKey
		buyBtn.AnchorPoint = Vector2.new(1, 0.5)
		buyBtn.Position = UDim2.new(1, 0, 0.5, 0)
		buyBtn.Size = UDim2.fromOffset(164, 44)
		buyBtn.TextSize = 15
		buyBtn.ZIndex = 24
		buyBtn.Parent = card

		if isOwned then
			buyBtn.Text = "OWNED"
			buyBtn.Active = false
			UiTheme.ApplyButton(buyBtn, nil, {
				variant = "secondary",
				cornerRadius = 6,
				fontFace = UiTheme.FontFaces.Button,
				textColor = UiTheme.Palette.Teal,
				strokeColor = UiTheme.Palette.Teal,
			})
		else
			buyBtn.Text = "LOADING..."
			buyBtn.Active = false
			UiTheme.ApplyButton(buyBtn, nil, {
				variant = "secondary",
				cornerRadius = 6,
				fontFace = UiTheme.FontFaces.Mono,
				textColor = UiTheme.Palette.Muted,
			})

			fetchLivePriceAsync(Enum.InfoType.GamePass, spec.id, function(price)
				if not buyBtn.Parent then return end
				if ownsPass(passKey) then
					buyBtn.Text = "OWNED"
					buyBtn.Active = false
					UiTheme.ApplyButton(buyBtn, nil, {
						variant = "secondary",
						cornerRadius = 6,
						fontFace = UiTheme.FontFaces.Button,
						textColor = UiTheme.Palette.Teal,
						strokeColor = UiTheme.Palette.Teal,
					})
					return
				end
				if price.available then
					buyBtn.Text = "BUY  " .. price.priceText
					buyBtn.Active = true
					UiTheme.ApplyButton(buyBtn, nil, {
						variant = "primary",
						cornerRadius = 6,
						fontFace = UiTheme.FontFaces.Mono,
					})
				else
					buyBtn.Text = "Price unavailable"
					buyBtn.Active = false
					UiTheme.ApplyButton(buyBtn, nil, {
						variant = "secondary",
						cornerRadius = 6,
						fontFace = UiTheme.FontFaces.Body,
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

	-- Section 2: Phantom Scare Developer Products
	addSectionHeader(scroll, Config.Icons.Ghost, "PHANTOM SCARE TOKENS (CONSUMABLE)", UiTheme.Palette.Crimson, 20)

	local prodOrder = { "PhantomScare1", "PhantomScare5" }
	for idx, prodKey in ipairs(prodOrder) do
		local spec = Config.Products[prodKey]
		if not spec then continue end
		local card = styleRowCard(scroll, 86, 20 + idx)

		local iconBox = Instance.new("Frame")
		iconBox.AnchorPoint = Vector2.new(0, 0.5)
		iconBox.Position = UDim2.new(0, 0, 0.5, 0)
		iconBox.Size = UDim2.fromOffset(64, 64)
		iconBox.ZIndex = 23
		iconBox.Parent = card
		UiTheme.ApplyPanel(iconBox, {
			bg = UiTheme.Palette.Bg,
			cornerRadius = 6,
			strokeColor = UiTheme.Palette.Stroke,
			transparency = 0.05,
		})

		local iconImg = Instance.new("ImageLabel")
		iconImg.Size = UDim2.fromOffset(52, 52)
		iconImg.Position = UDim2.fromScale(0.5, 0.5)
		iconImg.AnchorPoint = Vector2.new(0.5, 0.5)
		iconImg.BackgroundTransparency = 1
		iconImg.Image = spec.icon
		iconImg.ImageColor3 = Color3.new(1, 1, 1)
		iconImg.ScaleType = Enum.ScaleType.Fit
		iconImg.ZIndex = 24
		iconImg.Parent = iconBox

		local titleLbl = Instance.new("TextLabel")
		titleLbl.Position = UDim2.new(0, 78, 0, 2)
		titleLbl.Size = UDim2.new(1, -256, 0, 24)
		titleLbl.BackgroundTransparency = 1
		titleLbl.Text = string.upper(spec.name)
		titleLbl.TextXAlignment = Enum.TextXAlignment.Left
		titleLbl.TextTruncate = Enum.TextTruncate.AtEnd
		titleLbl.ZIndex = 23
		titleLbl.Parent = card
		UiTheme.ApplyHeader(titleLbl, 17, UiTheme.Palette.Bone)

		local descLbl = Instance.new("TextLabel")
		descLbl.Position = UDim2.new(0, 78, 0, 28)
		descLbl.Size = UDim2.new(1, -256, 1, -28)
		descLbl.BackgroundTransparency = 1
		descLbl.Text = spec.description
		descLbl.TextWrapped = true
		descLbl.TextXAlignment = Enum.TextXAlignment.Left
		descLbl.TextYAlignment = Enum.TextYAlignment.Top
		descLbl.ZIndex = 23
		descLbl.Parent = card
		UiTheme.ApplyBody(descLbl, 13, UiTheme.Palette.Muted)

		local buyBtn = Instance.new("TextButton")
		buyBtn.Name = "Btn_BuyProduct_" .. prodKey
		buyBtn.AnchorPoint = Vector2.new(1, 0.5)
		buyBtn.Position = UDim2.new(1, 0, 0.5, 0)
		buyBtn.Size = UDim2.fromOffset(164, 44)
		buyBtn.Text = "LOADING..."
		buyBtn.TextSize = 15
		buyBtn.Active = false
		buyBtn.ZIndex = 24
		buyBtn.Parent = card
		UiTheme.ApplyButton(buyBtn, nil, {
			variant = "secondary",
			cornerRadius = 6,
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
					cornerRadius = 6,
					fontFace = UiTheme.FontFaces.Mono,
				})
			else
				buyBtn.Text = "Price unavailable"
				buyBtn.Active = false
				UiTheme.ApplyButton(buyBtn, nil, {
					variant = "secondary",
					cornerRadius = 6,
					fontFace = UiTheme.FontFaces.Body,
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
	setTabSummary(string.format("TOKENS: %d · COSMETIC HAUNT", tokens))

	local infoCard = styleRowCard(scroll, 76, 1)
	local infoTxt = Instance.new("TextLabel")
	infoTxt.Size = UDim2.new(1, -180, 1, 0)
	infoTxt.BackgroundTransparency = 1
	infoTxt.Text = "Send a cosmetic Phantom Scare to a living teammate while spectating, or another player in the Lobby. Respects opt-out, Reduce Flashing, 90s cooldown, and 3 scares per round. Your name is shown afterwards."
	infoTxt.TextWrapped = true
	infoTxt.TextXAlignment = Enum.TextXAlignment.Left
	infoTxt.ZIndex = 23
	infoTxt.Parent = infoCard
	UiTheme.ApplyBody(infoTxt, 13, UiTheme.Palette.Bone)

	local getTokBtn = Instance.new("TextButton")
	getTokBtn.Name = "Btn_GoToTokenStore"
	getTokBtn.AnchorPoint = Vector2.new(1, 0.5)
	getTokBtn.Position = UDim2.new(1, 0, 0.5, 0)
	getTokBtn.Size = UDim2.fromOffset(164, 44)
	getTokBtn.Text = string.format("TOKENS: %d  |  BUY", tokens)
	getTokBtn.TextSize = 14
	getTokBtn.ZIndex = 24
	getTokBtn.Parent = infoCard
	UiTheme.ApplyButton(getTokBtn, nil, {
		variant = "danger",
		cornerRadius = 6,
		fontFace = UiTheme.FontFaces.Button,
	})

	getTokBtn.Activated:Connect(function()
		AudioController.PlayUiClick(1.0)
		StoreController.Open("PACKS")
	end)

	if lastFeedbackText ~= "" then
		local fbBanner = UiTheme.MakeBanner(scroll, lastFeedbackText, if lastFeedbackOk then "info" else "danger")
		fbBanner.Size = UDim2.new(1, -10, 0, 32)
		fbBanner.LayoutOrder = 2
		fbBanner.ZIndex = 22
	end

	addSectionHeader(scroll, Config.Icons.Ghost, "SELECT TARGET OPERATOR", UiTheme.Palette.Crimson, 3)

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
		local empty = styleRowCard(scroll, 74, 4)
		local emptyLbl = Instance.new("TextLabel")
		emptyLbl.Size = UDim2.fromScale(1, 1)
		emptyLbl.BackgroundTransparency = 1
		emptyLbl.Text = if inMatch
			then "NO ELIGIBLE LIVING TEAMMATES TO HAUNT RIGHT NOW."
			else "NO OTHER PLAYERS IN THE LOBBY RIGHT NOW. JOIN WITH FRIENDS TO TEST PHANTOM SCARE."
		emptyLbl.TextWrapped = true
		emptyLbl.ZIndex = 23
		emptyLbl.Parent = empty
		UiTheme.ApplyBody(emptyLbl, 14, UiTheme.Palette.Muted)
		return
	end

	for idx, target in ipairs(targets) do
		local card = styleRowCard(scroll, 66, 10 + idx)
		local allows = target:GetAttribute("AllowPlayerScares") ~= false

		local nm = Instance.new("TextLabel")
		nm.Position = UDim2.fromOffset(0, 2)
		nm.Size = UDim2.new(1, -190, 0, 24)
		nm.BackgroundTransparency = 1
		nm.Text = target.DisplayName
		nm.TextXAlignment = Enum.TextXAlignment.Left
		nm.TextTruncate = Enum.TextTruncate.AtEnd
		nm.ZIndex = 23
		nm.Parent = card
		UiTheme.ApplyHeader(nm, 17, UiTheme.Palette.Bone)

		local sub = Instance.new("TextLabel")
		sub.Position = UDim2.fromOffset(0, 26)
		sub.Size = UDim2.new(1, -190, 0, 20)
		sub.BackgroundTransparency = 1
		sub.Text = if allows then "Eligible for cosmetic Phantom Scare" else "Opted out of player scares in Settings"
		sub.TextXAlignment = Enum.TextXAlignment.Left
		sub.ZIndex = 23
		sub.Parent = card
		UiTheme.ApplyBody(sub, 13, if allows then UiTheme.Palette.Muted else UiTheme.Palette.Crimson)

		local sendBtn = Instance.new("TextButton")
		sendBtn.Name = "Btn_Haunt_" .. tostring(target.UserId)
		sendBtn.AnchorPoint = Vector2.new(1, 0.5)
		sendBtn.Position = UDim2.new(1, 0, 0.5, 0)
		sendBtn.Size = UDim2.fromOffset(172, 42)
		sendBtn.TextSize = 14
		sendBtn.ZIndex = 24
		sendBtn.Parent = card

		if not allows then
			sendBtn.Text = "OPTED OUT"
			sendBtn.Active = false
			UiTheme.ApplyButton(sendBtn, nil, {
				variant = "secondary",
				cornerRadius = 6,
				fontFace = UiTheme.FontFaces.Button,
				textColor = UiTheme.Palette.Muted,
			})
		elseif tokens < 1 then
			sendBtn.Text = "NEED 1 TOKEN"
			sendBtn.Active = true
			UiTheme.ApplyButton(sendBtn, nil, {
				variant = "secondary",
				cornerRadius = 6,
				fontFace = UiTheme.FontFaces.Button,
				textColor = UiTheme.Palette.Amber,
				strokeColor = UiTheme.Palette.Amber,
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
				cornerRadius = 6,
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
		local closeBtn = if modal then modal:FindFirstChild("Btn_Close", true) else nil
		if closeBtn and closeBtn:IsA("GuiObject") then
			pcall(function() GuiService.SelectedObject = closeBtn end)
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
				local activeVariant: UiTheme.ButtonVariant = if tabName == "PHANTOM" then "danger" else "primary"
				UiTheme.ApplyButton(tb, nil, {
					variant = if sel then activeVariant else "secondary",
					cornerRadius = 6,
				})
				local lbl = tb:FindFirstChild("Label") :: TextLabel?
				if lbl then
					lbl.FontFace = UiTheme.FontFaces.Button
					lbl.TextColor3 = tb.TextColor3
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
		-- Both "STORE" (Shop button) and "LOADOUT" (Locker) land on the primary Flashlights Shop view matching the render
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

	local modal = storeGui:FindFirstChild("StoreModal")
	if modal then
		local closeBtn = modal:FindFirstChild("Btn_Close", true) :: TextButton?
		if closeBtn then
			UiTheme.ApplyButton(closeBtn, nil, {
				variant = "danger",
				cornerRadius = 6,
				fontFace = UiTheme.FontFaces.Button,
			})
			closeBtn.Activated:Connect(function()
				AudioController.PlayUiClick(0.9)
				StoreController.Close()
			end)
		end

		-- Inset the scroll content so card strokes and the selected-card glow are not clipped at the edges
		local scroll = modal:FindFirstChild("ContentScroll")
		if scroll and scroll:IsA("ScrollingFrame") then
			local inset = scroll:FindFirstChildOfClass("UIPadding")
			if not inset then
				inset = Instance.new("UIPadding")
				inset.Parent = scroll
			end
			inset.PaddingTop = UDim.new(0, math.max(inset.PaddingTop.Offset, 6))
			inset.PaddingLeft = UDim.new(0, math.max(inset.PaddingLeft.Offset, 4))
			inset.PaddingRight = UDim.new(0, math.max(inset.PaddingRight.Offset, 4))
			inset.PaddingBottom = UDim.new(0, math.max(inset.PaddingBottom.Offset, 6))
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
