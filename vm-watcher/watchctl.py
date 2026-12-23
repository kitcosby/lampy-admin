#!/usr/bin/env python3
"""watchctl — manage the process watcher's registry.

  watchctl add ID --kind KIND [--set k=v ...] [--mode on-done|heartbeat]
                 [--interval 30m] [--stall-after 20m] [--check-every 60]
                 [--deliver-to CHAT_ID|log-only] [--ttl 24h] [--log-file PATH]
  watchctl list
  watchctl remove ID
  watchctl events           # undelivered event files
  watchctl delivered        # delivered archive count

Kind fields (via --set): pid (pid), file (path, expect),
http (url, expect), systemd (unit, user), supervisor (name, conf),
pipeline-job (job_id). --log-file also sets the stall/output source.
"""
import argparse
import json
import os
import sys

import yaml

BASE = os.path.dirname(os.path.abspath(__file__))
REGISTRY = os.path.join(BASE, "watches.yaml")
STATE = os.path.join(BASE, "state.json")
EVENTS = os.path.join(BASE, "events")
DELIVERED = os.path.join(BASE, "delivered")


def load_registry():
    if not os.path.exists(REGISTRY):
        return []
    with open(REGISTRY) as f:
        return yaml.safe_load(f) or []


def save_registry(watches):
    tmp = REGISTRY + ".tmp"
    with open(tmp, "w") as f:
        yaml.safe_dump(watches, f, sort_keys=False)
    os.replace(tmp, REGISTRY)


def cmd_add(a):
    watches = load_registry()
    if any(w["id"] == a.id for w in watches):
        print(f"watch {a.id} already exists; remove it first", file=sys.stderr)
        return 1
    w = {"id": a.id, "kind": a.kind, "mode": a.mode,
         "deliver_to": a.deliver_to}
    for kv in a.set or []:
        k, _, v = kv.partition("=")
        w[k] = int(v) if v.isdigit() else v
    for attr, key in ((a.interval, "interval"), (a.stall_after, "stall_after"),
                      (a.check_every, "check_every"), (a.ttl, "ttl"),
                      (a.log_file, "log_file")):
        if attr is not None:
            w[key] = attr
    watches.append(w)
    save_registry(watches)
    print(f"added watch {a.id}: {json.dumps(w)}")
    return 0


def cmd_list(a):
    watches = load_registry()
    state = {}
    if os.path.exists(STATE):
        with open(STATE) as f:
            state = json.load(f)
    if not watches:
        print("no watches registered")
        return 0
    for w in watches:
        st = state.get(w["id"], {})
        print(f"{w['id']}: kind={w['kind']} mode={w.get('mode', 'on-done')} "
              f"status={st.get('last_status', '?')} "
              f"detail={st.get('last_detail', '')} deliver={w.get('deliver_to')}")
    return 0


def cmd_remove(a):
    watches = load_registry()
    keep = [w for w in watches if w["id"] != a.id]
    if len(keep) == len(watches):
        print(f"no watch {a.id}", file=sys.stderr)
        return 1
    save_registry(keep)
    print(f"removed watch {a.id}")
    return 0


def cmd_events(a):
    files = sorted(os.listdir(EVENTS)) if os.path.exists(EVENTS) else []
    files = [f for f in files if f.endswith(".json")]
    if not files:
        print("no undelivered events")
        return 0
    for f in files:
        with open(os.path.join(EVENTS, f)) as fh:
            ev = json.load(fh)
        print(f"{f}: [{ev['watch']}] {ev['event']} — {ev['summary']} "
              f"(deliver_to={ev['deliver_to']}, at {ev['at']})")
    return 0


def cmd_delivered(a):
    files = os.listdir(DELIVERED) if os.path.exists(DELIVERED) else []
    print(f"{len([f for f in files if f.endswith('.json')])} delivered events archived")
    return 0


def main():
    ap = argparse.ArgumentParser()
    sub = ap.add_subparsers(dest="cmd", required=True)
    pa = sub.add_parser("add")
    pa.add_argument("id")
    pa.add_argument("--kind", required=True,
                    choices=["pid", "file", "http", "systemd", "supervisor",
                             "pipeline-job"])
    pa.add_argument("--set", action="append")
    pa.add_argument("--mode", default="on-done",
                    choices=["on-done", "heartbeat"])
    pa.add_argument("--interval")
    pa.add_argument("--stall-after", dest="stall_after")
    pa.add_argument("--check-every", dest="check_every")
    pa.add_argument("--deliver-to", dest="deliver_to", default="log-only")
    pa.add_argument("--ttl")
    pa.add_argument("--log-file", dest="log_file")
    pa.set_defaults(fn=cmd_add)
    pl = sub.add_parser("list")
    pl.set_defaults(fn=cmd_list)
    pr = sub.add_parser("remove")
    pr.add_argument("id")
    pr.set_defaults(fn=cmd_remove)
    pe = sub.add_parser("events")
    pe.set_defaults(fn=cmd_events)
    pd = sub.add_parser("delivered")
    pd.set_defaults(fn=cmd_delivered)
    a = ap.parse_args()
    return a.fn(a)


if __name__ == "__main__":
    sys.exit(main())
