--!strict
-- ServerScriptService.RZ_Server.ObjectiveService
-- Sprint 4 Redesigned Server-Authoritative Objectives (Solo 1P + Co-op 2-6P):
-- Act 1: Acoustic Dampener Frequency Tuning (seed/target, tol, plausible time, wrong lock = Echo-drawing noise spike)
-- Act 2: Split-Team Signal Routing (Soundproof Doors, SignalRouter Panel A -> Console B 4-tone coloured code; clean solo flow + co-op Mimic deception)
-- Act 3: Multi-Station Simultaneous Phase Reset (solo chain hold window) + Tactical Blast Doors + Rescue Lure Crate + Extraction

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local ObjectiveStateRemote = Remotes:WaitForChild("ObjectiveState") :: RemoteEvent
local AudioLogCollectedRemote = Remotes:WaitForChild("AudioLogCollected") :: RemoteEvent
local WorldSfxRemote = Remotes:WaitForChild("WorldSfx") :: RemoteEvent

local NoiseService = require(script.Parent:WaitForChild("NoiseService"))
local DataService = require(script.Parent:WaitForChild("DataService"))

local ObjectiveService = {}

local ChallengeRemote: RemoteEvent? = nil
local AudioCueRemote: RemoteEvent? = nil

type ActiveAttempt = {
	attemptId: number,
	kind: "Act1Tune" | "Act2Route" | "Act3Phase",
	stationId: string,
	stationModel: Model,
	stationPos: Vector3,
	issuedAt: number,
	expiresAt: number,
	targetFreq: number?,
	targetPhase: number?,
	tolFreq: number?,
	tolPhase: number?,
	routeKey: string?,
	targetZoneCenter: number?,
	targetZoneTol: number?,
	graceUsed: boolean?,
}

type RouteState = {
	key: string,
	panelModel: Model?,
	doorPart: BasePart?,
	doorLight: PointLight?,
	relayModel: Model?,
	pattern: { string },
	checksumHz: number,
	completed: boolean,
}

type BlastDoorState = {
	id: string,
	doorPart: BasePart,
	statusLight: PointLight?,
	prompt: ProximityPrompt,
	openPos: Vector3,
	closedPos: Vector3,
	sealed: boolean,
	cooldownUntil: number,
}

local connections: { RBXScriptConnection } = {}
local mapRef: Instance? = nil
local currentAct = 0
local isSoloMatch = false
local dampenersDone = 0
local relaysDone = 0
local phaseDone = 0
local exitUnlocked = false
local escapeTimer = 0
local collectedLogIds: { [string]: boolean } = {}
local logsFoundCount = 0
local extractedPlayers: { [Player]: boolean } = {}
local activeRunToken = 0
local nextAttemptId = 1

local activeAttempts: { [Player]: ActiveAttempt } = {}
local rateBuckets: { [Player]: { [string]: number } } = {}
local dampenerModels: { [string]: Model } = {}
local routeStates: { [string]: RouteState } = {}
local phasePanelModels: { [string]: Model } = {}
local phasePrimedUntil: { [string]: number } = {}
local phaseLockedForever = false
local blastDoors: { [string]: BlastDoorState } = {}
local rescueCrateClaimed: { [Player]: boolean } = {}

local onActAdvanceCb: ((number) -> ())? = nil
-- Objective-trigger reveal cutscenes (door opening, next minigame, collapse...)
-- spec = { shots = { { focus: Vector3, dur: number, caption: string? } }, targets: { Player }? (nil = everyone) }
local onRevealCb: ((any) -> ())? = nil
-- World changes (door tween, debris drop) run from spec.onStart, fired when the reveal shot
-- actually starts (it may wait in the cutscene queue), or immediately when no reveal plays.
local onMatchWinCb: ((boolean) -> ())? = nil
local onMatchTimeoutCb: (() -> ())? = nil

local function isFiniteNumber(n: any): boolean
	return typeof(n) == "number" and n == n and n ~= math.huge and n ~= -math.huge
end

local function checkRate(player: Player, key: string, cooldown: number): boolean
	local now = os.clock()
	local bucket = rateBuckets[player]
	if not bucket then
		bucket = {}
		rateBuckets[player] = bucket
	end
	if (now - (bucket[key] or 0)) < cooldown then
		return false
	end
	bucket[key] = now
	return true
end

local function getChallengeRemote(): RemoteEvent?
	if not ChallengeRemote then
		ChallengeRemote = Remotes:FindFirstChild("ObjectiveChallenge") :: RemoteEvent?
	end
	return ChallengeRemote
end

local function fireAudioCue(payload: { [string]: any }, targetPlayer: Player?)
	if not AudioCueRemote then
		AudioCueRemote = Remotes:FindFirstChild("AudioCue") :: RemoteEvent?
	end
	if not AudioCueRemote then return end
	if targetPlayer then
		AudioCueRemote:FireClient(targetPlayer, payload)
	else
		AudioCueRemote:FireAllClients(payload)
	end
end

local function getPlayerPos(player: Player): Vector3?
	local char = player.Character
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
	if hrp and hrp:IsA("BasePart") then
		return hrp.Position
	end
	return nil
end

local function shortestAngleDeg(a: number, b: number): number
	local d = ((a - b + 180) % 360) - 180
	if d < -180 then d += 360 end
	return math.abs(d)
end

