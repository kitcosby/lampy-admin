# Lampy platform — System Architecture Description

**Status:** maintained architecture baseline; mixed evidence levels  
**Last reviewed:** 2026-12-18 (Wave 1 diagram rebuild, against SAD-LAMPY-001, CHECKED live 2026-12-18); **updated 2026-12-26 (diagram maintenance)** — supervisor inventory 21 → 23 programs (`tempwatch-agent` 2026-12-23 and `pgai-worker-ledger` 2026-12-24, both via config_gate; see `docs/architecture.md` §3), the thermal watcher (Windows `tempwatch.ps1` + distro throttle agent), and the VM-side `vm-watcher/` and `vm-ssh-client/` components held in this repo are now recorded; the Gwen training system is a **class of four** (Gwen, Dee, Quinn, Dex — enrolled 2026-12-24; see the gwen-training repo's architecture doc)  
**Canonical location:** `kitcosby/lampy-admin/docs/platform-architecture.md`  
**Diagram format:** Mermaid source embedded in Markdown

This is the cross-repository platform view. It complements, and does not replace, each repository's narrower `docs/architecture.md`. Repository-local diagrams remain authoritative for the internal design of their own code. Build order per Kit's rule: ERD first (§4), then the DFD-level flows (§3, §5), then the context diagram (§2) last; presentation order is context → data → ERD.

## 1. Scope and evidence rules

Lampy is a multi-repository, multi-process platform, not one monolithic application. The live Lampy installation runs natively in the `lampy` WSL2 distro on Kit's Windows laptop (the distro's own hostname is `ToE`; the Windows host is the **laptop**, formerly "toetop"). `lampy-single` is a separate container-image build/validation vehicle; it is not the live Lampy runtime. `lampy-installer` provisions a WSL installation. `lampy-admin` supplies the Windows administration app v2 (the administration surface of record — see `docs/architecture.md`) and the `distro-config/` config-as-code store. `lampy-deps` supplies build dependencies.

The platform now also includes:
- A tool-mediated MCP gateway (v2.1.0, 35 tools, privilege tiers Full / Data / Read-only) for scoped inspection and approved operations by the external AI lanes.
- A private, tailnet-only mail system (Apache James) used as the RAD team's coordination channel.
- A calc pipeline (`pipeline_client.py` → `calc_jobs` → `gwen-pipeline`) running Wolfram / Python / Sage / SQL jobs, and the Gwen training system (class of four since 2026-12-24: Gwen, Dee, Quinn, Dex) it shares a database with.
- Config-as-code: `distro-config/` in this repo, deployed to the distro through `config_gate.py` (rad-pipeline `tools/`).
- An artifact discovery/catalog layer, with a metadata catalog and a separate PostgreSQL/pgvector embedding store.
- A bug/CR evidence model with lifecycle records, append-only events/evidence, artifact associations, remote mappings, synchronization state, and integrity-chain support. The detailed WP23/WP24 implementation inspected for this revision is in a **disposable QA workspace**. It is therefore shown as a prototype/qualification boundary, not as a verified production registry.
- Gwen training content, including connector read/write operating lessons. The training database is a distinct data domain; it is not the bug registry or artifact catalog.

Evidence labels used below:
- **OBSERVED** — directly inspected in a repository, tool response, or live schema.
- **REPORTED** — supplied by Kit or Muse but not independently rechecked in this review.
- **PROTOTYPE** — present in the disposable WP23/WP24 implementation; not proof of production deployment.
- **INFERRED** — a logical relationship or architectural grouping, not a declared database foreign key or deployed integration.

Do not interpret a line in a conceptual diagram as proof of a production connection, authorization, or deployment.

## 2. Platform context diagram (level 0)

Solid flows represent observed platform interactions or established repository responsibilities. Dashed flows indicate prototype, qualification, or logical-reference relationships whose production integration is not established by this document.

**The security perimeter is the tailnet** (SAD §3.1): tailnet membership is the credential. Mail is tailnet-only by Kit's ruling (2026-12-09); the IDE runs `--auth none` on that basis; the Windows admin app is Windows-loopback only with no auth by Kit's ruling; and there is **no public path into the distro** — the public internet reaches GitHub Pages only. GPT's cloud side can never reach the distro directly; its access rides the gateway plugin / Desktop Commander path from the host (the `remotearc-agent` supervisor program).

