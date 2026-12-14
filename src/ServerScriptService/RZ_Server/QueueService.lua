--!strict
-- ServerScriptService.RZ_Server.QueueService
-- Manages the 6 identical lobby queue lifts (workspace.Lobby.QueueHall.QueueRooms.QueueRoom_1..6).
-- Each lift's entry barrier is always solid. A host opens a lift from the console (squad size 1-6,
-- Standard/Hardcore, friends-only), invites players and starts the descent manually; others join
-- through the same console (friend + party + invite access), plus Roblox Party invites
-- (Player.PartyId + SocialService:GetPlayersByPartyId), TeleportService reserved-server
-- dispatch (with TeleportInitFailed retry), Studio transition delay + local fallback,
-- and immediate queue removal on CharacterRemoving / Humanoid.Died / PlayerRemoving.

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local SocialService = game:GetService("SocialService")
local TeleportService = game:GetService("TeleportService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")

local QueueService = {}

export type RoomState = "Idle" | "Filling" | "Launching" | "Teleporting"
export type RoomMode = "Solo" | "Public" | "Private"
export type Difficulty = "Standard" | "Hardcore"

type QueueRoom = {
	index: number,
	model: Model,
	displayName: string,
	mode: RoomMode,
	defaultDifficulty: Difficulty,
	difficulty: Difficulty,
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
	hostUserId: number,
	privateCode: string?,
	allowedUserIds: { [number]: boolean },
	studioSimulatedHost: boolean,
	friendsOnly: boolean,
}

export type HostSettings = {
	size: number,
	difficulty: Difficulty,
	friendsOnly: boolean,
}

type PendingTeleport = {
	room: QueueRoom,
	launchToken: number,
	options: TeleportOptions,
	placeId: number,
	retried: boolean,
}

type PartyInvite = {
	roomIndex: number,
	launchToken: number,
	sender: Player,
	expiresAt: number,
	token: number,
}

type FriendCacheEntry = {
	isFriend: boolean,
	expiresAt: number,
}

local COLOR_IDLE = Color3.fromRGB(80, 200, 255)
local COLOR_FILLING = Color3.fromRGB(255, 170, 40)
local COLOR_LOCKED = Color3.fromRGB(255, 50, 40)

-- Unambiguous uppercase alphanumeric alphabet (excludes 0, O, 1, I, L)
local CODE_ALPHABET = "ABCDEFGHJKMNPQRSTUVWXYZ23456789"
local CODE_LENGTH = 4

local POLL_INTERVAL = Config.QueuePollInterval or 0.2
local COUNTDOWN_NORMAL = Config.QueueCountdownNormal or 20
local LOCK_DURATION = Config.QueueLockDuration or 3
local STUDIO_TRANSITION_DELAY = Config.QueueStudioTransitionDelay or 2.5
local PARTY_INVITE_DURATION = Config.QueuePartyInviteDuration or 10.0
local PARTY_INVITE_RANGE = Config.QueuePartyInviteRange or 40.0
local HOST_INVITE_DURATION = Config.QueueHostInviteDuration or 30.0
local HOST_RANGE = (Config.LiftHostRange or 14) + 4 -- server slack over the client's console radius
local FRIEND_CACHE_TTL = 120.0
local TELEPORT_ROOM_SAFETY_TIMEOUT = 15.0
local TELEPORT_RETRY_DELAY = 1.5

local codeRng = Random.new()

local rooms: { QueueRoom } = {}
local roomsByIndex: { [number]: QueueRoom } = {}
local playerRoom: { [Player]: QueueRoom } = {}
local pendingTeleports: { [Player]: PendingTeleport } = {}
local remoteRates: { [Player]: { [string]: number } } = {}
local deniedTokens: { [Player]: number } = {}
local partyInvites: { [Player]: PartyInvite } = {}
local partyInviteTokens: { [Player]: number } = {}
local friendCache: { [string]: FriendCacheEntry } = {}
local pendingAccessChecks: { [Player]: number } = {}
local playerLifecycleConns: { [Player]: { RBXScriptConnection } } = {}
local playerHumanoidConns: { [Player]: RBXScriptConnection } = {}
local enteredThisTick: { [QueueRoom]: boolean } = {}

local queueInfoRemote: RemoteEvent? = nil
local serviceEnabled = false
local initialized = false
local studioLaunchCb: (({ Player }, Difficulty) -> ())? = nil

-- === Helper utilities ===

local function checkRate(player: Player, key: string, cooldown: number): boolean
	local now = os.clock()
	local bucket = remoteRates[player]
	if not bucket then
		bucket = {}
		remoteRates[player] = bucket
	end
	local last = bucket[key] or 0
	if now - last < cooldown then
		return false
	end
	bucket[key] = now
	return true
end

local function parseRoomIndexArg(raw: unknown): number?
	if typeof(raw) ~= "number" then return nil end
	local n = raw :: number
	if n ~= n or n == math.huge or n == -math.huge then return nil end
	if n < 1 or n > 20 or math.floor(n) ~= n then return nil end
	return n
end

local function generatePrivateCode(): string
	local chars = table.create(CODE_LENGTH)
	local alphabetLen = #CODE_ALPHABET
	for i = 1, CODE_LENGTH do
		local pick = codeRng:NextInteger(1, alphabetLen)
		chars[i] = string.sub(CODE_ALPHABET, pick, pick)
	end
	return table.concat(chars)
end

local function getLiftSequenceRemote(): RemoteEvent?
	local r = Remotes:FindFirstChild("LiftSequence")
	return if (r and r:IsA("RemoteEvent")) then r else nil
