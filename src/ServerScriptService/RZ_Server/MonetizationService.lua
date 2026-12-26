--!strict
-- ServerScriptService.RZ_Server.MonetizationService
-- Single ProcessReceipt owner, server-side Game Pass ownership cache, fail-closed PolicyService, and StoreAction prompting.
-- Compliant with roblox-monetization-compliance (facts as of October 2026).

local AnalyticsService = game:GetService("AnalyticsService")
local MarketplaceService = game:GetService("MarketplaceService")
local Players = game:GetService("Players")
local PolicyService = game:GetService("PolicyService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local StoreActionRemote = Remotes:WaitForChild("StoreAction") :: RemoteEvent

local DataService = require(script.Parent:WaitForChild("DataService"))

local MonetizationService = {}

type GrantFn = (data: DataService.ProfileData) -> boolean

-- Pure, non-yielding grant functions keyed by stable product key
local PRODUCT_GRANTS: { [string]: GrantFn } = {
	PhantomScare1 = function(data)
		data.phantomTokens += Config.Products.PhantomScare1.tokens
		return true
	end,
	PhantomScare5 = function(data)
		data.phantomTokens += Config.Products.PhantomScare5.tokens
		return true
	end,
	-- Banked durably first; MatchService consumes the credit only when a revive is actually applied
	ReviveLife = function(data)
		data.reviveCredits = (data.reviveCredits or 0) + Config.Products.ReviveLife.reviveCredits
		return true
	end,
}

-- Optional per-product prompt gates (one-per-match rules enforced at PROMPT time, never at receipt time)
local promptGates: { [string]: (Player) -> boolean } = {}
-- Callbacks fired after a receipt was durably granted (PurchaseGranted)
local grantedCallbacks: { [string]: { (Player) -> () } } = {}

function MonetizationService.SetProductPromptGate(productKey: string, gate: (Player) -> boolean)
	promptGates[productKey] = gate
end

function MonetizationService.OnProductGranted(productKey: string, cb: (Player) -> ())
	grantedCallbacks[productKey] = grantedCallbacks[productKey] or {}
	table.insert(grantedCallbacks[productKey], cb)
end

-- Server-side prompt entry used by other services (validates the gate first)
function MonetizationService.PromptProduct(player: Player, productKey: string): boolean
	local spec = Config.Products[productKey]
	if not spec or spec.id <= 0 then return false end
	-- Without a writable profile a receipt cannot be granted now, so never take the payment
	if not DataService.IsWritable(player) then return false end
	local gate = promptGates[productKey]
	if gate and not gate(player) then return false end
	MarketplaceService:PromptProductPurchase(player, spec.id)
	return true
end

-- Map productId -> productKey and assert at startup that EVERY configured product has a grant function
local productKeyById: { [number]: string } = {}
for key, spec in pairs(Config.Products) do
	assert(typeof(spec.id) == "number" and spec.id > 0, "[MonetizationService] Product " .. key .. " has invalid id")
	assert(PRODUCT_GRANTS[key] ~= nil, "[MonetizationService] Product " .. key .. " is missing a grant function")
	productKeyById[spec.id] = key
end

local passKeyById: { [number]: string } = {}
for key, spec in pairs(Config.Passes) do
	assert(typeof(spec.id) == "number" and spec.id > 0, "[MonetizationService] Pass " .. key .. " has invalid id")
	passKeyById[spec.id] = key
end

-- Server caches
local passOwned: { [Player]: { [string]: boolean? } } = {}
local policyCache: { [Player]: { RandomItemsRestricted: boolean, PaidTradingAllowed: boolean } } = {}
local inFlightReceipts: { [string]: boolean } = {}
local lastPromptAt: { [Player]: number } = {}
local passChangedCallbacks: { (Player, string, boolean) -> () } = {}

local RESTRICTED_POLICY = { RandomItemsRestricted = true, PaidTradingAllowed = false }
local PROFILE_WAIT_SEC = 15

function MonetizationService.OnPassChanged(cb: (Player, string, boolean) -> ())
	table.insert(passChangedCallbacks, cb)
end

local function setPassOwned(player: Player, passKey: string, isOwned: boolean)
	local bucket = passOwned[player]
	if not bucket then return end
	if bucket[passKey] == isOwned then return end
	bucket[passKey] = isOwned
	player:SetAttribute("Pass_" .. passKey, isOwned)
	for _, cb in ipairs(passChangedCallbacks) do
		task.spawn(cb, player, passKey, isOwned)
	end
end

local function checkPassWithRetry(userId: number, passId: number, attempts: number): boolean?
	for attempt = 1, attempts do
		local ok, result = pcall(MarketplaceService.UserOwnsGamePassAsync, MarketplaceService, userId, passId)
		if ok then
			return result == true
		end
		if attempt < attempts then
			task.wait(attempt)
		end
	end
	return nil -- unknown: NEVER cache false on error
end

local function loadPolicyForPlayer(player: Player)
	local resolved = RESTRICTED_POLICY
	for attempt = 1, 3 do
		local ok, info = pcall(PolicyService.GetPolicyInfoForPlayerAsync, PolicyService, player)
		if ok and typeof(info) == "table" then
			resolved = {
				RandomItemsRestricted = (info :: any).ArePaidRandomItemsRestricted ~= false,
				PaidTradingAllowed = (info :: any).IsPaidItemTradingAllowed == true,
			}
			break
		end
		if attempt < 3 then
			task.wait(attempt)
		end
	end
	if player.Parent ~= Players then return end
	policyCache[player] = resolved
	player:SetAttribute("PolicyRandomRestricted", resolved.RandomItemsRestricted)
	player:SetAttribute("PolicyPaidTrading", resolved.PaidTradingAllowed)
end

local function loadPassesForPlayer(player: Player)
	passOwned[player] = {}
	for passKey, spec in pairs(Config.Passes) do
		task.spawn(function()
			local owned = checkPassWithRetry(player.UserId, spec.id, 3)
			if player.Parent ~= Players or not passOwned[player] then return end
			if owned == nil then
				warn("[MonetizationService] Ownership check failed for " .. passKey .. "; will recheck in 30s (not cached false)")
				task.delay(30, function()
					if player.Parent == Players and passOwned[player] and passOwned[player][passKey] ~= true then
						local again = checkPassWithRetry(player.UserId, spec.id, 3)
						if again ~= nil and player.Parent == Players and passOwned[player] then
							setPassOwned(player, passKey, again)
						end
					end
				end)
			else
				setPassOwned(player, passKey, owned)
			end
		end)
	end
end

function MonetizationService.OwnsPass(player: Player, passKey: string): boolean
	local bucket = passOwned[player]
	return bucket ~= nil and bucket[passKey] == true
end

function MonetizationService.GetPolicy(player: Player)
	return policyCache[player] or RESTRICTED_POLICY
end

-- Studio-only test helper to preview owned passes during verification
function MonetizationService._SetStudioTestPassOwned(player: Player, passKey: string, isOwned: boolean)
	if not RunService:IsStudio() then return end
	if not passOwned[player] then
		passOwned[player] = {}
	end
	setPassOwned(player, passKey, isOwned)
end

-- The ONLY ProcessReceipt implementation in the entire codebase
local function processReceipt(receiptInfo: { [string]: any }): Enum.ProductPurchaseDecision
	local WAIT = Enum.ProductPurchaseDecision.NotProcessedYet
	local purchaseId = tostring(receiptInfo.PurchaseId or "")
	local productId = tonumber(receiptInfo.ProductId) or 0
	local playerId = tonumber(receiptInfo.PlayerId) or 0
	local robuxSpent = tonumber(receiptInfo.CurrencySpent) or 0

	if purchaseId == "" then
		return WAIT
	end

	local productKey = productKeyById[productId]
	local grantFn = if productKey then PRODUCT_GRANTS[productKey] else nil
	if not productKey or not grantFn then
		warn("[MonetizationService] Unknown productId in receipt:", productId, purchaseId)
		return WAIT
	end

	local player = Players:GetPlayerByUserId(playerId)
	if not player then
		return WAIT
	end

	if inFlightReceipts[purchaseId] then
		return WAIT
	end
	inFlightReceipts[purchaseId] = true

	local decision = WAIT
	local newlyGranted = false
	local spec = Config.Products[productKey]
	local grantSummary = if spec.reviveCredits
		then string.format("+%d Second Wind revive credit(s)", spec.reviveCredits)
		else string.format("+%d Phantom Scare token(s)", spec.tokens or 0)

	local ok, err = pcall(function()
		local status = DataService.WaitForProfileAsync(player, PROFILE_WAIT_SEC)
		if status ~= "ready" or not DataService.IsWritable(player) then
			return
		end

		local grantOutcome = DataService.GrantProductReceipt(
			player,
			purchaseId,
			productKey,
			robuxSpent,
			grantSummary,
			grantFn
		)
		if grantOutcome == "not_ready" or grantOutcome == "refused" then
			return
		end
		newlyGranted = (grantOutcome == "granted")

		-- Acknowledge ONLY after the profile containing BOTH grant and PurchaseId saves cleanly
		if DataService.SaveNowAsync(player) then
			decision = Enum.ProductPurchaseDecision.PurchaseGranted
		end
	end)

	inFlightReceipts[purchaseId] = nil

	if not ok then
		warn("[MonetizationService] ProcessReceipt error for " .. purchaseId .. ":", err)
		return WAIT
	end

	-- One-off economy analytics only after durable PurchaseGranted and only on first grant
	if decision == Enum.ProductPurchaseDecision.PurchaseGranted and newlyGranted and spec.reviveCredits then
		pcall(function()
			AnalyticsService:LogEconomyEvent(
				player,
				Enum.AnalyticsEconomyFlowType.Source,
				"ReviveCredits",
				spec.reviveCredits,
				DataService.GetReviveCredits(player),
				Enum.AnalyticsEconomyTransactionType.IAP.Name,
				productKey
			)
		end)
	elseif decision == Enum.ProductPurchaseDecision.PurchaseGranted and newlyGranted then
		pcall(function()
			AnalyticsService:LogEconomyEvent(
				player,
				Enum.AnalyticsEconomyFlowType.Source,
				"PhantomTokens",
				spec.tokens,
				DataService.GetPhantomTokens(player),
				Enum.AnalyticsEconomyTransactionType.IAP.Name,
				productKey
			)
		end)
	end

	-- Hand off to gameplay (e.g. apply the revive) only after the grant is durable
	if decision == Enum.ProductPurchaseDecision.PurchaseGranted then
		for _, cb in ipairs(grantedCallbacks[productKey] or {}) do
			task.spawn(cb, player)
		end
	end

	return decision
end

-- Studio-only wrapper so unit tests exercise the exact processReceipt callback
function MonetizationService._TestProcessReceipt(receiptInfo: { [string]: any }): Enum.ProductPurchaseDecision
	assert(RunService:IsStudio(), "Test helper only available in Studio")
	return processReceipt(receiptInfo)
end

function MonetizationService.RegisterPlayer(player: Player)
	task.spawn(loadPolicyForPlayer, player)
	task.spawn(loadPassesForPlayer, player)
end

function MonetizationService.UnregisterPlayer(player: Player)
	passOwned[player] = nil
	policyCache[player] = nil
	lastPromptAt[player] = nil
end

function MonetizationService.Init()
	-- Assign the single ProcessReceipt callback
	MarketplaceService.ProcessReceipt = processReceipt

	-- Update Game Pass cache after in-game purchase, confirmed by server UserOwnsGamePassAsync re-check
	MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(player: Player, passId: number, wasPurchased: boolean)
		if not wasPurchased then return end
		local passKey = passKeyById[passId]
		if not passKey then return end
		task.spawn(function()
			local confirmed = false
			for attempt = 1, 4 do
				local ok, owns = pcall(MarketplaceService.UserOwnsGamePassAsync, MarketplaceService, player.UserId, passId)
				if ok and owns == true then
					confirmed = true
					break
				end
				task.wait(attempt * 0.75)
			end
			if player.Parent ~= Players then return end
			if confirmed then
				setPassOwned(player, passKey, true)
			elseif RunService:IsStudio() then
				-- Studio test purchases do not persist to Roblox ownership API; accept for Studio playtest only
				warn("[MonetizationService] Studio test pass purchase confirmed locally for", passKey)
				setPassOwned(player, passKey, true)
			else
				warn("[MonetizationService] Pass purchase finished but server re-check did not confirm ownership yet for", player.Name, passKey)
			end
		end)
	end)

	-- Server-validated purchase prompting remote
	StoreActionRemote.OnServerEvent:Connect(function(player: Player, action: unknown, key: unknown)
		local now = os.clock()
		if (now - (lastPromptAt[player] or 0)) < Config.RemoteRateLimits.StoreAction then
			return
		end
		lastPromptAt[player] = now

		if typeof(action) ~= "string" or typeof(key) ~= "string" or #action > 24 or #key > 32 then
			return
		end

		if action == "BuyProduct" then
			MonetizationService.PromptProduct(player, key)
		elseif action == "BuyPass" then
			local spec = Config.Passes[key]
			if not spec or spec.id <= 0 then return end
			if MonetizationService.OwnsPass(player, key) then
				return -- Already owned: refuse prompt at prompt time
			end
			MarketplaceService:PromptGamePassPurchase(player, spec.id)
		end
	end)
end

return MonetizationService
