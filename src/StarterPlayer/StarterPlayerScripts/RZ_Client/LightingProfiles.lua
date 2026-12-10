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
		BloomIntensity = 0.10,
	},
	Lobby = {
		ClockTime = 14,
		Brightness = 0.9,
		Ambient = Color3.fromRGB(78, 88, 102),
		OutdoorAmbient = Color3.fromRGB(52, 60, 72),
		ExposureCompensation = 0.12,
		AtmoDensity = 0.12,
		AtmoColor = Color3.fromRGB(130, 160, 180),
		AtmoHaze = 0.12,
		CCSaturation = -0.08,
		CCContrast = 0.06,
		CCBrightness = 0.0,
		CCTint = Color3.fromRGB(228, 238, 245),
		BloomIntensity = 0.06,
	},
	Map = {
		ClockTime = 0,
		Brightness = 0.48,
		Ambient = Color3.fromRGB(36, 42, 48),
		OutdoorAmbient = Color3.fromRGB(14, 18, 22),
		ExposureCompensation = 0.06,
		AtmoDensity = 0.34,
		AtmoColor = Color3.fromRGB(26, 36, 42),
		AtmoHaze = 0.54,
		CCSaturation = -0.24,
		CCContrast = 0.16,
		CCBrightness = 0.01,
		CCTint = Color3.fromRGB(206, 224, 232),
		BloomIntensity = 0.09,
	},
	Area_Hub = {
		ClockTime = 0,
		Brightness = 0.50,
		Ambient = Color3.fromRGB(38, 44, 50),
		OutdoorAmbient = Color3.fromRGB(16, 20, 24),
		ExposureCompensation = 0.08,
		AtmoDensity = 0.32,
		AtmoColor = Color3.fromRGB(28, 40, 46),
		AtmoHaze = 0.50,
		CCSaturation = -0.22,
		CCContrast = 0.15,
		CCBrightness = 0.01,
		CCTint = Color3.fromRGB(210, 226, 234),
		BloomIntensity = 0.09,
	},
	Area_Engine = {
		ClockTime = 0,
		Brightness = 0.46,
		Ambient = Color3.fromRGB(44, 36, 30),
		OutdoorAmbient = Color3.fromRGB(16, 13, 10),
		ExposureCompensation = 0.05,
		AtmoDensity = 0.35,
		AtmoColor = Color3.fromRGB(42, 32, 24),
		AtmoHaze = 0.56,
		CCSaturation = -0.22,
		CCContrast = 0.17,
		CCBrightness = 0.0,
		CCTint = Color3.fromRGB(228, 214, 200),
		BloomIntensity = 0.10,
	},
	Area_Sonar = {
		ClockTime = 0,
		Brightness = 0.46,
		Ambient = Color3.fromRGB(28, 44, 48),
		OutdoorAmbient = Color3.fromRGB(12, 20, 24),
		ExposureCompensation = 0.05,
		AtmoDensity = 0.34,
		AtmoColor = Color3.fromRGB(22, 42, 48),
		AtmoHaze = 0.54,
		CCSaturation = -0.26,
		CCContrast = 0.17,
		CCBrightness = 0.0,
		CCTint = Color3.fromRGB(198, 228, 234),
		BloomIntensity = 0.10,
	},
	Area_Archive = {
		ClockTime = 0,
		Brightness = 0.44,
		Ambient = Color3.fromRGB(40, 38, 34),
		OutdoorAmbient = Color3.fromRGB(15, 14, 12),
		ExposureCompensation = 0.04,
		AtmoDensity = 0.36,
		AtmoColor = Color3.fromRGB(36, 34, 30),
		AtmoHaze = 0.58,
		CCSaturation = -0.28,
		CCContrast = 0.18,
		CCBrightness = 0.0,
		CCTint = Color3.fromRGB(220, 216, 204),
		BloomIntensity = 0.08,
	},
	Area_Core = {
		ClockTime = 0,
		Brightness = 0.46,
		Ambient = Color3.fromRGB(48, 26, 28),
		OutdoorAmbient = Color3.fromRGB(18, 10, 11),
		ExposureCompensation = 0.05,
		AtmoDensity = 0.35,
		AtmoColor = Color3.fromRGB(54, 22, 24),
		AtmoHaze = 0.56,
		CCSaturation = -0.22,
		CCContrast = 0.18,
		CCBrightness = 0.0,
		CCTint = Color3.fromRGB(238, 198, 194),
		BloomIntensity = 0.11,
	},
	Act3 = {
		ClockTime = 0,
		Brightness = 0.50,
		Ambient = Color3.fromRGB(58, 28, 30),
		OutdoorAmbient = Color3.fromRGB(22, 10, 12),
		ExposureCompensation = 0.08,
		AtmoDensity = 0.34,
		AtmoColor = Color3.fromRGB(74, 26, 28),
		AtmoHaze = 0.54,
		CCSaturation = -0.20,
		CCContrast = 0.20,
		CCBrightness = 0.0,
		CCTint = Color3.fromRGB(246, 186, 180),
		BloomIntensity = 0.12,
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
		-- Soft bloom: only genuinely bright sources glow (Neon strips/signs no longer flare)
		bloom.Threshold = 1.7
		bloom.Size = 14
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
