*** Settings ***
Library    SSHLibrary
Library    String

*** Variables ***
${ADMIN_USER}       admin
${ADMIN_PASSWORD}    Nethesis,1234
${USER_PASSWORD}    Nethesis,1234
${module_id}        ${EMPTY}
${ldap_id}          ${EMPTY}
${node_ip}          ${EMPTY}
${client_image}     ${EMPTY}
${SCENARIO}         install
${tun}              ${EMPTY}
${FAR_END}          2099-01-01T00:00:00Z
${PQ_LINE}          tls-groups X25519MLKEM768

*** Keywords ***
Enable the stephdl forge
    # The module is published there, not in the default NS8 repositories
    ${rc} =    Execute Command
    ...    api-cli run add-repository --data '{"name":"stephdl","url":"https://forge.de-labrusse.fr/ns8/updates/","status":true}'
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0

Login to cluster-admin
    New Page    https://${NODE_ADDR}/cluster-admin/
    Fill Text    text="Username"    ${ADMIN_USER}
    Click    button >> text="Continue"
    Fill Text    text="Password"    ${ADMIN_PASSWORD}
    Click    button >> text="Log in"
    Wait For Elements State    css=#main-content    visible    timeout=10s

Run module action
    [Arguments]    ${action}    ${data}={}
    ${output}  ${rc} =    Execute Command    api-cli run module/${module_id}/${action} --data '${data}'
    ...    return_rc=True
    Should Be Equal As Integers    ${rc}  0    ${action} failed: ${output}
    RETURN    ${output}

Validation error of
    [Arguments]    ${action}    ${data}
    ${output}  ${rc} =    Execute Command    api-cli run module/${module_id}/${action} --data '${data}'
    ...    return_rc=True
    Should Not Be Equal As Integers    ${rc}  0    ${action} should fail
    ${error} =    Execute Command    echo '${output}' | python3 -c 'import json,sys; print(json.load(sys.stdin)[0]["error"])'
    RETURN    ${error}

Configuration
    [Documentation]    ${lan_networks} is a JSON list, or ${NONE} to leave the field out. ${lan_access} is true or false, empty to leave the field out. ${require_post_quantum} as ${lan_access}
    [Arguments]    ${auth_mode}    ${user_domain}=    ${expose_ssh}=false    ${full_tunnel}=false    ${lan_networks}=[]    ${lan_access}=${EMPTY}    ${expose_samba}=false    ${require_post_quantum}=${EMPTY}
    ${config} =    Set Variable    {"host": "${node_ip}", "port": 11950, "network": "10.66.0.0/24", "auth_mode": "${auth_mode}", "user_domain": "${user_domain}", "totp_required": false, "expose_samba": ${expose_samba}, "expose_ssh": ${expose_ssh}, "full_tunnel": ${full_tunnel}
    IF    $lan_networks is not None
        ${config} =    Set Variable    ${config}, "lan_networks": ${lan_networks}
    END
    IF    $lan_access
        ${config} =    Set Variable    ${config}, "lan_access": ${lan_access}
    END
    IF    $require_post_quantum
        ${config} =    Set Variable    ${config}, "require_post_quantum": ${require_post_quantum}
    END
    RETURN    ${config}}

Save profile
    [Arguments]    ${name}
    ${rc} =    Execute Command    api-cli run module/${module_id}/download-client-config --data '{"name": "${name}"}' | python3 -c 'import json,sys; open("/root/rw-${name}.ovpn","w").write(json.load(sys.stdin)["profile"])'
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0

Run task
    [Arguments]    ${action}    ${input}
    ${stdout}    ${stderr}    ${rc} =    Execute Command    api-cli run ${action} --data '${input}'
    ...    return_stdout=True    return_stderr=True    return_rc=True
    Should Be Equal As Integers    ${rc}    0    ${action} failed: ${stderr}
    IF    len($stdout) > 0
        ${response} =    Evaluate    json.loads($stdout)    modules=json
    ELSE
        ${response} =    Set Variable    ${stdout}
    END
    RETURN    ${response}

Fingerprint
    [Documentation]    SHA-256 fingerprint of a certificate in the PKI of the module
    [Arguments]    ${file}
    ${output} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server openssl x509 -in /etc/openvpn/pki/${file} -noout -fingerprint -sha256
    Should Contain    ${output}    Fingerprint
    RETURN    ${output}

Server is running
    ${output} =    Execute Command    runagent -m ${module_id} systemctl --user is-active openvpn-hub-server
    Should Be Equal    ${output}    active

