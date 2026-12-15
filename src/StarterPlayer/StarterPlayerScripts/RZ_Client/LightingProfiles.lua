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
	ColorShiftTop: Color3,
	ColorShiftBottom: Color3,
	EnvironmentDiffuseScale: number,
	EnvironmentSpecularScale: number,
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
		ColorShiftTop = Color3.fromRGB(20, 30, 42),
		ColorShiftBottom = Color3.fromRGB(14, 20, 28),
		EnvironmentDiffuseScale = 0.55,
		EnvironmentSpecularScale = 0.68,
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
		BloomIntensity = 0.09,
		BloomThreshold = 1.78,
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
		ColorShiftTop = Color3.fromRGB(0, 0, 0),
		ColorShiftBottom = Color3.fromRGB(0, 0, 0),
		EnvironmentDiffuseScale = 0.78,
		EnvironmentSpecularScale = 0.75,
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
		BloomThreshold = 1.88,
		BloomSize = 13,
		DofEnabled = false,
		DofFocusDistance = 40,
		DofInFocusRadius = 60,
		DofFarIntensity = 0.0,
		IsGameplay = false,
	},
	-- Cool slate/teal corridor depth haze, lower flat diffuse, softer black-clip contrast floor & full specular for damp concrete
	Map = {
		ClockTime = 0,
		Brightness = 0.30,
		Ambient = Color3.fromRGB(18, 31, 43),
		OutdoorAmbient = Color3.fromRGB(10, 18, 26),
		ColorShiftTop = Color3.fromRGB(26, 44, 62),
		ColorShiftBottom = Color3.fromRGB(16, 30, 44),
		EnvironmentDiffuseScale = 0.40,
		EnvironmentSpecularScale = 1.0,
		ExposureCompensation = -0.01,
		AtmoDensity = 0.57,
		AtmoOffset = 0.0,
		AtmoColor = Color3.fromRGB(34, 52, 68),
		AtmoDecay = Color3.fromRGB(12, 20, 30),
		AtmoHaze = 2.85,
		AtmoGlare = 0.0,
		CCSaturation = -0.32,
		CCContrast = 0.11,
		CCBrightness = 0.022,
		CCTint = Color3.fromRGB(192, 214, 238),
		BloomIntensity = 0.052,
		BloomThreshold = 2.02,
		BloomSize = 11,
		DofEnabled = false,
		DofFocusDistance = 40,
		DofInFocusRadius = 60,
		DofFarIntensity = 0.0,
		IsGameplay = true,
	},
	Area_Hub = {
		ClockTime = 0,
		Brightness = 0.31,
		Ambient = Color3.fromRGB(18, 31, 43),
		OutdoorAmbient = Color3.fromRGB(10, 18, 26),
		ColorShiftTop = Color3.fromRGB(26, 44, 62),
		ColorShiftBottom = Color3.fromRGB(16, 30, 44),
		EnvironmentDiffuseScale = 0.40,
		EnvironmentSpecularScale = 1.0,
		ExposureCompensation = -0.01,
		AtmoDensity = 0.57,
		AtmoOffset = 0.0,
		AtmoColor = Color3.fromRGB(34, 52, 68),
		AtmoDecay = Color3.fromRGB(12, 20, 30),
		AtmoHaze = 2.85,
		AtmoGlare = 0.0,
		CCSaturation = -0.31,
		CCContrast = 0.11,
		CCBrightness = 0.022,
		CCTint = Color3.fromRGB(192, 214, 238),
		BloomIntensity = 0.052,
		BloomThreshold = 2.02,
		BloomSize = 11,
		DofEnabled = false,
		DofFocusDistance = 40,
		DofInFocusRadius = 60,
		DofFarIntensity = 0.0,
		IsGameplay = true,
	},
	-- Engine Room (01): protects dampener silhouette & warm bulkhead sconce bloom while lifting pure-#000 alcove crush via lower contrast floor + specular
	Area_Engine = {
		ClockTime = 0,
		Brightness = 0.32,
		Ambient = Color3.fromRGB(22, 33, 43),
		OutdoorAmbient = Color3.fromRGB(11, 18, 26),
		ColorShiftTop = Color3.fromRGB(24, 42, 60),
		ColorShiftBottom = Color3.fromRGB(16, 28, 42),
		EnvironmentDiffuseScale = 0.46,
		EnvironmentSpecularScale = 1.0,
		ExposureCompensation = 0.0,
		AtmoDensity = 0.46,
		AtmoOffset = 0.01,
		AtmoColor = Color3.fromRGB(30, 46, 60),
		AtmoDecay = Color3.fromRGB(11, 18, 26),
		AtmoHaze = 2.05,
		AtmoGlare = 0.0,
		CCSaturation = -0.33,
		CCContrast = 0.11,
		CCBrightness = 0.022,
		CCTint = Color3.fromRGB(196, 215, 236),
		BloomIntensity = 0.088,
		BloomThreshold = 1.74,
		BloomSize = 15,
		DofEnabled = false,
		DofFocusDistance = 40,
		DofInFocusRadius = 60,
		DofFarIntensity = 0.0,
		IsGameplay = true,
	},
	-- NW Workshop (02): dedicated dark profile slashing flat olive-grey ambient fill so key cone & warm Fuse Cell pool anchor the room (never touches 01 Engine)
	Area_Workshop = {
		ClockTime = 0,
		Brightness = 0.21,
		Ambient = Color3.fromRGB(11, 20, 29),
		OutdoorAmbient = Color3.fromRGB(5, 10, 16),
		ColorShiftTop = Color3.fromRGB(18, 32, 48),
		ColorShiftBottom = Color3.fromRGB(10, 19, 30),
		EnvironmentDiffuseScale = 0.24,
		EnvironmentSpecularScale = 1.0,
		ExposureCompensation = -0.04,
		AtmoDensity = 0.48,
		AtmoOffset = 0.0,
		AtmoColor = Color3.fromRGB(24, 38, 52),
		AtmoDecay = Color3.fromRGB(9, 15, 22),
		AtmoHaze = 2.15,
		AtmoGlare = 0.0,
		CCSaturation = -0.34,
		CCContrast = 0.13,
		CCBrightness = 0.018,
		CCTint = Color3.fromRGB(190, 212, 236),
		BloomIntensity = 0.084,
		BloomThreshold = 1.78,
		BloomSize = 14,
		DofEnabled = false,
		DofFocusDistance = 40,
		DofInFocusRadius = 60,
		DofFarIntensity = 0.0,
		IsGameplay = true,
	},
	-- Sonar / Specimen: deep steel-teal shadows with corridor depth fog
	Area_Sonar = {
		ClockTime = 0,
		Brightness = 0.30,
		Ambient = Color3.fromRGB(17, 33, 44),
		OutdoorAmbient = Color3.fromRGB(10, 18, 26),
		ColorShiftTop = Color3.fromRGB(22, 42, 58),
		ColorShiftBottom = Color3.fromRGB(14, 28, 42),
		EnvironmentDiffuseScale = 0.40,
		EnvironmentSpecularScale = 1.0,
		ExposureCompensation = -0.01,
		AtmoDensity = 0.56,
		AtmoOffset = 0.0,
		AtmoColor = Color3.fromRGB(30, 52, 66),
		AtmoDecay = Color3.fromRGB(11, 20, 28),
		AtmoHaze = 2.80,
		AtmoGlare = 0.0,
		CCSaturation = -0.31,
		CCContrast = 0.11,
		CCBrightness = 0.022,
		CCTint = Color3.fromRGB(190, 216, 238),
		BloomIntensity = 0.052,
		BloomThreshold = 2.02,
		BloomSize = 11,
		DofEnabled = false,
		DofFocusDistance = 40,
		DofInFocusRadius = 60,
		DofFarIntensity = 0.0,
		IsGameplay = true,
	},
	-- Archive / Flooded Storage (04): deeper atmospheric corridor haze separates far wall & centre gap, softer black-clip rescues shelving & cool specular floor
	Area_Archive = {
		ClockTime = 0,
		Brightness = 0.28,
		Ambient = Color3.fromRGB(16, 28, 40),
		OutdoorAmbient = Color3.fromRGB(9, 16, 24),
		ColorShiftTop = Color3.fromRGB(26, 44, 62),
		ColorShiftBottom = Color3.fromRGB(16, 30, 44),
		EnvironmentDiffuseScale = 0.37,
		EnvironmentSpecularScale = 1.0,
		ExposureCompensation = -0.02,
		AtmoDensity = 0.60,
		AtmoOffset = 0.0,
		AtmoColor = Color3.fromRGB(34, 54, 70),
		AtmoDecay = Color3.fromRGB(12, 20, 30),
		AtmoHaze = 3.05,
		AtmoGlare = 0.0,
		CCSaturation = -0.33,
		CCContrast = 0.11,
		CCBrightness = 0.022,
		CCTint = Color3.fromRGB(192, 214, 238),
		BloomIntensity = 0.052,
		BloomThreshold = 2.02,
		BloomSize = 11,
		DofEnabled = false,
		DofFocusDistance = 40,
		DofInFocusRadius = 60,
		DofFarIntensity = 0.0,
		IsGameplay = true,
	},
	-- Core Chamber (03): tighter bloom eliminates smeared red/cyan glow while depth haze & volumetric beams ground the ForceField orb & red strips
	Area_Core = {
		ClockTime = 0,
		Brightness = 0.32,
		Ambient = Color3.fromRGB(21, 34, 46),
		OutdoorAmbient = Color3.fromRGB(11, 19, 27),
		ColorShiftTop = Color3.fromRGB(22, 42, 60),
		ColorShiftBottom = Color3.fromRGB(15, 29, 43),
		EnvironmentDiffuseScale = 0.45,
		EnvironmentSpecularScale = 1.0,
		ExposureCompensation = 0.0,
		AtmoDensity = 0.56,
		AtmoOffset = 0.0,
		AtmoColor = Color3.fromRGB(32, 54, 68),
		AtmoDecay = Color3.fromRGB(11, 20, 28),
		AtmoHaze = 2.75,
		AtmoGlare = 0.0,
		CCSaturation = -0.30,
		CCContrast = 0.12,
		CCBrightness = 0.021,
		CCTint = Color3.fromRGB(192, 216, 238),
		BloomIntensity = 0.044,
		BloomThreshold = 2.14,
		BloomSize = 9,
		DofEnabled = false,
		DofFocusDistance = 40,
		DofInFocusRadius = 60,
		DofFarIntensity = 0.0,
		IsGameplay = true,
	},
	-- Act 2 standalone fallback (also applied as automatic dread escalation over Area_* profiles)
	Act2 = {
		ClockTime = 0,
		Brightness = 0.25,
		Ambient = Color3.fromRGB(15, 26, 37),
		OutdoorAmbient = Color3.fromRGB(8, 14, 21),
		ColorShiftTop = Color3.fromRGB(20, 34, 50),
		ColorShiftBottom = Color3.fromRGB(13, 24, 36),
		EnvironmentDiffuseScale = 0.35,
		EnvironmentSpecularScale = 1.0,
		ExposureCompensation = -0.05,
		AtmoDensity = 0.62,
		AtmoOffset = 0.0,
		AtmoColor = Color3.fromRGB(28, 44, 60),
		AtmoDecay = Color3.fromRGB(10, 16, 24),
		AtmoHaze = 3.10,
		AtmoGlare = 0.0,
		CCSaturation = -0.36,
		CCContrast = 0.13,
		CCBrightness = 0.018,
		CCTint = Color3.fromRGB(186, 210, 236),
		BloomIntensity = 0.052,
		BloomThreshold = 2.02,
		BloomSize = 11,
		DofEnabled = false,
		DofFocusDistance = 40,
		DofInFocusRadius = 60,
		DofFarIntensity = 0.0,
		IsGameplay = true,
	},
	-- Act 3 Core Breach: escalated emergency crimson dread with readable silhouettes
	Act3 = {
		ClockTime = 0,
		Brightness = 0.34,
		Ambient = Color3.fromRGB(36, 20, 24),
		OutdoorAmbient = Color3.fromRGB(15, 8, 10),
		ColorShiftTop = Color3.fromRGB(30, 14, 18),
		ColorShiftBottom = Color3.fromRGB(20, 9, 12),
		EnvironmentDiffuseScale = 0.44,
		EnvironmentSpecularScale = 1.0,
		ExposureCompensation = 0.01,
		AtmoDensity = 0.58,
		AtmoOffset = 0.0,
		AtmoColor = Color3.fromRGB(58, 20, 24),
		AtmoDecay = Color3.fromRGB(22, 8, 10),
		AtmoHaze = 2.90,
		AtmoGlare = 0.0,
		CCSaturation = -0.22,
		CCContrast = 0.13,
		CCBrightness = 0.018,
		CCTint = Color3.fromRGB(238, 192, 190),
		BloomIntensity = 0.082,
		BloomThreshold = 1.88,
		BloomSize = 14,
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

	local brightness = if escalateAct2 then math.max(0.18, p.Brightness - 0.04) else p.Brightness
	local ambient = if escalateAct2 then p.Ambient:Lerp(Color3.fromRGB(12, 22, 32), 0.22) else p.Ambient
	local outdoorAmbient = if escalateAct2 then p.OutdoorAmbient:Lerp(Color3.fromRGB(6, 12, 18), 0.22) else p.OutdoorAmbient
	local exposure = if escalateAct2 then p.ExposureCompensation - 0.04 else p.ExposureCompensation
	local envDiffuse = if escalateAct2 then math.max(0.20, p.EnvironmentDiffuseScale - 0.06) else p.EnvironmentDiffuseScale

	local atmoDensity = if escalateAct2 then math.min(0.65, p.AtmoDensity + 0.04) else p.AtmoDensity
	local atmoOffset = p.AtmoOffset
	local atmoHaze = if escalateAct2 then math.min(3.35, p.AtmoHaze + 0.25) else p.AtmoHaze
	local atmoColor = if escalateAct2 then p.AtmoColor:Lerp(Color3.fromRGB(24, 40, 56), 0.20) else p.AtmoColor
	local atmoDecay = if escalateAct2 then p.AtmoDecay:Lerp(Color3.fromRGB(8, 14, 22), 0.25) else p.AtmoDecay

	local ccSat = if escalateAct2 then p.CCSaturation - 0.04 else p.CCSaturation
	local ccContrast = if escalateAct2 then p.CCContrast + 0.02 else p.CCContrast
	local ccBrightness = if escalateAct2 then math.max(0.015, p.CCBrightness - 0.003) else p.CCBrightness
	local ccTint = if escalateAct2 then p.CCTint:Lerp(Color3.fromRGB(186, 208, 234), 0.20) else p.CCTint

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
		ColorShift_Top = p.ColorShiftTop,
		ColorShift_Bottom = p.ColorShiftBottom,
		EnvironmentDiffuseScale = envDiffuse,
		EnvironmentSpecularScale = p.EnvironmentSpecularScale,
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
