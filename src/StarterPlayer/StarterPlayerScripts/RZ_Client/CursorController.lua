--!strict
-- StarterPlayerScripts.RZ_Client.CursorController
-- Centralized, reference-counted cursor/camera lock manager, first-person crosshair,
-- and Alt free-cursor support (Hold LeftAlt to temporarily free cursor; RightAlt to toggle).
-- Handles Roblox Esc menu, chat TextBox focus, and window focus loss without leaving cursor stuck.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ProximityPromptService = game:GetService("ProximityPromptService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local UiTheme = require(Shared:WaitForChild("UiTheme"))

local CursorController = {}

local localPlayer = Players.LocalPlayer
local initialized = false

-- Reference-counted unlock reasons (reasonName -> true)
local unlockReasons: { [string]: boolean } = {}
local isFirstPersonMatch = false
local wasLockedFirstPerson = false
local crosshairAllowed = false

-- Track visible ProximityPrompts for subtle interactable crosshair highlight
local shownPrompts: { [ProximityPrompt]: boolean } = {}
local isInteractHover = false

-- UI references
local crosshairGui: ScreenGui? = nil
local modalUnlockBtn: TextButton? = nil
local crosshairRoot: Frame? = nil
local reticleScale: UIScale? = nil
local reticleParts: { Frame } = {}
local freeCursorPill: Frame? = nil
local freeCursorLabel: TextLabel? = nil

-- Reasons that require Classic camera mode (non-first-person views)
local CLASSIC_CAMERA_REASONS: { [string]: boolean } = {
	Menu = true,
	Lobby = true,
	Ending = true,
	Spectating = true,
}

local function isTouchOnlyDevice(): boolean
	return UserInputService.TouchEnabled
		and not UserInputService.MouseEnabled
		and not UserInputService.KeyboardEnabled
end

local function hasAnyUnlockReason(): boolean
	return next(unlockReasons) ~= nil
end

local function needsClassicCamera(): boolean
	if not isFirstPersonMatch then
		return true
	end
	for reason in pairs(unlockReasons) do
		if CLASSIC_CAMERA_REASONS[reason] then
			return true
		end
	end
	return false
end

local function updateCrosshairStyle(interactHover: boolean)
	if isInteractHover == interactHover then
		return
	end
	isInteractHover = interactHover

	local col = if interactHover then Config.Colors.CyanZero else Config.Colors.BoneWhite
	local trans = if interactHover then 0.0 else 0.22
	for _, part in ipairs(reticleParts) do
		part.BackgroundColor3 = col
		part.BackgroundTransparency = trans
	end

	if reticleScale then
		local targetScale = if interactHover then 1.28 else 1.0
		if GuiService.ReducedMotionEnabled then
			reticleScale.Scale = targetScale
		else
			TweenService:Create(reticleScale, TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
				Scale = targetScale,
			}):Play()
		end
	end
end

local function recomputePromptHover()
	local count = 0
	for prompt in pairs(shownPrompts) do
		if prompt.Parent and prompt.Enabled then
			count += 1
		else
			shownPrompts[prompt] = nil
		end
	end
	updateCrosshairStyle(count > 0)
end

local function hasBlockingModalReason(): boolean
	return unlockReasons.Menu == true
		or unlockReasons.Ending == true
		or unlockReasons.Store == true
		or unlockReasons.Minigame == true
		or unlockReasons.EscMenu == true
		or unlockReasons.ChatFocus == true
end

