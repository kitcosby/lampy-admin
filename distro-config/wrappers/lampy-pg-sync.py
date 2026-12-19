#!/usr/bin/python3
"""Insert-only SQLite -> PostgreSQL sync for the Lampy admin app.

Reads one JSON request from stdin:
    {"database": "rtheory"}

Safety contract:
  * PostgreSQL rows are never updated or deleted.
  * A table is considered only when it exists in both stores and the
    SQLite row count is strictly greater than the PostgreSQL row count.
  * Missing rows are identified by a primary key or stable unique key
    that is a key in BOTH stores, contains no NULLs, and is unique in
    both stores.
  * A pg_dump backup of a table is written under
    /root/pg-sync-backups/ before that table is modified.
  * The Bible direction is disabled: PostgreSQL is the live Bible
    database and its SQLite file is only a historical snapshot.
"""

import json
import os
import sqlite3
import subprocess
import sys
from datetime import datetime, timezone

import psycopg2
from psycopg2 import sql

BACKUP_DIR = "/root/pg-sync-backups"
PG_DUMP = "/usr/local/pgsql/bin/pg_dump"
PG_HOST = "/tmp"
PG_USER = "postgres"

DATABASES = {
    "rtheory": {
        "sqlite_path": "/opt/rtheory/rtheory.db",
        "enabled": True,
        "disabled_reason": None,
    },
    "bible": {
        "sqlite_path": "/opt/bible/bible_v2.db",
        "enabled": False,
        "disabled_reason": (
            "SQLite-to-PostgreSQL sync is disabled for bible: "
            "PostgreSQL is the live Bible database."
        ),
    },
}


def utc_now():
    return datetime.now(timezone.utc).isoformat().replace("+00:00", "Z")


def run_stamp():
    return datetime.now(timezone.utc).strftime("%Y%m%dT%H%M%S%fZ")


def quote_sqlite_ident(name):
    return '"' + name.replace('"', '""') + '"'


def adapt_value(value):
    if isinstance(value, memoryview):
        return psycopg2.Binary(value.tobytes())
    if isinstance(value, (bytes, bytearray)):
        return psycopg2.Binary(bytes(value))
    return value


def sqlite_tables(conn):
    rows = conn.execute(
        "SELECT name FROM sqlite_master "
        "WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name"
    ).fetchall()
    return [r[0] for r in rows]


def sqlite_columns(conn, table):
    return [
        {"name": r[1], "type": r[2], "notnull": bool(r[3]), "pk_position": r[5]}
        for r in conn.execute(f"PRAGMA table_info({quote_sqlite_ident(table)})")
    ]


def sqlite_key_sets(conn, table):
    """Return key column lists that SQLite itself declares as PK/unique."""
    keys = []
    cols = sqlite_columns(conn, table)
    pk = [c["name"] for c in sorted(
        (c for c in cols if c["pk_position"]),
        key=lambda c: c["pk_position"],
    )]
    if pk:
        keys.append(pk)
    for row in conn.execute(f"PRAGMA index_list({quote_sqlite_ident(table)})"):
        # row: seq, name, unique, origin, partial
        if not row[2] or row[4]:
            continue
        idx_cols = [
            r[2] for r in conn.execute(
                f"PRAGMA index_info({quote_sqlite_ident(row[1])})"
            )
        ]
        # Expression indexes have NULL column names and are not usable
        # as a portable row key for this sync.
        if idx_cols and all(idx_cols) and idx_cols not in keys:
            keys.append(idx_cols)
    return keys


def pg_tables(cur):
    cur.execute(
        "SELECT tablename FROM pg_tables WHERE schemaname = 'public' "
        "ORDER BY tablename"
    )
    return [r[0] for r in cur.fetchall()]


def pg_columns(cur, table):
    cur.execute(
        """
        SELECT column_name, data_type, is_nullable, column_default,
               is_identity
        FROM information_schema.columns
        WHERE table_schema = 'public' AND table_name = %s
        ORDER BY ordinal_position
        """,
        (table,),
    )
    return [
        {
            "name": r[0],
            "type": r[1],
            "nullable": r[2] == "YES",
            "default": r[3],
            "identity": r[4] == "YES",
        }
        for r in cur.fetchall()
    ]


