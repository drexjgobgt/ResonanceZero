-- Piece J r4b, place change. Run in Edit. APPLY = true applies, false reverts. Safe to run twice.
-- The capture scare model gets the matte roughness map the full-body Echo already uses, so head, arms and torso are
-- one skin. Colour and normal maps stay. Both ids are maps of the shared echo_v2 atlas, already uploaded.
local APPLY = true
local MATTE, SLICK = "rbxassetid://129344908322562", "rbxassetid://110715964664706"
local model = game.ReplicatedStorage.RZ_Shared.ScareModels.RZ_ENT_EchoCapture
local changed, kept = 0, {}
for _, look in model:GetDescendants() do
	if not look:IsA("SurfaceAppearance") then continue end
	local from, to = if APPLY then SLICK else MATTE, if APPLY then MATTE else SLICK
	if look.RoughnessMap == from then
		look.RoughnessMap = to
		changed += 1
	elseif look.RoughnessMap ~= to then
		table.insert(kept, look.Parent.Name .. "=" .. look.RoughnessMap) -- unknown map: left alone
	end
end
return (if APPLY then "applied" else "reverted") .. ", maps changed: " .. changed .. ", left alone: " .. table.concat(kept, ", ")
