# Lampy thermal watcher

Watches the laptop's temperature and sheds Lampy's own heaviest work
before the heat can kill the machine. Built 2026-12-23 after two
hard power losses in one day (14:19 and 18:53 PT), each in the middle
of sustained Ollama work — a gwen model load and a bge-m3 embedding
run — on a machine idling at 64.1 C flat on a desk in a hot room.
Both crashes were bugcheck-free power cuts (Windows events 6008/41);
no software cause was logged. Stacking the laptop on tiles for
underneath airflow dropped idle to ~47 C; this watcher is the
active half of the fix.

## How it works

Two halves, meeting at one file:

1. **Windows side — `tempwatch.ps1`**, run by the scheduled task
   `LampyTempWatch` (SYSTEM, at startup, no logon needed). Every 60 s
   it reads the ACPI thermal zone (`MSAcpi_ThermalZoneTemperature`)
   and total CPU load, appends a row to
   `C:\Lampy\tempwatch\temp-log.csv`, and publishes
   `C:\Lampy\tempwatch\state.json` with a throttle level:
   - level 1 at **>= 82 C** on 2 consecutive readings
   - level 2 at **>= 86 C** on 2 consecutive readings
   - back to 0 at **<= 74 C** on 3 consecutive readings (hysteresis)
2. **Distro side — `lampy-tempwatch-agent.sh`**, a supervisor program
   (`tempwatch-agent`, see `distro-config/supervisor/lampy.conf`).
   Every 30 s it reads the state file through the WSL mount
   (`/mnt/c/Lampy/tempwatch/state.json`) and acts on level changes:
   - level 1: stop `pgai-worker-bible` + `pgai-worker-rtheory`
     (the continuous embedding churn)
   - level 2: also stop `ollama` (the main sustained heat source)
   - level 0: restart everything it stopped — it only ever restarts
     programs it stopped itself.

The thresholds were set from the 2026-12-23 crash correlation, not
guessed: both deaths ran through Ollama (chat load once, embeddings
once), so the hard shed targets Ollama at 86 C — 14 degrees under
the silicon limit — instead of waiting for 90.

The CSV log doubles as the witness: if the machine hard-cuts again,
its last rows show the temperature curve leading in. (Before this
watcher, the machine logged no temperature at the moment of death
at all.)

## Install

Windows (admin PowerShell, from this folder):

```powershell
mkdir C:\Lampy\tempwatch
copy tempwatch.ps1 C:\Lampy\tempwatch\
$act = New-ScheduledTaskAction -Execute "powershell.exe" -Argument "-NoProfile -ExecutionPolicy Bypass -File C:\Lampy\tempwatch\tempwatch.ps1"
$trg = New-ScheduledTaskTrigger -AtStartup
$prn = New-ScheduledTaskPrincipal -UserId "SYSTEM" -LogonType ServiceAccount -RunLevel Highest
$set = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -ExecutionTimeLimit (New-TimeSpan -Days 0) -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1)
Register-ScheduledTask -TaskName "LampyTempWatch" -Action $act -Trigger $trg -Principal $prn -Settings $set -Force
Start-ScheduledTask -TaskName "LampyTempWatch"
```

Distro (as root): copy `lampy-tempwatch-agent.sh` to
`/usr/local/bin/` (mode 755), then add the `[program:tempwatch-agent]`
block (already in the captured `distro-config/supervisor/lampy.conf`)
through `config_gate.py --target supervisor` — never by hand-editing
the live conf.

## Tuning

Thresholds are the two `-ge` comparisons in `tempwatch.ps1`
(82 / 86) and the release value (`-le 74`). Edit, then restart the
task (`Stop-ScheduledTask` / `Start-ScheduledTask LampyTempWatch`) —
no reboot. The agent needs no changes; it obeys the published level.

## Verification (2026-12-23, live)

- Watcher task Running as SYSTEM; state.json publishing real
  readings (49.1 C, level 0 at 22:18 PT).
- Agent deployed through the config gate (evidence seq 15,
  verdict DEPLOYED) and RUNNING under supervisord.
- Staged end-to-end test with the watcher paused: a hand-written
  level 1 stopped both pgai workers; level 2 stopped Ollama;
  level 0 restarted all three (agent log 22:15:49–22:16:52 PT).

## Files

| file | runs as | on |
|---|---|---|
| `tempwatch.ps1` | scheduled task `LampyTempWatch` (SYSTEM) | Windows host |
| `lampy-tempwatch-agent.sh` | supervisor program `tempwatch-agent` | Lampy distro, `/usr/local/bin/` |
