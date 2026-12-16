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

-- Volumetric shaft + haze bundle: stretched additive feathered Beam cone + pre-warmed additive ParticleEmitter mist
type VolumeFx = {
	beams: { Beam },
	emitters: { ParticleEmitter },
	baseColorSeq: ColorSequence,
	burstCount: number,
}

-- Cached facility lights for flicker, buzz, Echo drain, volumetric cones, nearest-3 dynamic shadows, and Act 2/3 escalation
type LightEntry = {
	light: Light,
	part: BasePart,
	origBrightness: number,
	origColor: Color3,
	flickers: boolean,
	phaseOffset: number,
	isHorrorLamp: boolean,
	canCastShadow: boolean,
	buzzSound: Sound?,
	glow: PointLight?,
	glowOrig: number?,
	bulb: BasePart?,
	bulbColor: Color3?,
	volumeFx: VolumeFx?,
	shaftEnabled: boolean,
	shaftWasAct3: boolean,
}
local facilityLights: { LightEntry } = {}

-- Cached CoreChamber & Interactive.CoreSystem red panels/beacons (sleek recessed indicator strips + local spill in Act 1/2, full in Act 3; never touches core_orb)
type CoreRedEntry = {
	part: BasePart,
	origColor: Color3,
	strip: BasePart?,
	light: PointLight?,
	origBrightness: number?,
}
local coreRedEntries: { CoreRedEntry } = {}
local coreRedConns: { RBXScriptConnection } = {}
local coreRedWasAct3: boolean? = nil

-- Local-only hosts cleaned up on map reload (wet floor sheen, world-downward SpotLight hosts, volumetric cones/haze, Core cyan bounce, rims, signage graze)
local localFxFolder: Folder? = nil
local localFxHosts: { BasePart } = {}
local wetFloorParts: { { part: BasePart, baseTrans: number } } = {}
local wetFloorWasLowGfx: boolean? = nil
local coreSpillHost: BasePart? = nil
local coreAuraFx: VolumeFx? = nil
local coreAuraEnabled = false

-- Dynamically detected landmarks from Map.Interactive (binds Area_Workshop around Fuse Cell 01 without touching Engine 01)
local workshopCenter: Vector3? = nil
local engineDampenerPos: Vector3? = nil

-- Local-only Fuse Cell warm lantern light + volumetric amber mist (distance-gated, disabled on low graphics)
type FuseHaloEntry = {
	part: BasePart,
	light: PointLight,
	fx: VolumeFx,
	enabled: boolean,
}
local fuseHalos: { FuseHaloEntry } = {}

local SHADOW_PRACTICAL_RANGE = 30
local ACT3_VOL_COLOR_SEQ = ColorSequence.new(Config.Colors.DangerRed)
local cachedSoftGlowTex: string? = nil

-- Read the built-in default ParticleEmitter radial glow texture at runtime so Beams & mist never fail with missing DDS paths
local function getSoftGlowTexture(): string
	if cachedSoftGlowTex == nil then
		local tmp = Instance.new("ParticleEmitter")
		cachedSoftGlowTex = tmp.Texture
		tmp:Destroy()
	end
	return cachedSoftGlowTex :: string
end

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
	if localPlayer:GetAttribute("InMenu") == true then
		return false
	end
	if localPlayer:GetAttribute("Spectating") == true then
		return false
	end
	if localPlayer:GetAttribute("InMatch") ~= true then
		return false
	end
	if localPlayer:GetAttribute("Alive") ~= true then
		return false
	end
	local st = tostring(Shared:GetAttribute("MatchState") or "Lobby")
	return st == "Act1" or st == "Act2" or st == "Act3"
end

local function detectAreaKey(pos: Vector3): string
	if pos.Z > 165 then
		return "Area_Core"
	elseif pos.Z >= 122 then
		return "Area_Archive"
	end
	if workshopCenter and (pos - workshopCenter).Magnitude <= 22 then
		if not engineDampenerPos or (pos - engineDampenerPos).Magnitude > 22 then
			return "Area_Workshop"
		end
	end
	if pos.X < -16 and pos.Z < 54 then
		return "Area_Workshop"
	elseif pos.X < -24 then
		return "Area_Engine"
	elseif pos.X > 24 then
		return "Area_Sonar"
	end
	return "Area_Hub"
end

local function isInWorkshopBounds(pos: Vector3): boolean
	if workshopCenter and (pos - workshopCenter).Magnitude <= 26 then
		if not engineDampenerPos or (pos - engineDampenerPos).Magnitude > 22 then
			return true
		end
	end
	return pos.X < -16 and pos.X > -62 and pos.Z > -6 and pos.Z < 56
end

local function setupFearVignette()
	table.clear(fearVignetteEdges)
	local pg = localPlayer:FindFirstChild("PlayerGui")
	local fxGui = if pg then pg:FindFirstChild("OverlayFxGui") else nil
	if not fxGui then
		return
	end

	local old = fxGui:FindFirstChild("FearVignette")
	if old then
		old:Destroy()
	end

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
		if
			string.find(hn, "exit", 1, true) ~= nil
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
			if
				string.find(txt, "SUB-LEVEL", 1, true) ~= nil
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
	if
		string.find(combined, "blood", 1, true) ~= nil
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
		if interactiveFolder and desc:IsDescendantOf(interactiveFolder) then
			continue
		end
		if lampsFolder and desc:IsDescendantOf(lampsFolder) then
			continue
		end

		if desc:IsA("SurfaceGui") then
			local host = desc.Parent
			if host and isInteractiveGuiHost(host) then
				continue
			end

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
				if coreChamber and desc:IsDescendantOf(coreChamber) then
					continue
				end
				local ln = string.lower(desc.Name)
				local isArchSlab = string.find(ln, "wall", 1, true) ~= nil
					or string.find(ln, "floor", 1, true) ~= nil
					or string.find(ln, "ceil", 1, true) ~= nil
				if isArchSlab then
					continue
				end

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
					if inWorkshop and not isRedAccent and luma > 0.44 then
						if desc:IsA("UnionOperation") then
							desc.UsePartColor = true
						end
						desc.Color = rawPropCol:Lerp(Color3.fromRGB(42, 46, 50), 0.80)
					elseif (not inWorkshop) and rawPropCol.R > 0.76 and rawPropCol.G > 0.76 and rawPropCol.B > 0.76 then
						desc.Color = Color3.fromRGB(128, 134, 140)
					end
				end
			end
		end
	end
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

-- Dual-layer stretched additive volumetric Beam shaft using the guaranteed built-in soft radial glow texture
local function attachVolumetricBeamPair(
	host: BasePart,
	name: string,
	length: number,
	width0: number,
	width1: number,
	colorSeq: ColorSequence,
	coreTopTrans: number,
	coreMidTrans: number
): { Beam }
	local tex = getSoftGlowTexture()
	local a0 = Instance.new("Attachment")
	a0.Name = name .. "_Top"
	a0.Position = Vector3.new(0, 0, 0)
	a0.Parent = host

	local a1 = Instance.new("Attachment")
	a1.Name = name .. "_Bot"
	a1.Position = Vector3.new(0, -length, 0)
	a1.Parent = host

	local function makeLayer(suffix: string, w0: number, w1: number, t0: number, tMid: number, tBot: number): Beam
		local b = Instance.new("Beam")
		b.Name = name .. suffix
		b.Attachment0 = a0
		b.Attachment1 = a1
		b.FaceCamera = true
		b.Segments = 8
		b.CurveSize0 = 0
		b.CurveSize1 = 0
		b.Width0 = w0
		b.Width1 = w1
		b.Color = colorSeq
		b.LightEmission = 1
		b.LightInfluence = 0
		b.Texture = tex
		b.TextureMode = Enum.TextureMode.Stretch
		b.TextureLength = 1
		b.TextureSpeed = 0
		b.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, t0),
			NumberSequenceKeypoint.new(0.28, tMid),
			NumberSequenceKeypoint.new(0.74, tBot),
			NumberSequenceKeypoint.new(1, 1),
		})
		b.Enabled = false
		b.Parent = host
		return b
	end

	local coreBeam = makeLayer("_Core", width0, width1, coreTopTrans, coreMidTrans, math.min(0.95, coreMidTrans + 0.16))
	local haloBeam = makeLayer(
		"_Halo",
		width0 * 1.55,
		width1 * 1.55,
		math.min(0.92, coreTopTrans + 0.18),
		math.min(0.95, coreMidTrans + 0.14),
		math.min(0.98, coreMidTrans + 0.22)
	)
	return { coreBeam, haloBeam }
end

