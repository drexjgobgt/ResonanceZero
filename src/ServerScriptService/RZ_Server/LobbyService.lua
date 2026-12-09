--!strict
-- ServerScriptService.RZ_Server.LobbyService
-- Manages Pre-Game Lobby 6-slot queue, Ready toggle, Countdown (10s / 3s full), and Squad settings

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local LobbyReadyRemote = Remotes:WaitForChild("LobbyReady") :: RemoteEvent
local LobbyStateRemote = Remotes:WaitForChild("LobbyState") :: RemoteEvent

local LobbyService = {}

local slots: { [number]: Player? } = {}
local lastReadyRemote: { [Player]: number } = {}
local countdownRemaining = 0
local countdownToken = 0
local isPublic = true
local difficulty = "Standard"
local squadCode = string.format("RZ-%04d", math.random(1000, 9999))
local startDescentCb: (({ Player }) -> ())? = nil

function LobbyService.SetStartDescentCallback(fn: ({ Player }) -> ())
	startDescentCb = fn
end

function LobbyService.GetSquadCode(): string
	return squadCode
end

function LobbyService.SetSquadSettings(pub: boolean?, diff: string?)
	if typeof(pub) == "boolean" then
		isPublic = pub
	end
	if diff == "Standard" or diff == "Hardcore" then
		difficulty = diff
		Shared:SetAttribute("Difficulty", difficulty)
	end
	LobbyService.Broadcast()
end

local function findPlayerSlot(player: Player): number?
	for i = 1, Config.MaxPlayers do
		if slots[i] == player then
			return i
		end
	end
	return nil
end

local function assignSlot(player: Player): number?
	local existing = findPlayerSlot(player)
	if existing then return existing end
	for i = 1, Config.MaxPlayers do
		if slots[i] == nil then
			slots[i] = player
			return i
		end
	end
	return nil
end

local function getReadyPlayers(): { Player }
	local list: { Player } = {}
	for i = 1, Config.MaxPlayers do
		local p = slots[i]
		if p and p.Parent == Players and p:GetAttribute("Ready") == true then
			table.insert(list, p)
		end
	end
	return list
end

local function updateElevatorSign(text: string)
	local lobby = workspace:FindFirstChild("Lobby")
	local cab = if lobby then lobby:FindFirstChild("RZ_PH_ElevatorCab") else nil
	local sign = if cab then cab:FindFirstChild("ElevatorSign") else nil
	local sg = if sign then sign:FindFirstChildOfClass("SurfaceGui") else nil
	local lbl = if sg then sg:FindFirstChild("StatusText") else nil
	if lbl and lbl:IsA("TextLabel") then
		lbl.Text = text
	end
end

function LobbyService.Broadcast()
	local state = tostring(Shared:GetAttribute("MatchState") or "Lobby")
	local slotPayload = {}
	local readyCount = 0

	for i = 1, Config.MaxPlayers do
		local p = slots[i]
		if p and p.Parent == Players then
			local isReady = p:GetAttribute("Ready") == true
			if isReady then readyCount += 1 end
			table.insert(slotPayload, {
				slotIndex = i,
				userId = p.UserId,
				displayName = p.DisplayName,
				ready = isReady,
			})
		else
			slots[i] = nil
			table.insert(slotPayload, {
				slotIndex = i,
				userId = nil,
				displayName = nil,
				ready = false,
			})
		end
	end

	if state == "Countdown" then
		updateElevatorSign(string.format("DESCENT IN %d SECONDS (%d/%d READY)", countdownRemaining, readyCount, Config.MaxPlayers))
	elseif state == "Descending" then
		updateElevatorSign("DESCENDING TO SECTOR 0 // 0.0 Hz")
	else
		updateElevatorSign(string.format("SECTOR 0 LIFT // %d/%d READY (MIN %d)", readyCount, Config.MaxPlayers, Config.MinPlayers))
	end

	LobbyStateRemote:FireAllClients({
		state = state,
		countdown = countdownRemaining,
		slots = slotPayload,
		squadCode = squadCode,
		isPublic = isPublic,
		difficulty = difficulty,
		minPlayers = Config.MinPlayers,
		maxPlayers = Config.MaxPlayers,
		readyCount = readyCount,
	})
end

