#!/usr/bin/env bash
# SPDX-License-Identifier: MIT
# Usage: counters-check.sh <mtats.app>
# Is the app's read of the interface counters neither cut to 32 bits nor rounded, on this macOS? It compiles the
# app's own reading code, signs it as the given build is signed (hardened runtime, the same entitlements), moves
# 5 GiB over loopback and compares with netstat. The code runs in a process of its own, not inside the app.
set -euo pipefail
cd "$(dirname "$0")/../.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
xcrun swiftc -O -parse-as-library Sources/NetworkCore/Interfaces.swift Scripts/ci/counters-check.swift -o "$T/counters"
codesign -d --entitlements - --xml "$1" >"$T/entitlements.plist" 2>/dev/null
codesign --force --options runtime --entitlements "$T/entitlements.plist" --sign - "$T/counters"
codesign -dv "$1" 2>&1 | grep -o 'flags=[^ ]*' | sed 's/^/the build: /'
codesign -dv "$T/counters" 2>&1 | grep -o 'flags=[^ ]*' | sed 's/^/this check: /'
/usr/bin/python3 -I - <<'P'
import socket, threading
server = socket.create_server(("127.0.0.1", 0))
def drain():
    peer, _ = server.accept()
    while peer.recv(1 << 20):
        pass
reader = threading.Thread(target=drain)
reader.start()
with socket.create_connection(server.getsockname()) as out:
    block = bytes(1 << 20)
    for _ in range(5 * 1024):
        out.sendall(block)
reader.join()
P
sleep 2 # until the last segments are counted
"$T/counters"
