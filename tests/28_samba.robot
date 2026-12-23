*** Settings ***
Documentation    A Samba DC on the main address of the hub node, shared to the users.
...              A fake DC stands for it: the bug is in the routes of the pod, not in Samba.
Resource    roadwarrior.resource
Suite Setup       Start the fake DC
Suite Teardown    Clean up the DC test
# A lost SSH connection must fail the case, not hold the CI: the teardowns have timeouts of their own
Test Timeout      8 minutes

*** Variables ***
# Not a real module: only the keys the hub reads to find a DC on its node
${DC_ID}            samba998
${DC_REALM}         RWDC.TEST
${DC_NAME}          dc.rwdc.test
# The fake DNS answers this address, nothing is ever reached there
${DC_ANSWER}        192.0.2.53
${OTHER_DC_NET}     192.168.143.0/24
${OTHER_DC_IP}      192.168.143.10
${ACCOUNT}          dc1
${HUB_VPN_IP}       10.66.0.1
${INTERNET}         1.1.1.1
${OFFICE_IP}        172.31.9.9
${gateway}          ${EMPTY}

*** Test Cases ***
Check if one save shares the DC on the main address
    # Read once right after each save, no retry: a retry would hide a save that shares the DC late
    Save sharing    true
    DC is shared    ${node_ip}
    Save sharing    false
    DC is not shared    ${node_ip}
    Save sharing    true
    DC is shared    ${node_ip}

Check if the hook pushes the DC route only to a user outside the office
    ${route} =    Set Variable    push "route ${node_ip} 255.255.255.255"
    FOR    ${full_tunnel}    IN    false    true
        Save DC settings    full_tunnel=${full_tunnel}
        ${output} =    Hook output for    ${INTERNET}
        Should Contain    ${output}    ${route}    full_tunnel ${full_tunnel}: a public user must get the DC route
        # Server and DC share the address: this route would take the server into the tunnel
        ${output} =    Hook output for    ${OFFICE_IP}
        Should Not Contain    ${output}    ${route}    full_tunnel ${full_tunnel}: a user at the office must not get the DC route
    END
    [Teardown]    Restore the settings of the case

Check if a user outside the office reaches the DC on the main address
    Save DC settings
    Connect outside client
    DC sees the VPN address    ${node_ip}    rwci-dc
    ${output} =    In client    nslookup -type=a ${DC_NAME} ${HUB_VPN_IP}
    Should Contain    ${output}    ${DC_ANSWER}    the realm does not resolve through the hub: ${output}
    [Teardown]    Remove the client of the case

Check if the other ports of the DC address stay closed
    Save DC settings
    Connect outside client
    DC sees the VPN address    ${node_ip}    rwci-dc
    Other ports of the DC are closed
    [Teardown]    Remove the client of the case

Check the same with the full tunnel on and the DC in the LAN networks
    Save DC settings    full_tunnel=true    lan_networks=["${node_ip}/32"]
    Wait Until Keyword Succeeds    30s    2s    LAN state is    open
    Connect outside client
    DC sees the VPN address    ${node_ip}    rwci-dc
    Other ports of the DC are closed
    [Teardown]    Restore the settings of the case

Check if a user at the office keeps the tunnel and reaches the DC on the LAN
    FOR    ${full_tunnel}    IN    false    true
        Save DC settings    full_tunnel=${full_tunnel}
        # The profile names the main address of the node: the server address is the DC address
        Connect kept client    ${ACCOUNT}
        ${output} =    In client    ping -c 3 -W 2 -I tun0 ${HUB_VPN_IP} >/dev/null && echo PING_OK || echo PING_LOST
        Should Contain    ${output}    PING_OK    full_tunnel ${full_tunnel}: the hub does not answer through the tunnel
        ${peer} =    New peer of the DC    ${node_ip}    rwci-dc
        Should Not Match Regexp    ${peer}    ^peer 10\\.66\\.    full_tunnel ${full_tunnel}: the office user must reach the DC on the LAN, not through the tunnel
        Client stayed connected
        Remove kept client
    END
    [Teardown]    Restore the settings of the case

