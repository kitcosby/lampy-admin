# VM-side SSH client for the Lampy distro

The client half of the Lampy connection: the wrappers and keeper that run
on Muse's VM and reach the Lampy WSL distro over its own Tailscale node
(root@100.123.143.78). The distro-side counterparts (supervisor config,
service wrappers) live in `../distro-config/`.

## Files

- `lampy-ssh.sh` — the basic entry point. Since 2026-12-22 it delegates to
  `lampy-ssh2.sh` (set `LAMPY_SSH_LEGACY=1` for the old fresh-dial call).
- `lampy-ssh-mux.sh` — SSH over the shared ControlMaster socket.
- `lampy-ssh2.sh` — the resilient client: ride the shared master, wait out
  the shared cooldown, dial once under a lock, Windows hop last.
- `ssh-keeper/lampy-keeper.sh` + `lampy-keeper.service` — the systemd
  keeper that maintains the one persistent master connection.
- `ssh-keeper/README.md` — the keeper's full operations and restore
  record (read it before touching the route after a VM replacement).

## The low-connection-count discipline (2026-12-22)

The tunnel proxy between the VM and the tailnet resets NEW connections in
waves when the fresh-connection rate climbs (SSH reports the dead peer as
"UNKNOWN port 65535"). An established master rides through the waves, so
the client side is configured to spend fresh connections as a scarce,
shared resource:

- ONE master socket for every client: `~/.ssh/cm-keeper/cm-lampy`.
  Whoever lands a master there — keeper or a client dial — everyone else
  rides it.
- A failed dial sets a shared cooldown (`ssh-keeper/state/cooldown-until`,
  120s default). Callers during a cooldown wait and poll locally instead
  of dialing into the wave.
- Dials are serialized with a shared lock (`ssh-keeper/state/dial.lock`);
  the keeper takes the same lock before starting a master and publishes
  its backoff as the cooldown.
- The Windows/WSL hop (Path C) is a once-only last resort.

Verified live the day it shipped: three concurrent calls with the master
down produced exactly one dial; the other two waited and rode it.

Not in this folder, by design: `proxy.env` (holds the tunnel-proxy
credential — never commit it) and the pre-change script backups
(`*.bak-20261222-pre-lowconn`, kept on the VM only).