local function applyCursorAndCameraState()
	local unlocked = hasAnyUnlockReason() or not isFirstPersonMatch
	local useClassic = needsClassicCamera()
	local touchOnly = isTouchOnlyDevice()

	local desiredCamMode = if useClassic then Enum.CameraMode.Classic else Enum.CameraMode.LockFirstPerson
	if localPlayer.CameraMode ~= desiredCamMode then
		localPlayer.CameraMode = desiredCamMode
	end

	if modalUnlockBtn then
		-- Modal = true unlocks mouse & stops mouse-look rotation while staying in first-person
		modalUnlockBtn.Visible = unlocked and not useClassic
	end

	if not touchOnly then
		if not useClassic then
			-- In first-person match: explicitly enforce LockCenter vs Default (Alt / Minigame / Store)
			if unlocked then
				if UserInputService.MouseBehavior ~= Enum.MouseBehavior.Default then
					UserInputService.MouseBehavior = Enum.MouseBehavior.Default
				end
				if not UserInputService.MouseIconEnabled then
					UserInputService.MouseIconEnabled = true
				end
			else
				if UserInputService.MouseBehavior ~= Enum.MouseBehavior.LockCenter then
					UserInputService.MouseBehavior = Enum.MouseBehavior.LockCenter
				end
				if UserInputService.MouseIconEnabled then
					UserInputService.MouseIconEnabled = false
				end
			end
			wasLockedFirstPerson = true
		else
			-- In Classic mode (Lobby / Menu / Ending / Spectating):
			-- Release LockCenter ONCE when exiting first-person or while a blocking modal is open,
			-- but NEVER fight Roblox CameraModule's LockCurrentPosition (RMB drag) or Classic zoom-in-FP!
			local blockingModal = hasBlockingModalReason()
			if wasLockedFirstPerson or blockingModal then
				if wasLockedFirstPerson then
					-- Leaving LockFirstPerson keeps the Classic zoom at the minimum, which leaves the
					-- lobby camera inside the head with the cursor locked. Push it back to third person.
					local prevMin = localPlayer.CameraMinZoomDistance
					localPlayer.CameraMinZoomDistance = math.max(prevMin, 10)
					task.delay(0.25, function()
						localPlayer.CameraMinZoomDistance = prevMin
					end)
				end
				wasLockedFirstPerson = false
				if UserInputService.MouseBehavior == Enum.MouseBehavior.LockCenter or blockingModal then
					if UserInputService.MouseBehavior ~= Enum.MouseBehavior.Default then
						UserInputService.MouseBehavior = Enum.MouseBehavior.Default
					end
				end
				if not UserInputService.MouseIconEnabled then
					UserInputService.MouseIconEnabled = true
				end
			end
		end
	end

	-- Crosshair visible only in Act1-Act3 first-person when no modal/unlock reason is active
	local showCrosshair = crosshairAllowed and isFirstPersonMatch and not hasAnyUnlockReason()
	if crosshairRoot then
		crosshairRoot.Visible = showCrosshair
	end

	-- Subtle pill when manually freed via Alt during FP gameplay
	if freeCursorPill and freeCursorLabel then
		local manualAlt = (unlockReasons.AltHold == true or unlockReasons.AltToggle == true)
		local otherUi = unlockReasons.Menu == true
			or unlockReasons.Lobby == true
			or unlockReasons.Ending == true
			or unlockReasons.Spectating == true
			or unlockReasons.Minigame == true
			or unlockReasons.Store == true
			or unlockReasons.EscMenu == true
		local showPill = isFirstPersonMatch and manualAlt and not otherUi and not touchOnly
		freeCursorPill.Visible = showPill
		if showPill then
			if unlockReasons.AltToggle then
				freeCursorLabel.Text = "CURSOR FREE (TOGGLED)  |  PRESS [R-ALT] TO RELOCK"
			else
				freeCursorLabel.Text = "CURSOR FREE  |  RELEASE [L-ALT] TO RELOCK"
			end
		end
	end
end

function CursorController.PushUnlock(reason: string)
	if reason == "" then return end
	unlockReasons[reason] = true
	applyCursorAndCameraState()
end

function CursorController.PopUnlock(reason: string)
	if reason == "" then return end
	if unlockReasons[reason] ~= nil then
		unlockReasons[reason] = nil
	end
	applyCursorAndCameraState()
end

function CursorController.SetUnlockReason(reason: string, unlocked: boolean)
	if unlocked then
		CursorController.PushUnlock(reason)
	else
		CursorController.PopUnlock(reason)
	end
end

function CursorController.ClearManualFreeCursor()
	unlockReasons.AltHold = nil
	unlockReasons.AltToggle = nil
	applyCursorAndCameraState()
end

function CursorController.SetFirstPersonMatch(inFp: boolean, showCrosshair: boolean?)
	isFirstPersonMatch = inFp
	crosshairAllowed = if showCrosshair ~= nil then showCrosshair else inFp
	if not inFp then
		unlockReasons.AltHold = nil
		unlockReasons.AltToggle = nil
	end
	applyCursorAndCameraState()
end

function CursorController.IsUnlocked(): boolean
	return hasAnyUnlockReason() or not isFirstPersonMatch
end

function CursorController.GetDebugState(): { [string]: any }
	local reasons: { string } = {}
	for r in pairs(unlockReasons) do
		table.insert(reasons, r)
	end
	table.sort(reasons)
	return {
		isFirstPersonMatch = isFirstPersonMatch,
		crosshairAllowed = crosshairAllowed,
		unlocked = CursorController.IsUnlocked(),
		reasons = reasons,
		cameraMode = localPlayer.CameraMode.Name,
		mouseBehavior = UserInputService.MouseBehavior.Name,
		mouseIconEnabled = UserInputService.MouseIconEnabled,
		modalVisible = if modalUnlockBtn then modalUnlockBtn.Visible else false,
		crosshairVisible = if crosshairRoot then crosshairRoot.Visible else false,
		interactHover = isInteractHover,
	}
