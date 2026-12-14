--!strict
-- StarterPlayerScripts.RZ_Client.UiScaleController
-- Applies one clamped responsive UIScale per interactive ScreenGui so layouts fit cleanly
-- across 1920x1080, 1366x768, 1280x720, 1024x768 (tablet), and 844x390 (phone landscape)
-- without collapsing, overlapping, or shrinking text below ~14px / touch targets below 44px.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

local Shared = ReplicatedStorage:WaitForChild("RZ_Shared")
local UiTheme = require(Shared:WaitForChild("UiTheme"))

local UiScaleController = {}

type ScaleSpec = {
	baseW: number,
	baseH: number,
	minScale: number,
	maxScale: number,
	touchMinScale: number?,
}

local localPlayer = Players.LocalPlayer
local camViewportConn: RBXScriptConnection? = nil

local MANAGED_GUIS: { [string]: ScaleSpec } = {
	MainMenuGui = { baseW = 1280, baseH = 720, minScale = 0.64, maxScale = 1.15, touchMinScale = 0.64 },
	LobbyGui = { baseW = 1280, baseH = 720, minScale = 0.60, maxScale = 1.12, touchMinScale = 0.64 },
	GameplayHudGui = { baseW = 1280, baseH = 720, minScale = 0.56, maxScale = 1.12 },
	StoreGui = { baseW = 1280, baseH = 720, minScale = 0.64, maxScale = 1.10, touchMinScale = 0.64 },
	EndScreenGui = { baseW = 1280, baseH = 720, minScale = 0.58, maxScale = 1.12 },
	ChallengeGui = { baseW = 1280, baseH = 720, minScale = 0.58, maxScale = 1.12 },
	RZ_SpectateGui = { baseW = 1280, baseH = 720, minScale = 0.56, maxScale = 1.12 },
	RZ_SubtitleGui = { baseW = 1280, baseH = 720, minScale = 0.56, maxScale = 1.12 },
	RZ_QueueGui = { baseW = 1280, baseH = 720, minScale = 0.60, maxScale = 1.12, touchMinScale = 0.64 },
	RZ_LiftOverlayGui = { baseW = 1280, baseH = 720, minScale = 0.60, maxScale = 1.12, touchMinScale = 0.64 },
}

local function ensureGuiScale(gui: ScreenGui, spec: ScaleSpec, vp: Vector2, isTouch: boolean)
	local scaleObj = gui:FindFirstChild("RZ_DeviceScale")
	if not (scaleObj and scaleObj:IsA("UIScale")) then
		-- Avoid duplicate UIScales directly under the ScreenGui
		for _, c in ipairs(gui:GetChildren()) do
			if c:IsA("UIScale") then c:Destroy() end
		end
		scaleObj = Instance.new("UIScale")
		scaleObj.Name = "RZ_DeviceScale"
		scaleObj.Parent = gui
	end

	local sx = vp.X / spec.baseW
	local sy = vp.Y / spec.baseH
	local floorScale = if isTouch and spec.touchMinScale ~= nil then spec.touchMinScale else spec.minScale
	local chosen = math.clamp(math.min(sx, sy), floorScale, spec.maxScale)
	local uiScale = scaleObj :: UIScale
	uiScale.Scale = chosen
end

function UiScaleController.RefreshAll()
	local cam = workspace.CurrentCamera
	local vp = if cam then cam.ViewportSize else Vector2.new(1280, 720)
	if vp.X <= 1 or vp.Y <= 1 then return end

	local pg = localPlayer:FindFirstChild("PlayerGui")
	if not pg then return end

	local isTouch = (UiTheme.GetPreferredInput() == "Touch")

	for guiName, spec in pairs(MANAGED_GUIS) do
		local gui = pg:FindFirstChild(guiName)
		if gui and gui:IsA("ScreenGui") then
			ensureGuiScale(gui, spec, vp, isTouch)
		end
	end
end

function UiScaleController.Init()
	local pg = localPlayer:WaitForChild("PlayerGui")
	pg.ChildAdded:Connect(function(child)
		if child:IsA("ScreenGui") and MANAGED_GUIS[child.Name] then
			task.defer(UiScaleController.RefreshAll)
		end
	end)

	local function bindCamera(cam: Camera?)
		if camViewportConn then
			camViewportConn:Disconnect()
			camViewportConn = nil
		end
		if not cam then return end
		camViewportConn = cam:GetPropertyChangedSignal("ViewportSize"):Connect(UiScaleController.RefreshAll)
		UiScaleController.RefreshAll()
	end

	workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
		bindCamera(workspace.CurrentCamera)
	end)
	UiTheme.OnPreferredInputChanged(function()
		UiScaleController.RefreshAll()
	end, false)
	bindCamera(workspace.CurrentCamera)
	task.delay(0.4, UiScaleController.RefreshAll)
end

return UiScaleController
