--!strict
-- StarterPlayerScripts.RZ_Client.HorrorAtmosphereController
-- Unified client horror engine:
-- 1) Per-area lighting & reverb/ambience transitions across Sector 0 wings
-- 2) Player Fear/Tension system (darkness, isolation, Echo/Mimic proximity, scares) -> heartbeat, breathing, vignette, flashlight flicker (zero camera sway)
-- 3) Flickering fluorescent tubes + 3D buzz, Echo proximity light-drain, Act 3 red pulse
-- 4) Random 3D positional horror one-shots & periodic silence drops
-- 5) Mimic v2 client tells (uncanny head turn, out-of-sync footsteps) & Twist/Dissolve particle VFX

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))

local AudioController = require(script.Parent:WaitForChild("AudioController"))
local LightingProfiles = require(script.Parent:WaitForChild("LightingProfiles"))
local FlashlightController = require(script.Parent:WaitForChild("FlashlightController"))

local HorrorAtmosphereController = {}

local localPlayer = Players.LocalPlayer
local reduceFlashing = false
local fear = 0
local currentAreaKey = ""
local currentMatchState = ""

-- Fear peripheral vignette (dedicated frame inside OverlayFxGui, never collides with ChaseVignette)
local fearVignetteEdges: { Frame } = {}

-- Cached facility lights for flicker, buzz, Echo drain, additive Beam volumetric shafts, dynamic shadows, and Act 2/3 escalation
type LightEntry = {
	light: Light,
	part: BasePart,
	origBrightness: number,
	origColor: Color3,
	flickers: boolean,
	phaseOffset: number,
	isHorrorLamp: boolean,
	buzzSound: Sound?,
	glow: PointLight?,
	glowOrig: number?,
	bulb: BasePart?,
	bulbColor: Color3?,
	shaftBeams: { Beam }?,
	shaftColorSeq: ColorSequence?,
	shaftEnabled: boolean,
	shaftWasAct3: boolean,
}
local facilityLights: { LightEntry } = {}
local act3ShaftColorSeq = ColorSequence.new(Color3.fromRGB(220, 56, 48))

-- Cached CoreChamber idle red corner blocks / AlarmBeacons (toned down in Act 1/2, full crimson in Act 3; never touches core_orb)
type CoreRedEntry = {
	part: BasePart,
	origColor: Color3,
	light: PointLight?,
	origBrightness: number?,
}
local coreRedEntries: { CoreRedEntry } = {}
local coreRedWasAct3: boolean? = nil

-- Local-only hosts cleaned up on map reload (Core cyan spill + beam air aura, grazing silhouette rim lights)
local localFxHosts: { BasePart } = {}
local coreSpillHost: BasePart? = nil
local coreAuraBeams: { Beam } = {}
local coreAuraEnabled = false

-- Local-only Fuse Cell warm volumetric Beam halos (distance-gated, disabled on low graphics)
type FuseHaloEntry = {
	part: BasePart,
	beams: { Beam },
	enabled: boolean,
}
local fuseHalos: { FuseHaloEntry } = {}

local SHADOW_LAMP_RANGE = 32
local SHADOW_CEILING_RANGE = 22
local coolTubeShaftColorSeq = ColorSequence.new(Color3.fromRGB(148, 188, 224))

-- Mimic v2 client tracking
local trackedMimic: Model? = nil
local mimicNeckMotor: Motor6D? = nil
local mimicNeckOrigC0: CFrame? = nil
local mimicLastState = ""
local mimicStepAccum = 0
local mimicHeadYaw = 0
local mimicRevealParticles: ParticleEmitter? = nil

function HorrorAtmosphereController.SetReduceFlashing(val: boolean)
	reduceFlashing = val
end

function HorrorAtmosphereController.GetFear(): number
	return fear
end

function HorrorAtmosphereController.AddFearSpike(delta: number)
	fear = math.clamp(fear + delta, 0, 1)
	localPlayer:SetAttribute("ClientFear", math.floor(fear * 100 + 0.5))
end

local function isReduced(): boolean
	return reduceFlashing or GuiService.ReducedMotionEnabled
end

local function isPlayerInGameplay(): boolean
	if localPlayer:GetAttribute("InMenu") == true then return false end
	if localPlayer:GetAttribute("Spectating") == true then return false end
	if localPlayer:GetAttribute("InMatch") ~= true then return false end
	if localPlayer:GetAttribute("Alive") ~= true then return false end
	local st = tostring(Shared:GetAttribute("MatchState") or "Lobby")
	return st == "Act1" or st == "Act2" or st == "Act3"
end

local function detectAreaKey(pos: Vector3): string
	if pos.Z > 165 then
		return "Area_Core"
	elseif pos.Z >= 122 then
		return "Area_Archive"
	elseif pos.X < -24 then
		return "Area_Engine"
	elseif pos.X > 24 then
		return "Area_Sonar"
	end
	return "Area_Hub"
end

local function setupFearVignette()
	table.clear(fearVignetteEdges)
	local pg = localPlayer:FindFirstChild("PlayerGui")
	local fxGui = if pg then pg:FindFirstChild("OverlayFxGui") else nil
	if not fxGui then return end

	local old = fxGui:FindFirstChild("FearVignette")
	if old then old:Destroy() end

	local container = Instance.new("Frame")
	container.Name = "FearVignette"
	container.Size = UDim2.fromScale(1, 1)
	container.BackgroundTransparency = 1
	container.Active = false
	container.Interactable = false
	container.ZIndex = 1
	container.Parent = fxGui

	local specs = {
		{ name = "FearTop", pos = UDim2.fromScale(0, 0), size = UDim2.fromScale(1, 0.24), rot = 90 },
		{ name = "FearBottom", pos = UDim2.fromScale(0, 0.76), size = UDim2.fromScale(1, 0.24), rot = 270 },
		{ name = "FearLeft", pos = UDim2.fromScale(0, 0), size = UDim2.fromScale(0.20, 1), rot = 0 },
		{ name = "FearRight", pos = UDim2.fromScale(0.80, 0), size = UDim2.fromScale(0.20, 1), rot = 180 },
	}
	for _, s in ipairs(specs) do
		local f = Instance.new("Frame")
		f.Name = s.name
		f.Position = s.pos
		f.Size = s.size
		f.BorderSizePixel = 0
		f.BackgroundColor3 = Color3.fromRGB(5, 6, 8)
		f.BackgroundTransparency = 1
		f.Active = false
		f.Interactable = false
		f.ZIndex = 1
		f.Parent = container

		local grad = Instance.new("UIGradient")
		grad.Rotation = s.rot
		grad.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 0.0),
			NumberSequenceKeypoint.new(0.50, 0.60),
			NumberSequenceKeypoint.new(1, 1.0),
		})
		grad.Parent = f
		table.insert(fearVignetteEdges, f)
	end
end

local function isInteractiveGuiHost(inst: Instance): boolean
	local n = string.lower(inst.Name)
	return string.find(n, "screen", 1, true) ~= nil
		or string.find(n, "monitor", 1, true) ~= nil
		or string.find(n, "display", 1, true) ~= nil
		or string.find(n, "terminal", 1, true) ~= nil
		or string.find(n, "console", 1, true) ~= nil
		or string.find(n, "status", 1, true) ~= nil
		or string.find(n, "tuner", 1, true) ~= nil
end

local function isBacklitSign(sg: SurfaceGui): boolean
	local host = sg.Parent
	if host then
		local hn = string.lower(host.Name)
		if string.find(hn, "exit", 1, true) ~= nil
			or string.find(hn, "sublevel", 1, true) ~= nil
			or string.find(hn, "sub_level", 1, true) ~= nil
			or string.find(hn, "deck", 1, true) ~= nil
			or string.find(hn, "backlit", 1, true) ~= nil
		then
			return true
		end
	end
	for _, d in ipairs(sg:GetDescendants()) do
		if d:IsA("TextLabel") then
			local txt = string.upper(d.Text)
			if string.find(txt, "SUB-LEVEL", 1, true) ~= nil
				or string.find(txt, "EMERGENCY EXIT", 1, true) ~= nil
				or txt == "EXIT"
			then
				return true
			end
		end
	end
	return false
end

