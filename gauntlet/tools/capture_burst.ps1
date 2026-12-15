param(
  [Parameter(Mandatory = $true)][string]$Set,
  [double]$Lead = 6.0,
  [double]$Seconds = 6.0,
  [int]$EveryMs = 120,
  [int]$CropTop = 176
)
# Burst capture of the Studio window for short events (jumpscares). Focuses Studio once, then grabs frames
# as fast as GDI allows. Frames: captures\<Set>\burst_NNN.png
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class RzWinB {
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  public struct RECT { public int Left, Top, Right, Bottom; }
}
"@
$root = "D:\Resonanze Zero\gauntlet\captures\$Set"
New-Item -ItemType Directory -Force $root | Out-Null
$p = Get-Process -Name RobloxStudioBeta | Where-Object { $_.MainWindowHandle -ne 0 } | Select-Object -First 1
$h = $p.MainWindowHandle
[void][RzWinB]::SetForegroundWindow($h)
Start-Sleep -Milliseconds ([int]($Lead * 1000))
$r = New-Object RzWinB+RECT
[void][RzWinB]::GetWindowRect($h, [ref]$r)
$w = $r.Right - $r.Left; $hh = ($r.Bottom - $r.Top) - $CropTop
$bmp = New-Object System.Drawing.Bitmap $w, $hh
$g = [System.Drawing.Graphics]::FromImage($bmp)
$sw = [Diagnostics.Stopwatch]::StartNew(); $i = 0
while ($sw.Elapsed.TotalSeconds -lt $Seconds) {
  $t0 = $sw.ElapsedMilliseconds
  $g.CopyFromScreen($r.Left, $r.Top + $CropTop, 0, 0, $bmp.Size)
  $bmp.Save((Join-Path $root ("burst_{0:D3}.png" -f $i)), [System.Drawing.Imaging.ImageFormat]::Png)
  $i++
  $rest = $EveryMs - ($sw.ElapsedMilliseconds - $t0)
  if ($rest -gt 0) { Start-Sleep -Milliseconds $rest }
}
$g.Dispose(); $bmp.Dispose()
Write-Output "frames=$i"
