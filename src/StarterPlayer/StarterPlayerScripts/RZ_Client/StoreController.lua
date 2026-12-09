--!strict
-- StarterPlayerScripts.RZ_Client.StoreController
-- Controls StoreGui (STORE, LOADOUT, and PHANTOM SCARE tabs).
-- Live prices strictly from MarketplaceService:GetProductInfoAsync (zero hard-coded prices).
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

local localPlayer = Players.LocalPlayer
local storeGui: ScreenGui? = nil
local isOpen = false
local activeTab: "STORE" | "LOADOUT" | "PHANTOM" = "STORE"

type PriceEntry = {
	loaded: boolean,
	available: boolean,
	priceText: string,
}

local priceCache: { [string]: PriceEntry } = {}
local lastFeedbackText = ""
local lastFeedbackOk = true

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

local function styleCardFrame(parent: Instance, height: number): Frame
	local card = Instance.new("Frame")
	card.Size = UDim2.new(1, -10, 0, height)
	card.ZIndex = 22
	card.Parent = parent
	UiTheme.ApplyPanel(card, {
		accent = UiTheme.Palette.BorderMuted,
		bg = UiTheme.Palette.BgPanel,
		transparency = 0.08,
		withScratches = true,
		strokeThickness = 1.2,
	})

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 12)
	pad.PaddingRight = UDim.new(0, 12)
	pad.PaddingTop = UDim.new(0, 10)
	pad.PaddingBottom = UDim.new(0, 10)
	pad.Parent = card

	return card
end

local function addSectionHeader(parent: Instance, iconId: string, title: string, accent: Color3)
	local hdr = Instance.new("Frame")
	hdr.Size = UDim2.new(1, -10, 0, 32)
	hdr.BackgroundTransparency = 1
	hdr.ZIndex = 22
	hdr.Parent = parent

	local ic = Instance.new("ImageLabel")
	ic.Size = UDim2.fromOffset(22, 22)
	ic.Position = UDim2.new(0, 0, 0.5, 0)
	ic.AnchorPoint = Vector2.new(0, 0.5)
	ic.BackgroundTransparency = 1
	ic.Image = iconId
	ic.ImageColor3 = accent
	ic.ScaleType = Enum.ScaleType.Fit
	ic.ZIndex = 23
	ic.Parent = hdr

	local lbl = Instance.new("TextLabel")
	lbl.Position = UDim2.new(0, 30, 0, 0)
	lbl.Size = UDim2.new(1, -30, 1, 0)
	lbl.BackgroundTransparency = 1
	lbl.Font = Enum.Font.Oswald
	lbl.Text = title
	lbl.TextColor3 = accent
	lbl.TextSize = 20
	lbl.TextXAlignment = Enum.TextXAlignment.Left
	lbl.ZIndex = 23
	lbl.Parent = hdr

	local line = Instance.new("Frame")
	line.AnchorPoint = Vector2.new(0, 1)
	line.Position = UDim2.new(0, 0, 1, 0)
	line.Size = UDim2.new(1, 0, 0, 1)
	line.BackgroundColor3 = accent
	line.BackgroundTransparency = 0.65
	line.BorderSizePixel = 0
	line.ZIndex = 23
	line.Parent = hdr
end

