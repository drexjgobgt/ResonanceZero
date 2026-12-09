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
		Brightness = 0.7,
		Ambient = Color3.fromRGB(36, 42, 48),
		OutdoorAmbient = Color3.fromRGB(10, 12, 16),
		ExposureCompensation = 0.02,
		AtmoDensity = 0.32,
		AtmoColor = Color3.fromRGB(44, 58, 58),
		AtmoHaze = 0.45,
		CCSaturation = -0.28,
		CCContrast = 0.14,
		CCBrightness = -0.02,
		CCTint = Color3.fromRGB(210, 228, 232),
		BloomIntensity = 0.24,
	},
	Act3 = {
		ClockTime = 0,
		Brightness = 0.78,
		Ambient = Color3.fromRGB(64, 28, 30),
		OutdoorAmbient = Color3.fromRGB(18, 6, 6),
		ExposureCompensation = 0.05,
		AtmoDensity = 0.36,
		AtmoColor = Color3.fromRGB(82, 34, 34),
		AtmoHaze = 0.5,
		CCSaturation = -0.18,
		CCContrast = 0.2,
		CCBrightness = -0.02,
		CCTint = Color3.fromRGB(245, 185, 180),
		BloomIntensity = 0.32,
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
