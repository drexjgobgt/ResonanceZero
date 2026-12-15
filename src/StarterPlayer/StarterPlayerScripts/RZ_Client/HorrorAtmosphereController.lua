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

-- Local-only hosts cleaned up on map reload (wet floor sheen, floor/ceiling light pools, Core cyan/crimson spill + air auras, rim lights)
local localFxFolder: Folder? = nil
local localFxHosts: { BasePart } = {}
local wetFloorParts: { { part: BasePart, baseTrans: number } } = {}
local wetFloorWasLowGfx: boolean? = nil
local coreSpillHost: BasePart? = nil
local coreAuraBeams: { Beam } = {}
local coreAuraEnabled = false

-- Local-only Fuse Cell warm volumetric Beam halos & floor pools (distance-gated, disabled on low graphics)
type FuseHaloEntry = {
	part: BasePart,
	beams: { Beam },
	enabled: boolean,
}
local fuseHalos: { FuseHaloEntry } = {}

-- Local-only Core red strip volumetric mist/floor-spill halos (distance-gated, disabled on low graphics)
type CoreRedHaloEntry = {
	part: BasePart,
	beams: { Beam },
	enabled: boolean,
}
local coreRedHalos: { CoreRedHaloEntry } = {}

local SHADOW_LAMP_RANGE = 32
local SHADOW_CEILING_RANGE = 22
local VOLUMETRIC_SMOKE_TEX = "rbxasset://textures/particles/smoke_main.dds"
local coolTubeShaftColorSeq = ColorSequence.new(Color3.fromRGB(148, 198, 236))
local lastReducedMotion: boolean? = nil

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
	elseif pos.X < -16 and pos.Z < 54 then
		return "Area_Workshop"
	elseif pos.X < -24 then
		return "Area_Engine"
	elseif pos.X > 24 then
		return "Area_Sonar"
	end
	return "Area_Hub"
end

local function isInWorkshopBounds(pos: Vector3): boolean
	return pos.X < -16 and pos.X > -62 and pos.Z > -6 and pos.Z < 56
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
				local inWorkshop = isInsideNamedAncestor(desc, "workshop") or isInWorkshopBounds(desc.Position)
				local maxMag = if inWorkshop then 14 else 10
				local maxY = if inWorkshop then 3.0 else 2.2
				if sz.Magnitude < maxMag and sz.Y < maxY then
					local rawPropColAttr = desc:GetAttribute("RZ_OrigPropColor")
					local rawPropCol: Color3 = if typeof(rawPropColAttr) == "Color3" then rawPropColAttr else desc.Color
					if typeof(rawPropColAttr) ~= "Color3" then
						desc:SetAttribute("RZ_OrigPropColor", rawPropCol)
					end
					local luma = 0.299 * rawPropCol.R + 0.587 * rawPropCol.G + 0.114 * rawPropCol.B
					local isRedAccent = rawPropCol.R > rawPropCol.G + 0.22 and rawPropCol.R > rawPropCol.B + 0.22
					if inWorkshop and (not isRedAccent) and luma > 0.44 then
						if desc:IsA("UnionOperation") then
							desc.UsePartColor = true
						end
						desc.Color = rawPropCol:Lerp(Color3.fromRGB(46, 50, 54), 0.76)
					elseif (not inWorkshop) and rawPropCol.R > 0.76 and rawPropCol.G > 0.76 and rawPropCol.B > 0.76 then
						desc.Color = Color3.fromRGB(128, 134, 140)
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
	tLow: number,
	brightness: number,
}

-- Feathered volumetric smoke shafts (Segments = 12 + built-in smoke_main.dds + calibrated Brightness so shafts read clearly above shadow floor)
local PENDANT_SHAFT_LAYERS: { BeamLayerSpec } = {
	{ w0 = 1.9, w1 = 7.8, t0 = 0.94, tPeak = 0.70, tMid = 0.82, tLow = 0.94, brightness = 1.50 },
	{ w0 = 1.0, w1 = 4.0, t0 = 0.90, tPeak = 0.74, tMid = 0.88, tLow = 0.96, brightness = 1.35 },
}

