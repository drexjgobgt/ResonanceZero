--!strict
-- StarterPlayerScripts.RZ_Client.AudioController
-- Sprint 4 bus-mixed audio system with dynamic ReplicatedStorage.RZ_Shared.AudioIds resolution
-- and graceful fallback to Config.AudioAssets / SoundService.RZ_Audio.
-- SoundGroups under RZ_Master: Ambience, SFX, UI, Voice, Music (hard loudness ceiling <= 0.80).

local ContentProvider = game:GetService("ContentProvider")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local WorldSfxRemote = Remotes:WaitForChild("WorldSfx") :: RemoteEvent
local AudioCueRemote = Remotes:WaitForChild("AudioCue", 10) :: RemoteEvent?

-- Load Claude-owned AudioIds safely (empty string = fallback to Config.AudioAssets)
local AudioIds: { [string]: any } = {}
do
	local mod = Shared:FindFirstChild("AudioIds")
	if mod and mod:IsA("ModuleScript") then
		local ok, res = pcall(require, mod)
		if ok and typeof(res) == "table" then
			AudioIds = res :: { [string]: any }
		end
	end
end

local AudioController = {}

local localPlayer = Players.LocalPlayer
local audioFolder: Folder? = nil
local masterGroup: SoundGroup? = nil
local busGroups: { [string]: SoundGroup } = {}
local busSliders = {
	Master = 0.85,
	Ambience = 0.80,
	SFX = 0.85,
	UI = 0.75,
	Voice = 0.92,
	Music = 0.78,
}

local ambienceDuckMult = 1.0
local duckToken = 0
local duckBusyUntil = 0
local hushMult = 1.0 -- ambience thins out while the Echo is close (see attachEchoKit)
-- Last requested state per loop, so callers may repeat a request every frame without spawning tweens
local loopGoals: { [string]: number } = {}
local heartbeatFearDrive = 0
local loopingInstances: { [string]: Sound } = {}
local activeZone = "Menu"
local activeAreaKey = ""
local lowStaminaActive = false
local chaseIntensityState = 0
local fearLevelState = 0
local descentCreakToken = 0
local klaxonToken = 0

-- Echo 3D kit state (cleaned up completely on Echo despawn)
local echoSounds: { Sound } = {}
local echoWatcherToken = 0
local echoRootPart: BasePart? = nil
local echoGroup: SoundGroup? = nil -- child of SFX: everything the Echo emits, muffled behind walls
local echoGroupEq: EqualizerSoundEffect? = nil

local ECHO_TICK_SEC = 0.22
local HUSH_START_DIST = 36
local HUSH_FULL_DIST = 12
local HUSH_MIN = 0.32
local OCCLUDED_HIGH_GAIN = -24
local OCCLUDED_MID_GAIN = -8
local OCCLUDED_VOLUME = 0.74

-- Dampener 3D hum loops (cleaned up on stabilize or Map reset)
local dampenerHums: { [Instance]: Sound } = {}
local dampenerConns: { RBXScriptConnection } = {}

local function normalizeSoundId(raw: any): string
	if typeof(raw) == "number" then
		if raw <= 0 or raw ~= raw then return "" end
		return "rbxassetid://" .. tostring(math.floor(raw))
	end
	if typeof(raw) ~= "string" then return "" end
	local trimmed = string.gsub(raw, "^%s*(.-)%s*$", "%1")
	if trimmed == "" or trimmed == "0" or trimmed == "rbxassetid://0" then return "" end
	if string.sub(trimmed, 1, 13) == "rbxassetid://" then
		local numPart = string.sub(trimmed, 14)
		if numPart == "" or numPart == "0" then return "" end
		return trimmed
	end
	if string.match(trimmed, "^%d+$") then
		if tonumber(trimmed) == 0 then return "" end
		return "rbxassetid://" .. trimmed
	end
	return trimmed
end

-- Resolves an AudioIds key -> (soundId, busName, baseVolume, basePitch, isFallback)
function AudioController.ResolveKey(key: string): (string, string, number, number, boolean)
	local profile = Config.AudioKeyProfiles[key]
	local busName = if profile then profile.group else "SFX"
	local baseVol = if profile then profile.volume else 0.70
	local basePitch = if profile then profile.pitch else 1.0

	local customId = normalizeSoundId(AudioIds[key])
	if customId ~= "" then
		return customId, busName, baseVol, basePitch, false
	end

	local fallbackName = if profile then profile.fallback else key
	local fallbackId = normalizeSoundId(Config.AudioAssets[fallbackName])
	if fallbackId == "" and audioFolder then
		local tpl = audioFolder:FindFirstChild(fallbackName)
		if tpl and tpl:IsA("Sound") then
			fallbackId = normalizeSoundId(tpl.SoundId)
		end
	end
	return fallbackId, busName, baseVol, basePitch, true
end

local function ensureBusGroup(name: string): SoundGroup?
	if busGroups[name] and busGroups[name].Parent then
		return busGroups[name]
	end
	if not masterGroup then return nil end
	local existing = masterGroup:FindFirstChild(name)
	if existing and existing:IsA("SoundGroup") then
		busGroups[name] = existing
		return existing
	end
	local grp = Instance.new("SoundGroup")
	grp.Name = name
	grp.Volume = 1
	grp.Parent = masterGroup
	busGroups[name] = grp
	return grp
end

local function applyBusVolumes()
	if masterGroup then
		masterGroup.Volume = busSliders.Master * busSliders.Master
	end
	for name, grp in pairs(busGroups) do
		local v = busSliders[name] or 1
		local target = v * v
		if name == "Ambience" then
			target *= ambienceDuckMult * hushMult
		end
		grp.Volume = target
	end
end

function AudioController.SetBusVolume(busName: string, sliderValue: number)
	local clamped = math.clamp(sliderValue, 0, 1)
	if busSliders[busName] ~= nil then
		busSliders[busName] = clamped
		if busName == "SFX" then
			busSliders.Voice = math.clamp(clamped * 1.08, 0, 1)
		elseif busName == "Ambience" then
			busSliders.Music = math.clamp(clamped * 0.98, 0, 1)
		end
		applyBusVolumes()
	end
