--!strict
-- ReplicatedFirst.RZ_AssetPreloader (LocalScript)
-- Loads the content the player sees first before they can see it, so UI images, icons, fonts, jumpscare
-- frames and character animations never pop in or hitch on first use.
--
--   Phase 1 (behind a terminal-style loading screen, capped at MAX_BLOCK_SEC):
--     every image id in Config / UiTheme / StarterGui, UI fonts, and the local character's animations.
--     Images are also kept GPU-resident in near-invisible 2px labels: PreloadAsync alone only downloads,
--     and the engine may unload textures of instances that are not on screen.
--   Phase 2 (background, after the screen fades): audio ids and replicated model meshes/textures.
--     The Workspace map is left to normal streaming (Roblox best practice: do not preload the whole Workspace).

local ContentProvider = game:GetService("ContentProvider")
local Players = game:GetService("Players")
local ReplicatedFirst = game:GetService("ReplicatedFirst")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local StarterGui = game:GetService("StarterGui")
local SoundService = game:GetService("SoundService")
local TweenService = game:GetService("TweenService")

local MAX_BLOCK_SEC = 12 -- never hold the player longer than this; the rest keeps loading in the background
local BATCH = 8

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui") :: PlayerGui

-- ===================== loading screen (Base terminal layer) =====================
local BG = Color3.fromRGB(10, 11, 12)
local BONE = Color3.fromRGB(216, 211, 200)
local MUTED = Color3.fromRGB(133, 139, 145)
local SIGNAL = Color3.fromRGB(140, 207, 210)
local STROKE = Color3.fromRGB(43, 48, 53)

local screen = Instance.new("ScreenGui")
screen.Name = "RZ_LoadingGui"
screen.IgnoreGuiInset = true
screen.ResetOnSpawn = false
screen.DisplayOrder = 1000
screen.ZIndexBehavior = Enum.ZIndexBehavior.Sibling

local loadingScale = Instance.new("UIScale")
loadingScale.Name = "RZ_DeviceScale"
loadingScale.Parent = screen

local function refreshLoadingScale()
	local cam = workspace.CurrentCamera
	local vp = if cam then cam.ViewportSize else Vector2.new(1280, 720)
	if vp.X > 1 and vp.Y > 1 then
		loadingScale.Scale = math.clamp(math.min(vp.X / 1280, vp.Y / 720), 0.86, 1.35)
	end
end
refreshLoadingScale()
screen:GetPropertyChangedSignal("AbsoluteSize"):Connect(refreshLoadingScale)

local bg = Instance.new("Frame")
bg.Name = "Backdrop"
bg.Size = UDim2.fromScale(1, 1)
bg.BackgroundColor3 = BG
bg.BorderSizePixel = 0
bg.Parent = screen

local column = Instance.new("Frame")
column.Name = "Column"
column.AnchorPoint = Vector2.new(0.5, 0.5)
column.Position = UDim2.fromScale(0.5, 0.5)
column.Size = UDim2.fromOffset(360, 96)
column.BackgroundTransparency = 1
column.Parent = bg

local title = Instance.new("TextLabel")
title.Name = "Title"
title.Size = UDim2.new(1, 0, 0, 36)
title.BackgroundTransparency = 1
title.Text = "RESONANCE ZERO"
title.FontFace = Font.new("rbxasset://fonts/families/Oswald.json", Enum.FontWeight.Bold)
title.TextSize = 30
title.TextColor3 = BONE
title.TextXAlignment = Enum.TextXAlignment.Left
title.Parent = column

local status = Instance.new("TextLabel")
status.Name = "Status"
status.Position = UDim2.fromOffset(0, 44)
status.Size = UDim2.new(1, 0, 0, 20)
status.BackgroundTransparency = 1
status.Text = "0.0 Hz // CALIBRATING SIGNAL"
status.FontFace = Font.new("rbxasset://fonts/families/RobotoMono.json")
status.TextSize = 14
status.TextColor3 = MUTED
status.TextXAlignment = Enum.TextXAlignment.Left
status.Parent = column

local track = Instance.new("Frame")
track.Name = "Track"
track.Position = UDim2.fromOffset(0, 72)
track.Size = UDim2.new(1, 0, 0, 2)
track.BackgroundColor3 = STROKE
track.BorderSizePixel = 0
track.Parent = column

local fill = Instance.new("Frame")
fill.Name = "Fill"
fill.Size = UDim2.fromScale(0, 1)
fill.BackgroundColor3 = SIGNAL
fill.BorderSizePixel = 0
fill.Parent = track

