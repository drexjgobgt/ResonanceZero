--!strict
-- StarterPlayerScripts.RZ_Client.HudController
-- Wires LobbyGui, GameplayHudGui, OverlayFxGui, EndScreenGui, Spectator Cycling, Typewriter Captions, and Jumpscare routing

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local UiTheme = require(Shared:WaitForChild("UiTheme"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")

local LobbyReadyRemote = Remotes:WaitForChild("LobbyReady", 5) :: RemoteEvent?
local LobbyStateRemote = Remotes:WaitForChild("LobbyState", 5) :: RemoteEvent?
local ObjectiveStateRemote = Remotes:WaitForChild("ObjectiveState") :: RemoteEvent
local ChaseCueRemote = Remotes:WaitForChild("ChaseCue") :: RemoteEvent
local JumpscareRemote = Remotes:WaitForChild("Jumpscare") :: RemoteEvent
local MatchEndRemote = Remotes:WaitForChild("MatchEnd") :: RemoteEvent
local HideRequestRemote = Remotes:WaitForChild("HideRequest") :: RemoteEvent
local MenuActionRemote = Remotes:WaitForChild("MenuAction") :: RemoteEvent
local AudioLogCollectedRemote = Remotes:WaitForChild("AudioLogCollected") :: RemoteEvent
local LifeLostRemote = Remotes:WaitForChild("LifeLost", 10) :: RemoteEvent?

local AudioController = require(script.Parent:WaitForChild("AudioController"))
local JumpscareController = require(script.Parent:WaitForChild("JumpscareController"))

local HudController = {}

export type LiftOverviewEntry = {
	roomIndex: number,
	displayName: string,
	mode: string,
	difficulty: string,
	count: number,
	maxPlayers: number,
	state: string,
	countdown: number,
}

type LiftOverviewRowRef = {
	row: Frame,
	stroke: UIStroke,
	bar: Frame,
	nameLbl: TextLabel,
	tagBg: Frame,
	tagStroke: UIStroke,
	tagLbl: TextLabel,
	countLbl: TextLabel,
	statusLbl: TextLabel,
}

local localPlayer = Players.LocalPlayer
local lobbyGui: ScreenGui? = nil
local lobbyGearHintLabel: TextLabel? = nil
local descentLiftsPanel: Frame? = nil
local descentLiftRows: { [number]: LiftOverviewRowRef } = {}
local hudGui: ScreenGui? = nil
local endGui: ScreenGui? = nil
local fxGui: ScreenGui? = nil
local subtitleGui: ScreenGui? = nil
local subtitleCard: Frame? = nil
local subtitleAccent: Frame? = nil
local subtitleStroke: UIStroke? = nil
local subtitleSpeaker: TextLabel? = nil
local subtitleBody: TextLabel? = nil
local objectiveHintLabel: TextLabel? = nil
local routingCodePanel: Frame? = nil
local routingCodeHeader: TextLabel? = nil
local routingCodeChipsRow: Frame? = nil
local blindTipBanner: Frame? = nil
local blindTipToken = 0
local act2StepState: "read" | "enter" | "door" = "read"
local act2StepStation = ""
local reduceFlashing = false
local radioToken = 0
local lastShownAct = 0
local lastCountdownBeep = -1

-- Player Lives (Hearts) HUD & animation state
type HeartSlotRef = {
	slot: Frame,
	inner: Frame,
	popScale: UIScale,
	outline: TextLabel,
	leftHalf: Frame,
	leftGlyph: TextLabel,
	rightHalf: Frame,
	rightGlyph: TextLabel,
	crack: Frame,
	animating: boolean,
}
local livesPanel: Frame? = nil
local livesStroke: UIStroke? = nil
local livesModeLabel: TextLabel? = nil
local heartsRow: Frame? = nil
local heartSlots: { HeartSlotRef } = {}
local lifeBanner: Frame? = nil
local lifeBannerScale: UIScale? = nil
local lifeBannerTitle: TextLabel? = nil
local lifeBannerSub: TextLabel? = nil
local lifePulseFrame: Frame? = nil
local lifePulseEdges: { Frame } = {}
local lifeBannerToken = 0
local lifePulseToken = 0
local builtMaxLives = 0
local currentHudMode = "Menu"

-- Spectator state
local spectateIndex = 1
local currentSpectateTarget: Player? = nil

local onReturnMenuCb: (() -> ())? = nil
local onLobbyPayloadCb: ((string, boolean, string) -> ())? = nil
local onDistortionCb: ((number, number, number, number?) -> ())? = nil
local onFlashlightTapCb: (() -> ())? = nil
local onTunerTapCb: (() -> ())? = nil
local onLureTapCb: (() -> ())? = nil
local onOpenStoreTabCb: (("STORE" | "LOADOUT" | "PHANTOM") -> ())? = nil

function HudController.SetReduceFlashing(val: boolean)
	reduceFlashing = val
end

function HudController.SetCallbacks(
	returnMenuCb: () -> (),
	lobbyPayloadCb: (string, boolean, string) -> (),
	distortionCb: (number, number, number, number?) -> (),
	flashlightTapCb: () -> (),
	tunerTapCb: () -> (),
	lureTapCb: () -> (),
	openStoreTabCb: (("STORE" | "LOADOUT" | "PHANTOM") -> ())?
)
	onReturnMenuCb = returnMenuCb
	onLobbyPayloadCb = lobbyPayloadCb
	onDistortionCb = distortionCb
	onFlashlightTapCb = flashlightTapCb
	onTunerTapCb = tunerTapCb
	onLureTapCb = lureTapCb
	onOpenStoreTabCb = openStoreTabCb
end

local function parseSpeakerAndBody(rawText: string, explicitSpeaker: string?): (string, string, Color3)
	local speaker = explicitSpeaker or ""
	local body = rawText
	if speaker == "" then
		local bracketTag, rest = string.match(rawText, "^%[([^%]]+)%]%s*(.*)$")
		if bracketTag and rest and rest ~= "" then
			speaker = string.upper(bracketTag)
			body = rest
		else
			local colonTag, colonRest = string.match(rawText, "^([A-Za-z0-9 %-#_]+):%s*(.+)$")
			if colonTag and #colonTag <= 24 and colonRest then
				speaker = string.upper(colonTag)
				body = colonRest
			else
				speaker = "OPERATOR"
			end
		end
	else
		speaker = string.upper(speaker)
	end

	local accent = Config.Colors.CyanZero
	if string.find(speaker, "ALERT") or string.find(speaker, "DISTORTED") or string.find(speaker, "ANOMALY") then
		accent = Config.Colors.DangerRed
	elseif string.find(speaker, "STATIC") or string.find(speaker, "TACTICAL") then
		accent = Config.Colors.WarnAmber
	elseif string.find(speaker, "NARRATOR") then
		accent = Color3.fromRGB(232, 212, 162)
	end

	if string.sub(speaker, -1) ~= ":" then
		speaker = speaker .. ":"
	end
	return speaker, body, accent
end

local function updateSubtitlePosition()
	if not subtitleCard then return end
	local isHidden = localPlayer:GetAttribute("Hidden") == true
	local isSpec = localPlayer:GetAttribute("Spectating") == true
	-- Bottom-center in the wide gap between BottomLeftHud & ControlHintsPanel;
	-- shift cleanly above Btn_ExitHide / SpectatorPanel when either is shown.
	if isHidden or isSpec then
		subtitleCard.Position = UDim2.new(0.5, 0, 0.77, 0)
	else
		subtitleCard.Position = UDim2.new(0.5, 0, 0.94, 0)
	end
end

local function ensureSubtitleUi()
	local pg = localPlayer:WaitForChild("PlayerGui")
	local existing = pg:FindFirstChild("RZ_SubtitleGui")
	if existing and existing:IsA("ScreenGui") then
		existing:Destroy()
	end

	local sg = Instance.new("ScreenGui")
	sg.Name = "RZ_SubtitleGui"
	sg.DisplayOrder = 45
	sg.IgnoreGuiInset = false
	sg.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	sg.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	sg.ResetOnSpawn = false
	sg.Enabled = true
	sg.Parent = pg
	subtitleGui = sg

	local card = Instance.new("Frame")
	card.Name = "SubtitleCard"
	card.AnchorPoint = Vector2.new(0.5, 1)
	card.Position = UDim2.new(0.5, 0, 0.94, 0)
	card.Size = UDim2.new(0.46, 0, 0, 0)
	card.AutomaticSize = Enum.AutomaticSize.Y
	card.Active = false
	card.Interactable = false
	card.Visible = false
	card.ZIndex = 46
	card.Parent = sg
	UiTheme.ApplyPanel(card, {
		accent = UiTheme.Palette.Teal,
		bg = UiTheme.Palette.BgDeep,
		transparency = 0.12,
		withScratches = true,
		withScanlines = true,
		strokeThickness = 1.4,
	})
	subtitleCard = card

	local sizeCon = Instance.new("UISizeConstraint")
	sizeCon.Name = "SubtitleSizeConstraint"
	sizeCon.MinSize = Vector2.new(280, 52)
	sizeCon.MaxSize = Vector2.new(560, 156)
	sizeCon.Parent = card

	subtitleStroke = card:FindFirstChildOfClass("UIStroke")

	local accentBar = Instance.new("Frame")
	accentBar.Name = "SpeakerAccent"
	accentBar.Position = UDim2.fromOffset(0, 0)
	accentBar.Size = UDim2.new(0, 4, 1, 0)
	accentBar.BackgroundColor3 = Config.Colors.CyanZero
	accentBar.BorderSizePixel = 0
	accentBar.Active = false
	accentBar.Interactable = false
	accentBar.ZIndex = 47
	accentBar.Parent = card
	subtitleAccent = accentBar

	local content = Instance.new("Frame")
	content.Name = "Content"
	content.Position = UDim2.fromOffset(0, 0)
	content.Size = UDim2.new(1, 0, 0, 0)
	content.AutomaticSize = Enum.AutomaticSize.Y
	content.BackgroundTransparency = 1
	content.Active = false
	content.Interactable = false
	content.ZIndex = 47
	content.Parent = card

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 16)
	pad.PaddingRight = UDim.new(0, 14)
	pad.PaddingTop = UDim.new(0, 9)
	pad.PaddingBottom = UDim.new(0, 10)
	pad.Parent = content

	local list = Instance.new("UIListLayout")
	list.FillDirection = Enum.FillDirection.Vertical
	list.HorizontalAlignment = Enum.HorizontalAlignment.Left
	list.Padding = UDim.new(0, 3)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = content

	local spk = Instance.new("TextLabel")
	spk.Name = "SpeakerTag"
	spk.Size = UDim2.new(1, 0, 0, 22)
	spk.BackgroundTransparency = 1
	spk.Font = Enum.Font.Oswald
	spk.Text = "OPERATOR:"
	spk.TextColor3 = Config.Colors.CyanZero
	spk.TextSize = 20
	spk.TextStrokeColor3 = Color3.new(0, 0, 0)
	spk.TextStrokeTransparency = 0.55
	spk.TextXAlignment = Enum.TextXAlignment.Left
	spk.LayoutOrder = 1
	spk.Active = false
	spk.Interactable = false
	spk.ZIndex = 48
	spk.Parent = content
	subtitleSpeaker = spk

	local body = Instance.new("TextLabel")
	body.Name = "CaptionText"
	body.Size = UDim2.new(1, 0, 0, 0)
	body.AutomaticSize = Enum.AutomaticSize.Y
	body.BackgroundTransparency = 1
	body.Font = Enum.Font.ArimoBold
	body.Text = ""
	body.TextColor3 = Config.Colors.BoneWhite
	body.TextSize = 22
	body.TextStrokeColor3 = Color3.new(0, 0, 0)
	body.TextStrokeTransparency = 0.50
	body.TextWrapped = true
	body.TextXAlignment = Enum.TextXAlignment.Left
	body.LayoutOrder = 2
	body.Active = false
	body.Interactable = false
	body.ZIndex = 48
	body.Parent = content
	subtitleBody = body

	updateSubtitlePosition()
end

local function showSubtitleInternal(speaker: string, bodyText: string, accent: Color3, duration: number, typewriter: boolean)
	if not (subtitleCard and subtitleSpeaker and subtitleBody) then
		ensureSubtitleUi()
	end
	if not (subtitleCard and subtitleSpeaker and subtitleBody) then return end

	updateSubtitlePosition()
	radioToken += 1
	local tok = radioToken
	local reduced = reduceFlashing or GuiService.ReducedMotionEnabled

	subtitleSpeaker.Text = speaker
	subtitleSpeaker.TextColor3 = accent
	if subtitleAccent then subtitleAccent.BackgroundColor3 = accent end
	if subtitleStroke then subtitleStroke.Color = accent end

	subtitleCard.Visible = true
	subtitleCard.BackgroundTransparency = 1
	subtitleSpeaker.TextTransparency = 1
	subtitleBody.TextTransparency = 1
	if subtitleAccent then subtitleAccent.BackgroundTransparency = 1 end
	if subtitleStroke then subtitleStroke.Transparency = 1 end

	local fadeInTi = TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(subtitleCard, fadeInTi, { BackgroundTransparency = 0.16 }):Play()
	TweenService:Create(subtitleSpeaker, fadeInTi, { TextTransparency = 0 }):Play()
	TweenService:Create(subtitleBody, fadeInTi, { TextTransparency = 0 }):Play()
	if subtitleAccent then
		TweenService:Create(subtitleAccent, fadeInTi, { BackgroundTransparency = 0 }):Play()
	end
	if subtitleStroke then
		TweenService:Create(subtitleStroke, fadeInTi, { Transparency = 0.45 }):Play()
	end

	if typewriter and not reduced then
		subtitleBody.Text = ""
		task.spawn(function()
			local len = #bodyText
			local step = 2
			for i = 1, len, step do
				if radioToken ~= tok or not subtitleBody then return end
				subtitleBody.Text = string.sub(bodyText, 1, math.min(len, i + step - 1))
				task.wait(0.022)
			end
			if radioToken == tok and subtitleBody then
				subtitleBody.Text = bodyText
			end
		end)
	else
		subtitleBody.Text = bodyText
	end

	task.delay(duration, function()
		if radioToken ~= tok or not subtitleCard then return end
		local fadeOutTi = TweenInfo.new(0.26, Enum.EasingStyle.Sine, Enum.EasingDirection.In)
		TweenService:Create(subtitleCard, fadeOutTi, { BackgroundTransparency = 1 }):Play()
		if subtitleSpeaker then
			TweenService:Create(subtitleSpeaker, fadeOutTi, { TextTransparency = 1 }):Play()
		end
		if subtitleBody then
			TweenService:Create(subtitleBody, fadeOutTi, { TextTransparency = 1 }):Play()
		end
		if subtitleAccent then
			TweenService:Create(subtitleAccent, fadeOutTi, { BackgroundTransparency = 1 }):Play()
		end
		if subtitleStroke then
			TweenService:Create(subtitleStroke, fadeOutTi, { Transparency = 1 }):Play()
		end
		task.delay(0.28, function()
			if radioToken == tok and subtitleCard then
				subtitleCard.Visible = false
			end
		end)
	end)
end

function HudController.ShowRadioCaption(text: string, duration: number?, silent: boolean?)
	local dur = duration or 6.0
	local speaker, body, accent = parseSpeakerAndBody(text, nil)
	if not silent then
		AudioController.DuckAmbience(dur, 0.55)
		AudioController.PlayOneShot("RadioStatic", 1.0, 0.50)
	end
	showSubtitleInternal(speaker, body, accent, dur, true)
end

function HudController.ShowTypewriterCaption(title: string, transcript: string, holdAfterSec: number?)
	AudioController.PlayOneShot("StaticBurst", 1.0, 0.55)
	AudioController.DuckAmbience(8.5, 0.48)
	showSubtitleInternal(string.upper(title) .. ":", transcript, Config.Colors.CyanZero, holdAfterSec or 9.0, true)
end

function HudController.ShowActCard(title: string, subtitle: string, holdSec: number?)
	if not fxGui then return end
	-- Don't cover reveal / sight cutscenes: wait until the cutscene chain has ended
	if localPlayer:GetAttribute("InCutscene") == true then
		task.spawn(function()
			local waited, clearFor = 0, 0
			while waited < 30 and clearFor < 0.6 do
				task.wait(0.2)
				waited += 0.2
				if localPlayer:GetAttribute("InCutscene") == true then
					clearFor = 0
				else
					clearFor += 0.2
				end
			end
			HudController.ShowActCard(title, subtitle, holdSec)
		end)
		return
	end
	local card = fxGui:FindFirstChild("ActTitleCard") :: Frame?
	if not card then return end
	local tLbl = card:FindFirstChild("ActTitle") :: TextLabel?
	local sLbl = card:FindFirstChild("ActSubtitle") :: TextLabel?
	if tLbl then tLbl.Text = title end
	if sLbl then sLbl.Text = subtitle end

	card.Visible = true
	card.BackgroundTransparency = 1
	TweenService:Create(card, TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
		BackgroundTransparency = 0.25,
	}):Play()

	task.delay(holdSec or 3.0, function()
		local tw = TweenService:Create(card, TweenInfo.new(0.6, Enum.EasingStyle.Sine, Enum.EasingDirection.In), {
			BackgroundTransparency = 1,
		})
		tw:Play()
		tw.Completed:Connect(function()
			if card.BackgroundTransparency >= 0.98 then
				card.Visible = false
			end
		end)
	end)
