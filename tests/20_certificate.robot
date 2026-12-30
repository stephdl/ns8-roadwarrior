*** Settings ***
Documentation    VPN client with certificate only: tunnel, firewall, DNS and account life cycle
Resource    roadwarrior.resource

*** Test Cases ***
Check if a certificate account can connect
    Run module action    add-account    {"name": "laptop1"}
    Save profile    laptop1
    ${output} =    Connect client    laptop1    -- ping -c 2 -W 2 10.66.0.1
    Should Contain    ${output}    connected
    Should Contain    ${output}    2 packets received

Check if a client reaches Traefik through the spoke of the hub
    ${output} =    Connect client    laptop1    -- wget -q --no-check-certificate -O /dev/null -S https://10.66.1.2/
    Should Contain    ${output}    HTTP/

Check if SSH is closed to the VPN clients
    ${output} =    Connect client    laptop1    -- sh -c "nc -z -w 3 10.66.1.2 22 && echo SSH_OPEN || echo SSH_CLOSED"
    Should Contain    ${output}    SSH_CLOSED

Check if SSH opens to the VPN clients when the node allows it
    ${since} =    Link of the hub node since
    ${config} =    Configuration    certificate    expose_ssh=true
    Run module action    configure-module    ${config}
    ${output} =    Connect client    laptop1    -- sh -c "nc -z -w 3 10.66.1.2 22 && echo SSH_OPEN || echo SSH_CLOSED"
    Should Contain    ${output}    SSH_OPEN
    ${config} =    Configuration    certificate
    Run module action    configure-module    ${config}
    ${output} =    Connect client    laptop1    -- sh -c "nc -z -w 3 10.66.1.2 22 && echo SSH_OPEN || echo SSH_CLOSED"
    Should Contain    ${output}    SSH_CLOSED
    # A save keeps the certificate of the hub node: its link stays up
    ${after} =    Link of the hub node since
    Should Be Equal    ${since}    ${after}

Check if a hub with accounts cannot become a node
    ${error} =    Validation error of    request-spoke-certificate    {}
    Should Be Equal    ${error}    accounts_exist

Check if the VPN resolver answers the node name
    ${fqdn} =    Execute Command    hostname -f
    ${output} =    Connect client    laptop1    -- nslookup ${fqdn} 10.66.0.1
    Should Contain    ${output}    Address: 10.66.1.2

Check if a client gets every domain when they do not fit one option line
    ${domains} =    Evaluate    [f"site-number-{number}.example.org" for number in range(18)]
    Push domains    ${domains}
    ${since} =    Node time
    Connect kept client    laptop1
    ${pushed} =    Pushed options
    FOR    ${option}    IN    dns search-domains    dns server 0 resolve-domains
        ${received} =    Evaluate    " ".join(o[len("${option}"):] for o in $pushed if o.startswith("${option} ")).split()
        Should Be True    sorted($received) == sorted($domains)    ${option} gave ${received}
    END
    # OpenVPN only logs a line that is too long, then connects without it
    ${output} =    Execute Command    journalctl --since @${since} -t ovpn-server _UID=$(id -u ${module_id}) -o cat | grep 'Options error'
    Should Be Empty    ${output}
    [Teardown]    Restore the pushed domains

Check if a disabled account cannot connect
    Run module action    disable-account    {"name": "laptop1"}
    ${output} =    Run module action    list-accounts
    Should Contain    ${output}    "disabled": true
    ${output} =    Connect client    laptop1
    Should Contain    ${output}    refused
    Run module action    enable-account    {"name": "laptop1"}
    ${output} =    Connect client    laptop1
    Should Contain    ${output}    connected

Check if a renewed certificate replaces the old profile
    Execute Command    cp /root/rw-laptop1.ovpn /root/rw-laptop1-old.ovpn
    Run module action    renew-account    {"name": "laptop1"}
    Save profile    laptop1
    ${output} =    Connect client    laptop1
    Should Contain    ${output}    connected
    ${output} =    Connect client    laptop1-old
    Should Contain    ${output}    refused

