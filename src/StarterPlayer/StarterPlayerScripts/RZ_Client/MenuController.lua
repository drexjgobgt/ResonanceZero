--!strict
-- StarterPlayerScripts.RZ_Client.MenuController
-- Menu backdrop: a client-only corridor set lit only by this module, with a very slow camera push
-- (no sway, held still under Reduced Motion). Facility Terminal v3 + Paper Archive modals,
-- PreferredInput gamepad focus, persisted Settings & Archive via DataService.
-- Title font choice: Oswald Bold (UiTheme.FontFaces.Title) is used for "RESONANCE ZERO" so the
-- main menu reads like stenciled Sector 0 facility bulkhead signage in the base terminal layer,
-- reserving SpecialElite strictly for the Paper Archive layer (Field Manual and Audio Archive).

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TextService = game:GetService("TextService")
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
local LiftSceneController = require(script.Parent:WaitForChild("LiftSceneController")) -- owns the client Echo poser
local LightingProfiles = require(script.Parent:WaitForChild("LightingProfiles"))

local MenuController = {}

local localPlayer = Players.LocalPlayer
local menuGui: ScreenGui? = nil
local backdropGui: ScreenGui? = nil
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

-- === Menu set ===
-- A corridor far above the map, so no map light reaches it and every light in frame belongs to this
-- module. The composition keeps the left third dark for the menu; the doorway is the focal point.
local SET_ORIGIN = CFrame.new(0, 1400, 0)
local CAM_POS = Vector3.new(1.4, 4.7, 4)
local CAM_LOOK = Vector3.new(-12.6, 4.9, -44) -- yawed left so the doorway sits right of the menu column
local CAM_FOV = 50
local PUSH_STUDS = 3.2
local PUSH_PERIOD = 64 -- seconds, there and back

local menuSet: Folder? = nil
local menuGrade: ColorCorrectionEffect? = nil
local menuSetToken = 0
local savedFov: number? = nil
local hallLights: { [Light]: number } = {}
local doorLights: { [Light]: number } = {}
local figure: Model? = nil
local figureRest: CFrame? = nil
local echoRig: LiftSceneController.EchoRig? = nil
local shadowRig: LiftSceneController.EchoRig? = nil
local showBeat: (number) -> ()
local figureBeat = 1

local function setPart(parent: Instance, name: string, size: Vector3, pos: Vector3, color: Color3, material: Enum.Material): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = SET_ORIGIN * CFrame.new(pos)
	p.Color = color
	p.Material = material
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	return p
end

local function stripClone(src: Instance): Instance
	local c = src:Clone()
	for _, d in ipairs(c:GetDescendants()) do
		if d:IsA("Light") or d:IsA("LuaSourceContainer") then
			d:Destroy()
		elseif d:IsA("BasePart") then
			d.Anchored = true
			d.CanCollide = false
			d.CanQuery = false
			d.CanTouch = false
		end
	end
	return c
end

local function addSpot(host: BasePart, face: Enum.NormalId, color: Color3, brightness: number, range: number, angle: number, shadows: boolean): SpotLight
	local l = Instance.new("SpotLight")
	l.Face = face
	l.Color = color
	l.Brightness = brightness
	l.Range = range
	l.Angle = angle
	l.Shadows = shadows
	l.Parent = host
	return l
end

local function addPoint(host: BasePart, color: Color3, brightness: number, range: number): PointLight
	local l = Instance.new("PointLight")
	l.Color = color
	l.Brightness = brightness
	l.Range = range
	l.Shadows = false
	l.Parent = host
	return l
end

local function placeModelCentre(model: Model, centre: CFrame)
	local box = model:GetBoundingBox()
	model:PivotTo(centre * box:ToObjectSpace(model:GetPivot()))
end

-- Reuses the transmitter console, cables and grime already in MenuScene; the set still reads without them.
-- MenuScene sits 500 studs up and streams in part by part: ask for it, then clone only complete models.
local MENU_SCENE_POS = Vector3.new(0, 501, -13)

local function waitForParts(model: Instance, names: { string }, timeout: number): boolean
	local deadline = os.clock() + timeout
	repeat
		local missing = false
		for _, n in ipairs(names) do
			if not model:FindFirstChild(n, true) then missing = true end
		end
		if not missing then return true end
		task.wait(0.2)
	until os.clock() > deadline
	return false
end