-- Additive pre-warmed volumetric mist emitter using the default built-in soft radial glow texture (never fails to load)
local function attachVolumetricMist(
	host: BasePart,
	name: string,
	colorSeq: ColorSequence,
	sizeMin: number,
	sizeMax: number,
	peakTrans: number,
	speedMin: number,
	speedMax: number,
	spreadDeg: number,
	rate: number
): ParticleEmitter
	local pe = Instance.new("ParticleEmitter")
	pe.Name = name
	pe.Color = colorSeq
	pe.LightEmission = 1
	pe.LightInfluence = 0
	pe.LockedToPart = true
	pe.Size = NumberSequence.new({
		NumberSequenceKeypoint.new(0, sizeMin),
		NumberSequenceKeypoint.new(0.5, sizeMax),
		NumberSequenceKeypoint.new(1, sizeMax * 1.15),
	})
	pe.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 1),
		NumberSequenceKeypoint.new(0.10, peakTrans),
		NumberSequenceKeypoint.new(0.72, math.min(0.96, peakTrans + 0.06)),
		NumberSequenceKeypoint.new(1, 1),
	})
	pe.Lifetime = NumberRange.new(7, 11)
	pe.Rate = rate
	pe.Speed = NumberRange.new(speedMin, speedMax)
	pe.EmissionDirection = Enum.NormalId.Bottom
	pe.SpreadAngle = Vector2.new(spreadDeg, spreadDeg)
	pe.RotSpeed = NumberRange.new(-6, 6)
	pe.Rotation = NumberRange.new(0, 360)
	pe.Enabled = false
	pe.Parent = host
	return pe
end

local function setVolumeFxActive(fx: VolumeFx?, enabled: boolean, isAct3: boolean?, reduced: boolean?)
	if not fx then
		return
	end
	local colSeq = if isAct3 then ACT3_VOL_COLOR_SEQ else fx.baseColorSeq
	for _, b in ipairs(fx.beams) do
		if b.Parent then
			b.Color = colSeq
			b.Enabled = enabled
		end
	end
	for _, pe in ipairs(fx.emitters) do
		if pe.Parent then
			pe.Color = colSeq
			pe.TimeScale = if reduced then 0.25 else 1.0
			local wasEnabled = pe.Enabled
			pe.Enabled = enabled
			if enabled and not wasEnabled and fx.burstCount > 0 then
				pe:Emit(fx.burstCount)
			elseif not enabled then
				pe:Clear()
			end
		end
	end
end

local function setupSignageGrazeLights(mapFolder: Instance)
	-- Focused practical graze lights above hero signs: SECTOR 0, IT SOUNDS LIKE US (00), DO NOT MAKE NOISE (02), COUNT YOUR TEAMMATES (04)
	local placedPositions: { Vector3 } = {}
	local function tooClose(pos: Vector3): boolean
		for _, p in ipairs(placedPositions) do
			if (p - pos).Magnitude < 5.0 then
				return true
			end
		end
		return false
	end

	local function addGraze(
		host: BasePart,
		face: Enum.NormalId,
		tag: string,
		col: Color3,
		brightness: number,
		angle: number,
		range: number
	)
		local localAxis = Vector3.FromNormalId(face)
		local halfDepth = math.abs(localAxis.X) * host.Size.X * 0.5
			+ math.abs(localAxis.Y) * host.Size.Y * 0.5
			+ math.abs(localAxis.Z) * host.Size.Z * 0.5
		local worldNormal = host.CFrame:VectorToWorldSpace(localAxis)
		local yLift = math.clamp(host.Size.Y * 0.35 + 1.1, 1.8, 3.0)
		local grazePos = host.Position + worldNormal * (halfDepth + 1.65) + Vector3.new(0, yLift, 0)
		if tooClose(grazePos) then
			return
		end
		table.insert(placedPositions, grazePos)

		local gHost = spawnLocalFxHost("RZ_SignGraze_" .. tag, grazePos)
		local spot = Instance.new("SpotLight")
		spot.Name = "RZ_SignGrazeSpot"
		spot.Face = Enum.NormalId.Bottom
		spot.Color = col
		spot.Brightness = brightness
		spot.Angle = angle
		spot.Range = range
		spot.Shadows = false
		spot.Parent = gHost
	end

	for _, desc in ipairs(mapFolder:GetDescendants()) do
		if desc:IsA("SurfaceGui") and desc.Parent and desc.Parent:IsA("BasePart") then
			local host = desc.Parent
			local combined = string.upper(host.Name .. " " .. desc.Name)
			for _, lbl in ipairs(desc:GetDescendants()) do
				if lbl:IsA("TextLabel") then
					combined = combined .. " " .. string.upper(lbl.Text)
				end
			end
			if string.find(combined, "SECTOR 0", 1, true) ~= nil then
				addGraze(host, desc.Face, "Sector0", Color3.fromRGB(142, 206, 242), 2.9, 62, 12)
			elseif
				string.find(combined, "SOUNDS LIKE US", 1, true) ~= nil
				or string.find(combined, "FOLLOW THE VOICE", 1, true) ~= nil
			then
				addGraze(host, desc.Face, "SoundsLikeUs", Color3.fromRGB(255, 160, 72), 2.7, 56, 11)
			elseif
				string.find(combined, "MAKE NOISE", 1, true) ~= nil
				or string.find(combined, "DO NOT MAKE", 1, true) ~= nil
			then
				addGraze(host, desc.Face, "DoNotMakeNoise", Color3.fromRGB(255, 166, 78), 2.7, 54, 10)
			elseif
				string.find(combined, "COUNT YOUR", 1, true) ~= nil
				or string.find(combined, "TEAMMATE", 1, true) ~= nil
			then
				addGraze(host, desc.Face, "CountTeammates", Color3.fromRGB(255, 156, 68), 2.9, 58, 11)
			end
		elseif desc:IsA("Decal") and desc.Parent and desc.Parent:IsA("BasePart") then
			local host = desc.Parent
			local combined = string.upper(host.Name .. " " .. desc.Name)
			if string.find(combined, "SECTOR", 1, true) ~= nil and string.find(combined, "0", 1, true) ~= nil then
				addGraze(host, desc.Face, "Sector0Decal", Color3.fromRGB(142, 206, 242), 2.9, 62, 12)
			elseif string.find(combined, "NOISE", 1, true) ~= nil then
				addGraze(host, desc.Face, "NoiseDecal", Color3.fromRGB(255, 166, 78), 2.7, 54, 10)
			elseif string.find(combined, "SOUNDS", 1, true) ~= nil then
				addGraze(host, desc.Face, "SoundsDecal", Color3.fromRGB(255, 160, 72), 2.7, 56, 11)
			elseif string.find(combined, "TEAMMATE", 1, true) ~= nil then
				addGraze(host, desc.Face, "TeammateDecal", Color3.fromRGB(255, 156, 68), 2.9, 58, 11)
			end
		end
	end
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

local function detectKeyLandmarks(mapFolder: Instance)
	workshopCenter = nil
	engineDampenerPos = nil
	local inter = mapFolder:FindFirstChild("Interactive")
	if not inter then
		return
	end

	local dampeners = inter:FindFirstChild("Dampeners")
	if dampeners then
		for _, dModel in ipairs(dampeners:GetChildren()) do
			local dPart: BasePart? = nil
			if dModel:IsA("Model") then
				dPart = dModel.PrimaryPart or dModel:FindFirstChildWhichIsA("BasePart", true)
			elseif dModel:IsA("BasePart") then
				dPart = dModel
			end
			if not dPart then
				continue
			end
			local p = dPart.Position
			local ln = string.lower(dModel.Name)
			if string.find(ln, "01", 1, true) ~= nil or (p.X < -24 and p.Z >= 50 and p.Z < 120) then
				engineDampenerPos = p
				break
			end
		end
	end

	local fuses = inter:FindFirstChild("FuseCells")
	if fuses then
		local fallbackPos: Vector3? = nil
		for _, cell in ipairs(fuses:GetChildren()) do
			local host: BasePart? = nil
			if cell:IsA("Model") then
				host = cell.PrimaryPart or cell:FindFirstChildWhichIsA("BasePart", true)
			elseif cell:IsA("BasePart") then
				host = cell
			end
			if not host then
				continue
			end

			local ln = string.lower(cell.Name)
			local prompt = cell:FindFirstChildWhichIsA("ProximityPrompt", true)
			local pText = if prompt then string.lower(prompt.ObjectText) else ""
			local isWorkshopFuse = string.find(ln, "01", 1, true) ~= nil
				or string.find(ln, "workshop", 1, true) ~= nil
				or string.find(pText, "workshop", 1, true) ~= nil
				or string.find(pText, "01", 1, true) ~= nil
			if isWorkshopFuse then
				workshopCenter = host.Position
				break
			end
			if host.Position.X < 0 and host.Position.Z < 100 then
				fallbackPos = host.Position
			end
		end
		if not workshopCenter then
			workshopCenter = fallbackPos
		end
	end
end

