#!/bin/bash
# Deploy the Lampy Windows admin app from the IDE workspace to C:\Lampy.
# Run from the IDE's integrated terminal (or anywhere inside the distro):
#   cd /workspace/lampy-admin && ./deploy-to-windows.sh
set -eu

SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
SRC="$SRC_DIR/lampy-admin-win.ps1"
DEST_DIR="/mnt/c/Lampy"
DEST="$DEST_DIR/lampy-admin-win.ps1"

if [ ! -d "$DEST_DIR" ]; then
  echo "ERROR: $DEST_DIR does not exist - is the Windows C: drive mounted at /mnt/c, and does C:\\Lampy exist?" >&2
  exit 1
fi
if [ ! -f "$SRC" ]; then
  echo "ERROR: source not found: $SRC" >&2
  exit 1
fi

cp "$SRC" "$DEST"

SRC_HASH="$(sha256sum "$SRC" | awk '{print $1}')"
DEST_HASH="$(sha256sum "$DEST" | awk '{print $1}')"
echo "source: $SRC_HASH  $SRC"
echo "placed: $DEST_HASH  $DEST"
if [ "$SRC_HASH" != "$DEST_HASH" ]; then
  echo "ERROR: hash mismatch after copy - the deployed file does NOT match the source." >&2
  exit 1
fi
echo "DEPLOY OK: C:\\Lampy\\lampy-admin-win.ps1 is byte-identical to the workspace source."
echo "Run it on Windows with:  powershell -ExecutionPolicy Bypass -File C:\\Lampy\\lampy-admin-win.ps1"
echo "Then open:  http://127.0.0.1:8900/"
