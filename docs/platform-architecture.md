# Lampy platform — System Architecture Description

**Status:** maintained architecture baseline; mixed evidence levels  
**Last reviewed:** 2026-12-08  
**Canonical location:** `kitcosby/lampy-admin/docs/platform-architecture.md`  
**Diagram format:** Mermaid source embedded in Markdown

This is the cross-repository platform view. It complements, and does not replace, each repository's narrower `docs/architecture.md`. Repository-local diagrams remain authoritative for the internal design of their own code.

## 1. Scope and evidence rules

Lampy is a multi-repository, multi-process platform, not one monolithic application. The live Lampy installation runs natively in the `lampy` WSL2 distro on the Windows host. `lampy-single` is a separate container-image build/validation vehicle; it is not the live Lampy runtime. `lampy-installer` provisions a WSL installation. `lampy-admin` supplies the administration console and Windows-side companion. `lampy-deps` supplies build dependencies.

The platform now also includes:
- A tool-mediated MCP gateway for scoped inspection and approved operations.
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

```mermaid
flowchart LR
    KIT["Kit — owner / operator"]
    GPT["GPT — research, design, verification"]
    MUSE["Muse — implementation and QA"]
    GWEN["Gwen — local assistant and training"]
    USERS["Forum and BibleApp users"]
    WIN["Windows host — ToE"]
    INSTALL["lampy-installer repository"]
    DEPS["lampy-deps release assets"]
    GITHUB["GitHub repositories and releases"]
    TAIL["Tailscale network"]

    subgraph LIVE["Live Lampy WSL2 runtime — distro: lampy"]
        APACHE["Apache HTTP server"]
        FORUM["Forum Flask application"]
        ADMIN["lampy-admin console + SSH admin"]
        PG[("PostgreSQL 16 / TimescaleDB / pgvector")]
        OLLAMA["Ollama — models, embeddings, chat"]
        JAMES["Apache James mail"]
        CODE["code-server / development tools"]
        WORKERS["pgai workers — corpus-specific"]
        MCP["Lampy MCP gateway"]
        BIBLE["Bible website / BibleApp API services"]
        TRAIN[("Gwen training database")]
        ARTSQL[("artifact_catalog PostgreSQL database")]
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
    GPT -->|"scoped MCP tool calls"| MCP
    MUSE -->|"QA and implementation access"| MCP
    GWEN -->|"training and approved connector workflows"| TRAIN
    USERS -->|"HTTP requests"| APACHE
    APACHE -->|"routes to applications"| FORUM
    APACHE -->|"routes to Bible services"| BIBLE
    ADMIN <-->|"admin UI / SSH requests"| KIT
    ADMIN <-->|"forum and operational data"| PG
    ADMIN <-->|"service control / health / logs"| WIN
    FORUM <-->|"forum data"| PG
    BIBLE <-->|"Bible data and application services"| PG
    WORKERS <-->|"vectorization jobs and records"| PG
    WORKERS <-->|"embedding requests"| OLLAMA
    ADMIN <-->|"model and chat requests"| OLLAMA
    ADMIN <-->|"mail administration and messaging"| JAMES
    MCP <-->|"allowlisted DB, file, catalog, inbox, service tools"| LIVE
    MCP <-->|"artifact discovery and nearest-neighbor lookup"| META
    MCP <-->|"embedding lookup"| EMBED
    META <-->|"artifact metadata and locations"| EMBED
    WIN <-->|"WSL lifecycle, scheduled tasks, port forwarding"| INSTALL
    INSTALL <-->|"release/image and script retrieval"| GITHUB
    INSTALL <-->|"build dependency retrieval"| DEPS
    LIVE <-->|"remote administration and access"| TAIL
    MCP <-->|"approved agent interactions"| GPT
    MCP <-->|"approved agent interactions"| MUSE

    MCP -.->|"prototype registry tools / artifact references"| REG
    REG -.->|"artifact IDs and evidence links; logical references only"| META
    REG -.->|"candidate relationship snapshots"| REL
    APPROVAL -.->|"authority boundary; not part of registry hash chain"| REG
```

### Context interpretation

1. **Live runtime:** Apache, forum, Bible services, PostgreSQL, Ollama, James, code-server, pgai workers, and the MCP gateway are represented within the WSL runtime boundary. Exact process supervision differs by service; this diagram is not a Supervisor program inventory.
2. **Administration:** `lampy-admin` includes the Flask console and Windows companion. The console shares the forum `users` table for its own login; it does not create a separate account database.
3. **MCP access:** the gateway exposes scoped tools for PostgreSQL, files, catalog discovery, inbox, service probes/control, and other approved operations. Tool visibility does not itself grant owner authorization.
4. **Artifact catalog:** metadata discovery and embedding retrieval are separate persistence concerns. The metadata catalog's SQLite schema was not available for direct inspection during this revision. Do not infer its internal tables from the PostgreSQL embedding schema.
5. **Bug/CR system:** the registry and signed authority components shown in the QA boundary reflect inspected WP23/WP24 source in a disposable workspace. Production deployment and trust qualification are not established here. Dashed lines are intentional.
6. **Repository roles:** installer and dependency repositories are build/provisioning inputs, not runtime databases. The `lampy-single` container image is a separate build artifact and is deliberately not drawn as the live runtime.