local function isSignOrPosterDecal(decal: Decal, expansionFolder: Instance?, storytellingFolder: Instance?): boolean
	if expansionFolder and decal:IsDescendantOf(expansionFolder) then
		return true
	end
	if storytellingFolder and decal:IsDescendantOf(storytellingFolder) then
		return true
	end
	local pn = if decal.Parent then string.lower(decal.Parent.Name) else ""
	local dn = string.lower(decal.Name)
	local combined = pn .. " " .. dn
	-- Never dim dark blood, rust, grime or claw decals
	if string.find(combined, "blood", 1, true) ~= nil
		or string.find(combined, "grime", 1, true) ~= nil
		or string.find(combined, "rust", 1, true) ~= nil
		or string.find(combined, "scratch", 1, true) ~= nil
	then
		return false
	end
	return string.find(combined, "poster", 1, true) ~= nil
		or string.find(combined, "sign", 1, true) ~= nil
		or string.find(combined, "warn", 1, true) ~= nil
		or string.find(combined, "notice", 1, true) ~= nil
		or string.find(combined, "stencil", 1, true) ~= nil
		or string.find(combined, "noise", 1, true) ~= nil
		or string.find(combined, "hazard", 1, true) ~= nil
		or string.find(combined, "protocol", 1, true) ~= nil
		or string.find(combined, "writing", 1, true) ~= nil
		or string.find(combined, "label", 1, true) ~= nil
		or string.find(combined, "board", 1, true) ~= nil
		or string.find(combined, "paper", 1, true) ~= nil
end

local function isInsideNamedAncestor(inst: Instance, needle: string): boolean
	local cur: Instance? = inst
	while cur and cur ~= workspace do
		if string.find(string.lower(cur.Name), needle, 1, true) ~= nil then
			return true
		end
		cur = cur.Parent
	end
	return false
end

local function tuneWallSignsAndPosters(mapFolder: Instance)
	local interactiveFolder = mapFolder:FindFirstChild("Interactive")
	local lampsFolder = mapFolder:FindFirstChild("HorrorLamps")
	local archFolder = mapFolder:FindFirstChild("Architecture")
	local coreChamber = if archFolder then archFolder:FindFirstChild("CoreChamber") else nil
	local expansionFolder = mapFolder:FindFirstChild("RZ_DecalsExpansion")
	local storytellingFolder = if archFolder then archFolder:FindFirstChild("EnvironmentalStorytelling") else nil

	for _, desc in ipairs(mapFolder:GetDescendants()) do
		if interactiveFolder and desc:IsDescendantOf(interactiveFolder) then continue end
		if lampsFolder and desc:IsDescendantOf(lampsFolder) then continue end

		if desc:IsA("SurfaceGui") then
			local host = desc.Parent
			if host and isInteractiveGuiHost(host) then continue end

			local rawB = tonumber(desc:GetAttribute("RZ_OrigGuiBrightness"))
			if not rawB then
				rawB = desc.Brightness
				desc:SetAttribute("RZ_OrigGuiBrightness", rawB)
			end
			local rawLI = tonumber(desc:GetAttribute("RZ_OrigGuiLightInf"))
			if not rawLI then
				rawLI = desc.LightInfluence
				desc:SetAttribute("RZ_OrigGuiLightInf", rawLI)
			end

			if isBacklitSign(desc) then
				-- Real backlit signs (e.g. SUB-LEVEL ZERO): less self-illumination + faint matching red spill onto ceiling
				desc.Brightness = math.min(rawB :: number, 0.56)
				desc.LightInfluence = math.max(rawLI :: number, 0.42)
				if host and host:IsA("BasePart") and not host:FindFirstChild("RZ_SignSpill") then
					local spill = Instance.new("PointLight")
					spill.Name = "RZ_SignSpill"
					spill.Color = Color3.fromRGB(205, 48, 44)
					spill.Brightness = 0.75
					spill.Range = 10
					spill.Shadows = false
					spill.Parent = host
				end
			else
				-- Painted graffiti and non-backlit wall signs obey room lighting and fall cleanly into shadow
				desc.LightInfluence = 1.0
				desc.Brightness = math.min(rawB :: number, 0.36)
				for _, ui in ipairs(desc:GetDescendants()) do
					if (ui:IsA("Frame") or ui:IsA("ImageLabel")) and ui.BackgroundTransparency < 0.85 then
						local bg = ui.BackgroundColor3
						if bg.R > 0.80 and bg.G > 0.80 and bg.B > 0.80 then
							ui.BackgroundColor3 = Color3.fromRGB(148, 154, 160)
						end
					end
				end
			end
		elseif desc:IsA("Decal") and desc.Parent and desc.Parent:IsA("BasePart") then
			local parentSize = desc.Parent.Size
			if isSignOrPosterDecal(desc, expansionFolder, storytellingFolder) or parentSize.Magnitude < 14 then
				local dn = string.lower(desc.Name)
				local pn = string.lower(desc.Parent.Name)
				local skipDark = string.find(dn .. " " .. pn, "blood", 1, true) ~= nil
					or string.find(dn .. " " .. pn, "grime", 1, true) ~= nil
					or string.find(dn .. " " .. pn, "rust", 1, true) ~= nil
					or string.find(dn .. " " .. pn, "scratch", 1, true) ~= nil
				if not skipDark then
					local rawColAttr = desc:GetAttribute("RZ_OrigDecalColor")
					local rawCol: Color3 = if typeof(rawColAttr) == "Color3" then rawColAttr else desc.Color3
					if typeof(rawColAttr) ~= "Color3" then
						desc:SetAttribute("RZ_OrigDecalColor", rawCol)
					end
					if rawCol.R > 0.82 and rawCol.G > 0.82 and rawCol.B > 0.82 then
						desc.Color3 = Color3.fromRGB(132, 138, 144)
					end
				end
			end
		elseif desc:IsA("BasePart") then
			-- Dim bright tabletop trays & white clutter (especially NW Workshop 02) so Fuse Cell stays the focal point
			if desc.Material ~= Enum.Material.Neon and desc.Name ~= "CeilingLight" then
				if coreChamber and desc:IsDescendantOf(coreChamber) then continue end
				local ln = string.lower(desc.Name)
				local isArchSlab = string.find(ln, "wall", 1, true) ~= nil
					or string.find(ln, "floor", 1, true) ~= nil
					or string.find(ln, "ceil", 1, true) ~= nil
				if isArchSlab then continue end

				local sz = desc.Size
				local inWorkshop = isInsideNamedAncestor(desc, "workshop")
				if sz.Magnitude < 10 and sz.Y < 2.2 then
					local rawPropColAttr = desc:GetAttribute("RZ_OrigPropColor")
					local rawPropCol: Color3 = if typeof(rawPropColAttr) == "Color3" then rawPropColAttr else desc.Color
					if typeof(rawPropColAttr) ~= "Color3" then
						desc:SetAttribute("RZ_OrigPropColor", rawPropCol)
					end
					local thresh = if inWorkshop then 0.56 else 0.76
					if rawPropCol.R > thresh and rawPropCol.G > thresh and rawPropCol.B > thresh then
						desc.Color = if inWorkshop then Color3.fromRGB(104, 110, 114) else Color3.fromRGB(132, 138, 144)
					end
				end
			end
		end
	end
end

type BeamLayerSpec = {
	w0: number,
	w1: number,
	t0: number,
	tPeak: number,
	tMid: number,
}

local PENDANT_SHAFT_LAYERS: { BeamLayerSpec } = {
	{ w0 = 1.5, w1 = 6.8, t0 = 0.970, tPeak = 0.965, tMid = 0.985 },
	{ w0 = 1.1, w1 = 5.0, t0 = 0.960, tPeak = 0.955, tMid = 0.978 },
	{ w0 = 0.75, w1 = 3.4, t0 = 0.945, tPeak = 0.940, tMid = 0.970 },
	{ w0 = 0.45, w1 = 2.0, t0 = 0.930, tPeak = 0.925, tMid = 0.960 },
}

local TUBE_SHAFT_LAYERS: { BeamLayerSpec } = {
	{ w0 = 2.6, w1 = 6.4, t0 = 0.975, tPeak = 0.970, tMid = 0.988 },
	{ w0 = 1.8, w1 = 4.6, t0 = 0.960, tPeak = 0.955, tMid = 0.980 },
	{ w0 = 1.1, w1 = 2.8, t0 = 0.945, tPeak = 0.940, tMid = 0.972 },
}

