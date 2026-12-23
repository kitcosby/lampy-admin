#!/bin/bash
# Run a command inside the Lampy WSL distro directly, over the distro's own
# Tailscale node (lampy, 100.123.143.78), as root, WITH OpenSSH connection
# multiplexing.
# Usage: lampy-ssh-mux.sh "remote command string"
#
# Same route and key as lampy-ssh.sh, plus a ControlMaster socket: the first
# call opens the master connection (full Tailscale-proxy + SSH preauth
# handshake); later calls reuse it for ControlPersist=600s instead of paying
# a fresh preauth per call. Mirrors toetop-ssh-kitco-mux.sh, which was built
# 2026-11-11 for the calc pipeline after repeated preauth timeouts on the
# fresh-connection-per-operation path. Built 2026-11-12 when scheduled work
# moved to the direct lampy node. Windows-side work stays on the kitco
# wrappers — this route lands in the distro only.
#
# 2026-12-22 (low-connection-count reconfiguration, Kit order): the
# ControlPath is now THE keeper's socket (~/.ssh/cm-keeper/cm-lampy) — one
# shared master for every client, instead of a second master in cm-lampy.
# If the keeper's master is alive this rides it; if not, a dial here
# creates the shared master on the same path, where the keeper adopts it
# (its -O check sees the socket alive) and later callers ride it.
set -u
mkdir -p "$HOME/.ssh/cm-keeper"
exec ssh -i ~/.ssh/id_toe \
  -o ProxyCommand="$HOME/workspace/toetop-ssh-proxy.sh %h %p" \
  -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=45 \
  -o ControlMaster=auto \
  -o ControlPath="$HOME/.ssh/cm-keeper/cm-lampy" \
  -o ControlPersist=600 \
  -o ServerAliveInterval=30 -o ServerAliveCountMax=3 \
  root@100.123.143.78 "$1"
