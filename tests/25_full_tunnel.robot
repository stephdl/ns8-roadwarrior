*** Settings ***
Documentation    Internet exit of the hub: off by default, the filter toward the nodes, and the users kept connected
Resource    roadwarrior.resource
Suite Teardown    Clean up the full tunnel test

*** Variables ***
${EXIT_CHECK}       nc -z -w 5 1.1.1.1 443 && echo EXIT_OPEN || echo EXIT_CLOSED
${TRAEFIK_CHECK}    wget -q --no-check-certificate -T 10 -O /dev/null -S https://10.66.1.2/ 2>&1 | head -1
${NEW_ADDRESS}      11.22.33.44
${FAKE_NODE}        roadwarrior999
${FAKE_UUID}        00000000-0000-0000-0000-000000000999
${ROUTE_HOST}       rwci-exit.example.org
${IPV6_SITE}        2606:4700:4700::1111
@{FULL_TUNNEL_PUSH}    redirect-gateway def1 ipv6    ifconfig-ipv6 fdc8:5e1b:7d30::2/64 fdc8:5e1b:7d30::1    block-ipv6
# Set by the case that adds the test route, read by its teardown
${traefik}          ${EMPTY}

*** Test Cases ***
Check if a client gets nothing out while the full tunnel is off
    ${config} =    Run task    module/${module_id}/get-configuration    {}
    Should Be Equal    ${config}[full_tunnel]    ${FALSE}
    Should Be Equal    ${config}[exit_state]    off
    Run module action    add-account    {"name": "exit1"}
    Save profile    exit1
    # preresolve would keep a split tunnel client on an old address of the hub
    ${output} =    Execute Command    grep -cx preresolve /root/rw-exit1.ovpn
    Should Be Equal    ${output}    0
    # The client asks the default route itself: the hub must still drop its Internet traffic
    Execute Command    cp /root/rw-exit1.ovpn /root/rw-exit1-gw.ovpn && printf '\\nredirect-gateway def1\\n' >> /root/rw-exit1-gw.ovpn
    Connect kept client    exit1-gw
    ${output} =    In client    ${EXIT_CHECK}
    Should Contain    ${output}    EXIT_CLOSED
    ${output} =    In client    ${TRAEFIK_CHECK}
    Should Contain    ${output}    HTTP/
    ${pushed} =    Pushed options
    Should Not Contain    ${pushed}    redirect-gateway def1
    ${ipv6} =    Evaluate    [o for o in $pushed if "ipv6" in o]
    Should Be Empty    ${ipv6}
    Set Suite Variable    ${pushed_off}    ${pushed}

Check if the full tunnel restarts the user server once and pushes the default route
    ${since} =    Node time
    ${id} =    Start id of the user server
    ${config} =    Configuration    certificate    full_tunnel=true
    Run module action    configure-module    ${config}
    Wait Until Keyword Succeeds    60s    3s    Server is running
    ${after} =    Start id of the user server
    Should Not Be Equal    ${after}    ${id}
    Wait Until Keyword Succeeds    10s    1s    User server started once since    ${since}
    ${config} =    Run task    module/${module_id}/get-configuration    {}
    Should Be Equal    ${config}[full_tunnel]    ${TRUE}
    Connect kept client    exit1
    ${pushed} =    Pushed options
    # resolve-domains limits the VPN resolver to some domains, the rest stays the same
    ${expected} =    Evaluate    sorted([o for o in $pushed_off if not o.startswith("dns server 0 resolve-domains")] + $FULL_TUNNEL_PUSH)
    Should Be Equal    ${pushed}    ${expected}
    # The client of the test is Linux: block-outside-dns is for Windows only
    Should Not Contain    ${pushed}    block-outside-dns

Check if IPv6 goes into the tunnel and stops there
    ${output} =    In client    ip -6 route get ${IPV6_SITE}
    Should Contain    ${output}    dev tun0
    # The client refuses at once: a packet the hub drops, or a CI without IPv6, would wait the 5 seconds
    ${output} =    In client    s=$(date +%s); nc -z -w 5 ${IPV6_SITE} 443 && echo V6_OPEN || echo V6_CLOSED_AFTER_$(( $(date +%s) - s ))s
    Should Match Regexp    ${output}    V6_CLOSED_AFTER_[0-2]s
    ${output} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server cat /proc/sys/net/ipv6/conf/all/forwarding
    Should Be Equal    ${output}    0

