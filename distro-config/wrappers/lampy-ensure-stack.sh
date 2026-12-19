#!/bin/bash
# lampy-ensure-stack.sh - start the Lampy stack only if supervisord is not already running.
# Called every few minutes by the LampyStackWatchdog scheduled task.
if pgrep -f "supervisord.*lampy.conf" >/dev/null 2>&1; then
    exit 0
fi
exec /usr/local/bin/lampy-stack-start.sh
