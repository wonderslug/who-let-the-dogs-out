#!/usr/bin/env python3
"""Last N traces of an automation, via the HA websocket API (REST has no traces).
   usage: ha_traces.py <automation.entity_id> [N]   (HA_URL / HA_TOKEN in the environment)
   Standard library only (minimal websocket client)."""
import base64, json, os, socket, ssl, struct, sys, urllib.request
from urllib.parse import urlparse

class WS:
    def __init__(self, url):
        u = urlparse(url)
        tls = u.scheme == "https"
        sock = socket.create_connection((u.hostname, u.port or (443 if tls else 80)), timeout=15)
        if tls:
            sock = ssl.create_default_context().wrap_socket(sock, server_hostname=u.hostname)
        self.s = sock
        key = base64.b64encode(os.urandom(16)).decode()
        self.s.sendall((f"GET {u.path.rstrip('/')}/api/websocket HTTP/1.1\r\nHost: {u.netloc}\r\n"
                        f"Upgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Key: {key}\r\n"
                        "Sec-WebSocket-Version: 13\r\n\r\n").encode())
        buf = b""
        while b"\r\n\r\n" not in buf:
            buf += self.s.recv(1)
        if b" 101 " not in buf.split(b"\r\n")[0]:
            sys.exit("websocket upgrade failed: " + buf.split(b"\r\n")[0].decode())
    def _read(self, n):
        b = b""
        while len(b) < n:
            c = self.s.recv(n - len(b))
            if not c: sys.exit("websocket closed")
            b += c
        return b
    def send(self, obj):
        data = json.dumps(obj).encode()
        mask = os.urandom(4)
        n = len(data)
        hdr = bytes([0x81]) + (bytes([0x80 | n]) if n < 126 else bytes([0x80 | 126]) + struct.pack(">H", n)
                               if n < 65536 else bytes([0x80 | 127]) + struct.pack(">Q", n))
        self.s.sendall(hdr + mask + bytes(b ^ mask[i % 4] for i, b in enumerate(data)))
    def recv(self):
        msg = b""
        while True:
            b0, b1 = self._read(2)
            n = b1 & 0x7F
            if n == 126: n = struct.unpack(">H", self._read(2))[0]
            elif n == 127: n = struct.unpack(">Q", self._read(8))[0]
            payload = self._read(n)
            op = b0 & 0x0F
            if op == 8: sys.exit("websocket closed by server")
            if op in (9, 10): continue
            msg += payload
            if b0 & 0x80: return json.loads(msg)

def main(entity, n):
    base = os.environ["HA_URL"].rstrip("/")
    tok = os.environ["HA_TOKEN"]
    req = urllib.request.Request(f"{base}/api/states/{entity}", headers={"Authorization": f"Bearer {tok}"})
    item_id = json.load(urllib.request.urlopen(req, timeout=15))["attributes"]["id"]
    ws = WS(base)
    ws.recv()
    ws.send({"type": "auth", "access_token": tok})
    if ws.recv()["type"] != "auth_ok":
        sys.exit("websocket auth failed")
    mid = 0
    def call(**kw):
        nonlocal mid
        mid += 1
        ws.send({"id": mid, **kw})
        while True:
            m = ws.recv()
            if m.get("id") == mid:
                if not m.get("success"):
                    sys.exit(f"{kw['type']}: {m.get('error')}")
                return m["result"]
    runs = call(type="trace/list", domain="automation", item_id=item_id)
    runs.sort(key=lambda r: r["timestamp"]["start"])
    for run in runs[-n:]:
        t = call(type="trace/get", domain="automation", item_id=item_id, run_id=run["run_id"])
        steps = t.get("trace", {})
        trig = next((v[0] for k, v in steps.items() if k.startswith("trigger/")), {})
        ev = trig.get("changed_variables", {}).get("trigger", {}).get("event") or {}
        print(f'{run["timestamp"]["start"]}  state={run.get("state")}  trigger={run.get("trigger")}  '
              f'event_type={ev.get("event_type")}  data={json.dumps(ev.get("data"))}')

main(sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 3)