def pg_key_sets(cur, table):
    """Primary keys first, then usable unique indexes/constraints."""
    cur.execute(
        """
        SELECT idx.indisprimary, idx.indisunique,
               array_agg(a.attname ORDER BY keys.ord) AS cols
        FROM pg_class tbl
        JOIN pg_namespace ns ON ns.oid = tbl.relnamespace
        JOIN pg_index idx ON idx.indrelid = tbl.oid
        JOIN LATERAL unnest(idx.indkey) WITH ORDINALITY
             AS keys(attnum, ord) ON true
        JOIN pg_attribute a ON a.attrelid = tbl.oid
             AND a.attnum = keys.attnum
        WHERE ns.nspname = 'public' AND tbl.relname = %s
          AND (idx.indisprimary OR idx.indisunique)
          AND idx.indisvalid AND idx.indpred IS NULL
          AND idx.indexprs IS NULL
        GROUP BY idx.indexrelid, idx.indisprimary, idx.indisunique
        ORDER BY idx.indisprimary DESC, idx.indisunique DESC, cols
        """,
        (table,),
    )
    keys = []
    for _primary, _unique, cols in cur.fetchall():
        cols = list(cols)
        if cols and cols not in keys:
            keys.append(cols)
    return keys


def fetch_key_set_sqlite(conn, table, key):
    cols = ", ".join(quote_sqlite_ident(c) for c in key)
    rows = conn.execute(
        f"SELECT {cols} FROM {quote_sqlite_ident(table)}"
    ).fetchall()
    keys = [tuple(r) for r in rows]
    if any(any(v is None for v in k) for k in keys):
        return None, "key contains NULL values"
    if len(set(keys)) != len(keys):
        return None, "key is not unique in SQLite"
    return set(keys), None


def fetch_key_set_pg(cur, table, key):
    query = sql.SQL("SELECT {} FROM public.{}").format(
        sql.SQL(", ").join(sql.Identifier(c) for c in key),
        sql.Identifier(table),
    )
    cur.execute(query)
    keys = [tuple(r) for r in cur.fetchall()]
    if any(any(v is None for v in k) for k in keys):
        return None, "key contains NULL values"
    if len(set(keys)) != len(keys):
        return None, "key is not unique in PostgreSQL"
    return set(keys), None


def choose_key(sqlite_conn, pg_cur, table, common_cols):
    sqlite_keys = sqlite_key_sets(sqlite_conn, table)
    pg_keys = pg_key_sets(pg_cur, table)
    pg_key_sets_as_sets = [set(k) for k in pg_keys]
    candidates = []
    for key in sqlite_keys:
        if set(key) in pg_key_sets_as_sets and all(c in common_cols for c in key):
            # Preserve PostgreSQL's key column order for the matching set.
            pg_key = next(k for k in pg_keys if set(k) == set(key))
            candidates.append(pg_key)
    # Primary keys sort first in pg_key_sets; preserve that preference.
    for key in candidates:
        sqlite_set, sqlite_err = fetch_key_set_sqlite(sqlite_conn, table, key)
        if sqlite_err:
            continue
        pg_set, pg_err = fetch_key_set_pg(pg_cur, table, key)
        if pg_err:
            continue
        return key, sqlite_set, pg_set
    return None, None, None


def pg_count(cur, table):
    cur.execute(
        sql.SQL("SELECT count(*) FROM public.{}").format(sql.Identifier(table))
    )
    return int(cur.fetchone()[0])


def sqlite_count(conn, table):
    return int(
        conn.execute(
            f"SELECT count(*) FROM {quote_sqlite_ident(table)}"
        ).fetchone()[0]
    )


def backup_table(database, table, stamp):
    os.makedirs(BACKUP_DIR, mode=0o700, exist_ok=True)
    filename = f"{database}-{table}-{stamp}.sql"
    path = os.path.join(BACKUP_DIR, filename)
    cmd = [
        PG_DUMP,
        "-h", PG_HOST,
        "-U", PG_USER,
        "-d", database,
        "--table", f"public.{table}",
        "--no-owner",
        "--no-privileges",
    ]
    with open(path, "wb") as out:
        result = subprocess.run(cmd, stdout=out, stderr=subprocess.PIPE)
    if result.returncode != 0:
        try:
            os.unlink(path)
        except OSError:
            pass
        raise RuntimeError(
            "pg_dump failed for table "
            f"{table}: {result.stderr.decode('utf-8', 'replace').strip()}"
        )
    if os.path.getsize(path) == 0:
        raise RuntimeError(f"pg_dump produced an empty backup for table {table}")
    os.chmod(path, 0o600)
    return path


def adjust_sequences(cur, table, columns, inserted_rows):
    """Advance serial/identity sequences past explicitly inserted keys."""
    adjusted = []
    if not inserted_rows:
        return adjusted
    col_index = {c: i for i, c in enumerate(columns)}
    for col in columns:
        cur.execute("SELECT pg_get_serial_sequence(%s, %s)", (f"public.{table}", col))
        row = cur.fetchone()
        if not row or not row[0]:
            continue
        values = [
            r[col_index[col]] for r in inserted_rows
            if isinstance(r[col_index[col]], int)
        ]
        if not values:
            continue
        max_value = max(values)
        cur.execute("SELECT setval(%s, %s, true)", (row[0], max_value))
        adjusted.append(col)
    return adjusted


