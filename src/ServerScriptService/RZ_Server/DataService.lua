--!strict
-- ServerScriptService.RZ_Server.DataService
-- Session-locked, UpdateAsync-only DataStore persistence for Resonance Zero (Sprint 3)
-- Schema v2: { Schema, Lease, unlockedTapes, settings, bestTime, runs, phantomTokens, equipped, receipts, receiptOrder, purchaseLog }
-- Follows roblox-datastore-safety & roblox-monetization-compliance:
-- zero SetAsync, non-yielding transforms, fenced saves, atomic receipt + grant in same document,
-- Studio test store isolation, BindToClose deadline, deterministic v1 -> v2 migration.

local DataStoreService = game:GetService("DataStoreService")
local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local PlayerDataSyncRemote = Remotes:WaitForChild("PlayerDataSync") :: RemoteEvent

local DataService = {}

local CURRENT_SCHEMA = 2
local STORE_NAME = if RunService:IsStudio() then "RZ_PlayerData_v1_STUDIO" else "RZ_PlayerData_v1"
local LEASE_DURATION = 90
local AUTOSAVE_INTERVAL = 30 -- clamped <= lease / 3
local MAX_RETRIES = 4
local MAX_TAPES = 32
local MAX_RECEIPTS = 200
local MAX_PURCHASE_LOG = 400

type LeaseInfo = {
	Token: string,
	JobId: string,
	ExpiresAt: number,
}

export type PurchaseLogEntry = {
	purchaseId: string,
	key: string,
	robux: number,
	grant: string,
	at: number,
}

export type ProfileData = {
	Schema: number,
	Lease: LeaseInfo?,
	unlockedTapes: { string },
	settings: {
		Sensitivity: number,
		MasterVolume: number,
		SfxVolume: number,
		AmbienceVolume: number,
		GraphicsLow: boolean,
		ReduceFlashing: boolean,
		AllowPlayerScares: boolean,
		HideAvatarHeadgear: boolean,
	},
	bestTime: number?,
	runs: number,
	phantomTokens: number,
	reviveCredits: number,
	equipped: {
		flashlight: string,
		headgear: string,
	},
	receipts: { [string]: number },
	receiptOrder: { string },
	purchaseLog: { PurchaseLogEntry },
}

type SessionEntry = {
	status: "ready" | "locked" | "failed" | "newer",
	writable: boolean,
	token: string,
	dirty: boolean,
	saving: boolean,
	data: ProfileData,
	lastSaveAt: number,
	staggerOffset: number,
	mockSaveFn: ((ProfileData) -> boolean)?,
	releasing: boolean?, -- the final save is already owned by releaseSession
}

local sessions: { [Player]: SessionEntry } = {}
local validLogIds: { [string]: boolean } = {}
for _, entry in ipairs(Config.AudioLogs) do
	validLogIds[entry.id] = true
end

local validFlashlights: { [string]: boolean } = {}
for _, item in ipairs(Config.Cosmetics.Flashlights) do
	validFlashlights[item.id] = true
end

local validHeadgear: { [string]: boolean } = {}
for _, item in ipairs(Config.Cosmetics.Headgear) do
	validHeadgear[item.id] = true
end

local store: DataStore? = nil
local apiWarningLogged = false
local shuttingDown = false
local activeLeaveSaves = 0
local RELEASE_WAIT_SEC = 15 -- must leave room for the save itself inside the 25 s shutdown cap
local profileLoadedCallbacks: { (Player) -> () } = {}

function DataService.OnProfileLoaded(cb: (Player) -> ())
	table.insert(profileLoadedCallbacks, cb)
end

local function getStore(): DataStore?
	if store then return store end
	local ok, result = pcall(function()
		return DataStoreService:GetDataStore(STORE_NAME)
	end)
	if ok and result then
		store = result
		return store
	end
	if not apiWarningLogged then
		apiWarningLogged = true
		warn("[DataService] DataStore unavailable (Studio API access may be disabled). Running with in-memory defaults; saves disabled. Error:", tostring(result))
	end
	return nil
end

