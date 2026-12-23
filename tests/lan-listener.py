#!/usr/bin/env python3

#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

# Device of a test LAN: accepts TCP connections and prints the source address of each one,
# for the test to see who connects. Without ADDRESS it listens on every address of its namespace.
#
#   lan-listener.py PORT [ADDRESS]

import socket
import sys

server = socket.create_server((sys.argv[2] if len(sys.argv) > 2 else "", int(sys.argv[1])))
while True:
    conn, peer = server.accept()
    print(f"peer {peer[0]}", flush=True)
    conn.close()
