-- Echo-focused shots (SERVER). Pair with: capture_shots.ps1 -Set <name> -Names echo_front_far,echo_front_near,echo_side
-- Camera at player eye height in front of / beside the Echo along its facing, raycast-clamped, looking at its chest.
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
local echo = workspace.ActiveEntities:FindFirstChildWhichIsA("Model")
local function shotFrom(dirLocal: Vector3, dist: number)
	local cf = echo:GetPivot()
	local dir = cf:VectorToWorldSpace(dirLocal)
	dir = Vector3.new(dir.X, 0, dir.Z).Unit
	local from = Vector3.new(cf.X, EYE, cf.Z)
	local hit = workspace:Raycast(from, dir * dist, params)
	local d = if hit then math.max(3, hit.Distance - 1) else dist
	return from + dir * d, cf.Position + Vector3.new(0, 2, 0)
end
local plan = { { Vector3.new(0, 0, -1), 16 }, { Vector3.new(0, 0, -1), 9 }, { Vector3.new(1, 0, -1), 12 } }
local wasAnchored = root and root.Anchored
for _, s in ipairs(plan) do
	local camPos, look = shotFrom(s[1], s[2])
	if root then
		root.Anchored = true
		char:PivotTo(CFrame.lookAt(camPos - Vector3.new(0, 1.5, 0), Vector3.new(look.X, camPos.Y - 1.5, look.Z)))
	end
	p:SetAttribute("RZ_Shot", string.format("%f,%f,%f|%f,%f,%f", camPos.X, camPos.Y, camPos.Z, look.X, look.Y, look.Z))
	task.wait(3)
end
p:SetAttribute("RZ_Shot", "")
if root then root.Anchored = wasAnchored or false end
return "ok"
