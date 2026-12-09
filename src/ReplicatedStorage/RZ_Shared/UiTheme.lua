--!strict
-- ReplicatedStorage.RZ_Shared.UiTheme
-- Shared dark horror textured UI palette and styling helpers for all Resonance Zero screens.

local UiTheme = {}

UiTheme.Palette = {
	BgDeep = Color3.fromRGB(10, 11, 13),
	BgPanel = Color3.fromRGB(14, 15, 18),
	BgElevated = Color3.fromRGB(18, 19, 23),
	Crimson = Color3.fromRGB(140, 28, 36),
	CrimsonBright = Color3.fromRGB(188, 44, 54),
	Amber = Color3.fromRGB(168, 96, 32),
	AmberBright = Color3.fromRGB(214, 136, 52),
	Teal = Color3.fromRGB(40, 130, 128),
	TealBright = Color3.fromRGB(78, 182, 184),
	Violet = Color3.fromRGB(92, 52, 110),
	Moss = Color3.fromRGB(46, 128, 76),
	MossBright = Color3.fromRGB(82, 186, 116),
	Bone = Color3.fromRGB(205, 200, 186),
	BoneMuted = Color3.fromRGB(138, 134, 124),
	BorderMuted = Color3.fromRGB(58, 60, 64),
}

UiTheme.Textures = {
	GrungePanel = "rbxassetid://124970393216573",
	Scratches = "rbxassetid://102447856777966",
	Scanlines = "rbxassetid://72825412104595",
	FramePanel9 = "rbxassetid://78374966246924",
	Vignette = "rbxassetid://129551346413845",
}

UiTheme.Fonts = {
	Title = Enum.Font.SpecialElite,
	Header = Enum.Font.Oswald,
	Body = Enum.Font.Arimo,
	BodyBold = Enum.Font.ArimoBold,
	Mono = Enum.Font.SpecialElite,
}

-- Darkens a vivid gameplay identity color onto near-black (25% blend by default)
function UiTheme.DarkTint(accent: Color3, mix: number?): Color3
	return UiTheme.Palette.BgPanel:Lerp(accent, math.clamp(mix or 0.25, 0, 0.45))
end

local function hasDirectLayout(obj: Instance): boolean
	for _, child in ipairs(obj:GetChildren()) do
		if child:IsA("UIListLayout") or child:IsA("UIGridLayout") or child:IsA("UITableLayout") or child:IsA("UIPageLayout") then
			return true
		end
	end
	return false
end

