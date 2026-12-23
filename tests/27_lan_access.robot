*** Settings ***
Documentation    Networks behind the hub: closed by default, open only to the listed ones, the nodes always refused
Resource    roadwarrior.resource
Suite Setup       Create the test LANs
Suite Teardown    Clean up the LAN test
# A lost SSH connection must fail the case, not hold the CI: the teardowns have timeouts of their own
Test Timeout      8 minutes

*** Variables ***
# Two LANs in network namespaces behind veth pairs: the node holds .1 of each
${LAN}              192.168.141.0/24
${LAN_ROUTE}        route 192.168.141.0 255.255.255.0
${NODE_LAN_IP}      192.168.141.1
${DEVICE}           192.168.141.2
${SPOKE_DEVICE}     192.168.141.3
${OTHER_LAN}        192.168.142.0/24
${OTHER_ROUTE}      route 192.168.142.0 255.255.255.0
${OTHER_NODE_IP}    192.168.142.1
${OTHER_DEVICE}     192.168.142.2
${DEVICE_PORT}      8088
${STREAM_PORT}      9999
${INTERNET}         1.1.1.1
${EXIT_CHECK}       nc -z -w 5 1.1.1.1 443 && echo EXIT_OPEN || echo EXIT_CLOSED
${TRAEFIK_CHECK}    wget -q --no-check-certificate -T 10 -O /dev/null -S https://10.66.1.2/ 2>&1 | head -1
${ADDR_SPOKE}       roadwarrior998
${ADDR_UUID}        00000000-0000-0000-0000-000000000998
${MUTE_SPOKE}       roadwarrior997
${MUTE_UUID}        00000000-0000-0000-0000-000000000997

*** Test Cases ***
Check if an empty list keeps the LAN closed
    Save LAN settings    []    false
    ${config} =    LAN state is    off
    Should Be Empty    ${config}[lan_networks]
    Should Be Empty    ${config}[lan_blocked_by]
    Connect kept client    lan1
    ${pushed} =    Pushed options
    Should Not Contain    ${pushed}    ${LAN_ROUTE}
    # The client routes the LAN itself: only the hub can stop it
    In client    ip route replace ${LAN} dev tun0
    LAN address is closed    ${DEVICE}    ${DEVICE_PORT}
    Remove kept client
    Save LAN settings    []    true
    LAN state is    off
    Connect kept client    lan1
    ${pushed} =    Pushed options
    Should Not Contain    ${pushed}    ${LAN_ROUTE}
    In client    ip route replace ${LAN} dev tun0
    LAN address is refused    ${DEVICE}    ${DEVICE_PORT}
    [Teardown]    Remove the client of the case

Check if a listed network opens without the full tunnel
    # The state of a hub updated with a list: no call has sent lan_access yet
    ${access} =    Module environment    OVPN_LAN_ACCESS
    Should Be Empty    ${access}    an earlier suite saved lan_access: this case no longer covers the update
    Save LAN settings    ["${LAN}"]    false
    ${config} =    Wait Until Keyword Succeeds    30s    2s    LAN state is    open
    Should Be Equal    ${config}[lan_networks]    ${{ [$LAN] }}
    Should Be Equal    ${config}[exit_state]    off
    # The save did not send lan_access: a call that does not know the field opens the list
    Should Be True    ${config}[lan_access]
    Networks of the node are offered    ${config}[node_networks]
    Connect kept client    lan1
    ${pushed} =    Pushed options
    Should Contain    ${pushed}    ${LAN_ROUTE}
    Should Not Contain    ${pushed}    ${OTHER_ROUTE}
    Device answers    ${DEVICE}    rwci-lan141    ${NODE_LAN_IP}
    In client    ip route replace ${OTHER_LAN} dev tun0
    LAN address is refused    ${OTHER_DEVICE}    ${DEVICE_PORT}
    In client    ip route replace ${INTERNET}/32 dev tun0
    Internet is closed
    [Teardown]    Remove the client of the case

Check if the hub node stays refused through the LAN
    Connect kept client    lan1
    Node is refused through the LAN
    ${output} =    In client    ${TRAEFIK_CHECK}
    Should Contain    ${output}    HTTP/
    ${marker} =    Set Variable    rwci-lan-${module_id}
    In client    wget -q --no-check-certificate -T 10 -O /dev/null https://10.66.1.2/${marker}
    Wait Until Keyword Succeeds    20s    2s    Traefik logged a VPN address    ${marker}
    [Teardown]    Remove the client of the case

Check if SSH through the link follows expose_ssh with a LAN listed
    Save LAN settings    ["${LAN}"]    false    expose_ssh=true
    Connect kept client    lan1
    ${output} =    In client    nc -z -w 3 10.66.1.2 22 && echo SSH_OPEN || echo SSH_CLOSED
    Should Contain    ${output}    SSH_OPEN
    Save LAN settings    ["${LAN}"]    false
    ${output} =    In client    nc -z -w 3 10.66.1.2 22 && echo SSH_OPEN || echo SSH_CLOSED
    Should Contain    ${output}    SSH_CLOSED
    # The control: the save kept the client and the link
    Client stayed connected
    ${output} =    In client    ${TRAEFIK_CHECK}
    Should Contain    ${output}    HTTP/
    [Teardown]    Remove kept client and close SSH

Check if a spoke address in the LAN is refused
    Add fake spoke    ${ADDR_SPOKE}    ${ADDR_UUID}    ${SPOKE_DEVICE}
    Wait Until Keyword Succeeds    30s    2s    Address is in the node set    ${SPOKE_DEVICE}
    LAN state is    open
    Connect kept client    lan1
    LAN address is refused    ${SPOKE_DEVICE}    ${DEVICE_PORT}
    Device answers    ${DEVICE}    rwci-lan141    ${NODE_LAN_IP}
    [Teardown]    Remove kept client and fake spoke    ${ADDR_SPOKE}

