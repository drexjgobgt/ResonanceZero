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

-- Cached facility lights for flicker, buzz, Echo drain, nearest-3 dynamic shadows, and Act 2/3 escalation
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
	bulb: BasePart?,
	bulbColor: Color3?,
	bulb2: BasePart?,
	bulb3: BasePart?,
	offDist: number?,
	shadeGlow: Light?,
	hazeTop: number?,
	hazeWidth: number?,
	hazeDist: number?,
}
local facilityLights: { LightEntry } = {}

-- Cached CoreChamber & Interactive.CoreSystem red panels/beacons (sleek recessed indicator strips + local spill in Act 1/2, full in Act 3; never touches core_orb)
type CoreRedEntry = {
	part: BasePart,
	origColor: Color3,
	strip: BasePart?,
	light: PointLight?,
	origBrightness: number?,
	readout: boolean,
}
local coreRedEntries: { CoreRedEntry } = {}
local coreRedConns: { RBXScriptConnection } = {}
local indicatorConns: { RBXScriptConnection } = {}
local coreRedWasAct3: boolean? = nil

-- Local-only hosts cleaned up on map reload (world-downward SpotLight hosts, Core cyan bounce, rims, signage graze)
local localFxFolder: Folder? = nil
local localFxHosts: { BasePart } = {}

-- Dynamically detected landmarks from Map.Interactive (binds Area_Workshop around Fuse Cell 01 without touching Engine 01)
local workshopCenter: Vector3? = nil
local engineDampenerPos: Vector3? = nil

local SHADOW_PRACTICAL_RANGE = 30
-- Current shadow casters keep a small distance bonus so shadows do not pop between two equally near lamps
local SHADOW_HOLD_BONUS = 5
local SHADOW_LOOK_AHEAD = 6
-- Lights further than this are switched off (fog hides them), and come back a little closer in
local LIGHT_OFF_DIST = 100
local LIGHT_HOLD_DIST = 6
-- Lamp shades only need their own small light where the player can read them
local SHADE_GLOW_DIST = 42
-- Small detail that is not worth drawing from further away: the core's glow sprites and dampener panel lights
local CORE_GLOW_OFF_DIST = 66
-- Bounce lights only matter inside their own room
local BOUNCE_OFF_DIST = 52
local REPAIR_GLOW_OFF_DIST = 45

-- Haze shafts: a fixed pool handed to the nearest practicals, so the cost never grows with the map
type HazeRig = {
	host: BasePart,
	beams: { Beam },
	entry: LightEntry?,
	isRed: boolean,
}
local HAZE_RIGS = 5
local HAZE_MIN_DIST = 5
local HAZE_MAX_DIST = 58
local HAZE_LENGTH = 9
local HAZE_LAYERS = 2
local SOFT_SPRITE = "rbxasset://textures/particles/smoke_main.dds"
local hazeRigs: { HazeRig } = {}
local hazePick: { LightEntry } = {}

-- Soft sprites over the core heart: halo, white-hot centre and slow plasma
local coreGlow: { ParticleEmitter } = {}
local repairGlows: { PointLight } = {}
-- Map lights this module replaced. The lift ride switches every light off and back on, so the tick keeps these off
local retiredLights: { Light } = {}
local function retireLight(light: Light)
	light.Enabled = false
	table.insert(retiredLights, light)
end

-- The Act 3 grade is red and turned a white centre pink, so the centre goes to a deeper cyan there
local function tintCoreGlow(isAct3: boolean)
	for _, e in ipairs(coreGlow) do
		local col = Color3.fromRGB(40, 190, 230)
		if e.Name == "Hot" then
			col = if isAct3 then Color3.fromRGB(96, 226, 255) else Color3.fromRGB(240, 254, 255)
		elseif e.Name == "Plasma" then
			col = Color3.fromRGB(10, 120, 170)
		end
		e.Color = ColorSequence.new(col)
	end
end

local function nearerHaze(a: LightEntry, b: LightEntry): boolean
	return (a.hazeDist or 0) < (b.hazeDist or 0)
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
		{ name = "FearLeft", pos = UDim2.fromScale(0, 0), size = UDim2.fromScale(0.16, 1), rot = 0 },
		{ name = "FearRight", pos = UDim2.fromScale(0.84, 0), size = UDim2.fromScale(0.16, 1), rot = 180 },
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
				if string.find(ln, "gaugeface", 1, true) ~= nil then
					-- The round dials on the pipes are the pillar lamps: backlit amber, the visible source of the light beside them
					desc.Material = Enum.Material.Neon
					desc.Color = Color3.fromRGB(235, 96, 30)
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
						desc.Color = rawPropCol:Lerp(Color3.fromRGB(42, 46, 50), 0.40)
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

-- Small client-only fixture parts (lamp bodies, lenses, tubes): existing materials, no collision, no shadow
local function spawnFixturePart(name: string, size: Vector3, cf: CFrame, col: Color3, neon: boolean): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.CanCollide = false
	part.CanQuery = false
	part.CanTouch = false
	part.CastShadow = false
	part.Material = if neon then Enum.Material.Neon else Enum.Material.Metal
	part.Color = col
	part.Size = size
	part.CFrame = cf
	part.Parent = ensureLocalFxFolder()
	table.insert(localFxHosts, part)
	return part
end

-- Metal channel over a ceiling strip with two thin hot tubes under it. Returns the first tube (the tick fades it as the bulb)
local function buildTubeFixture(strip: BasePart, tubeCol: Color3): (BasePart, BasePart)
	local cf, sz = strip.CFrame, strip.Size
	local axes = {
		{ v = cf.XVector, s = sz.X },
		{ v = cf.YVector, s = sz.Y },
		{ v = cf.ZVector, s = sz.Z },
	}
	table.sort(axes, function(a, b)
		return a.s > b.s
	end)
	local long = axes[1]
	local up, side = axes[2], axes[3]
	if math.abs(side.v.Y) > math.abs(up.v.Y) then
		up, side = side, up
	end
	local upV = if up.v.Y < 0 then -up.v else up.v
	local frame = CFrame.fromMatrix(strip.Position, long.v, upV)
	spawnFixturePart(
		"RZ_TubeHousing",
		Vector3.new(long.s + 0.24, up.s + 0.06, side.s + 0.24),
		frame * CFrame.new(0, 0.05, 0),
		Color3.fromRGB(92, 100, 106),
		false
	)
	local r = math.clamp(side.s * 0.15, 0.09, 0.17)
	local tubes: { BasePart } = {}
	for i = -1, 1, 2 do
		local tube = spawnFixturePart(
			"RZ_TubeCore",
			Vector3.new(long.s * 0.94, r, r),
			frame * CFrame.new(0, -up.s * 0.5 - r * 0.35, i * side.s * 0.24),
			tubeCol,
			true
		)
		tube.Shape = Enum.PartType.Cylinder
		table.insert(tubes, tube)
	end
	-- Hung from the ceiling, not floating under it: two steel straps with ceiling plates, and a feed conduit off one end
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { strip, ensureLocalFxFolder() }
	local steel = Color3.fromRGB(104, 110, 112)
	for i = -1, 1, 2 do
		local foot = (frame * CFrame.new(i * long.s * 0.34, up.s * 0.5, 0)).Position
		local hit = workspace:Raycast(foot, Vector3.new(0, 5, 0), params)
		if hit and hit.Distance > 0.08 then
			local mid = CFrame.new((foot + hit.Position) * 0.5) * CFrame.Angles(0, math.atan2(-long.v.Z, long.v.X), 0)
			spawnFixturePart("RZ_TubeStrap", Vector3.new(0.16, hit.Distance + 0.1, 0.06), mid, steel, false)
			spawnFixturePart(
				"RZ_TubePlate",
				Vector3.new(0.5, 0.07, 0.5),
				mid.Rotation + hit.Position - Vector3.new(0, 0.035, 0),
				steel,
				false
			)
			if i == 1 then
				local flat = Vector3.new(long.v.X, 0, long.v.Z)
				local run = if flat.Magnitude > 0.1 then flat.Unit * 3.4 else Vector3.xAxis * 3.4
				local y = Vector3.new(0, -0.1, 0)
				spawnFixturePart(
					"RZ_TubeConduit",
					Vector3.new(0.13, 0.13, 3.4),
					CFrame.lookAt(hit.Position + y + run * 0.5, hit.Position + y + run),
					Color3.fromRGB(70, 75, 78),
					false
				)
				spawnFixturePart(
					"RZ_TubeJunction",
					Vector3.new(0.5, 0.24, 0.5),
					mid.Rotation + hit.Position + run - Vector3.new(0, 0.12, 0),
					Color3.fromRGB(70, 75, 78),
					false
				)
			end
		end
	end
	return tubes[1], tubes[2]
