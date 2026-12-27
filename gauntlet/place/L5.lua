-- Piece L r5, place changes. Run in Edit. APPLY = true applies, false reverts. Safe to run twice.
-- Shelf and bench boxes get lids, straps and labels, the bench sheets lose their flat red, and the dampener casings get a
-- service panel. Both the open map and the template each match is built from are changed. Parts and existing materials only. Nothing collides, casts a shadow or answers a raycast.
local APPLY = true
local folder
local count = 0

local function add(name, cf, size, material, variant, color)
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = material
	p.MaterialVariant = variant
	p.Color = Color3.fromHex(color)
	p.Size = size
	p.CFrame = cf
	p.Parent = folder
	count += 1
end

-- Box centres and sizes as a share of the merged box mesh, read from the mesh itself
local RACK = {
	{ -0.139, -0.419, 0.180, 0.163 }, { -0.455, -0.166, 0.090, 0.129 }, { 0.372, -0.141, 0.180, 0.180 },
	{ 0.432, 0.377, 0.135, 0.137 }, { -0.289, -0.129, 0.165, 0.205 }, { -0.380, 0.403, 0.180, 0.192 },
	{ -0.350, -0.436, 0.150, 0.129 }, { -0.200, 0.129, 0.150, 0.180 }, { 0.402, -0.414, 0.165, 0.171 },
	{ 0.222, -0.404, 0.150, 0.192 }, { 0.101, 0.120, 0.165, 0.163 },
}
local BENCH = { { -0.407, -0.130, 0.185, 0.736 }, { 0.384, 0, 0.233, 1 } }
local CARD, STEEL = Enum.Material.Cardboard, Enum.Material.Metal
local LIDS = { "4a3a28", "3c342a", "54432e" }

local function dress(mesh, list)
	local cf, sz = mesh.CFrame, mesh.Size
	for i, b in list do
		local w, h, d = b[3] * sz.X, b[4] * sz.Y, sz.Z
		local at = cf * CFrame.new(b[1] * sz.X, b[2] * sz.Y, 0)
		if i % 4 == 0 then
			-- Steel case: two bands and a hasp
			for s = -1, 1, 2 do
				add("Band", at * CFrame.new(s * w * 0.3, 0, 0), Vector3.new(0.1, h + 0.03, d + 0.05), STEEL, "RZ_PropDirtySteel", "5a5f5c")
			end
			add("Hasp", at * CFrame.new(0, h * 0.2, 0), Vector3.new(0.2, 0.22, d + 0.08), STEEL, "RZ_PropDirtySteel", "6e726c")
		else
			-- Archive box: overhanging lid, label, and a tape seam on every second one
			add("Lid", at * CFrame.new(0, h * 0.4, 0), Vector3.new(w + 0.07, h * 0.2 + 0.02, d + 0.08), CARD, "RZ_PropOldPaper", LIDS[i % 3 + 1])
			add("Label", at * CFrame.new(w * 0.12, -h * 0.08, 0), Vector3.new(w * 0.36, h * 0.24, d + 0.03), CARD, "RZ_PropOldPaper", "8c8168")
			if i % 2 == 0 then
				add("Tape", at * CFrame.new(-w * 0.26, -h * 0.1, 0), Vector3.new(0.12, h * 0.78, d + 0.02), CARD, "RZ_PropOldPaper", "6a5638")
			end
		end
	end
end

local function set(part, key, value) -- keeps the original in an attribute
	local tag = "RZ_L5_" .. key
	if APPLY then
		if part:GetAttribute(tag) == nil then
			part:SetAttribute(tag, part[key])
		end
		part[key] = value
	elseif part:GetAttribute(tag) ~= nil then
		local was = part:GetAttribute(tag)
		part[key] = was
		part:SetAttribute(tag, nil)
	end
end

for _, map in { workspace.Map, game.ServerStorage.RZ_Templates.MapTemplate } do
	local visuals = map.RZ_PropVisuals
	local old = visuals:FindFirstChild("RZ_L5_Dressing")
	if old then
		old:Destroy()
	end
	folder = Instance.new("Folder")
	folder.Name = "RZ_L5_Dressing"

	for _, d in visuals:GetDescendants() do
		if not d:IsA("MeshPart") then
			continue
		end
		if APPLY and d.Name == "sh_boxes" then
			dress(d, RACK)
		elseif APPLY and d.Name == "lab_box" then
			dress(d, BENCH)
		elseif d.Name == "lab_stains" then
			set(d, "Color", Color3.fromHex("35322a"))
		elseif d.Name == "lab_tray" then
			set(d, "MaterialVariant", "RZ_PropDirtySteel")
		end
	end

	for _, model in map.Interactive.Dampeners:GetChildren() do
		local body = model:FindFirstChild("damp_body", true)
		if not (APPLY and body) then
			continue
		end
		for s = -1, 1, 2 do
			-- Looks out of the side face; the middle of the panel sits below the status light
			local out = CFrame.lookAlong(body.Position + Vector3.new(s * body.Size.X / 2, -0.75, 0), Vector3.new(s, 0, 0))
			local function on(name, x, y, z, w, h, d, variant, color)
				add(name, out * CFrame.new(x, y, -z), Vector3.new(w, h, d), STEEL, variant, color)
			end
			on("Panel", 0, 0, 0.02, 1.9, 2.9, 0.08, "RZ_PropPaintedSteel", "3f4644")
			for e = -1, 1, 2 do
				on("FrameSide", e * 0.98, 0, 0.05, 0.12, 3.08, 0.16, "RZ_PropDirtySteel", "6a6e69")
				on("FrameEnd", 0, e * 1.48, 0.05, 1.84, 0.12, 0.16, "RZ_PropDirtySteel", "6a6e69")
				on("Hinge", 1.06, e * 0.95, 0.09, 0.12, 0.42, 0.16, "RZ_PropDirtySteel", "4c504d")
			end
			for v = 0, 4 do
				on("Louver", 0, -0.3 - v * 0.2, 0.09, 1.4, 0.07, 0.1, "RZ_PropDirtySteel", "202423")
			end
			on("Latch", -0.74, 0.25, 0.12, 0.14, 0.5, 0.14, "RZ_PropDirtySteel", "8a8d86")
			on("Plate", 0.1, 0.85, 0.075, 0.9, 0.42, 0.04, "RZ_PropDirtySteel", "7c7d74")
			on("PlateLine", 0.1, 0.92, 0.1, 0.62, 0.05, 0.02, "RZ_PropDirtySteel", "1c1f1e")
			on("PlateLine", 0.02, 0.79, 0.1, 0.46, 0.05, 0.02, "RZ_PropDirtySteel", "1c1f1e")
			on("Hazard", 0, -1.72, 0.03, 2.1, 0.26, 0.06, "RZ_HazardStripes", "b48f2c")
		end
	end

	if APPLY then
		folder.Parent = visuals
	else
		folder:Destroy()
	end
end
return (if APPLY then "applied" else "reverted") .. ", parts: " .. count