def sync_table(sqlite_conn, pg_conn, database, table, stamp):
    pg_cur = pg_conn.cursor()
    sqlite_rows = sqlite_count(sqlite_conn, table)
    pg_before = pg_count(pg_cur, table)
    report = {
        "table": table,
        "sqlite_rows": sqlite_rows,
        "pg_rows_before": pg_before,
        "inserted": 0,
        "pg_rows_after": pg_before,
        "status": "SKIPPED",
        "key": None,
        "backup": None,
        "skipped_reason": None,
        "error": None,
        "warnings": [],
    }

    if pg_before >= sqlite_rows:
        if pg_before == sqlite_rows:
            report["skipped_reason"] = (
                "Row counts are equal; this insert-only sync runs only "
                "when SQLite is strictly ahead."
            )
        else:
            report["skipped_reason"] = (
                "PostgreSQL is ahead; insert-only SQLite-to-PostgreSQL "
                "sync is not applicable."
            )
        return report

    sqlite_cols = sqlite_columns(sqlite_conn, table)
    pg_cols = pg_columns(pg_cur, table)
    sqlite_col_names = [c["name"] for c in sqlite_cols]
    pg_col_names = [c["name"] for c in pg_cols]
    common_cols = [c for c in pg_col_names if c in sqlite_col_names]

    sqlite_only = [c for c in sqlite_col_names if c not in pg_col_names]
    if sqlite_only:
        report["warnings"].append(
            "SQLite-only columns ignored: " + ", ".join(sqlite_only)
        )
    pg_only = [c for c in pg_col_names if c not in sqlite_col_names]
    if pg_only:
        report["warnings"].append(
            "PostgreSQL-only columns not populated from SQLite: "
            + ", ".join(pg_only)
        )

    required_missing = [
        c["name"] for c in pg_cols
        if c["name"] not in sqlite_col_names
        and not c["nullable"]
        and c["default"] is None
        and not c["identity"]
    ]
    if required_missing:
        report["status"] = "NOT-SYNCABLE"
        report["skipped_reason"] = (
            "PostgreSQL requires columns absent from SQLite: "
            + ", ".join(required_missing)
        )
        return report
    if not common_cols:
        report["status"] = "NOT-SYNCABLE"
        report["skipped_reason"] = "The two tables have no columns in common."
        return report

    key, sqlite_keys, pg_keys = choose_key(
        sqlite_conn, pg_cur, table, set(common_cols)
    )
    if not key:
        report["status"] = "NOT-SYNCABLE"
        report["skipped_reason"] = (
            "No primary key or stable unique key is shared by both "
            "stores and validated as unique and non-NULL in both."
        )
        return report
    report["key"] = key

    select_cols = ", ".join(quote_sqlite_ident(c) for c in common_cols)
    order_cols = ", ".join(quote_sqlite_ident(c) for c in key)
    sqlite_data = sqlite_conn.execute(
        f"SELECT {select_cols} FROM {quote_sqlite_ident(table)} "
        f"ORDER BY {order_cols}"
    ).fetchall()
    missing_rows = []
    for row in sqlite_data:
        row_tuple = tuple(row)
        key_tuple = tuple(row_tuple[common_cols.index(c)] for c in key)
        if key_tuple not in pg_keys:
            missing_rows.append(tuple(adapt_value(v) for v in row_tuple))

    if not missing_rows:
        report["skipped_reason"] = (
            "SQLite has more rows, but no missing keys: PostgreSQL "
            "contains different keys, and insert-only sync cannot "
            "reconcile changed or replaced rows."
        )
        return report

    # The backup must exist before the first write to this table.
    report["backup"] = backup_table(database, table, stamp)

    insert_sql = sql.SQL("INSERT INTO public.{} ({}) VALUES ({})").format(
        sql.Identifier(table),
        sql.SQL(", ").join(sql.Identifier(c) for c in common_cols),
        sql.SQL(", ").join(sql.Placeholder() for _ in common_cols),
    )
    try:
        pg_cur.executemany(insert_sql, missing_rows)
        adjusted = adjust_sequences(
            pg_cur, table, common_cols, missing_rows
        )
        if adjusted:
            report["warnings"].append(
                "Sequence advanced for: " + ", ".join(adjusted)
            )
        pg_conn.commit()
    except Exception as exc:
        pg_conn.rollback()
        report["status"] = "ERROR"
        report["error"] = str(exc).strip()
        report["pg_rows_after"] = pg_count(pg_cur, table)
        return report

    report["inserted"] = len(missing_rows)
    report["pg_rows_after"] = pg_count(pg_cur, table)
    report["status"] = "SYNCED"
    return report