local function ensureAttachment(parentPart: BasePart, name: string, localPos: Vector3): Attachment
	local ex = parentPart:FindFirstChild(name)
	if ex and ex:IsA("Attachment") then
		ex.Position = localPos
		return ex
	end
	local att = Instance.new("Attachment")
	att.Name = name
	att.Position = localPos
	att.Parent = parentPart
	return att
end

local function ensureLayeredBeamShaft(
	hostPart: BasePart,
	prefix: string,
	topPos: Vector3,
	botPos: Vector3,
	colorSeq: ColorSequence,
	layers: { BeamLayerSpec }
): { Beam }
	local attTop = ensureAttachment(hostPart, prefix .. "_TopAtt", topPos)
	local attBot = ensureAttachment(hostPart, prefix .. "_BotAtt", botPos)
	local out: { Beam } = {}

	for i, spec in ipairs(layers) do
		local bName = prefix .. "_" .. tostring(i)
		local existing = hostPart:FindFirstChild(bName)
		local b: Beam
		if existing and existing:IsA("Beam") then
			b = existing
		else
			b = Instance.new("Beam")
			b.Name = bName
			b.Parent = hostPart
		end
		b.Attachment0 = attTop
		b.Attachment1 = attBot
		b.FaceCamera = true
		b.LightEmission = 1
		b.LightInfluence = 0
		b.Segments = 1
		b.Texture = ""
		b.Width0 = spec.w0
		b.Width1 = spec.w1
		b.Color = colorSeq
		b.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, spec.t0),
			NumberSequenceKeypoint.new(0.18, spec.tPeak),
			NumberSequenceKeypoint.new(0.60, spec.tMid),
			NumberSequenceKeypoint.new(1, 1),
		})
		b.Enabled = false
		table.insert(out, b)
	end

	return out
end

local function ensureCrossedAuraBeams(hostPart: BasePart, prefix: string, radius: number, colorSeq: ColorSequence, peakTrans: number): { Beam }
	local out: { Beam } = {}
	local axes = {
		{ a = Vector3.new(0, radius, 0), b = Vector3.new(0, -radius, 0), tag = "V" },
		{ a = Vector3.new(-radius, 0, 0), b = Vector3.new(radius, 0, 0), tag = "H" },
	}
	for _, ax in ipairs(axes) do
		local attA = ensureAttachment(hostPart, prefix .. "_" .. ax.tag .. "A", ax.a)
		local attB = ensureAttachment(hostPart, prefix .. "_" .. ax.tag .. "B", ax.b)
		local bName = prefix .. "_" .. ax.tag
		local existing = hostPart:FindFirstChild(bName)
		local b: Beam
		if existing and existing:IsA("Beam") then
			b = existing
		else
			b = Instance.new("Beam")
			b.Name = bName
			b.Parent = hostPart
		end
		b.Attachment0 = attA
		b.Attachment1 = attB
		b.FaceCamera = true
		b.LightEmission = 1
		b.LightInfluence = 0
		b.Segments = 1
		b.Texture = ""
		b.Width0 = radius * 1.45
		b.Width1 = radius * 1.45
		b.Color = colorSeq
		b.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.32, peakTrans),
			NumberSequenceKeypoint.new(0.68, peakTrans),
			NumberSequenceKeypoint.new(1, 1),
		})
		b.Enabled = false
		table.insert(out, b)
	end
	return out
end

local function spawnLocalFxHost(name: string, worldPos: Vector3): BasePart?
	local cam = workspace.CurrentCamera
	if not cam then return nil end
	local host = Instance.new("Part")
	host.Name = name
	host.Anchored = true
	host.CanCollide = false
	host.CanQuery = false
	host.CanTouch = false
	host.CastShadow = false
	host.Transparency = 1
	host.Size = Vector3.new(1, 1, 1)
	host.CFrame = CFrame.new(worldPos)
	host.Parent = cam
	table.insert(localFxHosts, host)
	return host
end

local function boostFuseCellLanterns(mapFolder: Instance)
	table.clear(fuseHalos)
	local inter = mapFolder:FindFirstChild("Interactive")
	local fuses = if inter then inter:FindFirstChild("FuseCells") else nil
	if not fuses then return end

	local fuseColorSeq = ColorSequence.new(Color3.fromRGB(255, 166, 74))
	for _, cell in ipairs(fuses:GetChildren()) do
		local host: BasePart? = nil
		if cell:IsA("Model") then
			host = cell.PrimaryPart or cell:FindFirstChildWhichIsA("BasePart", true)
		elseif cell:IsA("BasePart") then
			host = cell
		end
		if not host then continue end

		local existing = host:FindFirstChild("RZ_FuseWarmGlow")
		if existing and existing:IsA("PointLight") then
			existing.Brightness = 3.8
			existing.Range = 17
			existing.Color = Color3.fromRGB(255, 162, 68)
		else
			local pl = Instance.new("PointLight")
			pl.Name = "RZ_FuseWarmGlow"
			pl.Color = Color3.fromRGB(255, 162, 68)
			pl.Brightness = 3.8
			pl.Range = 17
			pl.Shadows = false
			pl.Parent = host
		end

		local haloBeams = ensureCrossedAuraBeams(host, "RZ_FuseAura", 2.2, fuseColorSeq, 0.935)
		table.insert(fuseHalos, {
			part = host,
			beams = haloBeams,
			enabled = false,
		})
	end
end

local function setupCoreCyanSpill(mapFolder: Instance)
	table.clear(coreAuraBeams)
	coreSpillHost = nil
	coreAuraEnabled = false

	-- Read-only lookup of core_orb world position; never modifies core_orb itself
	local orbPos: Vector3? = nil
	for _, desc in ipairs(mapFolder:GetDescendants()) do
		if desc:IsA("BasePart") and string.find(string.lower(desc.Name), "core_orb", 1, true) ~= nil then
			orbPos = desc.Position
			break
		end
	end
	if not orbPos then return end

	local host = spawnLocalFxHost("RZ_CoreCyanSpillHost", orbPos)
	if not host then return end

	local spill = Instance.new("PointLight")
	spill.Name = "RZ_CoreCyanSpill"
	spill.Color = Color3.fromRGB(72, 214, 240)
	spill.Brightness = 2.6
	spill.Range = 26
	spill.Shadows = false
	spill.Parent = host

	-- Soft 2-axis additive cyan air aura around the ForceField orb (deterministic on Frame 1)
	coreAuraBeams = ensureCrossedAuraBeams(host, "RZ_CoreCyanAura", 5.5, ColorSequence.new(Color3.fromRGB(68, 206, 238)), 0.915)
	coreSpillHost = host
end

local function setupSilhouetteRimLights(mapFolder: Instance)
	-- Faint grazing cool-steel rim lights in Engine Room (01 dampener & dark side walls) and Archive Room (04 left shelving & right cabinet)
	local inter = mapFolder:FindFirstChild("Interactive")
	local dampeners = if inter then inter:FindFirstChild("Dampeners") else nil
	if not dampeners then return end

	local rimCol = Color3.fromRGB(108, 152, 188)
	for _, dModel in ipairs(dampeners:GetChildren()) do
		local dPart: BasePart? = nil
		if dModel:IsA("Model") then
			dPart = dModel.PrimaryPart or dModel:FindFirstChildWhichIsA("BasePart", true)
		elseif dModel:IsA("BasePart") then
			dPart = dModel
		end
		if not dPart then continue end

		local p = dPart.Position
		-- Engine Dampener #1 (01) and Archive Dampener (04): subtle upper-side grazing rim so dark walls/shelves/housing never crush to #000
		local isEngine = p.X < -24 and p.Z < 120
		local isArchive = p.Z >= 122 and p.Z <= 165
		if isEngine or isArchive then
			local offset = if isEngine then Vector3.new(-7.5, 4.5, 5.0) else Vector3.new(-9.0, 4.5, -2.0)
			local host = spawnLocalFxHost("RZ_RimHost_" .. dModel.Name, p + offset)
			if host then
				local rim = Instance.new("PointLight")
				rim.Name = "RZ_GrazingRim"
				rim.Color = rimCol
				rim.Brightness = if isEngine then 0.72 else 0.78
				rim.Range = 22
				rim.Shadows = false
				rim.Parent = host
			end
		end
	end
