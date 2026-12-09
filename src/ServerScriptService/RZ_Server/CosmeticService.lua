--!strict
-- ServerScriptService.RZ_Server.CosmeticService
-- Server-authoritative flashlight skin & headgear Accessory equipping, Lobby locker Loadout prompts,
-- and flashlight SpotLight attachment to Handle.Lens (fallback Head.RZ_Flashlight).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local EquipCosmeticRemote = Remotes:WaitForChild("EquipCosmetic") :: RemoteEvent
local OpenLoadoutPanelRemote = Remotes:WaitForChild("OpenLoadoutPanel") :: RemoteEvent

local DataService = require(script.Parent:WaitForChild("DataService"))
local MonetizationService = require(script.Parent:WaitForChild("MonetizationService"))

local CosmeticService = {}

local lastEquipAt: { [Player]: number } = {}

local flashlightCatalogById: { [string]: any } = {}
for _, item in ipairs(Config.Cosmetics.Flashlights) do
	flashlightCatalogById[item.id] = item
end

local headgearCatalogById: { [string]: any } = {}
for _, item in ipairs(Config.Cosmetics.Headgear) do
	headgearCatalogById[item.id] = item
end

local function ownsCosmetic(player: Player, itemSpec: any): boolean
	if not itemSpec then return false end
	if itemSpec.passKey == nil then
		return true
	end
	return MonetizationService.OwnsPass(player, itemSpec.passKey)
end

local function findFlashlightTemplate(skinId: string): Model?
	local cosFolder = Shared:FindFirstChild("Cosmetics")
	local flFolder = if cosFolder then cosFolder:FindFirstChild("Flashlights") else nil
	if not flFolder then return nil end
	local tpl = flFolder:FindFirstChild(skinId) or flFolder:FindFirstChild("FL_Standard")
	if tpl and tpl:IsA("Model") then
		return tpl
	end
	return nil
end

local function findHeadgearTemplate(hgId: string): Accessory?
	local cosFolder = Shared:FindFirstChild("Cosmetics")
	local hgFolder = if cosFolder then cosFolder:FindFirstChild("Headgear") else nil
	if not hgFolder then return nil end
	local tpl = hgFolder:FindFirstChild(hgId)
	if tpl and tpl:IsA("Accessory") then
		return tpl
	end
	return nil
end

local function ensureHeadFallbackLight(char: Model, beamColor: Color3, enabled: boolean)
	local head = char:FindFirstChild("Head")
	if not (head and head:IsA("BasePart")) then return end
	local light = head:FindFirstChild("RZ_Flashlight") :: SpotLight?
	if not light then
		light = Instance.new("SpotLight")
		light.Name = "RZ_Flashlight"
		light.Face = Enum.NormalId.Front
		light.Shadows = true
		light.Parent = head
	end
	light.Color = beamColor
	light.Brightness = Config.FlashlightBrightness
	light.Range = Config.FlashlightRange
	light.Angle = Config.FlashlightAngle
	light.Enabled = enabled
end

-- Non-destructively hide or restore player's own Roblox Hat/Face accessories when wearing custom headgear
local CONFLICTING_TYPES: { [Enum.AccessoryType]: boolean } = {
	[Enum.AccessoryType.Hat] = true,
	[Enum.AccessoryType.Face] = true,
	[Enum.AccessoryType.Hair] = true,
	[Enum.AccessoryType.Eyebrow] = true,
	[Enum.AccessoryType.Eyelash] = true,
}

local function setAvatarHeadAccessoriesHidden(char: Model, hide: boolean)
	for _, child in ipairs(char:GetChildren()) do
		if child:IsA("Accessory") and child:GetAttribute("RZ_CosmeticHeadgear") ~= true then
			if CONFLICTING_TYPES[child.AccessoryType] then
				for _, d in ipairs(child:GetDescendants()) do
					if d:IsA("BasePart") then
						if hide then
							if d:GetAttribute("RZ_OrigTrans") == nil then
								d:SetAttribute("RZ_OrigTrans", d.Transparency)
							end
							d.Transparency = 1
						else
							local orig = d:GetAttribute("RZ_OrigTrans")
							if typeof(orig) == "number" then
								d.Transparency = orig
							end
						end
					end
				end
			end
		end
	end
