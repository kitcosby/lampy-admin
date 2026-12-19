#!/bin/bash
# One-command sync: local lampy-admin-win.ps1 -> C:\Lampy on the laptop.
# Hashes the local file before, transfers via scp over the Tailscale
# tunnel proxy, reads the deployed hash back, and fails unless equal.
# Usage: ~/workspace/lampy-admin/sync-lampy-admin.sh
set -euo pipefail

SRC="$HOME/workspace/lampy-admin/lampy-admin-win.ps1"
HOST="kitco@100.84.178.5"
DEST="C:/Lampy/lampy-admin-win.ps1"
SSH_OPTS=(-i "$HOME/.ssh/id_toe"
          -o ProxyCommand="$HOME/workspace/toetop-ssh-proxy.sh %h %p"
          -o BatchMode=yes -o StrictHostKeyChecking=accept-new
          -o ConnectTimeout=45)

LOCAL_HASH=$(sha256sum "$SRC" | cut -d' ' -f1)
echo "local  sha256: $LOCAL_HASH"

scp "${SSH_OPTS[@]}" "$SRC" "$HOST:$DEST"
echo "transferred to $DEST"

# Read the deployed hash back (EncodedCommand avoids cmd quoting issues).
PS='(Get-FileHash "C:\Lampy\lampy-admin-win.ps1" -Algorithm SHA256).Hash'
B64=$(python3 -c "
import base64,sys
print(base64.b64encode(sys.argv[1].encode('utf-16-le')).decode())" "$PS")
REMOTE_HASH=$("$HOME/workspace/toetop-ssh-kitco.sh" \
  "powershell -NoProfile -EncodedCommand $B64" \
  | tr -d '\0\r' | grep -Eio '^[0-9a-f]{64}$' | tail -1 | tr 'A-F' 'a-f')
echo "remote sha256: $REMOTE_HASH"

if [ "$LOCAL_HASH" = "$REMOTE_HASH" ]; then
  echo "OK: deployed hash matches local hash."
else
  echo "MISMATCH: local $LOCAL_HASH != remote $REMOTE_HASH" >&2
  exit 1
fi