local function isPermanentApiError(errMsg: string): boolean
	local lower = string.lower(errMsg)
	return string.find(lower, "502", 1, true) ~= nil
		or string.find(lower, "403", 1, true) ~= nil
		or string.find(lower, "api services", 1, true) ~= nil
		or string.find(lower, "not enabled", 1, true) ~= nil
		or string.find(lower, "studio access", 1, true) ~= nil
		or string.find(lower, "forbidden", 1, true) ~= nil
end

local function isFiniteNumber(v: unknown): boolean
	return typeof(v) == "number" and v == v and math.abs(v :: number) < math.huge
end

local function createFreshProfile(): ProfileData
	return {
		Schema = CURRENT_SCHEMA,
		Lease = nil,
		unlockedTapes = {},
		settings = Config.GetDefaultSettings(),
		bestTime = nil,
		runs = 0,
		phantomTokens = 0,
		reviveCredits = 0,
		equipped = Config.GetDefaultEquipped(),
		receipts = {},
		receiptOrder = {},
		purchaseLog = {},
	}
end

local function sanitizeSettings(raw: unknown, fallback: any)
	local out = Config.GetDefaultSettings()
	if typeof(fallback) == "table" then
		out.Sensitivity = fallback.Sensitivity
		out.MasterVolume = fallback.MasterVolume
		out.SfxVolume = fallback.SfxVolume
		out.AmbienceVolume = fallback.AmbienceVolume
		out.GraphicsLow = fallback.GraphicsLow
		out.ReduceFlashing = fallback.ReduceFlashing
		if typeof(fallback.AllowPlayerScares) == "boolean" then
			out.AllowPlayerScares = fallback.AllowPlayerScares
		end
		if typeof(fallback.HideAvatarHeadgear) == "boolean" then
			out.HideAvatarHeadgear = fallback.HideAvatarHeadgear
		end
	end
	if typeof(raw) ~= "table" then
		return out
	end
	local t = raw :: { [string]: unknown }
	if isFiniteNumber(t.Sensitivity) then
		out.Sensitivity = math.clamp(math.floor((t.Sensitivity :: number) * 10 + 0.5) / 10, 0.4, 2.4)
	end
	if isFiniteNumber(t.MasterVolume) then
		out.MasterVolume = math.clamp(math.floor((t.MasterVolume :: number) * 100 + 0.5) / 100, 0, 1)
	end
	if isFiniteNumber(t.SfxVolume) then
		out.SfxVolume = math.clamp(math.floor((t.SfxVolume :: number) * 100 + 0.5) / 100, 0, 1)
	end
	if isFiniteNumber(t.AmbienceVolume) then
		out.AmbienceVolume = math.clamp(math.floor((t.AmbienceVolume :: number) * 100 + 0.5) / 100, 0, 1)
	end
	if typeof(t.GraphicsLow) == "boolean" then
		out.GraphicsLow = t.GraphicsLow :: boolean
	end
	if typeof(t.ReduceFlashing) == "boolean" then
		out.ReduceFlashing = t.ReduceFlashing :: boolean
	end
	if typeof(t.AllowPlayerScares) == "boolean" then
		out.AllowPlayerScares = t.AllowPlayerScares :: boolean
	end
	if typeof(t.HideAvatarHeadgear) == "boolean" then
		out.HideAvatarHeadgear = t.HideAvatarHeadgear :: boolean
	end
	return out
end

