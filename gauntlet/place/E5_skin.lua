-- Echo skin, matte roughness map (design/models/echo_v3/textures/echo_roughness.png). Run in Edit. APPLY = false reverts.
local APPLY = true
local OLD, NEW = "rbxassetid://110715964664706", "rbxassetid://129344908322562"
local from, to = if APPLY then OLD else NEW, if APPLY then NEW else OLD
local n = 0
for _, m in { game.ReplicatedStorage.RZ_Shared.ScareModels.RZ_ENT_EchoBody, game.ServerStorage.RZ_Templates.RZ_PH_Echo } do
	for _, d in m:GetDescendants() do
		if d:IsA("SurfaceAppearance") and d.RoughnessMap == from then
			d.RoughnessMap = to
			n += 1
		end
	end
end
return n
