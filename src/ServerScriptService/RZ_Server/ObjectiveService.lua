--!strict
-- ServerScriptService.RZ_Server.ObjectiveService
-- Expanded Multi-Stage Server-Authoritative Objectives (40-60 min Solo 1P + Co-op 2-6P):
-- Act 1: Harmonic Fuse Restoration (3 fuses) + 5 Acoustic Dampeners with 3-Band Frequency/Phase Calibration & Drift
-- Act 2: 3 Bypass Relays (West, East, Archive Core Override + Keycard) with Panel A Mimic Spoof Filter + 5/6-Tone Entry + Mimic Handshake
-- Act 3: 2 West Substation Breakers + 4 Sequence Clue Terminals + 4 Ordered 3-Hit Phase Consoles + Central Core Purge + Blast Doors + Extraction

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local UiTheme = require(Shared:WaitForChild("UiTheme"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local ObjectiveStateRemote = Remotes:WaitForChild("ObjectiveState") :: RemoteEvent
local AudioLogCollectedRemote = Remotes:WaitForChild("AudioLogCollected") :: RemoteEvent
local WorldSfxRemote = Remotes:WaitForChild("WorldSfx") :: RemoteEvent

local NoiseService = require(script.Parent:WaitForChild("NoiseService"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local HideService = require(script.Parent:WaitForChild("HideService"))

local ObjectiveService = {}

local ChallengeRemote: RemoteEvent? = nil
local AudioCueRemote: RemoteEvent? = nil

type HandshakePulse = {
	tone: string,
	hzText: string,
	telemetry: string,
	isMimic: boolean,
}

type ActiveAttempt = {
	attemptId: number,
	kind: "Act1Tune" | "Act2PatternFilter" | "Act2Route" | "Act3Breaker" | "Act3Phase" | "Act3CorePurge",
	stationId: string,
	stationModel: Model,
	stationPos: Vector3,
	issuedAt: number,
	expiresAt: number,
	graceUsed: boolean?,
	-- Act 1 multi-band + deterministic drift
	bandIndex: number?,
	bandsTotal: number?,
	bandStartedAt: number?,
	targetFreq: number?,
	targetPhase: number?,
	tolFreq: number?,
	tolPhase: number?,
	driftFreqAmp: number?,
	driftPhaseAmp: number?,
	driftRate: number?,
	-- Act 2 routing & handshake
	routeKey: string?,
	routeStage: ("Sequence" | "Handshake")?,
	handshakePulses: { HandshakePulse }?,
	handshakeIndex: number?,
	-- Act 3 multi-hit needle (Breaker, Phase, CorePurge)
	hitIndex: number?,
	hitsRequired: number?,
	targetZoneCenter: number?,
	targetZoneTol: number?,
	needleSpeed: number?,
}

type RouteState = {
	key: string,
	panelModel: Model?,
	doorPart: BasePart?,
	doorLight: PointLight?,
	relayModel: Model?,
	pattern: { string },
	decoyPattern: { string },
	realChannel: number, -- 1 or 2
	realTelemetry: string,
	mimicTelemetry: string,
	patternLen: number,
	handshakeCount: number,
	checksumHz: number,
	requiresOverrideKey: boolean,
	verifiedBy: { [Player]: boolean },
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
local playerAliveConns: { [Player]: RBXScriptConnection } = {}
local mapRef: Instance? = nil
local currentAct = 0
local isSoloMatch = false
local dampenersDone = 0
local fusesInstalled = 0
local relaysDone = 0
local archiveKeyInstalled = false
local subBreakersDone = 0
local phaseDone = 0
local corePurgeReady = false
local corePurged = false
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
local fuseModels: { [string]: Model } = {}
local fuseCarriedBy: { [string]: Player? } = {}
local fuseConsumed: { [string]: boolean } = {}
local overrideKeyModel: Model? = nil
local overrideKeyCarriedBy: Player? = nil
local routeStates: { [string]: RouteState } = {}
local subBreakerModels: { [string]: Model } = {}
local clueTerminalModels: { [number]: Model } = {}
local phasePanelModels: { [string]: Model } = {}
local coreConsoleModel: Model? = nil
local phaseOrder: { string } = {}
local discoveredClues: { [number]: boolean } = {}
local phasePrimedUntil: { [string]: number } = {}
local phaseLockedForever = false
local blastDoors: { [string]: BlastDoorState } = {}
local rescueCrateClaimed: { [Player]: boolean } = {}

local onActAdvanceCb: ((number) -> ())? = nil
local onRevealCb: ((any) -> ())? = nil
local onMatchWinCb: ((boolean) -> ())? = nil
local onMatchTimeoutCb: (() -> ())? = nil

local MIMIC_TELEMETRY_TELLS = {
	"CARRIER: -0.0 Hz (INVERTED) | PHASE: 180 deg ECHO",
	"CARRIER: -4.2 Hz (NEGATIVE) | BIOSIG: DUPLICATE",
	"CHECKSUM MISMATCH | VOICEPRINT: CORRUPTED ECHO",
	"CARRIER: 0.0 Hz NULL | PHASE: INVERTED STANDING WAVE",
}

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

local function computePatternChecksum(pat: { string }): number
	local sumHz = 0
	for _, tone in ipairs(pat) do
		sumHz += Config.RouteToneHz[tone] or 0
	end
	return math.floor(sumHz * 10 + 0.5) / 10
end

local function generateRoutePattern(len: number?, avoidPat: { string }?): ({ string }, number)
	local count = len or Config.RoutePatternLength
	local tones = Config.RouteTones
	local pat: { string } = {}
	for attempt = 1, 8 do
		table.clear(pat)
		for i = 1, count do
			pat[i] = tones[math.random(1, #tones)]
		end
		if not avoidPat or #avoidPat ~= count then
			break
		end
		local same = true
		for i = 1, count do
			if pat[i] ~= avoidPat[i] then
				same = false
				break
			end
		end
		if not same then break end
	end
	return pat, computePatternChecksum(pat)
end

local function generateHandshakePulses(count: number): { HandshakePulse }
	local pulses: { HandshakePulse } = {}
	local mimicCount = 0
	local realCount = 0
	for i = 1, count do
		local isMimic = (math.random() < 0.48)
		if i == count then
			if mimicCount == 0 then isMimic = true
			elseif realCount == 0 then isMimic = false end
		end
		if isMimic then mimicCount += 1 else realCount += 1 end
		local tone = Config.RouteTones[math.random(1, #Config.RouteTones)]
		local baseHz = Config.RouteToneHz[tone] or 4.2
		if isMimic then
			local fakeHz = if math.random() < 0.5 then "-0.0 Hz" else string.format("-%.1f Hz", math.max(1.2, baseHz))
			local tell = if math.random() < 0.5 then "PHASE: 180 deg ECHO (SPOOF)" else "BIOSIG: DUPLICATE VOICEPRINT"
			pulses[i] = {
				tone = tone,
				hzText = fakeHz,
				telemetry = tell,
				isMimic = true,
			}
		else
			local hzVal = math.max(1.4, baseHz)
			pulses[i] = {
				tone = tone,
				hzText = string.format("+%.1f Hz", hzVal),
				telemetry = "PHASE: 0 deg SYNC | CARRIER VALID",
				isMimic = false,
			}
		end
	end
	return pulses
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

local function setItemModelVisible(model: Model?, visible: boolean, promptEnabled: boolean?)
	if not model or not model.Parent then return end
	for _, desc in ipairs(model:GetDescendants()) do
		if desc:IsA("BasePart") then
			local baseT = desc:GetAttribute("RZ_BaseT")
			desc.Transparency = if visible then (if typeof(baseT) == "number" then baseT else 0) else 1
			desc.CanCollide = visible and (desc == model.PrimaryPart)
			desc.CanQuery = visible
		elseif desc:IsA("PointLight") then
			desc.Enabled = visible
		elseif desc:IsA("ProximityPrompt") and promptEnabled ~= nil then
			desc.Enabled = promptEnabled
		end
	end
end

local function returnPlayerCarriedItems(player: Player)
	local carriedFuse = tostring(player:GetAttribute("CarryingFuse") or "")
	if carriedFuse ~= "" then
		player:SetAttribute("CarryingFuse", "")
		if fuseCarriedBy[carriedFuse] == player then
			fuseCarriedBy[carriedFuse] = nil
			if not fuseConsumed[carriedFuse] and currentAct == 1 then
				setItemModelVisible(fuseModels[carriedFuse], true, true)
			end
		end
	end
	if player:GetAttribute("CarryingOverrideKey") == true then
		player:SetAttribute("CarryingOverrideKey", false)
		if overrideKeyCarriedBy == player then
			overrideKeyCarriedBy = nil
			if not archiveKeyInstalled and currentAct == 2 then
				setItemModelVisible(overrideKeyModel, true, true)
			end
		end
	end
end

function ObjectiveService.UnregisterPlayer(player: Player)
	returnPlayerCarriedItems(player)
	if playerAliveConns[player] then
		playerAliveConns[player]:Disconnect()
		playerAliveConns[player] = nil
	end
	activeAttempts[player] = nil
	rateBuckets[player] = nil
	rescueCrateClaimed[player] = nil
	extractedPlayers[player] = nil
end

local function watchPlayerCarrier(player: Player)
	if playerAliveConns[player] then
		playerAliveConns[player]:Disconnect()
	end
	playerAliveConns[player] = player:GetAttributeChangedSignal("Alive"):Connect(function()
		if player:GetAttribute("Alive") ~= true then
			returnPlayerCarriedItems(player)
		end
	end)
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

local function getNextRequiredPhaseIndex(): number?
	if phaseLockedForever then return nil end
	local now = os.clock()
	for i, sid in ipairs(phaseOrder) do
		if (phasePrimedUntil[sid] or 0) <= now then
			return i
		end
	end
	return nil
end

local function syncAct3SharedAttributes()
	local nextIdx = getNextRequiredPhaseIndex()
	local nextStation = if nextIdx then phaseOrder[nextIdx] else ""
	Shared:SetAttribute("Act3SubBreakersDone", subBreakersDone)
	Shared:SetAttribute("Act3CorePurgeReady", corePurgeReady)
	Shared:SetAttribute("Act3NextPhase", nextStation)
	local knownClues = 0
	for i = 1, Config.PhaseCluesTotal do
		if discoveredClues[i] then knownClues += 1 end
	end
	Shared:SetAttribute("Act3CluesFound", knownClues)
end

local function getPhaseOrderKnownList(): { string }
	local out: { string } = {}
	for i = 1, Config.PhasePanelsTotal do
		if discoveredClues[i] and phaseOrder[i] then
			out[i] = Config.PhaseStationShortLabels[phaseOrder[i]] or phaseOrder[i]
		else
			out[i] = "???"
		end
	end
	return out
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

	local cluesFound = 0
	for i = 1, Config.PhaseCluesTotal do
		if discoveredClues[i] then cluesFound += 1 end
	end

	if currentAct == 1 then
		objText = string.format(
			"Calibrate %d Dampeners (%d/%d) | Fuses (%d/%d)",
			Config.DampenersTotal, dampenersDone, Config.DampenersTotal, fusesInstalled, Config.FuseCellsTotal
		)
	elseif currentAct == 2 then
		local keyTag = if archiveKeyInstalled then "KEY OK" else "FIND KEY"
		objText = string.format(
			"Purge Mimics & Route Relays (%d/%d) | Archive %s",
			relaysDone, Config.RelaysTotal, keyTag
		)
	elseif currentAct == 3 then
		if exitUnlocked then
			objText = "EVACUATE: Seal Blast Doors & reach the Emergency Exit East!"
		elseif corePurgeReady then
			objText = "FINAL STEP: Activate Central Core Console for Zero-Point Purge!"
		elseif subBreakersDone < Config.SubBreakersTotal then
			objText = string.format(
				"Restore West Substation Breakers (%d/%d) | Clues (%d/%d)",
				subBreakersDone, Config.SubBreakersTotal, cluesFound, Config.PhaseCluesTotal
			)
		else
			objText = string.format(
				"Prime 4 Phase Consoles IN ORDER (%d/%d) | Clues (%d/%d)",
				primedCount, Config.PhasePanelsTotal, cluesFound, Config.PhaseCluesTotal
			)
		end
	end

	return {
		act = currentAct,
		title = actMeta.title,
		subtitle = actMeta.subtitle,
		objectiveText = objText,
		dampenersDone = dampenersDone,
		dampenersTotal = Config.DampenersTotal,
		fusesInstalled = fusesInstalled,
		fusesTotal = Config.FuseCellsTotal,
		relaysDone = relaysDone,
		relaysTotal = Config.RelaysTotal,
		archiveKeyInstalled = archiveKeyInstalled,
		subBreakersDone = subBreakersDone,
		subBreakersTotal = Config.SubBreakersTotal,
		cluesFound = cluesFound,
		cluesTotal = Config.PhaseCluesTotal,
		phaseOrderKnown = getPhaseOrderKnownList(),
		phaseDone = if corePurgeReady or exitUnlocked then Config.PhasePanelsTotal else primedCount,
		phaseTotal = Config.PhasePanelsTotal,
		phasePrimedRemaining = primedMap,
		corePurgeReady = corePurgeReady,
		blastDoorCooldowns = bdCooldowns,
		escapeTimer = math.max(0, math.ceil(escapeTimer)),
		exitUnlocked = exitUnlocked,
		logsFound = logsFoundCount,
		logsTotal = Config.AudioLogsTotal,
		radioMessage = radioMsg,
	}
end

function ObjectiveService.Broadcast(radioMsg: string?)
	syncAct3SharedAttributes()
	ObjectiveStateRemote:FireAllClients(ObjectiveService.GetPayload(radioMsg))
end

local function setModelVisualState(model: Model?, color: Color3, promptEnabled: boolean?)
	if not model then return end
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

-- === ACT 1: Fuse Restoration & 3-Band Dampener Calibration (with Deterministic Drift) ===
local function computeDriftedTarget(att: ActiveAttempt, now: number): (number, number)
	local baseFreq = att.targetFreq or 5.0
	local basePhase = att.targetPhase or 180
	local ampF = att.driftFreqAmp or 0
	local ampP = att.driftPhaseAmp or 0
	local rate = att.driftRate or 0
	local t = math.max(0, now - (att.bandStartedAt or att.issuedAt))
	local curFreq = math.clamp(baseFreq + ampF * math.sin(t * rate), Config.TuneFreqMin, Config.TuneFreqMax)
	local curPhase = (basePhase + ampP * math.sin(t * rate * 0.85)) % 360
	if curPhase < 0 then curPhase += 360 end
	return curFreq, curPhase
end

local function rollBandParams(bandIdx: number): (number, number, number, number, number, number, number)
	local range = Config.TuneBandRanges[bandIdx] or { 2.0, 8.0 }
	local minF, maxF = range[1], range[2]
	local baseFreq = math.floor((minF + math.random() * (maxF - minF)) * 10 + 0.5) / 10
	local basePhase = math.random(6, 66) * 5 -- 30..330 deg
	local tolFreq = Config.TuneBandFreqTol[bandIdx] or Config.TuneFreqTol
	local tolPhase = Config.TuneBandPhaseTol[bandIdx] or Config.TunePhaseTol
	local driftF = Config.TuneDriftFreqAmp[bandIdx] or 0
	local driftP = Config.TuneDriftPhaseAmp[bandIdx] or 0
	local driftRate = if isSoloMatch
		then (Config.TuneDriftRateSolo[bandIdx] or 0)
		else (Config.TuneDriftRateCoop[bandIdx] or 0)
	return baseFreq, basePhase, tolFreq, tolPhase, driftF, driftP, driftRate
end

local function updateDampenerPrompt(model: Model)
	local prim = model.PrimaryPart
	local pp = if prim then prim:FindFirstChildOfClass("ProximityPrompt") else nil
	if not pp then return end
	local baseName = tostring(model:GetAttribute("BasePromptName") or "Acoustic Dampener")
	if model:GetAttribute("Completed") == true then
		pp.Enabled = false
		return
	end
	if model:GetAttribute("Powered") ~= true then
		pp.ObjectText = baseName .. " (OFFLINE - Needs Fuse Cell)"
		pp.ActionText = "Install Harmonic Fuse"
		pp.Enabled = true
	else
		local doneBands = tonumber(model:GetAttribute("BandsCompleted")) or 0
		pp.ObjectText = string.format("%s (Band %d/%d)", baseName, math.min(Config.DampenerBandsPerStation, doneBands + 1), Config.DampenerBandsPerStation)
		pp.ActionText = "Tune Frequency"
		pp.Enabled = true
	end
end

function ObjectiveService.PickupFuseCell(player: Player, fuseId: string): boolean
	if currentAct ~= 1 then return false end
	if player:GetAttribute("Alive") ~= true or player:GetAttribute("Hidden") == true then return false end
	if not checkRate(player, "PickupFuse", 0.35) then return false end
	local model = fuseModels[fuseId]
	if not (model and model.PrimaryPart) then return false end
	if fuseConsumed[fuseId] or fuseCarriedBy[fuseId] ~= nil then return false end
	if tostring(player:GetAttribute("CarryingFuse") or "") ~= "" then
		ObjectiveService.Broadcast(string.format("[DISPATCH] %s is already carrying a Harmonic Fuse Cell. Insert it into an offline (red) Dampener first.", player.DisplayName))
		return false
	end
	local pPos = getPlayerPos(player)
	if not pPos or (pPos - model.PrimaryPart.Position).Magnitude > Config.TuneInteractMaxDist then
		return false
	end

	fuseCarriedBy[fuseId] = player
	player:SetAttribute("CarryingFuse", fuseId)
	setItemModelVisible(model, false, false)
	watchPlayerCarrier(player)
	fireAudioCue({ key = "TuneLock", position = model.PrimaryPart.Position, maxDist = 55, volume = 0.65, pitch = 1.1 }, player)
	ObjectiveService.Broadcast(string.format("[DISPATCH] %s picked up a Harmonic Fuse Cell. Carry it to an offline (red) Acoustic Dampener!", player.DisplayName))
	return true
end

function ObjectiveService.InstallFuseOnDampener(player: Player, stationId: string): boolean
	if currentAct ~= 1 then return false end
	if player:GetAttribute("Alive") ~= true or player:GetAttribute("Hidden") == true then return false end
	if not checkRate(player, "InstallFuse", 0.35) then return false end
	local model = dampenerModels[stationId]
	if not (model and model.PrimaryPart) then return false end
	if model:GetAttribute("Powered") == true then return false end

	local pPos = getPlayerPos(player)
	if not pPos or (pPos - model.PrimaryPart.Position).Magnitude > Config.TuneInteractMaxDist then
		return false
	end

	local carriedFuse = tostring(player:GetAttribute("CarryingFuse") or "")
	if carriedFuse == "" or fuseCarriedBy[carriedFuse] ~= player then
		fireAudioCue({ key = "TuneFailSpike", position = model.PrimaryPart.Position, maxDist = 45, volume = 0.5, pitch = 0.8 }, player)
		ObjectiveService.Broadcast("[DISPATCH] Dampener offline! Recover a Harmonic Fuse Cell from NW Workshop, NE Admin Offices, or Flooded Storage. Follow [T] Tuner.")
		return false
	end

	-- Consume fuse and power dampener
	fuseConsumed[carriedFuse] = true
	fuseCarriedBy[carriedFuse] = nil
	player:SetAttribute("CarryingFuse", "")
	model:SetAttribute("Powered", true)
	fusesInstalled += 1
	setModelVisualState(model, Config.Colors.WarnAmber, true)
	updateDampenerPrompt(model)
	NoiseService.AddBurst(player, 20, model.PrimaryPart.Position)
	fireAudioCue({ key = "TuneLock", position = model.PrimaryPart.Position, maxDist = 85, volume = 0.8, pitch = 0.95 })
	ObjectiveService.Broadcast(string.format("[DISPATCH] %s restored power to %s (%d/%d fuses). Ready for 3-band calibration!", player.DisplayName, model.Name, fusesInstalled, Config.FuseCellsTotal))
	return true
end

function ObjectiveService.StartDampenerTuning(player: Player, stationId: string): boolean
	if currentAct ~= 1 then return false end
	if player:GetAttribute("Alive") ~= true or player:GetAttribute("Hidden") == true then return false end
	local model = dampenerModels[stationId]
	if not (model and model.PrimaryPart) then return false end
	if model:GetAttribute("Completed") == true then return false end

	if model:GetAttribute("Powered") ~= true then
		return ObjectiveService.InstallFuseOnDampener(player, stationId)
	end

	local pPos = getPlayerPos(player)
	if not pPos or (pPos - model.PrimaryPart.Position).Magnitude > Config.TuneInteractMaxDist then
		return false
	end

	local doneBands = tonumber(model:GetAttribute("BandsCompleted")) or 0
	local bandIdx = math.clamp(doneBands + 1, 1, Config.DampenerBandsPerStation)
	local baseFreq, basePhase, tolFreq, tolPhase, driftF, driftP, driftRate = rollBandParams(bandIdx)
	local windowSec = if isSoloMatch then Config.TuneWindowSolo else Config.TuneWindowCoop
	local now = os.clock()

	nextAttemptId += 1
	local aid = nextAttemptId

	activeAttempts[player] = {
		attemptId = aid,
		kind = "Act1Tune",
		stationId = stationId,
		stationModel = model,
		stationPos = model.PrimaryPart.Position,
		issuedAt = now,
		expiresAt = now + windowSec,
		bandIndex = bandIdx,
		bandsTotal = Config.DampenerBandsPerStation,
		bandStartedAt = now,
		targetFreq = baseFreq,
		targetPhase = basePhase,
		tolFreq = tolFreq,
		tolPhase = tolPhase,
		driftFreqAmp = driftF,
		driftPhaseAmp = driftP,
		driftRate = driftRate,
	}

	local rem = getChallengeRemote()
	if rem then
		rem:FireClient(player, {
			kind = "Act1TuneStart",
			attemptId = aid,
			stationId = stationId,
			stationName = model.Name,
			isSolo = isSoloMatch,
			bandIndex = bandIdx,
			bandsTotal = Config.DampenerBandsPerStation,
			bandName = Config.TuneBandNames[bandIdx] or ("BAND " .. tostring(bandIdx)),
			targetFreq = baseFreq,
			targetPhase = basePhase,
			tolFreq = tolFreq,
			tolPhase = tolPhase,
			driftFreqAmp = driftF,
			driftPhaseAmp = driftP,
			driftRate = driftRate,
			windowSec = windowSec,
		})
	end
	return true
end

-- === ACT 2: Split-Team Signal Routing + Mimic Spoof Filter + Archive Override Keycard ===
local function getToneColor(tone: string): Color3
	if Config.RouteToneColors and Config.RouteToneColors[tone] then
		return Config.RouteToneColors[tone]
	end
	return Config.Colors.CyanZero
end

local function updateRouterScreenGui(model: Model?, headerText: string, pattern: { string }?, unlocked: boolean?, statusText: string?)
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
	sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	sg.Parent = screen

	local P = UiTheme.Palette
	local cleanHeader = string.gsub(headerText, "\226\128\148", ":")
	local cleanStatus = if statusText ~= nil then string.gsub(statusText, "\226\128\148", ":") else nil
	local isAlertStatus = (not unlocked) and cleanStatus ~= nil and (string.find(cleanStatus, "ROTATED") ~= nil or string.find(cleanStatus, "LOCKED") ~= nil)

	local bg = Instance.new("Frame")
	bg.Name = "Root"
	bg.Size = UDim2.fromScale(1, 1)
	bg.BorderSizePixel = 0
	bg.Parent = sg
	UiTheme.ApplyPanel(bg, {
		bg = P.Bg,
		cornerRadius = 0,
		strokeColor = if unlocked then P.Signal elseif isAlertStatus then P.Danger else P.Stroke,
		strokeThickness = 1,
		transparency = 0,
	})

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 10)
	pad.PaddingRight = UDim.new(0, 10)
	pad.PaddingTop = UDim.new(0, 8)
	pad.PaddingBottom = UDim.new(0, 8)
	pad.Parent = bg

	local hdr = Instance.new("TextLabel")
	hdr.Name = "Header"
	hdr.Size = UDim2.new(1, 0, 0.25, 0)
	hdr.BackgroundTransparency = 1
	hdr.FontFace = UiTheme.FontFaces.Mono
	hdr.Text = string.upper(cleanHeader)
	hdr.TextColor3 = if unlocked then P.Signal else P.Bone
	hdr.TextScaled = true
	hdr.TextTruncate = Enum.TextTruncate.AtEnd
	hdr.TextXAlignment = Enum.TextXAlignment.Center
	hdr.TextYAlignment = Enum.TextYAlignment.Center
	hdr.ZIndex = 3
	hdr.Parent = bg
	local hdrLimit = Instance.new("UITextSizeConstraint")
	hdrLimit.MinTextSize = 14
	hdrLimit.MaxTextSize = 42
	hdrLimit.Parent = hdr

	local divider = Instance.new("Frame")
	divider.Name = "HeaderDivider"
	divider.Position = UDim2.fromScale(0, 0.28)
	divider.Size = UDim2.new(1, 0, 0, 1)
	divider.BackgroundColor3 = if unlocked then P.Signal elseif isAlertStatus then P.Danger else P.Stroke
	divider.BackgroundTransparency = 0
	divider.BorderSizePixel = 0
	divider.ZIndex = 3
	divider.Parent = bg

	if unlocked then
		local okLbl = Instance.new("TextLabel")
		okLbl.Name = "UnlockedLabel"
		okLbl.Position = UDim2.fromScale(0, 0.34)
		okLbl.Size = UDim2.fromScale(1, 0.62)
		okLbl.BackgroundColor3 = P.Panel
		okLbl.BorderSizePixel = 0
		okLbl.FontFace = UiTheme.FontFaces.Mono
		okLbl.Text = string.upper(cleanStatus or "SIGNAL ROUTED")
		okLbl.TextColor3 = P.Signal
		okLbl.TextScaled = true
		okLbl.TextWrapped = true
		okLbl.ZIndex = 3
		okLbl.Parent = bg
		local okCorner = Instance.new("UICorner")
		okCorner.CornerRadius = UDim.new(0, 2)
		okCorner.Parent = okLbl
		local okStroke = Instance.new("UIStroke")
		okStroke.Color = P.Signal
		okStroke.Thickness = 1
		okStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		okStroke.Parent = okLbl
		local okPad = Instance.new("UIPadding")
		okPad.PaddingLeft = UDim.new(0, 10)
		okPad.PaddingRight = UDim.new(0, 10)
		okPad.PaddingTop = UDim.new(0, 6)
		okPad.PaddingBottom = UDim.new(0, 6)
		okPad.Parent = okLbl
		local okLimit = Instance.new("UITextSizeConstraint")
		okLimit.MinTextSize = 16
		okLimit.MaxTextSize = 48
		okLimit.Parent = okLbl
		return
	end

	if cleanStatus and (not pattern or #pattern == 0) then
		local stLbl = Instance.new("TextLabel")
		stLbl.Name = "StatusLabel"
		stLbl.Position = UDim2.fromScale(0, 0.34)
		stLbl.Size = UDim2.fromScale(1, 0.62)
		stLbl.BackgroundColor3 = P.Panel
		stLbl.BorderSizePixel = 0
		stLbl.FontFace = UiTheme.FontFaces.Mono
		stLbl.Text = string.upper(cleanStatus)
		stLbl.TextColor3 = if isAlertStatus then P.DangerText else P.Bone
		stLbl.TextScaled = true
		stLbl.TextWrapped = true
		stLbl.ZIndex = 3
		stLbl.Parent = bg
		local stCorner = Instance.new("UICorner")
		stCorner.CornerRadius = UDim.new(0, 2)
		stCorner.Parent = stLbl
		local stStroke = Instance.new("UIStroke")
		stStroke.Color = if isAlertStatus then P.Danger else P.Stroke
		stStroke.Thickness = 1
		stStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stStroke.Parent = stLbl
		local stPad = Instance.new("UIPadding")
		stPad.PaddingLeft = UDim.new(0, 10)
		stPad.PaddingRight = UDim.new(0, 10)
		stPad.PaddingTop = UDim.new(0, 6)
		stPad.PaddingBottom = UDim.new(0, 6)
		stPad.Parent = stLbl
		local stLimit = Instance.new("UITextSizeConstraint")
		stLimit.MinTextSize = 14
		stLimit.MaxTextSize = 40
		stLimit.Parent = stLbl
		return
	end

	local row = Instance.new("Frame")
	row.Name = "ChipsRow"
	row.Position = UDim2.fromScale(0, 0.34)
	row.Size = UDim2.fromScale(1, 0.62)
	row.BackgroundTransparency = 1
	row.ZIndex = 3
	row.Parent = bg

	local layout = Instance.new("UIListLayout")
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.Padding = UDim.new(0, 5)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = row

	local count = if pattern and #pattern > 0 then #pattern else Config.RoutePatternLength
	local frac = 1 / math.max(1, count)

	if pattern and #pattern > 0 then
		for i, tone in ipairs(pattern) do
			local toneCol = getToneColor(tone)
			local chip = Instance.new("TextLabel")
			chip.Name = "Chip_" .. tostring(i)
			chip.LayoutOrder = i
			chip.Size = UDim2.new(frac, -5, 1, 0)
			chip.BackgroundColor3 = P.Panel
			chip.BorderSizePixel = 0
			chip.FontFace = UiTheme.FontFaces.Mono
			chip.Text = string.format("%d\n%s", i, tone)
			chip.TextColor3 = toneCol
			chip.TextScaled = true
			chip.ZIndex = 4
			chip.Parent = row
			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(0, 2)
			corner.Parent = chip
			local st = Instance.new("UIStroke")
			st.Color = toneCol
			st.Thickness = 1
			st.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
			st.Parent = chip
			local cPad = Instance.new("UIPadding")
			cPad.PaddingLeft = UDim.new(0, 4)
			cPad.PaddingRight = UDim.new(0, 4)
			cPad.PaddingTop = UDim.new(0, 4)
			cPad.PaddingBottom = UDim.new(0, 4)
			cPad.Parent = chip
			local cLimit = Instance.new("UITextSizeConstraint")
			cLimit.MinTextSize = 14
			cLimit.MaxTextSize = 36
			cLimit.Parent = chip
		end
	else
		for i = 1, count do
			local slot = Instance.new("TextLabel")
			slot.Name = "Slot_" .. tostring(i)
			slot.LayoutOrder = i
			slot.Size = UDim2.new(frac, -5, 1, 0)
			slot.BackgroundColor3 = P.Bg
			slot.BorderSizePixel = 0
			slot.FontFace = UiTheme.FontFaces.Mono
			slot.Text = string.format("%d\n---", i)
			slot.TextColor3 = P.Muted
			slot.TextScaled = true
			slot.ZIndex = 4
			slot.Parent = row
			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(0, 2)
			corner.Parent = slot
			local st = Instance.new("UIStroke")
			st.Color = P.Stroke
			st.Thickness = 1
			st.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
			st.Parent = slot
			local sPad = Instance.new("UIPadding")
			sPad.PaddingLeft = UDim.new(0, 4)
			sPad.PaddingRight = UDim.new(0, 4)
			sPad.PaddingTop = UDim.new(0, 4)
			sPad.PaddingBottom = UDim.new(0, 4)
			sPad.Parent = slot
			local sLimit = Instance.new("UITextSizeConstraint")
			sLimit.MinTextSize = 14
			sLimit.MaxTextSize = 34
			sLimit.Parent = slot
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
			task.wait(0.28)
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

local function refreshRoutePatternAndDecoy(r: RouteState)
	local pat, sumHz = generateRoutePattern(r.patternLen, nil)
	local decoy, _ = generateRoutePattern(r.patternLen, pat)
	r.pattern = pat
	r.decoyPattern = decoy
	r.checksumHz = sumHz
	r.realChannel = math.random(1, 2)
	r.realTelemetry = string.format("CARRIER: +%.1f Hz | PHASE: 0 deg SYNC | CHECKSUM OK", math.max(1.4, sumHz))
	r.mimicTelemetry = MIMIC_TELEMETRY_TELLS[math.random(1, #MIMIC_TELEMETRY_TELLS)]
	table.clear(r.verifiedBy)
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
			doorPos = Vector3.new(-68, -293.2, 135.2),
			panelPos = Vector3.new(-114, -296.5, 74), -- Flooded Storage Hall
			panelYaw = -math.pi / 2,
			title = "West Panel A (Flooded Storage)",
			requiresKey = false,
		},
		{
			key = "East",
			relayName = "RZ_PH_Relay_02",
			doorPos = Vector3.new(68, -293.2, 135.2),
			panelPos = Vector3.new(120, -296.5, 74), -- East Specimen Wing
			panelYaw = math.pi / 2,
			title = "East Panel A (Specimen Wing)",
			requiresKey = false,
		},
		{
			key = "Archive",
			relayName = "RZ_PH_Relay_03",
			doorPos = nil, -- Archive Relay unseals the Core Seal once all 3 relays complete
			panelPos = Vector3.new(-34, -296.5, 24), -- NW Workshop Dead End
			panelYaw = math.pi,
			title = "Archive Panel A (NW Workshop)",
			requiresKey = true,
		},
	}

	table.clear(routeStates)

	for _, spec in ipairs(specs) do
		local patLen = Config.RoutePatternLengthByKey[spec.key] or Config.RoutePatternLength
		local hsCount = Config.RouteHandshakePulsesByKey[spec.key] or 3
		local relayModel = if relays then relays:FindFirstChild(spec.relayName) :: Model? else nil

		local door: BasePart? = nil
		local doorLight: PointLight? = nil
		if spec.doorPos then
			local d = Instance.new("Part")
			d.Name = "SoundproofDoor_" .. spec.key
			d.Size = Vector3.new(11.4, 13.4, 1.4)
			d.Position = spec.doorPos
			d.Anchored = true
			d.CanCollide = true
			d.Material = Enum.Material.Metal
			d.MaterialVariant = "RZ_PropDirtySteel"
			d.Color = Color3.fromRGB(46, 58, 60)
			d.Parent = folder

			local pfMod = Instance.new("PathfindingModifier")
			pfMod.Label = "BlockedDoor"
			pfMod.PassThrough = false
			pfMod.Parent = d

			local dl = Instance.new("PointLight")
			dl.Color = Config.Colors.DangerRed
			dl.Brightness = 1.6
			dl.Range = 18
			dl.Parent = d

			door = d
			doorLight = dl
		end

		-- Pattern Reader Panel A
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
			local floorY = -299.92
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
			fallbackPrimary.CFrame = CFrame.new(spec.panelPos) * CFrame.Angles(0, spec.panelYaw or 0, 0)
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
			screen.CFrame = fallbackPrimary.CFrame * CFrame.new(0, 0.5, -0.45)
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
		pp.ActionText = "Intercept & Filter Signal"
		pp.ObjectText = spec.title
		pp.HoldDuration = 0.25
		pp.MaxActivationDistance = 12
		pp.RequiresLineOfSight = false
		pp.Enabled = true
		pp.Parent = pPart

		local rState: RouteState = {
			key = spec.key,
			panelModel = panelModel,
			doorPart = door,
			doorLight = doorLight,
			relayModel = relayModel,
			pattern = {},
			decoyPattern = {},
			realChannel = 1,
			realTelemetry = "",
			mimicTelemetry = "",
			patternLen = patLen,
			handshakeCount = hsCount,
			checksumHz = 0,
			requiresOverrideKey = spec.requiresKey,
			verifiedBy = {},
			completed = false,
		}
		refreshRoutePatternAndDecoy(rState)
		routeStates[spec.key] = rState

		updateRouterScreenGui(panelModel, string.upper(spec.key) .. " PANEL A // INTERCEPT", nil, false, "DUAL CHANNEL\nFILTER MIMIC")
		if relayModel then
			local stText = if spec.requiresKey then "LOCKED: NEEDS\nOVERRIDE KEYCARD" else nil
			updateRouterScreenGui(relayModel, string.upper(spec.key) .. " CONSOLE B", nil, false, stText)
		end

		table.insert(connections, pp.Triggered:Connect(function(player: Player)
			ObjectiveService.ReadAct2Pattern(player, spec.key)
		end))
	end
end

function ObjectiveService.PickupOverrideKey(player: Player): boolean
	if currentAct ~= 2 then return false end
	if player:GetAttribute("Alive") ~= true or player:GetAttribute("Hidden") == true then return false end
	if not checkRate(player, "PickupKey", 0.35) then return false end
	if archiveKeyInstalled or overrideKeyCarriedBy ~= nil then return false end
	if not (overrideKeyModel and overrideKeyModel.PrimaryPart) then return false end

	local pPos = getPlayerPos(player)
	if not pPos or (pPos - overrideKeyModel.PrimaryPart.Position).Magnitude > Config.RouteInteractMaxDist then
		return false
	end

	overrideKeyCarriedBy = player
	player:SetAttribute("CarryingOverrideKey", true)
	setItemModelVisible(overrideKeyModel, false, false)
	watchPlayerCarrier(player)
	fireAudioCue({ key = "TuneLock", position = overrideKeyModel.PrimaryPart.Position, maxDist = 55, volume = 0.65, pitch = 1.2 }, player)
	ObjectiveService.Broadcast(string.format("[DISPATCH] %s recovered the Core Override Keycard! Bring it to Archive Relay Console B (inside Archive Room).", player.DisplayName))
	return true
end

function ObjectiveService.InstallOverrideKey(player: Player): boolean
	if currentAct ~= 2 or archiveKeyInstalled then return false end
	if player:GetAttribute("Alive") ~= true or player:GetAttribute("Hidden") == true then return false end
	local r = routeStates["Archive"]
	if not (r and r.relayModel and r.relayModel.PrimaryPart) then return false end

	local pPos = getPlayerPos(player)
	if not pPos or (pPos - r.relayModel.PrimaryPart.Position).Magnitude > Config.RouteInteractMaxDist then
		return false
	end

	if player:GetAttribute("CarryingOverrideKey") ~= true or overrideKeyCarriedBy ~= player then
		fireAudioCue({ key = "TuneFailSpike", position = r.relayModel.PrimaryPart.Position, maxDist = 45, volume = 0.5, pitch = 0.8 }, player)
		ObjectiveService.Broadcast("[DISPATCH] Archive Console B is locked! Find the Core Override Keycard in NE Records Annex.")
		return false
	end

	archiveKeyInstalled = true
	overrideKeyCarriedBy = nil
	player:SetAttribute("CarryingOverrideKey", false)
	setModelVisualState(r.relayModel, Config.Colors.WarnAmber, true)
	updateRouterScreenGui(r.relayModel, "ARCHIVE CONSOLE B", nil, false)
	local pp = r.relayModel.PrimaryPart:FindFirstChildOfClass("ProximityPrompt")
	if pp then
		pp.ObjectText = "Archive Routing Console B (6-Tone)"
		pp.ActionText = "Enter 6-Tone Pattern"
	end
	NoiseService.AddBurst(player, 22, r.relayModel.PrimaryPart.Position)
	fireAudioCue({ key = "TuneLock", position = r.relayModel.PrimaryPart.Position, maxDist = 85, volume = 0.85, pitch = 1.05 })
	ObjectiveService.Broadcast(string.format("[DISPATCH] %s unlocked Archive Console B! Read Archive Panel A in NW Workshop and route the 6-tone override.", player.DisplayName))
	return true
end

local function buildPatternInterceptPayload(aid: number, r: RouteState, warnMsg: string?)
	local ch1Tones = if r.realChannel == 1 then r.pattern else r.decoyPattern
	local ch2Tones = if r.realChannel == 2 then r.pattern else r.decoyPattern
	local ch1Tel = if r.realChannel == 1 then r.realTelemetry else r.mimicTelemetry
	local ch2Tel = if r.realChannel == 2 then r.realTelemetry else r.mimicTelemetry
	return {
		kind = "Act2PatternIntercept",
		attemptId = aid,
		stationId = r.key,
		stationName = r.key .. " Bypass Panel A",
		isSolo = isSoloMatch,
		patternLen = r.patternLen,
		channels = {
			{ index = 1, tones = ch1Tones, telemetry = ch1Tel },
			{ index = 2, tones = ch2Tones, telemetry = ch2Tel },
		},
		warning = warnMsg,
	}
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
	-- If this player already filtered the Mimic on this pattern, show verified code directly
	if r.verifiedBy[player] then
		if rem then
			rem:FireClient(player, {
				kind = "Act2PatternRead",
				stationId = routeKey,
				stationName = routeKey .. " Bypass Panel A",
				isSolo = isSoloMatch,
				pattern = r.pattern,
				patternLen = r.patternLen,
			})
		end
		blinkRouterToneKeys(r.panelModel, r.pattern)
		return true
	end

	nextAttemptId += 1
	local aid = nextAttemptId
	local now = os.clock()
	activeAttempts[player] = {
		attemptId = aid,
		kind = "Act2PatternFilter",
		stationId = routeKey,
		stationModel = r.panelModel,
		stationPos = r.panelModel.PrimaryPart.Position,
		issuedAt = now,
		expiresAt = now + 45.0,
		routeKey = routeKey,
	}

	if rem then
		rem:FireClient(player, buildPatternInterceptPayload(aid, r, nil))
	end
	fireAudioCue({
		key = "TuneLock",
		position = r.panelModel.PrimaryPart.Position,
		maxDist = 50,
		volume = 0.45,
		pitch = 1.05,
	}, player)
	return true
end

function ObjectiveService.StartAct2RoutingConsole(player: Player, routeKey: string): boolean
	if currentAct ~= 2 then return false end
	if player:GetAttribute("Alive") ~= true or player:GetAttribute("Hidden") == true then return false end
	local r = routeStates[routeKey]
	if not r or r.completed or not r.relayModel or not r.relayModel.PrimaryPart then return false end

	if r.requiresOverrideKey and not archiveKeyInstalled then
		return ObjectiveService.InstallOverrideKey(player)
	end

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
		expiresAt = now + 60.0,
		routeKey = routeKey,
		routeStage = "Sequence",
	}

	local rem = getChallengeRemote()
	if rem then
		rem:FireClient(player, {
			kind = "Act2RouteStart",
			attemptId = aid,
			stationId = routeKey,
			stationName = routeKey .. " Routing Console B",
			isSolo = isSoloMatch,
			patternLen = r.patternLen,
			handshakeCount = r.handshakeCount,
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

local function relocatePlayersOutOfArchive()
	-- Anti-softlock: if any player finished Dampener_02 last inside ArchiveRoom (Z > 110),
	-- move them cleanly to CentralHub (north of SouthCollapseCorridor) as the tunnel collapses.
	local hubOffset = 0
	for _, p in ipairs(Players:GetPlayers()) do
		if p:GetAttribute("InMatch") == true and p:GetAttribute("Alive") == true then
			local char = p.Character
			local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
			if hrp and hrp:IsA("BasePart") and hrp.Position.Z > 110 then
				-- Out of the locker first, or they stay anchored and step out behind the collapse
				HideService.ExitHide(p, true)
				hubOffset += 1
				local xOff = ((hubOffset % 3) - 1) * 3.5
				hrp.AssemblyLinearVelocity = Vector3.zero
				hrp.CFrame = CFrame.new(xOff, -296.5, 82)
			end
		end
	end
end

local function triggerAct2Collapse()
	if not mapRef then return end
	-- Return any leftover Act 1 fuses cleanly
	for _, p in ipairs(Players:GetPlayers()) do
		p:SetAttribute("CarryingFuse", "")
	end
	for _, fm in pairs(fuseModels) do
		setItemModelVisible(fm, false, false)
	end

	relocatePlayersOutOfArchive()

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
				shots = { { focus = cFocus, dur = 3.6, caption = "[DISPATCH] Structural collapse behind you! Filter Panel A signals and unlock all 3 Relays." } },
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

	-- Enable Core Override Keycard in NE Records Annex
	archiveKeyInstalled = false
	overrideKeyCarriedBy = nil
	if overrideKeyModel then
		setItemModelVisible(overrideKeyModel, true, true)
	end

	local inter = mapRef:FindFirstChild("Interactive")
	local relays = if inter then inter:FindFirstChild("Relays") else nil
	if relays then
		for _, relay in ipairs(relays:GetChildren()) do
			if relay:IsA("Model") and relay.PrimaryPart then
				local routeKey = if relay.Name == "RZ_PH_Relay_01" then "West"
					elseif relay.Name == "RZ_PH_Relay_02" then "East"
					else "Archive"
				local pp = relay.PrimaryPart:FindFirstChildOfClass("ProximityPrompt")
				if pp then
					if routeKey == "Archive" then
						pp.ObjectText = "Archive Console B (LOCKED - Needs Keycard)"
						pp.ActionText = "Insert Override Keycard"
					else
						pp.ObjectText = routeKey .. " Routing Console B (5-Tone)"
						pp.ActionText = "Enter 5-Tone Pattern"
					end
					pp.HoldDuration = Config.RelayHoldDuration
					pp.Enabled = true
				end
			end
		end
	end

	-- Act 2 Mimic deception loop (Multiplayer only)
	if not isSoloMatch then
		local token = activeRunToken
		task.spawn(function()
			while activeRunToken == token and currentAct == 2 do
				task.wait(math.random(16, 25))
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
					local fakePat = generateRoutePattern(5, nil)
					local rem = getChallengeRemote()
					if rem then
						rem:FireClient(victim, {
							kind = "MimicDeception",
							pattern = fakePat,
							message = string.format("[DISTORTED VOICE] ...it's %s... trust me...", table.concat(fakePat, " - ")),
						})
					end
				end
			end
		end)
	end
end

-- === ACT 3: Substation Breakers + Sequence Clues + 4 Ordered 3-Hit Phase Consoles + Core Purge ===
local function updateClueTerminalScreenGui(model: Model?, stepIdx: number, targetStationId: string, inspected: boolean)
	if not model then return end
	local screen = model:FindFirstChild("Screen")
	if not (screen and screen:IsA("BasePart")) then return end
	for _, c in ipairs(screen:GetChildren()) do
		if c:IsA("SurfaceGui") then c:Destroy() end
	end

	local sg = Instance.new("SurfaceGui")
	sg.Name = "RZ_ClueScreenGui"
	sg.Face = Enum.NormalId.Front
	sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	sg.PixelsPerStud = 120
	sg.LightInfluence = 0.05
	sg.ZOffset = 1
	sg.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	sg.Parent = screen

	local P = UiTheme.Palette
	local bg = Instance.new("Frame")
	bg.Name = "Root"
	bg.Size = UDim2.fromScale(1, 1)
	bg.BorderSizePixel = 0
	bg.Parent = sg
	UiTheme.ApplyPanel(bg, {
		bg = P.Bg,
		cornerRadius = 0,
		strokeColor = if inspected then P.Signal else P.Stroke,
		strokeThickness = 1,
		transparency = 0,
	})

	local pad = Instance.new("UIPadding")
	pad.PaddingLeft = UDim.new(0, 12)
	pad.PaddingRight = UDim.new(0, 12)
	pad.PaddingTop = UDim.new(0, 10)
	pad.PaddingBottom = UDim.new(0, 10)
	pad.Parent = bg

	local tagLbl = Instance.new("TextLabel")
	tagLbl.Name = "StepTag"
	tagLbl.Size = UDim2.fromScale(1, 0.22)
	tagLbl.BackgroundTransparency = 1
	tagLbl.FontFace = UiTheme.FontFaces.Mono
	tagLbl.Text = if inspected then string.format("SEQUENCE STEP #%d", stepIdx) else string.format("SEQUENCE LOG #%d", stepIdx)
	tagLbl.TextColor3 = if inspected then P.Signal else P.Muted
	tagLbl.TextScaled = true
	tagLbl.TextTruncate = Enum.TextTruncate.AtEnd
	tagLbl.ZIndex = 3
	tagLbl.Parent = bg
	local tagLimit = Instance.new("UITextSizeConstraint")
	tagLimit.MinTextSize = 14
	tagLimit.MaxTextSize = 32
	tagLimit.Parent = tagLbl

	local divider = Instance.new("Frame")
	divider.Name = "Divider"
	divider.Position = UDim2.fromScale(0, 0.25)
	divider.Size = UDim2.new(1, 0, 0, 1)
	divider.BackgroundColor3 = if inspected then P.Signal else P.Stroke
	divider.BorderSizePixel = 0
	divider.ZIndex = 3
	divider.Parent = bg

	local lbl = Instance.new("TextLabel")
	lbl.Name = "StationLabel"
	lbl.Position = UDim2.fromScale(0, 0.29)
	lbl.Size = UDim2.fromScale(1, 0.41)
	lbl.BackgroundTransparency = 1
	lbl.FontFace = UiTheme.FontFaces.Mono
	lbl.TextScaled = true
	lbl.TextWrapped = true
	local stationName = string.gsub(Config.PhaseStationLabels[targetStationId] or targetStationId, "\226\128\148", ":")
	lbl.Text = string.upper(stationName)
	lbl.TextColor3 = if inspected then P.Signal else P.Bone
	lbl.ZIndex = 3
	lbl.Parent = bg
	local lblLimit = Instance.new("UITextSizeConstraint")
	lblLimit.MinTextSize = 18
	lblLimit.MaxTextSize = 48
	lblLimit.Parent = lbl

	local statusPill = Instance.new("TextLabel")
	statusPill.Name = "StatusChip"
	statusPill.AnchorPoint = Vector2.new(0.5, 1)
	statusPill.Position = UDim2.fromScale(0.5, 1)
	statusPill.Size = UDim2.fromScale(0.76, 0.24)
	statusPill.BackgroundColor3 = P.Panel
	statusPill.BorderSizePixel = 0
	statusPill.FontFace = UiTheme.FontFaces.Mono
	statusPill.Text = if inspected then "LOGGED" else "INSPECT TO LOG"
	statusPill.TextColor3 = if inspected then P.Signal else P.Muted
	statusPill.TextScaled = true
	statusPill.ZIndex = 3
	statusPill.Parent = bg
	local sCorner = Instance.new("UICorner")
	sCorner.CornerRadius = UDim.new(0, 2)
	sCorner.Parent = statusPill
	local sStroke = Instance.new("UIStroke")
	sStroke.Color = if inspected then P.Signal else P.Stroke
	sStroke.Thickness = 1
	sStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	sStroke.Parent = statusPill
	local sPad = Instance.new("UIPadding")
	sPad.PaddingLeft = UDim.new(0, 8)
	sPad.PaddingRight = UDim.new(0, 8)
	sPad.PaddingTop = UDim.new(0, 3)
	sPad.PaddingBottom = UDim.new(0, 3)
	sPad.Parent = statusPill
	local sLimit = Instance.new("UITextSizeConstraint")
	sLimit.MinTextSize = 14
	sLimit.MaxTextSize = 28
	sLimit.Parent = statusPill
end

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
			consolePos = Vector3.new(-4.6, -298.3, 173),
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
		pp.ObjectText = spec.label .. " - Stall Echo"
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
	cratePrompt.ObjectText = "Noise Lure Crate - Distract Echo"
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

-- A blast door only becomes solid once it is down, so it must not close inside a player: anyone standing in
-- the doorway is moved to the side they are nearer to (or are running towards).
local BLAST_DOOR_CLOSE_SEC = 0.45
local BLAST_DOOR_BODY_MARGIN = 1.3
local BLAST_DOOR_CLEAR_MARGIN = 1.7

local function clearPlayersFromBlastDoor(bd: BlastDoorState)
	local size = bd.doorPart.Size
	local thinIsX = size.X < size.Z
	local halfThin = (if thinIsX then size.X else size.Z) / 2
	local halfWide = (if thinIsX then size.Z else size.X) / 2
	for _, player in ipairs(Players:GetPlayers()) do
		local char = player.Character
		local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
		if not (hrp and hrp:IsA("BasePart")) then continue end
		local offset = hrp.Position - bd.closedPos
		local thin = if thinIsX then offset.X else offset.Z
		local wide = if thinIsX then offset.Z else offset.X
		if math.abs(thin) >= halfThin + BLAST_DOOR_BODY_MARGIN
			or math.abs(wide) > halfWide + 1
			or math.abs(offset.Y) > size.Y / 2 + 3
		then
			continue
		end
		local velocity = hrp.AssemblyLinearVelocity
		local thinVelocity = if thinIsX then velocity.X else velocity.Z
		local side = if math.abs(thinVelocity) > 2 then math.sign(thinVelocity) elseif thin < 0 then -1 else 1
		local shift = side * (halfThin + BLAST_DOOR_CLEAR_MARGIN) - thin
		hrp.CFrame += if thinIsX then Vector3.new(shift, 0, 0) else Vector3.new(0, 0, shift)
	end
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

	bd.sealed = true
	bd.cooldownUntil = now + Config.BlastDoorSealDuration + Config.BlastDoorCooldown
	bd.prompt.Enabled = false

	local pfMod = bd.doorPart:FindFirstChildOfClass("PathfindingModifier")
	if pfMod then pfMod.PassThrough = false end
	if bd.statusLight then bd.statusLight.Color = Config.Colors.DangerRed end

	TweenService:Create(bd.doorPart, TweenInfo.new(BLAST_DOOR_CLOSE_SEC, Enum.EasingStyle.Bounce, Enum.EasingDirection.Out), {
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
	task.delay(BLAST_DOOR_CLOSE_SEC, function()
		if activeRunToken ~= token or not bd.sealed or not bd.doorPart.Parent then return end
		clearPlayersFromBlastDoor(bd)
		bd.doorPart.CanCollide = true
	end)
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

function ObjectiveService.InspectAct3Clue(player: Player, clueIndex: number): boolean
	if currentAct ~= 3 then return false end
	if player:GetAttribute("Alive") ~= true or player:GetAttribute("Hidden") == true then return false end
	if not checkRate(player, "InspectClue", 0.35) then return false end
	local model = clueTerminalModels[clueIndex]
	if not (model and model.PrimaryPart) then return false end

	local pPos = getPlayerPos(player)
	if not pPos or (pPos - model.PrimaryPart.Position).Magnitude > Config.TuneInteractMaxDist then
		return false
	end

	local targetSid = phaseOrder[clueIndex]
	if not targetSid then return false end
	discoveredClues[clueIndex] = true
	model:SetAttribute("ClueInspected", true)
	setModelVisualState(model, Color3.fromRGB(90, 220, 110), true)
	updateClueTerminalScreenGui(model, clueIndex, targetSid, true)

	local stationName = Config.PhaseStationLabels[targetSid] or targetSid
	fireAudioCue({ key = "TuneLock", position = model.PrimaryPart.Position, maxDist = 55, volume = 0.6, pitch = 1.15 }, player)
	ObjectiveService.Broadcast(string.format("[SEQUENCE LOG #%d] Prime %s as STEP %d of 4!", clueIndex, stationName, clueIndex))
	return true
end

function ObjectiveService.StartAct3SubBreaker(player: Player, breakerId: string): boolean
	if currentAct ~= 3 then return false end
	if player:GetAttribute("Alive") ~= true or player:GetAttribute("Hidden") == true then return false end
	local model = subBreakerModels[breakerId]
	if not (model and model.PrimaryPart) then return false end
	if model:GetAttribute("Completed") == true then return false end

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
		kind = "Act3Breaker",
		stationId = breakerId,
		stationModel = model,
		stationPos = model.PrimaryPart.Position,
		issuedAt = now,
		expiresAt = now + 26.0,
		hitIndex = 1,
		hitsRequired = Config.SubBreakerHitsRequired,
		targetZoneCenter = center,
		targetZoneTol = Config.SubBreakerTol,
		needleSpeed = 60,
	}

	local rem = getChallengeRemote()
	if rem then
		rem:FireClient(player, {
			kind = "Act3PhaseStart",
			mode = "Breaker",
			attemptId = aid,
			stationId = breakerId,
			stationName = model.Name,
			isSolo = isSoloMatch,
			hitIndex = 1,
			hitsRequired = Config.SubBreakerHitsRequired,
			targetZoneCenter = center,
			targetZoneTol = Config.SubBreakerTol,
			needleSpeed = 60,
			windowSec = 26.0,
		})
	end
	return true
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

	if subBreakersDone < Config.SubBreakersTotal then
		fireAudioCue({ key = "TuneFailSpike", position = model.PrimaryPart.Position, maxDist = 55, volume = 0.55, pitch = 0.85 }, player)
		ObjectiveService.Broadcast(string.format("[DISPATCH] Core Phase Consoles offline! Reset both West Substation Breakers first (%d/%d).", subBreakersDone, Config.SubBreakersTotal))
		return false
	end

	local now = os.clock()
	if (phasePrimedUntil[stationId] or 0) > now then
		ObjectiveService.Broadcast(string.format("[DISPATCH] %s is already primed! Move to the next console in the Clue Sequence.", Config.PhaseStationLabels[stationId] or stationId))
		return false
	end

	local nextIdx = getNextRequiredPhaseIndex()
	if nextIdx and phaseOrder[nextIdx] ~= stationId then
		NoiseService.AddBurst(player, 35, model.PrimaryPart.Position)
		fireAudioCue({ key = "TuneFailSpike", position = model.PrimaryPart.Position, maxDist = 90, volume = 0.78, pitch = 0.78 })
		local expectedSid = phaseOrder[nextIdx]
		local hintName = if discoveredClues[nextIdx]
			then (Config.PhaseStationLabels[expectedSid] or expectedSid)
			else string.format("Inspect Sequence Clue Terminal #%d", nextIdx)
		ObjectiveService.Broadcast(string.format("[SEQUENCE ERROR] Wrong order! Prime STEP #%d first (%s).", nextIdx, hintName))
		return false
	end

	nextAttemptId += 1
	local aid = nextAttemptId
	local center = math.random(24, 76)
	local tol = Config.PhaseAlignTolByHit[1] or Config.PhaseAlignTol
	local speed = Config.PhaseNeedleSpeedByHit[1] or 62

	activeAttempts[player] = {
		attemptId = aid,
		kind = "Act3Phase",
		stationId = stationId,
		stationModel = model,
		stationPos = model.PrimaryPart.Position,
		issuedAt = now,
		expiresAt = now + 26.0,
		hitIndex = 1,
		hitsRequired = Config.PhaseHitsRequired,
		targetZoneCenter = center,
		targetZoneTol = tol,
		needleSpeed = speed,
	}

	local rem = getChallengeRemote()
	if rem then
		rem:FireClient(player, {
			kind = "Act3PhaseStart",
			mode = "Phase",
			attemptId = aid,
			stationId = stationId,
			stationName = Config.PhaseStationLabels[stationId] or model.Name,
			isSolo = isSoloMatch,
			hitIndex = 1,
			hitsRequired = Config.PhaseHitsRequired,
			targetZoneCenter = center,
			targetZoneTol = tol,
			needleSpeed = speed,
			windowSec = 26.0,
		})
	end
	return true
end

function ObjectiveService.StartAct3CorePurge(player: Player): boolean
	if currentAct ~= 3 or not corePurgeReady or corePurged then return false end
	if player:GetAttribute("Alive") ~= true or player:GetAttribute("Hidden") == true then return false end
	if not (coreConsoleModel and coreConsoleModel.PrimaryPart) then return false end

	local pPos = getPlayerPos(player)
	if not pPos or (pPos - coreConsoleModel.PrimaryPart.Position).Magnitude > (Config.TuneInteractMaxDist + 8) then
		return false
	end

	nextAttemptId += 1
	local aid = nextAttemptId
	local center = math.random(24, 76)
	local now = os.clock()

	activeAttempts[player] = {
		attemptId = aid,
		kind = "Act3CorePurge",
		stationId = "RZ_PH_CoreConsole",
		stationModel = coreConsoleModel,
		stationPos = coreConsoleModel.PrimaryPart.Position,
		issuedAt = now,
		expiresAt = now + 28.0,
		hitIndex = 1,
		hitsRequired = Config.CorePurgeHitsRequired,
		targetZoneCenter = center,
		targetZoneTol = Config.CorePurgeTol,
		needleSpeed = 76,
	}

	local rem = getChallengeRemote()
	if rem then
		rem:FireClient(player, {
			kind = "Act3PhaseStart",
			mode = "CorePurge",
			attemptId = aid,
			stationId = "RZ_PH_CoreConsole",
			stationName = "ZERO-POINT CORE OVERRIDE",
			isSolo = isSoloMatch,
			hitIndex = 1,
			hitsRequired = Config.CorePurgeHitsRequired,
			targetZoneCenter = center,
			targetZoneTol = Config.CorePurgeTol,
			needleSpeed = 76,
			windowSec = 28.0,
		})
	end
	return true
end

local function unlockCorePurgeConsole()
	if corePurgeReady then return end
	corePurgeReady = true
	phaseLockedForever = true
	for _, m in pairs(phasePanelModels) do
		m:SetAttribute("Completed", true)
		setModelVisualState(m, Config.Colors.CyanZero, false)
	end
	if coreConsoleModel and coreConsoleModel.PrimaryPart then
		local pp = coreConsoleModel.PrimaryPart:FindFirstChildOfClass("ProximityPrompt")
		if pp then
			pp.Enabled = true
		end
		local orb = coreConsoleModel:FindFirstChild("NullCoreOrb")
		if orb and orb:IsA("BasePart") then
			orb.Color = Config.Colors.CyanZero
		end
	end
	ObjectiveService.Broadcast("[ALERT] ALL 4 PHASE CONSOLES SYNCHRONIZED! Activate the Central Core Console to trigger Zero-Point Purge!")
end

local function unlockEmergencyExit()
	if exitUnlocked then return end
	exitUnlocked = true
	corePurged = true
	phaseLockedForever = true
	if not mapRef then return end

	if coreConsoleModel and coreConsoleModel.PrimaryPart then
		local pp = coreConsoleModel.PrimaryPart:FindFirstChildOfClass("ProximityPrompt")
		if pp then pp.Enabled = false end
	end

	local arch = mapRef:FindFirstChild("Architecture")
	local exitTun = if arch then arch:FindFirstChild("ExitTunnel") else nil
	local exitDoor = if exitTun then exitTun:FindFirstChild("EmergencyExitDoor") else nil
	if exitDoor and exitDoor:IsA("BasePart") then
		local doorPos = exitDoor.Position
		exitDoor.CanCollide = false
		playReveal({
			shots = { { focus = doorPos, dur = 3.6, caption = "[DISPATCH] Core purged! Emergency Exit East is OPEN. Evacuate now!" } },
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

	ObjectiveService.Broadcast("[DISPATCH] ZERO-POINT CORE PURGED! Emergency Exit East is UNLOCKED. Evacuate now!")
end

local function buildShuffledPhaseOrder(): { string }
	local list = {
		"RZ_PH_PhasePanel_01",
		"RZ_PH_PhasePanel_02",
		"RZ_PH_PhasePanel_03",
		"RZ_PH_PhasePanel_04",
	}
	-- Only include panels that exist on map
	local present: { string } = {}
	for _, id in ipairs(list) do
		if phasePanelModels[id] then
			table.insert(present, id)
		end
	end
	for i = #present, 2, -1 do
		local j = math.random(1, i)
		present[i], present[j] = present[j], present[i]
	end
	return present
end

local function triggerAct3CoreOpen()
	if not mapRef then return end
	-- Clear leftover Act 2 carried keycard
	for _, p in ipairs(Players:GetPlayers()) do
		p:SetAttribute("CarryingOverrideKey", false)
	end
	if overrideKeyModel then
		setItemModelVisible(overrideKeyModel, false, false)
	end

	local arch = mapRef:FindFirstChild("Architecture")
	local coreCorr = if arch then arch:FindFirstChild("CoreCorridor") else nil
	local sealDoor = if coreCorr then coreCorr:FindFirstChild("CoreSealDoor") else nil
	if sealDoor and sealDoor:IsA("BasePart") then
		local doorPos = sealDoor.Position
		sealDoor.CanCollide = false
		playReveal({
			shots = { { focus = doorPos, dur = 3.8, caption = "[DISPATCH] The Core seal is lifting. Reset West Substation Breakers and find the Sequence Clues." } },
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

	phaseOrder = buildShuffledPhaseOrder()
	table.clear(discoveredClues)
	subBreakersDone = 0
	corePurgeReady = false
	corePurged = false
	phaseLockedForever = false
	for id, _ in pairs(phasePanelModels) do
		phasePrimedUntil[id] = 0
	end

	-- Enable Substation Breakers
	for _, bm in pairs(subBreakerModels) do
		bm:SetAttribute("Completed", false)
		setModelVisualState(bm, Config.Colors.DangerRed, true)
	end

	-- Enable Sequence Clue Terminals with randomized order
	for idx, cm in pairs(clueTerminalModels) do
		cm:SetAttribute("ClueInspected", false)
		setModelVisualState(cm, Config.Colors.CyanZero, true)
		if phaseOrder[idx] then
			updateClueTerminalScreenGui(cm, idx, phaseOrder[idx], false)
		end
	end

	-- Phase panels start locked until both Substation Breakers are restored
	for id, m in pairs(phasePanelModels) do
		setModelVisualState(m, Color3.fromRGB(160, 48, 42), true)
		local pp = if m.PrimaryPart then m.PrimaryPart:FindFirstChildOfClass("ProximityPrompt") else nil
		if pp then
			pp.ObjectText = (Config.PhaseStationLabels[id] or id) .. " (LOCKED - Reset Breakers)"
			pp.ActionText = "Align Phase"
		end
	end

	if coreConsoleModel and coreConsoleModel.PrimaryPart then
		local pp = coreConsoleModel.PrimaryPart:FindFirstChildOfClass("ProximityPrompt")
		if pp then pp.Enabled = false end
	end

	escapeTimer = Config.Act3EscapeDuration
	Shared:SetAttribute("EscapeTimer", escapeTimer)
	syncAct3SharedAttributes()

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
			-- Anyone already out has escaped: whoever is left behind is lost, but it is not a wipe
			local anyExtracted = false
			for p in pairs(extractedPlayers) do
				if p.Parent == Players and p:GetAttribute("Alive") == true then
					anyExtracted = true
					break
				end
			end
			if anyExtracted and onMatchWinCb then
				for _, p in ipairs(Players:GetPlayers()) do
					if p:GetAttribute("InMatch") == true and not extractedPlayers[p] then
						p:SetAttribute("Alive", false)
					end
				end
				onMatchWinCb(logsFoundCount >= Config.AudioLogsTotal)
			elseif onMatchTimeoutCb then
				onMatchTimeoutCb()
			end
		end
	end)
end

-- End an attempt that can no longer succeed (station finished by a teammate, act moved on, walked away)
-- and close the panel on that client, which would otherwise keep submitting into nothing
local function dropAttempt(player: Player, att: any)
	activeAttempts[player] = nil
	local rem = getChallengeRemote()
	if rem then
		rem:FireClient(player, { kind = "Close", attemptId = att.attemptId })
	end
end

-- === Server-Authoritative Challenge Submission Handler ===
function ObjectiveService.HandleChallengeAction(player: Player, payload: unknown)
	-- "Ready": player closed the HOW-TO card -> restart solve window once per attempt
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
		att.bandStartedAt = now
		att.expiresAt = now + window
		return
	end

	if not checkRate(player, "ObjectiveChallenge", Config.RemoteRateLimits.ObjectiveChallenge) then return end
	if typeof(payload) ~= "table" then return end
	local p = payload :: { [string]: any }
	local action = p.action
	if typeof(action) ~= "string" or #action > 32 then return end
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
		local elapsed = now - (att.bandStartedAt or att.issuedAt)
		local pPos = getPlayerPos(player)
		local maxDist = if att.kind == "Act3CorePurge" then (Config.TuneInteractMaxDist + 12) else (Config.TuneInteractMaxDist + 4)
		if not pPos or (pPos - att.stationPos).Magnitude > maxDist then
			dropAttempt(player, att)
			return
		end

		local rem = getChallengeRemote()

		-- ACT 1: Multi-Band Frequency + Phase Tuning (with Deterministic Drift)
		if att.kind == "Act1Tune" then
			if currentAct ~= 1 or att.stationModel:GetAttribute("Completed") == true then
				dropAttempt(player, att)
				return
			end
			if not isFiniteNumber(p.freq) or not isFiniteNumber(p.phase) then return end
			local freq = math.clamp(p.freq :: number, 0, 12)
			local phase = (p.phase :: number) % 360
			if phase < 0 then phase += 360 end

			local curTargetFreq, curTargetPhase = computeDriftedTarget(att, now)
			local inTime = (elapsed >= Config.TuneMinSolveSec) and (now <= att.expiresAt + 1.5)
			local freqOk = math.abs(freq - curTargetFreq) <= ((att.tolFreq or Config.TuneFreqTol) + 0.08)
			local phaseOk = shortestAngleDeg(phase, curTargetPhase) <= ((att.tolPhase or Config.TunePhaseTol) + 4)

			if inTime and freqOk and phaseOk then
				local bIdx = att.bandIndex or 1
				local bTot = att.bandsTotal or Config.DampenerBandsPerStation
				att.stationModel:SetAttribute("BandsCompleted", math.max(bIdx, tonumber(att.stationModel:GetAttribute("BandsCompleted")) or 0))
				NoiseService.AddBurst(player, 14, att.stationPos)

				if bIdx < bTot then
					-- Advance directly to next harmonic band inside the same console session
					local nextBand = bIdx + 1
					local baseFreq, basePhase, tolFreq, tolPhase, driftF, driftP, driftRate = rollBandParams(nextBand)
					local windowSec = if isSoloMatch then Config.TuneWindowSolo else Config.TuneWindowCoop
					att.bandIndex = nextBand
					att.bandStartedAt = now
					att.issuedAt = now
					att.expiresAt = now + windowSec
					att.targetFreq = baseFreq
					att.targetPhase = basePhase
					att.tolFreq = tolFreq
					att.tolPhase = tolPhase
					att.driftFreqAmp = driftF
					att.driftPhaseAmp = driftP
					att.driftRate = driftRate
					updateDampenerPrompt(att.stationModel)
					fireAudioCue({ key = "TuneLock", position = att.stationPos, maxDist = 75, volume = 0.72, pitch = 1.0 + nextBand * 0.08 })
					if rem then
						rem:FireClient(player, {
							kind = "Act1TuneBandAdvance",
							attemptId = att.attemptId,
							stationId = att.stationId,
							bandIndex = nextBand,
							bandsTotal = bTot,
							bandName = Config.TuneBandNames[nextBand] or ("BAND " .. tostring(nextBand)),
							targetFreq = baseFreq,
							targetPhase = basePhase,
							tolFreq = tolFreq,
							tolPhase = tolPhase,
							driftFreqAmp = driftF,
							driftPhaseAmp = driftP,
							driftRate = driftRate,
							windowSec = windowSec,
							message = string.format("BAND %d/%d LOCKED! CALIBRATING %s...", bIdx, bTot, Config.TuneBandNames[nextBand] or ""),
						})
					end
				else
					-- All 3 bands locked -> Dampener stabilized!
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
							message = "ALL 3 BANDS LOCKED - DAMPENER STABILIZED",
						})
					end

					if dampenersDone >= Config.DampenersTotal then
						currentAct = 2
						triggerAct2Collapse()
						if onActAdvanceCb then onActAdvanceCb(2) end
						ObjectiveService.Broadcast(Config.Acts[2].radio)
					else
						ObjectiveService.Broadcast(string.format("[DISPATCH] Dampener stabilized (%d/%d). Watch your noise.", dampenersDone, Config.DampenersTotal))
					end
				end
			else
				NoiseService.AddBurst(player, Config.TuneFailNoiseBurst, att.stationPos)
				NoiseService.AddWorldNoise(att.stationPos, Config.TuneFailNoiseBurst, 4.0)
				fireAudioCue({ key = "TuneFailSpike", position = att.stationPos, maxDist = 115, volume = 0.85 })
				local reason = if not inTime then "SIGNAL WINDOW EXPIRED - NOISE SPIKE!" else "WAVEFORM MISALIGNED - NOISE SPIKE!"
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

		-- ACT 2 PANEL A: Mimic Spoof Filter validation
		if att.kind == "Act2PatternFilter" then
			if currentAct ~= 2 then
				dropAttempt(player, att)
				return
			end
			local routeKey = att.routeKey or ""
			local r = routeStates[routeKey]
			if not r or r.completed then
				dropAttempt(player, att)
				return
			end
			local chosen = tonumber(p.channel)
			if chosen ~= 1 and chosen ~= 2 then return end

			if chosen == r.realChannel then
				activeAttempts[player] = nil
				r.verifiedBy[player] = true
				updateRouterScreenGui(r.panelModel, string.upper(routeKey) .. " PANEL A // VERIFIED", r.pattern, false)
				blinkRouterToneKeys(r.panelModel, r.pattern)
				fireAudioCue({ key = "TuneLock", position = att.stationPos, maxDist = 65, volume = 0.72, pitch = 1.15 })
				if rem then
					rem:FireClient(player, {
						kind = "Act2PatternRead",
						stationId = routeKey,
						stationName = routeKey .. " Bypass Panel A",
						isSolo = isSoloMatch,
						pattern = r.pattern,
						patternLen = r.patternLen,
					})
				end
			else
				-- Picked the Mimic spoof! Trigger whisper + moderate noise + scramble slots
				NoiseService.AddBurst(player, Config.RouteMimicRejectNoiseBurst, att.stationPos)
				NoiseService.AddWorldNoise(att.stationPos, Config.RouteMimicRejectNoiseBurst, 3.0)
				fireAudioCue({ key = "MimicWhisperHelp", position = att.stationPos, maxDist = 75, volume = 0.72 }, player)
				fireAudioCue({ key = "TuneFailSpike", position = att.stationPos, maxDist = 80, volume = 0.65 })
				r.realChannel = math.random(1, 2)
				r.decoyPattern = generateRoutePattern(r.patternLen, r.pattern)
				r.mimicTelemetry = MIMIC_TELEMETRY_TELLS[math.random(1, #MIMIC_TELEMETRY_TELLS)]
				att.expiresAt = now + 45.0
				if rem then
					rem:FireClient(player, buildPatternInterceptPayload(
						att.attemptId,
						r,
						"MIMIC SPOOF SELECTED - NOISE SPIKE! Check for POSITIVE carrier Hz & valid checksum."
					))
				end
			end
			return
		end

		-- ACT 2 CONSOLE B: 5/6-Tone Sequence + Mimic Handshake validation
		if att.kind == "Act2Route" then
			if currentAct ~= 2 then
				dropAttempt(player, att)
				return
			end
			local routeKey = att.routeKey or ""
			local r = routeStates[routeKey]
			if not r or r.completed then
				dropAttempt(player, att)
				return
			end

			if att.routeStage == "Sequence" then
				if typeof(p.sequence) ~= "table" then return end
				local seq = p.sequence :: { any }
				if #seq ~= r.patternLen then return end

				local validSet = Config.RouteToneHz
				local matched = true
				local cleanSeq: { string } = {}
				for i = 1, r.patternLen do
					local t = seq[i]
					if typeof(t) ~= "string" or validSet[t] == nil then return end
					cleanSeq[i] = t
					if t ~= r.pattern[i] then
						matched = false
					end
				end

				blinkRouterToneKeys(r.relayModel, cleanSeq)

				if matched then
					-- Advance directly into Stage 2: Mimic Handshake verification!
					local pulses = generateHandshakePulses(r.handshakeCount)
					att.routeStage = "Handshake"
					att.handshakePulses = pulses
					att.handshakeIndex = 1
					att.issuedAt = now
					att.expiresAt = now + 40.0
					fireAudioCue({ key = "TuneLock", position = att.stationPos, maxDist = 65, volume = 0.72, pitch = 1.12 })
					if rem then
						rem:FireClient(player, {
							kind = "Act2HandshakeStep",
							attemptId = att.attemptId,
							stationId = routeKey,
							pulseIndex = 1,
							pulsesTotal = #pulses,
							pulse = {
								tone = pulses[1].tone,
								hzText = pulses[1].hzText,
								telemetry = pulses[1].telemetry,
							},
							windowSec = 40.0,
							message = "CODE ACCEPTED! FILTER MIMIC INTERFERENCE PULSES (1/" .. tostring(#pulses) .. ")",
						})
					end
				else
					if isSoloMatch then
						att.expiresAt = now + 60.0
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
						NoiseService.AddBurst(player, Config.RouteFailNoiseBurst, att.stationPos)
						NoiseService.AddWorldNoise(att.stationPos, Config.RouteFailNoiseBurst, 3.5)
						fireAudioCue({ key = "TuneFailSpike", position = att.stationPos, maxDist = 105, volume = 0.82 })
						refreshRoutePatternAndDecoy(r)
						updateRouterScreenGui(r.panelModel, string.upper(routeKey) .. " PANEL A // INTERCEPT", nil, false, "SIGNAL ROTATED\nRE-FILTER PANEL A")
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
			elseif att.routeStage == "Handshake" then
				local decision = p.decision
				if decision ~= "Accept" and decision ~= "Reject" then return end
				local pulses = att.handshakePulses
				local idx = att.handshakeIndex or 1
				if not pulses or not pulses[idx] then
					dropAttempt(player, att)
					return
				end
				local pulse = pulses[idx]
				local expected = if pulse.isMimic then "Reject" else "Accept"

				if decision == expected then
					if idx < #pulses then
						local nextIdx = idx + 1
						att.handshakeIndex = nextIdx
						att.expiresAt = now + 35.0
						fireAudioCue({ key = "TuneLock", position = att.stationPos, maxDist = 55, volume = 0.6, pitch = 1.05 + nextIdx * 0.08 }, player)
						if rem then
							rem:FireClient(player, {
								kind = "Act2HandshakeStep",
								attemptId = att.attemptId,
								stationId = routeKey,
								pulseIndex = nextIdx,
								pulsesTotal = #pulses,
								pulse = {
									tone = pulses[nextIdx].tone,
									hzText = pulses[nextIdx].hzText,
									telemetry = pulses[nextIdx].telemetry,
								},
								windowSec = 35.0,
								message = string.format("PULSE %d/%d VERIFIED! INSPECT NEXT CARRIER...", idx, #pulses),
							})
						end
					else
						-- All handshake pulses cleared -> Complete Relay!
						activeAttempts[player] = nil
						r.completed = true
						relaysDone += 1
						if r.relayModel then
							r.relayModel:SetAttribute("Completed", true)
							setModelVisualState(r.relayModel, Config.Colors.CyanZero, false)
							updateRouterScreenGui(r.relayModel, string.upper(routeKey) .. " CONSOLE B", nil, true, "RELAY ROUTED")
						end
						if r.panelModel then
							setModelVisualState(r.panelModel, Config.Colors.CyanZero, false)
							updateRouterScreenGui(r.panelModel, string.upper(routeKey) .. " PANEL A", nil, true, "RELAY ROUTED")
						end
						if r.doorPart and r.doorPart.Parent then
							local door = r.doorPart
							local doorPos = door.Position
							local pfMod = door:FindFirstChildOfClass("PathfindingModifier")
							if pfMod then pfMod.PassThrough = true end
							door.CanCollide = false
							TweenService:Create(door, TweenInfo.new(1.5, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
								Position = doorPos + Vector3.new(0, 14, 0),
								Transparency = 0.55,
							}):Play()
							fireAudioCue({ key = "SoundproofDoorUnlock", position = doorPos, maxDist = 110, volume = 0.85 })
						end
						if r.doorLight then r.doorLight.Color = Config.Colors.CyanZero end
						NoiseService.AddBurst(player, Config.NoiseInteractBurst, att.stationPos)
						fireAudioCue({ key = "TuneLock", position = att.stationPos, maxDist = 90, volume = 0.85 })
						if rem then
							rem:FireClient(player, {
								kind = "Act2RouteResult",
								ok = true,
								stationId = routeKey,
								message = if routeKey == "Archive" then "ARCHIVE OVERRIDE ROUTED!" else "SIGNAL ROUTED - SOUNDPROOF DOOR OPENED!",
							})
						end

						if relaysDone >= Config.RelaysTotal then
							currentAct = 3
							triggerAct3CoreOpen()
							if onActAdvanceCb then onActAdvanceCb(3) end
							ObjectiveService.Broadcast(Config.Acts[3].radio)
						else
							ObjectiveService.Broadcast(string.format("[DISPATCH] %s Bypass Relay routed (%d/%d)!", routeKey, relaysDone, Config.RelaysTotal))
						end
					end
				else
					-- Wrong handshake decision -> reset handshake pulses (keep sequence already passed!)
					local burst = if isSoloMatch then 22 else Config.RouteHandshakeFailNoiseBurst
					NoiseService.AddBurst(player, burst, att.stationPos)
					if not isSoloMatch then
						NoiseService.AddWorldNoise(att.stationPos, burst, 3.0)
					end
					fireAudioCue({ key = "TuneFailSpike", position = att.stationPos, maxDist = 90, volume = 0.72 })
					local freshPulses = generateHandshakePulses(r.handshakeCount)
					att.handshakePulses = freshPulses
					att.handshakeIndex = 1
					att.expiresAt = now + 40.0
					if rem then
						rem:FireClient(player, {
							kind = "Act2HandshakeStep",
							attemptId = att.attemptId,
							stationId = routeKey,
							pulseIndex = 1,
							pulsesTotal = #freshPulses,
							pulse = {
								tone = freshPulses[1].tone,
								hzText = freshPulses[1].hzText,
								telemetry = freshPulses[1].telemetry,
							},
							windowSec = 40.0,
							failed = true,
							message = "HANDSHAKE MISMATCH - RETRYING! Accept POSITIVE Hz, Reject NEGATIVE/ECHO spoofs.",
						})
					end
				end
				return
			end
		end

		-- ACT 3: Multi-Hit Needle Alignment (Substation Breakers, Ordered Phase Panels, Central Core Purge)
		if att.kind == "Act3Breaker" or att.kind == "Act3Phase" or att.kind == "Act3CorePurge" then
			if currentAct ~= 3 then
				dropAttempt(player, att)
				return
			end
			if att.kind == "Act3Breaker" and att.stationModel:GetAttribute("Completed") == true then
				dropAttempt(player, att) -- a teammate finished this breaker first: must not count twice
				return
			end
			if att.kind == "Act3Phase" and phaseLockedForever then
				dropAttempt(player, att)
				return
			end
			if att.kind == "Act3CorePurge" and (not corePurgeReady or corePurged) then
				dropAttempt(player, att)
				return
			end
			if not isFiniteNumber(p.needleValue) then return end
			local val = math.clamp(p.needleValue :: number, 0, 100)
			local inTime = (elapsed >= Config.PhaseMinSolveSec) and (now <= att.expiresAt + 1.5)
			local aligned = math.abs(val - (att.targetZoneCenter or 50)) <= ((att.targetZoneTol or Config.PhaseAlignTol) + 2)

			if inTime and aligned then
				local hitIdx = att.hitIndex or 1
				local hitsReq = att.hitsRequired or 3

				if hitIdx < hitsReq then
					-- Advance to next lock hit inside the same console session
					local nextHit = hitIdx + 1
					local nextCenter = math.random(22, 78)
					local nextTol = if att.kind == "Act3Phase"
						then (Config.PhaseAlignTolByHit[nextHit] or 15)
						elseif att.kind == "Act3CorePurge" then math.max(12, Config.CorePurgeTol - (nextHit - 1))
						else Config.SubBreakerTol
					local nextSpeed = if att.kind == "Act3Phase"
						then (Config.PhaseNeedleSpeedByHit[nextHit] or 76)
						elseif att.kind == "Act3CorePurge" then (76 + (nextHit - 1) * 8)
						else (60 + (nextHit - 1) * 8)

					att.hitIndex = nextHit
					att.bandStartedAt = now
					att.issuedAt = now
					att.expiresAt = now + 24.0
					att.targetZoneCenter = nextCenter
					att.targetZoneTol = nextTol
					att.needleSpeed = nextSpeed
					fireAudioCue({ key = "TuneLock", position = att.stationPos, maxDist = 75, volume = 0.70, pitch = 1.0 + nextHit * 0.1 })
					if rem then
						rem:FireClient(player, {
							kind = "Act3HitAdvance",
							attemptId = att.attemptId,
							stationId = att.stationId,
							hitIndex = nextHit,
							hitsRequired = hitsReq,
							targetZoneCenter = nextCenter,
							targetZoneTol = nextTol,
							needleSpeed = nextSpeed,
							windowSec = 24.0,
							message = string.format("LOCK %d/%d CONFIRMED! HOLD STEADY FOR LOCK %d...", hitIdx, hitsReq, nextHit),
						})
					end
					return
				end

				-- Final hit succeeded!
				activeAttempts[player] = nil
				NoiseService.AddBurst(player, Config.NoiseInteractBurst + 8, att.stationPos)
				fireAudioCue({ key = "TuneLock", position = att.stationPos, maxDist = 100, volume = 0.88 })

				if att.kind == "Act3Breaker" then
					att.stationModel:SetAttribute("Completed", true)
					subBreakersDone += 1
					setModelVisualState(att.stationModel, Config.Colors.CyanZero, false)
					if rem then
						rem:FireClient(player, {
							kind = "Act3PhaseResult",
							ok = true,
							stationId = att.stationId,
							message = string.format("SUBSTATION BREAKER RESTORED (%d/%d)", subBreakersDone, Config.SubBreakersTotal),
						})
					end
					if subBreakersDone >= Config.SubBreakersTotal then
						for id, m in pairs(phasePanelModels) do
							setModelVisualState(m, Config.Colors.WarnAmber, true)
							local pp = if m.PrimaryPart then m.PrimaryPart:FindFirstChildOfClass("ProximityPrompt") else nil
							if pp then
								pp.ObjectText = (Config.PhaseStationLabels[id] or id) .. " - Align Phase"
							end
						end
						ObjectiveService.Broadcast("[DISPATCH] Substation power restored! Prime all 4 Phase Consoles in the Clue Sequence order!")
					else
						ObjectiveService.Broadcast(string.format("[DISPATCH] Substation Breaker restored (%d/%d). Flip the second breaker in West Substation!", subBreakersDone, Config.SubBreakersTotal))
					end
				elseif att.kind == "Act3Phase" then
					local holdWindow = if isSoloMatch then Config.PhaseHoldWindowSolo else Config.PhaseHoldWindowCoop
					phasePrimedUntil[att.stationId] = now + holdWindow
					-- Refresh previously primed consoles by bonus seconds so steady solo chains stay fair
					for id, exp in pairs(phasePrimedUntil) do
						if id ~= att.stationId and exp > now then
							phasePrimedUntil[id] = math.min(now + holdWindow, exp + Config.PhaseHoldRefreshBonus)
						end
					end
					setModelVisualState(att.stationModel, Config.Colors.CyanZero, true)
					local primedCount = getPrimedCountAndMap()
					phaseDone = primedCount
					if rem then
						rem:FireClient(player, {
							kind = "Act3PhaseResult",
							ok = true,
							stationId = att.stationId,
							message = string.format("%s PRIMED (%ds HOLD)", Config.PhaseStationShortLabels[att.stationId] or att.stationId, math.floor(holdWindow)),
						})
					end
					if primedCount >= Config.PhasePanelsTotal then
						unlockCorePurgeConsole()
					else
						local nextIdx = getNextRequiredPhaseIndex()
						local nextHint = if nextIdx and discoveredClues[nextIdx]
							then (Config.PhaseStationLabels[phaseOrder[nextIdx]] or phaseOrder[nextIdx])
							else string.format("Step #%d (check Clue Terminals)", nextIdx or 1)
						ObjectiveService.Broadcast(string.format("[ALERT] %s PRIMED (%d/%d)! Next in sequence: %s.", Config.PhaseStationShortLabels[att.stationId] or att.stationId, primedCount, Config.PhasePanelsTotal, nextHint))
					end
				elseif att.kind == "Act3CorePurge" then
					if rem then
						rem:FireClient(player, {
							kind = "Act3PhaseResult",
							ok = true,
							stationId = att.stationId,
							message = "ZERO-POINT CORE PURGED - AIRLOCK UNSEALED!",
						})
					end
					unlockEmergencyExit()
				end
			else
				NoiseService.AddBurst(player, Config.PhaseFailNoiseBurst, att.stationPos)
				NoiseService.AddWorldNoise(att.stationPos, Config.PhaseFailNoiseBurst, 3.5)
				fireAudioCue({ key = "TuneFailSpike", position = att.stationPos, maxDist = 110, volume = 0.85 })
				local expired = now > att.expiresAt + 1.5
				if not expired then
					-- Reset current console streak back to hit 1 with fresh target
					att.hitIndex = 1
					att.bandStartedAt = now
					att.targetZoneCenter = math.random(24, 76)
					att.targetZoneTol = if att.kind == "Act3Phase" then (Config.PhaseAlignTolByHit[1] or 19)
						elseif att.kind == "Act3CorePurge" then Config.CorePurgeTol
						else Config.SubBreakerTol
					att.needleSpeed = if att.kind == "Act3Phase" then (Config.PhaseNeedleSpeedByHit[1] or 62)
						elseif att.kind == "Act3CorePurge" then 76
						else 60
				end
				if rem then
					rem:FireClient(player, {
						kind = "Act3PhaseResult",
						ok = false,
						stationId = att.stationId,
						resetToHit1 = not expired,
						targetZoneCenter = att.targetZoneCenter,
						targetZoneTol = att.targetZoneTol,
						needleSpeed = att.needleSpeed,
						message = if expired then "SIGNAL WINDOW EXPIRED - NOISE SPIKE!" else "PHASE SLIP - NOISE SPIKE! LOCK STREAK RESET.",
					})
				end
				if expired then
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
	local dampenersOut: { [string]: any } = {}
	for sid, m in pairs(dampenerModels) do
		dampenersOut[sid] = {
			powered = m:GetAttribute("Powered") == true,
			bandsCompleted = tonumber(m:GetAttribute("BandsCompleted")) or 0,
			completed = m:GetAttribute("Completed") == true,
			pos = if m.PrimaryPart then m.PrimaryPart.Position else nil,
		}
	end
	local fusesOut: { [string]: any } = {}
	for fid, m in pairs(fuseModels) do
		fusesOut[fid] = {
			consumed = fuseConsumed[fid] == true,
			carried = fuseCarriedBy[fid] ~= nil,
			pos = if m.PrimaryPart then m.PrimaryPart.Position else nil,
		}
	end
	local routesOut: { [string]: any } = {}
	for k, r in pairs(routeStates) do
		routesOut[k] = {
			pattern = r.pattern,
			decoyPattern = r.decoyPattern,
			realChannel = r.realChannel,
			patternLen = r.patternLen,
			handshakeCount = r.handshakeCount,
			requiresOverrideKey = r.requiresOverrideKey,
			checksumHz = r.checksumHz,
			completed = r.completed,
			panelPos = if (r.panelModel and r.panelModel.PrimaryPart) then r.panelModel.PrimaryPart.Position else nil,
			relayPos = if (r.relayModel and r.relayModel.PrimaryPart) then r.relayModel.PrimaryPart.Position else nil,
		}
	end
	local breakersOut: { [string]: any } = {}
	for bid, m in pairs(subBreakerModels) do
		breakersOut[bid] = {
			completed = m:GetAttribute("Completed") == true,
			pos = if m.PrimaryPart then m.PrimaryPart.Position else nil,
		}
	end
	local cluesOut: { [number]: any } = {}
	for idx, m in pairs(clueTerminalModels) do
		cluesOut[idx] = {
			inspected = discoveredClues[idx] == true,
			stationId = phaseOrder[idx],
			pos = if m.PrimaryPart then m.PrimaryPart.Position else nil,
		}
	end
	local phasesOut: { [string]: any } = {}
	for sid, m in pairs(phasePanelModels) do
		phasesOut[sid] = {
			primed = (phasePrimedUntil[sid] or 0) > os.clock() or phaseLockedForever,
			pos = if m.PrimaryPart then m.PrimaryPart.Position else nil,
		}
	end

	local curFreq, curPhase = nil, nil
	if att and att.kind == "Act1Tune" then
		curFreq, curPhase = computeDriftedTarget(att, os.clock())
	end

	return {
		act = currentAct,
		isSolo = isSoloMatch,
		dampenersDone = dampenersDone,
		dampenersTotal = Config.DampenersTotal,
		fusesInstalled = fusesInstalled,
		carryingFuse = tostring(player:GetAttribute("CarryingFuse") or ""),
		dampeners = dampenersOut,
		fuses = fusesOut,
		relaysDone = relaysDone,
		relaysTotal = Config.RelaysTotal,
		archiveKeyInstalled = archiveKeyInstalled,
		carryingOverrideKey = player:GetAttribute("CarryingOverrideKey") == true,
		overrideKeyPos = if (overrideKeyModel and overrideKeyModel.PrimaryPart) then overrideKeyModel.PrimaryPart.Position else nil,
		routes = routesOut,
		subBreakersDone = subBreakersDone,
		subBreakers = breakersOut,
		phaseOrder = phaseOrder,
		clues = cluesOut,
		phasePanels = phasesOut,
		phaseDone = phaseDone,
		corePurgeReady = corePurgeReady,
		corePurged = corePurged,
		coreConsolePos = if (coreConsoleModel and coreConsoleModel.PrimaryPart) then coreConsoleModel.PrimaryPart.Position else nil,
		exitUnlocked = exitUnlocked,
		escapeTimer = escapeTimer,
		attempt = if att then {
			attemptId = att.attemptId,
			kind = att.kind,
			stationId = att.stationId,
			bandIndex = att.bandIndex,
			bandsTotal = att.bandsTotal,
			targetFreq = curFreq or att.targetFreq,
			targetPhase = curPhase or att.targetPhase,
			routeStage = att.routeStage,
			handshakeIndex = att.handshakeIndex,
			handshakeExpected = if (att.handshakePulses and att.handshakeIndex and att.handshakePulses[att.handshakeIndex])
				then (if att.handshakePulses[att.handshakeIndex].isMimic then "Reject" else "Accept")
				else nil,
			hitIndex = att.hitIndex,
			hitsRequired = att.hitsRequired,
			targetZoneCenter = att.targetZoneCenter,
		} else nil,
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
	fusesInstalled = 0
	relaysDone = 0
	archiveKeyInstalled = false
	subBreakersDone = 0
	phaseDone = 0
	corePurgeReady = false
	corePurged = false
	phaseLockedForever = false
	exitUnlocked = false
	escapeTimer = 0
	logsFoundCount = 0
	table.clear(collectedLogIds)
	table.clear(extractedPlayers)
	table.clear(activeAttempts)
	table.clear(dampenerModels)
	table.clear(fuseModels)
	table.clear(fuseCarriedBy)
	table.clear(fuseConsumed)
	overrideKeyModel = nil
	overrideKeyCarriedBy = nil
	table.clear(routeStates)
	table.clear(subBreakerModels)
	table.clear(clueTerminalModels)
	table.clear(phasePanelModels)
	coreConsoleModel = nil
	table.clear(phaseOrder)
	table.clear(discoveredClues)
	table.clear(phasePrimedUntil)
	table.clear(blastDoors)
	table.clear(rescueCrateClaimed)

	for _, p in ipairs(Players:GetPlayers()) do
		p:SetAttribute("CarryingFuse", "")
		p:SetAttribute("CarryingOverrideKey", false)
	end

	local inter = mapFolder:FindFirstChild("Interactive")
	if not inter then return end

	-- Bind Act 1 Dampeners (5 total; 3 require Harmonic Fuse Cells)
	local dampeners = inter:FindFirstChild("Dampeners")
	if dampeners then
		for _, m in ipairs(dampeners:GetChildren()) do
			if m:IsA("Model") and m.PrimaryPart then
				local sid = m.Name
				dampenerModels[sid] = m
				local needsFuse = Config.DampenerFuseRequired[sid] == true
				m:SetAttribute("Completed", false)
				m:SetAttribute("Powered", not needsFuse)
				m:SetAttribute("BandsCompleted", 0)
				local pp = m.PrimaryPart:FindFirstChildOfClass("ProximityPrompt")
				if pp then
					local baseName = if pp.ObjectText ~= "" then string.gsub(pp.ObjectText, "%s+[—%-].*$", "") else "Acoustic Dampener"
					m:SetAttribute("BasePromptName", baseName)
					pp.HoldDuration = Config.DampenerHoldDuration
					table.insert(connections, pp.Triggered:Connect(function(player: Player)
						ObjectiveService.StartDampenerTuning(player, sid)
					end))
				end
				setModelVisualState(m, if needsFuse then Color3.fromRGB(185, 52, 46) else Config.Colors.WarnAmber, true)
				updateDampenerPrompt(m)
			end
		end
	end

	-- Bind Act 1 Harmonic Fuse Cells
	local fusesFolder = inter:FindFirstChild("FuseCells")
	if fusesFolder then
		for _, m in ipairs(fusesFolder:GetChildren()) do
			if m:IsA("Model") and m.PrimaryPart then
				local fid = m.Name
				fuseModels[fid] = m
				fuseConsumed[fid] = false
				fuseCarriedBy[fid] = nil
				setItemModelVisible(m, true, true)
				local pp = m.PrimaryPart:FindFirstChildOfClass("ProximityPrompt")
				if pp then
					pp.ActionText = "Take Harmonic Fuse Cell"
					pp.HoldDuration = 0.25
					pp.Enabled = true
					table.insert(connections, pp.Triggered:Connect(function(player: Player)
						ObjectiveService.PickupFuseCell(player, fid)
					end))
				end
			end
		end
	end

	-- Bind Act 2 Relays (West, East, Archive)
	local relays = inter:FindFirstChild("Relays")
	if relays then
		for _, m in ipairs(relays:GetChildren()) do
			if m:IsA("Model") and m.PrimaryPart then
				m:SetAttribute("Completed", false)
				local routeKey = if m.Name == "RZ_PH_Relay_01" then "West"
					elseif m.Name == "RZ_PH_Relay_02" then "East"
					else "Archive"
				local pp = m.PrimaryPart:FindFirstChildOfClass("ProximityPrompt")
				if pp then
					pp.ObjectText = routeKey .. " Routing Console B"
					pp.ActionText = "Enter Routing Pattern"
					pp.Enabled = false
					pp.HoldDuration = Config.RelayHoldDuration
					table.insert(connections, pp.Triggered:Connect(function(player: Player)
						ObjectiveService.StartAct2RoutingConsole(player, routeKey)
					end))
				end
			end
		end
	end

	-- Bind Act 2 Core Override Keycard (hidden until Act 2 starts)
	local keysFolder = inter:FindFirstChild("CipherKeys")
	if keysFolder then
		local keyModel = keysFolder:FindFirstChild("RZ_PH_OverrideKey_01")
		if keyModel and keyModel:IsA("Model") and keyModel.PrimaryPart then
			overrideKeyModel = keyModel
			setItemModelVisible(keyModel, false, false)
			local pp = keyModel.PrimaryPart:FindFirstChildOfClass("ProximityPrompt")
			if pp then
				pp.ActionText = "Take Core Override Keycard"
				pp.HoldDuration = 0.25
				pp.Enabled = false
				table.insert(connections, pp.Triggered:Connect(function(player: Player)
					ObjectiveService.PickupOverrideKey(player)
				end))
			end
		end
	end

	-- Bind Act 3 Core System (4 Phase Panels, 2 Substation Breakers, 4 Clue Terminals, Central Core Console)
	local coreSys = inter:FindFirstChild("CoreSystem")
	if coreSys then
		for _, m in ipairs(coreSys:GetChildren()) do
			if m:IsA("Model") and m.PrimaryPart then
				if string.sub(m.Name, 1, 16) == "RZ_PH_PhasePanel" then
					local sid = m.Name
					phasePanelModels[sid] = m
					phasePrimedUntil[sid] = 0
					m:SetAttribute("Completed", false)
					local pp = m.PrimaryPart:FindFirstChildOfClass("ProximityPrompt")
					if pp then
						pp.ObjectText = (Config.PhaseStationLabels[sid] or sid) .. " - Align Phase"
						pp.ActionText = "Align Phase"
						pp.HoldDuration = Config.PhaseHoldDuration
						pp.Enabled = false
						table.insert(connections, pp.Triggered:Connect(function(player: Player)
							ObjectiveService.StartAct3PhaseAlign(player, sid)
						end))
					end
				elseif string.sub(m.Name, 1, 16) == "RZ_PH_SubBreaker" then
					local bid = m.Name
					subBreakerModels[bid] = m
					m:SetAttribute("Completed", false)
					local pp = m.PrimaryPart:FindFirstChildOfClass("ProximityPrompt")
					if pp then
						pp.ActionText = "Reset Substation Breaker"
						pp.HoldDuration = 0.3
						pp.Enabled = false
						table.insert(connections, pp.Triggered:Connect(function(player: Player)
							ObjectiveService.StartAct3SubBreaker(player, bid)
						end))
					end
				elseif string.sub(m.Name, 1, 18) == "RZ_PH_ClueTerminal" then
					local clueIdx = tonumber(m:GetAttribute("ClueIndex")) or tonumber(string.sub(m.Name, -2)) or 1
					clueTerminalModels[clueIdx] = m
					m:SetAttribute("ClueInspected", false)
					local pp = m.PrimaryPart:FindFirstChildOfClass("ProximityPrompt")
					if pp then
						pp.ActionText = "Inspect Sequence Clue"
						pp.HoldDuration = 0.2
						pp.Enabled = false
						table.insert(connections, pp.Triggered:Connect(function(player: Player)
							ObjectiveService.InspectAct3Clue(player, clueIdx)
						end))
					end
				elseif m.Name == "RZ_PH_CoreConsole" then
					coreConsoleModel = m
					local existingPp = m.PrimaryPart:FindFirstChildOfClass("ProximityPrompt")
					if existingPp then existingPp:Destroy() end
					local pp = Instance.new("ProximityPrompt")
					pp.ActionText = "Initiate Zero-Point Core Purge"
					pp.ObjectText = "Central Core Console"
					pp.HoldDuration = 0.35
					pp.MaxActivationDistance = 16
					pp.RequiresLineOfSight = false
					pp.Enabled = false
					pp.Parent = m.PrimaryPart
					table.insert(connections, pp.Triggered:Connect(function(player: Player)
						ObjectiveService.StartAct3CorePurge(player)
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
	for _, c in pairs(playerAliveConns) do
		c:Disconnect()
	end
	table.clear(playerAliveConns)
	for _, p in ipairs(Players:GetPlayers()) do
		p:SetAttribute("CarryingFuse", "")
		p:SetAttribute("CarryingOverrideKey", false)
	end
	table.clear(activeAttempts)
	table.clear(phasePrimedUntil)
	table.clear(blastDoors)
	table.clear(routeStates)
	table.clear(fuseCarriedBy)
	table.clear(fuseConsumed)
	table.clear(discoveredClues)
	table.clear(phaseOrder)
	currentAct = 0
	corePurgeReady = false
	corePurged = false
	phaseLockedForever = false
	exitUnlocked = false
	escapeTimer = 0
	Shared:SetAttribute("EscapeTimer", 0)
	Shared:SetAttribute("Act3SubBreakersDone", 0)
	Shared:SetAttribute("Act3CorePurgeReady", false)
	Shared:SetAttribute("Act3NextPhase", "")
	Shared:SetAttribute("Act3CluesFound", 0)
end

return ObjectiveService