end

-- Each shaft is two nested beams with one half of a soft round sprite stretched over them: no hard sides, no steps
local function buildHazeRigs()
	table.clear(hazeRigs)
	for i = 1, HAZE_RIGS do
		local host = spawnLocalFxHost("RZ_HazeRig" .. i, Vector3.new(0, -1000, 0))
		local top = Instance.new("Attachment")
		top.Name = "Top"
		top.Parent = host
		local bottom = Instance.new("Attachment")
		bottom.Name = "Bottom"
		bottom.Position = Vector3.new(0, -HAZE_LENGTH, 0)
		bottom.Parent = host
		local beams: { Beam } = {}
		for layer = 1, HAZE_LAYERS do
			local b = Instance.new("Beam")
			b.Name = "Haze" .. layer
			b.Attachment0 = bottom
			b.Attachment1 = top
			b.Texture = SOFT_SPRITE
			b.TextureMode = Enum.TextureMode.Stretch
			b.TextureLength = 0.5
			b.TextureSpeed = 0
			b.FaceCamera = true
			b.Segments = 1
			b.LightEmission = 0.8
			b.LightInfluence = 0
			b.Transparency = NumberSequence.new({
				NumberSequenceKeypoint.new(0, 1),
				NumberSequenceKeypoint.new(0.5, 0.84),
				NumberSequenceKeypoint.new(1, 0.7),
			})
			b.Enabled = false
			b.Parent = host
			table.insert(beams, b)
		end
		table.insert(hazeRigs, { host = host, beams = beams, entry = nil, isRed = false })
	end
end

local function setHazeRig(rig: HazeRig, entry: LightEntry?, isRed: boolean, lit: boolean)
	if entry and (rig.entry ~= entry or rig.isRed ~= isRed) then
		local topWidth = entry.hazeTop or 1
		local bottomWidth = entry.hazeWidth or 5
		rig.host.CFrame = CFrame.new(entry.part.Position + Vector3.new(0, -0.3, 0))
		local col = ColorSequence.new(if isRed then Config.Colors.DangerRed else entry.origColor)
		for layer, b in ipairs(rig.beams) do
			local k = if layer == 1 then 1.8 else 0.95
			b.Width0 = bottomWidth * k
			b.Width1 = topWidth * k
			b.Color = col
		end
	end
	rig.entry = entry
	rig.isRed = isRed
	local on = entry ~= nil and lit
	for _, b in ipairs(rig.beams) do
		if b.Enabled ~= on then
			b.Enabled = on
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

-- Bulkhead lamps on far walls, corners and exits: each lights a scallop on its own wall, so the room keeps its depth
-- without fill. The wall is found by a ray from a point inside the room, so a lamp always sits flush on it.
type DepthLamp = { from: Vector3, dir: Vector3, col: Color3, b: number, range: number, arm: number?, dim: number?, off: number? }
local LAMP_COOL = Color3.fromRGB(120, 184, 222)
local LAMP_WARM = Color3.fromRGB(255, 176, 104)
local LAMP_CYAN = Color3.fromRGB(70, 190, 224)
local DEPTH_LAMPS: { DepthLamp } = {
	-- 00: right-hand wall of the lift arrival
	{ from = Vector3.new(-8.2, -291.2, 5), dir = Vector3.zAxis, col = LAMP_COOL, b = 1.9, range = 10, dim = 0.85, off = 1.1 },
	-- 00: over the noise warning, the first thing to read on the way out of the lift
	{ from = Vector3.new(-5, -291.3, 2.8), dir = -Vector3.xAxis, col = LAMP_WARM, b = 4.8, range = 15, dim = 0.9 },
	-- 00: over the writing on the hub pillar, the far end of the first corridor
	{ from = Vector3.new(0.9, -289.2, 62), dir = Vector3.zAxis, col = LAMP_WARM, b = 9, range = 20 },
	-- 02: on an arm over the storage shelf
	{ from = Vector3.new(-34, -291.2, 17), dir = -Vector3.xAxis, col = LAMP_WARM, b = 4.6, range = 13, arm = 2.8 },
	-- 04: far corner, far wall and right wall
	{ from = Vector3.new(-17, -291, 140), dir = -Vector3.zAxis, col = LAMP_COOL, b = 3.8, range = 17 },
	{ from = Vector3.new(-14, -291, 133), dir = -Vector3.xAxis, col = LAMP_COOL, b = 3.8, range = 17 },
	{ from = Vector3.new(9, -291, 140), dir = -Vector3.zAxis, col = LAMP_WARM, b = 3.6, range = 17 },
	-- 03: both side walls and the wall beside the exit
	{ from = Vector3.new(-8, -287, 216), dir = -Vector3.zAxis, col = LAMP_CYAN, b = 10, range = 26 },
	{ from = Vector3.new(-8, -287, 240), dir = Vector3.zAxis, col = LAMP_CYAN, b = 10, range = 26 },
	{ from = Vector3.new(-12, -287, 214), dir = -Vector3.xAxis, col = LAMP_CYAN, b = 8, range = 24 },
}
local function setupDepthLamps(mapFolder: Instance)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { mapFolder }
	for i, spec in ipairs(DEPTH_LAMPS) do
		local hit = workspace:Raycast(spec.from, spec.dir * 60, params)
		if not hit or math.abs(hit.Normal.Y) > 0.3 then
			continue
		end
		local arm = spec.arm or 0
		if arm > 0 then
			spawnFixturePart(
				"RZ_BulkheadArm",
				Vector3.new(0.14, 0.14, arm),
				CFrame.lookAt(hit.Position + hit.Normal * (arm * 0.5), hit.Position + hit.Normal * arm),
				Color3.fromRGB(46, 50, 52),
				false
			)
		end
		local face = CFrame.lookAt(hit.Position + hit.Normal * arm, hit.Position + hit.Normal * (arm + 1))
		spawnFixturePart(
			"RZ_BulkheadBody",
			Vector3.new(1.3, 0.5, 0.24),
			face * CFrame.new(0, 0, -0.12),
			Color3.fromRGB(46, 50, 52),
			false
		)
		spawnFixturePart(
			"RZ_BulkheadHood",
			Vector3.new(1.4, 0.07, 0.62),
			face * CFrame.new(0, 0.26, -0.31) * CFrame.Angles(math.rad(-10), 0, 0),
			Color3.fromRGB(38, 42, 44),
			false
		)
		local lensCol = Color3.new(0, 0, 0):Lerp(spec.col:Lerp(Color3.new(1, 1, 1), 0.15), spec.dim or 1)
		local lens = spawnFixturePart(
			"RZ_BulkheadLens",
			Vector3.new(0.76, 0.09, 0.06),
			face * CFrame.new(0, -0.08, -0.36),
			lensCol,
			true
		)
		-- Smoked cover behind the hot tube: the lamp has a bright core and a dim edge, not one flat colour
		spawnFixturePart(
			"RZ_BulkheadCover",
			Vector3.new(0.92, 0.24, 0.1),
			face * CFrame.new(0, -0.07, -0.28),
			Color3.new(0, 0, 0):Lerp(spec.col, 0.16),
			true
		)
		-- Wire guard over the lens and a conduit up the wall, so the lamp reads as a fitting and not a lit bar
		for g = -1, 1, 2 do
			spawnFixturePart(
				"RZ_BulkheadGuard",
				Vector3.new(0.05, 0.34, 0.05),
				face * CFrame.new(g * 0.42, -0.06, -0.42),
				Color3.fromRGB(30, 33, 35),
				false
			)
		end
		if arm == 0 then
			local top = workspace:Raycast(hit.Position + hit.Normal * 0.1, Vector3.new(0, 9, 0), params)
			local rise = if top then top.Distance else 5
			spawnFixturePart(
				"RZ_BulkheadConduit",
				Vector3.new(0.13, rise, 0.13),
				face * CFrame.new(0.42, 0.2 + rise * 0.5, -0.07),
				Color3.fromRGB(58, 62, 64),
				false
			)
		end
		-- The light stands off the wall and looks back at it, so the wall, not the floor, takes the scallop
		local lightPos = lens.Position + hit.Normal * (if arm > 0 then 0.3 else spec.off or 1.6) + Vector3.new(0, 0.1, 0)
		local host = spawnLocalFxHost("RZ_BulkheadHost", lightPos)
		host.CFrame = CFrame.lookAt(
			lightPos,
			if arm > 0 then hit.Position + Vector3.new(0, -5, 0) else lens.Position + Vector3.new(0, -2.2, 0)
		)
		local spot = Instance.new("SpotLight")
		spot.Name = "RZ_BulkheadGraze"
		spot.Face = Enum.NormalId.Front
		spot.Color = spec.col
		spot.Brightness = spec.b
		spot.Angle = 150
		spot.Range = spec.range
		spot.Shadows = false
		spot.Parent = host
		table.insert(facilityLights, {
			light = spot,
			part = lens,
			origBrightness = spec.b,
			origColor = spec.col,
			flickers = false,
			phaseOffset = i * 0.9,
			isHorrorLamp = false,
			canCastShadow = false,
			buzzSound = nil,
			bulb = lens,
			bulbColor = lensCol,
		})
	end
