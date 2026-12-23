# Process watcher (built 2026-12-22)

Repo source copy. The live install runs from `~/workspace/watcher/`
on the Muse VM (systemd unit `watchd.service`); this folder is its
version-controlled home alongside `vm-ssh-client/`.

Kit's design: stop probing processes; the watcher pings us — at
regular intervals (heartbeat mode) or once when done (on-done mode).
Design doc: `~/workspace/goals/project-management/files/process-watcher-design-2026-12-22.md`.

## Pieces

- `watchd.py` — the checker. systemd unit `watchd.service`
  (installed via `restore.sh`; the VM wake-up routine restores it
  after a replacement, step 2b). Ticks every 30s; per watch, checks
  no more often than its `check_every` (default 30s local kinds,
  120s for supervisor / pipeline-job).
- `watches.yaml` — the registry. `state.json` — last status per watch.
- `events/` — pending event files. The Muse hook `watcher-events`
  (polls every 60s) wakes a worker that delivers each event to its
  `deliver_to` chat and moves the file to `delivered/`.
- `watchctl.py` — the control surface:
  - `watchctl.py add ID --kind KIND --set k=v [--mode on-done|heartbeat]
    [--interval 30m] [--stall-after 20m] [--deliver-to CHAT_ID|log-only]
    [--ttl 24h] [--log-file PATH]`
  - `watchctl.py list | remove ID | events | delivered`

## Kinds

`pid` (pid), `file` (path, expect=exists), `http` (url, expect=up),
`systemd` (unit), `supervisor` (name — Lampy supervisord via
lampy-ssh2.sh), `pipeline-job` (job_id — pipeline_client._job_state).

## Pilot (2026-12-22)

- Verified end to end: pid watch on a test sleep (finished event,
  auto-unregister), pipeline-job watch on job 57062 (read its real
  stored state: done, exit 0), supervisor heartbeat on Lampy's
  `gwen-pipeline` (RUNNING; first heartbeat delivered + archived).
- Live pilot watch: `lampy-gwen-pipeline`, heartbeat 30m, delivers
  to the PM side chat, ttl 24h (expires 2026-12-23 ~22:03 PT).
