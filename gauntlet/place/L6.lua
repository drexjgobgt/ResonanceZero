-- Piece L r6, place changes on top of L5.lua. Run in Edit. APPLY = true applies, false reverts. Safe to run twice.
-- Lift arrival and first corridor get pipes, trim, beams and a lit door at the end; the dampener status windows and the core
-- phase panels become framed readouts. Works on the open map and on the template matches are built from.
-- Parts and engine materials only. Nothing collides, casts a shadow or answers a raycast.
local APPLY = true
local V = Vector3.new
local STEEL = Enum.Material.Metal
local BLACK = Color3.new(0, 0, 0)
local folder
local parts, screens = 0, 0

local function box(name, cf, size, color, material, variant)
	local p = Instance.new("Part")
	p.Name = name
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.CastShadow = false
	p.Material = material or STEEL
	p.MaterialVariant = variant or ""
	p.Color = Color3.fromHex(color)
	p.Size = size
	p.CFrame = if typeof(cf) == "Vector3" then CFrame.new(cf) else cf
	p.Parent = folder
	parts += 1
	return p
end

local function pipe(name, a, b, d, color, variant)
	local p = box(name, CFrame.lookAt((a + b) / 2, b) * CFrame.Angles(0, math.pi / 2, 0), V((b - a).Magnitude, d, d), color, STEEL, variant)
	p.Shape = Enum.PartType.Cylinder
	return p
end

-- A readout cut into a lit panel: black covers everything but a title band and a row of bars, so the panel's own colour is the
-- picture and every state change still shows
local function screen(part, out, title, bars)
	local gui = Instance.new("SurfaceGui")
	gui.Name = "RZ_L6_Screen"
	for _, face in Enum.NormalId:GetEnumItems() do
		if part.CFrame:VectorToWorldSpace(Vector3.fromNormalId(face)):Dot(out) > 0.9 then
			gui.Face = face
		end
	end
	gui.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	gui.PixelsPerStud = 90
	gui.LightInfluence = 0
	gui.ZOffset = 0.02
	gui.MaxDistance = 90
	local function cover(x, y, w, h, tr)
		local f = Instance.new("Frame")
		f.BorderSizePixel = 0
		f.BackgroundColor3 = BLACK
		f.BackgroundTransparency = tr or 0
		f.Position = UDim2.fromScale(x, y)
		f.Size = UDim2.fromScale(w, h)
		f.Parent = gui
		return f
	end
	cover(0, 0, 1, 1, 0.5)
	cover(0, 0, 0.05, 1)
	cover(0.95, 0, 0.05, 1)
	cover(0, 0, 1, 0.08)
	cover(0, 0.29, 1, 0.1)
	cover(0, 0.92, 1, 0.08)
	local label = cover(0.07, 0.08, 0.86, 0.21, 1)
	local text = Instance.new("TextLabel")
	text.BackgroundTransparency = 1
	text.Size = UDim2.fromScale(1, 1)
	text.Font = Enum.Font.RobotoMono
	text.Text = title
	text.TextScaled = true
	text.TextXAlignment = Enum.TextXAlignment.Left
	text.TextColor3 = BLACK
	text.Parent = label
	local step = 0.9 / #bars
	for i, h in bars do
		local x = 0.05 + (i - 1) * step
		cover(x, 0.39, step, 0.53 * (1 - h))
		cover(x + step * 0.7, 0.39, step * 0.3, 0.53)
	end
	gui.Parent = part
	screens += 1
end

local function bezel(part, out, rim, hood)
	local cf = CFrame.lookAlong(part.Position, out)
	local s = cf:VectorToObjectSpace(part.CFrame:VectorToWorldSpace(part.Size))
	local w, h, d = math.abs(s.X), math.abs(s.Y), math.abs(s.Z)
	for e = -1, 1, 2 do
		box("BezelSide", cf * CFrame.new(e * (w + rim) / 2, 0, -0.06), V(rim + 0.06, h + rim * 2, d + 0.12), "3b4345")
		box("BezelEnd", cf * CFrame.new(0, e * (h + rim) / 2, -0.06), V(w, rim + 0.06, d + 0.12), "3b4345")
		for f = -1, 1, 2 do
			box("BezelBolt", cf * CFrame.new(e * (w + rim) / 2, f * (h + rim) / 2, -d / 2 - 0.13), V(rim * 0.45, rim * 0.45, 0.04), "8b928f")
		end
	end
	if hood then
		box("BezelHood", cf * CFrame.new(0, h / 2 + rim, -d / 2 - 0.22), V(w + rim * 2, 0.07, 0.44), "2a3032")
	end
