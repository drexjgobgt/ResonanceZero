--!strict
-- ReplicatedStorage.RZ_Shared.UiTheme
-- Resonance Zero UI Theme v2 ("Refined RZ"): palette, typography, Refined panels/buttons,
-- reusable HUD/menu components, uploaded icon registry, input mode detection, and tween helpers.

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

-- Palette v2 (v1 keys preserved as aliases mapped to v2 values so existing call sites restyle automatically)
UiTheme.Palette = {
	-- v2 canonical tokens
	Bg = Color3.fromRGB(11, 13, 16),          -- #0B0D10 screen backdrop
	Steel = Color3.fromRGB(21, 25, 31),       -- #15191F panel fill bottom
	SteelHi = Color3.fromRGB(32, 39, 52),     -- #202734 panel fill top / raised
	Stroke = Color3.fromRGB(46, 58, 70),      -- #2E3A46 panel + button outlines
	Teal = Color3.fromRGB(95, 212, 220),      -- #5FD4DC active, primary, progress, glow
	DeepTeal = Color3.fromRGB(31, 110, 120),  -- #1F6E78 primary button bottom, active bg
	Crimson = Color3.fromRGB(200, 40, 58),    -- #C8283A danger, noise high, lives, close
	DeepCrimson = Color3.fromRGB(130, 22, 36),-- #821624 danger button bottom
	Bone = Color3.fromRGB(231, 228, 223),     -- #E7E4DF main text
	Muted = Color3.fromRGB(138, 148, 158),    -- #8A949E secondary text, labels
	Amber = Color3.fromRGB(214, 154, 58),     -- #D69A3A warnings only
	Outline = Color3.fromRGB(11, 13, 16),     -- #0B0D10 icon outlines

	-- v1 backward-compatible aliases
	BgDeep = Color3.fromRGB(11, 13, 16),
	BgPanel = Color3.fromRGB(21, 25, 31),
	BgElevated = Color3.fromRGB(32, 39, 52),
	BorderMuted = Color3.fromRGB(46, 58, 70),
	TealBright = Color3.fromRGB(95, 212, 220),
	CrimsonBright = Color3.fromRGB(200, 40, 58),
	BoneMuted = Color3.fromRGB(138, 148, 158),
	AmberBright = Color3.fromRGB(235, 178, 82),
	Violet = Color3.fromRGB(108, 66, 132),
	Moss = Color3.fromRGB(46, 138, 86),
	MossBright = Color3.fromRGB(82, 200, 126),
}

UiTheme.Textures = {
	GrungePanel = "rbxassetid://124970393216573",
	Scratches = "rbxassetid://102447856777966",
	Scanlines = "rbxassetid://72825412104595",
	FramePanel9 = "rbxassetid://78374966246924",
	Vignette = "rbxassetid://129551346413845",
}