local function setupCornerBounces(mapFolder: Instance)
	-- Local short-range cool bounce into 00 spawn foreground corner + vertical corner pocket rim + 02 warm workbench key & doorway rim
	local spawnHost = spawnLocalFxHost("RZ_SpawnCornerBounce", Vector3.new(-4.8, -293.5, 5.0))
	local spawnBounce = Instance.new("PointLight")
	spawnBounce.Name = "RZ_SpawnForegroundBounce"
	spawnBounce.Color = Color3.fromRGB(116, 174, 216)
	spawnBounce.Brightness = 1.05
	spawnBounce.Range = 14
	spawnBounce.Shadows = false
	spawnBounce.Parent = spawnHost

	-- Faint grazing cool rim breaking up the dead-black corner pocket between SECTOR 0 wall and IT SOUNDS LIKE US pillar (00)
	local pocketHost = spawnLocalFxHost("RZ_SpawnCornerPocketRim", Vector3.new(-2.2, -293.0, 9.8))
	local pocketRim = Instance.new("PointLight")
	pocketRim.Name = "RZ_SpawnPocketRim"
	pocketRim.Color = Color3.fromRGB(108, 178, 224)
	pocketRim.Brightness = 1.15
	pocketRim.Range = 13
	pocketRim.Shadows = false
	pocketRim.Parent = pocketHost

	if workshopCenter then
		-- Tight cool rim strictly inside 02's left doorway
		local doorHost = spawnLocalFxHost("RZ_WorkshopDoorRim", workshopCenter + Vector3.new(-9.5, 2.8, -5.0))
		local doorRim = Instance.new("PointLight")
		doorRim.Name = "RZ_WorkshopDoorBounce"
		doorRim.Color = Color3.fromRGB(92, 166, 218)
		doorRim.Brightness = 0.45
		doorRim.Range = 10
		doorRim.Shadows = false
		doorRim.Parent = doorHost

		-- Focused warm pool directly over the NW Workshop workbench (02) contrasting against the cool blue-teal room shadow base
		local benchPos: Vector3? = nil
		local bestDist = 14
		for _, desc in ipairs(mapFolder:GetDescendants()) do
			if desc:IsA("BasePart") then
				local ln = string.lower(desc.Name)
				if
					string.find(ln, "bench", 1, true) ~= nil
					or string.find(ln, "table", 1, true) ~= nil
					or string.find(ln, "desk", 1, true) ~= nil
				then
					local d = (desc.Position - workshopCenter).Magnitude
					if d < bestDist then
						bestDist = d
						benchPos = desc.Position
					end
				end
			end
		end
		local keyTarget = benchPos or (workshopCenter + Vector3.new(4.5, 0.5, 1.5))
		local benchHost = spawnLocalFxHost("RZ_WorkshopBenchKeyHost", keyTarget + Vector3.new(0, 6.8, 0))
		local benchSpot = Instance.new("SpotLight")
		benchSpot.Name = "RZ_WorkshopBenchKey"
		benchSpot.Face = Enum.NormalId.Bottom
		benchSpot.Color = Color3.fromRGB(255, 160, 62)
		benchSpot.Brightness = 5.6
		benchSpot.Angle = 44
		benchSpot.Range = 17
		benchSpot.Shadows = false
		benchSpot.Parent = benchHost
		table.insert(facilityLights, {
			light = benchSpot,
			part = benchHost,
			origBrightness = 5.6,
			origColor = benchSpot.Color,
			flickers = false,
			phaseOffset = 2.1,
			isHorrorLamp = false,
			canCastShadow = true,
			buzzSound = nil,
			shaftEnabled = false,
			shaftWasAct3 = false,
		})
	end
end

local function setupWetFloorSheen(arch: Instance)
	table.clear(wetFloorParts)
	wetFloorWasLowGfx = nil
	local coreChamber = arch:FindFirstChild("CoreChamber")
	local liftArrival = arch:FindFirstChild("LiftArrival")
	local folder = ensureLocalFxFolder()
	local lowGfx = LightingProfiles.IsGraphicsLow()

	for _, desc in ipairs(arch:GetDescendants()) do
		if not (desc:IsA("Part") and desc.Shape == Enum.PartType.Block) then
			continue
		end
		if desc.Transparency >= 0.5 then
			continue
		end
		if coreChamber and desc:IsDescendantOf(coreChamber) then
			continue
		end
		if liftArrival and desc:IsDescendantOf(liftArrival) then
			continue
		end

		local ln = string.lower(desc.Name)
		if
			string.find(ln, "water", 1, true) ~= nil
			or string.find(ln, "flood", 1, true) ~= nil
			or string.find(ln, "puddle", 1, true) ~= nil
		then
			continue
		end

		local mv = desc.MaterialVariant
		local isConcreteFloor = mv == "RZ_ConcreteFloor"
			or (string.find(ln, "floor", 1, true) ~= nil and desc.Material == Enum.Material.Concrete)
		local isDiamondFloor = mv == "RZ_RustedDiamondPlate"
			or (string.find(ln, "floor", 1, true) ~= nil and desc.Material == Enum.Material.DiamondPlate)
		if not (isConcreteFloor or isDiamondFloor) then
			continue
		end

		local sz = desc.Size
		if sz.Y > 2.6 or sz.X < 4 or sz.Z < 4 then
			continue
		end
		if desc.CFrame.UpVector.Y < 0.95 then
			continue
		end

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

local function boostFuseCellLanterns(mapFolder: Instance)
	table.clear(fuseHalos)
	local inter = mapFolder:FindFirstChild("Interactive")
	local fuses = if inter then inter:FindFirstChild("FuseCells") else nil
	if not fuses then
		return
	end

	local warmMistSeq = ColorSequence.new(Color3.fromRGB(255, 142, 40))
	for _, cell in ipairs(fuses:GetChildren()) do
		local host: BasePart? = nil
		if cell:IsA("Model") then
			host = cell.PrimaryPart or cell:FindFirstChildWhichIsA("BasePart", true)
		elseif cell:IsA("BasePart") then
			host = cell
		end
		if not host then
			continue
		end

		local existing = host:FindFirstChild("RZ_FuseWarmGlow")
		local pl: PointLight
		if existing and existing:IsA("PointLight") then
			pl = existing
		else
			pl = Instance.new("PointLight")
			pl.Name = "RZ_FuseWarmGlow"
			pl.Parent = host
		end
		-- Internal lantern glow (Shadows = false so the solid metal lantern housing never occludes its own light!)
		pl.Color = Color3.fromRGB(255, 148, 42)
		pl.Brightness = 5.5
		pl.Range = 11
		pl.Shadows = false

		-- Unobstructed external bounce PointLights just outside the Fuse Cell housing so a clear warm pool hits the floor & bench underside (02)
		local floorBounceHost = spawnLocalFxHost("RZ_FuseFloorBounceHost", host.Position + Vector3.new(0.7, 0.85, 0.2))
		local floorBounce = Instance.new("PointLight")
		floorBounce.Name = "RZ_FuseFloorBounce"
		floorBounce.Color = Color3.fromRGB(255, 136, 32)
		floorBounce.Brightness = 6.2
		floorBounce.Range = 16
		floorBounce.Shadows = false
		floorBounce.Parent = floorBounceHost

		local underBenchHost = spawnLocalFxHost("RZ_FuseBenchUnderHost", host.Position + Vector3.new(2.2, 0.55, 0.4))
		local underBench = Instance.new("PointLight")
		underBench.Name = "RZ_FuseBenchUnderBounce"
		underBench.Color = Color3.fromRGB(255, 128, 28)
		underBench.Brightness = 3.8
		underBench.Range = 12
		underBench.Shadows = false
		underBench.Parent = underBenchHost

		local fxHost = spawnLocalFxHost("RZ_FuseMistHost", host.Position + Vector3.new(0, 0.5, 0))
		local pe = attachVolumetricMist(fxHost, "RZ_FuseWarmMist", warmMistSeq, 1.6, 2.8, 0.80, 0.06, 0.16, 180, 2.0)

		table.insert(fuseHalos, {
			part = host,
			light = pl,
			fx = {
				beams = {},
				emitters = { pe },
				baseColorSeq = warmMistSeq,
				burstCount = 5,
			},
			enabled = false,
		})
	end
end

