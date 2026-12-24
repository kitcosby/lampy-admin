#!/bin/bash
# Lampy thermal throttle agent (built 2026-12-23, Kit's order).
# Reads the level published by the Windows-side watcher
# (C:\Lampy\tempwatch\state.json, written by tempwatch.ps1 running as SYSTEM)
# and sheds our own heavy load while the laptop is hot:
#   level 1: stop pgai-worker-bible + pgai-worker-rtheory
#   level 2: also stop ollama
#   level 0: restart everything it stopped.
# Trip points live ONLY in the Windows watcher (tempwatch.ps1):
# L1 >=82C, L2 >=86C, release <=74C. This agent just obeys the level.
# Only ever stops programs it started stopping itself (tracked in $applied).
STATE=/mnt/c/Lampy/tempwatch/state.json
CTL="supervisorctl -c /etc/supervisor/conf.d/lampy.conf"
applied=0
log(){ echo "$(date -Is) tempwatch-agent: $*"; }
log "started; watching $STATE"
while true; do
  lvl=0
  if [ -f "$STATE" ]; then
    v=$(python3 -c "import json;print(int(json.load(open('$STATE')).get('level',0)))" 2>/dev/null)
    case "$v" in 0|1|2) lvl=$v ;; *) lvl=0 ;; esac
  fi
  if [ "$lvl" != "$applied" ]; then
    if [ "$lvl" -ge 1 ] && [ "$applied" -lt 1 ]; then
      log "level 1: stopping pgai workers (embedding churn)"
      $CTL stop pgai-worker-bible pgai-worker-rtheory >/dev/null 2>&1
    fi
    if [ "$lvl" -ge 2 ] && [ "$applied" -lt 2 ]; then
      log "level 2: stopping ollama (main sustained heat source)"
      $CTL stop ollama >/dev/null 2>&1
    fi
    if [ "$lvl" -lt 2 ] && [ "$applied" -ge 2 ]; then
      log "level falling below 2: restarting ollama"
      $CTL start ollama >/dev/null 2>&1
    fi
    if [ "$lvl" -eq 0 ] && [ "$applied" -ge 1 ]; then
      log "level 0: restarting pgai workers"
      $CTL start pgai-worker-bible pgai-worker-rtheory >/dev/null 2>&1
    fi
    applied=$lvl
  fi
  sleep 30
done