Check if the DC closes while the link is down and answers after a restart of the pod
    Save DC settings
    Connect outside client
    DC sees the VPN address    ${node_ip}    rwci-dc
    Execute Command    runagent -m ${module_id} systemctl --user stop openvpn-s2s
    FOR    ${port}    IN    445    22
        Port answers from the node    ${node_ip}    ${port}
        ${output} =    In client    nc -z -w 3 ${node_ip} ${port} && echo PORT_OPEN || echo PORT_CLOSED
        Should Contain    ${output}    PORT_CLOSED    ${node_ip}:${port} must close while the link is down
    END
    Execute Command    runagent -m ${module_id} systemctl --user start openvpn-s2s
    Wait Until Keyword Succeeds    60s    3s    Link of the hub node since
    Wait Until Keyword Succeeds    30s    3s    DC sees the VPN address    ${node_ip}    rwci-dc
    # The kept client may or may not come back after the pod restarts: a new one proves the start
    Remove kept client
    Execute Command    runagent -m ${module_id} systemctl --user restart openvpn-hub
    Wait Until Keyword Succeeds    90s    3s    Hub units are active
    Wait Until Keyword Succeeds    60s    3s    Link of the hub node since
    Wait Until Keyword Succeeds    30s    3s    DC rules are loaded    ${node_ip}
    Connect outside client
    Wait Until Keyword Succeeds    30s    3s    DC sees the VPN address    ${node_ip}    rwci-dc
    [Teardown]    Start the hub and remove the client

Check if a DC on another card keeps the default rules and sees the VPN address
    The node does not use    ${OTHER_DC_NET}
    ${rc} =    Execute Command    ip link add rwcidc type dummy && ip addr add ${OTHER_DC_IP}/24 dev rwcidc && ip link set rwcidc up
    ...    return_rc=True    return_stdout=False
    Should Be Equal As Integers    ${rc}    0
    # pasta copies the addresses when the pod starts: the card must exist by then
    Execute Command    runagent -m ${module_id} systemctl --user restart openvpn-hub
    Wait Until Keyword Succeeds    90s    3s    Hub units are active
    ${output} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server ip -4 -o addr show
    Should Contain    ${output}    ${node_ip}    cannot read the addresses of the pod: ${output}
    Should Not Contain    ${output}    ${OTHER_DC_IP}    the pod holds the address of the other card
    Start a fake DC    rwci-dc-other    ${OTHER_DC_IP}
    Set DC address    ${OTHER_DC_IP}
    Save DC settings
    Pod rules are the default
    Connect kept client    ${ACCOUNT}
    ${pushed} =    Pushed options
    Should Contain    ${pushed}    route ${OTHER_DC_IP} 255.255.255.255
    DC sees the VPN address    ${OTHER_DC_IP}    rwci-dc-other
    [Teardown]    Remove the client of the case

*** Keywords ***
Start the fake DC
    [Timeout]    3 minutes
    # A comprehension cannot see the Robot variables: they come in as arguments of a lambda
    ${private} =    Evaluate    (lambda ip: any(ip in ipaddress.ip_network(n) for n in ("10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16")))(ipaddress.ip_address($node_ip))    modules=ipaddress
    Skip If    not ${private}    the main address of the node, ${node_ip}, is public: Samba accepts only a private address, so no DC can run there
    Port is free on the DC address    tcp    445
    Port is free on the DC address    udp    53
    Put File    ${CURDIR}/fake-dc.py    /root/rw-fake-dc.py
    Put File    ${CURDIR}/lan-listener.py    /root/rw-dc-listener.py
    Start a fake DC    rwci-dc    ${node_ip}
    # The control of port 9100 needs a listener on the DC address: the node may run none
    ${started} =    Execute Command    if timeout 3 bash -c '</dev/tcp/${node_ip}/9100' 2>/dev/null; then echo no; else systemd-run --unit rwci-dc9100 --collect python3 /root/rw-dc-listener.py 9100 ${node_ip} >/dev/null 2>&1 && echo yes; fi
    Should Be True    $started in ("yes", "no")    the listener of port 9100 did not start
    Wait Until Keyword Succeeds    10s    1s    Port answers from the node    ${node_ip}    9100
    ${node_id} =    Module environment    NODE_ID
    ${rc} =    Execute Command    redis-cli hset module/${DC_ID}/environment NODE_ID ${node_id} REALM ${DC_REALM} IPADDRESS ${node_ip} && redis-cli sadd module/${DC_ID}/flags account_provider
    ...    return_rc=True    return_stdout=False
    Should Be Equal As Integers    ${rc}    0
    Run module action    add-account    {"name": "${ACCOUNT}"}
    Save profile    ${ACCOUNT}
    # A user outside: the gateway of the podman network as server, so the server address is not the DC address
    ${gw} =    Execute Command    podman network inspect podman --format '{{range .Subnets}}{{.Gateway}}{{end}}'
    Should Match Regexp    ${gw}    ^[0-9]+\\.[0-9]+\\.[0-9]+\\.[0-9]+$    no IPv4 gateway on the podman network: ${gw}
    Set Suite Variable    ${gateway}    ${gw}
    ${count} =    Execute Command    sed -E 's/^remote [^ ]+ /remote ${gw} /' /root/rw-${ACCOUNT}.ovpn > /root/rw-${ACCOUNT}-out.ovpn && grep -c '^remote ${gw} ' /root/rw-${ACCOUNT}-out.ovpn
    Should Be Equal    ${count}    1    the outside profile has no remote line on ${gw}
    # The office case needs a container that reaches the DC without the VPN
    ${output} =    Execute Command    podman run --rm --entrypoint nc ${client_image} -z -w 3 ${node_ip} 445 && echo PORT_OPEN || echo PORT_CLOSED
    Should Contain    ${output}    PORT_OPEN    a container of the node does not reach ${node_ip}:445 without the VPN: the office case would prove nothing