-- Uploaded Refined RZ 256x256 transparent icons (design/ui/icons/assets.json)
UiTheme.Icons = {
	heartFull = "rbxassetid://108953783598863",
	heartEmpty = "rbxassetid://73959452094495",
	flashlight = "rbxassetid://109722024784212",
	flashlightStandard = "rbxassetid://109722024784212",
	flashlightVintage = "rbxassetid://119814617029704",
	flashlightMilitary = "rbxassetid://134571773054030",
	flashlightEcho = "rbxassetid://123809526210214",
	tuner = "rbxassetid://105786623619197",
	keycard = "rbxassetid://75898928847857",
	crouch = "rbxassetid://87901356161122",
	play = "rbxassetid://122392881527643",
	shop = "rbxassetid://123484491386423",
	inventory = "rbxassetid://119717864388846",
	squad = "rbxassetid://110243830960938",
	archive = "rbxassetid://95497934001399",
	fieldManual = "rbxassetid://104801847483434",
	settings = "rbxassetid://82151129074044",
	spectate = "rbxassetid://120758717854654",
	reticle = "rbxassetid://129029882907184",
	timer = "rbxassetid://94517508364294",
	credit = "rbxassetid://113480373386785",
	rare = "rbxassetid://111676432969351",
	close = "rbxassetid://88773353113920",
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

-- Legacy Enum.Font table (safe for direct `.Font = UiTheme.Fonts.*` assignments in existing code)
UiTheme.Fonts = {
	Title = Enum.Font.Merriweather,
	Header = Enum.Font.GothamBold,
	Body = Enum.Font.BuilderSans,
	BodyBold = Enum.Font.BuilderSansBold,
	Mono = Enum.Font.RobotoMono,
}

-- v2 FontFace objects for `.FontFace = UiTheme.FontFaces.*` (used by ApplyTitle/Header/Body/Mono & Make*)
UiTheme.FontFaces = {
	Title = makeFontFace("Merriweather", Enum.FontWeight.Bold, Enum.Font.SpecialElite),
	Header = makeFontFace("Montserrat", Enum.FontWeight.Bold, Enum.Font.GothamBold),
	HeaderHeavy = makeFontFace("Montserrat", Enum.FontWeight.ExtraBold, Enum.Font.GothamBlack),
	Button = makeFontFace("Montserrat", Enum.FontWeight.ExtraBold, Enum.Font.GothamBold),
	Body = makeFontFace("BuilderSans", Enum.FontWeight.Regular, Enum.Font.BuilderSans),
	BodyBold = makeFontFace("BuilderSans", Enum.FontWeight.Bold, Enum.Font.BuilderSansBold),
	Mono = makeFontFace("RobotoMono", Enum.FontWeight.Bold, Enum.Font.RobotoMono),
}

-- Gradient multiplier from SteelHi (#202734) down to Steel (#15191F)
local STEEL_GRADIENT_BOTTOM = Color3.new(21 / 32, 25 / 39, 31 / 52)
local SECONDARY_BTN_TOP = Color3.fromRGB(40, 49, 66)
local SECONDARY_GRADIENT_BOTTOM = Color3.new(21 / 40, 25 / 49, 31 / 66)
local PRIMARY_GRADIENT_BOTTOM = Color3.new(31 / 95, 110 / 212, 120 / 220)
local DANGER_GRADIENT_BOTTOM = Color3.new(130 / 200, 22 / 40, 36 / 58)
local LEGACY_GRADIENT_BOTTOM = Color3.new(0.64, 0.64, 0.68)

local WHITE = Color3.new(1, 1, 1)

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

local function ensureVerticalGradient(parent: GuiObject, bottomMultiplier: Color3): UIGradient
	local existing = parent:FindFirstChild("RZ_ThemeGradient")
	local grad: UIGradient
	if existing and existing:IsA("UIGradient") then
		grad = existing
	else
		grad = Instance.new("UIGradient")
		grad.Name = "RZ_ThemeGradient"
		grad.Parent = parent
	end
	grad.Rotation = 90
	grad.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, WHITE),
		ColorSequenceKeypoint.new(1, bottomMultiplier),
	})
	return grad
end

local function ensureTextureLayer(
	parent: GuiObject,
	name: string,
	imageId: string,
	scaleType: Enum.ScaleType,
	transparency: number,
	zIndex: number,
	tileSize: UDim2?,
	colorTint: Color3?
): ImageLabel
	local existing = parent:FindFirstChild(name)
	local img: ImageLabel
	if existing and existing:IsA("ImageLabel") then
		img = existing
	else
		img = Instance.new("ImageLabel")
		img.Name = name
		img.Parent = parent
	end
	img.AnchorPoint = Vector2.new(0, 0)
	img.Position = UDim2.fromScale(0, 0)
	img.Size = UDim2.fromScale(1, 1)
	img.BackgroundTransparency = 1
	img.BorderSizePixel = 0
	img.Image = imageId
	img.ImageColor3 = colorTint or Color3.fromRGB(200, 206, 214)
	img.ImageTransparency = transparency
	img.ScaleType = scaleType
	if tileSize then
		img.TileSize = tileSize
	end
	img.Active = false
	img.Interactable = false
	img.ZIndex = zIndex
	return img
end

-- Darkens a vivid gameplay identity color onto dark steel (25% blend by default)
function UiTheme.DarkTint(accent: Color3, mix: number?): Color3
	return UiTheme.Palette.Steel:Lerp(accent, math.clamp(mix or 0.25, 0, 0.45))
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

