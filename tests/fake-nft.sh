#!/bin/sh

#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

# Test double of nft in the user server: it refuses any ruleset with a masquerade,
# like a kernel that cannot load nft_masq. Everything else goes to the real nft.

real="$(command -v nft).real"
file=""
prev=""
for arg in "$@"; do
    [ "${prev}" = "-f" ] && file=${arg}
    prev=${arg}
done
if [ -n "${file}" ]; then
    rules=$(mktemp)
    if [ "${file}" = "-" ]; then cat > "${rules}"; else cat "${file}" > "${rules}"; fi
    if grep -q masquerade "${rules}"; then
        rm -f "${rules}"
        echo "Error: Could not process rule: No such file or directory" >&2
        exit 1
    fi
    # The real nft reads the rules from the copy, the other arguments stay
    prev=""
    for arg in "$@"; do
        shift
        if [ "${prev}" = "-f" ]; then set -- "$@" "${rules}"; else set -- "$@" "${arg}"; fi
        prev=${arg}
    done
    "${real}" "$@"
    rc=$?
    rm -f "${rules}"
    exit ${rc}
fi
exec "${real}" "$@"