end

local function buildCrosshairGui()
	local pg = localPlayer:WaitForChild("PlayerGui")
	local existing = pg:FindFirstChild("RZ_CrosshairGui")
	if existing and existing:IsA("ScreenGui") then
		existing:Destroy()
	end

	local sg = Instance.new("ScreenGui")
	sg.Name = "RZ_CrosshairGui"
	sg.DisplayOrder = 15
	sg.IgnoreGuiInset = true
	sg.ScreenInsets = Enum.ScreenInsets.None
	sg.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	sg.ResetOnSpawn = false
	sg.Parent = pg
	crosshairGui = sg

	-- 1x1 transparent Modal button on-screen at (0,0): unlocks mouse & pauses FP mouse-look without leaving FP
	local mBtn = Instance.new("TextButton")
	mBtn.Name = "ModalUnlockBtn"
	mBtn.Size = UDim2.fromOffset(1, 1)
	mBtn.Position = UDim2.fromOffset(0, 0)
	mBtn.BackgroundTransparency = 1
	mBtn.BorderSizePixel = 0
	mBtn.Text = ""
	mBtn.Modal = true
	mBtn.Active = false
	mBtn.Selectable = false
	mBtn.AutoButtonColor = false
	mBtn.Visible = false
	mBtn.ZIndex = 1
	mBtn.Parent = sg
	modalUnlockBtn = mBtn

	-- Center First-Person Reticle (exact viewport center 0.5, 0.5)
	local root = Instance.new("Frame")
	root.Name = "CrosshairRoot"
	root.AnchorPoint = Vector2.new(0.5, 0.5)
	root.Position = UDim2.fromScale(0.5, 0.5)
	root.Size = UDim2.fromOffset(24, 24)
	root.BackgroundTransparency = 1
	root.Active = false
	root.Interactable = false
	root.Visible = false
	root.ZIndex = 5
	root.Parent = sg
	crosshairRoot = root

	local sc = Instance.new("UIScale")
	sc.Name = "ReticleScale"
	sc.Scale = 1.0
	sc.Parent = root
	reticleScale = sc

	table.clear(reticleParts)

	local function makeTick(name: string, size: UDim2, pos: UDim2)
		local f = Instance.new("Frame")
		f.Name = name
		f.AnchorPoint = Vector2.new(0.5, 0.5)
		f.Position = pos
		f.Size = size
		f.BackgroundColor3 = Config.Colors.BoneWhite
		f.BackgroundTransparency = 0.22
		f.BorderSizePixel = 0
		f.Active = false
		f.Interactable = false
		f.ZIndex = 6
		f.Parent = root

		local st = Instance.new("UIStroke")
		st.Color = Config.Colors.InkDark
		st.Thickness = 1
		st.Transparency = 0.45
		st.Parent = f

		table.insert(reticleParts, f)
	end

	-- Center 2x2 dot + 4 subtle thin ticks
	makeTick("CenterDot", UDim2.fromOffset(2, 2), UDim2.fromScale(0.5, 0.5))
	makeTick("TickTop", UDim2.fromOffset(2, 5), UDim2.new(0.5, 0, 0.5, -7))
	makeTick("TickBottom", UDim2.fromOffset(2, 5), UDim2.new(0.5, 0, 0.5, 7))
	makeTick("TickLeft", UDim2.fromOffset(5, 2), UDim2.new(0.5, -7, 0.5, 0))
	makeTick("TickRight", UDim2.fromOffset(5, 2), UDim2.new(0.5, 7, 0.5, 0))

	-- Manual Alt Free-Cursor indicator pill (positioned below TopbarInset safely)
	local pill = Instance.new("Frame")
	pill.Name = "FreeCursorPill"
	pill.AnchorPoint = Vector2.new(0.5, 0)
	pill.Position = UDim2.new(0.5, 0, 0, 68)
	pill.Size = UDim2.fromOffset(0, 28)
	pill.AutomaticSize = Enum.AutomaticSize.X
	pill.Active = false
	pill.Interactable = false
	pill.Visible = false
	pill.ZIndex = 10
	pill.Parent = sg
	UiTheme.ApplyPanel(pill, {
		accent = UiTheme.Palette.Teal,
		bg = UiTheme.Palette.BgDeep,
		transparency = 0.14,
		withScratches = true,
	})
	freeCursorPill = pill

	local pPad = Instance.new("UIPadding")
	pPad.PaddingLeft = UDim.new(0, 12)
	pPad.PaddingRight = UDim.new(0, 12)
	pPad.Parent = pill

	local pLbl = Instance.new("TextLabel")
	pLbl.Name = "Label"
	pLbl.Size = UDim2.new(0, 0, 1, 0)
	pLbl.AutomaticSize = Enum.AutomaticSize.X
	pLbl.BackgroundTransparency = 1
	pLbl.Font = Enum.Font.Oswald
	pLbl.Text = "CURSOR FREE  |  RELEASE [L-ALT] TO RELOCK"
	pLbl.TextColor3 = UiTheme.Palette.TealBright
	pLbl.TextSize = 15
	pLbl.Active = false
	pLbl.Interactable = false
	pLbl.ZIndex = 11
	pLbl.Parent = pill
	freeCursorLabel = pLbl

	local function syncPillTopInset()
		local topInset = GuiService.TopbarInset
		local topY = math.max(58, math.ceil(topInset.Max.Y)) + 10
		pill.Position = UDim2.new(0.5, 0, 0, topY)
	end
	syncPillTopInset()
	GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(syncPillTopInset)