end

-- === Spectator Camera & Controls ===
local function getAliveTeammates(): { Player }
	local alive: { Player } = {}
	for _, p in ipairs(Players:GetPlayers()) do
		if p ~= localPlayer and p:GetAttribute("Alive") == true then
			table.insert(alive, p)
		end
	end
	return alive
end

local function applySpectatorTarget(delta: number)
	if localPlayer:GetAttribute("Spectating") ~= true then return end
	local cam = workspace.CurrentCamera
	local alive = getAliveTeammates()

	local specPanel = if hudGui then hudGui:FindFirstChild("SpectatorPanel") else nil
	local targetLbl = if specPanel then specPanel:FindFirstChild("TargetLabel") :: TextLabel? else nil

	if #alive == 0 then
		currentSpectateTarget = nil
		if targetLbl then
			targetLbl.Text = "NO ALIVE TEAMMATES REMAINING"
		end
		if cam then
			cam.CameraType = Enum.CameraType.Custom
		end
		return
	end

	spectateIndex = ((spectateIndex - 1 + delta) % #alive) + 1
	local target = alive[spectateIndex]
	currentSpectateTarget = target

	if targetLbl then
		targetLbl.Text = string.format("SPECTATING: %s (%d/%d)", target.DisplayName, spectateIndex, #alive)
	end

	if cam and target.Character then
		local hum = target.Character:FindFirstChildOfClass("Humanoid")
		if hum then
			cam.CameraType = Enum.CameraType.Custom
			cam.CameraSubject = hum
		end
	end
end

local function restoreLocalCameraSubject()
	currentSpectateTarget = nil
	local cam = workspace.CurrentCamera
	local char = localPlayer.Character
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	if cam and hum then
		cam.CameraSubject = hum
	end
end

local function updateHideAndSpectatorUI()
	if not hudGui then return end
	local isHidden = localPlayer:GetAttribute("Hidden") == true
	local isSpec = localPlayer:GetAttribute("Spectating") == true

	local exitBtn = hudGui:FindFirstChild("Btn_ExitHide") :: TextButton?
	if exitBtn then
		exitBtn.Visible = isHidden
	end

	local oldBanner = hudGui:FindFirstChild("SpectatorBanner") :: TextLabel?
	if oldBanner then
		oldBanner.Visible = false
	end

	-- Legacy SpectatorPanel retired: SpectateController owns the downed/spectator UI + camera
	local specPanel = hudGui:FindFirstChild("SpectatorPanel") :: Frame?
	if specPanel then
		specPanel.Visible = false
	end

	if not isSpec then
		restoreLocalCameraSubject()
	end
	updateSubtitlePosition()
end

function HudController.SetMode(mode: "Menu" | "Lobby" | "Descending" | "Gameplay" | "Cutscene" | "Ending")
	local isMatchServer = workspace:GetAttribute("RZ_ServerRole") == "Match"
	local showLobby = (mode == "Lobby") and not isMatchServer
	if lobbyGui then lobbyGui.Enabled = showLobby end
	if descentLiftsPanel then descentLiftsPanel.Visible = showLobby and (localPlayer:GetAttribute("InMatch") ~= true) end
	if hudGui then
		currentHudMode = mode
		hudGui.Enabled = (mode == "Descending" or mode == "Gameplay")
		local objPanel = hudGui:FindFirstChild("ObjectivePanel") :: Frame?
		if objPanel then objPanel.Visible = (mode == "Gameplay") end
		local hints = hudGui:FindFirstChild("ControlHints") :: GuiObject?
		if hints then hints.Visible = false end
		local hintsPanel = hudGui:FindFirstChild("ControlHintsPanel") :: GuiObject?
		if hintsPanel then hintsPanel.Visible = (mode == "Gameplay") end
		if livesPanel then
			local st = tostring(Shared:GetAttribute("MatchState") or "Lobby")
			local inAct = (st == "Act1" or st == "Act2" or st == "Act3")
			livesPanel.Visible = (mode == "Gameplay" and inAct)
		end
		if blindTipBanner and mode ~= "Gameplay" then
			blindTipBanner.Visible = false
		end
	end
	if endGui then endGui.Enabled = (mode == "Ending") end

	if mode == "Lobby" or mode == "Menu" or mode == "Ending" then
		lastShownAct = 0
		act2StepState = "read"
		act2StepStation = ""
		HudController.ClearRoutingCode(false)
		restoreLocalCameraSubject()
		if lifeBanner then lifeBanner.Visible = false end
		if lifePulseFrame then lifePulseFrame.Visible = false end
		if fxGui then
			local v = fxGui:FindFirstChild("ChaseVignette") :: Frame?
			if v then v.BackgroundTransparency = 1 end
		end
	end
	updateHideAndSpectatorUI()
end

function HudController.UpdateStamina(norm: number)
	if not hudGui then return end
	local bl = hudGui:FindFirstChild("BottomLeftHud")
	local bg = if bl then bl:FindFirstChild("StaminaBarBg") else nil
	local fill = if bg then bg:FindFirstChild("StaminaBarFill") :: Frame? else nil
	local icon = if bg then bg:FindFirstChild("StaminaIcon") :: ImageLabel? else nil
	local low = norm < 0.25
	if fill then
		fill.Size = UDim2.fromScale(math.clamp(norm, 0, 1), 1)
		fill.BackgroundColor3 = if low then Config.Colors.DangerRed else Config.Colors.BoneWhite
	end
	if icon then
		icon.ImageColor3 = if low then Config.Colors.DangerRed else Config.Colors.BoneWhite
	end
end

function HudController.UpdateFlashlight(isOn: boolean, battery: number)
	if not hudGui then return end
	local bl = hudGui:FindFirstChild("BottomLeftHud")
	local hb = if bl then bl:FindFirstChild("Hotbar") else nil
	local slot = if hb then hb:FindFirstChild("Slot_Flashlight") else nil
	local st = if slot then slot:FindFirstChild("Status") :: TextLabel? else nil
	local ic = if slot then slot:FindFirstChild("Icon") :: ImageLabel? else nil
	local color = if battery < Config.FlashlightFlickerThreshold
		then Config.Colors.DangerRed
		elseif isOn then Config.Colors.CyanZero
		else Config.Colors.BoneMuted
	if st then
		st.Text = string.format("%s %d%%", if isOn then "ON" else "OFF", math.floor(battery + 0.5))
		st.TextColor3 = color
	end
	if ic then
		ic.Image = if isOn then Config.Icons.FlashlightOn else Config.Icons.FlashlightOff
		ic.ImageColor3 = if battery < Config.FlashlightFlickerThreshold
			then Config.Colors.DangerRed
			elseif isOn then Config.Colors.CyanZero
			else Config.Colors.BoneWhite
	end
end

local lureCooldownActive = false

local function refreshLureStockUi()
	if lureCooldownActive or not hudGui then return end
	local bl = hudGui:FindFirstChild("BottomLeftHud")
	local hb = if bl then bl:FindFirstChild("Hotbar") else nil
	local slot = if hb then hb:FindFirstChild("Slot_Lure") else nil
	local st = if slot then slot:FindFirstChild("Status") :: TextLabel? else nil
	local ic = if slot then slot:FindFirstChild("Icon") :: ImageLabel? else nil
	local stock = tonumber(localPlayer:GetAttribute("LureStock")) or 0
	if st then
		if stock > 0 then
			st.Text = string.format("READY (%d)", stock)
			st.TextColor3 = Config.Colors.CyanZero
		else
			st.Text = "EMPTY (0)"
			st.TextColor3 = Config.Colors.DangerRed
		end
	end
	if ic then
		ic.ImageColor3 = if stock > 0 then Config.Colors.CyanZero else Config.Colors.BoneMuted
	end
end

function HudController.UpdateLureCooldown(seconds: number)
	if not hudGui then return end
	local bl = hudGui:FindFirstChild("BottomLeftHud")
	local hb = if bl then bl:FindFirstChild("Hotbar") else nil
	local slot = if hb then hb:FindFirstChild("Slot_Lure") else nil
	local st = if slot then slot:FindFirstChild("Status") :: TextLabel? else nil
	local ic = if slot then slot:FindFirstChild("Icon") :: ImageLabel? else nil
	if not st then return end
	lureCooldownActive = true
	task.spawn(function()
		for s = math.ceil(seconds), 1, -1 do
			if not st then break end
			local stock = tonumber(localPlayer:GetAttribute("LureStock")) or 0
			st.Text = string.format("%ds (%d)", s, stock)
			st.TextColor3 = Config.Colors.BoneMuted
			if ic then ic.ImageColor3 = Config.Colors.BoneMuted end
			task.wait(1)
		end
		lureCooldownActive = false
		refreshLureStockUi()
	end)
end

-- === Player Lives (Hearts) HUD & Life-Lost Animation ===
local function isReducedMotion(): boolean
	return reduceFlashing or GuiService.ReducedMotionEnabled
end

local function isHardcoreMode(): boolean
	return tostring(Shared:GetAttribute("Difficulty") or "Standard") == "Hardcore"
end

local function getHeartFillColor(): Color3
	if isHardcoreMode() then
		return Color3.fromRGB(236, 48, 42)
	end
	return Color3.fromRGB(214, 54, 48)
end

local function buildHeartSlot(parent: Instance, idx: number, fillColor: Color3): HeartSlotRef
	local slot = Instance.new("Frame")
	slot.Name = "Heart_" .. tostring(idx)
	slot.Size = UDim2.new(0, 36, 0, 36)
	slot.BackgroundTransparency = 1
	slot.ClipsDescendants = false
	slot.LayoutOrder = idx
	slot.ZIndex = 3
	slot.Parent = parent

	local ar = Instance.new("UIAspectRatioConstraint")
	ar.AspectRatio = 1
	ar.Parent = slot

	local inner = Instance.new("Frame")
	inner.Name = "SlotInner"
	inner.AnchorPoint = Vector2.new(0.5, 0.5)
	inner.Position = UDim2.fromScale(0.5, 0.5)
	inner.Size = UDim2.fromScale(1, 1)
	inner.BackgroundTransparency = 1
	inner.ZIndex = 3
	inner.Parent = slot

	local popScale = Instance.new("UIScale")
	popScale.Name = "PopScale"
	popScale.Scale = 1
	popScale.Parent = inner

	local outline = Instance.new("TextLabel")
	outline.Name = "OutlineGlyph"
	outline.Size = UDim2.fromScale(1, 1)
	outline.BackgroundTransparency = 1
	outline.Font = Enum.Font.ArimoBold
	outline.Text = "\u{2661}"
	outline.TextSize = 34
	outline.TextColor3 = Color3.fromRGB(115, 118, 124)
	outline.TextTransparency = 0.20
	outline.ZIndex = 3
	outline.Parent = inner

	local leftHalf = Instance.new("Frame")
	leftHalf.Name = "LeftHalf"
	leftHalf.AnchorPoint = Vector2.new(1, 0.5)
	leftHalf.Position = UDim2.fromScale(0.5, 0.5)
	leftHalf.Size = UDim2.fromScale(0.5, 1)
	leftHalf.BackgroundTransparency = 1
	leftHalf.ClipsDescendants = true
	leftHalf.ZIndex = 4
	leftHalf.Parent = inner

	local leftGlyph = Instance.new("TextLabel")
	leftGlyph.Name = "Glyph"
	leftGlyph.Position = UDim2.fromScale(0, 0)
	leftGlyph.Size = UDim2.fromScale(2, 1)
	leftGlyph.BackgroundTransparency = 1
	leftGlyph.Font = Enum.Font.ArimoBold
	leftGlyph.Text = "\u{2665}"
	leftGlyph.TextSize = 34
	leftGlyph.TextColor3 = fillColor
	leftGlyph.TextStrokeColor3 = Color3.fromRGB(20, 8, 8)
	leftGlyph.TextStrokeTransparency = 0.40
	leftGlyph.ZIndex = 4
	leftGlyph.Parent = leftHalf

	local rightHalf = Instance.new("Frame")
	rightHalf.Name = "RightHalf"
	rightHalf.AnchorPoint = Vector2.new(0, 0.5)
	rightHalf.Position = UDim2.fromScale(0.5, 0.5)
	rightHalf.Size = UDim2.fromScale(0.5, 1)
	rightHalf.BackgroundTransparency = 1
	rightHalf.ClipsDescendants = true
	rightHalf.ZIndex = 4
	rightHalf.Parent = inner

	local rightGlyph = Instance.new("TextLabel")
	rightGlyph.Name = "Glyph"
	rightGlyph.Position = UDim2.fromScale(-1, 0)
	rightGlyph.Size = UDim2.fromScale(2, 1)
	rightGlyph.BackgroundTransparency = 1
	rightGlyph.Font = Enum.Font.ArimoBold
	rightGlyph.Text = "\u{2665}"
	rightGlyph.TextSize = 34
	rightGlyph.TextColor3 = fillColor
	rightGlyph.TextStrokeColor3 = Color3.fromRGB(20, 8, 8)
	rightGlyph.TextStrokeTransparency = 0.40
	rightGlyph.ZIndex = 4
	rightGlyph.Parent = rightHalf

	local crack = Instance.new("Frame")
	crack.Name = "CrackOverlay"
	crack.AnchorPoint = Vector2.new(0.5, 0.5)
	crack.Position = UDim2.fromScale(0.5, 0.5)
	crack.Size = UDim2.fromScale(0.9, 0.9)
	crack.BackgroundTransparency = 1
	crack.Visible = false
	crack.ZIndex = 6
	crack.Parent = inner

	local segSpecs = {
		{ pos = UDim2.fromScale(0.48, 0.25), rot = 18 },
		{ pos = UDim2.fromScale(0.52, 0.50), rot = -22 },
		{ pos = UDim2.fromScale(0.47, 0.74), rot = 16 },
	}
	for sIdx, spec in ipairs(segSpecs) do
		local seg = Instance.new("Frame")
		seg.Name = "CrackSeg_" .. tostring(sIdx)
		seg.AnchorPoint = Vector2.new(0.5, 0.5)
		seg.Position = spec.pos
		seg.Size = UDim2.new(0, 3, 0.34, 0)
		seg.Rotation = spec.rot
		seg.BorderSizePixel = 0
		seg.BackgroundColor3 = Config.Colors.BoneWhite
		seg.ZIndex = 6
		seg.Parent = crack
	end

	return {
		slot = slot,
		inner = inner,
		popScale = popScale,
		outline = outline,
		leftHalf = leftHalf,
		leftGlyph = leftGlyph,
		rightHalf = rightHalf,
		rightGlyph = rightGlyph,
		crack = crack,
		animating = false,
	}
end

local function rebuildHeartSlots(maxLives: number)
	if not heartsRow then return end
	local clampedMax = math.clamp(math.floor(maxLives), 1, 6)
	if builtMaxLives == clampedMax and #heartSlots == clampedMax then
		return
	end
	builtMaxLives = clampedMax
	for _, ref in ipairs(heartSlots) do
		if ref.slot and ref.slot.Parent then
			ref.slot:Destroy()
		end
	end
	table.clear(heartSlots)

	local fillColor = getHeartFillColor()
	for i = 1, clampedMax do
		table.insert(heartSlots, buildHeartSlot(heartsRow, i, fillColor))
	end
end

local function refreshLivesPanelStyle()
	if not livesPanel then return end
	local hc = isHardcoreMode()
	local invuln = localPlayer:GetAttribute("Invulnerable") == true
	local st = tostring(Shared:GetAttribute("MatchState") or "Lobby")
	local inAct = (st == "Act1" or st == "Act2" or st == "Act3")
	livesPanel.Visible = (currentHudMode == "Gameplay" and inAct)

	if invuln then
		livesPanel.BackgroundColor3 = UiTheme.DarkTint(UiTheme.Palette.Teal, 0.22)
		if livesStroke then
			livesStroke.Color = UiTheme.Palette.TealBright
			livesStroke.Transparency = 0.18
		end
		if livesModeLabel then
			livesModeLabel.Text = "SHIELDED"
			livesModeLabel.TextColor3 = UiTheme.Palette.TealBright
		end
	elseif hc then
		livesPanel.BackgroundColor3 = UiTheme.DarkTint(UiTheme.Palette.Crimson, 0.25)
		if livesStroke then
			livesStroke.Color = UiTheme.Palette.CrimsonBright
			livesStroke.Transparency = 0.20
		end
		if livesModeLabel then
			livesModeLabel.Text = "HARDCORE"
			livesModeLabel.TextColor3 = UiTheme.Palette.CrimsonBright
		end
	else
		livesPanel.BackgroundColor3 = UiTheme.Palette.BgPanel
		if livesStroke then
			livesStroke.Color = UiTheme.Palette.Teal
			livesStroke.Transparency = 0.35
		end
		if livesModeLabel then
			livesModeLabel.Text = "INTEGRITY"
			livesModeLabel.TextColor3 = UiTheme.Palette.TealBright
		end
	end
end

local function syncHeartsToAttributes()
	local hc = isHardcoreMode()
	local defaultMax = if hc then Config.LivesHardcore else Config.LivesStandard
	local maxLives = tonumber(localPlayer:GetAttribute("MaxLives")) or defaultMax
	local curLives = tonumber(localPlayer:GetAttribute("Lives"))
	if curLives == nil then curLives = maxLives end
	curLives = math.clamp(math.floor(curLives), 0, maxLives)

	rebuildHeartSlots(maxLives)
	refreshLivesPanelStyle()

	local fillColor = getHeartFillColor()
	for idx, ref in ipairs(heartSlots) do
		if ref.animating then continue end
		local filled = idx <= curLives
		ref.inner.Position = UDim2.fromScale(0.5, 0.5)
		ref.inner.Rotation = 0
		ref.popScale.Scale = 1
		ref.crack.Visible = false
		ref.leftHalf.Position = UDim2.fromScale(0.5, 0.5)
		ref.leftHalf.Rotation = 0
		ref.rightHalf.Position = UDim2.fromScale(0.5, 0.5)
		ref.rightHalf.Rotation = 0
		ref.leftHalf.Visible = filled
		ref.rightHalf.Visible = filled
		ref.leftGlyph.TextColor3 = fillColor
		ref.rightGlyph.TextColor3 = fillColor
		ref.leftGlyph.TextTransparency = if filled then 0 else 1
		ref.rightGlyph.TextTransparency = if filled then 0 else 1
		ref.outline.TextColor3 = Color3.fromRGB(142, 64, 60)
		ref.outline.TextTransparency = if filled then 1 else 0.12
	end
end

local function ensureLivesUi()
	if hudGui then
		local existingPanel = hudGui:FindFirstChild("LivesPanel")
		if existingPanel then existingPanel:Destroy() end

		local panel = Instance.new("Frame")
		panel.Name = "LivesPanel"
		panel.AnchorPoint = Vector2.new(1, 0)
		panel.Position = UDim2.new(0.98, 0, 0.03, 134)
		panel.Size = UDim2.new(0, 264, 0, 54)
		panel.Visible = false
		panel.ZIndex = 4
		panel.Parent = hudGui
		UiTheme.ApplyPanel(panel, {
			accent = UiTheme.Palette.Teal,
			bg = UiTheme.Palette.BgPanel,
			transparency = 0.10,
			withScratches = true,
			withScanlines = true,
			strokeThickness = 1.5,
		})
		livesPanel = panel
		livesStroke = panel:FindFirstChildOfClass("UIStroke")

		local pad = Instance.new("UIPadding")
		pad.PaddingLeft = UDim.new(0, 12)
		pad.PaddingRight = UDim.new(0, 12)
		pad.PaddingTop = UDim.new(0, 6)
		pad.PaddingBottom = UDim.new(0, 6)
		pad.Parent = panel

		local modeLbl = Instance.new("TextLabel")
		modeLbl.Name = "ModeLabel"
		modeLbl.Position = UDim2.new(0, 0, 0, 0)
		modeLbl.Size = UDim2.new(0, 108, 1, 0)
		modeLbl.BackgroundTransparency = 1
		modeLbl.Font = Enum.Font.Oswald
		modeLbl.Text = "INTEGRITY"
		modeLbl.TextSize = 22
		modeLbl.TextColor3 = Config.Colors.CyanZero
		modeLbl.TextXAlignment = Enum.TextXAlignment.Left
		modeLbl.TextYAlignment = Enum.TextYAlignment.Center
		modeLbl.ZIndex = 5
		modeLbl.Parent = panel
		livesModeLabel = modeLbl

		local row = Instance.new("Frame")
		row.Name = "HeartsRow"
		row.AnchorPoint = Vector2.new(1, 0.5)
		row.Position = UDim2.new(1, 0, 0.5, 0)
		row.Size = UDim2.new(0, 126, 0, 38)
		row.BackgroundTransparency = 1
		row.ClipsDescendants = false
		row.ZIndex = 5
		row.Parent = panel
		heartsRow = row

		local layout = Instance.new("UIListLayout")
		layout.FillDirection = Enum.FillDirection.Horizontal
		layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
		layout.VerticalAlignment = Enum.VerticalAlignment.Center
		layout.Padding = UDim.new(0, 8)
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.Parent = row

		local existingBanner = hudGui:FindFirstChild("LifeLostBanner")
		if existingBanner then existingBanner:Destroy() end

		local banner = Instance.new("Frame")
		banner.Name = "LifeLostBanner"
		banner.AnchorPoint = Vector2.new(0.5, 0.5)
		banner.Position = UDim2.fromScale(0.5, 0.30)
		banner.Size = UDim2.new(0, 0, 0, 0)
		banner.AutomaticSize = Enum.AutomaticSize.XY
		banner.BackgroundColor3 = Config.Colors.InkDark
		banner.BackgroundTransparency = 0.16
		banner.BorderSizePixel = 0
		banner.Visible = false
		banner.ZIndex = 20
		banner.Parent = hudGui
		lifeBanner = banner

		local bScale = Instance.new("UIScale")
		bScale.Name = "BannerScale"
		bScale.Scale = 1
		bScale.Parent = banner
		lifeBannerScale = bScale

		local bStroke = Instance.new("UIStroke")
		bStroke.Thickness = 2
		bStroke.Color = Config.Colors.DangerRed
		bStroke.Transparency = 0.15
		bStroke.Parent = banner

		local bPad = Instance.new("UIPadding")
		bPad.PaddingLeft = UDim.new(0, 26)
		bPad.PaddingRight = UDim.new(0, 26)
		bPad.PaddingTop = UDim.new(0, 12)
		bPad.PaddingBottom = UDim.new(0, 12)
		bPad.Parent = banner

		local bLayout = Instance.new("UIListLayout")
		bLayout.FillDirection = Enum.FillDirection.Vertical
		bLayout.HorizontalAlignment = Enum.HorizontalAlignment.Center
		bLayout.Padding = UDim.new(0, 4)
		bLayout.SortOrder = Enum.SortOrder.LayoutOrder
		bLayout.Parent = banner

		local bTitle = Instance.new("TextLabel")
		bTitle.Name = "Title"
		bTitle.Size = UDim2.new(0, 0, 0, 0)
		bTitle.AutomaticSize = Enum.AutomaticSize.XY
		bTitle.BackgroundTransparency = 1
		bTitle.Font = Enum.Font.Oswald
		bTitle.Text = "SIGNAL INTEGRITY: 2 LEFT"
		bTitle.TextSize = 34
		bTitle.TextColor3 = Config.Colors.DangerRed
		bTitle.LayoutOrder = 1
		bTitle.ZIndex = 21
		bTitle.Parent = banner
		lifeBannerTitle = bTitle

		local bSub = Instance.new("TextLabel")
		bSub.Name = "Subtitle"
		bSub.Size = UDim2.new(0, 0, 0, 0)
		bSub.AutomaticSize = Enum.AutomaticSize.XY
		bSub.BackgroundTransparency = 1
		bSub.Font = Enum.Font.SpecialElite
		bSub.Text = "RECALIBRATING AT SAFE CHECKPOINT"
		bSub.TextSize = 22
		bSub.TextColor3 = Config.Colors.BoneWhite
		bSub.LayoutOrder = 2
		bSub.ZIndex = 21
		bSub.Parent = banner
		lifeBannerSub = bSub
	end

	if fxGui then
		local existingPulse = fxGui:FindFirstChild("LifeLostPulse")
		if existingPulse then existingPulse:Destroy() end
		table.clear(lifePulseEdges)

		local pulse = Instance.new("Frame")
		pulse.Name = "LifeLostPulse"
		pulse.Size = UDim2.fromScale(1, 1)
		pulse.BackgroundTransparency = 1
		pulse.Active = false
		pulse.Interactable = false
		pulse.Visible = false
		pulse.ZIndex = 12
		pulse.Parent = fxGui
		lifePulseFrame = pulse

		local edgeSpecs = {
			{ name = "EdgeTop", pos = UDim2.fromScale(0, 0), size = UDim2.fromScale(1, 0.24), rot = 90 },
			{ name = "EdgeBottom", pos = UDim2.fromScale(0, 0.76), size = UDim2.fromScale(1, 0.24), rot = 270 },
			{ name = "EdgeLeft", pos = UDim2.fromScale(0, 0), size = UDim2.fromScale(0.18, 1), rot = 0 },
			{ name = "EdgeRight", pos = UDim2.fromScale(0.82, 0), size = UDim2.fromScale(0.18, 1), rot = 180 },
		}
		for _, spec in ipairs(edgeSpecs) do
			local f = Instance.new("Frame")
			f.Name = spec.name
			f.Position = spec.pos
			f.Size = spec.size
			f.BorderSizePixel = 0
			f.BackgroundColor3 = Color3.fromRGB(205, 32, 28)
			f.BackgroundTransparency = 1
			f.Active = false
			f.Interactable = false
			f.ZIndex = 12
			f.Parent = pulse

			local grad = Instance.new("UIGradient")
			grad.Rotation = spec.rot
			grad.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 0.0),
				NumberSequenceKeypoint.new(0.45, 0.55),
				NumberSequenceKeypoint.new(1, 1.0),
			})
			grad.Parent = f
			table.insert(lifePulseEdges, f)
		end
	end