## 3. Data ownership and persistence boundaries

| Data domain | Persistence / owner | Evidence status | Boundary rule |
|---|---|---|---|
| Forum accounts, categories, threads, posts, events, docs, mail roles, R Theory chunks | Live Lampy PostgreSQL forum database | OBSERVED in existing `lampy-admin` SAD and forum schema notes | Console authentication shares `users`; do not merge this schema with artifact or registry stores. |
| Bible application data and services | Live Lampy PostgreSQL and Bible service components | Existing platform records; exact tables vary by Bible subsystem | Keep Bible-specific schema details in BibleApp SADs. |
| Artifact metadata and source locations | Local SQLite metadata catalog | Catalog service is observed; internal SQLite schema was not readable in this review | Treat as an opaque metadata service until schema is inspected through an authorized read path. |
| Artifact text chunks and vectors | `artifact_catalog.public.artifact_embedding_store` | LIVE SCHEMA OBSERVED | Separate PostgreSQL database; no FK to the metadata catalog or bug registry is asserted. |
| Bug/CR records, events, evidence, relations, mappings, sync, chain | WP23/WP24 registry implementation | PROTOTYPE source inspected in disposable QA workspace | Do not label as live production schema until live deployment and migration are independently verified. |
| Gwen connector training | `gwen_training`, `manual.tasks`, `manual.steps` | LIVE writes and readback verified 2026-12-08 | Training instructions are content, not authorization policy enforcement. |
| Signed OWNER approvals | Separate authority subsystem in WP23/WP24 source | PROTOTYPE | Not part of the registry's local hash-chain coverage; do not infer production trust from local signatures or chain state. |

## 4. Entity–relationship diagrams

These ERDs are deliberately separated by persistence boundary. They are not one global relational schema. A relationship between stores is shown as a logical association in the notes, never as a cross-database foreign key unless a real FK is verified.

### 4.1 Live forum / administration data

This is the forum schema already documented in the repository-local `lampy-admin` SAD. The console reads and writes this schema; it does not own a separate account store.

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

**Grounding:** the forum schema and console behavior are documented in `docs/architecture.md` in this repository. `FORUM_DAILY` is a Timescale continuous aggregate over `FORUM_EVENTS). `MAIL_USER_ROLES.james_username` is not a foreign key to `USERS). `RTHEORY_CHUNKS.embedding` is vector(768) when pgvector is available, with a text fallback in the documented implementation.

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
    RECORD ||--o{ SYNC_OPERATION : may_trigger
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

## 5. Operational and authority constraints

- Treat tool discovery, token scope, server-side write toggles, and owner approval as separate controls. None substitutes for another.
- PostgreSQL write operations, filesystem writes, service control, inbox publication/acknowledgement, dump/restore verification, and privileged shell execution each have distinct tool contracts and authorization requirements.
- The MCP gateway's read/write tools do not imply that all databases or operations are writable. The write path is constrained by token scope, server-side toggle, and operation validation.
- Do not automatically replay an operation whose outcome is ambiguous. Verify state independently before retrying.
- The registry prototype's local integrity chain is not an external witness, production trust anchor, or proof of production deployment.
- Keep artifact metadata, embedding vectors, forum content, Bible data, Gwen training, and QA/CR registry records as separate bounded data domains.
- The installer and `lampy-single` image are not the live WSL runtime. Do not infer live service topology from a container build recipe.

## 6. Repository-local SADs

This platform SAD is an index and cross-system view. Use the repository-local architecture document for implementation detail:

- `lampy-admin/docs/architecture.md` — Flask administration console, Windows dashboard, forum DB access, services, mail, Ollama/Gwen, HTTPD, R Theory administration.
- `lampy-installer/docs/architecture.md` — Windows/WSL installation, boot tasks, database/forum setup, and Bible website refresh.
- `lampy-single/docs/architecture.md` — separate Docker image build and validation vehicle; not the live Lampy runtime.
- `lampy-deps/docs/architecture.md` — offline build dependency archives and release assets.

Update this platform document when a new persistence boundary, runtime service, cross-repository flow, or authority boundary is introduced. Update the repository-local SAD when that repository's own implementation changes.

## 7. Open verification items

1. Inspect the artifact metadata catalog's SQLite schema through an authorized read path and replace its opaque box with a grounded ERD if warranted.
2. Independently verify whether the WP23/WP24 registry has since been deployed or migrated into any live environment. Until then, retain the PROTOTYPE label.
3. Verify the external candidate relationship v2 schema and its deployed status before expanding section 4.4.
4. Reconcile the platform context diagram against current live service probes and the current installer release before treating the service inventory as a complete operational topology.
5. Confirm the precise production trust/witness status separately from local registry-chain integrity.

---
**Change note (2026-12-08):** Added a platform-level context diagram and separated ERDs for forum/admin data, the live artifact embedding store, the WP23/WP24 prototype registry, and candidate artifact relationship snapshots. Explicitly marked non-production evidence and removed any implication of cross-database foreign keys.