end

function AudioController.GetBusVolume(busName: string): number
	return busSliders[busName] or 1
end

function AudioController.DuckAmbience(durationSec: number, factor: number?)
	local ambGrp = busGroups.Ambience
	if not ambGrp then return end
	duckToken += 1
	local tok = duckToken
	duckBusyUntil = os.clock() + durationSec + 0.5
	ambienceDuckMult = math.clamp(factor or 0.4, 0.05, 1.0)
	local baseVol = (busSliders.Ambience or 0.8) ^ 2
	TweenService:Create(ambGrp, TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		Volume = baseVol * ambienceDuckMult * hushMult,
	}):Play()

	task.delay(durationSec, function()
		if duckToken ~= tok then return end
		ambienceDuckMult = 1.0
		local restoreVol = (busSliders.Ambience or 0.8) ^ 2 * hushMult
		TweenService:Create(ambGrp, TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
			Volume = restoreVol,
		}):Play()
	end)
end

function AudioController.SetLockerMuffle(isHidden: boolean)
	local sfxGrp = busGroups.SFX
	local ambGrp = busGroups.Ambience
	if sfxGrp then
		local eq = sfxGrp:FindFirstChild("LockerLowpass")
		if eq and eq:IsA("EqualizerSoundEffect") then
			eq.Enabled = isHidden
		end
	end
	if ambGrp then
		local eq = ambGrp:FindFirstChild("LockerLowpass")
		if eq and eq:IsA("EqualizerSoundEffect") then
			eq.Enabled = isHidden
		end
	end
end

function AudioController.PlayOneShot(name: string, pitchOverride: number?, volumeMult: number?)
	if not audioFolder then return end
	local template = audioFolder:FindFirstChild(name)
	if not (template and template:IsA("Sound")) then
		if Config.AudioKeyProfiles[name] then
			AudioController.PlayKey(name, pitchOverride, volumeMult)
		end
		return
	end
	if template.SoundId == "" then return end

	local clone = template:Clone()
	clone.Looped = false
	if pitchOverride then
		clone.PlaybackSpeed = pitchOverride
	else
		clone.PlaybackSpeed = template.PlaybackSpeed * (0.95 + math.random() * 0.10)
	end
	local baseVol = tonumber(template:GetAttribute("BaseVolume")) or template.Volume
	clone.Volume = math.min(0.80, baseVol * (volumeMult or 1))
	clone.Parent = SoundService
	clone:Play()
	clone.Ended:Connect(function()
		clone:Destroy()
	end)
	task.delay(14, function()
		if clone and clone.Parent then
			clone:Destroy()
		end
	end)
end

-- Play an ElevenLabs AudioIds key (with automatic Config.AudioAssets fallback) in 2D on its SoundGroup
function AudioController.PlayKey(key: string, pitchOverride: number?, volumeMult: number?): Sound?
	local soundId, busName, baseVol, basePitch = AudioController.ResolveKey(key)
	if soundId == "" or soundId == "rbxassetid://0" then return nil end

	local snd = Instance.new("Sound")
	snd.Name = "RZ_Key_" .. key
	snd.SoundId = soundId
	snd.Looped = false
	snd.Volume = math.min(0.80, baseVol * (volumeMult or 1))
	snd.PlaybackSpeed = pitchOverride or basePitch
	local grp = ensureBusGroup(busName)
	if grp then
		snd.SoundGroup = grp
	end
	snd.Parent = SoundService
	snd:Play()
	snd.Ended:Connect(function()
		snd:Destroy()
	end)
	task.delay(22, function()
		if snd and snd.Parent then
			snd:Destroy()
		end
	end)
	return snd
end

-- Play an ElevenLabs AudioIds key in 3D at a world position
function AudioController.PlayKey3D(key: string, worldPos: Vector3, maxDist: number?, volumeMult: number?, pitchOverride: number?)
	local soundId, busName, baseVol, basePitch = AudioController.ResolveKey(key)
	if soundId == "" or soundId == "rbxassetid://0" then return end

	local anchor = Instance.new("Part")
	anchor.Name = "RZ_AudioKeyAnchor_" .. key
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.Transparency = 1
	anchor.Size = Vector3.new(0.4, 0.4, 0.4)
	anchor.Position = worldPos
	anchor.Parent = workspace

	local snd = Instance.new("Sound")
	snd.Name = "RZ_Key3D_" .. key
	snd.SoundId = soundId
	snd.Looped = false
	snd.RollOffMode = Enum.RollOffMode.InverseTapered
	snd.RollOffMinDistance = 8
	snd.RollOffMaxDistance = maxDist or 85
	snd.Volume = math.min(0.80, baseVol * (volumeMult or 1))
	snd.PlaybackSpeed = pitchOverride or basePitch
	local grp = ensureBusGroup(busName)
	if grp then
		snd.SoundGroup = grp
	end
	snd.Parent = anchor
	snd:Play()

	local cleanupTime = math.clamp(if snd.TimeLength > 0 then snd.TimeLength + 0.6 else 10, 2.0, 20.0)
	task.delay(cleanupTime, function()
		if anchor and anchor.Parent then
			anchor:Destroy()
		end
	end)
end

-- Play an ElevenLabs AudioIds key parented to an existing Part or Attachment (e.g. RZ_LiftFX.Speaker or Lure Emitter)
function AudioController.PlayKeyOnInstance(key: string, host: Instance, minDist: number?, maxDist: number?, volumeMult: number?, pitchOverride: number?): Sound?
	if not host or not host.Parent then
		return AudioController.PlayKey(key, pitchOverride, volumeMult)
	end
	local soundId, busName, baseVol, basePitch = AudioController.ResolveKey(key)
	if soundId == "" then return nil end

	local snd = Instance.new("Sound")
	snd.Name = "RZ_KeyHost_" .. key
	snd.SoundId = soundId
	snd.Looped = false
	snd.RollOffMode = Enum.RollOffMode.InverseTapered
	snd.RollOffMinDistance = minDist or 8
	snd.RollOffMaxDistance = maxDist or 80
	snd.Volume = math.min(0.80, baseVol * (volumeMult or 1))
	snd.PlaybackSpeed = pitchOverride or basePitch
	local grp = if echoGroup and host == echoRootPart then echoGroup else ensureBusGroup(busName)
	if grp then
		snd.SoundGroup = grp
	end
	snd.Parent = host
	snd:Play()
	snd.Ended:Connect(function()
		snd:Destroy()
	end)
	task.delay(24, function()
		if snd and snd.Parent then
			snd:Destroy()
		end
	end)
	return snd