-- Deterministic, non-yielding migration + reconciliation (v1 -> v2)
local function reconcileProfile(raw: unknown): ProfileData
	local fresh = createFreshProfile()
	if typeof(raw) ~= "table" then
		return fresh
	end
	local t = raw :: { [string]: any }
	fresh.Schema = CURRENT_SCHEMA

	if typeof(t.unlockedTapes) == "table" then
		local seen: { [string]: boolean } = {}
		for _, id in ipairs(t.unlockedTapes) do
			if typeof(id) == "string" and validLogIds[id] and not seen[id] and #fresh.unlockedTapes < MAX_TAPES then
				seen[id] = true
				table.insert(fresh.unlockedTapes, id)
			end
		end
	end

	fresh.settings = sanitizeSettings(t.settings, nil)

	if isFiniteNumber(t.bestTime) and (t.bestTime :: number) > 0 then
		fresh.bestTime = math.floor((t.bestTime :: number) + 0.5)
	end
	if isFiniteNumber(t.runs) and (t.runs :: number) >= 0 then
		fresh.runs = math.floor(t.runs :: number)
	end
	if isFiniteNumber(t.phantomTokens) and (t.phantomTokens :: number) >= 0 then
		fresh.phantomTokens = math.min(9999, math.floor(t.phantomTokens :: number))
	end
	if isFiniteNumber(t.reviveCredits) and (t.reviveCredits :: number) >= 0 then
		fresh.reviveCredits = math.min(99, math.floor(t.reviveCredits :: number))
	end

	if typeof(t.equipped) == "table" then
		if typeof(t.equipped.flashlight) == "string" and validFlashlights[t.equipped.flashlight] then
			fresh.equipped.flashlight = t.equipped.flashlight
		end
		if typeof(t.equipped.headgear) == "string" and validHeadgear[t.equipped.headgear] then
			fresh.equipped.headgear = t.equipped.headgear
		end
	end

	if typeof(t.receipts) == "table" then
		for pid, ts in pairs(t.receipts) do
			if typeof(pid) == "string" and isFiniteNumber(ts) then
				fresh.receipts[pid] = math.floor(ts :: number)
			end
		end
	end
	if typeof(t.receiptOrder) == "table" then
		for _, pid in ipairs(t.receiptOrder) do
			if typeof(pid) == "string" and fresh.receipts[pid] ~= nil and #fresh.receiptOrder < MAX_RECEIPTS then
				table.insert(fresh.receiptOrder, pid)
			end
		end
	else
		for pid in pairs(fresh.receipts) do
			if #fresh.receiptOrder < MAX_RECEIPTS then
				table.insert(fresh.receiptOrder, pid)
			end
		end
	end

	if typeof(t.purchaseLog) == "table" then
		for _, item in ipairs(t.purchaseLog) do
			if typeof(item) == "table" and typeof(item.purchaseId) == "string" and typeof(item.key) == "string" and #fresh.purchaseLog < MAX_PURCHASE_LOG then
				table.insert(fresh.purchaseLog, {
					purchaseId = item.purchaseId,
					key = item.key,
					robux = if isFiniteNumber(item.robux) then math.floor(item.robux :: number) else 0,
					grant = tostring(item.grant or ""),
					at = if isFiniteNumber(item.at) then math.floor(item.at :: number) else 0,
				})
			end
		end
	end

	return fresh
end

local function clonePlainForSave(data: ProfileData, lease: LeaseInfo?): { [string]: any }
	local tapesCopy = {}
	for _, id in ipairs(data.unlockedTapes) do
		table.insert(tapesCopy, id)
	end
	local receiptsCopy: { [string]: number } = {}
	for pid, ts in pairs(data.receipts) do
		receiptsCopy[pid] = ts
	end
	local orderCopy = {}
	for _, pid in ipairs(data.receiptOrder) do
		table.insert(orderCopy, pid)
	end
	local logCopy = {}
	for _, entry in ipairs(data.purchaseLog) do
		table.insert(logCopy, {
			purchaseId = entry.purchaseId,
			key = entry.key,
			robux = entry.robux,
			grant = entry.grant,
			at = entry.at,
		})
	end

	return {
		Schema = CURRENT_SCHEMA,
		Lease = lease,
		unlockedTapes = tapesCopy,
		settings = {
			Sensitivity = data.settings.Sensitivity,
			MasterVolume = data.settings.MasterVolume,
			SfxVolume = data.settings.SfxVolume,
			AmbienceVolume = data.settings.AmbienceVolume,
			GraphicsLow = data.settings.GraphicsLow,
			ReduceFlashing = data.settings.ReduceFlashing,
			AllowPlayerScares = data.settings.AllowPlayerScares,
			HideAvatarHeadgear = data.settings.HideAvatarHeadgear,
		},
		bestTime = data.bestTime,
		runs = data.runs,
		phantomTokens = data.phantomTokens,
		reviveCredits = data.reviveCredits,
		equipped = {
			flashlight = data.equipped.flashlight,
			headgear = data.equipped.headgear,
		},
		receipts = receiptsCopy,
		receiptOrder = orderCopy,
		purchaseLog = logCopy,
	}
