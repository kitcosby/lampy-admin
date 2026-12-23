# ssh-keeper — resilient SSH path to the Lampy distro

Built 2026-11-27 (Kit's order, after a night of tunnel-proxy refusals).
Additive only: no existing wrapper, pipeline_client.py,
wolfram_dispatch.py, or cron body was modified or repointed.

## Pieces

- `lampy-keeper.sh` — loop maintaining ONE persistent SSH ControlMaster
  to root@100.123.143.78. Checks with `ssh -O check` every 15s; on loss,
  restarts the master with backoff (5s doubling, cap 120s). Log:
  `keeper.log` in this directory (rotated at >1MB on loop start).
- `lampy-keeper.service` — systemd unit, SYSTEM placement
  (/etc/systemd/system/lampy-keeper.service), enabled, Restart=always.
  Pins HOME=/home/hatch (the wrappers resolve paths from it).
- `proxy.env` (chmod 600, in this directory) — the credentialed
  HTTPS_PROXY for the tunnel proxy. Runtime shells get it injected;
  systemd processes don't, so the keeper falls back to this file when
  its inherited HTTPS_PROXY carries no credential. May rotate on VM
  replacement — refresh from a live agent shell:
  `printf 'HTTPS_PROXY=%s\n' "$HTTPS_PROXY" > ~/workspace/ssh-keeper/proxy.env && chmod 600 ~/workspace/ssh-keeper/proxy.env`
- `~/workspace/lampy-ssh2.sh` — resilient client (same calling
  convention as lampy-ssh.sh). Path A: keeper master. Path B:
  lampy-ssh-mux.sh. Path C: Windows hop, command piped over stdin to
  `wsl -d lampy -u root -- bash` (argument passing is mangled by the
  Windows cmd layer). Falls back only on ssh transport failure
  (exit 255); any other exit code is the remote command's own.
  Socket: `~/.ssh/cm-keeper/cm-lampy`.

## Status at build time (2026-11-27 ~05:35 PT)

- Keeper + unit: INSTALLED, active, enabled. Supervision verified:
  `systemctl kill` of the keeper → systemd restarted it (MainPID
  28068 → 31698) and the loop resumed.
- Fallback chain: VERIFIED live — with the direct route down, one
  lampy-ssh2 call progressed A (no master) → B (rc=255) → C with
  correct stderr diagnostics at each step.
- Route-dependent tests NOT YET RUN: the tunnel proxy refused every
  fresh connection and WSL entry via the Windows hop timed out
  (Wsl/Service/WSAETIMEDOUT) for the entire build window, so Path A
  end-to-end, the kill-the-master recovery test, the 5-way concurrency
  test, and the on-Lampy backup could not be executed. The keeper is
  left running and retrying; it will establish the master on its own
  when the route heals.
- Backup on Lampy: DELIVERED 2026-11-27 ~06:53 PT, after Kit recovered
  the wedged distro at the laptop (wsl --shutdown + LampyStackBoot).
  /root/muse-ssh-keeper-backup/ on the distro holds all 8 files;
  `sha256sum -c SHA256SUMS` verified 8/8 OK from the distro side.
  Includes proxy.env (flagged addition beyond the ordered file list —
  the restored keeper cannot authenticate to the proxy without it).
  The id_toe private key is deliberately NOT in the package;
  RESTORE.md documents that gap.
- Keeper DISABLED 2026-11-27 ~06:02 PT at Kit's direction (another
  lane): with the keeper stopped, a clean single SSH attempt still
  failed — the keeper was not the cause of the outage (the distro
  itself was wedged; WSL entry died with WSAETIMEDOUT).
- Keeper RE-ENABLED 2026-11-27 08:32 PT at Kit's direction (main
  chat; the installed unit had not survived a VM replacement, so it
  was reinstalled from this directory's copy; proxy.env refreshed
  from the live shell first). All outstanding build tests now PASS:
  Path A end-to-end (served by keeper master, rc=0), stdin pipe,
  5-way concurrency over the one master, and kill-the-master
  recovery — master killed 16:33:30Z, keeper noticed at its next
  check (16:33:40Z), new master established 16:33:43Z (~13s
  end-to-end); during the gap, lampy-ssh2 calls were served by the
  Path B fallback, so no call failed.

## Restore — 2026-12-08 (self-directed run)

- Unit file found missing again after a VM replacement (same failure
  mode as 2026-11-27). Reinstalled from this directory per the restore
  path above: proxy.env refreshed from the live shell, unit copied to
  /etc/systemd/system, daemon-reload, enable --now. Verified active +
  enabled (MainPID 12736); keeper log shows "master established"
  2026-12-08T17:04:25Z; Path A end-to-end PASS (lampy-ssh2 rc=0,
  served by keeper master).

## Restore — 2026-12-09 (self-directed run, 19:00 PT)

- Unit file found missing again after a VM replacement (same failure
  mode as 2026-11-27 and 2026-12-08; keeper.log's last entry was the
  2026-12-08 restore, plain lampy-ssh.sh route still worked).
  Reinstalled from this directory: proxy.env refreshed from the live
  shell, unit copied to /etc/systemd/system, daemon-reload,
  enable --now. Verified enabled + active (MainPID 19232); keeper log
  shows "master established" 2026-12-10T03:02:28Z; Path A end-to-end
  PASS (lampy-ssh2 rc=0, served by keeper master).

## Restore — 2026-12-09 (self-directed run, 20:00 PT)

- Unit file found missing AGAIN one hour after the 19:00 restore — a
  further VM replacement wiped it (and /root/.ssh/config). Reinstalled
  identically: proxy.env refreshed, unit copied, daemon-reload,
  enable --now; /root/.ssh/config symlink restored. Verified enabled +
  active (MainPID 7381); keeper log "master established"
  2026-12-10T04:01:20Z; Path A end-to-end PASS (lampy-ssh2 rc=0,
  served by keeper master); git ls-remote returns the recorded
  main 802fdf7 / site-dist 25bc02a.

## Restore — 2026-12-09 (self-directed run, 22:00 PT)

- Unit file found missing AGAIN after another VM replacement (third
  restore today; /root/.ssh/config also missing again). Reinstalled
  identically: proxy.env refreshed, unit copied, daemon-reload,
  enable --now; /root/.ssh/config symlink restored. Verified enabled +
  active (MainPID 7205); keeper log "master established"
  2026-12-10T06:00:56Z; Path A end-to-end PASS (lampy-ssh2 rc=0,
  served by keeper master); git ls-remote returns main 802fdf7 /
  site-dist 25bc02a.

## Later step (not done here)

Repointing consumers (pipeline client, wolfram dispatch, cron bodies)
to lampy-ssh2.sh once Path A has proven itself live.

## Restore — 2026-12-10 (self-directed run, 09:00 PT)