end

-- Toggle a looping AudioIds key (with fallback) smoothly
function AudioController.SetKeyLoopActive(key: string, active: boolean, targetVolumeMult: number?, pitchOverride: number?, parentHost: Instance?)
	local cacheKey = "KeyLoop_" .. key
	local existing = loopingInstances[cacheKey]

	if active then
		local soundId, busName, baseVol, basePitch = AudioController.ResolveKey(key)
		if soundId == "" then return end
		if not existing or not existing.Parent then
			existing = Instance.new("Sound")
			existing.Name = "RZ_Loop_" .. key
			existing.SoundId = soundId
			existing.Looped = true
			existing.Volume = 0
			local grp = ensureBusGroup(busName)
			if grp then
				existing.SoundGroup = grp
			end
			if parentHost and parentHost.Parent then
				existing.RollOffMode = Enum.RollOffMode.InverseTapered
				existing.RollOffMinDistance = 8
				existing.RollOffMaxDistance = 75
				existing.Parent = parentHost
			else
				existing.Parent = SoundService
			end
			loopingInstances[cacheKey] = existing
		end
		existing.PlaybackSpeed = pitchOverride or basePitch
		local goalVol = math.min(0.76, baseVol * (targetVolumeMult or 1))
		if not existing.IsPlaying then
			existing:Play()
		end
		TweenService:Create(existing, TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
			Volume = goalVol,
		}):Play()
	else
		if existing and existing.Parent then
			local targetSnd = existing
			local tw = TweenService:Create(targetSnd, TweenInfo.new(0.35, Enum.EasingStyle.Sine, Enum.EasingDirection.In), {
				Volume = 0,
			})
			tw:Play()
			tw.Completed:Connect(function()
				if targetSnd.Volume <= 0.01 then
					targetSnd:Stop()
				end
			end)
		end
	end
end

function AudioController.PlayUiHover()
	AudioController.PlayOneShot("UiHover", 1.35 + (math.random() * 0.08 - 0.04), 0.9)
end

function AudioController.PlayUiClick(pitch: number?)
	AudioController.PlayOneShot("UiClick", pitch or 1.0, 0.85)
end

function AudioController.PlayUiError()
	AudioController.PlayOneShot("UiError", 0.95, 0.85)
end

function AudioController.PlayCountdownBeep(secondsLeft: number)
	local pitch = if secondsLeft <= 1 then 1.32 elseif secondsLeft == 2 then 1.14 else 1.0
	AudioController.PlayOneShot("CountdownBeep", pitch, 0.9)
end

function AudioController.Play3D(name: string, worldPos: Vector3, maxDist: number?, volumeMult: number?, pitchOverride: number?)
	if not audioFolder then return end
	local template = audioFolder:FindFirstChild(name)
	if not (template and template:IsA("Sound")) then
		if Config.AudioKeyProfiles[name] then
			AudioController.PlayKey3D(name, worldPos, maxDist, volumeMult, pitchOverride)
		end
		return
	end
	if template.SoundId == "" then return end

	local anchor = Instance.new("Part")
	anchor.Name = "RZ_AudioAnchor"
	anchor.Anchored = true
	anchor.CanCollide = false
	anchor.CanQuery = false
	anchor.CanTouch = false
	anchor.Transparency = 1
	anchor.Size = Vector3.new(0.4, 0.4, 0.4)
	anchor.Position = worldPos
	anchor.Parent = workspace

	local clone = template:Clone()
	clone.Looped = false
	clone.RollOffMode = Enum.RollOffMode.InverseTapered
	clone.RollOffMinDistance = 6
	clone.RollOffMaxDistance = maxDist or 65
	if pitchOverride then
		clone.PlaybackSpeed = pitchOverride
	else
		clone.PlaybackSpeed = template.PlaybackSpeed * (0.95 + math.random() * 0.10)
	end
	local baseVol = tonumber(template:GetAttribute("BaseVolume")) or template.Volume
	clone.Volume = math.min(0.80, baseVol * (volumeMult or 1))
	clone.Parent = anchor
	clone:Play()

	local cleanupTime = math.clamp(clone.TimeLength > 0 and clone.TimeLength + 0.5 or 6, 1.5, 11)
	task.delay(cleanupTime, function()
		if anchor and anchor.Parent then
			anchor:Destroy()
		end
	end)
end

local function play3DOnPart(name: string, part: BasePart, minDist: number, maxDist: number, volMult: number, pitch: number)
	if not audioFolder or not part.Parent then return end
	local template = audioFolder:FindFirstChild(name)
	if not (template and template:IsA("Sound")) or template.SoundId == "" then return end

	local clone = template:Clone()
	clone.Looped = false
	clone.RollOffMode = Enum.RollOffMode.InverseTapered
	clone.RollOffMinDistance = minDist
	clone.RollOffMaxDistance = maxDist
	clone.PlaybackSpeed = pitch
	local baseVol = tonumber(template:GetAttribute("BaseVolume")) or template.Volume
	clone.Volume = math.min(0.80, baseVol * volMult)
	if echoGroup and part == echoRootPart then
		clone.SoundGroup = echoGroup
	end
	clone.Parent = part
	clone:Play()
	clone.Ended:Connect(function()
		clone:Destroy()
	end)
	task.delay(6, function()
		if clone and clone.Parent then
			clone:Destroy()
		end
	end)
end

function AudioController.Play3DOnPart(name: string, part: BasePart, minDist: number?, maxDist: number?, volMult: number?, pitch: number?)
	play3DOnPart(name, part, minDist or 8, maxDist or 85, volMult or 0.8, pitch or 1.0)