end

local function profileKey(userId: number): string
	return "p_" .. tostring(userId)
end

local function applyPlayerAttributes(player: Player, data: ProfileData)
	for _, logId in ipairs(data.unlockedTapes) do
		player:SetAttribute("Unlocked_" .. logId, true)
	end
	player:SetAttribute("PhantomTokens", data.phantomTokens)
	player:SetAttribute("ReviveCredits", data.reviveCredits or 0)
	player:SetAttribute("Equipped_Flashlight", data.equipped.flashlight)
	player:SetAttribute("Equipped_Headgear", data.equipped.headgear)
	player:SetAttribute("AllowPlayerScares", data.settings.AllowPlayerScares)
	player:SetAttribute("HideAvatarHeadgear", data.settings.HideAvatarHeadgear)
end

local function syncClient(player: Player, entry: SessionEntry)
	if player.Parent ~= Players then return end
	applyPlayerAttributes(player, entry.data)
	local tapesCopy = {}
	for _, id in ipairs(entry.data.unlockedTapes) do
		table.insert(tapesCopy, id)
	end
	PlayerDataSyncRemote:FireClient(player, {
		status = entry.status,
		settings = {
			Sensitivity = entry.data.settings.Sensitivity,
			MasterVolume = entry.data.settings.MasterVolume,
			SfxVolume = entry.data.settings.SfxVolume,
			AmbienceVolume = entry.data.settings.AmbienceVolume,
			GraphicsLow = entry.data.settings.GraphicsLow,
			ReduceFlashing = entry.data.settings.ReduceFlashing,
			AllowPlayerScares = entry.data.settings.AllowPlayerScares,
			HideAvatarHeadgear = entry.data.settings.HideAvatarHeadgear,
		},
		unlockedTapes = tapesCopy,
		bestTime = entry.data.bestTime,
		runs = entry.data.runs,
		phantomTokens = entry.data.phantomTokens,
		equipped = {
			flashlight = entry.data.equipped.flashlight,
			headgear = entry.data.equipped.headgear,
		},
	})
end

local function updateAsyncWithRetry(
	ds: DataStore,
	key: string,
	transform: (any, DataStoreKeyInfo?) -> (any, { number }?, { [string]: any }?),
	maxAttempts: number
): (boolean, any)
	local lastErr: any = nil
	for attempt = 1, maxAttempts do
		local ok, res = pcall(function()
			return ds:UpdateAsync(key, transform)
		end)
		if ok then
			return true, res
		end
		lastErr = res
		local errStr = tostring(res)
		if isPermanentApiError(errStr) then
			return false, res
		end
		if attempt < maxAttempts then
			local backoff = (0.45 * (2 ^ (attempt - 1))) + (math.random() * 0.25)
			task.wait(backoff)
		end
	end
	return false, lastErr
end