local function ensureTextureLayer(
	parent: GuiObject,
	name: string,
	imageId: string,
	scaleType: Enum.ScaleType,
	transparency: number,
	zIndex: number,
	tileSize: UDim2?,
	sliceCenter: Rect?,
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
	img.ImageColor3 = colorTint or Color3.fromRGB(220, 220, 220)
	img.ImageTransparency = transparency
	img.ScaleType = scaleType
	if tileSize then
		img.TileSize = tileSize
	end
	if sliceCenter then
		img.SliceCenter = sliceCenter
	end
	img.Active = false
	img.Interactable = false
	img.ZIndex = zIndex
	return img
end

export type PanelOpts = {
	accent: Color3?,
	bg: Color3?,
	transparency: number?,
	withGrunge: boolean?,
	withScratches: boolean?,
	withScanlines: boolean?,
	withFrame9: boolean?,
	strokeThickness: number?,
	strokeTransparency: number?,
}

function UiTheme.ApplyPanel(frame: GuiObject, opts: PanelOpts?)
	local o = opts or ({} :: PanelOpts)
	local accent = o.accent or UiTheme.Palette.Teal
	local bg = o.bg or UiTheme.Palette.BgPanel
	local bgTrans = if o.transparency ~= nil then o.transparency else 0.08

	frame.BackgroundColor3 = bg
	frame.BackgroundTransparency = bgTrans
	frame.BorderSizePixel = 0

	-- Ensure border stroke
	local stroke = frame:FindFirstChild("RZ_ThemeStroke") :: UIStroke?
	if not stroke then
		local existingStroke = frame:FindFirstChildOfClass("UIStroke")
		if existingStroke then
			stroke = existingStroke
		else
			stroke = Instance.new("UIStroke")
			stroke.Name = "RZ_ThemeStroke"
			stroke.Parent = frame
		end
	end
	if stroke then
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stroke.Color = accent
		stroke.Thickness = o.strokeThickness or 1.4
		stroke.Transparency = if o.strokeTransparency ~= nil then o.strokeTransparency else 0.32
	end

	-- Do not insert decorative ImageLabels directly into frames controlled by a UIListLayout/UIGridLayout
	if hasDirectLayout(frame) then
		return
	end

	local baseZ = frame.ZIndex
	-- Ensure existing content children stay above the decorative background textures
	for _, child in ipairs(frame:GetChildren()) do
		if child:IsA("GuiObject") and string.sub(child.Name, 1, 8) ~= "RZ_Theme" and child.Name ~= "GrungeBg" then
			if child.ZIndex <= baseZ then
				child.ZIndex = baseZ + 1
			end
		end
	end

	-- Remove legacy bright/mismatched GrungeBg if present so our dark tiled grunge owns the surface
	local legacyGrunge = frame:FindFirstChild("GrungeBg")
	if legacyGrunge and legacyGrunge:IsA("ImageLabel") then
		legacyGrunge.Image = UiTheme.Textures.GrungePanel
		legacyGrunge.ScaleType = Enum.ScaleType.Tile
		legacyGrunge.TileSize = UDim2.fromOffset(256, 256)
		legacyGrunge.ImageColor3 = Color3.fromRGB(165, 168, 172)
		legacyGrunge.ImageTransparency = 0.34
		legacyGrunge.BackgroundColor3 = bg
		legacyGrunge.BackgroundTransparency = bgTrans
		legacyGrunge.Active = false
		legacyGrunge.Interactable = false
		legacyGrunge.ZIndex = baseZ
	elseif o.withGrunge ~= false then
		ensureTextureLayer(
			frame,
			"RZ_ThemeGrunge",
			UiTheme.Textures.GrungePanel,
			Enum.ScaleType.Tile,
			0.38,
			baseZ,
			UDim2.fromOffset(256, 256),
			nil,
			Color3.fromRGB(165, 168, 172)
		)
	end

	if o.withScratches ~= false then
		ensureTextureLayer(
			frame,
			"RZ_ThemeScratches",
			UiTheme.Textures.Scratches,
			Enum.ScaleType.Tile,
			0.74,
			baseZ,
			UDim2.fromOffset(256, 256),
			nil,
			Color3.fromRGB(190, 188, 180)
		)
	end

	if o.withScanlines == true then
		ensureTextureLayer(
			frame,
			"RZ_ThemeScanlines",
			UiTheme.Textures.Scanlines,
			Enum.ScaleType.Tile,
			0.80,
			baseZ,
			UDim2.fromOffset(128, 128),
			nil,
			Color3.fromRGB(175, 190, 195)
		)
	end

	if o.withFrame9 == true then
		ensureTextureLayer(
			frame,
			"RZ_ThemeFrame9",
			UiTheme.Textures.FramePanel9,
			Enum.ScaleType.Slice,
			0.22,
			baseZ,
			nil,
			Rect.new(40, 40, 216, 216),
			accent:Lerp(Color3.fromRGB(185, 182, 174), 0.55)
		)
	end
end

export type ButtonOpts = {
	fillMix: number?,
	textColor: Color3?,
	withGrunge: boolean?,
	withScratches: boolean?,
	strokeThickness: number?,
	font: Enum.Font?,
}

function UiTheme.ApplyButton(btn: TextButton, accent: Color3?, opts: ButtonOpts?)
	local o = opts or ({} :: ButtonOpts)
	local col = accent or UiTheme.Palette.Teal
	local fillMix = if o.fillMix ~= nil then o.fillMix else 0.16
	local baseBg = UiTheme.DarkTint(col, fillMix)

	btn.BackgroundColor3 = baseBg
	btn.BackgroundTransparency = 0.06
	btn.BorderSizePixel = 0
	btn.AutoButtonColor = false
	btn.TextColor3 = o.textColor or UiTheme.Palette.Bone
	if o.font then
		btn.Font = o.font
	end

	local stroke = btn:FindFirstChild("RZ_ThemeStroke") :: UIStroke?
	if not stroke then
		local existing = btn:FindFirstChildOfClass("UIStroke")
		if existing then
			stroke = existing
		else
			stroke = Instance.new("UIStroke")
			stroke.Name = "RZ_ThemeStroke"
			stroke.Parent = btn
		end
	end
	if stroke then
		stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
		stroke.Color = col
		stroke.Thickness = o.strokeThickness or 1.6
		stroke.Transparency = 0.15
	end

	if not hasDirectLayout(btn) then
		local baseZ = btn.ZIndex
		for _, child in ipairs(btn:GetChildren()) do
			if child:IsA("GuiObject") and string.sub(child.Name, 1, 8) ~= "RZ_Theme" then
				if child.ZIndex <= baseZ then
					child.ZIndex = baseZ + 1
				end
			end
		end

		if o.withGrunge ~= false then
			ensureTextureLayer(
				btn,
				"RZ_ThemeGrunge",
				UiTheme.Textures.GrungePanel,
				Enum.ScaleType.Tile,
				0.54,
				baseZ,
				UDim2.fromOffset(256, 256),
				nil,
				Color3.fromRGB(150, 152, 156)
			)
		end
		if o.withScratches == true then
			ensureTextureLayer(
				btn,
				"RZ_ThemeScratches",
				UiTheme.Textures.Scratches,
				Enum.ScaleType.Tile,
				0.76,
				baseZ,
				UDim2.fromOffset(256, 256),
				nil,
				Color3.fromRGB(190, 186, 178)
			)
		end
	end

	-- Bind subtle dark hover once per button
	if btn:GetAttribute("RZ_ThemeHoverBound") ~= true then
		btn:SetAttribute("RZ_ThemeHoverBound", true)
		btn:SetAttribute("RZ_BaseBgR", baseBg.R)
		btn:SetAttribute("RZ_BaseBgG", baseBg.G)
		btn:SetAttribute("RZ_BaseBgB", baseBg.B)
		btn.MouseEnter:Connect(function()
			if not btn.Active then return end
			local r = tonumber(btn:GetAttribute("RZ_BaseBgR")) or baseBg.R
			local g = tonumber(btn:GetAttribute("RZ_BaseBgG")) or baseBg.G
			local b = tonumber(btn:GetAttribute("RZ_BaseBgB")) or baseBg.B
			btn.BackgroundColor3 = Color3.new(r, g, b):Lerp(col, 0.22)
		end)
		btn.MouseLeave:Connect(function()
			local r = tonumber(btn:GetAttribute("RZ_BaseBgR")) or baseBg.R
			local g = tonumber(btn:GetAttribute("RZ_BaseBgG")) or baseBg.G
			local b = tonumber(btn:GetAttribute("RZ_BaseBgB")) or baseBg.B
			btn.BackgroundColor3 = Color3.new(r, g, b)
		end)
	else
		btn:SetAttribute("RZ_BaseBgR", baseBg.R)
		btn:SetAttribute("RZ_BaseBgG", baseBg.G)
		btn:SetAttribute("RZ_BaseBgB", baseBg.B)
	end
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