end

function AudioController.SetLoopActive(name: string, active: boolean, targetVolumeMult: number?, pitchOverride: number?)
	if not audioFolder then return end
	local existing = loopingInstances[name]

	if active then
		if existing and not existing.Parent then
			existing = nil -- destroyed elsewhere
			loopGoals[name] = nil
		end
		if not existing then
			local template = audioFolder:FindFirstChild(name)
			if not (template and template:IsA("Sound")) then return end
			existing = template:Clone()
			existing.Looped = true
			existing.Volume = 0
			existing.Parent = SoundService
			loopingInstances[name] = existing
		end
		local baseVol = tonumber(existing:GetAttribute("BaseVolume")) or 0.4
		local goalVol = math.min(0.75, baseVol * (targetVolumeMult or 1))
		if pitchOverride and math.abs(existing.PlaybackSpeed - pitchOverride) > 0.004 then
			existing.PlaybackSpeed = pitchOverride
		end
		local lastGoal = loopGoals[name]
		if lastGoal and existing.IsPlaying and math.abs(lastGoal - goalVol) < 0.012 then
			return
		end
		loopGoals[name] = goalVol
		if not existing.IsPlaying then
			existing:Play()
		end
		TweenService:Create(existing, TweenInfo.new(0.45, Enum.EasingStyle.Sine, Enum.EasingDirection.Out), {
			Volume = goalVol,
		}):Play()
	else
		if existing and existing.IsPlaying and loopGoals[name] ~= 0 then
			loopGoals[name] = 0
			local tw = TweenService:Create(existing, TweenInfo.new(0.4, Enum.EasingStyle.Sine, Enum.EasingDirection.In), {
				Volume = 0,
			})
			tw:Play()
			tw.Completed:Connect(function()
				if existing and existing.Volume <= 0.01 and loopGoals[name] == 0 then
					existing:Stop()
				end
			end)
		end
	end
end

local function applyZoneAcoustics(zone: string)
	local sfxGrp = busGroups.SFX
	local rev = if sfxGrp then sfxGrp:FindFirstChild("ZoneReverb") else nil
	if zone == "Menu" then
		SoundService.AmbientReverb = Enum.ReverbType.NoReverb
		if rev and rev:IsA("ReverbSoundEffect") then
			rev.Enabled = false
		end
	elseif zone == "Lobby" then
		SoundService.AmbientReverb = Enum.ReverbType.Room
		if rev and rev:IsA("ReverbSoundEffect") then
			rev.Enabled = true
			rev.DecayTime = 0.65
			rev.WetLevel = -18
		end
	else
		SoundService.AmbientReverb = Enum.ReverbType.StoneRoom
		if rev and rev:IsA("ReverbSoundEffect") then
			rev.Enabled = true
			rev.DecayTime = 1.85
			rev.WetLevel = -11
		end
	end
end

-- Per-room acoustic reverb/EQ zone presets (Hallway / Cavern / StoneRoom)
function AudioController.SetRoomAcoustics(areaKey: string)
	if activeZone ~= "Map" and activeZone ~= "Act3" then return end
	local sfxGrp = busGroups.SFX
	local rev = if sfxGrp then sfxGrp:FindFirstChild("ZoneReverb") else nil
	if areaKey == "Area_Engine" or areaKey == "Area_Core" then
		SoundService.AmbientReverb = Enum.ReverbType.Hangar
		if rev and rev:IsA("ReverbSoundEffect") then
			rev.Enabled = true
			rev.DecayTime = 2.55
			rev.WetLevel = -7.5
		end
	elseif areaKey == "Area_Hub" then
		SoundService.AmbientReverb = Enum.ReverbType.Hallway
		if rev and rev:IsA("ReverbSoundEffect") then
			rev.Enabled = true
			rev.DecayTime = 1.35
			rev.WetLevel = -10.5
		end
	else
		SoundService.AmbientReverb = Enum.ReverbType.StoneRoom
		if rev and rev:IsA("ReverbSoundEffect") then
			rev.Enabled = true
			rev.DecayTime = 1.80
			rev.WetLevel = -10.0
		end
	end
end

-- Layered per-area horror ambience bed (stacks subtly over LowHum)
function AudioController.SetAreaAmbience(areaKey: string)
	if activeZone ~= "Map" and activeZone ~= "Act3" then
		activeAreaKey = ""
		AudioController.SetLoopActive("HorrorAirDrone", false)
		AudioController.SetLoopActive("TransformerHum", false)
		AudioController.SetLoopActive("WaterDrips", false)
		return
	end
	if activeAreaKey == areaKey then return end
	activeAreaKey = areaKey

	AudioController.SetRoomAcoustics(areaKey)
	AudioController.SetLoopActive("HorrorAirDrone", true, if areaKey == "Area_Core" then 0.95 else 0.72)
	AudioController.SetLoopActive("TransformerHum", areaKey == "Area_Engine", 0.75)
	AudioController.SetLoopActive("WaterDrips", areaKey == "Area_Sonar" or areaKey == "Area_Archive", 0.80)
end

local function updateBreathingState()
	local active = (lowStaminaActive or chaseIntensityState > 0.45 or fearLevelState > 0.52) and (activeZone == "Map" or activeZone == "Act3" or activeZone == "Lobby")
	if active then
		local drive = math.max(chaseIntensityState, fearLevelState)
		local vol = if drive > 0.45 then math.clamp(drive * 0.88, 0.30, 0.88) else 0.48
		local pitch = if drive > 0.55 then (0.98 + drive * 0.16) else 0.94
		AudioController.SetLoopActive("HeavyBreathing", true, vol, pitch)
	else
		AudioController.SetLoopActive("HeavyBreathing", false)
	end
end

function AudioController.SetFearAudio(fear: number)
	local f = math.clamp(fear, 0, 1)
	fearLevelState = f
	updateBreathingState()
	-- Only recorded here: UpdateHeartbeat runs every frame and takes the stronger of Echo proximity and
	-- fear. Both used to write the same Sound each frame and stop / restart each other.
	heartbeatFearDrive = if f > 0.32 then math.clamp((f - 0.32) / 0.68, 0, 1) * 0.88 else 0
