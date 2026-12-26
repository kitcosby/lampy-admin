Living document — update these diagrams when adding features.
# lampy-admin — Architecture

> **Platform-level SAD:** The cross-repository Lampy context diagram and bounded-context ERDs are maintained in [platform-architecture.md](platform-architecture.md). This file is the repository-local SAD for the Lampy administration surface of record — the **Windows admin app v2** — and for this repo's `distro-config/` config-as-code store; consult the platform document for artifact-catalog and QA registry boundaries. The WP23/WP24 registry model is marked prototype there unless production deployment is independently verified.
>
> **Rebuilt 2026-12-18 (Wave 1 diagram rebuild)** from the verified Lampy platform SAD (SAD-LAMPY-001, CHECKED live 2026-12-18) and the 2026-12-18 diagram audit. Build order per Kit's rule: ERD first, then DFD, then context diagram last; presentation order below remains context → DFD → ERD.
>
> **Updated 2026-12-19 (diagram maintenance):** PR #7 supervisor config-as-code — the `lampy.conf` exclusion is resolved, forum secrets moved to `/root/forum-secrets.env`, `distro-config/` now holds 27 files. See the Config-as-code section, §2 P7/D3, §3 notes and the MANIFEST grounding bullet.
>
> **Updated 2026-12-26 (diagram maintenance, ERD → DFD → context):** three components landed 2026-12-20…24 (PRs #8–#13) and are now modeled. (1) **Thermal watcher** (`thermal-watcher/`, PR #11, 2026-12-23): Windows `tempwatch.ps1` (SYSTEM scheduled task, ACPI thermal zone every 60 s, `C:\Lampy\tempwatch\temp-log.csv` + `state.json`; level 1 at ≥82 °C, level 2 at ≥86 °C, release at ≤74 °C) and the distro throttle agent `lampy-tempwatch-agent.sh` (new supervisor program `tempwatch-agent`, deployed via config_gate seq 15), which sheds the pgai workers at level 1 and also stops Ollama at level 2. (2) **pgai-worker-ledger** (PR #13, 2026-12-24, config_gate seq 16): a new supervisor program running the pgai vectorizer worker for the `artifact_ledger` database; the captured `supervisor/lampy.conf` was refreshed byte-identical. The live supervisor inventory in §3 therefore grows 21 → **23 programs**. (3) **VM-side tooling** held in this repo: `vm-watcher/` (PR #10 — `watchd`/`watchctl`, a systemd unit on the Muse VM; live install `~/workspace/watcher/`, runtime state not tracked here) and `vm-ssh-client/` (PR #9 — the low-connection-count SSH reconfiguration: one shared ControlMaster socket for keeper + mux + ssh2, single dial under a flock, shared cooldown). PR #8 (2026-12-20) fixed stale constants (kitcosby updaters, localhost-forwarding windowstools, live 21-program stack) — the stale-constants grounding notes below are superseded in those respects.

## The administration surface of record

The administration surface of record is the **Windows admin app v2**: `lampy-admin-win.ps1`, a single-file PowerShell application (.NET HttpListener) that Kit runs non-elevated, as the Windows user who owns the distro, on Kit's laptop. It binds **`127.0.0.1:8900` only** and has **no token or other auth — by Kit's ruling (2026-12-18)**; Windows loopback is the boundary, and the exposure that implies was stated to and accepted by Kit. Do not re-raise unless the bind or threat model changes.

- **Port history:** v1 served `127.0.0.1:8899`. Port 8899 is now held by the `artifact-catalog-web` supervisor program via wslrelay. Any reference to the admin dashboard at 8899 is superseded.
- **Canonical source:** the distro IDE workspace copy (`/workspace/lampy-admin/lampy-admin-win.ps1` in the distro) is canonical since 2026-12-18; deployment to Windows is via `deploy-to-windows.sh` (copies to `C:\Lampy\`, hash-verifies the placed copy). This repo's copy is the version-controlled record of that source.
- **Mechanics:** control operations shell out to `wsl.exe` (which bypasses TCP); quote-bearing payloads are base64-wrapped; read probes (Ollama, httpd mod_status) use WSL localhost forwarding, which **works** as of the 2026-12-18 v2 audit. The app self-checks `/api/identity` (app id + per-run nonce) after binding; a bind conflict exits loudly.
- **Panels:** IPconfig (host/distro addressing + forwarding health); Services (all supervisor programs + PostgreSQL, §3 inventory); HTTPD (read-only route/status view); Ollama (models, pull via the `ollama-pull` supervisor program, delete behind a two-step confirm); PG (database grouping, live SQLite↔PG freshness badges, the insert-only backup-first sync action — refused outright for `bible`, where PG is authoritative and ahead — plus a query box and psql console as PG superuser via `/usr/local/bin/lampy-pg.py` over the Unix socket, single-statement guard, shell escapes blocked, database name strictly validated).

### Status of the in-distro Flask console (`console.py`)

The repo also contains `console.py` (~53K Flask app plus an embedded asyncssh admin server, `deploy/lampy-console.supervisor.conf` for a supervisord program named `console`, web `127.0.0.1:8090`, SSH admin `127.0.0.1:8022`). **It is not the centre of this architecture and is not drawn as a live system:** the SAD's CHECKED 2026-12-18 live supervisor inventory (21 programs, §3) contains **no `console` program**. Kit's 2026-12-18 ruling was to extend the PowerShell app (v2), not the in-distro Flask console and not a hybrid. The console code, its forum-auth-sharing design, and its feature tabs are therefore recorded in the Grounding notes as **code-level observations of a non-live component**; where those notes conflict with §§1–3 (live status, ports, update sources, host addresses, service inventory), §§1–3 and the SAD govern. The stale constants still present in that code (`updater.py` / `theory_updater.py` pointing at the locked-out `cosbykit-afk` account, `windowstools.py` pointing at a superseded host address and a portproxy model, `stack.py`'s 7-service model) are code defects noted here, not architecture.

### Config-as-code (`distro-config/`)

Since 2026-12-18 (PR #5) this repo also holds `distro-config/`: distro config/wrapper files captured byte-identical from the live distro, with a sha256 manifest (`distro-config/MANIFEST.md`) — 27 files since 2026-12-19 (PR #7). Supervisor, Apache and James config files deploy **only** through `config_gate.py` (in the **rad-pipeline repo's `tools/`** — verify → deploy → verify, hash-chained evidence, auto-rollback; never hand-copied). Wrapper scripts deploy by manual copy plus restart of the owning supervisor program. Four files are **excluded whole** because they embed live secrets (four James XMLs carrying TLS keystore `<secret>` elements) — never redacted-and-committed; they stay distro-only. The supervisor `lampy.conf` was the fifth exclusion until 2026-12-19 (PR #7): its `[program:forum]` environment line carried literal `FORUM_DB_PASS` / `FORUM_SECRET_KEY` values, which were moved — unchanged, not rotated — into `/root/forum-secrets.env` (mode 600, root:root, distro-only, never in this repo); the forum program now starts through `wrappers/forum-gunicorn-start.sh`, which sources that file for whichever variable is not already set, and the cleaned config is captured at `supervisor/lampy.conf` (live sha256 95c45130…) and deploys through `config_gate.py --target supervisor`.

## 1. Context diagram (level 0)

The system boundary is the **tailnet** (SAD §3.1): tailnet membership is the platform's security perimeter. The Windows host and the WSL distro are the system's **own hosts**, drawn as containers — not as external actors. The distro is its own Tailscale node (`lampy`, 100.123.143.78; the distro's own hostname is `ToE`); the Windows host is Kit's **laptop** (formerly "toetop", 100.84.178.5).

```mermaid
flowchart
    KIT["Kit — owner / operator"]
    GH["GitHub — kitcosby account (lampy-admin, r-theory-rewrite, rad-pipeline)"]
    MUSE["Muse — operator (Muse VM)"]

    subgraph TAILNET["Tailnet — trust boundary (taila7a335.ts.net)"]
        subgraph WIN["Windows host — Kit's laptop (100.84.178.5)"]
            S("0 Windows admin app v2 — lampy-admin-win.ps1, 127.0.0.1:8900, no auth (Kit's ruling)")
        end
        subgraph DISTRO["Lampy WSL distro — hostname ToE, tailnet node lampy (100.123.143.78)"]
            SUP["supervisord — 23 live programs (see §3)"]
            PG[("PostgreSQL 16 — 34 non-template databases (not under supervisord)")]
            CFG[("Live distro config — supervisor / apache / james / wrappers")]
        end
        IDE["code-server IDE — Serve :8443, --auth none (canonical admin-app source)"]
    end

    KIT -->|"dashboard requests (Windows browser, loopback)"| S
    S -->|"dashboard pages, panel data, psql results"| KIT
    S -->|"wsl.exe control commands as root (supervisorctl, pg_ctl); localhost-forwarded probes"| SUP
    SUP -->|"program state and log tails (23 programs)"| S
    S -->|"PG queries and insert-only sync via lampy-pg.py / lampy-pg-sync.py (superuser, socket)"| PG
    PG -->|"rows, freshness badges, sync reports (bible sync refused)"| S
    IDE -->|"canonical source edited in distro workspace"| S
    S -.->|"deploy-to-windows.sh: copy to C:/Lampy + hash verify"| KIT
    GH -->|"kitcosby/lampy-admin repo (this repo, incl. distro-config/)"| IDE
    MUSE -->|"SSH keeper route (lampy-ssh2.sh: keeper master → mux → Windows hop)"| DISTRO
    WINTH["Thermal watcher — tempwatch.ps1 (Windows SYSTEM task) + tempwatch-agent (supervisor)"]
    VMW["VM watcher — watchd / watchctl (systemd on the Muse VM; source in vm-watcher/)"]
    WINTH -->|"throttle level in C:/Lampy/tempwatch/state.json; level 1 sheds pgai workers, level 2 also stops Ollama"| SUP
    VMW -->|"pid, pipeline-job and supervisor-heartbeat watch events"| MUSE
    CFG -.->|"captured byte-identical into distro-config/ (PR #5; supervisor PR #7)"| GH
```

**Update-source correction:** all GitHub flows for this repo and for the R Theory site run under the active **kitcosby** account. The `cosbykit-afk` account was locked out — FINAL, 2026-11-06, 14 repos dormant — and is **not** a live update source; it is not drawn.

**Access-route correction:** Muse's automation reaches the distro over the keeper SSH route (SAD §4.12): Path A keeper ControlMaster → Path B `lampy-ssh-mux.sh` → Path C Windows hop, all via `lampy-ssh2.sh`, targeting the distro's own tailnet node (Serve :22 → `sshd-lampy` at 127.0.0.1:2222). The old `kitco@100.124.30.78` address and the `netsh portproxy` refresh model are superseded and are not drawn.

## 2. Level-1 data flow diagram

```mermaid
flowchart
    KIT["Kit — owner / operator"]
    GH["GitHub — kitcosby account"]
    RAD["rad-pipeline repo tools/ — config_gate.py, deploy_gate.py"]
    P1("1.0 Serve dashboard and verify identity")
    P2("2.0 Control stack services")
    P3("3.0 Inspect Apache httpd (read-only)")
    P4("4.0 Manage Ollama models")
    P5("5.0 Inspect PostgreSQL and sync PG from SQLite")
    P6("6.0 Deploy admin app to Windows")
    P7("7.0 Capture and deploy distro config (config-as-code)")
    P8("8.0 Watch laptop thermals and shed load")
    P9("9.0 Watch VM processes and pipeline jobs")
    D1[("D1 PostgreSQL databases (34 non-template)")]
    D2[("D2 SQLite mirrors — rtheory.db (authoritative), bible_v2.db (frozen snapshot)")]
    D3[("D3 distro-config/ store — 27 captured files + MANIFEST.md (this repo)")]
    D4[("D4 Thermal state — C:/Lampy/tempwatch/temp-log.csv and state.json (Windows host)")]
    D5[("D5 VM watcher runtime state — state.json, events/, delivered/, watches.yaml (Muse VM live install, not tracked)")]
    E_SUP["supervisord — 23 programs"]
    E_OLL["Ollama :11434"]
    E_HTTPD["Apache httpd :80"]
    E_IDE["code-server IDE workspace (canonical source)"]

    KIT -->|"dashboard requests (127.0.0.1:8900)"| P1
    P1 -->|"/api/identity self-check (app id + per-run nonce); dashboard pages"| KIT
    KIT -->|"service start / stop / restart requests"| P2
    P2 -->|"wsl.exe supervisorctl -c /etc/supervisor/conf.d/lampy.conf; pg_ctl for PostgreSQL"| E_SUP
    E_SUP -->|"program state (23 programs) and log tails"| P2
    P2 -->|"service cards (grouped Core / Bible family / Gateway + Mail / Infrastructure)"| KIT
    KIT -->|"httpd inspection requests"| P3
    P3 -->|"route table, mod_status, configtest, log reads (no config editing)"| E_HTTPD
    E_HTTPD -->|"routes /app, /bible, /api/, /r-theory; status and logs"| P3
    P3 -->|"httpd panel"| KIT
    KIT -->|"model list / pull / delete / test requests"| P4
    P4 -->|"model API calls; pulls via the ollama-pull supervisor program"| E_OLL
    E_OLL -->|"model data, /api/ps state, embed/generate results"| P4
    P4 -->|"Ollama panel (delete behind two-step confirm)"| KIT
    KIT -->|"schema, SQL, and sync requests"| P5
    P5 -->|"lampy-pg.py queries (superuser, socket, single-statement guard)"| D1
    D1 -->|"schemas, tables, rows"| P5
    P5 -->|"freshness comparison (counts per common table)"| D2
    D2 -->|"SQLite counts"| P5
    P5 -->|"insert-only, backup-first sync (lampy-pg-sync.py); bible refused"| D1
    P5 -->|"result grids, freshness badges, sync reports"| KIT
    E_IDE -->|"canonical lampy-admin-win.ps1 source"| P6
    P6 -->|"deploy-to-windows.sh: copy to C:/Lampy, hash-verify placed copy"| KIT
    GH -->|"repo clone / pull (kitcosby/lampy-admin)"| E_IDE
    P7 -->|"byte-identical capture of live supervisor / apache / james / wrapper files + sha256 manifest"| D3
    D3 -->|"supervisor, apache and james config files"| RAD
    RAD -->|"config_gate.py: verify → deploy → verify, hash-chained evidence, auto-rollback"| E_SUP
    D3 -->|"wrapper scripts: manual copy + restart of owning program"| E_SUP
    KIT -->|"ACPI thermal-zone readings every 60 s (tempwatch.ps1, SYSTEM task)"| P8
    P8 -->|"temperature log rows and published throttle level"| D4
    D4 -->|"throttle level"| P8
    P8 -->|"level 1: stop pgai-worker-bible and pgai-worker-rtheory; level 2: also stop ollama (tempwatch-agent)"| E_SUP
    MUSE -->|"watch definitions (pid, pipeline job, supervisor heartbeat)"| P9
    P9 -->|"watch state and delivered events"| D5
    P9 -->|"on-done and heartbeat events"| MUSE
```

## 3. Entity–relationship diagram

Neither the admin app nor this repo's config store owns a database. The admin app owns no data store at all: it reads and writes PostgreSQL inside the distro via `wsl.exe` helpers, against whichever database the operator selects. The ERD below therefore has two parts: (a) the platform data the admin surface operates on — the live supervisor inventory and the PostgreSQL estate — and (b) the forum schema in PostgreSQL that the repo's code (forum app and the non-live console code) reads and writes, retained from the previous revision because the schema itself is unchanged and live.

**Live supervisor inventory — CHECKED 2026-12-18 (SAD §4.1): 21 programs** (17 RUNNING, 2 EXITED as their expected end states, apache2 FATAL — anomaly OI-1 — while port 80 nevertheless serves; PostgreSQL runs outside supervisord, managed by `pg_ctl`). **Two programs were added after that check — 23 programs in the captured `lampy.conf` at HEAD (2026-12-24):** `tempwatch-agent` (2026-12-23, config_gate seq 15) and `pgai-worker-ledger` (2026-12-24, config_gate seq 16), both added as rows at the end of the table below:

| Program | State at check | Notes |
|---|---|---|
| apache2 | **FATAL** (OI-1) | Port 80 nevertheless listening |
| artifact-catalog-web | RUNNING | Holds Windows-side port 8899 via wslrelay |
| bible | RUNNING | Bible site prod (:5057) |
| bible-app-api | RUNNING | :8799 |
| bible-app-api-staging | RUNNING | |
| bible-debug | RUNNING | /rhythm 404 there by design |
| bible-staging | RUNNING | |
| cloudflared | RUNNING | Role undocumented in sources read (SAD OI-6) |
| codeserver | RUNNING | code-server, distro :8080 behind Serve :8443 |
| embed-word-variants-recovery | EXITED | One-shot recovery job; EXITED is its normal end state |
| forum | RUNNING | Forum app, gunicorn :8000 (via `forum-gunicorn-start.sh` since 2026-12-19, PR #7) |
| gwen-pipeline | RUNNING | Calc-pipeline worker (platform doc §2) |
| james | RUNNING | Apache James mail |
| mcp-gateway | RUNNING | MCP gateway v2.1.0, 35 tools |
| ollama | RUNNING | :11434 |
| ollama-pull | EXITED | On-demand model-pull runner; autostart=false, EXITED is normal |
| pgai-worker-bible | RUNNING | pgAI orchestrator worker (Bible) — split worker |
| pgai-worker-rtheory | RUNNING | pgAI orchestrator worker (R Theory) — split worker |
| remotearc-agent | RUNNING | Desktop Commander remote agent |
| sshd-lampy | RUNNING | In-distro sshd 127.0.0.1:2222, behind Serve :22 |
| tailscaled | RUNNING | The distro's own Tailscale node agent |
| tempwatch-agent | RUNNING (deployed live 2026-12-23) | Thermal throttle agent — reads the Windows watcher's published level; sheds pgai workers at level 1, also stops Ollama at level 2 (added 2026-12-23, PR #11) |
| pgai-worker-ledger | RUNNING (live conf changed 2026-12-24) | pgai vectorizer worker for the `artifact_ledger` database (the hive memory tables' vectorizers); command `pgai vectorizer worker -d postgresql://postgres@127.0.0.1:5432/artifact_ledger --poll-interval 5m` (added 2026-12-24, PR #13) |

This replaces the previous grounding's 7-service model (`STACK_SERVICES = [postgres, apache2, forum, ollama, james, pgai-worker, codeserver]`, `MANAGED` 9): the single `pgai-worker` no longer exists (split into `pgai-worker-bible` / `pgai-worker-rtheory`), `postgres` is not a supervisor program, and `console` is not in the live inventory.

```mermaid
erDiagram
    USERS {
        int id PK
        string username UK
        string email UK
        string password_hash
        bool is_admin
        datetime created_at
    }
    CATEGORIES {
        int id PK
        string name
        string description
        int sort_order
    }
    THREADS {
        int id PK
        int category_id FK
        int user_id FK
        string title
        bool is_locked
        datetime created_at
    }
    POSTS {
        int id PK
        int thread_id FK
        int user_id FK
        string body
        datetime created_at
    }
    FORUM_EVENTS {
        datetime ts
        string event_type
        int user_id FK
        int thread_id FK
    }
    FORUM_DAILY {
        datetime day
        string event_type
        int n
    }
    DOCS {
        int id PK
        string slug UK
        string title
        string body
        string diagram_kind
        binary image
        string image_mime
        datetime created_at
    }
    MAIL_USER_ROLES {
        string james_username PK
        string role
        datetime created_at
        string created_by
    }
    RTheory_CHUNKS {
        int id PK
        string source
        string title
        string heading_path
        string text
        int char_count
        string embedding
        datetime created_at
    }
    AI_VECTORIZER {
        int id
        string source_table
        string target_table
        string embedding_model
        int embedding_dimensions
    }
    CONFIG_CAPTURE {
        string repo_path PK
        string distro_path
        string sha256
        string owning_program
        string deploy_route
    }
    THERMAL_STATE {
        datetime reading_at PK
        float temperature_c
        int throttle_level
        string source_file
    }
    VM_WATCH {
        string watch_id PK
        string kind
        string target
        string state
        datetime last_event_at
    }
    USERS ||--o{ THREADS : writes
    USERS ||--o{ POSTS : writes
    CATEGORIES ||--o{ THREADS : contains
    THREADS ||--o{ POSTS : contains
    USERS o|--o{ FORUM_EVENTS : triggers
    THREADS o|--o{ FORUM_EVENTS : logs
    FORUM_EVENTS ||--o{ FORUM_DAILY : "rolled up by"
```

Forum-schema notes (unchanged from the previous revision): the console code creates two tables in the forum database — `mail_user_roles` (W-4b) and `rtheory_chunks` (R Theory vectorization). `forum_daily` is a TimescaleDB continuous-aggregate materialized view over `forum_events`. `ai.vectorizer` is the pgAI catalog the worker tab reads. `CONFIG_CAPTURE` is not a database table: it models one row of `distro-config/MANIFEST.md` per captured file (27 rows; deploy route is `config_gate.py` for supervisor/apache/james files, manual copy + restart for wrappers). `THERMAL_STATE` is likewise a file model — one reading in `C:\\Lampy\\tempwatch\\temp-log.csv` / the current level in `state.json` (OBSERVED, `thermal-watcher/tempwatch.ps1` and `thermal-watcher/lampy-tempwatch-agent.sh` at HEAD) — and `VM_WATCH` models the VM watcher's runtime state in its live install (OBSERVED, `vm-watcher/watchd.py` / `watchd.service` / README at HEAD; runtime files are not tracked in this repo). The four secret-bearing files excluded from capture are listed in the manifest and have no `CONFIG_CAPTURE` row.

## Grounding notes

> **Supersession note (2026-12-18 rebuild):** the notes below are code-level observations, most of them about `console.py` and its modules — a component **absent from the CHECKED live supervisor inventory** (see "Status of the in-distro Flask console" above). They ground what the code does, not what is live. Items marked SUPERSEDED state facts the live platform has moved past; §§1–3 and SAD-LAMPY-001 govern in every conflict.

- OBSERVED (auth.py): console logon verifies credentials against the forum `users` table (`SELECT id, username, password_hash, is_admin FROM users`) with `werkzeug.security.check_password_hash`; the signed Flask session keeps only `id`, `username`, `is_admin`. Docstring: "no separate account store". This VERIFIES the console-auth-sharing claim: admin areas gate on the forum's `is_admin` flag.
- OBSERVED (signup.py): `validate_signup` requires username 3–20 chars `[A-Za-z0-9_]`, valid email, password ≥ 8 chars, matching confirmation; `create_user` registers into `users` with `is_admin` false.
- OBSERVED (db.py): all forum reads/writes use the same SQL and validation as the forum app (title 1–200, body 1–20,000); `create_thread` inserts thread + first post + `thread_created`/`post_created` rows in `forum_events` in one commit; `create_reply` checks `is_locked` first; `keyword_search` is `posts.body ILIKE %q% OR threads.title ILIKE %q%`; `get_metrics` reads `forum_daily`; `get_users`/`set_thread_locked` are the admin tab.
- OBSERVED (schema.sql, forum repo): `users(id SERIAL PK, username VARCHAR(32) UNIQUE, email VARCHAR(254) UNIQUE, password_hash TEXT, is_admin BOOLEAN, created_at TIMESTAMPTZ, username_format CHECK)`; `categories(id SERIAL PK, name VARCHAR(80), description TEXT, sort_order INT)`; `threads(id PK, category_id REFERENCES categories, user_id REFERENCES users, title VARCHAR(200), is_locked, created_at)`; `posts(id PK, thread_id REFERENCES threads ON DELETE CASCADE, user_id REFERENCES users, body TEXT CHECK char_length(body) BETWEEN 1 AND 20000, created_at)`; `forum_events(ts TIMESTAMPTZ, event_type TEXT, user_id REFERENCES users, thread_id REFERENCES threads)` is a hypertable with no primary key; `forum_daily` is a TimescaleDB continuous-aggregate materialized view (`time_bucket('1 day', ts) AS day, event_type, COUNT(*) AS n`); `docs(id SERIAL PK, slug TEXT UNIQUE NOT NULL, title, body, diagram_kind TEXT, image BYTEA NOT NULL, image_mime TEXT NOT NULL, created_at)`. Corrects the previous doc: `slug` is UNIQUE, not PK; `forum_events` carries `ts`/`user_id`/`thread_id` FKs, not just `event_type`; `forum_daily.day` is a timestamp bucket, not a date.
- OBSERVED (mail_roles.py): `ensure_table` creates `mail_user_roles (james_username TEXT PRIMARY KEY, role TEXT CHECK (role IN ('admin','moderator')), created_at TIMESTAMPTZ DEFAULT now(), created_by TEXT)`; `james_username` has no FK to `users` — standalone entity.
- OBSERVED (rtheory.py): `ensure_tables` creates `rtheory_chunks (id SERIAL PRIMARY KEY, source TEXT, title TEXT, heading_path TEXT, text TEXT, char_count INTEGER, embedding vector(768), created_at TIMESTAMP)` when pgvector exists, `embedding TEXT` fallback otherwise; `parse_site`/`chunk_blocks` parse deployed site HTML, `embed_text` uses Ollama `nomic-embed-text`, `semantic_search` queries chunks.
- OBSERVED (worker_admin.py): worker tab reads the pgAI catalog `SELECT id, source_table, target_table, embedding_model, embedding_dimensions FROM ai.vectorizer` across databases; `ai` schema absent is the VEC-07 empty state.
- OBSERVED (stack.py) — SUPERSEDED as a live inventory: `STACK_SERVICES = [postgres, apache2, forum, ollama, james, pgai-worker, codeserver]` (7); `MANAGED = STACK_SERVICES + [bible, console]` (9); probes are real (TCP 5432 + SQL ping; HTTP 80 `/` and `/app/`; Ollama `/api/tags` JSON; James requires a `220` SMTP banner on 2587; pgai-worker from `supervisorctl status`); a card is green only when the supervisor program is RUNNING **and** its functional probe succeeds; `supervisor_control` whitelists actions to `start/stop/restart` on `MANAGED`; logs tailed from `/var/log/supervisor/<name>.log`; the console is excluded from stop-all/restart-all. The live inventory is the 21-program CHECKED list in §3: the single `pgai-worker` is split, `postgres` is not a supervisor program, and `console` is absent.
- OBSERVED (dbbrowser.py): W-1 database browser uses `DBADMIN_*` environment credentials (a second PostgreSQL role, default user `postgres`), read-only by default, per-session per-database write confirm, every statement `SET LOCAL statement_timeout = '30s'`, CSV export always read-only.
- OBSERVED (console.py): 60+ `@app.get`/`@app.post` routes covering `/stack` (control, control-all, logs), `/db/<dbname>` (schemas, table, sql, enable/disable-write, export), `/forum`, `/write`, `/docs`, `/metrics`, `/mail` (connect/disconnect/view/compose/send), `/admin` (users, lock toggle, forum-toggle, backup via `pg_dump` stream named `lampy-forum-backup-<stamp>.sql`), `/api/update` (check/apply), `/api/theory` (update-check/update-apply), `/gwen` + `/api/gwen` (chat, confirm, models list/pull/delete/test-chat/switch), `/mailadmin` (users, queues, mailboxes, roles), `/worker`, `/httpd` (status, vhosts, modules, configtest, restart, logs), `/windowstools` (proxy-status, refresh-proxy, refresh-script serving `Refresh-WslPortForwards.ps1`), `/rtheory` (deploy, parse, vectorize, search), `/login`, `/logout`, `/signup`, `/api/health`.
- OBSERVED (console.py mail vault): `_MAIL_VAULT[token] = {"user", "password"}` — credentials live only in the console process's in-memory dict keyed by `secrets.token_hex(16)`; the session cookie holds only the token; disconnect drops the entry. Never in the Flask session or on disk.
- OBSERVED (settings.py): settings live in root-owned `/opt/lampy-console/settings.json` (mode 600): `version` (default "1.1.0") and `forum_registered_only` (gates `/forum` behind logon).
- OBSERVED (updater.py) — SUPERSEDED source: the code queries `api.github.com/repos/cosbykit-afk/lampy-admin/releases/latest`, downloads the tag tarball, rotates 3 backups of `/opt/lampy-console`, preserves `settings.json`, writes the new version to settings. The `cosbykit-afk` account is locked out — FINAL (2026-11-06); the live repo is `kitcosby/lampy-admin`. The diagram's update flows (§1) point at kitcosby; this code constant is a defect, not the architecture.
- OBSERVED (theory_updater.py) — SUPERSEDED source: the code checks `cosbykit-afk/r-theory-rewrite` `site-dist` branch commit plus ledger files (`status_registry.json`, `ledger/index.html`) on `main`; `needs_rebuild` when the ledger changed but `site-dist` has not; deploy downloads the `site-dist` tarball into `/var/www/r-theory` (2 backups, `chown www-data`) and records `theory_site_sha`/`theory_ledger_sha` in settings. Same lockout correction: the live repo is `kitcosby/r-theory-rewrite`.
- OBSERVED (james_admin.py): talks to the James WebAdmin API on `localhost:8001` (`JAMES_WEBADMIN_URL`); health, users CRUD, queues, mailboxes. IMAP/SMTP paths in `mail.py` use the mailbox user's own credentials.
- OBSERVED (httpd_admin.py): `service_status`, `config_test`, `list_vhosts`, `list_modules`, `log_tail`, restart.
- OBSERVED (ollama_admin.py): model list/pull (background `_pull_worker`)/delete/test-chat/disk usage; `gwen_chat.py` `get_model`/`set_model` persist the active model in `/opt/lampy-console/.gwen_model` (override file wins over `GWEN_MODEL`).
- OBSERVED (gwen_chat.py): Gwen chat tools are read-only (`get_status`) except control actions, which are NEVER executed inline — `execute_tool` returns a pending-action token (TTL 120 s, in-process dict), `/api/gwen/confirm` executes after Kit confirms; every event is appended to `/var/log/supervisor/gwen_audit.log`.
- OBSERVED (ssh_admin.py): embedded asyncssh server on 8022; key auth only against the existing Windows `authorized_keys`; no password, no interactive shell, single-command invocations; the console can never stop or restart itself.
- OBSERVED (windowstools.py) — SUPERSEDED route: the code reaches the Windows host as `kitco@100.124.30.78` over SSH via the tailnet proxy and refreshes `netsh interface portproxy` entries (ports 5432, 80, 8000, 1143, 2587) toward the distro's WSL IP. The address was superseded in the 2026-10-06 tailnet refresh (laptop at 100.84.178.5; the distro is its own node at 100.123.143.78), and the live access model is `wsl.exe` shell-out plus working WSL localhost forwarding (SAD §7.1), with Muse's route being the keeper SSH route (SAD §4.12) — not portproxy refresh. Not drawn in §1.
- OBSERVED (deploy/lampy-console.supervisor.conf): `[program:console]` runs `/usr/bin/python3 /opt/lampy-console/console.py` as root with `FORUM_DB_*`, `FORUM_SECRET_KEY`, `CONSOLE_ALLOW_HTTP`, `CONSOLE_PORT=8090`, `DBADMIN_*` from the root-only conf file; refuses to start without `FORUM_SECRET_KEY` outside dev (security.py). (A program definition in the repo is not evidence of a live program: the CHECKED 2026-12-18 inventory has no `console`.)
- INFERRED: the previous DFD grouped the console's 60+ routes into 10 processes by feature area; that grouping described the non-live console and has been replaced by the admin-app v2 DFD in §2. The forum-schema ERD in §3 is retained because the schema is live in PostgreSQL.
- INFERRED: `ai.vectorizer` column types are not declared in the repo (only the SELECT list is observed); the ERD lists the observed columns without asserting SQL types.
- OBSERVED (GitHub main, commits since 2026-09-28): self-updater module, settings module, R Theory website updater (ledger detection + deploy), theory updater routes, website update-checker UI, forum login toggle, W-4b mail roles (module + tests), W-8 signup (routes + 9 tests), W-9 HTTPD tab (routes + 8 tests), W-8/W-9 docs, this SAD architecture doc.
- OBSERVED (`lampy-admin-win.ps1`) — v1 text SUPERSEDED by v2 (2026-12-18): the file originally observed at commit 7a3ccf02 (2026-10-13) was a single-file Windows dashboard — `System.Net.HttpListener` bound to `http://127.0.0.1:8899/` only, requests dispatched to a PowerShell runspace pool (12-concurrent HTTP serving). **v2 (built/deployed 2026-12-18) binds `127.0.0.1:8900` only, with no auth by Kit's ruling; 8899 is held by artifact-catalog-web via wslrelay.** Current source header: `[-Port 8900] [-Distro lampy]`, `LAMPY_ADMIN_PORT` override, default 8900.
- OBSERVED (`lampy-admin-win.ps1`): service model differs from the console's — six services (`apache2`, `ollama`, `forum`, `bible`, `codeserver` via `supervisorctl -c /etc/supervisor/conf.d/lampy.conf`, and `postgres` via `pg_ctl` as the postgres user, explicitly "not under supervisord"); all commands run as root inside the distro via `wsl -d lampy -u root -- bash -c`; the script fails fast when the distro is not visible to the current Windows user (WSL distros are per-user, HKCU). (v2's Services panel covers all supervisor programs in the §3 inventory, grouped Core / Bible family / Gateway + Mail / Infrastructure, plus PostgreSQL — SAD §4.9.)
- OBSERVED (`lampy-admin-win.ps1`): a PostgreSQL admin panel posts to `/api/pg/psql`; the command is base64-piped through `wsl.exe` to the distro's psql as the postgres user against the operator-selected database — no credentials or database of its own. (v2's helper is `/usr/local/bin/lampy-pg.py` over the Unix socket — SAD §4.9.)
- OBSERVED (distro-config/MANIFEST.md, PR #5 2026-12-18, updated PR #7 2026-12-19): 27 files captured byte-identical with sha256 per file — supervisor/ (1, deploy via `config_gate.py --target supervisor`), apache/ (2, `config_gate.py --target apache`), james/ (9, `config_gate.py --target james`), wrappers/ (15, manual copy + restart of the owning program; includes the new `forum-gunicorn-start.sh`, the forum program's live supervisor entrypoint since 2026-12-19, which sources `/root/forum-secrets.env` (mode 600, root:root, distro-only) for `FORUM_DB_PASS` / `FORUM_SECRET_KEY` when not already set). Excluded whole for embedded secrets: four James XMLs with active `<secret>` elements only — the former fifth exclusion, `/etc/supervisor/conf.d/lampy.conf`, was RESOLVED 2026-12-19 (PR #7): the forum credentials moved unchanged into `/root/forum-secrets.env`, the `environment=` line was removed, and the cleaned config (live sha256 95c4513021fb9b3eb8632edc448ee96208d78ad86696a2e6db603ba73b707046) is captured at `supervisor/lampy.conf`. `config_gate.py` lives in the rad-pipeline repo's `tools/` (PR #4 merged, 2026-12-18).

- OBSERVED (GitHub main, PRs #8–#13, 2026-12-20…24): PR #8 stale-constants fix (kitcosby updaters, localhost-forwarding windowstools, live 21-program stack — superseding the SUPERSEDED-source notes above in those respects); PR #9 VM SSH client low-connection-count reconfiguration (one shared ControlMaster socket for keeper + mux + ssh2; `lampy-ssh.sh` delegates to `lampy-ssh2.sh`; ssh2 v2 rides the master, waits out a shared cooldown, dials once under a flock; source in `vm-ssh-client/` per `vm-watcher/README.md`); PR #10 VM process watcher (`vm-watcher/watchd.py`, `watchctl`, `watchd.service` systemd unit, restore script; pilot verified live 2026-12-22 — pid on-done watch, pipeline-job watch, supervisor heartbeat on Lampy gwen-pipeline; runtime state stays in the live install at `~/workspace/watcher/`); PR #11 thermal watcher (`thermal-watcher/tempwatch.ps1` + `lampy-tempwatch-agent.sh` + README; thresholds in `tempwatch.ps1` only — L1 82 °C / L2 86 °C set 2026-12-23, release ≤74 °C; the agent header's stale 85/90 °C comments were corrected docs-only in PR #12); PR #13 supervisor capture refresh for `pgai-worker-ledger` (live conf changed 2026-12-24 via config_gate, evidence seq 16; capture byte-identical to live, MANIFEST sha updated; the program block is OBSERVED in `distro-config/supervisor/lampy.conf` at HEAD by code search this run).

## Relationship to the other repo

lampy-admin runs against the distro that lampy-installer creates. The installer delivers the WSL distro, the forum app, and the Windows boot task; the admin app v2 and the platform services then operate all of it. The lampy-admin repo's `Refresh-WslPortForwards.ps1` is a legacy Windows-side script from the portproxy era; the live access model is `wsl.exe` shell-out plus WSL localhost forwarding, and the distro-config flow above. Updates are independent: this repo is developed in the distro IDE workspace under the **kitcosby** GitHub account and deployed to Windows via `deploy-to-windows.sh`, and the R Theory site ships from `kitcosby/r-theory-rewrite` — neither path runs through the installer, and neither runs through the locked-out `cosbykit-afk` account.
