param(
  [Parameter(Mandatory = $true)][string]$Set,
  [double]$Seconds = 26.0,
  [int]$EveryMs = 300,
  [int]$CropTop = 176,
  [switch]$Fast
)
# Timestamped burst of the Studio window. Frames: captures\<Set>\_raw\t_<unixms>.png
# The server shot rig returns the unix ms when each shot went live; pick_timed.py then takes
# the frame ~1.8 s into every shot, so capture and shots never drift out of step.
Add-Type -AssemblyName System.Drawing
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class RzWinT {
  [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
  [DllImport("user32.dll")] public static extern bool PrintWindow(IntPtr h, IntPtr dc, uint flags);
  [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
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
$sw = [Diagnostics.Stopwatch]::StartNew(); $i = 0; $skipped = 0
# -Fast: screen copy kept in memory, saved after the burst (~10x faster than PrintWindow at high quality).
# A frame is kept only when Studio is the foreground window both before and after the copy, so nothing
# else on the screen can ever be recorded; covered frames are dropped, not saved.
$frames = New-Object System.Collections.ArrayList
if ($Fast) { [void][RzWinT]::SetForegroundWindow($h); Start-Sleep -Milliseconds 150 }
while ($sw.Elapsed.TotalSeconds -lt $Seconds) {
  $t0 = $sw.ElapsedMilliseconds
  $ms = [DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds()
  if ($Fast) {
    if ([RzWinT]::GetForegroundWindow() -eq $h) {
      $g.CopyFromScreen($r.Left, $r.Top + $CropTop, 0, 0, $bmp.Size)
      if ([RzWinT]::GetForegroundWindow() -eq $h) { [void]$frames.Add(@($ms, $bmp.Clone())) } else { $skipped++ }
    } else { $skipped++ }
  } else {
    $dc = $gf.GetHdc(); [void][RzWinT]::PrintWindow($h, $dc, 2); $gf.ReleaseHdc($dc)
    $g.DrawImage($full, 0, 0, $src, [System.Drawing.GraphicsUnit]::Pixel)
    $bmp.Save((Join-Path $root ("t_{0}.png" -f $ms)), [System.Drawing.Imaging.ImageFormat]::Png)
    $i++
  }
  $rest = $EveryMs - ($sw.ElapsedMilliseconds - $t0)
  if ($rest -gt 0) { Start-Sleep -Milliseconds $rest }
}
foreach ($f in $frames) { $f[1].Save((Join-Path $root ("t_{0}.png" -f $f[0])), [System.Drawing.Imaging.ImageFormat]::Png); $f[1].Dispose(); $i++ }
if ($skipped -gt 0) { Write-Output "skipped_not_foreground=$skipped" }
$g.Dispose(); $bmp.Dispose(); $gf.Dispose(); $full.Dispose()
Write-Output "frames=$i"