end

local FLOOR, CEIL = -299.9, -286
local PAINT, DARK, TRIM, RUST = "33434a", "23292b", "565e5f", "6b4a35"

-- One wall of the lift arrival: along runs from the wall's left end to its right end, out points into the room
local function dressWall(from, to, out)
	local run = to - from
	local len = run.Magnitude
	local mid = (from + to) / 2
	local face = CFrame.lookAlong(V(mid.X, 0, mid.Z), out)
	local function at(x, y, z)
		return face * CFrame.new(x, y, -z)
	end
	box("Skirting", at(0, FLOOR + 0.2, 0.09), V(len, 0.4, 0.18), DARK)
	box("Wainscot", at(0, FLOOR + 1.9, 0.05), V(len, 3, 0.1), PAINT, STEEL, "RZ_PropPaintedSteel")
	box("WainscotRail", at(0, FLOOR + 3.45, 0.09), V(len, 0.14, 0.18), TRIM)
	local n = math.max(2, math.floor(len / 2.6 + 0.5))
	for i = 0, n do
		box("Seam", at(-len / 2 + 0.06 + (len - 0.12) * i / n, FLOOR + 1.9, 0.1), V(0.12, 3, 0.1), DARK)
	end
	box("CeilingAngle", at(0, CEIL - 0.3, 0.2), V(len, 0.6, 0.4), DARK)
	for _, spec in { { -1.55, 0.5, PAINT, 0.42 }, { -2.2, 0.26, RUST, 0.3 } } do
		local y = CEIL + spec[1]
		pipe("Pipe", (at(-len / 2, y, spec[4])).Position, (at(len / 2, y, spec[4])).Position, spec[2], spec[3])
		for i = 1, math.max(1, math.floor(len / 5)) do
			local x = -len / 2 + len * i / (math.max(1, math.floor(len / 5)) + 1)
			box("PipeClamp", at(x, y, spec[4] / 2 + 0.06), V(0.16, spec[2] + 0.14, spec[4] + spec[2] / 2 + 0.06), TRIM)
		end
	end
end

