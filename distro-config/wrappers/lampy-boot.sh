#!/bin/bash
# lampy-boot.sh - Start Lampy services via supervisord
# Called by Windows Task Scheduler at boot/logon, and by the installer.
# Usage: lampy-boot.sh [keepalive]
#   keepalive: run supervisord in foreground (for Task Scheduler)

set -e

SUPERVISORD_CONF="/etc/supervisor/conf.d/lampy.conf"

# Ensure supervisord config exists
if [ ! -f "$SUPERVISORD_CONF" ]; then
    echo "FATAL: supervisord config not found at $SUPERVISORD_CONF" >&2
    exit 1
fi

# Ensure log directory exists
mkdir -p /var/log/supervisor /var/run/supervisor

if [ "$1" = "keepalive" ]; then
    # Run in foreground for Task Scheduler
    exec /usr/bin/supervisord -c "$SUPERVISORD_CONF" -n
else
    # Start supervisord in background, then exit
    # (supervisord with nodaemon=true needs to be backgrounded manually)
    if pgrep -f "supervisord.*lampy.conf" > /dev/null; then
        echo "supervisord already running"
    else
        echo "Starting supervisord..."
        nohup /usr/bin/supervisord -c "$SUPERVISORD_CONF" > /var/log/supervisor/boot.log 2>&1 &
        sleep 3
        if pgrep -f "supervisord.*lampy.conf" > /dev/null; then
            echo "supervisord started"
        else
            echo "FATAL: supervisord failed to start" >&2
            cat /var/log/supervisor/boot.log >&2
            exit 1
        fi
    fi
fi