end

local function getQueueInfoRemote(): RemoteEvent?
	if queueInfoRemote and queueInfoRemote.Parent then
		return queueInfoRemote
	end
	local r = Remotes:FindFirstChild("QueueInfo")
	if r and r:IsA("RemoteEvent") then
		queueInfoRemote = r
		return r
	end
	return nil
end

local function fireQueueInfo(player: Player, payload: { [string]: any })
	if player.Parent ~= Players then return end
	local rem = getQueueInfoRemote()
	if rem then
		rem:FireClient(player, payload)
	end
end

-- Host-hosted lifts: every member learns who hosts (the host console only opens for the host).
local function broadcastPrivateRoomInfo(room: QueueRoom)
	if room.hostUserId == 0 then
		return
	end
	for _, p in ipairs(room.players) do
		if p.Parent == Players then
			fireQueueInfo(p, {
				kind = "RoomInfo",
				roomIndex = room.index,
				isHost = (p.UserId == room.hostUserId),
				size = room.maxPlayers,
				difficulty = room.difficulty,
				friendsOnly = room.friendsOnly,
			})
		end
	end
end

local function replyHost(player: Player, action: string, ok: boolean, err: string?)
	fireQueueInfo(player, { kind = "HostResult", action = action, ok = ok, err = err })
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
	local halfY = z.Size.Y * 0.5
	local localY = math.clamp(-halfY + 3.2, -halfY + 0.5, math.max(-halfY + 0.5, halfY - 0.5))
	local basePos = (z.CFrame * CFrame.new(0, localY, 0)).Position
	if room.exitPoint then
		local lookTarget = Vector3.new(room.exitPoint.Position.X, basePos.Y, room.exitPoint.Position.Z)
		if (lookTarget - basePos).Magnitude > 0.1 then
			movePlayerToCFrame(player, CFrame.lookAt(basePos, lookTarget))
			return
		end
	end
	movePlayerToCFrame(player, CFrame.new(basePos))
end

-- === Roblox Party API helpers (Player.PartyId + SocialService:GetPlayersByPartyId) ===

local function getPlayerPartyId(player: Player): string
	local ok, pid = pcall(function()
		return (player :: any).PartyId
	end)
	if ok and typeof(pid) == "string" and pid ~= "" then
		return pid
	end
	return ""
end

local function arePlayersInSameParty(a: Player, b: Player): boolean
	local pidA = getPlayerPartyId(a)
	if pidA == "" then return false end
	return pidA == getPlayerPartyId(b)
end

local function getOtherPartyMembers(player: Player): { Player }
	local partyId = getPlayerPartyId(player)
	if partyId == "" then
		return {}
	end
	local ok, members = pcall(function()
		return (SocialService :: any):GetPlayersByPartyId(partyId)
	end)
	if ok and typeof(members) == "table" then
		local out: { Player } = {}
		for _, m in ipairs(members :: { any }) do
			if typeof(m) == "Instance" and m:IsA("Player") and m ~= player and m.Parent == Players then
				table.insert(out, m)
			end
		end
		return out
	end
	-- Fallback if SocialService:GetPlayersByPartyId is unavailable in current runtime
	local fallback: { Player } = {}
	for _, other in ipairs(Players:GetPlayers()) do
		if other ~= player and other.Parent == Players and getPlayerPartyId(other) == partyId then
			table.insert(fallback, other)
		end
	end
	return fallback
end

-- === Friend check cache (pcall + TTL) ===

local function friendCacheKey(uidA: number, uidB: number): string
	if uidA <= uidB then
		return tostring(uidA) .. ":" .. tostring(uidB)
	end
	return tostring(uidB) .. ":" .. tostring(uidA)
end

local function getCachedFriend(uidA: number, uidB: number): boolean?
	local key = friendCacheKey(uidA, uidB)
	local entry = friendCache[key]
	if entry and os.clock() < entry.expiresAt then
		return entry.isFriend
	end
	return nil
end

local function setCachedFriend(uidA: number, uidB: number, isFriend: boolean)
	local key = friendCacheKey(uidA, uidB)
	friendCache[key] = {
		isFriend = isFriend,
		expiresAt = os.clock() + FRIEND_CACHE_TTL,
	}
end