local function makeTubeShaftLayers(span: number): { BeamLayerSpec }
	local s = math.clamp(span, 2.4, 8.5)
	return {
		{ w0 = s * 0.85, w1 = s * 1.85, t0 = 0.93, tPeak = 0.72, tMid = 0.84, tLow = 0.95, brightness = 1.40 },
		{ w0 = s * 0.48, w1 = s * 1.05, t0 = 0.88, tPeak = 0.76, tMid = 0.89, tLow = 0.96, brightness = 1.25 },
	}
end

local function ensureLocalFxFolder(): Folder
	if localFxFolder and localFxFolder.Parent == workspace then
		return localFxFolder
	end
	local old = workspace:FindFirstChild("RZ_ClientAtmosphereFx")
	if old then
		old:Destroy()
	end
	local folder = Instance.new("Folder")
	folder.Name = "RZ_ClientAtmosphereFx"
	folder.Parent = workspace
	localFxFolder = folder
	return folder
end

local function ensureAttachment(parentPart: BasePart, name: string, localPos: Vector3, localAngles: CFrame?): Attachment
	local ex = parentPart:FindFirstChild(name)
	local att: Attachment
	if ex and ex:IsA("Attachment") then
		att = ex
	else
		att = Instance.new("Attachment")
		att.Name = name
		att.Parent = parentPart
	end
	if localAngles then
		att.CFrame = CFrame.new(localPos) * localAngles
	else
		att.CFrame = CFrame.new(localPos)
	end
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
	local attTop = ensureAttachment(hostPart, prefix .. "_TopAtt", topPos, nil)
	local attBot = ensureAttachment(hostPart, prefix .. "_BotAtt", botPos, nil)
	local speed = if isReduced() then 0 else 0.03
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
		b.Brightness = spec.brightness
		b.Segments = 12
		b.CurveSize0 = 0
		b.CurveSize1 = 0
		b.ZOffset = 0.05
		b.Texture = VOLUMETRIC_SMOKE_TEX
		b.TextureMode = Enum.TextureMode.Stretch
		b.TextureLength = 1
		b.TextureSpeed = speed
		b.Width0 = spec.w0
		b.Width1 = spec.w1
		b.Color = colorSeq
		b.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, spec.t0),
			NumberSequenceKeypoint.new(0.14, spec.tPeak),
			NumberSequenceKeypoint.new(0.48, spec.tMid),
			NumberSequenceKeypoint.new(0.80, spec.tLow),
			NumberSequenceKeypoint.new(1, 1),
		})
		b.Enabled = false
		table.insert(out, b)
	end

	return out
end

local function ensureCrossedAuraBeams(
	hostPart: BasePart,
	prefix: string,
	radius: number,
	colorSeq: ColorSequence,
	peakTrans: number,
	brightness: number
): { Beam }
	local out: { Beam } = {}
	local speed = if isReduced() then 0 else 0.02
	local axes = {
		{ a = Vector3.new(0, radius, 0), b = Vector3.new(0, -radius, 0), tag = "V" },
		{ a = Vector3.new(-radius, 0, 0), b = Vector3.new(radius, 0, 0), tag = "H" },
	}
	for _, ax in ipairs(axes) do
		local attA = ensureAttachment(hostPart, prefix .. "_" .. ax.tag .. "A", ax.a, nil)
		local attB = ensureAttachment(hostPart, prefix .. "_" .. ax.tag .. "B", ax.b, nil)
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
		b.Brightness = brightness
		b.Segments = 12
		b.CurveSize0 = 0
		b.CurveSize1 = 0
		b.Texture = VOLUMETRIC_SMOKE_TEX
		b.TextureMode = Enum.TextureMode.Stretch
		b.TextureLength = 1
		b.TextureSpeed = speed
		b.Width0 = radius * 1.75
		b.Width1 = radius * 1.75
		b.Color = colorSeq
		b.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.28, peakTrans),
			NumberSequenceKeypoint.new(0.72, peakTrans),
			NumberSequenceKeypoint.new(1, 1),
		})
		b.Enabled = false
		table.insert(out, b)
	end
	return out