- Unit file found missing AGAIN after another VM replacement (the
  07:00 restore's incarnation was replaced again; /root/.ssh/config
  also missing, /root/.ssh repopulated 16:58 UTC). Reinstalled
  identically: proxy.env refreshed, unit copied, daemon-reload,
  enable --now; /root/.ssh/config symlink restored. Verified enabled +
  active (MainPID 3943); keeper log "master established"
  2026-12-10T17:02:14Z; Path A end-to-end PASS (lampy-ssh2 rc=0,
  served by keeper master, hostname ToE); git ls-remote HEAD
  802fdf7 (recorded main). Same run also verified from source:
  Bible bible_v2.db 71 books / 33,968 verses, gnts_lemma_strongs
  5,333 assigned rows (routes sum 5,333; Route E = 316),
  strongs_gloss_fallback 5,408 rows — all matching the pass-6
  figures in MEMORY.

## Restore — 2026-12-10 (self-directed run, 07:00 PT)

- Unit file found missing AGAIN after another VM replacement (also
  wiped /root/.ssh/config; /root/.ssh repopulated 14:58 UTC).
  Reinstalled identically: proxy.env refreshed, unit copied,
  daemon-reload, enable --now; /root/.ssh/config symlink restored.
  Verified enabled + active (MainPID 3661); keeper log "master
  established" 2026-12-10T15:01:03Z; Path A end-to-end PASS
  (lampy-ssh2 rc=0, served by keeper master, hostname ToE);
  git ls-remote returns main 802fdf7 / DOC-004 branch 049b219.

## Restore — 2026-12-10 (self-directed run, 11:00 PT)

- Unit file found missing AGAIN after another VM replacement (also
  wiped /root/.ssh/config; /root/.ssh repopulated 18:58 UTC).
  Reinstalled identically: proxy.env refreshed, unit copied,
  daemon-reload, enable --now; /root/.ssh/config symlink restored.
  Verified enabled + active (MainPID 3783); keeper log "master
  established" 2026-12-10T19:01:05Z; Path A end-to-end PASS
  (lampy-ssh2 rc=0, served by keeper master, hostname ToE);
  git ls-remote returns main 802fdf7 / DOC-004 branch 049b219.

## Restore — 2026-12-10 14:00 PT (self-directed run)

- Unit file missing again after a VM replacement (fresh /root/.ssh population 2026-12-10 21:58 UTC; /root/.ssh/config symlink also gone, git SSH failing "Host key verification failed"). Restored both: proxy.env refreshed from the live shell, unit copied to /etc/systemd/system, daemon-reload, enable --now; /root/.ssh/config -> /home/hatch/.ssh/config symlink recreated. Verified: systemctl enabled + active, keeper.log "master established" 2026-12-10T22:01:10Z, lampy-ssh2.sh served by Path A rc=0 (hostname ToE), still active after the 15s health check; git ls-remote returns HEAD/main 802fdf7, site-dist 6f393c0, DOC-004 branch 049b219.

## Restore — 2026-12-10 16:00 PT (self-directed run)

- Unit file missing again after another VM replacement (also wiped /root/.ssh/config; prior restore was 14:00 PT today — second replacement in ~2h). Reinstalled identically: proxy.env refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config symlink restored. Verified enabled + active (MainPID 8150); keeper log "master established" 2026-12-11T00:01:04Z; Path A end-to-end PASS (lampy-ssh2 rc=0, served by keeper master, hostname ToE); git ls-remote returns HEAD/main 802fdf7, site-dist 6f393c0.

## Restore — 2026-12-10 (self-directed run, 18:00 PT)

- Unit file missing AGAIN after another VM replacement (/root/.ssh
  repopulated 2026-12-11 01:09–01:18 UTC; /root/.ssh/config also
  missing). Reinstalled identically: proxy.env refreshed from the live
  shell, unit copied to /etc/systemd/system, daemon-reload,
  enable --now; /root/.ssh/config symlink restored. Verified enabled +
  active (MainPID 8402); keeper log "master established"
  2026-12-11T02:01:16Z; Path A end-to-end PASS (lampy-ssh2 rc=0,
  served by keeper master, hostname ToE), still active after the 15s
  health check; git ls-remote returns main 802fdf7.

## Restore — 2026-12-10 (self-directed run, 22:00 PT)

- Unit file missing AGAIN after another VM replacement (/root/.ssh
  repopulated 2026-12-11 05:57–05:58 UTC; /root/.ssh/config also
  missing, git SSH failing "Host key verification failed").
  Reinstalled identically: proxy.env refreshed from the live shell,
  unit copied to /etc/systemd/system, daemon-reload, enable --now;
  /root/.ssh/config symlink restored. Verified enabled + active
  (MainPID 7965); keeper log "master established"
  2026-12-11T06:00:50Z; Path A end-to-end PASS (lampy-ssh2 rc=0,
  served by keeper master, hostname ToE), still active after the
  health-check interval; git ls-remote returns main 802fdf7,
  site-dist 6f393c0.

## Restore — 2026-12-10 (self-directed run, 20:00 PT)

- Unit file missing AGAIN after another VM replacement (/root/.ssh
  repopulated 2026-12-11 03:58 UTC; /root/.ssh/config also missing).
  Reinstalled identically: proxy.env refreshed from the live shell,
  unit copied to /etc/systemd/system, daemon-reload, enable --now;
  /root/.ssh/config symlink restored. Verified enabled + active
  (MainPID 7041); keeper log "master established"
  2026-12-11T04:01:19Z; Path A end-to-end PASS (lampy-ssh2 rc=0,
  served by keeper master, hostname ToE), still active after the
  health-check interval; git ls-remote returns main 802fdf7,
  site-dist 6f393c0, DOC-003 branch dd2093f, DOC-004 branch 049b219.

## Restore — 2026-12-11 (self-directed run, 02:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-11T09:15Z; /root/.ssh repopulated 09:58 UTC; /root/.ssh/config
  also missing). Reinstalled identically: proxy.env refreshed from the
  live shell, unit copied to /etc/systemd/system, daemon-reload,
  enable --now; /root/.ssh/config symlink restored. Verified enabled +
  active (MainPID 7464); keeper log "master established"
  2026-12-11T10:01:32Z; Path A end-to-end PASS (lampy-ssh2 rc=0,
  served by keeper master, hostname ToE), still active after the
  health-check interval; git ls-remote returns main 802fdf7,
  site-dist 6f393c0.

