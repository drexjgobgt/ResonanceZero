--!strict
-- StarterPlayerScripts.RZ_Client.ClientBootstrap
-- Single client entry point (Sprint 4): coordinates Menu, Lobby, Playable Lift Scene,
-- Objective Challenges, Store/Loadout/PhantomScare, Responsive UIScale, Gameplay, Lighting, Audio,
-- Jumpscares, Movement, Flashlight, Tuner, EchoClientController, and HUD.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")

-- Disable the Roblox menu "Reset Character" button: a reset mid-match respawned the player in the lobby while
-- the match state kept running. SetCore errors until the CoreScripts register it, so retry for a while.
task.spawn(function()
	for _ = 1, 120 do
		local ok = pcall(function()
			StarterGui:SetCore("ResetButtonCallback", false)
		end)
		if ok then
			return
		end
		task.wait(0.5)
	end
end)

-- Phones and tablets play in landscape only, following the device sensor (either side up). The
-- HUD, lift console and touch controls are laid out for a wide screen; portrait squeezed them.
-- StarterGui.ScreenOrientation is set to the same value in the place so the first frame is landscape too.
local playerGui = Players.LocalPlayer:WaitForChild("PlayerGui") :: PlayerGui
playerGui.ScreenOrientation = Enum.ScreenOrientation.LandscapeSensor

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")

local AudioController = require(script.Parent:WaitForChild("AudioController"))
local CursorController = require(script.Parent:WaitForChild("CursorController"))
local LightingProfiles = require(script.Parent:WaitForChild("LightingProfiles"))
local JumpscareController = require(script.Parent:WaitForChild("JumpscareController"))
local MovementController = require(script.Parent:WaitForChild("MovementController"))
local FlashlightController = require(script.Parent:WaitForChild("FlashlightController"))
local ChallengeController = require(script.Parent:WaitForChild("ChallengeController"))
local NoiseMeterController = require(script.Parent:WaitForChild("NoiseMeterController"))
local LiftSceneController = require(script.Parent:WaitForChild("LiftSceneController"))
local CutsceneController = require(script.Parent:WaitForChild("CutsceneController"))
local MenuController = require(script.Parent:WaitForChild("MenuController"))
local HudController = require(script.Parent:WaitForChild("HudController"))
local StoreController = require(script.Parent:WaitForChild("StoreController"))
local EchoClientController = require(script.Parent:WaitForChild("EchoClientController"))
local HorrorAtmosphereController = require(script.Parent:WaitForChild("HorrorAtmosphereController"))
local UiScaleController = require(script.Parent:WaitForChild("UiScaleController"))
local SpectateController = require(script.Parent:WaitForChild("SpectateController"))
local QueueController = require(script.Parent:WaitForChild("QueueController"))
local LiftHostController = require(script.Parent:WaitForChild("LiftHostController"))

local localPlayer = Players.LocalPlayer

AudioController.Init()
CursorController.Init()
LightingProfiles.Init()
JumpscareController.Init()
MovementController.Init()
FlashlightController.Init()
ChallengeController.Init()
NoiseMeterController.Init()
LiftSceneController.Init()
CutsceneController.Init()
HudController.Init()
StoreController.Init()
EchoClientController.Init()
HorrorAtmosphereController.Init()
MenuController.Init()
QueueController.Init()
LiftHostController.Init()
UiScaleController.Init()
SpectateController.Init()