end

local function spawnLocalFxHost(name: string, worldPos: Vector3): BasePart
	local folder = ensureLocalFxFolder()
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
	host.Parent = folder
	table.insert(localFxHosts, host)
	return host
end

-- Flat horizontal additive light pool (XZ plane, FaceCamera = false, SecondaryAxis rotated to +Z)
local function spawnHorizontalPoolBeam(
	name: string,
	worldPos: Vector3,
	radius: number,
	colorSeq: ColorSequence,
	peakTrans: number,
	brightness: number
): Beam
	local host = spawnLocalFxHost(name .. "_Host", worldPos)
	local flatRot = CFrame.Angles(math.rad(90), 0, 0)
	local attA = ensureAttachment(host, name .. "_A", Vector3.new(-radius, 0, 0), flatRot)
	local attB = ensureAttachment(host, name .. "_B", Vector3.new(radius, 0, 0), flatRot)

	local b = Instance.new("Beam")
	b.Name = name
	b.Attachment0 = attA
	b.Attachment1 = attB
	b.FaceCamera = false
	b.LightEmission = 1
	b.LightInfluence = 0
	b.Brightness = brightness
	b.Segments = 10
	b.CurveSize0 = 0
	b.CurveSize1 = 0
	b.Texture = VOLUMETRIC_SMOKE_TEX
	b.TextureMode = Enum.TextureMode.Stretch
	b.TextureLength = 1
	b.TextureSpeed = 0
	b.Width0 = radius * 2
	b.Width1 = radius * 2
	b.Color = colorSeq
	b.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.28, peakTrans),
		NumberSequenceKeypoint.new(0.72, peakTrans),
		NumberSequenceKeypoint.new(1, 1),
	})
	b.Enabled = false
	b.Parent = host
	return b
end

local function raycastFloorBelow(worldPos: Vector3, arch: Instance, maxDist: number): Vector3?
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { arch }
	local hit = workspace:Raycast(worldPos, Vector3.new(0, -maxDist, 0), params)
	if hit and hit.Normal.Y > 0.7 then
		return hit.Position + Vector3.new(0, 0.08, 0)
	end
	return nil
end

local function setupWetFloorSheen(arch: Instance)
	table.clear(wetFloorParts)
	wetFloorWasLowGfx = nil
	local coreChamber = arch:FindFirstChild("CoreChamber")
	local liftArrival = arch:FindFirstChild("LiftArrival")
	local folder = ensureLocalFxFolder()
	local lowGfx = LightingProfiles.IsGraphicsLow()

	for _, desc in ipairs(arch:GetDescendants()) do
		if not (desc:IsA("Part") and desc.Shape == Enum.PartType.Block) then continue end
		if desc.Transparency >= 0.5 then continue end
		if coreChamber and desc:IsDescendantOf(coreChamber) then continue end
		if liftArrival and desc:IsDescendantOf(liftArrival) then continue end

		local ln = string.lower(desc.Name)
		if string.find(ln, "water", 1, true) ~= nil or string.find(ln, "flood", 1, true) ~= nil or string.find(ln, "puddle", 1, true) ~= nil then
			continue
		end

		local mv = desc.MaterialVariant
		local isConcreteFloor = mv == "RZ_ConcreteFloor" or (string.find(ln, "floor", 1, true) ~= nil and desc.Material == Enum.Material.Concrete)
		local isDiamondFloor = mv == "RZ_RustedDiamondPlate" or (string.find(ln, "floor", 1, true) ~= nil and desc.Material == Enum.Material.DiamondPlate)
		if not (isConcreteFloor or isDiamondFloor) then continue end

		local sz = desc.Size
		if sz.Y > 2.6 or sz.X < 4 or sz.Z < 4 then continue end
		-- Skip tilted ramps or non-horizontal slabs
		if desc.CFrame.UpVector.Y < 0.95 then continue end

		local baseTrans = if isConcreteFloor then 0.88 else 0.90
		local sheen = Instance.new("Part")
		sheen.Name = "RZ_WetSheen"
		sheen.Anchored = true
		sheen.CanCollide = false
		sheen.CanQuery = false
		sheen.CanTouch = false
		sheen.CastShadow = false
		sheen.Material = Enum.Material.Glass
		sheen.Color = Color3.fromRGB(28, 44, 58)
		sheen.Reflectance = 0.14
		sheen.Transparency = if lowGfx then 1 else baseTrans
		sheen.Size = Vector3.new(math.max(1, sz.X - 0.12), 0.01, math.max(1, sz.Z - 0.12))
		-- Place 0.015 studs above floor surface: below floor decals (+0.06) and floor light pools (+0.08) so Glass never occludes them
		sheen.CFrame = desc.CFrame * CFrame.new(0, sz.Y * 0.5 + 0.015, 0)
		sheen.Parent = folder
		table.insert(wetFloorParts, { part = sheen, baseTrans = baseTrans })
	end
	wetFloorWasLowGfx = lowGfx