end

function CosmeticService.ApplyFlashlight(player: Player)
	local char = player.Character
	if not char then return end

	local equipped = DataService.GetEquipped(player)
	local desiredId = equipped.flashlight
	local spec = flashlightCatalogById[desiredId]
	if not spec or not ownsCosmetic(player, spec) then
		desiredId = "FL_Standard"
		spec = flashlightCatalogById[desiredId]
	end

	local isOn = player:GetAttribute("FlashlightOn") == true

	-- Remove old held flashlight & head fallback light
	local oldHeld = char:FindFirstChild("RZ_EquippedFlashlight")
	if oldHeld then
		oldHeld:Destroy()
	end
	local head = char:FindFirstChild("Head")
	local oldHeadLight = if head then head:FindFirstChild("RZ_Flashlight") else nil
	if oldHeadLight then
		oldHeadLight:Destroy()
	end

	local hand = (char:FindFirstChild("RightHand") or char:FindFirstChild("Right Arm")) :: BasePart?
	local hrp = char:FindFirstChild("HumanoidRootPart") :: BasePart?
	local tpl = findFlashlightTemplate(desiredId)

	local fallbackColor = if spec and spec.beamPreview then spec.beamPreview else Color3.fromRGB(232, 238, 245)

	if tpl and hand and hand:IsA("BasePart") and hrp and hrp:IsA("BasePart") then
		local clone = tpl:Clone()
		clone.Name = "RZ_EquippedFlashlight"
		clone:SetAttribute("SkinId", desiredId)

		for _, d in ipairs(clone:GetDescendants()) do
			if d:IsA("BasePart") then
				d.Anchored = false
				d.CanCollide = false
				d.CanQuery = false
				d.CanTouch = false
				d.Massless = true
			end
		end

		local handle = clone.PrimaryPart or clone:FindFirstChild("Handle")
		if handle and handle:IsA("BasePart") then
			clone.PrimaryPart = handle
			-- Claude's verified R15 equip recipe
			clone:PivotTo(CFrame.new(hand.Position + hrp.CFrame.LookVector * 0.3) * hrp.CFrame.Rotation)
			local weld = Instance.new("WeldConstraint")
			weld.Name = "RZ_GripWeld"
			weld.Part0 = hand
			weld.Part1 = handle
			weld.Parent = handle

			local beamColorAttr = clone:GetAttribute("BeamColor")
			local beamColor = if typeof(beamColorAttr) == "Color3" then beamColorAttr else fallbackColor

			local lens = handle:FindFirstChild("Lens")
			local lightParent: Instance = if (lens and lens:IsA("Attachment")) then lens else handle
			local spot = Instance.new("SpotLight")
			spot.Name = "RZ_Flashlight"
			spot.Face = Enum.NormalId.Front
			spot.Color = beamColor
			spot.Brightness = Config.FlashlightBrightness
			spot.Range = Config.FlashlightRange
			spot.Angle = Config.FlashlightAngle
			spot.Shadows = true
			spot.Enabled = isOn
			spot.Parent = lightParent

			clone.Parent = char
			return
		else
			clone:Destroy()
		end
	end

	-- Fallback if model or hand is missing
	ensureHeadFallbackLight(char, fallbackColor, isOn)
end

