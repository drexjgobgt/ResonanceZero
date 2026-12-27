--!strict
-- StarterPlayerScripts.RZ_Client.NoiseMeterController
-- Menu flat 0.0 Hz waveform with rare blips + Gameplay server-replicated Noise meter + Useful Objective Tuner + [T] Ping (+8 noise)

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local UiTheme = require(Shared:WaitForChild("UiTheme"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local InteractRemote = Remotes:WaitForChild("Interact") :: RemoteEvent

local AudioController = require(script.Parent:WaitForChild("AudioController"))
local ChallengeController = require(script.Parent:WaitForChild("ChallengeController"))

local NoiseMeterController = {}

local P = UiTheme.Palette
local localPlayer = Players.LocalPlayer
local hudBottomLeft: GuiObject? = nil
local hudNoisePanel: GuiObject? = nil
local hudNoiseLabel: TextLabel? = nil
local hudNoiseValue: TextLabel? = nil
local hudTunerBearing: TextLabel? = nil
local hudTunerSlot: GuiObject? = nil
local hudTunerStatus: TextLabel? = nil
local hudTunerIcon: ImageLabel? = nil
local hudTunerActiveBar: Frame? = nil
local hudTunerStroke: UIStroke? = nil
local hudTunerChevron: Frame? = nil
local menuWaveBars: { Frame } = {}
local pingPulseFrame: Frame? = nil
local currentInputMode: UiTheme.InputMode = UiTheme.GetPreferredInput()

local resonatorDistortion = 0
local echoProximity = 0
local echoDistance = 999
local mimicDistance = 999
local reduceFlashing = false
local lastPingTime = -999
local pingHighlightUntil = 0
local noiseTeaserUntil = 0
local hudGlitchUntil = 0
local wasEchoDanger = false
local dangerLevel, dangerSince = 0, 0

-- === Sound-level meter (needle instrument) ===
-- A handheld meter: steel body (HudController), an aged paper dial, a printed arc and one swinging needle.
-- The hatched zone starts at the same noise level that makes the Echo give chase
-- (Config.EchoHighNoiseChaseThreshold).
local GAUGE_W, GAUGE_H = 216, 100
local GAUGE_PIVOT_Y, GAUGE_R, GAUGE_SPAN = 158, 126, math.rad(42)
local INK = P.Ink:Lerp(P.Bg, 0.5)
-- The dial's backlight is a relay: off while the player cannot be heard (dark paper, light print), on from the
-- level the Echo hears (lit paper, dark ink), and brighter as the noise climbs. It never rests in between,
-- because mid-grey paper holds 4.5:1 under neither print.
local PAPER_DARK, PAPER_DARK_TOP = P.Paper:Lerp(P.Bg, 0.88), P.Paper:Lerp(P.Bg, 0.8)
local PAPER_LIT, PAPER_FULL = P.Paper:Lerp(P.Bg, 0.24), P.Paper:Lerp(P.Bg, 0.02)
local PRINT_DARK = P.Bone:Lerp(P.Bg, 0.18)
local gauge = {
	lit = nil :: boolean?,
	quietSince = 0,
	-- Everything printed on the paper, with its colour on dark and on lit paper
	print = {} :: { { obj: any, prop: string, dark: Color3, lit: Color3 } },
	face = nil :: Frame?,
	needle = nil :: Path2D?,
	shadow = nil :: Path2D?, -- the needle's shadow on the paper
	warnSign = nil :: TextLabel?,
	warnMark = nil :: TextLabel?,
}
local needleTarget, needlePos, needleVel, needleTremble = 0, 0, 0, 0
local needleDrawn = -1

local function printed(obj: any, prop: string, lit: Color3, dark: Color3?)
	table.insert(gauge.print, { obj = obj, prop = prop, lit = lit, dark = dark or PRINT_DARK })
end

local function setBacklight(on: boolean)
	if gauge.lit == on then return end
	gauge.lit = on
	for _, p in ipairs(gauge.print) do
		p.obj[p.prop] = if on then p.lit else p.dark
	end
end

local function gaugePoint(frac: number, r: number): UDim2
	local a = -GAUGE_SPAN + 2 * GAUGE_SPAN * frac
	return UDim2.fromScale(0.5 + math.sin(a) * r / GAUGE_W, (GAUGE_PIVOT_Y - math.cos(a) * r) / GAUGE_H)
end

local function gaugePath(host: Frame, name: string, from: number, to: number, r: number, thickness: number, color: Color3): Path2D
	local pts = {}
	local n = math.max(3, math.ceil((to - from) * 24))
	for i = 0, n do
		table.insert(pts, Path2DControlPoint.new(gaugePoint(from + (to - from) * i / n, r)))
	end
	local p = Instance.new("Path2D")
	p.Name = name
	p.Thickness = thickness
	p.Color3 = color
	p.ZIndex = 6
	p.Parent = host
	p:SetControlPoints(pts)
	return p
end

local function buildGauge(np: GuiObject)
	local face = Instance.new("Frame")
	face.Name = "NoiseGauge"
	face.Position = UDim2.fromOffset(10, 10)
	face.Size = UDim2.fromOffset(GAUGE_W, GAUGE_H)
	face.BackgroundColor3 = PAPER_DARK
	face.BorderSizePixel = 0
	face.ZIndex = 5
	face.Parent = np
	gauge.face = face
	local function rounded(obj: GuiObject)
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(0, 5)
		c.Parent = obj
	end
	rounded(face)
	local recess = Instance.new("UIStroke") -- the dial sits below the steel
	recess.Color = P.Bg
	recess.Thickness = 2
	recess.Parent = face
	local stain = Instance.new("ImageLabel")
	stain.Name = "Stain"
	stain.BackgroundTransparency = 1
	stain.Size = UDim2.fromScale(1, 1)
	stain.Image = UiTheme.Textures.GrungePanel
	stain.ImageColor3 = P.Ink
	stain.ImageTransparency = 0.8
	stain.ScaleType = Enum.ScaleType.Crop
	stain.ZIndex = 5
	stain.Parent = face
	rounded(stain)

	local redFrom = Config.EchoHighNoiseChaseThreshold / Config.NoiseMax
	table.clear(gauge.print)
	gauge.lit = nil
	printed(gaugePath(face, "Arc", 0, redFrom - 0.015, GAUGE_R, 2, INK), "Color3", INK)
	printed(gaugePath(face, "RedZone", redFrom, 1, GAUGE_R, 11, P.Stamp), "Color3", P.Stamp, P.Stamp:Lerp(P.Bg, 0.45))
	-- Hatched like a hazard label, so the zone is a pattern as well as a colour
	for i = 0, 4 do
		local f = redFrom + (1 - redFrom) * (i + 0.5) / 5
		local bar = Instance.new("Frame")
		bar.Name = "Hatch_" .. i
		bar.AnchorPoint = Vector2.new(0.5, 0.5)
		bar.Position = gaugePoint(f, GAUGE_R)
		bar.Size = UDim2.fromOffset(3, 13)
		bar.Rotation = math.deg(-GAUGE_SPAN + 2 * GAUGE_SPAN * f) + 35
		printed(bar, "BackgroundColor3", P.Paper, P.Paper:Lerp(P.Bg, 0.62))
		bar.BorderSizePixel = 0
		bar.ZIndex = 7
		bar.Parent = face
	end
	for i = 0, 10 do
		local major = i % 5 == 0
		local tick = Instance.new("Frame")
		tick.Name = "Tick_" .. i
		tick.AnchorPoint = Vector2.new(0.5, 0.5)
		tick.Position = gaugePoint(i / 10, GAUGE_R - (if major then 11 else 10))
		tick.Size = UDim2.fromOffset(if major then 3 else 2, if major then 12 else 7)
		tick.Rotation = math.deg(-GAUGE_SPAN + 2 * GAUGE_SPAN * i / 10)
		printed(tick, "BackgroundColor3", INK)
		tick.BorderSizePixel = 0
		tick.ZIndex = 6
		tick.Parent = face
	end
	local function pointer(name: string, thickness: number, color: Color3, z: number): Path2D
		local p = Instance.new("Path2D")
		p.Name = name
		p.Thickness = thickness
		p.Color3 = color
		p.ZIndex = z
		p.Parent = face
		return p
	end
	gauge.shadow = pointer("NeedleShadow", 3, P.Paper:Lerp(P.Bg, 0.5), 8)
	gauge.needle = pointer("Needle", 3, P.Bg, 9)
	printed(gauge.shadow, "Color3", P.Paper:Lerp(P.Bg, 0.5), P.Bg)
	printed(gauge.needle, "Color3", P.Bg, P.Bone)
	for i, x in ipairs({ 13, GAUGE_W - 13 }) do
		local screw = Instance.new("Frame")
		screw.Name = "Screw_" .. i
		screw.AnchorPoint = Vector2.new(0.5, 0.5)
		screw.Position = UDim2.fromOffset(x, GAUGE_H - 12)
		screw.Size = UDim2.fromOffset(9, 9)
		printed(screw, "BackgroundColor3", P.Muted, P.Muted:Lerp(P.Bg, 0.45))
		screw.BorderSizePixel = 0
		screw.ZIndex = 7
		screw.Parent = face
		local c = Instance.new("UICorner")
		c.CornerRadius = UDim.new(1, 0)
		c.Parent = screw
		local rim = Instance.new("UIStroke")
		printed(rim, "Color", INK, P.Bg)
		rim.Parent = screw
		local slot = Instance.new("Frame")
		slot.AnchorPoint = Vector2.new(0.5, 0.5)
		slot.Position = UDim2.fromScale(0.5, 0.5)
		slot.Size = UDim2.fromOffset(9, 2)
		slot.Rotation = if i == 1 then 35 else 100
		slot.BackgroundColor3 = P.Bg
		slot.BorderSizePixel = 0
		slot.ZIndex = 8
		slot.Parent = screw
	end
	-- Light across the glass
	local glass = Instance.new("Frame")
	glass.Name = "Glass"
	glass.Size = UDim2.fromScale(1, 1)
	glass.BackgroundColor3 = Color3.new(1, 1, 1)
	glass.BorderSizePixel = 0
	glass.ZIndex = 10
	glass.Parent = face
	rounded(glass)
	local shine = Instance.new("UIGradient")
	shine.Rotation = 28
	shine.Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.86),
		NumberSequenceKeypoint.new(0.34, 0.95),
		NumberSequenceKeypoint.new(0.35, 1),
		NumberSequenceKeypoint.new(1, 1),
	})
	shine.Parent = glass

	-- Warning triangle at the needle's foot: faint print, then solid, then red and blinking
	local function glyph(name: string, text: string, size: number, y: number, z: number): TextLabel
		local l = Instance.new("TextLabel")
		l.Name = name
		l.BackgroundTransparency = 1
		l.AnchorPoint = Vector2.new(0.5, 0.5)
		l.Position = UDim2.new(0.5, 0, 0, y)
		l.Size = UDim2.fromOffset(34, 30)
		l.Text = text
		l.ZIndex = z
		l.Parent = face
		UiTheme.ApplyHeader(l, size, INK)
		return l
	end
	gauge.warnSign = glyph("WarnSign", "\u{25B2}", 30, GAUGE_H - 15, 10)
	gauge.warnMark = glyph("WarnMark", "!", 15, GAUGE_H - 11, 11)

	local function label(name: string, x: number, size: UDim2, align: Enum.TextXAlignment): TextLabel
		local l = Instance.new("TextLabel")
		l.Name = name
		l.AnchorPoint = Vector2.new(x, 0)
		l.BackgroundColor3 = P.Stamp
		l.BackgroundTransparency = 1
		l.BorderSizePixel = 0
		l.Position = UDim2.new(x, if x == 0 then 5 else -5, 0, 4)
		l.Size = size
		l.AutomaticSize = Enum.AutomaticSize.X
		l.TextXAlignment = align
		l.ZIndex = 11
		l.Parent = face
		local pad = Instance.new("UIPadding")
		pad.PaddingLeft, pad.PaddingRight = UDim.new(0, 5), UDim.new(0, 5)
		pad.Parent = l
		return l
	end
	hudNoiseLabel = label("State", 0, UDim2.fromOffset(0, 21), Enum.TextXAlignment.Left)
	UiTheme.ApplyHeader(hudNoiseLabel :: TextLabel, 18, INK)
	hudNoiseValue = label("Value", 1, UDim2.fromOffset(0, 21), Enum.TextXAlignment.Right)
	UiTheme.ApplyMono(hudNoiseValue :: TextLabel, 15, INK)
	printed(hudNoiseValue, "TextColor3", INK)
	setBacklight(false)
