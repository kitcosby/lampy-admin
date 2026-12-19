#!/usr/bin/python3
"""lampy-pg.py — PostgreSQL helper for the Lampy Windows admin dashboard.

Reads a JSON request from stdin: {"db": "<database>", "sql": "<SQL>"}.
Connects as the postgres superuser over the Unix socket (peer auth —
this script must run as the postgres OS user).
Executes the SQL and writes JSON to stdout:
  {"columns": [...], "rows": [[...], ...], "rowcount": N, "error": null}
or on failure:
  {"columns": [], "rows": [], "rowcount": 0, "error": "<message>"}

Non-SELECT statements (INSERT/UPDATE/DDL) return rowcount with no rows.
Only one statement is executed per call; multi-statement strings are
rejected to keep behavior predictable.
"""
import json
import sys

import psycopg2


def main():
    try:
        req = json.load(sys.stdin)
    except Exception as e:
        print(json.dumps({"columns": [], "rows": [], "rowcount": 0,
                          "error": f"bad request: {e}"}))
        return

    db = req.get("db") or "postgres"
    sql = (req.get("sql") or "").strip()
    if not sql:
        print(json.dumps({"columns": [], "rows": [], "rowcount": 0,
                          "error": "empty SQL"}))
        return
    # Reject obvious multi-statements (psycopg2 would run only the last
    # result anyway); keep it to one statement per call.
    if sql.rstrip(";").count(";") > 0:
        print(json.dumps({"columns": [], "rows": [], "rowcount": 0,
                          "error": "one statement per call"}))
        return
    # Basic db-name sanity (identifier, not SQL)
    if not db.replace("_", "").isalnum():
        print(json.dumps({"columns": [], "rows": [], "rowcount": 0,
                          "error": "bad database name"}))
        return

    try:
        # Source-built postgres uses /tmp for the Unix socket by default.
        conn = psycopg2.connect(dbname=db, host="/tmp")
        conn.autocommit = True
        cur = conn.cursor()
        cur.execute(sql)
        if cur.description:
            cols = [d[0] for d in cur.description]
            rows = [[str(v) if v is not None else None for v in r]
                    for r in cur.fetchall()]
            out = {"columns": cols, "rows": rows,
                   "rowcount": len(rows), "error": None}
        else:
            out = {"columns": [], "rows": [],
                   "rowcount": cur.rowcount, "error": None}
        cur.close()
        conn.close()
    except Exception as e:
        out = {"columns": [], "rows": [], "rowcount": 0,
               "error": str(e).strip()[:500]}
    print(json.dumps(out))


if __name__ == "__main__":
    main()