end

function CursorController.Init()
	if initialized then return end
	initialized = true

	buildCrosshairGui()

	-- Hold LeftAlt = free cursor (release = relock); RightAlt = accessibility toggle
	UserInputService.InputBegan:Connect(function(input: InputObject, gameProcessed: boolean)
		if isTouchOnlyDevice() then return end
		if input.KeyCode == Enum.KeyCode.LeftAlt then
			if isFirstPersonMatch and not unlockReasons.ChatFocus then
				CursorController.PushUnlock("AltHold")
			end
		elseif input.KeyCode == Enum.KeyCode.RightAlt then
			if gameProcessed or unlockReasons.ChatFocus then return end
			if isFirstPersonMatch then
				if unlockReasons.AltToggle then
					CursorController.PopUnlock("AltToggle")
				else
					CursorController.PushUnlock("AltToggle")
				end
			end
		end
	end)

	-- Always process LeftAlt release regardless of gameProcessed so Alt can never stick
	UserInputService.InputEnded:Connect(function(input: InputObject, _gameProcessed: boolean)
		if input.KeyCode == Enum.KeyCode.LeftAlt then
			CursorController.PopUnlock("AltHold")
		end
	end)

	-- Roblox Escape menu safety
	GuiService.MenuOpened:Connect(function()
		unlockReasons.AltHold = nil
		CursorController.PushUnlock("EscMenu")
	end)
	GuiService.MenuClosed:Connect(function()
		CursorController.PopUnlock("EscMenu")
	end)

	-- Chat / TextBox focus safety
	UserInputService.TextBoxFocused:Connect(function()
		unlockReasons.AltHold = nil
		CursorController.PushUnlock("ChatFocus")
	end)
	UserInputService.TextBoxFocusReleased:Connect(function()
		CursorController.PopUnlock("ChatFocus")
	end)

	-- Window focus loss safety (prevents stuck Alt-Tab state)
	UserInputService.WindowFocusReleased:Connect(function()
		unlockReasons.AltHold = nil
		CursorController.PushUnlock("WindowUnfocused")
	end)
	UserInputService.WindowFocused:Connect(function()
		if not UserInputService:IsKeyDown(Enum.KeyCode.LeftAlt) then
			unlockReasons.AltHold = nil
		end
		CursorController.PopUnlock("WindowUnfocused")
	end)

	-- Interactable crosshair feedback via ProximityPromptService
	ProximityPromptService.PromptShown:Connect(function(prompt: ProximityPrompt)
		shownPrompts[prompt] = true
		recomputePromptHover()
	end)
	ProximityPromptService.PromptHidden:Connect(function(prompt: ProximityPrompt)
		shownPrompts[prompt] = nil
		recomputePromptHover()
	end)

	-- Enforce cursor/mouse lock state after CameraModule runs each frame
	RunService:BindToRenderStep("RZ_CursorController", Enum.RenderPriority.Camera.Value + 5, function()
		if unlockReasons.AltHold and not UserInputService:IsKeyDown(Enum.KeyCode.LeftAlt) then
			unlockReasons.AltHold = nil
		end
		applyCursorAndCameraState()
	end)

	applyCursorAndCameraState()
end

return CursorController