function DataService.LoadPlayer(player: Player)
	local userId = player.UserId
	local key = profileKey(userId)
	local sessionToken = HttpService:GenerateGUID(false)
	local jobId = if game.JobId ~= "" then game.JobId else "STUDIO"

	-- Immediately notify client loading state with clean defaults
	PlayerDataSyncRemote:FireClient(player, {
		status = "loading",
		settings = Config.GetDefaultSettings(),
		unlockedTapes = {},
		bestTime = nil,
		runs = 0,
		phantomTokens = 0,
		equipped = Config.GetDefaultEquipped(),
	})

	local ds = getStore()
	if not ds then
		local fallbackEntry: SessionEntry = {
			status = "failed",
			writable = false,
			token = sessionToken,
			dirty = false,
			saving = false,
			data = createFreshProfile(),
			lastSaveAt = os.clock(),
			staggerOffset = math.random() * 10,
		}
		if player.Parent == Players then
			sessions[player] = fallbackEntry
			syncClient(player, fallbackEntry)
			for _, cb in ipairs(profileLoadedCallbacks) do
				task.spawn(cb, player)
			end
		end
		return
	end

	local outcome: "ready" | "locked" | "failed" | "newer" = "failed"
	local loadedData: ProfileData = createFreshProfile()

	-- Retry when locked so players teleporting between Lobby <-> Match servers wait cleanly
	-- for the source server's PlayerRemoving save to release the session lease.
	local maxLeaseAttempts = 8 -- about 24 s of waiting: longer than RELEASE_WAIT_SEC in the old session
	for leaseAttempt = 1, maxLeaseAttempts do
		outcome = "failed"
		local ok, err = updateAsyncWithRetry(ds, key, function(oldData: any, keyInfo: DataStoreKeyInfo?)
			local nowUnix = os.time()
			local userIds = if keyInfo then keyInfo:GetUserIds() else { userId }
			local meta = if keyInfo then keyInfo:GetMetadata() else {}
			if not table.find(userIds, userId) and userId > 0 then
				table.insert(userIds, userId)
			end

			if oldData ~= nil and typeof(oldData) == "table" then
				local schema = tonumber(oldData.Schema) or 1
				if schema > CURRENT_SCHEMA then
					outcome = "newer"
					return nil -- cancel write; never overwrite newer schema
				end

				local existingLease = oldData.Lease
				if typeof(existingLease) == "table" then
					local exp = tonumber(existingLease.ExpiresAt) or 0
					local ownerTok = tostring(existingLease.Token or "")
					if ownerTok ~= "" and ownerTok ~= sessionToken and exp > nowUnix then
						outcome = "locked"
						return nil -- another live session holds the lease
					end
				end
			end

			local reconciled = reconcileProfile(oldData)
			loadedData = reconciled
			outcome = "ready"

			local newLease: LeaseInfo = {
				Token = sessionToken,
				JobId = jobId,
				ExpiresAt = nowUnix + LEASE_DURATION,
			}
			return clonePlainForSave(reconciled, newLease), userIds, meta
		end, MAX_RETRIES)

		if not ok then
			outcome = "failed"
			if not apiWarningLogged then
				apiWarningLogged = true
				warn("[DataService] Load failed for", player.Name, "(degrading gracefully, saves disabled):", tostring(err))
			end
			break
		end

		if outcome == "locked" and leaseAttempt < maxLeaseAttempts and player.Parent == Players then
			task.wait(1.2 + (leaseAttempt * 0.5))
		else
			break
		end
	end

	if player.Parent ~= Players then
		if outcome == "ready" then
			task.spawn(function()
				updateAsyncWithRetry(ds, key, function(oldData: any, keyInfo: DataStoreKeyInfo?)
					if typeof(oldData) ~= "table" then return nil end
					if typeof(oldData.Lease) == "table" and oldData.Lease.Token == sessionToken then
						oldData.Lease = nil
						local uIds = if keyInfo then keyInfo:GetUserIds() else { userId }
						local m = if keyInfo then keyInfo:GetMetadata() else {}
						return oldData, uIds, m
					end
					return nil
				end, 2)
			end)
		end
		return
	end

	local entry: SessionEntry = {
		status = outcome,
		writable = (outcome == "ready"),
		token = sessionToken,
		dirty = false,
		saving = false,
		data = loadedData,
		lastSaveAt = os.clock(),
		staggerOffset = math.random() * 12,
	}
	sessions[player] = entry
	syncClient(player, entry)
	for _, cb in ipairs(profileLoadedCallbacks) do
		task.spawn(cb, player)
	end
end

-- Whether a session may overwrite the stored document. Loading writes the session's token into the lease, so
-- a document without that token was released, expired and taken over, or deleted since: this session's data is older.
local function ownsStoredLease(oldData: any, token: string): boolean
	if typeof(oldData) ~= "table" or typeof(oldData.Lease) ~= "table" then
		return false
	end
	return token ~= "" and oldData.Lease.Token == token
end

