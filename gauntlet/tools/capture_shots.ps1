param(
  [Parameter(Mandatory = $true)][string]$Set,
  [string[]]$Names = @("spawn_corridor", "dampener_01", "fuse_01", "core_room", "hall_vista", "echo_close"),
  [double]$Interval = 3.0,
  [double]$Lead = 9.0
)
# Captures one PNG per shot in step with shots_server.lua, then a small JPG copy for quick viewing.
$root = "D:\Resonanze Zero\gauntlet\captures\$Set"
New-Item -ItemType Directory -Force $root | Out-Null
$cap = Join-Path $PSScriptRoot "capture.ps1"
Start-Sleep -Milliseconds ([int]($Lead * 1000))
$sw = [Diagnostics.Stopwatch]::StartNew()
for ($i = 0; $i -lt $Names.Count; $i++) {
  $target = $i * $Interval * 1000
  $wait = $target - $sw.ElapsedMilliseconds
  if ($wait -gt 0) { Start-Sleep -Milliseconds ([int]$wait) }
  $png = Join-Path $root ("{0:D2}_{1}.png" -f $i, $Names[$i])
  & $cap -Out $png -CropTop 176 | Out-Null
}
Get-ChildItem $root -Filter *.png | ForEach-Object { Write-Output $_.FullName }
