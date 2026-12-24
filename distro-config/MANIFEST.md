# distro-config/ — the Lampy distro config surface, as code

Verbatim snapshot of record of the live configuration of the Lampy WSL
distro, captured **2026-12-18**. Each file below is byte-identical to
the live file at its distro path (sha256 recorded at capture).

**This repo is PUBLIC.** The capture set was credential-scanned before
commit (patterns: password / passwd / secret / token / api-key /
private-key / keystore material / literal credential assignments /
high-entropy literals). Files that mix configuration with an embedded
secret value were **excluded whole** — never redacted-and-committed.
The exclusions are listed at the bottom; they are part of the record.

## How changes are deployed

- `supervisor/`, `apache/` and `james/` files: through `config_gate.py`
  (rad-pipeline `tools/`) — verify → deploy → verify, hash-chained
  evidence, auto-rollback. Never hand-copied.
- `wrappers/`: manual copy to the distro path + restart of the owning
  supervisor program. Not gate-covered (they change rarely and are
  scripts, not service config).

## Captured files

### supervisor/ — owner: supervisord (all programs)

Captured **2026-12-19**, after the forum credentials moved out of the
config (see the resolution note under Exclusions). The forum program
now starts through `wrappers/forum-gunicorn-start.sh`, which loads
`FORUM_DB_PASS` / `FORUM_SECRET_KEY` from `/root/forum-secrets.env`
(mode 600, root:root, distro-only — never in this repo) for whichever
is not already set; the values themselves are unchanged.

Re-captured **2026-12-23**: the `[program:tempwatch-agent]` block was
added (deployed live through the config gate, evidence seq 15). The
program's script is carried in `thermal-watcher/` in this repo, not
under `wrappers/` — that folder is its one home.

| repo file | distro path | sha256 | deploy |
|---|---|---|---|
| supervisor/lampy.conf | /etc/supervisor/conf.d/lampy.conf | b7eca5bb58e48e0f6df6b507aeaaf841247f9c0fd75dcd0bf4964c6a96741076 | config_gate --target supervisor |

### apache/ — owner: supervisor program `apache2`

| repo file | distro path | sha256 | deploy |
|---|---|---|---|
| apache/lampy.conf | /etc/apache2/sites-available/lampy.conf (sites-enabled/lampy.conf is a symlink to it) | c69a7f905de82c993c46cbf488ca2781bc4cfbb86cb10848c8513ea201b56793 | config_gate --target apache |
| apache/ports.conf | /etc/apache2/ports.conf | 9d2d53be30cbb4c42af6b25458077db5b5ad1be4f5810fa2fee4a1d53ac604a2 | config_gate --target apache --name ports.conf |

### james/ — owner: supervisor program `james`

Distro dir: /opt/james/james-server-jpa-guice/conf/ · deploy:
config_gate --target james (activation restarts james; the gate's
live james deploy proof is deferred to the first real config change —
dry-runs only until then).

| repo file | sha256 |
|---|---|
| james/dnsservice.xml | 5d0fee1d5bca25c2f461861ecdbffd087a4836b6a6a2f20a5b598ac24fcb253b |
| james/domainlist.xml | ad35453ba90483949ac112f212ed98c01db5062d0067ef06be5226386051a928 |
| james/listeners.xml | 4d430e6a02c0f2c2a608111c98bd97d37ea7ecf166332eb02c10e39db8eb53f4 |
| james/lmtpserver.xml | a67c454f00b424403fd0677bb479110beef9d5d6d559078156ce82b9220864a5 |
| james/logback.xml | 68a256663621eef07f2d76681299dd2d899b2c870996dda1d82ade73adc03912 |
| james/mailetcontainer.xml | ee5497279c2f6989b805e9f5b28cc288ad4d8bfdff4ec4ddf00d0e34159ff4f4 |
| james/mailrepositorystore.xml | 6cbcea3c1cdf1a5227effe203b3dc15458e8b8c42d5588dd43eb17f67789927c |
| james/recipientrewritetable.xml | 6836ef415ed2080cbf3f9f24c671db5bf90383157cbb1da15eaf8cd174837443 |
| james/usersrepository.xml | 4515c28ec06a8f68ba50427738db44dfa793043b1a05aabed1465dfd3bddcd78 |

### wrappers/ — distro dir /usr/local/bin/ · deploy: manual copy + restart of owning program

