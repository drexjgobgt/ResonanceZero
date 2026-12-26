--!strict
-- ServerScriptService.RZ_Server.Bootstrap
-- Single server entry point (Sprint 4): centrally creates Sprint 4 remotes in RZ_Remotes,
-- wires DataService, MonetizationService, CosmeticService, PhantomScareService,
-- NoiseService, ObjectiveService, MatchService, EntityService, and Studio-only test hooks.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")

local function ensureRemote(name: string, className: "RemoteEvent" | "RemoteFunction"): Instance
	local existing = Remotes:FindFirstChild(name)
	if existing and existing.ClassName == className then
		return existing
	end
	if existing then existing:Destroy() end
	local r = Instance.new(className)
	r.Name = name
	r.Parent = Remotes
	return r
end

-- Central Sprint 4 remote registration (all client-to-server contracts live in RZ_Remotes)
local ObjectiveChallengeRemote = ensureRemote("ObjectiveChallenge", "RemoteEvent") :: RemoteEvent
local _LiftSequenceRemote = ensureRemote("LiftSequence", "RemoteEvent") :: RemoteEvent
local _AudioCueRemote = ensureRemote("AudioCue", "RemoteEvent") :: RemoteEvent
local _LifeLostRemote = ensureRemote("LifeLost", "RemoteEvent") :: RemoteEvent
local _CutsceneRemote = ensureRemote("CutsceneEvent", "RemoteEvent") :: RemoteEvent
local _QueueLeaveRemote = ensureRemote("QueueLeave", "RemoteEvent") :: RemoteEvent
local _QueueInfoRemote = ensureRemote("QueueInfo", "RemoteEvent") :: RemoteEvent
local _QueueJoinCodeRemote = ensureRemote("QueueJoinCode", "RemoteEvent") :: RemoteEvent
local _QueueSetDifficultyRemote = ensureRemote("QueueSetDifficulty", "RemoteEvent") :: RemoteEvent
local _QueueAcceptInviteRemote = ensureRemote("QueueAcceptInvite", "RemoteEvent") :: RemoteEvent
local _QueueHostRemote = ensureRemote("QueueHost", "RemoteEvent") :: RemoteEvent

-- Determine server role as early as possible so clients can skip Main Menu/Lobby UI on reserved match servers.
-- Live reserved servers always have PrivateServerId ~= "" and PrivateServerOwnerId == 0.
-- Studio stays "Lobby" so the Studio fallback starts matches locally.
local isReservedServer = (not RunService:IsStudio())
	and game.PrivateServerId ~= ""
	and game.PrivateServerOwnerId == 0
local serverRole: "Lobby" | "Match" = if isReservedServer then "Match" else "Lobby"
workspace:SetAttribute("RZ_ServerRole", serverRole)

local MenuActionRemote = Remotes:WaitForChild("MenuAction") :: RemoteEvent
local FlashlightToggleRemote = Remotes:WaitForChild("FlashlightToggle") :: RemoteEvent
local InteractRemote = Remotes:WaitForChild("Interact") :: RemoteEvent
local UpdateSettingsRemote = Remotes:WaitForChild("UpdateSettings") :: RemoteEvent
local WorldSfxRemote = Remotes:WaitForChild("WorldSfx") :: RemoteEvent

local DataService = require(script.Parent:WaitForChild("DataService"))
local MonetizationService = require(script.Parent:WaitForChild("MonetizationService"))
local CosmeticService = require(script.Parent:WaitForChild("CosmeticService"))
local PhantomScareService = require(script.Parent:WaitForChild("PhantomScareService"))
local NoiseService = require(script.Parent:WaitForChild("NoiseService"))
local HideService = require(script.Parent:WaitForChild("HideService"))
local JumpscareService = require(script.Parent:WaitForChild("JumpscareService"))
local ObjectiveService = require(script.Parent:WaitForChild("ObjectiveService"))
local EntityService = require(script.Parent:WaitForChild("EntityService"))
local MimicService = require(script.Parent:WaitForChild("MimicService"))
local MatchService = require(script.Parent:WaitForChild("MatchService"))
local LobbyService = require(script.Parent:WaitForChild("LobbyService"))
local QueueService = require(script.Parent:WaitForChild("QueueService"))

