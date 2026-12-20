"""Windows tools integration — desktop app connections to the WSL stack.

The console runs inside WSL. Windows apps reach distro services via
WSL localhost forwarding (verified working 2026-12-18): a service
listening in the distro is reachable from Windows at 127.0.0.1 on the
same port, with no netsh portproxy entries to manage. The old
portproxy model (netsh entries refreshed via SSH to the Windows host
at its former tailnet address) is superseded and removed.

The Windows admin app (lampy-admin-win.ps1) binds 127.0.0.1:8900 on
Windows only. WINDOWS_HOST below is the laptop's current tailnet IP,
kept only for the SSH-to-Windows helper; service traffic does not
use it — it goes over localhost forwarding.
"""

import socket
import subprocess
import os

# Port -> service name mapping
PORTS = {
    5432: "PostgreSQL",
    80: "Apache HTTPD",
    8000: "Forum app",
    1143: "James IMAP",
    2587: "James SMTP",
}

# Windows host (the laptop, formerly "toetop") via Tailscale.
# Current tailnet IP as of the 2026-10-06 tailnet layout refresh;
# supersedes 100.124.30.78. Only the SSH helper uses this — service
# traffic uses WSL localhost forwarding (127.0.0.1, same port).
WINDOWS_HOST = "100.84.178.5"
WINDOWS_USER = "kitco"
# The Windows admin app binds Windows loopback only, by Kit's ruling.
ADMIN_APP_URL = "http://127.0.0.1:8900/"
SSH_KEY = os.path.expanduser("~/.ssh/id_ed25519")
PROXY_SCRIPT = os.path.expanduser("~/workspace/toetop-ssh-proxy.sh")

def _ssh_windows(cmd, timeout=30):
    """Run a command on Windows via SSH."""
    ssh_cmd = [
        "ssh", "-i", SSH_KEY,
        "-o", f"ProxyCommand={PROXY_SCRIPT} %h %p",
        "-o", "BatchMode=yes",
        "-o", "StrictHostKeyChecking=accept-new",
        "-o", f"ConnectTimeout={timeout}",
        f"{WINDOWS_USER}@{WINDOWS_HOST}",
        cmd
    ]
    try:
        result = subprocess.run(ssh_cmd, capture_output=True, text=True, timeout=timeout+10)
        return result.returncode == 0, result.stdout, result.stderr
    except Exception as e:
        return False, "", str(e)

def get_wsl_ip():
    """Get the current WSL lampy distro IP (run inside WSL)."""
    try:
        result = subprocess.run(
            ["python3", "-c",
             "import socket; s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM); "
             "s.connect(('8.8.8.8',80)); print(s.getsockname()[0])"],
            capture_output=True, text=True, timeout=10
        )
        if result.returncode == 0:
            return result.stdout.strip()
    except Exception:
        pass
    return None

def get_proxy_status():
    """Forwarding status under the WSL localhost-forwarding model.

    There are no portproxy entries to inspect: each service is reached
    from Windows at 127.0.0.1:<port> via WSL localhost forwarding, so
    status is a real localhost TCP probe of each port. The returned
    shape ({"ok", "wsl_ip", "proxies": [{port, service, target, ok}]})
    is unchanged for the existing route/template callers.
    """
    proxies = []
    for port, service in PORTS.items():
        s = socket.socket()
        s.settimeout(2)
        try:
            s.connect(("127.0.0.1", port))
            reachable = True
        except Exception:
            reachable = False
        finally:
            s.close()
        proxies.append({
            "port": port,
            "service": service,
            "target": f"127.0.0.1:{port} (WSL localhost forwarding)",
            "ok": reachable,
        })
    proxies.sort(key=lambda x: x["port"])
    return {"ok": True, "wsl_ip": get_wsl_ip(),
            "model": "wsl-localhost-forwarding", "proxies": proxies}

def refresh_proxies():
    """No-op under WSL localhost forwarding.

    Forwarding is maintained by WSL itself; there are no netsh
    portproxy entries to delete or re-add. Kept (with its old name)
    for the existing route/template callers.
    """
    return {"ok": True, "wsl_ip": get_wsl_ip(),
            "model": "wsl-localhost-forwarding",
            "note": "WSL localhost forwarding is automatic; "
                    "no portproxy entries to refresh."}