| repo file | sha256 | owning service |
|---|---|---|
| wrappers/bible-app-api-start | 600e16a230764401b3eba815b0bbaaa94717a0b2d17bbb7de649ed368dde3da7 | bible-app-api |
| wrappers/bible-app-api-staging-start | 97562bbd5e1900fececf9580e950d3b0381198f6ef0df90f34eaccad32e1676d | bible-app-api-staging |
| wrappers/bible-prod-start | c3c3b68bb2c6508761c02b37910ce97084f1e6e6f63c753cfa9ccd7d3a851dca | bible (prod) |
| wrappers/bible-staging-start | e49047caaf4a530b79db352b6167650d7dd47408e2f007f93215871da054c9b4 | bible-staging |
| wrappers/codeserver-start.sh | 37a2aecac914813cfa373b08fe66e25c542c9384fe52e708e4c7df7c7683c35f | codeserver |
| wrappers/forum-start.sh | 951633d91d6dc5deecda46a5815700a705b6ac914dedeed517de6eadfa94d3fc | forum (first-boot provisioning script; reads its password from env / a 600 secrets file at run time; the script itself holds no literal secret. Not the live entrypoint — see forum-gunicorn-start.sh) |
| wrappers/forum-gunicorn-start.sh | 0f288b0131ac4e8ea7cbe277bd1256972a90a29634439bad19cc7d3638ee9008 | forum (the live supervisor entrypoint since 2026-12-19; sources /root/forum-secrets.env, then execs the gunicorn invocation the conf previously carried inline) |
| wrappers/lampy-boot.sh | 9213584ae05e08a0ee0e8577ffdb21d9bb21d28f56aacfc853887e2ccddd3b7d | stack boot (Windows LampyStackBoot task) |
| wrappers/lampy-ensure-stack.sh | 46e20ac298f4edc92e8fc768a887d792e6a10504ba828c69051eef7bf3ef5a3c | stack watchdog |
| wrappers/lampy-ollama-pull-fg.sh | b25fb55fb8225a800b0e1923b9f904e3975c06434222d745ae4a36c30181b272 | ollama-pull |
| wrappers/lampy-pg-sync.py | 7e6f7d1b50e4149e4c495a24e1a07ed5e9c883ea595031b325af9cc6b36ed98a | admin-app PG sync companion (on demand) |
| wrappers/lampy-pg.py | 8a4fb71d12973cdbb9b383b71574bfa1dcc13e49f2c5f4e69caa36dbab7d97c5 | admin-app PG helper (on demand) |
| wrappers/lampy-sshd-start.sh | c59cea301a3aa561debcf84a3359ef3bfdf7d4d2f642bf234cb4d9f3098a3726 | sshd-lampy |
| wrappers/lampy-stack-start.sh | abd42a4448271d7dea2cd309588fa643c5c818869cd29691dde42ed2fa11557f | stack start (boot path) |
| wrappers/lampy-tailscaled-start.sh | 3f8f05daa88afe16fb8fd99e9f5f996e56a2b7f1517ab4270bf66363cdca9aa9 | tailscaled |

## Exclusions — deliberately NOT in this repo

Embedded-secret files (excluded whole, per the rule above; the live
files stay on the distro, mode-restricted, and are deployed by hand
with their values never entering git):

| distro path | reason |
|---|---|
| /etc/supervisor/conf.d/lampy.conf | **RESOLVED 2026-12-19 — no longer excluded; the cleaned config is captured at `supervisor/lampy.conf`.** Originally excluded because the [program:forum] environment= line carried literal FORUM_DB_PASS and FORUM_SECRET_KEY values (pre-move live sha256: 6f9dfafad871995dab9a846f0731cfebef284faf71063ee6587bac781722741e). The two values were moved — unchanged, not rotated — into `/root/forum-secrets.env` (mode 600, root:root, distro-only), the forum program now starts via `wrappers/forum-gunicorn-start.sh` which sources that file, and the environment= line was removed. The cleaned config was credential-scanned clean before capture (no sensitive assignments remain anywhere in the file). |
| /opt/james/james-server-jpa-guice/conf/smtpserver.xml | active <secret> elements (TLS keystore secret) |
| /opt/james/james-server-jpa-guice/conf/imapserver.xml | active <secret> elements (TLS keystore secret) |
| /opt/james/james-server-jpa-guice/conf/pop3server.xml | active <secret> element (TLS keystore secret) |
| /opt/james/james-server-jpa-guice/conf/managesieveserver.xml | active <secret> element (TLS keystore secret) |

Excluded by name / kind (never candidates):

- conf/jmxremote.password, conf/jmxremote.access — JMX auth material.
- conf/keystore (+ .bak) — TLS keystore.
- conf/jwt_publickey (+ .bak) — key material; also outside the XML scope.
- conf/*.properties (extensions, healthcheck, james-database,
  james-database-mariadb, jmx, jvm, webadmin) — outside the XML-only
  capture scope; the database and webadmin properties carry credential
  settings in stock James and stay distro-only.
- All *.bak* / *.bak-* siblings of live files — backups, not live config.
- /home/mcpgw/secrets/tokens.json, all *.env files — credential stores,
  never config-as-code material.

Scan notes (hits that were references, not values — files captured):
forum-start.sh (reads POSTGRES_PASSWORD / FORUM_SECRET_KEY from the
environment or a mode-600 file; generates its Flask key at run time),
codeserver-start.sh (comments only), lampy-pg-sync.py /
lampy-pg.py (code references only; no literal credential assignments),
mailrepositorystore.xml ("CACHEKEYS" attribute). A high-entropy
literal sweep over the captured set found only class names and URLs.
