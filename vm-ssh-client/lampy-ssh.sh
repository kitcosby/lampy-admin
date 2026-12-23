#!/bin/bash
# Run a command inside the Lampy WSL distro directly, over the distro's own
# Tailscale node (lampy, 100.123.143.78), as root.
# Usage: lampy-ssh.sh "remote command string"
#
# Route: Tailscale Serve on the distro maps lampy.taila7a335.ts.net:22 to the
# distro's sshd-lampy (127.0.0.1:2222), so this lands directly in the distro —
# no Windows OpenSSH hop, no `wsl -d lampy` prefix. Key auth with id_toe
# (distro root authorized_keys). Proxy credential stays in the environment.
# Built 2026-11-12 after the distro got its own tailnet node (verified live:
# root session, stdin pipe, supervisorctl all working; host key
# SHA256:zIaBNDPF+kFaoL08wXVyazwUPQ+s9CFZHUenDzYITCY).
# For Windows-side work (schtasks, WSL control, Desktop Commander) keep using
# toetop-ssh-kitco.sh — this wrapper cannot reach Windows.
#
# 2026-12-22 (low-connection-count reconfiguration, Kit order): this
# wrapper used to dial a FRESH connection on every call. It now delegates
# to lampy-ssh2.sh, which rides the one shared keeper master and dials
# only under the shared lock/cooldown discipline — so every existing
# caller of lampy-ssh.sh gets the low-connection behavior without being
# repointed. Set LAMPY_SSH_LEGACY=1 to get the old fresh-dial behavior
# for a single call (debugging only; it spends a proxy connection).
set -u
if [ "${LAMPY_SSH_LEGACY:-0}" = "1" ]; then
  exec ssh -i ~/.ssh/id_toe \
    -o ProxyCommand="$HOME/workspace/toetop-ssh-proxy.sh %h %p" \
    -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=45 \
    root@100.123.143.78 "$1"
fi
exec "$HOME/workspace/lampy-ssh2.sh" "$1"