end

local function boostFuseCellLanterns(mapFolder: Instance, arch: Instance)
	table.clear(fuseHalos)
	local inter = mapFolder:FindFirstChild("Interactive")
	local fuses = if inter then inter:FindFirstChild("FuseCells") else nil
	if not fuses then return end

	local fuseColorSeq = ColorSequence.new(Color3.fromRGB(255, 166, 72))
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
			existing.Brightness = 5.5
			existing.Range = 20
			existing.Color = Color3.fromRGB(255, 164, 66)
		else
			local pl = Instance.new("PointLight")
			pl.Name = "RZ_FuseWarmGlow"
			pl.Color = Color3.fromRGB(255, 164, 66)
			pl.Brightness = 5.5
			pl.Range = 20
			pl.Shadows = false
			pl.Parent = host
		end

		local haloBeams = ensureCrossedAuraBeams(host, "RZ_FuseAura", 2.6, fuseColorSeq, 0.66, 1.65)
		local floorPos = raycastFloorBelow(host.Position + Vector3.new(0, 0.5, 0), arch, 8)
		if floorPos then
			local poolBeam = spawnHorizontalPoolBeam("RZ_FuseFloorPool", floorPos, 5.6, fuseColorSeq, 0.64, 1.55)
			table.insert(haloBeams, poolBeam)
		end
		table.insert(fuseHalos, {
			part = host,
			beams = haloBeams,
			enabled = false,
		})
	end
end

local function setupCoreCyanSpill(mapFolder: Instance, arch: Instance)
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

	local spill = Instance.new("PointLight")
	spill.Name = "RZ_CoreCyanSpill"
	spill.Color = Color3.fromRGB(68, 214, 242)
	spill.Brightness = 4.2
	spill.Range = 32
	spill.Shadows = false
	spill.Parent = host

	local cyanSeq = ColorSequence.new(Color3.fromRGB(64, 208, 240))
	-- Crossed smoky cyan air aura around the ForceField orb + vertical containment shaft + floor spill pool
	coreAuraBeams = ensureCrossedAuraBeams(host, "RZ_CoreCyanAura", 6.2, cyanSeq, 0.68, 1.55)
	local vertShaft = ensureLayeredBeamShaft(
		host,
		"RZ_CoreCyanShaft",
		Vector3.new(0, 7.5, 0),
		Vector3.new(0, -7.5, 0),
		cyanSeq,
		{
			{ w0 = 3.2, w1 = 6.2, t0 = 0.96, tPeak = 0.76, tMid = 0.80, tLow = 0.92, brightness = 1.25 },
		}
	)
	for _, b in ipairs(vertShaft) do
		table.insert(coreAuraBeams, b)
	end
	local floorPos = raycastFloorBelow(orbPos, arch, 18)
	if floorPos then
		local floorPool = spawnHorizontalPoolBeam("RZ_CoreCyanFloorPool", floorPos, 8.2, cyanSeq, 0.72, 1.35)
		table.insert(coreAuraBeams, floorPool)
	end
	coreSpillHost = host
