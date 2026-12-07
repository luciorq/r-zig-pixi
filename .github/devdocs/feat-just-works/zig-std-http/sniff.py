#!/usr/bin/env python3
"""Local stand-ins for a proxy or a server; nothing leaves the host.
usage: sniff.py <mode> <port> <logfile>
  accept  a proxy that answers CONNECT with 200 and logs the first bytes the client then
          sends into the tunnel (a TLS ClientHello starts with 0x16 0x03)
  refuse  a proxy that answers CONNECT with 407 and logs every request it receives
  mute    a server that accepts the connection and never sends a byte
  full    a listener whose accept queue is full: a connect gets no answer"""
import socket, sys, threading, time

MODE, PORT, LOG = sys.argv[1], int(sys.argv[2]), sys.argv[3]
lock = threading.Lock()

def log(text):
    with lock, open(LOG, "a") as f:
        f.write(text + "\n")

def head(c):
    data = b""
    while b"\r\n\r\n" not in data:
        d = c.recv(4096)
        if not d: break
        data += d
    return data

def serve(c):
    try:
        if MODE == "mute":
            time.sleep(600); return
        while True:
            h = head(c)
            if not h: return
            log("[%s proxy] received:\n    %s" % (MODE, h.decode("latin-1").rstrip().replace("\r\n", "\n    ")))
            if MODE == "accept" and h.startswith(b"CONNECT"):
                c.sendall(b"HTTP/1.1 200 Connection established\r\n\r\n")
                c.settimeout(5)
                first = c.recv(400)
                kind = "a TLS ClientHello" if first[:2] == b"\x16\x03" else "NOT TLS: plain text"
                log("[accept proxy] first bytes inside the tunnel are %s:\n    %s" % (kind, first.decode("latin-1").rstrip().replace("\r\n", "\n    ")))
                c.sendall(b"HTTP/1.1 400 Bad Request\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
                return
            c.sendall(b'HTTP/1.1 407 Proxy Authentication Required\r\nProxy-Authenticate: Basic realm="x"\r\nContent-Length: 0\r\n\r\n')
    except OSError as e:
        log("[%s] %s" % (MODE, e))
    finally:
        c.close()

s = socket.socket(); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", PORT))
if MODE == "full":
    s.listen(0); keep = []
    for _ in range(4):
        k = socket.socket(); k.setblocking(False)
        try: k.connect(("127.0.0.1", PORT))
        except BlockingIOError: pass
        keep.append(k)
    time.sleep(900); sys.exit(0)
s.listen(16)
while True:
    c, _ = s.accept()
    threading.Thread(target=serve, args=(c,), daemon=True).start()
