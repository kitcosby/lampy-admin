#!/bin/bash
# lampy-ssh2.sh — low-connection-count client for the Lampy distro, same
# calling convention as lampy-ssh.sh: lampy-ssh2.sh "remote command string".
# Stdin is forwarded to the remote command on the master/mux paths.
#
# WHY THIS SHAPE (Kit order 2026-12-22): the tunnel proxy between this VM
# and the tailnet resets NEW connections in waves when our fresh-connection
# rate climbs (SSH reports the dead peer as "UNKNOWN port 65535"). One
# established ControlMaster rides through the waves; the outages became
# self-reinforcing because every client, finding no master, dialed fresh —
# and the A→B→C cascade tripled the attempts. This client therefore treats
# a fresh dial as a scarce, shared resource:
#
#   1. RIDE: if the shared master (~/.ssh/cm-keeper/cm-lampy, maintained by
#      lampy-keeper.sh) is alive, use it. Costs no connection.
#   2. WAIT: if it is down and a cooldown is in effect (a recent dial
#      failed), poll locally for the master — the keeper may land one —
#      instead of dialing. Bounded by LAMPY_WAIT_MAX (default 150s).
#   3. DIAL ONCE, UNDER LOCK: with the cooldown expired, one caller at a
#      time (flock) makes a single dial via lampy-ssh-mux.sh, which now
#      shares the keeper's ControlPath, so the dial creates THE shared
#      master. Everyone queued behind the lock then rides it.
#   4. A failed dial sets a shared cooldown (default 120s,
#      LAMPY_COOLDOWN_SECS): subsequent callers wait (step 2) instead of
#      re-dialing into the wave.
#   5. PATH C (Windows hop) is kept as a true last resort: at most once
#      per call, only after the dial path has failed, and only after one
#      last local check for the master. Its result is final.
#
# A path is abandoned only on an ssh-level transport failure (exit 255).
# Any other exit code is the remote command's own and is returned as-is —
# the command is never silently re-run. Diagnostics on stderr name what
# served (ride / waited-ride / dial / path C) so connection behavior is
# auditable from caller logs.
#
# History: v1 built 2026-11-27 (immediate A→B→C cascade). v2 (this file)
# 2026-12-22: wait/lock/cooldown discipline, mux unified onto the keeper
# socket. v1 preserved as lampy-ssh2.sh.bak-20261222-pre-lowconn.
set -u
export HOME="${HOME:-/home/hatch}"

CP="$HOME/.ssh/cm-keeper/cm-lampy"
DEST="root@100.123.143.78"
CMD="${1:?usage: lampy-ssh2.sh "remote command string"}"
STATE="$HOME/workspace/ssh-keeper/state"
COOLDOWN_FILE="$STATE/cooldown-until"
LOCK_FILE="$STATE/dial.lock"
WAIT_MAX="${LAMPY_WAIT_MAX:-150}"
COOLDOWN_SECS="${LAMPY_COOLDOWN_SECS:-120}"
mkdir -p "$STATE" "$HOME/.ssh/cm-keeper"

diag() { printf 'lampy-ssh2: %s\n' "$*" >&2; }

master_alive() { ssh -o ControlPath="$CP" -O check "$DEST" >/dev/null 2>&1; }

ride_master() {
  ssh -i ~/.ssh/id_toe \
    -o ControlPath="$CP" -o ControlMaster=no \
    -o BatchMode=yes -o StrictHostKeyChecking=accept-new \
    "$DEST" "$CMD"
}

cooldown_until() { cat "$COOLDOWN_FILE" 2>/dev/null || echo 0; }
set_cooldown() { echo $(( $(date +%s) + COOLDOWN_SECS )) > "$COOLDOWN_FILE"; }
clear_cooldown() { rm -f "$COOLDOWN_FILE"; }

# Poll locally for the master for up to $1 seconds. Never dials.
# Returns 0 if the master is alive at the end of the wait.
wait_for_master() {
  local budget="$1" waited=0
  while [ "$waited" -lt "$budget" ]; do
    if master_alive; then return 0; fi
    sleep 5; waited=$((waited + 5))
  done
  master_alive
}

# --- 1. Ride ---------------------------------------------------------------
if master_alive; then
  ride_master; rc=$?
  if [ "$rc" -ne 255 ]; then
    diag "served by keeper master (ride), rc=$rc"
    exit "$rc"
  fi
  diag "keeper master died in flight (rc=255); entering recovery"
fi

# --- 2. Wait out any active cooldown ---------------------------------------
deadline=$(( $(date +%s) + WAIT_MAX ))
cu="$(cooldown_until)"
now="$(date +%s)"
if [ "$cu" -gt "$now" ]; then
  remain=$(( cu - now ))
  budget=$(( deadline - now )); [ "$remain" -lt "$budget" ] && budget="$remain"
  diag "master down, cooldown active (${remain}s left); waiting up to ${budget}s for the keeper"
  if wait_for_master "$budget"; then
    ride_master; rc=$?
    if [ "$rc" -ne 255 ]; then
      diag "served by keeper master (waited-ride), rc=$rc"
      exit "$rc"
    fi
    diag "waited-for master died in flight (rc=255); entering dial"
  fi
fi

# --- 3. One dial, under the shared lock ------------------------------------
lock_budget=$(( deadline - $(date +%s) )); [ "$lock_budget" -lt 0 ] && lock_budget=0
exec 9>"$LOCK_FILE"
if flock -w "$lock_budget" 9; then
  if master_alive; then
    ride_master; rc=$?
    flock -u 9; exec 9>&-
    if [ "$rc" -ne 255 ]; then
      diag "served by keeper master (ride after lock), rc=$rc"
      exit "$rc"
    fi
    diag "master died in flight after lock (rc=255); falling to path C gate"
  else
    sleep $((RANDOM % 3))
    diag "dialing once (shared lock held) via mux onto the keeper socket"
    "$HOME/workspace/lampy-ssh-mux.sh" "$CMD"; rc=$?
    if [ "$rc" -ne 255 ]; then
      clear_cooldown
      flock -u 9; exec 9>&-
      diag "served by fresh dial (now the shared master), rc=$rc"
      exit "$rc"
    fi
    set_cooldown
    flock -u 9; exec 9>&-
    diag "dial failed (rc=255); cooldown set for ${COOLDOWN_SECS}s; falling to path C gate"
  fi
else
  exec 9>&-
  if master_alive; then
    ride_master; rc=$?
    if [ "$rc" -ne 255 ]; then
      diag "served by keeper master (ride after lock timeout), rc=$rc"
      exit "$rc"
    fi
  fi
  diag "no master and no dial lock within ${WAIT_MAX}s; returning 255 without dialing"
  exit 255
fi

# --- 4. Path C gate: Windows hop, once, last resort -------------------------
if wait_for_master 10; then
  ride_master; rc=$?
  if [ "$rc" -ne 255 ]; then
    diag "served by keeper master (late ride at path C gate), rc=$rc"
    exit "$rc"
  fi
fi
TMP="$(mktemp)"
trap 'rm -f "$TMP"' EXIT
printf '%s\n' "$CMD" > "$TMP"
cat "$TMP" | "$HOME/workspace/toetop-ssh-kitco.sh" 'wsl -d lampy -u root -- bash'
rc=$?
if [ "$rc" -eq 255 ]; then
  set_cooldown
  diag "path C (windows/wsl hop) also failed (rc=255); cooldown extended"
else
  diag "served by path C (windows/wsl stdin hop), rc=$rc"
fi
exit "$rc"
