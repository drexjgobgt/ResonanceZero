--!strict
-- StarterPlayerScripts.RZ_Client.LiftSceneController
-- Drives the playable 28-30s Opening Lift Scene visuals, SurfaceGuis (FloorIndicator & WallMonitor),
-- RZ_LiftFX emergency lights & speaker audio, blackout veil, Noise Meter teaser,
-- and distant corridor yellow light flicker. Zero camera shake by default (opt-in only).

local GuiService = game:GetService("GuiService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local LiftSequenceRemote = Remotes:WaitForChild("LiftSequence", 10) :: RemoteEvent?

local AudioController = require(script.Parent:WaitForChild("AudioController"))

local LiftSceneController = {}

local localPlayer = Players.LocalPlayer
local reduceFlashing = false
local cameraShakeEnabled = false
local seqToken = 0
local joltShakeConn: RBXScriptConnection? = nil
local monitorAnimConn: RBXScriptConnection? = nil
local flickerConn: RBXScriptConnection? = nil
local activeRadioSound: Sound? = nil

local onSubtitleCb: ((string, number) -> ())? = nil
local onNoiseTeaserCb: ((number) -> ())? = nil

function LiftSceneController.SetReduceFlashing(val: boolean)
	reduceFlashing = val
end

function LiftSceneController.SetCameraShake(val: boolean)
	cameraShakeEnabled = val
end

function LiftSceneController.SetCallbacks(subtitleCb: (string, number) -> (), noiseTeaserCb: (number) -> ())
	onSubtitleCb = subtitleCb
	onNoiseTeaserCb = noiseTeaserCb
end

local function isReduced(): boolean
	return reduceFlashing or GuiService.ReducedMotionEnabled
end

local function getLobbyCab(): Model?
	local lobby = workspace:FindFirstChild("Lobby")
	local cab = if lobby then lobby:FindFirstChild("RZ_PH_ElevatorCab") else nil
	return if (cab and cab:IsA("Model")) then cab else nil
end

local function getMapCab(): Model?
	local map = workspace:FindFirstChild("Map")
	local arch = if map then map:FindFirstChild("Architecture") else nil
	local arrival = if arch then arch:FindFirstChild("LiftArrival") else nil
	local cab = if arrival then arrival:FindFirstChild("RZ_PH_MapElevatorCab") else nil
	return if (cab and cab:IsA("Model")) then cab else nil
end

local function getLiftFxFolder(cab: Model?): Folder?
	if not cab then return nil end
	local fx = cab:FindFirstChild("RZ_LiftFX")
	return if (fx and fx:IsA("Folder")) then fx else nil
end

-- Ensures a clean SurfaceGui on RZ_LiftFX.FloorIndicator (Front / -Z face)
local function ensureFloorSurface(cab: Model?): TextLabel?
	local fx = getLiftFxFolder(cab)
	local part = if fx then fx:FindFirstChild("FloorIndicator") else nil
	if not (part and part:IsA("BasePart")) then return nil end

	local existing = part:FindFirstChild("RZ_FloorGui")
	if existing and existing:IsA("SurfaceGui") then
		return existing:FindFirstChild("FloorText", true) :: TextLabel?
	end

	local sg = Instance.new("SurfaceGui")
	sg.Name = "RZ_FloorGui"
	sg.Face = Enum.NormalId.Front
	sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	sg.PixelsPerStud = 48
	sg.LightInfluence = 0.1
	sg.AlwaysOnTop = false
	sg.Parent = part

	local bg = Instance.new("Frame")
	bg.Size = UDim2.fromScale(1, 1)
	bg.BackgroundColor3 = Config.Colors.InkDark
	bg.BorderSizePixel = 0
	bg.Parent = sg

	local stroke = Instance.new("UIStroke")
	stroke.Color = Config.Colors.DangerRed
	stroke.Thickness = 3
	stroke.Transparency = 0.35
	stroke.Parent = bg

	local lbl = Instance.new("TextLabel")
	lbl.Name = "FloorText"
	lbl.Size = UDim2.fromScale(0.94, 0.84)
	lbl.Position = UDim2.fromScale(0.5, 0.5)
	lbl.AnchorPoint = Vector2.new(0.5, 0.5)
	lbl.BackgroundTransparency = 1
	lbl.Font = Enum.Font.Oswald
	lbl.Text = "B1"
	lbl.TextColor3 = Config.Colors.DangerRed
	lbl.TextScaled = true
	lbl.Parent = bg

	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MinTextSize = 18
	constraint.MaxTextSize = 96
	constraint.Parent = lbl

	return lbl
end

-- Ensures a SurfaceGui on RZ_LiftFX.WallMonitor (Facility Map -> vibrating 0.0 Hz flatline)
local function ensureWallMonitor(cab: Model?): (Frame?, Frame?, { Frame })
	local fx = getLiftFxFolder(cab)
	local part = if fx then fx:FindFirstChild("WallMonitor") else nil
	if not (part and part:IsA("BasePart")) then return nil, nil, {} end

	local sg = part:FindFirstChild("RZ_MonitorGui") :: SurfaceGui?
	if not sg then
		sg = Instance.new("SurfaceGui")
		sg.Name = "RZ_MonitorGui"
		sg.Face = Enum.NormalId.Front
		sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		sg.PixelsPerStud = 50
		sg.LightInfluence = 0.05
		sg.Parent = part

		local root = Instance.new("Frame")
		root.Name = "Root"
		root.Size = UDim2.fromScale(1, 1)
		root.BackgroundColor3 = Color3.fromRGB(7, 11, 13)
		root.BorderSizePixel = 0
		root.Parent = sg

		-- Page 1: Sector 0 Facility Schematic Map
		local mapPage = Instance.new("Frame")
		mapPage.Name = "MapPage"
		mapPage.Size = UDim2.fromScale(1, 1)
		mapPage.BackgroundTransparency = 1
		mapPage.Parent = root

		local hdr = Instance.new("TextLabel")
		hdr.Size = UDim2.fromScale(0.92, 0.16)
		hdr.Position = UDim2.fromScale(0.04, 0.04)
		hdr.BackgroundTransparency = 1
		hdr.Font = Enum.Font.Oswald
		hdr.Text = "SECTOR 0 // SUB-LEVEL SCHEMATIC"
		hdr.TextColor3 = Config.Colors.CyanZero
		hdr.TextScaled = true
		hdr.TextXAlignment = Enum.TextXAlignment.Left
		hdr.Parent = mapPage

		-- Simple geometric schematic blocks (Engine, Central Hub, Sonar, Archive, Core)
		local nodes = {
			{ x = 0.50, y = 0.30, w = 0.18, h = 0.14, lbl = "LIFT" },
			{ x = 0.50, y = 0.50, w = 0.22, h = 0.16, lbl = "HUB" },
			{ x = 0.20, y = 0.50, w = 0.20, h = 0.18, lbl = "DAMP-1" },
			{ x = 0.80, y = 0.50, w = 0.20, h = 0.18, lbl = "DAMP-3" },
			{ x = 0.50, y = 0.72, w = 0.22, h = 0.14, lbl = "DAMP-2" },
			{ x = 0.50, y = 0.89, w = 0.28, h = 0.14, lbl = "CORE 0.0Hz" },
		}
		for _, n in ipairs(nodes) do
			local box = Instance.new("TextLabel")
			box.AnchorPoint = Vector2.new(0.5, 0.5)
			box.Position = UDim2.fromScale(n.x, n.y)
			box.Size = UDim2.fromScale(n.w, n.h)
			box.BackgroundColor3 = Config.Colors.InkPanel
			box.BorderSizePixel = 0
			box.Font = Enum.Font.SpecialElite
			box.Text = n.lbl
			box.TextColor3 = if n.lbl == "CORE 0.0Hz" then Config.Colors.DangerRed else Config.Colors.BoneWhite
			box.TextScaled = true
			box.Parent = mapPage
			local st = Instance.new("UIStroke")
			st.Color = if n.lbl == "CORE 0.0Hz" then Config.Colors.DangerRed else Config.Colors.CyanZero
			st.Thickness = 2
			st.Parent = box
		end

		-- Page 2: 0.0 Hz Flatline / Vibrating Waveform
		local wavePage = Instance.new("Frame")
		wavePage.Name = "WavePage"
		wavePage.Size = UDim2.fromScale(1, 1)
		wavePage.BackgroundTransparency = 1
		wavePage.Visible = false
		wavePage.Parent = root

		local wHdr = Instance.new("TextLabel")
		wHdr.Size = UDim2.fromScale(0.92, 0.24)
		wHdr.Position = UDim2.fromScale(0.04, 0.06)
		wHdr.BackgroundTransparency = 1
		wHdr.Font = Enum.Font.Oswald
		wHdr.Text = "0.0 Hz // CARRIER LOCK"
		wHdr.TextColor3 = Config.Colors.DangerRed
		wHdr.TextScaled = true
		wHdr.TextXAlignment = Enum.TextXAlignment.Left
		wHdr.Parent = wavePage

		local sub = Instance.new("TextLabel")
		sub.Size = UDim2.fromScale(0.92, 0.14)
		sub.Position = UDim2.fromScale(0.04, 0.82)
		sub.BackgroundTransparency = 1
		sub.Font = Enum.Font.SpecialElite
		sub.Text = "TRANSMISSION LOST - MAINTAIN SILENCE"
		sub.TextColor3 = Config.Colors.BoneMuted
		sub.TextScaled = true
		sub.TextXAlignment = Enum.TextXAlignment.Left
		sub.Parent = wavePage

		local waveBox = Instance.new("Frame")
		waveBox.Name = "WaveBox"
		waveBox.Size = UDim2.fromScale(0.92, 0.44)
		waveBox.Position = UDim2.fromScale(0.04, 0.34)
		waveBox.BackgroundColor3 = Config.Colors.InkDark
		waveBox.BorderSizePixel = 0
		waveBox.Parent = wavePage

		local baseLine = Instance.new("Frame")
		baseLine.Size = UDim2.new(1, 0, 0, 2)
		baseLine.Position = UDim2.fromScale(0, 0.5)
		baseLine.AnchorPoint = Vector2.new(0, 0.5)
		baseLine.BackgroundColor3 = Config.Colors.CyanZero
		baseLine.BackgroundTransparency = 0.4
		baseLine.BorderSizePixel = 0
		baseLine.Parent = waveBox

		for i = 1, 20 do
			local b = Instance.new("Frame")
			b.Name = "WBar_" .. i
			b.AnchorPoint = Vector2.new(0.5, 0.5)
			b.Position = UDim2.fromScale((i - 0.5) / 20, 0.5)
			b.Size = UDim2.fromScale(0.032, 0.08)
			b.BackgroundColor3 = Config.Colors.CyanZero
			b.BorderSizePixel = 0
			b.Parent = waveBox
		end
	end

	local root = sg:FindFirstChild("Root")
	local mapPage = if root then root:FindFirstChild("MapPage") :: Frame? else nil
	local wavePage = if root then root:FindFirstChild("WavePage") :: Frame? else nil
	local bars: { Frame } = {}
	local wb = if wavePage then wavePage:FindFirstChild("WaveBox") else nil
	if wb then
		for i = 1, 20 do
			local b = wb:FindFirstChild("WBar_" .. i)
			if b and b:IsA("Frame") then
				table.insert(bars, b)
			end
		end
	end
	return mapPage, wavePage, bars
end

local function setEmergencyLights(cab: Model?, enabled: boolean, fadeSec: number, blackout: boolean)
	if not cab then return end
	local fx = getLiftFxFolder(cab)
	local foundCustom = false
	if fx then
		for i = 1, 4 do
			local lp = fx:FindFirstChild("EmergencyLight_" .. i)
			if lp then
				local pl = lp:FindFirstChild("Emergency") or lp:FindFirstChildOfClass("PointLight")
				if pl and pl:IsA("PointLight") then
					foundCustom = true
					if enabled and not blackout then
						pl.Enabled = true
						pl.Color = Config.Colors.DangerRed
						TweenService:Create(pl, TweenInfo.new(fadeSec, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
							Brightness = 1.8,
						}):Play()
					else
						local tw = TweenService:Create(pl, TweenInfo.new(math.max(0.1, fadeSec * 0.4), Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
							Brightness = 0,
						})
						tw:Play()
						tw.Completed:Connect(function()
							if pl.Brightness <= 0.02 then
								pl.Enabled = false
							end
						end)
					end
				end
			end
		end
	end

	-- Fallback cab lighting when RZ_LiftFX is not yet present on this cab
	local fallbackLightPart = cab:FindFirstChild("ElevatorLightPart")
	local fallbackLight = if fallbackLightPart then fallbackLightPart:FindFirstChildOfClass("PointLight") else nil
	if fallbackLight then
		if blackout then
			fallbackLight.Enabled = false
			fallbackLight.Brightness = 0
		elseif enabled then
			fallbackLight.Enabled = not foundCustom
			fallbackLight.Color = Config.Colors.DangerRed
			fallbackLight.Brightness = if foundCustom then 0 else 1.45
		else
			fallbackLight.Enabled = true
			fallbackLight.Color = Color3.fromRGB(165, 220, 235)
			fallbackLight.Brightness = 2.0
		end
	end
end

local function setBlackoutVeil(visible: boolean, fadeSec: number)
	local pg = localPlayer:FindFirstChild("PlayerGui")
	local fxGui = if pg then pg:FindFirstChild("OverlayFxGui") else nil
	local veil = if fxGui then fxGui:FindFirstChild("TransitionVeil") :: Frame? else nil
	if not veil then return end
	if visible then
		veil.Visible = true
		veil.BackgroundColor3 = Color3.new(0, 0, 0)
		TweenService:Create(veil, TweenInfo.new(fadeSec, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundTransparency = 0.04,
		}):Play()
	else
		local tw = TweenService:Create(veil, TweenInfo.new(fadeSec, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
			BackgroundTransparency = 1,
		})
		tw:Play()
		tw.Completed:Connect(function()
			if veil.BackgroundTransparency >= 0.96 then
				veil.Visible = false
			end
		end)
	end
end

local function triggerJoltShake()
	if joltShakeConn then
		joltShakeConn:Disconnect()
		joltShakeConn = nil
	end
	-- Default OFF: zero camera shake (rely on audio + lighting + blackout veil for comfort)
	if not cameraShakeEnabled or isReduced() then
		return
	end

	local elapsed = 0
	local dur = 0.45
	joltShakeConn = RunService.RenderStepped:Connect(function(dt: number)
		elapsed += dt
		if elapsed >= dur or not cameraShakeEnabled or isReduced() then
			if joltShakeConn then
				joltShakeConn:Disconnect()
				joltShakeConn = nil
			end
			return
		end
		local cam = workspace.CurrentCamera
		if not cam then return end
		local decay = (1 - elapsed / dur) ^ 2
		local amp = 0.018 * decay
		local rx = (math.random() * 2 - 1) * amp
		local ry = (math.random() * 2 - 1) * amp * 0.7
		local rz = (math.random() * 2 - 1) * amp * 1.2
		cam.CFrame = cam.CFrame * CFrame.Angles(rx, ry, rz)
	end)
end

local function startMonitorWaveform(bars: { Frame })
	if monitorAnimConn then
		monitorAnimConn:Disconnect()
		monitorAnimConn = nil
	end
	if #bars == 0 then return end
	local t = 0
	monitorAnimConn = RunService.Heartbeat:Connect(function(dt: number)
		t += dt
		local reduced = isReduced()
		for i, b in ipairs(bars) do
			if not b.Parent then continue end
			local jitter = if reduced then 0.06 else (0.08 + math.abs(math.sin(t * 14 + i * 0.8)) * 0.42)
			local spike = if (not reduced and math.sin(t * 4.5 + i * 0.4) > 0.85) then 0.28 else 0
			b.Size = UDim2.fromScale(0.032, math.clamp(0.06 + jitter + spike, 0.06, 0.92))
			b.BackgroundColor3 = if spike > 0 then Config.Colors.DangerRed else Config.Colors.CyanZero
		end
	end)
end

-- Flickers the distant yellow corridor ceiling light in HubNorth as the lift opens
local function startCorridorYellowFlicker()
	if flickerConn then
		flickerConn:Disconnect()
		flickerConn = nil
	end
	local map = workspace:FindFirstChild("Map")
	local arch = if map then map:FindFirstChild("Architecture") else nil
	local hubNorth = if arch then arch:FindFirstChild("HubNorth") else nil
	local ceilLight = if hubNorth then hubNorth:FindFirstChild("CeilingLight") else nil
	local pl = if ceilLight then ceilLight:FindFirstChildOfClass("PointLight") else nil
	if not (ceilLight and ceilLight:IsA("BasePart") and pl) then return end

	pl.Color = Color3.fromRGB(235, 190, 92)
	local baseBright = math.max(1.2, pl.Brightness)
	local accum = 0
	local elapsed = 0
	flickerConn = RunService.Heartbeat:Connect(function(dt: number)
		elapsed += dt
		if elapsed > 18 or not pl.Parent then
			if pl.Parent then pl.Brightness = baseBright end
			if flickerConn then
				flickerConn:Disconnect()
				flickerConn = nil
			end
			return
		end
		accum += dt
		if accum < (if isReduced() then 0.9 else 0.14) then return end
		accum = 0
		if isReduced() then
			pl.Brightness = baseBright * 0.78
		else
			pl.Brightness = if math.random() < 0.28 then baseBright * 0.18 else baseBright * (0.8 + math.random() * 0.35)
		end
	end)
end

local function setFloorLabelAllCabs(label: string)
	for _, cab in ipairs({ getLobbyCab(), getMapCab() }) do
		local lbl = ensureFloorSurface(cab)
		if lbl then
			lbl.Text = label
			lbl.TextColor3 = if label == "SUB-LEVEL ZERO" then Config.Colors.CyanZero else Config.Colors.DangerRed
		end
	end
end

local function setMonitorFlatlineAllCabs(isFlatline: boolean)
	local animBars: { Frame } = {}
	for _, cab in ipairs({ getLobbyCab(), getMapCab() }) do
		local mapPage, wavePage, bars = ensureWallMonitor(cab)
		if mapPage then mapPage.Visible = not isFlatline end
		if wavePage then wavePage.Visible = isFlatline end
		for _, b in ipairs(bars) do
			table.insert(animBars, b)
		end
	end
	if isFlatline then
		startMonitorWaveform(animBars)
	elseif monitorAnimConn then
		monitorAnimConn:Disconnect()
		monitorAnimConn = nil
	end
end

local function stopActiveRadio()
	if activeRadioSound then
		pcall(function()
			activeRadioSound:Stop()
			activeRadioSound:Destroy()
		end)
		activeRadioSound = nil
	end
end

function LiftSceneController.Reset()
	seqToken += 1
	stopActiveRadio()
	AudioController.SetKeyLoopActive("LiftWinchLoop", false)
	if joltShakeConn then
		joltShakeConn:Disconnect()
		joltShakeConn = nil
	end
	if monitorAnimConn then
		monitorAnimConn:Disconnect()
		monitorAnimConn = nil
	end
	if flickerConn then
		flickerConn:Disconnect()
		flickerConn = nil
	end
	setBlackoutVeil(false, 0.2)
	setEmergencyLights(getLobbyCab(), false, 0.2, false)
end

local function handleLiftPayload(payload: any)
	if typeof(payload) ~= "table" or typeof(payload.phase) ~= "string" then return end
	local phase = payload.phase :: string

	if phase == "DoorsClose" then
		seqToken += 1
		stopActiveRadio()
		setFloorLabelAllCabs("B1")
		setMonitorFlatlineAllCabs(false)
		setEmergencyLights(getLobbyCab(), true, 1.4, false)
		AudioController.PlayKey("LiftDoorClank", 1.0, 0.95)
		task.delay(0.55, function()
			AudioController.SetKeyLoopActive("LiftWinchLoop", true, 0.85)
		end)
	elseif phase == "FloorUpdate" then
		local fl = tostring(payload.floorLabel or "B1")
		setFloorLabelAllCabs(fl)
		AudioController.PlayOneShot("CountdownBeep", if fl == "SUB-LEVEL ZERO" then 0.78 else 0.96, 0.45)
	elseif phase == "BriefingLine" then
		local sub = tostring(payload.subtitle or "")
		local dur = tonumber(payload.duration) or 4.2
		if payload.playAudio == true then
			local lobbyFx = getLiftFxFolder(getLobbyCab())
			local speaker = if lobbyFx then lobbyFx:FindFirstChild("Speaker") else nil
			AudioController.DuckAmbience(11.5, 0.42)
			if speaker and speaker:IsA("BasePart") then
				activeRadioSound = AudioController.PlayKeyOnInstance("RadioBriefing", speaker, 10, 65, 1.0)
			else
				activeRadioSound = AudioController.PlayKey("RadioBriefing", 1.0, 1.0)
			end
		end
		if sub ~= "" and onSubtitleCb then
			onSubtitleCb(sub, dur)
		end
	elseif phase == "RadioCut" then
		stopActiveRadio()
		local lobbyFx = getLiftFxFolder(getLobbyCab())
		local speaker = if lobbyFx then lobbyFx:FindFirstChild("Speaker") else nil
		if speaker and speaker:IsA("BasePart") then
			AudioController.PlayKeyOnInstance("RadioStaticCut", speaker, 10, 65, 0.95)
		else
			AudioController.PlayKey("RadioStaticCut", 1.0, 0.95)
		end
		setMonitorFlatlineAllCabs(true)
		if typeof(payload.subtitle) == "string" and onSubtitleCb then
			onSubtitleCb(payload.subtitle, tonumber(payload.duration) or 2.8)
		end
	elseif phase == "Jolt" then
		AudioController.SetKeyLoopActive("LiftWinchLoop", false)
		AudioController.PlayKey("LiftJolt", 1.0, 1.0)
		triggerJoltShake()
	elseif phase == "Blackout" then
		setEmergencyLights(getLobbyCab(), false, 0.12, true)
		setEmergencyLights(getMapCab(), false, 0.12, true)
		setBlackoutVeil(true, 0.22)
	elseif phase == "OutsideThreat" then
		local pos = if typeof(payload.threatPos) == "Vector3" then payload.threatPos else Vector3.new(0, -294, 15)
		AudioController.PlayKey3D("MetalScrapeOutside", pos, 95, 0.95)
		task.delay(0.95, function()
			AudioController.PlayKey3D("HeavyThudOutside", pos, 95, 1.0)
			triggerJoltShake()
		end)
	elseif phase == "NoiseTeaser" then
		if onNoiseTeaserCb then
			onNoiseTeaserCb(1.6)
		end
	elseif phase == "EmergencyRestore" then
		setBlackoutVeil(false, 0.65)
		setEmergencyLights(getMapCab(), true, 0.9, false)
		setFloorLabelAllCabs("SUB-LEVEL ZERO")
		setMonitorFlatlineAllCabs(true)
		-- Ensure thin eerie corridor fog is active for arrival reveal
		local atmo = Lighting:FindFirstChildOfClass("Atmosphere")
		if atmo then
			TweenService:Create(atmo, TweenInfo.new(1.0, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
				Density = 0.44,
			}):Play()
		end
	elseif phase == "DoorsOpen" then
		local pos = if typeof(payload.threatPos) == "Vector3" then payload.threatPos else Vector3.new(0, -293, 12)
		AudioController.PlayKey3D("LiftDoorCreak", pos, 85, 0.95)
		task.delay(0.6, function()
			AudioController.PlayKey("LiftArrivalAlert", 1.0, 0.9)
		end)
		startCorridorYellowFlicker()
		if onSubtitleCb then
			onSubtitleCb("[SYSTEM ALERT] Sub-Level Zero breach doors unsealed. Warning: unidentified biosignature detected ahead.", 7.5)
		end
	elseif phase == "Complete" then
		setBlackoutVeil(false, 0.25)
		AudioController.SetKeyLoopActive("LiftWinchLoop", false)
	end
end

function LiftSceneController.Init()
	if not LiftSequenceRemote then
		LiftSequenceRemote = Remotes:WaitForChild("LiftSequence", 10) :: RemoteEvent?
	end
	if LiftSequenceRemote then
		LiftSequenceRemote.OnClientEvent:Connect(handleLiftPayload)
	end

	Shared:GetAttributeChangedSignal("MatchState"):Connect(function()
		local st = tostring(Shared:GetAttribute("MatchState") or "Lobby")
		if st == "Lobby" or st == "Ending" then
			LiftSceneController.Reset()
		end
	end)
end

return LiftSceneController