Port is free on the DC address
    [Arguments]    ${proto}    ${port}
    ${flag} =    Set Variable If    '${proto}' == 'tcp'    -Hltn    -Hlun
    ${output} =    Execute Command    ss ${flag} 'sport = :${port}' | awk '{print $4}'
    # A wildcard listener holds the port on every address, the DC address included
    ${taken} =    Evaluate    [a for a in $output.split() if a.rsplit(":", 1)[0].split("%")[0].strip("[]") in ($node_ip, "0.0.0.0", "*", "::")]
    # A failure, not a skip: a skip would turn every check of the suite green
    Should Be Empty    ${taken}    ${port}/${proto} is already taken on ${node_ip} (${taken}): the fake DC cannot listen there. Free the port on the CI node or change the test.

Start a fake DC
    [Arguments]    ${unit}    ${address}
    ${rc} =    Execute Command    systemd-run --unit ${unit} --collect python3 /root/rw-fake-dc.py ${address} ${DC_ANSWER}
    ...    return_rc=True    return_stdout=False
    Should Be Equal As Integers    ${rc}    0
    ${answers} =    Run Keyword And Return Status    Wait Until Keyword Succeeds    10s    1s    Port answers from the node    ${address}    445
    IF    not ${answers}
        ${journal} =    Execute Command    systemctl is-active ${unit}; journalctl -u ${unit} --no-pager -n 30 -o short-iso 2>&1
        Fail    ${address}:445 does not answer from the node. State and journal of ${unit}:\n${journal}
    END

Set DC address
    [Arguments]    ${address}
    ${rc} =    Execute Command    redis-cli hset module/${DC_ID}/environment IPADDRESS ${address}
    ...    return_rc=True    return_stdout=False
    Should Be Equal As Integers    ${rc}    0

Clean up the DC test
    [Timeout]    5 minutes
    Remove kept client
    Execute Command    runagent -m ${module_id} systemctl --user start openvpn-hub openvpn-hub-server openvpn-hub-dns openvpn-s2s
    Execute Command    systemctl stop rwci-dc rwci-dc-other rwci-dc9100
    Execute Command    redis-cli del module/${DC_ID}/environment module/${DC_ID}/flags
    Execute Command    ip link del rwcidc
    Execute Command    rm -f /root/rw-fake-dc.py /root/rw-dc-listener.py /root/rw-${ACCOUNT}.ovpn /root/rw-${ACCOUNT}-out.ovpn
    Execute Command    api-cli run module/${module_id}/remove-account --data '{"name": "${ACCOUNT}"}'
    ${config} =    Configuration    certificate
    Execute Command    api-cli run module/${module_id}/configure-module --data '${config}'
    Nothing of the DC test is left