local function setupCoreCyanSpill(mapFolder: Instance, arch: Instance, coreChamber: Instance?)
	coreAuraFx = nil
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
	if not orbPos then
		return
	end

	local host = spawnLocalFxHost("RZ_CoreCyanSpillHost", orbPos)

	local spill = Instance.new("PointLight")
	spill.Name = "RZ_CoreCyanSpill"
	spill.Color = Color3.fromRGB(48, 214, 248)
	spill.Brightness = 4.8
	spill.Range = 30
	spill.Shadows = false
	spill.Parent = host

	-- Flanking cyan bounce onto the inner rusted ring facets + cool cyan rim lights behind the rusted torus (03, core_orb untouched)
	local ringLightSpecs = {
		{
			name = "RZ_CoreRingCyanL",
			off = Vector3.new(-3.2, 1.5, -2.5),
			col = Color3.fromRGB(46, 218, 250),
			b = 3.8,
			r = 19,
		},
		{
			name = "RZ_CoreRingCyanR",
			off = Vector3.new(2.8, -1.2, -3.2),
			col = Color3.fromRGB(46, 218, 250),
			b = 3.8,
			r = 19,
		},
		{
			name = "RZ_CoreTorusRimL",
			off = Vector3.new(-3.6, 4.2, -7.8),
			col = Color3.fromRGB(68, 194, 240),
			b = 2.8,
			r = 20,
		},
		{
			name = "RZ_CoreTorusRimR",
			off = Vector3.new(3.8, 2.8, -7.4),
			col = Color3.fromRGB(68, 194, 240),
			b = 2.6,
			r = 20,
		},
	}
	for _, spec in ipairs(ringLightSpecs) do
		local rHost = spawnLocalFxHost(spec.name, orbPos + spec.off)
		local rPl = Instance.new("PointLight")
		rPl.Name = spec.name .. "_Light"
		rPl.Color = spec.col
		rPl.Brightness = spec.b
		rPl.Range = spec.r
		rPl.Shadows = false
		rPl.Parent = rHost
	end

	local cyanSeq = ColorSequence.new(Color3.fromRGB(58, 212, 248))
	local doorHazeSeq = ColorSequence.new(Color3.fromRGB(82, 164, 214))
	local coreBeams: { Beam } = {}
	local coreEmitters: { ParticleEmitter } = {}

	-- Visible volumetric cyan haze & dual-layer downward Beam shaft around and beneath the 03 orb (core_orb untouched)
	local orbFloor = raycastFloorBelow(orbPos, arch, 18)
	local orbShaftLen = if orbFloor then math.clamp(orbPos.Y - orbFloor.Y, 6.0, 14.0) else 11.5
	table.insert(
		coreEmitters,
		attachVolumetricMist(host, "RZ_CoreOrbHaze", cyanSeq, 4.5, 8.2, 0.80, 0.08, 0.22, 180, 2.6)
	)
	local underOrbHost = spawnLocalFxHost("RZ_CoreUnderOrbHazeHost", orbPos + Vector3.new(0, -3.2, 0))
	table.insert(
		coreEmitters,
		attachVolumetricMist(underOrbHost, "RZ_CoreUnderMist", cyanSeq, 3.6, 6.8, 0.82, 0.14, 0.32, 42, 2.2)
	)
	for _, b in
		ipairs(attachVolumetricBeamPair(host, "RZ_CoreOrbDownShaft", orbShaftLen, 3.0, 8.8, cyanSeq, 0.58, 0.72))
	do
		table.insert(coreBeams, b)
	end

	-- Visible cool haze cloud at the central doorway behind the orb (03 silhouette depth separation)
	local doorHost = spawnLocalFxHost("RZ_CoreDoorwayHazeHost", orbPos + Vector3.new(0, -1.2, -17.5))
	table.insert(
		coreEmitters,
		attachVolumetricMist(doorHost, "RZ_CoreDoorHaze", doorHazeSeq, 5.2, 9.0, 0.84, 0.06, 0.16, 180, 2.0)
	)

	-- Visible dual-layer downward cyan light shaft under the overhead cyan emitter in CoreChamber (never touches core_orb)
	if coreChamber then
		local overheadAdded = 0
		for _, desc in ipairs(coreChamber:GetDescendants()) do
			if overheadAdded >= 2 then
				break
			end
			if not (desc:IsA("BasePart") and desc.Material == Enum.Material.Neon) then
				continue
			end
			local ln = string.lower(desc.Name)
			if string.find(ln, "core_orb", 1, true) ~= nil or string.find(ln, "orb", 1, true) ~= nil then
				continue
			end
			if desc.Color.B > 0.65 and desc.Color.R < 0.55 and desc.Position.Y > orbPos.Y + 3.0 then
				local ovHost = spawnLocalFxHost("RZ_CoreOverheadShaftHost", desc.Position + Vector3.new(0, -0.35, 0))
				for _, b in
					ipairs(attachVolumetricBeamPair(ovHost, "RZ_CoreOverheadBeam", 13.0, 2.8, 9.2, cyanSeq, 0.54, 0.68))
				do
					table.insert(coreBeams, b)
				end
				table.insert(
					coreEmitters,
					attachVolumetricMist(ovHost, "RZ_CoreOverheadMist", cyanSeq, 2.8, 5.2, 0.82, 0.22, 0.48, 28, 2.0)
				)
				overheadAdded += 1
			end
		end
	end

	coreAuraFx = {
		beams = coreBeams,
		emitters = coreEmitters,
		baseColorSeq = cyanSeq,
		burstCount = 7,
	}
	coreSpillHost = host
end

local function setupSilhouetteRimLights(mapFolder: Instance)
	-- Focused pools + cool grazing rim lights on dampeners (01, 04), side wall panels (01), and shelving bay (04)
	local inter = mapFolder:FindFirstChild("Interactive")
	local dampeners = if inter then inter:FindFirstChild("Dampeners") else nil
	if not dampeners then
		return
	end

	local coolRimCol = Color3.fromRGB(92, 178, 236)
	for _, dModel in ipairs(dampeners:GetChildren()) do
		local dPart: BasePart? = nil
		if dModel:IsA("Model") then
			dPart = dModel.PrimaryPart or dModel:FindFirstChildWhichIsA("BasePart", true)
		elseif dModel:IsA("BasePart") then
			dPart = dModel
		end
		if not dPart then
			continue
		end

		local p = dPart.Position
		local isEngine = p.X < -24 and p.Z >= 50 and p.Z < 120
		local isArchive = p.Z >= 122 and p.Z <= 165
		if isEngine then
			-- Cool rim light behind Engine Dampener #1 to pop its silhouette off the back wall
			local rimBackHost = spawnLocalFxHost("RZ_RimHost_" .. dModel.Name, p + Vector3.new(0.0, 4.6, 4.8))
			local rimBack = Instance.new("PointLight")
			rimBack.Name = "RZ_GrazingRim"
			rimBack.Color = coolRimCol
			rimBack.Brightness = 1.65
			rimBack.Range = 16
			rimBack.Shadows = false
			rimBack.Parent = rimBackHost

			-- Focused overhead warm pool strictly on the central Engine Dampener #1 column & copper coils (01)
			local keyHost = spawnLocalFxHost("RZ_EngineDampKeyHost", p + Vector3.new(0.0, 8.0, 0.0))
			local keySpot = Instance.new("SpotLight")
			keySpot.Name = "RZ_EngineDampKey"
			keySpot.Face = Enum.NormalId.Bottom
			keySpot.Color = Color3.fromRGB(255, 176, 94)
			keySpot.Brightness = 6.8
			keySpot.Angle = 56
			keySpot.Range = 20
			keySpot.Shadows = false
			keySpot.Parent = keyHost

			-- Short-range warm body-sculpting fills around the dampener so its front louvers & copper rings NEVER crush to black
			local bodySpecs = {
				{ off = Vector3.new(0.0, 2.6, -4.2), b = 2.4 },
				{ off = Vector3.new(0.0, 2.6, 4.2), b = 2.4 },
				{ off = Vector3.new(4.2, 2.6, 0.0), b = 2.0 },
			}
			for _, bs in ipairs(bodySpecs) do
				local bHost = spawnLocalFxHost("RZ_EngineDampBodyKey", p + bs.off)
				local bPl = Instance.new("PointLight")
				bPl.Name = "RZ_DampBodyKey"
				bPl.Color = Color3.fromRGB(255, 186, 114)
				bPl.Brightness = bs.b
				bPl.Range = 10
				bPl.Shadows = false
				bPl.Parent = bHost
			end

			-- Faint cool grazing rims beside both dark side wall panels in 01 to catch bevel speculars
			for _, sideX in ipairs({ -11.0, 11.0 }) do
				local sideHost = spawnLocalFxHost("RZ_EngineSidePanelRim", p + Vector3.new(sideX, 3.2, -2.0))
				local sideRim = Instance.new("PointLight")
				sideRim.Name = "RZ_SidePanelRim"
				sideRim.Color = Color3.fromRGB(96, 180, 232)
				sideRim.Brightness = 1.15
				sideRim.Range = 14
				sideRim.Shadows = false
				sideRim.Parent = sideHost
			end
		elseif isArchive then
			-- Cool rim light behind foreground 04 dampener separating its louvered housing from midground concrete
			local dampBackHost = spawnLocalFxHost("RZ_ArchiveDampBackRim", p + Vector3.new(0.0, 4.2, 4.4))
			local dampBack = Instance.new("PointLight")
			dampBack.Name = "RZ_ArchiveDampRim"
			dampBack.Color = coolRimCol
			dampBack.Brightness = 1.90
			dampBack.Range = 18
			dampBack.Shadows = false
			dampBack.Parent = dampBackHost

			-- Cool grazing rims & edge speculars breaking up the dark shelving bay in 04
			local shelfHost = spawnLocalFxHost("RZ_RimHost_" .. dModel.Name, p + Vector3.new(-9.0, 4.0, -2.5))
			local shelfRim = Instance.new("PointLight")
			shelfRim.Name = "RZ_GrazingRim"
			shelfRim.Color = Color3.fromRGB(104, 186, 238)
			shelfRim.Brightness = 1.65
			shelfRim.Range = 22
			shelfRim.Shadows = false
			shelfRim.Parent = shelfHost

			local shelfEdgeHost = spawnLocalFxHost("RZ_ArchiveShelfEdgeRim", p + Vector3.new(-8.2, 1.8, -6.5))
			local shelfEdge = Instance.new("PointLight")
			shelfEdge.Name = "RZ_ShelfEdgeRim"
			shelfEdge.Color = Color3.fromRGB(118, 192, 240)
			shelfEdge.Brightness = 1.35
			shelfEdge.Range = 16
			shelfEdge.Shadows = false
			shelfEdge.Parent = shelfEdgeHost

			local gapHost = spawnLocalFxHost("RZ_ArchiveGapRim", p + Vector3.new(-2.0, 3.6, 12.0))
			local gapRim = Instance.new("PointLight")
			gapRim.Name = "RZ_GrazingRimGap"
			gapRim.Color = coolRimCol
			gapRim.Brightness = 0.90
			gapRim.Range = 22
			gapRim.Shadows = false
			gapRim.Parent = gapHost
		end
	end