end

-- Fake indirect light: each one stands where a lit floor or wall would throw light back, and takes that surface's colour.
-- They hang on the same tick as the lamps, so the Echo still drains them and Act 3 still turns them red.
type Bounce = { pos: Vector3, col: Color3, b: number, range: number, up: boolean?, down: number?, offDist: number? }
local BOUNCES: { Bounce } = {
	-- 00: spill of the corridor pendant, then the dim lift end around the player. It sits at the bulb because the concrete is
	-- glossy: anywhere else its reflection shows as a warm spot with no lamp
	{ pos = Vector3.new(-0.1, -289.3, 22.1), col = Color3.fromRGB(255, 190, 128), b = 0.8, range = 18 },
	{ pos = Vector3.new(-1, -293, 5), col = Color3.fromRGB(122, 146, 170), b = 0.95, range = 15 },
	-- 00: hot middle of the same pendant's pool, so the way on is the warmest floor in view
	{ pos = Vector3.new(-0.1, -289, 22.1), col = Color3.fromRGB(255, 172, 96), b = 9, range = 18, down = 64 },
	-- 02: lit floor plates back up under the bench
	{ pos = Vector3.new(-33, -296.2, 13.4), col = Color3.fromRGB(226, 196, 156), b = 0.9, range = 13 },
	-- 03: warm end of the way out, and the cyan floor under the far wall
	{ pos = Vector3.new(-37, -293.5, 226), col = Color3.fromRGB(255, 188, 122), b = 3.6, range = 13, offDist = 74 },
	{ pos = Vector3.new(-18, -293, 226), col = Color3.fromRGB(84, 150, 172), b = 1.2, range = 22 },
	-- 03: cyan floor back up the walls, and a low light past the consoles so their far edges stand off the dark
	{ pos = Vector3.new(4, -298.6, 219), col = Color3.fromRGB(84, 150, 172), b = 5, range = 28, up = true },
	{ pos = Vector3.new(-14, -298, 236), col = Color3.fromRGB(96, 146, 166), b = 2.8, range = 22 },
	-- 04: lit floor back up to the ceiling round the tube
	{ pos = Vector3.new(-5, -295.5, 146), col = Color3.fromRGB(196, 190, 178), b = 5, range = 20, up = true },
}
local function setupBounceLights()
	for i, spec in ipairs(BOUNCES) do
		local host = spawnLocalFxHost("RZ_BounceHost", spec.pos)
		local light: Light
		if spec.up then
			local spot = Instance.new("SpotLight")
			spot.Face = Enum.NormalId.Top
			spot.Angle = 170
			spot.Range = spec.range
			light = spot
		elseif spec.down then
			local spot = Instance.new("SpotLight")
			spot.Face = Enum.NormalId.Bottom
			spot.Angle = spec.down
			spot.Range = spec.range
			light = spot
		else
			local point = Instance.new("PointLight")
			point.Range = spec.range
			light = point
		end
		light.Name = "RZ_Bounce"
		light.Color = spec.col
		light.Brightness = spec.b
		light.Shadows = false
		light.Parent = host
		table.insert(facilityLights, {
			light = light,
			part = host,
			origBrightness = spec.b,
			origColor = spec.col,
			flickers = false,
			phaseOffset = i * 0.6,
			isHorrorLamp = false,
			canCastShadow = false,
			buzzSound = nil,
			offDist = spec.offDist or BOUNCE_OFF_DIST,
		})
	end
end

-- Soft dark pads where furniture and machines stand on the floor or against a wall: the contact shade the few shadowed
-- lights cannot give
local CONTACT_SPRITE = "rbxasset://textures/glow.png"
local function spawnContactPad(at: Vector3, normal: Vector3, along: Vector3, width: number, height: number)
	local pad = spawnLocalFxHost("RZ_ContactPad", at)
	pad.Size = Vector3.new(width, height, 0.05)
	pad.CFrame = CFrame.lookAlong(at + normal * 0.02, normal, along)
	local shade = Instance.new("Decal")
	shade.Face = Enum.NormalId.Front
	shade.Texture = CONTACT_SPRITE
	shade.Color3 = Color3.new(0, 0, 0)
	shade.Transparency = 0
	shade.Parent = pad
end