local function generateRoutePattern(): ({ string }, number)
	local tones = Config.RouteTones
	local pat: { string } = {}
	local sumHz = 0
	for i = 1, Config.RoutePatternLength do
		local tone = tones[math.random(1, #tones)]
		pat[i] = tone
		sumHz += Config.RouteToneHz[tone] or 0
	end
	sumHz = math.floor(sumHz * 10 + 0.5) / 10
	return pat, sumHz
end

function ObjectiveService.SetCallbacks(
	onActAdvance: (number) -> (),
	onMatchWin: (boolean) -> (),
	onMatchTimeout: () -> ()
)
	onActAdvanceCb = onActAdvance
	onMatchWinCb = onMatchWin
	onMatchTimeoutCb = onMatchTimeout
end

function ObjectiveService.SetRevealCallback(cb: (any) -> ())
	onRevealCb = cb
end

local function playReveal(spec: any)
	if onRevealCb then
		onRevealCb(spec)
	elseif typeof(spec.onStart) == "function" then
		spec.onStart()
	end
end

function ObjectiveService.GetLogsFound(): number
	return logsFoundCount
end

function ObjectiveService.IsPlayerExtracted(player: Player): boolean
	return extractedPlayers[player] == true
end

function ObjectiveService.UnregisterPlayer(player: Player)
	activeAttempts[player] = nil
	rateBuckets[player] = nil
	rescueCrateClaimed[player] = nil
	extractedPlayers[player] = nil
end

local function getPrimedCountAndMap(): (number, { [string]: number })
	local now = os.clock()
	local count = 0
	local remaining: { [string]: number } = {}
	for id, _ in pairs(phasePanelModels) do
		if phaseLockedForever then
			count += 1
			remaining[id] = 999
		else
			local rem = math.max(0, (phasePrimedUntil[id] or 0) - now)
			remaining[id] = math.ceil(rem)
			if rem > 0 then
				count += 1
			end
		end
	end
	return count, remaining
end

function ObjectiveService.GetPayload(radioMsg: string?)
	local actMeta = Config.Acts[currentAct] or Config.Acts[1]
	local objText = actMeta.subtitle
	local primedCount, primedMap = getPrimedCountAndMap()

	local bdCooldowns: { [string]: number } = {}
	local now = os.clock()
	for id, bd in pairs(blastDoors) do
		bdCooldowns[id] = math.max(0, math.ceil(bd.cooldownUntil - now))
	end

	if currentAct == 1 then
		objText = string.format("Stabilize 3 Acoustic Dampeners (%d/%d)", dampenersDone, Config.DampenersTotal)
	elseif currentAct == 2 then
		objText = string.format("Route Bypass Signals & Unseal Relays (%d/%d)", relaysDone, Config.RelaysTotal)
	elseif currentAct == 3 then
		if exitUnlocked then
			objText = "EVACUATE: Seal Blast Doors & reach the Emergency Exit East"
		else
			objText = string.format("Synchronize 3 Core Phase Consoles (%d/%d primed)", primedCount, Config.PhasePanelsTotal)
		end
	end

	return {
		act = currentAct,
		title = actMeta.title,
		subtitle = actMeta.subtitle,
		objectiveText = objText,
		dampenersDone = dampenersDone,
		dampenersTotal = Config.DampenersTotal,
		relaysDone = relaysDone,
		relaysTotal = Config.RelaysTotal,
		phaseDone = if exitUnlocked then Config.PhasePanelsTotal else primedCount,
		phaseTotal = Config.PhasePanelsTotal,
		phasePrimedRemaining = primedMap,
		blastDoorCooldowns = bdCooldowns,
		escapeTimer = math.max(0, math.ceil(escapeTimer)),
		exitUnlocked = exitUnlocked,
		logsFound = logsFoundCount,
		logsTotal = Config.AudioLogsTotal,
		radioMessage = radioMsg,
	}
end

function ObjectiveService.Broadcast(radioMsg: string?)
	ObjectiveStateRemote:FireAllClients(ObjectiveService.GetPayload(radioMsg))
end

local function setModelVisualState(model: Model, color: Color3, promptEnabled: boolean?)
	local core = model:FindFirstChild("StatusCore")
	if core and core:IsA("BasePart") then
		core.Color = color
		local pl = core:FindFirstChildOfClass("PointLight")
		if pl then
			pl.Color = color
			pl.Brightness = 2.0
		end
	end
	if promptEnabled ~= nil then
		local prim = model.PrimaryPart
		local pp = if prim then prim:FindFirstChildOfClass("ProximityPrompt") else nil
		if pp then
			pp.Enabled = promptEnabled
		end
	end
end

local function ensureRuntimeFolder(mapFolder: Instance): Folder
	local existing = mapFolder:FindFirstChild("RZ_RuntimeInteractive")
	if existing and existing:IsA("Folder") then
		return existing
	end
	local f = Instance.new("Folder")
	f.Name = "RZ_RuntimeInteractive"
	f.Parent = mapFolder
	return f
end

-- === ACT 1: Dampener Frequency Tuning ===
function ObjectiveService.StartDampenerTuning(player: Player, stationId: string): boolean
	if currentAct ~= 1 then return false end
	if player:GetAttribute("Alive") ~= true or player:GetAttribute("Hidden") == true then return false end
	local model = dampenerModels[stationId]
	if not (model and model.PrimaryPart) then return false end
	if model:GetAttribute("Completed") == true then return false end

	local pPos = getPlayerPos(player)
	if not pPos or (pPos - model.PrimaryPart.Position).Magnitude > Config.TuneInteractMaxDist then
		return false
	end

	nextAttemptId += 1
	local aid = nextAttemptId
	local targetFreq = math.floor((Config.TuneFreqMin + 0.6 + math.random() * (Config.TuneFreqMax - Config.TuneFreqMin - 1.2)) * 10 + 0.5) / 10
	local targetPhase = math.random(6, 66) * 5 -- 30..330 deg
	local windowSec = if isSoloMatch then Config.TuneWindowSolo else Config.TuneWindowCoop
	local now = os.clock()

	activeAttempts[player] = {
		attemptId = aid,
		kind = "Act1Tune",
		stationId = stationId,
		stationModel = model,
		stationPos = model.PrimaryPart.Position,
		issuedAt = now,
		expiresAt = now + windowSec,
		targetFreq = targetFreq,
		targetPhase = targetPhase,
		tolFreq = Config.TuneFreqTol,
		tolPhase = Config.TunePhaseTol,
	}

	local rem = getChallengeRemote()
	if rem then
		rem:FireClient(player, {
			kind = "Act1TuneStart",
			attemptId = aid,
			stationId = stationId,
			stationName = model.Name,
			isSolo = isSoloMatch,
			targetFreq = targetFreq,
			targetPhase = targetPhase,
			tolFreq = Config.TuneFreqTol,
			tolPhase = Config.TunePhaseTol,
			windowSec = windowSec,
		})
	end
	return true
end

-- === ACT 2: Split-Team Signal Routing (Runtime Soundproof Doors & SignalRouter Pattern Panels) ===
local function getToneColor(tone: string): Color3
	if Config.RouteToneColors and Config.RouteToneColors[tone] then
		return Config.RouteToneColors[tone]
	end
	return Config.Colors.CyanZero
end

local function updateRouterScreenGui(model: Model?, headerText: string, pattern: { string }?, unlocked: boolean?)
	if not model then return end
	local screen = model:FindFirstChild("Screen")
	if not (screen and screen:IsA("BasePart")) then return end

	for _, c in ipairs(screen:GetChildren()) do
		if c:IsA("SurfaceGui") then
			c:Destroy()
		end
	end

	local sg = Instance.new("SurfaceGui")
	sg.Name = "RZ_RouterScreenGui"
	sg.Face = Enum.NormalId.Front
	sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	sg.PixelsPerStud = 120
	sg.LightInfluence = 0.05
	sg.ZOffset = 1
	sg.AlwaysOnTop = false
	sg.Parent = screen

	local bg = Instance.new("Frame")
	bg.Name = "Root"
	bg.Size = UDim2.fromScale(1, 1)
	bg.BackgroundColor3 = Color3.fromRGB(8, 12, 16)
	bg.BorderSizePixel = 0
	bg.Parent = sg

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 10)
	pad.PaddingRight = UDim.new(0, 10)
	pad.PaddingTop = UDim.new(0, 8)
	pad.PaddingBottom = UDim.new(0, 8)
	pad.Parent = bg

	local hdr = Instance.new("TextLabel")
	hdr.Name = "Header"
	hdr.Size = UDim2.new(1, 0, 0.28, 0)
	hdr.BackgroundTransparency = 1
	hdr.Font = Enum.Font.Oswald
	hdr.Text = headerText
	hdr.TextColor3 = if unlocked then Color3.fromRGB(90, 220, 110) else Config.Colors.CyanZero
	hdr.TextScaled = true
	hdr.TextXAlignment = Enum.TextXAlignment.Center
	hdr.Parent = bg

	if unlocked then
		local okLbl = Instance.new("TextLabel")
		okLbl.Name = "UnlockedLabel"
		okLbl.Position = UDim2.fromScale(0, 0.34)
		okLbl.Size = UDim2.fromScale(1, 0.60)
		okLbl.BackgroundColor3 = Color3.fromRGB(22, 62, 40)
		okLbl.BorderSizePixel = 0
		okLbl.Font = Enum.Font.Oswald
		okLbl.Text = "DOOR UNLOCKED"
		okLbl.TextColor3 = Color3.fromRGB(90, 220, 110)
		okLbl.TextScaled = true
		okLbl.Parent = bg
		return
	end

	local row = Instance.new("Frame")
	row.Name = "ChipsRow"
	row.Position = UDim2.fromScale(0, 0.34)
	row.Size = UDim2.fromScale(1, 0.62)
	row.BackgroundTransparency = 1
	row.Parent = bg

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.Padding = UDim.new(0, 6)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = row

	if pattern and #pattern > 0 then
		for i, tone in ipairs(pattern) do
			local chip = Instance.new("TextLabel")
			chip.Name = "Chip_" .. tostring(i)
			chip.LayoutOrder = i
			chip.Size = UDim2.new(0.25, -5, 1, 0)
			chip.BackgroundColor3 = getToneColor(tone)
			chip.BorderSizePixel = 0
			chip.Font = Enum.Font.Oswald
			chip.Text = string.format("%d\n%s", i, tone)
			chip.TextColor3 = Config.Colors.InkDark
			chip.TextScaled = true
			chip.Parent = row
			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(0, 5)
			corner.Parent = chip
		end
	else
		for i = 1, Config.RoutePatternLength do
			local slot = Instance.new("TextLabel")
			slot.Name = "Slot_" .. tostring(i)
			slot.LayoutOrder = i
			slot.Size = UDim2.new(0.25, -5, 1, 0)
			slot.BackgroundColor3 = Color3.fromRGB(22, 26, 32)
			slot.BorderSizePixel = 0
			slot.Font = Enum.Font.Oswald
			slot.Text = string.format("%d\n---", i)
			slot.TextColor3 = Config.Colors.BoneMuted
			slot.TextScaled = true
			slot.Parent = row
			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(0, 5)
			corner.Parent = slot
		end
	end
end

local function blinkRouterToneKeys(model: Model?, sequence: { string })
	if not model or not model.Parent or #sequence == 0 then return end
	local toneKeys = model:FindFirstChild("ToneKeys")
	if not toneKeys then return end

	local nextTok = (tonumber(model:GetAttribute("RZ_BlinkToken")) or 0) + 1
	model:SetAttribute("RZ_BlinkToken", nextTok)

	local keyParts: { [string]: BasePart } = {}
	for _, tone in ipairs(Config.RouteTones) do
		local kp = toneKeys:FindFirstChild("Key_" .. tone)
		if kp and kp:IsA("BasePart") then
			keyParts[tone] = kp
		end
	end

	local function setKeyLit(tone: string, lit: boolean, boostLight: boolean)
		local kp = keyParts[tone]
		if not (kp and kp.Parent) then return end
		local baseCol = getToneColor(tone)
		local existingLight = kp:FindFirstChild("RZ_KeyBlinkLight")
		if lit then
			kp.Material = Enum.Material.Neon
			kp.Color = baseCol
			if boostLight then
				local pl = if (existingLight and existingLight:IsA("PointLight")) then existingLight else Instance.new("PointLight")
				pl.Name = "RZ_KeyBlinkLight"
				pl.Color = baseCol
				pl.Brightness = 2.6
				pl.Range = 6
				pl.Parent = kp
			elseif existingLight then
				existingLight:Destroy()
			end
		else
			kp.Material = Enum.Material.SmoothPlastic
			kp.Color = baseCol:Lerp(Color3.fromRGB(20, 22, 26), 0.72)
			if existingLight then
				existingLight:Destroy()
			end
		end
	end

	task.spawn(function()
		for _, tone in ipairs(Config.RouteTones) do
			setKeyLit(tone, false, false)
		end
		task.wait(0.08)
		for _, tone in ipairs(sequence) do
			if not model.Parent or tonumber(model:GetAttribute("RZ_BlinkToken")) ~= nextTok then
				return
			end
			setKeyLit(tone, true, true)
			task.wait(0.32)
			if not model.Parent or tonumber(model:GetAttribute("RZ_BlinkToken")) ~= nextTok then
				return
			end
			setKeyLit(tone, false, false)
			task.wait(0.08)
		end
		if model.Parent and tonumber(model:GetAttribute("RZ_BlinkToken")) == nextTok then
			for _, tone in ipairs(Config.RouteTones) do
				setKeyLit(tone, true, false)
			end
		end
	end)
end

local function buildAct2RuntimeRouting(mapFolder: Instance)
	local rt = ensureRuntimeFolder(mapFolder)
	local existing = rt:FindFirstChild("Act2Routing")
	if existing then existing:Destroy() end
	local folder = Instance.new("Folder")
	folder.Name = "Act2Routing"
	folder.Parent = rt

	local inter = mapFolder:FindFirstChild("Interactive")
	local relays = if inter then inter:FindFirstChild("Relays") else nil
	local propsFolder = Shared:FindFirstChild("Props")
	local routerPropTpl = if propsFolder then propsFolder:FindFirstChild("RZ_PRP_SignalRouter_01") else nil

	local specs = {
		{
			key = "West",
			relayName = "RZ_PH_Relay_01",
			-- Bulkhead sits just north of the Archive Hall opening (bypass Z 136..148), so Panel A,
			-- Console B and the Engine Room approach are all on the hub side; opening it is the only
			-- way past the Act 2 collapse into the Archive / Core.
			doorPos = Vector3.new(-68, -293.2, 135.2),
			panelPos = Vector3.new(-71.6, -296.5, 116),
			panelYaw = -math.pi / 2, -- face +X (into the corridor)
			title = "West Routing Panel A — Read code",
		},
		{
			key = "East",
			relayName = "RZ_PH_Relay_02",
			doorPos = Vector3.new(68, -293.2, 135.2),
			panelPos = Vector3.new(71.6, -296.5, 116),
			panelYaw = math.pi / 2, -- face -X (into the corridor)
			title = "East Routing Panel A — Read code",
		},
	}

	table.clear(routeStates)

	for _, spec in ipairs(specs) do
		local pat, checksum = generateRoutePattern()
		local relayModel = if relays then relays:FindFirstChild(spec.relayName) :: Model? else nil

		-- Soundproof Seal Door (blocks direct passage through Bypass until Console B solves pattern)
		local door = Instance.new("Part")
		door.Name = "SoundproofDoor_" .. spec.key
		door.Size = Vector3.new(11.4, 13.4, 1.4)
		door.Position = spec.doorPos
		door.Anchored = true
		door.CanCollide = true
		door.Material = Enum.Material.Metal
		door.MaterialVariant = "RZ_PropDirtySteel"
		door.Color = Color3.fromRGB(46, 58, 60)
		door.Parent = folder

		local pfMod = Instance.new("PathfindingModifier")
		pfMod.Label = "BlockedDoor"
		pfMod.PassThrough = false
		pfMod.Parent = door

		local doorLight = Instance.new("PointLight")
		doorLight.Color = Config.Colors.DangerRed
		doorLight.Brightness = 1.6
		doorLight.Range = 18
		doorLight.Parent = door

		-- Pattern Reader Panel A (North side of the soundproof bulkhead; clone RZ_PRP_SignalRouter_01 if available)
		local panelModel: Model
		local pPart: BasePart
		if routerPropTpl and routerPropTpl:IsA("Model") and routerPropTpl.PrimaryPart then
			panelModel = routerPropTpl:Clone()
			panelModel.Name = "PatternPanel_" .. spec.key
			for _, desc in ipairs(panelModel:GetDescendants()) do
				if desc:IsA("BasePart") then
					desc.Anchored = true
				end
			end
			pPart = panelModel.PrimaryPart :: BasePart
			-- Floor-standing at floor y = -300, front facing player approach (-Z local LookVector)
			local floorY = -300
			local standY = floorY + pPart.Size.Y * 0.5
			panelModel:PivotTo(CFrame.new(spec.panelPos.X, standY, spec.panelPos.Z) * CFrame.Angles(0, spec.panelYaw or 0, 0))
			panelModel.Parent = folder
			setModelVisualState(panelModel, Config.Colors.WarnAmber, nil)
		else
			panelModel = Instance.new("Model")
			panelModel.Name = "PatternPanel_" .. spec.key
			panelModel.Parent = folder

			local fallbackPrimary = Instance.new("Part")
			fallbackPrimary.Name = "Primary"
			fallbackPrimary.Size = Vector3.new(2.8, 3.6, 0.8)
			fallbackPrimary.Position = spec.panelPos
			fallbackPrimary.Anchored = true
			fallbackPrimary.CanCollide = true
			fallbackPrimary.Material = Enum.Material.Metal
			fallbackPrimary.Color = Color3.fromRGB(28, 32, 36)
			fallbackPrimary.Parent = panelModel
			panelModel.PrimaryPart = fallbackPrimary
			pPart = fallbackPrimary

			local screen = Instance.new("Part")
			screen.Name = "Screen"
			screen.Size = Vector3.new(2.2, 1.4, 0.15)
			screen.Position = spec.panelPos + Vector3.new(0, 0.5, -0.45)
			screen.Anchored = true
			screen.CanCollide = false
			screen.Material = Enum.Material.Neon
			screen.Color = Config.Colors.CyanZero
			screen.Parent = panelModel

			local pLight = Instance.new("PointLight")
			pLight.Color = Config.Colors.CyanZero
			pLight.Brightness = 1.5
			pLight.Range = 14
			pLight.Parent = screen
		end

		local existingPrompt = pPart:FindFirstChildOfClass("ProximityPrompt")
		if existingPrompt then existingPrompt:Destroy() end
		local pp = Instance.new("ProximityPrompt")
		pp.ActionText = "Read Routing Code"
		pp.ObjectText = spec.title
		pp.HoldDuration = 0.25
		pp.MaxActivationDistance = 12
		pp.RequiresLineOfSight = false
		pp.Enabled = true
		pp.Parent = pPart

		updateRouterScreenGui(panelModel, string.upper(spec.key) .. " PANEL A // CODE", pat, false)
		if relayModel then
			updateRouterScreenGui(relayModel, string.upper(spec.key) .. " CONSOLE B", nil, false)
		end

		routeStates[spec.key] = {
			key = spec.key,
			panelModel = panelModel,
			doorPart = door,
			doorLight = doorLight,
			relayModel = relayModel,
			pattern = pat,
			checksumHz = checksum,
			completed = false,
		}

		table.insert(connections, pp.Triggered:Connect(function(player: Player)
			ObjectiveService.ReadAct2Pattern(player, spec.key)
		end))
	end
end

function ObjectiveService.ReadAct2Pattern(player: Player, routeKey: string): boolean
	if currentAct ~= 2 then return false end
	if player:GetAttribute("Alive") ~= true or player:GetAttribute("Hidden") == true then return false end
	local r = routeStates[routeKey]
	if not r or r.completed or not r.panelModel or not r.panelModel.PrimaryPart then return false end

	local pPos = getPlayerPos(player)
	if not pPos or (pPos - r.panelModel.PrimaryPart.Position).Magnitude > Config.RouteInteractMaxDist then
		return false
	end

	local rem = getChallengeRemote()
	if rem then
		rem:FireClient(player, {
			kind = "Act2PatternRead",
			stationId = routeKey,
			stationName = routeKey .. " Bypass Panel A",
			isSolo = isSoloMatch,
			pattern = r.pattern,
			corruptedIndex = 0,
		})
	end
	updateRouterScreenGui(r.panelModel, string.upper(routeKey) .. " PANEL A // CODE", r.pattern, false)
	blinkRouterToneKeys(r.panelModel, r.pattern)
	fireAudioCue({
		key = "TuneLock",
		position = r.panelModel.PrimaryPart.Position,
		maxDist = 55,
		volume = 0.55,
		pitch = 1.18,
	}, player)
	return true
end

function ObjectiveService.StartAct2RoutingConsole(player: Player, routeKey: string): boolean
	if currentAct ~= 2 then return false end
	if player:GetAttribute("Alive") ~= true or player:GetAttribute("Hidden") == true then return false end
	local r = routeStates[routeKey]
	if not r or r.completed or not r.relayModel or not r.relayModel.PrimaryPart then return false end

	local pPos = getPlayerPos(player)
	if not pPos or (pPos - r.relayModel.PrimaryPart.Position).Magnitude > Config.RouteInteractMaxDist then
		return false
	end

	nextAttemptId += 1
	local aid = nextAttemptId
	local now = os.clock()
	activeAttempts[player] = {
		attemptId = aid,
		kind = "Act2Route",
		stationId = routeKey,
		stationModel = r.relayModel,
		stationPos = r.relayModel.PrimaryPart.Position,
		issuedAt = now,
		expiresAt = now + 45.0,
		routeKey = routeKey,
	}

	local rem = getChallengeRemote()
	if rem then
		rem:FireClient(player, {
			kind = "Act2RouteStart",
			attemptId = aid,
			stationId = routeKey,
			stationName = routeKey .. " Routing Console B",
			isSolo = isSoloMatch,
		})
	end
	return true
end

local function getCollapseFocus(): Vector3?
	local debris = if mapRef then mapRef:FindFirstChild("CollapseDebris") else nil
	if not debris then return nil end
	local sum, n = Vector3.zero, 0
	for _, part in ipairs(debris:GetChildren()) do
		if part:IsA("BasePart") then
			sum += part.Position
			n += 1
		end
	end
	return if n > 0 then sum / n else nil
end

local function triggerAct2Collapse()
	if not mapRef then return end
	local debris = mapRef:FindFirstChild("CollapseDebris")
	local collapsePos: Vector3? = nil
	if debris then
		local parts: { BasePart } = {}
		for _, part in ipairs(debris:GetChildren()) do
			if part:IsA("BasePart") then
				part.CanCollide = true
				collapsePos = part.Position
				table.insert(parts, part)
			end
		end
		-- Debris drops in during the reveal shot instead of popping in off-camera
		local cPos = collapsePos
		local function dropDebris()
			for i, part in ipairs(parts) do
				if part.Parent then
					local restCf = part.CFrame
					part.CFrame = restCf + Vector3.new(0, 9 + (i % 3) * 2, 0)
					part.Transparency = 0
					TweenService:Create(part, TweenInfo.new(0.55 + (i % 4) * 0.08, Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
						CFrame = restCf,
					}):Play()
				end
			end
			if cPos then
				WorldSfxRemote:FireAllClients({ soundName = "BassRumble", position = cPos, maxDist = 200, volume = 0.8, pitch = 0.85 })
				WorldSfxRemote:FireAllClients({ soundName = "LiftCreak", position = cPos, maxDist = 160, volume = 0.7, pitch = 0.78 })
			end
		end
		local cFocus = getCollapseFocus()
		if cFocus then
			playReveal({
				shots = { { focus = cFocus, dur = 3.6, caption = "[DISPATCH] Structural collapse behind you! The only way is deeper." } },
				onStart = dropDebris,
			})
		else
			dropDebris()
		end
	end

	local zones = mapRef:FindFirstChild("Zones")
	if zones then
		for _, z in ipairs(zones:GetChildren()) do
			if z:IsA("BasePart") and string.sub(z.Name, 1, 13) == "ResonatorZone" then
				z:SetAttribute("Active", true)
			end
		end
	end

	buildAct2RuntimeRouting(mapRef)

	local inter = mapRef:FindFirstChild("Interactive")
	local relays = if inter then inter:FindFirstChild("Relays") else nil
	if relays then
		for _, relay in ipairs(relays:GetChildren()) do
			if relay:IsA("Model") and relay.PrimaryPart then
				local routeKey = if relay.Name == "RZ_PH_Relay_01" then "West" else "East"
				local pp = relay.PrimaryPart:FindFirstChildOfClass("ProximityPrompt")
				if pp then
					pp.ObjectText = routeKey .. " Routing Console B — Enter pattern"
					pp.ActionText = "Enter 4-Tone Pattern"
					pp.HoldDuration = Config.RelayHoldDuration
					pp.Enabled = true
				end
			end
		end
	end

	-- Act 2 Mimic deception loop (Multiplayer only: injects distorted teammate whispers & fake signal tones)
	if not isSoloMatch then
		local token = activeRunToken
		task.spawn(function()
			while activeRunToken == token and currentAct == 2 do
				task.wait(math.random(15, 23))
				if activeRunToken ~= token or currentAct ~= 2 then return end
				local alive: { Player } = {}
				for _, p in ipairs(Players:GetPlayers()) do
					if p:GetAttribute("Alive") == true then
						table.insert(alive, p)
					end
				end
				if #alive == 0 then continue end
				local victim = alive[math.random(1, #alive)]
				local pPos = getPlayerPos(victim)
				if pPos then
					fireAudioCue({
						key = "MimicWhisperHelp",
						position = pPos + Vector3.new(math.random(-14, 14), 1, math.random(-14, 14)),
						maxDist = 75,
						volume = 0.76,
					}, victim)
					local fakePat = generateRoutePattern()
					local rem = getChallengeRemote()
					if rem then
						rem:FireClient(victim, {
							kind = "MimicDeception",
							pattern = fakePat,
							message = string.format("[DISTORTED VOICE] ...it's %s - %s - %s - %s... trust me...", fakePat[1], fakePat[2], fakePat[3], fakePat[4]),
						})
					end
				end
			end
		end)
	end
end

-- === ACT 3: Multi-Station Simultaneous Phase Reset + Tactical Blast Doors + Rescue Lures ===
local function buildAct3RuntimeTactical(mapFolder: Instance)
	local rt = ensureRuntimeFolder(mapFolder)
	local existing = rt:FindFirstChild("Act3Tactical")
	if existing then existing:Destroy() end
	local folder = Instance.new("Folder")
	folder.Name = "Act3Tactical"
	folder.Parent = rt

	table.clear(blastDoors)
	table.clear(rescueCrateClaimed)

	local doorSpecs = {
		{
			id = "CoreNorth",
			label = "Core North Blast Door",
			closedPos = Vector3.new(0, -293.2, 168),
			size = Vector3.new(11.6, 13.4, 1.5),
			consolePos = Vector3.new(-4.6, -298.3, 173), -- sits on the floor (top -299.92)
		},
		{
			id = "ExitThreshold",
			label = "Exit Tunnel Blast Door",
			closedPos = Vector3.new(36, -293.2, 226),
			size = Vector3.new(1.5, 13.4, 11.6),
			consolePos = Vector3.new(40, -298.3, 221.4),
		},
	}

	for _, spec in ipairs(doorSpecs) do
		local openPos = spec.closedPos + Vector3.new(0, 13.8, 0)
		local door = Instance.new("Part")
		door.Name = "BlastDoor_" .. spec.id
		door.Size = spec.size
		door.Position = openPos
		door.Anchored = true
		door.CanCollide = false
		door.Material = Enum.Material.DiamondPlate
		door.Color = Color3.fromRGB(58, 44, 42)
		door.Parent = folder

		local pfMod = Instance.new("PathfindingModifier")
		pfMod.Label = "BlockedDoor"
		pfMod.PassThrough = true
		pfMod.Parent = door

		local console = Instance.new("Part")
		console.Name = "BlastConsole_" .. spec.id
		console.Size = Vector3.new(1.8, 3.2, 1.4)
		console.Position = spec.consolePos
		console.Anchored = true
		console.CanCollide = true
		console.Material = Enum.Material.Metal
		console.Color = Color3.fromRGB(32, 35, 40)
		console.Parent = folder

		local stLight = Instance.new("PointLight")
		stLight.Color = Config.Colors.WarnAmber
		stLight.Brightness = 1.6
		stLight.Range = 14
		stLight.Parent = console

		local pp = Instance.new("ProximityPrompt")
		pp.ActionText = "Seal Blast Door (10s)"
		pp.ObjectText = spec.label .. " — Stall Echo"
		pp.HoldDuration = 0.2
		pp.MaxActivationDistance = 12
		pp.RequiresLineOfSight = false
		pp.Enabled = true
		pp.Parent = console

		blastDoors[spec.id] = {
			id = spec.id,
			doorPart = door,
			statusLight = stLight,
			prompt = pp,
			openPos = openPos,
			closedPos = spec.closedPos,
			sealed = false,
			cooldownUntil = 0,
		}

		table.insert(connections, pp.Triggered:Connect(function(player: Player)
			ObjectiveService.TriggerBlastDoor(player, spec.id)
		end))
	end

	-- Emergency Rescue Lure Supply Crate in Core Chamber (+2 lures once per player)
	local crate = Instance.new("Part")
	crate.Name = "RescueLureCrate"
	crate.Size = Vector3.new(3.2, 2.0, 2.2)
	crate.Position = Vector3.new(-15, -298.8, 226)
	crate.Anchored = true
	crate.CanCollide = true
	crate.Material = Enum.Material.Metal
	crate.Color = Color3.fromRGB(44, 52, 56)
	crate.Parent = folder

	local cLight = Instance.new("PointLight")
	cLight.Color = Config.Colors.WarnAmber
	cLight.Brightness = 1.4
	cLight.Range = 14
	cLight.Parent = crate

	local cratePrompt = Instance.new("ProximityPrompt")
	cratePrompt.ActionText = "Take Noise Lures (+2)"
	cratePrompt.ObjectText = "Noise Lure Crate — Distract Echo"
	cratePrompt.HoldDuration = 0.2
	cratePrompt.MaxActivationDistance = 12
	cratePrompt.RequiresLineOfSight = false
	cratePrompt.Parent = crate

	table.insert(connections, cratePrompt.Triggered:Connect(function(player: Player)
		if currentAct ~= 3 or player:GetAttribute("Alive") ~= true then return end
		if rescueCrateClaimed[player] then return end
		local pPos = getPlayerPos(player)
		if not pPos or (pPos - crate.Position).Magnitude > Config.BlastDoorInteractMaxDist then return end
		rescueCrateClaimed[player] = true
		NoiseService.AddLureStock(player, 2)
		fireAudioCue({ key = "TuneLock", position = crate.Position, maxDist = 45, volume = 0.6 }, player)
		ObjectiveService.Broadcast(string.format("[DISPATCH] %s resupplied +2 Rescue Lures from Core Crate.", player.DisplayName))
	end))
end

function ObjectiveService.TriggerBlastDoor(player: Player, doorId: string): (boolean, string?)
	if currentAct ~= 3 then return false, "WRONG_ACT" end
	if player:GetAttribute("Alive") ~= true or player:GetAttribute("Hidden") == true then return false, "UNAVAILABLE" end
	if not checkRate(player, "BlastDoor", Config.RemoteRateLimits.BlastDoor) then return false, "RATE_LIMIT" end
	local bd = blastDoors[doorId]
	if not bd or not bd.doorPart.Parent then return false, "UNKNOWN_DOOR" end
	local now = os.clock()
	if bd.sealed then return false, "ALREADY_SEALED" end
	if now < bd.cooldownUntil then return false, "COOLDOWN" end

	local pPos = getPlayerPos(player)
	if not pPos or (pPos - bd.closedPos).Magnitude > (Config.BlastDoorInteractMaxDist + 10) then
		return false, "TOO_FAR"
	end

	-- Lock immediately before any yield
	bd.sealed = true
	bd.cooldownUntil = now + Config.BlastDoorSealDuration + Config.BlastDoorCooldown
	bd.prompt.Enabled = false

	local pfMod = bd.doorPart:FindFirstChildOfClass("PathfindingModifier")
	if pfMod then pfMod.PassThrough = false end
	bd.doorPart.CanCollide = true
	if bd.statusLight then bd.statusLight.Color = Config.Colors.DangerRed end

	TweenService:Create(bd.doorPart, TweenInfo.new(0.45, Enum.EasingStyle.Bounce, Enum.EasingDirection.Out), {
		Position = bd.closedPos,
	}):Play()

	NoiseService.AddBurst(player, 35, bd.closedPos)
	fireAudioCue({
		key = "BlastDoorSlam",
		position = bd.closedPos,
		maxDist = 140,
		volume = 0.85,
	})
	ObjectiveService.Broadcast(string.format("[TACTICAL] %s Blast Door SEALED for %ds!", doorId, math.floor(Config.BlastDoorSealDuration)))

	local token = activeRunToken
	task.delay(Config.BlastDoorSealDuration, function()
		if activeRunToken ~= token or not bd.doorPart.Parent then return end
		bd.sealed = false
		bd.doorPart.CanCollide = false
		if pfMod then pfMod.PassThrough = true end
		TweenService:Create(bd.doorPart, TweenInfo.new(1.4, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			Position = bd.openPos,
		}):Play()
		fireAudioCue({
			key = "SoundproofDoorUnlock",
			position = bd.closedPos,
			maxDist = 110,
			volume = 0.65,
		})
		if bd.statusLight then bd.statusLight.Color = Config.Colors.BoneMuted end
	end)

	task.delay(Config.BlastDoorSealDuration + Config.BlastDoorCooldown, function()
		if activeRunToken ~= token or not bd.doorPart.Parent then return end
		bd.prompt.Enabled = true
		if bd.statusLight then bd.statusLight.Color = Config.Colors.WarnAmber end
	end)

	return true, nil
end

function ObjectiveService.StartAct3PhaseAlign(player: Player, stationId: string): boolean
	if currentAct ~= 3 or phaseLockedForever then return false end
	if player:GetAttribute("Alive") ~= true or player:GetAttribute("Hidden") == true then return false end
	local model = phasePanelModels[stationId]
	if not (model and model.PrimaryPart) then return false end

	local pPos = getPlayerPos(player)
	if not pPos or (pPos - model.PrimaryPart.Position).Magnitude > Config.TuneInteractMaxDist then
		return false
	end

	nextAttemptId += 1
	local aid = nextAttemptId
	local center = math.random(24, 76)
	local now = os.clock()

	activeAttempts[player] = {
		attemptId = aid,
		kind = "Act3Phase",
		stationId = stationId,
		stationModel = model,
		stationPos = model.PrimaryPart.Position,
		issuedAt = now,
		expiresAt = now + 22.0,
		targetZoneCenter = center,
		targetZoneTol = Config.PhaseAlignTol,
	}

	local rem = getChallengeRemote()
	if rem then
		rem:FireClient(player, {
			kind = "Act3PhaseStart",
			attemptId = aid,
			stationId = stationId,
			stationName = model.Name,
			isSolo = isSoloMatch,
			targetZoneCenter = center,
			targetZoneTol = Config.PhaseAlignTol,
			windowSec = 22.0,
		})
	end
	return true
end

local function unlockEmergencyExit()
	if exitUnlocked then return end
	exitUnlocked = true
	phaseLockedForever = true
	if not mapRef then return end

	for _, m in pairs(phasePanelModels) do
		m:SetAttribute("Completed", true)
		setModelVisualState(m, Config.Colors.CyanZero, false)
	end

	local arch = mapRef:FindFirstChild("Architecture")
	local exitTun = if arch then arch:FindFirstChild("ExitTunnel") else nil
	local exitDoor = if exitTun then exitTun:FindFirstChild("EmergencyExitDoor") else nil
	if exitDoor and exitDoor:IsA("BasePart") then
		local doorPos = exitDoor.Position
		exitDoor.CanCollide = false
		playReveal({
			shots = { { focus = doorPos, dur = 3.6, caption = "[DISPATCH] Emergency Exit East is OPEN. Evacuate — now!" } },
			onStart = function()
				if not exitDoor.Parent then return end
				fireAudioCue({ key = "SoundproofDoorUnlock", position = doorPos, maxDist = 150, volume = 0.85 })
				TweenService:Create(exitDoor, TweenInfo.new(1.8, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
					Position = doorPos + Vector3.new(0, 14, 0),
					Transparency = 0.6,
				}):Play()
			end,
		})
	end

	local zones = mapRef:FindFirstChild("Zones")
	local exitZone = if zones then zones:FindFirstChild("EmergencyExitZone") else nil
	if exitZone and exitZone:IsA("BasePart") then
		exitZone:SetAttribute("Unlocked", true)
		exitZone.Transparency = 0.5
	end

	ObjectiveService.Broadcast("[DISPATCH] ALL 3 PHASE CONSOLES LOCKED! Emergency Exit East is UNLOCKED. Evacuate now!")
end

local function triggerAct3CoreOpen()
	if not mapRef then return end
	local arch = mapRef:FindFirstChild("Architecture")
	local coreCorr = if arch then arch:FindFirstChild("CoreCorridor") else nil
	local sealDoor = if coreCorr then coreCorr:FindFirstChild("CoreSealDoor") else nil
	if sealDoor and sealDoor:IsA("BasePart") then
		local doorPos = sealDoor.Position
		sealDoor.CanCollide = false
		playReveal({
			shots = { { focus = doorPos, dur = 3.8, caption = "[DISPATCH] The Core seal is lifting. Whatever is down there... it heard that." } },
			onStart = function()
				if not sealDoor.Parent then return end
				fireAudioCue({ key = "SoundproofDoorUnlock", position = doorPos, maxDist = 150, volume = 0.85 })
				TweenService:Create(sealDoor, TweenInfo.new(2.0, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
					Position = doorPos + Vector3.new(0, 14, 0),
					Transparency = 0.6,
				}):Play()
			end,
		})
	end

	local coreRoom = if arch then arch:FindFirstChild("CoreChamber") else nil
	if coreRoom then
		for _, child in ipairs(coreRoom:GetChildren()) do
			if child.Name == "AlarmBeacon" then
				child:SetAttribute("AlarmActive", true)
				local al = child:FindFirstChildOfClass("PointLight")
				if al then al.Brightness = 2.4 end
			end
		end
	end

	buildAct3RuntimeTactical(mapRef)

	for _, m in pairs(phasePanelModels) do
		setModelVisualState(m, Config.Colors.WarnAmber, true)
	end

	escapeTimer = Config.Act3EscapeDuration
	Shared:SetAttribute("EscapeTimer", escapeTimer)
	local token = activeRunToken
	task.spawn(function()
		local prevPrimed: { [string]: boolean } = {}
		while activeRunToken == token and currentAct == 3 and escapeTimer > 0 do
			task.wait(1)
			if activeRunToken ~= token or currentAct ~= 3 then return end
			if Shared:GetAttribute("CutsceneActive") == true then continue end
			escapeTimer = math.max(0, escapeTimer - 1)
			Shared:SetAttribute("EscapeTimer", escapeTimer)

			-- Decay check on primed Phase Consoles (unless permanently locked)
			if not phaseLockedForever then
				local now = os.clock()
				for id, m in pairs(phasePanelModels) do
					local active = (phasePrimedUntil[id] or 0) > now
					if prevPrimed[id] and not active then
						setModelVisualState(m, Config.Colors.WarnAmber, true)
						fireAudioCue({
							key = "TuneFailSpike",
							position = if m.PrimaryPart then m.PrimaryPart.Position else Vector3.zero,
							maxDist = 80,
							volume = 0.55,
							pitch = 0.88,
						})
					end
					prevPrimed[id] = active
				end
			end

			ObjectiveService.Broadcast(nil)
		end
		if activeRunToken == token and currentAct == 3 and escapeTimer <= 0 then
			if onMatchTimeoutCb then
				onMatchTimeoutCb()
			end
		end
	end)
end

-- === Server-Authoritative Challenge Submission Handler ===
function ObjectiveService.HandleChallengeAction(player: Player, payload: unknown)
	-- "Ready": the player closed the HOW-TO card -> restart the solve window once per attempt
	if typeof(payload) == "table" and (payload :: any).action == "Ready" then
		if not checkRate(player, "ObjectiveReady", 0.25) then return end
		local att = activeAttempts[player]
		local aid = (payload :: any).attemptId
		if not att or att.graceUsed or typeof(aid) ~= "number" or aid ~= att.attemptId then return end
		local now = os.clock()
		if now - att.issuedAt > 40 or now > att.expiresAt then return end
		att.graceUsed = true
		local window = att.expiresAt - att.issuedAt
		att.issuedAt = now
		att.expiresAt = now + window
		return
	end
	-- 1) Rate limit first
	if not checkRate(player, "ObjectiveChallenge", Config.RemoteRateLimits.ObjectiveChallenge) then return end
	-- 2) Shape & type
	if typeof(payload) ~= "table" then return end
	local p = payload :: { [string]: any }
	local action = p.action
	if typeof(action) ~= "string" or #action > 32 then return end

	-- 3) Context
	if player:GetAttribute("Alive") ~= true then return end

	if action == "Abort" then
		local att = activeAttempts[player]
		if att then
			activeAttempts[player] = nil
			NoiseService.AddBurst(player, Config.TuneAbortNoiseBurst, att.stationPos)
			local rem = getChallengeRemote()
			if rem then rem:FireClient(player, { kind = "Close" }) end
		end
		return
	end

	if action == "TriggerBlastDoor" then
		if typeof(p.doorId) ~= "string" or #p.doorId > 24 then return end
		ObjectiveService.TriggerBlastDoor(player, p.doorId)
		return
	end

	if action == "Submit" then
		local att = activeAttempts[player]
		if not att then return end
		if typeof(p.attemptId) ~= "number" or p.attemptId ~= att.attemptId then return end

		local now = os.clock()
		local elapsed = now - att.issuedAt
		local pPos = getPlayerPos(player)
		if not pPos or (pPos - att.stationPos).Magnitude > (Config.TuneInteractMaxDist + 4) then
			activeAttempts[player] = nil
			return
		end

		local rem = getChallengeRemote()

		-- ACT 1: Frequency + Phase lock validation
		if att.kind == "Act1Tune" then
			if currentAct ~= 1 or att.stationModel:GetAttribute("Completed") == true then
				activeAttempts[player] = nil
				return
			end
			if not isFiniteNumber(p.freq) or not isFiniteNumber(p.phase) then return end
			local freq = math.clamp(p.freq :: number, 0, 12)
			local phase = (p.phase :: number) % 360
			if phase < 0 then phase += 360 end

			local inTime = (elapsed >= Config.TuneMinSolveSec) and (now <= att.expiresAt + 1.5)
			local freqOk = math.abs(freq - (att.targetFreq or 5)) <= (att.tolFreq or Config.TuneFreqTol)
			local phaseOk = shortestAngleDeg(phase, att.targetPhase or 180) <= (att.tolPhase or Config.TunePhaseTol)

			if inTime and freqOk and phaseOk then
				-- Lock immediately before any side effects
				activeAttempts[player] = nil
				att.stationModel:SetAttribute("Completed", true)
				dampenersDone += 1
				setModelVisualState(att.stationModel, Config.Colors.CyanZero, false)
				NoiseService.AddBurst(player, Config.NoiseInteractBurst, att.stationPos)
				fireAudioCue({ key = "TuneLock", position = att.stationPos, maxDist = 95, volume = 0.85 })
				if rem then
					rem:FireClient(player, {
						kind = "Act1TuneResult",
						ok = true,
						stationId = att.stationId,
						message = "FREQUENCY LOCKED - DAMPENER STABILIZED",
					})
				end

				if dampenersDone >= Config.DampenersTotal then
					currentAct = 2
					triggerAct2Collapse()
					if onActAdvanceCb then onActAdvanceCb(2) end
					ObjectiveService.Broadcast(Config.Acts[2].radio)
				else
					-- Reveal the nearest remaining dampener to the solver (next minigame)
					local bestModel: Model? = nil
					local bestDist = math.huge
					for _, m in pairs(dampenerModels) do
						if m.PrimaryPart and m:GetAttribute("Completed") ~= true then
							local d = (m.PrimaryPart.Position - att.stationPos).Magnitude
							if d < bestDist then
								bestDist = d
								bestModel = m
							end
						end
					end
					if bestModel and bestModel.PrimaryPart then
						local left = Config.DampenersTotal - dampenersDone
						playReveal({
							targets = { player },
							shots = { {
								focus = bestModel.PrimaryPart.Position,
								dur = 2.8,
								caption = string.format("NEXT: Acoustic Dampener — %d remaining. Keep it quiet.", left),
							} },
						})
					end
					ObjectiveService.Broadcast(string.format("[DISPATCH] Dampener stabilized (%d/%d). Watch your noise.", dampenersDone, Config.DampenersTotal))
				end
			else
				-- Wrong lock or expired -> LOUD noise spike draws The Echo!
				NoiseService.AddBurst(player, Config.TuneFailNoiseBurst, att.stationPos)
				NoiseService.AddWorldNoise(att.stationPos, Config.TuneFailNoiseBurst, 4.0)
				fireAudioCue({ key = "TuneFailSpike", position = att.stationPos, maxDist = 115, volume = 0.85 })
				local reason = if not inTime then "SIGNAL WINDOW EXPIRED - NOISE SPIKE!" else "FREQUENCY MISALIGNED - NOISE SPIKE!"
				if rem then
					rem:FireClient(player, {
						kind = "Act1TuneResult",
						ok = false,
						stationId = att.stationId,
						message = reason,
					})
				end
				if now > att.expiresAt + 1.5 then
					activeAttempts[player] = nil
					if rem then
						local closeId = att.attemptId
						task.delay(1.2, function()
							rem:FireClient(player, { kind = "Close", attemptId = closeId })
						end)
					end
				end
			end
			return
		end

		-- ACT 2: 4-Tone Signal Routing validation
		if att.kind == "Act2Route" then
			if currentAct ~= 2 then
				activeAttempts[player] = nil
				return
			end
			local routeKey = att.routeKey or ""
			local r = routeStates[routeKey]
			if not r or r.completed then
				activeAttempts[player] = nil
				return
			end
			if typeof(p.sequence) ~= "table" then return end
			local seq = p.sequence :: { any }
			if #seq ~= Config.RoutePatternLength then return end

			local validSet = Config.RouteToneHz
			local matched = true
			local cleanSeq: { string } = {}
			for i = 1, Config.RoutePatternLength do
				local t = seq[i]
				if typeof(t) ~= "string" or validSet[t] == nil then return end
				cleanSeq[i] = t
				if t ~= r.pattern[i] then
					matched = false
				end
			end

			blinkRouterToneKeys(r.relayModel, cleanSeq)

			if matched then
				activeAttempts[player] = nil
				r.completed = true
				relaysDone += 1
				if r.relayModel then
					r.relayModel:SetAttribute("Completed", true)
					setModelVisualState(r.relayModel, Config.Colors.CyanZero, false)
					updateRouterScreenGui(r.relayModel, string.upper(routeKey) .. " CONSOLE B", nil, true)
				end
				if r.panelModel then
					setModelVisualState(r.panelModel, Config.Colors.CyanZero, false)
					updateRouterScreenGui(r.panelModel, string.upper(routeKey) .. " PANEL A", nil, true)
				end
				local isFinalRelay = relaysDone >= Config.RelaysTotal
				local revealShots = {}
				local openDoorFn: (() -> ())? = nil
				if r.doorPart and r.doorPart.Parent then
					local door = r.doorPart
					local doorPos = door.Position
					local pfMod = door:FindFirstChildOfClass("PathfindingModifier")
					if pfMod then pfMod.PassThrough = true end
					door.CanCollide = false
					table.insert(revealShots, { focus = doorPos, dur = 2.8, caption = string.format("%s soundproof door UNLOCKED.", string.upper(routeKey)) })
					openDoorFn = function()
						if not door.Parent then return end
						TweenService:Create(door, TweenInfo.new(1.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
							Position = doorPos + Vector3.new(0, 14, 0),
							Transparency = 0.55,
						}):Play()
						fireAudioCue({ key = "SoundproofDoorUnlock", position = doorPos, maxDist = 110, volume = 0.85 })
					end
				end
				if not isFinalRelay then
					-- Next minigame: the other route's Panel A
					for key, other in pairs(routeStates) do
						if key ~= routeKey and not other.completed and other.panelModel then
							local pivot = other.panelModel:GetPivot().Position
							table.insert(revealShots, {
								focus = pivot,
								dur = 2.6,
								caption = string.format("NEXT: %s Panel A — read the code, route it from Console B.", string.upper(key)),
							})
							break
						end
					end
					if #revealShots > 0 then
						playReveal({ targets = { player }, shots = revealShots, onStart = openDoorFn })
					elseif openDoorFn then
						openDoorFn()
					end
				elseif openDoorFn then
					-- Final relay: the Core seal reveal is the shot; this door just opens
					openDoorFn()
				end
				if r.doorLight then r.doorLight.Color = Config.Colors.CyanZero end
				NoiseService.AddBurst(player, Config.NoiseInteractBurst, att.stationPos)
				fireAudioCue({ key = "TuneLock", position = att.stationPos, maxDist = 90, volume = 0.80 })
				if rem then
					rem:FireClient(player, {
						kind = "Act2RouteResult",
						ok = true,
						stationId = routeKey,
						message = "SIGNAL ROUTED - SOUNDPROOF DOOR OPENED!",
					})
				end

				if relaysDone >= Config.RelaysTotal then
					currentAct = 3
					triggerAct3CoreOpen()
					if onActAdvanceCb then onActAdvanceCb(3) end
					ObjectiveService.Broadcast(Config.Acts[3].radio)
				else
					ObjectiveService.Broadcast(string.format("[DISPATCH] %s Bypass Relay routed (%d/%d). Go through the opened door!", routeKey, relaysDone, Config.RelaysTotal))
				end
			else
				if isSoloMatch then
					-- Solo: soft reset with zero noise spike and keep pattern & attempt open
					att.expiresAt = now + 45.0
					if rem then
						rem:FireClient(player, {
							kind = "Act2RouteResult",
							ok = false,
							softReset = true,
							stationId = routeKey,
							message = "WRONG CODE - RESET. CHECK YOUR ROUTING CODE AND TRY AGAIN.",
						})
					end
				else
					-- Multiplayer: noise spike & rotate pattern so team re-verifies Panel A
					NoiseService.AddBurst(player, Config.RouteFailNoiseBurst, att.stationPos)
					NoiseService.AddWorldNoise(att.stationPos, Config.RouteFailNoiseBurst, 3.5)
					fireAudioCue({ key = "TuneFailSpike", position = att.stationPos, maxDist = 105, volume = 0.82 })
					local newPat, newSum = generateRoutePattern()
					r.pattern = newPat
					r.checksumHz = newSum
					updateRouterScreenGui(r.panelModel, string.upper(routeKey) .. " PANEL A // CODE", newPat, false)
					activeAttempts[player] = nil
					if rem then
						rem:FireClient(player, {
							kind = "Act2RouteResult",
							ok = false,
							softReset = false,
							stationId = routeKey,
							message = "SEQUENCE REJECTED - NOISE SPIKE! RE-CHECK PANEL A",
						})
					end
				end
			end
			return
		end

		-- ACT 3: Simultaneous Phase Alignment Console validation
		if att.kind == "Act3Phase" then
			if currentAct ~= 3 or phaseLockedForever then
				activeAttempts[player] = nil
				return
			end
			if not isFiniteNumber(p.needleValue) then return end
			local val = math.clamp(p.needleValue :: number, 0, 100)
			local inTime = (elapsed >= Config.PhaseMinSolveSec) and (now <= att.expiresAt + 1.5)
			local aligned = math.abs(val - (att.targetZoneCenter or 50)) <= (att.targetZoneTol or Config.PhaseAlignTol)

			if inTime and aligned then
				activeAttempts[player] = nil
				local holdWindow = if isSoloMatch then Config.PhaseHoldWindowSolo else Config.PhaseHoldWindowCoop
				phasePrimedUntil[att.stationId] = now + holdWindow
				setModelVisualState(att.stationModel, Config.Colors.CyanZero, true)
				NoiseService.AddBurst(player, Config.NoiseInteractBurst + 8, att.stationPos)
				fireAudioCue({ key = "TuneLock", position = att.stationPos, maxDist = 100, volume = 0.85 })

				local primedCount = getPrimedCountAndMap()
				phaseDone = primedCount

				if rem then
					rem:FireClient(player, {
						kind = "Act3PhaseResult",
						ok = true,
						stationId = att.stationId,
						message = string.format("CONSOLE PRIMED (%ds HOLD)", math.floor(holdWindow)),
					})
				end

				if primedCount >= Config.PhasePanelsTotal then
					unlockEmergencyExit()
				else
					ObjectiveService.Broadcast(string.format("[ALERT] %s PRIMED (%d/%d)! Align remaining consoles within %ds!", att.stationId, primedCount, Config.PhasePanelsTotal, math.floor(holdWindow)))
				end
			else
				NoiseService.AddBurst(player, Config.PhaseFailNoiseBurst, att.stationPos)
				NoiseService.AddWorldNoise(att.stationPos, Config.PhaseFailNoiseBurst, 3.5)
				fireAudioCue({ key = "TuneFailSpike", position = att.stationPos, maxDist = 110, volume = 0.85 })
				local expired = now > att.expiresAt + 1.5
				if rem then
					rem:FireClient(player, {
						kind = "Act3PhaseResult",
						ok = false,
						stationId = att.stationId,
						message = if expired then "SIGNAL WINDOW EXPIRED - NOISE SPIKE!" else "PHASE SLIP - NOISE SPIKE!",
					})
				end
				if expired then
					-- Stale attempt: clear it so the console can be re-opened instead of slipping forever
					activeAttempts[player] = nil
					if rem then
						local closeId = att.attemptId
						task.delay(1.2, function()
							rem:FireClient(player, { kind = "Close", attemptId = closeId })
						end)
					end
				end
			end
			return
		end
	end