end

local function playLifeLostPulse()
	if isReducedMotion() or not lifePulseFrame then return end
	lifePulseToken += 1
	local tok = lifePulseToken
	lifePulseFrame.Visible = true
	for _, edge in ipairs(lifePulseEdges) do
		edge.BackgroundTransparency = 1
		TweenService:Create(edge, TweenInfo.new(0.12, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundTransparency = 0.24,
		}):Play()
	end
	task.delay(0.32, function()
		if lifePulseToken ~= tok then return end
		for _, edge in ipairs(lifePulseEdges) do
			TweenService:Create(edge, TweenInfo.new(0.65, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {
				BackgroundTransparency = 1,
			}):Play()
		end
		task.delay(0.68, function()
			if lifePulseToken == tok and lifePulseFrame then
				lifePulseFrame.Visible = false
			end
		end)
	end)
end

local function showLifeLostBanner(livesLeft: number)
	if not (lifeBanner and lifeBannerTitle and lifeBannerSub) then return end
	lifeBannerToken += 1
	local tok = lifeBannerToken
	local reduced = isReducedMotion()

	if livesLeft <= 0 then
		lifeBannerTitle.Text = "SIGNAL LOST"
		lifeBannerSub.Text = "ALL LIVES DEPLETED"
	elseif livesLeft == 1 then
		lifeBannerTitle.Text = "LAST LIFE"
		lifeBannerSub.Text = "SIGNAL CRITICAL - FINAL ATTEMPT"
	else
		lifeBannerTitle.Text = string.format("SIGNAL INTEGRITY: %d LEFT", livesLeft)
		lifeBannerSub.Text = "RECALIBRATING AT SAFE CHECKPOINT"
	end

	lifeBanner.Visible = true
	lifeBanner.BackgroundTransparency = 1
	lifeBannerTitle.TextTransparency = 1
	lifeBannerSub.TextTransparency = 1

	TweenService:Create(lifeBanner, TweenInfo.new(0.18, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
		BackgroundTransparency = 0.16,
	}):Play()
	TweenService:Create(lifeBannerTitle, TweenInfo.new(0.18, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
		TextTransparency = 0,
	}):Play()
	TweenService:Create(lifeBannerSub, TweenInfo.new(0.18, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
		TextTransparency = 0,
	}):Play()

	if lifeBannerScale then
		if reduced then
			lifeBannerScale.Scale = 1
		else
			lifeBannerScale.Scale = 0.84
			TweenService:Create(lifeBannerScale, TweenInfo.new(0.24, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
				Scale = 1.0,
			}):Play()
		end
	end

	local holdSec = if livesLeft <= 0 then 1.25 else 2.2
	task.delay(holdSec, function()
		if lifeBannerToken ~= tok or not lifeBanner then return end
		TweenService:Create(lifeBanner, TweenInfo.new(0.40, Enum.EasingStyle.Sine, Enum.EasingDirection.In), {
			BackgroundTransparency = 1,
		}):Play()
		if lifeBannerTitle then
			TweenService:Create(lifeBannerTitle, TweenInfo.new(0.40, Enum.EasingStyle.Sine, Enum.EasingDirection.In), {
				TextTransparency = 1,
			}):Play()
		end
		if lifeBannerSub then
			TweenService:Create(lifeBannerSub, TweenInfo.new(0.40, Enum.EasingStyle.Sine, Enum.EasingDirection.In), {
				TextTransparency = 1,
			}):Play()
		end
		task.delay(0.42, function()
			if lifeBannerToken == tok and lifeBanner then
				lifeBanner.Visible = false
			end
		end)
	end)
end

local function animateHeartLost(lostIdx: number)
	local ref = heartSlots[lostIdx]
	if not ref then return end
	ref.animating = true
	local reduced = isReducedMotion()

	ref.leftHalf.Visible = true
	ref.rightHalf.Visible = true
	ref.leftHalf.Position = UDim2.fromScale(0.5, 0.5)
	ref.leftHalf.Rotation = 0
	ref.rightHalf.Position = UDim2.fromScale(0.5, 0.5)
	ref.rightHalf.Rotation = 0
	ref.leftGlyph.TextTransparency = 0
	ref.rightGlyph.TextTransparency = 0
	ref.outline.TextColor3 = Color3.fromRGB(135, 62, 58)
	ref.outline.TextTransparency = 0.15

	if reduced then
		-- ReducedMotion / ReduceFlashing: clean fade to empty outline only (no shake, flash, or flying split)
		ref.crack.Visible = false
		TweenService:Create(ref.leftGlyph, TweenInfo.new(0.42, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
			TextTransparency = 1,
		}):Play()
		TweenService:Create(ref.rightGlyph, TweenInfo.new(0.42, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
			TextTransparency = 1,
		}):Play()
		task.delay(0.45, function()
			ref.animating = false
			syncHeartsToAttributes()
		end)
		return
	end

	task.spawn(function()
		-- Phase 1: Pulse big + flash vivid red
		ref.leftGlyph.TextColor3 = Color3.fromRGB(255, 118, 108)
		ref.rightGlyph.TextColor3 = Color3.fromRGB(255, 118, 108)
		TweenService:Create(ref.popScale, TweenInfo.new(0.14, Enum.EasingStyle.Back, Enum.EasingDirection.Out), {
			Scale = 1.56,
		}):Play()
		task.wait(0.14)

		-- Phase 2: Shake + crack fracture flash down the middle
		ref.leftGlyph.TextColor3 = Color3.fromRGB(255, 42, 36)
		ref.rightGlyph.TextColor3 = Color3.fromRGB(255, 42, 36)
		ref.crack.Visible = true
		local shakeEnd = os.clock() + 0.42
		local flip = 1
		while os.clock() < shakeEnd do
			flip = -flip
			ref.inner.Position = UDim2.new(0.5, flip * 5, 0.5, (math.random() * 2 - 1) * 3)
			ref.inner.Rotation = flip * 11
			task.wait(0.04)
		end
		ref.inner.Position = UDim2.fromScale(0.5, 0.5)
		ref.inner.Rotation = 0

		-- Phase 3: Split two halves apart + rotate + fade into empty outline
		local splitTi = TweenInfo.new(0.52, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		TweenService:Create(ref.leftHalf, splitTi, {
			Position = UDim2.new(0.5, -16, 0.5, 10),
			Rotation = -28,
		}):Play()
		TweenService:Create(ref.rightHalf, splitTi, {
			Position = UDim2.new(0.5, 16, 0.5, 10),
			Rotation = 28,
		}):Play()
		TweenService:Create(ref.leftGlyph, splitTi, { TextTransparency = 1 }):Play()
		TweenService:Create(ref.rightGlyph, splitTi, { TextTransparency = 1 }):Play()
		TweenService:Create(ref.popScale, TweenInfo.new(0.36, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
			Scale = 1.0,
		}):Play()
		task.delay(0.18, function()
			if ref.crack and ref.crack.Parent then
				ref.crack.Visible = false
			end
		end)

		task.wait(0.56)
		ref.animating = false
		syncHeartsToAttributes()
	end)
end

local function handleLifeLostEvent(payload: any)
	if typeof(payload) ~= "table" then return end
	local maxLives = math.max(1, math.floor(tonumber(payload.maxLives) or tonumber(localPlayer:GetAttribute("MaxLives")) or Config.LivesStandard))
	local livesLeft = math.clamp(math.floor(tonumber(payload.lives) or 0), 0, maxLives)

	rebuildHeartSlots(maxLives)
	refreshLivesPanelStyle()

	-- Hold the lost heart visibly intact during the EchoCapture jumpscare + blackout veil (~1.45s),
	-- then play the crack/split/shatter, red edge pulse, heartbeat, and banner in unobstructed view.
	local lostIdx = livesLeft + 1
	local lostRef = if lostIdx >= 1 and lostIdx <= #heartSlots then heartSlots[lostIdx] else nil
	if lostRef then
		lostRef.animating = true
		lostRef.leftHalf.Visible = true
		lostRef.rightHalf.Visible = true
		lostRef.leftGlyph.TextTransparency = 0
		lostRef.rightGlyph.TextTransparency = 0
	end

	task.delay(1.45, function()
		if currentHudMode ~= "Gameplay" then
			if lostRef then lostRef.animating = false end
			syncHeartsToAttributes()
			return
		end

		AudioController.PlayOneShot("Heartbeat", if livesLeft <= 1 then 1.15 else 0.94, 0.90)
		AudioController.PlayKey("HeavyThudOutside", if livesLeft <= 0 then 0.78 else 0.94, 0.72)

		playLifeLostPulse()
		showLifeLostBanner(livesLeft)

		if lostRef then
			animateHeartLost(lostIdx)
		else
			syncHeartsToAttributes()
		end
	end)
end

local function computeObjectiveStepHint(actNum: number, exitUnlocked: boolean, payload: any?): string
	if actNum == 1 then
		if tostring(localPlayer:GetAttribute("CarryingFuse") or "") ~= "" then
			return "CARRYING FUSE CELL: Follow [T] Tuner to an offline (red) Dampener!"
		end
		return "HINT: Find 3 Fuse Cells for offline Dampeners & calibrate all 3 bands on 5 Dampeners."
	elseif actNum == 2 then
		if localPlayer:GetAttribute("CarryingOverrideKey") == true then
			return "CARRYING OVERRIDE KEY: Insert it into Archive Console B (inside Archive Room)!"
		end
		if act2StepState == "enter" then
			if act2StepStation ~= "" then
				return string.format("2. Enter verified code & pass Mimic Handshake at Console B (%s)", act2StepStation)
			end
			return "2. Enter verified code & pass Mimic Handshake at Console B"
		elseif act2StepState == "door" then
			return "3. Relay routed! Proceed to the next Panel A or grab Override Key in Records Annex."
		else
			return "1. Filter Mimic spoof at Panel A (Flooded Storage / Specimen Wing / NW Workshop)"
		end
	elseif actNum == 3 then
		if exitUnlocked then
			return "HINT: Follow [T] Tuner East to the open Airlock and step inside to evacuate!"
		elseif typeof(payload) == "table" and payload.corePurgeReady == true then
			return "FINAL STEP: Activate the Central Core Console for Zero-Point Purge!"
		elseif typeof(payload) == "table" and (tonumber(payload.subBreakersDone) or 0) < (tonumber(payload.subBreakersTotal) or 2) then
			return "1. Reset 2 Breakers in West Substation & inspect the 4 Sequence Clue Terminals."
		else
			return "2. Prime all 4 Phase Consoles IN CLUE ORDER (3 locks each), then purge the Core!"
		end
	end
	return "HINT: Follow [T] Tuner Ping toward the active objective. Keep noise low."
end

local function updateAct3SequenceStrip(orderKnown: { string }?)
	if not (routingCodePanel and routingCodeHeader and routingCodeChipsRow) then return end
	if not orderKnown or #orderKnown == 0 then
		routingCodePanel.Visible = false
		return
	end
	routingCodeHeader.Text = "ACT III PHASE SEQUENCE (CLUE ORDER):"
	for _, c in ipairs(routingCodeChipsRow:GetChildren()) do
		if c:IsA("GuiObject") then c:Destroy() end
	end
	for i, label in ipairs(orderKnown) do
		local known = (label ~= "???")
		local col = if known then Config.Colors.CyanZero else Config.Colors.BoneMuted
		local chip = Instance.new("TextLabel")
		chip.Name = "Seq_" .. tostring(i)
		chip.LayoutOrder = i
		chip.Size = UDim2.new(0, 76, 0, 28)
		chip.BackgroundColor3 = if known then UiTheme.DarkTint(col, 0.25) else UiTheme.Palette.BgPanel
		chip.BorderSizePixel = 0
		chip.Font = Enum.Font.Oswald
		chip.Text = string.format("%d:%s", i, label)
		chip.TextColor3 = col
		chip.TextSize = 15
		chip.ZIndex = 6
		chip.Parent = routingCodeChipsRow
		local st = Instance.new("UIStroke")
		st.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		st.Color = col
		st.Thickness = 1.4
		st.Transparency = if known then 0.15 else 0.55
		st.Parent = chip
		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 4)
		corner.Parent = chip
	end
	routingCodePanel.Visible = (currentHudMode == "Gameplay")
end

function HudController.SetObjectiveStepHint(hintText: string)
	if objectiveHintLabel then
		objectiveHintLabel.Text = hintText
	end
end

function HudController.SetRoutingCode(stationId: string, pattern: { string })
	act2StepState = "enter"
	act2StepStation = stationId
	if objectiveHintLabel then
		objectiveHintLabel.Text = computeObjectiveStepHint(2, false)
	end
	if not (routingCodePanel and routingCodeHeader and routingCodeChipsRow) then return end

	routingCodeHeader.Text = string.format("ROUTING CODE (%s):", string.upper(stationId))
	for _, c in ipairs(routingCodeChipsRow:GetChildren()) do
		if c:IsA("GuiObject") then c:Destroy() end
	end

	local count = #pattern
	local chipW = if count >= 6 then 48 elseif count == 5 then 58 else 68
	local useSep = (count <= 4)
	for i, tone in ipairs(pattern) do
		local toneCol = Config.RouteToneColors[tone] or UiTheme.Palette.TealBright
		local chip = Instance.new("TextLabel")
		chip.Name = "Chip_" .. tostring(i)
		chip.LayoutOrder = i * 2 - 1
		chip.Size = UDim2.new(0, chipW, 0, 28)
		chip.BackgroundColor3 = UiTheme.DarkTint(toneCol, 0.25)
		chip.BorderSizePixel = 0
		chip.Font = Enum.Font.Oswald
		chip.Text = tone
		chip.TextColor3 = toneCol
		chip.TextSize = if count >= 6 then 14 else 16
		chip.ZIndex = 6
		chip.Parent = routingCodeChipsRow

		local chipStroke = Instance.new("UIStroke")
		chipStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		chipStroke.Color = toneCol
		chipStroke.Thickness = 1.6
		chipStroke.Transparency = 0.1
		chipStroke.Parent = chip

		local corner = Instance.new("UICorner")
		corner.CornerRadius = UDim.new(0, 4)
		corner.Parent = chip

		if useSep and i < #pattern then
			local dot = Instance.new("TextLabel")
			dot.Name = "Sep_" .. tostring(i)
			dot.LayoutOrder = i * 2
			dot.Size = UDim2.new(0, 12, 0, 28)
			dot.BackgroundTransparency = 1
			dot.Font = Enum.Font.ArimoBold
			dot.Text = "•"
			dot.TextColor3 = Config.Colors.BoneMuted
			dot.TextSize = 16
			dot.ZIndex = 6
			dot.Parent = routingCodeChipsRow
		end
	end
	routingCodePanel.Visible = (currentHudMode == "Gameplay")
end

function HudController.ClearRoutingCode(markDoorOpened: boolean?)
	if routingCodePanel then
		routingCodePanel.Visible = false
	end
	if markDoorOpened then
		act2StepState = "door"
		act2StepStation = ""
		if objectiveHintLabel then
			objectiveHintLabel.Text = computeObjectiveStepHint(2, false)
		end
	else
		act2StepState = "read"
		act2StepStation = ""
	end
end

local function ensureObjectiveHintAndControlsUi()
	if not hudGui then return end
	-- Respect Roblox CoreGui top bar on all devices
	hudGui.IgnoreGuiInset = false
	hudGui.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	hudGui.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None

	-- Retire legacy top-left RadioCaptionBar (replaced by bottom-center RZ_SubtitleGui)
	local oldCaption = hudGui:FindFirstChild("RadioCaptionBar")
	if oldCaption and oldCaption:IsA("GuiObject") then
		oldCaption.Visible = false
	end

	-- Expand ObjectivePanel slightly to host a clean one-line step hint
	local objPanel = hudGui:FindFirstChild("ObjectivePanel") :: Frame?
	if objPanel then
		objPanel.Size = UDim2.new(0.36, 0, 0, 126)
		local con = objPanel:FindFirstChild("ObjectiveConstraint") :: UISizeConstraint?
		if con then
			con.MinSize = Vector2.new(260, 118)
			con.MaxSize = Vector2.new(430, 138)
		end
		local objT = objPanel:FindFirstChild("ObjectiveText") :: TextLabel?
		if objT then
			objT.Position = UDim2.new(0, 0, 0, 26)
			objT.Size = UDim2.new(1, 0, 0, 32)
		end
		local existingHint = objPanel:FindFirstChild("StepHint") :: TextLabel?
		if existingHint then
			objectiveHintLabel = existingHint
		else
			local hLbl = Instance.new("TextLabel")
			hLbl.Name = "StepHint"
			hLbl.Position = UDim2.new(0, 0, 0, 58)
			hLbl.Size = UDim2.new(1, 0, 0, 32)
			hLbl.BackgroundTransparency = 1
			hLbl.Font = Enum.Font.Arimo
			hLbl.Text = "HINT: Follow [T] Tuner to Dampeners, match wave & [SPACE] lock."
			hLbl.TextColor3 = Config.Colors.WarnAmber
			hLbl.TextSize = 14
			hLbl.TextWrapped = true
			hLbl.TextXAlignment = Enum.TextXAlignment.Left
			hLbl.TextYAlignment = Enum.TextYAlignment.Top
			hLbl.ZIndex = 3
			hLbl.Parent = objPanel
			objectiveHintLabel = hLbl
		end
	end

	-- Act 2 cached Routing Code HUD strip right below LivesPanel (near ObjectivePanel)
	local existingStrip = hudGui:FindFirstChild("RoutingCodeStrip")
	if existingStrip then existingStrip:Destroy() end

	local strip = Instance.new("Frame")
	strip.Name = "RoutingCodeStrip"
	strip.AnchorPoint = Vector2.new(1, 0)
	strip.Position = UDim2.new(0.98, 0, 0.03, 196)
	strip.Size = UDim2.new(0, 344, 0, 62)
	strip.Visible = false
	strip.ZIndex = 5
	strip.Parent = hudGui
	UiTheme.ApplyPanel(strip, {
		accent = UiTheme.Palette.Teal,
		bg = UiTheme.Palette.BgPanel,
		transparency = 0.10,
		withScratches = true,
		strokeThickness = 1.5,
	})
	routingCodePanel = strip

	-- Act 1 Blind Echo tactical tip banner (top-left clear of ObjectivePanel on desktop & phone, dark textured)
	local oldTip = hudGui:FindFirstChild("BlindEchoTipBanner")
	if oldTip then oldTip:Destroy() end
	local tip = Instance.new("Frame")
	tip.Name = "BlindEchoTipBanner"
	tip.AnchorPoint = Vector2.new(0, 0)
	tip.Position = UDim2.new(0.015, 0, 0, 14)
	tip.Size = UDim2.new(0.46, 0, 0, 52)
	tip.Visible = false
	tip.Active = false
	tip.Interactable = false
	tip.ZIndex = 12
	tip.Parent = hudGui
	local tipConstraint = Instance.new("UISizeConstraint")
	tipConstraint.MinSize = Vector2.new(260, 44)
	tipConstraint.MaxSize = Vector2.new(500, 62)
	tipConstraint.Parent = tip
	UiTheme.ApplyPanel(tip, {
		accent = UiTheme.Palette.Amber,
		bg = UiTheme.Palette.BgDeep,
		transparency = 0.10,
		withScratches = true,
		withScanlines = true,
		strokeThickness = 1.6,
	})
	local tipAccent = Instance.new("Frame")
	tipAccent.Name = "AccentStripe"
	tipAccent.Size = UDim2.new(0, 4, 1, 0)
	tipAccent.BackgroundColor3 = UiTheme.Palette.AmberBright
	tipAccent.BorderSizePixel = 0
	tipAccent.ZIndex = 13
	tipAccent.Parent = tip
	local tipLbl = Instance.new("TextLabel")
	tipLbl.Name = "TipText"
	tipLbl.Position = UDim2.fromOffset(14, 4)
	tipLbl.Size = UDim2.new(1, -22, 1, -8)
	tipLbl.BackgroundTransparency = 1
	tipLbl.Font = UiTheme.Fonts.Header
	tipLbl.Text = "THE ECHO IS BLIND — it hunts by SOUND. Crouch [C] to move silently."
	tipLbl.TextColor3 = UiTheme.Palette.Bone
	tipLbl.TextSize = 18
	tipLbl.TextScaled = true
	tipLbl.TextWrapped = true
	tipLbl.TextXAlignment = Enum.TextXAlignment.Left
	tipLbl.ZIndex = 13
	tipLbl.Parent = tip
	local tipTextConstraint = Instance.new("UITextSizeConstraint")
	tipTextConstraint.MinTextSize = 12
	tipTextConstraint.MaxTextSize = 18
	tipTextConstraint.Parent = tipLbl
	blindTipBanner = tip

	local stripPad = Instance.new("UIPadding")
	stripPad.PaddingLeft = UDim.new(0, 12)
	stripPad.PaddingRight = UDim.new(0, 12)
	stripPad.PaddingTop = UDim.new(0, 6)
	stripPad.PaddingBottom = UDim.new(0, 6)
	stripPad.Parent = strip

	local stripHdr = Instance.new("TextLabel")
	stripHdr.Name = "CodeHeader"
	stripHdr.Size = UDim2.new(1, 0, 0, 18)
	stripHdr.BackgroundTransparency = 1
	stripHdr.Font = Enum.Font.Oswald
	stripHdr.Text = "ROUTING CODE:"
	stripHdr.TextColor3 = Config.Colors.CyanZero
	stripHdr.TextSize = 15
	stripHdr.TextXAlignment = Enum.TextXAlignment.Left
	stripHdr.ZIndex = 6
	stripHdr.Parent = strip
	routingCodeHeader = stripHdr

	local chipsRow = Instance.new("Frame")
	chipsRow.Name = "ChipsRow"
	chipsRow.Position = UDim2.fromOffset(0, 21)
	chipsRow.Size = UDim2.new(1, 0, 0, 30)
	chipsRow.BackgroundTransparency = 1
	chipsRow.ZIndex = 6
	chipsRow.Parent = strip
	routingCodeChipsRow = chipsRow

	local chipsLayout = Instance.new("UIListLayout")
	chipsLayout.FillDirection = Enum.FillDirection.Horizontal
	chipsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	chipsLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	chipsLayout.Padding = UDim.new(0, 4)
	chipsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	chipsLayout.Parent = chipsRow

	-- Add [ALT] FREE CURSOR row to bottom-right ControlHintsPanel
	local hintsPanel = hudGui:FindFirstChild("ControlHintsPanel") :: Frame?
	if hintsPanel then
		hintsPanel.Size = UDim2.new(0, 218, 0, 166)
		if not hintsPanel:FindFirstChild("Hint_FreeCursor") then
			local row = Instance.new("Frame")
			row.Name = "Hint_FreeCursor"
			row.Size = UDim2.new(1, 0, 0, 20)
			row.BackgroundTransparency = 1
			row.ZIndex = 13
			row.Parent = hintsPanel

			local ic = Instance.new("ImageLabel")
			ic.Name = "Icon"
			ic.AnchorPoint = Vector2.new(0, 0.5)
			ic.Position = UDim2.new(0, 0, 0.5, 0)
			ic.Size = UDim2.fromOffset(16, 16)
			ic.BackgroundTransparency = 1
			ic.Image = Config.Icons.Settings
			ic.ImageColor3 = Config.Colors.CyanZero
			ic.ScaleType = Enum.ScaleType.Fit
			ic.ZIndex = 14
			ic.Parent = row

			local txt = Instance.new("TextLabel")
			txt.Name = "TextLabel"
			txt.Position = UDim2.new(0, 24, 0, 0)
			txt.Size = UDim2.new(1, -24, 1, 0)
			txt.BackgroundTransparency = 1
			txt.Font = Enum.Font.SpecialElite
			txt.Text = "[ALT] FREE CURSOR"
			txt.TextColor3 = Config.Colors.CyanZero
			txt.TextSize = 14
			txt.TextXAlignment = Enum.TextXAlignment.Left
			txt.ZIndex = 14
			txt.Parent = row
		end
	end
end

local function getOverviewTagStyle(mode: string, difficulty: string): (string, Color3, Color3, Color3)
	-- Returns (label, bgColor, borderColor, textColor)
	if mode == "Solo" then
		return "SOLO", Color3.fromRGB(16, 62, 74), UiTheme.Palette.TealBright, Color3.fromRGB(145, 238, 250)
	elseif mode == "Private" then
		if difficulty == "Hardcore" then
			return "PRIV · HC", Color3.fromRGB(92, 26, 24), Color3.fromRGB(238, 86, 68), Color3.fromRGB(255, 198, 130)
		end
		return "PRIVATE", Color3.fromRGB(78, 48, 16), UiTheme.Palette.AmberBright, Color3.fromRGB(255, 214, 128)
	elseif difficulty == "Hardcore" then
		return "HARDCORE", Color3.fromRGB(94, 18, 22), Color3.fromRGB(240, 68, 62), Color3.fromRGB(255, 186, 182)
	else
		return "STANDARD", Color3.fromRGB(22, 34, 42), Color3.fromRGB(96, 148, 162), Color3.fromRGB(205, 224, 230)
	end
end

local function formatOverviewStatus(state: string, countdown: number): (string, Color3)
	if state == "Filling" then
		local txt = if countdown > 0 then string.format("DESCENT IN %ds", countdown) else "BOARDING"
		local col = if countdown > 0 and countdown <= 5 then Config.Colors.WarnAmber else Config.Colors.CyanZero
		return txt, col
	elseif state == "Launching" then
		return "SEALING", Config.Colors.WarnAmber
	elseif state == "Teleporting" then
		return "DESCENDING", Config.Colors.DangerRed
	else
		return "AWAITING CREW", Config.Colors.BoneMuted
	end
end

local function buildDescentLiftsPanel()
	if not lobbyGui then return end

	local anchor = Vector2.new(0, 0)
	local pos = UDim2.new(0, 18, 0, 18)

	local oldSlots = lobbyGui:FindFirstChild("SlotsPanel")
	if oldSlots then
		if oldSlots:IsA("GuiObject") then
			anchor = oldSlots.AnchorPoint
			pos = oldSlots.Position
		end
		oldSlots:Destroy()
	end

	local existing = lobbyGui:FindFirstChild("DescentLiftsPanel")
	if existing then existing:Destroy() end
	table.clear(descentLiftRows)

	local panel = Instance.new("Frame")
	panel.Name = "DescentLiftsPanel"
	panel.AnchorPoint = anchor
	panel.Position = pos
	panel.Size = UDim2.new(0, 396, 0, 238)
	panel.ClipsDescendants = true
	panel.Active = false
	panel.Interactable = false
	panel.Visible = (workspace:GetAttribute("RZ_ServerRole") ~= "Match") and (localPlayer:GetAttribute("InMatch") ~= true)
	panel.ZIndex = 4
	panel.Parent = lobbyGui
	UiTheme.ApplyPanel(panel, {
		accent = UiTheme.Palette.Teal,
		bg = UiTheme.Palette.BgDeep,
		transparency = 0.08,
		withGrunge = true,
		withScratches = true,
		withScanlines = true,
		strokeThickness = 1.6,
		strokeTransparency = 0.22,
	})
	descentLiftsPanel = panel

	local topAccent = Instance.new("Frame")
	topAccent.Name = "TopAccent"
	topAccent.Size = UDim2.new(1, 0, 0, 3)
	topAccent.BackgroundColor3 = Config.Colors.CyanZero
	topAccent.BorderSizePixel = 0
	topAccent.ZIndex = 6
	topAccent.Parent = panel

	local content = Instance.new("Frame")
	content.Name = "Content"
	content.Size = UDim2.fromScale(1, 1)
	content.BackgroundTransparency = 1
	content.ZIndex = 5
	content.Parent = panel

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 12)
	pad.PaddingRight = UDim.new(0, 12)
	pad.PaddingTop = UDim.new(0, 9)
	pad.PaddingBottom = UDim.new(0, 8)
	pad.Parent = content

	local headerRow = Instance.new("Frame")
	headerRow.Name = "HeaderRow"
	headerRow.Size = UDim2.new(1, 0, 0, 24)
	headerRow.BackgroundTransparency = 1
	headerRow.ZIndex = 6
	headerRow.Parent = content

	local headerTitle = Instance.new("TextLabel")
	headerTitle.Name = "Title"
	headerTitle.Size = UDim2.new(0.65, 0, 1, 0)
	headerTitle.BackgroundTransparency = 1
	headerTitle.Font = UiTheme.Fonts.Header
	headerTitle.Text = "DESCENT LIFTS"
	headerTitle.TextColor3 = Config.Colors.BoneWhite
	headerTitle.TextSize = 20
	headerTitle.TextXAlignment = Enum.TextXAlignment.Left
	headerTitle.TextYAlignment = Enum.TextYAlignment.Center
	headerTitle.ZIndex = 6
	headerTitle.Parent = headerRow

	local headerMeta = Instance.new("TextLabel")
	headerMeta.Name = "Meta"
	headerMeta.AnchorPoint = Vector2.new(1, 0.5)
	headerMeta.Position = UDim2.new(1, 0, 0.5, 0)
	headerMeta.Size = UDim2.new(0.35, 0, 1, 0)
	headerMeta.BackgroundTransparency = 1
	headerMeta.Font = UiTheme.Fonts.Mono
	headerMeta.Text = "QUEUE HALL"
	headerMeta.TextColor3 = Config.Colors.CyanZero
	headerMeta.TextSize = 12
	headerMeta.TextXAlignment = Enum.TextXAlignment.Right
	headerMeta.TextYAlignment = Enum.TextYAlignment.Center
	headerMeta.ZIndex = 6
	headerMeta.Parent = headerRow

	local divider = Instance.new("Frame")
	divider.Name = "Divider"
	divider.Position = UDim2.fromOffset(0, 28)
	divider.Size = UDim2.new(1, 0, 0, 1)
	divider.BackgroundColor3 = UiTheme.Palette.Teal
	divider.BackgroundTransparency = 0.45
	divider.BorderSizePixel = 0
	divider.ZIndex = 6
	divider.Parent = content

	local rowsContainer = Instance.new("Frame")
	rowsContainer.Name = "LiftRows"
	rowsContainer.Position = UDim2.fromOffset(0, 34)
	rowsContainer.Size = UDim2.new(1, 0, 1, -34)
	rowsContainer.BackgroundTransparency = 1
	rowsContainer.ZIndex = 6
	rowsContainer.Parent = content

	local rowsLayout = Instance.new("UIListLayout")
	rowsLayout.FillDirection = Enum.FillDirection.Vertical
	rowsLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	rowsLayout.Padding = UDim.new(0, 3)
	rowsLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rowsLayout.Parent = rowsContainer

	for idx = 1, 6 do
		local row = Instance.new("Frame")
		row.Name = "LiftRow_" .. tostring(idx)
		row.LayoutOrder = idx
		row.Size = UDim2.new(1, 0, 0, 28)
		row.BackgroundColor3 = UiTheme.Palette.BgPanel
		row.BackgroundTransparency = 0.28
		row.BorderSizePixel = 0
		row.ZIndex = 6
		row.Parent = rowsContainer

		local rCorner = Instance.new("UICorner")
		rCorner.CornerRadius = UDim.new(0, 3)
		rCorner.Parent = row

		local rStroke = Instance.new("UIStroke")
		rStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		rStroke.Color = UiTheme.Palette.BorderMuted
		rStroke.Thickness = 1
		rStroke.Transparency = 0.65
		rStroke.Parent = row

		local bar = Instance.new("Frame")
		bar.Name = "StateBar"
		bar.Position = UDim2.fromOffset(0, 0)
		bar.Size = UDim2.new(0, 4, 1, 0)
		bar.BackgroundColor3 = UiTheme.Palette.Teal
		bar.BorderSizePixel = 0
		bar.ZIndex = 7
		bar.Parent = row

		local nameLbl = Instance.new("TextLabel")
		nameLbl.Name = "LiftName"
		nameLbl.Position = UDim2.fromOffset(10, 0)
		nameLbl.Size = UDim2.new(0, 62, 1, 0)
		nameLbl.BackgroundTransparency = 1
		nameLbl.Font = UiTheme.Fonts.Header
		nameLbl.Text = string.format("LIFT %02d", idx)
		nameLbl.TextColor3 = Config.Colors.BoneWhite
		nameLbl.TextSize = 16
		nameLbl.TextXAlignment = Enum.TextXAlignment.Left
		nameLbl.TextYAlignment = Enum.TextYAlignment.Center
		nameLbl.ZIndex = 7
		nameLbl.Parent = row

		local tagBg = Instance.new("Frame")
		tagBg.Name = "ModeTag"
		tagBg.AnchorPoint = Vector2.new(0, 0.5)
		tagBg.Position = UDim2.new(0, 74, 0.5, 0)
		tagBg.Size = UDim2.new(0, 76, 0, 20)
		tagBg.BackgroundColor3 = Color3.fromRGB(22, 34, 42)
		tagBg.BorderSizePixel = 0
		tagBg.ZIndex = 7
		tagBg.Parent = row

		local tagCorner = Instance.new("UICorner")
		tagCorner.CornerRadius = UDim.new(0, 3)
		tagCorner.Parent = tagBg

		local tagStroke = Instance.new("UIStroke")
		tagStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		tagStroke.Color = Color3.fromRGB(96, 148, 162)
		tagStroke.Thickness = 1.1
		tagStroke.Transparency = 0.25
		tagStroke.Parent = tagBg

		local tagLbl = Instance.new("TextLabel")
		tagLbl.Name = "TagText"
		tagLbl.Size = UDim2.fromScale(1, 1)
		tagLbl.BackgroundTransparency = 1
		tagLbl.Font = UiTheme.Fonts.Header
		tagLbl.Text = "STANDARD"
		tagLbl.TextColor3 = Color3.fromRGB(205, 224, 230)
		tagLbl.TextSize = 13
		tagLbl.TextXAlignment = Enum.TextXAlignment.Center
		tagLbl.TextYAlignment = Enum.TextYAlignment.Center
		tagLbl.ZIndex = 8
		tagLbl.Parent = tagBg

		local countLbl = Instance.new("TextLabel")
		countLbl.Name = "Count"
		countLbl.Position = UDim2.fromOffset(156, 0)
		countLbl.Size = UDim2.new(0, 38, 1, 0)
		countLbl.BackgroundTransparency = 1
		countLbl.Font = UiTheme.Fonts.BodyBold
		countLbl.Text = "0/6"
		countLbl.TextColor3 = Config.Colors.BoneMuted
		countLbl.TextSize = 14
		countLbl.TextXAlignment = Enum.TextXAlignment.Center
		countLbl.TextYAlignment = Enum.TextYAlignment.Center
		countLbl.ZIndex = 7
		countLbl.Parent = row

		local statusLbl = Instance.new("TextLabel")
		statusLbl.Name = "Status"
		statusLbl.Position = UDim2.fromOffset(198, 0)
		statusLbl.Size = UDim2.new(1, -206, 1, 0)
		statusLbl.BackgroundTransparency = 1
		statusLbl.Font = UiTheme.Fonts.BodyBold
		statusLbl.Text = "AWAITING CREW"
		statusLbl.TextColor3 = Config.Colors.BoneMuted
		statusLbl.TextSize = 13
		statusLbl.TextTruncate = Enum.TextTruncate.AtEnd
		statusLbl.TextXAlignment = Enum.TextXAlignment.Right
		statusLbl.TextYAlignment = Enum.TextYAlignment.Center
		statusLbl.ZIndex = 7
		statusLbl.Parent = row

		descentLiftRows[idx] = {
			row = row,
			stroke = rStroke,
			bar = bar,
			nameLbl = nameLbl,
			tagBg = tagBg,
			tagStroke = tagStroke,
			tagLbl = tagLbl,
			countLbl = countLbl,
			statusLbl = statusLbl,
		}
	end

	-- Seed sensible defaults matching planned lift layout until QueueController pushes live attributes
	local defaults: { LiftOverviewEntry } = {
		{ roomIndex = 1, displayName = "LIFT 01", mode = "Solo", difficulty = "Standard", count = 0, maxPlayers = 1, state = "Idle", countdown = 0 },
		{ roomIndex = 2, displayName = "LIFT 02", mode = "Public", difficulty = "Standard", count = 0, maxPlayers = 6, state = "Idle", countdown = 0 },
		{ roomIndex = 3, displayName = "LIFT 03", mode = "Public", difficulty = "Standard", count = 0, maxPlayers = 6, state = "Idle", countdown = 0 },
		{ roomIndex = 4, displayName = "LIFT 04", mode = "Public", difficulty = "Hardcore", count = 0, maxPlayers = 6, state = "Idle", countdown = 0 },
		{ roomIndex = 5, displayName = "LIFT 05", mode = "Public", difficulty = "Hardcore", count = 0, maxPlayers = 6, state = "Idle", countdown = 0 },
		{ roomIndex = 6, displayName = "LIFT 06", mode = "Private", difficulty = "Standard", count = 0, maxPlayers = 6, state = "Idle", countdown = 0 },
	}
	HudController.UpdateDescentLifts(defaults, 0)
