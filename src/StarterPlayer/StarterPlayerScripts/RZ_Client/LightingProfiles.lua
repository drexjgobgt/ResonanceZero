--!strict
-- StarterPlayerScripts.RZ_Client.LightingProfiles
-- Zone-based and Act-escalating client Lighting, Atmosphere, ColorCorrection, Bloom, and DepthOfField transitions (flash-free)

local Lighting = game:GetService("Lighting")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local TweenService = game:GetService("TweenService")

local LightingProfiles = {}

type ProfileSpec = {
	ClockTime: number,
	Brightness: number,
	Ambient: Color3,
	OutdoorAmbient: Color3,
	ExposureCompensation: number,
	AtmoDensity: number,
	AtmoOffset: number,
	AtmoColor: Color3,
	AtmoDecay: Color3,
	AtmoHaze: number,
	AtmoGlare: number,
	CCSaturation: number,
	CCContrast: number,
	CCBrightness: number,
	CCTint: Color3,
	BloomIntensity: number,
	BloomThreshold: number,
	BloomSize: number,
	DofEnabled: boolean,
	DofFocusDistance: number,
	DofInFocusRadius: number,
	DofFarIntensity: number,
	IsGameplay: boolean,
}

local graphicsLow = false
local activeProfile = "Menu"
local activeAct = "Act1"
local activeTweens: { Tween } = {}

