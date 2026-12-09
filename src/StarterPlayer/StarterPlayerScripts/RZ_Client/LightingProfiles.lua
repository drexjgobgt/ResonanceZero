--!strict
-- StarterPlayerScripts.RZ_Client.LightingProfiles
-- Zone-based client Lighting, Atmosphere, ColorCorrection, and Bloom transitions (flash-free)

local Lighting = game:GetService("Lighting")
local TweenService = game:GetService("TweenService")

local LightingProfiles = {}

local graphicsLow = false
local activeProfile = "Menu"
local activeTweens: { Tween } = {}

local PROFILES = {
	Menu = {
		ClockTime = 0,
		Brightness = 0.95,
		Ambient = Color3.fromRGB(54, 66, 78),
		OutdoorAmbient = Color3.fromRGB(18, 24, 32),
		ExposureCompensation = 0.14,
		AtmoDensity = 0.28,
		AtmoColor = Color3.fromRGB(54, 74, 82),
		AtmoHaze = 0.35,
		CCSaturation = -0.22,
		CCContrast = 0.14,
		CCBrightness = 0.0,
		CCTint = Color3.fromRGB(205, 232, 242),
		BloomIntensity = 0.26,
	},
	Lobby = {
		ClockTime = 14,
		Brightness = 0.65,
		Ambient = Color3.fromRGB(52, 60, 72),
		OutdoorAmbient = Color3.fromRGB(36, 44, 54),
		ExposureCompensation = -0.30,
		AtmoDensity = 0.12,
		AtmoColor = Color3.fromRGB(130, 160, 180),
		AtmoHaze = 0.12,
		CCSaturation = -0.08,
		CCContrast = 0.06,
		CCBrightness = 0.0,
		CCTint = Color3.fromRGB(228, 238, 245),
		BloomIntensity = 0.16,
	},
	Map = {
		ClockTime = 0,
		Brightness = 0.30,
		Ambient = Color3.fromRGB(16, 20, 25),
		OutdoorAmbient = Color3.fromRGB(4, 6, 9),
		ExposureCompensation = -0.14,
		AtmoDensity = 0.44,
		AtmoColor = Color3.fromRGB(22, 32, 36),
		AtmoHaze = 0.72,
		CCSaturation = -0.36,
		CCContrast = 0.24,
		CCBrightness = -0.04,
		CCTint = Color3.fromRGB(198, 222, 230),
		BloomIntensity = 0.28,
	},
	Area_Hub = {
		ClockTime = 0,
		Brightness = 0.32,
		Ambient = Color3.fromRGB(17, 22, 27),
		OutdoorAmbient = Color3.fromRGB(5, 7, 10),
		ExposureCompensation = -0.12,
		AtmoDensity = 0.42,
		AtmoColor = Color3.fromRGB(24, 36, 42),
		AtmoHaze = 0.68,
		CCSaturation = -0.34,
		CCContrast = 0.22,
		CCBrightness = -0.04,
		CCTint = Color3.fromRGB(202, 224, 232),
		BloomIntensity = 0.26,
	},
	Area_Engine = {
		ClockTime = 0,
		Brightness = 0.26,
		Ambient = Color3.fromRGB(22, 16, 12),
		OutdoorAmbient = Color3.fromRGB(6, 4, 3),
		ExposureCompensation = -0.18,
		AtmoDensity = 0.48,
		AtmoColor = Color3.fromRGB(36, 26, 18),
		AtmoHaze = 0.78,
		CCSaturation = -0.32,
		CCContrast = 0.26,
		CCBrightness = -0.05,
		CCTint = Color3.fromRGB(226, 208, 190),
		BloomIntensity = 0.30,
	},
	Area_Sonar = {
		ClockTime = 0,
		Brightness = 0.26,
		Ambient = Color3.fromRGB(10, 22, 24),
		OutdoorAmbient = Color3.fromRGB(3, 8, 10),
		ExposureCompensation = -0.16,
		AtmoDensity = 0.46,
		AtmoColor = Color3.fromRGB(16, 38, 42),
		AtmoHaze = 0.76,
		CCSaturation = -0.38,
		CCContrast = 0.26,
		CCBrightness = -0.05,
		CCTint = Color3.fromRGB(186, 226, 232),
		BloomIntensity = 0.32,
	},
	Area_Archive = {
		ClockTime = 0,
		Brightness = 0.24,
		Ambient = Color3.fromRGB(19, 18, 15),
		OutdoorAmbient = Color3.fromRGB(5, 5, 4),
		ExposureCompensation = -0.20,
		AtmoDensity = 0.50,
		AtmoColor = Color3.fromRGB(30, 28, 24),
		AtmoHaze = 0.80,
		CCSaturation = -0.44,
		CCContrast = 0.28,
		CCBrightness = -0.05,
		CCTint = Color3.fromRGB(216, 212, 198),
		BloomIntensity = 0.24,
	},
	Area_Core = {
		ClockTime = 0,
		Brightness = 0.25,
		Ambient = Color3.fromRGB(28, 11, 12),
		OutdoorAmbient = Color3.fromRGB(8, 2, 3),
		ExposureCompensation = -0.18,
		AtmoDensity = 0.48,
		AtmoColor = Color3.fromRGB(48, 16, 18),
		AtmoHaze = 0.78,
		CCSaturation = -0.30,
		CCContrast = 0.28,
		CCBrightness = -0.05,
		CCTint = Color3.fromRGB(238, 188, 184),
		BloomIntensity = 0.36,
	},
	Act3 = {
		ClockTime = 0,
		Brightness = 0.32,
		Ambient = Color3.fromRGB(44, 14, 15),
		OutdoorAmbient = Color3.fromRGB(12, 3, 4),
		ExposureCompensation = -0.10,
		AtmoDensity = 0.46,
		AtmoColor = Color3.fromRGB(74, 22, 24),
		AtmoHaze = 0.74,
		CCSaturation = -0.24,
		CCContrast = 0.30,
		CCBrightness = -0.04,
		CCTint = Color3.fromRGB(248, 174, 168),
		BloomIntensity = 0.40,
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

function LightingProfiles.Apply(profileName: string, instant: boolean?)
	local p = PROFILES[profileName] or PROFILES.Map
	activeProfile = profileName
	cancelTweens()

	-- Snap ClockTime directly & keep SunRays disabled indoors so transitioning Menu->Lobby never sweeps sunrise glare
	Lighting.ClockTime = p.ClockTime
	local sunRays = Lighting:FindFirstChildOfClass("SunRaysEffect")
	if sunRays then
		sunRays.Enabled = false
	end

	local dur = if instant then 0.05 else 0.55
	local ti = TweenInfo.new(dur, Enum.EasingStyle.Sine, Enum.EasingDirection.Out)

	playTween(Lighting, ti, {
		Brightness = p.Brightness,
		Ambient = p.Ambient,
		OutdoorAmbient = p.OutdoorAmbient,
		ExposureCompensation = p.ExposureCompensation,
	})

	local atmo = Lighting:FindFirstChildOfClass("Atmosphere")
	if atmo then
		playTween(atmo, ti, {
			Density = if graphicsLow then p.AtmoDensity * 0.65 else p.AtmoDensity,
			Color = p.AtmoColor,
			Haze = if graphicsLow then p.AtmoHaze * 0.5 else p.AtmoHaze,
		})
	end

	local cc = Lighting:FindFirstChild("RZ_ColorCorrection")
	if cc and cc:IsA("ColorCorrectionEffect") then
		playTween(cc, ti, {
			Saturation = p.CCSaturation,
			Contrast = p.CCContrast,
			Brightness = p.CCBrightness,
			TintColor = p.CCTint,
		})
	end

	local bloom = Lighting:FindFirstChildOfClass("BloomEffect")
	if bloom then
		bloom.Enabled = not graphicsLow
		if not graphicsLow then
			playTween(bloom, ti, {
				Intensity = p.BloomIntensity,
			})
		end
	end
end

function LightingProfiles.SetGraphicsLow(enabled: boolean)
	graphicsLow = enabled
	Lighting.GlobalShadows = not enabled
	LightingProfiles.Apply(activeProfile, true)
end

function LightingProfiles.IsGraphicsLow(): boolean
	return graphicsLow
end

function LightingProfiles.Init()
	LightingProfiles.Apply("Menu", true)
end

return LightingProfiles
