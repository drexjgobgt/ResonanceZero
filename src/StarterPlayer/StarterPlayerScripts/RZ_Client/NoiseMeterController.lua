--!strict
-- StarterPlayerScripts.RZ_Client.NoiseMeterController
-- Menu flat 0.0 Hz waveform with rare blips + Gameplay server-replicated Noise meter + Useful Objective Tuner + [T] Ping (+8 noise)

local ContextActionService = game:GetService("ContextActionService")
local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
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
local hudNoiseBar: Frame? = nil
local setNoiseMeterFn: ((number, string?, Color3?) -> ())? = nil
local hudTunerSlot: GuiObject? = nil
local hudTunerStatus: TextLabel? = nil
local hudTunerIcon: ImageLabel? = nil
local hudTunerActiveBar: Frame? = nil
local hudTunerStroke: UIStroke? = nil
local hudNoiseIcon: ImageLabel? = nil
local hudWaveBars: { Frame } = {}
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
local hudGlitchMessage = ""
local wasEchoDanger = false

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

function NoiseMeterController.TriggerHudGlitch(durationSec: number, fakeText: string)
	hudGlitchUntil = os.clock() + math.clamp(durationSec, 1.0, 6.0)
	hudGlitchMessage = fakeText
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
			-- Build flat v3 facility-terminal MakeMeter inside NoisePanel
			for _, legacyName in ipairs({ "NoiseLabel", "NoiseIcon", "NoiseBarBg", "GrungeBg", "RZ_ThemeScratches", "RZ_ThemeScanlines", "NoiseMeter" }) do
				local old = np:FindFirstChild(legacyName)
				if old then old:Destroy() end
			end
			local meterFrame, setter = UiTheme.MakeMeter(np, "NoiseMeter", "NOISE", P.Signal)
			meterFrame.Position = UDim2.fromOffset(0, 0)
			meterFrame.Size = UDim2.new(1, 0, 0, 36)
			meterFrame.ZIndex = 4
			setNoiseMeterFn = setter
			hudNoiseLabel = meterFrame:FindFirstChild("Label") :: TextLabel?
			hudNoiseValue = meterFrame:FindFirstChild("Value") :: TextLabel?
			local track = meterFrame:FindFirstChild("Track")
			hudNoiseBar = if track then track:FindFirstChild("Fill") :: Frame? else nil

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
				cap.MaxTextSize = 12
				cap.MinTextSize = 10
				bearing.TextScaled = true
				bearing.TextTruncate = Enum.TextTruncate.AtEnd
			end
			local wave = np:FindFirstChild("NoiseWaveform") or (if bl then bl:FindFirstChild("NoiseWaveform") else nil)
			hudWaveBars = collectBars(wave)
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
			local reduced = reduceFlashing or GuiService.ReducedMotionEnabled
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
				local jitter = math.max(resonatorDistortion, if echoDanger then 0.85 else echoProximity * 0.65)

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

				-- Palette.Danger for fills/bars/strokes; Palette.DangerText for red text; Signal (with subtle flicker) for mimic drift
				local barColor = if highNoise then P.Danger else P.Signal
				local valueTextColor = if highNoise then P.DangerText else P.Signal

				local valueStr: string
				if currentInputMode == "Touch" then
					valueStr = string.format("%d%%", noisePct)
				elseif loudNow then
					valueStr = string.format("HIGH %d%%", noisePct)
				elseif mimicAnomaly then
					valueStr = string.format("%d%%?", noisePct)
				else
					valueStr = string.format("%d%%", noisePct)
				end

				if setNoiseMeterFn then
					setNoiseMeterFn(displayNorm, valueStr, barColor)
					if hudNoiseValue then
						hudNoiseValue.TextColor3 = valueTextColor
						hudNoiseValue.TextTransparency = if mimicAnomaly and not highNoise and driftFlicker then 0.35 else 0
					end
				elseif hudNoiseBar then
					TweenService:Create(hudNoiseBar, barTween, {
						Size = UDim2.fromScale(displayNorm, 1),
						BackgroundColor3 = barColor,
					}):Play()
				end

				if hudNoiseIcon then
					hudNoiseIcon.ImageColor3 = barColor
				end
				if hudTunerIcon then
					hudTunerIcon.ImageColor3 = if dangerSpike then P.Danger elseif pingActive or mimicAnomaly then P.Signal else P.Bone
					hudTunerIcon.ImageTransparency = if mimicAnomaly and not dangerSpike and driftFlicker then 0.35 else 0
				end
				if hudTunerActiveBar then
					-- Selected/active state uses full 1 px hairline stroke, never a bottom/left bar
					hudTunerActiveBar.Visible = false
				end
				if hudTunerStroke then
					hudTunerStroke.Color = if dangerSpike then P.Danger elseif pingActive then P.Signal else P.Stroke
					hudTunerStroke.Thickness = 1
				end

				if hudNoiseLabel then
					hudNoiseLabel.TextTransparency = 0
					if hudGlitchActive then
						hudNoiseLabel.Text = "SIGNAL ERROR"
						hudNoiseLabel.TextColor3 = P.DangerText
					elseif teaserActive then
						hudNoiseLabel.Text = "ACOUSTIC SPIKE"
						hudNoiseLabel.TextColor3 = P.DangerText
					elseif resonatorDistortion > 0.25 then
						hudNoiseLabel.Text = "INTERFERENCE"
						hudNoiseLabel.TextColor3 = P.DangerText
					elseif echoDanger then
						hudNoiseLabel.Text = string.format("NOISE  //  ECHO %dm", math.floor(echoDistance))
						hudNoiseLabel.TextColor3 = P.DangerText
					elseif mimicAnomaly then
						hudNoiseLabel.Text = "NOISE  //  DRIFT"
						hudNoiseLabel.TextColor3 = P.Signal
						hudNoiseLabel.TextTransparency = if driftFlicker then 0.35 else 0
					else
						hudNoiseLabel.Text = "NOISE"
						hudNoiseLabel.TextColor3 = P.Bone
					end
				end

				if hudTunerBearing then
					local cachedSummary = ChallengeController.GetCachedPatternSummary()
					local pingHint = if currentInputMode == "Touch"
						then ""
						elseif currentInputMode == "Gamepad" then "  [X]"
						else string.format("  [%s]", UiTheme.GetKeyLabel(Enum.KeyCode.T))

					hudTunerBearing.TextTransparency = 0
					if hudGlitchActive then
						hudTunerBearing.Text = if hudGlitchMessage ~= "" then hudGlitchMessage else "OBJECTIVE: DO NOT TURN AROUND"
						hudTunerBearing.TextColor3 = P.DangerText
					elseif echoDanger then
						local spikeHz = 12.0 + math.clamp((Config.EchoDangerRadius - echoDistance) / Config.EchoDangerRadius, 0, 1) * 12.0
						hudTunerBearing.Text = string.format("ECHO <40m  %.1f Hz", spikeHz)
						hudTunerBearing.TextColor3 = P.DangerText
					elseif mimicAnomaly then
						local wrongHz = -((math.floor(phase * 3) % 9) * 0.3 + 0.1)
						hudTunerBearing.Text = string.format("PHASE DRIFT  %.1f Hz?", wrongHz)
						hudTunerBearing.TextColor3 = P.Signal
						hudTunerBearing.TextTransparency = if driftFlicker then 0.35 else 0
					elseif cachedSummary then
						hudTunerBearing.Text = "CODE: " .. cachedSummary
						hudTunerBearing.TextColor3 = P.Signal
					elseif objPos then
						if pingActive then
							hudTunerBearing.Text = string.format("%s %s %dm  %.1f Hz", arrow, objLabel, math.floor(objDist + 0.5), objHz)
							hudTunerBearing.TextColor3 = P.Bone
						else
							hudTunerBearing.Text = string.format("%s %s  %.1f Hz%s", arrow, objLabel, objHz, pingHint)
							hudTunerBearing.TextColor3 = P.Signal
						end
					else
						hudTunerBearing.Text = "0.0 Hz STANDBY" .. pingHint
						hudTunerBearing.TextColor3 = P.Muted
					end
				end

				if hudTunerStatus then
					hudTunerStatus.TextTransparency = 0
					if hudGlitchActive then
						hudTunerStatus.Text = "0.0!"
						hudTunerStatus.TextColor3 = P.DangerText
					elseif resonatorDistortion > 0.25 then
						hudTunerStatus.Text = "ERR"
						hudTunerStatus.TextColor3 = P.DangerText
					elseif echoDanger then
						local spikeHz = 12.0 + math.clamp((Config.EchoDangerRadius - echoDistance) / Config.EchoDangerRadius, 0, 1) * 12.0
						hudTunerStatus.Text = string.format("%.1f!", spikeHz)
						hudTunerStatus.TextColor3 = P.DangerText
					elseif mimicAnomaly then
						hudTunerStatus.Text = "-0.0"
						hudTunerStatus.TextColor3 = P.Signal
						hudTunerStatus.TextTransparency = if driftFlicker then 0.35 else 0
					elseif objPos then
						hudTunerStatus.Text = string.format("%s%.1f", arrow, objHz)
						hudTunerStatus.TextColor3 = if pingActive then P.Bone else P.Signal
					else
						hudTunerStatus.Text = "0.0Hz"
						hudTunerStatus.TextColor3 = P.Muted
					end
				end

				for idx, bar in ipairs(hudWaveBars) do
					local amp = 0.10 + norm * 0.58 + (if objPos then (objHz / 10) * 0.22 else 0) + jitter * (if reduced then 0.14 else 0.45)
					local wave = math.abs(math.sin(phase * 1.4 + idx * 0.6))
					local h = math.clamp(0.10 + wave * amp, 0.10, 0.96)
					local col = if highNoise then P.Danger else P.Signal
					TweenService:Create(bar, barTween, {
						Size = UDim2.new(bar.Size.X.Scale, 0, h, 0),
						BackgroundColor3 = col,
					}):Play()
				end
			else
				wasEchoDanger = false
			end
		end
	end)
end

return NoiseMeterController