end

function HudController.UpdateDescentLifts(lifts: { LiftOverviewEntry }, localRoomIndex: number)
	if descentLiftsPanel then
		local isMatchServer = workspace:GetAttribute("RZ_ServerRole") == "Match"
		descentLiftsPanel.Visible = (not isMatchServer) and (localPlayer:GetAttribute("InMatch") ~= true)
	end

	for _, info in ipairs(lifts) do
		local ref = descentLiftRows[info.roomIndex]
		if not ref then continue end

		local isLocal = (localRoomIndex > 0 and info.roomIndex == localRoomIndex)
		local tagText, tagBgCol, tagBorderCol, tagTextCol = getOverviewTagStyle(info.mode, info.difficulty)
		local statusText, statusColor = formatOverviewStatus(info.state, info.countdown)

		local stateAccent = if info.state == "Teleporting"
			then Config.Colors.DangerRed
			elseif info.state == "Launching" then Config.Colors.WarnAmber
			elseif info.state == "Filling" then statusColor
			else tagBorderCol

		ref.nameLbl.Text = string.upper(info.displayName)
		ref.tagLbl.Text = tagText
		ref.tagBg.BackgroundColor3 = tagBgCol
		ref.tagStroke.Color = tagBorderCol
		ref.tagLbl.TextColor3 = tagTextCol

		ref.countLbl.Text = string.format("%d/%d", info.count, info.maxPlayers)
		ref.countLbl.TextColor3 = if isLocal or info.count > 0 then Config.Colors.BoneWhite else Config.Colors.BoneMuted

		ref.statusLbl.Text = statusText
		ref.statusLbl.TextColor3 = if isLocal and info.state == "Idle" then Config.Colors.CyanZero else statusColor

		ref.bar.BackgroundColor3 = if isLocal then Config.Colors.CyanZero else stateAccent

		if isLocal then
			ref.row.BackgroundColor3 = UiTheme.DarkTint(stateAccent, 0.36)
			ref.row.BackgroundTransparency = 0.06
			ref.stroke.Color = stateAccent
			ref.stroke.Thickness = 1.8
			ref.stroke.Transparency = 0.08
			ref.nameLbl.TextColor3 = Color3.fromRGB(255, 252, 245)
		else
			ref.row.BackgroundColor3 = UiTheme.Palette.BgPanel
			ref.row.BackgroundTransparency = 0.28
			ref.stroke.Color = UiTheme.Palette.BorderMuted
			ref.stroke.Thickness = 1
			ref.stroke.Transparency = 0.65
			ref.nameLbl.TextColor3 = Config.Colors.BoneWhite
		end
	end