function CosmeticService.ApplyHeadgear(player: Player)
	local char = player.Character
	if not char then return end
	local hum = char:FindFirstChildOfClass("Humanoid")
	if not hum then return end

	-- Remove existing RZ headgear accessories
	for _, child in ipairs(char:GetChildren()) do
		if child:IsA("Accessory") and child:GetAttribute("RZ_CosmeticHeadgear") == true then
			child:Destroy()
		end
	end

	local equipped = DataService.GetEquipped(player)
	local desiredId = equipped.headgear
	local spec = headgearCatalogById[desiredId]
	if not spec or desiredId == "None" or not ownsCosmetic(player, spec) then
		setAvatarHeadAccessoriesHidden(char, false)
		return
	end

	local hideOwn = DataService.GetHideAvatarHeadgear(player)
	setAvatarHeadAccessoriesHidden(char, hideOwn)

	local tpl = findHeadgearTemplate(desiredId)
	if not tpl then return end

	local clone = tpl:Clone()
	clone:SetAttribute("RZ_CosmeticHeadgear", true)
	clone:SetAttribute("SkinId", desiredId)

	-- Convert template WeldConstraints on the clone into explicit C0 Welds relative to Handle
	-- so Humanoid:AddAccessory repositioning Handle carries every sub-mesh cleanly onto the Head.
	local handle = clone:FindFirstChild("Handle")
	if handle and handle:IsA("BasePart") then
		local relCFrames: { { part: BasePart, rel: CFrame } } = {}
		for _, d in ipairs(clone:GetDescendants()) do
			if d:IsA("BasePart") and d ~= handle then
				table.insert(relCFrames, {
					part = d,
					rel = handle.CFrame:Inverse() * d.CFrame,
				})
			end
		end
		for _, d in ipairs(clone:GetDescendants()) do
			if d:IsA("WeldConstraint") then
				d:Destroy()
			elseif d:IsA("BasePart") then
				d.Anchored = false
				d.CanCollide = false
				d.CanQuery = false
				d.CanTouch = false
				d.Massless = true
			end
		end
		for _, entry in ipairs(relCFrames) do
			local w = Instance.new("Weld")
			w.Name = "RZ_HeadgearWeld"
			w.Part0 = handle
			w.Part1 = entry.part
			w.C0 = entry.rel
			w.Parent = handle
		end
	else
		for _, d in ipairs(clone:GetDescendants()) do
			if d:IsA("BasePart") then
				d.Anchored = false
				d.CanCollide = false
				d.CanQuery = false
				d.CanTouch = false
				d.Massless = true
			end
		end
	end
	hum:AddAccessory(clone)
end

function CosmeticService.ApplyAll(player: Player)
	if player.Parent ~= Players then return end
	if not player.Character then return end
	CosmeticService.ApplyFlashlight(player)
	CosmeticService.ApplyHeadgear(player)
end