local function setupContactPads(mapFolder: Instance, arch: Instance)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { arch }
	local function ground(cf: CFrame, size: Vector3)
		if cf.UpVector.Y < 0.98 then
			return
		end
		local floor = workspace:Raycast(cf.Position, Vector3.new(0, -size.Y * 0.5 - 1.2, 0), params)
		if floor and floor.Normal.Y > 0.9 then
			spawnContactPad(floor.Position, floor.Normal, cf.LookVector, size.X * 1.4 + 1.8, size.Z * 1.4 + 1.8)
		end
		for _, side in ipairs({ { cf.RightVector, size.X, size.Z }, { cf.LookVector, size.Z, size.X } }) do
			local axis, depth, width = side[1] :: Vector3, side[2] :: number, side[3] :: number
			for sign = -1, 1, 2 do
				local wall = workspace:Raycast(cf.Position, axis * sign * (depth * 0.5 + 0.8), params)
				if wall and math.abs(wall.Normal.Y) < 0.2 and wall.Instance.Transparency < 0.5 then
					spawnContactPad(wall.Position, wall.Normal, Vector3.yAxis, width * 1.25 + 1, size.Y * 1.25 + 1)
				end
			end
		end
	end
	local visuals = mapFolder:FindFirstChild("RZ_PropVisuals")
	if visuals then
		for _, model in ipairs(visuals:GetChildren()) do
			if model:IsA("Model") then
				ground(model:GetBoundingBox())
			end
		end
	end
	local inter = mapFolder:FindFirstChild("Interactive")
	for _, name in ipairs({ "Dampeners", "FuseCells", "CoreSystem", "HideSpots" }) do
		local group = inter and inter:FindFirstChild(name)
		for _, model in ipairs(if group then group:GetChildren() else {}) do
			local primary = model:IsA("Model") and model.PrimaryPart
			if primary then
				ground(primary.CFrame, primary.Size)
			end
		end
	end
end

-- Two shallow wall fittings where a corridor pendant leaves its warm scallops, so the light has something to come from
local function buildScallopFittings(mapFolder: Instance, at: Vector3, col: Color3): (BasePart?, BasePart?)
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Include
	params.FilterDescendantsInstances = { mapFolder }
	local lenses: { BasePart } = {}
	for side = -1, 1, 2 do
		local hit = workspace:Raycast(Vector3.new(at.X, -287.5, at.Z), Vector3.new(side * 8, 0, 0), params)
		if hit and math.abs(hit.Normal.X) > 0.7 then
			local face = CFrame.lookAt(hit.Position, hit.Position + hit.Normal)
			spawnFixturePart(
				"RZ_ScallopBody",
				Vector3.new(0.8, 0.42, 0.34),
				face * CFrame.new(0, 0, -0.17),
				Color3.fromRGB(46, 50, 52),
				false
			)
			table.insert(
				lenses,
				spawnFixturePart("RZ_ScallopLens", Vector3.new(0.6, 0.1, 0.24), face * CFrame.new(0, -0.24, -0.18), col, true)
			)
		end
	end
	return lenses[1], lenses[2]
end

local LED_STEPS = { 0.9, 0.62, 0.4, 0.22 }
-- A small panel light on the side players repair from. It copies the dampener's own status colour
local function setupDampenerIndicators(dampeners: Instance)
	table.clear(repairGlows)
	for _, model in ipairs(dampeners:GetChildren()) do
		local core = model:FindFirstChild("StatusCore")
		local root = if model:IsA("Model") then model.PrimaryPart or core else core
		if not (core and core:IsA("BasePart") and root and root:IsA("BasePart")) then
			continue
		end
		local outside = RaycastParams.new()
		outside.FilterType = Enum.RaycastFilterType.Exclude
		outside.FilterDescendantsInstances = { model, ensureLocalFxFolder() }
		local onto = RaycastParams.new()
		onto.FilterType = Enum.RaycastFilterType.Include
		onto.FilterDescendantsInstances = { model }
		local from = Vector3.new(root.Position.X, -294.4, root.Position.Z)
		-- StatusCore already shows on the -Z side, so the panel light goes on the other three
		local best, bestD = Vector3.xAxis, -1
		local leds: { BasePart } = {}
		local faces = { Vector3.xAxis, -Vector3.xAxis, Vector3.zAxis }
		for _, d in ipairs(faces) do
			local h = workspace:Raycast(from, d * 24, outside)
			local dist = if h then h.Distance else 24
			if dist > bestD then
				best, bestD = d, dist
			end
		end
		local glows: { PointLight } = {}
		for _, d in ipairs(faces) do
			local hit = workspace:Raycast(from + d * 8 + d:Cross(Vector3.yAxis) * 0.8, -d * 8, onto)
			if not hit then
				continue
			end
			local face = CFrame.lookAt(hit.Position, hit.Position + d)
			spawnFixturePart(
				"RZ_RepairBezel",
				Vector3.new(0.62, 0.34, 0.12),
				face * CFrame.new(0, 0, -0.05),
				Color3.fromRGB(34, 37, 40),
				false
			)
			-- Four small cells under a lip, stepping down in brightness: one lit bar read as a flat slab up close
			for cell = 0, 3 do
				local led = spawnFixturePart(
					"RZ_RepairLed",
					Vector3.new(0.065, 0.12, 0.05),
					face * CFrame.new(-0.15 + cell * 0.1, -0.02, -0.1),
					Color3.new(0, 0, 0):Lerp(core.Color, LED_STEPS[cell + 1]),
					true
				)
				table.insert(leds, led)
			end
			spawnFixturePart(
				"RZ_RepairLip",
				Vector3.new(0.66, 0.05, 0.24),
				face * CFrame.new(0, 0.17, -0.12),
				Color3.fromRGB(62, 67, 70),
				false
			)
			-- Stood off the casing: flush with it, the light only skimmed the metal and the window looked pasted on
			local pl = Instance.new("PointLight")
			pl.Name = "RZ_RepairGlow"
			pl.Color = core.Color
			pl.Brightness = 5
			pl.Range = 3
			pl.Shadows = false
			pl.Parent = spawnLocalFxHost("RZ_RepairGlowHost", (face * CFrame.new(0, -0.3, -0.65)).Position)
			table.insert(glows, pl)
			table.insert(repairGlows, pl)
		end
		-- The big status window on the -Z side lights its own casing the same way
		local windowGlow = Instance.new("PointLight")
		windowGlow.Name = "RZ_WindowGlow"
		windowGlow.Color = core.Color
		windowGlow.Brightness = 1.3
		windowGlow.Range = 5.5
		windowGlow.Shadows = false
		windowGlow.Parent = spawnLocalFxHost("RZ_WindowGlowHost", core.Position + Vector3.new(0, -0.3, -1.3))
		table.insert(repairGlows, windowGlow)
		table.insert(
			indicatorConns,
			core:GetPropertyChangedSignal("Color"):Connect(function()
				for i, led in ipairs(leds) do
					led.Color = Color3.new(0, 0, 0):Lerp(core.Color, LED_STEPS[(i - 1) % 4 + 1])
				end
				for _, pl in ipairs(glows) do
					pl.Color = core.Color
				end
				windowGlow.Color = core.Color
			end)
		)

		-- 01 and 04 have their own keys. The other rooms get one small ceiling work lamp on the open side of the machine
		local p = root.Position
		local hasKey = (p.X < -24 and p.Z >= 50 and p.Z < 120) or (p.Z >= 122 and p.Z <= 165)
		local up = if hasKey then nil else workspace:Raycast(from + best * 5.5, Vector3.yAxis * 14, outside)
		if up then
			local aim = CFrame.lookAt(up.Position + Vector3.new(0, -0.35, 0), p + Vector3.new(0, 1.2, 0))
			spawnFixturePart("RZ_WorkLampBody", Vector3.new(0.7, 0.7, 0.8), aim, Color3.fromRGB(52, 56, 58), false)
			local lens =
				spawnFixturePart("RZ_WorkLampLens", Vector3.new(0.5, 0.5, 0.1), aim * CFrame.new(0, 0, -0.41), LAMP_WARM, true)
			local host = spawnLocalFxHost("RZ_WorkLampHost", aim.Position)
			host.CFrame = aim * CFrame.new(0, 0, -0.5)
			local spot = Instance.new("SpotLight")
			spot.Name = "RZ_WorkLamp"
			spot.Face = Enum.NormalId.Front
			spot.Color = Color3.fromRGB(255, 204, 150)
			spot.Brightness = 4.5
			spot.Angle = 48
			spot.Range = 18
			spot.Shadows = false
			spot.Parent = host
			table.insert(facilityLights, {
				light = spot,
				part = lens,
				origBrightness = 4.5,
				origColor = spot.Color,
				flickers = false,
				phaseOffset = 0,
				isHorrorLamp = false,
				canCastShadow = true,
				buzzSound = nil,
				bulb = lens,
				bulbColor = LAMP_WARM,
			})
		end
	end
