param(
  [Parameter(Mandatory = $true)][string]$Set,
  [double]$Seconds = 26.0,
  [int]$EveryMs = 300,
  [int]$CropTop = 176
)
# Timestamped burst of the Studio window ONLY (PrintWindow). Never copy from the screen: it records the owner's other apps.
# Timestamped burst. Frames: captures\<Set>\_raw\t_<unixms>.png
# The server shot rig returns the unix ms when each shot went live; pick_timed.py then takes
# the frame ~1.8 s into every shot, so capture and shots never drift out of step.
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class RzWinT {
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
  public struct RECT { public int Left, Top, Right, Bottom; }
}
"@
$root = "D:\Resonanze Zero\gauntlet\captures\$Set\_raw"
if (Test-Path $root) { Remove-Item -Recurse -Force $root }
New-Item -ItemType Directory -Force $root | Out-Null
$p = Get-Process -Name RobloxStudioBeta | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
$h = $p.MainWindowHandle
$r = New-Object RzWinT+RECT
[void][RzWinT]::GetWindowRect($h, [ref]$r)
$w = $r.Right - $r.Left; $hh = ($r.Bottom - $r.Top) - $CropTop
# PrintWindow (PW_RENDERFULLCONTENT) grabs the Studio window even when another window covers it.
$full = New-Object System.Drawing.Bitmap $w, ($r.Bottom - $r.Top)
$gf = [System.Drawing.Graphics]::FromImage($full)
$bmp = New-Object System.Drawing.Bitmap $w, $hh
$g = [System.Drawing.Graphics]::FromImage($bmp)
$src = New-Object System.Drawing.Rectangle 0, $CropTop, $w, $hh
$sw = [Diagnostics.Stopwatch]::StartNew(); $i = 0
while ($sw.Elapsed.TotalSeconds -lt $Seconds) {
  $t0 = $sw.ElapsedMilliseconds
  $ms = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
    $dc = $gf.GetHdc(); [void][RzWinT]::PrintWindow($h, $dc, 2); $gf.ReleaseHdc($dc)
    $g.DrawImage($full, 0, 0, $src, [System.Drawing.GraphicsUnit]::Pixel)
    $bmp.Save((Join-Path $root ("t_{0}.png" -f $ms)), [System.Drawing.Imaging.ImageFormat]::Png)
    $i++
  $rest = $EveryMs - ($sw.ElapsedMilliseconds - $t0)
  if ($rest -gt 0) { Start-Sleep -Milliseconds $rest }
}
$g.Dispose(); $bmp.Dispose(); $gf.Dispose(); $full.Dispose()
Write-Output "frames=$i"