## Restore — 2026-12-11 (self-directed run, 04:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-11T11:18Z, after the 02:00 restore). This time
  /root/.ssh/config survived (symlink present, git SSH healthy).
  Reinstalled identically: proxy.env refreshed from the live shell,
  unit copied to /etc/systemd/system, daemon-reload, enable --now.
  Verified enabled + active (MainPID 7391); keeper log "master
  established" 2026-12-11T12:01:09Z; Path A end-to-end PASS
  (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still
  active after the health-check interval; git ls-remote returns
  main 802fdf7, site-dist 767dab8 (site-dist advanced by another
  lane since the 02:00 run's 6f393c0). James still FATAL under
  supervisor — restart remains Kit-gated, no action taken.

## Restore — 2026-12-11 (self-directed run, 00:00 PT)

- Unit file missing AGAIN after another VM replacement (/root/.ssh
  repopulated 2026-12-11 07:58 UTC; /root/.ssh/config also missing).
  Reinstalled identically: proxy.env refreshed from the live shell,
  unit copied to /etc/systemd/system, daemon-reload, enable --now;
  /root/.ssh/config symlink restored. Verified enabled + active
  (MainPID 7162); keeper log "master established"
  2026-12-11T08:01:04Z; Path A end-to-end PASS (lampy-ssh2 rc=0,
  served by keeper master, hostname ToE), still active after the
  health-check interval; git ls-remote returns main 802fdf7,
  site-dist 6f393c0.

## Restore — 2026-12-11 (self-directed run, 06:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-11T13:17Z, after the 04:00 restore; /root/.ssh/config also
  missing). Reinstalled identically: proxy.env refreshed from the
  live shell, unit copied to /etc/systemd/system, daemon-reload,
  enable --now; /root/.ssh/config symlink restored. Verified enabled +
  active (MainPID 8735); keeper log "master established"
  2026-12-11T14:01:13Z; Path A end-to-end PASS (lampy-ssh2 rc=0,
  served by keeper master, hostname ToE), still active after the
  health-check interval; git ls-remote returns main 802fdf7,
  site-dist 767dab8. Same run verified James RUNNING pid 36222
  (uptime 0:38:33, ports 2525/2465/2587/1143/1993 listening) —
  the Kit-approved restart held; tracked-item stale FATAL state corrected.

## Restore — 2026-12-11 (self-directed run, 08:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-11T15:26Z, after the 06:00 restore; /root/.ssh/config also
  missing). Reinstalled identically: proxy.env refreshed from the
  live shell, unit copied to /etc/systemd/system, daemon-reload,
  enable --now; /root/.ssh/config symlink restored. Verified enabled +
  active (MainPID 6427); keeper log "master established"
  2026-12-11T16:01:03Z; Path A end-to-end PASS (lampy-ssh2 rc=0,
  served by keeper master, hostname ToE), still active after the
  health-check interval; git ls-remote returns main 802fdf7,
  site-dist 767dab8. Same run verified James RUNNING pid 36222
  (uptime 2:38:16, ports 2525/2465/2587/1143/1993 listening) —
  the Kit-approved ~05:23 restart continues to hold.

## Restore — 2026-12-11 (self-directed run, 10:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-11T17:27Z, after the 08:00 restore; /root/.ssh/config also
  missing). Reinstalled identically: proxy.env refreshed from the
  live shell, unit copied to /etc/systemd/system, daemon-reload,
  enable --now; /root/.ssh/config symlink restored. Verified enabled +
  active (MainPID 6504); keeper log "master established"
  2026-12-11T18:00:59Z; Path A end-to-end PASS (lampy-ssh2 rc=0,
  served by keeper master, hostname ToE), still active after the
  health-check interval; git ls-remote returns main 802fdf7,
  site-dist 767dab8. Same run verified James RUNNING pid 36222
  (uptime 4:38:02, ports 2525/2465/2587/1143/1993 listening) —
  the Kit-approved ~05:23 restart continues to hold.

## Restore — 2026-12-11 (self-directed run, 14:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-11T21:42Z, after the 12:00 restore; /root/.ssh/config also
  missing). Reinstalled identically: proxy.env refreshed from the
  live shell, unit copied to /etc/systemd/system, daemon-reload,
  enable --now; /root/.ssh/config symlink restored. Verified enabled +
  active (MainPID 4003); keeper log "master established"
  2026-12-11T22:01:08Z; Path A end-to-end PASS (lampy-ssh2 rc=0,
  served by keeper master, hostname ToE), still active after the
  health-check interval; git ls-remote returns main 802fdf7,
  site-dist 767dab8. Same run verified James RUNNING pid 36222
  (uptime 8:38:11, ports 2525/2465/2587/1143/1993 listening) —
  the Kit-approved ~05:23 restart continues to hold.

## Restore — 2026-12-11 (self-directed run, 12:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-11T19:47Z, after the 10:00 restore; /root/.ssh/config also
  missing). Reinstalled identically: proxy.env refreshed from the
  live shell, unit copied to /etc/systemd/system, daemon-reload,
  enable --now; /root/.ssh/config symlink restored. Verified enabled +
  active (MainPID 3660); keeper log "master established"
  2026-12-11T20:00:46Z; Path A end-to-end PASS (lampy-ssh2 rc=0,
  served by keeper master, hostname ToE), still active after the
  health-check interval; git ls-remote returns main 802fdf7,
  site-dist 767dab8. Same run verified James RUNNING pid 36222
  (uptime 6:37:33, ports 2525/2465/2587/1143/1993 listening) —
  the Kit-approved ~05:23 restart continues to hold.

## Restore — 2026-12-11 (self-directed run, 17:00 PT)

- Unit file found missing AGAIN after another VM replacement (booted
  2026-12-12T00:28Z, after the 10:00 restore); /root/.ssh/config also
  missing. Reinstalled identically: proxy.env refreshed, unit copied,
  daemon-reload, enable --now; /root/.ssh/config symlink restored.
  Verified enabled + active (MainPID 5105); keeper log "master
  established" 2026-12-12T01:01:10Z; Path A end-to-end PASS
  (lampy-ssh2 rc=0, served by keeper master, hostname ToE); git
  ls-remote returns main 802fdf7 / site-dist 767dab8. James verified
  RUNNING pid 36222 (uptime 11:38) via Path A.

## Restore — 2026-12-11 (self-directed run, 20:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-12T03:19Z, after the 17:00 restore); /root/.ssh/config also
  missing. Reinstalled identically: proxy.env refreshed from the
  live shell, unit copied to /etc/systemd/system, daemon-reload,
  enable --now; /root/.ssh/config symlink restored. Verified enabled +
  active (MainPID 5686); keeper log "master established"
  2026-12-12T04:01:03Z; Path A end-to-end PASS (lampy-ssh2 rc=0,
  served by keeper master, hostname ToE), still active after the
  health-check interval; git ls-remote returns main 802fdf7,
  site-dist 767dab8. Same run verified James RUNNING pid 36222
  (uptime 14:38:23, ports 2525/2465/2587/1143/1993 listening) —
  the Kit-approved ~05:23 restart continues to hold.

