--!strict
-- StarterPlayerScripts.RZ_Client.FlashlightController
-- Flashlight toggle [F], battery drain/regen, low-battery flicker (respects ReduceFlashing),
-- supports held cosmetic flashlight Handle.Lens SpotLight with Head fallback.

local ContextActionService = game:GetService("ContextActionService")
local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local Config = require(Shared:WaitForChild("Config"))
local Remotes = ReplicatedStorage:WaitForChild("RZ_Remotes")
local FlashlightToggleRemote = Remotes:WaitForChild("FlashlightToggle") :: RemoteEvent

local AudioController = require(script.Parent:WaitForChild("AudioController"))

local FlashlightController = {}

local localPlayer = Players.LocalPlayer
local enabled = false
local isOn = false
local battery = Config.FlashlightMaxBattery
local reduceFlashing = false
local flickerTimer = 0
local onChangedCb: ((boolean, number) -> ())? = nil

function FlashlightController.SetReduceFlashing(val: boolean)
	reduceFlashing = val
end

function FlashlightController.SetCallback(cb: (boolean, number) -> ())
	onChangedCb = cb
end

function FlashlightController.ResetBattery()
	battery = Config.FlashlightMaxBattery
	if onChangedCb then
		onChangedCb(isOn, battery)
	end
end

function FlashlightController.SetActive(active: boolean)
	enabled = active
	if not active and isOn then
		isOn = false
		FlashlightToggleRemote:FireServer(false)
		if onChangedCb then onChangedCb(isOn, battery) end
	end
end

function FlashlightController.Toggle()
	if not enabled then return end
	if not isOn and battery <= 1 then
		AudioController.PlayUiError()
		return
	end
	isOn = not isOn
	AudioController.PlayOneShot("FlashlightClick", if isOn then 1.32 else 1.05, 0.85)
	FlashlightToggleRemote:FireServer(isOn)
	if onChangedCb then
		onChangedCb(isOn, battery)
	end
end

-- Local-only soft spill light so nearby walls/floor read clearly while the beam is on (not replicated)
local fillLight: PointLight? = nil
local function updateFillLight(spot: SpotLight?, on: boolean)
	local char = localPlayer.Character
	local head = if char then char:FindFirstChild("Head") else nil
	if not (head and head:IsA("BasePart")) then return end
	if not (fillLight and fillLight.Parent == head) then
		local existing = head:FindFirstChild("RZ_FlashlightFill")
		if existing and existing:IsA("PointLight") then
			fillLight = existing
		else
			local pl = Instance.new("PointLight")
			pl.Name = "RZ_FlashlightFill"
			pl.Shadows = false
			pl.Range = Config.FlashlightFillRange
			pl.Brightness = Config.FlashlightFillBrightness
			pl.Enabled = false
			pl.Parent = head
			fillLight = pl
		end
	end
	local fl = fillLight :: PointLight
	fl.Enabled = on and spot ~= nil
	if spot then
		fl.Color = spot.Color
	end
end

local function findActiveSpotLight(char: Model?): SpotLight?
	if not char then return nil end
	local held = char:FindFirstChild("RZ_EquippedFlashlight")
	if held then
		local spot = held:FindFirstChild("RZ_Flashlight", true)
		if spot and spot:IsA("SpotLight") then
			return spot
		end
	end
	local head = char:FindFirstChild("Head")
	local fallback = if head then head:FindFirstChild("RZ_Flashlight") else nil
	if fallback and fallback:IsA("SpotLight") then
		return fallback
	end
	return nil
end

function FlashlightController.Init()
	ContextActionService:BindAction("RZ_Flashlight", function(_, inputState)
		if not enabled then return Enum.ContextActionResult.Pass end
		if inputState == Enum.UserInputState.Begin then
			FlashlightController.Toggle()
		end
		return Enum.ContextActionResult.Sink
	end, true, Enum.KeyCode.F, Enum.KeyCode.ButtonY)
	ContextActionService:SetTitle("RZ_Flashlight", "LIGHT")
	ContextActionService:SetPosition("RZ_Flashlight", UDim2.new(1, -85, 1, -66))

	task.spawn(function()
		local dt = 0.15
		while true do
			task.wait(dt)
			if not enabled then continue end

			if isOn then
				battery = math.max(0, battery - Config.FlashlightDrainPerSec * dt)
				if battery <= 0 then
					isOn = false
					FlashlightToggleRemote:FireServer(false)
					AudioController.PlayUiError()
				end
			else
				battery = math.min(Config.FlashlightMaxBattery, battery + Config.FlashlightRegenPerSec * dt)
			end

			local spot = findActiveSpotLight(localPlayer.Character)
			updateFillLight(spot, isOn)
			if spot and isOn then
				if battery < Config.FlashlightFlickerThreshold then
					if reduceFlashing then
						spot.Brightness = Config.FlashlightBrightness * math.clamp(battery / Config.FlashlightFlickerThreshold, 0.25, 1)
					else
						flickerTimer += dt
						if flickerTimer >= 0.3 then
							flickerTimer = 0
							spot.Brightness = if math.random() < 0.35 then Config.FlashlightBrightness * 0.2 else Config.FlashlightBrightness * 0.85
						end
					end
				else
					spot.Brightness = Config.FlashlightBrightness
				end
			end

			if fillLight and spot and isOn then
				fillLight.Brightness = Config.FlashlightFillBrightness * (spot.Brightness / Config.FlashlightBrightness)
			end

			if onChangedCb then
				onChangedCb(isOn, battery)
			end
		end
	end)
end

return FlashlightController