local function arrival()
	-- Beside the doorway on both sides, then the two side walls
	dressWall(V(-11.2, 0, 11.2), V(-5.9, 0, 11.2), -Vector3.zAxis)
	dressWall(V(5.9, 0, 11.2), V(11.2, 0, 11.2), -Vector3.zAxis)
	dressWall(V(-11.2, 0, -11), V(-11.2, 0, 11.2), Vector3.xAxis)
	dressWall(V(11.2, 0, 11.2), V(11.2, 0, -11), -Vector3.xAxis)
	for s = -1, 1, 2 do
		-- Steel frame round the corridor mouth, on the wall face, clear of the opening
		box("MouthPost", V(s * 5.58, (FLOOR + CEIL) / 2, 10.85), V(0.66, CEIL - FLOOR, 0.7), TRIM, STEEL, "RZ_PropPaintedSteel")
		box("MouthHazard", V(s * 5.58, FLOOR + 2.4, 10.48), V(0.5, 3.4, 0.05), "9a7a26", STEEL, "RZ_HazardStripes")
		for i = 0, 3 do
			box("MouthBolt", V(s * 5.58, FLOOR + 5.4 + i * 2.4, 10.48), V(0.13, 0.13, 0.08), TRIM)
		end
	end
	box("MouthBeam", V(0, CEIL - 0.45, 11.0), V(22.4, 0.9, 0.44), DARK)

	-- Right of the mouth, the wall that fills half the first view: a drop pipe with its valve, a breaker box and its conduit
	pipe("DropPipe", V(-10.35, CEIL - 1.55, 10.78), V(-10.35, FLOOR, 10.78), 0.5, PAINT)
	for _, y in { -289.5, -293.4, -297.2 } do
		box("DropClamp", V(-10.35, y, 10.94), V(0.74, 0.2, 0.56), TRIM)
	end
	pipe("ValveStem", V(-10.35, -295, 10.6), V(-10.35, -295, 10.1), 0.16, TRIM)
	local wheel = V(-10.35, -295, 10.12)
	for i = 0, 7 do
		local a = i * math.pi / 4
		box("ValveRim", CFrame.new(wheel) * CFrame.Angles(0, 0, a) * CFrame.new(0, 0.48, 0), V(0.42, 0.09, 0.09), "7a2a22")
	end
	for i = 0, 1 do
		box("ValveSpoke", CFrame.new(wheel) * CFrame.Angles(0, 0, i * math.pi / 2), V(0.92, 0.07, 0.07), "7a2a22")
	end
	box("BreakerBox", V(-6.95, -294.1, 10.98), V(1.15, 1.7, 0.42), "46534f", STEEL, "RZ_PropPaintedSteel")
	box("BreakerDoor", V(-6.95, -294.1, 10.74), V(0.95, 1.5, 0.08), "52605b", STEEL, "RZ_PropPaintedSteel")
	box("BreakerLatch", V(-7.32, -294.1, 10.68), V(0.1, 0.34, 0.1), "8b928f")
	box("BreakerPlate", V(-6.85, -293.66, 10.69), V(0.56, 0.24, 0.03), "5a4a20")
	pipe("BreakerConduit", V(-6.95, -293.25, 11.0), V(-6.95, CEIL - 0.6, 11.0), 0.15, TRIM)
	pipe("BreakerConduit", V(-6.7, -294.95, 11.0), V(-6.7, FLOOR + 3.4, 11.0), 0.15, TRIM)

	-- Ceiling: two cross beams and a cable tray, so the lid is not one flat plate
	for _, z in { -5.8, 5.4 } do
		box("CrossBeam", V(0, CEIL - 0.3, z), V(22.4, 0.6, 0.5), DARK)
		box("CrossBeamFlange", V(0, CEIL - 0.62, z), V(22.4, 0.08, 0.86), TRIM)
	end
	for s = -1, 1, 2 do
		box("TrayRail", V(-8.3 + s * 0.45, CEIL - 0.82, 0), V(0.06, 0.24, 22), TRIM)
	end
	for i, x in { -8.55, -8.3, -8.08 } do
		pipe("TrayCable", V(x, CEIL - 0.84, -11), V(x, CEIL - 0.84, 10.9), 0.17, ({ "1a1c1d", "4a221c", "1f2a30" })[i])
	end
	for z = -9, 9, 3 do
		box("TrayRung", V(-8.3, CEIL - 0.94, z), V(0.9, 0.05, 0.14), TRIM)
	end
end

-- First corridor: ribs, skirting and a pipe down both walls, then two lit posts round the writing on the hub pillar at its end
local function corridor(map)
	for s = -1, 1, 2 do
		box("Skirting", V(s * 5.1, FLOOR + 0.2, 19), V(0.2, 0.4, 15.4), DARK)
		pipe("Pipe", V(s * 4.85, CEIL - 1.1, 11.3), V(s * 4.85, CEIL - 1.1, 26.6), 0.42, if s < 0 then PAINT else RUST)
		for _, z in { 15, 26 } do
			box("RibPost", V(s * 5.02, (FLOOR + CEIL) / 2, z), V(0.36, CEIL - FLOOR, 0.6), TRIM, STEEL, "RZ_PropPaintedSteel")
			box("RibFoot", V(s * 4.98, FLOOR + 0.4, z), V(0.46, 0.8, 0.8), DARK)
		end
	end
	for _, z in { 15, 26 } do
		box("RibBeam", V(0, CEIL - 0.22, z), V(10.4, 0.44, 0.6), DARK)
	end
	local pillar
	for _, p in map.Architecture.CentralHub:GetChildren() do
		if p.Name == "HubPillar" and math.abs(p.Position.X) < 3 and (not pillar or p.Position.Z < pillar.Position.Z) then
			pillar = p
		end
	end
	if pillar then
		local z, half = pillar.Position.Z - pillar.Size.Z / 2, pillar.Size.X / 2
		for s = -1, 1, 2 do
			local x = pillar.Position.X + s * (half - 0.22)
			box("PostHousing", V(x, -293, z - 0.08), V(0.44, 9.4, 0.16), DARK)
			box("PostLight", V(x, -293, z - 0.18), V(0.14, 8.8, 0.08), "8c3c12", Enum.Material.Neon)
		end
		box("PostHead", V(pillar.Position.X, -288.2, z - 0.12), V(half * 2, 0.3, 0.24), DARK)
	end