Nothing of the DC test is left
    Pod rules are the default
    ${output} =    Execute Command    systemctl list-units --all --no-legend 'rwci-dc*' | grep -c .; ip -o link show rwcidc 2>/dev/null | grep -c .; redis-cli exists module/${DC_ID}/environment module/${DC_ID}/flags; ls /root/rw-fake-dc.py /root/rw-dc-listener.py /root/rw-${ACCOUNT}.ovpn /root/rw-${ACCOUNT}-out.ovpn 2>/dev/null | grep -c .
    Should Be Equal    ${output}    0\n0\n0\n0    a unit, the dummy link, a Redis key or a file of the test is left
    ${accounts} =    Run module action    list-accounts
    Should Not Contain    ${accounts}    "${ACCOUNT}"
    ${push} =    Push file
    Should Not Contain    ${push}[routes]    ${node_ip}/255.255.255.255
    Should Not Contain    ${push}[domains]    rwdc.test
    ${config} =    Run task    module/${module_id}/get-configuration    {}
    Should Be Equal    ${config}[expose_samba]    ${FALSE}
    Should Be Equal    ${config}[full_tunnel]    ${FALSE}
    Should Be Empty    ${config}[lan_networks]

Save sharing
    [Documentation]    One save, without waiting for the server: the files are read right after the action
    [Arguments]    ${expose_samba}
    ${config} =    Configuration    certificate    expose_samba=${expose_samba}
    Run module action    configure-module    ${config}

Save DC settings
    [Arguments]    ${full_tunnel}=false    ${lan_networks}=[]
    ${config} =    Configuration    certificate    full_tunnel=${full_tunnel}    lan_networks=${lan_networks}    expose_samba=true
    Run module action    configure-module    ${config}
    Wait Until Keyword Succeeds    60s    3s    Server is running
    # A save may restart the pod or the link: until the link is back, the DC answers unreachable
    Wait Until Keyword Succeeds    60s    3s    Link of the hub node since

Push file
    ${output} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server cat /run/ovpn/push.json
    ${push} =    Evaluate    json.loads($output)    modules=json
    RETURN    ${push}

Pod rules
    ${output} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server ip rule
    Should Contain    ${output}    lookup main    cannot read the ip rules of the pod: ${output}
    RETURN    ${output}

DC is shared
    [Arguments]    ${address}
    ${push} =    Push file
    Should Contain    ${push}[routes]    ${address}/255.255.255.255    push.json has no route to the DC after the save
    Should Contain    ${push}[domains]    rwdc.test    push.json has no realm after the save
    ${s2s} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server cat /run/ovpn/s2s.env
    Should Contain    ${s2s}    ${address}/255.255.255.255    s2s.env has no link route to the DC after the save
    DC rules are loaded    ${address}

DC rules are loaded
    [Arguments]    ${address}
    ${rules} =    Pod rules
    ${ip} =    Regexp Escape    ${address}
    Should Match Regexp    ${rules}    (?m)^50:\\s+from all to ${ip} iif tunrw lookup main\\b
    Should Match Regexp    ${rules}    (?m)^51:\\s+from all to ${ip} iif lo lookup main\\b
    Should Match Regexp    ${rules}    (?m)^52:\\s+from all to ${ip} iif tunrw unreachable
    Should Match Regexp    ${rules}    (?m)^100:\\s+from all lookup local$
    # The local table must come after the DC rules, or the pod keeps the DC address for itself
    Should Not Match Regexp    ${rules}    (?m)^0:

DC is not shared
    [Arguments]    ${address}
    ${push} =    Push file
    Should Not Contain    ${push}[routes]    ${address}/255.255.255.255
    Should Not Contain    ${push}[domains]    rwdc.test
    ${s2s} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server cat /run/ovpn/s2s.env
    Should Not Contain    ${s2s}    ${address}/255.255.255.255
    Pod rules are the default

Pod rules are the default
    ${rules} =    Pod rules
    ${rules} =    Evaluate    [" ".join(line.split()) for line in $rules.splitlines()]
    Should Be Equal    ${rules}    ${{ ["0: from all lookup local", "32766: from all lookup main", "32767: from all lookup default"] }}

Hub units are active
    ${output} =    Execute Command    runagent -m ${module_id} systemctl --user is-active openvpn-hub openvpn-hub-server openvpn-hub-dns openvpn-s2s
    Should Be Equal    ${output}    active\nactive\nactive\nactive

LAN state is
    [Arguments]    ${state}
    ${config} =    Run task    module/${module_id}/get-configuration    {}
    Should Be Equal    ${config}[lan_state]    ${state}
    RETURN    ${config}