local function saveSession(player: Player, releaseLease: boolean): boolean
	local entry = sessions[player]
	if not entry or not entry.writable then
		return false
	end
	if entry.saving then
		return false
	end

	-- Studio unit-test hook (only exists when injected by Studio test harness)
	if RunService:IsStudio() and entry.mockSaveFn then
		entry.saving = true
		local snap = clonePlainForSave(entry.data, nil)
		local mockOk = entry.mockSaveFn(snap :: any)
		entry.saving = false
		if mockOk then
			entry.dirty = false
			entry.lastSaveAt = os.clock()
		end
		return mockOk
	end

	local ds = getStore()
	if not ds then
		return false
	end

	entry.saving = true
	local userId = player.UserId
	local key = profileKey(userId)
	local jobId = if game.JobId ~= "" then game.JobId else "STUDIO"
	local token = entry.token
	local snapshot = clonePlainForSave(entry.data, nil)
	entry.dirty = false -- anything changed while the save is in flight marks it dirty again
	local leaseLost = false
	local releaseWritten = false -- a releasing write was handed to the store in an earlier try of this same save

	local ok, err = updateAsyncWithRetry(ds, key, function(oldData: any, keyInfo: DataStoreKeyInfo?)
		local nowUnix = os.time()
		local userIds = if keyInfo then keyInfo:GetUserIds() else { userId }
		local meta = if keyInfo then keyInfo:GetMetadata() else {}
		if not table.find(userIds, userId) and userId > 0 then
			table.insert(userIds, userId)
		end

		leaseLost = false -- the store may run this again with newer data
		if not ownsStoredLease(oldData, token) then
			-- After a releasing write whose reply got lost, the missing token is this save's own work
			leaseLost = not releaseWritten
			return nil
		end

		releaseWritten = releaseLease
		local nextLease: LeaseInfo? = nil
		if not releaseLease then
			nextLease = {
				Token = token,
				JobId = jobId,
				ExpiresAt = nowUnix + LEASE_DURATION,
			}
		end
		snapshot.Lease = nextLease
		return snapshot, userIds, meta
	end, if releaseLease then 3 else 2)

	entry.saving = false

	if leaseLost then
		entry.writable = false
		entry.status = "locked"
		warn("[DataService] Lost session lease for", player.Name, "; fencing further writes.")
		syncClient(player, entry)
		return false
	end

	if ok then
		entry.lastSaveAt = os.clock()
		return true
	else
		entry.dirty = true
		if not apiWarningLogged then
			apiWarningLogged = true
			warn("[DataService] Save failed for", player.Name, ":", tostring(err))
		end
		return false
	end
end

-- Wait until a joining player's profile finishes loading (used by ProcessReceipt)
function DataService.WaitForProfileAsync(player: Player, timeoutSec: number): string
	local deadline = os.clock() + timeoutSec
	while os.clock() < deadline do
		if player.Parent ~= Players then
			return "left"
		end
		local entry = sessions[player]
		if entry then
			return entry.status
		end
		task.wait(0.1)
	end
	return "timeout"
end

function DataService.IsWritable(player: Player): boolean
	local entry = sessions[player]
	return entry ~= nil and entry.status == "ready" and entry.writable == true
end

-- Immediate durable save used by ProcessReceipt before returning PurchaseGranted
function DataService.SaveNowAsync(player: Player): boolean
	local entry = sessions[player]
	if not entry or not entry.writable then
		return false
	end
	local waitUntil = os.clock() + 5
	while entry.saving and os.clock() < waitUntil do
		task.wait(0.1)
	end
	if entry.saving or not entry.writable then
		return false
	end
	for attempt = 1, 3 do
		if saveSession(player, false) then
			return true
		end
		if not entry.writable then
			return false
		end
		if attempt < 3 then
			task.wait(0.6 * attempt)
		end
	end
	return false
end