end

-- HudController draws the whole meter smaller on a phone, so its two readings are set larger to stay legible
local function sizeReadings(isTouch: boolean)
	for lbl, size in pairs({ [hudNoiseLabel or false] = if isTouch then 27 else 18, [hudNoiseValue or false] = if isTouch then 25 else 16 }) do
		if lbl then
			lbl.TextSize = size
			lbl.Size = UDim2.fromOffset(0, size + 3)
		end
	end
end

-- Damped spring: the needle has weight, so a sprint reads as a swing and not a bar resize.
local function stepNeedle(dt: number)
	local needle = gauge.needle
	if not needle then return end
	local reduced = reduceFlashing or GuiService.ReducedMotionEnabled or localPlayer:GetAttribute("ReduceFlashing") == true
	local goal = needleTarget
	if needleTremble > 0 and not reduced then
		goal += (math.noise(os.clock() * 9, 3.7)) * needleTremble
	end
	local h = math.min(dt, 1 / 30)
	local damping = if reduced then 28 else 15 -- 28 is critically damped at this stiffness: no overshoot
	needleVel += ((goal - needlePos) * 196 - needleVel * damping) * h
	needlePos = math.clamp(needlePos + needleVel * h, -0.03, 1.04)
	if math.abs(needlePos - needleDrawn) < 0.002 then return end
	needleDrawn = needlePos
	local foot, tip = gaugePoint(needlePos, 82), gaugePoint(needlePos, GAUGE_R + 3)
	needle:SetControlPoints({ Path2DControlPoint.new(foot), Path2DControlPoint.new(tip) })
	if gauge.shadow then
		local off = UDim2.fromOffset(3, 3)
		gauge.shadow:SetControlPoints({ Path2DControlPoint.new(foot + off), Path2DControlPoint.new(tip + off) })
	end