local function clearFriendCacheForUser(uid: number)
	local prefix = tostring(uid) .. ":"
	local suffix = ":" .. tostring(uid)
	for k in pairs(friendCache) do
		if string.sub(k, 1, #prefix) == prefix or string.sub(k, -#suffix) == suffix then
			friendCache[k] = nil
		end
	end
end

local function prewarmFriendsForHost(hostUserId: number)
	if hostUserId <= 0 then return end
	for _, other in ipairs(Players:GetPlayers()) do
		if other.UserId > 0 and other.UserId ~= hostUserId and getCachedFriend(other.UserId, hostUserId) == nil then
			task.spawn(function()
				if other.Parent ~= Players then return end
				local ok, res = pcall(function()
					return other:IsFriendsWith(hostUserId)
				end)
				if ok and typeof(res) == "boolean" then
					setCachedFriend(other.UserId, hostUserId, res)
				end
			end)
		end
	end
end

-- === Denied / Party Invite attribute helpers ===

local function clearQueueDenied(player: Player)
	deniedTokens[player] = (deniedTokens[player] or 0) + 1
	if player.Parent == Players and (player:GetAttribute("RZ_QueueDenied") or 0) ~= 0 then
		player:SetAttribute("RZ_QueueDenied", 0)
	end
end

local function clearPartyInvite(player: Player)
	partyInviteTokens[player] = (partyInviteTokens[player] or 0) + 1
	partyInvites[player] = nil
	if player.Parent == Players and (player:GetAttribute("RZ_PartyInvite") or 0) ~= 0 then
		player:SetAttribute("RZ_PartyInvite", 0)
		player:SetAttribute("RZ_InviteFrom", nil)
	end
end

local function clearPartyInvitesForRoom(roomIndex: number)
	local toClear: { Player } = {}
	for p, inv in pairs(partyInvites) do
		if inv.roomIndex == roomIndex then
			table.insert(toClear, p)
		end
	end
	for _, p in ipairs(toClear) do
		clearPartyInvite(p)
	end
end

local function sendPartyInvites(joiner: Player, room: QueueRoom)
	if room.mode ~= "Public" and room.mode ~= "Private" then return end
	if room.state ~= "Filling" then return end
	if #room.players >= room.maxPlayers then return end

	local members = getOtherPartyMembers(joiner)
	if #members == 0 then return end

	local zonePos = room.zone.Position
	for _, member in ipairs(members) do
		if playerRoom[member] ~= nil then continue end
		if not isPlayerEligible(member) then continue end
		local hrp = getPlayerHrpAndHumanoid(member)
		if not hrp then continue end
		if (hrp.Position - zonePos).Magnitude > PARTY_INVITE_RANGE then continue end

		local tok = (partyInviteTokens[member] or 0) + 1
		partyInviteTokens[member] = tok
		partyInvites[member] = {
			roomIndex = room.index,
			launchToken = room.launchToken,
			sender = joiner,
			expiresAt = os.clock() + PARTY_INVITE_DURATION,
			token = tok,
		}
		member:SetAttribute("RZ_PartyInvite", room.index)

		task.delay(PARTY_INVITE_DURATION, function()
			local current = partyInvites[member]
			if current and current.token == tok then
				clearPartyInvite(member)
			end
		end)
	end
end

-- === Room visuals, attributes & state transitions ===

local function syncRoomVisualsAndAttributes(room: QueueRoom)
	local count = #room.players
	local shownCountdown = if (room.state == "Filling" or room.state == "Launching")
		then math.max(0, math.ceil(room.countdownExact))
		else 0
	room.countdownShown = shownCountdown

	room.model:SetAttribute("State", room.state)
	room.model:SetAttribute("Count", count)
	room.model:SetAttribute("Countdown", shownCountdown)
	room.model:SetAttribute("MaxPlayers", room.maxPlayers)
	room.model:SetAttribute("Mode", room.mode)
	room.model:SetAttribute("Difficulty", room.difficulty)
	room.model:SetAttribute("HostUserId", room.hostUserId)
	room.model:SetAttribute("FriendsOnly", room.friendsOnly)

	local color = COLOR_IDLE
	if room.state == "Filling" then
		color = COLOR_FILLING
	elseif room.state == "Launching" or room.state == "Teleporting" then
		color = COLOR_LOCKED
	end

	-- The entry barrier is always solid: players only get in through the host/join console,
	-- which moves them into the cab server-side. The invisible Blocker is the collider; four thin
	-- security beams across the doorway show it, tinted with the lift's state colour.
	local blocker = room.blocker
	if blocker then
		blocker.CanCollide = true
		blocker.CanQuery = false
		blocker.Transparency = 1
		local beams = room.model:FindFirstChild("BarrierBeams")
		if not beams then
			beams = Instance.new("Folder")
			beams.Name = "BarrierBeams"
			-- Blocker is a slab across the doorway: X = thickness, Y = height, Z = doorway width
			local width = blocker.Size.Z
			local halfH = blocker.Size.Y * 0.5
			for i, h in ipairs({ 1.2, 2.6, 4.0, 5.4 }) do
				local beam = Instance.new("Part")
				beam.Name = "Beam" .. i
				beam.Anchored = true
				beam.CanCollide = false
				beam.CanQuery = false
				beam.CanTouch = false
				beam.CastShadow = false
				beam.Material = Enum.Material.Neon
				beam.Transparency = 0.25
				beam.Size = Vector3.new(0.08, 0.08, width - 0.4)
				beam.CFrame = blocker.CFrame * CFrame.new(0, h - halfH, 0)
				beam.Parent = beams
			end
			beams.Parent = room.model
		end
		for _, beam in ipairs(beams:GetChildren()) do
			if beam:IsA("BasePart") then
				beam.Color = color
			end
		end
	end
	if room.statusLight then
		room.statusLight.Color = color
	end
	if room.pointLight then
		room.pointLight.Color = color
	end
end

local function clearPrivateRoomSession(room: QueueRoom)
	room.hostUserId = 0
	room.privateCode = nil
	table.clear(room.allowedUserIds)
	room.difficulty = room.defaultDifficulty
	room.studioSimulatedHost = false
	room.friendsOnly = false
	room.maxPlayers = Config.MaxPlayers
	room.mode = "Public"
end

local function applyHostSettings(room: QueueRoom, settings: HostSettings)
	room.maxPlayers = math.clamp(settings.size, math.max(1, #room.players), Config.MaxPlayers)
	room.difficulty = settings.difficulty
	room.friendsOnly = settings.friendsOnly
	room.mode = if room.maxPlayers == 1 then "Solo" elseif room.friendsOnly then "Private" else "Public"
end

-- Validates a client settings table. Returns nil on any malformed field.
local function parseHostSettings(raw: unknown): HostSettings?
	if typeof(raw) ~= "table" then return nil end
	local t = raw :: { [any]: any }
	local size = t.size
	if typeof(size) ~= "number" or size ~= size or math.floor(size) ~= size or size < 1 or size > Config.MaxPlayers then
		return nil
	end
	if t.difficulty ~= "Standard" and t.difficulty ~= "Hardcore" then return nil end
	if typeof(t.friendsOnly) ~= "boolean" then return nil end
	return { size = size, difficulty = t.difficulty, friendsOnly = t.friendsOnly }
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
	clearPrivateRoomSession(room)
	clearPartyInvitesForRoom(room.index)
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
		if room.studioSimulatedHost and room.state == "Filling" then
			syncRoomVisualsAndAttributes(room)
		elseif room.state == "Filling" or room.state == "Launching" then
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
			clearPrivateRoomSession(room)
			syncRoomVisualsAndAttributes(room)
		end
	else
		-- Hand the host console to the next member if the host left while others remain (not mid-teleport)
		if room.state ~= "Teleporting"
			and room.hostUserId == player.UserId
			and not room.studioSimulatedHost
		then
			local newHost = room.players[1]
			room.hostUserId = newHost.UserId
			room.allowedUserIds[newHost.UserId] = true
			prewarmFriendsForHost(room.hostUserId)
			syncRoomVisualsAndAttributes(room)
			broadcastPrivateRoomInfo(room)
		else
			syncRoomVisualsAndAttributes(room)
		end
	end
end

-- Adds a player to an OPEN (Filling) lift and moves them into the cab. Lifts are opened only by
-- openRoomAsHost; the countdown never runs on its own, the host starts the descent manually.
local function addPlayerToRoom(player: Player, room: QueueRoom): boolean
	if playerRoom[player] ~= nil then return false end
	if room.state ~= "Filling" then return false end
	if #room.players >= room.maxPlayers then return false end

	clearPartyInvite(player)
	clearQueueDenied(player)

	table.insert(room.players, player)
	playerRoom[player] = room
	player:SetAttribute("RZ_QueueRoom", room.index)
	enteredThisTick[room] = true
	movePlayerInsideZone(player, room)

	syncRoomVisualsAndAttributes(room)
	broadcastPrivateRoomInfo(room)

	if #room.players < room.maxPlayers then
		sendPartyInvites(player, room)
	else
		clearPartyInvitesForRoom(room.index)
	end
	return true
end

local function isNearRoom(player: Player, room: QueueRoom): boolean
	local hrp = getPlayerHrpAndHumanoid(player)
	if not hrp then return false end
	local anchor = if room.blocker then room.blocker.Position else room.zone.Position
	local d = hrp.Position - anchor
	return Vector3.new(d.X, 0, d.Z).Magnitude <= HOST_RANGE and math.abs(d.Y) <= 14
end

local function openRoomAsHost(player: Player, room: QueueRoom, settings: HostSettings): boolean
	if playerRoom[player] ~= nil or room.state ~= "Idle" then return false end
	clearPrivateRoomSession(room)
	room.launchToken += 1
	room.hostUserId = player.UserId
	room.allowedUserIds[player.UserId] = true
	room.state = "Filling"
	room.countdownExact = 0
	applyHostSettings(room, settings)
	prewarmFriendsForHost(room.hostUserId)
	if not addPlayerToRoom(player, room) then
		resetRoomToIdle(room, false)
		return false
	end
	return true
end

-- === Private room access control ===

-- Returns "allowed" | "denied" | "pending" (when async IsFriendsWith check is required)
local function checkPrivateRoomAccessSync(player: Player, room: QueueRoom): "allowed" | "denied" | "pending"
	if not room.friendsOnly then return "allowed" end
	if room.hostUserId == 0 then return "allowed" end
	if player.UserId == room.hostUserId then return "allowed" end
	if room.allowedUserIds[player.UserId] == true then return "allowed" end

	-- Party members are always allowed into a private lift whose host is in their party
	local hostPlayer = Players:GetPlayerByUserId(room.hostUserId)
	if hostPlayer and arePlayersInSameParty(player, hostPlayer) then
		return "allowed"
	end

	-- Cached Roblox friend check
	local cached = getCachedFriend(player.UserId, room.hostUserId)
	if cached ~= nil then
		return if cached then "allowed" else "denied"
	end

	-- Cannot call IsFriendsWith with non-positive test UserIds
	if player.UserId <= 0 or room.hostUserId <= 0 then
		return "denied"
	end

	return "pending"
end

local function resolvePrivateAccessAsync(player: Player, room: QueueRoom)
	if pendingAccessChecks[player] == room.index then
		return
	end
	local checkedHostId = room.hostUserId
	pendingAccessChecks[player] = room.index

	task.spawn(function()
		local ok, res = pcall(function()
			return player:IsFriendsWith(checkedHostId)
		end)
		local isFriend = (ok and res == true)
		if ok and typeof(res) == "boolean" then
			setCachedFriend(player.UserId, checkedHostId, isFriend)
		end

		if pendingAccessChecks[player] == room.index then
			pendingAccessChecks[player] = nil
		end

		if not serviceEnabled or player.Parent ~= Players or playerRoom[player] ~= nil then
			return
		end
		if not isPlayerEligible(player) or not isNearRoom(player, room) then return end

		if room.state ~= "Filling" or #room.players >= room.maxPlayers then
			replyHost(player, "Join", false, "LIFT_FULL")
			return
		end
		if room.hostUserId == 0 or room.hostUserId ~= checkedHostId then
			replyHost(player, "Join", false, "HOST_CHANGED")
			return
		end

		if isFriend or checkPrivateRoomAccessSync(player, room) == "allowed" then
			addPlayerToRoom(player, room)
			replyHost(player, "Join", true, nil)
		else
			replyHost(player, "Join", false, "FRIENDS_ONLY")
		end
	end)
end

-- === Launch & Teleport ===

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

	local launchDifficulty: Difficulty = room.difficulty
	local launchMode: RoomMode = room.mode

	room.state = "Teleporting"
	room.countdownExact = 0
	room.launchToken += 1
	local token = room.launchToken
	clearPartyInvitesForRoom(room.index)
	syncRoomVisualsAndAttributes(room)

	-- Studio fallback: hold in Teleporting (~2.5s) so clients close doors & fade to black,
	-- then start the match locally at the lift's difficulty and reset room to Idle.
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

		task.delay(STUDIO_TRANSITION_DELAY, function()
			if room.state ~= "Teleporting" or room.launchToken ~= token then
				return
			end
			local finalSquad: { Player } = {}
			for _, p in ipairs(squadPlayers) do
				if p.Parent == Players and isPlayerEligible(p) then
					table.insert(finalSquad, p)
				end
			end
			local currentMatchState = tostring(Shared:GetAttribute("MatchState") or "Lobby")
			if #finalSquad == 0 or currentMatchState ~= "Lobby" then
				for _, p in ipairs(finalSquad) do
					movePlayerToExit(p, room)
					if currentMatchState ~= "Lobby" then
						notifyPlayer(p, "A local Studio match is already in progress.")
					end
				end
				resetRoomToIdle(room, true)
				return
			end

			if studioLaunchCb then
				studioLaunchCb(finalSquad, launchDifficulty)
			end
			resetRoomToIdle(room, true)
		end)
		return
	end

	-- Live server: dispatch squad to a fresh reserved server of this place (never TeleportPartyAsync)
	local reservedServerId = HttpService:GenerateGUID(false)
	local teleportData = {
		rzMatch = true,
		roomIndex = room.index,
		mode = launchMode,
		squad = squadUserIds,
		difficulty = launchDifficulty,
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

-- === Room discovery ===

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

	local roomConfigs = Config.QueueRooms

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

		local cfg = if typeof(roomConfigs) == "table" then roomConfigs[roomIdx] else nil
		local mode: RoomMode = "Public"
		if cfg and (cfg.Mode == "Solo" or cfg.Mode == "Public" or cfg.Mode == "Private") then
			mode = cfg.Mode
		end
		local defaultDifficulty: Difficulty = "Standard"
		if cfg and (cfg.Difficulty == "Standard" or cfg.Difficulty == "Hardcore") then
			defaultDifficulty = cfg.Difficulty
		end
		local rawMax = if cfg and typeof(cfg.MaxPlayers) == "number"
			then cfg.MaxPlayers
			else (tonumber(child:GetAttribute("MaxPlayers")) or Config.MaxPlayers)
		local maxPlayers = math.clamp(math.floor(rawMax), 1, Config.MaxPlayers)
		if mode == "Solo" then
			maxPlayers = 1
		end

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
			mode = mode,
			defaultDifficulty = defaultDifficulty,
			difficulty = defaultDifficulty,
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
			hostUserId = 0,
			privateCode = nil,
			allowedUserIds = {},
			studioSimulatedHost = false,
			friendsOnly = false,
		}

		table.insert(rooms, room)
		roomsByIndex[roomIdx] = room
		syncRoomVisualsAndAttributes(room)
	end

	table.sort(rooms, function(a, b)
		return a.index < b.index
	end)
end

-- === Polling loop ===

local function stepQueue(dt: number)
	if not serviceEnabled or #rooms == 0 then return end

	table.clear(enteredThisTick)

	-- 1. Validate currently queued players (menu/death/match/exit checks)
	for _, room in ipairs(rooms) do
		local i = #room.players
		while i >= 1 do
			local p = room.players[i]
			if not isPlayerEligible(p) then
				local pt = pendingTeleports[p]
				if pt then
					pendingTeleports[p] = nil
					local tok = pt.launchToken
					removePlayerFromRoom(p, room, false)
					checkRoomTeleportComplete(room, tok)
				else
					removePlayerFromRoom(p, room, false)
				end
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
		if pendingAccessChecks[p] ~= nil then continue end
		if not isPlayerEligible(p) then continue end
		local hrp = getPlayerHrpAndHumanoid(p)
		if not hrp then continue end
		local pos = hrp.Position

		for _, room in ipairs(rooms) do
			if isPointInsidePart(room.zone, pos) then
				-- Nobody walks in: entry goes through the host/join console. Anyone inside a cab
				-- without a queue slot (glitched past the barrier) is put back in the hall.
				movePlayerToExit(p, room)
				break
			end
		end
	end

	-- 3. Advance countdown timers and state transitions
	for _, room in ipairs(rooms) do
		if room.state == "Filling" or room.state == "Launching" then
			if #room.players == 0 then
				if not room.studioSimulatedHost then
					resetRoomToIdle(room, false)
				end
				continue
			end

			if enteredThisTick[room] or room.state == "Filling" then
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
					clearPartyInvitesForRoom(room.index)
				end
				if nextShown ~= prevShown or room.state ~= prevState then
					syncRoomVisualsAndAttributes(room)
				end
			end
		end
	end
end

-- === Immediate player lifecycle hooks (CharacterRemoving / Humanoid.Died / PlayerRemoving) ===

local function handleImmediateDrop(player: Player)
	pendingAccessChecks[player] = nil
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

local function bindCharacterLifecycle(player: Player, char: Model)
	local prevHumConn = playerHumanoidConns[player]
	if prevHumConn then
		prevHumConn:Disconnect()
		playerHumanoidConns[player] = nil
	end

	local function hookHumanoid(hum: Humanoid)
		if player.Parent ~= Players or player.Character ~= char then return end
		local old = playerHumanoidConns[player]
		if old then
			old:Disconnect()
		end
		playerHumanoidConns[player] = hum.Died:Connect(function()
			handleImmediateDrop(player)
		end)
	end

	local existingHum = char:FindFirstChildOfClass("Humanoid")
	if existingHum then
		hookHumanoid(existingHum)
	else
		task.spawn(function()
			local hum = char:WaitForChild("Humanoid", 5)
			if hum and hum:IsA("Humanoid") then
				hookHumanoid(hum)
			end
		end)
	end
end

local function registerPlayerLifecycle(player: Player)
	if playerLifecycleConns[player] then return end

	local conns: { RBXScriptConnection } = {}
	table.insert(conns, player.CharacterAdded:Connect(function(char: Model)
		bindCharacterLifecycle(player, char)
	end))
	table.insert(conns, player.CharacterRemoving:Connect(function()
		local humConn = playerHumanoidConns[player]
		if humConn then
			humConn:Disconnect()
			playerHumanoidConns[player] = nil
		end
		handleImmediateDrop(player)
	end))
	playerLifecycleConns[player] = conns

	if player.Character then
		bindCharacterLifecycle(player, player.Character)
	end

	-- Pre-warm friend cache for any currently active private room host
	for _, room in ipairs(rooms) do
		if room.mode == "Private" and room.hostUserId > 0 and player.UserId > 0 and player.UserId ~= room.hostUserId then
			local hostId = room.hostUserId
			if getCachedFriend(player.UserId, hostId) == nil then
				task.spawn(function()
					if player.Parent ~= Players then return end
					local ok, res = pcall(function()
						return player:IsFriendsWith(hostId)
					end)
					if ok and typeof(res) == "boolean" then
						setCachedFriend(player.UserId, hostId, res)
					end
				end)
			end
		end
	end
end

local function unregisterPlayerLifecycle(player: Player)
	local humConn = playerHumanoidConns[player]
	if humConn then
		humConn:Disconnect()
		playerHumanoidConns[player] = nil
	end
	local conns = playerLifecycleConns[player]
	if conns then
		for _, c in ipairs(conns) do
			c:Disconnect()
		end
		playerLifecycleConns[player] = nil
	end
	remoteRates[player] = nil
	pendingAccessChecks[player] = nil
	deniedTokens[player] = nil
	partyInvites[player] = nil
	partyInviteTokens[player] = nil
	clearFriendCacheForUser(player.UserId)
	handleImmediateDrop(player)
end

-- === Public API ===

function QueueService.SetStudioLaunchCallback(fn: ({ Player }, Difficulty) -> ())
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
		table.clear(pendingAccessChecks)
		for _, p in ipairs(Players:GetPlayers()) do
			clearPartyInvite(p)
			clearQueueDenied(p)
		end
	end
end

function QueueService.RemovePlayer(player: Player)
	clearPartyInvite(player)
	clearQueueDenied(player)
	handleImmediateDrop(player)
end

function QueueService.HandleQueueLeave(player: Player)
	if not serviceEnabled then return end
	if not checkRate(player, "QueueLeave", Config.RemoteRateLimits.QueueLeave or 0.4) then
		return
	end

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

function QueueService.HandleQueueJoinCode(player: Player, roomIndexRaw: unknown, codeRaw: unknown)
	if not serviceEnabled then return end
	if not checkRate(player, "QueueJoinCode", Config.RemoteRateLimits.QueueJoinCode or 0.5) then
		return
	end

	local roomIndex = parseRoomIndexArg(roomIndexRaw)
	if not roomIndex then return end
	if typeof(codeRaw) ~= "string" then return end
	local codeStr = codeRaw :: string
	if #codeStr > 32 then return end

	if player:GetAttribute("InMenu") == true or player:GetAttribute("InMatch") == true then
		return
	end

	local room = roomsByIndex[roomIndex]
	local trimmed = string.upper(string.match(codeStr, "^%s*(.-)%s*$") or "")

	if not room
		or room.mode ~= "Private"
		or room.hostUserId == 0
		or room.privateCode == nil
		or #trimmed ~= CODE_LENGTH
		or trimmed ~= string.upper(room.privateCode)
	then
		fireQueueInfo(player, {
			roomIndex = roomIndex,
			ok = false,
			err = "BAD_CODE",
		})
		return
	end

	room.allowedUserIds[player.UserId] = true
	clearQueueDenied(player)
	fireQueueInfo(player, {
		roomIndex = room.index,
		ok = true,
	})
end

function QueueService.HandleQueueSetDifficulty(player: Player, roomIndexRaw: unknown, diffRaw: unknown)
	if not serviceEnabled then return end
	if not checkRate(player, "QueueSetDifficulty", Config.RemoteRateLimits.QueueSetDifficulty or 0.4) then
		return
	end

	local roomIndex = parseRoomIndexArg(roomIndexRaw)
	if not roomIndex then return end
	if diffRaw ~= "Standard" and diffRaw ~= "Hardcore" then return end

	local room = roomsByIndex[roomIndex]
	if not room then return end
	if room.state ~= "Filling" then return end
	if room.hostUserId ~= player.UserId then return end
	if playerRoom[player] ~= room then return end

	room.difficulty = diffRaw :: Difficulty
	syncRoomVisualsAndAttributes(room)
	broadcastPrivateRoomInfo(room)
end

function QueueService.HandleQueueAcceptInvite(player: Player, roomIndexRaw: unknown)
	if not serviceEnabled then return end
	if not checkRate(player, "QueueAcceptInvite", Config.RemoteRateLimits.QueueAcceptInvite or 0.5) then
		return
	end

	local roomIndex = parseRoomIndexArg(roomIndexRaw)
	if not roomIndex then return end
	if playerRoom[player] ~= nil then return end
	if not isPlayerEligible(player) then return end

	local inv = partyInvites[player]
	if not inv or inv.roomIndex ~= roomIndex or os.clock() > inv.expiresAt then
		clearPartyInvite(player)
		return
	end

	local room = roomsByIndex[roomIndex]
	if not room
		or room.state ~= "Filling"
		or #room.players >= room.maxPlayers
		or inv.launchToken ~= room.launchToken
	then
		clearPartyInvite(player)
		return
	end

	if room.friendsOnly and room.hostUserId ~= 0 then
		local allowed = (checkPrivateRoomAccessSync(player, room) == "allowed")
		if not allowed then
			-- Also allow if the inviting party member is still queued in this private lift and still in the same party
			local sender = inv.sender
			if sender.Parent == Players
				and playerRoom[sender] == room
				and arePlayersInSameParty(player, sender)
			then
				room.allowedUserIds[player.UserId] = true
				allowed = true
			end
		end
		if not allowed then
			clearPartyInvite(player)
			return
		end
	end

	clearPartyInvite(player)
	clearQueueDenied(player)
	addPlayerToRoom(player, room)
end

-- === Host console (open lift, configure, invite, manual start, join) ===

local function findRoomForHost(player: Player): QueueRoom?
	local room = playerRoom[player]
	if room and room.hostUserId == player.UserId then
		return room
	end
	return nil
end

function QueueService.HandleQueueHost(player: Player, actionRaw: unknown, arg1: unknown, arg2: unknown)
	if not serviceEnabled then return end
	if not checkRate(player, "QueueHost", Config.RemoteRateLimits.QueueHost or 0.25) then
		return
	end
	if typeof(actionRaw) ~= "string" then return end
	local action = actionRaw :: string
	if player:GetAttribute("InMenu") == true or player:GetAttribute("InMatch") == true then
		return
	end

	if action == "Open" then
		local roomIndex = parseRoomIndexArg(arg1)
		local settings = parseHostSettings(arg2)
		local room = if roomIndex then roomsByIndex[roomIndex] else nil
		if not room or not settings then return end
		if playerRoom[player] ~= nil then
			replyHost(player, action, false, "ALREADY_QUEUED")
		elseif not isPlayerEligible(player) or not isNearRoom(player, room) then
			replyHost(player, action, false, "TOO_FAR")
		elseif room.state ~= "Idle" then
			replyHost(player, action, false, "LIFT_TAKEN")
		elseif openRoomAsHost(player, room, settings) then
			replyHost(player, action, true, nil)
		else
			replyHost(player, action, false, "LIFT_TAKEN")
		end
	elseif action == "Configure" then
		local settings = parseHostSettings(arg1)
		local room = findRoomForHost(player)
		if not room or not settings or room.state ~= "Filling" then return end
		if settings.size < #room.players then
			replyHost(player, action, false, "SIZE_BELOW_SQUAD")
			settings.size = #room.players
		end
		applyHostSettings(room, settings)
		if #room.players >= room.maxPlayers then
			clearPartyInvitesForRoom(room.index)
		end
		syncRoomVisualsAndAttributes(room)
		broadcastPrivateRoomInfo(room)
	elseif action == "Start" then
		local room = findRoomForHost(player)
		if not room or room.state ~= "Filling" then return end
		room.state = "Launching"
		room.countdownExact = LOCK_DURATION
		clearPartyInvitesForRoom(room.index)
		syncRoomVisualsAndAttributes(room)
		replyHost(player, action, true, nil)
	elseif action == "Invite" then
		local room = findRoomForHost(player)
		if not room or room.state ~= "Filling" then return end
		if typeof(arg1) ~= "number" then return end
		local target = Players:GetPlayerByUserId(arg1 :: number)
		if not target or target == player then return end
		if #room.players >= room.maxPlayers then
			replyHost(player, action, false, "LIFT_FULL")
			return
		end
		if playerRoom[target] ~= nil or not isPlayerEligible(target) then
			replyHost(player, action, false, "UNAVAILABLE")
			return
		end
		-- An invite is a pass: it bypasses friends-only for that player
		room.allowedUserIds[target.UserId] = true
		local tok = (partyInviteTokens[target] or 0) + 1
		partyInviteTokens[target] = tok
		partyInvites[target] = {
			roomIndex = room.index,
			launchToken = room.launchToken,
			sender = player,
			expiresAt = os.clock() + HOST_INVITE_DURATION,
			token = tok,
		}
		target:SetAttribute("RZ_InviteFrom", player.DisplayName)
		target:SetAttribute("RZ_PartyInvite", room.index)
		task.delay(HOST_INVITE_DURATION, function()
			local current = partyInvites[target]
			if current and current.token == tok then
				clearPartyInvite(target)
			end
		end)
		replyHost(player, action, true, nil)
	elseif action == "Join" then
		local roomIndex = parseRoomIndexArg(arg1)
		local room = if roomIndex then roomsByIndex[roomIndex] else nil
		if not room then return end
		if playerRoom[player] ~= nil then
			replyHost(player, action, false, "ALREADY_QUEUED")
			return
		end
		if not isPlayerEligible(player) or not isNearRoom(player, room) then
			replyHost(player, action, false, "TOO_FAR")
			return
		end
		if room.state ~= "Filling" then
			replyHost(player, action, false, if room.state == "Idle" then "NO_HOST" else "LIFT_SEALED")
			return
		end
		if #room.players >= room.maxPlayers then
			replyHost(player, action, false, "LIFT_FULL")
			return
		end
		local access = checkPrivateRoomAccessSync(player, room)
		if access == "allowed" then
			addPlayerToRoom(player, room)
			replyHost(player, action, true, nil)
		elseif access == "denied" then
			replyHost(player, action, false, "FRIENDS_ONLY")
		else
			resolvePrivateAccessAsync(player, room)
		end
	end
end

-- === Studio-only test helpers ===

function QueueService.ForceLaunchRoom(roomIndex: number, fallbackPlayer: Player?): (boolean, string?)
	if not RunService:IsStudio() then return false, "NOT_STUDIO" end
	local room = roomsByIndex[roomIndex]
	if not room then return false, "ROOM_NOT_FOUND" end
	if not serviceEnabled then return false, "QUEUE_DISABLED" end

	if #room.players == 0 and fallbackPlayer and isPlayerEligible(fallbackPlayer) then
		if room.state == "Idle" then
			openRoomAsHost(fallbackPlayer, room, { size = Config.MaxPlayers, difficulty = room.difficulty, friendsOnly = false })
		else
			addPlayerToRoom(fallbackPlayer, room)
		end
	end
	if #room.players == 0 then
		return false, "ROOM_EMPTY"
	end

	launchRoom(room)
	return true, nil
end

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

function QueueService._StudioGetPrivateCode(roomIndex: number): string?
	if not RunService:IsStudio() then return nil end
	local room = roomsByIndex[roomIndex]
	if not room then return nil end
	return room.privateCode
end

function QueueService._StudioSimulatePrivateHost(roomIndex: number, fakeHostUserId: number): (boolean, string?)
	if not RunService:IsStudio() then return false, nil end
	local room = roomsByIndex[roomIndex]
	if not room then return false, nil end
	resetRoomToIdle(room, true)
	room.studioSimulatedHost = true
	room.hostUserId = fakeHostUserId
	room.privateCode = generatePrivateCode()
	room.allowedUserIds[fakeHostUserId] = true
	room.friendsOnly = true
	room.mode = "Private"
	room.state = "Filling"
	room.countdownExact = COUNTDOWN_NORMAL
	syncRoomVisualsAndAttributes(room)
	return true, room.privateCode
end

function QueueService._StudioResetRoom(roomIndex: number): boolean
	if not RunService:IsStudio() then return false end
	local room = roomsByIndex[roomIndex]
	if not room then return false end
	resetRoomToIdle(room, true)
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
			mode = room.mode,
			difficulty = room.difficulty,
			hostUserId = room.hostUserId,
			hasPrivateCode = room.privateCode ~= nil,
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

		local qInfo = Remotes:WaitForChild("QueueInfo", 10)
		if qInfo and qInfo:IsA("RemoteEvent") then
			queueInfoRemote = qInfo
		end

		local queueLeaveRemote = Remotes:WaitForChild("QueueLeave", 10)
		if queueLeaveRemote and queueLeaveRemote:IsA("RemoteEvent") then
			queueLeaveRemote.OnServerEvent:Connect(function(player: Player)
				QueueService.HandleQueueLeave(player)
			end)
		end

		local queueJoinCodeRemote = Remotes:WaitForChild("QueueJoinCode", 10)
		if queueJoinCodeRemote and queueJoinCodeRemote:IsA("RemoteEvent") then
			queueJoinCodeRemote.OnServerEvent:Connect(function(player: Player, roomIndex: unknown, code: unknown)
				QueueService.HandleQueueJoinCode(player, roomIndex, code)
			end)
		end

		local queueSetDiffRemote = Remotes:WaitForChild("QueueSetDifficulty", 10)
		if queueSetDiffRemote and queueSetDiffRemote:IsA("RemoteEvent") then
			queueSetDiffRemote.OnServerEvent:Connect(function(player: Player, roomIndex: unknown, diff: unknown)
				QueueService.HandleQueueSetDifficulty(player, roomIndex, diff)
			end)
		end

		local queueHostRemote = Remotes:WaitForChild("QueueHost", 10)
		if queueHostRemote and queueHostRemote:IsA("RemoteEvent") then
			queueHostRemote.OnServerEvent:Connect(function(player: Player, action: unknown, a1: unknown, a2: unknown)
				QueueService.HandleQueueHost(player, action, a1, a2)
			end)
		end

		local queueAcceptInviteRemote = Remotes:WaitForChild("QueueAcceptInvite", 10)
		if queueAcceptInviteRemote and queueAcceptInviteRemote:IsA("RemoteEvent") then
			queueAcceptInviteRemote.OnServerEvent:Connect(function(player: Player, roomIndex: unknown)
				QueueService.HandleQueueAcceptInvite(player, roomIndex)
			end)
		end

		TeleportService.TeleportInitFailed:Connect(onTeleportInitFailed)

		Players.PlayerAdded:Connect(registerPlayerLifecycle)
		Players.PlayerRemoving:Connect(unregisterPlayerLifecycle)
		for _, p in ipairs(Players:GetPlayers()) do
			registerPlayerLifecycle(p)
		end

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
