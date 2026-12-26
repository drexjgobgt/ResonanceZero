--!strict
-- ServerScriptService.RZ_Server.JumpscareService
-- Jumpscares v2: manages all classic scares (ArchiveGlass, CoreHallLightsOut, LockerPeek, Mimic, EchoCapture)
-- PLUS 4 new earned scares (CorridorBlackoutBreath, HallwaySilhouette, HudGlitchEcho, OpenLockerCreak)
-- with randomized 60-90s per-player big-scare cooldowns and shuffled non-repeating bags.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local JumpscareRemote = Remotes:WaitForChild("Jumpscare") :: RemoteEvent
local WorldSfxRemote = Remotes:WaitForChild("WorldSfx") :: RemoteEvent

local JumpscareService = {}

local nextBigScareAllowed: { [Player]: number } = {}
local nextAmbientScareAt: { [Player]: number } = {}
local playerScareBag: { [Player]: { string } } = {}
local passedLockers: { [Player]: { [Model]: boolean } } = {}
local openedLockers: { [Model]: boolean } = {}
local triggeredZonesPerPlayer: { [Player]: { [string]: boolean } } = {}
local activeZones: { BasePart } = {}
-- Lights currently held dark: overlapping blackouts share one record so 0 is never saved as the real brightness
local darkLights: { [Light]: { orig: number, holds: number } } = {}
local mapRef: Instance? = nil
local running = false

local DYNAMIC_BIG_SCARES = {
	"CorridorBlackoutBreath",
	"HallwaySilhouette",
	"HudGlitchEcho",
}

local function isPointInsidePart(part: BasePart, point: Vector3): boolean
	local localPos = part.CFrame:PointToObjectSpace(point)
	local half = part.Size * 0.5
	return math.abs(localPos.X) <= half.X and math.abs(localPos.Y) <= half.Y and math.abs(localPos.Z) <= half.Z
end

local function sequentialLightBlackout(origin: Vector3, radius: number, sequential: boolean, holdDarkSec: number, towardOrigin: boolean?)
	if not mapRef then return end
	local arch = mapRef:FindFirstChild("Architecture")
	if not arch then return end

	local lights: { { light: Light, dist: number } } = {}
	for _, desc in ipairs(arch:GetDescendants()) do
		if (desc:IsA("PointLight") or desc:IsA("SurfaceLight")) and desc.Parent and desc.Parent:IsA("BasePart") then
			if desc.Parent.Name ~= "AlarmBeacon" then
				local d = (desc.Parent.Position - origin).Magnitude
				if d <= radius then
					table.insert(lights, { light = desc, dist = d })
				end
			end
		end
	end

	table.sort(lights, function(a, b)
		if towardOrigin then
			return a.dist > b.dist -- far to near (darkness rushing toward player!)
		end
		return a.dist < b.dist
	end)

	task.spawn(function()
		local stepDelay = if sequential and #lights > 1 then math.clamp(1.1 / #lights, 0.14, 0.26) else 0
		for _, item in ipairs(lights) do
			if item.light and item.light.Parent then
				local rec = darkLights[item.light]
				if rec then
					rec.holds += 1
				else
					darkLights[item.light] = { orig = item.light.Brightness, holds = 1 }
				end
				item.light.Brightness = 0
				if sequential and item.light.Parent:IsA("BasePart") then
					WorldSfxRemote:FireAllClients({
						soundName = "FlashlightClick",
						position = item.light.Parent.Position,
						maxDist = 48,
						volume = 0.55,
						pitch = 0.62,
					})
				end
			end
			if stepDelay > 0 then
				task.wait(stepDelay)
			end
		end
		task.wait(holdDarkSec)
		for _, item in ipairs(lights) do
			local rec = darkLights[item.light]
			if rec then
				rec.holds -= 1
				if rec.holds <= 0 then
					darkLights[item.light] = nil
					if item.light.Parent then
						item.light.Brightness = rec.orig
					end
				end
			end
		end
	end)
end

local function drawNextDynamicScare(player: Player): string
	local bag = playerScareBag[player]
	if not bag or #bag == 0 then
		bag = table.clone(DYNAMIC_BIG_SCARES)
		for i = #bag, 2, -1 do
			local j = math.random(1, i)
			bag[i], bag[j] = bag[j], bag[i]
		end
		playerScareBag[player] = bag
	end
	return table.remove(bag) :: string
end

local function computeHallwaySpotAhead(hrp: BasePart, char: Model): Vector3?
	local look = Vector3.new(hrp.CFrame.LookVector.X, 0, hrp.CFrame.LookVector.Z)
	if look.Magnitude < 0.01 then return nil end
	look = look.Unit

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.RespectCanCollide = true
	params.IgnoreWater = true
	local ignore: { Instance } = { char }
	local zones = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("Zones")
	if zones then table.insert(ignore, zones) end
	params.FilterDescendantsInstances = ignore

	local origin = hrp.Position + Vector3.new(0, 1.4, 0)
	local hit = workspace:Raycast(origin, look * 38, params)
	local dist = if hit then (hit.Distance - 3.2) else 34
	if dist < 16 then
		return nil
	end
	return Vector3.new(origin.X + look.X * dist, hrp.Position.Y, origin.Z + look.Z * dist)