-- Quick tactile scale-pop for state changes (idempotent UIScale reuse, zero per-frame loops)
function UiTheme.Pop(obj: GuiObject, scalePeak: number?, duration: number?)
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

	local peak = scalePeak or 1.07
	local total = duration or 0.16
	local upTime = total * 0.38
	local downTime = total * 0.62

	local upTween = UiTheme.Tween(uiScale, { Scale = peak }, upTime, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
	upTween.Completed:Once(function(state: Enum.PlaybackState)
		if state == Enum.PlaybackState.Completed and uiScale.Parent ~= nil then
			UiTheme.Tween(uiScale, { Scale = 1 }, downTime, Enum.EasingStyle.Back, Enum.EasingDirection.Out)
		end
	end)
end

-- Input mode detection per Roblox PreferredInput best practices
function UiTheme.GetPreferredInput(): InputMode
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
	if ok then
		return conn
	end
	return nil
end

-- Helper to get a human-readable key label via UserInputService:GetStringForKeyCode()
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
	elseif keyCode == Enum.KeyCode.Space then
		return "SPACE"
	elseif keyCode == Enum.KeyCode.Escape then
		return "ESC"
	elseif keyCode == Enum.KeyCode.Tab then
		return "TAB"
	end
	return string.upper(keyCode.Name)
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
	label.TextColor3 = color or UiTheme.Palette.Teal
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

-- Refined RZ panel: vertical dark steel gradient (#202734 -> #15191F), UICorner 8, UIStroke #2E3A46 1px,
-- optional thin top accent bar (`opts.accentTop`), subtle grunge only when explicitly enabled. Idempotent.
function UiTheme.ApplyPanel(frame: GuiObject, opts: PanelOpts?)
	local o = opts or ({} :: PanelOpts)
	local bgTrans = if o.transparency ~= nil then o.transparency else 0.06
	local radius = if o.cornerRadius ~= nil then o.cornerRadius else 8

	-- Preserve exact #202734 -> #15191F vertical steel gradient while staying resilient to post-call BackgroundColor3 edits
	local topBg: Color3
	local gradBottom: Color3
	if o.bgTop ~= nil then
		topBg = o.bgTop
		gradBottom = STEEL_GRADIENT_BOTTOM
	elseif o.bg == nil or o.bg == UiTheme.Palette.Steel then
		topBg = UiTheme.Palette.SteelHi
		gradBottom = STEEL_GRADIENT_BOTTOM
	elseif o.bg == UiTheme.Palette.Bg then
		topBg = Color3.fromRGB(20, 24, 32)
		gradBottom = Color3.new(11 / 20, 13 / 24, 16 / 32)
	else
		topBg = o.bg:Lerp(WHITE, 0.06)
		gradBottom = LEGACY_GRADIENT_BOTTOM
	end

	frame.BackgroundColor3 = topBg
	frame.BackgroundTransparency = bgTrans
	frame.BorderSizePixel = 0

	ensureCorner(frame, radius)
	ensureVerticalGradient(frame, gradBottom)

	local strokeColor: Color3
	local strokeTrans: number
	if o.strokeColor ~= nil then
		strokeColor = o.strokeColor
		strokeTrans = if o.strokeTransparency ~= nil then o.strokeTransparency else 0
	elseif o.accent ~= nil then
		strokeColor = o.accent
		strokeTrans = if o.strokeTransparency ~= nil
			then o.strokeTransparency
			else (if o.accent == UiTheme.Palette.Stroke then 0 else 0.35)
	else
		strokeColor = UiTheme.Palette.Stroke
		strokeTrans = if o.strokeTransparency ~= nil then o.strokeTransparency else 0
	end
	ensureStroke(frame, strokeColor, o.strokeThickness or 1, strokeTrans)

	-- Clean up or mute legacy heavy grunge/scratches layers if present
	local legacyGrunge = frame:FindFirstChild("GrungeBg")
	if legacyGrunge and legacyGrunge:IsA("ImageLabel") then
		legacyGrunge.ImageTransparency = 0.94
		legacyGrunge.BackgroundTransparency = 1
		legacyGrunge.Active = false
		legacyGrunge.Interactable = false
	end

	local oldScratches = frame:FindFirstChild("RZ_ThemeScratches")
	if oldScratches and oldScratches:IsA("ImageLabel") then
		oldScratches.Visible = (o.withScratches == true)
		oldScratches.ImageTransparency = 0.94
	end

	local oldFrame9 = frame:FindFirstChild("RZ_ThemeFrame9")
	if oldFrame9 and oldFrame9:IsA("ImageLabel") then
		oldFrame9.Visible = false
	end

	if hasDirectLayout(frame) then
		return
	end

	local baseZ = frame.ZIndex
	for _, child in ipairs(frame:GetChildren()) do
		if child:IsA("GuiObject") and string.sub(child.Name, 1, 8) ~= "RZ_Theme" and child.Name ~= "GrungeBg" then
			if child.ZIndex <= baseZ then
				child.ZIndex = baseZ + 1
			end
		end
	end

	-- Optional thin top accent line (default Teal)
	local existingAccentTop = frame:FindFirstChild("RZ_ThemeAccentTop")
	if o.accentTop then
		local bar: Frame
		if existingAccentTop and existingAccentTop:IsA("Frame") then
			bar = existingAccentTop
		else
			bar = Instance.new("Frame")
			bar.Name = "RZ_ThemeAccentTop"
			bar.Parent = frame
		end
		bar.AnchorPoint = Vector2.new(0.5, 0)
		bar.Position = UDim2.new(0.5, 0, 0, 0)
		bar.Size = UDim2.new(1, -math.max(12, radius * 2), 0, 2)
		bar.BorderSizePixel = 0
		bar.BackgroundColor3 = if typeof(o.accentTop) == "Color3" then o.accentTop else UiTheme.Palette.Teal
		bar.BackgroundTransparency = 0.15
		bar.Active = false
		bar.Interactable = false
		bar.ZIndex = baseZ + 2
	elseif existingAccentTop then
		existingAccentTop:Destroy()
	end

	-- Optional ultra-subtle grunge (>= 0.92 transparency) only if explicitly requested
	local existingGrunge = frame:FindFirstChild("RZ_ThemeGrunge")
	if o.withGrunge == true then
		local g = ensureTextureLayer(
			frame,
			"RZ_ThemeGrunge",
			UiTheme.Textures.GrungePanel,
			Enum.ScaleType.Tile,
			0.92,
			baseZ,
			UDim2.fromOffset(256, 256),
			Color3.fromRGB(180, 190, 200)
		)
		g.Visible = true
	elseif existingGrunge and existingGrunge:IsA("ImageLabel") then
		existingGrunge.Visible = false
	end

	local existingScan = frame:FindFirstChild("RZ_ThemeScanlines")
	if o.withScanlines == true then
		local s = ensureTextureLayer(
			frame,
			"RZ_ThemeScanlines",
			UiTheme.Textures.Scanlines,
			Enum.ScaleType.Tile,
			0.92,
			baseZ,
			UDim2.fromOffset(128, 128),
			Color3.fromRGB(175, 195, 205)
		)
		s.Visible = true
	elseif existingScan and existingScan:IsA("ImageLabel") then
		existingScan.Visible = false
	end
end

-- Refined raised button: vertical gradient body, 1px border stroke, top 2px specular highlight,
-- 3px bottom housing shadow, UICorner 6, hover +8% brighten (0.08s), press shift down 2px (0.08s).
-- Backward compatible with `(btn, accent, opts)` and supports `opts.variant` ("primary"|"secondary"|"danger"|"ghost").
function UiTheme.ApplyButton(btn: GuiButton, accent: Color3?, opts: ButtonOpts?)
	local o = opts or ({} :: ButtonOpts)
	local variant = o.variant
	local radius = if o.cornerRadius ~= nil then o.cornerRadius else 6

	local topBg: Color3
	local gradBottom: Color3
	local bgTrans = 0
	local hoverTrans = 0
	local strokeCol: Color3
	local strokeTrans = 0
	local textCol: Color3
	local showSpecular = true
	local showShadow = true

	if variant == "primary" then
		topBg = UiTheme.Palette.Teal
		gradBottom = PRIMARY_GRADIENT_BOTTOM
		strokeCol = o.strokeColor or Color3.fromRGB(135, 232, 238)
		strokeTrans = 0.25
		textCol = o.textColor or UiTheme.Palette.Bg
	elseif variant == "secondary" then
		topBg = SECONDARY_BTN_TOP
		gradBottom = SECONDARY_GRADIENT_BOTTOM
		strokeCol = o.strokeColor or UiTheme.Palette.Stroke
		strokeTrans = 0
		textCol = o.textColor or UiTheme.Palette.Bone
	elseif variant == "danger" then
		topBg = UiTheme.Palette.Crimson
		gradBottom = DANGER_GRADIENT_BOTTOM
		strokeCol = o.strokeColor or Color3.fromRGB(232, 96, 110)
		strokeTrans = 0.25
		textCol = o.textColor or UiTheme.Palette.Bone
	elseif variant == "ghost" then
		topBg = UiTheme.Palette.SteelHi
		gradBottom = STEEL_GRADIENT_BOTTOM
		bgTrans = 0.86
		hoverTrans = 0.64
		strokeCol = o.strokeColor or UiTheme.Palette.Stroke
		strokeTrans = 0.42
		textCol = o.textColor or UiTheme.Palette.Bone
		showSpecular = false
		showShadow = false
	else
		-- Backward-compatible legacy `(btn, accent, opts)` mode restyled as Refined raised steel
		local col = accent or UiTheme.Palette.Teal
		local fillMix = if o.fillMix ~= nil then o.fillMix else 0.18
		topBg = UiTheme.DarkTint(col, fillMix):Lerp(WHITE, 0.06)
		gradBottom = LEGACY_GRADIENT_BOTTOM
		strokeCol = o.strokeColor or col
		strokeTrans = if col == UiTheme.Palette.Stroke then 0 else 0.2
		textCol = o.textColor or UiTheme.Palette.Bone
	end

	btn.BackgroundColor3 = topBg
	btn.BackgroundTransparency = bgTrans
	btn.BorderSizePixel = 0
	btn.AutoButtonColor = false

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

	-- Keep MakeButton's Label child synchronized when ApplyButton is re-invoked with a new variant
	local innerLabel = btn:FindFirstChild("Label")
	if innerLabel and innerLabel:IsA("TextLabel") then
		innerLabel.TextColor3 = textCol
	end

	ensureCorner(btn, radius)
	ensureStroke(btn, strokeCol, o.strokeThickness or 1, strokeTrans)
	ensureVerticalGradient(btn, gradBottom)

	-- Hide legacy v1 grunge/scratches if present from older builds
	local oldGrunge = btn:FindFirstChild("RZ_ThemeGrunge")
	if oldGrunge and oldGrunge:IsA("ImageLabel") then
		oldGrunge.Visible = false
	end
	local oldScratches = btn:FindFirstChild("RZ_ThemeScratches")
	if oldScratches and oldScratches:IsA("ImageLabel") then
		oldScratches.Visible = false
	end

	if not hasDirectLayout(btn) then
		local baseZ = btn.ZIndex
		for _, child in ipairs(btn:GetChildren()) do
			if child:IsA("GuiObject") and string.sub(child.Name, 1, 8) ~= "RZ_Theme" then
				if child.ZIndex <= baseZ then
					child.ZIndex = baseZ + 2
				end
			end
		end

		-- Top 2px specular highlight strip (white at 0.85 transparency)
		local existingSpec = btn:FindFirstChild("RZ_ThemeSpecular")
		if showSpecular then
			local spec: Frame
			if existingSpec and existingSpec:IsA("Frame") then
				spec = existingSpec
			else
				spec = Instance.new("Frame")
				spec.Name = "RZ_ThemeSpecular"
				spec.Parent = btn
			end
			spec.AnchorPoint = Vector2.new(0.5, 0)
			spec.Position = UDim2.new(0.5, 0, 0, 1)
			spec.Size = UDim2.new(1, -10, 0, 2)
			spec.BackgroundColor3 = WHITE
			spec.BackgroundTransparency = 0.85
			spec.BorderSizePixel = 0
			spec.Active = false
			spec.Interactable = false
			spec.ZIndex = baseZ + 1
			ensureCorner(spec, 2)
		elseif existingSpec then
			existingSpec:Destroy()
		end

		-- Bottom 3px dark housing shadow lip beneath the button
		local existingShadow = btn:FindFirstChild("RZ_ThemeShadow")
		if showShadow then
			local shadow: Frame
			if existingShadow and existingShadow:IsA("Frame") then
				shadow = existingShadow
			else
				shadow = Instance.new("Frame")
				shadow.Name = "RZ_ThemeShadow"
				shadow.Parent = btn
			end
			shadow.AnchorPoint = Vector2.new(0.5, 0)
			shadow.Position = UDim2.new(0.5, 0, 1, 0)
			shadow.Size = UDim2.new(1, -4, 0, 3)
			shadow.BackgroundColor3 = UiTheme.Palette.Bg
			shadow.BackgroundTransparency = 0.2
			shadow.BorderSizePixel = 0
			shadow.Active = false
			shadow.Interactable = false
			shadow.ZIndex = baseZ
			ensureCorner(shadow, 3)
		elseif existingShadow then
			existingShadow:Destroy()
		end
	end

	-- Store live base colors/transparencies on attributes so repeated ApplyButton calls stay in sync
	btn:SetAttribute("RZ_BaseBgR", topBg.R)
	btn:SetAttribute("RZ_BaseBgG", topBg.G)
	btn:SetAttribute("RZ_BaseBgB", topBg.B)
	btn:SetAttribute("RZ_BaseTrans", bgTrans)
	btn:SetAttribute("RZ_HoverTrans", hoverTrans)

	if btn:GetAttribute("RZ_ThemeButtonBound") ~= true then
		btn:SetAttribute("RZ_ThemeButtonBound", true)
		local isPressed = false
		local restPosition: UDim2? = nil
		local usingLayoutPress = false

		local function getBaseColor(): Color3
			local r = tonumber(btn:GetAttribute("RZ_BaseBgR")) or topBg.R
			local g = tonumber(btn:GetAttribute("RZ_BaseBgG")) or topBg.G
			local b = tonumber(btn:GetAttribute("RZ_BaseBgB")) or topBg.B
			return Color3.new(r, g, b)
		end

		local function releasePress()
			if not isPressed then
				return
			end
			isPressed = false
			if usingLayoutPress then
				local pScale = btn:FindFirstChild("RZ_ThemePressScale")
				if pScale and pScale:IsA("UIScale") then
					UiTheme.Tween(pScale, { Scale = 1 }, 0.08)
				end
			elseif restPosition ~= nil then
				UiTheme.Tween(btn, { Position = restPosition }, 0.08)
				restPosition = nil
			end
			local shadow = btn:FindFirstChild("RZ_ThemeShadow")
			if shadow and shadow:IsA("Frame") then
				UiTheme.Tween(shadow, { Size = UDim2.new(1, -4, 0, 3) }, 0.08)
			end
		end

		btn.MouseEnter:Connect(function()
			if not btn.Active then
				return
			end
			local base = getBaseColor()
			local hTrans = tonumber(btn:GetAttribute("RZ_HoverTrans")) or 0
			UiTheme.Tween(btn, {
				BackgroundColor3 = base:Lerp(WHITE, 0.08),
				BackgroundTransparency = hTrans,
			}, 0.08)
		end)

		btn.MouseLeave:Connect(function()
			releasePress()
			local base = getBaseColor()
			local bTrans = tonumber(btn:GetAttribute("RZ_BaseTrans")) or 0
			UiTheme.Tween(btn, {
				BackgroundColor3 = base,
				BackgroundTransparency = bTrans,
			}, 0.08)
		end)

		btn.MouseButton1Down:Connect(function()
			if not btn.Active or isPressed then
				return
			end
			isPressed = true
			usingLayoutPress = hasDirectLayout(btn.Parent)
			if usingLayoutPress then
				local pScale = btn:FindFirstChild("RZ_ThemePressScale")
				local uiScale: UIScale
				if pScale and pScale:IsA("UIScale") then
					uiScale = pScale
				else
					uiScale = Instance.new("UIScale")
					uiScale.Name = "RZ_ThemePressScale"
					uiScale.Scale = 1
					uiScale.Parent = btn
				end
				UiTheme.Tween(uiScale, { Scale = 0.97 }, 0.08)
			else
				local cur = btn.Position
				restPosition = cur
				UiTheme.Tween(btn, {
					Position = UDim2.new(cur.X.Scale, cur.X.Offset, cur.Y.Scale, cur.Y.Offset + 2),
				}, 0.08)
			end
			local shadow = btn:FindFirstChild("RZ_ThemeShadow")
			if shadow and shadow:IsA("Frame") then
				UiTheme.Tween(shadow, { Size = UDim2.new(1, -4, 0, 1) }, 0.08)
			end
		end)

		btn.MouseButton1Up:Connect(function()
			releasePress()
		end)
	end
end

-- Factory: Refined raised TextButton with direct `Icon` (ImageLabel) and `Label` (TextLabel) children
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
	icon.Size = UDim2.fromOffset(26, 26)
	icon.ScaleType = Enum.ScaleType.Fit
	icon.Image = iconId or ""
	icon.Visible = hasIcon
	icon.Active = false
	icon.Interactable = false
	icon.ZIndex = btn.ZIndex + 2
	icon.Parent = btn

	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.BackgroundTransparency = 1
	label.BorderSizePixel = 0
	label.Text = text
	label.FontFace = UiTheme.FontFaces.Button
	label.TextSize = 16
	label.TextColor3 = btn.TextColor3
	label.TextXAlignment = if hasIcon then Enum.TextXAlignment.Left else Enum.TextXAlignment.Center
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.Position = if hasIcon then UDim2.new(0, 50, 0, 0) else UDim2.new(0, 12, 0, 0)
	label.Size = if hasIcon then UDim2.new(1, -62, 1, 0) else UDim2.new(1, -24, 1, 0)
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.Active = false
	label.Interactable = false
	label.ZIndex = btn.ZIndex + 2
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

-- Factory: Horror Stories-style steel keycap pill/square with mono bold label
function UiTheme.MakeKeycap(parent: Instance?, keyText: string): Frame
	local cap = Instance.new("Frame")
	cap.Name = "Keycap_" .. keyText
	cap.Size = UDim2.fromOffset(26, 26)
	cap.AutomaticSize = Enum.AutomaticSize.X
	cap.BackgroundColor3 = UiTheme.Palette.SteelHi
	cap.BackgroundTransparency = 0
	cap.BorderSizePixel = 0

	ensureCorner(cap, 5)
	ensureVerticalGradient(cap, STEEL_GRADIENT_BOTTOM)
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
	label.Text = keyText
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

-- Factory: Recessed progress/resource meter (NOISE / STAMINA style).
-- Returns `(meterFrame, setMeter)` where `setMeter(fraction, valueText?, colorOverride?)`.
function UiTheme.MakeMeter(
	parent: Instance?,
	name: string,
	label: string,
	color: Color3?
): (Frame, (fraction: number, valueText: string?, colorOverride: Color3?) -> ())
	local accentCol = color or UiTheme.Palette.Teal

	local root = Instance.new("Frame")
	root.Name = name
	root.BackgroundTransparency = 1
	root.BorderSizePixel = 0
	root.Size = UDim2.new(1, 0, 0, 38)

	local titleLbl = Instance.new("TextLabel")
	titleLbl.Name = "Label"
	titleLbl.BackgroundTransparency = 1
	titleLbl.Position = UDim2.fromOffset(0, 0)
	-- Title and value never share pixels: the value gets a fixed 76 px column on the right,
	-- and long title text (HUD warnings) shrinks to 8 px before it truncates.
	titleLbl.Size = UDim2.new(1, -80, 0, 18)
	titleLbl.FontFace = UiTheme.FontFaces.Header
	titleLbl.TextSize = 13
	titleLbl.TextScaled = true
	titleLbl.TextTruncate = Enum.TextTruncate.AtEnd
	local titleSize = Instance.new("UITextSizeConstraint")
	titleSize.MaxTextSize = 13
	titleSize.MinTextSize = 8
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
	valueLbl.Text = "0%"
	valueLbl.Active = false
	valueLbl.Interactable = false
	valueLbl.Parent = root

	local track = Instance.new("Frame")
	track.Name = "Track"
	track.Position = UDim2.fromOffset(0, 22)
	track.Size = UDim2.new(1, 0, 0, 12)
	track.BackgroundColor3 = UiTheme.Palette.Bg
	track.BorderSizePixel = 0
	track.ClipsDescendants = true
	track.Parent = root
	ensureCorner(track, 6)
	ensureStroke(track, UiTheme.Palette.Stroke, 1, 0)

	local fill = Instance.new("Frame")
	fill.Name = "Fill"
	fill.Position = UDim2.fromScale(0, 0)
	fill.Size = UDim2.fromScale(0, 1)
	fill.BackgroundColor3 = accentCol
	fill.BorderSizePixel = 0
	fill.Parent = track
	ensureCorner(fill, 6)

	local fillGrad = Instance.new("UIGradient")
	fillGrad.Name = "RZ_ThemeGradient"
	fillGrad.Rotation = 0
	fillGrad.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0, Color3.fromRGB(165, 168, 174)),
		ColorSequenceKeypoint.new(1, WHITE),
	})
	fillGrad.Parent = fill

	if parent then
		root.Parent = parent
	end

	local lastFrac = -1
	local function setMeter(fraction: number, valueText: string?, colorOverride: Color3?)
		local f = math.clamp(fraction, 0, 1)
		if math.abs(f - lastFrac) > 0.001 then
			lastFrac = f
			UiTheme.Tween(fill, { Size = UDim2.fromScale(f, 1) }, 0.12)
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