## Restore — 2026-12-11 (self-directed run, 22:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-12T05:58Z, after the 20:00 restore); /root/.ssh/config also
  missing. Reinstalled identically: proxy.env refreshed from the
  live shell, unit copied to /etc/systemd/system, daemon-reload,
  enable --now; /root/.ssh/config symlink restored. Verified enabled +
  active (MainPID 1857); keeper log "master established"
  2026-12-12T06:01:03Z; Path A end-to-end PASS (lampy-ssh2 rc=0,
  served by keeper master, hostname ToE), still active after the
  health-check interval; git ls-remote returns main 802fdf7,
  site-dist 767dab8. Same run verified James RUNNING pid 36222
  (uptime 16:37:53) — the Kit-approved ~05:23 restart continues to hold.

## Restore — 2026-12-12 (self-directed run, 00:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-12T07:37Z, after the 22:00 restore); /root/.ssh/config also
  missing. Reinstalled identically: proxy.env refreshed from the
  live shell, unit copied to /etc/systemd/system, daemon-reload,
  enable --now; /root/.ssh/config symlink restored. Verified enabled +
  active (MainPID 4334); keeper log "master established"
  2026-12-12T08:00:48Z; Path A end-to-end PASS (lampy-ssh2 rc=0,
  served by keeper master, hostname ToE), still active after the
  health-check interval; git ls-remote returns main 802fdf7,
  site-dist 767dab8. Same run verified James RUNNING pid 36222
  (uptime 18:38:01) — the Kit-approved ~05:23 restart continues to hold.

## Restore — 2026-12-12 (self-directed run, 04:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-12T11:39Z, after the 02:00 restore). This time
  /root/.ssh/config survived (symlink present). Reinstalled
  identically: proxy.env refreshed from the live shell, unit copied
  to /etc/systemd/system, daemon-reload, enable --now. Verified
  enabled + active (MainPID 4512); keeper log "master established"
  2026-12-12T12:00:59Z; Path A end-to-end PASS (lampy-ssh2 rc=0,
  served by keeper master, hostname ToE), still active after the
  health-check interval; git ls-remote returns main 802fdf7,
  site-dist 2947103 (advanced by another lane since the 03:00 run's
  767dab8). Same run verified James RUNNING pid 36222 (uptime
  22:37:48) — the Kit-approved ~05:23 2026-12-11 restart continues
  to hold; flaky-auth defect remains uncured (already recorded).

## Restore — 2026-12-12 (self-directed run, 06:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-12T13:45Z, after the 04:00 restore); /root/.ssh/config also
  missing. Reinstalled identically: proxy.env refreshed from the
  live shell, unit copied to /etc/systemd/system, daemon-reload,
  enable --now; /root/.ssh/config symlink restored. Verified enabled +
  active (MainPID 4416); keeper log "master established"
  2026-12-12T14:01:05Z; Path A end-to-end PASS (lampy-ssh2 rc=0,
  served by keeper master, hostname ToE), still active after the
  health-check interval; git ls-remote returns main 802fdf7,
  site-dist 2947103. Same run verified James RUNNING pid 36222
  (uptime 1 day, 0:38:06) — the Kit-approved ~05:23 2026-12-11
  restart continues to hold; flaky-auth defect remains uncured.

## Restore — 2026-12-12 (self-directed run, 02:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-12T09:25Z, after the 00:00 restore — third replacement
  tonight); /root/.ssh/config also missing. Reinstalled identically:
  proxy.env refreshed from the live shell, unit copied to
  /etc/systemd/system, daemon-reload, enable --now; /root/.ssh/config
  symlink restored. Verified enabled + active (MainPID 5283); keeper
  log "master established" 2026-12-12T10:01:15Z; Path A end-to-end
  PASS (lampy-ssh2 rc=0, served by keeper master, hostname ToE),
  still active after the health-check interval; git ls-remote
  returns main 802fdf7, site-dist 767dab8. Same run verified James
  RUNNING pid 36222 (uptime 20:38:02, mail ports listening) — the
  Kit-approved ~05:23 2026-12-11 restart continues to hold.

## Restore — 2026-12-12 (self-directed run, 09:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-12T16:09Z, after the 06:00 restore); /root/.ssh/config also
  missing. Reinstalled identically: proxy.env refreshed from the
  live shell, unit copied to /etc/systemd/system, daemon-reload,
  enable --now; /root/.ssh/config symlink restored. Verified enabled +
  active (MainPID 6627); keeper log "master established"
  2026-12-12T17:01:02Z; Path A end-to-end PASS (lampy-ssh2 rc=0,
  served by keeper master, hostname ToE), still active after the
  health-check interval; git ls-remote returns main 802fdf7,
  site-dist 2947103. Same run verified James RUNNING pid 36222
  (uptime 1 day, 3:38:04) — the Kit-approved ~05:23 2026-12-11
  restart continues to hold; flaky-auth defect remains uncured.

## Restore — 2026-12-12 (self-directed run, 10:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-12T17:53Z, after the 09:00 restore); /root/.ssh/config also
  missing. Reinstalled identically: proxy.env refreshed from the
  live shell, unit copied to /etc/systemd/system, daemon-reload,
  enable --now; /root/.ssh/config symlink restored. Verified enabled +
  active (MainPID 3194); keeper log "master established"
  2026-12-12T18:01:01Z; Path A end-to-end PASS (lampy-ssh2 rc=0,
  served by keeper master, hostname ToE), still active after the
  health-check interval; git ls-remote returns main 802fdf7,
  site-dist 2947103. Same run verified James RUNNING pid 36222
  (uptime 1 day, 4:37:49) — the Kit-approved ~05:23 2026-12-11
  restart continues to hold; flaky-auth defect remains uncured.

## Restore — 2026-12-12 (self-directed run, 11:00 PT)

- VM replaced AGAIN mid-run (booted 2026-12-12T19:44:30Z, after the 17:53Z incarnation restored at 18:00Z): lampy-keeper.service not-found/inactive, /root/.ssh/config missing. Restored identically: proxy.env refreshed, unit copied, daemon-reload, enable --now, symlink restored. Verified enabled + active (MainPID 1794); keeper.log "master established" 2026-12-12T19:46:41Z; lampy-ssh2 Path A rc=0 (hostname ToE); James RUNNING pid 36222, uptime 1 day, 6:23:27; git ls-remote main 802fdf7 / site-dist 2947103.

