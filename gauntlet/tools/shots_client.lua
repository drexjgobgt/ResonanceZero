-- Gauntlet shot rig (CLIENT side). Run once per Play session via execute_luau (Client).
-- Listens for the LocalPlayer attribute RZ_Shot = "camX,camY,camZ|lookX,lookY,lookZ" set by the server rig
-- and locks the camera to that view so every candidate is captured from identical framing.
local Players = game:GetService("Players")
local lp = Players.LocalPlayer
local cam = workspace.CurrentCamera
if _G.RZ_ShotConn then _G.RZ_ShotConn:Disconnect() end
local function parse(s)
	local a, b = string.match(s, "^(.-)|(.-)$")
	local function v(t)
		local x, y, z = string.match(t, "([^,]+),([^,]+),([^,]+)")
		return Vector3.new(tonumber(x), tonumber(y), tonumber(z))
	end
	return v(a), v(b)
end
_G.RZ_ShotConn = lp:GetAttributeChangedSignal("RZ_Shot"):Connect(function()
	local s = lp:GetAttribute("RZ_Shot")
	if typeof(s) ~= "string" or s == "" then
		cam.CameraType = Enum.CameraType.Custom
		return
	end
	local p, look = parse(s)
	cam.CameraType = Enum.CameraType.Scriptable
	cam.CFrame = CFrame.lookAt(p, look)
end)
return "shot rig armed"
