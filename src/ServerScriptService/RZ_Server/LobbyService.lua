--!strict
-- ServerScriptService.RZ_Server.LobbyService
-- Manages Lobby metadata (squad code, public/private toggle, difficulty) and LobbyState broadcast.
-- Match starts are owned by QueueService (the 6 queue lifts under workspace.Lobby.QueueHall.QueueRooms);
-- the legacy north-elevator "READY FOR DESCENT" countdown has been retired.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local LobbyStateRemote = Remotes:WaitForChild("LobbyState") :: RemoteEvent

local LobbyService = {}

local isPublic = true
local difficulty = "Standard"
local squadCode = string.format("RZ-%04d", math.random(1000, 9999))
local startDescentCb: (({ Player }) -> ())? = nil

function LobbyService.SetStartDescentCallback(fn: ({ Player }) -> ())
	startDescentCb = fn
end

function LobbyService.GetStartDescentCallback(): (({ Player }) -> ())?
	return startDescentCb
end

function LobbyService.GetSquadCode(): string
	return squadCode
end

function LobbyService.GetDifficulty(): string
	local sharedDiff = Shared:GetAttribute("Difficulty")
	if sharedDiff == "Standard" or sharedDiff == "Hardcore" then
		difficulty = sharedDiff
	end
	return difficulty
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
	local isMatch = workspace:GetAttribute("RZ_ServerRole") == "Match"
	local sharedDiff = Shared:GetAttribute("Difficulty")
	if sharedDiff == "Standard" or sharedDiff == "Hardcore" then
		difficulty = sharedDiff
	end

	if state == "Descending" then
		updateElevatorSign("DESCENDING TO SECTOR 0 // 0.0 Hz")
	elseif isMatch then
		updateElevatorSign("SECTOR 0 DESCENT LIFT")
	else
		updateElevatorSign("BOARD ANY QUEUE LIFT IN THE HALL")
	end

	local emptySlots = {}
	for i = 1, Config.MaxPlayers do
		table.insert(emptySlots, {
			slotIndex = i,
			userId = nil,
			displayName = nil,
			ready = false,
		})
	end

	LobbyStateRemote:FireAllClients({
		state = state,
		countdown = 0,
		slots = emptySlots,
		squadCode = squadCode,
		isPublic = isPublic,
		difficulty = difficulty,
		minPlayers = Config.MinPlayers,
		maxPlayers = Config.MaxPlayers,
		readyCount = 0,
	})
end

function LobbyService.AddPlayerToLobby(player: Player)
	player:SetAttribute("InMenu", false)
	player:SetAttribute("Ready", false)
	LobbyService.Broadcast()
end

function LobbyService.RemovePlayer(player: Player)
	player:SetAttribute("Ready", false)
	LobbyService.Broadcast()
end

function LobbyService.OnReturnedToLobby()
	for _, p in ipairs(Players:GetPlayers()) do
		p:SetAttribute("Ready", false)
	end
	LobbyService.Broadcast()
end

function LobbyService.Init()
	Shared:SetAttribute("SquadCode", squadCode)
	Shared:SetAttribute("Difficulty", difficulty)

	-- Disable legacy ReadyTerminal ProximityPrompt inside the north elevator cab
	-- so queue lifts are the single way to start a match (does not modify Edit geometry).
	local lobby = workspace:FindFirstChild("Lobby")
	local cab = if lobby then lobby:FindFirstChild("RZ_PH_ElevatorCab") else nil
	local term = if cab then cab:FindFirstChild("ReadyTerminal") else nil
	local pp = if term then term:FindFirstChildOfClass("ProximityPrompt") else nil
	if pp then
		pp.Enabled = false
	end

	LobbyService.Broadcast()
end

return LobbyService