local PROFILES: { [string]: ProfileSpec } = {
	Menu = {
		ClockTime = 0,
		Brightness = 0.92,
		Ambient = Color3.fromRGB(50, 62, 74),
		OutdoorAmbient = Color3.fromRGB(18, 24, 32),
		ExposureCompensation = 0.12,
		AtmoDensity = 0.28,
		AtmoOffset = 0.05,
		AtmoColor = Color3.fromRGB(52, 70, 80),
		AtmoDecay = Color3.fromRGB(16, 24, 32),
		AtmoHaze = 0.45,
		AtmoGlare = 0.0,
		CCSaturation = -0.22,
		CCContrast = 0.14,
		CCBrightness = 0.0,
		CCTint = Color3.fromRGB(206, 228, 240),
		BloomIntensity = 0.10,
		BloomThreshold = 1.75,
		BloomSize = 14,
		DofEnabled = true,
		DofFocusDistance = 24,
		DofInFocusRadius = 18,
		DofFarIntensity = 0.08,
		IsGameplay = false,
	},
	Lobby = {
		ClockTime = 14,
		Brightness = 0.90,
		Ambient = Color3.fromRGB(78, 88, 102),
		OutdoorAmbient = Color3.fromRGB(52, 60, 72),
		ExposureCompensation = 0.12,
		AtmoDensity = 0.12,
		AtmoOffset = 0.15,
		AtmoColor = Color3.fromRGB(130, 160, 180),
		AtmoDecay = Color3.fromRGB(72, 92, 110),
		AtmoHaze = 0.12,
		AtmoGlare = 0.1,
		CCSaturation = -0.08,
		CCContrast = 0.06,
		CCBrightness = 0.0,
		CCTint = Color3.fromRGB(228, 238, 245),
		BloomIntensity = 0.06,
		BloomThreshold = 1.85,
		BloomSize = 13,
		DofEnabled = false,
		DofFocusDistance = 40,
		DofInFocusRadius = 60,
		DofFarIntensity = 0.0,
		IsGameplay = false,
	},
	-- Balanced horror baseline: modestly lowered cool ambient, readable shadows, thin dark depth haze, clean optical bloom
	Map = {
		ClockTime = 0,
		Brightness = 0.36,
		Ambient = Color3.fromRGB(26, 32, 39),
		OutdoorAmbient = Color3.fromRGB(10, 14, 18),
		ExposureCompensation = 0.01,
		AtmoDensity = 0.37,
		AtmoOffset = 0.04,
		AtmoColor = Color3.fromRGB(24, 32, 40),
		AtmoDecay = Color3.fromRGB(10, 14, 20),
		AtmoHaze = 1.15,
		AtmoGlare = 0.0,
		CCSaturation = -0.30,
		CCContrast = 0.18,
		CCBrightness = 0.0,
		CCTint = Color3.fromRGB(208, 218, 230),
		BloomIntensity = 0.085,
		BloomThreshold = 1.82,
		BloomSize = 16,
		DofEnabled = false,
		DofFocusDistance = 40,
		DofInFocusRadius = 60,
		DofFarIntensity = 0.0,
		IsGameplay = true,
	},
	Area_Hub = {
		ClockTime = 0,
		Brightness = 0.38,
		Ambient = Color3.fromRGB(27, 33, 40),
		OutdoorAmbient = Color3.fromRGB(11, 15, 19),
		ExposureCompensation = 0.02,
		AtmoDensity = 0.36,
		AtmoOffset = 0.04,
		AtmoColor = Color3.fromRGB(24, 33, 42),
		AtmoDecay = Color3.fromRGB(10, 14, 20),
		AtmoHaze = 1.15,
		AtmoGlare = 0.0,
		CCSaturation = -0.29,
		CCContrast = 0.17,
		CCBrightness = 0.0,
		CCTint = Color3.fromRGB(208, 218, 230),
		BloomIntensity = 0.085,
		BloomThreshold = 1.82,
		BloomSize = 16,
		DofEnabled = false,
		DofFocusDistance = 40,
		DofInFocusRadius = 60,
		DofFarIntensity = 0.0,
		IsGameplay = true,
	},
	-- Engine Room / Workshop: pulls flat workshop ambient down cleanly while keeping dampener, pipes, shelves & doorway readable
	Area_Engine = {
		ClockTime = 0,
		Brightness = 0.34,
		Ambient = Color3.fromRGB(25, 29, 34),
		OutdoorAmbient = Color3.fromRGB(10, 12, 16),
		ExposureCompensation = -0.02,
		AtmoDensity = 0.37,
		AtmoOffset = 0.04,
		AtmoColor = Color3.fromRGB(26, 30, 36),
		AtmoDecay = Color3.fromRGB(10, 12, 16),
		AtmoHaze = 1.15,
		AtmoGlare = 0.0,
		CCSaturation = -0.31,
		CCContrast = 0.19,
		CCBrightness = 0.0,
		CCTint = Color3.fromRGB(210, 218, 228),
		BloomIntensity = 0.09,
		BloomThreshold = 1.80,
		BloomSize = 16,
		DofEnabled = false,
		DofFocusDistance = 40,
		DofInFocusRadius = 60,
		DofFarIntensity = 0.0,
		IsGameplay = true,
	},
	-- Sonar / Specimen: cold damp slate with restrained acoustic undertone
	Area_Sonar = {
		ClockTime = 0,
		Brightness = 0.36,
		Ambient = Color3.fromRGB(22, 34, 40),
		OutdoorAmbient = Color3.fromRGB(9, 15, 19),
		ExposureCompensation = 0.01,
		AtmoDensity = 0.37,
		AtmoOffset = 0.04,
		AtmoColor = Color3.fromRGB(20, 34, 42),
		AtmoDecay = Color3.fromRGB(9, 15, 20),
		AtmoHaze = 1.20,
		AtmoGlare = 0.0,
		CCSaturation = -0.30,
		CCContrast = 0.18,
		CCBrightness = 0.0,
		CCTint = Color3.fromRGB(200, 220, 232),
		BloomIntensity = 0.085,
		BloomThreshold = 1.82,
		BloomSize = 16,
		DofEnabled = false,
		DofFocusDistance = 40,
		DofInFocusRadius = 60,
		DofFarIntensity = 0.0,
		IsGameplay = true,
	},
	-- Archive / Flooded Storage: cool slate concrete shadows + thin corridor depth; shelves & dampener stay clearly readable
	Area_Archive = {
		ClockTime = 0,
		Brightness = 0.35,
		Ambient = Color3.fromRGB(26, 31, 38),
		OutdoorAmbient = Color3.fromRGB(10, 13, 17),
		ExposureCompensation = 0.0,
		AtmoDensity = 0.38,
		AtmoOffset = 0.04,
		AtmoColor = Color3.fromRGB(24, 30, 38),
		AtmoDecay = Color3.fromRGB(10, 13, 18),
		AtmoHaze = 1.25,
		AtmoGlare = 0.0,
		CCSaturation = -0.32,
		CCContrast = 0.18,
		CCBrightness = 0.0,
		CCTint = Color3.fromRGB(210, 220, 230),
		BloomIntensity = 0.085,
		BloomThreshold = 1.82,
		BloomSize = 16,
		DofEnabled = false,
		DofFocusDistance = 40,
		DofInFocusRadius = 60,
		DofFarIntensity = 0.0,
		IsGameplay = true,
	},
	-- Core Chamber (Act 1/2): unified cool steel replaces muddy pink wash; preserves room silhouette & practical glow without clipping
	Area_Core = {
		ClockTime = 0,
		Brightness = 0.36,
		Ambient = Color3.fromRGB(28, 32, 38),
		OutdoorAmbient = Color3.fromRGB(11, 14, 18),
		ExposureCompensation = 0.01,
		AtmoDensity = 0.36,
		AtmoOffset = 0.04,
		AtmoColor = Color3.fromRGB(24, 30, 38),
		AtmoDecay = Color3.fromRGB(10, 14, 18),
		AtmoHaze = 1.15,
		AtmoGlare = 0.0,
		CCSaturation = -0.28,
		CCContrast = 0.17,
		CCBrightness = 0.0,
		CCTint = Color3.fromRGB(210, 222, 232),
		BloomIntensity = 0.08,
		BloomThreshold = 1.88,
		BloomSize = 15,
		DofEnabled = false,
		DofFocusDistance = 40,
		DofInFocusRadius = 60,
		DofFarIntensity = 0.0,
		IsGameplay = true,
	},
	-- Act 2 standalone fallback (also applied as automatic dread escalation over Area_* profiles)
	Act2 = {
		ClockTime = 0,
		Brightness = 0.32,
		Ambient = Color3.fromRGB(22, 28, 35),
		OutdoorAmbient = Color3.fromRGB(8, 12, 16),
		ExposureCompensation = -0.03,
		AtmoDensity = 0.41,
		AtmoOffset = 0.03,
		AtmoColor = Color3.fromRGB(21, 29, 37),
		AtmoDecay = Color3.fromRGB(8, 12, 17),
		AtmoHaze = 1.45,
		AtmoGlare = 0.0,
		CCSaturation = -0.35,
		CCContrast = 0.20,
		CCBrightness = 0.0,
		CCTint = Color3.fromRGB(202, 214, 228),
		BloomIntensity = 0.085,
		BloomThreshold = 1.82,
		BloomSize = 16,
		DofEnabled = false,
		DofFocusDistance = 40,
		DofInFocusRadius = 60,
		DofFarIntensity = 0.0,
		IsGameplay = true,
	},
	-- Act 3 Core Breach: escalated emergency crimson dread with readable silhouettes
	Act3 = {
		ClockTime = 0,
		Brightness = 0.38,
		Ambient = Color3.fromRGB(40, 20, 22),
		OutdoorAmbient = Color3.fromRGB(15, 8, 10),
		ExposureCompensation = 0.02,
		AtmoDensity = 0.40,
		AtmoOffset = 0.03,
		AtmoColor = Color3.fromRGB(58, 20, 22),
		AtmoDecay = Color3.fromRGB(22, 8, 10),
		AtmoHaze = 1.45,
		AtmoGlare = 0.0,
		CCSaturation = -0.22,
		CCContrast = 0.20,
		CCBrightness = 0.0,
		CCTint = Color3.fromRGB(238, 192, 190),
		BloomIntensity = 0.105,
		BloomThreshold = 1.75,
		BloomSize = 16,
		DofEnabled = false,
		DofFocusDistance = 40,
		DofInFocusRadius = 60,
		DofFarIntensity = 0.0,
		IsGameplay = true,
	},
}