end

local function bindCoreRedAccents(coreChamber: Instance?)
	table.clear(coreRedEntries)
	coreRedWasAct3 = nil
	if not coreChamber then return end

	local addedBounceCount = 0
	for _, desc in ipairs(coreChamber:GetDescendants()) do
		if not desc:IsA("BasePart") then continue end
		local ln = string.lower(desc.Name)
		-- Never touch core_orb or any core sphere part (owned by map)
		if string.find(ln, "core_orb", 1, true) ~= nil or string.find(ln, "orb", 1, true) ~= nil then
			continue
		end
		local isRedNeon = desc.Material == Enum.Material.Neon and desc.Color.R > 0.78 and desc.Color.G < 0.30 and desc.Color.B < 0.30
		local isBeacon = desc.Name == "AlarmBeacon"
		if isBeacon or isRedNeon then
			local rawColAttr = desc:GetAttribute("RZ_OrigCoreRedColor")
			local rawCol: Color3 = if typeof(rawColAttr) == "Color3" then rawColAttr else desc.Color
			if typeof(rawColAttr) ~= "Color3" then
				desc:SetAttribute("RZ_OrigCoreRedColor", rawCol)
			end
			local pl = desc:FindFirstChildOfClass("PointLight")
			if not pl and isRedNeon and addedBounceCount < 4 then
				-- Colour-matched crimson local bounce onto adjacent rusted metal & floor plates
				local bounce = Instance.new("PointLight")
				bounce.Name = "RZ_CoreRedBounce"
				bounce.Color = Color3.fromRGB(215, 36, 32)
				bounce.Brightness = 1.35
				bounce.Range = 14
				bounce.Shadows = false
				bounce.Parent = desc
				pl = bounce
				addedBounceCount += 1
			end
			local rawPlB: number? = nil
			if pl then
				local bAttr = tonumber(pl:GetAttribute("RZ_OrigCoreRedB"))
				if not bAttr then
					bAttr = pl.Brightness
					pl:SetAttribute("RZ_OrigCoreRedB", bAttr)
				end
				rawPlB = bAttr
			end
			table.insert(coreRedEntries, {
				part = desc,
				origColor = rawCol,
				light = pl,
				origBrightness = rawPlB,
			})
		end
	end
end

local function syncCoreRedAccents(isAct3: boolean)
	if coreRedWasAct3 == isAct3 then return end
	coreRedWasAct3 = isAct3
	for _, item in ipairs(coreRedEntries) do
		if not item.part.Parent then continue end
		if isAct3 then
			item.part.Color = item.origColor
			if item.light and item.light.Parent and item.origBrightness then
				item.light.Brightness = item.origBrightness
			end
		else
			-- Restrained deep crimson surface in Act 1/2 while keeping local crimson bounce onto floor & metal
			item.part.Color = item.origColor:Lerp(Color3.fromRGB(168, 42, 42), 0.65)
			if item.light and item.light.Parent and item.origBrightness then
				if item.light.Name == "RZ_CoreRedBounce" then
					item.light.Brightness = 1.35
				else
					item.light.Brightness = math.clamp(item.origBrightness * 0.55, 0.85, 1.35)
				end
			end
		end
	end
end

local function setBeamListEnabled(beams: { Beam }?, enabled: boolean)
	if not beams then return end
	for _, b in ipairs(beams) do
		if b.Parent then
			b.Enabled = enabled
		end
	end
end

local function setBeamListColor(beams: { Beam }?, cseq: ColorSequence)
	if not beams then return end
	for _, b in ipairs(beams) do
		if b.Parent then
			b.Color = cseq
		end
	end
end

local function clearFacilityLights()
	for _, entry in ipairs(facilityLights) do
		if entry.buzzSound and entry.buzzSound.Parent then
			entry.buzzSound:Stop()
			entry.buzzSound:Destroy()
		end
		setBeamListEnabled(entry.shaftBeams, false)
	end
	table.clear(facilityLights)
	table.clear(coreRedEntries)
	coreRedWasAct3 = nil
	for _, fh in ipairs(fuseHalos) do
		setBeamListEnabled(fh.beams, false)
	end
	table.clear(fuseHalos)
	for _, host in ipairs(localFxHosts) do
		if host.Parent then
			host:Destroy()
		end
	end
	table.clear(localFxHosts)
	table.clear(coreAuraBeams)
	coreSpillHost = nil
	coreAuraEnabled = false
end