screen.Parent = playerGui
pcall(function()
	ReplicatedFirst:RemoveDefaultLoadingScreen()
end)

local function setProgress(done: number, total: number)
	local a = if total > 0 then math.clamp(done / total, 0, 1) else 1
	fill.Size = UDim2.fromScale(a, 1)
	status.Text = string.format("0.0 Hz // CALIBRATING SIGNAL  %d/%d", done, total)
end

-- ===================== collect content =====================
local seenIds: { [string]: boolean } = {}

local function isAssetString(v: any): boolean
	return typeof(v) == "string" and (string.find(v, "^rbxassetid://%d+") ~= nil or string.find(v, "^rbxthumb://") ~= nil)
end

local function normaliseId(v: any): string?
	if typeof(v) == "number" and v > 0 then
		return "rbxassetid://" .. tostring(v)
	end
	if isAssetString(v) then
		return v
	end
	return nil
end

-- Walks a module table and calls onId for every asset id string inside it (cycle-safe)
local function scanTable(t: any, onId: (string, string) -> (), path: string, visited: { [any]: boolean })
	if typeof(t) ~= "table" or visited[t] then
		return
	end
	visited[t] = true
	for k, v in pairs(t) do
		local keyPath = path .. "." .. tostring(k)
		if typeof(v) == "table" then
			scanTable(v, onId, keyPath, visited)
		elseif isAssetString(v) then
			onId(v, keyPath)
		end
	end
end

-- Classify by the top-level table only (e.g. "Config.AudioAssets.X"): leaf names like DocAudioLogCard or
-- Icons.Tape are images, so matching words anywhere in the path misfiles them as sounds.
local function looksLikeAudio(path: string): boolean
	local top = string.lower(string.match(path, "^[^%.]+%.([^%.]+)") or "")
	return string.find(top, "audio") ~= nil or string.find(top, "sound") ~= nil or string.find(top, "sfx") ~= nil
		or string.find(top, "music") ~= nil
end

if not game:IsLoaded() then
	game.Loaded:Wait()
end

local shared = ReplicatedStorage:WaitForChild("RZ_Shared", 20)
local imageIds: { string } = {}
local audioIds: { string } = {}

local function addImage(id: string)
	if not seenIds[id] then
		seenIds[id] = true
		table.insert(imageIds, id)
	end
end
local function addAudio(id: string)
	if not seenIds[id] then
		seenIds[id] = true
		table.insert(audioIds, id)
	end
end

local fontFaces: { Font } = {}

if shared then
	for _, modName in ipairs({ "Config", "UiTheme", "AudioIds" }) do
		local mod = shared:WaitForChild(modName, 10)
		if mod and mod:IsA("ModuleScript") then
			local ok, data = pcall(require, mod)
			if ok and typeof(data) == "table" then
				local isAudioModule = (modName == "AudioIds")
				scanTable(data, function(id: string, path: string)
					if isAudioModule or looksLikeAudio(path) then
						addAudio(id)
					else
						addImage(id)
					end
				end, modName, {})
				if modName == "UiTheme" and typeof((data :: any).FontFaces) == "table" then
					for _, f in pairs((data :: any).FontFaces) do
						if typeof(f) == "Font" then
							table.insert(fontFaces, f)
						end
					end
				end
			end
		end
	end
end

-- Static UI (menu, HUD, lobby) images, plus anything already cloned into PlayerGui
for _, root in ipairs({ StarterGui :: Instance, playerGui :: Instance }) do
	for _, d in ipairs(root:GetDescendants()) do
		if d:IsA("ImageLabel") or d:IsA("ImageButton") then
			local id = normaliseId(d.Image)
			if id then
				addImage(id)
			end
		end
	end
end

-- ===================== phase 1: images + fonts + animations (blocking, capped) =====================
-- Warm cache: 2px, 99% transparent labels stay on screen for the session so decoded textures stay resident.
local warmGui = Instance.new("ScreenGui")
warmGui.Name = "RZ_AssetWarmCache"
warmGui.IgnoreGuiInset = true
warmGui.ResetOnSpawn = false
warmGui.DisplayOrder = -100
warmGui.Parent = playerGui

local warmRoot = Instance.new("Frame")
warmRoot.Name = "Warm"
warmRoot.BackgroundTransparency = 1
warmRoot.Position = UDim2.new(1, -2, 1, -2)
warmRoot.Size = UDim2.fromOffset(2, 2)
warmRoot.Parent = warmGui