Module environment
    [Arguments]    ${name}
    ${output} =    Execute Command    runagent -m ${module_id} printenv ${name}
    RETURN    ${output.strip()}

Client is connected
    ${output} =    Execute Command    podman logs rw-client 2>&1 | grep -c 'Initialization Sequence Completed'
    Should Not Be Equal As Strings    ${output}    0

Client stopped on halt
    ${output} =    Execute Command    podman logs rw-client 2>&1 | grep -c server-pushed-halt; podman rm -f rw-client >/dev/null 2>&1
    Should Be Equal As Strings    ${output}    1

Connect client
    [Documentation]    ${args} is one shell string: the credentials, then "--" and the command run in the client
    [Arguments]    ${profile}    ${args}=${EMPTY}
    ${output}  ${rc} =    Execute Command    bash /root/vpn-client.sh ${client_image} /root/rw-${profile}.ovpn ${args} 2>&1
    ...    return_rc=True
    RETURN    ${output}

Link of the hub node since
    ${spokes} =    Run module action    list-spokes
    ${spokes} =    Evaluate    json.loads($spokes)    modules=json
    Should Be True    ${spokes}[0][connected]
    RETURN    ${spokes}[0][connected_since]

Connect kept client
    [Documentation]    The client stays up after the call, for the next cases to run commands in it. ${args} as in Connect client.
    [Arguments]    ${profile}    ${args}=${EMPTY}
    ${output} =    Execute Command    RW_KEEP_CLIENT=1 bash /root/vpn-client.sh ${client_image} /root/rw-${profile}.ovpn ${args} 2>&1
    Should Contain    ${output}    connected

In client
    [Documentation]    Run a shell command in the kept client. The command must not hold a single quote.
    [Arguments]    ${command}
    ${output} =    Execute Command    podman exec rw-client sh -c '${command}' 2>&1
    RETURN    ${output}

Remove kept client
    Execute Command    podman rm -f rw-client

Client stayed connected
    ${running} =    Execute Command    podman inspect -f '{{.State.Running}}' rw-client
    Should Be Equal    ${running}    true    the client stopped
    ${output} =    Execute Command    podman logs rw-client 2>&1 | grep -c 'Initialization Sequence Completed'
    Should Be Equal As Strings    ${output}    1    the client connected again

Pushed options
    [Documentation]    Sorted routes, DNS and IPv6 options the server pushed to the kept client
    ${log} =    Execute Command    podman logs rw-client 2>&1 | grep -o "PUSH_REPLY,[^']*"
    Should Not Be Empty    ${log}    no PUSH_REPLY in the client log
    ${options} =    Evaluate
    ...    sorted({o.strip() for o in $log.replace(chr(10), ",").split(",") if re.match(r"(route |dhcp-option |dns |redirect-gateway|block-outside-dns|ifconfig-ipv6 |block-ipv6)", o.strip())})
    ...    modules=re
    RETURN    ${options}

Exit counter
    [Arguments]    ${name}
    ${output} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server nft list counter inet roadwarrior ${name} | grep -o 'packets [0-9]*' | cut -d' ' -f2
    Should Match Regexp    ${output}    ^[0-9]+$    counter ${name} not found
    ${value} =    Convert To Integer    ${output}
    RETURN    ${value}

Start id of the user server
    ${output} =    Execute Command    runagent -m ${module_id} systemctl --user show -p InvocationID --value openvpn-hub-server
    Should Not Be Empty    ${output}
    RETURN    ${output}

Starts of the user server since
    [Documentation]    How many times the user manager of the module started the user server since ${since}, in seconds of the node clock
    [Arguments]    ${since}
    ${output} =    Execute Command    journalctl --since @${since} _UID=$(id -u ${module_id}) USER_UNIT=openvpn-hub-server.service -o cat | grep -c '^Started'
    ${count} =    Convert To Integer    ${output}
    RETURN    ${count}

Node time
    ${output} =    Execute Command    date +%s
    RETURN    ${output}

VPN address of the client
    ${output} =    Execute Command    podman exec rw-client ip -4 -o addr show dev tun0 | grep -o 'inet [0-9.]*' | cut -d' ' -f2
    Should Match Regexp    ${output}    ^10\\.66\\.0\\.[0-9]+$    the client has no VPN address on tun0
    RETURN    ${output}

Saved address of
    [Documentation]    Line of an account in the address file of the user server, empty if none
    [Arguments]    ${name}
    ${output} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server grep '^${name},' /etc/openvpn/ipp.txt
    RETURN    ${output}

