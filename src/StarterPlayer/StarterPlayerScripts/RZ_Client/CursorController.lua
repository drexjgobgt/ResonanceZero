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
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local UiTheme = require(Shared:WaitForChild("UiTheme"))

local CursorController = {}

local localPlayer = Players.LocalPlayer
local initialized = false

-- Reference-counted unlock reasons (reasonName -> true)
local unlockReasons: { [string]: boolean } = {}
local isFirstPersonMatch = false
local wasLockedFirstPerson = false
local crosshairAllowed = false

local COVERING_GUIS = { "ChallengeGui", "StoreGui", "MainMenuGui", "RZ_CutsceneGui" }
local COVERING_FX = { "JumpscareOverlay", "ActTitleCard" }

-- Track visible ProximityPrompts for subtle interactable crosshair highlight
local shownPrompts: { [ProximityPrompt]: boolean } = {}
local isInteractHover = false
local DOT_REST = 0.4 -- in play the dot only marks the centre; it brightens when something can be used

-- UI references
local crosshairGui: ScreenGui? = nil
local modalUnlockBtn: TextButton? = nil
local crosshairRoot: Frame? = nil
local reticleScale: UIScale? = nil
local reticleDot: Frame? = nil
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
	return UiTheme.GetPreferredInput() == "Touch"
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

	local col = if interactHover then UiTheme.Palette.Signal else UiTheme.Palette.Bone
	if reticleDot then
		reticleDot.BackgroundColor3 = col
		reticleDot.BackgroundTransparency = if interactHover then 0 else DOT_REST
	end

	if reticleScale then
		local targetScale = if interactHover then 1.5 else 1.0
		local reduced = GuiService.ReducedMotionEnabled or (localPlayer:GetAttribute("ReduceFlashing") == true)
		if reduced then
			reticleScale.Scale = targetScale
		else
			UiTheme.Tween(reticleScale, { Scale = targetScale }, 0.12)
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

-- Anything drawn over the view hides the dot: panels, menus, cutscenes, the act title and every scare that takes
-- the screen. The scare raises OverlayFxGui to 120 for as long as it holds the view.
local function isViewCovered(): boolean
	if localPlayer:GetAttribute("InMenu") == true or localPlayer:GetAttribute("InCutscene") == true then
		return true
	end
	local pg = localPlayer:FindFirstChild("PlayerGui")
	if not pg then return false end
	for _, name in ipairs(COVERING_GUIS) do
		local gui = pg:FindFirstChild(name)
		if gui and gui:IsA("ScreenGui") and gui.Enabled then return true end
	end
	local fx = pg:FindFirstChild("OverlayFxGui")
	if fx and fx:IsA("ScreenGui") then
		if fx.DisplayOrder >= 120 then return true end
		for _, name in ipairs(COVERING_FX) do
			local layer = fx:FindFirstChild(name)
			if layer and layer:IsA("GuiObject") and layer.Visible then return true end
		end
	end
	return false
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
	local showCrosshair = crosshairAllowed and isFirstPersonMatch and not hasAnyUnlockReason() and not isViewCovered()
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
			local lAlt = UiTheme.GetKeyLabel(Enum.KeyCode.LeftAlt)
			local rAlt = UiTheme.GetKeyLabel(Enum.KeyCode.RightAlt)
			if unlockReasons.AltToggle then
				freeCursorLabel.Text = string.format("CURSOR FREE (TOGGLED)  |  PRESS [%s] TO RELOCK", rAlt)
			else
				freeCursorLabel.Text = string.format("CURSOR FREE  |  RELEASE [%s] TO RELOCK", lAlt)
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
	root.Size = UDim2.fromOffset(28, 28)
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

	-- A dot, not a ring: a ring drew a target over every scene
	local dot = Instance.new("Frame")
	dot.Name = "ReticleDot"
	dot.AnchorPoint = Vector2.new(0.5, 0.5)
	dot.Position = UDim2.fromScale(0.5, 0.5)
	dot.Size = UDim2.fromOffset(4, 4)
	dot.BackgroundColor3 = UiTheme.Palette.Bone
	dot.BackgroundTransparency = DOT_REST
	dot.BorderSizePixel = 0
	dot.Active = false
	dot.Interactable = false
	dot.ZIndex = 6
	dot.Parent = root
	local round = Instance.new("UICorner")
	round.CornerRadius = UDim.new(1, 0)
	round.Parent = dot
	local rim = Instance.new("UIStroke")
	rim.Color = Color3.new(0, 0, 0)
	rim.Transparency = 0.5
	rim.Parent = dot
	reticleDot = dot

	-- Manual Alt Free-Cursor indicator box (flat facility terminal, positioned below TopbarInset)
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
		cornerRadius = 2,
		strokeColor = UiTheme.Palette.Stroke,
		strokeThickness = 1,
		transparency = 0.12,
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
	pLbl.Text = string.format("CURSOR FREE  |  RELEASE [%s] TO RELOCK", UiTheme.GetKeyLabel(Enum.KeyCode.LeftAlt))
	UiTheme.ApplyMono(pLbl, 12, UiTheme.Palette.Bone)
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

	-- React to PreferredInput changes dynamically (e.g. Touch <-> KeyboardAndMouse / Gamepad)
	UiTheme.OnPreferredInputChanged(function()
		applyCursorAndCameraState()
	end, false)

	applyCursorAndCameraState()
end

return CursorController