end

function HudController.UpdateLobbyBottomHint(hintText: string, accentColor: Color3?)
	if lobbyGearHintLabel then
		lobbyGearHintLabel.Text = hintText
		lobbyGearHintLabel.TextColor3 = accentColor or Config.Colors.BoneMuted
	end
end

function HudController.Init()
	local playerGui = localPlayer:WaitForChild("PlayerGui")
	lobbyGui = playerGui:WaitForChild("LobbyGui", 10) :: ScreenGui?
	hudGui = playerGui:WaitForChild("GameplayHudGui", 10) :: ScreenGui?
	endGui = playerGui:WaitForChild("EndScreenGui", 10) :: ScreenGui?
	fxGui = playerGui:WaitForChild("OverlayFxGui", 10) :: ScreenGui?

	if lobbyGui then
		local actions = lobbyGui:FindFirstChild("LobbyActions")
		local readyBtn = if actions then actions:FindFirstChild("Btn_Ready") :: TextButton? else nil
		if readyBtn then
			readyBtn.Visible = false
			if LobbyReadyRemote then
				readyBtn.Activated:Connect(function()
					AudioController.PlayUiClick(1.0)
					LobbyReadyRemote:FireServer()
				end)
			end
		end
		local gearHint = if actions then actions:FindFirstChild("GearHint") :: TextLabel? else nil
		if gearHint then
			lobbyGearHintLabel = gearHint
			gearHint.Text = "Walk into a LIFT to queue  |  [F] Flashlight, [Shift] Sprint, [C] Crouch, [E] Lockers"
		end
		buildDescentLiftsPanel()
		local backMenuBtn = lobbyGui:FindFirstChild("Btn_BackMenu", true) :: TextButton?
		if backMenuBtn then
			backMenuBtn.Activated:Connect(function()
				AudioController.PlayUiClick(0.9)
				MenuActionRemote:FireServer("ReturnToMenu")
				if onReturnMenuCb then onReturnMenuCb() end
			end)
		end
		local lobbyShopBtn = lobbyGui:FindFirstChild("Btn_LobbyShop", true) :: TextButton?
		if lobbyShopBtn then
			lobbyShopBtn.Activated:Connect(function()
				AudioController.PlayUiClick(1.0)
				if onOpenStoreTabCb then onOpenStoreTabCb("STORE") end
			end)
		end
		local lobbyLoadoutBtn = lobbyGui:FindFirstChild("Btn_LobbyLoadout", true) :: TextButton?
		if lobbyLoadoutBtn then
			lobbyLoadoutBtn.Activated:Connect(function()
				AudioController.PlayUiClick(1.0)
				if onOpenStoreTabCb then onOpenStoreTabCb("LOADOUT") end
			end)
		end
		local lobbyPhantomBtn = lobbyGui:FindFirstChild("Btn_LobbyPhantom", true) :: TextButton?
		if lobbyPhantomBtn then
			lobbyPhantomBtn.Activated:Connect(function()
				AudioController.PlayUiClick(1.0)
				if onOpenStoreTabCb then onOpenStoreTabCb("PHANTOM") end
			end)
		end
	end

	if hudGui then
		local exitBtn = hudGui:FindFirstChild("Btn_ExitHide") :: TextButton?
		if exitBtn then
			exitBtn.Activated:Connect(function()
				AudioController.PlayUiClick(1.05)
				HideRequestRemote:FireServer("Exit")
			end)
		end

		local specPanel = hudGui:FindFirstChild("SpectatorPanel")
		if specPanel then
			local prevBtn = specPanel:FindFirstChild("Btn_Prev") :: TextButton?
			local nextBtn = specPanel:FindFirstChild("Btn_Next") :: TextButton?
			if prevBtn then
				prevBtn.Activated:Connect(function()
					AudioController.PlayUiClick(0.95)
					applySpectatorTarget(-1)
				end)
			end
			if nextBtn then
				nextBtn.Activated:Connect(function()
					AudioController.PlayUiClick(1.05)
					applySpectatorTarget(1)
				end)
			end
			local hauntBtn = specPanel:FindFirstChild("Btn_Haunt") :: TextButton?
			if hauntBtn then
				hauntBtn.Activated:Connect(function()
					AudioController.PlayUiClick(1.0)
					if onOpenStoreTabCb then onOpenStoreTabCb("PHANTOM") end
				end)
			end
		end

		local bl = hudGui:FindFirstChild("BottomLeftHud")
		local hb = if bl then bl:FindFirstChild("Hotbar") else nil
		if hb then
			local fSlot = hb:FindFirstChild("Slot_Flashlight") :: TextButton?
			if fSlot then
				fSlot.Activated:Connect(function()
					if onFlashlightTapCb then onFlashlightTapCb() end
				end)
			end
			local tSlot = hb:FindFirstChild("Slot_Tuner") :: TextButton?
			if tSlot then
				tSlot.Activated:Connect(function()
					if onTunerTapCb then onTunerTapCb() end
				end)
			end
			local lSlot = hb:FindFirstChild("Slot_Lure") :: TextButton?
			if lSlot then
				lSlot.Activated:Connect(function()
					if onLureTapCb then onLureTapCb() end
				end)
			end
		end
	end

	if endGui then
		local card = endGui:FindFirstChild("EndCard")
		local retBtn = if card then card:FindFirstChild("Btn_ReturnLobby") :: TextButton? else nil
		if retBtn then
			retBtn.Activated:Connect(function()
				AudioController.PlayUiClick(1.0)
				MenuActionRemote:FireServer("ReturnToLobby")
				HudController.SetMode("Lobby")
			end)
		end
	end

	-- Keyboard / Gamepad Left/Right spectator cycling
	UserInputService.InputBegan:Connect(function(input, gp)
		if gp then return end
		if true then return end -- legacy cycling retired (SpectateController handles Q/E, arrows, L1/R1)
		if input.KeyCode == Enum.KeyCode.Left or input.KeyCode == Enum.KeyCode.A or input.KeyCode == Enum.KeyCode.Q or input.KeyCode == Enum.KeyCode.ButtonL1 then
			AudioController.PlayUiClick(0.95)
			applySpectatorTarget(-1)
		elseif input.KeyCode == Enum.KeyCode.Right or input.KeyCode == Enum.KeyCode.D or input.KeyCode == Enum.KeyCode.E or input.KeyCode == Enum.KeyCode.ButtonR1 then
			AudioController.PlayUiClick(1.05)
			applySpectatorTarget(1)
		end
	end)

	localPlayer:GetAttributeChangedSignal("Hidden"):Connect(updateHideAndSpectatorUI)
	localPlayer:GetAttributeChangedSignal("Spectating"):Connect(updateHideAndSpectatorUI)

	local function refreshPhantomBadges()
		local tok = tonumber(localPlayer:GetAttribute("PhantomTokens")) or 0
		if lobbyGui then
			local b = lobbyGui:FindFirstChild("Btn_LobbyPhantom", true)
			local lbl = if b then b:FindFirstChild("Label") :: TextLabel? else nil
			if lbl then
				lbl.Text = string.format("HAUNT (%d)", tok)
			end
		end
		if hudGui then
			local sp = hudGui:FindFirstChild("SpectatorPanel")
			local hb = if sp then sp:FindFirstChild("Btn_Haunt") else nil
			local lbl = if hb then hb:FindFirstChild("Label") :: TextLabel? else nil
			if lbl then
				lbl.Text = string.format("HAUNT (%d)", tok)
			end
		end
	end
	localPlayer:GetAttributeChangedSignal("PhantomTokens"):Connect(refreshPhantomBadges)
	localPlayer:GetAttributeChangedSignal("LureStock"):Connect(refreshLureStockUi)
	localPlayer:GetAttributeChangedSignal("Lives"):Connect(syncHeartsToAttributes)
	localPlayer:GetAttributeChangedSignal("MaxLives"):Connect(syncHeartsToAttributes)
	localPlayer:GetAttributeChangedSignal("Invulnerable"):Connect(refreshLivesPanelStyle)
	localPlayer:GetAttributeChangedSignal("InMatch"):Connect(function()
		if descentLiftsPanel then
			descentLiftsPanel.Visible = (workspace:GetAttribute("RZ_ServerRole") ~= "Match")
				and (localPlayer:GetAttribute("InMatch") ~= true)
		end
	end)
	workspace:GetAttributeChangedSignal("RZ_ServerRole"):Connect(function()
		local isMatchServer = workspace:GetAttribute("RZ_ServerRole") == "Match"
		if isMatchServer and lobbyGui then
			lobbyGui.Enabled = false
		end
		if descentLiftsPanel then
			descentLiftsPanel.Visible = (not isMatchServer) and (localPlayer:GetAttribute("InMatch") ~= true)
		end
	end)
	Shared:GetAttributeChangedSignal("Difficulty"):Connect(syncHeartsToAttributes)
	Shared:GetAttributeChangedSignal("MatchState"):Connect(refreshLivesPanelStyle)
	ensureSubtitleUi()
	ensureObjectiveHintAndControlsUi()
	ensureLivesUi()
	syncHeartsToAttributes()
	refreshPhantomBadges()
	refreshLureStockUi()

	local llRemote = LifeLostRemote or Remotes:FindFirstChild("LifeLost")
	if llRemote and llRemote:IsA("RemoteEvent") then
		llRemote.OnClientEvent:Connect(handleLifeLostEvent)
	end

	if LobbyStateRemote then
		LobbyStateRemote.OnClientEvent:Connect(function(payload: any)
		if typeof(payload) ~= "table" then return end
		if onLobbyPayloadCb then
			onLobbyPayloadCb(tostring(payload.squadCode or "RZ-0000"), payload.isPublic == true, tostring(payload.difficulty or "Standard"))
		end

		if not lobbyGui then return end

		local actions = lobbyGui:FindFirstChild("LobbyActions")
		local readyBtn = if actions then actions:FindFirstChild("Btn_Ready") :: TextButton? else nil
		if readyBtn then
			readyBtn.Visible = false
		end

		local cdBanner = lobbyGui:FindFirstChild("CountdownBanner") :: Frame?
		local cdTxt = if cdBanner then cdBanner:FindFirstChild("CountdownText") :: TextLabel? else nil
		if cdBanner and cdTxt then
			local cd = tonumber(payload.countdown) or 0
			if payload.state == "Countdown" and cd > 0 then
				cdBanner.Visible = true
				cdTxt.Text = string.format("DESCENT IN %d", cd)
				if cd <= 3 and cd ~= lastCountdownBeep then
					lastCountdownBeep = cd
					AudioController.PlayCountdownBeep(cd)
				end
			else
				cdBanner.Visible = false
				lastCountdownBeep = -1
			end
		end
	end)
	end

	ObjectiveStateRemote.OnClientEvent:Connect(function(payload: any)
		if typeof(payload) ~= "table" then return end
		local actNum = tonumber(payload.act) or 1
		if actNum ~= lastShownAct and actNum >= 1 then
			lastShownAct = actNum
			if actNum == 2 then
				act2StepState = "read"
				act2StepStation = ""
			else
				HudController.ClearRoutingCode(false)
			end
			HudController.ShowActCard(tostring(payload.title or ""), tostring(payload.subtitle or ""), 3.6)
			if actNum == 1 then
				blindTipToken += 1
				local bTok = blindTipToken
				if blindTipBanner then
					blindTipBanner.Visible = (currentHudMode == "Gameplay")
					task.delay(11.0, function()
						if blindTipToken == bTok and blindTipBanner then
							blindTipBanner.Visible = false
						end
					end)
				end
				task.delay(0.8, function()
					if blindTipToken == bTok then
						HudController.ShowRadioCaption(
							"[TACTICAL] THE ECHO IS BLIND — it hunts by SOUND. Crouch [C] to move silently.",
							7.5,
							true
						)
						task.delay(2.6, function()
							if blindTipToken == bTok then
								AudioController.PlayKey("NarratorEchoBlindTip", 1.0, 0.95)
							end
						end)
					end
				end)
			elseif blindTipBanner then
				blindTipBanner.Visible = false
			end
			local narratorKey = "NarratorAct" .. tostring(actNum)
			AudioController.PlayKey(narratorKey, 1.0, 0.92)
			if actNum == 2 then
				AudioController.PlayOneShot("BassRumble", 0.8, 0.8)
			elseif actNum == 3 then
				AudioController.PlayKey("SoundproofDoorUnlock", 0.95, 0.82)
			end
		end

		if payload.radioMessage and payload.radioMessage ~= "" then
			HudController.ShowRadioCaption(tostring(payload.radioMessage), 6.5)
		end

		if not hudGui then return end
		local objPanel = hudGui:FindFirstChild("ObjectivePanel")
		if objPanel then
			local actH = objPanel:FindFirstChild("ActHeader") :: TextLabel?
			local objT = objPanel:FindFirstChild("ObjectiveText") :: TextLabel?
			local meta = objPanel:FindFirstChild("MetaRow") :: TextLabel?
			if actH then
				actH.Text = tostring(payload.title or "")
				actH.TextColor3 = if actNum == 3 then Config.Colors.DangerRed else Config.Colors.CyanZero
			end
			if objT then
				objT.Text = tostring(payload.objectiveText or "")
			end
			if objectiveHintLabel then
				objectiveHintLabel.Text = computeObjectiveStepHint(actNum, payload.exitUnlocked == true, payload)
			end
			if actNum == 3 then
				if payload.exitUnlocked == true or payload.corePurgeReady == true then
					if routingCodePanel then routingCodePanel.Visible = false end
				elseif typeof(payload.phaseOrderKnown) == "table" then
					updateAct3SequenceStrip(payload.phaseOrderKnown :: { string })
				end
			end
			if meta then
				local logsStr = string.format("TAPES: %d/%d", tonumber(payload.logsFound) or 0, tonumber(payload.logsTotal) or 3)
				if actNum == 3 and tonumber(payload.escapeTimer) and payload.escapeTimer > 0 then
					local mins = math.floor(payload.escapeTimer / 60)
					local secs = payload.escapeTimer % 60
					meta.Text = string.format("EVAC LOCK: %02d:%02d  |  %s", mins, secs, logsStr)
					meta.TextColor3 = Config.Colors.DangerRed
				else
					meta.Text = logsStr
					meta.TextColor3 = Config.Colors.BoneMuted
				end
			end
		end
	end)

	AudioLogCollectedRemote.OnClientEvent:Connect(function(payload: any)
		if typeof(payload) ~= "table" then return end
		HudController.ShowTypewriterCaption(tostring(payload.title or "TAPE"), tostring(payload.transcript or ""), 9.5)
	end)

	ChaseCueRemote.OnClientEvent:Connect(function(payload: any)
		if typeof(payload) ~= "table" then return end
		local intensity = tonumber(payload.intensity) or 0
		local distort = tonumber(payload.resonatorDistortion) or 0
		local dist = tonumber(payload.distance) or 999
		local mimicDist = tonumber(payload.mimicDistance) or 999

		AudioController.UpdateChaseAudio(intensity, distort, dist)
		JumpscareController.PulseResonatorLights(distort)
		if onDistortionCb then
			onDistortionCb(distort, intensity, dist, mimicDist)
		end

		if typeof(payload.mimicPos) == "Vector3" then
			JumpscareController.SpawnMimic(payload.mimicPos, function()
				HudController.ShowRadioCaption("[SIGNAL] Phantom silhouette dissolved in your flashlight beam.", 3.5)
			end)
			HudController.ShowRadioCaption("[AUDIO ANOMALY] Distant voice echoing from the corridor...", 4.0)
		end
	end)

	JumpscareRemote.OnClientEvent:Connect(function(payload: any)
		JumpscareController.PlayScare(payload)
	end)

	MatchEndRemote.OnClientEvent:Connect(function(payload: any)
		if typeof(payload) ~= "table" then return end
		HudController.SetMode("Ending")
		if not endGui then return end
		local card = endGui:FindFirstChild("EndCard")
		if not card then return end

		local tLbl = card:FindFirstChild("EndTitle") :: TextLabel?
		local sLbl = card:FindFirstChild("EndSummary") :: TextLabel?
		local stLbl = card:FindFirstChild("EndStats") :: TextLabel?
		if tLbl then
			tLbl.Text = tostring(payload.endingTitle or "ROUND COMPLETE")
			tLbl.TextColor3 = if payload.result == "Defeat" then Config.Colors.DangerRed else Config.Colors.CyanZero
		end
		if sLbl then
			sLbl.Text = tostring(payload.endingSummary or "")
		end
		if stLbl then
			local survList = if typeof(payload.survivors) == "table" and #payload.survivors > 0
				then table.concat(payload.survivors, ", ")
				else "None"
			local mins = math.floor((tonumber(payload.durationSec) or 0) / 60)
			local secs = (tonumber(payload.durationSec) or 0) % 60
			stLbl.Text = string.format(
				"SURVIVORS (%d/%d): %s\nFIELD TAPES RECOVERED: %d/%d\nELAPSED TIME: %02d:%02d",
				if typeof(payload.survivors) == "table" then #payload.survivors else 0,
				tonumber(payload.totalPlayers) or 1,
				survList,
				tonumber(payload.logsFound) or 0,
				tonumber(payload.logsTotal) or 3,
				mins,
				secs
			)
		end

		local retBtn = card:FindFirstChild("Btn_ReturnLobby") :: GuiObject?
		if retBtn then
			if string.find(UserInputService:GetLastInputType().Name, "Gamepad") then
				pcall(function() GuiService.SelectedObject = retBtn end)
			end
		end
	end)
end

return HudController