Address is saved
    [Arguments]    ${name}    ${address}
    ${output} =    Saved address of    ${name}
    Should Be True    $output.split(",")[:2] == [$name, $address]    ${name} is not saved with ${address}: ${output}

Address is refused
    [Arguments]    ${address}    ${port}
    ${before} =    Exit counter    exit_blocked
    ${output} =    In client    nc -z -w 3 ${address} ${port} && echo PORT_OPEN || echo PORT_CLOSED
    Should Contain    ${output}    PORT_CLOSED    ${address}:${port} must be refused
    ${after} =    Exit counter    exit_blocked
    Should Be True    ${after} > ${before}    ${address} did not hit the exit_blocked counter

Traefik logged a VPN address
    [Arguments]    ${marker}
    ${output} =    Execute Command    journalctl --since -2min -o cat | grep -F '/${marker}'
    Should Match Regexp    ${output}    (?m)^10\\.66\\.0\\.[0-9]+\\s

Restore the real nft
    Execute Command    runagent -m ${module_id} podman exec openvpn-server sh -c 'nft=$(command -v nft) && rm -f $nft.refuse && if [ -e $nft.real ]; then mv -f $nft.real $nft; fi'

End time in
    [Documentation]    UTC end time ${seconds} ahead of the node clock, in the format of expires_at
    [Arguments]    ${seconds}
    ${output} =    Execute Command    date -u -d "+${seconds} seconds" +%Y-%m-%dT%H:%M:%SZ
    Should Match Regexp    ${output}    ^[0-9-]+T[0-9:]+Z$
    RETURN    ${output}

Seconds of
    [Arguments]    ${time}
    ${output} =    Execute Command    date -u -d ${time} +%s
    ${value} =    Convert To Integer    ${output}
    RETURN    ${value}

Account in list
    [Arguments]    ${name}
    ${output} =    Run module action    list-accounts
    ${accounts} =    Evaluate    {a["name"]: a for a in json.loads($output)}    modules=json
    Should Be True    $name in $accounts    ${name} is not in the accounts
    RETURN    ${accounts}[${name}]

Set end date
    [Arguments]    ${name}    ${expires_at}
    Run module action    set-account-expiry    {"name": "${name}", "expires_at": "${expires_at}"}

Account is expired
    [Arguments]    ${name}
    ${account} =    Account in list    ${name}
    Should Be True    ${account}[expired]    ${name} is not expired

Save profile with a short ping
    [Documentation]    Copy of the saved profile that drops a dead session after 14 seconds, not the pushed 60. The server pings every 10.
    [Arguments]    ${name}
    ${rc} =    Execute Command    { cat /root/rw-${name}.ovpn; printf '\npull-filter ignore "ping-restart"\nping-restart 14\n'; } > /root/rw-${name}-ping.ovpn
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0

Session names
    ${output} =    Run module action    get-vpn-status
    ${names} =    Evaluate    [s["name"] for s in json.loads($output)["sessions"]]    modules=json
    RETURN    ${names}

Session is closed
    [Arguments]    ${name}
    ${names} =    Session names
    Should Not Contain    ${names}    ${name}

Kept client stopped
    ${running} =    Execute Command    podman inspect -f '{{.State.Running}}' rw-client
    Should Be Equal    ${running}    false

Login events of
    [Arguments]    ${name}
    ${output} =    Run module action    get-login-history    {"name": "${name}"}
    ${events} =    Evaluate    json.loads($output)["events"]    modules=json
    RETURN    ${events}

History has refused
    [Documentation]    At least ${times} refused logins of ${name} for ${reason}, at ${since} or later in seconds of the node clock
    [Arguments]    ${name}    ${reason}    ${since}=0    ${times}=1
    ${events} =    Login events of    ${name}
    ${since} =    Convert To Integer    ${since}
    # Only the first iterable of a comprehension sees the Robot variables: zip carries $since in
    ${count} =    Evaluate
    ...    [(e["event"], e.get("reason")) for e, s in zip($events, itertools.repeat($since)) if e["time"] >= s].count(("refused", $reason))
    ...    modules=itertools
    Should Be True    ${count} >= ${times}    ${count} ${reason} refusals of ${name} in the history, ${times} expected

Session timeout of the last login since
    [Documentation]    session-timeout the server set for the last session, in its log since ${since}, in seconds of the node clock
    [Arguments]    ${since}
    ${output} =    Execute Command    journalctl --since @${since} -o cat | grep -o 'session-timeout [0-9]*' | tail -1 | cut -d' ' -f2
    Should Match Regexp    ${output}    ^[0-9]+$    no session-timeout in the server log
    ${value} =    Convert To Integer    ${output}
    RETURN    ${value}