end

local function checkAllAliveExtracted()
	local aliveCount = 0
	local extractedCount = 0
	for _, p in ipairs(Players:GetPlayers()) do
		if p:GetAttribute("Alive") == true then
			aliveCount += 1
			if extractedPlayers[p] then
				extractedCount += 1
			end
		end
	end
	if aliveCount > 0 and extractedCount >= aliveCount then
		if onMatchWinCb then
			onMatchWinCb(logsFoundCount >= Config.AudioLogsTotal)
		end
	end
end

function ObjectiveService.CheckExtractionAfterCasualty()
	if currentAct == 3 and exitUnlocked then
		checkAllAliveExtracted()
	end
end

-- Studio-only diagnostic / playtest helper (never usable in live servers)
function ObjectiveService.GetStudioTestInfo(player: Player): { [string]: any }?
	if not RunService:IsStudio() then return nil end
	local att = activeAttempts[player]
	local routesOut: { [string]: any } = {}
	for k, r in pairs(routeStates) do
		routesOut[k] = {
			pattern = r.pattern,
			checksumHz = r.checksumHz,
			completed = r.completed,
			panelPos = if (r.panelModel and r.panelModel.PrimaryPart) then r.panelModel.PrimaryPart.Position else nil,
			relayPos = if (r.relayModel and r.relayModel.PrimaryPart) then r.relayModel.PrimaryPart.Position else nil,
		}
	end
	return {
		act = currentAct,
		isSolo = isSoloMatch,
		dampenersDone = dampenersDone,
		relaysDone = relaysDone,
		phaseDone = phaseDone,
		exitUnlocked = exitUnlocked,
		attempt = if att then {
			attemptId = att.attemptId,
			kind = att.kind,
			stationId = att.stationId,
			targetFreq = att.targetFreq,
			targetPhase = att.targetPhase,
			targetZoneCenter = att.targetZoneCenter,
		} else nil,
		routes = routesOut,
		blastDoors = {
			CoreNorth = if blastDoors.CoreNorth then blastDoors.CoreNorth.closedPos else nil,
			ExitThreshold = if blastDoors.ExitThreshold then blastDoors.ExitThreshold.closedPos else nil,
		},
	}
