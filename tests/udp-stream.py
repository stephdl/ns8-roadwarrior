#!/usr/bin/env python3

#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

# A UDP stream from a LAN device to a VPN client, like a camera.
#
#   udp-stream.py device PORT SECONDS    wait for one datagram, then send 5 per second back to its sender
#   udp-stream.py client ADDRESS PORT FILE    ask the device for the stream, one line in FILE per datagram

import socket
import sys
import time

sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
if sys.argv[1] == "device":
    sock.bind(("", int(sys.argv[2])))
    _, peer = sock.recvfrom(64)
    print(f"stream to {peer[0]}", flush=True)
    end = time.monotonic() + int(sys.argv[3])
    while time.monotonic() < end:
        sock.sendto(b"x", peer)
        time.sleep(0.2)
else:
    target = (sys.argv[2], int(sys.argv[3]))
    sock.settimeout(1)
    received = False
    with open(sys.argv[4], "a") as out:
        while True:
            # A lost first datagram would leave the device waiting: ask again until it sends
            if not received:
                sock.sendto(b"start", target)
            try:
                sock.recv(64)
            except socket.timeout:
                continue
            received = True
            out.write(f"{time.time():.1f}\n")
            out.flush()