local rateBuckets: { [Player]: { [string]: number } } = {}

local function checkRate(player: Player, key: string, cooldown: number): boolean
	local now = os.clock()
	local bucket = rateBuckets[player]
	if not bucket then
		bucket = {}
		rateBuckets[player] = bucket
	end
	local last = bucket[key] or 0
	if now - last < cooldown then
		return false
	end
	bucket[key] = now
	return true
end

local function onCharacterAdded(player: Player, char: Model)
	local hum = char:WaitForChild("Humanoid", 5) :: Humanoid?
	if hum then
		if serverRole == "Match" and MatchService.GetState() == "Lobby" then
			hum.WalkSpeed = 0
		else
			hum.WalkSpeed = Config.WalkSpeed
		end
		hum.JumpPower = 0
		hum.JumpHeight = 0
	end
	char:WaitForChild("HumanoidRootPart", 5)
	task.wait(0.15)
	if player.Parent ~= Players or player.Character ~= char then return end
	CosmeticService.ApplyAll(player)
	CosmeticService.SetFlashlightEnabled(player, false)
end

local function onPlayerAdded(player: Player)
	local teleportData: { [string]: any }? = nil
	local joinOk, joinData = pcall(function()
		return player:GetJoinData()
	end)
	if joinOk and typeof(joinData) == "table" and typeof(joinData.TeleportData) == "table" then
		teleportData = joinData.TeleportData :: { [string]: any }
	end

	-- Promote to Match role on first player's TeleportData if running in a private/reserved server
	-- (never promote a public lobby server where PrivateServerId == "" from client-supplied TeleportData).
	if serverRole ~= "Match"
		and teleportData ~= nil
		and teleportData.rzMatch == true
		and (RunService:IsStudio() or game.PrivateServerId ~= "")
	then
		serverRole = "Match"
		workspace:SetAttribute("RZ_ServerRole", "Match")
		QueueService.SetEnabled(false)
	end

	local isMatch = (serverRole == "Match")
	player:SetAttribute("InMenu", not isMatch)
	player:SetAttribute("Ready", false)
	player:SetAttribute("RZ_QueueRoom", 0)
	player:SetAttribute("RZ_QueueDenied", 0)
	player:SetAttribute("RZ_PartyInvite", 0)
	player:SetAttribute("Alive", false)
	player:SetAttribute("Hidden", false)
	player:SetAttribute("InMatch", false)
	player:SetAttribute("Spectating", false)
	player:SetAttribute("Extracted", false)
	player:SetAttribute("MaxLives", Config.LivesStandard)
	player:SetAttribute("Lives", Config.LivesStandard)
	player:SetAttribute("Invulnerable", false)
	player:SetAttribute("FlashlightOn", false)
	player:SetAttribute("PhantomTokens", 0)
	player:SetAttribute("Equipped_Flashlight", "FL_Standard")
	player:SetAttribute("Equipped_Headgear", "None")
	player:SetAttribute("AllowPlayerScares", true)
	player:SetAttribute("HideAvatarHeadgear", true)
	NoiseService.RegisterPlayer(player)
	MonetizationService.RegisterPlayer(player)

	task.spawn(DataService.LoadPlayer, player)

	player.CharacterAdded:Connect(function(char: Model)
		onCharacterAdded(player, char)
	end)
	if player.Character then
		task.spawn(onCharacterAdded, player, player.Character)
	end

	if isMatch then
		MatchService.HandleMatchServerPlayerAdded(player, teleportData)
	else
		task.delay(0.4, function()
			if player.Parent == Players then
				LobbyService.Broadcast()
			end
		end)
	end
end

