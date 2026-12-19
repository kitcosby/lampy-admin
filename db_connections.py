#!/usr/bin/env python3
"""List current PostgreSQL connections (observe-only).

Purpose: show every live connection to the database server — which
process, which user, which database, from which client address, in
what state, and what query (if any) it is running right now.

Usage:
    FORUM_DB_HOST=127.0.0.1 FORUM_DB_PORT=5432 FORUM_DB_NAME=forum \
    FORUM_DB_USER=forum FORUM_DB_PASS=<password> \
        python3 db_connections.py

    Connection settings come from the same FORUM_DB_* environment
    variables as lampy-admin/db.py. The password is never printed and
    never appears in argv.

Observe-vs-change verdict: OBSERVE-ONLY. This script runs exactly one
SELECT against pg_stat_activity and prints the rows. It changes
nothing in the database and writes nothing to disk. (Deciding line:
LIST_CONNECTIONS_SQL below is a SELECT; there is no INSERT, UPDATE,
DELETE, or file write anywhere in this file.)

Output columns: pid | user | database | client_addr | state |
query_start | current query (truncated to 120 characters).
"""

import os
import sys

# --- connection settings (same FORUM_DB_* variables as db.py) ---
DB_HOST = os.environ.get("FORUM_DB_HOST", "127.0.0.1")
DB_PORT = int(os.environ.get("FORUM_DB_PORT", "5432"))
DB_NAME = os.environ.get("FORUM_DB_NAME", "forum")
DB_USER = os.environ.get("FORUM_DB_USER", "forum")
DB_PASS = os.environ.get("FORUM_DB_PASS", "")

# OBSERVE-ONLY: the single SELECT this script ever runs. No writes.
LIST_CONNECTIONS_SQL = """
SELECT pid,
       usename AS "user",
       datname AS database,
       client_addr,
       state,
       query_start,
       LEFT(query, 120) AS query
FROM pg_stat_activity
ORDER BY pid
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
                cur.execute(LIST_CONNECTIONS_SQL)
                cols = [d[0] for d in cur.description]
                rows = cur.fetchall()
    except Exception as e:  # connection failure: report, don't guess
        print("ERROR: could not list connections: %s: %s"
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
    print("\n%d connection(s)." % len(rows))
    return 0


if __name__ == "__main__":
    sys.exit(main())