local function bindMapLights(mapFolder: Instance)
	clearFacilityLights()
	local arch = mapFolder:FindFirstChild("Architecture")
	if not arch then return end

	tuneWallSignsAndPosters(mapFolder)
	boostFuseCellLanterns(mapFolder)
	setupCoreCyanSpill(mapFolder)
	setupSilhouetteRimLights(mapFolder)

	local coreChamber = arch:FindFirstChild("CoreChamber")
	bindCoreRedAccents(coreChamber)
	syncCoreRedAccents(tostring(Shared:GetAttribute("MatchState") or "Act1") == "Act3")

	local soundService = game:GetService("SoundService")
	local audioFolder = soundService:FindFirstChild("RZ_Audio")
	local buzzTpl = if audioFolder then audioFolder:FindFirstChild("FluorescentBuzz") else nil

	-- Pass 1: Seat blown white/cyan Neon ceiling panels & wall light bars (00, 04) darker (non-white steel tint)
	-- and project directional SpotLight pools + cool Beam shafts from horizontal ceiling slabs (never touches CoreChamber or warm 01 sconces)
	local handledFixtures: { [BasePart]: boolean } = {}
	local idx = 0
	for _, desc in ipairs(arch:GetDescendants()) do
		if not (desc:IsA("BasePart") and desc.Material == Enum.Material.Neon) then continue end
		if desc.Name == "AlarmBeacon" then continue end
		if coreChamber and desc:IsDescendantOf(coreChamber) then continue end
		local rawPartColAttr = desc:GetAttribute("RZ_OrigPartColor")
		local rawPartCol: Color3 = if typeof(rawPartColAttr) == "Color3" then rawPartColAttr else desc.Color
		if typeof(rawPartColAttr) ~= "Color3" then
			desc:SetAttribute("RZ_OrigPartColor", rawPartCol)
		end
		local isRed = rawPartCol.R > 0.75 and rawPartCol.G < 0.45
		local isWarm = (not isRed) and (rawPartCol.R - rawPartCol.B) > 0.08
		local avgLuma = (rawPartCol.R + rawPartCol.G + rawPartCol.B) / 3
		if (not isRed) and (not isWarm) and avgLuma > 0.62 then
			-- Seat blown white/cyan emissive bar darker in a muted non-white steel-blue tint
			desc.Color = Color3.fromRGB(146, 168, 182)
			local inWorkshop = isInsideNamedAncestor(desc, "workshop")
			local isHorizontalSlab = desc.Size.Y <= math.max(desc.Size.X, desc.Size.Z) * 0.75
			if isHorizontalSlab then
				-- Dim any broad omnidirectional PointLight/SurfaceLight inside this slab and let a downward SpotLight project the pool
				for _, child in ipairs(desc:GetChildren()) do
					if child:IsA("PointLight") or child:IsA("SurfaceLight") then
						local rb = tonumber(child:GetAttribute("RZ_OrigBrightness"))
						if not rb then
							rb = child.Brightness
							child:SetAttribute("RZ_OrigBrightness", rb)
						end
						child.Brightness = math.clamp((rb :: number) * (if inWorkshop then 0.25 else 0.36), 0.18, 0.55)
					end
				end

				local spot = desc:FindFirstChild("RZ_FixturePool")
				local poolSpot: SpotLight
				if spot and spot:IsA("SpotLight") then
					poolSpot = spot
				else
					poolSpot = Instance.new("SpotLight")
					poolSpot.Name = "RZ_FixturePool"
					poolSpot.Face = Enum.NormalId.Bottom
					poolSpot.Parent = desc
				end
				local poolB = if inWorkshop then 1.05 else 1.85
				poolSpot.Brightness = poolB
				poolSpot.Angle = 76
				poolSpot.Range = if inWorkshop then 18 else 24
				poolSpot.Color = Color3.fromRGB(192, 214, 232)
				poolSpot.Shadows = false

				local localDown = desc.CFrame:VectorToObjectSpace(Vector3.new(0, -1, 0))
				local tubeShaft = ensureLayeredBeamShaft(
					desc,
					"RZ_TubeShaft",
					localDown * 0.15,
					localDown * 5.8,
					coolTubeShaftColorSeq,
					TUBE_SHAFT_LAYERS
				)
				idx += 1
				handledFixtures[desc] = true
				table.insert(facilityLights, {
					light = poolSpot,
					part = desc,
					origBrightness = poolB,
					origColor = poolSpot.Color,
					flickers = (not inWorkshop) and (idx % 4 == 0),
					phaseOffset = idx * 1.73,
					isHorrorLamp = false,
					buzzSound = nil,
					shaftBeams = tubeShaft,
					shaftColorSeq = coolTubeShaftColorSeq,
					shaftEnabled = false,
					shaftWasAct3 = false,
				})
			end
		end
	end

	-- Pass 2: Remaining Architecture lights (protect warm 01 sconces; tighten Workshop 02 & broad fills)
	for _, desc in ipairs(arch:GetDescendants()) do
		if desc:IsA("SurfaceLight") and desc.Parent and desc.Parent:IsA("BasePart") then
			if desc.Parent.Name == "AlarmBeacon" or handledFixtures[desc.Parent] then continue end
			local rawSB = tonumber(desc:GetAttribute("RZ_OrigBrightness"))
			if not rawSB then
				rawSB = desc.Brightness
				desc:SetAttribute("RZ_OrigBrightness", rawSB)
			end
			local mul = if isInsideNamedAncestor(desc.Parent, "workshop") then 0.34 else 0.58
			desc.Brightness = math.clamp((rawSB :: number) * mul, 0.25, 0.95)
			continue
		end

		if desc:IsA("PointLight") and desc.Parent and desc.Parent:IsA("BasePart") then
			if desc.Parent.Name == "AlarmBeacon" then continue end
			if desc.Name == "RZ_CoreRedBounce" or desc.Name == "RZ_SignSpill" then continue end
			if handledFixtures[desc.Parent] then continue end
			if desc.Parent:IsDescendantOf(arch:FindFirstChild("LiftArrival") or arch) and desc.Parent.Name ~= "CeilingLight" then
				continue
			end
			idx += 1

			local rawB = tonumber(desc:GetAttribute("RZ_OrigBrightness"))
			if not rawB then
				rawB = desc.Brightness
				desc:SetAttribute("RZ_OrigBrightness", rawB)
			end
			local rawColAttr = desc:GetAttribute("RZ_OrigColor")
			local rawCol: Color3 = if typeof(rawColAttr) == "Color3" then rawColAttr else desc.Color
			if typeof(rawColAttr) ~= "Color3" then
				desc:SetAttribute("RZ_OrigColor", rawCol)
			end
			local rawRange = tonumber(desc:GetAttribute("RZ_OrigRange"))
			if not rawRange then
				rawRange = desc.Range
				desc:SetAttribute("RZ_OrigRange", rawRange)
			end

			local hostPart = desc.Parent
			local isRed = rawCol.R > 0.75 and rawCol.G < 0.45
			local isWarmPractical = (not isRed) and (rawCol.R - rawCol.B) > 0.10
			local isCeilingTube = hostPart.Name == "CeilingLight"
			local inWorkshop = isInsideNamedAncestor(hostPart, "workshop")

			-- Protect warm bulkhead sconces (01); cut flat fill inside Workshop (02) and broad CeilingLights
			local tunedOrig: number
			local flickers: boolean
			if inWorkshop and not isWarmPractical then
				tunedOrig = math.clamp((rawB :: number) * 0.34, 0.26, 0.65)
				if (rawRange :: number) > 18 then
					desc.Range = 18
				end
				flickers = false
			elseif isCeilingTube and not isWarmPractical then
				tunedOrig = math.clamp((rawB :: number) * 0.58, 0.40, 1.0)
				if (rawRange :: number) > 22 then
					desc.Range = 22
				end
				flickers = (idx % 3 == 0)
			else
				tunedOrig = math.clamp((rawB :: number) * 1.08, 0.90, 2.3)
				flickers = false
			end
			desc.Brightness = tunedOrig

			local tunedCol: Color3 = if isRed
				then rawCol
				elseif isWarmPractical then rawCol:Lerp(Color3.fromRGB(255, 184, 114), 0.38)
				else rawCol:Lerp(Color3.fromRGB(196, 218, 234), 0.50)
			desc.Color = tunedCol

			local buzz: Sound? = nil
			if flickers and buzzTpl and buzzTpl:IsA("Sound") and buzzTpl.SoundId ~= "" and (idx % 6 == 0) then
				local s = buzzTpl:Clone()
				s.Name = "RZ_FluorescentBuzz"
				s.Looped = true
				s.RollOffMode = Enum.RollOffMode.InverseTapered
				s.RollOffMinDistance = 4
				s.RollOffMaxDistance = 26
				s.Volume = 0.16
				s.PlaybackSpeed = 0.94 + (idx % 5) * 0.03
				s.Parent = hostPart
				s:Play()
				buzz = s
			end

			table.insert(facilityLights, {
				light = desc,
				part = hostPart,
				origBrightness = tunedOrig,
				origColor = tunedCol,
				flickers = flickers,
				phaseOffset = idx * 1.73,
				isHorrorLamp = false,
				buzzSound = buzz,
				shaftEnabled = false,
				shaftWasAct3 = false,
			})
		end
	end

	-- Pass 3: RZ_PRP_HorrorLamp_01 pendants (Map.HorrorLamps): strong downward warm amber SpotLight pools + 4-layer concentric Beam shafts
	local lamps = mapFolder:FindFirstChild("HorrorLamps")
	if lamps then
		for _, lamp in ipairs(lamps:GetChildren()) do
			local bulb = lamp:FindFirstChild("Bulb")
			local spot = if bulb then bulb:FindFirstChild("LampLight") else nil
			if not (bulb and bulb:IsA("BasePart") and spot and spot:IsA("Light")) then continue end
			if lamp:GetAttribute("LampMode") == "Dead" then continue end
			idx += 1

			local rawSpotB = tonumber(spot:GetAttribute("RZ_OrigBrightness"))
			if not rawSpotB then
				rawSpotB = spot.Brightness
				spot:SetAttribute("RZ_OrigBrightness", rawSpotB)
			end
			local rawSpotColAttr = spot:GetAttribute("RZ_OrigColor")
			local rawSpotCol: Color3 = if typeof(rawSpotColAttr) == "Color3" then rawSpotColAttr else spot.Color
			if typeof(rawSpotColAttr) ~= "Color3" then
				spot:SetAttribute("RZ_OrigColor", rawSpotCol)
			end

			local isSpecialCol = (rawSpotCol.R > 0.78 and rawSpotCol.G < 0.38) or (rawSpotCol.B > 0.75 and rawSpotCol.R < 0.45)
			-- Strong warm downward pool sculpting floor, dampeners, and nearby walls
			local tunedSpotB = math.clamp((rawSpotB :: number) * 2.2, 2.8, 5.4)
			local tunedSpotCol = if isSpecialCol
				then rawSpotCol
				else rawSpotCol:Lerp(Color3.fromRGB(255, 162, 82), 0.88)
			spot.Brightness = tunedSpotB
			spot.Color = tunedSpotCol
			if spot:IsA("SpotLight") then
				local rawSpotRange = tonumber(spot:GetAttribute("RZ_OrigRange"))
				if not rawSpotRange then
					rawSpotRange = spot.Range
					spot:SetAttribute("RZ_OrigRange", rawSpotRange)
				end
				spot.Range = math.clamp((rawSpotRange :: number) * 1.15, 26, 36)
				spot.Angle = math.clamp(spot.Angle, 56, 74)
			end

			local glow = bulb:FindFirstChild("LampGlow")
			local glowLight: PointLight? = if glow and glow:IsA("PointLight") then glow else nil
			local tunedGlowB: number? = nil
			if glowLight then
				local rawGlowB = tonumber(glowLight:GetAttribute("RZ_OrigBrightness"))
				if not rawGlowB then
					rawGlowB = glowLight.Brightness
					glowLight:SetAttribute("RZ_OrigBrightness", rawGlowB)
				end
				local rawGlowRange = tonumber(glowLight:GetAttribute("RZ_OrigRange"))
				if not rawGlowRange then
					rawGlowRange = glowLight.Range
					glowLight:SetAttribute("RZ_OrigRange", rawGlowRange)
				end
				-- Keep shade spill tight so ceiling stays dark while downward SpotLight pool dominates
				local gb = math.max(0.22, (rawGlowB :: number) * 0.70)
				glowLight.Brightness = gb
				glowLight.Range = math.min(rawGlowRange :: number, 10)
				glowLight.Color = tunedSpotCol
				tunedGlowB = gb
			end

			local rawBulbColAttr = bulb:GetAttribute("RZ_OrigColor")
			local rawBulbCol: Color3 = if typeof(rawBulbColAttr) == "Color3" then rawBulbColAttr else bulb.Color
			if typeof(rawBulbColAttr) ~= "Color3" then
				bulb:SetAttribute("RZ_OrigColor", rawBulbCol)
			end
			local tunedBulbCol = if isSpecialCol
				then rawBulbCol
				else rawBulbCol:Lerp(Color3.fromRGB(255, 142, 66), 0.92)
			bulb.Color = tunedBulbCol

			local emitDir = if spot:IsA("SpotLight") then spot.Face else Enum.NormalId.Bottom
			local dirVec = Vector3.FromNormalId(emitDir)
			local shaftColorSeq = ColorSequence.new(if isSpecialCol then tunedSpotCol else Color3.fromRGB(255, 168, 86))
			local shaftBeams = ensureLayeredBeamShaft(
				bulb,
				"RZ_LampShaft",
				dirVec * 0.20,
				dirVec * 7.2,
				shaftColorSeq,
				PENDANT_SHAFT_LAYERS
			)

			table.insert(facilityLights, {
				light = spot,
				part = bulb,
				origBrightness = tunedSpotB,
				origColor = tunedSpotCol,
				flickers = lamp:GetAttribute("LampMode") == "Flicker",
				phaseOffset = idx * 1.73,
				isHorrorLamp = true,
				buzzSound = nil,
				glow = glowLight,
				glowOrig = tunedGlowB,
				bulb = bulb,
				bulbColor = tunedBulbCol,
				shaftBeams = shaftBeams,
				shaftColorSeq = shaftColorSeq,
				shaftEnabled = false,
				shaftWasAct3 = false,
			})
		end
	end
