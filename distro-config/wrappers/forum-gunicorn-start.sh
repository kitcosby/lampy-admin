#!/bin/sh
# forum-gunicorn-start.sh — supervisor entrypoint for the Lampy forum app.
#
# Loads FORUM_DB_PASS / FORUM_SECRET_KEY from the locked secrets file
# (/root/forum-secrets.env, mode 600 root:root) for whichever of them is
# not already set in the environment, then execs gunicorn exactly as the
# supervisor conf previously invoked it inline (-w 3, 127.0.0.1:8000,
# app:app from /opt/forum). The two secrets were moved out of
# /etc/supervisor/conf.d/lampy.conf on 2026-12-19 so the conf can live
# under config-as-code; the values themselves are unchanged.
# If the conf's environment= line is ever restored (rollback), the
# conf-provided values win and this file is not consulted.
set -e

SECRETS_FILE=/root/forum-secrets.env
if [ -f "$SECRETS_FILE" ]; then
  if [ -z "${FORUM_DB_PASS:-}" ] || [ -z "${FORUM_SECRET_KEY:-}" ]; then
    set -a
    . "$SECRETS_FILE"
    set +a
  fi
fi

cd /opt/forum
exec /usr/local/bin/gunicorn -w 3 -b 127.0.0.1:8000 app:app