-- Factory: 99 Nights-style hotbar slot with top-left keycap index badge and teal selected state.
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
	slot.BackgroundColor3 = UiTheme.Palette.SteelHi
	slot.BorderSizePixel = 0

	ensureCorner(slot, 8)
	ensureVerticalGradient(slot, STEEL_GRADIENT_BOTTOM)
	local stroke = ensureStroke(slot, UiTheme.Palette.Stroke, 1, 0)

	local badge = Instance.new("Frame")
	badge.Name = "IndexBadge"
	badge.Position = UDim2.fromOffset(5, 5)
	badge.Size = UDim2.fromOffset(20, 20)
	badge.BackgroundColor3 = UiTheme.Palette.Bg
	badge.BorderSizePixel = 0
	badge.Active = false
	badge.Interactable = false
	badge.ZIndex = slot.ZIndex + 2
	badge.Parent = slot
	ensureCorner(badge, 4)
	local badgeStroke = ensureStroke(badge, UiTheme.Palette.Stroke, 1, 0)

	local badgeLbl = Instance.new("TextLabel")
	badgeLbl.Name = "IndexLabel"
	badgeLbl.BackgroundTransparency = 1
	badgeLbl.Size = UDim2.fromScale(1, 1)
	badgeLbl.FontFace = UiTheme.FontFaces.Mono
	badgeLbl.TextSize = 12
	badgeLbl.TextColor3 = UiTheme.Palette.Bone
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
	icon.Size = UDim2.fromScale(0.62, 0.62)
	icon.ScaleType = Enum.ScaleType.Fit
	icon.Image = iconId or ""
	icon.Visible = (iconId ~= nil and iconId ~= "")
	icon.Active = false
	icon.Interactable = false
	icon.ZIndex = slot.ZIndex + 1
	icon.Parent = slot

	local activeBar = Instance.new("Frame")
	activeBar.Name = "ActiveBar"
	activeBar.AnchorPoint = Vector2.new(0.5, 1)
	activeBar.Position = UDim2.new(0.5, 0, 1, 4)
	activeBar.Size = UDim2.new(0.68, 0, 0, 3)
	activeBar.BackgroundColor3 = UiTheme.Palette.Teal
	activeBar.BorderSizePixel = 0
	activeBar.Visible = false
	activeBar.Active = false
	activeBar.Interactable = false
	activeBar.ZIndex = slot.ZIndex + 2
	activeBar.Parent = slot
	ensureCorner(activeBar, 2)

	if parent then
		slot.Parent = parent
	end

	local selectedBg = Color3.fromRGB(28, 66, 74)
	local function setSelected(selected: boolean)
		if selected then
			slot.BackgroundColor3 = selectedBg
			stroke.Color = UiTheme.Palette.Teal
			stroke.Thickness = 2
			badgeStroke.Color = UiTheme.Palette.Teal
			badgeLbl.TextColor3 = UiTheme.Palette.Teal
			activeBar.Visible = true
		else
			slot.BackgroundColor3 = UiTheme.Palette.SteelHi
			stroke.Color = UiTheme.Palette.Stroke
			stroke.Thickness = 1
			badgeStroke.Color = UiTheme.Palette.Stroke
			badgeLbl.TextColor3 = UiTheme.Palette.Bone
			activeBar.Visible = false
		end
	end

	return slot, setSelected