local function dressMenuSet(root: Folder, token: number)
	task.spawn(function()
		pcall(function()
			localPlayer:RequestStreamAroundAsync(MENU_SCENE_POS, 8)
		end)
	end)
	local scene = workspace:WaitForChild("MenuScene", 20)
	if token ~= menuSetToken or not scene then return end
	local dressing = scene:WaitForChild("RZ_Dressing", 10)
	local console = if dressing then dressing:WaitForChild("RZ_MNU_Transmitter_01", 10) else nil
	if console then
		waitForParts(console, { "tx_desk", "tx_crts", "tx_screens", "tx_reels", "tx_wave", "tx_vu", "tx_leds", "tx_mic" }, 12)
	end
	if token ~= menuSetToken then return end
	if console and console:IsA("Model") then
		local c = stripClone(console) :: Model
		c.Parent = root
		placeModelCentre(c, SET_ORIGIN * CFrame.new(6.9, 4.7, -20) * CFrame.Angles(0, math.rad(90), 0))
		-- Only the waveform screen glows: it is the console's one accent, the rest is dead equipment
		for _, d in ipairs(c:GetDescendants()) do
			if d:IsA("BasePart") and d.Name == "tx_desk" then
				-- The ribbed paint variant read as wooden planks under the amber light
				-- Bare Metal mirrored the screen as one white spot; painted plastic spreads it over the desk
				d.Material = Enum.Material.SmoothPlastic
				d.MaterialVariant = ""
				d.Reflectance = 0
				d.Color = Color3.fromRGB(92, 98, 95)
			elseif d:IsA("BasePart") and (d.Name == "tx_vu" or d.Name == "tx_leds") then
				d.Material = Enum.Material.SmoothPlastic
				d.Color = if d.Name == "tx_vu" then Color3.fromRGB(120, 92, 52) else Color3.fromRGB(120, 30, 24)
			end
		end
		-- The desk is open at the camera end and one loose triangle of its top showed there: a cabinet end closes it
		local paint = Color3.fromRGB(46, 50, 48)
		setPart(root, "DeskEnd", Vector3.new(4.3, 4.3, 0.6), Vector3.new(6.7, 2.15, -13.1), paint, Enum.Material.SmoothPlastic)
		setPart(root, "DeskEndEdge", Vector3.new(4.4, 0.14, 0.7), Vector3.new(6.7, 4.32, -13.1), Color3.fromRGB(82, 58, 42), Enum.Material.CorrodedMetal)
		-- What faces the camera there: a recessed service door with louvres, a hinge strip and a latch. Kept near black:
		-- the lit doorway is the one bright shape, and the worn top edge is enough to say desk
		local rust = Color3.fromRGB(82, 58, 42)
		setPart(root, "DeskDoor", Vector3.new(2.9, 3.2, 0.1), Vector3.new(6.5, 2.15, -12.78), Color3.fromRGB(34, 36, 34), Enum.Material.SmoothPlastic)
		for i = 0, 4 do
			local slat = setPart(root, "DeskLouvre", Vector3.new(2.2, 0.08, 0.2), Vector3.new(6.5, 2.5 + i * 0.24, -12.7), Color3.fromRGB(24, 26, 25), Enum.Material.SmoothPlastic)
			slat.CFrame *= CFrame.Angles(math.rad(35), 0, 0)
		end
		setPart(root, "DeskHinge", Vector3.new(0.14, 3.2, 0.16), Vector3.new(7.98, 2.15, -12.74), rust, Enum.Material.CorrodedMetal)
		setPart(root, "DeskLatch", Vector3.new(0.16, 0.5, 0.2), Vector3.new(5.3, 2.0, -12.7), rust, Enum.Material.CorrodedMetal)
		local spill = setPart(root, "DeskSpill", Vector3.new(0.2, 0.2, 0.2), Vector3.new(4.2, 5.4, -8.6), paint, Enum.Material.SmoothPlastic)
		spill.Transparency = 1
		hallLights[addPoint(spill, Color3.fromRGB(176, 170, 156), 0.7, 9)] = 0.7
		setPart(root, "DeskKick", Vector3.new(0.14, 0.5, 13), Vector3.new(4.55, 0.3, -20), Color3.fromRGB(82, 58, 42), Enum.Material.CorrodedMetal)
		local wave = c:FindFirstChild("tx_wave", true)
		if wave and wave:IsA("BasePart") then
			hallLights[addPoint(wave, UiTheme.Palette.Signal, 0.8, 12)] = 0.8
		end
	end
	local tower = if dressing then dressing:FindFirstChild("RZ_MNU_SpeakerTower_R") else nil
	if tower then
		waitForParts(tower, { "spk_cab", "spk_cones", "spk_rings" }, 4)
		if token ~= menuSetToken then return end
	end
	if tower and tower:IsA("Model") then
		local c = stripClone(tower) :: Model
		for _, d in ipairs(c:GetDescendants()) do
			if d:IsA("BasePart") and (d.Name == "spk_glow" or d.Name == "spk_tip") then
				d.Material = Enum.Material.Metal
				d.Color = Color3.fromRGB(28, 26, 24)
			end
		end
		c.Parent = root
		placeModelCentre(c, SET_ORIGIN * CFrame.new(6.9, 5.4, -33) * CFrame.Angles(0, math.rad(118), 0))
	end
	local decals = scene:FindFirstChild("RZ_Decals")
	local grime = if decals then decals:FindFirstChild("Decal_grime") else nil
	local grimeDecal = if grime then grime:FindFirstChildOfClass("Decal") else nil
	if grimeDecal then
		for _, spec in ipairs({
			{ pos = Vector3.new(4.5, 1.7, -17), size = Vector3.new(0.1, 3, 6) }, -- years of boots and spilled coffee on the desk front
			{ pos = Vector3.new(8.35, 7, -11), size = Vector3.new(0.1, 8, 7) },
			{ pos = Vector3.new(8.35, 7, -40), size = Vector3.new(0.1, 8, 7) },
			{ pos = Vector3.new(-8.35, 7, -26), size = Vector3.new(0.1, 8, 7) },
			{ pos = Vector3.new(-8.35, 7, -38), size = Vector3.new(0.1, 8, 7) },
		}) do
			local holder = setPart(root, "Grime", spec.size, spec.pos, Color3.new(), Enum.Material.SmoothPlastic)
			holder.Transparency = 1
			local d = grimeDecal:Clone()
			d.Face = if spec.pos.X > 0 then Enum.NormalId.Left else Enum.NormalId.Right
			d.Parent = holder
		end
	end

	local scareModels = Shared:WaitForChild("ScareModels", 10)
	if token ~= menuSetToken then return end
	local rig = LiftSceneController.BuildEcho(root)
	if rig then
		echoRig = rig
		-- The lamp's own shadow blurs thin arms and legs away and starts well past the feet, so the figure casts none:
		-- a flat black copy lies on the floor in its place
		for _, it in ipairs(rig.parts) do it.part.CastShadow = false end
		local flat = LiftSceneController.BuildEcho(root)
		if flat then
			for _, it in ipairs(flat.parts) do
				local look = it.part:FindFirstChildOfClass("SurfaceAppearance")
				if look then look:Destroy() end
				it.part.CastShadow = false
				it.part.MaterialVariant = ""
				it.part.Material = Enum.Material.Neon -- unlit: any other material mirrors the lamp at this angle
				it.part.Color = Color3.fromRGB(4, 2, 1)
				it.part.Reflectance = 0
			end
			shadowRig = flat
		end
		showBeat(figureBeat)
		return
	end
	-- No client copy of the Echo in this place yet: keep the old outline figure
	local echo = if scareModels then scareModels:WaitForChild("RZ_ENT_EchoFallback", 10) else nil
	if token ~= menuSetToken or not (echo and echo:IsA("Model")) then return end
	local f = stripClone(echo) :: Model
	for _, d in ipairs(f:GetDescendants()) do
		if d:IsA("BasePart") then
			if d.Name == "echo_body" then
				d.Color = Color3.fromRGB(16, 16, 18)
			else
				d.Transparency = 1 -- a pure silhouette: no eyes, no glowing core
			end
		end
	end
	f.Name = "Figure"
	f:ScaleTo(f:GetScale() * 0.86)
	f.Parent = root
	figure = f
	if figureRest then
		placeModelCentre(f, figureRest)
	end
end