end

local function triggerNoisePanelGlitch(durationSec: number?)
	if hudNoisePanel then
		UiTheme.PlayGlitch(hudNoisePanel, durationSec or 0.25)
	end
	if hudBottomLeft then
		UiTheme.PlayGlitch(hudBottomLeft, durationSec or 0.25)
	end
end

function NoiseMeterController.FlashNoiseTeaser(durationSec: number?)
	noiseTeaserUntil = os.clock() + (durationSec or 1.6)
	triggerNoisePanelGlitch(0.24)
end

function NoiseMeterController.SetMimicDistance(distStuds: number)
	mimicDistance = distStuds
end

-- The false warning itself is shown once, in the caption bar (ClientBootstrap). The meter only fails.
function NoiseMeterController.TriggerHudGlitch(durationSec: number, _fakeText: string)
	hudGlitchUntil = os.clock() + math.clamp(durationSec, 1.0, 6.0)
	triggerNoisePanelGlitch(0.28)
end

function NoiseMeterController.SetDistortion(distort: number, proximity: number, distStuds: number?)
	resonatorDistortion = math.clamp(distort, 0, 1)
	echoProximity = math.clamp(proximity, 0, 1)
	if distStuds ~= nil then
		echoDistance = distStuds
	end
end

function NoiseMeterController.SetReduceFlashing(val: boolean)
	reduceFlashing = val
end

local function collectBars(container: Instance?): { Frame }
	local out: { Frame } = {}
	if not container then return out end
	for i = 1, 24 do
		local b = container:FindFirstChild("Bar_" .. i)
		if b and b:IsA("Frame") then
			table.insert(out, b)
		end
	end
	return out
end