Check if a disconnect stops the client
    # The client stays up in the background, the kill must make it exit instead of reconnecting
    Execute Command    RW_KEEP_CLIENT=1 nohup bash /root/vpn-client.sh ${client_image} /root/rw-laptop1.ovpn -- sleep 90 >/dev/null 2>&1 &
    Wait Until Keyword Succeeds    40 seconds    2 seconds    Client is connected
    Run module action    kill-session    {"name": "laptop1"}
    Wait Until Keyword Succeeds    30 seconds    2 seconds    Client stopped on halt

Check if a session that cannot be closed makes the actions fail
    Run module action    add-account    {"name": "rwkill"}
    Save profile    rwkill
    Connect kept client    rwkill
    # Without its management socket the server cannot be told to close a session
    Move the management socket    mgmt.sock    mgmt.sock.off
    FOR    ${action}    IN    disable-account    kill-session    remove-account
        ${rc} =    Execute Command    api-cli run module/${module_id}/${action} --data '{"name": "rwkill"}'
        ...    return_rc=True  return_stdout=False
        Should Not Be Equal As Integers    ${rc}  0    ${action} must fail
    END
    Client stayed connected
    # The account must stay, or nothing could retry
    ${account} =    Account in list    rwkill
    Should Be True    ${account}[disabled]
    Move the management socket    mgmt.sock.off    mgmt.sock
    Run module action    remove-account    {"name": "rwkill"}
    Wait Until Keyword Succeeds    30s    2s    Client stopped on halt
    ${output} =    Run module action    list-accounts
    Should Not Contain    ${output}    "rwkill"
    [Teardown]    Clean up the kill test

Check if a removed account cannot connect
    Run module action    remove-account    {"name": "laptop1"}
    ${output} =    Connect client    laptop1
    Should Contain    ${output}    refused
    ${output} =    Execute Command    journalctl --since -2min | grep -c 'certificate revoked: CN=laptop1'
    Should Not Be Equal As Strings    ${output}    0

Check if a name left by an interrupted add-account can be used
    [Documentation]    The cut leaves a certificate with no account
    ${rc} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server ovpn-pki add rwcut
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0
    Run module action    add-account    {"name": "rwcut"}
    Save profile    rwcut
    ${output} =    Connect client    rwcut
    Should Contain    ${output}    connected
    Run module action    remove-account    {"name": "rwcut"}

Check if a removed name can be added again
    Run module action    add-account    {"name": "laptop1"}
    Save profile    laptop1
    ${output} =    Connect client    laptop1
    Should Contain    ${output}    connected
    Run module action    remove-account    {"name": "laptop1"}

Check if a wrong end date is refused
    Run module action    add-account    {"name": "rwexpiry", "expires_at": "${FAR_END}"}
    FOR    ${value}    ${expected}    IN
    ...    not-a-date    invalid_expires_at
    ...    2027-02-30T00:00:00Z    invalid_expires_at
    ...    2020-01-01T00:00:00Z    expires_at_past
        ${error} =    Validation error of    add-account    {"name": "rwbad", "expires_at": "${value}"}
        Should Be Equal    ${error}    ${expected}    add-account with ${value}
        ${error} =    Validation error of    set-account-expiry    {"name": "rwexpiry", "expires_at": "${value}"}
        Should Be Equal    ${error}    ${expected}    set-account-expiry with ${value}
    END
    ${output} =    Run module action    list-accounts
    Should Not Contain    ${output}    "rwbad"
    # The schema refuses an omitted date: its output is not the error list of Validation error of
    ${rc} =    Execute Command    api-cli run module/${module_id}/set-account-expiry --data '{"name": "rwexpiry"}'
    ...    return_rc=True  return_stdout=False
    Should Not Be Equal As Integers    ${rc}  0    an omitted date must fail
    ${account} =    Account in list    rwexpiry
    Should Be Equal    ${account}[expires_at]    ${FAR_END}
    [Teardown]    Remove the expiry accounts