end

function AudioController.SetLowStamina(isLow: boolean)
	if lowStaminaActive ~= isLow then
		lowStaminaActive = isLow
		updateBreathingState()
	end
end

function AudioController.SetZoneAmbience(zone: string)
	activeZone = zone
	applyZoneAcoustics(zone)
	descentCreakToken += 1
	klaxonToken += 1

	if zone == "Menu" then
		activeAreaKey = ""
		fearLevelState = 0
		AudioController.SetLoopActive("LowHum", true, 0.8)
		AudioController.SetLoopActive("HorrorAirDrone", false)
		AudioController.SetLoopActive("TransformerHum", false)
		AudioController.SetLoopActive("WaterDrips", false)
		AudioController.SetLoopActive("ResonanceWhine", false)
		AudioController.SetLoopActive("AlarmLoop", false)
		AudioController.SetKeyLoopActive("CoreAlarmLoop", false)
		AudioController.SetLoopActive("ElevatorDescent", false)
		AudioController.SetKeyLoopActive("LiftWinchLoop", false)
		AudioController.SetLoopActive("Heartbeat", false)
		AudioController.SetLoopActive("HeavyBreathing", false)
		AudioController.SetChaseDroneLevel(0)
	elseif zone == "Lobby" then
		activeAreaKey = ""
		fearLevelState = 0
		AudioController.SetLoopActive("LowHum", true, 0.35)
		AudioController.SetLoopActive("HorrorAirDrone", false)
		AudioController.SetLoopActive("TransformerHum", false)
		AudioController.SetLoopActive("WaterDrips", false)
		AudioController.SetLoopActive("ResonanceWhine", false)
		AudioController.SetLoopActive("AlarmLoop", false)
		AudioController.SetKeyLoopActive("CoreAlarmLoop", false)
		AudioController.SetLoopActive("ElevatorDescent", false)
		AudioController.SetKeyLoopActive("LiftWinchLoop", false)
		AudioController.SetLoopActive("Heartbeat", false)
		AudioController.SetChaseDroneLevel(0)
		updateBreathingState()
	elseif zone == "Descending" then
		activeAreaKey = ""
		AudioController.SetLoopActive("LowHum", true, 0.65)
		AudioController.SetLoopActive("HorrorAirDrone", true, 0.45)
		AudioController.SetKeyLoopActive("CoreAlarmLoop", false)
		AudioController.SetLoopActive("AlarmLoop", false)
		-- Winch loop is started/stopped precisely by LiftSceneController
	elseif zone == "Map" then
		AudioController.SetLoopActive("LowHum", true, 0.88)
		AudioController.SetLoopActive("HorrorAirDrone", true, 0.72)
		AudioController.SetLoopActive("ElevatorDescent", false)
		AudioController.SetKeyLoopActive("LiftWinchLoop", false)
		AudioController.SetLoopActive("AlarmLoop", false)
		AudioController.SetKeyLoopActive("CoreAlarmLoop", false)
	elseif zone == "Act3" then
		AudioController.SetLoopActive("LowHum", true, 0.95)
		AudioController.SetLoopActive("HorrorAirDrone", true, 0.95)
		AudioController.SetKeyLoopActive("CoreAlarmLoop", true, 0.76)
		local tok = klaxonToken
		task.spawn(function()
			while klaxonToken == tok do
				AudioController.PlayOneShot("Act3Klaxon", 0.92, 0.50)
				task.wait(14)
			end
		end)
	end
end

function AudioController.UpdateChaseAudio(intensity: number, resonatorDistort: number, _echoDistance: number?)
	chaseIntensityState = math.clamp(intensity, 0, 1)
	updateBreathingState()

	if resonatorDistort > 0.1 then
		AudioController.SetLoopActive("ResonanceWhine", true, math.clamp(resonatorDistort * 0.95, 0.2, 0.9))
	else
		AudioController.SetLoopActive("ResonanceWhine", false)
	end
end

-- Real-time distance-scaled Heartbeat driven by EchoClientController
function AudioController.UpdateHeartbeat(proximity: number, isChasing: boolean)
	local p = math.clamp(math.max(proximity, heartbeatFearDrive), 0, 1)
	local inPlayableZone = (activeZone == "Map" or activeZone == "Act3")
	if not inPlayableZone or (p <= 0.08 and not isChasing) then
		local hb = loopingInstances["Heartbeat"]
		if hb and hb.IsPlaying then
			AudioController.SetLoopActive("Heartbeat", false)
		end
		return
	end

	if not audioFolder then return end
	loopGoals["Heartbeat"] = nil -- volume is driven directly from here on
	local hb = loopingInstances["Heartbeat"]
	if not hb then
		local template = audioFolder:FindFirstChild("Heartbeat")
		if not (template and template:IsA("Sound")) or template.SoundId == "" then return end
		hb = template:Clone()
		hb.Looped = true
		hb.Volume = 0
		hb.Parent = SoundService
		loopingInstances["Heartbeat"] = hb
	end
	local baseVol = tonumber(hb:GetAttribute("BaseVolume")) or 0.48
	local chaseBoost = if isChasing then 0.28 else 0
	local targetVol = math.min(0.78, baseVol * math.clamp(0.16 + p * 0.95 + chaseBoost, 0.16, 1.35))
	local targetPitch = math.clamp(0.85 + p * 0.85 + (if isChasing then 0.22 else 0), 0.85, 1.92)
	if not hb.IsPlaying then
		hb:Play()
	end
	hb.Volume += (targetVol - hb.Volume) * 0.22
	hb.PlaybackSpeed += (targetPitch - hb.PlaybackSpeed) * 0.22
end