Check if the profiles resolve the hub before they connect
    [Documentation]    A kept tun would send the DNS query of a reconnect into the dead tunnel
    Save profile    exit1
    ${output} =    Execute Command    grep -cxE 'preresolve|persist-tun' /root/rw-exit1.ovpn
    Should Be Equal    ${output}    2
    # Both profiles of the zip: with the keys inside and with the keys apart
    ${output} =    Execute Command
    ...    api-cli run module/${module_id}/download-client-config --data '{"name": "exit1", "format": "zip"}' | python3 -c 'import base64,io,json,sys,zipfile; z=zipfile.ZipFile(io.BytesIO(base64.b64decode(json.load(sys.stdin)["archive"]))); p=[z.read(n).decode().splitlines() for n in z.namelist() if n.endswith(".ovpn")]; print(len(p), sum("preresolve" in l and "persist-tun" in l for l in p))'
    Should Be Equal    ${output}    2 2

Check if only Windows clients get block-outside-dns
    ${output} =    Options of the hook for    IV_PLAT=win
    Should Contain    ${output}    push "block-outside-dns"
    ${output} =    Options of the hook for    IV_PLAT=linux
    Should Not Contain    ${output}    block-outside-dns
    ${output} =    Options of the hook for
    Should Not Contain    ${output}    block-outside-dns

Check if HTTPS and UDP leave from the hub node
    ${output} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server nft list chain inet roadwarrior exit_nat
    Should Contain    ${output}    masquerade
    ${before} =    Exit counter    exit_accepted
    ${output} =    In client    wget -q --no-check-certificate -T 10 -O /dev/null -S https://1.1.1.1/ 2>&1 | head -1
    Should Contain    ${output}    HTTP/
    # 1.0.0.1 appears only in the answer, never in the server lines of nslookup
    ${output} =    In client    nslookup -type=a one.one.one.one 1.1.1.1
    Should Contain    ${output}    1.0.0.1
    ${output} =    In client    nslookup -type=a one.one.one.one 10.66.0.1
    Should Contain    ${output}    1.0.0.1
    ${after} =    Exit counter    exit_accepted
    Should Be True    ${after} > ${before}

Check if a ping leaves from the hub node
    ${before} =    Exit counter    exit_accepted
    # No reply is asserted: the network of the CI may drop ICMP
    In client    ping -c 3 -W 2 1.1.1.1
    ${after} =    Exit counter    exit_accepted
    Should Be True    ${after} > ${before}

Check if the addresses of the node are refused
    ${node_id} =    Module environment    NODE_ID
    ${vpn_ip} =    Execute Command    redis-cli hget node/${node_id}/vpn ip_address
    Should Not Be Empty    ${vpn_ip}
    ${gateway} =    Execute Command    ip -4 route show default | awk '{print $3; exit}'
    Should Not Be Empty    ${gateway}
    Address is refused    ${vpn_ip}    9100
    Address is refused    169.254.1.2    9100
    Address is refused    ${gateway}    80

Check if a new address of the node is refused after a save
    [Documentation]    The hub reads the addresses of the node only at a start, a save or an event.
    ...    This case saves on purpose: an address added later stays reachable until then.
    ${id} =    Start id of the user server
    Execute Command    ip link add rwci0 type dummy && ip addr add ${NEW_ADDRESS}/32 dev rwci0 && ip link set rwci0 up
    ${config} =    Configuration    certificate    full_tunnel=true
    Run module action    configure-module    ${config}
    ${output} =    Execute Command    curl -sk -o /dev/null -w '\%{http_code}' --max-time 5 https://${NEW_ADDRESS}/
    Should Not Be Equal    ${output}    000    Traefik must answer on ${NEW_ADDRESS} from the node
    Address is refused    ${NEW_ADDRESS}    443
    Client stayed connected
    ${after} =    Start id of the user server
    Should Be Equal    ${after}    ${id}
    [Teardown]    Execute Command    ip link del rwci0

