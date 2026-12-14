--!strict
-- StarterPlayerScripts.RZ_Client.MenuController
-- Static MenuScene camera (zero breathing sway), Facility Terminal v3 + Paper Archive modals,
-- PreferredInput gamepad focus, persisted Settings & Archive via DataService.
-- Title font choice: Oswald Bold (UiTheme.FontFaces.Title) is used for "RESONANCE ZERO" so the
-- main menu reads like stenciled Sector 0 facility bulkhead signage in the base terminal layer,
-- reserving SpecialElite strictly for the Paper Archive layer (Field Manual and Audio Archive).

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local UiTheme = require(Shared:WaitForChild("UiTheme"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local MenuActionRemote = Remotes:WaitForChild("MenuAction") :: RemoteEvent
local PlayerDataSyncRemote = Remotes:WaitForChild("PlayerDataSync") :: RemoteEvent
local UpdateSettingsRemote = Remotes:WaitForChild("UpdateSettings") :: RemoteEvent

local AudioController = require(script.Parent:WaitForChild("AudioController"))
local CursorController = require(script.Parent:WaitForChild("CursorController"))
local LightingProfiles = require(script.Parent:WaitForChild("LightingProfiles"))

local MenuController = {}

local localPlayer = Players.LocalPlayer
local menuGui: ScreenGui? = nil
local applyMenuLayout: () -> ()
local bindMenuLayout: () -> ()
local applyModalSizes: () -> ()
local active = true
local openModalName: string? = nil
local activeSettingsTab = "CONTROLS"
local camConn: RBXScriptConnection? = nil

local settingsState = Config.GetDefaultSettings()
local cameraShakeEnabled = (localPlayer:GetAttribute("CameraShake") == true)
localPlayer:SetAttribute("CameraShake", cameraShakeEnabled)
local dataStatus: string = "loading"
local persistedTapes: { [string]: boolean } = {}
local persistedBestTime: number? = nil
local persistedRuns = 0

local onSettingsChangedCb: ((typeof(settingsState)) -> ())? = nil
local onEnterLobbyCb: (() -> ())? = nil
local onReplayTapeCb: ((string, string) -> ())? = nil
local onOpenShopCb: (() -> ())? = nil

local squadInfo = {
	code = "RZ-0000",
	isPublic = true,
	difficulty = "Standard",
}

local PAPER_CARD_BG = Color3.fromRGB(196, 186, 165)

local function stylePaperModal(modal: Frame, stampText: string)
	UiTheme.ApplyPaper(modal, {
		stamp = stampText,
		cornerRadius = 2,
		transparency = 0,
	})
	-- Keep the top-right paper stamp clear of Btn_Close
	local stamp = modal:FindFirstChild("RZ_PaperStamp")
	if stamp and stamp:IsA("Frame") then
		stamp.Position = UDim2.new(1, -68, 0, 8)
	end
	local topAccent = modal:FindFirstChild("ModalTopAccent")
	if topAccent then
		topAccent:Destroy()
	end
	local div = modal:FindFirstChild("HeaderDivider")
	if div and div:IsA("Frame") then
		div.BackgroundColor3 = UiTheme.Palette.Ink
		div.BackgroundTransparency = 0.55
	end
	local header = modal:FindFirstChild("Header")
	if header and header:IsA("TextLabel") then
		header.FontFace = UiTheme.FontFaces.Typewriter
		header.TextColor3 = UiTheme.Palette.Ink
	end
end

function MenuController.SetCallbacks(
	onSettingsChanged: (typeof(settingsState)) -> (),
	onEnterLobby: () -> (),
	onReplayTape: ((string, string) -> ())?,
	onOpenShop: (() -> ())?
)
	onSettingsChangedCb = onSettingsChanged
	onEnterLobbyCb = onEnterLobby
	onReplayTapeCb = onReplayTape
	onOpenShopCb = onOpenShop
end

function MenuController.GetSettings()
	return settingsState
end

function MenuController.SyncSquadInfo(code: string, isPub: boolean, diff: string)
	squadInfo.code = code
	squadInfo.isPublic = isPub
	squadInfo.difficulty = diff

	if not menuGui then return end
	local modalRoot = menuGui:FindFirstChild("ModalRoot")
	local squadModal = if modalRoot then modalRoot:FindFirstChild("SquadModal") else nil
	local body = if squadModal then squadModal:FindFirstChild("Body") else nil
	if not body then return end

	local codeLbl = body:FindFirstChild("SquadCodeLabel")
	if codeLbl and codeLbl:IsA("TextLabel") then
		codeLbl.Text = "ACTIVE SERVER CODE: " .. squadInfo.code
	end
	local visBtn = body:FindFirstChild("Btn_Visibility")
	if visBtn and visBtn:IsA("TextButton") then
		visBtn.Text = "VISIBILITY: " .. (if squadInfo.isPublic then "PUBLIC" else "PRIVATE")
	end
	local diffBtn = body:FindFirstChild("Btn_Difficulty")
	if diffBtn and diffBtn:IsA("TextButton") then
		diffBtn.Text = "DIFFICULTY: " .. string.upper(squadInfo.difficulty)
	end
end

function MenuController.RefreshArchive()
	if not menuGui then return end
	local modalRoot = menuGui:FindFirstChild("ModalRoot")
	local archModal = if modalRoot then modalRoot:FindFirstChild("ArchiveModal") else nil
	local body = if archModal then archModal:FindFirstChild("Body") else nil
	if not body then return end

	local statsLbl = body:FindFirstChild("RunStatsLabel")
	if statsLbl and statsLbl:IsA("TextLabel") then
		statsLbl.FontFace = UiTheme.FontFaces.Mono
		statsLbl.TextColor3 = UiTheme.Palette.Ink
		if persistedRuns > 0 then
			local bestStr = "--:--"
			if persistedBestTime then
				bestStr = string.format("%02d:%02d", math.floor(persistedBestTime / 60), persistedBestTime % 60)
			end
			statsLbl.Text = string.format("RUNS COMPLETED: %d  |  BEST EVACUATION: %s", persistedRuns, bestStr)
		else
			statsLbl.Text = "RUNS COMPLETED: 0  |  NO EVACUATION RECORDED YET"
		end
	end

	local statusLbl = body:FindFirstChild("StatusState")
	if statusLbl and statusLbl:IsA("TextLabel") then
		statusLbl.FontFace = UiTheme.FontFaces.Typewriter
		if dataStatus == "loading" then
			statusLbl.Visible = true
			statusLbl.Text = "Syncing field archive from datastore..."
			statusLbl.TextColor3 = UiTheme.Palette.Ink
		elseif dataStatus == "failed" or dataStatus == "locked" or dataStatus == "newer" then
			statusLbl.Visible = true
			statusLbl.Text = "Archive offline (session only): datastore access unavailable."
			statusLbl.TextColor3 = UiTheme.Palette.Stamp
		else
			statusLbl.Visible = false
		end
	end

	local emptyLbl = body:FindFirstChild("EmptyState")
	local list = body:FindFirstChild("LogsList")
	if not (emptyLbl and emptyLbl:IsA("TextLabel") and list and list:IsA("ScrollingFrame")) then return end

	emptyLbl.FontFace = UiTheme.FontFaces.Typewriter
	emptyLbl.TextColor3 = UiTheme.Palette.Ink
	emptyLbl.Text = "No field tapes recovered yet.\nSearch Sector 0 to unlock permanent archive recordings."

	for _, c in ipairs(list:GetChildren()) do
		if c:IsA("Frame") then c:Destroy() end
	end

	local unlockedCount = 0
	for _, entry in ipairs(Config.AudioLogs) do
		local isUnlocked = persistedTapes[entry.id] == true or localPlayer:GetAttribute("Unlocked_" .. entry.id) == true
		if isUnlocked then
			unlockedCount += 1
			local card = Instance.new("Frame")
			card.Name = "Tape_" .. entry.id
			card.Size = UDim2.new(1, -12, 0, 134)
			card.BackgroundColor3 = PAPER_CARD_BG
			card.BackgroundTransparency = 0
			card.BorderSizePixel = 0
			card.ClipsDescendants = true
			card.ZIndex = 14
			card.Parent = list

			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(0, 2)
			corner.Parent = card

			local stroke = Instance.new("UIStroke")
			stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
			stroke.Color = UiTheme.Palette.Ink
			stroke.Thickness = 1
			stroke.Transparency = 0.55
			stroke.Parent = card

			local pad = Instance.new("UIPadding")
			pad.PaddingLeft = UDim.new(0, 14)
			pad.PaddingRight = UDim.new(0, 14)
			pad.PaddingTop = UDim.new(0, 10)
			pad.PaddingBottom = UDim.new(0, 10)
			pad.Parent = card

			local ttl = Instance.new("TextLabel")
			ttl.Size = UDim2.new(1, -142, 0, 28)
			ttl.BackgroundTransparency = 1
			ttl.Text = entry.title
			ttl.FontFace = UiTheme.FontFaces.Typewriter
			ttl.TextSize = 16
			ttl.TextColor3 = UiTheme.Palette.Ink
			ttl.TextXAlignment = Enum.TextXAlignment.Left
			ttl.TextYAlignment = Enum.TextYAlignment.Center
			ttl.TextTruncate = Enum.TextTruncate.AtEnd
			ttl.ZIndex = 15
			ttl.Parent = card

			local playBtn = Instance.new("TextButton")
			playBtn.Name = "Btn_ReplayTape"
			playBtn.AnchorPoint = Vector2.new(1, 0)
			playBtn.Position = UDim2.new(1, 0, 0, -2)
			playBtn.Size = UDim2.new(0, 130, 0, 44)
			playBtn.Text = "PLAY TAPE"
			playBtn.TextSize = 14
			playBtn.ZIndex = 16
			playBtn.Parent = card
			UiTheme.ApplyButton(playBtn, nil, {
				variant = "primary",
				cornerRadius = 2,
				fontFace = UiTheme.FontFaces.Button,
			})

			playBtn.Activated:Connect(function()
				AudioController.PlayOneShot("StaticBurst", 1.0, 0.55)
				if onReplayTapeCb then
					onReplayTapeCb(entry.title, entry.transcript)
				end
			end)

			local txt = Instance.new("TextLabel")
			txt.Position = UDim2.new(0, 0, 0, 46)
			txt.Size = UDim2.new(1, 0, 1, -46)
			txt.BackgroundTransparency = 1
			txt.Text = entry.transcript
			txt.FontFace = UiTheme.FontFaces.Typewriter
			txt.TextSize = 14
			txt.TextColor3 = UiTheme.Palette.Ink
			txt.TextWrapped = true
			txt.TextTruncate = Enum.TextTruncate.AtEnd
			txt.TextXAlignment = Enum.TextXAlignment.Left
			txt.TextYAlignment = Enum.TextYAlignment.Top
			txt.ZIndex = 15
			txt.Parent = card
		end
	end

	emptyLbl.Visible = (unlockedCount == 0 and dataStatus ~= "loading")
	list.Visible = (unlockedCount > 0)
end

local function applySettings(pushToServer: boolean)
	UserInputService.MouseDeltaSensitivity = settingsState.Sensitivity
	AudioController.SetBusVolume("Master", settingsState.MasterVolume)
	AudioController.SetBusVolume("SFX", settingsState.SfxVolume)
	AudioController.SetBusVolume("Ambience", settingsState.AmbienceVolume)
	LightingProfiles.SetGraphicsLow(settingsState.GraphicsLow)
	localPlayer:SetAttribute("CameraShake", cameraShakeEnabled)
	if onSettingsChangedCb then
		onSettingsChangedCb(settingsState)
	end
	if pushToServer then
		UpdateSettingsRemote:FireServer({
			Sensitivity = settingsState.Sensitivity,
			MasterVolume = settingsState.MasterVolume,
			SfxVolume = settingsState.SfxVolume,
			AmbienceVolume = settingsState.AmbienceVolume,
			GraphicsLow = settingsState.GraphicsLow,
			ReduceFlashing = settingsState.ReduceFlashing,
			AllowPlayerScares = settingsState.AllowPlayerScares,
			HideAvatarHeadgear = settingsState.HideAvatarHeadgear,
		})
	end
end

local function syncGamepadSelection(mode: UiTheme.InputMode?)
	if not menuGui or not active then return end
	local inputMode = mode or UiTheme.GetPreferredInput()
	if inputMode ~= "Gamepad" then
		local sel = GuiService.SelectedObject
		if sel and sel:IsDescendantOf(menuGui) then
			pcall(function() GuiService.SelectedObject = nil end)
		end
		return
	end

	if openModalName then
		local modalRoot = menuGui:FindFirstChild("ModalRoot")
		local target = if modalRoot then modalRoot:FindFirstChild(openModalName) else nil
		local focusTarget: GuiObject? = nil
		if target then
			if openModalName == "SettingsModal" then
				local firstTab = target:FindFirstChild("Tab_" .. activeSettingsTab, true)
				if firstTab and firstTab:IsA("GuiObject") then
					focusTarget = firstTab
				end
			elseif openModalName == "SquadModal" then
				local vis = target:FindFirstChild("Btn_Visibility", true)
				if vis and vis:IsA("GuiObject") then
					focusTarget = vis
				end
			end
			if not focusTarget then
				local closeBtn = target:FindFirstChild("Btn_Close")
				if closeBtn and closeBtn:IsA("GuiObject") then
					focusTarget = closeBtn
				end
			end
		end
		if focusTarget then
			pcall(function() GuiService.SelectedObject = focusTarget end)
		end
	else
		local list = menuGui:FindFirstChild("MenuList")
		local playBtn = if list then list:FindFirstChild("Btn_Play", true) else nil
		if playBtn and playBtn:IsA("GuiObject") then
			pcall(function() GuiService.SelectedObject = playBtn end)
		end
	end
end

local function closeAllModals()
	openModalName = nil
	if not menuGui then return end
	local modalRoot = menuGui:FindFirstChild("ModalRoot")
	if modalRoot and modalRoot:IsA("Frame") then
		modalRoot.Visible = false
		for _, c in ipairs(modalRoot:GetChildren()) do
			if c:IsA("Frame") then c.Visible = false end
		end
	end
	syncGamepadSelection()
end

local function openModal(modalName: string)
	if not menuGui then return end
	local modalRoot = menuGui:FindFirstChild("ModalRoot")
	if not (modalRoot and modalRoot:IsA("Frame")) then return end

	if modalName == "ArchiveModal" then
		MenuController.RefreshArchive()
	end

	modalRoot.Visible = true
	for _, c in ipairs(modalRoot:GetChildren()) do
		if c:IsA("Frame") then
			c.Visible = (c.Name == modalName)
		end
	end
	openModalName = modalName

	syncGamepadSelection()
end

local function buildSettingsTab(tabName: string)
	activeSettingsTab = tabName
	if not menuGui then return end
	local modalRoot = menuGui:FindFirstChild("ModalRoot")
	local sModal = if modalRoot then modalRoot:FindFirstChild("SettingsModal") else nil
	local body = if sModal then sModal:FindFirstChild("Body") else nil
	if not body then return end

	local leftTabs = body:FindFirstChild("LeftTabs")
	local rightRows = body:FindFirstChild("RightRows")
	local descBar = body:FindFirstChild("DescBar") :: TextLabel?
	if not (leftTabs and rightRows) then return end

	for _, tb in ipairs(leftTabs:GetChildren()) do
		if tb:IsA("TextButton") then
			local isSelected = (tb.Name == "Tab_" .. tabName)
			UiTheme.ApplyButton(tb, nil, {
				variant = "secondary",
				cornerRadius = 2,
				strokeColor = if isSelected then UiTheme.Palette.Signal else UiTheme.Palette.Stroke,
				textColor = if isSelected then UiTheme.Palette.Bone else UiTheme.Palette.Muted,
			})
			if isSelected then
				tb.BackgroundColor3 = UiTheme.Palette.PanelHi
				tb.BackgroundTransparency = 0.04
				tb:SetAttribute("RZ_BaseBgR", UiTheme.Palette.PanelHi.R)
				tb:SetAttribute("RZ_BaseBgG", UiTheme.Palette.PanelHi.G)
				tb:SetAttribute("RZ_BaseBgB", UiTheme.Palette.PanelHi.B)
				tb:SetAttribute("RZ_BaseTrans", 0.04)
			end
			local ic = tb:FindFirstChild("Icon")
			if ic and ic:IsA("ImageLabel") then
				ic.Visible = false
			end
			local lbl = tb:FindFirstChild("Label")
			if lbl and lbl:IsA("TextLabel") then
				lbl.Position = UDim2.new(0, 12, 0, 0)
				lbl.Size = UDim2.new(1, -24, 1, 0)
				lbl.FontFace = UiTheme.FontFaces.Button
				lbl.TextColor3 = if isSelected then UiTheme.Palette.Bone else UiTheme.Palette.Muted
				lbl.TextTruncate = Enum.TextTruncate.AtEnd
			end
		end
	end

	for _, c in ipairs(rightRows:GetChildren()) do
		if c:IsA("Frame") then c:Destroy() end
	end

	local function addStepperRow(label: string, desc: string, getValueText: () -> string, onDelta: (number) -> ())
		local row = Instance.new("Frame")
		row.Size = UDim2.new(1, -8, 0, 56)
		row.ZIndex = 14
		row.Parent = rightRows
		UiTheme.ApplyPanel(row, {
			cornerRadius = 2,
			transparency = 0.08,
			strokeColor = UiTheme.Palette.Stroke,
			strokeThickness = 1,
		})

		local lbl = Instance.new("TextLabel")
		lbl.Position = UDim2.new(0, 14, 0, 0)
		lbl.Size = UDim2.new(0.48, -14, 1, 0)
		lbl.BackgroundTransparency = 1
		lbl.Text = label
		lbl.TextXAlignment = Enum.TextXAlignment.Left
		lbl.TextTruncate = Enum.TextTruncate.AtEnd
		lbl.ZIndex = 15
		lbl.Parent = row
		UiTheme.ApplyBody(lbl, 15, UiTheme.Palette.Bone)

		local btnMinus = Instance.new("TextButton")
		btnMinus.Name = "Btn_Minus"
		btnMinus.AnchorPoint = Vector2.new(1, 0.5)
		btnMinus.Position = UDim2.new(0.71, 0, 0.5, 0)
		btnMinus.Size = UDim2.new(0, 44, 0, 44)
		btnMinus.Text = "<"
		btnMinus.TextSize = 18
		btnMinus.ZIndex = 15
		btnMinus.Parent = row
		UiTheme.ApplyButton(btnMinus, nil, {
			variant = "secondary",
			cornerRadius = 2,
			strokeColor = UiTheme.Palette.Stroke,
			fontFace = UiTheme.FontFaces.Mono,
		})

		local valLbl = Instance.new("TextLabel")
		valLbl.AnchorPoint = Vector2.new(0.5, 0.5)
		valLbl.Position = UDim2.new(0.815, 0, 0.5, 0)
		valLbl.Size = UDim2.new(0.17, 0, 1, 0)
		valLbl.BackgroundTransparency = 1
		valLbl.Text = getValueText()
		valLbl.TextTruncate = Enum.TextTruncate.AtEnd
		valLbl.ZIndex = 15
		valLbl.Parent = row
		UiTheme.ApplyMono(valLbl, 15, UiTheme.Palette.Signal)

		local btnPlus = Instance.new("TextButton")
		btnPlus.Name = "Btn_Plus"
		btnPlus.AnchorPoint = Vector2.new(1, 0.5)
		btnPlus.Position = UDim2.new(1, -6, 0.5, 0)
		btnPlus.Size = UDim2.new(0, 44, 0, 44)
		btnPlus.Text = ">"
		btnPlus.TextSize = 18
		btnPlus.ZIndex = 15
		btnPlus.Parent = row
		UiTheme.ApplyButton(btnPlus, nil, {
			variant = "secondary",
			cornerRadius = 2,
			strokeColor = UiTheme.Palette.Stroke,
			fontFace = UiTheme.FontFaces.Mono,
		})

		local function showDesc()
			if descBar then
				descBar.Text = desc
			end
		end

		local function step(dir: number)
			AudioController.PlayUiClick(1.1)
			onDelta(dir)
			applySettings(true)
			valLbl.Text = getValueText()
			UiTheme.Pop(valLbl, 1.06, 0.14)
			showDesc()
		end

		btnMinus.Activated:Connect(function() step(-1) end)
		btnPlus.Activated:Connect(function() step(1) end)
		btnMinus.SelectionGained:Connect(showDesc)
		btnPlus.SelectionGained:Connect(showDesc)
		row.MouseEnter:Connect(function()
			AudioController.PlayUiHover()
			showDesc()
		end)
	end

	if tabName == "CONTROLS" then
		addStepperRow("Camera sensitivity", "Adjusts mouse look speed in Lobby and Underground sectors.", function()
			return string.format("%.1fx", settingsState.Sensitivity)
		end, function(dir)
			settingsState.Sensitivity = math.clamp(math.floor((settingsState.Sensitivity + dir * 0.2) * 10 + 0.5) / 10, 0.4, 2.4)
		end)
	elseif tabName == "AUDIO" then
		addStepperRow("Master volume", "Global output loudness across all audio buses.", function()
			return string.format("%d%%", math.floor(settingsState.MasterVolume * 100 + 0.5))
		end, function(dir)
			settingsState.MasterVolume = math.clamp(math.floor((settingsState.MasterVolume + dir * 0.1) * 10 + 0.5) / 10, 0, 1)
		end)
		addStepperRow("SFX volume", "Footsteps, switches, doors, Echo cues, and stingers.", function()
			return string.format("%d%%", math.floor(settingsState.SfxVolume * 100 + 0.5))
		end, function(dir)
			settingsState.SfxVolume = math.clamp(math.floor((settingsState.SfxVolume + dir * 0.1) * 10 + 0.5) / 10, 0, 1)
		end)
		addStepperRow("Ambient volume", "0.0 Hz low hum and underground resonance drone.", function()
			return string.format("%d%%", math.floor(settingsState.AmbienceVolume * 100 + 0.5))
		end, function(dir)
			settingsState.AmbienceVolume = math.clamp(math.floor((settingsState.AmbienceVolume + dir * 0.1) * 10 + 0.5) / 10, 0, 1)
		end)
	elseif tabName == "VIDEO" then
		addStepperRow("Graphics low mode", "Disables Bloom and global shadows for smoother mobile performance.", function()
			return if settingsState.GraphicsLow then "LOW" else "HIGH"
		end, function()
			settingsState.GraphicsLow = not settingsState.GraphicsLow
		end)
	elseif tabName == "ACCESSIBILITY" then
		addStepperRow("Reduce flashing", "Gates every flash, alarm strobe, flashlight flicker, and glitch with gentle fades.", function()
			return if settingsState.ReduceFlashing then "ON" else "OFF"
		end, function()
			settingsState.ReduceFlashing = not settingsState.ReduceFlashing
		end)
		addStepperRow("Camera shake", "Optional impact shake during jumpscares and lift jolt. Off by default to prevent motion sickness.", function()
			return if cameraShakeEnabled then "ON" else "OFF"
		end, function()
			cameraShakeEnabled = not cameraShakeEnabled
			localPlayer:SetAttribute("CameraShake", cameraShakeEnabled)
		end)
		addStepperRow("Allow scares from players", "Allows spectators or Lobby players to trigger cosmetic Phantom Scares on you. Reduce Flashing always applies.", function()
			return if settingsState.AllowPlayerScares then "ON" else "OFF"
		end, function()
			settingsState.AllowPlayerScares = not settingsState.AllowPlayerScares
		end)
	end
end

local function startMenuCamera()
	if camConn then camConn:Disconnect() end
	local cam = workspace.CurrentCamera
	if not cam then return end
	cam.CameraType = Enum.CameraType.Scriptable

	local menuScene = workspace:FindFirstChild("MenuScene")
	local startPt = if menuScene then menuScene:FindFirstChild("MenuCamStart") else nil
	local targetPt = if menuScene then menuScene:FindFirstChild("MenuCamTarget") else nil
	local basePos = if (startPt and startPt:IsA("BasePart")) then startPt.Position else Vector3.new(5.5, 507.2, 8.5)
	local lookPos = if (targetPt and targetPt:IsA("BasePart")) then targetPt.Position else Vector3.new(-2.0, 506.5, -11.0)
	local staticCf = CFrame.lookAt(basePos, lookPos)
	cam.CFrame = staticCf

	-- Hold steady fixed framing in MenuScene (zero breathing sway for player comfort)
	camConn = RunService.RenderStepped:Connect(function()
		if not active then return end
		local c = workspace.CurrentCamera
		if not c then return end
		if c.CameraType ~= Enum.CameraType.Scriptable then
			c.CameraType = Enum.CameraType.Scriptable
		end
		c.CFrame = staticCf
	end)
end

local function isMatchServer(): boolean
	return workspace:GetAttribute("RZ_ServerRole") == "Match"
end

function MenuController.SetActive(isActive: boolean)
	if isActive and isMatchServer() then
		isActive = false
	end
	active = isActive
	if menuGui then
		menuGui.Enabled = isActive
	end
	if isActive then
		closeAllModals()
		CursorController.SetUnlockReason("Menu", true)
		LightingProfiles.Apply("Menu", false)
		AudioController.SetZoneAmbience("Menu")
		startMenuCamera()
	else
		closeAllModals()
		CursorController.SetUnlockReason("Menu", false)
		if camConn then
			camConn:Disconnect()
			camConn = nil
		end
		local cam = workspace.CurrentCamera
		if cam then
			cam.CameraType = Enum.CameraType.Custom
			local char = localPlayer.Character
			local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
			if hum then
				cam.CameraSubject = hum
			end
		end
	end
end

-- === Phone layout ===
-- The menu is designed on a 1280x720 canvas with the title stacked above the list. A phone in
-- landscape has ~280 px under the Roblox top bar, which cannot hold both at a readable scale, so on
-- touch the list starts just under the top bar and the title block moves to the right of the list.
local menuDesign: { [string]: { pos: UDim2, size: UDim2, anchor: Vector2 } } = {}
local MENU_LAYOUT_PARTS = { "TitleBlock", "MenuList", "MenuHint", "LeftBackdrop", "ModalRoot" }

local function menuScale(): number
	local g = menuGui
	local s = if g then g:FindFirstChild("RZ_DeviceScale") else nil
	return if s and s:IsA("UIScale") then math.max(s.Scale, 0.01) else 1
end

applyMenuLayout = function()
	local g = menuGui
	if not g then return end
	for _, name in ipairs(MENU_LAYOUT_PARTS) do
		local o = g:FindFirstChild(name)
		if o and o:IsA("GuiObject") and not menuDesign[name] then
			menuDesign[name] = { pos = o.Position, size = o.Size, anchor = o.AnchorPoint }
		end
	end
	local touch = UiTheme.GetPreferredInput() == "Touch"
	for name, d in pairs(menuDesign) do
		local o = g:FindFirstChild(name)
		if o and o:IsA("GuiObject") then
			o.Position, o.Size, o.AnchorPoint = d.pos, d.size, d.anchor
		end
	end
	local listLayout = g:FindFirstChild("MenuList") and (g :: any).MenuList:FindFirstChildOfClass("UIListLayout")
	if listLayout then
		-- 8 between rows on desktop; 4 on touch so six 44-unit rows fit under a phone's top bar
		listLayout.Padding = UDim.new(0, if touch then 4 else 8)
	end
	applyModalSizes()
	if not touch then return end

	-- Design units below the top bar (the menu gui ignores the inset, so it starts at the screen top)
	local top = math.ceil(GuiService.TopbarInset.Max.Y / menuScale()) + 4
	local list = g:FindFirstChild("MenuList")
	local title = g:FindFirstChild("TitleBlock")
	local hint = g:FindFirstChild("MenuHint")
	local backdrop = g:FindFirstChild("LeftBackdrop")
	local listX = 44
	local listW = 276
	if list and list:IsA("GuiObject") then
		listX = list.Position.X.Offset
		listW = list.Size.X.Offset
		list.Position = UDim2.fromOffset(listX, top)
		list.Size = UDim2.fromOffset(listW, list.Size.Y.Offset - 20)
	end
	local rightX = listX + listW + 32
	if title and title:IsA("GuiObject") then
		title.Position = UDim2.fromOffset(rightX, top)
	end
	if hint and hint:IsA("GuiObject") then
		hint.AnchorPoint = Vector2.new(0, 0)
		hint.Position = UDim2.fromOffset(rightX, top + 104)
	end
	if backdrop and backdrop:IsA("GuiObject") then
		-- the title now sits right of the list: widen the dark backdrop so it stays on a calm surface
		backdrop.Size = UDim2.new(0, rightX + 320, 1, 0)
	end
	local modalRoot = g:FindFirstChild("ModalRoot")
	if modalRoot and modalRoot:IsA("GuiObject") then
		-- modals are sized as a share of ModalRoot: keep that area under the top bar so headers and
		-- close buttons are never behind the Roblox menu buttons
		modalRoot.Position = UDim2.fromOffset(0, top)
		modalRoot.Size = UDim2.new(1, 0, 1, -top)
	end
end

-- Modals take 86% of the screen on desktop; a phone has no room to spare, so they grow to 96%.
applyModalSizes = function()
	local g = menuGui
	local root = if g then g:FindFirstChild("ModalRoot") else nil
	if not root then return end
	local share = if UiTheme.GetPreferredInput() == "Touch" then 0.96 else 0.86
	for _, m in ipairs(root:GetChildren()) do
		if m:IsA("Frame") and string.sub(m.Name, -5) == "Modal" then
			m.Size = UDim2.fromScale(share, share)
		end
	end
end

bindMenuLayout = function()
	local g = menuGui
	if not g then return end
	applyMenuLayout()
	GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(applyMenuLayout)
	local function watchScale(s: Instance)
		if s:IsA("UIScale") and s.Name == "RZ_DeviceScale" then
			s:GetPropertyChangedSignal("Scale"):Connect(applyMenuLayout)
			applyMenuLayout()
		end
	end
	for _, c in ipairs(g:GetChildren()) do watchScale(c) end
	g.ChildAdded:Connect(watchScale)
end

function MenuController.Init()
	local playerGui = localPlayer:WaitForChild("PlayerGui")
	menuGui = playerGui:WaitForChild("MainMenuGui", 10) :: ScreenGui?
	if not menuGui then return end

	UiTheme.ApplySelectionStyle(menuGui)

	-- Wire Facility Terminal v3 menu buttons (PLAY primary, secondary rows plain)
	local menuList = menuGui:FindFirstChild("MenuList")
	if menuList then
		for _, desc in ipairs(menuList:GetDescendants()) do
			if desc:IsA("TextButton") and string.sub(desc.Name, 1, 4) == "Btn_" then
				local btn = desc
				local isPrimary = (btn.Name == "Btn_Play")
				UiTheme.ApplyButton(btn, nil, {
					variant = if isPrimary then "primary" else "secondary",
					cornerRadius = 2,
					strokeColor = if isPrimary then UiTheme.Palette.Bone else UiTheme.Palette.Stroke,
				})
				local icon = btn:FindFirstChild("Icon")
				if icon and icon:IsA("ImageLabel") then
					if isPrimary then
						icon.Image = UiTheme.Icons.play
						icon.ImageColor3 = UiTheme.Palette.Bone
						icon.Visible = true
					else
						icon.Visible = false
					end
				end
				local lbl = btn:FindFirstChild("Label")
				if lbl and lbl:IsA("TextLabel") then
					lbl.FontFace = UiTheme.FontFaces.Button
					lbl.TextColor3 = UiTheme.Palette.Bone
				end

				btn.MouseEnter:Connect(function()
					AudioController.PlayUiHover()
				end)
				btn.SelectionGained:Connect(function()
					AudioController.PlayUiHover()
				end)

				btn.Activated:Connect(function()
					AudioController.PlayUiClick(0.95)
					if btn.Name == "Btn_Play" then
						MenuActionRemote:FireServer("EnterLobby")
						if onEnterLobbyCb then onEnterLobbyCb() end
					elseif btn.Name == "Btn_Squad" then
						openModal("SquadModal")
					elseif btn.Name == "Btn_Manual" then
						openModal("ManualModal")
					elseif btn.Name == "Btn_Archive" then
						openModal("ArchiveModal")
					elseif btn.Name == "Btn_Shop" then
						closeAllModals()
						if onOpenShopCb then onOpenShopCb() end
					elseif btn.Name == "Btn_Settings" then
						buildSettingsTab("CONTROLS")
						openModal("SettingsModal")
					end
				end)
			end
		end
	end

	local modalRoot = menuGui:FindFirstChild("ModalRoot")
	if modalRoot then
		for _, modal in ipairs(modalRoot:GetChildren()) do
			if modal:IsA("Frame") then
				if modal.Name == "ManualModal" then
					stylePaperModal(modal, "CLASSIFIED")
				elseif modal.Name == "ArchiveModal" then
					stylePaperModal(modal, "RECOVERED")
				else
					UiTheme.ApplyPanel(modal, {
						cornerRadius = 2,
						transparency = 0.06,
						strokeColor = UiTheme.Palette.Stroke,
					})
					local topAccent = modal:FindFirstChild("ModalTopAccent")
					if topAccent then
						topAccent:Destroy()
					end
				end

				local closeBtn = modal:FindFirstChild("Btn_Close")
				if closeBtn and closeBtn:IsA("TextButton") then
					closeBtn.Size = UDim2.fromOffset(44, 44)
					local isPaper = (modal.Name == "ManualModal" or modal.Name == "ArchiveModal")
					if isPaper then
						-- Paper layer: an inked X on the sheet, not a dark terminal key pasted onto paper.
						closeBtn.BackgroundTransparency = 1
						closeBtn.AutoButtonColor = false
						closeBtn.Text = "X"
						closeBtn.FontFace = UiTheme.FontFaces.Typewriter
						closeBtn.TextSize = 20
						closeBtn.TextColor3 = UiTheme.Palette.Ink
						for _, d in ipairs(closeBtn:GetChildren()) do
							if d:IsA("UIStroke") or d:IsA("UIGradient") or d:IsA("ImageLabel") then
								d:Destroy()
							end
						end
						local inkStroke = Instance.new("UIStroke")
						inkStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
						inkStroke.Color = UiTheme.Palette.Ink
						inkStroke.Transparency = 0.45
						inkStroke.Thickness = 1
						inkStroke.Parent = closeBtn
						closeBtn.MouseEnter:Connect(function()
							closeBtn.TextColor3 = UiTheme.Palette.Stamp
							inkStroke.Color = UiTheme.Palette.Stamp
						end)
						closeBtn.MouseLeave:Connect(function()
							closeBtn.TextColor3 = UiTheme.Palette.Ink
							inkStroke.Color = UiTheme.Palette.Ink
						end)
					else
						UiTheme.ApplyButton(closeBtn, nil, {
							variant = "danger",
							cornerRadius = 2,
							fontFace = UiTheme.FontFaces.Button,
						})
					end
					closeBtn.Activated:Connect(function()
						AudioController.PlayUiClick(0.9)
						closeAllModals()
					end)
				end
			end
		end

		local squadModal = modalRoot:FindFirstChild("SquadModal")
		local squadBody = if squadModal then squadModal:FindFirstChild("Body") else nil
		if squadBody then
			local codeLbl = squadBody:FindFirstChild("SquadCodeLabel")
			if codeLbl and codeLbl:IsA("TextLabel") then
				UiTheme.ApplyPanel(codeLbl, {
					bg = UiTheme.Palette.Bg,
					cornerRadius = 2,
					strokeColor = UiTheme.Palette.Stroke,
					transparency = 0.08,
				})
				UiTheme.ApplyMono(codeLbl, 15, UiTheme.Palette.Signal)
			end
			local visBtn = squadBody:FindFirstChild("Btn_Visibility") :: TextButton?
			local diffBtn = squadBody:FindFirstChild("Btn_Difficulty") :: TextButton?
			local enterBtn = squadBody:FindFirstChild("Btn_EnterLobbyFromSquad") :: TextButton?
			if visBtn then
				UiTheme.ApplyButton(visBtn, nil, {
					variant = "secondary",
					cornerRadius = 2,
					strokeColor = UiTheme.Palette.Stroke,
					fontFace = UiTheme.FontFaces.Button,
				})
				visBtn.Activated:Connect(function()
					AudioController.PlayUiClick(1.05)
					MenuActionRemote:FireServer("SetSquadSettings", not squadInfo.isPublic, squadInfo.difficulty)
				end)
			end
			if diffBtn then
				UiTheme.ApplyButton(diffBtn, nil, {
					variant = "secondary",
					cornerRadius = 2,
					strokeColor = UiTheme.Palette.Stroke,
					fontFace = UiTheme.FontFaces.Button,
				})
				diffBtn.Activated:Connect(function()
					AudioController.PlayUiClick(1.05)
					local nextDiff = if squadInfo.difficulty == "Standard" then "Hardcore" else "Standard"
					MenuActionRemote:FireServer("SetSquadSettings", squadInfo.isPublic, nextDiff)
				end)
			end
			if enterBtn then
				UiTheme.ApplyButton(enterBtn, nil, {
					variant = "primary",
					cornerRadius = 2,
					fontFace = UiTheme.FontFaces.Button,
				})
				enterBtn.Activated:Connect(function()
					AudioController.PlayUiClick(0.95)
					closeAllModals()
					MenuActionRemote:FireServer("EnterLobby")
					if onEnterLobbyCb then onEnterLobbyCb() end
				end)
			end
		end

		local sModal = modalRoot:FindFirstChild("SettingsModal")
		local sBody = if sModal then sModal:FindFirstChild("Body") else nil
		if sBody then
			local leftTabs = sBody:FindFirstChild("LeftTabs")
			if leftTabs and leftTabs:IsA("GuiObject") then
				UiTheme.ApplyPanel(leftTabs, { bg = UiTheme.Palette.Bg, cornerRadius = 2, strokeColor = UiTheme.Palette.Stroke, transparency = 0.08 })
				for _, tabName in ipairs({ "CONTROLS", "AUDIO", "VIDEO", "ACCESSIBILITY" }) do
					local tb = leftTabs:FindFirstChild("Tab_" .. tabName)
					if tb and tb:IsA("TextButton") then
						tb.Activated:Connect(function()
							AudioController.PlayUiClick(1.15)
							buildSettingsTab(tabName)
						end)
					end
				end
			end
			local rightRows = sBody:FindFirstChild("RightRows")
			if rightRows and rightRows:IsA("GuiObject") then
				UiTheme.ApplyPanel(rightRows, { bg = UiTheme.Palette.Bg, cornerRadius = 2, strokeColor = UiTheme.Palette.Stroke, transparency = 0.08 })
			end
			local descBar = sBody:FindFirstChild("DescBar")
			if descBar and descBar:IsA("TextLabel") then
				UiTheme.ApplyPanel(descBar, { bg = UiTheme.Palette.Bg, cornerRadius = 2, strokeColor = UiTheme.Palette.Stroke, transparency = 0.08 })
				UiTheme.ApplyBody(descBar, 14, UiTheme.Palette.Muted)
			end
			local bottomBar = sBody:FindFirstChild("BottomBar")
			if bottomBar then
				local btnBack = bottomBar:FindFirstChild("Btn_Back") :: TextButton?
				local btnReset = bottomBar:FindFirstChild("Btn_Reset") :: TextButton?
				if btnBack then
					UiTheme.ApplyButton(btnBack, nil, {
						variant = "secondary",
						cornerRadius = 2,
						strokeColor = UiTheme.Palette.Stroke,
						fontFace = UiTheme.FontFaces.Button,
					})
					btnBack.Activated:Connect(function()
						AudioController.PlayUiClick(0.9)
						closeAllModals()
					end)
				end
				if btnReset then
					UiTheme.ApplyButton(btnReset, nil, {
						variant = "danger",
						cornerRadius = 2,
						fontFace = UiTheme.FontFaces.Button,
					})
					btnReset.Activated:Connect(function()
						AudioController.PlayUiClick(0.85)
						local def = Config.GetDefaultSettings()
						settingsState.Sensitivity = def.Sensitivity
						settingsState.MasterVolume = def.MasterVolume
						settingsState.SfxVolume = def.SfxVolume
						settingsState.AmbienceVolume = def.AmbienceVolume
						settingsState.GraphicsLow = def.GraphicsLow
						settingsState.ReduceFlashing = def.ReduceFlashing
						settingsState.AllowPlayerScares = def.AllowPlayerScares
						settingsState.HideAvatarHeadgear = def.HideAvatarHeadgear
						cameraShakeEnabled = false
						localPlayer:SetAttribute("CameraShake", false)
						applySettings(true)
						buildSettingsTab(activeSettingsTab)
					end)
				end
			end
		end
	end

	-- Receive persisted PlayerDataSync from server
	PlayerDataSyncRemote.OnClientEvent:Connect(function(payload: any)
		if typeof(payload) ~= "table" then return end
		dataStatus = tostring(payload.status or "failed")
		if typeof(payload.settings) == "table" then
			local s = payload.settings
			if typeof(s.Sensitivity) == "number" then settingsState.Sensitivity = s.Sensitivity end
			if typeof(s.MasterVolume) == "number" then settingsState.MasterVolume = s.MasterVolume end
			if typeof(s.SfxVolume) == "number" then settingsState.SfxVolume = s.SfxVolume end
			if typeof(s.AmbienceVolume) == "number" then settingsState.AmbienceVolume = s.AmbienceVolume end
			if typeof(s.GraphicsLow) == "boolean" then settingsState.GraphicsLow = s.GraphicsLow end
			if typeof(s.ReduceFlashing) == "boolean" then settingsState.ReduceFlashing = s.ReduceFlashing end
			if typeof(s.AllowPlayerScares) == "boolean" then settingsState.AllowPlayerScares = s.AllowPlayerScares end
			if typeof(s.HideAvatarHeadgear) == "boolean" then settingsState.HideAvatarHeadgear = s.HideAvatarHeadgear end
			applySettings(false)
			if openModalName == "SettingsModal" then
				buildSettingsTab(activeSettingsTab)
			end
		end
		if typeof(payload.unlockedTapes) == "table" then
			table.clear(persistedTapes)
			for _, id in ipairs(payload.unlockedTapes) do
				if typeof(id) == "string" then
					persistedTapes[id] = true
				end
			end
		end
		if typeof(payload.bestTime) == "number" then
			persistedBestTime = payload.bestTime
		end
		if typeof(payload.runs) == "number" then
			persistedRuns = payload.runs
		end
		if openModalName == "ArchiveModal" then
			MenuController.RefreshArchive()
		end
	end)

	UiTheme.OnPreferredInputChanged(function(mode)
		syncGamepadSelection(mode)
		applyMenuLayout()
	end, false)
	bindMenuLayout()

	UserInputService.InputBegan:Connect(function(input, gp)
		if gp then return end
		if active and openModalName and (input.KeyCode == Enum.KeyCode.Backspace or input.KeyCode == Enum.KeyCode.ButtonB or input.KeyCode == Enum.KeyCode.Escape) then
			closeAllModals()
		end
	end)

	workspace:GetAttributeChangedSignal("RZ_ServerRole"):Connect(function()
		if isMatchServer() and active then
			MenuController.SetActive(false)
		end
	end)

	applySettings(false)
	MenuController.SetActive(not isMatchServer())
end

return MenuController
