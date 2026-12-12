--!strict
-- ServerScriptService.RZ_Server.QueueService
-- Manages the 6 lobby queue lifts (workspace.Lobby.QueueHall.QueueRooms.QueueRoom_1..6),
-- spatial occupancy detection (~5 Hz), countdown state machine, blocker/status lights,
-- QueueLeave remote, TeleportService reserved-server dispatch (with TeleportInitFailed retry),
-- and Studio local-match fallback.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TeleportService = game:GetService("TeleportService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")

local QueueService = {}

export type RoomState = "Idle" | "Filling" | "Launching" | "Teleporting"

type QueueRoom = {
	index: number,
	model: Model,
	displayName: string,
	maxPlayers: number,
	zone: BasePart,
	exitPoint: BasePart?,
	blocker: BasePart?,
	statusLight: BasePart?,
	pointLight: PointLight?,
	state: RoomState,
	players: { Player },
	countdownExact: number,
	countdownShown: number,
	launchToken: number,
}

type PendingTeleport = {
	room: QueueRoom,
	launchToken: number,
	options: TeleportOptions,
	placeId: number,
	retried: boolean,
}

local COLOR_IDLE = Color3.fromRGB(80, 200, 255)
local COLOR_FILLING = Color3.fromRGB(255, 170, 40)
local COLOR_LOCKED = Color3.fromRGB(255, 50, 40)

local POLL_INTERVAL = Config.QueuePollInterval or 0.2
local COUNTDOWN_NORMAL = Config.QueueCountdownNormal or 20
local COUNTDOWN_FULL = Config.QueueCountdownFull or 5
local LOCK_DURATION = Config.QueueLockDuration or 3
local TELEPORT_ROOM_SAFETY_TIMEOUT = 15.0
local TELEPORT_RETRY_DELAY = 1.5

local rooms: { QueueRoom } = {}
local roomsByIndex: { [number]: QueueRoom } = {}
local playerRoom: { [Player]: QueueRoom } = {}
local pendingTeleports: { [Player]: PendingTeleport } = {}
local lastLeaveRemote: { [Player]: number } = {}

local serviceEnabled = false
local initialized = false
local studioLaunchCb: (({ Player }) -> ())? = nil

local function getLiftSequenceRemote(): RemoteEvent?
	local r = Remotes:FindFirstChild("LiftSequence")
	return if (r and r:IsA("RemoteEvent")) then r else nil
end

local function notifyPlayer(player: Player, message: string)
	if player.Parent ~= Players then return end
	local rem = getLiftSequenceRemote()
	if rem then
		rem:FireClient(player, {
			phase = "BriefingLine",
			subtitle = "[SYSTEM ALERT] " .. message,
			duration = 6.0,
			playAudio = false,
		})
	end
end

local function getPlayerHrpAndHumanoid(player: Player): (BasePart?, Humanoid?)
	local char = player.Character
	if not char then return nil, nil end
	local hrp = char:FindFirstChild("HumanoidRootPart")
	local hum = char:FindFirstChildOfClass("Humanoid")
	return (if hrp and hrp:IsA("BasePart") then hrp else nil), hum
end

local function isPlayerEligible(player: Player): boolean
	if player.Parent ~= Players then return false end
	if player:GetAttribute("InMenu") == true then return false end
	if player:GetAttribute("InMatch") == true then return false end
	local hrp, hum = getPlayerHrpAndHumanoid(player)
	if not hrp or not hum then return false end
	if hum.Health <= 0 or hum:GetState() == Enum.HumanoidStateType.Dead then return false end
	return true
end

local function isPointInsidePart(part: BasePart, worldPos: Vector3): boolean
	local lp = part.CFrame:PointToObjectSpace(worldPos)
	local half = part.Size * 0.5
	return math.abs(lp.X) <= half.X and math.abs(lp.Y) <= half.Y and math.abs(lp.Z) <= half.Z
end

local function movePlayerToCFrame(player: Player, cf: CFrame)
	local hrp = getPlayerHrpAndHumanoid(player)
	if hrp then
		hrp.AssemblyLinearVelocity = Vector3.zero
		hrp.CFrame = cf
	end