Logout time of a session since
    [Documentation]    Time of the logout of ${name} at ${since} or later, skipping the short logouts that follow a refusal
    [Arguments]    ${name}    ${since}
    ${events} =    Login events of    ${name}
    ${since} =    Convert To Integer    ${since}
    ${times} =    Evaluate
    ...    [e["time"] for e, s in zip($events, itertools.repeat($since)) if e["event"] == "logout" and e.get("duration", 0) > 2 and e["time"] >= s]
    ...    modules=itertools
    Should Not Be Empty    ${times}    no logout of ${name} in the history
    RETURN    ${times}[0]

Set rights
    [Arguments]    ${name}    ${internet}    ${lan}
    Run module action    set-account-rights    {"name": "${name}", "allow_internet": ${internet}, "allow_lan": ${lan}}

Addresses in the set
    [Documentation]    Addresses in a right set of the user server
    [Arguments]    ${set}
    # The text output wraps a long set on several lines
    ${output}  ${rc} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server nft -j list set inet roadwarrior ${set}
    ...    return_rc=True
    Should Be Equal As Integers    ${rc}    0    cannot read the set ${set}: ${output}
    ${addresses} =    Evaluate    [e for o in json.loads($output)["nftables"] if "set" in o for e in o["set"].get("elem", [])]    modules=json
    RETURN    ${addresses}

Add to the set
    [Documentation]    Puts an address in a right set by hand, as a crash of the user server leaves it
    [Arguments]    ${set}    ${address}
    ${rc} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server nft add element inet roadwarrior ${set} '{ ${address} }'
    ...    return_rc=True    return_stdout=False
    Should Be Equal As Integers    ${rc}    0
    ${addresses} =    Addresses in the set    ${set}
    Should Contain    ${addresses}    ${address}    the read of ${set} does not show an address just added

Address is in no right set
    [Arguments]    ${address}
    FOR    ${set}    IN    internet_users    lan_users
        ${addresses} =    Addresses in the set    ${set}
        Should Not Contain    ${addresses}    ${address}    ${address} is still in ${set}
    END

Save older profile
    [Documentation]    Copy of the profile ${source} with one more option, for a client that cannot do the post-quantum exchange. ${option} holds no single quote.
    [Arguments]    ${source}    ${name}    ${option}
    ${rc} =    Execute Command    { cat /root/rw-${source}.ovpn; printf '\\n%s\\n' '${option}'; } > /root/rw-${name}.ovpn
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0

Server configuration
    [Documentation]    server.conf of the user server, as the entrypoint wrote it at the last start
    ${output} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server cat /etc/openvpn/server.conf
    Should Contain    ${output}    tls-crypt    this is not the server.conf of the user server
    RETURN    ${output}

Server log has since
    [Documentation]    The user server logged ${text} at ${since} or later, in seconds of the node clock
    [Arguments]    ${text}    ${since}
    ${output} =    Execute Command    journalctl --since @${since} -o cat | grep -cF '${text}'
    Should Not Be Equal As Strings    ${output}    0    no "${text}" in the server log since ${since}

Older client is refused
    [Documentation]    The client does not connect and the server log says why. The log tells a refusal from a server that is down. ${args} as in Connect client.
    [Arguments]    ${profile}    ${text}    ${since}    ${args}=${EMPTY}
    ${output} =    Connect client    ${profile}    ${args}
    Should Contain    ${output}    refused
    Wait Until Keyword Succeeds    30s    2s    Server log has since    ${text}    ${since}

Client key agreement is
    [Documentation]    Key agreement of the kept client, as OpenVPN logs it on the control channel
    [Arguments]    ${expected}
    ${output} =    Execute Command    podman logs rw-client 2>&1 | grep -o 'key agreement: [A-Za-z0-9]*' | tail -1
    Should Be Equal    ${output}    key agreement: ${expected}

Client uses TLS 1.2
    ${output} =    Execute Command    podman logs rw-client 2>&1 | grep -c 'Control Channel: TLSv1.2,'
    Should Not Be Equal As Strings    ${output}    0

Client connected times
    [Arguments]    ${times}
    ${output} =    Execute Command    podman logs rw-client 2>&1 | grep -c 'Initialization Sequence Completed'
    Should Be Equal As Strings    ${output}    ${times}

User server started times since
    [Arguments]    ${since}    ${times}
    ${count} =    Starts of the user server since    ${since}
    Should Be Equal As Integers    ${count}    ${times}