def main():
    try:
        request = json.load(sys.stdin)
    except Exception as exc:
        print(json.dumps({"error": f"bad JSON request: {exc}"}))
        return 2

    database = (request or {}).get("database") or ""
    config = DATABASES.get(database)
    if not config:
        print(json.dumps({
            "error": f"unknown or unsupported database: {database!r}",
            "supported_databases": sorted(DATABASES),
        }))
        return 2

    report = {
        "database": database,
        "sqlite_path": config["sqlite_path"],
        "direction": "sqlite-to-postgresql",
        "mode": "insert-only",
        "started_at": utc_now(),
        "finished_at": None,
        "status": None,
        "tables": [],
        "totals": {
            "tables_considered": 0,
            "tables_synced": 0,
            "tables_skipped": 0,
            "tables_not_syncable": 0,
            "tables_error": 0,
            "inserted": 0,
        },
        "error": None,
    }

    if not config["enabled"]:
        report["status"] = "DISABLED"
        report["error"] = config["disabled_reason"]
        report["finished_at"] = utc_now()
        print(json.dumps(report, indent=2))
        return 0

    if not os.path.exists(config["sqlite_path"]):
        report["status"] = "ERROR"
        report["error"] = f"SQLite file not found: {config['sqlite_path']}"
        report["finished_at"] = utc_now()
        print(json.dumps(report, indent=2))
        return 2

    stamp = run_stamp()
    sqlite_conn = sqlite3.connect(
        f"file:{config['sqlite_path']}?mode=ro", uri=True
    )
    sqlite_conn.execute("BEGIN")
    pg_conn = psycopg2.connect(
        dbname=database, host=PG_HOST, user=PG_USER
    )
    pg_conn.autocommit = False

    try:
        lock_cur = pg_conn.cursor()
        lock_cur.execute(
            "SELECT pg_try_advisory_lock(hashtext(%s))",
            (f"lampy-pg-sync:{database}",),
        )
        if not lock_cur.fetchone()[0]:
            report["status"] = "ERROR"
            report["error"] = (
                f"A sync is already in progress for {database}."
            )
            report["finished_at"] = utc_now()
            print(json.dumps(report, indent=2))
            return 2

        pg_cur = pg_conn.cursor()
        common_tables = sorted(
            set(sqlite_tables(sqlite_conn)) & set(pg_tables(pg_cur))
        )
        for table in common_tables:
            try:
                table_report = sync_table(
                    sqlite_conn, pg_conn, database, table, stamp
                )
            except Exception as exc:
                try:
                    pg_conn.rollback()
                except Exception:
                    pass
                table_report = {
                    "table": table,
                    "sqlite_rows": None,
                    "pg_rows_before": None,
                    "inserted": 0,
                    "pg_rows_after": None,
                    "status": "ERROR",
                    "key": None,
                    "backup": None,
                    "skipped_reason": None,
                    "error": str(exc).strip(),
                    "warnings": [],
                }
            report["tables"].append(table_report)

        totals = report["totals"]
        totals["tables_considered"] = len(report["tables"])
        totals["tables_synced"] = sum(
            1 for t in report["tables"] if t["status"] == "SYNCED"
        )
        totals["tables_skipped"] = sum(
            1 for t in report["tables"] if t["status"] == "SKIPPED"
        )
        totals["tables_not_syncable"] = sum(
            1 for t in report["tables"] if t["status"] == "NOT-SYNCABLE"
        )
        totals["tables_error"] = sum(
            1 for t in report["tables"] if t["status"] == "ERROR"
        )
        totals["inserted"] = sum(t["inserted"] for t in report["tables"])
        if totals["tables_error"]:
            report["status"] = "PARTIAL_ERROR"
        elif totals["tables_not_syncable"]:
            report["status"] = "PARTIAL_NOT_SYNCABLE"
        elif totals["inserted"]:
            report["status"] = "SYNCED"
        else:
            report["status"] = "IN_SYNC"
        report["finished_at"] = utc_now()
        print(json.dumps(report, indent=2))
        return 0
    finally:
        try:
            pg_conn.rollback()
        except Exception:
            pass
        pg_conn.close()
        sqlite_conn.close()


if __name__ == "__main__":
    raise SystemExit(main())