## Restore — 2026-12-12 (self-directed run, 14:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-12T21:35Z, after the 11:00 restore's 19:44Z incarnation);
  /root/.ssh/config also missing. Reinstalled identically: proxy.env
  refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config
  symlink restored. Verified enabled + active (MainPID 4665); keeper log
  "master established" 2026-12-12T22:00:54Z; Path A end-to-end PASS
  (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active
  after the health-check interval; git ls-remote returns main 802fdf7,
  site-dist 2947103. Same run verified James RUNNING pid 36222 (uptime
  1 day, 8:37:42) — the Kit-approved ~05:23 2026-12-11 restart continues
  to hold; flaky-auth defect remains uncured.

## Restore — 2026-12-12 (self-directed run, 16:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-12T23:47Z, after the 14:00 restore's 21:35Z incarnation);
  /root/.ssh/config also missing. Reinstalled identically: proxy.env
  refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config
  symlink restored. Verified enabled + active (MainPID 3641); keeper log
  "master established" 2026-12-13T00:00:44Z; Path A end-to-end PASS
  (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active
  after the health-check interval; git ls-remote returns main 802fdf7,
  site-dist 2947103. Same run verified James RUNNING pid 36222 (uptime
  1 day, 10:37:49) — the Kit-approved ~05:23 2026-12-11 restart continues
  to hold; flaky-auth defect remains uncured.

## Restore — 2026-12-12 (self-directed run, 21:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-13T03:42:44Z, after the 18:00 restore's 01:29Z incarnation);
  /root/.ssh/config also missing. Reinstalled identically: proxy.env
  refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config
  symlink restored. Verified enabled + active (MainPID 9475); keeper log
  "master established" 2026-12-13T05:00:32Z; Path A end-to-end PASS
  (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active
  after the health-check interval; git ls-remote returns main 802fdf7,
  site-dist 2947103. Same run verified James RUNNING pid 36222 (uptime
  1 day, 15:37:33) — the Kit-approved ~05:23 2026-12-11 restart continues
  to hold; flaky-auth defect remains uncured.

## Restore — 2026-12-12 (self-directed run, 18:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-13T01:29:57Z, after the 16:00 restore's 23:47Z incarnation);
  /root/.ssh/config also missing. Reinstalled identically: proxy.env
  refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config
  symlink restored. Verified enabled + active (MainPID 5162); keeper log
  "master established" 2026-12-13T02:00:59Z; Path A end-to-end PASS
  (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active
  after the health-check interval; git ls-remote returns main 802fdf7,
  site-dist 2947103. Same run verified James RUNNING pid 36222 (uptime
  1 day, 12:38:05) — the Kit-approved ~05:23 2026-12-11 restart continues
  to hold; flaky-auth defect remains uncured.

## Restore — 2026-12-13 (self-directed run, 00:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-13T07:42:19Z, after the 22:00 sweep's 05:14Z incarnation);
  /root/.ssh/config also missing. Reinstalled identically: proxy.env
  refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config
  symlink restored. Verified enabled + active (MainPID 4184); keeper log
  "master established" 2026-12-13T08:00:59Z; Path A end-to-end PASS
  (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active
  after the health-check interval; git ls-remote returns main 802fdf7,
  site-dist 2947103. Same run verified James RUNNING pid 36222 (uptime
  1 day, 18:37:49) — the Kit-approved ~05:23 2026-12-11 restart continues
  to hold; flaky-auth defect remains uncured.

## Restore — 2026-12-13 (self-directed run, 02:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-13T09:29:06Z, after the 00:00 restore's 07:42Z incarnation);
  /root/.ssh/config also missing. Reinstalled identically: proxy.env
  refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config
  symlink restored. Verified enabled + active (MainPID 5026); keeper log
  "master established" 2026-12-13T10:00:52Z; Path A end-to-end PASS
  (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active
  after the health-check interval; git ls-remote returns main 802fdf7,
  site-dist 2947103. Same run verified James RUNNING pid 36222 (uptime
  1 day, 20:37:42) — the Kit-approved ~05:23 2026-12-11 restart continues
  to hold; flaky-auth defect remains uncured.

## Restore — 2026-12-12 (nightly sweep, 22:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-13T05:14:13Z, after the 21:00 restore's 03:42Z incarnation);
  /root/.ssh/config also missing. Reinstalled identically: proxy.env
  refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config
  symlink restored. Verified enabled + active (MainPID 5811); keeper log
  "master established" 2026-12-13T05:58:37Z. Path A end-to-end PASS
  (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still
  active after the health-check interval; James RUNNING pid 36222
  (uptime 1 day, 16:35:25) verified via Path A in the same run.

## Restore — 2026-12-13 (self-directed run, 04:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-13T11:20:10Z, after the 02:00 restore's 09:29Z incarnation);
  /root/.ssh/config symlink survived this time. Reinstalled identically:
  proxy.env refreshed, unit copied, daemon-reload, enable --now.
  Verified enabled + active (MainPID 5873); keeper log "master established"
  2026-12-13T12:01:21Z; Path A end-to-end PASS (lampy-ssh2 rc=0, served by
  keeper master, hostname ToE), still active after the health-check
  interval; git ls-remote returns main 802fdf7, site-dist 608b9bd
  (advanced by another lane since the 03:00 run's 2947103). Same run
  verified James RUNNING pid 36222 (uptime 1 day, 22:38:07) — the
  Kit-approved ~05:23 2026-12-11 restart continues to hold; flaky-auth
  defect remains uncured.

## Restore — 2026-12-13 (self-directed run, 06:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-13T13:49:39Z, after the 04:00 restore's 11:20Z incarnation);
  /root/.ssh/config also missing. Reinstalled identically: proxy.env
  refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config
  symlink restored. Verified enabled + active (MainPID 3649); keeper log
  "master established" 2026-12-13T14:01:14Z; Path A end-to-end PASS
  (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active
  after the health-check interval; git ls-remote returns main 802fdf7,
  site-dist 608b9bd. Same run verified James RUNNING pid 36222 (uptime
  2 days, 0:37:58) — the Kit-approved ~05:23 2026-12-11 restart continues
  to hold; flaky-auth defect remains uncured.

## Restore — 2026-12-13 (self-directed run, 09:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-13T16:24:58Z, after the 06:00 restore's 13:49Z incarnation);
  /root/.ssh/config also missing. Reinstalled identically: proxy.env
  refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config
  symlink restored. Verified enabled + active (MainPID 5842); keeper log
  "master established" 2026-12-13T17:01:24Z; Path A end-to-end PASS
  (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active
  after the health-check interval; git ls-remote returns main 802fdf7,
  site-dist 608b9bd. Same run verified James RUNNING pid 36222 (uptime
  2 days, 3:38:16) — the Kit-approved ~05:23 2026-12-11 restart continues
  to hold; flaky-auth defect remains uncured.

## Restore — 2026-12-13 (self-directed run, 11:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-13T18:01:25Z, after the 09:00 restore's 16:24Z incarnation);
  /root/.ssh/config also missing. Reinstalled identically: proxy.env
  refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config
  symlink restored. Verified enabled + active (MainPID 7324); keeper log
  "master established" 2026-12-13T19:00:54Z; Path A end-to-end PASS
  (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active
  after the health-check interval; git ls-remote returns main 802fdf7,
  site-dist 608b9bd. Same run verified James RUNNING pid 36222 (uptime
  2 days, 5:37:42) — the Kit-approved ~05:23 2026-12-11 restart continues
  to hold; flaky-auth defect remains uncured.

## Restore — 2026-12-13 (self-directed run, 13:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-13T20:05:54Z, after the 11:00 restore's 18:01Z incarnation);
  /root/.ssh/config also missing. Reinstalled identically: proxy.env
  refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config
  symlink restored. Verified enabled + active (MainPID 6964); keeper log
  "master established" 2026-12-13T21:00:55Z; Path A end-to-end PASS
  (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active
  after the health-check interval; git ls-remote returns main 802fdf7,
  site-dist 608b9bd. Same run verified James RUNNING pid 36222 (uptime
  2 days, 7:37:57) — the Kit-approved ~05:23 2026-12-11 restart continues
  to hold; flaky-auth defect remains uncured.

## Restore — 2026-12-13 (self-directed run, 15:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-13T22:07:51Z, after the 13:00 restore's 20:05Z incarnation);
  /root/.ssh/config also missing. Reinstalled identically: proxy.env
  refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config
  symlink restored. Verified enabled + active (MainPID 6645); keeper log
  "master established" 2026-12-13T23:00:59Z; Path A end-to-end PASS
  (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active
  after the health-check interval; git ls-remote returns main 802fdf7,
  site-dist 608b9bd. Same run verified James RUNNING pid 36222 (uptime
  2 days, 9:37:48) — the Kit-approved ~05:23 2026-12-11 restart continues
  to hold; flaky-auth defect remains uncured.

## Restore — 2026-12-13 (self-directed run, 17:00 PT)

- VM replaced AGAIN (booted 2026-12-14T00:29:38Z, after the 15:00 run's 22:07Z incarnation): lampy-keeper.service not-found/inactive, /root/.ssh/config missing. Restored identically per this README (proxy.env refreshed, unit copied, daemon-reload, enable --now, symlink restored). Verified from source: enabled + active (MainPID 4895), keeper.log "master established" 2026-12-14T01:01:04Z, lampy-ssh2 served by Path A rc=0 (hostname ToE) and still active after the health-check interval, git ls-remote main 802fdf7 / site-dist 608b9bd, unchanged. James RUNNING pid 36222, uptime 2 days, 11:37:49 — Kit-approved 2026-12-11 restart continues to hold.

## Restore — 2026-12-13 (self-directed run, 19:00 PT)

- Unit file found missing AGAIN after another VM replacement (booted 2026-12-14T02:14:03Z; /root/.ssh/config also missing). Reinstalled identically: proxy.env refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config symlink restored. Verified enabled + active (MainPID 6488); keeper log "master established" 2026-12-14T03:01:01Z; Path A end-to-end PASS (lampy-ssh2 rc=0, served by keeper master, hostname ToE); James RUNNING pid 36222, uptime 2 days, 13:37:45; git ls-remote main 802fdf7 / site-dist 608b9bd, unchanged.

## Restore — 2026-12-13 (self-directed run, 20:00 PT)

- Unit file found missing AGAIN after another VM replacement (booted 2026-12-14T03:59:37Z; /root/.ssh/config also missing). Reinstalled identically: proxy.env refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config symlink restored. Verified enabled + active (MainPID 1887); keeper log "master established" 2026-12-14T04:01:34Z; Path A end-to-end PASS (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active after the health-check interval; git ls-remote main 802fdf7 / site-dist 608b9bd, unchanged. James RUNNING pid 36222, uptime 2 days, 14:38:23 — Kit-approved 2026-12-11 restart continues to hold.

## Restore — 2026-12-14 (self-directed run, 07:00 PT)

- VM replaced AGAIN (booted 2026-12-14T14:11:32Z, after the 05:00 run's 12:36Z incarnation): lampy-keeper.service not-found/inactive, /root/.ssh/config missing. Restored identically: proxy.env refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config symlink restored. Verified enabled + active (MainPID 7108); keeper log "master established" 2026-12-14T15:00:58Z; Path A end-to-end PASS (lampy-ssh2 rc=0, hostname ToE); James RUNNING pid 36222, uptime 3 days, 1:37:46; full supervisor list RUNNING except expected EXITED embed-word-variants-recovery; git ls-remote r-theory-rewrite main a44abb1 / site-dist e67ce72, unchanged.

## Restore — 2026-12-14 (self-directed run, 09:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-14T16:23:45Z, after the 07:00 restore's 14:11Z incarnation);
  /root/.ssh/config also missing. Reinstalled identically: proxy.env
  refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config
  symlink restored. Verified enabled + active (MainPID 5557); keeper log
  "master established" 2026-12-14T17:01:02Z; Path A end-to-end PASS
  (lampy-ssh2 rc=0, served by keeper master, hostname ToE); James
  RUNNING pid 36222 (uptime 3 days, 3:38:06), bible RUNNING; git
  ls-remote r-theory-rewrite main a44abb1 / site-dist e67ce72, unchanged.

## Restore — 2026-12-14 (self-directed run, 11:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-14T18:19:26Z, after the 09:00 restore's 16:23Z incarnation);
  /root/.ssh/config also missing. Reinstalled identically: proxy.env
  refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config
  symlink restored. Verified enabled + active (MainPID 8061); keeper log
  "master established" 2026-12-14T19:01:01Z; Path A end-to-end PASS
  (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active
  after the health-check interval; James RUNNING pid 36222 (uptime
  3 days, 5:37:50), bible RUNNING; git ls-remote r-theory-rewrite main
  a44abb1 / site-dist e67ce72, unchanged.

## Restore — 2026-12-14 (self-directed run, 15:00 PT)

- Unit file missing AGAIN after another VM replacement (VM booted
  2026-12-14T22:19:33Z, after the 11:00 restore's 18:19Z incarnation);
  /root/.ssh/config also missing. Reinstalled identically: proxy.env
  refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config
  symlink restored. Verified enabled + active (MainPID 6994); keeper log
  "master established" 2026-12-14T23:01:13Z; Path A end-to-end PASS
  (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active
  after the health-check interval; James RUNNING pid 36222 (uptime
  3 days, 9:38:06), bible RUNNING; git ls-remote r-theory-rewrite main
  a44abb1 / site-dist e67ce72, unchanged.

## Restore — 2026-12-14 (self-directed run, 17:00 PT)

- VM replaced AGAIN (booted 2026-12-15T00:22Z, after the 15:00 restore's 22:19Z incarnation): lampy-keeper.service not-found/inactive, /root/.ssh/config missing. Restored identically: proxy.env refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config symlink restored. Verified enabled + active (MainPID 5718); keeper log "master established" 2026-12-15T01:02:14Z; Path A end-to-end PASS (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active after the health-check interval; James RUNNING pid 36222 (uptime 3 days, 11:39), bible RUNNING. Same run verified the James TLS cert live via IMAPS 1993: CN lampy.taila7a335.ts.net, Let's Encrypt YE2, notAfter Feb 10 13:45:09 2027 GMT — matching the tracked Feb 10, 2027 renewal date. Grok mailbox could not be verified from the filesystem (James JPA store, no per-user maildir files found); that item stays unverified, not absent.

## Restore — 2026-12-14 (self-directed run, 22:00 PT)

- VM replaced AGAIN (booted 2026-12-15T05:34:35Z, after the 17:00 restore's 00:22Z incarnation): lampy-keeper.service not-found/inactive, /root/.ssh/config missing. Restored identically: proxy.env refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config symlink restored. Verified enabled + active (MainPID 4574); keeper log "master established" 2026-12-15T06:01:26Z; Path A end-to-end PASS (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active after the health-check interval; James RUNNING pid 36222 (uptime 3 days, 16:38), bible RUNNING; git ls-remote HEAD a44abb1, matching recorded main.

## Restore — 2026-12-15 (self-directed run, 00:00 PT)

- VM replaced AGAIN (booted 2026-12-15T07:30:31Z, after the 22:00 restore's 05:34Z incarnation): lampy-keeper.service not-found/inactive, /root/.ssh/config missing. Restored identically: proxy.env refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config symlink restored. Verified enabled + active (MainPID 5354); keeper log "master established" 2026-12-15T08:00:54Z; Path A end-to-end PASS (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active after the health-check interval; James RUNNING pid 36222 (uptime 3 days, 18:37), full supervisor list RUNNING except expected EXITED embed-word-variants-recovery; git ls-remote r-theory-rewrite main a44abb1 / site-dist e67ce72, unchanged.

## Restore — 2026-12-15 (self-directed run, 03:00 PT)

- VM replaced AGAIN (booted 2026-12-15T09:24:52Z, after the 00:00 restore's 07:30Z incarnation): lampy-keeper.service not-found/inactive, /root/.ssh/config missing. Restored identically: proxy.env refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config symlink restored. Verified enabled + active (MainPID 13719); keeper log "master established" 2026-12-15T11:02:33Z; Path A end-to-end PASS (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active after the health-check interval; James RUNNING pid 36222 (uptime 3 days, 21:39), full supervisor list RUNNING except expected EXITED embed-word-variants-recovery; git ls-remote r-theory-rewrite main a44abb1 / site-dist e67ce72, unchanged.

## Restore — 2026-12-15 (self-directed run, 04:00 PT)

- VM replaced AGAIN (booted 2026-12-15T11:49:41Z, after the 03:00 restore's 09:24Z incarnation): lampy-keeper.service not-found/inactive, /root/.ssh/config missing. Restored identically: proxy.env refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config symlink restored. Verified enabled + active (MainPID 3771); keeper log "master established" 2026-12-15T12:00:59Z; Path A end-to-end PASS (lampy-ssh2 rc=0 for hostname, served by keeper master, hostname ToE; supervisorctl rc=3 is the expected EXITED program), still active after the health-check interval; James RUNNING pid 36222 (uptime 3 days, 22:37), full supervisor list RUNNING except expected EXITED embed-word-variants-recovery; git ls-remote r-theory-rewrite main a44abb1 unchanged, site-dist 0cb1cfc (advanced by another lane since the 03:00 run's e67ce72).

## Restore — 2026-12-15 (self-directed run, 06:00 PT)

- VM replaced AGAIN (booted 2026-12-15T13:46:56Z, after the 04:00 restore's 11:49Z incarnation): lampy-keeper.service not-found/inactive, /root/.ssh/config missing. Restored identically: proxy.env refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config symlink restored. Verified enabled + active (MainPID 4969); keeper log "master established" 2026-12-15T14:01:15Z; Path A end-to-end PASS (lampy-ssh2 rc=0 for hostname, served by keeper master, hostname ToE; supervisorctl rc=3 is the expected EXITED program), still active after the health-check interval; James RUNNING pid 36222 (uptime 4 days, 0:38), full supervisor list RUNNING except expected EXITED embed-word-variants-recovery; git ls-remote r-theory-rewrite main a44abb1 / site-dist 0cb1cfc, unchanged since the 04:00 run.

## Restore — 2026-12-15 (self-directed run, 10:00 PT)

- VM replaced AGAIN (booted 2026-12-15T17:30:01Z, after the 08:00 restore's 15:42Z incarnation): lampy-keeper.service not-found/inactive, /root/.ssh/config missing. Restored identically: proxy.env refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config symlink restored. Verified enabled + active (MainPID 5414); keeper log "master established" 2026-12-15T18:01:33Z; Path A end-to-end PASS (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active after the health-check interval; James RUNNING pid 36222 (uptime 4 days, 4:38), bible RUNNING; git ls-remote r-theory-rewrite main a44abb1 / site-dist e4d1e04, unchanged since the 08:00 run.

## Restore — 2026-12-15 (self-directed run, 08:00 PT)

- VM replaced AGAIN (booted 2026-12-15T15:42:45Z, after the 06:00 restore's 13:46Z incarnation): lampy-keeper.service not-found/inactive, /root/.ssh/config missing. Restored identically: proxy.env refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config symlink restored. Verified enabled + active (MainPID 4117); keeper log "master established" 2026-12-15T16:01:01Z; Path A end-to-end PASS (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active after the health-check interval; James RUNNING pid 36222 (uptime 4 days, 2:38), full supervisor list RUNNING except expected EXITED embed-word-variants-recovery; git ls-remote r-theory-rewrite main a44abb1 unchanged, site-dist e4d1e04 (advanced by another lane since the 06:00 run's 0cb1cfc).

## Restore — 2026-12-15 (self-directed run, 12:00 PT)

- VM replaced AGAIN (booted 2026-12-15T19:46:09Z, after the 10:00 restore's 17:30Z incarnation): lampy-keeper.service not-found/inactive, /root/.ssh/config missing. Restored identically: proxy.env refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config symlink restored. Verified enabled + active (MainPID 3680); keeper log "master established" 2026-12-15T20:01:13Z; Path A end-to-end PASS (lampy-ssh2 rc=0 for hostname, served by keeper master, hostname ToE; supervisorctl rc=3 is the expected EXITED program), still active after the health-check interval; James RUNNING pid 36222 (uptime 4 days, 6:38), full supervisor list RUNNING except expected EXITED embed-word-variants-recovery; git ls-remote r-theory-rewrite main a44abb1 / site-dist e4d1e04, unchanged since the 10:00 run.

## Restore — 2026-12-15 (self-directed run, 15:00 PT)

- VM replaced AGAIN (booted 2026-12-15T22:43:16Z, after the 12:00 restore's 19:46Z incarnation): lampy-keeper.service not-found/inactive, /root/.ssh/config missing. Restored identically: proxy.env refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config symlink restored. Verified enabled + active (MainPID 3971); keeper log "master established" 2026-12-15T23:01:27Z; Path A end-to-end PASS (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active after the health-check interval; James RUNNING pid 36222 (uptime 4 days, 9:38); git ls-remote r-theory-rewrite main a44abb1 / site-dist e4d1e04, unchanged.

## Restore — 2026-12-15 (self-directed run, 17:00 PT)

- VM replaced AGAIN (booted 2026-12-16T00:13:24Z, after the 15:00 restore's 22:43Z incarnation): lampy-keeper.service not-found/inactive, /root/.ssh/config missing. Restored identically: proxy.env refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config symlink restored. Verified enabled + active (MainPID 6215); keeper log "master established" 2026-12-16T01:00:55Z; Path A end-to-end PASS (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active after the health-check interval; James RUNNING pid 36222 (uptime 4 days, 11:38), full supervisor list RUNNING except expected EXITED embed-word-variants-recovery; git ls-remote r-theory-rewrite main a44abb1 / site-dist e4d1e04, unchanged.

## Restore — 2026-12-15 (self-directed run, 18:00 PT)

- VM replaced AGAIN (booted 2026-12-16T01:57:09Z, after the 17:00 restore's 00:13Z incarnation): lampy-keeper.service not-found/inactive, /root/.ssh/config missing. Restored identically: proxy.env refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config symlink restored. Verified enabled + active (MainPID 2895); keeper log "master established" 2026-12-16T02:00:46Z; Path A end-to-end PASS (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active after the health-check interval; James RUNNING pid 36222 (uptime 4 days, 12:38), full supervisor list RUNNING except expected EXITED embed-word-variants-recovery; git ls-remote r-theory-rewrite main a44abb1 / site-dist e4d1e04, unchanged.

## Restore — 2026-12-16 (self-directed run, 00:00 PT)

- VM replaced AGAIN (booted 2026-12-16T07:14:50Z, after the 18:00 restore's 01:57Z incarnation): lampy-keeper.service not-found/inactive, /root/.ssh/config missing. Restored identically: proxy.env refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config symlink restored. Verified enabled + active (MainPID 6242); keeper log "master established" 2026-12-16T08:00:47Z; Path A end-to-end PASS (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active after the health-check interval; James RUNNING pid 36222 (uptime 4 days, 18:37), full supervisor list RUNNING except expected EXITED embed-word-variants-recovery; git ls-remote r-theory-rewrite main a44abb1 / site-dist e4d1e04, unchanged.

## Restore — 2026-12-16 (self-directed run, 02:00 PT)

- VM replaced AGAIN (booted 2026-12-16T09:29:33Z, after the 00:00 restore's 07:14Z incarnation): lampy-keeper.service not-found/inactive, /root/.ssh/config missing. Restored identically: proxy.env refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config symlink restored. Verified enabled + active (MainPID 5268); keeper log "master established" 2026-12-16T10:01:01Z; Path A end-to-end PASS (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active after the health-check interval; James RUNNING pid 36222 (uptime 4 days, 20:38), full supervisor list RUNNING except expected EXITED embed-word-variants-recovery; git ls-remote r-theory-rewrite main a44abb1 / site-dist e4d1e04, unchanged.

## Restore — 2026-12-16 (self-directed run, 04:00 PT)

- VM replaced AGAIN (booted 2026-12-16T11:29:07Z, after the 02:00 restore's incarnation): lampy-keeper.service not-found/inactive; /root/.ssh/config symlink survived. Restored identically: proxy.env refreshed, unit copied, daemon-reload, enable --now. Verified enabled + active (MainPID 5345); keeper log "master established" 2026-12-16T12:01:00Z; Path A end-to-end PASS (lampy-ssh2 rc=0, served by keeper master, hostname ToE), still active after the health-check interval; James RUNNING pid 36222 (uptime 4 days, 22:37), full supervisor list RUNNING except expected EXITED embed-word-variants-recovery; git ls-remote r-theory-rewrite main a44abb1 unchanged, site-dist 2176ba2 (advanced by another lane).

## Restore — 2026-12-17 (self-directed run, 17:00 PT)

- VM replaced AGAIN (booted 2026-12-18T00:10:19Z, after the 16:00 restore's 21:24:38Z incarnation): lampy-keeper.service not-found/inactive, /root/.ssh/config missing. Restored identically: proxy.env refreshed, unit copied, daemon-reload, enable --now; /root/.ssh/config symlink restored. Verified enabled + active (MainPID 7051); keeper log "master established" 2026-12-18T01:00:54Z; Path A end-to-end PASS (lampy-ssh2 rc=0, served by keeper master, hostname ToE); James RUNNING pid 36222 (uptime 6 days, 11:37), full supervisor list RUNNING except expected EXITED embed-word-variants-recovery; git ls-remote r-theory-rewrite main a44abb1 / site-dist e9b91ac, unchanged.

## Addendum 2026-12-22 — low-connection-count discipline (Kit order)
The tunnel proxy resets NEW connections in waves under our fresh-connection
load (the "UNKNOWN port 65535" scar). The client side was reconfigured so a
fresh dial is scarce and shared:
- ONE master socket for everyone: ~/.ssh/cm-keeper/cm-lampy. lampy-ssh-mux.sh
  now uses the keeper's ControlPath (was a second master in cm-lampy), and
  lampy-ssh.sh delegates to lampy-ssh2.sh (LAMPY_SSH_LEGACY=1 restores the
  old fresh-dial call). Whoever lands a master on the socket — keeper or a
  client dial — everyone else rides it, keeper included (its -O check
  adopts it).
- lampy-ssh2.sh v2: ride → wait out the shared cooldown polling locally →
  ONE dial under flock (state/dial.lock) → Path C once, last. A failed dial
  sets state/cooldown-until (+120s default); callers during cooldown wait
  instead of dialing.
- lampy-keeper.sh: takes the same dial lock (non-blocking) before starting
  a master, publishes its backoff to state/cooldown-until on failure, and
  clears it on establish.
- Verified live 2026-12-22: 3 concurrent calls with the master down made
  exactly 1 dial; the other two waited and rode. Pre-change originals are
  kept as *.bak-20261222-pre-lowconn beside each script.
