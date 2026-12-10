#!/usr/bin/env python3
"""Send one WireGuard handshake as the device's peer and say whether the router answers.

    .venv/bin/python scripts/wg_handshake.py [test|live] [HOST] [PORT]

Defaults: env test, HOST/PORT from secrets.yaml (wg_endpoint, wg_port). Reads the env's
private key / PSK and the router's public key from secrets.yaml. Prints one of:
  OK        the router answered and the PSK checks out (keys, port and path are right)
  BAD PSK   the router answered but the preshared key does not match
  no answer nothing within 3 s (port blocked / wrong port / unknown peer key / wrong router key)
It sends a single handshake initiation and nothing else (no tunnel, no routes). The router
then counts this machine as the peer's endpoint until the device's next handshake (seconds).
Needs the `cryptography` package (installed with ESPHome in .venv).
"""
import base64
import hashlib
import hmac
import os
import socket
import struct
import sys
import time
from pathlib import Path

from cryptography.hazmat.primitives.asymmetric.x25519 import X25519PrivateKey, X25519PublicKey
from cryptography.hazmat.primitives.ciphers.aead import ChaCha20Poly1305
from cryptography.hazmat.primitives import serialization

CONSTRUCTION = b"Noise_IKpsk2_25519_ChaChaPoly_BLAKE2s"
IDENTIFIER = b"WireGuard v1 zx2c4 Jason@zx2c4.com"
LABEL_MAC1 = b"mac1----"


def secrets() -> dict:
    out = {}
    for line in (Path(__file__).resolve().parent.parent / "secrets.yaml").read_text().splitlines():
        line = line.split("#", 1)[0].strip()
        if ":" in line:
            k, v = line.split(":", 1)
            out[k.strip()] = v.strip().strip('"').strip("'")
    return out


def h(*parts: bytes) -> bytes:
    return hashlib.blake2s(b"".join(parts)).digest()


def hm(key: bytes, data: bytes) -> bytes:
    return hmac.new(key, data, lambda: hashlib.blake2s()).digest()


def kdf(c: bytes, data: bytes, n: int) -> list[bytes]:
    t0 = hm(c, data)
    out, prev = [], b""
    for i in range(1, n + 1):
        prev = hm(t0, prev + bytes([i]))
        out.append(prev)
    return out


def aead(key: bytes, pt: bytes, ad: bytes) -> bytes:
    return ChaCha20Poly1305(key).encrypt(b"\0" * 12, pt, ad)


def raw(pub) -> bytes:
    return pub.public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)


def main() -> int:
    env = sys.argv[1] if len(sys.argv) > 1 else "test"
    s = secrets()
    host = sys.argv[2] if len(sys.argv) > 2 else s["wg_endpoint"]
    port = int(sys.argv[3] if len(sys.argv) > 3 else s["wg_port"])
    si = X25519PrivateKey.from_private_bytes(base64.b64decode(s[f"wg_private_key_{env}"]))
    sr_pub = base64.b64decode(s["wg_peer_public_key"])
    sr = X25519PublicKey.from_public_bytes(sr_pub)
    psk = base64.b64decode(s[f"wg_psk_{env}"])

    # Initiation (WireGuard whitepaper 5.4.2)
    c = h(CONSTRUCTION)
    hh = h(c, IDENTIFIER)
    hh = h(hh, sr_pub)
    e = X25519PrivateKey.generate()
    e_pub = raw(e.public_key())
    (c,) = kdf(c, e_pub, 1)
    hh = h(hh, e_pub)
    c, k = kdf(c, e.exchange(sr), 2)
    enc_static = aead(k, raw(si.public_key()), hh)
    hh = h(hh, enc_static)
    c, k = kdf(c, si.exchange(sr), 2)
    now = time.time()
    tai = struct.pack(">QI", 0x400000000000000A + int(now), int((now % 1) * 1e9))
    enc_ts = aead(k, tai, hh)
    hh = h(hh, enc_ts)
    sender = int.from_bytes(os.urandom(4), "little")
    msg = struct.pack("<I", 1) + struct.pack("<I", sender) + e_pub + enc_static + enc_ts
    mac1 = hashlib.blake2s(msg, key=h(LABEL_MAC1, sr_pub), digest_size=16).digest()
    msg += mac1 + b"\0" * 16

    addr = socket.getaddrinfo(host, port, socket.AF_INET, socket.SOCK_DGRAM)[0][4]
    sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    sock.settimeout(3)
    sock.sendto(msg, addr)
    print(f"{env} peer -> {host} ({addr[0]}) UDP {port}: ", end="", flush=True)
    try:
        data, _ = sock.recvfrom(256)
    except socket.timeout:
        print("no answer")
        return 1
    if len(data) != 92 or data[0] != 2 or struct.unpack("<I", data[8:12])[0] != sender:
        print(f"unexpected reply (type {data[0]}, {len(data)} bytes)")
        return 1
    # Response (5.4.3): check the PSK by opening the empty payload
    er_pub = data[12:44]
    er = X25519PublicKey.from_public_bytes(er_pub)
    (c,) = kdf(c, er_pub, 1)
    hh = h(hh, er_pub)
    (c,) = kdf(c, e.exchange(er), 1)
    (c,) = kdf(c, si.exchange(er), 1)
    c, tau, k = kdf(c, psk, 3)
    hh = h(hh, tau)
    try:
        ChaCha20Poly1305(k).decrypt(b"\0" * 12, data[44:60], hh)
    except Exception:
        print("BAD PSK (the router answered, but the preshared key does not match)")
        return 1
    print("OK (router answered, keys and PSK match)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
