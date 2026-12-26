-- Piece M r3, place changes. Run in Edit. APPLY = true applies, false reverts. Safe to run twice: every value is absolute.
local APPLY = true
local L = workspace.Lobby
local Q = L.QueueHall
local n = 0

-- 1. Lift button panels faced the wall, so their amber buttons were hidden and the back showed as a black slab
for i = 1, 6 do
	local cab = Q.Dressing["CabInterior_" .. i]
	local p, b = cab:FindFirstChild("lc_panel", true), cab:FindFirstChild("lc_buttons", true)
	if (p:GetAttribute("RZ_M3") == true) ~= APPLY then
		local rel = p.CFrame:ToObjectSpace(b.CFrame)
		p.CFrame *= CFrame.Angles(0, if APPLY then math.pi else -math.pi, 0)
		b.CFrame = p.CFrame * rel
		p:SetAttribute("RZ_M3", if APPLY then true else nil)
		n += 1
	end
end

-- 2. DO NOT MAKE NOISE, half again as large
local w = L.RZ_Decals.Decal_warn
w.Size = if APPLY then Vector3.new(9, 6.45, 0.05) else Vector3.new(6, 4.3, 0.05)
w.CFrame = w.CFrame.Rotation + (if APPLY then Vector3.new(18.5, 7, 28.94) else Vector3.new(20, 6, 28.94))

-- 3. The lamp in front of the DESCENT LIFTS sign moves aside and lights the warning instead
local lamp = L.RZ_Dressing.RZ_LBY_CeilingLamp_4
local dx = (if APPLY then 14 else 0) - lamp.lamp_bulb.Position.X
for _, c in lamp:GetDescendants() do
	if c:IsA("BasePart") then c.CFrame += Vector3.new(dx, 0, 0) end
end
lamp.lamp_bulb.PointLight.Brightness = if APPLY then 2 else 0.7
lamp.lamp_bulb.PointLight.Range = if APPLY then 24 else 20

-- 4. The goal: a larger departures board, and more light at the far end of the hall
for _, c in Q.Dressing:GetDescendants() do
	if c:IsA("PointLight") and c:FindFirstAncestor("HallLamp") and c.Parent.Position.Z > 60 then
		c.Brightness = if APPLY then 3.4 else 2
	end
end
local s = Q.StatusBoard.SurfaceLight
s.Brightness = if APPLY then 2.2 else 0.6
s.Range = if APPLY then 22 else 12
local function put(part, sizeA, posA, sizeR, posR)
	part.Size = if APPLY then sizeA else sizeR
	part.Position = if APPLY then posA else posR
end
local F, V = Q.Dressing.StatusBoardFrame, Vector3.new
put(Q.StatusBoard, V(25, 11.25, 0.3), V(0, 9.4, 95.8), V(20, 9, 0.3), V(0, 8.6, 95.75))
put(F.Bottom, V(26, 0.6, 0.7), V(0, 3.525, 95.8), V(21, 0.6, 0.7), V(0, 3.85, 95.8))
put(F.Hazard, V(26.2, 0.3, 0.8), V(0, 3.075, 95.75), V(21.2, 0.3, 0.8), V(0, 3.4, 95.75))
put(F.Top, V(26, 0.6, 0.7), V(0, 15.275, 95.8), V(21, 0.6, 0.7), V(0, 13.35, 95.8))
put(F.Right, V(0.6, 12.35, 0.7), V(12.75, 9.4, 95.8), V(0.6, 10.1, 0.7), V(10.25, 8.6, 95.8))
put(F.Left, V(0.6, 12.35, 0.7), V(-12.75, 9.4, 95.8), V(0.6, 10.1, 0.7), V(-10.25, 8.6, 95.8))
return (if APPLY then "applied" else "reverted") .. ", panels turned: " .. n
