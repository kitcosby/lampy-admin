#!/usr/bin/env bash
# restore.sh — (re)install and start the watchd systemd unit.
# Called by the VM wake-up routine after a replacement; safe to run
# any time (idempotent).
set -u
export HOME=/home/hatch
UNIT_SRC="$HOME/workspace/watcher/watchd.service"
UNIT_DST="/etc/systemd/system/watchd.service"
if [ ! -f "$UNIT_DST" ] || ! cmp -s "$UNIT_SRC" "$UNIT_DST"; then
  cp "$UNIT_SRC" "$UNIT_DST"
  systemctl daemon-reload
  echo "watchd: unit installed"
fi
systemctl enable watchd >/dev/null 2>&1 || true
if ! systemctl is-active --quiet watchd; then
  systemctl start watchd
  echo "watchd: started"
else
  echo "watchd: already active"
fi
systemctl is-active watchd