end

local function boostFuseCellLanterns(mapFolder: Instance)
	local inter = mapFolder:FindFirstChild("Interactive")
	local fuses = if inter then inter:FindFirstChild("FuseCells") else nil
	if not fuses then
		return
	end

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
		-- Internal lantern glow in the cell's own green (Shadows = false so the housing never occludes its own light!)
		pl.Color = Color3.fromRGB(212, 220, 96)
		pl.Brightness = 1.9
		pl.Range = 6.5
		pl.Shadows = false
	end
end

local function setupCoreCyanSpill(mapFolder: Instance)
	-- Read-only lookup of core_orb world position; never modifies core_orb itself
	local orbPos: Vector3? = nil
	local orbSize = 1.6
	for _, desc in ipairs(mapFolder:GetDescendants()) do
		if desc:IsA("BasePart") and string.find(string.lower(desc.Name), "core_orb", 1, true) ~= nil then
			local heart = if desc.Parent then desc.Parent:FindFirstChild("core_orb_heart") else nil
			orbPos = desc.Position
			if heart and heart:IsA("BasePart") then
				orbPos = heart.Position
				orbSize = heart.Size.X
			end
			break
		end
	end
	if not orbPos then
		return
	end

	local host = spawnLocalFxHost("RZ_CoreCyanSpillHost", orbPos)

	-- White-hot centre that falls off past the heart's own edge, with slow plasma drifting over it. core_orb stays untouched
	local at = Instance.new("Attachment")
	at.Name = "RZ_CoreGlow"
	at.Parent = host
	table.clear(coreGlow)
	local glowSpecs = {
		{ name = "Halo", size = 1.2, tr = 0.45, rate = 2, life = 3, rot = 20, z = 1, emit = 1 },
		{ name = "Hot", size = 0.62, tr = 0.1, rate = 3, life = 3, rot = 20, z = 1.4, emit = 1 },
		{ name = "Plasma", size = 0.5, tr = 0.5, rate = 2.5, life = 2.4, rot = 40, z = 1.8, emit = 0.2 },
	}
	for _, g in ipairs(glowSpecs) do
		local e = Instance.new("ParticleEmitter")
		e.Name = g.name
		e.Texture = SOFT_SPRITE
		e.Size = NumberSequence.new(g.size * orbSize)
		e.Transparency = NumberSequence.new({
			NumberSequenceKeypoint.new(0, 1),
			NumberSequenceKeypoint.new(0.3, g.tr),
			NumberSequenceKeypoint.new(0.7, g.tr),
			NumberSequenceKeypoint.new(1, 1),
		})
		e.Rate = g.rate
		e.Lifetime = NumberRange.new(g.life)
		e.Speed = NumberRange.new(0)
		e.Rotation = NumberRange.new(0, 360)
		e.RotSpeed = NumberRange.new(-g.rot, g.rot)
		e.LightEmission = g.emit
		e.LightInfluence = 0
		e.ZOffset = g.z
		e.LockedToPart = true
		e.Parent = at
		table.insert(coreGlow, e)
	end
	tintCoreGlow(false)

	-- Aimed down from the orb: floor, console faces and lower walls take the spill, the ceiling does not
	local spill = Instance.new("SpotLight")
	spill.Name = "RZ_CoreCyanSpill"
	spill.Face = Enum.NormalId.Bottom
	spill.Angle = 165
	spill.Color = Color3.fromRGB(48, 214, 248)
	spill.Brightness = 10
	spill.Range = 34
	spill.Shadows = false
	spill.Parent = host

	-- Flanking cyan bounce onto the inner rusted ring facets (03, core_orb untouched)
	local ringLightSpecs = {
		{
			name = "RZ_CoreRingCyanL",
			off = Vector3.new(-3.2, -1.5, -2.5),
			col = Color3.fromRGB(46, 218, 250),
			b = 3.0,
			r = 13,
		},
		{
			name = "RZ_CoreRingCyanR",
			off = Vector3.new(2.8, -1.2, -3.2),
			col = Color3.fromRGB(46, 218, 250),
			b = 3.0,
			r = 13,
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
end

local function setupSilhouetteRimLights(mapFolder: Instance)
	-- Focused pools + cool grazing rim lights on dampeners (01, 04), side wall panels (01), and shelving bay (04)
	local inter = mapFolder:FindFirstChild("Interactive")
	local dampeners = if inter then inter:FindFirstChild("Dampeners") else nil
	if not dampeners then
		return
	end

	setupDampenerIndicators(dampeners)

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

			-- Aimed front key from the ceiling fixture side so the housing front reads brighter than the pipes beside it
			local frontHost = spawnLocalFxHost("RZ_EngineDampFrontHost", p + Vector3.new(7.5, 6.2, 0.0))
			frontHost.CFrame = CFrame.lookAt(frontHost.Position, p + Vector3.new(0, 0.6, 0))
			local frontKey = Instance.new("SpotLight")
			frontKey.Name = "RZ_EngineDampFrontKey"
			frontKey.Face = Enum.NormalId.Front
			frontKey.Color = Color3.fromRGB(255, 212, 164)
			frontKey.Brightness = 5.0
			frontKey.Angle = 42
			frontKey.Range = 16
			frontKey.Shadows = false
			frontKey.Parent = frontHost

			-- Pillar lamps: one short amber pool from each backlit dial
			local props = mapFolder:FindFirstChild("RZ_PropVisuals")
			if props then
				for _, dial in ipairs(props:GetDescendants()) do
					if
						dial:IsA("BasePart")
						and string.find(string.lower(dial.Name), "gaugeface", 1, true) ~= nil
						and (dial.Position - p).Magnitude < 20
					then
						-- Aimed into the room: a point light here smeared an oval onto the wall behind the pipes
						local toRoom = if dial.Position.X < p.X then 1 else -1
						local lampHost = spawnLocalFxHost("RZ_PillarLampHost", dial.Position + Vector3.new(toRoom * 0.4, 0, 0))
						lampHost.CFrame = CFrame.lookAt(lampHost.Position, lampHost.Position + Vector3.new(toRoom * 5, -4, 0))
						local lampLight = Instance.new("SpotLight")
						lampLight.Name = "RZ_PillarLamp"
						lampLight.Face = Enum.NormalId.Front
						lampLight.Color = Color3.fromRGB(255, 164, 88)
						lampLight.Brightness = 2.8
						lampLight.Angle = 150
						lampLight.Range = 15
						lampLight.Shadows = false
						lampLight.Parent = lampHost
						-- White-hot filament in the dial, and its own warm spill on the pipe around it
						local hotDot = spawnFixturePart(
							"RZ_PillarLampCore",
							Vector3.new(0.3, 0.3, 0.3),
							CFrame.new(dial.Position + Vector3.new(toRoom * 0.06, 0, 0)),
							Color3.fromRGB(255, 238, 206),
							true
						)
						hotDot.Shape = Enum.PartType.Ball
						local spillHost = spawnLocalFxHost("RZ_PillarSpillHost", dial.Position + Vector3.new(toRoom * 0.9, -0.2, 0))
						local pipeSpill = Instance.new("PointLight")
						pipeSpill.Name = "RZ_PillarSpill"
						pipeSpill.Color = Color3.fromRGB(255, 150, 70)
						pipeSpill.Brightness = 1.6
						pipeSpill.Range = 5
						pipeSpill.Shadows = false
						pipeSpill.Parent = spillHost
					end
				end
			end
		elseif isArchive then
			-- Warm key from the lamp side: the one light that throws the machine's own shadow across the floor (04)
			local keyHost = spawnLocalFxHost("RZ_ArchiveDampKeyHost", p + Vector3.new(-7.0, 8.7, 8.0))
			keyHost.CFrame = CFrame.lookAt(keyHost.Position, p + Vector3.new(0, 0.7, 0))
			local key = Instance.new("SpotLight")
			key.Name = "RZ_ArchiveDampKey"
			key.Face = Enum.NormalId.Front
			key.Color = Color3.fromRGB(255, 196, 138)
			key.Brightness = 6.0
			key.Angle = 46
			key.Range = 22
			key.Shadows = false
			key.Parent = keyHost
			table.insert(facilityLights, {
				light = key,
				part = keyHost,
				origBrightness = 6.0,
				origColor = key.Color,
				flickers = false,
				phaseOffset = 0,
				isHorrorLamp = false,
				canCastShadow = true,
				buzzSound = nil,
			})

			-- Cool rim from behind, aimed so it only edges the coils and housing
			local rimHost = spawnLocalFxHost("RZ_ArchiveDampRimHost", p + Vector3.new(5.0, 7.7, -8.0))
			rimHost.CFrame = CFrame.lookAt(rimHost.Position, p + Vector3.new(0, 2.7, 0))
			local rim = Instance.new("SpotLight")
			rim.Name = "RZ_ArchiveDampRim"
			rim.Face = Enum.NormalId.Front
			rim.Color = Color3.fromRGB(120, 196, 236)
			rim.Brightness = 5.0
			rim.Angle = 60
			rim.Range = 16
			rim.Shadows = false
			rim.Parent = rimHost

			-- The ceiling strip's own wash across the shelving bay, aimed so it leaves no patch on floor, ceiling or far wall
			local shelfHost = spawnLocalFxHost("RZ_ArchiveShelfWashHost", p + Vector3.new(-3.0, 9.0, 6.0))
			shelfHost.CFrame = CFrame.lookAt(shelfHost.Position, p + Vector3.new(-15.0, 2.0, 8.0))
			local shelfWash = Instance.new("SpotLight")
			shelfWash.Name = "RZ_ArchiveShelfWash"
			shelfWash.Face = Enum.NormalId.Front
			shelfWash.Color = Color3.fromRGB(116, 190, 236)
			shelfWash.Brightness = 4.0
			shelfWash.Angle = 78
			shelfWash.Range = 24
			shelfWash.Shadows = false
			shelfWash.Parent = shelfHost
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
			-- After the first bind the panel itself is dark metal, so judge a re-bound panel by its saved colour
			local savedCol = desc:GetAttribute("RZ_OrigCoreRedColor")
			local glowCol: Color3 = if typeof(savedCol) == "Color3" then savedCol else desc.Color
			local isRedNeon = (desc.Material == Enum.Material.Neon or typeof(savedCol) == "Color3")
				and glowCol.R > 0.72
				and glowCol.G < 0.35
				and glowCol.B < 0.35
			local isBeacon = desc.Name == "AlarmBeacon"
			if isBeacon then
				-- The sideways Act 3 beams landed as loose red discs on the walls. One wide beam down from the beacon keeps its
				-- light under its own bulb (other modules only write Brightness, so these settings hold)
				for _, child in ipairs(desc:GetChildren()) do
					if child:IsA("SpotLight") then
						child.Face = Enum.NormalId.Bottom
						child.Angle = 140
						child.Range = 26
						if child.Name == "BeaconBeamB" then
							retireLight(child)
						else
							child.Enabled = true
						end
					elseif child:IsA("PointLight") then
						retireLight(child)
					end
				end
			end
			if isBeacon or isRedNeon then
				local rawColAttr = desc:GetAttribute("RZ_OrigCoreRedColor")
				local rawCol: Color3 = if typeof(rawColAttr) == "Color3" then rawColAttr else desc.Color
				if typeof(rawColAttr) ~= "Color3" then
					desc:SetAttribute("RZ_OrigCoreRedColor", rawCol)
				end

				-- Refine oversized glowing red console faces (03) into dark metal bezels with sleek recessed indicator strips + local spill
				-- A panel with its own readout stays lit: the readout is cut out of the panel's own colour
				local hasReadout = desc:FindFirstChild("RZ_L6_Screen") ~= nil
				local stripPart: BasePart? = nil
				local lightHost: BasePart = desc
				if isRedNeon and not isBeacon and not hasReadout and desc.Size.Magnitude >= 1.2 then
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
							desc:SetAttribute("RZ_StripColor", c)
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
					readout = hasReadout,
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
	tintCoreGlow(isAct3)
	for _, item in ipairs(coreRedEntries) do
		if not item.part.Parent then
			continue
		end
		local targetGlowPart = if item.strip and item.strip.Parent then item.strip else item.part
		if isAct3 then
			if not item.readout then
				targetGlowPart.Color = item.origColor
			end
			if item.light and item.light.Parent and item.origBrightness then
				item.light.Brightness = item.origBrightness
			end
		else
			-- A primed panel keeps the colour the server gave it when the map is re-bound
			local primedCol = item.part:GetAttribute("RZ_StripColor")
			if typeof(primedCol) == "Color3" then
				targetGlowPart.Color = primedCol
				if item.light and item.light.Parent then
					item.light.Color = primedCol
				end
				continue
			end
			if not item.readout then
				targetGlowPart.Color = Color3.fromRGB(238, 42, 34)
			end
			if item.light and item.light.Parent and item.origBrightness then
				item.light.Color = Color3.fromRGB(242, 42, 32)
				if item.light.Name == "RZ_CoreRedBounce" then
					item.light.Brightness = 1.90
					item.light.Range = 8.5
				else
					-- Beacons stay a small neon point until Act 3: their light only smeared red onto the nearest wall
					item.light.Brightness = if item.part.Name == "AlarmBeacon"
						then 0
						else math.clamp(item.origBrightness * 0.72, 1.0, 1.6)
					item.light.Range = math.min(item.light.Range, 9.5)
				end
			end
		end
	end
end

local function clearFacilityLights()
	for _, c in ipairs(indicatorConns) do
		c:Disconnect()
	end
	table.clear(indicatorConns)
	for _, c in ipairs(coreRedConns) do
		c:Disconnect()
	end
	table.clear(coreRedConns)
	for _, entry in ipairs(facilityLights) do
		if entry.buzzSound and entry.buzzSound.Parent then
			entry.buzzSound:Stop()
			entry.buzzSound:Destroy()
		end
	end
	table.clear(facilityLights)
	table.clear(retiredLights)
	table.clear(coreRedEntries)
	coreRedWasAct3 = nil
	for _, host in ipairs(localFxHosts) do
		if host.Parent then
			host:Destroy()
		end
	end
	table.clear(localFxHosts)
	table.clear(hazeRigs)
	table.clear(coreGlow)
	if localFxFolder and localFxFolder.Parent then
		localFxFolder:Destroy()
	end
	localFxFolder = nil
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

	-- The map ships dozens of shadow-casting lights. Only the core orb keeps its own; the 0.22s tick hands
	-- shadows to the nearest practicals (at most 3).
	for _, desc in ipairs(mapFolder:GetDescendants()) do
		if desc:IsA("Light") and desc.Shadows and desc.Name ~= "CoreLight" then
			desc.Shadows = false
		end
		-- Status LEDs are the size of a coin: at their map range they left coloured patches on floors with no visible source
		-- The core's own bulb lit the ceiling more than the room: the spill below the orb carries walls and floor instead
		if desc:IsA("PointLight") and desc.Name == "CoreLight" then
			desc.Range = math.min(desc.Range, 24)
			desc.Brightness = math.min(desc.Brightness, 1.1)
		end
		if desc:IsA("PointLight") and desc.Parent and desc.Parent.Name == "StatusCore" then
			desc.Range = math.min(desc.Range, 2.2)
			desc.Brightness = math.min(desc.Brightness, 0.5)
		end
	end

	detectKeyLandmarks(mapFolder)
	tuneWallSignsAndPosters(mapFolder)
	setupSignageGrazeLights(mapFolder)
	setupDepthLamps(mapFolder)
	setupBounceLights()
	setupContactPads(mapFolder, arch)
	boostFuseCellLanterns(mapFolder)
	setupCoreCyanSpill(mapFolder)
	setupSilhouetteRimLights(mapFolder)
	buildHazeRigs()

	bindCoreRedAccents(coreChamber, coreSystem)
	syncCoreRedAccents(tostring(Shared:GetAttribute("MatchState") or "Act1") == "Act3")

	local soundService = game:GetService("SoundService")
	local audioFolder = soundService:FindFirstChild("RZ_Audio")
	local buzzTpl = if audioFolder then audioFolder:FindFirstChild("FluorescentBuzz") else nil

	-- Pass 1: Couple every visible ceiling fluorescent (slanted 04 cyan strip, 00 corridor tube, 02 workbench overhead)
	-- to an unrotated world-downward SpotLight so slanted/angled fixtures cast real floor pools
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
						child.Range = 18
						child.Color = Color3.fromRGB(255, 188, 112)
					end
				end
				local sconceHost = spawnLocalFxHost("RZ_EngineSconceDownHost", pos + Vector3.new(0, -0.35, 0))
				local sconceSpot = Instance.new("SpotLight")
				sconceSpot.Name = "RZ_SconceDownPool"
				sconceSpot.Face = Enum.NormalId.Bottom
				sconceSpot.Color = Color3.fromRGB(255, 178, 96)
				sconceSpot.Brightness = 5.2
				sconceSpot.Angle = 50
				sconceSpot.Range = 18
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
				})
				continue
			end

			desc.Color = if inWorkshop and workshopKeyAssigned
				then Color3.fromRGB(62, 76, 86)
				elseif isCyanStrip then Color3.fromRGB(108, 198, 232)
				else Color3.fromRGB(122, 162, 188)

			if isOverheadStrip then
				-- One light per fixture: the downward pool below replaces the map's own SurfaceLight and PointLight pair,
				-- which sat against the ceiling and mirrored as ovals
				for _, child in ipairs(desc:GetChildren()) do
					if child:IsA("PointLight") or child:IsA("SurfaceLight") then
						retireLight(child)
					end
				end

				local allowWorkshopKey = (not inWorkshop) or not workshopKeyAssigned
				if inWorkshop and allowWorkshopKey then
					workshopKeyAssigned = true
				end
				local tubeCol = if inWorkshop
					then Color3.fromRGB(255, 232, 204)
					elseif isCyanStrip then Color3.fromRGB(196, 238, 250)
					else Color3.fromRGB(214, 232, 242)
				desc.Color = Color3.fromRGB(30, 40, 46)
				local tubeA, tubeB = buildTubeFixture(desc, if allowWorkshopKey then tubeCol else Color3.fromRGB(62, 76, 86))

				handledFixtures[desc] = true
				if not allowWorkshopKey then
					continue
				end

				-- World-aligned host guarantees Face = Bottom aims straight DOWN even on slanted strips (04) and angled tubes (00)
				local downHost = spawnLocalFxHost("RZ_FixtureDownHost", pos + Vector3.new(0, -0.35, 0))
				local poolSpot = Instance.new("SpotLight")
				poolSpot.Name = "RZ_FixturePool"
				poolSpot.Face = Enum.NormalId.Bottom
				local poolB = if inWorkshop then 2.2 else 5.0
				poolSpot.Brightness = poolB
				poolSpot.Angle = if inWorkshop then 60 else 104
				poolSpot.Range = if inWorkshop then 16 else 28
				poolSpot.Color = if inWorkshop
					then Color3.fromRGB(255, 206, 158)
					elseif isCyanStrip then Color3.fromRGB(124, 196, 236)
					else Color3.fromRGB(164, 206, 234)
				poolSpot.Shadows = false
				poolSpot.Parent = downHost

				idx += 1
				handledFixtures[desc] = true
				table.insert(facilityLights, {
					light = poolSpot,
					part = desc,
					origBrightness = poolB,
					origColor = poolSpot.Color,
					hazeTop = if inWorkshop then nil else 2.4,
					hazeWidth = if inWorkshop then nil else 6,
					flickers = (not inWorkshop) and (idx % 4 == 0),
					phaseOffset = idx * 1.73,
					isHorrorLamp = false,
					canCastShadow = true,
					buzzSound = nil,
					bulb = tubeA,
					bulb2 = tubeB,
					bulbColor = tubeCol,
				})
			end
		end
	end

	local coreStrip = if coreChamber then coreChamber:FindFirstChild("CeilingLight") else nil
	if coreStrip and coreStrip:IsA("BasePart") then
		coreStrip.Color = Color3.fromRGB(30, 40, 46)
		buildTubeFixture(coreStrip, Color3.fromRGB(128, 226, 244))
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
			if desc.Name == "RZ_CoreRedBounce" or desc.Name == "RZ_SignSpill" then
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
					desc.Range = 18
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
					sconceSpot.Angle = 50
					sconceSpot.Range = 18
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
			})
		end
	end

	-- Pass 3: RZ_PRP_HorrorLamp_01 pendants (Map.HorrorLamps): one warm downward SpotLight each.
	-- The bulb-level LampGlow is off: under real per-pixel light it only mirrored as pasted ovals on walls and ceilings.
	local lamps = mapFolder:FindFirstChild("HorrorLamps")
	if lamps then
		for _, lamp in ipairs(lamps:GetChildren()) do
			local bulb = lamp:FindFirstChild("Bulb")
			local spot = if bulb then bulb:FindFirstChild("LampLight") else nil
			if not (bulb and bulb:IsA("BasePart") and spot and spot:IsA("Light")) then
				continue
			end
			local glow = bulb:FindFirstChild("LampGlow")
			local shadeGlow: Light? = nil
			if glow and glow:IsA("Light") then
				glow.Enabled = false
				if glow:IsA("PointLight") then
					-- Reaches the inside of its own shade and nothing else: a longer range mirrored as ovals on walls and ceilings
					glow.Range = 2.6
					glow.Brightness = 3
					glow.Color = Color3.fromRGB(255, 170, 92)
					shadeGlow = glow
				end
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
			-- The workshop pendant beside the fuse cell is the room key: wide enough to land on bench and crate tops
			local isWorkshopKey = inWorkshop
				and workshopCenter ~= nil
				and Vector3.new(bulb.Position.X - workshopCenter.X, 0, bulb.Position.Z - workshopCenter.Z).Magnitude < 5
			local tunedSpotB = if isWorkshopKey
				then 2.9
				elseif inWorkshop then 2.6
				else math.clamp((rawSpotB :: number) * 2.8, 6.0, 7.5)
			local tunedSpotCol = if isSpecialCol
				then rawSpotCol
				elseif inWorkshop then Color3.fromRGB(255, 206, 158)
				else Color3.fromRGB(255, 178, 104)
			spot.Brightness = tunedSpotB
			spot.Color = tunedSpotCol
			if spot:IsA("SpotLight") then
				local rawSpotRange = tonumber(spot:GetAttribute("RZ_OrigRange"))
				if not rawSpotRange then
					rawSpotRange = spot.Range
					spot:SetAttribute("RZ_OrigRange", rawSpotRange)
				end
				spot.Range = if inWorkshop then 22 else 26
				-- A pool with a visible edge that still climbs the lower wall of its own corridor
				spot.Angle = if inWorkshop then 110 else 108
			end

			local rawBulbColAttr = bulb:GetAttribute("RZ_OrigColor")
			local rawBulbCol: Color3 = if typeof(rawBulbColAttr) == "Color3" then rawBulbColAttr else bulb.Color
			if typeof(rawBulbColAttr) ~= "Color3" then
				bulb:SetAttribute("RZ_OrigColor", rawBulbCol)
			end
			-- Rich warm sodium-amber bulb
			local tunedBulbCol = if isSpecialCol then rawBulbCol else Color3.fromRGB(235, 96, 30)
			bulb.Color = tunedBulbCol
			local fitA: BasePart?, fitB: BasePart? = nil, nil
			-- The alcove behind the 04 machine: its pendant is hidden from the room, only its light shows
			if math.abs(bulb.Position.X) < 2 and math.abs(bulb.Position.Z - 118) < 3 then
				fitA, fitB = buildScallopFittings(mapFolder, bulb.Position, tunedBulbCol)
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
				bulb = bulb,
				bulbColor = tunedBulbCol,
				bulb2 = fitA,
				bulb3 = fitB,
				shadeGlow = shadeGlow,
				hazeTop = 1.1,
				hazeWidth = 6.5,
			})
		end
	end