-- Pure synchronous atomic grant + PurchaseId marker + PurchaseLog write in the SAME profile document
function DataService.GrantProductReceipt(
	player: Player,
	purchaseId: string,
	productKey: string,
	robuxSpent: number,
	grantSummary: string,
	grantFn: (ProfileData) -> boolean
): "already_recorded" | "granted" | "refused" | "not_ready"
	local entry = sessions[player]
	if not entry or not entry.writable then
		return "not_ready"
	end
	local data = entry.data
	if data.receipts[purchaseId] ~= nil then
		return "already_recorded"
	end
	if not grantFn(data) then
		return "refused"
	end

	local nowUnix = os.time()
	data.receipts[purchaseId] = nowUnix
	table.insert(data.receiptOrder, purchaseId)
	while #data.receiptOrder > MAX_RECEIPTS do
		local oldest = table.remove(data.receiptOrder, 1)
		if oldest then
			data.receipts[oldest] = nil
		end
	end

	table.insert(data.purchaseLog, {
		purchaseId = purchaseId,
		key = productKey,
		robux = math.max(0, math.floor(robuxSpent)),
		grant = grantSummary,
		at = nowUnix,
	})
	while #data.purchaseLog > MAX_PURCHASE_LOG do
		table.remove(data.purchaseLog, 1)
	end

	entry.dirty = true
	syncClient(player, entry)
	return "granted"
end

function DataService.GetPhantomTokens(player: Player): number
	local entry = sessions[player]
	return if entry then entry.data.phantomTokens else 0
end

-- Synchronous check-and-spend with zero yields
function DataService.SpendPhantomToken(player: Player): boolean
	local entry = sessions[player]
	if not entry then return false end
	if entry.data.phantomTokens < 1 then
		return false
	end
	entry.data.phantomTokens -= 1
	entry.dirty = true
	syncClient(player, entry)
	return true
end

function DataService.GetReviveCredits(player: Player): number
	local entry = sessions[player]
	return if entry then (entry.data.reviveCredits or 0) else 0
end

-- Synchronous check-and-spend with zero yields (consumed only when a revive is actually applied)
function DataService.SpendReviveCredit(player: Player): boolean
	local entry = sessions[player]
	if not entry or not entry.writable then return false end
	if (entry.data.reviveCredits or 0) < 1 then
		return false
	end
	entry.data.reviveCredits -= 1
	entry.dirty = true
	syncClient(player, entry)
	return true
end

function DataService.GetEquipped(player: Player): { flashlight: string, headgear: string }
	local entry = sessions[player]
	if not entry then
		return Config.GetDefaultEquipped()
	end
	return {
		flashlight = entry.data.equipped.flashlight,
		headgear = entry.data.equipped.headgear,
	}
end

function DataService.SetEquipped(player: Player, flashlightId: string?, headgearId: string?)
	local entry = sessions[player]
	if not entry then return end
	local changed = false
	if flashlightId and validFlashlights[flashlightId] and entry.data.equipped.flashlight ~= flashlightId then
		entry.data.equipped.flashlight = flashlightId
		changed = true
	end
	if headgearId and validHeadgear[headgearId] and entry.data.equipped.headgear ~= headgearId then
		entry.data.equipped.headgear = headgearId
		changed = true
	end
	if changed then
		entry.dirty = true
		syncClient(player, entry)
	end
end

function DataService.AllowsPlayerScares(player: Player): boolean
	local entry = sessions[player]
	if not entry then return true end
	return entry.data.settings.AllowPlayerScares == true
end

function DataService.GetHideAvatarHeadgear(player: Player): boolean
	local entry = sessions[player]
	if not entry then return true end
	return entry.data.settings.HideAvatarHeadgear == true
end

function DataService.UpdateSettings(player: Player, rawSettings: unknown)
	local entry = sessions[player]
	if not entry then return end
	if typeof(rawSettings) ~= "table" then return end

	local keyCount = 0
	for _ in pairs(rawSettings :: { [any]: any }) do
		keyCount += 1
		if keyCount > 16 then return end
	end

	entry.data.settings = sanitizeSettings(rawSettings, entry.data.settings)
	entry.dirty = true
	syncClient(player, entry)
end

function DataService.UnlockTape(player: Player, logId: string)
	if not validLogIds[logId] then return end
	player:SetAttribute("Unlocked_" .. logId, true)
	local entry = sessions[player]
	if not entry then return end

	if not table.find(entry.data.unlockedTapes, logId) and #entry.data.unlockedTapes < MAX_TAPES then
		table.insert(entry.data.unlockedTapes, logId)
		entry.dirty = true
		syncClient(player, entry)
	end
