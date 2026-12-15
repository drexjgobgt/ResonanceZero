--!strict
-- StarterPlayerScripts.RZ_Client.UiScaleController
-- Applies one clamped responsive UIScale per interactive ScreenGui so layouts fit cleanly
-- across 1920x1080, 1366x768, 1280x720, 1024x768 (tablet), and 705x338 (smallest phone, landscape).
-- Touch devices: the 1280x720 design is never scaled below TOUCH_MIN_SCALE, so a 44-unit button
-- stays ~38 px and a phone screen keeps tappable controls; a text floor then lifts any label that
-- would still render under TOUCH_MIN_TEXT px. Desktop and console keep the design sizes untouched.

local GuiService = game:GetService("GuiService")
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
	touchFloor: number?, -- replaces the shared touch floor for this gui
}

local localPlayer = Players.LocalPlayer
local camViewportConn: RBXScriptConnection? = nil

-- Phone landscape usable height is ~280 px after the top bar, so fitting the full 1280x720 canvas
-- would need ~0.4: unreadable. 0.86 keeps 44-unit buttons near 38 px; screens that are too tall at
-- this scale scroll or fold on touch instead of shrinking.
local TOUCH_MIN_SCALE = 0.86
local TOUCH_MIN_TEXT = 12 -- rendered px; 12 is the smallest label size that stays legible on a phone
local GAMEPAD_MAX_SCALE = 1.35 -- 1080p console TVs have 1.5x canvas headroom (1920/1280, 1080/720); 1.35 lifts couch legibility without overflowing 1280x720 layouts
local BASE_TEXT_ATTR = "RZ_BaseTextSize"
local currentTouch = false
local currentGamepad = false
local textFloorGuis: { [ScreenGui]: { RBXScriptConnection } } = {}