end

local function bindCoreRedAccents(coreChamber: Instance?, coreSystem: Instance?)
	for _, c in ipairs(coreRedConns) do
		c:Disconnect()
	end
	table.clear(coreRedConns)
	table.clear(coreRedEntries)
	coreRedWasAct3 = nil

	local containers: { Instance } = {}
	if coreChamber then
		table.insert(containers, coreChamber)
	end
	if coreSystem then
		table.insert(containers, coreSystem)
	end
	if #containers == 0 then
		return
	end

	local folder = ensureLocalFxFolder()
	local addedBounceCount = 0
	for _, root in ipairs(containers) do
		for _, desc in ipairs(root:GetDescendants()) do
			if not desc:IsA("BasePart") then
				continue
			end
			local ln = string.lower(desc.Name)
			-- Never touch core_orb or any core sphere part (owned by map)
			if string.find(ln, "core_orb", 1, true) ~= nil or string.find(ln, "orb", 1, true) ~= nil then
				continue
			end
			local isRedNeon = desc.Material == Enum.Material.Neon
				and desc.Color.R > 0.72
				and desc.Color.G < 0.35
				and desc.Color.B < 0.35
			local isBeacon = desc.Name == "AlarmBeacon"
			if isBeacon or isRedNeon then
				local rawColAttr = desc:GetAttribute("RZ_OrigCoreRedColor")
				local rawCol: Color3 = if typeof(rawColAttr) == "Color3" then rawColAttr else desc.Color
				if typeof(rawColAttr) ~= "Color3" then
					desc:SetAttribute("RZ_OrigCoreRedColor", rawCol)
				end

				-- Refine oversized glowing red console faces (03) into dark metal bezels with sleek recessed indicator strips + local spill
				local stripPart: BasePart? = nil
				local lightHost: BasePart = desc
				if isRedNeon and not isBeacon and desc.Size.Magnitude >= 1.2 then
					local sz = desc.Size
					desc.Material = Enum.Material.Metal
					desc.Color = Color3.fromRGB(26, 30, 34)

					local stripSize: Vector3
					local stripOffset = Vector3.new(0, math.min(sz.Y * 0.18, 0.35), 0)
					if sz.X <= sz.Z and sz.X <= sz.Y then
						stripSize = Vector3.new(
							sz.X + 0.04,
							math.clamp(sz.Y * 0.16, 0.14, 0.26),
							math.clamp(sz.Z * 0.74, 0.5, 2.2)
						)
					elseif sz.Z <= sz.X and sz.Z <= sz.Y then
						stripSize = Vector3.new(
							math.clamp(sz.X * 0.74, 0.5, 2.2),
							math.clamp(sz.Y * 0.16, 0.14, 0.26),
							sz.Z + 0.04
						)
					else
						stripSize = Vector3.new(
							math.clamp(sz.X * 0.74, 0.5, 2.2),
							math.clamp(sz.Y * 0.18, 0.14, 0.26),
							math.clamp(sz.Z * 0.74, 0.5, 2.2)
						)
					end

					local sp = Instance.new("Part")
					sp.Name = "RZ_CoreIndicatorStrip"
					sp.Anchored = true
					sp.CanCollide = false
					sp.CanQuery = false
					sp.CanTouch = false
					sp.CastShadow = false
					sp.Material = Enum.Material.Neon
					sp.Color = Color3.fromRGB(238, 42, 34)
					sp.Size = stripSize
					sp.CFrame = desc.CFrame * CFrame.new(stripOffset)
					sp.Parent = folder
					table.insert(localFxHosts, sp)
					stripPart = sp
					lightHost = sp

					-- Mirror server PhasePanel state color changes (e.g. primed green/cyan) onto the recessed indicator strip
					local conn = desc:GetPropertyChangedSignal("Color"):Connect(function()
						if not (desc.Parent and sp.Parent) then
							return
						end
						local c = desc.Color
						if c.G > 0.45 or c.B > 0.45 then
							sp.Color = c
							desc.Color = Color3.fromRGB(26, 30, 34)
							local sPl = sp:FindFirstChildOfClass("PointLight")
							if sPl then
								sPl.Color = c
							end
						end
					end)
					table.insert(coreRedConns, conn)
				end

				local pl = desc:FindFirstChildOfClass("PointLight")
				if not pl and isRedNeon and addedBounceCount < 12 then
					local bounce = Instance.new("PointLight")
					bounce.Name = "RZ_CoreRedBounce"
					bounce.Color = Color3.fromRGB(242, 42, 32)
					bounce.Brightness = 1.90
					bounce.Range = 8.5
					bounce.Shadows = false
					bounce.Parent = lightHost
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
					strip = stripPart,
					light = pl,
					origBrightness = rawPlB,
				})
			end
		end
	end
end

local function syncCoreRedAccents(isAct3: boolean)
	if coreRedWasAct3 == isAct3 then
		return
	end
	coreRedWasAct3 = isAct3
	for _, item in ipairs(coreRedEntries) do
		if not item.part.Parent then
			continue
		end
		local targetGlowPart = if item.strip and item.strip.Parent then item.strip else item.part
		if isAct3 then
			targetGlowPart.Color = item.origColor
			if item.light and item.light.Parent and item.origBrightness then
				item.light.Brightness = item.origBrightness
			end
		else
			targetGlowPart.Color = Color3.fromRGB(238, 42, 34)
			if item.light and item.light.Parent and item.origBrightness then
				item.light.Color = Color3.fromRGB(242, 42, 32)
				if item.light.Name == "RZ_CoreRedBounce" then
					item.light.Brightness = 1.90
					item.light.Range = 8.5
				else
					item.light.Brightness = math.clamp(item.origBrightness * 0.72, 1.45, 2.2)
					item.light.Range = math.min(item.light.Range, 9.5)
				end
			end
		end
	end
end

local function clearFacilityLights()
	for _, c in ipairs(coreRedConns) do
		c:Disconnect()
	end
	table.clear(coreRedConns)
	for _, entry in ipairs(facilityLights) do
		if entry.buzzSound and entry.buzzSound.Parent then
			entry.buzzSound:Stop()
			entry.buzzSound:Destroy()
		end
		setVolumeFxActive(entry.volumeFx, false, false, false)
	end
	table.clear(facilityLights)
	table.clear(coreRedEntries)
	coreRedWasAct3 = nil
	for _, fh in ipairs(fuseHalos) do
		setVolumeFxActive(fh.fx, false, false, false)
		if fh.light.Parent then
			fh.light.Shadows = false
		end
	end
	table.clear(fuseHalos)
	setVolumeFxActive(coreAuraFx, false, false, false)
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
	coreAuraFx = nil
	coreSpillHost = nil
	coreAuraEnabled = false
	workshopCenter = nil
	engineDampenerPos = nil
end

