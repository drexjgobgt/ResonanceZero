--!strict
-- ReplicatedStorage.RZ_Shared.UiTheme
-- Resonance Zero UI Theme v3 ("Damaged Facility Terminal" + Analog + Paper Archive layers).
-- Supersedes v2 ("Refined RZ") visuals while keeping the full v2 public API backward compatible.
--
-- Verified Studio Font Families (via TextService:GetTextBoundsAsync in Edit mode):
--   Oswald (Regular/SemiBold/Bold)    : rbxasset://fonts/families/Oswald.json        (OK)
--   RobotoMono (Medium)               : rbxasset://fonts/families/RobotoMono.json    (OK)
--   BuilderSans (Regular/Bold)        : rbxasset://fonts/families/BuilderSans.json   (OK)
--   SpecialElite (Regular)            : rbxasset://fonts/families/SpecialElite.json  (OK)
--
-- v3 New Helpers API:
--   UiTheme.ApplyPaper(frame, opts?)
--     Styles a paper-layer reading card (Paper #CFC6B2 fill, Ink #24211C text on text descendants,
--     corner radius <= 2, optional opts.stamp string rendered as a rotated Stamp #9C1F24 hairline box).
--   UiTheme.MakeRecBadge(parent?) -> (badge: Frame, startRec: () -> (), stopRec: () -> ())
--     Analog-layer camcorder REC dot + mono timecode (HH:MM:SS). Updates once per second via a single
--     task.spawn loop (never RenderStepped); dot stays static under ReducedMotion / ReduceFlashing.
--   UiTheme.PlayGlitch(guiObject, durationSec?)
--     Plays one short (default 0.25s) tracking-line and horizontal offset glitch on a GuiObject.
--     Strict no-op when GuiService.ReducedMotionEnabled or LocalPlayer:GetAttribute("ReduceFlashing") is true.
--     Zero camera effects.
--   UiTheme.ApplySelectionStyle(target: GuiObject | ScreenGui)
--     Assigns a shared 1 px Bone hairline SelectionImageObject so gamepad focus is always visible.
--     If passed a ScreenGui/container, applies to existing selectable descendants and future DescendantAdded.

local GuiService = game:GetService("GuiService")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")

local UiTheme = {}

export type InputMode = "KeyboardAndMouse" | "Gamepad" | "Touch"
export type ButtonVariant = "primary" | "secondary" | "danger" | "ghost"
export type ChipState = "active" | "done" | "empty"
export type BannerTone = "info" | "danger" | "warn"

export type PanelOpts = {
	accent: Color3?,
	accentTop: (boolean | Color3)?,
	bg: Color3?,
	bgTop: Color3?,
	transparency: number?,
	cornerRadius: number?,
	strokeColor: Color3?,
	strokeThickness: number?,
	strokeTransparency: number?,
	withGrunge: boolean?,
	withScratches: boolean?,
	withScanlines: boolean?,
	withFrame9: boolean?,
}

export type ButtonOpts = {
	variant: ButtonVariant?,
	fillMix: number?,
	textColor: Color3?,
	withGrunge: boolean?,
	withScratches: boolean?,
	strokeThickness: number?,
	strokeColor: Color3?,
	cornerRadius: number?,
	font: (Enum.Font | Font)?,
	fontFace: Font?,
}

export type PaperOpts = {
	stamp: string?,
	cornerRadius: number?,
	transparency: number?,
	strokeColor: Color3?,
	styleDescendants: boolean?,
	keepFonts: boolean?,
}

-- Core v3 tokens from design/ui/DESIGN.md
local COLOR_BG = Color3.fromRGB(10, 11, 12)       -- #0A0B0C backdrops, recessed tracks
local COLOR_PANEL = Color3.fromRGB(17, 19, 21)    -- #111315 every panel and button body (0.12 trans)
local COLOR_PANEL_HI = Color3.fromRGB(26, 29, 32) -- #1A1D20 hover / selected fill
local COLOR_STROKE = Color3.fromRGB(43, 48, 53)   -- #2B3035 hairlines
local COLOR_BONE = Color3.fromRGB(216, 211, 200)  -- #D8D3C8 primary text, icons
local COLOR_MUTED = Color3.fromRGB(133, 139, 145) -- #858B91 secondary text (>= 4.5:1 on Panel)
local COLOR_SIGNAL = Color3.fromRGB(140, 207, 210)-- #8CCFD2 0.0 Hz identity accent (sparse)
local COLOR_DANGER = Color3.fromRGB(184, 34, 47)  -- #B8222F lives lost, Echo near, fail, abort, close
local COLOR_DANGER_TEXT = Color3.fromRGB(224, 82, 94) -- #E0525E danger TEXT (4.65:1 on Panel, AA); #B8222F is strokes/fills only
local COLOR_PAPER = Color3.fromRGB(207, 198, 178) -- #CFC6B2 paper layer only
local COLOR_INK = Color3.fromRGB(36, 33, 28)      -- #24211C paper layer text
local COLOR_STAMP = Color3.fromRGB(156, 31, 36)   -- #9C1F24 paper layer stamp

-- Darkened family tokens for legacy aliases
local COLOR_DEEP_SIGNAL = COLOR_SIGNAL:Lerp(COLOR_PANEL, 0.55)
local COLOR_DEEP_DANGER = COLOR_DANGER:Lerp(COLOR_PANEL, 0.45)

-- Palette v3 (all v1/v2 keys preserved as aliases mapped to closest v3 tokens)
UiTheme.Palette = {
	-- v3 canonical tokens
	Bg = COLOR_BG,
	Panel = COLOR_PANEL,
	PanelHi = COLOR_PANEL_HI,
	Stroke = COLOR_STROKE,
	Bone = COLOR_BONE,
	Muted = COLOR_MUTED,
	Signal = COLOR_SIGNAL,
	Danger = COLOR_DANGER,
	DangerText = COLOR_DANGER_TEXT,
	Paper = COLOR_PAPER,
	Ink = COLOR_INK,
	Stamp = COLOR_STAMP,

	-- v2 backward-compatible aliases
	Steel = COLOR_PANEL,
	SteelHi = COLOR_PANEL_HI,
	Teal = COLOR_SIGNAL,
	DeepTeal = COLOR_DEEP_SIGNAL,
	Crimson = COLOR_DANGER_TEXT, -- legacy callers mostly colour text with this
	DeepCrimson = COLOR_DEEP_DANGER,
	Amber = COLOR_SIGNAL,
	Outline = COLOR_BG,

	-- v1 backward-compatible aliases
	BgDeep = COLOR_BG,
	BgPanel = COLOR_PANEL,
	BgElevated = COLOR_PANEL_HI,
	BorderMuted = COLOR_STROKE,
	TealBright = COLOR_SIGNAL,
	CrimsonBright = COLOR_DANGER_TEXT,
	BoneMuted = COLOR_MUTED,
	AmberBright = COLOR_SIGNAL,
	Violet = COLOR_MUTED,
	Moss = COLOR_SIGNAL,
	MossBright = COLOR_SIGNAL,
}

UiTheme.Textures = {
	GrungePanel = "rbxassetid://124970393216573",
	Scratches = "rbxassetid://102447856777966",
	Scanlines = "rbxassetid://72825412104595",
	FramePanel9 = "rbxassetid://78374966246924",
	Vignette = "rbxassetid://129551346413845",
}

-- Uploaded v3 flat single-colour white line icons (128x128 transparent PNG, tinted via ImageColor3).
-- See design/ui/icons_v3/assets.json.
UiTheme.Icons = {
	heartFull = "rbxassetid://132782831998717",
	heartEmpty = "rbxassetid://107667550750638",
	flashlight = "rbxassetid://126645187832462",
	flashlightStandard = "rbxassetid://126645187832462",
	flashlightVintage = "rbxassetid://133707006595763",
	flashlightMilitary = "rbxassetid://89741527521011",
	flashlightEcho = "rbxassetid://91138179484429",
	tuner = "rbxassetid://81234311099617",
	keycard = "rbxassetid://126736897784761",
	crouch = "rbxassetid://110770093028476",
	play = "rbxassetid://75530951362522",
	shop = "rbxassetid://73562767677831",
	inventory = "rbxassetid://104002359041229",
	squad = "rbxassetid://93848421469609",
	archive = "rbxassetid://87011954944559",
	fieldManual = "rbxassetid://85708432526705",
	settings = "rbxassetid://72760395020487",
	spectate = "rbxassetid://137206558507151",
	reticle = "rbxassetid://109277724881199",
	timer = "rbxassetid://97652516338723",
	credit = "rbxassetid://70471702754892",
	rare = "rbxassetid://84341089005127",
	close = "rbxassetid://137727362150935",
}

local function makeFontFace(familyName: string, weight: Enum.FontWeight, fallbackEnum: Enum.Font): Font
	local ok, face = pcall(function()
		return Font.new("rbxasset://fonts/families/" .. familyName .. ".json", weight, Enum.FontStyle.Normal)
	end)
	if ok and face then
		return face
	end
	return Font.fromEnum(fallbackEnum)
end

-- Legacy Enum.Font table (safe for direct `.Font = UiTheme.Fonts.*` assignments)
UiTheme.Fonts = {
	Title = Enum.Font.Oswald,
	Header = Enum.Font.Oswald,
	Body = Enum.Font.BuilderSans,
	BodyBold = Enum.Font.BuilderSansBold,
	Mono = Enum.Font.RobotoMono,
	Typewriter = Enum.Font.SpecialElite,
}

-- v3 FontFace objects for `.FontFace = UiTheme.FontFaces.*`
UiTheme.FontFaces = {
	Title = makeFontFace("Oswald", Enum.FontWeight.Bold, Enum.Font.Oswald),
	Heading = makeFontFace("Oswald", Enum.FontWeight.SemiBold, Enum.Font.Oswald),
	Header = makeFontFace("Oswald", Enum.FontWeight.SemiBold, Enum.Font.Oswald),
	HeaderHeavy = makeFontFace("Oswald", Enum.FontWeight.Bold, Enum.Font.Oswald),
	Button = makeFontFace("Oswald", Enum.FontWeight.SemiBold, Enum.Font.Oswald),
	Body = makeFontFace("BuilderSans", Enum.FontWeight.Regular, Enum.Font.BuilderSans),
	BodyBold = makeFontFace("BuilderSans", Enum.FontWeight.Bold, Enum.Font.BuilderSansBold),
	Mono = makeFontFace("RobotoMono", Enum.FontWeight.Medium, Enum.Font.RobotoMono),
	Typewriter = makeFontFace("SpecialElite", Enum.FontWeight.Regular, Enum.Font.SpecialElite),
}

local PANEL_DEFAULT_TRANS = 0.12
local selectionTemplate: Frame? = nil
local glitchTokens: { [GuiObject]: number } = setmetatable({}, { __mode = "k" }) :: any
local glitchOrigPos: { [GuiObject]: UDim2 } = setmetatable({}, { __mode = "k" }) :: any

local function isReducedMotion(): boolean
	local okRm, rm = pcall(function()
		return GuiService.ReducedMotionEnabled
	end)
	if okRm and rm == true then
		return true
	end
	local okLp, lp = pcall(function()
		return Players.LocalPlayer
	end)
	if okLp and lp ~= nil then
		local attr = lp:GetAttribute("ReduceFlashing")
		if attr == true then
			return true
		end
	end
	return false
end

local function getSelectionBox(): Frame
	if selectionTemplate ~= nil and selectionTemplate.Parent == nil then
		-- Valid detached template instance reusable across SelectionImageObject assignments
		return selectionTemplate
	end
	local box = Instance.new("Frame")
	box.Name = "RZ_SelectionBox"
	box.BackgroundTransparency = 1
	box.BorderSizePixel = 0
	box.Size = UDim2.fromScale(1, 1)
	box.Active = false
	box.Interactable = false

	local corner = Instance.new("UICorner")
	corner.Name = "RZ_ThemeCorner"
	corner.CornerRadius = UDim.new(0, 2)
	corner.Parent = box

	local stroke = Instance.new("UIStroke")
	stroke.Name = "RZ_ThemeStroke"
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = UiTheme.Palette.Bone
	stroke.Thickness = 1
	stroke.Transparency = 0
	stroke.Parent = box

	selectionTemplate = box
	return box
end

local function hasDirectLayout(obj: Instance?): boolean
	if not obj then
		return false
	end
	for _, child in ipairs(obj:GetChildren()) do
		if
			child:IsA("UIListLayout")
			or child:IsA("UIGridLayout")
			or child:IsA("UITableLayout")
			or child:IsA("UIPageLayout")
		then
			return true
		end
	end
	return false
end

local function ensureCorner(parent: GuiObject, radius: number): UICorner
	local existing = parent:FindFirstChild("RZ_ThemeCorner")
	local corner: UICorner
	if existing and existing:IsA("UICorner") then
		corner = existing
	else
		local anyCorner = parent:FindFirstChildOfClass("UICorner")
		if anyCorner then
			corner = anyCorner
		else
			corner = Instance.new("UICorner")
			corner.Name = "RZ_ThemeCorner"
			corner.Parent = parent
		end
	end
	corner.CornerRadius = UDim.new(0, radius)
	return corner
end

local function ensureStroke(parent: GuiObject, color: Color3, thickness: number, transparency: number): UIStroke
	local existing = parent:FindFirstChild("RZ_ThemeStroke")
	local stroke: UIStroke
	if existing and existing:IsA("UIStroke") then
		stroke = existing
	else
		local anyStroke = parent:FindFirstChildOfClass("UIStroke")
		if anyStroke then
			stroke = anyStroke
		else
			stroke = Instance.new("UIStroke")
			stroke.Name = "RZ_ThemeStroke"
			stroke.Parent = parent
		end
	end
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	stroke.Color = color
	stroke.Thickness = thickness
	stroke.Transparency = transparency
	return stroke
end

local function stripLegacyChrome(parent: GuiObject)
	for _, name in ipairs({
		"RZ_ThemeGradient",
		"RZ_ThemeSpecular",
		"RZ_ThemeShadow",
		"RZ_ThemeAccentTop",
		"RZ_ThemeGrunge",
		"RZ_ThemeScratches",
		"RZ_ThemeFrame9",
		"RZ_ThemeScanlines",
	}) do
		local child = parent:FindFirstChild(name)
		if child then
			child:Destroy()
		end
	end
	for _, child in ipairs(parent:GetChildren()) do
		if child:IsA("UIGradient") then
			child:Destroy()
		end
	end
	local legacyGrunge = parent:FindFirstChild("GrungeBg")
	if legacyGrunge and legacyGrunge:IsA("GuiObject") then
		legacyGrunge.Visible = false
	end
end

-- Darkens a gameplay color onto Panel (#111315) (25% blend by default)
function UiTheme.DarkTint(accent: Color3, mix: number?): Color3
	return UiTheme.Palette.Panel:Lerp(accent, math.clamp(mix or 0.25, 0, 0.45))
end

-- Small TweenService helper (default 0.14s Quad Out)
function UiTheme.Tween(
	obj: Instance,
	props: { [string]: any },
	t: number?,
	style: Enum.EasingStyle?,
	direction: Enum.EasingDirection?
): Tween
	local info = TweenInfo.new(
		t or 0.14,
		style or Enum.EasingStyle.Quad,
		direction or Enum.EasingDirection.Out
	)
	local tween = TweenService:Create(obj, info, props)
	tween:Play()
	return tween
end

-- Subtle tactile scale-pop for state changes (idempotent UIScale reuse, respects ReducedMotion)
function UiTheme.Pop(obj: GuiObject, scalePeak: number?, duration: number?)
	if isReducedMotion() then
		return
	end
	local existing = obj:FindFirstChild("RZ_ThemePopScale")
	local uiScale: UIScale
	if existing and existing:IsA("UIScale") then
		uiScale = existing
	else
		uiScale = Instance.new("UIScale")
		uiScale.Name = "RZ_ThemePopScale"
		uiScale.Scale = 1
		uiScale.Parent = obj
	end

	local peak = math.min(scalePeak or 1.04, 1.08)
	local total = duration or 0.14
	local upTime = total * 0.4
	local downTime = total * 0.6

	local upTween = UiTheme.Tween(uiScale, { Scale = peak }, upTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	upTween.Completed:Once(function(state: Enum.PlaybackState)
		if state == Enum.PlaybackState.Completed and uiScale.Parent ~= nil then
			UiTheme.Tween(uiScale, { Scale = 1 }, downTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
		end
	end)
end

-- Input mode detection per Roblox PreferredInput best practices
-- Studio-only test hook: the MCP/automation mouse flips PreferredInput to KeyboardAndMouse, so a
-- device-simulator pass sets LocalPlayer attribute RZ_ForceInput = "Touch" | "Gamepad" | "KeyboardAndMouse".
local function forcedInput(): InputMode?
	if not RunService:IsStudio() or not RunService:IsClient() then return nil end
	local lp = Players.LocalPlayer
	local v = if lp then lp:GetAttribute("RZ_ForceInput") else nil
	if v == "Touch" or v == "Gamepad" or v == "KeyboardAndMouse" then
		return v
	end
	return nil
end

function UiTheme.GetPreferredInput(): InputMode
	local forced = forcedInput()
	if forced then return forced end
	local ok, pref = pcall(function()
		return UserInputService.PreferredInput
	end)
	if ok and pref ~= nil then
		if pref == Enum.PreferredInput.Touch then
			return "Touch"
		elseif pref == Enum.PreferredInput.Gamepad then
			return "Gamepad"
		elseif pref == Enum.PreferredInput.KeyboardAndMouse then
			return "KeyboardAndMouse"
		end
	end
	return "KeyboardAndMouse"
end

function UiTheme.OnPreferredInputChanged(fn: (mode: InputMode) -> (), fireImmediately: boolean?): RBXScriptConnection?
	if fireImmediately == true then
		fn(UiTheme.GetPreferredInput())
	end
	local ok, conn = pcall(function()
		return UserInputService:GetPropertyChangedSignal("PreferredInput"):Connect(function()
			fn(UiTheme.GetPreferredInput())
		end)
	end)
	local lp = Players.LocalPlayer
	if RunService:IsStudio() and RunService:IsClient() and lp then
		lp:GetAttributeChangedSignal("RZ_ForceInput"):Connect(function()
			fn(UiTheme.GetPreferredInput())
		end)
	end
	if ok then
		return conn
	end
	return nil
end

-- Human-readable key label via UserInputService:GetStringForKeyCode()
function UiTheme.GetKeyLabel(keyCode: Enum.KeyCode): string
	-- Named keys first: GetStringForKeyCode returns whitespace for Space and odd glyphs for modifiers
	if keyCode == Enum.KeyCode.Space then
		return "SPACE"
	elseif keyCode == Enum.KeyCode.Escape then
		return "ESC"
	elseif keyCode == Enum.KeyCode.Return or keyCode == Enum.KeyCode.KeypadEnter then
		return "ENTER"
	elseif keyCode == Enum.KeyCode.Backspace then
		return "BKSP"
	end
	local ok, str = pcall(function()
		return UserInputService:GetStringForKeyCode(keyCode)
	end)
	if ok and type(str) == "string" then
		local trimmed = string.gsub(str, "^%s+", "")
		trimmed = string.gsub(trimmed, "%s+$", "")
		if #trimmed > 0 then
			return string.upper(trimmed)
		end
	end
	if keyCode == Enum.KeyCode.LeftShift or keyCode == Enum.KeyCode.RightShift then
		return "SHIFT"
	elseif keyCode == Enum.KeyCode.LeftAlt or keyCode == Enum.KeyCode.RightAlt then
		return "ALT"
	elseif keyCode == Enum.KeyCode.LeftControl or keyCode == Enum.KeyCode.RightControl then
		return "CTRL"
	elseif keyCode == Enum.KeyCode.Tab then
		return "TAB"
	end
	return string.upper(keyCode.Name)
end

-- Sets a 1 px Bone hairline SelectionImageObject so gamepad focus is visible.
-- Accepts either a single GuiObject or a ScreenGui/container.
function UiTheme.ApplySelectionStyle(target: Instance)
	local box = getSelectionBox()
	if target:IsA("GuiButton") or target:IsA("TextBox") then
		target.SelectionImageObject = box
		return
	end
	if target:IsA("GuiObject") then
		target.SelectionImageObject = box
	end
	local function applyToDescendant(inst: Instance)
		if inst:IsA("GuiButton") or inst:IsA("TextBox") or (inst:IsA("GuiObject") and inst.Selectable) then
			(inst :: GuiObject).SelectionImageObject = box
		end
	end
	for _, desc in ipairs(target:GetDescendants()) do
		applyToDescendant(desc)
	end
	if target:GetAttribute("RZ_SelectionStyleBound") ~= true then
		target:SetAttribute("RZ_SelectionStyleBound", true)
		target.DescendantAdded:Connect(applyToDescendant)
	end
end

-- Typography helpers (set FontFace, color, and size; return the object for chaining)
function UiTheme.ApplyTitle(label: TextLabel | TextButton | TextBox, size: number?, color: Color3?): GuiObject
	label.FontFace = UiTheme.FontFaces.Title
	label.TextColor3 = color or UiTheme.Palette.Bone
	if size ~= nil then
		label.TextSize = size
	elseif not label.TextScaled then
		label.TextSize = 32
	end
	return label
end

function UiTheme.ApplyHeader(label: TextLabel | TextButton | TextBox, size: number?, color: Color3?): GuiObject
	label.FontFace = UiTheme.FontFaces.Header
	label.TextColor3 = color or UiTheme.Palette.Bone
	if size ~= nil then
		label.TextSize = size
	elseif not label.TextScaled then
		label.TextSize = 16
	end
	return label
end

function UiTheme.ApplyMono(label: TextLabel | TextButton | TextBox, size: number?, color: Color3?): GuiObject
	label.FontFace = UiTheme.FontFaces.Mono
	label.TextColor3 = color or UiTheme.Palette.Signal
	if size ~= nil then
		label.TextSize = size
	elseif not label.TextScaled then
		label.TextSize = 14
	end
	return label
end

function UiTheme.ApplyBody(label: TextLabel | TextButton | TextBox, size: number?, color: Color3?): GuiObject
	label.FontFace = UiTheme.FontFaces.Body
	label.TextColor3 = color or UiTheme.Palette.Muted
	if size ~= nil then
		label.TextSize = size
	elseif not label.TextScaled then
		label.TextSize = 14
	end
	return label
end

-- Facility terminal panel: flat Panel (#111315) fill at 0.12 transparency, sharp UICorner (0 or 2),
-- 1 px hairline UIStroke (#2B3035), zero gradients, zero grunge/scratches/scanlines, no coloured top bar.
function UiTheme.ApplyPanel(frame: GuiObject, opts: PanelOpts?)
	local o = opts or ({} :: PanelOpts)
	local bgCol = o.bg or UiTheme.Palette.Panel
	local bgTrans = if o.transparency ~= nil then o.transparency else PANEL_DEFAULT_TRANS
	local radius = if o.cornerRadius == 0 then 0 else 2

	frame.BackgroundColor3 = bgCol
	frame.BackgroundTransparency = bgTrans
	frame.BorderSizePixel = 0

	stripLegacyChrome(frame)
	ensureCorner(frame, radius)

	local strokeColor: Color3
	local strokeTrans: number
	if o.strokeColor ~= nil then
		strokeColor = o.strokeColor
		strokeTrans = if o.strokeTransparency ~= nil then o.strokeTransparency else 0
	elseif o.accent ~= nil then
		strokeColor = o.accent
		strokeTrans = if o.strokeTransparency ~= nil then o.strokeTransparency else 0
	else
		strokeColor = UiTheme.Palette.Stroke
		strokeTrans = if o.strokeTransparency ~= nil then o.strokeTransparency else 0
	end
	ensureStroke(frame, strokeColor, o.strokeThickness or 1, strokeTrans)
end

-- Paper-layer archive card (for reading surfaces: notes, archive, field manual, tutorial, post-match report).
-- Paper (#CFC6B2) fill, Ink (#24211C) text on descendants, corner radius <= 2,
-- optional opts.stamp string rendered as a rotated Stamp (#9C1F24) hairline box.
function UiTheme.ApplyPaper(frame: GuiObject, opts: PaperOpts?)
	local o = opts or ({} :: PaperOpts)
	local radius = if o.cornerRadius ~= nil then math.clamp(o.cornerRadius, 0, 2) else 2
	local bgTrans = if o.transparency ~= nil then o.transparency else 0

	frame.BackgroundColor3 = UiTheme.Palette.Paper
	frame.BackgroundTransparency = bgTrans
	frame.BorderSizePixel = 0

	stripLegacyChrome(frame)
	ensureCorner(frame, radius)
	ensureStroke(frame, o.strokeColor or UiTheme.Palette.Ink, 1, 0.55)

	if o.styleDescendants ~= false then
		for _, desc in ipairs(frame:GetDescendants()) do
			if desc.Name ~= "RZ_PaperStamp" and not desc:FindFirstAncestor("RZ_PaperStamp") then
				if desc:IsA("TextLabel") then
					desc.TextColor3 = UiTheme.Palette.Ink
					if o.keepFonts ~= true then
						desc.FontFace = UiTheme.FontFaces.Typewriter
					end
				elseif desc:IsA("TextButton") or desc:IsA("TextBox") then
					desc.TextColor3 = UiTheme.Palette.Ink
				end
			end
		end
	end

	local existingStamp = frame:FindFirstChild("RZ_PaperStamp")
	if o.stamp ~= nil and o.stamp ~= "" then
		local stampBox: Frame
		if existingStamp and existingStamp:IsA("Frame") then
			stampBox = existingStamp
		else
			stampBox = Instance.new("Frame")
			stampBox.Name = "RZ_PaperStamp"
			stampBox.Parent = frame
		end
		stampBox.AnchorPoint = Vector2.new(1, 0)
		stampBox.Position = UDim2.new(1, -14, 0, 12)
		stampBox.Size = UDim2.fromOffset(0, 0)
		stampBox.AutomaticSize = Enum.AutomaticSize.XY
		stampBox.BackgroundTransparency = 1
		stampBox.BorderSizePixel = 0
		stampBox.Rotation = -7
		stampBox.LayoutOrder = -100
		stampBox.Active = false
		stampBox.Interactable = false
		stampBox.ZIndex = frame.ZIndex + 4

		ensureCorner(stampBox, 2)
		ensureStroke(stampBox, UiTheme.Palette.Stamp, 1, 0)

		local pad = stampBox:FindFirstChild("RZ_StampPad") :: UIPadding?
		if not pad then
			pad = Instance.new("UIPadding")
			pad.Name = "RZ_StampPad"
			pad.Parent = stampBox
		end
		pad.PaddingLeft = UDim.new(0, 8)
		pad.PaddingRight = UDim.new(0, 8)
		pad.PaddingTop = UDim.new(0, 3)
		pad.PaddingBottom = UDim.new(0, 3)

		local lbl = stampBox:FindFirstChild("Label") :: TextLabel?
		if not lbl then
			lbl = Instance.new("TextLabel")
			lbl.Name = "Label"
			lbl.Parent = stampBox
		end
		lbl.BackgroundTransparency = 1
		lbl.BorderSizePixel = 0
		lbl.Size = UDim2.fromOffset(0, 0)
		lbl.AutomaticSize = Enum.AutomaticSize.XY
		lbl.FontFace = UiTheme.FontFaces.Mono
		lbl.TextSize = 12
		lbl.TextColor3 = UiTheme.Palette.Stamp
		lbl.Text = string.upper(o.stamp)
		lbl.TextXAlignment = Enum.TextXAlignment.Center
		lbl.TextYAlignment = Enum.TextYAlignment.Center
		lbl.Active = false
		lbl.Interactable = false
		lbl.ZIndex = stampBox.ZIndex + 1
	elseif existingStamp then
		existingStamp:Destroy()
	end
end

local function isButtonDisabled(btn: GuiButton): boolean
	if not btn.Active then
		return true
	end
	local ok, inter = pcall(function()
		return btn.Interactable
	end)
	if ok and inter == false then
		return true
	end
	return false
end

local function applyButtonVisualState(btn: GuiButton)
	local baseR = tonumber(btn:GetAttribute("RZ_BaseBgR")) or UiTheme.Palette.Panel.R
	local baseG = tonumber(btn:GetAttribute("RZ_BaseBgG")) or UiTheme.Palette.Panel.G
	local baseB = tonumber(btn:GetAttribute("RZ_BaseBgB")) or UiTheme.Palette.Panel.B
	local baseCol = Color3.new(baseR, baseG, baseB)
	local baseTrans = tonumber(btn:GetAttribute("RZ_BaseTrans")) or PANEL_DEFAULT_TRANS

	local textR = tonumber(btn:GetAttribute("RZ_TextR")) or UiTheme.Palette.Bone.R
	local textG = tonumber(btn:GetAttribute("RZ_TextG")) or UiTheme.Palette.Bone.G
	local textB = tonumber(btn:GetAttribute("RZ_TextB")) or UiTheme.Palette.Bone.B
	local enabledTextCol = Color3.new(textR, textG, textB)

	local strokeTrans = tonumber(btn:GetAttribute("RZ_StrokeTrans")) or 0
	local isGhost = btn:GetAttribute("RZ_IsGhost") == true
	local disabled = isButtonDisabled(btn)

	local targetTextCol = if disabled then UiTheme.Palette.Muted else enabledTextCol
	local targetStrokeTrans = if isGhost then 1 elseif disabled then 0.5 else strokeTrans

	if disabled then
		btn.BackgroundColor3 = baseCol
		btn.BackgroundTransparency = baseTrans
	end

	if btn:IsA("TextButton") then
		btn.TextColor3 = targetTextCol
	end
	local innerLabel = btn:FindFirstChild("Label")
	if innerLabel and innerLabel:IsA("TextLabel") then
		innerLabel.TextColor3 = targetTextCol
	end
	local innerIcon = btn:FindFirstChild("Icon")
	if innerIcon and innerIcon:IsA("ImageLabel") then
		innerIcon.ImageColor3 = targetTextCol
	end
	local stroke = btn:FindFirstChild("RZ_ThemeStroke") or btn:FindFirstChildOfClass("UIStroke")
	if stroke and stroke:IsA("UIStroke") then
		stroke.Transparency = targetStrokeTrans
	end
end

-- Facility terminal button: flat Panel fill, 1 px hairline stroke, UICorner 2, zero gradients/shadows/specular.
-- Variants: primary (Bone stroke + Bone text), danger (Danger stroke + Danger text),
-- secondary (Muted stroke + Bone text), ghost (no stroke + Bone text).
-- Hover = PanelHi fill; Press = darken to Bg (no position shift); Disabled = Muted text + 0.5 stroke transparency.
function UiTheme.ApplyButton(btn: GuiButton, accent: Color3?, opts: ButtonOpts?)
	local o = opts or ({} :: ButtonOpts)
	local variant = o.variant
	local radius = if o.cornerRadius == 0 then 0 else 2

	local baseBg = UiTheme.Palette.Panel
	local bgTrans = PANEL_DEFAULT_TRANS
	local hoverBg = UiTheme.Palette.PanelHi
	local hoverTrans = 0.04
	local pressBg = UiTheme.Palette.Bg
	local pressTrans = 0.02
	local strokeCol: Color3
	local strokeTrans = 0
	local textCol: Color3
	local isGhost = false

	if variant == "primary" then
		strokeCol = o.strokeColor or UiTheme.Palette.Bone
		strokeTrans = 0
		textCol = o.textColor or UiTheme.Palette.Bone
	elseif variant == "danger" then
		strokeCol = o.strokeColor or UiTheme.Palette.Danger
		strokeTrans = 0
		textCol = o.textColor or UiTheme.Palette.DangerText
	elseif variant == "secondary" then
		strokeCol = o.strokeColor or UiTheme.Palette.Muted
		strokeTrans = 0.2
		textCol = o.textColor or UiTheme.Palette.Bone
	elseif variant == "ghost" then
		isGhost = true
		bgTrans = 1
		hoverTrans = 0.25
		pressTrans = 0.12
		strokeCol = o.strokeColor or UiTheme.Palette.Stroke
		strokeTrans = 1
		textCol = o.textColor or UiTheme.Palette.Bone
	else
		-- Backward-compatible legacy `(btn, accent, opts)` mode styled as flat terminal button
		local col = accent or UiTheme.Palette.Stroke
		strokeCol = o.strokeColor or col
		strokeTrans = 0
		textCol = o.textColor or UiTheme.Palette.Bone
	end

	btn.BackgroundColor3 = baseBg
	btn.BackgroundTransparency = bgTrans
	btn.BorderSizePixel = 0
	btn.AutoButtonColor = false
	btn.SelectionImageObject = getSelectionBox()

	if btn:IsA("TextButton") then
		btn.TextColor3 = textCol
		if o.fontFace ~= nil then
			btn.FontFace = o.fontFace
		elseif o.font ~= nil then
			if typeof(o.font) == "Font" then
				btn.FontFace = o.font :: Font
			elseif typeof(o.font) == "EnumItem" then
				btn.Font = o.font :: Enum.Font
			end
		end
	end

	stripLegacyChrome(btn)
	ensureCorner(btn, radius)
	ensureStroke(btn, strokeCol, o.strokeThickness or 1, strokeTrans)

	-- Persist state attributes so repeated ApplyButton calls stay synchronized
	btn:SetAttribute("RZ_BaseBgR", baseBg.R)
	btn:SetAttribute("RZ_BaseBgG", baseBg.G)
	btn:SetAttribute("RZ_BaseBgB", baseBg.B)
	btn:SetAttribute("RZ_BaseTrans", bgTrans)
	btn:SetAttribute("RZ_HoverBgR", hoverBg.R)
	btn:SetAttribute("RZ_HoverBgG", hoverBg.G)
	btn:SetAttribute("RZ_HoverBgB", hoverBg.B)
	btn:SetAttribute("RZ_HoverTrans", hoverTrans)
	btn:SetAttribute("RZ_PressBgR", pressBg.R)
	btn:SetAttribute("RZ_PressBgG", pressBg.G)
	btn:SetAttribute("RZ_PressBgB", pressBg.B)
	btn:SetAttribute("RZ_PressTrans", pressTrans)
	btn:SetAttribute("RZ_TextR", textCol.R)
	btn:SetAttribute("RZ_TextG", textCol.G)
	btn:SetAttribute("RZ_TextB", textCol.B)
	btn:SetAttribute("RZ_StrokeTrans", strokeTrans)
	btn:SetAttribute("RZ_IsGhost", isGhost)

	applyButtonVisualState(btn)

	if btn:GetAttribute("RZ_ThemeButtonBound") ~= true then
		btn:SetAttribute("RZ_ThemeButtonBound", true)
		local isHovered = false

		local function getAttrColor(prefix: string, fallback: Color3): Color3
			local r = tonumber(btn:GetAttribute(prefix .. "R"))
			local g = tonumber(btn:GetAttribute(prefix .. "G"))
			local b = tonumber(btn:GetAttribute(prefix .. "B"))
			if r and g and b then
				return Color3.new(r, g, b)
			end
			return fallback
		end

		btn.MouseEnter:Connect(function()
			isHovered = true
			if isButtonDisabled(btn) then
				return
			end
			UiTheme.Tween(btn, {
				BackgroundColor3 = getAttrColor("RZ_HoverBg", UiTheme.Palette.PanelHi),
				BackgroundTransparency = tonumber(btn:GetAttribute("RZ_HoverTrans")) or 0.04,
			}, 0.08)
		end)

		btn.MouseLeave:Connect(function()
			isHovered = false
			UiTheme.Tween(btn, {
				BackgroundColor3 = getAttrColor("RZ_BaseBg", UiTheme.Palette.Panel),
				BackgroundTransparency = tonumber(btn:GetAttribute("RZ_BaseTrans")) or PANEL_DEFAULT_TRANS,
			}, 0.08)
		end)

		btn.MouseButton1Down:Connect(function()
			if isButtonDisabled(btn) then
				return
			end
			-- Darken fill on press without position shift
			UiTheme.Tween(btn, {
				BackgroundColor3 = getAttrColor("RZ_PressBg", UiTheme.Palette.Bg),
				BackgroundTransparency = tonumber(btn:GetAttribute("RZ_PressTrans")) or 0.02,
			}, 0.06)
		end)

		btn.MouseButton1Up:Connect(function()
			if isButtonDisabled(btn) then
				return
			end
			if isHovered then
				UiTheme.Tween(btn, {
					BackgroundColor3 = getAttrColor("RZ_HoverBg", UiTheme.Palette.PanelHi),
					BackgroundTransparency = tonumber(btn:GetAttribute("RZ_HoverTrans")) or 0.04,
				}, 0.08)
			else
				UiTheme.Tween(btn, {
					BackgroundColor3 = getAttrColor("RZ_BaseBg", UiTheme.Palette.Panel),
					BackgroundTransparency = tonumber(btn:GetAttribute("RZ_BaseTrans")) or PANEL_DEFAULT_TRANS,
				}, 0.08)
			end
		end)

		btn:GetPropertyChangedSignal("Active"):Connect(function()
			applyButtonVisualState(btn)
		end)
		pcall(function()
			btn:GetPropertyChangedSignal("Interactable"):Connect(function()
				applyButtonVisualState(btn)
			end)
		end)
	end
end

-- Factory: Flat terminal TextButton with direct `Icon` (ImageLabel) and `Label` (TextLabel) children.
function UiTheme.MakeButton(
	parent: Instance?,
	name: string,
	text: string,
	variant: ButtonVariant?,
	iconId: string?
): TextButton
	local btn = Instance.new("TextButton")
	btn.Name = name
	btn.Text = ""
	btn.Size = UDim2.fromOffset(240, 48)
	btn.AutoButtonColor = false

	local v: ButtonVariant = variant or "secondary"
	UiTheme.ApplyButton(btn, nil, { variant = v })

	local hasIcon = iconId ~= nil and iconId ~= ""

	local icon = Instance.new("ImageLabel")
	icon.Name = "Icon"
	icon.BackgroundTransparency = 1
	icon.BorderSizePixel = 0
	icon.AnchorPoint = Vector2.new(0, 0.5)
	icon.Position = UDim2.new(0, 14, 0.5, 0)
	icon.Size = UDim2.fromOffset(22, 22)
	icon.ScaleType = Enum.ScaleType.Fit
	icon.Image = iconId or ""
	icon.ImageColor3 = btn.TextColor3
	icon.Visible = hasIcon
	icon.Active = false
	icon.Interactable = false
	icon.ZIndex = btn.ZIndex + 1
	icon.Parent = btn

	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Text = text
	label.FontFace = UiTheme.FontFaces.Button
	label.TextSize = 18
	label.TextColor3 = btn.TextColor3
	label.TextXAlignment = if hasIcon then Enum.TextXAlignment.Left else Enum.TextXAlignment.Center
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.Position = if hasIcon then UDim2.new(0, 46, 0, 0) else UDim2.new(0, 12, 0, 0)
	label.Size = if hasIcon then UDim2.new(1, -58, 1, 0) else UDim2.new(1, -24, 1, 0)
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.Active = false
	label.Interactable = false
	label.ZIndex = btn.ZIndex + 1
	label.Parent = btn

	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MinTextSize = 12
	constraint.MaxTextSize = 26
	constraint.Parent = label

	if parent then
		btn.Parent = parent
	end
	return btn
end

-- Factory: Flat sharp terminal keycap with mono label centred by UIListLayout.
function UiTheme.MakeKeycap(parent: Instance?, keyText: string): Frame
	local cap = Instance.new("Frame")
	cap.Name = "Keycap_" .. keyText
	cap.Size = UDim2.fromOffset(26, 26)
	cap.AutomaticSize = Enum.AutomaticSize.X
	cap.BackgroundColor3 = UiTheme.Palette.Panel
	cap.BackgroundTransparency = 0.08
	cap.BorderSizePixel = 0

	ensureCorner(cap, 2)
	ensureStroke(cap, UiTheme.Palette.Stroke, 1, 0)

	local sizeConstraint = Instance.new("UISizeConstraint")
	sizeConstraint.MinSize = Vector2.new(26, 26)
	sizeConstraint.Parent = cap

	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, 7)
	padding.PaddingRight = UDim.new(0, 7)
	padding.Parent = cap

	-- Centre the label whenever the cap is wider than its text (min size, or a caller fixing the width)
	local centre = Instance.new("UIListLayout")
	centre.Name = "CentreLayout"
	centre.FillDirection = Enum.FillDirection.Horizontal
	centre.HorizontalAlignment = Enum.HorizontalAlignment.Center
	centre.VerticalAlignment = Enum.VerticalAlignment.Center
	centre.SortOrder = Enum.SortOrder.LayoutOrder
	centre.Parent = cap

	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Size = UDim2.fromScale(0, 1)
	label.AutomaticSize = Enum.AutomaticSize.X
	label.FontFace = UiTheme.FontFaces.Mono
	label.TextSize = 13
	label.TextColor3 = UiTheme.Palette.Bone
	label.Text = string.upper(keyText)
	label.TextXAlignment = Enum.TextXAlignment.Center
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.Active = false
	label.Interactable = false
	label.ZIndex = cap.ZIndex + 1
	label.Parent = cap

	if parent then
		cap.Parent = parent
	end
	return cap
end

-- Factory: Flat recessed progress/resource meter (NOISE / STAMINA style).
-- Returns `(meterFrame, setMeter)` where `setMeter(fraction, valueText?, colorOverride?)`.
function UiTheme.MakeMeter(
	parent: Instance?,
	name: string,
	label: string,
	color: Color3?
): (Frame, (fraction: number, valueText: string?, colorOverride: Color3?) -> ())
	local accentCol = color or UiTheme.Palette.Signal

	local root = Instance.new("Frame")
	root.Name = name
	root.BackgroundTransparency = 1
	root.BorderSizePixel = 0
	root.Size = UDim2.new(1, 0, 0, 36)

	local titleLbl = Instance.new("TextLabel")
	titleLbl.Name = "Label"
	titleLbl.BackgroundTransparency = 1
	titleLbl.Position = UDim2.fromOffset(0, 0)
	-- Title and value never share pixels: fixed 76 px right column for value,
	-- long title shrinks (13..12) then truncates.
	titleLbl.Size = UDim2.new(1, -80, 0, 18)
	titleLbl.FontFace = UiTheme.FontFaces.Mono
	titleLbl.TextSize = 13
	titleLbl.TextScaled = true
	titleLbl.TextTruncate = Enum.TextTruncate.AtEnd
	local titleSize = Instance.new("UITextSizeConstraint")
	titleSize.MaxTextSize = 13
	titleSize.MinTextSize = 12
	titleSize.Parent = titleLbl
	titleLbl.TextColor3 = UiTheme.Palette.Bone
	titleLbl.TextXAlignment = Enum.TextXAlignment.Left
	titleLbl.TextYAlignment = Enum.TextYAlignment.Center
	titleLbl.Text = string.upper(label)
	titleLbl.Active = false
	titleLbl.Interactable = false
	titleLbl.Parent = root

	local valueLbl = Instance.new("TextLabel")
	valueLbl.Name = "Value"
	valueLbl.BackgroundTransparency = 1
	valueLbl.AnchorPoint = Vector2.new(1, 0)
	valueLbl.Position = UDim2.new(1, 0, 0, 0)
	valueLbl.Size = UDim2.new(0, 76, 0, 18)
	valueLbl.FontFace = UiTheme.FontFaces.Mono
	valueLbl.TextSize = 13
	valueLbl.TextColor3 = accentCol
	valueLbl.TextXAlignment = Enum.TextXAlignment.Right
	valueLbl.TextYAlignment = Enum.TextYAlignment.Center
	valueLbl.TextTruncate = Enum.TextTruncate.AtEnd
	valueLbl.Text = "0%"
	valueLbl.Active = false
	valueLbl.Interactable = false
	valueLbl.Parent = root

	local track = Instance.new("Frame")
	track.Name = "Track"
	track.Position = UDim2.fromOffset(0, 22)
	track.Size = UDim2.new(1, 0, 0, 10)
	track.BackgroundColor3 = UiTheme.Palette.Bg
	track.BorderSizePixel = 0
	track.ClipsDescendants = true
	track.Parent = root
	ensureCorner(track, 2)
	ensureStroke(track, UiTheme.Palette.Stroke, 1, 0)

	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.Position = UDim2.fromScale(0, 0)
	fill.Size = UDim2.fromScale(0, 1)
	fill.BackgroundColor3 = accentCol
	fill.BorderSizePixel = 0
	fill.Parent = track
	ensureCorner(fill, 2)

	if parent then
		root.Parent = parent
	end

	local lastFrac = -1
	local function setMeter(fraction: number, valueText: string?, colorOverride: Color3?)
		local f = math.clamp(fraction, 0, 1)
		if math.abs(f - lastFrac) > 0.001 then
			lastFrac = f
			if RunService:IsRunning() then
				UiTheme.Tween(fill, { Size = UDim2.fromScale(f, 1) }, 0.12)
			else
				fill.Size = UDim2.fromScale(f, 1)
			end
		end
		if valueText ~= nil then
			valueLbl.Text = valueText
		else
			valueLbl.Text = string.format("%d%%", math.floor(f * 100 + 0.5))
		end
		if colorOverride ~= nil then
			fill.BackgroundColor3 = colorOverride
			valueLbl.TextColor3 = colorOverride
		end
	end

	return root, setMeter
end

-- Factory: Flat terminal hotbar slot with top-left mono index badge and full 1 px Signal stroke selected state.
-- Keeps `IndexBadge`, `IndexLabel`, `Icon`, `ActiveBar` child names for caller compatibility.
-- Returns `(slotButton, setSelected)`.
function UiTheme.MakeSlot(
	parent: Instance?,
	name: string,
	index: number | string,
	iconId: string?
): (TextButton, (selected: boolean) -> ())
	local slot = Instance.new("TextButton")
	slot.Name = name
	slot.Text = ""
	slot.AutoButtonColor = false
	slot.Size = UDim2.fromOffset(64, 64)
	slot.BackgroundColor3 = UiTheme.Palette.Panel
	slot.BackgroundTransparency = PANEL_DEFAULT_TRANS
	slot.BorderSizePixel = 0
	slot.SelectionImageObject = getSelectionBox()

	ensureCorner(slot, 2)
	local stroke = ensureStroke(slot, UiTheme.Palette.Stroke, 1, 0)

	local badge = Instance.new("Frame")
	badge.Name = "IndexBadge"
	badge.Position = UDim2.fromOffset(4, 4)
	badge.Size = UDim2.fromOffset(18, 18)
	badge.BackgroundColor3 = UiTheme.Palette.Bg
	badge.BorderSizePixel = 0
	badge.Active = false
	badge.Interactable = false
	badge.ZIndex = slot.ZIndex + 2
	badge.Parent = slot
	ensureCorner(badge, 2)
	local badgeStroke = ensureStroke(badge, UiTheme.Palette.Stroke, 1, 0)

	local badgeLbl = Instance.new("TextLabel")
	badgeLbl.Name = "IndexLabel"
	badgeLbl.BackgroundTransparency = 1
	badgeLbl.Size = UDim2.fromScale(1, 1)
	badgeLbl.FontFace = UiTheme.FontFaces.Mono
	badgeLbl.TextSize = 12
	badgeLbl.TextColor3 = UiTheme.Palette.Muted
	badgeLbl.Text = tostring(index)
	badgeLbl.Active = false
	badgeLbl.Interactable = false
	badgeLbl.ZIndex = badge.ZIndex + 1
	badgeLbl.Parent = badge

	local icon = Instance.new("ImageLabel")
	icon.Name = "Icon"
	icon.BackgroundTransparency = 1
	icon.AnchorPoint = Vector2.new(0.5, 0.5)
	icon.Position = UDim2.new(0.5, 0, 0.54, 0)
	icon.Size = UDim2.fromScale(0.56, 0.56)
	icon.ScaleType = Enum.ScaleType.Fit
	icon.Image = iconId or ""
	icon.ImageColor3 = UiTheme.Palette.Bone
	icon.Visible = (iconId ~= nil and iconId ~= "")
	icon.Active = false
	icon.Interactable = false
	icon.ZIndex = slot.ZIndex + 1
	icon.Parent = slot

	-- Preserved as a 1 px hairline (hidden by default; selected state uses full 1 px Signal stroke)
	local activeBar = Instance.new("Frame")
	activeBar.Name = "ActiveBar"
	activeBar.AnchorPoint = Vector2.new(0.5, 1)
	activeBar.Position = UDim2.new(0.5, 0, 1, 0)
	activeBar.Size = UDim2.new(1, 0, 0, 1)
	activeBar.BackgroundColor3 = UiTheme.Palette.Signal
	activeBar.BorderSizePixel = 0
	activeBar.Visible = false
	activeBar.Active = false
	activeBar.Interactable = false
	activeBar.ZIndex = slot.ZIndex + 2
	activeBar.Parent = slot

	if parent then
		slot.Parent = parent
	end

	local function setSelected(selected: boolean)
		if selected then
			slot.BackgroundColor3 = UiTheme.Palette.PanelHi
			slot.BackgroundTransparency = 0.04
			stroke.Color = UiTheme.Palette.Signal
			stroke.Thickness = 1
			badgeStroke.Color = UiTheme.Palette.Signal
			badgeLbl.TextColor3 = UiTheme.Palette.Signal
			icon.ImageColor3 = UiTheme.Palette.Signal
			activeBar.Visible = false
		else
			slot.BackgroundColor3 = UiTheme.Palette.Panel
			slot.BackgroundTransparency = PANEL_DEFAULT_TRANS
			stroke.Color = UiTheme.Palette.Stroke
			stroke.Thickness = 1
			badgeStroke.Color = UiTheme.Palette.Stroke
			badgeLbl.TextColor3 = UiTheme.Palette.Muted
			icon.ImageColor3 = UiTheme.Palette.Bone
			activeBar.Visible = false
		end
	end

	return slot, setSelected
end

-- Factory: Flat terminal routing code / status chip ("active" | "done" | "empty").
-- Returns `(chipFrame, setState)` where `setState(state, newText?)`.
function UiTheme.MakeChip(
	parent: Instance?,
	text: string,
	state: ChipState?
): (Frame, (newState: ChipState, newText: string?) -> ())
	local chip = Instance.new("Frame")
	chip.Name = "Chip"
	chip.Size = UDim2.fromOffset(54, 26)
	chip.AutomaticSize = Enum.AutomaticSize.X
	chip.BorderSizePixel = 0

	ensureCorner(chip, 2)
	local stroke = ensureStroke(chip, UiTheme.Palette.Stroke, 1, 0)

	local sizeConstraint = Instance.new("UISizeConstraint")
	sizeConstraint.MinSize = Vector2.new(48, 24)
	sizeConstraint.Parent = chip

	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, 8)
	padding.PaddingRight = UDim.new(0, 8)
	padding.Parent = chip

	local centre = Instance.new("UIListLayout")
	centre.Name = "CentreLayout"
	centre.FillDirection = Enum.FillDirection.Horizontal
	centre.HorizontalAlignment = Enum.HorizontalAlignment.Center
	centre.VerticalAlignment = Enum.VerticalAlignment.Center
	centre.SortOrder = Enum.SortOrder.LayoutOrder
	centre.Parent = chip

	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.BackgroundTransparency = 1
	label.Size = UDim2.fromScale(0, 1)
	label.AutomaticSize = Enum.AutomaticSize.X
	label.FontFace = UiTheme.FontFaces.Mono
	label.TextSize = 13
	label.Text = text
	label.TextXAlignment = Enum.TextXAlignment.Center
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.Active = false
	label.Interactable = false
	label.Parent = chip

	local function setState(newState: ChipState, newText: string?)
		if newText ~= nil then
			label.Text = newText
		end
		if newState == "done" then
			chip.BackgroundColor3 = UiTheme.Palette.Panel
			chip.BackgroundTransparency = PANEL_DEFAULT_TRANS
			stroke.Color = UiTheme.Palette.Signal
			stroke.Thickness = 1
			stroke.Transparency = 0
			label.TextColor3 = UiTheme.Palette.Signal
		elseif newState == "active" then
			chip.BackgroundColor3 = UiTheme.Palette.PanelHi
			chip.BackgroundTransparency = 0.04
			stroke.Color = UiTheme.Palette.Signal
			stroke.Thickness = 1
			stroke.Transparency = 0
			label.TextColor3 = UiTheme.Palette.Bone
		else
			chip.BackgroundColor3 = UiTheme.Palette.Bg
			chip.BackgroundTransparency = 0.1
			stroke.Color = UiTheme.Palette.Stroke
			stroke.Thickness = 1
			stroke.Transparency = 0
			label.TextColor3 = UiTheme.Palette.Muted
		end
	end

	setState(state or "empty", text)

	if parent then
		chip.Parent = parent
	end
	return chip, setState
end

-- Factory: Minimal terminal alert / tip banner: hairline box + text, zero coloured left bar.
function UiTheme.MakeBanner(parent: Instance?, text: string, tone: BannerTone?): Frame
	local resolvedTone: BannerTone = tone or "info"
	local strokeColor = if resolvedTone == "danger"
		then UiTheme.Palette.Danger
		else UiTheme.Palette.Signal
	-- Bone text on Panel (#111315) guarantees WCAG AA/AAA readability (12.48:1) for 13 px banner copy
	local textColor = UiTheme.Palette.Bone

	local banner = Instance.new("Frame")
	banner.Name = "Banner"
	banner.Size = UDim2.new(0, 420, 0, 34)
	banner.BorderSizePixel = 0

	UiTheme.ApplyPanel(banner, {
		cornerRadius = 2,
		strokeColor = strokeColor,
		strokeThickness = 1,
		strokeTransparency = 0,
		bg = UiTheme.Palette.Panel,
		transparency = PANEL_DEFAULT_TRANS,
	})

	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.BackgroundTransparency = 1
	label.Position = UDim2.new(0, 12, 0, 0)
	label.Size = UDim2.new(1, -24, 1, 0)
	label.FontFace = UiTheme.FontFaces.Mono
	label.TextSize = 13
	label.TextColor3 = textColor
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.Text = text
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.Active = false
	label.Interactable = false
	label.ZIndex = banner.ZIndex + 1
	label.Parent = banner

	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MinTextSize = 12
	constraint.MaxTextSize = 16
	constraint.Parent = label

	if parent then
		banner.Parent = parent
	end
	return banner
end

-- Factory (analog layer): small REC dot + mono timecode label (HH:MM:SS).
-- Returns `(badge, startRec, stopRec)`. Updates once per second via a single task.spawn loop (never RenderStepped).
function UiTheme.MakeRecBadge(parent: Instance?): (Frame, () -> (), () -> ())
	local badge = Instance.new("Frame")
	badge.Name = "RecBadge"
	badge.BackgroundTransparency = 1
	badge.BorderSizePixel = 0
	badge.Size = UDim2.fromOffset(0, 22)
	badge.AutomaticSize = Enum.AutomaticSize.X
	badge.Active = false
	badge.Interactable = false

	local layout = Instance.new("UIListLayout")
	layout.Name = "Layout"
	layout.FillDirection = Enum.FillDirection.Horizontal
	layout.HorizontalAlignment = Enum.HorizontalAlignment.Left
	layout.VerticalAlignment = Enum.VerticalAlignment.Center
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Padding = UDim.new(0, 6)
	layout.Parent = badge

	local dot = Instance.new("Frame")
	dot.Name = "Dot"
	dot.LayoutOrder = 1
	dot.Size = UDim2.fromOffset(8, 8)
	dot.BackgroundColor3 = UiTheme.Palette.Danger
	dot.BorderSizePixel = 0
	dot.Active = false
	dot.Interactable = false
	dot.Parent = badge
	-- Circular camcorder REC LED indicator (justified exception to sharp corners per DESIGN.md analog layer)
	local dotCorner = Instance.new("UICorner")
	dotCorner.CornerRadius = UDim.new(1, 0)
	dotCorner.Parent = dot

	local recLbl = Instance.new("TextLabel")
	recLbl.Name = "RecLabel"
	recLbl.LayoutOrder = 2
	recLbl.BackgroundTransparency = 1
	recLbl.BorderSizePixel = 0
	recLbl.Size = UDim2.fromScale(0, 1)
	recLbl.AutomaticSize = Enum.AutomaticSize.X
	recLbl.FontFace = UiTheme.FontFaces.Mono
	recLbl.TextSize = 13
	recLbl.TextColor3 = UiTheme.Palette.Bone
	recLbl.Text = "REC"
	recLbl.TextXAlignment = Enum.TextXAlignment.Left
	recLbl.TextYAlignment = Enum.TextYAlignment.Center
	recLbl.Active = false
	recLbl.Interactable = false
	recLbl.Parent = badge

	local timeLbl = Instance.new("TextLabel")
	timeLbl.Name = "Timecode"
	timeLbl.LayoutOrder = 3
	timeLbl.BackgroundTransparency = 1
	timeLbl.BorderSizePixel = 0
	timeLbl.Size = UDim2.fromScale(0, 1)
	timeLbl.AutomaticSize = Enum.AutomaticSize.X
	timeLbl.FontFace = UiTheme.FontFaces.Mono
	timeLbl.TextSize = 13
	timeLbl.TextColor3 = UiTheme.Palette.Muted
	timeLbl.Text = "00:00:00"
	timeLbl.TextXAlignment = Enum.TextXAlignment.Left
	timeLbl.TextYAlignment = Enum.TextYAlignment.Center
	timeLbl.Active = false
	timeLbl.Interactable = false
	timeLbl.Parent = badge

	if parent then
		badge.Parent = parent
	end

	local running = false
	local destroyed = false
	local runGen = 0
	local elapsedSec = 0

	local function formatTimecode(sec: number): string
		local hrs = math.floor(sec / 3600) % 100
		local mins = math.floor((sec % 3600) / 60)
		local secs = sec % 60
		return string.format("%02d:%02d:%02d", hrs, mins, secs)
	end

	local function stopRec()
		running = false
		runGen += 1
		dot.Visible = true
	end

	local function startRec()
		if running or destroyed then
			return
		end
		running = true
		runGen += 1
		local myGen = runGen
		elapsedSec = 0
		timeLbl.Text = formatTimecode(0)
		dot.Visible = true

		task.spawn(function()
			local hadParent = badge.Parent ~= nil
			while running and runGen == myGen and not destroyed do
				task.wait(1)
				if not running or runGen ~= myGen or destroyed then
					break
				end
				if badge.Parent ~= nil then
					hadParent = true
				elseif hadParent then
					break
				end
				elapsedSec += 1
				timeLbl.Text = formatTimecode(elapsedSec)
				if isReducedMotion() then
					dot.Visible = true
				else
					dot.Visible = (elapsedSec % 2 == 0)
				end
			end
		end)
	end

	badge.Destroying:Connect(function()
		destroyed = true
		stopRec()
	end)

	return badge, startRec, stopRec
end

-- Analog-layer state-entry glitch: one short (default 0.25s) tracking-line + horizontal offset glitch.
-- Strict no-op when GuiService.ReducedMotionEnabled or LocalPlayer:GetAttribute("ReduceFlashing") is true.
-- Never touches Camera properties.
function UiTheme.PlayGlitch(guiObject: GuiObject, durationSec: number?)
	if isReducedMotion() then
		return
	end
	if guiObject == nil or guiObject.Parent == nil then
		return
	end

	local dur = math.clamp(durationSec or 0.25, 0.15, 0.40)
	local token = (glitchTokens[guiObject] or 0) + 1
	glitchTokens[guiObject] = token

	local canOffset = not hasDirectLayout(guiObject.Parent)
	local origPos = glitchOrigPos[guiObject] or guiObject.Position
	if canOffset then
		glitchOrigPos[guiObject] = origPos
	end
	local canInsertLines = not hasDirectLayout(guiObject)

	local lineA: Frame? = nil
	local lineB: Frame? = nil
	if canInsertLines then
		local existingA = guiObject:FindFirstChild("RZ_GlitchLineA")
		if existingA then
			existingA:Destroy()
		end
		local existingB = guiObject:FindFirstChild("RZ_GlitchLineB")
		if existingB then
			existingB:Destroy()
		end

		local a = Instance.new("Frame")
		a.Name = "RZ_GlitchLineA"
		a.BorderSizePixel = 0
		a.BackgroundColor3 = UiTheme.Palette.Bone
		a.BackgroundTransparency = 0.55
		a.Size = UDim2.new(1, 0, 0, 2)
		a.Position = UDim2.fromScale(0, 0.28)
		a.Active = false
		a.Interactable = false
		a.ZIndex = guiObject.ZIndex + 10
		a.Parent = guiObject
		lineA = a

		local b = Instance.new("Frame")
		b.Name = "RZ_GlitchLineB"
		b.BorderSizePixel = 0
		b.BackgroundColor3 = UiTheme.Palette.Signal
		b.BackgroundTransparency = 0.65
		b.Size = UDim2.new(1, 0, 0, 1)
		b.Position = UDim2.fromScale(0, 0.72)
		b.Active = false
		b.Interactable = false
		b.ZIndex = guiObject.ZIndex + 10
		b.Parent = guiObject
		lineB = b
	end

	local steps = {
		{ dx = -4, yA = 0.22, yB = 0.74 },
		{ dx = 5, yA = 0.58, yB = 0.16 },
		{ dx = -2, yA = 0.81, yB = 0.44 },
		{ dx = 3, yA = 0.35, yB = 0.68 },
	}
	local stepTime = dur / #steps

	task.spawn(function()
		for _, step in ipairs(steps) do
			if glitchTokens[guiObject] ~= token or guiObject.Parent == nil then
				break
			end
			if canOffset then
				guiObject.Position = UDim2.new(
					origPos.X.Scale,
					origPos.X.Offset + step.dx,
					origPos.Y.Scale,
					origPos.Y.Offset
				)
			end
			if lineA and lineA.Parent ~= nil then
				lineA.Position = UDim2.fromScale(0, step.yA)
			end
			if lineB and lineB.Parent ~= nil then
				lineB.Position = UDim2.fromScale(0, step.yB)
			end
			task.wait(stepTime)
		end

		if lineA and lineA.Parent ~= nil then
			lineA:Destroy()
		end
		if lineB and lineB.Parent ~= nil then
			lineB:Destroy()
		end
		if glitchTokens[guiObject] == token then
			if guiObject.Parent ~= nil and canOffset then
				guiObject.Position = origPos
			end
			glitchOrigPos[guiObject] = nil
		end
	end)
end

function UiTheme.AttachVignette(parent: Instance, name: string?, transparency: number?, zIndex: number?): ImageLabel
	local imgName = name or "RZ_ThemeVignette"
	local existing = parent:FindFirstChild(imgName)
	local img: ImageLabel
	if existing and existing:IsA("ImageLabel") then
		img = existing
	else
		img = Instance.new("ImageLabel")
		img.Name = imgName
		img.Parent = parent
	end
	img.AnchorPoint = Vector2.new(0, 0)
	img.Position = UDim2.fromScale(0, 0)
	img.Size = UDim2.fromScale(1, 1)
	img.BackgroundTransparency = 1
	img.BorderSizePixel = 0
	img.Image = UiTheme.Textures.Vignette
	img.ImageTransparency = if transparency ~= nil then transparency else 0.45
	img.ScaleType = Enum.ScaleType.Stretch
	img.Active = false
	img.Interactable = false
	img.ZIndex = zIndex or 2
	return img
end

return UiTheme