-- Looping chase music/drone layer (fades in during Chase, fades out ~3s after LostTrack/Patrol)
function AudioController.SetChaseDroneLevel(level: number, pitchScale: number?)
	local clamped = math.clamp(level, 0, 1)
	local inPlayableZone = (activeZone == "Map" or activeZone == "Act3")
	if not inPlayableZone or clamped <= 0.01 then
		for _, key in ipairs({ "ChaseDroneBass", "ChaseDroneSub" }) do
			local snd = loopingInstances[key]
			if snd and snd.IsPlaying then
				snd:Stop()
				snd.Volume = 0
			end
		end
		return
	end

	if not audioFolder then return end
	local function driveLayer(key: string, templateName: string, maxVol: number, basePitch: number)
		local snd = loopingInstances[key]
		if not snd then
			local tpl = audioFolder and audioFolder:FindFirstChild(templateName)
			if not (tpl and tpl:IsA("Sound")) or tpl.SoundId == "" then return end
			snd = tpl:Clone()
			snd.Name = "RZ_" .. key
			snd.Looped = true
			snd.Volume = 0
			local musicGrp = ensureBusGroup("Music")
			if musicGrp then snd.SoundGroup = musicGrp end
			snd.Parent = SoundService
			loopingInstances[key] = snd
		end
		if not snd.IsPlaying then
			snd:Play()
		end
		snd.Volume = math.min(0.75, maxVol * clamped)
		snd.PlaybackSpeed = basePitch * (pitchScale or 1.0)
	end

	driveLayer("ChaseDroneBass", "BassRumble", 0.52, 0.95)
	driveLayer("ChaseDroneSub", "EchoIdleDrone", 0.42, 1.18)
end

-- === Echo 3D Audio Kit (wired with AudioIds.EchoBreathLoop & EchoClicks + fallbacks) ===
local function ensureEchoGroup()
	if echoGroup and echoGroup.Parent then return end
	local sfx = ensureBusGroup("SFX")
	if not sfx then return end
	local grp = Instance.new("SoundGroup")
	grp.Name = "Echo"
	grp.Volume = 1
	local eq = Instance.new("EqualizerSoundEffect")
	eq.Name = "Occlusion"
	eq.LowGain, eq.MidGain, eq.HighGain = 0, 0, 0
	eq.Parent = grp
	grp.Parent = sfx
	echoGroup = grp
	echoGroupEq = eq
end

-- 0 = clear line to the Echo, 1 = behind a wall
local function applyEchoOcclusion(amount: number)
	if echoGroup then
		echoGroup.Volume = 1 + (OCCLUDED_VOLUME - 1) * amount
	end
	if echoGroupEq then
		echoGroupEq.HighGain = OCCLUDED_HIGH_GAIN * amount
		echoGroupEq.MidGain = OCCLUDED_MID_GAIN * amount
	end
end

local hushFlushPending = false
local function flushHush()
	local busyFor = duckBusyUntil - os.clock()
	if busyFor <= 0 then
		applyBusVolumes()
	elseif not hushFlushPending then
		-- Nothing may call again after the Echo is gone, so land on the final level once the duck is over
		hushFlushPending = true
		task.delay(busyFor + 0.05, function()
			hushFlushPending = false
			flushHush()
		end)
	end
end

local function applyHush(mult: number)
	if math.abs(mult - hushMult) < 0.004 then return end
	hushMult = mult
	flushHush() -- a scripted duck owns the bus while it runs
end

local function cleanupEchoKit()
	echoWatcherToken += 1
	echoRootPart = nil
	applyHush(1)
	for _, s in ipairs(echoSounds) do
		if s then
			s:Stop()
			s.Volume = 0
			if s.Parent then s:Destroy() end
		end
	end
	table.clear(echoSounds)
end