end

local function crackOpenLockerDoor(locker: Model)
	if openedLockers[locker] or locker:GetAttribute("Occupied") == true then return end
	openedLockers[locker] = true
	local prim = locker.PrimaryPart
	local doorParts: { BasePart } = {}
	for _, d in ipairs(locker:GetDescendants()) do
		if d:IsA("BasePart") and (d.Name == "locker_door" or d.Name == "LockerDoor" or d.Name == "locker_handle" or d.Name == "locker_tag") then
			table.insert(doorParts, d)
		end
	end
	if #doorParts == 0 then return end

	local pivotPos = if prim then prim.Position + prim.CFrame.RightVector * 1.45 else doorParts[1].Position
	local pivotCf = CFrame.new(pivotPos)
	local swingRot = CFrame.Angles(0, math.rad(28), 0)
	local origCFrames: { { part: BasePart, cf: CFrame } } = {}
	for _, p in ipairs(doorParts) do
		table.insert(origCFrames, { part = p, cf = p.CFrame })
		local rel = pivotCf:ToObjectSpace(p.CFrame)
		local targetCf = pivotCf * swingRot * rel
		TweenService:Create(p, TweenInfo.new(1.1, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
			CFrame = targetCf,
		}):Play()
	end
	if prim then
		WorldSfxRemote:FireAllClients({
			soundName = "DoorCreak",
			position = prim.Position,
			maxDist = 52,
			volume = 0.68,
			pitch = 0.72,
		})
	end

	-- Quietly close again after 14s (also when somebody got in: otherwise the door stays open for good)
	task.delay(14, function()
		if locker.Parent then
			for _, entry in ipairs(origCFrames) do
				if entry.part.Parent then
					TweenService:Create(entry.part, TweenInfo.new(0.8, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut), {
						CFrame = entry.cf,
					}):Play()
				end
			end
			task.wait(1) -- let the close tween finish, or the next crack would start from a half-open door
		end
		openedLockers[locker] = nil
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
	local allowedAt = nextBigScareAllowed[player] or 0
	if not bypassCooldown and now < allowedAt then
		return false
	end

	local minCd = Config.JumpscareCooldownMin or Config.JumpscareCooldown
	local maxCd = Config.JumpscareCooldownMax or (minCd + 30)
	nextBigScareAllowed[player] = now + minCd + math.random() * math.max(1, maxCd - minCd)

	JumpscareRemote:FireClient(player, {
		id = scareId,
		duration = duration or 1.8,
		text = text,
		intensity = intensity or 0.95,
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
	table.clear(passedLockers)
	table.clear(openedLockers)
	mapRef = nil
end

function JumpscareService.UnregisterPlayer(player: Player)
	nextBigScareAllowed[player] = nil
	nextAmbientScareAt[player] = nil
	playerScareBag[player] = nil
	passedLockers[player] = nil
	triggeredZonesPerPlayer[player] = nil
end

-- Studio-only test trigger for verifying every Jumpscare v2 sequence
function JumpscareService.ForceScareForTest(player: Player, scareId: string): boolean
	if not RunService:IsStudio() then return false end
	if player.Parent ~= Players then return false end
	local char = player.Character
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
	local pPos = if (hrp and hrp:IsA("BasePart")) then hrp.Position else Vector3.new(0, -296, 20)
	local pLook = if (hrp and hrp:IsA("BasePart")) then hrp.CFrame.LookVector else Vector3.new(0, 0, 1)

	if scareId == "ArchiveGlass" then
		sequentialLightBlackout(pPos, 48, true, 2.0, false)
		return JumpscareService.Trigger(player, "ArchiveGlass", "SIGNAL BEHIND ARCHIVE GLASS", 2.6, 1.0, true, pPos + pLook * 12, pPos)
	elseif scareId == "LockerPeek" then
		return JumpscareService.Trigger(player, "LockerPeek", "IT IS RIGHT OUTSIDE", 3.8, 0.9, true, pPos + pLook * 3, pPos)
	elseif scareId == "CoreHallLightsOut" then
		sequentialLightBlackout(pPos, 52, true, 3.0, true)
		return JumpscareService.Trigger(player, "CoreHallLightsOut", "POWER FAILURE // CORRIDOR", 3.2, 0.95, true, pPos + pLook * 20, pPos)
	elseif scareId == "Mimic" then
		return JumpscareService.Trigger(player, "Mimic", "IT WAS NEVER THEM", 2.2, 1.0, true, pPos + pLook * 6, pPos)
	elseif scareId == "EchoCapture" then
		return JumpscareService.Trigger(player, "EchoCapture", "CAPTURED BY THE ECHO", 2.0, 1.0, true, pPos + pLook * 5, pPos)
	elseif scareId == "CorridorBlackoutBreath" then
		sequentialLightBlackout(pPos, 55, true, 2.8, true)
		return JumpscareService.Trigger(player, "CorridorBlackoutBreath", "SOMETHING IS RIGHT BEHIND YOU", 3.2, 0.95, true, pPos - pLook * 2.5, pPos)
	elseif scareId == "HallwaySilhouette" then
		local spot = if (hrp and hrp:IsA("BasePart") and char) then (computeHallwaySpotAhead(hrp, char) or (pPos + pLook * 24)) else (pPos + pLook * 24)
		return JumpscareService.Trigger(player, "HallwaySilhouette", "DO NOT SHINE YOUR LIGHT", 9.0, 0.85, true, spot, pPos)
	elseif scareId == "HudGlitchEcho" then
		return JumpscareService.Trigger(player, "HudGlitchEcho", "WARNING: 1 OPERATOR BEHIND YOU (2m)", 3.4, 0.85, true, pPos - pLook * 5, pPos)
	elseif scareId == "OpenLockerCreak" then
		local inter = mapRef and mapRef:FindFirstChild("Interactive")
		local hs = inter and inter:FindFirstChild("HideSpots")
		if hs then
			local nearest: Model? = nil
			local bestD = math.huge
			for _, l in ipairs(hs:GetChildren()) do
				if l:IsA("Model") and l.PrimaryPart then
					local d = (l.PrimaryPart.Position - pPos).Magnitude
					if d < bestD then
						bestD = d
						nearest = l
					end
				end
			end
			if nearest then
				crackOpenLockerDoor(nearest)
				return true
			end
		end
		return false
	end
	return JumpscareService.Trigger(player, scareId, "SIGNAL ANOMALY", 1.8, 0.9, true, pPos + pLook * 10, pPos)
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
				if player:GetAttribute("Alive") ~= true or player:GetAttribute("Hidden") == true
					or player:GetAttribute("InCutscene") == true or player:GetAttribute("Extracted") == true
				then
					continue
				end
				local char = player.Character
				local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
				if not (hrp and hrp:IsA("BasePart")) then continue end

				-- Track passed lockers for subtle OpenLockerCreak scare
				local now = os.clock()
				local inter = mapRef and mapRef:FindFirstChild("Interactive")
				local hideSpots = inter and inter:FindFirstChild("HideSpots")
				if hideSpots then
					local seenSet = passedLockers[player]
					if not seenSet then
						seenSet = {}
						passedLockers[player] = seenSet
					end
					for _, locker in ipairs(hideSpots:GetChildren()) do
						if locker:IsA("Model") and locker.PrimaryPart and locker:GetAttribute("Occupied") ~= true then
							local d = (locker.PrimaryPart.Position - hrp.Position).Magnitude
							if d <= 10.5 then
								seenSet[locker] = true
							elseif seenSet[locker] and d >= 14 and d <= 28 and not openedLockers[locker] then
								local toLocker = (locker.PrimaryPart.Position - hrp.Position).Unit
								-- Only crack open when player is facing away (behind them!)
								if hrp.CFrame.LookVector:Dot(toLocker) < -0.25 and now >= (nextAmbientScareAt[player] or 0) then
									nextAmbientScareAt[player] = now + math.random(35, 55)
									seenSet[locker] = nil
									crackOpenLockerDoor(locker)
									break
								end
							end
						end
					end
				end

				-- Dynamic randomized earned scares (strictly respects 60-90s per-player cooldown)
				local allowedAt = nextBigScareAllowed[player] or (now + 24)
				if nextBigScareAllowed[player] == nil then
					nextBigScareAllowed[player] = allowedAt
				end
				if now >= allowedAt and math.random() < 0.045 then
					local pick = drawNextDynamicScare(player)
					if pick == "CorridorBlackoutBreath" then
						local fired = JumpscareService.Trigger(
							player,
							"CorridorBlackoutBreath",
							"SOMETHING IS RIGHT BEHIND YOU",
							3.2,
							0.95,
							false,
							hrp.Position - hrp.CFrame.LookVector * 2.5,
							hrp.Position
						)
						if fired then
							sequentialLightBlackout(hrp.Position, 54, true, 2.8, true)
						end
					elseif pick == "HallwaySilhouette" then
						local spot = computeHallwaySpotAhead(hrp, char)
						if spot then
							JumpscareService.Trigger(player, "HallwaySilhouette", "SIGNAL AT CORRIDOR END", 9.0, 0.85, false, spot, hrp.Position)
						end
					elseif pick == "HudGlitchEcho" then
						JumpscareService.Trigger(player, "HudGlitchEcho", "WARNING: 1 OPERATOR BEHIND YOU (2m)", 3.4, 0.85, false, hrp.Position - hrp.CFrame.LookVector * 6, hrp.Position)
					end
				end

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