local MANAGED_GUIS: { [string]: ScaleSpec } = {
	MainMenuGui = { baseW = 1280, baseH = 720, minScale = 0.64, maxScale = 1.15, touchMinScale = 0.64 },
	LobbyGui = { baseW = 1280, baseH = 720, minScale = 0.60, maxScale = 1.12, touchMinScale = 0.64 },
	-- In-match HUD and subtitles sit over the view all match, so phones use a lighter 0.72 floor;
	-- hotbar slots stay 46 px and the 12 px text floor still applies.
	GameplayHudGui = { baseW = 1280, baseH = 720, minScale = 0.56, maxScale = 1.12, touchFloor = 0.72 },
	StoreGui = { baseW = 1280, baseH = 720, minScale = 0.64, maxScale = 1.10, touchMinScale = 0.64 },
	EndScreenGui = { baseW = 1280, baseH = 720, minScale = 0.58, maxScale = 1.12 },
	ChallengeGui = { baseW = 1280, baseH = 720, minScale = 0.58, maxScale = 1.12 },
	RZ_SpectateGui = { baseW = 1280, baseH = 720, minScale = 0.56, maxScale = 1.12 },
	RZ_SubtitleGui = { baseW = 1280, baseH = 720, minScale = 0.56, maxScale = 1.12, touchFloor = 0.72 },
	RZ_LiftHostGui = { baseW = 1280, baseH = 720, minScale = 0.60, maxScale = 1.12, touchMinScale = 0.64 },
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
	local floorScale = if isTouch
		then (spec.touchFloor or math.max(spec.touchMinScale or 0, TOUCH_MIN_SCALE))
		else spec.minScale
	local ceilScale = if currentGamepad then math.max(spec.maxScale, GAMEPAD_MAX_SCALE) else spec.maxScale
	local chosen = math.clamp(math.min(sx, sy), floorScale, ceilScale)
	local uiScale = scaleObj :: UIScale
	uiScale.Scale = chosen
end

-- === Touch text floor ===
-- Each text object keeps its designed size in an attribute; on touch the rendered size
-- (TextSize x UIScale) is lifted to TOUCH_MIN_TEXT. Code that restyles a label later just writes
-- TextSize again: the change handler records it as the new design size and re-applies the floor.

local applyingFloor = false

local function floorText(obj: Instance, scale: number)
	if not (obj:IsA("TextLabel") or obj:IsA("TextButton") or obj:IsA("TextBox")) then return end
	local t = obj :: TextLabel
	if t.TextScaled then return end
	local base = t:GetAttribute(BASE_TEXT_ATTR)
	if typeof(base) ~= "number" then
		base = t.TextSize
		t:SetAttribute(BASE_TEXT_ATTR, base)
	end
	local want = if currentTouch then math.max(base :: number, math.ceil(TOUCH_MIN_TEXT / math.max(scale, 0.01))) else base :: number
	if t.TextSize ~= want then
		applyingFloor = true
		t.TextSize = want
		applyingFloor = false
	end
end

local function scaleOf(gui: ScreenGui): number
	local s = gui:FindFirstChild("RZ_DeviceScale")
	return if s and s:IsA("UIScale") then s.Scale else 1
end

local function watchText(gui: ScreenGui, obj: Instance, conns: { RBXScriptConnection })
	if not (obj:IsA("TextLabel") or obj:IsA("TextButton") or obj:IsA("TextBox")) then return end
	floorText(obj, scaleOf(gui))
	table.insert(conns, obj:GetPropertyChangedSignal("TextSize"):Connect(function()
		if applyingFloor then return end
		obj:SetAttribute(BASE_TEXT_ATTR, (obj :: TextLabel).TextSize)
		floorText(obj, scaleOf(gui))
	end))
end

local function bindTextFloor(gui: ScreenGui)
	if textFloorGuis[gui] then
		for _, d in ipairs(gui:GetDescendants()) do
			floorText(d, scaleOf(gui))
		end
		return
	end
	local conns: { RBXScriptConnection } = {}
	textFloorGuis[gui] = conns
	for _, d in ipairs(gui:GetDescendants()) do
		watchText(gui, d, conns)
	end
	table.insert(conns, gui.DescendantAdded:Connect(function(d)
		watchText(gui, d, conns)
	end))
	table.insert(conns, gui.AncestryChanged:Connect(function(_, parent)
		if parent == nil then
			for _, c in ipairs(conns) do c:Disconnect() end
			textFloorGuis[gui] = nil
		end
	end))
end

-- === Fit-to-safe-area panels ===
-- A modal built for the 720-unit-tall canvas is taller than a phone's screen at TOUCH_MIN_SCALE.
-- Any GuiObject directly under a managed ScreenGui that carries the attribute RZ_FitSafeArea = true
-- is, on touch, widened to FIT_TOUCH_WIDTH, centred in the area below the Roblox top bar and capped
-- to its height (its content area must scroll). Desktop restores the designed size and position.

local FIT_ATTR = "RZ_FitSafeArea"
local FIT_MARGIN = 6 -- px kept clear above and below the panel
local FIT_TOUCH_WIDTH = 0.96 -- phones have no width to spare; matches the main-menu modals
type FitDesign = { size: UDim2, pos: UDim2, anchor: Vector2, minY: number?, maxY: number? }
local fitDesigns: { [GuiObject]: FitDesign } = setmetatable({}, { __mode = "k" }) :: any

local function fitPanel(gui: ScreenGui, obj: GuiObject)
	local d = fitDesigns[obj]
	local constraint = obj:FindFirstChildOfClass("UISizeConstraint")
	if not d then
		d = {
			size = obj.Size,
			pos = obj.Position,
			anchor = obj.AnchorPoint,
			minY = if constraint then constraint.MinSize.Y else nil,
			maxY = if constraint then constraint.MaxSize.Y else nil,
		}
		fitDesigns[obj] = d
	end
	local design = d :: FitDesign
	obj.Size, obj.Position, obj.AnchorPoint = design.size, design.pos, design.anchor
	if constraint then
		local ry = if design.minY ~= nil then design.minY else constraint.MinSize.Y
		local my = if design.maxY ~= nil then design.maxY else constraint.MaxSize.Y
		constraint.MinSize = Vector2.new(constraint.MinSize.X, ry)
		constraint.MaxSize = Vector2.new(constraint.MaxSize.X, my)
	end
	if not currentTouch then return end

	local scale = math.max(scaleOf(gui), 0.01)
	-- Size from the camera, not gui.AbsoluteSize: a disabled ScreenGui keeps the AbsoluteSize it had
	-- when it was last laid out, which on phones can be the portrait size from before the game
	-- rotated to landscape. That stale height pushed the lobby store off the bottom of the screen.
	local cam = workspace.CurrentCamera
	local vp = if cam then cam.ViewportSize else gui.AbsoluteSize
	local guiW = vp.X
	local guiH = if gui.IgnoreGuiInset then vp.Y else vp.Y - GuiService:GetGuiInset().Y
	local topPx = if gui.IgnoreGuiInset then GuiService.TopbarInset.Max.Y else 0
	local availPx = math.max(80, guiH - topPx - FIT_MARGIN * 2)
	local maxH = availPx / scale
	local maxW = (guiW / scale) * FIT_TOUCH_WIDTH

	local xDim: UDim
	if design.size.X.Scale > 0 then
		xDim = UDim.new(math.max(design.size.X.Scale, FIT_TOUCH_WIDTH), design.size.X.Offset)
	else
		xDim = UDim.new(0, math.min(design.size.X.Offset, maxW))
	end

	local autoY = (obj.AutomaticSize == Enum.AutomaticSize.Y or obj.AutomaticSize == Enum.AutomaticSize.XY)
	local yDim: UDim
	local capH = maxH
	if autoY then
		yDim = design.size.Y
	else
		local designH = design.size.Y.Scale * (guiH / scale) + design.size.Y.Offset
		capH = math.min(designH, maxH)
		yDim = UDim.new(0, capH)
	end

	obj.AnchorPoint = Vector2.new(design.anchor.X, 0.5)
	obj.Size = UDim2.new(xDim, yDim)
	-- Centre of the area below the top bar: half the screen plus half the bar
	obj.Position = UDim2.new(design.pos.X, UDim.new(0.5, topPx / 2 / scale))
	if constraint then
		constraint.MinSize = Vector2.new(constraint.MinSize.X, math.min(constraint.MinSize.Y, capH))
		constraint.MaxSize = Vector2.new(constraint.MaxSize.X, math.min(constraint.MaxSize.Y, maxH))
	end
end

local fitBoundGuis: { [ScreenGui]: boolean } = setmetatable({}, { __mode = "k" }) :: any

local function fitAll(gui: ScreenGui)
	for _, c in ipairs(gui:GetChildren()) do
		if c:IsA("GuiObject") and c:GetAttribute(FIT_ATTR) == true then
			fitPanel(gui, c)
		end
	end
	if fitBoundGuis[gui] then return end
	fitBoundGuis[gui] = true
	-- Controllers may tag a panel after the first refresh, so re-fit when the tag appears.
	local function watch(c: Instance)
		if not c:IsA("GuiObject") then return end
		c:GetAttributeChangedSignal(FIT_ATTR):Connect(function()
			if c:GetAttribute(FIT_ATTR) == true and c.Parent == gui then
				fitPanel(gui, c :: GuiObject)
			end
		end)
	end
	for _, c in ipairs(gui:GetChildren()) do watch(c) end
	gui.ChildAdded:Connect(watch)
	-- Re-fit each time the gui is shown, in case the screen changed while it was hidden
	gui:GetPropertyChangedSignal("Enabled"):Connect(function()
		if gui.Enabled then
			fitAll(gui)
		end
	end)
end

function UiScaleController.RefreshAll()
	local cam = workspace.CurrentCamera
	local vp = if cam then cam.ViewportSize else Vector2.new(1280, 720)
	if vp.X <= 1 or vp.Y <= 1 then return end

	local pg = localPlayer:FindFirstChild("PlayerGui")
	if not pg then return end

	local pref = UiTheme.GetPreferredInput()
	local isTouch = (pref == "Touch")
	currentTouch = isTouch
	currentGamepad = (pref == "Gamepad")

	for guiName, spec in pairs(MANAGED_GUIS) do
		local gui = pg:FindFirstChild(guiName)
		if gui and gui:IsA("ScreenGui") then
			ensureGuiScale(gui, spec, vp, isTouch)
			bindTextFloor(gui)
			fitAll(gui)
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
	GuiService:GetPropertyChangedSignal("TopbarInset"):Connect(UiScaleController.RefreshAll)
	bindCamera(workspace.CurrentCamera)
	task.delay(0.4, UiScaleController.RefreshAll)
end

return UiScaleController