```mermaid
flowchart LR
    KIT["Kit — owner / operator"]
    GPT["GPT — architecture, testing, evidence (gateway Full tier)"]
    GROK["Grok — primary coder (gateway Full tier)"]
    GEMINI["Gemini — cross-check lane (gateway Full tier)"]
    MUSE["Muse — operator / implementation and QA"]
    GWEN["Gwen — trainee (gwen:latest, on-host)"]
    DEE["Dee — trainee (deepseek-r1:1.5b, on-host)"]
    USERS["Forum and BibleApp users"]
    VM["Muse VM — automation, pipeline_client.py, lampy-ssh2.sh"]
    INSTALL["lampy-installer repository"]
    DEPS["lampy-deps release assets"]
    SINGLE["lampy-single build / validation repo"]
    GITHUB["GitHub — kitcosby account: repositories and releases"]
    RAD["rad-pipeline repo tools/ — deploy_gate.py, config_gate.py"]

    subgraph TAILNET["Tailnet — trust boundary (taila7a335.ts.net, owned by kitcosby@gmail.com)"]
        subgraph WIN["Windows host — Kit's laptop (100.84.178.5)"]
            ADMIN["Windows admin app v2 — 127.0.0.1:8900, no auth (Kit's ruling)"]
            DC["Desktop Commander / remotearc-agent path (GPT's host-side route)"]
        end
        subgraph LIVE["Live Lampy WSL2 runtime — distro lampy, hostname ToE, tailnet node 100.123.143.78"]
            APACHE["Apache HTTP server :80 — /app, /bible, /api/, /r-theory"]
            FORUM["Forum Flask application :8000"]
            PG[("PostgreSQL 16 / TimescaleDB / pgvector — 34 non-template databases")]
            OLLAMA["Ollama :11434 — gwen:latest, deepseek-r1:1.5b (Dee), qwen3:0.6b, nomic-embed-text"]
            JAMES["Apache James mail — 7 accounts (kit, muse, gpt, gwen, gemini, grok, claude); IMAPS 1993 / SMTPS 2465 / submission 2587 loopback + Tailscale Serve; SMTP 2525, IMAP 1143; tailnet-only"]
            CODE["code-server IDE — distro :8080 behind Serve :8443, --auth none"]
            WORKERS["pgai workers — pgai-worker-bible, pgai-worker-rtheory"]
            MCP["Lampy MCP gateway v2.1.0 — 35 tools; tiers Full / Data / Read-only; server-side mail identity binding"]
            BIBLE["Bible website / BibleApp API services (:5057 prod, staging, debug; :8799 API)"]
            PIPE["gwen-pipeline — calc_jobs worker (wolfram / python / sage / sql)"]
            TRAIN[("gwen_training database — manual 31 tasks / 104 steps, manual.reports, calc_jobs")]
            SSHD["sshd-lampy 127.0.0.1:2222 behind Serve :22; tailscaled"]
        end
    end

    subgraph CATALOG["Artifact catalog services"]
        META[("Artifact metadata catalog — SQLite")]
        EMBED[("artifact_embedding_store — PostgreSQL/pgvector")]
    end

    subgraph QA["QA / prototype boundary — not production-qualified"]
        REG[("WP23/WP24 bug + CR registry implementation")]
        REL["Artifact relationship snapshots"]
        APPROVAL["OWNER approval / signed authority model"]
    end

    KIT -->|"owner instructions and approvals"| GPT
    KIT -->|"implementation direction and acceptance"| MUSE
    GPT <-->|"design, evidence, handoffs"| MUSE
    GPT -->|"scoped MCP tool calls (Full tier)"| MCP
    GROK -->|"scoped MCP tool calls (Full tier)"| MCP
    GEMINI -->|"scoped MCP tool calls (Full tier)"| MCP
    MUSE -->|"MCP tool calls; claude@ speaks for Kit in the PM loop"| MCP
    GPT -->|"host-side route for cloud-originated access"| DC
    DC -->|"remote agent inside the distro"| LIVE
    GWEN -->|"training sessions and study-group exchanges (class of two)"| TRAIN
    DEE -->|"training sessions and study-group exchanges (class of two)"| TRAIN
    GWEN <-->|"prompts, chat, embeddings (Ollama)"| OLLAMA
    DEE <-->|"prompts, reasoning (Ollama)"| OLLAMA
    USERS -->|"HTTP requests (via httpd)"| APACHE
    APACHE -->|"routes to applications"| FORUM
    APACHE -->|"routes to Bible services"| BIBLE
    KIT -->|"dashboard (Windows loopback only)"| ADMIN
    ADMIN -->|"wsl.exe control as root; localhost-forwarded probes"| LIVE
    FORUM <-->|"forum data"| PG
    BIBLE <-->|"Bible data and application services"| PG
    WORKERS <-->|"vectorization jobs and records"| PG
    WORKERS <-->|"embedding requests"| OLLAMA
    JAMES <-->|"mail-first coordination: lanes check own inbox; instructions only From kit@ / claude@"| GPT
    JAMES <-->|"mail lanes (own accounts)"| GROK
    JAMES <-->|"mail lanes (own accounts)"| GEMINI
    JAMES <-->|"mail lanes (own accounts)"| MUSE
    MCP <-->|"scoped PostgreSQL queries (pg_query all non-template DBs; pg_write tier-gated)"| PG
    MCP <-->|"mail_list / mail_get / mail_send with server-side bound identity"| JAMES
    MCP <-->|"artifact metadata discovery"| META
    MCP <-->|"embedding and nearest-neighbor lookup"| EMBED
    VM -->|"pipeline_client.py job submission → calc_jobs"| PIPE
    PIPE -->|"terminal status and stored output (52,838 done / 4,174 failed at 2026-12-18 check)"| VM
    VM -->|"SSH keeper route: Path A keeper master → Path B mux → Path C Windows hop (lampy-ssh2.sh)"| SSHD
    WIN <-->|"WSL lifecycle, scheduled tasks (LampyStackBoot)"| INSTALL
    INSTALL <-->|"release/image and script retrieval"| GITHUB
    DEPS -->|"offline build dependency archives"| SINGLE
    SINGLE -->|"container image publication / release artifacts"| GITHUB
    GITHUB -->|"kitcosby/lampy-admin repo, incl. distro-config/ (27 captured files)"| LIVE
    LIVE -.->|"distro-config/ capture: live apache / james / wrapper files, byte-identical + sha256 manifest"| GITHUB
    RAD -->|"deploy_gate.py — the ONLY production path for gateway.py / app_v2.py (verify-deploy-verify, hash-chained evidence)"| MCP
    RAD -->|"config_gate.py — verify-deploy-verify for distro-config/ apache + james files"| LIVE

    MCP -.->|"prototype registry tools / artifact references"| REG
    REG -.->|"artifact IDs and evidence links; logical references only"| META
    REG -.->|"candidate relationship snapshots"| REL
    APPROVAL -.->|"authority boundary; not part of registry hash chain"| REG
```

