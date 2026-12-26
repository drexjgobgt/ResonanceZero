-- Piece M r4, place changes. Run in Edit. APPLY = true applies, false reverts. Safe to run twice: a part that has
-- moved carries the attribute RZ_M4.
local APPLY = true
local cab = workspace.Lobby.RZ_PH_ElevatorCab
local fx = cab.RZ_LiftFX
local axes = cab.Primary.CFrame.Rotation
local n = 0

local function shift(part, by) -- `by` in the cab's own axes
	if (part:GetAttribute("RZ_M4") == true) == APPLY then return end
	part.CFrame += axes * (if APPLY then by else -by)
	part:SetAttribute("RZ_M4", if APPLY then true else nil)
	n += 1
end

-- 1. The floor sign hung above the view of a player facing the doors, so only its lower corner showed. A step to the
--    side keeps it clear of the radio label at the top of the screen
shift(fx.FloorIndicator, Vector3.new(1.6, -3.5, 0))
shift(fx.FloorIndicatorFrame, Vector3.new(1.6, -3.5, 0))

-- 2. The wall monitor moves along the wall to the doors, where its SIGNAL LOST page is in view
shift(fx.WallMonitor, Vector3.new(0, 0.4, 5.2))
shift(fx.WallMonitorBezel, Vector3.new(0, 0.4, 5.2))

-- 3. LocalScripts cannot read SurfaceAppearance.ColorMap, so each Echo body part carries its colour map id. The lift
--    ride uses it to swap the slick skin for a dry one.
local skins = 0
for _, root in { workspace, game.ReplicatedStorage, game.ServerStorage } do
	for _, model in root:GetDescendants() do
		if model.Name ~= "RZ_ENT_EchoBody" or not model:IsA("Model") then continue end
		for _, p in model:GetDescendants() do
			local look = p:IsA("MeshPart") and p:FindFirstChildOfClass("SurfaceAppearance")
			if look then
				p:SetAttribute("RZ_SkinMap", if APPLY then look.ColorMap else nil)
				skins += 1
			end
		end
	end
end
return (if APPLY then "applied" else "reverted") .. ", parts moved: " .. n .. ", skin ids: " .. skins