local function buildMenuSet(): Folder
	local root = Instance.new("Folder")
	root.Name = "RZ_MenuSet"

	local concrete = Color3.fromRGB(74, 72, 68)
	local dark = Color3.fromRGB(38, 37, 36)
	local steel = Color3.fromRGB(52, 50, 48)
	local rust = Color3.fromRGB(82, 58, 42)

	setPart(root, "Floor", Vector3.new(18, 1, 76), Vector3.new(0, -0.5, -28), dark, Enum.Material.Concrete)
	local walk = setPart(root, "Walkway", Vector3.new(5, 0.08, 56), Vector3.new(0, 0.04, -18), steel, Enum.Material.DiamondPlate)
	walk.Reflectance = 0.04
	setPart(root, "Ceiling", Vector3.new(18, 1, 76), Vector3.new(0, 11.5, -28), Color3.fromRGB(14, 13, 12), Enum.Material.Concrete) -- rough and dark on purpose: metal mirrored the console screen as a blue slab
	setPart(root, "WallL", Vector3.new(1, 12, 76), Vector3.new(-9, 5.5, -28), concrete, Enum.Material.Concrete)
	setPart(root, "WallR", Vector3.new(1, 12, 76), Vector3.new(9, 5.5, -28), concrete, Enum.Material.Concrete)
	setPart(root, "WallNear", Vector3.new(18, 12, 1), Vector3.new(0, 5.5, 10), dark, Enum.Material.Concrete)
	setPart(root, "WallFar", Vector3.new(18, 12, 1), Vector3.new(0, 5.5, -64), concrete, Enum.Material.Concrete)

	-- Bulkhead with a doorway 7 wide and 10 high; the light behind it throws the figure's shadow down the hall
	setPart(root, "BulkheadL", Vector3.new(5.5, 12, 1.4), Vector3.new(-6.25, 5.5, -44), steel, Enum.Material.CorrodedMetal)
	setPart(root, "BulkheadR", Vector3.new(5.5, 12, 1.4), Vector3.new(6.25, 5.5, -44), steel, Enum.Material.CorrodedMetal)
	setPart(root, "BulkheadTop", Vector3.new(7, 1.6, 1.4), Vector3.new(0, 10.6, -44), steel, Enum.Material.CorrodedMetal)
	for _, x in ipairs({ -3.6, 3.6 }) do
		setPart(root, "DoorJamb", Vector3.new(0.5, 10, 2.0), Vector3.new(x, 5, -43.9), dark, Enum.Material.Metal)
	end

	-- Ribs and overhead pipes give the hall a rhythm that shrinks toward the doorway
	for i = 0, 4 do
		local z = -4 - i * 9
		setPart(root, "Rib", Vector3.new(0.9, 12, 1.1), Vector3.new(-8.2, 5.5, z), steel, Enum.Material.Metal)
		if i ~= 2 then
			setPart(root, "Rib", Vector3.new(0.9, 12, 1.1), Vector3.new(8.2, 5.5, z), steel, Enum.Material.Metal)
		end
		setPart(root, "Beam", Vector3.new(17, 0.9, 1.1), Vector3.new(0, 10.7, z), Color3.fromRGB(24, 22, 20), Enum.Material.Concrete)
	end
	for _, spec in ipairs({ { x = -6.4, y = 9.5, d = 1.0 }, { x = -5.1, y = 9.8, d = 0.5 }, { x = 6.6, y = 9.7, d = 0.7 } }) do
		local pipe = setPart(root, "Pipe", Vector3.new(52, spec.d, spec.d), Vector3.new(spec.x, spec.y, -18), rust, Enum.Material.CorrodedMetal)
		pipe.Shape = Enum.PartType.Cylinder
		pipe.CFrame = pipe.CFrame * CFrame.Angles(0, math.rad(90), 0)
	end

	-- Light 1 (focal): lamp in the far room, aimed back up the hall
	local far = setPart(root, "FarLamp", Vector3.new(0.4, 0.4, 0.4), Vector3.new(0.6, 9.4, -62), dark, Enum.Material.Metal)
	far.CFrame = CFrame.lookAt(far.Position, (SET_ORIGIN * CFrame.new(0.2, 0, -32)).Position)
	far.Transparency = 1
	local amber = Color3.fromRGB(255, 138, 72)
	doorLights[addSpot(far, Enum.NormalId.Front, amber, 3, 60, 54, true)] = 3 -- only as wide as the doorway: a wider cone blurs the thin legs out of the shadow
	doorLights[addPoint(far, amber, 11, 20)] = 11

	-- Light 2: one tired cold tube above the console
	-- (the tube itself is not drawn: seen from below it was a bright slab that pulled the eye off the doorway)
	local tube = setPart(root, "Tube", Vector3.new(0.5, 0.25, 5), Vector3.new(3.2, 10.0, -19), dark, Enum.Material.SmoothPlastic)
	tube.Transparency = 1
	hallLights[addSpot(tube, Enum.NormalId.Bottom, Color3.fromRGB(150, 190, 190), 1.5, 20, 120, false)] = 1.5
	-- Low, weak and from the camera side: enough to show the console's front as one object, not enough to find a source
	local fill = setPart(root, "DeskFill", Vector3.new(0.2, 0.2, 0.2), Vector3.new(3.4, 3.6, -13), dark, Enum.Material.SmoothPlastic)
	fill.Transparency = 1
	hallLights[addPoint(fill, Color3.fromRGB(150, 168, 172), 0.7, 11)] = 0.7

	-- Light 3: grazes the pipes, the beams and the left wall from beside the doorway, so the hall keeps its edges
	local graze = setPart(root, "GrazeLamp", Vector3.new(0.2, 0.2, 0.2), Vector3.new(-5.4, 7.4, -42.6), dark, Enum.Material.SmoothPlastic)
	graze.Transparency = 1
	graze.CFrame = CFrame.lookAt(graze.Position, (SET_ORIGIN * CFrame.new(-8.2, 9.2, -14)).Position)
	doorLights[addSpot(graze, Enum.NormalId.Front, Color3.fromRGB(255, 126, 70), 2.4, 44, 62, false)] = 2.4

	local air = setPart(root, "Air", Vector3.new(12, 8, 34), Vector3.new(1, 5, -20), dark, Enum.Material.SmoothPlastic)
	air.Transparency = 1
	local dust = Instance.new("ParticleEmitter")
	dust.Name = "Dust"
	dust.Texture = "rbxasset://textures/particles/sparkles_main.dds"
	dust.Color = ColorSequence.new(Color3.fromRGB(190, 170, 150))
	dust.Size = NumberSequence.new(0.05)
	dust.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.3, 0.55),
		NumberSequenceKeypoint.new(0.7, 0.55), NumberSequenceKeypoint.new(1, 1),
	})
	dust.Lifetime = NumberRange.new(9, 14)
	dust.Rate = 9
	dust.Speed = NumberRange.new(0.05, 0.25)
	dust.SpreadAngle = Vector2.new(180, 180)
	dust.LightInfluence = 1
	dust.Parent = air

	local mistHost = setPart(root, "MistHost", Vector3.new(7, 1, 8), Vector3.new(0, 1.2, -48), dark, Enum.Material.SmoothPlastic)
	mistHost.Transparency = 1
	local mist = Instance.new("ParticleEmitter")
	mist.Name = "Mist"
	mist.Texture = "rbxasset://textures/particles/smoke_main.dds"
	mist.Color = ColorSequence.new(Color3.fromRGB(150, 104, 78))
	mist.Size = NumberSequence.new(5, 10)
	mist.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1), NumberSequenceKeypoint.new(0.35, 0.86), NumberSequenceKeypoint.new(1, 1),
	})
	mist.Lifetime = NumberRange.new(9, 13)
	mist.Rate = 3
	mist.Speed = NumberRange.new(0.3, 0.7)
	mist.EmissionDirection = Enum.NormalId.Back
	mist.Rotation = NumberRange.new(0, 360)
	mist.RotSpeed = NumberRange.new(-4, 4)
	mist.LightInfluence = 0.6
	mist.Parent = mistHost

	return root
