# Lampy Windows Admin App — IDE development home

This folder, `/workspace/lampy-admin/` inside the Lampy distro, is the
development home of the Lampy Windows administrator app, by Kit's ruling of
2026-12-18. The app is developed from the Lampy IDE (code-server,
https://lampy.taila7a335.ts.net:8443/) — the IDE's workspace root is
`/workspace`, so this folder is right there when the IDE opens.

## The loop

1. Edit `lampy-admin-win.ps1` here in the IDE.
2. Deploy from the IDE's integrated terminal:

   ```
   cd /workspace/lampy-admin
   ./deploy-to-windows.sh
   ```

   The script copies the script to `C:\Lampy\lampy-admin-win.ps1` (the
   distro sees the Windows drive at `/mnt/c`), verifies the placed copy's
   sha256 equals the source, and prints both hashes.
3. Run or restart the app on Windows as before:

   ```
   powershell -ExecutionPolicy Bypass -File C:\Lampy\lampy-admin-win.ps1
   ```

   then open http://127.0.0.1:8900/.

## Source of truth

**This copy is canonical for future development.** The copy on Muse's VM at
`~/workspace/lampy-admin/` is a snapshot as of 2026-12-18 — pull changes
from here; do not edit both copies.

## Files

- `lampy-admin-win.ps1` — the current app (v2). This is the file you edit.
- `lampy-admin-win-v1.ps1` — the original October build, kept for reference.
- `deploy-to-windows.sh` — the deploy script described above.
- `sync-lampy-admin.sh` — the older VM-to-Windows deploy script, kept for
  reference; the IDE deploy script above supersedes it for day-to-day work.
- `lampy-ollama-pull-fg.sh` — a **source copy only**. The live copy is
  installed in the distro (run by the `ollama-pull` supervisor program);
  editing this copy changes nothing until it is deliberately installed.

## PG freshness sync (round 2, 2026-12-18)

The PG panel's freshness badges are actionable. When the R Theory copy
computes **BEHIND**, its card shows a **Sync PG from SQLite** button
(with an in-UI confirm). The sync companion is
`/usr/local/bin/lampy-pg-sync.py` (source copy in this folder,
`lampy-pg-sync.py`): insert-only SQLite -> PostgreSQL merge by primary /
stable unique key, with a per-table `pg_dump` backup under
`/root/pg-sync-backups/` before any table is modified, and a per-table
JSON report shown in the panel. It never updates or deletes PG rows, and
it is idempotent (a second run inserts 0). Bible never gets the button:
PostgreSQL is the live Bible database, `bible_v2.db` is a frozen
snapshot, and the companion refuses the bible direction outright.