local function findNearestObjective(fromPos: Vector3): (Vector3?, string, number)
	local map = workspace:FindFirstChild("Map")
	if not map then return nil, "NONE", 999 end
	local act = tonumber(Shared:GetAttribute("CurrentAct")) or 0
	local state = tostring(Shared:GetAttribute("MatchState") or "Lobby")
	if state ~= "Act1" and state ~= "Act2" and state ~= "Act3" then
		return nil, "STANDBY", 999
	end

	local bestPos: Vector3? = nil
	local bestLabel = "OBJECTIVE"
	local bestDist = math.huge

	local function consider(pos: Vector3, label: string)
		local d = (pos - fromPos).Magnitude
		if d < bestDist then
			bestDist = d
			bestPos = pos
			bestLabel = label
		end
	end

	local inter = map:FindFirstChild("Interactive")
	if act == 1 and inter then
		local carryingFuse = tostring(localPlayer:GetAttribute("CarryingFuse") or "") ~= ""
		local damps = inter:FindFirstChild("Dampeners")
		if carryingFuse and damps then
			for _, m in ipairs(damps:GetChildren()) do
				if m:IsA("Model") and m.PrimaryPart and m:GetAttribute("Completed") ~= true and m:GetAttribute("Powered") ~= true then
					consider(m.PrimaryPart.Position, "OFFLINE DAMPENER")
				end
			end
		end
		if bestPos == nil and damps then
			for _, m in ipairs(damps:GetChildren()) do
				if m:IsA("Model") and m.PrimaryPart and m:GetAttribute("Completed") ~= true and m:GetAttribute("Powered") == true then
					consider(m.PrimaryPart.Position, "DAMPENER")
				end
			end
		end
		if bestPos == nil then
			local fuses = inter:FindFirstChild("FuseCells")
			if fuses then
				for _, fm in ipairs(fuses:GetChildren()) do
					if fm:IsA("Model") and fm.PrimaryPart and fm.PrimaryPart.Transparency < 0.5 then
						consider(fm.PrimaryPart.Position, "FUSE CELL")
					end
				end
			end
		end
		if bestPos == nil and damps then
			for _, m in ipairs(damps:GetChildren()) do
				if m:IsA("Model") and m.PrimaryPart and m:GetAttribute("Completed") ~= true then
					consider(m.PrimaryPart.Position, "DAMPENER")
				end
			end
		end
	elseif act == 2 and inter then
		local carryingKey = localPlayer:GetAttribute("CarryingOverrideKey") == true
		local relays = inter:FindFirstChild("Relays")
		if carryingKey and relays then
			local archRelay = relays:FindFirstChild("RZ_PH_Relay_03")
			if archRelay and archRelay:IsA("Model") and archRelay.PrimaryPart and archRelay:GetAttribute("Completed") ~= true then
				consider(archRelay.PrimaryPart.Position, "ARCHIVE CONSOLE B")
			end
		end
		local cachedSummary = ChallengeController.GetCachedPatternSummary()
		if bestPos == nil and not cachedSummary then
			local rt = map:FindFirstChild("RZ_RuntimeInteractive")
			local act2 = if rt then rt:FindFirstChild("Act2Routing") else nil
			if act2 then
				local sideSpecs = {
					{ side = "West", relayName = "RZ_PH_Relay_01" },
					{ side = "East", relayName = "RZ_PH_Relay_02" },
					{ side = "Archive", relayName = "RZ_PH_Relay_03" },
				}
				for _, sp in ipairs(sideSpecs) do
					local relayM = if relays then relays:FindFirstChild(sp.relayName) else nil
					if not relayM or relayM:GetAttribute("Completed") ~= true then
						local pm = act2:FindFirstChild("PatternPanel_" .. sp.side)
						if pm and pm:IsA("Model") and pm.PrimaryPart then
							consider(pm.PrimaryPart.Position, sp.side:upper() .. " PANEL A")
						end
					end
				end
			end
			-- Also point to Override Keycard if visible
			local keys = inter:FindFirstChild("CipherKeys")
			local keyM = if keys then keys:FindFirstChild("RZ_PH_OverrideKey_01") else nil
			if keyM and keyM:IsA("Model") and keyM.PrimaryPart and keyM.PrimaryPart.Transparency < 0.5 then
				consider(keyM.PrimaryPart.Position, "OVERRIDE KEY")
			end
		end
		if bestPos == nil and relays then
			for _, m in ipairs(relays:GetChildren()) do
				if m:IsA("Model") and m.PrimaryPart and m:GetAttribute("Completed") ~= true then
					local side = if m.Name == "RZ_PH_Relay_01" then "WEST"
						elseif m.Name == "RZ_PH_Relay_02" then "EAST"
						else "ARCHIVE"
					consider(m.PrimaryPart.Position, side .. " CONSOLE B")
				end
			end
		end
	elseif act == 3 then
		local zones = map:FindFirstChild("Zones")
		local exitZone = zones and zones:FindFirstChild("EmergencyExitZone")
		if exitZone and exitZone:IsA("BasePart") and exitZone:GetAttribute("Unlocked") == true then
			consider(exitZone.Position, "EXIT AIRLOCK")
		elseif inter then
			local coreSys = inter:FindFirstChild("CoreSystem")
			if coreSys then
				if Shared:GetAttribute("Act3CorePurgeReady") == true then
					local cc = coreSys:FindFirstChild("RZ_PH_CoreConsole")
					if cc and cc:IsA("Model") and cc.PrimaryPart then
						consider(cc.PrimaryPart.Position, "CORE PURGE")
					end
				else
					-- First guide to incomplete Substation Breakers
					for _, m in ipairs(coreSys:GetChildren()) do
						if m:IsA("Model") and string.sub(m.Name, 1, 16) == "RZ_PH_SubBreaker" and m.PrimaryPart and m:GetAttribute("Completed") ~= true then
							consider(m.PrimaryPart.Position, "SUB BREAKER")
						end
					end
					-- Then guide to uninspected Clue Terminals
					if bestPos == nil then
						for _, m in ipairs(coreSys:GetChildren()) do
							if m:IsA("Model") and string.sub(m.Name, 1, 18) == "RZ_PH_ClueTerminal" and m.PrimaryPart and m:GetAttribute("ClueInspected") ~= true then
								consider(m.PrimaryPart.Position, "CLUE TERMINAL")
							end
						end
					end
					-- Then guide to next required Phase Console in sequence
					if bestPos == nil then
						local nextSid = tostring(Shared:GetAttribute("Act3NextPhase") or "")
						if nextSid ~= "" then
							local nm = coreSys:FindFirstChild(nextSid)
							if nm and nm:IsA("Model") and nm.PrimaryPart then
								consider(nm.PrimaryPart.Position, "NEXT PHASE PANEL")
							end
						end
					end
					if bestPos == nil then
						for _, m in ipairs(coreSys:GetChildren()) do
							if m:IsA("Model") and string.sub(m.Name, 1, 16) == "RZ_PH_PhasePanel" and m.PrimaryPart and m:GetAttribute("Completed") ~= true then
								consider(m.PrimaryPart.Position, "PHASE PANEL")
							end
						end
					end
				end
			end
		end
	end

	return bestPos, bestLabel, if bestPos then bestDist else 999