Check if an account with an end date connects with a time limit
    ${end} =    End time in    86400
    Run module action    add-account    {"name": "rwexpiry", "expires_at": "${end}"}
    ${account} =    Account in list    rwexpiry
    Should Be Equal    ${account}[expires_at]    ${end}
    Should Not Be True    ${account}[expired]
    Save profile    rwexpiry
    ${since} =    Node time
    ${output} =    Connect client    rwexpiry
    Should Contain    ${output}    connected
    ${timeout} =    Session timeout of the last login since    ${since}
    # A day, less the seconds spent before the login
    Should Be True    86000 < ${timeout} <= 86400    session-timeout ${timeout}
    [Teardown]    Remove the expiry accounts

Check if a session open at the end date is closed on time
    Run module action    add-account    {"name": "rwexpiry"}
    Save profile    rwexpiry
    Save profile with a short ping    rwexpiry
    # Room for the action and a client start on a slow node: the login must come before the end
    ${end} =    End time in    30
    ${end_seconds} =    Seconds of    ${end}
    Set end date    rwexpiry    ${end}
    Connect kept client    rwexpiry-ping
    ${now} =    Node time
    Should Be True    ${now} < ${end_seconds}    the client connected after the end, give it more time
    Wait Until Keyword Succeeds    60s    1s    Session is closed    rwexpiry
    ${logout} =    Logout time of a session since    rwexpiry    ${now}
    Should Be True    ${end_seconds} - 1 <= ${logout} <= ${end_seconds} + 3    closed at ${logout}, end at ${end_seconds}
    # The server tells the client nothing: it notices with its short ping, comes back and is refused
    Wait Until Keyword Succeeds    60s    2s    Kept client stopped
    ${output} =    Execute Command    podman logs rw-client 2>&1 | grep -c AUTH_FAILED
    Should Not Be Equal As Strings    ${output}    0    the client stopped for another reason than a refusal
    History has refused    rwexpiry    account_expired    ${end_seconds}
    Account is expired    rwexpiry
    Remove kept client
    Set end date    rwexpiry    ${EMPTY}
    ${output} =    Connect client    rwexpiry-ping
    Should Contain    ${output}    connected
    [Teardown]    Remove the expiry accounts

Check if a later date or no date lets the same profile connect again
    Run module action    add-account    {"name": "rwexpiry"}
    Save profile    rwexpiry
    ${output} =    Connect client    rwexpiry
    Should Contain    ${output}    connected
    # The action refuses a date already past: room for a slow node
    ${end} =    End time in    20
    Set end date    rwexpiry    ${end}
    Wait Until Keyword Succeeds    40s    2s    Account is expired    rwexpiry
    ${since} =    Node time
    ${output} =    Connect client    rwexpiry
    Should Contain    ${output}    refused
    History has refused    rwexpiry    account_expired    ${since}
    ${end} =    End time in    86400
    Set end date    rwexpiry    ${end}
    ${output} =    Connect client    rwexpiry
    Should Contain    ${output}    connected
    Set end date    rwexpiry    ${EMPTY}
    ${account} =    Account in list    rwexpiry
    Should Be Equal    ${account}[expires_at]    ${EMPTY}
    ${output} =    Connect client    rwexpiry
    Should Contain    ${output}    connected
    [Teardown]    Remove the expiry accounts

Check if a sooner date closes the open session and a later date keeps it
    Run module action    add-account    {"name": "rwexpiry", "expires_at": "${FAR_END}"}
    Save profile    rwexpiry
    Connect kept client    rwexpiry
    ${end} =    End time in    3600
    Set end date    rwexpiry    ${end}
    Wait Until Keyword Succeeds    30s    2s    Client stopped on halt
    # The server drops the session up to 5 seconds after the halt
    Wait Until Keyword Succeeds    20s    1s    Session is closed    rwexpiry
    Connect kept client    rwexpiry
    ${end} =    End time in    7200
    Set end date    rwexpiry    ${end}
    # A kill would reach the client within a second: traffic for two seconds proves the tunnel stays
    ${output} =    In client    ping -c 3 -W 2 10.66.0.1
    Should Contain    ${output}    3 packets received
    Client stayed connected
    ${names} =    Session names
    Should Contain    ${names}    rwexpiry
    [Teardown]    Remove the expiry accounts