end

local function findNeckMotor(model: Model): Motor6D?
	local head = model:FindFirstChild("Head")
	if head then
		local neck = head:FindFirstChild("Neck")
		if neck and neck:IsA("Motor6D") then
			return neck
		end
	end
	local torso = model:FindFirstChild("Torso") or model:FindFirstChild("UpperTorso")
	if torso then
		local neck = torso:FindFirstChild("Neck")
		if neck and neck:IsA("Motor6D") then
			return neck
		end
	end
	return nil
end

local function spawnMimicBurst(pos: Vector3, count: number)
	local host = Instance.new("Part")
	host.Name = "RZ_MimicGlitchBurst"
	host.Anchored = true
	host.CanCollide = false
	host.CanQuery = false
	host.CanTouch = false
	host.CastShadow = false
	host.Transparency = 1
	host.Size = Vector3.new(1, 1, 1)
	host.Position = pos
	host.Parent = workspace

	local pe = Instance.new("ParticleEmitter")
	pe.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Config.Colors.CyanZero),
		ColorSequenceKeypoint.new(0.45, Color3.fromRGB(16, 14, 20)),
		ColorSequenceKeypoint.new(1, Config.Colors.DangerRed),
	})
	pe.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.9),
		NumberSequenceKeypoint.new(0.5, 0.45),
		NumberSequenceKeypoint.new(1, 0),
	})
	pe.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.05),
		NumberSequenceKeypoint.new(1, 1),
	})
	pe.Lifetime = NumberRange.new(0.35, 0.85)
	pe.Speed = NumberRange.new(4, 14)
	pe.SpreadAngle = Vector2.new(180, 180)
	pe.LightEmission = 0.65
	pe.Rate = 0
	pe.Parent = host
	pe:Emit(count)

	task.delay(1.2, function()
		if host.Parent then host:Destroy() end
	end)
end

local function bindMimicModel(model: Model)
	trackedMimic = model
	mimicNeckMotor = findNeckMotor(model)
	mimicNeckOrigC0 = if mimicNeckMotor then mimicNeckMotor.C0 else nil
	mimicLastState = tostring(model:GetAttribute("MimicState") or "Stalk")
	mimicStepAccum = 0
	mimicHeadYaw = 0
	mimicRevealParticles = nil
end

local function unbindMimicModel()
	if mimicRevealParticles and mimicRevealParticles.Parent then
		mimicRevealParticles:Destroy()
	end
	trackedMimic = nil
	mimicNeckMotor = nil
	mimicNeckOrigC0 = nil
	mimicRevealParticles = nil
	mimicLastState = ""
end

local function stepMimicClientTells(dt: number, playerPos: Vector3)
	if not (trackedMimic and trackedMimic.Parent) then
		local ae = workspace:FindFirstChild("ActiveEntities")
		local m = if ae then ae:FindFirstChild("TheMimic") else nil
		if m and m:IsA("Model") then
			bindMimicModel(m)
		else
			return
		end
	end
	local model = trackedMimic :: Model
	local hrp = model.PrimaryPart or model:FindFirstChild("HumanoidRootPart")
	if not (hrp and hrp:IsA("BasePart")) then return end

	local st = tostring(model:GetAttribute("MimicState") or "Stalk")

	-- State transition VFX
	if st ~= mimicLastState then
		mimicLastState = st
		if st == "Twist" then
			local head = model:FindFirstChild("Head")
			if head and head:IsA("BasePart") then
				local pe = Instance.new("ParticleEmitter")
				pe.Name = "RZ_MimicVoidSmoke"
				pe.Color = ColorSequence.new(Color3.fromRGB(14, 12, 18), Config.Colors.DangerRed)
				pe.Size = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.7), NumberSequenceKeypoint.new(1, 0) })
				pe.Transparency = NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 1) })
				pe.Lifetime = NumberRange.new(0.4, 0.8)
				pe.Speed = NumberRange.new(1.5, 4.5)
				pe.SpreadAngle = Vector2.new(90, 90)
				pe.Rate = 28
				pe.Parent = head
				mimicRevealParticles = pe
			end
			HorrorAtmosphereController.AddFearSpike(0.28)
		elseif st == "Dissolve" then
			spawnMimicBurst(hrp.Position + Vector3.new(0, 1.4, 0), 44)
			if mimicRevealParticles then
				mimicRevealParticles.Enabled = false
			end
		end
	end

	-- Uncanny head turn & Twist deformation via Neck Motor6D
	if not mimicNeckMotor then
		mimicNeckMotor = findNeckMotor(model)
		if mimicNeckMotor then mimicNeckOrigC0 = mimicNeckMotor.C0 end
	end
	if mimicNeckMotor and mimicNeckOrigC0 then
		if st == "Twist" or st == "Lunge" then
			local twitch = if isReduced() then 0 else math.sin(os.clock() * 38) * math.rad(14)
			local targetRot = CFrame.Angles(math.rad(-18), math.rad(145) + twitch, math.rad(36))
			mimicNeckMotor.C0 = mimicNeckMotor.C0:Lerp(mimicNeckOrigC0 * targetRot, math.min(1, dt * 10))
		elseif st == "Stalk" then
			local diff = playerPos - hrp.Position
			local dist = diff.Magnitude
			if dist > 2 and dist < 38 then
				local localDir = hrp.CFrame:VectorToObjectSpace(diff)
				-- Uncanny tell: head turns VERY slowly and up to +-102 degrees (past human comfort)
				local desiredYaw = math.clamp(math.atan2(-localDir.X, -localDir.Z), -math.rad(102), math.rad(102))
				mimicHeadYaw += (desiredYaw - mimicHeadYaw) * math.min(1, dt * 1.15)
				mimicNeckMotor.C0 = mimicNeckOrigC0 * CFrame.Angles(0, mimicHeadYaw, math.sin(os.clock() * 0.8) * math.rad(5))
			end
		end
	end

	-- Subtle Tell: footsteps are out-of-sync or eerily silent ~45% of the time
	local spd = tonumber(model:GetAttribute("MimicMoveSpeed")) or 0
	if st == "Stalk" and spd > 2.2 then
		mimicStepAccum += spd * dt
		if mimicStepAccum >= 6.8 then
			mimicStepAccum = 0
			if math.random() < 0.52 then
				-- Deliberate 0.28s desync delay so observant players notice footsteps lag behind stride
				local pPos = hrp.Position
				task.delay(0.28, function()
					AudioController.Play3D("FootstepConcrete", pPos, 42, 0.34, 0.86 + math.random() * 0.10)
				end)
			end
		end
	else
		mimicStepAccum = 0
	end