end

local function computeDirectionArrow(camCf: CFrame, targetPos: Vector3): (string, number)
	local toTarget = targetPos - camCf.Position
	local flatTo = Vector3.new(toTarget.X, 0, toTarget.Z)
	local flatLook = Vector3.new(camCf.LookVector.X, 0, camCf.LookVector.Z)
	local flatRight = Vector3.new(camCf.RightVector.X, 0, camCf.RightVector.Z)
	if flatTo.Magnitude < 0.01 or flatLook.Magnitude < 0.01 then
		return "^", 1
	end
	local uTo = flatTo.Unit
	local fwdDot = flatLook.Unit:Dot(uTo)
	local rightDot = flatRight.Unit:Dot(uTo)
	if fwdDot >= 0.72 then
		return "^", fwdDot
	elseif fwdDot <= -0.55 then
		return "v", fwdDot
	elseif rightDot >= 0 then
		return ">", fwdDot
	else
		return "<", fwdDot
	end
end

function NoiseMeterController.TriggerPing()
	if localPlayer:GetAttribute("InMenu") == true or localPlayer:GetAttribute("Hidden") == true then
		return
	end
	local now = os.clock()
	if (now - lastPingTime) < Config.TunerPingCooldown then
		AudioController.PlayUiError()
		return
	end
	lastPingTime = now
	pingHighlightUntil = now + 2.5
	InteractRemote:FireServer("TunerPing")
	AudioController.PlayOneShot("TunerPing", 1.12, 0.75)
	if hudTunerSlot and not (reduceFlashing or GuiService.ReducedMotionEnabled) then
		UiTheme.Pop(hudTunerSlot, 1.06, 0.14)
	end

	if pingPulseFrame and not (reduceFlashing or GuiService.ReducedMotionEnabled) then
		pingPulseFrame.Visible = true
		pingPulseFrame.Size = UDim2.fromScale(0.08, 0.08)
		local stroke = pingPulseFrame:FindFirstChild("RingStroke") :: UIStroke?
		if stroke then
			stroke.Color = P.Signal
			stroke.Transparency = 0.2
		end
		TweenService:Create(pingPulseFrame, TweenInfo.new(0.55, Enum.EasingStyle.Quint, Enum.EasingDirection.Out), {
			Size = UDim2.fromScale(0.62, 0.62),
		}):Play()
		if stroke then
			local tw = TweenService:Create(stroke, TweenInfo.new(0.55, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
				Transparency = 1,
			})
			tw:Play()
			tw.Completed:Connect(function()
				task.wait() -- a scare hides this card while a frame is drawn, and tweens complete in that window
				if pingPulseFrame and stroke.Transparency >= 0.98 then
					pingPulseFrame.Visible = false
				end
			end)
		end
	end
end