local function buildStoreTab(scroll: ScrollingFrame)
	clearChildrenFrames(scroll)

	local note = Instance.new("TextLabel")
	note.Size = UDim2.new(1, -10, 0, 28)
	note.BackgroundTransparency = 1
	note.Font = Enum.Font.SpecialElite
	note.Text = "COSMETIC ONLY: NO PAY-TO-WIN ADVANTAGES. NO RANDOM CRATES OR GACHA."
	note.TextColor3 = Config.Colors.BoneMuted
	note.TextSize = 14
	note.TextWrapped = true
	note.TextXAlignment = Enum.TextXAlignment.Left
	note.ZIndex = 22
	note.Parent = scroll

	-- Section 1: Cosmetic Game Passes
	addSectionHeader(scroll, Config.Icons.Skins, "COSMETIC SKIN PASSES (PERMANENT)", Config.Colors.CyanZero)

	local passOrder = { "FlashlightSkins", "OperatorHeadgear" }
	for _, passKey in ipairs(passOrder) do
		local spec = Config.Passes[passKey]
		if not spec then continue end
		local card = styleCardFrame(scroll, 92)
		local isOwned = ownsPass(passKey)

		local iconImg = Instance.new("ImageLabel")
		iconImg.Size = UDim2.fromOffset(68, 68)
		iconImg.Position = UDim2.new(0, 0, 0.5, 0)
		iconImg.AnchorPoint = Vector2.new(0, 0.5)
		iconImg.BackgroundTransparency = 1
		iconImg.Image = spec.icon
		iconImg.ScaleType = Enum.ScaleType.Fit
		iconImg.ZIndex = 23
		iconImg.Parent = card

		local titleLbl = Instance.new("TextLabel")
		titleLbl.Position = UDim2.new(0, 80, 0, 0)
		titleLbl.Size = UDim2.new(1, -248, 0, 26)
		titleLbl.BackgroundTransparency = 1
		titleLbl.Font = Enum.Font.Oswald
		titleLbl.Text = string.upper(spec.name)
		titleLbl.TextColor3 = Config.Colors.BoneWhite
		titleLbl.TextSize = 20
		titleLbl.TextXAlignment = Enum.TextXAlignment.Left
		titleLbl.ZIndex = 23
		titleLbl.Parent = card

		local descLbl = Instance.new("TextLabel")
		descLbl.Position = UDim2.new(0, 80, 0, 28)
		descLbl.Size = UDim2.new(1, -248, 1, -28)
		descLbl.BackgroundTransparency = 1
		descLbl.Font = Enum.Font.Arimo
		descLbl.Text = spec.description
		descLbl.TextColor3 = Config.Colors.BoneMuted
		descLbl.TextSize = 14
		descLbl.TextWrapped = true
		descLbl.TextXAlignment = Enum.TextXAlignment.Left
		descLbl.TextYAlignment = Enum.TextYAlignment.Top
		descLbl.ZIndex = 23
		descLbl.Parent = card

		local buyBtn = Instance.new("TextButton")
		buyBtn.Name = "Btn_BuyPass_" .. passKey
		buyBtn.AnchorPoint = Vector2.new(1, 0.5)
		buyBtn.Position = UDim2.new(1, 0, 0.5, 0)
		buyBtn.Size = UDim2.fromOffset(156, 48)
		buyBtn.BorderSizePixel = 0
		buyBtn.Font = Enum.Font.Oswald
		buyBtn.TextSize = 18
		buyBtn.ZIndex = 24
		buyBtn.Parent = card

		local bStroke = Instance.new("UIStroke")
		bStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		bStroke.Thickness = 1.5
		bStroke.Parent = buyBtn

		if isOwned then
			buyBtn.Text = "OWNED"
			buyBtn.BackgroundColor3 = Config.Colors.InkPanel
			buyBtn.TextColor3 = Config.Colors.CyanZero
			buyBtn.Active = false
			buyBtn.AutoButtonColor = false
			bStroke.Color = Config.Colors.CyanZero
		else
			buyBtn.Text = "LOADING..."
			buyBtn.BackgroundColor3 = Config.Colors.InkPanel
			buyBtn.TextColor3 = Config.Colors.BoneMuted
			buyBtn.Active = false
			buyBtn.AutoButtonColor = false
			bStroke.Color = Config.Colors.BoneMuted

			fetchLivePriceAsync(Enum.InfoType.GamePass, spec.id, function(price)
				if not buyBtn.Parent then return end
				if ownsPass(passKey) then
					buyBtn.Text = "OWNED"
					buyBtn.TextColor3 = Config.Colors.CyanZero
					buyBtn.Active = false
					bStroke.Color = Config.Colors.CyanZero
					return
				end
				if price.available then
					buyBtn.Text = "BUY  " .. price.priceText
					buyBtn.Active = true
					UiTheme.ApplyButton(buyBtn, UiTheme.Palette.TealBright, { fillMix = 0.22, textColor = UiTheme.Palette.Bone })
				else
					buyBtn.Text = "Price unavailable"
					buyBtn.BackgroundColor3 = Config.Colors.InkPanel
					buyBtn.TextColor3 = Config.Colors.BoneMuted
					buyBtn.Active = false
					buyBtn.AutoButtonColor = false
					bStroke.Color = Config.Colors.BoneMuted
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
	addSectionHeader(scroll, Config.Icons.Ghost, "PHANTOM SCARE TOKENS (CONSUMABLE)", Config.Colors.DangerRed)

	local prodOrder = { "PhantomScare1", "PhantomScare5" }
	for _, prodKey in ipairs(prodOrder) do
		local spec = Config.Products[prodKey]
		if not spec then continue end
		local card = styleCardFrame(scroll, 92)

		local iconImg = Instance.new("ImageLabel")
		iconImg.Size = UDim2.fromOffset(68, 68)
		iconImg.Position = UDim2.new(0, 0, 0.5, 0)
		iconImg.AnchorPoint = Vector2.new(0, 0.5)
		iconImg.BackgroundTransparency = 1
		iconImg.Image = spec.icon
		iconImg.ScaleType = Enum.ScaleType.Fit
		iconImg.ZIndex = 23
		iconImg.Parent = card

		local titleLbl = Instance.new("TextLabel")
		titleLbl.Position = UDim2.new(0, 80, 0, 0)
		titleLbl.Size = UDim2.new(1, -248, 0, 26)
		titleLbl.BackgroundTransparency = 1
		titleLbl.Font = Enum.Font.Oswald
		titleLbl.Text = string.upper(spec.name)
		titleLbl.TextColor3 = Config.Colors.BoneWhite
		titleLbl.TextSize = 20
		titleLbl.TextXAlignment = Enum.TextXAlignment.Left
		titleLbl.ZIndex = 23
		titleLbl.Parent = card

		local descLbl = Instance.new("TextLabel")
		descLbl.Position = UDim2.new(0, 80, 0, 28)
		descLbl.Size = UDim2.new(1, -248, 1, -28)
		descLbl.BackgroundTransparency = 1
		descLbl.Font = Enum.Font.Arimo
		descLbl.Text = spec.description
		descLbl.TextColor3 = Config.Colors.BoneMuted
		descLbl.TextSize = 14
		descLbl.TextWrapped = true
		descLbl.TextXAlignment = Enum.TextXAlignment.Left
		descLbl.TextYAlignment = Enum.TextYAlignment.Top
		descLbl.ZIndex = 23
		descLbl.Parent = card

		local buyBtn = Instance.new("TextButton")
		buyBtn.Name = "Btn_BuyProduct_" .. prodKey
		buyBtn.AnchorPoint = Vector2.new(1, 0.5)
		buyBtn.Position = UDim2.new(1, 0, 0.5, 0)
		buyBtn.Size = UDim2.fromOffset(156, 48)
		buyBtn.BackgroundColor3 = Config.Colors.InkPanel
		buyBtn.BorderSizePixel = 0
		buyBtn.Font = Enum.Font.Oswald
		buyBtn.Text = "LOADING..."
		buyBtn.TextColor3 = Config.Colors.BoneMuted
		buyBtn.TextSize = 18
		buyBtn.Active = false
		buyBtn.AutoButtonColor = false
		buyBtn.ZIndex = 24
		buyBtn.Parent = card

		local bStroke = Instance.new("UIStroke")
		bStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		bStroke.Color = Config.Colors.BoneMuted
		bStroke.Thickness = 1.5
		bStroke.Parent = buyBtn

		fetchLivePriceAsync(Enum.InfoType.Product, spec.id, function(price)
			if not buyBtn.Parent then return end
			if price.available then
				buyBtn.Text = "BUY  " .. price.priceText
				buyBtn.Active = true
				UiTheme.ApplyButton(buyBtn, UiTheme.Palette.CrimsonBright, { fillMix = 0.24, textColor = UiTheme.Palette.Bone })
			else
				buyBtn.Text = "Price unavailable"
				buyBtn.BackgroundColor3 = Config.Colors.InkPanel
				buyBtn.TextColor3 = Config.Colors.BoneMuted
				buyBtn.Active = false
				buyBtn.AutoButtonColor = false
				bStroke.Color = Config.Colors.BoneMuted
			end
		end)

		buyBtn.Activated:Connect(function()
			if not buyBtn.Active then return end
			AudioController.PlayUiClick(1.0)
			StoreActionRemote:FireServer("BuyProduct", prodKey)
		end)
	end
end

local function buildLoadoutTab(scroll: ScrollingFrame)
	clearChildrenFrames(scroll)

	local equippedFl = tostring(localPlayer:GetAttribute("Equipped_Flashlight") or "FL_Standard")
	local equippedHg = tostring(localPlayer:GetAttribute("Equipped_Headgear") or "None")
	local hideOwn = localPlayer:GetAttribute("HideAvatarHeadgear") ~= false

	local note = Instance.new("TextLabel")
	note.Size = UDim2.new(1, -10, 0, 26)
	note.BackgroundTransparency = 1
	note.Font = Enum.Font.SpecialElite
	note.Text = "CHANGES APPLY IMMEDIATELY TO YOUR OPERATOR IN LOBBY AND EVERY SPAWN."
	note.TextColor3 = Config.Colors.BoneMuted
	note.TextSize = 14
	note.TextWrapped = true
	note.TextXAlignment = Enum.TextXAlignment.Left
	note.ZIndex = 22
	note.Parent = scroll

	-- Flashlights Section
	addSectionHeader(scroll, Config.Icons.FlashlightOn, "FLASHLIGHT SKINS (BEAM TINT ONLY)", Config.Colors.CyanZero)

	for _, item in ipairs(Config.Cosmetics.Flashlights) do
		local card = styleCardFrame(scroll, 72)
		local unlocked = ownsPass(item.passKey)
		local isEq = (equippedFl == item.id)

		local swatch = Instance.new("Frame")
		swatch.Size = UDim2.fromOffset(36, 36)
		swatch.Position = UDim2.new(0, 0, 0.5, 0)
		swatch.AnchorPoint = Vector2.new(0, 0.5)
		swatch.BackgroundColor3 = item.beamPreview or Config.Colors.BoneWhite
		swatch.BorderSizePixel = 0
		swatch.ZIndex = 23
		swatch.Parent = card

		local swIcon = Instance.new("ImageLabel")
		swIcon.Size = UDim2.fromOffset(24, 24)
		swIcon.Position = UDim2.fromScale(0.5, 0.5)
		swIcon.AnchorPoint = Vector2.new(0.5, 0.5)
		swIcon.BackgroundTransparency = 1
		swIcon.Image = Config.Icons.FlashlightOn
		swIcon.ImageColor3 = Config.Colors.InkDark
		swIcon.ZIndex = 24
		swIcon.Parent = swatch

		local titleLbl = Instance.new("TextLabel")
		titleLbl.Position = UDim2.new(0, 48, 0, 2)
		titleLbl.Size = UDim2.new(1, -220, 0, 24)
		titleLbl.BackgroundTransparency = 1
		titleLbl.Font = Enum.Font.Oswald
		titleLbl.Text = string.upper(item.displayName)
		titleLbl.TextColor3 = Config.Colors.BoneWhite
		titleLbl.TextSize = 19
		titleLbl.TextXAlignment = Enum.TextXAlignment.Left
		titleLbl.ZIndex = 23
		titleLbl.Parent = card

		local descLbl = Instance.new("TextLabel")
		descLbl.Position = UDim2.new(0, 48, 0, 26)
		descLbl.Size = UDim2.new(1, -220, 0, 22)
		descLbl.BackgroundTransparency = 1
		descLbl.Font = Enum.Font.Arimo
		descLbl.Text = item.note
		descLbl.TextColor3 = Config.Colors.BoneMuted
		descLbl.TextSize = 14
		descLbl.TextXAlignment = Enum.TextXAlignment.Left
		descLbl.ZIndex = 23
		descLbl.Parent = card

		local actBtn = Instance.new("TextButton")
		actBtn.Name = "Btn_Equip_" .. item.id
		actBtn.AnchorPoint = Vector2.new(1, 0.5)
		actBtn.Position = UDim2.new(1, 0, 0.5, 0)
		actBtn.Size = UDim2.fromOffset(160, 44)
		actBtn.BorderSizePixel = 0
		actBtn.Font = Enum.Font.Oswald
		actBtn.TextSize = 16
		actBtn.ZIndex = 24
		actBtn.Parent = card

		local st = Instance.new("UIStroke")
		st.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		st.Thickness = 1.5
		st.Parent = actBtn

		if isEq then
			actBtn.Text = "EQUIPPED"
			actBtn.BackgroundColor3 = Config.Colors.InkPanel
			actBtn.TextColor3 = Config.Colors.CyanZero
			actBtn.Active = false
			st.Color = Config.Colors.CyanZero
		elseif unlocked then
			actBtn.Text = "EQUIP"
			UiTheme.ApplyButton(actBtn, UiTheme.Palette.TealBright, { fillMix = 0.22, textColor = UiTheme.Palette.Bone })
			actBtn.Activated:Connect(function()
				AudioController.PlayUiClick(1.1)
				EquipCosmeticRemote:FireServer("flashlight", item.id)
			end)
		else
			local passSpec = Config.Passes[item.passKey :: string]
			actBtn.Text = "LOCKED // LOADING"
			actBtn.BackgroundColor3 = Config.Colors.InkPanel
			actBtn.TextColor3 = Config.Colors.BoneMuted
			actBtn.Active = false
			st.Color = Config.Colors.WarnAmber

			if passSpec then
				fetchLivePriceAsync(Enum.InfoType.GamePass, passSpec.id, function(price)
					if not actBtn.Parent then return end
					if price.available then
						actBtn.Text = "UNLOCK  " .. price.priceText
						actBtn.TextColor3 = Config.Colors.WarnAmber
						actBtn.Active = true
					else
						actBtn.Text = "Price unavailable"
						actBtn.TextColor3 = Config.Colors.BoneMuted
						actBtn.Active = false
					end
				end)
				actBtn.Activated:Connect(function()
					if not actBtn.Active then return end
					AudioController.PlayUiClick(0.95)
					StoreActionRemote:FireServer("BuyPass", item.passKey)
				end)
			end
		end
	end

	-- Headgear Section
	addSectionHeader(scroll, Config.Icons.Skins, "OPERATOR HEADGEAR ACCESSORIES", Config.Colors.WarnAmber)

	-- Option to hide conflicting avatar hat/face accessories
	local optCard = styleCardFrame(scroll, 58)
	local optLbl = Instance.new("TextLabel")
	optLbl.Position = UDim2.new(0, 0, 0, 0)
	optLbl.Size = UDim2.new(1, -132, 1, 0)
	optLbl.BackgroundTransparency = 1
	optLbl.Font = Enum.Font.Arimo
	optLbl.Text = "Hide overlapping Roblox avatar hats & face accessories while headgear is equipped"
	optLbl.TextColor3 = Config.Colors.BoneWhite
	optLbl.TextSize = 14
	optLbl.TextWrapped = true
	optLbl.TextXAlignment = Enum.TextXAlignment.Left
	optLbl.ZIndex = 23
	optLbl.Parent = optCard

	local optBtn = Instance.new("TextButton")
	optBtn.Name = "Btn_ToggleHideAvatarHeadgear"
	optBtn.AnchorPoint = Vector2.new(1, 0.5)
	optBtn.Position = UDim2.new(1, 0, 0.5, 0)
	optBtn.Size = UDim2.fromOffset(120, 44)
	optBtn.Font = Enum.Font.Oswald
	optBtn.Text = if hideOwn then "HIDE: ON" else "HIDE: OFF"
	optBtn.TextSize = 16
	optBtn.ZIndex = 24
	optBtn.Parent = optCard
	UiTheme.ApplyButton(optBtn, if hideOwn then UiTheme.Palette.TealBright else UiTheme.Palette.BorderMuted, {
		fillMix = if hideOwn then 0.24 else 0.10,
		textColor = if hideOwn then UiTheme.Palette.TealBright else UiTheme.Palette.BoneMuted,
	})

	optBtn.Activated:Connect(function()
		AudioController.PlayUiClick(1.05)
		local nextVal = not (localPlayer:GetAttribute("HideAvatarHeadgear") ~= false)
		EquipCosmeticRemote:FireServer("hideAvatarHeadgear", if nextVal then "true" else "false")
	end)

	for _, item in ipairs(Config.Cosmetics.Headgear) do
		local card = styleCardFrame(scroll, 72)
		local unlocked = ownsPass(item.passKey)
		local isEq = (equippedHg == item.id)

		local ic = Instance.new("ImageLabel")
		ic.Size = UDim2.fromOffset(30, 30)
		ic.Position = UDim2.new(0, 4, 0.5, 0)
		ic.AnchorPoint = Vector2.new(0, 0.5)
		ic.BackgroundTransparency = 1
		ic.Image = Config.Icons.Skins
		ic.ImageColor3 = if isEq then Config.Colors.CyanZero else Config.Colors.BoneWhite
		ic.ScaleType = Enum.ScaleType.Fit
		ic.ZIndex = 23
		ic.Parent = card

		local titleLbl = Instance.new("TextLabel")
		titleLbl.Position = UDim2.new(0, 46, 0, 2)
		titleLbl.Size = UDim2.new(1, -218, 0, 24)
		titleLbl.BackgroundTransparency = 1
		titleLbl.Font = Enum.Font.Oswald
		titleLbl.Text = string.upper(item.displayName)
		titleLbl.TextColor3 = Config.Colors.BoneWhite
		titleLbl.TextSize = 19
		titleLbl.TextXAlignment = Enum.TextXAlignment.Left
		titleLbl.ZIndex = 23
		titleLbl.Parent = card

		local descLbl = Instance.new("TextLabel")
		descLbl.Position = UDim2.new(0, 46, 0, 26)
		descLbl.Size = UDim2.new(1, -218, 0, 22)
		descLbl.BackgroundTransparency = 1
		descLbl.Font = Enum.Font.Arimo
		descLbl.Text = item.note
		descLbl.TextColor3 = Config.Colors.BoneMuted
		descLbl.TextSize = 14
		descLbl.TextXAlignment = Enum.TextXAlignment.Left
		descLbl.ZIndex = 23
		descLbl.Parent = card

		local actBtn = Instance.new("TextButton")
		actBtn.Name = "Btn_Equip_" .. item.id
		actBtn.AnchorPoint = Vector2.new(1, 0.5)
		actBtn.Position = UDim2.new(1, 0, 0.5, 0)
		actBtn.Size = UDim2.fromOffset(160, 44)
		actBtn.BorderSizePixel = 0
		actBtn.Font = Enum.Font.Oswald
		actBtn.TextSize = 16
		actBtn.ZIndex = 24
		actBtn.Parent = card

		local st = Instance.new("UIStroke")
		st.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		st.Thickness = 1.5
		st.Parent = actBtn

		if isEq then
			actBtn.Text = "EQUIPPED"
			actBtn.BackgroundColor3 = Config.Colors.InkPanel
			actBtn.TextColor3 = Config.Colors.CyanZero
			actBtn.Active = false
			st.Color = Config.Colors.CyanZero
		elseif unlocked then
			actBtn.Text = "EQUIP"
			UiTheme.ApplyButton(actBtn, UiTheme.Palette.AmberBright, { fillMix = 0.22, textColor = UiTheme.Palette.Bone })
			actBtn.Activated:Connect(function()
				AudioController.PlayUiClick(1.1)
				EquipCosmeticRemote:FireServer("headgear", item.id)
			end)
		else
			local passSpec = Config.Passes[item.passKey :: string]
			actBtn.Text = "LOCKED // LOADING"
			actBtn.BackgroundColor3 = Config.Colors.InkPanel
			actBtn.TextColor3 = Config.Colors.BoneMuted
			actBtn.Active = false
			st.Color = Config.Colors.WarnAmber

			if passSpec then
				fetchLivePriceAsync(Enum.InfoType.GamePass, passSpec.id, function(price)
					if not actBtn.Parent then return end
					if price.available then
						actBtn.Text = "UNLOCK  " .. price.priceText
						actBtn.TextColor3 = Config.Colors.WarnAmber
						actBtn.Active = true
					else
						actBtn.Text = "Price unavailable"
						actBtn.TextColor3 = Config.Colors.BoneMuted
						actBtn.Active = false
					end
				end)
				actBtn.Activated:Connect(function()
					if not actBtn.Active then return end
					AudioController.PlayUiClick(0.95)
					StoreActionRemote:FireServer("BuyPass", item.passKey)
				end)
			end
		end
	end
end

local function buildPhantomTab(scroll: ScrollingFrame)
	clearChildrenFrames(scroll)

	local tokens = tonumber(localPlayer:GetAttribute("PhantomTokens")) or 0
	local matchState = tostring(Shared:GetAttribute("MatchState") or "Lobby")
	local inMatch = (matchState == "Act1" or matchState == "Act2" or matchState == "Act3")

	local infoCard = styleCardFrame(scroll, 76)
	local infoTxt = Instance.new("TextLabel")
	infoTxt.Size = UDim2.new(1, -172, 1, 0)
	infoTxt.BackgroundTransparency = 1
	infoTxt.Font = Enum.Font.Arimo
	infoTxt.Text = "Send a cosmetic Phantom Scare to a living teammate while spectating, or another player in the Lobby. Respects opt-out, Reduce Flashing, 90s cooldown, and 3 scares per round. Your name is shown afterwards."
	infoTxt.TextColor3 = Config.Colors.BoneWhite
	infoTxt.TextSize = 14
	infoTxt.TextWrapped = true
	infoTxt.TextXAlignment = Enum.TextXAlignment.Left
	infoTxt.ZIndex = 23
	infoTxt.Parent = infoCard

	local getTokBtn = Instance.new("TextButton")
	getTokBtn.Name = "Btn_GoToTokenStore"
	getTokBtn.AnchorPoint = Vector2.new(1, 0.5)
	getTokBtn.Position = UDim2.new(1, 0, 0.5, 0)
	getTokBtn.Size = UDim2.fromOffset(158, 46)
	getTokBtn.Font = Enum.Font.Oswald
	getTokBtn.Text = string.format("TOKENS: %d  |  BUY", tokens)
	getTokBtn.TextSize = 16
	getTokBtn.ZIndex = 24
	getTokBtn.Parent = infoCard
	UiTheme.ApplyButton(getTokBtn, UiTheme.Palette.CrimsonBright, { fillMix = 0.24, textColor = UiTheme.Palette.Bone })

	getTokBtn.Activated:Connect(function()
		AudioController.PlayUiClick(1.0)
		StoreController.Open("STORE")
	end)

	if lastFeedbackText ~= "" then
		local fb = Instance.new("TextLabel")
		fb.Size = UDim2.new(1, -10, 0, 28)
		fb.BackgroundTransparency = 1
		fb.Font = Enum.Font.SpecialElite
		fb.Text = lastFeedbackText
		fb.TextColor3 = if lastFeedbackOk then Config.Colors.CyanZero else Config.Colors.DangerRed
		fb.TextSize = 15
		fb.TextXAlignment = Enum.TextXAlignment.Left
		fb.ZIndex = 22
		fb.Parent = scroll
	end

	addSectionHeader(scroll, Config.Icons.Ghost, "SELECT TARGET OPERATOR", Config.Colors.DangerRed)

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
		local empty = styleCardFrame(scroll, 76)
		local emptyLbl = Instance.new("TextLabel")
		emptyLbl.Size = UDim2.fromScale(1, 1)
		emptyLbl.BackgroundTransparency = 1
		emptyLbl.Font = Enum.Font.SpecialElite
		emptyLbl.Text = if inMatch
			then "NO ELIGIBLE LIVING TEAMMATES TO HAUNT RIGHT NOW."
			else "NO OTHER PLAYERS IN THE LOBBY RIGHT NOW. JOIN WITH FRIENDS TO TEST PHANTOM SCARE."
		emptyLbl.TextColor3 = Config.Colors.BoneMuted
		emptyLbl.TextSize = 15
		emptyLbl.TextWrapped = true
		emptyLbl.ZIndex = 23
		emptyLbl.Parent = empty
		return
	end

	for _, target in ipairs(targets) do
		local card = styleCardFrame(scroll, 66)
		local allows = target:GetAttribute("AllowPlayerScares") ~= false

		local nm = Instance.new("TextLabel")
		nm.Position = UDim2.new(0, 0, 0, 2)
		nm.Size = UDim2.new(1, -186, 0, 26)
		nm.BackgroundTransparency = 1
		nm.Font = Enum.Font.Oswald
		nm.Text = target.DisplayName
		nm.TextColor3 = Config.Colors.BoneWhite
		nm.TextSize = 20
		nm.TextXAlignment = Enum.TextXAlignment.Left
		nm.ZIndex = 23
		nm.Parent = card

		local sub = Instance.new("TextLabel")
		sub.Position = UDim2.new(0, 0, 0, 26)
		sub.Size = UDim2.new(1, -186, 0, 20)
		sub.BackgroundTransparency = 1
		sub.Font = Enum.Font.Arimo
		sub.Text = if allows then "Eligible for cosmetic Phantom Scare" else "Opted out of player scares in Settings"
		sub.TextColor3 = if allows then Config.Colors.BoneMuted else Config.Colors.DangerRed
		sub.TextSize = 14
		sub.TextXAlignment = Enum.TextXAlignment.Left
		sub.ZIndex = 23
		sub.Parent = card

		local sendBtn = Instance.new("TextButton")
		sendBtn.Name = "Btn_Haunt_" .. tostring(target.UserId)
		sendBtn.AnchorPoint = Vector2.new(1, 0.5)
		sendBtn.Position = UDim2.new(1, 0, 0.5, 0)
		sendBtn.Size = UDim2.fromOffset(172, 44)
		sendBtn.BorderSizePixel = 0
		sendBtn.Font = Enum.Font.Oswald
		sendBtn.TextSize = 16
		sendBtn.ZIndex = 24
		sendBtn.Parent = card

		if not allows then
			sendBtn.Text = "OPTED OUT"
			sendBtn.BackgroundColor3 = Config.Colors.InkPanel
			sendBtn.TextColor3 = Config.Colors.BoneMuted
			sendBtn.Active = false
		elseif tokens < 1 then
			sendBtn.Text = "NEED 1 TOKEN"
			sendBtn.BackgroundColor3 = Config.Colors.InkPanel
			sendBtn.TextColor3 = Config.Colors.WarnAmber
			sendBtn.Activated:Connect(function()
				AudioController.PlayUiError()
				StoreController.Open("STORE")
			end)
		else
			sendBtn.Text = "HAUNT (1 TOKEN)"
			UiTheme.ApplyButton(sendBtn, UiTheme.Palette.CrimsonBright, { fillMix = 0.26, textColor = UiTheme.Palette.Bone })
			sendBtn.Activated:Connect(function()
				AudioController.PlayUiClick(0.9)
				PhantomScareRequestRemote:FireServer(target.UserId)
			end)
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
		for _, tabName in ipairs({ "STORE", "LOADOUT", "PHANTOM" }) do
			local tb = tabRow:FindFirstChild("Tab_" .. tabName) :: TextButton?
			if tb then
				local sel = (tabName == activeTab)
				local accent = if sel then UiTheme.Palette.TealBright else UiTheme.Palette.BorderMuted
				UiTheme.ApplyButton(tb, accent, {
					fillMix = if sel then 0.26 else 0.08,
					textColor = if sel then UiTheme.Palette.Bone else UiTheme.Palette.BoneMuted,
					strokeThickness = if sel then 1.8 else 1.2,
				})
				local lbl = tb:FindFirstChild("Label") :: TextLabel?
				local ic = tb:FindFirstChild("Icon") :: ImageLabel?
				if lbl then lbl.TextColor3 = if sel then UiTheme.Palette.Bone else UiTheme.Palette.BoneMuted end
				if ic then ic.ImageColor3 = if sel then UiTheme.Palette.TealBright else UiTheme.Palette.BoneMuted end
			end
		end
	end

	local scroll = modal:FindFirstChild("ContentScroll") :: ScrollingFrame?
	if not scroll then return end

	if activeTab == "STORE" then
		buildStoreTab(scroll)
	elseif activeTab == "LOADOUT" then
		buildLoadoutTab(scroll)
	else
		buildPhantomTab(scroll)
	end
end

function StoreController.Open(tab: ("STORE" | "LOADOUT" | "PHANTOM")?)
	if not storeGui then return end
	activeTab = tab or "STORE"
	isOpen = true
	storeGui.Enabled = true
	CursorController.PushUnlock("Store")
	StoreController.Refresh()

	local modal = storeGui:FindFirstChild("StoreModal")
	local closeBtn = if modal then modal:FindFirstChild("Btn_Close", true) else nil
	if closeBtn and closeBtn:IsA("GuiObject") and string.find(UserInputService:GetLastInputType().Name, "Gamepad") then
		pcall(function() GuiService.SelectedObject = closeBtn end)
	end
end

function StoreController.Close()
	isOpen = false
	CursorController.PopUnlock("Store")
	if storeGui then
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
			closeBtn.Activated:Connect(function()
				AudioController.PlayUiClick(0.9)
				StoreController.Close()
			end)
		end

		local tabRow = modal:FindFirstChild("TabRow")
		if tabRow then
			for _, tabName in ipairs({ "STORE", "LOADOUT", "PHANTOM" }) do
				local tb = tabRow:FindFirstChild("Tab_" .. tabName) :: TextButton?
				if tb then
					tb.Activated:Connect(function()
						AudioController.PlayUiClick(1.1)
						activeTab = tabName :: any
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

	UserInputService.InputBegan:Connect(function(input, gp)
		if gp then return end
		if isOpen and (input.KeyCode == Enum.KeyCode.Backspace or input.KeyCode == Enum.KeyCode.ButtonB or input.KeyCode == Enum.KeyCode.Escape) then
			StoreController.Close()
		end
	end)
end

return StoreController
