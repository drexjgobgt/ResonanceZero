-- Echo shots at a FIXED stage so best and candidate frame the creature identically.
-- Lives as ServerStorage.RZ_Gauntlet.ShotsEcho; call require(...)(leadSeconds). Returns "name@unixms" lines.
return function(lead)
	local Players = game:GetService("Players")
	local p = Players:GetPlayers()[1]
	local char = p.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	p:SetAttribute("Invulnerable", true)
	local EYE = -294.6
	local echo = workspace.ActiveEntities:FindFirstChildWhichIsA("Model")
	if not echo then return "no echo" end
	local eroot = echo.PrimaryPart or echo:FindFirstChild("HumanoidRootPart")
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	local excl = { workspace:FindFirstChild("ActiveEntities") }
	for _, pl in ipairs(Players:GetPlayers()) do if pl.Character then table.insert(excl, pl.Character) end end
	params.FilterDescendantsInstances = excl
	-- stage: from the hall vista spot find the longest open line, put the Echo 20 studs down it facing back
	local y = echo:GetPivot().Y
	local base = Vector3.new(0, EYE, 160)
	local bestDir, bestD = Vector3.new(0, 0, 1), -1
	for i = 0, 23 do
		local a = i / 24 * math.pi * 2
		local d = Vector3.new(math.cos(a), 0, math.sin(a))
		local hit = workspace:Raycast(base, d * 120, params)
		local dist = if hit then hit.Distance else 120
		if dist > bestD then bestD, bestDir = dist, d end
	end
	local at = base + bestDir * math.min(20, bestD - 3)
	local from = Vector3.new(at.X, EYE, at.Z)
	local stage = CFrame.lookAt(Vector3.new(at.X, y, at.Z), Vector3.new(base.X, y, base.Z))
	if eroot then eroot.Anchored = true end
	echo:PivotTo(stage)
	local function shotFrom(dirLocal, dist)
		local dir = stage:VectorToWorldSpace(dirLocal)
		dir = Vector3.new(dir.X, 0, dir.Z).Unit
		local hit = workspace:Raycast(from, dir * dist, params)
		local d = if hit then math.max(3, hit.Distance - 1) else dist
		return from + dir * d, stage.Position + Vector3.new(0, 2.2, 0)
	end
	local plan = {
		{ "echo_front_far", Vector3.new(0, 0, -1), 16 },
		{ "echo_front_near", Vector3.new(0, 0, -1), 9 },
		{ "echo_side", Vector3.new(0.6, 0, -1), 11 },
	}
	if lead then task.wait(lead) end
	local log = { string.format("open=%.0f", bestD) }
	for _, s in ipairs(plan) do
		echo:PivotTo(stage)
		local camPos, look = shotFrom(s[2], s[3])
		if root then
			root.Anchored = true
			char:PivotTo(CFrame.lookAt(camPos - Vector3.new(0, 1.5, 0), Vector3.new(look.X, camPos.Y - 1.5, look.Z)))
		end
		p:SetAttribute("RZ_Shot", string.format("%f,%f,%f|%f,%f,%f", camPos.X, camPos.Y, camPos.Z, look.X, look.Y, look.Z))
		table.insert(log, s[1] .. "@" .. DateTime.now().UnixTimestampMillis .. string.format(" cam=(%.0f,%.0f,%.0f)", camPos.X, camPos.Y, camPos.Z))
		task.wait(3)
	end
	p:SetAttribute("RZ_Shot", "")
	if root then root.Anchored = false end
	if eroot then eroot.Anchored = false end
	p:SetAttribute("Invulnerable", false)
	return table.concat(log, "\n")
end
