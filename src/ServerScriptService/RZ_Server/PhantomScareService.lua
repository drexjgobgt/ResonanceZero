--!strict
-- ServerScriptService.RZ_Server.PhantomScareService
-- Server-authoritative cosmetic Phantom Scare haunting system:
-- Validates sender context (Spectator -> living teammate in match, OR Lobby -> Lobby player),
-- victim opt-out ("AllowPlayerScares"), 90s per-victim cooldown, max 3 per victim per round,
-- atomic token spend, and fires cosmetic Jumpscare (zero noise, zero Echo aggro, zero stamina/flashlight impact).

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local PhantomScareRequestRemote = Remotes:WaitForChild("PhantomScareRequest") :: RemoteEvent
local PhantomScareFeedbackRemote = Remotes:WaitForChild("PhantomScareFeedback") :: RemoteEvent

local DataService = require(script.Parent:WaitForChild("DataService"))
local JumpscareService = require(script.Parent:WaitForChild("JumpscareService"))

local PhantomScareService = {}

local lastSenderAt: { [Player]: number } = {}
local victimLastScaredAt: { [Player]: number } = {}
local victimRoundCount: { [Player]: number } = {}

local function sendFeedback(player: Player, ok: boolean, message: string)
	if player.Parent ~= Players then return end
	PhantomScareFeedbackRemote:FireClient(player, {
		ok = ok,
		message = message,
	})
end

local function isSpectatorInMatch(player: Player): boolean
	if player:GetAttribute("Spectating") == true or player:GetAttribute("Extracted") == true then
		return true
	end
	return player:GetAttribute("InMatch") == true and player:GetAttribute("Alive") ~= true
end

local function isInLobby(player: Player): boolean
	return player:GetAttribute("InMenu") ~= true and player:GetAttribute("InMatch") ~= true
end

function PhantomScareService.ResetRoundCounts()
	table.clear(victimRoundCount)
end

-- Core server validation + execution (exposed so Studio unit tests can verify every protection gate cleanly)
function PhantomScareService.TrySendScare(sender: Player, targetUserId: unknown): (boolean, string)
	local now = os.clock()
	if (now - (lastSenderAt[sender] or 0)) < Config.PhantomScareSenderCooldown then
		return false, "Wait a moment before sending another haunt."
	end

	if typeof(targetUserId) ~= "number" or targetUserId ~= targetUserId or math.abs(targetUserId) == math.huge then
		return false, "Invalid target."
	end
	local uid = math.floor(targetUserId)
	if uid <= 0 or uid == sender.UserId then
		return false, "Choose another player to haunt."
	end

	local victim = Players:GetPlayerByUserId(uid)
	if not victim or victim.Parent ~= Players then
		return false, "Target player is no longer in this server."
	end

	if victim:GetAttribute("InMenu") == true then
		return false, "Target is currently in the main menu."
	end

	local matchState = tostring(Shared:GetAttribute("MatchState") or "Lobby")
	local inActiveMatch = (matchState == "Act1" or matchState == "Act2" or matchState == "Act3")

	if inActiveMatch then
		if not isSpectatorInMatch(sender) then
			return false, "Only spectators or extracted players can haunt during a match."
		end
		if victim:GetAttribute("InMatch") ~= true or victim:GetAttribute("Alive") ~= true then
			return false, "Target must be a living teammate inside Sector 0."
		end
	elseif matchState == "Lobby" or matchState == "Countdown" then
		if not isInLobby(sender) then
			return false, "Enter the Lobby to send a Phantom Scare."
		end
		if not isInLobby(victim) then
			return false, "Target must be in the Lobby."
		end
	else
		return false, "Phantom Scares cannot be sent during transitions."
	end

	-- Mandatory victim protection 1: Opt-out toggle
	if not DataService.AllowsPlayerScares(victim) then
		return false, victim.DisplayName .. " has disabled scares from players."
	end

	-- Mandatory victim protection 2: 90s per-victim cooldown
	local lastScared = victimLastScaredAt[victim]
	if lastScared and (now - lastScared) < Config.PhantomScareVictimCooldown then
		local remain = math.ceil(Config.PhantomScareVictimCooldown - (now - lastScared))
		return false, string.format("%s is protected by cooldown (%ds left).", victim.DisplayName, remain)
	end

	-- Mandatory victim protection 3: Max 3 player scares per round
	if inActiveMatch then
		local cnt = victimRoundCount[victim] or 0
		if cnt >= Config.PhantomScareMaxPerRound then
			return false, string.format("%s already received %d player scares this round.", victim.DisplayName, Config.PhantomScareMaxPerRound)
		end
	end

	-- Atomic check + spend (no yield between check and write)
	if not DataService.SpendPhantomToken(sender) then
		return false, "No Phantom Scare tokens left. Visit the Store to get more."
	end

	lastSenderAt[sender] = now
	victimLastScaredAt[victim] = now
	if inActiveMatch then
		victimRoundCount[victim] = (victimRoundCount[victim] or 0) + 1
	end

	-- Purely cosmetic: no NoiseService burst, no EntityService aggro, no stamina/flashlight changes
	JumpscareService.TriggerPhantom(victim, sender.DisplayName)
	return true, "Phantom Scare sent to " .. victim.DisplayName .. "."
end

function PhantomScareService.UnregisterPlayer(player: Player)
	lastSenderAt[player] = nil
	victimLastScaredAt[player] = nil
	victimRoundCount[player] = nil
end

function PhantomScareService.Init()
	PhantomScareRequestRemote.OnServerEvent:Connect(function(sender: Player, targetUserId: unknown)
		local now = os.clock()
		if (now - (lastSenderAt[sender] or 0)) < Config.RemoteRateLimits.PhantomScare then
			return
		end
		local ok, msg = PhantomScareService.TrySendScare(sender, targetUserId)
		sendFeedback(sender, ok, msg)
	end)
end

return PhantomScareService