end

local function setupSilhouetteRimLights(mapFolder: Instance)
	-- Faint grazing cool-steel rim lights in Engine Room (01 dampener & dark side walls) and Archive Room (04 left shelving, centre gap & right cabinet)
	local inter = mapFolder:FindFirstChild("Interactive")
	local dampeners = if inter then inter:FindFirstChild("Dampeners") else nil
	if not dampeners then return end

	local rimCol = Color3.fromRGB(116, 168, 212)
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
		local isEngine = p.X < -24 and p.Z >= 54 and p.Z < 120
		local isArchive = p.Z >= 122 and p.Z <= 165
		if isEngine or isArchive then
			local offset = if isEngine then Vector3.new(-7.5, 4.5, 5.0) else Vector3.new(-9.0, 4.5, -2.0)
			local host = spawnLocalFxHost("RZ_RimHost_" .. dModel.Name, p + offset)
			local rim = Instance.new("PointLight")
			rim.Name = "RZ_GrazingRim"
			rim.Color = rimCol
			rim.Brightness = if isEngine then 0.95 else 1.10
			rim.Range = 26
			rim.Shadows = false
			rim.Parent = host

			if isArchive then
				-- Faint cool doorway/centre-gap rim behind the Archive pillars so 04's center gap reads with depth instead of #000 void
				local gapHost = spawnLocalFxHost("RZ_ArchiveGapRim", p + Vector3.new(-2.0, 3.8, 12.0))
				local gapRim = Instance.new("PointLight")
				gapRim.Name = "RZ_GrazingRimGap"
				gapRim.Color = rimCol
				gapRim.Brightness = 0.85
				gapRim.Range = 24
				gapRim.Shadows = false
				gapRim.Parent = gapHost
			end
		end
	end
end

local function bindCoreRedAccents(coreChamber: Instance?, arch: Instance)
	table.clear(coreRedEntries)
	table.clear(coreRedHalos)
	coreRedWasAct3 = nil
	if not coreChamber then return end

	local crimsonSeq = ColorSequence.new(Color3.fromRGB(224, 38, 34))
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
			if not pl and isRedNeon and addedBounceCount < 6 then
				-- Colour-matched crimson local bounce onto adjacent rusted metal & floor plates
				local bounce = Instance.new("PointLight")
				bounce.Name = "RZ_CoreRedBounce"
				bounce.Color = Color3.fromRGB(218, 34, 30)
				bounce.Brightness = 1.80
				bounce.Range = 16
				bounce.Shadows = false
				bounce.Parent = desc
				pl = bounce
				addedBounceCount += 1

				-- Local volumetric crimson mist + floor spill grounding each red panel without smeared bloom
				local haloBeams = ensureCrossedAuraBeams(desc, "RZ_CoreRedAura", 3.4, crimsonSeq, 0.72, 1.30)
				local floorPos = raycastFloorBelow(desc.Position, arch, 8)
				if floorPos then
					local floorPool = spawnHorizontalPoolBeam("RZ_CoreRedPool", floorPos, 4.2, crimsonSeq, 0.76, 1.20)
					table.insert(haloBeams, floorPool)
				end
				table.insert(coreRedHalos, {
					part = desc,
					beams = haloBeams,
					enabled = false,
				})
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
			-- Restrained deep crimson surface in Act 1/2 (no smeared bloom) while keeping local crimson bounce & floor spill
			item.part.Color = item.origColor:Lerp(Color3.fromRGB(148, 30, 32), 0.72)
			if item.light and item.light.Parent and item.origBrightness then
				if item.light.Name == "RZ_CoreRedBounce" then
					item.light.Brightness = 1.80
				else
					item.light.Brightness = math.clamp(item.origBrightness * 0.55, 0.90, 1.50)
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