Check if a spoke without addresses closes the LAN
    Add fake spoke    ${MUTE_SPOKE}    ${MUTE_UUID}
    ${config} =    Wait Until Keyword Succeeds    30s    2s    LAN state is    closed
    Should Contain    ${config}[lan_blocked_by]    ${MUTE_SPOKE}
    Connect kept client    lan1
    LAN address is closed    ${DEVICE}    ${DEVICE_PORT}
    ${output} =    In client    ${TRAEFIK_CHECK}
    Should Contain    ${output}    HTTP/
    Run module action    remove-spoke    {"module_id": "${MUTE_SPOKE}"}
    ${config} =    Wait Until Keyword Succeeds    30s    2s    LAN state is    open
    Should Be Empty    ${config}[lan_blocked_by]
    Device answers    ${DEVICE}    rwci-lan141    ${NODE_LAN_IP}
    [Teardown]    Remove kept client and fake spoke    ${MUTE_SPOKE}

Check the same with the full tunnel on
    Save LAN settings    ["${LAN}"]    true
    ${config} =    Wait Until Keyword Succeeds    30s    2s    LAN state is    open
    Should Be Equal    ${config}[exit_state]    open
    Connect kept client    lan1
    ${pushed} =    Pushed options
    Should Contain    ${pushed}    ${LAN_ROUTE}
    Device answers    ${DEVICE}    rwci-lan141    ${NODE_LAN_IP}
    LAN address is refused    ${OTHER_DEVICE}    ${DEVICE_PORT}
    ${output} =    In client    ${EXIT_CHECK}
    Should Contain    ${output}    EXIT_OPEN
    Node is refused through the LAN
    ${output} =    In client    ${TRAEFIK_CHECK}
    Should Contain    ${output}    HTTP/
    Add fake spoke    ${ADDR_SPOKE}    ${ADDR_UUID}    ${SPOKE_DEVICE}
    Wait Until Keyword Succeeds    30s    2s    Address is in the node set    ${SPOKE_DEVICE}
    LAN address is refused    ${SPOKE_DEVICE}    ${DEVICE_PORT}
    Device answers    ${DEVICE}    rwci-lan141    ${NODE_LAN_IP}
    Add fake spoke    ${MUTE_SPOKE}    ${MUTE_UUID}
    ${config} =    Wait Until Keyword Succeeds    30s    2s    LAN state is    closed
    Should Contain    ${config}[lan_blocked_by]    ${MUTE_SPOKE}
    Should Be Equal    ${config}[exit_state]    open
    LAN address is refused    ${DEVICE}    ${DEVICE_PORT}
    ${output} =    In client    ${EXIT_CHECK}
    Should Contain    ${output}    EXIT_OPEN    a spoke without addresses must close the LAN only
    [Teardown]    Remove kept client and fake spokes

