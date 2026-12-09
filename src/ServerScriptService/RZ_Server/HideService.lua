--!strict
-- ServerScriptService.RZ_Server.HideService
-- Manages locker hiding spots (Map.Interactive.HideSpots) with server validation and Locker Peek early-exit window

local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local HideRequestRemote = Remotes:WaitForChild("HideRequest") :: RemoteEvent
local WorldSfxRemote = Remotes:WaitForChild("WorldSfx") :: RemoteEvent

local HideService = {}

type HideState = {
	locker: Model,
	exitCFrame: CFrame,
	seenByEcho: boolean,
	lastPeekTime: number,
}

local hiddenPlayers: { [Player]: HideState } = {}
local lastHideRemote: { [Player]: number } = {}
local promptConnections: { RBXScriptConnection } = {}
local echoCanSeeFn: ((Player) -> boolean)? = nil
local onExitHideCb: ((Player, boolean) -> ())? = nil

function HideService.SetEchoSightCallback(fn: (Player) -> boolean)
	echoCanSeeFn = fn
end

function HideService.SetExitCallback(fn: (Player, boolean) -> ())
	onExitHideCb = fn
end

function HideService.WasSeenHiding(player: Player): boolean
	local st = hiddenPlayers[player]
	return if st then st.seenByEcho else false
end

function HideService.GetHiddenLocker(player: Player): Model?
	local st = hiddenPlayers[player]
	return if st then st.locker else nil
end

function HideService.RecordLockerPeek(player: Player)
	local st = hiddenPlayers[player]
	if st then
		st.lastPeekTime = os.clock()
	end
end

function HideService.ExitHide(player: Player, silent: boolean?)
	local st = hiddenPlayers[player]
	if not st then return end
	local wasRecentPeek = (os.clock() - st.lastPeekTime) <= Config.LockerPeekEarlyExitWindow
	hiddenPlayers[player] = nil

	if st.locker and st.locker.Parent then
		st.locker:SetAttribute("Occupied", false)
		local prim = st.locker.PrimaryPart
		local pp = if prim then prim:FindFirstChildOfClass("ProximityPrompt") else nil
		if pp then
			pp.Enabled = true
		end
		if not silent and prim then
			WorldSfxRemote:FireAllClients({
				soundName = "DoorCreak",
				position = prim.Position,
				maxDist = 42,
				volume = 0.45,
				pitch = 1.25,
			})
		end
	end

	player:SetAttribute("Hidden", false)

	local char = player.Character
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	if hrp and hrp:IsA("BasePart") then
		hrp.Anchored = false
		if not silent then
			hrp.CFrame = st.exitCFrame
		end
	end
	if hum then
		hum.WalkSpeed = Config.WalkSpeed
	end

	if not silent and onExitHideCb then
		onExitHideCb(player, wasRecentPeek)
	end
end

function HideService.EnterHide(player: Player, locker: Model)
	if hiddenPlayers[player] then return end
	if player:GetAttribute("Alive") ~= true then return end
	if locker:GetAttribute("Occupied") == true then return end

	local char = player.Character
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
	local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
	local prim = locker.PrimaryPart
	local insidePt = locker:FindFirstChild("InsidePoint")
	local exitPt = locker:FindFirstChild("ExitPoint")
	if not (hrp and hrp:IsA("BasePart") and hum and prim and insidePt and insidePt:IsA("BasePart") and exitPt and exitPt:IsA("BasePart")) then
		return
	end

	if (hrp.Position - prim.Position).Magnitude > 14 then
		return
	end

	locker:SetAttribute("Occupied", true)
	local pp = prim:FindFirstChildOfClass("ProximityPrompt")
	if pp then
		pp.Enabled = false
	end

	local seen = false
	if echoCanSeeFn then
		local ok, res = pcall(echoCanSeeFn, player)
		if ok and res == true then
			seen = true
		end
	end

	hiddenPlayers[player] = {
		locker = locker,
		exitCFrame = exitPt.CFrame + Vector3.new(0, 2, 0),
		seenByEcho = seen,
		lastPeekTime = -999,
	}

	player:SetAttribute("Hidden", true)
	player:SetAttribute("Crouching", false)
	player:SetAttribute("Sprinting", false)
	hum.WalkSpeed = 0
	hrp.CFrame = insidePt.CFrame
	hrp.Anchored = true

	WorldSfxRemote:FireAllClients({
		soundName = "DoorCreak",
		position = prim.Position,
		maxDist = 42,
		volume = 0.45,
		pitch = 1.1,
	})
end

function HideService.BindMap(mapFolder: Instance)
	for _, conn in ipairs(promptConnections) do
		conn:Disconnect()
	end
	table.clear(promptConnections)

	local interactive = mapFolder:FindFirstChild("Interactive")
	local hideSpots = if interactive then interactive:FindFirstChild("HideSpots") else nil
	if not hideSpots then return end

	for _, locker in ipairs(hideSpots:GetChildren()) do
		if locker:IsA("Model") and locker.PrimaryPart then
			locker:SetAttribute("Occupied", false)
			local pp = locker.PrimaryPart:FindFirstChildOfClass("ProximityPrompt")
			if pp then
				pp.Enabled = true
				local conn = pp.Triggered:Connect(function(player: Player)
					HideService.EnterHide(player, locker)
				end)
				table.insert(promptConnections, conn)
			end
		end
	end
end

function HideService.ReleaseAll()
	for player in pairs(hiddenPlayers) do
		HideService.ExitHide(player, true)
	end
	table.clear(hiddenPlayers)
end

function HideService.UnregisterPlayer(player: Player)
	HideService.ExitHide(player, true)
	lastHideRemote[player] = nil
end

function HideService.Init()
	HideRequestRemote.OnServerEvent:Connect(function(player: Player, action: unknown)
		local now = os.clock()
		local last = lastHideRemote[player] or 0
		if now - last < Config.RemoteRateLimits.HideRequest then
			return
		end
		lastHideRemote[player] = now

		if action ~= nil and typeof(action) ~= "string" then
			return
		end
		if hiddenPlayers[player] then
			HideService.ExitHide(player, false)
		end
	end)
end

return HideService