end

local function movePlayerToExit(player: Player, room: QueueRoom)
	local ep = room.exitPoint
	if ep then
		movePlayerToCFrame(player, ep.CFrame + Vector3.new(0, 3, 0))
	end
end

local function movePlayerInsideZone(player: Player, room: QueueRoom)
	local z = room.zone
	local floorY = z.Position.Y - (z.Size.Y * 0.5) + 3.2
	local basePos = Vector3.new(z.Position.X, floorY, z.Position.Z)
	if room.exitPoint then
		local lookTarget = Vector3.new(room.exitPoint.Position.X, floorY, room.exitPoint.Position.Z)
		if (lookTarget - basePos).Magnitude > 0.1 then
			movePlayerToCFrame(player, CFrame.lookAt(basePos, lookTarget))
			return
		end
	end
	movePlayerToCFrame(player, CFrame.new(basePos))
end

local function syncRoomVisualsAndAttributes(room: QueueRoom)
	local count = #room.players
	local shownCountdown = if (room.state == "Filling" or room.state == "Launching")
		then math.max(0, math.ceil(room.countdownExact))
		else 0
	room.countdownShown = shownCountdown

	room.model:SetAttribute("State", room.state)
	room.model:SetAttribute("Count", count)
	room.model:SetAttribute("Countdown", shownCountdown)

	local blockOn = (count >= room.maxPlayers)
		or (room.state == "Launching")
		or (room.state == "Teleporting")
	if room.blocker then
		room.blocker.CanCollide = blockOn
	end

	local color = COLOR_IDLE
	if room.state == "Filling" then
		color = COLOR_FILLING
	elseif room.state == "Launching" or room.state == "Teleporting" then
		color = COLOR_LOCKED
	end
	if room.statusLight then
		room.statusLight.Color = color
	end
	if room.pointLight then
		room.pointLight.Color = color
	end
end

local function resetRoomToIdle(room: QueueRoom, clearPlayerRefs: boolean)
	room.launchToken += 1
	if clearPlayerRefs then
		for _, p in ipairs(room.players) do
			if playerRoom[p] == room then
				playerRoom[p] = nil
			end
			pendingTeleports[p] = nil
			if p.Parent == Players and p:GetAttribute("RZ_QueueRoom") == room.index then
				p:SetAttribute("RZ_QueueRoom", 0)
			end
		end
	end
	table.clear(room.players)
	room.state = "Idle"
	room.countdownExact = 0
	room.countdownShown = 0
	syncRoomVisualsAndAttributes(room)
end

local function removePlayerFromRoom(player: Player, room: QueueRoom, moveToExit: boolean)
	local idx = table.find(room.players, player)
	if idx then
		table.remove(room.players, idx)
	end
	if playerRoom[player] == room then
		playerRoom[player] = nil
	end
	if player.Parent == Players and player:GetAttribute("RZ_QueueRoom") == room.index then
		player:SetAttribute("RZ_QueueRoom", 0)
	end
	if moveToExit and player.Parent == Players then
		movePlayerToExit(player, room)
	end

	if #room.players == 0 then
		if room.state == "Filling" or room.state == "Launching" then
			resetRoomToIdle(room, false)
		elseif room.state == "Teleporting" then
			-- All launched players have either departed or been released
			local anyPending = false
			for _, pt in pairs(pendingTeleports) do
				if pt.room == room and pt.launchToken == room.launchToken then
					anyPending = true
					break
				end
			end
			if not anyPending then
				resetRoomToIdle(room, false)
			else
				syncRoomVisualsAndAttributes(room)
			end
		else
			syncRoomVisualsAndAttributes(room)
		end
	else
		syncRoomVisualsAndAttributes(room)
	end
end