local function applyClientViewState()
	local isMatchServer = workspace:GetAttribute("RZ_ServerRole") == "Match"
	local inMenu = (not isMatchServer) and (localPlayer:GetAttribute("InMenu") == true)
	local matchState = tostring(Shared:GetAttribute("MatchState") or "Lobby")
	local inMatch = localPlayer:GetAttribute("InMatch") == true

	if inMenu then
		ChallengeController.Close(false)
		MenuController.SetActive(true)
		HudController.SetMode("Menu")
		MovementController.SetEnabled(false)
		FlashlightController.SetActive(false)
		AudioController.SetLockerMuffle(false)
		EchoClientController.ResetEffects()
		CursorController.SetUnlockReason("Menu", true)
		CursorController.SetUnlockReason("Ending", false)
		CursorController.SetUnlockReason("Lobby", false)
		CursorController.SetUnlockReason("Spectating", false)
		CursorController.SetFirstPersonMatch(false, false)
		return
	end

	MenuController.SetActive(false)
	CursorController.SetUnlockReason("Menu", false)

	if matchState == "Ending" and localPlayer:GetAttribute("InEndingScreen") == true then
		ChallengeController.Close(false)
		StoreController.Close()
		HudController.SetMode("Ending")
		MovementController.SetEnabled(false)
		FlashlightController.SetActive(false)
		AudioController.SetLockerMuffle(false)
		EchoClientController.ResetEffects()
		LightingProfiles.Apply("Lobby", false)
		AudioController.SetZoneAmbience("Lobby")
		CursorController.SetUnlockReason("Ending", true)
		CursorController.SetUnlockReason("Lobby", false)
		CursorController.SetUnlockReason("Spectating", false)
		CursorController.SetFirstPersonMatch(false, false)
	elseif matchState == "Descending" and inMatch then
		-- Playable 28-30s Opening Lift Scene: players can still move, look around, and use flashlight!
		ChallengeController.Close(false)
		StoreController.Close()
		HudController.SetMode("Descending")
		MovementController.SetEnabled(true)
		FlashlightController.SetActive(true)
		AudioController.SetLockerMuffle(false)
		LightingProfiles.Apply("Map", false)
		AudioController.SetZoneAmbience("Descending")
		CursorController.SetUnlockReason("Ending", false)
		CursorController.SetUnlockReason("Lobby", false)
		CursorController.SetUnlockReason("Spectating", false)
		CursorController.SetFirstPersonMatch(true, false)
	elseif (matchState == "Act1" or matchState == "Act2" or matchState == "Act3") and inMatch then
		local inCutscene = CutsceneController.IsPlaying()
		local isSpec = localPlayer:GetAttribute("Spectating") == true
		local isAlive = localPlayer:GetAttribute("Alive") == true
		local isHidden = localPlayer:GetAttribute("Hidden") == true
		HudController.SetMode(if inCutscene then "Cutscene" else "Gameplay")
		MovementController.SetEnabled(not ChallengeController.IsOpen() and not inCutscene and not isSpec)
		FlashlightController.SetActive(not inCutscene and not isSpec)
		if matchState == "Act3" then
			LightingProfiles.Apply("Act3", false)
			AudioController.SetZoneAmbience("Act3")
		else
			LightingProfiles.Apply("Map", false)
			AudioController.SetZoneAmbience("Map")
		end
		CursorController.SetUnlockReason("Ending", false)
		CursorController.SetUnlockReason("Lobby", false)
		CursorController.SetUnlockReason("Spectating", isSpec)
		if isSpec or inCutscene then
			CursorController.SetFirstPersonMatch(false, false)
		else
			if not ChallengeController.IsOpen() then
				StoreController.Close()
			end
			CursorController.SetFirstPersonMatch(true, isAlive and not isHidden)
		end
	else
		ChallengeController.Close(false)
		HudController.SetMode("Lobby")
		MovementController.SetEnabled(true)
		FlashlightController.SetActive(true)
		FlashlightController.ResetBattery()
		AudioController.SetLockerMuffle(false)
		EchoClientController.ResetEffects()
		LightingProfiles.Apply("Lobby", false)
		AudioController.SetZoneAmbience("Lobby")
		CursorController.SetUnlockReason("Ending", false)
		CursorController.SetUnlockReason("Lobby", true)
		CursorController.SetUnlockReason("Spectating", false)
		CursorController.SetFirstPersonMatch(false, false)
	end
end

JumpscareController.SetPhantomCaptionCallback(function(msg: string)
	HudController.ShowRadioCaption(msg, 7.0)
end)
JumpscareController.SetHorrorCallbacks(
	function(fearDelta: number)
		HorrorAtmosphereController.AddFearSpike(fearDelta)
	end,
	function(dur: number, fakeText: string)
		NoiseMeterController.TriggerHudGlitch(dur, fakeText)
		HudController.ShowRadioCaption("[ANOMALY] " .. fakeText, dur, true)
	end
)

LiftSceneController.SetCallbacks(
	function(subtitle: string, dur: number)
		HudController.ShowRadioCaption(subtitle, dur, true)
	end,
	function(dur: number)
		NoiseMeterController.FlashNoiseTeaser(dur)
	end
)

CutsceneController.SetCallbacks(
	function(playing: boolean)
		if playing and ChallengeController.IsOpen() then
			ChallengeController.Close(false)
		end
		if playing then
			StoreController.Close()
		end
		applyClientViewState()
	end,
	function(subtitle: string, dur: number)
		HudController.ShowRadioCaption(subtitle, dur, true)
	end
)

local function syncCameraShake()
	-- Comfort rule: camera shake is permanently disabled
	JumpscareController.SetCameraShake(false)
	LiftSceneController.SetCameraShake(false)
end

