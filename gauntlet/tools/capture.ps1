param(
  [Parameter(Mandatory = $true)][string]$Out,
  [int]$CropTop = 0,
  [int]$CropBottom = 0,
  [int]$CropLeft = 0,
  [int]$CropRight = 0
)
# Grabs the Roblox Studio main window to a PNG so any agent can open the frame from disk.
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class RzWin {
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int c);
  [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr h);
  public struct RECT { public int Left, Top, Right, Bottom; }
}
"@
$p = Get-Process -Name RobloxStudioBeta -ErrorAction Stop | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
if (-not $p) { throw "Roblox Studio window not found" }
$h = $p.MainWindowHandle
if ([RzWin]::IsIconic($h)) { [void][RzWin]::ShowWindow($h, 9) }
[void][RzWin]::SetForegroundWindow($h)
Start-Sleep -Milliseconds 350
$r = New-Object RzWin+RECT
[void][RzWin]::GetWindowRect($h, [ref]$r)
$x = $r.Left + $CropLeft; $y = $r.Top + $CropTop
$w = ($r.Right - $r.Left) - $CropLeft - $CropRight
$hgt = ($r.Bottom - $r.Top) - $CropTop - $CropBottom
$bmp = New-Object System.Drawing.Bitmap $w, $hgt
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.CopyFromScreen($x, $y, 0, 0, $bmp.Size)
$dir = Split-Path -Parent $Out
if ($dir -and -not (Test-Path $dir)) { New-Item -ItemType Directory -Force $dir | Out-Null }
$bmp.Save($Out, [System.Drawing.Imaging.ImageFormat]::Png)
$g.Dispose(); $bmp.Dispose()
Write-Output "saved $Out ${w}x${hgt}"