-- Copies a player's equipped cosmetic flashlight & headgear onto an NPC doppelganger (Mimic v2).
-- When isMimic == true, shifts the beam tint slightly sickly green-pale and disables CastShadow as subtle tells.
function CosmeticService.ApplyCosmeticsToModel(model: Model, sourcePlayer: Player, isMimic: boolean?)
	if not (model and model.Parent and sourcePlayer and sourcePlayer.Parent == Players) then return end
	local hum = model:FindFirstChildOfClass("Humanoid")
	local hrp = model:FindFirstChild("HumanoidRootPart")
	local hand = model:FindFirstChild("RightHand") or model:FindFirstChild("Right Arm")

	local equipped = DataService.GetEquipped(sourcePlayer)

	-- 1) Flashlight visual + SpotLight
	local desiredFl = equipped.flashlight
	local flSpec = flashlightCatalogById[desiredFl]
	if not flSpec or not ownsCosmetic(sourcePlayer, flSpec) then
		desiredFl = "FL_Standard"
		flSpec = flashlightCatalogById[desiredFl]
	end
	local baseColor = if flSpec and flSpec.beamPreview then flSpec.beamPreview else Color3.fromRGB(232, 238, 245)
	local tplFl = findFlashlightTemplate(desiredFl)
	local isOn = sourcePlayer:GetAttribute("FlashlightOn") == true

	if tplFl and hand and hand:IsA("BasePart") and hrp and hrp:IsA("BasePart") then
		local clone = tplFl:Clone()
		clone.Name = "RZ_EquippedFlashlight"
		clone:SetAttribute("SkinId", desiredFl)
		for _, d in ipairs(clone:GetDescendants()) do
			if d:IsA("BasePart") then
				d.Anchored = false
				d.CanCollide = false
				d.CanQuery = false
				d.CanTouch = false
				d.Massless = true
				if isMimic then
					d.CastShadow = false
				end
			end
		end

		local handle = clone.PrimaryPart or clone:FindFirstChild("Handle")
		if handle and handle:IsA("BasePart") then
			clone.PrimaryPart = handle
			clone:PivotTo(CFrame.new(hand.Position + hrp.CFrame.LookVector * 0.3) * hrp.CFrame.Rotation)
			local weld = Instance.new("WeldConstraint")
			weld.Name = "RZ_GripWeld"
			weld.Part0 = hand
			weld.Part1 = handle
			weld.Parent = handle

			local beamColorAttr = clone:GetAttribute("BeamColor")
			local beamColor = if typeof(beamColorAttr) == "Color3" then beamColorAttr else baseColor
			if isMimic then
				-- Subtle Mimic tell: beam tint is slightly sickly pale green-cyan and dimmer
				beamColor = beamColor:Lerp(Color3.fromRGB(152, 236, 178), 0.44)
			end

			local lens = handle:FindFirstChild("Lens")
			local lightParent: Instance = if (lens and lens:IsA("Attachment")) then lens else handle
			local spot = Instance.new("SpotLight")
			spot.Name = "RZ_Flashlight"
			spot.Face = Enum.NormalId.Front
			spot.Color = beamColor
			spot.Brightness = if isMimic then Config.FlashlightBrightness * 0.82 else Config.FlashlightBrightness
			spot.Range = Config.FlashlightRange
			spot.Angle = Config.FlashlightAngle
			spot.Shadows = not (isMimic == true)
			spot.Enabled = isOn
			spot.Parent = lightParent

			clone.Parent = model
		else
			clone:Destroy()
		end
	end

	-- 2) Headgear Accessory
	local desiredHg = equipped.headgear
	local hgSpec = headgearCatalogById[desiredHg]
	if hum and hgSpec and desiredHg ~= "None" and ownsCosmetic(sourcePlayer, hgSpec) then
		local hideOwn = DataService.GetHideAvatarHeadgear(sourcePlayer)
		setAvatarHeadAccessoriesHidden(model, hideOwn)
		local tplHg = findHeadgearTemplate(desiredHg)
		if tplHg then
			local clone = tplHg:Clone()
			clone:SetAttribute("RZ_CosmeticHeadgear", true)
			clone:SetAttribute("SkinId", desiredHg)
			local handle = clone:FindFirstChild("Handle")
			if handle and handle:IsA("BasePart") then
				local relCFrames: { { part: BasePart, rel: CFrame } } = {}
				for _, d in ipairs(clone:GetDescendants()) do
					if d:IsA("BasePart") and d ~= handle then
						table.insert(relCFrames, {
							part = d,
							rel = handle.CFrame:Inverse() * d.CFrame,
						})
					end
				end
				for _, d in ipairs(clone:GetDescendants()) do
					if d:IsA("WeldConstraint") then
						d:Destroy()
					elseif d:IsA("BasePart") then
						d.Anchored = false
						d.CanCollide = false
						d.CanQuery = false
						d.CanTouch = false
						d.Massless = true
						if isMimic then
							d.CastShadow = false
						end
					end
				end
				for _, entry in ipairs(relCFrames) do
					local w = Instance.new("Weld")
					w.Name = "RZ_HeadgearWeld"
					w.Part0 = handle
					w.Part1 = entry.part
					w.C0 = entry.rel
					w.Parent = handle
				end
			end
			hum:AddAccessory(clone)
		end
	end