ChallengeController.SetCallbacks(
	function(_opened: boolean)
		applyClientViewState()
	end,
	function()
		MovementController.TriggerNoiseLure(true)
	end,
	function(msg: string, dur: number)
		HudController.ShowRadioCaption(msg, dur)
	end,
	function(hintText: string)
		HudController.SetObjectiveStepHint(hintText)
	end,
	function(stationId: string?, pattern: { string }?, doorOpened: boolean?)
		if stationId and pattern and #pattern > 0 then
			HudController.SetRoutingCode(stationId, pattern)
		else
			HudController.ClearRoutingCode(doorOpened == true)
		end
	end
)

MenuController.SetCallbacks(
	function(settings)
		MovementController.SetReducedMotion(settings.ReduceFlashing)
		FlashlightController.SetReduceFlashing(settings.ReduceFlashing)
		NoiseMeterController.SetReduceFlashing(settings.ReduceFlashing)
		HudController.SetReduceFlashing(settings.ReduceFlashing)
		JumpscareController.SetReduceFlashing(settings.ReduceFlashing)
		EchoClientController.SetReduceFlashing(settings.ReduceFlashing)
		HorrorAtmosphereController.SetReduceFlashing(settings.ReduceFlashing)
		LiftSceneController.SetReduceFlashing(settings.ReduceFlashing)
		syncCameraShake()
	end,
	function()
		StoreController.Close()
		MenuController.SetActive(false)
		HudController.SetMode("Lobby")
	end,
	function(title: string, transcript: string)
		HudController.ShowTypewriterCaption(title, transcript, 8.5)
	end,
	function()
		StoreController.Open("STORE")
	end
)

MovementController.SetCallbacks(
	function(staminaNorm: number)
		HudController.UpdateStamina(staminaNorm)
	end,
	function(cooldownSec: number)
		HudController.UpdateLureCooldown(cooldownSec)
	end
)

FlashlightController.SetCallback(function(isOn: boolean, battery: number)
	HudController.UpdateFlashlight(isOn, battery)
end)

HudController.SetCallbacks(
	function()
		StoreController.Close()
		MenuController.SetActive(true)
	end,
	function(code: string, isPub: boolean, diff: string)
		MenuController.SyncSquadInfo(code, isPub, diff)
	end,
	function(distort: number, proximity: number, distStuds: number, mimicDist: number?)
		NoiseMeterController.SetDistortion(distort, proximity, distStuds)
		NoiseMeterController.SetMimicDistance(mimicDist or 999)
		ChallengeController.SetEchoDistance(distStuds)
	end,
	function()
		FlashlightController.Toggle()
	end,
	function()
		NoiseMeterController.TriggerPing()
	end,
	function()
		MovementController.TriggerNoiseLure(true)
	end,
	function(tab)
		StoreController.Open(tab)
	end
)

Shared:GetAttributeChangedSignal("MatchState"):Connect(applyClientViewState)
workspace:GetAttributeChangedSignal("RZ_ServerRole"):Connect(applyClientViewState)
localPlayer:GetAttributeChangedSignal("InMenu"):Connect(applyClientViewState)
-- Match server only: the trip back to the lobby failed and is being retried
localPlayer:GetAttributeChangedSignal("RZ_ReturnNoticeCount"):Connect(function()
	local text = localPlayer:GetAttribute("RZ_ReturnNotice")
	if typeof(text) == "string" and text ~= "" then
		HudController.ShowRadioCaption(text, 5)
	end
end)
localPlayer:GetAttributeChangedSignal("InMatch"):Connect(applyClientViewState)
localPlayer:GetAttributeChangedSignal("InEndingScreen"):Connect(applyClientViewState)
localPlayer:GetAttributeChangedSignal("Spectating"):Connect(applyClientViewState)
localPlayer:GetAttributeChangedSignal("Alive"):Connect(applyClientViewState)
localPlayer:GetAttributeChangedSignal("Hidden"):Connect(function()
	AudioController.SetLockerMuffle(localPlayer:GetAttribute("Hidden") == true)
	applyClientViewState()
end)
localPlayer:GetAttributeChangedSignal("CameraShake"):Connect(syncCameraShake)
syncCameraShake()

local lifeLostRemote = ReplicatedStorage:WaitForChild("RZ_Remotes"):WaitForChild("LifeLost", 10)
if lifeLostRemote and lifeLostRemote:IsA("RemoteEvent") then
	lifeLostRemote.OnClientEvent:Connect(function()
		if ChallengeController.IsOpen() then
			ChallengeController.Close(false)
		end
	end)
end

applyClientViewState()
print("[Resonance Zero] ClientBootstrap (Sprint 4) initialized cleanly.")