end

function ObjectiveService.BindMap(mapFolder: Instance, soloMode: boolean?)
	ObjectiveService.Cleanup()
	activeRunToken += 1
	mapRef = mapFolder
	currentAct = 1
	isSoloMatch = (soloMode == true)
	dampenersDone = 0
	relaysDone = 0
	phaseDone = 0
	phaseLockedForever = false
	exitUnlocked = false
	escapeTimer = 0
	logsFoundCount = 0
	table.clear(collectedLogIds)
	table.clear(extractedPlayers)
	table.clear(activeAttempts)
	table.clear(dampenerModels)
	table.clear(routeStates)
	table.clear(phasePanelModels)
	table.clear(phasePrimedUntil)
	table.clear(blastDoors)
	table.clear(rescueCrateClaimed)

	local inter = mapFolder:FindFirstChild("Interactive")
	if not inter then return end

	-- Bind Act 1 Dampeners -> open server-validated TuningMinigame
	local dampeners = inter:FindFirstChild("Dampeners")
	if dampeners then
		for _, m in ipairs(dampeners:GetChildren()) do
			if m:IsA("Model") and m.PrimaryPart then
				local sid = m.Name
				dampenerModels[sid] = m
				m:SetAttribute("Completed", false)
				local pp = m.PrimaryPart:FindFirstChildOfClass("ProximityPrompt")
				if pp then
					local baseName = if pp.ObjectText ~= "" then string.gsub(pp.ObjectText, "%s+—.*$", "") else "Acoustic Dampener"
					pp.ObjectText = baseName .. " — Tune frequency"
					pp.ActionText = "Tune Frequency"
					pp.HoldDuration = Config.DampenerHoldDuration
					pp.Enabled = true
					table.insert(connections, pp.Triggered:Connect(function(player: Player)
						ObjectiveService.StartDampenerTuning(player, sid)
					end))
				end
			end
		end
	end

	-- Bind Act 2 Relays (Console B) -> open server-validated 4-tone Signal Routing console
	local relays = inter:FindFirstChild("Relays")
	if relays then
		for _, m in ipairs(relays:GetChildren()) do
			if m:IsA("Model") and m.PrimaryPart then
				m:SetAttribute("Completed", false)
				local routeKey = if m.Name == "RZ_PH_Relay_01" then "West" else "East"
				local pp = m.PrimaryPart:FindFirstChildOfClass("ProximityPrompt")
				if pp then
					pp.ObjectText = routeKey .. " Routing Console B — Enter pattern"
					pp.ActionText = "Enter 4-Tone Pattern"
					pp.Enabled = false
					pp.HoldDuration = Config.RelayHoldDuration
					table.insert(connections, pp.Triggered:Connect(function(player: Player)
						ObjectiveService.StartAct2RoutingConsole(player, routeKey)
					end))
				end
			end
		end
	end

	-- Bind Act 3 Core Phase Panels -> open server-validated Phase Alignment console
	local coreSys = inter:FindFirstChild("CoreSystem")
	if coreSys then
		for _, m in ipairs(coreSys:GetChildren()) do
			if m:IsA("Model") and string.sub(m.Name, 1, 16) == "RZ_PH_PhasePanel" and m.PrimaryPart then
				local sid = m.Name
				phasePanelModels[sid] = m
				phasePrimedUntil[sid] = 0
				m:SetAttribute("Completed", false)
				local pp = m.PrimaryPart:FindFirstChildOfClass("ProximityPrompt")
				if pp then
					local baseName = if pp.ObjectText ~= "" then string.gsub(pp.ObjectText, "%s+—.*$", "") else "Core Phase Console"
					pp.ObjectText = baseName .. " — Align phase"
					pp.ActionText = "Align Phase"
					pp.HoldDuration = Config.PhaseHoldDuration
					pp.Enabled = false
					table.insert(connections, pp.Triggered:Connect(function(player: Player)
						ObjectiveService.StartAct3PhaseAlign(player, sid)
					end))
				end
			end
		end
	end

	-- Bind Audio Logs
	local logsFolder = inter:FindFirstChild("AudioLogs")
	if logsFolder then
		for _, m in ipairs(logsFolder:GetChildren()) do
			if m:IsA("Model") and m.PrimaryPart then
				m:SetAttribute("Collected", false)
				local pp = m.PrimaryPart:FindFirstChildOfClass("ProximityPrompt")
				if pp then
					pp.Enabled = true
					table.insert(connections, pp.Triggered:Connect(function(player: Player)
						if m:GetAttribute("Collected") == true then return end
						if player:GetAttribute("Alive") ~= true then return end
						local logId = tostring(m:GetAttribute("LogId") or "")
						if logId == "" or collectedLogIds[logId] then return end
						m:SetAttribute("Collected", true)
						collectedLogIds[logId] = true
						logsFoundCount += 1
						pp.Enabled = false
						local recVisual = m:FindFirstChild("RZ_Visual")
						if recVisual then
							for _, vp in ipairs(recVisual:GetDescendants()) do
								if vp:IsA("BasePart") then vp.Transparency = 1 end
							end
							local logLight = m.PrimaryPart:FindFirstChildOfClass("PointLight")
							if logLight then logLight.Enabled = false end
						else
							m.PrimaryPart.Transparency = 0.85
						end

						local logMeta = nil
						for _, entry in ipairs(Config.AudioLogs) do
							if entry.id == logId then
								logMeta = entry
								break
							end
						end

						for _, p in ipairs(Players:GetPlayers()) do
							if p:GetAttribute("InMatch") == true then
								DataService.UnlockTape(p, logId)
							end
						end

						WorldSfxRemote:FireAllClients({
							soundName = "StaticBurst",
							position = m.PrimaryPart.Position,
							maxDist = 50,
							volume = 0.65,
						})

						if logMeta then
							AudioLogCollectedRemote:FireAllClients({
								logId = logMeta.id,
								title = logMeta.title,
								transcript = logMeta.transcript,
								totalFound = logsFoundCount,
							})
						end
						ObjectiveService.Broadcast(string.format("[ARCHIVE] Recovered %s (%d/%d).", if logMeta then logMeta.title else logId, logsFoundCount, Config.AudioLogsTotal))
					end))
				end
			end
		end
	end

	-- Extraction zone watcher
	local token = activeRunToken
	task.spawn(function()
		while activeRunToken == token do
			task.wait(0.3)
			if not exitUnlocked or not mapRef then continue end
			local zones = mapRef:FindFirstChild("Zones")
			local exitZone = if zones then zones:FindFirstChild("EmergencyExitZone") else nil
			if not (exitZone and exitZone:IsA("BasePart")) then continue end

			for _, player in ipairs(Players:GetPlayers()) do
				if player:GetAttribute("Alive") == true and not extractedPlayers[player] then
					local pPos = getPlayerPos(player)
					if pPos then
						local localPos = exitZone.CFrame:PointToObjectSpace(pPos)
						local half = exitZone.Size * 0.5
						if math.abs(localPos.X) <= half.X and math.abs(localPos.Y) <= half.Y and math.abs(localPos.Z) <= half.Z then
							extractedPlayers[player] = true
							player:SetAttribute("Extracted", true)
							checkAllAliveExtracted()
						end
					end
				end
			end
		end
	end)

	ObjectiveService.Broadcast(Config.Acts[1].radio)
end

function ObjectiveService.Cleanup()
	activeRunToken += 1
	for _, conn in ipairs(connections) do
		conn:Disconnect()
	end
	table.clear(connections)
	table.clear(activeAttempts)
	table.clear(phasePrimedUntil)
	table.clear(blastDoors)
	table.clear(routeStates)
	currentAct = 0
	phaseLockedForever = false
	exitUnlocked = false
	escapeTimer = 0
	Shared:SetAttribute("EscapeTimer", 0)
end

return ObjectiveService