-- Piece M r8, place changes. Run in Edit after M7.lua. APPLY = true applies, false reverts. Safe to run twice.
-- Only adds one folder: the painted lane of M7.lua carried back over the spawn pad, so it starts beside the player.
local APPLY = true
local Q = workspace.Lobby.QueueHall
local NAME = "RZ_M8_LaneStart"
local old = Q:FindFirstChild(NAME)
if old then old:Destroy() end
if not APPLY then return "reverted" end

local PAINT = Color3.fromRGB(176, 122, 40)
local folder = Instance.new("Folder")
folder.Name = NAME
local built, missed = 0, 0

local function stripe(name, size, x, z, turn, clear)
	local hit = workspace:Raycast(Vector3.new(x, 6, z), Vector3.new(0, -8, 0))
	if not hit or hit.Normal.Y < 0.9 or hit.Position.Y > 1.8 then
		missed += 1
		return
	end
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.CFrame = CFrame.new(x, hit.Position.Y + 0.014, z) * CFrame.Angles(0, turn, 0)
	p.Color = PAINT
	p.Material = Enum.Material.Concrete
	p.Transparency = clear
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.TopSurface = Enum.SurfaceType.Smooth
	p.BottomSurface = Enum.SurfaceType.Smooth
	p.Parent = folder
	built += 1
end

-- More worn the closer it gets to where everybody lands
local rng = Random.new(12)
for _, s in { -1, 1 } do
	local z = 23.9
	while z > 11 do
		local len = math.min(rng:NextNumber(1.2, 2.8), z - 10.5)
		stripe("Line", Vector3.new(rng:NextNumber(0.34, 0.44), 0.04, len), s * 2.7, z - len / 2, 0, rng:NextNumber(0.05, 0.3) + (24 - z) * 0.015)
		z -= len + rng:NextNumber(0.15, 0.7)
	end
end
for _, az in { 21, 16, 11.5 } do
	for _, s in { -1, 1 } do
		stripe("Arrow", Vector3.new(0.7, 0.04, 2.8), s * 0.8, az, s * math.rad(-45), 0.1 + (24 - az) * 0.02)
	end
end

folder.Parent = Q
return ("applied, parts: %d, floor points missed: %d"):format(built, missed)