local function addPlayerToRoom(player: Player, room: QueueRoom)
	if playerRoom[player] ~= nil then return end
	if room.state ~= "Idle" and room.state ~= "Filling" then return end
	if #room.players >= room.maxPlayers then return end

	table.insert(room.players, player)
	playerRoom[player] = room
	player:SetAttribute("RZ_QueueRoom", room.index)

	if room.state == "Idle" then
		room.state = "Filling"
		room.countdownExact = if #room.players >= room.maxPlayers then COUNTDOWN_FULL else COUNTDOWN_NORMAL
	elseif #room.players >= room.maxPlayers and room.countdownExact > COUNTDOWN_FULL then
		room.countdownExact = COUNTDOWN_FULL
	end

	syncRoomVisualsAndAttributes(room)
end

local function releaseFailedTeleportPlayer(player: Player, room: QueueRoom, message: string)
	pendingTeleports[player] = nil
	removePlayerFromRoom(player, room, true)
	notifyPlayer(player, message)
end

local function checkRoomTeleportComplete(room: QueueRoom, expectedLaunchToken: number)
	if room.state ~= "Teleporting" or room.launchToken ~= expectedLaunchToken then
		return
	end
	for _, pt in pairs(pendingTeleports) do
		if pt.room == room and pt.launchToken == expectedLaunchToken then
			return
		end
	end
	-- All players from this launch have either left the server or been released
	resetRoomToIdle(room, true)
end

local function launchRoom(room: QueueRoom)
	if room.state == "Teleporting" then return end

	-- Snapshot valid connected players still in this room
	local squadPlayers: { Player } = {}
	local squadUserIds: { number } = {}
	for _, p in ipairs(room.players) do
		if p.Parent == Players and isPlayerEligible(p) then
			table.insert(squadPlayers, p)
			table.insert(squadUserIds, p.UserId)
		end
	end

	if #squadPlayers == 0 then
		resetRoomToIdle(room, true)
		return
	end

	room.state = "Teleporting"
	room.countdownExact = 0
	room.launchToken += 1
	local token = room.launchToken
	syncRoomVisualsAndAttributes(room)

	-- Studio fallback: TeleportService does not run in Studio; start match locally instead
	if RunService:IsStudio() then
		local matchState = tostring(Shared:GetAttribute("MatchState") or "Lobby")
		if matchState ~= "Lobby" then
			for _, p in ipairs(squadPlayers) do
				movePlayerToExit(p, room)
				notifyPlayer(p, "A local Studio match is already in progress.")
			end
			resetRoomToIdle(room, true)
			return
		end

		resetRoomToIdle(room, true)
		if studioLaunchCb then
			studioLaunchCb(squadPlayers)
		end
		return
	end

	-- Live server: dispatch squad to a fresh reserved server of this place
	local reservedServerId = HttpService:GenerateGUID(false)
	local difficulty = tostring(Shared:GetAttribute("Difficulty") or "Standard")
	local teleportData = {
		rzMatch = true,
		roomIndex = room.index,
		squad = squadUserIds,
		difficulty = difficulty,
		createdAt = os.time(),
	}

	local options = Instance.new("TeleportOptions")
	options.ReservedServerId = reservedServerId
	options:SetTeleportData(teleportData)

	local placeId = game.PlaceId
	for _, p in ipairs(squadPlayers) do
		pendingTeleports[p] = {
			room = room,
			launchToken = token,
			options = options,
			placeId = placeId,
			retried = false,
		}
	end

	task.spawn(function()
		local ok, err = pcall(function()
			TeleportService:TeleportAsync(placeId, squadPlayers, options)
		end)

		if not ok then
			warn(string.format("[QueueService] TeleportAsync failed for %s: %s", room.displayName, tostring(err)))
			-- Retry once for still-present players after a brief pause
			task.wait(TELEPORT_RETRY_DELAY)
			local retryPlayers: { Player } = {}
			for _, p in ipairs(squadPlayers) do
				local pt = pendingTeleports[p]
				if p.Parent == Players and pt and pt.launchToken == token and not pt.retried then
					pt.retried = true
					table.insert(retryPlayers, p)
				end
			end

			if #retryPlayers > 0 then
				local retryOk, retryErr = pcall(function()
					TeleportService:TeleportAsync(placeId, retryPlayers, options)
				end)
				if not retryOk then
					warn(string.format("[QueueService] TeleportAsync retry failed for %s: %s", room.displayName, tostring(retryErr)))
					for _, p in ipairs(retryPlayers) do
						releaseFailedTeleportPlayer(p, room, "Lift dispatch failed. Please re-enter a lift to try again.")
					end
					checkRoomTeleportComplete(room, token)
				end
			else
				checkRoomTeleportComplete(room, token)
			end
		end
	end)

	-- Safety ceiling: never leave a room permanently stuck in Teleporting
	task.delay(TELEPORT_ROOM_SAFETY_TIMEOUT, function()
		if room.state == "Teleporting" and room.launchToken == token then
			for _, p in ipairs(squadPlayers) do
				local pt = pendingTeleports[p]
				if pt and pt.room == room and pt.launchToken == token then
					if p.Parent == Players then
						releaseFailedTeleportPlayer(p, room, "Lift dispatch timed out. Please re-enter a lift to try again.")
					else
						pendingTeleports[p] = nil
					end
				end
			end
			resetRoomToIdle(room, true)
		end
	end)
