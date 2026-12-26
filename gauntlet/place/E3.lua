-- Piece E r3, template changes that ship with EchoClientController r3f. Run in Edit. APPLY = false reverts.
local APPLY = true
local e = game.ServerStorage.RZ_Templates.RZ_PH_Echo
e.ModelStreamingMode = if APPLY then Enum.ModelStreamingMode.Persistent else Enum.ModelStreamingMode.Default
e.RZ_Visual:SetAttribute("PartCount", if APPLY then 16 else nil)
for _, d in e.RZ_Visual:GetDescendants() do
	if d:IsA("SurfaceAppearance") and d.Parent.Name:lower():find("claws") then
		d.Color = if APPLY then Color3.fromRGB(238, 216, 200) else Color3.fromRGB(160, 142, 134)
	end
end
return if APPLY then "applied" else "reverted"