local function bindMapLights(mapFolder: Instance)
	clearFacilityLights()
	local arch = mapFolder:FindFirstChild("Architecture")
	if not arch then
		return
	end

	local coreChamber = arch:FindFirstChild("CoreChamber")
	local inter = mapFolder:FindFirstChild("Interactive")
	local coreSystem = if inter then inter:FindFirstChild("CoreSystem") else nil

	detectKeyLandmarks(mapFolder)
	tuneWallSignsAndPosters(mapFolder)
	setupSignageGrazeLights(mapFolder)
	setupCornerBounces(mapFolder)
	setupWetFloorSheen(arch)
	boostFuseCellLanterns(mapFolder)
	setupCoreCyanSpill(mapFolder, arch, coreChamber)
	setupSilhouetteRimLights(mapFolder)

	bindCoreRedAccents(coreChamber, coreSystem)
	syncCoreRedAccents(tostring(Shared:GetAttribute("MatchState") or "Act1") == "Act3")

	local soundService = game:GetService("SoundService")
	local audioFolder = soundService:FindFirstChild("RZ_Audio")
	local buzzTpl = if audioFolder then audioFolder:FindFirstChild("FluorescentBuzz") else nil

	-- Pass 1: Couple every visible ceiling fluorescent (slanted 04 cyan strip, 00 corridor tube, 02 workbench overhead)
	-- to an unrotated world-downward SpotLight so slanted/angled fixtures cast real floor pools & sheen + subtle cool haze cones
	local handledFixtures: { [BasePart]: boolean } = {}
	local workshopKeyAssigned = false
	local idx = 0
	for _, desc in ipairs(arch:GetDescendants()) do
		if not (desc:IsA("BasePart") and desc.Material == Enum.Material.Neon) then
			continue
		end
		if desc.Name == "AlarmBeacon" then
			continue
		end
		if coreChamber and desc:IsDescendantOf(coreChamber) then
			continue
		end
		local rawPartColAttr = desc:GetAttribute("RZ_OrigPartColor")
		local rawPartCol: Color3 = if typeof(rawPartColAttr) == "Color3" then rawPartColAttr else desc.Color
		if typeof(rawPartColAttr) ~= "Color3" then
			desc:SetAttribute("RZ_OrigPartColor", rawPartCol)
		end
		local isRed = rawPartCol.R > 0.75 and rawPartCol.G < 0.45
		local isWarm = (not isRed) and (rawPartCol.R - rawPartCol.B) > 0.08
		local avgLuma = (rawPartCol.R + rawPartCol.G + rawPartCol.B) / 3
		local maxChan = math.max(rawPartCol.R, rawPartCol.G, rawPartCol.B)
		if (not isRed) and not isWarm and avgLuma > 0.45 and maxChan > 0.60 then
			local pos = desc.Position
			local inWorkshop = isInsideNamedAncestor(desc, "workshop") or isInWorkshopBounds(pos)
			local inEngine = pos.X < -18 and pos.Z >= 45 and pos.Z <= 125
			local isCyanStrip = (rawPartCol.B - rawPartCol.R) > 0.15
			local cf = desc.CFrame
			local sz = desc.Size
			local worldXExtent = math.abs(cf.XVector.X) * sz.X
				+ math.abs(cf.YVector.X) * sz.Y
				+ math.abs(cf.ZVector.X) * sz.Z
			local worldYExtent = math.abs(cf.XVector.Y) * sz.X
				+ math.abs(cf.YVector.Y) * sz.Y
				+ math.abs(cf.ZVector.Y) * sz.Z
			local worldZExtent = math.abs(cf.XVector.Z) * sz.X
				+ math.abs(cf.YVector.Z) * sz.Y
				+ math.abs(cf.ZVector.Z) * sz.Z
			local worldXZExtent = math.max(worldXExtent, worldZExtent)
			local isCompactEngineSconce = inEngine and worldXZExtent < 1.8 and worldYExtent < 1.8
			local isOverheadStrip = not isCompactEngineSconce
				and ((worldYExtent <= worldXZExtent * 0.85) or (pos.Y >= -291.0 and worldYExtent <= 3.5))

			if isCompactEngineSconce then
				-- Restore 01 bulkhead sconce warm bloom & grounded wall/floor pools + downward cone along the red pipes
				desc.Color = Color3.fromRGB(255, 226, 172)
				for _, child in ipairs(desc:GetChildren()) do
					if child:IsA("PointLight") then
						local rb = tonumber(child:GetAttribute("RZ_OrigBrightness"))
						if not rb then
							rb = child.Brightness
							child:SetAttribute("RZ_OrigBrightness", rb)
						end
						local rr = tonumber(child:GetAttribute("RZ_OrigRange"))
						if not rr then
							rr = child.Range
							child:SetAttribute("RZ_OrigRange", rr)
						end
						child.Brightness = math.clamp((rb :: number) * 1.15, 1.15, 2.5)
						child.Range = math.clamp(rr :: number, 16, 22)
						child.Color = Color3.fromRGB(255, 188, 112)
					end
				end
				local sconceHost = spawnLocalFxHost("RZ_EngineSconceDownHost", pos + Vector3.new(0, -0.35, 0))
				local sconceSpot = Instance.new("SpotLight")
				sconceSpot.Name = "RZ_SconceDownPool"
				sconceSpot.Face = Enum.NormalId.Bottom
				sconceSpot.Color = Color3.fromRGB(255, 178, 96)
				sconceSpot.Brightness = 5.2
				sconceSpot.Angle = 62
				sconceSpot.Range = 22
				sconceSpot.Shadows = false
				sconceSpot.Parent = sconceHost

				idx += 1
				handledFixtures[desc] = true
				table.insert(facilityLights, {
					light = sconceSpot,
					part = desc,
					origBrightness = 5.2,
					origColor = sconceSpot.Color,
					flickers = false,
					phaseOffset = idx * 1.73,
					isHorrorLamp = false,
					canCastShadow = true,
					buzzSound = nil,
					shaftEnabled = false,
					shaftWasAct3 = false,
				})
				continue
			end

			desc.Color = if inWorkshop and workshopKeyAssigned
				then Color3.fromRGB(62, 76, 86)
				elseif isCyanStrip then Color3.fromRGB(108, 198, 232)
				else Color3.fromRGB(122, 162, 188)

			if isOverheadStrip then
				-- Keep native light healthy enough to avoid crushing 00; cut hard inside Workshop 02
				for _, child in ipairs(desc:GetChildren()) do
					if child:IsA("PointLight") or child:IsA("SurfaceLight") then
						local rb = tonumber(child:GetAttribute("RZ_OrigBrightness"))
						if not rb then
							rb = child.Brightness
							child:SetAttribute("RZ_OrigBrightness", rb)
						end
						local mul = if inWorkshop then 0.08 else 0.34
						child.Brightness = math.clamp((rb :: number) * mul, 0.08, 0.45)
					end
				end

				local allowWorkshopKey = (not inWorkshop) or not workshopKeyAssigned
				if inWorkshop and allowWorkshopKey then
					workshopKeyAssigned = true
				end

				-- World-aligned host guarantees Face = Bottom aims straight DOWN even on slanted strips (04) and angled tubes (00)
				local downHost = spawnLocalFxHost("RZ_FixtureDownHost", pos + Vector3.new(0, -0.35, 0))
				local poolSpot = Instance.new("SpotLight")
				poolSpot.Name = "RZ_FixturePool"
				poolSpot.Face = Enum.NormalId.Bottom
				local poolB = if not allowWorkshopKey then 0.10 elseif inWorkshop then 4.20 else 8.50
				poolSpot.Brightness = poolB
				poolSpot.Angle = if inWorkshop then 40 else 68
				poolSpot.Range = if inWorkshop then 16 else 32
				poolSpot.Color = if inWorkshop
					then Color3.fromRGB(255, 162, 68)
					elseif isCyanStrip then Color3.fromRGB(96, 198, 255)
					else Color3.fromRGB(132, 206, 248)
				poolSpot.Shadows = false
				poolSpot.Parent = downHost

				local tubeFx: VolumeFx? = nil
				if allowWorkshopKey then
					if not inWorkshop then
						-- Matching ceiling spill right beside the 04 blue panel & 00 tube
						local cb = Instance.new("PointLight")
						cb.Name = "RZ_CeilBounce"
						cb.Color = if isCyanStrip then Color3.fromRGB(108, 200, 252) else Color3.fromRGB(122, 192, 238)
						cb.Brightness = 1.90
						cb.Range = 14
						cb.Shadows = false
						cb.Parent = downHost
					end

					local w0 = math.clamp(worldXZExtent * 0.55 + 1.4, 2.8, 4.2)
					local w1 = if inWorkshop then math.clamp(w0 * 1.9, 4.8, 6.4) else math.clamp(w0 * 2.7, 8.2, 10.8)
					local floorHit = raycastFloorBelow(pos, arch, 16)
					local defaultLen = if inWorkshop then 7.2 else (if isCyanStrip then 11.5 else 9.5)
					local shaftLen = if floorHit then math.clamp(pos.Y - floorHit.Y - 0.35, 5.0, 14.0) else defaultLen
					local stripSeq = ColorSequence.new(
						if inWorkshop
							then Color3.fromRGB(255, 162, 68)
							elseif isCyanStrip then Color3.fromRGB(72, 204, 255)
							else Color3.fromRGB(96, 198, 250)
					)
					local beams =
						attachVolumetricBeamPair(downHost, "RZ_TubeShaftBeam", shaftLen, w0, w1, stripSeq, 0.56, 0.70)
					local mist = attachVolumetricMist(
						downHost,
						"RZ_TubeShaftMist",
						stripSeq,
						2.6,
						4.8,
						0.82,
						0.22,
						0.48,
						26,
						2.0
					)
					tubeFx = {
						beams = beams,
						emitters = { mist },
						baseColorSeq = stripSeq,
						burstCount = 5,
					}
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
					canCastShadow = allowWorkshopKey,
					buzzSound = nil,
					volumeFx = tubeFx,
					shaftEnabled = false,
					shaftWasAct3 = false,
				})
			end
		end
	end

	-- Pass 2: Remaining Architecture lights: shift 01 neutral-white pipe sconces toward cool + tighten into steep downward gradient pools
	for _, desc in ipairs(arch:GetDescendants()) do
		if desc:IsA("SurfaceLight") and desc.Parent and desc.Parent:IsA("BasePart") then
			if desc.Parent.Name == "AlarmBeacon" or handledFixtures[desc.Parent] then
				continue
			end
			local rawSB = tonumber(desc:GetAttribute("RZ_OrigBrightness"))
			if not rawSB then
				rawSB = desc.Brightness
				desc:SetAttribute("RZ_OrigBrightness", rawSB)
			end
			local inWorkshop = isInsideNamedAncestor(desc.Parent, "workshop")
				or isInWorkshopBounds(desc.Parent.Position)
			local mul = if inWorkshop then 0.08 else 0.44
			desc.Brightness = math.clamp((rawSB :: number) * mul, 0.08, 0.75)
			continue
		end

		if desc:IsA("PointLight") and desc.Parent and desc.Parent:IsA("BasePart") then
			if desc.Parent.Name == "AlarmBeacon" then
				continue
			end
			if desc.Name == "RZ_CoreRedBounce" or desc.Name == "RZ_SignSpill" or desc.Name == "RZ_CeilBounce" then
				continue
			end
			if handledFixtures[desc.Parent] then
				continue
			end
			if
				desc.Parent:IsDescendantOf(arch:FindFirstChild("LiftArrival") or arch)
				and desc.Parent.Name ~= "CeilingLight"
			then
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

			local tunedOrig: number
			local flickers: boolean
			local canShadow = false
			local forceWarmSconce = false
			if inWorkshop and not isWarmPractical then
				tunedOrig = math.clamp((rawB :: number) * 0.08, 0.06, 0.18)
				if (rawRange :: number) > 12 then
					desc.Range = 12
				end
				flickers = false
			elseif isCeilingTube and not isWarmPractical then
				tunedOrig = math.clamp((rawB :: number) * 0.44, 0.30, 0.75)
				if (rawRange :: number) > 20 then
					desc.Range = 20
				end
				flickers = (idx % 3 == 0)
				canShadow = true
			else
				-- Wall/pipe sconces (01): preserve bright warm bloom & grounded wall/floor pools + downward cone SpotLight
				flickers = false
				if not isRed then
					forceWarmSconce = true
					tunedOrig = math.clamp((rawB :: number) * 1.15, 1.15, 2.5)
					desc.Range = math.clamp(rawRange :: number, 16, 22)
					if hostPart.Material == Enum.Material.Neon then
						local rawHostColAttr = hostPart:GetAttribute("RZ_OrigSconceColor")
						if typeof(rawHostColAttr) ~= "Color3" then
							hostPart:SetAttribute("RZ_OrigSconceColor", hostPart.Color)
						end
						hostPart.Color = Color3.fromRGB(255, 226, 172)
					end
					local sconceDownHost =
						spawnLocalFxHost("RZ_SconceDownHost", hostPart.Position + Vector3.new(0, -0.35, 0))
					local sconceSpot = Instance.new("SpotLight")
					sconceSpot.Name = "RZ_SconceDownPool"
					sconceSpot.Face = Enum.NormalId.Bottom
					sconceSpot.Color = Color3.fromRGB(255, 178, 96)
					sconceSpot.Brightness = 5.2
					sconceSpot.Angle = 62
					sconceSpot.Range = 22
					sconceSpot.Shadows = false
					sconceSpot.Parent = sconceDownHost
					table.insert(facilityLights, {
						light = sconceSpot,
						part = hostPart,
						origBrightness = 5.2,
						origColor = sconceSpot.Color,
						flickers = false,
						phaseOffset = idx * 1.73,
						isHorrorLamp = false,
						canCastShadow = true,
						buzzSound = nil,
						shaftEnabled = false,
						shaftWasAct3 = false,
					})
				else
					tunedOrig = math.clamp((rawB :: number) * 0.85, 0.75, 1.8)
				end
			end
			desc.Brightness = tunedOrig

			local tunedCol: Color3 = if isRed
				then rawCol
				elseif forceWarmSconce then rawCol:Lerp(Color3.fromRGB(255, 188, 112), 0.45)
				else rawCol:Lerp(Color3.fromRGB(160, 206, 240), 0.65)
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
				canCastShadow = canShadow,
				buzzSound = buzz,
				shaftEnabled = false,
				shaftWasAct3 = false,
			})
		end
	end

	-- Pass 3: RZ_PRP_HorrorLamp_01 pendants (Map.HorrorLamps): unmistakable warm amber pools on floor/dampener + ceiling halo spill
	-- + dual-layer stretched volumetric Beam cones + pre-warmed mist
	local warmConeCol = Color3.fromRGB(255, 148, 44)
	local lamps = mapFolder:FindFirstChild("HorrorLamps")
	if lamps then
		for _, lamp in ipairs(lamps:GetChildren()) do
			local bulb = lamp:FindFirstChild("Bulb")
			local spot = if bulb then bulb:FindFirstChild("LampLight") else nil
			if not (bulb and bulb:IsA("BasePart") and spot and spot:IsA("Light")) then
				continue
			end
			if lamp:GetAttribute("LampMode") == "Dead" then
				continue
			end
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

			local inWorkshop = isInsideNamedAncestor(lamp, "workshop") or isInWorkshopBounds(bulb.Position)
			local isSpecialCol = (rawSpotCol.R > 0.78 and rawSpotCol.G < 0.38)
				or (rawSpotCol.B > 0.75 and rawSpotCol.R < 0.45)
			local tunedSpotB = if inWorkshop then 4.4 else math.clamp((rawSpotB :: number) * 3.4, 6.8, 9.6)
			local tunedSpotCol = if isSpecialCol
				then rawSpotCol
				else rawSpotCol:Lerp(Color3.fromRGB(255, 146, 44), 0.94)
			spot.Brightness = tunedSpotB
			spot.Color = tunedSpotCol
			if spot:IsA("SpotLight") then
				local rawSpotRange = tonumber(spot:GetAttribute("RZ_OrigRange"))
				if not rawSpotRange then
					rawSpotRange = spot.Range
					spot:SetAttribute("RZ_OrigRange", rawSpotRange)
				end
				spot.Range = if inWorkshop then 16 else math.clamp((rawSpotRange :: number) * 1.15, 32, 36)
				spot.Angle = if inWorkshop then 40 else math.clamp(spot.Angle, 56, 66)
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
				-- Soft warm spill onto adjacent ceiling around each pendant without flooding the whole room
				local gb = if inWorkshop then 0.22 else math.clamp((rawGlowB :: number) * 0.62, 0.45, 1.15)
				glowLight.Brightness = gb
				glowLight.Range = if inWorkshop then 6 else math.min(rawGlowRange :: number, 10)
				glowLight.Color = tunedSpotCol
				tunedGlowB = gb
			end

			local rawBulbColAttr = bulb:GetAttribute("RZ_OrigColor")
			local rawBulbCol: Color3 = if typeof(rawBulbColAttr) == "Color3" then rawBulbColAttr else bulb.Color
			if typeof(rawBulbColAttr) ~= "Color3" then
				bulb:SetAttribute("RZ_OrigColor", rawBulbCol)
			end
			-- Rich warm sodium-amber bulb
			local tunedBulbCol = if isSpecialCol then rawBulbCol else Color3.fromRGB(255, 118, 38)
			bulb.Color = tunedBulbCol

			local emitDir = if spot:IsA("SpotLight") then spot.Face else Enum.NormalId.Bottom
			local worldDir = bulb.CFrame:VectorToWorldSpace(Vector3.FromNormalId(emitDir))
			local isHangingPendant = math.abs(worldDir.Y) >= 0.25
			local coneCol = if isSpecialCol then tunedSpotCol else warmConeCol
			local lampFx: VolumeFx? = nil
			if isHangingPendant and not inWorkshop then
				local coneSeq = ColorSequence.new(coneCol)
				local coneHost = spawnLocalFxHost("RZ_PendantShaftHost", bulb.Position + Vector3.new(0, -0.25, 0))
				local floorHit = raycastFloorBelow(bulb.Position, arch, 15)
				local pLen = if floorHit then math.clamp(bulb.Position.Y - floorHit.Y - 0.25, 5.0, 13.0) else 10.2
				local beams = attachVolumetricBeamPair(coneHost, "RZ_PendantBeam", pLen, 1.8, 6.8, coneSeq, 0.56, 0.70)
				local mist =
					attachVolumetricMist(coneHost, "RZ_PendantMist", coneSeq, 2.2, 4.2, 0.82, 0.18, 0.42, 24, 1.8)
				lampFx = {
					beams = beams,
					emitters = { mist },
					baseColorSeq = coneSeq,
					burstCount = 5,
				}
			end

			table.insert(facilityLights, {
				light = spot,
				part = bulb,
				origBrightness = tunedSpotB,
				origColor = tunedSpotCol,
				flickers = (not inWorkshop) and (lamp:GetAttribute("LampMode") == "Flicker"),
				phaseOffset = idx * 1.73,
				isHorrorLamp = true,
				canCastShadow = true,
				buzzSound = nil,
				glow = glowLight,
				glowOrig = tunedGlowB,
				bulb = bulb,
				bulbColor = tunedBulbCol,
				volumeFx = lampFx,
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
		if host.Parent then
			host:Destroy()
		end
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
	if not (hrp and hrp:IsA("BasePart")) then
		return
	end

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
				pe.Transparency =
					NumberSequence.new({ NumberSequenceKeypoint.new(0, 0.25), NumberSequenceKeypoint.new(1, 1) })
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
		if mimicNeckMotor then
			mimicNeckOrigC0 = mimicNeckMotor.C0
		end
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
				mimicNeckMotor.C0 = mimicNeckOrigC0
					* CFrame.Angles(0, mimicHeadYaw, math.sin(os.clock() * 0.8) * math.rad(5))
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
		if ex and ex:IsA("Model") then
			bindMimicModel(ex)
		end
		activeEnts.ChildAdded:Connect(function(c)
			if c.Name == "TheMimic" and c:IsA("Model") then
				task.defer(function()
					if c.Parent == activeEnts then
						bindMimicModel(c)
					end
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
					if f.Parent then
						f.BackgroundTransparency = 1
					end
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
						setVolumeFxActive(entry.volumeFx, false, false, false)
						entry.shaftEnabled = false
					end
					if entry.light.Parent and entry.light.Shadows then
						entry.light.Shadows = false
					end
				end
				if coreAuraEnabled then
					setVolumeFxActive(coreAuraFx, false, false, false)
					coreAuraEnabled = false
				end
				for _, fh in ipairs(fuseHalos) do
					if fh.enabled then
						setVolumeFxActive(fh.fx, false, false, false)
						fh.enabled = false
					end
					if fh.light.Parent and fh.light.Shadows then
						fh.light.Shadows = false
					end
				end
				continue
			end

			local char = localPlayer.Character
			local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
			if not (hrp and hrp:IsA("BasePart")) then
				continue
			end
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

			-- Sync wet floor Glass sheen to graphicsLow
			if wetFloorWasLowGfx ~= lowGfx then
				wetFloorWasLowGfx = lowGfx
				for _, wf in ipairs(wetFloorParts) do
					if wf.part.Parent then
						wf.part.Transparency = if lowGfx then 1 else wf.baseTrans
					end
				end
			end

			-- 2) Entity distances (Echo & Mimic)
			local ae = workspace:FindFirstChild("ActiveEntities")
			local echoModel = if ae then ae:FindFirstChild("TheEcho") else nil
			local echoRoot = if echoModel and echoModel:IsA("Model")
				then (echoModel.PrimaryPart or echoModel:FindFirstChild("HumanoidRootPart"))
				else nil
			local echoPos = if echoRoot and echoRoot:IsA("BasePart") then echoRoot.Position else nil
			local echoDist = if echoPos then (echoPos - pPos).Magnitude else 999

			local mimicRoot = if trackedMimic and trackedMimic.Parent
				then (trackedMimic.PrimaryPart or trackedMimic:FindFirstChild("HumanoidRootPart"))
				else nil
			local mimicDist = if mimicRoot and mimicRoot:IsA("BasePart")
				then (mimicRoot.Position - pPos).Magnitude
				else 999

			-- 3) Teammate proximity check
			local nearTeammate = false
			local aliveOthers = 0
			for _, other in ipairs(Players:GetPlayers()) do
				if
					other ~= localPlayer
					and other:GetAttribute("Alive") == true
					and other:GetAttribute("InMatch") == true
				then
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
			-- directional volumetric lamp cones, and mobile-safe nearest-3 shadow budget
			local isAct2 = (matchState == "Act2")
			local isAct3 = (matchState == "Act3")
			syncCoreRedAccents(isAct3)

			-- Pick up to 3 nearest shadow-capable practicals within SHADOW_PRACTICAL_RANGE (0 shadows on low graphics)
			local shadow1: LightEntry? = nil
			local shadowDist1 = SHADOW_PRACTICAL_RANGE
			local shadow2: LightEntry? = nil
			local shadowDist2 = SHADOW_PRACTICAL_RANGE
			local shadow3: LightEntry? = nil
			local shadowDist3 = SHADOW_PRACTICAL_RANGE
			if not lowGfx then
				for _, entry in ipairs(facilityLights) do
					if not entry.canCastShadow then
						continue
					end
					if not (entry.light.Parent and entry.part.Parent) then
						continue
					end
					local d = (entry.part.Position - pPos).Magnitude
					if d < shadowDist1 then
						shadow3 = shadow2
						shadowDist3 = shadowDist2
						shadow2 = shadow1
						shadowDist2 = shadowDist1
						shadow1 = entry
						shadowDist1 = d
					elseif d < shadowDist2 then
						shadow3 = shadow2
						shadowDist3 = shadowDist2
						shadow2 = entry
						shadowDist2 = d
					elseif d < shadowDist3 then
						shadow3 = entry
						shadowDist3 = d
					end
				end
			end

			-- Distance-gated volumetric cyan air aura & doorway haze around Core (read-only host) + Fuse Cell lantern mist
			if coreSpillHost and coreSpillHost.Parent and coreAuraFx then
				local wantCoreAura = (not lowGfx) and ((coreSpillHost.Position - pPos).Magnitude <= 68)
				if wantCoreAura ~= coreAuraEnabled then
					coreAuraEnabled = wantCoreAura
					setVolumeFxActive(coreAuraFx, wantCoreAura, false, reduced)
				end
			end
			for _, fh in ipairs(fuseHalos) do
				if not fh.part.Parent then
					continue
				end
				local dFuse = (fh.part.Position - pPos).Magnitude
				local wantHalo = (not lowGfx) and (dFuse <= 38)
				if wantHalo ~= fh.enabled then
					fh.enabled = wantHalo
					setVolumeFxActive(fh.fx, wantHalo, false, reduced)
				end
			end

			for _, entry in ipairs(facilityLights) do
				if not (entry.light.Parent and entry.part.Parent) then
					continue
				end
				local lPos = entry.part.Position
				local distToPlayer = (lPos - pPos).Magnitude
				-- Skip lights very far from player to stay super fast (disable distant shafts & shadows first)
				if distToPlayer > 110 then
					if entry.shaftEnabled then
						setVolumeFxActive(entry.volumeFx, false, false, reduced)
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
							targetB = if drain > 0.55
								then 0
								else (if math.random() < drain then 0 else targetB * (1 - drain))
						end
					end
				end

				entry.light.Brightness = targetB
				entry.light.Color = targetCol
				local ratio = math.clamp(targetB / math.max(entry.origBrightness, 0.01), 0, 1)

				if entry.canCastShadow then
					local wantShadow = not lowGfx
						and (ratio > 0.25)
						and (entry == shadow1 or entry == shadow2 or entry == shadow3)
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

				if entry.volumeFx then
					local maxDist = if entry.isHorrorLamp then 68 else 64
					local wantShaft = (not lowGfx) and (distToPlayer <= maxDist) and (ratio > 0.25)
					if wantShaft ~= entry.shaftEnabled or (wantShaft and entry.shaftWasAct3 ~= isAct3) then
						entry.shaftEnabled = wantShaft
						entry.shaftWasAct3 = isAct3
						setVolumeFxActive(entry.volumeFx, wantShaft, isAct3, reduced)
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