end

local function isCalm(): boolean
	return settingsState.ReduceFlashing or GuiService.ReducedMotionEnabled
end

local function scaleLights(set: { [Light]: number }, k: number)
	for l, base in pairs(set) do
		l.Brightness = base * k
	end
end

local function fadeLights(set: { [Light]: number }, k: number, sec: number)
	for l, base in pairs(set) do
		TweenService:Create(l, TweenInfo.new(sec, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), { Brightness = base * k }):Play()
	end
end

-- What the doorway shows after each time the light drops. false means it is empty.
type FigureBeat = { at: Vector3, turn: number, shadow: number, pose: LiftSceneController.EchoPose } -- shadow: its length against the body's height
local FIGURE_BEATS: { FigureBeat | false } = {
	-- In front of the doorway, head on one side, listening. Back straight, so the head stands clear of the shoulders;
	-- both arms held out with the claws open, the same shape the shadow lays on the floor
	{ at = Vector3.new(0.45, 0, -38), turn = 172, shadow = 3, pose = {
		crouch = 0.3, lean = 0.2, twist = -0.2, headPitch = -0.12, headYaw = 0.25, headRoll = 0.4, jaw = 0.1,
		armFwdL = 0.06, armFwdR = 0.1, armOutL = 0.4, armOutR = 0.46, elbowL = 0.12, elbowR = 0.18, stanceL = -0.2, stanceR = 0.2,
	} },
	false,
	-- Closer: bent low with both arms hanging to the floor, facing the camera
	{ at = Vector3.new(0.9, 0, -33), turn = 186, shadow = 1.7, pose = {
		crouch = 0.9, lean = 0.6, twist = 0.1, headPitch = -0.2, headYaw = -0.08, headRoll = -0.3, jaw = 0.45,
		armFwdL = 0.4, armFwdR = 0.15, armOutL = 0.32, armOutR = 0.24, elbowL = 0.25, elbowR = 0.4, stanceL = 0.22, stanceR = -0.22,
	} },
	false,
}

-- Lays the black copy down from the feet toward the camera, away from the lamp. The outline is drawn from the figure's
-- arms and head with nothing bent forward, so squashing every part on one axis leaves both arms and the claws clean.
-- The lamp hangs barely above the head, so the shadow runs most of the hall and widens as it goes.
local SHADOW_WIDEN = 0.06
local SHADOW_SPREAD = 0.14 -- the widening opens the arms further than the body holds them
local function layShadow(rig: LiftSceneController.EchoRig, beat: FigureBeat?)
	if not beat then
		for _, it in ipairs(rig.parts) do it.part.CFrame = SET_ORIGIN * CFrame.new(0, -60, 0) end
		return
	end
	local p, long = beat.pose, beat.shadow
	-- The figure faces the camera and this copy faces away, so its left arm answers for the figure's right one
	LiftSceneController.PoseEcho(rig, CFrame.identity, {
		headRoll = -(p.headRoll or 0),
		armOutL = (p.armOutR or 0) + SHADOW_SPREAD, armOutR = (p.armOutL or 0) + SHADOW_SPREAD,
	})
	local floor = SET_ORIGIN * CFrame.new(beat.at.X, 0.1, beat.at.Z) * CFrame.Angles(math.rad(90), 0, 0)
	for _, it in ipairs(rig.parts) do
		local c = it.part.CFrame
		local base = it.part:GetAttribute("RZ_Size")
		if typeof(base) ~= "Vector3" then
			base = it.part.Size
			it.part:SetAttribute("RZ_Size", base)
		end
		local size = base :: Vector3
		local up = c.Y - rig.soleY
		local wide = 1 + SHADOW_WIDEN * up
		-- Every bone runs along its part's Y: stretch that line, then turn the part to follow it
		-- (the second term is the widening along the bone itself, without it elbows and wrists come apart)
		local dir = Vector3.new(c.UpVector.X * wide + c.X * SHADOW_WIDEN * c.UpVector.Y, c.UpVector.Y * long, 0)
		it.part.Size = Vector3.new(size.X * wide, size.Y * dir.Magnitude * 1.12, 0.03)
		it.part.CFrame = floor * CFrame.new(c.X * wide, up * long, 0) * CFrame.Angles(0, 0, math.atan2(-dir.X, dir.Y)) * CFrame.Angles(0, math.pi, 0)
	end
end

showBeat = function(i: number)
	figureBeat = i
	local beat = FIGURE_BEATS[i]
	local rig = echoRig
	if shadowRig then layShadow(shadowRig, if beat then beat else nil) end
	if rig then
		local cf = CFrame.new(0, -60, 0)
		if beat then
			cf = CFrame.new(beat.at - Vector3.new(0, rig.soleY, 0)) * CFrame.Angles(0, math.rad(beat.turn), 0)
		end
		LiftSceneController.PoseEcho(rig, SET_ORIGIN * cf, if beat then beat.pose else {})
		return
	end
	figureRest = SET_ORIGIN * (if beat then CFrame.new(beat.at.X, 4.5, beat.at.Z) * CFrame.Angles(0, math.rad(180), 0) else CFrame.new(0, -60, 0))
	local f = figure
	if f and figureRest then
		placeModelCentre(f, figureRest)
	end
end