Check if a damaged end date file refuses an account with a date
    ${end} =    End time in    86400
    Run module action    add-account    {"name": "rwexpiry", "expires_at": "${end}"}
    Save profile    rwexpiry
    ${output} =    Connect client    rwexpiry
    Should Contain    ${output}    connected
    ${rc} =    Execute Command    runagent -m ${module_id} sh -c 'printf "{broken" > ovpn/expiry.json'
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0
    # The server must read the damaged file, not another copy
    ${output} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server cat /run/ovpn/expiry.json
    Should Be Equal    ${output}    {broken
    ${since} =    Node time
    ${output} =    Connect client    rwexpiry
    Should Contain    ${output}    refused
    History has refused    rwexpiry    error    ${since}
    # Any save of the accounts writes the file again
    ${end} =    End time in    172800
    Set end date    rwexpiry    ${end}
    ${output} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server cat /run/ovpn/expiry.json
    ${expiry} =    Evaluate    json.loads($output)    modules=json
    ${seconds} =    Seconds of    ${end}
    Should Be Equal As Integers    ${expiry}[rwexpiry]    ${seconds}
    ${output} =    Connect client    rwexpiry
    Should Contain    ${output}    connected
    [Teardown]    Remove the expiry accounts

Check if the rights are set at creation and a missing one changes nothing
    Run module action    add-account    {"name": "rwrights", "allow_lan": false}
    ${account} =    Account in list    rwrights
    Should Be Equal    ${account}[allow_internet]    ${TRUE}
    Should Be Equal    ${account}[allow_lan]    ${FALSE}
    # The schema refuses a missing right: its output is not the error list of Validation error of
    ${rc} =    Execute Command    api-cli run module/${module_id}/set-account-rights --data '{"name": "rwrights", "allow_internet": false}'
    ...    return_rc=True  return_stdout=False
    Should Not Be Equal As Integers    ${rc}  0    an omitted allow_lan must fail
    ${account} =    Account in list    rwrights
    Should Be Equal    ${account}[allow_internet]    ${TRUE}
    Should Be Equal    ${account}[allow_lan]    ${FALSE}
    ${error} =    Validation error of    set-account-rights    {"name": "rwnobody", "allow_internet": true, "allow_lan": true}
    Should Be Equal    ${error}    account_not_found
    [Teardown]    Execute Command    api-cli run module/${module_id}/remove-account --data '{"name": "rwrights"}'

*** Keywords ***
Push domains
    [Documentation]    Replace the domains given to the clients: the server reads the file at each session
    [Arguments]    ${domains}
    ${file} =    Set Variable    /home/${module_id}/.config/state/ovpn/push.json
    ${json} =    Evaluate    json.dumps($domains)    modules=json
    ${rc} =    Execute Command    cp ${file} /root/rw-push.json && jq --argjson domains '${json}' '.domains = $domains' /root/rw-push.json > ${file}
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0

Restore the pushed domains
    Remove kept client
    # cat keeps the owner of the file
    Execute Command    test -s /root/rw-push.json && cat /root/rw-push.json > /home/${module_id}/.config/state/ovpn/push.json; rm -f /root/rw-push.json

Move the management socket
    [Arguments]    ${from}    ${to}
    ${rc} =    Execute Command    runagent -m ${module_id} podman exec openvpn-server mv /etc/openvpn/run/${from} /etc/openvpn/run/${to}
    ...    return_rc=True  return_stdout=False
    Should Be Equal As Integers    ${rc}  0

Clean up the kill test
    Execute Command    runagent -m ${module_id} podman exec openvpn-server sh -c 'cd /etc/openvpn/run && [ ! -e mgmt.sock.off ] || mv mgmt.sock.off mgmt.sock'
    Remove kept client
    Execute Command    api-cli run module/${module_id}/remove-account --data '{"name": "rwkill"}'
    Execute Command    rm -f /root/rw-rwkill.ovpn

Remove the expiry accounts
    Remove kept client
    FOR    ${name}    IN    rwexpiry    rwbad
        Execute Command    api-cli run module/${module_id}/remove-account --data '{"name": "${name}"}'
    END
    Execute Command    rm -f /root/rw-rwexpiry.ovpn /root/rw-rwexpiry-ping.ovpn