end

-- Factory: Routing code / status chip ("active" | "done" | "empty").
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

	ensureCorner(chip, 5)
	local stroke = ensureStroke(chip, UiTheme.Palette.Stroke, 1, 0)

	local sizeConstraint = Instance.new("UISizeConstraint")
	sizeConstraint.MinSize = Vector2.new(48, 24)
	sizeConstraint.Parent = chip

	local padding = Instance.new("UIPadding")
	padding.PaddingLeft = UDim.new(0, 8)
	padding.PaddingRight = UDim.new(0, 8)
	padding.Parent = chip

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
			chip.BackgroundColor3 = Color3.fromRGB(18, 44, 50)
			stroke.Color = UiTheme.Palette.Teal
			stroke.Thickness = 1.5
			stroke.Transparency = 0
			label.TextColor3 = UiTheme.Palette.Teal
		elseif newState == "active" then
			chip.BackgroundColor3 = UiTheme.Palette.SteelHi
			stroke.Color = UiTheme.Palette.Bone
			stroke.Thickness = 1.5
			stroke.Transparency = 0
			label.TextColor3 = UiTheme.Palette.Bone
		else
			chip.BackgroundColor3 = Color3.fromRGB(15, 19, 24)
			stroke.Color = UiTheme.Palette.Stroke
			stroke.Thickness = 1
			stroke.Transparency = 0.15
			label.TextColor3 = UiTheme.Palette.Muted
		end
	end

	setState(state or "empty", text)

	if parent then
		chip.Parent = parent
	end
	return chip, setState