local function evaluateCountdown()
	local state = tostring(Shared:GetAttribute("MatchState") or "Lobby")
	if state ~= "Lobby" and state ~= "Countdown" then
		return
	end

	local readyList = getReadyPlayers()
	local readyCount = #readyList

	if readyCount >= Config.MinPlayers then
		if state == "Lobby" then
			Shared:SetAttribute("MatchState", "Countdown")
			countdownRemaining = if readyCount >= Config.MaxPlayers then Config.CountdownFull else Config.CountdownNormal
			countdownToken += 1
			local token = countdownToken
			LobbyService.Broadcast()

			task.spawn(function()
				while countdownToken == token and countdownRemaining > 0 do
					task.wait(1)
					if countdownToken ~= token then return end
					local currentReady = getReadyPlayers()
					if #currentReady < Config.MinPlayers then
						Shared:SetAttribute("MatchState", "Lobby")
						countdownRemaining = 0
						LobbyService.Broadcast()
						return
					end
					if #currentReady >= Config.MaxPlayers and countdownRemaining > Config.CountdownFull then
						countdownRemaining = Config.CountdownFull
					else
						countdownRemaining -= 1
					end
					LobbyService.Broadcast()
				end

				if countdownToken == token and countdownRemaining <= 0 then
					local finalReady = getReadyPlayers()
					if #finalReady >= Config.MinPlayers and startDescentCb then
						startDescentCb(finalReady)
					else
						Shared:SetAttribute("MatchState", "Lobby")
						countdownRemaining = 0
						LobbyService.Broadcast()
					end
				end
			end)
		elseif state == "Countdown" and readyCount >= Config.MaxPlayers and countdownRemaining > Config.CountdownFull then
			countdownRemaining = Config.CountdownFull
			LobbyService.Broadcast()
		end
	else
		-- Cancel countdown if below MinPlayers
		if state == "Countdown" then
			countdownToken += 1
			countdownRemaining = 0
			Shared:SetAttribute("MatchState", "Lobby")
			LobbyService.Broadcast()
		end
	end
end

function LobbyService.SetPlayerReady(player: Player, readyState: boolean?)
	local state = tostring(Shared:GetAttribute("MatchState") or "Lobby")
	if state ~= "Lobby" and state ~= "Countdown" then
		return
	end
	if player:GetAttribute("InMenu") == true then
		return
	end

	local slot = assignSlot(player)
	if not slot then return end

	local nextReady = if typeof(readyState) == "boolean" then readyState else (player:GetAttribute("Ready") ~= true)
	player:SetAttribute("Ready", nextReady)
	LobbyService.Broadcast()
	evaluateCountdown()
end

function LobbyService.AddPlayerToLobby(player: Player)
	player:SetAttribute("InMenu", false)
	player:SetAttribute("Ready", false)
	assignSlot(player)
	LobbyService.Broadcast()
end

function LobbyService.RemovePlayer(player: Player)
	lastReadyRemote[player] = nil
	player:SetAttribute("Ready", false)
	for i = 1, Config.MaxPlayers do
		if slots[i] == player then
			slots[i] = nil
		end
	end
	LobbyService.Broadcast()
	evaluateCountdown()
end

function LobbyService.OnReturnedToLobby()
	countdownToken += 1
	countdownRemaining = 0
	for i = 1, Config.MaxPlayers do
		local p = slots[i]
		if p and p.Parent == Players then
			p:SetAttribute("Ready", false)
		else
			slots[i] = nil
		end
	end
	-- Re-add any connected lobby players who aren't in menu
	for _, p in ipairs(Players:GetPlayers()) do
		if p:GetAttribute("InMenu") ~= true then
			assignSlot(p)
			p:SetAttribute("Ready", false)
		end
	end
	LobbyService.Broadcast()
end

function LobbyService.Init()
	Shared:SetAttribute("SquadCode", squadCode)
	Shared:SetAttribute("Difficulty", difficulty)

	LobbyReadyRemote.OnServerEvent:Connect(function(player: Player, desired: unknown)
		local now = os.clock()
		local last = lastReadyRemote[player] or 0
		if now - last < Config.RemoteRateLimits.LobbyReady then
			return
		end
		lastReadyRemote[player] = now

		if desired ~= nil and typeof(desired) ~= "boolean" then
			return
		end
		LobbyService.SetPlayerReady(player, desired :: boolean?)
	end)

	-- Bind ReadyTerminal ProximityPrompt inside Lobby
	local lobby = workspace:FindFirstChild("Lobby")
	local cab = if lobby then lobby:FindFirstChild("RZ_PH_ElevatorCab") else nil
	local term = if cab then cab:FindFirstChild("ReadyTerminal") else nil
	local pp = if term then term:FindFirstChildOfClass("ProximityPrompt") else nil
	if pp then
		pp.Triggered:Connect(function(player: Player)
			LobbyService.SetPlayerReady(player, nil)
		end)
	end

	-- Periodic check for players stepping onto ElevatorPad (auto-assigns slot)
	task.spawn(function()
		while true do
			task.wait(0.6)
			local st = tostring(Shared:GetAttribute("MatchState") or "Lobby")
			if st ~= "Lobby" and st ~= "Countdown" then continue end
			local pad = if cab then cab:FindFirstChild("ElevatorPad") else nil
			if not (pad and pad:IsA("BasePart")) then continue end

			for _, p in ipairs(Players:GetPlayers()) do
				if p:GetAttribute("InMenu") == true then continue end
				local char = p.Character
				local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
				if hrp and hrp:IsA("BasePart") then
					local lp = pad.CFrame:PointToObjectSpace(hrp.Position)
					if math.abs(lp.X) <= pad.Size.X * 0.55 and math.abs(lp.Z) <= pad.Size.Z * 0.55 and math.abs(lp.Y) <= 8 then
						if not findPlayerSlot(p) then
							assignSlot(p)
							LobbyService.Broadcast()
						end
					end
				end
			end
		end
	end)
end

return LobbyService
