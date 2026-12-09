--!strict
-- ServerScriptService.RZ_Server.JumpscareService
-- Manages all 5 Sprint 2 jumpscare sequences with 45s per-player cooldown:
-- ArchiveGlass (sequential corridor blackout), CoreHallLightsOut (3s blackout), LockerPeek, Mimic (via EntityService), EchoCapture

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local JumpscareRemote = Remotes:WaitForChild("Jumpscare") :: RemoteEvent

local JumpscareService = {}

local lastScareTime: { [Player]: number } = {}
local triggeredZonesPerPlayer: { [Player]: { [string]: boolean } } = {}
local activeZones: { BasePart } = {}
local mapRef: Instance? = nil
local running = false

local function isPointInsidePart(part: BasePart, point: Vector3): boolean
	local localPos = part.CFrame:PointToObjectSpace(point)
	local half = part.Size * 0.5
	return math.abs(localPos.X) <= half.X and math.abs(localPos.Y) <= half.Y and math.abs(localPos.Z) <= half.Z
end

local function sequentialLightBlackout(origin: Vector3, radius: number, sequential: boolean, holdDarkSec: number)
	if not mapRef then return end
	local arch = mapRef:FindFirstChild("Architecture")
	if not arch then return end

	local lights: { { light: Light, orig: number, dist: number } } = {}
	for _, desc in ipairs(arch:GetDescendants()) do
		if (desc:IsA("PointLight") or desc:IsA("SurfaceLight")) and desc.Parent and desc.Parent:IsA("BasePart") then
			if desc.Parent.Name ~= "AlarmBeacon" then
				local d = (desc.Parent.Position - origin).Magnitude
				if d <= radius then
					table.insert(lights, { light = desc, orig = desc.Brightness, dist = d })
				end
			end
		end
	end

	table.sort(lights, function(a, b)
		return a.dist < b.dist
	end)

	task.spawn(function()
		local stepDelay = if sequential and #lights > 1 then math.min(0.18, 0.85 / #lights) else 0
		for _, item in ipairs(lights) do
			if item.light and item.light.Parent then
				item.light.Brightness = 0
			end
			if stepDelay > 0 then
				task.wait(stepDelay)
			end
		end
		task.wait(holdDarkSec)
		for _, item in ipairs(lights) do
			if item.light and item.light.Parent then
				item.light.Brightness = item.orig
			end
		end
	end)
end

function JumpscareService.Trigger(
	player: Player,
	scareId: string,
	text: string,
	duration: number?,
	intensity: number?,
	bypassCooldown: boolean?,
	originPos: Vector3?,
	lookAtPos: Vector3?
): boolean
	if player.Parent ~= Players then return false end
	local now = os.clock()
	local last = lastScareTime[player] or -999
	if not bypassCooldown and (now - last) < Config.JumpscareCooldown then
		return false
	end

	lastScareTime[player] = now
	JumpscareRemote:FireClient(player, {
		id = scareId,
		duration = duration or 1.6,
		text = text,
		intensity = intensity or 0.9,
		originPos = originPos,
		lookAtPos = lookAtPos,
	})
	return true
end

function JumpscareService.TriggerLockerPeek(player: Player, lockerPos: Vector3): boolean
	return JumpscareService.Trigger(
		player,
		"LockerPeek",
		"IT IS RIGHT OUTSIDE",
		3.8,
		0.85,
		false,
		lockerPos,
		nil
	)
end

-- Purely cosmetic player-sent Phantom Scare (uses dedicated 90s cooldown + 3/round cap in PhantomScareService)
function JumpscareService.TriggerPhantom(victim: Player, senderDisplayName: string): boolean
	if victim.Parent ~= Players then return false end
	JumpscareRemote:FireClient(victim, {
		id = "Phantom",
		duration = 2.0,
		text = "A PHANTOM HAUNTED YOU",
		intensity = 0.85,
		senderName = senderDisplayName,
	})
	return true
end

function JumpscareService.BindMap(mapFolder: Instance)
	mapRef = mapFolder
	table.clear(activeZones)
	table.clear(triggeredZonesPerPlayer)

	local zones = mapFolder:FindFirstChild("Zones")
	if not zones then return end
	for _, child in ipairs(zones:GetChildren()) do
		if child:IsA("BasePart") and child:GetAttribute("JumpscareId") ~= nil then
			table.insert(activeZones, child)
		end
	end
end

function JumpscareService.Reset()
	table.clear(triggeredZonesPerPlayer)
	table.clear(activeZones)
	mapRef = nil
end

function JumpscareService.UnregisterPlayer(player: Player)
	lastScareTime[player] = nil
	triggeredZonesPerPlayer[player] = nil
end

function JumpscareService.Init()
	if running then return end
	running = true

	task.spawn(function()
		while running do
			task.wait(0.35)
			local state = Shared:GetAttribute("MatchState")
			if state ~= "Act1" and state ~= "Act2" and state ~= "Act3" then
				continue
			end

			for _, player in ipairs(Players:GetPlayers()) do
				if player:GetAttribute("Alive") ~= true or player:GetAttribute("Hidden") == true then
					continue
				end
				local char = player.Character
				local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
				if not (hrp and hrp:IsA("BasePart")) then continue end

				for _, zone in ipairs(activeZones) do
					if not zone.Parent then continue end
					local rawId = tostring(zone:GetAttribute("JumpscareId"))
					local pMap = triggeredZonesPerPlayer[player]
					if pMap and pMap[rawId] then continue end

					if isPointInsidePart(zone, hrp.Position) then
						if not pMap then
							pMap = {}
							triggeredZonesPerPlayer[player] = pMap
						end

						if zone.Name == "JumpscareZone_Archive" then
							local glassPos = zone.Position + Vector3.new(-3, 1.5, -5)
							local arch = mapRef and mapRef:FindFirstChild("Architecture")
							local ar = arch and arch:FindFirstChild("ArchiveRoom")
							local pane = ar and ar:FindFirstChild("ArchiveGlassPane")
							if pane and pane:IsA("BasePart") then
								local toPlayer = hrp.Position - pane.Position
								local side = if toPlayer.X >= 0 then -2.4 else 2.4
								glassPos = pane.Position + Vector3.new(side, 0.5, 0)
							end
							local fired = JumpscareService.Trigger(
								player,
								"ArchiveGlass",
								"SIGNAL BEHIND ARCHIVE GLASS",
								2.4,
								0.95,
								false,
								glassPos,
								hrp.Position
							)
							if fired then
								pMap[rawId] = true
								sequentialLightBlackout(hrp.Position, 48, true, 1.65)
							end
						elseif zone.Name == "JumpscareZone_CoreHall" then
							local fired = JumpscareService.Trigger(
								player,
								"CoreHallLightsOut",
								"POWER FAILURE // CORRIDOR",
								3.0,
								0.9,
								false,
								zone.Position,
								hrp.Position
							)
							if fired then
								pMap[rawId] = true
								sequentialLightBlackout(zone.Position, 52, false, 3.0)
							end
						else
							local text = tostring(zone:GetAttribute("JumpscareText") or "SIGNAL ANOMALY")
							local fired = JumpscareService.Trigger(player, rawId, text, 1.4, 0.85, false, zone.Position, hrp.Position)
							if fired then
								pMap[rawId] = true
								sequentialLightBlackout(zone.Position, 35, true, 1.8)
							end
						end
					end
				end
			end
		end
	end)
end

return JumpscareService
