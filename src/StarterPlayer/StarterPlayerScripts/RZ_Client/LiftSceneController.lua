--!strict
-- StarterPlayerScripts.RZ_Client.LiftSceneController
-- Drives the playable 28-30s Opening Lift Scene visuals, SurfaceGuis (FloorIndicator & WallMonitor),
-- RZ_LiftFX emergency lights & speaker audio, blackout veil, Noise Meter teaser,
-- and distant corridor yellow light flicker. Zero camera shake by default (opt-in only).

local GuiService = game:GetService("GuiService")
local Lighting = game:GetService("Lighting")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local UiTheme = require(Shared:WaitForChild("UiTheme"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local LiftSequenceRemote = Remotes:WaitForChild("LiftSequence", 10) :: RemoteEvent?

local AudioController = require(script.Parent:WaitForChild("AudioController"))

local LiftSceneController = {}

local localPlayer = Players.LocalPlayer
local reduceFlashing = false
local cameraShakeEnabled = false
local seqToken = 0
local joltShakeConn: RBXScriptConnection? = nil
local monitorAnimConn: RBXScriptConnection? = nil
local flickerConn: RBXScriptConnection? = nil
local activeRadioSound: Sound? = nil

local onSubtitleCb: ((string, number) -> ())? = nil
local onNoiseTeaserCb: ((number) -> ())? = nil

local function isReduced(): boolean
	return reduceFlashing or GuiService.ReducedMotionEnabled
end

-- In-cab descent screen overlay refs (Facility Terminal v3 telemetry bar, visible only during active lift descent)
local liftOverlayGui: ScreenGui? = nil
local liftOverlayScale: UIScale? = nil

local liftOverlayStroke: UIStroke? = nil
local liftOverlayPhaseLbl: TextLabel? = nil
local liftOverlayFloorChip: Frame? = nil
local liftOverlayFloorStroke: UIStroke? = nil
local liftOverlayFloorLbl: TextLabel? = nil
local liftOverlaySignalChip: Frame? = nil
local liftOverlaySignalStroke: UIStroke? = nil
local liftOverlaySignalLbl: TextLabel? = nil

local function updateLiftOverlayScale()
	if not liftOverlayScale then return end
	local cam = workspace.CurrentCamera
	local vp = if cam then cam.ViewportSize else Vector2.new(1280, 720)
	if vp.X <= 1 or vp.Y <= 1 then return end
	local pref = UiTheme.GetPreferredInput()
	local minScale = if pref == "Touch" then 0.86 else 0.60
	local maxScale = if pref == "Gamepad" then 1.35 else 1.12
	liftOverlayScale.Scale = math.clamp(math.min(vp.X / 1280, vp.Y / 720), minScale, maxScale)
end

local function ensureLiftOverlayGui(): ScreenGui?
	if liftOverlayGui and liftOverlayGui.Parent then
		return liftOverlayGui
	end
	local pg = localPlayer:FindFirstChild("PlayerGui")
	if not (pg and pg:IsA("PlayerGui")) then return nil end

	local existing = pg:FindFirstChild("RZ_LiftOverlayGui")
	if existing then existing:Destroy() end

	local sg = Instance.new("ScreenGui")
	sg.Name = "RZ_LiftOverlayGui"
	sg.DisplayOrder = 18
	sg.IgnoreGuiInset = false
	sg.ScreenInsets = Enum.ScreenInsets.CoreUISafeInsets
	sg.SafeAreaCompatibility = Enum.SafeAreaCompatibility.None
	sg.ResetOnSpawn = false
	sg.Enabled = false
	sg.Parent = pg
	liftOverlayGui = sg

	local sc = Instance.new("UIScale")
	sc.Name = "RZ_DeviceScale"
	sc.Scale = 1
	sc.Parent = sg
	liftOverlayScale = sc
	updateLiftOverlayScale()

	local bar = Instance.new("Frame")
	bar.Name = "LiftTelemetryBar"
	bar.AnchorPoint = Vector2.new(0.5, 0)
	bar.Position = UDim2.new(0.5, 0, 0, 12)
	bar.Size = UDim2.new(0, 0, 0, 44)
	bar.AutomaticSize = Enum.AutomaticSize.X
	bar.ClipsDescendants = true
	bar.ZIndex = 10
	bar.Parent = sg
	UiTheme.ApplyPanel(bar, {
		bg = UiTheme.Palette.Panel,
		transparency = 0.12,
		cornerRadius = 2,
		strokeColor = UiTheme.Palette.Stroke,
		strokeThickness = 1,
		strokeTransparency = 0,
	})

	liftOverlayStroke = bar:FindFirstChildOfClass("UIStroke")

	local barSizeCon = Instance.new("UISizeConstraint")
	barSizeCon.MinSize = Vector2.new(200, 44)
	barSizeCon.MaxSize = Vector2.new(600, 48)
	barSizeCon.Parent = bar

	local row = Instance.new("Frame")
	row.Name = "Row"
	row.Size = UDim2.new(0, 0, 1, 0)
	row.AutomaticSize = Enum.AutomaticSize.X
	row.BackgroundTransparency = 1
	row.ZIndex = 12
	row.Parent = bar

	local rowPad = Instance.new("UIPadding")
	rowPad.PaddingLeft = UDim.new(0, 14)
	rowPad.PaddingRight = UDim.new(0, 12)
	rowPad.Parent = row

	local rowLayout = Instance.new("UIListLayout")
	rowLayout.FillDirection = Enum.FillDirection.Horizontal
	rowLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	rowLayout.VerticalAlignment = Enum.VerticalAlignment.Center
	rowLayout.Padding = UDim.new(0, 12)
	rowLayout.SortOrder = Enum.SortOrder.LayoutOrder
	rowLayout.Parent = row

	local phaseLbl = Instance.new("TextLabel")
	phaseLbl.Name = "PhaseStatus"
	phaseLbl.LayoutOrder = 1
	phaseLbl.Size = UDim2.new(0, 0, 1, 0)
	phaseLbl.AutomaticSize = Enum.AutomaticSize.X
	phaseLbl.BackgroundTransparency = 1
	phaseLbl.FontFace = UiTheme.FontFaces.Mono
	phaseLbl.Text = "DOORS SEALED"
	phaseLbl.TextColor3 = UiTheme.Palette.Bone
	phaseLbl.TextSize = 14
	phaseLbl.TextXAlignment = Enum.TextXAlignment.Left
	phaseLbl.TextYAlignment = Enum.TextYAlignment.Center
	phaseLbl.ZIndex = 13
	phaseLbl.Parent = row
	liftOverlayPhaseLbl = phaseLbl

	local floorChip, _ = UiTheme.MakeChip(row, "B1", "empty")
	floorChip.Name = "FloorChip"
	floorChip.LayoutOrder = 2
	floorChip.Size = UDim2.fromOffset(56, 26)
	floorChip.ZIndex = 13
	liftOverlayFloorChip = floorChip
	liftOverlayFloorStroke = floorChip:FindFirstChildOfClass("UIStroke")
	local flLbl = floorChip:FindFirstChild("Label")
	if flLbl and flLbl:IsA("TextLabel") then
		flLbl.TextSize = 14
		flLbl.TextColor3 = UiTheme.Palette.Bone
		flLbl.ZIndex = 14
		liftOverlayFloorLbl = flLbl
	end

	local signalChip, _ = UiTheme.MakeChip(row, "LINK OK", "done")
	signalChip.Name = "SignalChip"
	signalChip.LayoutOrder = 3
	signalChip.Size = UDim2.fromOffset(84, 26)
	signalChip.ZIndex = 13
	liftOverlaySignalChip = signalChip
	liftOverlaySignalStroke = signalChip:FindFirstChildOfClass("UIStroke")
	local sigLbl = signalChip:FindFirstChild("Label")
	if sigLbl and sigLbl:IsA("TextLabel") then
		sigLbl.TextSize = 14
		sigLbl.ZIndex = 14
		liftOverlaySignalLbl = sigLbl
	end

	return sg
end

local function setLiftOverlayVisible(visible: boolean)
	local sg = if visible then ensureLiftOverlayGui() else liftOverlayGui
	if not sg then return end
	if visible then
		updateLiftOverlayScale()
	end
	sg.Enabled = visible
end

local function setLiftOverlayAccent(isDanger: boolean)
	if liftOverlayStroke then
		liftOverlayStroke.Color = if isDanger then UiTheme.Palette.Danger else UiTheme.Palette.Stroke
	end
end

local function setLiftOverlayPhase(text: string, color: Color3?)
	if liftOverlayPhaseLbl then
		liftOverlayPhaseLbl.Text = text
		liftOverlayPhaseLbl.TextColor3 = color or UiTheme.Palette.Bone
	end
end

local function setLiftOverlayFloor(floorLabel: string, isDanger: boolean?)
	if not liftOverlayFloorChip or not liftOverlayFloorLbl or not liftOverlayFloorStroke then return end
	local isZero = (floorLabel == "SUB-LEVEL ZERO")
	local textCol = if isDanger
		then UiTheme.Palette.DangerText
		elseif isZero then UiTheme.Palette.Signal
		else UiTheme.Palette.Bone
	local strokeCol = if isDanger
		then UiTheme.Palette.Danger
		elseif isZero then UiTheme.Palette.Signal
		else UiTheme.Palette.Stroke
	liftOverlayFloorLbl.Text = floorLabel
	liftOverlayFloorLbl.TextColor3 = textCol
	liftOverlayFloorChip.BackgroundColor3 = UiTheme.Palette.Bg
	liftOverlayFloorStroke.Color = strokeCol
	if not isReduced() then
		UiTheme.Pop(liftOverlayFloorChip, 1.06, 0.14)
	end
end

local function setLiftOverlaySignal(isLost: boolean)
	if not liftOverlaySignalChip or not liftOverlaySignalLbl or not liftOverlaySignalStroke then return end
	-- One chip fewer while all is well: the link only matters once it breaks
	liftOverlaySignalChip.Visible = false
	if isLost then
		liftOverlaySignalLbl.Text = "0.0 Hz LOCK"
		liftOverlaySignalLbl.TextColor3 = UiTheme.Palette.DangerText
		liftOverlaySignalChip.BackgroundColor3 = UiTheme.Palette.Bg
		liftOverlaySignalStroke.Color = UiTheme.Palette.Danger
	else
		liftOverlaySignalLbl.Text = "LINK OK"
		liftOverlaySignalLbl.TextColor3 = UiTheme.Palette.Signal
		liftOverlaySignalChip.BackgroundColor3 = UiTheme.Palette.Bg
		liftOverlaySignalStroke.Color = UiTheme.Palette.Signal
	end
end

-- === Echo body (client copy) ===
-- Poses the real Echo mesh outside a match. The template is a script-free copy of RZ_PH_Echo's 16 mesh parts
-- somewhere under RZ_Shared.ScareModels. Joint names and signs follow design/models/echo_v2/src/rig_pose.py.
export type EchoRig = {
	model: Model,
	parts: { { part: BasePart, bone: string, rest: CFrame } },
	joints: { [string]: Vector3 },
	soleY: number,
}
export type EchoPose = {
	crouch: number?, lean: number?, twist: number?, roll: number?,
	headPitch: number?, headYaw: number?, headRoll: number?, jaw: number?,
	armFwdL: number?, armFwdR: number?, armOutL: number?, armOutR: number?, elbowL: number?, elbowR: number?,
	stanceL: number?, stanceR: number?,
	headAt: Vector3?, -- puts the middle of the head here (root space)
	handL: Vector3?, handR: Vector3?, -- wrist targets (root space); fingers point up, palm to -Z
	handRollL: number?, handRollR: number?,
}

local ECHO_JOINTS: { [string]: Vector3 } = {
	Neck = Vector3.new(0, 3.18, -0.68), Jaw = Vector3.new(0, 3.28, -0.84), Pelvis = Vector3.new(0, 0.36, 0.06),
	ShoulderL = Vector3.new(0.98, 2.48, -0.12), ShoulderR = Vector3.new(-0.98, 2.38, -0.14),
	ElbowL = Vector3.new(1.27, 0.72, 0.08), ElbowR = Vector3.new(-1.26, 0.62, 0.06),
	WristL = Vector3.new(1.36, -1.59, -0.04), WristR = Vector3.new(-1.38, -1.9, -0.06),
	HipL = Vector3.new(0.36, -0.45, 0.02), HipR = Vector3.new(-0.36, -0.45, 0.02),
	KneeL = Vector3.new(0.42, -2.36, 0.02), KneeR = Vector3.new(-0.42, -2.36, 0.02),
	AnkleL = Vector3.new(0.42, -4.28, 0.02), AnkleR = Vector3.new(-0.42, -4.28, 0.02),
}

local function findEchoTemplate(): Instance?
	local models = Shared:FindFirstChild("ScareModels")
	if not models then return nil end
	for _, m in ipairs(models:GetChildren()) do
		if m:FindFirstChild("echo_jaw", true) and m:FindFirstChild("echo_clawsL", true) then return m end
	end
	return nil
end

function LiftSceneController.BuildEcho(parent: Instance): EchoRig?
	local src = findEchoTemplate()
	if not src then return nil end
	local root = src:FindFirstChild("HumanoidRootPart", true)
	local visual = src:FindFirstChild("RZ_Visual", true) or src
	local origin = if root and root:IsA("BasePart") then root.CFrame elseif src:IsA("Model") then src:GetPivot() else CFrame.identity
	local joints = table.clone(ECHO_JOINTS)
	for name in pairs(ECHO_JOINTS) do
		local v = visual:GetAttribute("J_" .. name)
		if typeof(v) == "Vector3" then joints[name] = v end
	end
	local model = Instance.new("Model")
	model.Name = "Echo"
	local rig: EchoRig = { model = model, parts = {}, joints = joints, soleY = -4.64 }
	for _, d in ipairs(src:GetDescendants()) do
		if d:IsA("BasePart") and string.sub(d.Name, 1, 5) == "echo_" then
			local p = d:Clone()
			for _, c in ipairs(p:GetChildren()) do
				if not c:IsA("SurfaceAppearance") then c:Destroy() end
			end
			p.Anchored = true
			p.CanCollide = false
			p.CanQuery = false
			p.CanTouch = false
			p.Transparency = 0
			p.Parent = model
			local rest = origin:ToObjectSpace(d.CFrame)
			table.insert(rig.parts, { part = p, bone = string.sub(d.Name, 6), rest = rest })
			if d.Name == "echo_footL" then rig.soleY = rest.Position.Y - 0.21 end
		end
	end
	model.Parent = parent
	return rig
end

local function pivotAt(p: Vector3, r: CFrame): CFrame
	return CFrame.new(p) * r * CFrame.new(-p)
end

local function turnBetween(a: Vector3, b: Vector3): CFrame
	local u, v = a.Unit, b.Unit
	local axis = u:Cross(v)
	if axis.Magnitude < 1e-4 then return CFrame.identity end
	return CFrame.fromAxisAngle(axis.Unit, math.acos(math.clamp(u:Dot(v), -1, 1)))
end

function LiftSceneController.PoseEcho(rig: EchoRig, root: CFrame, pose: EchoPose)
	local J = rig.joints
	local crouch, lean = pose.crouch or 0, pose.lean or 0
	local seg = (J.HipL - J.KneeL).Magnitude
	local flex = math.acos(math.clamp(1 - crouch / (2 * seg), -1, 1))
	local stL, stR = pose.stanceL or 0, pose.stanceR or 0
	local plant = 2 * seg * math.cos(flex) * (1 - math.cos(math.min(math.abs(stL), math.abs(stR))))
	local bones: { [string]: CFrame } = {}
	local function upper(base: CFrame): (CFrame, CFrame)
		local torso = base * pivotAt(J.Pelvis, CFrame.Angles(-lean, pose.twist or 0, pose.roll or 0))
		local head = torso * pivotAt(J.Neck, CFrame.Angles(lean * 0.86 + (pose.headPitch or 0), pose.headYaw or 0, pose.headRoll or 0))
		return torso, head
	end
	local base = CFrame.new(0, -crouch - plant, 0)
	if pose.headAt then
		local _, h = upper(base)
		base = CFrame.new(pose.headAt - h * (J.Neck + Vector3.new(0, 0.26, -0.14))) * base
	end
	local torso, head = upper(base)
	bones.torso, bones.head = torso, head
	bones.jaw = head * pivotAt(J.Jaw, CFrame.Angles(-(pose.jaw or 0), 0, (pose.jaw or 0) * 0.06))
	bones.pelvis = base * pivotAt((J.HipL + J.HipR) / 2, CFrame.Angles(-lean * 0.12, 0, 0))
	for _, side in ipairs({ "L", "R" }) do
		local s = if side == "L" then 1 else -1
		local stance = if side == "L" then stL else stR
		local thigh = base * pivotAt(J["Hip" .. side], CFrame.Angles(flex + stance, 0, s * 0.044))
		local shin = thigh * pivotAt(J["Knee" .. side], CFrame.Angles(-2 * flex, 0, 0))
		bones["thigh" .. side], bones["shin" .. side] = thigh, shin
		bones["foot" .. side] = shin * pivotAt(J["Ankle" .. side], CFrame.Angles(flex - stance, 0, -s * 0.044))

		local sh, el, wr = J["Shoulder" .. side], J["Elbow" .. side], J["Wrist" .. side]
		local target = if side == "L" then pose.handL else pose.handR
		if target then
			-- Two-bone reach: the elbow drops down, out and away from the glass
			local from = torso * sh
			local a, b = (el - sh).Magnitude, (wr - el).Magnitude
			local to = target - from
			local d = math.clamp(to.Magnitude, math.abs(a - b) + 0.05, a + b - 0.05)
			local dir = to.Unit
			local pole = Vector3.new(s * 0.9, -1, 0.55)
			local out = (pole - dir * pole:Dot(dir)).Unit
			local along = (a * a - b * b + d * d) / (2 * d)
			local elbow = from + dir * along + out * math.sqrt(math.max(0, a * a - along * along))
			local wrist = from + dir * d
			bones["uarm" .. side] = CFrame.new(from) * turnBetween(el - sh, elbow - from) * CFrame.new(-sh)
			bones["farm" .. side] = CFrame.new(elbow) * turnBetween(wr - el, wrist - elbow) * CFrame.new(-el)
			local roll = (if side == "L" then pose.handRollL else pose.handRollR) or 0
			bones["claws" .. side] = CFrame.new(wrist) * CFrame.Angles(0, 0, roll) * CFrame.Angles(math.pi - 0.12, 0, 0) * CFrame.new(-wr)
		else
			local fwd = (if side == "L" then pose.armFwdL else pose.armFwdR) or 0
			local open = (if side == "L" then pose.armOutL else pose.armOutR) or 0
			local bend = (if side == "L" then pose.elbowL else pose.elbowR) or 0
			local uarm = torso * pivotAt(sh, CFrame.Angles(lean + fwd, s * 0.12, s * open))
			local farm = uarm * pivotAt(el, CFrame.Angles(bend, 0, -s * 0.18))
			bones["uarm" .. side], bones["farm" .. side] = uarm, farm
			bones["claws" .. side] = farm * pivotAt(wr, CFrame.Angles(-0.18, 0, 0))
		end
	end
	for _, it in ipairs(rig.parts) do
		local bone = bones[it.bone]
		if bone then it.part.CFrame = root * bone * it.rest end
	end
end

-- === Descent set (client only) ===
-- The lobby cab doors are swapped, for this client and this ride, for doors with two real openings. Behind them a
-- short piece of lift shaft climbs past: brackets, cable clamps, level marks and one lamp per turn, and the lamp's
-- light comes through the openings into the cab. Nothing here moves the camera.
type Crack = { frame: Frame, at: number }
type Pane = { door: BasePart, parts: { { part: BasePart, rel: CFrame } }, glass: BasePart, cracks: { Crack }, side: number }
type DescentFx = {
	folder: Folder,
	panes: { Pane },
	climbers: { { part: BasePart, rel: CFrame, phase: number } },
	marks: { TextLabel },
	hidden: { [Instance]: any },
	lampGlow: BasePart,
	lampLight: PointLight,
	faceLight: SpotLight,
	fill: PointLight,
	origin: CFrame,
	conn: RBXScriptConnection?,
	travel: number,
	speed: number,
	targetSpeed: number,
	stopped: boolean,
	echo: EchoRig?,
	echoPane: Pane?,
	arrivedAt: number?,
	hitAt: number?,
}
local descentFx: DescentFx? = nil
local shaftColor = Color3.fromRGB(255, 176, 104)
local SHAFT_H = 16 -- studs of shaft in one turn: the climbers wrap inside this height
local SHAFT_DEPTH = 5.2
local PANE_W, PANE_H = 3.6, 4.4
local PANE_Y = -0.5

local function destroyDescentFx()
	local fx = descentFx
	descentFx = nil
	if not fx then return end
	if fx.conn then fx.conn:Disconnect() end
	for inst, was in pairs(fx.hidden) do
		if inst:IsA("BasePart") or inst:IsA("Decal") then
			inst.LocalTransparencyModifier = 0
		elseif inst:IsA("SurfaceGui") or inst:IsA("Light") then
			inst.Enabled = was
		end
	end
	fx.folder:Destroy()
end

local function fxPart(parent: Instance, name: string, size: Vector3, color: Color3, material: Enum.Material): Part
	local p = Instance.new("Part")
	p.Name = name
	p.Size = size
	p.Color = color
	p.Material = material
	p.Anchored = true
	p.CanCollide = false
	p.CanQuery = false
	p.CanTouch = false
	p.Parent = parent
	return p
end

-- Hides something for this client until the ride ends.
local function hideLocally(fx: DescentFx, inst: Instance)
	local list = inst:GetDescendants()
	table.insert(list, inst)
	for _, d in ipairs(list) do
		if d:IsA("BasePart") or d:IsA("Decal") then
			fx.hidden[d] = 0
			d.LocalTransparencyModifier = 1
		elseif d:IsA("SurfaceGui") or d:IsA("Light") then
			fx.hidden[d] = d.Enabled
			d.Enabled = false
		end
	end
end

-- Star cracks around the points that take the blow. Each piece knows how far from its centre it starts, so the
-- damage can spread by raising one number.
-- `hollow` starts the rays off the middle; nothing at all is drawn inside the first one, so the face there can be read.
local function drawCracks(glass: BasePart, points: { { at: Vector2, hollow: number } }): { Crack }
	local res = 2 -- the pattern is laid out at 60 px per stud and drawn at twice that, for hairlines
	local sg = Instance.new("SurfaceGui")
	sg.Name = "Cracks"
	sg.Face = Enum.NormalId.Front
	sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	sg.PixelsPerStud = 60 * res
	sg.LightInfluence = 0.7
	sg.Brightness = 1
	sg.Parent = glass
	local rng = Random.new(7)
	local cracks: { Crack } = {}
	local w, h = PANE_W * 60, PANE_H * 60
	local function line(a: Vector2, b: Vector2, thick: number, at: number)
		if math.min(a.X, b.X) < 2 or math.max(a.X, b.X) > w - 2 or math.min(a.Y, b.Y) < 2 or math.max(a.Y, b.Y) > h - 2 then return end
		if ((a + b) / 2 - points[1].at).Magnitude < points[1].hollow - 2 then return end
		local f = Instance.new("Frame")
		f.AnchorPoint = Vector2.new(0.5, 0.5)
		f.Position = UDim2.fromOffset((a.X + b.X) / 2 * res, (a.Y + b.Y) / 2 * res)
		f.Size = UDim2.fromOffset((b - a).Magnitude * res + 1, thick)
		f.Rotation = math.deg(math.atan2(b.Y - a.Y, b.X - a.X))
		f.BackgroundColor3 = Color3.fromRGB(226, 218, 204)
		f.BackgroundTransparency = if thick > 2 then 0.25 else 0.55
		f.BorderSizePixel = 0
		f.Visible = false
		f.Parent = sg
		table.insert(cracks, { frame = f, at = at })
	end
	for _, point in ipairs(points) do
		local c, hollow = point.at, point.hollow
		local rays = 11
		local nodes: { { Vector2 } } = {}
		for i = 1, rays do
			local ang = (i + rng:NextNumber(-0.3, 0.3)) / rays * math.pi * 2
			local from = c + Vector2.new(math.cos(ang), math.sin(ang)) * hollow
			local dist = 0
			nodes[i] = {}
			for k = 1, rng:NextInteger(4, 8) do
				ang += rng:NextNumber(-0.22, 0.22)
				local len = rng:NextNumber(10, 20) + k * 3
				local to = from + Vector2.new(math.cos(ang), math.sin(ang)) * len
				line(from, to, if k <= 2 then 2.5 elseif k <= 4 then 2 else 1, dist)
				if k >= 3 and rng:NextNumber() < 0.4 then
					local fork = ang + (if rng:NextNumber() < 0.5 then 0.7 else -0.7)
					line(to, to + Vector2.new(math.cos(fork), math.sin(fork)) * len * 0.8, 1, dist + len)
				end
				dist += len
				from = to
				nodes[i][k] = to
			end
		end
		-- Short rings between neighbouring rays, near the blow only
		for i = 1, rays do
			local n = i % rays + 1
			for k = 1, 3 do
				if nodes[i][k] and nodes[n][k] and rng:NextNumber() < 0.3 then
					line(nodes[i][k], nodes[n][k], 1, k * 18)
				end
			end
		end
	end
	return cracks
end

local function buildPane(fx: DescentFx, door: BasePart, side: number)
	local folder = fx.folder
	local parts: { { part: BasePart, rel: CFrame } } = {}
	local function add(p: BasePart, x: number, y: number, z: number)
		table.insert(parts, { part = p, rel = CFrame.new(x, y, z) })
	end
	local steel = Color3.fromRGB(44, 42, 40)
	local W, H, D = door.Size.X, door.Size.Y, door.Size.Z
	-- The door itself, rebuilt around the opening
	local l, r = side - PANE_W / 2, side + PANE_W / 2
	local b, t = PANE_Y - PANE_H / 2, PANE_Y + PANE_H / 2
	local function slab(x0: number, x1: number, y0: number, y1: number)
		if x1 - x0 < 0.05 or y1 - y0 < 0.05 then return end
		local p = fxPart(folder, "DoorSlab", Vector3.new(x1 - x0, y1 - y0, D), door.Color, door.Material)
		p.MaterialVariant = door.MaterialVariant
		add(p, (x0 + x1) / 2, (y0 + y1) / 2, 0)
	end
	slab(-W / 2, l, -H / 2, H / 2)
	slab(r, W / 2, -H / 2, H / 2)
	slab(l, r, t, H / 2)
	slab(l, r, -H / 2, b)
	local zFace = -D / 2 - 0.05
	for _, f in ipairs({
		{ n = "FrameTop", s = Vector3.new(PANE_W + 0.36, 0.2, 0.3), x = 0, y = PANE_H / 2 + 0.08 },
		{ n = "FrameBottom", s = Vector3.new(PANE_W + 0.36, 0.2, 0.3), x = 0, y = -PANE_H / 2 - 0.08 },
		{ n = "FrameL", s = Vector3.new(0.2, PANE_H + 0.3, 0.3), x = -PANE_W / 2 - 0.08, y = 0 },
		{ n = "FrameR", s = Vector3.new(0.2, PANE_H + 0.3, 0.3), x = PANE_W / 2 + 0.08, y = 0 },
	}) do
		add(fxPart(folder, f.n, f.s, steel, Enum.Material.CorrodedMetal), side + f.x, PANE_Y + f.y, zFace)
	end
	-- One thin guard rail, low enough to stay clear of a face at the glass
	add(fxPart(folder, "Rail", Vector3.new(PANE_W, 0.07, 0.07), steel, Enum.Material.Metal), side, b + 0.75, zFace - 0.1)
	local glass = fxPart(folder, "Glass", Vector3.new(PANE_W, PANE_H, 0.06), Color3.fromRGB(120, 128, 126), Enum.Material.SmoothPlastic)
	glass.Transparency = 0.9
	glass.CastShadow = false
	add(glass, side, PANE_Y, zFace + 0.1)
	table.insert(fx.panes, { door = door, parts = parts, glass = glass, cracks = {}, side = side })
	hideLocally(fx, door)
end

local function buildDescentFx(cab: Model?)
	destroyDescentFx()
	if not cab then return end
	local prim = cab:FindFirstChild("Primary")
	local doorL, doorR = cab:FindFirstChild("ElevatorDoorLeft"), cab:FindFirstChild("ElevatorDoorRight")
	if not (prim and prim:IsA("BasePart") and doorL and doorL:IsA("BasePart") and doorR and doorR:IsA("BasePart")) then return end

	local folder = Instance.new("Folder")
	folder.Name = "RZ_DescentFx"
	local origin = prim.CFrame
	local outerZ = origin:PointToObjectSpace(doorL.Position).Z + doorL.Size.Z / 2
	local midY = origin:PointToObjectSpace(doorL.Position).Y
	local shaft = origin * CFrame.new(0, midY, outerZ) -- the outer door face; +Z runs into the shaft

	local lampGlow = fxPart(folder, "ShaftLamp", Vector3.new(1.5, 0.22, 0.3), shaftColor, Enum.Material.Neon)
	lampGlow.CastShadow = false
	local light = Instance.new("PointLight")
	light.Range = 22
	light.Color = shaftColor
	light.Brightness = 0
	light.Shadows = true
	light.Parent = lampGlow
	-- A weak copy of the sweep inside the cab: the openings alone leave the wall behind the player black
	local fillHost = fxPart(folder, "SweepFill", Vector3.new(0.2, 0.2, 0.2), Color3.new(), Enum.Material.SmoothPlastic)
	fillHost.Transparency = 1
	local fill = Instance.new("PointLight")
	fill.Range = 16
	fill.Color = shaftColor
	fill.Brightness = 0
	fill.Shadows = false
	fill.Parent = fillHost
	local faceHost = fxPart(folder, "FaceLamp", Vector3.new(0.2, 0.2, 0.2), Color3.new(), Enum.Material.SmoothPlastic)
	faceHost.Transparency = 1
	local face = Instance.new("SpotLight")
	face.Face = Enum.NormalId.Front
	face.Angle = 46
	face.Range = 14
	face.Color = Color3.fromRGB(255, 214, 184)
	face.Brightness = 0
	face.Shadows = true
	face.Parent = faceHost

	local fx: DescentFx = {
		folder = folder, panes = {}, climbers = {}, marks = {}, hidden = {},
		lampGlow = lampGlow, lampLight = light, faceLight = face, fill = fill, origin = origin, conn = nil,
		travel = 0, speed = 0, targetSpeed = 0.5, stopped = false,
		echo = nil, echoPane = nil, arrivedAt = nil, hitAt = nil,
	}

	-- Clear the piece of lobby that sits where the shaft goes (this client only)
	local boxCf = shaft * CFrame.new(0, 0, SHAFT_DEPTH / 2 + 0.3)
	local params = OverlapParams.new()
	params.MaxParts = 200
	params.RespectCanCollide = false
	for _, p in ipairs(workspace:GetPartBoundsInBox(boxCf, Vector3.new(15, SHAFT_H, SHAFT_DEPTH), params)) do
		local m = p:FindFirstAncestorOfClass("Model")
		if not p:IsDescendantOf(cab) and not (m and m:FindFirstChildOfClass("Humanoid")) then
			hideLocally(fx, p)
		end
	end

	buildPane(fx, doorL, 2.7)
	buildPane(fx, doorR, -2.7)

	local concrete = Color3.fromRGB(70, 66, 60)
	local dark = Color3.fromRGB(26, 24, 23)
	local function still(name: string, size: Vector3, pos: Vector3, color: Color3, material: Enum.Material): Part
		local p = fxPart(folder, name, size, color, material)
		p.CFrame = shaft * CFrame.new(pos)
		return p
	end
	still("ShaftBack", Vector3.new(16, SHAFT_H + 4, 0.6), Vector3.new(0, 0, SHAFT_DEPTH + 0.3), concrete, Enum.Material.Concrete)
	still("ShaftSideL", Vector3.new(0.6, SHAFT_H + 4, SHAFT_DEPTH + 1), Vector3.new(7.8, 0, SHAFT_DEPTH / 2 + 0.2), concrete, Enum.Material.Concrete)
	still("ShaftSideR", Vector3.new(0.6, SHAFT_H + 4, SHAFT_DEPTH + 1), Vector3.new(-7.8, 0, SHAFT_DEPTH / 2 + 0.2), concrete, Enum.Material.Concrete)
	still("ShaftCapT", Vector3.new(16, 0.6, SHAFT_DEPTH + 1), Vector3.new(0, SHAFT_H / 2 + 2, SHAFT_DEPTH / 2 + 0.2), dark, Enum.Material.SmoothPlastic)
	still("ShaftCapB", Vector3.new(16, 0.6, SHAFT_DEPTH + 1), Vector3.new(0, -SHAFT_H / 2 - 2, SHAFT_DEPTH / 2 + 0.2), dark, Enum.Material.SmoothPlastic)
	still("GuideRail", Vector3.new(0.5, SHAFT_H + 4, 0.4), Vector3.new(0, 0, SHAFT_DEPTH - 0.4), Color3.fromRGB(58, 52, 46), Enum.Material.CorrodedMetal)
	for _, x in ipairs({ -4.6, -4.2, -3.9, 4.4, 4.75 }) do
		local c = still("Cable", Vector3.new(SHAFT_H + 4, 0.13, 0.13), Vector3.new(x, 0, SHAFT_DEPTH - 0.9), Color3.fromRGB(20, 19, 18), Enum.Material.Metal)
		c.Shape = Enum.PartType.Cylinder
		c.CFrame *= CFrame.Angles(0, 0, math.rad(90))
	end

	local function climb(p: BasePart, pos: Vector3, phase: number)
		table.insert(fx.climbers, { part = p, rel = CFrame.new(pos), phase = phase })
	end
	local rust = Color3.fromRGB(74, 52, 38)
	for i = 0, 3 do
		local ph = i / 4
		climb(fxPart(folder, "Bracket", Vector3.new(15, 0.45, 0.7), rust, Enum.Material.CorrodedMetal), Vector3.new(0, 0, SHAFT_DEPTH - 0.35), ph)
		climb(fxPart(folder, "Clamp", Vector3.new(1.3, 0.3, 0.5), dark, Enum.Material.Metal), Vector3.new(-4.2, 0, SHAFT_DEPTH - 0.95), ph + 0.11)
		climb(fxPart(folder, "Clamp", Vector3.new(0.8, 0.3, 0.5), dark, Enum.Material.Metal), Vector3.new(4.55, 0, SHAFT_DEPTH - 0.95), ph + 0.15)
		climb(fxPart(folder, "Joint", Vector3.new(15.4, 0.08, 0.1), dark, Enum.Material.Concrete), Vector3.new(0, 0, SHAFT_DEPTH), ph + 0.125)
	end
	for i, x in ipairs({ 2.6, -2.8 }) do
		local plate = fxPart(folder, "LevelMark", Vector3.new(2.6, 1.7, 0.08), Color3.fromRGB(84, 76, 58), Enum.Material.CorrodedMetal)
		local sg = Instance.new("SurfaceGui")
		sg.Face = Enum.NormalId.Front
		sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		sg.PixelsPerStud = 50
		sg.LightInfluence = 1
		sg.Parent = plate
		local txt = Instance.new("TextLabel")
		txt.Size = UDim2.fromScale(1, 1)
		txt.BackgroundTransparency = 1
		txt.FontFace = UiTheme.FontFaces.Title
		txt.TextSize = 72
		txt.Text = "B1"
		txt.TextColor3 = Color3.fromRGB(214, 188, 120)
		txt.TextTransparency = 0.12
		txt.Parent = sg
		table.insert(fx.marks, txt)
		climb(plate, Vector3.new(x, 0, SHAFT_DEPTH - 0.06), 0.31 + (i - 1) * 0.5)
	end

	-- The glowing boarding pads have done their job once the doors shut
	for _, d in ipairs(cab:GetChildren()) do
		if d:IsA("BasePart") and string.match(d.Name, "^Slot%d$") then hideLocally(fx, d) end
	end

	fx.conn = RunService.RenderStepped:Connect(function(dt: number)
		for _, pane in ipairs(fx.panes) do
			local cf = pane.door.CFrame
			for _, it in ipairs(pane.parts) do
				it.part.CFrame = cf * it.rel
			end
		end
		fx.speed += (fx.targetSpeed - fx.speed) * math.min(1, dt * (if fx.stopped then 12 else 0.8))
		fx.travel += fx.speed * dt
		for _, c in ipairs(fx.climbers) do
			local p = (fx.travel + c.phase) % 1
			c.part.CFrame = shaft * CFrame.new(0, (p - 0.5) * SHAFT_H, 0) * c.rel
		end
		local reduced = isReduced()
		-- `p` is the lamp's height in the turn; after the impact it hangs just above the opening
		local p = if fx.stopped then 0.66 else fx.travel % 1
		lampGlow.CFrame = shaft * CFrame.new(0.9, (p - 0.5) * SHAFT_H, SHAFT_DEPTH - 0.8)
		local pass = math.sin(p * math.pi)
		light.Brightness = if reduced then 2.2 elseif fx.stopped then 3.4 else 4.6 * pass
		fillHost.CFrame = fx.origin * CFrame.new(0, 1.5 + 10 * p, outerZ - 3.6)
		fill.Brightness = if fx.stopped then 0.25 elseif reduced then 0.6 else 1.3 * pass * pass

		local rig, pane = fx.echo, fx.echoPane
		if rig and pane and fx.arrivedAt then
			local now = os.clock()
			local seen = now - fx.arrivedAt
			local hit = if fx.hitAt then now - fx.hitAt else -1
			-- It climbs into view, puts one hand on the glass, and on impact throws its face against it
			local rise = 1 - math.clamp(seen / 0.9, 0, 1)
			rise = rise * rise
			local slam = if hit < 0 then 0 else math.clamp(hit / (if reduced then 0.4 else 0.09), 0, 1)
			slam = 1 - (1 - slam) * (1 - slam)
			local press = math.clamp((seen - 0.45) / 0.35, 0, 1)
			local tremble = if reduced or hit < 0 then 0 else math.sin(now * 31) * 0.012
			local headFar = Vector3.new(0.25, 0.75 - rise * 3.4, 2.0)
			local headNear = Vector3.new(0.08, 0.5, 0.66)
			local handLFar, handLNear = Vector3.new(1.35, -1.6 - rise * 2, 1.5), Vector3.new(1.12, 0.1, 0.2)
			local handRFar, handRNear = Vector3.new(-1.0, -2.6, 1.7), Vector3.new(-1.18, -0.75, 0.2)
			local paneCf = pane.glass.CFrame * CFrame.new(0, 0, 0.05)
			-- On impact the face turns to whoever is watching on this client
			local cam = workspace.CurrentCamera
			local eye = if cam then paneCf:PointToObjectSpace(cam.CFrame.Position) - headNear else Vector3.new(0, 0, -4)
			local look = math.clamp(math.atan2(-eye.X, -eye.Z), -0.8, 0.8)
			local tilt = math.clamp(math.atan2(eye.Y, Vector2.new(eye.X, eye.Z).Magnitude), -0.6, 0.6)
			LiftSceneController.PoseEcho(rig, paneCf, {
				lean = 0.5,
				roll = 0.06,
				headAt = headFar:Lerp(headNear, slam) + Vector3.new(tremble, 0, 0),
				headPitch = -0.18 * (1 - slam) + 0.6 * tilt * slam,
				headYaw = 0.16 * (1 - slam) + look * slam,
				headRoll = 0.34 - 0.12 * slam + tremble,
				jaw = 0.12 + 0.68 * slam + tremble * 2,
				handL = handLFar:Lerp(handLNear, press),
				handR = handRFar:Lerp(handRNear, slam),
				handRollL = -0.22,
				handRollR = 0.35,
			})
			faceHost.CFrame = CFrame.lookAt((paneCf * CFrame.new(-1.2, 2.6, -4.6)).Position, (paneCf * CFrame.new(0, 0.2, 0.7)).Position)
			-- One beat of light on the face, then only the lamp behind it is left
			local beat = if hit < 0 then 0 elseif reduced then math.clamp(hit / 0.4, 0, 1) else math.clamp(hit / 0.06, 0, 1) * math.clamp((0.95 - hit) / 0.2, 0, 1)
			fx.faceLight.Brightness = 3 * beat
			if hit >= 0 then
				local reach = if reduced then 400 * math.clamp(hit / 0.7, 0, 1) else 46 + (if hit > 0.16 then 60 else 0) + 190 * math.clamp((hit - 0.3) / 0.5, 0, 1)
				for _, c in ipairs(pane.cracks) do
					if c.at < reach then c.frame.Visible = true end
				end
			end
		end
	end)
	folder.Parent = workspace
	descentFx = fx
end

local function setDescentPace(targetSpeed: number, color: Color3)
	local fx = descentFx
	if not fx then return end
	fx.targetSpeed = if isReduced() then targetSpeed * 0.4 else targetSpeed
	fx.lampLight.Color = color
	fx.fill.Color = color
	fx.lampGlow.Color = color
end

local function setDescentMark(label: string)
	local fx = descentFx
	if not fx then return end
	for _, m in ipairs(fx.marks) do
		m.Text = if label == "SUB-LEVEL ZERO" then "0" else label
	end
end

local function stopDescentAtGlass()
	local fx = descentFx
	if not fx then return end
	fx.stopped = true
	fx.targetSpeed = 0
	fx.hitAt = os.clock()
	local pane, cam = fx.echoPane, workspace.CurrentCamera
	if not pane then return end
	-- The clear middle of the first star sits where this viewer sees the face through the glass
	local face = Vector3.new(0.08, 0.5, 0.7)
	local eye = if cam then pane.glass.CFrame:PointToObjectSpace(cam.CFrame.Position) else Vector3.new(0, 0, -4)
	local at = if eye.Z < -0.2 then face:Lerp(eye, face.Z / (face.Z - eye.Z)) else face
	local x, y = math.clamp(at.X, -1, 1), math.clamp(at.Y, -1.4, 1.4)
	-- GUI x runs against the part's X on the cab side of the glass
	pane.cracks = drawCracks(pane.glass, {
		{ at = Vector2.new((PANE_W / 2 - x) * 60, (PANE_H / 2 - y) * 60), hollow = 38 },
		{ at = Vector2.new((PANE_W / 2 + 1.1) * 60, (PANE_H / 2 + 0.2) * 60), hollow = 4 },
	})
end

-- From the moment the radio dies something climbs up outside the opening the player is looking at.
local function showOutside()
	local fx = descentFx
	if not fx or fx.echo then return end
	local cam = workspace.CurrentCamera
	local best: Pane? = nil
	local bestDot = -2
	for _, p in ipairs(fx.panes) do
		local d = if cam then cam.CFrame.LookVector:Dot((p.glass.Position - cam.CFrame.Position).Unit) else 0
		if d > bestDot then
			best, bestDot = p, d
		end
	end
	if not best then return end
	local rig = LiftSceneController.BuildEcho(fx.folder)
	if not rig then return end
	fx.echo, fx.echoPane, fx.arrivedAt = rig, best, os.clock()
end

-- The ride starts behind a black fade. Point the view at the doors before it lifts, once.
local function faceCabDoors(cab: Model?)
	local prim = if cab then cab:FindFirstChild("Primary") else nil
	if not (prim and prim:IsA("BasePart")) then return end
	task.delay(0.15, function()
		local cam = workspace.CurrentCamera
		if not cam then return end
		local rel = prim.CFrame:PointToObjectSpace(cam.CFrame.Position)
		local target = prim.CFrame * Vector3.new(rel.X * 0.35, 6.2, 6.8)
		if cam.CameraType ~= Enum.CameraType.Custom then return end -- a cutscene or spectator view owns the camera
		-- The touch camera drops a CFrame written while it runs; it adopts one when it takes over from Scriptable
		cam.CameraType = Enum.CameraType.Scriptable
		cam.CFrame = CFrame.lookAt(cam.CFrame.Position, target)
		RunService.Heartbeat:Wait()
		if cam.CameraType == Enum.CameraType.Scriptable then cam.CameraType = Enum.CameraType.Custom end
	end)
end

function LiftSceneController.SetReduceFlashing(val: boolean)
	reduceFlashing = val
end

function LiftSceneController.SetCameraShake(val: boolean)
	cameraShakeEnabled = val
end

function LiftSceneController.SetCallbacks(subtitleCb: (string, number) -> (), noiseTeaserCb: (number) -> ())
	onSubtitleCb = subtitleCb
	onNoiseTeaserCb = noiseTeaserCb
end

local function getLobbyCab(): Model?
	local lobby = workspace:FindFirstChild("Lobby")
	local cab = if lobby then lobby:FindFirstChild("RZ_PH_ElevatorCab") else nil
	return if (cab and cab:IsA("Model")) then cab else nil
end

local function getMapCab(): Model?
	local map = workspace:FindFirstChild("Map")
	local arch = if map then map:FindFirstChild("Architecture") else nil
	local arrival = if arch then arch:FindFirstChild("LiftArrival") else nil
	local cab = if arrival then arrival:FindFirstChild("RZ_PH_MapElevatorCab") else nil
	return if (cab and cab:IsA("Model")) then cab else nil
end

local function getLiftFxFolder(cab: Model?): Folder?
	if not cab then return nil end
	local fx = cab:FindFirstChild("RZ_LiftFX")
	return if (fx and fx:IsA("Folder")) then fx else nil
end

-- Ensures a clean Refined RZ SurfaceGui on RZ_LiftFX.FloorIndicator (Front / -Z face)
local function ensureFloorSurface(cab: Model?): (TextLabel?, Frame?)
	local fx = getLiftFxFolder(cab)
	local part = if fx then fx:FindFirstChild("FloorIndicator") else nil
	if not (part and part:IsA("BasePart")) then return nil, nil end

	local existing = part:FindFirstChild("RZ_FloorGui")
	if existing and existing:IsA("SurfaceGui") then
		return existing:FindFirstChild("FloorText", true) :: TextLabel?, existing:FindFirstChild("Bg") :: Frame?
	end

	local sg = Instance.new("SurfaceGui")
	sg.Name = "RZ_FloorGui"
	sg.Face = Enum.NormalId.Front
	sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
	sg.PixelsPerStud = 48
	sg.LightInfluence = 0.08
	sg.AlwaysOnTop = false
	sg.Parent = part

	local bg = Instance.new("Frame")
	bg.Name = "Bg"
	bg.Size = UDim2.fromScale(1, 1)
	bg.ClipsDescendants = true
	bg.Parent = sg
	UiTheme.ApplyPanel(bg, {
		bg = UiTheme.Palette.Panel,
		transparency = 0,
		cornerRadius = 2,
		strokeColor = UiTheme.Palette.Stroke,
		strokeThickness = 2,
		strokeTransparency = 0,
	})

	local deckLbl = Instance.new("TextLabel")
	deckLbl.Name = "DeckEyebrow"
	deckLbl.Size = UDim2.fromScale(0.92, 0.22)
	deckLbl.Position = UDim2.fromScale(0.5, 0.15)
	deckLbl.AnchorPoint = Vector2.new(0.5, 0.5)
	deckLbl.BackgroundTransparency = 1
	deckLbl.FontFace = UiTheme.FontFaces.Mono
	deckLbl.Text = "DECK"
	deckLbl.TextColor3 = UiTheme.Palette.Muted
	deckLbl.TextScaled = true
	deckLbl.ZIndex = 2
	deckLbl.Parent = bg

	local lbl = Instance.new("TextLabel")
	lbl.Name = "FloorText"
	lbl.Size = UDim2.fromScale(0.92, 0.64)
	lbl.Position = UDim2.fromScale(0.5, 0.62)
	lbl.AnchorPoint = Vector2.new(0.5, 0.5)
	lbl.BackgroundTransparency = 1
	lbl.FontFace = UiTheme.FontFaces.Mono
	lbl.Text = "B1"
	lbl.TextColor3 = UiTheme.Palette.Bone
	lbl.TextScaled = true
	lbl.ZIndex = 2
	lbl.Parent = bg

	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MinTextSize = 18
	constraint.MaxTextSize = 96
	constraint.Parent = lbl

	return lbl, bg
end

-- Ensures a Refined RZ SurfaceGui on RZ_LiftFX.WallMonitor (Facility Map -> vibrating 0.0 Hz flatline)
local function ensureWallMonitor(cab: Model?): (Frame?, Frame?, { Frame }, Frame?)
	local fx = getLiftFxFolder(cab)
	local part = if fx then fx:FindFirstChild("WallMonitor") else nil
	if not (part and part:IsA("BasePart")) then return nil, nil, {}, nil end

	local sg = part:FindFirstChild("RZ_MonitorGui") :: SurfaceGui?
	if not sg then
		sg = Instance.new("SurfaceGui")
		sg.Name = "RZ_MonitorGui"
		sg.Face = Enum.NormalId.Front
		sg.SizingMode = Enum.SurfaceGuiSizingMode.PixelsPerStud
		sg.PixelsPerStud = 50
		sg.LightInfluence = 0.05
		sg.Parent = part

		local root = Instance.new("Frame")
		root.Name = "Root"
		root.Size = UDim2.fromScale(1, 1)
		root.ClipsDescendants = true
		root.Parent = sg
		UiTheme.ApplyPanel(root, {
			bg = UiTheme.Palette.Panel,
			transparency = 0,
			cornerRadius = 2,
			strokeColor = UiTheme.Palette.Stroke,
			strokeThickness = 2,
			strokeTransparency = 0,
		})

		-- Page 1: Sector 0 Facility Schematic Map
		local mapPage = Instance.new("Frame")
		mapPage.Name = "MapPage"
		mapPage.Size = UDim2.fromScale(1, 1)
		mapPage.BackgroundTransparency = 1
		mapPage.ZIndex = 2
		mapPage.Parent = root

		local hdr = Instance.new("TextLabel")
		hdr.Size = UDim2.fromScale(0.68, 0.14)
		hdr.Position = UDim2.fromScale(0.04, 0.05)
		hdr.BackgroundTransparency = 1
		hdr.FontFace = UiTheme.FontFaces.HeaderHeavy
		hdr.Text = "SECTOR 0 // SUB-LEVEL SCHEMATIC"
		hdr.TextColor3 = UiTheme.Palette.Bone
		hdr.TextScaled = true
		hdr.TextXAlignment = Enum.TextXAlignment.Left
		hdr.ZIndex = 3
		hdr.Parent = mapPage

		local linkChip = Instance.new("Frame")
		linkChip.Name = "LinkChip"
		linkChip.AnchorPoint = Vector2.new(1, 0)
		linkChip.Position = UDim2.fromScale(0.96, 0.055)
		linkChip.Size = UDim2.fromScale(0.22, 0.11)
		linkChip.BackgroundColor3 = UiTheme.Palette.Bg
		linkChip.BorderSizePixel = 0
		linkChip.ZIndex = 3
		linkChip.Parent = mapPage
		local lcCorner = Instance.new("UICorner")
		lcCorner.CornerRadius = UDim.new(0, 2)
		lcCorner.Parent = linkChip
		local lcStroke = Instance.new("UIStroke")
		lcStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		lcStroke.Color = UiTheme.Palette.Signal
		lcStroke.Thickness = 1.5
		lcStroke.Parent = linkChip
		local lcLbl = Instance.new("TextLabel")
		lcLbl.Size = UDim2.fromScale(0.9, 0.8)
		lcLbl.AnchorPoint = Vector2.new(0.5, 0.5)
		lcLbl.Position = UDim2.fromScale(0.5, 0.5)
		lcLbl.BackgroundTransparency = 1
		lcLbl.FontFace = UiTheme.FontFaces.Mono
		lcLbl.Text = "LINK OK"
		lcLbl.TextColor3 = UiTheme.Palette.Signal
		lcLbl.TextScaled = true
		lcLbl.ZIndex = 4
		lcLbl.Parent = linkChip

		-- Schematic backbone connector lines
		local vSpine = Instance.new("Frame")
		vSpine.Name = "SpineV"
		vSpine.AnchorPoint = Vector2.new(0.5, 0)
		vSpine.Position = UDim2.fromScale(0.50, 0.30)
		vSpine.Size = UDim2.new(0, 2, 0.59, 0)
		vSpine.BackgroundColor3 = UiTheme.Palette.Stroke
		vSpine.BorderSizePixel = 0
		vSpine.ZIndex = 2
		vSpine.Parent = mapPage

		local hSpine = Instance.new("Frame")
		hSpine.Name = "SpineH"
		hSpine.AnchorPoint = Vector2.new(0.5, 0.5)
		hSpine.Position = UDim2.fromScale(0.50, 0.50)
		hSpine.Size = UDim2.new(0.60, 0, 0, 2)
		hSpine.BackgroundColor3 = UiTheme.Palette.Stroke
		hSpine.BorderSizePixel = 0
		hSpine.ZIndex = 2
		hSpine.Parent = mapPage

		-- Geometric schematic nodes (Engine, Central Hub, Sonar, Archive, Core)
		local nodes = {
			{ x = 0.50, y = 0.30, w = 0.20, h = 0.13, lbl = "LIFT" },
			{ x = 0.50, y = 0.50, w = 0.22, h = 0.15, lbl = "HUB" },
			{ x = 0.20, y = 0.50, w = 0.20, h = 0.16, lbl = "DAMP-1" },
			{ x = 0.80, y = 0.50, w = 0.20, h = 0.16, lbl = "DAMP-3" },
			{ x = 0.50, y = 0.71, w = 0.22, h = 0.13, lbl = "DAMP-2" },
			{ x = 0.50, y = 0.89, w = 0.30, h = 0.13, lbl = "CORE 0.0Hz" },
		}
		for _, n in ipairs(nodes) do
			local isCore = (n.lbl == "CORE 0.0Hz")
			local box = Instance.new("TextLabel")
			box.AnchorPoint = Vector2.new(0.5, 0.5)
			box.Position = UDim2.fromScale(n.x, n.y)
			box.Size = UDim2.fromScale(n.w, n.h)
			box.BackgroundColor3 = UiTheme.Palette.PanelHi
			box.BorderSizePixel = 0
			box.FontFace = UiTheme.FontFaces.Mono
			box.Text = n.lbl
			box.TextColor3 = if isCore then UiTheme.Palette.DangerText else UiTheme.Palette.Bone
			box.TextScaled = true
			box.ZIndex = 4
			box.Parent = mapPage
			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(0, 2)
			corner.Parent = box
			local st = Instance.new("UIStroke")
			st.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
			st.Color = if isCore then UiTheme.Palette.Danger else UiTheme.Palette.Stroke
			st.Thickness = 1.5
			st.Parent = box
		end

		-- Page 2: 0.0 Hz Flatline / Vibrating Waveform
		local wavePage = Instance.new("Frame")
		wavePage.Name = "WavePage"
		wavePage.Size = UDim2.fromScale(1, 1)
		wavePage.BackgroundTransparency = 1
		wavePage.Visible = false
		wavePage.ZIndex = 2
		wavePage.Parent = root

		local wHdr = Instance.new("TextLabel")
		wHdr.Size = UDim2.fromScale(0.64, 0.20)
		wHdr.Position = UDim2.fromScale(0.04, 0.06)
		wHdr.BackgroundTransparency = 1
		wHdr.FontFace = UiTheme.FontFaces.Mono
		wHdr.Text = "0.0 Hz // CARRIER LOCK"
		wHdr.TextColor3 = UiTheme.Palette.DangerText
		wHdr.TextScaled = true
		wHdr.TextXAlignment = Enum.TextXAlignment.Left
		wHdr.ZIndex = 3
		wHdr.Parent = wavePage

		local lostChip = Instance.new("Frame")
		lostChip.Name = "LostChip"
		lostChip.AnchorPoint = Vector2.new(1, 0)
		lostChip.Position = UDim2.fromScale(0.96, 0.08)
		lostChip.Size = UDim2.fromScale(0.26, 0.13)
		lostChip.BackgroundColor3 = UiTheme.Palette.Bg
		lostChip.BorderSizePixel = 0
		lostChip.ZIndex = 3
		lostChip.Parent = wavePage
		local lostCorner = Instance.new("UICorner")
		lostCorner.CornerRadius = UDim.new(0, 2)
		lostCorner.Parent = lostChip
		local lostStroke = Instance.new("UIStroke")
		lostStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		lostStroke.Color = UiTheme.Palette.Danger
		lostStroke.Thickness = 1.5
		lostStroke.Parent = lostChip
		local lostLbl = Instance.new("TextLabel")
		lostLbl.Size = UDim2.fromScale(0.9, 0.8)
		lostLbl.AnchorPoint = Vector2.new(0.5, 0.5)
		lostLbl.Position = UDim2.fromScale(0.5, 0.5)
		lostLbl.BackgroundTransparency = 1
		lostLbl.FontFace = UiTheme.FontFaces.Mono
		lostLbl.Text = "SIGNAL LOST"
		lostLbl.TextColor3 = UiTheme.Palette.DangerText
		lostLbl.TextScaled = true
		lostLbl.ZIndex = 4
		lostLbl.Parent = lostChip

		local sub = Instance.new("TextLabel")
		sub.Size = UDim2.fromScale(0.92, 0.12)
		sub.Position = UDim2.fromScale(0.04, 0.83)
		sub.BackgroundTransparency = 1
		sub.FontFace = UiTheme.FontFaces.Mono
		sub.Text = "TRANSMISSION LOST // MAINTAIN SILENCE"
		sub.TextColor3 = UiTheme.Palette.Muted
		sub.TextScaled = true
		sub.TextXAlignment = Enum.TextXAlignment.Left
		sub.ZIndex = 3
		sub.Parent = wavePage

		local waveBox = Instance.new("Frame")
		waveBox.Name = "WaveBox"
		waveBox.Size = UDim2.fromScale(0.92, 0.46)
		waveBox.Position = UDim2.fromScale(0.04, 0.31)
		waveBox.BackgroundColor3 = UiTheme.Palette.Bg
		waveBox.BorderSizePixel = 0
		waveBox.ZIndex = 3
		waveBox.Parent = wavePage
		local wbCorner = Instance.new("UICorner")
		wbCorner.CornerRadius = UDim.new(0, 2)
		wbCorner.Parent = waveBox
		local wbStroke = Instance.new("UIStroke")
		wbStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		wbStroke.Color = UiTheme.Palette.Stroke
		wbStroke.Thickness = 1.5
		wbStroke.Parent = waveBox

		local baseLine = Instance.new("Frame")
		baseLine.Size = UDim2.new(1, 0, 0, 2)
		baseLine.Position = UDim2.fromScale(0, 0.5)
		baseLine.AnchorPoint = Vector2.new(0, 0.5)
		baseLine.BackgroundColor3 = UiTheme.Palette.Signal
		baseLine.BackgroundTransparency = 0.45
		baseLine.BorderSizePixel = 0
		baseLine.ZIndex = 4
		baseLine.Parent = waveBox

		for i = 1, 20 do
			local b = Instance.new("Frame")
			b.Name = "WBar_" .. i
			b.AnchorPoint = Vector2.new(0.5, 0.5)
			b.Position = UDim2.fromScale((i - 0.5) / 20, 0.5)
			b.Size = UDim2.fromScale(0.032, 0.08)
			b.BackgroundColor3 = UiTheme.Palette.Signal
			b.BorderSizePixel = 0
			b.ZIndex = 5
			b.Parent = waveBox
		end
	end

	local root = sg:FindFirstChild("Root") :: Frame?
	local mapPage = if root then root:FindFirstChild("MapPage") :: Frame? else nil
	local wavePage = if root then root:FindFirstChild("WavePage") :: Frame? else nil
	local bars: { Frame } = {}
	local wb = if wavePage then wavePage:FindFirstChild("WaveBox") else nil
	if wb then
		for i = 1, 20 do
			local b = wb:FindFirstChild("WBar_" .. i)
			if b and b:IsA("Frame") then
				table.insert(bars, b)
			end
		end
	end
	return mapPage, wavePage, bars, root
end

local EMERGENCY_BRIGHTNESS = 3.2
local cabPanelColor: { [BasePart]: Color3 } = {}

local function setEmergencyLights(cab: Model?, enabled: boolean, fadeSec: number, blackout: boolean)
	if not cab then return end
	local fx = getLiftFxFolder(cab)
	local foundCustom = false
	if fx then
		for i = 1, 4 do
			local lp = fx:FindFirstChild("EmergencyLight_" .. i)
			if lp then
				local pl = lp:FindFirstChild("Emergency") or lp:FindFirstChildOfClass("PointLight")
				if pl and pl:IsA("PointLight") then
					foundCustom = true
					if enabled and not blackout then
						pl.Enabled = true
						pl.Color = Config.Colors.DangerRed
						TweenService:Create(pl, TweenInfo.new(fadeSec, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
							Brightness = EMERGENCY_BRIGHTNESS,
						}):Play()
					else
						local tw = TweenService:Create(pl, TweenInfo.new(math.max(0.1, fadeSec * 0.4), Enum.EasingStyle.Quad, Enum.EasingDirection.In), {
							Brightness = 0,
						})
						tw:Play()
						tw.Completed:Connect(function()
							if pl.Brightness <= 0.02 then
								pl.Enabled = false
							end
						end)
					end
				end
			end
		end
	end

	-- Fallback cab lighting when RZ_LiftFX is not yet present on this cab
	local fallbackLightPart = cab:FindFirstChild("ElevatorLightPart")
	local fallbackLight = if fallbackLightPart then fallbackLightPart:FindFirstChildOfClass("PointLight") else nil
	-- The ceiling panel and its glow go dark with the main light, or the cab keeps a daylight tint
	if fallbackLightPart and fallbackLightPart:IsA("BasePart") then
		local panel = fallbackLightPart
		if not cabPanelColor[panel] then cabPanelColor[panel] = panel.Color end
		local glow = panel:FindFirstChildOfClass("SurfaceLight")
		if glow then glow.Enabled = not (blackout or enabled) end
		panel.Color = if blackout or enabled then Color3.fromRGB(20, 22, 23) else cabPanelColor[panel]
		panel.Material = if blackout or enabled then Enum.Material.Glass else Enum.Material.Neon
	end
	if fallbackLight then
		if blackout then
			fallbackLight.Enabled = false
			fallbackLight.Brightness = 0
		elseif enabled then
			fallbackLight.Enabled = not foundCustom
			fallbackLight.Color = Config.Colors.DangerRed
			fallbackLight.Brightness = if foundCustom then 0 else 1.45
		else
			fallbackLight.Enabled = true
			fallbackLight.Color = Color3.fromRGB(165, 220, 235)
			fallbackLight.Brightness = 2.0
		end
	end
end

local function setBlackoutVeil(visible: boolean, fadeSec: number)
	local pg = localPlayer:FindFirstChild("PlayerGui")
	local fxGui = if pg then pg:FindFirstChild("OverlayFxGui") else nil
	local veil = if fxGui then fxGui:FindFirstChild("TransitionVeil") :: Frame? else nil
	if not veil then return end
	if visible then
		veil.Visible = true
		veil.BackgroundColor3 = Color3.new(0, 0, 0)
		TweenService:Create(veil, TweenInfo.new(fadeSec, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
			BackgroundTransparency = 0.04,
		}):Play()
	else
		local tw = TweenService:Create(veil, TweenInfo.new(fadeSec, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
			BackgroundTransparency = 1,
		})
		tw:Play()
		tw.Completed:Connect(function()
			if veil.BackgroundTransparency >= 0.96 then
				veil.Visible = false
			end
		end)
	end
end

local function triggerJoltShake()
	if joltShakeConn then
		joltShakeConn:Disconnect()
		joltShakeConn = nil
	end
	-- Default OFF: zero camera shake (rely on audio + lighting + blackout veil for comfort)
	if not cameraShakeEnabled or isReduced() then
		return
	end

	local elapsed = 0
	local dur = 0.45
	joltShakeConn = RunService.RenderStepped:Connect(function(dt: number)
		elapsed += dt
		if elapsed >= dur or not cameraShakeEnabled or isReduced() then
			if joltShakeConn then
				joltShakeConn:Disconnect()
				joltShakeConn = nil
			end
			return
		end
		local cam = workspace.CurrentCamera
		if not cam then return end
		local decay = (1 - elapsed / dur) ^ 2
		local amp = 0.018 * decay
		local rx = (math.random() * 2 - 1) * amp
		local ry = (math.random() * 2 - 1) * amp * 0.7
		local rz = (math.random() * 2 - 1) * amp * 1.2
		cam.CFrame = cam.CFrame * CFrame.Angles(rx, ry, rz)
	end)
end

local monitorBars: { Frame } = {}

-- Ends the animation on a dead flat line, so the monitor left behind in the arrival cab costs nothing.
local function stopMonitorWaveform()
	if monitorAnimConn then
		monitorAnimConn:Disconnect()
		monitorAnimConn = nil
	end
	for _, b in ipairs(monitorBars) do
		b.Size = UDim2.fromScale(0.05, 0.03)
		b.BackgroundColor3 = UiTheme.Palette.Danger
	end
	monitorBars = {}
end

local function startMonitorWaveform(bars: { Frame })
	stopMonitorWaveform()
	monitorBars = bars
	if #bars == 0 then return end
	local t = 0
	monitorAnimConn = RunService.Heartbeat:Connect(function(dt: number)
		t += dt
		local reduced = isReduced()
		for i, b in ipairs(bars) do
			if not b.Parent then continue end
			local jitter = if reduced then 0.06 else (0.08 + math.abs(math.sin(t * 14 + i * 0.8)) * 0.42)
			local spike = if (not reduced and math.sin(t * 4.5 + i * 0.4) > 0.85) then 0.28 else 0
			b.Size = UDim2.fromScale(0.032, math.clamp(0.06 + jitter + spike, 0.06, 0.92))
			b.BackgroundColor3 = if spike > 0 then UiTheme.Palette.Danger else UiTheme.Palette.Signal
		end
	end)
end

-- Flickers the distant yellow corridor ceiling light in HubNorth as the lift opens
local function startCorridorYellowFlicker()
	if flickerConn then
		flickerConn:Disconnect()
		flickerConn = nil
	end
	local map = workspace:FindFirstChild("Map")
	local arch = if map then map:FindFirstChild("Architecture") else nil
	local hubNorth = if arch then arch:FindFirstChild("HubNorth") else nil
	local ceilLight = if hubNorth then hubNorth:FindFirstChild("CeilingLight") else nil
	local pl = if ceilLight then ceilLight:FindFirstChildOfClass("PointLight") else nil
	if not (ceilLight and ceilLight:IsA("BasePart") and pl) then return end

	pl.Color = Color3.fromRGB(235, 190, 92)
	local baseBright = math.max(1.2, pl.Brightness)
	local accum = 0
	local elapsed = 0
	flickerConn = RunService.Heartbeat:Connect(function(dt: number)
		elapsed += dt
		if elapsed > 18 or not pl.Parent then
			if pl.Parent then pl.Brightness = baseBright end
			if flickerConn then
				flickerConn:Disconnect()
				flickerConn = nil
			end
			return
		end
		accum += dt
		if accum < (if isReduced() then 0.9 else 0.14) then return end
		accum = 0
		if isReduced() then
			pl.Brightness = baseBright * 0.78
		else
			pl.Brightness = if math.random() < 0.28 then baseBright * 0.18 else baseBright * (0.8 + math.random() * 0.35)
		end
	end)
end

local function setFloorLabelAllCabs(label: string, isDanger: boolean?)
	local isZero = (label == "SUB-LEVEL ZERO")
	local textCol = if isDanger
		then UiTheme.Palette.DangerText
		elseif isZero then UiTheme.Palette.Signal
		else UiTheme.Palette.Bone
	local strokeCol = if isDanger
		then UiTheme.Palette.Danger
		elseif isZero then UiTheme.Palette.Signal
		else UiTheme.Palette.Stroke
	for _, cab in ipairs({ getLobbyCab(), getMapCab() }) do
		local lbl, bg = ensureFloorSurface(cab)
		if lbl then
			lbl.Text = label
			lbl.TextColor3 = textCol
			if not isReduced() then
				UiTheme.Pop(lbl, 1.06, 0.14)
			end
		end
		if bg then
			local st = bg:FindFirstChildOfClass("UIStroke")
			if st then st.Color = strokeCol end
		end
	end
	setLiftOverlayFloor(label, isDanger)
end

local function setMonitorFlatlineAllCabs(isFlatline: boolean)
	local animBars: { Frame } = {}
	for _, cab in ipairs({ getLobbyCab(), getMapCab() }) do
		local mapPage, wavePage, bars, root = ensureWallMonitor(cab)
		if mapPage then mapPage.Visible = not isFlatline end
		if wavePage then wavePage.Visible = isFlatline end
		if root then
			local st = root:FindFirstChildOfClass("UIStroke")
			if st then
				st.Color = if isFlatline then UiTheme.Palette.Danger else UiTheme.Palette.Stroke
			end
		end
		for _, b in ipairs(bars) do
			table.insert(animBars, b)
		end
	end
	setLiftOverlaySignal(isFlatline)
	if isFlatline then
		startMonitorWaveform(animBars)
	else
		stopMonitorWaveform()
	end
end

local function stopActiveRadio()
	if activeRadioSound then
		pcall(function()
			activeRadioSound:Stop()
			activeRadioSound:Destroy()
		end)
		activeRadioSound = nil
	end
end

function LiftSceneController.Reset()
	seqToken += 1
	stopActiveRadio()
	AudioController.SetKeyLoopActive("LiftWinchLoop", false)
	if joltShakeConn then
		joltShakeConn:Disconnect()
		joltShakeConn = nil
	end
	stopMonitorWaveform()
	if flickerConn then
		flickerConn:Disconnect()
		flickerConn = nil
	end
	destroyDescentFx()
	setBlackoutVeil(false, 0.2)
	setLiftOverlayVisible(false)
	setEmergencyLights(getLobbyCab(), false, 0.2, false)
end

local function handleLiftPayload(payload: any)
	if typeof(payload) ~= "table" or typeof(payload.phase) ~= "string" then return end
	local phase = payload.phase :: string

	if phase == "DoorsClose" then
		seqToken += 1
		stopActiveRadio()
		setLiftOverlayVisible(true)
		setLiftOverlayAccent(false)
		setLiftOverlayPhase("DOORS SEALED", UiTheme.Palette.Bone)
		setFloorLabelAllCabs("B1", false)
		setMonitorFlatlineAllCabs(false)
		setEmergencyLights(getLobbyCab(), true, 1.4, false)
		buildDescentFx(getLobbyCab())
		faceCabDoors(getLobbyCab())
		AudioController.PlayKey("LiftDoorClank", 1.0, 0.95)
		task.delay(0.55, function()
			AudioController.SetKeyLoopActive("LiftWinchLoop", true, 0.85)
		end)
	elseif phase == "FloorUpdate" then
		local fl = tostring(payload.floorLabel or "B1")
		setFloorLabelAllCabs(fl, false)
		setDescentMark(fl)
		if fl == "SUB-LEVEL ZERO" then
			setLiftOverlayAccent(false)
			setLiftOverlayPhase("LAST FLOOR", UiTheme.Palette.Bone)
			setDescentPace(0.3, Color3.fromRGB(255, 96, 58)) -- past B3 the lamps thin out and turn red
		end
		AudioController.PlayOneShot("CountdownBeep", if fl == "SUB-LEVEL ZERO" then 0.78 else 0.96, 0.45)
	elseif phase == "BriefingLine" then
		setLiftOverlayPhase("RADIO: OPERATOR", UiTheme.Palette.Bone)
		local sub = tostring(payload.subtitle or "")
		local dur = tonumber(payload.duration) or 4.2
		if payload.playAudio == true then
			local lobbyFx = getLiftFxFolder(getLobbyCab())
			local speaker = if lobbyFx then lobbyFx:FindFirstChild("Speaker") else nil
			AudioController.DuckAmbience(11.5, 0.42)
			if speaker and speaker:IsA("BasePart") then
				activeRadioSound = AudioController.PlayKeyOnInstance("RadioBriefing", speaker, 10, 65, 1.0)
			else
				activeRadioSound = AudioController.PlayKey("RadioBriefing", 1.0, 1.0)
			end
		end
		if sub ~= "" and onSubtitleCb then
			onSubtitleCb(sub, dur)
		end
	elseif phase == "RadioCut" then
		stopActiveRadio()
		setLiftOverlayAccent(true)
		setLiftOverlayPhase("SIGNAL LOST", UiTheme.Palette.DangerText)
		showOutside()
		local lobbyFx = getLiftFxFolder(getLobbyCab())
		local speaker = if lobbyFx then lobbyFx:FindFirstChild("Speaker") else nil
		if speaker and speaker:IsA("BasePart") then
			AudioController.PlayKeyOnInstance("RadioStaticCut", speaker, 10, 65, 0.95)
		else
			AudioController.PlayKey("RadioStaticCut", 1.0, 0.95)
		end
		setMonitorFlatlineAllCabs(true)
		if typeof(payload.subtitle) == "string" and onSubtitleCb then
			onSubtitleCb(payload.subtitle, tonumber(payload.duration) or 2.8)
		end
	elseif phase == "Jolt" then
		setLiftOverlayVisible(false) -- nothing on screen competes with the window
		AudioController.SetKeyLoopActive("LiftWinchLoop", false)
		AudioController.PlayKey("LiftJolt", 1.0, 1.0)
		stopDescentAtGlass()
		triggerJoltShake()
	elseif phase == "Blackout" then
		setLiftOverlayVisible(false)
		task.delay(0.3, destroyDescentFx) -- the veil is opaque by then
		setEmergencyLights(getLobbyCab(), false, 0.12, true)
		setEmergencyLights(getMapCab(), false, 0.12, true)
		setBlackoutVeil(true, 0.22)
	elseif phase == "OutsideThreat" then
		local pos = if typeof(payload.threatPos) == "Vector3" then payload.threatPos else Vector3.new(0, -294, 15)
		AudioController.PlayKey3D("MetalScrapeOutside", pos, 95, 0.95)
		task.delay(0.95, function()
			AudioController.PlayKey3D("HeavyThudOutside", pos, 95, 1.0)
			triggerJoltShake()
		end)
	elseif phase == "NoiseTeaser" then
		if onNoiseTeaserCb then
			onNoiseTeaserCb(1.6)
		end
	elseif phase == "EmergencyRestore" then
		setBlackoutVeil(false, 0.65)
		setLiftOverlayVisible(true)
		setLiftOverlayAccent(true)
		setLiftOverlayPhase("EMERGENCY POWER", UiTheme.Palette.DangerText)
		setEmergencyLights(getMapCab(), true, 0.9, false)
		setFloorLabelAllCabs("SUB-LEVEL ZERO", true)
		setMonitorFlatlineAllCabs(true)
		-- Ensure thin eerie corridor fog is active for arrival reveal
		local atmo = Lighting:FindFirstChildOfClass("Atmosphere")
		if atmo then
			TweenService:Create(atmo, TweenInfo.new(1.0, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
				Density = 0.44,
			}):Play()
		end
	elseif phase == "DoorsOpen" then
		local tok = seqToken
		setLiftOverlayAccent(false)
		setLiftOverlayPhase("BREACH DOORS UNSEALED", UiTheme.Palette.Signal)
		task.delay(3.2, function()
			if seqToken == tok then
				setLiftOverlayVisible(false)
			end
		end)
		local pos = if typeof(payload.threatPos) == "Vector3" then payload.threatPos else Vector3.new(0, -293, 12)
		AudioController.PlayKey3D("LiftDoorCreak", pos, 85, 0.95)
		task.delay(0.6, function()
			AudioController.PlayKey("LiftArrivalAlert", 1.0, 0.9)
		end)
		startCorridorYellowFlicker()
		if onSubtitleCb then
			onSubtitleCb("[SYSTEM ALERT] Sub-Level Zero breach doors unsealed. Warning: unidentified biosignature detected ahead.", 7.5)
		end
	elseif phase == "Complete" then
		destroyDescentFx()
		stopMonitorWaveform()
		setLiftOverlayVisible(false)
		setBlackoutVeil(false, 0.25)
		AudioController.SetKeyLoopActive("LiftWinchLoop", false)
	end
end

function LiftSceneController.Init()
	if not LiftSequenceRemote then
		LiftSequenceRemote = Remotes:WaitForChild("LiftSequence", 10) :: RemoteEvent?
	end
	if LiftSequenceRemote then
		LiftSequenceRemote.OnClientEvent:Connect(handleLiftPayload)
	end

	local function bindViewportScale(cam: Camera?)
		if not cam then return end
		cam:GetPropertyChangedSignal("ViewportSize"):Connect(updateLiftOverlayScale)
		updateLiftOverlayScale()
	end
	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		bindViewportScale(workspace.CurrentCamera)
	end)
	bindViewportScale(workspace.CurrentCamera)

	Shared:GetAttributeChangedSignal("MatchState"):Connect(function()
		local st = tostring(Shared:GetAttribute("MatchState") or "Lobby")
		if st == "Lobby" or st == "Ending" then
			LiftSceneController.Reset()
		end
	end)
end

return LiftSceneController