Check if the rights of an account follow it with the full tunnel and the LAN on
    Save LAN settings    ["${LAN}"]    true
    Wait Until Keyword Succeeds    30s    2s    LAN state is    open
    Connect kept client    lan1
    Device answers    ${DEVICE}    rwci-lan141    ${NODE_LAN_IP}
    Exit is open
    Connect second client    lan2
    # A removed right disconnects that account only
    Set rights    lan1    true    false
    Wait Until Keyword Succeeds    30s    1s    Kept client stopped
    Client stopped on halt
    Second client stayed connected
    ${names} =    Session names
    Should Contain    ${names}    lan2
    Remove second client
    # The server drops the session up to 5 seconds after the halt
    Wait Until Keyword Succeeds    20s    1s    Session is closed    lan1
    Connect kept client    lan1
    ${pushed} =    Pushed options
    Should Contain    ${pushed}    redirect-gateway def1 ipv6
    Should Not Contain    ${pushed}    ${LAN_ROUTE}
    In client    ip route replace ${LAN} dev tun0
    LAN address is refused    ${DEVICE}    ${DEVICE_PORT}
    Exit is open
    # A restart of the link server and a save keep the rights of the open session
    Execute Command    runagent -m ${module_id} systemctl --user restart openvpn-s2s
    Wait Until Keyword Succeeds    60s    3s    Link of the hub node since
    Save LAN settings    ["${LAN}"]    true
    Client stayed connected
    LAN address is refused    ${DEVICE}    ${DEVICE_PORT}
    Exit is open
    # A given right waits for the next connection
    Set rights    lan1    true    true
    # A kill would reach the client within a second: traffic for two seconds proves the tunnel stays
    ${output} =    In client    ping -c 3 -W 2 10.66.0.1
    Should Contain    ${output}    3 packets received
    Client stayed connected
    LAN address is refused    ${DEVICE}    ${DEVICE_PORT}
    # The halt removes the container: the address is read before
    ${address} =    VPN address of the client
    Set rights    lan1    false    true
    Wait Until Keyword Succeeds    30s    1s    Kept client stopped
    Client stopped on halt
    Wait Until Keyword Succeeds    20s    1s    Session is closed    lan1
    # A crash of the user server leaves the address in the set: the next login must take it out
    Add to the set    internet_users    ${address}
    Execute Command    cp /root/rw-lan1.ovpn /root/rw-lan1-gw.ovpn && printf '\\nredirect-gateway def1\\n' >> /root/rw-lan1-gw.ovpn
    Connect kept client    lan1-gw
    ${again} =    VPN address of the client
    Should Be Equal    ${again}    ${address}    the login got another address: the address left in the set proves nothing
    ${pushed} =    Pushed options
    ${gateway} =    Evaluate    [o for o in $pushed if o.startswith("redirect-gateway")]
    Should Be Empty    ${gateway}
    Internet is dropped
    Device answers    ${DEVICE}    rwci-lan141    ${NODE_LAN_IP}
    Remove kept client
    # A damaged file gives the nodes only
    ${rc} =    Execute Command    runagent -m ${module_id} sh -c 'printf "{" > ovpn/rights.json'
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0
    # The server must read the damaged file, not another copy
    ${output} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server cat /run/ovpn/rights.json
    Should Be Equal    ${output}    {
    Connect kept client    lan1
    ${output} =    In client    ${TRAEFIK_CHECK}
    Should Contain    ${output}    HTTP/
    ${pushed} =    Pushed options
    Should Not Contain    ${pushed}    ${LAN_ROUTE}
    ${gateway} =    Evaluate    [o for o in $pushed if o.startswith("redirect-gateway")]
    Should Be Empty    ${gateway}
    In client    ip route replace ${LAN} dev tun0
    LAN address is refused    ${DEVICE}    ${DEVICE_PORT}
    In client    ip route replace ${INTERNET}/32 dev tun0
    Internet is dropped
    Remove kept client
    # Any save of the rights writes the file again
    Set rights    lan1    true    true
    Connect kept client    lan1
    Device answers    ${DEVICE}    rwci-lan141    ${NODE_LAN_IP}
    Exit is open
    [Teardown]    Give lan1 its rights back

Check if a login is refused when nft fails and the address keeps a right
    Save LAN settings    ["${LAN}"]    true
    Wait Until Keyword Succeeds    30s    2s    LAN state is    open
    Connect kept client    lan1
    ${address} =    VPN address of the client
    Run module action    kill-session    {"name": "lan1"}
    Wait Until Keyword Succeeds    30s    1s    Kept client stopped
    Client stopped on halt
    Wait Until Keyword Succeeds    20s    1s    Session is closed    lan1
    # The address keeps a right of its last session, as a crash leaves it
    Add to the set    internet_users    ${address}
    Put File    ${CURDIR}/fake-nft.sh    /root/fake-nft.sh
    ${rc} =    Execute Command    runagent -m ${module_id} podman exec -i openvpn-server sh -c 'nft=$(command -v nft) && mv $nft $nft.real && cat > $nft && chmod 755 $nft && echo writes > $nft.refuse' < /root/fake-nft.sh
    ...    return_rc=True    return_stdout=False
    Should Be Equal As Integers    ${rc}    0
    ${since} =    Node time
    ${output} =    Connect client    lan1
    Should Contain    ${output}    refused
    History has refused    lan1    error    ${since}
    # The fake refuses the removal too: the real nft takes the address out
    ${rc} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server sh -c 'nft=$(command -v nft) && $nft.real delete element inet roadwarrior internet_users "{ ${address} }"'
    ...    return_rc=True    return_stdout=False
    Should Be Equal As Integers    ${rc}    0
    Address is in no right set    ${address}
    # An address in no set reaches the nodes only
    Connect kept client    lan1
    ${output} =    In client    ${TRAEFIK_CHECK}
    Should Contain    ${output}    HTTP/
    ${pushed} =    Pushed options
    Should Not Contain    ${pushed}    ${LAN_ROUTE}
    ${gateway} =    Evaluate    [o for o in $pushed if o.startswith("redirect-gateway")]
    Should Be Empty    ${gateway}
    In client    ip route replace ${INTERNET}/32 dev tun0
    Internet is dropped
    [Teardown]    Remove kept client and the fake nft

Check if the hook skips a route that would take the server into the tunnel
    Save LAN settings    ["${LAN}"]    false
    # The user is inside the listed LAN
    ${output} =    Hook output for    192.168.141.50
    Should Not Contain    ${output}    push "${LAN_ROUTE}"
    Should Match Regexp    ${output}    (?m)^ovpn-connect: .*192\\.168\\.141\\.0/24.*'lan1'
    # A public address gets the route
    ${output} =    Hook output for    ${INTERNET}
    Should Contain    ${output}    push "${LAN_ROUTE}"
    Should Not Contain    ${output}    not pushed

Check if the hook skips the LAN of the server for a user at the office
    [Documentation]    The rule needs a hub address inside a listed network, so a private main address
    # A comprehension cannot see the Robot variables: they come in as arguments of a lambda
    ${private} =    Evaluate    (lambda ip: any(ip in ipaddress.ip_network(n) for n in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")))(ipaddress.ip_address($node_ip))    modules=ipaddress
    Skip If    not ${private}    the main address of the node is public: no private LAN holds the server
    Save LAN settings    ["${LAN}", "${node_ip}/32"]    false
    ${office_route} =    Set Variable    route ${node_ip} 255.255.255.255
    # A user in another private network, the office of the server
    ${output} =    Hook output for    172.31.9.9
    Should Contain    ${output}    push "${LAN_ROUTE}"
    Should Not Contain    ${output}    push "${office_route}"
    Should Match Regexp    ${output}    (?m)^ovpn-connect: .*${node_ip}/32.*'lan1'
    ${output} =    Hook output for    ${INTERNET}
    Should Contain    ${output}    push "${office_route}"
    [Teardown]    Restore the LAN of the case

Check if a change of the list keeps the users connected
    Save LAN settings    ["${LAN}"]    false
    Connect kept client    lan1
    Device answers    ${DEVICE}    rwci-lan141    ${NODE_LAN_IP}
    Start the UDP stream
    ${id} =    Start id of the user server
    Save LAN settings    ["${OTHER_LAN}"]    false
    UDP stream stopped
    ${after} =    Start id of the user server
    Should Be Equal    ${after}    ${id}
    Client stayed connected
    # The client keeps the old route: the hub closes it at once
    LAN address is refused    ${DEVICE}    ${DEVICE_PORT}
    ${pushed} =    Pushed options
    Should Not Contain    ${pushed}    ${OTHER_ROUTE}
    Remove kept client
    Connect kept client    lan1
    ${pushed} =    Pushed options
    Should Contain    ${pushed}    ${OTHER_ROUTE}
    Should Not Contain    ${pushed}    ${LAN_ROUTE}
    Device answers    ${OTHER_DEVICE}    rwci-lan142    ${OTHER_NODE_IP}
    # A save without the field keeps the list
    ${config} =    Configuration    certificate
    ${config} =    Evaluate    json.dumps({k: v for k, v in json.loads($config).items() if k != "lan_networks"})    modules=json
    Run module action    configure-module    ${config}
    ${config} =    Run task    module/${module_id}/get-configuration    {}
    Should Be Equal    ${config}[lan_networks]    ${{ [$OTHER_LAN] }}
    Device answers    ${OTHER_DEVICE}    rwci-lan142    ${OTHER_NODE_IP}
    [Teardown]    Remove kept client and the UDP stream

Check if the access turns off and on again with the list kept
    Save LAN settings    ["${LAN}"]    false
    Wait Until Keyword Succeeds    30s    2s    LAN state is    open
    Connect kept client    lan1
    Device answers    ${DEVICE}    rwci-lan141    ${NODE_LAN_IP}
    Save LAN settings    ${NONE}    false    lan_access=false
    ${config} =    LAN state is    off
    Should Not Be True    ${config}[lan_access]
    Should Be Equal    ${config}[lan_networks]    ${{ [$LAN] }}
    # The client keeps the route it got: the hub closes it at once
    LAN address is closed    ${DEVICE}    ${DEVICE_PORT}
    Client stayed connected
    LAN route is not pushed to a new session
    # An old call sends the kept list back: it must not open what the admin closed
    Save LAN settings    ["${LAN}"]    false
    ${config} =    LAN state is    off
    Should Not Be True    ${config}[lan_access]
    LAN address is closed    ${DEVICE}    ${DEVICE_PORT}
    LAN route is not pushed to a new session
    Save LAN settings    ${NONE}    false    lan_access=true
    ${config} =    Wait Until Keyword Succeeds    30s    2s    LAN state is    open
    Should Be True    ${config}[lan_access]
    Should Be Equal    ${config}[lan_networks]    ${{ [$LAN] }}
    # The control of the checks above: the same hook pushes the route once the access is on
    ${output} =    Hook output for    ${INTERNET}
    Should Contain    ${output}    push "${LAN_ROUTE}"
    Device answers    ${DEVICE}    rwci-lan141    ${NODE_LAN_IP}
    Client stayed connected
    [Teardown]    Open the LAN again and remove kept client

Check if a removed network closes its open streams with the full tunnel on
    Save LAN settings    ["${LAN}"]    true
    Wait Until Keyword Succeeds    30s    2s    LAN state is    open
    Connect kept client    lan1
    Start the UDP stream
    ${id} =    Start id of the user server
    Save LAN settings    []    true
    UDP stream stopped
    ${after} =    Start id of the user server
    Should Be Equal    ${after}    ${id}
    Client stayed connected
    LAN state is    off
    LAN address is refused    ${DEVICE}    ${DEVICE_PORT}
    ${output} =    In client    ${EXIT_CHECK}
    Should Contain    ${output}    EXIT_OPEN
    [Teardown]    Remove kept client and the UDP stream

Check if the LAN closes when its rules cannot load
    # Stands for a kernel without the masquerade, with the LAN alone: the node access must stay
    Save LAN settings    ["${LAN}"]    false
    Wait Until Keyword Succeeds    30s    2s    LAN state is    open
    Connect kept client    lan1
    Device answers    ${DEVICE}    rwci-lan141    ${NODE_LAN_IP}
    Put File    ${CURDIR}/fake-nft.sh    /root/fake-nft.sh
    ${rc} =    Execute Command    runagent -m ${module_id} podman exec -i openvpn-server sh -c 'nft=$(command -v nft) && mv $nft $nft.real && cat > $nft && chmod 755 $nft' < /root/fake-nft.sh
    ...    return_rc=True    return_stdout=False
    Should Be Equal As Integers    ${rc}    0
    ${rc} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server ovpn-firewall
    ...    return_rc=True    return_stdout=False
    Should Be Equal As Integers    ${rc}    0
    ${config} =    LAN state is    closed
    Should Be Equal    ${config}[exit_state]    off
    Should Be Empty    ${config}[lan_blocked_by]
    LAN address is closed    ${DEVICE}    ${DEVICE_PORT}
    ${output} =    In client    ${TRAEFIK_CHECK}
    Should Contain    ${output}    HTTP/
    Restore the real nft
    ${rc} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server ovpn-firewall
    ...    return_rc=True    return_stdout=False
    Should Be Equal As Integers    ${rc}    0
    LAN state is    open
    Device answers    ${DEVICE}    rwci-lan141    ${NODE_LAN_IP}
    [Teardown]    Remove kept client and the fake nft

Check if a save fails when the rules cannot reload, and the state tells the loaded rules
    Save LAN settings    ["${LAN}"]    false
    Wait Until Keyword Succeeds    30s    2s    LAN state is    open
    Connect kept client    lan1
    Device answers    ${DEVICE}    rwci-lan141    ${NODE_LAN_IP}
    # The fake refuses every change, the flush of the exit included: the old rules stay
    Put File    ${CURDIR}/fake-nft.sh    /root/fake-nft.sh
    ${rc} =    Execute Command    runagent -m ${module_id} podman exec -i openvpn-server sh -c 'nft=$(command -v nft) && mv $nft $nft.real && cat > $nft && chmod 755 $nft && echo writes > $nft.refuse' < /root/fake-nft.sh
    ...    return_rc=True    return_stdout=False
    Should Be Equal As Integers    ${rc}    0
    ${config} =    Configuration    certificate    lan_networks=${NONE}    lan_access=false
    ${output}  ${rc} =    Execute Command    api-cli run module/${module_id}/configure-module --data '${config}'
    ...    return_rc=True
    Should Not Be Equal As Integers    ${rc}    0    the save must fail when the rules cannot reload
    ${config} =    LAN state is    open
    Should Not Be True    ${config}[lan_access]
    Should Be Equal    ${config}[lan_networks]    ${{ [$LAN] }}
    Device answers    ${DEVICE}    rwci-lan141    ${NODE_LAN_IP}
    Restore the real nft
    Save LAN settings    ${NONE}    false    lan_access=false
    LAN state is    off
    LAN address is closed    ${DEVICE}    ${DEVICE_PORT}
    [Teardown]    Open the LAN again and remove the fake nft

*** Keywords ***
Create the test LANs
    [Timeout]    3 minutes
    # The CI node may already sit on a private network: a test LAN on it would cut the SSH of the tests
    The node does not use    ${LAN}
    The node does not use    ${OTHER_LAN}
    Put File    ${CURDIR}/lan-listener.py    /root/rw-lan-listener.py
    Put File    ${CURDIR}/udp-stream.py    /root/rw-udp-stream.py
    Create a test LAN    rwlan141    rwci141    ${NODE_LAN_IP}    ${DEVICE}    ${SPOKE_DEVICE}
    Create a test LAN    rwlan142    rwci142    ${OTHER_NODE_IP}    ${OTHER_DEVICE}
    # Under SELinux, python3 started by "ip netns exec" cannot read /root: systemd joins the namespace instead
    ${rc} =    Execute Command    systemd-run --unit rwci-lan141 --collect -p NetworkNamespacePath=/run/netns/rwlan141 python3 /root/rw-lan-listener.py ${DEVICE_PORT} && systemd-run --unit rwci-lan142 --collect -p NetworkNamespacePath=/run/netns/rwlan142 python3 /root/rw-lan-listener.py ${DEVICE_PORT}
    ...    return_rc=True    return_stdout=False
    Should Be Equal As Integers    ${rc}    0
    # The control of port 9100 needs a listener: the node may run none
    ${started} =    Execute Command    if ss -Hltn 'sport = :9100' | grep -q .; then echo no; else systemd-run --unit rwci-node9100 --collect python3 /root/rw-lan-listener.py 9100 ${NODE_LAN_IP} >/dev/null 2>&1 && echo yes; fi
    Should Be True    $started in ("yes", "no")    the listener of port 9100 did not start
    Service answers    rwci-lan141    ${DEVICE}    ${DEVICE_PORT}
    Service answers    rwci-lan141    ${SPOKE_DEVICE}    ${DEVICE_PORT}
    Service answers    rwci-lan142    ${OTHER_DEVICE}    ${DEVICE_PORT}
    Service answers    rwci-node9100    ${NODE_LAN_IP}    9100    running=${{ $started == "yes" }}
    Run module action    add-account    {"name": "lan1"}
    Save profile    lan1

The node does not use
    [Arguments]    ${network}
    ${used} =    Execute Command    ip -4 -o addr show | awk '{print $4}'; ip -4 route show table all | awk '{print ($1 ~ /^[0-9]/) ? $1 : $2}'
    # A comprehension cannot see the Robot variables: they come in as arguments of a lambda
    ${overlaps} =    Evaluate    (lambda used, net: sorted({n for n in used if re.match(r"[0-9.]+(/[0-9]+)?$", n) and ipaddress.ip_network(n, strict=False).overlaps(net)}))($used.split(), ipaddress.ip_network($network))    modules=ipaddress,re
    Should Be Empty    ${overlaps}    the node already uses ${overlaps}, inside the test LAN ${network}: creating it would cut the connection of the tests. Pick another network for the test LANs.

Service answers
    [Documentation]    The unit runs and its address answers from the node, else the message carries the journal of the unit
    [Arguments]    ${unit}    ${address}    ${port}    ${running}=${True}
    ${answers} =    Run Keyword And Return Status    Wait Until Keyword Succeeds    10s    1s    Port answers from the node    ${unit}    ${address}    ${port}    ${running}
    IF    not ${answers}    Fail with the journal of    ${unit}    ${address}:${port} does not answer from the node

Port answers from the node
    [Arguments]    ${unit}    ${address}    ${port}    ${running}
    IF    ${running}
        ${rc} =    Execute Command    systemctl is-active -q ${unit}    return_rc=True    return_stdout=False
        Should Be Equal As Integers    ${rc}    0    ${unit} is not active
    END
    ${rc} =    Execute Command    timeout 3 bash -c '</dev/tcp/${address}/${port}'    return_rc=True    return_stdout=False
    Should Be Equal As Integers    ${rc}    0    ${address}:${port} is closed

Fail with the journal of
    [Arguments]    ${unit}    ${message}
    ${journal} =    Execute Command    systemctl is-active ${unit}; journalctl -u ${unit} --no-pager -n 30 -o short-iso 2>&1
    Fail    ${message}. State and journal of ${unit}:\n${journal}

Create a test LAN
    [Arguments]    ${netns}    ${link}    ${node_address}    @{devices}
    ${rc} =    Execute Command    ip netns add ${netns} && ip link add ${link} type veth peer name eth0 netns ${netns} && ip addr add ${node_address}/24 dev ${link} && ip link set ${link} up && ip -n ${netns} link set lo up && ip -n ${netns} link set eth0 up
    ...    return_rc=True    return_stdout=False
    Should Be Equal As Integers    ${rc}    0
    FOR    ${device}    IN    @{devices}
        ${rc} =    Execute Command    ip -n ${netns} addr add ${device}/24 dev eth0
        ...    return_rc=True    return_stdout=False
        Should Be Equal As Integers    ${rc}    0
    END

Clean up the LAN test
    [Timeout]    5 minutes
    Remove kept client
    Remove second client
    Restore the real nft
    Remove fake spoke    ${ADDR_SPOKE}
    Remove fake spoke    ${MUTE_SPOKE}
    ${config} =    Configuration    certificate
    Execute Command    api-cli run module/${module_id}/configure-module --data '${config}'
    Execute Command    api-cli run module/${module_id}/remove-account --data '{"name": "lan1"}'
    Execute Command    systemctl stop rwci-lan141 rwci-lan142 rwci-node9100 rwci-udp141
    Execute Command    ip netns del rwlan141; ip netns del rwlan142; ip link del rwci141; ip link del rwci142
    Execute Command    rm -f /root/rw-lan1.ovpn /root/rw-lan1-gw.ovpn /root/rw-lan-listener.py /root/rw-udp-stream.py /root/fake-nft.sh
    Nothing of the LAN test is left

Nothing of the LAN test is left
    ${output} =    Execute Command    ip netns list | grep -c '^rwlan'; ip -o link show | grep -c ' rwci14[12]'; ip -4 route show | grep -c '^192\\.168\\.14[12]\\.'
    Should Be Equal    ${output}    0\n0\n0    a namespace, a link or a route of the test is left
    ${output} =    Execute Command    systemctl list-units --all --no-legend 'rwci-*' | grep -c .
    Should Be Equal    ${output}    0    a listener of the test is left
    ${accounts} =    Run module action    list-accounts
    Should Not Contain    ${accounts}    "lan1"
    Should Not Contain    ${accounts}    "lan2"
    ${spokes} =    Run module action    list-spokes
    Should Not Contain    ${spokes}    ${ADDR_SPOKE}
    Should Not Contain    ${spokes}    ${MUTE_SPOKE}
    ${config} =    Run task    module/${module_id}/get-configuration    {}
    Should Be Empty    ${config}[lan_networks]
    # The next suites send lists without lan_access: they open only if the access stayed on
    ${access} =    Module environment    OVPN_LAN_ACCESS
    Should Be True    $access in ("True", "")    the LAN test left the access off

Save LAN settings
    [Documentation]    ${networks} is ${NONE} to leave the list out. ${lan_access} as in Configuration
    [Arguments]    ${networks}    ${full_tunnel}    ${expose_ssh}=false    ${lan_access}=${EMPTY}
    ${config} =    Configuration    certificate    expose_ssh=${expose_ssh}    full_tunnel=${full_tunnel}    lan_networks=${networks}    lan_access=${lan_access}
    Run module action    configure-module    ${config}
    Wait Until Keyword Succeeds    60s    3s    Server is running

LAN state is
    [Arguments]    ${state}
    ${config} =    Run task    module/${module_id}/get-configuration    {}
    Should Be Equal    ${config}[lan_state]    ${state}
    RETURN    ${config}

Port is open from the pod
    [Documentation]    The control of a refusal: the pod reaches the port without the forward filter
    [Arguments]    ${address}    ${port}
    ${output} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server sh -c 'nc -z -w 3 ${address} ${port} && echo PORT_OPEN || echo PORT_CLOSED'
    Should Contain    ${output}    PORT_OPEN    ${address}:${port} is closed even without the filter: the refusal would prove nothing

LAN address is refused
    [Documentation]    Rejected by the exit rules, with the exit_blocked counter
    [Arguments]    ${address}    ${port}
    Port is open from the pod    ${address}    ${port}
    Address is refused    ${address}    ${port}

LAN address is closed
    [Documentation]    Closed without a refusal counter: no exit rule may take it, so the policy drops it
    [Arguments]    ${address}    ${port}
    Port is open from the pod    ${address}    ${port}
    ${before} =    Exit counter    lan_accepted
    ${output} =    In client    nc -z -w 3 ${address} ${port} && echo PORT_OPEN || echo PORT_CLOSED
    Should Contain    ${output}    PORT_CLOSED    ${address}:${port} must be closed
    ${after} =    Exit counter    lan_accepted
    Should Be Equal    ${after}    ${before}

Internet is closed
    Port is open from the pod    ${INTERNET}    443
    ${output} =    In client    ${EXIT_CHECK}
    Should Contain    ${output}    EXIT_CLOSED

Internet is dropped
    [Documentation]    Closed for an account without the right: the policy drops it, no exit rule takes it
    ${before} =    Exit counter    exit_accepted
    Internet is closed
    ${after} =    Exit counter    exit_accepted
    Should Be Equal    ${after}    ${before}

Exit is open
    ${output} =    In client    ${EXIT_CHECK}
    Should Contain    ${output}    EXIT_OPEN

Connect second client
    [Documentation]    A second account, connected beside the kept client, in the container rw-client2
    [Arguments]    ${name}
    Run module action    add-account    {"name": "${name}"}
    Save profile    ${name}
    ${output} =    Execute Command    RW_KEEP_CLIENT=1 RW_CLIENT_NAME=rw-client2 bash /root/vpn-client.sh ${client_image} /root/rw-${name}.ovpn 2>&1
    Should Contain    ${output}    connected

Second client stayed connected
    ${running} =    Execute Command    podman inspect -f '{{.State.Running}}' rw-client2
    Should Be Equal    ${running}    true    the second client stopped
    ${output} =    Execute Command    podman logs rw-client2 2>&1 | grep -c 'Initialization Sequence Completed'
    Should Be Equal As Strings    ${output}    1    the second client connected again

Remove second client
    Execute Command    podman rm -f rw-client2
    Execute Command    api-cli run module/${module_id}/remove-account --data '{"name": "lan2"}'
    Execute Command    rm -f /root/rw-lan2.ovpn

Give lan1 its rights back
    [Timeout]    2 minutes
    Remove kept client
    Remove second client
    Execute Command    api-cli run module/${module_id}/set-account-rights --data '{"name": "lan1", "allow_internet": true, "allow_lan": true}'
    Execute Command    rm -f /root/rw-lan1-gw.ovpn

Node is refused through the LAN
    LAN address is refused    ${NODE_LAN_IP}    22
    LAN address is refused    ${NODE_LAN_IP}    9100

Device answers
    [Documentation]    The client reaches the device through the lan_accepted rule, and the device sees ${source}
    [Arguments]    ${address}    ${unit}    ${source}
    ${before} =    Exit counter    lan_accepted
    ${peers} =    Peers seen by    ${unit}
    ${output} =    In client    nc -z -w 3 ${address} ${DEVICE_PORT} && echo PORT_OPEN || echo PORT_CLOSED
    Should Contain    ${output}    PORT_OPEN    ${address} must answer
    ${after} =    Exit counter    lan_accepted
    Should Be True    ${after} > ${before}    ${address} did not hit the lan_accepted counter
    Wait Until Keyword Succeeds    10s    1s    New peer seen by    ${unit}    ${peers}    ${source}

Peers seen by
    [Arguments]    ${unit}
    ${output} =    Execute Command    journalctl -u ${unit} -o cat | grep '^peer '
    ${peers} =    Evaluate    $output.splitlines()
    RETURN    ${peers}

New peer seen by
    [Arguments]    ${unit}    ${before}    ${source}
    ${peers} =    Peers seen by    ${unit}
    ${new} =    Evaluate    $peers[len($before):]
    Should Not Be Empty    ${new}    the device logged no connection
    Should Be Equal    ${new}[-1]    peer ${source}

Address is in the node set
    [Arguments]    ${address}
    ${output} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server nft list set inet roadwarrior node_addrs
    Should Contain    ${output}    ${address}

Add fake spoke
    [Documentation]    A single node has no other roadwarrior instance: the hub signs for a fake one
    [Arguments]    ${fake_id}    ${uuid}    ${addresses}=${EMPTY}
    ${node_id} =    Module environment    NODE_ID
    ${published} =    Set Variable If    $addresses    OVPN_NODE_ADDRS '${addresses}'    ${EMPTY}
    ${rc} =    Execute Command    redis-cli hset cluster/module_node ${fake_id} ${node_id} && redis-cli hset module/${fake_id}/environment MODULE_UUID ${uuid} NODE_ID ${node_id} ${published}
    ...    return_rc=True    return_stdout=False
    Should Be Equal As Integers    ${rc}    0
    ${csr} =    Execute Command    openssl req -new -newkey ec -pkeyopt ec_paramgen_curve:secp384r1 -nodes -keyout /dev/null -subj /CN=${uuid} 2>/dev/null | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))'
    Run module action    add-spoke    {"module_id": "${fake_id}", "csr": ${csr}}

Remove fake spoke
    [Arguments]    ${fake_id}
    Execute Command    api-cli run module/${module_id}/remove-spoke --data '{"module_id": "${fake_id}"}'
    Execute Command    redis-cli hdel cluster/module_node ${fake_id}; redis-cli del module/${fake_id}/environment

Remove kept client and fake spoke
    [Timeout]    2 minutes
    [Arguments]    ${fake_id}
    Remove kept client
    Remove fake spoke    ${fake_id}

Remove kept client and fake spokes
    [Timeout]    2 minutes
    Remove kept client
    Remove fake spoke    ${ADDR_SPOKE}
    Remove fake spoke    ${MUTE_SPOKE}

Remove kept client and the fake nft
    [Timeout]    2 minutes
    Remove kept client
    Restore the real nft
    Execute Command    rm -f /root/fake-nft.sh
    Execute Command    runagent -m ${module_id} podman exec openvpn-server ovpn-firewall

Hook output for
    [Documentation]    Log lines and options of the connect hook for lan1, run by hand from ${trusted_ip}
    [Arguments]    ${trusted_ip}
    # Without an address the hook gives no right: .250 is out of reach of the clients of the tests
    ${output} =    Execute Command    runagent -m ${module_id} podman exec -e common_name=lan1 -e trusted_ip=${trusted_ip} -e ifconfig_pool_remote_ip=10.66.0.250 openvpn-server sh -c 'f=$(mktemp) && /usr/local/bin/ovpn-connect $f 2>&1 >/dev/null; cat $f; rm -f $f'
    # Proves the hook wrote the options: an empty output would pass any Should Not Contain
    Should Contain    ${output}    push "dhcp-option DNS
    RETURN    ${output}

Remove kept client and close SSH
    [Timeout]    2 minutes
    Remove kept client
    Save LAN settings    ["${LAN}"]    false

Start the UDP stream
    [Documentation]    The device streams to the kept client for 2 minutes, through the replies of one flow the client opened
    ${rc} =    Execute Command    systemd-run --unit rwci-udp141 --collect -p NetworkNamespacePath=/run/netns/rwlan141 python3 /root/rw-udp-stream.py device ${STREAM_PORT} 120 && podman cp /root/rw-udp-stream.py rw-client:/tmp/udp-stream.py && podman exec -d rw-client python3 /tmp/udp-stream.py client ${DEVICE} ${STREAM_PORT} /tmp/stream
    ...    return_rc=True    return_stdout=False
    Should Be Equal As Integers    ${rc}    0
    # The control: the stream arrives and keeps arriving before the change
    ${arrives} =    Run Keyword And Return Status    Wait Until Keyword Succeeds    20s    1s    UDP stream received more than    0
    IF    not ${arrives}    Fail with the journal of    rwci-udp141    the stream of the device never reached the client
    ${count} =    UDP datagrams received
    Wait Until Keyword Succeeds    5s    1s    UDP stream received more than    ${count}

UDP datagrams received
    ${output} =    In client    cat /tmp/stream 2>/dev/null | wc -l
    ${count} =    Convert To Integer    ${output.strip()}
    RETURN    ${count}

UDP stream received more than
    [Arguments]    ${count}
    ${now} =    UDP datagrams received
    Should Be True    ${now} > ${count}    no new datagram of the stream

UDP stream stopped
    [Documentation]    The device still sends, and no datagram reaches the client during 3 seconds, 15 at its rate
    ${active} =    Execute Command    systemctl is-active rwci-udp141
    Should Be Equal    ${active}    active    the device stopped sending: the check would prove nothing
    ${before} =    UDP datagrams received
    Sleep    3s
    ${after} =    UDP datagrams received
    Should Be Equal    ${after}    ${before}    the stream of the device goes on after the change
    ${active} =    Execute Command    systemctl is-active rwci-udp141
    Should Be Equal    ${active}    active    the device stopped sending: the check would prove nothing

Remove kept client and the UDP stream
    [Timeout]    2 minutes
    Remove kept client
    Execute Command    systemctl stop rwci-udp141

Remove the client of the case
    [Timeout]    1 minute
    Remove kept client

Restore the LAN of the case
    [Timeout]    2 minutes
    Save LAN settings    ["${LAN}"]    false

Open the LAN again and remove kept client
    [Timeout]    2 minutes
    # A call without lan_access keeps it off: the next cases would open nothing
    Save LAN settings    ["${LAN}"]    false    lan_access=true
    Remove kept client

Open the LAN again and remove the fake nft
    [Timeout]    2 minutes
    # The real nft first: the save that turns the access on must load its rules
    Restore the real nft
    Save LAN settings    ["${LAN}"]    false    lan_access=true
    Remove kept client and the fake nft

Networks of the node are offered
    [Documentation]    No network the save refuses, and the network of the main card when the save takes it
    [Arguments]    ${networks}
    ${cluster_net} =    Execute Command    redis-cli get cluster/network
    Should Not Be Empty    ${cluster_net}
    ${root_bridges} =    Subnets of the podman networks    ${EMPTY}
    ${module_bridges} =    Subnets of the podman networks    runagent -m ${module_id}
    ${bridges} =    Set Variable    ${root_bridges} ${module_bridges}
    # IPv6 subnets of the bridges cannot overlap an IPv4 list
    ${refused} =    Evaluate    [ipaddress.ip_network(n) for n in [$LAN, $OTHER_LAN, "10.66.0.0/23", $cluster_net] + $bridges.split() if ipaddress.ip_network(n).version == 4]    modules=ipaddress
    # A comprehension cannot see the Robot variables: they come in as arguments of a lambda
    ${overlaps} =    Evaluate    (lambda nets, refused: [n for n in nets if any(ipaddress.ip_network(n).overlaps(r) for r in refused)])($networks, $refused)    modules=ipaddress
    Should Be Empty    ${overlaps}    the node offers ${overlaps}, which the save refuses
    ${addresses} =    Execute Command    dev=$(ip -4 route show default | grep -o 'dev [^ ]*' | head -1 | cut -d' ' -f2) && ip -4 -o addr show dev "$dev" | awk '{print $4}'
    # The main network holds the address of the node: the card may carry a private network of the provider too
    ${main} =    Evaluate    (lambda ip, addresses: next((i.network for i in addresses if str(i.ip) == ip), None))($node_ip, [ipaddress.ip_interface(a) for a in $addresses.split()])    modules=ipaddress
    Should Not Be Equal    ${main}    ${NONE}    no address ${node_ip} on the card of the default route: ${addresses}
    ${expected} =    Evaluate    (lambda main, refused: main.prefixlen < 32 and any(main.subnet_of(ipaddress.ip_network(p)) for p in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")) and not any(main.overlaps(r) for r in refused))($main, $refused)    modules=ipaddress
    IF    ${expected}
        Should Contain    ${networks}    ${{ str($main) }}    the network of the main card is not offered
    ELSE
        Log    the main network ${main} is public or refused: nothing proves that the node network is offered    WARN
    END

Subnets of the podman networks
    [Documentation]    Subnets of the podman networks of root, or of the module with ${prefix} set to its runagent
    [Arguments]    ${prefix}
    ${output}  ${rc} =    Execute Command    ${prefix} podman network ls -q | xargs -r ${prefix} podman network inspect --format '{{range .Subnets}}{{.Subnet}} {{end}}'
    ...    return_rc=True
    Should Be Equal As Integers    ${rc}    0    podman network inspect failed: ${output}
    # The default podman network always exists: an empty result would hide a failed read
    Should Match Regexp    ${output}    [0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+/[0-9]+    no IPv4 podman network found ${prefix}
    RETURN    ${output}

LAN route is not pushed to a new session
    [Documentation]    The connect hook reads push.json again at each session: it shows what the next client gets
    ${output} =    Hook output for    ${INTERNET}
    Should Not Contain    ${output}    push "${LAN_ROUTE}"
