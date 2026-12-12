--!strict
-- StarterPlayerScripts.RZ_Client.MenuController
-- Static MenuScene camera (zero breathing sway), slanted torn-tape brush-wipe tweens, persisted Settings & Archive via DataService

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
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
local active = true
local openModalName: string? = nil
local activeSettingsTab = "CONTROLS"
local camConn: RBXScriptConnection? = nil

local MOTION = {
	HoverIn = TweenInfo.new(0.14, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
	HoverOut = TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.In),
	ModalIn = TweenInfo.new(0.22, Enum.EasingStyle.Quint, Enum.EasingDirection.Out),
}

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
		visBtn.Text = "VISIBILITY: " .. (if squadInfo.isPublic then "PUBLIC" else "PRIVATE") .. " (CLICK TO TOGGLE)"
	end
	local diffBtn = body:FindFirstChild("Btn_Difficulty")
	if diffBtn and diffBtn:IsA("TextButton") then
		diffBtn.Text = "DIFFICULTY: " .. string.upper(squadInfo.difficulty) .. " (CLICK TO TOGGLE)"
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
		if dataStatus == "loading" then
			statusLbl.Visible = true
			statusLbl.Text = "SYNCING FIELD ARCHIVE FROM DATASTORE..."
			statusLbl.TextColor3 = Config.Colors.CyanZero
		elseif dataStatus == "failed" or dataStatus == "locked" or dataStatus == "newer" then
			statusLbl.Visible = true
			statusLbl.Text = "ARCHIVE OFFLINE (SESSION ONLY): DATASTORE ACCESS UNAVAILABLE"
			statusLbl.TextColor3 = Config.Colors.WarnAmber
		else
			statusLbl.Visible = false
		end
	end

	local emptyLbl = body:FindFirstChild("EmptyState")
	local list = body:FindFirstChild("LogsList")
	if not (emptyLbl and emptyLbl:IsA("TextLabel") and list and list:IsA("ScrollingFrame")) then return end

	for _, c in ipairs(list:GetChildren()) do
		if c:IsA("Frame") then c:Destroy() end
	end

	local unlockedCount = 0
	for _, entry in ipairs(Config.AudioLogs) do
		local isUnlocked = persistedTapes[entry.id] == true or localPlayer:GetAttribute("Unlocked_" .. entry.id) == true
		if isUnlocked then
			unlockedCount += 1
			local card = Instance.new("Frame")
			card.Size = UDim2.new(1, -12, 0, 128)
			card.BackgroundColor3 = Config.Colors.InkDark
			card.BackgroundTransparency = 0.1
			card.BorderSizePixel = 0
			card.ClipsDescendants = true
			card.ZIndex = 14
			card.Parent = list

			local cardBg = Instance.new("ImageLabel")
			cardBg.Name = "CardGrungeBg"
			cardBg.Size = UDim2.fromScale(1, 1)
			cardBg.BackgroundTransparency = 1
			cardBg.Image = Config.ImageAssets.DocAudioLogCard
			cardBg.ImageTransparency = 0.14
			cardBg.ScaleType = Enum.ScaleType.Crop
			cardBg.ZIndex = 14
			cardBg.Parent = card

			local st = Instance.new("UIStroke")
			st.Color = Config.Colors.CyanZero
			st.Transparency = 0.55
			st.Parent = card

			local pad = Instance.new("UIPadding")
			pad.PaddingLeft = UDim.new(0, 12)
			pad.PaddingRight = UDim.new(0, 12)
			pad.PaddingTop = UDim.new(0, 8)
			pad.PaddingBottom = UDim.new(0, 8)
			pad.Parent = card

			local ttl = Instance.new("TextLabel")
			ttl.Size = UDim2.new(0.72, 0, 0, 26)
			ttl.BackgroundTransparency = 1
			ttl.Font = Enum.Font.Oswald
			ttl.Text = entry.title
			ttl.TextColor3 = Config.Colors.CyanZero
			ttl.TextSize = 18
			ttl.TextXAlignment = Enum.TextXAlignment.Left
			ttl.ZIndex = 15
			ttl.Parent = card

			local playBtn = Instance.new("TextButton")
			playBtn.Name = "Btn_ReplayTape"
			playBtn.AnchorPoint = Vector2.new(1, 0)
			playBtn.Position = UDim2.new(1, 0, 0, 0)
			playBtn.Size = UDim2.new(0, 118, 0, 32)
			playBtn.BackgroundColor3 = Config.Colors.InkDark
			playBtn.BorderSizePixel = 0
			playBtn.Font = Enum.Font.Oswald
			playBtn.Text = "PLAY TAPE"
			playBtn.TextColor3 = Config.Colors.BoneWhite
			playBtn.TextSize = 15
			playBtn.ZIndex = 16
			playBtn.Parent = card

			local btnStroke = Instance.new("UIStroke")
			btnStroke.Color = Config.Colors.CyanZero
			btnStroke.Transparency = 0.45
			btnStroke.Parent = playBtn

			playBtn.Activated:Connect(function()
				AudioController.PlayOneShot("StaticBurst", 1.0, 0.55)
				if onReplayTapeCb then
					onReplayTapeCb(entry.title, entry.transcript)
				end
			end)

			local txt = Instance.new("TextLabel")
			txt.Position = UDim2.new(0, 0, 0, 34)
			txt.Size = UDim2.new(1, 0, 1, -34)
			txt.BackgroundTransparency = 1
			txt.Font = Enum.Font.SpecialElite
			txt.Text = entry.transcript
			txt.TextColor3 = Config.Colors.BoneWhite
			txt.TextSize = 15
			txt.TextWrapped = true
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
	local list = menuGui:FindFirstChild("MenuList")
	local playBtn = if list then list:FindFirstChild("Btn_Play", true) else nil
	if playBtn and playBtn:IsA("GuiObject") and active then
		if string.find(UserInputService:GetLastInputType().Name, "Gamepad") then
			pcall(function() GuiService.SelectedObject = playBtn end)
		else
			pcall(function() GuiService.SelectedObject = nil end)
		end
	end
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

	local target = modalRoot:FindFirstChild(modalName)
	local closeBtn = if target then target:FindFirstChild("Btn_Close") else nil
	if closeBtn and closeBtn:IsA("GuiObject") then
		if string.find(UserInputService:GetLastInputType().Name, "Gamepad") then
			pcall(function() GuiService.SelectedObject = closeBtn end)
		end
	end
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
			local accent = if isSelected then UiTheme.Palette.TealBright else UiTheme.Palette.BorderMuted
			UiTheme.ApplyButton(tb, accent, {
				fillMix = if isSelected then 0.28 else 0.08,
				textColor = if isSelected then UiTheme.Palette.Bone else UiTheme.Palette.BoneMuted,
				strokeThickness = if isSelected then 1.8 else 1.2,
			})
			local ic = tb:FindFirstChild("Icon")
			if ic and ic:IsA("ImageLabel") then
				ic.ImageColor3 = if isSelected then UiTheme.Palette.TealBright else UiTheme.Palette.BoneMuted
			end
			local lbl = tb:FindFirstChild("Label")
			if lbl and lbl:IsA("TextLabel") then
				lbl.TextColor3 = if isSelected then UiTheme.Palette.Bone else UiTheme.Palette.BoneMuted
			end
		end
	end

	for _, c in ipairs(rightRows:GetChildren()) do
		if c:IsA("Frame") then c:Destroy() end
	end

	local function addStepperRow(label: string, desc: string, getValueText: () -> string, onDelta: (number) -> ())
		local row = Instance.new("Frame")
		row.Size = UDim2.new(1, -8, 0, 48)
		row.ZIndex = 14
		row.Parent = rightRows
		UiTheme.ApplyPanel(row, {
			accent = UiTheme.Palette.BorderMuted,
			bg = UiTheme.Palette.BgPanel,
			transparency = 0.10,
			withScratches = true,
			strokeThickness = 1.0,
		})

		local lbl = Instance.new("TextLabel")
		lbl.Position = UDim2.new(0, 12, 0, 0)
		lbl.Size = UDim2.new(0.48, -12, 1, 0)
		lbl.BackgroundTransparency = 1
		lbl.Font = Enum.Font.Arimo
		lbl.Text = label
		lbl.TextColor3 = UiTheme.Palette.Bone
		lbl.TextSize = 18
		lbl.TextXAlignment = Enum.TextXAlignment.Left
		lbl.ZIndex = 15
		lbl.Parent = row

		local btnMinus = Instance.new("TextButton")
		btnMinus.AnchorPoint = Vector2.new(1, 0.5)
		btnMinus.Position = UDim2.new(0.72, 0, 0.5, 0)
		btnMinus.Size = UDim2.new(0, 44, 0, 40)
		btnMinus.Font = Enum.Font.Oswald
		btnMinus.Text = "<"
		btnMinus.TextSize = 22
		btnMinus.ZIndex = 15
		btnMinus.Parent = row
		UiTheme.ApplyButton(btnMinus, UiTheme.Palette.Teal, { fillMix = 0.14, textColor = UiTheme.Palette.TealBright })

		local valLbl = Instance.new("TextLabel")
		valLbl.AnchorPoint = Vector2.new(0.5, 0.5)
		valLbl.Position = UDim2.new(0.83, 0, 0.5, 0)
		valLbl.Size = UDim2.new(0.18, 0, 1, 0)
		valLbl.BackgroundTransparency = 1
		valLbl.Font = Enum.Font.SpecialElite
		valLbl.Text = getValueText()
		valLbl.TextColor3 = UiTheme.Palette.Bone
		valLbl.TextSize = 18
		valLbl.ZIndex = 15
		valLbl.Parent = row

		local btnPlus = Instance.new("TextButton")
		btnPlus.AnchorPoint = Vector2.new(1, 0.5)
		btnPlus.Position = UDim2.new(1, -6, 0.5, 0)
		btnPlus.Size = UDim2.new(0, 44, 0, 40)
		btnPlus.Font = Enum.Font.Oswald
		btnPlus.Text = ">"
		btnPlus.TextSize = 22
		btnPlus.ZIndex = 15
		btnPlus.Parent = row
		UiTheme.ApplyButton(btnPlus, UiTheme.Palette.Teal, { fillMix = 0.14, textColor = UiTheme.Palette.TealBright })

		local function step(dir: number)
			AudioController.PlayUiClick(1.1)
			onDelta(dir)
			applySettings(true)
			valLbl.Text = getValueText()
			if descBar then descBar.Text = desc end
		end

		btnMinus.Activated:Connect(function() step(-1) end)
		btnPlus.Activated:Connect(function() step(1) end)
		row.MouseEnter:Connect(function()
			AudioController.PlayUiHover()
			if descBar then descBar.Text = desc end
		end)
	end

	if tabName == "CONTROLS" then
		addStepperRow("Camera Sensitivity", "Adjusts mouse look speed in Lobby and Underground sectors.", function()
			return string.format("%.1fx", settingsState.Sensitivity)
		end, function(dir)
			settingsState.Sensitivity = math.clamp(math.floor((settingsState.Sensitivity + dir * 0.2) * 10 + 0.5) / 10, 0.4, 2.4)
		end)
	elseif tabName == "AUDIO" then
		addStepperRow("Master Volume", "Global output loudness across all audio buses.", function()
			return string.format("%d%%", math.floor(settingsState.MasterVolume * 100 + 0.5))
		end, function(dir)
			settingsState.MasterVolume = math.clamp(math.floor((settingsState.MasterVolume + dir * 0.1) * 10 + 0.5) / 10, 0, 1)
		end)
		addStepperRow("SFX Volume", "Footsteps, switches, doors, Echo cues, and stingers.", function()
			return string.format("%d%%", math.floor(settingsState.SfxVolume * 100 + 0.5))
		end, function(dir)
			settingsState.SfxVolume = math.clamp(math.floor((settingsState.SfxVolume + dir * 0.1) * 10 + 0.5) / 10, 0, 1)
		end)
		addStepperRow("Ambient Volume", "0.0 Hz low hum and underground resonance drone.", function()
			return string.format("%d%%", math.floor(settingsState.AmbienceVolume * 100 + 0.5))
		end, function(dir)
			settingsState.AmbienceVolume = math.clamp(math.floor((settingsState.AmbienceVolume + dir * 0.1) * 10 + 0.5) / 10, 0, 1)
		end)
	elseif tabName == "VIDEO" then
		addStepperRow("Graphics Low Mode", "Disables Bloom and global shadows for smoother mobile performance.", function()
			return if settingsState.GraphicsLow then "LOW" else "HIGH"
		end, function()
			settingsState.GraphicsLow = not settingsState.GraphicsLow
		end)
	elseif tabName == "ACCESSIBILITY" then
		addStepperRow("Reduce Flashing", "Gates every flash, alarm strobe, flashlight flicker, and camera punch with gentle fades.", function()
			return if settingsState.ReduceFlashing then "ON" else "OFF"
		end, function()
			settingsState.ReduceFlashing = not settingsState.ReduceFlashing
		end)
		addStepperRow("Camera Shake", "Optional impact shake during jumpscares and lift jolt. OFF by default to prevent motion sickness.", function()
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

function MenuController.Init()
	local playerGui = localPlayer:WaitForChild("PlayerGui")
	menuGui = playerGui:WaitForChild("MainMenuGui", 10) :: ScreenGui?
	if not menuGui then return end

	-- Wire slanted torn-tape menu buttons (works whether direct children or inside Row_* containers)
	local menuList = menuGui:FindFirstChild("MenuList")
	if menuList then
		for _, desc in ipairs(menuList:GetDescendants()) do
			if desc:IsA("TextButton") and string.sub(desc.Name, 1, 4) == "Btn_" then
				local btn = desc
				local brush = btn:FindFirstChild("BrushFill") :: Frame?
				local lbl = btn:FindFirstChild("Label") :: TextLabel?
				local icon = btn:FindFirstChild("Icon") :: ImageLabel?
				local sc = btn:FindFirstChild("HoverScale") :: UIScale?
				local torn = btn:FindFirstChild("TornEdgeRight")

				if brush then
					brush.BackgroundColor3 = UiTheme.DarkTint(UiTheme.Palette.Crimson, 0.35)
				end

				local function setHover(hovered: boolean)
					if hovered then
						AudioController.PlayUiHover()
					end
					if brush then
						TweenService:Create(brush, if hovered then MOTION.HoverIn else MOTION.HoverOut, {
							Size = if hovered then UDim2.fromScale(1, 1) else UDim2.fromScale(0, 1),
						}):Play()
					end
					if torn then
						for _, tooth in ipairs(torn:GetChildren()) do
							if tooth:IsA("Frame") then
								tooth.BackgroundColor3 = if hovered then UiTheme.DarkTint(UiTheme.Palette.Crimson, 0.35) else UiTheme.Palette.BgDeep
							end
						end
					end
					if lbl then
						lbl.TextColor3 = if hovered then UiTheme.Palette.Bone else UiTheme.Palette.Bone
					end
					if icon then
						icon.ImageColor3 = if hovered then UiTheme.Palette.CrimsonBright else UiTheme.Palette.TealBright
					end
					if sc then
						TweenService:Create(sc, if hovered then MOTION.HoverIn else MOTION.HoverOut, {
							Scale = if hovered then 1.03 else 1.0,
						}):Play()
					end
				end

				btn.MouseEnter:Connect(function() setHover(true) end)
				btn.MouseLeave:Connect(function() setHover(false) end)
				btn.SelectionGained:Connect(function() setHover(true) end)
				btn.SelectionLost:Connect(function() setHover(false) end)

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
				local closeBtn = modal:FindFirstChild("Btn_Close")
				if closeBtn and closeBtn:IsA("TextButton") then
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
			local visBtn = squadBody:FindFirstChild("Btn_Visibility") :: TextButton?
			local diffBtn = squadBody:FindFirstChild("Btn_Difficulty") :: TextButton?
			local enterBtn = squadBody:FindFirstChild("Btn_EnterLobbyFromSquad") :: TextButton?
			if visBtn then
				visBtn.Activated:Connect(function()
					AudioController.PlayUiClick(1.05)
					MenuActionRemote:FireServer("SetSquadSettings", not squadInfo.isPublic, squadInfo.difficulty)
				end)
			end
			if diffBtn then
				diffBtn.Activated:Connect(function()
					AudioController.PlayUiClick(1.05)
					local nextDiff = if squadInfo.difficulty == "Standard" then "Hardcore" else "Standard"
					MenuActionRemote:FireServer("SetSquadSettings", squadInfo.isPublic, nextDiff)
				end)
			end
			if enterBtn then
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
			if leftTabs then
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
			local bottomBar = sBody:FindFirstChild("BottomBar")
			if bottomBar then
				local btnBack = bottomBar:FindFirstChild("Btn_Back") :: TextButton?
				local btnReset = bottomBar:FindFirstChild("Btn_Reset") :: TextButton?
				if btnBack then
					btnBack.Activated:Connect(function()
						AudioController.PlayUiClick(0.9)
						closeAllModals()
					end)
				end
				if btnReset then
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

	UserInputService.InputBegan:Connect(function(input, gp)
		if gp then return end
		if active and openModalName and (input.KeyCode == Enum.KeyCode.Backspace or input.KeyCode == Enum.KeyCode.ButtonB) then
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
