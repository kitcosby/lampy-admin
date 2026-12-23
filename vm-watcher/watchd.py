#!/usr/bin/env python3
"""watchd — the process watcher (Kit's design, 2026-12-22).

One dumb checker, events only. Ticks on an interval, checks every
registered watch in watches.yaml with the cheapest test for its kind,
compares against state.json, and writes an event file to events/ only
when something happened (finished / failed / heartbeat due / stalled).
A Muse hook picks event files up and wakes an agent to deliver them;
silence costs nothing.

Kinds: pid, file, http, systemd, supervisor, pipeline-job.
Modes: on-done (ping once at terminal state), heartbeat (ping every
interval while running, plus the terminal ping).

Usage: watchd.py [--once] [--tick SECONDS]
"""
import argparse
import json
import os
import subprocess
import sys
import time
import urllib.request

import yaml

BASE = os.path.dirname(os.path.abspath(__file__))
REGISTRY = os.path.join(BASE, "watches.yaml")
STATE = os.path.join(BASE, "state.json")
EVENTS = os.path.join(BASE, "events")
LAMPY_SSH = os.path.expanduser("~/workspace/lampy-ssh2.sh")
PIPELINE_DIR = os.path.expanduser("~/workspace/gwen/pipeline")

TERMINAL_SUPERVISOR = {"STOPPED", "EXITED", "FATAL", "BACKOFF", "UNKNOWN"}
FAILED_SUPERVISOR = {"EXITED", "FATAL", "BACKOFF"}


def now():
    return time.time()


def load_registry():
    if not os.path.exists(REGISTRY):
        return []
    with open(REGISTRY) as f:
        data = yaml.safe_load(f) or []
    return data if isinstance(data, list) else []


def save_registry(watches):
    tmp = REGISTRY + ".tmp"
    with open(tmp, "w") as f:
        yaml.safe_dump(watches, f, sort_keys=False)
    os.replace(tmp, REGISTRY)


def load_state():
    if not os.path.exists(STATE):
        return {}
    try:
        with open(STATE) as f:
            return json.load(f)
    except (json.JSONDecodeError, OSError):
        return {}


def save_state(state):
    tmp = STATE + ".tmp"
    with open(tmp, "w") as f:
        json.dump(state, f, indent=1)
    os.replace(tmp, STATE)


def emit(watch, kind, summary, evidence=None):
    os.makedirs(EVENTS, exist_ok=True)
    ev = {
        "watch": watch["id"],
        "event": kind,
        "summary": summary,
        "evidence": evidence or [],
        "deliver_to": watch.get("deliver_to", "log-only"),
        "at": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
    }
    name = f"{int(now()*1000)}-{watch['id']}-{kind}.json"
    with open(os.path.join(EVENTS, name), "w") as f:
        json.dump(ev, f, indent=1)
    print(f"event: {watch['id']} {kind}: {summary}", flush=True)
    return ev


def tail(path, n=5):
    try:
        with open(path, errors="replace") as f:
            lines = f.readlines()
        return [ln.rstrip() for ln in lines[-n:]]
    except OSError:
        return []


def output_stamp(watch):
    """Newest mtime among the watch's output files, or None."""
    stamps = []
    for key in ("log_file", "output_file"):
        p = watch.get(key)
        if p:
            try:
                stamps.append(os.path.getmtime(os.path.expanduser(p)))
            except OSError:
                pass
    return max(stamps) if stamps else None


# --- kind checks: each returns (status, terminal, failed, detail) ---

def check_pid(w):
    pid = int(w["pid"])
    try:
        os.kill(pid, 0)
        return ("running", False, False, f"pid {pid} alive")
    except ProcessLookupError:
        ev = tail(os.path.expanduser(w["log_file"])) if w.get("log_file") else []
        return ("finished", True, False, f"pid {pid} gone")
    except PermissionError:
        return ("running", False, False, f"pid {pid} alive (other owner)")


def check_file(w):
    p = os.path.expanduser(w["path"])
    expect = w.get("expect", "exists")
    try:
        st = os.stat(p)
    except OSError:
        if expect == "exists":
            return ("waiting", False, False, f"{p} absent")
        return ("waiting", False, False, f"{p} absent")
    if expect == "exists":
        return ("appeared", True, False, f"{p} exists ({st.st_size} bytes)")
    return ("present", False, False, f"mtime {st.st_mtime:.0f} size {st.st_size}")


def check_http(w):
    url = w["url"]
    try:
        req = urllib.request.Request(url, method="GET")
        with urllib.request.urlopen(req, timeout=10) as r:
            code = r.status
    except urllib.error.HTTPError as e:
        code = e.code
    except Exception as e:  # unreachable counts as not-up
        return ("down", False, False, f"{url}: {type(e).__name__}")
    up = 200 <= code < 400
    expect = w.get("expect", "up")
    if expect == "up":
        return (f"up ({code})", up, False, f"{url} -> {code}")
    return (f"responding ({code})", False, False, f"{url} -> {code}")


def check_systemd(w):
    unit = w["unit"]
    scope = ["--user"] if w.get("user") else []
    r = subprocess.run(["systemctl", *scope, "is-active", unit],
                       capture_output=True, text=True, timeout=15)
    status = r.stdout.strip() or "unknown"
    terminal = status in ("inactive", "failed")
    return (status, terminal, status == "failed", f"{unit}: {status}")