local function cancelTweens()
	for _, tw in ipairs(activeTweens) do
		tw:Cancel()
	end
	table.clear(activeTweens)
end

local function playTween(inst: Instance, ti: TweenInfo, props: { [string]: any })
	local tw = TweenService:Create(inst, ti, props)
	table.insert(activeTweens, tw)
	tw:Play()
end

local function readCurrentMatchAct(): string
	local shared = ReplicatedStorage:FindFirstChild("RZ_Shared")
	if shared then
		local st = tostring(shared:GetAttribute("MatchState") or "")
		if st == "Act1" or st == "Act2" or st == "Act3" then
			return st
		end
	end
	return activeAct
end

local function applyProfileInternal(profileName: string, actState: string, instant: boolean?)
	local effectiveProfile = profileName
	if actState == "Act3" and profileName ~= "Menu" and profileName ~= "Lobby" then
		effectiveProfile = "Act3"
	end

	local p = PROFILES[effectiveProfile] or PROFILES.Map
	activeProfile = profileName
	activeAct = actState
	cancelTweens()

	-- Escalate dread modestly in Act 2 on top of zone profiles (darker shadows, colder tint, slightly denser depth haze)
	local escalateAct2 = p.IsGameplay and actState == "Act2" and effectiveProfile ~= "Act2" and effectiveProfile ~= "Act3"

	local brightness = if escalateAct2 then math.max(0.28, p.Brightness - 0.04) else p.Brightness
	local ambient = if escalateAct2 then p.Ambient:Lerp(Color3.fromRGB(18, 24, 32), 0.22) else p.Ambient
	local outdoorAmbient = if escalateAct2 then p.OutdoorAmbient:Lerp(Color3.fromRGB(7, 10, 14), 0.22) else p.OutdoorAmbient
	local exposure = if escalateAct2 then p.ExposureCompensation - 0.04 else p.ExposureCompensation

	local atmoDensity = if escalateAct2 then math.min(0.44, p.AtmoDensity + 0.04) else p.AtmoDensity
	local atmoOffset = if escalateAct2 then math.max(0.03, p.AtmoOffset - 0.01) else p.AtmoOffset
	local atmoHaze = if escalateAct2 then math.min(1.65, p.AtmoHaze + 0.30) else p.AtmoHaze
	local atmoColor = if escalateAct2 then p.AtmoColor:Lerp(Color3.fromRGB(18, 26, 34), 0.20) else p.AtmoColor
	local atmoDecay = if escalateAct2 then p.AtmoDecay:Lerp(Color3.fromRGB(8, 12, 17), 0.25) else p.AtmoDecay

	local ccSat = if escalateAct2 then p.CCSaturation - 0.05 else p.CCSaturation
	local ccContrast = if escalateAct2 then p.CCContrast + 0.02 else p.CCContrast
	local ccBrightness = p.CCBrightness
	local ccTint = if escalateAct2 then p.CCTint:Lerp(Color3.fromRGB(198, 212, 228), 0.20) else p.CCTint

	-- Snap ClockTime directly & keep SunRays disabled indoors so transitioning Menu->Lobby never sweeps sunrise glare
	Lighting.ClockTime = p.ClockTime
	local sunRays = Lighting:FindFirstChildOfClass("SunRaysEffect")
	if sunRays then
		sunRays.Enabled = false
	end

	local dur = if instant then 0.05 else 0.55
	local ti = TweenInfo.new(dur, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)

	playTween(Lighting, ti, {
		Brightness = brightness,
		Ambient = ambient,
		OutdoorAmbient = outdoorAmbient,
		ExposureCompensation = exposure,
	})

	local atmo = Lighting:FindFirstChildOfClass("Atmosphere")
	if atmo then
		playTween(atmo, ti, {
			Density = if graphicsLow then atmoDensity * 0.65 else atmoDensity,
			Offset = atmoOffset,
			Color = atmoColor,
			Decay = atmoDecay,
			Haze = if graphicsLow then atmoHaze * 0.5 else atmoHaze,
			Glare = p.AtmoGlare,
		})
	end

	local cc = Lighting:FindFirstChild("RZ_ColorCorrection")
	if cc and cc:IsA("ColorCorrectionEffect") then
		playTween(cc, ti, {
			Saturation = ccSat,
			Contrast = ccContrast,
			Brightness = ccBrightness,
			TintColor = ccTint,
		})
	end

	local bloom = Lighting:FindFirstChildOfClass("BloomEffect")
	if bloom then
		bloom.Enabled = not graphicsLow
		if not graphicsLow then
			playTween(bloom, ti, {
				Intensity = p.BloomIntensity,
				Threshold = p.BloomThreshold,
				Size = p.BloomSize,
			})
		end
	end

	-- Never leave DepthOfField blurring the near field in first person
	local dof = Lighting:FindFirstChildOfClass("DepthOfFieldEffect")
	if dof then
		dof.NearIntensity = 0
		local enableDof = p.DofEnabled and (not graphicsLow)
		dof.Enabled = enableDof
		if enableDof then
			playTween(dof, ti, {
				FocusDistance = p.DofFocusDistance,
				InFocusRadius = p.DofInFocusRadius,
				FarIntensity = p.DofFarIntensity,
			})
		else
			dof.FarIntensity = 0
		end
	end
end

function LightingProfiles.Apply(profileName: string, instant: boolean?)
	local act = if profileName == "Act3" then "Act3" elseif profileName == "Act2" then "Act2" else readCurrentMatchAct()
	applyProfileInternal(profileName, act, instant)
end

function LightingProfiles.ApplyForAct(profileName: string, actState: string?, instant: boolean?)
	local act = if actState and actState ~= "" then actState else readCurrentMatchAct()
	applyProfileInternal(profileName, act, instant)
end

function LightingProfiles.SetAct(actState: string, instant: boolean?)
	if actState == "" then return end
	activeAct = actState
	if activeProfile ~= "Menu" and activeProfile ~= "Lobby" then
		applyProfileInternal(activeProfile, actState, instant)
	end
end

function LightingProfiles.SetGraphicsLow(enabled: boolean)
	graphicsLow = enabled
	Lighting.GlobalShadows = not enabled
	applyProfileInternal(activeProfile, activeAct, true)
end

function LightingProfiles.IsGraphicsLow(): boolean
	return graphicsLow
end

function LightingProfiles.Init()
	applyProfileInternal("Menu", "Act1", true)
end

return LightingProfiles