local function onPlayerRemoving(player: Player)
	rateBuckets[player] = nil
	-- An error in one cleanup must never skip the ones after it, least of all the final save
	for _, cleanup in ipairs({
		NoiseService.UnregisterPlayer,
		HideService.UnregisterPlayer,
		JumpscareService.UnregisterPlayer,
		PhantomScareService.UnregisterPlayer,
		CosmeticService.UnregisterPlayer,
		MonetizationService.UnregisterPlayer,
		ObjectiveService.UnregisterPlayer,
		EntityService.UnregisterPlayer,
		QueueService.RemovePlayer,
		LobbyService.RemovePlayer,
		MatchService.HandlePlayerLeaving,
	} :: { (Player) -> any }) do
		local ok, err = pcall(cleanup, player)
		if not ok then
			warn("[RZ] player cleanup failed: " .. tostring(err))
		end
	end
	DataService.OnPlayerRemoving(player)
end

MenuActionRemote.OnServerEvent:Connect(function(player: Player, action: unknown, arg1: unknown, arg2: unknown)
	-- Spectator / revive actions use their own buckets so camera switching never eats menu actions
	if action == "SpectateTarget" then
		if not checkRate(player, "SpectateTarget", 0.15) then return end
		MatchService.SetSpectateTarget(player, arg1)
		return
	elseif action == "UseRevive" then
		if not checkRate(player, "UseRevive", Config.RemoteRateLimits.ReviveAction) then return end
		MatchService.RequestRevive(player)
		return
	end
	if not checkRate(player, "MenuAction", Config.RemoteRateLimits.MenuAction) then return end
	if typeof(action) ~= "string" or #action > 32 then return end

	if action == "EnterLobby" then
		if serverRole == "Match" then return end
		LobbyService.AddPlayerToLobby(player)
		MatchService.TeleportToLobby(player)
		LobbyService.AddPlayerToLobby(player)
	elseif action == "ReturnToMenu" then
		if serverRole == "Match" then return end
		player:SetAttribute("InMenu", true)
		QueueService.RemovePlayer(player)
		LobbyService.RemovePlayer(player)
	elseif action == "ReturnToLobby" then
		MatchService.ReturnPlayerToLobby(player)
		if serverRole ~= "Match" then
			LobbyService.AddPlayerToLobby(player)
		end
	elseif action == "SetSquadSettings" then
		if serverRole == "Match" then return end
		local pub = if typeof(arg1) == "boolean" then arg1 else nil
		local diff = if typeof(arg2) == "string" and (arg2 == "Standard" or arg2 == "Hardcore") then arg2 else nil
		LobbyService.SetSquadSettings(pub, diff)
	end
end)

UpdateSettingsRemote.OnServerEvent:Connect(function(player: Player, rawSettings: unknown)
	if not checkRate(player, "UpdateSettings", Config.RemoteRateLimits.UpdateSettings) then return end
	if typeof(rawSettings) ~= "table" then return end
	DataService.UpdateSettings(player, rawSettings)
	CosmeticService.ApplyHeadgear(player)
end)

FlashlightToggleRemote.OnServerEvent:Connect(function(player: Player, enabled: unknown)
	if not checkRate(player, "FlashlightToggle", Config.RemoteRateLimits.FlashlightToggle) then return end
	if typeof(enabled) ~= "boolean" then return end
	if player:GetAttribute("InMenu") == true then return end
	CosmeticService.SetFlashlightEnabled(player, enabled :: boolean)
	NoiseService.AddBurst(player, Config.NoiseFlashlightClick)
end)

InteractRemote.OnServerEvent:Connect(function(player: Player, action: unknown, arg1: unknown)
	if not checkRate(player, "Interact", Config.RemoteRateLimits.Interact) then return end
	if typeof(action) ~= "string" or #action > 32 then return end
	if action == "NoiseLure" then
		local aimDir = if typeof(arg1) == "Vector3" then arg1 else nil
		NoiseService.SpawnNoiseLure(player, aimDir)
	elseif action == "TunerPing" then
		if player:GetAttribute("InMenu") == true or player:GetAttribute("Hidden") == true then return end
		if not checkRate(player, "TunerPing", Config.TunerPingCooldown - 0.3) then return end
		local char = player.Character
		local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
		if hrp and hrp:IsA("BasePart") then
			NoiseService.AddBurst(player, Config.NoiseTunerPingBurst, hrp.Position)
			WorldSfxRemote:FireAllClients({
				soundName = "TunerPing",
				position = hrp.Position,
				maxDist = 55,
				volume = 0.6,
				pitch = 1.08,
			})
		end
	end
end)

