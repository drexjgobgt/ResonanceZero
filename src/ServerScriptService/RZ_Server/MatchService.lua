--!strict
-- ServerScriptService.RZ_Server.MatchService
-- Orchestrates MatchState transitions: Lobby -> Countdown -> Descending (28.8s playable lift scene) -> Act1..3 -> Ending -> Lobby

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local ServerStorage = game:GetService("ServerStorage")
local TeleportService = game:GetService("TeleportService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local MatchEndRemote = Remotes:WaitForChild("MatchEnd") :: RemoteEvent
local ChaseCueRemote = Remotes:WaitForChild("ChaseCue") :: RemoteEvent
local LiftSequenceRemote = Remotes:WaitForChild("LiftSequence", 10) :: RemoteEvent?
local CutsceneRemote = Remotes:WaitForChild("CutsceneEvent", 10) :: RemoteEvent?

local NoiseService = require(script.Parent:WaitForChild("NoiseService"))
local HideService = require(script.Parent:WaitForChild("HideService"))
local JumpscareService = require(script.Parent:WaitForChild("JumpscareService"))
local ObjectiveService = require(script.Parent:WaitForChild("ObjectiveService"))
local EntityService = require(script.Parent:WaitForChild("EntityService"))
local DataService = require(script.Parent:WaitForChild("DataService"))
local PhantomScareService = require(script.Parent:WaitForChild("PhantomScareService"))
local MonetizationService = require(script.Parent:WaitForChild("MonetizationService"))

local MatchService = {}

local activeParticipants: { Player } = {}
local matchStartTime = 0
local matchToken = 0
local onLobbyResetCb: (() -> ())? = nil
local studioFastLift = false
local cutsceneToken = 0
local cutsceneSkippedBy: { [Player]: boolean } = {}
local cutsceneActive = false
-- Sequential cutscene queue (reveal shots, then sight-return cutscenes) so they never overlap
local cutsceneQueue: { () -> () } = {}
local cutsceneQueueRunning = false
local cutsceneEpoch = 0

-- Per-player revive offer tokens (offer opens when THAT player loses their last life)
local reviveOfferTokens: { [Player]: number } = {}
local reviveOfferHardEnd: { [Player]: number } = {} -- server time after which prompts stop extending the offer
local REVIVE_PROMPT_GRACE_SEC = 30
local REVIVE_OFFER_MAX_SEC = 120
local revealInvulnerable: { [Player]: boolean } = {} -- made invulnerable by the running reveal, not by respawn grace
-- Spectator streaming anchors (StreamingEnabled: keep the spectated area replicated)
local spectateFocus: { [Player]: BasePart } = {}

-- Match server (reserved server) squad & return-to-lobby teleport state
local matchServerInitialized = false
local matchServerStarted = false
local expectedSquadSet: { [number]: boolean }? = nil
local expectedSquadCount = 0
local acceptedMatchPlayers: { Player } = {}
local rejectedMatchPlayers: { [Player]: boolean } = {}
local matchWaitToken = 0
local matchWaitCharConns: { [Player]: RBXScriptConnection } = {}
local matchWaitHeldPlayers: { [Player]: boolean } = {}
local pendingReturnTeleports: { [Player]: { retried: boolean } } = {}
local releaseAllMatchWaitHolds: () -> ()

local function isMatchServer(): boolean
	return workspace:GetAttribute("RZ_ServerRole") == "Match"
end

function MatchService.IsMatchServer(): boolean
	return isMatchServer()
end

local function teleportPlayersToPublicLobby(playersToSend: { Player })
	if RunService:IsStudio() then
		-- Studio cannot call TeleportService; fall back to local lobby placement
		for _, p in ipairs(playersToSend) do
			if p.Parent == Players then
				MatchService.TeleportToLobby(p)
			end
		end
		return
	end

	local valid: { Player } = {}
	for _, p in ipairs(playersToSend) do
		if p.Parent == Players and not pendingReturnTeleports[p] then
			pendingReturnTeleports[p] = { retried = false }
			table.insert(valid, p)
		end
	end
	if #valid == 0 then return end

	local placeId = game.PlaceId
	task.spawn(function()
		local ok, err = pcall(function()
			-- No access code / no ReservedServerId -> public lobby server of this place
			TeleportService:TeleportAsync(placeId, valid)
		end)
		if not ok then
			warn("[MatchService] Return-to-lobby TeleportAsync failed: " .. tostring(err))
			task.wait(1.5)
			for _, p in ipairs(valid) do
				local pending = pendingReturnTeleports[p]
				if p.Parent == Players and pending and not pending.retried then
					pending.retried = true
					local rOk, rErr = pcall(function()
						TeleportService:TeleportAsync(placeId, { p })
					end)
					if not rOk then
						warn("[MatchService] Return-to-lobby retry failed for " .. p.Name .. ": " .. tostring(rErr))
						pendingReturnTeleports[p] = nil
					end
				else
					pendingReturnTeleports[p] = nil
				end
			end
		end
	end)
end

local function onReturnTeleportInitFailed(
	player: Player,
	teleportResult: Enum.TeleportResult,
	errorMessage: string,
	_placeId: number,
	_teleportOptions: TeleportOptions
)
	local pending = pendingReturnTeleports[player]
	if not pending then return end

	warn(string.format(
		"[MatchService] Return-to-lobby TeleportInitFailed for %s (%s): %s (retried=%s)",
		player.Name,
		tostring(teleportResult),
		tostring(errorMessage),
		tostring(pending.retried)
	))

	if player.Parent ~= Players then
		pendingReturnTeleports[player] = nil
		return
	end

	if not pending.retried then
		pending.retried = true
		local placeId = game.PlaceId
		task.delay(1.5, function()
			if pendingReturnTeleports[player] ~= pending then return end
			if player.Parent ~= Players then
				pendingReturnTeleports[player] = nil
				return
			end
			local ok, err = pcall(function()
				TeleportService:TeleportAsync(placeId, { player })
			end)
			if not ok then
				warn("[MatchService] Return-to-lobby retry threw for " .. player.Name .. ": " .. tostring(err))
				pendingReturnTeleports[player] = nil
			end
		end)
	else
		pendingReturnTeleports[player] = nil
	end
end

local function clearSpectateFocus(player: Player)
	local part = spectateFocus[player]
	if part then
		part:Destroy()
	end
	spectateFocus[player] = nil
	if player.Parent == Players then
		player.ReplicationFocus = nil
	end
end

local function closeReviveOffer(player: Player)
	reviveOfferTokens[player] = (reviveOfferTokens[player] or 0) + 1
	if player.Parent == Players then
		player:SetAttribute("ReviveOfferEndsAt", nil)
	end
end

local function isReviveOfferOpen(player: Player): boolean
	local endsAt = player:GetAttribute("ReviveOfferEndsAt")
	return typeof(endsAt) == "number" and workspace:GetServerTimeNow() < endsAt
end

function MatchService.SetLobbyResetCallback(fn: () -> ())
	onLobbyResetCb = fn
end

function MatchService.SetStudioFastLift(enabled: boolean)
	if RunService:IsStudio() then
		studioFastLift = enabled
	end
end

function MatchService.GetState(): string
	return tostring(Shared:GetAttribute("MatchState") or "Lobby")
end

function MatchService.GetParticipants(): { Player }
	return activeParticipants
end

local function setState(newState: string, actNum: number?)
	Shared:SetAttribute("MatchState", newState)
	if actNum ~= nil then
		Shared:SetAttribute("CurrentAct", actNum)
	end
end

local function fireLiftEvent(participants: { Player }, payload: { [string]: any })
	if not LiftSequenceRemote then
		LiftSequenceRemote = Remotes:FindFirstChild("LiftSequence") :: RemoteEvent?
	end
	if not LiftSequenceRemote then return end
	for _, p in ipairs(participants) do
		if p.Parent == Players then
			LiftSequenceRemote:FireClient(p, payload)
		end
	end
end

local function setLobbyElevatorDoors(closed: boolean, cutWhiteLight: boolean?)
	local lobby = workspace:FindFirstChild("Lobby")
	local cab = if lobby then lobby:FindFirstChild("RZ_PH_ElevatorCab") else nil
	if not cab then return end

	local leftDoor = cab:FindFirstChild("ElevatorDoorLeft")
	local rightDoor = cab:FindFirstChild("ElevatorDoorRight")
	local lampPart = cab:FindFirstChild("ElevatorLightPart")
	local lampLight = if lampPart then lampPart:FindFirstChildOfClass("PointLight") else nil

	local ti = TweenInfo.new(1.5, Enum.EasingStyle.Quad, Enum.EasingDirection.InOut)
	if leftDoor and leftDoor:IsA("BasePart") then
		local targetX = if closed then -6 else -15
		TweenService:Create(leftDoor, ti, { Position = Vector3.new(targetX, leftDoor.Position.Y, leftDoor.Position.Z) }):Play()
	end
	if rightDoor and rightDoor:IsA("BasePart") then
		local targetX = if closed then 6 else 15
		TweenService:Create(rightDoor, ti, { Position = Vector3.new(targetX, rightDoor.Position.Y, rightDoor.Position.Z) }):Play()
	end
	if lampPart and lampPart:IsA("BasePart") then
		if cutWhiteLight then
			lampPart.Color = Color3.fromRGB(28, 12, 12)
		else
			lampPart.Color = if closed then Config.Colors.DangerRed else Color3.fromRGB(120, 215, 235)
		end
	end
	if lampLight then
		if cutWhiteLight then
			lampLight.Enabled = false
		else
			lampLight.Enabled = true
			lampLight.Color = if closed then Config.Colors.DangerRed else Color3.fromRGB(120, 215, 235)
		end
	end
end

-- Creates runtime-only heavy steel doors across the Map LiftArrival south exit (Z=12)
-- without modifying Edit-mode Map/MapTemplate geometry.
local function createRuntimeArrivalDoors(mapFolder: Instance): (BasePart?, BasePart?)
	local runtimeFolder = mapFolder:FindFirstChild("RZ_RuntimeInteractive")
	if not runtimeFolder then
		runtimeFolder = Instance.new("Folder")
		runtimeFolder.Name = "RZ_RuntimeInteractive"
		runtimeFolder.Parent = mapFolder
	end
	local existing = runtimeFolder:FindFirstChild("ArrivalLiftDoors")
	if existing then existing:Destroy() end

	local container = Instance.new("Model")
	container.Name = "ArrivalLiftDoors"
	container.Parent = runtimeFolder

	local function makeLeaf(name: string, xPos: number): Part
		local p = Instance.new("Part")
		p.Name = name
		p.Size = Vector3.new(6.1, 12.2, 1.0)
		p.Position = Vector3.new(xPos, -293.8, 12.0)
		p.Anchored = true
		p.CanCollide = true
		p.Material = Enum.Material.DiamondPlate
		p.Color = Color3.fromRGB(48, 52, 56)
		p.Parent = container
		return p
	end

	local leftLeaf = makeLeaf("ArrivalDoorLeft", -3.05)
	local rightLeaf = makeLeaf("ArrivalDoorRight", 3.05)
	return leftLeaf, rightLeaf
end

-- Slowly grinds the arrival doors open with a jammed stutter before sliding wide open
local function openRuntimeArrivalDoors(leftLeaf: BasePart?, rightLeaf: BasePart?, token: number, scale: number)
	if not (leftLeaf and rightLeaf and leftLeaf.Parent and rightLeaf.Parent) then return end

	-- Step 1: crack open slightly and jam
	local tiCrack = TweenInfo.new(0.65 * scale, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	TweenService:Create(leftLeaf, tiCrack, { Position = Vector3.new(-4.3, leftLeaf.Position.Y, leftLeaf.Position.Z) }):Play()
	TweenService:Create(rightLeaf, tiCrack, { Position = Vector3.new(4.3, rightLeaf.Position.Y, rightLeaf.Position.Z) }):Play()
	task.wait(0.85 * scale)
	if matchToken ~= token then return end

	-- Step 2: small stutter twitch then grind wide open
	local tiStutter = TweenInfo.new(0.22 * scale, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
	TweenService:Create(leftLeaf, tiStutter, { Position = Vector3.new(-4.0, leftLeaf.Position.Y, leftLeaf.Position.Z) }):Play()
	TweenService:Create(rightLeaf, tiStutter, { Position = Vector3.new(4.0, rightLeaf.Position.Y, rightLeaf.Position.Z) }):Play()
	task.wait(0.28 * scale)
	if matchToken ~= token then return end

	leftLeaf.CanCollide = false
	rightLeaf.CanCollide = false
	local tiWide = TweenInfo.new(1.55 * scale, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut)
	TweenService:Create(leftLeaf, tiWide, { Position = Vector3.new(-9.6, leftLeaf.Position.Y, leftLeaf.Position.Z) }):Play()
	TweenService:Create(rightLeaf, tiWide, { Position = Vector3.new(9.6, rightLeaf.Position.Y, rightLeaf.Position.Z) }):Play()
end

local function resetMapFromTemplate(): Instance?
	local templates = ServerStorage:FindFirstChild("RZ_Templates")
	local mapTemplate = if templates then templates:FindFirstChild("MapTemplate") else nil
	if not mapTemplate then
		warn("[MatchService] MapTemplate missing in ServerStorage.RZ_Templates")
		return workspace:FindFirstChild("Map")
	end

	local oldMap = workspace:FindFirstChild("Map")
	if oldMap then
		oldMap:Destroy()
	end
	local freshMap = mapTemplate:Clone()
	freshMap.Name = "Map"
	freshMap.Parent = workspace
	return freshMap
end

local function teleportPlayerToCFrame(player: Player, cf: CFrame)
	local char = player.Character
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	if hrp and hrp:IsA("BasePart") then
		hrp.Anchored = false
		hrp.AssemblyLinearVelocity = Vector3.zero
		hrp.CFrame = cf
	end
	if hum then
		hum.WalkSpeed = Config.WalkSpeed
	end
end

local function getMaxLivesForDifficulty(): number
	local diff = tostring(Shared:GetAttribute("Difficulty") or "Standard")
	return if diff == "Hardcore" then Config.LivesHardcore else Config.LivesStandard
end

function MatchService.TeleportToLobby(player: Player)
	local maxLives = getMaxLivesForDifficulty()
	closeReviveOffer(player)
	clearSpectateFocus(player)
	player:SetAttribute("DeathPos", nil)
	player:SetAttribute("Alive", false)
	player:SetAttribute("InMatch", false)
	player:SetAttribute("Spectating", false)
	player:SetAttribute("Extracted", false)
	player:SetAttribute("Ready", false)
	player:SetAttribute("MaxLives", maxLives)
	player:SetAttribute("Lives", maxLives)
	player:SetAttribute("Invulnerable", false)
	HideService.ExitHide(player, true)
	NoiseService.ResetPlayer(player)

	local offsetX = math.random(-8, 8)
	local offsetZ = math.random(12, 22)
	teleportPlayerToCFrame(player, CFrame.new(offsetX, 4.5, offsetZ) * CFrame.Angles(0, math.pi, 0))
end

local leaveMatchToLobby: (Player) -> ()

function MatchService.ReturnPlayerToLobby(player: Player)
	local st = MatchService.GetState()
	if isMatchServer() and not RunService:IsStudio() then
		if (st == "Act1" or st == "Act2" or st == "Act3") and table.find(activeParticipants, player) then
			if player:GetAttribute("Alive") == true then return end
			local idx = table.find(activeParticipants, player)
			if idx then
				table.remove(activeParticipants, idx)
			end
			DataService.RecordMatchEnd(player, false, math.max(1, math.floor(os.clock() - matchStartTime)))
			closeReviveOffer(player)
			clearSpectateFocus(player)
			player:SetAttribute("InMatch", false)
			player:SetAttribute("Spectating", false)
			teleportPlayersToPublicLobby({ player })
			if #activeParticipants == 0 then
				MatchService.FinishResetToLobby()
			else
				MatchService.CheckAllEliminated()
			end
			return
		end
		player:SetAttribute("InEndingScreen", false)
		teleportPlayersToPublicLobby({ player })
		return
	end

	if (st == "Act1" or st == "Act2" or st == "Act3") and table.find(activeParticipants, player) then
		-- Mid-match exit is only for players who are out of lives (Exit to Lobby on the down screen)
		if player:GetAttribute("Alive") == true then return end
		leaveMatchToLobby(player)
		return
	end
	MatchService.TeleportToLobby(player)
	if MatchService.GetState() == "Ending" then
		local stillInEnding = false
		for _, p in ipairs(Players:GetPlayers()) do
			if p:GetAttribute("InEndingScreen") == true and p ~= player then
				stillInEnding = true
				break
			end
		end
		player:SetAttribute("InEndingScreen", false)
		if not stillInEnding then
			MatchService.FinishResetToLobby()
		end
	end
end

local function getCutsceneRemote(): RemoteEvent?
	if not CutsceneRemote then
		CutsceneRemote = Remotes:FindFirstChild("CutsceneEvent") :: RemoteEvent?
	end
	return CutsceneRemote
end

local function setPlayersCutsceneFrozen(participants: { Player }, frozen: boolean)
	for _, p in ipairs(participants) do
		if p.Parent == Players then
			p:SetAttribute("InCutscene", frozen)
			local char = p.Character
			local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
			local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
			if hum then
				hum.WalkSpeed = if frozen then 0 else Config.WalkSpeed
			end
			if hrp and hrp:IsA("BasePart") and frozen then
				hrp.AssemblyLinearVelocity = Vector3.zero
			end
		end
	end
end

local function runSightCutscene(actNum: number)
	local rem = getCutsceneRemote()
	cutsceneToken += 1
	local tok = cutsceneToken
	cutsceneActive = true
	table.clear(cutsceneSkippedBy)
	Shared:SetAttribute("CutsceneActive", true)

	-- Stage spots checked for a clear camera line (old spots were hidden behind Dampener 02 / the Core)
	local stagePos = if actNum == 2 then Vector3.new(-8, -295.5, 156) else Vector3.new(-14, -295.5, 226)
	local stageCf = CFrame.lookAt(stagePos, stagePos + Vector3.new(0, 0, -10))
	local dur = 10.0

	-- Freeze Echo at staged sightline with prior eye stage, then ignite eyes mid-cutscene
	EntityService.SetCutsceneFrozen(true, stageCf)
	if actNum == 2 then
		EntityService.SetSightState(false, 0)
	else
		EntityService.SetSightState(true, 1)
	end

	local targets: { Player } = {}
	for _, p in ipairs(activeParticipants) do
		if p.Parent == Players then
			table.insert(targets, p)
		end
	end
	if #targets == 0 then
		for _, p in ipairs(Players:GetPlayers()) do
			if p:GetAttribute("InMatch") == true then
				table.insert(targets, p)
			end
		end
	end

	setPlayersCutsceneFrozen(targets, true)
	if rem then
		for _, p in ipairs(targets) do
			rem:FireClient(p, {
				action = "Start",
				act = actNum,
				duration = dur,
				echoPos = stagePos,
			})
		end
	end

	local targetStage = if actNum == 3 then 2 else 1
	local awakenAt = if actNum == 2 then 2.8 else 2.4

	do
		local startedAt = os.clock()
		local awakened = false
		while cutsceneToken == tok and cutsceneActive do
			local elapsed = os.clock() - startedAt
			if not awakened and elapsed >= awakenAt then
				awakened = true
				EntityService.SetSightState(true, targetStage)
			end

			-- Check if all participating players have skipped
			local allSkipped = #targets > 0
			for _, p in ipairs(targets) do
				if p.Parent == Players and not cutsceneSkippedBy[p] then
					allSkipped = false
					break
				end
			end
			if allSkipped or elapsed >= dur then
				break
			end
			task.wait(0.1)
		end

		if cutsceneToken ~= tok then return end
		cutsceneActive = false
		Shared:SetAttribute("CutsceneActive", false)
		EntityService.SetSightState(true, targetStage)
		EntityService.SetCutsceneFrozen(false, nil)
		setPlayersCutsceneFrozen(targets, false)
		if rem then
			for _, p in ipairs(targets) do
				if p.Parent == Players then
					rem:FireClient(p, { action = "End", act = actNum })
				end
			end
		end
	end
end

local function enqueueCutscene(job: () -> ())
	local epoch = cutsceneEpoch
	table.insert(cutsceneQueue, function()
		if cutsceneEpoch ~= epoch then return end
		job()
	end)
	if cutsceneQueueRunning then return end
	cutsceneQueueRunning = true
	task.spawn(function()
		while #cutsceneQueue > 0 do
			local nextJob = table.remove(cutsceneQueue, 1)
			local ok, err = pcall(nextJob)
			if not ok then
				warn("[RZ] cutscene job failed: " .. tostring(err))
				-- Never leave the squad or the Echo frozen behind a failed cutscene
				if cutsceneActive then
					cutsceneToken += 1
					cutsceneActive = false
					Shared:SetAttribute("CutsceneActive", false)
					EntityService.SetCutsceneFrozen(false, nil)
					local frozen: { Player } = {}
					for _, p in ipairs(Players:GetPlayers()) do
						if p:GetAttribute("InCutscene") == true then
							if revealInvulnerable[p] then p:SetAttribute("Invulnerable", false) end
							table.insert(frozen, p)
						end
					end
					table.clear(revealInvulnerable)
					setPlayersCutsceneFrozen(frozen, false)
					-- A sight cutscene blinds the Echo first: give it the sight this act should have
					local act = tonumber(string.match(MatchService.GetState(), "^Act(%d)$"))
					if act then
						local okAct, actErr = pcall(EntityService.SetAct, act)
						if not okAct then warn("[RZ] sight recovery failed: " .. tostring(actErr)) end
					end
				end
			end
		end
		cutsceneQueueRunning = false
	end)
end

function MatchService.PlaySightCutscene(actNum: number)
	if actNum ~= 2 and actNum ~= 3 then return end
	enqueueCutscene(function()
		if MatchService.GetState() ~= "Act" .. tostring(actNum) then return end
		runSightCutscene(actNum)
	end)
end

local REVEAL_FADE_OUT = 0.3
local REVEAL_FADE_IN = 0.35

local function runRevealCutscene(spec: any)
	local rem = getCutsceneRemote()
	if not rem then return end
	local state = MatchService.GetState()
	if state ~= "Act1" and state ~= "Act2" and state ~= "Act3" then return end

	local shots = {}
	local total = REVEAL_FADE_OUT + REVEAL_FADE_IN
	for _, s in ipairs(spec.shots) do
		if typeof(s) == "table" and typeof(s.focus) == "Vector3" then
			local d = math.clamp(tonumber(s.dur) or 3, 1.2, 6)
			table.insert(shots, { focus = s.focus, dur = d, caption = if typeof(s.caption) == "string" then s.caption else nil })
			total += d
		end
	end
	if #shots == 0 then return end

	local onStart = spec.onStart
	if typeof(onStart) == "function" then
		-- World change (door, debris) starts just as the shot fades in
		task.delay(REVEAL_FADE_OUT + 0.45, onStart)
		spec.onStart = nil
	end

	local teamWide = spec.targets == nil
	local targets: { Player } = {}
	local pool: { Player } = if teamWide then activeParticipants else spec.targets
	for _, p in ipairs(pool) do
		if typeof(p) == "Instance" and p:IsA("Player") and p.Parent == Players
			and p:GetAttribute("InMatch") == true and p:GetAttribute("Alive") == true then
			table.insert(targets, p)
		end
	end
	if #targets == 0 then return end

	cutsceneToken += 1
	local tok = cutsceneToken
	cutsceneActive = true
	table.clear(cutsceneSkippedBy)

	local prevInvuln: { [Player]: boolean } = {}
	table.clear(revealInvulnerable)
	if teamWide then
		Shared:SetAttribute("CutsceneActive", true)
		EntityService.SetCutsceneFrozen(true, nil)
	else
		for _, p in ipairs(targets) do
			prevInvuln[p] = p:GetAttribute("Invulnerable") == true
			if not prevInvuln[p] then revealInvulnerable[p] = true end
			p:SetAttribute("Invulnerable", true)
		end
	end
	setPlayersCutsceneFrozen(targets, true)
	for _, p in ipairs(targets) do
		rem:FireClient(p, { action = "Reveal", shots = shots, duration = total })
	end

	local startedAt = os.clock()
	while cutsceneToken == tok and cutsceneActive do
		local allSkipped = true
		for _, p in ipairs(targets) do
			if p.Parent == Players and not cutsceneSkippedBy[p] then
				allSkipped = false
				break
			end
		end
		if allSkipped or os.clock() - startedAt >= total + 0.15 then
			break
		end
		task.wait(0.1)
	end

	if cutsceneToken ~= tok then return end
	cutsceneActive = false
	if teamWide then
		Shared:SetAttribute("CutsceneActive", false)
		EntityService.SetCutsceneFrozen(false, nil)
	else
		for _, p in ipairs(targets) do
			if p.Parent == Players and not prevInvuln[p] then
				p:SetAttribute("Invulnerable", false)
			end
		end
		table.clear(revealInvulnerable)
	end
	local stillAlive: { Player } = {}
	for _, p in ipairs(targets) do
		if p.Parent == Players and p:GetAttribute("Alive") == true then
			table.insert(stillAlive, p)
		end
	end
	setPlayersCutsceneFrozen(stillAlive, false)
	for _, p in ipairs(targets) do
		if p.Parent == Players then
			rem:FireClient(p, { action = "End", reveal = true })
		end
	end
end

-- Short letterboxed reveal of what an objective just triggered (door opening, next minigame...)
function MatchService.PlayRevealCutscene(spec: any)
	if typeof(spec) ~= "table" or typeof(spec.shots) ~= "table" then return end
	enqueueCutscene(function()
		runRevealCutscene(spec)
		-- Reveal skipped (nobody eligible / match moved on): still apply the world change
		if typeof(spec.onStart) == "function" then
			local fn = spec.onStart
			spec.onStart = nil
			fn()
		end
	end)
end

-- Stop any running / queued cutscene and release everyone it froze
local function cancelCutscenes()
	cutsceneToken += 1
	cutsceneEpoch += 1
	table.clear(cutsceneQueue)
	cutsceneActive = false
	Shared:SetAttribute("CutsceneActive", false)
	EntityService.SetCutsceneFrozen(false, nil)
	for _, p in ipairs(Players:GetPlayers()) do
		if p:GetAttribute("InCutscene") == true then
			p:SetAttribute("InCutscene", false)
			local char = p.Character
			local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
			if hum then hum.WalkSpeed = Config.WalkSpeed end
		end
	end
end

function MatchService.FinishResetToLobby()
	releaseAllMatchWaitHolds()
	if isMatchServer() and not RunService:IsStudio() then
		matchToken += 1
		matchServerStarted = true
		cancelCutscenes()
		EntityService.Despawn()
		NoiseService.ClearWorldNoise()
		ObjectiveService.Cleanup()
		HideService.ReleaseAll()
		JumpscareService.Reset()
		PhantomScareService.ResetRoundCounts()

		local remaining: { Player } = {}
		for _, p in ipairs(Players:GetPlayers()) do
			p:SetAttribute("InEndingScreen", false)
			table.insert(remaining, p)
		end
		table.clear(activeParticipants)
		if #remaining > 0 then
			teleportPlayersToPublicLobby(remaining)
		end
		return
	end

	if MatchService.GetState() == "Lobby" then return end
	matchToken += 1
	cancelCutscenes()
	EntityService.Despawn()
	NoiseService.ClearWorldNoise()
	ObjectiveService.Cleanup()
	HideService.ReleaseAll()
	JumpscareService.Reset()
	PhantomScareService.ResetRoundCounts()

	for _, p in ipairs(Players:GetPlayers()) do
		p:SetAttribute("InEndingScreen", false)
		if p:GetAttribute("InMatch") == true or p:GetAttribute("Alive") == true or p:GetAttribute("Spectating") == true then
			MatchService.TeleportToLobby(p)
		end
	end
	table.clear(activeParticipants)
	setLobbyElevatorDoors(false, false)
	setState("Lobby", 0)
	Shared:SetAttribute("SoloMode", false)
	if onLobbyResetCb then
		onLobbyResetCb()
	end
end

function MatchService.EndMatch(result: "Victory" | "TrueEnding" | "Defeat")
	local st = MatchService.GetState()
	if st == "Ending" or st == "Lobby" then return end
	matchToken += 1
	local token = matchToken

	setState("Ending", 0)
	cancelCutscenes()
	for _, p in ipairs(activeParticipants) do
		closeReviveOffer(p)
		clearSpectateFocus(p)
	end
	EntityService.Despawn()
	NoiseService.ClearWorldNoise()
	HideService.ReleaseAll()
	JumpscareService.Reset()
	PhantomScareService.ResetRoundCounts()

	local survivors: { string } = {}
	for _, p in ipairs(activeParticipants) do
		if p.Parent == Players and p:GetAttribute("Alive") == true then
			if result ~= "Defeat" then
				table.insert(survivors, p.DisplayName)
			end
		end
	end

	local logsFound = ObjectiveService.GetLogsFound()
	local durationSec = math.max(1, math.floor(os.clock() - matchStartTime))
	ObjectiveService.Cleanup()

	local endingTitle = "SIGNAL LOST"
	local endingSummary = "No technicians reached the surface airlock before evacuation lock."
	if result == "TrueEnding" then
		endingTitle = "NULL RESONANCE ERASED // TRUE ENDING"
		endingSummary = "Phase Reset succeeded with all 3 field tapes recovered. Test Group Alpha's acoustic imprint has been purged from Sector 0."
	elseif result == "Victory" then
		endingTitle = "EVACUATION COMPLETE"
		endingSummary = "Surviving technicians sealed the Core and reached the surface. Some field recordings remain underground."
	end

	local payload = {
		result = result,
		endingTitle = endingTitle,
		endingSummary = endingSummary,
		survivors = survivors,
		totalPlayers = math.max(1, #activeParticipants),
		logsFound = logsFound,
		logsTotal = Config.AudioLogsTotal,
		durationSec = durationSec,
	}

	local won = (result ~= "Defeat")
	for _, p in ipairs(activeParticipants) do
		if p.Parent == Players then
			-- Eliminated or left behind is not a win (Alive is still the in-match value here)
			DataService.RecordMatchEnd(p, won and p:GetAttribute("Alive") == true, durationSec)
			p:SetAttribute("InEndingScreen", true)
			p:SetAttribute("Alive", false)
			p:SetAttribute("Spectating", false)
			p:SetAttribute("Invulnerable", false)
			ChaseCueRemote:FireClient(p, {
				state = "Patrol",
				intensity = 0,
				distance = 999,
				resonatorDistortion = 0,
			})
			MatchEndRemote:FireClient(p, payload)
		end
	end

	if not (isMatchServer() and not RunService:IsStudio()) then
		task.defer(function()
			resetMapFromTemplate()
		end)
	end

	task.delay(Config.EndScreenReturnDelay, function()
		if matchToken == token and MatchService.GetState() == "Ending" then
			MatchService.FinishResetToLobby()
		end
	end)
end

function MatchService.CheckAllEliminated()
	local st = MatchService.GetState()
	if st ~= "Act1" and st ~= "Act2" and st ~= "Act3" then return end

	local aliveCount = 0
	local pendingOffer = false
	for _, p in ipairs(activeParticipants) do
		if p.Parent == Players and p:GetAttribute("Alive") == true then
			aliveCount += 1
		elseif p.Parent == Players and (isReviveOfferOpen(p) or EntityService.IsEliminationPending(p)) then
			pendingOffer = true
		end
	end

	if aliveCount <= 0 then
		-- Someone is still deciding on a Second Wind revive: hold Defeat until their offer closes
		if pendingOffer then return end
		MatchService.EndMatch("Defeat")
	else
		ObjectiveService.CheckExtractionAfterCasualty()
	end
end

-- === Second Wind revive (per-player offer) & spectator support ===

local function getRevivesUsed(player: Player): number
	return math.max(0, math.floor(tonumber(player:GetAttribute("RevivesUsed")) or 0))
end

function MatchService.IsReviveEligible(player: Player): boolean
	local st = MatchService.GetState()
	if st ~= "Act1" and st ~= "Act2" and st ~= "Act3" then return false end
	if player.Parent ~= Players or not table.find(activeParticipants, player) then return false end
	if player:GetAttribute("InMatch") ~= true or player:GetAttribute("Alive") == true then return false end
	if getRevivesUsed(player) >= Config.RevivesPerPlayerPerMatch then return false end
	return isReviveOfferOpen(player)
end

-- Opened by the elimination callback once the final-heart jumpscare has finished
local function scheduleReviveOffer(player: Player, durationSec: number)
	local tok = (reviveOfferTokens[player] or 0) + 1
	reviveOfferTokens[player] = tok
	local mTok = matchToken
	player:SetAttribute("ReviveOfferEndsAt", workspace:GetServerTimeNow() + durationSec)
	task.delay(durationSec + 0.2, function()
		if reviveOfferTokens[player] ~= tok or matchToken ~= mTok then return end
		closeReviveOffer(player)
		MatchService.CheckAllEliminated()
	end)
end

local function openReviveOffer(player: Player)
	if getRevivesUsed(player) >= Config.RevivesPerPlayerPerMatch then return end
	reviveOfferHardEnd[player] = workspace:GetServerTimeNow() + REVIVE_OFFER_MAX_SEC
	player:SetAttribute("RevivePromptClosed", nil)
	scheduleReviveOffer(player, Config.ReviveOfferDuration)
end

local function applyRevive(player: Player): boolean
	if not MatchService.IsReviveEligible(player) then return false end
	if not DataService.SpendReviveCredit(player) then return false end

	player:SetAttribute("RevivesUsed", getRevivesUsed(player) + 1)
	closeReviveOffer(player)
	clearSpectateFocus(player)
	HideService.ExitHide(player, true)
	NoiseService.ResetPlayer(player)

	player:SetAttribute("Spectating", false)
	player:SetAttribute("Lives", 1)
	player:SetAttribute("Invulnerable", true)
	teleportPlayerToCFrame(player, EntityService.GetSafeRespawnCFrame())
	player:SetAttribute("Alive", true)
	player:SetAttribute("DeathPos", nil)

	local mTok = matchToken
	task.delay(Config.LifeLostInvulnDuration + 1.5, function()
		if matchToken == mTok and player.Parent == Players and player:GetAttribute("Alive") == true then
			player:SetAttribute("Invulnerable", false)
		end
	end)
	return true
end

-- Client asked to revive: use a banked credit if present, otherwise open the purchase prompt
function MatchService.RequestRevive(player: Player)
	if not MatchService.IsReviveEligible(player) then return end
	if DataService.GetReviveCredits(player) >= 1 then
		applyRevive(player)
		return
	end
	local now = workspace:GetServerTimeNow()
	local endsAt = tonumber(player:GetAttribute("ReviveOfferEndsAt")) or 0
	local needsTime = endsAt - now < REVIVE_PROMPT_GRACE_SEC
	-- Defeat cannot be held forever. Refuse a NEW prompt near the cap instead of cutting one short:
	-- every prompt that does open gets its full time.
	if needsTime and now + REVIVE_PROMPT_GRACE_SEC > (reviveOfferHardEnd[player] or 0) then
		player:SetAttribute("RevivePromptClosed", true)
		return
	end
	if not MonetizationService.PromptProduct(player, "ReviveLife") then
		player:SetAttribute("RevivePromptClosed", true)
	elseif needsTime then
		-- Never let the offer expire while the purchase dialog is open
		scheduleReviveOffer(player, REVIVE_PROMPT_GRACE_SEC)
	end
end

function MatchService.SetSpectateTarget(player: Player, targetUserId: unknown)
	if not table.find(activeParticipants, player) or player:GetAttribute("Alive") == true then return end
	local target = if typeof(targetUserId) == "number" then Players:GetPlayerByUserId(targetUserId) else nil
	if target and target ~= player and table.find(activeParticipants, target) and target:GetAttribute("Alive") == true then
		local char = target.Character
		local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
		if hrp and hrp:IsA("BasePart") then
			local old = spectateFocus[player]
			if old then old:Destroy() end
			spectateFocus[player] = nil
			player.ReplicationFocus = hrp
			return
		end
	end
	-- No living teammate to watch: keep the area where this player fell streamed in
	local dp = player:GetAttribute("DeathPos")
	if typeof(dp) == "Vector3" then
		local part: BasePart? = spectateFocus[player]
		if not part or not part.Parent then
			local p = Instance.new("Part")
			p.Name = "RZ_SpectateFocus_" .. tostring(player.UserId)
			p.Size = Vector3.one
			p.Anchored = true
			p.CanCollide = false
			p.CanQuery = false
			p.CanTouch = false
			p.Transparency = 1
			p.Parent = workspace
			spectateFocus[player] = p
			part = p
		end
		local focusPart = part :: BasePart
		focusPart.Position = dp
		player.ReplicationFocus = focusPart
	end
end

leaveMatchToLobby = function(player: Player)
	local idx = table.find(activeParticipants, player)
	if idx then
		table.remove(activeParticipants, idx)
	end
	DataService.RecordMatchEnd(player, false, math.max(1, math.floor(os.clock() - matchStartTime)))
	MatchService.TeleportToLobby(player)
	if #activeParticipants == 0 then
		MatchService.FinishResetToLobby()
	else
		MatchService.CheckAllEliminated()
	end
end

local function getLobbyCabSlotCFrame(slotIndex: number): CFrame?
	local lobby = workspace:FindFirstChild("Lobby")
	local lobbyCab = if lobby then lobby:FindFirstChild("RZ_PH_ElevatorCab") else nil
	if not lobbyCab then return nil end

	local slot = lobbyCab:FindFirstChild("Slot" .. math.min(math.max(1, slotIndex), 6))
	if slot and slot:IsA("BasePart") then
		return CFrame.lookAt(slot.Position + Vector3.new(0, 3.2, 0), slot.Position + Vector3.new(0, 3.2, 10))
	end
	local prim = lobbyCab:FindFirstChild("Primary")
	if prim and prim:IsA("BasePart") then
		return CFrame.lookAt(prim.Position + Vector3.new(0, 3.2, 0), prim.Position + Vector3.new(0, 3.2, 10))
	end
	return nil
end

local function placePlayerInLobbyCabSlot(player: Player, slotIndex: number)
	local cf = getLobbyCabSlotCFrame(slotIndex)
	if cf then
		teleportPlayerToCFrame(player, cf)
	end
end

local function holdPlayerInLobbyCabSlot(player: Player, slotIndex: number)
	local cf = getLobbyCabSlotCFrame(slotIndex)
	if not cf then return end
	local char = player.Character
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	if hrp and hrp:IsA("BasePart") then
		hrp.AssemblyLinearVelocity = Vector3.zero
		hrp.CFrame = cf
		hrp.Anchored = true
		matchWaitHeldPlayers[player] = true
	end
	if hum then
		hum.WalkSpeed = 0
	end
end

local function releaseMatchWaitHold(player: Player)
	local conn = matchWaitCharConns[player]
	if conn then
		conn:Disconnect()
		matchWaitCharConns[player] = nil
	end
	if matchWaitHeldPlayers[player] then
		matchWaitHeldPlayers[player] = nil
		local char = player.Character
		local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
		local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
		if hrp and hrp:IsA("BasePart") then
			hrp.Anchored = false
			hrp.AssemblyLinearVelocity = Vector3.zero
		end
		if hum then
			hum.WalkSpeed = Config.WalkSpeed
		end
	end
end

releaseAllMatchWaitHolds = function()
	local toRelease: { Player } = {}
	for p in pairs(matchWaitCharConns) do
		table.insert(toRelease, p)
	end
	for p in pairs(matchWaitHeldPlayers) do
		if not table.find(toRelease, p) then
			table.insert(toRelease, p)
		end
	end
	for _, p in ipairs(toRelease) do
		releaseMatchWaitHold(p)
	end
end

local function getPresentAcceptedPlayers(): { Player }
	local present: { Player } = {}
	for _, p in ipairs(acceptedMatchPlayers) do
		if p.Parent == Players and not rejectedMatchPlayers[p] then
			table.insert(present, p)
		end
	end
	return present
end

local function triggerMatchServerStart()
	if matchServerStarted then return end
	matchServerStarted = true
	matchWaitToken += 1

	task.spawn(function()
		-- Wait briefly (up to 3s) for joining squadmates' characters to spawn before sealing lift doors
		local deadline = os.clock() + 3.0
		while os.clock() < deadline do
			local present = getPresentAcceptedPlayers()
			if #present == 0 then
				return
			end
			local allReady = true
			for _, p in ipairs(present) do
				local char = p.Character
				local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
				if not (hrp and hrp:IsA("BasePart")) then
					allReady = false
					break
				end
			end
			if allReady then break end
			task.wait(0.2)
		end

		local finalSquad = getPresentAcceptedPlayers()
		if #finalSquad > 0 then
			MatchService.StartDescent(finalSquad)
		end
	end)
end

local function checkExpectedSquadReady(): boolean
	local present = getPresentAcceptedPlayers()
	if #present == 0 then return false end
	if #present >= Config.MaxPlayers then
		return true
	end
	if expectedSquadSet ~= nil and expectedSquadCount > 0 then
		local presentById: { [number]: boolean } = {}
		for _, p in ipairs(present) do
			presentById[p.UserId] = true
		end
		for uid in pairs(expectedSquadSet) do
			if not presentById[uid] then
				return false
			end
		end
		return true
	end
	return false
end

function MatchService.HandleMatchServerPlayerAdded(player: Player, teleportData: { [string]: any }?): boolean
	-- Match already started or ended: return late/stray player to a public lobby server
	if matchServerStarted or MatchService.GetState() ~= "Lobby" then
		rejectedMatchPlayers[player] = true
		teleportPlayersToPublicLobby({ player })
		return false
	end

	-- Initialize expected squad from the first arriving player's TeleportData
	if not matchServerInitialized then
		matchServerInitialized = true
		if typeof(teleportData) == "table" then
			local diff = teleportData.difficulty
			if diff == "Standard" or diff == "Hardcore" then
				Shared:SetAttribute("Difficulty", diff)
			end
			local rawSquad = teleportData.squad
			if typeof(rawSquad) == "table" then
				local set: { [number]: boolean } = {}
				local cnt = 0
				for _, uid in ipairs(rawSquad :: { any }) do
					if typeof(uid) == "number" and uid > 0 then
						local id = math.floor(uid)
						if not set[id] and cnt < Config.MaxPlayers then
							set[id] = true
							cnt += 1
						end
					end
				end
				if cnt > 0 then
					expectedSquadSet = set
					expectedSquadCount = cnt
				end
			end
		end

		matchWaitToken += 1
		local tok = matchWaitToken
		local waitTimeout = if expectedSquadSet ~= nil then (Config.MatchSquadWaitTimeout or 25) else 5
		task.delay(waitTimeout, function()
			if matchWaitToken == tok and not matchServerStarted then
				triggerMatchServerStart()
			end
		end)
	end

	-- Enforce squad membership and 6-player match cap
	if expectedSquadSet ~= nil and not expectedSquadSet[player.UserId] then
		rejectedMatchPlayers[player] = true
		teleportPlayersToPublicLobby({ player })
		return false
	end

	local present = getPresentAcceptedPlayers()
	if not table.find(present, player) then
		if #present >= Config.MaxPlayers then
			rejectedMatchPlayers[player] = true
			teleportPlayersToPublicLobby({ player })
			return false
		end
		table.insert(acceptedMatchPlayers, player)
	end

	local slotIdx = table.find(acceptedMatchPlayers, player) or 1
	player:SetAttribute("InMenu", false)
	player:SetAttribute("Ready", false)

	local prevConn = matchWaitCharConns[player]
	if prevConn then
		prevConn:Disconnect()
		matchWaitCharConns[player] = nil
	end

	local function positionWaitingPlayer(char: Model)
		local hrp = char:WaitForChild("HumanoidRootPart", 5)
		if not (hrp and hrp:IsA("BasePart")) then return end
		if player.Parent ~= Players or rejectedMatchPlayers[player] then
			releaseMatchWaitHold(player)
			return
		end
		if MatchService.GetState() ~= "Lobby" then
			releaseMatchWaitHold(player)
			return
		end
		holdPlayerInLobbyCabSlot(player, slotIdx)

		-- Re-enforce after the engine finishes initial SpawnLocation placement so players
		-- are never visibly standing in the lobby before StartDescent begins.
		task.spawn(function()
			RunService.Heartbeat:Wait()
			if player.Parent == Players and player.Character == char and MatchService.GetState() == "Lobby" and not rejectedMatchPlayers[player] then
				holdPlayerInLobbyCabSlot(player, slotIdx)
			end
			task.wait(0.15)
			if player.Parent == Players and player.Character == char and MatchService.GetState() == "Lobby" and not rejectedMatchPlayers[player] then
				holdPlayerInLobbyCabSlot(player, slotIdx)
			end
		end)
	end
	matchWaitCharConns[player] = player.CharacterAdded:Connect(positionWaitingPlayer)
	if player.Character then
		task.spawn(positionWaitingPlayer, player.Character)
	end

	if checkExpectedSquadReady() then
		triggerMatchServerStart()
	end

	return true
end

function MatchService.StartDescent(readyPlayers: { Player }, difficultyOverride: string?)
	if MatchService.GetState() ~= "Lobby" and MatchService.GetState() ~= "Countdown" then
		return
	end
	matchToken += 1
	local token = matchToken
	releaseAllMatchWaitHolds()

	if difficultyOverride == "Standard" or difficultyOverride == "Hardcore" then
		Shared:SetAttribute("Difficulty", difficultyOverride)
	end

	activeParticipants = {}
	for _, p in ipairs(readyPlayers) do
		if p.Parent == Players and #activeParticipants < Config.MaxPlayers then
			table.insert(activeParticipants, p)
		end
	end
	if #activeParticipants == 0 then
		setState("Lobby", 0)
		return
	end

	local isSolo = (#activeParticipants == 1)
	Shared:SetAttribute("SoloMode", isSolo)
	local startStock = if isSolo then Config.LureStockSolo else Config.LureStockCoop
	local startLives = getMaxLivesForDifficulty()

	setState("Descending", 0)

	local lobby = workspace:FindFirstChild("Lobby")
	local lobbyCab = if lobby then lobby:FindFirstChild("RZ_PH_ElevatorCab") else nil
	local descentSpawnConns: { RBXScriptConnection } = {}
	for idx, p in ipairs(activeParticipants) do
		p:SetAttribute("InMenu", false)
		p:SetAttribute("InMatch", true)
		p:SetAttribute("Ready", false)
		p:SetAttribute("Alive", true)
		p:SetAttribute("Spectating", false)
		p:SetAttribute("Extracted", false)
		p:SetAttribute("RevivesUsed", 0)
		p:SetAttribute("DeathPos", nil)
		closeReviveOffer(p)
		p:SetAttribute("MaxLives", startLives)
		p:SetAttribute("Lives", startLives)
		p:SetAttribute("Invulnerable", false)
		NoiseService.ResetPlayer(p)
		NoiseService.SetLureStock(p, startStock)

		placePlayerInLobbyCabSlot(p, idx)
		-- If a freshly joined Match server player's character finishes spawning right as Descent starts, place them in cab
		local cConn: RBXScriptConnection? = nil
		cConn = p.CharacterAdded:Connect(function(char: Model)
			if matchToken ~= token or MatchService.GetState() ~= "Descending" then
				if cConn then cConn:Disconnect(); cConn = nil end
				return
			end
			char:WaitForChild("HumanoidRootPart", 5)
			if matchToken == token and MatchService.GetState() == "Descending" and p.Parent == Players then
				placePlayerInLobbyCabSlot(p, idx)
			end
		end)
		if cConn then
			table.insert(descentSpawnConns, cConn)
		end
	end

	-- Prepare fresh Map & closed Arrival Lift Doors in background while lift ride plays in Lobby cab
	local freshMap = resetMapFromTemplate()
	local leftArrivalDoor, rightArrivalDoor = nil, nil
	if freshMap then
		leftArrivalDoor, rightArrivalDoor = createRuntimeArrivalDoors(freshMap)
	end

	local scale = if (RunService:IsStudio() and studioFastLift) then 0.12 else 1.0
	local tl = Config.LiftTimeline

	local function waitUntil(targetSec: number): boolean
		local targetReal = targetSec * scale
		local nowElapsed = os.clock() - matchStartTime
		local delta = targetReal - nowElapsed
		if delta > 0 then
			task.wait(delta)
		end
		return matchToken == token
	end

	matchStartTime = os.clock()

	-- 00:00 - 00:08: Steel doors close, white cab light out, emergency red lights in, winch drone, floor count
	setLobbyElevatorDoors(true, true)
	fireLiftEvent(activeParticipants, { phase = "DoorsClose" })

	task.spawn(function()
		for _, step in ipairs(tl.FloorSteps) do
			if not waitUntil(step.t) then return end
			fireLiftEvent(activeParticipants, { phase = "FloorUpdate", floorLabel = step.label })
		end

		-- 00:08 - 00:19.2: Operator radio briefing through cab speaker + accessible subtitles
		for idx, line in ipairs(Config.LiftBriefingSubtitles) do
			if not waitUntil(line.t) then return end
			if idx == #Config.LiftBriefingSubtitles then
				fireLiftEvent(activeParticipants, {
					phase = "RadioCut",
					subtitle = line.text,
					duration = line.dur,
				})
			else
				fireLiftEvent(activeParticipants, {
					phase = "BriefingLine",
					subtitle = line.text,
					duration = line.dur,
					playAudio = (idx == 1),
				})
			end
		end

		-- 00:20.5: Violent jolt, lift stops
		if not waitUntil(tl.JoltAt) then return end
		fireLiftEvent(activeParticipants, { phase = "Jolt" })

		-- 00:21.5: Blackout (1.5-2s)
		if not waitUntil(tl.BlackoutAt) then return end
		fireLiftEvent(activeParticipants, { phase = "Blackout" })

		-- 00:21.9: Seamless teleport from Lobby cab to Map cab preserving relative offset & facing orientation
		if not waitUntil(tl.TeleportAt) then
			for _, c in ipairs(descentSpawnConns) do c:Disconnect() end
			return
		end
		for _, c in ipairs(descentSpawnConns) do c:Disconnect() end
		table.clear(descentSpawnConns)
		local connected: { Player } = {}
		for _, p in ipairs(activeParticipants) do
			if p.Parent == Players then
				table.insert(connected, p)
			end
		end
		activeParticipants = connected
		if #activeParticipants == 0 then
			MatchService.FinishResetToLobby()
			return
		end

		local arch = if freshMap then freshMap:FindFirstChild("Architecture") else nil
		local arrival = if arch then arch:FindFirstChild("LiftArrival") else nil
		local mapCab = if arrival then arrival:FindFirstChild("RZ_PH_MapElevatorCab") else nil
		local lobbyPrim = if lobbyCab then lobbyCab:FindFirstChild("Primary") else nil
		local mapPrim = if mapCab then mapCab:FindFirstChild("Primary") else nil

		local lobbyOrigin = if (lobbyPrim and lobbyPrim:IsA("BasePart")) then lobbyPrim.CFrame else CFrame.new(0, 0, -37)
		local mapOrigin = if (mapPrim and mapPrim:IsA("BasePart")) then mapPrim.CFrame else CFrame.new(0, -299.9, -2)

		for idx, p in ipairs(activeParticipants) do
			local char = p.Character
			local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
			if hrp and hrp:IsA("BasePart") then
				local rel = lobbyOrigin:ToObjectSpace(hrp.CFrame)
				local clampedX = math.clamp(rel.Position.X, -7.2, 7.2)
				local clampedZ = math.clamp(rel.Position.Z, -5.0, 5.0)
				local rotOnly = rel - rel.Position
				local destCf = mapOrigin * CFrame.new(clampedX, 3.2, clampedZ) * rotOnly
				teleportPlayerToCFrame(p, destCf)
			else
				local slot = if mapCab then mapCab:FindFirstChild("SpawnSlot" .. math.min(idx, 6)) else nil
				local targetPos = if (slot and slot:IsA("BasePart")) then slot.Position + Vector3.new(0, 2.5, 0) else Vector3.new(0, -296.5, 0)
				teleportPlayerToCFrame(p, CFrame.lookAt(targetPos, targetPos + Vector3.new(0, 0, 10)))
			end
		end
		-- Restore Lobby cab doors/lights cleanly for other lobby players
		setLobbyElevatorDoors(false, false)

		-- 00:22.4: Metal scrape + heavy thud outside the closed arrival doors
		if not waitUntil(tl.OutsideThreatAt) then return end
		fireLiftEvent(activeParticipants, {
			phase = "OutsideThreat",
			threatPos = Vector3.new(0, -294, 15),
		})

		-- 00:23.4: HUD Noise Meter flashes red briefly as a mechanic teaser
		if not waitUntil(tl.NoiseTeaserAt) then return end
		fireLiftEvent(activeParticipants, { phase = "NoiseTeaser" })

		-- 00:25.0: Emergency lights restore inside Map cab
		if not waitUntil(tl.EmergencyRestoreAt) then return end
		fireLiftEvent(activeParticipants, { phase = "EmergencyRestore" })

		-- 00:25.5: Arrival doors grind open slowly onto foggy corridor + flickering yellow light
		if not waitUntil(tl.ArrivalDoorsOpenAt) then return end
		fireLiftEvent(activeParticipants, {
			phase = "DoorsOpen",
			threatPos = Vector3.new(0, -293, 12),
		})
		openRuntimeArrivalDoors(leftArrivalDoor, rightArrivalDoor, token, scale)

		-- 00:28.8: Act 1 begins seamlessly! Players walk straight out.
		if not waitUntil(tl.Act1StartAt) then return end
		fireLiftEvent(activeParticipants, { phase = "Complete" })

		matchStartTime = os.clock()
		PhantomScareService.ResetRoundCounts()
		setState("Act1", 1)

		if freshMap then
			HideService.BindMap(freshMap)
			JumpscareService.BindMap(freshMap)
			ObjectiveService.BindMap(freshMap, isSolo)
			EntityService.SpawnForMatch(freshMap)
		end
	end)
end

function MatchService.HandlePlayerLeaving(player: Player)
	releaseMatchWaitHold(player)
	clearSpectateFocus(player)
	reviveOfferTokens[player] = nil
	reviveOfferHardEnd[player] = nil
	revealInvulnerable[player] = nil
	pendingReturnTeleports[player] = nil
	rejectedMatchPlayers[player] = nil
	local accIdx = table.find(acceptedMatchPlayers, player)
	if accIdx then
		table.remove(acceptedMatchPlayers, accIdx)
	end
	local idx = table.find(activeParticipants, player)
	if idx then
		table.remove(activeParticipants, idx)
		-- Still listed in Players while leaving: must not count as a survivor the others wait for at the exit
		player:SetAttribute("Alive", false)
		MatchService.CheckAllEliminated()
	end
end

-- === Mid-match respawn guard ===
-- The Roblox Reset button is disabled on the client, but a character can still respawn mid-match (void fall,
-- physics kill, exploit). Without this the engine drops the participant at the lobby SpawnLocation while
-- InMatch stays true. Sample each participant's last safe CFrame and put a respawned character back there.
local lastSafeMatchCFrame: { [Player]: CFrame } = {}
local respawnGuardConns: { [Player]: RBXScriptConnection } = {}
local LOBBY_FLOOR_MIN_Y = -100 -- the facility sits near Y -296, the lobby near Y 0

local function isActState(st: string): boolean
	return st == "Act1" or st == "Act2" or st == "Act3"
end

local function isGuardedParticipant(player: Player): boolean
	return isActState(MatchService.GetState())
		and table.find(activeParticipants, player) ~= nil
		and player:GetAttribute("InMatch") == true
end

local function restoreRespawnedParticipant(player: Player, char: Model)
	local hrp = char:WaitForChild("HumanoidRootPart", 5)
	if not hrp then return end
	-- Re-apply after the engine's SpawnLocation placement settles (same pattern as the lobby cab hold)
	for _, delaySec in ipairs({ 0, 0.15, 0.5 }) do
		if delaySec > 0 then
			task.wait(delaySec)
		else
			RunService.Heartbeat:Wait()
		end
		if player.Parent ~= Players or player.Character ~= char or not isGuardedParticipant(player)
			or player:GetAttribute("Alive") ~= true -- eliminated players wait in the lobby
		then
			return
		end
		HideService.ExitHide(player, true)
		teleportPlayerToCFrame(player, lastSafeMatchCFrame[player] or EntityService.GetSafeRespawnCFrame())
	end
end

local function guardPlayerRespawns(player: Player)
	if respawnGuardConns[player] then return end
	respawnGuardConns[player] = player.CharacterAdded:Connect(function(char: Model)
		if isGuardedParticipant(player) then
			task.spawn(restoreRespawnedParticipant, player, char)
		end
	end)
end

local function startRespawnGuard()
	for _, p in ipairs(Players:GetPlayers()) do
		guardPlayerRespawns(p)
	end
	Players.PlayerAdded:Connect(guardPlayerRespawns)
	Players.PlayerRemoving:Connect(function(p: Player)
		local c = respawnGuardConns[p]
		if c then c:Disconnect() end
		respawnGuardConns[p] = nil
		lastSafeMatchCFrame[p] = nil
	end)
	task.spawn(function()
		while true do
			task.wait(1)
			local st = MatchService.GetState()
			if not isActState(st) then
				table.clear(lastSafeMatchCFrame) -- never carry a CFrame from an old map into the next match
			else
				for _, p in ipairs(activeParticipants) do
					local char = p.Character
					local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
					local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
					if hrp and hrp:IsA("BasePart") and hum and hum.Health > 0
						and hum.FloorMaterial ~= Enum.Material.Air
						and hrp.Position.Y > workspace.FallenPartsDestroyHeight + 50
						and hrp.Position.Y < LOBBY_FLOOR_MIN_Y -- never remember a lobby spot (eliminated players wait there)
					then
						lastSafeMatchCFrame[p] = hrp.CFrame
					elseif hrp and hrp:IsA("BasePart") and hrp.Position.Y >= LOBBY_FLOOR_MIN_Y
						and p:GetAttribute("Alive") == true and isGuardedParticipant(p)
					then
						-- Character spawned too late for the lift teleport: bring them down instead of
						-- leaving them alive in the lobby, where the match could never finish
						teleportPlayerToCFrame(p, lastSafeMatchCFrame[p] or EntityService.GetSafeRespawnCFrame())
					end
				end
			end
		end
	end)
end

function MatchService.Init()
	startRespawnGuard()
	ObjectiveService.SetCallbacks(
		function(nextAct: number)
			setState("Act" .. tostring(nextAct), nextAct)
			-- Defer sight activation until the Sight-Return Cutscene reveal beat (Act 2 & Act 3)
			EntityService.SetAct(nextAct, nextAct == 2 or nextAct == 3)
			-- Replenish Noise Lure stock on act progression
			local bonus = if nextAct == 2 then Config.LureAct2Bonus elseif nextAct == 3 then Config.LureAct3Bonus else 0
			if bonus > 0 then
				for _, p in ipairs(activeParticipants) do
					if p.Parent == Players and p:GetAttribute("Alive") == true then
						NoiseService.AddLureStock(p, bonus)
					end
				end
			end
			if nextAct == 2 or nextAct == 3 then
				MatchService.PlaySightCutscene(nextAct)
			end
		end,
		function(isTrueEnding: boolean)
			MatchService.EndMatch(if isTrueEnding then "TrueEnding" else "Victory")
		end,
		function()
			MatchService.EndMatch("Defeat")
		end
	)
	ObjectiveService.SetRevealCallback(function(spec: any)
		MatchService.PlayRevealCutscene(spec)
	end)

	EntityService.SetCaptureCallback(function(victim: Player)
		-- The player just lost their LAST life: offer Second Wind before anything else
		if victim.Parent == Players and table.find(activeParticipants, victim) then
			openReviveOffer(victim)
		end
		MatchService.CheckAllEliminated()
	end)

	-- Prompt-time gate: only an eligible downed player without a banked credit may be prompted
	MonetizationService.SetProductPromptGate("ReviveLife", function(player: Player)
		return MatchService.IsReviveEligible(player) and DataService.GetReviveCredits(player) < 1
	end)
	-- Receipt durably granted (credit banked + saved): apply it now if the offer is still open
	MonetizationService.OnProductGranted("ReviveLife", function(player: Player)
		applyRevive(player)
	end)

	local rem = getCutsceneRemote()
	if rem then
		rem.OnServerEvent:Connect(function(player: Player, action: unknown)
			if cutsceneActive and action == "Skip" then
				cutsceneSkippedBy[player] = true
			end
		end)
	end

	TeleportService.TeleportInitFailed:Connect(onReturnTeleportInitFailed)
end

return MatchService