end

function CosmeticService.SetFlashlightEnabled(player: Player, enabled: boolean)
	player:SetAttribute("FlashlightOn", enabled)
	local char = player.Character
	if not char then return end

	local held = char:FindFirstChild("RZ_EquippedFlashlight")
	if held then
		local spot = held:FindFirstChild("RZ_Flashlight", true)
		if spot and spot:IsA("SpotLight") then
			spot.Enabled = enabled
			return
		end
	end

	local head = char:FindFirstChild("Head")
	local fallbackSpot = if head then head:FindFirstChild("RZ_Flashlight") else nil
	if fallbackSpot and fallbackSpot:IsA("SpotLight") then
		fallbackSpot.Enabled = enabled
		return
	end

	-- Re-apply if flashlight wasn't attached yet
	CosmeticService.ApplyFlashlight(player)
end

function CosmeticService.UnregisterPlayer(player: Player)
	lastEquipAt[player] = nil
end

local function bindLobbyLockers()
	local lobby = workspace:FindFirstChild("Lobby")
	local props = if lobby then lobby:FindFirstChild("Props") else nil
	if not props then return end

	for i = 1, 4 do
		local locker = props:FindFirstChild("RZ_PH_LobbyLocker_0" .. tostring(i))
		local primary = if locker and locker:IsA("Model") then locker.PrimaryPart or locker:FindFirstChild("Primary") else nil
		if primary and primary:IsA("BasePart") then
			local existing = primary:FindFirstChild("LoadoutPrompt")
			local pp: ProximityPrompt
			if existing and existing:IsA("ProximityPrompt") then
				pp = existing
			else
				pp = Instance.new("ProximityPrompt")
				pp.Name = "LoadoutPrompt"
				pp.Parent = primary
			end
			pp.ActionText = "Loadout"
			pp.ObjectText = "Equipment Locker"
			pp.HoldDuration = 0
			pp.MaxActivationDistance = 10
			pp.RequiresLineOfSight = false
			pp.KeyboardKeyCode = Enum.KeyCode.E

			pp.Triggered:Connect(function(player: Player)
				if player:GetAttribute("InMenu") == true or player:GetAttribute("InMatch") == true then
					return
				end
				OpenLoadoutPanelRemote:FireClient(player)
			end)
		end
	end
end

function CosmeticService.Init()
	bindLobbyLockers()

	DataService.OnProfileLoaded(function(player: Player)
		CosmeticService.ApplyAll(player)
	end)

	MonetizationService.OnPassChanged(function(player: Player)
		CosmeticService.ApplyAll(player)
	end)

	EquipCosmeticRemote.OnServerEvent:Connect(function(player: Player, slot: unknown, itemId: unknown)
		local now = os.clock()
		if (now - (lastEquipAt[player] or 0)) < Config.RemoteRateLimits.EquipCosmetic then
			return
		end
		lastEquipAt[player] = now

		if typeof(slot) ~= "string" or typeof(itemId) ~= "string" or #slot > 24 or #itemId > 32 then
			return
		end

		if slot == "flashlight" then
			local spec = flashlightCatalogById[itemId]
			if not spec then return end
			if not ownsCosmetic(player, spec) then return end
			DataService.SetEquipped(player, itemId, nil)
			CosmeticService.ApplyFlashlight(player)
		elseif slot == "headgear" then
			local spec = headgearCatalogById[itemId]
			if not spec then return end
			if not ownsCosmetic(player, spec) then return end
			DataService.SetEquipped(player, nil, itemId)
			CosmeticService.ApplyHeadgear(player)
		elseif slot == "hideAvatarHeadgear" then
			local desired = (itemId == "true")
			DataService.UpdateSettings(player, { HideAvatarHeadgear = desired })
			CosmeticService.ApplyHeadgear(player)
		end
	end)
end

return CosmeticService