Check if Traefik logs the VPN address of the user
    # The path is in every access log line, the User-Agent only with a newer Traefik
    ${marker} =    Set Variable    rwci-exit-${module_id}
    In client    wget -q --no-check-certificate -T 10 -O /dev/null https://10.66.1.2/${marker}
    Wait Until Keyword Succeeds    20s    2s    Traefik logged a VPN address    ${marker}

Check if the users stay connected while the hub changes
    ${since} =    Node time
    ${id} =    Start id of the user server
    ${node_id} =    Module environment    NODE_ID
    # A single node has no other roadwarrior instance: give the hub a fake one to sign for
    Execute Command    redis-cli hset cluster/module_node ${FAKE_NODE} ${node_id} && redis-cli hset module/${FAKE_NODE}/environment MODULE_UUID ${FAKE_UUID} NODE_ID ${node_id}
    ${csr} =    Execute Command    openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:secp384r1 -nodes -keyout /dev/null -subj /CN=${FAKE_UUID} 2>/dev/null | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))'
    Run module action    add-spoke    {"module_id": "${FAKE_NODE}", "csr": ${csr}}
    Run module action    remove-spoke    {"module_id": "${FAKE_NODE}"}
    ${output} =    In client    ${EXIT_CHECK}
    Should Contain    ${output}    EXIT_OPEN    the exit closed after add-spoke and remove-spoke
    ${traefik} =    Execute Command    redis-cli get node/${node_id}/default_instance/traefik
    Set Test Variable    ${traefik}
    # The handler may read the routes before Traefik loads the new one: only its end is awaited, not the name
    ${route_since} =    Node time
    Run task    module/${traefik}/set-route
    ...    {"instance": "rwci-exit", "url": "http://127.0.0.1:9", "host": "${ROUTE_HOST}", "lets_encrypt": false, "http2https": false}
    Wait Until Keyword Succeeds    30s    2s    Hosts-changed handler completed since    ${route_since}
    ${output} =    In client    ${EXIT_CHECK}
    Should Contain    ${output}    EXIT_OPEN    the exit closed after the hosts-changed event
    Execute Command    runagent -m ${module_id} systemctl --user restart openvpn-s2s
    Wait Until Keyword Succeeds    60s    3s    Link of the hub node since
    Client stayed connected
    ${after} =    Start id of the user server
    Should Be Equal    ${after}    ${id}
    ${count} =    Starts of the user server since    ${since}
    Should Be Equal As Integers    ${count}    0
    ${output} =    In client    ${EXIT_CHECK}
    Should Contain    ${output}    EXIT_OPEN
    [Teardown]    Execute Command    api-cli run module/${traefik}/delete-route --data '{"instance": "rwci-exit"}'

Check if a new client gets out after a restart of the user server
    [Documentation]    exit1 is saved before the restart, by the write every 30 seconds or at the stop: another account cannot take its address
    ${address1} =    VPN address of the client
    Run module action    add-account    {"name": "exit2"}
    Save profile    exit2
    # A running client would reconnect before the second account
    Remove kept client
    Execute Command    runagent -m ${module_id} systemctl --user restart openvpn-hub-server
    Wait Until Keyword Succeeds    60s    3s    Server is running
    Address is saved    exit1    ${address1}
    Connect kept client    exit2
    ${address2} =    VPN address of the client
    Should Not Be Equal    ${address2}    ${address1}    the second account took the address of the first one
    Remove kept client
    Connect kept client    exit1
    ${address} =    VPN address of the client
    Should Be Equal    ${address}    ${address1}
    ${output} =    In client    ${EXIT_CHECK}
    Should Contain    ${output}    EXIT_OPEN
    Set Suite Variable    ${address1}
    Set Suite Variable    ${address2}
    [Teardown]    User server is up

