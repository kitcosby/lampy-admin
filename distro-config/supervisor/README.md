# supervisor/ — the live supervisor config, under config-as-code

`lampy.conf` here is a verbatim copy of the live
`/etc/supervisor/conf.d/lampy.conf`, captured **2026-12-19**
(sha256 95c4513021fb9b3eb8632edc448ee96208d78ad86696a2e6db603ba73b707046).
Changes deploy through `config_gate.py --target supervisor`
(rad-pipeline `tools/`) — never hand-copy this file onto the distro.

This directory was intentionally empty until 2026-12-19: the config's
`[program:forum]` `environment=` line carried literal
`FORUM_DB_PASS` and `FORUM_SECRET_KEY` values, and this repo is
public. The values were moved — unchanged, not rotated — into
`/root/forum-secrets.env` (mode 600, root:root, distro-only, never in
git), and the forum program now starts through
`../wrappers/forum-gunicorn-start.sh`, which sources that file for
whichever variable is not already set and then execs the same
gunicorn invocation the config previously carried inline. With the
literals gone and a credential scan clean, the config itself is
captured here. See the resolution note in the Exclusions section of
[../MANIFEST.md](../MANIFEST.md).