end

local function onTeleportInitFailed(
	player: Player,
	teleportResult: Enum.TeleportResult,
	errorMessage: string,
	_placeId: number,
	_teleportOptions: TeleportOptions
)
	local pt = pendingTeleports[player]
	if not pt then return end

	warn(string.format(
		"[QueueService] TeleportInitFailed for %s (%s): %s (retried=%s)",
		player.Name,
		tostring(teleportResult),
		tostring(errorMessage),
		tostring(pt.retried)
	))

	if player.Parent ~= Players then
		pendingTeleports[player] = nil
		checkRoomTeleportComplete(pt.room, pt.launchToken)
		return
	end

	if not pt.retried then
		pt.retried = true
		task.delay(TELEPORT_RETRY_DELAY, function()
			if pendingTeleports[player] ~= pt then return end
			if player.Parent ~= Players then
				pendingTeleports[player] = nil
				checkRoomTeleportComplete(pt.room, pt.launchToken)
				return
			end
			local ok, err = pcall(function()
				TeleportService:TeleportAsync(pt.placeId, { player }, pt.options)
			end)
			if not ok then
				warn(string.format("[QueueService] TeleportInitFailed retry threw for %s: %s", player.Name, tostring(err)))
				releaseFailedTeleportPlayer(player, pt.room, "Lift dispatch failed after retry. Please re-enter a lift.")
				checkRoomTeleportComplete(pt.room, pt.launchToken)
			end
		end)
	else
		releaseFailedTeleportPlayer(player, pt.room, "Lift dispatch failed. Please re-enter a lift to try again.")
		checkRoomTeleportComplete(pt.room, pt.launchToken)
	end
end

