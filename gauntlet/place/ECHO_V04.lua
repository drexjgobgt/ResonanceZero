-- Echo v04 parts (owner approved the upload): hips and slim hands on the full body, new head and jaw on the capture model.
-- Run in Edit. Needs the inserted meshes in ServerStorage.RZ_Gauntlet.RZ_EchoV04 (assets in gauntlet/assets/echo_v04_assets.json).
-- Old parts are kept in ServerStorage.RZ_Gauntlet.RZ_EchoV04.Old; APPLY = false puts them back. Safe to run twice.
local APPLY = true
local SS, RS = game:GetService("ServerStorage"), game:GetService("ReplicatedStorage")
local box = SS.RZ_Gauntlet.RZ_EchoV04
local old = box:FindFirstChild("Old") or Instance.new("Folder")
old.Name = "Old"
old.Parent = box
local scare = RS.RZ_Shared.ScareModels
local id = function(n) return "rbxassetid://" .. n end
local HIPS = { color = id(126406535833639), normal = id(134435457818460), rough = id(127284082100289) }
local HEAD = { color = id(75731536069376), normal = id(87399360535951), rough = id(98605207952539) }

-- mesh, size, centre from the HRP, own maps
local BODY = {
	echo_pelvis = { "pelvis", Vector3.new(1.2248, 1.3491, 0.6651), Vector3.new(-0.0010, 0.3452, 0.0623), HIPS },
	echo_clawsL = { "claws_l", Vector3.new(0.4638, 1.3764, 0.4746), Vector3.new(1.3669, -1.8846, 0.1179) },
	echo_clawsR = { "claws_r", Vector3.new(0.5070, 1.5419, 0.5736), Vector3.new(-1.3856, -2.2754, 0.0898) },
}
local FACE = {
	echo_head = { "scare_head", Vector3.new(0.9571, 1.2972, 1.1439), Vector3.new(0.0131, 3.4989 + 0.34, -0.8162), HEAD },
	echo_jaw = { "scare_jaw", Vector3.new(0.5344, 0.7006, 0.6123), Vector3.new(0.0014, 3.2209 + 0.34, -1.0431), HEAD },
}
local log = {}
local function swap(model, set, hrpAt)
	for name, spec in set do
		local key = model.Name .. "__" .. name
		local part = model:FindFirstChild(name, true)
		if not part then table.insert(log, key .. " missing") continue end
		local keep = old:FindFirstChild(key)
		if not APPLY then
			if keep then
				part:ApplyMesh(keep)
				part.Size, part.CFrame = keep.Size, keep.CFrame
				part:FindFirstChildOfClass("SurfaceAppearance"):Destroy()
				keep:FindFirstChildOfClass("SurfaceAppearance"):Clone().Parent = part
			end
			continue
		end
		if not keep then
			keep = part:Clone()
			keep.Name = key
			keep.Parent = old
		end
		local mesh = box:FindFirstChild(spec[1]):FindFirstChildWhichIsA("MeshPart", true)
		part:ApplyMesh(mesh)
		part.Size = spec[2]
		part.CFrame = CFrame.new(hrpAt * spec[3]) * keep.CFrame.Rotation
		if spec[4] then
			local look = part:FindFirstChildOfClass("SurfaceAppearance")
			look.ColorMap, look.NormalMap, look.RoughnessMap = spec[4].color, spec[4].normal, spec[4].rough
		end
		table.insert(log, key .. " ok")
	end
end
swap(scare.RZ_ENT_EchoBody, BODY, CFrame.new(0, 5, 0))
swap(SS.RZ_Templates.RZ_PH_Echo, BODY, CFrame.new(0, 5, 0))
swap(scare.RZ_ENT_EchoCapture, { echo_clawsL = BODY.echo_clawsL, echo_clawsR = BODY.echo_clawsR }, CFrame.identity)
swap(scare.RZ_ENT_EchoCapture, FACE, CFrame.identity)
for _, name in { "echo_head", "echo_jaw" } do
	scare.RZ_ENT_EchoCapture[name].RenderFidelity = Enum.RenderFidelity.Precise -- only ever seen from under two studs
end
return table.concat(log, "\n")
