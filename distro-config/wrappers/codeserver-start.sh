#!/bin/sh
# code-server entrypoint for the Lampy single image.
#
# Password auth REMOVED 2026-12-18 by Kit's ruling ("it would be better not
# to have a password at all"). Access control is the tailnet-only Tailscale
# Serve port 8443 (https://lampy.taila7a335.ts.net:8443 -> 127.0.0.1:8080):
# tailnet membership is the credential, the same posture as the mail server.
# code-server therefore runs with --auth none and no password is consulted.
#
# To restore password auth: restore a backup wrapper from the password era
# (codeserver-start.sh.bak-<timestamp>) and recreate /root/codeserver.env
# (mode 600) holding a PASSWORD= assignment, then restart the codeserver
# supervisor program.
set -e
exec /opt/code-server/bin/code-server --bind-addr 0.0.0.0:8080 --auth none /workspace