end

-- The map streams in over several seconds, so one bind at load time leaves late lamps on their raw values.
-- Bind again once new lights stop arriving (or after 4 s at most).
local mapStreamConn: RBXScriptConnection? = nil
local rebindAt = 0
local rebindPending = false
local function watchStreamedLights(mapFolder: Instance)
	if mapStreamConn then
		mapStreamConn:Disconnect()
	end
	mapStreamConn = mapFolder.DescendantAdded:Connect(function(desc)
		if not desc:IsA("Light") or string.sub(desc.Name, 1, 3) == "RZ_" then
			return
		end
		rebindAt = os.clock() + 0.8
		if rebindPending then
			return
		end
		rebindPending = true
		task.spawn(function()
			local deadline = os.clock() + 4
			repeat
				task.wait(0.2)
			until os.clock() >= rebindAt or os.clock() >= deadline
			rebindPending = false
			if mapFolder.Parent == workspace then
				bindMapLights(mapFolder)
			end
		end)
	end)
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
		watchStreamedLights(curMap)
	end
	workspace.ChildAdded:Connect(function(child)
		if child.Name == "Map" then
			task.delay(0.35, function()
				if child.Parent == workspace then
					bindMapLights(child)
					watchStreamedLights(child)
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
					if entry.light.Parent and entry.light.Shadows then
						entry.light.Shadows = false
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
			local vigAlpha = math.clamp(fear * (if reduced then 0.30 else 0.40), 0, 0.42)
			local edgeTrans = math.clamp(1 - vigAlpha, 0.30, 1)
			for _, f in ipairs(fearVignetteEdges) do
				if f.Parent then
					f.BackgroundTransparency = edgeTrans
				end
			end

			-- 5) Facility ceiling lights: fluorescent flicker, Act 2 dim, Echo proximity light-drain, Act 3 red pulse,
			-- and mobile-safe nearest-3 shadow budget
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
			-- Measured from a point ahead of the camera, so lamps behind the player do not spend the budget
			local cam = workspace.CurrentCamera
			local shadowFrom = if cam then pPos + cam.CFrame.LookVector * SHADOW_LOOK_AHEAD else pPos
			if not lowGfx then
				for _, entry in ipairs(facilityLights) do
					if not entry.canCastShadow then
						continue
					end
					if not (entry.light.Parent and entry.part.Parent) then
						continue
					end
					local d = (entry.part.Position - shadowFrom).Magnitude
					if entry.light.Shadows then
						d -= SHADOW_HOLD_BONUS
					end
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

			-- Hand the haze pool to the nearest lamps that carry a shaft (steady lamps only, so haze never strobes)
			if #hazeRigs > 0 then
				table.clear(hazePick)
				for _, entry in ipairs(facilityLights) do
					if entry.hazeWidth and not entry.flickers and entry.light.Parent and entry.part.Parent then
						local d = (entry.part.Position - pPos).Magnitude
						if d >= HAZE_MIN_DIST and d <= HAZE_MAX_DIST then
							entry.hazeDist = d
							table.insert(hazePick, entry)
						end
					end
				end
				table.sort(hazePick, nearerHaze)
				for i = #hazePick, #hazeRigs + 1, -1 do
					hazePick[i] = nil
				end
				for _, rig in ipairs(hazeRigs) do
					local at = if rig.entry then table.find(hazePick, rig.entry) else nil
					if at then
						table.remove(hazePick, at)
						local e = rig.entry :: LightEntry
						setHazeRig(rig, e, isAct3, e.light.Brightness > e.origBrightness * 0.5)
					else
						rig.entry = nil
					end
				end
				for _, rig in ipairs(hazeRigs) do
					if rig.entry == nil then
						local e = table.remove(hazePick)
						setHazeRig(rig, e, isAct3, e ~= nil and e.light.Brightness > e.origBrightness * 0.5)
					end
				end
			end

			for _, l in ipairs(retiredLights) do
				if l.Enabled then
					l.Enabled = false
				end
			end
			for _, e in ipairs(coreGlow) do
				local at = e.Parent
				if at and at:IsA("Attachment") then
					local d = (at.WorldPosition - pPos).Magnitude
					e.Enabled = d < (if e.Enabled then CORE_GLOW_OFF_DIST else CORE_GLOW_OFF_DIST - LIGHT_HOLD_DIST)
				end
			end
			for _, pl in ipairs(repairGlows) do
				local led = pl.Parent
				if led and led:IsA("BasePart") then
					local d = (led.Position - pPos).Magnitude
					pl.Enabled = d < (if pl.Enabled then REPAIR_GLOW_OFF_DIST else REPAIR_GLOW_OFF_DIST - LIGHT_HOLD_DIST)
				end
			end

			for _, entry in ipairs(facilityLights) do
				if not (entry.light.Parent and entry.part.Parent) then
					continue
				end
				local lPos = entry.part.Position
				local distToPlayer = (lPos - pPos).Magnitude
				-- Skip lights very far from player to stay super fast (drop their shadows first)
				if entry.shadeGlow then
					local wantGlow = distToPlayer < SHADE_GLOW_DIST and entry.light.Brightness > 0.5
					if entry.shadeGlow.Enabled ~= wantGlow then
						entry.shadeGlow.Enabled = wantGlow
					end
				end
				local offDist = entry.offDist or LIGHT_OFF_DIST
				local wantOn = distToPlayer < (if entry.light.Enabled then offDist else offDist - LIGHT_HOLD_DIST)
				if entry.light.Enabled ~= wantOn then
					entry.light.Enabled = wantOn
				end
				if distToPlayer > 110 then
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
						-- Lamps on the far side of the Echo keep a faint pool, so its body reads as a silhouette against them
						-- (bounce lights do not: they would light its body instead)
						if entry.offDist == nil and distToPlayer > echoDist + 4 then
							targetB = math.max(targetB, baseB * 0.3)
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
					local bulbCol = if isAct3 then targetCol else (entry.bulbColor or targetCol)
					entry.bulb.Color = Color3.fromRGB(26, 22, 18):Lerp(bulbCol, ratio)
					if entry.bulb2 then
						entry.bulb2.Color = entry.bulb.Color
					end
					if entry.bulb3 then
						entry.bulb3.Color = entry.bulb.Color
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
