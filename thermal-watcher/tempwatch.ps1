# Lampy thermal watcher (built 2026-12-23, Kit's order). Runs as SYSTEM.
# Every 60s: reads the ACPI thermal zone + CPU load, appends to temp-log.csv,
# and publishes state.json with a throttle level for the distro-side agent:
#   level 1 at >=82C on 2 consecutive readings (shed pgai embedding workers)
#   level 2 at >=86C on 2 consecutive readings (also shed ollama)
#   back to 0 at <=74C on 3 consecutive readings (hysteresis; work resumes)
# The CSV is also the evidence trail: if the machine hard-cuts again, the
# last rows before the gap show the temperature curve leading in.
$dir  = 'C:\Lampy\tempwatch'
$csv  = Join-Path $dir 'temp-log.csv'
$json = Join-Path $dir 'state.json'
$tmp  = Join-Path $dir 'state.json.tmp'
if (-not (Test-Path $csv)) { 'timestamp,temp_c,cpu_pct,level' | Out-File -FilePath $csv -Encoding ascii }
$level = 0; $hi85 = 0; $hi90 = 0; $lo74 = 0
while ($true) {
  $temp = $null
  try {
    $tz = Get-CimInstance -Namespace root/wmi -ClassName MSAcpi_ThermalZoneTemperature -ErrorAction Stop | Select-Object -First 1
    if ($tz) { $temp = [Math]::Round($tz.CurrentTemperature / 10 - 273.15, 1) }
  } catch { $temp = $null }
  $cpu = $null
  try { $cpu = [int](Get-CimInstance Win32_Processor -ErrorAction Stop | Measure-Object -Property LoadPercentage -Average).Average } catch { $cpu = $null }
  if ($null -ne $temp) {
    if ($temp -ge 82) { $hi85++ } else { $hi85 = 0 }
    if ($temp -ge 86) { $hi90++ } else { $hi90 = 0 }
    if ($temp -le 74) { $lo74++ } else { $lo74 = 0 }
    if ($hi90 -ge 2) { $level = 2 } elseif ($hi85 -ge 2) { if ($level -lt 1) { $level = 1 } } 
    if ($level -gt 0 -and $lo74 -ge 3) { $level = 0 }
  }
  $ts = Get-Date -Format 'yyyy-MM-ddTHH:mm:ss'
  "$ts,$temp,$cpu,$level" | Out-File -FilePath $csv -Append -Encoding ascii
  @{ ts = $ts; temp_c = $temp; cpu_pct = $cpu; level = $level } | ConvertTo-Json -Compress | Out-File -FilePath $tmp -Encoding ascii
  Move-Item -Path $tmp -Destination $json -Force
  try { if ((Get-Item $csv).Length -gt 5MB) { Move-Item $csv "$csv.old" -Force; 'timestamp,temp_c,cpu_pct,level' | Out-File -FilePath $csv -Encoding ascii } } catch {}
  Start-Sleep -Seconds 60
}
