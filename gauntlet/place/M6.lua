-- Piece M r6, place changes. Run in Edit. APPLY = true applies, false reverts. Safe to run twice.
-- Every changed property keeps its old value in an RZ_M6_ attribute, so reverting restores exactly what was there.
-- Includes M5.lua (the two lobby lockers), which was never installed. No lighting profile is touched.
local APPLY = true
local lobby = workspace.Lobby
local Q = lobby.QueueHall
local TAG = "RZ_M6_"
local changed, built = 0, 0

local function set(inst, prop, value)
	local key = TAG .. prop
	local old = inst:GetAttribute(key)
	if APPLY then
		if old == nil then inst:SetAttribute(key, inst[prop]) end
		inst[prop] = value
	elseif old ~= nil then
		inst[prop] = old
		inst:SetAttribute(key, nil)
	else
		return
	end
	changed += 1
end

-- 1. Lockers on the bare wall right of the lift hall doorway
for i, x in { -21.2, -25.9 } do
	local name = "RZ_M5_Locker_" .. i
	local old = lobby.Props:FindFirstChild(name)
	if old then old:Destroy() end
	if APPLY then
		local m = lobby.Props.RZ_PH_LobbyLocker_01:Clone()
		m.Name = name
		m:PivotTo(CFrame.new(x, 5.1, 27.4))
		m.Parent = lobby.Props
		built += 1
	end
end

-- 2. Lift fronts: the bare glowing blocks become lamps in housings, a call panel and painted steel
local STEEL, DARK = Color3.fromRGB(46, 45, 42), Color3.fromRGB(20, 20, 19)
local PAINT = Color3.fromRGB(84, 62, 22)
local old = Q:FindFirstChild("RZ_M6_LiftFittings")
if old then old:Destroy() end
local folder = Instance.new("Folder")
folder.Name = "RZ_M6_LiftFittings"

local function part(parent, name, size, cf, color, material)
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material or Enum.Material.Metal
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = parent
	built += 1
	return p
end