end

local function readouts(map)
	for _, model in map.Interactive.Dampeners:GetChildren() do
		local core = model:FindFirstChild("StatusCore")
		if core then
			local out = -Vector3.zAxis
			screen(core, out, "DAMPENER " .. (model.Name:match("%d+$") or ""), { 0.35, 0.6, 0.9, 0.7, 1, 0.55, 0.8, 0.4, 0.65, 0.3 })
			bezel(core, out, 0.16, true)
		end
	end
	local core = map.Interactive.CoreSystem
	for _, model in core:GetChildren() do
		local panel = model.Name:find("PhasePanel") and model:FindFirstChild("StatusCore")
		if panel then
			-- Read from both sides: players cross the core room in front of and behind the panels
			for s = -1, 1, 2 do
				local out = panel.CFrame.LookVector * s
				screen(panel, out, "PHASE LOCK", { 0.2, 0.45, 0.8, 1, 0.75, 0.35, 0.55, 0.9, 0.5, 0.25 })
				bezel(panel, out, 0.14, false)
			end
		end
	end
	-- Side of the core console: a monitor, a row of keys and the cables that feed the plinth
	local console = core.RZ_PH_CoreConsole:FindFirstChild("core_console", true)
	if console then
		local x, z = console.Position.X + console.Size.X / 2 + 0.06, console.Position.Z
		local lit = box("ConsoleMonitor", V(x, -298, z), V(0.08, 1.05, 1.9), "2f9fb4", Enum.Material.Neon)
		screen(lit, Vector3.xAxis, "CORE OUTPUT", { 0.3, 0.5, 0.45, 0.7, 0.6, 0.85, 1, 0.8, 0.55, 0.4 })
		bezel(lit, Vector3.xAxis, 0.12, true)
		for i = 0, 5 do
			box("ConsoleKey", V(x + 0.05, -298.95, z - 0.75 + i * 0.3), V(0.1, 0.14, 0.2), ({ "b4502c", "8b928f", "8b928f", "c79a3a", "8b928f", "8b928f" })[i + 1])
		end
		for i = 0, 2 do
			local cz = z + 1.5
			pipe("ConsoleCable", V(0.8 + i * 0.32, FLOOR + 0.1, cz), V(1.4 + i * 0.32, FLOOR + 0.1, cz + 4.4), 0.18, ({ "1a1c1d", "4a221c", "1f2a30" })[i + 1])
		end
	end
end

for _, map in { workspace.Map, game.ServerStorage.RZ_Templates.MapTemplate } do
	-- "IT SOUNDS LIKE US" moves off the new rib at z 26 so it reads in full
	local writing = map.Architecture.EnvironmentalStorytelling.Writing_HubNorth
	writing.CFrame = writing.CFrame.Rotation + V(5.12, -293.8, if APPLY then 20.45 else 22)
	local old = map:FindFirstChild("RZ_L6_Dressing", true)
	if old then
		old:Destroy()
	end
	for _, d in map.Interactive:GetDescendants() do
		if d.Name == "RZ_L6_Screen" then
			d:Destroy()
		end
	end
	if APPLY then
		folder = Instance.new("Folder")
		folder.Name = "RZ_L6_Dressing"
		arrival()
		corridor(map)
		readouts(map)
		folder.Parent = map.RZ_PropVisuals
	end
end
return (if APPLY then "applied" else "reverted") .. ", parts " .. parts .. ", readouts " .. screens .. " (both map copies)"
