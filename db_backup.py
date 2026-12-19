#!/usr/bin/env python3
"""Take a pg_dump backup of the forum database (state-changing: filesystem).

Purpose: write a complete plain-SQL dump of the forum database to a
timestamped file, then verify the dump is real (non-empty, valid
PostgreSQL dump header). A backup exists so the database can be
restored after data loss; a backup that was never verified is only a
hope, not a backup.

Usage:
    FORUM_DB_HOST=127.0.0.1 FORUM_DB_PORT=5432 FORUM_DB_NAME=forum \
    FORUM_DB_USER=forum FORUM_DB_PASS=<password> \
        python3 db_backup.py [output_dir]

    output_dir defaults to ./backups (created if missing). The file is
    named forum-YYYYMMDD-HHMMSS.sql. Connection settings come from the
    same FORUM_DB_* environment variables as lampy-admin/db.py. The
    password is passed to pg_dump via the PGPASSWORD environment
    variable — never in argv, never printed.

Observe-vs-change verdict: STATE-CHANGING (filesystem only). This
script creates one new file on disk and changes nothing inside the
database — pg_dump only reads. (Deciding lines: the open(out_path,
"x") exclusive-create below, which refuses to overwrite; pg_dump is
invoked with no write-back flags.)

Safety: refuses to overwrite an existing file (exclusive create);
verifies the dump afterwards (size > 0 and valid dump header);
reports the backup's location and size on success.
"""

import os
import subprocess
import sys
from datetime import datetime, timezone

# --- connection settings (same FORUM_DB_* variables as db.py) ---
DB_HOST = os.environ.get("FORUM_DB_HOST", "127.0.0.1")
DB_PORT = os.environ.get("FORUM_DB_PORT", "5432")
DB_NAME = os.environ.get("FORUM_DB_NAME", "forum")
DB_USER = os.environ.get("FORUM_DB_USER", "forum")
DB_PASS = os.environ.get("FORUM_DB_PASS", "")

DUMP_HEADER = b"PostgreSQL database dump"


def main(argv):
    out_dir = argv[1] if len(argv) > 1 else "backups"
    try:
        os.makedirs(out_dir, exist_ok=True)
    except OSError as e:
        print("ERROR: cannot create output dir %r: %s" % (out_dir, e),
              file=sys.stderr)
        return 1

    stamp = datetime.now(timezone.utc).strftime("%Y%m%d-%H%M%S")
    out_path = os.path.join(out_dir, "forum-%s.sql" % stamp)

    # STATE-CHANGING (filesystem): exclusive create — refuse to
    # overwrite an existing file instead of silently replacing it.
    if os.path.exists(out_path):
        print("ERROR: refusing to overwrite existing file: %s" % out_path,
              file=sys.stderr)
        return 1

    # pg_dump reads the database; credentials travel via environment,
    # never argv (visible in `ps`).
    env = dict(os.environ)
    env["PGHOST"] = DB_HOST
    env["PGPORT"] = DB_PORT
    env["PGUSER"] = DB_USER
    env["PGPASSWORD"] = DB_PASS
    env["PGDATABASE"] = DB_NAME

    try:
        with open(out_path, "x") as f:  # "x": fail if file appeared
            proc = subprocess.run(
                ["pg_dump", "--no-password", "--format=plain",
                 "--file=-"],
                stdout=f, stderr=subprocess.PIPE, env=env, timeout=600)
    except FileExistsError:
        print("ERROR: refusing to overwrite existing file: %s" % out_path,
              file=sys.stderr)
        return 1
    except FileNotFoundError:
        print("ERROR: pg_dump not found on PATH.", file=sys.stderr)
        return 1
    except subprocess.TimeoutExpired:
        print("ERROR: pg_dump timed out after 600s.", file=sys.stderr)
        return 1
    if proc.returncode != 0:
        err = proc.stderr.decode("utf-8", "replace").strip()[-500:]
        print("ERROR: pg_dump failed (exit %d): %s"
              % (proc.returncode, err), file=sys.stderr)
        return 1

    # Verify: non-empty and carries the plain-dump header. A 0-byte or
    # headerless file is a failed backup, not a backup.
    try:
        size = os.path.getsize(out_path)
        with open(out_path, "rb") as f:
            head = f.read(4096)
    except OSError as e:
        print("ERROR: cannot read back %s: %s" % (out_path, e),
              file=sys.stderr)
        return 1
    if size == 0:
        print("ERROR: backup is 0 bytes: %s" % out_path, file=sys.stderr)
        return 1
    if DUMP_HEADER not in head:
        print("ERROR: %s lacks the PostgreSQL dump header — "
              "not a valid dump." % out_path, file=sys.stderr)
        return 1

    print("Backup OK: %s (%d bytes)" % (out_path, size))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