local function runMenuBeats(token: number)
	local i = 1
	while token == menuSetToken do
		task.wait(if FIGURE_BEATS[i] then 12 else 7)
		if token ~= menuSetToken then return end
		i = i % #FIGURE_BEATS + 1
		if isCalm() then
			fadeLights(doorLights, 0, 1.4)
			task.wait(1.7)
			if token ~= menuSetToken then return end
			showBeat(i)
			fadeLights(doorLights, 1, 2.0)
		else
			for _, step in ipairs({ { 0.3, 0.07 }, { 0.9, 0.11 }, { 0, 0.62 } }) do
				scaleLights(doorLights, step[1])
				scaleLights(hallLights, 0.35 + step[1] * 0.65)
				if step[1] == 0 then showBeat(i) end
				task.wait(step[2])
				if token ~= menuSetToken then return end
			end
			scaleLights(hallLights, 1)
			fadeLights(doorLights, 1, 0.5)
		end
	end
end

local function stopMenuCamera()
	menuSetToken += 1
	if camConn then
		camConn:Disconnect()
		camConn = nil
	end
	if menuSet then
		menuSet:Destroy()
		menuSet = nil
	end
	if menuGrade then
		menuGrade:Destroy()
		menuGrade = nil
	end
	table.clear(hallLights)
	table.clear(doorLights)
	figure = nil
	figureRest = nil
	echoRig = nil
	shadowRig = nil
	local cam = workspace.CurrentCamera
	if cam and savedFov then
		cam.FieldOfView = savedFov
	end
	savedFov = nil
end

local function startMenuCamera()
	if camConn and menuSet and menuSet.Parent then return end -- already running: view state syncs call this often
	stopMenuCamera()
	local cam = workspace.CurrentCamera
	if not cam then return end
	savedFov = cam.FieldOfView
	cam.CameraType = Enum.CameraType.Scriptable
	cam.FieldOfView = CAM_FOV

	local token = menuSetToken
	local root = buildMenuSet()
	menuSet = root
	showBeat(1)
	root.Parent = workspace
	task.spawn(dressMenuSet, root, token)
	task.spawn(runMenuBeats, token)

	local grade = Instance.new("ColorCorrectionEffect")
	grade.Name = "RZ_MenuGrade"
	grade.Brightness = -0.03
	grade.Contrast = 0.16
	grade.Saturation = 0.12
	grade.Parent = cam
	menuGrade = grade

	local base = SET_ORIGIN * CFrame.lookAt(CAM_POS, CAM_LOOK)
	local startedAt = os.clock()
	camConn = RunService.RenderStepped:Connect(function()
		if not active then return end
		local c = workspace.CurrentCamera
		if not c then return end
		if c.CameraType ~= Enum.CameraType.Scriptable then
			c.CameraType = Enum.CameraType.Scriptable
		end
		local push = 0
		if not GuiService.ReducedMotionEnabled then
			push = (1 - math.cos((os.clock() - startedAt) * 2 * math.pi / PUSH_PERIOD)) * 0.5 * PUSH_STUDS
		end
		-- Push along the hall, not along the view axis, so the doorway stays where the layout expects it
		c.CFrame = base + Vector3.new(0, 0, -push)
		c.Focus = c.CFrame * CFrame.new(0, 0, -40)
		if c.FieldOfView ~= CAM_FOV then c.FieldOfView = CAM_FOV end -- other modules reset the FOV while the lobby loads
	end)
end

-- The old menu room (workspace.MenuScene) keeps its lamps, two of them with shadows, burning through a whole match.
-- They go out for this client while it is in one and come back when it ends.
local parkedLights: { [Light]: boolean } = {}
local parkConn: RBXScriptConnection? = nil
local function syncMenuSceneLights(): ()
	local out = workspace:GetAttribute("RZ_ServerRole") == "Match" or localPlayer:GetAttribute("InMatch") == true
	if parkConn then
		parkConn:Disconnect()
		parkConn = nil
	end
	if not out then
		for l in pairs(parkedLights) do l.Enabled = true end
		table.clear(parkedLights)
		return
	end
	local scene = workspace:FindFirstChild("MenuScene")
	if not scene then
		parkConn = workspace.ChildAdded:Connect(function(c: Instance)
			if c.Name == "MenuScene" then syncMenuSceneLights() end
		end)
		return
	end
	local function park(d: Instance)
		if d:IsA("Light") and d.Enabled then
			parkedLights[d] = true
			d.Enabled = false
		end
	end
	for _, d in ipairs(scene:GetDescendants()) do park(d) end
	parkConn = scene.DescendantAdded:Connect(park) -- the room streams in part by part
end

-- The thumbstick has nothing to steer behind a full-screen menu or the shop, and it sits on top of the rows.
local function syncTouchControls()
	local pg = localPlayer:FindFirstChild("PlayerGui")
	local store = if pg then pg:FindFirstChild("StoreGui") else nil
	local covered = active or (store ~= nil and store:IsA("ScreenGui") and store.Enabled) or localPlayer:GetAttribute("RZ_LiftConsoleOpen") == true
	GuiService.TouchControlsEnabled = not covered
end

local function isMatchServer(): boolean
	return workspace:GetAttribute("RZ_ServerRole") == "Match"
end

-- The server spreads arrivals along the pad, so the view turns to the lift hall doorway from wherever this player
-- stands. The tilt eases off until the whole DESCENT LIFTS sign over that doorway is inside the view. Set once as the
-- menu closes; the player steers from there.
local HALL_DOOR = Vector3.new(0, 0, 60)
local HALL_SIGN = { Vector3.new(-7.3, 19, 27.4), Vector3.new(7.3, 19, 27.4), Vector3.new(-7.3, 13.9, 27.4), Vector3.new(7.3, 13.9, 27.4) }
local function signInView(cam: Camera, cf: CFrame): boolean
	local tanY = math.tan(math.rad(cam.FieldOfView / 2))
	local tanX = tanY * cam.ViewportSize.X / math.max(cam.ViewportSize.Y, 1)
	for _, corner in ipairs(HALL_SIGN) do
		local p = cf:PointToObjectSpace(corner)
		if p.Z > -1 or p.Y / -p.Z > tanY * 0.95 or math.abs(p.X / -p.Z) > tanX * 0.95 then return false end
	end
	return true
