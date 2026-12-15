-- Gauntlet shot rig (SERVER side). Paste into execute_luau (Server) AFTER starting
--   capture_shots.ps1 in the background (tool calls run one after another, not in parallel).
-- Shots auto-frame: for each target it casts 24 horizontal rays at eye height and puts the
-- camera in the most open direction, so no shot starts inside a wall.
-- 3 s per shot. The character is anchored at the camera spot so the flashlight points along the view.
local Players = game:GetService("Players")
local p = Players:GetPlayers()[1]
local char = p.Character
local root = char and char:FindFirstChild("HumanoidRootPart")
local EYE = -294.6
local params = RaycastParams.new()
params.FilterType = Enum.RaycastFilterType.Exclude
local excl = { workspace:FindFirstChild("ActiveEntities") }
for _, pl in ipairs(Players:GetPlayers()) do if pl.Character then table.insert(excl, pl.Character) end end
params.FilterDescendantsInstances = excl

local function openDir(from: Vector3, maxD: number): (Vector3, number)
	local bestDir, bestD = Vector3.new(0, 0, 1), -1
	for i = 0, 23 do
		local a = i / 24 * math.pi * 2
		local d = Vector3.new(math.cos(a), 0, math.sin(a))
		local hit = workspace:Raycast(from, d * maxD, params)
		local dist = if hit then hit.Distance else maxD
		if dist > bestD then bestD, bestDir = dist, d end
	end
	return bestDir, bestD
end

-- "object" shots: camera backs away from the target into open space and looks at it
local function objectShot(target: Vector3, back: number)
	local from = Vector3.new(target.X, EYE, target.Z)
	local dir, d = openDir(from, back + 2)
	local cam = from + dir * math.max(2.5, math.min(back, d - 1.2))
	return cam, Vector3.new(target.X, target.Y + 0.6, target.Z)
end
-- "vista" shots: camera stands at a spot and looks down the longest open line
local function vistaShot(at: Vector3)
	local from = Vector3.new(at.X, EYE, at.Z)
	local dir = openDir(from, 120)
	return from, from + dir * 40 + Vector3.new(0, -0.6, 0)
end

local SHOTS = {}
local function add(name, cam, look) table.insert(SHOTS, { name, cam, look }) end
local c1, l1 = vistaShot(Vector3.new(-6, 0, 1)); add("spawn_corridor", c1, l1)
local c2, l2 = objectShot(Vector3.new(-74, -296.75, 74), 9); add("dampener_01", c2, l2)
local c3, l3 = objectShot(Vector3.new(-34, -298.8, 17), 7); add("fuse_01", c3, l3)
local c4, l4 = objectShot(Vector3.new(0, -291, 226), 14); add("core_room", c4, l4)
local c5, l5 = vistaShot(Vector3.new(0, 0, 160)); add("hall_vista", c5, l5)
local echo = workspace:FindFirstChild("ActiveEntities") and workspace.ActiveEntities:FindFirstChildWhichIsA("Model")
if echo then
	local ep = echo:GetPivot().Position
	local c6, l6 = objectShot(ep, 10); add("echo_close", c6, l6 + Vector3.new(0, 1.5, 0))
end

local wasAnchored = root and root.Anchored
local log = {}
for _, s in ipairs(SHOTS) do
	local camPos, look = s[2], s[3]
	table.insert(log, string.format("%s cam=(%.0f,%.0f,%.0f)", s[1], camPos.X, camPos.Y, camPos.Z))
	if root then
		root.Anchored = true
		char:PivotTo(CFrame.lookAt(camPos - Vector3.new(0, 1.5, 0), Vector3.new(look.X, camPos.Y - 1.5, look.Z)))
	end
	p:SetAttribute("RZ_Shot", string.format("%f,%f,%f|%f,%f,%f", camPos.X, camPos.Y, camPos.Z, look.X, look.Y, look.Z))
	task.wait(3)
end
p:SetAttribute("RZ_Shot", "")
if root then root.Anchored = wasAnchored or false end
return table.concat(log, "\n")