### Context interpretation

1. **Live runtime:** Apache, forum, Bible services, PostgreSQL, Ollama, James, code-server, the split pgai workers, the MCP gateway, and the calc pipeline run inside the WSL runtime boundary under supervisord — **21 programs** in the CHECKED 2026-12-18 inventory (17 RUNNING, 2 EXITED as expected end states, apache2 FATAL — SAD anomaly OI-1 — while :80 nevertheless serves), plus PostgreSQL outside supervisord — **growing to 23 programs at 2026-12-24** with `tempwatch-agent` (thermal throttle; sheds pgai workers at ≥82 °C and also stops Ollama at ≥86 °C, driven by the Windows-side `tempwatch.ps1` state file) and `pgai-worker-ledger` (pgai vectorizer worker for the `artifact_ledger` database), both deployed through config_gate (evidence seq 15 and 16) This diagram is not a per-program inventory; `docs/architecture.md` §3 carries the full list. There is **no in-distro Flask admin console program** in that inventory; the administration surface is the Windows admin app v2 plus the IDE.
2. **Administration:** `lampy-admin` supplies the Windows admin app v2 (`127.0.0.1:8900`, no auth by Kit's ruling; canonical source in the distro IDE workspace, deployed via `deploy-to-windows.sh`) — not a live in-distro console. The repo's `console.py` code is absent from the live supervisor inventory; see the repository-local SAD for its status.
3. **MCP access:** the gateway is **v2.1.0 with 35 tools**; privilege tiers **Full / Data / Read-only** are set at token approval and stick across refreshes. GPT, Grok, and Gemini are all Full-tier lanes and James mail lanes (7 accounts). Mail identity is bound server-side per OAuth client; kit@/claude@ cannot be sent-as through the gateway. Production changes to `gateway.py` / `app_v2.py` go only through `deploy_gate.py`. Tool visibility does not itself grant owner authorization.
4. **Mail contract:** James is tailnet-only (Kit's ruling, 2026-12-09): IMAPS 1993 / SMTPS 2465 / submission 2587 bind loopback in-distro and are exposed via Tailscale Serve; SMTP 2525 and IMAP 1143 (plain login disabled) also listen. TLS cert for lampy.taila7a335.ts.net expires 2027-02-10, renewal manual.
5. **IDE contract:** code-server runs in-distro on :8080, exposed tailnet-only via Serve at `https://lampy.taila7a335.ts.net:8443/`, with `--auth none` by Kit's ruling — tailnet membership is the credential.
6. **Calc pipeline and training:** Muse's automation submits jobs via `pipeline_client.py` (Muse VM) into `calc_jobs` (PG `gwen_training`), executed by `gwen-pipeline`; client exit 3 = TRANSPORT_ERROR, never substituted with a local run. The training system in the same database is a **class of two — Gwen and Dee** — under the retooled manual (31 tasks / 104 steps, 2026-12-18) with a study-group driver.
7. **Access route:** Muse reaches the distro over the keeper SSH route (SAD §4.12): Path A keeper ControlMaster → Path B `lampy-ssh-mux.sh` → Path C Windows hop, via `lampy-ssh2.sh`, to the distro's own tailnet node (Serve :22 → `sshd-lampy` 127.0.0.1:2222). No stale host addresses or portproxy model are drawn.
8. **Config-as-code:** 27 distro config/wrapper files are captured byte-identical into this repo's `distro-config/` (PR #5, 2026-12-18; supervisor config added PR #7, 2026-12-19). Supervisor/Apache/James files deploy only through `config_gate.py` (rad-pipeline `tools/`, PR #4); wrappers deploy by manual copy + restart. Four secret-bearing files (James XMLs with TLS keystore `<secret>` elements) are excluded whole and stay distro-only. The supervisor `lampy.conf` exclusion was resolved 2026-12-19 (PR #7): the forum credentials it carried moved unchanged into `/root/forum-secrets.env` (mode 600, root:root, distro-only), the forum program starts through `wrappers/forum-gunicorn-start.sh`, and the cleaned config is captured at `supervisor/lampy.conf`.
9. **Artifact catalog:** metadata discovery and embedding retrieval are separate persistence concerns. The metadata catalog's SQLite schema was not available for direct inspection during this revision. Do not infer its internal tables from the PostgreSQL embedding schema.
10. **Bug/CR system:** the registry and signed authority components shown in the QA boundary reflect inspected WP23/WP24 source in a disposable workspace. Production deployment and trust qualification are not established here. Dashed lines are intentional.
11. **Repository roles:** installer and dependency repositories are build/provisioning inputs, not runtime databases. The `lampy-single` container image is a separate build artifact and is deliberately not drawn as the live runtime. All GitHub flows run under the active **kitcosby** account; the locked-out `cosbykit-afk` account (FINAL, 2026-11-06) is not a platform source and is not drawn.

## 3. Data ownership and persistence boundaries

| Data domain | Persistence / owner | Evidence status | Boundary rule |
|---|---|---|---|
| Forum accounts, categories, threads, posts, events, docs, mail roles, R Theory chunks | Live Lampy PostgreSQL forum database | OBSERVED in existing `lampy-admin` SAD and forum schema notes | The forum `users` table is the forum's own account store; do not merge this schema with artifact or registry stores. |
| Bible application data and services | Live Lampy PostgreSQL and Bible service components | Existing platform records; exact tables vary by Bible subsystem | Keep Bible-specific schema details in BibleApp SADs. PG is authoritative and AHEAD of the frozen SQLite snapshot for `bible`; the admin sync refuses that direction. |
| Calc jobs and training manual | Live Lampy PostgreSQL `gwen_training` — `calc_jobs`, `manual.tasks` / `manual.steps` (31 / 104), `manual.reports` | CHECKED live 2026-12-18 (SAD §4.8, §6.2) | One database, two domains: pipeline jobs and the Gwen/Dee class-of-two manual. See ERD §4.5. |
| Gateway tokens, tiers, mail identity bindings | `tokens.json`, /home/mcpgw/gateway (mcpgw-owned, mode 600, written in place) | CHECKED live 2026-12-18 (SAD §4.4) | Sole authority for gateway auth. Never config-as-code material. |
| James accounts and mailboxes | James JPA store under /opt/james | CHECKED live 2026-12-18 (SAD §4.5, §6.4) | Sole authority for mail; no per-user maildir exists to inspect. |
| Distro configuration (supervisor, apache, James XML, wrappers) | This repo's `distro-config/` — 27 files + sha256 MANIFEST.md | OBSERVED (PR #5, 2026-12-18; PR #7, 2026-12-19) | Supervisor/Apache/James files deploy only via `config_gate.py`; 4 secret-bearing James XMLs excluded whole, distro-only; forum secrets live in `/root/forum-secrets.env` (distro-only). See ERD §4.6. |
| Artifact metadata and source locations | Local SQLite metadata catalog | Catalog service is observed; internal SQLite schema was not readable in this review | Treat as an opaque metadata service until schema is inspected through an authorized read path. |
| Artifact text chunks and vectors | `artifact_catalog.public.artifact_embedding_store` | LIVE SCHEMA OBSERVED | Separate PostgreSQL database; no FK to the metadata catalog or bug registry is asserted. |
| Bug/CR records, events, evidence, relations, mappings, sync, chain | WP23/WP24 registry implementation | PROTOTYPE source inspected in disposable QA workspace | Do not label as live production schema until live deployment and migration are independently verified. |
| Gwen connector training | `gwen_training`, `manual.tasks`, `manual.steps` | LIVE writes and readback verified 2026-12-08; manual retooled to 31 tasks / 104 steps 2026-12-18 | Training instructions are content, not authorization policy enforcement. |
| Signed OWNER approvals | Separate authority subsystem in WP23/WP24 source | PROTOTYPE | Not part of the registry's local hash-chain coverage; do not infer production trust from local signatures or chain state. |

## 4. Entity–relationship diagrams

These ERDs are deliberately separated by persistence boundary. They are not one global relational schema. A relationship between stores is shown as a logical association in the notes, never as a cross-database foreign key unless a real FK is verified.

### 4.1 Live forum / administration data

This is the forum schema already documented in the repository-local `lampy-admin` SAD. The forum app reads and writes this schema; the admin app's PG panel can inspect it. No live admin console shares or owns it.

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
    RTHEORY_CHUNKS {
        int id PK
        string source
        string title
        string heading_path
        string text
        int char_count
        string embedding
        datetime created_at
    }
    USERS ||--o{ THREADS : writes
    USERS ||--o{ POSTS : writes
    CATEGORIES ||--o{ THREADS : contains
    THREADS ||--o{ POSTS : contains
    USERS o|--o{ FORUM_EVENTS : triggers
    THREADS o|--o{ FORUM_EVENTS : logs
    FORUM_EVENTS ||--o{ FORUM_DAILY : "rolled up by"
```

**Grounding:** the forum schema and console behavior are documented in `docs/architecture.md` in this repository. `FORUM_DAILY` is a Timescale continuous aggregate over `FORUM_EVENTS`. `MAIL_USER_ROLES.james_username` is not a foreign key to `USERS`. `RTHEORY_CHUNKS.embedding` is vector(768) when pgvector is available, with a text fallback in the documented implementation.

### 4.2 Live artifact embedding store

The following columns were read from the live PostgreSQL schema `artifact_catalog.public.artifact_embedding_store` on 2026-12-08. The schema response established column names and types, but did not establish primary-key, unique, or foreign-key constraints; therefore none are asserted in this diagram.

```mermaid
erDiagram
    ARTIFACT_EMBEDDING_STORE {
        uuid embedding_uuid
        text artifact_id
        int chunk_seq
        text chunk
        vector embedding
        text model
        text text_sha256
        timestamptz embedded_at
    }
```

**Live observation (2026-12-08):** 2,817 embedding rows across 960 distinct artifact IDs; one embedding model represented in the queried dataset. These are point-in-time counts, not fixed schema properties.

Logical identity is carried by `artifact_id` in the embedding rows. This document does **not** assert that `artifact_id` is an FK to a row in the separate SQLite metadata catalog or to a bug/CR record. Such links require application-level resolution and source verification.

### 4.3 WP23/WP24 bug and change-request model — prototype only

The model below summarizes entities found in the disposable WP23/WP24 implementation. It is a conceptual ERD of the inspected prototype, not a declaration that these tables exist in a production database. The implementation uses record types QA and CR with distinct state machines, append-only evidence/history patterns, external synchronization support, and separate approval authority.

```mermaid
erDiagram
    RECORD {
        string public_id PK
        string record_type
        string status
        string title
        datetime created_at
        datetime updated_at
        int revision
        int schema_version
        json payload
    }
    RECORD_EVENT {
        string record_ref
        string event_type
        datetime occurred_at
        json event_payload
    }
    EVIDENCE {
        string record_ref
        string evidence_class
        string provenance
        string limitations
        string content_hash
        string locator
        json related_artifact_ids
    }
    REPOSITORY {
        string repository_id PK
        string name
    }
    RECORD_REPOSITORY {
        string record_ref
        string repository_ref
    }
    REMOTE_MAPPING {
        string record_ref
        string remote_system
        string remote_id
        string mapping_state
    }
    DUPLICATE_RELATION {
        string source_record_ref
        string target_record_ref
        string relation_state
    }
    CR_ARTIFACT {
        string cr_ref
        string kind
        string role
        string locator
        string source_refs
        string source_commit
        string content_hash
        string evidence_class
        string verification_state
    }
    CR_ACCEPTANCE_TEST {
        string cr_ref
        int ordinal
        string result
    }
    RAD_EVIDENCE_PAYLOAD {
        string evidence_ref
        string record_ref
        json structured_payload
    }
    SYNC_OPERATION {
        string operation_id
        string operation_state
        int attempts
        string request_hash
        json readback
        string retry_class
    }
    REGISTRY_CHAIN_ENTRY {
        int sequence
        string entry_class
        string entry_hash
        string previous_hash
    }
    RECORD ||--o{ RECORD_EVENT : has
    RECORD ||--o{ EVIDENCE : supported_by
    RECORD ||--o{ RECORD_REPOSITORY : associated_with
    REPOSITORY ||--o{ RECORD_REPOSITORY : participates_in
    RECORD ||--o{ REMOTE_MAPPING : maps_to
    RECORD ||--o{ DUPLICATE_RELATION : relates_to
    RECORD ||--o{ CR_ARTIFACT : references
    RECORD ||--o{ CR_ACCEPTANCE_TEST : defines
    EVIDENCE ||--o{ RAD_EVIDENCE_PAYLOAD : structured_as
    RECORD ||--o{ RAD_EVIDENCE_PAYLOAD : scoped_to
```

**Prototype model notes:**

- `RECORD` supports QA and CR record types; status semantics are type-specific. Revision and schema-version fields support controlled evolution.
- `RECORD_EVENT` and `EVIDENCE` are append-only lifecycle/evidence concepts. Evidence classes include VERIFIED, DEMONSTRATED, ATTESTED, and INFERRED, with provenance, limitations, content hash, locator, and related artifact IDs.
- `RECORD_REPOSITORY` represents the record↔repository association. `REMOTE_MAPPING` tracks external issue mappings and states such as observed, pending, active, stale, conflict, and removed.
- `DUPLICATE_RELATION` represents candidate/confirmed/rejected duplicate relationships between records.
- `CR_ARTIFACT` and `CR_ACCEPTANCE_TEST` hold change-request artifacts and ordered acceptance tests. Acceptance results include PASS, ATTESTED, NOT_RUN, and BLOCKED.
- `RAD_EVIDENCE_PAYLOAD` stores structured RAD payloads separately from the evidence envelope.
- `SYNC_OPERATION` models idempotent external side effects, attempts, request hashes, readback, and retry classification. Worker leases, epochs, events, cursors, and checkpoints are operational coordination tables and are intentionally omitted from this core conceptual ERD.
- The prototype registry hash chain v1 covers record state, record events, evidence, RAD evidence payloads, duplicate relations, CR artifacts, and CR acceptance tests. v2 adds record-history coverage. The chain does not cover operational sync/mapping/repository tables or the separate signed approval subsystem.
- `APPROVAL_GRANT` and `APPROVAL_EVENT` are intentionally not drawn as registry-chain children: the inspected source treats signed OWNER authority as a separate subsystem. A local chain or signature does not by itself establish production trust or an external witness.
- The registry's `related_artifact_ids` and CR artifact references are application-level identifiers. They are not database FKs into the independent metadata catalog or embedding store.

### 4.4 Artifact relationship snapshots — prototype / catalog interface

The inspected relationship-catalog source defines append-only candidate relationship snapshots with fields including `snapshot_id`, `artifact_id`, `locator`, `content_sha256`, `role`, `source_ref`, `source_commit`, `baseline_sha256`, `manifest_sha256`, `recorded_at`, and `row_sha256`. This is a source-level observation in the QA implementation; deployment and exact production storage are not established.

```mermaid
erDiagram
    RELATIONSHIP_SNAPSHOT {
        string snapshot_id
        string artifact_id
        string locator
        string content_sha256
        string role
        string source_ref
        string source_commit
        string baseline_sha256
        string manifest_sha256
        datetime recorded_at
        string row_sha256
    }
```

The external candidate relationship v2 model exists in the inspected source, but its complete schema was not verified for this revision. It is therefore not expanded here.

### 4.5 Live `gwen_training` — calc pipeline and training manual

PostgreSQL database `gwen_training` (CHECKED live 2026-12-18, SAD §4.8 / §6.2) holds two live domains in one store: the calc pipeline's `calc_jobs` and the training `manual` schema. Column detail below is limited to what the SAD verifies (job kinds, statuses, counts, task/step counts); unverified columns are not asserted.

```mermaid
erDiagram
    CALC_JOBS {
        string kind "wolfram | python | sage | sql"
        string status "staged | running | done | failed"
        string requested_by
        string payload
        string stored_output
    }
    MANUAL_TASKS {
        int task_no PK "31 tasks (2026-12-18 retool)"
        string title
    }
    MANUAL_STEPS {
        int step_no PK "104 steps across the manual"
        int task_no FK
        string instruction
    }
    MANUAL_REPORTS {
        string report_ref
        int task_no FK
        string verdict "execution-graded"
    }
    MANUAL_TASKS ||--o{ MANUAL_STEPS : contains
    MANUAL_TASKS ||--o{ MANUAL_REPORTS : reported_by
```

**Grounding:** at the 2026-12-18 check, `calc_jobs` grouped by status returned **done 52,838 / failed 4,174**, with no staged or running rows. Jobs are submitted by `pipeline_client.py` (Muse VM) or the training drivers and executed by the `gwen-pipeline` supervisor program; training sessions run through the same job substrate with `requested_by` guards. The manual holds **31 tasks / 104 steps** since the 2026-12-18 retool; the study-group driver (cron, 2 h cadence) runs Gwen **and Dee** through it collaboratively. `CALC_JOBS` is drawn unconnected: the SAD establishes no FK between `calc_jobs` and the manual schema.

### 4.6 Config-as-code — `distro-config/` and the config gate

Not a database: a file-level model of this repo's `distro-config/` store (27 files, PR #5 + PR #7) and its deployment paths. One manifest row per captured file; the four excluded secret-bearing files have no row.

```mermaid
erDiagram
    CONFIG_CAPTURE {
        string repo_path PK "supervisor/ apache/ james/ wrappers/"
        string distro_path
        string sha256
        string owning_program
        string deploy_route "config_gate | manual copy + restart"
    }
    CONFIG_EXCLUSION {
        string distro_path PK
        string reason "embedded live secret — excluded whole"
    }
    GATE_EVIDENCE {
        string record_ref
        string target
        string entry_hash
        string previous_hash
    }
    CONFIG_CAPTURE ||--o{ GATE_EVIDENCE : "deployed through (supervisor/apache/james rows only)"
```

**Grounding:** `distro-config/MANIFEST.md` records each captured file's distro path and sha256 and its deploy route: supervisor/, apache/ and james/ files through `config_gate.py` (rad-pipeline `tools/`, PR #4 — verify → deploy → verify, hash-chained evidence chain of its own, auto-rollback; the gate's live James deploy proof is deferred to the first real James config change, dry-runs only until then), wrappers/ by manual copy + restart of the owning supervisor program. Excluded whole: four James XMLs with active TLS keystore `<secret>` elements. `/etc/supervisor/conf.d/lampy.conf` was excluded whole until 2026-12-19 (literal forum credentials in its `environment=` line); PR #7 moved those values unchanged into `/root/forum-secrets.env` (mode 600, root:root, distro-only), the forum program now starts via `wrappers/forum-gunicorn-start.sh`, and the cleaned config is captured at `supervisor/lampy.conf` (sha256 95c45130…). Credential stores (`tokens.json`, `*.env`, keystores) are never config-as-code material.

## 5. Operational and authority constraints

- Treat tool discovery, token scope, server-side write toggles, and owner approval as separate controls. None substitutes for another.
- PostgreSQL write operations, filesystem writes, service control, inbox publication/acknowledgement, dump/restore verification, and privileged shell execution each have distinct tool contracts and authorization requirements.
- The MCP gateway's read/write tools do not imply that all databases or operations are writable. The write path is constrained by token scope (tier Full / Data / Read-only), server-side toggle, and operation validation.
- **Tailnet is the perimeter.** Mail is tailnet-only (Kit's ruling, 2026-12-09); the IDE's `--auth none` and the admin app's no-auth loopback bind are Kit's rulings on the same basis — do not re-raise either unless the bind or threat model changes.
- **Production changes to `gateway.py` / `app_v2.py` go only through `deploy_gate.py`** (rad-pipeline `tools/`), and **distro config changes in `distro-config/` (supervisor/apache/james) go only through `config_gate.py`** — both verify-deploy-verify with hash-chained evidence. No side-channel production edits.
- Mail-first coordination: lanes check their own James inbox, accept instructions only From kit@/claude@, verify from source, and report by mail. Gateway mail sends carry the server-side bound identity; kit@/claude@ are hard-refused as gateway-mail identities.
- Do not automatically replay an operation whose outcome is ambiguous. Verify state independently before retrying.
- The registry prototype's local integrity chain is not an external witness, production trust anchor, or proof of production deployment.
- Keep artifact metadata, embedding vectors, forum content, Bible data, Gwen training, and QA/CR registry records as separate bounded data domains.
- The installer and `lampy-single` image are not the live WSL runtime. Do not infer live service topology from a container build recipe.
- Muse's SSH access uses the keeper route (Paths A/B/C via `lampy-ssh2.sh`); fallback to the Windows hop happens only on SSH transport failure (exit 255).

## 6. Repository-local SADs

This platform SAD is an index and cross-system view. Use the repository-local architecture document for implementation detail:

- `lampy-admin/docs/architecture.md` — Windows admin app v2 (administration surface of record), the non-live Flask console code and its status, PG sync, and the `distro-config/` config-as-code store.
- `lampy-installer/docs/architecture.md` — Windows/WSL installation, boot tasks, database/forum setup, and Bible website refresh.
- `lampy-single/docs/architecture.md` — separate Docker image build and validation vehicle; not the live Lampy runtime.
- `lampy-deps/docs/architecture.md` — offline build dependency archives and release assets.

Update this platform document when a new persistence boundary, runtime service, cross-repository flow, or authority boundary is introduced. Update the repository-local SAD when that repository's own implementation changes.

## 7. Open verification items

1. Inspect the artifact metadata catalog's SQLite schema through an authorized read path and replace its opaque box with a grounded ERD if warranted.
2. Independently verify whether the WP23/WP24 registry has since been deployed or migrated into any live environment. Until then, retain the PROTOTYPE label.
3. Verify the external candidate relationship v2 schema and its deployed status before expanding section 4.4.
4. ~~Reconcile the platform context diagram against current live service probes~~ — DONE in this revision (2026-12-18): the context diagram, gateway contract (v2.1.0, 35 tools, tiers), James/IDE contracts, calc pipeline, Dee, keeper SSH route, and config-as-code flow are reconciled against SAD-LAMPY-001's CHECKED live inventory (21 supervisor programs). Carried anomaly: apache2 reports FATAL in supervisorctl while port 80 serves (SAD OI-1) — needs a supervised restart window, Kit's call.
5. Confirm the precise production trust/witness status separately from local registry-chain integrity.
6. First real James config change through `config_gate.py` (its live James deploy proof is deferred until then; dry-runs only).

---
**Change note (2026-12-08):** Added a platform-level context diagram and separated ERDs for forum/admin data, the live artifact embedding store, the WP23/WP24 prototype registry, and candidate artifact relationship snapshots. Explicitly marked non-production evidence and removed any implication of cross-database foreign keys.

**Change note (2026-12-18, Wave 1 rebuild):** Rebuilt in Kit's build order (ERD → DFD-level flows → context last) against SAD-LAMPY-001 and the 2026-12-18 diagram audit, closing the platform file's audited gaps: added Grok and Gemini as Full-tier gateway + mail lanes; added Dee and the live class-of-two training system; drew the tailnet as the named trust boundary (not a generic network) with the Desktop Commander / remotearc-agent route; corrected the Windows host label (laptop, not "ToE" — ToE is the distro's hostname); contracted the gateway (v2.1.0, 35 tools, tiers, deploy gate), James (7 accounts, 1993/2465/2587 loopback + Serve, tailnet-only), and the IDE (Serve :8443, `--auth none`); added the Muse VM, the keeper SSH route, `pipeline_client.py` → `calc_jobs` → `gwen-pipeline`; replaced the phantom in-distro admin console box with the Windows admin app v2 (127.0.0.1:8900, no auth); noted the apache2 FATAL anomaly (OI-1); added the `gwen_training` ERD (§4.5) and the config-as-code ERD and flows (§4.6, distro-config/ + `config_gate.py`, post-SAD ground truth from PRs #4/#5). All GitHub flows are under the active kitcosby account.