end

-- Factory: Thin tip / alert banner with colored left bar ("info" teal, "danger" crimson, "warn" amber).
function UiTheme.MakeBanner(parent: Instance?, text: string, tone: BannerTone?): Frame
	local resolvedTone: BannerTone = tone or "info"
	local barColor = if resolvedTone == "danger"
		then UiTheme.Palette.Crimson
		elseif resolvedTone == "warn" then UiTheme.Palette.Amber
		else UiTheme.Palette.Teal

	local banner = Instance.new("Frame")
	banner.Name = "Banner"
	banner.Size = UDim2.new(0, 420, 0, 34)
	banner.BorderSizePixel = 0

	UiTheme.ApplyPanel(banner, {
		cornerRadius = 6,
		strokeColor = barColor,
		strokeThickness = 1,
		strokeTransparency = if resolvedTone == "danger" then 0.25 else 0.55,
		bg = if resolvedTone == "danger" then UiTheme.DarkTint(UiTheme.Palette.Crimson, 0.2) else UiTheme.Palette.Steel,
	})

	local bar = Instance.new("Frame")
	bar.Name = "AccentBar"
	bar.AnchorPoint = Vector2.new(0, 0.5)
	bar.Position = UDim2.new(0, 5, 0.5, 0)
	bar.Size = UDim2.new(0, 4, 1, -10)
	bar.BackgroundColor3 = barColor
	bar.BorderSizePixel = 0
	bar.Active = false
	bar.Interactable = false
	bar.ZIndex = banner.ZIndex + 2
	bar.Parent = banner
	ensureCorner(bar, 2)

	local label = Instance.new("TextLabel")
	label.Name = "Label"
	label.BackgroundTransparency = 1
	label.Position = UDim2.new(0, 18, 0, 0)
	label.Size = UDim2.new(1, -28, 1, 0)
	label.FontFace = UiTheme.FontFaces.BodyBold
	label.TextSize = 14
	label.TextColor3 = UiTheme.Palette.Bone
	label.TextXAlignment = Enum.TextXAlignment.Left
	label.TextYAlignment = Enum.TextYAlignment.Center
	label.Text = text
	label.TextTruncate = Enum.TextTruncate.AtEnd
	label.Active = false
	label.Interactable = false
	label.ZIndex = banner.ZIndex + 2
	label.Parent = banner

	local constraint = Instance.new("UITextSizeConstraint")
	constraint.MinTextSize = 12
	constraint.MaxTextSize = 18
	constraint.Parent = label

	if parent then
		banner.Parent = parent
	end
	return banner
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