end

local HORROR_ONESHOTS = {
	{ name = "MetalGroan", vol = 0.42, pitchMin = 0.72, pitchMax = 0.94 },
	{ name = "PipeClang", vol = 0.44, pitchMin = 0.78, pitchMax = 1.05 },
	{ name = "HollowBoom", vol = 0.48, pitchMin = 0.68, pitchMax = 0.88 },
	{ name = "MetalDrag", vol = 0.40, pitchMin = 0.78, pitchMax = 0.98 },
	{ name = "RadioStatic", vol = 0.30, pitchMin = 0.85, pitchMax = 1.15 },
	{ name = "EerieStrings", vol = 0.32, pitchMin = 0.80, pitchMax = 1.02 },
	{ key = "EchoClicks", vol = 0.46, pitchMin = 0.88, pitchMax = 1.10 },
}

function HorrorAtmosphereController.Init()
	setupFearVignette()

	-- Bind Map ceiling lights whenever Map loads or resets
	local curMap = workspace:FindFirstChild("Map")
	if curMap then
		bindMapLights(curMap)
	end
	workspace.ChildAdded:Connect(function(child)
		if child.Name == "Map" then
			task.delay(0.35, function()
				if child.Parent == workspace then
					bindMapLights(child)
				end
			end)
		end
	end)
	workspace.ChildRemoved:Connect(function(child)
		if child.Name == "Map" then
			clearFacilityLights()
		end
	end)

	-- Watch ActiveEntities for Mimic spawn/despawn
	local activeEnts = workspace:FindFirstChild("ActiveEntities")
	if activeEnts then
		local ex = activeEnts:FindFirstChild("TheMimic")
		if ex and ex:IsA("Model") then bindMimicModel(ex) end
		activeEnts.ChildAdded:Connect(function(c)
			if c.Name == "TheMimic" and c:IsA("Model") then
				task.defer(function()
					if c.Parent == activeEnts then bindMimicModel(c) end
				end)
			end
		end)
		activeEnts.ChildRemoved:Connect(function(c)
			if c.Name == "TheMimic" then
				unbindMimicModel()
			end
		end)
	end

	-- Per-frame: Mimic client tells (zero camera sway for player comfort)
	RunService.RenderStepped:Connect(function(dt: number)
		local inPlay = isPlayerInGameplay()
		if not inPlay then
			if fear > 0 then
				fear = 0
				localPlayer:SetAttribute("ClientFear", 0)
				AudioController.SetFearAudio(0)
				FlashlightController.SetFearAndEntityStress(0, 0)
				for _, f in ipairs(fearVignetteEdges) do
					if f.Parent then f.BackgroundTransparency = 1 end
				end
			end
			return
		end

		local char = localPlayer.Character
		local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
		if hrp and hrp:IsA("BasePart") then
			stepMimicClientTells(dt, hrp.Position)
		end
	end)

	-- 0.22s atmosphere tick: area detection, fear calculation, facility light flicker + Echo light-drain, 3D horror one-shots & silence drops
	task.spawn(function()
		local dt = 0.22
		local nextOneShotAt = os.clock() + math.random(12, 20)
		local nextSilenceDropAt = os.clock() + math.random(52, 78)

		while true do
			task.wait(dt)
			local now = os.clock()
			if not isPlayerInGameplay() then
				currentAreaKey = ""
				currentMatchState = ""
				for _, entry in ipairs(facilityLights) do
					if entry.shaftEnabled then
						setBeamListEnabled(entry.shaftBeams, false)
						entry.shaftEnabled = false
					end
					if entry.light.Parent and entry.light.Shadows then
						entry.light.Shadows = false
					end
				end
				if coreAuraEnabled then
					setBeamListEnabled(coreAuraBeams, false)
					coreAuraEnabled = false
				end
				for _, fh in ipairs(fuseHalos) do
					if fh.enabled then
						setBeamListEnabled(fh.beams, false)
						fh.enabled = false
					end
				end
				continue
			end

			local char = localPlayer.Character
			local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
			if not (hrp and hrp:IsA("BasePart")) then continue end
			local pPos = hrp.Position
			local matchState = tostring(Shared:GetAttribute("MatchState") or "Act1")
			local reduced = isReduced()
			local lowGfx = LightingProfiles.IsGraphicsLow()

			-- 1) Area & Act detection -> lighting profile escalation + layered audio + reverb zone
			local areaKey = detectAreaKey(pPos)
			local areaChanged = (areaKey ~= currentAreaKey)
			local actChanged = (matchState ~= currentMatchState)
			if areaChanged or actChanged then
				currentAreaKey = areaKey
				currentMatchState = matchState
				LightingProfiles.ApplyForAct(areaKey, matchState, false)
				if areaChanged then
					AudioController.SetAreaAmbience(areaKey)
				end
			end

			-- 2) Entity distances (Echo & Mimic)
			local ae = workspace:FindFirstChild("ActiveEntities")
			local echoModel = if ae then ae:FindFirstChild("TheEcho") else nil
			local echoRoot = if echoModel and echoModel:IsA("Model") then (echoModel.PrimaryPart or echoModel:FindFirstChild("HumanoidRootPart")) else nil
			local echoPos = if echoRoot and echoRoot:IsA("BasePart") then echoRoot.Position else nil
			local echoDist = if echoPos then (echoPos - pPos).Magnitude else 999

			local mimicRoot = if trackedMimic and trackedMimic.Parent then (trackedMimic.PrimaryPart or trackedMimic:FindFirstChild("HumanoidRootPart")) else nil
			local mimicDist = if mimicRoot and mimicRoot:IsA("BasePart") then (mimicRoot.Position - pPos).Magnitude else 999

			-- 3) Teammate proximity check
			local nearTeammate = false
			local aliveOthers = 0
			for _, other in ipairs(Players:GetPlayers()) do
				if other ~= localPlayer and other:GetAttribute("Alive") == true and other:GetAttribute("InMatch") == true then
					aliveOthers += 1
					local oChar = other.Character
					local oHrp = if oChar then oChar:FindFirstChild("HumanoidRootPart") else nil
					if oHrp and oHrp:IsA("BasePart") and (oHrp.Position - pPos).Magnitude <= 26 then
						nearTeammate = true
					end
				end
			end

			-- 4) Fear calculation
			local flOn = localPlayer:GetAttribute("FlashlightOn") == true
			local delta = 0
			if not flOn then
				delta += 0.032 * dt -- darkness raises dread steadily
			else
				delta -= 0.028 * dt -- flashlight brings calm
			end
			if nearTeammate then
				delta -= 0.045 * dt
			elseif aliveOthers > 0 then
				delta += 0.014 * dt -- alone in co-op
			elseif not flOn then
				delta += 0.008 * dt -- alone in dark in solo
			end

			local entityStress = 0
			if echoDist < 42 then
				local p = math.clamp(1 - (echoDist / 42), 0, 1)
				delta += (0.04 + p * 0.12) * dt
				entityStress = math.max(entityStress, p)
			end
			if mimicDist < 36 then
				local p = math.clamp(1 - (mimicDist / 36), 0, 1)
				delta += (0.03 + p * 0.10) * dt
				entityStress = math.max(entityStress, p * 0.85)
			end
			if matchState == "Act3" then
				delta += 0.015 * dt
			end

			fear = math.clamp(fear + delta, 0, 1)
			localPlayer:SetAttribute("ClientFear", math.floor(fear * 100 + 0.5))

			AudioController.SetFearAudio(fear)
			FlashlightController.SetFearAndEntityStress(fear, entityStress)

			-- Update Fear dark peripheral vignette
			local vigAlpha = math.clamp(fear * (if reduced then 0.42 else 0.64), 0, 0.68)
			local edgeTrans = math.clamp(1 - vigAlpha, 0.30, 1)
			for _, f in ipairs(fearVignetteEdges) do
				if f.Parent then
					f.BackgroundTransparency = edgeTrans
				end
			end

			-- 5) Facility ceiling lights: fluorescent flicker, Act 2 dim, Echo proximity light-drain, Act 3 red pulse,
			-- directional volumetric lamp cones, and mobile-safe nearest-2 shadow budget
			local isAct2 = (matchState == "Act2")
			local isAct3 = (matchState == "Act3")
			syncCoreRedAccents(isAct3)

			-- Pick up to 2 nearest active HorrorLamps within SHADOW_LAMP_RANGE, plus 1 nearest ceiling SpotLight/PointLight
			-- within SHADOW_CEILING_RANGE if no pendant is nearby (grounds Workshop bench/trays; 0 shadows on low graphics)
			local shadowLamp1: LightEntry? = nil
			local shadowDist1 = SHADOW_LAMP_RANGE
			local shadowLamp2: LightEntry? = nil
			local shadowDist2 = SHADOW_LAMP_RANGE
			local shadowCeiling: LightEntry? = nil
			local shadowCeilDist = SHADOW_CEILING_RANGE
			if not lowGfx then
				for _, entry in ipairs(facilityLights) do
					if not (entry.light.Parent and entry.part.Parent) then continue end
					local d = (entry.part.Position - pPos).Magnitude
					if entry.isHorrorLamp then
						if d < shadowDist1 then
							shadowLamp2 = shadowLamp1
							shadowDist2 = shadowDist1
							shadowLamp1 = entry
							shadowDist1 = d
						elseif d < shadowDist2 then
							shadowLamp2 = entry
							shadowDist2 = d
						end
					elseif (entry.part.Name == "CeilingLight" or entry.light.Name == "RZ_FixturePool") and d < shadowCeilDist then
						shadowCeiling = entry
						shadowCeilDist = d
					end
				end
				if shadowDist1 < 18 then
					shadowCeiling = nil
				end
			end

			-- Distance-gated volumetric cyan air aura around Core orb (read-only host) & Fuse Cell warm lantern Beam halos
			if coreSpillHost and coreSpillHost.Parent and #coreAuraBeams > 0 then
				local wantCoreAura = (not lowGfx) and ((coreSpillHost.Position - pPos).Magnitude <= 62)
				if wantCoreAura ~= coreAuraEnabled then
					coreAuraEnabled = wantCoreAura
					setBeamListEnabled(coreAuraBeams, wantCoreAura)
				end
			end
			for _, fh in ipairs(fuseHalos) do
				if not fh.part.Parent then continue end
				local wantHalo = (not lowGfx) and ((fh.part.Position - pPos).Magnitude <= 34)
				if wantHalo ~= fh.enabled then
					fh.enabled = wantHalo
					setBeamListEnabled(fh.beams, wantHalo)
				end
			end

			for _, entry in ipairs(facilityLights) do
				if not (entry.light.Parent and entry.part.Parent) then continue end
				local lPos = entry.part.Position
				local distToPlayer = (lPos - pPos).Magnitude
				-- Skip lights very far from player to stay super fast (disable distant shafts & shadows first)
				if distToPlayer > 110 then
					if entry.shaftEnabled then
						setBeamListEnabled(entry.shaftBeams, false)
						entry.shaftEnabled = false
					end
					if entry.light.Shadows then
						entry.light.Shadows = false
					end
					continue
				end

				local actScale = if isAct2 then (if entry.isHorrorLamp then 0.94 else 0.90) else 1.0
				local baseB = entry.origBrightness * actScale
				local targetB = baseB
				local targetCol = entry.origColor

				if isAct3 then
					targetCol = Config.Colors.DangerRed
					if reduced then
						targetB = entry.origBrightness * 0.62
					else
						local wave = 0.5 + 0.5 * math.sin(now * 4.2 + entry.phaseOffset)
						targetB = entry.origBrightness * (0.28 + wave * 0.85)
					end
				elseif entry.flickers then
					if reduced then
						targetB = baseB * 0.72
					else
						local s = math.sin(now * 19 + entry.phaseOffset) * math.cos(now * 7.3 + entry.phaseOffset)
						local dipHi = if isAct2 then 0.58 else 0.62
						local dipLo = if isAct2 then 0.36 else 0.40
						-- Keep stutter dip floor at 0.28x so hero lamps stutter tensely without looking broken/dead
						if s > dipHi then
							targetB = baseB * 0.28
						elseif s > dipLo then
							targetB = baseB * 0.55
						end
					end
				end

				-- Lights die out when The Echo is near (< 28 studs)
				if echoPos then
					local dEcho = (lPos - echoPos).Magnitude
					if dEcho < 28 then
						local drain = math.clamp(1 - (dEcho / 28), 0, 1)
						if reduced then
							targetB *= (1 - drain * 0.85)
						else
							targetB = if drain > 0.55 then 0 else (if math.random() < drain then 0 else targetB * (1 - drain))
						end
					end
				end

				entry.light.Brightness = targetB
				entry.light.Color = targetCol
				local ratio = math.clamp(targetB / math.max(entry.origBrightness, 0.01), 0, 1)

				if entry.isHorrorLamp or entry.part.Name == "CeilingLight" or entry.light.Name == "RZ_FixturePool" then
					local wantShadow = (not lowGfx) and (ratio > 0.25) and (entry == shadowLamp1 or entry == shadowLamp2 or entry == shadowCeiling)
					if entry.light.Shadows ~= wantShadow then
						entry.light.Shadows = wantShadow
					end
				end

				if entry.bulb then
					if entry.glow and entry.glowOrig then
						entry.glow.Brightness = entry.glowOrig * ratio
						entry.glow.Color = targetCol
					end
					local bulbCol = if isAct3 then targetCol else (entry.bulbColor or targetCol)
					entry.bulb.Color = Color3.fromRGB(26, 22, 18):Lerp(bulbCol, ratio)
				end

				if entry.shaftBeams then
					local maxDist = if entry.isHorrorLamp then 68 else 48
					local wantShaft = (not lowGfx) and (distToPlayer <= maxDist) and (ratio > 0.25)
					if entry.shaftWasAct3 ~= isAct3 then
						entry.shaftWasAct3 = isAct3
						local cseq = if isAct3 then act3ShaftColorSeq else (entry.shaftColorSeq or act3ShaftColorSeq)
						setBeamListColor(entry.shaftBeams, cseq)
					end
					if wantShaft ~= entry.shaftEnabled then
						entry.shaftEnabled = wantShaft
						setBeamListEnabled(entry.shaftBeams, wantShaft)
					end
				end
			end

			-- 6) Random 3D positional horror one-shots in dark corners
			if now >= nextOneShotAt then
				nextOneShotAt = now + math.random(12, 22)
				local pick = HORROR_ONESHOTS[math.random(1, #HORROR_ONESHOTS)]
				local angle = math.random() * math.pi * 2
				local dist = 28 + math.random() * 32
				local soundPos = pPos + Vector3.new(math.cos(angle) * dist, math.random(-2, 4), math.sin(angle) * dist)
				local pitch = pick.pitchMin + math.random() * (pick.pitchMax - pick.pitchMin)
				if pick.key then
					AudioController.PlayKey3D(pick.key, soundPos, 85, pick.vol, pitch)
				elseif pick.name then
					AudioController.Play3D(pick.name, soundPos, 85, pick.vol, pitch)
				end
			end

			-- 7) Periodic Silence Drop ("the facility goes dead silent for 3.5s")
			if now >= nextSilenceDropAt then
				nextSilenceDropAt = now + math.random(55, 85)
				AudioController.DuckAmbience(3.6, 0.05)
			end
		end
	end)
end

return HorrorAtmosphereController