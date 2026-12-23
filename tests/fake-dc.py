#!/usr/bin/env python3

#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

# Fake Samba DC of the tests: TCP 445 prints the source address of each connection, for the
# test to see who connects, and UDP 53 answers every A query with ANSWER. It listens on ADDRESS only.
#
#   fake-dc.py ADDRESS ANSWER

import selectors
import socket
import struct
import sys

address, answer = sys.argv[1], socket.inet_aton(sys.argv[2])
tcp = socket.create_server((address, 445))
udp = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
udp.bind((address, 53))


def reply(query):
    qid, flags = struct.unpack("!HH", query[:4])
    end = 12
    while query[end]:
        end += query[end] + 1
    question = query[12:end + 5]
    (qtype,) = struct.unpack("!H", query[end + 1:end + 3])
    # Other types get no record, so a resolver that also asks AAAA still gets the A answer
    record = b"\xc0\x0c" + struct.pack("!HHIH", 1, 1, 60, 4) + answer if qtype == 1 else b""
    header = struct.pack("!HHHHHH", qid, 0x8480 | (flags & 0x0100), 1, 1 if record else 0, 0, 0)
    return header + question + record


selector = selectors.DefaultSelector()
selector.register(tcp, selectors.EVENT_READ)
selector.register(udp, selectors.EVENT_READ)
while True:
    for key, _ in selector.select():
        if key.fileobj is tcp:
            conn, peer = tcp.accept()
            print(f"peer {peer[0]}", flush=True)
            conn.close()
        else:
            query, peer = udp.recvfrom(4096)
            try:
                udp.sendto(reply(query), peer)
            except (IndexError, struct.error):
                print(f"bad query from {peer[0]}", flush=True)