local function setBeamListSpeed(beams: { Beam }?, speed: number)
	if not beams then return end
	for _, b in ipairs(beams) do
		if b.Parent and b.FaceCamera then
			b.TextureSpeed = speed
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
	for _, rh in ipairs(coreRedHalos) do
		setBeamListEnabled(rh.beams, false)
	end
	table.clear(coreRedHalos)
	for _, host in ipairs(localFxHosts) do
		if host.Parent then
			host:Destroy()
		end
	end
	table.clear(localFxHosts)
	table.clear(wetFloorParts)
	wetFloorWasLowGfx = nil
	if localFxFolder and localFxFolder.Parent then
		localFxFolder:Destroy()
	end
	localFxFolder = nil
	table.clear(coreAuraBeams)
	coreSpillHost = nil
	coreAuraEnabled = false
	lastReducedMotion = nil
end

local function bindMapLights(mapFolder: Instance)
	clearFacilityLights()
	local arch = mapFolder:FindFirstChild("Architecture")
	if not arch then return end

	tuneWallSignsAndPosters(mapFolder)
	setupWetFloorSheen(arch)
	boostFuseCellLanterns(mapFolder, arch)
	setupCoreCyanSpill(mapFolder, arch)
	setupSilhouetteRimLights(mapFolder)

	local coreChamber = arch:FindFirstChild("CoreChamber")
	bindCoreRedAccents(coreChamber, arch)
	syncCoreRedAccents(tostring(Shared:GetAttribute("MatchState") or "Act1") == "Act3")

	local soundService = game:GetService("SoundService")
	local audioFolder = soundService:FindFirstChild("RZ_Audio")
	local buzzTpl = if audioFolder then audioFolder:FindFirstChild("FluorescentBuzz") else nil

	-- Pass 1: Seat blown white/cyan Neon ceiling panels & wall light bars (00, 04) cooler/darker,
	-- ground them with ceiling-hugging cool halos + visible downward Beam shafts + cool floor bounce pools
	-- (Workshop 02 allows at most ONE motivated key ceiling cone so Fuse Cell & key shaft own the room)
	local handledFixtures: { [BasePart]: boolean } = {}
	local workshopKeyAssigned = false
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
			local inWorkshop = isInsideNamedAncestor(desc, "workshop") or isInWorkshopBounds(desc.Position)
			local isHorizontalSlab = desc.Size.Y <= math.max(desc.Size.X, desc.Size.Z) * 0.75
			-- Seat blown white/cyan emissive bar in a muted steel-blue tint so it never reads as a bare white rectangle
			desc.Color = if inWorkshop and workshopKeyAssigned
				then Color3.fromRGB(62, 76, 86)
				else Color3.fromRGB(122, 152, 172)

			if isHorizontalSlab then
				-- Dim any broad omnidirectional PointLight/SurfaceLight inside this slab and let a downward SpotLight project the pool
				for _, child in ipairs(desc:GetChildren()) do
					if child:IsA("PointLight") or child:IsA("SurfaceLight") then
						local rb = tonumber(child:GetAttribute("RZ_OrigBrightness"))
						if not rb then
							rb = child.Brightness
							child:SetAttribute("RZ_OrigBrightness", rb)
						end
						local mul = if inWorkshop then 0.16 else 0.30
						child.Brightness = math.clamp((rb :: number) * mul, 0.12, 0.42)
					end
				end

				local allowWorkshopKey = (not inWorkshop) or (not workshopKeyAssigned)
				if inWorkshop and allowWorkshopKey then
					workshopKeyAssigned = true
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
				local poolB = if not allowWorkshopKey then 0.18 elseif inWorkshop then 1.35 else 2.40
				poolSpot.Brightness = poolB
				poolSpot.Angle = if inWorkshop then 56 else 80
				poolSpot.Range = if inWorkshop then 18 else 26
				poolSpot.Color = Color3.fromRGB(182, 214, 238)
				poolSpot.Shadows = false

				local tubeBeams: { Beam }? = nil
				if allowWorkshopKey then
					-- Subtle local ceiling-frame spill so the overhead fluorescent (04) sits in lit ceiling instead of floating in void
					local ceilBounce = desc:FindFirstChild("RZ_CeilBounce")
					if not (ceilBounce and ceilBounce:IsA("PointLight")) then
						local cb = Instance.new("PointLight")
						cb.Name = "RZ_CeilBounce"
						cb.Color = Color3.fromRGB(138, 176, 206)
						cb.Brightness = if inWorkshop then 0.32 else 0.58
						cb.Range = 10
						cb.Shadows = false
						cb.Parent = desc
					end

					local span = math.max(desc.Size.X, desc.Size.Z)
					local localDown = desc.CFrame:VectorToObjectSpace(Vector3.new(0, -1, 0)).Unit
					local tubeShaft = ensureLayeredBeamShaft(
						desc,
						"RZ_TubeShaft",
						localDown * 0.18,
						localDown * 8.8,
						coolTubeShaftColorSeq,
						makeTubeShaftLayers(span)
					)
					-- Ceiling-hugging cool glow halo right beneath the slab + subtle cool floor bounce pool
					local ceilHalo = spawnHorizontalPoolBeam(
						"RZ_TubeCeilHalo",
						desc.Position + Vector3.new(0, -0.18, 0),
						math.clamp(span * 0.85, 2.2, 6.2),
						coolTubeShaftColorSeq,
						0.76,
						1.05
					)
					table.insert(tubeShaft, ceilHalo)

					if not inWorkshop then
						local floorPos = raycastFloorBelow(desc.Position, arch, 14)
						if floorPos then
							local floorPool = spawnHorizontalPoolBeam("RZ_TubeFloorPool", floorPos, 4.8, coolTubeShaftColorSeq, 0.80, 1.05)
							table.insert(tubeShaft, floorPool)
						end
					end
					tubeBeams = tubeShaft
				end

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
					shaftBeams = tubeBeams,
					shaftColorSeq = coolTubeShaftColorSeq,
					shaftEnabled = false,
					shaftWasAct3 = false,
				})
			end
		end
	end

	-- Pass 2: Remaining Architecture lights (protect warm 01 sconces; slash flat fills in Workshop 02)
	for _, desc in ipairs(arch:GetDescendants()) do
		if desc:IsA("SurfaceLight") and desc.Parent and desc.Parent:IsA("BasePart") then
			if desc.Parent.Name == "AlarmBeacon" or handledFixtures[desc.Parent] then continue end
			local rawSB = tonumber(desc:GetAttribute("RZ_OrigBrightness"))
			if not rawSB then
				rawSB = desc.Brightness
				desc:SetAttribute("RZ_OrigBrightness", rawSB)
			end
			local inWorkshop = isInsideNamedAncestor(desc.Parent, "workshop") or isInWorkshopBounds(desc.Parent.Position)
			local mul = if inWorkshop then 0.18 else 0.54
			desc.Brightness = math.clamp((rawSB :: number) * mul, 0.12, 0.90)
			continue
		end

		if desc:IsA("PointLight") and desc.Parent and desc.Parent:IsA("BasePart") then
			if desc.Parent.Name == "AlarmBeacon" then continue end
			if desc.Name == "RZ_CoreRedBounce" or desc.Name == "RZ_SignSpill" or desc.Name == "RZ_CeilBounce" then continue end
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
			local inWorkshop = isInsideNamedAncestor(hostPart, "workshop") or isInWorkshopBounds(hostPart.Position)

			-- Protect warm bulkhead sconces (01); slash flat fill inside Workshop (02) and broad CeilingLights
			local tunedOrig: number
			local flickers: boolean
			if inWorkshop and not isWarmPractical then
				tunedOrig = math.clamp((rawB :: number) * 0.18, 0.12, 0.35)
				if (rawRange :: number) > 14 then
					desc.Range = 14
				end
				flickers = false
			elseif isCeilingTube and not isWarmPractical then
				tunedOrig = math.clamp((rawB :: number) * 0.54, 0.36, 0.92)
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
				else rawCol:Lerp(Color3.fromRGB(192, 216, 236), 0.52)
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

	-- Pass 3: RZ_PRP_HorrorLamp_01 pendants (Map.HorrorLamps): strong downward warm amber SpotLight pools + visible smoky Beam shafts + warm floor pools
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
			local tunedSpotB = math.clamp((rawSpotB :: number) * 2.3, 3.0, 5.6)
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
			local rawLocalDir = Vector3.FromNormalId(emitDir)
			local worldDir = bulb.CFrame:VectorToWorldSpace(rawLocalDir)
			-- Guard against flipped bulb pivots: ceiling pendants always cast shafts straight down in world space
			local isHangingPendant = math.abs(worldDir.Y) >= 0.25
			local dirVec = if isHangingPendant
				then bulb.CFrame:VectorToObjectSpace(Vector3.new(0, -1, 0)).Unit
				else rawLocalDir.Unit
			local shaftLen = if isHangingPendant then 9.2 else 5.6
			local shaftColorSeq = ColorSequence.new(if isSpecialCol then tunedSpotCol else Color3.fromRGB(255, 174, 92))
			local shaftBeams = ensureLayeredBeamShaft(
				bulb,
				"RZ_LampShaft",
				dirVec * 0.18,
				dirVec * shaftLen,
				shaftColorSeq,
				PENDANT_SHAFT_LAYERS
			)
			if isHangingPendant then
				local floorPos = raycastFloorBelow(bulb.Position, arch, 14)
				if floorPos then
					local floorPool = spawnHorizontalPoolBeam("RZ_LampFloorPool", floorPos, 4.4, shaftColorSeq, 0.76, 1.20)
					table.insert(shaftBeams, floorPool)
				end
			end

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
				for _, rh in ipairs(coreRedHalos) do
					if rh.enabled then
						setBeamListEnabled(rh.beams, false)
						rh.enabled = false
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
					local audioArea = if areaKey == "Area_Workshop" then "Area_Engine" else areaKey
					AudioController.SetAreaAmbience(audioArea)
				end
			end

			-- Sync wet floor Glass sheen to graphicsLow and Beam drift speed to ReduceFlashing / ReducedMotion
			if wetFloorWasLowGfx ~= lowGfx then
				wetFloorWasLowGfx = lowGfx
				for _, wf in ipairs(wetFloorParts) do
					if wf.part.Parent then
						wf.part.Transparency = if lowGfx then 1 else wf.baseTrans
					end
				end
			end
			if lastReducedMotion ~= reduced then
				lastReducedMotion = reduced
				local driftSpeed = if reduced then 0 else 0.03
				local auraSpeed = if reduced then 0 else 0.02
				for _, entry in ipairs(facilityLights) do
					setBeamListSpeed(entry.shaftBeams, driftSpeed)
				end
				setBeamListSpeed(coreAuraBeams, auraSpeed)
				for _, fh in ipairs(fuseHalos) do
					setBeamListSpeed(fh.beams, auraSpeed)
				end
				for _, rh in ipairs(coreRedHalos) do
					setBeamListSpeed(rh.beams, auraSpeed)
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
				local wantHalo = (not lowGfx) and ((fh.part.Position - pPos).Magnitude <= 38)
				if wantHalo ~= fh.enabled then
					fh.enabled = wantHalo
					setBeamListEnabled(fh.beams, wantHalo)
				end
			end
			for _, rh in ipairs(coreRedHalos) do
				if not rh.part.Parent then continue end
				local wantRedHalo = (not lowGfx) and ((rh.part.Position - pPos).Magnitude <= 58)
				if wantRedHalo ~= rh.enabled then
					rh.enabled = wantRedHalo
					setBeamListEnabled(rh.beams, wantRedHalo)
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
					local maxDist = if entry.isHorrorLamp then 68 else 64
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