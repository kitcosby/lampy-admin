#!/usr/bin/env python3
"""Report table sizes in the forum database (observe-only).

Purpose: show how much disk each table uses — total size, data size,
index size — plus the planner's row estimate, biggest first. An
administrator uses this to spot runaway growth (a table far bigger
than its row count suggests means bloat or a missing VACUUM).

Usage:
    FORUM_DB_HOST=127.0.0.1 FORUM_DB_PORT=5432 FORUM_DB_NAME=forum \
    FORUM_DB_USER=forum FORUM_DB_PASS=<password> \
        python3 db_table_sizes.py

    Connection settings come from the same FORUM_DB_* environment
    variables as lampy-admin/db.py. The password is never printed and
    never appears in argv.

Observe-vs-change verdict: OBSERVE-ONLY. This script runs exactly one
SELECT (pg_total_relation_size / pg_relation_size / pg_indexes_size
are read-only size functions; reltuples is a planner estimate) and
prints the rows. It changes nothing in the database and writes
nothing to disk. (Deciding line: TABLE_SIZES_SQL below is a SELECT;
there is no INSERT, UPDATE, DELETE, or file write anywhere in this
file.)

Output columns: table | total | data | indexes | est. rows.
Sizes are human-readable (kB, MB). Row counts are planner estimates
(reltuples), not exact counts — exact counts would need a full scan.
"""

import os
import sys

# --- connection settings (same FORUM_DB_* variables as db.py) ---
DB_HOST = os.environ.get("FORUM_DB_HOST", "127.0.0.1")
DB_PORT = int(os.environ.get("FORUM_DB_PORT", "5432"))
DB_NAME = os.environ.get("FORUM_DB_NAME", "forum")
DB_USER = os.environ.get("FORUM_DB_USER", "forum")
DB_PASS = os.environ.get("FORUM_DB_PASS", "")

# OBSERVE-ONLY: the single SELECT this script ever runs. The
# pg_*_size functions only measure; reltuples is a stored estimate.
TABLE_SIZES_SQL = """
SELECT relname AS table,
       pg_size_pretty(pg_total_relation_size(c.oid)) AS total,
       pg_size_pretty(pg_relation_size(c.oid)) AS data,
       pg_size_pretty(pg_indexes_size(c.oid)) AS indexes,
       c.reltuples::bigint AS est_rows
FROM pg_class c
JOIN pg_namespace n ON n.oid = c.relnamespace
WHERE n.nspname = 'public' AND c.relkind = 'r'
ORDER BY pg_total_relation_size(c.oid) DESC
"""


def main():
    import psycopg

    try:
        conninfo = (
            "host=%s port=%d dbname=%s user=%s password=%s connect_timeout=5"
            % (DB_HOST, DB_PORT, DB_NAME, DB_USER, DB_PASS)
        )
        with psycopg.connect(conninfo) as conn:
            with conn.cursor() as cur:
                cur.execute(TABLE_SIZES_SQL)
                cols = [d[0] for d in cur.description]
                rows = cur.fetchall()
    except Exception as e:  # connection failure: report, don't guess
        print("ERROR: could not read table sizes: %s: %s"
              % (type(e).__name__, e), file=sys.stderr)
        return 1

    widths = [len(c) for c in cols]
    str_rows = [[("" if v is None else str(v)) for v in r] for r in rows]
    for r in str_rows:
        for i, v in enumerate(r):
            widths[i] = max(widths[i], len(v))

    def fmt(vals):
        return " | ".join(v.ljust(widths[i]) for i, v in enumerate(vals))

    print(fmt(cols))
    print("-+-".join("-" * w for w in widths))
    for r in str_rows:
        print(fmt(r))
    print("\n%d table(s). Row counts are planner estimates." % len(rows))
    return 0


if __name__ == "__main__":
    sys.exit(main())