end
local function faceLiftHall(cam: Camera, root: BasePart?)
	if not root or isMatchServer() or localPlayer:GetAttribute("InMatch") == true then return end
	local from = root.Position
	local ahead = CFrame.lookAt(from, Vector3.new(HALL_DOOR.X, from.Y, HALL_DOOR.Z))
	local back = CFrame.new(0, 1.5, math.clamp(from.Z - 2, 13, 19))
	local best = ahead * CFrame.Angles(math.rad(-13), 0, 0) * back
	for tilt = -13, 0 do
		best = ahead * CFrame.Angles(math.rad(tilt), 0, 0) * back
		if signInView(cam, best) then break end
	end
	cam.CameraType = Enum.CameraType.Scriptable
	-- However deep they arrive, the camera stands at the same depth, or the sign over the door leaves the top of the view
	cam.CFrame = best
	task.spawn(function()
		RunService.Heartbeat:Wait() -- the camera script adopts the view it finds when it takes over from Scriptable
		if not active and cam.CameraType == Enum.CameraType.Scriptable then cam.CameraType = Enum.CameraType.Custom end
	end)
end

function MenuController.SetActive(isActive: boolean)
	if isActive and isMatchServer() then
		isActive = false
	end
	active = isActive
	if menuGui then
		menuGui.Enabled = isActive
	end
	if backdropGui then
		backdropGui.Enabled = isActive
	end
	syncTouchControls()
	if isActive then
		closeAllModals()
		CursorController.SetUnlockReason("Menu", true)
		LightingProfiles.Apply("Menu", false)
		AudioController.SetZoneAmbience("Menu")
		startMenuCamera()
	else
		closeAllModals()
		CursorController.SetUnlockReason("Menu", false)
		stopMenuCamera()
		local cam = workspace.CurrentCamera
		if cam then
			cam.CameraType = Enum.CameraType.Custom
			local char = localPlayer.Character
			local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
			if hum then
				cam.CameraSubject = hum
			end
			faceLiftHall(cam, if hum then hum.RootPart else nil)
		end
	end
end

-- === Layout ===
-- One left column: title, PLAY, then the quiet rows. A phone in landscape has ~300 px under the Roblox
-- top bar, so there the title takes one line and the secondary rows sit two across.
local function menuScale(): number
	local g = menuGui
	local s = if g then g:FindFirstChild("RZ_DeviceScale") else nil
	return if s and s:IsA("UIScale") then math.max(s.Scale, 0.01) else 1
end

local function restyleMenuChrome(g: ScreenGui)
	-- The shade and vignette live in their own gui that ignores every inset, so they reach the edges on notched phones.
	local bg = Instance.new("ScreenGui")
	bg.Name = "RZ_MenuBackdropGui"
	bg.ScreenInsets = Enum.ScreenInsets.None
	bg.DisplayOrder = g.DisplayOrder - 1
	bg.ResetOnSpawn = false
	bg.Enabled = false
	local shade = Instance.new("Frame")
	shade.Name = "Shade"
	shade.Size = UDim2.fromScale(0.62, 1)
	shade.BackgroundColor3 = UiTheme.Palette.Bg
	shade.BorderSizePixel = 0
	shade.Parent = bg
	local grad = Instance.new("UIGradient")
	grad.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.06), NumberSequenceKeypoint.new(0.45, 0.24), NumberSequenceKeypoint.new(1, 1),
	})
	grad.Parent = shade
	local vignette = g:FindFirstChild("MenuVignette")
	if vignette and vignette:IsA("GuiObject") then
		vignette.Parent = bg
	end
	bg.Parent = g.Parent
	backdropGui = bg

	for _, name in ipairs({ "LeftBackdrop", "BackdropFeedLabel", "BackdropBracketTR", "BackdropBracketBR" }) do
		local o = g:FindFirstChild(name)
		if o and o:IsA("GuiObject") then
			o.Visible = false
		end
	end

	local hint = g:FindFirstChild("MenuHint")
	if hint and hint:IsA("TextLabel") then
		hint.Text = "Co-op for 1 to 6 players. Headphones recommended."
		hint.TextScaled = false
		hint.TextXAlignment = Enum.TextXAlignment.Left
		UiTheme.ApplyBody(hint, 15, UiTheme.Palette.Bone)
		hint.TextTransparency = 0.15
	end
	local title = g:FindFirstChild("TitleBlock")
	local freq = if title then title:FindFirstChild("FreqText", true) else nil
	if freq and freq:IsA("TextLabel") then
		freq.Text = "0.0 Hz // IT HUNTS BY SOUND"
		freq.TextScaled = false
		freq.TextSize = 16
		local c = freq:FindFirstChildOfClass("UITextSizeConstraint")
		if c then c:Destroy() end
	end
	local name = if title then title:FindFirstChild("GameTitle") else nil
	if name and name:IsA("TextLabel") then
		name.TextScaled = false
		name.TextWrapped = false
		name.LineHeight = 0.92
		name.TextXAlignment = Enum.TextXAlignment.Left
		name.TextYAlignment = Enum.TextYAlignment.Top
		local c = name:FindFirstChildOfClass("UITextSizeConstraint")
		if c then c:Destroy() end
	end
	local list = g:FindFirstChild("MenuList")
	if list then
		-- The designed min/max sizes belong to the old fixed column; this module sizes the rows now
		for _, d in ipairs(list:GetDescendants()) do
			if d:IsA("UISizeConstraint") then d:Destroy() end
		end
	end
end