end

function DataService.RecordMatchEnd(player: Player, won: boolean, durationSec: number)
	local entry = sessions[player]
	if not entry then return end
	if not isFiniteNumber(durationSec) or durationSec <= 0 then return end

	entry.data.runs += 1
	local rounded = math.floor(durationSec + 0.5)
	if won and (entry.data.bestTime == nil or rounded < (entry.data.bestTime :: number)) then
		entry.data.bestTime = rounded
	end
	entry.dirty = true
	syncClient(player, entry)
end

function DataService.GetStatus(player: Player): string
	local entry = sessions[player]
	return if entry then entry.status else "loading"
end

function DataService.GetPurchaseLogCopy(player: Player): { PurchaseLogEntry }
	local entry = sessions[player]
	if not entry then return {} end
	local out: { PurchaseLogEntry } = {}
	for _, e in ipairs(entry.data.purchaseLog) do
		table.insert(out, {
			purchaseId = e.purchaseId,
			key = e.key,
			robux = e.robux,
			grant = e.grant,
			at = e.at,
		})
	end
	return out
end

-- Studio-only unit-test helper (allows verifying ProcessReceipt idempotency & save-failure behavior when Studio API is 403)
function DataService._InstallMockSessionForStudioTest(player: Player, mockSaveFn: (ProfileData) -> boolean)
	if not RunService:IsStudio() then return end
	local entry: SessionEntry = {
		status = "ready",
		writable = true,
		token = "STUDIO_MOCK_TOKEN",
		dirty = false,
		saving = false,
		data = createFreshProfile(),
		lastSaveAt = os.clock(),
		staggerOffset = 0,
		mockSaveFn = mockSaveFn,
	}
	sessions[player] = entry
	syncClient(player, entry)
end

function DataService._SetMockSaveFnForStudioTest(player: Player, mockSaveFn: ((ProfileData) -> boolean)?)
	if not RunService:IsStudio() then return end
	local entry = sessions[player]
	if entry then
		entry.mockSaveFn = mockSaveFn
	end
end

-- Final save + lease release, shared by leaving and shutdown. Yields. Whoever comes first owns it; shutdown
-- waits for all of them through activeLeaveSaves.
local function releaseSession(player: Player)
	local entry = sessions[player]
	if not entry or entry.releasing then return end
	if entry.writable and not entry.mockSaveFn then
		entry.releasing = true
		activeLeaveSaves += 1
		-- Never skip the final save because an autosave is in flight
		local waitUntil = os.clock() + RELEASE_WAIT_SEC
		while entry.saving and os.clock() < waitUntil do
			task.wait(0.1)
		end
		if entry.saving then
			warn("[DataService] Final save skipped for", player.Name, ": an earlier save never finished.")
		end
		saveSession(player, true)
		activeLeaveSaves -= 1
	end
	sessions[player] = nil
end

function DataService.OnPlayerRemoving(player: Player)
	releaseSession(player)
end

function DataService.Init()
	task.spawn(function()
		while not shuttingDown do
			task.wait(5)
			if shuttingDown then break end
			local now = os.clock()
			for player, entry in pairs(sessions) do
				if player.Parent == Players and entry.writable and not entry.saving and not entry.mockSaveFn then
					local due = (now - entry.lastSaveAt) >= (AUTOSAVE_INTERVAL + entry.staggerOffset)
					if due and (entry.dirty or (now - entry.lastSaveAt) >= (LEASE_DURATION * 0.5)) then
						task.spawn(saveSession, player, false)
					end
				end
			end
		end
	end)

	game:BindToClose(function()
		shuttingDown = true
		local deadline = os.clock() + (if RunService:IsStudio() then 3 else 25)
		for player in pairs(sessions) do
			task.spawn(releaseSession, player)
		end
		while activeLeaveSaves > 0 and os.clock() < deadline do
			task.wait(0.1)
		end
	end)
end

return DataService