local function attachEchoKit(echoModel: Model)
	cleanupEchoKit()
	if not audioFolder then return end
	local root = echoModel.PrimaryPart or echoModel:FindFirstChild("HumanoidRootPart")
	if not (root and root:IsA("BasePart")) then return end

	local tok = echoWatcherToken
	ensureEchoGroup()
	echoRootPart = root
	applyEchoOcclusion(0)

	local function makeEchoLoopFromKey(key: string, minDist: number, maxDist: number, startVol: number): Sound?
		local soundId, busName, _baseVol, basePitch = AudioController.ResolveKey(key)
		if soundId == "" then return nil end
		local s = Instance.new("Sound")
		s.Name = "RZ_Echo_" .. key
		s.SoundId = soundId
		s.Looped = true
		s.RollOffMode = Enum.RollOffMode.InverseTapered
		s.RollOffMinDistance = minDist
		s.RollOffMaxDistance = maxDist
		s.Volume = startVol
		s.PlaybackSpeed = basePitch
		local grp = echoGroup or ensureBusGroup(busName)
		if grp then s.SoundGroup = grp end
		s.Parent = root
		s:Play()
		table.insert(echoSounds, s)
		return s
	end

	local function makeEchoLoop(name: string, minDist: number, maxDist: number, startVol: number): Sound?
		local tpl = audioFolder and audioFolder:FindFirstChild(name)
		if not (tpl and tpl:IsA("Sound")) or tpl.SoundId == "" then return nil end
		local s = tpl:Clone()
		s.Name = "RZ_Echo_" .. name
		s.Looped = true
		s.RollOffMode = Enum.RollOffMode.InverseTapered
		s.RollOffMinDistance = minDist
		s.RollOffMaxDistance = maxDist
		s.Volume = startVol
		if echoGroup then s.SoundGroup = echoGroup end
		s.Parent = root
		s:Play()
		table.insert(echoSounds, s)
		return s
	end

	local breathLoop = makeEchoLoopFromKey("EchoBreathLoop", 8, 78, 0.36)
	local chaseWhine = makeEchoLoop("ResonanceWhine", 10, 90, 0.0)

	echoModel.AncestryChanged:Connect(function(_, newParent)
		if newParent == nil and echoWatcherToken == tok then
			cleanupEchoKit()
		end
	end)

	-- Update Echo chase whine pitch, breathing loop intensity, and stalking EchoClicks / groans
	task.spawn(function()
		local nextClick = os.clock() + math.random(4, 8)
		local nextGroan = os.clock() + math.random(7, 13)
		local groanToggle = false
		local lastState = "Patrol"
		local lastClick = 0
		local occlusion = 0
		local occlusionTarget = 0
		local occParams = RaycastParams.new()
		occParams.FilterType = Enum.RaycastFilterType.Exclude
		occParams.RespectCanCollide = true
		occParams.IgnoreWater = true
		local occChar: Model? = nil
		occParams.FilterDescendantsInstances = { echoModel }

		while echoWatcherToken == tok and echoModel.Parent and root.Parent do
			task.wait(ECHO_TICK_SEC)
			if echoWatcherToken ~= tok then break end
			local now = os.clock()
			local st = tostring(echoModel:GetAttribute("EchoState") or "Patrol")
			local cInt = tonumber(echoModel:GetAttribute("ChaseIntensity")) or 0

			-- Walls muffle the Echo: a clear sound means there is nothing between you and it
			local cam = workspace.CurrentCamera
			if cam then
				local myChar = localPlayer.Character
				if myChar ~= occChar then
					occChar = myChar
					occParams.FilterDescendantsInstances = if myChar then { echoModel, myChar } else { echoModel }
				end
				local ear = cam.CFrame.Position
				local toEcho = root.Position + Vector3.new(0, 2, 0) - ear
				local dist = toEcho.Magnitude
				occlusionTarget = if dist < 120 and workspace:Raycast(ear, toEcho, occParams) ~= nil then 1 else 0
				if math.abs(occlusionTarget - occlusion) > 0.01 then
					occlusion += (occlusionTarget - occlusion) * 0.45
					applyEchoOcclusion(occlusion)
				end

				-- The room goes quiet as it gets close; only its own sounds are left (chase has its own mix)
				local near = if st == "Chase" or st == "Capture" or localPlayer:GetAttribute("Alive") ~= true
					then 0
					else math.clamp((HUSH_START_DIST - dist) / (HUSH_START_DIST - HUSH_FULL_DIST), 0, 1)
				applyHush(hushMult + ((1 - near * (1 - HUSH_MIN)) - hushMult) * 0.25)
			end

			-- It just heard something: an immediate listening call, in step with its pause on the server
			if st == "Investigate" and lastState == "Patrol" and now - lastClick > 3 then
				nextClick = now
			end
			lastState = st

			if breathLoop and breathLoop.Parent then
				breathLoop.Volume = if st == "Chase" then 0.52 elseif st == "Investigate" then 0.42 else 0.34
			end
			if chaseWhine and chaseWhine.Parent then
				chaseWhine.Volume = math.min(0.65, cInt * 0.58)
				chaseWhine.PlaybackSpeed = 0.85 + cInt * 0.80
			end

			if (st == "Patrol" or st == "Investigate" or st == "LostTrack") and now >= nextClick then
				lastClick = now
				nextClick = now + math.random(5, 10)
				local blind = echoModel:GetAttribute("EchoCanSee") == false
				local clickKey = if blind and math.random() < 0.5 then "EchoBlindListen" else "EchoClicks"
				AudioController.PlayKeyOnInstance(clickKey, root, 10, 90, 0.85, 0.92 + math.random() * 0.18)
			end

			-- No groans while it stands listening
			local listening = echoModel:GetAttribute("IdleAct") == "Still" or echoModel:GetAttribute("IdleAct") == "Look"
			if st == "Patrol" and not listening and now >= nextGroan then
				nextGroan = now + math.random(9, 16)
				groanToggle = not groanToggle
				play3DOnPart(if groanToggle then "EchoGroan" else "EchoGroan2", root, 14, 115, 0.78, 0.82 + math.random() * 0.14)
			end
		end
		if echoWatcherToken == tok then
			cleanupEchoKit()
		end
	end)
end

-- === Dampener 3D Hums ===
local function cleanupDampenerHums()
	for _, c in ipairs(dampenerConns) do
		c:Disconnect()
	end
	table.clear(dampenerConns)
	for _, s in pairs(dampenerHums) do
		if s then
			s:Stop()
			if s.Parent then s:Destroy() end
		end
	end
	table.clear(dampenerHums)
end

local function bindMapDampeners(mapFolder: Instance)
	cleanupDampenerHums()
	if not audioFolder then return end
	local tpl = audioFolder:FindFirstChild("DampenerHum")
	if not (tpl and tpl:IsA("Sound")) or tpl.SoundId == "" then return end

	local inter = mapFolder:FindFirstChild("Interactive")
	local dampeners = if inter then inter:FindFirstChild("Dampeners") else nil
	if not dampeners then return end

	for _, m in ipairs(dampeners:GetChildren()) do
		if m:IsA("Model") and m.PrimaryPart and m:GetAttribute("Completed") ~= true then
			local s = tpl:Clone()
			s.Name = "RZ_DampenerHum"
			s.Looped = true
			s.RollOffMode = Enum.RollOffMode.InverseTapered
			s.RollOffMinDistance = 6
			s.RollOffMaxDistance = 42
			s.Volume = 0.34
			s.PlaybackSpeed = 0.72
			s.Parent = m.PrimaryPart
			s:Play()
			dampenerHums[m] = s

			table.insert(dampenerConns, m:GetAttributeChangedSignal("Completed"):Connect(function()
				if m:GetAttribute("Completed") == true and dampenerHums[m] then
					local snd = dampenerHums[m]
					dampenerHums[m] = nil
					local tw = TweenService:Create(snd, TweenInfo.new(0.8, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
						Volume = 0,
						PlaybackSpeed = 0.28,
					})
					tw:Play()
					tw.Completed:Connect(function()
						snd:Stop()
						snd:Destroy()
					end)
				end
			end))
		end
	end
end

-- === 3D Material & Speed Footsteps for All Players ===
local function detectFloorSoundName(hrp: BasePart, char: Model): string
	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { char }
	local hit = workspace:Raycast(hrp.Position, Vector3.new(0, -6.5, 0), params)
	if hit and hit.Instance then
		local mat = hit.Instance.Material
		if mat == Enum.Material.CorrodedMetal then
			return "FootstepGrate"
		elseif mat == Enum.Material.DiamondPlate or mat == Enum.Material.Metal or mat == Enum.Material.Foil then
			return "FootstepMetal"
		end
	end
	return "FootstepConcrete"