Check if an account keeps its address after a kill of the user server
    [Documentation]    exit2 got its address after the last start: only the write every 30 seconds saves it
    Wait Until Keyword Succeeds    60s    3s    Address is saved    exit2    ${address2}
    ${id} =    Start id of the user server
    Remove kept client
    Execute Command    runagent -m ${module_id} podman kill --signal KILL openvpn-server
    Wait Until Keyword Succeeds    60s    3s    User server started again    ${id}
    Connect kept client    exit1
    ${address} =    VPN address of the client
    Should Be Equal    ${address}    ${address1}
    Remove kept client
    Connect kept client    exit2
    ${address} =    VPN address of the client
    Should Be Equal    ${address}    ${address2}
    ${output} =    In client    ${EXIT_CHECK}
    Should Contain    ${output}    EXIT_OPEN
    [Teardown]    User server is up

Check if a save without full_tunnel keeps it on
    ${id} =    Start id of the user server
    ${config} =    Configuration    certificate    full_tunnel=true
    ${config} =    Evaluate    json.dumps({k: v for k, v in json.loads($config).items() if k != "full_tunnel"})    modules=json
    Run module action    configure-module    ${config}
    ${config} =    Run task    module/${module_id}/get-configuration    {}
    Should Be Equal    ${config}[full_tunnel]    ${TRUE}
    ${after} =    Start id of the user server
    Should Be Equal    ${after}    ${id}
    Client stayed connected

Check if a running client comes back by itself after a long outage
    [Documentation]    The profile holds the address of the node: the reconnect needs no DNS
    Execute Command    runagent -m ${module_id} systemctl --user stop openvpn-hub-server
    # The handshake fails after 60 seconds: the outage is longer than the keepalive
    Wait Until Keyword Succeeds    150s    5s    Client log contains    TLS handshake failed
    ${output} =    Execute Command    podman logs rw-client 2>&1 | grep -c 'Initialization Sequence Completed'
    Should Be Equal As Strings    ${output}    1
    Execute Command    runagent -m ${module_id} systemctl --user start openvpn-hub-server
    Wait Until Keyword Succeeds    60s    3s    Server is running
    Wait Until Keyword Succeeds    180s    5s    Client connected again
    ${output} =    In client    ${EXIT_CHECK}
    Should Contain    ${output}    EXIT_OPEN
    [Teardown]    User server is up

Check if the exit closes when the masquerade cannot load
    # Stands for a kernel without the masquerade: the node access must stay
    Put File    ${CURDIR}/fake-nft.sh    /root/fake-nft.sh
    ${rc} =    Execute Command    runagent -m ${module_id} podman exec -i openvpn-server sh -c 'nft=$(command -v nft) && mv $nft $nft.real && cat > $nft && chmod 755 $nft' < /root/fake-nft.sh
    ...    return_rc=True    return_stdout=False
    Should Be Equal As Integers    ${rc}    0
    ${rc} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server ovpn-firewall
    ...    return_rc=True    return_stdout=False
    Should Be Equal As Integers    ${rc}    0
    ${output} =    In client    ${EXIT_CHECK}
    Should Contain    ${output}    EXIT_CLOSED
    ${output} =    In client    ${TRAEFIK_CHECK}
    Should Contain    ${output}    HTTP/
    ${config} =    Run task    module/${module_id}/get-configuration    {}
    Should Be Equal    ${config}[exit_state]    closed
    Restore the real nft
    ${rc} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server ovpn-firewall
    ...    return_rc=True    return_stdout=False
    Should Be Equal As Integers    ${rc}    0
    ${output} =    In client    ${EXIT_CHECK}
    Should Contain    ${output}    EXIT_OPEN
    ${config} =    Run task    module/${module_id}/get-configuration    {}
    Should Be Equal    ${config}[exit_state]    open
    [Teardown]    Restore the real nft