def check_supervisor(w):
    name = w["name"]
    conf = w.get("conf", "/etc/supervisor/conf.d/lampy.conf")
    r = subprocess.run([LAMPY_SSH, f"supervisorctl -c {conf} status {name}"],
                       capture_output=True, text=True, timeout=60)
    line = (r.stdout or r.stderr).strip().splitlines()
    line = line[0] if line else ""
    parts = line.split()
    status = parts[1] if len(parts) > 1 else "UNKNOWN"
    terminal = status in TERMINAL_SUPERVISOR
    failed = status in FAILED_SUPERVISOR
    return (status, terminal, failed, line or f"no output (rc={r.returncode})")


def check_pipeline_job(w):
    jid = int(w["job_id"])
    code = (
        "import sys; sys.path.insert(0, %r);"
        "from pipeline_client import _job_state;"
        "s, info = _job_state(%d); print(s); print(info or '')"
    ) % (PIPELINE_DIR, jid)
    r = subprocess.run([sys.executable, "-c", code],
                       capture_output=True, text=True, timeout=120,
                       cwd=PIPELINE_DIR)
    lines = (r.stdout or "").strip().splitlines()
    if not lines:
        return ("unknown", False, False,
                f"no state read (rc={r.returncode}): {(r.stderr or '')[-200:]}")
    status = lines[0].strip()
    info = lines[1] if len(lines) > 1 else ""
    terminal = status in ("done", "failed")
    return (status, terminal, status == "failed", f"job {jid}: {status} {info}".strip())


CHECKS = {
    "pid": check_pid,
    "file": check_file,
    "http": check_http,
    "systemd": check_systemd,
    "supervisor": check_supervisor,
    "pipeline-job": check_pipeline_job,
}

DEFAULT_CHECK_EVERY = {"supervisor": 120, "pipeline-job": 120}


def parse_duration(v, default):
    if v is None:
        return default
    if isinstance(v, (int, float)):
        return float(v)
    s = str(v).strip().lower()
    mult = {"s": 1, "m": 60, "h": 3600, "d": 86400}
    if s and s[-1] in mult:
        return float(s[:-1]) * mult[s[-1]]
    return float(s)


def tick():
    watches = load_registry()
    state = load_state()
    t = now()
    changed = False
    keep = []
    for w in watches:
        wid = w["id"]
        st = state.setdefault(wid, {})
        # TTL expiry
        ttl = parse_duration(w.get("ttl"), None)
        created = st.get("created", t)
        if ttl and t - created > ttl:
            emit(w, "expired", f"watch {wid} expired (ttl {w.get('ttl')})")
            state.pop(wid, None)
            changed = True
            continue
        check_every = parse_duration(w.get("check_every"),
                                     DEFAULT_CHECK_EVERY.get(w["kind"], 30))
        if t - st.get("last_check", 0) < check_every:
            keep.append(w)
            continue
        st["last_check"] = t
        st.setdefault("created", t)
        try:
            status, terminal, failed, detail = CHECKS[w["kind"]](w)
        except Exception as e:
            status, terminal, failed, detail = ("check-error", False, False,
                                                f"{type(e).__name__}: {e}")
        st["last_status"] = status
        st["last_detail"] = detail

        stamp = output_stamp(w)
        if stamp is not None:
            if stamp != st.get("output_stamp"):
                st["output_stamp"] = stamp
                st["output_changed_at"] = t

        mode = w.get("mode", "on-done")
        done = False
        if terminal:
            ev_kind = "failed" if failed else "finished"
            ev = tail(os.path.expanduser(w["log_file"])) if w.get("log_file") else []
            emit(w, ev_kind, detail, ev)
            done = (mode == "on-done")
        else:
            # stall detection
            stall_after = parse_duration(w.get("stall_after"), None)
            if stall_after and st.get("output_changed_at"):
                idle = t - st["output_changed_at"]
                stage = st.get("stall_stage", 0)
                if idle > stall_after * (2 ** stage):
                    emit(w, "stalled",
                         f"{detail}; no output change for {int(idle)}s")
                    st["stall_stage"] = stage + 1
            # heartbeat
            if mode == "heartbeat":
                interval = parse_duration(w.get("interval"), 1800)
                if t - st.get("last_heartbeat", 0) >= interval:
                    emit(w, "heartbeat", detail)
                    st["last_heartbeat"] = t
        changed = True
        if not done:
            keep.append(w)
        else:
            state.pop(wid, None)
    if len(keep) != len(watches):
        save_registry(keep)
    if changed:
        save_state(state)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--once", action="store_true")
    ap.add_argument("--tick", type=float, default=30)
    a = ap.parse_args()
    os.makedirs(EVENTS, exist_ok=True)
    if a.once:
        tick()
        return
    print(f"watchd up: tick {a.tick}s, registry {REGISTRY}", flush=True)
    while True:
        try:
            tick()
        except Exception as e:
            print(f"tick error: {type(e).__name__}: {e}", flush=True)
        time.sleep(a.tick)


if __name__ == "__main__":
    main()