local phase1: { Instance } = {}
for _, id in ipairs(imageIds) do
	local il = Instance.new("ImageLabel")
	il.BackgroundTransparency = 1
	il.Size = UDim2.fromOffset(2, 2)
	il.ImageTransparency = 0.99
	il.Image = id
	il.Parent = warmRoot
	table.insert(phase1, il)
end
for _, f in ipairs(fontFaces) do
	local tl = Instance.new("TextLabel")
	tl.BackgroundTransparency = 1
	tl.Size = UDim2.fromOffset(2, 2)
	tl.TextTransparency = 0.99
	tl.Text = "A"
	tl.FontFace = f
	tl.Parent = warmRoot
	table.insert(phase1, tl)
end

local function collectCharacterAnims(char: Model?): { Instance }
	local list: { Instance } = {}
	if not char then
		return list
	end
	for _, d in ipairs(char:GetDescendants()) do
		if d:IsA("Animation") and d.AnimationId ~= "" then
			table.insert(list, d)
		end
	end
	return list
end

-- Default Animate script animations arrive with the character; preload them on every spawn
local function preloadCharacter(char: Model)
	task.spawn(function()
		local animate = char:WaitForChild("Animate", 10)
		if not animate then
			return
		end
		pcall(function()
			ContentProvider:PreloadAsync(collectCharacterAnims(char))
		end)
	end)
end
localPlayer.CharacterAdded:Connect(preloadCharacter)
if localPlayer.Character then
	for _, a in ipairs(collectCharacterAnims(localPlayer.Character)) do
		table.insert(phase1, a)
	end
end

local total = #phase1
local done = 0
setProgress(0, total)
local deadline = os.clock() + MAX_BLOCK_SEC

local phase1Finished = false
task.spawn(function()
	local i = 1
	while i <= total do
		local batch: { Instance } = {}
		for j = i, math.min(i + BATCH - 1, total) do
			table.insert(batch, phase1[j])
		end
		pcall(function()
			ContentProvider:PreloadAsync(batch)
		end)
		done += #batch
		setProgress(done, total)
		i += BATCH
	end
	phase1Finished = true
end)

while not phase1Finished and os.clock() < deadline do
	task.wait(0.05)
end
-- One extra frame so the warm labels draw once and their textures decode before the menu appears
task.wait()

-- ===================== reveal =====================
localPlayer:SetAttribute("RZ_AssetsReady", true)
local fadeInfo = TweenInfo.new(0.35, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)
TweenService:Create(bg, fadeInfo, { BackgroundTransparency = 1 }):Play()
TweenService:Create(title, fadeInfo, { TextTransparency = 1 }):Play()
TweenService:Create(status, fadeInfo, { TextTransparency = 1 }):Play()
TweenService:Create(track, fadeInfo, { BackgroundTransparency = 1 }):Play()
TweenService:Create(fill, fadeInfo, { BackgroundTransparency = 1 }):Play()
task.delay(0.4, function()
	screen:Destroy()
end)

-- ===================== phase 2: background =====================
task.spawn(function()
	local phase2: { Instance } = {}
	for _, id in ipairs(audioIds) do
		local s = Instance.new("Sound")
		s.SoundId = id
		table.insert(phase2, s)
	end
	for _, s in ipairs(SoundService:GetDescendants()) do
		if s:IsA("Sound") and s.SoundId ~= "" and not seenIds[s.SoundId] then
			seenIds[s.SoundId] = true
			table.insert(phase2, s)
		end
	end
	-- Replicated models (Echo, props, cabs) get cloned into the world later; one instance per unique mesh/texture
	for _, d in ipairs(ReplicatedStorage:GetDescendants()) do
		if d:IsA("MeshPart") then
			local key = d.MeshId .. "|" .. d.TextureID
			if d.MeshId ~= "" and not seenIds[key] then
				seenIds[key] = true
				table.insert(phase2, d)
			end
		elseif d:IsA("Decal") or d:IsA("Texture") then
			local tex = d.Texture
			if tex ~= "" and not seenIds[tex] then
				seenIds[tex] = true
				table.insert(phase2, d)
			end
		elseif d:IsA("Animation") and d.AnimationId ~= "" and not seenIds[d.AnimationId] then
			seenIds[d.AnimationId] = true
			table.insert(phase2, d)
		end
	end
	local i = 1
	while i <= #phase2 do
		local batch: { Instance } = {}
		for j = i, math.min(i + BATCH - 1, #phase2) do
			table.insert(batch, phase2[j])
		end
		pcall(function()
			ContentProvider:PreloadAsync(batch)
		end)
		i += BATCH
		task.wait() -- stay polite to the frame budget
	end
	localPlayer:SetAttribute("RZ_AssetsFullyReady", true)
end)