ObjectiveChallengeRemote.OnServerEvent:Connect(function(player: Player, payload: unknown)
	ObjectiveService.HandleChallengeAction(player, payload)
end)

-- Studio-only server test hook (NEVER created in live production servers)
if RunService:IsStudio() then
	local function handleStudioTest(player: Player, cmd: unknown, arg1: unknown, arg2: unknown)
		if not RunService:IsStudio() then return { ok = false, err = "NOT_STUDIO" } end
		if typeof(cmd) ~= "string" then return { ok = false, err = "BAD_CMD" } end

		if cmd == "SetFastLift" then
			MatchService.SetStudioFastLift(arg1 == true)
			return { ok = true }
		elseif cmd == "EnterLobbyAndStart" then
			LobbyService.AddPlayerToLobby(player)
			MatchService.TeleportToLobby(player)
			LobbyService.AddPlayerToLobby(player)
			MatchService.StartDescent({ player })
			return { ok = true, state = MatchService.GetState() }
		elseif cmd == "GetState" then
			local info = ObjectiveService.GetStudioTestInfo(player)
			local lurePos, lureLvl = NoiseService.GetActiveLure()
			local echoState, echoPos, echoCanSee, echoSightStage = EntityService.GetEchoDebugState()
			return {
				ok = true,
				matchState = MatchService.GetState(),
				difficulty = Shared:GetAttribute("Difficulty"),
				soloMode = Shared:GetAttribute("SoloMode") == true,
				cutsceneActive = Shared:GetAttribute("CutsceneActive") == true,
				lureStock = NoiseService.GetLureStock(player),
				noise = player:GetAttribute("Noise"),
				lives = player:GetAttribute("Lives"),
				maxLives = player:GetAttribute("MaxLives"),
				alive = player:GetAttribute("Alive"),
				spectating = player:GetAttribute("Spectating"),
				invulnerable = player:GetAttribute("Invulnerable"),
				echoChaseEnabled = Config.EchoChaseEnabled == true,
				mimicAttackEnabled = Config.MimicAttackEnabled == true,
				mimic = MimicService.GetDebugState(),
				echoState = echoState,
				echoPos = echoPos,
				echoCanSee = echoCanSee,
				echoSightStage = echoSightStage,
				activeLurePos = lurePos,
				activeLureLvl = lureLvl,
				objectives = info,
			}
		elseif cmd == "SetDifficulty" and typeof(arg1) == "string" then
			if arg1 ~= "Standard" and arg1 ~= "Hardcore" then
				return { ok = false, err = "BAD_DIFFICULTY" }
			end
			LobbyService.SetSquadSettings(nil, arg1)
			return { ok = true, difficulty = Shared:GetAttribute("Difficulty") }
		elseif cmd == "ReturnToLobby" then
			MatchService.ReturnPlayerToLobby(player)
			LobbyService.AddPlayerToLobby(player)
			return { ok = true, matchState = MatchService.GetState() }
		elseif cmd == "SimulateCapture" then
			local ok, reason = EntityService.SimulateCaptureForTest(player)
			return {
				ok = ok,
				reason = reason,
				lives = player:GetAttribute("Lives"),
				maxLives = player:GetAttribute("MaxLives"),
				alive = player:GetAttribute("Alive"),
				invulnerable = player:GetAttribute("Invulnerable"),
			}
		elseif cmd == "TestRevivePurchase" then
			-- Exercises the real ProcessReceipt -> durable credit -> MatchService revive path with a mock profile
			if DataService.GetStatus(player) ~= "ready" then
				DataService._InstallMockSessionForStudioTest(player, function() return true end)
			end
			local decision = MonetizationService._TestProcessReceipt({
				PurchaseId = "studio-revive-" .. tostring(os.clock()),
				ProductId = Config.Products.ReviveLife.id,
				PlayerId = player.UserId,
				CurrencySpent = 0,
			})
			task.wait(0.5)
			return {
				ok = true,
				decision = tostring(decision),
				credits = DataService.GetReviveCredits(player),
				alive = player:GetAttribute("Alive"),
				lives = player:GetAttribute("Lives"),
				revivesUsed = player:GetAttribute("RevivesUsed"),
			}
		elseif cmd == "TeleportTo" and typeof(arg1) == "Vector3" then
			local char = player.Character
			local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
			if hrp and hrp:IsA("BasePart") then
				hrp.CFrame = CFrame.new(arg1)
				return { ok = true }
			end
			return { ok = false, err = "NO_HRP" }
		elseif cmd == "StartDampener" and typeof(arg1) == "string" then
			local ok = ObjectiveService.StartDampenerTuning(player, arg1)
			return { ok = ok, objectives = ObjectiveService.GetStudioTestInfo(player) }
		elseif cmd == "PickupFuse" and typeof(arg1) == "string" then
			local ok = ObjectiveService.PickupFuseCell(player, arg1)
			return { ok = ok, objectives = ObjectiveService.GetStudioTestInfo(player) }
		elseif cmd == "InstallFuse" and typeof(arg1) == "string" then
			local ok = ObjectiveService.InstallFuseOnDampener(player, arg1)
			return { ok = ok, objectives = ObjectiveService.GetStudioTestInfo(player) }
		elseif cmd == "PickupOverrideKey" then
			local ok = ObjectiveService.PickupOverrideKey(player)
			return { ok = ok, objectives = ObjectiveService.GetStudioTestInfo(player) }
		elseif cmd == "InstallOverrideKey" then
			local ok = ObjectiveService.InstallOverrideKey(player)
			return { ok = ok, objectives = ObjectiveService.GetStudioTestInfo(player) }
		elseif cmd == "ReadPattern" and typeof(arg1) == "string" then
			local ok = ObjectiveService.ReadAct2Pattern(player, arg1)
			return { ok = ok, objectives = ObjectiveService.GetStudioTestInfo(player) }
		elseif cmd == "StartRouting" and typeof(arg1) == "string" then
			local ok = ObjectiveService.StartAct2RoutingConsole(player, arg1)
			return { ok = ok, objectives = ObjectiveService.GetStudioTestInfo(player) }
		elseif cmd == "StartSubBreaker" and typeof(arg1) == "string" then
			local ok = ObjectiveService.StartAct3SubBreaker(player, arg1)
			return { ok = ok, objectives = ObjectiveService.GetStudioTestInfo(player) }
		elseif cmd == "InspectClue" and typeof(arg1) == "number" then
			local ok = ObjectiveService.InspectAct3Clue(player, math.floor(arg1))
			return { ok = ok, objectives = ObjectiveService.GetStudioTestInfo(player) }
		elseif cmd == "StartPhase" and typeof(arg1) == "string" then
			local ok = ObjectiveService.StartAct3PhaseAlign(player, arg1)
			return { ok = ok, objectives = ObjectiveService.GetStudioTestInfo(player) }
		elseif cmd == "StartCorePurge" then
			local ok = ObjectiveService.StartAct3CorePurge(player)
			return { ok = ok, objectives = ObjectiveService.GetStudioTestInfo(player) }
		elseif cmd == "TriggerBlastDoor" and typeof(arg1) == "string" then
			local ok, reason = ObjectiveService.TriggerBlastDoor(player, arg1)
			return { ok = ok, reason = reason }
		elseif cmd == "ThrowLure" then
			local aim = if typeof(arg1) == "Vector3" then arg1 else nil
			local ok, reason = NoiseService.SpawnNoiseLure(player, aim)
			return { ok = ok, reason = reason, stock = NoiseService.GetLureStock(player) }
		elseif cmd == "SubmitChallenge" and typeof(arg1) == "table" then
			ObjectiveService.HandleChallengeAction(player, arg1)
			return { ok = true, objectives = ObjectiveService.GetStudioTestInfo(player) }
		elseif cmd == "SpawnMimic" then
			local pos = if typeof(arg1) == "Vector3" then arg1 else nil
			local autoRev = (arg2 == true)
			local ok = MimicService.ForceSpawnForTest(player, pos, autoRev)
			return { ok = ok, mimic = MimicService.GetDebugState() }
		elseif cmd == "RevealMimic" then
			local ok = MimicService.ForceRevealForTest(player)
			return { ok = ok, mimic = MimicService.GetDebugState() }
		elseif cmd == "DespawnMimic" then
			MimicService.Despawn()
			return { ok = true }
		elseif cmd == "TriggerScare" and typeof(arg1) == "string" then
			local ok = JumpscareService.ForceScareForTest(player, arg1)
			return { ok = ok, scareId = arg1 }
		elseif cmd == "PlayCutscene" then
			local actNum = if typeof(arg1) == "number" then math.floor(arg1) else 2
			MatchService.PlaySightCutscene(actNum)
			return { ok = true, act = actNum }
		elseif cmd == "ForceAct" and typeof(arg1) == "number" then
			local actNum = math.clamp(math.floor(arg1), 1, 3)
			Shared:SetAttribute("MatchState", "Act" .. tostring(actNum))
			Shared:SetAttribute("CurrentAct", actNum)
			EntityService.SetAct(actNum, false)
			return { ok = true, act = actNum }
		elseif cmd == "AddNoise" and typeof(arg1) == "number" then
			NoiseService.AddBurst(player, arg1)
			return { ok = true, noise = player:GetAttribute("Noise") }
		elseif cmd == "GetQueueState" then
			return {
				ok = true,
				serverRole = workspace:GetAttribute("RZ_ServerRole"),
				playerRoom = player:GetAttribute("RZ_QueueRoom"),
				queueDenied = player:GetAttribute("RZ_QueueDenied"),
				partyInvite = player:GetAttribute("RZ_PartyInvite"),
				queue = QueueService.GetDebugState(),
			}
		elseif cmd == "ForceLaunchQueue" then
			local roomIdx = if typeof(arg1) == "number"
				then math.floor(arg1)
				else math.max(1, math.floor(tonumber(player:GetAttribute("RZ_QueueRoom")) or 1))
			local ok, err = QueueService.ForceLaunchRoom(roomIdx, player)
			return { ok = ok, err = err, matchState = MatchService.GetState() }
		elseif cmd == "SetQueueCountdown" and typeof(arg1) == "number" and typeof(arg2) == "number" then
			local ok = QueueService.SetRoomCountdownForTest(math.floor(arg1), arg2)
			return { ok = ok, queue = QueueService.GetDebugState() }
		end
		return { ok = false, err = "UNKNOWN_CMD" }
	end

	local testHook = ensureRemote("StudioTestHook", "RemoteFunction") :: RemoteFunction
	testHook.OnServerInvoke = handleStudioTest

	local ServerStorage = game:GetService("ServerStorage")
	local existingBind = ServerStorage:FindFirstChild("RZ_StudioTest")
	if existingBind then existingBind:Destroy() end
	local bindable = Instance.new("BindableFunction")
	bindable.Name = "RZ_StudioTest"
	bindable.OnInvoke = handleStudioTest
	bindable.Parent = ServerStorage
end

DataService.Init()
MonetizationService.Init()
CosmeticService.Init()
PhantomScareService.Init()
NoiseService.Init()
HideService.Init()
JumpscareService.Init()
EntityService.Init()
MatchService.Init()
LobbyService.Init()
QueueService.Init(serverRole == "Lobby")

local function startDescent(readyPlayers: { Player }, difficulty: string?)
	if difficulty == "Standard" or difficulty == "Hardcore" then
		LobbyService.SetSquadSettings(nil, difficulty)
	end
	MatchService.StartDescent(readyPlayers, difficulty)
end
LobbyService.SetStartDescentCallback(function(readyPlayers: { Player })
	startDescent(readyPlayers, nil)
end)
QueueService.SetStudioLaunchCallback(startDescent)
MatchService.SetLobbyResetCallback(function()
	LobbyService.OnReturnedToLobby()
end)

Players.PlayerAdded:Connect(onPlayerAdded)
Players.PlayerRemoving:Connect(onPlayerRemoving)
for _, p in ipairs(Players:GetPlayers()) do
	task.spawn(onPlayerAdded, p)
end

print("[Resonance Zero] Server Bootstrap (Sprint 4) initialized cleanly.")