for i = 1, 6 do
	local room = Q.QueueRooms["QueueRoom_" .. i]
	local blocker = room.Blocker
	local back = room:FindFirstChild("CabBack", true)
	local c = blocker.Position
	local out = Vector3.new(math.sign(c.X - back.Position.X), 0, 0)
	-- F: on the floor line of the doorway, looking out into the hall. X runs along the front, Y is world height.
	local F = CFrame.lookAlong(Vector3.new(c.X, 0, c.Z), out)
	local function at(x, y, d) return F * CFrame.new(x, y, -d) end

	-- Status lamp (the server colours it by state): a short tube in a hooded housing instead of a ten stud bar
	local tube = room.StatusLight
	set(tube, "Size", Vector3.new(4.4, 0.2, 0.2))
	set(tube, "Transparency", 0.5)
	local glow = tube:FindFirstChildOfClass("PointLight")
	set(glow, "Brightness", 0.35)
	set(glow, "Range", 8)
	local t = F:PointToObjectSpace(tube.Position)
	local ty, td = t.Y, -t.Z
	part(folder, "TubeBack", Vector3.new(5.2, 0.62, 0.12), at(0, ty, td - 0.2), STEEL)
	part(folder, "TubeHood", Vector3.new(5.2, 0.1, 0.62), at(0, ty + 0.3, td + 0.06), STEEL)
	for _, s in { -1, 1 } do
		part(folder, "TubeCap", Vector3.new(0.34, 0.5, 0.5), at(s * 2.38, ty, td), STEEL)
	end
	for n = -1, 1 do
		part(folder, "TubeGuard", Vector3.new(0.07, 0.5, 0.07), at(n * 1.1, ty, td + 0.24), DARK)
	end

	-- Red door lamp: smaller, deep red glass behind a cage
	local red = room:FindFirstChild("lift_light", true)
	set(red, "Color", Color3.fromRGB(74, 10, 8))
	local r = F:PointToObjectSpace(red.Position)
	part(folder, "LampBack", Vector3.new(2.7, 0.95, 0.12), at(r.X, r.Y, -r.Z - 0.16), DARK)
	part(folder, "LampHood", Vector3.new(2.7, 0.1, 0.6), at(r.X, r.Y + 0.44, -r.Z + 0.1), STEEL)
	part(folder, "LampRail", Vector3.new(2.4, 0.07, 0.07), at(r.X, r.Y, -r.Z + 0.3), DARK)
	for n = -2, 2 do
		part(folder, "LampBar", Vector3.new(0.07, 0.72, 0.07), at(r.X + n * 0.5, r.Y, -r.Z + 0.27), DARK)
	end

	-- Call panel: a dark plate with one small readout and two buttons
	local panel = room:FindFirstChild("lift_panel", true)
	set(panel, "Material", Enum.Material.SmoothPlastic)
	set(panel, "Color", Color3.fromRGB(24, 26, 26))
	local p = F:PointToObjectSpace(panel.Position)
	local pd = -p.Z
	part(folder, "PanelBezel", Vector3.new(1.36, 2.06, 0.16), at(p.X, p.Y, pd - 0.02), STEEL)
	part(folder, "PanelReadout", Vector3.new(0.66, 0.3, 0.06), at(p.X, p.Y + 0.5, pd + 0.17), Color3.fromRGB(34, 78, 80), Enum.Material.Neon)
	for n, col in { Color3.fromRGB(150, 104, 40), Color3.fromRGB(120, 116, 104) } do
		local b = part(folder, "PanelButton", Vector3.new(0.1, 0.32, 0.32), at(p.X, p.Y + 0.42 - n * 0.44, pd + 0.18) * CFrame.Angles(0, math.rad(90), 0), col, Enum.Material.SmoothPlastic)
		b.Shape = Enum.PartType.Cylinder
	end

	-- Lintel and floor line: worn paint, not plastic and light
	local hazard = room:FindFirstChild("lift_hazard", true)
	set(hazard, "Color", PAINT)
	set(hazard, "Material", Enum.Material.SmoothPlastic)
	local stripe = Q.Dressing["ModeStripe_" .. i]
	set(stripe, "Material", Enum.Material.Concrete)
	set(stripe, "Color", PAINT)

	-- Light gate: the server only colours the beams it finds here. Thin lines between two emitter posts.
	local gate = room:FindFirstChild("BarrierBeams")
	if gate and gate:GetAttribute("RZ_M6") then gate:Destroy() end
	if APPLY then
		gate = Instance.new("Folder")
		gate.Name = "BarrierBeams"
		gate:SetAttribute("RZ_M6", true)
		local width, halfH = blocker.Size.Z, blocker.Size.Y / 2
		for n, h in { 1.2, 2.6, 4.0, 5.4 } do
			local b = part(gate, "Beam" .. n, Vector3.new(0.05, 0.05, width - 0.4), blocker.CFrame * CFrame.new(0, h - halfH, 0), Color3.fromRGB(80, 200, 255), Enum.Material.Neon)
			b.Transparency = 0.55
			for _, s in { -1, 1 } do
				part(folder, "BeamLens", Vector3.new(0.16, 0.24, 0.3), blocker.CFrame * CFrame.new(0, h - halfH, s * (width / 2 - 0.22)), DARK)
			end
		end
		for _, s in { -1, 1 } do
			part(folder, "BeamPost", Vector3.new(0.34, 5.4, 0.2), blocker.CFrame * CFrame.new(0, 3.2 - halfH, s * (width / 2 - 0.08)), STEEL)
		end
		gate.Parent = room
	end

	-- The open lift is the brightest thing in the bay
	set(room:FindFirstChild("CabLight", true), "Brightness", 3.6)
end

-- 3. The hall lamps step back so the cabs lead. These are piece M's own values from M3.lua
for _, l in Q.Dressing:GetDescendants() do
	if l:IsA("PointLight") and l:FindFirstAncestor("HallLamp") then
		set(l, "Brightness", if l.Parent.Position.Z > 60 then 1.1 else 1)
	end
end

if APPLY then folder.Parent = Q else folder:Destroy() end
return (if APPLY then "applied" else "reverted") .. ", properties: " .. changed .. ", parts: " .. built