end

local function startFootstepLoop()
	local stepAccum: { [Player]: number } = {}

	Players.PlayerRemoving:Connect(function(p)
		stepAccum[p] = nil
	end)

	task.spawn(function()
		local dt = 0.08
		while true do
			task.wait(dt)
			for _, player in ipairs(Players:GetPlayers()) do
				if player:GetAttribute("InMenu") == true or player:GetAttribute("Hidden") == true then
					stepAccum[player] = 0
					continue
				end
				local char = player.Character
				local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
				local hum = if char then char:FindFirstChildOfClass("Humanoid") else nil
				if not (char and hrp and hrp:IsA("BasePart") and hum and hum.Health > 0) then
					continue
				end

				local vel = hrp.AssemblyLinearVelocity
				local spd = Vector3.new(vel.X, 0, vel.Z).Magnitude
				if spd < 1.8 then
					stepAccum[player] = 0
					continue
				end

				local isCrouch = player:GetAttribute("Crouching") == true or spd <= Config.CrouchSpeed + 1.5
				local isSprint = (not isCrouch) and (player:GetAttribute("Sprinting") == true or spd >= Config.SprintSpeed - 2.5)

				local strideDist = if isSprint then 7.2 elseif isCrouch then 4.8 else 5.8
				local acc = (stepAccum[player] or 0) + spd * dt
				if acc >= strideDist then
					acc -= strideDist
					local sndName = detectFloorSoundName(hrp, char)
					local isLocal = (player == localPlayer)
					local baseVol = if isSprint then 0.88 elseif isCrouch then 0.20 else 0.50
					local pitchBase = if isSprint then 1.12 elseif isCrouch then 0.84 else 0.98
					local pitch = pitchBase + (math.random() * 0.12 - 0.06)

					if isLocal then
						AudioController.PlayOneShot(sndName, pitch, baseVol)
					else
						play3DOnPart(sndName, hrp, 5, 48, baseVol * 0.78, pitch)
					end
				end
				stepAccum[player] = acc
			end
		end
	end)
end

function AudioController.Init()
	audioFolder = SoundService:WaitForChild("RZ_Audio", 5) :: Folder?
	masterGroup = SoundService:FindFirstChild("RZ_Master") :: SoundGroup?
	if masterGroup then
		for _, child in ipairs(masterGroup:GetChildren()) do
			if child:IsA("SoundGroup") then
				busGroups[child.Name] = child
			end
		end
		ensureBusGroup("Ambience")
		ensureBusGroup("SFX")
		ensureBusGroup("UI")
		ensureBusGroup("Voice")
		ensureBusGroup("Music")
	end
	applyBusVolumes()

	WorldSfxRemote.OnClientEvent:Connect(function(payload: any)
		if typeof(payload) ~= "table" or typeof(payload.soundName) ~= "string" then return end
		local vol = if typeof(payload.volume) == "number" then math.clamp(payload.volume, 0, 0.85) else 0.8
		local pitch = if typeof(payload.pitch) == "number" then math.clamp(payload.pitch, 0.4, 2.0) else nil
		if typeof(payload.position) == "Vector3" then
			local maxD = if typeof(payload.maxDist) == "number" then payload.maxDist else 75
			AudioController.Play3D(payload.soundName, payload.position, maxD, vol, pitch)
		else
			AudioController.PlayOneShot(payload.soundName, pitch, vol)
		end
	end)

	if not AudioCueRemote then
		AudioCueRemote = Remotes:WaitForChild("AudioCue", 10) :: RemoteEvent?
	end
	if AudioCueRemote then
		AudioCueRemote.OnClientEvent:Connect(function(payload: any)
			if typeof(payload) ~= "table" or typeof(payload.key) ~= "string" then return end
			local vol = if typeof(payload.volume) == "number" then math.clamp(payload.volume, 0, 0.85) else 1.0
			local pitch = if typeof(payload.pitch) == "number" then math.clamp(payload.pitch, 0.4, 2.0) else nil
			if payload.stop == true then
				AudioController.SetKeyLoopActive(payload.key, false)
			elseif payload.looped == true then
				AudioController.SetKeyLoopActive(payload.key, true, vol, pitch)
			elseif typeof(payload.position) == "Vector3" then
				local maxD = if typeof(payload.maxDist) == "number" then payload.maxDist else 90
				AudioController.PlayKey3D(payload.key, payload.position, maxD, vol, pitch)
			else
				AudioController.PlayKey(payload.key, pitch, vol)
			end
		end)
	end

	-- Watch ActiveEntities for TheEcho spawn/despawn
	local activeEnts = workspace:FindFirstChild("ActiveEntities")
	if activeEnts then
		local existingEcho = activeEnts:FindFirstChild("TheEcho")
		if existingEcho and existingEcho:IsA("Model") then
			attachEchoKit(existingEcho)
		end
		activeEnts.ChildAdded:Connect(function(child)
			if child.Name == "TheEcho" and child:IsA("Model") then
				task.defer(function()
					attachEchoKit(child)
				end)
			end
		end)
		activeEnts.ChildRemoved:Connect(function(child)
			if child.Name == "TheEcho" then
				cleanupEchoKit()
			end
		end)
	end

	-- Watch Workspace.Map for Dampener 3D hums
	local currentMap = workspace:FindFirstChild("Map")
	if currentMap then
		bindMapDampeners(currentMap)
	end
	workspace.ChildAdded:Connect(function(child)
		if child.Name == "Map" then
			task.delay(0.3, function()
				if child.Parent == workspace then
					bindMapDampeners(child)
				end
			end)
		end
	end)
	workspace.ChildRemoved:Connect(function(child)
		if child.Name == "Map" then
			cleanupDampenerHums()
		end
	end)

	startFootstepLoop()

	if audioFolder then
		task.spawn(function()
			pcall(function()
				ContentProvider:PreloadAsync(audioFolder:GetChildren())
			end)
		end)
	end
end

return AudioController