-- Explicit pad and arrow-key order, so a wide PLAY above narrow rows never sends the focus somewhere odd.
local function wireMenuNavigation(list: Instance, compact: boolean)
	local function btn(n: string): GuiObject?
		local b = list:FindFirstChild("Btn_" .. n, true)
		return if b and b:IsA("GuiObject") then b else nil
	end
	local grid = if compact
		then { { "Play" }, { "Squad", "Manual" }, { "Archive", "Shop" }, { "Settings" } }
		else { { "Play" }, { "Squad" }, { "Manual" }, { "Archive" }, { "Shop" }, { "Settings" } }
	for y, row in ipairs(grid) do
		local up, down = grid[(y - 2) % #grid + 1], grid[y % #grid + 1]
		for x, n in ipairs(row) do
			local b = btn(n)
			if b then
				b.NextSelectionUp = btn(up[math.min(x, #up)])
				b.NextSelectionDown = btn(down[math.min(x, #down)])
				b.NextSelectionLeft = btn(row[math.max(1, x - 1)])
				b.NextSelectionRight = btn(row[math.min(#row, x + 1)])
			end
		end
	end
end

-- The logo's own mark: a sound that starts loud right after ZERO and dies to a flat line, ending on the same
-- right edge as RESONANCE. It says the name and the rule of the game in one shape.
local LOGO_BARS = 22
local LOGO_WAVE = { 0.5, 0.95, 0.38, 0.8, 0.6, 1, 0.3, 0.62, 0.42, 0.7, 0.2, 0.36, 0.16, 0.24, 0.1, 0.13 }
local function layoutLogoWave(title: GuiObject, name: TextLabel, compact: boolean)
	local holder = title:FindFirstChild("LogoWave")
	if not holder then
		local f = Instance.new("Frame")
		f.Name = "LogoWave"
		f.BackgroundTransparency = 1
		f.AnchorPoint = Vector2.new(0, 0.5)
		f.ZIndex = name.ZIndex
		f.Parent = title
		for i = 1, LOGO_BARS do
			local b = Instance.new("Frame")
			b.Name = "B" .. i
			b.AnchorPoint = Vector2.new(0.5, 0.5)
			b.Position = UDim2.fromScale((i - 0.5) / LOGO_BARS, 0.5)
			b.Size = UDim2.new(0, 3, LOGO_WAVE[i] or 0, if LOGO_WAVE[i] then 0 else 3)
			b.BackgroundColor3 = UiTheme.Palette.Bone
			b.BorderSizePixel = 0
			b.ZIndex = name.ZIndex
			b.Parent = f
		end
		local line = Instance.new("Frame")
		line.Name = "Flat"
		line.AnchorPoint = Vector2.new(0, 0.5)
		line.Position = UDim2.fromScale(0, 0.5)
		line.Size = UDim2.new(1, 0, 0, 3)
		line.BackgroundColor3 = UiTheme.Palette.Bone
		line.BorderSizePixel = 0
		line.ZIndex = name.ZIndex
		line.Parent = f
		-- Worn stencil paint: the letters lose light toward the floor
		local g = Instance.new("UIGradient")
		g.Rotation = 90
		g.Color = ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.new(1, 1, 1)), ColorSequenceKeypoint.new(0.55, Color3.new(1, 1, 1)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(176, 166, 152)),
		})
		g.Parent = name
		holder = f
	end
	local h = holder :: Frame
	local size = name.TextSize
	local params = Instance.new("GetTextBoundsParams")
	params.Font = name.FontFace
	params.Size = size
	params.Width = 4000
	local function widthOf(t: string): number
		params.Text = t
		local ok, v = pcall(function() return TextService:GetTextBoundsAsync(params) end)
		return if ok then v.X else #t * size * 0.44
	end
	task.spawn(function()
		local x0 = if compact then widthOf("RESONANCE ZERO") else widthOf("ZERO")
		local x1 = if compact then x0 + 96 else widthOf("RESONANCE")
		params:Destroy()
		local gap = if compact then 12 else 16
		h.Position = UDim2.fromOffset(x0 + gap, if compact then size * 0.62 else size * 1.52)
		h.Size = UDim2.fromOffset(math.max(20, x1 - x0 - gap), size * (if compact then 0.6 else 0.62))
	end)
end

applyMenuLayout = function()
	local g = menuGui
	if not g then return end
	applyModalSizes()

	local input = UiTheme.GetPreferredInput()
	local touch = input == "Touch"
	local s = menuScale()
	local w, h = g.AbsoluteSize.X / s, g.AbsoluteSize.Y / s
	if w < 1 or h < 1 then return end
	local top = math.ceil(GuiService.TopbarInset.Max.Y / s) + 4 -- the menu gui starts at the screen top
	local compact = h < 600
	-- 5 percent on every big screen, not just when a gamepad is the active input: a TV crops its edges either way
	local left = if compact then 36 else math.max(60, w * (if input == "Gamepad" then 0.055 else 0.052))
	local colW = if compact then 336 else 340
	local y = if compact then top else math.max(top, h * 0.1)

	local title = g:FindFirstChild("TitleBlock")
	local name = if title then title:FindFirstChild("GameTitle") else nil
	local sub = if title then title:FindFirstChild("FreqSubRow") else nil
	local wave = if sub then sub:FindFirstChild("TitleWaveform") else nil
	local titleSize = if compact then 44 else 86
	local titleH = if compact then 48 else 164
	if title and title:IsA("GuiObject") then
		title.AnchorPoint = Vector2.zero
		title.Position = UDim2.fromOffset(left, y)
		title.Size = UDim2.fromOffset(colW + 60, titleH + 44)
	end
	if name and name:IsA("TextLabel") then
		name.Text = if compact then "RESONANCE ZERO" else "RESONANCE\nZERO"
		name.TextSize = titleSize
		name.Size = UDim2.new(1, 0, 0, titleH)
	end
	if sub and sub:IsA("GuiObject") then
		sub.Position = UDim2.fromOffset(2, titleH + (if compact then 2 else 6))
	end
	if wave and wave:IsA("GuiObject") then
		wave.Visible = false -- the logo carries the waveform now
	end
	if title and title:IsA("GuiObject") and name and name:IsA("TextLabel") then
		layoutLogoWave(title, name, compact)
	end
	y += titleH + (if compact then 38 else 66)

	local list = g:FindFirstChild("MenuList")
	if list and list:IsA("GuiObject") then
		local gap = if compact then 6 else 4
		local rowH = math.max(44, math.ceil(44 / s)) -- never under 44 real px: some tablets do not report Touch
		local playH = if compact then math.max(rowH, 50) else 64
		local rows = if compact then 3 else 5
		list.AnchorPoint = Vector2.zero
		list.Position = UDim2.fromOffset(left, y)
		list.Size = UDim2.fromOffset(colW, playH + rows * (rowH + gap) + 12)
		local layout = list:FindFirstChildOfClass("UIListLayout")
		if layout then
			layout.FillDirection = Enum.FillDirection.Horizontal
			layout.Wraps = true
			layout.HorizontalAlignment = Enum.HorizontalAlignment.Left
			layout.VerticalAlignment = Enum.VerticalAlignment.Top
			layout.Padding = UDim.new(0, gap)
		end
		for _, row in ipairs(list:GetChildren()) do
			if row:IsA("Frame") then
				local btn = row:FindFirstChildOfClass("TextButton")
				local isPlay = row.Name == "Row_Btn_Play"
				local isLast = row.Name == "Row_Btn_Settings" -- the odd one out in the two-column grid
				row.Size = if isPlay
					then UDim2.fromOffset(colW, playH)
					elseif compact and not isLast then UDim2.fromOffset((colW - gap) / 2, rowH)
					else UDim2.fromOffset(colW, rowH)
				if btn then
					btn.Size = UDim2.fromScale(1, 1)
					if not isPlay then
						-- Touch has no hover, so the rows need a visible body to read as buttons
						local t = if touch then 0.35 else 1
						btn.BackgroundTransparency = t
						btn:SetAttribute("RZ_BaseTrans", t)
						local lbl = btn:FindFirstChild("Label")
						if lbl and lbl:IsA("TextLabel") then
							lbl.Position = UDim2.fromOffset(if touch then 14 else 2, 0)
							lbl.TextSize = if compact then 22 else 27
						end
					end
				end
			end
		end
	end

	if list then wireMenuNavigation(list, compact) end

	local hint = g:FindFirstChild("MenuHint")
	if hint and hint:IsA("GuiObject") then
		hint.AnchorPoint = Vector2.new(0, 1)
		hint.Position = UDim2.new(0, left + 2, 1, -(if compact then 12 else math.max(28, h * 0.055)))
		hint.Size = UDim2.fromOffset(colW + 160, 24)
	end
	-- Read from a sofa: nothing on a TV goes under 24 real px
	local smallText = if compact then 16 else 20
	local freq = if sub then sub:FindFirstChild("FreqText", true) else nil
	if freq and freq:IsA("TextLabel") then freq.TextSize = smallText end
	if hint and hint:IsA("TextLabel") then hint.TextSize = smallText end
	-- ApplyButton and ApplyBody cap text with a size constraint, which would shrink the sizes set here
	for _, root in ipairs({ list, hint }) do
		if root then
			for _, d in ipairs(root:GetDescendants()) do
				if d:IsA("UITextSizeConstraint") then d:Destroy() end
			end
		end
	end

	local modalRoot = g:FindFirstChild("ModalRoot")
	if modalRoot and modalRoot:IsA("GuiObject") then
		-- modals are sized as a share of ModalRoot: on touch keep that area under the top bar so headers
		-- and close buttons are never behind the Roblox menu buttons
		modalRoot.Position = if touch then UDim2.fromOffset(0, top) else UDim2.fromOffset(0, 0)
		modalRoot.Size = if touch then UDim2.new(1, 0, 1, -top) else UDim2.fromScale(1, 1)
		local closeSize = math.max(44, math.ceil(44 / s))
		for _, modal in ipairs(modalRoot:GetChildren()) do
			local closeBtn = modal:FindFirstChild("Btn_Close")
			if closeBtn and closeBtn:IsA("GuiObject") then
				closeBtn.Size = UDim2.fromOffset(closeSize, closeSize)
			end
		end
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
	g:GetPropertyChangedSignal("AbsoluteSize"):Connect(applyMenuLayout)
	local function watchScale(s: Instance)
		if s:IsA("UIScale") and s.Name == "RZ_DeviceScale" then
			s:GetPropertyChangedSignal("Scale"):Connect(applyMenuLayout)
			applyMenuLayout()
		end
	end
	for _, c in ipairs(g:GetChildren()) do watchScale(c) end
	g.ChildAdded:Connect(watchScale)
end

-- PLAY is the only filled control on the screen: bone fill, ink text (the brush highlight from DESIGN.md).
local function stylePlayButton(btn: TextButton)
	local function setState(prefix: string, c: Color3, t: number)
		btn:SetAttribute("RZ_" .. prefix .. "BgR", c.R)
		btn:SetAttribute("RZ_" .. prefix .. "BgG", c.G)
		btn:SetAttribute("RZ_" .. prefix .. "BgB", c.B)
		btn:SetAttribute("RZ_" .. prefix .. "Trans", t)
	end
	setState("Base", UiTheme.Palette.Bone, 0)
	setState("Hover", Color3.fromRGB(240, 236, 226), 0)
	setState("Press", Color3.fromRGB(182, 177, 165), 0)
	btn.BackgroundColor3 = UiTheme.Palette.Bone
	btn.BackgroundTransparency = 0
	-- The shared selection outline is bone, which disappears on a bone button: mark focus in Signal instead
	local stroke = btn:FindFirstChildOfClass("UIStroke")
	if stroke then
		btn.SelectionGained:Connect(function()
			stroke.Color = UiTheme.Palette.Signal
			stroke.Thickness = 4
		end)
		btn.SelectionLost:Connect(function()
			stroke.Color = UiTheme.Palette.Bone
			stroke.Thickness = 1
		end)
	end
end

function MenuController.Init()
	local playerGui = localPlayer:WaitForChild("PlayerGui")
	menuGui = playerGui:WaitForChild("MainMenuGui", 10) :: ScreenGui?
	if not menuGui then return end

	UiTheme.ApplySelectionStyle(menuGui)
	restyleMenuChrome(menuGui)

	-- Wire Facility Terminal v3 menu buttons (PLAY primary, secondary rows plain)
	local menuList = menuGui:FindFirstChild("MenuList")
	if menuList then
		for _, desc in ipairs(menuList:GetDescendants()) do
			if desc:IsA("TextButton") and string.sub(desc.Name, 1, 4) == "Btn_" then
				local btn = desc
				local isPrimary = (btn.Name == "Btn_Play")
				UiTheme.ApplyButton(btn, nil, {
					variant = if isPrimary then "primary" else "ghost",
					cornerRadius = 2,
					textColor = if isPrimary then UiTheme.Palette.Ink else UiTheme.Palette.Bone,
				})
				if isPrimary then stylePlayButton(btn) end
				local icon = btn:FindFirstChild("Icon")
				if icon and icon:IsA("ImageLabel") then
					if isPrimary then
						icon.Image = UiTheme.Icons.play
						icon.ImageColor3 = UiTheme.Palette.Ink
						icon.Visible = true
					else
						icon.Visible = false
					end
				end
				local lbl = btn:FindFirstChild("Label")
				if lbl and lbl:IsA("TextLabel") then
					lbl.FontFace = UiTheme.FontFaces.Button
					lbl.TextColor3 = if isPrimary then UiTheme.Palette.Ink else UiTheme.Palette.Bone
					if isPrimary then lbl.TextSize = 28 end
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
		syncMenuSceneLights()
	end)
	localPlayer:GetAttributeChangedSignal("InMatch"):Connect(syncMenuSceneLights)
	syncMenuSceneLights()

	localPlayer:GetAttributeChangedSignal("RZ_LiftConsoleOpen"):Connect(syncTouchControls)
	task.spawn(function()
		local store = playerGui:WaitForChild("StoreGui", 30)
		if store and store:IsA("ScreenGui") then
			store:GetPropertyChangedSignal("Enabled"):Connect(syncTouchControls)
			syncTouchControls()
		end
	end)

	applySettings(false)
	MenuController.SetActive(not isMatchServer())
end

return MenuController
