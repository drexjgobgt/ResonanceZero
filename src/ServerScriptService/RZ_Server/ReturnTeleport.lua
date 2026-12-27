--!strict
-- ServerScriptService.RZ_Server.ReturnTeleport
-- Sends players from a match server back to a public lobby server and never leaves one behind:
-- every failed or stalled teleport is retried with a growing delay, and when all of them fail the player
-- is disconnected with a clear message instead of standing in a finished match server.

local Players = game:GetService("Players")
local TeleportService = game:GetService("TeleportService")

export type Deps = {
	teleport: (players: { Player }) -> (), -- may yield, may throw
	isPresent: (player: Player) -> boolean,
	notify: (player: Player, text: string) -> (),
	giveUp: (player: Player) -> (),
	timeScale: number, -- 1 in the live game; tests shrink every wait with it
}

type Pending = {
	step: number, -- one per attempt, so a late failure of an old attempt is ignored
	failures: number,
	waiting: boolean, -- between a failure and the next attempt
}

local RETRY_DELAYS = { 1.5, 3, 6, 10, 15 }
local FLOOD_DELAY = 15
local STALL_SEC = 25 -- a started teleport that neither moved the player nor reported a failure

local NOTICE_RETRY = "[DISPATCH] Lobby link failed. Trying again, stay connected."
local KICK_MESSAGE = "We could not reach a lobby server. Join the game again to keep playing."

local ReturnTeleport = {}

function ReturnTeleport.New(deps: Deps)
	local pendingByPlayer: { [Player]: Pending } = {}
	local self = {}
	local attempt: ({ Player }) -> ()

	local function onFailed(player: Player, pending: Pending, step: number, minDelay: number)
		if pendingByPlayer[player] ~= pending or pending.step ~= step then return end
		pending.step += 1 -- this attempt is settled: its stall timer or a second report must not count again
		if not deps.isPresent(player) then
			pendingByPlayer[player] = nil
			return
		end

		pending.failures += 1
		pending.waiting = true
		local delaySec = RETRY_DELAYS[pending.failures]
		if not delaySec then
			pendingByPlayer[player] = nil
			deps.giveUp(player)
			return
		end

		deps.notify(player, NOTICE_RETRY)
		local waitingStep = pending.step
		task.delay(math.max(delaySec, minDelay) * deps.timeScale, function()
			if pendingByPlayer[player] ~= pending or pending.step ~= waitingStep then return end
			if not deps.isPresent(player) then
				pendingByPlayer[player] = nil
				return
			end
			attempt({ player })
		end)
	end

	attempt = function(group: { Player })
		local steps: { [Player]: number } = {}
		local pendings: { [Player]: Pending } = {}
		for _, player in ipairs(group) do
			local pending = pendingByPlayer[player]
			if pending then
				pending.step += 1
				pending.waiting = false
				steps[player] = pending.step
				pendings[player] = pending
			end
		end

		local ok, err = pcall(deps.teleport, group)
		if not ok then
			warn("[ReturnTeleport] Teleport to lobby failed: " .. tostring(err))
		end
		for player, pending in pairs(pendings) do
			if not ok then
				onFailed(player, pending, steps[player], 0)
			else
				task.delay(STALL_SEC * deps.timeScale, onFailed, player, pending, steps[player], 0)
			end
		end
	end

	function self.Send(players: { Player })
		local group: { Player } = {}
		for _, player in ipairs(players) do
			if deps.isPresent(player) and not pendingByPlayer[player] then
				pendingByPlayer[player] = { step = 0, failures = 0, waiting = false }
				table.insert(group, player)
			end
		end
		if #group > 0 then
			task.spawn(attempt, group)
		end
	end

	function self.OnInitFailed(player: Player, result: Enum.TeleportResult, message: string)
		local pending = pendingByPlayer[player]
		if not pending or pending.waiting then return end
		warn(string.format("[ReturnTeleport] %s could not leave for the lobby (%s): %s", player.Name, result.Name, message))
		onFailed(player, pending, pending.step, if result == Enum.TeleportResult.Flooded then FLOOD_DELAY else 0)
	end

	function self.Forget(player: Player)
		pendingByPlayer[player] = nil
	end

	function self.IsPending(player: Player): boolean
		return pendingByPlayer[player] ~= nil
	end

	return self
end

-- The one the live game uses
function ReturnTeleport.NewForLobby()
	return ReturnTeleport.New({
		teleport = function(players: { Player })
			-- No access code / no ReservedServerId -> public lobby server of this place
			TeleportService:TeleportAsync(game.PlaceId, players)
		end,
		isPresent = function(player: Player): boolean
			return player.Parent == Players
		end,
		notify = function(player: Player, text: string)
			-- Read by ClientBootstrap; the count makes a repeated notice a new value
			local count = (tonumber(player:GetAttribute("RZ_ReturnNoticeCount")) or 0) + 1
			player:SetAttribute("RZ_ReturnNotice", text)
			player:SetAttribute("RZ_ReturnNoticeCount", count)
		end,
		giveUp = function(player: Player)
			warn("[ReturnTeleport] Every attempt failed for " .. player.Name .. "; disconnecting so they can rejoin.")
			player:Kick(KICK_MESSAGE)
		end,
		timeScale = 1,
	})
end

return ReturnTeleport