function NoiseMeterController.Init()
	local playerGui = localPlayer:WaitForChild("PlayerGui")
	local hudGui = playerGui:WaitForChild("GameplayHudGui", 10)
	local menuGui = playerGui:WaitForChild("MainMenuGui", 10)
	local fxGui = playerGui:WaitForChild("OverlayFxGui", 10)

	if fxGui then
		pingPulseFrame = fxGui:FindFirstChild("TunerPingPulse") :: Frame?
	end

	if hudGui then
		local bl = hudGui:FindFirstChild("BottomLeftHud")
		if bl and bl:IsA("GuiObject") then
			hudBottomLeft = bl
		end
		local np = if bl then bl:FindFirstChild("NoisePanel") else nil
		if np and np:IsA("GuiObject") then
			hudNoisePanel = np
			for _, legacyName in ipairs({ "NoiseLabel", "NoiseIcon", "NoiseBarBg", "GrungeBg", "RZ_ThemeScratches", "RZ_ThemeScanlines", "NoiseMeter", "NoiseGauge" }) do
				local old = np:FindFirstChild(legacyName)
				if old then old:Destroy() end
			end
			buildGauge(np)
			RunService.RenderStepped:Connect(function(dt: number)
				if (hudGui :: ScreenGui).Enabled and np.Visible then
					stepNeedle(dt)
				end
			end)

			-- Keep TunerBearing & NoiseWaveform refs whether inside NoisePanel or BottomLeftHud
			local bearing = np:FindFirstChild("TunerBearing") or (if bl then bl:FindFirstChild("TunerBearing") else nil)
			if bearing and bearing:IsA("TextLabel") then
				hudTunerBearing = bearing
				-- Long deception warnings land here; shrink cleanly before truncating
				local cap = bearing:FindFirstChildOfClass("UITextSizeConstraint")
				if not cap then
					cap = Instance.new("UITextSizeConstraint")
					cap.Parent = bearing
				end
				cap.MaxTextSize = 15
				cap.MinTextSize = 10
				-- The tuner line is engraved on the meter's own lower band, so no floor can wash it out
				bearing.Parent = np
				bearing.AnchorPoint = Vector2.new(0, 0)
				bearing.Position = UDim2.fromOffset(10, 114)
				bearing.Size = UDim2.new(1, -20, 0, 26)
				UiTheme.ApplyMono(bearing, 15, P.Bone)
				bearing.TextXAlignment = Enum.TextXAlignment.Left
				bearing.ZIndex = 6
				bearing.TextScaled = true
				bearing.TextTruncate = Enum.TextTruncate.AtEnd
				bearing.TextStrokeColor3 = Color3.new(0, 0, 0)
				bearing.TextStrokeTransparency = 0.35
				local pad = bearing:FindFirstChildOfClass("UIPadding") or Instance.new("UIPadding")
				pad.PaddingLeft = UDim.new(0, 24)
				pad.Parent = bearing
				-- Bearing pointer: same four directions as before, drawn instead of typed
				local chev = Instance.new("Frame")
				chev.Name = "Chevron"
				chev.AnchorPoint = Vector2.new(0.5, 0.5)
				chev.Position = UDim2.new(0, -14, 0.5, 0)
				chev.Size = UDim2.fromOffset(12, 12)
				chev.BackgroundTransparency = 1
				chev.Visible = false
				chev.ZIndex = 6
				chev.Parent = bearing
				for i, side in ipairs({ -1, 1 }) do
					local leg = Instance.new("Frame")
					leg.Name = "Leg_" .. i
					leg.AnchorPoint = Vector2.new(0.5, 0.5)
					leg.Position = UDim2.fromScale(0.5 + side * 0.27, 0.5)
					leg.Size = UDim2.fromOffset(2, 11)
					leg.Rotation = side * -40
					leg.BorderSizePixel = 0
					leg.BackgroundColor3 = P.Signal
					leg.ZIndex = 6
					leg.Parent = chev
				end
				hudTunerChevron = chev
			end
			local wave = np:FindFirstChild("NoiseWaveform") or (if bl then bl:FindFirstChild("NoiseWaveform") else nil)
			if wave and wave:IsA("GuiObject") then
				wave.Visible = false -- the needle carries this reading now
			end
		end

		local hb = hudGui:FindFirstChild("Hotbar") or (if bl then bl:FindFirstChild("Hotbar") else nil)
		local tuner = if hb then hb:FindFirstChild("Slot_Tuner") else nil
		if tuner and tuner:IsA("GuiObject") then
			hudTunerSlot = tuner
			hudTunerStatus = tuner:FindFirstChild("Status") :: TextLabel?
			hudTunerIcon = tuner:FindFirstChild("Icon") :: ImageLabel?
			hudTunerActiveBar = tuner:FindFirstChild("ActiveBar") :: Frame?
			if hudTunerActiveBar then
				hudTunerActiveBar.Visible = false
			end
			local st = tuner:FindFirstChild("RZ_ThemeStroke") or tuner:FindFirstChildOfClass("UIStroke")
			if st and st:IsA("UIStroke") then
				hudTunerStroke = st
			end
		end
	end

	UiTheme.OnPreferredInputChanged(function(mode: UiTheme.InputMode)
		currentInputMode = mode
		sizeReadings(mode == "Touch")
	end, true)

	if menuGui then
		local tb = menuGui:FindFirstChild("TitleBlock")
		local sr = if tb then tb:FindFirstChild("FreqSubRow") else nil
		menuWaveBars = collectBars(if sr then sr:FindFirstChild("TitleWaveform") else nil)
	end

	-- Bind [T] Tuner Ping (custom flat terminal touch button in GameplayHudGui replaces default CAS button)
	ContextActionService:BindAction("RZ_TunerPing", function(_, inputState)
		if localPlayer:GetAttribute("InMenu") == true then
			return Enum.ContextActionResult.Pass
		end
		if inputState == Enum.UserInputState.Begin then
			NoiseMeterController.TriggerPing()
			return Enum.ContextActionResult.Sink
		end
		return Enum.ContextActionResult.Pass
	end, false, Enum.KeyCode.T, Enum.KeyCode.ButtonX)

	task.spawn(function()
		local phase = 0
		local nextBlipAt = os.clock() + 2.4
		local blipIndex = -10
		local barTween = TweenInfo.new(0.11, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)

		while true do
			task.wait(0.12)
			phase += 0.55
			local now = os.clock()
			local reduced = reduceFlashing or GuiService.ReducedMotionEnabled or localPlayer:GetAttribute("ReduceFlashing") == true
			local driftFlicker = (not reduced) and (math.floor(now * 6) % 2 == 0)

			-- Menu waveform: flat 0.0 Hz signal line with rare small blips
			if menuGui and menuGui.Enabled and #menuWaveBars > 0 then
				if not reduced then
					if now >= nextBlipAt then
						blipIndex = 1
						nextBlipAt = now + 2.8 + math.random() * 1.8
					elseif blipIndex > 0 then
						blipIndex += 2
						if blipIndex > #menuWaveBars + 3 then
							blipIndex = -10
						end
					end
				else
					blipIndex = -10
				end

				for idx, bar in ipairs(menuWaveBars) do
					local h = 0.07
					if blipIndex > 0 then
						local d = math.abs(idx - blipIndex)
						if d == 0 then
							h = 0.56
						elseif d == 1 then
							h = 0.28
						elseif d == 2 then
							h = 0.14
						end
					end
					TweenService:Create(bar, barTween, { Size = UDim2.new(bar.Size.X.Scale, 0, h, 0) }):Play()
				end
			end

			-- Gameplay Noise Meter & Useful Objective Tuner
			if hudGui and hudGui.Enabled then
				local noise = tonumber(localPlayer:GetAttribute("Noise")) or 0
				local norm = math.clamp(noise / Config.NoiseMax, 0, 1)
				local echoDanger = echoDistance <= Config.EchoDangerRadius

				-- Analog layer: play ONE short glitch on the noise panel when Echo enters danger radius
				if echoDanger and not wasEchoDanger then
					wasEchoDanger = true
					triggerNoisePanelGlitch(0.25)
				elseif not echoDanger and wasEchoDanger then
					wasEchoDanger = false
				end

				local cam = workspace.CurrentCamera
				local char = localPlayer.Character
				local hrp = char and char:FindFirstChild("HumanoidRootPart")
				local originPos = if (hrp and hrp:IsA("BasePart")) then hrp.Position elseif cam then cam.CFrame.Position else Vector3.zero

				local objPos, objLabel, objDist = findNearestObjective(originPos)
				local arrow = "^"
				local objHz = 0.0
				if objPos and cam then
					local fwdDot: number
					arrow, fwdDot = computeDirectionArrow(cam.CFrame, objPos)
					local distFactor = math.clamp(1 - (objDist / 190), 0.05, 1.0)
					local aimFactor = math.clamp((fwdDot + 1) * 0.5, 0.12, 1.0)
					objHz = math.floor((0.2 + distFactor * 5.6 + aimFactor * 4.1) * 10 + 0.5) / 10
				end

				local teaserActive = now <= noiseTeaserUntil
				local hudGlitchActive = now <= hudGlitchUntil
				local mimicAnomaly = mimicDistance <= (Config.MimicTunerDistortRadius or 32)
				local dangerSpike = echoDanger or resonatorDistortion > 0.25 or teaserActive or hudGlitchActive
				local pingActive = now <= pingHighlightUntil
				local displayNorm = if teaserActive or hudGlitchActive then math.max(norm, 0.85) else norm
				local highNoise = noise >= Config.EchoHighNoiseChaseThreshold or dangerSpike
				-- "HIGH" describes the player's own noise; Echo nearby alone only turns the bar Danger crimson
				local loudNow = noise >= Config.EchoHighNoiseChaseThreshold or teaserActive or hudGlitchActive
				local noisePct = math.floor(displayNorm * 100 + 0.5)

				-- Real danger for the heartbeat trace in HudController: 2 = Echo is close or loud enough to be
				-- hunted, 1 = getting there. Fake spikes do not count. It rises at once and falls after 1.5 s,
				-- so a value on the edge cannot make the colour flicker.
				local danger = if echoDanger or noise >= Config.EchoHighNoiseChaseThreshold
					then 2
					elseif echoDistance <= Config.EchoDangerRadius * 1.75 or noise >= Config.EchoHighNoiseChaseThreshold * 0.6 then 1
					else 0
				if danger >= dangerLevel then
					dangerSince = now
				end
				if danger > dangerLevel or (danger < dangerLevel and now - dangerSince > 1.5) then
					dangerLevel, dangerSince = danger, now
					localPlayer:SetAttribute("RZ_DangerLevel", danger)
				end

				local valueStr = string.format(if mimicAnomaly and not loudNow then "%d%%?" else "%d%%", noisePct)

				-- Backlight: on at once when the Echo could hear, off after 1.5 s of quiet, so footsteps around the
				-- edge do not make it flicker
				local alarm = dangerLevel == 2 or highNoise
				if alarm or noise >= Config.EchoHearThreshold then
					gauge.quietSince = now
					setBacklight(true)
				elseif now - gauge.quietSince > 1.5 then
					setBacklight(false)
				end
				needleTarget = displayNorm
				needleTremble = if dangerSpike then 0.10 elseif mimicAnomaly then 0.06 else 0

				if gauge.face then
					local hear, chase = Config.EchoHearThreshold, Config.EchoHighNoiseChaseThreshold
					local goal = if gauge.lit
						then PAPER_LIT:Lerp(PAPER_FULL, if alarm then 1 else math.clamp((noise - hear) / (chase - hear), 0, 1))
						else PAPER_DARK:Lerp(PAPER_DARK_TOP, math.clamp(noise / hear, 0, 1))
					gauge.face.BackgroundColor3 = goal
				end
				-- Danger without colour: the triangle goes from faint print to solid ink to a blinking red sign
				-- with a white mark. With Reduce Flashing it stays on. 2.5 changes a second is under the 3 Hz limit.
				-- Solid ink is for the player's own noise only, so a quiet meter looks the same everywhere.
				local ink = if gauge.lit then INK else PRINT_DARK
				local warned = gauge.lit and dangerLevel >= 1 and noise >= Config.EchoHighNoiseChaseThreshold * 0.6
				local blinkOff = alarm and not reduced and math.floor(now * 2.5) % 2 == 1
				if gauge.warnSign and gauge.warnMark then
					gauge.warnSign.TextColor3 = if alarm then P.Stamp else ink
					gauge.warnSign.TextTransparency = if blinkOff then 0.6 elseif alarm or warned then 0 else 0.78
					gauge.warnMark.TextColor3 = if blinkOff then INK elseif alarm then Color3.new(1, 1, 1) elseif gauge.lit then P.Paper else PAPER_DARK
				end
				if hudNoiseValue then
					hudNoiseValue.Text = valueStr
					hudNoiseValue.TextTransparency = if mimicAnomaly and not highNoise and driftFlicker then 0.35 else 0
				end

				if hudTunerIcon then
					hudTunerIcon.ImageColor3 = if dangerSpike then P.Bone elseif pingActive or mimicAnomaly then P.Signal else P.Bone
					hudTunerIcon.ImageTransparency = if mimicAnomaly and not dangerSpike and driftFlicker then 0.35 else 0
				end
				if hudTunerActiveBar then
					-- Selected/active state uses full 1 px hairline stroke, never a bottom/left bar
					hudTunerActiveBar.Visible = false
				end
				if hudTunerStroke then
					-- The dark gap round the key lights up while the tuner has news
					local news = dangerSpike or pingActive
					hudTunerStroke.Color = if dangerSpike then P.DangerText elseif pingActive then P.Signal else Color3.new(0, 0, 0)
					hudTunerStroke.Thickness = 2
					hudTunerStroke.Transparency = if news then 0 else 0.25
					-- Red print does not read on steel: the key itself turns red and keeps its bone print
					local cap = if hudTunerSlot then hudTunerSlot:FindFirstChild("RZ_KeyCap") else nil
					if cap and cap:IsA("Frame") then
						cap.BackgroundColor3 = if dangerSpike then P.Danger:Lerp(P.Bg, 0.5) else P.Stroke:Lerp(P.Muted, 0.22)
					end
				end

				if hudNoiseLabel then
					local text, isAlarm = "", true
					if hudGlitchActive then
						text = "SIGNAL ERROR"
					elseif teaserActive then
						text = "ACOUSTIC SPIKE"
					elseif resonatorDistortion > 0.25 then
						text = "INTERFERENCE"
					elseif echoDanger then
						text = string.format("ECHO %dm", math.floor(echoDistance))
					elseif noise >= Config.EchoHighNoiseChaseThreshold then
						text = "TOO LOUD"
					else
						isAlarm = false
						text = if mimicAnomaly then "DRIFT?" elseif noise >= Config.EchoHearThreshold then "AUDIBLE" else "QUIET"
					end
					-- A warning is a solid plate with light text; a normal reading is plain ink on the dial
					hudNoiseLabel.Text = text
					hudNoiseLabel.BackgroundTransparency = if isAlarm then 0 else 1
					hudNoiseLabel.TextColor3 = if isAlarm then P.Bone else ink
					hudNoiseLabel.TextTransparency = if mimicAnomaly and not isAlarm and driftFlicker then 0.35 else 0
				end

				if hudTunerBearing then
					local cachedSummary = ChallengeController.GetCachedPatternSummary()
					local pingHint = if currentInputMode == "Touch"
						then ""
						elseif currentInputMode == "Gamepad" then "  [X]"
						else string.format("  [%s]", UiTheme.GetKeyLabel(Enum.KeyCode.T))

					hudTunerBearing.TextTransparency = 0
					local showChevron = objPos ~= nil and not (hudGlitchActive or echoDanger or mimicAnomaly or cachedSummary)
					if hudTunerChevron then
						hudTunerChevron.Visible = showChevron
						hudTunerChevron.Rotation = if arrow == ">" then 90 elseif arrow == "v" then 180 elseif arrow == "<" then 270 else 0
					end
					if hudGlitchActive then
						hudTunerBearing.Text = "--.- Hz"
						hudTunerBearing.TextColor3 = P.DangerText
					elseif echoDanger then
						local spikeHz = 12.0 + math.clamp((Config.EchoDangerRadius - echoDistance) / Config.EchoDangerRadius, 0, 1) * 12.0
						hudTunerBearing.Text = string.format("ECHO <40m  %.1f Hz", spikeHz)
						hudTunerBearing.TextColor3 = P.DangerText
					elseif mimicAnomaly then
						local wrongHz = -((math.floor(phase * 3) % 9) * 0.3 + 0.1)
						hudTunerBearing.Text = string.format("DRIFT  %.1f Hz?", wrongHz)
						hudTunerBearing.TextColor3 = P.Signal
						hudTunerBearing.TextTransparency = if driftFlicker then 0.35 else 0
					elseif cachedSummary then
						hudTunerBearing.Text = "CODE: " .. cachedSummary
						hudTunerBearing.TextColor3 = P.Signal
					elseif objPos then
						if pingActive then
							hudTunerBearing.Text = string.format("%s %dm  %.1f Hz", objLabel, math.floor(objDist + 0.5), objHz)
							hudTunerBearing.TextColor3 = P.Bone
						else
							-- A long station name takes the room of the key hint; the TUNER key beside the meter shows it as well
							local long = #objLabel > 10
							hudTunerBearing.Text = string.format(if long and currentInputMode == "Touch" then "%s %.1f%s" else "%s  %.1f Hz%s", objLabel, objHz, if long then "" else pingHint)
							hudTunerBearing.TextColor3 = P.Signal
						end
					else
						hudTunerBearing.Text = "0.0 Hz STANDBY" .. pingHint
						hudTunerBearing.TextColor3 = P.Bone
					end
				end

				if hudTunerStatus then
					hudTunerStatus.TextTransparency = 0
					-- The frequency is read on the meter's own line; the key only says what it is, or what is wrong
					if hudGlitchActive then
						hudTunerStatus.Text = "ERR"
						hudTunerStatus.TextColor3 = P.Bone
					elseif resonatorDistortion > 0.25 then
						hudTunerStatus.Text = "ERR"
						hudTunerStatus.TextColor3 = P.Bone
					elseif echoDanger then
						hudTunerStatus.Text = "ECHO"
						hudTunerStatus.TextColor3 = P.Bone
					elseif mimicAnomaly then
						hudTunerStatus.Text = "DRIFT"
						hudTunerStatus.TextColor3 = P.Signal
						hudTunerStatus.TextTransparency = if driftFlicker then 0.35 else 0
					else
						hudTunerStatus.Text = "TUNER"
						hudTunerStatus.TextColor3 = if pingActive then P.Signal else P.Bone
					end
				end

			else
				wasEchoDanger = false
			end
		end
	end)
end

return NoiseMeterController