Hook output for
    [Documentation]    Options of the connect hook for the account of the test, run by hand from ${trusted_ip}
    [Arguments]    ${trusted_ip}
    # Without an address the hook gives no right: .250 is out of reach of the clients of the tests
    ${output} =    Execute Command    runagent -m ${module_id} podman exec -e common_name=${ACCOUNT} -e trusted_ip=${trusted_ip} -e ifconfig_pool_remote_ip=10.66.0.250 openvpn-server sh -c 'f=$(mktemp) && /usr/local/bin/ovpn-connect $f 2>&1 >/dev/null; cat $f; rm -f $f'
    # Proves the hook wrote the options: an empty output would pass any Should Not Contain
    Should Contain    ${output}    push "dhcp-option DNS
    RETURN    ${output}

Connect outside client
    [Documentation]    The hook sees a private address and skips the DC route: the client adds it itself
    ${output} =    Execute Command    RW_KEEP_CLIENT=1 bash /root/vpn-client.sh ${client_image} /root/rw-${ACCOUNT}-out.ovpn 2>&1
    Should Contain    ${output}    connected    the server does not answer on ${gateway}, the address of the outside profile: ${output}
    ${output} =    In client    ip route replace ${node_ip}/32 dev tun0 && echo ROUTE_OK
    Should Contain    ${output}    ROUTE_OK    cannot route the DC into the tunnel: ${output}

Port answers from the node
    [Documentation]    The control of a closed port: without it the refusal would prove nothing
    [Arguments]    ${address}    ${port}
    ${rc} =    Execute Command    timeout 3 bash -c '</dev/tcp/${address}/${port}'    return_rc=True    return_stdout=False
    Should Be Equal As Integers    ${rc}    0    ${address}:${port} is closed even from the node

Other ports of the DC are closed
    [Documentation]    Run just after 445 answered to the same client
    FOR    ${port}    IN    22    80    443    9100
        Port answers from the node    ${node_ip}    ${port}
        ${output} =    In client    nc -z -w 3 ${node_ip} ${port} && echo PORT_OPEN || echo PORT_CLOSED
        Should Contain    ${output}    PORT_CLOSED    ${node_ip}:${port} must stay closed to the users
    END

Peers seen by
    [Arguments]    ${unit}
    ${output} =    Execute Command    journalctl -u ${unit} -o cat | grep '^peer '
    ${peers} =    Evaluate    $output.splitlines()
    RETURN    ${peers}

New peer seen by
    [Arguments]    ${unit}    ${before}
    ${peers} =    Peers seen by    ${unit}
    ${new} =    Evaluate    $peers[len($before):]
    Should Not Be Empty    ${new}    the DC logged no connection
    RETURN    ${new}[-1]

New peer of the DC
    [Documentation]    The kept client opens 445 of the DC, and the line the DC logged for it
    [Arguments]    ${address}    ${unit}
    ${peers} =    Peers seen by    ${unit}
    ${output} =    In client    nc -z -w 3 ${address} 445 && echo PORT_OPEN || echo PORT_CLOSED
    Should Contain    ${output}    PORT_OPEN    ${address}:445 must answer
    ${peer} =    Wait Until Keyword Succeeds    10s    1s    New peer seen by    ${unit}    ${peers}
    RETURN    ${peer}

DC sees the VPN address
    [Arguments]    ${address}    ${unit}
    ${vpn} =    VPN address of the client
    ${peer} =    New peer of the DC    ${address}    ${unit}
    Should Be Equal    ${peer}    peer ${vpn}    the DC must see the VPN address of the user

The node does not use
    [Arguments]    ${network}
    ${used} =    Execute Command    ip -4 -o addr show | awk '{print $4}'; ip -4 route show table all | awk '{print ($1 ~ /^[0-9]/) ? $1 : $2}'
    # A comprehension cannot see the Robot variables: they come in as arguments of a lambda
    ${overlaps} =    Evaluate    (lambda used, net: sorted({n for n in used if re.match(r"[0-9.]+(/[0-9]+)?$", n) and ipaddress.ip_network(n, strict=False).overlaps(net)}))($used.split(), ipaddress.ip_network($network))    modules=ipaddress,re
    Should Be Empty    ${overlaps}    the node already uses ${overlaps}, inside ${network}: the DC of another card needs a free network

Remove the client of the case
    [Timeout]    1 minute
    Remove kept client

Restore the settings of the case
    [Timeout]    2 minutes
    Remove kept client
    Save DC settings

Start the hub and remove the client
    [Timeout]    3 minutes
    Remove kept client
    Execute Command    runagent -m ${module_id} systemctl --user start openvpn-hub openvpn-hub-server openvpn-hub-dns openvpn-s2s
    Wait Until Keyword Succeeds    90s    3s    Hub units are active
