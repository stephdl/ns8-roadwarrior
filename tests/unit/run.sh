#!/bin/bash

#
# Copyright (C) 2026 Nethesis S.r.l.
# SPDX-License-Identifier: GPL-3.0-or-later
#

# Run the unit tests in containers: only podman is needed.
#   tests/unit/run.sh          everything below
#   tests/unit/run.sh 3.11     this Python version only
#   tests/unit/run.sh server   the scripts of the server image only, on its Alpine release
#   tests/unit/run.sh ui       the browser code only (Node test runner)
#   tests/unit/run.sh shell    shellcheck on the shell scripts only

set -e

root=$(cd "$(dirname "$0")/../.." && pwd)
# 3.11 on Rocky Linux 9, 3.13 on Debian 13
versions=("$@")
if [ ${#versions[@]} -eq 0 ]; then
    versions=(3.11 3.13 server ui shell)
fi

for version in "${versions[@]}"; do
    if [ "${version}" = "ui" ]; then
        echo "== UI, Node test runner"
        podman run --rm --security-opt label=disable --volume "${root}:/src:ro" --workdir /src \
            docker.io/library/node:26-slim node --test tests/unit/ui/
        continue
    fi
    if [ "${version}" = "server" ]; then
        image=$(sed -n 's/^FROM //p' "${root}/openvpn-server/Containerfile")
        echo "== Server scripts, ${image}"
        podman run --rm --security-opt label=disable --volume "${root}:/src:ro" --workdir /src \
            --env PYTHONDONTWRITEBYTECODE=1 --env THROWAWAY_CONTAINER=1 "${image}" \
            sh -c 'apk add -q --no-cache python3 py3-ldap3 py3-pytest easy-rsa openvpn &&
                exec python3 -m pytest -q -p no:cacheprovider tests/unit/server'
        continue
    fi
    if [ "${version}" = "shell" ]; then
        echo "== shellcheck"
        # Found by their first line: most scripts have no extension
        mapfile -t scripts < <(cd "${root}" && grep -rlE --exclude-dir={.git,node_modules,dist} -m1 '^#!(/usr)?/bin/(env )?(ba)?sh$' .)
        # SC1091: the env files are written by the module on the node
        podman run --rm --security-opt label=disable --volume "${root}:/src:ro" --workdir /src \
            docker.io/koalaman/shellcheck:v0.11.0 -e SC1091 "${scripts[@]}"
        continue
    fi
    echo "== Python ${version}"
    # Read-only and no bytecode: a __pycache__ in imageroot would enter a local image build
    podman run --rm --security-opt label=disable --volume "${root}:/src:ro" --workdir /src \
        --env PYTHONDONTWRITEBYTECODE=1 "docker.io/library/python:${version}-slim" \
        sh -c 'pip install -q --root-user-action=ignore --disable-pip-version-check -r tests/unit/pythonreq.txt &&
            exec python -m pytest -q -p no:cacheprovider tests/unit/module'
done
