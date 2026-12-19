#!/bin/bash
# LAMPY_PULL_FG_V1 -- companion to lampy-admin-win.ps1 (v2 Ollama panel).
# Runs ONE ollama pull in the FOREGROUND under supervisord
# (program "ollama-pull", autostart=false). A background child of a
# wsl.exe session dies with that session (verified 2026-12-18), so the
# pull must be owned by supervisord, the stack's process manager.
# The model name comes from /tmp/ollama-pull-current.txt, written by
# the admin app after its own validation; progress NDJSON lands in
# /tmp/ollama-pull-<safe>.log where the app's status endpoint reads it.
name="$(cat /tmp/ollama-pull-current.txt 2>/dev/null)"
if [ -z "$name" ]; then echo "no pull requested (empty /tmp/ollama-pull-current.txt)"; exit 1; fi
safe="$(printf '%s' "$name" | tr -c 'a-zA-Z0-9._-' '_')"
req="/tmp/ollama-pull-req-$safe.json"
log="/tmp/ollama-pull-$safe.log"
printf '{"name":"%s"}' "$name" > "$req"
curl -sN -X POST http://127.0.0.1:11434/api/pull -H 'Content-Type: application/json' -d @"$req" > "$log" 2>&1
echo "pull of $name finished (curl rc=$?)"
