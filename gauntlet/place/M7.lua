-- Piece M r7, place changes. Run in Edit after M6.lua. APPLY = true applies, false reverts. Safe to run twice.
-- Only adds one folder: a worn painted lane with small housed floor lamps from the spawn pad to the lift hall, and one
-- hooded lamp over the doorway. Nothing existing is changed, no lighting profile is touched.
local APPLY = true
local Q = workspace.Lobby.QueueHall
local NAME = "RZ_M7_LiftGuide"
local old = Q:FindFirstChild(NAME)
if old then old:Destroy() end
if not APPLY then return "reverted" end

local PAINT = Color3.fromRGB(176, 122, 40)
local STEEL, AMBER = Color3.fromRGB(46, 45, 42), Color3.fromRGB(226, 142, 58)
local folder = Instance.new("Folder")
folder.Name = NAME
local built, missed = 0, 0

local function part(name, size, cf, color, material)
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = cf
	p.Color = color
	p.Material = material
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = folder
	built += 1
	return p
end

local function floorAt(x, z)
	local hit = workspace:Raycast(Vector3.new(x, 6, z), Vector3.new(0, -8, 0))
	if hit and hit.Normal.Y > 0.9 and hit.Position.Y < 1.4 then return hit.Position.Y end
	missed += 1
	return nil
end

-- Two lane edges, so one of them shows beside the player from any spawn spot. Painted by hand: lengths and gaps differ
local rng = Random.new(7)
for _, s in { -1, 1 } do
	local z = 24.4
	while z < 57 do
		local len = rng:NextNumber(1.6, 3.4)
		local y = floorAt(s * 2.7, z + len / 2)
		if y then
			local p = part("Line", Vector3.new(rng:NextNumber(0.36, 0.44), 0.04, len), CFrame.new(s * 2.7, y + 0.012, z + len / 2), PAINT, Enum.Material.Concrete)
			p.Transparency = rng:NextNumber(0, 0.3)
		end
		z += len + rng:NextNumber(0.1, 0.5)
	end
end

-- Arrowheads on the way in
for _, az in { 25.5, 30.5, 36, 42, 48 } do
	local y = floorAt(0, az)
	if y then
		for _, s in { -1, 1 } do
			part("Arrow", Vector3.new(0.7, 0.04, 2.8), CFrame.new(s * 0.8, y + 0.016, az) * CFrame.Angles(0, s * math.rad(-45), 0), PAINT, Enum.Material.Concrete)
		end
	end
end

-- Floor lamps in steel housings, in pairs either side of the line
for i = 0, 6 do
	for _, s in { -1, 1 } do
		local x, lz = s * 3.3, 25.5 + i * 5
		local y = floorAt(x, lz)
		if y then
			part("LampHousing", Vector3.new(0.5, 0.12, 1.3), CFrame.new(x, y + 0.06, lz), STEEL, Enum.Material.Metal)
			part("LampGlass", Vector3.new(0.2, 0.06, 0.9), CFrame.new(x, y + 0.12, lz), AMBER, Enum.Material.Neon)
		end
	end
end

-- One hooded lamp under the sign: the threshold is the brightest patch of floor in the lobby
local hood = part("ThresholdHood", Vector3.new(4.2, 0.4, 0.7), CFrame.new(0, 13.1, 27.2), STEEL, Enum.Material.Metal)
part("ThresholdGlass", Vector3.new(3.6, 0.08, 0.4), CFrame.new(0, 12.88, 27.2), AMBER, Enum.Material.Neon)
local lamp = Instance.new("SpotLight")
lamp.Face = Enum.NormalId.Bottom
lamp.Angle = 110
lamp.Range = 26
lamp.Color = Color3.fromRGB(255, 190, 120)
lamp.Brightness = 9
lamp.Shadows = false
lamp.Parent = hood

folder.Parent = Q
return ("applied, parts: %d, floor points missed: %d"):format(built, missed)
