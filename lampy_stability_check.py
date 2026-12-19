#!/usr/bin/env python3
"""Lampy distro stability check.

Runs INSIDE the lampy WSL distro as root (shipped over via tar-stdin).
Prints exactly one JSON object to stdout; always exits 0 (verdict is in the JSON).

STABLE means ALL of:
  - exactly one supervisord instance, up >= 10 minutes
  - supervisorctl lists all 12 expected programs and every one is RUNNING
  - no EXT4 filesystem teardown in dmesg within the last 15 minutes
"""
import json
import os
import re
import subprocess

CONF = "/etc/supervisor/conf.d/lampy.conf"
PIDFILE = "/var/run/supervisor/supervisord.pid"
MIN_AGE_S = 600       # supervisord must have been up at least 10 minutes
NO_UNMOUNT_S = 900    # no filesystem teardown in the last 15 minutes
EXPECTED_PROGRAMS = 12


def uptime_s():
    with open("/proc/uptime") as f:
        return float(f.read().split()[0])


def proc_age_s(pid):
    """Process age in seconds from /proc/<pid>/stat starttime; None on error."""
    try:
        with open("/proc/%d/stat" % pid) as f:
            data = f.read()
        after_comm = data.rsplit(")", 1)[1].split()
        starttime = int(after_comm[19])  # field 22, clock ticks since boot
        clk = os.sysconf("SC_CLK_TCK")
        return uptime_s() - starttime / clk
    except Exception:
        return None


def supervisord_instances():
    found = []
    for p in os.listdir("/proc"):
        if not p.isdigit():
            continue
        try:
            with open("/proc/%s/comm" % p) as f:
                if f.read().strip() == "supervisord":
                    found.append(int(p))
        except Exception:
            continue
    return found


def main():
    checks = {}

    try:
        pid = int(open(PIDFILE).read().strip())
    except Exception as e:
        print(json.dumps({"stable": False,
                          "reason": "supervisord pidfile unreadable: %s" % e,
                          "checks": checks}))
        return
    checks["supervisord_pid"] = pid

    instances = supervisord_instances()
    checks["supervisord_instances"] = len(instances)

    age = proc_age_s(pid)
    checks["supervisord_age_s"] = round(age, 1) if age is not None else None

    try:
        out = subprocess.run(["supervisorctl", "-c", CONF, "status"],
                             capture_output=True, text=True, timeout=30)
        lines = [l for l in out.stdout.splitlines() if l.strip()]
    except Exception as e:
        print(json.dumps({"stable": False,
                          "reason": "supervisorctl failed: %s" % e,
                          "checks": checks}))
        return
    running = [l for l in lines if re.search(r"\sRUNNING(\s|$)", l)]
    states = {}
    for l in lines:
        m = re.match(r"(\S+)\s+([A-Z]+)", l)
        if m:
            states[m.group(1)] = m.group(2)
    not_running = [l.split()[0] for l in lines if l not in running]
    checks["programs_total"] = len(lines)
    checks["programs_running"] = len(running)
    checks["not_running"] = not_running
    checks["program_states"] = states

    now = uptime_s()
    recent_unmount = None
    try:
        d = subprocess.run(["dmesg"], capture_output=True, text=True,
                           timeout=15).stdout
        for line in d.splitlines():
            m = re.match(r"\[\s*([\d.]+)\]", line)
            if m and "unmounting filesystem" in line:
                ago = now - float(m.group(1))
                if 0 <= ago < NO_UNMOUNT_S:
                    recent_unmount = round(ago, 1)
                    break
    except Exception:
        pass
    checks["unmount_within_900s_ago_s"] = recent_unmount

    reasons = []
    if len(instances) != 1:
        reasons.append("%d supervisord instances (expected 1)" % len(instances))
    if age is None:
        reasons.append("supervisord age unknown")
    elif age < MIN_AGE_S:
        reasons.append("supervisord up only %.1f min (< 10 min)" % (age / 60.0))
    if len(lines) < EXPECTED_PROGRAMS:
        reasons.append("only %d programs listed (expected %d)"
                       % (len(lines), EXPECTED_PROGRAMS))
    if not_running:
        reasons.append("not RUNNING: %s"
                       % ", ".join("%s(%s)" % (n, states.get(n, "?"))
                                   for n in not_running))
    if recent_unmount is not None:
        reasons.append("filesystem teardown %.0fs ago" % recent_unmount)

    stable = not reasons
    print(json.dumps({
        "stable": stable,
        "reason": "all checks passed" if stable else "; ".join(reasons),
        "checks": checks,
    }))


main()
