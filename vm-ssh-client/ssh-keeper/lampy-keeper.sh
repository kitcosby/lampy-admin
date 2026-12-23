#!/bin/bash
# lampy-keeper.sh — maintain ONE persistent SSH ControlMaster connection to
# the Lampy distro node (root@100.123.143.78) so every consumer shares a
# single tunnel-proxy connection instead of dialing a fresh one per command.
#
# Why: the Tailscale tunnel proxy intermittently refuses FRESH connections
# ("Connection closed by UNKNOWN port 65535") and parallel jobs dialing at
# once collide. A held master survives transient refusals; this loop
# re-establishes it with backoff whenever it drops.
#
# Socket:  ~/.ssh/cm-keeper/cm-lampy   (clients: lampy-ssh2.sh, Path A)
# Log:     ~/workspace/ssh-keeper/keeper.log
# Service: lampy-keeper.service (systemd, system placement) runs this loop.
#
# Proxy credential: toetop-ssh-proxy.sh reads HTTPS_PROXY from the
# environment. Interactive/runtime shells carry a credentialed value; a
# systemd-started process does not. If the inherited HTTPS_PROXY has no
# credential (no '@'), this script falls back to ./proxy.env (chmod 600)
# next to this script. Refresh proxy.env from any live agent shell with:
#   printf 'HTTPS_PROXY=%s\n' "$HTTPS_PROXY" > ~/workspace/ssh-keeper/proxy.env
#   chmod 600 ~/workspace/ssh-keeper/proxy.env
# (The credential may rotate on VM replacement — see RESTORE.md in the
# Lampy backup package.)
#
# Built 2026-11-27. Additive: no existing wrapper was modified.
#
# 2026-12-22 (low-connection-count reconfiguration, Kit order): the keeper
# now coordinates with lampy-ssh2.sh through ./state/ — it takes the shared
# dial lock (state/dial.lock) before starting a master so it never dials
# simultaneously with a client, publishes its backoff as a shared cooldown
# (state/cooldown-until) after a failed start so clients wait instead of
# dialing into the same refusal wave, and clears the cooldown when a
# master is established.
set -u
export HOME="${HOME:-/home/hatch}"

SOCKDIR="$HOME/.ssh/cm-keeper"
CP="$SOCKDIR/cm-lampy"
SELFDIR="$(cd "$(dirname "$0")" && pwd)"
LOG="$SELFDIR/keeper.log"
DEST="root@100.123.143.78"
STATE="$SELFDIR/state"
COOLDOWN_FILE="$STATE/cooldown-until"
LOCK_FILE="$STATE/dial.lock"

# --- proxy credential fallback -------------------------------------------
if ! printf '%s' "${HTTPS_PROXY:-}" | grep -q '@'; then
  if [ -r "$SELFDIR/proxy.env" ]; then
    # shellcheck disable=SC1091
    . "$SELFDIR/proxy.env"
    export HTTPS_PROXY
  fi
fi

COMMON_OPTS=(
  -i ~/.ssh/id_toe
  -o ProxyCommand="$HOME/workspace/toetop-ssh-proxy.sh %h %p"
  -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=45
)

log() { printf '%s keeper[%s] %s\n' "$(date -Is)" "$$" "$*" >> "$LOG"; }

master_alive() {
  ssh -o ControlPath="$CP" -O check "$DEST" >/dev/null 2>&1
}

start_master() {
  # A stale socket file with no live master blocks a fresh start; the
  # caller has already confirmed the master is dead, so removing it is safe.
  [ -S "$CP" ] && rm -f "$CP"
  ssh -f -N \
    -o ControlMaster=yes -o ControlPath="$CP" \
    -o ServerAliveInterval=30 -o ServerAliveCountMax=3 \
    -o ExitOnForwardFailure=yes \
    "${COMMON_OPTS[@]}" "$DEST" >/dev/null 2>&1
}

# --- crude log rotation at loop start ------------------------------------
if [ -f "$LOG" ] && [ "$(stat -c %s "$LOG" 2>/dev/null || echo 0)" -gt 1048576 ]; then
  tail -c 100000 "$LOG" > "$LOG.tmp" && mv "$LOG.tmp" "$LOG"
fi

mkdir -p "$SOCKDIR" "$STATE"
log "starting (socket $CP)"

backoff=5
while true; do
  if master_alive; then
    backoff=5
    sleep 15
    continue
  fi
  log "master not alive; attempting start"
  exec 9>"$LOCK_FILE"
  if ! flock -n 9; then
    log "dial lock held by a client; skipping this cycle"
    exec 9>&-
    sleep 15
    continue
  fi
  if start_master && master_alive; then
    log "master established"
    rm -f "$COOLDOWN_FILE"
    backoff=5
    flock -u 9; exec 9>&-
    sleep 15
    continue
  fi
  flock -u 9; exec 9>&-
  echo $(( $(date +%s) + backoff )) > "$COOLDOWN_FILE"
  log "start failed; backing off ${backoff}s (client cooldown set for ${backoff}s)"
  sleep "$backoff"
  backoff=$(( backoff * 2 ))
  [ "$backoff" -gt 120 ] && backoff=120
done