local function discoverRooms()
	table.clear(rooms)
	table.clear(roomsByIndex)

	local lobby = workspace:FindFirstChild("Lobby")
	local queueHall = if lobby then lobby:FindFirstChild("QueueHall") else nil
	local queueRoomsFolder = if queueHall then queueHall:FindFirstChild("QueueRooms") else nil
	if not queueRoomsFolder then
		warn("[QueueService] workspace.Lobby.QueueHall.QueueRooms not found; queue lifts disabled.")
		return
	end

	for _, child in ipairs(queueRoomsFolder:GetChildren()) do
		if not child:IsA("Model") then continue end
		local zoneInst = child:FindFirstChild("Zone")
		if not (zoneInst and zoneInst:IsA("BasePart")) then
			warn("[QueueService] Missing Zone BasePart on " .. child.Name)
			continue
		end

		local idxAttr = tonumber(child:GetAttribute("RoomIndex"))
		local parsedIdx = tonumber(string.match(child.Name, "(%d+)$"))
		local roomIdx = math.floor(idxAttr or parsedIdx or (#rooms + 1))
		local maxPlayers = math.clamp(math.floor(tonumber(child:GetAttribute("MaxPlayers")) or Config.MaxPlayers), 1, Config.MaxPlayers)
		local displayName = tostring(child:GetAttribute("DisplayName") or string.format("LIFT %02d", roomIdx))

		local exitInst = child:FindFirstChild("ExitPoint")
		local blockerInst = child:FindFirstChild("Blocker")
		local lightInst = child:FindFirstChild("StatusLight")
		local statusLight = if (lightInst and lightInst:IsA("BasePart")) then lightInst else nil
		local pointLight = if statusLight then statusLight:FindFirstChildOfClass("PointLight") else nil

		local room: QueueRoom = {
			index = roomIdx,
			model = child,
			displayName = displayName,
			maxPlayers = maxPlayers,
			zone = zoneInst,
			exitPoint = if (exitInst and exitInst:IsA("BasePart")) then exitInst else nil,
			blocker = if (blockerInst and blockerInst:IsA("BasePart")) then blockerInst else nil,
			statusLight = statusLight,
			pointLight = pointLight,
			state = "Idle",
			players = {},
			countdownExact = 0,
			countdownShown = 0,
			launchToken = 0,
		}

		table.insert(rooms, room)
		roomsByIndex[roomIdx] = room
		syncRoomVisualsAndAttributes(room)
	end

	table.sort(rooms, function(a, b)
		return a.index < b.index
	end)
end

local function stepQueue(dt: number)
	if not serviceEnabled or #rooms == 0 then return end

	-- 1. Validate currently queued players (menu/death/match/exit checks)
	for _, room in ipairs(rooms) do
		local i = #room.players
		while i >= 1 do
			local p = room.players[i]
			if not isPlayerEligible(p) then
				if pendingTeleports[p] then
					pendingTeleports[p] = nil
				end
				removePlayerFromRoom(p, room, false)
			else
				local hrp = getPlayerHrpAndHumanoid(p)
				local inside = hrp ~= nil and isPointInsidePart(room.zone, (hrp :: BasePart).Position)
				if not inside then
					if room.state == "Filling" then
						removePlayerFromRoom(p, room, false)
					elseif room.state == "Launching" or room.state == "Teleporting" then
						-- Hold queued players inside the lift cab while doors are sealed / dispatching
						movePlayerInsideZone(p, room)
					end
				end
			end
			i -= 1
		end
	end

	-- 2. Check all eligible unqueued players for entering a room Zone
	for _, p in ipairs(Players:GetPlayers()) do
		if playerRoom[p] ~= nil then continue end
		if not isPlayerEligible(p) then continue end
		local hrp = getPlayerHrpAndHumanoid(p)
		if not hrp then continue end
		local pos = hrp.Position

		for _, room in ipairs(rooms) do
			if isPointInsidePart(room.zone, pos) then
				if (room.state == "Idle" or room.state == "Filling") and #room.players < room.maxPlayers then
					addPlayerToRoom(p, room)
				else
					-- Full, Launching, or Teleporting: eject intruder to ExitPoint
					movePlayerToExit(p, room)
				end
				break
			end
		end
	end

	-- 3. Advance countdown timers and state transitions
	for _, room in ipairs(rooms) do
		if room.state == "Filling" or room.state == "Launching" then
			if #room.players == 0 then
				resetRoomToIdle(room, false)
				continue
			end

			local prevShown = room.countdownShown
			local prevState = room.state
			room.countdownExact = math.max(0, room.countdownExact - dt)

			if room.countdownExact <= 0 then
				launchRoom(room)
			else
				local nextShown = math.ceil(room.countdownExact)
				if room.state == "Filling" and nextShown <= LOCK_DURATION then
					room.state = "Launching"
				end
				if nextShown ~= prevShown or room.state ~= prevState then
					syncRoomVisualsAndAttributes(room)
				end
			end
		end
	end
end

function QueueService.SetStudioLaunchCallback(fn: ({ Player }) -> ())
	studioLaunchCb = fn
end

function QueueService.SetEnabled(enabled: boolean)
	serviceEnabled = enabled
	if not enabled then
		for _, room in ipairs(rooms) do
			resetRoomToIdle(room, true)
		end
		table.clear(playerRoom)
		table.clear(pendingTeleports)
	end
end

function QueueService.RemovePlayer(player: Player)
	lastLeaveRemote[player] = nil
	local pt = pendingTeleports[player]
	if pt then
		pendingTeleports[player] = nil
		local r = pt.room
		local tok = pt.launchToken
		removePlayerFromRoom(player, r, false)
		checkRoomTeleportComplete(r, tok)
		return
	end
	local r = playerRoom[player]
	if r then
		removePlayerFromRoom(player, r, false)
	elseif player.Parent == Players and (player:GetAttribute("RZ_QueueRoom") or 0) ~= 0 then
		player:SetAttribute("RZ_QueueRoom", 0)
	end
end

function QueueService.HandleQueueLeave(player: Player)
	if not serviceEnabled then return end
	local now = os.clock()
	local last = lastLeaveRemote[player] or 0
	if now - last < (Config.RemoteRateLimits.QueueLeave or 0.4) then
		return
	end
	lastLeaveRemote[player] = now

	local room = playerRoom[player]
	if not room then
		if player.Parent == Players then
			player:SetAttribute("RZ_QueueRoom", 0)
		end
		return
	end
	if room.state == "Teleporting" then
		-- Teleport already in flight
		return
	end
	removePlayerFromRoom(player, room, true)
end

-- Studio-only test helper: force-launch a queue room immediately (or trigger its countdown to 0)
function QueueService.ForceLaunchRoom(roomIndex: number, fallbackPlayer: Player?): (boolean, string?)
	if not RunService:IsStudio() then return false, "NOT_STUDIO" end
	local room = roomsByIndex[roomIndex]
	if not room then return false, "ROOM_NOT_FOUND" end
	if not serviceEnabled then return false, "QUEUE_DISABLED" end

	if #room.players == 0 and fallbackPlayer and isPlayerEligible(fallbackPlayer) then
		addPlayerToRoom(fallbackPlayer, room)
	end
	if #room.players == 0 then
		return false, "ROOM_EMPTY"
	end

	launchRoom(room)
	return true, nil
end

-- Studio-only test helper: shorten a room's countdown so real Filling -> Launching -> Teleporting can be verified quickly
function QueueService.SetRoomCountdownForTest(roomIndex: number, seconds: number): boolean
	if not RunService:IsStudio() then return false end
	local room = roomsByIndex[roomIndex]
	if not room then return false end
	if room.state ~= "Filling" and room.state ~= "Launching" then return false end
	room.countdownExact = math.max(0.1, seconds)
	if room.countdownExact <= LOCK_DURATION then
		room.state = "Launching"
	else
		room.state = "Filling"
	end
	syncRoomVisualsAndAttributes(room)
	return true
end

function QueueService.GetDebugState(): { [string]: any }
	local out = {}
	for _, room in ipairs(rooms) do
		local names: { string } = {}
		for _, p in ipairs(room.players) do
			table.insert(names, p.Name)
		end
		table.insert(out, {
			index = room.index,
			displayName = room.displayName,
			state = room.state,
			count = #room.players,
			maxPlayers = room.maxPlayers,
			countdown = room.countdownShown,
			blocker = if room.blocker then room.blocker.CanCollide else false,
			players = names,
		})
	end
	return {
		enabled = serviceEnabled,
		rooms = out,
	}
end

function QueueService.Init(enabled: boolean)
	serviceEnabled = enabled
	discoverRooms()

	if not initialized then
		initialized = true

		local queueLeaveRemote = Remotes:WaitForChild("QueueLeave", 10)
		if queueLeaveRemote and queueLeaveRemote:IsA("RemoteEvent") then
			queueLeaveRemote.OnServerEvent:Connect(function(player: Player)
				QueueService.HandleQueueLeave(player)
			end)
		end

		TeleportService.TeleportInitFailed:Connect(onTeleportInitFailed)

		task.spawn(function()
			local lastClock = os.clock()
			while true do
				task.wait(POLL_INTERVAL)
				local now = os.clock()
				local dt = math.clamp(now - lastClock, 0, 1.0)
				lastClock = now
				stepQueue(dt)
			end
		end)
	end
end

return QueueService
