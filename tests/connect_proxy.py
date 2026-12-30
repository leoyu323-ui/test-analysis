#!/usr/bin/env python3
"""Tiny HTTP CONNECT proxy used by the login-repair end-to-end test."""
from __future__ import annotations

import argparse
import select
import socket
import threading


def relay(left: socket.socket, right: socket.socket) -> None:
    sockets = [left, right]
    try:
        while True:
            readable, _, errored = select.select(sockets, [], sockets, 30)
            if errored or not readable:
                break
            for sock in readable:
                other = right if sock is left else left
                data = sock.recv(65536)
                if not data:
                    return
                other.sendall(data)
    finally:
        left.close()
        right.close()


def handle(client: socket.socket) -> None:
    client.settimeout(15)
    request = b""
    try:
        while b"\r\n\r\n" not in request:
            chunk = client.recv(4096)
            if not chunk:
                client.close()
                return
            request += chunk
            if len(request) > 65536:
                client.close()
                return
        first = request.split(b"\r\n", 1)[0].decode("latin1", "replace")
        parts = first.split()
        if len(parts) < 2 or parts[0].upper() != "CONNECT":
            client.sendall(b"HTTP/1.1 405 Method Not Allowed\r\nConnection: close\r\n\r\n")
            client.close()
            return
        host, port_text = parts[1].rsplit(":", 1)
        remote = socket.create_connection((host, int(port_text)), timeout=10)
        client.sendall(b"HTTP/1.1 200 Connection Established\r\n\r\n")
        client.settimeout(None)
        remote.settimeout(None)
        relay(client, remote)
    except Exception:
        try:
            client.close()
        except Exception:
            pass


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--port", type=int, required=True)
    args = parser.parse_args()

    server = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
    server.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    server.bind(("127.0.0.1", args.port))
    server.listen(32)
    print(f"connect-proxy listening on 127.0.0.1:{args.port}", flush=True)
    while True:
        client, _ = server.accept()
        threading.Thread(target=handle, args=(client,), daemon=True).start()


if __name__ == "__main__":
    main()
