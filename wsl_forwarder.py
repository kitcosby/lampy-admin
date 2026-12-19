import socket
import threading

# (listen_port, target_host, target_port) forwarded on the WSL eth0 IP,
# which the Windows host can reach directly.
FORWARDS = [
    (8090, "127.0.0.1", 8090),  # Lampy admin console
    (80, "127.0.0.1", 80),      # Apache: R Theory site (/r-theory), forum (/app), bible (/bible)
]


def forward(src, dst):
    try:
        while True:
            data = src.recv(4096)
            if not data:
                break
            dst.sendall(data)
    except Exception:
        pass
    finally:
        for s in (src, dst):
            try:
                s.close()
            except Exception:
                pass


def handle_client(client, host, port):
    try:
        backend = socket.socket()
        backend.connect((host, port))
    except Exception as e:
        print(f"Backend {host}:{port} refused: {e}", flush=True)
        client.close()
        return
    t1 = threading.Thread(target=forward, args=(client, backend), daemon=True)
    t2 = threading.Thread(target=forward, args=(backend, client), daemon=True)
    t1.start()
    t2.start()
    t1.join()
    t2.join()


def serve(listen_port, host, port, bind_ip):
    server = socket.socket()
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind((bind_ip, listen_port))
    server.listen(10)
    print(f"Forwarding {bind_ip}:{listen_port} -> {host}:{port}", flush=True)
    while True:
        client, addr = server.accept()
        threading.Thread(target=handle_client, args=(client, host, port), daemon=True).start()


# WSL eth0 IP (reachable from the Windows host)
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
s.connect(("8.8.8.8", 80))
wsl_ip = s.getsockname()[0]
s.close()

# Publish the current IP for the Windows-side DNS refresh task, which reads
# C:\Lampy\wsl_ip.txt (the \\wsl$ redirector is not available in all sessions).
for _p in ("/opt/lampy-console/wsl_ip.txt", "/mnt/c/Lampy/wsl_ip.txt"):
    try:
        with open(_p, "w") as f:
            f.write(wsl_ip + "\n")
    except Exception as e:
        print(f"Could not write {_p}: {e}", flush=True)

for listen_port, host, port in FORWARDS:
    threading.Thread(target=serve, args=(listen_port, host, port, wsl_ip), daemon=True).start()

# Keep the main thread alive; worker threads are daemons.
threading.Event().wait()