Check if turning the full tunnel off closes the exit
    ${since} =    Node time
    ${config} =    Configuration    certificate
    Run module action    configure-module    ${config}
    Wait Until Keyword Succeeds    60s    3s    Server is running
    Wait Until Keyword Succeeds    10s    1s    User server started once since    ${since}
    ${config} =    Run task    module/${module_id}/get-configuration    {}
    Should Be Equal    ${config}[exit_state]    off
    Connect kept client    exit1-gw
    ${output} =    In client    ${EXIT_CHECK}
    Should Contain    ${output}    EXIT_CLOSED
    ${output} =    In client    ${TRAEFIK_CHECK}
    Should Contain    ${output}    HTTP/
    ${pushed} =    Pushed options
    Should Be Equal    ${pushed}    ${pushed_off}
    Remove kept client
    # 30_password changes the login mode, which needs no account left
    Run module action    remove-account    {"name": "exit1"}
    Run module action    remove-account    {"name": "exit2"}

*** Keywords ***
Address is refused
    [Arguments]    ${address}    ${port}
    ${before} =    Exit counter    exit_blocked
    ${output} =    In client    nc -z -w 3 ${address} ${port} && echo PORT_OPEN || echo PORT_CLOSED
    Should Contain    ${output}    PORT_CLOSED    ${address}:${port} must be refused
    ${after} =    Exit counter    exit_blocked
    Should Be True    ${after} > ${before}    ${address} did not hit the exit_blocked counter

User server started once since
    [Arguments]    ${since}
    ${count} =    Starts of the user server since    ${since}
    Should Be Equal As Integers    ${count}    1

Traefik logged a VPN address
    [Arguments]    ${marker}
    ${output} =    Execute Command    journalctl --since -2min -o cat | grep -F '/${marker}'
    Should Match Regexp    ${output}    (?m)^10\\.66\\.0\\.[0-9]+\\s

Hosts-changed handler completed since
    [Arguments]    ${since}
    ${output} =    Execute Command    journalctl --since @${since} _UID=$(id -u ${module_id}) -o cat | grep -c '/event/hosts-changed exited with status "completed"'
    Should Not Be Equal As Strings    ${output}    0

User server is up
    Execute Command    runagent -m ${module_id} systemctl --user start openvpn-hub-server
    Wait Until Keyword Succeeds    60s    3s    Server is running

Client log contains
    [Arguments]    ${text}
    ${output} =    Execute Command    podman logs rw-client 2>&1 | grep -cF '${text}'
    Should Not Be Equal As Strings    ${output}    0

Client connected again
    ${output} =    Execute Command    podman logs rw-client 2>&1 | grep -c 'Initialization Sequence Completed'
    Should Be Equal As Strings    ${output}    2

User server started again
    [Arguments]    ${id}
    ${after} =    Start id of the user server
    Should Not Be Equal    ${after}    ${id}
    Server is running

Options of the hook for
    [Documentation]    Options the connect hook writes for exit1, run by hand with the given platform in its environment
    [Arguments]    ${platform}=${EMPTY}
    ${env} =    Set Variable If    $platform    -e ${platform}    ${EMPTY}
    ${output} =    Execute Command    runagent -m ${module_id} podman exec -e common_name=exit1 ${env} openvpn-server sh -c 'f=$(mktemp) && /usr/local/bin/ovpn-connect $f >/dev/null 2>&1; cat $f; rm -f $f'
    # Proves the hook wrote the options: an empty output would pass any Should Not Contain
    Should Contain    ${output}    push "redirect-gateway def1 ipv6"
    RETURN    ${output}

Restore the real nft
    Execute Command    runagent -m ${module_id} podman exec openvpn-server sh -c 'nft=$(command -v nft) && if [ -e $nft.real ]; then mv -f $nft.real $nft; fi'

Clean up the full tunnel test
    Remove kept client
    Execute Command    api-cli run module/${module_id}/remove-account --data '{"name": "exit1"}'
    Execute Command    api-cli run module/${module_id}/remove-account --data '{"name": "exit2"}'
    Execute Command    ip link del rwci0
    Execute Command    redis-cli hdel cluster/module_node ${FAKE_NODE} && redis-cli del module/${FAKE_NODE}/environment
    Execute Command    rm -f /root/rw-exit1.ovpn /root/rw-exit1-gw.ovpn /root/rw-exit2.ovpn /root/fake-nft.sh
