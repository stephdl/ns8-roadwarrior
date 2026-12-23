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
# Set by the case that adds the test route, read by its teardown
${traefik}          ${EMPTY}

*** Test Cases ***
Check if a client gets nothing out while the full tunnel is off
    ${config} =    Run task    module/${module_id}/get-configuration    {}
    Should Be Equal    ${config}[full_tunnel]    ${FALSE}
    Run module action    add-account    {"name": "exit1"}
    Save profile    exit1
    # The client asks the default route itself: the hub must still drop its Internet traffic
    Execute Command    cp /root/rw-exit1.ovpn /root/rw-exit1-gw.ovpn && printf '\\nredirect-gateway def1\\n' >> /root/rw-exit1-gw.ovpn
    Connect kept client    exit1-gw
    ${output} =    In client    ${EXIT_CHECK}
    Should Contain    ${output}    EXIT_CLOSED
    ${output} =    In client    ${TRAEFIK_CHECK}
    Should Contain    ${output}    HTTP/
    ${pushed} =    Pushed options
    Should Not Contain    ${pushed}    redirect-gateway def1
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
    ${expected} =    Evaluate    sorted([o for o in $pushed_off if not o.startswith("dns server 0 resolve-domains")] + ["redirect-gateway def1"])
    Should Be Equal    ${pushed}    ${expected}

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
    Execute Command    runagent -m ${module_id} systemctl --user restart openvpn-hub-server
    Wait Until Keyword Succeeds    60s    3s    Server is running
    Connect kept client    exit1
    ${output} =    In client    ${EXIT_CHECK}
    Should Contain    ${output}    EXIT_OPEN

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
    Restore the real nft
    ${rc} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server ovpn-firewall
    ...    return_rc=True    return_stdout=False
    Should Be Equal As Integers    ${rc}    0
    ${output} =    In client    ${EXIT_CHECK}
    Should Contain    ${output}    EXIT_OPEN
    [Teardown]    Restore the real nft

Check if turning the full tunnel off closes the exit
    ${since} =    Node time
    ${config} =    Configuration    certificate
    Run module action    configure-module    ${config}
    Wait Until Keyword Succeeds    60s    3s    Server is running
    Wait Until Keyword Succeeds    10s    1s    User server started once since    ${since}
    Connect kept client    exit1-gw
    ${output} =    In client    ${EXIT_CHECK}
    Should Contain    ${output}    EXIT_CLOSED
    ${output} =    In client    ${TRAEFIK_CHECK}
    Should Contain    ${output}    HTTP/
    ${pushed} =    Pushed options
    Should Be Equal    ${pushed}    ${pushed_off}
    Remove kept client
    Run module action    remove-account    {"name": "exit1"}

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

Restore the real nft
    Execute Command    runagent -m ${module_id} podman exec openvpn-server sh -c 'nft=$(command -v nft) && if [ -e $nft.real ]; then mv -f $nft.real $nft; fi'

Clean up the full tunnel test
    Remove kept client
    Execute Command    api-cli run module/${module_id}/remove-account --data '{"name": "exit1"}'
    Execute Command    ip link del rwci0
    Execute Command    redis-cli hdel cluster/module_node ${FAKE_NODE} && redis-cli del module/${FAKE_NODE}/environment
    Execute Command    rm -f /root/rw-exit1.ovpn /root/rw-exit1-gw.ovpn /root/fake-nft.sh
